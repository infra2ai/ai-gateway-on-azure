// AI Gateway on Azure: the lab for all four videos, in one template.
//
//   stage 0  What the videos do not build on camera: monitoring, the model resource and its deployment.
//   stage 1  Video 1: API Management (Basic v2), the model imported as an API, keyless access, one product and key per team.
//   stage 2  Video 2: token limits, token metrics, Application Insights logging.
//   stage 3  Video 3: second region, backend pool with circuit breaker, semantic cache on Redis.
//   stage 4  Video 4: content safety and an MCP server.
//
// Every stage includes the stages before it, so you can start at any video: deploy the stage before it.

targetScope = 'resourceGroup'

@minValue(0)
@maxValue(4)
@description('How far to build. 0 = prerequisites only, N = the lab as it is at the end of video N.')
param stage int = 4

@description('Region of API Management, monitoring, the primary model and the cache. East US is the cheapest and has Prompt Shields.')
param location string = 'eastus'

@description('Region of the second model deployment (video 3).')
param secondaryLocation string = 'swedencentral'

param suffix string = uniqueString(resourceGroup().id)

@description('Shown in API Management notifications. Any valid address.')
param publisherEmail string = 'lab@example.com'
param publisherName string = 'AI Gateway Lab'

@description('Chat model. Retires 2027-09-21: check the model retirement page before you rely on it.')
param chatModel string = 'gpt-5.4-nano'
param chatModelVersion string = '2026-03-17'
param embeddingsModel string = 'text-embedding-3-small'
param embeddingsModelVersion string = '1'

@description('Capacity of the chat deployments in units of 1,000 tokens per minute.')
param chatCapacity int = 50
param embeddingsCapacity int = 50

@description('S0 is pay per use, a few cents for the whole series. F0 is free but throttles at about 5 calls a second, and the gateway fails closed.')
param contentSafetySku string = 'S0'

// Each part can also be switched on early, for example to have the cache ready before video 3.
param withSecondary bool = stage >= 3
param withEmbeddings bool = stage >= 3
param withRedis bool = stage >= 3
param withContentSafety bool = stage >= 4
@description('The mock Orders API that video 4 turns into an MCP server. Below stage 4 it is only made when you ask for it.')
param withOrdersApi bool = false

// Two settings that a video switches on. They are parameters so that a lab you built by hand can be topped up
// with, say, the second region without this template switching them off again.
@description('Switch the models\' own keys off, so the gateway is the only way in. On from stage 1.')
param lockModelKeys bool = stage >= 1
@description('Keep token metrics with their dimensions in Application Insights. On from stage 2.')
param metricsWithDimensions bool = stage >= 2

var eusFoundryName = 'aif-aigw-eus-${suffix}'
var swcFoundryName = 'aif-aigw-swc-${suffix}'
var contentSafetyName = 'cs-aigw-${suffix}'
var redisName = 'redis-aigw-${suffix}'

var chatDeployment = {
  name: 'chat'
  model: chatModel
  version: chatModelVersion
  skuName: 'GlobalStandard'
  capacity: chatCapacity
}
var embeddingsDeployment = {
  name: 'embeddings'
  model: embeddingsModel
  version: embeddingsModelVersion
  skuName: 'GlobalStandard'
  capacity: embeddingsCapacity
}

module monitor 'modules/monitor.bicep' = {
  name: 'monitor'
  params: {
    location: location
    suffix: suffix
    customMetricsWithDimensions: metricsWithDimensions
  }
}

module foundryPrimary 'modules/foundry.bicep' = {
  name: 'foundry-primary'
  params: {
    name: eusFoundryName
    location: location
    disableLocalAuth: lockModelKeys
    deployments: concat([ chatDeployment ], withEmbeddings ? [ embeddingsDeployment ] : [])
  }
}

module foundrySecondary 'modules/foundry.bicep' = if (withSecondary) {
  name: 'foundry-secondary'
  params: {
    name: swcFoundryName
    location: secondaryLocation
    disableLocalAuth: lockModelKeys
    deployments: [ chatDeployment ]
  }
}

module contentSafety 'modules/contentsafety.bicep' = if (withContentSafety) {
  name: 'content-safety'
  params: {
    name: contentSafetyName
    location: location
    skuName: contentSafetySku
  }
}

module redis 'modules/redis.bicep' = if (withRedis) {
  name: 'redis'
  params: {
    name: redisName
    location: location
  }
}

var apimName = 'apim-aigw-${suffix}'
// The gateway's identity gets its role on the second model and on Content Safety from stage 3 and 4: the videos show
// that step, so a lab topped up early with those resources does not have it yet.
var modelAccountNames = withSecondary && stage >= 3 ? [ eusFoundryName, swcFoundryName ] : [ eusFoundryName ]

module apim 'modules/apim.bicep' = if (stage >= 1) {
  name: 'apim'
  params: {
    name: apimName
    location: location
    publisherEmail: publisherEmail
    publisherName: publisherName
  }
}

module roles 'modules/roles.bicep' = if (stage >= 1) {
  name: 'roles'
  params: {
    principalId: apim!.outputs.principalId
    modelAccountNames: modelAccountNames
    contentSafetyName: withContentSafety && stage >= 4 ? contentSafetyName : ''
  }
  dependsOn: [
    foundryPrimary
    foundrySecondary
    contentSafety
  ]
}

module gateway 'modules/apim-gateway.bicep' = if (stage >= 1) {
  name: 'gateway'
  params: {
    apimName: apimName
    #disable-next-line BCP329
    stage: stage
    primaryFoundryName: eusFoundryName
    secondaryFoundryName: withSecondary ? swcFoundryName : ''
    appInsightsName: monitor.outputs.appInsightsName
    workspaceId: monitor.outputs.workspaceId
    redisName: withRedis ? redisName : ''
    contentSafetyName: withContentSafety ? contentSafetyName : ''
    withOrdersApi: withOrdersApi
  }
  dependsOn: [
    apim
    roles
    redis
  ]
}

output primaryFoundryName string = foundryPrimary.outputs.name
output primaryEndpoint string = foundryPrimary.outputs.endpoint
output secondaryFoundryName string = withSecondary ? swcFoundryName : ''
output appInsightsName string = monitor.outputs.appInsightsName
output workspaceName string = monitor.outputs.workspaceName
output apimName string = stage >= 1 ? apimName : ''
output gatewayUrl string = stage >= 1 ? apim!.outputs.gatewayUrl : ''
