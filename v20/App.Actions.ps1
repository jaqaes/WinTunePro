# Part of the WinTunePro 20 window script. App.ps1 dot-sources the parts in order, in its own
# script scope (AUDIT: MIG-11); run Start-WinTunePro.bat, not this file.

function Confirm-ProfileExecution([string]$Target) {
    if (!(Test-HostExecution)) { return }
    $review=$script:windowState.profileReviews[$Target]
    $profile=if ($Target -eq 'smart') { $script:windowState.smartChoice.Profile } elseif ($Target -eq 'drift') { 'safe' } else { $script:windowState.chosenProfile }
    $choices=Get-ProfileChoices $Target
    if (!$review -or $review.Profile -ne $profile -or $review.DnsMode -ne $choices.DnsMode -or
        $review.SearchIndexingMode -ne $choices.SearchIndexingMode -or $review.Language -ne $script:windowState.lang.Substring(0,2) -or
        [DateTimeOffset]::UtcNow-[DateTimeOffset]::Parse($review.ReviewedAt) -gt [TimeSpan]::FromMinutes(10)) {
        if ($Target -eq 'drift') { Start-Extra 'review' @{Profile=$profile;ExtraActionId=@($script:windowState.driftSelected)} $Target }
        else { Start-Extra 'review' $profile $Target }
        return
    }
    # AUDIT: F-05 - each row: action, current value, new value, risk, restart, rollback; any row can be unticked.
    # AUDIT: F-02 - for drift only the settings the user picked are offered, all of them ticked.
    $offered=@($review.Items | Where-Object Eligible)
    if ($Target -eq 'drift') {
        $offered=@($offered | Where-Object { $_.Id -in $script:windowState.driftSelected } | ForEach-Object { $_.Selected=$true; $_ })
        $missing=@($script:windowState.driftSelected | Where-Object { $_ -notin @($offered | ForEach-Object Id) })
        if ($missing.Count) { [void](Show-RcMessage ($script:windowState.t.driftNotEligible -f ($missing -join ', ')) $script:windowState.t.driftHead) }
    }
    $items=@($offered | ForEach-Object {
        [pscustomobject]@{Id=$_.Id;Selected=$_.Selected;Title=(Format-Wtp20PlanRow -Item $_ -Language $review.Language)}
    })
    if (!$items.Count) {
        if ($Target -eq 'smart') { $script:windowState.smartMessage='profileNothing'; Render-Smart }
        else { $script:windowState.ui.PlanText.Text=$script:windowState.t.profileNothing }
        return
    }
    $decision=Show-Wtp20DecisionDialog -Title $script:windowState.t.profileApply -Message $script:windowState.t.profileSelect -Word 'YES' -Items $items
    if ($decision.Accepted -and $decision.Selected.Count) {
        $selectedIds=@($decision.Selected)
        Start-Extra 'apply' @{Review=$review;SelectedId=$selectedIds;PlanHash=(Get-Wtp20ProfilePlanHash -Review $review -SelectedId $selectedIds)} $Target
    }
}
function Confirm-Drift {
    # AUDIT: F-02 - nothing is changed here: the picked settings go to a normal preview, then to the
    # typed consent, then to a new journaled session that Recovery can undo.
    $report=$script:windowState.driftReport
    $script:windowState.driftReport=$null
    if (!$report -or !@($report.Items).Count) { return }
    $language=$script:windowState.lang.Substring(0,2)
    $offer=@($report.Items | Where-Object Eligible)
    if (!$offer.Count) { [void](Show-RcMessage $script:windowState.t.driftReadOnly $script:windowState.t.driftHead); return }
    $rows=@($offer | ForEach-Object { [pscustomobject]@{Id=$_.Id;Selected=$true;Title=(Format-Wtp20DriftRow -Item $_ -Language $language)} })
    $before=if ($report.PreviousBuild) { $report.PreviousBuild } else { '—' }
    $decision=Show-Wtp20DecisionDialog -Title $script:windowState.t.driftHead -Message ($script:windowState.t.driftQuestion -f $before,$report.Build) -Items $rows
    if (!$decision.Accepted -or !@($decision.Selected).Count) { return }
    if (!(Test-HostExecution)) { [void](Show-RcMessage $script:windowState.t.suiteNeedHost $script:windowState.t.driftHead); return }
    $script:windowState.driftSelected=@($decision.Selected)
    $script:windowState.profileReviews.Remove('drift')
    Confirm-ProfileExecution 'drift'
}
function Start-DnsFastest([string]$Server) {
    # AUDIT: NF-03 - preview first (worker), then the typed confirmation, then the guarded apply.
    if (!(Test-HostExecution)) { $script:windowState.ui.DnsStatus.Text=$script:windowState.t.suiteNeedHost; return }
    $script:windowState.dnsPlan=$null
    $script:windowState.ui.DnsStatus.Text=$script:windowState.t.dnsFastestPreparing
    Start-Extra 'dns-plan' @{Server=$Server;Language=$script:windowState.lang.Substring(0,2)} 'dns'
}
function Confirm-DnsFastest {
    $plan=$script:windowState.dnsPlan
    if (!$plan) { return }
    $now=@($plan.Adapters | ForEach-Object {
        $list=@(@($_.IPv4)+@($_.IPv6) | Where-Object { $_ })
        '{0}: {1}' -f $_.Name,$(if ($list.Count) { $list -join ', ' } else { '—' })
    })
    $text=$script:windowState.t.dnsFastestConfirm -f $plan.Provider,(@($plan.Servers) -join ', '),($now -join [Environment]::NewLine)
    if (!(Request-Wtp20Word $script:windowState.t.dnsUseFastestHead $text)) { $script:windowState.dnsPlan=$null; $script:windowState.ui.DnsStatus.Text=''; return }
    $script:windowState.ui.DnsStatus.Text=$script:windowState.t.dnsFastestApplying
    Start-Extra 'apply' @{Review=$plan.Review;SelectedId=@($plan.ActionId);PlanHash=(Get-Wtp20ProfilePlanHash -Review $plan.Review -SelectedId @($plan.ActionId))} 'dns'
}
function Start-Preset([string]$Goal) {
    if (!(Test-HostExecution)) { $script:windowState.planMessage='lab-disabled'; Render-PowerPlan; return }
    $name=$script:windowState.t.presetMax
    if ($Goal -eq 'cool') { $name=$script:windowState.t.presetCool }
    elseif ($Goal -eq 'silent') { $name=$script:windowState.t.presetSilent }
    elseif ($Goal -eq 'work') { $name=$script:windowState.t.presetWork }
    $prompt=$script:windowState.t.presetConfirm -f $name
    if (!(Request-Wtp20Word $script:windowState.t.presetHead $prompt)) { return }
    Start-Extra 'preset' $Goal 'power'
}
function Review-SmartPlan {
    $script:windowState.smartChoice=$null
    $script:windowState.smartMessage=$null
    if ($script:windowState.snapshot) {
        try { $script:windowState.smartChoice=Select-Wtp20SmartProfile $script:windowState.snapshot -Goal $script:windowState.smartGoal }
        catch { $script:windowState.smartMessage=$_.Exception.Message }
    }
    if ($script:windowState.planMessage -eq 'analysis-running') { $script:windowState.planMessage=$null }
    $script:windowState.reviewPlan=$script:windowState.smartChoice
    Render-Smart
}
function Report-Text {
    $files=@()
    if(Test-Path -LiteralPath $stateRoot){$files=@(Get-ChildItem -LiteralPath $stateRoot -Filter 'analysis-*.json' -File | Sort-Object LastWriteTime -Descending)}
    $lines=New-Object System.Collections.Generic.List[string]
    [void]$lines.Add($script:windowState.t.savedCount+[string]$files.Count)
    if($files.Count -eq 0){[void]$lines.Add($script:windowState.t.emptyReports)}
    foreach($file in $files){[void]$lines.Add($file.Name+'  '+$file.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))}
    [void]$lines.Add('')
    [void]$lines.Add($script:windowState.t.reportInfo)
    return ($lines -join "`r`n")
}
function Refresh-Journal {
    $lines=New-Object System.Collections.Generic.List[string]
    [void]$lines.Add([string]$script:windowState.t.recoveryBody)
    [void]$lines.Add('')
    $script:windowState.recoveryRecord=$null
    try {
        $transactions=@(Get-Wtp20PowerTransactions)
        $previews=@(Get-Wtp20Journal -Directory $previewRoot)
        if (!$transactions.Count -and !$previews.Count) { [void]$lines.Add($script:windowState.t.journalEmpty) }
        foreach ($row in ($transactions | Select-Object -First 8)) {
            $when=[DateTimeOffset]::FromUnixTimeMilliseconds($row.UpdatedUtcMs).ToLocalTime().ToString('g')
            # AUDIT: P0-06 - a damaged journal is one line; the rest of the list stays.
            if ($row.State -eq 'damaged') { [void]$lines.Add(('{0} | {1} | {2}' -f $when,$row.Id,(Power-Message 'power_journal_invalid'))); continue }
            [void]$lines.Add(('{0} | {1} | {2}' -f $when,(Power-Transition $row),(Power-Message $row.State)))
        }
        $script:windowState.recoveryRecord=$transactions | Where-Object State -in @('applying','committed','recovery-required','undoing') | Select-Object -First 1
        foreach ($row in ($previews | Select-Object -First 8)) {
            [void]$lines.Add(($script:windowState.t.journalLine -f (Format-RcDate $row.Timestamp),[string]$row.Tier))
        }
    } catch {
        [void]$lines.Add((Power-Message $_.Exception.Message))
    }
    $script:windowState.ui.recoveryBody.Text=($lines -join "`r`n")
    $script:windowState.ui.RecoveryStatus.Text=Power-Message $script:windowState.recoveryError
    Update-PowerControls
}
function Update-Nav {
    foreach($id in @($script:windowState.navButtons.Keys)){
        $button=$script:windowState.navButtons[$id]
        $active=$id -eq $script:windowState.pageId
        $button.Background=$(if($active){$script:windowState.brush.Raised}else{[System.Windows.Media.Brushes]::Transparent})
        $button.Foreground=$(if($active){$script:windowState.brush.Hero}else{$script:windowState.brush.Text})
        $button.BorderBrush=$(if($active){$script:windowState.brush.Sage}else{[System.Windows.Media.Brushes]::Transparent})
        $button.BorderThickness=$(if($active){(Thick 3 0 0 0)}else{(Thick 0 0 0 0)})
    }
}
function Update-Mode([switch]$Animate) {
    $engineer=$script:windowState.mode -eq 'engineer'
    $modeMarker.Background=$script:windowState.brush.Sage
    $destination=if ($engineer) {99.0} else {0.0}
    $shift=$modeMarker.RenderTransform
    if ($Animate) {
        Set-Wtp20Motion $shift ([Windows.Media.TranslateTransform]::XProperty) $destination 250
    } elseif ($shift.X -ne $destination -and !$shift.HasAnimatedProperties) {
        $shift.X=$destination
    }
    $script:windowState.ui.Standard.Foreground=$(if($engineer){$script:windowState.brush.Text}else{$script:windowState.brush.OnSage})
    $script:windowState.ui.EngineerMode.Foreground=$(if($engineer){$script:windowState.brush.OnSage}else{$script:windowState.brush.Text})
    $script:windowState.ui.Evidence.Visibility=$(if($engineer){'Visible'}else{'Collapsed'})
    $note=if ($engineer) {$script:windowState.t.modeEngineerNote} else {$script:windowState.t.modeStandardNote}
    $script:windowState.ui.settingsBody.Text=$script:windowState.t.settingsBody+' '+$note+' '+$script:windowState.t.uKeys
}
function Set-Wtp20Mode([string]$Mode,[string]$Page) {
    $script:windowState.mode=$Mode
    Update-Mode -Animate
    Show-Page $Page
    try { Save-Settings } catch { $script:windowState.ui.Sentence.Text=$script:windowState.t.error }
}
function Show-Page([string]$Id){
    if(!$script:windowState.pages.ContainsKey($Id)){return}
    $script:windowState.pageId=$Id
    foreach($key in @($script:windowState.pages.Keys)){$script:windowState.pages[$key].Visibility=$(if($key -eq $Id){'Visible'}else{'Collapsed'})}
    $script:windowState.ui.Heading.Text=$script:windowState.t.($script:windowState.pageTitle[$Id])
    Update-Nav
    if($Id -eq 'power'){Refresh-Journal;Refresh-PowerPlans;Update-Wtp20PowerModePanel}
    if($Id -eq 'optimize'){Render-Profiles}
    if($Id -eq 'smart'){Render-Smart}
    if($Id -eq 'system'){Render-Debloat}
    if($Id -eq 'gaming'){Refresh-Games}
    if($Id -eq 'measure'){Refresh-Startup}
    # AUDIT: RC2-08 - the plan list is read again, so an open plan switch names the plan active now
    # even after a change outside the program.
    if($Id -eq 'recovery'){Refresh-PowerPlans; Refresh-Journal; Start-RcHistory}
    $scroll.ScrollToVerticalOffset(0)
}
function Update-Ring {
    $score=$null
    if($script:windowState.snapshot -and $script:windowState.snapshot.PSObject.Properties.Name -contains 'Score'){$score=$script:windowState.snapshot.Score}
    $units=48.7
    if($null -eq $score){
        $script:windowState.ui.RingValue.Text=[string][char]0x2014
        $script:windowState.ui.RingNote.Text=$script:windowState.t.notScored
        Set-Dash $script:windowState.ringArc 0.1 100
        return
    }
    # AUDIT: UX-02 - the ring shows a system health score in points.
    $script:windowState.ui.RingValue.Text=('{0}/100' -f [int]$score)
    $script:windowState.ui.RingNote.Text=$script:windowState.t.scoreOf
    $on=[math]::Max(0.4,[math]::Round($units*[int]$score/100.0,2))
    $off=[math]::Max(0.1,[math]::Round($units-$on,2))
    Set-Dash $script:windowState.ringArc $on $off
}
function Set-Dash($Shape,[double]$On,[double]$Off){
    $dash=New-Object System.Windows.Media.DoubleCollection
    [void]$dash.Add($On)
    [void]$dash.Add($Off)
    $Shape.StrokeDashArray=$dash
}
function Add-LooseLine($Panel,[string]$Text,[string]$Role,[double]$Size){
    $line=New-Loose $Size $null $Role
    $line.Text=$Text
    [void]$Panel.Children.Add($line)
    return $line
}
function Start-PageRead([string]$Page) {
    if ($script:windowState.pageReads.ContainsKey($Page)) { return }
    $panel=if ($Page -eq 'gaming') { $script:windowState.ui.GameList } else { $script:windowState.ui.StartupList }
    $retained=if ($Page -eq 'gaming') { 1 } else { 0 }
    while ($panel.Children.Count -gt $retained) { $panel.Children.RemoveAt($panel.Children.Count-1) }
    Add-LooseLine $panel $script:windowState.t.flowBusy 'Muted' 14 | Out-Null
    $reader=New-Wtp20WindowWorker
    try {
        $lang=if ($script:windowState.lang -eq 'pl-PL') {'pl'} else {'en'}
        [void]$reader.AddScript({
            param($Page,$Language)
            $ErrorActionPreference='Stop'
            if ($Page -eq 'gaming') {
                $library=@()
                $running=@()
                $ready=$null
                $libraryFailed=$false
                $runningFailed=$false
                try { $library=@(Get-Wtp20InstalledGames) } catch { $libraryFailed=$true }
                try { $running=@(Get-Wtp20RunningApps) } catch { $runningFailed=$true }
                try { $ready=Get-Wtp20GameReadiness $Language } catch { $ready=$null }
                [pscustomobject]@{Library=$library;Running=$running;Ready=$ready;LibraryFailed=$libraryFailed;RunningFailed=$runningFailed}
            } else { Get-Wtp20StartupList }
        }.ToString()).AddArgument($Page).AddArgument($lang)
        $script:windowState.pageReads[$Page]=@{Reader=$reader;Async=$reader.BeginInvoke()}
    } catch {
        $reader.Dispose()
        Show-PageReadResult $Page $null
    }
}
function Show-PageReadResult([string]$Page,$Result) {
    $script:windowState.pageResults[$Page]=$Result
    if ($Page -eq 'recovery') { Show-RcHistory $Result; return }
    if ($Page -eq 'gaming') { Paint-Games $Result }
    else { Paint-Startup $Result }
}
function Refresh-Games { Start-PageRead 'gaming' }
function Paint-Games($Result) {
    while($script:windowState.ui.GameList.Children.Count -gt 1){[void]$script:windowState.ui.GameList.Children.RemoveAt($script:windowState.ui.GameList.Children.Count-1)}
    if (!$Result) { Add-LooseLine $script:windowState.ui.GameList $script:windowState.t.unavailable 'Muted' 14 | Out-Null; return }
    $installed=@($Result.Library)
    $running=@($Result.Running)
    $ready=$Result.Ready
    $script:windowState.lastGameCount=@($installed).Count
    $note=Add-LooseLine $script:windowState.ui.GameList $script:windowState.t.readyNote 'Muted' 13
    $note.Margin=(Thick 0 0 0 8)
    $any=$false
    if($ready -and $null -ne $ready.RamFreeGb -and $null -ne $ready.RamTotalGb){$any=$true;Add-LooseLine $script:windowState.ui.GameList ($script:windowState.t.readyRam -f $ready.RamFreeGb,$ready.RamTotalGb) 'Text' 15 | Out-Null}
    if($ready -and $null -ne $ready.CpuLoadPercent){$any=$true;Add-LooseLine $script:windowState.ui.GameList ($script:windowState.t.readyCpu -f $ready.CpuLoadPercent) 'Text' 15 | Out-Null}
    if($ready -and $ready.RefreshRateHz){$any=$true;Add-LooseLine $script:windowState.ui.GameList ($script:windowState.t.readyHz -f $ready.RefreshRateHz) 'Text' 15 | Out-Null}
    if($ready -and $null -ne $ready.GpuTempC){$any=$true;Add-LooseLine $script:windowState.ui.GameList ($script:windowState.t.readyTemp -f $ready.GpuTempC) 'Text' 15 | Out-Null}
    if(-not $any){Add-LooseLine $script:windowState.ui.GameList $script:windowState.t.readyMiss 'Muted' 14 | Out-Null}
    $head=Add-LooseLine $script:windowState.ui.GameList $script:windowState.t.gamesRunning 'Text' 16
    $head.FontWeight='SemiBold'
    $head.Margin=(Thick 0 10 0 6)
    if($Result.RunningFailed){Add-LooseLine $script:windowState.ui.GameList $script:windowState.t.unavailable 'Muted' 14 | Out-Null}
    elseif($running.Count -eq 0){Add-LooseLine $script:windowState.ui.GameList $script:windowState.t.gamesIdle 'Muted' 14 | Out-Null}
    else{
        foreach($row in @($running)){
            $name=$row.Title
            if($name -and $name.PSObject.Properties.Name -contains 'pl'){$name=$(if($script:windowState.lang -eq 'pl-PL'){$name.pl}else{$name.en})}
            $kind=switch ($row.Kind) { 'browser' { $script:windowState.t.browserKind }; 'game' { $script:windowState.t.gameKind }; default { $script:windowState.t.appKind } }
            Add-LooseLine $script:windowState.ui.GameList ([string]$name+' - '+$kind) 'Text' 15 | Out-Null
        }
    }
    $library=Add-LooseLine $script:windowState.ui.GameList $script:windowState.t.gamesFound 'Text' 16
    $library.FontWeight='SemiBold'
    $library.Margin=(Thick 0 14 0 6)
    if($Result.LibraryFailed){Add-LooseLine $script:windowState.ui.GameList $script:windowState.t.unavailable 'Muted' 14 | Out-Null}
    elseif($installed.Count -eq 0){Add-LooseLine $script:windowState.ui.GameList $script:windowState.t.gamesNone 'Muted' 14 | Out-Null}
    else{
        foreach($game in @($installed)){
            # AUDIT: NF-02 - running games carry a badge and come first.
            $badge=if($game.PSObject.Properties['Running'] -and $game.Running){'  ▶ '+$script:windowState.t.liveGameRunning}else{''}
            $line=Add-LooseLine $script:windowState.ui.GameList ($game.Title+' - '+$game.Source+$badge) 'Text' 15
            if($badge){$line.FontWeight='SemiBold'}
        }
    }
}
function Startup-Kind([string]$Source){
    switch($Source){
        'RegistryRun' {return $script:windowState.t.srcRegistry}
        'StartupFolder' {return $script:windowState.t.srcFolder}
        'ScheduledTask' {return $script:windowState.t.srcTask}
        default {return $script:windowState.t.missing}
    }
}
function Refresh-Startup { Start-PageRead 'measure' }
function Paint-Startup($data) {
    Remove-Wtp20RoleElements $script:windowState.ui.StartupList  # AUDIT: RC3-32 (P1-13) - old rows leave the theme lists.
    $script:windowState.ui.StartupList.Children.Clear()
    if (!$data) {Add-LooseLine $script:windowState.ui.StartupList $script:windowState.t.startupFail 'Muted' 14 | Out-Null;return}
    $items=@($data.Items)
    if($items.Count -eq 0){Add-LooseLine $script:windowState.ui.StartupList $script:windowState.t.startupNone 'Muted' 14 | Out-Null;return}
    $shown=@($items)
    if($items.Count -gt 40){Add-LooseLine $script:windowState.ui.StartupList ($script:windowState.t.startupMore -f $shown.Count,$items.Count) 'Muted' 13 | Out-Null}
    # AUDIT: D-11 SC-01 - the Task Manager list: how many are on, and which ones are switched off.
    if($data.PSObject.Properties['Enabled']){Add-LooseLine $script:windowState.ui.StartupList ($script:windowState.t.startupSummary -f [int]$data.Enabled,$items.Count) 'Muted' 13 | Out-Null}
    foreach($item in $shown){
        $text=(Startup-Kind ([string]$item.Source))+' - '+[string]$item.Name
        $off=$item.PSObject.Properties['Enabled'] -and !$item.Enabled
        if($off){$text=$text+' ('+$script:windowState.t.startupDisabled+')'}
        if($script:windowState.mode -eq 'engineer' -and $item.Command){
            $cmd=[string]$item.Command
            if($cmd.Length -gt 120){$cmd=$cmd.Substring(0,120)+'...'}
            $text=$text+' - '+$cmd
        }
        Add-LooseLine $script:windowState.ui.StartupList $text $(if($off){'Muted'}else{'Text'}) 14 | Out-Null
    }
}
function Show-Dns($Report){
    $script:windowState.dnsReport=$Report
    Remove-Wtp20RoleElements $script:windowState.ui.DnsList  # AUDIT: RC3-32 (P1-13) - old rows leave the theme lists.
    $script:windowState.ui.DnsList.Children.Clear()
    Add-LooseLine $script:windowState.ui.DnsList $script:windowState.t.dnsNote 'Muted' 13 | Out-Null
    $best=$null
    if($Report -and ($Report.PSObject.Properties.Name -contains 'RecommendedServer')){$best=$Report.RecommendedServer}
    if($best){Add-LooseLine $script:windowState.ui.DnsList ($script:windowState.t.dnsDone+' '+($script:windowState.t.dnsBest -f [string]$best)) 'Text' 15 | Out-Null}
    else{Add-LooseLine $script:windowState.ui.DnsList ($script:windowState.t.dnsDone+' '+$script:windowState.t.dnsNone) 'Text' 15 | Out-Null}
    # AUDIT: NF-03 - a public winner can be set as this computer's DNS, with preview and undo.
    $provider=if($best){Get-Wtp20DnsProvider ([string]$best)}else{$null}
    if($provider -and !$script:windowState.domainReadOnly){
        $use=New-Button
        $use.HorizontalAlignment='Left'
        $use.Margin=(Thick 0 6 0 6)
        $use.Content=($script:windowState.t.dnsUseFastest -f $provider)
        $use.Tag=[string]$best
        $use.ToolTip=$script:windowState.t.dnsUseFastestNote
        Add-Role Raised $use | Out-Null
        $use.Add_Click({param($sender,$eventArgs) Start-DnsFastest ([string]$sender.Tag)})
        [void]$script:windowState.ui.DnsList.Children.Add($use)
    }
    $rows=@()
    if($Report -and ($Report.PSObject.Properties.Name -contains 'Results')){$rows=@($Report.Results)}
    foreach($row in @($rows)){
        if($null -eq $row.MedianMs){Add-LooseLine $script:windowState.ui.DnsList ($script:windowState.t.dnsMiss -f [string]$row.Server) 'Text' 14 | Out-Null}
        else{Add-LooseLine $script:windowState.ui.DnsList ($script:windowState.t.dnsLine -f [string]$row.Server,([math]::Round([double]$row.MedianMs,1)),$row.Succeeded,$row.Samples) 'Text' 14 | Out-Null}
    }
    $script:windowState.ui.DnsStatus.Text=''
}
function Render-View {
    $power=Value-Of 'powerName'
    $gpu=Value-Of 'gpu'
    $count=Value-Of 'processes'
    $marker=Value-Of 'restart'
    $os=Value-Of 'os'
    $guid=Value-Of 'power'
    if (!$power) {
        # Without an analysis the plan name comes from the plan list read for the plan buttons.
        $livePlan=@($script:windowState.powerPlans | Where-Object Active | Select-Object -First 1)
        if ($livePlan.Count) { $power=$livePlan[0].Name; $guid=$livePlan[0].Guid }
    }
    $card=$script:windowState.ui.Cards
    $card.power.Value.Text=$(if($power){[string]$power}else{$script:windowState.t.missing})
    $card.power.Sub.Text=$script:windowState.t.powerCaption
    if($gpu){
        $card.gpu.Value.Text=[string]$gpu.Name
        $age=Format-Age $gpu.AgeDays
        $version=[string]$gpu.DriverVersion
        $card.gpu.Sub.Text=$(if($version){$script:windowState.t.driverPrefix+' '+$version+' - '+$age}else{$age})
    }else{
        $card.gpu.Value.Text=$script:windowState.t.missing
        $card.gpu.Sub.Text=$script:windowState.t.gpuMissing
    }
    $card.processes.Value.Text=$(if($null -ne $count){[string]$count}else{$script:windowState.t.missing})
    $card.processes.Sub.Text=$script:windowState.t.processCaption
    if($null -eq $marker){$card.restart.Value.Text=$script:windowState.t.missing}elseif([bool]$marker){$card.restart.Value.Text=$script:windowState.t.restartYes}else{$card.restart.Value.Text=$script:windowState.t.restartNo}
    $card.restart.Sub.Text=$script:windowState.t.restartCaption
    if($script:windowState.snapshot){
        $script:windowState.ui.Sentence.Text=$script:windowState.t.summary
        $script:windowState.ui.Detail.Text=$(if($os){[string]$os+'. '+$script:windowState.t.heroDetail}else{$script:windowState.t.heroDetail})
        $script:windowState.ui.Save.IsEnabled=$true
    }else{
        $script:windowState.ui.Sentence.Text=$script:windowState.t.intro
        $script:windowState.ui.Detail.Text=$script:windowState.t.heroDetail
        $script:windowState.ui.Save.IsEnabled=$false
    }
    Update-Ring
    if($script:windowState.snapshot -and $null -ne $script:windowState.snapshot.Score){
        $bits=New-Object System.Collections.Generic.List[string]
        if($script:windowState.snapshot.PSObject.Properties.Name -contains 'Penalties'){
            foreach($penalty in @($script:windowState.snapshot.Penalties | Select-Object -First 3)){
                [void]$bits.Add($(if($script:windowState.lang -eq 'pl-PL'){$penalty.Pl}else{$penalty.En}))
            }
        }
        $extra=$(if($bits.Count){$bits -join ' '}else{$script:windowState.t.scoreClear})
        $script:windowState.ui.Score.Text=($script:windowState.t.checksLine -f $script:windowState.snapshot.ChecksPassed,$script:windowState.snapshot.ChecksTotal)+' '+$extra
        # AUDIT: NF-01 - the score does not change every second: it says which analysis it comes from.
        $cpuSample=$script:windowState.snapshot.Measurements | Where-Object Id -eq 'cpu'
        $ramSample=$script:windowState.snapshot.Measurements | Where-Object Id -eq 'memoryAvailable'
        if ($cpuSample.Status -eq 'measured' -and $ramSample.Status -eq 'measured') {
            $script:windowState.ui.Score.Text+=' '+($script:windowState.t.transientReadings -f $cpuSample.Value,$ramSample.Value)
        }
        $analysisAt=Format-Wtp20AnalysisTime
        if ($analysisAt) { $script:windowState.ui.Score.Text=($script:windowState.t.scoreFrom -f $analysisAt)+' '+$script:windowState.ui.Score.Text }
        $script:windowState.ui.Detail.Text=$script:windowState.ui.Detail.Text+' '+$script:windowState.t.scoreExplain
    }
    else{$script:windowState.ui.Score.Text=$script:windowState.t.scorePending}
    $shown=Evidence-Lines
    $script:windowState.ui.Analysis.Text=$shown
    $script:windowState.ui.Evidence.Text=$shown
    $script:windowState.ui.EngineerEvidence.Text=$shown
    Render-PowerPlan
    $script:windowState.ui.PowerValue.Text=$(if($power){[string]$power}else{$script:windowState.t.missing})
    $script:windowState.ui.PowerGuid.Text=$(if($guid){$script:windowState.t.guidLabel+': '+[string]$guid}else{$script:windowState.t.missing})
    $script:windowState.ui.Reports.Text=Report-Text
    $script:windowState.ui.Chip.Text=$(if($script:windowState.worker){$script:windowState.t.busy}else{$script:windowState.t.alphaChip})
    Update-Mode
}
function Refresh-Theme {
    param([switch]$Animate)
    $dark=$script:windowState.theme -eq 'dark'
    $hex=Get-Wtp20Palette $script:windowState.theme
    $animateColors=$Animate.IsPresent
    foreach ($key in $hex.Keys) {
        $color=[Windows.Media.ColorConverter]::ConvertFromString($hex[$key])
        if (!$script:windowState.brush.ContainsKey($key)) {
            $script:windowState.brush[$key]=[Windows.Media.SolidColorBrush]::new($color)
            continue
        }
        $brush=$script:windowState.brush[$key]
        $from=$brush.Color
        $brush.BeginAnimation([Windows.Media.SolidColorBrush]::ColorProperty,$null)
        $brush.Color=$color
        if ($animateColors) {
            $motion=[Windows.Media.Animation.ColorAnimation]::new($from,$color,[Windows.Duration]::new([TimeSpan]::FromMilliseconds(360)))
            $motion.FillBehavior='Stop'
            $motion.EasingFunction=[Windows.Media.Animation.CubicEase]::new()
            $brush.BeginAnimation([Windows.Media.SolidColorBrush]::ColorProperty,$motion)
        }
    }
    if (!$script:windowState.ui['rcStyled']) { Install-RcStyles $w; Enable-RcCopy $w; $script:windowState.ui['rcStyled']=$true }
    foreach ($k in $script:windowState.rcPaletteKeys) { $w.Resources['Rc'+$k]=Brush $hex[$k] }
    Set-Wtp20DarkTitleBar $w $dark
    Update-Wtp20Lamp $dark $animateColors
    $w.Background=$script:windowState.brush.Shell
    $w.Foreground=$script:windowState.brush.Text
    $root.Background=$script:windowState.brush.Shell
    foreach($el in @($script:windowState.paint.Surface)){if($el -is [System.Windows.Controls.Border]){$el.Background=$script:windowState.brush.Surface;$el.BorderBrush=$script:windowState.brush.Line}else{$el.Background=$script:windowState.brush.Surface;$el.BorderBrush=$script:windowState.brush.Line;$el.Foreground=$script:windowState.brush.Text}}
    foreach($el in @($script:windowState.paint.Raised)){if($el -is [System.Windows.Controls.Border]){$el.Background=$script:windowState.brush.Raised;$el.BorderBrush=$script:windowState.brush.Line}else{$el.Background=$script:windowState.brush.Raised;$el.BorderBrush=$script:windowState.brush.Line;$el.Foreground=$script:windowState.brush.Text}}
    foreach($el in @($script:windowState.paint.Text)){$el.Foreground=$script:windowState.brush.Text}
    foreach($el in @($script:windowState.paint.Muted)){$el.Foreground=$script:windowState.brush.Muted}
    foreach($el in @($script:windowState.paint.Hero)){$el.Foreground=$script:windowState.brush.Hero}
    foreach($el in @($script:windowState.paint.Analyze)){$el.Background=$script:windowState.brush.Sage;$el.BorderBrush=$script:windowState.brush.Sage;$el.Foreground=$script:windowState.brush.OnSage}
    $script:windowState.ring.Background=[System.Windows.Media.Brushes]::Transparent
    $script:windowState.ringTrack.Stroke=$script:windowState.brush.Line
    $script:windowState.ringArc.Stroke=$script:windowState.brush.Sage
    $tip=$(if($dark){$script:windowState.t.themeToLight}else{$script:windowState.t.themeToDark})
    $script:windowState.themeButton.ToolTip=$tip
    [System.Windows.Automation.AutomationProperties]::SetName($script:windowState.themeButton,$tip)
    Update-Nav
    Update-Mode
    if($script:windowState.ui.ContainsKey('PowerList') -and $script:windowState.ui.PowerList.Children.Count -gt 0){Paint-Power}
}
function Refresh-Texts {
    Load-Texts
    $w.Title=$script:windowState.t.title
    $script:windowState.ui.BrandSub.Text=$script:windowState.t.subtitle
    $script:windowState.ui.Eyebrow.Text=$script:windowState.t.eyebrow
    $script:windowState.ui.More.Text=$script:windowState.t.moreLabel
    $script:windowState.ui.SuiteGroup.Text=$script:windowState.t.suiteGroup
    $script:windowState.ui.SuiteHome.Text=$script:windowState.t.suiteGroup
    foreach($id in @($script:windowState.navButtons.Keys)){
        $key=$(if($id -eq 'power'){'powerNav'}elseif($id -eq 'smart'){'smartNav'}elseif($id -eq 'system'){'systemNav'}elseif($id -eq 'gaming'){'gaming'}else{$id})
        $script:windowState.navButtons[$id].Content=$script:windowState.t.$key
        [System.Windows.Automation.AutomationProperties]::SetName($script:windowState.navButtons[$id],[string]$script:windowState.t.$key)
    }
    $script:windowState.ui.Language.Content=$script:windowState.t.language
    $script:windowState.ui.Standard.Content=$script:windowState.t.standard
    $script:windowState.ui.EngineerMode.Content=$script:windowState.t.engineerMode
    $script:windowState.ui.Analyze.Content=$script:windowState.t.analyze
    $script:windowState.ui.Plan.Content=$script:windowState.t.heroOptimize
    $script:windowState.ui.Prepare.Content=$script:windowState.t.profilePreview
    $script:windowState.ui.SmartPreview.Content=$script:windowState.t.smartPreview
    $script:windowState.ui.SmartApply.Content=$script:windowState.t.smartApply
    $script:windowState.ui.SpecButton.Content=$script:windowState.t.specRun
    $script:windowState.ui.DebloatHead.Text=$script:windowState.t.debloatTitle
    $script:windowState.ui.DebloatNote.Text=$script:windowState.t.debloatNote
    $script:windowState.ui.DebloatPreview.Content=$script:windowState.t.debloatPreview
    $script:windowState.ui.PresetHead.Text=$script:windowState.t.presetHead
    $script:windowState.ui.PresetNote.Text=$script:windowState.t.presetNote
    $script:windowState.ui.PowerJournal.Content=$script:windowState.t.journalSave
    $script:windowState.ui.PowerUse.Content=$script:windowState.t.powerPreview
    $script:windowState.ui.DashUse.Content=$script:windowState.t.powerPreview
    $script:windowState.ui.PowerUndo.Content=$script:windowState.t.powerUndo
    $keepPowerButton.Content=$script:windowState.t.powerKeep
    $script:windowState.ui.IncludeAction.Content=$script:windowState.t.powerInclude
    $script:windowState.ui.JournalSave.Content=$script:windowState.t.journalSave
    $openPlans=$script:windowState.ui.DashPlans.Visibility -eq 'Visible'
    $script:windowState.ui.PlansToggle.Content=$(if($openPlans){$script:windowState.t.plansHide}else{$script:windowState.t.plansShow})
    $script:windowState.ui.GameRefresh.Content=$script:windowState.t.refreshList
    $script:windowState.ui.DnsButton.Content=$script:windowState.t.dnsRun
    $script:windowState.ui.MeasureBody.Text=$script:windowState.t.measureBody
    $script:windowState.ui.StartupHead.Text=$script:windowState.t.startupHead
    $script:windowState.ui.Apply.Content=$script:windowState.t.profileApply
    $script:windowState.ui.Apply.Visibility='Visible'
    $script:windowState.ui.PowerUndo.Visibility='Visible'
    $script:windowState.ui.HostChanges.Content=$script:windowState.t.hostChanges
    $script:windowState.ui.HostChangesNote.Text=$script:windowState.t.hostChangesNote+$(if ($script:windowState.domainReadOnly) { [Environment]::NewLine+$script:windowState.t.domainReadOnly } else { '' }) # AUDIT: NF-07
    if ($PowerLab) { $script:windowState.ui.BrandSub.Text=Power-Message $script:windowState.labStatus }
    $script:windowState.ui.Save.Content=$script:windowState.t.save
    $script:windowState.ui.Safe.Content=$script:windowState.t.safe
    $script:windowState.ui.Balanced.Content=$script:windowState.t.balanced
    $script:windowState.ui.Advanced.Content=$script:windowState.t.advanced
    $script:windowState.ui.Cards.power.Caption.Text=$script:windowState.t.powerCard
    $script:windowState.ui.Cards.gpu.Caption.Text=$script:windowState.t.gpuCard
    $script:windowState.ui.Cards.processes.Caption.Text=$script:windowState.t.processCard
    $script:windowState.ui.Cards.restart.Caption.Text=$script:windowState.t.restartCard
    foreach ($card in $script:windowState.ui.Cards.Values) {
        [Windows.Automation.AutomationProperties]::SetName($card.Border,$card.Caption.Text)
    }
    foreach($pair in @(@('featureAnalysis','featureAnalysis'),@('featureAnalysisBody','featureAnalysisBody'),@('featureOptimize','featureOptimize'),@('featureOptimizeBody','featureOptimizeBody'),@('featureRepair','featureRepair'),@('featureRepairBody','featureRepairBody'),@('featurePower','featurePower'),@('featurePowerBody','featurePowerBody'))){
        $script:windowState.ui[$pair[0]].Text=$script:windowState.t.($pair[1])
    }
    foreach($key in @('gamingBody','benchmarkBody','repairBody','recoveryBody','settingsBody','suiteSpecBody','suiteDebloatBody','suitePrivacyBody','suiteBootBody','suiteOemBody','suiteShellBody','suiteAppsBody','suiteAutomationBody','suiteLibraryBody','suiteHardeningBody','suiteUsersBody','suiteBackupBody','suiteVoiceBody','suiteCausesBody')){$script:windowState.ui[$key].Text=$script:windowState.t.$key}
    foreach($suiteId in @('suiteSpec','suiteDebloat','suitePrivacy','suiteBoot','suiteOem','suiteShell','suiteApps','suiteAutomation','suiteLibrary','suiteHardening','suiteUsers','suiteBackup','suiteVoice','suiteCauses')){
        $script:windowState.ui['home_'+$suiteId].Content=$script:windowState.t.$suiteId
        [System.Windows.Automation.AutomationProperties]::SetName($script:windowState.ui['home_'+$suiteId],[string]$script:windowState.t.$suiteId)
    }
    $script:windowState.ui.profileDnsChoice.Text=$script:windowState.t.profileDnsChoice
    $script:windowState.ui.profileSearchChoice.Text=$script:windowState.t.profileSearchChoice
    Update-SuiteLabels
    $note=$(if($script:windowState.mode -eq 'engineer'){$script:windowState.t.modeEngineerNote}else{$script:windowState.t.modeStandardNote})
    $script:windowState.ui.settingsBody.Text=$script:windowState.t.settingsBody+' '+$note+' '+$script:windowState.t.uKeys
    $script:windowState.ui.EngineerBody.Text=$script:windowState.t.legacyInfo
    $script:windowState.ui.Heading.Text=$script:windowState.t.($script:windowState.pageTitle[$script:windowState.pageId])
    Refresh-Theme
    Update-Wtp20LiveTexts
    Render-View
    if($script:windowState.dnsReport){Show-Dns $script:windowState.dnsReport}
    Refresh-Journal
    Refresh-WorkflowTexts
    Update-RcCaptures
    Update-ULabels
    foreach ($name in $script:windowState.ui.Keys) {
        $control=$script:windowState.ui[$name]
        if ($control -is [Windows.Controls.Primitives.ButtonBase] -and $control.Content -is [string] -and $control.Content) {
            [Windows.Automation.AutomationProperties]::SetName($control,[string]$control.Content)
        }
    }
    foreach ($page in @($script:windowState.pageResults.Keys)) {
        if (!$script:windowState.pageReads.ContainsKey($page)) { Show-PageReadResult $page $script:windowState.pageResults[$page] }
    }
    Remove-Wtp20RoleElements $script:windowState.ui.DebloatList  # AUDIT: RC3-32 (P1-13) - old rows leave the theme lists.
    $script:windowState.ui.DebloatList.Children.Clear()
    Render-Debloat
    Render-Profiles
    Render-Smart
    Render-Presets
}

function Save-View([string]$Path){
    $w.UpdateLayout()
    $bounds=[System.Windows.Media.VisualTreeHelper]::GetDescendantBounds($root)
    $width=[int][Math]::Ceiling([Math]::Max($root.ActualWidth,$bounds.Right)+$root.Margin.Left+$root.Margin.Right)
    $height=[int][Math]::Ceiling([Math]::Max($root.ActualHeight,$bounds.Bottom)+$root.Margin.Top+$root.Margin.Bottom)
    $bitmap=New-Object System.Windows.Media.Imaging.RenderTargetBitmap $width,$height,96,96,([System.Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($root)
    $encoder=New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $encoder.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream=[IO.File]::Create($Path)
    try{$encoder.Save($stream)}finally{$stream.Dispose()}
}

$hostPanel=New-Object System.Windows.Controls.StackPanel
$script:windowState.hostCheck=New-Object System.Windows.Controls.CheckBox
$script:windowState.hostCheck.IsChecked=$false
$script:windowState.hostCheck.IsEnabled=!$PowerLab
$script:windowState.hostCheck.Margin=(Thick 0 0 0 8)
Add-Role Text $script:windowState.hostCheck | Out-Null
$hostNote=New-Text Muted 13 $null
$hostNote.TextWrapping='Wrap'
$script:windowState.ui.HostChanges=$script:windowState.hostCheck
$script:windowState.ui.HostChangesNote=$hostNote
[void]$hostPanel.Children.Add($script:windowState.hostCheck)
[void]$hostPanel.Children.Add($hostNote)
[void]$script:windowState.pages['settings'].Children.Add((New-Surface $hostPanel))
$script:windowState.hostCheck.Add_Checked({
    $script:windowState.hostChanges=!$PowerLab
    Update-PowerControls
    Update-FlowGates
})
$script:windowState.hostCheck.Add_Unchecked({
    $script:windowState.hostChanges=$false
    Update-PowerControls
    Update-FlowGates
})

. (Join-Path $PSScriptRoot 'Workflows.ps1')

function Format-GameRecoveryLine($Session) {
    if ($Session.State -eq 'damaged') { return ($script:windowState.t.gameRecoveryDamaged -f $Session.Error) }
    $when=try { ([DateTimeOffset]::Parse([string]$Session.StartedAt,[Globalization.CultureInfo]::InvariantCulture)).ToLocalTime().ToString('g') } catch { [string]$Session.StartedAt }
    $line=('{0} (PID {1}) · {2}' -f $Session.ProcessName,$Session.ProcessId,$when)
    if ($Session.PowerChanged) { $line+=' · '+$script:windowState.t.gameRecoveryPower }
    if ($Session.Running) { $line+=' · '+$script:windowState.t.gameRecoveryRunning }
    return $line
}
function Show-GameRecovery($Sessions) {
    # AUDIT: P0-07 - one line per unfinished session; a list when there is more than one.
    $script:windowState.gameSessions=@($Sessions | Where-Object { $_ })
    if (!$script:windowState.gameSessions.Count) { $script:windowState.gameBar.Visibility='Collapsed'; return }
    $script:windowState.gameBarRestore.Content=$script:windowState.t.gameRecoveryRestore
    $script:windowState.gameBarKeep.Content=$script:windowState.t.gameRecoveryKeep
    $script:windowState.gameBarPick.ItemsSource=@(foreach ($session in $script:windowState.gameSessions) {
        [pscustomobject]@{Text=(Format-GameRecoveryLine $session);Path=$session.Path;State=$session.State}
    })
    $script:windowState.gameBarPick.SelectedIndex=0
    if ($script:windowState.gameSessions.Count -gt 1) {
        $script:windowState.gameBarText.Text=($script:windowState.t.gameRecoveryMany -f $script:windowState.gameSessions.Count)
        $script:windowState.gameBarPick.Visibility='Visible'
    } else {
        $only=$script:windowState.gameSessions[0]
        $script:windowState.gameBarText.Text=$(if ($only.State -eq 'damaged') { Format-GameRecoveryLine $only } else { $script:windowState.t.gameRecoveryOne -f (Format-GameRecoveryLine $only) })
        $script:windowState.gameBarPick.Visibility='Collapsed'
    }
    $script:windowState.gameBarRestore.IsEnabled=(@($script:windowState.gameSessions | Where-Object { $_.State -ne 'damaged' }).Count -gt 0)
    $script:windowState.gameBar.Visibility='Visible'
}
function Update-GameRecoveryAfterStop($Result) {
    $path=if ($Result.PSObject.Properties['JournalPath']) { [string]$Result.JournalPath } else { '' }
    if ($Result.State -eq 'closed') {
        $script:windowState.gameSessions=@($(if ($path) { $script:windowState.gameSessions | Where-Object { $_.Path -ne $path } }))
        Show-GameRecovery $script:windowState.gameSessions
        if ($script:windowState.closeAfterGameStop) { $script:windowState.closeAfterGameStop=$false; $script:windowState.closePending=$true }
        return
    }
    $script:windowState.closeAfterGameStop=$false
    if ($script:windowState.gameBar.Visibility -eq 'Visible' -and $Result.PSObject.Properties['Errors']) {
        $script:windowState.gameBarText.Text=($script:windowState.t.gameRecoveryFailed -f (@($Result.Errors) -join '; '))
    }
}
$script:windowState.gameBarRestore.Add_Click({
    $choice=$script:windowState.gameBarPick.SelectedItem
    if (!$choice -or $choice.State -eq 'damaged') { return }
    Start-Flow 'game' 'game-stop' @{OnProcessExit=$false;JournalPath=$choice.Path} -Consent -AllowHost
})
$script:windowState.gameBarKeep.Add_Click({ $script:windowState.gameBar.Visibility='Collapsed' })
$w.Add_ContentRendered({
    # AUDIT: P0-07 - look for unfinished game sessions once the window is visible.
    if (!$SelfTest) { $script:windowState.gameRecoveryPending=$true; $script:windowState.driftPending=$true }
})

$analyzeButton.Add_Click({
    if($script:windowState.worker -or $script:windowState.powerWorker -or $script:windowState.flowWorker -or $script:windowState.suiteWorker -or $script:windowState.extraWorker){return}
    $script:windowState.ui.Sentence.Text=$script:windowState.t.busy
    $script:windowState.ui.Chip.Text=$script:windowState.t.busy
    $script:windowState.worker=New-Wtp20WindowWorker
    # AUDIT: SC-04 - the analysis gets the live 10-second CPU average when the sampler has one.
    [void]$script:windowState.worker.AddScript('param($c) Get-Wtp20Analysis -CpuAverage $c').AddArgument((Get-Wtp20LiveCpuAverage))
    $script:windowState.async=$script:windowState.worker.BeginInvoke()
    Update-PowerControls
})
$applyButton.Add_Click({
    if ($script:windowState.ui.Apply.IsEnabled) { Confirm-ProfileExecution 'profile' }
})
$undoButton.Add_Click({
    if (!$script:windowState.ui.PowerUndo.IsEnabled) { return }
    $entry=$script:windowState.recoveryRecord
    $prompt=$script:windowState.t.powerUndoConfirm -f $entry.BeforeName
    if ((Show-RcMessage $prompt $script:windowState.t.powerUndo 'YesNo') -eq 'Yes') {
        Start-PowerOperation 'undo' $entry.Id
    }
})
$keepPowerButton.Add_Click({
    if (!$keepPowerButton.IsEnabled) { return }
    try {
        $active=Get-Wtp20PowerPlans | Where-Object Active
        $prompt=$script:windowState.t.powerKeepConfirm -f $active.Name
        if (Request-Wtp20Word $script:windowState.t.powerKeep $prompt) {
            Start-PowerOperation 'keep' @{Id=$script:windowState.recoveryRecord.Id;Guid=$active.Guid}
        }
    } catch {
        $script:windowState.recoveryError=$_.Exception.Message
        Refresh-Journal
    }
})
$timer=New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval=[TimeSpan]::FromMilliseconds(200)
