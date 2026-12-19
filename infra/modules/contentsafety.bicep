// Azure AI Content Safety: classifies prompts and responses (video 4).
// Prompt Shields (jailbreak detection) is only offered in some regions: use East US or Southeast Asia.

param name string
param location string

@allowed([ 'F0', 'S0' ])
@description('S0 is pay per use: $0.375 per 1,000 text records in East US. F0 is free but allows about 5 calls a second, and the gateway makes two calls per request, so it blocks real traffic.')
param skuName string = 'S0'

resource contentSafety 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: name
  location: location
  kind: 'ContentSafety'
  sku: { name: skuName }
  identity: { type: 'SystemAssigned' }
  properties: {
    customSubDomainName: name
    publicNetworkAccess: 'Enabled'
  }
}

output id string = contentSafety.id
output name string = contentSafety.name
output endpoint string = 'https://${contentSafety.name}.cognitiveservices.azure.com'
