# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: reading registry, service, task and DNS targets; setting DNS.
function ConvertTo-Wtp18ServiceStartupType {
    param([string]$StartMode)
    switch (($StartMode + '').ToLowerInvariant()) {
        'auto' { return 'Automatic' }
        'automatic' { return 'Automatic' }
        'manual' { return 'Manual' }
        'disabled' { return 'Disabled' }
        default { return $StartMode }
    }
}

function ConvertTo-Wtp18ServiceStartMode {
    param([string]$StartupType)
    switch (($StartupType + '').ToLowerInvariant()) {
        'automatic' { return 'Auto' }
        'auto' { return 'Auto' }
        'manual' { return 'Manual' }
        'disabled' { return 'Disabled' }
        default { return $StartupType }
    }
}

function Test-Wtp18ValueEquals {
    param($Actual, $Expected)
    if ($null -eq $Actual -and $null -eq $Expected) { return $true }
    if ($null -eq $Actual -or $null -eq $Expected) { return $false }
    try {
        $a = [double]$Actual
        $e = [double]$Expected
        return ([math]::Abs($a - $e) -lt 0.00001)
    } catch {
        return (([string]$Actual) -eq ([string]$Expected))
    }
}

function Get-Wtp18RegistryTargetState {
    param([Parameter(Mandatory=$true)]$Target)

    $path = if ($Target.PSObject.Properties['path']) { [string]$Target.path } else { '' }
    $name = if ($Target.PSObject.Properties['name']) { [string]$Target.name } else { '' }
    if ([string]::IsNullOrWhiteSpace($path) -or [string]::IsNullOrWhiteSpace($name)) {
        return [pscustomobject]@{
            Path=$path; Name=$name; PathExists=$false; Exists=$false; Value=$null
            ValueType=$null; ValueTypeUnknown=$false; ReadSucceeded=$false
            Error='registry state capture requires a non-empty path and value name'
        }
    }

    try {
        $pathExists = Test-Path -LiteralPath $path -ErrorAction Stop
        if (-not $pathExists) {
            return [pscustomobject]@{
                Path=$path; Name=$name; PathExists=$false; Exists=$false; Value=$null
                ValueType=$null; ValueTypeUnknown=$false; ReadSucceeded=$true; Error=$null
            }
        }

        $key = Get-Item -LiteralPath $path -ErrorAction Stop
        $valueNames = @($key.GetValueNames())
        if ($valueNames -notcontains $name) {
            return [pscustomobject]@{
                Path=$path; Name=$name; PathExists=$true; Exists=$false; Value=$null
                ValueType=$null; ValueTypeUnknown=$false; ReadSucceeded=$true; Error=$null
            }
        }

        $value = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $kind = [string]$key.GetValueKind($name)
        if ([string]::IsNullOrWhiteSpace($kind)) {
            throw 'registry value exists but its value type could not be detected'
        }

        return [pscustomobject]@{
            Path=$path; Name=$name; PathExists=$true; Exists=$true; Value=$value
            ValueType=$kind; ValueTypeUnknown=$false; ReadSucceeded=$true; Error=$null
        }
    } catch {
        return [pscustomobject]@{
            Path=$path; Name=$name; PathExists=$false; Exists=$false; Value=$null
            ValueType=$null; ValueTypeUnknown=$true; ReadSucceeded=$false
            Error=$_.Exception.Message
        }
    }
}

function Get-Wtp18ServiceTargetState {
    param([Parameter(Mandatory=$true)]$Target)

    $name = if ($Target.PSObject.Properties['name']) { [string]$Target.name } else { '' }
    if ([string]::IsNullOrWhiteSpace($name)) {
        return [pscustomobject]@{
            Name=$name; Exists=$false; StartMode=$null; StartupType=$null
            DelayedAutoStartExists=$false; DelayedAutoStartValue=$null
            State=$null; Status=$null; ReadSucceeded=$false
            Error='service state capture requires a non-empty service name'
        }
    }

    $escaped = $name -replace "'", "''"
    try {
        $svc = @(Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_Service -Filter ("Name='" + $escaped + "'") -ErrorAction Stop | Select-Object -First 1)
        if ($svc.Count -eq 0) {
            return [pscustomobject]@{
                Name=$name; Exists=$false; StartMode=$null; StartupType=$null
                DelayedAutoStartExists=$false; DelayedAutoStartValue=$null
                State=$null; Status=$null; ReadSucceeded=$true; Error=$null
            }
        }

        $state = [string]$svc[0].State
        if ($state -notin @('Running','Stopped')) {
            throw ('service is in a transient/unsupported state that cannot be rolled back exactly: ' + $state)
        }

        $serviceKeyPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\' + $name
        $serviceKey = Get-Item -LiteralPath $serviceKeyPath -ErrorAction Stop
        $delayedExists = @($serviceKey.GetValueNames()) -contains 'DelayedAutoStart'
        $delayedValue = $null
        if ($delayedExists) {
            $rawDelayed = $serviceKey.GetValue('DelayedAutoStart', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($null -eq $rawDelayed) { throw 'DelayedAutoStart exists but could not be read' }
            $delayedValue = [int]$rawDelayed
        }

        return [pscustomobject]@{
            Name=$name; Exists=$true; StartMode=[string]$svc[0].StartMode
            StartupType=(ConvertTo-Wtp18ServiceStartupType -StartMode ([string]$svc[0].StartMode))
            DelayedAutoStartExists=[bool]$delayedExists; DelayedAutoStartValue=$delayedValue
            State=$state; Status=[string]$svc[0].Status
            ReadSucceeded=$true; Error=$null
        }
    } catch {
        return [pscustomobject]@{
            Name=$name; Exists=$false; StartMode=$null; StartupType=$null
            DelayedAutoStartExists=$false; DelayedAutoStartValue=$null
            State=$null; Status=$null; ReadSucceeded=$false
            Error=$_.Exception.Message
        }
    }
}

function Get-Wtp18ScheduledTaskTargetState {
    param([Parameter(Mandatory=$true)]$Target)

    $taskPath = if ($Target.PSObject.Properties['taskPath']) { [string]$Target.taskPath } else { '\' }
    $taskName = if ($Target.PSObject.Properties['taskName']) { [string]$Target.taskName } else { '' }
    if ([string]::IsNullOrWhiteSpace($taskName)) {
        return [pscustomobject]@{
            TaskPath=$taskPath; TaskName=$taskName; Exists=$false; State=$null
            Enabled=$null; ReadSucceeded=$false
            Error='scheduled task state capture requires a non-empty task name'
        }
    }

    try {
        if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) {
            throw 'Get-ScheduledTask is not available'
        }

        # Query the exact identity. A missing task has a stable cmdletization
        # error id; every other provider/access error remains a failed read.
        $task = @(Get-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction Stop | Select-Object -First 1)

        if ($task.Count -eq 0) {
            return [pscustomobject]@{
                TaskPath=$taskPath; TaskName=$taskName; Exists=$false; State=$null
                Enabled=$null; ReadSucceeded=$true; Error=$null
            }
        }

        $enabled = ([string]$task[0].State -ne 'Disabled')
        return [pscustomobject]@{
            TaskPath=[string]$task[0].TaskPath; TaskName=[string]$task[0].TaskName
            Exists=$true; State=[string]$task[0].State; Enabled=[bool]$enabled
            ReadSucceeded=$true; Error=$null
        }
    } catch {
        if (([string]$_.FullyQualifiedErrorId) -like 'CmdletizationQuery_NotFound*') {
            return [pscustomobject]@{
                TaskPath=$taskPath; TaskName=$taskName; Exists=$false; State=$null
                Enabled=$null; ReadSucceeded=$true; Error=$null
            }
        }
        return [pscustomobject]@{
            TaskPath=$taskPath; TaskName=$taskName; Exists=$false; State=$null
            Enabled=$null; ReadSucceeded=$false; Error=$_.Exception.Message
        }
    }
}

function ConvertTo-Wtp18NormalizedDnsList {
    param($Addresses)
    $result = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($address in @($Addresses)) {
        if ([string]::IsNullOrWhiteSpace([string]$address)) { continue }
        $parsed = $null
        if (-not [System.Net.IPAddress]::TryParse(([string]$address).Trim(), [ref]$parsed)) {
            throw ('invalid DNS server address: ' + [string]$address)
        }
        $normalized = $parsed.ToString()
        if ($seen.Add($normalized)) { [void]$result.Add($normalized) }
    }
    # DNS server order is semantically significant: the first server is preferred.
    # Preserve input order while normalizing and removing exact duplicates.
    return @($result.ToArray())
}

function Get-Wtp18DnsAssignmentMode {
    param(
        [Parameter(Mandatory=$true)][string]$InterfaceGuid,
        [ValidateSet('IPv4','IPv6')][string]$AddressFamily
    )
    $guid = $InterfaceGuid.Trim()
    if (-not $guid.StartsWith('{')) { $guid = '{' + $guid.Trim('{}') + '}' }
    $basePath = if ($AddressFamily -eq 'IPv6') {
        'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces'
    } else {
        'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
    }
    $path = Join-Path $basePath $guid
    try {
        if (-not (Test-Path -LiteralPath $path)) { return 'Automatic' }
        $key = Get-Item -LiteralPath $path -ErrorAction Stop
        $value = $key.GetValue('NameServer', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if (-not [string]::IsNullOrWhiteSpace([string]$value)) { return 'Static' }
    } catch {
        throw ('could not determine ' + $AddressFamily + ' DNS assignment mode for ' + $InterfaceGuid + ': ' + $_.Exception.Message)
    }
    return 'Automatic'
}

function Get-Wtp18EligibleDnsAdapters {
    if (-not (Get-Command Get-NetAdapter -ErrorAction SilentlyContinue)) { throw 'Get-NetAdapter is not available' }
    return @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object {
        $_.Status -eq 'Up' -and ([string]$_.InterfaceDescription -notmatch 'Hyper-V|TAP|VPN|Virtual|Miniport')
    })
}

function Get-Wtp18DnsAdapterByGuid {
    param([Parameter(Mandatory=$true)][string]$InterfaceGuid)
    $targetGuid = $InterfaceGuid.Trim('{}').ToLowerInvariant()
    $all = @(Get-NetAdapter -IncludeHidden -ErrorAction Stop)
    return @($all | Where-Object {
        ([string]$_.InterfaceGuid).Trim('{}').ToLowerInvariant() -eq $targetGuid
    } | Select-Object -First 1)
}

function Get-Wtp18DnsTargetState {
    param([Parameter(Mandatory=$true)]$Target)
    $states = New-Object System.Collections.Generic.List[object]
    try {
        if (-not (Get-Command Get-DnsClientServerAddress -ErrorAction SilentlyContinue)) { throw 'Get-DnsClientServerAddress is not available' }
        foreach ($adapter in @(Get-Wtp18EligibleDnsAdapters)) {
            $ipv4 = @(ConvertTo-Wtp18NormalizedDnsList -Addresses @(
                (Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses
            ))
            $ipv6 = @(ConvertTo-Wtp18NormalizedDnsList -Addresses @(
                (Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv6 -ErrorAction Stop).ServerAddresses
            ))
            $ipv4Mode = Get-Wtp18DnsAssignmentMode -InterfaceGuid ([string]$adapter.InterfaceGuid) -AddressFamily IPv4
            $ipv6Mode = Get-Wtp18DnsAssignmentMode -InterfaceGuid ([string]$adapter.InterfaceGuid) -AddressFamily IPv6
            $assignmentMode = if ($ipv4Mode -eq $ipv6Mode) { $ipv4Mode } else { 'Mixed' }
            [void]$states.Add([pscustomobject]@{
                InterfaceGuid=[string]$adapter.InterfaceGuid
                InterfaceIndex=[int]$adapter.ifIndex
                Name=[string]$adapter.Name
                InterfaceDescription=[string]$adapter.InterfaceDescription
                AssignmentMode=$assignmentMode
                IPv4AssignmentMode=$ipv4Mode
                IPv6AssignmentMode=$ipv6Mode
                IPv4=@($ipv4)
                IPv6=@($ipv6)
                Servers=@(@($ipv4) + @($ipv6))
                Error=$null
            })
        }
        return [pscustomobject]@{ Scope='PhysicalUp'; Exists=($states.Count -gt 0); Adapters=@($states.ToArray()); Error=$null }
    } catch {
        return [pscustomobject]@{ Scope='PhysicalUp'; Exists=$false; Adapters=@($states.ToArray()); Error=$_.Exception.Message }
    }
}

function Set-Wtp18DnsTarget {
    param([Parameter(Mandatory=$true)]$Target, $MutationState = $null, $ExpectedState = $null)
    if (-not (Get-Command Set-DnsClientServerAddress -ErrorAction SilentlyContinue)) { throw 'Set-DnsClientServerAddress is not available' }
    $desired = @(ConvertTo-Wtp18NormalizedDnsList -Addresses @($Target.serverAddresses))
    if ($desired.Count -eq 0) { throw 'DNS target has no server addresses' }
    $state = Get-Wtp18DnsTargetState -Target $Target
    if ($state.Error) { throw [string]$state.Error }
    if (@($state.Adapters).Count -eq 0) { throw 'No active physical network adapter is eligible for DNS configuration' }
    $mixedModeAdapters = @($state.Adapters | Where-Object { [string]$_.AssignmentMode -eq 'Mixed' })
    if ($mixedModeAdapters.Count -gt 0) {
        throw ('DNS change was not applied because mixed IPv4/IPv6 assignment modes cannot be restored exactly with Set-DnsClientServerAddress. Adapters: ' + (($mixedModeAdapters | ForEach-Object { [string]$_.Name }) -join ', '))
    }
    if ($null -ne $ExpectedState) {
        if (@($ExpectedState.Adapters).Count -ne @($state.Adapters).Count) { throw 'DNS adapters changed since backup; retry after a fresh scan.' }
        foreach ($adapter in @($state.Adapters)) {
            $saved = @($ExpectedState.Adapters | Where-Object { [string]$_.InterfaceGuid -eq [string]$adapter.InterfaceGuid })
            if ($saved.Count -ne 1 -or [string]$saved[0].AssignmentMode -ne [string]$adapter.AssignmentMode -or
                (@($saved[0].IPv4) -join ',') -ne (@($adapter.IPv4) -join ',') -or
                (@($saved[0].IPv6) -join ',') -ne (@($adapter.IPv6) -join ',')) {
                throw 'DNS configuration changed since backup; retry after a fresh scan.'
            }
        }
    }
    foreach ($adapter in @($state.Adapters)) {
        # Set before invoking the provider: it may change state and then throw.
        if ($null -ne $MutationState) { $MutationState.Started = $true }
        Set-DnsClientServerAddress -InterfaceIndex ([int]$adapter.InterfaceIndex) -ServerAddresses $desired -ErrorAction Stop
    }
}

function Assert-WtpDnsSnapshots($Before,$After) {
    $left=@($Before)
    $right=@($After)
    if (!$left.Count -or $left.Count -ne $right.Count) { throw 'rollback_conflict' }
    for ($i=0; $i -lt $left.Count; $i++) {
        $seen=@{}
        foreach ($a in @($left[$i].Adapters)) {
            $id=([guid]$a.InterfaceGuid).ToString()
            if ($id -eq ([guid]::Empty).ToString() -or $seen.ContainsKey($id)) { throw 'rollback_conflict' }
            $seen[$id]=$true
        }
        if (!$seen.Count) { throw 'rollback_conflict' }
        foreach ($a in @($right[$i].Adapters)) {
            $id=([guid]$a.InterfaceGuid).ToString()
            if (!$seen.ContainsKey($id)) { throw 'rollback_conflict' }
            $seen.Remove($id)
        }
        if ($seen.Count) { throw 'rollback_conflict' }
    }
}

function Test-Wtp18DnsTargetVerified {
    param([Parameter(Mandatory=$true)]$Verify)
    $errors = New-Object System.Collections.Generic.List[string]
    $expected = @(ConvertTo-Wtp18NormalizedDnsList -Addresses @($Verify.serverAddresses))
    $state = Get-Wtp18DnsTargetState -Target $Verify
    if ($state.Error) { [void]$errors.Add([string]$state.Error) }
    if (@($state.Adapters).Count -eq 0) { [void]$errors.Add('no active physical adapter available for DNS verification') }
    foreach ($adapter in @($state.Adapters)) {
        $actual = @($adapter.Servers)
        if (($actual -join "`0") -ne ($expected -join "`0")) {
            [void]$errors.Add('DNS mismatch on adapter ' + [string]$adapter.Name + ': expected=' + ($expected -join ',') + '; actual=' + ($actual -join ','))
        }
        if ([string]$adapter.AssignmentMode -ne 'Static') {
            [void]$errors.Add('DNS assignment mode is not Static on adapter ' + [string]$adapter.Name)
        }
    }
    return [pscustomobject]@{ Verified=($errors.Count -eq 0); Errors=@($errors.ToArray()); AfterState=$state }
}
