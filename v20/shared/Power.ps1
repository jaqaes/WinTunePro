# Part of v20\shared: v19 functions used by the WinTunePro 20 window and by v20\classic,
# from the WinTunePro 19 files scripts\power.ps1 (MIG-09 changes are marked AUDIT).

# WinTunePro module - dot-sourced into the main process (shared $script: state). Do not run directly.

function Invoke-WtpPowerCfgLimited {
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

function Get-WtpPowerSchemeGuidFromText {
    param([object[]]$Text)
    $joined = @($Text) -join [Environment]::NewLine
    if ($joined -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
        return $Matches[1].ToLowerInvariant()
    }
    return $null
}

function Get-WtpActivePowerSchemeGuid {
    $output = Invoke-WtpPowerCfgLimited @('/getactivescheme')
    if ($LASTEXITCODE -ne 0) { throw ('powercfg /getactivescheme failed: ' + (($output | Out-String).Trim())) }
    $guid = Get-WtpPowerSchemeGuidFromText -Text $output
    if (-not $guid) { throw 'Could not parse the active power scheme GUID.' }
    return $guid
}

function Test-WtpPowerSchemeExists {
    param([Parameter(Mandatory)][string]$Guid)
    $listOutput = Invoke-WtpPowerCfgLimited @('/list')
    if ($LASTEXITCODE -ne 0) {
        throw ('powercfg /list failed: ' + (($listOutput | Out-String).Trim()))
    }
    return ((@($listOutput) -join [Environment]::NewLine) -match [regex]::Escape($Guid))
}

function Set-WtpPowerSchemeActiveVerified {
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F-]{36}$')][string]$Guid)
    if ($DryRun) { throw '[DRYRUN] Power mutation blocked.' }

    $normalized = $Guid.ToLowerInvariant()
    if (-not (Test-WtpPowerSchemeExists -Guid $normalized)) {
        throw "Power scheme does not exist: $normalized"
    }

    $output = Invoke-WtpPowerCfgLimited @('/setactive',$normalized)
    if ($LASTEXITCODE -ne 0) {
        throw ('powercfg /setactive failed: ' + (($output | Out-String).Trim()))
    }

    $active = Get-WtpActivePowerSchemeGuid
    if ($active -ne $normalized) {
        throw "Power scheme read-back mismatch: expected=$normalized actual=$active"
    }
    return $true
}

function Invoke-WtpPowerCfgChecked {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [string]$Operation = 'powercfg'
    )
    if ($DryRun -and $Arguments[0] -notin @('/list','/query','/getactivescheme','/export','/a','/aliases')) { throw '[DRYRUN] Mutating powercfg command blocked.' }
    $output = Invoke-WtpPowerCfgLimited -PowerCfgArguments $Arguments
    if ($LASTEXITCODE -ne 0) {
        throw ("{0} failed: {1}" -f $Operation, (($output | Out-String).Trim()))
    }
    return @($output)
}

function Get-WtpPowerSchemeGuidsVerified {
    $output = Invoke-WtpPowerCfgChecked -Arguments @('/list') -Operation 'powercfg /list'
    $joined = @($output) -join [Environment]::NewLine
    $pattern = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
    return @(
        [regex]::Matches($joined, $pattern) |
            ForEach-Object { $_.Value.ToLowerInvariant() } |
            Select-Object -Unique
    )
}

function New-WtpPowerSchemeCloneVerified {
    [CmdletBinding()]
    param(
        [string[]]$SourceGuids = @(
            '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c',
            '381b4222-f694-41f0-9685-ff5bb260df2e'
        ),
        [int]$ReadBackAttempts = 7,
        [int]$ReadBackDelayMilliseconds = 300
    )
    if ($DryRun) { throw '[DRYRUN] Power mutation blocked.' }

    $before = @(Get-WtpPowerSchemeGuidsVerified)
    $failures = New-Object System.Collections.Generic.List[string]
    for ($sourceIndex = 0; $sourceIndex -lt $SourceGuids.Count; $sourceIndex++) {
        $sourceGuid = ([string]$SourceGuids[$sourceIndex]).ToLowerInvariant()
        $duplicateOutput = $null
        try {
            $duplicateOutput = Invoke-WtpPowerCfgChecked -Arguments @('/duplicatescheme', $sourceGuid) -Operation ('powercfg /duplicatescheme ' + $sourceGuid)
        } catch {
            [void]$failures.Add(($sourceGuid + ': ' + $_.Exception.Message))
            continue
        }

        $guid = Get-WtpPowerSchemeGuidFromText -Text $duplicateOutput
        for ($attempt = 1; $attempt -le $ReadBackAttempts; $attempt++) {
            $listed = @(Get-WtpPowerSchemeGuidsVerified)
            if ($guid -and ($listed -contains $guid)) {
                return [pscustomobject]@{ Guid=$guid; SourceGuid=$sourceGuid; UsedFallback=($sourceIndex -gt 0); ReadBackAttempts=$attempt }
            }
            if (-not $guid) {
                $newGuids = @($listed | Where-Object { $before -notcontains $_ })
                if ($newGuids.Count -eq 1) {
                    return [pscustomobject]@{ Guid=[string]$newGuids[0]; SourceGuid=$sourceGuid; UsedFallback=($sourceIndex -gt 0); ReadBackAttempts=$attempt }
                }
            }
            if ($attempt -lt $ReadBackAttempts) {
                Start-Sleep -Milliseconds $ReadBackDelayMilliseconds
            }
        }
        [void]$failures.Add(($sourceGuid + ': duplicate command succeeded, but the new GUID was not visible after ' + $ReadBackAttempts + ' read-back attempts'))
    }

    throw ('Could not create and verify a power scheme clone. ' + ($failures -join ' | '))
}

function Get-WtpAcPowerState {
    [CmdletBinding()]
    param()

    # BatteryStatus.PowerOnline is the most direct AC signal exposed by Windows.
    # Ignore inactive/stale battery records when the provider exposes Active.
    try {
        $wmiRows = @(Get-CimInstance -OperationTimeoutSec 30 -Namespace 'root\wmi' -ClassName 'BatteryStatus' -ErrorAction Stop)
        $usableRows = @($wmiRows | Where-Object {
            $powerOnlineProperty = $_.PSObject.Properties['PowerOnline']
            if (-not $powerOnlineProperty) { return $false }
            $activeProperty = $_.PSObject.Properties['Active']
            return (-not $activeProperty -or [bool]$activeProperty.Value)
        })
        if ($usableRows.Count -gt 0) {
            $onAc = [bool](@($usableRows | Where-Object { [bool]$_.PowerOnline }).Count -gt 0)
            return [pscustomobject]@{
                OnAC           = $onAc
                BatteryPresent = $true
                Source         = 'root\wmi:BatteryStatus.PowerOnline'
                Statuses       = @($usableRows | ForEach-Object { [bool]$_.PowerOnline })
            }
        }
    }
    catch { $null = $_ }

    # Win32_Battery is less precise, but its charging/charged states are a useful
    # fallback. 1/4/5 mean discharging/low/critical; 2/3/6-9/11 imply AC.
    try {
        $batteryRows = @(Get-CimInstance -OperationTimeoutSec 30 -ClassName 'Win32_Battery' -ErrorAction Stop)
        if ($batteryRows.Count -gt 0) {
            $statuses = @($batteryRows | ForEach-Object { [int]$_.BatteryStatus })
            $onAcStatuses = @(2, 3, 6, 7, 8, 9, 11)
            $offAcStatuses = @(1, 4, 5)
            if (@($statuses | Where-Object { $onAcStatuses -contains $_ }).Count -gt 0) {
                return [pscustomobject]@{ OnAC=$true; BatteryPresent=$true; Source='Win32_Battery.BatteryStatus'; Statuses=$statuses }
            }
            if (@($statuses | Where-Object { $offAcStatuses -contains $_ }).Count -gt 0) {
                return [pscustomobject]@{ OnAC=$false; BatteryPresent=$true; Source='Win32_Battery.BatteryStatus'; Statuses=$statuses }
            }

            # A battery exists but Windows reported only unknown states. Fail closed
            # for operations that explicitly require AC.
            return [pscustomobject]@{ OnAC=$false; BatteryPresent=$true; Source='Win32_Battery.BatteryStatusUnknown'; Statuses=$statuses }
        }
    }
    catch { $null = $_ }

    # No battery provider normally means a desktop/VM. If the independent
    # chassis/environment scan already classified this machine as a laptop,
    # provider failure must fail closed for operations that require AC.
    $knownLaptop = $false
    try {
        if ($script:Manifest -and $script:Manifest.Environment) {
            $knownLaptop = [bool]$script:Manifest.Environment.IsLaptop
        }
    } catch { $knownLaptop = $false }
    if ($knownLaptop) {
        return [pscustomobject]@{ OnAC=$false; BatteryPresent=$true; Source='LaptopBatteryProviderUnavailable'; Statuses=@() }
    }
    return [pscustomobject]@{ OnAC=$true; BatteryPresent=$false; Source='NoBatteryDetected'; Statuses=@() }
}

function Get-WtpPowerSettingValueIndex {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F-]{36}$')][string]$Guid,
        [Parameter(Mandatory)][string]$SubGroup,
        [Parameter(Mandatory)][string]$Setting,
        [Parameter(Mandatory)][ValidateSet('AC','DC')][string]$PowerSource
    )

    $query = Invoke-WtpPowerCfgChecked -Arguments @('/query', $Guid, $SubGroup, $Setting) -Operation ('powercfg /query ' + $Setting)
    # The two final hexadecimal values in a setting-specific query are the current
    # AC and DC indexes. This is independent of the localized label text.
    $matches = [regex]::Matches((@($query) -join [Environment]::NewLine), '(?i)0x([0-9a-f]{8})')
    if ($matches.Count -lt 2) {
        throw "Could not parse AC/DC read-back values for power setting $Setting."
    }
    $matchIndex = if ($PowerSource -eq 'AC') { $matches.Count - 2 } else { $matches.Count - 1 }
    return [Convert]::ToUInt32($matches[$matchIndex].Groups[1].Value, 16)
}

function Set-WtpPowerSettingValueIndexVerified {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F-]{36}$')][string]$Guid,
        [Parameter(Mandatory)][string]$SubGroup,
        [Parameter(Mandatory)][string]$Setting,
        [Parameter(Mandatory)][UInt32]$Value,
        [Parameter(Mandatory)][ValidateSet('AC','DC')][string]$PowerSource
    )
    if ($DryRun) { throw '[DRYRUN] Power mutation blocked.' }

    $verb = if ($PowerSource -eq 'AC') { '/setacvalueindex' } else { '/setdcvalueindex' }
    $null = Invoke-WtpPowerCfgChecked -Arguments @($verb, $Guid, $SubGroup, $Setting, [string]$Value) -Operation ('powercfg ' + $verb + ' ' + $Setting)
    $actual = Get-WtpPowerSettingValueIndex -Guid $Guid -SubGroup $SubGroup -Setting $Setting -PowerSource $PowerSource
    if ($actual -ne $Value) {
        throw "Power setting read-back mismatch: source=$PowerSource setting=$Setting expected=$Value actual=$actual"
    }
    return $true
}

function Get-PowerSchemeGuidByName {
    param([Parameter(Mandatory)][string]$Name)
    $out = Invoke-WtpPowerCfgChecked -Arguments @('/list') -Operation 'powercfg /list'
    foreach ($line in @($out)) {
        if ([string]$line -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s+\((.+)\)') {
            if ($Matches[2].Trim() -like ('*' + $Name + '*')) { return $Matches[1].ToLowerInvariant() }
        }
    }
    return $null
}

function Backup-AllPowerPlans {
    param([string]$DestinationRoot)
    # Exports every listed plan as a verified .pow file and saves a readable query.
    $bk = if ($DestinationRoot) { $DestinationRoot } else { Join-Path (Join-Path $script:RootFolder 'Library') 'PowerPlanBackups' }
    if (-not (Test-Path -LiteralPath $bk)) {
        New-Item -ItemType Directory -Path $bk -Force -ErrorAction Stop | Out-Null
    }

    $stamp = (Get-Date -Format 'yyyyMMdd_HHmmss_fff') + '_' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
    $dir = Join-Path $bk $stamp
    New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null

    $listOutput = Invoke-WtpPowerCfgChecked -Arguments @('/list') -Operation 'powercfg /list'
    $activeOutput = Invoke-WtpPowerCfgChecked -Arguments @('/getactivescheme') -Operation 'powercfg /getactivescheme'
    $listOutput | Set-Content -LiteralPath (Join-Path $dir 'plans_list.txt') -Encoding UTF8 -ErrorAction Stop
    $activeOutput | Set-Content -LiteralPath (Join-Path $dir 'active_scheme.txt') -Encoding UTF8 -ErrorAction Stop

    $plans = New-Object System.Collections.Generic.List[object]
    foreach ($line in @($listOutput)) {
        if ([string]$line -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s+\((.+?)\)') {
            $plans.Add([pscustomobject]@{
                Guid = $Matches[1].ToLowerInvariant()
                Name = $Matches[2].Trim()
            }) | Out-Null
        }
    }
    if ($plans.Count -eq 0) {
        throw 'powercfg /list returned no parseable power schemes; backup was stopped.'
    }

    $count = 0
    foreach ($plan in $plans) {
        $safeName = ([string]$plan.Name -replace '[^\p{L}\p{Nd}_\- ]','').Trim()
        if ([string]::IsNullOrWhiteSpace($safeName)) { $safeName = 'PowerPlan' }
        $powPath = Join-Path $dir ($safeName + '-' + $plan.Guid + '.pow')
        $txtPath = Join-Path $dir ($safeName + '-' + $plan.Guid + '.txt')

        $null = Invoke-WtpPowerCfgChecked -Arguments @('/export', $powPath, $plan.Guid) -Operation ('powercfg /export ' + $plan.Guid)
        if (-not (Test-Path -LiteralPath $powPath -PathType Leaf) -or (Get-Item -LiteralPath $powPath -ErrorAction Stop).Length -le 0) {
            throw "Power-plan export did not create a non-empty file: $powPath"
        }

        $query = Invoke-WtpPowerCfgChecked -Arguments @('/query', $plan.Guid) -Operation ('powercfg /query ' + $plan.Guid)
        $query | Set-Content -LiteralPath $txtPath -Encoding UTF8 -ErrorAction Stop
        $count++
    }

    if ($count -ne $plans.Count) {
        throw "Power-plan backup count mismatch: expected=$($plans.Count) completed=$count"
    }
    return @($count, $dir)
}

function Invoke-WtpAdvancedPowerDefaultsReset {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$BackupFolder)

    if ([string]$ExecutionPath -ne 'Advanced') {
        throw (UI 'Reset wszystkich planów zasilania jest dostępny tylko z -ExecutionPath Advanced.' 'Resetting all power schemes is available only with -ExecutionPath Advanced.')
    }
    if (-not (Test-Path -LiteralPath $BackupFolder -PathType Container)) {
        throw "Verified power-plan backup folder is missing: $BackupFolder"
    }
    $powFiles = @(Get-ChildItem -LiteralPath $BackupFolder -Filter '*.pow' -File -ErrorAction Stop)
    if ($powFiles.Count -eq 0 -or @($powFiles | Where-Object Length -le 0).Count -gt 0) {
        throw 'Power-plan reset requires at least one verified non-empty .pow backup.'
    }
    if (-not (Initialize-RestorePoint -Description 'WinTunePro v18 before factory power-scheme reset')) {
        throw 'A verified restore point is required before the factory power-scheme reset.'
    }

    if (-not $Silent) {
        $confirmation = (Read-WtpInput (UI 'Ta operacja usuwa niestandardowe plany. Wpisz dokładnie: RESET POWER SCHEMES V18' 'This operation removes custom power schemes. Type exactly: RESET POWER SCHEMES V18')).Trim()
        if ($confirmation -cne 'RESET POWER SCHEMES V18') {
            Write-Host (UI 'Anulowano reset planów zasilania.' 'Power-scheme reset cancelled.') -ForegroundColor Yellow
            return $false
        }
    }
    elseif (-not $ForceRiskyInSilent) {
        throw 'Silent factory power-scheme reset requires -ForceRiskyInSilent.'
    }

    $activeBefore = Get-WtpActivePowerSchemeGuid
    $entry = Add-WtpAdvancedOperation -OperationType 'PowerSchemesFactoryResetBoundary' -Module 'Power' -Data ([ordered]@{
        BackupFolder = $BackupFolder
        ActiveBefore = $activeBefore
        BackupFileCount = $powFiles.Count
        ItemLevelRollbackAvailable = $false
        RecoveryBoundary = 'Verified .pow exports and system restore point'
    })
    try {
        $null = Invoke-WtpPowerCfgChecked -Arguments @('-restoredefaultschemes') -Operation 'powercfg -restoredefaultschemes'
        $afterList = Invoke-WtpPowerCfgChecked -Arguments @('/list') -Operation 'powercfg /list after reset'
        if (-not (Get-WtpPowerSchemeGuidFromText -Text $afterList)) {
            throw 'No power scheme was readable after the factory reset.'
        }
        $entry | Add-Member -NotePropertyName ListAfter -NotePropertyValue @($afterList) -Force
        Complete-WtpAdvancedOperation -Entry $entry -Status 'Verified'
        return $true
    }
    catch {
        try { Complete-WtpAdvancedOperation -Entry $entry -Status 'Failed' -ErrorMessage $_.Exception.Message } catch { $null = $_ }
        throw
    }
}
