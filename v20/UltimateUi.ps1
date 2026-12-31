# WPF helpers for the Ultimate pages. Retain the application's normal styles and tab order.
function New-UGroup([string]$Page,[string]$Key,[string]$Info) {
    $panel=New-Object Windows.Controls.StackPanel
    $title=New-Text Hero 19 SemiBold
    $hint=New-Text Muted 14 $null
    foreach ($pair in @(@($Key,$title),@($Info,$hint))) {
        $script:windowState.ultimate.Labels[$pair[0]]=$pair[1]
        [void]$panel.Children.Add($pair[1])
    }
    $script:windowState.pages[$Page].Children.Insert(0,(New-Surface $panel))
    return $panel
}
function Add-UButton($Panel,[string]$Key,[scriptblock]$Callback) {
    $btn=New-Button
    $btn.Margin=Thick 2 6 6 3
    $btn.Add_Click($Callback)
    Add-Role Analyze $btn | Out-Null
    $script:windowState.ultimate.Labels[$Key]=$btn
    [void]$Panel.Children.Add($btn)
}
function Add-UInput($Panel,[string]$Key,[string]$Value,[object[]]$Items=@()) {
    $label=New-Text Text 14 SemiBold
    $label.Margin=Thick 0 6 0 2
    [void]$Panel.Children.Add($label)
    $script:windowState.ultimate.Labels[$Key]=$label
    if ($Items.Count) {
        $field=New-Object Windows.Controls.ComboBox
        $field.ItemsSource=$Items
        $field.SelectedIndex=0
    } else {
        $field=New-Object Windows.Controls.TextBox
        $field.Text=$Value
        $field.MaxLength=260
    }
    $field.MinHeight=30
    $field.Padding=Thick 6 3 6 3
    [Windows.Automation.AutomationProperties]::SetLabeledBy($field,$label)
    $script:windowState.ultimate[$Key]=$field
    [void]$Panel.Children.Add($field)
}
function Add-UOutput($Panel,[string]$Key) {
    $field=New-Text Text 14 $null
    $field.Margin=Thick 0 9 0 6
    [Windows.Automation.AutomationProperties]::SetLiveSetting($field,[Windows.Automation.AutomationLiveSetting]::Polite)
    $script:windowState.ultimate[$Key]=$field
    [void]$Panel.Children.Add($field)
}
function Update-ULabels {
    $u=$script:windowState.ultimate
    foreach ($key in $u.Labels.Keys) {
        $control=$u.Labels[$key]
        $text=$script:windowState.t.$key
        if ($control -is [Windows.Controls.TextBlock]) { $control.Text=$text }
        else { $control.Content=$text }
        [Windows.Automation.AutomationProperties]::SetName($control,$text)
    }
    $index=$u.uGoal.SelectedIndex
    $u.uGoal.ItemsSource=@($script:windowState.t.uGames,$script:windowState.t.uOffice,$script:windowState.t.uMobile)
    $u.uGoal.SelectedIndex=[Math]::Max(0,$index)
    if ($u.Contains('uSource')) {
        $index=$u.uSource.SelectedIndex
        $u.uSource.ItemsSource=@($script:windowState.t.uSrcAny,$script:windowState.t.uSrcAc,$script:windowState.t.uSrcBattery)
        $u.uSource.SelectedIndex=[Math]::Max(0,$index)
        if ($u.Rules) { try { Update-URules } catch { $u.RuleOutput.Text=$script:windowState.t.uUnreadable } }
    }
    if ($u.Contains('ExtList')) { Update-UExtensions }
}
function Start-ULab([string]$Kind) {
    $u=$script:windowState.ultimate
    $request=@{Kind=$Kind;Session=$u.uSession.Text.Trim();Goal=@('games','work','battery')[$u.uGoal.SelectedIndex];Language=$script:windowState.lang.Substring(0,2)}
    if ($Kind -eq 'frames') {
        foreach ($key in @('Before','After')) {
            $picker=New-Object Microsoft.Win32.OpenFileDialog
            $picker.Filter='PresentMon CSV|*.csv'
            $picker.Title=if ($key -eq 'Before') { $script:windowState.t.uLeft } else { $script:windowState.t.uRight }
            if (!$picker.ShowDialog($w)) { return }
            $request[$key]=$picker.FileName
        }
    }
    if ($script:windowState.extraWorker -or $script:windowState.worker -or $script:windowState.powerWorker -or $script:windowState.flowWorker -or $script:windowState.suiteWorker) {
        $u.LabOutput.Text=$script:windowState.t.uBusy
        return
    }
    $u.LabOutput.Text=$script:windowState.t.uReading
    Start-Extra 'uLab' $request 'lab'
}
function Install-ULab {
    $script:windowState.ultimate=@{Labels=@{}}
    $p=New-UGroup 'smart' 'uLab' 'uInfo'
    Add-UInput $p 'uGoal' '' @('games','work','battery')
    Add-UInput $p 'uSession' ''
    $buttons=New-Object Windows.Controls.WrapPanel
    [void]$p.Children.Add($buttons)
    Add-UButton $buttons 'uSample' {Start-ULab 'sample'}
    Add-UButton $buttons 'uCompare' {Start-ULab 'frames'}
    Add-UButton $buttons 'uHistory' {Start-ULab 'history'}
    Add-UButton $buttons 'uRecovery' {Show-Page 'recovery'}
    Add-UOutput $p 'LabOutput'
}
