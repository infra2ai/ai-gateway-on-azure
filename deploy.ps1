<#
.SYNOPSIS
  Build the AI Gateway lab in your Azure subscription.

.EXAMPLE
  ./deploy.ps1                   # everything the four videos use (stage 4)
  ./deploy.ps1 -Stage 0          # what the videos do not build on camera: the start of video 1
  ./deploy.ps1 -Stage 2          # the lab as it stands at the end of video 2: the start of video 3

.PARAMETER Group           Resource group (default rg-aigw-lab).
.PARAMETER Location        Region of the gateway, the monitoring and the primary model (default eastus).
.PARAMETER Email           Shown in gateway notifications (default: your Azure sign-in).
.PARAMETER WithSecondary   Bring the second region in early (video 3).
.PARAMETER WithCache       Bring Redis and the embeddings model in early (video 3).
.PARAMETER WithSafety      Bring Content Safety in early (video 4).
.PARAMETER WithOrders      Bring the mock Orders API in early (video 4 turns it into an MCP server).
.PARAMETER LockModels      Switch the models' own keys off even below stage 1.
.PARAMETER Metrics         Keep token metrics with dimensions even below stage 2.
.PARAMETER ConfigOnly      Only write client/config.json for a lab that already exists.

  LockModels and Metrics are for topping up a lab you built by hand: for example
  ./deploy.ps1 -Stage 0 -WithSecondary -WithCache -LockModels -Metrics
  adds the second region and the cache without switching off what videos 1 and 2 turned on.

  Cost while it runs: about $5 a day, nearly all of it API Management Basic v2. Run ./cleanup.ps1 when you are done.
#>
[CmdletBinding()]
param(
  [ValidateRange(0, 4)][int]$Stage = 4,
  [string]$Group = 'rg-aigw-lab',
  [string]$Location = 'eastus',
  [string]$Email = '',
  [switch]$WithSecondary,
  [switch]$WithCache,
  [switch]$WithSafety,
  [switch]$WithOrders,
  [switch]$LockModels,
  [switch]$Metrics,
  [switch]$ConfigOnly
)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

az account show 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Sign in first: az login' }
$sub = az account show --query id -o tsv
if (-not $Email) {
  $Email = az account show --query user.name -o tsv
  if ($Email -notlike '*@*') { $Email = 'lab@example.com' }
}

if (-not $ConfigOnly) {
  $extra = @()
  if ($WithSecondary) { $extra += 'withSecondary=true' }
  if ($WithCache) { $extra += 'withRedis=true', 'withEmbeddings=true' }
  if ($WithSafety) { $extra += 'withContentSafety=true' }
  if ($WithOrders) { $extra += 'withOrdersApi=true' }
  if ($LockModels) { $extra += 'lockModelKeys=true' }
  if ($Metrics) { $extra += 'metricsWithDimensions=true' }
  Write-Host "Deploying stage $Stage to $Group in $Location ..."
  az group create -n $Group -l $Location -o none
  if ($LASTEXITCODE -ne 0) { throw 'Could not create the resource group' }
  az deployment group create -g $Group -n "aigw-stage$Stage" -f infra/main.bicep `
    -p stage=$Stage location=$Location publisherEmail=$Email @extra -o none
  if ($LASTEXITCODE -ne 0) { throw 'The deployment failed' }
}

$apim = az resource list -g $Group --resource-type Microsoft.ApiManagement/service --query '[0].name' -o tsv
if ((($Stage -eq 0) -and (-not $ConfigOnly)) -or (-not $apim)) {
  Write-Host "Stage $Stage builds no gateway: you create it in video 1. Nothing to configure for the live view."
  return
}

function Get-TeamKey([string]$name) {
  az rest -m post -u "https://management.azure.com/subscriptions/$sub/resourceGroups/$Group/providers/Microsoft.ApiManagement/service/$apim/subscriptions/$name/listSecrets?api-version=2024-05-01" --query primaryKey -o tsv
}
$gateway = az apim show -g $Group -n $apim --query gatewayUrl -o tsv
$redKey = Get-TeamKey 'team-red-key'
$blueKey = Get-TeamKey 'team-blue-key'
[ordered]@{
  gateway  = $gateway
  model    = 'chat'
  chatPath = '/ai/openai/v1/chat/completions'
  mcpPath  = '/orders-mcp/mcp'
  teams    = [ordered]@{
    red  = @{ key = $redKey }
    blue = @{ key = $blueKey }
  }
} | ConvertTo-Json -Depth 5 | Set-Content -Path client/config.json -Encoding utf8

# One question through the gateway. Right after a deployment a 401 or 403 can be role assignments still spreading,
# so it tries three times. A 500 can mean the running gateway has not picked up a backend yet: see scripts/repair.ps1.
function Ask-Once {
  $body = '{"model":"chat","messages":[{"role":"user","content":"Reply with one word."}],"max_completion_tokens":20}'
  try {
    (Invoke-WebRequest -Method Post -Uri "$gateway/ai/openai/v1/chat/completions" -Headers @{ 'api-key' = $blueKey } `
      -ContentType 'application/json' -Body $body -SkipHttpErrorCheck -TimeoutSec 90).StatusCode
  } catch { 0 }
}
Write-Host 'Checking that the gateway answers ...'
$code = 0
foreach ($attempt in 1..3) {
  $code = Ask-Once
  if ($code -eq 200) { break }
  if ($attempt -lt 3) { Start-Sleep -Seconds 20 }
}
if ($code -eq 500) {
  Write-Host 'HTTP 500. If the gateway has not picked up a backend yet, saving it again fixes that ...'
  try { & "$PSScriptRoot/scripts/repair.ps1" -Group $Group } catch { Write-Host $_.Exception.Message }
  foreach ($attempt in 1..3) {
    Start-Sleep -Seconds 20
    $code = Ask-Once
    if ($code -eq 200) { break }
  }
}
if ($code -eq 200) {
  Write-Host 'The gateway answers (HTTP 200).'
} else {
  Write-Host "WARNING: the gateway answered HTTP $code. The lab is deployed, but a call through it does not work yet."
  Write-Host 'Wait a few minutes, then try ./scripts/ask.ps1 blue "hello". If it still fails, see "A 500 right after deploying" in the README.'
}

Write-Host ''
Write-Host "Ready. Gateway: $gateway"
Write-Host 'Live view:      python3 client/app.py   then open http://localhost:8000'
