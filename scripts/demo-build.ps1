<#
.SYNOPSIS
  Builds (or rebuilds) the CUSTOMER DEMONSTRATION dataset in .\demo-data.

.DESCRIPTION
  Runs on separate emulator ports, so your working emulators and the
  .\emulator-backup folder are never touched. Asks for ONE demo password
  (hidden) for both demo logins: owner@anr-demo.test and
  clerk@anr-demo.test. The password is not saved in any tracked file.
  Note: the local Auth emulator keeps demo passwords readable inside
  .\demo-data, so use a password made only for this demo.
  Rebuild on the day of the demonstration: trips run for 7 days from the
  build date.

.PARAMETER KeepLogins
  New trips and sample bookings, but the SAME two demo logins and password
  as the current .\demo-data (nothing to type). Needs an earlier full build.

.EXAMPLE
  .\scripts\demo-build.ps1
  .\scripts\demo-build.ps1 -KeepLogins
#>
param([switch]$RandomPassword,   # for automated checks: unknown password
  [switch]$KeepLogins)
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
$envFile = Join-Path $root 'functions\.env.local'
if ((Test-Path $envFile) -and
    (Get-Content $envFile | Where-Object { $_ -match '^\s*SMS_MODE\s*=\s*(?!simulated\s*$)\S' })) {
  throw 'functions\.env.local must have SMS_MODE=simulated for the demo.'
}
$logins = Join-Path $root 'demo-data\auth_export'
if ($KeepLogins) {
  if (-not (Test-Path (Join-Path $logins 'accounts.json'))) {
    throw 'No demo logins to keep. Run .\scripts\demo-build.ps1 without -KeepLogins.'
  }
  # A throwaway password for the build only; the saved logins come back below.
  $env:DEMO_KEEP_LOGINS = Join-Path $logins 'accounts.json'
} elseif (-not $RandomPassword) {
  $a = Read-Host 'Demo password for both demo logins (min. 8 characters, hidden)' -AsSecureString
  $b = Read-Host 'Type it again' -AsSecureString
  $plain = { param($s) $p = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($p) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($p) } }
  $pw = & $plain $a
  if ($pw -ne (& $plain $b)) { throw 'The two passwords differ. Nothing changed.' }
  if ($pw.Length -lt 8) { throw 'Use at least 8 characters. Nothing changed.' }
  $env:DEMO_PASSWORD = $pw
  $pw = $null
}
$new = Join-Path $root 'demo-data.new'
if (Test-Path $new) { Remove-Item $new -Recurse -Force }
try {
  Push-Location (Join-Path $root 'functions')
  cmd /c "npm run build >nul 2>&1"
  if ($LASTEXITCODE -ne 0) { throw 'Functions build failed.' }
  Set-Location (Join-Path $root 'e2e')
  $env:DEMO_BUILD = '1'
  # The script exports from the isolated emulators' own hub (port 4411).
  $env:DEMO_EXPORT_DIR = $new
  cmd /c "firebase.cmd --config ..\firebase.e2e.json emulators:exec --project demo-anr-travels --only auth,firestore,functions `"node build_demo_data.mjs`" 2>&1" |
    Select-String -Pattern 'DEMO DATA READY|Error|error:' | ForEach-Object { $_.Line }
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $new 'firebase-export-metadata.json'))) {
    throw 'Building the demo data failed. Your existing demo-data is unchanged.'
  }
  # Same user IDs, so the saved logins (and their password) fit the new data.
  if ($KeepLogins) { Copy-Item (Join-Path $logins '*') (Join-Path $new 'auth_export') -Force }
} finally {
  Pop-Location
  Remove-Item Env:DEMO_KEEP_LOGINS -ErrorAction SilentlyContinue
  Remove-Item Env:DEMO_PASSWORD -ErrorAction SilentlyContinue
  Remove-Item Env:DEMO_BUILD -ErrorAction SilentlyContinue
  Remove-Item Env:DEMO_EXPORT_DIR -ErrorAction SilentlyContinue
}
$data = Join-Path $root 'demo-data'
if (Test-Path $data) { Remove-Item $data -Recurse -Force }
Rename-Item $new 'demo-data'
Write-Host "Demo data ready in $data (your emulator-backup was not touched)."
