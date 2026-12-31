# AUDIT: RC2-05 RC2-11 - read-only projections. Never run a command from a receipt.
# AUDIT: RC2-07 - allow only individually reviewed reversible changes from the catalog.
function Select-RcCpuItems($Items) {
    $impact=@{
        MapsBroker=@('mapy offline bez aktualizacji','offline maps stop updating')
        WSearch=@('wolniejsze wyszukiwanie i brak indeksowania','slower search and no indexing')
        WMPNetworkSvc=@('bez udostępniania multimediów','no network media sharing')
        XboxGipSvc=@('może wyłączyć akcesoria Xbox','Xbox accessories may stop working')
        XblAuthManager=@('może przerwać logowanie do Xbox','Xbox sign-in may fail')
        XblGameSave=@('brak synchronizacji zapisów gier Xbox','Xbox saved games will not sync')
        XboxNetApiSvc=@('może przerwać rozgrywkę sieciową Xbox','Xbox multiplayer may fail')
        PhoneSvc=@('funkcje telefonu mogą być niedostępne','phone features may be unavailable')
    }
    foreach ($item in $Items) {
        if ($item.Mode -notin @('do','optional')) { continue }
        $effect=$null
        if ($item.Kind -eq 'service') { $effect=$impact[$item.Name] }
        elseif ($item.Key -eq 'vendortask|\fraps') { $effect=@('licznik uruchomisz ręcznie','start the counter manually') }
        elseif ($item.Kind -in @('run','startup') -and $item.Name -match '(?i)\\(Discord|Spotify|Teams|Microsoft Teams|Steam|EpicGamesLauncher|OneDrive|Dropbox|Slack|Telegram|FRAPS)(\.lnk)?$') {
            $effect=@('uruchom ręcznie po logowaniu, aby wznowić powiadomienia lub synchronizację','start manually after login to resume notifications or sync')
        }
        if ($effect) {
            [pscustomobject]@{Key=$item.Key;Kind=$item.Kind;Name=$item.Name;Mode='optional';Preselect=$false;Pl=$item.Pl;En=$item.En;Impact=$effect}
        }
    }
}
function Get-RcCpuPlan($Language) {
    $plan=Get-Wtp20DebloatPlan -Tier maximum -Persist $true -Language $Language
    $plan.Items=@(Select-RcCpuItems $plan.Items)
    $services=@(Get-Service -ErrorAction SilentlyContinue)
    $pl=@("Minimum CPU • usługi Windows i aplikacji: $($services.Count), uruchomione: $(@($services | Where-Object Status -eq Running).Count).")
    $en=@("Minimum CPU • system and app services: $($services.Count), running: $(@($services | Where-Object Status -eq Running).Count).")
    foreach ($rule in @(
        @('^(MSI|SCM|Sendev)','MSI • zachowaj chłodzenie i klawisze Fn','MSI • keep cooling and Fn key support'),
        @('^(LMS|igfx|cphs|Intel)','Intel • pozostaw obsługę grafiki i ochrony treści','Intel • keep graphics and content protection services'),
        @('^(NvContainer|NVDisplay)','NVIDIA • nakładkę wyłącz w aplikacji NVIDIA, sterownik pozostaje aktywny','NVIDIA • turn the overlay off in the NVIDIA app, leave drivers enabled'),
        @('^(vmms|vmcompute|WSL|Lxss)','Hyper-V / WSL • zamknij nieużywane maszyny. Zachowaj sieć i usługi','Hyper-V / WSL • shut down unused guests. Keep network and services'),
        @('^(Xbox|Xbl|GamingServices|GameInput)','Xbox • jeśli grasz lub używasz pada, pozostaw te usługi','Xbox • retain these services for games and controllers')
    )) {
        $names=@($services | Where-Object Name -match $rule[0] | ForEach-Object Name)
        if ($names.Count) { $pl+=$rule[1]+' ('+($names -join ', ')+')'; $en+=$rule[2]+' ('+($names -join ', ')+')' }
    }
    $pl+='Wybrane zmiany pozostaną do cofnięcia. Przywróć Debloat obejmuje również poprzednie otwarte zmiany. Spadek CPU zależy od aktywności programów.'
    $en+='Changes persist until restored. Restore Debloat also includes previous open changes. CPU savings depend on app activity.'
    foreach ($item in $plan.Items) { $pl+=$item.Pl+' • '+$item.Impact[0]; $en+=$item.En+' • '+$item.Impact[1] }
    $result=New-Wtp20Suite $pl $en
    $result | Add-Member -NotePropertyName Plan -NotePropertyValue $plan -PassThru
}
function Get-RcField($Item,[string]$Key,$Default='') {
    if ($null -ne $Item -and $Item.PSObject.Properties[$Key]) { return $Item.$Key }
    return $Default
}
function Read-RcDebloat {
    $path=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'WinTunePro\state\debloat-restore.json'
    if (![IO.File]::Exists($path)) {
        # AUDIT: RC3-21 (section 6 item 06) - only the .bak copy is left (the main file was lost during a
        # save): the history shows an entry that needs recovery; Restore Debloat reads the .bak copy.
        if ([IO.File]::Exists($path+'.bak')) {
            return [pscustomobject]@{At=[IO.File]::GetLastWriteTimeUtc($path+'.bak').ToString('o');Verified=0;Other=0;Unknown=1;Failed=0;Closed=0
                ClosedNow=0;Unchanged=0;Skipped=0;Manual=0;Open=$true;Kinds=@()
                Issues=@([pscustomobject]@{Mark='?';Name='debloat-restore.json';Code='backup_only';Line='? debloat-restore.json.bak'})}
        }
        return
    }
    $state=Get-Content -LiteralPath (Get-Wtp20LocalFile $path '.json' 16MB).FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    if ((Get-RcField $state 'UserSid') -ne (Get-Wtp20OwnerSid)) { throw 'debloat_owner' }
    Get-RcDebloatSummary $state
}
function Get-RcDebloatErrorCode([string]$Text) {
    # AUDIT: RC3-14 (P1-03) - the same codes as Get-WtpDebloatErrorInfo (classic\DebloatRollback.ps1),
    # for journals written before RC 3 that hold only the raw (often English) error text.
    switch -Regex ($Text) {
        '^rollback_conflict$' { return 'conflict' }
        '^service_disabled$' { return 'disabled' }
        '(?i)cannot (be )?start|nie mo.na uruchomi|could not start' { return 'start_failed' }
        '(?i)Service-state read-back mismatch' { return 'state_mismatch' }
        '(?i)Startup type read-back mismatch|Delayed start read-back mismatch|sc\.exe config failed' { return 'startup_mismatch' }
        '(?i)access is denied|odmowa dost|unauthorized' { return 'access' }
        '(?i)Backup file is missing' { return 'backup_missing' }
        '(?i)Task is still disabled' { return 'task_disabled' }
        '(?i)read-back mismatch|missing during read-back' { return 'readback' }
    }
    return 'other'
}
function Get-RcDebloatSummary($State) {
    # Language-neutral: Kinds holds the confirmed count per journal section (the window names the
    # sections in its own language); Issues lists the entries that need a look, with their names.
    # AUDIT: RC3-18 (P1-01) - the closed entries are no longer one number. Restored in the last restore
    # run (ClosedNow) and earlier (Closed-ClosedNow), refused by Windows or nothing to change (Unchanged;
    # older journals closed these as RolledBack with a reason and no restore time), kept on purpose
    # (Skipped) and Appx apps left for a manual reinstall (Manual) are counted apart.
    # AUDIT: RC3-14 (P1-03) - an issue is an object (Mark, Name, Code, Line): the window names the reason
    # in its own language from Code; Line is the language-neutral fallback without the raw exception.
    $ok=0; $other=0; $unknown=0; $undoFailed=0; $closed=0; $closedNow=0; $unchanged=0; $skipped=0; $manual=0
    $sections=@('ServiceStartup','StoppedServices','DisabledTasks','Registry','RunEntries','StartupFiles','RemovedAppx')
    $lastRun=[string](Get-RcField $State 'LastRestoreRunId' '')
    $latest=$null
    if (!$lastRun) {
        # No run id (journal from before RC 3): the last run is what closed within 15 minutes of the newest restore.
        foreach ($kind in $sections) {
            foreach ($row in @(Get-RcField $State $kind $null)) {
                if (!$row -or [string](Get-RcField $row 'Status') -ne 'RolledBack') { continue }
                try { $when=[DateTimeOffset][string](Get-RcField $row 'RestoreCompletedAt' '') } catch { continue }
                if (!$latest -or $when -gt $latest) { $latest=$when }
            }
        }
    }
    $kinds=New-Object Collections.Generic.List[object]
    $issues=New-Object Collections.Generic.List[object]
    foreach ($kind in $sections) {
        $count=0
        foreach ($row in @(Get-RcField $State $kind $null)) {
            if (!$row) { continue }
            $status=[string](Get-RcField $row 'Status')
            $name=Get-RcField $row 'Name' (Get-RcField $row 'TaskName' (Get-RcField $row 'EntryId'))
            $restoredAt=[string](Get-RcField $row 'RestoreCompletedAt' '')
            if ($status -eq 'Unchanged' -or ($status -eq 'RolledBack' -and !$restoredAt -and [string](Get-RcField $row 'LastError' ''))) { $unchanged++; continue }
            if ($status -eq 'Skipped') {
                $skipped++
                $issues.Add([pscustomobject]@{Mark='⊘';Name=$name;Code=[string](Get-RcField $row 'LastErrorCode' 'skipped');Line="⊘ $name"})
                continue
            }
            if ($status -eq 'RolledBack') {
                $closed++
                $now=if ($lastRun) { [string](Get-RcField $row 'RestoreRunId' '') -eq $lastRun } else {
                    $hit=$false
                    if ($latest -and $restoredAt) { try { $hit=([DateTimeOffset]$restoredAt) -ge $latest.AddMinutes(-15) } catch { $hit=$false } }
                    $hit
                }
                if ($now) { $closedNow++ }
                continue
            }
            if ($status -eq 'ManualRestoreRequired') {
                $manual++
                $issues.Add([pscustomobject]@{Mark='⬇';Name=$name;Code='manual';Line="⬇ $name"})
                continue
            }
            $ev=Get-RcField $row 'Evidence' $null
            if ($status -eq 'RollbackFailed') {
                $undoFailed++
                $code=[string](Get-RcField $row 'LastErrorCode' '')
                if (!$code) { $code=Get-RcDebloatErrorCode ([string](Get-RcField $row 'LastError' '')) }
                $issues.Add([pscustomobject]@{Mark='↶';Name=$name;Code=$code;Line="↶ $name"})
                continue
            }
            switch (Get-RcField $ev 'Verification') {
                'verified' { $ok++; $count++ }
                'mismatch' { $other++; $issues.Add([pscustomobject]@{Mark='!';Name=$name;Code='';Line=("! $name • "+(Get-RcField $ev 'Actual')+' ≠ '+(Get-RcField $ev 'Expected'))}) }
                default { $unknown++; $issues.Add([pscustomobject]@{Mark='?';Name=$name;Code='';Line="? $name"}) }
            }
        }
        if ($count) { $kinds.Add([pscustomobject]@{Kind=$kind;Count=$count}) }
    }
    [pscustomobject]@{At=(Get-RcField $State 'Updated');Verified=$ok;Other=$other;Unknown=$unknown;Failed=$undoFailed;Closed=$closed
        ClosedNow=$closedNow;Unchanged=$unchanged;Skipped=$skipped;Manual=$manual
        Open=($ok+$other+$unknown+$undoFailed -gt 0);Kinds=@($kinds.ToArray());Issues=@($issues.ToArray())}
}
function New-RcEvent($At,$Kind,$Title,$Status,$Undo='',$Data=$null,$Detail='') {
    $date=[DateTimeOffset]::MinValue
    try { if ($At) { $date=[DateTimeOffset]$At } } catch { $date=[DateTimeOffset]::MinValue }
    [pscustomobject]@{At=$date;Kind=$Kind;Title=$Title;State=$Status;Undo=$Undo;Data=$Data;Detail=$Detail;Open=[bool]$Undo}
}
function Get-RcReceiptEvents {
    $sessions=@((Invoke-Wtp20HistoryReadLocal -Operation sessions).Items)
    foreach ($session in $sessions) {
        $action=''; $text=''; $status='recorded'
        if ($session.Damaged) { $status='damaged' }
        elseif ($session.RollbackableCount -gt 0 -and $session.Source -eq 'ProgramData') { $action='rollback'; $status='open' }
        $folder=Split-Path -Parent $session.JournalPath
        $receipt=Join-Path $folder 'change-receipt.json'
        if ([IO.File]::Exists($receipt)) {
            try {
                $obj=Get-Content -LiteralPath (Get-Wtp20LocalFile $receipt '.json' 16MB).FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($obj.SessionId -cne $session.SessionId) { throw 'receipt_mismatch' }
                $text=(@($obj.ChangedActionId) -join ', ')
                if (!$obj.Summary.Changed -and $obj.Summary.AlreadyCompliant -and !$obj.Summary.Failed) {
                    $status='rcCompliant'
                    $text='✓ '+(@($obj.AlreadyCompliantActionId) -join ', ')
                }
            } catch { $text='⚠ change-receipt.json' }
        }
        New-RcEvent $session.CreatedAt 'profile' ($session.Profile+' • '+$session.SessionId) $status $action $session ($text+[Environment]::NewLine+$folder)
    }
}
function Get-RcHistory {
    $sources=[ordered]@{
        power={
            foreach ($r in Get-Wtp20PowerTransactions) {
                $title=if ($r.State -eq 'damaged') { $r.Id } else { $r.BeforeName+' → '+$r.TargetName }
                $undo=if ($r.State -in @('applying','committed','undoing','recovery-required')) { 'power' } else { '' }
                New-RcEvent ([DateTimeOffset]::FromUnixTimeMilliseconds($r.UpdatedUtcMs)) power $title $r.State $undo $r
            }
        }
        debloat={
            # AUDIT: RC2-05 RC2-11 - a failed or foreign Debloat journal is one entry of its own;
            # the timed Debloat entries below are still read and listed.
            try {
                $d=Read-RcDebloat
                if ($d) {
                    $undo=if ($d.Open) { 'debloat' } else { '' }
                    $status=if (!$d.Open) {'rolled-back'} elseif ($d.Other+$d.Unknown+$d.Failed) {'recovery-required'} else {'open'}
                    New-RcEvent $d.At debloat 'Debloat' $status $undo $d
                }
            } catch {
                New-RcEvent $null debloat 'Debloat' 'damaged' '' $null $_.Exception.Message
            }
            foreach ($r in Get-Wtp20TimedDebloatHistory) {
                $action=if ($r.State -in @('active','applying','recovery-required')) { 'timed' } else { '' }
                New-RcEvent (Get-RcField $r 'CreatedUtc' $r.DueUtc) debloat ('Debloat • '+(@($r.Services | ForEach-Object Name) -join ', ')) $r.State $action $r
            }
        }
        profile={ Get-RcReceiptEvents }
        classic={
            foreach ($r in (Invoke-Wtp20HistoryReadLocal 'classic-sessions' @{Language='pl'}).Items) {
                # AUDIT: RC3-26 (section 6 item 07) - a damaged session stays in the timeline, without undo.
                if ([bool](Get-RcField $r 'Damaged' $false)) {
                    New-RcEvent (Get-RcField $r 'CreatedAt' $null) classic ('⚠ '+[string]$r.SessionId) damaged '' $r ('classic_session_'+[string](Get-RcField $r 'Reason' 'unreadable'))
                    continue
                }
                # AUDIT: RC2-11 - undo only while the session journal still has an entry that the
                # rollback has not closed; a fully restored session stays in the timeline as a record.
                $open=[int](Get-RcField $r 'Rollbackable' 0)
                $undo=if ($open -gt 0) { 'classic' } else { '' }
                $status=if ($undo) { 'open' } else { 'recorded' }
                New-RcEvent $r.CreatedAt classic ($r.Mode+' • '+(@($r.Modules) -join ', ')) $status $undo $r $r.SessionId
            }
        }
        game={
            foreach ($path in Get-Wtp20GameJournalPaths) {
                if (![IO.File]::Exists($path)) { continue }
                # One unreadable game journal is one damaged entry; other sessions and receipts stay listed.
                try {
                    $r=Get-Content -LiteralPath (Get-Wtp20LocalFile $path '.json' 2MB).FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                } catch {
                    New-RcEvent ([IO.File]::GetLastWriteTimeUtc($path)) game ([IO.Path]::GetFileName($path)) damaged '' $null $_.Exception.Message
                    continue
                }
                # Fields are read through Get-RcField: the engine runs under strict mode, where a journal
                # that parses but lacks a field would otherwise hide the whole game source.
                $id=Get-RcField $r 'SessionId'
                $state=[string](Get-RcField $r 'State')
                $action=if ($state -ne 'closed' -and $id) { 'game' } else { '' }
                New-RcEvent (Get-RcField $r 'StartedAt' $null) game ([string](Get-RcField $r 'ProcessName')) $state $action @{JournalPath=$path;SessionId=$id;OnProcessExit=$false}
            }
            foreach ($r in Get-Wtp20GameReceipts) {
                $action=if ($r.State -ne 'damaged') { 'preset' } else { '' }
                New-RcEvent $r.Timestamp game ($r.GameId+' • '+$r.Preset) $r.State $action $r
            }
        }
        extension={ foreach ($r in Get-WtpExtHistory) { New-RcEvent $r.Time extension ($r.Id+' '+$r.Detail) $r.Code } }
        # AUDIT: RC4-03 - each repair of the WinTunePro 19 autostart, with undo while an entry stays removed.
        autostart={ foreach ($r in Get-Wtp20LegacyAutostartHistory) { New-RcEvent $r.CreatedUtc autostart $r.Title $r.State $(if ($r.Open) { 'autostart' } else { '' }) $r $r.Folder } }
        tune={
            foreach ($r in Get-Wtp20TechnicalHistory) {
                if ($r.Kind -eq 'tune' -and @($r.ActionIds).Count) {
                    foreach ($id in $r.ActionIds) { New-RcEvent $r.Timestamp tune $id $r.State tune @{Id=$r.Id;ActionId=$id} }
                } else {
                    $action=if ($r.Kind -eq 'profiles' -and $r.State -in @('running','committed','recovery-required','undoing')) { 'profile' } else { '' }
                    New-RcEvent $r.Timestamp $r.Kind ($r.Action+' '+$r.Id) $r.State $action $r
                }
            }
        }
    }
    $events=foreach ($source in $sources.Keys) {
        try { & $sources[$source] }
        catch { New-RcEvent $null $source $source damaged '' $null $_.Exception.Message }
    }
    $events | Sort-Object Open,At -Descending
}
function Save-Wtp20RecoveryPlan {
    # AUDIT: RC4-04 (audit 9.4) - the emergency recovery plan as a text file (Desktop by default), for the
    # case when the window does not start: every open change, how to undo it without the window
    # (Recovery-WinTunePro.bat) and what to do by hand. The History page and Recovery.ps1 write it.
    param($Events,[ValidateSet('pl','en')][string]$Language='pl',[string]$Folder='')
    $i=if ($Language -eq 'en') { 1 } else { 0 }
    $say={ param($Pl,$En) @($Pl,$En)[$i] }
    $open=@($Events | Where-Object { $_ -and $_.Undo })
    $lines=New-Object Collections.Generic.List[string]
    $lines.Add((& $say 'WinTunePro 20 — awaryjny plan odzyskiwania' 'WinTunePro 20 — emergency recovery plan'))
    $lines.Add((& $say 'Utworzono: ' 'Created: ')+(Get-Date -Format 'dd.MM.yyyy HH:mm')+' • '+$env:COMPUTERNAME)
    $lines.Add('')
    $lines.Add((& $say 'Otwarte zmiany (można je cofnąć):' 'Open changes (can be undone):'))
    if (!$open.Count) { $lines.Add('  '+(& $say 'brak' 'none')) }
    $n=0
    foreach ($event in $open) {
        $n++
        $kind=try { Get-Wtp20Text -Key ('rcKind'+[string]$event.Kind) -Language $Language } catch { [string]$event.Kind }
        $when=try { if ($event.At -and [DateTimeOffset]$event.At -ne [DateTimeOffset]::MinValue) { ([DateTimeOffset]$event.At).ToLocalTime().ToString('dd.MM.yyyy HH:mm') } else { '—' } } catch { '—' }
        $lines.Add(('  {0}. {1} • {2} • {3} • {4}' -f $n,$when,$kind,[string]$event.Title,[string]$event.State))
    }
    $lines.Add('')
    $lines.Add((& $say 'Co zrobić:' 'What to do:'))
    $lines.Add((& $say '  1. Uruchom Recovery-WinTunePro.bat z folderu WinTunePro i wybierz numer zmiany (te same polecenia co Historia w oknie).' '  1. Run Recovery-WinTunePro.bat from the WinTunePro folder and pick the change number (the same commands as History in the window).'))
    $lines.Add((& $say '  2. Debloat: wpis Debloat albo w oknie Debloat → Przywróć Debloat. Aplikacje Appx wracają ze Sklepu (Historia → Usunięte aplikacje).' '  2. Debloat: the Debloat entry, or Debloat → Restore Debloat in the window. Appx apps come back from Microsoft Store (History → Removed apps).'))
    $lines.Add((& $say '  3. Gdy WinTunePro nie działa wcale: Przywracanie systemu (rstrui.exe), punkt „WinTunePro 20 before …” sprzed zmiany.' '  3. When WinTunePro does not run at all: System Restore (rstrui.exe), the point "WinTunePro 20 before …" made before the change.'))
    $lines.Add((& $say '  4. Gdy Windows nie startuje normalnie: Ustawienia → Odzyskiwanie → Uruchamianie zaawansowane → Rozwiązywanie problemów → Przywracanie systemu.' '  4. When Windows does not start normally: Settings → Recovery → Advanced startup → Troubleshoot → System Restore.'))
    $lines.Add((& $say '  Dzienniki zmian: %ProgramData%\WinTunePro\state oraz %LOCALAPPDATA%\WinTunePro\v20-preview.' '  Change journals: %ProgramData%\WinTunePro\state and %LOCALAPPDATA%\WinTunePro\v20-preview.'))
    if (!$Folder) { $Folder=[Environment]::GetFolderPath('Desktop') }
    if (!$Folder -or ![IO.Directory]::Exists($Folder)) { $Folder=[IO.Path]::GetTempPath() }
    $path=Join-Path $Folder ('WinTunePro-plan-odzyskiwania-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'.txt')
    [IO.File]::WriteAllText($path,(($lines -join [Environment]::NewLine)+[Environment]::NewLine),(New-Object Text.UTF8Encoding($true)))
    return $path
}
function Get-Wtp20AppxStoreUri([string]$Family,[string]$Name) {
    # Only package names (letters, digits, dot, dash, underscore) reach the Store link.
    if ($Family -match '^[A-Za-z0-9._-]{3,128}$') { return 'ms-windows-store://pdp/?PFN='+$Family }
    if ($Name -match '^[A-Za-z0-9._-]{3,128}$') { return 'ms-windows-store://search/?query='+$Name }
    return ''
}
function Get-Wtp20AppxRecovery {
    # AUDIT: RC4-02 (audit 9.1) - Appx recovery centre, read only: every app WinTunePro removed, when, how it
    # comes back (automatically with Restore Debloat while its journal entry is open, otherwise by hand from
    # Microsoft Store) and whether it is installed now. Sources: the open Debloat journal of this account,
    # its restored archives and the manual list (debloat-appx-manual.json); then one Get-AppxPackage read.
    param([string]$Folder=(Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'WinTunePro\state'),[string]$OwnerSid=(Get-Wtp20OwnerSid))
    $rows=@{}
    $add={
        param($Name,$Family,$Scope,$At,[string]$Status)
        if (!$Name) { return }
        $key=([string]$Name+'|'+[string]$Scope).ToLowerInvariant()
        $when=[DateTimeOffset]::MinValue
        try { if ($At) { $when=[DateTimeOffset]$At } } catch { $null=$_ }
        $old=$rows[$key]
        if ($old -and $old.RemovedAt -gt $when) { return }
        $rows[$key]=[pscustomobject]@{Name=[string]$Name;Family=[string]$Family;Scope=[string]$Scope;RemovedAt=$when;Status=$Status;Present=$false;StoreUri=(Get-Wtp20AppxStoreUri ([string]$Family) ([string]$Name))}
    }
    $journals=@()
    if ([IO.Directory]::Exists($Folder)) {
        $journals=@(Get-ChildItem -LiteralPath $Folder -File -Filter 'debloat-restore-restored-*.json' -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc | Select-Object -Last 20 | ForEach-Object FullName)
        $open=Join-Path $Folder 'debloat-restore.json'
        if ([IO.File]::Exists($open)) { $journals+=$open }
    }
    foreach ($path in $journals) {
        try { $state=Get-Content -LiteralPath (Get-Wtp20LocalFile $path '.json' 16MB).FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
        if ([string](Get-RcField $state 'UserSid' '') -ne $OwnerSid) { continue }
        foreach ($entry in @(Get-RcField $state 'RemovedAppx' @())) {
            if (!$entry) { continue }
            $status=switch ([string](Get-RcField $entry 'Status' '')) {
                { $_ -in @('Removed','BackedUp') } { 'auto' }
                'ManualRestoreRequired' { 'manual' }
                'RolledBack' { 'restored' }
                default { '' }
            }
            if (!$status) { continue }
            & $add (Get-RcField $entry 'Name' '') (Get-RcField $entry 'PackageFamilyName' '') (Get-RcField $entry 'Scope' 'CurrentUser') (Get-RcField $entry 'CompletedAt' (Get-RcField $entry 'StartedAt' $null)) $status
        }
    }
    $manualPath=Join-Path $Folder 'debloat-appx-manual.json'
    if ([IO.File]::Exists($manualPath)) {
        try {
            foreach ($entry in @(Get-Content -LiteralPath (Get-Wtp20LocalFile $manualPath '.json' 4MB).FullName -Raw -Encoding UTF8 | ConvertFrom-Json)) {
                $key=([string](Get-RcField $entry 'Name' '')+'|'+[string](Get-RcField $entry 'Scope' 'CurrentUser')).ToLowerInvariant()
                if ($rows[$key] -and $rows[$key].Status -eq 'restored') { continue }
                & $add (Get-RcField $entry 'Name' '') (Get-RcField $entry 'PackageFamilyName' '') (Get-RcField $entry 'Scope' 'CurrentUser') (Get-RcField $entry 'ListedAt' $null) 'manual'
            }
        } catch { $null=$_ }
    }
    if (!$rows.Count) { return }
    Set-Wtp20AppxPresence @($rows.Values)
    $rows.Values | Sort-Object RemovedAt -Descending
}

# AUDIT: A08
function Set-Wtp20AppxPresence($Rows) {
    $userOK=$false; $newOK=$false
    try { $installed=@(Get-AppxPackage -ErrorAction Stop); $userOK=$true } catch {}
    if (@($Rows | Where-Object Scope -eq 'Provisioned').Count) {
        try { $new=@(Get-AppxProvisionedPackage -Online -ErrorAction Stop); $newOK=$true } catch {}
    }
    foreach ($row in $Rows) {
        if ($row.Scope -eq 'Provisioned' -and $newOK) {
            $row.Present=[bool]@($new | Where-Object { $_.DisplayName -eq $row.Name }).Count
        } elseif ($row.Scope -eq 'CurrentUser' -and $userOK) {
            $row.Present=[bool]@($installed | Where-Object { $_.Name -eq $row.Name -or ($row.Family -and $_.PackageFamilyName -eq $row.Family) }).Count
        } else { $row.Present=$null; $row.Status='unchecked'; continue }
        if ($row.Present) { $row.Status='installed' }
        elseif ($row.Scope -eq 'Provisioned') { $row.Status='unprovisioned' }
    }
}
