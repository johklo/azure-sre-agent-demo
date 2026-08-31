// ---------------------------------------------------------------------------
// Workload layer: the Container Apps that carry the demo, plus the Azure
// Monitor alert rules that Azure SRE Agent scans to open investigations.
// Deploy after the container image exists in the registry.
// ---------------------------------------------------------------------------
targetScope = 'resourceGroup'

param namePrefix string = 'sredemo'
param location string = resourceGroup().location

@description('Managed environment resource id from the platform deployment.')
param envId string

@description('User assigned identity resource id used to pull from the registry.')
param uamiId string

@description('Login server of the container registry, for example acrx.azurecr.io')
param acrLoginServer string

@description('Fully qualified image reference for the order API.')
param image string

@description('Log Analytics workspace resource id, scope for the log alert rule.')
param lawId string

@secure()
param appInsightsConnectionString string
param pgFqdn string
param pgAdminUser string
param pgDatabase string = 'orders'

@secure()
param pgAdminPassword string

@description('Shared secret guarding the /chaos endpoints.')
@secure()
param chaosKey string

@description('Version label shown in the UI and in every log line.')
param buildVersion string = 'v1.0'

@description('Server error percentage baked into this revision. The bad deploy scenario ships a revision with this above zero.')
param chaosErrorRate int = 0

@description('Suffix that forces a new Container Apps revision.')
param revisionSuffix string = 'r1'

param loadGenRps int = 5

var apiName = 'ca-order-api'
var loadGenName = 'ca-loadgen'

resource api 'Microsoft.App/containerApps@2024-03-01' = {
  name: apiName
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${uamiId}': {} }
  }
  properties: {
    managedEnvironmentId: envId
    configuration: {
      activeRevisionsMode: 'Multiple'
      ingress: {
        external: true
        targetPort: 8080
        transport: 'auto'
        allowInsecure: false
        traffic: [
          {
            latestRevision: true
            weight: 100
          }
        ]
      }
      registries: [
        {
          server: acrLoginServer
          identity: uamiId
        }
      ]
      secrets: [
        { name: 'pg-password', value: pgAdminPassword }
        { name: 'chaos-key', value: chaosKey }
        { name: 'appinsights-connection-string', value: appInsightsConnectionString }
      ]
    }
    template: {
      revisionSuffix: revisionSuffix
      containers: [
        {
          name: 'order-api'
          image: image
          resources: {
            cpu: json('0.5')
            memory: '1Gi'
          }
          env: [
            { name: 'PORT', value: '8080' }
            { name: 'SERVICE_NAME', value: 'contoso-order-api' }
            { name: 'BUILD_VERSION', value: buildVersion }
            { name: 'PGHOST', value: pgFqdn }
            { name: 'PGPORT', value: '5432' }
            { name: 'PGUSER', value: pgAdminUser }
            { name: 'PGDATABASE', value: pgDatabase }
            { name: 'PGPASSWORD', secretRef: 'pg-password' }
            { name: 'CHAOS_KEY', secretRef: 'chaos-key' }
            { name: 'CHAOS_ERROR_RATE', value: string(chaosErrorRate) }
            { name: 'APPLICATIONINSIGHTS_CONNECTION_STRING', secretRef: 'appinsights-connection-string' }
          ]
          probes: [
            {
              type: 'Liveness'
              httpGet: { path: '/healthz', port: 8080 }
              initialDelaySeconds: 10
              periodSeconds: 10
              failureThreshold: 3
            }
          ]
        }
      ]
      scale: {
        minReplicas: 1
        maxReplicas: 1
      }
    }
  }
}

// Synthetic traffic keeps the metrics and alerts real without a laptop in the
// loop. Same image, different entry point.
resource loadGen 'Microsoft.App/containerApps@2024-03-01' = {
  name: loadGenName
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${uamiId}': {} }
  }
  properties: {
    managedEnvironmentId: envId
    configuration: {
      activeRevisionsMode: 'Single'
      registries: [
        {
          server: acrLoginServer
          identity: uamiId
        }
      ]
    }
    template: {
      containers: [
        {
          name: 'loadgen'
          image: image
          command: ['node', 'loadgen.js']
          resources: {
            cpu: json('0.25')
            memory: '0.5Gi'
          }
          env: [
            { name: 'TARGET_URL', value: 'https://${api.properties.configuration.ingress.fqdn}' }
            { name: 'TARGET_RPS', value: string(loadGenRps) }
            { name: 'TARGET_PATHS', value: '/api/orders,/api/status' }
          ]
        }
      ]
      scale: {
        minReplicas: 1
        maxReplicas: 1
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Alert rules. Azure SRE Agent scans Azure Monitor alerts once a minute, so
// these firing is what opens an investigation thread.
// ---------------------------------------------------------------------------

resource alert5xx 'Microsoft.Insights/metricAlerts@2018-03-01' = {
  name: 'alert-${namePrefix}-order-api-5xx'
  location: 'global'
  properties: {
    description: 'Contoso Order API is returning HTTP 5xx responses above the acceptable rate. Customer order placement is impacted.'
    severity: 1
    enabled: true
    scopes: [api.id]
    evaluationFrequency: 'PT1M'
    windowSize: 'PT5M'
    targetResourceType: 'Microsoft.App/containerApps'
    targetResourceRegion: location
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.MultipleResourceMultipleMetricCriteria'
      allOf: [
        {
          criterionType: 'StaticThresholdCriterion'
          name: 'ServerErrors'
          metricNamespace: 'Microsoft.App/containerApps'
          metricName: 'Requests'
          dimensions: [
            {
              name: 'statusCodeCategory'
              operator: 'Include'
              values: ['5xx']
            }
            {
              // 503 belongs to the database outage scenario and has its own
              // alert rule. Excluding it keeps one alert per scenario on stage.
              name: 'statusCode'
              operator: 'Exclude'
              values: ['503']
            }
          ]
          operator: 'GreaterThan'
          threshold: 20
          timeAggregation: 'Total'
        }
      ]
    }
    autoMitigate: true
  }
}

resource alertRestarts 'Microsoft.Insights/metricAlerts@2018-03-01' = {
  name: 'alert-${namePrefix}-order-api-restarts'
  location: 'global'
  properties: {
    description: 'Contoso Order API replicas are restarting. Suspect an unhandled crash or an out-of-memory kill.'
    severity: 1
    enabled: true
    scopes: [api.id]
    evaluationFrequency: 'PT1M'
    windowSize: 'PT5M'
    targetResourceType: 'Microsoft.App/containerApps'
    targetResourceRegion: location
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.MultipleResourceMultipleMetricCriteria'
      allOf: [
        {
          criterionType: 'StaticThresholdCriterion'
          name: 'Restarts'
          metricNamespace: 'Microsoft.App/containerApps'
          metricName: 'RestartCount'
          operator: 'GreaterThan'
          threshold: 0
          timeAggregation: 'Total'
        }
      ]
    }
    autoMitigate: true
  }
}

resource alertMemory 'Microsoft.Insights/metricAlerts@2018-03-01' = {
  name: 'alert-${namePrefix}-order-api-memory'
  location: 'global'
  properties: {
    description: 'Contoso Order API working set is approaching its 1 GiB container limit.'
    severity: 2
    enabled: true
    scopes: [api.id]
    evaluationFrequency: 'PT1M'
    windowSize: 'PT5M'
    targetResourceType: 'Microsoft.App/containerApps'
    targetResourceRegion: location
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.MultipleResourceMultipleMetricCriteria'
      allOf: [
        {
          criterionType: 'StaticThresholdCriterion'
          name: 'WorkingSet'
          metricNamespace: 'Microsoft.App/containerApps'
          metricName: 'WorkingSetBytes'
          operator: 'GreaterThan'
          threshold: 671088640
          timeAggregation: 'Average'
        }
      ]
    }
    autoMitigate: true
  }
}

resource alertDbUnreachable 'Microsoft.Insights/scheduledQueryRules@2023-03-15-preview' = {
  name: 'alert-${namePrefix}-orders-db-unreachable'
  location: location
  properties: {
    displayName: 'Contoso Order API cannot reach the orders database'
    description: 'The order API logged ORD-5030 database connectivity failures. Check the PostgreSQL firewall rules and recent configuration changes on the server.'
    severity: 1
    enabled: true
    scopes: [lawId]
    evaluationFrequency: 'PT5M'
    windowSize: 'PT5M'
    // The Container Apps log table only materializes after the first logs land,
    // so validation at deploy time would fail on a fresh workspace.
    skipQueryValidation: true
    criteria: {
      allOf: [
        {
          query: 'ContainerAppConsoleLogs_CL\n| where ContainerAppName_s == "ca-order-api"\n| where Log_s has "ORD-5030"\n| summarize AggregatedValue = count() by bin(TimeGenerated, 5m)'
          timeAggregation: 'Total'
          metricMeasureColumn: 'AggregatedValue'
          operator: 'GreaterThan'
          threshold: 5
          failingPeriods: {
            numberOfEvaluationPeriods: 1
            minFailingPeriodsToAlert: 1
          }
        }
      ]
    }
    autoMitigate: true
  }
}

output apiFqdn string = api.properties.configuration.ingress.fqdn
output apiUrl string = 'https://${api.properties.configuration.ingress.fqdn}'
output apiName string = apiName
output loadGenName string = loadGenName
