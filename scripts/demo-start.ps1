<#
.SYNOPSIS
  Starts the ANR proposal demonstration on the local emulators from the
  clean demo dataset (.\demo-data). Your working data (.\emulator-backup)
  is not used or changed.

.PARAMETER Sms
  simulated (default): rehearsals; nothing is sent, no credits used.
  real: Notify.lk test mode for the presentation. Only the approved test
        number(s) in functions\.secret.local, at most 2 messages today,
        and every message waits until the owner presses "Send this test
        message…" (the exact text and SMS-part estimate are shown first).
        Links are left out of real SMS: a local address cannot work on a
        phone.

.EXAMPLE
  .\scripts\demo-start.ps1                 # rehearsal, simulated SMS
  .\scripts\demo-start.ps1 -Sms real       # presentation, real test SMS

.NOTES
  Stop with Ctrl+C. This session is saved to .\demo-session (separate);
  the next start begins again from .\demo-data. functions\.env.local is
  restored exactly as it was.
#>
param([ValidateSet('simulated', 'real')] [string]$Sms = 'simulated')
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
if (-not (Test-Path (Join-Path $root 'demo-data\firebase-export-metadata.json'))) {
  throw 'No demo data yet. Run .\scripts\demo-build.ps1 first.'
}
$busy = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
  Where-Object { $_.LocalPort -in 9099, 8085, 5001, 5000, 4000, 4400 }
if ($busy) {
  throw ('Your working emulators are still running (ports ' +
    (($busy.LocalPort | Sort-Object -Unique) -join ', ') + '). Stop them ' +
    'with Ctrl+C in their window first (that saves emulator-backup).')
}
$envFile = Join-Path $root 'functions\.env.local'
$original = if (Test-Path $envFile) { [IO.File]::ReadAllBytes($envFile) } else { $null }
try {
  $lines = if ($original) {
    [Text.Encoding]::UTF8.GetString($original) -split "`r?`n" |
      Where-Object { $_ -notmatch '^\s*(SMS_MODE|SMS_TEST_DAILY_LIMIT)\s*=' -and $_ -ne '' }
  } else { @() }
  if ($Sms -eq 'real') {
    $lines += 'SMS_MODE=test', 'SMS_TEST_DAILY_LIMIT=2'
    Write-Host 'REAL test SMS: approved number(s) only, max 2 today, each needs your approval.' -ForegroundColor Yellow
  } else {
    $lines += 'SMS_MODE=simulated'
    Write-Host 'Simulated SMS: nothing is sent.' -ForegroundColor Green
  }
  [IO.File]::WriteAllText($envFile, (($lines -join "`n") + "`n"))
  Push-Location (Join-Path $root 'functions')
  cmd /c "npm run build >nul 2>&1"
  if ($LASTEXITCODE -ne 0) { throw 'Functions build failed.' }
  Set-Location $root
  firebase.cmd emulators:start --project demo-anr-travels --only "auth,firestore,functions,hosting" --import .\demo-data --export-on-exit .\demo-session
} finally {
  Pop-Location -ErrorAction SilentlyContinue
  if ($original) { [IO.File]::WriteAllBytes($envFile, $original) }
  elseif (Test-Path $envFile) { Remove-Item $envFile }
  Write-Host 'functions\.env.local restored.'
}
