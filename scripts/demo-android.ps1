<#
.SYNOPSIS
  Puts the ANR demo app on an Android phone (USB cable, USB debugging on)
  or the ANR_Demo_API37 emulator, connected to the demo running on this
  computer (start .\scripts\demo-start.ps1 first).

.DESCRIPTION
  `adb reverse` makes the phone's 127.0.0.1 ports (9099, 8085, 5001, 5000)
  lead to this computer over the USB cable only (nothing is opened on your
  Wi-Fi). The app therefore works only while the cable is connected; after
  re-plugging the cable, run this again with -Reconnect.

  The demo APK is built the first time (or with -Rebuild) as a profile
  build: it runs as smoothly as a final app, but it still talks only to the
  local demo. build\app\outputs\flutter-apk\app-profile.apk

.EXAMPLE
  .\scripts\demo-android.ps1                # install and open
  .\scripts\demo-android.ps1 -Reconnect     # after re-plugging the cable
  .\scripts\demo-android.ps1 -Rebuild       # after code changes
  .\scripts\demo-android.ps1 -Device emulator-5554
#>
param([switch]$Rebuild, [switch]$Reconnect, [string]$Device)
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$apk = Join-Path $root 'build\app\outputs\flutter-apk\app-profile.apk'

# The device given, else the only one connected and allowed.
$listed = @(& $adb devices | Select-Object -Skip 1 | Where-Object { $_ -match '\S' })
$ready = @($listed | Where-Object { $_ -match '\tdevice$' } |
  ForEach-Object { ($_ -split '\t')[0] })
if (-not $Device) {
  if ($ready.Count -eq 0 -and ($listed -match '\tunauthorized$')) {
    throw ('The phone has not allowed this computer yet: unlock it and tap ' +
      '"Allow" on "Allow USB debugging?" (tick "Always allow from this computer").')
  }
  if ($ready.Count -eq 0) {
    throw ('No phone found. Connect the USB cable, unlock the phone and check ' +
      'Settings > Additional settings > Developer options > USB debugging.')
  }
  if ($ready.Count -gt 1) {
    throw ('More than one device: add -Device with one of: ' + ($ready -join ', '))
  }
  $Device = $ready[0]
} elseif ($ready -notcontains $Device) {
  throw "Device $Device is not connected (or has not allowed this computer)."
}

$demo = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
  Where-Object { $_.LocalPort -in 9099, 8085, 5001, 5000 } |
  Select-Object -ExpandProperty LocalPort -Unique)
if ($demo.Count -lt 4) {
  Write-Host ('Note: the demo is not running on this computer. Start ' +
    '.\scripts\demo-start.ps1 in another window; the app needs it.') -ForegroundColor Yellow
}

if (-not $Reconnect -and ($Rebuild -or -not (Test-Path $apk))) {
  Push-Location $root
  flutter build apk --profile --dart-define=USE_FIREBASE_EMULATORS=true --dart-define=DEMO_MODE=true
  $built = $LASTEXITCODE
  Pop-Location
  if ($built -ne 0) { throw 'The APK build failed.' }
}
& $adb -s $Device reverse --remove-all
foreach ($p in 9099, 8085, 5001, 5000) { & $adb -s $Device reverse "tcp:$p" "tcp:$p" | Out-Null }
if (-not $Reconnect) {
  & $adb -s $Device install -r $apk
  if ($LASTEXITCODE -ne 0) { throw 'Installing the app failed (see the message above).' }
}
& $adb -s $Device shell input keyevent KEYCODE_WAKEUP
& $adb -s $Device shell am start -n com.example.anr_travels/.MainActivity | Out-Null
Write-Host "ANR demo app opened on $Device (connected to this computer over the USB cable)."
