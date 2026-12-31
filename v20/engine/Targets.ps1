# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: current and desired state of an action, applying one action, verification.
function Get-Wtp18ActionState {
    param([Parameter(Mandatory=$true)]$Action)
    $states = New-Object System.Collections.Generic.List[object]
    $type = ([string]$Action.type).ToLowerInvariant()
    foreach ($target in @($Action.targets)) {
        switch ($type) {
            'registry' { [void]$states.Add((Get-Wtp18RegistryTargetState -Target $target)) }
            'service' { [void]$states.Add((Get-Wtp18ServiceTargetState -Target $target)) }
            'scheduledtask' { [void]$states.Add((Get-Wtp18ScheduledTaskTargetState -Target $target)) }
            'dns' { [void]$states.Add((Get-Wtp18DnsTargetState -Target $target)) }
            'power' { [void]$states.Add((Get-Wtp18PowerTargetState -Target $target)) }
            default { [void]$states.Add([pscustomobject]@{ UnsupportedType=[string]$Action.type; Error='state capture is not supported for this action type by the v18 engine' }) }
        }
    }
    return @($states.ToArray())
}

function Assert-Wtp18StateCapture {
    param(
        [Parameter(Mandatory=$true)]$State,
        [Parameter(Mandatory=$true)][string]$ActionId
    )

    $errors = New-Object System.Collections.Generic.List[string]
    $index = 0
    foreach ($item in @($State)) {
        $index++
        if ($null -eq $item) {
            [void]$errors.Add('target ' + $index + ': state reader returned null')
            continue
        }

        if ($item.PSObject.Properties['ReadSucceeded'] -and -not [bool]$item.ReadSucceeded) {
            $message = if ($item.PSObject.Properties['Error']) { [string]$item.Error } else { 'read failed' }
            [void]$errors.Add('target ' + $index + ': ' + $message)
            continue
        }

        if ($item.PSObject.Properties['Error'] -and -not [string]::IsNullOrWhiteSpace([string]$item.Error)) {
            [void]$errors.Add('target ' + $index + ': ' + [string]$item.Error)
        }
    }

    if ($errors.Count -gt 0) {
        throw ('state capture failed for action "' + $ActionId + '"; mutation was not started: ' + ($errors -join '; '))
    }
}

function Get-Wtp18DesiredState {
    param([Parameter(Mandatory=$true)]$Action)
    $desired = New-Object System.Collections.Generic.List[object]
    $type = ([string]$Action.type).ToLowerInvariant()
    foreach ($target in @($Action.targets)) {
        switch ($type) {
            'registry' {
                $desiredValue = if ($target.PSObject.Properties['desired']) { $target.desired } else { $null }
                $valueType = if ($target.PSObject.Properties['valueType']) { [string]$target.valueType } else { 'String' }
                [void]$desired.Add([pscustomobject]@{ Path=[string]$target.path; Name=[string]$target.name; Desired=$desiredValue; ValueType=$valueType })
            }
            'service' {
                $dst = if ($target.PSObject.Properties['desiredStartType']) { [string]$target.desiredStartType } else { $null }
                $dss = if ($target.PSObject.Properties['desiredStatus']) { [string]$target.desiredStatus } else { $null }
                [void]$desired.Add([pscustomobject]@{ Name=[string]$target.name; DesiredStartType=$dst; DesiredStatus=$dss })
            }
            'scheduledtask' {
                $state = if ($target.PSObject.Properties['desiredState']) { [string]$target.desiredState } else { $null }
                [void]$desired.Add([pscustomobject]@{ TaskPath=[string]$target.taskPath; TaskName=[string]$target.taskName; DesiredState=$state })
            }
            'dns' {
                [void]$desired.Add([pscustomobject]@{ Scope=[string]$target.scope; Provider=[string]$target.provider; ServerAddresses=@($target.serverAddresses) })
            }
            'power' {
                [void]$desired.Add([pscustomobject]@{ Scheme=[string]$target.scheme; Strategy='SessionClone' })
            }
            default {
                [void]$desired.Add([pscustomobject]@{ UnsupportedType=[string]$Action.type; Error='desired state is not supported for this action type by the v18 engine' })
            }
        }
    }
    return @($desired.ToArray())
}

function Set-Wtp18RegistryTarget {
    param([Parameter(Mandatory=$true)]$Target)
    $path = [string]$Target.path
    $name = [string]$Target.name
    $desired = $Target.desired
    $valueType = if ($Target.PSObject.Properties['valueType']) { [string]$Target.valueType } else { 'String' }
    if ([string]::IsNullOrWhiteSpace($path) -or [string]::IsNullOrWhiteSpace($name)) { throw 'registry target requires path and name' }
    if (-not (Test-Path -LiteralPath $path)) { New-Item -Path $path -Force -ErrorAction Stop | Out-Null }
    # New-ItemProperty -Force updates an existing value and enforces the requested
    # registry type. Set-ItemProperty changes data but can preserve an incompatible type.
    New-ItemProperty -LiteralPath $path -Name $name -Value $desired -PropertyType $valueType -Force -ErrorAction Stop | Out-Null
}

function Set-Wtp18ServiceTarget {
    param([Parameter(Mandatory=$true)]$Target)
    $name = [string]$Target.name
    if ([string]::IsNullOrWhiteSpace($name)) { throw 'service target requires name' }
    if ($Target.PSObject.Properties['desiredStartType'] -and -not [string]::IsNullOrWhiteSpace([string]$Target.desiredStartType)) {
        Set-Service -Name $name -StartupType ([string]$Target.desiredStartType) -ErrorAction Stop
    }
    if ($Target.PSObject.Properties['desiredStatus'] -and -not [string]::IsNullOrWhiteSpace([string]$Target.desiredStatus)) {
        $desiredStatus = ([string]$Target.desiredStatus).ToLowerInvariant()
        if ($desiredStatus -eq 'stopped') {
            $svc = Get-Service -Name $name -ErrorAction Stop
            if ($svc.Status -ne 'Stopped') { Stop-Service -Name $name -Force -ErrorAction Stop }
        } elseif ($desiredStatus -eq 'running') {
            $svc = Get-Service -Name $name -ErrorAction Stop
            if ($svc.Status -ne 'Running') { Start-Service -Name $name -ErrorAction Stop }
        }
    }
}

function Set-Wtp18ScheduledTaskTarget {
    param([Parameter(Mandatory=$true)]$Target)

    $taskPath = if ($Target.PSObject.Properties['taskPath']) { [string]$Target.taskPath } else { '\' }
    $taskName = if ($Target.PSObject.Properties['taskName']) { [string]$Target.taskName } else { '' }
    $desiredState = if ($Target.PSObject.Properties['desiredState']) { ([string]$Target.desiredState).ToLowerInvariant() } else { '' }
    if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { throw 'ScheduledTasks module is not available' }

    $current = Get-Wtp18ScheduledTaskTargetState -Target $Target
    if ($current.PSObject.Properties['ReadSucceeded'] -and -not [bool]$current.ReadSucceeded) {
        throw ('scheduled task state could not be read: ' + [string]$current.Error)
    }
    if ($current.Error) { throw ('scheduled task state could not be read: ' + [string]$current.Error) }

    if (-not [bool]$current.Exists) {
        if ($desiredState -eq 'disabled') { return }
        throw ('scheduled task does not exist: ' + $taskPath + $taskName)
    }

    if ($desiredState -eq 'disabled') {
        Disable-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction Stop | Out-Null
    } elseif ($desiredState -eq 'enabled') {
        Enable-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction Stop | Out-Null
    } else {
        throw ('unsupported scheduled task desiredState: ' + $desiredState)
    }
}

function Invoke-Wtp18ApplyAction {
    param(
        [Parameter(Mandatory=$true)]$Action,
        $BeforeState = $null,
        $JournalEntry = $null,
        [string]$JournalPath = ''
    )
    $type = ([string]$Action.type).ToLowerInvariant()
    switch ($type) {
        'registry' { foreach ($target in @($Action.targets)) { Set-Wtp18RegistryTarget -Target $target } }
        'service' { foreach ($target in @($Action.targets)) { Set-Wtp18ServiceTarget -Target $target } }
        'scheduledtask' { foreach ($target in @($Action.targets)) { Set-Wtp18ScheduledTaskTarget -Target $target } }
        'dns' {
            $dnsBefore = @($BeforeState)
            if ($dnsBefore.Count -eq 0) {
                $dnsBefore = @(Get-Wtp18ActionState -Action $Action)
                Assert-Wtp18StateCapture -State $dnsBefore -ActionId ([string]$Action.id)
            }
            $compensationEntry = [pscustomobject]@{ BeforeState=@($dnsBefore) }
            $mutationState = @{ Started = $false }
            try {
                # Validate every captured adapter before the first provider call.
                if ($dnsBefore.Count -ne @($Action.targets).Count) { throw 'DNS backup/target count mismatch.' }
                foreach ($snapshot in $dnsBefore) {
                    foreach ($adapter in @($snapshot.Adapters)) {
                        if ([string]$adapter.AssignmentMode -notin @('Automatic','Static')) {
                            throw 'DNS change blocked before mutation: mixed or unknown assignment mode.'
                        }
                    }
                }
                $targetIndex = 0
                foreach ($target in @($Action.targets)) {
                    Set-Wtp18DnsTarget -Target $target -MutationState $mutationState -ExpectedState $dnsBefore[$targetIndex]
                    $targetIndex++
                }
            } catch {
                if (-not $mutationState.Started) {
                    $failure = [System.InvalidOperationException]::new('DNS change blocked before mutation: ' + $_.Exception.Message)
                    $failure.Data['Wtp18NoMutation'] = $true
                    throw $failure
                }
                $applyError = $_.Exception.Message
                $rollbackErrors = New-Object System.Collections.Generic.List[string]
                try { Restore-Wtp18DnsEntry -Entry $compensationEntry }
                catch { [void]$rollbackErrors.Add($_.Exception.Message) }

                try {
                    $rollbackVerification = Test-Wtp18DnsRollbackVerified -Entry $compensationEntry
                    foreach ($rollbackError in @($rollbackVerification.Errors)) {
                        [void]$rollbackErrors.Add([string]$rollbackError)
                    }
                } catch {
                    [void]$rollbackErrors.Add('DNS compensating rollback verification failed: ' + $_.Exception.Message)
                }

                $rollbackVerified = ($rollbackErrors.Count -eq 0)
                $message = if ($rollbackVerified) {
                    'DNS apply failed: ' + $applyError + '; compensating rollback was verified; no DNS mutation was retained.'
                } else {
                    'DNS apply failed: ' + $applyError + '; compensating rollback was incomplete: ' + ($rollbackErrors -join '; ')
                }
                $failure = [System.InvalidOperationException]::new($message)
                $failure.Data['Wtp18DnsRollbackAttempted'] = $true
                $failure.Data['Wtp18DnsRollbackVerified'] = $rollbackVerified
                throw $failure
            }
        }
        'power' { foreach ($target in @($Action.targets)) { Set-Wtp18PowerTarget -Target $target -JournalEntry $JournalEntry -JournalPath $JournalPath } }
        default { throw ('action type not supported by the v18 executor: ' + [string]$Action.type) }
    }
}

function Test-Wtp18ActionVerified {
    param([Parameter(Mandatory=$true)]$Action)

    $errors = New-Object System.Collections.Generic.List[string]
    $type = ([string]$Action.type).ToLowerInvariant()
    if (-not $Action.PSObject.Properties['verify'] -or @($Action.verify).Count -eq 0) {
        $afterState = Get-Wtp18ActionState -Action $Action
        try { Assert-Wtp18StateCapture -State $afterState -ActionId ([string]$Action.id) }
        catch { [void]$errors.Add($_.Exception.Message) }
        if (@('registry','service','scheduledtask','dns','power') -contains $type) {
            [void]$errors.Add('guarded action cannot be verified because its verify definition is missing or empty')
        }
        return [pscustomobject]@{ Verified=$false; Errors=@($errors.ToArray()); AfterState=$afterState }
    }

    foreach ($verify in @($Action.verify)) {
        switch ($type) {
            'registry' {
                $state = Get-Wtp18RegistryTargetState -Target ([pscustomobject]@{ path=$verify.path; name=$verify.name })
                if ($state.Error -or ($state.PSObject.Properties['ReadSucceeded'] -and -not [bool]$state.ReadSucceeded)) {
                    [void]$errors.Add('registry verification read failed: ' + [string]$state.Error)
                    continue
                }
                $expected = if ($verify.PSObject.Properties['equals']) { $verify.equals } else { $null }
                if (-not $state.Exists) {
                    [void]$errors.Add('registry value missing: ' + [string]$verify.path + '\' + [string]$verify.name)
                } else {
                    if (-not (Test-Wtp18ValueEquals -Actual $state.Value -Expected $expected)) {
                        [void]$errors.Add('registry value mismatch: ' + [string]$verify.path + '\' + [string]$verify.name)
                    }
                    $targetDefinition = @($Action.targets | Where-Object {
                        ([string]$_.path -eq [string]$verify.path) -and ([string]$_.name -eq [string]$verify.name)
                    } | Select-Object -First 1)
                    if ($targetDefinition.Count -gt 0 -and $targetDefinition[0].PSObject.Properties['valueType']) {
                        $expectedType = [string]$targetDefinition[0].valueType
                        if ([string]$state.ValueType -ne $expectedType) {
                            [void]$errors.Add('registry value type mismatch: ' + [string]$verify.path + '\' + [string]$verify.name + ' expected=' + $expectedType + ' actual=' + [string]$state.ValueType)
                        }
                    }
                }
            }
            'service' {
                $state = Get-Wtp18ServiceTargetState -Target ([pscustomobject]@{ name=$verify.name })
                if ($state.Error -or ($state.PSObject.Properties['ReadSucceeded'] -and -not [bool]$state.ReadSucceeded)) {
                    [void]$errors.Add('service verification read failed: ' + [string]$state.Error)
                    continue
                }
                if (-not $state.Exists) {
                    [void]$errors.Add('service missing: ' + [string]$verify.name)
                    continue
                }
                if ($verify.PSObject.Properties['startType']) {
                    $expectedMode = ConvertTo-Wtp18ServiceStartMode -StartupType ([string]$verify.startType)
                    if ([string]$state.StartMode -ne [string]$expectedMode) { [void]$errors.Add('service start type mismatch: ' + [string]$verify.name) }
                }
                if ($verify.PSObject.Properties['status']) {
                    if (([string]$state.State) -ne ([string]$verify.status)) { [void]$errors.Add('service status mismatch: ' + [string]$verify.name) }
                }
            }
            'scheduledtask' {
                $state = Get-Wtp18ScheduledTaskTargetState -Target ([pscustomobject]@{ taskPath=$verify.taskPath; taskName=$verify.taskName })
                if ($state.Error -or ($state.PSObject.Properties['ReadSucceeded'] -and -not [bool]$state.ReadSucceeded)) {
                    [void]$errors.Add('scheduled task verification read failed: ' + [string]$state.Error)
                    continue
                }
                $expected = if ($verify.PSObject.Properties['state']) { ([string]$verify.state).ToLowerInvariant() } else { '' }
                if (-not $state.Exists) {
                    if ($expected -ne 'disabled') {
                        [void]$errors.Add('scheduled task missing: ' + [string]$verify.taskPath + [string]$verify.taskName)
                    }
                } else {
                    if ($expected -eq 'disabled' -and ([string]$state.State) -ne 'Disabled') { [void]$errors.Add('scheduled task not disabled: ' + [string]$verify.taskName) }
                    if ($expected -eq 'enabled' -and ([string]$state.State) -eq 'Disabled') { [void]$errors.Add('scheduled task not enabled: ' + [string]$verify.taskName) }
                }
            }
            'dns' {
                $dnsVerification = Test-Wtp18DnsTargetVerified -Verify $verify
                foreach ($dnsError in @($dnsVerification.Errors)) { [void]$errors.Add([string]$dnsError) }
            }
            'power' {
                $powerVerification = Test-Wtp18PowerTargetVerified -Verify $verify
                foreach ($powerError in @($powerVerification.Errors)) { [void]$errors.Add([string]$powerError) }
            }
            default {
                [void]$errors.Add('verify not supported for action type: ' + [string]$Action.type)
            }
        }
    }

    $after = Get-Wtp18ActionState -Action $Action
    try { Assert-Wtp18StateCapture -State $after -ActionId ([string]$Action.id) }
    catch { [void]$errors.Add($_.Exception.Message) }
    return [pscustomobject]@{ Verified=($errors.Count -eq 0); Errors=@($errors.ToArray()); AfterState=$after }
}
