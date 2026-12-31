param(
    [ValidateSet('pl-PL','en-US')][string]$Language='pl-PL',
    [switch]$SkipChooser,
    [switch]$SelfTest,
    [switch]$StartupTest,
    [ValidateSet('Escape','Return')][string]$StartupTestKey='Escape',
    [switch]$PowerLab,
    [string]$TestOutput
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
# AUDIT: MIG-11 - one window state object: every value the window keeps between events is a
# key of $script:windowState (a case-insensitive hashtable) instead of a separate script variable.
# Under StrictMode 2 a key that was never set throws on read, as an unset variable did.
$script:windowState=@{}
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $PSScriptRoot 'Verify-Package.ps1')
. (Join-Path $PSScriptRoot 'Appearance.ps1')
. (Join-Path $PSScriptRoot 'Startup.ps1')

$script:windowState.lang=$Language
# AUDIT: Z-15 - until the user picks a theme, it follows the Windows app theme.
$script:windowState.theme=Get-Wtp20SystemTheme
$script:windowState.mode='standard'
$script:windowState.pageId='dashboard'
$script:windowState.snapshot=$null
$script:windowState.chosenPlan=$null
$script:windowState.powerPlans=@()
$script:windowState.worker=$null
$script:windowState.dnsWorker=$null
$script:windowState.dnsReport=$null
$script:windowState.pageReads=@{}
$script:windowState.pageResults=@{}
$script:windowState.lastGameCount=0
$script:windowState.async=$null
$script:windowState.shotStep=0
$script:windowState.labStatus='lab-disabled'
$script:windowState.hostChanges=$false
$script:windowState.domainReadOnly=$false # AUDIT: NF-07
$script:windowState.dnsPlan=$null # AUDIT: NF-03
$script:windowState.reviewPlan=$null
$script:windowState.planMessage=$null
$script:windowState.chosenProfile=$null
$script:windowState.smartChoice=$null
$script:windowState.smartMessage=$null
# AUDIT: NF-01 SC-06 - live tiles (LiveUi.ps1) and the Smart Optimize goal.
$script:windowState.smartGoal='auto'
$script:windowState.smartGoalBox=$null
$script:windowState.smartGoalLabel=$null
$script:windowState.live=$null
$script:windowState.liveWorker=$null
$script:windowState.liveAsync=$null
$script:windowState.liveTimer=$null
$script:windowState.liveTiles=$null
$script:windowState.liveGrid=$null
$script:windowState.liveCharts=@()
$script:windowState.liveError=$null
# AUDIT: RC2-04 - the last sampler heartbeat and time the tiles were painted; both keys exist from
# the start, because strict mode refuses to read a key that was never set.
$script:windowState.tileBeat=$null
$script:windowState.tileAt=$null
$script:windowState.liveGameButton=$null
# AUDIT: NF-04 - status bar (LiveUi.ps1).
$script:windowState.statusBar=$null
$script:windowState.isAdmin=$false
$script:windowState.statusCancelled=$null
# AUDIT: RC4-01 - step, start time and stop request of the change in progress; set from the start (strict mode).
$script:windowState.taskSince=$null
$script:windowState.taskProgress=$null
$script:windowState.taskStop=$false
$script:windowState.extraWorker=$null
$script:windowState.extraAsync=$null
$script:windowState.extraKind=$null
$script:windowState.extraTarget=$null
$script:windowState.profileReviews=@{}
$script:windowState.profileResults=@{}
$script:windowState.lastGuardedSession=$null
$script:windowState.suiteWorker=$null
$script:windowState.suiteAsync=$null
$script:windowState.suitePage=$null
$script:windowState.suiteLabels=@()
$script:windowState.themeWait=$null
$script:windowState.powerWorker=$null
$script:windowState.powerAsync=$null
$script:windowState.recoveryRecord=$null
$script:windowState.recoveryError=$null
$stateRoot=Join-Path $env:LOCALAPPDATA 'WinTunePro\v20-preview'
if ($SelfTest -or $StartupTest -or $TestOutput) {
    if (!$TestOutput) { $TestOutput=Join-Path $PSScriptRoot '..\evidence\gui-test' }
    $stateRoot=Join-Path $TestOutput ('state-'+[guid]::NewGuid().ToString('N'))
}
$previewRoot=Join-Path $stateRoot 'journal'
$settingsPath=Join-Path $stateRoot 'settings.json'
if(Test-Path -LiteralPath $settingsPath){
    try{
        $saved=Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if($saved.Theme -in @('dark','light')){$script:windowState.theme=$saved.Theme}
        if($saved.Language -in @('pl-PL','en-US')){$script:windowState.lang=$saved.Language}
        if($saved.PSObject.Properties.Name -contains 'Mode' -and $saved.Mode -in @('standard','engineer')){$script:windowState.mode=$saved.Mode}
    }catch{Write-Warning 'settings_unreadable'}
}

function Load-Texts {$script:windowState.t=Get-Content -LiteralPath (Join-Path $PSScriptRoot ($script:windowState.lang+'.json')) -Raw -Encoding UTF8 | ConvertFrom-Json}
Load-Texts

function Save-Settings {
    Write-Wtp20Json $settingsPath ([pscustomobject]@{Theme=$script:windowState.theme;Language=$script:windowState.lang;Mode=$script:windowState.mode})
}

function Brush([string]$Hex){return [System.Windows.Media.BrushConverter]::new().ConvertFromString($Hex)}
if ($StartupTest) {
    if (!$TestOutput) { throw 'test_output_required' }
    Show-Wtp20Startup $TestOutput $StartupTestKey | Out-Null
    Write-Output ('STARTUP-SELFTEST-OK '+$script:windowState.lang+' '+$StartupTestKey)
    return
}
if (!$SkipChooser -and !$SelfTest) {
    $choice=Show-Wtp20Startup
    # AUDIT: MIG-10 - the second start choice opens this window in Engineer mode (the WinTunePro 19
    # Engineering Center left the package).
    if ($choice -eq 'console') { $script:windowState.mode='engineer' }
    if ($choice -notin @('modern','console')) { return }
}
Import-Module Microsoft.PowerShell.Utility -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -Force

# AUDIT: D-07 - keep a pool for short reads and one UI operation at a time.
# The sampler has its own runspace. InitialSessionState loads the engine once per pooled runspace.
$sessionState=[Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
$sessionState.ImportPSModule([string[]]@((Join-Path $PSScriptRoot 'Engine.psm1')))
$script:windowState.operationPool=[runspacefactory]::CreateRunspacePool(1,4,$sessionState,$Host)
$script:windowState.operationPool.Open()

function New-Wtp20WindowWorker {
    $worker=[PowerShell]::Create()
    $worker.RunspacePool=$script:windowState.operationPool
    return $worker
}
$script:windowState.labStatus=Get-Wtp20PowerLabStatus -PowerLab:($PowerLab -and !$SelfTest)

$script:windowState.paint=@{Surface=@();Raised=@();Text=@();Muted=@();Hero=@();Analyze=@()}
$script:windowState.brush=@{}
$script:windowState.navButtons=@{}
$script:windowState.pages=@{}
$script:windowState.pageTitle=@{
    dashboard='dashboard';analysis='analysis';smart='smartTitle';optimize='optimize';system='systemTitle';gaming='gamingTitle';benchmark='benchmarkTitle'
    repair='repairTitle';power='powerTitle';measure='measureTitle';reports='reports';recovery='recoveryTitle';settings='settingsTitle';engineer='engineer'
}
$script:windowState.ui=@{}

function Add-Role([string]$Role,$Element){$script:windowState.paint[$Role]=@($script:windowState.paint[$Role])+$Element;return $Element}
# AUDIT: RC3-32 (P1-13) - a list that is rebuilt (Children.Clear) left its old rows in the theme lists,
# so the lists and the theme switch grew with every refresh. Called right before Clear: the container's
# current rows and everything inside them leave the theme lists. Other elements are not touched.
# WPF elements compare by reference (DependencyObject), so the set holds exactly these objects.
function Remove-Wtp20RoleElements($Container){
    if ($null -eq $Container -or $null -eq $Container.PSObject.Properties['Children']) { return }
    $gone=[Collections.Generic.HashSet[object]]::new()
    $stack=[Collections.Generic.Stack[object]]::new()
    foreach ($child in @($Container.Children)) { $stack.Push($child) }
    while ($stack.Count) {
        $node=$stack.Pop()
        if ($node -isnot [Windows.DependencyObject] -or !$gone.Add($node)) { continue }
        foreach ($child in [Windows.LogicalTreeHelper]::GetChildren($node)) { $stack.Push($child) }
    }
    if (!$gone.Count) { return }
    foreach ($role in @($script:windowState.paint.Keys)) {
        $script:windowState.paint[$role]=@(@($script:windowState.paint[$role]) | Where-Object { $null -ne $_ -and !$gone.Contains($_) })
    }
}
function Thick([double]$l,[double]$t,[double]$r,[double]$b){return New-Object System.Windows.Thickness $l,$t,$r,$b}
function New-Button {
    $button=New-Object System.Windows.Controls.Button
    $button.Template=[System.Windows.Markup.XamlReader]::Parse($script:windowState.buttonXaml)
    $button.Cursor=[System.Windows.Input.Cursors]::Hand
    $button.BorderThickness=(Thick 1 1 1 1)
    $button.Padding=(Thick 14 10 14 10)
    $button.HorizontalContentAlignment='Left'
    $button.Background=[System.Windows.Media.Brushes]::Transparent
    $button.BorderBrush=[System.Windows.Media.Brushes]::Transparent
    return $button
}
function New-Text([string]$Role,[double]$Size,[string]$Weight){
    $block=New-Object System.Windows.Controls.TextBlock
    $block.TextWrapping='Wrap'
    $block.FontSize=$Size
    if($Weight){$block.FontWeight=$Weight}
    Add-Role $Role $block | Out-Null
    return $block
}
function New-Loose([double]$Size,[string]$Weight,[string]$Role){
    $block=New-Object System.Windows.Controls.TextBlock
    $block.TextWrapping='Wrap'
    $block.FontSize=$Size
    $block.Margin=(Thick 0 3 0 3)
    if($Weight){$block.FontWeight=$Weight}
    $block.Foreground=$(if($Role -eq 'Muted'){$script:windowState.brush.Muted}else{$script:windowState.brush.Text})
    return $block
}
function Connect-PageButton($Button,[string]$Page) {
    $Button.Tag=$Page
    $Button.Add_Click({param($sender,$eventArgs) Show-Page ([string]$sender.Tag)})
}
function New-Card([string]$Page) {
    $border=New-Button
    $border.Padding=(Thick 16 14 16 14)
    $border.Margin=(Thick 6 6 6 6)
    $border.MinHeight=112
    $border.HorizontalContentAlignment='Stretch'
    Connect-PageButton $border $Page
    Add-Role Surface $border | Out-Null
    $stack=New-Object System.Windows.Controls.StackPanel
    $caption=New-Text Muted 11 SemiBold
    $value=New-Text Hero 22 SemiBold
    $value.Margin=(Thick 0 8 0 4)
    $sub=New-Text Muted 13 $null
    [void]$stack.Children.Add($caption)
    [void]$stack.Children.Add($value)
    [void]$stack.Children.Add($sub)
    $border.Content=$stack
    return @{Border=$border;Caption=$caption;Value=$value;Sub=$sub}
}
function New-Feature([string]$Page,[string]$TitleKey,[string]$BodyKey){
    $button=New-Button
    $button.Margin=(Thick 6 6 6 6)
    $button.MinHeight=132
    $button.Padding=(Thick 16 16 16 16)
    $button.HorizontalContentAlignment='Left'
    $button.VerticalContentAlignment='Top'
    Add-Role Surface $button | Out-Null
    $stack=New-Object System.Windows.Controls.StackPanel
    $title=New-Text Hero 18 SemiBold
    $body=New-Text Muted 13 $null
    $body.Margin=(Thick 0 8 0 0)
    [void]$stack.Children.Add($title)
    [void]$stack.Children.Add($body)
    $button.Content=$stack
    Connect-PageButton $button $Page
    $script:windowState.ui[$TitleKey]=$title
    $script:windowState.ui[$BodyKey]=$body
    return $button
}
function New-PageHost {
    $panel=New-Object System.Windows.Controls.StackPanel
    $panel.Visibility='Collapsed'
    return $panel
}
function New-Body([string]$Key){
    $text=New-Text Text 16 $null
    $text.Margin=(Thick 0 0 0 8)
    $script:windowState.ui[$Key]=$text
    $hostPanel=New-PageHost
    [void]$hostPanel.Children.Add((New-Surface $text))
    return $hostPanel
}
function New-Surface($Child){
    $border=New-Object System.Windows.Controls.Border
    $border.CornerRadius=New-Object System.Windows.CornerRadius 22
    $border.Padding=(Thick 22 20 22 20)
    $border.BorderThickness=(Thick 1 1 1 1)
    $border.Margin=(Thick 0 0 0 8)
    Add-Role Surface $border | Out-Null
    $border.Child=$Child
    return $border
}

$script:windowState.buttonXaml=@'
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button">
  <Grid Background="Transparent">
    <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="12" Padding="{TemplateBinding Padding}">
      <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
    </Border>
    <Border x:Name="Hover" Background="#00000000" CornerRadius="12" IsHitTestVisible="False"/>
  </Grid>
  <ControlTemplate.Triggers>
    <Trigger Property="IsMouseOver" Value="True">
      <Setter TargetName="Hover" Property="Background" Value="#0E9CB090"/>
    </Trigger>
    <Trigger Property="IsPressed" Value="True">
      <Setter TargetName="Hover" Property="Background" Value="#289CB090"/>
    </Trigger>
    <Trigger Property="IsKeyboardFocused" Value="True">
      <Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource {x:Static SystemColors.HighlightBrushKey}}"/>
      <Setter TargetName="Bd" Property="BorderThickness" Value="3"/>
    </Trigger>
    <Trigger Property="IsEnabled" Value="False">
      <Setter TargetName="Bd" Property="Opacity" Value="0.55"/>
    </Trigger>
  </ControlTemplate.Triggers>
</ControlTemplate>
'@

$w=New-Object System.Windows.Window
# AUDIT: P0-11 D-19 - size from the work area so the window fits 1366x768 and
# 150-200% scaling; every page already scrolls inside $scroll.
$workArea=[System.Windows.SystemParameters]::WorkArea
$w.Width=[Math]::Min(1380,[Math]::Floor($workArea.Width*0.92))
$w.Height=[Math]::Min(880,[Math]::Floor($workArea.Height*0.92))
$w.MinWidth=[Math]::Min(900,$w.Width)
$w.MinHeight=[Math]::Min(600,$w.Height)
$w.WindowStartupLocation='CenterScreen'
$w.FontFamily=Get-Wtp20UiFont
$w.FontSize=15
$w.UseLayoutRounding=$true
$w.SnapsToDevicePixels=$true

$root=New-Object System.Windows.Controls.Grid
$root.Margin=(Thick 16 16 16 16)
# AUDIT: U16-UI - keyboard zoom and focus navigation. Keep WPF layout in device-independent units.
$w.UseLayoutRounding=$true
$w.SnapsToDevicePixels=$true
$root.LayoutTransform=[Windows.Media.ScaleTransform]::new(1.0,1.0)
$w.Add_PreviewKeyDown({
    param($sender,$eventArgs)
    if ($eventArgs.Key -eq 'F6') {
        $nav=$script:windowState.navButtons[$script:windowState.pageId]
        if ($nav -and !$nav.IsKeyboardFocusWithin) { [void]$nav.Focus() }
        else { [void]$script:windowState.pages[$script:windowState.pageId].MoveFocus([Windows.Input.TraversalRequest]::new([Windows.Input.FocusNavigationDirection]::First)) }
        $eventArgs.Handled=$true
        return
    }
    if ([Windows.Input.Keyboard]::Modifiers -ne [Windows.Input.ModifierKeys]::Control) { return }
    $zoom=$sender.Content.LayoutTransform.ScaleX
    switch ([string]$eventArgs.Key) {
        {$_ -in @('Add','OemPlus')} { $zoom+=0.1 }
        {$_ -in @('Subtract','OemMinus')} { $zoom-=0.1 }
        {$_ -in @('D0','NumPad0')} { $zoom=1 }
        default { return }
    }
    $zoom=[Math]::Max(0.8,[Math]::Min(1.5,[double]$zoom))
    $sender.Content.LayoutTransform=[Windows.Media.ScaleTransform]::new($zoom,$zoom)
    $eventArgs.Handled=$true
})
$left=New-Object System.Windows.Controls.ColumnDefinition
$left.Width=New-Object System.Windows.GridLength $(if($w.Width -lt 1100){216}else{252})
$right=New-Object System.Windows.Controls.ColumnDefinition
$right.Width=[System.Windows.GridLength]::new(1,[System.Windows.GridUnitType]::Star)
[void]$root.ColumnDefinitions.Add($left)
[void]$root.ColumnDefinitions.Add($right)

$rail=New-Object System.Windows.Controls.Border
$rail.CornerRadius=New-Object System.Windows.CornerRadius 22
$rail.Padding=(Thick 14 16 14 14)
$rail.BorderThickness=(Thick 1 1 1 1)
Add-Role Surface $rail | Out-Null
$railDock=New-Object System.Windows.Controls.DockPanel
$brand=New-Object System.Windows.Controls.StackPanel
$brand.Orientation='Horizontal'
$brand.Margin=(Thick 6 2 6 16)
[System.Windows.Controls.DockPanel]::SetDock($brand,'Top')
$mark=New-Object System.Windows.Controls.Border
$mark.Width=38;$mark.Height=38;$mark.CornerRadius=New-Object System.Windows.CornerRadius 19
$mark.Margin=(Thick 0 0 10 0)
Add-Role Raised $mark | Out-Null
$markText=New-Text Hero 18 Bold
$markText.Text='W'
$markText.HorizontalAlignment='Center'
$markText.VerticalAlignment='Center'
$mark.Child=$markText
$brandNames=New-Object System.Windows.Controls.StackPanel
$brandNames.VerticalAlignment='Center'
$brandTitle=New-Text Text 18 Bold
$brandTitle.Text='WinTunePro'
$brandSub=New-Text Muted 12 $null
[void]$brandNames.Children.Add($brandTitle)
[void]$brandNames.Children.Add($brandSub)
[void]$brand.Children.Add($mark)
[void]$brand.Children.Add($brandNames)

$chip=New-Object System.Windows.Controls.Border
$chip.CornerRadius=New-Object System.Windows.CornerRadius 14
$chip.Padding=(Thick 10 8 10 8)
$chip.Margin=(Thick 4 12 4 4)
$chip.BorderThickness=(Thick 1 1 1 1)
Add-Role Raised $chip | Out-Null
[System.Windows.Controls.DockPanel]::SetDock($chip,'Bottom')
$chipText=New-Text Muted 12 $null
$chip.Child=$chipText

$nav=New-Object System.Windows.Controls.StackPanel
foreach($item in @(
    @{Id='dashboard';Key='dashboard'},@{Id='analysis';Key='analysis'},@{Id='smart';Key='smartNav'},@{Id='optimize';Key='optimize'},
    @{Id='system';Key='systemNav'},@{Id='repair';Key='repair'},@{Id='power';Key='powerNav'},@{Id='measure';Key='measure'},@{Id='reports';Key='reports'},
    @{Id='gaming';Key='gaming'},@{Id='benchmark';Key='benchmark'},@{Id='recovery';Key='recovery'},
    @{Id='suiteSpec';Key='suiteSpec';Group=$true},@{Id='suiteDebloat';Key='suiteDebloat'},@{Id='suitePrivacy';Key='suitePrivacy'},
    @{Id='suiteBoot';Key='suiteBoot'},@{Id='suiteOem';Key='suiteOem'},@{Id='suiteShell';Key='suiteShell'},@{Id='suiteApps';Key='suiteApps'},
    @{Id='suiteAutomation';Key='suiteAutomation'},@{Id='suiteLibrary';Key='suiteLibrary'},@{Id='suiteHardening';Key='suiteHardening'},
    @{Id='suiteUsers';Key='suiteUsers'},@{Id='suiteBackup';Key='suiteBackup'},@{Id='suiteVoice';Key='suiteVoice'},@{Id='suiteCauses';Key='suiteCauses'},
    @{Id='settings';Key='settings'},@{Id='engineer';Key='engineer'}
)){
    if($item.Id -eq 'gaming'){
        $more=New-Text Muted 11 SemiBold
        $more.Margin=(Thick 12 12 8 4)
        $script:windowState.ui.More=$more
        [void]$nav.Children.Add($more)
    }
    if($item.ContainsKey('Group') -and $item.Group){
        $suiteGroup=New-Text Muted 11 SemiBold
        $suiteGroup.Margin=(Thick 12 12 8 4)
        $script:windowState.ui.SuiteGroup=$suiteGroup
        [void]$nav.Children.Add($suiteGroup)
    }
    $button=New-Button
    $button.Margin=(Thick 0 2 0 2)
    $id=$item.Id
    Connect-PageButton $button $id
    $script:windowState.navButtons[$id]=$button
    $script:windowState.ui['nav_'+$id]=$button
    [void]$nav.Children.Add($button)
}
$navScroll=New-Object System.Windows.Controls.ScrollViewer
$navScroll.VerticalScrollBarVisibility='Auto'
$navScroll.HorizontalScrollBarVisibility='Disabled'
$navScroll.Content=$nav
[void]$railDock.Children.Add($brand)
[void]$railDock.Children.Add($chip)
[void]$railDock.Children.Add($navScroll)
$rail.Child=$railDock
[System.Windows.Controls.Grid]::SetColumn($rail,0)

$main=New-Object System.Windows.Controls.DockPanel
$main.Margin=(Thick 18 2 4 0)
[System.Windows.Controls.Grid]::SetColumn($main,1)
$header=New-Object System.Windows.Controls.Grid
$header.Margin=(Thick 8 0 8 12)
[void]$header.ColumnDefinitions.Add([Windows.Controls.ColumnDefinition]::new())
$headerControlsColumn=[Windows.Controls.ColumnDefinition]::new()
$headerControlsColumn.Width=[Windows.GridLength]::Auto
[void]$header.ColumnDefinitions.Add($headerControlsColumn)
[System.Windows.Controls.DockPanel]::SetDock($header,'Top')
$headerRight=New-Object System.Windows.Controls.StackPanel
$headerRight.Orientation='Horizontal'
$headerRight.HorizontalAlignment='Right'
$headerRight.VerticalAlignment='Center'
[Windows.Controls.Grid]::SetColumn($headerRight,1)
$modeHost=New-Object System.Windows.Controls.Border
$modeHost.CornerRadius=New-Object System.Windows.CornerRadius 14
$modeHost.Padding=(Thick 4 4 4 4)
$modeHost.BorderThickness=(Thick 1 1 1 1)
$modeHost.Margin=(Thick 0 0 8 0)
Add-Role Raised $modeHost | Out-Null
$modeRow=[Windows.Controls.Grid]::new()
$modeRow.Width=198
for ($i=0; $i -lt 2; $i++) { [void]$modeRow.ColumnDefinitions.Add([Windows.Controls.ColumnDefinition]::new()) }
$modeMarker=[Windows.Controls.Border]::new()
$modeMarker.HorizontalAlignment='Left'
$modeMarker.Width=99
$modeMarker.CornerRadius=[Windows.CornerRadius]::new(10)
$modeMarker.IsHitTestVisible=$false
$modeMarker.RenderTransform=[Windows.Media.TranslateTransform]::new()
[Windows.Controls.Grid]::SetColumnSpan($modeMarker,2)
[void]$modeRow.Children.Add($modeMarker)
$standardButton=New-Button
$standardButton.Padding=(Thick 8 9 8 9)
$standardButton.HorizontalContentAlignment='Center'
$engineerButton=New-Button
$engineerButton.Padding=(Thick 8 9 8 9)
$engineerButton.HorizontalContentAlignment='Center'
[Windows.Controls.Grid]::SetColumn($engineerButton,1)
$standardButton.Add_Click({Set-Wtp20Mode 'standard' 'dashboard'})
$engineerButton.Add_Click({ Set-Wtp20Mode 'engineer' 'engineer' })
[void]$modeRow.Children.Add($standardButton)
[void]$modeRow.Children.Add($engineerButton)
$modeHost.Child=$modeRow
$languageButton=New-Button
$languageButton.Padding=(Thick 14 8 14 8)
$languageButton.Margin=(Thick 0 0 8 0)
Add-Role Raised $languageButton | Out-Null
$themeButton=New-Button
$themeButton.Width=40
$themeButton.Height=64
$themeButton.Padding=(Thick 0 0 0 0)
$themeButton.BorderThickness=(Thick 0 0 0 0)
$themeButton.Background=[System.Windows.Media.Brushes]::Transparent
$themeButton.HorizontalContentAlignment='Center'
$themeButton.BorderThickness=(Thick 0 0 0 0)
Initialize-Wtp20Lamp $themeButton
[void]$headerRight.Children.Add($modeHost)
[void]$headerRight.Children.Add($languageButton)
[void]$headerRight.Children.Add($themeButton)
$headerLeft=New-Object System.Windows.Controls.StackPanel
$headerLeft.VerticalAlignment='Center'
$headerLeft.IsHitTestVisible=$false
$eyebrow=New-Text Muted 12 SemiBold
$heading=New-Text Text 34 Bold
$heading.Margin=(Thick 0 2 0 0)
[void]$headerLeft.Children.Add($eyebrow)
[void]$headerLeft.Children.Add($heading)
[void]$header.Children.Add($headerRight)
[void]$header.Children.Add($headerLeft)

$scroll=New-Object System.Windows.Controls.ScrollViewer
$scroll.VerticalScrollBarVisibility='Auto'
$scroll.HorizontalScrollBarVisibility='Disabled'
$pageHost=New-Object System.Windows.Controls.Grid
$scroll.Content=$pageHost

$dashboard=New-PageHost
$hero=New-Object System.Windows.Controls.Border
$hero.CornerRadius=New-Object System.Windows.CornerRadius 22
$hero.Padding=(Thick 22 20 22 20)
$hero.BorderThickness=(Thick 1 1 1 1)
$hero.Margin=(Thick 6 0 6 8)
Add-Role Surface $hero | Out-Null
$heroGrid=New-Object System.Windows.Controls.Grid
$heroCol=New-Object System.Windows.Controls.ColumnDefinition
$heroCol.Width=New-Object System.Windows.GridLength 168
$heroRest=New-Object System.Windows.Controls.ColumnDefinition
$heroRest.Width=[System.Windows.GridLength]::new(1,[System.Windows.GridUnitType]::Star)
[void]$heroGrid.ColumnDefinitions.Add($heroCol)
[void]$heroGrid.ColumnDefinitions.Add($heroRest)
$ring=New-Object System.Windows.Controls.Border
$ring.Width=132;$ring.Height=132
$ring.CornerRadius=New-Object System.Windows.CornerRadius 66
$ring.BorderThickness=(Thick 0 0 0 0)
$ring.HorizontalAlignment='Center'
$ring.VerticalAlignment='Center'
$ringGrid=New-Object System.Windows.Controls.Grid
$ringGrid.Width=132;$ringGrid.Height=132
$ringTrack=New-Object System.Windows.Shapes.Ellipse
$ringTrack.Width=132;$ringTrack.Height=132;$ringTrack.StrokeThickness=8
$ringTrack.Fill=[System.Windows.Media.Brushes]::Transparent
$ringArc=New-Object System.Windows.Shapes.Ellipse
$ringArc.Width=132;$ringArc.Height=132;$ringArc.StrokeThickness=8
$ringArc.Fill=[System.Windows.Media.Brushes]::Transparent
$ringArc.StrokeStartLineCap='Round';$ringArc.StrokeEndLineCap='Round'
$ringArc.RenderTransform=New-Object System.Windows.Media.RotateTransform -90,66,66
$ringStack=New-Object System.Windows.Controls.StackPanel
$ringStack.VerticalAlignment='Center'
$ringStack.HorizontalAlignment='Center'
$ringValue=New-Text Hero 28 Bold
$ringValue.HorizontalAlignment='Center'
$ringValue.Text=[string][char]0x2014
$ringNote=New-Text Muted 12 $null
$ringNote.HorizontalAlignment='Center'
[void]$ringStack.Children.Add($ringValue)
[void]$ringStack.Children.Add($ringNote)
[void]$ringGrid.Children.Add($ringTrack)
[void]$ringGrid.Children.Add($ringArc)
[void]$ringGrid.Children.Add($ringStack)
$ring.Child=$ringGrid
$script:windowState.ringTrack=$ringTrack
$script:windowState.ringArc=$ringArc
$heroText=New-Object System.Windows.Controls.StackPanel
$heroText.VerticalAlignment='Center'
$heroText.Margin=(Thick 8 0 0 0)
$scoreLine=New-Text Muted 13 $null
$sentence=New-Text Hero 28 SemiBold
$sentence.Margin=(Thick 0 6 0 8)
$detail=New-Text Muted 14 $null
$actions=New-Object System.Windows.Controls.WrapPanel
$actions.Margin=(Thick 0 16 0 0)
$analyzeButton=New-Button
$analyzeButton.Padding=(Thick 18 10 18 10)
$analyzeButton.Margin=(Thick 0 0 8 8)
Add-Role Analyze $analyzeButton | Out-Null
$planButton=New-Button
$planButton.Padding=(Thick 18 10 18 10)
$planButton.Margin=(Thick 0 0 8 8)
Add-Role Raised $planButton | Out-Null
[void]$actions.Children.Add($analyzeButton)
[void]$actions.Children.Add($planButton)
[void]$heroText.Children.Add($scoreLine)
[void]$heroText.Children.Add($sentence)
[void]$heroText.Children.Add($detail)
[void]$heroText.Children.Add($actions)
[System.Windows.Controls.Grid]::SetColumn($heroText,1)
[void]$heroGrid.Children.Add($ring)
[void]$heroGrid.Children.Add($heroText)
$hero.Child=$heroGrid

$statusGrid=New-Object System.Windows.Controls.Primitives.UniformGrid
$statusGrid.Columns=4
$statusGrid.Margin=(Thick 0 6 0 6)
$cards=@{}
$cardPages=@{power='power';gpu='analysis';processes='analysis';restart='repair'}
foreach($name in @('power','gpu','processes','restart')){
    $cards[$name]=New-Card $cardPages[$name]
    [void]$statusGrid.Children.Add($cards[$name].Border)
}
$featureGrid=New-Object System.Windows.Controls.Primitives.UniformGrid
$featureGrid.Columns=4
[void]$featureGrid.Children.Add((New-Feature 'analysis' 'featureAnalysis' 'featureAnalysisBody'))
[void]$featureGrid.Children.Add((New-Feature 'optimize' 'featureOptimize' 'featureOptimizeBody'))
[void]$featureGrid.Children.Add((New-Feature 'repair' 'featureRepair' 'featureRepairBody'))
[void]$featureGrid.Children.Add((New-Feature 'power' 'featurePower' 'featurePowerBody'))
$plansToggle=New-Button
$plansToggle.HorizontalAlignment='Left'
$plansToggle.Margin=(Thick 6 4 6 4)
Add-Role Raised $plansToggle | Out-Null
$dashPlans=New-Object System.Windows.Controls.StackPanel
$dashPlans.Margin=(Thick 6 0 6 4)
$dashPlans.Visibility='Collapsed'
$dashUse=New-Button
$dashUse.HorizontalAlignment='Left'
$dashUse.Margin=(Thick 6 4 6 8)
$dashUse.Visibility='Collapsed'
$dashUse.IsEnabled=$false
$dashPowerStatus=New-Text Muted 13 $null
$dashPowerStatus.Margin=(Thick 6 0 6 7)
Add-Role Raised $dashUse | Out-Null
$plansHost=New-Object System.Windows.Controls.StackPanel
[void]$plansHost.Children.Add($plansToggle)
[void]$plansHost.Children.Add($dashUse)
[void]$plansHost.Children.Add($dashPowerStatus)
[void]$plansHost.Children.Add($dashPlans)
$script:windowState.ui.PlansToggle=$plansToggle
$script:windowState.ui.DashPlans=$dashPlans
$script:windowState.ui.DashUse=$dashUse
$suiteHome=New-Object System.Windows.Controls.StackPanel
$suiteHome.Margin=(Thick 6 12 6 4)
$suiteHomeHead=New-Text Hero 16 SemiBold
$suiteHomeHead.Margin=(Thick 6 0 6 6)
$suiteWrap=New-Object System.Windows.Controls.WrapPanel

# AUDIT: MIG-11 - the window script is split into parts of up to 800 lines. Each part is
# dot-sourced, so it runs in this script scope exactly as the lines did here, in this order.
. (Join-Path $PSScriptRoot 'ControlsUi.ps1')
. (Join-Path $PSScriptRoot 'RecoveryUi.ps1')
. (Join-Path $PSScriptRoot 'App.Pages.ps1')
. (Join-Path $PSScriptRoot 'App.Power.ps1')
. (Join-Path $PSScriptRoot 'App.Actions.ps1')
. (Join-Path $PSScriptRoot 'App.Events.ps1')

if ($SelfTest) { . (Join-Path $PSScriptRoot 'App.SelfTest.ps1'); return }

[void]$w.ShowDialog()
