# Loaded by Suite.ps1 in the Engine module (AUDIT: MIG-11): apps, automation, library, shell,
# shutdown, timed Debloat and the suite operation dispatcher.

function Get-Wtp20AppPack {
    param([string]$Path)
    if (!$Path) {
        return New-Wtp20Suite @('Wybierz plik JSON wyeksportowany z winget.','Przykładowy zestaw v19: 7-Zip, Notepad++, VLC.') @(
            'Choose a JSON file exported from winget.', 'The v19 example includes 7-Zip, Notepad++ and VLC.')
    }
    $file=Get-Wtp20LocalFile $Path '.json' 4MB
    $document=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    $packages=@(foreach ($source in @($document.Sources)) {
        if ($source.SourceDetails.Name -notin @('winget','msstore')) { throw 'unknown_package_source' }
        foreach ($item in @($source.Packages)) {
            if ([string]$item.PackageIdentifier -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$') { throw 'invalid_package_identifier' }
            [pscustomobject]@{Id=[string]$item.PackageIdentifier;Source=[string]$source.SourceDetails.Name}
        }
    })
    if (!$packages.Count) { throw 'empty_application_pack' }
    $ids=@($packages | ForEach-Object { $_.Id })
    $result=New-Wtp20Suite $ids $ids
    # AUDIT: D-15 - the install runs package by package, so the pack keeps each source.
    $result | Add-Member -NotePropertyName Packages -NotePropertyValue $packages
    $result | Add-Member -NotePropertyName Hash -NotePropertyValue (Get-Wtp20FileSha256 $file.FullName) -PassThru
}
function Get-Wtp20WingetTimeoutMs {
    # AUDIT: Z-13 - one limit for every winget call (beta 10 list: 10 minutes).
    600000
}
function Get-Wtp20WingetResult {
    # AUDIT: D-15 P1-11e - the result of one package from its exit code, without reading winget's text
    # (that text follows the Windows language).
    param([int]$Code)
    switch ('{0:X8}' -f $Code) {
        '00000000' { return [pscustomobject]@{Kind='installed';Pl='zainstalowano';En='installed'} }
        '00000BC2' { return [pscustomobject]@{Kind='installed';Pl='zainstalowano, potrzebny restart';En='installed, restart required'} }
        '8A150061' { return [pscustomobject]@{Kind='skipped';Pl='już zainstalowany, pominięto';En='already installed, skipped'} }
        '8A15002B' { return [pscustomobject]@{Kind='skipped';Pl='już w najnowszej wersji, pominięto';En='already up to date, skipped'} }
        '8A150014' { return [pscustomobject]@{Kind='failed';Pl='nie znaleziono pakietu';En='package not found'} }
    }
    $hex='{0:X8}' -f $Code
    [pscustomobject]@{Kind='failed';Pl=('błąd 0x'+$hex);En=('error 0x'+$hex)}
}
function Invoke-Wtp20AppExport {
    param([switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    if (!(Get-Command winget -ErrorAction SilentlyContinue)) { throw 'winget_missing' }
    $out=Get-Wtp20StatePath ('suite\winget-'+[guid]::NewGuid().ToString('N')+'.json')
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $out))
    # AUDIT: Z-13 - winget export with a 10-minute limit (a source update can hang); then it is ended by its PID.
    $tool=(Get-Command winget -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    try { $run=Invoke-Wtp20NativeTool -Path $tool -Arguments @('export','-o',$out,'--accept-source-agreements','--disable-interactivity') -TimeoutMs (Get-Wtp20WingetTimeoutMs) }
    catch { if ([string]$_.Exception.Message -like 'tool_timeout*') { throw 'winget_timeout' }; throw }
    if ($run.ExitCode -ne 0 -or ![IO.File]::Exists($out)) { throw 'winget_export_failed' }
    $pack=Get-Wtp20AppPack -Path $out
    New-Wtp20Suite (@("Eksport winget: $out")+$pack.LinesPl) (@("winget export: $out")+$pack.LinesEn)
}
function Invoke-Wtp20AppInstall {
    param($Selected,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -HostConsent:$HostConsent -Consent:$Consent
    $winget=Get-Command winget -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (!$winget) { throw 'winget_missing' }
    $review=Get-Wtp20AppPack -Path $Selected.Path
    if (!$review.Hash -or $review.Hash -cne $Selected.Hash) { throw 'application_pack_changed' }
    $inputFile=Get-Wtp20LocalFile $Selected.Path '.json' 4MB
    $snapshot=Get-Wtp20StatePath ('suite\winget-import-'+[guid]::NewGuid().ToString('N')+'.json')
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $snapshot))
    [IO.File]::Copy($inputFile.FullName,$snapshot)
    if ((Get-Wtp20FileSha256 $snapshot) -cne $Selected.Hash) { throw 'application_pack_changed' }
    # AUDIT: D-15 P1-11e Z-13 - one package at a time, in the user's process, each with its own exit code
    # and a 10-minute limit, instead of winget import and the last 30 lines of its text. The list is read
    # from the copy whose hash was checked.
    $packages=@((Get-Wtp20AppPack -Path $snapshot).Packages)
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    $count=@{installed=0;skipped=0;failed=0}
    $rows=New-Object System.Collections.Generic.List[object]
    $stopped=$false
    foreach ($package in $packages) {
        $start=New-Object Diagnostics.ProcessStartInfo
        $start.FileName=$winget.Source
        $start.Arguments=('install --id "{0}" --exact --source {1} --silent --disable-interactivity --accept-source-agreements --accept-package-agreements' -f $package.Id,$package.Source)
        $start.UseShellExecute=$false
        $start.CreateNoWindow=$true
        $result=$null
        try {
            $process=[Diagnostics.Process]::Start($start)
            try {
                if ($process.WaitForExit((Get-Wtp20WingetTimeoutMs))) { $result=Get-Wtp20WingetResult -Code $process.ExitCode }
                else {
                    # AUDIT: Z-13 - after 10 minutes winget is ended by its own PID. An installer that winget
                    # already started may still finish, so no next package starts next to it.
                    try { $process.Kill() } catch { $null=$_ }
                    $result=[pscustomobject]@{Kind='failed';Pl='ponad 10 minut, winget zatrzymany; instalator mógł jeszcze działać';En='over 10 minutes, winget was ended; its installer may still have been running'}
                    $stopped=$true
                }
            } finally { $process.Dispose() }
        } catch { $result=[pscustomobject]@{Kind='failed';Pl=('nie wystartowało: '+$_.Exception.Message);En=('did not start: '+$_.Exception.Message)} }
        $count[$result.Kind]++
        $rows.Add([pscustomobject]@{Id=$package.Id;Source=$package.Source;Kind=$result.Kind})
        [void]$pl.Add('• '+$package.Id+' — '+$result.Pl)
        [void]$en.Add('• '+$package.Id+' — '+$result.En)
        if ($stopped) { break }
    }
    $left=$packages.Count-$rows.Count
    $pl.Insert(0,('winget: zainstalowano {0}, pominięto {1}, błędy {2}{3}.' -f $count.installed,$count.skipped,$count.failed,$(if ($left) {", nie uruchomiono $left"} else {''})))
    $en.Insert(0,('winget: installed {0}, skipped {1}, errors {2}{3}.' -f $count.installed,$count.skipped,$count.failed,$(if ($left) {", not started $left"} else {''})))
    $view=New-Wtp20Suite $pl.ToArray() $en.ToArray()
    $view | Add-Member -NotePropertyName Packages -NotePropertyValue $rows.ToArray() -PassThru
}

function Get-Wtp20AutomationStatus {
    $name='UWO_AutomationDaemon'
    try { $task=Get-ScheduledTask -TaskName $name -ErrorAction Stop }
    catch {
        if ($_.FullyQualifiedErrorId -match 'CmdletizationQuery_NotFound') {
            return (New-Wtp20Suite @("Brak zadania $name.") @("The $name task is absent."))
        }
        return (New-Wtp20Suite @('Błąd odczytu Harmonogramu.', $_.Exception.Message) @('Task Scheduler read failed.', $_.Exception.Message))
    }
    # AUDIT: P1-11d - the state of the automation, not only where its files are: the task and its
    # runs, the rules from its configuration and the last lines of its log.
    $dir=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'WinTunePro-State-v18\Legacy\Library\Automation'
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    $states=@{Ready=@('gotowe','ready');Running=@('działa','running');Disabled=@('wyłączone','disabled');Queued=@('w kolejce','queued')}
    $stateName=[string]$task.State
    $stateText=if ($states.ContainsKey($stateName)) { $states[$stateName] } else { @($stateName,$stateName) }
    $triggers=@(foreach ($trigger in @($task.Triggers | Where-Object { $_ })) {
        $class=[string]$trigger.CimClass.CimClassName
        if ($class -like '*Logon*') { [pscustomobject]@{Pl='przy logowaniu';En='at sign-in'} }
        elseif ($class -like '*Boot*') { [pscustomobject]@{Pl='przy starcie Windows';En='at Windows start'} }
        else { [pscustomobject]@{Pl='według harmonogramu';En='on a schedule'} }
    })
    [void]$pl.Add("Zadanie $($name): $($stateText[0])"+$(if ($triggers.Count) { ', uruchamiane '+(($triggers | ForEach-Object { $_.Pl }) -join ', ') }))
    [void]$en.Add("Task $($name): $($stateText[1])"+$(if ($triggers.Count) { ', starts '+(($triggers | ForEach-Object { $_.En }) -join ', ') }))
    $info=try { Get-ScheduledTaskInfo -InputObject $task -ErrorAction Stop } catch { $null }
    if ($info) {
        $result=[uint32]$info.LastTaskResult
        $resultPl=switch ($result) { 0 {'bez błędu'} 267009 {'działa teraz'} 267011 {'jeszcze nie uruchomione'} default {'kod 0x{0:X8}' -f $result} }
        $resultEn=switch ($result) { 0 {'no error'} 267009 {'running now'} 267011 {'not run yet'} default {'code 0x{0:X8}' -f $result} }
        $last=if ($info.LastRunTime -and $info.LastRunTime.Year -gt 2000) { $info.LastRunTime.ToString('g') } else { '—' }
        [void]$pl.Add("Ostatnie uruchomienie: $last, wynik: $resultPl.")
        [void]$en.Add("Last run: $last, result: $resultEn.")
    }
    $configPath=Join-Path $dir 'automation_config.json'
    $config=try { if ([IO.File]::Exists($configPath)) { Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop } } catch { $null }
    if ($config) {
        $read={ param($Field,$Default) if ($config.PSObject.Properties[$Field]) { $config.$Field } else { $Default } }
        $yes={ param($Value,$Pl) if ([bool]$Value) { if ($Pl) {'włączona'} else {'on'} } else { if ($Pl) {'wyłączona'} else {'off'} } }
        [void]$pl.Add(('Reguła: gra uruchomiona → plan „{0}”: {1}.' -f (& $read 'GamingPlanName' '—'),(& $yes (& $read 'RuleGameToGaming' $false) $true)))
        [void]$en.Add(('Rule: game running → plan “{0}”: {1}.' -f (& $read 'GamingPlanName' '—'),(& $yes (& $read 'RuleGameToGaming' $false) $false)))
        [void]$pl.Add(('Reguła: praca na baterii → plan oszczędny: {0}.' -f (& $yes (& $read 'RuleBatteryToEco' $false) $true)))
        [void]$en.Add(('Rule: on battery → power saving plan: {0}.' -f (& $yes (& $read 'RuleBatteryToEco' $false) $false)))
        [void]$pl.Add(('Reguła: ostrzeżenie, gdy CPU przekroczy {0}%: {1}.' -f (& $read 'CpuAlertThreshold' '—'),(& $yes (& $read 'RuleCpuAlert' $false) $true)))
        [void]$en.Add(('Rule: warning when CPU goes over {0}%: {1}.' -f (& $read 'CpuAlertThreshold' '—'),(& $yes (& $read 'RuleCpuAlert' $false) $false)))
        [void]$pl.Add(('Sprawdzanie co {0} s; gier na liście: {1}.' -f (& $read 'PollSeconds' '—'),@(& $read 'GameProcesses' @()).Count))
        [void]$en.Add(('Checks every {0} s; games on the list: {1}.' -f (& $read 'PollSeconds' '—'),@(& $read 'GameProcesses' @()).Count))
    } else {
        [void]$pl.Add('Brak czytelnego pliku konfiguracji: '+$configPath)
        [void]$en.Add('No readable configuration file: '+$configPath)
    }
    $logPath=Join-Path $dir 'daemon.log'
    $tail=@(try { if ([IO.File]::Exists($logPath)) { Get-Content -LiteralPath $logPath -Tail 5 -Encoding UTF8 -ErrorAction Stop } } catch { })
    if ($tail.Count) {
        [void]$pl.Add('Ostatnie wpisy dziennika:')
        [void]$en.Add('Last log entries:')
        foreach ($line in $tail) { [void]$pl.Add('  '+$line); [void]$en.Add('  '+$line) }
    } else {
        [void]$pl.Add('Dziennik jest pusty albo go nie ma.')
        [void]$en.Add('The log is empty or missing.')
    }
    [void]$pl.Add('Pliki: '+$dir)
    [void]$en.Add('Files: '+$dir)
    New-Wtp20Suite $pl.ToArray() $en.ToArray()
}

function Get-Wtp20LibraryIndex {
    # AUDIT: P1-11a Z-12 - every folder, newest first, with their number; the folder comes from GetFolderPath.
    param([string]$Root,[int]$Limit=500)
    if (!$Root) { $Root=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'WinTunePro' }
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    [void]$pl.Add('Folder historii: '+$Root)
    [void]$en.Add('History folder: '+$Root)
    if (!(Test-Path -LiteralPath $Root)) {
        [void]$pl.Add('Folderu jeszcze nie ma. Sesje pojawią się po wykonaniu zmiany.')
        [void]$en.Add('The folder is not there yet. Sessions appear after a change is executed.')
        return (New-Wtp20Suite $pl.ToArray() $en.ToArray())
    }
    $dirs=@(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    if ($dirs.Count -eq 0) {
        [void]$pl.Add('Brak podfolderów.')
        [void]$en.Add('No subfolders.')
    } else {
        [void]$pl.Add('Folderów: '+$dirs.Count)
        [void]$en.Add('Folders: '+$dirs.Count)
    }
    foreach ($dir in @($dirs | Select-Object -First $Limit)) {
        $entries=try { @(Get-ChildItem -LiteralPath $dir.FullName -Force -ErrorAction Stop).Count } catch { '?' }
        [void]$pl.Add($dir.Name+' — '+$dir.LastWriteTime.ToString('g')+' — pozycji: '+$entries)
        [void]$en.Add($dir.Name+' — '+$dir.LastWriteTime.ToString('g')+' — entries: '+$entries)
    }
    if ($dirs.Count -gt $Limit) {
        [void]$pl.Add('…i jeszcze '+($dirs.Count-$Limit)+'. Otwórz folder, aby zobaczyć resztę.')
        [void]$en.Add('…and '+($dirs.Count-$Limit)+' more. Open the folder to see the rest.')
    }
    New-Wtp20Suite $pl.ToArray() $en.ToArray()
}

function Get-Wtp20VoiceCard {
    New-Wtp20Suite @(
        'Asystent głosowy konsoli 19 miał cztery polecenia. Rozpoznawanie mowy zostaje w pliku voice-host starej paczki.',
        'Tutaj te same polecenia są przyciskami: plan Wysoka wydajność, plan Oszczędzanie energii, wyłączenie za 10 minut, anulowanie wyłączenia.',
        'Plany używają tej samej zgody co strona planów. Wyłączenie komputera pyta osobno.'
    ) @(
        'The v19 voice assistant had four commands. Speech recognition stays in the voice-host file of the old package.',
        'Here the same commands are buttons: High performance plan, Power saver plan, shutdown in 10 minutes, cancel shutdown.',
        'Plans use the same consent as the power page. Shutting the PC down asks separately.'
    )
}

function Get-Wtp20GamePresetIndex {
    $path=Join-Path (Get-Wtp20ProjectRoot) 'data\v18\games\presets.json'
    $raw=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    [void]$pl.Add('Presety z katalogu v19: Jakość, Balans, FPS. Możesz wybrać obsługiwany plik konfiguracji lub plik EXE dla preferencji GPU.')
    [void]$en.Add('Presets from the v19 catalog: Quality, Balanced, FPS. Choose a supported configuration file or its EXE for GPU preferences.')
    foreach ($game in @($raw.games)) {
        [void]$pl.Add([string]$game.titles.pl+' — '+[string]$game.id)
        [void]$en.Add([string]$game.titles.en+' — '+[string]$game.id)
    }
    New-Wtp20Suite $pl.ToArray() $en.ToArray()
}

function Export-Wtp20PowerBackup {
    param([switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    $before=Get-Wtp20ActivePowerGuid
    $dir=Get-Wtp20StatePath ('power-backups\'+[DateTime]::Now.ToString('yyyyMMdd-HHmmss'))
    [void][IO.Directory]::CreateDirectory($dir)
    $count=0
    foreach ($plan in @(Get-Wtp20PowerPlans)) {
        $file=Join-Path $dir ($plan.Guid+'.pow')
        Invoke-Wtp20PowerCfg @('/export',$file,$plan.Guid) | Out-Null
        if (!(Test-Path -LiteralPath $file)) { throw 'power_export_failed' }
        $count++
    }
    $after=Get-Wtp20ActivePowerGuid
    if ($after -ne $before) { throw 'power_backup_changed_active' }
    New-Wtp20Suite @('Zapisane plany: '+$count+'. Folder: '+$dir+'. Aktywny plan nie został przełączony.') @('Saved plans: '+$count+'. Folder: '+$dir+'. The active plan was not switched.')
}

function Invoke-Wtp20ShellClear {
    param([switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -HostConsent:$HostConsent -Consent:$Consent
    $root=Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Microsoft\Windows\Recent'
    $rules=@(@{Path=$root;Mask='*.lnk'},@{Path=(Join-Path $root 'AutomaticDestinations');Mask='*.automaticDestinations-ms'},
        @{Path=(Join-Path $root 'CustomDestinations');Mask='*.customDestinations-ms'})
    $removed=0
    $failures=@()
    foreach ($rule in $rules) {
        if (![IO.Directory]::Exists($rule.Path)) { continue }
        $folder=Get-Item -LiteralPath $rule.Path -Force -ErrorAction Stop
        if ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'reparse_path' }
        foreach ($file in @(Get-ChildItem -LiteralPath $folder.FullName -File -Filter $rule.Mask -Force -ErrorAction Stop)) {
            try {
                if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'reparse_path' }
                Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
                if ([IO.File]::Exists($file.FullName)) { throw 'shell_clear_not_verified' }
                $removed++
            } catch { $failures+=($file.Name+' | '+$_.Exception.Message) }
        }
    }
    New-Wtp20Suite (@("Usunięte wpisy: $removed", 'Tego działania nie można cofnąć.')+$failures) (@("Removed entries: $removed",'This action cannot be undone.')+$failures)
}

function Get-Wtp20ShellLocation([string]$Kind) {
    if ($Kind -eq 'taskbar') { return 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband' }
    Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState\start2.bin'
}
function Invoke-Wtp20ShellTaskbar {
    param([switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -HostConsent:$HostConsent -Consent:$Consent
    $keyPath=Get-Wtp20ShellLocation 'taskbar'
    $key=Get-Item -LiteralPath $keyPath -ErrorAction Stop
    $values=@(foreach ($name in @('Favorites','FavoritesResolve','FavoritesVersion')) {
        if ($name -notin $key.GetValueNames()) { continue }
        $kind=[string]$key.GetValueKind($name)
        $data=$key.GetValue($name)
        if ($kind -eq 'Binary') { $data=[Convert]::ToBase64String($data) }
        elseif ($kind -ne 'DWord') { throw 'taskbar_backup_type_invalid' }
        [pscustomobject]@{Name=$name;Kind=$kind;Data=$data}
    })
    $id=[guid]::NewGuid().ToString('N')
    $path=Get-Wtp20StatePath "suite\shell\$id.json"
    $record=[ordered]@{Schema='wtp20.shell/2';Owner=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value;Id=$id;Kind='taskbar';Values=$values;Restored=$false}
    Write-Wtp20Json $path $record
    foreach ($value in $values) {
        Remove-ItemProperty -LiteralPath $keyPath -Name $value.Name -ErrorAction Stop
        if ($value.Name -in (Get-Item -LiteralPath $keyPath).GetValueNames()) { throw 'taskbar_reset_not_verified' }
    }
    New-Wtp20Suite @("Zapisano kopię paska: $id",'Zaloguj się ponownie, aby odświeżyć pasek.') @("Taskbar backup saved: $id",'Sign in again to refresh the taskbar.')
}
$script:startCacheRoot='Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\Cache\DefaultAccount'
function Get-Wtp20StartTileKeys {
    # AUDIT: P1-11f - Windows 10 keeps the Start tiles in the account's CloudStore cache. Only the
    # start.tilegrid entries are taken; the rest of the cache stays.
    param([string[]]$Names)
    @($Names | Where-Object { $_ -like '*start.tilegrid*' } | Sort-Object)
}
function Read-Wtp20RegistryTree {
    # AUDIT: P1-11f - a key with all its values and subkeys as JSON-safe rows, sorted by name.
    param([Microsoft.Win32.RegistryKey]$Key,[string]$Name)
    $values=@(foreach ($valueName in @($Key.GetValueNames() | Sort-Object)) {
        $kind=[string]$Key.GetValueKind($valueName)
        $raw=$Key.GetValue($valueName,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($kind -eq 'Binary') { $data=[Convert]::ToBase64String([byte[]]$raw) }
        elseif ($kind -eq 'DWord') { $data=[string][int]$raw }
        elseif ($kind -eq 'QWord') { $data=[string][long]$raw }
        elseif ($kind -in @('String','ExpandString')) { $data=[string]$raw }
        elseif ($kind -eq 'MultiString') { $data=@([string[]]$raw) }
        else { throw 'start_backup_type_invalid' }
        [pscustomobject]@{Name=[string]$valueName;Kind=$kind;Data=$data}
    })
    $keys=@(foreach ($childName in @($Key.GetSubKeyNames() | Sort-Object)) {
        $child=$Key.OpenSubKey($childName)
        try { Read-Wtp20RegistryTree -Key $child -Name $childName } finally { if ($child) { $child.Dispose() } }
    })
    [pscustomobject]@{Name=$Name;Values=$values;Keys=$keys}
}
function Write-Wtp20RegistryTree {
    # AUDIT: P1-11f - writes a tree saved by Read-Wtp20RegistryTree under the parent key.
    param([Microsoft.Win32.RegistryKey]$Parent,$Node)
    $key=$Parent.CreateSubKey([string]$Node.Name)
    try {
        foreach ($value in @($Node.Values)) {
            $kind=[Microsoft.Win32.RegistryValueKind]([string]$value.Kind)
            if ($kind -eq 'Binary') { $data=[Convert]::FromBase64String([string]$value.Data) }
            elseif ($kind -eq 'DWord') { $data=[int][string]$value.Data }
            elseif ($kind -eq 'QWord') { $data=[long][string]$value.Data }
            elseif ($kind -eq 'MultiString') { $data=[string[]]@($value.Data) }
            elseif ($kind -in @('String','ExpandString')) { $data=[string]$value.Data }
            else { throw 'shell_backup_invalid' }
            $key.SetValue([string]$value.Name,$data,$kind)
        }
        foreach ($child in @($Node.Keys)) { Write-Wtp20RegistryTree -Parent $key -Node $child }
    } finally { $key.Dispose() }
}
function Invoke-Wtp20ShellStart10 {
    # AUDIT: P1-11f - Start reset on Windows 10: the start.tilegrid keys are saved with every value,
    # the copy is read back, then the keys are removed. Restore writes them back and compares.
    param([string]$CacheRoot=$script:startCacheRoot)
    $cache=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($CacheRoot,$true)
    if (!$cache) { throw 'start_layout_missing' }
    try {
        $names=@(Get-Wtp20StartTileKeys -Names $cache.GetSubKeyNames())
        if (!$names.Count) { throw 'start_layout_missing' }
        $trees=@(foreach ($name in $names) {
            $child=$cache.OpenSubKey($name)
            try { Read-Wtp20RegistryTree -Key $child -Name $name } finally { $child.Dispose() }
        })
        $id=[guid]::NewGuid().ToString('N')
        $path=Get-Wtp20StatePath "suite\shell\$id.json"
        Write-Wtp20Json $path ([ordered]@{Schema='wtp20.shell/2';Owner=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            Id=$id;Kind='start10';Root=$CacheRoot;Trees=$trees;Restored=$false})
        $saved=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ((ConvertTo-Json @($saved.Trees) -Depth 30 -Compress) -cne (ConvertTo-Json $trees -Depth 30 -Compress)) { throw 'start_backup_failed' }
        foreach ($name in $names) {
            $cache.DeleteSubKeyTree($name)
            $left=$cache.OpenSubKey($name)
            if ($left) { $left.Dispose(); throw 'start_reset_not_verified' }
        }
    } finally { $cache.Dispose() }
    New-Wtp20Suite @("Zapisano kopię układu Start (Windows 10): $id",'Zaloguj się ponownie, aby odświeżyć menu.') @("Start layout backup saved (Windows 10): $id",'Sign in again to refresh the menu.')
}
function Invoke-Wtp20ShellStart {
    param([switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -HostConsent:$HostConsent -Consent:$Consent
    $build=[int](Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 5).BuildNumber
    # AUDIT: P1-11f Z-09 - Windows 10 (build below 22000) has its own path instead of a refusal.
    if ($build -lt 22000) { return (Invoke-Wtp20ShellStart10) }
    $bin=Get-Wtp20LocalFile (Get-Wtp20ShellLocation 'start') '.bin' 32MB
    $id=[guid]::NewGuid().ToString('N')
    $backup=Get-Wtp20StatePath "suite\shell\$id.bin"
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $backup))
    $hash=Get-Wtp20FileSha256 $bin.FullName
    [IO.File]::Copy($bin.FullName,$backup)
    if ((Get-Wtp20FileSha256 $backup) -cne $hash) { throw 'start_backup_failed' }
    $path=Get-Wtp20StatePath "suite\shell\$id.json"
    Write-Wtp20Json $path @{Schema='wtp20.shell/2';Owner=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        Id=$id;Kind='start';Hash=$hash;Restored=$false}
    if ((Get-Wtp20FileSha256 $bin.FullName) -cne $hash) { throw 'start_layout_changed' }
    Remove-Item -LiteralPath $bin.FullName -Force -ErrorAction Stop
    if ([IO.File]::Exists($bin.FullName)) { throw 'start_reset_not_verified' }
    New-Wtp20Suite @("Zapisano kopię układu Start: $id",'Zaloguj się ponownie, aby odświeżyć menu.') @("Start layout backup saved: $id",'Sign in again to refresh the menu.')
}
function Get-Wtp20ShellBackups {
    $dir=Get-Wtp20StatePath 'suite\shell'
    if (![IO.Directory]::Exists($dir)) { return }
    foreach ($file in @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File | Sort-Object LastWriteTime -Descending)) {
        if ($file.BaseName -notmatch '^[0-9a-f]{32}$' -or $file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        # AUDIT: P0-06 - each backup is read on its own; a damaged one is listed as damaged.
        try { $row=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop }
        catch {
            [pscustomobject]@{Id=$file.BaseName;Title=("$($file.LastWriteTime.ToString('g')) | damaged / uszkodzony | $($file.BaseName)");Selected=$false}
            continue
        }
        if ($row.PSObject.Properties['Schema'] -and $row.Schema -eq 'wtp20.shell/2' -and !$row.Restored) {
            [pscustomobject]@{Id=$file.BaseName;Title=("$($file.LastWriteTime.ToString('g')) | $($row.Kind) | $($file.BaseName)");Selected=$false}
        }
    }
}
function Save-Wtp20ShellBeforeRestore {
    # AUDIT: RC3-28 (section 6 item 12) - keeps the layout in use as its own backup before a restore; returns its id or ''.
    param([string]$Kind,$Row,[string]$CacheRoot=$script:startCacheRoot)
    $id=[guid]::NewGuid().ToString('N')
    $owner=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $json=Get-Wtp20StatePath "suite\shell\$id.json"
    switch ($Kind) {
        'taskbar' {
            $keyPath=Get-Wtp20ShellLocation 'taskbar'
            if (!(Test-Path -LiteralPath $keyPath)) { return '' }
            $key=Get-Item -LiteralPath $keyPath -ErrorAction Stop
            $values=@(foreach ($name in @('Favorites','FavoritesResolve','FavoritesVersion')) {
                if ($name -notin $key.GetValueNames()) { continue }
                $valueKind=[string]$key.GetValueKind($name)
                $data=$key.GetValue($name)
                if ($valueKind -eq 'Binary') { $data=[Convert]::ToBase64String($data) }
                elseif ($valueKind -ne 'DWord') { throw 'taskbar_backup_type_invalid' }
                [pscustomobject]@{Name=$name;Kind=$valueKind;Data=$data}
            })
            if (!$values.Count) { return '' }
            Write-Wtp20Json $json ([ordered]@{Schema='wtp20.shell/2';Owner=$owner;Id=$id;Kind='taskbar';Values=$values;Restored=$false;SavedBeforeRestoreOf=[string]$Row.Id})
        }
        'start' {
            $dest=Get-Wtp20ShellLocation 'start'
            if (![IO.File]::Exists($dest)) { return '' }
            $current=Get-Wtp20LocalFile $dest '.bin' 32MB
            $hash=Get-Wtp20FileSha256 $current.FullName
            if ($hash -ceq [string]$Row.Hash) { return '' }
            $backup=Get-Wtp20StatePath "suite\shell\$id.bin"
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $backup))
            [IO.File]::Copy($current.FullName,$backup)
            if ((Get-Wtp20FileSha256 $backup) -cne $hash) { throw 'start_backup_failed' }
            Write-Wtp20Json $json @{Schema='wtp20.shell/2';Owner=$owner;Id=$id;Kind='start';Hash=$hash;Restored=$false;SavedBeforeRestoreOf=[string]$Row.Id}
        }
        'start10' {
            $cache=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($CacheRoot)
            if (!$cache) { return '' }
            try {
                $trees=@(foreach ($name in @(Get-Wtp20StartTileKeys -Names $cache.GetSubKeyNames())) {
                    $child=$cache.OpenSubKey($name)
                    try { Read-Wtp20RegistryTree -Key $child -Name $name } finally { $child.Dispose() }
                })
            } finally { $cache.Dispose() }
            if (!$trees.Count) { return '' }
            Write-Wtp20Json $json ([ordered]@{Schema='wtp20.shell/2';Owner=$owner;Id=$id;Kind='start10';Root=$CacheRoot;Trees=$trees;Restored=$false;SavedBeforeRestoreOf=[string]$Row.Id})
        }
        default { return '' }
    }
    return $id
}
function Invoke-Wtp20ShellRestore {
    param([ValidatePattern('^[0-9a-f]{32}$')][string]$Id,[switch]$HostConsent,[switch]$Consent,[string]$CacheRoot=$script:startCacheRoot)
    Assert-Wtp20LabConsent -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    $file=Get-Wtp20LocalFile (Get-Wtp20StatePath "suite\shell\$Id.json") '.json' 2MB
    $row=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($row.Schema -ne 'wtp20.shell/2' -or $row.Id -cne $Id -or $row.Owner -cne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) { throw 'shell_backup_invalid' }
    $savedBefore=''
    switch ($row.Kind) {
        'taskbar' {
            $path=Get-Wtp20ShellLocation 'taskbar'
            $savedBefore=Save-Wtp20ShellBeforeRestore -Kind 'taskbar' -Row $row
            foreach ($value in @($row.Values)) {
                switch ($value.Kind) {
                    'Binary' {
                        if ($value.Name -notin @('Favorites','FavoritesResolve')) { throw 'shell_backup_invalid' }
                        $raw=[Convert]::FromBase64String($value.Data)
                    }
                    'DWord' {
                        if ($value.Name -ne 'FavoritesVersion') { throw 'shell_backup_invalid' }
                        $raw=[int]$value.Data
                    }
                    default { throw 'shell_backup_invalid' }
                }
                New-ItemProperty -LiteralPath $path -Name $value.Name -Value $raw -PropertyType $value.Kind -Force -ErrorAction Stop | Out-Null
                $after=(Get-Item -LiteralPath $path).GetValue($value.Name)
                if ($value.Kind -eq 'Binary') { $after=[Convert]::ToBase64String($after) }
                if ($after -cne $value.Data) { throw 'shell_restore_not_verified' }
            }
        }
        'start' {
            $source=Get-Wtp20LocalFile (Get-Wtp20StatePath "suite\shell\$Id.bin") '.bin' 32MB
            if ((Get-Wtp20FileSha256 $source.FullName) -cne $row.Hash) { throw 'shell_backup_invalid' }
            $dest=Get-Wtp20ShellLocation 'start'
            if ([IO.File]::Exists($dest)) { $null=Get-Wtp20LocalFile $dest '.bin' 32MB }
            $savedBefore=Save-Wtp20ShellBeforeRestore -Kind 'start' -Row $row
            [IO.File]::Copy($source.FullName,$dest,$true)
            if ((Get-Wtp20FileSha256 $dest) -cne $row.Hash) { throw 'shell_restore_not_verified' }
        }
        'start10' {
            # AUDIT: P1-11f - only start.tilegrid keys, only under the cache root they came from.
            if ([string]$row.Root -cne $CacheRoot) { throw 'shell_backup_invalid' }
            $savedBefore=Save-Wtp20ShellBeforeRestore -Kind 'start10' -Row $row -CacheRoot $CacheRoot
            $cache=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($CacheRoot)
            try {
                foreach ($tree in @($row.Trees)) {
                    $name=[string]$tree.Name
                    if (@(Get-Wtp20StartTileKeys -Names @($name)).Count -ne 1 -or $name.Contains('\')) { throw 'shell_backup_invalid' }
                    # Windows may have written fresh tiles meanwhile; the saved layout replaces them.
                    $existing=$cache.OpenSubKey($name)
                    if ($existing) { $existing.Dispose(); $cache.DeleteSubKeyTree($name) }
                    Write-Wtp20RegistryTree -Parent $cache -Node $tree
                    $check=$cache.OpenSubKey($name)
                    if (!$check) { throw 'shell_restore_not_verified' }
                    try { $after=Read-Wtp20RegistryTree -Key $check -Name $name } finally { $check.Dispose() }
                    if ((ConvertTo-Json $after -Depth 30 -Compress) -cne (ConvertTo-Json $tree -Depth 30 -Compress)) { throw 'shell_restore_not_verified' }
                }
            } finally { $cache.Dispose() }
        }
        default { throw 'shell_backup_invalid' }
    }
    $row.Restored=$true
    Write-Wtp20Json $file.FullName $row
    $pl=@("Przywrócono kopię $Id.",'Zaloguj się ponownie, aby odświeżyć układ.')
    $en=@("Restored backup $Id.",'Sign in again to refresh the layout.')
    if ($savedBefore) {
        $pl+="Poprzedni układ zapisano jako kopię $savedBefore; można go przywrócić tak samo."
        $en+="The layout in use before was saved as backup $savedBefore; it can be restored the same way."
    }
    New-Wtp20Suite $pl $en
}
function Invoke-Wtp20Shutdown {
    param([ValidateSet('schedule','cancel')][string]$Mode,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    if ($Mode -eq 'schedule') {
        & shutdown.exe /s /t 600 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'shutdown_failed' }
        return (New-Wtp20Suite @('Wyłączenie zaplanowane za 10 minut. Anulujesz je przyciskiem obok.') @('Shutdown is scheduled in 10 minutes. Cancel it with the button beside this one.'))
    }
    & shutdown.exe /a | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'shutdown_cancel_failed' }
    New-Wtp20Suite @('Zaplanowane wyłączenie anulowane.') @('The scheduled shutdown was cancelled.')
}

# AUDIT: A2-06 A2-07 - Get-Wtp20RemovalCandidates moved to RemovalSets.ps1 with the Appx sets and vendor groups.

function Format-Wtp20TimedDebloatResult($Record) {
    # AUDIT: D-16 - print the verified state and the exact recovery deadline.
    $when=[DateTimeOffset]::Parse($Record.DueUtc,[Globalization.CultureInfo]::InvariantCulture).ToLocalTime().ToString('g')
    $pl=switch ($Record.State) {
        'active' { 'Usługi wyłączone czasowo. Planowane przywrócenie: '+$when }
        'restored' { 'Przywrócono usługi i sprawdzono ich ustawienia.' }
        default { 'Przywracanie wymaga uwagi. Sprawdź listę usług.' }
    }
    $en=switch ($Record.State) {
        'active' { 'Services temporarily disabled. Scheduled restore: '+$when }
        'restored' { 'Services restored and their settings verified.' }
        default { 'Recovery requires attention. Check the service list.' }
    }
    $names=@($Record.Services | Where-Object Stage -ne 'planned' | ForEach-Object Name)
    New-Wtp20Suite (@($pl,$Record.Id)+$names+@($Record.Errors)) (@($en,$Record.Id)+$names+@($Record.Errors))
}

function Invoke-Wtp20SuiteOp {
    param(
        [Parameter(Mandatory=$true)][string]$Operation,
        $Argument,
        [switch]$HostConsent,
        [switch]$Consent,
        [ValidateSet('pl','en')][string]$Language='pl',
        [switch]$PowerLab
    )
    switch ($Operation) {
        'timed-debloat-review' {
            $plan=Get-Wtp20TimedDebloatPlan -Minutes ([int]$Argument)
            $view=New-Wtp20Suite @('Odczyt usług zakończony.') @('Service scan finished.')
            $view | Add-Member -NotePropertyName TimedPlan -NotePropertyValue $plan
            $view
        }
        'timed-debloat-history' {
            $rows=@(Get-Wtp20TimedDebloatHistory | Where-Object State -ne 'restored')
            $view=New-Wtp20Suite @('Sprawdzono dziennik Debloat czasowego.') @('Timed Debloat journal checked.')
            $view | Add-Member -NotePropertyName TimedHistory -NotePropertyValue $rows
            $view
        }
        { $_ -in @('timed-debloat-apply','timed-debloat-undo') } {
            Invoke-Wtp20GuardedOperation -Operation $Operation -Argument $Argument -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
        }
        'debloat-scan' {
            # AUDIT: P0-05 - the reading uses the tier and duration chosen in the window.
            if ($Argument -is [Collections.IDictionary]) { Get-Wtp20DebloatScan -Tier ([string]$Argument.Tier) -Persist ([bool]$Argument.Persist) -Language $Language }
            else { Get-Wtp20DebloatScan -Tier $(if ($Argument) { [string]$Argument } else { 'standard' }) -Language $Language }
        }
        'debloat-close' {
            # AUDIT: D-14 - the user's own programs close politely in the user's process, without UAC.
            Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
            Format-Wtp20DebloatCloseLines (Close-Wtp20DebloatApps -Names @($Argument))
        }
        'debloat-apply' {
            Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
            Invoke-Wtp20GuardedOperation -Operation 'debloat' -Argument $Argument -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent
        }
        'debloat-restore' {
            Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
            # AUDIT: W2 - the decision about a foreign or damaged journal travels with the request.
            Invoke-Wtp20GuardedOperation -Operation 'debloat-restore' -Argument @{Language=$Language;JournalDecision=[string](Get-Wtp20ArgumentValue $Argument 'JournalDecision')} -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent
        }
        'privacy-read' { Get-Wtp20PrivacyState }
        'appx-candidates' { Get-Wtp20RemovalCandidates -Kind appx -Language $Language }
        { $_ -in @('oem-candidates','legacy-autostart-candidates') } { if ($_ -eq 'oem-candidates') { Get-Wtp20RemovalCandidates -Kind oem -Language $Language } else { Get-Wtp20LegacyAutostartCandidates -Language $Language } } # AUDIT: RC4-03
        'fast-startup-read' { Get-Wtp20FastStartupState }
        # AUDIT: A2-13 A2-14 - v19 Library: recipes and two sessions side by side (LibraryTools.ps1).
        'recipes' { Get-Wtp20RecipeView -Language $Language }
        'recipe-save' { Save-Wtp20Recipe -Profile ([string]$Argument.Profile) -DnsMode ([string]$Argument.DnsMode) -SearchIndexingMode ([string]$Argument.SearchIndexingMode) }
        'session-measurements' { Get-Wtp20SessionMeasurements }
        'session-compare' { Compare-Wtp20SessionMeasurements -First ([string]$Argument.First) -Second ([string]$Argument.Second) }
        'renovation-diagnose' {
            # AUDIT: A2-03 - the Renovation diagnosis runs with administrator rights (one UAC prompt).
            ConvertTo-Wtp20RenovationView -Diagnosis (Invoke-Wtp20GuardedOperation -Operation 'renovation-diagnose' -Argument @{Language=$Language} -HostConsent:$HostConsent)
        }
        { $_ -in @('appx-remove','oem-apply','fast-startup','renovation','legacy-autostart') } {
            # AUDIT: D-09 - the request carries the chosen ids, their state at the preview and its hash.
            if ($Argument -isnot [Collections.IDictionary] -or !$Argument.Contains('PlanHash')) { throw 'selection_plan_required' }
            Invoke-Wtp20GuardedOperation -Operation $Operation -Argument @{Selection=@($Argument.Ids);Known=@($Argument.Known);PlanHash=[string]$Argument.PlanHash;Language=$Language;JournalDecision=[string](Get-Wtp20ArgumentValue $Argument 'JournalDecision')} -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
        }
        { $_ -in @('default-apply','default-restore','debloat-reapply') } {
            $selection=$Argument
            $decision=[string](Get-Wtp20ArgumentValue $Argument 'JournalDecision')
            if ($Argument -is [Collections.IDictionary] -and $Argument.Contains('JournalDecision')) {
                $selection=@{}
                foreach ($key in @($Argument.Keys | Where-Object { $_ -ne 'JournalDecision' })) { $selection[$key]=$Argument[$key] }
                if (!$selection.Count) { $selection=$null }
            }
            Invoke-Wtp20GuardedOperation -Operation $Operation -Argument @{Selection=$selection;Language=$Language;JournalDecision=$decision} -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
        }
        'privacy-apply' {
            if ($Argument -isnot [Collections.IDictionary] -or !$Argument.Contains('PlanHash')) { throw 'selection_plan_required' }
            $done=Invoke-Wtp20GuardedOperation -Operation 'privacy' -Argument @{Ids=@($Argument.Ids);Known=@($Argument.Known);PlanHash=[string]$Argument.PlanHash;Language=$Language} -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
            # AUDIT: NF-06 - read back in the user's own process: what Windows holds after the change.
            $after=Get-Wtp20PrivacyState
            $beforePl=if ($done -and $done.PSObject.Properties['LinesPl']) { @($done.LinesPl) } else { @() }
            $beforeEn=if ($done -and $done.PSObject.Properties['LinesEn']) { @($done.LinesEn) } else { @() }
            New-Wtp20Suite (@($beforePl)+@('','Odczyt po zmianie:')+@($after.LinesPl)) (@($beforeEn)+@('','Read back after the change:')+@($after.LinesEn))
        }
        'spec' { Get-Wtp20FullSpec }
        'spec-save' { Save-Wtp20FullSpec -Language $Language -OutputPath ([string]$Argument) }
        # AUDIT: F-04 - the review returns the scrubbed files; the save writes exactly those files.
        'health-report-review' { New-Wtp20HealthReportReview -Language $Language -IncludeErrors:([bool](Get-Wtp20ArgumentValue $Argument 'IncludeErrors')) }
        'health-report-save' { Save-Wtp20HealthReport -Review $Argument }
        # AUDIT: F-06 - read-only advice from the hardware facts and data\recommend-rules.json.
        'hardware-advice' { New-Wtp20HardwareAdvice }
        'boot' { Get-Wtp20BootReport }
        'boot-elevated' {
            # AUDIT: P1-11b D-08 - the elevated read is an explicit choice on the Boot page.
            Invoke-Wtp20GuardedOperation -Operation 'boot-read' -Argument @{}
        }
        'oem-scan' { Get-Wtp20OemScan }
        'hardening-read' { Get-Wtp20HardeningState -Tier Strict }
        'hardening-apply' {
            # AUDIT: P0-04 D-09 - the approved plan hash travels with the request.
            $tier=if ($Argument -is [Collections.IDictionary]) { [string]$Argument.Tier } else { [string]$Argument }
            $planHash=if ($Argument -is [Collections.IDictionary] -and $Argument.Contains('PlanHash')) { [string]$Argument.PlanHash } else { '' }
            Invoke-Wtp20GuardedOperation -Operation 'hardening' -Argument @{Tier=$tier;PlanHash=$planHash;Known=(Get-Wtp20ArgumentValue $Argument 'Known');Language=$Language} -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
        }
        { $_ -in @('automation-install','automation-remove') } {
            Invoke-Wtp20GuardedOperation -Operation $Operation -Argument @{Language=$Language} -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
        }
        'users' { Get-Wtp20SysprepReadiness }
        # AUDIT: MIG-10 - the self-test checks the WinTunePro 20 package (SelfTest.ps1).
        'selftest' { Invoke-Wtp20SelfTest -Mode $(if ([string]$Argument -in @('ParserOnly','Quick','Full')) { [string]$Argument } else { 'Quick' }) }
        { $_ -in @('sysprep-read','causes','debloat-state') } {
            $legacy=$script:classicEntry
            $log=@(& $legacy -Wtp20Operation $Operation -Wtp20Argument @{Selection=$Argument} -Language $Language -NonInteractive 6>&1 |
                ForEach-Object { $_.ToString() })
            if ($Operation -eq 'causes') {
                $keys=@(foreach ($line in $log) {
                    # AUDIT: RC3-31 (P2-01) - DEBLOAT, FOREIGN and BOOT replace the shared SVC key (kept for older output).
                    if ($line -match ' \| repair=(SVC|DEBLOAT|FOREIGN|BOOT|WU|WMI)$') { $Matches[1] }
                })
                $lines=@(ConvertTo-Wtp20CauseLines -Lines $log -Language $Language)
                $view=if ($lines.Count) { New-Wtp20Suite $lines $lines }
                    else { New-Wtp20Suite @('Brak przyczyn potwierdzonych przez dostępne źródła.') @('Available sources did not confirm a cause.') }
                $view | Add-Member -NotePropertyName RepairKeys -NotePropertyValue @($keys | Sort-Object -Unique)
                $view
            } else { New-Wtp20Suite $log $log }
        }
        'backup-read' { Get-Wtp20BackupPreview }
        'backup-run' { if (!$Consent) { throw 'consent_required' }; Invoke-Wtp20UserBackup -Destination ([string]$Argument) -Language $Language }
        'backup-restore-review' {
            # AUDIT: A2-08 - no copying during the preview. The reviewed mapping is sent back after consent.
            $plan=Get-WtpUserDataRestorePlan -Source ([string]$Argument)
            $map=@($plan.Items | ForEach-Object { '{0} → {1}' -f $_.Source,$_.Destination })
            $view=New-Wtp20Suite @($map+@(Get-Wtp20BackupReviewNote $plan 'pl')) @($map+@(Get-Wtp20BackupReviewNote $plan 'en'))
            $view | Add-Member -NotePropertyName UserRestore -NotePropertyValue $plan
            $view
        }
        'backup-restore' {
            if (!$Consent) { throw 'consent_required' }
            if ($Argument -is [string]) { Invoke-Wtp20UserBackup -Destination $Argument -Language $Language -Restore }
            else { Invoke-Wtp20UserBackup -Destination ([string]$Argument.Path) -ExpectedPlan @($Argument.Items) -Language $Language -Restore }
        }
        # AUDIT: RC2-07 - Minimum CPU: only reviewed, reversible items of the Debloat catalog, none preselected.
        'cpu-min' { Get-RcCpuPlan $Language }
        'debloat-status' { New-Wtp20Suite @('') @('') }
        # AUDIT: RC2-12 - local inventory never waits for a package source.
        'apps-local' {
            $paths=@('HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall',
                'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
                'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall')
            $items=@(foreach ($path in $paths) {
                foreach ($key in Get-ChildItem -LiteralPath $path -ErrorAction SilentlyContinue) {
                    try {
                        $name=$key.GetValue('DisplayName')
                        if ($name -and $key.GetValue('SystemComponent') -ne 1) { ("$name "+$key.GetValue('DisplayVersion')).Trim() }
                    } catch { continue } finally { $key.Close() }
                }
            })
            $names=@($items | Sort-Object -Unique)
            New-Wtp20Suite (@("Programy w rejestrze ($($names.Count))")+$names) (@("Programs in the registry ($($names.Count))")+$names)
        }
        'apps-read' { Get-Wtp20AppPack -Path ([string]$Argument) }
        'apps-export' { Invoke-Wtp20AppExport -HostConsent:$HostConsent -Consent:$Consent }
        'apps-install' { Invoke-Wtp20AppInstall -Selected $Argument -HostConsent:$HostConsent -Consent:$Consent }
        'automation' { Get-Wtp20AutomationStatus }
        'library' { Get-Wtp20LibraryIndex }
        'voice' { Get-Wtp20VoiceCard }
        'games' { Get-Wtp20GamePresetIndex }
        'power-backup' { Export-Wtp20PowerBackup -HostConsent:$HostConsent -Consent:$Consent }
        'shell-clear' { Invoke-Wtp20ShellClear -HostConsent:$HostConsent -Consent:$Consent }
        'shell-taskbar' { Invoke-Wtp20ShellTaskbar -HostConsent:$HostConsent -Consent:$Consent }
        'shell-start' { Invoke-Wtp20ShellStart -HostConsent:$HostConsent -Consent:$Consent }
        'shell-restore' { Invoke-Wtp20ShellRestore -Id (Resolve-Wtp20ShellRestoreId ([string]$Argument) -HostConsent:$HostConsent -Consent:$Consent) -HostConsent:$HostConsent -Consent:$Consent } # AUDIT: RC4-06
        'shutdown' { Invoke-Wtp20Shutdown -Mode ([string]$Argument) -HostConsent:$HostConsent -Consent:$Consent }
        default { throw 'unknown_suite_op' }
    }
}

function Get-Wtp20CauseRepairHint {
    # AUDIT: P1-07b - the classic engine marks causes it can repair (SVC, WU, WMI). The hint names the
    # page and button of this window; the names come from the window catalog, so they stay in step.
    param([string]$Key,[ValidateSet('pl','en')][string]$Language='pl')
    $catalog=Get-Wtp20TextCatalog -Language $Language
    switch ($Key) {
        'SVC' { return ($catalog.causeRepairSvc -f $catalog.suiteRestore,$catalog.suiteDebloat,$catalog.suiteBoot) }
        # AUDIT: RC3-31 (P2-01) - one hint per origin: own Debloat, marks of other tools, slow service start.
        'DEBLOAT' { return ($catalog.causeRepairDebloat -f $catalog.suiteRestore,$catalog.suiteDebloat) }
        'FOREIGN' { return ($catalog.causeRepairForeign -f $catalog.suiteRestore,$catalog.renovationTitle,$catalog.repairTitle) }
        'BOOT' { return ($catalog.causeRepairBoot -f $catalog.suiteBoot) }
        'WU' { return ($catalog.causeRepairWu -f $catalog.repairTitle,$catalog.flowRepairReview) }
        'WMI' { return ($catalog.causeRepairWmi -f $catalog.repairTitle) }
    }
    return ''
}

function ConvertTo-Wtp20CauseLines {
    # AUDIT: P1-07b - "text | hint | repair=KEY" from the v19 bridge becomes the cause line and, under it,
    # where to repair it in this window.
    param([string[]]$Lines,[ValidateSet('pl','en')][string]$Language='pl')
    $catalogUnavailable=$false
    foreach ($line in @($Lines)) {
        if ($line -match '^(?<body>.*) \| repair=(?<key>[A-Z]+)$') {
            $body=$Matches['body']
            $key=$Matches['key']
            $body
            if ($catalogUnavailable) { continue }
            try {
                $hint=Get-Wtp20CauseRepairHint -Key $key -Language $Language
                if ($hint) { '    → '+$hint }
            } catch {
                # AUDIT: RC3-06 - a failed hint must not discard the rest of the diagnosis.
                Write-Verbose $_.Exception.Message
                $catalogUnavailable=$true
                if ($Language -eq 'pl') { 'Nie można odczytać wskazówek z pliku pl-PL.json. Sprawdź plik językowy lub ponownie rozpakuj program.' }
                else { 'Cannot read repair hints from en-US.json. Check the language file or extract the program again.' }
            }
        } else { $line }
    }
}

function Get-Wtp20CauseReport {
    $analysis=Get-Wtp20Analysis
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    $score=$(if ($null -eq $analysis.Score) { 'bez liczby' } else { [string]$analysis.Score })
    $scoreEn=$(if ($null -eq $analysis.Score) { 'no number' } else { [string]$analysis.Score })
    [void]$pl.Add('Wynik: '+$score+'. To ten sam odczyt co Analiza, zebrane w jednym miejscu jak stara analiza przyczyn.')
    [void]$en.Add('Score: '+$scoreEn+'. This is the same reading as Analysis, gathered in one place like the old root-cause view.')
    if (@($analysis.Penalties).Count -eq 0) {
        [void]$pl.Add('Odczytane pozycje nie dały kary.')
        [void]$en.Add('The readings produced no penalty.')
    }
    foreach ($penalty in @($analysis.Penalties)) {
        [void]$pl.Add('-'+$penalty.Points+'  '+$penalty.Pl)
        [void]$en.Add('-'+$penalty.Points+'  '+$penalty.En)
    }
    New-Wtp20Suite $pl.ToArray() $en.ToArray()
}
