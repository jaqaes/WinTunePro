function Add-Wtp20Flower($Canvas,[double]$X,[double]$Height,[double]$Size,[double]$Lean,[string]$Color,[int]$Delay) {
    $root=[Windows.Controls.Canvas]::new()
    [Windows.Controls.Canvas]::SetLeft($root,$X)
    [Windows.Controls.Canvas]::SetTop($root,355)
    [void]$Canvas.Children.Add($root)
    $stem=[Windows.Shapes.Path]::new()
    $stem.Data=[Windows.Media.Geometry]::Parse(
        [string]::Format([Globalization.CultureInfo]::InvariantCulture,'M 0,0 Q {0},{1} {2},{3}',($Lean*0.1),(-$Height*0.6),$Lean,(-$Height)))
    $stem.Stroke=Brush '#866B65'
    $stem.StrokeThickness=1.65
    $stem.Opacity=0
    $stem.RenderTransform=[Windows.Media.ScaleTransform]::new(1,0)
    [void]$root.Children.Add($stem)
    Set-Wtp20Motion $stem ([Windows.UIElement]::OpacityProperty) 0.9 630 $Delay
    Set-Wtp20Motion $stem.RenderTransform ([Windows.Media.ScaleTransform]::ScaleYProperty) 1 710 $Delay

    for ($i=1;$i -le 4;$i++) {
        $leaf=[Windows.Shapes.Path]::new()
        $leaf.Data=[Windows.Media.Geometry]::Parse('M 0,0 C 4,-13 16,-17 25,-15 C 21,-6 11,2 0,0 Z')
        $leaf.Fill=Brush $(if ($i % 2) {'#526259'} else {'#6C6A57'})
        $leaf.RenderTransform=[Windows.Media.ScaleTransform]::new([math]::Pow(-1,$i)*(0.7+$Size/45),0.88)
        $leaf.Opacity=0
        [Windows.Controls.Canvas]::SetTop($leaf,(-$Height*(0.18+0.14*$i)))
        [Windows.Controls.Canvas]::SetLeft($leaf,($Lean*0.65*($i/4)))
        [void]$root.Children.Add($leaf)
        Set-Wtp20Motion $leaf ([Windows.UIElement]::OpacityProperty) 0.9 650 ($Delay+190+$i*75)
    }

    $head=[Windows.Controls.Canvas]::new()
    [Windows.Controls.Canvas]::SetLeft($head,$Lean)
    [Windows.Controls.Canvas]::SetTop($head,(-$Height))
    $head.RenderTransform=[Windows.Media.ScaleTransform]::new(0.2,0.2)
    $head.Opacity=0
    [void]$root.Children.Add($head)
    $halo=[Windows.Shapes.Ellipse]::new()
    $halo.Width=4.4*$Size
    $halo.Height=$halo.Width
    $glow=[Windows.Media.RadialGradientBrush]::new()
    [void]$glow.GradientStops.Add([Windows.Media.GradientStop]::new([Windows.Media.ColorConverter]::ConvertFromString('#5ABD5266'),0))
    [void]$glow.GradientStops.Add([Windows.Media.GradientStop]::new([Windows.Media.Colors]::Transparent,1))
    $halo.Fill=$glow
    [Windows.Controls.Canvas]::SetLeft($halo,(-$halo.Width/2))
    [Windows.Controls.Canvas]::SetTop($halo,(-$halo.Height/2))
    [void]$head.Children.Add($halo)
    for ($i=0;$i -lt 7;$i++) {
        $petal=[Windows.Shapes.Ellipse]::new()
        $petal.Width=$Size*0.51
        $petal.Height=$Size*0.95
        $petal.Fill=Brush $Color
        $petal.Opacity=0.83
        [Windows.Controls.Canvas]::SetLeft($petal,(-$petal.Width/2))
        [Windows.Controls.Canvas]::SetTop($petal,(-$petal.Height*0.88))
        $petal.RenderTransform=[Windows.Media.RotateTransform]::new($i*360/7,($petal.Width/2),($petal.Height*0.88))
        [void]$head.Children.Add($petal)
    }
    $center=[Windows.Shapes.Ellipse]::new()
    $center.Width=$Size*0.34
    $center.Height=$center.Width
    $center.Fill=Brush '#F7CE9F'
    [Windows.Controls.Canvas]::SetLeft($center,(-$center.Width/2))
    [Windows.Controls.Canvas]::SetTop($center,(-$center.Height/2))
    [void]$head.Children.Add($center)
    Set-Wtp20Motion $head ([Windows.UIElement]::OpacityProperty) 1 700 ($Delay+500)
    Set-Wtp20Motion $head.RenderTransform ([Windows.Media.ScaleTransform]::ScaleXProperty) 1 770 ($Delay+500)
    Set-Wtp20Motion $head.RenderTransform ([Windows.Media.ScaleTransform]::ScaleYProperty) 1 770 ($Delay+500)
}

function Show-Wtp20StartChoices {
    $intro=$script:windowState.intro
    if ($intro.Choice.Visibility -eq 'Visible') { return }
    $intro.Bloom.Visibility='Collapsed'
    $intro.Choice.Visibility='Visible'
    $intro.Modern.IsDefault=$true
    [void]$intro.Modern.Focus()
    $intro.Choice.Opacity=0
    Set-Wtp20Motion $intro.Choice ([Windows.UIElement]::OpacityProperty) 1 230
}

function Show-Wtp20Startup([string]$CaptureFolder,[string]$TestKey) {
    $window=[Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WinTunePro 20" Width="736" Height="435" ResizeMode="NoResize"
        WindowStartupLocation="CenterScreen" Background="#202B2B" Foreground="#F2ECDA" FontFamily="Segoe UI">
  <Grid>
    <Grid x:Name="Bloom">
      <Grid.Background>
        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
          <GradientStop Color="#172827" Offset="0"/><GradientStop Color="#272729" Offset="0.54"/><GradientStop Color="#35242E" Offset="1"/>
        </LinearGradientBrush>
      </Grid.Background>
      <Viewbox Stretch="UniformToFill" ClipToBounds="True">
        <Canvas x:Name="Garden" Width="720" Height="396" ClipToBounds="True"/>
      </Viewbox>
      <StackPanel x:Name="Brand" Opacity="0" HorizontalAlignment="Center" VerticalAlignment="Top" Margin="20,46,20,0">
        <TextBlock Text="WinTunePro" FontFamily="Georgia" FontSize="54" Foreground="#F9EACD" HorizontalAlignment="Center"/>
        <TextBlock x:Name="Welcome" FontSize="15" Foreground="#DECABC" HorizontalAlignment="Center" Margin="0,6,0,0"/>
      </StackPanel>
      <Button x:Name="Start" MinWidth="118" Padding="16,6" Margin="0,0,0,19" HorizontalAlignment="Center" Opacity="0" IsEnabled="False"
              VerticalAlignment="Bottom" Background="#354845" Foreground="#F9EACD" BorderBrush="#70867D"/>
      <Button x:Name="Skip" Padding="8,6" Margin="0,0,16,19" HorizontalAlignment="Right"
              VerticalAlignment="Bottom" Background="#392D35" Foreground="#F9EACD" BorderBrush="#795F6E"/>
    </Grid>
    <StackPanel x:Name="Choice" Visibility="Collapsed" Width="350" VerticalAlignment="Center">
      <TextBlock Text="WinTunePro" FontFamily="Georgia" FontSize="46" Foreground="#F9EACD" HorizontalAlignment="Center"/>
      <TextBlock x:Name="Prompt" FontSize="16" HorizontalAlignment="Center" Margin="0,9,0,25"/>
      <Button x:Name="Modern" Padding="14,12" Margin="0,0,0,10" Background="#B1CCAA" Foreground="#21332A" FontWeight="SemiBold"/>
      <Button x:Name="Console" Padding="14,12" Background="#304344" Foreground="#F2ECDA" BorderBrush="#486061"/>
    </StackPanel>
  </Grid>
</Window>
'@)
    $script:windowState.intro=@{Window=$window;Result=$null;Capture=$CaptureFolder;TestKey=$TestKey;TestStage=0;TestError=$null}
    foreach ($name in @('Bloom','Garden','Brand','Welcome','Start','Skip','Choice','Prompt','Modern','Console')) {
        $script:windowState.intro[$name]=$window.FindName($name)
    }
    $script:windowState.intro.Welcome.Text=$script:windowState.t.introWelcome
    $script:windowState.intro.Start.Content=$script:windowState.t.introStart
    $script:windowState.intro.Skip.Content=$script:windowState.t.introSkip
    $script:windowState.intro.Prompt.Text=$script:windowState.t.start
    $script:windowState.intro.Modern.Content=$script:windowState.t.modern
    $script:windowState.intro.Console.Content=$script:windowState.t.legacy
    $script:windowState.intro.Modern.Add_Click({$script:windowState.intro.Result='modern';$script:windowState.intro.Window.Close()})
    $script:windowState.intro.Console.Add_Click({$script:windowState.intro.Result='console';$script:windowState.intro.Window.Close()})
    $script:windowState.intro.Start.Add_Click({Show-Wtp20StartChoices})
    $script:windowState.intro.Skip.Add_Click({Show-Wtp20StartChoices})
    $window.Add_PreviewKeyDown({
        param($sender,$e)
        if ($script:windowState.intro.Bloom.Visibility -eq 'Visible' -and $e.Key -in @('Escape','Return')) {
            $e.Handled=$true
            if ($e.Key -eq 'Escape' -or $script:windowState.intro.Start.IsEnabled) { Show-Wtp20StartChoices }
        }
    })
    $window.Add_ContentRendered({
        [void]$script:windowState.intro.Skip.Focus()
        $garden=$script:windowState.intro.Garden
        Add-Wtp20Flower $garden 71 139 18 -10 '#B96981' 180
        Add-Wtp20Flower $garden 126 200 24 16 '#D9879B' 80
        Add-Wtp20Flower $garden 192 111 18 -5 '#BE7286' 280
        Add-Wtp20Flower $garden 258 151 22 -19 '#CB7889' 220
        Add-Wtp20Flower $garden 336 90 17 6 '#A8657B' 370
        Add-Wtp20Flower $garden 416 110 19 15 '#BE7286' 290
        Add-Wtp20Flower $garden 504 141 24 -12 '#CD7780' 120
        Add-Wtp20Flower $garden 574 202 31 20 '#DE8C9D' 0
        Add-Wtp20Flower $garden 647 125 19 10 '#BF7389' 210
        foreach ($point in @(@(65,170),@(108,127),@(182,177),@(218,247),@(289,160),@(365,224),@(465,184),@(545,133),@(604,212),@(662,163))) {
            $spark=[Windows.Shapes.Ellipse]::new()
            $spark.Width=3
            $spark.Height=3
            $spark.Fill=Brush '#E9A7AB'
            $spark.Opacity=0
            [Windows.Controls.Canvas]::SetLeft($spark,$point[0])
            [Windows.Controls.Canvas]::SetTop($spark,$point[1])
            [void]$garden.Children.Add($spark)
            Set-Wtp20Motion $spark ([Windows.UIElement]::OpacityProperty) 0.5 680 (420+($point[0]%3)*130)
        }
        $appear=[Windows.Media.Animation.DoubleAnimation]::new(0,1,[Windows.Duration]::new([TimeSpan]::FromMilliseconds(640)))
        $appear.BeginTime=[TimeSpan]::FromMilliseconds(940)
        $appear.EasingFunction=[Windows.Media.Animation.CubicEase]::new()
        $appear.Add_Completed({
            $script:windowState.intro.Start.IsEnabled=$true
            Set-Wtp20Motion $script:windowState.intro.Start ([Windows.UIElement]::OpacityProperty) 1 200
        })
        $script:windowState.intro.Brand.BeginAnimation([Windows.UIElement]::OpacityProperty,$appear)
        if ($script:windowState.intro.Capture) { $script:windowState.intro.Timer.Start() }
    })
    if ($CaptureFolder) {
        $script:windowState.intro.Timer=[Windows.Threading.DispatcherTimer]::new()
        $script:windowState.intro.Timer.Interval=[TimeSpan]::FromMilliseconds(2150)
        $script:windowState.intro.Timer.Add_Tick({
            try {
                if ($script:windowState.intro.TestStage -eq 0) {
                    if ($script:windowState.intro.Brand.Opacity -lt 0.9 -or $script:windowState.intro.Choice.Visibility -ne 'Collapsed') {
                        throw "startup_animation opacity=$($script:windowState.intro.Brand.Opacity) choice=$($script:windowState.intro.Choice.Visibility)"
                    }
                    Save-Wtp20StartupImage 'startup.png'
                    $window=$script:windowState.intro.Window
                    $key=[Windows.Input.Key]$script:windowState.intro.TestKey
                    $source=[Windows.PresentationSource]::FromVisual($window)
                    $event=[Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice,$source,0,$key)
                    $event.RoutedEvent=[Windows.Input.Keyboard]::PreviewKeyDownEvent
                    $window.RaiseEvent($event)
                    $script:windowState.intro.TestStage=1
                    $script:windowState.intro.Timer.Interval=[TimeSpan]::FromMilliseconds(330)
                    return
                }
                if ($script:windowState.intro.Choice.Visibility -ne 'Visible' -or !$script:windowState.intro.Modern.IsDefault) { throw 'startup_skip' }
                Save-Wtp20StartupImage 'startup-choice.png'
                $script:windowState.intro.Modern.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            } catch {
                $script:windowState.intro.TestError=$_.Exception.Message
                $script:windowState.intro.Window.Close()
            }
        })
    }
    [void]$window.ShowDialog()
    if ($CaptureFolder) {
        $script:windowState.intro.Timer.Stop()
        if ($script:windowState.intro.TestError -or $script:windowState.intro.Result -ne 'modern') { throw "startup_test_failed: $($script:windowState.intro.TestError)" }
    }
    return $script:windowState.intro.Result
}

function Save-Wtp20StartupImage([string]$Name) {
    $intro=$script:windowState.intro
    $window=$intro.Window
    [void][IO.Directory]::CreateDirectory($intro.Capture)
    $visual=$window.Content
    $bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$visual.ActualWidth,[int]$visual.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($visual)
    $encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $file=[IO.File]::Create((Join-Path $intro.Capture $Name))
    try { $encoder.Save($file) } finally { $file.Dispose() }
}
