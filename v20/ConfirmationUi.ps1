
function Show-Wtp20DecisionDialog {
    param([string]$Title,[string]$Message,[string]$Word='', [object[]]$Items=@(),[scriptblock]$Build,[switch]$VerifyWordGate,
        [string]$OkText,[string]$CancelText,[string]$AltText,[switch]$NoCancel)
    $dialog=[Windows.Window]::new()
    $dialog.Owner=$w
    $dialog.Title=$Title
    $dialog.WindowStartupLocation='CenterOwner'
    $dialog.MinWidth=360
    $dialog.Width=[Math]::Min(680,[Windows.SystemParameters]::WorkArea.Width-40)
    $dialog.MaxHeight=[Windows.SystemParameters]::WorkArea.Height-40
    $dialog.SizeToContent='Height'
    $dialog.Background=$script:windowState.brush.Surface
    $dialog.Foreground=$script:windowState.brush.Text
    $panel=[Windows.Controls.StackPanel]::new()
    $panel.Margin=[Windows.Thickness]::new(22)
    Install-RcStyles $dialog
    Enable-RcCopy $dialog
    $body=[Windows.Controls.TextBox]::new()
    $body.IsReadOnly=$true
    $body.BorderThickness=[Windows.Thickness]::new(0)
    $body.Background=[Windows.Media.Brushes]::Transparent
    $body.Foreground=$script:windowState.brush.Text
    $body.Text=$Message
    $body.TextWrapping='Wrap'
    $body.Margin=[Windows.Thickness]::new(0,0,0,12)
    [void]$panel.Children.Add($body)
    $choices=@(foreach ($item in $Items) {
        $check=[Windows.Controls.CheckBox]::new()
        $check.Tag=$item.Id
        $check.IsChecked=$item.Selected
        $check.Foreground=$script:windowState.brush.Text
        $details=[Windows.Controls.TextBlock]::new()
        $details.Text=$item.Title
        $details.TextWrapping='Wrap'
        $check.Content=$details
        $check.Margin=[Windows.Thickness]::new(0,4,0,4)
        [void]$panel.Children.Add($check)
        $check
    })
    if ($Build) { & $Build $panel }
    $entry=[Windows.Controls.TextBox]::new()
    if ($Word) {
        $prompt=[Windows.Controls.TextBlock]::new()
        $prompt.Text=$script:windowState.t.confirmWord -f $Word
        [Windows.Automation.AutomationProperties]::SetName($entry,$prompt.Text)
        [void]$panel.Children.Add($prompt)
        $entry.MaxLength=$Word.Length
        [void]$panel.Children.Add($entry)
    }
    $row=[Windows.Controls.WrapPanel]::new()
    $row.Margin=[Windows.Thickness]::new(0,12,0,0)
    $ok=New-Button
    $ok.Content=if ($OkText) { $OkText } else { $script:windowState.t.confirmOk }
    # An information dialog (one button) closes with Enter or Esc; a decision never has a default.
    $ok.IsDefault=[bool]$NoCancel
    $ok.IsCancel=[bool]$NoCancel
    $ok.IsEnabled=(!$Word)
    $cancel=New-Button
    $cancel.Content=if ($CancelText) { $CancelText } else { $script:windowState.t.confirmCancel }
    $cancel.IsCancel=!$NoCancel
    # A third answer (MessageBox "No" in Yes/No/Cancel) closes the dialog and is reported as Alternative.
    $state=@{Alternative=$false}
    $alternative=$null
    if ($AltText) {
        $alternative=New-Button
        $alternative.Content=$AltText
        $alternative.Add_Click({ $state.Alternative=$true; $dialog.DialogResult=$false }.GetNewClosure())
    }
    $buttons=@($ok)+@($alternative | Where-Object { $_ })+@($cancel | Where-Object { !$NoCancel })
    foreach ($button in $buttons) {
        $button.Background=$script:windowState.brush.Raised
        $button.Foreground=$script:windowState.brush.Text
        $button.BorderBrush=$script:windowState.brush.Line
        $button.Padding=[Windows.Thickness]::new(12,4,12,4)
        $button.Margin=[Windows.Thickness]::new(0,0,6,0)
        [void]$row.Children.Add($button)
    }
    if ($Word) { $entry.Add_TextChanged({ $ok.IsEnabled=($entry.Text -ceq $Word) }.GetNewClosure()) }
    # With one button, OK is also the cancel button: WPF closes the dialog itself.
    if (!$NoCancel) { $ok.Add_Click({ $dialog.DialogResult=$true }.GetNewClosure()) }
    [void]$panel.Children.Add($row)
    # AUDIT: RC2-06 - keyboard focus starts where the next step is: the word box, the only button,
    # or the safe answer (Cancel / No), so Enter never confirms a change by accident.
    $focus=if ($Word) { $entry } elseif ($NoCancel) { $ok } else { $cancel }
    [Windows.Input.FocusManager]::SetFocusedElement($dialog,$focus)
    $scroll=[Windows.Controls.ScrollViewer]::new()
    $scroll.VerticalScrollBarVisibility='Auto'
    $scroll.Content=$panel
    $dialog.Content=$scroll
    if ($VerifyWordGate) {
        $gate=@{Checked=$false}
        $dialog.Add_ContentRendered({
            if ($gate.Checked) { return }
            $gate.Checked=$true
            if ($ok.IsEnabled) { $dialog.DialogResult=$false; return }
            $entry.Text='NO'
            if ($ok.IsEnabled) { $dialog.DialogResult=$false; return }
            $entry.Text=$Word
            if (!$ok.IsEnabled) { $dialog.DialogResult=$false; return }
            $ok.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        }.GetNewClosure())
    }
    $accepted=$dialog.ShowDialog()
    [pscustomobject]@{Accepted=[bool]$accepted;Alternative=[bool]$state.Alternative;Selected=@($choices | Where-Object IsChecked | ForEach-Object Tag)}
}

function Request-Wtp20Word([string]$Title,[string]$Message,[string]$Word='YES') {
    (Show-Wtp20DecisionDialog -Title $Title -Message $Message -Word $Word).Accepted
}
