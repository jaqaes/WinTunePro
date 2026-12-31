# AUDIT: MIG-04 - WinTunePro.Engine.V18 in area files of up to ~800 lines.
# WinTunePro.Engine.V18.psm1 in this folder dot-sources this file. Each part is checked against
# SHA256.json before it runs.
# AUDIT: MIG-10 - the WinTunePro 19 Legacy parts are not loaded any more.
# WinTunePro.Engine.V18.psm1
# v18 engine foundation: Smart Scan, JSON action loader, planner, journal, recovery, repair guard and release validation.
# PS5/PS7 compatible. Plan-only functions do not apply system changes.

Set-StrictMode -Version 2.0
# Version is intentionally data-driven. data/v18/version.json is the single source of truth.
$script:Wtp18SchemaVersion = '19.0.0'
try {
    # AUDIT: MIG-08 - the data root (data\v18) is the v20 folder.
    $script:Wtp18ModuleRoot = Split-Path -Parent $PSScriptRoot
    $wtp18VersionPath = Join-Path $script:Wtp18ModuleRoot 'data/v18/version.json'
    if (Test-Path -LiteralPath $wtp18VersionPath) {
        $wtp18VersionInfo = Get-Content -LiteralPath $wtp18VersionPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ($wtp18VersionInfo.PSObject.Properties['Version'] -and -not [string]::IsNullOrWhiteSpace([string]$wtp18VersionInfo.Version)) {
            $script:Wtp18SchemaVersion = [string]$wtp18VersionInfo.Version
        }
    }
} catch {
    # Version fallback is deliberate; validation verifies loader/module/version.json drift.
    $script:Wtp18SchemaVersion = '19.0.0'
}

# AUDIT: MIG-13 - loader temporaries only need to live until module initialization.
Remove-Variable -Name wtp18VersionPath,wtp18VersionInfo -ErrorAction SilentlyContinue

# The UI language is module state set by the host, not a variable guessed from
# another scope. Every text helper defaults to it, so no path can silently
# fall back to English in a Polish session.
$script:Wtp18UiLanguage = 'en'

$script:Wtp18EngineParts = @(
    '..\shared\Evidence.ps1',
    'Core.ps1',
    'Catalog.ps1',
    'TargetState.ps1',
    'Power.ps1',
    'Targets.ps1',
    'Journal.ps1',
    'Rollback.ps1',
    'Signals.ps1',
    'Scan.ps1',
    'Report.ps1',
    'Apply.ps1',
    'Verdict.ps1',
    'Analysis.ps1',
    'Receipt.ps1'
)
$wtp18PackageRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$wtp18Hashes = Get-Content -LiteralPath (Join-Path $wtp18PackageRoot 'SHA256.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
$wtp18Files = @($script:Wtp18EngineParts | ForEach-Object { [IO.Path]::GetFullPath((Join-Path $PSScriptRoot $_)) })
foreach ($wtp18Part in $wtp18Files) {
    $wtp18Relative = $wtp18Part.Substring($wtp18PackageRoot.Length + 1).Replace('\','/')
    $wtp18Expected = $wtp18Hashes.PSObject.Properties[$wtp18Relative]
    if (-not $wtp18Expected) { throw ('Refusing to load an unlisted engine part: ' + $wtp18Relative) }
    $wtp18Actual = (Get-FileHash -LiteralPath $wtp18Part -Algorithm SHA256 -ErrorAction Stop).Hash
    if ($wtp18Actual -ine [string]$wtp18Expected.Value) { throw ('SHA-256 mismatch, refusing to load: ' + $wtp18Relative) }
    . $wtp18Part
}
Remove-Variable -Name wtp18PackageRoot,wtp18Hashes,wtp18Files,wtp18Part,wtp18Relative,wtp18Expected,wtp18Actual -ErrorAction SilentlyContinue

# Public module surface. Internal helpers stay private after Import-Module.
Export-ModuleMember -Function @(@(
    'Protect-Wtp18StateDirectory',
    'Test-Wtp18Administrator',
    'Assert-Wtp18Administrator',
    'New-Wtp18Directory',
    'Get-Wtp18ProjectRoot',
    'Get-Wtp18DataRoot',
    'Get-Wtp18RunsRoot',
    'Read-Wtp18Json',
    'Write-Wtp18Json',
    'New-Wtp18Session',
    'Import-Wtp18Actions',
    'Test-Wtp18Action',
    'Get-Wtp18Profile',
    'New-Wtp18Plan',
    'Get-Wtp18ActionById',
    'Get-Wtp18ActionState',
    'Get-Wtp18DesiredState',
    'Test-Wtp18ActionVerified',
    'New-Wtp18JournalFile',
    'New-Wtp18Manifest',
    'Get-Wtp18RecoverySession',
    'Get-Wtp18RecoverySessions',
    'Invoke-Wtp18Rollback',
    'Test-Wtp18EntryRollbackable',
    'Get-Wtp18StartupEntries',
    'Get-Wtp18PowerShellEdition',
    'Get-Wtp18ReasonText',
    'Get-Wtp19VerdictLabel',
    'Set-Wtp18UiLanguage',
    'Get-Wtp18AutoProfileSuggestion',
    'Invoke-Wtp18SmartScan',
    'New-Wtp18RecommendedFix',
    'New-Wtp18SessionDiff',
    'New-Wtp18HtmlReport',
    'Invoke-Wtp18Preview',
    'Get-Wtp18WindowsUpdateGuardReport',
    'Invoke-Wtp18Apply',
    'Get-Wtp18ScanScore',
    'New-Wtp18PostOptimizeVerdict',
    'Get-Wtp18LatestPostOptimizeVerdict',
    'New-Wtp18PolicyConflictReport',
    'New-Wtp18WhyNotMaximumReport',
    'New-Wtp18RollbackHealthCheck',
    'New-Wtp18ChangeReceipt',
    'Invoke-Wtp18AdaptiveAnalysis'
) | Where-Object { Test-Path -LiteralPath ('function:\' + $_) })