'use strict';

// Continuous synthetic traffic so metrics and alerts are real during the demo.
// Runs as a second Container App from the same image: command = node loadgen.js

const TARGET = (process.env.TARGET_URL || '').replace(/\/$/, '');
const RPS = Number(process.env.TARGET_RPS || 5);
const PATHS = (process.env.TARGET_PATHS || '/api/orders,/api/status').split(',');

if (!TARGET) {
  console.error('TARGET_URL is required');
  process.exit(1);
}

let sent = 0;
let ok = 0;
let failed = 0;

async function hit() {
  const p = PATHS[Math.floor(Math.random() * PATHS.length)].trim();
  sent++;
  const started = Date.now();
  try {
    const res = await fetch(TARGET + p, {
      signal: AbortSignal.timeout(15000),
      headers: { 'user-agent': 'contoso-loadgen/1.0' },
    });
    if (res.status >= 500) failed++;
    else ok++;
    await res.arrayBuffer();
    if (res.status >= 500) {
      console.log(
        JSON.stringify({
          ts: new Date().toISOString(),
          level: 'error',
          service: 'contoso-loadgen',
          message: 'upstream returned server error',
          path: p,
          status: res.status,
          durationMs: Date.now() - started,
        })
      );
    }
  } catch (err) {
    failed++;
    console.log(
      JSON.stringify({
        ts: new Date().toISOString(),
        level: 'error',
        service: 'contoso-loadgen',
        message: 'request to order api failed',
        path: p,
        detail: err.message,
        durationMs: Date.now() - started,
      })
    );
  }
}

setInterval(() => {
  for (let i = 0; i < RPS; i++) hit();
}, 1000);

setInterval(() => {
  console.log(
    JSON.stringify({
      ts: new Date().toISOString(),
      level: 'info',
      service: 'contoso-loadgen',
      message: 'traffic summary',
      windowSent: sent,
      windowOk: ok,
      windowFailed: failed,
      errorRatePct: sent ? Math.round((failed / sent) * 1000) / 10 : 0,
    })
  );
  sent = 0;
  ok = 0;
  failed = 0;
}, 30000);

console.log(`loadgen -> ${TARGET} at ${RPS} rps across ${PATHS.join(', ')}`);
