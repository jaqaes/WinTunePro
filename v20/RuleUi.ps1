# AUDIT: U18-RULES - rule wizard on the Automation page. The rule tick runs in its own pooled worker,
# so the other buttons of the window stay usable while rules are on.
function Get-URuleSourceName([string]$Source) {
    switch ($Source) { 'ac' { $script:windowState.t.uSrcAc } 'battery' { $script:windowState.t.uSrcBattery } default { $script:windowState.t.uSrcAny } }
}
function Format-URule($Item) {
    $u=$script:windowState.ultimate
    $app=if ($Item.App) { [IO.Path]::GetFileName($Item.App) } else { '*' }
    $names=@($script:windowState.t.uDayNames.Split(','))
    $days=if ($Item.Days -eq '1234567') { $script:windowState.t.uEveryDay } else { (@($Item.Days.ToCharArray() | ForEach-Object { $names[[int][string]$_-1] }) -join ' ') }
    $hours=if ($Item.Start -eq $Item.End) { $script:windowState.t.uAllDay } else { $Item.Start+'–'+$Item.End }
    $plan=@($u.Plans | Where-Object Guid -eq $Item.Plan | ForEach-Object Name) | Select-Object -First 1
    if (!$plan) { $plan=$Item.Plan }
    '{0} · {1} · {2} · {3} · CPU/GPU/RAM ≥ {4}/{5}/{6}% · P{7} → {8}' -f $app,$days,$hours,(Get-URuleSourceName $Item.Source),$Item.Cpu,$Item.Gpu,$Item.Ram,$Item.Priority,$plan
}
function Update-URuleButtons {
    $u=$script:windowState.ultimate
    $running=[bool]@($u.Approved).Count
    foreach ($key in @('uSaveRule','uRemoveRule','uRunRules','uGetPlans','uBrowse')) { $u.Labels[$key].IsEnabled=!$running }
}
function Update-URules {
    $u=$script:windowState.ultimate
    $u.Rules=@(Get-WtpRules)
    $u.uSaved.ItemsSource=@($u.Rules | ForEach-Object { Format-URule $_ })
    if ($u.Rules.Count) { $u.uSaved.SelectedIndex=0 }
    $state=Get-WtpRuleState
    # AUDIT: U18-RULES - emergency recovery: a plan change left by a closed or crashed window is named here.
    if ($state.Tx -and !@($u.Approved).Count) { $u.RuleOutput.Text=($script:windowState.t.uLeftOver -f $state.Tx) }
    Update-URuleButtons
}
function Show-URuleResult($Result) {
    $u=$script:windowState.ultimate
    $code=[string]$Result.Code
    $line=(Get-Date).ToString('HH:mm:ss')+' · '+(Power-Message $code)
    if ($Result.Id) { $line+=' · '+(@($u.Rules | Where-Object Id -eq $Result.Id | ForEach-Object { Format-URule $_ }) + @($Result.Id))[0] }
    if ($u.RuleStopping) {
        $u.Approved=@(); $u.PendingStop=$false; $u.RuleStopping=$false
        $line+=[Environment]::NewLine+$script:windowState.t.uStopped
    }
    $u.RuleOutput.Text=$line
    Update-URuleButtons
    if ($u.PendingStop) { Start-URuleTick $true }
}
function Stop-URuleAfterError([string]$Code) {
    $u=$script:windowState.ultimate
    $message=Power-Message $Code
    if ($Code -eq 'power_transaction_busy' -and !$u.RuleStopping -and !$u.PendingStop) {
        # Another operation holds the lock: the next tick tries again.
        $u.RuleOutput.Text=(Get-Date).ToString('HH:mm:ss')+' · '+$message
        return
    }
    $u.RuleTimer.Stop()
    $u.Approved=@(); $u.PendingStop=$false; $u.RuleStopping=$false
    $u.RuleOutput.Text=$message+[Environment]::NewLine+$script:windowState.t.uHalted
    Update-URuleButtons
}
function Start-URuleTick([bool]$Stop) {
    $u=$script:windowState.ultimate
    if ($Stop) { $u.PendingStop=$true; $u.RuleTimer.Stop() }
    if ($u.RuleWorker) { return }
    $stopNow=[bool]$u.PendingStop -or !(Test-HostExecution)
    if ($stopNow) { $u.RuleTimer.Stop(); $u.PendingStop=$false }
    $u.RuleStopping=$stopNow
    $u.RuleWorker=New-Wtp20WindowWorker
    try {
        [void]$u.RuleWorker.AddScript({
            param($Rules,$StopNow,$Lab,$AllowHost)
            $ErrorActionPreference='Stop'
            Invoke-WtpRuleTick -Rules @($Rules) -Stop:$StopNow -Consent -HostConsent:$AllowHost -PowerLab:$Lab
        }.ToString()).AddArgument(@($u.Approved)).AddArgument($stopNow).AddArgument([bool]$PowerLab).AddArgument([bool]$script:windowState.hostChanges)
        $u.RuleAsync=$u.RuleWorker.BeginInvoke()
        $u.RulePoll.Start()
    } catch {
        $u.RuleWorker.Dispose(); $u.RuleWorker=$null
        Stop-URuleAfterError 'extra_failed'
    }
}
function Complete-URuleTick {
    $u=$script:windowState.ultimate
    if (!$u.RuleWorker -or !$u.RuleAsync.IsCompleted) { return }
    $u.RulePoll.Stop()
    $code=$null; $result=$null
    try {
        $rows=$u.RuleWorker.EndInvoke($u.RuleAsync)
        if ($u.RuleWorker.HadErrors -or @($rows).Count -ne 1) { throw 'extra_failed' }
        $result=$rows[0]
    } catch {
        $errors=$u.RuleWorker.Streams.Error
        if ($errors.Count) { $code=$errors[0].Exception.Message }
        else { $ex=$_.Exception; while ($ex.InnerException) { $ex=$ex.InnerException }; $code=$ex.Message }
    } finally { $u.RuleWorker.Dispose(); $u.RuleWorker=$null }
    if ($code) { Stop-URuleAfterError $code } else { Show-URuleResult $result }
}
function Stop-URulesOnClose {
    # AUDIT: U18-RULES - consent ends with the window: the plan from before the rule comes back.
    $u=$script:windowState.ultimate
    if (!$u -or !$u.Contains('RuleTimer')) { return }
    $u.RuleTimer.Stop()
    try { $tx=(Get-WtpRuleState).Tx } catch { $tx='' }
    if (!$tx) { return }
    try {
        $result=Invoke-WtpRuleTick -Rules @() -Stop -Consent -HostConsent:([bool]$script:windowState.hostChanges) -PowerLab:([bool]$PowerLab)
        if ($result.Code -notin @('uRestored','uCleared','uIdle')) { throw 'uInspect' }
    } catch {
        [void](Show-RcMessage ((Power-Message $_.Exception.Message)+[Environment]::NewLine+($script:windowState.t.uLeftOver -f $tx)) $script:windowState.t.uRules)
    }
}
function Read-URuleForm {
    $u=$script:windowState.ultimate
    if (!$u.Plans.Count -or $u.uPlan.SelectedIndex -lt 0) { throw 'uNeedPlans' }
    $days=-join @(for ($i=0; $i -lt 7; $i++) { if ($u.DayChecks[$i].IsChecked) { [string]($i+1) } })
    $rule=[pscustomobject]@{Id=[guid]::NewGuid().ToString('N');App=$u.uApp.Text.Trim();Source=@('any','ac','battery')[[Math]::Max(0,$u.uSource.SelectedIndex)]
        Days=$days;Start=$u.uStart.Text.Trim();End=$u.uEnd.Text.Trim();Cpu=$u.uLoadCpu.Text.Trim();Gpu=$u.uLoadGpu.Text.Trim();Ram=$u.uLoadRam.Text.Trim()
        Priority=$u.uPriority.Text.Trim();Plan=$u.Plans[$u.uPlan.SelectedIndex].Guid}
    Assert-WtpRule $rule
    return $rule
}
function Install-URules {
    $u=$script:windowState.ultimate
    $u.PendingStop=$false; $u.RuleStopping=$false; $u.Approved=@(); $u.Rules=@(); $u.Plans=@(); $u.RuleWorker=$null; $u.RuleAsync=$null
    $p=New-UGroup 'suiteAutomation' 'uRules' 'uRuleHelp'
    Add-UInput $p 'uApp' ''
    Add-UButton $p 'uBrowse' {
        $picker=New-Object Microsoft.Win32.OpenFileDialog
        $picker.Filter='Windows|*.exe'
        if ($picker.ShowDialog($w)) { $script:windowState.ultimate.uApp.Text=$picker.FileName }
    }
    Add-UInput $p 'uSource' '' @('any','ac','battery')
    $label=New-Text Text 14 SemiBold
    $label.Margin=Thick 0 6 0 2
    $u.Labels['uDays']=$label
    [void]$p.Children.Add($label)
    $row=New-Object Windows.Controls.WrapPanel
    [Windows.Automation.AutomationProperties]::SetLabeledBy($row,$label)
    $u.DayChecks=@(for ($i=1; $i -le 7; $i++) {
        $check=New-Object Windows.Controls.CheckBox
        $check.IsChecked=$true
        $check.Margin=Thick 0 2 12 2
        Add-Role Text $check | Out-Null
        $u.Labels['uDay'+$i]=$check
        [void]$row.Children.Add($check)
        $check
    })
    [void]$p.Children.Add($row)
    Add-UInput $p 'uStart' '00:00'
    Add-UInput $p 'uEnd' '00:00'
    Add-UInput $p 'uLoadCpu' '0'
    Add-UInput $p 'uLoadGpu' '0'
    Add-UInput $p 'uLoadRam' '0'
    Add-UInput $p 'uPriority' '50'
    Add-UInput $p 'uPlan' '' @('—')
    Add-UButton $p 'uGetPlans' {
        $u=$script:windowState.ultimate
        try {
            $u.Plans=@(Get-Wtp20PowerPlans)
            $u.uPlan.ItemsSource=@($u.Plans | ForEach-Object { $_.Name+' · '+$_.Guid })
            $u.uPlan.SelectedIndex=0
            Update-URules
        } catch { $u.RuleOutput.Text=Power-Message $_.Exception.Message }
    }
    Add-UButton $p 'uSaveRule' {
        $u=$script:windowState.ultimate
        try {
            if (@($u.Approved).Count) { throw 'uMustStop' }
            $rule=Read-URuleForm
            $all=@($u.Rules)+@($rule)
            $clash=@(Get-WtpRuleConflicts $all | Where-Object { $_.First -eq $rule.Id -or $_.Second -eq $rule.Id })
            if ($clash.Count) {
                $other=@($clash | ForEach-Object { if ($_.First -eq $rule.Id) { $_.Second } else { $_.First } })
                $names=@($u.Rules | Where-Object Id -in $other | ForEach-Object { Format-URule $_ })
                $u.RuleOutput.Text=(Power-Message 'uConflictSave')+[Environment]::NewLine+($names -join [Environment]::NewLine)
                return
            }
            Save-WtpRules $all
            Update-URules
            $u.RuleOutput.Text=$script:windowState.t.uStored
        } catch { $u.RuleOutput.Text=Power-Message $_.Exception.Message }
    }
    Add-UInput $p 'uSaved' '' @('—')
    $buttons=New-Object Windows.Controls.WrapPanel
    [void]$p.Children.Add($buttons)
    Add-UButton $buttons 'uRemoveRule' {
        $u=$script:windowState.ultimate
        try {
            if (@($u.Approved).Count) { throw 'uMustStop' }
            if ($u.uSaved.SelectedIndex -lt 0 -or !$u.Rules.Count) { throw 'uNoRules' }
            $item=$u.Rules[$u.uSaved.SelectedIndex]
            if ((Show-RcMessage ($script:windowState.t.uRemoveAsk+[Environment]::NewLine+(Format-URule $item)) $script:windowState.t.uRules 'YesNo') -ne 'Yes') { return }
            Save-WtpRules @($u.Rules | Where-Object Id -ne $item.Id)
            Update-URules
        } catch { $u.RuleOutput.Text=Power-Message $_.Exception.Message }
    }
    Add-UButton $buttons 'uRunRules' {
        $u=$script:windowState.ultimate
        try {
            if (@($u.Approved).Count) { throw 'uMustStop' }
            if (!(Test-HostExecution)) { throw 'uEnable' }
            Update-URules
            $state=Get-WtpRuleState
            # AUDIT: A05 - an intent without a journal entry never changed the plan; the next run clears it.
            if ($state.Tx -and @(Get-Wtp20PowerTransactions | Where-Object Id -eq $state.Tx).Count) { throw 'uInspect' }
            if (!$u.Rules.Count) { throw 'uNoRules' }
            $items=@($u.Rules | ForEach-Object { [pscustomobject]@{Id=$_.Id;Selected=$false;Title=(Format-URule $_)} })
            # AUDIT: U18-RULES - informed consent: the user ticks each rule and types the word; nothing runs without it.
            $decision=Show-Wtp20DecisionDialog -Title $script:windowState.t.uRules -Message $script:windowState.t.uApprove -Word 'YES' -Items $items
            if (!$decision.Accepted -or !$decision.Selected.Count) { return }
            $u.Approved=@($u.Rules | Where-Object Id -in $decision.Selected)
            $u.PendingStop=$false
            Update-URuleButtons
            $u.RuleOutput.Text=$script:windowState.t.uStarted
            $u.RuleTimer.Start()
            Start-URuleTick $false
        } catch { $u.RuleOutput.Text=Power-Message $_.Exception.Message }
    }
    Add-UButton $buttons 'uStopRules' {
        $u=$script:windowState.ultimate
        if (!@($u.Approved).Count -and (Show-RcMessage $script:windowState.t.uStopAsk $script:windowState.t.uRules 'YesNo') -ne 'Yes') { return }
        Start-URuleTick $true
    }
    Add-UButton $buttons 'uRuleHistory' {
        $u=$script:windowState.ultimate
        try {
            $lines=@(foreach ($row in @((Get-WtpRuleState).Events | Select-Object -Last 50)) {
                $code=[string]$row.Code
                $name=@($u.Rules | Where-Object Id -eq $row.Rule | ForEach-Object { Format-URule $_ }) + @($row.Rule)
                ([string]$row.Time)+' · '+(Power-Message $code)+' · '+$name[0]+' · '+$row.Transaction
            })
            [array]::Reverse($lines)
            $u.RuleOutput.Text=if ($lines.Count) { $lines -join [Environment]::NewLine } else { $script:windowState.t.uEmpty }
        } catch { $u.RuleOutput.Text=$script:windowState.t.uUnreadable }
    }
    Add-UOutput $p 'RuleOutput'
    $u.RuleTimer=New-Object Windows.Threading.DispatcherTimer
    $u.RuleTimer.Interval=[TimeSpan]::FromSeconds(15)
    $u.RuleTimer.Add_Tick({ Start-URuleTick $false })
    $u.RulePoll=New-Object Windows.Threading.DispatcherTimer
    $u.RulePoll.Interval=[TimeSpan]::FromMilliseconds(250)
    $u.RulePoll.Add_Tick({ Complete-URuleTick })
    $w.Add_Closing({
        param($sender,$eventArgs)
        if (!$eventArgs.Cancel -and !$SelfTest) { Stop-URulesOnClose }
    })
    try { Update-URules } catch { $u.RuleOutput.Text=$script:windowState.t.uUnreadable }
}
