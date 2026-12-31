# AUDIT: RC2-02 RC2-06 RC2-13 - one palette for dialogs and dynamic lists.
# AUDIT: RC2-06 - implicit styles cover every stock control the window creates: text boxes, lists,
# scroll bars, check and radio boxes, tooltips, context menus and the progress bar. Colors come
# from the Rc* resources, which Refresh-Theme replaces on every theme switch.
$script:windowState.rcPaletteKeys=@('Surface','Raised','Text','Muted','Line','Hero')
function Install-RcStyles($Window) {
    if ([Windows.SystemParameters]::HighContrast) { return }
    $dict=[Windows.Markup.XamlReader]::Parse(@"
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
 <Style TargetType="TextBox">
   <Setter Property="Background" Value="{DynamicResource RcRaised}"/>
   <Setter Property="Foreground" Value="{DynamicResource RcText}"/>
   <Setter Property="CaretBrush" Value="{DynamicResource RcText}"/>
   <Setter Property="BorderBrush" Value="{DynamicResource RcLine}"/>
   <Setter Property="SelectionBrush" Value="{DynamicResource RcHero}"/>
 </Style>
 <Style TargetType="ComboBox">
  <Setter Property="MinHeight" Value="32"/>
  <Setter Property="Background" Value="{DynamicResource RcRaised}"/>
  <Setter Property="Foreground" Value="{DynamicResource RcText}"/>
  <Setter Property="BorderBrush" Value="{DynamicResource RcLine}"/>
  <Setter Property="ItemContainerStyle">
   <Setter.Value>
    <Style TargetType="ComboBoxItem">
     <Setter Property="Foreground" Value="{DynamicResource RcText}"/>
     <Setter Property="Template">
      <Setter.Value>
       <ControlTemplate TargetType="ComboBoxItem">
        <Border Background="{DynamicResource RcSurface}" x:Name="Row" Padding="10,7"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
         <Trigger Property="IsSelected" Value="True"><Setter TargetName="Row" Property="Background" Value="{DynamicResource RcRaised}"/></Trigger>
         <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Row" Property="Background" Value="{DynamicResource RcLine}"/></Trigger>
        </ControlTemplate.Triggers>
       </ControlTemplate>
      </Setter.Value>
     </Setter>
    </Style>
   </Setter.Value>
  </Setter>
  <Setter Property="Template">
   <Setter.Value>
    <ControlTemplate TargetType="ComboBox">
     <Grid>
      <ToggleButton Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}">
       <ToggleButton.Template>
        <ControlTemplate TargetType="ToggleButton"><Border CornerRadius="5" Background="{DynamicResource RcRaised}" BorderBrush="{DynamicResource RcLine}" BorderThickness="1"/></ControlTemplate>
       </ToggleButton.Template>
      </ToggleButton>
      <Border IsHitTestVisible="False" BorderThickness="2" CornerRadius="5" x:Name="Focus"/>
      <TextBlock Text="▾" Foreground="{DynamicResource RcText}" Margin="5,0,9,0" HorizontalAlignment="Right" VerticalAlignment="Center" IsHitTestVisible="False"/>
      <ContentPresenter x:Name="Chosen" Margin="10,5,30,5" VerticalAlignment="Center" IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" ContentTemplateSelector="{TemplateBinding ItemTemplateSelector}"/>
      <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False">
       <Border MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="{TemplateBinding MaxDropDownHeight}" Background="{DynamicResource RcSurface}" BorderBrush="{DynamicResource RcLine}" BorderThickness="1">
        <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"><ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>
       </Border>
      </Popup>
     </Grid>
     <ControlTemplate.Triggers>
      <Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter TargetName="Focus" Property="BorderBrush" Value="{DynamicResource RcHero}"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.7"/></Trigger>
     </ControlTemplate.Triggers>
    </ControlTemplate>
   </Setter.Value>
  </Setter>
 </Style>
 <Style x:Key="RcPage" TargetType="RepeatButton">
  <Setter Property="Focusable" Value="False"/>
  <Setter Property="IsTabStop" Value="False"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
 </Style>
 <Style x:Key="RcThumb" TargetType="Thumb">
  <Setter Property="Template">
   <Setter.Value>
    <ControlTemplate TargetType="Thumb">
     <Border x:Name="Grip" CornerRadius="4" Margin="2" Background="{DynamicResource RcLine}"/>
     <ControlTemplate.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Grip" Property="Background" Value="{DynamicResource RcMuted}"/></Trigger>
      <Trigger Property="IsDragging" Value="True"><Setter TargetName="Grip" Property="Background" Value="{DynamicResource RcHero}"/></Trigger>
     </ControlTemplate.Triggers>
    </ControlTemplate>
   </Setter.Value>
  </Setter>
 </Style>
 <ControlTemplate x:Key="RcVertical" TargetType="ScrollBar">
  <Border Background="{DynamicResource RcSurface}" CornerRadius="5">
   <Track x:Name="PART_Track" IsDirectionReversed="True">
    <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource RcPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
    <Track.Thumb><Thumb Style="{StaticResource RcThumb}"/></Track.Thumb>
    <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource RcPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
   </Track>
  </Border>
 </ControlTemplate>
 <ControlTemplate x:Key="RcHorizontal" TargetType="ScrollBar">
  <Border Background="{DynamicResource RcSurface}" CornerRadius="5">
   <Track x:Name="PART_Track" IsDirectionReversed="False">
    <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource RcPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
    <Track.Thumb><Thumb Style="{StaticResource RcThumb}"/></Track.Thumb>
    <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource RcPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
   </Track>
  </Border>
 </ControlTemplate>
 <Style TargetType="ScrollBar">
  <Setter Property="Width" Value="12"/>
  <Setter Property="MinWidth" Value="12"/>
  <Setter Property="Template" Value="{StaticResource RcVertical}"/>
  <Style.Triggers>
   <Trigger Property="Orientation" Value="Horizontal">
    <Setter Property="Width" Value="Auto"/>
    <Setter Property="MinWidth" Value="0"/>
    <Setter Property="Height" Value="12"/>
    <Setter Property="MinHeight" Value="12"/>
    <Setter Property="Template" Value="{StaticResource RcHorizontal}"/>
   </Trigger>
  </Style.Triggers>
 </Style>
 <Style TargetType="CheckBox">
  <Setter Property="Foreground" Value="{DynamicResource RcText}"/>
  <Setter Property="Template">
   <Setter.Value>
    <ControlTemplate TargetType="CheckBox">
     <Grid Background="Transparent">
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Margin="0,1,0,0" VerticalAlignment="Top" Background="{DynamicResource RcRaised}" BorderBrush="{DynamicResource RcMuted}" BorderThickness="1.5">
       <Grid>
        <Path x:Name="Mark" Data="M3,8 L6.5,11.5 L12.5,4" Stroke="{DynamicResource RcHero}" StrokeThickness="2.2" Visibility="Collapsed"/>
        <Rectangle x:Name="Dash" Width="8" Height="2" Fill="{DynamicResource RcHero}" Visibility="Collapsed"/>
       </Grid>
      </Border>
      <ContentPresenter Grid.Column="1" Margin="8,0,0,0" VerticalAlignment="Center" RecognizesAccessKey="True"/>
     </Grid>
     <ControlTemplate.Triggers>
      <Trigger Property="IsChecked" Value="True"><Setter TargetName="Mark" Property="Visibility" Value="Visible"/><Setter TargetName="Box" Property="BorderBrush" Value="{DynamicResource RcHero}"/></Trigger>
      <Trigger Property="IsChecked" Value="{x:Null}"><Setter TargetName="Dash" Property="Visibility" Value="Visible"/></Trigger>
      <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Box" Property="BorderThickness" Value="2.5"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.55"/></Trigger>
     </ControlTemplate.Triggers>
    </ControlTemplate>
   </Setter.Value>
  </Setter>
 </Style>
 <Style TargetType="RadioButton">
  <Setter Property="Foreground" Value="{DynamicResource RcText}"/>
  <Setter Property="Template">
   <Setter.Value>
    <ControlTemplate TargetType="RadioButton">
     <Grid Background="Transparent">
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Grid Width="18" Height="18" Margin="0,1,0,0" VerticalAlignment="Top">
       <Ellipse x:Name="Ring" Fill="{DynamicResource RcRaised}" Stroke="{DynamicResource RcMuted}" StrokeThickness="1.5"/>
       <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{DynamicResource RcHero}" Visibility="Collapsed"/>
      </Grid>
      <ContentPresenter Grid.Column="1" Margin="8,0,0,0" VerticalAlignment="Center" RecognizesAccessKey="True"/>
     </Grid>
     <ControlTemplate.Triggers>
      <Trigger Property="IsChecked" Value="True"><Setter TargetName="Dot" Property="Visibility" Value="Visible"/><Setter TargetName="Ring" Property="Stroke" Value="{DynamicResource RcHero}"/></Trigger>
      <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Ring" Property="StrokeThickness" Value="2.5"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.55"/></Trigger>
     </ControlTemplate.Triggers>
    </ControlTemplate>
   </Setter.Value>
  </Setter>
 </Style>
 <Style TargetType="ToolTip">
  <Setter Property="Background" Value="{DynamicResource RcSurface}"/>
  <Setter Property="Foreground" Value="{DynamicResource RcText}"/>
  <Setter Property="BorderBrush" Value="{DynamicResource RcLine}"/>
 </Style>
 <Style TargetType="ProgressBar">
  <Setter Property="Background" Value="{DynamicResource RcRaised}"/>
  <Setter Property="Foreground" Value="{DynamicResource RcHero}"/>
  <Setter Property="BorderBrush" Value="{DynamicResource RcLine}"/>
 </Style>
 <Style TargetType="ContextMenu">
  <Setter Property="Background" Value="{DynamicResource RcSurface}"/>
  <Setter Property="Foreground" Value="{DynamicResource RcText}"/>
  <Setter Property="Template">
   <Setter.Value>
    <ControlTemplate TargetType="ContextMenu">
     <Border Background="{TemplateBinding Background}" BorderBrush="{DynamicResource RcLine}" BorderThickness="1" CornerRadius="6" Padding="3">
      <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Cycle"/>
     </Border>
    </ControlTemplate>
   </Setter.Value>
  </Setter>
 </Style>
 <Style TargetType="MenuItem">
  <Setter Property="Foreground" Value="{DynamicResource RcText}"/>
  <Setter Property="Template">
   <Setter.Value>
    <ControlTemplate TargetType="MenuItem">
     <Border x:Name="Row" Background="Transparent" CornerRadius="4" Padding="12,6"><ContentPresenter ContentSource="Header" RecognizesAccessKey="True"/></Border>
     <ControlTemplate.Triggers>
      <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Row" Property="Background" Value="{DynamicResource RcLine}"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
     </ControlTemplate.Triggers>
    </ControlTemplate>
   </Setter.Value>
  </Setter>
 </Style>
</ResourceDictionary>
"@)
    foreach ($name in $script:windowState.rcPaletteKeys) { $Window.Resources['Rc'+$name]=$script:windowState.brush[$name].CloneCurrentValue() }
    $Window.Resources.MergedDictionaries.Add($dict)
    Set-Wtp20DarkTitleBar $Window ($script:windowState.theme -eq 'dark')
}
function New-RcOutput([string]$Role='Text',[int]$Size=14) {
    $b=[Windows.Controls.TextBox]::new()
    $b.IsReadOnly=$true; $b.TextWrapping='Wrap'; $b.AcceptsReturn=$true
    $b.Background=[Windows.Media.Brushes]::Transparent; $b.BorderThickness=[Windows.Thickness]::new(0)
    $b.FontSize=$Size
    Add-Role $Role $b | Out-Null
    return $b
}

# AUDIT: RC2-03 - local paths found in a text. Only existing paths on fixed or removable drives;
# network drives are skipped so a right click never waits on a server.
function Find-RcLocalPaths([string]$Text,[int]$Limit=4) {
    $found=New-Object Collections.Generic.List[string]
    if (!$Text) { return @() }
    # Long results (file lists) are cut: the first 40 path-like matches in 20 000 characters.
    if ($Text.Length -gt 20000) { $Text=$Text.Substring(0,20000) }
    $expanded=[Environment]::ExpandEnvironmentVariables($Text)
    foreach ($match in @([regex]::Matches($expanded,'(?<![\w\\])[A-Za-z]:\\[^\r\n"<>|?*•]*') | Select-Object -First 40)) {
        $candidate=($match.Value -split ' \| | → |, ')[0].Trim()
        for ($try=0; $candidate -and $try -lt 8; $try++) {
            $candidate=$candidate.TrimEnd(' ','.',',',';',':',')',']','''')
            try {
                $drive=[IO.DriveInfo]::new($candidate.Substring(0,1))
                if ($drive.DriveType -notin @('Fixed','Removable')) { break }
                if ([IO.File]::Exists($candidate) -or [IO.Directory]::Exists($candidate)) {
                    $full=[IO.Path]::GetFullPath($candidate)
                    if (!$found.Contains($full)) { $found.Add($full) }
                    break
                }
            } catch { break }
            $cut=$candidate.LastIndexOf(' ')
            if ($cut -lt 3) { break }
            $candidate=$candidate.Substring(0,$cut)
        }
        if ($found.Count -ge $Limit) { break }
    }
    return @($found)
}
# AUDIT: RC2-03 - a folder opens in Explorer; a file opens its folder with the file selected.
function Open-RcLocation([string]$Path) {
    $explorer=Join-Path $env:SystemRoot 'explorer.exe'
    if ([IO.File]::Exists($Path)) { Start-Process -FilePath $explorer -ArgumentList ('/select,"'+$Path+'"') -ErrorAction Stop; return $true }
    if ([IO.Directory]::Exists($Path)) { Start-Process -FilePath $explorer -ArgumentList ('"'+$Path+'"') -ErrorAction Stop; return $true }
    return $false
}
# AUDIT: RC2-03 - a result that names an existing local file or folder shows a button that opens it.
# The output keeps its button in Tag; nothing else uses Tag on result boxes.
function Add-RcPathButton($Panel,$Output) {
    $button=New-Button
    $button.HorizontalAlignment='Left'
    $button.Margin=(Thick 0 6 0 0)
    $button.Visibility='Collapsed'
    Add-Role Raised $button | Out-Null
    $button.Add_Click({
        param($sender)
        try { if (!(Open-RcLocation ([string]$sender.Tag))) { $sender.Visibility='Collapsed' } }
        catch { $script:windowState.ui.Sentence.Text=Get-Wtp20SuiteErrorText $_.Exception.Message }  # AUDIT: RC4-08
    })
    $Output.Tag=$button
    $Output.Add_TextChanged({ param($sender) Update-RcPathButton $sender })
    [void]$Panel.Children.Add($button)
}
function Update-RcPathButton($Output) {
    $button=$Output.Tag
    if ($button -isnot [Windows.Controls.Button]) { return }
    $paths=@(Find-RcLocalPaths ([string]$Output.Text) 1)
    if ($paths.Count) {
        $button.Tag=$paths[0]
        $button.Content=$script:windowState.t.rcOpenPath -f $paths[0]
        [Windows.Automation.AutomationProperties]::SetName($button,[string]$button.Content)
        $button.Visibility='Visible'
    } else { $button.Visibility='Collapsed'; $button.Tag=$null }
}
function Find-RcTextHost($Node) {
    for ($depth=0; $Node -and $depth -lt 16; $depth++) {
        if ($Node -is [Windows.Controls.TextBox] -or $Node -is [Windows.Controls.TextBlock]) { return $Node }
        if ($Node -is [Windows.Controls.PasswordBox] -or $Node -is [Windows.Controls.Primitives.ButtonBase] -or $Node -is [Windows.Controls.ComboBox]) { return $null }
        $parent=$null
        if ($Node -is [Windows.Media.Visual]) { $parent=[Windows.Media.VisualTreeHelper]::GetParent($Node) }
        if (!$parent -and $Node.PSObject.Properties['Parent']) { $parent=$Node.Parent }
        $Node=$parent
    }
    return $null
}
function Add-RcMenuItem($Menu,[string]$Header,$Tag,[scriptblock]$Action,[bool]$Enabled=$true) {
    # The handlers read their data from Tag: a GetNewClosure() block would not see $script:windowState.
    $item=[Windows.Controls.MenuItem]::new()
    $item.Header=$Header
    $item.Tag=$Tag
    $item.IsEnabled=$Enabled
    $item.Foreground=$script:windowState.brush.Text
    $item.Add_Click($Action)
    [void]$Menu.Items.Add($item)
}
function Set-RcClipboard([string]$Value) {
    try { [Windows.Clipboard]::SetText($Value) } catch { $script:windowState.ui.Sentence.Text=$script:windowState.t.rcCopyFailed }
}
# AUDIT: RC2-02 RC2-03 - right click on any text: copy the selection or all, paste into an editable
# box, and open each local path the text names. The menu is built on each click in the current theme.
function Enable-RcCopy($Window) {
    $Window.Add_PreviewMouseRightButtonUp({
        param($sender,$eventArgs)
        $element=Find-RcTextHost $eventArgs.OriginalSource
        if (!$element) { return }
        $t=$script:windowState.t
        $box=if ($element -is [Windows.Controls.TextBox]) { $element } else { $null }
        if (!$box -and !$element.Text) { return }
        $menu=[Windows.Controls.ContextMenu]::new()
        $menu.Background=$script:windowState.brush.Surface
        $menu.Foreground=$script:windowState.brush.Text
        if ($box) {
            $editable=!$box.IsReadOnly -and $box.IsEnabled
            if ($editable) { Add-RcMenuItem $menu $t.rcCut $box { param($s) $s.Tag.Cut() } ($box.SelectionLength -gt 0) }
            Add-RcMenuItem $menu $t.rcCopySelection $box { param($s) $s.Tag.Copy() } ($box.SelectionLength -gt 0)
            if ($editable) {
                $canPaste=$false
                try { $canPaste=[Windows.Clipboard]::ContainsText() } catch { $canPaste=$false }
                Add-RcMenuItem $menu $t.rcPaste $box { param($s) $s.Tag.Paste() } $canPaste
            }
            if ($box.IsReadOnly -and $box.Text) { Add-RcMenuItem $menu $t.rcCopy ([string]$box.Text) { param($s) Set-RcClipboard ([string]$s.Tag) } }
        } else {
            Add-RcMenuItem $menu $t.rcCopy ([string]$element.Text) { param($s) Set-RcClipboard ([string]$s.Tag) }
        }
        $source=if ($box -and $box.SelectionLength -gt 0) { $box.SelectedText } else { [string]$element.Text }
        foreach ($path in @(Find-RcLocalPaths $source)) {
            Add-RcMenuItem $menu ($t.rcOpenPath -f $path) $path {
                param($s)
                try { if (!(Open-RcLocation ([string]$s.Tag))) { $script:windowState.ui.Sentence.Text=$script:windowState.t.rcNoFolder } }
                catch { $script:windowState.ui.Sentence.Text=Get-Wtp20SuiteErrorText $_.Exception.Message }  # AUDIT: RC4-08
            }
        }
        if (!$menu.Items.Count) { return }
        $menu.PlacementTarget=$element; $menu.IsOpen=$true
        $eventArgs.Handled=$true
    })
}
# AUDIT: RC2-06 - the stock MessageBox is white in the dark theme. This dialog uses the palette
# and returns the same answers ('OK', 'Yes', 'No') as the MessageBox calls it replaces.
function Show-RcMessage([string]$Text,[string]$Title,[string]$Buttons='OK') {
    $t=$script:windowState.t
    if ($Buttons -eq 'YesNo') {
        $answer=Show-Wtp20DecisionDialog -Title $Title -Message $Text -OkText $t.rcYes -CancelText $t.rcNo
        if ($answer.Accepted) { return 'Yes' } else { return 'No' }
    }
    if ($Buttons -eq 'YesNoCancel') {
        $answer=Show-Wtp20DecisionDialog -Title $Title -Message $Text -OkText $t.rcYes -AltText $t.rcNo -CancelText $t.confirmCancel
        if ($answer.Accepted) { return 'Yes' } elseif ($answer.Alternative) { return 'No' } else { return 'Cancel' }
    }
    [void](Show-Wtp20DecisionDialog -Title $Title -Message $Text -OkText $t.rcOk -NoCancel)
    return 'OK'
}
function Update-RcCaptures {
    foreach ($box in @($script:windowState.captureBefore,$script:windowState.captureAfter)) {
        if (!$box.Items.Count -or ($box.Items.Count -eq 1 -and $box.Items[0].State -eq 'empty')) {
            $box.ItemsSource=@([pscustomobject]@{Text=$script:windowState.t.rcNoFrames;State='empty';Path='';Phase=''})
            $box.SelectedIndex=0; $box.IsEnabled=$false
        } else { $box.IsEnabled=$true }
    }
}
