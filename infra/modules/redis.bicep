// Azure Managed Redis: the vector store behind semantic caching (video 3).
// RediSearch can only be switched on when the cache is created, and API Management needs access keys.

param name string
param location string

resource redis 'Microsoft.Cache/redisEnterprise@2025-07-01' = {
  name: name
  location: location
  sku: { name: 'Balanced_B0' } // smallest size, not highly available
  properties: {
    minimumTlsVersion: '1.2'
    publicNetworkAccess: 'Enabled'
  }
}

resource database 'Microsoft.Cache/redisEnterprise/databases@2025-07-01' = {
  parent: redis
  name: 'default'
  properties: {
    clientProtocol: 'Encrypted'
    port: 10000
    clusteringPolicy: 'EnterpriseCluster' // required by RediSearch
    evictionPolicy: 'NoEviction'          // required by RediSearch
    modules: [
      { name: 'RediSearch' }
    ]
    accessKeysAuthentication: 'Enabled'   // API Management cannot use Entra to reach this cache
  }
}

output name string = redis.name
output hostName string = redis.properties.hostName
