<#
.SYNOPSIS
  Runs the Android checks (e2e\android_check.mjs) on a FRESH copy of the
  demo data: starts the isolated demo-check emulators (ports 9199, 8186,
  5101, 5050; nothing exported), runs the checks on the connected device
  or emulator, then stops those emulators. Your working emulators and
  .\emulator-backup are not touched.
#>
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
Set-Location $root
$job = Start-Process -PassThru -WindowStyle Hidden -FilePath 'cmd.exe' -ArgumentList (
  '/c firebase.cmd --config firebase.demo-check.json emulators:start ' +
  '--project demo-anr-travels --only auth,firestore,functions,hosting ' +
  '--import .\demo-data')
try {
  $deadline = (Get-Date).AddMinutes(4)
  while ((Get-Date) -lt $deadline -and
      (Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
        Where-Object { $_.LocalPort -in 5101, 5050, 8186, 9199 }).Count -lt 4) {
    Start-Sleep -Seconds 3
  }
  Start-Sleep -Seconds 8
  Set-Location (Join-Path $root 'e2e')
  node android_check.mjs
  $code = $LASTEXITCODE
} finally {
  # Stop ONLY the demo-check emulators (whole process tree), never the
  # working emulators on the standard ports.
  cmd /c "taskkill /T /F /PID $($job.Id) >nul 2>&1"
  Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -match 'firebase\.demo-check\.json' } |
    ForEach-Object { cmd /c "taskkill /T /F /PID $($_.ProcessId) >nul 2>&1" }
  Start-Sleep -Seconds 2
  $ids = (Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
    Where-Object { $_.LocalPort -in 9199, 8186, 5101, 5050, 4411, 4511 }).OwningProcess |
    Sort-Object -Unique
  foreach ($id in $ids) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
}
exit $code
