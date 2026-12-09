<#
.SYNOPSIS
  Puts the ANR demo app on an Android phone (USB, developer mode with USB
  debugging on) or the ANR_Demo_API37 emulator, connected to the demo
  running on this computer (start .\scripts\demo-start.ps1 first).

.DESCRIPTION
  `adb reverse` makes the phone's 127.0.0.1 ports lead to this computer
  over the USB cable only (nothing is opened on your Wi-Fi). Builds the
  demo APK the first time (or with -Rebuild), installs it and opens it.

.EXAMPLE
  .\scripts\demo-android.ps1                # the one connected device
  .\scripts\demo-android.ps1 -Rebuild
#>
param([switch]$Rebuild, [string]$Device)
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$apk = Join-Path $root 'build\app\outputs\flutter-apk\app-debug.apk'
$sel = if ($Device) { @('-s', $Device) } else { @() }
if ($Rebuild -or -not (Test-Path $apk)) {
  Push-Location $root
  flutter build apk --debug --dart-define=USE_FIREBASE_EMULATORS=true --dart-define=DEMO_MODE=true
  Pop-Location
}
& $adb @sel reverse --remove-all
foreach ($p in 9099, 8085, 5001, 5000) { & $adb @sel reverse "tcp:$p" "tcp:$p" | Out-Null }
& $adb @sel install -r $apk
& $adb @sel shell monkey -p com.example.anr_travels -c android.intent.category.LAUNCHER 1 | Out-Null
Write-Host 'ANR demo app opened on the device (connected to this computer over USB).'
