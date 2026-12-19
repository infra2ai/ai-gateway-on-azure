// What the gateway's managed identity is allowed to do. No keys anywhere.
//   Foundry User              -> call the model deployments (chat, embeddings). The role the Microsoft Foundry wizard of
//                                video 1 assigns (older docs and the wizard's own text call it "Azure AI User").
//                                A narrower option for production: Cognitive Services OpenAI User.
//   Cognitive Services User   -> call Azure AI Content Safety

param principalId string

@description('Names of the Foundry resources that host the model deployments.')
param modelAccountNames array

@description('Name of the Content Safety resource, or empty when it does not exist yet.')
param contentSafetyName string = ''

var foundryUserRoleId = '53ca6127-db72-4b80-b1b0-d745d6d5456d'
var cognitiveServicesUserRoleId = 'a97b65f3-24c7-4388-baec-2e87135dc908'

resource modelAccounts 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = [for accountName in modelAccountNames: {
  name: accountName
}]

resource foundryUser 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for (accountName, i) in modelAccountNames: {
  name: guid(modelAccounts[i].id, principalId, foundryUserRoleId)
  scope: modelAccounts[i]
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', foundryUserRoleId)
    principalId: principalId
    principalType: 'ServicePrincipal'
  }
}]

resource contentSafety 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = if (!empty(contentSafetyName)) {
  name: contentSafetyName
}

resource contentSafetyUser 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(contentSafetyName)) {
  name: guid(contentSafety.id, principalId, cognitiveServicesUserRoleId)
  scope: contentSafety
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', cognitiveServicesUserRoleId)
    principalId: principalId
    principalType: 'ServicePrincipal'
  }
}
