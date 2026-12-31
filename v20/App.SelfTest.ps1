# Part of the WinTunePro 20 window script. App.ps1 dot-sources the parts in order, in its own
# script scope (AUDIT: MIG-11); run Start-WinTunePro.bat, not this file.
# The window self-test (Start.ps1 -SelfTest); App.ps1 returns after it.

    function Get-Wtp20ButtonWiring($Root) {
        # AUDIT: RC-BUTTONS - walks the window's logical tree and lists every push button (not check boxes
        # or radio buttons) that has neither a Click handler nor a command, so no button is a dummy.
        $storeProperty=[Windows.UIElement].GetProperty('EventHandlersStore',[Reflection.BindingFlags]'Instance,NonPublic')
        $found=New-Object System.Collections.ArrayList
        $unwired=New-Object System.Collections.ArrayList
        $queue=New-Object System.Collections.Queue
        $queue.Enqueue($Root)
        while ($queue.Count) {
            $node=$queue.Dequeue()
            if ($node -isnot [Windows.DependencyObject]) { continue }
            if ($node -is [Windows.Controls.Primitives.ButtonBase] -and $node -isnot [Windows.Controls.Primitives.ToggleButton]) {
                [void]$found.Add($node)
                $handlers=$null
                $store=$storeProperty.GetValue($node,$null)
                if ($store) { $handlers=$store.GetType().GetMethod('GetRoutedEventHandlers').Invoke($store,@([Windows.Controls.Primitives.ButtonBase]::ClickEvent)) }
                if ((!$handlers -or $handlers.Length -eq 0) -and !$node.Command) {
                    $label=if ($node.Tag) { [string]$node.Tag } elseif ($node.Content -is [string]) { $node.Content } else { $node.GetType().Name }
                    [void]$unwired.Add($label)
                }
            }
            foreach ($child in [Windows.LogicalTreeHelper]::GetChildren($node)) { $queue.Enqueue($child) }
        }
        [pscustomobject]@{ Found=$found; Unwired=@($unwired) }
    }
    $activeBefore=(Get-Wtp20PowerPlans | Where-Object Active).Guid
    $startupCheck=Get-Wtp20StartupList
    if(-not $startupCheck.ReadOnly -or $startupCheck.Kind -ne 'startup'){throw 'startup_not_readonly'}
    foreach($id in @($script:windowState.navButtons.Keys)){
        $script:windowState.navButtons[$id].RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent)))
        if($script:windowState.pageId -ne $id){throw "nav_$id"}
    }
    $script:windowState.theme='dark'
    Show-Page 'dashboard'
    Refresh-Theme
    $script:windowState.ui.Plan.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    if (!$script:windowState.worker -or $script:windowState.planMessage -ne 'analysis-running') { throw 'smart_optimize_did_not_start_analysis' }
    $shot=$TestOutput
    [void][IO.Directory]::CreateDirectory($shot)
    $script:windowState.shotDark=Join-Path $shot 'alpha-dark.png'
    $script:windowState.shotLight=Join-Path $shot 'alpha-light.png'
    $script:windowState.shotPower=Join-Path $shot 'alpha-power.png'
    $script:windowState.shotGames=Join-Path $shot 'alpha-games.png'
    $script:windowState.shotMeasure=Join-Path $shot 'alpha-measure.png'
    $script:windowState.shotPlan=Join-Path $shot 'alpha-smart-optimize.png'
    $script:windowState.deadline=[DateTime]::UtcNow.AddSeconds(90)
    $shotTimer=New-Object System.Windows.Threading.DispatcherTimer
    $shotTimer.Interval=[TimeSpan]::FromMilliseconds(500)
    $shotTimer.Add_Tick({
        try{
            if ($script:windowState.worker -and [DateTime]::UtcNow -lt $script:windowState.deadline) { return }
            if (!$script:windowState.snapshot) { throw 'analysis_worker_failed_or_timed_out' }
            $script:windowState.shotStep++
            if($script:windowState.shotStep -eq 1){
                if (!$script:windowState.reviewPlan -or $script:windowState.reviewPlan.Source -ne 'smart' -or $script:windowState.reviewPlan.AnalysisId -ne $script:windowState.snapshot.Id) {
                    throw 'smart_optimize_did_not_plan_from_analysis'
                }
                Show-Page 'dashboard'
                $w.UpdateLayout()
                foreach ($button in @($standardButton,$engineerButton,$themeButton,$analyzeButton,$planButton) +
                    @($statusGrid.Children) + @($featureGrid.Children)) {
                    # The live tiles made the dashboard taller: scroll each button into view, as a user would.
                    $button.BringIntoView()
                    $w.UpdateLayout()
                    $center=[Windows.Point]::new($button.ActualWidth/2,$button.ActualHeight/2)
                    $hit=$w.InputHitTest($button.TranslatePoint($center,$w))
                    while ($hit -and $hit -ne $button) {
                        $hit=if ($hit -is [Windows.Media.Visual]) {
                            [Windows.Media.VisualTreeHelper]::GetParent($hit)
                        } elseif ($hit -is [Windows.FrameworkContentElement]) { $hit.Parent } else { $null }
                    }
                    if ($hit -ne $button) { throw ('dashboard_button_hit_test: '+$button.Tag) }
                }
                $engineerButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                if ($script:windowState.mode -ne 'engineer' -or $script:windowState.pageId -ne 'engineer') { throw 'engineer_mode_navigation' }
                $standardButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                if ($script:windowState.mode -ne 'standard' -or $script:windowState.pageId -ne 'dashboard') { throw 'standard_mode_navigation' }
                Save-View $script:windowState.shotDark
                # AUDIT: RC2-02 RC2-06 RC2-13 - inspect actual controls in the dark theme.
                Show-Page 'benchmark'
                $w.UpdateLayout()
                $combo=$script:windowState.captureBefore
                if (!$combo.SelectedItem -or $combo.SelectedItem.State -ne 'empty' -or $combo.IsEnabled) { throw 'empty_capture_hint' }
                if (![Windows.SystemParameters]::HighContrast -and $combo.Background.Color -ne $script:windowState.brush.Raised.Color) { throw 'combo_dark_palette' }
                if (!$script:windowState.ui.suiteOut_suiteApps.IsReadOnly) { throw 'result_editable' }
                Save-View (Join-Path $TestOutput 'dark-benchmark.png')
                Show-Page 'suiteDebloat'
                $w.UpdateLayout()
                Save-View (Join-Path $TestOutput 'dark-debloat.png')
                Show-Page 'power'
            }
            elseif($script:windowState.shotStep -eq 2){
                $inactive=$script:windowState.powerPlans | Where-Object { !$_.Active } | Select-Object -First 1
                if($inactive){
                    $option=$script:windowState.ui.PowerList.Children | Where-Object Tag -eq $inactive.Guid
                    $option.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent)))
                    if(!$script:windowState.ui.PowerUse.IsEnabled -or $script:windowState.chosenPlan -ne $inactive.Guid){throw 'plan_picker_selection'}
                    Save-View $script:windowState.shotPower
                    $script:windowState.ui.PowerUse.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent)))
                    if($script:windowState.pageId -ne 'power' -or !$script:windowState.reviewPlan -or $script:windowState.reviewPlan.Source -ne 'manual' -or
                        $script:windowState.reviewPlan.Actions[0].TargetGuid -ne $inactive.Guid -or $script:windowState.ui.Apply.IsEnabled){throw 'manual_preview_flow'}
                    $script:windowState.ui.PowerJournal.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent)))
                    $saved=@(Get-Wtp20Journal -Directory $previewRoot)
                    if($saved.Count -ne 1 -or $saved[0].Result -ne 'not-executed' -or $saved[0].SelectedActionCount -ne 0){throw 'preview_journal_flow'}
                    Save-View $script:windowState.shotPlan
                    Show-Page 'recovery'
                    if($script:windowState.ui.PowerUndo.IsEnabled -or $script:windowState.ui.recoveryBody.Text -notlike "*$($saved[0].Tier)*"){throw 'recovery_preview_flow'}
                }
                Show-Page 'gaming'
            }
            elseif($script:windowState.shotStep -eq 3){
                if ($script:windowState.pageReads.ContainsKey('gaming') -and [DateTime]::UtcNow -lt $script:windowState.deadline) { $script:windowState.shotStep--; return }
                Save-View $script:windowState.shotGames
                Show-Page 'measure'
            }
            elseif($script:windowState.shotStep -eq 4){
                if ($script:windowState.pageReads.ContainsKey('measure') -and [DateTime]::UtcNow -lt $script:windowState.deadline) { $script:windowState.shotStep--; return }
                Save-View $script:windowState.shotMeasure
                Show-Page 'dashboard'
                $script:windowState.themeButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                Render-View
            }
            elseif($script:windowState.shotStep -eq 5){
                $savedTheme=(Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json).Theme
                # AUDIT: NF-05 - the light shell color comes from the palette (warm beige #E9D6A3).
                $colorReady=$script:windowState.brush.Shell.Color.ToString() -eq ('#FF'+(Get-Wtp20Palette 'light').Shell.TrimStart('#').ToUpperInvariant())
                $lampReady=$script:windowState.lamp.Glass.Opacity -ge 0.9
                if ($savedTheme -eq 'light' -and (-not $colorReady -or -not $lampReady)) {
                    if (-not $script:windowState.themeWait) { $script:windowState.themeWait=[DateTime]::UtcNow.AddSeconds(2) }
                    if ([DateTime]::UtcNow -lt $script:windowState.themeWait) { $script:windowState.shotStep--; return }
                }
                if ($savedTheme -ne 'light' -or -not $colorReady -or -not $lampReady) { throw 'theme_toggle_or_persistence' }
                $shotDir=Split-Path -Parent $script:windowState.shotLight
                Save-View $script:windowState.shotLight
                Show-Page 'suiteDebloat'
                Save-View (Join-Path $shotDir 'beta-debloat.png')
                # AUDIT: U15-PART - an interrupted Debloat offers the undo; declined, nothing starts.
                $offer=@{Accept=$false;Runs=@();Text=''}
                & {
                    function Show-Wtp20DecisionDialog { param($Title,$Message,$Word,$Items) $offer.Text=$Message; [pscustomobject]@{Accepted=($Word -ceq 'YES' -and $offer.Accept)} }
                    function Start-Wtp20SuiteWorker { param($Page,$Op,$Argument,$Write) $offer.Runs+=($Page+'|'+$Op+'|'+$Write) }
                    $offer.Declined=Request-Wtp20DebloatRecovery 'suiteDebloat'
                    $offer.Accept=$true
                    $offer.Accepted=Request-Wtp20DebloatRecovery 'suiteDebloat'
                }
                if ($offer.Declined -or !$offer.Accepted -or ($offer.Runs -join ';') -cne 'suiteDebloat|debloat-restore|True' -or
                    !$offer.Text.Contains([string]$script:windowState.t.debloatInterruptedOffer)) { throw 'debloat_recovery_offer' }
                Show-Page 'suiteSpec'
                Save-View (Join-Path $shotDir 'beta-spec.png')
                Show-Page 'suitePrivacy'
                Save-View (Join-Path $shotDir 'beta-privacy.png')
                # AUDIT: U18-RULES - the rule wizard is built, labelled, shows a tick result and runs nothing without consent.
                Show-Page 'suiteAutomation'
                $u=$script:windowState.ultimate
                foreach ($key in @('uRules','uApp','uDays','uDay1','uDay7','uLoadCpu','uPlan','uSaveRule','uRunRules','uStopRules','uRuleHistory')) {
                    $control=$u.Labels[$key]
                    $text=if ($control -is [Windows.Controls.TextBlock]) { $control.Text } else { [string]$control.Content }
                    if (!$text -or $text -eq $key) { throw ('rule_label_'+$key) }
                }
                if (@($u.uSource.ItemsSource)[1] -ne $script:windowState.t.uSrcAc -or $u.DayChecks.Count -ne 7) { throw 'rule_form' }
                $sample=[pscustomobject]@{Id=('a'*32);App='C:\Games\Game.exe';Source='ac';Days='135';Start='18:00';End='23:00';Cpu='40';Gpu='0';Ram='0';Priority='60';Plan='381b4222-f694-41f0-9685-ff5bb260df2e'}
                if ((Format-URule $sample) -notlike ('Game.exe*18:00'+[char]0x2013+'23:00*P60*')) { throw 'rule_format' }
                Show-URuleResult ([pscustomobject]@{Code='uIdle';Id=''})
                if ($u.RuleOutput.Text -notlike ('*'+$script:windowState.t.uIdle)) { throw 'rule_result' }
                if ($u.RuleTimer.IsEnabled -or $u.RuleWorker -or @($u.Approved).Count) { throw 'rules_running_without_consent' }
                Save-View (Join-Path $shotDir 'beta-rules.png')
                # AUDIT: U19-EXT - the Extension Manager is built and labelled; a result is shown without a dialog.
                Show-Page 'suiteLibrary'
                foreach ($key in @('uExt','uExtInstalled','uExtImport','uExtToggle','uExtExport','uExtRemove','uExtPack','uExtDocs','uExtPreview','uExtApply','uExtRun')) {
                    $control=$u.Labels[$key]
                    $text=if ($control -is [Windows.Controls.TextBlock]) { $control.Text } else { [string]$control.Content }
                    if (!$text -or $text -eq $key) { throw ('ext_label_'+$key) }
                }
                if (!@($u.uExtInstalled.ItemsSource).Count -or !$u.ExtDetail.Text) { throw 'ext_list' }
                Show-UExtResult ([pscustomobject]@{Op='recipe';Data=@{};Result=[pscustomobject]@{Text='self-test recipe';Findings=0}})
                if ($u.ExtOutput.Text -ne 'self-test recipe' -or $u.ExtNext) { throw 'ext_result' }
                $u.ExtPending=$null
                Save-View (Join-Path $shotDir 'beta-extensions.png')
                Show-Page 'smart'
                $env:WTP18_RUNS_ROOT=Join-Path $stateRoot 'profile-previews'
                Start-Extra 'preview' 'gaming' 'smart'
                $script:windowState.deadline=[DateTime]::UtcNow.AddSeconds(90)
            }
            elseif($script:windowState.shotStep -eq 6){
                if ($script:windowState.extraWorker -and [DateTime]::UtcNow -lt $script:windowState.deadline) { $script:windowState.shotStep--; return }
                $review=$script:windowState.profileReviews['smart']
                if (!$review -or !$review.Count -or $review.Lines.Count -le 12 -or
                    $script:windowState.ui.SmartText.Text -notlike '*power.use_high_performance*' -or
                    $script:windowState.ui.SmartText.Text -notlike '*service.xblauthmanager.manual*') { throw 'smart_preview_control_not_rendered' }
                Save-View (Join-Path (Split-Path -Parent $script:windowState.shotLight) 'beta-smart-review.png')
                # AUDIT: NF-01 D-01 - the sampler has been reading for many seconds by now.
                if (!$script:windowState.live -or !$script:windowState.live.ContainsKey('Heartbeat') -or !$script:windowState.live.ContainsKey('CpuAt')) { throw 'live_sampler_silent' }
                Show-Page 'dashboard'
                Update-Wtp20LiveTiles
                if ($script:windowState.liveTiles.cpu.Value.Text -notmatch '^\d{1,3}%$' -or $script:windowState.liveError) { throw ('live_tiles_not_painted: '+$script:windowState.liveError) }
                Save-View (Join-Path (Split-Path -Parent $script:windowState.shotLight) 'beta-live.png')
                $shotTimer.Stop()
                $check=Show-Wtp20DecisionDialog -Title $script:windowState.t.profileApply -Message $script:windowState.t.profileSelect -Word 'YES' -VerifyWordGate
                if (!$check.Accepted) { throw 'typed_confirmation_gate_failed' }
                $script:windowState.extraKind='apply'
                $script:windowState.extraTarget='smart'
                Show-Page 'smart'
                $example=[pscustomobject]@{ Outcome='Incomplete';Summary=[pscustomobject]@{Changed=1;Failed=1}
                    SessionId='test-session';OperationError='verification error';PostProcessingErrors=@();AutomaticRollback=@() }
                Show-ExtraResult $example
                Render-Smart
                if ($script:windowState.ui.SmartStatus.Text -ne ($script:windowState.t.applyDoneIncomplete -f 1) -or
                    $script:windowState.ui.SmartDetails.Text -notmatch 'verification error') { throw 'incomplete_result_hidden' }
                $example.OperationError=$null
                $example.Summary.Failed=0
                foreach ($outcome in @('Applied','Compliant','NoEligibleActions')) {
                    $example.Outcome=$outcome
                    $example.Summary.Changed=[int]($outcome -eq 'Applied')
                    Show-ExtraResult $example
                    Render-Smart
                    $expected=switch ($outcome) {
                        'Applied' { $script:windowState.t.applyDoneApplied -f 1 }
                        'Compliant' { $script:windowState.t.applyDoneCompliant }
                        'NoEligibleActions' { $script:windowState.t.applyDoneNoEligible }
                    }
                    if ($script:windowState.ui.SmartStatus.Text -ne $expected -or
                        !$script:windowState.ui.SmartDetails.Text.Contains('test-session')) { throw ('smart_outcome_'+$outcome) }
                    if ($outcome -eq 'Applied') {
                        Save-View (Join-Path (Split-Path -Parent $script:windowState.shotLight) 'beta-smart-applied.png')
                    }
                }
                Review-SmartPlan
                if ($script:windowState.ui.SmartStatus.Text -ne $script:windowState.t.applyDoneNoEligible) { throw 'analysis_overwrote_apply_result' }
                # AUDIT: RC-BUTTONS - the probe itself must tell a bare button from a wired one on this runtime.
                $bare=New-Object Windows.Controls.Button
                $wired=New-Object Windows.Controls.Button
                $wired.Add_Click({ })
                $probe=New-Object Windows.Controls.StackPanel
                [void]$probe.Children.Add($bare)
                [void]$probe.Children.Add($wired)
                if ((Get-Wtp20ButtonWiring $probe).Unwired.Count -ne 1) { throw 'button_probe' }
                $wiring=Get-Wtp20ButtonWiring $w
                $known=@($script:windowState.navButtons.Values)+@($script:windowState.ui.Plan,$script:windowState.ui.PowerUse,$script:windowState.ui.PowerJournal,$script:windowState.themeButton)
                foreach ($button in $known) { if (!$wiring.Found.Contains($button)) { throw 'button_walk_incomplete' } }
                if ($wiring.Unwired.Count) { throw ('buttons_without_action: '+($wiring.Unwired -join ', ')) }
                $script:windowState.buttonCount=$wiring.Found.Count
                $w.Close()}
        }catch{$script:windowState.selfTestError=$_;$shotTimer.Stop();$w.Close()}
    })
    $script:windowState.selfTestError=$null
    $shotTimer.Start()
    [void]$w.ShowDialog()
    if ($script:windowState.selfTestError) { throw $script:windowState.selfTestError }
    if ($script:windowState.shotStep -ne 6) { throw 'self_test_closed_before_completion' }
    if ($activeBefore -ne (Get-Wtp20PowerPlans | Where-Object Active).Guid) { throw 'live_active_scheme_changed' }
    $ids=@($script:windowState.snapshot.Measurements | ForEach-Object {$_.Id})
    if($ids -notcontains 'powerName' -or $ids -notcontains 'gpu'){throw 'dashboard_probes_missing'}
    if($script:windowState.snapshot.ChecksTotal -gt 0 -and $script:windowState.ui.RingValue.Text -notmatch '^\d{1,3}/100$'){throw 'score_format'}
    Write-Output ('GUI-SELFTEST-OK language='+$script:windowState.lang+' powershell='+$PSVersionTable.PSVersion+' plans='+@(Get-Wtp20PowerPlans).Count+' buttons='+$script:windowState.buttonCount+' native-settings-unchanged')
