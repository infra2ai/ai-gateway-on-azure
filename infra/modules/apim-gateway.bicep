// Everything inside API Management, stage by stage.
//   1  backend + the "AI models" API + keyless access + one product and key per team
//   2  token limits per team, token metrics, Application Insights and Log Analytics logging
//   3  second backend, backend pool with circuit breaker, semantic cache on Redis
//   4  Azure AI Content Safety, and an MCP server in front of a mock Orders API

param apimName string

@minValue(1)
@maxValue(4)
param stage int

param primaryFoundryName string
param secondaryFoundryName string = ''
param appInsightsName string = ''
param workspaceId string = ''
param redisName string = ''
param contentSafetyName string = ''
// Brings the mock Orders API in below stage 4 (video 4 starts from it and turns it into an MCP server on camera).
param withOrdersApi bool = false
var ordersApiOn = stage >= 4 || withOrdersApi

resource apim 'Microsoft.ApiManagement/service@2024-05-01' existing = {
  name: apimName
}

// ---------------------------------------------------------------- backends
// A circuit breaker stops sending traffic to a backend that answers 429. acceptRetryAfter makes it
// follow the Retry-After header of the model (30 seconds in practice).
var breaker = {
  rules: [
    {
      name: 'trip-on-429'
      failureCondition: {
        count: 1
        interval: 'PT1M'
        statusCodeRanges: [
          { min: 429, max: 429 }
        ]
      }
      tripDuration: 'PT30S'
      acceptRetryAfter: true
    }
  ]
}

// The Microsoft Foundry wizard of video 1 builds exactly this backend: the Foundry endpoint, and the gateway's managed
// identity as the credential. The model API does not sign in itself: it only says which backend to use.
var accountResourceIdPrefix = '${environment().resourceManager}subscriptions/${subscription().subscriptionId}/resourceGroups/${resourceGroup().name}/providers/Microsoft.CognitiveServices/accounts/'

resource backendPrimary 'Microsoft.ApiManagement/service/backends@2024-05-01' = {
  parent: apim
  name: 'ai-models-ai-endpoint'
  properties: {
    title: 'Model in East US'
    protocol: 'http'
    url: 'https://${primaryFoundryName}.services.ai.azure.com/'
    resourceId: '${accountResourceIdPrefix}${primaryFoundryName}'
    credentials: {
      // The portal sets this; the Bicep types do not list it yet.
      #disable-next-line BCP037
      managedIdentity: {
        resource: 'https://cognitiveservices.azure.com/'
      }
    }
    circuitBreaker: stage >= 3 ? breaker : null
  }
}

resource backendSecondary 'Microsoft.ApiManagement/service/backends@2024-05-01' = if (stage >= 3) {
  parent: apim
  name: 'swc-ai-endpoint'
  properties: {
    title: 'Model in Sweden Central'
    protocol: 'http'
    url: 'https://${secondaryFoundryName}.services.ai.azure.com/'
    resourceId: '${accountResourceIdPrefix}${secondaryFoundryName}'
    credentials: {
      #disable-next-line BCP037
      managedIdentity: {
        resource: 'https://cognitiveservices.azure.com/'
      }
    }
    circuitBreaker: breaker
  }
}

// Priority 1 is used while it is healthy; priority 2 only when every priority 1 member is open.
resource pool 'Microsoft.ApiManagement/service/backends@2024-05-01' = if (stage >= 3) {
  parent: apim
  name: 'pool-chat'
  properties: {
    title: 'Chat pool'
    type: 'Pool'
    pool: {
      services: [
        {
          id: backendPrimary.id
          priority: 1
          weight: 1
        }
        {
          id: backendSecondary.id
          priority: 2
          weight: 1
        }
      ]
    }
  }
}

resource backendEmbeddings 'Microsoft.ApiManagement/service/backends@2024-05-01' = if (stage >= 3) {
  parent: apim
  name: 'backend-embeddings'
  properties: {
    title: 'Embeddings for the semantic cache'
    protocol: 'http'
    url: 'https://${primaryFoundryName}.openai.azure.com/openai/deployments/embeddings/embeddings'
  }
}

resource backendContentSafety 'Microsoft.ApiManagement/service/backends@2024-05-01' = if (stage >= 4) {
  parent: apim
  name: 'content-safety'
  properties: {
    title: 'Azure AI Content Safety'
    protocol: 'http'
    url: 'https://${contentSafetyName}.cognitiveservices.azure.com'
    credentials: {
      // The portal and the official samples set this; the Bicep types do not list it yet.
      #disable-next-line BCP037
      managedIdentity: {
        resource: 'https://cognitiveservices.azure.com'
      }
    }
  }
}

// ---------------------------------------------------------------- the model API
// The shape the wizard makes with "Azure OpenAI v1" and the base path "ai": https://<gateway>/ai/openai/v1/chat/completions.
// The wizard imports 61 operations; the lab keeps the three the videos use.
resource modelApi 'Microsoft.ApiManagement/service/apis@2024-05-01' = {
  parent: apim
  name: 'ai-models'
  properties: {
    displayName: 'AI models'
    description: 'One endpoint for every model. Callers use a gateway key, never a model key.'
    path: 'ai'
    protocols: [ 'https' ]
    subscriptionRequired: true
    // api-key is the header the wizard sets, and the one the Azure OpenAI client libraries send.
    subscriptionKeyParameterNames: {
      header: 'api-key'
      query: 'subscription-key'
    }
  }
}

resource chatOperation 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = {
  parent: modelApi
  name: 'chat-completions'
  properties: {
    displayName: 'Creates a chat completion.'
    method: 'POST'
    urlTemplate: '/openai/v1/chat/completions'
  }
}

resource responsesOperation 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = {
  parent: modelApi
  name: 'responses'
  properties: {
    displayName: 'Creates a model response.'
    method: 'POST'
    urlTemplate: '/openai/v1/responses'
  }
}

resource embeddingsOperation 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = {
  parent: modelApi
  name: 'embeddings'
  properties: {
    displayName: 'Creates an embedding vector representing the input text.'
    method: 'POST'
    urlTemplate: '/openai/v1/embeddings'
  }
}

var apiTemplate = loadTextContent('../../policies/api-policy.xml')
var apiPolicyXml = replace(replace(replace(replace(replace(replace(apiTemplate,
  '[content-safety]', stage >= 4 ? loadTextContent('../../policies/snippets/content-safety.xml') : ''),
  '[token-metric]', stage >= 2 ? loadTextContent('../../policies/snippets/token-metric.xml') : ''),
  '[cache-lookup]', stage >= 3 ? loadTextContent('../../policies/snippets/cache-lookup.xml') : ''),
  '[inbound-backend]', stage >= 3 ? '' : loadTextContent('../../policies/snippets/backend-single.xml')),
  '[backend]', stage >= 3 ? loadTextContent('../../policies/snippets/backend-pool.xml') : '<base />'),
  '[cache-store]', stage >= 3 ? loadTextContent('../../policies/snippets/cache-store.xml') : '')

resource modelApiPolicy 'Microsoft.ApiManagement/service/apis/policies@2024-05-01' = {
  parent: modelApi
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: apiPolicyXml
  }
  dependsOn: [
    backendPrimary
    backendSecondary
    pool
    backendEmbeddings
    backendContentSafety
    externalCache
  ]
}

// ---------------------------------------------------------------- one product and one key per team
var teams = [
  {
    name: 'team-red'
    displayName: 'Team Red'
    tokensPerMinute: '1000'
    tokenQuota: '5000'
  }
  {
    name: 'team-blue'
    displayName: 'Team Blue'
    tokensPerMinute: '10000'
    tokenQuota: '100000'
  }
]

resource products 'Microsoft.ApiManagement/service/products@2024-05-01' = [for team in teams: {
  parent: apim
  name: team.name
  properties: {
    displayName: team.displayName
    description: 'The ${team.displayName} AI budget'
    subscriptionRequired: true
    approvalRequired: false
    // The portal's default. Published only puts the product in the developer portal: the gateway serves its APIs either way.
    state: 'notPublished'
  }
}]

resource productApis 'Microsoft.ApiManagement/service/products/apis@2024-05-01' = [for (team, i) in teams: {
  parent: products[i]
  name: modelApi.name
}]

resource subscriptions 'Microsoft.ApiManagement/service/subscriptions@2024-05-01' = [for (team, i) in teams: {
  parent: apim
  name: '${team.name}-key'
  properties: {
    displayName: '${team.displayName} key'
    scope: products[i].id
    state: 'active'
  }
}]

// Token limits live on the products (stage 2): one counter per team key.
var productTemplate = loadTextContent('../../policies/product-token-limit.xml')

resource productPolicies 'Microsoft.ApiManagement/service/products/policies@2024-05-01' = [for (team, i) in teams: if (stage >= 2) {
  parent: products[i]
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: replace(replace(productTemplate, '[tokens-per-minute]', team.tokensPerMinute), '[token-quota]', team.tokenQuota)
  }
}]

// ---------------------------------------------------------------- monitoring (stage 2)
resource appInsights 'Microsoft.Insights/components@2020-02-02' existing = if (stage >= 2) {
  name: appInsightsName
}

resource logger 'Microsoft.ApiManagement/service/loggers@2024-05-01' = if (stage >= 2) {
  parent: apim
  name: 'app-insights'
  properties: {
    loggerType: 'applicationInsights'
    description: 'Application Insights of the lab'
    resourceId: appInsights.id
    credentials: {
      #disable-next-line BCP318
      instrumentationKey: appInsights.properties.InstrumentationKey
    }
  }
}

resource apiDiagnostics 'Microsoft.ApiManagement/service/apis/diagnostics@2024-05-01' = if (stage >= 2) {
  parent: modelApi
  name: 'applicationinsights'
  properties: {
    loggerId: logger.id
    alwaysLog: 'allErrors'
    sampling: {
      samplingType: 'fixed'
      percentage: 100
    }
    metrics: true // needed for llm-emit-token-metric
    verbosity: 'information'
  }
}

resource gatewayLogs 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (stage >= 2) {
  name: 'gateway-logs-to-log-analytics'
  scope: apim
  properties: {
    workspaceId: workspaceId
    logAnalyticsDestinationType: 'Dedicated'
    logs: [
      {
        categoryGroup: 'allLogs'
        enabled: true
      }
    ]
  }
}

// ---------------------------------------------------------------- semantic cache (stage 3)
resource redis 'Microsoft.Cache/redisEnterprise@2025-07-01' existing = if (stage >= 3) {
  name: redisName
}

resource redisDatabase 'Microsoft.Cache/redisEnterprise/databases@2025-07-01' existing = if (stage >= 3) {
  parent: redis
  name: 'default'
}

resource externalCache 'Microsoft.ApiManagement/service/caches@2024-05-01' = if (stage >= 3) {
  parent: apim
  name: 'default'
  properties: {
    #disable-next-line BCP318 BCP422
    connectionString: '${redis.properties.hostName}:10000,password=${redisDatabase.listKeys().primaryKey},ssl=True,abortConnect=False'
    useFromLocation: 'default'
    description: 'Azure Managed Redis for the semantic cache'
  }
}

// ---------------------------------------------------------------- MCP server (stage 4)
// A mock Orders API: the gateway answers with fixed JSON, no backend needed. The MCP server turns its operations into tools.
var mockTemplate = loadTextContent('../../policies/mock-operation.xml')

resource ordersApi 'Microsoft.ApiManagement/service/apis@2024-05-01' = if (ordersApiOn) {
  parent: apim
  name: 'orders-api'
  properties: {
    displayName: 'Orders API (mock)'
    path: 'orders'
    protocols: [ 'https' ]
    subscriptionRequired: true
    subscriptionKeyParameterNames: {
      header: 'Ocp-Apim-Subscription-Key'
      query: 'subscription-key'
    }
  }
}

resource getMenu 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = if (ordersApiOn) {
  parent: ordersApi
  name: 'get-menu'
  properties: {
    displayName: 'Get the menu'
    description: 'Returns today\'s menu with prices.'
    method: 'GET'
    urlTemplate: '/menu'
  }
}

resource getMenuPolicy 'Microsoft.ApiManagement/service/apis/operations/policies@2024-05-01' = if (ordersApiOn) {
  parent: getMenu
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: replace(mockTemplate, '[body]', '{"menu":[{"item":"Sourdough loaf","price":6.5},{"item":"Butter croissant","price":3.2},{"item":"Cinnamon roll","price":4.0}]}')
  }
}

resource getOrder 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = if (ordersApiOn) {
  parent: ordersApi
  name: 'get-order-status'
  properties: {
    displayName: 'Get the status of an order'
    description: 'Returns the status of one order by its id.'
    method: 'GET'
    urlTemplate: '/orders/{orderId}'
    templateParameters: [
      {
        name: 'orderId'
        required: true
        type: 'string'
        description: 'The order id, for example 1042'
      }
    ]
  }
}

resource getOrderPolicy 'Microsoft.ApiManagement/service/apis/operations/policies@2024-05-01' = if (ordersApiOn) {
  parent: getOrder
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: replace(mockTemplate, '[body]', '{"orderId":"1042","status":"baking","readyInMinutes":12}')
  }
}

resource mcpServer 'Microsoft.ApiManagement/service/apis@2025-09-01-preview' = if (stage >= 4) {
  parent: apim
  name: 'orders-mcp'
  properties: {
    type: 'mcp'
    displayName: 'Orders MCP server'
    description: 'The Orders API as tools for AI agents.'
    path: 'orders-mcp'
    protocols: [ 'https' ]
    subscriptionRequired: true
  }
  dependsOn: [
    getMenu
    getOrder
  ]
}

resource menuTool 'Microsoft.ApiManagement/service/apis/tools@2025-09-01-preview' = if (stage >= 4) {
  parent: mcpServer
  name: 'get-menu'
  properties: {
    displayName: 'get_menu'
    description: 'Returns today\'s menu with prices.'
    operationId: getMenu.id
  }
}

resource orderTool 'Microsoft.ApiManagement/service/apis/tools@2025-09-01-preview' = if (stage >= 4) {
  parent: mcpServer
  name: 'get-order-status'
  properties: {
    displayName: 'get_order_status'
    description: 'Returns the status of one order by its id.'
    operationId: getOrder.id
  }
}

// ---------------------------------------------------------------- the products that expose the MCP server and its backing API to the teams
// The key travels from the MCP server to the API behind it, so the key's product must include both.
resource productMcp 'Microsoft.ApiManagement/service/products/apis@2024-05-01' = [for (team, i) in teams: if (stage >= 4) {
  parent: products[i]
  name: mcpServer.name
}]

resource productOrders 'Microsoft.ApiManagement/service/products/apis@2024-05-01' = [for (team, i) in teams: if (stage >= 4) {
  parent: products[i]
  name: ordersApi.name
}]
