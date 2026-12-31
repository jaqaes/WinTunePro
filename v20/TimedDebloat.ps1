param([ValidatePattern('^[0-9a-f]{32}$')][string]$UndoId)

# AUDIT: D-16 - a time-limited, reversible service-only Debloat, with its own journal.
# The restore task runs a dedicated script from an Administrators/SYSTEM-owned directory.

function Get-Wtp20TimedRoot {
    Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WinTunePro Timed Debloat'
}

function Get-Wtp20TimedServiceNames {
    @('SysMain','WSearch','DiagTrack','dmwappushservice','MapsBroker','WMPNetworkSvc','RetailDemo','WerSvc','wisvc','PcaSvc')
}

function Assert-Wtp20TimedDirectory([string]$Folder) {
    $owners=@('S-1-5-18','S-1-5-32-544')
    $item=Get-Item -LiteralPath $Folder -Force -ErrorAction Stop
    if (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'timed_debloat_unsafe_store' }
    $acl=Get-Acl -LiteralPath $Folder
    $owner=$acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    $write=[Security.AccessControl.FileSystemRights]::Write -bor
        [Security.AccessControl.FileSystemRights]::Delete -bor
        [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor
        [Security.AccessControl.FileSystemRights]::ChangePermissions -bor
        [Security.AccessControl.FileSystemRights]::TakeOwnership
    if ($owner -notin $owners -or !$acl.AreAccessRulesProtected) { throw 'timed_debloat_unsafe_store' }
    foreach ($rule in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
        if ($rule.AccessControlType -ne 'Allow') { continue }
        $sid=$rule.IdentityReference.Value
        if ($sid -notin $owners -and ($sid -ne 'S-1-5-32-545' -or ($rule.FileSystemRights -band $write))) { throw 'timed_debloat_unsafe_store' }
    }
}

function Initialize-Wtp20TimedDirectory([string]$Folder) {
    if (!(Test-Path -LiteralPath $Folder)) {
        $acl=[Security.AccessControl.DirectorySecurity]::new()
        $acl.SetAccessRuleProtection($true,$false)
        $acl.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
        foreach ($sid in @('S-1-5-18','S-1-5-32-544','S-1-5-32-545')) {
            $rights=if ($sid -eq 'S-1-5-32-545') { 'ReadAndExecute' } else { 'FullControl' }
            $rule=[Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),
                $rights, 'ContainerInherit,ObjectInherit','None','Allow')
            $acl.AddAccessRule($rule)
        }
        [void][IO.Directory]::CreateDirectory($Folder,$acl)
    }
    Assert-Wtp20TimedDirectory $Folder
}

function Open-Wtp20MutationMutex {
    # AUDIT: Z-14 - desktop and elevated workers use the same lock with limited user rights.
    $name='Global\WinTunePro20.Mutation'
    $rights=[Security.AccessControl.MutexRights]::Synchronize -bor [Security.AccessControl.MutexRights]::Modify
    if ($PSVersionTable.PSEdition -eq 'Core') {
        return [Threading.Mutex]::new($false,$name)
    }
    try { return [Threading.Mutex]::OpenExisting($name,$rights) }
    catch [Threading.WaitHandleCannotBeOpenedException] { $null=$_ }
    $security=[Security.AccessControl.MutexSecurity]::new()
    foreach ($sid in @('S-1-5-18','S-1-5-32-544','S-1-5-11')) {
        $permission=if ($sid -eq 'S-1-5-11') { $rights } else { [Security.AccessControl.MutexRights]::FullControl }
        $security.AddAccessRule([Security.AccessControl.MutexAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),$permission,'Allow'))
    }
    $created=$false
    try { return [Threading.Mutex]::new($false,$name,[ref]$created,$security) }
    catch [UnauthorizedAccessException] { return [Threading.Mutex]::OpenExisting($name,$rights) }
}

function Save-Wtp20TimedDebloat([string]$Path,$Record) {
    $temp=Join-Path ([IO.Path]::GetDirectoryName($Path)) ([guid]::NewGuid().ToString('N')+'.tmp')
    try {
        $bytes=[Text.Encoding]::UTF8.GetBytes(($Record | ConvertTo-Json -Depth 8))
        $stream=[IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try { $stream.Write($bytes,0,$bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp,$Path,($Path+'.bak')) } else { [IO.File]::Move($temp,$Path) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Get-Wtp20TimedService([string]$Name) {
    if ($Name -notin @(Get-Wtp20TimedServiceNames)) { throw 'timed_debloat_service_invalid' }
    $service=Get-Service -Name $Name -ErrorAction Stop
    try {
        $key=Get-Item -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\'+$Name)
        [pscustomobject]@{Name=$service.Name;Start=[int]$key.GetValue('Start',-1)
            Delayed=([int]$key.GetValue('DelayedAutoStart',0) -eq 1);Status=[string]$service.Status
            CanStop=($service.Status -eq 'Stopped' -or ($service.Status -eq 'Running' -and $service.CanStop -and
                !@($service.DependentServices | Where-Object Status -ne 'Stopped').Count))}
    } finally { $service.Dispose() }
}

function Set-Wtp20TimedServiceStartup($Entry) {
    if ($Entry.Start -eq 2 -and $Entry.Delayed) {
        $sc=Join-Path ([Environment]::SystemDirectory) 'sc.exe'
        & $sc config $Entry.Name 'start=' 'delayed-auto' 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'timed_debloat_service_failed' }
    } else {
        $type=if ($Entry.Start -eq 2) { 'Automatic' } else { 'Manual' }
        Set-Service -Name $Entry.Name -StartupType $type -ErrorAction Stop
    }
}

function Restore-Wtp20TimedDebloat([string]$Id,[switch]$OnlyWhenDue) {
    if ($Id -notmatch '^[0-9a-f]{32}$') { throw 'timed_debloat_id_invalid' }
    $folder=Get-Wtp20TimedRoot
    Assert-Wtp20TimedDirectory $folder
    $path=Join-Path $folder ($Id+'.json')
    if (([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint)) { throw 'timed_debloat_unsafe_store' }
    $record=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($record.Schema -ne 'wtp20.timed-debloat/1' -or $record.Id -ne $Id) { throw 'timed_debloat_id_invalid' }
    $due=[DateTimeOffset]::Parse($record.DueUtc,[Globalization.CultureInfo]::InvariantCulture)
    if ($OnlyWhenDue -and [DateTimeOffset]::UtcNow -lt $due) { return }
    $failures=[Collections.Generic.List[string]]::new()
    foreach ($entry in $record.Services) {
        if ($entry.Stage -in @('planned','restored')) { continue }
        try {
            if ($entry.Start -notin @(2,3)) { throw 'timed_debloat_service_invalid' }
            $current=Get-Wtp20TimedService $entry.Name
            # AUDIT: BETA-01 - beta 10 applies Manual (3); beta 9 sessions may still hold Disabled (4).
            $original=($current.Start -eq $entry.Start -and ($entry.Start -ne 2 -or $current.Delayed -eq $entry.Delayed))
            # AUDIT: RC3-22 (P1-04) - restore only the state this program left. Records written from RC3 on
            # carry AppliedStart=3: a service that is now Disabled (4) was changed by the user later and is
            # kept. Disabled is accepted only for older records without AppliedStart (beta 9).
            $appliedProp=$entry.PSObject.Properties['AppliedStart']
            $ours=if ($appliedProp) { @([int]$appliedProp.Value) } else { @(3,4) }
            if (!$original -and $current.Start -in $ours) {
                $entry.Stage='restoring'
                Save-Wtp20TimedDebloat $path $record
                Set-Wtp20TimedServiceStartup $entry
                $current=Get-Wtp20TimedService $entry.Name
            } elseif (!$original) { throw 'timed_debloat_service_changed' }
            if ($current.Start -ne $entry.Start -or ($entry.Start -eq 2 -and $current.Delayed -ne $entry.Delayed)) { throw 'timed_debloat_service_changed' }
            if ($entry.WasRunning -and $current.Status -ne 'Running') {
                $service=Get-Service -Name $entry.Name -ErrorAction Stop
                try { $service.Start(); $service.WaitForStatus('Running',[TimeSpan]::FromSeconds(10)) } finally { $service.Dispose() }
            }
            $entry.Stage='restored'
            Save-Wtp20TimedDebloat $path $record
        } catch { $failures.Add(('{0}: {1}' -f $entry.Name,$_.Exception.Message)) }
    }
    $record.State=if ($failures.Count) { 'recovery-required' } else { 'restored' }
    $record.Errors=$failures.ToArray()
    Save-Wtp20TimedDebloat $path $record
    if (!$failures.Count) {
        Unregister-ScheduledTask -TaskName ('WinTunePro20-TimedDebloat-'+$Id) -Confirm:$false -ErrorAction SilentlyContinue
        try { [IO.File]::Delete((Join-Path $folder ('undo-'+$Id+'.ps1'))) } catch { $null=$_ }
    }
    return $record
}

if ($UndoId) {
    $ErrorActionPreference='Stop'
    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') { exit 3 }
    try {
        $path=[IO.Path]::GetFullPath($PSCommandPath)
        if ($path -ine (Join-Path (Get-Wtp20TimedRoot) ('undo-'+$UndoId+'.ps1'))) { throw 'timed_debloat_unsafe_store' }
        $mutex=Open-Wtp20MutationMutex
        $locked=$false
        try {
            try { $locked=$mutex.WaitOne([TimeSpan]::FromSeconds(30)) } catch [Threading.AbandonedMutexException] { $locked=$true }
            if (!$locked) { exit 1 }
            $restored=Restore-Wtp20TimedDebloat $UndoId -OnlyWhenDue
            if (!$restored -or $restored.State -ne 'restored') { exit 1 }
        } finally {
            if ($locked) { $mutex.ReleaseMutex() }
            $mutex.Dispose()
        }
        exit 0
    } catch { Write-Error -ErrorAction Continue $_; exit 1 }
}

function Get-Wtp20TimedDebloatPlan {
    param([string[]]$Names=@(Get-Wtp20TimedServiceNames),[ValidateSet('30','60','120')][int]$Minutes=60)
    $items=@(foreach ($name in @($Names | Sort-Object -Unique)) {
        try {
            $service=Get-Wtp20TimedService $name
            # AUDIT: BETA-01 - a Manual service that is already stopped would not change, so it is not offered.
            if ($service.Start -in @(2,3) -and $service.CanStop -and ($service.Start -eq 2 -or $service.Status -eq 'Running')) {
                [pscustomobject]@{Name=$service.Name;Start=$service.Start;Delayed=$service.Delayed
                    WasRunning=($service.Status -eq 'Running');Stage='planned'}
            }
        } catch { continue }
    })
    [pscustomobject]@{Minutes=$Minutes;Items=$items;Hash=(Get-Wtp20TimedPlanHash -Minutes $Minutes -Items $items)}
}

function Get-Wtp20TimedPlanHash([int]$Minutes,[object[]]$Items) {
    # AUDIT: W1 - the digest covers the startup type only: whether a service runs right now changes
    # by itself (trigger start, idle stop) between the preview and UAC.
    $rows=@(@($Items) | Sort-Object Name | ForEach-Object { [ordered]@{Name=[string]$_.Name;Start=[int]$_.Start;Delayed=[bool]$_.Delayed} })
    $payload=[ordered]@{Minutes=$Minutes;Items=$rows}
    Get-Wtp20Digest ($payload | ConvertTo-Json -Depth 8 -Compress)
}

function Get-Wtp20TimedDebloatHistory {
    $folder=Get-Wtp20TimedRoot
    if (!(Test-Path -LiteralPath $folder -PathType Container)) { return }
    Assert-Wtp20TimedDirectory $folder
    foreach ($file in @(Get-ChildItem -LiteralPath $folder -File -Filter '*.json' -ErrorAction Stop | Sort-Object LastWriteTimeUtc -Descending)) {
        if ($file.BaseName -notmatch '^[0-9a-f]{32}$') { continue }
        try {
            if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'timed_debloat_unsafe_store' }
            $row=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($row.Schema -ne 'wtp20.timed-debloat/1' -or $row.Id -ne $file.BaseName) { throw 'timed_debloat_id_invalid' }
            $row
        } catch {
            [pscustomobject]@{Id=$file.BaseName;State='damaged';DueUtc=$null;Errors=@($_.Exception.Message);Services=@()}
        }
    }
}

function Get-Wtp20TimedApprovedItems([string[]]$Names,[int]$Minutes,[string]$Hash) {
    # AUDIT: W1 - the approved names are read again: the startup types must still be the approved
    # ones (the digest), the running state is taken as it is now. A Manual service that stopped by
    # itself needs no change and is left out; a service that cannot stop now is left out as well.
    $current=@(foreach ($name in @($Names | Sort-Object -Unique)) {
        try { $service=Get-Wtp20TimedService $name } catch { throw 'timed_debloat_plan_changed' }
        [pscustomobject]@{Name=$service.Name;Start=$service.Start;Delayed=$service.Delayed;WasRunning=($service.Status -eq 'Running');CanStop=$service.CanStop;Stage='planned'}
    })
    if (!$current.Count -or (Get-Wtp20TimedPlanHash -Minutes $Minutes -Items $current) -cne $Hash) { throw 'timed_debloat_plan_changed' }
    @($current | Where-Object { $_.Start -in @(2,3) -and $_.CanStop -and ($_.Start -eq 2 -or $_.WasRunning) } | ForEach-Object {
        [pscustomobject]@{Name=$_.Name;Start=$_.Start;Delayed=$_.Delayed;WasRunning=$_.WasRunning;Stage='planned'}
    })
}

function Start-Wtp20TimedDebloat($Argument) {
    $items=@(Get-Wtp20TimedApprovedItems -Names @($Argument.Names) -Minutes ([int]$Argument.Minutes) -Hash ([string]$Argument.Hash))
    if (!$items.Count) { throw 'timed_debloat_nothing_left' }
    $plan=[pscustomobject]@{Minutes=[int]$Argument.Minutes;Items=$items}
    if (@(Get-Wtp20TimedDebloatHistory | Where-Object State -ne 'restored').Count) { throw 'timed_debloat_already_open' }
    $folder=Get-Wtp20TimedRoot
    if (!(Test-Wtp20PathChainSafe $folder)) { throw 'timed_debloat_unsafe_store' }
    Initialize-Wtp20TimedDirectory $folder
    $id=[guid]::NewGuid().ToString('N')
    $path=Join-Path $folder ($id+'.json')
    $launcher=Join-Path $folder ('undo-'+$id+'.ps1')
    $deadline=[DateTimeOffset]::UtcNow.AddMinutes($plan.Minutes)
    $record=[pscustomobject]@{Schema='wtp20.timed-debloat/1';Id=$id;CreatedUtc=[DateTimeOffset]::UtcNow.ToString('o');DueUtc=$deadline.ToString('o')
        State='applying';Services=$plan.Items;Errors=@()}
    [IO.File]::Copy((Join-Path $PSScriptRoot 'TimedDebloat.ps1'),$launcher,$false)
    Save-Wtp20TimedDebloat $path $record
    try {
        $windowsPowerShell=Get-Wtp20WindowsPowerShellPath
        $parameters='-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -UndoId {1}' -f $launcher,$id
        $action=New-ScheduledTaskAction -Execute $windowsPowerShell -Argument $parameters -WorkingDirectory $folder
        $trigger=New-ScheduledTaskTrigger -Once -At $deadline.LocalDateTime
        $settings=New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::FromMinutes(5)) -RestartCount 3 -RestartInterval ([TimeSpan]::FromMinutes(1))
        $principal=New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
        Register-ScheduledTask -TaskName ('WinTunePro20-TimedDebloat-'+$id) -Action $action -Trigger $trigger -Settings $settings -Principal $principal -ErrorAction Stop | Out-Null
        foreach ($entry in $record.Services) {
            $current=Get-Wtp20TimedService $entry.Name
            # AUDIT: W1 - only the startup type must be the approved one; the running state is read now.
            if ($current.Start -ne $entry.Start -or $current.Delayed -ne $entry.Delayed -or !$current.CanStop) { throw 'timed_debloat_plan_changed' }
            $entry.WasRunning=($current.Status -eq 'Running')
            # AUDIT: RC3-22 (P1-04) - the record keeps the startup type this program sets, for the restore check.
            $entry | Add-Member -NotePropertyName AppliedStart -NotePropertyValue 3 -Force
            $entry.Stage='applying'
            Save-Wtp20TimedDebloat $path $record
            # AUDIT: BETA-01 - Manual instead of Disabled: a trigger may still start the service, nothing is left disabled.
            Set-Service -Name $entry.Name -StartupType Manual -ErrorAction Stop
            if ($entry.WasRunning) {
                Stop-Service -Name $entry.Name -NoWait -ErrorAction Stop
                $service=Get-Service -Name $entry.Name -ErrorAction Stop
                try { $service.WaitForStatus('Stopped',[TimeSpan]::FromSeconds(10)) } finally { $service.Dispose() }
            }
            $after=Get-Wtp20TimedService $entry.Name
            if ($after.Start -ne 3 -or $after.Status -ne 'Stopped') { throw 'timed_debloat_service_failed' }
            $entry.Stage='applied'
            Save-Wtp20TimedDebloat $path $record
        }
        $record.State='active'
        Save-Wtp20TimedDebloat $path $record
        return $record
    } catch {
        $cause=$_.Exception.Message
        try {
            $result=Restore-Wtp20TimedDebloat $id
            if ($result.State -eq 'restored') { [IO.File]::Delete($launcher) }
            else { $cause+=(' | recovery-required '+($result.Errors -join '; ')) }
        } catch { $cause+=(' | recovery-required '+$_.Exception.Message) }
        throw $cause
    }
}
