# Part of the WinTunePro 20 window script. App.ps1 dot-sources the parts in order, in its own
# script scope (AUDIT: MIG-11); run Start-WinTunePro.bat, not this file.

function Get-RcWorkerError($Worker,$Failure,[string]$Fallback) {
    $ex=$Failure.Exception
    if ($Worker.Streams.Error.Count) { $ex=$Worker.Streams.Error[0].Exception }
    while ($ex.InnerException) { $ex=$ex.InnerException }
    if ($ex.Message) { return [string]$ex.Message }
    return $Fallback
}
$timer.Add_Tick({
    Complete-Wtp20Suite
    Complete-Flow
    # AUDIT: P0-07 - the start-up check waits until no other operation runs; a requested
    # "restore and close" closes the window after the restore has finished.
    $idle=!($script:windowState.worker -or $script:windowState.powerWorker -or $script:windowState.flowWorker -or $script:windowState.suiteWorker -or $script:windowState.extraWorker)
    if ($script:windowState.closePending -and $idle) { $script:windowState.closePending=$false; $script:windowState.closeConfirmed=$true; $w.Close(); return }
    if ($script:windowState.gameRecoveryPending -and $idle) { $script:windowState.gameRecoveryPending=$false; Start-Flow 'game' 'game-recovery' $null }
    elseif ($script:windowState.driftPending -and $idle) {
        # AUDIT: F-02 - one check per start, after the game-session check, in the background.
        $script:windowState.driftPending=$false
        Start-Extra 'drift' @{Language=$script:windowState.lang.Substring(0,2)} 'drift'
    }
    if($script:windowState.worker -and $script:windowState.async.IsCompleted){
        try{
            $result=$script:windowState.worker.EndInvoke($script:windowState.async)
            if($script:windowState.worker.HadErrors -or @($result).Count -ne 1){throw 'analysis_failed'}
            $script:windowState.snapshot=$result[0]
            $script:windowState.profileReviews.Remove('smart')
            if (!$script:windowState.reviewPlan -or $script:windowState.reviewPlan.Source -eq 'smart') { Review-SmartPlan }
            Render-View
        }catch{
            $script:windowState.snapshot=$null
            if ($script:windowState.planMessage -eq 'analysis-running') {
                $script:windowState.planMessage='analysis-failed'
                $script:windowState.smartMessage='analysis-failed'
                Render-PowerPlan
                Render-Smart
            }
            $script:windowState.ui.Sentence.Text=$script:windowState.t.error
        }
        finally{$script:windowState.worker.Dispose();$script:windowState.worker=$null;$script:windowState.ui.Chip.Text=$script:windowState.t.alphaChip;Update-PowerControls}
    }
    if ($script:windowState.powerWorker -and $script:windowState.powerAsync.IsCompleted) {
        try {
            $records=$script:windowState.powerWorker.EndInvoke($script:windowState.powerAsync)
            if ($script:windowState.powerWorker.HadErrors -or $records.Count -ne 1) { throw 'power_operation_failed' }
            $script:windowState.planMessage=$records[0].State
            if ($records[0].State -eq 'failed' -and $records[0].PSObject.Properties['Failure']) { $script:windowState.planMessage=$records[0].Failure }
            $script:windowState.chosenPlan=$null
        } catch {
            $script:windowState.planMessage=Get-RcWorkerError $script:windowState.powerWorker $_ 'power_operation_failed'
        } finally {
            $script:windowState.powerWorker.Dispose()
            $script:windowState.powerWorker=$null
            $script:windowState.recoveryError=$script:windowState.planMessage
            $script:windowState.reviewPlan=$null
            # AUDIT: RC2-08 - one click per switch, so the analysis on the dashboard (score, GPU,
            # restart marker) stays; only its plan readings take the values read for the buttons.
            Refresh-PowerPlans
            Update-RcSnapshotPower
            Render-View
            Refresh-Journal
        }
    }
    if($script:windowState.dnsWorker -and $script:windowState.dnsAsync.IsCompleted){
        try{
            $result=$script:windowState.dnsWorker.EndInvoke($script:windowState.dnsAsync)
            if($script:windowState.dnsWorker.HadErrors -or @($result).Count -ne 1){throw 'dns_failed'}
            Show-Dns $result[0]
        }catch{$script:windowState.ui.DnsStatus.Text=Power-Message (Get-RcWorkerError $script:windowState.dnsWorker $_ 'dns_failed')}
        finally{$script:windowState.dnsWorker.Dispose();$script:windowState.dnsWorker=$null;$script:windowState.ui.DnsButton.IsEnabled=$true}
    }
    if($script:windowState.extraWorker -and $script:windowState.extraAsync.IsCompleted){
        $continueReview=$false
        $continueDns=$false
        $continueDrift=$false
        $continueExt=$false
        try{
            $rows=$script:windowState.extraWorker.EndInvoke($script:windowState.extraAsync)
            if($script:windowState.extraWorker.HadErrors -or @($rows).Count -lt 1){throw 'extra_failed'}
            Show-ExtraResult $rows[0]
            $continueReview=$script:windowState.extraKind -eq 'review'
            $continueDns=$script:windowState.extraKind -eq 'dns-plan'
            $continueDrift=$script:windowState.extraKind -eq 'drift'
            $continueExt=$script:windowState.extraKind -eq 'ext'
        }catch{
            $errors=$script:windowState.extraWorker.Streams.Error
            # AUDIT: U19-EXT - a code thrown in the worker reaches EndInvoke as an inner exception, not the error stream.
            $inner=$_.Exception; while ($inner.InnerException) { $inner=$inner.InnerException }
            $code=$(if($errors.Count){$errors[0].Exception.Message}elseif($inner.Message){$inner.Message}else{'extra_failed'})
            if ($script:windowState.extraTarget -eq 'lab') { $script:windowState.ultimate.LabOutput.Text=Power-Message $code }
            # AUDIT: U19-EXT - an extension step that failed clears what was waiting for it.
            if ($script:windowState.extraTarget -eq 'ext') { $script:windowState.ultimate.ExtOutput.Text=Power-Message $code; $script:windowState.ultimate.ExtNext=''; $script:windowState.ultimate.ExtApplying=$null }
            $script:windowState.planMessage=$code
            if ($script:windowState.extraTarget -eq 'smart') { $script:windowState.smartMessage=$code }
            $script:windowState.ui.SystemStatus.Text=Power-Message $code
            if($script:windowState.extraTarget -eq 'profile') { $script:windowState.ui.PlanText.Text=Power-Message $code }
            if($script:windowState.extraTarget -eq 'guarded') { $script:windowState.ui.GuardedOutput.Text=Power-Message $code }
            if($script:windowState.extraTarget -eq 'power') { $script:windowState.ui.suiteOut_power.Text=Power-Message $code }
            if($script:windowState.extraTarget -eq 'dns') { $script:windowState.ui.DnsStatus.Text=Power-Message $code; $script:windowState.dnsPlan=$null } # AUDIT: NF-03
        }finally{
            $script:windowState.extraWorker.Dispose()
            $script:windowState.extraWorker=$null
            Render-PowerPlan
            Render-Smart
        }
        if ($continueReview) { Confirm-ProfileExecution $script:windowState.extraTarget }
        if ($continueDns) { Confirm-DnsFastest }
        if ($continueDrift) { Confirm-Drift }
        if ($continueExt) { Resume-UExtension }
        if ($script:windowState.measureRollback) {
            # AUDIT: F-01 - after "harmed" the user is asked; the undo is the normal Recovery rollback.
            $sessionId=$script:windowState.measureRollback
            $script:windowState.measureRollback=$null
            if ((Test-HostExecution) -and (Request-Wtp20Word $script:windowState.t.measureRollbackHead ($script:windowState.t.measureRollbackQuestion -f $sessionId))) {
                Start-Extra 'guarded' @{Operation='rollback';Data=@{Id=$sessionId;ActionId=''}} 'guarded'
            }
        }
    }
    if ($script:windowState.ui['reloadHistory'] -and $idle -and !$script:windowState.pageReads.ContainsKey('recovery')) {
        $script:windowState.ui['reloadHistory']=$false
        $script:windowState.ui.events.IsEnabled=$true
        Start-RcHistory
    }
    foreach ($page in @($script:windowState.pageReads.Keys)) {
        $pending=$script:windowState.pageReads[$page]
        if (!$pending.Async.IsCompleted) { continue }
        $result=$null
        try {
            $rows=$pending.Reader.EndInvoke($pending.Async)
            if (!$pending.Reader.HadErrors -and $rows.Count -eq 1) { $result=$rows[0] }
        } catch { $result=$null }
        finally {
            $pending.Reader.Dispose()
            $script:windowState.pageReads.Remove($page)
        }
        Show-PageReadResult $page $result
    }
})
$timer.Start()
function Start-SmartOptimize {
    Show-Page 'smart'
    if (!$script:windowState.ui.Analyze.IsEnabled -or $script:windowState.extraWorker) { return }
    $script:windowState.smartChoice=$null
    $script:windowState.profileReviews.Remove('smart')
    $script:windowState.reviewPlan=$null
    $script:windowState.planMessage='analysis-running'
    $script:windowState.smartMessage='analysis-running'
    Render-Smart
    $script:windowState.ui.Analyze.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
}
$planButton.Add_Click({Start-SmartOptimize})
$prepareButton.Add_Click({
    if(!$script:windowState.chosenProfile){ $script:windowState.ui.PlanText.Text=$script:windowState.t.profileNone; return }
    Start-Extra 'preview' $script:windowState.chosenProfile 'profile'
})
$smartPreview.Add_Click({
    if(!$script:windowState.smartChoice){ return }
    Start-Extra 'preview' $script:windowState.smartChoice.Profile 'smart'
})
$smartApply.Add_Click({
    if ($script:windowState.ui.SmartApply.IsEnabled) { Confirm-ProfileExecution 'smart' }
})
$specButton.Add_Click({ $script:windowState.ui.SpecText.Text=$script:windowState.t.specBusy; Start-Extra 'spec' '' 'system' })
$debloatPreview.Add_Click({ Start-Extra 'preview' 'ultra-debloat' 'system' })
foreach($radio in @($safeRadio,$balancedRadio,$advancedRadio)){
    $radio.Add_Checked({if(!$script:windowState.powerWorker -and $script:windowState.snapshot){Review-SmartPlan}})
}
$includeAction.Add_Checked({Update-PowerControls})
$includeAction.Add_Unchecked({Update-PowerControls})
$saveButton.Add_Click({
    try{
        if(!$script:windowState.snapshot){return}
        Write-Wtp20Json (Join-Path $stateRoot ('analysis-'+$script:windowState.snapshot.Id+'.json')) $script:windowState.snapshot
        $script:windowState.ui.Reports.Text=Report-Text
        $script:windowState.ui.Sentence.Text=$script:windowState.t.saved
    }catch{$script:windowState.ui.Sentence.Text=$script:windowState.t.error}
})
$powerUse.Add_Click({Use-ChosenPlan})
$dashUse.Add_Click({Use-ChosenPlan})
$powerJournal.Add_Click({
    if (!$script:windowState.ui.PowerJournal.IsEnabled) { return }
    try{
        Save-Wtp20Journal -Plan $script:windowState.reviewPlan -Consent granted -Directory $previewRoot -ExcludeActions | Out-Null
        $script:windowState.planMessage='preview-saved'
        Refresh-Journal
    }catch{$script:windowState.planMessage='preview-failed'}
    Render-PowerPlan
})
$journalButton.Add_Click({
    if (!$script:windowState.ui.JournalSave.IsEnabled) { return }
    try{
        Save-Wtp20Journal -Plan $script:windowState.reviewPlan -Consent granted -Directory $previewRoot -ExcludeActions:(!$script:windowState.ui.IncludeAction.IsChecked) | Out-Null
        $script:windowState.planMessage='preview-saved'
        Refresh-Journal
    }catch{$script:windowState.planMessage='preview-failed'}
    Render-PowerPlan
})
$plansToggle.Add_Click({
    $open=$script:windowState.ui.DashPlans.Visibility -ne 'Visible'
    $script:windowState.ui.DashPlans.Visibility=$(if($open){'Visible'}else{'Collapsed'})
    $script:windowState.ui.DashUse.Visibility=$script:windowState.ui.DashPlans.Visibility
    $script:windowState.ui.PlansToggle.Content=$(if($open){$script:windowState.t.plansHide}else{$script:windowState.t.plansShow})
    if($open){Refresh-PowerPlans}
})
$dnsButton.Add_Click({
    if($script:windowState.dnsWorker){return}
    $script:windowState.ui.DnsButton.IsEnabled=$false
    $script:windowState.ui.DnsStatus.Text=$script:windowState.t.dnsRunning
    $script:windowState.dnsWorker=New-Wtp20WindowWorker
    [void]$script:windowState.dnsWorker.AddScript('Get-Wtp20DnsComparison')
    $script:windowState.dnsAsync=$script:windowState.dnsWorker.BeginInvoke()
})
$gameRefresh.Add_Click({Refresh-Games})
$languageButton.Add_Click({$script:windowState.lang=$(if($script:windowState.lang -eq 'pl-PL'){'en-US'}else{'pl-PL'});Refresh-Texts;try{Save-Settings}catch{$script:windowState.ui.Sentence.Text=$script:windowState.t.error}})
function Set-Wtp20ThemeChoice {
    $script:windowState.theme=if ($script:windowState.theme -eq 'dark') {'light'} else {'dark'}
    Refresh-Theme -Animate
    try { Save-Settings } catch { $script:windowState.ui.Sentence.Text=$script:windowState.t.error }
}
$themeButton.Add_Click({Set-Wtp20ThemeChoice})
$w.Add_Closing({
    param($sender,$eventArgs)
    if ($script:windowState.closeConfirmed) { return }
    if ($script:windowState.powerWorker -or $script:windowState.flowWorker -or $script:windowState.suiteWorker -or $script:windowState.extraWorker) {
        if ($SelfTest) { $eventArgs.Cancel=$true; return }
        # AUDIT: P0-10 - a busy or hung operation no longer traps the window: one warning, then close.
        $answer=Show-RcMessage ([string]$script:windowState.t.closeBusyQuestion) ([string]$script:windowState.t.title) 'YesNo'
        if ($answer -ne 'Yes') {
            $eventArgs.Cancel=$true
            $script:windowState.ui.PlanStatus.Text=$script:windowState.t.flowBusy
            $script:windowState.ui.RecoveryStatus.Text=$script:windowState.ui.PlanStatus.Text
            return
        }
        $script:windowState.closeConfirmed=$true
        # AUDIT: P0-10 Z-13 - Start.ps1 ends the process even if a worker thread stays blocked in a tool call.
        $global:WTP20CloseWhileBusy=$true
        return
    }
    # AUDIT: P0-07 - an open game session is never left behind without a choice.
    if (!$SelfTest -and $script:windowState.gameSession -and $script:windowState.gameSession.PSObject.Properties['State'] -and $script:windowState.gameSession.State -eq 'open') {
        $answer=Show-RcMessage ([string]$script:windowState.t.gameCloseQuestion) ([string]$script:windowState.t.title) 'YesNoCancel'
        if ($answer -eq 'Yes') {
            $eventArgs.Cancel=$true
            $script:windowState.closeAfterGameStop=$true
            Start-Flow 'game' 'game-stop' @{OnProcessExit=$false;JournalPath=''} -Consent -AllowHost
        } elseif ($answer -ne 'No') { $eventArgs.Cancel=$true }
    } elseif (!$SelfTest -and $script:windowState.autoGame) {
        # AUDIT: F-03 - an automatic game session is undone before the window closes; "No" leaves it
        # to the 6-hour task and to the recovery bar at the next start.
        $answer=Show-RcMessage ([string]$script:windowState.t.gameCloseQuestion) ([string]$script:windowState.t.title) 'YesNoCancel'
        if ($answer -eq 'Yes') {
            $eventArgs.Cancel=$true
            $script:windowState.closeAfterGameStop=$true
            Start-Flow 'game' 'game-auto-stop' @{JournalPath=$script:windowState.autoGame.JournalPath;TaskName=$script:windowState.autoGame.TaskName} -Consent -AllowHost
        } elseif ($answer -ne 'No') { $eventArgs.Cancel=$true }
    }
})
$w.Add_Closed({
    $timer.Stop()
    $script:windowState.monitorTimer.Stop()
    Stop-Wtp20Live
    Stop-Wtp20BackgroundMonitor
    # AUDIT: P0-10 - ask running operations to stop without waiting for them.
    # A synchronous Stop() waited for a worker blocked in a long call, so the window could hang
    # after it disappeared; the process ends right after this handler anyway.
    foreach ($busy in @($script:windowState.flowWorker,$script:windowState.powerWorker,$script:windowState.extraWorker,$script:windowState.worker,$script:windowState.suiteWorker,$script:windowState.dnsWorker)) {
        if ($busy) { try { [void]$busy.BeginStop($null,$null) } catch { $null=$_ } }
    }
    foreach ($pending in $script:windowState.pageReads.Values) { [void]$pending.Reader.BeginStop($null,$null) }
    try { [void]$script:windowState.operationPool.BeginClose($null,$null) } catch { $null=$_ }
})

. (Join-Path $PSScriptRoot 'ConfirmationUi.ps1')
. (Join-Path $PSScriptRoot 'SuiteUi.ps1')
. (Join-Path $PSScriptRoot 'ToolsUi.ps1')
. (Join-Path $PSScriptRoot 'ManagementUi.ps1')
. (Join-Path $PSScriptRoot 'LiveUi.ps1')
Install-Wtp20SuiteUi
Install-Wtp20ToolsUi
Install-Wtp20ManagementUi
Install-Wtp20LiveUi
. (Join-Path $PSScriptRoot 'UltimateUi.ps1')
Install-ULab
. (Join-Path $PSScriptRoot 'RuleUi.ps1')
Install-URules
. (Join-Path $PSScriptRoot 'ExtensionUi.ps1')
Install-UExtensions
Refresh-Texts
Show-Page 'dashboard'
