# Part of v20\classic: services, tasks, Run entries and startup files (the Debloat run).
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\debloat.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function Get-DebloatTally {
    # AUDIT: S6 - one set of counters for the whole Debloat run (services, programs, tasks,
    # registry, autostart, per-user services); Write-DebloatSummary prints it once at the end.
    if (-not (Get-Variable -Name DebloatTally -Scope Script -ErrorAction SilentlyContinue) -or $null -eq $script:DebloatTally) {
        $script:DebloatTally = [ordered]@{
            ServicesChanged=0; ServicesCompliant=0; ServicesMissing=0; ServicesFailed=0; ServicesDependents=0; ServicesProtected=0
            ProcessesClosed=0; ProcessesMissing=0; ProcessesKept=0; ProcessesFailed=0
            TasksDisabled=0; TasksFailed=0; RegistrySet=0; RegistryFailed=0; RegistryProtected=0
            AutostartDisabled=0; AutostartFailed=0; UserServicesChanged=0; UserServicesFailed=0
            Planned=0; DependentNames=@(); ProtectedNames=@()
        }
    }
    return $script:DebloatTally
}

function Write-DebloatSummary {
    # AUDIT: S6 - printed once, after every category ran; the skip counters come from Classic.ps1.
    param([int]$HardwareSkipped = 0, [int]$NotApproved = 0,$Tally=(Get-DebloatTally))
    $t = $Tally
    Write-Host ''
    Write-Host (UI 'WYNIK DEBLOAT' 'DEBLOAT RESULT') -ForegroundColor Cyan
    if ($DryRun) {
        Write-Host (UI ("  [+] Planowane zmiany: {0}" -f $t.Planned) ("  [+] Planned changes: {0}" -f $t.Planned)) -ForegroundColor Cyan
    }
    Write-Host (UI ("  [+] Usługi zmienione: {0}; zamknięte programy: {1}; zadania wyłączone: {2}; rejestr: {3}; autostart: {4}; usługi użytkownika: {5}" -f $t.ServicesChanged,$t.ProcessesClosed,$t.TasksDisabled,$t.RegistrySet,$t.AutostartDisabled,$t.UserServicesChanged) ("  [+] Services changed: {0}; programs closed: {1}; tasks disabled: {2}; registry: {3}; startup: {4}; per-user services: {5}" -f $t.ServicesChanged,$t.ProcessesClosed,$t.TasksDisabled,$t.RegistrySet,$t.AutostartDisabled,$t.UserServicesChanged)) -ForegroundColor Green
    Write-Host (UI ("  [=] Usługi już zgodne: {0}; brak na tym urządzeniu: usługi {1}, programy {2}" -f $t.ServicesCompliant,$t.ServicesMissing,$t.ProcessesMissing) ("  [=] Services already compliant: {0}; not on this device: services {1}, programs {2}" -f $t.ServicesCompliant,$t.ServicesMissing,$t.ProcessesMissing)) -ForegroundColor Cyan
    if ($t.ServicesDependents -gt 0) {
        Write-Host (UI ("  [~] Usługi pominięte, bo działają od nich zależne: {0} ({1})" -f $t.ServicesDependents, (@($t.DependentNames) -join '; ')) ("  [~] Services skipped because services that depend on them are running: {0} ({1})" -f $t.ServicesDependents, (@($t.DependentNames) -join '; '))) -ForegroundColor DarkGray
    }
    if ($t.ServicesProtected -gt 0) {
        Write-Host (UI ("  [~] Usługi, których typu startu Windows nie pozwolił zmienić: {0} ({1})" -f $t.ServicesProtected, (@($t.ProtectedNames) -join '; ')) ("  [~] Services whose startup type Windows did not allow to change: {0} ({1})" -f $t.ServicesProtected, (@($t.ProtectedNames) -join '; '))) -ForegroundColor DarkGray
    }
    if ($HardwareSkipped -gt 0) {
        Write-Host (UI ("  [~] Pominięte z powodu sprzętu lub funkcji tego komputera (drukarka, Xbox, czytnik, Hyper-V): {0}" -f $HardwareSkipped) ("  [~] Skipped because of this computer's hardware or features (printer, Xbox, reader, Hyper-V): {0}" -f $HardwareSkipped)) -ForegroundColor DarkGray
    }
    if ($NotApproved -gt 0) {
        Write-Host (UI ("  [~] Niezaznaczone w oknie zgody (opcje): {0}" -f $NotApproved) ("  [~] Not ticked in the consent window (options): {0}" -f $NotApproved)) -ForegroundColor DarkGray
    }
    if ($t.ProcessesKept -gt 0) {
        Write-Host (UI ("  [~] Programy zostawione otwarte: {0}" -f $t.ProcessesKept) ("  [~] Programs left open: {0}" -f $t.ProcessesKept)) -ForegroundColor DarkGray
    }
    if ($t.RegistryProtected -gt 0) {
        Write-Host (UI ("  [~] Wartości chronione przez Windows (bez zmiany): {0}" -f $t.RegistryProtected) ("  [~] Values protected by Windows (not changed): {0}" -f $t.RegistryProtected)) -ForegroundColor DarkGray
    }
    $failures = $t.ServicesFailed + $t.ProcessesFailed + $t.TasksFailed + $t.RegistryFailed + $t.AutostartFailed + $t.UserServicesFailed
    Write-Host (UI ("  [!] Błędy: usługi {0}, programy {1}, zadania {2}, rejestr {3}, autostart {4}, usługi użytkownika {5}" -f $t.ServicesFailed,$t.ProcessesFailed,$t.TasksFailed,$t.RegistryFailed,$t.AutostartFailed,$t.UserServicesFailed) ("  [!] Failures: services {0}, programs {1}, tasks {2}, registry {3}, startup {4}, per-user services {5}" -f $t.ServicesFailed,$t.ProcessesFailed,$t.TasksFailed,$t.RegistryFailed,$t.AutostartFailed,$t.UserServicesFailed)) -ForegroundColor $(if ($failures -gt 0) { 'Red' } else { 'Green' })
    $changes = $t.ServicesChanged + $t.ProcessesClosed + $t.TasksDisabled + $t.RegistrySet + $t.AutostartDisabled + $t.UserServicesChanged
    if (-not $DryRun -and $changes -eq 0 -and $failures -eq 0) {
        Write-Host (UI '  [=] Brak nowych zmian: pasujące składniki były już zmienione albo nie występują na tym urządzeniu.' '  [=] No new changes: matching components were already changed or are not present on this device.') -ForegroundColor Cyan
    }
    # AUDIT: S5 - Manual and Disabled behave differently; the user reads it in the result too.
    Write-Host (UI '  Usługi z typem „ręczny” Windows może sam uruchomić, gdy są potrzebne; usługi z typem „wyłączony” zostają wyłączone do cofnięcia przez Przywróć Debloat.' '  Windows may start services set to Manual by itself when they are needed; services set to Disabled stay off until Restore Debloat.') -ForegroundColor Gray
    $script:LastDebloatSummary = [pscustomobject]$t
}

function Invoke-DebloatServiceChange {
    # AUDIT: S1 B14-P3 - one service: Stop first, then the startup type (Manual, or Disabled for the
    # Disabled list). A running service with running dependents stays as it is ('dependents'),
    # so a failed Stop never leaves it half changed. Returns the outcome for the counters.
    param([string]$Name, [bool]$Persist, [string]$Target = 'Manual')
    $service = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if (-not $service) { return 'missing' }
    $escaped = $Name.Replace("'", "''")
    $cim = Get-CimInstance -OperationTimeoutSec 30 Win32_Service -Filter "Name='$escaped'" -ErrorAction Stop | Select-Object -First 1
    if (-not $cim) { throw 'Service CIM state is unavailable.' }
    $originalStartup = if ([string]$cim.StartMode -eq 'Auto') { 'Automatic' } else { [string]$cim.StartMode }
    $originalState = [string]$cim.State
    # AUDIT: P0-05 - a service the user disabled stays Disabled; Manual would turn it back on.
    $needsStartupChange = ($Persist -and $originalStartup -ne $Target -and $originalStartup -ne 'Disabled')
    $needsStateChange = ($originalState -eq 'Running')
    if (-not ($needsStartupChange -or $needsStateChange)) { return 'compliant' }
    # AUDIT: P0-05 D-09 - with a v20 plan only the approved services change.
    if (-not (Test-DebloatPlanned -Kind 'service' -Name $Name)) { return 'unplanned' }
    if ($DryRun) {
        $description = if ($Persist) { "$Target / Stopped" } else { 'Stopped for this boot' }
        Write-Host (Get-DebloatUi "[DRYRUN] usluga $Name -> $description" "[DRYRUN] service $Name -> $description") -ForegroundColor DarkGray
        return 'dryrun'
    }
    if ($needsStateChange) {
        $dependents = @($service.DependentServices | Where-Object { [string]$_.Status -ne 'Stopped' } | ForEach-Object { [string]$_.Name })
        if ($dependents.Count) { return ('dependents:' + ($dependents -join ',')) }
    }
    if ($needsStateChange) { Add-DebloatStoppedServiceRestore -Name $Name; Stop-Service -Name $Name -ErrorAction Stop }
    $previousIntent=@()
    if ($needsStartupChange) {
        $previousIntent=@((Get-DebloatRestoreState).ServiceStartup | Where-Object { $_.Name -eq $Name -and (Test-DebloatEntryOpen $_) } | ForEach-Object { [pscustomobject]@{Row=$_; Value=(Get-PropSafe $_ 'Expected' '')} })
        Add-DebloatServiceStartupRestore -Name $Name -StartupType $originalStartup -Expected $Target -Delayed (Get-DebloatServiceDelayedStart -Name $Name) }

    if ($needsStartupChange) {
        try { Set-Service -Name $Name -StartupType $Target -ErrorAction Stop }
        catch {
            # Windows refuses this change for some services (DoSvc: access denied, also for an
            # administrator). Nothing changed when the startup type is still the original one: the
            # journal entry is closed and the rest of the plan runs. Any other error stops the run.
            $denied = $false
            for ($reason = $_.Exception; $reason; $reason = $reason.InnerException) {
                if ($reason -is [System.UnauthorizedAccessException] -or ($reason -is [System.ComponentModel.Win32Exception] -and $reason.NativeErrorCode -eq 5)) { $denied = $true; break }
            }
            if (-not $denied) { throw }
            $live = Get-CimInstance -OperationTimeoutSec 30 Win32_Service -Filter "Name='$escaped'" -ErrorAction Stop | Select-Object -First 1
            $liveStartup = if (-not $live) { '' } elseif ([string]$live.StartMode -eq 'Auto') { 'Automatic' } else { [string]$live.StartMode }
            if ($liveStartup -ne $originalStartup) { throw }
            if ($previousIntent.Count) {
                foreach ($old in $previousIntent) { $old.Row.Expected=$old.Value }
                Save-DebloatRestoreState
            } else {
                Set-DebloatServiceEntryUnchanged -Name $Name -StartupType $originalStartup -Reason 'not changed: access denied by Windows'
            }
            if ($needsStateChange) {
                # Windows can start such a service again at once (DoSvc); that is not a reason to stop the run.
                if ([string]$live.State -eq 'Stopped') {
                    $counts=Get-DebloatTally
                    $counts.ServicesChanged++
                    Write-Host (UI "Zatrzymano usługę $Name. Typ startu pozostał bez zmian." "Stopped $Name. Startup type unchanged.")
                } else { Write-Log "Debloat service runs again after the stop: $Name" -Level 'WARN' }
            }
            Write-Log "Debloat service startup type protected by Windows, left unchanged: $Name" -Level 'WARN'
            Write-Host ("  ~ " + $Name + (UI ' - Windows nie pozwolił zmienić typu startu' ' - Windows did not allow the startup type change')) -ForegroundColor DarkGray
            return 'protected'
        }
    }
    $after = Get-CimInstance -OperationTimeoutSec 30 Win32_Service -Filter "Name='$escaped'" -ErrorAction Stop | Select-Object -First 1
    if (-not $after) { throw 'Service disappeared during read-back.' }
    $afterStartup = if ([string]$after.StartMode -eq 'Auto') { 'Automatic' } else { [string]$after.StartMode }
    $expected = if ($originalStartup -eq 'Disabled') { 'Disabled' } else { $Target }
    if ($Persist -and $afterStartup -ne $expected) { throw "Startup-type read-back mismatch: expected=$expected actual=$afterStartup" }
    if ($needsStateChange -and [string]$after.State -ne 'Stopped') { throw "Service-state read-back mismatch: expected=Stopped actual=$($after.State)" }
    if ($Persist) { Write-Host (Get-DebloatUi "Usluga -> $expected/Stopped: $Name" "Service -> $expected/Stopped: $Name") -ForegroundColor Green }
    else { Write-Host (Get-DebloatUi "Zatrzymano usluge: $Name" "Stopped service: $Name") -ForegroundColor Green }
    return 'changed'
}

function Invoke-DebloatRun {
    param([string[]]$Services, [string[]]$Apps, [switch]$Persist, [string]$Label)

    Write-Host ''
    Write-Host (UI "Uruchamiam: $Label" "Running: $Label") -ForegroundColor Yellow
    $sessionOk = Start-DebloatRestoreSession -Label $Label
    if ($sessionOk -eq $false) { return }
    # AUDIT: P0-05 - both lookups come first. Beta 7 read $desktopSession in the service loop
    # before it was set, and StrictMode turned every running service into a failure.
    $desktopSession=Get-Variable -Name Wtp20DebloatProcessSession -Scope Script -ErrorAction SilentlyContinue
    $approvedApps=Get-Variable -Name Wtp20DebloatApps -Scope Script -ErrorAction SilentlyContinue
    $disable = Get-Variable -Name Wtp20DebloatDisable -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    $tally = Get-DebloatTally

    # AUDIT: S1 - a service whose dependents still run is tried once more after the others, because
    # one of those dependents may be in the same plan and stop meanwhile.
    $deferred = New-Object System.Collections.Generic.List[string]
    # AUDIT: RC4-01 - each stage is one step of the window's progress; a stop request is read before it.
    if (-not (Step-WtpProgress 'Usługi' 'Services')) { throw 'operation_cancelled' }
    foreach ($pass in @(1,2)) {
        $names = if ($pass -eq 1) { @($Services) } else { @($deferred) }
        foreach ($name in $names) {
            $target = if ($null -ne $disable -and $disable.Contains($name)) { 'Disabled' } else { 'Manual' }
            try {
                $outcome = Invoke-DebloatServiceChange -Name $name -Persist ([bool]$Persist) -Target $target
                if ($outcome -like 'dependents:*') {
                    if ($pass -eq 1) { [void]$deferred.Add($name); continue }
                    $tally.ServicesDependents++
                    $tally.DependentNames = @($tally.DependentNames) + @($name + ' <- ' + $outcome.Substring(11))
                    Write-Host (UI ("Pominieto usluge {0}: dzialaja zalezne od niej uslugi ({1})" -f $name, $outcome.Substring(11)) ("Skipped service {0}: services that depend on it are running ({1})" -f $name, $outcome.Substring(11))) -ForegroundColor DarkGray
                    continue
                }
                switch ($outcome) {
                    'missing' { $tally.ServicesMissing++ }
                    'compliant' { $tally.ServicesCompliant++ }
                    'changed' { $tally.ServicesChanged++ }
                    'dryrun' { $tally.Planned++ }
                    'protected' { $tally.ServicesProtected++; $tally.ProtectedNames = @($tally.ProtectedNames) + @($name) }
                }
            }
            catch {
                $script:ErrorsCount++
                $tally.ServicesFailed++
                Write-Log "Debloat service FAILED: $name - $($_.Exception.Message)" -Level 'ERROR'
                # AUDIT: RC3-14 - exception details stay in the log.
                Write-Host ((UI 'Błąd usługi „{0}”. Szczegóły w dzienniku.' 'Failed to update service "{0}". See the log for details.') -f $name) -ForegroundColor Red
                # AUDIT: RC3-30 (section 6 item 15) - the run stops only after the failed item and its error are logged.
                if ($NonInteractive -and !$DryRun) { throw 'debloat_interrupted' }
            }
        }
    }
    $closedProcesses = 0
    $missingProcesses = 0
    $failedProcesses = 0
    $plannedChanges = 0
    $keptProcesses = 0

    # AUDIT: D-14 DB-12 P0-05 - closing programs.
    # The window only requests a polite close in this guarded step.
    # Console menu: a polite close first, 10 s of waiting, then a question before a forced close.
    $forceApproved = [bool](Get-Variable -Name Wtp20DebloatForceApps -Scope Script -ValueOnly -ErrorAction SilentlyContinue)
    $sessionFilter = if ($desktopSession) { [int]$desktopSession.Value } else { [Diagnostics.Process]::GetCurrentProcess().SessionId }
    $runningGames = @(if (Get-Command Get-Wtp20RunningGames -ErrorAction SilentlyContinue) { Get-Wtp20RunningGames -SessionId $sessionFilter })
    $launcherNames = @(if (Get-Command Get-Wtp20DebloatLaunchers -ErrorAction SilentlyContinue) { Get-Wtp20DebloatLaunchers })
    if (-not (Step-WtpProgress 'Zamykanie programów' 'Closing programs')) { throw 'operation_cancelled' }
    foreach ($app in $Apps) {
        if ($approvedApps -and $app -notin @($approvedApps.Value)) { continue }
        if ($runningGames.Count -and $launcherNames -contains $app) {
            $keptProcesses++
            Write-Host (UI ("Zostawiono otwarty: {0} (dziala gra: {1})" -f $app, ($runningGames -join ', ')) ("Kept open: {0} (a game is running: {1})" -f $app, ($runningGames -join ', '))) -ForegroundColor DarkGray
            continue
        }
        $processes = @(Get-Process -Name $app -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $sessionFilter })
        if (-not $processes) { $missingProcesses++; continue }
        if ($DryRun) {
            Write-Host (UI "[DRYRUN] zamknalbym: $app" "[DRYRUN] would close: $app") -ForegroundColor DarkGray
            $plannedChanges += $processes.Count
            continue
        }
        try {
            if ($forceApproved) {
                $processes | Stop-Process -Force -ErrorAction Stop
            } else {
                foreach ($process in $processes) { try { [void]$process.CloseMainWindow() } catch { $null = $_ } }
                $deadline = [DateTime]::UtcNow.AddSeconds(10)
                foreach ($process in $processes) {
                    $left = [int][Math]::Max(0, ($deadline - [DateTime]::UtcNow).TotalMilliseconds)
                    try { [void]$process.WaitForExit($left) } catch { $null = $_ }
                }
                $open = @($processes | Where-Object { try { -not $_.HasExited } catch { $false } })
                if ($open.Count) {
                    $force = $false
                    if (-not (Test-DebloatSilentMode) -and -not [bool](Get-Variable -Name WtpNonInteractive -Scope Script -ValueOnly -ErrorAction SilentlyContinue)) {
                        $answer = ([string](Read-WtpInput (UI "$app nie zamknal sie w 10 s. Zamknac sila? Niezapisana praca w nim przepadnie [T/N]" "$app did not close in 10 s. Force close? Unsaved work in it is lost [Y/N]"))).Trim().ToUpperInvariant()
                        $force = $answer -in @('T','TAK','Y','YES')
                    }
                    if (-not $force) {
                        $keptProcesses++
                        Write-Host (UI "Zostawiono otwarty: $app" "Left open: $app") -ForegroundColor Yellow
                        continue
                    }
                    $open | Stop-Process -Force -ErrorAction Stop
                }
            }
            foreach ($process in $processes) { try { [void]$process.WaitForExit(5000) } catch { $null = $_ } }
            # AUDIT: P0-05 - the read-back uses the same session filter, so another signed-in
            # person's copy of the program no longer reports a false failure.
            $remaining = @(Get-Process -Name $app -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $sessionFilter })
            if ($remaining.Count -gt 0) { throw "$($remaining.Count) process instances are still running." }
            $closedProcesses += $processes.Count
            Write-Host (UI "Zamknieto: $app" "Closed: $app") -ForegroundColor Green
        }
        catch {
            $script:WarningsCount++
            $failedProcesses++
            Write-Log "Debloat process close failed: $app - $($_.Exception.Message)" -Level 'WARN'
            Write-Host (UI "Nie udalo sie zamknac: $app" "Could not close: $app") -ForegroundColor Yellow
        }
    }

    # AUDIT: S6 - the counters go to the shared tally; Classic.ps1 prints one summary at the end.
    $tally.ProcessesClosed += $closedProcesses
    $tally.ProcessesMissing += $missingProcesses
    $tally.ProcessesFailed += $failedProcesses
    $tally.ProcessesKept += $keptProcesses
    $tally.Planned += $plannedChanges
    Write-Host (UI 'Zakonczono ten etap. Zmiany systemowe cofniesz przyciskiem Przywróć Debloat; zamkniete aplikacje uruchom recznie.' 'This stage is done. Undo system changes with Restore Debloat; reopen closed apps manually.') -ForegroundColor Gray
}

function Get-DebloatStatePath {
    $restorePath = Get-DebloatRestorePath
    return (Join-Path (Split-Path -Parent $restorePath) 'maximum-state.json')
}

function Save-DebloatMaxState {
    $path = Get-DebloatStatePath
    $directory = Split-Path -Parent $path
    Protect-DebloatStateDirectory -Path $directory
    $state = [ordered]@{
        tool          = 'WinTunePro'
        schemaVersion = '1.0'
        schema        = 2
        build   = $script:BuildId
        version = $script:Version
        saved   = (Get-Date).ToString('o')
        tasks   = @($script:DebloatMaxTasks | ForEach-Object { ,@($_[0], $_[1]) })
        regs    = @($script:DebloatMaxRegs  | ForEach-Object { ,@($_[0], $_[1], $_[2]) })
        appx    = @($script:DebloatMaxAppx)
    }
    $json = $state | ConvertTo-Json -Depth 20 -WarningAction Stop
    $tmp = Join-Path $directory ('.maximum-state.' + [guid]::NewGuid().ToString('N') + '.tmp')
    $backup = $path + '.bak'
    $replaceBackup = Join-Path $directory ('.maximum-state.' + [guid]::NewGuid().ToString('N') + '.bak')
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    try {
        [System.IO.File]::WriteAllText($tmp, ($json + [Environment]::NewLine), $utf8)
        if ([System.IO.File]::Exists($path)) {
            $replaced = $false
            try {
                [System.IO.File]::Replace($tmp, $path, $replaceBackup, $true)
                $replaced = $true
            }
            catch {
                Copy-Item -LiteralPath $path -Destination $backup -Force -ErrorAction Stop
                Move-Item -LiteralPath $tmp -Destination $path -Force -ErrorAction Stop
            }
            if ($replaced -and (Test-Path -LiteralPath $replaceBackup)) {
                Move-Item -LiteralPath $replaceBackup -Destination $backup -Force -ErrorAction Stop
            }
        }
        else { Move-Item -LiteralPath $tmp -Destination $path -ErrorAction Stop }
    }
    finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $replaceBackup -Force -ErrorAction SilentlyContinue
    }
}

function Get-DebloatUserServiceTemplates {
    # AUDIT: W4 - the template names behind the Ultra per-user service patterns (OneSyncSvc* -> OneSyncSvc).
    @($script:DebloatUltraUserServicePatterns | ForEach-Object { ([string]$_).TrimEnd('*') } | Where-Object { $_ } | Sort-Object -Unique)
}

function Get-DebloatUserServiceTemplateState {
    # AUDIT: W4 - Start of the template (registry, readable without UAC) and its running copies.
    param([string]$Name)
    $path = 'HKLM:\SYSTEM\CurrentControlSet\Services\' + $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try { $start = [int](Get-Item -LiteralPath $path -ErrorAction Stop).GetValue('Start', -1) } catch { return $null }
    if ($start -lt 0) { return $null }
    $running = @(Get-Service -Name ($Name + '_*') -ErrorAction SilentlyContinue | Where-Object { [string]$_.Name -match ('^' + [regex]::Escape($Name) + '_[0-9a-fA-F]+$') -and [string]$_.Status -eq 'Running' } | ForEach-Object { [string]$_.Name })
    [pscustomobject]@{ Name=$Name; Path=$path; Start=$start; Running=$running }
}

function Invoke-DebloatUltraUserServices {
    # AUDIT: W4 - per-user services change only in their template: Start=3 (Manual) in the
    # registry, saved in the journal first, so Restore Debloat brings it back after any restart. The
    # AUDIT: U15-ULTRA - live instances belong to logon sessions. Leave all running.
    $tally = Get-DebloatTally
    Write-Host ''
    Write-Host (UI 'Ultra: ograniczam uslugi uzytkownika i synchronizacji (szablon -> reczny, bez zatrzymywania kopii)...' 'Ultra: limiting per-user and sync services (template -> Manual, live instances untouched)...') -ForegroundColor Red
    foreach ($template in @(Get-DebloatUserServiceTemplates)) {
        try {
            $info = Get-DebloatUserServiceTemplateState -Name $template
            if (-not $info) { continue }
            # AUDIT: P0-05 - a disabled template stays Disabled; with a v20 plan only approved templates change.
            if ($info.Start -eq 4 -or $info.Start -eq 3) { continue }
            if (-not (Test-DebloatPlanned -Kind 'userservice' -Name $template)) { continue }
            if ($DryRun) {
                Write-Host (UI ("[DryRun] Ultra szablon -> reczny: {0}" -f $template) ("[DryRun] Ultra template -> Manual: {0}" -f $template)) -ForegroundColor DarkGray
                $tally.Planned++
                continue
            }
            if ($info.Start -ne 3) {
                Add-DebloatRegistryRestore -Path $info.Path -Name 'Start' -Expected 3
                Set-ItemProperty -LiteralPath $info.Path -Name 'Start' -Value 3 -Type DWord -ErrorAction Stop
                $after = Get-DebloatRegistryValueInfo -Path $info.Path -Name 'Start'
                if (-not $after.Exists -or [int]$after.OldValue -ne 3) { throw ("Template start read-back mismatch for {0}" -f $template) }
            }
            $tally.UserServicesChanged++
            Write-Host (UI ("Ultra usluga uzytkownika -> reczny: {0}; pozostawione kopie: {1}" -f $template, @($info.Running).Count) ("Ultra per-user service -> Manual: {0}; live copies retained: {1}" -f $template, @($info.Running).Count)) -ForegroundColor Green
        } catch {
            $tally.UserServicesFailed++
            $script:ErrorsCount++
            Write-Log ("Ultra Debloat per-user service FAILED: {0} - {1}" -f $template, $_.Exception.Message) -Level 'ERROR'
            Write-Host ((UI 'Błąd usługi użytkownika „{0}”. Szczegóły w dzienniku.' 'Failed to update per-user service "{0}". See the log for details.') -f $template) -ForegroundColor Red
            # AUDIT: RC3-30 (section 6 item 15) - the run stops only after the failed item and its error are logged.
            if ($NonInteractive -and !$DryRun) { throw 'debloat_interrupted' }
        }
    }
}

function Invoke-DebloatUltra {
    param([string[]]$Services, [string[]]$Apps)
    $oldTasks = @($script:DebloatMaxTasks)
    $oldRegs = @($script:DebloatMaxRegs)
    $oldAppx = @($script:DebloatMaxAppx)
    $oldAutoTokens = @($script:DebloatAutostartTokens)
    $oldVendorTokens = @($script:DebloatVendorTaskTokens)
    $oldUwpTokens = @($script:DebloatUwpTokens)
    try {
        $script:DebloatMaxTasks = @($script:DebloatMaxTasks + $script:DebloatUltraTasks)
        $script:DebloatMaxRegs = @($script:DebloatMaxRegs + $script:DebloatUltraRegs)
        $script:DebloatMaxAppx = @($script:DebloatMaxAppx + $script:DebloatUltraAppx)
        $script:DebloatAutostartTokens = @($script:DebloatAutostartTokens + $script:DebloatUltraAutostartTokens)
        $script:DebloatVendorTaskTokens = @($script:DebloatVendorTaskTokens + $script:DebloatUltraVendorTaskTokens)
        $script:DebloatUwpTokens = @($script:DebloatUwpTokens + $script:DebloatUltraUwpTokens)
        $sessionOk = Start-DebloatRestoreSession -Label (UI 'Ultra Debloat' 'Ultra Debloat')
        if ($sessionOk -eq $false) { return }
        Invoke-DebloatMaximum -Services @($Services + $script:DebloatUltraServices) -Apps @($Apps + $script:DebloatUltraAppx)
        if (-not (Step-WtpProgress 'Usługi użytkownika' 'User services')) { throw 'operation_cancelled' }
        Invoke-DebloatUltraUserServices
        if (-not $DryRun) { Save-DebloatMaxState }
        Write-Host ''
        Write-Host (UI 'Ultra Debloat zakonczony. Cofanie: przycisk Przywróć Debloat albo punkt przywracania.' 'Ultra Debloat complete. Undo: the Restore Debloat button or the restore point.') -ForegroundColor Yellow
    } finally {
        $script:DebloatMaxTasks = $oldTasks
        $script:DebloatMaxRegs = $oldRegs
        $script:DebloatMaxAppx = $oldAppx
        $script:DebloatAutostartTokens = $oldAutoTokens
        $script:DebloatVendorTaskTokens = $oldVendorTokens
        $script:DebloatUwpTokens = $oldUwpTokens
    }
}

function Invoke-DebloatMaximum {
    # WinTunePro v16.6: strongest tier. On top of the persistent service+app stop, it:
    #  (a) disables CURATED telemetry/maintenance SCHEDULED TASKS (biggest idle-CPU lever),
    #      including Office telemetry (if Office is installed) and Family Safety tasks,
    #  (b) removes a CURATED safe bloatware Appx list (reinstallable from the Microsoft Store),
    #  (c) applies reversible registry tweaks: Game DVR off, background apps off, Delivery
    #      Optimization off, Windows consumer features off (no auto-installed suggested apps),
    #      tailored diagnostic-data experiences off, Start recommendations off.
    # Tasks + registry are recorded for [4] Restore; Appx is reinstallable from the Store.
    # It NEVER removes the Store/Edge/Terminal/shell/framework packages, never disables
    # VBS/HVCI/Defender/Windows Update core or any service from the "do not touch" list.
    param([string[]]$Services, [string[]]$Apps)

    if (-not (Get-Variable -Name DebloatDisabledTasks -Scope Script -ErrorAction SilentlyContinue)) { $script:DebloatDisabledTasks = New-Object System.Collections.Generic.List[string] }
    if (-not (Get-Variable -Name DebloatRegBackup -Scope Script -ErrorAction SilentlyContinue)) { $script:DebloatRegBackup = @{} }
    if (-not (Get-Variable -Name DebloatRemovedAppx -Scope Script -ErrorAction SilentlyContinue)) { $script:DebloatRemovedAppx = New-Object System.Collections.Generic.List[string] }
    if (-not (Get-Variable -Name DebloatRunBackup -Scope Script -ErrorAction SilentlyContinue)) { $script:DebloatRunBackup = New-Object System.Collections.Generic.List[object] }
    if (-not (Get-Variable -Name DebloatStartupFiles -Scope Script -ErrorAction SilentlyContinue)) { $script:DebloatStartupFiles = New-Object System.Collections.Generic.List[string] }

    # (1) services + apps, persistent
    Invoke-DebloatRun -Services $Services -Apps $Apps -Persist -Label (UI 'Maksymalny: uslugi + aplikacje' 'Maximum: services + apps')
    $tally = Get-DebloatTally

    # (2) Curated scheduled tasks. Every mutation is journaled before execution
    # and verified by reading the task state back.
    if (-not (Step-WtpProgress 'Zadania harmonogramu' 'Scheduled tasks')) { throw 'operation_cancelled' }
    Write-Host ''
    Write-Host (UI 'Wylaczam kontrolowana liste zadan telemetrii i utrzymania...' 'Disabling the controlled telemetry and maintenance task list...') -ForegroundColor Yellow
    Test-BuildIntegrity
    $tasks = @($script:DebloatMaxTasks)
    $taskFailures = 0
    foreach ($task in $tasks) {
        try {
            $current = Get-ScheduledTask -TaskPath $task[0] -TaskName $task[1] -ErrorAction SilentlyContinue
            if (-not $current -or (Test-WtpTaskDisabled $current)) { continue }
            # AUDIT: P0-05 D-09 - with a v20 plan only approved tasks change.
            if (-not (Test-DebloatPlanned -Kind 'task' -Name ([string]$task[0] + [string]$task[1]))) { continue }
            if ($DryRun) {
                Write-Host ("  [DRYRUN] " + $task[0] + $task[1]) -ForegroundColor DarkGray
                continue
            }

            Add-DebloatTaskRestore -TaskPath $task[0] -TaskName $task[1]
            Disable-ScheduledTask -TaskPath $task[0] -TaskName $task[1] -ErrorAction Stop | Out-Null
            $after = Get-ScheduledTask -TaskPath $task[0] -TaskName $task[1] -ErrorAction Stop
            if (!(Test-WtpTaskDisabled $after)) { throw 'Scheduled-task read-back mismatch.' }
            $script:DebloatDisabledTasks.Add($task[0] + '|' + $task[1])
            $tally.TasksDisabled++
            Write-Host ("  - " + $task[1]) -ForegroundColor Green
        }
        catch {
            $taskFailures++
            $tally.TasksFailed++
            $script:ErrorsCount++
            Write-Log "Maximum Debloat task FAILED: $($task[0])$($task[1]) - $($_.Exception.Message)" -Level 'ERROR'
            Write-Host ((UI 'Błąd zadania „{0}”. Szczegóły w dzienniku.' 'Failed to update task "{0}". See the log for details.') -f $task[1]) -ForegroundColor Red
            # AUDIT: RC3-30 (section 6 item 15) - the run stops only after the failed item and its error are logged.
            if ($NonInteractive -and !$DryRun) { throw 'debloat_interrupted' }
        }
    }

    # (3) Curated registry values. Exact existence, type and value are captured
    # in the Debloat restore journal before each write.
    if (-not (Step-WtpProgress 'Rejestr' 'Registry')) { throw 'operation_cancelled' }
    Write-Host ''
    Write-Host (UI 'Stosuje odwracalne ustawienia rejestru Debloat...' 'Applying reversible Debloat registry settings...') -ForegroundColor Yellow
    $regs = @($script:DebloatMaxRegs)
    $registryFailures = 0
    foreach ($registry in $regs) {
        $path = [string]$registry[0]
        $name = [string]$registry[1]
        $value = [uint32]$registry[2]
        try {
            $current = Get-DebloatRegistryValueInfo -Path $path -Name $name
            if ($current.Exists -and $current.OldType -eq 'DWord' -and [uint32]$current.OldValue -eq $value) { continue }
            # AUDIT: P0-05 D-09 - with a v20 plan only approved values change.
            if (-not (Test-DebloatPlanned -Kind 'reg' -Name ($path + '\' + $name))) { continue }
            if ($DryRun) {
                Write-Host "  [DRYRUN] $path\$name=$value" -ForegroundColor DarkGray
                continue
            }

            Add-DebloatRegistryRestore -Path $path -Name $name -Expected $value
            if (-not (Test-Path -LiteralPath $path)) { New-Item -Path $path -Force -ErrorAction Stop | Out-Null }
            New-ItemProperty -LiteralPath $path -Name $name -Value $value -PropertyType DWord -Force -ErrorAction Stop | Out-Null
            $after = Get-DebloatRegistryValueInfo -Path $path -Name $name
            if (-not $after.Exists -or $after.OldType -ne 'DWord' -or [uint32]$after.OldValue -ne $value) {
                throw 'Registry read-back mismatch.'
            }
            $tally.RegistrySet++
            Write-Host ("  - " + $name) -ForegroundColor Green
        }
        catch {
            # AUDIT: N11 - Windows 11 protects some values (TaskbarDa through the UCPD driver). A refused
            # write changed nothing: it is reported as protected, its journal entry is closed, no error.
            $denied = $_.Exception -is [System.UnauthorizedAccessException] -or $_.Exception -is [System.Security.SecurityException] -or
                ($_.Exception.InnerException -is [System.UnauthorizedAccessException]) -or $_.FullyQualifiedErrorId -like '*UnauthorizedAccess*'
            $unchanged = $false
            if ($denied) {
                try { $check = Get-DebloatRegistryValueInfo -Path $path -Name $name; $unchanged = -not ($check.Exists -and $check.OldType -eq 'DWord' -and [uint32]$check.OldValue -eq $value) } catch { $unchanged = $false }
            }
            if ($denied -and $unchanged) {
                Set-DebloatRegistryEntryUnchanged -Path $path -Name $name -Reason 'not changed: access denied by Windows'
                $tally.RegistryProtected++
                Write-Log "Maximum Debloat registry value protected by Windows, left unchanged: $path\$name" -Level 'WARN'
                Write-Host ("  ~ " + $name + (UI ' - chronione przez Windows, bez zmiany' ' - protected by Windows, not changed')) -ForegroundColor DarkGray
                continue
            }
            $registryFailures++
            $tally.RegistryFailed++
            $script:ErrorsCount++
            Write-Log "Maximum Debloat registry FAILED: $path\$name - $($_.Exception.Message)" -Level 'ERROR'
            Write-Host ((UI 'Błąd wpisu rejestru „{0}”. Szczegóły w dzienniku.' 'Failed to update registry entry "{0}". See the log for details.') -f $name) -ForegroundColor Red
            # AUDIT: RC3-30 (section 6 item 15) - the run stops only after the failed item and its error are logged.
            if ($NonInteractive -and !$DryRun) { throw 'debloat_interrupted' }
        }
    }

    # (4) Appx removal is an engineer-only operation with explicit consent and
    # durable identity journaling. It is intentionally not part of the default path.
    if (-not (Step-WtpProgress 'Pakiety Appx' 'Appx packages')) { throw 'operation_cancelled' }
    Write-Host ''
    if ($EnableAdvancedAppxRemoval) {
        Write-Host (UI 'Zaawansowane usuwanie Appx: zapisuje identyfikatory pakietow i weryfikuje kazde usuniecie.' 'Advanced Appx removal: recording package identities and verifying every removal.') -ForegroundColor Yellow
        $appxRemoved = 0
        $appxFailures = 0
        foreach ($name in @($script:DebloatMaxAppx)) {
            try { $appxRemoved += [int](Remove-DebloatAppxSafe -Name $name) }
            catch {
                $appxFailures++
                Write-Log "Maximum Debloat Appx FAILED: $name - $($_.Exception.Message)" -Level 'ERROR'
                Write-Host ((UI 'Błąd pakietu Appx „{0}”. Szczegóły w dzienniku.' 'Failed to update Appx package "{0}". See the log for details.') -f $name) -ForegroundColor Red
            }
        }
        Write-Host (UI ("Appx usuniete i zweryfikowane: $appxRemoved; bledy: $appxFailures. Rollback Appx moze wymagac recznej reinstalacji." ) ("Appx removed and verified: $appxRemoved; errors: $appxFailures. Appx rollback may require manual reinstallation.")) -ForegroundColor $(if ($appxFailures -gt 0) { 'Red' } else { 'Yellow' })
    }
    else {
        Write-Host (UI 'Appx pominiete. Funkcja jest dostepna tylko z jawnym przelacznikiem EnableAdvancedAppxRemoval.' 'Appx skipped. The feature is available only with the explicit EnableAdvancedAppxRemoval switch.') -ForegroundColor Gray
    }

    # (6) DISABLE AUTOSTART of the closed apps so they do NOT relaunch after reboot (reversible).
    # Only entries whose command/name matches a curated vendor/app token are touched; each is
    # backed up (Run values kept, Startup .lnk moved to a backup folder) and restored by [4].
    if (-not (Step-WtpProgress 'Autostart' 'Startup entries')) { throw 'operation_cancelled' }
    Write-Host ''
    Write-Host (UI 'Wylaczam autostart zamknietych aplikacji (przetrwa restart)...' 'Disabling autostart of closed apps (survives reboot)...') -ForegroundColor Yellow
    $tokens = $script:DebloatAutostartTokens   # hoisted (shared with the preview)
    # v16.7: StartupApproved is where Windows stores the ON/OFF switch shown in
    # Settings > Apps > Startup and Task Manager > Startup. We now ALSO write the
    # "disabled" marker there, so even if an app re-creates its Run entry on next
    # manual launch, Windows keeps it switched OFF. Original bytes are backed up.
    $saRunMap = @{
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'             = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'             = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run' = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32'
    }

    # 6a) Run keys (HKCU + HKLM, including 32-bit)
    $autostartFailures = 0
    $disabledBytes = [byte[]](3,0,0,0,0,0,0,0,0,0,0,0)
    $runKeys = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    )
    foreach ($runKey in $runKeys) {
        try {
            $properties = Get-ItemProperty -LiteralPath $runKey -ErrorAction SilentlyContinue
            if (-not $properties) { continue }
            foreach ($property in $properties.PSObject.Properties) {
                if ($property.Name -like 'PS*') { continue }
                $command = ([string]$property.Value).ToLowerInvariant()
                if (-not $command) { continue }
                $match = $false
                foreach ($token in $tokens) {
                    if ($command.Contains($token)) { $match = $true; break }
                }
                if (-not $match) { continue }
                # AUDIT: P0-05 D-09 - with a v20 plan only approved Run entries change.
                if (-not (Test-DebloatPlanned -Kind 'run' -Name ($runKey + '\' + $property.Name))) { continue }

                if ($DryRun) {
                    Write-Host ("  [DRYRUN] Run: " + $property.Name) -ForegroundColor DarkGray
                    continue
                }
                try {
                    Add-DebloatRunRestore -Key $runKey -Name $property.Name -Value $property.Value
                    Remove-ItemProperty -LiteralPath $runKey -Name $property.Name -ErrorAction Stop
                    $keyObject = Get-Item -LiteralPath $runKey -ErrorAction Stop
                    if ($null -ne $keyObject.GetValue($property.Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)) {
                        throw 'Run entry still exists after removal.'
                    }

                    $startupApproved = $saRunMap[$runKey]
                    if ($startupApproved) {
                        Add-DebloatRegistryRestore -Path $startupApproved -Name $property.Name -Expected $disabledBytes -Kind Binary
                        if (-not (Test-Path -LiteralPath $startupApproved)) {
                            New-Item -Path $startupApproved -Force -ErrorAction Stop | Out-Null
                        }
                        New-ItemProperty -LiteralPath $startupApproved -Name $property.Name -PropertyType Binary -Value $disabledBytes -Force -ErrorAction Stop | Out-Null
                        $actual = (Get-Item -LiteralPath $startupApproved -ErrorAction Stop).GetValue($property.Name)
                        if ([Convert]::ToBase64String([byte[]]$actual) -cne [Convert]::ToBase64String($disabledBytes)) {
                            throw 'StartupApproved Run read-back mismatch.'
                        }
                    }
                    $tally.AutostartDisabled++
                    Write-Host ("  - Run: " + $property.Name) -ForegroundColor Green
                }
                catch {
                    $autostartFailures++; $tally.AutostartFailed++
                    $script:ErrorsCount++
                    Write-Log "Debloat Run entry FAILED: $runKey\$($property.Name) - $($_.Exception.Message)" -Level 'ERROR'
                    Write-Host ((UI 'Błąd wpisu Run „{0}”. Szczegóły w dzienniku.' 'Failed to update Run entry "{0}". See the log for details.') -f $property.Name) -ForegroundColor Red
                    # AUDIT: RC3-30 (section 6 item 15) - the run stops only after the failed item and its error are logged.
                    if ($NonInteractive -and !$DryRun) { throw 'debloat_interrupted' }
                }
            }
        }
        catch {
            $autostartFailures++; $tally.AutostartFailed++
            $script:ErrorsCount++
            Write-Log "Debloat Run-key enumeration FAILED: $runKey - $($_.Exception.Message)" -Level 'ERROR'
            # AUDIT: RC3-30 (section 6 item 15) - the run stops only after the failed item and its error are logged.
            if ($NonInteractive -and !$DryRun) { throw 'debloat_interrupted' }
        }
    }

    # 6b) Startup-folder files are moved to unique backup names; existing backups
    # and files created later are never overwritten.
    $backupDir = Join-Path (Split-Path -Parent (Get-DebloatRestorePath)) 'StartupBackup'
    $startupDirs = @(
        [Environment]::GetFolderPath('Startup'),
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Startup')
    )
    foreach ($startupDirectory in $startupDirs) {
        if (-not $startupDirectory -or -not (Test-Path -LiteralPath $startupDirectory)) { continue }
        foreach ($file in @(Get-ChildItem -LiteralPath $startupDirectory -File -ErrorAction SilentlyContinue)) {
            $lowerName = $file.Name.ToLowerInvariant()
            $match = $false
            foreach ($token in $tokens) {
                if ($lowerName.Contains($token.Trim('\'))) { $match = $true; break }
            }
            if (-not $match) { continue }
            # AUDIT: P0-05 D-09 - with a v20 plan only approved Startup files move.
            if (-not (Test-DebloatPlanned -Kind 'startup' -Name $file.FullName)) { continue }

            if ($DryRun) {
                Write-Host ("  [DRYRUN] Startup: " + $file.Name) -ForegroundColor DarkGray
                continue
            }
            try {
                if (-not (Test-Path -LiteralPath $backupDir)) {
                    New-Item -Path $backupDir -ItemType Directory -Force -ErrorAction Stop | Out-Null
                }
                $destination = Join-Path $backupDir $file.Name
                if (Test-Path -LiteralPath $destination) {
                    $destination = $destination + '.' + [guid]::NewGuid().ToString('N') + '.bak'
                }
                Add-DebloatStartupFileRestore -OriginalDirectory $startupDirectory -BackupPath $destination -FileName $file.Name
                Move-Item -LiteralPath $file.FullName -Destination $destination -ErrorAction Stop
                if (-not (Test-Path -LiteralPath $destination -PathType Leaf)) {
                    throw 'Startup backup read-back failed.'
                }

                $startupApproved = if ($env:ProgramData -and $startupDirectory -like ($env:ProgramData + '*')) {
                    'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'
                } else {
                    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'
                }
                Add-DebloatRegistryRestore -Path $startupApproved -Name $file.Name -Expected $disabledBytes -Kind Binary
                if (-not (Test-Path -LiteralPath $startupApproved)) {
                    New-Item -Path $startupApproved -Force -ErrorAction Stop | Out-Null
                }
                New-ItemProperty -LiteralPath $startupApproved -Name $file.Name -PropertyType Binary -Value $disabledBytes -Force -ErrorAction Stop | Out-Null
                $actual = (Get-Item -LiteralPath $startupApproved -ErrorAction Stop).GetValue($file.Name)
                if ([Convert]::ToBase64String([byte[]]$actual) -cne [Convert]::ToBase64String($disabledBytes)) {
                    throw 'StartupApproved file read-back mismatch.'
                }
                $tally.AutostartDisabled++
                Write-Host ("  - Startup: " + $file.Name) -ForegroundColor Green
            }
            catch {
                $autostartFailures++; $tally.AutostartFailed++
                $script:ErrorsCount++
                Write-Log "Debloat startup-file FAILED: $($file.FullName) - $($_.Exception.Message)" -Level 'ERROR'
                Write-Host ((UI 'Błąd pliku autostartu „{0}”. Szczegóły w dzienniku.' 'Failed to update startup file "{0}". See the log for details.') -f $file.Name) -ForegroundColor Red
                # AUDIT: RC3-30 (section 6 item 15) - the run stops only after the failed item and its error are logged.
                if ($NonInteractive -and !$DryRun) { throw 'debloat_interrupted' }
            }
        }
    }

    # 6c) Vendor autostart scheduled tasks matched by executable path.
    $vendorTokens = @($script:DebloatVendorTaskTokens)
    foreach ($task in @(Get-ScheduledTask -ErrorAction SilentlyContinue)) {
        try {
            # Only a program action has Execute; a COM handler (.NET NGEN, many Windows tasks) has none,
            # and StrictMode turned that into an error that stopped the whole run.
            $executables = ((Get-WtpTaskPrograms $task) -join ' ').ToLowerInvariant()
            if (-not $executables) { continue }
            $match = $false
            foreach ($token in $vendorTokens) {
                if ($executables.Contains($token)) { $match = $true; break }
            }
            if ($task.TaskPath -eq '\' -and $task.TaskName -eq 'FRAPS') {
                $match=(@($task.Actions).Count -eq 1 -and $executables -match '(?:^|\\)fraps\.exe"?$' -and
                    $null -ne (Get-Variable Wtp20DebloatPlan -Scope Script -ValueOnly -ErrorAction SilentlyContinue))
            }
            if (-not $match) { continue }
            # AUDIT: P0-05 D-09 - with a v20 plan only approved vendor tasks change.
            if (-not (Test-DebloatPlanned -Kind 'vendortask' -Name ([string]$task.TaskPath + [string]$task.TaskName))) { continue }
            if (Test-WtpTaskDisabled $task) { continue }

            if ($DryRun) {
                Write-Host ("  [DRYRUN] Task: " + $task.TaskName) -ForegroundColor DarkGray
                continue
            }
            Add-DebloatTaskRestore -TaskPath $task.TaskPath -TaskName $task.TaskName
            Disable-ScheduledTask -TaskPath $task.TaskPath -TaskName $task.TaskName -ErrorAction Stop | Out-Null
            # A task whose program still runs reports Running for a moment after it was disabled.
            for ($try = 1; $try -le 5; $try++) {
                $actual = Get-ScheduledTask -TaskPath $task.TaskPath -TaskName $task.TaskName -ErrorAction Stop
                if (Test-WtpTaskDisabled $actual) { break }
                Start-Sleep -Milliseconds 400
            }
            if (!(Test-WtpTaskDisabled $actual)) { throw 'Vendor task read-back mismatch.' }
            $tally.AutostartDisabled++
            Write-Host ("  - Task: " + $task.TaskName) -ForegroundColor Green
        }
        catch {
            $autostartFailures++; $tally.AutostartFailed++
            $script:ErrorsCount++
            Write-Log "Debloat vendor task FAILED: $($task.TaskPath)$($task.TaskName) - $($_.Exception.Message)" -Level 'ERROR'
            Write-Host ((UI 'Błąd zadania „{0}”. Szczegóły w dzienniku.' 'Failed to update task "{0}". See the log for details.') -f $task.TaskName) -ForegroundColor Red
            # AUDIT: RC3-30 (section 6 item 15) - the run stops only after the failed item and its error are logged.
            if ($NonInteractive -and !$DryRun) { throw 'debloat_interrupted' }
        }
    }

    # 6d) Curated packaged-app startup tasks.
    $uwpTokens = @($script:DebloatUwpTokens)
    $appModelBase = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
    if (Test-Path -LiteralPath $appModelBase) {
        foreach ($packageKey in @(Get-ChildItem -LiteralPath $appModelBase -ErrorAction SilentlyContinue)) {
            $packageName = $packageKey.PSChildName.ToLowerInvariant()
            $match = $false
            foreach ($token in $uwpTokens) {
                if ($packageName.Contains($token)) { $match = $true; break }
            }
            if (-not $match) { continue }

            foreach ($subKey in @(Get-ChildItem -LiteralPath $packageKey.PSPath -ErrorAction SilentlyContinue)) {
                try {
                    $current = Get-DebloatRegistryValueInfo -Path $subKey.PSPath -Name 'State'
                    if (-not $current.Exists -or [int]$current.OldValue -eq 1) { continue }
                    # AUDIT: P0-05 D-09 - with a v20 plan only approved packaged startup tasks change.
                    if (-not (Test-DebloatPlanned -Kind 'uwptask' -Name ($packageKey.PSChildName + '\' + $subKey.PSChildName))) { continue }
                    if ($DryRun) {
                        Write-Host ("  [DRYRUN] StartupTask: " + $packageKey.PSChildName) -ForegroundColor DarkGray
                        continue
                    }

                    Add-DebloatRegistryRestore -Path $subKey.PSPath -Name 'State' -Expected 1
                    New-ItemProperty -LiteralPath $subKey.PSPath -Name 'State' -PropertyType DWord -Value ([uint32]1) -Force -ErrorAction Stop | Out-Null
                    $after = Get-DebloatRegistryValueInfo -Path $subKey.PSPath -Name 'State'
                    if (-not $after.Exists -or $after.OldType -ne 'DWord' -or [uint32]$after.OldValue -ne 1) {
                        throw 'Packaged startup-task read-back mismatch.'
                    }
                    $tally.AutostartDisabled++
                    Write-Host ("  - StartupTask: " + $packageKey.PSChildName) -ForegroundColor Green
                }
                catch {
                    $autostartFailures++; $tally.AutostartFailed++
                    $script:ErrorsCount++
                    Write-Log "Debloat packaged startup task FAILED: $($subKey.PSPath) - $($_.Exception.Message)" -Level 'ERROR'
                    Write-Host ((UI 'Błąd zadania autostartu „{0}”. Szczegóły w dzienniku.' 'Failed to update startup task "{0}". See the log for details.') -f $packageKey.PSChildName) -ForegroundColor Red
                    # AUDIT: RC3-30 (section 6 item 15) - the run stops only after the failed item and its error are logged.
                    if ($NonInteractive -and !$DryRun) { throw 'debloat_interrupted' }
                }
            }
        }
    }

    if (-not $DryRun) { Save-DebloatMaxState }

    Write-Host ''
    Write-Host (UI 'Maksymalny debloat zakonczony. Autostart wylaczony (przetrwa restart); uslugi, zadania, rejestr i autostart cofniesz przyciskiem Przywróć Debloat; Appx przywrocisz ze Sklepu.' 'Maximum debloat done. Autostart disabled (survives reboot); services, tasks, registry and startup undo with Restore Debloat; reinstall Appx from the Store.') -ForegroundColor Gray
}
