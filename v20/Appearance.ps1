function Get-Wtp20Palette([string]$Theme) {
    # AUDIT: Z-15 - with Windows high contrast on, the system colors replace both themes.
    if ([System.Windows.SystemParameters]::HighContrast) {
        $hex={ param($Color) '#{0:X2}{1:X2}{2:X2}' -f $Color.R,$Color.G,$Color.B }
        $colors=[System.Windows.SystemColors]
        $window=& $hex $colors::WindowColor
        $text=& $hex $colors::WindowTextColor
        return @{Shell=$window;Surface=$window;Raised=(& $hex $colors::ControlColor);Text=$text;Muted=$text;Hero=$text;Line=$text
            Sage=(& $hex $colors::HighlightColor);OnSage=(& $hex $colors::HighlightTextColor)}
    }
    if ($Theme -eq 'dark') {
        return @{Shell='#213030';Surface='#263738';Raised='#304344';Text='#F2ECDA';Muted='#D5E4DB';Hero='#E5CF95';Line='#486061';Sage='#B1CCAA';OnSage='#21332A'}
    }
    # AUDIT: NF-05 - warm beige restored; the grayish-white shell was too bright at full screen.
    return @{Shell='#E9D6A3';Surface='#F4E7C5';Raised='#EDDDB3';Text='#302D20';Muted='#403923';Hero='#574326';Line='#B6A579';Sage='#465A37';OnSage='#F8EDCD'}
}

function Get-Wtp20WindowsBuild {
    # AUDIT: Z-09 - Windows by build number (Windows 11 is 22000 or later); ProductName on
    # Windows 11 still says "Windows 10".
    try {
        $build=[int](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name CurrentBuildNumber -ErrorAction Stop).CurrentBuildNumber
        if ($build -gt 0) { return $build }
    } catch { $null=$_ }
    return [Environment]::OSVersion.Version.Build
}

function Get-Wtp20SystemTheme {
    # AUDIT: Z-15 - the first start follows the Windows app theme (AppsUseLightTheme: 0 = dark).
    try {
        $value=(Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme
        if ([int]$value -eq 0) { return 'dark' }
    } catch { $null=$_ }
    return 'light'
}

function Get-Wtp20UiFont {
    # AUDIT: Z-15 - Segoe UI Variable on Windows 11 when installed, Segoe UI otherwise.
    if ((Get-Wtp20WindowsBuild) -ge 22000) {
        foreach ($family in [System.Windows.Media.Fonts]::SystemFontFamilies) {
            if ($family.Source -eq 'Segoe UI Variable Text') { return 'Segoe UI Variable Text, Segoe UI' }
        }
    }
    return 'Segoe UI'
}

function Set-Wtp20Motion($Target,$Property,[double]$To,[int]$Duration,[int]$Delay=0) {
    $animation=[Windows.Media.Animation.DoubleAnimation]::new()
    $animation.To=$To
    $animation.Duration=[Windows.Duration]::new([TimeSpan]::FromMilliseconds($Duration))
    $animation.BeginTime=[TimeSpan]::FromMilliseconds($Delay)
    $animation.EasingFunction=[Windows.Media.Animation.CubicEase]::new()
    $Target.BeginAnimation($Property,$animation)
}

function Initialize-Wtp20Lamp($Button) {
    $Button.Background=[Windows.Media.Brushes]::Transparent
    $Button.BorderThickness=[Windows.Thickness]::new(0)
    $Button.Template=[Windows.Markup.XamlReader]::Parse(@'
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                 xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button">
  <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
</ControlTemplate>
'@)
    $art=[Windows.Markup.XamlReader]::Parse(@'
<Canvas xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Width="34" Height="56" Background="Transparent">
  <Path x:Name="Glass" StrokeThickness="1.25" StrokeLineJoin="Round"
        Data="M 11,23 C 11,20 6,17 6,12 C 6,5 11,2 17,2 C 23,2 28,5 28,12 C 28,17 23,20 23,23 Q 17,26 11,23 Z"/>
  <Path x:Name="Filament" StrokeThickness="1.1" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
        Data="M 10,12 Q 10,7 14,6 M 15,23 L 13,17 M 19,23 L 21,17"/>
  <Path x:Name="Base" StrokeThickness="1.25" Data="M 11,23 Q 17,25 23,23 L 23,29 Q 17,34 11,29 Z"/>
  <Path x:Name="Cord" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
        Data="M 17,31 L 17,49"/>
  <Ellipse x:Name="Knot" Canvas.Left="14.8" Canvas.Top="47.2" Width="4.4" Height="4.4"/>
</Canvas>
'@)
    $Button.Content=$art
    $script:windowState.lamp=@{Art=$art;Drag=$false;Start=0.0}
    foreach ($part in @('Glass','Filament','Base','Cord','Knot')) {
        $script:windowState.lamp[$part]=$art.FindName($part)
    }
    $stretch=[Windows.Media.ScaleTransform]::new(1,1,17,31)
    $script:windowState.lamp.Stretch=$stretch
    $script:windowState.lamp.Cord.RenderTransform=$stretch
    $script:windowState.lamp.Knot.RenderTransform=$stretch
    $Button.Add_PreviewMouseLeftButtonDown({
        param($sender,$e)
        $point=$e.GetPosition($script:windowState.lamp.Art)
        if ($point.Y -lt 31 -or $point.Y -gt 61 -or $point.X -lt 6 -or $point.X -gt 28) { return }
        if (!$sender.CaptureMouse()) { return }
        $script:windowState.lamp.Drag=$true
        $script:windowState.lamp.Start=$point.Y
        $e.Handled=$true
        [void]$sender.Focus()
    })
    $Button.Add_PreviewMouseMove({
        param($sender,$e)
        if (!$script:windowState.lamp.Drag) { return }
        $pull=$e.GetPosition($script:windowState.lamp.Art).Y-$script:windowState.lamp.Start
        $script:windowState.lamp.Stretch.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty,$null)
        $script:windowState.lamp.Stretch.ScaleY=1+[math]::Min(0.55,[math]::Max(0,$pull/39))
    })
    $Button.Add_PreviewMouseLeftButtonUp({
        param($sender,$e)
        if (!$script:windowState.lamp.Drag) { return }
        $e.Handled=$true
        $script:windowState.lamp.Drag=$false
        $sender.ReleaseMouseCapture()
        Set-Wtp20ThemeChoice
    })
    $Button.Add_LostMouseCapture({
        if (!$script:windowState.lamp.Drag) { return }
        $script:windowState.lamp.Drag=$false
        Set-Wtp20Motion $script:windowState.lamp.Stretch ([Windows.Media.ScaleTransform]::ScaleYProperty) 1 180
    })
}

function Update-Wtp20Lamp([bool]$Dark,[bool]$Animate) {
    $lamp=$script:windowState.lamp
    $lamp.Glass.Fill=Brush $(if ($Dark) {'#33484A'} else {'#EAF1AE'})
    $lamp.Glass.Stroke=Brush $(if ($Dark) {'#ADC3C0'} else {'#3C402B'})
    $lamp.Filament.Stroke=Brush $(if ($Dark) {'#D1DBD3'} else {'#687544'})
    $lamp.Base.Fill=Brush $(if ($Dark) {'#657777'} else {'#AEAA98'})
    $lamp.Base.Stroke=$lamp.Glass.Stroke
    $lamp.Cord.Stroke=$lamp.Glass.Stroke
    $lamp.Cord.Data=[Windows.Media.Geometry]::Parse($(if ($Dark) {'M 17,31 L 17,49'} else {'M 17,31 C 23,37 11,43 17,49'}))
    $lamp.Knot.Fill=$lamp.Glass.Stroke
    $lamp.Glass.Opacity=$(if ($Dark) {0.72} else {1})
    if ($Animate) {
        if (!$lamp.Drag) {
            $length=[math]::Max(1.20,$lamp.Stretch.ScaleY)
            $lamp.Stretch.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty,$null)
            $lamp.Stretch.ScaleY=$length
            Set-Wtp20Motion $lamp.Stretch ([Windows.Media.ScaleTransform]::ScaleYProperty) 1 300
        }
    }
}
