// ---------------------------------------------------------------------------
// Platform layer for the Azure SRE Agent demo.
// Everything the workload depends on, but nothing that needs a container image.
// Deploy this first, then build the image into the registry it creates.
// ---------------------------------------------------------------------------
targetScope = 'resourceGroup'

@description('Short name used as a prefix for every resource.')
param namePrefix string = 'sredemo'

@description('Azure region for all demo resources.')
param location string = resourceGroup().location

@description('Administrator login for the orders PostgreSQL server.')
param pgAdminUser string = 'contosoadmin'

@description('Administrator password for the orders PostgreSQL server.')
@secure()
param pgAdminPassword string

var suffix = uniqueString(resourceGroup().id)
var lawName = 'log-${namePrefix}'
var aiName = 'appi-${namePrefix}'
var acrName = 'acr${namePrefix}${suffix}'
var envName = 'cae-${namePrefix}'
var pgName = 'pg-${namePrefix}-${suffix}'
var uamiName = 'id-${namePrefix}-app'

resource law 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: lawName
  location: location
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
    features: { enableLogAccessUsingOnlyResourcePermissions: true }
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: aiName
  location: location
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: law.id
    IngestionMode: 'LogAnalytics'
  }
}

resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: acrName
  location: location
  sku: { name: 'Basic' }
  properties: {
    adminUserEnabled: false
    anonymousPullEnabled: false
  }
}

resource uami 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: uamiName
  location: location
}

var acrPullRoleId = '7f951dda-4ed3-4680-a7ca-43fe172d538d'

resource acrPull 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: acr
  name: guid(acr.id, uami.id, acrPullRoleId)
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', acrPullRoleId)
    principalId: uami.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

resource env 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: envName
  location: location
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: law.properties.customerId
        sharedKey: law.listKeys().primarySharedKey
      }
    }
  }
}

resource pg 'Microsoft.DBforPostgreSQL/flexibleServers@2024-08-01' = {
  name: pgName
  location: location
  sku: {
    name: 'Standard_B1ms'
    tier: 'Burstable'
  }
  properties: {
    version: '16'
    administratorLogin: pgAdminUser
    administratorLoginPassword: pgAdminPassword
    storage: { storageSizeGB: 32 }
    backup: { backupRetentionDays: 7, geoRedundantBackup: 'Disabled' }
    highAvailability: { mode: 'Disabled' }
    network: { publicNetworkAccess: 'Enabled' }
  }
}

resource pgDb 'Microsoft.DBforPostgreSQL/flexibleServers/databases@2024-08-01' = {
  parent: pg
  name: 'orders'
  properties: {
    charset: 'UTF8'
    collation: 'en_US.utf8'
  }
}

// The rule the "database down" scenario deletes. 0.0.0.0-0.0.0.0 is the
// special value meaning "allow all Azure services", which is how the Container
// App reaches the server.
resource pgFwAzure 'Microsoft.DBforPostgreSQL/flexibleServers/firewallRules@2024-08-01' = {
  parent: pg
  name: 'AllowAllAzureServices'
  properties: {
    startIpAddress: '0.0.0.0'
    endIpAddress: '0.0.0.0'
  }
}

output lawId string = law.id
output lawCustomerId string = law.properties.customerId
output appInsightsConnectionString string = appInsights.properties.ConnectionString
output appInsightsName string = appInsights.name
output acrName string = acr.name
output acrLoginServer string = acr.properties.loginServer
output envId string = env.id
output uamiId string = uami.id
output uamiClientId string = uami.properties.clientId
output pgName string = pg.name
output pgFqdn string = pg.properties.fullyQualifiedDomainName
output pgAdminUser string = pgAdminUser
output pgDatabase string = pgDb.name
