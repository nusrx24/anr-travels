<#
.SYNOPSIS
  Copies the four text-message secrets from functions\.secret.local into
  Secret Manager of the STAGING project, without showing them.

.EXAMPLE
  .\scripts\staging-copy-secrets.ps1 -Project anr-travels-staging -ConfirmProject anr-travels-staging
  .\scripts\staging-copy-secrets.ps1 -Project anr-travels-staging -ConfirmProject anr-travels-staging -Names NOTIFYLK_USER_ID,SMS_TEST_RECIPIENTS,TINYURL_API_TOKEN

.NOTES
  Run only with the owner's approval: it changes a real Google Cloud
  project. Values go to the Firebase CLI through standard input: never on
  the command line, in files, in the console or in logs. The production
  project and demo projects are refused. Needs the Blaze plan.
#>
param(
  [Parameter(Mandatory = $true)] [string]$Project,
  [Parameter(Mandatory = $true)] [string]$ConfirmProject,
  # Copy only these (e.g. leave out a key that must be replaced).
  [ValidateSet('NOTIFYLK_USER_ID', 'NOTIFYLK_API_KEY', 'SMS_TEST_RECIPIENTS',
    'TINYURL_API_TOKEN')]
  [string[]]$Names = @('NOTIFYLK_USER_ID', 'NOTIFYLK_API_KEY',
    'SMS_TEST_RECIPIENTS', 'TINYURL_API_TOKEN')
)
$ErrorActionPreference = 'Stop'
if ($Project -ne $ConfirmProject) { throw 'Repeat the same project ID in -ConfirmProject.' }
if ($Project -eq 'anrbus-bd70a' -or $Project -like 'demo-*' -or
    $Project -notmatch '^[a-z][a-z0-9-]{4,29}$') {
  throw "Refused: '$Project' is not a staging project ID."
}
$file = Join-Path $PSScriptRoot '..\functions\.secret.local'
$names = $Names
$values = @{}
foreach ($line in [IO.File]::ReadAllLines((Resolve-Path $file))) {
  if ($line -match '^\s*([A-Z_]+)\s*=(.*)$' -and $names -contains $Matches[1]) {
    $values[$Matches[1]] = $Matches[2].Trim()
  }
}
foreach ($n in $names) {
  $v = $values[$n]
  if ([string]::IsNullOrWhiteSpace($v) -or $v -match '^(not[-_ ]?set|placeholder|changeme)$') {
    throw "$n is not set in functions\.secret.local (nothing was copied)."
  }
}
$cli = (Get-Command firebase.cmd).Source
foreach ($n in $names) {
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $env:ComSpec
  $psi.Arguments = "/c `"`"$cli`" functions:secrets:set $n --project $Project --data-file - --non-interactive`""
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $p = [Diagnostics.Process]::Start($psi)
  $p.StandardInput.Write($values[$n])   # no trailing line break
  $p.StandardInput.Close()
  $out = $p.StandardOutput.ReadToEnd() + $p.StandardError.ReadToEnd()
  $p.WaitForExit()
  if ($p.ExitCode -ne 0) {
    # The CLI never echoes the value; show only its last line.
    throw "$n was not saved: " + (($out -split "`n" | Where-Object { $_.Trim() }) | Select-Object -Last 1)
  }
  Write-Host "$n saved in Secret Manager of $Project (value not shown)."
}
$values = $null
