# AUDIT: MIG-05 - WinTunePro.Games in v20\games: game sessions, config backups, presets, GPU preference, PresentMon and benchmark comparison.
# WinTunePro.Games.psm1 in this folder dot-sources this file. Each part is checked against SHA256.json before it runs.
# AUDIT: MIG-10 - the WinTunePro 19 Legacy parts are not loaded any more.
$script:Wtp18GamesLanguage='en'
<#
WinTunePro v19.0 game session, game profile and PresentMon harness.

Design rules:
  * a game session is a journaled, reversible set of changes;
  * a crash leaves a session record that can be restored on next start;
  * config files are backed up with SHA-256 and restored byte-for-byte;
  * FPS numbers only come from an explicit PresentMon capture, never from guesses.
#>

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$script:Wtp18GameStateRoot = Join-Path $env:LOCALAPPDATA 'WinTunePro\state'
$script:Wtp18GameJournal = Join-Path $script:Wtp18GameStateRoot 'game-session.json'
# AUDIT: MIG-08 - game presets are read from v20\data\v18.
$script:Wtp18GameProjectRoot = Split-Path -Parent $PSScriptRoot

$script:Wtp18ModuleParts = @(
    '..\shared\Evidence.ps1',
    'GameSession.ps1',
    'GamePresets.ps1'
)
$wtpPackageRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$wtpHashes = Get-Content -LiteralPath (Join-Path $wtpPackageRoot 'SHA256.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
$wtpFiles = @($script:Wtp18ModuleParts | ForEach-Object { [IO.Path]::GetFullPath((Join-Path $PSScriptRoot $_)) })
foreach ($wtpPart in $wtpFiles) {
    $wtpRelative = $wtpPart.Substring($wtpPackageRoot.Length + 1).Replace('\','/')
    $wtpExpected = $wtpHashes.PSObject.Properties[$wtpRelative]
    if (-not $wtpExpected) { throw ('Refusing to load an unlisted module part: ' + $wtpRelative) }
    $wtpActual = (Get-FileHash -LiteralPath $wtpPart -Algorithm SHA256 -ErrorAction Stop).Hash
    if ($wtpActual -ine [string]$wtpExpected.Value) { throw ('SHA-256 mismatch, refusing to load: ' + $wtpRelative) }
    . $wtpPart
}
Remove-Variable -Name wtpPackageRoot,wtpHashes,wtpFiles,wtpPart,wtpRelative,wtpExpected,wtpActual -ErrorAction SilentlyContinue

# Public module surface.
Export-ModuleMember -Function @(@(
    'Set-Wtp18GamesLanguage',
    'Get-Wtp18ActivePowerScheme',
    'Get-Wtp18GameProcess',
    'Read-Wtp18GameJournal',
    'Start-Wtp18GameSession',
    'Stop-Wtp18GameSession',
    'Backup-Wtp18GameConfig',
    'Restore-Wtp18GameConfig',
    'Get-Wtp18PresentMonStats',
    'Invoke-Wtp18PresentMonCapture',
    'Get-Wtp18GamePresetCatalog',
    'Get-Wtp18GamePreset',
    'Update-Wtp18GameConfigFile',
    'Set-Wtp18GamePreset',
    'Restore-Wtp18GamePreset',
    'Resolve-Wtp18InteractiveUserSid',
    'Get-Wtp18UserGpuPreference',
    'Set-Wtp18UserGpuPreference',
    'Restore-Wtp18UserGpuPreference',
    'Compare-Wtp18Benchmark'
) | Where-Object { Test-Path -LiteralPath ('function:\' + $_) })