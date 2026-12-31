# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: power plans: limited powercfg calls, read, set, verify, restore.
function Get-Wtp18PowerSchemeGuidFromOutput {
    param([object[]]$Output)
    $joined = @($Output) -join [Environment]::NewLine
    if ($joined -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
        return $Matches[1].ToLowerInvariant()
    }
    return $null
}

function Get-Wtp18PowerSchemeNameFromOutput {
    param([object[]]$Output)
    $joined = (@($Output) -join ' ').Trim()
    if ($joined -match '\(([^()]*)\)\s*$') {
        return $Matches[1].Trim()
    }
    return ''
}

function Invoke-Wtp18PowerCfgLimited {
    # AUDIT: Z-13 - powercfg with a 60-second limit; a hung call is ended by its own PID and reported.
    # Returns the output lines and sets $LASTEXITCODE like a direct call of the tool.
    param([string[]]$PowerCfgArguments=@(),[int]$TimeoutMs=60000,[switch]$StdOutOnly)
    $start=New-Object Diagnostics.ProcessStartInfo
    $start.FileName=Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
    $start.Arguments=(@($PowerCfgArguments | ForEach-Object {
        $value=[string]$_
        if ($value.Length -and $value -notmatch '[\s"]') { $value }
        else { '"'+[regex]::Replace([regex]::Replace($value,'(\\*)"','$1$1\"'),'(\\+)$','$1$1')+'"' }
    }) -join ' ')
    $start.UseShellExecute=$false
    $start.CreateNoWindow=$true
    $start.RedirectStandardOutput=$true
    $start.RedirectStandardError=$true
    $process=[Diagnostics.Process]::Start($start)
    try {
        $stdout=$process.StandardOutput.ReadToEndAsync()
        $stderr=$process.StandardError.ReadToEndAsync()
        if (!$process.WaitForExit($TimeoutMs)) {
            $processId=$process.Id
            try { Stop-Process -Id $processId -Force -ErrorAction Stop } catch { $null=$_ }
            $global:LASTEXITCODE=1460
            throw ('powercfg timed out after {0} s and was ended (PID {1})' -f [int]($TimeoutMs/1000),$processId)
        }
        $process.WaitForExit()
        $global:LASTEXITCODE=$process.ExitCode
        $text=if ($StdOutOnly) { $stdout.Result } else { $stdout.Result+$stderr.Result }
        $text=$text.TrimEnd("`r","`n")
        if ($text.Length) { [regex]::Split($text,'\r?\n') }
    } finally { $process.Dispose() }
}

function Invoke-Wtp18PowerCfgChecked {
    param(
        [Parameter(Mandatory=$true)][string[]]$Arguments,
        [string]$Operation = 'powercfg'
    )
    $output = Invoke-Wtp18PowerCfgLimited -PowerCfgArguments $Arguments
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw ($Operation + ' failed with exit code ' + $exitCode + ': ' + (($output | Out-String).Trim()))
    }
    return @($output)
}

function Test-Wtp18PowerSchemeExists {
    param([Parameter(Mandatory=$true)][string]$Guid)
    $listOutput = Invoke-Wtp18PowerCfgChecked -Arguments @('/list') -Operation 'powercfg /list'
    return ((@($listOutput) -join [Environment]::NewLine) -match [regex]::Escape($Guid))
}

function Wait-Wtp18PowerSchemeExists {
    param(
        [Parameter(Mandatory=$true)][string]$Guid,
        [int]$Attempts = 7,
        [int]$DelayMilliseconds = 300
    )
    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        if (Test-Wtp18PowerSchemeExists -Guid $Guid) { return $true }
        if ($attempt -lt $Attempts) { Start-Sleep -Milliseconds $DelayMilliseconds }
    }
    return $false
}

function Get-Wtp18PowerTargetState {
    param([Parameter(Mandatory=$true)]$Target)
    try {
        $output = Invoke-Wtp18PowerCfgChecked -Arguments @('/getactivescheme') -Operation 'powercfg /getactivescheme'
        $guid = Get-Wtp18PowerSchemeGuidFromOutput -Output $output
        if ([string]::IsNullOrWhiteSpace($guid)) { throw 'could not parse active power scheme GUID' }
        $name = Get-Wtp18PowerSchemeNameFromOutput -Output $output
        return [pscustomobject]@{
            Exists=$true
            ActiveGuid=$guid
            Name=$name
            CreatedBySession=($name -like 'WinTunePro v18 *')
            Error=$null
        }
    } catch {
        return [pscustomobject]@{
            Exists=$false
            ActiveGuid=$null
            Name=$null
            CreatedBySession=$false
            Error=$_.Exception.Message
        }
    }
}

function Get-Wtp18PowerSchemeDefinition {
    param([Parameter(Mandatory=$true)][string]$Scheme)
    switch ($Scheme.Trim().ToLowerInvariant()) {
        'high performance' {
            return [pscustomobject]@{
                CanonicalName='High performance'
                SourceGuid='8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
                FallbackSourceGuid='381b4222-f694-41f0-9685-ff5bb260df2e'
                SessionName='High Performance'
            }
        }
        'power saver' {
            return [pscustomobject]@{
                CanonicalName='Power saver'
                SourceGuid='a1841308-3541-4fab-bc81-f71556f20b4a'
                FallbackSourceGuid='381b4222-f694-41f0-9685-ff5bb260df2e'
                SessionName='Power Saver'
            }
        }
        'balanced' {
            return [pscustomobject]@{
                CanonicalName='Balanced'
                SourceGuid='381b4222-f694-41f0-9685-ff5bb260df2e'
                FallbackSourceGuid='381b4222-f694-41f0-9685-ff5bb260df2e'
                SessionName='Balanced'
            }
        }
        default { throw ('unsupported power scheme target: ' + $Scheme) }
    }
}

function Get-Wtp18PowerPolicySettings {
    param([Parameter(Mandatory=$true)][string]$Scheme)
    switch ($Scheme.Trim().ToLowerInvariant()) {
        'power saver' {
            return @(
                [pscustomobject]@{ PowerSource='DC'; SubGroup='54533251-82be-4824-96c1-47b60b740d00'; Setting='893dee8e-2bef-41e0-89c6-b55d0929964c'; Value=[uint32]5; Required=$true },
                [pscustomobject]@{ PowerSource='DC'; SubGroup='54533251-82be-4824-96c1-47b60b740d00'; Setting='bc5038f7-23e0-4960-96da-33abaf5935ec'; Value=[uint32]70; Required=$true },
                [pscustomobject]@{ PowerSource='DC'; SubGroup='54533251-82be-4824-96c1-47b60b740d00'; Setting='be337238-0d82-4146-a960-4f3749d470c7'; Value=[uint32]0; Required=$false },
                [pscustomobject]@{ PowerSource='DC'; SubGroup='54533251-82be-4824-96c1-47b60b740d00'; Setting='94d3a615-a899-4ac5-ae2b-e4d8f634367f'; Value=[uint32]0; Required=$false },
                [pscustomobject]@{ PowerSource='DC'; SubGroup='2a737441-1930-4402-8d77-b2bebba308a3'; Setting='48e6b7a6-50f5-4782-a5d4-53bb8f07e226'; Value=[uint32]1; Required=$false },
                [pscustomobject]@{ PowerSource='DC'; SubGroup='501a4d13-42af-4429-9fd1-a8218c268e20'; Setting='ee12f906-d277-404b-b6da-e5fa1a576df5'; Value=[uint32]2; Required=$false },
                [pscustomobject]@{ PowerSource='DC'; SubGroup='7516b95f-f776-4464-8c53-06167f40cc99'; Setting='3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e'; Value=[uint32]300; Required=$false },
                [pscustomobject]@{ PowerSource='DC'; SubGroup='238c9fa8-0aad-41ed-83f4-97be242c8f20'; Setting='29f6c1db-86da-48c5-9fdb-f2b67b1f44da'; Value=[uint32]900; Required=$false }
            )
        }
        'high performance' {
            return @(
                [pscustomobject]@{ PowerSource='AC'; SubGroup='54533251-82be-4824-96c1-47b60b740d00'; Setting='893dee8e-2bef-41e0-89c6-b55d0929964c'; Value=[uint32]5; Required=$true },
                [pscustomobject]@{ PowerSource='AC'; SubGroup='54533251-82be-4824-96c1-47b60b740d00'; Setting='bc5038f7-23e0-4960-96da-33abaf5935ec'; Value=[uint32]100; Required=$true },
                [pscustomobject]@{ PowerSource='AC'; SubGroup='54533251-82be-4824-96c1-47b60b740d00'; Setting='be337238-0d82-4146-a960-4f3749d470c7'; Value=[uint32]3; Required=$false },
                [pscustomobject]@{ PowerSource='AC'; SubGroup='2a737441-1930-4402-8d77-b2bebba308a3'; Setting='48e6b7a6-50f5-4782-a5d4-53bb8f07e226'; Value=[uint32]0; Required=$false },
                [pscustomobject]@{ PowerSource='AC'; SubGroup='501a4d13-42af-4429-9fd1-a8218c268e20'; Setting='ee12f906-d277-404b-b6da-e5fa1a576df5'; Value=[uint32]0; Required=$false }
            )
        }
        default { return @() }
    }
}

function Get-Wtp18PowerSettingValueIndex {
    param(
        [Parameter(Mandatory=$true)][string]$Guid,
        [Parameter(Mandatory=$true)][string]$SubGroup,
        [Parameter(Mandatory=$true)][string]$Setting,
        [Parameter(Mandatory=$true)][ValidateSet('AC','DC')][string]$PowerSource
    )
    $query = Invoke-Wtp18PowerCfgChecked -Arguments @('/query', $Guid, $SubGroup, $Setting) -Operation ('powercfg /query ' + $Setting)
    $matches = [regex]::Matches(
        (@($query) -join [Environment]::NewLine),
        '0x([0-9a-f]{8})',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    )
    if ($matches.Count -lt 2) { throw ('could not parse AC/DC read-back values for power setting: ' + $Setting) }
    $index = if ($PowerSource -eq 'AC') { $matches.Count - 2 } else { $matches.Count - 1 }
    return [Convert]::ToUInt32($matches[$index].Groups[1].Value, 16)
}

function Set-Wtp18PowerSettingValueIndexVerified {
    param(
        [Parameter(Mandatory=$true)][string]$Guid,
        [Parameter(Mandatory=$true)]$PolicySetting
    )
    $verb = if ([string]$PolicySetting.PowerSource -eq 'AC') { '/setacvalueindex' } else { '/setdcvalueindex' }
    Invoke-Wtp18PowerCfgChecked -Arguments @($verb, $Guid, [string]$PolicySetting.SubGroup, [string]$PolicySetting.Setting, [string]$PolicySetting.Value) -Operation ('powercfg ' + $verb) | Out-Null
    $actual = Get-Wtp18PowerSettingValueIndex -Guid $Guid -SubGroup ([string]$PolicySetting.SubGroup) -Setting ([string]$PolicySetting.Setting) -PowerSource ([string]$PolicySetting.PowerSource)
    if ([uint32]$actual -ne [uint32]$PolicySetting.Value) {
        throw ('power setting read-back mismatch: setting=' + [string]$PolicySetting.Setting + '; expected=' + [string]$PolicySetting.Value + '; actual=' + [string]$actual)
    }
}

function Set-Wtp18PowerTarget {
    param([Parameter(Mandatory=$true)]$Target, $JournalEntry=$null, [string]$JournalPath='')
    $scheme = if ($Target.PSObject.Properties['scheme']) { [string]$Target.scheme } else { '' }
    $definition = Get-Wtp18PowerSchemeDefinition -Scheme $scheme

    $before = Get-Wtp18PowerTargetState -Target $Target
    if (-not [bool]$before.Exists) {
        throw ('could not capture active power plan before apply: ' + [string]$before.Error)
    }

    $sourceGuid = [string]$definition.SourceGuid
    $fallbackSourceGuid = [string]$definition.FallbackSourceGuid
    $destinationGuid = [guid]::NewGuid().ToString().ToLowerInvariant()
    $created = $false
    $optionalSettingErrors = New-Object System.Collections.Generic.List[string]
    $cleanupErrors = New-Object System.Collections.Generic.List[string]
    if ($null -ne $JournalEntry) {
        if (-not $JournalEntry.PSObject.Properties['CreatedPowerGuids']) {
            Set-Wtp18ObjectNoteProperty -InputObject $JournalEntry -Name CreatedPowerGuids -Value @()
        }
        $JournalEntry.CreatedPowerGuids = @($JournalEntry.CreatedPowerGuids) + @($destinationGuid)
        Set-Wtp18JournalEntry -JournalPath $JournalPath -Entry $JournalEntry | Out-Null
    }

    try {
        $duplicateOutput = $null
        try {
            $duplicateOutput = Invoke-Wtp18PowerCfgChecked -Arguments @('/duplicatescheme', $sourceGuid, $destinationGuid) -Operation 'powercfg /duplicatescheme'
        } catch {
            if ([string]::IsNullOrWhiteSpace($fallbackSourceGuid) -or $fallbackSourceGuid -eq $sourceGuid) { throw }
            $sourceGuid = $fallbackSourceGuid
            $duplicateOutput = Invoke-Wtp18PowerCfgChecked -Arguments @('/duplicatescheme', $sourceGuid, $destinationGuid) -Operation 'powercfg /duplicatescheme fallback'
        }
        $created = $true
        # Some Windows builds ignore the requested destination GUID and create the
        # clone under their own GUID. The /duplicatescheme output is the only
        # authoritative source of the real GUID; trusting the requested one makes
        # read-back fail and leaves an orphaned plan behind on those builds.
        $reportedGuid = Get-Wtp18PowerSchemeGuidFromOutput -Output $duplicateOutput
        if (-not [string]::IsNullOrWhiteSpace($reportedGuid) -and $reportedGuid -ne $sourceGuid.ToLowerInvariant()) {
            $destinationGuid = $reportedGuid
            if ($null -ne $JournalEntry -and @($JournalEntry.CreatedPowerGuids) -notcontains $destinationGuid) {
                $JournalEntry.CreatedPowerGuids = @($JournalEntry.CreatedPowerGuids) + @($destinationGuid)
                Set-Wtp18JournalEntry -JournalPath $JournalPath -Entry $JournalEntry | Out-Null
            }
        }
        if (-not (Wait-Wtp18PowerSchemeExists -Guid $destinationGuid)) {
            throw ('duplicated power scheme was not visible after verified read-back retries: ' + $destinationGuid)
        }

        $planName = 'WinTunePro v18 ' + [string]$definition.SessionName + ' ' + $destinationGuid.Substring(0, 8)
        Invoke-Wtp18PowerCfgChecked -Arguments @('/changename', $destinationGuid, $planName) -Operation 'powercfg /changename' | Out-Null
        foreach ($policySetting in @(Get-Wtp18PowerPolicySettings -Scheme $scheme)) {
            try {
                Set-Wtp18PowerSettingValueIndexVerified -Guid $destinationGuid -PolicySetting $policySetting
            } catch {
                if ([bool]$policySetting.Required) { throw }
                [void]$optionalSettingErrors.Add(('optional setting ' + [string]$policySetting.Setting + ': ' + $_.Exception.Message))
            }
        }
        Invoke-Wtp18PowerCfgChecked -Arguments @('/setactive', $destinationGuid) -Operation 'powercfg /setactive' | Out-Null

        $after = Get-Wtp18PowerTargetState -Target $Target
        if (-not [bool]$after.Exists -or [string]$after.ActiveGuid -ne $destinationGuid) {
            throw ('power plan read-back mismatch: expected=' + $destinationGuid + '; actual=' + [string]$after.ActiveGuid)
        }
        if ([string]$after.Name -notlike ('WinTunePro v18 ' + [string]$definition.SessionName + ' *')) {
            throw ('power plan name read-back mismatch: expected session plan for ' + [string]$definition.CanonicalName + '; actual=' + [string]$after.Name)
        }
    } catch {
        $applyError = $_.Exception.Message
        try {
            if ([bool]$before.Exists -and -not [string]::IsNullOrWhiteSpace([string]$before.ActiveGuid) -and
                (Test-Wtp18PowerSchemeExists -Guid ([string]$before.ActiveGuid))) {
                Invoke-Wtp18PowerCfgChecked -Arguments @('/setactive', [string]$before.ActiveGuid) -Operation 'powercfg cleanup /setactive' | Out-Null
            }
        } catch { [void]$cleanupErrors.Add(('restore previous plan: ' + $_.Exception.Message)) }
        try {
            if ($created -and (Test-Wtp18PowerSchemeExists -Guid $destinationGuid)) {
                Invoke-Wtp18PowerCfgChecked -Arguments @('/delete', $destinationGuid) -Operation 'powercfg cleanup /delete' | Out-Null
            }
        } catch { [void]$cleanupErrors.Add(('delete created plan: ' + $_.Exception.Message)) }

        # Every failed mutation is journaled with its cleanup outcome. A cleanup
        # failure must never be reported as a silent success.
        if ($null -ne $JournalEntry) {
            try {
                Set-Wtp18ObjectNoteProperty -InputObject $JournalEntry -Name OptionalSettingWarnings -Value @($optionalSettingErrors.ToArray())
                Set-Wtp18ObjectNoteProperty -InputObject $JournalEntry -Name CleanupErrors -Value @($cleanupErrors.ToArray())
                Set-Wtp18ObjectNoteProperty -InputObject $JournalEntry -Name CleanupVerified -Value ($cleanupErrors.Count -eq 0)
                Set-Wtp18JournalEntry -JournalPath $JournalPath -Entry $JournalEntry | Out-Null
            } catch { [void]$cleanupErrors.Add(('journal cleanup record: ' + $_.Exception.Message)) }
        }
        $finalMessage = $applyError
        if ($optionalSettingErrors.Count -gt 0) {
            $finalMessage = $finalMessage + ' | optional settings skipped: ' + ($optionalSettingErrors -join '; ')
        }
        if ($cleanupErrors.Count -gt 0) {
            $finalMessage = $finalMessage + ' | cleanup incomplete: ' + ($cleanupErrors -join '; ')
        }
        throw $finalMessage
    }
}

function Test-Wtp18PowerTargetVerified {
    param([Parameter(Mandatory=$true)]$Verify)
    $state = Get-Wtp18PowerTargetState -Target $Verify
    $errors = New-Object System.Collections.Generic.List[string]
    if (-not [bool]$state.Exists) {
        [void]$errors.Add('active power scheme could not be read: ' + [string]$state.Error)
    } else {
        $expected = if ($Verify.PSObject.Properties['scheme']) { [string]$Verify.scheme } else { '' }
        try {
            $definition = Get-Wtp18PowerSchemeDefinition -Scheme $expected
            $matchesBuiltIn = ([string]$state.ActiveGuid -eq [string]$definition.SourceGuid)
            $matchesSessionClone = ([string]$state.Name -like ('WinTunePro v18 ' + [string]$definition.SessionName + ' *'))
            if (-not $matchesBuiltIn -and -not $matchesSessionClone) {
                [void]$errors.Add('active power scheme does not match requested scheme: expected=' + [string]$definition.CanonicalName + '; actual=' + [string]$state.Name)
            }
            if ($matchesSessionClone) {
                foreach ($policySetting in @(Get-Wtp18PowerPolicySettings -Scheme $expected | Where-Object { [bool]$_.Required })) {
                    try {
                        $actual = Get-Wtp18PowerSettingValueIndex -Guid ([string]$state.ActiveGuid) -SubGroup ([string]$policySetting.SubGroup) -Setting ([string]$policySetting.Setting) -PowerSource ([string]$policySetting.PowerSource)
                        if ([uint32]$actual -ne [uint32]$policySetting.Value) {
                            [void]$errors.Add('power policy mismatch: setting=' + [string]$policySetting.Setting + '; expected=' + [string]$policySetting.Value + '; actual=' + [string]$actual)
                        }
                    } catch {
                        [void]$errors.Add('power policy read-back failed: ' + $_.Exception.Message)
                    }
                }
            }
        } catch {
            [void]$errors.Add($_.Exception.Message)
        }
    }
    return [pscustomobject]@{
        Verified=($errors.Count -eq 0)
        Errors=@($errors.ToArray())
        AfterState=$state
    }
}

function Restore-Wtp18PowerEntry {
    param([Parameter(Mandatory=$true)]$Entry)
    $beforeStates = @($Entry.BeforeState)
    if ($beforeStates.Count -eq 0) { throw 'power rollback has no before state' }
    $before = $beforeStates[0]
    if (-not [bool]$before.Exists -or [string]::IsNullOrWhiteSpace([string]$before.ActiveGuid)) {
        throw 'power rollback before state is invalid'
    }
    if (-not (Test-Wtp18PowerSchemeExists -Guid ([string]$before.ActiveGuid))) {
        throw ('original power scheme no longer exists: ' + [string]$before.ActiveGuid)
    }

    Invoke-Wtp18PowerCfgChecked -Arguments @('/setactive', [string]$before.ActiveGuid) -Operation 'power rollback /setactive' | Out-Null
    $active = Get-Wtp18PowerTargetState -Target ([pscustomobject]@{ scheme='High performance' })
    if (-not [bool]$active.Exists -or [string]$active.ActiveGuid -ne [string]$before.ActiveGuid) {
        throw ('power rollback read-back mismatch: expected=' + [string]$before.ActiveGuid + '; actual=' + [string]$active.ActiveGuid)
    }

    $powerRecoveryStates = @($Entry.AfterState | Where-Object { $null -ne $_ })
    if ($Entry.PSObject.Properties['CreatedPowerGuids']) {
        foreach ($intentGuid in @($Entry.CreatedPowerGuids)) {
            if ([string]$intentGuid -notmatch '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$') { throw 'Invalid power clone recovery GUID' }
            $powerRecoveryStates += [pscustomobject]@{ CreatedBySession=$true; ActiveGuid=[string]$intentGuid }
        }
    }
    foreach ($after in $powerRecoveryStates) {
        if (-not [bool]$after.CreatedBySession) { continue }
        $createdGuid = [string]$after.ActiveGuid
        if ([string]::IsNullOrWhiteSpace($createdGuid) -or $createdGuid -eq [string]$before.ActiveGuid) { continue }
        if (Test-Wtp18PowerSchemeExists -Guid $createdGuid) {
            Invoke-Wtp18PowerCfgChecked -Arguments @('/delete', $createdGuid) -Operation 'power rollback /delete' | Out-Null
        }
        if (Test-Wtp18PowerSchemeExists -Guid $createdGuid) {
            throw ('session power scheme still exists after rollback: ' + $createdGuid)
        }
    }
}
