
function Add-Wtp20ManagementButton($Panel,[string]$Label,[string]$Id,[scriptblock]$Handler) {
    $button=New-Button
    $button.Margin=(Thick 0 8 8 0)
    $button.Tag=$Id
    Add-Role Raised $button | Out-Null
    Add-SuiteLabel $Label $button
    $button.Add_Click($Handler)
    [void]$Panel.Children.Add($button)
}

function Select-Wtp20Folder([string]$Prompt) {
    $dialog=[Windows.Forms.FolderBrowserDialog]::new()
    try {
        $dialog.Description=$Prompt
        if ($dialog.ShowDialog() -eq 'OK') { return $dialog.SelectedPath }
    } finally { $dialog.Dispose() }
}

function Request-Wtp20CustomPowerPlan {
    if (!$script:windowState.powerPlans.Count) { throw 'power_no_source' }
    # AUDIT: P1-05b - every field shows its unit and what the numbers mean, and values are checked
    # while typing against the ranges the engine enforces (Get-Wtp20PowerPresetLimits).
    $limits=Get-Wtp20PowerPresetLimits
    $model=@{
        Source=[Windows.Controls.ComboBox]::new()
        Name=[Windows.Controls.TextBox]::new()
        Ac=@()
        Dc=@()
        Problems=[Windows.Controls.TextBlock]::new()
    }
    $model.Source.DisplayMemberPath='Name'
    $model.Source.ItemsSource=$script:windowState.powerPlans
    $model.Source.SelectedItem=$script:windowState.powerPlans | Where-Object Guid -eq $script:windowState.chosenPlan | Select-Object -First 1
    if (!$model.Source.SelectedItem) { $model.Source.SelectedIndex=0 }
    $model.Name.MaxLength=64
    $model.Name.Text='WinTunePro'
    $model.Problems.TextWrapping='Wrap'
    $model.Problems.Margin=[Windows.Thickness]::new(0,8,0,0)
    $model.Problems.Foreground=[Windows.Media.Brushes]::Firebrick
    $labels=$script:windowState.t
    # Pure check: uses only its arguments, so it also runs from the dialog's event closures.
    $validate={
        param($Model,$Limits,$Labels)
        $problems=New-Object System.Collections.Generic.List[string]
        if ($Model.Name.Text.Trim() -notmatch '^[^"\p{C}]{1,64}$') { [void]$problems.Add([string]$Labels.powerCustomNameRule) }
        foreach ($source in @('Ac','Dc')) {
            $values=@{}
            for ($i=0;$i -lt @($Model[$source]).Count;$i++) {
                $box=$Model[$source][$i]
                $text=[string]$box.Text
                $ok=$text -match '^[0-9]{1,5}$' -and [long]$text -ge $Limits.Min[$i] -and [long]$text -le $Limits.Max[$i]
                $box.ClearValue([Windows.Controls.Control]::BorderBrushProperty)
                if ($ok) { $values[$i]=[long]$text }
                else {
                    $box.BorderBrush=[Windows.Media.Brushes]::Firebrick
                    [void]$problems.Add(([string]$Labels.powerCustomRange -f [string]$Labels.powerSettingNames[$i],$source.ToUpperInvariant(),$Limits.Min[$i],$Limits.Max[$i]))
                }
            }
            if ($values.ContainsKey(0) -and $values.ContainsKey(1) -and $values[0] -gt $values[1]) { [void]$problems.Add(([string]$Labels.powerCustomMinMax -f $source.ToUpperInvariant())) }
        }
        $Model.Problems.Text=$problems -join [Environment]::NewLine
        return ($problems -join [Environment]::NewLine)
    }
    $build={
        param($Panel)
        foreach ($option in @(@{Label=$labels.powerSource;Control=$model.Source},@{Label=$labels.powerName;Control=$model.Name})) {
            $text=[Windows.Controls.TextBlock]::new()
            $text.Text=$option.Label
            [Windows.Automation.AutomationProperties]::SetName($option.Control,$text.Text)
            [void]$Panel.Children.Add($text)
            [void]$Panel.Children.Add($option.Control)
        }
        $check={ [void](& $validate $model $limits $labels) }.GetNewClosure()
        $model.Name.Add_TextChanged($check)
        $index=0
        foreach ($description in $labels.powerSettingNames) {
            $row=[Windows.Controls.WrapPanel]::new()
            $row.Margin=[Windows.Thickness]::new(0,5,0,0)
            $name=[Windows.Controls.TextBlock]::new()
            $name.Text=$description
            $name.MinWidth=260
            [void]$row.Children.Add($name)
            foreach ($source in @('Ac','Dc')) {
                $name=[Windows.Controls.TextBlock]::new()
                $name.Text=' '+$source.ToUpperInvariant()+' '
                [void]$row.Children.Add($name)
                $input=[Windows.Controls.TextBox]::new()
                $values=if ($source -eq 'Ac') { @(5,100,3,1,1,1,1200,600,1800) } else { @(5,90,0,1,1,2,600,300,900) }
                $input.Text=[string]$values[$index]
                $input.Width=65
                $input.MaxLength=5
                [Windows.Automation.AutomationProperties]::SetName($input,($description+' '+$source.ToUpperInvariant()))
                [Windows.Automation.AutomationProperties]::SetHelpText($input,[string]$labels.powerSettingHelp[$index])
                $input.ToolTip=[string]$labels.powerSettingHelp[$index]
                $input.Add_TextChanged($check)
                $model[$source]+=,$input
                [void]$row.Children.Add($input)
            }
            [void]$Panel.Children.Add($row)
            $help=[Windows.Controls.TextBlock]::new()
            $help.Text=[string]$labels.powerSettingHelp[$index]
            $help.TextWrapping='Wrap'
            $help.Opacity=0.75
            $help.FontSize=12
            [void]$Panel.Children.Add($help)
            $index++
        }
        [void]$Panel.Children.Add($model.Problems)
    }.GetNewClosure()
    $result=Show-Wtp20DecisionDialog -Title $script:windowState.t.powerCustom -Message $script:windowState.t.powerCustomHint -Word 'YES' -Build $build
    if (!$result.Accepted) { return }
    $problems=[string](& $validate $model $limits $labels)
    if ($problems) { $script:windowState.ui.suiteOut_power.Text=$problems; return }
    $ac=@(foreach ($input in $model.Ac) { [int]$input.Text })
    $dc=@(foreach ($input in $model.Dc) { [int]$input.Text })
    @{Name=$model.Name.Text.Trim();Source=$model.Source.SelectedItem.Guid;Note='WinTunePro 20';Ac=$ac;Dc=$dc}
}

function Start-Wtp20PowerManagement([string]$Operation) {
    if ($script:windowState.suiteWorker -or $script:windowState.worker -or $script:windowState.powerWorker -or $script:windowState.extraWorker -or $script:windowState.flowWorker) { return }
    if ($Operation -notin @('export-all','export-one') -and !(Test-HostExecution)) {
        $script:windowState.ui.suiteOut_power.Text=$script:windowState.t.suiteNeedHost
        return
    }
    try {
        $argument=$null
        switch ($Operation) {
            'export-all' {
                $folder=Select-Wtp20Folder $script:windowState.t.suiteBackupPlans
                if (!$folder) { return }
                $argument=@{Path=$folder}
            }
            'export-one' {
                if (!$script:windowState.chosenPlan) { throw 'power_no_source' }
                $dialog=[Microsoft.Win32.SaveFileDialog]::new()
                $dialog.Filter='Power plan (*.pow)|*.pow'
                $dialog.FileName=$script:windowState.chosenPlan+'.pow'
                if (!$dialog.ShowDialog($w)) { return }
                $argument=@{Path=$dialog.FileName;Guid=$script:windowState.chosenPlan}
            }
            'create' {
                $argument=Request-Wtp20CustomPowerPlan
                if (!$argument) { return }
            }
            'import' {
                $dialog=[Microsoft.Win32.OpenFileDialog]::new()
                $dialog.Multiselect=$true
                $dialog.CheckFileExists=$true
                $dialog.Filter='Power plan (*.pow)|*.pow'
                if (!$dialog.ShowDialog($w)) { return }
                $names=@($dialog.FileNames | ForEach-Object { [IO.Path]::GetFileName($_) }) -join [Environment]::NewLine
                if (!(Request-Wtp20Word $script:windowState.t.powerImport ($script:windowState.t.powerImportHint+[Environment]::NewLine+$names))) { return }
                $argument=@{Files=@($dialog.FileNames);Reset=$false}
            }
            'reset' {
                if (!$script:windowState.ui.Advanced.IsChecked) { $script:windowState.ui.suiteOut_power.Text=$script:windowState.t.powerResetAdvanced; return }
                if (!(Request-Wtp20Word $script:windowState.t.powerReset $script:windowState.t.powerResetHint 'RESET POWER SCHEMES V18')) { return }
                Start-Extra 'guarded' @{Operation='power-reset';Data=@{BackupRoot=$null;Language=$script:windowState.lang.Substring(0,2);Confirmation='RESET POWER SCHEMES V18'}} 'power'
                return
            }
            'delete' {
                $options=@($script:windowState.powerPlans | Where-Object { !$_.Active } | ForEach-Object {
                    [pscustomobject]@{Id=$_.Guid;Title=($_.Name+' ['+$_.Guid+']');Selected=$_.Guid -eq $script:windowState.chosenPlan}
                })
                if (!$options.Count) { throw 'power_active_cannot_delete' }
                $choices=Show-Wtp20DecisionDialog -Title $script:windowState.t.powerRemove -Message $script:windowState.t.powerRemoveHint -Word 'DELETE' -Items $options
                if (!$choices.Accepted -or !$choices.Selected.Count) { return }
                $argument=@{Guids=$choices.Selected}
            }
        }
        Start-Extra 'power-manage' @{Operation=$Operation;Data=$argument} 'power'
        $script:windowState.ui.suiteOut_power.Text=$script:windowState.t.suiteBusy
    } catch { $script:windowState.ui.suiteOut_power.Text=Power-Message $_.Exception.Message }
}

$script:windowState.powerModeKeys=[ordered]@{efficiency='powerModeEfficiency';balanced='powerModeBalanced';performance='powerModePerformance';best='powerModeBest'}
$script:windowState.powerModeUi=$null

function Update-Wtp20PowerModePanel {
    # AUDIT: D-17 - the Windows power mode, read through the power API each time the page opens.
    if (!$script:windowState.powerModeUi) { return }
    $panel=$script:windowState.powerModeUi
    $panel.Head.Text=$script:windowState.t.powerModeHead
    $state=$null
    try { $state=Get-Wtp20PowerMode } catch { $state=$null }
    $lines=New-Object System.Collections.Generic.List[string]
    if (!$state -or !$state.Available) {
        [void]$lines.Add($script:windowState.t.powerModeUnavailable)
        foreach ($button in $panel.Buttons) { $button.Visibility='Collapsed' }
    } else {
        foreach ($button in $panel.Buttons) { $button.Visibility='Visible' }
        $current=if ($state.Mode) { [string]$script:windowState.t.($script:windowState.powerModeKeys[$state.Mode]) } else { [string]$state.Guid }
        [void]$lines.Add(($script:windowState.t.powerModeCurrent -f $current))
        if ($state.ModernStandby) { [void]$lines.Add($script:windowState.t.powerModeStandby) }
        [void]$lines.Add($script:windowState.t.powerModeNote)
    }
    if ($panel.Result) { [void]$lines.Add($panel.Result) }
    $panel.Note.Text=($lines -join [Environment]::NewLine)
}

function Install-Wtp20ManagementUi {
    $powerRow=[Windows.Controls.WrapPanel]::new()
    foreach ($option in @(
        @('suiteBackupPlans','export-all'),@('powerExportOne','export-one'),@('powerImport','import'),
        @('powerCustom','create'),@('powerRemove','delete'),@('powerReset','reset')
    )) {
        Add-Wtp20ManagementButton $powerRow $option[0] $option[1] { param($sender) Start-Wtp20PowerManagement $sender.Tag }
    }
    [void]$powerStack.Children.Add($powerRow)

    # AUDIT: D-17 - power mode buttons; each change asks first and is read back. When Windows does
    # not take it, the Settings page opens instead.
    $modeHead=New-Text Text 16 SemiBold
    $modeHead.Margin=(Thick 0 18 0 4)
    $modeNote=New-Text Muted 13 $null
    $modeRow=[Windows.Controls.WrapPanel]::new()
    $modeButtons=@()
    foreach ($mode in @($script:windowState.powerModeKeys.Keys)) {
        Add-Wtp20ManagementButton $modeRow $script:windowState.powerModeKeys[$mode] $mode {
            param($sender)
            if (!(Test-HostExecution)) { $script:windowState.powerModeUi.Result=$script:windowState.t.suiteNeedHost; Update-Wtp20PowerModePanel; return }
            $mode=[string]$sender.Tag
            $label=[string]$script:windowState.t.($script:windowState.powerModeKeys[$mode])
            if ((Show-RcMessage ($script:windowState.t.powerModeConfirm -f $label) ([string]$script:windowState.t.powerModeHead) 'YesNo') -ne 'Yes') { return }
            try {
                $result=Set-Wtp20PowerMode -Mode $mode -Consent
                $script:windowState.powerModeUi.Result=$(if ($result.Verified) { $script:windowState.t.powerModeDone -f $label } else { $script:windowState.t.powerModeNotApplied })
                if (!$result.Verified) { try { Start-Process 'ms-settings:powersleep' } catch { $null=$_ } }
            } catch { $script:windowState.powerModeUi.Result=Power-Message $_.Exception.Message }
            Update-Wtp20PowerModePanel
        }
        $modeButtons+=$modeRow.Children[$modeRow.Children.Count-1]
    }
    $script:windowState.flowGates=@($script:windowState.flowGates)+$modeButtons
    Add-Wtp20ManagementButton $modeRow 'powerModeSettings' 'settings' { try { Start-Process 'ms-settings:powersleep' } catch { $null=$_ } }
    [void]$powerStack.Children.Add($modeHead)
    [void]$powerStack.Children.Add($modeNote)
    [void]$powerStack.Children.Add($modeRow)
    $script:windowState.powerModeUi=@{Head=$modeHead;Note=$modeNote;Buttons=$modeButtons;Result=''}

    $box=[Windows.Controls.StackPanel]::new()
    $script:windowState.guardedSessions=[Windows.Controls.ComboBox]::new()
    $script:windowState.guardedSessions.DisplayMemberPath='Display'
    $script:windowState.guardedActions=[Windows.Controls.ComboBox]::new()
    $script:windowState.guardedActions.DisplayMemberPath='ActionId'
    Add-Wtp20ManagementButton $box 'guardedSessions' 'sessions' { Start-Extra 'guarded' @{Operation='sessions';Data=$null} 'guarded' }
    [void]$box.Children.Add($script:windowState.guardedSessions)
    $script:windowState.guardedSessions.Add_SelectionChanged({
        $script:windowState.guardedReport=$null
        $script:windowState.guardedActions.ItemsSource=$null
    })
    Add-Wtp20ManagementButton $box 'guardedInspect' 'session' {
        $entry=$script:windowState.guardedSessions.SelectedItem
        if (!$entry) { return }
        if ($entry.Damaged) { $script:windowState.ui.GuardedOutput.Text=$script:windowState.t.historyDamaged; return }
        Start-Extra 'guarded' @{Operation='session';Data=@{Id=$entry.SessionId;Source=$entry.Source}} 'guarded'
    }
    [void]$box.Children.Add($script:windowState.guardedActions)
    Add-Wtp20ManagementButton $box 'guardedRollback' 'rollback' {
        if (!(Test-HostExecution)) { $script:windowState.ui.GuardedOutput.Text=$script:windowState.t.suiteNeedHost; return }
        $session=$script:windowState.guardedSessions.SelectedItem
        $action=$script:windowState.guardedActions.SelectedItem
        if (!$session -or !$action) { return }
        $actionId=if ($action.ActionId -eq '*') { '' } else { $action.ActionId }
        if (Request-Wtp20Word $script:windowState.t.guardedRollback ($session.SessionId+' / '+$action.ActionId)) {
            Start-Extra 'guarded' @{Operation='rollback';Data=@{Id=$session.SessionId;ActionId=$actionId}} 'guarded'
        }
    }
    $script:windowState.classicSessions=[Windows.Controls.ComboBox]::new()
    $script:windowState.classicSessions.DisplayMemberPath='SessionId'
    Add-Wtp20ManagementButton $box 'classicSessions' 'classic-sessions' {
        Start-Extra 'guarded' @{Operation='classic-sessions';Data=@{Language=$script:windowState.lang.Substring(0,2)}} 'guarded'
    }
    [void]$box.Children.Add($script:windowState.classicSessions)
    Add-Wtp20ManagementButton $box 'classicRestore' 'classic-rollback' {
        if (!(Test-HostExecution)) { $script:windowState.ui.GuardedOutput.Text=$script:windowState.t.suiteNeedHost; return }
        $chosen=$script:windowState.classicSessions.SelectedItem
        if (!$chosen) { return }
        # AUDIT: P0-03 - undo everything this session journal recorded (Hardening writes Registry values too).
        $modules=if ($chosen.PSObject.Properties['Modules'] -and @($chosen.Modules).Count) { @($chosen.Modules) } else { @('All') }
        if (Request-Wtp20Word $script:windowState.t.classicRestore ($chosen.SessionId+' / '+($modules -join ', '))) {
            Start-Extra 'guarded' @{Operation='classic-rollback';Data=@{Id=$chosen.SessionId;Modules=@($modules);Language=$script:windowState.lang.Substring(0,2)}} 'guarded'
        }
    }
    $script:windowState.guardedReport=$null
    Add-Wtp20ManagementButton $box 'guardedReport' 'report' {
        if ($script:windowState.guardedReport) {
            try { Invoke-Item -LiteralPath $script:windowState.guardedReport -ErrorAction Stop }
            catch { $script:windowState.ui.GuardedOutput.Text=Get-Wtp20SuiteErrorText $_.Exception.Message }  # AUDIT: RC4-08
        }
    }
    $script:windowState.ui.GuardedOutput=New-RcOutput
    [void]$box.Children.Add($script:windowState.ui.GuardedOutput)
    Add-RcPathButton $box $script:windowState.ui.GuardedOutput
    [void]$script:windowState.pages['recovery'].Children.Add((New-Surface $box))
}

function Show-Wtp20GuardedOutput($Result) {
    $output=$script:windowState.ui.GuardedOutput
    if ($Result.PSObject.Properties['LinesPl']) {
        $output.Text=Format-Wtp20SuiteText -Result $Result -Language $script:windowState.lang.Substring(0,2)
        return
    }
    if ($Result.PSObject.Properties['Classic']) {
        # AUDIT: RC3-26 (section 6 item 07) - a damaged session is listed in Recovery, but cannot be chosen for undo here.
        $usable=@(@($Result.Items) | Where-Object { !($_.PSObject.Properties['Damaged'] -and $_.Damaged) })
        $script:windowState.classicSessions.ItemsSource=$usable
        $output.Text=$script:windowState.t.guardedCount -f $usable.Count
        return
    }
    if ($Result.PSObject.Properties['Items']) {
        if ($Result.PSObject.Properties['Report']) {
            $script:windowState.guardedActions.ItemsSource=@([pscustomobject]@{ActionId='*'})+@($Result.Items)
            $script:windowState.guardedReport=$Result.Report
            $output.Text=@($Result.Items | ForEach-Object { $_.ActionId+' | '+$_.ApplyStatus+' | '+$_.RollbackStatus }) -join [Environment]::NewLine
        } else {
            $items=@($Result.Items | Select-Object *,@{Name='Display';Expression={
                $_.SessionId+' | '+$_.Source+$(if ($_.Damaged) { ' | '+$script:windowState.t.historyDamaged })
            }})
            $script:windowState.guardedSessions.ItemsSource=$items
            if ($script:windowState.lastGuardedSession) {
                $script:windowState.guardedSessions.SelectedItem=$items | Where-Object SessionId -eq $script:windowState.lastGuardedSession | Select-Object -First 1
            }
            $output.Text=$script:windowState.t.guardedCount -f @($Result.Items).Count
        }
    } else {
        $script:windowState.guardedActions.ItemsSource=$null
        $output.Text=ConvertTo-Json -InputObject $Result -Depth 4
    }
}
