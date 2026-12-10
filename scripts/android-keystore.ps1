<#
.SYNOPSIS
  Creates ANR's private signing key for the staff Android app (once).

.DESCRIPTION
  Every version of the staff app must be signed with this same key, or
  phones refuse the update (staff would have to uninstall and lose their
  sign-in). So:
    - it is created OUTSIDE the project folder (never in Git):
      %USERPROFILE%\ANR-keys\anr-staff-release.jks
    - keytool asks for a password (hidden, at least 6 characters; use a
      long one). It is not stored anywhere by this script.
    - afterwards, copy the .jks file to TWO safe places (for example a USB
      drive kept by the owner and a private cloud folder), and keep the
      password in a password manager. Lose either, and the app can no
      longer be updated.

.EXAMPLE
  .\scripts\android-keystore.ps1
#>
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:USERPROFILE 'ANR-keys'
$store = Join-Path $dir 'anr-staff-release.jks'
if (Test-Path $store) {
  throw "A key already exists: $store. It is never replaced by this script."
}
$keytool = 'C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe'
if (-not (Test-Path $keytool)) { $keytool = 'keytool' }
New-Item -ItemType Directory -Force $dir | Out-Null
& $keytool -genkeypair -keystore $store -storetype PKCS12 -alias anr `
  -keyalg RSA -keysize 4096 -validity 10000 `
  -dname 'CN=ANR Travels, O=ANR Travels, L=Eravur, C=LK'
if ($LASTEXITCODE -ne 0) { throw 'keytool did not create the key.' }
Write-Host "Key created: $store"
Write-Host 'Now copy it to two safe places and keep the password in a password manager.' -ForegroundColor Yellow
