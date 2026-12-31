# Builds the v19 function pages. Called from App.ps1 after the window helpers exist.

function Add-SuiteLabel([string]$Key,$Control) {
    $script:windowState.suiteLabels=@($script:windowState.suiteLabels)+@([pscustomobject]@{Key=$Key;Control=$Control})
}
function Add-SuiteButton([string]$Key,$Tag) {
    $button=New-Button
    $button.HorizontalAlignment='Left'
    $button.Margin=(Thick 0 8 8 0)
    $button.Tag=$Tag
    Add-Role Raised $button | Out-Null
    Add-SuiteLabel $Key $button
    $button.Add_Click({
        param($sender,$eventArgs)
        Start-Wtp20Suite $sender.Tag
    })
    return $button
}
function Add-SuitePage([string]$Id,[string]$BodyKey,[scriptblock]$Fill,$Data) {
    $page=New-PageHost
    $stack=New-Object System.Windows.Controls.StackPanel
    $body=New-Text Text 15 $null
    $result=New-RcOutput
    $result.Margin=(Thick 0 12 0 0)
    $script:windowState.ui[$BodyKey]=$body
    $script:windowState.ui['suiteOut_'+$Id]=$result
    [void]$stack.Children.Add($body)
    & $Fill $stack $Data
    [void]$stack.Children.Add($result)
    Add-RcPathButton $stack $result
    [void]$page.Children.Add((New-Surface $stack))
    $script:windowState.pages[$Id]=$page
    $script:windowState.pageTitle[$Id]=$Id
    [void]$pageHost.Children.Add($page)
}
function Start-Wtp20Suite($Tag) {
    $page=[string]$Tag.Page
    $out=$script:windowState.ui['suiteOut_'+$page]
    if ($script:windowState.suiteWorker -or $script:windowState.worker -or $script:windowState.powerWorker -or $script:windowState.extraWorker -or $script:windowState.flowWorker) {
        if ($page -eq 'suiteApps') { $out.Text=$script:windowState.t.appsOccupied+[Environment]::NewLine+$script:windowState.ui['lastApps'] } else { $out.Text=$script:windowState.t.suiteBusy }
        return
    }
    $op=[string]$Tag.Op
    $arg=$null
    if ($Tag.PSObject.Properties.Name -contains 'Arg') { $arg=$Tag.Arg }
    if ($op -eq 'debloat-state') {
        # AUDIT: RC2-03 - fixed local path only.
        $folder=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'WinTunePro\state'
        $path=Join-Path $folder 'maximum-state.json'
        $out.Text=$path
        if (![IO.Directory]::Exists($folder)) { $out.Text+=[Environment]::NewLine+$script:windowState.t.rcNoFolder; return }
        $target=if ([IO.File]::Exists($path)) { $path } else { $out.Text+=[Environment]::NewLine+$script:windowState.t.rcNoExport; $folder }
        try { [void](Open-RcLocation $target) }
        catch { $out.Text+=[Environment]::NewLine+(Get-Wtp20SuiteErrorText $_.Exception.Message) }
        return
    }
    if ($op -eq 'debloat-apply') { $arg=[string]$script:windowState.suiteTier.SelectedItem.Id }
    if ($op -eq 'timed-debloat-review') {
        if (!(Test-HostExecution) -or $script:windowState.domainReadOnly) { $out.Text=$script:windowState.t.suiteNeedHost; return }
        $arg=[int]$script:windowState.timedDebloatMinutes.SelectedItem.Id
    }
    # AUDIT: P0-05 - the reading uses both choices, so it shows the plan that would run.
    if ($op -eq 'debloat-scan') { $arg=@{Tier=[string]$script:windowState.suiteTier.SelectedItem.Id;Persist=([string]$script:windowState.suiteDuration.SelectedItem.Id -eq 'persistent')} }
    if ($op -in @('apps-read','apps-install')) {
        $file=Open-FlowFile 'Windows Package Manager (*.json)|*.json'
        if (!$file) { return }
        $arg=$file
    }
    if ($op -eq 'voice-listen') {
        if (!(Test-HostExecution)) { $out.Text=$script:windowState.t.suiteNeedHost; return }
        if (!(Request-Wtp20Word $script:windowState.t.voiceListen $script:windowState.t.voiceListenNote)) { return }
        $path=Join-Path $PSScriptRoot 'voice-host.ps1' # AUDIT: P0-02 MIG-10 - the voice host is a v20 file.
        $exe=Get-Wtp20WindowsPowerShellPath # AUDIT: P0-02 Z-02
        try {
            Assert-Wtp20Package
            Start-Process -FilePath $exe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $path),'-Language',$script:windowState.lang.Substring(0,2),'-RequireLocalConfirmation')
            $out.Text=$script:windowState.t.voiceListenStarted
        } catch { $out.Text=Get-Wtp20SuiteErrorText $_.Exception.Message }
        return
    }
    if ($op -eq 'recipe-save') {
        $arg=Get-Wtp20RecipeArgument
        if (!$arg) { $out.Text=$script:windowState.t.recipeNoProfile; return }
    }
    if ($op -eq 'spec-save') {
        $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.specGenerate -Message $script:windowState.t.specDesktop
        if (!$answer.Accepted) { return }
    }
    if ($Tag.Write) {
        if ($op -ne 'backup-run' -and !(Test-HostExecution)) { $out.Text=$script:windowState.t.suiteNeedHost; return }
        if ($op -in @('backup-run','backup-restore')) {
            $arg=Select-Wtp20Folder $script:windowState.t.($Tag.Key)
            if (!$arg) { return }
            if ($op -eq 'backup-restore') {
                Start-Wtp20SuiteWorker $page 'backup-restore-review' $arg $false
                return
            }
        }
        if ($op -eq 'debloat-reapply' -and $arg -eq 'import') {
            if (!$script:windowState.ui.Advanced.IsChecked) { $out.Text=$script:windowState.t.powerResetAdvanced; return }
            $file=Open-FlowFile 'Debloat catalog (*.json)|*.json'
            if (!$file) { return }
            try { $preview=Get-Wtp20ImportPreview $file }
            catch { $out.Text=Get-Wtp20SuiteErrorText $_.Exception.Message; return }
            if (!(Request-Wtp20Word $script:windowState.t.debloatImport ($script:windowState.t.debloatReapplyNote+[Environment]::NewLine+$file+[Environment]::NewLine+$preview.Text))) { return }
            $arg=@{Path=$file;Hash=$preview.Hash}
        } elseif ($op -eq 'apps-install') {
            try { $review=Get-Wtp20AppPack -Path $arg }
            catch { $out.Text=Get-Wtp20SuiteErrorText $_.Exception.Message; return }
            # AUDIT: RC3-25 (section 6 item 04) - the consent says that winget accepts the package and source
            # terms, and names the source of every program (winget or Microsoft Store).
            $lines=@(foreach ($package in @($review.Packages)) {
                $source=if ([string]$package.Source -eq 'msstore') { 'Microsoft Store' } else { 'winget' }
                $script:windowState.t.appsInstallLine -f [string]$package.Id,$source
            })
            $description=$script:windowState.t.appsInstallNote+[Environment]::NewLine+($lines -join [Environment]::NewLine)
            if (!(Request-Wtp20Word $script:windowState.t.suiteInstall $description 'INSTALL')) { return }
            $arg=@{Path=$arg;Hash=$review.Hash}
        } elseif ($op -in @('appx-remove','oem-apply','legacy-autostart')) {
            # AUDIT: P1-06 - the installed packages or services are read in the worker; the choice
            # opens when that read ends (Complete-Wtp20Suite), so the window never freezes.
            # AUDIT: RC4-03 - the same two steps for the WinTunePro 19 autostart leftovers.
            if ($op -eq 'appx-remove' -and !$script:windowState.ui.Advanced.IsChecked) { $out.Text=$script:windowState.t.powerResetAdvanced; return }
            $script:windowState.removalPending=$op
            Start-Wtp20SuiteWorker $page $(switch ($op) { 'appx-remove' { 'appx-candidates' } 'legacy-autostart' { 'legacy-autostart-candidates' } default { 'oem-candidates' } }) $null $false
            return
        } elseif ($op -in @('fast-startup','renovation')) {
            # AUDIT: A2-03 A2-15 - restored v19 functions; their consent is in ToolsUi.ps1.
            Start-Wtp20ToolsChange $page $op $arg
            return
        } elseif ($op -eq 'shell-restore') {
            # AUDIT: RC4-06 - checked WinTunePro 19 copies join the list; choosing one imports it first.
            $items=@(Get-Wtp20ShellBackups)+@(Get-Wtp20LegacyShellBackups)
            if (!$items.Count) { $out.Text=$script:windowState.t.journalEmpty; return }
            $message=$script:windowState.t.shellRestoreChoice
            if (@($items | Where-Object { [string]$_.Id -like 'v19-*' }).Count) { $message+=[Environment]::NewLine+$script:windowState.t.shellRestoreV19 }
            $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.suiteShellBack -Message $message -Word 'YES' -Items $items
            if (!$answer.Accepted -or $answer.Selected.Count -ne 1) { return }
            $arg=$answer.Selected[0]
        } elseif ($op -eq 'privacy-apply') {
            # AUDIT: D-09 - read once before the decision. Submit the same rows the user saw.
            $catalog=@(Get-Wtp20PrivacyCatalog)
            $values=@{}
            foreach ($state in @(Get-Wtp20SelectionState -Operation privacy -Ids @($catalog | ForEach-Object Id))) {
                $values[$state.Id]=$state.State
            }
            $items=@(foreach ($item in $catalog) {
                $label=if ($script:windowState.lang -eq 'pl-PL') { $item.Pl } else { $item.En }
                $state=[string]$values[$item.Id]
                $current=switch -Regex ($state) {
                    '^value:' { $state.Substring(6) }
                    '^unset$' { $script:windowState.t.fastStartupStateUnset }
                    default { $script:windowState.t.fastStartupStateUnknown }
                }
                $line=$script:windowState.t.privacyPlanValue -f $label,$item.Name,$current,$item.OnValue
                [pscustomobject]@{Id=$item.Id;Title=$line;State=$state;Selected=$false}
            })
            $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.suitePrivacy -Message $script:windowState.t.privacyChoose -Word 'YES' -Items $items
            if (!$answer.Accepted -or !$answer.Selected.Count) { return }
            $arg=New-Wtp20SelectionRequest -Operation privacy -Items @($items | Where-Object { $_.Id -in $answer.Selected })
        } elseif ($op -eq 'debloat-apply') {
            # AUDIT: P0-05 D-09 - the consent shows the plan for the chosen tier and duration. A plan
            # older than 10 minutes, or for another choice, is read again first.
            $persist=[string]$script:windowState.suiteDuration.SelectedItem.Id -eq 'persistent'
            $known=$script:windowState.debloatPlan
            if (!$known -or [string]$known.Plan.Tier -ne [string]$arg -or [bool]$known.Plan.Persist -ne $persist -or ([DateTime]::UtcNow-$known.ReadAt).TotalMinutes -gt 10) {
                $script:windowState.debloatApplyPending=$true
                Start-Wtp20SuiteWorker $page 'debloat-scan' @{Tier=[string]$arg;Persist=$persist} $false
                return
            }
            Show-Wtp20DebloatConsent $page
            return
        } elseif ($op -eq 'hardening-apply' -and $arg -in @('Recommended','Strict')) {
            # AUDIT: P0-04 D-09 - the consent lists exactly what the executor changes, with each
            # item's state now; the approved plan hash goes with the request.
            $state=Get-Wtp20HardeningState -Tier $arg -SkipSlow
            $lines=if ($script:windowState.lang -eq 'pl-PL') { $state.LinesPl } else { $state.LinesEn }
            $head=if ($arg -eq 'Strict') { $script:windowState.t.hardeningStrictWarning } else { $script:windowState.t.suiteConfirm -f [string]$script:windowState.t.($Tag.Key) }
            # AUDIT: P1-09 - hardening makes a restore point first; the consent says so.
            $restoreNote=$script:windowState.t.restorePointNote -f (Get-Wtp20RestorePointPolicy).Drive
            if (!(Request-Wtp20Word $script:windowState.t.($Tag.Key) (@($head)+@($lines)+@('',$restoreNote) -join [Environment]::NewLine))) { return }
            $arg=@{Tier=$arg;PlanHash=(Get-Wtp20HardeningPlanHash -Tier $arg -Known $state.Known);Known=$state.Known}
        } else {
            $prompt=$script:windowState.t.suiteConfirm -f [string]$script:windowState.t.($Tag.Key)
            if ($op -eq 'debloat-reapply') { $prompt=$script:windowState.t.debloatReapplyNote }
            if ($op -eq 'shell-clear') { $prompt=$script:windowState.t.shellIrreversible }
            # AUDIT: P0-04 - switching VBS off lowers protection; the consent says so.
            if ($op -eq 'hardening-apply' -and $arg -eq 'DisableVbs') { $prompt=$script:windowState.t.hardeningVbsOffWarning }
            if (!(Request-Wtp20Word $script:windowState.t.($Tag.Key) $prompt)) { return }
        }
    }
    if ($op -eq 'voice-plan') {
        $script:windowState.chosenPlan=[string]$arg
        Show-Page 'power'
        Use-ChosenPlan
        return
    }
    Start-Wtp20SuiteWorker $page $op $arg ([bool]$Tag.Write)
}
function Start-Wtp20SuiteWorker([string]$Page,[string]$Op,$Argument,[bool]$Write,[switch]$AllowHost) {
    # One worker for every v19 page; the Debloat steps start it again from Complete-Wtp20Suite.
    $out=$script:windowState.ui['suiteOut_'+$Page]
    $out.Text=$script:windowState.t.suiteBusy
    if ($Page -eq 'suiteApps') {
        $script:windowState.ui['appsWatch']=[Diagnostics.Stopwatch]::StartNew()
        $script:windowState.ui['appsElapsed']=-1
    }
    $script:windowState.suitePage=$Page
    $script:windowState.suiteOp=$Op
    # AUDIT: W2 - kept so a Debloat journal decision can repeat exactly this request.
    $script:windowState.suiteLast=[pscustomobject]@{Page=$Page;Op=$Op;Argument=$Argument;Write=$Write;AllowHost=[bool]$AllowHost}
    $script:windowState.suiteWorker=New-Wtp20WindowWorker
    Update-PowerControls
    try {
        [void]$script:windowState.suiteWorker.AddScript({
            param($Operation,$Argument,$AllowHost,$Consent,$Language,$Lab)
            $ErrorActionPreference='Stop'
            $parameters=@{Operation=$Operation;Argument=$Argument;HostConsent=$AllowHost;Consent=$Consent;Language=$Language;PowerLab=$Lab}
            if ($Consent -and $Operation -notin @('debloat-apply','debloat-restore','privacy-apply','hardening-apply','automation-install','automation-remove','appx-remove','oem-apply','default-apply','default-restore','debloat-reapply','timed-debloat-apply','timed-debloat-undo','fast-startup','renovation','legacy-autostart')) {
                Use-Wtp20Mutation { Invoke-Wtp20SuiteOp @parameters }
            } else { Invoke-Wtp20SuiteOp @parameters }
        }.ToString()).AddArgument($Op).AddArgument($Argument).AddArgument([bool]($script:windowState.hostChanges -or $AllowHost)).AddArgument($Write).AddArgument($script:windowState.lang.Substring(0,2)).AddArgument([bool]$PowerLab)
        $script:windowState.suiteAsync=$script:windowState.suiteWorker.BeginInvoke()
    } catch {
        $script:windowState.suiteWorker.Dispose()
        $script:windowState.suiteWorker=$null
        Update-PowerControls
        $out.Text=Get-Wtp20SuiteErrorText $_.Exception.Message
    }
}
function Show-Wtp20DebloatConsent([string]$Page,[switch]$CpuMin) {
    # AUDIT: P0-05 D-09 D-14 DB-06 DB-08 DB-11 DB-12 - the consent lists the whole plan. Optional
    # services and programs start unchecked. The approved keys and their hash go to the executor;
    # ticked programs are first asked to close politely in the user's process.
    $out=$script:windowState.ui['suiteOut_'+$Page]
    $plan=$script:windowState.debloatPlan.Plan
    $language=if ($script:windowState.lang -eq 'en-US') { 'en' } else { 'pl' }
    $byKey=@{}
    foreach ($item in @($plan.Items)) { $byKey[[string]$item.Key]=$item }
    $mandatory=@($plan.Items | Where-Object { [string]$_.Mode -eq 'do' } | ForEach-Object { [string]$_.Key })
    # AUDIT: B14-P2 S5 - items the plan marks Preselect (messengers, cloud, launchers, background
    # helpers, Disabled for lfsvc and WerSvc) start ticked; the user can still untick them.
    $choices=@($plan.Items | Where-Object { [string]$_.Mode -eq 'optional' } | ForEach-Object {
        $preselect=[bool]($_.PSObject.Properties['Preselect'] -and $_.Preselect)
        [pscustomobject]@{Id=[string]$_.Key;Selected=$preselect;Title=$(if ($language -eq 'pl') { [string]$_.Pl } else { [string]$_.En })}
    })
    if (!$mandatory.Count -and !$choices.Count) { $out.Text=$script:windowState.t.debloatNothing; return }
    # AUDIT: P1-09 - System Restore off by policy: a tier that needs a restore point stops here,
    # before any program is asked to close.
    if ((Test-Wtp20NeedsRestorePoint -Operation 'debloat' -Argument @{Tier=[string]$plan.Tier;Persist=[bool]$plan.Persist}) -and (Get-Wtp20RestorePointPolicy).DisableSR) {
        $out.Text=$script:windowState.t.restore_point_policy
        return
    }
    $head=$script:windowState.t.debloatExecution -f $script:windowState.suiteTier.SelectedItem.Text,$script:windowState.suiteDuration.SelectedItem.Text
    # AUDIT: S5 - what Manual and Disabled mean, and that ticked programs close.
    $head=$head+[Environment]::NewLine+$script:windowState.t.debloatServiceModes
    $body=@(Format-Wtp20DebloatPlanLines $plan $language -ForConsent | Select-Object -Skip 1)
    if ($CpuMin) {
        $head=$out.Text
        $body=@()
        $choices=@(foreach ($i in $plan.Items) {
            $label=if ($language -eq 'pl') { $i.Pl+' • '+$i.Impact[0] } else { $i.En+' • '+$i.Impact[1] }
            [pscustomobject]@{Id=$i.Key;Title=$label;Selected=$false}
        })
    }
    $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.suiteDebloat -Message ((@($head)+$body) -join [Environment]::NewLine) -Word 'YES' -Items $choices
    if (!$answer.Accepted) { return }
    if ($CpuMin -and !@($answer.Selected).Count) { return }
    if ([string]$plan.Tier -in @('maximum','ultra') -and !(Request-Wtp20Word $script:windowState.t.suiteDebloat $script:windowState.t.debloatAdvanced ([string]$plan.Tier).ToUpperInvariant())) { return }
    $selected=@($answer.Selected | ForEach-Object { [string]$_ })
    $keys=@($mandatory+@($selected | Where-Object { $_ -notlike 'process|*' }))
    $apps=@($selected | Where-Object { $_ -like 'process|*' -and $byKey.ContainsKey($_) } | ForEach-Object { [string]$byKey[$_].Name })
    $script:windowState.debloatApply=@{Tier=[string]$plan.Tier;Persist=[bool]$plan.Persist;PlanItems=$keys;Apps=$apps;Language=$language
        Known=@($plan.Items | Where-Object { $_.Key -in $keys -and $_.Kind -in @('service','reg','userservice') } | Select-Object Key,En)}
    $script:windowState.debloatApply.PlanHash=Get-Wtp20DebloatPlanHash -Tier $plan.Tier -Persist $plan.Persist -Keys $keys -Known $script:windowState.debloatApply.Known -Apps $apps
    $script:windowState.debloatCloseText=$null
    # AUDIT: A06 - defer polite close to the guarded worker.
    if (!$keys.Count -and !$apps.Count) { $script:windowState.debloatApply=$null; $out.Text=$script:windowState.t.debloatNothing; return }
    Start-Wtp20SuiteWorker $Page 'debloat-apply' $script:windowState.debloatApply $true
}
function Show-Wtp20RemovalChoice([string]$Page,$Result) {
    # AUDIT: P1-06 - second half of Appx removal and OEM Debloat, after the worker read the list.
    $op=[string]$script:windowState.removalPending
    $script:windowState.removalPending=''
    $out=$script:windowState.ui['suiteOut_'+$Page]
    $choices=@($Result.Candidates)
    if (!$choices.Count) { $out.Text=$(if ($op -eq 'legacy-autostart') { $script:windowState.t.legacyAutostartNone } else { $script:windowState.t.appxNone }); return }
    if ($op -eq 'appx-remove') { Set-Wtp20AppxPresetTicks $choices }
    $choice=if ($op -eq 'appx-remove') {
        Show-Wtp20DecisionDialog -Title $script:windowState.t.appxRemove -Message $script:windowState.t.appxRemoveNote -Word 'REMOVE APPX V18' -Items $choices
    } elseif ($op -eq 'legacy-autostart') {
        Show-Wtp20DecisionDialog -Title $script:windowState.t.legacyAutostart -Message $script:windowState.t.legacyAutostartNote -Word 'YES' -Items $choices
    } else {
        Show-Wtp20DecisionDialog -Title $script:windowState.t.oemApply -Message $script:windowState.t.oemApplyNote -Word 'YES' -Items $choices
    }
    if (!$choice.Accepted -or !$choice.Selected.Count) { return }
    # AUDIT: D-09 - the plan is the chosen items with the state the worker read for this list.
    $chosen=@($choices | Where-Object { [string]$_.Id -in @($choice.Selected) })
    Start-Wtp20SuiteWorker $Page $op (New-Wtp20SelectionRequest -Operation $op -Items $chosen) $true
}
function Complete-Wtp20DebloatClose([string]$Page,$Result) {
    # AUDIT: D-14 - programs that ignored the polite close are listed; only the ticked ones are
    # force-closed. OK continues Debloat, Cancel stops it.
    $apply=$script:windowState.debloatApply
    if (!$apply) { return }
    $remaining=@($Result.Close.Remaining)
    $force=@()
    if ($remaining.Count) {
        $items=@($remaining | ForEach-Object { [pscustomobject]@{Id=[string]$_;Selected=$false;Title=[string]$_} })
        $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.suiteDebloat -Message $script:windowState.t.debloatForceQuestion -Items $items
        if (!$answer.Accepted) { $script:windowState.debloatApply=$null; return }
        $force=@($answer.Selected | ForEach-Object { [string]$_ })
    }
    $apply.Apps=$force
    $apply.PlanHash=Get-Wtp20DebloatPlanHash -Tier $apply.Tier -Persist $apply.Persist -Keys $apply.PlanItems -Known $apply.Known -Apps $force
    if (!@($apply.PlanItems).Count -and !$force.Count) { $script:windowState.debloatApply=$null; return }
    Start-Wtp20SuiteWorker $Page 'debloat-apply' $apply $true
}
function Get-Wtp20SuiteErrorText([string]$Code) {
    # AUDIT: S3 - an error code is shown as text: the main catalog first, then the power and
    # change messages (powerMessages), and only then the raw code.
    $t=$script:windowState.t
    $name=$Code
    if ($Code -like 'debloat_journal_decision:*') { $name='debloat_journal_decision' }
    $known=$t.PSObject.Properties[$name]
    if ($known) { return [string]$known.Value }
    if ($t.PSObject.Properties['powerMessages'] -and $t.powerMessages.PSObject.Properties[$name]) { return [string]$t.powerMessages.$name }
    # AUDIT: RC3-14 (P1-03) - an unknown code stays as it was; free text that is not ours (an exception
    # of Windows or PowerShell, often English in the Polish window) gets a sentence in the window
    # language first and is shown below only as labelled technical details for a bug report.
    $own=($Code -match '^[A-Za-z0-9_.:-]+$') -or ($script:windowState.lang -ne 'en-US' -and $Code -match '[ąćęłńóśźżĄĆĘŁŃÓŚŹŻ]')
    if ($own) { return ($t.suiteFailed -f $Code) }
    return ($t.suiteFailedRaw -f $Code)
}
function Request-Wtp20JournalDecision([string]$Code) {
    # AUDIT: W2 - the classic engine found a Debloat journal of another account, a damaged one or a
    # lone .bak copy. The user picks one way out here and the same request runs again with it.
    $parts=$Code.Split(':')
    if ($parts.Count -lt 3 -or !$script:windowState.suiteLast) { return }
    $last=$script:windowState.suiteLast
    $t=$script:windowState.t
    $options=@($parts[1].Split(',') | Where-Object { $_ -in @('adopt','archive','backup') })
    if (!$options.Count) { return }
    $reason=[string]$t.('debloatJournalReason_'+$parts[2])
    $items=@(foreach ($option in $options) { [pscustomobject]@{Id=$option;Selected=($option -eq $options[0]);Title=[string]$t.('debloatJournal_'+$option)} })
    $answer=Show-Wtp20DecisionDialog -Title $t.suiteDebloat -Message ($reason+[Environment]::NewLine+[Environment]::NewLine+$t.debloatJournalQuestion) -Word 'YES' -Items $items
    if (!$answer.Accepted -or @($answer.Selected).Count -ne 1) { return }
    $decision=[string]@($answer.Selected)[0]
    $argument=$last.Argument
    if ($argument -is [Collections.IDictionary]) {
        $copy=@{}
        foreach ($key in @($argument.Keys)) { $copy[$key]=$argument[$key] }
        $copy['JournalDecision']=$decision
        $argument=$copy
    } elseif ($null -eq $argument) {
        $argument=@{JournalDecision=$decision}
    } else { return }
    if ($last.Op -eq 'debloat-apply') { $script:windowState.debloatApply=$argument }
    Start-Wtp20SuiteWorker $last.Page $last.Op $argument $last.Write -AllowHost:$last.AllowHost
}
function Request-Wtp20DebloatRecovery([string]$Page) {
    # AUDIT: U15-PART - a Debloat stopped by an error keeps its finished steps in the journal. The window
    # offers their undo at once (typed YES); declining leaves it to the Restore Debloat button.
    $t=$script:windowState.t
    $answer=Show-Wtp20DecisionDialog -Title $t.suiteDebloat -Message ($script:windowState.ui['suiteOut_'+$Page].Text+[Environment]::NewLine+[Environment]::NewLine+$t.debloatInterruptedOffer) -Word 'YES'
    if (!$answer.Accepted) { return $false }
    Start-Wtp20SuiteWorker $Page 'debloat-restore' $null $true
    return $true
}
function Complete-Wtp20Suite {
    if ($script:windowState.suiteWorker -and $script:windowState.suitePage -eq 'suiteApps') {
        $ui=$script:windowState.ui
        $elapsed=[int][math]::Floor($ui.appsWatch.Elapsed.TotalSeconds)
        if ($elapsed -ne $ui.appsElapsed) {
            $ui.appsElapsed=$elapsed
            $opKey=@{'apps-local'='appsLocal';'apps-read'='suiteRead';'apps-install'='suiteInstall';'apps-export'='suiteExport'}[$script:windowState.suiteOp]
            $ui.suiteOut_suiteApps.Text=($script:windowState.t.appsWait -f $script:windowState.t.$opKey,$elapsed)+[Environment]::NewLine+$ui['lastApps']
        }
    }
    if (-not $script:windowState.suiteWorker -or -not $script:windowState.suiteAsync.IsCompleted) { return }
    $page=$script:windowState.suitePage
    $op=[string]$script:windowState.suiteOp
    $out=$script:windowState.ui['suiteOut_'+$page]
    $result=$null
    $journalRetry=''
    $offerRestore=$false
    try {
        $rows=$script:windowState.suiteWorker.EndInvoke($script:windowState.suiteAsync)
        if ($script:windowState.suiteWorker.HadErrors -or @($rows).Count -lt 1) { throw 'suite_failed' }
        $result=$rows[0]
        $text=Format-Wtp20SuiteText -Result $result -Language $(if ($script:windowState.lang -eq 'en-US') {'en'} else {'pl'})
        if ($op -eq 'debloat-apply' -and $script:windowState.debloatCloseText) { $text=$script:windowState.debloatCloseText+[Environment]::NewLine+[Environment]::NewLine+$text }
        if ($page -eq 'suiteApps') {
            $text=($script:windowState.t.appsDone -f (Get-Date -Format 'dd.MM.yyyy HH:mm:ss'),$script:windowState.ui.appsWatch.Elapsed.TotalSeconds)+[Environment]::NewLine+$text
            $script:windowState.ui['lastApps']=$text
        }
        $out.Text=$text
    } catch {
        $result=$null
        $code=Get-RcWorkerError $script:windowState.suiteWorker $_ 'suite_failed'
        $out.Text=Get-Wtp20SuiteErrorText $code
        if ($page -eq 'suiteApps') { $out.Text+=[Environment]::NewLine+$script:windowState.ui['lastApps'] }
        if ($code -like 'debloat_journal_decision:*') { $journalRetry=$code }
        # AUDIT: RC4-01 - a Debloat stopped by the user offers the same undo as an interrupted one.
        if ($op -eq 'debloat-apply' -and $code -in @('debloat_interrupted','operation_cancelled')) { $offerRestore=$true }
        if ($op -like 'debloat-*') { $script:windowState.debloatApply=$null; $script:windowState.debloatApplyPending=$false; $script:windowState.debloatCloseText=$null }
        if ($op -like '*-candidates') { $script:windowState.removalPending='' }
        if ($op -eq 'renovation-diagnose') { $script:windowState.renovationMode='' }
    } finally {
        $script:windowState.suiteWorker.Dispose()
        $script:windowState.suiteWorker=$null
        $script:windowState.suiteAsync=$null
        Update-PowerControls
    }
    if ($op -in @('debloat-apply','debloat-restore','debloat-reapply','debloat-status')) {
        try {
            $summary=Read-RcDebloat
            if ($summary) {
                $detail=(Format-RcDebloat $summary)+[Environment]::NewLine+(Format-RcDebloatDetails $summary)
                $out.Text=$detail+[Environment]::NewLine+$out.Text
            } else { $out.Text+=[Environment]::NewLine+$script:windowState.t.journalEmpty }
        } catch { $out.Text+=[Environment]::NewLine+$script:windowState.t.unavailable+' • '+(Get-Wtp20SuiteErrorText $_.Exception.Message) }
    }
    if ($journalRetry) { Request-Wtp20JournalDecision $journalRetry; return }
    if ($offerRestore) { [void](Request-Wtp20DebloatRecovery $page); return }
    if (!$result) { return }
    # AUDIT: A2-03 A2-13 A2-14 - the next step of the restored v19 functions (ToolsUi.ps1).
    if (Complete-Wtp20ToolsStep $page $op $result) { return }
    # AUDIT: P0-05 D-14 - the next Debloat step starts only after this worker is released.
    if ($op -eq 'cpu-min') {
        if (!(Test-HostExecution) -or $script:windowState.domainReadOnly) { $out.Text+=[Environment]::NewLine+$script:windowState.t.suiteNeedHost; return }
        if (!$result.Plan.Items.Count) { $out.Text+=[Environment]::NewLine+$script:windowState.t.debloatNothing; return }
        $script:windowState.debloatPlan=[pscustomobject]@{Plan=$result.Plan;ReadAt=[DateTime]::UtcNow}
        try { Show-Wtp20DebloatConsent $page -CpuMin } finally { $script:windowState.debloatPlan=$null }
        return
    }
    if ($op -eq 'debloat-scan' -and $result.PSObject.Properties['Plan']) {
        $script:windowState.debloatPlan=[pscustomobject]@{Plan=$result.Plan;ReadAt=[DateTime]::UtcNow}
        if ($script:windowState.debloatApplyPending) { $script:windowState.debloatApplyPending=$false; Show-Wtp20DebloatConsent $page }
    } elseif ($op -like '*-candidates' -and $result.PSObject.Properties['Candidates'] -and $script:windowState.removalPending) {
        Show-Wtp20RemovalChoice $page $result
    } elseif ($op -eq 'debloat-close' -and $result.PSObject.Properties['Close']) {
        $script:windowState.debloatCloseText=$out.Text
        Complete-Wtp20DebloatClose $page $result
    } elseif ($op -eq 'backup-restore-review') {
        $plan=$result.UserRestore
        $prompt=@($script:windowState.t.backupRestoreHint)+@(if ($script:windowState.lang -eq 'pl-PL') { $result.LinesPl } else { $result.LinesEn })
        if (Request-Wtp20Word $script:windowState.t.backupRestore ($prompt -join [Environment]::NewLine) 'RESTORE USER FILES') {
            Start-Wtp20SuiteWorker $page 'backup-restore' @{Path=$plan.Root;Items=$plan.Items} $true
        }
    } elseif ($op -eq 'causes') {
        foreach ($key in $script:windowState.causeRoutes.Keys) {
            $script:windowState.causeRoutes[$key].Visibility=if ($key -in $result.RepairKeys -and !($key -eq 'WMI' -and 'WU' -in $result.RepairKeys)) { 'Visible' } else { 'Collapsed' }
        }
    } elseif ($op -eq 'timed-debloat-review') {
        $plan=$result.TimedPlan
        $choices=@(foreach ($entry in $plan.Items) {
            $start=if ($entry.Start -eq 3) { $script:windowState.t.timedStartManual } elseif ($entry.Delayed) { $script:windowState.t.timedStartDelayed } else { $script:windowState.t.timedStartAuto }
            $running=if ($entry.WasRunning) { $script:windowState.t.timedRunning } else { $script:windowState.t.timedStopped }
            [pscustomobject]@{Id=$entry.Name;Selected=$false;Title=($script:windowState.t.timedServiceRow -f $entry.Name,$start,$running)}
        })
        if (!$choices.Count) { $out.Text=$script:windowState.t.debloatNothing; return }
        $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.timedDebloatReview -Message ($script:windowState.t.timedConsent -f $plan.Minutes) -Word 'YES' -Items $choices
        if (!$answer.Accepted -or !$answer.Selected.Count) { return }
        $selected=@($plan.Items | Where-Object Name -in $answer.Selected)
        $arg=@{Minutes=$plan.Minutes;Names=@($selected | ForEach-Object Name);Hash=(Get-Wtp20TimedPlanHash -Minutes $plan.Minutes -Items $selected)}
        Start-Wtp20SuiteWorker $page 'timed-debloat-apply' $arg $true
    } elseif ($op -eq 'timed-debloat-history') {
        $open=@($result.TimedHistory | Where-Object State -ne 'damaged')
        if (!$open.Count) {
            $out.Text=if (@($result.TimedHistory).Count) { $script:windowState.t.timedDamaged } else { $script:windowState.t.journalEmpty }
            return
        }
        $choices=@(foreach ($record in $open) {
            $when=[DateTimeOffset]::Parse($record.DueUtc,[Globalization.CultureInfo]::InvariantCulture).ToLocalTime().ToString('g')
            [pscustomobject]@{Id=$record.Id;Selected=$false;Title=('{0} | {1} | {2}' -f $when,($record.Services.Name -join ', '),$record.Id)}
        })
        $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.timedDebloatUndo -Message $script:windowState.t.timedUndoQuestion -Word 'YES' -Items $choices
        if (!$answer.Accepted -or $answer.Selected.Count -ne 1) { return }
        Start-Wtp20SuiteWorker $page 'timed-debloat-undo' @{Id=$answer.Selected[0]} $true -AllowHost
    } elseif ($op -eq 'health-report-review' -and $result.PSObject.Properties['HealthReport']) {
        # AUDIT: F-04 - the list of files is shown before anything is written.
        $files=$result.HealthReport.Files
        $items=@(foreach ($name in @($files.Keys)) {
            [pscustomobject]@{Id=[string]$name;Selected=($name -ne 'errors.txt');Title=('{0} ({1:N1} KB)' -f $name,([Text.Encoding]::UTF8.GetByteCount([string]$files[$name])/1KB))}
        })
        $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.healthReport -Message ($script:windowState.t.healthReportQuestion+[Environment]::NewLine+[string]$files['errors.txt']) -Items $items
        if (!$answer.Accepted -or !@($answer.Selected).Count) { return }
        # An unticked file stays out of the ZIP.
        $kept=[ordered]@{}
        foreach ($name in @($files.Keys)) { if ([string]$name -in @($answer.Selected)) { $kept[[string]$name]=[string]$files[$name] } }
        Start-Wtp20SuiteWorker $page 'health-report-save' ([pscustomobject]@{Files=$kept}) $false
    } elseif ($op -eq 'health-report-save' -and $result.PSObject.Properties['Path']) {
        try { Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('/select,"{0}"' -f $result.Path) } catch { $null=$_ }
    } elseif ($op -eq 'debloat-apply') {
        $script:windowState.debloatApply=$null
        $script:windowState.debloatCloseText=$null
        $script:windowState.debloatPlan=$null
    }
}
function Install-Wtp20SuiteUi {
    # AUDIT: P0-05 D-14 - state of the Debloat steps (plan read, consent, polite close, apply).
    $script:windowState.suiteOp=''
    $script:windowState.debloatPlan=$null
    $script:windowState.debloatApply=$null
    $script:windowState.debloatApplyPending=$false
    $script:windowState.debloatCloseText=$null
    $script:windowState.removalPending=''
    $script:windowState.suiteTier=New-Object System.Windows.Controls.ComboBox
    $script:windowState.suiteTier.IsEditable=$false
    $script:windowState.suiteTier.Width=220
    $script:windowState.suiteTier.HorizontalAlignment='Left'
    # AUDIT: RC2-06 - the two lists share the row with buttons: same margin, so they line up and do not touch.
    $script:windowState.suiteTier.Margin=(Thick 0 8 8 0)
    $script:windowState.suiteTier.DisplayMemberPath='Text'
    $script:windowState.suiteDuration=New-Object System.Windows.Controls.ComboBox
    $script:windowState.suiteDuration.DisplayMemberPath='Text'
    $script:windowState.suiteDuration.Width=220
    $script:windowState.suiteDuration.HorizontalAlignment='Left'
    $script:windowState.suiteDuration.Margin=(Thick 0 8 8 0)
    $script:windowState.suiteTier.Add_SelectionChanged({ Update-Wtp20DebloatDurations })
    Add-SuitePage 'suiteSpec' 'suiteSpecBody' {
        param($stack)
        $row=New-Object System.Windows.Controls.WrapPanel
        [void]$row.Children.Add((Add-SuiteButton 'suiteRead' ([pscustomobject]@{Page='suiteSpec';Op='spec';Write=$false;Key='suiteRead'})))
        [void]$row.Children.Add((Add-SuiteButton 'specGenerate' ([pscustomobject]@{Page='suiteSpec';Op='spec-save';Write=$false;Key='specGenerate'})))
        # AUDIT: F-04 - read, show the file list, save after consent.
        [void]$row.Children.Add((Add-SuiteButton 'healthReport' ([pscustomobject]@{Page='suiteSpec';Op='health-report-review';Arg=@{IncludeErrors=$true};Write=$false;Key='healthReport'})))
        # AUDIT: F-06 - recommended and not recommended for this hardware, each with a reason.
        [void]$row.Children.Add((Add-SuiteButton 'hardwareAdvice' ([pscustomobject]@{Page='suiteSpec';Op='hardware-advice';Write=$false;Key='hardwareAdvice'})))
        [void]$stack.Children.Add($row)
    }
    Add-SuitePage 'suiteDebloat' 'suiteDebloatBody' {
        param($stack)
        $row=New-Object System.Windows.Controls.WrapPanel
        [void]$row.Children.Add($script:windowState.suiteTier)
        [void]$row.Children.Add($script:windowState.suiteDuration)
        [void]$row.Children.Add((Add-SuiteButton 'suiteRead' ([pscustomobject]@{Page='suiteDebloat';Op='debloat-scan';Write=$false;Key='suiteRead'})))
        [void]$row.Children.Add((Add-SuiteButton 'suiteApply' ([pscustomobject]@{Page='suiteDebloat';Op='debloat-apply';Write=$true;Key='suiteApply'})))
        [void]$row.Children.Add((Add-SuiteButton 'cpuMin' ([pscustomobject]@{Page='suiteDebloat';Op='cpu-min';Write=$false;Key='cpuMin'})))
        $script:windowState.ui.debloatRestore=Add-SuiteButton 'suiteRestore' ([pscustomobject]@{Page='suiteDebloat';Op='debloat-restore';Write=$true;Key='suiteRestore'})
        [void]$row.Children.Add($script:windowState.ui.debloatRestore)
        [void]$row.Children.Add((Add-SuiteButton 'debloatStatus' ([pscustomobject]@{Page='suiteDebloat';Op='debloat-status';Write=$false;Key='debloatStatus'})))
        # AUDIT: A2-06 - the v19 Appx sets Minimal, Safe and Gaming pre-tick the removal choice.
        [void]$row.Children.Add((New-Wtp20AppxPresetPicker))
        [void]$row.Children.Add((Add-SuiteButton 'appxRemove' ([pscustomobject]@{Page='suiteDebloat';Op='appx-remove';Write=$true;Key='appxRemove'})))
        [void]$row.Children.Add((Add-SuiteButton 'legacyAutostart' ([pscustomobject]@{Page='suiteDebloat';Op='legacy-autostart';Write=$true;Key='legacyAutostart'})))
        [void]$row.Children.Add((Add-SuiteButton 'debloatReapply' ([pscustomobject]@{Page='suiteDebloat';Op='debloat-reapply';Write=$true;Key='debloatReapply';Arg=$null})))
        [void]$row.Children.Add((Add-SuiteButton 'debloatImport' ([pscustomobject]@{Page='suiteDebloat';Op='debloat-reapply';Write=$true;Key='debloatImport';Arg='import'})))
        [void]$row.Children.Add((Add-SuiteButton 'debloatState' ([pscustomobject]@{Page='suiteDebloat';Op='debloat-state';Write=$false;Key='debloatState'})))
        [void]$stack.Children.Add($row)
        # AUDIT: D-16 - timed service changes have their own scope and undo.
        $timed=New-Object Windows.Controls.WrapPanel
        $script:windowState.timedDebloatMinutes=New-Object Windows.Controls.ComboBox
        $script:windowState.timedDebloatMinutes.DisplayMemberPath='Text'
        $script:windowState.timedDebloatMinutes.ItemsSource=@(30,60,120 | ForEach-Object { [pscustomobject]@{Id=$_;Text=('{0} min' -f $_)} })
        $script:windowState.timedDebloatMinutes.SelectedIndex=1
        $script:windowState.timedDebloatMinutes.Margin=(Thick 0 8 8 0)
        [void]$timed.Children.Add($script:windowState.timedDebloatMinutes)
        [void]$timed.Children.Add((Add-SuiteButton 'timedDebloatReview' ([pscustomobject]@{Page='suiteDebloat';Op='timed-debloat-review';Write=$false;Key='timedDebloatReview'})))
        [void]$timed.Children.Add((Add-SuiteButton 'timedDebloatUndo' ([pscustomobject]@{Page='suiteDebloat';Op='timed-debloat-history';Write=$false;Key='timedDebloatUndo'})))
        [void]$stack.Children.Add($timed)
    }
    $simple=@(
        @{Id='suitePrivacy';Body='suitePrivacyBody';Buttons=@(
            @{Key='suiteRead';Op='privacy-read';Write=$false},
            @{Key='suiteApply';Op='privacy-apply';Write=$true}
        )},
        @{Id='suiteBoot';Body='suiteBootBody';Buttons=@(
            @{Key='suiteRead';Op='boot';Write=$false},
            @{Key='bootReadAdmin';Op='boot-elevated';Write=$false},
            # AUDIT: A2-15 - Fast Startup from the v19 boot menu, with its undo in the Debloat backup.
            @{Key='fastStartupRead';Op='fast-startup-read';Write=$false},
            @{Key='fastStartupOff';Op='fast-startup';Write=$true;Arg=0},
            @{Key='fastStartupOn';Op='fast-startup';Write=$true;Arg=1}
        )},
        @{Id='suiteOem';Body='suiteOemBody';Buttons=@(@{Key='suiteRead';Op='oem-scan';Write=$false},@{Key='oemApply';Op='oem-apply';Write=$true})},
        # AUDIT: RC2-10 - the page is named "Pasek zadań i Start" / "Taskbar and Start"; the old
        # "Pulpit" label suggested it changed only the desktop.
        @{Id='suiteShell';Body='suiteShellBody';Buttons=@(
            @{Key='suiteClear';Op='shell-clear';Write=$true},
            @{Key='suiteTaskbar';Op='shell-taskbar';Write=$true},
            @{Key='suiteStartReset';Op='shell-start';Write=$true},
            @{Key='suiteShellBack';Op='shell-restore';Write=$true}
        )},
        @{Id='suiteApps';Body='suiteAppsBody';Buttons=@(
            @{Key='appsLocal';Op='apps-local';Write=$false},
            @{Key='suiteRead';Op='apps-read';Write=$false},
            @{Key='suiteExport';Op='apps-export';Write=$true},
            @{Key='suiteInstall';Op='apps-install';Write=$true}
        )},
        @{Id='suiteAutomation';Body='suiteAutomationBody';Buttons=@(
            @{Key='suiteRead';Op='automation';Write=$false},
            @{Key='automationInstall';Op='automation-install';Write=$true},
            @{Key='automationRemove';Op='automation-remove';Write=$true}
        )},
        @{Id='suiteLibrary';Body='suiteLibraryBody';Buttons=@(@{Key='suiteRead';Op='library';Write=$false},
            # AUDIT: A2-13 A2-14 - v19 recipes and the comparison of two sessions.
            @{Key='recipeUse';Op='recipes';Write=$false},@{Key='recipeSave';Op='recipe-save';Write=$false},@{Key='sessionCompare';Op='session-measurements';Write=$false},
            @{Key='testQuick';Op='selftest';Write=$false;Arg='Quick'},
            @{Key='testFull';Op='selftest';Write=$false;Arg='Full'},
            @{Key='testParser';Op='selftest';Write=$false;Arg='ParserOnly'}
        )},
        @{Id='suiteHardening';Body='suiteHardeningBody';Buttons=@(
            @{Key='suiteRead';Op='hardening-read';Write=$false},
            @{Key='hardeningRecommended';Op='hardening-apply';Write=$true;Arg='Recommended'},
            @{Key='hardeningStrict';Op='hardening-apply';Write=$true;Arg='Strict'},
            @{Key='hardeningEnableVbs';Op='hardening-apply';Write=$true;Arg='EnableVbs'},
            @{Key='hardeningDisableVbs';Op='hardening-apply';Write=$true;Arg='DisableVbs'}
        )},
        @{Id='suiteUsers';Body='suiteUsersBody';Buttons=@(
            @{Key='suiteRead';Op='sysprep-read';Write=$false},@{Key='defaultApply';Op='default-apply';Write=$true},@{Key='defaultRestore';Op='default-restore';Write=$true}
        )},
        @{Id='suiteBackup';Body='suiteBackupBody';Buttons=@(
            @{Key='suiteRead';Op='backup-read';Write=$false},
            @{Key='suiteCopy';Op='backup-run';Write=$true},@{Key='backupRestore';Op='backup-restore';Write=$true}
        )},
        @{Id='suiteCauses';Body='suiteCausesBody';Buttons=@(@{Key='suiteRead';Op='causes';Write=$false})}
    )
    foreach ($page in $simple) {
        $id=$page.Id
        Add-SuitePage $id $page.Body {
            param($stack,$data)
            $row=New-Object System.Windows.Controls.WrapPanel
            foreach ($button in @($data.Buttons)) {
                [void]$row.Children.Add((Add-SuiteButton $button.Key ([pscustomobject]@{Page=$data.Id;Op=$button.Op;Write=[bool]$button.Write;Key=$button.Key;Arg=$button['Arg']})))
            }
            [void]$stack.Children.Add($row)
            if ($data.Id -eq 'suiteCauses') {
                # AUDIT: P1-07b - open the page for a detected cause. Changes still need its own consent.
                $script:windowState.causeRoutes=@{}
                foreach ($route in @(
                    @{Id='SVC';Page='suiteDebloat';Label='rcGoRestore'},
                    # AUDIT: RC3-31 (P2-01) - each origin opens its own page: Restore Debloat only for own Debloat.
                    @{Id='DEBLOAT';Page='suiteDebloat';Label='rcGoRestore'},
                    @{Id='FOREIGN';Page='repair';Label='renovationTitle'},
                    @{Id='BOOT';Page='suiteBoot';Label='suiteBoot'},
                    @{Id='WU';Page='repair';Label='repair'},
                    @{Id='WMI';Page='repair';Label='repair'}
                )) {
                    $button=New-Button
                    $button.Tag=$route.Page
                    $button.Visibility='Collapsed'
                    Add-Role Raised $button | Out-Null
                    Add-SuiteLabel $route.Label $button
                    $button.Add_Click({
                        param($sender)
                        Show-Page ([string]$sender.Tag)
                        if ($sender.Tag -eq 'suiteDebloat') {
                            $target=$script:windowState.ui.debloatRestore
                            $target.UpdateLayout(); $target.BringIntoView(); [void]$target.Focus()
                        }
                    })
                    $script:windowState.causeRoutes[$route.Id]=$button
                    [void]$row.Children.Add($button)
                }
            }
        } $page
    }
    Add-SuitePage 'suiteVoice' 'suiteVoiceBody' {
        param($stack)
        $row=New-Object System.Windows.Controls.WrapPanel
        [void]$row.Children.Add((Add-SuiteButton 'suiteRead' ([pscustomobject]@{Page='suiteVoice';Op='voice';Write=$false;Key='suiteRead'})))
        [void]$row.Children.Add((Add-SuiteButton 'voiceListen' ([pscustomobject]@{Page='suiteVoice';Op='voice-listen';Write=$false;Key='voiceListen'})))
        [void]$row.Children.Add((Add-SuiteButton 'suitePlanFast' ([pscustomobject]@{Page='suiteVoice';Op='voice-plan';Write=$false;Key='suitePlanFast';Arg='8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'})))
        [void]$row.Children.Add((Add-SuiteButton 'suitePlanEco' ([pscustomobject]@{Page='suiteVoice';Op='voice-plan';Write=$false;Key='suitePlanEco';Arg='a1841308-3541-4fab-bc81-f71556f20b4a'})))
        [void]$row.Children.Add((Add-SuiteButton 'suitePowerOff' ([pscustomobject]@{Page='suiteVoice';Op='shutdown';Write=$true;Key='suitePowerOff';Arg='schedule'})))
        [void]$row.Children.Add((Add-SuiteButton 'suitePowerCancel' ([pscustomobject]@{Page='suiteVoice';Op='shutdown';Write=$true;Key='suitePowerCancel';Arg='cancel'})))
        [void]$stack.Children.Add($row)
    }
    $games=Add-SuiteButton 'suiteRead' ([pscustomobject]@{Page='gaming';Op='games';Write=$false;Key='suiteRead'})
    $gameOut=New-Text Text 14 $null
    $gameOut.Margin=(Thick 0 8 0 0)
    $script:windowState.ui['suiteOut_gaming']=$gameOut
    [void]$script:windowState.pages['gaming'].Children.Add((New-Surface $(
        $box=New-Object System.Windows.Controls.StackPanel
        [void]$box.Children.Add($games)
        [void]$box.Children.Add($gameOut)
        $box
    )))
    $powerOut=New-Text Text 14 $null
    $powerOut.Margin=(Thick 0 8 0 0)
    $script:windowState.ui['suiteOut_power']=$powerOut
    [void]$powerStack.Children.Add($powerOut)
}
function Update-Wtp20DebloatDurations {
    # AUDIT: P0-05 - the duration list holds only what the chosen tier allows: Standard until
    # restart, Aggressive both, Maximum and Ultra persistent. The executor checks the same table.
    if (-not $script:windowState.suiteDuration -or -not $script:windowState.suiteTier) { return }
    $tier=if ($script:windowState.suiteTier.SelectedItem) { [string]$script:windowState.suiteTier.SelectedItem.Id } else { 'standard' }
    $allowed=@((Get-Wtp20DebloatTierTable)[$tier].Durations)
    $previous=if ($script:windowState.suiteDuration.SelectedItem) { [string]$script:windowState.suiteDuration.SelectedItem.Id } else { '' }
    $ids=@('temporary','persistent')
    $items=@(for ($i=0;$i -lt $ids.Count;$i++) {
        if ($allowed -contains $ids[$i]) { [pscustomobject]@{Id=$ids[$i];Text=[string]$script:windowState.t.debloatDurations[$i]} }
    })
    $script:windowState.suiteDuration.ItemsSource=$items
    $script:windowState.suiteDuration.SelectedIndex=[Math]::Max(0,[Array]::IndexOf([string[]]@($items | ForEach-Object { $_.Id }),$previous))
}
function Update-SuiteLabels {
    $index=[Math]::Max(0,$script:windowState.suiteTier.SelectedIndex)
    $ids=@('standard','aggressive','maximum','ultra')
    $script:windowState.suiteTier.ItemsSource=@(for ($i=0;$i -lt $ids.Count;$i++) {
        [pscustomobject]@{Id=$ids[$i];Text=[string]$script:windowState.t.debloatTierNames[$i]}
    })
    $script:windowState.suiteTier.SelectedIndex=$index
    Update-Wtp20DebloatDurations
    foreach ($item in @($script:windowState.suiteLabels)) {
        if (-not $item) { continue }
        if ($item.Control -is [System.Windows.Controls.TextBlock]) { $item.Control.Text=[string]$script:windowState.t.($item.Key) }
        else { $item.Control.Content=[string]$script:windowState.t.($item.Key) }
    }
    Update-Wtp20ToolsLabels
}
