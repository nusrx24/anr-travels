<#
.SYNOPSIS
  Sets ONE secret in functions\.secret.local (local emulator only) without
  showing it: hidden typing, nothing echoed, other lines kept unchanged.

.EXAMPLE
  .\scripts\set-local-secret.ps1 -Name TINYURL_API_TOKEN
  .\scripts\set-local-secret.ps1 -Name TINYURL_API_TOKEN -Clear   # back to not-set

.NOTES
  The file is ignored by Git. Never paste secrets into chat, code,
  screenshots or logs. For staging/production use instead:
    firebase.cmd functions:secrets:set <NAME> --project <project-id>
#>
param(
  [Parameter(Mandatory = $true)]
  [ValidateSet('TINYURL_API_TOKEN', 'NOTIFYLK_USER_ID', 'NOTIFYLK_API_KEY',
    'SMS_TEST_RECIPIENTS')]
  [string]$Name,
  [switch]$Clear
)
$ErrorActionPreference = 'Stop'
$file = Join-Path $PSScriptRoot '..\functions\.secret.local'
if (-not (Test-Path $file)) { New-Item -ItemType File -Path $file | Out-Null }

if ($Clear) {
  $value = 'not-set'
} else {
  $secure = Read-Host "Enter $Name (typing is hidden)" -AsSecureString
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try {
    $value = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
  } finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  }
  if ([string]::IsNullOrWhiteSpace($value) -or $value -match '[\r\n]') {
    Write-Host 'Nothing changed: the value was empty or had a line break.'
    exit 1
  }
}

$lines = [System.Collections.Generic.List[string]]::new()
foreach ($l in [IO.File]::ReadAllLines((Resolve-Path $file))) { $lines.Add($l) }
$found = $false
for ($i = 0; $i -lt $lines.Count; $i++) {
  if ($lines[$i] -match "^\s*$Name\s*=") { $lines[$i] = "$Name=$value"; $found = $true }
}
if (-not $found) { $lines.Add("$Name=$value") }
[IO.File]::WriteAllText((Resolve-Path $file), (($lines -join "`n") + "`n"),
  (New-Object Text.UTF8Encoding $false))
$value = $null
Write-Host "$Name saved in functions\.secret.local (not shown). Restart the emulators to use it."
