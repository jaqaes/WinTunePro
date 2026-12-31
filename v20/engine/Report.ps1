# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: recommended fix, session difference, HTML report, preview, Windows Update guard report.
function New-Wtp18RecommendedFix {
    param(
        [string]$ProjectRoot = '',
        [Parameter(Mandatory=$true)][string]$ScanPath,
        [Parameter(Mandatory=$true)][string]$PlanPath,
        [string]$OutputPath = ''
    )

    $scan = Read-Wtp18Json -Path $ScanPath
    $plan = Read-Wtp18Json -Path $PlanPath
    $items = New-Object System.Collections.Generic.List[object]
    $warnings = New-Object System.Collections.Generic.List[string]
    $warningKeys = New-Object System.Collections.Generic.List[string]
    $summary = [ordered]@{ Total=0; Recommended=0; NeedsConsent=0; NotRecommended=0; Deferred=0; Blocked=0 }

    $pendingSources = @()
    try { $pendingSources = @($scan.WindowsUpdate.PendingSources | ForEach-Object { [string]$_ }) } catch { $pendingSources = @() }
    $blockingPendingReboot = @($pendingSources | Where-Object {
        $_ -match 'Component Based Servicing\\RebootPending|WindowsUpdate\\Auto Update\\RebootRequired'
    }).Count -gt 0
    $softPendingRenameOnly = ([bool]$scan.WindowsUpdate.PendingReboot -and -not $blockingPendingReboot)

    if ($blockingPendingReboot) {
        [void]$warnings.Add('Windows servicing reports a hard pending reboot. Only restart-sensitive servicing/repair actions are deferred; reversible optimization actions remain eligible.'); [void]$warningKeys.Add('fix.warning.hard-reboot')
    } elseif ($softPendingRenameOnly) {
        [void]$warnings.Add('PendingFileRenameOperations is present without a CBS/Windows Update reboot key. This soft marker is reported but does not block reversible optimization actions.'); [void]$warningKeys.Add('fix.warning.soft-reboot')
    }

    foreach ($item in @($plan.Items)) {
        $summary.Total++
        $status = 'NotRecommended'
        $reason = 'Action is not planned by the selected profile.'; $reasonKey = 'fix.not-planned'
        $confidence = 'low'

        if ([string]$item.Status -eq 'Blocked') {
            $status = 'Blocked'
            $reason = [string]$item.Reason
            $reasonKey = ''
            $summary.Blocked++
        } elseif ([string]$item.Status -ne 'Planned') {
            $summary.NotRecommended++
        } else {
            $risk = ([string]$item.Risk).ToLowerInvariant()
            $rollback = ([string]$item.Rollback).ToLowerInvariant()
            $type = ([string]$item.Type).ToLowerInvariant()
            $tags = @($item.Tags | ForEach-Object { ([string]$_).ToLowerInvariant() })

            $restartSensitive = ([bool]$item.RequiresRestart) -or ($type -eq 'repairrecipe') -or (([string]$item.Category).ToLowerInvariant() -eq 'repair') -or ($tags -contains 'windows-update') -or ($tags -contains 'repair') -or ($tags -contains 'servicing')
            if ($blockingPendingReboot -and $restartSensitive) {
                $status = 'Deferred'
                $reason = 'A hard Windows servicing reboot is pending; this restart-sensitive action is deferred.'; $reasonKey = 'fix.hard-reboot-deferred'
                $confidence = 'high'
                $summary.Deferred++
            } elseif ($type -eq 'appx') {
                $status = 'NeedsConsent'
                $reason = 'Appx removal is destructive/partial rollback and must stay opt-in.'; $reasonKey = 'fix.appx-consent'
                $confidence = 'high'
                $summary.NeedsConsent++
            } elseif ($type -eq 'power' -and $scan.System -and [bool]$scan.System.IsLaptop) {
                $status = 'NeedsConsent'
                $reason = 'Power profile changes on laptops can affect battery/runtime and OEM power behavior.'; $reasonKey = 'fix.laptop-power-consent'
                $confidence = 'medium'
                $summary.NeedsConsent++
            } elseif ([bool]$item.RequiresConsent -or $risk -eq 'high' -or $risk -eq 'experimental' -or $rollback -ne 'full') {
                $status = 'NeedsConsent'
                $reason = 'Action requires explicit consent due to risk level or rollback coverage.'; $reasonKey = 'fix.risk-consent'
                $confidence = 'medium'
                $summary.NeedsConsent++
            } elseif ($scan.Gaming -and [bool]$scan.Gaming.GamePassDetected -and (($tags -contains 'xbox') -or ($tags -contains 'gamebar'))) {
                $status = 'NeedsConsent'
                $reason = 'Xbox/Game Pass detected; do not remove or weaken Xbox/Game Bar related components automatically.'; $reasonKey = 'fix.gamepass-consent'
                $confidence = 'high'
                $summary.NeedsConsent++
            } else {
                $status = 'Recommended'
                $reason = 'Reversible low/medium-risk action matched the profile and passed the v18 safety gates.'; $reasonKey = 'fix.recommended'
                $confidence = 'medium'
                $summary.Recommended++
            }
        }

        [void]$items.Add([pscustomobject]@{
            ActionId=[string]$item.ActionId
            Decision=$status
            Reason=$reason
            ReasonKey=$reasonKey
            Confidence=$confidence
            Risk=$item.Risk
            Rollback=$item.Rollback
            Type=$item.Type
            Category=$item.Category
            RequiresConsent=$item.RequiresConsent
        })
    }

    $recommended = [ordered]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        GeneratedAt=(Get-Date).ToString('o')
        Profile=$plan.Profile
        ScanPath=$ScanPath
        PlanPath=$PlanPath
        AutoProfile=$scan.AutoProfile
        Summary=$summary
        Warnings=@($warnings.ToArray())
        WarningKeys=@($warningKeys.ToArray())
        Items=@($items.ToArray())
    }

    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) { Write-Wtp18Json -Path $OutputPath -InputObject $recommended -Depth 32 | Out-Null }
    return [pscustomobject]$recommended
}

function New-Wtp18SessionDiff {
    param([string]$BeforeScanPath = '', [string]$AfterScanPath = '', [string]$OutputPath = '')
    $before = if (-not [string]::IsNullOrWhiteSpace($BeforeScanPath) -and (Test-Path -LiteralPath $BeforeScanPath)) { Read-Wtp18Json -Path $BeforeScanPath } else { $null }
    $after = if (-not [string]::IsNullOrWhiteSpace($AfterScanPath) -and (Test-Path -LiteralPath $AfterScanPath)) { Read-Wtp18Json -Path $AfterScanPath } else { $null }
    $diff = [ordered]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        GeneratedAt=(Get-Date).ToString('o')
        BeforeScan=$BeforeScanPath
        AfterScan=$AfterScanPath
        Performance=[ordered]@{}
        Counts=[ordered]@{}
        Notes=@()
    }
    if ($before -and $after) {
        $beforeProc = $before.Performance.ProcessCount
        $afterProc = $after.Performance.ProcessCount
        $beforeWs = $before.Performance.TotalWorkingSetMb
        $afterWs = $after.Performance.TotalWorkingSetMb
        $beforeCommit = $before.Performance.CommitMb
        $afterCommit = $after.Performance.CommitMb
        $beforeCommitSource = [string](Get-Wtp18ObjectNoteProperty -InputObject $before.Performance -Name 'CommitMbSource' -Default 'LegacyUnknown')
        $afterCommitSource = [string](Get-Wtp18ObjectNoteProperty -InputObject $after.Performance -Name 'CommitMbSource' -Default 'LegacyUnknown')
        $commitComparable = ($beforeCommitSource -eq $afterCommitSource)
        $beforeCpu = $before.Performance.CpuPercent
        $afterCpu = $after.Performance.CpuPercent
        $beforeStartup = $before.Performance.StartupEntryCount
        $afterStartup = $after.Performance.StartupEntryCount

        $diff.Performance = [ordered]@{
            ProcessCountBefore=$beforeProc
            ProcessCountAfter=$afterProc
            ProcessCountDelta=($(if ($beforeProc -ne $null -and $afterProc -ne $null) { [int]$afterProc - [int]$beforeProc } else { $null }))
            TotalWorkingSetMbBefore=$beforeWs
            TotalWorkingSetMbAfter=$afterWs
            TotalWorkingSetMbDelta=($(if ($beforeWs -ne $null -and $afterWs -ne $null) { [math]::Round([double]$afterWs - [double]$beforeWs, 1) } else { $null }))
            CommitMbBefore=$beforeCommit
            CommitMbAfter=$afterCommit
            CommitMbSourceBefore=$beforeCommitSource
            CommitMbSourceAfter=$afterCommitSource
            CommitMbComparable=[bool]$commitComparable
            CommitMbDelta=($(if ($commitComparable -and $beforeCommit -ne $null -and $afterCommit -ne $null) { [math]::Round([double]$afterCommit - [double]$beforeCommit, 1) } else { $null }))
            CpuPercentBefore=$beforeCpu
            CpuPercentAfter=$afterCpu
            CpuPercentDelta=($(if ($beforeCpu -ne $null -and $afterCpu -ne $null) { [math]::Round([double]$afterCpu - [double]$beforeCpu, 1) } else { $null }))
            StartupEntryCountBefore=$beforeStartup
            StartupEntryCountAfter=$afterStartup
            StartupEntryCountDelta=($(if ($beforeStartup -ne $null -and $afterStartup -ne $null) { [int]$afterStartup - [int]$beforeStartup } else { $null }))
        }

        $diff.Counts = [ordered]@{
            ServicesBefore=(Get-Wtp18CollectionCount $before.Services)
            ServicesAfter=(Get-Wtp18CollectionCount $after.Services)
            ScheduledTasksBefore=(Get-Wtp18CollectionCount $before.ScheduledTasks)
            ScheduledTasksAfter=(Get-Wtp18CollectionCount $after.ScheduledTasks)
            RegistryTargetsBefore=(Get-Wtp18CollectionCount $before.Registry)
            RegistryTargetsAfter=(Get-Wtp18CollectionCount $after.Registry)
        }

        if ($before.WindowsUpdate -and [bool]$before.WindowsUpdate.PendingReboot) { $diff['Notes'] += 'Before scan had pending reboot.' }
        if ($after.WindowsUpdate -and [bool]$after.WindowsUpdate.PendingReboot) { $diff['Notes'] += 'After scan has pending reboot.' }
    }
    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) { Write-Wtp18Json -Path $OutputPath -InputObject $diff -Depth 32 | Out-Null }
    return [pscustomobject]$diff
}

function New-Wtp18HtmlReport {
    param(
        [Parameter(Mandatory=$true)][string]$ScanPath,
        [Parameter(Mandatory=$true)][string]$PlanPath,
        [Parameter(Mandatory=$true)][string]$OutputPath,
        [string]$JournalPath = '',
        [string]$RecommendationPath = '',
        [string]$AfterScanPath = '',
        [string]$DiffPath = '',
        [string]$PostOptimizeVerdictPath = ''
    )
    $scan = Read-Wtp18Json -Path $ScanPath
    $plan = Read-Wtp18Json -Path $PlanPath
    # AUDIT: N1 - the report title carries the WinTunePro 20 version from v20\version.json, not 19.0.0.
    $reportTitle = 'WinTunePro 20'
    try {
        $versionInfo = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'version.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ([string]$versionInfo.Version) { $reportTitle = 'WinTunePro ' + [string]$versionInfo.Version }
    } catch { $reportTitle = 'WinTunePro 20' }
    $reportTitle = ConvertTo-Wtp18HtmlText ($reportTitle + ' Report')
    $rows = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($plan.Items)) {
        $class = ([string]$item.Status).ToLowerInvariant()
        [void]$rows.Add(('<tr class="' + $class + '"><td>' + (ConvertTo-Wtp18HtmlText $item.ActionId) + '</td><td>' + (ConvertTo-Wtp18HtmlText $item.Status) + '</td><td>' + (ConvertTo-Wtp18HtmlText $item.Risk) + '</td><td>' + (ConvertTo-Wtp18HtmlText $item.Rollback) + '</td><td>' + (ConvertTo-Wtp18HtmlText $item.Reason) + '</td></tr>'))
    }

    $autoProfileBlock = '<p>No auto-profile data.</p>'
    if ($scan.PSObject.Properties['AutoProfile'] -and $scan.AutoProfile) {
        $autoReasons = New-Object System.Collections.Generic.List[string]
        foreach ($r in @($scan.AutoProfile.Reasons)) { [void]$autoReasons.Add('<li>' + (ConvertTo-Wtp18HtmlText $r) + '</li>') }
        $autoProfileBlock = @"
<p><strong>Suggested profile:</strong> $(ConvertTo-Wtp18HtmlText $scan.AutoProfile.Profile) |
<strong>Confidence:</strong> $(ConvertTo-Wtp18HtmlText $scan.AutoProfile.Confidence)</p>
<ul>$($autoReasons -join "`n")</ul>
"@
    }

    $recommendationBlock = '<p class="small">No Recommended Fix file attached.</p>'
    if (-not [string]::IsNullOrWhiteSpace($RecommendationPath) -and (Test-Path -LiteralPath $RecommendationPath)) {
        $rec = Read-Wtp18Json -Path $RecommendationPath
        $rr = New-Object System.Collections.Generic.List[string]
        foreach ($item in @($rec.Items)) {
            $class = ([string]$item.Decision).ToLowerInvariant()
            [void]$rr.Add(('<tr class="' + $class + '"><td>' + (ConvertTo-Wtp18HtmlText $item.ActionId) + '</td><td>' + (ConvertTo-Wtp18HtmlText $item.Decision) + '</td><td>' + (ConvertTo-Wtp18HtmlText $item.Confidence) + '</td><td>' + (ConvertTo-Wtp18HtmlText $item.Reason) + '</td></tr>'))
        }
        $warningRows = ''
        foreach ($w in @($rec.Warnings)) { $warningRows += '<li>' + (ConvertTo-Wtp18HtmlText $w) + '</li>' }
        $recommendationBlock = @"
<h2>Recommended Fix</h2>
<p><strong>Recommended:</strong> $(ConvertTo-Wtp18HtmlText $rec.Summary.Recommended) |
<strong>Needs consent:</strong> $(ConvertTo-Wtp18HtmlText $rec.Summary.NeedsConsent) |
<strong>Deferred:</strong> $(ConvertTo-Wtp18HtmlText $rec.Summary.Deferred) |
<strong>Not recommended:</strong> $(ConvertTo-Wtp18HtmlText $rec.Summary.NotRecommended) |
<strong>Blocked:</strong> $(ConvertTo-Wtp18HtmlText $rec.Summary.Blocked)</p>
<ul>$warningRows</ul>
<table>
<thead><tr><th>Action</th><th>Decision</th><th>Confidence</th><th>Reason</th></tr></thead>
<tbody>
$($rr -join "`n")
</tbody>
</table>
"@
    }

    $journalBlock = '<p class="small">No apply journal attached. Preview mode is read-only.</p>'
    if (-not [string]::IsNullOrWhiteSpace($JournalPath) -and (Test-Path -LiteralPath $JournalPath)) {
        $journal = Read-Wtp18Json -Path $JournalPath
        $jr = New-Object System.Collections.Generic.List[string]
        foreach ($entry in @($journal.Entries)) {
            $class = ([string]$entry.ApplyStatus).ToLowerInvariant()
            [void]$jr.Add(('<tr class="' + $class + '"><td>' + (ConvertTo-Wtp18HtmlText $entry.ActionId) + '</td><td>' + (ConvertTo-Wtp18HtmlText $entry.Type) + '</td><td>' + (ConvertTo-Wtp18HtmlText $entry.ApplyStatus) + '</td><td>' + (ConvertTo-Wtp18HtmlText $entry.VerifyStatus) + '</td><td>' + (ConvertTo-Wtp18HtmlText $entry.RollbackStatus) + '</td><td>' + (ConvertTo-Wtp18HtmlText $entry.Error) + '</td></tr>'))
        }
        $journalBlock = @"
<h2>Journal</h2>
<p><strong>Total:</strong> $(ConvertTo-Wtp18HtmlText $journal.Summary.Total) |
<strong>Verified:</strong> $(ConvertTo-Wtp18HtmlText $journal.Summary.Verified) |
<strong>Failed:</strong> $(ConvertTo-Wtp18HtmlText $journal.Summary.Failed) |
<strong>Blocked:</strong> $(ConvertTo-Wtp18HtmlText $journal.Summary.Blocked) |
<strong>Skipped:</strong> $(ConvertTo-Wtp18HtmlText $journal.Summary.Skipped) |
<strong>RolledBack:</strong> $(ConvertTo-Wtp18HtmlText $journal.Summary.RolledBack)</p>
<table>
<thead><tr><th>Action</th><th>Type</th><th>Apply</th><th>Verify</th><th>Rollback</th><th>Error</th></tr></thead>
<tbody>
$($jr -join "`n")
</tbody>
</table>
"@
    }

    $changesBlock = '<p class="small">No change records attached.</p>'
    if (-not [string]::IsNullOrWhiteSpace($JournalPath) -and (Test-Path -LiteralPath $JournalPath)) {
        if (Get-Command -Name New-Wtp18ChangeRecord -ErrorAction SilentlyContinue) {
            $changeJournal = Read-Wtp18Json -Path $JournalPath
            $changeRowsPl = New-Object System.Collections.Generic.List[string]
            $changeRowsEn = New-Object System.Collections.Generic.List[string]
            foreach ($entry in @(Get-Wtp18ObjectArrayProperty -InputObject $changeJournal -Name 'Entries')) {
                $recordPl = New-Wtp18ChangeRecord -Entry $entry -Language 'pl'
                $recordEn = New-Wtp18ChangeRecord -Entry $entry -Language 'en'
                $changeRowsPl.Add('<tr><td>' + (ConvertTo-Wtp18HtmlText $recordPl.ActionId) + '</td><td>' + (ConvertTo-Wtp18HtmlText $recordPl.Before) + '</td><td>' + (ConvertTo-Wtp18HtmlText $recordPl.After) + '</td><td>' + (ConvertTo-Wtp18HtmlText $recordPl.Status) + '</td><td>' + (ConvertTo-Wtp18HtmlText $recordPl.Rollback) + '</td><td>' + (ConvertTo-Wtp18HtmlText $(if ($recordPl.Verified) { (Get-Wtp18CatalogText 'engine.report.verifiedYes' 'pl') } elseif ($recordPl.Compliant) { (Get-Wtp18CatalogText 'engine.report.compliant' 'pl') } else { (Get-Wtp18CatalogText 'engine.report.verifiedNo' 'pl') })) + '</td></tr>') | Out-Null
                $changeRowsEn.Add('<tr><td>' + (ConvertTo-Wtp18HtmlText $recordEn.ActionId) + '</td><td>' + (ConvertTo-Wtp18HtmlText $recordEn.Before) + '</td><td>' + (ConvertTo-Wtp18HtmlText $recordEn.After) + '</td><td>' + (ConvertTo-Wtp18HtmlText $recordEn.Status) + '</td><td>' + (ConvertTo-Wtp18HtmlText $recordEn.Rollback) + '</td><td>' + (ConvertTo-Wtp18HtmlText $(if ($recordEn.Verified) { (Get-Wtp18CatalogText 'engine.report.verifiedYes' 'en') } elseif ($recordEn.Compliant) { (Get-Wtp18CatalogText 'engine.report.compliant' 'en') } else { (Get-Wtp18CatalogText 'engine.report.verifiedNo' 'en') })) + '</td></tr>') | Out-Null
            }
            $changesBlock = @"
$(Get-Wtp18CatalogText 'engine.report.changesHeading' 'pl')
<table>
$(Get-Wtp18CatalogText 'engine.report.tableHead' 'pl')
<tbody>
$($changeRowsPl -join "`n")
</tbody>
</table>
$(Get-Wtp18CatalogText 'engine.report.stateNote' 'pl')
<h3>English state view</h3>
<table>
<thead><tr><th>Action</th><th>Before</th><th>After</th><th>Status</th><th>Rollback</th><th>Verified</th></tr></thead>
<tbody>
$($changeRowsEn -join "`n")
</tbody>
</table>
"@
        }
    }

    $diffBlock = '<p class="small">No after-scan/diff attached yet.</p>'
    if (-not [string]::IsNullOrWhiteSpace($DiffPath) -and (Test-Path -LiteralPath $DiffPath)) {
        $diff = Read-Wtp18Json -Path $DiffPath
        $diffBlock = @"
<h2>Performance Before/After</h2>
<p><strong>Processes:</strong> $(ConvertTo-Wtp18HtmlText $diff.Performance.ProcessCountBefore) → $(ConvertTo-Wtp18HtmlText $diff.Performance.ProcessCountAfter) |
<strong>Delta:</strong> $(ConvertTo-Wtp18HtmlText $diff.Performance.ProcessCountDelta)</p>
<p><strong>Working set MB:</strong> $(ConvertTo-Wtp18HtmlText $diff.Performance.TotalWorkingSetMbBefore) → $(ConvertTo-Wtp18HtmlText $diff.Performance.TotalWorkingSetMbAfter) |
<strong>Delta:</strong> $(ConvertTo-Wtp18HtmlText $diff.Performance.TotalWorkingSetMbDelta)</p>
<p><strong>Commit MB:</strong> $(ConvertTo-Wtp18HtmlText $diff.Performance.CommitMbBefore) → $(ConvertTo-Wtp18HtmlText $diff.Performance.CommitMbAfter) |
<strong>Delta:</strong> $(ConvertTo-Wtp18HtmlText $diff.Performance.CommitMbDelta)</p>
<p><strong>CPU %:</strong> $(ConvertTo-Wtp18HtmlText $diff.Performance.CpuPercentBefore) → $(ConvertTo-Wtp18HtmlText $diff.Performance.CpuPercentAfter) |
<strong>Delta:</strong> $(ConvertTo-Wtp18HtmlText $diff.Performance.CpuPercentDelta)</p>
<p><strong>Startup entries:</strong> $(ConvertTo-Wtp18HtmlText $diff.Performance.StartupEntryCountBefore) → $(ConvertTo-Wtp18HtmlText $diff.Performance.StartupEntryCountAfter) |
<strong>Delta:</strong> $(ConvertTo-Wtp18HtmlText $diff.Performance.StartupEntryCountDelta)</p>
"@
    }

    $verdictBlock = '<p class="small">No post-optimize verdict attached. It appears only after a real Optimize/Apply run with before/after scans.</p>'
    if (-not [string]::IsNullOrWhiteSpace($PostOptimizeVerdictPath) -and (Test-Path -LiteralPath $PostOptimizeVerdictPath)) {
        $verdict = Read-Wtp18Json -Path $PostOptimizeVerdictPath
        $score = Get-Wtp18ObjectNoteProperty -InputObject $verdict -Name 'Score' -Default $null
        $beforeScore = Get-Wtp18ObjectNoteProperty -InputObject $score -Name 'Before' -Default '?'
        $afterScore = Get-Wtp18ObjectNoteProperty -InputObject $score -Name 'After' -Default '?'
        $deltaScore = Get-Wtp18ObjectNoteProperty -InputObject $score -Name 'Delta' -Default 0
        $verdictText = Get-Wtp19VerdictLabel -Value ([string](Get-Wtp18ObjectNoteProperty -InputObject $score -Name 'Verdict' -Default 'Unknown')) -Language en
        $confidence = Get-Wtp18ObjectNoteProperty -InputObject $score -Name 'Confidence' -Default 'medium'
        $improvedRows = New-Object System.Collections.Generic.List[string]
        foreach ($i in @(Get-Wtp18ObjectArrayProperty -InputObject $verdict -Name 'Improved' | Select-Object -First 8)) { [void]$improvedRows.Add('<li>' + (ConvertTo-Wtp18HtmlText $i) + '</li>') }
        $restartRows = New-Object System.Collections.Generic.List[string]
        foreach ($i in @(Get-Wtp18ObjectArrayProperty -InputObject $verdict -Name 'NeedsRestart' | Select-Object -First 8)) { [void]$restartRows.Add('<li>' + (ConvertTo-Wtp18HtmlText $i) + '</li>') }
        $limitRows = New-Object System.Collections.Generic.List[string]
        foreach ($i in @(Get-Wtp18ObjectArrayProperty -InputObject $verdict -Name 'StillLimitsScore' | Select-Object -First 8)) { [void]$limitRows.Add('<li>' + (ConvertTo-Wtp18HtmlText $i) + '</li>') }
        $verdictBlock = @"
<h2>System Performance Verdict</h2>
<p><strong>Before:</strong> $(ConvertTo-Wtp18HtmlText $beforeScore)/100 |
<strong>After:</strong> $(ConvertTo-Wtp18HtmlText $afterScore)/100 |
<strong>Effect:</strong> $(ConvertTo-Wtp18HtmlText $deltaScore) points |
<strong>Verdict:</strong> $(ConvertTo-Wtp18HtmlText $verdictText) |
<strong>Confidence:</strong> $(ConvertTo-Wtp18HtmlText $confidence)</p>
<h3>Improved / completed</h3>
<ul>$($improvedRows -join "`n")</ul>
<h3>Needs restart</h3>
<ul>$($restartRows -join "`n")</ul>
<h3>Still limiting score</h3>
<ul>$($limitRows -join "`n")</ul>
<p class="small">This is a system-state verdict, not an FPS promise.</p>
"@
    }

    $html = @"
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>$reportTitle</title>
<style>
body { font-family: Segoe UI, Arial, sans-serif; margin: 28px; color: #1f2937; }
h1, h2 { color: #111827; }
.card { border: 1px solid #d1d5db; border-radius: 10px; padding: 16px; margin: 16px 0; background: #f9fafb; }
table { border-collapse: collapse; width: 100%; margin-top: 12px; }
th, td { border: 1px solid #d1d5db; padding: 8px; text-align: left; font-size: 13px; }
th { background: #e5e7eb; }
tr.planned, tr.verified, tr.rolledback, tr.recommended { background: #ecfdf5; }
tr.skipped, tr.backedup, tr.applied, tr.needsconsent, tr.deferred { background: #fffbeb; }
tr.blocked, tr.invalid, tr.failed, tr.rollbackfailed, tr.notrecommended { background: #fef2f2; }
.small { color: #6b7280; font-size: 12px; }
</style>
</head>
<body>
<h1>$reportTitle</h1>
<p class="small">Generated: $(ConvertTo-Wtp18HtmlText $plan.GeneratedAt)</p>
<div class="card">
<h2>System Summary</h2>
<p><strong>Windows:</strong> $(ConvertTo-Wtp18HtmlText $scan.System.Caption) $(ConvertTo-Wtp18HtmlText $scan.System.Version) build $(ConvertTo-Wtp18HtmlText $scan.System.BuildNumber)</p>
<p><strong>Laptop:</strong> $(ConvertTo-Wtp18HtmlText $scan.System.IsLaptop) | <strong>Battery:</strong> $(ConvertTo-Wtp18HtmlText $scan.System.BatteryPresent)</p>
<p><strong>Power plan:</strong> $(ConvertTo-Wtp18HtmlText $scan.Power.ActiveScheme)</p>
<p><strong>Processes:</strong> $(ConvertTo-Wtp18HtmlText $scan.Performance.ProcessCount) |
<strong>Working set:</strong> $(ConvertTo-Wtp18HtmlText $scan.Performance.TotalWorkingSetMb) MB |
<strong>Commit:</strong> $(ConvertTo-Wtp18HtmlText $scan.Performance.CommitMb) MB |
<strong>CPU:</strong> $(ConvertTo-Wtp18HtmlText $scan.Performance.CpuPercent)% |
<strong>Startup entries:</strong> $(ConvertTo-Wtp18HtmlText $scan.Performance.StartupEntryCount)</p>
</div>
<div class="card">
<h2>Auto Profile Suggestion</h2>
$autoProfileBlock
</div>
<div class="card">
<h2>Plan Summary</h2>
<p><strong>Profile:</strong> $(ConvertTo-Wtp18HtmlText $plan.Profile)</p>
<p><strong>Total:</strong> $(ConvertTo-Wtp18HtmlText $plan.Summary.Total) |
<strong>Planned:</strong> $(ConvertTo-Wtp18HtmlText $plan.Summary.Planned) |
<strong>Skipped:</strong> $(ConvertTo-Wtp18HtmlText $plan.Summary.Skipped) |
<strong>Blocked:</strong> $(ConvertTo-Wtp18HtmlText $plan.Summary.Blocked) |
<strong>Invalid:</strong> $(ConvertTo-Wtp18HtmlText $plan.Summary.Invalid) |
<strong>Consent required:</strong> $(ConvertTo-Wtp18HtmlText $plan.Summary.ConsentRequired)</p>
</div>
<div class="card">
$recommendationBlock
</div>
<div class="card">
$diffBlock
</div>
<div class="card">
$verdictBlock
</div>
<div class="card">
<h2>Action Plan</h2>
<table>
<thead><tr><th>Action</th><th>Status</th><th>Risk</th><th>Rollback</th><th>Reason</th></tr></thead>
<tbody>
$($rows -join "`n")
</tbody>
</table>
</div>
<div class="card">
$journalBlock
</div>
<div class="card">
$changesBlock
</div>
<p class="small">Recommended Fix is conservative. It recommends only reversible actions and keeps Appx/destructive changes opt-in.</p>
</body>
</html>
"@
    $parent = Split-Path -Parent $OutputPath
    if ($parent) { New-Wtp18Directory -Path $parent | Out-Null }
    $html | Set-Content -LiteralPath $OutputPath -Encoding UTF8
    return $OutputPath
}

function Invoke-Wtp18Preview {
    param(
        [string]$ProjectRoot = '',
        [Alias('Profile')][string]$ProfileName = 'safe',
        [string[]]$ForceIncludeActionId = @(),
        [string[]]$ForceExcludeActionId = @()
    )
    $session = New-Wtp18Session -ProjectRoot $ProjectRoot -Name ('preview-' + $ProfileName)
    $scanPath = Join-Path $session.Path 'scan-before.json'
    $planPath = Join-Path $session.Path 'plan.json'
    $recommendationPath = Join-Path $session.Path 'recommended-fix.json'
    $manifestPath = Join-Path $session.Path 'manifest.json'
    $reportPath = Join-Path $session.Path 'report.html'
    Invoke-Wtp18SmartScan -ProjectRoot $ProjectRoot -OutputPath $scanPath | Out-Null
    New-Wtp18Plan -ProjectRoot $ProjectRoot -Profile $ProfileName -ScanPath $scanPath -OutputPath $planPath -ForceIncludeActionId $ForceIncludeActionId -ForceExcludeActionId $ForceExcludeActionId | Out-Null
    New-Wtp18RecommendedFix -ProjectRoot $ProjectRoot -ScanPath $scanPath -PlanPath $planPath -OutputPath $recommendationPath | Out-Null
    New-Wtp18Manifest -SessionId $session.SessionId -Profile $ProfileName -ScanPath $scanPath -PlanPath $planPath -OutputPath $manifestPath | Out-Null
    New-Wtp18HtmlReport -ScanPath $scanPath -PlanPath $planPath -OutputPath $reportPath -RecommendationPath $recommendationPath | Out-Null
    return [pscustomobject]@{ SessionId=$session.SessionId; Path=$session.Path; Scan=$scanPath; Plan=$planPath; RecommendedFix=$recommendationPath; Manifest=$manifestPath; Report=$reportPath }
}

function Get-Wtp18WindowsUpdatePolicyState {
    $policyPaths = @(
        'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate',
        'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
    )
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($path in $policyPaths) {
        try {
            if (Test-Path -LiteralPath $path) {
                $props = Get-ItemProperty -LiteralPath $path -ErrorAction Stop
                foreach ($p in @($props.PSObject.Properties)) {
                    if ($p.Name -in @('PSPath','PSParentPath','PSChildName','PSDrive','PSProvider')) { continue }
                    [void]$items.Add([pscustomobject]@{ Path=$path; Name=$p.Name; Value=$p.Value })
                }
            }
        } catch {
            [void]$items.Add([pscustomobject]@{ Path=$path; Name='__error'; Value=$_.Exception.Message })
        }
    }
    return @($items.ToArray())
}

function Get-Wtp18WindowsUpdateGuardReport {
    param(
        [string]$ProjectRoot = '',
        [string]$ScanPath = '',
        [string]$OutputPath = ''
    )

    $scan = $null
    if (-not [string]::IsNullOrWhiteSpace($ScanPath) -and (Test-Path -LiteralPath $ScanPath)) {
        $scan = Read-Wtp18Json -Path $ScanPath
    } else {
        $scan = Invoke-Wtp18SmartScan -ProjectRoot $ProjectRoot
    }

    $findings = New-Object System.Collections.Generic.List[object]
    $summary = [ordered]@{ Status='Healthy'; Critical=0; Warning=0; Info=0; Deferred=0 }

    if ($scan.WindowsUpdate -and [bool]$scan.WindowsUpdate.PendingReboot) {
        $pendingSources = @($scan.WindowsUpdate.PendingSources | ForEach-Object { [string]$_ })
        $hardPending = @($pendingSources | Where-Object {
            $_ -match 'Component Based Servicing\\RebootPending' -or $_ -match 'WindowsUpdate\\Auto Update\\RebootRequired'
        }).Count -gt 0

        if ($hardPending) {
            $summary.Status = 'Deferred'
            $summary.Deferred++
            [void]$findings.Add([pscustomobject]@{
                Id='windows-servicing-reboot-pending'
                Severity='Warning'
                Status='Deferred'
                Message='Windows servicing requires a reboot. Restart-sensitive repair and servicing actions will be deferred; reversible optimization actions may still run.'
                Evidence=$pendingSources
            })
        } else {
            $summary.Info++
            [void]$findings.Add([pscustomobject]@{
                Id='soft-file-rename-reboot-marker'
                Severity='Info'
                Status='Observed'
                Message='A PendingFileRenameOperations marker exists. It is recorded as advisory and does not globally block reversible optimization actions.'
                Evidence=$pendingSources
            })
        }
    }

    $requiredServices = @('wuauserv','bits','cryptsvc','trustedinstaller')
    foreach ($name in $requiredServices) {
        $svc = $null
        if ($scan.WindowsUpdate -and $scan.WindowsUpdate.Services) {
            $svc = @($scan.WindowsUpdate.Services | Where-Object { ([string]$_.Name).ToLowerInvariant() -eq $name.ToLowerInvariant() } | Select-Object -First 1)
            if ($svc.Count -gt 0) { $svc = $svc[0] } else { $svc = $null }
        }
        if ($null -eq $svc) {
            $summary.Warning++
            [void]$findings.Add([pscustomobject]@{ Id=('wu-service-missing-from-scan-' + $name); Severity='Warning'; Status='Unknown'; Message=('Windows Update service not present in Smart Scan result: ' + $name); Evidence=@() })
        } elseif (-not [bool]$svc.Exists) {
            $summary.Critical++
            $summary.Status = 'Attention'
            [void]$findings.Add([pscustomobject]@{ Id=('wu-service-not-found-' + $name); Severity='Critical'; Status='Missing'; Message=('Core Windows Update service was not found: ' + $name); Evidence=@($svc.Error) })
        } elseif ((Get-Wtp18ServiceStartModeSafe -Name $svc.Name -FallbackObject $svc) -eq 'Disabled') {
            $summary.Critical++
            $summary.Status = 'Attention'
            [void]$findings.Add([pscustomobject]@{ Id=('wu-service-disabled-' + $name); Severity='Critical'; Status='Blocked'; Message=('Core Windows Update service is Disabled and must not be disabled by WinTunePro: ' + $name); Evidence=@(('Status=' + $svc.Status), ('StartType=' + $svc.StartType)) })
        } else {
            $summary.Info++
            [void]$findings.Add([pscustomobject]@{ Id=('wu-service-ok-' + $name); Severity='Info'; Status='OK'; Message=('Core Windows Update service exists and is not disabled: ' + $name); Evidence=@(('Status=' + $svc.Status), ('StartType=' + $svc.StartType)) })
        }
    }

    $policies = @(Get-Wtp18WindowsUpdatePolicyState)
    foreach ($p in $policies) {
        $name = [string]$p.Name
        if ($name -eq '__error') {
            $summary.Warning++
            [void]$findings.Add([pscustomobject]@{ Id='wu-policy-read-error'; Severity='Warning'; Status='Unknown'; Message='Could not read one Windows Update policy key.'; Evidence=@([string]$p.Value) })
            continue
        }
        if ($name -in @('NoAutoUpdate','DisableWindowsUpdateAccess','DoNotConnectToWindowsUpdateInternetLocations')) {
            $summary.Warning++
            if ($summary.Status -eq 'Healthy') { $summary.Status = 'Attention' }
            [void]$findings.Add([pscustomobject]@{ Id=('wu-policy-' + $name); Severity='Warning'; Status='PolicyPresent'; Message=('Windows Update policy present: ' + $name); Evidence=@(('Path=' + $p.Path), ('Value=' + [string]$p.Value)) })
        }
    }

    if ($findings.Count -eq 0) {
        $summary.Info++
        [void]$findings.Add([pscustomobject]@{ Id='wu-guard-no-findings'; Severity='Info'; Status='OK'; Message='No Windows Update Guard findings.'; Evidence=@() })
    }

    $report = [pscustomobject]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        GeneratedAt=(Get-Date).ToString('o')
        Summary=[pscustomobject]$summary
        Services=$scan.WindowsUpdate.Services
        Policies=@($policies)
        Findings=@($findings.ToArray())
    }

    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) { Write-Wtp18Json -Path $OutputPath -InputObject $report -Depth 32 | Out-Null }
    return $report
}
