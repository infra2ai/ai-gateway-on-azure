// A Microsoft Foundry resource (kind AIServices) with model deployments.
// Keys can be switched off (disableLocalAuth) so that only Microsoft Entra identities can call the model:
// API Management uses its managed identity, nobody holds a model key.

param name string
param location string

@description('true = no API keys, Entra only. Video 1 turns this on after the managed-identity call works.')
param disableLocalAuth bool = false

@description('Deployments to create: [{ name, model, version, skuName, capacity }]. Capacity is in units of 1,000 tokens per minute.')
param deployments array = []

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: name
  location: location
  kind: 'AIServices'
  sku: { name: 'S0' }
  identity: { type: 'SystemAssigned' }
  properties: {
    customSubDomainName: name // Entra authentication needs a custom subdomain
    publicNetworkAccess: 'Enabled'
    disableLocalAuth: disableLocalAuth
    allowProjectManagement: true
  }
}

// One at a time: parallel deployments on one account can conflict.
@batchSize(1)
resource deployment 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = [for d in deployments: {
  parent: account
  name: d.name
  sku: {
    name: d.skuName
    capacity: d.capacity
  }
  properties: {
    model: {
      format: 'OpenAI'
      name: d.model
      version: d.version
    }
  }
}]

output id string = account.id
output name string = account.name
output endpoint string = 'https://${account.name}.openai.azure.com/'
