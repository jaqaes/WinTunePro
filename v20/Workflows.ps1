$script:windowState.flows=@{}
$script:windowState.flowLabels=@{}
$script:windowState.flowWorker=$null
$script:windowState.flowAsync=$null
$script:windowState.currentFlow=$null
$script:windowState.currentFlowOp=''
$script:windowState.profilePlan=$null
$script:windowState.tunePlan=$null
$script:windowState.tuneChoiceVersion=0
$script:windowState.profileChoiceVersion=0
$script:windowState.reviewChoiceVersion=0
$script:windowState.gameSession=$null
$script:windowState.presentMonExe=''
$script:windowState.frameBaseline=$null
$script:windowState.lastSample=$null
$script:windowState.nextMonitor=[datetime]::UtcNow
$script:windowState.monitorWorker=$null
$script:windowState.monitorAsync=$null
$script:windowState.flowGates=@()
$script:windowState.flowGateNotes=@()
$script:windowState.flowGateSeen=@{}
$script:windowState.flowInsertAt=@{}
$script:windowState.repairProgress=$null
$script:windowState.repairWaiting=$null

function New-FlowPanel([string]$Id,[string]$Page,[string]$Heading) {
    $box=New-Object Windows.Controls.StackPanel
    $head=New-Text Hero 19 SemiBold
    $head.Margin=(Thick 0 0 0 10)
    [void]$box.Children.Add($head)
    $script:windowState.flowLabels[$Heading]=$head
    $result=New-RcOutput
    $result.Margin=(Thick 0 10 0 0)
    $surface=New-Surface $box
    $surface.Margin=(Thick 0 10 0 0)
    $at=1
    if ($script:windowState.flowInsertAt.ContainsKey($Page)) { $at=[int]$script:windowState.flowInsertAt[$Page] }
    if ($at -gt $script:windowState.pages[$Page].Children.Count) { $at=$script:windowState.pages[$Page].Children.Count }
    $script:windowState.pages[$Page].Children.Insert($at, $surface)
    $script:windowState.flowInsertAt[$Page]=$at+1
    $script:windowState.flows[$Id]=@{Panel=$box;Result=$result;Error='';Last=$null;Operation=''}
}
function Add-FlowButton([string]$Id,[string]$Key,[scriptblock]$Handler,[switch]$LabOnly) {
    $button=New-Button
    $button.HorizontalAlignment='Left'
    $button.Margin=(Thick 0 4 0 4)
    Add-Role Raised $button | Out-Null
    $button.Add_Click($Handler)
    [void]$script:windowState.flows[$Id].Panel.Children.Add($button)
    $script:windowState.flowLabels[$Key]=$button
    if ($LabOnly) {
        $script:windowState.flowGates+=$button
        if (-not $script:windowState.flowGateSeen.ContainsKey($Id)) {
            $script:windowState.flowGateSeen[$Id]=$true
            $note=New-Text Muted 13 $null
            $note.TextWrapping='Wrap'
            $note.Margin=(Thick 0 0 0 8)
            $script:windowState.flowGateNotes+=$note
            $script:windowState.flows[$Id].Panel.Children.Insert(1,$note)
        }
        $button.IsEnabled=$false
    }
}
function Add-FlowCheck([string]$Id,[string]$Key) {
    $check=New-Object Windows.Controls.CheckBox
    $check.Margin=(Thick 0 4 0 4)
    Add-Role Text $check | Out-Null
    [void]$script:windowState.flows[$Id].Panel.Children.Add($check)
    $script:windowState.flowLabels[$Key]=$check
    return $check
}
function Add-FlowPicker([string]$Id,[string]$TextField) {
    $picker=New-Object Windows.Controls.ComboBox
    $picker.DisplayMemberPath=$TextField
    $picker.MinWidth=275
    $picker.HorizontalAlignment='Left'
    $picker.Margin=(Thick 0 4 0 4)
    [void]$script:windowState.flows[$Id].Panel.Children.Add($picker)
    return $picker
}
function Add-FlowChoices($Picker,[string[]]$Ids) {
    $selected=$Picker.SelectedIndex
    $Picker.ItemsSource=@(foreach ($value in $Ids) {
        [pscustomobject]@{Id=$value;Text=$script:windowState.t.($value)}
    })
    $Picker.SelectedIndex=[Math]::Max(0,$selected)
}
function Add-FlowLabel([string]$Id,[string]$Key) {
    $label=New-Text Text 13 $null
    $label.Margin=(Thick 0 6 0 0)
    [void]$script:windowState.flows[$Id].Panel.Children.Add($label)
    $script:windowState.flowLabels[$Key]=$label
}
function Open-FlowFile([string]$Filter,[string]$Title='') {
    # AUDIT: P1-04 - every file dialog says what it asks for.
    $dialog=New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Filter=$Filter
    $dialog.CheckFileExists=$true
    if ($Title) { $dialog.Title=$Title }
    if ($dialog.ShowDialog($w) -eq $true) { return $dialog.FileName }
}
function Request-FlowConsent([string]$Message) {
    Request-Wtp20Word $script:windowState.t.title $Message
}
function Set-RepairProgress([bool]$On) {
    # AUDIT: P1-10 - DISM can run for an hour; a moving bar and a note show that the window waits, not hangs.
    if (!$script:windowState.repairProgress) { return }
    $state=if ($On) {'Visible'} else {'Collapsed'}
    $script:windowState.repairProgress.Visibility=$state
    $script:windowState.repairWaiting.Visibility=$state
}
function Start-Flow([string]$Id,[string]$Operation,$Argument,[switch]$Consent,[switch]$AllowHost) {
    $view=$script:windowState.flows[$Id]
    if ($script:windowState.flowWorker -or $script:windowState.powerWorker -or $script:windowState.suiteWorker -or $script:windowState.worker -or $script:windowState.extraWorker) { $view.Result.Text=$script:windowState.t.flowBusy; return }
    $script:windowState.currentFlow=$Id
    $script:windowState.currentFlowOp=$Operation
    $script:windowState.reviewChoiceVersion=if ($Operation -eq 'tune-review') {$script:windowState.tuneChoiceVersion} else {$script:windowState.profileChoiceVersion}
    $view.Error=''
    $view.Result.Text=$script:windowState.t.flowBusy
    $script:windowState.flowWorker=New-Wtp20WindowWorker
    try {
        $pipeline=$script:windowState.flowWorker.AddScript({
            param($Operation,$Argument,$Lab,$Consent,$AllowHost,$Language)
            $ErrorActionPreference='Stop'
            # AUDIT: P1-02 - every worker answers with exactly one envelope {Ok, Items, Error}.
            try {
                $params=@{Operation=$Operation;Argument=$Argument;PowerLab=$Lab;HostConsent=$AllowHost;Consent=$Consent}
                $items=@(if ($Consent -and $Operation -notin @('sample','frame-capture','repair-run')) {
                    Use-Wtp20Mutation { Invoke-Wtp20Workflow @params }
                } else { Invoke-Wtp20Workflow @params })
                [pscustomobject]@{Ok=$true;Items=$items;Error='';Language=$Language}
            } catch { [pscustomobject]@{Ok=$false;Items=@();Error=$_.Exception.Message;Language=$Language} }
        }.ToString()).AddArgument($Operation).AddArgument($Argument)
        # AUDIT: P0-07 - restoring an unfinished game session is the user's own undo; the click on
        # "Restore" allows it on this PC even when general changes are switched off.
        [void]$pipeline.AddArgument($PowerLab.IsPresent).AddArgument($Consent.IsPresent).AddArgument([bool]($script:windowState.hostChanges -or $AllowHost)).AddArgument($script:windowState.flowLanguage)
        $script:windowState.flowAsync=$script:windowState.flowWorker.BeginInvoke()
        if ($Operation -eq 'repair-run') { Set-RepairProgress $true }
        Update-PowerControls
    } catch {
        $script:windowState.flowWorker.Dispose()
        $script:windowState.flowWorker=$null
        $view.Error=$_.Exception.Message
        Render-Flow $Id
    }
}
function Format-FrameReport($Report) {
    if (!$Report.Measured) { return ([string]$Report.Reason) }
    $measure=if ($Report.Column -eq 'MsBetweenPresents') {$script:windowState.t.flowPresented} else {$script:windowState.t.flowCpuFrames}
    $summary=($script:windowState.t.flowFrameSummary -f $measure,$Report.AvgFps,$Report.OnePercentLow,$Report.PointOneLow,$Report.Frames,$Report.CaptureSeconds)
    $percentiles=($script:windowState.t.flowFrameP95 -f $Report.MedianMs,$Report.P95ms,$Report.P99ms,$Report.Spikes,$Report.SpikeThresholdMs)
    $labels=@('≤8.33','8.33–16.67','16.67–33.33','>33.33')
    $bins=@(for ($index=0; $index -lt 4; $index++) {
        $length=[int][Math]::Round(24*$Report.FrameBins[$index]/$Report.Frames)
        "{0} ms    {1}  {2}" -f $labels[$index],([string][char]0x2588)*$length,$Report.FrameBins[$index]
    })
    $lines=@($summary,$percentiles)+$bins+@($script:windowState.t.flowFrameLimits)
    return ($lines -join "`r`n")
}
function Render-Flow([string]$Id) {
    $view=$script:windowState.flows[$Id]
    if ($view.Error) {
        $known=$script:windowState.t.powerMessages.PSObject.Properties[$view.Error]
        $view.Result.Text=$(if ($known) { [string]$known.Value } else { ($script:windowState.t.flowError -f $view.Error) })
        return
    }
    $result=$view.Last
    if ($null -eq $result) { return }
    $lines=switch ($view.Operation) {
        'adaptive' {
            ($result.SuggestedProfile+' | '+$result.Confidence)
            $result.Notes
            $result.Candidates | ForEach-Object {"$($_.Profile) | $($_.Score)"}
            $result.Summary.PSObject.Properties | ForEach-Object {"$($_.Name): $($_.Value)"}
            if ($result.Conflicts) { $result.Conflicts.PSObject.Properties | Where-Object Name -eq 'Findings' | ForEach-Object {$_.Value | ForEach-Object {($_.Severity+' | '+$_.Message)}} }
            # AUDIT: P1-07a - Health is the RollbackHealthCheck object, so its Status is shown.
            if ($result.Health -and $result.Health.PSObject.Properties['Status']) { ($script:windowState.t.flowRollbackHealth -f $result.Health.Status) }
            # AUDIT: A2-01 - v19 verdict lives in Score.Verdict (localized label in VerdictLabelPl).
            if ($result.Verdict -and $result.Verdict.PSObject.Properties['Score'] -and $result.Verdict.Score) {
                $score=$result.Verdict.Score
                if ($score.PSObject.Properties['Verdict']) {
                    $verdict=if ($script:windowState.flowLanguage -eq 'pl' -and $score.PSObject.Properties['VerdictLabelPl']) { $score.VerdictLabelPl } else { $score.Verdict }
                    $script:windowState.t.flowPostVerdict -f $verdict
                }
            }
            # AUDIT: UX-04 - which earlier session the verdict belongs to and when it was saved.
            if ($result.Verdict -and $result.Verdict.PSObject.Properties['GeneratedAt']) {
                $saved=try { ([DateTimeOffset]::Parse([string]$result.Verdict.GeneratedAt,[Globalization.CultureInfo]::InvariantCulture)).ToLocalTime().ToString('g') } catch { $script:windowState.t.flowVerdictNoDate }
                $script:windowState.t.flowVerdictSaved -f $(if ($result.Verdict.PSObject.Properties['SessionId'] -and $result.Verdict.SessionId) { [string]$result.Verdict.SessionId } else { '?' }),$saved
            }
            $result.Path
        }
        'diagnostics' {
            ($script:windowState.t.flowHardware -f $result.OS,$result.Build,$result.CPU.Name,(Format-Any $result.MemoryGB),$result.StartupCount)
            ($script:windowState.t.flowThermal -f (Format-Any $result.CpuLoad),(Format-Any $result.GpuTemperature))
            ($script:windowState.t.flowStorage -f $result.StorageStatus,$result.EventsStatus,$result.EventDays,$result.EventLimit)
            $result.Storage | ForEach-Object {"$($_.FriendlyName) · $($_.HealthStatus) · $($_.OperationalStatus)"}
            $result.Events | ForEach-Object {"$($_.ProviderAndId) · $($_.Count)"}
            $result.Findings | ForEach-Object {"$($_.Id) · $($_.Source) · $($_.Confidence)"}
        }
        'repair-review' {
            ($script:windowState.t.flowRepairDetail -f (Get-Wtp20WuText 'wuStatus_' $result.UpdateStatus),(Format-Any $result.SystemDriveFreeGB))
            $result.UpdateFindings | ForEach-Object { Format-Wtp20WuFinding $_ }
            $script:windowState.t.flowRepairLimits
        }
        'repair-run' {
            # AUDIT: P1-10 - the state is named in the window language.
            $stateKey=switch ([string]$result.State) {
                'completed' {'flowRepairStateCompleted'}
                'restart-required' {'flowRepairStateRestart'}
                'failed' {'flowRepairStateFailed'}
                'timed-out' {'flowRepairStateTimedOut'}
                'outcome-unknown' {'flowRepairStateUnknown'}
                'start-failed' {'flowRepairStateStartFailed'}
                default {''}
            }
            ($script:windowState.t.flowRepairResult -f $(if ($stateKey) {[string]$script:windowState.t.$stateKey} else {[string]$result.State}),$result.ExitCode)
            $result.Output
        }
        'tune-review' {
            if (@($result.Actions).Count -eq 0) { $script:windowState.t.flowNoPreferences }
            foreach ($row in @($result.Decisions)) {
                ($script:windowState.t.flowTuneRow -f $row.Title.($script:windowState.flowLanguage),(Format-Any $row.Current),$row.Desired,$script:windowState.t.($row.Decision))
            }
        }
        'game-targets' {
            ($script:windowState.t.flowTargetsFound -f @($result.Targets).Count)
            if ($result.Session) { ($script:windowState.t.flowSessionLine -f $result.Session.State,$result.Session.ProcessId) }
        }
        'game-start' {
            $script:windowState.t.flowSessionLine -f $result.State,$result.ProcessId
            if ($result.PSObject.Properties['SamplesPath']) { $script:windowState.t.gameSamplesPath -f $result.SamplesPath }
        }
        'game-stop' { ($script:windowState.t.flowState -f $result.State); $result.Errors }
        'game-recovery' { ($script:windowState.t.gameRecoveryCount -f @($result.Sessions).Count) }
        # AUDIT: F-03
        'game-profiles' {
            if (!@($result.Items).Count) { $script:windowState.t.gameProfileNone }
            foreach ($item in @($result.Items)) {
                $powerText=if ($item.Power) { $script:windowState.t.gamePowerWillChange } else { $script:windowState.t.gamePowerKeep }
                '{0} ({1}) — {2} · {3}' -f $item.Title,$item.Source,$item.Priority,$powerText
            }
        }
        'game-profile-set' { $script:windowState.t.gameProfileSaved -f $result.Title }
        'game-profile-remove' { $script:windowState.t.gameProfileRemoved -f $result.Removed }
        'game-auto-start' { $script:windowState.t.gameAutoStarted -f $result.Title,$result.Priority }
        'game-auto-stop' { ($script:windowState.t.flowState -f $result.State); $result.Errors }
        'frame-csv' { Format-FrameReport $result }
        'frame-capture' { Format-FrameReport $result; if ($result.PSObject.Properties['BenchmarkFile']) { $result.BenchmarkFile } }
        'frame-compare' {
            if ($result.Status -eq 'measured') {
                ($script:windowState.t.flowFrameDelta -f $result.Delta.AvgFps,(Format-Any $result.Delta.AvgFpsPercent),$result.Delta.OnePercentLow,$result.Delta.PointOneLow)
            } else { $result.Reason }
        }
        'frame-captures' { ($script:windowState.t.flowCapturesFound -f @($result.Items).Count) }
        'link' { ConvertTo-Json -InputObject $result -Depth 5 }
        'bufferbloat' {
            $verdict=$script:windowState.t.PSObject.Properties['bufferbloat_'+[string]$result.Verdict]
            $script:windowState.t.bufferbloatVerdict -f $(if ($verdict) { [string]$verdict.Value } else { [string]$result.Verdict })
            if ($result.PSObject.Properties['Idle'] -and $result.Idle) { $script:windowState.t.bufferbloatIdle -f (Format-Any $result.Idle.AvgMs),(Format-Any $result.Idle.JitterMs),(Format-Any $result.Idle.LossPercent) }
            if ($result.PSObject.Properties['Loaded'] -and $result.Loaded) { $script:windowState.t.bufferbloatLoaded -f (Format-Any $result.Loaded.AvgMs),(Format-Any $result.DeltaMs) }
            $script:windowState.t.bufferbloatData -f ([double]$result.BytesDownloaded/1MB),[string]$result.ConnectionCost
            if ($result.PSObject.Properties['Reason'] -and $result.Reason) { [string]$result.Reason }
            $script:windowState.t.bufferbloatLimit
        }
        'impact' {
            # AUDIT: P1-02 - no card is a valid answer, not an error.
            $cards=@($result.Items)
            if ($cards.Count -eq 0) { $script:windowState.t.flowNoImpact }
            foreach ($card in $cards) {
                $fields=$card.PSObject.Properties
                $title=if ($fields['Title']) {[string]$card.Title} else {[string]$card.Id}
                if ($fields['Detail'] -and $card.Detail) { $title+' — '+[string]$card.Detail } else { $title }
                if ($fields['Action'] -and $card.Action) { '    → '+[string]$card.Action }
            }
        }
        'game-preset-review' {
            ($result.GameId+' | '+$result.Preset)
            if ($result.Config) { $result.Config.Path; $result.Keys }
            if ($result.Exe) { $result.Exe; ('GpuPreference → '+$result.Gpu) }
        }
        { $_ -in @('game-preset-run','game-preset-undo') } { $result.State; $result.Id; $result.Error }
        'game-preset-history' { ($script:windowState.t.guardedCount -f @($result.Items).Count) }
        'profile-review' {
            if (@($result.Changes).Count -eq 0) { $script:windowState.t.flowNoProfileChanges }
            foreach ($entry in @($result.Changes)) {"$($entry.Key) · $($entry.Before) → $($entry.After)"}
        }
        'technical-history' {
            if (@($result.Entries).Count -eq 0) { $script:windowState.t.journalEmpty }
            foreach ($entry in $result.Entries) {"$($entry.Timestamp) · $($entry.Action) · $($entry.State) · $($entry.Id)"}
        }
        'sample' {
            if ($result.Status -eq 'paused') { Get-Wtp20MonitorPauseText $result.Reason }
            else { ($script:windowState.t.flowSample -f $result.PowerName,(Format-Any $result.CpuLoad),(Format-Any $result.MemoryFreeGB),(Format-Any $result.GpuTempC)) }
        }
        'compare' {
            $verdict=switch ($result.Conclusion) {
                'better' { $script:windowState.t.timelineBetter } 'worse' { $script:windowState.t.timelineWorse }
                'unchanged' { $script:windowState.t.timelineEqual } 'mixed' { $script:windowState.t.timelineMixed }
                default { $script:windowState.t.timelineInconclusive }
            }
            if (!$result.ContextMatches) { $script:windowState.t.timelineContextChanged }
            else { $script:windowState.t.flowCompareResult -f $verdict,$result.BeforeCount,$result.AfterCount,(Format-Any $result.DeltaCpu),(Format-Any $result.DeltaFreeMemoryGB) }
            $script:windowState.t.timelineWorkload
        }
        'timeline' {
            if (@($result.Samples).Count -eq 0) { $script:windowState.t.journalEmpty }
            foreach ($row in @($result.Samples | Select-Object -First 12)) {
                $when=[DateTimeOffset]::FromUnixTimeMilliseconds($row.UtcMs).ToLocalTime().ToString('g')
                $phase=if (!$row.PSObject.Properties['Phase']) { '—' } elseif ($row.Phase -eq 'before') { $script:windowState.t.phaseBefore } else { $script:windowState.t.phaseAfter }
                "$when  ·  $phase  ·  "+($script:windowState.t.flowSample -f $row.PowerName,(Format-Any $row.CpuLoad),(Format-Any $row.MemoryFreeGB),(Format-Any $row.GpuTempC))
            }
        }
        default { ($script:windowState.t.flowState -f $(if ($result.PSObject.Properties['State']) {$result.State} else {$result.Status})) }
    }
    $view.Result.Text=$lines -join "`r`n"
}
function Refresh-WorkflowTexts {
    $script:windowState.flowLanguage=if ($script:windowState.lang -eq 'pl-PL') {'pl'} else {'en'}
    foreach ($key in $script:windowState.flowLabels.Keys) {
        $element=$script:windowState.flowLabels[$key]
        if ($element -is [Windows.Controls.TextBlock]) { $element.Text=$script:windowState.t.$key }
        else { $element.Content=$script:windowState.t.$key }
    }
    $repairActions=if ($PowerLab) {@('image-check','image-repair','files-repair')} else {@('image-check')}
    Add-FlowChoices $script:windowState.repairChoices $repairActions
    Add-FlowChoices $script:windowState.profileChoices @('quality','balanced','fps')
    Add-FlowChoices $script:windowState.capturePhase @('phaseBefore','phaseAfter')
    Add-FlowChoices $script:windowState.samplePhase @('phaseBefore','phaseAfter')
    $script:windowState.gamePresetTitle.ItemsSource=@(Get-Wtp20GamePresetChoices -Language $script:windowState.flowLanguage)
    $script:windowState.gamePresetTitle.SelectedIndex=0
    foreach ($note in @($script:windowState.flowGateNotes)) { $note.Text=$script:windowState.t.hostChangesNote }
    Update-FlowGates
    foreach ($id in @($script:windowState.flows.Keys)) { Render-Flow $id }
}
function Update-FlowGates {
    $allowed=Test-HostExecution
    foreach ($button in @($script:windowState.flowGates)) { $button.IsEnabled=$allowed }
    foreach ($note in @($script:windowState.flowGateNotes)) { $note.Visibility=$(if ($allowed) {'Collapsed'} else {'Visible'}) }
}

New-FlowPanel 'diagnose' 'analysis' 'flowDiagnostics'
Add-FlowButton 'diagnose' 'flowRunDiagnostics' { Start-Flow 'diagnose' 'diagnostics' }
Add-FlowButton 'diagnose' 'adaptiveAnalysis' { Start-Flow 'diagnose' 'adaptive' $script:windowState.flowLanguage }
New-FlowPanel 'tune' 'system' 'flowPreferences'
$script:windowState.goalCapture=Add-FlowCheck 'tune' 'flowNoCapture'
$script:windowState.goalAds=Add-FlowCheck 'tune' 'flowNoAds'
$script:windowState.goalSuggestions=Add-FlowCheck 'tune' 'flowNoSuggestions'
foreach ($goal in @($script:windowState.goalCapture,$script:windowState.goalAds,$script:windowState.goalSuggestions)) {
    $goal.Add_Checked({$script:windowState.tunePlan=$null;$script:windowState.tuneChoiceVersion++})
    $goal.Add_Unchecked({$script:windowState.tunePlan=$null;$script:windowState.tuneChoiceVersion++})
}
Add-FlowButton 'tune' 'flowTuneReview' {
    $goals=@(if ($script:windowState.goalCapture.IsChecked) {'capture'}; if ($script:windowState.goalAds.IsChecked) {'advertising'}; if ($script:windowState.goalSuggestions.IsChecked) {'suggestions'})
    Start-Flow 'tune' 'tune-review' $goals
}
Add-FlowButton 'tune' 'flowTuneApply' {
    if (!$script:windowState.tunePlan -or @($script:windowState.tunePlan.Actions).Count -eq 0) { $script:windowState.flows.tune.Result.Text=$script:windowState.t.flowNoPreferences; return }
    $effects=($script:windowState.tunePlan.Actions | ForEach-Object {$_.Title.($script:windowState.flowLanguage)}) -join ', '
    if (Request-FlowConsent ($script:windowState.t.flowTuneConfirm -f $effects)) { Start-Flow 'tune' 'tune-run' $script:windowState.tunePlan -Consent }
} -LabOnly

New-FlowPanel 'repair' 'repair' 'flowRepair'
$script:windowState.repairChoices=Add-FlowPicker 'repair' 'Text'
Add-FlowButton 'repair' 'flowRepairReview' { Start-Flow 'repair' 'repair-review' }
Add-FlowButton 'repair' 'flowRepairRun' {
    $choice=$script:windowState.repairChoices.SelectedItem
    if ($choice -and (Request-FlowConsent ($script:windowState.t.flowRepairConfirm -f $choice.Text))) {
        Start-Flow 'repair' 'repair-run' $choice.Id -Consent
    }
} -LabOnly
# AUDIT: P1-10 - shown only while DISM or SFC runs (Set-RepairProgress).
$script:windowState.repairProgress=New-Object Windows.Controls.ProgressBar
$script:windowState.repairProgress.IsIndeterminate=$true
$script:windowState.repairProgress.Height=6
$script:windowState.repairProgress.Margin=(Thick 0 8 0 0)
$script:windowState.repairProgress.Visibility='Collapsed'
[void]$script:windowState.flows['repair'].Panel.Children.Add($script:windowState.repairProgress)
Add-FlowLabel 'repair' 'flowRepairWaiting'
$script:windowState.repairWaiting=$script:windowState.flowLabels['flowRepairWaiting']
$script:windowState.repairWaiting.TextWrapping='Wrap'
$script:windowState.repairWaiting.Visibility='Collapsed'

New-FlowPanel 'game' 'gaming' 'flowSession'
$script:windowState.targetChoices=Add-FlowPicker 'game' 'Text'
Add-FlowButton 'game' 'flowFindTargets' { Start-Flow 'game' 'game-targets' $script:windowState.flowLanguage }
$script:windowState.sessionPriority=Add-FlowPicker 'game' 'Text'
$script:windowState.sessionPriority.ItemsSource=@('Normal','AboveNormal','High' | ForEach-Object { [pscustomobject]@{Text=$_} })
$script:windowState.sessionPriority.SelectedIndex=1
$script:windowState.sessionPower=Add-FlowCheck 'game' 'flowPowerOptional'
Add-FlowButton 'game' 'flowStartSession' {
    $choice=$script:windowState.targetChoices.SelectedItem
    if (!$choice) { $script:windowState.flows.game.Result.Text=$script:windowState.t.flowSelectGame; return }
    $priority=$script:windowState.sessionPriority.SelectedItem.Text
    $power=[bool]$script:windowState.sessionPower.IsChecked
    $powerText=if ($power) { $script:windowState.t.gamePowerWillChange } else { $script:windowState.t.gamePowerKeep }
    if (Request-FlowConsent ($script:windowState.t.flowGameConfirm -f $choice.Text,$priority,$powerText)) {
        Start-Flow 'game' 'game-start' @{Target=$choice.Target;Priority=$priority;Power=$power} -Consent
    }
} -LabOnly
Add-FlowButton 'game' 'flowStopSession' {
    if (Request-FlowConsent $script:windowState.t.flowGameStopConfirm) { Start-Flow 'game' 'game-stop' $false -Consent }
} -LabOnly
# AUDIT: F-03 - a profile per game. The priority and the power choice above are saved for one game
# executable; from then on the session starts by itself when that game runs.
Add-FlowButton 'game' 'gameProfileAssign' {
    $choice=$script:windowState.targetChoices.SelectedItem
    $path=if ($choice -and $choice.Target -and $choice.Target.Path) { [string]$choice.Target.Path } else { Open-FlowFile 'exe (*.exe)|*.exe' $script:windowState.t.gameProfilePick }
    if (!$path) { return }
    $title=if ($choice -and $choice.Target -and [string]$choice.Target.Path -eq $path) { [string]$choice.Text } else { [IO.Path]::GetFileNameWithoutExtension($path) }
    $priority=$script:windowState.sessionPriority.SelectedItem.Text
    $power=[bool]$script:windowState.sessionPower.IsChecked
    $powerText=if ($power) { $script:windowState.t.gamePowerWillChange } else { $script:windowState.t.gamePowerKeep }
    if (Request-FlowConsent ($script:windowState.t.gameProfileConfirm -f $title,$priority,$powerText)) {
        Start-Flow 'game' 'game-profile-set' @{Path=$path;Priority=$priority;Power=$power;Title=$title} -Consent
    }
} -LabOnly
Add-FlowButton 'game' 'gameProfileList' { Start-Flow 'game' 'game-profiles' $null }
Add-FlowButton 'game' 'gameProfileRemove' {
    $items=@(Get-Wtp20GameProfiles)
    if (!$items.Count) { $script:windowState.flows.game.Result.Text=$script:windowState.t.gameProfileNone; return }
    $rows=@($items | ForEach-Object { [pscustomobject]@{Id=$_.Id;Selected=$false;Title=('{0} — {1} · {2}' -f $_.Title,$_.Path,$_.Priority)} })
    $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.gameProfileRemove -Message $script:windowState.t.gameProfileRemoveQuestion -Items $rows
    if ($answer.Accepted -and @($answer.Selected).Count) { Start-Flow 'game' 'game-profile-remove' @($answer.Selected) }
}
$script:windowState.autoGame=$null
$script:windowState.autoGameTries=@{}
$script:windowState.gameAutoTimer=New-Object Windows.Threading.DispatcherTimer
$script:windowState.gameAutoTimer.Interval=[TimeSpan]::FromSeconds(5)
$script:windowState.gameAutoTimer.Add_Tick({
    # AUDIT: F-03 - every 5 s: undo 30 s after the game has gone, or start the session for an assigned game.
    if ($SelfTest -or $script:windowState.flowWorker -or $script:windowState.powerWorker -or $script:windowState.suiteWorker -or $script:windowState.extraWorker -or $script:windowState.worker) { return }
    if (!(($script:windowState.labStatus -eq 'lab-ready') -or $script:windowState.hostChanges)) { return }
    if ($script:windowState.autoGame) {
        $running=Get-Process -Id $script:windowState.autoGame.ProcessId -ErrorAction SilentlyContinue
        $same=$running -and $running.StartTime.ToUniversalTime().Ticks -eq ([datetime]$script:windowState.autoGame.ProcessStartTime).ToUniversalTime().Ticks
        if ($same) { $script:windowState.autoGame.GoneSince=$null; return }
        if (!$script:windowState.autoGame.GoneSince) { $script:windowState.autoGame.GoneSince=[DateTime]::UtcNow; return }
        if (([DateTime]::UtcNow-$script:windowState.autoGame.GoneSince).TotalSeconds -ge 30) {
            Start-Flow 'game' 'game-auto-stop' @{JournalPath=$script:windowState.autoGame.JournalPath;TaskName=$script:windowState.autoGame.TaskName} -Consent
        }
        return
    }
    if ($script:windowState.gameSession -and $script:windowState.gameSession.State -eq 'open') { return }
    $profiles=@()
    try { $profiles=@(Get-Wtp20GameProfiles) } catch { return }
    if (!$profiles.Count) { return }
    $found=Find-Wtp20AssignedGame -Profiles $profiles
    if (!$found) { return }
    # A game whose window is not ready yet is tried again; after six tries (30 s) it is left alone.
    $key=[string]$found.ProcessId
    if ([int]$script:windowState.autoGameTries[$key] -ge 6) { return }
    $script:windowState.autoGameTries[$key]=[int]$script:windowState.autoGameTries[$key]+1
    Start-Flow 'game' 'game-auto-start' @{ProfileId=$found.Profile.Id;ProcessId=$found.ProcessId} -Consent
})
$script:windowState.gameAutoTimer.Start()

New-FlowPanel 'profile' 'gaming' 'flowProfile'
$script:windowState.gamePresetTitle=Add-FlowPicker 'profile' 'Text'
$script:windowState.profileChoices=Add-FlowPicker 'profile' 'Text'
$script:windowState.presetReceipt=Add-FlowPicker 'profile' 'Text'
$script:windowState.gamePresetFiles=@{Config='';Exe=''}
foreach ($picker in @($script:windowState.profileChoices,$script:windowState.gamePresetTitle)) {
    $picker.Add_SelectionChanged({$script:windowState.profilePlan=$null;$script:windowState.profileChoiceVersion++})
}
$script:windowState.gamePresetTitle.Add_SelectionChanged({$script:windowState.gamePresetFiles=@{Config='';Exe=''}})
Add-FlowButton 'profile' 'gameConfig' {
    $game=$script:windowState.gamePresetTitle.SelectedItem
    if (!$game -or !@($game.Targets | Where-Object { $_ }).Count) { $script:windowState.flows.profile.Result.Text=$script:windowState.t.gameGpuOnly; return }
    $mask=@($game.Targets | ForEach-Object {'*'+[IO.Path]::GetExtension($_.fileName)} | Select-Object -Unique) -join ';'
    $path=Open-FlowFile ('Game config|'+$mask)
    if ($path) { $script:windowState.gamePresetFiles.Config=$path;$script:windowState.profilePlan=$null;$script:windowState.profileChoiceVersion++;$script:windowState.flows.profile.Result.Text=$path }
}
Add-FlowButton 'profile' 'gameExe' {
    $path=Open-FlowFile 'Applications (*.exe)|*.exe'
    if ($path) { $script:windowState.gamePresetFiles.Exe=$path;$script:windowState.profilePlan=$null;$script:windowState.profileChoiceVersion++;$script:windowState.flows.profile.Result.Text=$path }
}
Add-FlowButton 'profile' 'flowProfileReview' {
    if ($script:windowState.profileChoices.SelectedItem -and $script:windowState.gamePresetTitle.SelectedItem) {
        Start-Flow 'profile' 'game-preset-review' @{
            Game=$script:windowState.gamePresetTitle.SelectedItem.Id;Preset=$script:windowState.profileChoices.SelectedItem.Id;Language=$script:windowState.flowLanguage
            Config=$script:windowState.gamePresetFiles.Config;Exe=$script:windowState.gamePresetFiles.Exe}
    }
}
Add-FlowButton 'profile' 'flowProfileApply' {
    if (!$script:windowState.profilePlan) { $script:windowState.flows.profile.Result.Text=$script:windowState.t.flowNoProfileChanges; return }
    $message=@(($script:windowState.t.flowProfileConfirm -f $script:windowState.profilePlan.Preset),$script:windowState.profilePlan.Config,$script:windowState.profilePlan.Exe) -join [Environment]::NewLine
    if (Request-FlowConsent $message) { Start-Flow 'profile' 'game-preset-run' $script:windowState.profilePlan -Consent }
} -LabOnly
Add-FlowButton 'profile' 'gameReceipts' { Start-Flow 'profile' 'game-preset-history' }
Add-FlowButton 'profile' 'gameRestore' {
    if ($script:windowState.presetReceipt.SelectedItem -and (Request-FlowConsent $script:windowState.presetReceipt.SelectedItem.Text)) {
        Start-Flow 'profile' 'game-preset-undo' $script:windowState.presetReceipt.SelectedItem.Id -Consent
    }
} -LabOnly

New-FlowPanel 'frames' 'benchmark' 'flowBenchmark'
Add-FlowButton 'frames' 'flowCsv' {
    $file=Open-FlowFile 'CSV (*.csv)|*.csv' $script:windowState.t.flowCsv
    if ($file) { Start-Flow 'frames' 'frame-csv' $file }
}
# AUDIT: P1-04 - saved captures are picked from a labelled list (game, phase, time).
Add-FlowLabel 'frames' 'flowCaptureBeforeLabel'
$script:windowState.captureBefore=Add-FlowPicker 'frames' 'Text'
Add-FlowLabel 'frames' 'flowCaptureAfterLabel'
$script:windowState.captureAfter=Add-FlowPicker 'frames' 'Text'
Add-FlowButton 'frames' 'flowLoadCaptures' { Start-Flow 'frames' 'frame-captures' }
Add-FlowButton 'frames' 'flowCompareSaved' {
    $before=$script:windowState.captureBefore.SelectedItem
    $after=$script:windowState.captureAfter.SelectedItem
    if (!$before -or !$after -or $before.Path -eq $after.Path -or $before.State -ne 'ok' -or $after.State -ne 'ok') {
        $script:windowState.flows.frames.Result.Text=$script:windowState.t.flowPickTwoCaptures
        return
    }
    Start-Flow 'frames' 'frame-compare' @{Before=$before.Path;After=$after.Path}
}
Add-FlowButton 'frames' 'flowBaseline' {
    # Reports from v19 or from another folder: two dialogs that say which file they ask for.
    $before=Open-FlowFile 'WinTunePro frame report (*.json)|*.json' $script:windowState.t.flowPickBefore
    if (!$before) { return }
    $after=Open-FlowFile 'WinTunePro frame report (*.json)|*.json' $script:windowState.t.flowPickAfter
    if ($after) { Start-Flow 'frames' 'frame-compare' @{Before=$before;After=$after} }
}
Add-FlowButton 'frames' 'flowPickExe' {
    $file=Open-FlowFile 'PresentMon (*.exe)|*.exe' $script:windowState.t.flowPickExe
    if ($file) { $script:windowState.presentMonExe=$file; $script:windowState.flows.frames.Result.Text=[IO.Path]::GetFileName($file) }
}
# AUDIT: P1-03 - capture duration (30 s to 60 min) and phase (before/after).
Add-FlowLabel 'frames' 'flowDurationLabel'
$script:windowState.captureDuration=Add-FlowPicker 'frames' 'Text'
$script:windowState.captureDuration.ItemsSource=@(30,60,120,300,600,1800,3600 | ForEach-Object {
    [pscustomobject]@{Id=$_;Text=$(if ($_ -lt 60) {'{0} s' -f $_} else {'{0} min' -f ($_/60)})}
})
$script:windowState.captureDuration.SelectedIndex=0
Add-FlowLabel 'frames' 'flowPhaseLabel'
$script:windowState.capturePhase=Add-FlowPicker 'frames' 'Text'
Add-FlowButton 'frames' 'flowCapture' {
    $choice=$script:windowState.targetChoices.SelectedItem
    # AUDIT: P1-04 - the engine accepts a valid Intel signature or an official bundled SHA-256.
    if (!$choice -or !$script:windowState.presentMonExe) {
        $script:windowState.flows.frames.Result.Text=$script:windowState.t.flowCapturePrereqs
        return
    }
    $duration=[int]$script:windowState.captureDuration.SelectedItem.Id
    $phase=if ($script:windowState.capturePhase.SelectedItem -and $script:windowState.capturePhase.SelectedItem.Id -eq 'phaseAfter') {'after'} else {'before'}
    if (Request-FlowConsent ($script:windowState.t.flowCaptureConfirm -f $choice.Text,$script:windowState.captureDuration.SelectedItem.Text)) {
        # AUDIT: A2-10 - the capture is tied to the running game session, so the before/after pair
        # can be compared inside one session and not across unrelated runs.
        $sessionId=if ($script:windowState.gameSession -and $script:windowState.gameSession.State -eq 'open' -and $script:windowState.gameSession.PSObject.Properties['JournalPath'] -and $script:windowState.gameSession.JournalPath) {
            [IO.Path]::GetFileName([IO.Path]::GetDirectoryName([string]$script:windowState.gameSession.JournalPath))
        } else { '' }
        Start-Flow 'frames' 'frame-capture' @{Target=$choice.Target;Path=$script:windowState.presentMonExe;Duration=$duration;Phase=$phase;SessionId=$sessionId} -Consent
    }
}

New-FlowPanel 'link' 'measure' 'linkMeasure'
Add-FlowButton 'link' 'linkMeasure' { Start-Flow 'link' 'link' }
Add-FlowButton 'link' 'impactCards' { Start-Flow 'link' 'impact' $script:windowState.flowLanguage }
# AUDIT: A2-11 - bufferbloat (v18): the user agrees to the download before it starts.
Add-FlowButton 'link' 'bufferbloatMeasure' {
    $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.bufferbloatMeasure -Message $script:windowState.t.bufferbloatConsent
    if ($answer.Accepted) { Start-Flow 'link' 'bufferbloat' $script:windowState.flowLanguage }
}

New-FlowPanel 'history' 'recovery' 'flowReceipts'
Add-FlowButton 'history' 'flowLoadReceipts' { Start-RcHistory }
$script:windowState.ui.events=[Windows.Controls.StackPanel]::new()
[void]$script:windowState.flows.history.Panel.Children.Add($script:windowState.ui.events)

New-FlowPanel 'samples' 'reports' 'flowTimeline'
$script:windowState.monitor=Add-FlowCheck 'samples' 'flowEnableMonitor'
$script:windowState.keepSamples=Add-FlowCheck 'samples' 'flowKeepSamples'
Add-FlowLabel 'samples' 'flowSamplePhase'
$script:windowState.samplePhase=Add-FlowPicker 'samples' 'Text'
$script:windowState.monitorStatus=New-Text Muted 13 $null
[void]$script:windowState.flows['samples'].Panel.Children.Add($script:windowState.monitorStatus)
$script:windowState.monitor.Add_Checked({ $script:windowState.nextMonitor=[datetime]::UtcNow })
$script:windowState.monitor.Add_Unchecked({ $script:windowState.monitorStatus.Text='' ; Stop-Wtp20BackgroundMonitor })
$script:windowState.retention=Add-FlowPicker 'samples' 'Text'
$script:windowState.retention.ItemsSource=@(7,30,90 | ForEach-Object {[pscustomobject]@{Id=$_;Text=(' {0} d' -f $_)}})
$script:windowState.retention.SelectedIndex=0
Add-FlowButton 'samples' 'flowTakeSample' { Start-FlowSample }
Add-FlowButton 'samples' 'flowReadTimeline' { Start-Flow 'samples' 'timeline' }
Add-FlowButton 'samples' 'flowCompare' { Start-Flow 'samples' 'compare' }
function Get-Wtp20SampleArguments([bool]$Background) {
    $phase=if ($script:windowState.samplePhase.SelectedItem.Id -eq 'phaseAfter') { 'after' } else { 'before' }
    @{Background=$Background;Save=[bool]$script:windowState.keepSamples.IsChecked;Days=$script:windowState.retention.SelectedItem.Id;Phase=$phase;Live=$script:windowState.live}
}
function Start-FlowSample {
    $argument=Get-Wtp20SampleArguments $false
    Start-Flow 'samples' 'sample' $argument -Consent:$argument.Save
}
function Get-Wtp20MonitorPauseText([string]$Reason) {
    switch ($Reason) {
        'battery' { $script:windowState.t.timelineBattery }
        'minimized' { $script:windowState.t.timelineMinimized }
        default { $script:windowState.t.timelineUnknownPower }
    }
}

# AUDIT: RC4-08 - the Windows Update review in the window language; an unknown state or id stays as read.
function Get-Wtp20WuText([string]$Prefix,[string]$Value) {
    $t=$script:windowState.t
    if ($Value -and $t.PSObject.Properties[$Prefix+$Value]) { return [string]$t.($Prefix+$Value) }
    return $Value
}
function Format-Wtp20WuFinding($Finding) {
    $t=$script:windowState.t
    $id=[string]$Finding.Id
    $text=switch -Regex ($id) {
        '^windows-servicing-reboot-pending$' { $t.wuIdReboot; break }
        '^soft-file-rename-reboot-marker$' { $t.wuIdRename; break }
        '^wu-service-missing-from-scan-(.+)$' { $t.wuIdScanMissing -f $Matches[1]; break }
        '^wu-service-not-found-(.+)$' { $t.wuIdNotFound -f $Matches[1]; break }
        '^wu-service-disabled-(.+)$' { $t.wuIdDisabled -f $Matches[1]; break }
        '^wu-service-ok-(.+)$' { $t.wuIdOk -f $Matches[1]; break }
        '^wu-policy-read-error$' { $t.wuIdPolicyError; break }
        '^wu-policy-(.+)$' { $t.wuIdPolicy -f $Matches[1]; break }
        '^wu-guard-no-findings$' { $t.wuIdNone; break }
        default { $id }
    }
    (Get-Wtp20WuText 'wuStatus_' ([string]$Finding.Status))+' · '+$text
}

# AUDIT: L-01 - a separate worker keeps periodic readings out of the user's operation slot.
# AUDIT: RC4-08 - a failed reading is shown as a sentence; the raw text only as labelled details.
function Update-Wtp20BackgroundMonitor {
    if ($script:windowState.monitorWorker) {
        if (!$script:windowState.monitorAsync.IsCompleted) { return }
        try {
            $result=$script:windowState.monitorWorker.EndInvoke($script:windowState.monitorAsync)[0]
            if ($script:windowState.monitor.IsChecked) {
                $script:windowState.monitorStatus.Text=if ($result.Status -eq 'paused') {
                    Get-Wtp20MonitorPauseText $result.Reason
                } else { $script:windowState.t.timelineLastSample -f (Get-Date -Format 'HH:mm:ss') }
            }
        } catch { if ($script:windowState.monitor.IsChecked) { $script:windowState.monitorStatus.Text=Get-Wtp20SuiteErrorText $_.Exception.Message } }
        finally { $script:windowState.monitorWorker.Dispose(); $script:windowState.monitorWorker=$null }
        return
    }
    if (!$script:windowState.monitor.IsChecked -or [datetime]::UtcNow -lt $script:windowState.nextMonitor) { return }
    $script:windowState.nextMonitor=[datetime]::UtcNow.AddMinutes(2)
    $arguments=Get-Wtp20SampleArguments $true
    $script:windowState.monitorWorker=New-Wtp20WindowWorker
    try {
        [void]$script:windowState.monitorWorker.AddScript('param($p) $ErrorActionPreference="Stop"; Invoke-Wtp20Workflow -Operation sample -Argument $p -Consent:$p.Save').AddArgument($arguments)
        $script:windowState.monitorAsync=$script:windowState.monitorWorker.BeginInvoke()
    } catch {
        $script:windowState.monitorWorker.Dispose()
        $script:windowState.monitorWorker=$null
        $script:windowState.monitorStatus.Text=Get-Wtp20SuiteErrorText $_.Exception.Message
    }
}

function Stop-Wtp20BackgroundMonitor {
    if ($script:windowState.monitorWorker) { try { [void]$script:windowState.monitorWorker.BeginStop($null,$null) } catch { $null=$_ } }
}

foreach ($view in $script:windowState.flows.Values) {
    [void]$view.Panel.Children.Add($view.Result)
    Add-RcPathButton $view.Panel $view.Result
}

$script:windowState.flowLanguage='pl'
$script:windowState.monitorTimer=New-Object Windows.Threading.DispatcherTimer
$script:windowState.monitorTimer.Interval=[TimeSpan]::FromSeconds(3)
$script:windowState.monitorTimer.Add_Tick({
    Update-Wtp20BackgroundMonitor
    if ($script:windowState.flowWorker -or $script:windowState.powerWorker -or $script:windowState.suiteWorker -or $script:windowState.extraWorker) { return }
    if ($script:windowState.gameSession -and $script:windowState.gameSession.State -eq 'open' -and (($script:windowState.labStatus -eq 'lab-ready') -or $script:windowState.hostChanges)) {
        $running=Get-Process -Id $script:windowState.gameSession.ProcessId -ErrorAction SilentlyContinue
        if (!$running -or $running.StartTime.ToUniversalTime().Ticks -ne ([datetime]$script:windowState.gameSession.ProcessStartTime).ToUniversalTime().Ticks) {
            if ($script:windowState.gameSession.PSObject.Properties['SessionId']) {
                Start-Flow 'game' 'game-stop' @{OnProcessExit=$true;SessionId=$script:windowState.gameSession.SessionId} -Consent
            }
        }
    }
})
$script:windowState.monitorTimer.Start()

function Complete-Flow {
    if (!$script:windowState.flowWorker -or !$script:windowState.flowAsync.IsCompleted) { return }
    $operation=$script:windowState.currentFlowOp
    $view=$script:windowState.flows[$script:windowState.currentFlow]
    try {
        $values=$script:windowState.flowWorker.EndInvoke($script:windowState.flowAsync)
        # AUDIT: P1-02 - one envelope; its Items hold the single answer of the operation.
        if ($values.Count -ne 1 -or $null -eq $values[0] -or !$values[0].PSObject.Properties['Ok']) { throw 'workflow_no_result' }
        if (!$values[0].Ok) { throw ([string]$values[0].Error) }
        $answers=@($values[0].Items)
        if ($answers.Count -ne 1) { throw 'workflow_no_result' }
        $result=$answers[0]
        if (($operation -eq 'tune-review' -and $script:windowState.reviewChoiceVersion -ne $script:windowState.tuneChoiceVersion) -or
            ($operation -in @('profile-review','game-preset-review') -and $script:windowState.reviewChoiceVersion -ne $script:windowState.profileChoiceVersion)) {
            throw 'review-selection-changed'
        }
        $view.Last=$result
        $view.Operation=$operation
        switch ($operation) {
            'tune-review' { $script:windowState.tunePlan=$result }
            'tune-run' { $script:windowState.tunePlan=$null }
            'game-preset-review' { $script:windowState.profilePlan=$result }
            'game-preset-history' {
                $script:windowState.presetReceipt.ItemsSource=@($result.Items | ForEach-Object {
                    # AUDIT: P0-08 - v19 records are listed with their source.
                    [pscustomobject]@{Id=$_.Id;Text=($_.GameId+' | '+$_.Preset+' | '+$_.Timestamp+' | '+$_.State+$(if ($_.PSObject.Properties['Source'] -and $_.Source -eq 'v19') {' | v19'}))}
                })
            }
            'profile-review' { $script:windowState.profilePlan=$result }
            'profile-run' { $script:windowState.profilePlan=$null }
            'game-targets' {
                $script:windowState.gameSession=$result.Session
                $script:windowState.targetChoices.ItemsSource=@(foreach ($entry in $result.Targets) {
                    [pscustomobject]@{Text=("{0} · PID {1}" -f $entry.Title.($script:windowState.flowLanguage),$entry.ProcessId);Target=$entry}
                })
                if ($result.Targets.Count) { $script:windowState.targetChoices.SelectedIndex=0 }
            }
            'frame-captures' {
                $choices=@(foreach ($entry in @($result.Items | Sort-Object CapturedAt -Descending)) {
                    $when=try {([DateTimeOffset]::Parse($entry.CapturedAt,[Globalization.CultureInfo]::InvariantCulture)).ToLocalTime().ToString('g')} catch {[string]$entry.CapturedAt}
                    $phase=if ($entry.Phase -eq 'after') {$script:windowState.t.phaseAfter} elseif ($entry.Phase -eq 'before') {$script:windowState.t.phaseBefore} else {'—'}
                    # AUDIT: A2-10 - the label names the session, so a before/after pair is picked from one run.
                    $sessionTag=if ($entry.PSObject.Properties['SessionId'] -and $entry.SessionId) {' · ' + [string]$entry.SessionId} else {''}
                    $text=if ($entry.State -eq 'ok') {'{0} · {1} · {2} · {3} FPS{4}' -f $when,$entry.ProcessName,$phase,$entry.AvgFps,$sessionTag} else {'{0} · {1}' -f $when,$script:windowState.t.flowCaptureDamaged}
                    [pscustomobject]@{Text=$text;Path=$entry.Path;Phase=$entry.Phase;State=$entry.State}
                })
                $script:windowState.captureBefore.ItemsSource=$choices
                $script:windowState.captureAfter.ItemsSource=$choices
                Update-RcCaptures
                $firstBefore=[Array]::FindIndex([object[]]$choices,[Predicate[object]]{ param($c) $c.Phase -eq 'before' -and $c.State -eq 'ok' })
                $firstAfter=[Array]::FindIndex([object[]]$choices,[Predicate[object]]{ param($c) $c.Phase -eq 'after' -and $c.State -eq 'ok' })
                if ($firstBefore -ge 0) { $script:windowState.captureBefore.SelectedIndex=$firstBefore }
                if ($firstAfter -ge 0) { $script:windowState.captureAfter.SelectedIndex=$firstAfter }
            }
            'game-start' {
                $script:windowState.gameSession=$result
                # AUDIT: L-03 - log system readings for the session the user started.
                if ($script:windowState.live -and $result.State -eq 'open') {
                    $id=[guid]::NewGuid().ToString('N')
                    $script:windowState.live['RecordGame']=@{Id=$id;Pid=[int]$result.ProcessId;Started=([datetime]$result.ProcessStartTime).ToUniversalTime().Ticks}
                    $folder=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'WinTunePro\v20-preview\game-measurements'
                    $result | Add-Member -NotePropertyName SamplesPath -NotePropertyValue (Join-Path $folder ($id+'.csv'))
                }
            }
            # AUDIT: F-03 - the automatic session is kept apart from the one started by hand.
            'game-auto-start' {
                if ($result.State -eq 'open') {
                    $script:windowState.autoGame=[pscustomobject]@{ProcessId=[int]$result.ProcessId;ProcessStartTime=$result.ProcessStartTime
                        JournalPath=[string]$result.JournalPath;TaskName=[string]$result.TaskName;Title=[string]$result.Title;GoneSince=$null}
                }
            }
            'game-auto-stop' {
                if ($result.State -eq 'closed') { $script:windowState.autoGame=$null; $script:windowState.autoGameTries=@{} }
                Update-GameRecoveryAfterStop $result
            }
            'game-stop' {
                if ($result.State -eq 'closed') {
                    $script:windowState.gameSession=$null
                    if ($script:windowState.live) { $script:windowState.live['RecordGame']=$null }
                }
                # AUDIT: P0-07 - the recovery bar follows the result; closing waits for a requested restore.
                Update-GameRecoveryAfterStop $result
            }
            'game-recovery' { Show-GameRecovery @($result.Sessions) }
            'technical-history' { Start-RcHistory }
        }
    } catch {
        $errors=$script:windowState.flowWorker.Streams.Error
        $view.Error=Get-RcWorkerError $script:windowState.flowWorker $_ 'suite_failed'
        if ($operation -eq 'tune-review') { $script:windowState.tunePlan=$null }
        if ($operation -in @('profile-review','game-preset-review')) { $script:windowState.profilePlan=$null }
        # AUDIT: P0-07 - a failed restore keeps the window open and says why.
        if ($operation -in @('game-stop','game-auto-stop')) {
            $script:windowState.closeAfterGameStop=$false
            if ($script:windowState.gameBar.Visibility -eq 'Visible') { $script:windowState.gameBarText.Text=($script:windowState.t.gameRecoveryFailed -f $view.Error) }
        }
    } finally {
        $script:windowState.flowWorker.Dispose()
        $script:windowState.flowWorker=$null
        Set-RepairProgress $false
        Render-Flow $script:windowState.currentFlow
        Update-PowerControls
    }
}
