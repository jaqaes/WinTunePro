# AUDIT: RC2-11 - per entry undo uses the same validated commands as the original pages.
function Format-RcDate($At) {
    try {
        $date=[DateTimeOffset]$At
        if (!$At -or $date -eq [DateTimeOffset]::MinValue) { return '—' }
        return $date.ToLocalTime().ToString('dd.MM.yyyy HH:mm:ss')
    } catch { return '—' }
}
function Start-RcHistory {
    $s=$script:windowState
    if ($s.pageReads.ContainsKey('recovery')) { return }
    $s.flows.history.Result.Text=$s.t.flowBusy
    Remove-Wtp20RoleElements $s.ui.events  # AUDIT: RC3-32 (P1-13) - old rows leave the theme lists.
    $s.ui.events.Children.Clear()
    $reader=New-Wtp20WindowWorker
    try {
        # AUDIT: RC4-02 - the Appx recovery centre is read with the history; its failure never hides the history.
        [void]$reader.AddScript('$ErrorActionPreference="Stop"; [pscustomobject]@{Events=@(Get-RcHistory);Appx=@(try { Get-Wtp20AppxRecovery } catch { })}')
        $s.pageReads['recovery']=@{Reader=$reader;Async=$reader.BeginInvoke()}
    } catch { $reader.Dispose(); $s.flows.history.Result.Text=Get-Wtp20SuiteErrorText $_.Exception.Message }  # AUDIT: RC4-08
}
function Format-RcDebloat($Row) {
    # AUDIT: RC3-18 (P1-01) - restored in the last restore run and earlier are separate numbers, and so
    # are the entries Windows refused (nothing changed), the ones kept on purpose and the Appx apps to
    # reinstall by hand. A summary without these fields (older reader) shows 0 for them.
    $field={ param([string]$Name) if ($null -ne $Row.PSObject.Properties[$Name]) { [int]$Row.PSObject.Properties[$Name].Value } else { 0 } }
    $closedNow=& $field 'ClosedNow'
    $script:windowState.t.debloatStats -f (Format-RcDate $Row.At),$Row.Verified,$Row.Other,$Row.Unknown,$Row.Failed,
        $closedNow,([int]$Row.Closed-$closedNow),(& $field 'Unchanged'),(& $field 'Skipped'),(& $field 'Manual')
}
# AUDIT: RC2-05 - what Debloat confirmed, per section in the window language, then the entries
# that need a look (! differs, ? not read back, ↶ undo failed, ⊘ skipped on purpose, ⬇ reinstall by hand).
# AUDIT: RC3-14 (P1-03) - the reason of an issue comes from its code in the window language
# (rcDebloatErr_<code>), never as the raw Windows exception text.
function Format-RcDebloatDetails($Row) {
    $t=$script:windowState.t
    $lines=@(foreach ($k in @($Row.Kinds)) {
        $key='rcDebloatKind_'+$k.Kind
        $label=if ($t.PSObject.Properties[$key]) { [string]$t.$key } else { [string]$k.Kind }
        '✓ '+$label+' × '+$k.Count
    })
    $issueLines=@(foreach ($issue in @($Row.Issues)) {
        if ($issue -is [string]) { $issue; continue }
        $key='rcDebloatErr_'+[string]$issue.Code
        if ($issue.Code -and $t.PSObject.Properties[$key]) { [string]$issue.Mark+' '+[string]$issue.Name+' • '+[string]$t.$key } else { [string]$issue.Line }
    })
    (@($lines)+@($issueLines)) -join [Environment]::NewLine
}
# AUDIT: RC2-11 - one short state label per entry. The power sentences ("New plan active...")
# are only a fallback for power entries, so a profile or tuning entry never reads as a plan switch.
function Get-RcStateText($Event) {
    $t=$script:windowState.t
    $state=[string]$Event.State
    if (!$state) { $state='recorded' }
    if ($t.PSObject.Properties['rcState_'+$state]) { return [string]$t.('rcState_'+$state) }
    # Extension history keeps its own message codes (extInstalled, extRemoved, ...).
    if ($t.PSObject.Properties[$state] -and $t.$state -is [string]) { return [string]$t.$state }
    if ($Event.Kind -eq 'power' -and $t.powerMessages.PSObject.Properties[$state]) { return [string]$t.powerMessages.$state }
    return $state
}
function Show-RcHistory($Result) {
    $s=$script:windowState
    $panel=$s.ui.events
    Remove-Wtp20RoleElements $panel  # AUDIT: RC3-32 (P1-13) - old rows leave the theme lists.
    $panel.Children.Clear()
    $s.flows.history.Result.Text=if (!$Result) { $s.t.unavailable } elseif (!@($Result.Events).Count) { $s.t.journalEmpty } else { '' }
    if (!$Result) { return }
    Add-RcPlanButton $Result
    if ($Result.PSObject.Properties['Appx']) { Show-RcAppx $Result.Appx }
    foreach ($event in $Result.Events) {
        $line=New-Loose 14 SemiBold Text
        $status=Get-RcStateText $event
        $kindKey='rcKind'+$event.Kind
        $kind=if ($s.t.PSObject.Properties[$kindKey]) { $s.t.$kindKey } else { $event.Kind }
        $line.Text=(Format-RcDate $event.At)+'   •   '+$kind+'   •   '+$event.Title+'   •   '+$status
        $line.Margin=(Thick 0 12 0 4)
        Add-Role Text $line | Out-Null
        [void]$panel.Children.Add($line)
        if ($event.Kind -eq 'debloat' -and $event.Data -and $event.Data.PSObject.Properties['Verified']) {
            $stats=Add-LooseLine $panel (Format-RcDebloat $event.Data) Muted 13
            Add-Role Muted $stats | Out-Null
            $sections=Format-RcDebloatDetails $event.Data
            if ($sections) {
                $sectionLine=Add-LooseLine $panel $sections Muted 13
                Add-Role Muted $sectionLine | Out-Null
            }
        }
        # AUDIT: RC2-08 - an open plan switch says which plan is active now, so "Restore" is not a guess.
        if ($event.Kind -eq 'power' -and $event.Undo -and $event.Data -and $event.Data.PSObject.Properties['TargetGuid']) {
            $activePlan=@($s.powerPlans | Where-Object Active | Select-Object -First 1)
            if ($activePlan.Count -and [string]$activePlan[0].Guid -ne [string]$event.Data.TargetGuid) {
                $nowLine=Add-LooseLine $panel ($s.t.rcPowerNow -f $activePlan[0].Name) Muted 13
                Add-Role Muted $nowLine | Out-Null
            }
        }
        if ($event.Detail) {
            # AUDIT: RC2-05 RC2-11 - a journal read stops with a code; the timeline shows its text.
            # AUDIT: RC3-26 (section 6 item 07) - a damaged classic session has a code as well.
            $detail=if ($event.Kind -in @('debloat','classic') -and $event.State -eq 'damaged') { Power-Message ([string]$event.Detail) } else { [string]$event.Detail }
            $detailLine=Add-LooseLine $panel $detail Muted 13
            Add-Role Muted $detailLine | Out-Null
        }
        Add-RcEventLinks $panel $event
        if (!$event.Undo) { continue }
        $b=New-Button
        $b.Content=$s.t.rcUndo
        # AUDIT: RC2-06 RC2-11 - the button joins the theme palette, so a live switch repaints it.
        Add-Role Raised $b | Out-Null
        $b.HorizontalAlignment='Left'
        $b.Tag=$event
        [Windows.Automation.AutomationProperties]::SetName($b,($s.t.rcUndo+' '+$event.Title))
        $b.Add_Click({ param($sender) Invoke-RcUndo $sender.Tag })
        [void]$panel.Children.Add($b)
    }
}
function Get-RcEventLinks($Event) {
    # AUDIT: RC4-05 (audit 9.2) - what an entry can open: its session folder, its report and its id.
    $data=$Event.Data
    $get={ param([string]$Name)
        if ($data -is [Collections.IDictionary]) { if ($data.Contains($Name)) { return [string]$data[$Name] } else { return '' } }
        if ($null -ne $data -and $data.PSObject.Properties[$Name]) { return [string]$data.PSObject.Properties[$Name].Value }
        return '' }
    $id=& $get 'SessionId'
    if (!$id) { $id=& $get 'Id' }
    $folder=''
    $report=''
    $journal=& $get 'JournalPath'
    if ($journal -match '\A[A-Za-z]:\\') { $folder=Split-Path -Parent $journal; $report=Join-Path $folder 'report.html' }
    $common=[Environment]::GetFolderPath('CommonApplicationData')
    switch ([string]$Event.Kind) {
        'classic' { if ($id -match '^[A-Za-z0-9_.-]+$') { $folder=Join-Path $common ('WinTunePro-State-v18\Legacy\'+$id) } }
        'autostart' { $folder=& $get 'Folder' }
        'debloat' { if (!$folder) { $folder=Join-Path $common 'WinTunePro\state' } }
    }
    if ($folder -and ![IO.Directory]::Exists($folder)) { $folder='' }
    if ($report -and ![IO.File]::Exists($report)) { $report='' }
    if (!$report -and $folder -and $Event.Kind -in @('classic','profile')) {
        $html=@(Get-ChildItem -LiteralPath $folder -Filter '*.html' -File -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($html.Count) { $report=$html[0].FullName }
    }
    [pscustomobject]@{Folder=$folder;Id=$id;Report=$report}
}
function Add-RcEventLinks($Panel,$Event) {
    $s=$script:windowState
    $links=Get-RcEventLinks $Event
    $row=New-Object System.Windows.Controls.WrapPanel
    foreach ($kind in @('Folder','Report','Id')) {
        $value=[string]$links.$kind
        if (!$value) { continue }
        $b=New-Button
        $b.Content=@{Folder=$s.t.rcOpenFolder;Report=$s.t.rcOpenReport;Id=$s.t.rcCopyId}[$kind]
        $b.Margin=(Thick 0 4 8 4)
        $b.Tag=[pscustomobject]@{Kind=$kind;Value=$value}
        Add-Role Raised $b | Out-Null
        [Windows.Automation.AutomationProperties]::SetName($b,([string]$b.Content+' '+$Event.Title))
        $b.Add_Click({
            param($sender)
            $out=$script:windowState.flows.history.Result
            $tag=$sender.Tag
            try {
                if ($tag.Kind -eq 'Id') { [Windows.Clipboard]::SetText($tag.Value); $out.Text=$script:windowState.t.rcIdCopied -f $tag.Value }
                elseif ($tag.Kind -eq 'Report' -and $tag.Value -match '(?i)\.html?$' -and [IO.File]::Exists($tag.Value)) { Start-Process -FilePath $tag.Value }
                elseif (!(Open-RcLocation $tag.Value)) { $out.Text=$script:windowState.t.unavailable }
            } catch { $out.Text=$script:windowState.t.unavailable }
        })
        [void]$row.Children.Add($b)
    }
    if ($row.Children.Count) { [void]$Panel.Children.Add($row) }
}
function Add-RcPlanButton($Result) {
    # AUDIT: RC4-04 (audit 9.4) - the emergency recovery plan, written from this list, for the day the
    # window does not start; the note names the console that works without it.
    $s=$script:windowState
    $row=New-Object System.Windows.Controls.StackPanel
    $row.Orientation='Horizontal'
    $row.Margin=(Thick 0 0 0 8)
    $b=New-Button
    $b.Content=$s.t.rcPlanSave
    Add-Role Raised $b | Out-Null
    $b.Tag=@($Result.Events)
    $b.Add_Click({
        param($sender)
        try { $path=Save-Wtp20RecoveryPlan -Events $sender.Tag -Language $script:windowState.lang.Substring(0,2); $script:windowState.flows.history.Result.Text=$script:windowState.t.rcPlanSaved -f $path }
        catch { $script:windowState.flows.history.Result.Text=$script:windowState.t.unavailable }
    })
    [void]$row.Children.Add($b)
    $note=New-Loose 13 $null Muted
    $note.Text=$s.t.rcPlanNote
    $note.VerticalAlignment='Center'
    $note.Margin=(Thick 10 0 0 0)
    Add-Role Muted $note | Out-Null
    [void]$row.Children.Add($note)
    [void]$s.ui.events.Children.Add($row)
}
function Open-RcAppxStore($Row) {
    # The Store page of the package; without Microsoft Store the web catalogue search opens instead.
    $uri=[string]$Row.StoreUri
    try {
        if ($uri -notmatch '^ms-windows-store://(pdp/\?PFN=|search/\?query=)[A-Za-z0-9._-]+$') { throw 'store_uri' }
        Start-Process -FilePath $uri
    } catch {
        try { Start-Process -FilePath ('https://apps.microsoft.com/search?query='+[uri]::EscapeDataString([string]$Row.Name)) }
        catch { $script:windowState.flows.history.Result.Text=$script:windowState.t.rcAppxStoreFailed -f [string]$Row.Name }
    }
}
function Show-RcAppx($Rows) {
    # AUDIT: RC4-02 (audit 9.1) - Appx recovery centre above the history: the app, when it was removed, how
    # it comes back and whether it is installed now. A Store link per app, one automatic restore (Restore
    # Debloat, while a journal entry is open) and a new check after a reinstall.
    $s=$script:windowState
    $t=$s.t
    $rows=@($Rows | Where-Object { $_ })
    if (!$rows.Count) { return }
    $panel=$s.ui.events
    $head=New-Loose 15 SemiBold Text
    $head.Text=$t.rcAppxHead -f $rows.Count
    $head.Margin=(Thick 0 4 0 4)
    Add-Role Text $head | Out-Null
    [void]$panel.Children.Add($head)
    $note=Add-LooseLine $panel $t.rcAppxNote Muted 13
    Add-Role Muted $note | Out-Null
    foreach ($row in $rows) {
        $key='rcAppx_'+[string]$row.Status
        $state=if ($t.PSObject.Properties[$key]) { [string]$t.$key } else { [string]$row.Status }
        $scope=switch ($row.Scope) { CurrentUser {$t.rcAppxUser} Provisioned {$t.rcAppxNew} default {$row.Scope} }
        $line=Add-LooseLine $panel ($t.rcAppxRow -f ($row.Name+' • '+$scope),(Format-RcDate $row.RemovedAt),$state) Text 14
        Add-Role Text $line | Out-Null
        if ($row.Status -eq 'installed' -or $row.Scope -ne 'CurrentUser') { continue }
        $store=New-Button
        $store.Content=$t.rcAppxStore
        Add-Role Raised $store | Out-Null
        $store.HorizontalAlignment='Left'
        $store.Tag=$row
        [Windows.Automation.AutomationProperties]::SetName($store,($t.rcAppxStore+' '+[string]$row.Name))
        $store.Add_Click({ param($sender) Open-RcAppxStore $sender.Tag })
        [void]$panel.Children.Add($store)
    }
    $bar=New-Object System.Windows.Controls.StackPanel
    $bar.Orientation='Horizontal'
    $bar.Margin=(Thick 0 8 0 12)
    $again=New-Button
    $again.Content=$t.rcAppxRecheck
    Add-Role Raised $again | Out-Null
    $again.Add_Click({ Start-RcHistory })
    [void]$bar.Children.Add($again)
    if (@($rows | Where-Object { $_.Status -eq 'auto' }).Count) {
        $auto=New-Button
        $auto.Content=$t.rcAppxAuto
        $auto.Margin=(Thick 8 0 0 0)
        Add-Role Raised $auto | Out-Null
        $auto.Add_Click({ Invoke-RcUndo ([pscustomobject]@{Undo='debloat';Title='Debloat';At=$null;Data=$null}) })
        [void]$bar.Children.Add($auto)
    }
    [void]$panel.Children.Add($bar)
}
function Invoke-RcUndo($Event) {
    $s=$script:windowState
    $out=$s.flows.history.Result
    if ($s.worker -or $s.suiteWorker -or $s.powerWorker -or $s.extraWorker -or $s.flowWorker) { $out.Text=$s.t.flowBusy; $out.BringIntoView(); return }
    if (!(Test-HostExecution) -and !($Event.Undo -eq 'power' -and (Test-DirectSwitch))) { $out.Text=$s.t.suiteNeedHost; $out.BringIntoView(); return }
    $data=$Event.Data
    if ($Event.Undo -eq 'debloat') {
        Show-Page 'suiteDebloat'
        $s.ui.debloatRestore.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        return
    }
    $target=$Event.Title+' • '+(Format-RcDate $Event.At)
    if ($Event.Undo -eq 'power') {
        # AUDIT: RC2-08 - a plan switch is undone like the Undo button above: Yes or No, no typed word.
        if ((Show-RcMessage ($s.t.powerUndoConfirm -f $data.BeforeName) $s.t.powerUndo 'YesNo') -ne 'Yes') { return }
    } elseif (!(Request-Wtp20Word $s.t.rcUndo ($s.t.flowUndoConfirm -f $target))) { return }
    switch ($Event.Undo) {
        power { Start-PowerOperation undo $data.Id }
        rollback { Start-Extra guarded @{Operation='rollback';Data=@{Id=$data.SessionId;ActionId=''}} guarded }
        classic { Start-Extra guarded @{Operation='classic-rollback';Data=@{Id=$data.SessionId;Modules=@($data.Modules);Language=$s.lang.Substring(0,2)}} guarded }
        autostart {
            # AUDIT: RC4-03 A04 - entries of an older record that may never have been removed by WinTunePro: Yes or No.
            $uncertain=@(if ($data.PSObject.Properties['Uncertain']) { @($data.Uncertain) })
            $restoreUncertain=$uncertain.Count -and (Show-RcMessage ($s.t.autostartUncertain -f ($uncertain -join ', ')) $s.t.rcUndo 'YesNo') -eq 'Yes'
            Start-Extra guarded @{Operation='legacy-autostart-undo';Data=@{Id=[string]$data.Id;RestoreUncertain=[bool]$restoreUncertain}} guarded
        }
        timed { Show-Page 'suiteDebloat'; Start-Wtp20SuiteWorker suiteDebloat timed-debloat-undo @{Id=$data.Id} $true }
        tune { Start-Flow history tune-undo $data -Consent }
        profile { Start-Flow history profile-undo $data.Id -Consent }
        game { Start-Flow history game-stop $data -Consent }
        preset { Start-Flow history game-preset-undo $data.Id -Consent }
    }
    $s.ui['reloadHistory']=$true
    $s.ui.events.IsEnabled=$false
    $out.Text=$s.t.flowBusy
}
