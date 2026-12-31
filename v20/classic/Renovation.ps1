# Part of v20\classic: the guided Renovation (WinTunePro 19 Renovation 2.0: Basic, Auto and Follow-me).
# Restored in beta 13 for the WinTunePro 20 window. The window shows the diagnosis (Get-RenovationDiagnosis
# in System.ps1) and the user chooses the repairs; this file runs them. From WinTunePro 19 scripts\repair.ps1
# and scripts\core.ps1. Changes against WinTunePro 19 are marked AUDIT.
# AUDIT: A2-03 - every service, Defender, folder and file change is written to the classic session journal
# (AdvancedOperations), so "Classic history" can take it back like any other classic session.

function Get-FindingSeverity {
    # v15.4.2: always returns a clean [int] 1-3 regardless of how the pipeline mangled the value.
    param($Finding)
    $s = $Finding.Severity
    if ($s -is [array]) { $s = $s | Select-Object -First 1 }
    $i = 0; [void][int]::TryParse([string]$s, [ref]$i)
    return $i
}

function Get-RenovationHealthScore {
    # 0-100 from the findings list. Severity 3 = -18, 2 = -9, 1 = -4 (floored at 0).
    param($Findings)
    $score = 100
    foreach ($x in $Findings) {
        if ($null -eq $x) { continue }
        switch (Get-FindingSeverity -Finding $x) { 3 { $score -= 18 } 2 { $score -= 9 } 1 { $score -= 4 } }
    }
    if ($score -lt 0) { $score = 0 }
    return $score
}

function Invoke-RenovationTool {
    # AUDIT: Z-13 - every tool through Invoke-WtpToolLimited (DISM 30 min, the rest 10 min), never unbounded.
    param([Parameter(Mandatory)][string]$Path,[string[]]$Arguments=@(),[int]$TimeoutSeconds=600,[int[]]$Allowed=@(0))
    $null = Invoke-WtpToolLimited -Path $Path -Arguments $Arguments -TimeoutSeconds $TimeoutSeconds
    $code = [int]$LASTEXITCODE
    Write-Log ('Renovation tool {0} {1}: exit {2}' -f [IO.Path]::GetFileName($Path), ($Arguments -join ' '), $code) -Level 'CHANGE'
    if ($Allowed -notcontains $code) { throw ('{0} failed with exit code {1}.' -f [IO.Path]::GetFileName($Path), $code) }
}

function Set-ServiceStartupExtendedSafe {
    # From WinTunePro 19 core.ps1, journaled as ServiceStartupExtended (ClassicRollback.ps1 restores it).
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][ValidateSet('auto','delayed-auto','demand','disabled','boot','system')][string]$Mode,
        [string]$Reason = 'Renovation service startup',
        [string]$Module = 'Services'
    )
    if (-not (Get-Service -Name $Name -ErrorAction SilentlyContinue)) { return $false }
    $oldMode = Get-RenovationServiceMode -Name $Name
    if (-not $oldMode -or $oldMode -notin @('auto','delayed-auto','demand','disabled','boot','system')) { return $false }
    if ($oldMode -eq $Mode) { return $true }
    $entry = Add-WtpAdvancedOperation -OperationType 'ServiceStartupExtended' -Module $Module -Data ([ordered]@{
        Name = $Name; OldMode = $oldMode; NewMode = $Mode; Reason = $Reason
    })
    try {
        # AUDIT: Z-13 - sc.exe with a time limit (was a direct call).
        Invoke-RenovationTool -Path (Join-Path ([Environment]::SystemDirectory) 'sc.exe') -Arguments @('config',$Name,'start=',$Mode) -TimeoutSeconds 60
        $entry.Status = 'Applied'
        Save-Manifest
        $actual = Get-RenovationServiceMode -Name $Name
        if ($actual -ne $Mode) { throw "Startup-mode read-back mismatch: expected=$Mode actual=$actual." }
        Complete-WtpAdvancedOperation -Entry $entry -Status 'Verified'
        return $true
    } catch {
        $status = if ($entry.Status -eq 'Applied') { 'VerifyFailed' } else { 'Failed' }
        try { Complete-WtpAdvancedOperation -Entry $entry -Status $status -ErrorMessage $_.Exception.Message } catch { Write-WtpJournalFailure -Operation 'Complete-WtpAdvancedOperation' -ErrorRecord $_ }
        Write-Log "Service startup change FAILED: $Name=$Mode - $($_.Exception.Message)" -Level 'ERROR'
        return $false
    }
}

function Set-ServiceRunningStateSafe {
    # From WinTunePro 19 core.ps1, journaled as ServiceRunningState (ClassicRollback.ps1 restores it).
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][ValidateSet('Running','Stopped')][string]$DesiredState,
        [int]$TimeoutSeconds = 35,
        [string]$Reason = 'Renovation service state',
        [string]$Module = 'Services'
    )
    $service = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if (-not $service) { return $false }
    $oldState = [string]$service.Status
    if ($oldState -eq $DesiredState) { return $true }
    if ($oldState -notin @('Running','Stopped','Paused')) { return $false }
    $entry = Add-WtpAdvancedOperation -OperationType 'ServiceRunningState' -Module $Module -Data ([ordered]@{
        Name = $Name; OldState = $oldState; NewState = $DesiredState; Reason = $Reason
    })
    try {
        if ($DesiredState -eq 'Running') {
            if ($oldState -eq 'Paused') { Resume-Service -Name $Name -ErrorAction Stop } else { Start-Service -Name $Name -ErrorAction Stop }
        } else { Stop-Service -Name $Name -ErrorAction Stop }
        $entry.Status = 'Applied'
        Save-Manifest
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        do {
            if ([string](Get-Service -Name $Name -ErrorAction Stop).Status -eq $DesiredState) { break }
            Start-Sleep -Milliseconds 500
        } while ((Get-Date) -lt $deadline)
        $actual = [string](Get-Service -Name $Name -ErrorAction Stop).Status
        if ($actual -ne $DesiredState) { throw "Service-state read-back mismatch: expected=$DesiredState actual=$actual" }
        Complete-WtpAdvancedOperation -Entry $entry -Status 'Verified'
        return $true
    } catch {
        $status = if ($entry.Status -eq 'Applied') { 'VerifyFailed' } else { 'Failed' }
        try { Complete-WtpAdvancedOperation -Entry $entry -Status $status -ErrorMessage $_.Exception.Message } catch { Write-WtpJournalFailure -Operation 'Complete-WtpAdvancedOperation' -ErrorRecord $_ }
        Write-Log "Service state FAILED: $Name=$DesiredState - $($_.Exception.Message)" -Level 'ERROR'
        return $false
    }
}

function Move-RenovationItem {
    # Renames a file or a folder next to itself and journals it (FileMove or DirectoryRename), so the
    # classic undo puts the original back. Returns the backup path.
    param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string]$Module)
    $isFolder = Test-Path -LiteralPath $Path -PathType Container
    $backup = $Path + '.bak_' + (Get-Date -Format 'yyyyMMddHHmmssfff')
    $type = if ($isFolder) { 'DirectoryRename' } else { 'FileMove' }
    $entry = Add-WtpAdvancedOperation -OperationType $type -Module $Module -Data ([ordered]@{ OriginalPath = $Path; BackupPath = $backup; RollbackConflictPath = $null })
    try {
        Rename-Item -LiteralPath $Path -NewName ([IO.Path]::GetFileName($backup)) -ErrorAction Stop
        $entry.Status = 'Applied'
        Save-Manifest
        if ((Test-Path -LiteralPath $Path) -or -not (Test-Path -LiteralPath $backup)) { throw "Rename could not be verified: $Path" }
        Complete-WtpAdvancedOperation -Entry $entry -Status 'Verified'
        return $backup
    } catch {
        $status = if ($entry.Status -eq 'Applied') { 'VerifyFailed' } else { 'Failed' }
        try { Complete-WtpAdvancedOperation -Entry $entry -Status $status -ErrorMessage $_.Exception.Message } catch { Write-WtpJournalFailure -Operation 'Complete-WtpAdvancedOperation' -ErrorRecord $_ }
        throw
    }
}

function Enable-RenovationDefenderRealtime {
    # From WinTunePro 19 Set-DefenderPreferenceSafe, only the one switch Renovation turns on.
    $before = Get-MpPreference -ErrorAction Stop
    if (-not [bool]$before.DisableRealtimeMonitoring) { return }
    $entry = Add-WtpAdvancedOperation -OperationType 'DefenderPreference' -Module 'Defender' -Data ([ordered]@{
        Name = 'DisableRealtimeMonitoring'; OldValue = [bool]$before.DisableRealtimeMonitoring; NewValue = $false; Reason = 'Renovation Defender repair'
    })
    try {
        Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction Stop
        $entry.Status = 'Applied'
        Save-Manifest
        if ([bool](Get-MpPreference -ErrorAction Stop).DisableRealtimeMonitoring) { throw 'Defender real-time protection is still disabled.' }
        Complete-WtpAdvancedOperation -Entry $entry -Status 'Verified'
    } catch {
        $status = if ($entry.Status -eq 'Applied') { 'VerifyFailed' } else { 'Failed' }
        try { Complete-WtpAdvancedOperation -Entry $entry -Status $status -ErrorMessage $_.Exception.Message } catch { Write-WtpJournalFailure -Operation 'Complete-WtpAdvancedOperation' -ErrorRecord $_ }
        throw
    }
}

function Get-WtpRenovationErrorText {
    # AUDIT: RC3-14 (P1-03) - the window gets one sentence in the chosen language (what failed and what
    # to do); the raw exception, often English Windows text, stays in the session log only.
    param([string]$Message)
    switch -Regex ($Message) {
        '^spool_active_job$' { return (T 'ren.err.spoolActive') }
        '^spool_changed$' { return (UI 'Nie można potwierdzić stanu kolejki. Sprawdź wydruki i ponów diagnozę.' 'Cannot confirm the print queue state. Check the jobs and run the diagnosis again.') }
        '^selection_plan_changed$' { return (UI 'Stan zmienił się od diagnozy. Sprawdź ponownie wybrane pozycje.' 'The state changed since diagnosis. Review the selected items again.') }
        '^foreign_admin_user_scope$' { return (T 'ren.err.foreign') }
        '^Service did not stop: (.+)$' { return ((T 'ren.err.svcStop') -f $Matches[1]) }
        '^Service did not start: (.+)$' { return ((T 'ren.err.svcStart') -f $Matches[1]) }
        '^Service startup not repaired: (.+)$' { return ((T 'ren.err.svcStart') -f $Matches[1]) }
        '^Services not repaired: (.+)$' { return ((T 'ren.err.svcList') -f $Matches[1]) }
        '^(\S+) failed with exit code (-?\d+)\.?$' { return ((T 'ren.err.tool') -f $Matches[1], $Matches[2]) }
        '(?i)timed out' { return (T 'ren.err.timeout') }
        '(?i)access is denied|odmowa dost' { return (T 'ren.err.access') }
    }
    return (T 'ren.err.other')
}

function Invoke-RenovationFix {
    # Executes one diagnosed repair and fails closed when the requested effect cannot be verified.
    # AUDIT: A2-03 - the WinTunePro 19 fixes; tools are time limited and changes are journaled.
    # AUDIT: RC3-12 (P1-12) - -Findings are the diagnosis rows the user approved; repairs with a target
    # list (SVC) change only those targets.
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateSet('CBS','SVC','WU','WUSVC','HOSTS','PROXY','APPX','WMI','PERF','CACHE','SPOOL','DEFENDER','TIME','DEVICES','PROFILE')][string]$FixKey,
        [object[]]$Findings = @())
    $system = [Environment]::SystemDirectory
    # AUDIT: RC3-12 (P1-12) - SVC was every service of the default map; now only the services the
    # diagnosis named and the user saw (Targets of the approved findings).
    $targets = @($Findings | ForEach-Object { @(Get-PropSafe $_ 'Targets' @()) } | Where-Object { $_ } | ForEach-Object { [string]$_ } | Sort-Object -Unique)
    switch ($FixKey) {
        'CBS' {
            Invoke-RenovationTool -Path (Join-Path $system 'dism.exe') -Arguments @('/online','/cleanup-image','/restorehealth') -TimeoutSeconds 1800 -Allowed @(0,3010)
            Invoke-RenovationTool -Path (Join-Path $system 'dism.exe') -Arguments @('/online','/cleanup-image','/startcomponentcleanup') -TimeoutSeconds 1800 -Allowed @(0,3010)
        }
        'SVC' {
            $map = Get-WindowsDefaultServiceStartupMap
            $failed = New-Object System.Collections.Generic.List[string]
            $skipped = New-Object System.Collections.Generic.List[string]
            # AUDIT: RC2-09 - services held by the open Debloat journal go back with Restore Debloat, to
            # the startup type saved before; a reset to Windows defaults here would bypass that journal.
            $own = Get-WtpOwnDebloatServices
            if (-not $targets.Count) { throw 'Services not repaired: (no targets)' }
            foreach ($name in $targets) {
                if ($own.ContainsKey($name)) { [void]$skipped.Add($name); continue }
                if (-not (Get-Service -Name $name -ErrorAction SilentlyContinue)) { [void]$failed.Add($name); continue }
                $mode = [string]$map[$name]
                if (-not $mode) { [void]$failed.Add($name); continue }
                if (-not (Set-ServiceStartupExtendedSafe -Name $name -Mode $mode)) { [void]$failed.Add($name) }
            }
            if ($skipped.Count) {
                Write-Host ((UI 'Pominięte usługi z dziennika Debloat ({0}): {1}. Cofniesz je przyciskiem Przywróć Debloat.' 'Skipped services from the Debloat journal ({0}): {1}. Undo them with Restore Debloat.') -f $skipped.Count, (($skipped | Sort-Object) -join ', '))
            }
            if ($failed.Count) { throw ('Services not repaired: ' + (($failed | Sort-Object -Unique) -join ', ')) }
        }
        'WUSVC' {
            # AUDIT: RC3-09 (P1-09) - only what the finding says: startup Manual and start. No folder rename.
            if ((Get-RenovationServiceMode -Name 'wuauserv') -eq 'disabled' -and -not (Set-ServiceStartupExtendedSafe -Name 'wuauserv' -Mode 'demand' -Module 'WindowsUpdate')) { throw 'Service startup not repaired: wuauserv' }
            if (-not (Set-ServiceRunningStateSafe -Name 'wuauserv' -DesiredState 'Running' -Module 'WindowsUpdate')) { throw 'Service did not start: wuauserv' }
        }
        'WU' {
            $serviceNames = @('wuauserv','bits','cryptsvc')
            $wasRunning = @($serviceNames | Where-Object { $service = Get-Service -Name $_ -ErrorAction SilentlyContinue; $service -and [string]$service.Status -eq 'Running' })
            $completed = $false
            try {
                foreach ($name in $serviceNames) {
                    $service = Get-Service -Name $name -ErrorAction SilentlyContinue
                    if ($service -and $service.Status -ne 'Stopped' -and -not (Set-ServiceRunningStateSafe -Name $name -DesiredState 'Stopped' -Module 'WindowsUpdate')) { throw "Service did not stop: $name" }
                }
                $softwareDistribution = Join-Path $env:WINDIR 'SoftwareDistribution'
                if (Test-Path -LiteralPath $softwareDistribution -PathType Container) { $null = Move-RenovationItem -Path $softwareDistribution -Module 'WindowsUpdate' }
                if ((Get-RenovationServiceMode -Name 'wuauserv') -eq 'disabled' -and -not (Set-ServiceStartupExtendedSafe -Name 'wuauserv' -Mode 'demand' -Module 'WindowsUpdate')) { throw 'Service startup not repaired: wuauserv' }
                foreach ($name in $serviceNames) {
                    if (-not (Set-ServiceRunningStateSafe -Name $name -DesiredState 'Running' -Module 'WindowsUpdate')) { throw "Service did not start: $name" }
                }
                $completed = $true
            } finally {
                # AUDIT: RC3-11 (P1-11) - a failure after the stop must not leave Windows Update stopped:
                # the services that ran before are started again (back to the state before the repair).
                if (-not $completed) {
                    foreach ($name in $wasRunning) {
                        try { if ([string](Get-Service -Name $name -ErrorAction Stop).Status -ne 'Running') { Start-Service -Name $name -ErrorAction Stop } }
                        catch { Write-Log "Renovation rescue start failed: $name - $($_.Exception.Message)" -Level 'ERROR' }
                    }
                }
            }
        }
        'HOSTS' {
            $hostsPath = Join-Path $system 'drivers\etc\hosts'
            if (-not (Test-Path -LiteralPath $hostsPath -PathType Leaf)) { throw 'The hosts file does not exist.' }
            if ($targets.Count -ne 1 -or (Get-FileHash -LiteralPath $hostsPath -ErrorAction Stop).Hash -cne $targets[0]) { throw 'selection_plan_changed' }
            $backup = Move-RenovationItem -Path $hostsPath -Module 'Network'
            $expected = "127.0.0.1`tlocalhost`r`n::1`tlocalhost`r`n"
            [IO.File]::WriteAllText($hostsPath, $expected, [Text.Encoding]::ASCII)
            if ([IO.File]::ReadAllText($hostsPath) -cne $expected) { throw ('The hosts file read-back does not match. The old file is in ' + $backup) }
        }
        'PROXY' {
            if ($env:WTP20_FOREIGN_ADMIN -eq '1') { throw 'foreign_admin_user_scope' }
            # AUDIT: RC3-13 (section 6 item 11) - netsh has no undo for the WinHTTP proxy. The machine
            # WinHTTP setting is exported to the session folder first; the user switch (ProxyEnable) is
            # journaled as before. The finding is marked Partial (Get-RenovationFixClass).
            $backupDir = Join-Path $script:SessionFolder 'Backups'
            if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) { New-Item -ItemType Directory -Path $backupDir -Force -ErrorAction Stop | Out-Null }
            $export = Join-Path $backupDir ('winhttp-proxy-before-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.reg')
            Invoke-RenovationTool -Path (Join-Path $system 'reg.exe') -Arguments @('export','HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Connections',$export,'/y') -TimeoutSeconds 60
            Write-Log "WinHTTP proxy settings exported before the reset: $export (restore: reg import)" -Level 'INFO'
            Invoke-RenovationTool -Path (Join-Path $system 'netsh.exe') -Arguments @('winhttp','reset','proxy') -TimeoutSeconds 120
            if (-not (Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name 'ProxyEnable' -Value ([uint32]0) -Type DWord -Reason 'Proxy repair')) { throw 'User proxy registry repair failed.' }
        }
        'APPX' {
            # AUDIT: RC3-05 (P0-05) - Get-AppxPackage reads the packages of the account that runs the repair;
            # under another administrator's approval that is not the desk user (Guarded.ps1 blocks it first).
            if ($env:WTP20_FOREIGN_ADMIN -eq '1') { throw 'foreign_admin_user_scope' }
            $packages = @(Get-AppxPackage -ErrorAction Stop | Where-Object { [string]$_.Status -and [string]$_.Status -ne 'Ok' })
            if (!$targets.Count -or $packages.Count -ne $targets.Count -or @($packages | Where-Object { $_.PackageFullName -notin $targets }).Count) { throw 'selection_plan_changed' }
            foreach ($package in $packages) {
                $manifest = Join-Path ([string]$package.InstallLocation) 'AppXManifest.xml'
                if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) { throw ("Appx manifest is unavailable: {0}" -f $package.Name) }
                Add-AppxPackage -DisableDevelopmentMode -Register $manifest -ErrorAction Stop
                $verify = Get-AppxPackage -Name $package.Name -ErrorAction Stop | Where-Object PackageFullName -eq $package.PackageFullName | Select-Object -First 1
                if (-not $verify -or [string]$verify.Status -ne 'Ok') { throw ("Appx package repair read-back failed: {0}" -f $package.Name) }
            }
        }
        'WMI' {
            Invoke-RenovationTool -Path (Join-Path $system 'wbem\winmgmt.exe') -Arguments @('/salvagerepository') -TimeoutSeconds 600
            if ((Get-RenovationWmiStatus) -ne 'Consistent') { throw 'WMI verification failed after repair.' }
            Get-CimInstance -OperationTimeoutSec 30 Win32_OperatingSystem -ErrorAction Stop | Out-Null
        }
        'PERF' {
            Invoke-RenovationTool -Path (Join-Path $system 'lodctr.exe') -Arguments @('/R') -TimeoutSeconds 600
            $lodctr32 = Join-Path $env:WINDIR 'SysWOW64\lodctr.exe'
            if (Test-Path -LiteralPath $lodctr32 -PathType Leaf) { Invoke-RenovationTool -Path $lodctr32 -Arguments @('/R') -TimeoutSeconds 600 }
        }
        'CACHE' {
            if ($env:WTP20_FOREIGN_ADMIN -eq '1') { throw 'foreign_admin_user_scope' }
            $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
            $explorer = @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session })
            $cleaned = $false
            try {
                foreach ($process in $explorer) { Stop-Process -Id $process.Id -Force -ErrorAction Stop }
                foreach ($target in @((Join-Path $env:LOCALAPPDATA 'IconCache.db'), (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer\thumbcache_*.db'))) {
                    Remove-Item -Path $target -Force -ErrorAction SilentlyContinue
                    if (Test-Path -Path $target) { throw ("Cache file removal could not be verified: {0}" -f $target) }
                }
                $cleaned = $true
            } finally {
                # AUDIT: RC3-11 (P1-11) - the desktop comes back even when a cache file could not be removed.
                if (-not @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session }).Count) {
                    try { Start-Process -FilePath (Join-Path $env:WINDIR 'explorer.exe') -ErrorAction Stop }
                    catch { Write-Log "Explorer restart failed: $($_.Exception.Message)" -Level 'ERROR'; if ($cleaned) { throw } }
                }
            }
            Start-Sleep -Milliseconds 500
            if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) { throw 'Explorer did not restart.' }
        }
        'SPOOL' {
            # AUDIT: RC3-03 - the confirmation binds the exact jobs and their files, not just the count.
            $queue = Get-RenovationSpoolState
            if ($queue.Active) { throw 'spool_active_job' }
            if (!$queue.Read -or !$queue.Token -or $targets.Count -ne 1 -or $targets[0] -cne $queue.Token) { throw 'spool_changed' }
            if ([string](Get-Service -Name 'Spooler' -ErrorAction Stop).Status -ne 'Running') { throw 'spool_changed' }
            $folder = Join-Path $system 'spool\PRINTERS'
            $backup = Join-Path $script:SessionFolder ('Backups\spool-' + [guid]::NewGuid().ToString('N'))
            try {
                if (!(Set-ServiceRunningStateSafe -Name 'Spooler' -DesiredState 'Stopped' -Module 'Spooler')) { throw 'Service did not stop: Spooler' }
                $snapshot = Get-RenovationSpoolFiles $folder $queue.JobIds
                if ($snapshot.Stamp -cne $queue.Stamp) { throw 'spool_changed' }
                New-Item -ItemType Directory -Path $backup -Force -ErrorAction Stop | Out-Null
                foreach ($file in $snapshot.Files) {
                    $copy = Join-Path $backup $file.Name
                    Copy-Item -LiteralPath $file.FullName -Destination $copy -ErrorAction Stop
                    if ((Get-FileHash -LiteralPath $copy -ErrorAction Stop).Hash -cne (Get-FileHash -LiteralPath $file.FullName -ErrorAction Stop).Hash) { throw 'spool_changed' }
                }
                Write-Log "Print queue copied before deletion: $backup ($($queue.Documents) jobs)" -Level 'CHANGE'
                if ((Get-RenovationSpoolFiles $folder $queue.JobIds).Stamp -cne $queue.Stamp -or
                    [string](Get-Service -Name Spooler -ErrorAction Stop).Status -ne 'Stopped') { throw 'spool_changed' }
                foreach ($file in $snapshot.Files) { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop }
            } finally {
                # AUDIT: RC3-11 - a failed stop can already have changed the service.
                if ([string](Get-Service -Name Spooler -ErrorAction Stop).Status -ne 'Running' -and
                    !(Set-ServiceRunningStateSafe -Name 'Spooler' -DesiredState 'Running' -Module 'Spooler')) {
                    Write-Log 'The print spooler did not start again after the queue repair.' -Level 'ERROR'
                    throw 'Service did not start: Spooler'
                }
            }
            Write-Host ((T 'ren.spool.done') -f $queue.Documents, $backup)
        }
        'DEFENDER' {
            Enable-RenovationDefenderRealtime
            $mpCmd = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
            if (-not (Test-Path -LiteralPath $mpCmd -PathType Leaf)) { throw 'MpCmdRun.exe is unavailable.' }
            Invoke-RenovationTool -Path $mpCmd -Arguments @('-SignatureUpdate') -TimeoutSeconds 600
        }
        'TIME' {
            if (-not (Set-ServiceRunningStateSafe -Name 'w32time' -DesiredState 'Running' -Module 'Time')) { throw 'Windows Time service did not start.' }
            Invoke-RenovationTool -Path (Join-Path $system 'w32tm.exe') -Arguments @('/resync','/force') -TimeoutSeconds 120
        }
        'DEVICES' {
            Invoke-RenovationTool -Path (Join-Path $system 'pnputil.exe') -Arguments @('/scan-devices') -TimeoutSeconds 300
        }
        'PROFILE' {
            # A damaged profile is never changed automatically; the text says what to do.
            Write-Host (T 'ren.prof.manual')
        }
    }
}

function Invoke-Wtp20Renovation {
    # One run for the window: the chosen keys must still be found, then a restore point, then each fix
    # (a failed fix does not stop the others), then the diagnosis again with the score before and after.
    param([string[]]$Keys,[string]$PlanHash,[switch]$DiagnoseOnly)
    if ($DiagnoseOnly) {
        $findings = @(Get-RenovationDiagnosis -SkipSystemFileCheck)
        [pscustomobject]@{ Score = (Get-RenovationHealthScore -Findings $findings); Findings = @($findings | Select-Object Id,Area,Severity,Title,Why,Fixes,OneWay,FixKey,Reversibility,Kind,SeparateConsent,Detail,Targets) } | ConvertTo-Json -Depth 5 -Compress
        return
    }
    $chosen = @($Keys | Where-Object { $_ } | Sort-Object -Unique)
    if (-not $chosen.Count) { throw 'renovation_selection_required' }
    $before = @(Get-RenovationDiagnosis -SkipSystemFileCheck)
    # AUDIT: D-09 - refuse a repair when its displayed findings changed before execution.
    $states=@(foreach ($key in $chosen) {
        $findings=@($before | Where-Object FixKey -eq $key)
        if (!$findings.Count) { throw 'selection_plan_changed' }
        [pscustomobject]@{Id=$key;State=(Get-Wtp20RenovationChoiceState $findings)}
    })
    if ((Get-Wtp20SelectionPlanHash -Operation renovation -Items $states) -cne $PlanHash) { throw 'selection_plan_changed' }
    # AUDIT: RC3-15 - a manual profile hint is not a successful repair.
    if ($chosen -contains 'PROFILE') {
        Invoke-RenovationFix -FixKey PROFILE
        $chosen = @($chosen | Where-Object { $_ -ne 'PROFILE' })
        if (!$chosen.Count) { return }
    }
    $score0 = Get-RenovationHealthScore -Findings $before
    # AUDIT: RC4-01 - the restore point is the first step shown, then one step per repair; a stop request
    # is read before each repair, so a repair that started always ends. The rest does not start.
    Set-WtpProgressTotal ($chosen.Count + 1)
    if (-not (Step-WtpProgress 'Punkt przywracania systemu' 'System restore point')) { throw 'operation_cancelled' }
    if (-not (Initialize-RestorePoint -Description 'WinTunePro 20 before Renovation')) { throw 'debloat_restore_point_required' }
    $script:Manifest.Mode = 'Renovation'
    $script:Manifest.Profile = 'Renovation'
    Save-Manifest
    $failures = 0
    $started = 0
    foreach ($key in $chosen) {
        $rows = @($before | Where-Object { [string]$_.FixKey -eq $key })
        $title = [string](@($rows | Select-Object -First 1).Title)
        if (-not (Step-WtpProgress $title $title)) { break }
        $started++
        try {
            Invoke-RenovationFix -FixKey $key -Findings $rows
            Write-Host ((UI 'OK: {0}' 'OK: {0}') -f $title)
        } catch {
            $failures++
            Write-Log "Renovation fix $key failed: $($_.Exception.Message)" -Level 'ERROR'
            # AUDIT: RC3-14 (P1-03) - a translated sentence in the window, the raw text in the log above.
            Write-Host ((UI 'BŁĄD: {0} — {1}' 'ERROR: {0} — {1}') -f $title, (Get-WtpRenovationErrorText -Message $_.Exception.Message))
        }
    }
    $after = @(Get-RenovationDiagnosis -SkipSystemFileCheck)
    $score1 = Get-RenovationHealthScore -Findings $after
    Write-Host ((UI 'Zdrowie systemu: {0}/100 przed, {1}/100 po.' 'System health: {0}/100 before, {1}/100 after.') -f $score0, $score1)
    # AUDIT: RC3-15 (section 6 item 10) - a run with failed repairs says so with the count; it no longer
    # ends like a normal completion. The undo points to the shared history (RC2-11), not "Classic history".
    if ($started -lt $chosen.Count) {
        $script:Manifest.Notes += ('Renovation stopped by the user: {0} of {1} repairs started, {2} failed' -f $started, $chosen.Count, $failures)
        Save-Manifest
        Write-Host ((T 'ren.summary.stopped') -f ($started - $failures), $chosen.Count, $failures, ($chosen.Count - $started))
    } elseif ($failures) {
        $script:Manifest.Notes += ('Renovation partial: {0} of {1} repairs failed' -f $failures, $chosen.Count)
        Save-Manifest
        Write-Host ((T 'ren.summary.partial') -f ($chosen.Count - $failures), $chosen.Count, $failures)
    } else {
        Write-Host ((T 'ren.summary.ok') -f $chosen.Count)
    }
    Write-Host ((T 'ren.undo') -f $script:SessionId)
}
