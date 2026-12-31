# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: scan score and post-optimize verdict.
# --- WinTunePro v18 Stage17: Post-Optimize Verdict / client-facing result ---

function ConvertTo-Wtp18NullableDouble {
    param($Value)
    if ($null -eq $Value) { return $null }
    try {
        $text = [string]$Value
        if ([string]::IsNullOrWhiteSpace($text)) { return $null }
        return [double]$Value
    } catch {
        return $null
    }
}

function Get-Wtp18VerdictGrade {
    param([int]$Score)
    if ($Score -ge 90) { return 'Excellent' }
    if ($Score -ge 75) { return 'Good' }
    if ($Score -ge 60) { return 'Fair' }
    return 'NeedsAttention'
}

function Add-Wtp18ScorePenalty {
    param(
        [Parameter(Mandatory=$true)]$List,
        [string]$Category,
        [int]$Points,
        [string]$Reason
    )
    if ($Points -le 0) { return }
    [void]$List.Add([pscustomobject]@{
        Category=$Category
        Points=[int]$Points
        Reason=$Reason
    })
}

function Get-Wtp18ScanScore {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)]$Scan)

    $penalties = New-Object System.Collections.Generic.List[object]
    $notes = New-Object System.Collections.Generic.List[string]

    $perf = Get-Wtp18ObjectNoteProperty -InputObject $Scan -Name 'Performance' -Default $null
    $hardware = Get-Wtp18ObjectNoteProperty -InputObject $Scan -Name 'Hardware' -Default $null
    $wu = Get-Wtp18ObjectNoteProperty -InputObject $Scan -Name 'WindowsUpdate' -Default $null
    $security = Get-Wtp18ObjectNoteProperty -InputObject $Scan -Name 'Security' -Default $null
    $enterprise = Get-Wtp18ObjectNoteProperty -InputObject $Scan -Name 'Enterprise' -Default $null

    $processCount = ConvertTo-Wtp18NullableDouble (Get-Wtp18ObjectNoteProperty -InputObject $perf -Name 'ProcessCount' -Default $null)
    $cpuPercent = ConvertTo-Wtp18NullableDouble (Get-Wtp18ObjectNoteProperty -InputObject $perf -Name 'CpuPercent' -Default $null)
    $cpuReliable = [bool](Get-Wtp18ObjectNoteProperty -InputObject $perf -Name 'CpuPercentReliable' -Default $false)
    $startupCount = ConvertTo-Wtp18NullableDouble (Get-Wtp18ObjectNoteProperty -InputObject $perf -Name 'StartupEntryCount' -Default $null)
    $workingSetMb = ConvertTo-Wtp18NullableDouble (Get-Wtp18ObjectNoteProperty -InputObject $perf -Name 'TotalWorkingSetMb' -Default $null)
    $totalMemoryGb = ConvertTo-Wtp18NullableDouble (Get-Wtp18ObjectNoteProperty -InputObject $hardware -Name 'TotalMemoryGB' -Default $null)

    if ($null -ne $processCount) {
        if ($processCount -gt 220) { Add-Wtp18ScorePenalty -List $penalties -Category 'BackgroundLoad' -Points 10 -Reason ('Very high process count: ' + [int]$processCount) }
        elseif ($processCount -gt 180) { Add-Wtp18ScorePenalty -List $penalties -Category 'BackgroundLoad' -Points 7 -Reason ('High process count: ' + [int]$processCount) }
        elseif ($processCount -gt 140) { Add-Wtp18ScorePenalty -List $penalties -Category 'BackgroundLoad' -Points 4 -Reason ('Moderate process count: ' + [int]$processCount) }
    } else {
        [void]$notes.Add('Process count was not available; score confidence is lower.')
    }

    if ($cpuReliable -and $null -ne $cpuPercent) {
        if ($cpuPercent -gt 35) { Add-Wtp18ScorePenalty -List $penalties -Category 'Responsiveness' -Points 15 -Reason ('High CPU load during scan: ' + $cpuPercent + '%') }
        elseif ($cpuPercent -gt 20) { Add-Wtp18ScorePenalty -List $penalties -Category 'Responsiveness' -Points 10 -Reason ('Elevated CPU load during scan: ' + $cpuPercent + '%') }
        elseif ($cpuPercent -gt 10) { Add-Wtp18ScorePenalty -List $penalties -Category 'Responsiveness' -Points 5 -Reason ('Noticeable CPU load during scan: ' + $cpuPercent + '%') }
    } else {
        [void]$notes.Add('CPU sample is not marked reliable; CPU load has low weight in this verdict.')
    }

    if ($null -ne $startupCount) {
        if ($startupCount -gt 30) { Add-Wtp18ScorePenalty -List $penalties -Category 'Startup' -Points 12 -Reason ('Very heavy startup list: ' + [int]$startupCount + ' entries') }
        elseif ($startupCount -gt 15) { Add-Wtp18ScorePenalty -List $penalties -Category 'Startup' -Points 6 -Reason ('Heavy startup list: ' + [int]$startupCount + ' entries') }
        elseif ($startupCount -gt 8) { Add-Wtp18ScorePenalty -List $penalties -Category 'Startup' -Points 3 -Reason ('Moderate startup list: ' + [int]$startupCount + ' entries') }
    }

    if ($null -ne $workingSetMb -and $null -ne $totalMemoryGb -and $totalMemoryGb -gt 0) {
        $memoryPercent = [math]::Round(($workingSetMb / ($totalMemoryGb * 1024)) * 100, 1)
        if ($memoryPercent -gt 80) { Add-Wtp18ScorePenalty -List $penalties -Category 'Memory' -Points 10 -Reason ('High working set pressure: ' + $memoryPercent + '% of RAM') }
        elseif ($memoryPercent -gt 65) { Add-Wtp18ScorePenalty -List $penalties -Category 'Memory' -Points 5 -Reason ('Moderate working set pressure: ' + $memoryPercent + '% of RAM') }
    }

    $pendingRebootClass = Get-Wtp18PendingRebootClass -WindowsUpdate $wu
    if ($pendingRebootClass.Blocking) {
        Add-Wtp18ScorePenalty -List $penalties -Category 'Stability' -Points 12 -Reason 'Windows servicing reports a hard pending reboot (CBS/WU).'
    } elseif ($pendingRebootClass.SoftOnly) {
        [void]$notes.Add('PendingFileRenameOperations marker detected (soft); no score penalty was applied.')
    }

    $defender = Get-Wtp18ObjectNoteProperty -InputObject $security -Name 'Defender' -Default $null
    $defenderAvailable = [bool](Get-Wtp18ObjectNoteProperty -InputObject $defender -Name 'Available' -Default $false)
    $rtp = Get-Wtp18ObjectNoteProperty -InputObject $defender -Name 'RealtimeProtectionEnabled' -Default $null
    if ($defenderAvailable -and $null -ne $rtp -and -not [bool]$rtp) {
        Add-Wtp18ScorePenalty -List $penalties -Category 'SecurityPosture' -Points 10 -Reason 'Defender real-time protection appears disabled.'
    }

    $domainJoined = [bool](Get-Wtp18ObjectNoteProperty -InputObject $enterprise -Name 'DomainJoined' -Default $false)
    $mdmDetected = [bool](Get-Wtp18ObjectNoteProperty -InputObject $enterprise -Name 'MdmEnrollmentDetected' -Default $false)
    if ($domainJoined -or $mdmDetected) {
        [void]$notes.Add('Work/MDM indicators detected; aggressive policy changes should stay blocked or manual.')
    }

    $totalPenalty = 0
    $backgroundPenalty = 0
    $responsivenessPenalty = 0
    $startupPenalty = 0
    $memoryPenalty = 0
    $stabilityPenalty = 0
    $securityPenalty = 0
    foreach ($p in @($penalties.ToArray())) {
        $points = [int]$p.Points
        $totalPenalty += $points
        switch ([string]$p.Category) {
            'BackgroundLoad' { $backgroundPenalty += $points }
            'Responsiveness' { $responsivenessPenalty += $points }
            'Startup' { $startupPenalty += $points }
            'Memory' { $memoryPenalty += $points }
            'Stability' { $stabilityPenalty += $points }
            'SecurityPosture' { $securityPenalty += $points }
        }
    }

    $score = 100 - [math]::Min(100, $totalPenalty)
    if ($score -lt 0) { $score = 0 }
    if ($score -gt 100) { $score = 100 }

    return [pscustomobject]@{
        Score=[int]$score
        Grade=(Get-Wtp18VerdictGrade -Score ([int]$score))
        Penalty=[int]$totalPenalty
        CategoryScores=[ordered]@{
            Responsiveness=([int](100 - [math]::Min(100, $responsivenessPenalty + $backgroundPenalty)))
            BackgroundLoad=([int](100 - [math]::Min(100, $backgroundPenalty)))
            Startup=([int](100 - [math]::Min(100, $startupPenalty)))
            Memory=([int](100 - [math]::Min(100, $memoryPenalty)))
            Stability=([int](100 - [math]::Min(100, $stabilityPenalty)))
            SecurityPosture=([int](100 - [math]::Min(100, $securityPenalty)))
        }
        Signals=[ordered]@{
            ProcessCount=$processCount
            CpuPercent=$cpuPercent
            CpuPercentReliable=$cpuReliable
            StartupEntryCount=$startupCount
            WorkingSetMb=$workingSetMb
            TotalMemoryGB=$totalMemoryGb
            PendingReboot=[bool]($pendingRebootClass.Blocking -or $pendingRebootClass.SoftOnly)
            PendingRebootBlocking=[bool]$pendingRebootClass.Blocking
            PendingRebootSoftOnly=[bool]$pendingRebootClass.SoftOnly
        }
        Penalties=@($penalties.ToArray())
        Notes=@($notes.ToArray())
    }
}

function Get-Wtp18JournalSummaryNumber {
    param($Journal, [string]$Name)
    try {
        $summary = Get-Wtp18ObjectNoteProperty -InputObject $Journal -Name 'Summary' -Default $null
        $value = Get-Wtp18ObjectNoteProperty -InputObject $summary -Name $Name -Default 0
        if ($null -eq $value) { return 0 }
        return [int]$value
    } catch {
        return 0
    }
}

function New-Wtp18PostOptimizeVerdict {
    [CmdletBinding()]
    param(
        [string]$ProjectRoot = '',
        [Parameter(Mandatory=$true)][string]$BeforeScanPath,
        [Parameter(Mandatory=$true)][string]$AfterScanPath,
        [string]$DiffPath = '',
        [string]$JournalPath = '',
        [string]$PlanPath = '',
        [string]$OutputPath = '',
        [string]$TextOutputPath = '',
        [string]$SessionId = '',
        [string]$SessionPath = '',
        [string]$Source = 'GuardedApply'
    )

    if (-not (Test-Path -LiteralPath $BeforeScanPath)) { throw ('Before scan not found: ' + $BeforeScanPath) }
    if (-not (Test-Path -LiteralPath $AfterScanPath)) { throw ('After scan not found: ' + $AfterScanPath) }

    $before = Read-Wtp18Json -Path $BeforeScanPath
    $after = Read-Wtp18Json -Path $AfterScanPath
    $diff = $null
    if (-not [string]::IsNullOrWhiteSpace($DiffPath) -and (Test-Path -LiteralPath $DiffPath)) { $diff = Read-Wtp18Json -Path $DiffPath }
    $journal = $null
    if (-not [string]::IsNullOrWhiteSpace($JournalPath) -and (Test-Path -LiteralPath $JournalPath)) { $journal = Read-Wtp18Json -Path $JournalPath }
    $plan = $null
    if (-not [string]::IsNullOrWhiteSpace($PlanPath) -and (Test-Path -LiteralPath $PlanPath)) { $plan = Read-Wtp18Json -Path $PlanPath }

    $changeRecordsPl = @()
    $changeRecordsEn = @()
    if ($journal -and (Get-Command -Name New-Wtp18ChangeRecord -ErrorAction SilentlyContinue)) {
        $changeRecordsPl = @(Get-Wtp18ObjectArrayProperty -InputObject $journal -Name 'Entries' | ForEach-Object { New-Wtp18ChangeRecord -Entry $_ -Language 'pl' })
        $changeRecordsEn = @(Get-Wtp18ObjectArrayProperty -InputObject $journal -Name 'Entries' | ForEach-Object { New-Wtp18ChangeRecord -Entry $_ -Language 'en' })
    }

    $benchmarkRoot = if ($SessionPath) { $SessionPath } else { Split-Path -Parent $AfterScanPath }
    $benchmark = [pscustomobject]@{ Status='not-measured'; Delta=$null; Reason='No PresentMon comparison is available.' }
    if (Get-Command Compare-Wtp18Benchmark -ErrorAction SilentlyContinue) {
        $benchmark = Compare-Wtp18Benchmark -BeforePath (Join-Path $benchmarkRoot 'benchmark-before.json') -AfterPath (Join-Path $benchmarkRoot 'benchmark-after.json')
    }
    $beforeScore = Get-Wtp18ScanScore -Scan $before
    $afterScore = Get-Wtp18ScanScore -Scan $after
    $delta = [int]$afterScore.Score - [int]$beforeScore.Score

    $verified = Get-Wtp18JournalSummaryNumber -Journal $journal -Name 'Verified'
    $applied = Get-Wtp18JournalSummaryNumber -Journal $journal -Name 'Applied'
    $failed = Get-Wtp18JournalSummaryNumber -Journal $journal -Name 'Failed'
    $blocked = Get-Wtp18JournalSummaryNumber -Journal $journal -Name 'Blocked'
    $skipped = Get-Wtp18JournalSummaryNumber -Journal $journal -Name 'Skipped'
    $alreadyCompliant = Get-Wtp18JournalSummaryNumber -Journal $journal -Name 'AlreadyCompliant'
    $appliedLike = $verified + $applied
    $verifiedOrCompliant = $appliedLike + $alreadyCompliant

    $improved = New-Object System.Collections.Generic.List[string]
    $needsRestart = New-Object System.Collections.Generic.List[string]
    $stillLimits = New-Object System.Collections.Generic.List[string]
    $regressions = New-Object System.Collections.Generic.List[string]
    $guidance = New-Object System.Collections.Generic.List[string]

    $perfDiff = Get-Wtp18ObjectNoteProperty -InputObject $diff -Name 'Performance' -Default $null
    $procDelta = ConvertTo-Wtp18NullableDouble (Get-Wtp18ObjectNoteProperty -InputObject $perfDiff -Name 'ProcessCountDelta' -Default $null)
    $cpuDelta = ConvertTo-Wtp18NullableDouble (Get-Wtp18ObjectNoteProperty -InputObject $perfDiff -Name 'CpuPercentDelta' -Default $null)
    $wsDelta = ConvertTo-Wtp18NullableDouble (Get-Wtp18ObjectNoteProperty -InputObject $perfDiff -Name 'TotalWorkingSetMbDelta' -Default $null)
    $commitDelta = ConvertTo-Wtp18NullableDouble (Get-Wtp18ObjectNoteProperty -InputObject $perfDiff -Name 'CommitMbDelta' -Default $null)
    $startupDelta = ConvertTo-Wtp18NullableDouble (Get-Wtp18ObjectNoteProperty -InputObject $perfDiff -Name 'StartupEntryCountDelta' -Default $null)

    if ($null -ne $procDelta -and $procDelta -lt 0) { [void]$improved.Add(('Running process count is lower by ' + [math]::Abs([int]$procDelta) + '.')) }
    if ($null -ne $startupDelta -and $startupDelta -lt 0) { [void]$improved.Add(('Startup entries are lower by ' + [math]::Abs([int]$startupDelta) + '.')) }
    if ($null -ne $cpuDelta -and $cpuDelta -le -2) { [void]$improved.Add(('CPU load sample is lower by ' + [math]::Abs($cpuDelta) + ' percentage points.')) }
    if ($null -ne $wsDelta -and $wsDelta -le -256) { [void]$improved.Add(('Working set is lower by about ' + [math]::Abs([int]$wsDelta) + ' MB.')) }
    if ($null -ne $commitDelta -and $commitDelta -le -256) { [void]$improved.Add(('Commit usage is lower by about ' + [math]::Abs([int]$commitDelta) + ' MB.')) }
    if ($appliedLike -gt 0) { [void]$improved.Add(('Applied/verified actions: ' + $appliedLike + '. Some effects may appear only after reboot.')) }
    elseif ($alreadyCompliant -gt 0) { [void]$improved.Add(('Eligible actions already compliant: ' + $alreadyCompliant + '. No redundant mutation was required.')) }

    if ($null -ne $procDelta -and $procDelta -gt 8) { [void]$regressions.Add(('Process count increased by ' + [int]$procDelta + '. This can be normal if apps were opened during the scan.')) }
    if ($null -ne $cpuDelta -and $cpuDelta -gt 5) { [void]$regressions.Add(('CPU sample increased by ' + $cpuDelta + ' percentage points. Re-test on idle desktop before judging regression.')) }
    if ($null -ne $wsDelta -and $wsDelta -gt 512) { [void]$regressions.Add(('Working set increased by about ' + [int]$wsDelta + ' MB. Re-test after reboot if this persists.')) }
    if ($delta -lt -2) { [void]$regressions.Add(('Overall score dropped by ' + [math]::Abs($delta) + ' points. Review journal and repeat scan after reboot.')) }

    $afterWu = Get-Wtp18ObjectNoteProperty -InputObject $after -Name 'WindowsUpdate' -Default $null
    $afterPendingRebootClass = Get-Wtp18PendingRebootClass -WindowsUpdate $afterWu
    if ($afterPendingRebootClass.Blocking) {
        [void]$needsRestart.Add('Windows servicing still reports a hard pending reboot (CBS/WU).')
    } elseif ($afterPendingRebootClass.SoftOnly) {
        [void]$guidance.Add('PendingFileRenameOperations marker present (soft); not treated as a required restart.')
    }

    $restartActions = New-Object System.Collections.Generic.List[string]
    if ($journal) {
        foreach ($e in @(Get-Wtp18ObjectArrayProperty -InputObject $journal -Name 'Entries')) {
            $status = [string](Get-Wtp18ObjectNoteProperty -InputObject $e -Name 'ApplyStatus' -Default '')
            $requiresRestart = [bool](Get-Wtp18ObjectNoteProperty -InputObject $e -Name 'RequiresRestart' -Default $false)
            if ($requiresRestart -and (@('Applied','Verified') -contains $status)) {
                $aid = [string](Get-Wtp18ObjectNoteProperty -InputObject $e -Name 'ActionId' -Default '')
                if (-not [string]::IsNullOrWhiteSpace($aid)) { [void]$restartActions.Add($aid) }
            }
        }
    } elseif ($plan) {
        foreach ($item in @(Get-Wtp18ObjectArrayProperty -InputObject $plan -Name 'Items')) {
            $status = [string](Get-Wtp18ObjectNoteProperty -InputObject $item -Name 'Status' -Default '')
            $requiresRestart = [bool](Get-Wtp18ObjectNoteProperty -InputObject $item -Name 'RequiresRestart' -Default $false)
            if ($requiresRestart -and $status -eq 'Planned') {
                $aid = [string](Get-Wtp18ObjectNoteProperty -InputObject $item -Name 'ActionId' -Default '')
                if (-not [string]::IsNullOrWhiteSpace($aid)) { [void]$restartActions.Add($aid) }
            }
        }
    }
    if ($restartActions.Count -gt 0) {
        [void]$needsRestart.Add(('Restart recommended: ' + $restartActions.Count + ' applied/planned actions are marked RequiresRestart.'))
    }

    foreach ($p in @($afterScore.Penalties | Select-Object -First 8)) {
        [void]$stillLimits.Add([string]$p.Reason)
    }
    if ($failed -gt 0) { [void]$stillLimits.Add(('Failed actions in journal: ' + $failed + '.')) }
    if ($blocked -gt 0) { [void]$stillLimits.Add(('Blocked actions in journal: ' + $blocked + ' (usually safety guardrails).')) }

    if ($improved.Count -eq 0 -and $verifiedOrCompliant -eq 0) {
        [void]$improved.Add('No measurable improvement was detected in the short after-scan.')
    }

    [void]$guidance.Add('This is a system-state verdict, not an FPS promise.')
    [void]$guidance.Add('For fair comparison, close apps and repeat Analyze after reboot if NeedsRestart is not empty.')
    if ($needsRestart.Count -gt 0) { [void]$guidance.Add('Reboot before judging final effect.') }
    if ($failed -gt 0) { [void]$guidance.Add('Review journal.json before applying more changes.') }

    $verdict = 'NoMeasurableChange'
    if ($delta -ge 8) { $verdict = 'Improved' }
    elseif ($delta -ge 2) { $verdict = 'SlightlyImproved' }
    elseif ($delta -le -3) { $verdict = 'WorseReview' }
    elseif ($appliedLike -gt 0) { $verdict = 'AppliedNoImmediateMetricChange' }
    elseif ($alreadyCompliant -gt 0) { $verdict = 'AlreadyCompliant' }

    $confidence = 'medium'
    try {
        $beforeSignals = Get-Wtp18ObjectNoteProperty -InputObject $beforeScore -Name 'Signals' -Default $null
        $afterSignals = Get-Wtp18ObjectNoteProperty -InputObject $afterScore -Name 'Signals' -Default $null
        $beforeCpuReliable = [bool](Get-Wtp18ObjectNoteProperty -InputObject $beforeSignals -Name 'CpuPercentReliable' -Default $false)
        $afterCpuReliable = [bool](Get-Wtp18ObjectNoteProperty -InputObject $afterSignals -Name 'CpuPercentReliable' -Default $false)
        if ($beforeCpuReliable -and $afterCpuReliable) { $confidence = 'high' }
    } catch { $confidence = 'medium' }
    if ($journal -eq $null) { $confidence = 'medium' }

    # AUDIT: MIG-12 - the Polish verdict label comes from the catalogs.
    $verdictLabelPl = Get-Wtp18CatalogText ('engine.verdictText.' + $verdict) 'pl'

    $console = New-Object System.Collections.Generic.List[string]
    [void]$console.Add('System performance verdict after optimization')
    [void]$console.Add(('FPS / PresentMon: ' + $benchmark.Status + $(if ($benchmark.Status -eq 'measured') { '; delta=' + $benchmark.Delta.AvgFps } else { (Get-Wtp18CatalogText 'engine.verdict.fpsNotMeasured' 'pl') })))
    [void]$console.Add(('Before: ' + $beforeScore.Score + '/100 (' + $beforeScore.Grade + ')'))
    [void]$console.Add(('After : ' + $afterScore.Score + '/100 (' + $afterScore.Grade + ')'))
    [void]$console.Add(('Effect: ' + $(if ($delta -ge 0) { '+' + $delta } else { [string]$delta }) + ' points'))
    [void]$console.Add(('Verdict: ' + $verdict + ' | Confidence: ' + $confidence))

    $out = [pscustomobject]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        GeneratedAt=(Get-Date).ToString('o')
        Mode='PostOptimizeVerdict'
        Source=$Source
        SessionId=$SessionId
        Path=$SessionPath
        BeforeScan=$BeforeScanPath
        AfterScan=$AfterScanPath
        Diff=$DiffPath
        Journal=$JournalPath
        Plan=$PlanPath
        Score=[ordered]@{
            Before=[int]$beforeScore.Score
            After=[int]$afterScore.Score
            Delta=[int]$delta
            GradeBefore=[string]$beforeScore.Grade
            GradeAfter=[string]$afterScore.Grade
            Verdict=$verdict
            VerdictLabelPl=$verdictLabelPl
            Confidence=$confidence
        }
        CategoryScores=[ordered]@{
            Before=$beforeScore.CategoryScores
            After=$afterScore.CategoryScores
        }
        Measurement=[ordered]@{
            ProcessCountDelta=$procDelta
            CpuPercentDelta=$cpuDelta
            WorkingSetMbDelta=$wsDelta
            CommitMbDelta=$commitDelta
            StartupEntryCountDelta=$startupDelta
        }
        JournalSummary=[ordered]@{
            Verified=$verified
            Applied=$applied
            AlreadyCompliant=$alreadyCompliant
            VerifiedOrCompliant=$verifiedOrCompliant
            Failed=$failed
            Blocked=$blocked
            Skipped=$skipped
        }
        Improved=@($improved.ToArray())
        NeedsRestart=@($needsRestart.ToArray())
        StillLimitsScore=@($stillLimits.ToArray())
        Regressions=@($regressions.ToArray())
        Guidance=@($guidance.ToArray())
        Changes=$changeRecordsPl
        ChangesPl=$changeRecordsPl
        ChangesEn=$changeRecordsEn
        Benchmark=$benchmark
        ChangeRecordFields=@('Id','Before','After','Verified','Rollback')
        ConsoleSummary=@($console.ToArray())
    }

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $baseDir = Split-Path -Parent $AfterScanPath
        $OutputPath = Join-Path $baseDir 'post-optimize-verdict.json'
    }
    if ([string]::IsNullOrWhiteSpace($TextOutputPath)) {
        $TextOutputPath = Join-Path (Split-Path -Parent $OutputPath) 'post-optimize-verdict.txt'
    }
    Set-Wtp18ObjectNoteProperty -InputObject $out -Name 'OutputPath' -Value $OutputPath
    Set-Wtp18ObjectNoteProperty -InputObject $out -Name 'TextOutputPath' -Value $TextOutputPath
    Write-Wtp18Json -Path $OutputPath -InputObject $out -Depth 36 | Out-Null

    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($line in @($out.ConsoleSummary)) { [void]$lines.Add([string]$line) }
    [void]$lines.Add('')
    [void]$lines.Add('[+] Improved / completed:')
    foreach ($line in @($out.Improved)) { [void]$lines.Add('[+] ' + [string]$line) }
    [void]$lines.Add('')
    [void]$lines.Add('[!] Needs restart:')
    if (@($out.NeedsRestart).Count -eq 0) { [void]$lines.Add('[=] No explicit restart requirement detected by this verdict.') }
    else { foreach ($line in @($out.NeedsRestart)) { [void]$lines.Add('[!] ' + [string]$line) } }
    [void]$lines.Add('')
    [void]$lines.Add('[~] Still limiting score:')
    if (@($out.StillLimitsScore).Count -eq 0) { [void]$lines.Add('[=] No major limiter detected in the short after-scan.') }
    else { foreach ($line in @($out.StillLimitsScore)) { [void]$lines.Add('[~] ' + [string]$line) } }
    [void]$lines.Add('')
    [void]$lines.Add('Guidance:')
    foreach ($line in @($out.Guidance)) { [void]$lines.Add('[i] ' + [string]$line) }
    [void]$lines.Add('')
    [void]$lines.Add((Get-Wtp18CatalogText 'engine.verdict.changesPl' 'pl'))
    if (@($out.ChangesPl).Count -eq 0) { [void]$lines.Add((Get-Wtp18CatalogText 'engine.verdict.noChangesPl' 'pl')) }
    foreach ($record in @($out.ChangesPl)) { [void]$lines.Add('  - ' + (Format-Wtp18ChangeRecord -Record $record -Language 'pl')) }
    [void]$lines.Add('')
    [void]$lines.Add('[EN] Changes (before → after):')
    if (@($out.ChangesEn).Count -eq 0) { [void]$lines.Add('  No journaled changes.') }
    foreach ($record in @($out.ChangesEn)) { [void]$lines.Add('  - ' + (Format-Wtp18ChangeRecord -Record $record -Language 'en')) }
    [void]$lines.Add('')
    [void]$lines.Add(((Get-Wtp18CatalogText 'engine.verdict.resultPlPrefix' 'pl') + $verdictLabelPl + (Get-Wtp18CatalogText 'engine.verdict.confidenceSeparator' 'pl') + $confidence + (Get-Wtp18CatalogText 'engine.verdict.pointsSeparator' 'pl') + $delta))
    [void]$lines.Add(('[EN] Verdict: ' + (Get-Wtp19VerdictLabel -Value $verdict -Language en) + ' | Confidence: ' + $confidence + ' | Points: ' + $delta))

    $textParent = Split-Path -Parent $TextOutputPath
    if ($textParent) { New-Wtp18Directory -Path $textParent | Out-Null }
    [System.IO.File]::WriteAllLines($TextOutputPath, $lines.ToArray(), [System.Text.Encoding]::UTF8)

    return $out
}

function Get-Wtp19VerdictLabel {
    param([string]$Value,[string]$Language='')
    $Language = Resolve-Wtp18Language -Language $Language
    # AUDIT: MIG-12 - the labels come from the catalogs (engine.verdict.* keys).
    $labels=@{}
    foreach ($pair in (Get-Wtp18CatalogPairs 'engine.verdict.').GetEnumerator()) {
        $labels[$pair.Key]=@([string]$pair.Value.pl,[string]$pair.Value.en)
    }
    if ($labels.ContainsKey($Value)) {return $labels[$Value][$(if($Language -eq 'pl'){0}else{1})]}
    return (Get-Wtp18CatalogText 'engine.verdict.unknown' $Language)
}

function Get-Wtp18LatestPostOptimizeVerdict {
    [CmdletBinding()]
    param([string]$ProjectRoot = '')

    $runsRoot = Get-Wtp18RunsRoot -ProjectRoot $ProjectRoot
    if (-not (Test-Path -LiteralPath $runsRoot)) { return $null }

    foreach ($dir in @(Get-ChildItem -LiteralPath $runsRoot -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        $path = Join-Path $dir.FullName 'post-optimize-verdict.json'
        if (Test-Path -LiteralPath $path) {
            try {
                $v = Read-Wtp18Json -Path $path
                Set-Wtp18ObjectNoteProperty -InputObject $v -Name 'VerdictPath' -Value $path
                if (-not (Get-Wtp18ObjectNoteProperty -InputObject $v -Name 'Path' -Default $null)) {
                    Set-Wtp18ObjectNoteProperty -InputObject $v -Name 'Path' -Value $dir.FullName
                }
                return $v
            } catch {
                # Continue to older sessions if the newest verdict is malformed.
            }
        }
    }
    return $null
}
