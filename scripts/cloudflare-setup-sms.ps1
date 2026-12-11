<#
.SYNOPSIS
  Securely sets Notify.lk (and optional TinyURL) Cloudflare Worker Secrets
  without saving or printing credentials in terminal history, chat, or Git.

.EXAMPLE
  .\scripts\cloudflare-setup-sms.ps1
#>
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
Set-Location $root

function Read-SecretText([string]$Prompt, [bool]$Optional = $false) {
  $secure = Read-Host $Prompt -AsSecureString
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try {
    $value = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr).Trim()
    if (-not $Optional -and [string]::IsNullOrWhiteSpace($value)) {
      throw "$Prompt cannot be empty."
    }
    return $value
  } finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  }
}

Write-Host '=== ANR Travels · Cloudflare Worker Notify.lk Secret Setup ===' -ForegroundColor Cyan
Write-Host 'Inputs are hidden and sent directly to Cloudflare Worker Secrets.'
Write-Host ''

$userId = Read-SecretText 'Notify.lk User ID (from app.notify.lk -> API)'
$apiKey = Read-SecretText 'Notify.lk API Key (use a freshly regenerated key)'
$testPhone = Read-SecretText 'Approved test mobile number (e.g. 0771234567; press Enter to skip)' $true
$tinyToken = Read-SecretText 'TinyURL API Token (optional; press Enter to skip)' $true

Write-Host ''
Write-Host 'Uploading NOTIFYLK_USER_ID...'
$userId | npx wrangler secret put NOTIFYLK_USER_ID
if ($LASTEXITCODE -ne 0) { throw 'Failed to set NOTIFYLK_USER_ID.' }

Write-Host 'Uploading NOTIFYLK_API_KEY...'
$apiKey | npx wrangler secret put NOTIFYLK_API_KEY
if ($LASTEXITCODE -ne 0) { throw 'Failed to set NOTIFYLK_API_KEY.' }

if (-not [string]::IsNullOrWhiteSpace($testPhone)) {
  Write-Host 'Uploading SMS_TEST_RECIPIENTS...'
  $testPhone | npx wrangler secret put SMS_TEST_RECIPIENTS
  if ($LASTEXITCODE -ne 0) { throw 'Failed to set SMS_TEST_RECIPIENTS.' }
}

if (-not [string]::IsNullOrWhiteSpace($tinyToken)) {
  Write-Host 'Uploading TINYURL_API_TOKEN...'
  $tinyToken | npx wrangler secret put TINYURL_API_TOKEN
  if ($LASTEXITCODE -ne 0) { throw 'Failed to set TINYURL_API_TOKEN.' }
}

Write-Host ''
Write-Host 'Done! Current Worker secrets:' -ForegroundColor Green
npx wrangler secret list
Write-Host ''
Write-Host 'Next step: ask Antigravity to switch SMS_MODE to "test" (recommended first) or "production" in wrangler.jsonc and deploy.' -ForegroundColor Yellow

