# Loaded in the Engine module (Engine.psm1).
# AUDIT: RC4-03 (audit 9.3) - leftovers of WinTunePro 19 and older in autostart: scheduled tasks, Run values
# and Startup-folder files that start a WinTunePro script outside this package (moved or deleted copy).
# The list is read without changes and nothing is ticked in advance. The executor reads the chosen entries
# again (D-09 plan hash), keeps a copy in an Administrators-only folder first, then removes each entry and
# reads it back. History lists every repair; its undo puts the entries back from that copy.

$script:Wtp20LegacyPackageRoot = [IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))

function Get-Wtp20LegacyAutostartStore {
    Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'WinTunePro\legacy-autostart'
}

function Get-Wtp20LegacyReason {
    # '' = not a leftover: not WinTunePro, or it starts a file of this package or of Timed Debloat.
    param([string]$Command, [switch]$Named)
    if (!$Named -and $Command -notmatch '(?i)WinTunePro|\bUWO_') { return '' }
    $targets = @([regex]::Matches($Command, '(?i)[A-Z]:\\[^"<>|*?\r\n]+?\.(?:ps1|psm1|bat|cmd|exe|vbs|lnk)\b') | ForEach-Object { $_.Value })
    foreach ($target in $targets) {
        foreach ($root in @($script:Wtp20LegacyPackageRoot, (Get-Wtp20TimedRoot))) {
            if ($target.StartsWith($root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return '' }
        }
    }
    # The script that matters is the WinTunePro one, not powershell.exe or cmd.exe that starts it.
    $own = @($targets | Where-Object { $_ -match '(?i)WinTunePro|UWO' })
    if (!$own.Count) { $own = @($targets | Where-Object { !$_.StartsWith($env:windir + '\', [StringComparison]::OrdinalIgnoreCase) }) }
    if (!@($own | Where-Object { [IO.File]::Exists($_) }).Count) { return 'missing' }
    return 'other-copy'
}

function New-Wtp20LegacyItem {
    param([string]$Kind, [string]$Scope, [string]$Location, [string]$Name, [string]$Command, [string]$Reason)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $digest = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Command))).Replace('-', '').Substring(0, 16) }
    finally { $sha.Dispose() }
    [pscustomobject]@{Id = ($Kind + '|' + $Scope + '|' + $Location + '|' + $Name).ToLowerInvariant(); Kind = $Kind; Scope = $Scope
        Location = $Location; Name = $Name; Command = $Command; Reason = $Reason; State = ('cmd:' + $digest)}
}

function Test-Wtp20LegacyName([string]$Name) {
    return ($Name -match '^(?i)(UWO_|WinTunePro)' -and $Name -notmatch '^(?i)WinTunePro ?20')
}

function Get-Wtp20LegacyAutostartItems {
    $items = New-Object Collections.Generic.List[object]
    foreach ($task in @(try { Get-ScheduledTask -ErrorAction Stop } catch { @() })) {
        if ([string]$task.TaskPath -like '\Microsoft\*') { continue }
        $command = (@($task.Actions) | ForEach-Object { ([string](Get-Wtp20ArgumentValue $_ 'Execute')) + ' ' + ([string](Get-Wtp20ArgumentValue $_ 'Arguments')) }) -join ' ; '
        if ([string]$task.TaskName -match '^(?i)WinTunePro ?20') { continue }
        $reason = Get-Wtp20LegacyReason -Command $command -Named:(Test-Wtp20LegacyName ([string]$task.TaskName))
        if ($reason) { $items.Add((New-Wtp20LegacyItem 'task' 'machine' ([string]$task.TaskPath) ([string]$task.TaskName) $command $reason)) }
    }
    foreach ($run in @(@('user', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'), @('machine', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'), @('machine', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'))) {
        $key = Get-Item -LiteralPath $run[1] -ErrorAction SilentlyContinue
        if (!$key) { continue }
        foreach ($name in @($key.GetValueNames() | Where-Object { $_ })) {
            $command = [string]$key.GetValue($name, '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $reason = Get-Wtp20LegacyReason -Command ([Environment]::ExpandEnvironmentVariables($command)) -Named:(Test-Wtp20LegacyName $name)
            if ($reason) { $items.Add((New-Wtp20LegacyItem 'run' $run[0] $run[1] $name $command $reason)) }
        }
    }
    $shell = $null
    try { $shell = New-Object -ComObject WScript.Shell } catch { $shell = $null }
    foreach ($folder in @(@('user', [Environment]::GetFolderPath('Startup')), @('machine', [Environment]::GetFolderPath('CommonStartup')))) {
        if (!$folder[1] -or ![IO.Directory]::Exists($folder[1])) { continue }
        foreach ($file in @(Get-ChildItem -LiteralPath $folder[1] -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.lnk', '.bat', '.cmd', '.ps1', '.vbs') })) {
            $command = $file.FullName
            try {
                if ($file.Extension -ieq '.lnk' -and $shell) { $link = $shell.CreateShortcut($file.FullName); $command = [string]$link.TargetPath + ' ' + [string]$link.Arguments }
                elseif ($file.Length -lt 65536) { $command = [IO.File]::ReadAllText($file.FullName) }
            } catch { $command = $file.FullName }
            $reason = Get-Wtp20LegacyReason -Command $command -Named:(Test-Wtp20LegacyName $file.BaseName)
            if ($reason) { $items.Add((New-Wtp20LegacyItem 'startup' $folder[0] $folder[1] $file.Name $command $reason)) }
        }
    }
    @($items.ToArray())
}

function Get-Wtp20LegacyAutostartCandidates {
    param([ValidateSet('pl', 'en')][string]$Language = 'pl')
    $rows = @(Get-Wtp20LegacyAutostartItems)
    $kinds = @{task = @('zadanie harmonogramu', 'scheduled task'); run = @('wpis Run w rejestrze', 'registry Run value'); startup = @('plik w folderze Autostart', 'Startup folder file')}
    $why = @{missing = @('plik docelowy nie istnieje', 'the target file does not exist'); 'other-copy' = @('uruchamia inną kopię WinTunePro', 'starts another WinTunePro copy')}
    $i = if ($Language -eq 'en') { 1 } else { 0 }
    $candidates = @(foreach ($row in $rows) {
        [pscustomobject]@{Id = $row.Id; Selected = $false; State = $row.State
            Title = ($row.Name + ' — ' + $kinds[$row.Kind][$i] + ' • ' + $why[$row.Reason][$i] + ' • ' + $row.Command)}
    })
    $view = New-Wtp20Suite @(('Pozostałości autostartu WinTunePro 19: {0}.' -f $rows.Count)) @(('WinTunePro 19 autostart leftovers: {0}.' -f $rows.Count))
    $view | Add-Member -NotePropertyName Candidates -NotePropertyValue $candidates -PassThru
}

function Save-Wtp20LegacyRecord([string]$Folder, $Record) {
    Save-Wtp20TimedDebloat (Join-Path $Folder 'record.json') $Record
}

function Invoke-Wtp20LegacyAutostartRepair {
    # The executor: elevated, after Assert-Wtp20SelectionPlan. A copy of every entry first, then the change.
    param($Argument)
    $ids = @(Get-Wtp20ArgumentValue $Argument 'Selection' | Where-Object { $_ } | ForEach-Object { ([string]$_).ToLowerInvariant() })
    if (!$ids.Count) { throw 'selection_plan_required' }
    # AUDIT: P0-09 - HKCU and the user's Startup folder belong to the desk user, not to another administrator.
    if ((Test-Wtp20ForeignAdmin) -and @($ids | Where-Object { $_ -match '^[a-z]+\|user\|' }).Count) { throw 'foreign_admin_user_scope' }
    $now = @{}
    foreach ($item in @(Get-Wtp20LegacyAutostartItems)) { $now[$item.Id] = $item }
    $chosen = @(foreach ($id in $ids) { if (!$now.ContainsKey($id)) { throw 'selection_plan_changed' }; $now[$id] })
    $store = Get-Wtp20LegacyAutostartStore
    Initialize-Wtp20TimedDirectory $store
    $runId = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $folder = Join-Path $store $runId
    [void][IO.Directory]::CreateDirectory($folder)
    $entries = New-Object Collections.Generic.List[object]
    $n = 0
    foreach ($item in $chosen) {
        $n++
        # AUDIT: A04 - schema 2: 'pending' is a step that has not started (an older record wrote 'saved' for every entry).
        $entry = [ordered]@{Kind = $item.Kind; Scope = $item.Scope; Location = $item.Location; Name = $item.Name; Command = $item.Command; Backup = ''; Data = $null; ValueKind = ''; State = 'pending'; Error = ''}
        switch ($item.Kind) {
            'task' {
                $entry.Backup = "$n.xml"
                [IO.File]::WriteAllText((Join-Path $folder $entry.Backup), (Export-ScheduledTask -TaskName $item.Name -TaskPath $item.Location -ErrorAction Stop), (New-Object Text.UTF8Encoding($false)))
            }
            'run' {
                $key = Get-Item -LiteralPath $item.Location -ErrorAction Stop
                $entry.Data = [string]$key.GetValue($item.Name, '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                $entry.ValueKind = [string]$key.GetValueKind($item.Name)
            }
            'startup' {
                $entry.Backup = "$n" + [IO.Path]::GetExtension($item.Name)
                Copy-Item -LiteralPath (Join-Path $item.Location $item.Name) -Destination (Join-Path $folder $entry.Backup) -ErrorAction Stop
            }
        }
        $entries.Add([pscustomobject]$entry)
    }
    $record = [pscustomobject]@{Schema = 'wtp20.legacy-autostart/2'; Id = $runId; CreatedUtc = [DateTime]::UtcNow.ToString('o'); OwnerSid = (Get-Wtp20OwnerSid); Items = @($entries.ToArray())}
    Save-Wtp20LegacyRecord $folder $record
    $pl = @(); $en = @()
    foreach ($entry in $record.Items) {
        # AUDIT: A04 - 'removing' is on disk before the entry is touched, so a repair cut off from here on stays open in History.
        $entry.State = 'removing'
        Save-Wtp20LegacyRecord $folder $record
        try {
            switch ($entry.Kind) {
                'task' {
                    Unregister-ScheduledTask -TaskName $entry.Name -TaskPath $entry.Location -Confirm:$false -ErrorAction Stop
                    if (Get-ScheduledTask -TaskName $entry.Name -TaskPath $entry.Location -ErrorAction SilentlyContinue) { throw 'legacy_autostart_still_present' }
                }
                'run' {
                    Remove-ItemProperty -LiteralPath $entry.Location -Name $entry.Name -ErrorAction Stop
                    if ($null -ne (Get-ItemProperty -LiteralPath $entry.Location -Name $entry.Name -ErrorAction SilentlyContinue)) { throw 'legacy_autostart_still_present' }
                }
                'startup' {
                    Remove-Item -LiteralPath (Join-Path $entry.Location $entry.Name) -Force -ErrorAction Stop
                    if ([IO.File]::Exists((Join-Path $entry.Location $entry.Name))) { throw 'legacy_autostart_still_present' }
                }
            }
            $entry.State = 'removed'
            $pl += 'Usunięto: ' + $entry.Name; $en += 'Removed: ' + $entry.Name
        } catch {
            $entry.State = 'failed'; $entry.Error = $_.Exception.Message
            $pl += 'Nie usunięto: ' + $entry.Name + ' (szczegóły w kopii naprawy)'; $en += 'Not removed: ' + $entry.Name + ' (details in the repair copy)'
        }
        Save-Wtp20LegacyRecord $folder $record
    }
    $pl += ('Kopia przed zmianą: {0}. Cofniesz to w Historii.' -f $folder); $en += ('Copy before the change: {0}. Undo it in History.' -f $folder)
    New-Wtp20Suite $pl $en
}

function Get-Wtp20LegacyAutostartHistory {
    # Read only, also from a standard account (Users may read the store): one row per repair of this desk user.
    $store = Get-Wtp20LegacyAutostartStore
    if (![IO.Directory]::Exists($store)) { return }
    foreach ($dir in @(Get-ChildItem -LiteralPath $store -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d{8}-\d{6}-[0-9a-f]{8}$' })) {
        $path = Join-Path $dir.FullName 'record.json'
        if (![IO.File]::Exists($path)) { continue }
        try { $record = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
        if ([string]$record.OwnerSid -ne (Get-Wtp20OwnerSid)) { continue }
        # AUDIT: A04 - 'removing' or 'saved' is a repair that was cut off: it stays open and its undo checks each entry.
        # A 'pending' step (schema 2) never started, so it is nothing to undo.
        $removed = @($record.Items | Where-Object { [string]$_.State -in @('removed', 'removing', 'saved') })
        $state = if ($removed.Count) { 'open' } elseif (@($record.Items | Where-Object { [string]$_.State -eq 'failed' }).Count) { 'recovery-required' } else { 'restored' }
        # AUDIT: A04 - 'saved' comes from an older record: it cannot tell a step that never started from one cut off
        # during the removal. Such an entry that is missing now is restored only after the user says so (Uncertain).
        $uncertain = @($record.Items | Where-Object { [string]$_.State -eq 'saved' -and !(Test-Wtp20LegacyEntryPresent $_) } | ForEach-Object { [string]$_.Name })
        [pscustomobject]@{Id = [string]$record.Id; CreatedUtc = [string]$record.CreatedUtc; State = $state; Open = [bool]$removed.Count; Folder = $dir.FullName; Uncertain = $uncertain
            Title = ('WinTunePro 19 autostart • ' + (@($record.Items | ForEach-Object { [string]$_.Name }) -join ', '))}
    }
}

function Test-Wtp20LegacyEntryPresent($Entry) {
    # AUDIT: A04 - read only: is this entry of a repair record in Windows now.
    switch ([string]$Entry.Kind) {
        'task' { return [bool](Get-ScheduledTask -TaskName $Entry.Name -TaskPath $Entry.Location -ErrorAction SilentlyContinue) }
        'run' { return ($null -ne (Get-ItemProperty -LiteralPath $Entry.Location -Name $Entry.Name -ErrorAction SilentlyContinue)) }
        'startup' { return [IO.File]::Exists((Join-Path $Entry.Location ([IO.Path]::GetFileName([string]$Entry.Name)))) }
    }
    return $false
}

function Undo-Wtp20LegacyAutostart {
    # Puts back every removed entry from the protected copy; an entry that exists again is left as it is.
    param([string]$Id, [switch]$RestoreUncertain)
    if ($Id -notmatch '^\d{8}-\d{6}-[0-9a-f]{8}$') { throw 'invalid_request' }
    $store = Get-Wtp20LegacyAutostartStore
    Assert-Wtp20TimedDirectory $store
    $folder = Join-Path $store $Id
    $record = Get-Content -LiteralPath (Join-Path $folder 'record.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$record.OwnerSid -ne (Get-Wtp20OwnerSid)) { throw 'legacy_autostart_owner' }
    # AUDIT: A04 - entries of a repair that was cut off ('removing', 'saved') are uncertain: one that is still in
    # Windows is left as it is ('unchanged'), a missing one comes back from the copy like a removed one.
    $open = @('removed', 'removing', 'saved')
    if ((Test-Wtp20ForeignAdmin) -and @($record.Items | Where-Object { [string]$_.Scope -eq 'user' -and [string]$_.State -in $open }).Count) { throw 'foreign_admin_user_scope' }
    $pl = @(); $en = @()
    foreach ($entry in @($record.Items | Where-Object { [string]$_.State -in $open })) {
        try {
            if ([string]$entry.State -ne 'removed' -and (Test-Wtp20LegacyEntryPresent $entry)) {
                $entry.State = 'unchanged'
                $pl += 'Bez zmian: ' + $entry.Name + ' (wpis nadal jest w systemie)'; $en += 'Unchanged: ' + $entry.Name + ' (the entry is still in Windows)'
            } elseif ([string]$entry.State -eq 'saved' -and !$RestoreUncertain) {
                # AUDIT: A04 - an uncertain entry of an older record is left as it is unless the user chose to restore it.
                $entry.State = 'kept'
                $pl += 'Pozostawiono bez zmian: ' + $entry.Name + ' (nie wiadomo, czy usunął go WinTunePro; kopia jest w ' + $folder + ')'; $en += 'Left as it is: ' + $entry.Name + ' (unknown whether WinTunePro removed it; the copy is in ' + $folder + ')'
            } else {
                switch ([string]$entry.Kind) {
                    'task' {
                        if (Get-ScheduledTask -TaskName $entry.Name -TaskPath $entry.Location -ErrorAction SilentlyContinue) { throw 'rollback_conflict' }
                        $xml = [IO.File]::ReadAllText((Join-Path $folder ([IO.Path]::GetFileName([string]$entry.Backup))))
                        Register-ScheduledTask -Xml $xml -TaskName $entry.Name -TaskPath $entry.Location -ErrorAction Stop | Out-Null
                    }
                    'run' {
                        if ($null -ne (Get-ItemProperty -LiteralPath $entry.Location -Name $entry.Name -ErrorAction SilentlyContinue)) { throw 'rollback_conflict' }
                        if ([string]$entry.Location -notmatch '^HK(CU|LM):\\Software\\(WOW6432Node\\)?Microsoft\\Windows\\CurrentVersion\\Run$') { throw 'invalid_request' }
                        $kind = if ([string]$entry.ValueKind -eq 'ExpandString') { 'ExpandString' } else { 'String' }
                        New-ItemProperty -LiteralPath $entry.Location -Name $entry.Name -Value ([string]$entry.Data) -PropertyType $kind -ErrorAction Stop | Out-Null
                    }
                    'startup' {
                        $target = Join-Path $entry.Location ([IO.Path]::GetFileName([string]$entry.Name))
                        if ([IO.File]::Exists($target)) { throw 'rollback_conflict' }
                        Copy-Item -LiteralPath (Join-Path $folder ([IO.Path]::GetFileName([string]$entry.Backup))) -Destination $target -ErrorAction Stop
                    }
                }
                $entry.State = 'restored'
                $pl += 'Przywrócono: ' + $entry.Name; $en += 'Restored: ' + $entry.Name
            }
        } catch {
            $entry.Error = $_.Exception.Message
            $pl += 'Nie przywrócono: ' + $entry.Name; $en += 'Not restored: ' + $entry.Name
        }
        Save-Wtp20LegacyRecord $folder $record
    }
    if (!$pl.Count) { $pl = @('Nic do przywrócenia.'); $en = @('Nothing to restore.') }
    New-Wtp20Suite $pl $en
}
