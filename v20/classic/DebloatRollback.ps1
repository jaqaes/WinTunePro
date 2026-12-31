# Part of v20\classic: undoing Debloat from its restore state.
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\debloat.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function Restore-DebloatRegistryEntry {
    param($Entry)
    $path = [string]$Entry.Path
    $name = [string]$Entry.Name
    if (-not $path -or -not $name) { throw 'Debloat registry restore entry has no Path or Name.' }

    $existed=[bool]$Entry.Exists
    Assert-WtpRegistryPostImage $entry $path $name $existed
    if (-not [bool]$Entry.Exists) {
        if (Test-Path -LiteralPath $path) {
            Remove-ItemProperty -LiteralPath $path -Name $name -ErrorAction SilentlyContinue
            $key = Get-Item -LiteralPath $path -ErrorAction Stop
            if ($null -ne $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)) {
                throw "Registry value still exists after removal: $path\$name"
            }
        }
        return $true
    }

    $oldType = [string]$Entry.OldType
    if ($oldType -notin @('DWord','QWord','String','ExpandString','Binary','MultiString')) {
        throw "Unsupported original registry type '$oldType' for $path\$name"
    }
    if (-not (Test-Path -LiteralPath $path)) { New-Item -Path $path -Force -ErrorAction Stop | Out-Null }
    $value = switch ($oldType) {
        'DWord'        { [uint32]$Entry.OldValue }
        'QWord'        { [uint64]$Entry.OldValue }
        'Binary'       { [byte[]]@($Entry.OldValue) }
        'MultiString'  { [string[]]@($Entry.OldValue) }
        default        { [string]$Entry.OldValue }
    }
    New-ItemProperty -LiteralPath $path -Name $name -PropertyType $oldType -Value $value -Force -ErrorAction Stop | Out-Null

    $key = Get-Item -LiteralPath $path -ErrorAction Stop
    $actualType = [string]$key.GetValueKind($name)
    $actual = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $same = if ($actual -is [System.Array] -or $value -is [System.Array]) {
        ((@($actual) | ForEach-Object { [string]$_ }) -join "`0") -ceq ((@($value) | ForEach-Object { [string]$_ }) -join "`0")
    } else { $actual -eq $value }
    if ($actualType -ne $oldType -or -not $same) {
        throw "Registry restore read-back mismatch for $path\$name"
    }
    return $true
}

function Get-WtpDebloatErrorInfo {
    # AUDIT: RC3-14 (P1-03, 2a) - the window shows a short code and a sentence in the chosen language;
    # the raw exception (often an English Windows text such as "Service '...' cannot be started due to
    # the following error") stays in the log and in LastError. RecoveryIndex.ps1 maps the same codes.
    param([string]$Message,[string]$Name)
    $code = switch -Regex ($Message) {
        '^rollback_conflict$' { 'conflict'; break }
        '^service_disabled$' { 'disabled'; break }
        '(?i)cannot (be )?start|nie mo.na uruchomi|cannot open .* service|could not start' { 'start_failed'; break }
        '(?i)Service-state read-back mismatch' { 'state_mismatch'; break }
        '(?i)Startup type read-back mismatch|Delayed start read-back mismatch|sc\.exe config failed' { 'startup_mismatch'; break }
        '(?i)access is denied|odmowa dost|unauthorized' { 'access'; break }
        '(?i)Backup file is missing' { 'backup_missing'; break }
        '(?i)Task is still disabled' { 'task_disabled'; break }
        '(?i)read-back mismatch|missing during read-back' { 'readback'; break }
        default { 'other' }
    }
    $text = switch ($code) {
        'conflict'         { UI "ustawienie zmieniono po Debloat; zostawiono obecne ustawienie (zmień je ręcznie, jeśli chcesz stan sprzed Debloat)" "the setting was changed after Debloat; the current setting was kept (change it by hand if you want the state before Debloat)" }
        'disabled'         { UI "usługa $Name nadal ma typ uruchomienia Wyłączony" "the service $Name still has the startup type Disabled" }
        'start_failed'     { UI "Windows nie uruchomił usługi $Name (dwie próby w odstępie kilku sekund)" "Windows did not start the service $Name (two attempts a few seconds apart)" }
        'state_mismatch'   { UI "usługa $Name nie wróciła do stanu sprzed Debloat" "the service $Name did not return to its state before Debloat" }
        'startup_mismatch' { UI "typ uruchomienia usługi $Name nie zgadza się po przywróceniu" "the startup type of $Name does not match after the restore" }
        'access'           { UI 'Windows odmówił dostępu' 'Windows denied access' }
        'backup_missing'   { UI 'brak kopii zapasowej pliku' 'the backup copy of the file is missing' }
        'task_disabled'    { UI 'zadanie nadal jest wyłączone' 'the task is still disabled' }
        'readback'         { UI 'odczyt po przywróceniu nie zgadza się z zapisanym stanem' 'the read-back after the restore does not match the saved state' }
        default            { UI 'nie udało się; szczegóły techniczne są w dzienniku' 'failed; the technical details are in the log' }
    }
    [pscustomobject]@{ Code = $code; Text = $text }
}

function Start-DebloatServiceWithRetry {
    # AUDIT: RC3-19 (P1-02, 2b) - a service that is still starting (StartPending) or fails once while
    # Windows brings up its dependencies (seen with WdiSystemHost: failed, Running a moment later)
    # gets a second try: wait up to 15 s, try again after 5 s, then read the state once more.
    param([Parameter(Mandatory)][string]$Name,[int]$Attempts = 2)
    $lastError = $null
    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        $controller = Get-Service -Name $Name -ErrorAction Stop
        if ([string]$controller.Status -eq 'Running') { return }
        try {
            if ([string]$controller.Status -notin @('StartPending','ContinuePending')) { Start-Service -Name $Name -ErrorAction Stop }
        } catch { $lastError = $_ }
        try { $controller.WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Running, [TimeSpan]::FromSeconds(15)) } catch { $null = $_ }
        $controller.Refresh()
        if ([string]$controller.Status -eq 'Running') {
            if ($attempt -gt 1) { Write-Log "Service $Name started on attempt $attempt." -Level 'INFO' }
            return
        }
        if ($attempt -lt $Attempts) { Start-Sleep -Seconds 5 }
    }
    if ($lastError) { throw $lastError }
    throw ("Service-state read-back mismatch: expected=Running actual={0}" -f [string](Get-Service -Name $Name -ErrorAction Stop).Status)
}

function Assert-DebloatRestoreProfile {
    # AUDIT: RC3-05 - inspect the actual journal, including one recovered from a backup.
    param($State)
    if ($env:WTP20_FOREIGN_ADMIN -ne '1') { return }
    foreach ($section in @('Registry','RunEntries','StartupFiles','RemovedAppx')) {
        foreach ($row in @(Get-PropSafe $State $section @())) {
            if (!$row -or (Test-DebloatEntryClosed $row)) { continue }
            if ($section -eq 'RemovedAppx') { throw 'foreign_admin_user_scope' }
            if ($section -eq 'StartupFiles') {
                $common = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonStartup)
                if (!$common -or [string](Get-PropSafe $row 'OriginalDirectory' '') -ne $common) { throw 'foreign_admin_user_scope' }
            } else {
                $target = [string](Get-PropSafe $row 'Path' (Get-PropSafe $row 'Key' ''))
                if ($target -notmatch '^(HKLM:|(?:Registry::)?HKEY_LOCAL_MACHINE)\\') { throw 'foreign_admin_user_scope' }
            }
        }
    }
}

function Invoke-DebloatRestore {

    $statePath = Get-DebloatRestorePath
    if (-not (Test-Path -LiteralPath $statePath) -and -not (Test-Path -LiteralPath ($statePath + '.bak'))) {
        Write-Host (UI 'Brak zmian Debloat do przywrócenia.' 'No Debloat changes are available to restore.') -ForegroundColor Yellow
        return
    }

    try {
        $state = Get-DebloatRestoreState
    } catch [System.OperationCanceledException] {
        Write-Log $_.Exception.Message -Level 'WARN'
        Write-Host (UI 'Anulowano odzyskiwanie dziennika Debloat. Nic nie zmieniono.' 'Debloat journal recovery cancelled. Nothing was changed.') -ForegroundColor Yellow
        return
    }
    Assert-DebloatRestoreProfile $state
    # AUDIT: MIG-13 - one set of counters for this rollback invocation.
    # AUDIT: RC3-18 (P1-01) - the counters are split: restored now, closed by an earlier run (restored,
    # refused by Windows or kept on purpose), skipped now, failed now. Each restore run has its own id
    # (RestoreRunId on the entries it closes, LastRestoreRunId on the journal) for the history.
    $progress = @{ Work=0; Failures=0; Restored=0; Earlier=0; Skipped=0 }
    $manualAppx = 0
    $restoreRunId = [guid]::NewGuid().ToString('N')
    foreach ($pair in @(@('LastRestoreRunId',$restoreRunId),@('LastRestoreAt',(Get-Date).ToString('o')))) {
        if ($state.PSObject.Properties[$pair[0]]) { $state.($pair[0]) = $pair[1] } else { $state | Add-Member -NotePropertyName $pair[0] -NotePropertyValue $pair[1] }
    }

    function Set-DebloatRestoreResult {
        param($Entry,[string]$Status,[string]$ErrorMessage='',[string]$Code='')
        foreach ($pair in @(@('Status',$Status),@('LastError',$ErrorMessage),@('LastErrorCode',$Code),
                @('RestoreCompletedAt',(Get-Date).ToString('o')),@('RestoreRunId',$restoreRunId))) {
            if (-not $Entry.PSObject.Properties[$pair[0]]) { $Entry | Add-Member -NotePropertyName $pair[0] -NotePropertyValue $pair[1] }
            else { $Entry.($pair[0]) = $pair[1] }
        }
        Save-DebloatRestoreState
    }

    function Invoke-DebloatRestoreEntry {
        param(
            [Parameter(Mandatory)]$Entry,
            [Parameter(Mandatory)][string]$Description,
            [Parameter(Mandatory)][scriptblock]$Action,
            [Parameter(Mandatory)][hashtable]$Progress,
            [string]$EntryName = ''
        )
        # AUDIT: RC3-18 (P1-01) - entries closed by an earlier run (RolledBack, Unchanged, Skipped) are
        # counted as earlier and never touched again.
        if (Test-DebloatEntryClosed $Entry) { $Progress.Earlier++; return }
        $Progress.Work++
        try {
            Set-DebloatRestoreResult -Entry $Entry -Status 'RollbackInProgress'
            # An action may return a Skip object: the entry is closed as Skipped (the current setting is
            # kept on purpose), which is reported apart from restored and failed entries.
            $outcome = @(& $Action) | Where-Object { $_ -is [pscustomobject] -and $_.PSObject.Properties['Skip'] } | Select-Object -First 1
            if ($outcome) {
                Set-DebloatRestoreResult -Entry $Entry -Status 'Skipped' -ErrorMessage ([string]$outcome.Reason) -Code ([string]$outcome.Code)
                $Progress.Skipped++
                Write-Host ((UI '  POMINIĘTO: {0} - {1}' '  SKIPPED: {0} - {1}') -f $Description, [string]$outcome.Text) -ForegroundColor Yellow
                return
            }
            Set-DebloatRestoreResult -Entry $Entry -Status 'RolledBack'
            $Progress.Restored++
            Write-Host ('  OK: ' + $Description) -ForegroundColor Green
        }
        catch {
            $Progress.Failures++
            $info = Get-WtpDebloatErrorInfo -Message $_.Exception.Message -Name $EntryName
            Set-DebloatRestoreResult -Entry $Entry -Status 'RollbackFailed' -ErrorMessage $_.Exception.Message -Code $info.Code
            Write-Log "Debloat rollback FAILED: $Description - $($_.Exception.Message)" -Level 'ERROR'
            # AUDIT: RC3-14 (P1-03) - was the raw exception text in the window.
            Write-Host ((UI '  BŁĄD: {0} - {1}' '  ERROR: {0} - {1}') -f $Description, $info.Text) -ForegroundColor Red
        }
    }

    # Migrate old string-only state entries before processing.
    $migratedStopped = @()
    foreach ($item in @($state.StoppedServices)) {
        if ($item -is [string]) {
            $migratedStopped += [pscustomobject][ordered]@{
                EntryId=[guid]::NewGuid().ToString('N'); Name=[string]$item; OldState='Running'
                Status='Pending'; LastError=$null
            }
        } else { $migratedStopped += $item }
    }
    $state.StoppedServices = $migratedStopped

    $migratedAppx = @()
    foreach ($item in @($state.RemovedAppx)) {
        if ($item -is [string]) {
            $migratedAppx += [pscustomobject][ordered]@{
                EntryId=[guid]::NewGuid().ToString('N'); Name=[string]$item
                PackageFullName=''; PackageFamilyName=''; InstallLocation=''
                ProvisionedPackageName=''; Scope='Unknown'; RollbackMode='ManualReinstall'
                Status='Removed'; LastError=$null
            }
        } else { $migratedAppx += $item }
    }
    $state.RemovedAppx = $migratedAppx
    Save-DebloatRestoreState

    # AUDIT: W4 - a per-user service instance (name_<hex>, the suffix is the logon session) is gone
    # after a restart or a new logon. Beta 13 Ultra journaled such instances; a missing instance whose
    # template is closed as Skipped, because Windows creates a new one from the template.
    $perUserGone = {
        param([string]$ServiceName)
        if ($ServiceName -notmatch '^(?<template>[A-Za-z0-9]+)_[0-9a-fA-F]{3,}$') { return $false }
        if (Get-Service -Name $ServiceName -ErrorAction SilentlyContinue) { return $false }
        return [bool](Test-Path -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\' + $Matches['template']))
    }
    # AUDIT: RC3-29 (section 6 item 13) - an instance that ended with its sign-in session was not put
    # back by this run, so it is no longer counted as restored: the entry is closed as Skipped with the
    # code instance_expired. The template keeps its own journal entries, if Debloat changed it.
    $perUserSkip = {
        param([string]$ServiceName)
        [pscustomobject]@{ Skip=$true; Code='instance_expired'; Reason='Per-user service instance ended with its sign-in session; Windows creates a new one from the template.'
            Text=(UI "kopia usługi użytkownika $ServiceName wygasła razem z poprzednią sesją logowania; Windows tworzy nową z szablonu, więc nie było czego przywracać" "the per-user service copy $ServiceName ended with the earlier sign-in session; Windows creates a new one from the template, so there was nothing to restore") }
    }

    # Startup type must be restored before attempting to start a service that is currently Disabled.
    # AUDIT: RC4-01 - each part of the Debloat undo is one step shown in the window; it never stops half-way.
    $undoStep = { param($Pl, $En) if (Get-Command Step-WtpProgress -ErrorAction SilentlyContinue) { Set-WtpProgressTotal 7; $null = Step-WtpProgress -Pl $Pl -En $En -NoStop } }
    & $undoStep 'Typ uruchomienia usług' 'Service startup types'
    $entries = @($state.ServiceStartup)
    [array]::Reverse($entries)
    foreach ($entry in $entries) {
        $name = [string]$entry.Name
        Invoke-DebloatRestoreEntry -Progress $progress -Entry $entry -EntryName $name -Description (UI "typ uruchomienia usługi $name" "service startup type $name") -Action {
            if (& $perUserGone $name) { return (& $perUserSkip $name) }
            $startup = [string]$entry.StartupType
            if ($entry.PSObject.Properties['Expected'] -and $entry.Expected) {
                $liveStart=[string](Get-Service -Name $name -ErrorAction Stop).StartType
                if ($liveStart -notin @($startup,$entry.Expected)) { throw 'rollback_conflict' }
            }
            if ($startup -eq 'Auto') { $startup = 'Automatic' }
            if ($startup -notin @('Automatic','Manual','Disabled')) { throw "Invalid saved startup type: $startup" }
            # AUDIT: B14-P3 - entries from beta 14 hold DelayedAutoStart; sc.exe sets both values at once,
            # so "Automatic (Delayed Start)" comes back as it was. Older entries keep Set-Service.
            $hasDelayed = [bool]$entry.PSObject.Properties['DelayedAutoStart']
            $delayed = $hasDelayed -and [bool]$entry.DelayedAutoStart
            if ($hasDelayed) {
                $scStart = switch ($startup) { 'Automatic' { if ($delayed) { 'delayed-auto' } else { 'auto' } } 'Manual' { 'demand' } 'Disabled' { 'disabled' } }
                $sc = Join-Path ([Environment]::SystemDirectory) 'sc.exe'
                $scOut = & $sc config $name 'start=' $scStart 2>&1
                if ($LASTEXITCODE -ne 0) { throw ("sc.exe config failed ({0}): {1}" -f $LASTEXITCODE, (($scOut | Out-String).Trim())) }
            } else {
                Set-Service -Name $name -StartupType $startup -ErrorAction Stop
            }
            $escaped = $name.Replace("'", "''")
            $actual = Get-CimInstance -OperationTimeoutSec 30 Win32_Service -Filter "Name='$escaped'" -ErrorAction Stop | Select-Object -First 1
            if (-not $actual) { throw 'Service missing during read-back.' }
            $actualMode = if ([string]$actual.StartMode -eq 'Auto') { 'Automatic' } else { [string]$actual.StartMode }
            if ($actualMode -ne $startup) { throw "Startup type read-back mismatch: expected=$startup actual=$actualMode" }
            if ($hasDelayed -and $startup -eq 'Automatic' -and (Get-DebloatServiceDelayedStart -Name $name) -ne $delayed) { throw 'Delayed start read-back mismatch.' }
        }
    }

    & $undoStep 'Zatrzymane usługi' 'Stopped services'
    $entries = @($state.StoppedServices)
    [array]::Reverse($entries)
    foreach ($entry in $entries) {
        $name = [string]$entry.Name
        Invoke-DebloatRestoreEntry -Progress $progress -Entry $entry -EntryName $name -Description (UI "stan usługi $name" "service state $name") -Action {
            if (& $perUserGone $name) { return (& $perUserSkip $name) }
            $oldState = [string](Get-PropSafe $entry 'OldState' 'Running')
            $service = Get-Service -Name $name -ErrorAction Stop
            if ($oldState -eq 'Running' -and $service.Status -ne 'Running') {
                # AUDIT: RC3-19 (P1-02, 2b) - the startup type is read before the start. Disabled with no
                # startup entry for this service in this journal: Debloat did not set it (lfsvc on the
                # user's PC), so the current setting is kept and the entry is Skipped, not an error.
                # Disabled although this journal holds its startup entry: that entry did not bring it
                # back, so it is an error with its own code.
                if ([string]$service.StartType -eq 'Disabled') {
                    $journaled = @(@($state.ServiceStartup) | Where-Object { $_ -and $_ -isnot [string] -and [string]$_.Name -eq $name -and (Test-DebloatEntryOpen $_) })
                    if (-not $journaled.Count) {
                        return [pscustomobject]@{ Skip=$true; Code='disabled_outside'; Reason='Startup type Disabled was not set by this Debloat journal; current setting kept.'
                            Text=(UI "usługa ma typ uruchomienia Wyłączony, a ten dziennik Debloat go nie zmieniał; zostawiono obecne ustawienie" "the service has the startup type Disabled, which this Debloat journal did not set; the current setting was kept") }
                    }
                    throw 'service_disabled'
                }
                Start-DebloatServiceWithRetry -Name $name
            }
            elseif ($oldState -eq 'Stopped' -and $service.Status -ne 'Stopped') { Stop-Service -Name $name -Force -ErrorAction Stop }
            $actual = Get-Service -Name $name -ErrorAction Stop
            if ($oldState -in @('Running','Stopped') -and [string]$actual.Status -ne $oldState) {
                throw "Service-state read-back mismatch: expected=$oldState actual=$($actual.Status)"
            }
        }
    }

    & $undoStep 'Zadania harmonogramu' 'Scheduled tasks'
    $entries = @($state.DisabledTasks)
    [array]::Reverse($entries)
    foreach ($entry in $entries) {
        $taskPath = [string]$entry.TaskPath
        $taskName = [string]$entry.TaskName
        Invoke-DebloatRestoreEntry -Progress $progress -Entry $entry -Description (UI "zadanie $taskPath$taskName" "scheduled task $taskPath$taskName") -Action {
            if ($entry.PSObject.Properties['WasEnabled'] -and !$entry.WasEnabled) { return }
            Enable-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction Stop | Out-Null
            $actual = Get-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction Stop
            if (Test-WtpTaskDisabled $actual) { throw 'Task is still disabled after restore.' }
        }
    }

    & $undoStep 'Rejestr' 'Registry'
    $entries = @($state.Registry)
    [array]::Reverse($entries)
    foreach ($entry in $entries) {
        $path = [string]$entry.Path
        $name = [string]$entry.Name
        Invoke-DebloatRestoreEntry -Progress $progress -Entry $entry -Description (UI "rejestr $path\$name" "registry $path\$name") -Action {
            $null = Restore-DebloatRegistryEntry -Entry $entry
        }
    }

    & $undoStep 'Wpisy autostartu' 'Startup entries'
    $entries = @($state.RunEntries)
    [array]::Reverse($entries)
    foreach ($entry in $entries) {
        $keyPath = [string]$entry.Key
        $name = [string]$entry.Name
        Invoke-DebloatRestoreEntry -Progress $progress -Entry $entry -Description (UI "autostart $name" "startup entry $name") -Action {
            if (-not (Test-Path -LiteralPath $keyPath)) { New-Item -Path $keyPath -Force -ErrorAction Stop | Out-Null }
            $existing=(Get-Item -LiteralPath $keyPath -ErrorAction Stop).GetValue($name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($null -ne $existing -and [string]$existing -cne [string]$entry.Value) { throw 'rollback_conflict' }
            $valueType = [string](Get-PropSafe $entry 'ValueType' 'String')
            if ($valueType -notin @('String','ExpandString')) { $valueType = 'String' }
            New-ItemProperty -LiteralPath $keyPath -Name $name -PropertyType $valueType -Value ([string]$entry.Value) -Force -ErrorAction Stop | Out-Null
            $key = Get-Item -LiteralPath $keyPath -ErrorAction Stop
            $actual = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ([string]$actual -cne [string]$entry.Value) { throw 'Run-entry read-back mismatch.' }
        }
    }

    & $undoStep 'Pliki autostartu' 'Startup files'
    $entries = @($state.StartupFiles)
    [array]::Reverse($entries)
    foreach ($entry in $entries) {
        $fileName = [string]$entry.FileName
        Invoke-DebloatRestoreEntry -Progress $progress -Entry $entry -Description (UI "plik autostartu $fileName" "startup file $fileName") -Action {
            $source = [string]$entry.BackupPath
            $directory = [string]$entry.OriginalDirectory
            $digest=Get-PropSafe $entry 'OriginalHash' ''
            $prior=Get-PropSafe $entry 'RestorePath' (Join-Path $directory $fileName)
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
                if ($digest -and (Test-Path -LiteralPath $prior -PathType Leaf) -and
                    (Get-FileHash -LiteralPath $prior -Algorithm SHA256 -ErrorAction Stop).Hash -eq $digest) { return }
                throw "Backup file is missing: $source"
            }
            if ($digest -and (Get-FileHash -LiteralPath $source -Algorithm SHA256 -ErrorAction Stop).Hash -ne $digest) { throw 'rollback_conflict' }
            if (-not (Test-Path -LiteralPath $directory)) { New-Item -Path $directory -ItemType Directory -Force -ErrorAction Stop | Out-Null }
            $destination = Join-Path $directory $fileName
            if (Test-Path -LiteralPath $destination) {
                # AUDIT: RC3-24 (section 6 item 03) - several copies of one file restored in the same second get distinct names.
                $destination = $destination + '.restored-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,6)
                Write-Log "Startup-file conflict preserved both files; restored copy: $destination" -Level 'WARN'
            }
            $entry | Add-Member -NotePropertyName RestorePath -NotePropertyValue $destination -Force
            Save-DebloatRestoreState
            Move-Item -LiteralPath $source -Destination $destination -ErrorAction Stop
            if ($digest -and (Get-FileHash -LiteralPath $destination -Algorithm SHA256 -ErrorAction Stop).Hash -ne $digest) { throw 'rollback_conflict' }
            if (-not (Test-Path -LiteralPath $destination -PathType Leaf)) { throw 'Restored startup file is missing during read-back.' }
        }
    }

    & $undoStep 'Pakiety Appx' 'Appx packages'
    foreach ($entry in @($state.RemovedAppx)) {
        if (Test-DebloatEntryClosed $entry) { $progress.Earlier++; continue }

        $scope = [string](Get-PropSafe $entry 'Scope' 'Unknown')
        $name = [string](Get-PropSafe $entry 'Name' '')
        $packageFullName = [string](Get-PropSafe $entry 'PackageFullName' '')
        $packageFamilyName = [string](Get-PropSafe $entry 'PackageFamilyName' '')
        $provisionedName = [string](Get-PropSafe $entry 'ProvisionedPackageName' '')
        $present = $false

        try {
            if ($scope -eq 'CurrentUser') {
                $present = @(Get-AppxPackage -Name $name -ErrorAction SilentlyContinue | Where-Object {
                    ($packageFullName -and [string]$_.PackageFullName -eq $packageFullName) -or
                    ($packageFamilyName -and [string]$_.PackageFamilyName -eq $packageFamilyName) -or
                    (-not $packageFullName -and -not $packageFamilyName)
                }).Count -gt 0

                if (-not $present) {
                    $installLocation = [string](Get-PropSafe $entry 'InstallLocation' '')
                    $manifestPath = if ($installLocation) { Join-Path $installLocation 'AppxManifest.xml' } else { '' }
                    if ($manifestPath -and (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
                        Add-AppxPackage -DisableDevelopmentMode -Register $manifestPath -ErrorAction Stop
                        $present = @(Get-AppxPackage -Name $name -ErrorAction SilentlyContinue | Where-Object {
                            ($packageFamilyName -and [string]$_.PackageFamilyName -eq $packageFamilyName) -or
                            (-not $packageFamilyName)
                        }).Count -gt 0
                        if (-not $present) { throw 'Appx registration completed without a matching read-back result.' }
                    }
                }
            }
            elseif ($scope -eq 'Provisioned') {
                $present = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object {
                    $provisionedName -and [string]$_.PackageName -eq $provisionedName
                }).Count -gt 0
            }

            if ($present) {
                Set-DebloatRestoreResult -Entry $entry -Status 'RolledBack'
                $progress.Restored++
                Write-Host ('  OK: Appx ' + $name) -ForegroundColor Green
                continue
            }
        }
        catch {
            $entry.LastError = $_.Exception.Message
        }

        $manualAppx++
        if (-not $entry.PSObject.Properties['Status']) { $entry | Add-Member -NotePropertyName Status -NotePropertyValue 'ManualRestoreRequired' }
        else { $entry.Status = 'ManualRestoreRequired' }
        $manualReason = if ($scope -eq 'Provisioned') {
            'Provisioned Appx recovery requires an original package source or Microsoft Store provisioning.'
        } elseif (-not [string](Get-PropSafe $entry 'InstallLocation' '')) {
            'The original Appx installation location was not recorded; reinstall from Microsoft Store or a trusted package source.'
        } elseif (-not $entry.LastError) {
            'The original Appx manifest is unavailable; reinstall from Microsoft Store or a trusted package source.'
        } else {
            'Automatic Appx registration failed: ' + [string]$entry.LastError
        }
        $entry.LastError = $manualReason
        $entry | Add-Member -NotePropertyName RestoreCompletedAt -NotePropertyValue ((Get-Date).ToString('o')) -Force
        Save-DebloatRestoreState
    }

    $automaticWork = $progress.Work
    $automaticFailures = $progress.Failures

    if ($manualAppx -gt 0) {
        Write-Host (UI 'Pakiety Appx do ręcznej instalacji:' 'Appx packages requiring manual reinstallation:') -ForegroundColor Yellow
        foreach ($entry in @($state.RemovedAppx | Where-Object { [string](Get-PropSafe $_ 'Status' '') -eq 'ManualRestoreRequired' })) {
            Write-Host ('  - ' + [string]$entry.Name) -ForegroundColor Gray
        }
    }

    $allAutomaticEntries = @(
        @($state.ServiceStartup) + @($state.StoppedServices) + @($state.DisabledTasks) +
        @($state.Registry) + @($state.RunEntries) + @($state.StartupFiles)
    )
    # AUDIT: RC3-18 (P1-01) - Unchanged (Windows refused the write) and Skipped (setting kept on purpose)
    # entries are closed too; they no longer hold the journal open.
    $automaticPending = @($allAutomaticEntries | Where-Object { $_ -and -not (Test-DebloatEntryClosed $_) })
    Write-Host ((UI 'Ten przebieg przywracania: przywrócono {0}, pominięto {1}, błędy {2}, do ręcznej instalacji Appx {3}; zamknięte wcześniej (przywrócone, odrzucone przez Windows lub pominięte): {4}.' 'This restore run: restored {0}, skipped {1}, errors {2}, Appx for manual reinstall {3}; closed earlier (restored, refused by Windows or skipped): {4}.') -f $progress.Restored, $progress.Skipped, $progress.Failures, $manualAppx, $progress.Earlier) -ForegroundColor Cyan

    # AUDIT: W6 - packages that only a reinstall brings back go to their own list
    # (debloat-appx-manual.json). They no longer keep the journal open, so the next Debloat starts a
    # clean journal and its undo takes back everything it changed.
    if ($automaticPending.Count -eq 0 -and $manualAppx -gt 0) {
        $manualPath = Join-Path (Split-Path -Parent $statePath) 'debloat-appx-manual.json'
        $manualRows = @()
        if (Test-Path -LiteralPath $manualPath) {
            try { $manualRows = @(Get-Content -LiteralPath $manualPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop) }
            catch {
                # AUDIT: RC3-20 (section 6 item 02) - an unreadable list is kept as a .corrupt copy before
                # a new list is written, so the earlier rows can still be recovered by hand.
                $corrupt = $manualPath + '.corrupt-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
                Copy-Item -LiteralPath $manualPath -Destination $corrupt -Force -ErrorAction Stop
                Write-Log "Manual Appx list was unreadable; kept as $corrupt" -Level 'WARN'
                Write-Host (UI "Poprzednia lista aplikacji do ręcznej instalacji była uszkodzona; zachowano ją jako $corrupt" "The previous list of apps to reinstall by hand was damaged; it was kept as $corrupt") -ForegroundColor Yellow
                $manualRows = @()
            }
        }
        foreach ($entry in @($state.RemovedAppx | Where-Object { [string](Get-PropSafe $_ 'Status' '') -eq 'ManualRestoreRequired' })) {
            $manualRows += [pscustomobject][ordered]@{ Name=[string]$entry.Name; PackageFamilyName=[string](Get-PropSafe $entry 'PackageFamilyName' ''); Scope=[string](Get-PropSafe $entry 'Scope' 'Unknown'); Reason=[string]$entry.LastError; ListedAt=(Get-Date).ToString('o') }
        }
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        [IO.File]::WriteAllText($manualPath, ((ConvertTo-Json -InputObject @($manualRows) -Depth 4) + [Environment]::NewLine), $utf8)
        Write-Host (UI "Lista pakietów do ręcznej instalacji: $manualPath" "Packages requiring manual installation are listed in: $manualPath") -ForegroundColor Yellow
    }

    if ($automaticPending.Count -eq 0) {
        $archive = Join-Path (Split-Path -Parent $statePath) ('debloat-restore-restored-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.json')
        Move-Item -LiteralPath $statePath -Destination $archive -ErrorAction Stop
        $stateBackup = $statePath + '.bak'
        if (Test-Path -LiteralPath $stateBackup) {
            Move-Item -LiteralPath $stateBackup -Destination ($archive + '.bak') -Force -ErrorAction Stop
        }
        $script:DebloatRestoreState = $null
        if ($manualAppx -gt 0) {
            Write-Host (UI "Automatyczne przywracanie Debloat zakończone. Liczba pakietów Appx do ręcznej instalacji: $manualAppx. Archiwum: $archive" "Automatic Debloat restore completed. Appx packages requiring manual installation: $manualAppx. Archive: $archive") -ForegroundColor Yellow
        } elseif (@($allAutomaticEntries | Where-Object { [string](Get-PropSafe $_ 'Status' '') -eq 'Skipped' }).Count) {
            Write-Host (UI "Przywracanie zakończone z pominięciami. Archiwum: $archive" "Restore completed with skipped items. Archive: $archive") -ForegroundColor Yellow
        } else {
            Write-Host (UI "Przywracanie Debloat zakończone i zweryfikowane. Archiwum: $archive" "Debloat rollback completed and verified. Archive: $archive") -ForegroundColor Green
        }
        return
    }

    if ($automaticFailures -gt 0 -or $automaticPending.Count -gt 0) {
        throw (UI "Nie udało się przywrócić wszystkich zmian Debloat. Liczba niezakończonych operacji automatycznych: $($automaticPending.Count). Zachowano dziennik: $statePath" "Debloat rollback is incomplete. Failed or pending automatic entries: $($automaticPending.Count). Restore state was retained at $statePath.")
    }
}
