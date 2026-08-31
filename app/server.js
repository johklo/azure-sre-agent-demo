'use strict';

const appInsights = require('applicationinsights');

if (process.env.APPLICATIONINSIGHTS_CONNECTION_STRING) {
  appInsights
    .setup(process.env.APPLICATIONINSIGHTS_CONNECTION_STRING)
    .setAutoCollectRequests(true)
    .setAutoCollectDependencies(true)
    .setAutoCollectExceptions(true)
    .setAutoCollectPerformance(true, true)
    .setSendLiveMetrics(true)
    .start();

  const ctx = appInsights.defaultClient.context;
  ctx.tags[ctx.keys.cloudRole] = process.env.SERVICE_NAME || 'contoso-order-api';
  ctx.tags[ctx.keys.cloudRoleInstance] =
    process.env.CONTAINER_APP_REPLICA_NAME || require('os').hostname();
}

const express = require('express');
const path = require('path');
const os = require('os');
const { Pool } = require('pg');

const app = express();
app.use(express.json());
app.use(express.static(path.join(__dirname, 'public')));

const PORT = process.env.PORT || 8080;
const BUILD_VERSION = process.env.BUILD_VERSION || 'v1';
const REVISION = process.env.CONTAINER_APP_REVISION || 'local';
const REPLICA = process.env.CONTAINER_APP_REPLICA_NAME || os.hostname();

// ---------------------------------------------------------------------------
// Failure injection state. Every knob is also settable by environment variable
// so a new Container Apps revision can ship "broken" without a code change.
// ---------------------------------------------------------------------------
const chaos = {
  errorRate: Number(process.env.CHAOS_ERROR_RATE || 0),
  latencyMs: Number(process.env.CHAOS_LATENCY_MS || 0),
  leaking: String(process.env.CHAOS_LEAK || '').toLowerCase() === 'true',
};

const leakBallast = [];
let leakTimer = null;
const LEAK_MB = Number(process.env.LEAK_MB_PER_TICK || 16);
const LEAK_INTERVAL_MS = Number(process.env.LEAK_INTERVAL_MS || 1000);

function log(level, message, extra = {}) {
  process.stdout.write(
    JSON.stringify({
      ts: new Date().toISOString(),
      level,
      service: 'contoso-order-api',
      version: BUILD_VERSION,
      revision: REVISION,
      replica: REPLICA,
      message,
      ...extra,
    }) + '\n'
  );
}

function startLeak() {
  if (leakTimer) return;
  chaos.leaking = true;
  leakTimer = setInterval(() => {
    // Buffers live outside the V8 heap, so RSS climbs until the Container Apps
    // memory limit kills the replica. That is the OOMKilled signal we want.
    leakBallast.push(Buffer.alloc(LEAK_MB * 1024 * 1024, 1));
    const mem = process.memoryUsage();
    log('warn', 'order cache growth detected', {
      heapMb: Math.round(mem.heapUsed / 1048576),
      rssMb: Math.round(mem.rss / 1048576),
      blocks: leakBallast.length,
    });
  }, LEAK_INTERVAL_MS);
}

function stopLeak() {
  if (leakTimer) clearInterval(leakTimer);
  leakTimer = null;
  chaos.leaking = false;
  leakBallast.length = 0;
}

if (chaos.leaking) startLeak();

// ---------------------------------------------------------------------------
// Postgres
// ---------------------------------------------------------------------------
const pool = process.env.PGHOST
  ? new Pool({
      host: process.env.PGHOST,
      port: Number(process.env.PGPORT || 5432),
      user: process.env.PGUSER,
      password: process.env.PGPASSWORD,
      database: process.env.PGDATABASE || 'orders',
      ssl: { rejectUnauthorized: false },
      max: 3,
      connectionTimeoutMillis: 5000,
      idleTimeoutMillis: 10000,
      // Recycle connections so a firewall or credential change actually reaches
      // the app. Without this, a busy pool keeps working off warm sockets and
      // the outage never surfaces.
      maxLifetimeSeconds: Number(process.env.PG_MAX_LIFETIME_SECONDS || 30),
    })
  : null;

if (pool) pool.on('error', (err) => log('error', 'idle pg client error', { detail: err.message }));

async function ensureSchema() {
  if (!pool) return;
  await pool.query(`
    CREATE TABLE IF NOT EXISTS orders (
      id SERIAL PRIMARY KEY,
      customer TEXT NOT NULL,
      item TEXT NOT NULL,
      amount NUMERIC(12,2) NOT NULL,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
    )`);
  const { rows } = await pool.query('SELECT count(*)::int AS c FROM orders');
  if (rows[0].c === 0) {
    await pool.query(`
      INSERT INTO orders (customer, item, amount) VALUES
        ('강수진', 'Surface Laptop 7', 2190000),
        ('박도현', 'Xbox Series X', 598000),
        ('이하늘', 'Azure Credits 100k', 100000),
        ('정민서', 'Surface Pro 11', 1890000),
        ('최윤호', 'Copilot Pro 1yr', 264000)`);
  }
  log('info', 'schema ready');
}

// ---------------------------------------------------------------------------
// Chaos middleware, scoped to /api so probes stay honest until the app is
// genuinely unhealthy.
// ---------------------------------------------------------------------------
app.use('/api', async (req, res, next) => {
  if (chaos.latencyMs > 0) await new Promise((r) => setTimeout(r, chaos.latencyMs));

  if (chaos.errorRate > 0 && Math.random() * 100 < chaos.errorRate) {
    log('error', 'unhandled exception while serializing order payload', {
      path: req.path,
      errorCode: 'ORD-5001',
      stack:
        "TypeError: Cannot read properties of undefined (reading 'lineItems')\n" +
        '    at serializeOrder (/app/server.js:214:31)\n' +
        '    at /app/server.js:160:9',
    });
    return res.status(500).json({
      error: 'Internal Server Error',
      code: 'ORD-5001',
      detail: "Cannot read properties of undefined (reading 'lineItems')",
      revision: REVISION,
      version: BUILD_VERSION,
    });
  }
  next();
});

// ---------------------------------------------------------------------------
// Business endpoints
// ---------------------------------------------------------------------------
app.get('/api/orders', async (req, res) => {
  if (!pool) return res.json({ orders: [], note: 'no database configured' });
  const started = Date.now();
  try {
    const { rows } = await pool.query(
      'SELECT id, customer, item, amount, created_at FROM orders ORDER BY id DESC LIMIT 20'
    );
    res.json({ orders: rows, revision: REVISION, version: BUILD_VERSION });
  } catch (err) {
    log('error', 'order database query failed', {
      errorCode: 'ORD-5030',
      dependency: process.env.PGHOST,
      durationMs: Date.now() - started,
      detail: err.message,
    });
    res.status(503).json({
      error: 'Service Unavailable',
      code: 'ORD-5030',
      detail: `orders database unreachable: ${err.message}`,
      dependency: process.env.PGHOST,
    });
  }
});

app.post('/api/orders', async (req, res) => {
  if (!pool) return res.status(503).json({ error: 'no database configured' });
  const { customer = 'anonymous', item = 'unknown', amount = 0 } = req.body || {};
  try {
    const { rows } = await pool.query(
      'INSERT INTO orders (customer, item, amount) VALUES ($1,$2,$3) RETURNING *',
      [customer, item, amount]
    );
    res.status(201).json(rows[0]);
  } catch (err) {
    log('error', 'order insert failed', { errorCode: 'ORD-5031', detail: err.message });
    res.status(503).json({ error: 'Service Unavailable', code: 'ORD-5031', detail: err.message });
  }
});

app.get('/api/status', (req, res) => {
  const mem = process.memoryUsage();
  res.json({
    service: 'contoso-order-api',
    version: BUILD_VERSION,
    revision: REVISION,
    replica: REPLICA,
    uptimeSec: Math.round(process.uptime()),
    heapUsedMb: Math.round(mem.heapUsed / 1048576),
    rssMb: Math.round(mem.rss / 1048576),
    chaos,
  });
});

// ---------------------------------------------------------------------------
// Probes. /healthz stays green so Container Apps keeps routing traffic to a
// failing app. The agent has to find the real problem, not read a red probe.
// ---------------------------------------------------------------------------
app.get('/healthz', (req, res) => res.status(200).json({ status: 'ok', revision: REVISION }));

app.get('/readyz', async (req, res) => {
  if (!pool) return res.status(200).json({ status: 'ok', db: 'not-configured' });
  try {
    await pool.query('SELECT 1');
    res.status(200).json({ status: 'ok', db: 'ok' });
  } catch (err) {
    res.status(503).json({ status: 'degraded', db: 'unreachable', detail: err.message });
  }
});

// ---------------------------------------------------------------------------
// Chaos control plane, key protected. Driven by scripts/chaos-*.ps1
// ---------------------------------------------------------------------------
app.use('/chaos', (req, res, next) => {
  const key = req.header('x-chaos-key') || req.query.key;
  if (!process.env.CHAOS_KEY || key !== process.env.CHAOS_KEY) {
    return res.status(403).json({ error: 'forbidden' });
  }
  next();
});

app.post('/chaos/errors', (req, res) => {
  chaos.errorRate = Math.max(0, Math.min(100, Number(req.query.rate ?? req.body?.rate ?? 0)));
  log('warn', 'chaos: error rate changed', { errorRate: chaos.errorRate });
  res.json(chaos);
});

app.post('/chaos/latency', (req, res) => {
  chaos.latencyMs = Math.max(0, Number(req.query.ms ?? req.body?.ms ?? 0));
  log('warn', 'chaos: latency changed', { latencyMs: chaos.latencyMs });
  res.json(chaos);
});

app.post('/chaos/leak', (req, res) => {
  const on = String(req.query.on ?? req.body?.on ?? 'true') === 'true';
  if (on) startLeak();
  else stopLeak();
  log('warn', 'chaos: leak toggled', { leaking: chaos.leaking });
  res.json(chaos);
});

app.post('/chaos/reset', (req, res) => {
  stopLeak();
  chaos.errorRate = 0;
  chaos.latencyMs = 0;
  log('info', 'chaos: all injections cleared');
  res.json(chaos);
});

// ---------------------------------------------------------------------------
app.get('/', (req, res) => res.sendFile(path.join(__dirname, 'public', 'index.html')));

const server = app.listen(PORT, async () => {
  log('info', 'contoso-order-api listening', { port: PORT, version: BUILD_VERSION });
  try {
    await ensureSchema();
  } catch (err) {
    log('error', 'schema bootstrap failed', { detail: err.message });
  }
});

process.on('SIGTERM', () => {
  log('info', 'SIGTERM received, draining');
  server.close(() => process.exit(0));
});
