# AUDIT: F-03 - the 6-hour safety net of a game profile: ends the game session named by the
# journal (priority and power plan back) and removes its own task. Started by Task Scheduler.
param([Parameter(Mandatory=$true)][string]$JournalPath,[string]$TaskName='')
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -Force
$engine=Get-Module Engine
$result=& $engine { param($j,$task) Stop-Wtp20AutoGameSession -JournalPath $j -TaskName $task -HostConsent -Consent } $JournalPath $TaskName
if (!$result.Restored) { throw ($result.Errors -join ', ') }
