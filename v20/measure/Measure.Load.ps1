# AUDIT: MIG-05 - WinTunePro.Measure in v20\measure: game readiness, DNS and link measurements.
# WinTunePro.Measure.psm1 in this folder dot-sources this file. Each part is checked against SHA256.json before it runs.
# AUDIT: MIG-10 - the WinTunePro 19 Legacy parts are not loaded any more.
$script:Wtp18MeasureLanguage='en'
<#
WinTunePro v19.0 read-only measurement module.

Every function here is diagnostic: it reads system state, sends DNS/ping probes and
returns objects. It never writes registry, services, tasks, power plans or DNS.

No FPS number is produced here. FPS measurement lives in v18-benchmark.ps1 and
requires an explicit PresentMon capture.
#>

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$script:Wtp18ModuleParts = @(
    'Measure.ps1'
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
    'Set-Wtp18MeasureLanguage',
    'New-Wtp18DnsQueryPacket',
    'Measure-Wtp18DnsServer',
    'Measure-Wtp18Dns',
    'Measure-Wtp18LinkTarget',
    'Measure-Wtp18Link',
    'Measure-Wtp18Bufferbloat',
    'Get-Wtp18GameReadiness',
    'Get-Wtp18StartupInventory',
    'Invoke-Wtp18ReadOnlyMeasurements'
) | Where-Object { Test-Path -LiteralPath ('function:\' + $_) })