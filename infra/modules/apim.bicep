// API Management, Basic v2: the AI gateway (video 1).
// Basic v2: the entry tier of the v2 platform. It has an SLA (the Developer tier has none), deploys in minutes, includes
// 10 million requests a month and supports every policy this series uses. (The classic Basic tier costs about the same.)
// The Azure CLI cannot create v2 tiers yet, which is why the lab uses Bicep.

param name string
param location string
param publisherEmail string
param publisherName string

resource apim 'Microsoft.ApiManagement/service@2024-05-01' = {
  name: name
  location: location
  sku: {
    name: 'BasicV2'
    capacity: 1
  }
  identity: { type: 'SystemAssigned' } // the gateway signs in to the models and to Content Safety with this identity
  properties: {
    publisherEmail: publisherEmail
    publisherName: publisherName
  }
}

output name string = apim.name
output principalId string = apim.identity.principalId
output gatewayUrl string = apim.properties.gatewayUrl
