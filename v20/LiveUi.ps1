# AUDIT: NF-01 D-01 D-18 - live tiles on the dashboard. A background sampler (Sampler.ps1) fills
# one synchronized table; a 1-second timer paints it only while the dashboard is visible, so a
# slow counter never blocks the window. Every value carries its read time: an old value is dimmed
# and marked instead of being shown as current. A minimized window pauses the sampler.
# Dot-sourced into App.ps1.

function Get-Wtp20LiveAge([string]$Key) {
    # Seconds since the reading stamped in $Key (UTC ticks); $null when it never came.
    if (!$script:windowState.live -or !$script:windowState.live.ContainsKey($Key)) { return $null }
    return ([DateTime]::UtcNow.Ticks-[long]$script:windowState.live[$Key])/[double][TimeSpan]::TicksPerSecond
}

function New-Wtp20LiveTile([bool]$Chart) {
    $border=New-Object System.Windows.Controls.Border
    $border.CornerRadius=New-Object System.Windows.CornerRadius 12
    $border.BorderThickness=(Thick 1 1 1 1)
    $border.Padding=(Thick 16 12 16 10)
    $border.Margin=(Thick 6 6 6 6)
    $border.MinHeight=112
    Add-Role Surface $border | Out-Null
    $stack=New-Object System.Windows.Controls.StackPanel
    $caption=New-Text Muted 11 SemiBold
    $value=New-Text Hero 22 SemiBold
    $value.Margin=(Thick 0 6 0 2)
    $sub=New-Text Muted 12 $null
    [void]$stack.Children.Add($caption)
    [void]$stack.Children.Add($value)
    [void]$stack.Children.Add($sub)
    $canvas=$null
    $line=$null
    if ($Chart) {
        $canvas=New-Object System.Windows.Controls.Canvas
        $canvas.Height=30
        $canvas.Margin=(Thick 0 6 0 0)
        $canvas.ClipToBounds=$true
        $line=New-Object System.Windows.Shapes.Polyline
        $line.StrokeThickness=1.6
        $line.StrokeLineJoin=[System.Windows.Media.PenLineJoin]::Round
        [void]$canvas.Children.Add($line)
        [void]$stack.Children.Add($canvas)
        $script:windowState.liveCharts=@($script:windowState.liveCharts)+$line
    }
    $border.Child=$stack
    return @{Border=$border;Stack=$stack;Caption=$caption;Value=$value;Sub=$sub;Canvas=$canvas;Line=$line}
}

function Set-Wtp20LiveValue($Tile,[string]$Value,[string]$Sub,[bool]$Stale) {
    $Tile.Value.Text=$Value
    $Tile.Sub.Text=$Sub
    $Tile.Value.Opacity=$(if ($Stale) { 0.45 } else { 1.0 })
    if ($Tile.Line) { $Tile.Line.Opacity=$(if ($Stale) { 0.35 } else { 1.0 }) }
}

function Set-Wtp20LiveChart($Tile,[string]$Key,[switch]$AutoScale) {
    # Last 60 seconds by timestamp, including irregular sampling intervals.
    if (!$Tile.Line) { return }
    if (!$Tile.Line.Stroke -and $script:windowState.brush.ContainsKey('Sage')) { $Tile.Line.Stroke=$script:windowState.brush.Sage }
    $width=[double]$Tile.Canvas.ActualWidth
    $height=[double]$Tile.Canvas.Height
    $points=New-Object System.Windows.Media.PointCollection
    $end=[DateTime]::UtcNow.Ticks
    $length=[TimeSpan]::FromSeconds(60).Ticks
    # AUDIT: RC2-04 - one plain loop instead of two pipelines: this runs for every tile on each redraw.
    $samples=New-Object System.Collections.Generic.List[object]
    $highest=0.0
    foreach ($sample in @($script:windowState.live[$Key])) {
        if (!$sample -or $sample.Ticks -lt $end-$length) { continue }
        $samples.Add($sample)
        if ([double]$sample.Value -gt $highest) { $highest=[double]$sample.Value }
    }
    $top=if ($AutoScale -and $samples.Count) { [math]::Max(1.0,$highest) } else { 100.0 }
    if ($width -gt 0 -and $samples.Count -gt 1) {
        foreach ($sample in $samples) {
            $level=[math]::Min($top,[math]::Max(0.0,[double]$sample.Value))
            $x=$width*(1.0-($end-$sample.Ticks)/[double]$length)
            $points.Add([System.Windows.Point]::new($x,$height-1-($height-2)*$level/$top))
        }
    }
    $Tile.Line.Points=$points
}

function Get-Wtp20LiveMissing([string]$Name) {
    # Text for a tile without a reading: damaged counters, no device, other error, or still waiting.
    $kind=$(if ($script:windowState.live.ContainsKey($Name+'Error')) { [string]$script:windowState.live[$Name+'Error'] } else { '' })
    if ($kind -eq 'class_missing') { return $script:windowState.t.liveClassMissing }
    if ($kind -eq 'no_data') { return $script:windowState.t.liveNoData }
    if ($kind) { return $script:windowState.t.liveUnavailable }
    return $script:windowState.t.liveWaiting
}

function Update-Wtp20LiveTexts {
    if (!$script:windowState.liveTiles) { return }
    foreach ($pair in @(@('cpu','liveCpu'),@('ram','liveRam'),@('gpu','liveGpu'),@('disk','liveDisk'),@('net','liveNet'),@('power','livePower'),@('screen','liveScreen'),@('game','liveGameCard'))) {
        $script:windowState.liveTiles[$pair[0]].Caption.Text=$script:windowState.t.($pair[1])
    }
    foreach ($tile in $script:windowState.liveTiles.Values) {
        [System.Windows.Automation.AutomationProperties]::SetName($tile.Border,[string]$tile.Caption.Text)
        if ($tile.Canvas) { $tile.Canvas.ToolTip=$script:windowState.t.liveChartTip }
    }
    if ($script:windowState.liveGameButton) { $script:windowState.liveGameButton.Content=$script:windowState.t.liveGameMode }
    if ($script:windowState.pageId -eq 'power') { Update-Wtp20PowerModePanel }
    Update-Wtp20StatusBar
    if ($script:windowState.smartGoalBox) {
        $script:windowState.smartGoalLabel.Text=$script:windowState.t.smartGoalLabel
        foreach ($item in @($script:windowState.smartGoalBox.Items)) { $item.Content=[string]$script:windowState.t.('smartGoal'+$item.Tag) }
    }
    Update-Wtp20LiveTiles
}

function Update-Wtp20LiveTiles {
    if (!$script:windowState.liveTiles) { return }
    $tiles=$script:windowState.liveTiles
    if ($script:windowState.liveGrid.ActualWidth -gt 0) { $script:windowState.liveGrid.Columns=[Math]::Max(1,[Math]::Min(4,[int][Math]::Floor($script:windowState.liveGrid.ActualWidth/205))) }
    $dash=[string][char]0x2014
    $dot=' '+[char]0x00B7+' '
    $stopped=!$script:windowState.live -or !$script:windowState.liveAsync -or $script:windowState.liveAsync.IsCompleted
    if ($stopped) {
        foreach ($tile in $tiles.Values) { Set-Wtp20LiveValue $tile $dash $script:windowState.t.liveOff $true }
        if ($script:windowState.liveGameButton) { $script:windowState.liveGameButton.Visibility='Collapsed' }
        return
    }
    # Processor: Task Manager's utility value, the effective clock and the performance limit.
    $age=Get-Wtp20LiveAge 'CpuAt'
    if ($null -eq $age) { Set-Wtp20LiveValue $tiles.cpu $dash (Get-Wtp20LiveMissing 'Cpu') $false }
    else {
        $stale=$age -gt 3
        $limit=$script:windowState.live['CpuLimit']
        $parts=New-Object System.Collections.Generic.List[string]
        if ($stale) { [void]$parts.Add(($script:windowState.t.liveStale -f [int]$age)) }
        else {
            if ($null -ne $script:windowState.live['CpuClock']) { [void]$parts.Add(('{0:0.00} GHz' -f [double]$script:windowState.live['CpuClock'])) }
            if ($null -ne $limit -and [int]$limit -lt 100) { [void]$parts.Add(($script:windowState.t.liveCpuLimited -f [int]$limit)) }
            elseif ($null -ne $limit) { [void]$parts.Add($script:windowState.t.liveCpuFull) }
        }
        Set-Wtp20LiveValue $tiles.cpu ('{0}%' -f [int]$script:windowState.live['Cpu']) ($parts -join $dot) $stale
    }
    Set-Wtp20LiveChart $tiles.cpu 'HistCpu'
    # Memory: in use of total; the chart shows the share in use.
    $age=Get-Wtp20LiveAge 'RamAt'
    if ($null -eq $age) { Set-Wtp20LiveValue $tiles.ram $dash (Get-Wtp20LiveMissing 'Ram') $false }
    else {
        $stale=$age -gt 3
        $sub=if ($stale) { $script:windowState.t.liveStale -f [int]$age } else { $script:windowState.t.liveRamFree -f [math]::Round([double]$script:windowState.live['RamFree']) }
        Set-Wtp20LiveValue $tiles.ram ($script:windowState.t.liveRamValue -f $script:windowState.live['RamUsedGb'],$script:windowState.live['RamTotalGb']) $sub $stale
    }
    Set-Wtp20LiveChart $tiles.ram 'HistRam'
    # Graphics: the busiest engine, VRAM in use and the temperature when the driver reports it.
    $age=Get-Wtp20LiveAge 'GpuAt'
    if ($null -eq $age) { Set-Wtp20LiveValue $tiles.gpu $dash (Get-Wtp20LiveMissing 'Gpu') $false }
    else {
        $stale=$age -gt 6
        $parts=New-Object System.Collections.Generic.List[string]
        if ($stale) { [void]$parts.Add(($script:windowState.t.liveStale -f [int]$age)) }
        else {
            if ($null -ne $script:windowState.live['VramUsedMb']) { [void]$parts.Add(($script:windowState.t.liveGpuVram -f [int]$script:windowState.live['VramUsedMb'])) }
            $tempAge=Get-Wtp20LiveAge 'GpuTempAt'
            if ($null -ne $tempAge -and $tempAge -le 15) { [void]$parts.Add(('{0} {1}C' -f [int]$script:windowState.live['GpuTemp'],[char]0x00B0)) }
            if (!$parts.Count) { [void]$parts.Add($script:windowState.t.liveGpuLoad) }
        }
        Set-Wtp20LiveValue $tiles.gpu ('{0}%' -f [int]$script:windowState.live['Gpu']) ($parts -join $dot) $stale
    }
    Set-Wtp20LiveChart $tiles.gpu 'HistGpu'
    # Disk: active time of the busiest disk and the transfer of all disks.
    $age=Get-Wtp20LiveAge 'DiskAt'
    if ($null -eq $age) { Set-Wtp20LiveValue $tiles.disk $dash (Get-Wtp20LiveMissing 'Disk') $false }
    else {
        $stale=$age -gt 6
        $sub=if ($stale) { $script:windowState.t.liveStale -f [int]$age } else { $script:windowState.t.liveDiskMBps -f $script:windowState.live['DiskMBps'] }
        Set-Wtp20LiveValue $tiles.disk ('{0}%' -f [int]$script:windowState.live['Disk']) $sub $stale
    }
    Set-Wtp20LiveChart $tiles.disk 'HistDisk'
    # Network: download and upload of the busiest adapter; the chart scales to its own peak.
    $age=Get-Wtp20LiveAge 'NetAt'
    if ($null -eq $age) { Set-Wtp20LiveValue $tiles.net $dash (Get-Wtp20LiveMissing 'Net') $false }
    else {
        $stale=$age -gt 6
        $sub=if ($stale) { $script:windowState.t.liveStale -f [int]$age } else { $script:windowState.t.liveNetUp -f $script:windowState.live['NetUp'] }
        Set-Wtp20LiveValue $tiles.net ($script:windowState.t.liveNetDown -f $script:windowState.live['NetDown']) $sub $stale
    }
    Set-Wtp20LiveChart $tiles.net 'HistNet' -AutoScale
    Update-Wtp20DashboardFacts
    # Power: source and battery, battery saver, plan or power mode.
    $age=Get-Wtp20LiveAge 'PowerAt'
    if ($null -eq $age -or !$script:windowState.live['Power']) { Set-Wtp20LiveValue $tiles.power $dash (Get-Wtp20LiveMissing 'Power') $false }
    else {
        $power=$script:windowState.live['Power']
        $value=switch ([string]$power.Source) { 'ac' { $script:windowState.t.livePowerAc } 'battery' { $script:windowState.t.livePowerBattery } default { $script:windowState.t.livePowerUnknown } }
        if ($null -ne $power.Percent -and $script:windowState.live['PowerCaps'] -and $script:windowState.live['PowerCaps'].Batteries) { $value+=(' '+[int]$power.Percent+'%') }
        $parts=New-Object System.Collections.Generic.List[string]
        if ($power.PlanName) { [void]$parts.Add([string]$power.PlanName) }
        $modeKey=switch ([string]$power.Mode) {
            '961cc777-2547-4f9d-8174-7d86181b8a7a' {'powerModeEfficiency'} '00000000-0000-0000-0000-000000000000' {'powerModeBalanced'}
            '3af9b8d9-7c97-431d-ad78-34a8bfea439f' {'powerModePerformance'} 'ded574b5-45a0-4f42-8737-46345c09c238' {'powerModeBest'} default {''}
        }
        if ($modeKey) { [void]$parts.Add(($script:windowState.t.livePowerMode -f $script:windowState.t.$modeKey)) }
        if ($power.Saver) { [void]$parts.Add($script:windowState.t.livePowerSaver) }
        Set-Wtp20LiveValue $tiles.power $value ($parts -join $dot) ($age -gt 15)
    }
    # Display refresh rate, every monitor.
    $age=Get-Wtp20LiveAge 'DisplaysAt'
    $rates=@()
    if ($null -ne $age -and $age -le 30) { $rates=@($script:windowState.live['Displays'] | ForEach-Object { [int]$_.Hertz } | Where-Object { $_ -gt 1 }) }
    if ($rates.Count) { Set-Wtp20LiveValue $tiles.screen (($rates -join ' / ')+' Hz') ($script:windowState.t.liveScreenCount -f $rates.Count) $false }
    else { Set-Wtp20LiveValue $tiles.screen $dash $(if ($null -eq $age) { $script:windowState.t.liveWaiting } else { $script:windowState.t.liveUnavailable }) ($null -ne $age) }
    # Running game: name and one click to the game mode page.
    $gameAge=Get-Wtp20LiveAge 'GamesAt'
    $games=@()
    if ($null -ne $gameAge -and $gameAge -le 10) { $games=@($script:windowState.live['Games'] | Where-Object { $_ }) }
    if ($games.Count) {
        Set-Wtp20LiveValue $tiles.game $script:windowState.t.liveGameRunning ($games -join ', ') $false
        $script:windowState.liveGameButton.Visibility='Visible'
    } else {
        Set-Wtp20LiveValue $tiles.game $dash $(if ($null -eq $gameAge) { $script:windowState.t.liveWaiting } else { $script:windowState.t.liveNoGame }) $false
        $script:windowState.liveGameButton.Visibility='Collapsed'
    }
}

function Update-Wtp20DashboardFacts {
    # AUDIT: L-04 - live OS facts are displayed without recomputing the last analysis score.
    $facts=$script:windowState.live['Facts']
    if ($facts) {
        $cards=$script:windowState.ui.Cards
        $cards.processes.Value.Text=[string]$facts.ProcessCount
        if ($null -ne $facts.Startup) { $cards.processes.Sub.Text=$script:windowState.t.processStartupCount -f $facts.Startup }
        $cards.restart.Value.Text=if ($null -eq $facts.Restart) { $script:windowState.t.missing } elseif ($facts.Restart) { $script:windowState.t.restartYes } else { $script:windowState.t.restartNo }
    }
    # AUDIT: L-04 RC2-01 - the GPU card names the card whose driver age the score reads. After an
    # analysis it stays as the analysis wrote it (name, driver, age); before one, the analysis rule picks
    # it: NVIDIA or AMD first, then any card with a driver. The first listed card is often the
    # integrated one, so the card used to switch between two GPUs every few seconds.
    $analysisGpu=@()
    if ($script:windowState.snapshot) {
        $analysisGpu=@($script:windowState.snapshot.Measurements | Where-Object { $_.Id -eq 'gpu' -and $_.Status -eq 'measured' -and $null -ne $_.Value })
    }
    $hardware=$script:windowState.live['Hardware']
    if (!$analysisGpu.Count -and $hardware -and $hardware.Gpus.Count) {
        $gpu=@($hardware.Gpus | Where-Object { $_.Vendor -in @('NVIDIA','AMD') -and $_.DriverVersion } | Select-Object -First 1)
        if (!$gpu.Count) { $gpu=@($hardware.Gpus | Where-Object { $_.DriverVersion -and $_.Name -notmatch 'Microsoft Basic' } | Select-Object -First 1) }
        if ($gpu.Count) {
            $script:windowState.ui.Cards.gpu.Value.Text=$gpu[0].Name
            $script:windowState.ui.Cards.gpu.Sub.Text=$script:windowState.t.driverPrefix+' '+$gpu[0].DriverVersion
        }
    }
}

function Start-Wtp20Live {
    # One sampler per window, started once; it only reads.
    $script:windowState.live=[hashtable]::Synchronized(@{})
    $script:windowState.liveWorker=[PowerShell]::Create()
    try {
        [void]$script:windowState.liveWorker.AddScript('param($m,$s) Import-Module $m -Force; Start-Wtp20Sampler -Sync $s').AddArgument((Join-Path $PSScriptRoot 'Engine.psm1')).AddArgument($script:windowState.live)
        $script:windowState.liveAsync=$script:windowState.liveWorker.BeginInvoke()
    } catch {
        $script:windowState.liveWorker.Dispose()
        $script:windowState.liveWorker=$null
        $script:windowState.liveAsync=$null
    }
}

function Stop-Wtp20Live {
    if ($script:windowState.liveTimer) { $script:windowState.liveTimer.Stop() }
    if ($script:windowState.live) { $script:windowState.live['Stop']=$true }
    if (!$script:windowState.liveWorker) { return }
    try {
        if ($script:windowState.liveAsync -and $script:windowState.liveAsync.AsyncWaitHandle.WaitOne(120)) {
            try { [void]$script:windowState.liveWorker.EndInvoke($script:windowState.liveAsync) } finally { $script:windowState.liveWorker.Dispose() }
        } else { [void]$script:windowState.liveWorker.BeginStop($null,$null) }
    } catch { $null=$_ }
}

function Get-Wtp20LiveCpuAverage {
    # AUDIT: SC-04 - the 10-second average for telemetry; $null when the sampler has none.
    if (!$script:windowState.live) { return $null }
    try { return (Get-Wtp20SamplerCpuAverage -Sync $script:windowState.live) } catch { return $null }
}

function Format-Wtp20AnalysisTime {
    # Local hh:mm of the last analysis, or $null.
    if (!$script:windowState.snapshot -or !$script:windowState.snapshot.PSObject.Properties['Timestamp']) { return $null }
    try {
        $at=[DateTime]::Parse([string]$script:windowState.snapshot.Timestamp,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)
        return $at.ToLocalTime().ToString('HH:mm')
    } catch { return $null }
}

function Get-Wtp20RunningTask {
    # The operation in progress. Only reads can be cancelled: stopping a change half-way could
    # leave the system between two states, and an administrator process cannot be stopped from here.
    if ($script:windowState.worker) { return @{Name=$script:windowState.t.taskAnalysis;Cancel=$true} }
    if ($script:windowState.dnsWorker) { return @{Name=$script:windowState.t.taskDns;Cancel=$true} }
    if ($script:windowState.powerWorker) { return @{Name=$script:windowState.t.taskPower;Cancel=$false} }
    if ($script:windowState.flowWorker) { return @{Name=$script:windowState.t.taskFlow;Cancel=$false} }
    if ($script:windowState.suiteWorker) { return @{Name=$script:windowState.t.taskSuite;Cancel=$false} }
    if ($script:windowState.extraWorker) { return @{Name=$script:windowState.t.taskExtra;Cancel=$false} }
    if ($script:windowState.pageReads.Count) { return @{Name=$script:windowState.t.taskRead;Cancel=$true} }
    return $null
}

function Stop-Wtp20RunningTask {
    $task=Get-Wtp20RunningTask
    if (!$task -or !$task.Cancel) { return }
    foreach ($reader in @($script:windowState.worker,$script:windowState.dnsWorker)) {
        if ($reader) { try { [void]$reader.BeginStop($null,$null) } catch { $null=$_ } }
    }
    foreach ($pending in @($script:windowState.pageReads.Values)) { try { [void]$pending.Reader.BeginStop($null,$null) } catch { $null=$_ } }
    $script:windowState.statusCancelled=[DateTime]::UtcNow
}

function Read-Wtp20TaskProgress {
    # AUDIT: RC4-01 (audit 9.5) - the newest step the classic engine reported for the change in
    # progress (shared\Progress.ps1). A file being written right now is skipped until the next second.
    try {
        $dir=Join-Path $stateRoot 'elevation'
        if (![IO.Directory]::Exists($dir)) { return $script:windowState.taskProgress }
        $since=$script:windowState.taskSince.AddSeconds(-5)
        $file=@(Get-ChildItem -LiteralPath $dir -Filter 'wtp-*.progress.json' -File -ErrorAction Stop |
            Where-Object { $_.LastWriteTimeUtc -ge $since -and $_.Length -lt 16384 } | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1)
        if ($file.Count) {
            $data=[IO.File]::ReadAllText($file[0].FullName,[Text.Encoding]::UTF8) | ConvertFrom-Json
            if ([string]$data.Schema -eq 'wtp20.progress/1') { $script:windowState.taskProgress=$data }
        }
    } catch { $null=$_ }
    return $script:windowState.taskProgress
}

function Request-Wtp20TaskStop {
    # AUDIT: RC4-01 - "Stop after this step": the engine ends the step in progress, records it and does
    # not start the next one. What already changed stays in the history and can be undone there.
    try {
        [IO.File]::WriteAllText((Join-Path (Join-Path $stateRoot 'elevation') 'stop.request'),[DateTime]::UtcNow.ToString('o'))
        $script:windowState.taskStop=$true
    } catch { $script:windowState.liveError=$_.Exception.Message }
}

function Clear-Wtp20TaskProgress {
    if ($script:windowState.taskStop) {
        try { [IO.File]::Delete((Join-Path (Join-Path $stateRoot 'elevation') 'stop.request')) } catch { $null=$_ }
    }
    $script:windowState.taskSince=$null
    $script:windowState.taskProgress=$null
    $script:windowState.taskStop=$false
}

function Format-Wtp20TaskText($Task) {
    # "in progress: Debloat - step 2 of 6: Closing programs 01:25" with the time since the start.
    $t=$script:windowState.t
    $name=[string]$Task.Name
    $progress=if (!$Task.Cancel) { Read-Wtp20TaskProgress } else { $null }
    if ($progress) {
        $step=if ($script:windowState.lang -eq 'en-US') { [string]$progress.En } else { [string]$progress.Pl }
        $name+=' - '+$(if ([int]$progress.Total -gt 0) { $t.statusStep -f [int]$progress.Step,[int]$progress.Total,$step } else { $t.statusStepOpen -f [int]$progress.Step,$step })
    }
    $elapsed=[DateTime]::UtcNow-$script:windowState.taskSince
    $text=($t.statusRunning -f $name)+(' {0}:{1:00}' -f [int][Math]::Floor($elapsed.TotalMinutes),$elapsed.Seconds)
    if ($script:windowState.taskStop) { $text+=' '+[char]0x00B7+' '+$t.statusStopping }
    return $text
}

function Update-Wtp20StatusBar {
    if (!$script:windowState.statusBar) { return }
    $dot=' '+[char]0x00B7+' '
    $parts=New-Object System.Collections.Generic.List[string]
    [void]$parts.Add($(if ($script:windowState.isAdmin) { $script:windowState.t.statusAdmin } else { $script:windowState.t.statusStandard }))
    if ($script:windowState.domainReadOnly) { [void]$parts.Add($script:windowState.t.statusDomain) } # AUDIT: NF-07
    if ($script:windowState.live -and $script:windowState.live['TimedDebloatPending']) { [void]$parts.Add($script:windowState.t.timedRecoveryReminder) } # AUDIT: D-16
    if ($script:windowState.live -and $script:windowState.live['Power']) {
        $power=$script:windowState.live['Power']
        if ($power.Source -eq 'ac') { [void]$parts.Add($script:windowState.t.statusPowerAc) }
        elseif ($power.Source -eq 'battery') { [void]$parts.Add(($script:windowState.t.statusPowerBattery -f $(if ($null -ne $power.Percent) { [int]$power.Percent } else { '?' }))) }
        if ($power.PlanName) { [void]$parts.Add(($script:windowState.t.statusPlan -f [string]$power.PlanName)) }
    }
    $at=Format-Wtp20AnalysisTime
    [void]$parts.Add($(if ($at) { $script:windowState.t.statusAnalysis -f $at } else { $script:windowState.t.statusNoAnalysis }))
    $task=Get-Wtp20RunningTask
    if ($task -and !$script:windowState.taskSince) { $script:windowState.taskSince=[DateTime]::UtcNow }
    elseif (!$task -and $script:windowState.taskSince) { Clear-Wtp20TaskProgress }
    if ($task) { [void]$parts.Add((Format-Wtp20TaskText $task)) }
    elseif ($script:windowState.live -and $script:windowState.live['RecordGame'] -and $script:windowState.live['GameLogError']) { [void]$parts.Add($script:windowState.t.gameSamplesError) }
    elseif ($script:windowState.statusCancelled -and ([DateTime]::UtcNow-$script:windowState.statusCancelled).TotalSeconds -lt 8) { [void]$parts.Add($script:windowState.t.statusCancelled) }
    else { [void]$parts.Add($script:windowState.t.statusIdle) }
    $script:windowState.statusBar.Text.Text=($parts -join $dot)
    $script:windowState.statusBar.Cancel.Content=$script:windowState.t.statusCancel
    $script:windowState.statusBar.Cancel.Visibility=$(if ($task -and $task.Cancel) { 'Visible' } else { 'Collapsed' })
    $script:windowState.statusBar.Stop.Content=$script:windowState.t.statusStopAfterStep
    $canStop=$task -and !$task.Cancel -and $script:windowState.taskProgress -and [bool]$script:windowState.taskProgress.CanStop -and !$script:windowState.taskStop
    $script:windowState.statusBar.Stop.Visibility=$(if ($canStop) { 'Visible' } else { 'Collapsed' })
}

function Set-Wtp20DomainReadOnly {
    # AUDIT: NF-07 - read-only mode on a domain computer: measurements, reports and previews stay,
    # profile buttons go off with the reason, and undo in Recovery stays available. The engine
    # refuses every other change with domain_read_only before any UAC prompt.
    $script:windowState.domainReadOnly=$true
    $script:windowState.ui.HostChangesNote.Text=$script:windowState.t.hostChangesNote+[Environment]::NewLine+$script:windowState.t.domainReadOnly
    Update-PowerControls
    if ($script:windowState.dnsReport) { Show-Dns $script:windowState.dnsReport }
}

function Install-Wtp20StatusBar {
    # AUDIT: NF-04 - status bar: administrator or standard account, power source, plan, time of
    # the last analysis, the task in progress and Cancel for reads.
    $script:windowState.isAdmin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $bar=New-Object System.Windows.Controls.Border
    $bar.CornerRadius=New-Object System.Windows.CornerRadius 12
    $bar.BorderThickness=(Thick 1 1 1 1)
    $bar.Padding=(Thick 12 5 6 5)
    $bar.Margin=(Thick 6 8 6 0)
    Add-Role Raised $bar | Out-Null
    [System.Windows.Controls.DockPanel]::SetDock($bar,'Bottom')
    $dock=New-Object System.Windows.Controls.DockPanel
    $cancel=New-Button
    $cancel.Padding=(Thick 12 4 12 4)
    $cancel.Visibility='Collapsed'
    Add-Role Raised $cancel | Out-Null
    [System.Windows.Controls.DockPanel]::SetDock($cancel,'Right')
    $cancel.Add_Click({ Stop-Wtp20RunningTask; Update-Wtp20StatusBar })
    # AUDIT: RC4-01 - shown only while a change reports a step that may be followed by a stop.
    $stop=New-Button
    $stop.Padding=(Thick 12 4 12 4)
    $stop.Margin=(Thick 0 0 6 0)
    $stop.Visibility='Collapsed'
    Add-Role Raised $stop | Out-Null
    [System.Windows.Controls.DockPanel]::SetDock($stop,'Right')
    $stop.Add_Click({ Request-Wtp20TaskStop; Update-Wtp20StatusBar })
    $text=New-Text Muted 12 $null
    $text.TextWrapping='NoWrap'
    $text.TextTrimming='CharacterEllipsis'
    $text.VerticalAlignment='Center'
    [void]$dock.Children.Add($cancel)
    [void]$dock.Children.Add($stop)
    [void]$dock.Children.Add($text)
    $bar.Child=$dock
    $script:windowState.statusBar=@{Border=$bar;Text=$text;Cancel=$cancel;Stop=$stop}
    # Before the scrolling page area: the last child of the dock panel fills the rest.
    $main.Children.Insert($main.Children.IndexOf($scroll),$bar)
}

function Install-Wtp20LiveUi {
    Install-Wtp20StatusBar
    $script:windowState.liveTiles=@{}
    $grid=New-Object System.Windows.Controls.Primitives.UniformGrid
    $grid.Columns=4
    $grid.Margin=(Thick 0 6 0 0)
    foreach ($name in @('cpu','ram','gpu','disk','net','power','screen','game')) {
        $script:windowState.liveTiles[$name]=New-Wtp20LiveTile ($name -in @('cpu','ram','gpu','disk','net'))
        [void]$grid.Children.Add($script:windowState.liveTiles[$name].Border)
    }
    $script:windowState.liveGameButton=New-Button
    $script:windowState.liveGameButton.HorizontalAlignment='Left'
    $script:windowState.liveGameButton.Padding=(Thick 12 6 12 6)
    $script:windowState.liveGameButton.Margin=(Thick 0 8 0 0)
    $script:windowState.liveGameButton.Visibility='Collapsed'
    Add-Role Analyze $script:windowState.liveGameButton | Out-Null
    $script:windowState.liveGameButton.Add_Click({ Show-Page 'gaming' })
    [void]$script:windowState.liveTiles.game.Stack.Children.Add($script:windowState.liveGameButton)
    $script:windowState.liveGrid=$grid
    # Right below the hero, above the analysis cards.
    $dashboard.Children.Insert(1,$grid)

    # AUDIT: SC-06 - Smart Optimize asks for a goal; the hardware and the battery refine it.
    $script:windowState.smartGoal='auto'
    $row=New-Object System.Windows.Controls.StackPanel
    $row.Orientation='Horizontal'
    $row.Margin=(Thick 0 12 0 0)
    $script:windowState.smartGoalLabel=New-Text Text 15 SemiBold
    $script:windowState.smartGoalLabel.VerticalAlignment='Center'
    $script:windowState.smartGoalLabel.Margin=(Thick 0 0 12 0)
    $script:windowState.smartGoalBox=New-Object System.Windows.Controls.ComboBox
    $script:windowState.smartGoalBox.MinWidth=260
    foreach ($goal in @('Auto','Gaming','Work','Quiet')) {
        $item=New-Object System.Windows.Controls.ComboBoxItem
        $item.Tag=$goal
        [void]$script:windowState.smartGoalBox.Items.Add($item)
    }
    $script:windowState.smartGoalBox.SelectedIndex=0
    $script:windowState.smartGoalBox.Add_SelectionChanged({
        $picked=$script:windowState.smartGoalBox.SelectedItem
        if (!$picked) { return }
        $script:windowState.smartGoal=([string]$picked.Tag).ToLowerInvariant()
        $script:windowState.profileReviews.Remove('smart')
        $script:windowState.profileResults.Remove('smart')
        if (!$script:windowState.powerWorker -and !$script:windowState.extraWorker -and $script:windowState.snapshot) { Review-SmartPlan }
    })
    [void]$row.Children.Add($script:windowState.smartGoalLabel)
    [void]$row.Children.Add($script:windowState.smartGoalBox)
    $smartStack.Children.Insert(1,$row)

    Start-Wtp20Live
    # A minimized window pauses the reads (about 0 % CPU); restoring resumes them.
    $w.Add_StateChanged({ if ($script:windowState.live) { $script:windowState.live['Paused']=($w.WindowState -eq [System.Windows.WindowState]::Minimized) } })
    $w.Add_SourceInitialized({
        $hwnd=[Windows.Interop.WindowInteropHelper]::new($w).Handle
        $source=[Windows.Interop.HwndSource]::FromHwnd($hwnd)
        if ($source) {
            $source.AddHook([Windows.Interop.HwndSourceHook]{
                param([IntPtr]$handle,[int]$message,[IntPtr]$wParam,[IntPtr]$lParam,[ref]$handled)
                if ($message -eq 0x7E -and $script:windowState.live) { $script:windowState.live['RefreshDisplays']=$true }
                return [IntPtr]::Zero
            })
        }
    })
    $script:windowState.liveTimer=New-Object System.Windows.Threading.DispatcherTimer
    $script:windowState.liveTimer.Interval=[TimeSpan]::FromSeconds(1)
    $script:windowState.liveTimer.Add_Tick({
        try {
            if (!$script:windowState.domainReadOnly -and $script:windowState.live -and $script:windowState.live['Domain']) { Set-Wtp20DomainReadOnly }
            if ($w.WindowState -eq 'Minimized') { return }
            Update-Wtp20StatusBar
            if ($script:windowState.live) {
                $busy=[bool]($script:windowState.worker -or $script:windowState.powerWorker -or $script:windowState.flowWorker -or $script:windowState.suiteWorker -or $script:windowState.extraWorker)
                $script:windowState.live['Quiet']=($busy -or $script:windowState.pageId -ne 'dashboard')
                if (!$busy -and $script:windowState.live['RefreshAfterWorker']) { $script:windowState.live['RefreshFacts']=$true }
                $script:windowState.live['RefreshAfterWorker']=$busy
            }
            if ($script:windowState.pageId -ne 'dashboard' -or $w.WindowState -eq [System.Windows.WindowState]::Minimized) { $script:windowState.tileAt=$null; return }
            # AUDIT: RC2-04 - the tiles redraw when the sampler has written new readings (every 2 s on
            # the dashboard) and at least every 3 s, so a stopped sampler still turns them "stale".
            $beat=if ($script:windowState.live) { $script:windowState.live['Heartbeat'] } else { $null }
            $tileNow=[DateTime]::UtcNow
            if ($null -ne $beat -and $beat -eq $script:windowState.tileBeat -and $script:windowState.tileAt -and ($tileNow-$script:windowState.tileAt).TotalSeconds -lt 3) { return }
            $script:windowState.tileBeat=$beat
            $script:windowState.tileAt=$tileNow
            Update-Wtp20LiveTiles
        } catch { $script:windowState.liveError=$_.Exception.Message }
    })
    $script:windowState.liveTimer.Start()
}
