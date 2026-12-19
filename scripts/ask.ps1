<#
.SYNOPSIS
  Ask the model through the gateway as one team. Shows the status line and the headers next to the answer.
.EXAMPLE
  ./scripts/ask.ps1 red "Reply with exactly five words about bread."
  ./scripts/ask.ps1 blue "What is the capital of France?" -MaxTokens 200
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory, Position = 0)][ValidateSet('red', 'blue')][string]$Team,
  [Parameter(Mandatory, Position = 1)][string]$Prompt,
  [int]$MaxTokens = 120
)
$ErrorActionPreference = 'Stop'
$configPath = Join-Path $PSScriptRoot '../client/config.json'
if (-not (Test-Path $configPath)) { throw 'No client/config.json yet: run ./deploy.ps1 -ConfigOnly' }
$cfg = Get-Content $configPath -Raw | ConvertFrom-Json

$body = @{ model = 'chat'; messages = @(@{ role = 'user'; content = $Prompt }); max_completion_tokens = $MaxTokens } | ConvertTo-Json -Depth 5
$r = Invoke-WebRequest -Method Post -Uri "$($cfg.gateway)/ai/openai/v1/chat/completions" -Headers @{ 'api-key' = $cfg.teams.$Team.key } `
  -ContentType 'application/json' -Body $body -SkipHttpErrorCheck

"HTTP $($r.StatusCode)"
$r.Headers.GetEnumerator() | ForEach-Object { '{0}: {1}' -f $_.Key, ($_.Value -join ',') }
''
$r.Content
