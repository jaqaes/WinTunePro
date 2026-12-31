# Window part: the power plan buttons, the one-click plan switch and the Undo / Keep operations.
# AUDIT: MIG-11 RC2-08 - dot-sourced by App.ps1 before App.Actions.ps1; it only defines functions,
# so the order of the other parts does not change what runs at load time.
function Use-ChosenPlan {
    if (!$script:windowState.chosenPlan -or $script:windowState.powerWorker -or $script:windowState.worker -or $script:windowState.flowWorker -or $script:windowState.suiteWorker) { return }
    $script:windowState.reviewPlan=$null
    $script:windowState.planMessage=$null
    try { $script:windowState.reviewPlan=New-Wtp20ManualPowerPlan -Guid $script:windowState.chosenPlan }
    catch { $script:windowState.planMessage=$_.Exception.Message }
    $script:windowState.ui.IncludeAction.IsChecked=$true
    Render-PowerPlan
    if ((Test-HostExecution) -and $script:windowState.reviewPlan) {
        $prompt=$script:windowState.t.powerApplyConfirm -f (Power-Transition $script:windowState.reviewPlan.Actions[0])
        if (Request-Wtp20Word $script:windowState.t.powerApply $prompt) {
            Start-PowerOperation 'apply' $script:windowState.reviewPlan
        }
    } else {
        $script:windowState.planMessage='lab-disabled'
    }
    Render-PowerPlan
}
function Refresh-PowerPlans {
    Remove-Wtp20RoleElements $script:windowState.ui.PowerList  # AUDIT: RC3-32 (P1-13) - old rows leave the theme lists.
    $script:windowState.ui.PowerList.Children.Clear()
    Remove-Wtp20RoleElements $script:windowState.ui.DashPlans  # AUDIT: RC3-32 (P1-13) - old rows leave the theme lists.
    $script:windowState.ui.DashPlans.Children.Clear()
    $script:windowState.ui.PowerBody.Text=$script:windowState.t.powerPick
    try{$script:windowState.powerPlans=@(Get-Wtp20PowerPlans)}catch{
        $script:windowState.powerPlans=@()
        $script:windowState.ui.PowerValue.Text=$script:windowState.t.missing
        $script:windowState.ui.PowerGuid.Text=$script:windowState.t.powerFail
        Paint-Power
        return
    }
    $active=$script:windowState.powerPlans | Where-Object Active
    $script:windowState.ui.PowerValue.Text=$active.Name
    $script:windowState.ui.Cards.power.Value.Text=$active.Name
    $script:windowState.ui.PowerGuid.Text=($script:windowState.t.guidLabel+': '+$active.Guid)
    if ($script:windowState.chosenPlan -notin $script:windowState.powerPlans.Guid) { $script:windowState.chosenPlan=$active.Guid }
    foreach($plan in @($script:windowState.powerPlans)){
        $captured=[string]$plan.Guid
        $label=$plan.Name
        if (@($script:windowState.powerPlans | Where-Object Name -eq $plan.Name).Count -gt 1) { $label+=' ('+$captured+')' }
        if ($plan.Active) { $label+=' - '+$script:windowState.t.powerActive } elseif (Test-DirectSwitch) { $label='→ '+$label }
        foreach($panel in @($script:windowState.ui.PowerList,$script:windowState.ui.DashPlans)){
            $button=New-Button
            $button.Margin=(Thick 0 4 0 4)
            $button.HorizontalContentAlignment='Left'
            $button.Tag=$captured
            $button.Content=$label
            $button.ToolTip=$captured
            $button.Add_Click({
                param($sender,$eventArgs)
                $script:windowState.chosenPlan=[string]$sender.Tag
                Paint-Power
                if ((Test-DirectSwitch) -and @($script:windowState.powerPlans | Where-Object { $_.Guid -eq $sender.Tag -and !$_.Active }).Count) {
                    Start-PowerOperation 'switch' ([string]$sender.Tag)
                }
            })
            [void]$panel.Children.Add($button)
        }
    }
    Paint-Power
}
function Test-DirectSwitch {
    return (!$PowerLab -and !$SelfTest -and !$StartupTest -and !$TestOutput -and !$script:windowState.domainReadOnly)
}
function Update-RcSnapshotPower {
    # AUDIT: RC2-08 - after a plan switch only the three plan readings of the analysis change, to the
    # plan list just read for the buttons; without a readable active plan the analysis is dropped.
    $snapshot=$script:windowState.snapshot
    if (!$snapshot) { return }
    $plans=@($script:windowState.powerPlans)
    $active=@($plans | Where-Object Active | Select-Object -First 1)
    if (!$active.Count) { $script:windowState.snapshot=$null; return }
    foreach ($row in @($snapshot.Measurements)) {
        switch ([string]$row.Id) {
            'power' { $row.Value=$active[0].Guid; $row.Status='measured' }
            'powerName' { $row.Value=$active[0].Name; $row.Status='measured' }
            'powerPlans' { $row.Value=$plans; $row.Status='measured' }
        }
    }
}
function Paint-Power {
    $direct=Test-DirectSwitch
    $visibility=if ($direct) { 'Collapsed' } else { 'Visible' }
    $script:windowState.ui.PowerUse.Visibility=$visibility
    $script:windowState.ui.DashUse.Visibility=if ($direct) { 'Collapsed' } else { $script:windowState.ui.DashPlans.Visibility }
    $script:windowState.ui.PowerJournal.Visibility=$visibility
    $script:windowState.ui.PowerBody.Text=if ($script:windowState.domainReadOnly) { $script:windowState.t.domainReadOnly } elseif ($direct) { $script:windowState.t.fastPower } else { $script:windowState.t.powerPick }
    if ($script:windowState.recoveryRecord) {
        $key=if ($script:windowState.recoveryRecord.State -eq 'committed') { 'lastPlan' } else { 'pendingPlan' }
        $script:windowState.ui.PowerBody.Text+=' '+($script:windowState.t.$key -f $script:windowState.recoveryRecord.BeforeName)
    }
    $selection=$script:windowState.powerPlans | Where-Object Guid -eq $script:windowState.chosenPlan
    $canPreview=[bool]($selection -and !$selection.Active -and !$script:windowState.powerWorker -and !$script:windowState.worker -and !$script:windowState.flowWorker)
    $label=if (Test-HostExecution) {$script:windowState.t.powerDirect} else {$script:windowState.t.powerPreview}
    $script:windowState.ui.PowerUse.Content=$label
    $script:windowState.ui.DashUse.Content=$label
    $script:windowState.ui.PowerUse.IsEnabled=$canPreview -and !$script:windowState.domainReadOnly
    $script:windowState.ui.DashUse.IsEnabled=$script:windowState.ui.PowerUse.IsEnabled
    foreach($panel in @($script:windowState.ui.PowerList,$script:windowState.ui.DashPlans)){
        foreach($button in @($panel.Children)){
            $button.IsEnabled=!($script:windowState.powerWorker -or $script:windowState.worker -or $script:windowState.flowWorker -or $script:windowState.suiteWorker -or $script:windowState.extraWorker)
            $on=[string]$button.Tag -eq [string]$script:windowState.chosenPlan
            $button.Background=$(if($on){$script:windowState.brush.Sage}else{$script:windowState.brush.Raised})
            $button.Foreground=$(if($on){$script:windowState.brush.OnSage}else{$script:windowState.brush.Text})
            $button.BorderBrush=$script:windowState.brush.Line
        }
    }
}
function Start-PowerOperation([string]$Operation,$Argument) {
    if ($script:windowState.powerWorker -or $script:windowState.flowWorker -or $script:windowState.worker -or $script:windowState.suiteWorker -or $script:windowState.extraWorker) { return }
    $direct=(Test-DirectSwitch) -and $Operation -in @('switch','undo','keep')
    if (($Operation -eq 'switch' -and !$direct) -or (!$direct -and !(Test-HostExecution))) { return }
    $script:windowState.powerWorker=New-Wtp20WindowWorker
    try {
        [void]$script:windowState.powerWorker.AddScript({
            param($Operation,$Argument,$Lab,$AllowHost)
            $ErrorActionPreference='Stop'
            if ($Operation -eq 'switch') { Switch-Wtp20ManualPlan -Guid $Argument -Consent; return }
            Invoke-Wtp20GuardedOperation -Operation 'power-transition' -Argument @{Operation=$Operation;Data=$Argument} -PowerLab:$Lab -HostConsent:$AllowHost -Consent
        }.ToString()).AddArgument($Operation).AddArgument($Argument).AddArgument($PowerLab.IsPresent).AddArgument([bool]($direct -or $script:windowState.hostChanges))
        $script:windowState.powerAsync=$script:windowState.powerWorker.BeginInvoke()
        $script:windowState.planMessage='power-processing'
        $script:windowState.recoveryError='power-processing'
    } catch {
        $script:windowState.powerWorker.Dispose()
        $script:windowState.powerWorker=$null
        $script:windowState.planMessage=$_.Exception.Message
        $script:windowState.recoveryError=$script:windowState.planMessage
    }
    Render-PowerPlan
    Refresh-Journal
}
