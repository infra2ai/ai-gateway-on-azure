// Log Analytics workspace + Application Insights (workspace based).
// API Management sends its gateway logs and token metrics here (video 2).

param location string
param suffix string

@description('Video 2 switches this on in the portal: App Insights > Usage and estimated costs > Custom metrics > With dimensions.')
param customMetricsWithDimensions bool = false

@description('Daily ingestion cap in GB. Keeps a forgotten lab cheap.')
param dailyQuotaGb int = 1

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'log-aigw-${suffix}'
  location: location
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
    workspaceCapping: { dailyQuotaGb: dailyQuotaGb }
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: 'appi-aigw-${suffix}'
  location: location
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: workspace.id
    // Not in the published Bicep types, but accepted by the service. An explicit NoDimensions (not null): a deployment that leaves the property out
    // does not switch an earlier "With dimensions" off, and the pipeline puts a lab back to "off" with this same template.
    #disable-next-line BCP037
    CustomMetricsOptedInType: customMetricsWithDimensions ? 'WithDimensions' : 'NoDimensions'
  }
}

output workspaceId string = workspace.id
output workspaceName string = workspace.name
output appInsightsId string = appInsights.id
output appInsightsName string = appInsights.name
