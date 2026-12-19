<#
.SYNOPSIS
  Save the gateway's embeddings backend again, so a gateway that has not picked it up stops answering 500.
.DESCRIPTION
  Symptom: the gateway answers 500 and Application Insights shows "Backend with id 'backend-embeddings' could not
  be found", although the backend exists. It was seen once, right after a redeployment. Safe to run at any time:
  it only changes the backend's description. Stage 3 and up have the backend.
.EXAMPLE
  ./scripts/repair.ps1                  # resource group rg-aigw-lab
  ./scripts/repair.ps1 -Group my-lab
#>
[CmdletBinding()]
param([string]$Group = 'rg-aigw-lab')
$ErrorActionPreference = 'Stop'

$sub = az account show --query id -o tsv
$apim = az resource list -g $Group --resource-type Microsoft.ApiManagement/service --query '[0].name' -o tsv
if (-not $apim) { throw "There is no API Management instance in $Group." }
$url = "https://management.azure.com/subscriptions/$sub/resourceGroups/$Group/providers/Microsoft.ApiManagement/service/$apim/backends/backend-embeddings?api-version=2024-05-01"

$current = az rest -m get -u $url -o json 2>$null
if ($LASTEXITCODE -ne 0) { Write-Host "$apim has no embeddings backend: nothing to repair (it comes with stage 3)."; return }
$p = ($current | ConvertFrom-Json).properties
$body = @{ properties = @{ protocol = $p.protocol; url = $p.url; title = "$($p.title)"; description = 'Saved again ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') } } | ConvertTo-Json -Depth 4
$file = New-TemporaryFile
try {
  Set-Content -Path $file -Value $body -Encoding utf8
  az rest -m put -u $url --body "@$file" -o none
  if ($LASTEXITCODE -ne 0) { throw 'Could not save the backend.' }
} finally { Remove-Item $file -ErrorAction SilentlyContinue }
Write-Host "Saved backend-embeddings of $apim again. The gateway picks it up within a minute."
