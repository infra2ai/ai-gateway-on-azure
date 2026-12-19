<#
.SYNOPSIS
  Delete the lab and purge the soft-deleted names, so you can build it again.
.EXAMPLE
  ./cleanup.ps1                  # resource group rg-aigw-lab
  ./cleanup.ps1 -Group my-lab
#>
[CmdletBinding()]
param([string]$Group = 'rg-aigw-lab')
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

az account show 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Sign in first: az login' }
if ((az group exists -n $Group) -ne 'true') { Write-Host "$Group does not exist. Nothing to do."; return }

# Write down what needs a purge before the group is gone.
$apims = @(az apim list -g $Group --query '[].[name,location]' -o json | ConvertFrom-Json)
$accounts = @(az cognitiveservices account list -g $Group --query '[].[name,location]' -o json | ConvertFrom-Json)
$gateways = @(az apim list -g $Group --query '[].gatewayUrl' -o json | ConvertFrom-Json)

Write-Host "Deleting $Group (a few minutes) ..."
az group delete -n $Group --yes
# Seen once: the resources were gone but an empty group stayed behind. Deleting it again is instant.
if ((az group exists -n $Group) -eq 'true') { az group delete -n $Group --yes }

# Deleted API Management instances and Foundry / Content Safety resources are kept for 48 hours. Purge them now.
foreach ($a in $apims) { Write-Host "Purging API Management $($a[0])"; az apim deletedservice purge --service-name $a[0] --location $a[1] }
foreach ($c in $accounts) { Write-Host "Purging $($c[0])"; az cognitiveservices account purge -g $Group -n $c[0] -l $c[1] }

# client/config.json belongs to one lab: remove it only if it points at the gateway that was just deleted.
$config = 'client/config.json'
if (Test-Path $config) {
  $current = (Get-Content $config -Raw | ConvertFrom-Json).gateway
  if ($current -and ($gateways -contains $current)) { Remove-Item $config }
}
Write-Host 'Done.'
