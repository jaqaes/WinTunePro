# AUDIT: MIG-05 - WinTunePro.Hardening in v20\hardening: impact cards and the shared status and change-lock helpers used by v20.
# WinTunePro.Hardening.psm1 in this folder dot-sources this file. Each part is checked against SHA256.json before it runs.
# AUDIT: MIG-10 - the WinTunePro 19 Legacy parts are not loaded any more.
<#
WinTunePro v19.0 hardening module.

Implements the engineering-requirements layer that sits around the v18 engine:
  * trust boundary: package hash checks immediately before every module import
  * progress state: status.json + events.jsonl + cancellation requests
  * change records: {Id, Before, After, Verified, Rollback} built from the journal
  * claims boundary: no FPS promise without a measurement
  * impact cards: RAM/XMP, GPU driver age, power plan, thermal throttling
  * drift detection after Windows/game updates

The module is read-only unless an explicit function name starts with Set-, Repair-,
Install- or Restore-.
#>

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$script:Wtp18StatusSchema = 'Wtp18Status-v1'
$script:Wtp18SchemaVersion = '19.0.0'
$script:Wtp18MutexName = 'Global\WinTunePro.V18.Mutation'

$script:Wtp18ModuleParts = @(
    'Hardening.ps1'
)
$wtpPackageRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$wtpHashes = Get-Content -LiteralPath (Join-Path $wtpPackageRoot 'SHA256.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
$wtpFiles = @($script:Wtp18ModuleParts | ForEach-Object { Join-Path $PSScriptRoot $_ })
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
    'Write-Wtp18JsonAtomic',
    'Set-Wtp18Status',
    'Request-Wtp18Cancel',
    'Test-Wtp18MutationBusy',
    'Get-Wtp18Status',
    'ConvertTo-Wtp18StateText',
    'New-Wtp18ChangeRecord',
    'Format-Wtp18ChangeRecord',
    'New-Wtp18ImpactCards'
) | Where-Object { Test-Path -LiteralPath ('function:\' + $_) })