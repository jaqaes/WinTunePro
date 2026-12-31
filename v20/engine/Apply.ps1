# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: apply status file, cancellation, the guarded apply run.
function Undo-Wtp18CurrentOperation {
    param([AllowEmptyCollection()][object[]]$Entries, [Parameter(Mandatory=$true)][string]$JournalPath)
    # Reverse insertion order, including actions that threw after their first write.
    # Entries come from this live invocation, never from an unrelated session.
    $results = New-Object System.Collections.Generic.List[object]
    for ($i = $Entries.Count - 1; $i -ge 0; $i--) {
        $entry = $Entries[$i]
        if ([string]$entry.ApplyStatus -eq 'Blocked' -or [string]$entry.RollbackStatus -eq 'RolledBack') { continue }
        try {
            Invoke-Wtp18RollbackEntry -Entry $entry
            $verification = Test-Wtp18RollbackEntryVerified -Entry $entry
            if (-not $verification.Verified) { throw ('Rollback read-back failed: ' + ($verification.Errors -join '; ')) }
            Set-Wtp18ObjectNoteProperty -InputObject $entry -Name RollbackStatus -Value 'RolledBack'
            Set-Wtp18ObjectNoteProperty -InputObject $entry -Name RollbackError -Value $null
        } catch {
            Set-Wtp18ObjectNoteProperty -InputObject $entry -Name RollbackStatus -Value 'RollbackFailed'
            Set-Wtp18ObjectNoteProperty -InputObject $entry -Name RollbackError -Value $_.Exception.Message
        }
        Set-Wtp18ObjectNoteProperty -InputObject $entry -Name RollbackAt -Value (Get-Date).ToString('o')
        $status = [string]$entry.RollbackStatus
        $errorText = [string]$entry.RollbackError
        try { Set-Wtp18JournalEntry -JournalPath $JournalPath -Entry $entry | Out-Null }
        catch { $status = 'RollbackJournalFailed'; $errorText += '; Journal update failed: ' + $_.Exception.Message }
        [void]$results.Add([pscustomobject]@{ ActionId=$entry.ActionId; Status=$status; Error=$errorText })
    }
    return @($results.ToArray())
}

# --- v19.0 progress state -------------------------------------------------

function Write-Wtp18ApplyStatusFile {
    param([Parameter(Mandatory=$true)][string]$Path, [Parameter(Mandatory=$true)]$Status)
    $directory = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $directory)) { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
    $temp = $Path + '.tmp'
    $Status.UpdatedAt = (Get-Date).ToString('o')
    $json = $Status | ConvertTo-Json -Depth 20
    [System.IO.File]::WriteAllText($temp, $json, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $temp -Destination $Path -Force
}

function New-Wtp18ApplyStatus {
    param([Parameter(Mandatory=$true)][string]$Path, [Parameter(Mandatory=$true)][string]$SessionId, [int]$Total = 0)
    $status = [ordered]@{
        SchemaVersion = 'Wtp18Status-v1'
        SessionId = $SessionId
        Operation = 'Apply'
        State = 'running'
        Busy = $true
        CancelRequested = $false
        StartedAt = (Get-Date).ToString('o')
        UpdatedAt = (Get-Date).ToString('o')
        Completed = 0
        Total = $Total
        CurrentAction = ''
        LastError = ''
    }
    Write-Wtp18ApplyStatusFile -Path $Path -Status $status
    return $status
}

function Set-Wtp18ApplyStatus {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [string]$State = '',
        [string]$CurrentAction = '',
        [int]$Completed = -1,
        [int]$Total = -1,
        [string]$LastError = '',
        [Nullable[bool]]$Busy = $null
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    $status = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not [string]::IsNullOrWhiteSpace($State)) { $status.State = $State }
    if ($PSBoundParameters.ContainsKey('CurrentAction')) { $status.CurrentAction = $CurrentAction }
    if ($Completed -ge 0) { $status.Completed = $Completed }
    if ($Total -ge 0) { $status.Total = $Total }
    if ($PSBoundParameters.ContainsKey('LastError')) { $status.LastError = $LastError }
    if ($null -ne $Busy) { $status.Busy = [bool]$Busy }
    Write-Wtp18ApplyStatusFile -Path $Path -Status $status
    return $status
}

function Add-Wtp18ApplyStatusEvent {
    param([Parameter(Mandatory=$true)][string]$EventsPath, [string]$ActionId, [string]$Stage, [string]$Result, [string]$Message = '')
    $event = [ordered]@{ Timestamp=(Get-Date).ToString('o'); ActionId=$ActionId; Stage=$Stage; Result=$Result; Message=$Message }
    $line = $event | ConvertTo-Json -Depth 30 -Compress
    [System.IO.File]::AppendAllText($EventsPath, $line + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
}

function Test-Wtp18ApplyCancel {
    param([Parameter(Mandatory=$true)][string]$Path)
    if (Test-Path -LiteralPath ($Path+'.cancel') -PathType Leaf) { return $true }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    try {
        $status = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
        return [bool]$status.CancelRequested -or ([string]$status.State -eq 'cancel-requested')
    } catch { return $false }
}

function Invoke-Wtp18Apply {
    param(
        [string]$ProjectRoot = '',
        [ValidateSet('safe','balanced','maximum','gaming','workstation','low-end','laptop','laptop-gaming-safe','gaming-laptop','office-laptop','low-ram','battery-saver','snappy','auto-safe','auto-full','performance','privacy','ultra-performance')]
        [Alias('Profile')][string]$ProfileName = 'safe',
        [switch]$Execute,
        [switch]$AllowConsentRequired,
        [string[]]$IncludeActionId = @(),
        [string[]]$ForceIncludeActionId = @(),
        [string[]]$ApprovedActionId = @(),
        [string[]]$ExcludeActionId = @(),
        [string[]]$ExpectedActionPlanKey = @(),
        [string]$ExpectedActiveScheme = ''
    )
    if (-not $Execute) { throw 'Invoke-Wtp18Apply requires -Execute. Use Invoke-Wtp18Preview for read-only planning.' }
    Assert-Wtp18Administrator -Operation 'WinTunePro v18 Apply'
    $operationMutex = Enter-Wtp18ExclusiveMutation -Operation 'Apply'
    try {

    $includeSet = @($IncludeActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
    $forceIncludeSet = @($ForceIncludeActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
    $approvedSet = @($ApprovedActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
    $excludeSet = @($ExcludeActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })

    $sessionName = 'apply-' + $ProfileName
    if ($includeSet.Count -gt 0 -or $forceIncludeSet.Count -gt 0 -or $excludeSet.Count -gt 0) { $sessionName = 'selective-apply-' + $ProfileName }
    $session = New-Wtp18Session -ProjectRoot $ProjectRoot -Name $sessionName
    $statusPath = Join-Path $session.Path 'status.json'
    $eventsPath = Join-Path $session.Path 'events.jsonl'
    New-Wtp18ApplyStatus -Path $statusPath -SessionId $session.SessionId -Total 0 | Out-Null
    $scanPath = Join-Path $session.Path 'scan-before.json'
    $planPath = Join-Path $session.Path 'plan.json'
    $recommendationPath = Join-Path $session.Path 'recommended-fix.json'
    $journalPath = Join-Path $session.Path 'journal.json'
    $manifestPath = Join-Path $session.Path 'manifest.json'
    $afterScanPath = Join-Path $session.Path 'scan-after.json'
    $diffPath = Join-Path $session.Path 'diff.json'
    $reportPath = Join-Path $session.Path 'report.html'
    $selectionPath = Join-Path $session.Path 'selection.json'
    $rollbackHealthPath = Join-Path $session.Path 'rollback-health.json'
    $policyConflictPath = Join-Path $session.Path 'policy-conflicts.json'
    $changeReceiptPath = Join-Path $session.Path 'change-receipt.json'
    $changeReceiptTextPath = Join-Path $session.Path 'change-receipt.txt'
    $verdictPath = Join-Path $session.Path 'post-optimize-verdict.json'
    $verdictTextPath = Join-Path $session.Path 'post-optimize-verdict.txt'

    Invoke-Wtp18SmartScan -ProjectRoot $ProjectRoot -OutputPath $scanPath | Out-Null
    New-Wtp18Plan -ProjectRoot $ProjectRoot -Profile $ProfileName -ScanPath $scanPath -OutputPath $planPath -ForceIncludeActionId $forceIncludeSet -ForceExcludeActionId $excludeSet | Out-Null
    New-Wtp18RecommendedFix -ProjectRoot $ProjectRoot -ScanPath $scanPath -PlanPath $planPath -OutputPath $recommendationPath | Out-Null
    $plan = Read-Wtp18Json -Path $planPath
    $rec = Read-Wtp18Json -Path $recommendationPath
    if ($ExpectedActionPlanKey.Count) {
        $reviewedPower=[string](Read-Wtp18Json -Path $scanPath).Power.ActiveScheme
        $currentKeys=@(foreach ($item in @($plan.Items | Where-Object { $_.ActionId -in $includeSet })) {
            $recommendation=$rec.Items | Where-Object ActionId -eq $item.ActionId | Select-Object -First 1
            $decision=if ($recommendation) { [string]$recommendation.Decision } else { '' }
            @($item.ActionId,$item.Status,$decision,$item.Risk,$item.Rollback,[bool]$item.RequiresConsent) -join '|'
        })
        if ($reviewedPower -cne $ExpectedActiveScheme -or $currentKeys.Count -ne $ExpectedActionPlanKey.Count -or
            @($currentKeys | Where-Object { $_ -cnotin $ExpectedActionPlanKey }).Count) {
            Set-Wtp18ApplyStatus -Path $statusPath -State 'failed' -Busy $false -LastError 'profile_plan_changed' | Out-Null
            throw 'profile_plan_changed'
        }
    }
    Set-Wtp18ApplyStatus -Path $statusPath -Total (@($plan.Items).Count) | Out-Null
    # Build one case-insensitive catalog index for the whole Apply operation.
    # Re-importing and linearly scanning every action for every plan item was O(N^2).
    $actionIndex = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($loadedAction in @(Import-Wtp18Actions -ProjectRoot $ProjectRoot)) {
        $actionIndex.Add([string]$loadedAction.id, $loadedAction)
    }
    Assert-Wtp18NoConflictingSelectedActions -ProjectRoot $ProjectRoot -Plan $plan -Recommendation $rec -IncludeActionId $includeSet -ApprovedActionId $approvedSet -ExcludeActionId $excludeSet -AllowConsentRequired:$AllowConsentRequired
    Assert-Wtp18InteractiveHkcuContext -ProjectRoot $ProjectRoot -Plan $plan -Recommendation $rec -IncludeActionId $includeSet -ApprovedActionId $approvedSet -ExcludeActionId $excludeSet -AllowConsentRequired:$AllowConsentRequired
    New-Wtp18JournalFile -Path $journalPath -SessionId $session.SessionId -Profile $ProfileName | Out-Null
    New-Wtp18RollbackHealthCheck -ProjectRoot $ProjectRoot -PlanPath $planPath -JournalPath $journalPath -SessionPath $session.Path -OutputPath $rollbackHealthPath -Source 'GuardedApply' | Out-Null
    New-Wtp18PolicyConflictReport -ProjectRoot $ProjectRoot -ScanPath $scanPath -PlanPath $planPath -OutputPath $policyConflictPath -Source 'GuardedApply' | Out-Null
    New-Wtp18Manifest -SessionId $session.SessionId -Profile $ProfileName -ScanPath $scanPath -PlanPath $planPath -JournalPath $journalPath -OutputPath $manifestPath -PreviewOnly $false | Out-Null

    Write-Wtp18Json -Path $selectionPath -InputObject ([ordered]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        GeneratedAt=(Get-Date).ToString('o')
        Mode='SelectiveApply'
        IncludeActionId=@($includeSet)
        ForceIncludeActionId=@($forceIncludeSet)
        ApprovedActionId=@($approvedSet)
        ExcludeActionId=@($excludeSet)
        Note='IncludeActionId filters the plan. ForceIncludeActionId adds explicit user choices. ApprovedActionId records per-action consent. ExcludeActionId always blocks matching actions.'
    }) -Depth 12 | Out-Null

    $operationEntries = New-Object System.Collections.Generic.List[object]
    $operationFailure = $null
    $automaticRollback = @()
    $itemIndex = 0
    try {
    foreach ($item in @($plan.Items)) {
        $itemIndex++
        if (Test-Wtp18ApplyCancel -Path $statusPath) { throw 'Apply cancelled by user request.' }
        Set-Wtp18ApplyStatus -Path $statusPath -CurrentAction ([string]$item.ActionId) -Completed ($itemIndex - 1) | Out-Null
        Add-Wtp18ApplyStatusEvent -EventsPath $eventsPath -ActionId ([string]$item.ActionId) -Stage 'apply' -Result 'started'
        $actionIdLower = ([string]$item.ActionId).ToLowerInvariant()
        if (-not $actionIndex.ContainsKey([string]$item.ActionId)) {
            throw ('v18 action not found in Apply catalog index: ' + [string]$item.ActionId)
        }
        $action = $actionIndex[[string]$item.ActionId]
        # Profile-ineligible catalog items are not attempted actions. Evaluate the
        # plan decision before selective include/exclude filters so unrelated
        # consent actions do not pollute the journal and final result as skipped.
        if ([string]$item.Status -ne 'Planned') { continue }
        if ($includeSet.Count -gt 0 -and ($includeSet -notcontains $actionIdLower)) {
            try {
                $entry = New-Wtp18JournalEntryObject -SessionId $session.SessionId -Action $action -ApplyStatus 'Skipped' -BeforeState @() -DesiredState @()
                $entry.Error = 'Skipped by selective apply include filter.'
                $entry.CompletedAt = (Get-Date).ToString('o')
                Add-Wtp18JournalEntry -JournalPath $journalPath -Entry $entry | Out-Null
            } catch { $null = $_ }
            continue
        }
        if ($excludeSet -contains $actionIdLower) {
            try {
                $entry = New-Wtp18JournalEntryObject -SessionId $session.SessionId -Action $action -ApplyStatus 'Skipped' -BeforeState @() -DesiredState @()
                $entry.Error = 'Skipped by selective apply exclude filter.'
                $entry.CompletedAt = (Get-Date).ToString('o')
                Add-Wtp18JournalEntry -JournalPath $journalPath -Entry $entry | Out-Null
            } catch { $null = $_ }
            continue
        }

        $recItem = @($rec.Items | Where-Object { ([string]$_.ActionId) -eq ([string]$item.ActionId) } | Select-Object -First 1)
        $recDecision = ''
        $recReason = ''
        if ($recItem.Count -gt 0) { $recDecision = [string]$recItem[0].Decision; $recReason = [string]$recItem[0].Reason }
        if ($recItem.Count -gt 0 -and (@('Recommended','NeedsConsent') -notcontains $recDecision)) {
            $entry = New-Wtp18JournalEntryObject -SessionId $session.SessionId -Action $action -ApplyStatus 'Skipped' -BeforeState @() -DesiredState @()
            $entry.Error = 'Skipped by Recommended Fix gate: ' + $recDecision + ' - ' + $recReason
            $entry.CompletedAt = (Get-Date).ToString('o')
            Add-Wtp18JournalEntry -JournalPath $journalPath -Entry $entry | Out-Null
            if ($includeSet -contains $actionIdLower) { throw $entry.Error }
            continue
        }

        $type = ([string]$action.type).ToLowerInvariant()
        $supported = @('registry','service','scheduledtask','dns','power') -contains $type
        $desired = Get-Wtp18DesiredState -Action $action

        if (-not $supported) {
            $entry = New-Wtp18JournalEntryObject -SessionId $session.SessionId -Action $action -ApplyStatus 'Blocked' -BeforeState @() -DesiredState $desired
            $entry.Error = 'action type not supported by the guarded v18 executor: ' + $type
            $entry.CompletedAt = (Get-Date).ToString('o')
            Add-Wtp18JournalEntry -JournalPath $journalPath -Entry $entry | Out-Null
            if ($includeSet -contains $actionIdLower) { throw $entry.Error }
            continue
        }

        $consentRequired = ([bool]$item.RequiresConsent -or $recDecision -eq 'NeedsConsent')
        if ($consentRequired -and -not $AllowConsentRequired -and ($approvedSet -notcontains $actionIdLower)) {
            $entry = New-Wtp18JournalEntryObject -SessionId $session.SessionId -Action $action -ApplyStatus 'Skipped' -BeforeState @() -DesiredState $desired
            $entry.Error = 'action requires consent and was not explicitly approved'
            $entry.CompletedAt = (Get-Date).ToString('o')
            Add-Wtp18JournalEntry -JournalPath $journalPath -Entry $entry | Out-Null
            if ($includeSet -contains $actionIdLower) { throw $entry.Error }
            continue
        }

        try {
            $before = Get-Wtp18ActionState -Action $action
            Assert-Wtp18StateCapture -State $before -ActionId ([string]$action.id)
        } catch {
            $entry = New-Wtp18JournalEntryObject -SessionId $session.SessionId -Action $action -ApplyStatus 'Failed' -BeforeState @() -DesiredState $desired
            $entry.Error = $_.Exception.Message
            # AUDIT: A01 - nothing was written yet: the diagnosis stays in the journal, but it is no change to undo.
            $entry.RollbackStatus = 'NotRequired'
            $entry.CompletedAt = (Get-Date).ToString('o')
            Add-Wtp18JournalEntry -JournalPath $journalPath -Entry $entry | Out-Null
            throw ('State capture failed: ' + $entry.Error)
        }

        $preCheckError = ''
        if ($action.PSObject.Properties['verify']) {
            try {
                $preVerification = Test-Wtp18ActionVerified -Action $action
                if ([bool]$preVerification.Verified) {
                    $entry = New-Wtp18JournalEntryObject -SessionId $session.SessionId -Action $action -ApplyStatus 'Skipped' -BeforeState $before -DesiredState $desired
                    $entry.VerifyStatus = 'Verified'
                    $entry.AfterState = $preVerification.AfterState
                    $entry.Error = 'No change required; desired state was already present.'
                    $entry.CompletedAt = (Get-Date).ToString('o')
                    Add-Wtp18JournalEntry -JournalPath $journalPath -Entry $entry | Out-Null
                    continue
                }
            } catch {
                # A failed pre-check must not be treated as success. The normal
                # transaction path below will capture the real apply/read-back result,
                # and the pre-check error is journaled on that entry.
                $preCheckError = $_.Exception.Message
            }
        }

        $entry = New-Wtp18JournalEntryObject -SessionId $session.SessionId -Action $action -ApplyStatus 'BackedUp' -BeforeState $before -DesiredState $desired
        if (-not [string]::IsNullOrWhiteSpace([string]$preCheckError)) {
            Set-Wtp18ObjectNoteProperty -InputObject $entry -Name PreCheckError -Value ([string]$preCheckError)
        }
        Add-Wtp18JournalEntry -JournalPath $journalPath -Entry $entry | Out-Null
        Add-Wtp18ApplyStatusEvent -EventsPath $eventsPath -ActionId ([string]$item.ActionId) -Stage 'backup' -Result 'saved'
        [void]$operationEntries.Add($entry)

        try {
            Invoke-Wtp18ApplyAction -Action $action -BeforeState $before -JournalEntry $entry -JournalPath $journalPath
            $entry.ApplyStatus = 'Applied'
            $verification = Test-Wtp18ActionVerified -Action $action
            $entry.AfterState = $verification.AfterState
            if ($action.type -eq "dns") { Assert-WtpDnsSnapshots $entry.BeforeState $entry.AfterState }
            if ($verification.Verified) {
                $entry.ApplyStatus = 'Verified'
                $entry.VerifyStatus = 'Verified'
                Add-Wtp18ApplyStatusEvent -EventsPath $eventsPath -ActionId ([string]$item.ActionId) -Stage 'apply' -Result 'verified'
            } else {
                $entry.VerifyStatus = 'VerifyFailed'
                $entry.Error = ($verification.Errors -join '; ')
                throw ('Apply verification failed: ' + $entry.Error)
            }
            $entry.CompletedAt = (Get-Date).ToString('o')
            Set-Wtp18JournalEntry -JournalPath $journalPath -Entry $entry | Out-Null
        } catch {
            $applyFailure = $_
            $targetCount = @($action.targets).Count
            $hasBeforeState = $false
            try { $hasBeforeState = (@($entry.BeforeState).Count -gt 0) } catch { $hasBeforeState = $false }
            $dnsRollbackAttempted = $false
            $dnsRollbackVerified = $false
            try {
                if ($applyFailure.Exception.Data -and $applyFailure.Exception.Data.Contains('Wtp18DnsRollbackAttempted')) {
                    $dnsRollbackAttempted = [bool]$applyFailure.Exception.Data['Wtp18DnsRollbackAttempted']
                }
                if ($applyFailure.Exception.Data -and $applyFailure.Exception.Data.Contains('Wtp18DnsRollbackVerified')) {
                    $dnsRollbackVerified = [bool]$applyFailure.Exception.Data['Wtp18DnsRollbackVerified']
                }
            } catch { $null = $_ }
            if ($applyFailure.Exception.Data.Contains('Wtp18NoMutation') -and [bool]$applyFailure.Exception.Data['Wtp18NoMutation']) {
                $entry.ApplyStatus = 'Blocked'
                $entry.RollbackStatus = 'NotRequired'
            } elseif ($dnsRollbackVerified) {
                $entry.ApplyStatus = 'Failed'
                $entry.RollbackStatus = 'RolledBack'
                $entry.RollbackAt = (Get-Date).ToString('o')
                $entry.RollbackError = $null
            } elseif ($dnsRollbackAttempted) {
                $entry.ApplyStatus = 'PartiallyApplied'
                $entry.RollbackStatus = 'RollbackFailed'
                $entry.RollbackAt = (Get-Date).ToString('o')
                $entry.RollbackError = $applyFailure.Exception.Message
            } elseif ($hasBeforeState -and $targetCount -gt 1) {
                $entry.ApplyStatus = 'PartiallyApplied'
            } else {
                $entry.ApplyStatus = 'Failed'
            }
            if ([string]$entry.VerifyStatus -ne 'VerifyFailed') { $entry.VerifyStatus = 'NotRun' }
            $entry.Error = $applyFailure.Exception.Message
            $entry.CompletedAt = (Get-Date).ToString('o')
            $afterStateError = ''
            try { $entry.AfterState = Get-Wtp18ActionState -Action $action } catch { $afterStateError = $_.Exception.Message }
            if (-not [string]::IsNullOrWhiteSpace($afterStateError)) {
                Set-Wtp18ObjectNoteProperty -InputObject $entry -Name AfterStateError -Value $afterStateError
                $entry.Error = ([string]$entry.Error + ' | after-state read failed: ' + $afterStateError)
            }
            Set-Wtp18JournalEntry -JournalPath $journalPath -Entry $entry | Out-Null
            Add-Wtp18ApplyStatusEvent -EventsPath $eventsPath -ActionId ([string]$item.ActionId) -Stage 'apply' -Result 'failed' -Message $applyFailure.Exception.Message
            throw $applyFailure
        }
    }
    } catch {
        $operationFailure = $_.Exception.Message
        $automaticRollback = @(Undo-Wtp18CurrentOperation -Entries $operationEntries.ToArray() -JournalPath $journalPath)
    }

    # Action mutations and per-action read-back verification are already complete.
    # Reporting must never throw past this boundary and make an applied session look
    # as if nothing happened. Collect post-processing failures, finish the journal
    # summary, and return an explicit Incomplete result instead.
    $postProcessingErrors = New-Object System.Collections.Generic.List[string]

    try {
        Invoke-Wtp18SmartScan -ProjectRoot $ProjectRoot -OutputPath $afterScanPath | Out-Null
        if (-not (Test-Path -LiteralPath $afterScanPath -PathType Leaf)) {
            throw ('after-scan file was not created: ' + $afterScanPath)
        }
    } catch {
        [void]$postProcessingErrors.Add(('AfterScan: ' + $_.Exception.Message))
    }

    if (Test-Path -LiteralPath $afterScanPath -PathType Leaf) {
        try {
            New-Wtp18SessionDiff -BeforeScanPath $scanPath -AfterScanPath $afterScanPath -OutputPath $diffPath | Out-Null
        } catch {
            [void]$postProcessingErrors.Add(('SessionDiff: ' + $_.Exception.Message))
        }

        try {
            New-Wtp18PostOptimizeVerdict -ProjectRoot $ProjectRoot -BeforeScanPath $scanPath -AfterScanPath $afterScanPath -DiffPath $diffPath -JournalPath $journalPath -PlanPath $planPath -OutputPath $verdictPath -TextOutputPath $verdictTextPath -SessionId $session.SessionId -SessionPath $session.Path -Source 'GuardedApply' | Out-Null
        } catch {
            [void]$postProcessingErrors.Add(('PostOptimizeVerdict: ' + $_.Exception.Message))
        }
    }

    try {
        New-Wtp18ChangeReceipt -ProjectRoot $ProjectRoot -JournalPath $journalPath -PlanPath $planPath -RecommendationPath $recommendationPath -OutputPath $changeReceiptPath -TextOutputPath $changeReceiptTextPath -SessionId $session.SessionId -SessionPath $session.Path -Source 'GuardedApply' | Out-Null
    } catch {
        [void]$postProcessingErrors.Add(('ChangeReceipt: ' + $_.Exception.Message))
    }

    try {
        New-Wtp18Manifest -SessionId $session.SessionId -Profile $ProfileName -ScanPath $scanPath -PlanPath $planPath -JournalPath $journalPath -AfterScanPath $afterScanPath -DiffPath $diffPath -OutputPath $manifestPath -PreviewOnly $false | Out-Null
    } catch {
        [void]$postProcessingErrors.Add(('Manifest: ' + $_.Exception.Message))
    }

    try {
        New-Wtp18HtmlReport -ScanPath $scanPath -PlanPath $planPath -OutputPath $reportPath -JournalPath $journalPath -RecommendationPath $recommendationPath -AfterScanPath $afterScanPath -DiffPath $diffPath -PostOptimizeVerdictPath $verdictPath | Out-Null
    } catch {
        [void]$postProcessingErrors.Add(('HtmlReport: ' + $_.Exception.Message))
    }

    $finalJournal = Read-Wtp18Json -Path $journalPath
    $finalEntries = @($finalJournal.Entries)
    $failedEntries = @($finalEntries | Where-Object {
        ([string]$_.ApplyStatus -in @('Failed','PartiallyApplied')) -or ([string]$_.VerifyStatus -eq 'VerifyFailed')
    })
    $changedEntries = @($finalEntries | Where-Object { ([string]$_.ApplyStatus -eq 'Verified') -and ([string]$_.RollbackStatus -ne 'RolledBack') })
    $alreadyCompliantEntries = @($finalEntries | Where-Object {
        ([string]$_.ApplyStatus -eq 'Skipped') -and
        ([string]$_.VerifyStatus -eq 'Verified') -and
        ([string]$_.Error -like 'No change required;*')
    })
    $userExcludedEntries = @($finalEntries | Where-Object {
        ([string]$_.ApplyStatus -eq 'Skipped') -and
        (
            ([string]$_.Error -like 'Skipped by selective apply exclude filter*') -or
            ([string]$_.Error -like 'Skipped by selective apply include filter*')
        )
    })
    $consentSkippedEntries = @($finalEntries | Where-Object {
        ([string]$_.ApplyStatus -eq 'Skipped') -and
        ([string]$_.Error -like '*requires consent*')
    })
    $alreadyCompliantIds = @($alreadyCompliantEntries | ForEach-Object { [string]$_.EntryId })
    $userExcludedIds = @($userExcludedEntries | ForEach-Object { [string]$_.EntryId })
    $consentSkippedIds = @($consentSkippedEntries | ForEach-Object { [string]$_.EntryId })
    $otherSkippedEntries = @($finalEntries | Where-Object {
        $entryId = [string]$_.EntryId
        ([string]$_.ApplyStatus -eq 'Skipped') -and
        ($alreadyCompliantIds -notcontains $entryId) -and
        ($userExcludedIds -notcontains $entryId) -and
        ($consentSkippedIds -notcontains $entryId)
    })
    $summary = [pscustomobject]@{
        Total = $finalEntries.Count
        Changed = $changedEntries.Count
        Verified = $changedEntries.Count
        AlreadyCompliant = $alreadyCompliantEntries.Count
        VerifiedOrCompliant = ($changedEntries.Count + $alreadyCompliantEntries.Count)
        Failed = $failedEntries.Count
        Blocked = @($finalEntries | Where-Object { ([string]$_.ApplyStatus -eq 'Blocked') }).Count
        UserExcluded = $userExcludedEntries.Count
        ConsentSkipped = $consentSkippedEntries.Count
        OtherSkipped = $otherSkippedEntries.Count
        Skipped = @($finalEntries | Where-Object { ([string]$_.ApplyStatus -eq 'Skipped') }).Count
        PostProcessingErrors = $postProcessingErrors.Count
    }
    $appliedAny = ([int]$summary.Changed -gt 0)
    $verifiedAny = ([int]$summary.VerifiedOrCompliant -gt 0)
    $hasBlockingOutcome = (
        ([int]$summary.Failed -gt 0) -or
        ([int]$summary.Blocked -gt 0) -or
        ([int]$summary.ConsentSkipped -gt 0) -or
        ([int]$summary.OtherSkipped -gt 0)
    )
    $postProcessingFailed = ($postProcessingErrors.Count -gt 0)
    $outcome = if ($null -ne $operationFailure) {
        if (@($automaticRollback | Where-Object { $_.Status -ne 'RolledBack' }).Count -gt 0) { 'RollbackIncomplete' }
        elseif ($operationEntries.Count -gt 0) { 'RolledBack' }
        else { 'FailedBeforeChanges' }
    } elseif ($failedEntries.Count -gt 0) {
        'Failed'
    } elseif ($hasBlockingOutcome -or $postProcessingFailed) {
        'Incomplete'
    } elseif ($appliedAny) {
        'Applied'
    } elseif ($verifiedAny) {
        'Compliant'
    } else {
        'NoEligibleActions'
    }
    # AUDIT: UX-01 - a session with nothing to apply finishes without a write.
    $succeeded = (@('Applied','Compliant') -contains $outcome)
    $finalState = if ($null -ne $operationFailure -and ([string]$operationFailure -match '(?i)cancel')) { 'cancelled' }
                  elseif ($succeeded -or $outcome -eq 'NoEligibleActions') { 'completed' }
                  else { 'failed' }
    Set-Wtp18ApplyStatus -Path $statusPath -State $finalState -Busy $false -Completed (@($finalEntries).Count) -LastError ([string]$operationFailure) | Out-Null
    Add-Wtp18ApplyStatusEvent -EventsPath $eventsPath -ActionId '*' -Stage 'session' -Result $finalState -Message ([string]$operationFailure)

    return [pscustomobject]@{
        Succeeded=$succeeded
        AppliedAny=$appliedAny
        VerifiedAny=$verifiedAny
        Outcome=$outcome
        OperationError=$operationFailure
        AutomaticRollback=@($automaticRollback)
        Summary=$summary
        PostProcessingErrors=@($postProcessingErrors.ToArray())
        SessionId=$session.SessionId
        Path=$session.Path
        Scan=$scanPath
        Plan=$planPath
        RecommendedFix=$recommendationPath
        Selection=$selectionPath
        RollbackHealth=$rollbackHealthPath
        PolicyConflictReport=$policyConflictPath
        PolicyConflicts=$policyConflictPath
        ChangeReceipt=$changeReceiptPath
        ChangeReceiptText=$changeReceiptTextPath
        Journal=$journalPath
        Manifest=$manifestPath
        AfterScan=$afterScanPath
        Diff=$diffPath
        PostOptimizeVerdict=$verdictPath
        PostOptimizeVerdictText=$verdictTextPath
        Report=$reportPath
    }
    } finally {
        Exit-Wtp18ExclusiveMutation -Mutex $operationMutex
    }
}
