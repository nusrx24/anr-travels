<#
.SYNOPSIS
  Runs the automated Android checks on a FRESH copy of the demo data:
  starts the isolated demo-check emulators (ports 9199, 8186, 5101, 5050;
  nothing exported), runs the checks on the connected phone or emulator,
  then stops those emulators. Your working emulators, .\emulator-backup and
  a running demo (.\scripts\demo-start.ps1) are not touched. Text messages
  are always simulated here.

.PARAMETER Check
  android      (default) e2e\android_check.mjs: sign-in, keyboard, booking,
               payment, receipt in the browser, Back, print/share, small
               screen.
  cross-device e2e\cross_device_check.mjs: the phone AND the desktop app
               (Chrome) on the same data at the same time; a seat booked on
               one cannot be booked on the other. Needs the desktop demo
               build: cd e2e; npm run build-demo-app
  partial      e2e\partial_check.mjs: cancel some seats and the "Full
               balance" shortcut (changed balance) on the phone.
  home         e2e\home_check.mjs: the homepage on the phone and desktop
               (figures match the data; its buttons; a clerk sees no money).
  screens      e2e\screens.mjs: screenshots of the main screens on the phone
               and the desktop (-Label names the folder: before, after).

.PARAMETER Device
  The adb serial of the phone (see `adb devices`). Default: the emulator.

.EXAMPLE
  .\scripts\android-check.ps1
  .\scripts\android-check.ps1 -Check cross-device -Device 1a2b3c4d
  .\scripts\android-check.ps1 -Check screens -Label after
#>
param([ValidateSet('android', 'cross-device', 'screens', 'home', 'partial')] [string]$Check = 'android',
  [string]$Device, [string]$Label = 'screens')
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
Set-Location $root
node e2e\guard_sms_mode.mjs --allow-link-base
if ($LASTEXITCODE -ne 0) { exit 1 }
if ($Check -ne 'android' -and
    -not (Test-Path (Join-Path $root 'build\web_demo_check\index.html'))) {
  throw 'No desktop demo build. Run: cd e2e; npm run build-demo-app'
}
if ($Device) { $env:ANDROID_SERIAL = $Device }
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
  switch ($Check) {
    'cross-device' { node cross_device_check.mjs }
    'screens' { node screens.mjs $Label }
    'home' { node home_check.mjs }
    'partial' { node partial_check.mjs }
    default { node android_check.mjs }
  }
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
  Set-Location $root
}
exit $code
