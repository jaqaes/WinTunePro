# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: undo of journal entries, trust checks, recovery sessions.
function Restore-Wtp18RegistryEntry {
    param([Parameter(Mandatory=$true)]$Entry)
    foreach ($state in @($Entry.BeforeState)) {
        if (-not $state.PSObject.Properties['Path']) { continue }
        $path = [string]$state.Path
        $name = [string]$state.Name
        if ([bool]$state.Exists) {
            if (-not (Test-Path -LiteralPath $path)) { New-Item -Path $path -Force -ErrorAction Stop | Out-Null }

            $valueTypeUnknown = $false
            try {
                if ($state.PSObject.Properties['ValueTypeUnknown']) { $valueTypeUnknown = [bool]$state.ValueTypeUnknown }
            } catch { $valueTypeUnknown = $false }

            $kind = $null
            if ($state.PSObject.Properties['ValueType'] -and -not [string]::IsNullOrWhiteSpace([string]$state.ValueType)) {
                $kind = [string]$state.ValueType
            }

            if ($valueTypeUnknown -or [string]::IsNullOrWhiteSpace([string]$kind)) {
                throw ('rollback refused for registry value with unknown type: ' + $path + '\' + $name + '. This prevents restoring DWORD/QWORD as String.')
            }

            try {
                New-ItemProperty -LiteralPath $path -Name $name -Value $state.Value -PropertyType $kind -Force -ErrorAction Stop | Out-Null
            } catch {
                throw ('failed to restore registry value during rollback: ' + $path + '\' + $name + ': ' + $_.Exception.Message)
            }
        } else {
            try {
                if (Test-Path -LiteralPath $path) {
                    $existing = Get-ItemProperty -LiteralPath $path -Name $name -ErrorAction SilentlyContinue
                    if ($null -ne $existing) {
                        Remove-ItemProperty -LiteralPath $path -Name $name -ErrorAction Stop
                    }

                    $pathExistedBefore = $true
                    if ($state.PSObject.Properties['PathExists']) { $pathExistedBefore = [bool]$state.PathExists }
                    if (-not $pathExistedBefore -and (Test-Path -LiteralPath $path)) {
                        $key = Get-Item -LiteralPath $path -ErrorAction Stop
                        if ($key.ValueCount -eq 0 -and $key.SubKeyCount -eq 0) {
                            Remove-Item -LiteralPath $path -Force -ErrorAction Stop
                        }
                    }
                }
            } catch {
                throw ('failed to remove registry value during rollback: ' + $path + '\' + $name + ': ' + $_.Exception.Message)
            }
        }
    }
}

function Test-Wtp18ServiceStatusInScope {
    # AUDIT: A01 - the running state of a service is undone and compared only when this action set it
    # (desiredStatus). An action that changes only the start type (WerSvc) keeps the running state that
    # Windows or the user chose later. An entry without DesiredState (older callers) keeps the old rule.
    param([Parameter(Mandatory=$true)]$Entry,[string]$Name)
    if (-not $Entry.PSObject.Properties['DesiredState'] -or $null -eq $Entry.DesiredState) { return $true }
    foreach ($desired in @($Entry.DesiredState)) {
        if ($null -ne $desired -and $desired.PSObject.Properties['Name'] -and [string]$desired.Name -ceq $Name) {
            return [bool]($desired.PSObject.Properties['DesiredStatus'] -and -not [string]::IsNullOrWhiteSpace([string]$desired.DesiredStatus))
        }
    }
    return $false
}

function Test-Wtp18EntryRollbackable {
    # AUDIT: A01 - an entry is a change to undo only when its before-state was saved: a read error before the
    # first write keeps its diagnosis in the journal (Failed, NotRequired) but is not counted or undone.
    param([Parameter(Mandatory=$true)]$Entry,[switch]$IncludeRolledBack)
    if ([string]$Entry.ApplyStatus -notin @('Verified','Applied','BackedUp','Failed','PartiallyApplied')) { return $false }
    if ([string]$Entry.RollbackStatus -eq 'NotRequired') { return $false }
    if (!$IncludeRolledBack -and [string]$Entry.RollbackStatus -eq 'RolledBack') { return $false }
    return [bool]($Entry.PSObject.Properties['BeforeState'] -and @($Entry.BeforeState | Where-Object { $null -ne $_ }).Count)
}

function Restore-Wtp18ServiceEntry {
    param([Parameter(Mandatory=$true)]$Entry)
    foreach ($state in @($Entry.BeforeState)) {
        if (-not $state.PSObject.Properties['Name']) { continue }
        if (-not [bool]$state.Exists) { continue }
        $name = [string]$state.Name
        $startupType = if ($state.PSObject.Properties['StartupType']) { [string]$state.StartupType } else { '' }
        $delayedExists = ($state.PSObject.Properties['DelayedAutoStartExists'] -and [bool]$state.DelayedAutoStartExists)
        $delayedValue = if ($state.PSObject.Properties['DelayedAutoStartValue'] -and $null -ne $state.DelayedAutoStartValue) { [int]$state.DelayedAutoStartValue } else { 0 }

        if (-not [string]::IsNullOrWhiteSpace($startupType)) {
            if ($startupType -eq 'Automatic' -and $delayedExists -and $delayedValue -ne 0) {
                $scPath = Join-Path $env:SystemRoot 'System32\sc.exe'
                if (-not (Test-Path -LiteralPath $scPath -PathType Leaf)) { $scPath = "$env:SystemRoot\System32\sc.exe" }
                $output = & $scPath config $name start= delayed-auto 2>&1
                $exitCode = $LASTEXITCODE
                if ($exitCode -ne 0) {
                    throw ('failed to restore delayed automatic startup for service ' + $name + ': exit=' + $exitCode + '; output=' + (($output | Out-String).Trim()))
                }
            } else {
                Set-Service -Name $name -StartupType $startupType -ErrorAction Stop
            }
        }

        $serviceKeyPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\' + $name
        if (-not (Test-Path -LiteralPath $serviceKeyPath)) {
            throw ('service registry key not found during rollback: ' + $serviceKeyPath)
        }
        if ($delayedExists) {
            New-ItemProperty -LiteralPath $serviceKeyPath -Name 'DelayedAutoStart' -PropertyType DWord -Value $delayedValue -Force -ErrorAction Stop | Out-Null
        } else {
            Remove-ItemProperty -LiteralPath $serviceKeyPath -Name 'DelayedAutoStart' -Force -ErrorAction SilentlyContinue
        }

        if ($state.PSObject.Properties['State'] -and -not [string]::IsNullOrWhiteSpace([string]$state.State) -and (Test-Wtp18ServiceStatusInScope -Entry $Entry -Name $name)) {
            $desiredState = ([string]$state.State).ToLowerInvariant()
            if ($desiredState -eq 'running') {
                $svc = Get-Service -Name $name -ErrorAction Stop
                if ($svc.Status -ne 'Running') { Start-Service -Name $name -ErrorAction Stop }
            } elseif ($desiredState -eq 'stopped') {
                $svc = Get-Service -Name $name -ErrorAction Stop
                if ($svc.Status -ne 'Stopped') { Stop-Service -Name $name -Force -ErrorAction Stop }
            } else {
                throw ('unsupported saved service runtime state during rollback: ' + [string]$state.State)
            }
        }
    }
}

function Restore-Wtp18ScheduledTaskEntry {
    param([Parameter(Mandatory=$true)]$Entry)
    foreach ($state in @($Entry.BeforeState)) {
        if (-not $state.PSObject.Properties['TaskName']) { continue }
        if (-not [bool]$state.Exists) { continue }
        if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { throw 'ScheduledTasks module is not available' }
        if ([bool]$state.Enabled) {
            Enable-ScheduledTask -TaskPath ([string]$state.TaskPath) -TaskName ([string]$state.TaskName) -ErrorAction Stop | Out-Null
        } else {
            Disable-ScheduledTask -TaskPath ([string]$state.TaskPath) -TaskName ([string]$state.TaskName) -ErrorAction Stop | Out-Null
        }
    }
}


function Restore-Wtp18DnsEntry {
    param([Parameter(Mandatory=$true)]$Entry)
    if (-not (Get-Command Set-DnsClientServerAddress -ErrorAction SilentlyContinue)) { throw 'Set-DnsClientServerAddress is not available' }
    $errors = New-Object System.Collections.Generic.List[string]
    foreach ($state in @($Entry.BeforeState)) {
        foreach ($adapterState in @($state.Adapters)) {
            try {
                $matches = @(Get-Wtp18DnsAdapterByGuid -InterfaceGuid ([string]$adapterState.InterfaceGuid))
                if ($matches.Count -eq 0) { throw ('DNS rollback adapter not found: ' + [string]$adapterState.InterfaceGuid) }
                $adapter = $matches[0]
                if ([string]$adapterState.AssignmentMode -notin @('Automatic','Static')) {
                    throw 'DNS restore blocked: mixed or unknown assignment mode must not be converted to static.'
                }
                if ([string]$adapterState.AssignmentMode -eq 'Automatic') {
                    Set-DnsClientServerAddress -InterfaceIndex ([int]$adapter.ifIndex) -ResetServerAddresses -ErrorAction Stop
                } else {
                    $oldServers = @(ConvertTo-Wtp18NormalizedDnsList -Addresses @(@($adapterState.IPv4) + @($adapterState.IPv6)))
                    if ($oldServers.Count -eq 0) {
                        Set-DnsClientServerAddress -InterfaceIndex ([int]$adapter.ifIndex) -ResetServerAddresses -ErrorAction Stop
                    } else {
                        Set-DnsClientServerAddress -InterfaceIndex ([int]$adapter.ifIndex) -ServerAddresses $oldServers -ErrorAction Stop
                    }
                }
            } catch {
                # Continue restoring the remaining adapters; one provider failure
                # must not strand adapters that can still be recovered.
                [void]$errors.Add($_.Exception.Message)
            }
        }
    }
    if ($errors.Count -gt 0) { throw ('DNS rollback failed for one or more adapters: ' + ($errors -join '; ')) }
}

function Test-Wtp18DnsRollbackVerified {
    param([Parameter(Mandatory=$true)]$Entry)
    $errors = New-Object System.Collections.Generic.List[string]
    foreach ($state in @($Entry.BeforeState)) {
        foreach ($before in @($state.Adapters)) {
            try {
                $matches = @(Get-Wtp18DnsAdapterByGuid -InterfaceGuid ([string]$before.InterfaceGuid))
                if ($matches.Count -eq 0) {
                    [void]$errors.Add('DNS rollback adapter not found: ' + [string]$before.InterfaceGuid)
                    continue
                }
                $adapter = $matches[0]
                $ipv4 = @(ConvertTo-Wtp18NormalizedDnsList -Addresses @(
                    (Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses
                ))
                $ipv6 = @(ConvertTo-Wtp18NormalizedDnsList -Addresses @(
                    (Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv6 -ErrorAction Stop).ServerAddresses
                ))
                $actual = @(@($ipv4) + @($ipv6))
                $expected = @(ConvertTo-Wtp18NormalizedDnsList -Addresses @(@($before.IPv4) + @($before.IPv6)))
                $ipv4Mode = Get-Wtp18DnsAssignmentMode -InterfaceGuid ([string]$adapter.InterfaceGuid) -AddressFamily IPv4
                $ipv6Mode = Get-Wtp18DnsAssignmentMode -InterfaceGuid ([string]$adapter.InterfaceGuid) -AddressFamily IPv6
                $mode = if ($ipv4Mode -eq $ipv6Mode) { $ipv4Mode } else { 'Mixed' }
                if ([string]$before.AssignmentMode -eq 'Automatic') {
                    if ($mode -ne 'Automatic') { [void]$errors.Add('DNS assignment mode was not restored to Automatic on ' + [string]$adapter.Name) }
                } elseif ([string]$before.AssignmentMode -eq 'Static') {
                    if ($mode -ne 'Static') { [void]$errors.Add('DNS assignment mode was not restored to Static on ' + [string]$adapter.Name) }
                    if (($actual -join "`0") -ne ($expected -join "`0")) { [void]$errors.Add('DNS server list mismatch after rollback on ' + [string]$adapter.Name) }
                } else {
                    [void]$errors.Add('DNS rollback cannot verify an unsupported mixed assignment mode on ' + [string]$adapter.Name)
                }
            } catch {
                [void]$errors.Add('DNS rollback verification failed: ' + $_.Exception.Message)
            }
        }
    }
    return [pscustomobject]@{ Verified=($errors.Count -eq 0); Errors=@($errors.ToArray()) }
}

function Test-Wtp18RollbackEntryVerified {
    param([Parameter(Mandatory=$true)]$Entry)
    $errors = New-Object System.Collections.Generic.List[string]
    $type = ([string]$Entry.Type).ToLowerInvariant()

    foreach ($before in @($Entry.BeforeState)) {
        switch ($type) {
            'registry' {
                if (-not $before.PSObject.Properties['Path']) { continue }
                $current = Get-Wtp18RegistryTargetState -Target ([pscustomobject]@{ path=[string]$before.Path; name=[string]$before.Name })
                if ([bool]$before.Exists) {
                    if (-not $current.Exists) {
                        [void]$errors.Add('registry value missing after rollback: ' + [string]$before.Path + '\' + [string]$before.Name)
                    } else {
                        if ([string]$current.ValueType -ne [string]$before.ValueType) {
                            [void]$errors.Add('registry type mismatch after rollback: ' + [string]$before.Path + '\' + [string]$before.Name)
                        }
                        if (-not (Test-Wtp18ValueEquals -Actual $current.Value -Expected $before.Value)) {
                            [void]$errors.Add('registry value mismatch after rollback: ' + [string]$before.Path + '\' + [string]$before.Name)
                        }
                    }
                } elseif ($current.Exists) {
                    [void]$errors.Add('registry value still exists after rollback: ' + [string]$before.Path + '\' + [string]$before.Name)
                }

                if ($before.PSObject.Properties['PathExists'] -and -not [bool]$before.PathExists -and (Test-Path -LiteralPath ([string]$before.Path))) {
                    [void]$errors.Add('registry key created by apply still exists after rollback: ' + [string]$before.Path)
                }
            }
            'service' {
                if (-not [bool]$before.Exists) { continue }
                $current = Get-Wtp18ServiceTargetState -Target ([pscustomobject]@{ name=[string]$before.Name })
                if (-not $current.Exists) {
                    [void]$errors.Add('service missing after rollback: ' + [string]$before.Name)
                } else {
                    if ($before.PSObject.Properties['StartupType'] -and [string]$current.StartupType -ne [string]$before.StartupType) {
                        [void]$errors.Add('service startup type mismatch after rollback: ' + [string]$before.Name)
                    }
                    if ($before.PSObject.Properties['DelayedAutoStartExists']) {
                        if ([bool]$current.DelayedAutoStartExists -ne [bool]$before.DelayedAutoStartExists) {
                            [void]$errors.Add('service DelayedAutoStart presence mismatch after rollback: ' + [string]$before.Name)
                        } elseif ([bool]$before.DelayedAutoStartExists -and [int]$current.DelayedAutoStartValue -ne [int]$before.DelayedAutoStartValue) {
                            [void]$errors.Add('service DelayedAutoStart value mismatch after rollback: ' + [string]$before.Name)
                        }
                    }
                    if ($before.PSObject.Properties['State'] -and (Test-Wtp18ServiceStatusInScope -Entry $Entry -Name ([string]$before.Name)) -and [string]$current.State -ne [string]$before.State) {
                        [void]$errors.Add('service state mismatch after rollback: ' + [string]$before.Name)
                    }
                }
            }
            'scheduledtask' {
                if (-not [bool]$before.Exists) { continue }
                $current = Get-Wtp18ScheduledTaskTargetState -Target ([pscustomobject]@{ taskPath=[string]$before.TaskPath; taskName=[string]$before.TaskName })
                if (-not $current.Exists) {
                    [void]$errors.Add('scheduled task missing after rollback: ' + [string]$before.TaskPath + [string]$before.TaskName)
                } elseif ([bool]$current.Enabled -ne [bool]$before.Enabled) {
                    [void]$errors.Add('scheduled task state mismatch after rollback: ' + [string]$before.TaskPath + [string]$before.TaskName)
                }
            }
            'dns' {
                $dnsRollback = Test-Wtp18DnsRollbackVerified -Entry $Entry
                foreach ($dnsError in @($dnsRollback.Errors)) { [void]$errors.Add([string]$dnsError) }
                break
            }
            'power' {
                $current = Get-Wtp18PowerTargetState -Target ([pscustomobject]@{ scheme='High performance' })
                if (-not [bool]$current.Exists -or [string]$current.ActiveGuid -ne [string]$before.ActiveGuid) {
                    [void]$errors.Add('power scheme mismatch after rollback: expected=' + [string]$before.ActiveGuid + '; actual=' + [string]$current.ActiveGuid)
                }
                foreach ($after in @($Entry.AfterState)) {
                    if ([bool]$after.CreatedBySession -and -not [string]::IsNullOrWhiteSpace([string]$after.ActiveGuid) -and
                        (Test-Wtp18PowerSchemeExists -Guid ([string]$after.ActiveGuid))) {
                        [void]$errors.Add('session power scheme still exists after rollback: ' + [string]$after.ActiveGuid)
                    }
                }
            }
        }
    }

    return [pscustomobject]@{ Verified=($errors.Count -eq 0); Errors=@($errors.ToArray()) }
}

function Assert-Wtp18RollbackEntryTrusted {
    param(
        [Parameter(Mandatory=$true)]$Entry,
        [Parameter(Mandatory=$true)]$Action,
        [Parameter(Mandatory=$true)][string]$SessionId
    )

    foreach ($field in @('EntryId','SessionId','ActionId','Type','Rollback','BeforeState')) {
        if (-not $Entry.PSObject.Properties[$field]) {
            throw ('rollback journal entry is missing field: ' + $field)
        }
    }

    $parsedEntryId = [guid]::Empty
    if (-not [guid]::TryParseExact([string]$Entry.EntryId, 'N', [ref]$parsedEntryId)) {
        throw ('rollback journal EntryId is invalid: ' + [string]$Entry.EntryId)
    }
    if ([string]$Entry.SessionId -cne $SessionId) {
        throw ('rollback journal session mismatch: entry=' + [string]$Entry.SessionId + '; requested=' + $SessionId)
    }
    if ([string]$Entry.ActionId -cne [string]$Action.id) {
        throw ('rollback journal ActionId does not match the packaged catalog: ' + [string]$Entry.ActionId)
    }
    if (([string]$Entry.Type).ToLowerInvariant() -ne ([string]$Action.type).ToLowerInvariant()) {
        throw ('rollback journal type does not match the packaged catalog for action: ' + [string]$Action.id)
    }
    if (([string]$Entry.Rollback).ToLowerInvariant() -ne 'full' -or ([string]$Action.rollback).ToLowerInvariant() -ne 'full') {
        throw ('rollback refused because full rollback is not declared by both the journal and packaged action: ' + [string]$Action.id)
    }

    $beforeStates = @($Entry.BeforeState)
    $targets = @($Action.targets)
    if ($beforeStates.Count -ne $targets.Count) {
        throw ('rollback state target count mismatch for action "' + [string]$Action.id + '": journal=' + $beforeStates.Count + '; catalog=' + $targets.Count)
    }

    foreach ($state in $beforeStates) {
        if ($state.PSObject.Properties['ReadSucceeded'] -and -not [bool]$state.ReadSucceeded) {
            throw ('rollback refused because the saved before-state was not captured successfully for action: ' + [string]$Action.id)
        }
        if ($state.PSObject.Properties['Error'] -and -not [string]::IsNullOrWhiteSpace([string]$state.Error)) {
            throw ('rollback refused because the saved before-state contains a capture error for action "' + [string]$Action.id + '": ' + [string]$state.Error)
        }
    }

    switch (([string]$Action.type).ToLowerInvariant()) {
        'registry' {
            $allowedTypes = @('String','ExpandString','DWord','QWord','Binary','MultiString')
            foreach ($state in $beforeStates) {
                $matches = @($targets | Where-Object {
                    ([string]$_.path -ceq [string]$state.Path) -and
                    ([string]$_.name -ceq [string]$state.Name)
                })
                if ($matches.Count -ne 1) {
                    throw ('rollback registry target is not present exactly once in the packaged action: ' + [string]$state.Path + '\' + [string]$state.Name)
                }
                if ([bool]$state.Exists -and ($allowedTypes -notcontains [string]$state.ValueType)) {
                    throw ('rollback registry value type is invalid: ' + [string]$state.ValueType)
                }
            }
        }
        'service' {
            foreach ($state in $beforeStates) {
                $matches = @($targets | Where-Object { [string]$_.name -ceq [string]$state.Name })
                if ($matches.Count -ne 1) {
                    throw ('rollback service target is not present exactly once in the packaged action: ' + [string]$state.Name)
                }
                if ([bool]$state.Exists -and ([string]$state.StartupType -notin @('Automatic','Manual','Disabled'))) {
                    throw ('rollback service StartupType is invalid: ' + [string]$state.StartupType)
                }
                if ([bool]$state.Exists -and ([string]$state.State -notin @('Running','Stopped'))) {
                    throw ('rollback service State is not exactly restorable: ' + [string]$state.State)
                }
                if ($state.PSObject.Properties['DelayedAutoStartExists'] -and [bool]$state.DelayedAutoStartExists) {
                    if (-not $state.PSObject.Properties['DelayedAutoStartValue'] -or [int]$state.DelayedAutoStartValue -notin @(0,1)) {
                        throw ('rollback service DelayedAutoStart value is invalid: ' + [string]$state.DelayedAutoStartValue)
                    }
                }
            }
        }
        'scheduledtask' {
            foreach ($state in $beforeStates) {
                $matches = @($targets | Where-Object {
                    ([string]$_.taskPath -ceq [string]$state.TaskPath) -and
                    ([string]$_.taskName -ceq [string]$state.TaskName)
                })
                if ($matches.Count -ne 1) {
                    throw ('rollback scheduled-task target is not present exactly once in the packaged action: ' + [string]$state.TaskPath + [string]$state.TaskName)
                }
            }
        }
        'dns' {
            foreach ($state in $beforeStates) {
                if ([string]$state.Scope -cne 'PhysicalUp') { throw 'rollback DNS scope is invalid' }
                foreach ($adapter in @($state.Adapters)) {
                    $adapterGuid = [guid]::Empty
                    if (-not [guid]::TryParse(([string]$adapter.InterfaceGuid).Trim('{}'), [ref]$adapterGuid)) {
                        throw ('rollback DNS adapter GUID is invalid: ' + [string]$adapter.InterfaceGuid)
                    }
                    if ([string]$adapter.AssignmentMode -notin @('Automatic','Static')) {
                        throw ('rollback DNS assignment mode is invalid: ' + [string]$adapter.AssignmentMode)
                    }
                    foreach ($address in @(@($adapter.IPv4) + @($adapter.IPv6))) {
                        $parsedAddress = $null
                        if (-not [System.Net.IPAddress]::TryParse([string]$address, [ref]$parsedAddress)) {
                            throw ('rollback DNS server address is invalid: ' + [string]$address)
                        }
                    }
                }
            }
        }
        'power' {
            foreach ($state in $beforeStates) {
                $powerGuid = [guid]::Empty
                if (-not [guid]::TryParse([string]$state.ActiveGuid, [ref]$powerGuid)) {
                    throw ('rollback power-scheme GUID is invalid: ' + [string]$state.ActiveGuid)
                }
            }
        }
        default {
            throw ('rollback validation does not support action type: ' + [string]$Action.type)
        }
    }
}

function Assert-Wtp18RollbackWithoutPostImage {
    # AUDIT: A01 - an entry without a post-image was cut off (crash, power loss, ended process) between the
    # write and the journal update. Every target must still hold the value saved before the change or the
    # value this action writes (DesiredState; for a power plan one of the session clones). Anything else was
    # changed later by the user or another program: rollback_conflict keeps it instead of overwriting it.
    # Only the setting itself counts here: a created empty key or a service that started on its own is no conflict.
    param([Parameter(Mandatory=$true)]$Entry)
    $field={ param($Item,[string]$Name) if ($null -ne $Item -and $Item.PSObject.Properties[$Name]) { $Item.$Name } }
    $type=([string]$Entry.Type).ToLowerInvariant()
    $beforeStates=@($Entry.BeforeState)
    $desiredStates=@(& $field $Entry 'DesiredState' | Where-Object { $null -ne $_ })
    for ($i=0; $i -lt $beforeStates.Count; $i++) {
        $before=$beforeStates[$i]
        $setting=$before | Select-Object -Property * -ExcludeProperty PathExists,State,Status
        $probe=[pscustomobject]@{Type=$Entry.Type;BeforeState=@($setting);AfterState=@()}
        if ((Test-Wtp18RollbackEntryVerified -Entry $probe).Verified) { continue }
        $desired=if ($desiredStates.Count -eq $beforeStates.Count) { $desiredStates[$i] } else { $null }
        $written=$null
        $matched=$false
        switch ($type) {
            'registry' {
                $value=& $field $desired 'Desired'
                if ($null -ne $value -and [string](& $field $desired 'Path') -ceq [string]$before.Path -and [string](& $field $desired 'Name') -ceq [string]$before.Name) {
                    $written=[pscustomobject]@{Path=[string]$before.Path;Name=[string]$before.Name;Exists=$true;Value=$value;ValueType=[string](& $field $desired 'ValueType')}
                }
            }
            'service' {
                $start=[string](& $field $desired 'DesiredStartType')
                if ($start -and [string](& $field $desired 'Name') -ceq [string]$before.Name) {
                    $written=[pscustomobject]@{Name=[string]$before.Name;Exists=$true;StartupType=(ConvertTo-Wtp18ServiceStartupType -StartMode $start)}
                }
            }
            'scheduledtask' {
                $wanted=([string](& $field $desired 'DesiredState')).ToLowerInvariant()
                if ($wanted -in @('enabled','disabled') -and [string](& $field $desired 'TaskPath') -ceq [string]$before.TaskPath -and [string](& $field $desired 'TaskName') -ceq [string]$before.TaskName) {
                    $written=[pscustomobject]@{TaskPath=[string]$before.TaskPath;TaskName=[string]$before.TaskName;Exists=$true;Enabled=($wanted -eq 'enabled')}
                }
            }
            'dns' {
                $servers=@(ConvertTo-Wtp18NormalizedDnsList -Addresses @(& $field $desired 'ServerAddresses'))
                if ($servers.Count) {
                    $written=[pscustomobject]@{Scope=[string]$before.Scope;Adapters=@(foreach ($adapter in @($before.Adapters)) {
                        [pscustomobject]@{InterfaceGuid=[string]$adapter.InterfaceGuid;AssignmentMode='Static';IPv4=@($servers);IPv6=@()}
                    })}
                }
            }
            'power' {
                $active=Get-Wtp18PowerTargetState -Target ([pscustomobject]@{ scheme='High performance' })
                $clones=@(& $field $Entry 'CreatedPowerGuids' | ForEach-Object { ([string]$_).ToLowerInvariant() })
                $matched=[bool]$active.Exists -and $clones -contains ([string]$active.ActiveGuid).ToLowerInvariant()
            }
        }
        if (!$matched -and $null -ne $written) {
            $probe.BeforeState=@($written)
            $matched=(Test-Wtp18RollbackEntryVerified -Entry $probe).Verified
        }
        if (!$matched) { throw 'rollback_conflict' }
    }
}

function Invoke-Wtp18RollbackEntry {
    param([Parameter(Mandatory=$true)]$Entry)
    # AUDIT: U15-DRIFT - check the saved post-image using the same typed readers as verification.
    # AUDIT: A01 - without a saved post-image Assert-Wtp18RollbackWithoutPostImage decides (below).
    if (!($Entry.PSObject.Properties['AfterState'] -and @($Entry.AfterState | Where-Object { $_ }).Count)) {
        Assert-Wtp18RollbackWithoutPostImage -Entry $Entry
    } else {
        if ($Entry.Type -eq "dns") { Assert-WtpDnsSnapshots $Entry.BeforeState $Entry.AfterState }
        $post=@($Entry.AfterState)
        if ($post.Count -ne @($Entry.BeforeState).Count) { throw 'rollback_conflict' }
        $i=0
        foreach ($before in @($Entry.BeforeState)) {
            $after=$post[$i++]
            foreach ($key in @('Path','Name','TaskPath','TaskName','Scope')) {
                if ($before.PSObject.Properties[$key] -and [string]$before.$key -ne [string]$after.$key) { throw 'rollback_conflict' }
            }
            $probe=[pscustomobject]@{Type=$Entry.Type;BeforeState=@($after);AfterState=@()}
            # AUDIT: A01 - the drift check compares only the fields this action changed (Test-Wtp18ServiceStatusInScope).
            if ($Entry.PSObject.Properties['DesiredState']) { $probe | Add-Member -NotePropertyName DesiredState -NotePropertyValue $Entry.DesiredState }
            if (!(Test-Wtp18RollbackEntryVerified -Entry $probe).Verified) {
                $probe.BeforeState=@($before)
                if (!(Test-Wtp18RollbackEntryVerified -Entry $probe).Verified) { throw 'rollback_conflict' }
            }
        }
    }
    switch (([string]$Entry.Type).ToLowerInvariant()) {
        'registry' { Restore-Wtp18RegistryEntry -Entry $Entry }
        'service' { Restore-Wtp18ServiceEntry -Entry $Entry }
        'scheduledtask' { Restore-Wtp18ScheduledTaskEntry -Entry $Entry }
        'dns' { Restore-Wtp18DnsEntry -Entry $Entry }
        'power' { Restore-Wtp18PowerEntry -Entry $Entry }
        default { throw ('rollback not supported for action type: ' + [string]$Entry.Type) }
    }
}

function Assert-Wtp18SessionId {
    param([Parameter(Mandatory=$true)][string]$SessionId)
    if ($SessionId -notmatch '^(?!\.{1,2}$)[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$') {
        throw ('invalid recovery session id: ' + $SessionId)
    }
    return $SessionId
}

function Get-Wtp18RecoverySession {
    param([string]$ProjectRoot = '', [Parameter(Mandatory=$true)][string]$SessionId,[string]$ReadRoot)
    $SessionId = Assert-Wtp18SessionId -SessionId $SessionId
    $runsRoot = if ($ReadRoot) { $ReadRoot } else { Get-Wtp18RunsRoot -ProjectRoot $ProjectRoot }
    if (-not (Test-Path -LiteralPath $runsRoot -PathType Container)) {
        throw ('recovery store was not found for session: ' + $SessionId)
    }
    if (!$ReadRoot -and (Test-Wtp18Administrator)) {
        $runsRoot = Protect-Wtp18StateDirectory -Path $runsRoot
    }
    $sessionPath = Join-Path $runsRoot $SessionId
    if (-not (Test-Path -LiteralPath $sessionPath -PathType Container)) {
        throw ('recovery session not found: ' + $SessionId)
    }
    if (!$ReadRoot -and (Test-Wtp18Administrator)) {
        $sessionPath = Protect-Wtp18StateDirectory -Path $sessionPath
    }
    $manifestPath = Join-Path $sessionPath 'manifest.json'
    $journalPath = Join-Path $sessionPath 'journal.json'
    $manifest = if (Test-Path -LiteralPath $manifestPath) { Read-Wtp18Json -Path $manifestPath } else { $null }
    $journal = if (Test-Path -LiteralPath $journalPath) { Read-Wtp18Json -Path $journalPath } else { $null }
    return [pscustomobject]@{ SessionId=$SessionId; Path=$sessionPath; ManifestPath=$manifestPath; JournalPath=$journalPath; Manifest=$manifest; Journal=$journal }
}


function Assert-Wtp18RollbackHkcuContext {
    param(
        [string]$ProjectRoot = '',
        [Parameter(Mandatory=$true)]$Journal,
        [Parameter(Mandatory=$true)]$Entries
    )

    $hkcus = New-Object System.Collections.Generic.List[string]
    foreach ($entry in @($Entries)) {
        $action = Get-Wtp18ActionById -ProjectRoot $ProjectRoot -ActionId ([string]$entry.ActionId)
        foreach ($target in @($action.targets)) {
            $path = if ($target.PSObject.Properties['path']) { [string]$target.path } else { '' }
            if ($path -imatch '^(HKCU:|Registry::HKEY_CURRENT_USER\\)') {
                [void]$hkcus.Add([string]$action.id)
                break
            }
        }
    }
    if ($hkcus.Count -eq 0) { return }

    if (-not $Journal.PSObject.Properties['UserSid'] -or [string]::IsNullOrWhiteSpace([string]$Journal.UserSid)) {
        throw 'HKCU rollback blocked: the journal does not contain the original user SID. Use manual, user-specific recovery for this legacy session.'
    }
    $savedSid = [string]$Journal.UserSid
    $parsedSavedSid = $null
    try { $parsedSavedSid = [System.Security.Principal.SecurityIdentifier]::new($savedSid) }
    catch { throw ('HKCU rollback blocked: the saved user SID is invalid: ' + $savedSid) }

    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    if ($null -eq $identity -or $null -eq $identity.User) {
        throw 'HKCU rollback blocked: the current Windows identity SID is unavailable.'
    }
    $currentSid = [string]$identity.User.Value
    if ($currentSid -cne $savedSid) {
        throw ('HKCU rollback blocked: this session belongs to SID ' + $savedSid + ', but the current elevated account is ' + $currentSid + '.')
    }
    if ($currentSid -in @('S-1-5-18','S-1-5-19','S-1-5-20')) {
        throw ('HKCU rollback blocked under Windows service account SID: ' + $currentSid)
    }

    $explorers = @(Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop)
    if ($explorers.Count -eq 0) {
        throw 'HKCU rollback blocked: no interactive Explorer session was detected for the journal owner.'
    }
    $ownerSids = New-Object System.Collections.Generic.List[string]
    foreach ($process in $explorers) {
        try {
            $owner = Invoke-CimMethod -OperationTimeoutSec 30 -InputObject $process -MethodName GetOwnerSid -ErrorAction Stop
            if ($owner -and $owner.PSObject.Properties['Sid'] -and -not [string]::IsNullOrWhiteSpace([string]$owner.Sid)) {
                [void]$ownerSids.Add([string]$owner.Sid)
            }
        } catch {
            # Fail closed below unless one independently verified Explorer SID matches.
        }
    }
    if ($ownerSids -notcontains $savedSid) {
        throw ('HKCU rollback blocked: the original session owner does not own a verified interactive Explorer session. HKCU actions: ' + (($hkcus | Select-Object -Unique) -join ', '))
    }
}

function Invoke-Wtp18Rollback {
    param(
        [string]$ProjectRoot = '',
        [Parameter(Mandatory=$true)][string]$SessionId,
        [string]$ActionId = '',
        [switch]$Execute,
        [switch]$Force
    )
    if (-not $Execute) { throw 'Invoke-Wtp18Rollback requires -Execute. Review the journal before rollback.' }
    Assert-Wtp18Administrator -Operation 'WinTunePro v18 Rollback'
    $operationMutex = Enter-Wtp18ExclusiveMutation -Operation 'Rollback'
    try {
    $session = Get-Wtp18RecoverySession -ProjectRoot $ProjectRoot -SessionId $SessionId
    if ($null -eq $session.Journal) { throw ('journal not found for session: ' + $SessionId) }
    if (-not $session.Journal.PSObject.Properties['SessionId'] -or [string]$session.Journal.SessionId -cne $SessionId) {
        throw ('journal SessionId does not match the requested session: ' + $SessionId)
    }
    $entries = @($session.Journal.Entries)
    if (-not [string]::IsNullOrWhiteSpace($ActionId)) {
        $entries = @($entries | Where-Object { ([string]$_.ActionId) -eq $ActionId })
        if ($entries.Count -eq 0) { throw ('action not found in recovery journal: ' + $ActionId) }
    }
    $entries = @($entries | Where-Object { Test-Wtp18EntryRollbackable -Entry $_ -IncludeRolledBack:$Force })
    if ($entries.Count -gt 0) {
        Assert-Wtp18RollbackHkcuContext -ProjectRoot $ProjectRoot -Journal $session.Journal -Entries $entries
    }
    $entries = @($entries | Sort-Object StartedAt -Descending)
    if ($entries.Count -eq 0) {
        return [pscustomobject]@{ ActionId=$ActionId; Status='AlreadyRolledBack'; Error=$null }
    }
    $results = New-Object System.Collections.Generic.List[object]
    foreach ($entry in $entries) {
        try {
            $action = Get-Wtp18ActionById -ProjectRoot $ProjectRoot -ActionId ([string]$entry.ActionId)
            Assert-Wtp18RollbackEntryTrusted -Entry $entry -Action $action -SessionId $SessionId
            Invoke-Wtp18RollbackEntry -Entry $entry
            $rollbackVerification = Test-Wtp18RollbackEntryVerified -Entry $entry
            if (-not $rollbackVerification.Verified) {
                throw ('rollback read-back verification failed: ' + ($rollbackVerification.Errors -join '; '))
            }
            Set-Wtp18ObjectNoteProperty -InputObject $entry -Name 'RollbackStatus' -Value 'RolledBack'
            Set-Wtp18ObjectNoteProperty -InputObject $entry -Name 'RollbackAt' -Value (Get-Date).ToString('o')
            Set-Wtp18ObjectNoteProperty -InputObject $entry -Name 'RollbackError' -Value $null
            Set-Wtp18JournalEntry -JournalPath $session.JournalPath -Entry $entry | Out-Null
            [void]$results.Add([pscustomobject]@{ ActionId=$entry.ActionId; Status='RolledBack'; Error=$null })
        } catch {
            try {
                Set-Wtp18ObjectNoteProperty -InputObject $entry -Name 'RollbackStatus' -Value 'RollbackFailed'
                Set-Wtp18ObjectNoteProperty -InputObject $entry -Name 'RollbackAt' -Value (Get-Date).ToString('o')
                Set-Wtp18ObjectNoteProperty -InputObject $entry -Name 'RollbackError' -Value $_.Exception.Message
                Set-Wtp18JournalEntry -JournalPath $session.JournalPath -Entry $entry | Out-Null
            } catch {
                # Do not let journal decoration failure abort the remaining rollback entries.
            }
            [void]$results.Add([pscustomobject]@{ ActionId=$entry.ActionId; Status='RollbackFailed'; Error=$_.Exception.Message })
        }
    }
    $manifestPath = Join-Path $session.Path 'manifest.json'
    if (Test-Path -LiteralPath $manifestPath) {
        $manifest = Read-Wtp18Json -Path $manifestPath
        $profile = if ($manifest.PSObject.Properties['Profile']) { [string]$manifest.Profile } else { '' }
        $scanPath = if ($manifest.PSObject.Properties['ScanPath']) { [string]$manifest.ScanPath } else { '' }
        $planPath = if ($manifest.PSObject.Properties['PlanPath']) { [string]$manifest.PlanPath } else { '' }
        $afterScanPath = if ($manifest.PSObject.Properties['AfterScanPath']) { [string]$manifest.AfterScanPath } else { '' }
        $diffPath = if ($manifest.PSObject.Properties['DiffPath']) { [string]$manifest.DiffPath } else { '' }
        New-Wtp18Manifest -SessionId $SessionId -Profile $profile -ScanPath $scanPath -PlanPath $planPath -JournalPath $session.JournalPath -AfterScanPath $afterScanPath -DiffPath $diffPath -OutputPath $manifestPath -PreviewOnly $false | Out-Null
    }
    return @($results.ToArray())
    } finally {
        Exit-Wtp18ExclusiveMutation -Mutex $operationMutex
    }
}

function Get-Wtp18RecoverySessions {
    # AUDIT: P0-06 - a history read can choose a local root without changing process environment.
    param([string]$ProjectRoot = '',[string]$ReadRoot)
    $runsRoot = if ($ReadRoot) { $ReadRoot } else { Get-Wtp18RunsRoot -ProjectRoot $ProjectRoot }
    if (-not (Test-Path -LiteralPath $runsRoot)) { return @() }
    if (!$ReadRoot -and (Test-Wtp18Administrator)) {
        $runsRoot = Protect-Wtp18StateDirectory -Path $runsRoot
    }
    $sessions = New-Object System.Collections.Generic.List[object]
    foreach ($dir in @(Get-ChildItem -LiteralPath $runsRoot -Directory -ErrorAction SilentlyContinue)) {
        $manifestPath = Join-Path $dir.FullName 'manifest.json'
        $journalPath = Join-Path $dir.FullName 'journal.json'
        $damaged = $false
        $profile = ''
        $previewOnly = $null
        $summary = $null
        $rollbackableCount = 0
        $createdAt = $dir.LastWriteTimeUtc.ToString('o')
        $createdSort = [long]$dir.LastWriteTimeUtc.Ticks
        if (Test-Path -LiteralPath $manifestPath) {
            try {
                $manifest = Read-Wtp18Json -Path $manifestPath
                if ($manifest.PSObject.Properties['Profile']) { $profile = [string]$manifest.Profile }
                if ($manifest.PSObject.Properties['PreviewOnly']) { $previewOnly = [bool]$manifest.PreviewOnly }
                if ($manifest.PSObject.Properties['CreatedAt'] -and -not [string]::IsNullOrWhiteSpace([string]$manifest.CreatedAt)) {
                    try {
                        $manifestCreated = [DateTimeOffset]::Parse([string]$manifest.CreatedAt, [System.Globalization.CultureInfo]::InvariantCulture)
                        $createdAt = $manifestCreated.ToString('o')
                        $createdSort = [long]$manifestCreated.UtcDateTime.Ticks
                    } catch { $null = $_ }
                }
            } catch { $damaged = $true }
        }
        if (Test-Path -LiteralPath $journalPath) {
            try {
                $journal = Read-Wtp18Json -Path $journalPath
                $summary = $journal.Summary
                $rollbackableCount = @($journal.Entries | Where-Object { Test-Wtp18EntryRollbackable -Entry $_ }).Count
            } catch {
                $damaged = $true
                $summary = $null
                $rollbackableCount = 0
            }
        }
        [void]$sessions.Add([pscustomobject]@{
            SessionId=$dir.Name
            Path=$dir.FullName
            Damaged=$damaged
            Profile=$profile
            PreviewOnly=$previewOnly
            HasManifest=(Test-Path -LiteralPath $manifestPath)
            ManifestPath=$manifestPath
            HasJournal=(Test-Path -LiteralPath $journalPath)
            JournalPath=$journalPath
            RollbackableCount=$rollbackableCount
            Summary=$summary
            CreatedAt=$createdAt
            CreatedSort=$createdSort
        })
    }
    return @(
        $sessions.ToArray() |
            Sort-Object -Property @(
                @{ Expression = { [long]$_.CreatedSort }; Descending = $true },
                @{ Expression = { [string]$_.SessionId }; Descending = $true }
            )
    )
}
