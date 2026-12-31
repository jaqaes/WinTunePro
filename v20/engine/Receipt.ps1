# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: change receipt and adaptive analysis.
function New-Wtp18ChangeReceipt {
    [CmdletBinding()]
    param(
        [string]$ProjectRoot = '',
        [string]$JournalPath = '',
        [string]$PlanPath = '',
        [string]$RecommendationPath = '',
        [string]$OutputPath = '',
        [string]$TextOutputPath = '',
        [string]$SessionId = '',
        [string]$SessionPath = '',
        [string]$Source = 'GuardedApply'
    )

    $journal = $null
    if (-not [string]::IsNullOrWhiteSpace($JournalPath) -and (Test-Path -LiteralPath $JournalPath)) { $journal = Read-Wtp18Json -Path $JournalPath }
    $plan = $null
    if (-not [string]::IsNullOrWhiteSpace($PlanPath) -and (Test-Path -LiteralPath $PlanPath)) { $plan = Read-Wtp18Json -Path $PlanPath }
    $rec = $null
    if (-not [string]::IsNullOrWhiteSpace($RecommendationPath) -and (Test-Path -LiteralPath $RecommendationPath)) { $rec = Read-Wtp18Json -Path $RecommendationPath }

    $entries = @()
    if ($journal) { try { $entries = @($journal.Entries) } catch { $entries = @() } }
    $changed = @($entries | Where-Object { @('Applied','Verified') -contains [string]$_.ApplyStatus })
    $failed = @($entries | Where-Object {
        ([string]$_.ApplyStatus -in @('Failed','PartiallyApplied')) -or ([string]$_.VerifyStatus -eq 'VerifyFailed')
    })
    $alreadyCompliant = @($entries | Where-Object {
        ([string]$_.ApplyStatus -eq 'Skipped') -and
        ([string]$_.VerifyStatus -eq 'Verified') -and
        ([string]$_.Error -like 'No change required;*')
    })
    $alreadyCompliantIds = @($alreadyCompliant | ForEach-Object { [string]$_.EntryId })
    $skipped = @($entries | Where-Object {
        ([string]$_.ApplyStatus -eq 'Skipped') -and ($alreadyCompliantIds -notcontains [string]$_.EntryId)
    })
    $blocked = @($entries | Where-Object { [string]$_.ApplyStatus -eq 'Blocked' })

    $typeCounts = [ordered]@{}
    $categoryCounts = [ordered]@{}
    foreach ($e in @($changed)) {
        $t = [string](Get-Wtp18ObjectNoteProperty -InputObject $e -Name 'Type' -Default 'unknown')
        $c = [string](Get-Wtp18ObjectNoteProperty -InputObject $e -Name 'Category' -Default 'unknown')
        if (-not $typeCounts.Contains($t)) { $typeCounts[$t] = 0 }
        if (-not $categoryCounts.Contains($c)) { $categoryCounts[$c] = 0 }
        $typeCounts[$t] = [int]$typeCounts[$t] + 1
        $categoryCounts[$c] = [int]$categoryCounts[$c] + 1
    }

    $rollbackFull = @($changed | Where-Object { ([string](Get-Wtp18ObjectNoteProperty -InputObject $_ -Name 'Rollback' -Default '')).ToLowerInvariant() -eq 'full' }).Count
    $rollbackLimited = @($changed | Where-Object { ([string](Get-Wtp18ObjectNoteProperty -InputObject $_ -Name 'Rollback' -Default '')).ToLowerInvariant() -ne 'full' }).Count

    $notTouched = New-Object System.Collections.Generic.List[string]
    $notTouchedPl = New-Object System.Collections.Generic.List[string]
    # AUDIT: MIG-12 - the protected-items note comes from the catalogs.
    [void]$notTouched.Add((Get-Wtp18CatalogText 'engine.notTouched.defender' 'en'))
    [void]$notTouchedPl.Add((Get-Wtp18CatalogText 'engine.notTouched.defender' 'pl'))
    [void]$notTouched.Add((Get-Wtp18CatalogText 'engine.notTouched.update' 'en'))
    [void]$notTouchedPl.Add((Get-Wtp18CatalogText 'engine.notTouched.update' 'pl'))
    try {
        if ($rec) {
            $appxBlocked = @($rec.Items | Where-Object { ([string]$_.Type).ToLowerInvariant() -eq 'appx' -and (@('Blocked','NotRecommended','NeedsConsent') -contains [string]$_.Decision) }).Count
            if ($appxBlocked -gt 0) {
                [void]$notTouched.Add((Get-Wtp18CatalogText 'engine.notTouched.appx' 'en'))
                [void]$notTouchedPl.Add((Get-Wtp18CatalogText 'engine.notTouched.appx' 'pl'))
            }
        }
    } catch { $null = $_ }

    $skippedReasons = @($skipped | Select-Object -First 10 | ForEach-Object {
        ([string]$_.ActionId + ': ' + [string]$_.Error)
    })
    $failedReasons = @($failed | Select-Object -First 10 | ForEach-Object {
        ([string]$_.ActionId + ': ' + [string]$_.Error)
    })

    if (-not (Get-Command -Name New-Wtp18ChangeRecord -ErrorAction SilentlyContinue)) {
        throw 'Change receipt requires the WinTunePro.Hardening module (New-Wtp18ChangeRecord).'
    }
    $changeRecordsPl = @($entries | ForEach-Object { New-Wtp18ChangeRecord -Entry $_ -Language 'pl' })
    $changeRecordsEn = @($entries | ForEach-Object { New-Wtp18ChangeRecord -Entry $_ -Language 'en' })

    # AUDIT: MIG-12 - the receipt labels come from the catalogs (engine.receipt.* keys).
    $labels = @{ pl = @{}; en = @{} }
    foreach ($pair in (Get-Wtp18CatalogPairs 'engine.receipt.').GetEnumerator()) {
        $labels.pl[$pair.Key] = [string]$pair.Value.pl
        $labels.en[$pair.Key] = [string]$pair.Value.en
    }
    $textByLanguage = @{}
    foreach ($language in @('pl','en')) {
        $label = $labels[$language]
        $records = if ($language -eq 'pl') { $changeRecordsPl } else { $changeRecordsEn }
        $protected = if ($language -eq 'pl') { $notTouchedPl } else { $notTouched }
        $lines = New-Object System.Collections.Generic.List[string]
        [void]$lines.Add($label.Title)
        [void]$lines.Add('============================')
        [void]$lines.Add(($label.Generated + ' : ' + (Get-Date).ToString('o')))
        [void]$lines.Add(($label.Session + '   : ' + $SessionId))
        [void]$lines.Add(($label.Source + '    : ' + $Source))
        [void]$lines.Add('')
        [void]$lines.Add(($label.Changed + '   : ' + @($changed).Count))
        [void]$lines.Add(($label.Verified + '  : ' + @($changed | Where-Object { [string]$_.ApplyStatus -eq 'Verified' }).Count))
        [void]$lines.Add(($label.Compliant + ' : ' + @($alreadyCompliant).Count))
        [void]$lines.Add(($label.Skipped + '   : ' + @($skipped).Count))
        [void]$lines.Add(($label.Blocked + '   : ' + @($blocked).Count))
        [void]$lines.Add(($label.Failed + '    : ' + @($failed).Count))
        [void]$lines.Add(($label.Rollback + '  : ' + $label.Full + '=' + $rollbackFull + ', ' + $label.Limited + '=' + $rollbackLimited))
        [void]$lines.Add('')
        [void]$lines.Add($label.Changes + ':')
        if ($records.Count -eq 0) { [void]$lines.Add('  ' + $label.NoChanges) }
        foreach ($record in $records) { [void]$lines.Add('  - ' + (Format-Wtp18ChangeRecord -Record $record -Language $language)) }
        [void]$lines.Add('')
        [void]$lines.Add($label.ByType + ':')
        foreach ($k in @($typeCounts.Keys)) { [void]$lines.Add(('  - ' + $k + ': ' + $typeCounts[$k])) }
        [void]$lines.Add('')
        [void]$lines.Add($label.NotTouched + ':')
        foreach ($n in @($protected)) { [void]$lines.Add(('  - ' + $n)) }
        if (@($failedReasons).Count -gt 0) {
            [void]$lines.Add('')
            [void]$lines.Add($label.Failures + ':')
            foreach ($f in @($failedReasons)) { [void]$lines.Add(('  - ' + $f)) }
        }
        $textByLanguage[$language] = ($lines.ToArray() -join [Environment]::NewLine)
    }

    $out = [pscustomobject]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        GeneratedAt=(Get-Date).ToString('o')
        Mode='ChangeReceipt'
        Source=$Source
        SessionId=$SessionId
        Path=$SessionPath
        JournalPath=$JournalPath
        PlanPath=$PlanPath
        RecommendationPath=$RecommendationPath
        Summary=[ordered]@{
            Changed=@($changed).Count
            Verified=@($changed | Where-Object { [string]$_.ApplyStatus -eq 'Verified' }).Count
            AlreadyCompliant=@($alreadyCompliant).Count
            VerifiedOrCompliant=(@($changed | Where-Object { [string]$_.ApplyStatus -eq 'Verified' }).Count + @($alreadyCompliant).Count)
            Skipped=@($skipped).Count
            Blocked=@($blocked).Count
            Failed=@($failed).Count
            RollbackFull=$rollbackFull
            RollbackLimited=$rollbackLimited
        }
        ChangedByType=$typeCounts
        ChangedByCategory=$categoryCounts
        ChangedActionId=@($changed | ForEach-Object { [string]$_.ActionId })
        AlreadyCompliantActionId=@($alreadyCompliant | ForEach-Object { [string]$_.ActionId })
        SkippedSample=@($skippedReasons)
        FailedSample=@($failedReasons)
        NotTouched=@($notTouched.ToArray())
        Changes=$changeRecordsPl
        ChangesPl=$changeRecordsPl
        ChangesEn=$changeRecordsEn
        ChangeRecordFields=@('Id','Before','After','Verified','Rollback')
        ClaimBoundary='This receipt describes actions attempted by WinTunePro. It does not claim FPS or benchmark gains.'
        TextSummary=$textByLanguage['pl']
        TextSummaryPl=$textByLanguage['pl']
        TextSummaryEn=$textByLanguage['en']
    }

    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) { Write-Wtp18Json -Path $OutputPath -InputObject $out -Depth 32 | Out-Null }
    if (-not [string]::IsNullOrWhiteSpace($TextOutputPath)) {
        $parent = Split-Path -Parent $TextOutputPath
        if ($parent) { New-Wtp18Directory -Path $parent | Out-Null }
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        $bilingual = $textByLanguage['pl'] + [Environment]::NewLine + [Environment]::NewLine + '--- English ---' + [Environment]::NewLine + [Environment]::NewLine + $textByLanguage['en']
        [System.IO.File]::WriteAllText($TextOutputPath, $bilingual, $utf8NoBom)
    }
    return $out
}

function Invoke-Wtp18AdaptiveAnalysis {
    [CmdletBinding()]
    param([string]$ProjectRoot = '', [string]$OutputPath = '')

    $session = New-Wtp18Session -ProjectRoot $ProjectRoot -Name 'smart-analysis'
    $scanPath = Join-Path $session.Path 'scan.json'
    $scan = Invoke-Wtp18SmartScan -ProjectRoot $ProjectRoot -OutputPath $scanPath

    $auto = Get-Wtp18ObjectNoteProperty -InputObject $scan -Name 'AutoProfile' -Default $null
    $profile = [string](Get-Wtp18ObjectNoteProperty -InputObject $auto -Name 'Profile' -Default 'safe')
    if ([string]::IsNullOrWhiteSpace($profile)) { $profile = 'safe' }

    $candidateSummaries = New-Object System.Collections.Generic.List[object]
    $profilesToPlan = New-Object System.Collections.Generic.List[string]
    [void]$profilesToPlan.Add($profile)
    try {
        foreach ($c in @(Get-Wtp18ObjectArrayProperty -InputObject $auto -Name 'CandidateProfiles' | Sort-Object Score -Descending | Select-Object -First 4)) {
            $candidateProfileName = [string](Get-Wtp18ObjectNoteProperty -InputObject $c -Name 'Profile' -Default '')
            if ($candidateProfileName -and -not (@($profilesToPlan.ToArray()) -contains $candidateProfileName)) { [void]$profilesToPlan.Add($candidateProfileName) }
        }
    } catch { $null = $_ }
    foreach ($fallback in @('safe','performance','gaming')) {
        if (-not (@($profilesToPlan.ToArray()) -contains $fallback)) { [void]$profilesToPlan.Add($fallback) }
    }

    $primaryPlanPath = $null
    $primaryRecPath = $null
    $primaryRec = $null
    foreach ($p in @($profilesToPlan.ToArray() | Select-Object -Unique)) {
        $planPath = Join-Path $session.Path ('plan-' + $p + '.json')
        $plan = New-Wtp18Plan -ProjectRoot $ProjectRoot -Profile $p -ScanPath $scanPath -OutputPath $planPath
        $recPath = Join-Path $session.Path ('recommended-fix-' + $p + '.json')
        $rec = New-Wtp18RecommendedFix -ProjectRoot $ProjectRoot -ScanPath $scanPath -PlanPath $planPath -OutputPath $recPath

        $candidate = $null
        try {
            $candidate = @(Get-Wtp18ObjectArrayProperty -InputObject $auto -Name 'CandidateProfiles' | Where-Object {
                [string](Get-Wtp18ObjectNoteProperty -InputObject $_ -Name 'Profile' -Default '') -eq $p
            } | Select-Object -First 1)
            if ($candidate -is [array]) { $candidate = $candidate | Select-Object -First 1 }
        } catch { $candidate = $null }

        $candidateScore = $null
        $candidateDecision = 'Optional'
        $candidateReasons = @()
        $candidateRiskNotes = @()
        $candidateReasonObjects = @()
        $candidateRiskObjects = @()
        if ($candidate) {
            $candidateScore = Get-Wtp18ObjectNoteProperty -InputObject $candidate -Name 'Score' -Default $null
            $candidateDecision = [string](Get-Wtp18ObjectNoteProperty -InputObject $candidate -Name 'Decision' -Default 'Optional')
            if ([string]::IsNullOrWhiteSpace($candidateDecision)) { $candidateDecision = 'Optional' }
            $candidateReasons = @(Get-Wtp18ObjectArrayProperty -InputObject $candidate -Name 'Reasons')
            $candidateRiskNotes = @(Get-Wtp18ObjectArrayProperty -InputObject $candidate -Name 'RiskNotes')
            $candidateReasonObjects = @(Get-Wtp18ObjectArrayProperty -InputObject $candidate -Name 'ReasonObjects')
            $candidateRiskObjects = @(Get-Wtp18ObjectArrayProperty -InputObject $candidate -Name 'RiskNoteObjects')
        }
        [void]$candidateSummaries.Add([pscustomobject]@{
            Profile=$p
            Score=$candidateScore
            Decision=$candidateDecision
            Plan=$planPath
            RecommendedFix=$recPath
            Planned=$plan.Summary.Planned
            ConsentRequired=$plan.Summary.ConsentRequired
            Recommended=$rec.Summary.Recommended
            Optional=$rec.Summary.NeedsConsent
            Deferred=$rec.Summary.Deferred
            Blocked=$rec.Summary.Blocked
            Reasons=@($candidateReasons)
            ReasonObjects=@($candidateReasonObjects)
            RiskNotes=@($candidateRiskNotes)
            RiskNoteObjects=@($candidateRiskObjects)
        })

        if ($p -eq $profile) {
            $primaryPlanPath = $planPath
            $primaryRecPath = $recPath
            $primaryRec = $rec
        }
    }

    $recommended = @()
    $optional = @()
    $deferred = @()
    $notRecommended = @()
    $blocked = @()
    if ($primaryRec) {
        foreach ($item in @($primaryRec.Items)) {
            switch ([string]$item.Decision) {
                'Recommended'  { $recommended += $item.ActionId }
                'NeedsConsent' { $optional += $item.ActionId }
                'Deferred'     { $deferred += $item.ActionId }
                'NotRecommended' { $notRecommended += $item.ActionId }
                'Blocked'      { $blocked += $item.ActionId }
            }
        }
    }

    $notes = New-Object System.Collections.Generic.List[string]
    $noteObjects = New-Object System.Collections.Generic.List[object]
    try { foreach ($r in @(Get-Wtp18ObjectArrayProperty -InputObject $auto -Name 'ReasonObjects')) { if ($r) { [void]$noteObjects.Add($r); [void]$notes.Add((Get-Wtp18ReasonText -Reason $r -Language 'en')) } } } catch { $null = $_ }
    try { foreach ($w in @(Get-Wtp18ObjectArrayProperty -InputObject $auto -Name 'WarningObjects')) { if ($w) { [void]$noteObjects.Add($w); [void]$notes.Add((Get-Wtp18ReasonText -Reason $w -Language 'en')) } } } catch { $null = $_ }
    try {
        $pendingRebootClass = Get-Wtp18PendingRebootClass -WindowsUpdate $scan.WindowsUpdate
        if ($pendingRebootClass.Blocking) {
            [void]$notes.Add('Blocking pending reboot detected: apply/repair should wait until reboot is completed.')
            [void]$noteObjects.Add([pscustomobject]@{Category='warning';Points=0;Key='note.reboot.blocking';Params=@{}})
        } elseif ($pendingRebootClass.SoftOnly) {
            [void]$notes.Add('Pending file rename operations detected: reboot is advisable, but this soft marker alone does not block profile recommendation.')
            [void]$noteObjects.Add([pscustomobject]@{Category='warning';Points=0;Key='note.reboot.soft';Params=@{}})
        }
    } catch { $null = $_ }

    $latestPostOptimizeVerdict = $null
    try { $latestPostOptimizeVerdict = Get-Wtp18LatestPostOptimizeVerdict -ProjectRoot $ProjectRoot } catch { $latestPostOptimizeVerdict = $null }

    $policyConflictPath = Join-Path $session.Path 'policy-conflicts.json'
    $whyNotMaximumPath = Join-Path $session.Path 'why-not-maximum.json'
    $rollbackHealthPath = Join-Path $session.Path 'rollback-health.json'
    $policyConflict = $null
    $whyNotMaximum = $null
    $rollbackHealth = $null
    try { $policyConflict = New-Wtp18PolicyConflictReport -ProjectRoot $ProjectRoot -ScanPath $scanPath -PlanPath $primaryPlanPath -OutputPath $policyConflictPath -Source 'SmartAnalysis' } catch { $policyConflict = $null }
    try { $whyNotMaximum = New-Wtp18WhyNotMaximumReport -ProjectRoot $ProjectRoot -ScanPath $scanPath -OutputPath $whyNotMaximumPath -SuggestedProfile $profile -Source 'SmartAnalysis' } catch { $whyNotMaximum = $null }
    try { $rollbackHealth = New-Wtp18RollbackHealthCheck -ProjectRoot $ProjectRoot -PlanPath $primaryPlanPath -SessionPath $session.Path -OutputPath $rollbackHealthPath -Source 'SmartAnalysis' } catch { $rollbackHealth = $null }

    $out = [pscustomobject]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        GeneratedAt=(Get-Date).ToString('o')
        Mode='SmartAnalysisEngine'
        SessionId=$session.SessionId
        Path=$session.Path
        Scan=$scanPath
        Plan=$primaryPlanPath
        RecommendedFix=$primaryRecPath
        SuggestedProfile=$profile
        Confidence=(Get-Wtp18ObjectNoteProperty -InputObject $auto -Name 'Confidence' -Default 'low')
        Score=(Get-Wtp18ObjectNoteProperty -InputObject $auto -Name 'Score' -Default $null)
        DeviceTraits=@(Get-Wtp18ObjectArrayProperty -InputObject $auto -Name 'DeviceTraits')
        Notes=@($notes.ToArray())
        NoteObjects=@($noteObjects.ToArray())
        CandidateProfiles=@($candidateSummaries.ToArray() | Sort-Object Score -Descending)
        Summary=[ordered]@{
            Recommended=@($recommended).Count
            Optional=@($optional).Count
            Deferred=@($deferred).Count
            NotRecommended=@($notRecommended).Count
            Blocked=@($blocked).Count
        }
        PostOptimizeVerdict=$latestPostOptimizeVerdict
        PolicyConflictReport=$policyConflictPath
        PolicyConflicts=$policyConflict
        WhyNotMaximumReport=$whyNotMaximumPath
        WhyNotMaximum=$whyNotMaximum
        RollbackHealth=$rollbackHealthPath
        RollbackHealthCheck=$rollbackHealth
        RecommendedActionId=@($recommended)
        OptionalActionId=@($optional)
        DeferredActionId=@($deferred)
        NotRecommendedActionId=@($notRecommended)
        BlockedActionId=@($blocked)
        Guidance=[ordered]@{
            ApplyPath='Review plan.json/recommended-fix first. Use Selective Apply or Guarded Apply only after review.'
            ManualAnalysis='Legacy/manual Analyze remains available through old modules, but Smart Analysis is now the primary entry point.'
            Safety='Aggressive/partial rollback profiles are never auto-applied by Smart Analysis.'
        }
    }

    $target = $OutputPath
    if ([string]::IsNullOrWhiteSpace($target)) { $target = Join-Path $session.Path 'smart-analysis.json' }
    Write-Wtp18Json -Path $target -InputObject $out -Depth 32 | Out-Null
    return $out
}
