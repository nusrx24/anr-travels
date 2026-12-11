<#
.SYNOPSIS
  Builds the live Flutter web app and signed staff Android app for
  ANR's real Firebase project. Builds only: nothing is deployed or sent.

.DESCRIPTION
  web      build\web_production: deployed to the existing Cloudflare Worker
           by GitHub Actions. build\web stays the local demo's.
  android  dist\ANR-Travels-Staff.apk (app ID lk.anrtravels.staff), signed
           with ANR's key from .\scripts\android-keystore.ps1; the key's
           password is typed hidden and never stored. Before each new
           version for staff, raise `version:` in pubspec.yaml (for example
           1.0.1+2), or phones refuse the update.
  The demo builds and scripts are not affected.

.EXAMPLE
  .\scripts\build-production.ps1 -Only web
#>
param([ValidateSet('both', 'web', 'android')] [string]$Only = 'both')
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
Set-Location $root
$workerUrl = 'https://anr-travels.anrtravelsevr26.workers.dev'
# Staff password-setup links always point at the live web app (also when
# the owner creates them in the Android app).
$defines = @('--dart-define=APP_ENV=production',
  "--dart-define=APP_WEB_URL=$workerUrl/",
  "--dart-define=SERVER_URL=$workerUrl")

if ($Only -ne 'android') {
  flutter build web --release --no-web-resources-cdn -o build/web_production @defines
  if ($LASTEXITCODE -ne 0) { throw 'The web build failed.' }
  foreach ($must in 'anrbus-bd70a', $workerUrl) {
    if (-not (Select-String -Quiet -SimpleMatch -Path build\web_production\main.dart.js -Pattern $must)) {
      throw "The web build does not contain $must."
    }
  }
  if (-not (Test-Path build\web_production\_headers)) {
    throw 'The web build has no _headers file.'
  }
  Write-Host 'Web app ready: build\web_production (deployed by GitHub Actions)' -ForegroundColor Green
}

if ($Only -ne 'web') {
  $line = Select-String -Path lib\firebase_options_production.dart `
    -Pattern "productionAndroidAppId = '([^']*)'"
  if (-not $line -or -not $line.Matches[0].Groups[1].Value) {
    throw ('The staff app is not registered in anrbus-bd70a yet ' +
      '(docs/PRODUCTION_RUNBOOK.md). Nothing was built.')
  }
  $store = Join-Path $env:USERPROFILE 'ANR-keys\anr-staff-release.jks'
  if (-not (Test-Path $store)) {
    throw 'No ANR signing key yet: run .\scripts\android-keystore.ps1 first.'
  }
  $secure = Read-Host 'Password of the ANR signing key (hidden)' -AsSecureString
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try {
    $env:ANR_PRODUCTION = 'true'
    $env:ANR_KEYSTORE = $store
    $env:ANR_KEY_ALIAS = 'anr'
    $env:ANR_KEYSTORE_PASSWORD =
      [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    flutter build apk --release @defines
    $built = $LASTEXITCODE
  } finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    foreach ($n in 'ANR_PRODUCTION', 'ANR_KEYSTORE', 'ANR_KEY_ALIAS',
        'ANR_KEYSTORE_PASSWORD') {
      Remove-Item "Env:$n" -ErrorAction SilentlyContinue
    }
    # The Gradle helper process saw the password for this build: stop it.
    Push-Location android
    cmd /c "gradlew.bat --stop >nul 2>&1"
    Pop-Location
  }
  if ($built -ne 0) { throw 'The Android build failed.' }
  $apk = 'build\app\outputs\flutter-apk\app-release.apk'
  $tools = Join-Path $env:LOCALAPPDATA 'Android\Sdk\build-tools'
  $apksigner = Get-ChildItem $tools -Directory | Sort-Object Name -Descending |
    ForEach-Object { Join-Path $_.FullName 'apksigner.bat' } |
    Where-Object { Test-Path $_ } | Select-Object -First 1
  $certs = (& $apksigner verify --print-certs $apk) -join "`n"
  if ($LASTEXITCODE -ne 0 -or $certs -notmatch 'CN=ANR Travels') {
    throw 'The APK is not signed with the ANR key. It was not copied.'
  }
  New-Item -ItemType Directory -Force dist | Out-Null
  Copy-Item $apk dist\ANR-Travels-Staff.apk -Force
  Write-Host 'Staff app ready: dist\ANR-Travels-Staff.apk' -ForegroundColor Green
}
