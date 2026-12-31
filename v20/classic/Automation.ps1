# Part of v20\classic: v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1),
# from the WinTunePro 19 files scripts\automation_trust.ps1, scripts\automation.ps1, scripts\v18-cli-common.ps1, scripts\report.ps1 (MIG-09 changes are marked AUDIT).

# Shared protection for code persisted in elevated scheduled tasks (PS5.1 / PS7).
# A task never points back at the user's writable extracted package.

function Get-WtpTrustedRuntimeRoot {
    $common = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
    if (-not $common) { throw 'The system ProgramData directory is unavailable.' }
    return (Join-Path $common 'WinTunePro\TrustedRuntime')
}

function Assert-WtpNoReparsePath {
    param([Parameter(Mandatory)][string]$Path)
    $current = [IO.Path]::GetFullPath($Path)
    while ($current) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force -ErrorAction Stop
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw ('Reparse points are not permitted in a scheduled runtime path: ' + $current)
            }
        }
        $parent = [IO.Path]::GetDirectoryName($current.TrimEnd('\'))
        if (-not $parent -or $parent -eq $current) { break }
        $current = $parent
    }
}

function Assert-WtpProtectedAcl {
    param([Parameter(Mandatory)][string]$Path, [switch]$Ancestor)
    # TrustedInstaller is also a trusted owner of Windows/Program Files ancestors.
    $trusted = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
    $owner = $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($owner -notin $trusted) { throw ('Untrusted owner of scheduled runtime path: ' + $Path) }
    $mask = [Security.AccessControl.FileSystemRights]::ChangePermissions -bor [Security.AccessControl.FileSystemRights]::TakeOwnership -bor [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles
    if (-not $Ancestor) {
        $mask = $mask -bor [Security.AccessControl.FileSystemRights]::Write -bor [Security.AccessControl.FileSystemRights]::Delete
    }
    foreach ($rule in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        # Inherit-only ACEs do not grant access to this object. Descendants are checked separately.
        if (($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -ne 0) { continue }
        if ($rule.AccessControlType -eq [Security.AccessControl.AccessControlType]::Allow -and
            $rule.IdentityReference.Value -notin $trusted -and
            ($rule.FileSystemRights -band $mask) -ne 0) {
            throw ('A non-administrator can modify or replace scheduled runtime code: ' + $Path)
        }
    }
}

function Assert-WtpProtectedAncestors {
    param([Parameter(Mandatory)][string]$Path)
    Assert-WtpNoReparsePath -Path $Path
    $current = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Path))
    while ($current) {
        if (Test-Path -LiteralPath $current) { Assert-WtpProtectedAcl -Path $current -Ancestor }
        $parent = [IO.Path]::GetDirectoryName($current.TrimEnd('\'))
        if (-not $parent -or $parent -eq $current) { break }
        $current = $parent
    }
}

function New-WtpProtectedDirectory {
    param([Parameter(Mandatory)][string]$Path)
    Assert-WtpProtectedAncestors -Path $Path
    if (Test-Path -LiteralPath $Path) {
        if (-not (Test-Path -LiteralPath $Path -PathType Container)) { throw ('Expected a directory: ' + $Path) }
        Assert-WtpProtectedAcl -Path $Path
        return
    }
    # Supply the DACL when creating the directory: no writable interval before Set-Acl.
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $admins = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
    $acl.SetOwner($admins)
    $inherit = [Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit
    foreach ($sid in @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-32-545')) {
        $identity = New-Object Security.Principal.SecurityIdentifier($sid)
        $rights = if ($sid -eq 'S-1-5-32-545') { [Security.AccessControl.FileSystemRights]::ReadAndExecute } else { [Security.AccessControl.FileSystemRights]::FullControl }
        $rule = New-Object Security.AccessControl.FileSystemAccessRule($identity, $rights, $inherit, [Security.AccessControl.PropagationFlags]::None, [Security.AccessControl.AccessControlType]::Allow)
        $acl.AddAccessRule($rule)
    }
    $directory = New-Object IO.DirectoryInfo($Path)
    if ($PSVersionTable.PSEdition -eq 'Core') { [IO.FileSystemAclExtensions]::Create($directory, $acl) }
    else { $directory.Create($acl) }
    Assert-WtpNoReparsePath -Path $Path
    Assert-WtpProtectedAcl -Path $Path
}

function Get-WtpTrustedActionArguments {
    param([Parameter(Mandatory)][string]$ScriptPath, [Parameter(Mandatory)][ValidateSet('Daemon','ValidateState','ResumeRenovation')][string]$Mode, [switch]$Earlier)
    # -Earlier: the command line of tasks registered before -ExecutionPolicy was added. Under the Windows default
    # (Restricted) such a task could not start; it is only recognized, so it can still be checked and removed.
    if ($ScriptPath -match '["\r\n]' -or -not [IO.Path]::IsPathRooted($ScriptPath)) { throw 'Invalid scheduled script path.' }
    switch ($Mode) {
        'Daemon' { return ('-NoProfile -NonInteractive -WindowStyle Hidden {0}-File "{1}" -Daemon' -f $(if ($Earlier) { '' } else { '-ExecutionPolicy Bypass ' }), $ScriptPath) }
        'ValidateState' { return ('-NoProfile -NonInteractive -WindowStyle Hidden -File "{0}" -ValidateState -NoPause' -f $ScriptPath) }
        'ResumeRenovation' { return ('-NoProfile -WindowStyle Normal -File "{0}" -ResumeRenovation' -f $ScriptPath) }
    }
}

function Assert-WtpTrustedExecutable {
    param([Parameter(Mandatory)][string]$Executable)
    $canonical = Get-WtpScheduledRuntimePath
    if (-not $canonical -or [IO.Path]::GetFullPath($Executable) -ine [IO.Path]::GetFullPath($canonical)) {
        throw 'The scheduled executable is not the verified PowerShell host for this package.'
    }
    Assert-WtpProtectedAncestors -Path $Executable
    Assert-WtpProtectedAcl -Path $Executable
}

function Get-WtpRuntimeTree {
    param([Parameter(Mandatory)][string]$Directory)
    # Walk one level at a time; never recurse into a junction before inspecting it.
    foreach ($item in Get-ChildItem -LiteralPath $Directory -Force -ErrorAction Stop) {
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw ('Runtime contains a reparse point: ' + $item.FullName) }
        $item
        if ($item.PSIsContainer) { Get-WtpRuntimeTree -Directory $item.FullName }
    }
}

function New-WtpTrustedScheduledAction {
    param(
        [Parameter(Mandatory)][string]$ScriptPath,
        [Parameter(Mandatory)][string]$Executable,
        [Parameter(Mandatory)][ValidateSet('Daemon','ValidateState','ResumeRenovation')][string]$Mode
    )
    # The registrar also checks DryRun. Return no action that might accidentally be registered.
    if ($DryRun) { return $null }
    Assert-WtpTrustedExecutable -Executable $Executable
    $sourceScript = (Resolve-Path -LiteralPath $ScriptPath -ErrorAction Stop).ProviderPath
    Assert-WtpNoReparsePath -Path $sourceScript
    # AUDIT: MIG-09 - the scheduled entry point is v20\classic\Classic.ps1. The protected copy holds
    # every file of the package list (SHA256.json) in the package layout, so the copy can check itself.
    $source = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $sourceScript))
    if ($sourceScript -cne (Join-Path $source 'v20\classic\Classic.ps1')) { throw 'Unexpected scheduled entry point.' }
    $packageList = Join-Path $source 'SHA256.json'
    Assert-WtpNoReparsePath -Path $packageList
    $package = Get-Content -LiteralPath $packageList -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    $root = Get-WtpTrustedRuntimeRoot
    New-WtpProtectedDirectory -Path (Split-Path -Parent $root)
    New-WtpProtectedDirectory -Path $root
    $version = 'v' + (Get-Date -Format 'yyyyMMddHHmmss') + '-' + [guid]::NewGuid().ToString('N')
    $destination = Join-Path $root $version
    New-WtpProtectedDirectory -Path $destination
    # Fresh versions are never updated in place, so another registered task keeps a stable copy.
    $entries = @([pscustomobject]@{ Path = 'SHA256.json'; Expected = '' }) + @($package.PSObject.Properties | ForEach-Object {
        [pscustomobject]@{ Path = $_.Name.Replace('/', '\'); Expected = [string]$_.Value }
    })
    $manifestFiles = @()
    foreach ($entry in $entries) {
        $relative = $entry.Path
        if ([IO.Path]::IsPathRooted($relative) -or $relative -match '(^|\\)\.\.?(\\|$)' -or $relative -match ':') { throw 'Invalid package list path.' }
        $file = Join-Path $source $relative
        Assert-WtpNoReparsePath -Path $file
        $folder = $destination
        foreach ($part in @((Split-Path -Parent $relative) -split '\\' | Where-Object { $_ })) {
            $folder = Join-Path $folder $part
            New-WtpProtectedDirectory -Path $folder
        }
        $target = Join-Path $destination $relative
        $before = (Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash
        # AUDIT: S4 - as at the start: a changed document (README, docs, .github) is copied but does
        # not stop the automation install; every runtime file must still match its listed hash.
        $runtimeEntry = if (Get-Command Test-Wtp20RuntimeEntry -ErrorAction SilentlyContinue) { Test-Wtp20RuntimeEntry $relative } else { $true }
        if ($entry.Expected -and $runtimeEntry -and $before -ine $entry.Expected) { throw ('The package does not match its list: ' + $relative) }
        Copy-Item -LiteralPath $file -Destination $target -ErrorAction Stop
        $after = (Get-FileHash -LiteralPath $target -Algorithm SHA256 -ErrorAction Stop).Hash
        if ($before -ne $after) { throw ('Source package changed while preparing scheduled code: ' + $relative) }
        # Copied files must inherit the protected directory DACL, not source permissions.
        Assert-WtpProtectedAcl -Path $target
        $manifestFiles += [pscustomobject]@{ Path = $relative; SHA256 = $after }
    }
    $manifest = [ordered]@{ Schema = 1; EntryPoint = 'v20\classic\Classic.ps1'; Files = $manifestFiles }
    $manifest | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $destination 'runtime-manifest.json') -Encoding UTF8 -ErrorAction Stop
    $trustedScript = Join-Path $destination 'v20\classic\Classic.ps1'
    $arguments = Get-WtpTrustedActionArguments -ScriptPath $trustedScript -Mode $Mode
    $null = Assert-WtpTrustedScheduledAction -Executable $Executable -Arguments $arguments
    return [pscustomobject]@{ Executable = $Executable; Arguments = $arguments; ScriptPath = $trustedScript }
}

function Assert-WtpTrustedScheduledAction {
    param([Parameter(Mandatory)][string]$Executable, [Parameter(Mandatory)][string]$Arguments, [ValidateSet('Daemon','ValidateState','ResumeRenovation')][string]$Mode)
    Assert-WtpTrustedExecutable -Executable $Executable
    $match = [regex]::Match($Arguments, ' -File "([^"\r\n]+)" -(Daemon|ValidateState|ResumeRenovation)(?: -NoPause)?$')
    if (-not $match.Success) { throw 'Unrecognized scheduled command line.' }
    $scriptPath = $match.Groups[1].Value
    $actionMode = $match.Groups[2].Value
    if ($Mode -and $Mode -ne $actionMode) { throw 'The scheduled command has the wrong mode.' }
    if ($Arguments -cnotin @((Get-WtpTrustedActionArguments -ScriptPath $scriptPath -Mode $actionMode), (Get-WtpTrustedActionArguments -ScriptPath $scriptPath -Mode $actionMode -Earlier))) { throw 'Unexpected scheduled arguments.' }
    $root = [IO.Path]::GetFullPath((Get-WtpTrustedRuntimeRoot)).TrimEnd('\')
    # AUDIT: MIG-09 - a runtime is <version>\v20\classic\Classic.ps1 (WinTunePro 20) or, for a task
    # installed before, <version>\Pro-Universal-Windows-Optimizer-v19_0.ps1; both stay verifiable so
    # an older task can still be stopped and removed.
    $fileName = [IO.Path]::GetFileName($scriptPath)
    if ($fileName -ceq 'Classic.ps1') {
        $directory = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $scriptPath))
        $entryPoint = 'v20\classic\Classic.ps1'
    } else {
        $directory = Split-Path -Parent $scriptPath
        $entryPoint = $fileName
    }
    if ([IO.Path]::GetFullPath($directory) -cne $directory -or (Split-Path -Parent $directory) -ine $root -or
        (Split-Path -Leaf $directory) -notmatch '^v[0-9]{14}-[0-9a-f]{32}$' -or
        $scriptPath -cne (Join-Path $directory $entryPoint) -or
        $entryPoint -cnotin @('v20\classic\Classic.ps1','Pro-Universal-Windows-Optimizer-v19_0.ps1')) {
        throw 'Elevated tasks must use a versioned, protected WinTunePro runtime.'
    }
    Assert-WtpProtectedAncestors -Path $scriptPath
    Assert-WtpProtectedAcl -Path (Split-Path -Parent $root)
    Assert-WtpProtectedAcl -Path $root
    Assert-WtpProtectedAcl -Path $directory
    foreach ($entry in Get-WtpRuntimeTree -Directory $directory) { Assert-WtpProtectedAcl -Path $entry.FullName }
    $manifestPath = Join-Path $directory 'runtime-manifest.json'
    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    if ($manifest.Schema -ne 1 -or $manifest.EntryPoint -cne $entryPoint -or @($manifest.Files).Count -lt 1) { throw 'Invalid runtime manifest.' }
    $seen = @{}
    foreach ($file in $manifest.Files) {
        $relative = [string]$file.Path
        if ([IO.Path]::IsPathRooted($relative) -or $relative -match '(^|[\\/])\.\.($|[\\/])' -or $relative -match ':' -or $seen.ContainsKey($relative)) { throw 'Invalid runtime manifest path.' }
        $seen[$relative] = $true
        $path = Join-Path $directory $relative
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash -cne [string]$file.SHA256) { throw ('Runtime integrity check failed: ' + $relative) }
    }
    if (-not $seen.ContainsKey($manifest.EntryPoint)) { throw 'Runtime manifest omits the entry point.' }
    return $true
}

# WinTunePro module - dot-sourced into the main process (shared $script: state). Do not run directly.

function Get-AutomationPaths {
    $root = Join-Path $script:RootFolder 'Library'
    $auto = Join-Path $root 'Automation'
    if (-not (Test-Path $auto)) { New-Item -ItemType Directory -Path $auto -Force | Out-Null }
    return [ordered]@{
        Config = Join-Path $auto 'automation_config.json'
        Log    = Join-Path $auto 'daemon.log'
        Lock   = Join-Path $auto 'daemon.lock'
        State  = Join-Path $auto 'daemon_power_state.json'
    }
}

function Get-AutomationConfig {
    $p = Get-AutomationPaths
    if (Test-Path $p.Config) {
        try { return (Get-Content $p.Config -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { $null = $_ }
    }
    $cfg = [ordered]@{
        PollSeconds        = 10
        RuleGameToGaming   = $true
        RuleBatteryToEco   = $true
        RuleCpuAlert       = $true
        CpuAlertThreshold  = 92
        GamingPlanName     = 'UWO Max Performance'
        GameProcesses      = @('cs2','csgo','valorant','VALORANT-Win64-Shipping','FortniteClient-Win64-Shipping','RainbowSix','r5apex','League of Legends','javaw','GTA5','RDR2','Cyberpunk2077','eldenring','witcher3','dota2','rocketleague','overwatch','Warframe.x64','destiny2')
    }
    ($cfg | ConvertTo-Json -Depth 20) | Set-Content -Path $p.Config -Encoding UTF8
    return (Get-Content $p.Config -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Write-DaemonLog {
    param([string]$Msg)
    $p = Get-AutomationPaths
    try {
        if ((Test-Path $p.Log) -and ((Get-Item $p.Log).Length -gt 1MB)) {
            Move-Item -Path $p.Log -Destination ($p.Log + '.old') -Force
        }
        Add-Content -Path $p.Log -Value ('{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Msg) -Encoding UTF8
    } catch { $null = $_ }
}

function Save-AutomationPowerState {
    param([Parameter(Mandatory)][object]$State)
    $paths = Get-AutomationPaths
    $temp = $paths.State + '.tmp-' + [guid]::NewGuid().ToString('N')
    try {
        $json = $State | ConvertTo-Json -Depth 20
        [System.IO.File]::WriteAllText($temp, $json, (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $temp -Destination $paths.State -Force
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
    }
}

function Get-AutomationPowerState {
    $paths = Get-AutomationPaths
    if (-not (Test-Path -LiteralPath $paths.State)) { return $null }
    try {
        return (Get-Content -LiteralPath $paths.State -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop)
    } catch {
        $quarantine = $paths.State + '.corrupt-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        Move-Item -LiteralPath $paths.State -Destination $quarantine -Force -ErrorAction SilentlyContinue
        Write-DaemonLog ('Invalid daemon power state quarantined: ' + $quarantine)
        return $null
    }
}

function Set-AutomationManagedPowerScheme {
    param(
        [Parameter(Mandatory)][string]$TargetGuid,
        [string]$Reason
    )
    $paths = Get-AutomationPaths
    $state = Get-AutomationPowerState
    if (-not $state) {
        $state = [pscustomobject][ordered]@{
            OriginalGuid = Get-WtpActivePowerSchemeGuid
            ManagedGuid = $TargetGuid.ToLowerInvariant()
            Reason = $Reason
            Status = 'BackedUp'
            UpdatedAt = (Get-Date).ToString('o')
        }
    } else {
        $state.ManagedGuid = $TargetGuid.ToLowerInvariant()
        $state.Reason = $Reason
        $state.Status = 'BackedUp'
        $state.UpdatedAt = (Get-Date).ToString('o')
    }
    Save-AutomationPowerState -State $state
    $null = Set-WtpPowerSchemeActiveVerified -Guid $TargetGuid
    $state.Status = 'Active'
    $state.UpdatedAt = (Get-Date).ToString('o')
    Save-AutomationPowerState -State $state
    return $state.OriginalGuid
}

function Restore-AutomationManagedPowerScheme {
    $paths = Get-AutomationPaths
    $state = Get-AutomationPowerState
    if (-not $state) { return $true }

    try {
        $active = Get-WtpActivePowerSchemeGuid
        if ($active -eq ([string]$state.ManagedGuid).ToLowerInvariant()) {
            $null = Set-WtpPowerSchemeActiveVerified -Guid ([string]$state.OriginalGuid)
            Write-DaemonLog ('Previous power plan restored: ' + $state.OriginalGuid)
        } else {
            Write-DaemonLog ('Managed plan was changed outside the daemon; current user selection was preserved.')
        }
        Remove-Item -LiteralPath $paths.State -Force -ErrorAction Stop
        return $true
    } catch {
        Write-DaemonLog ('Previous power plan restore failed: ' + $_.Exception.Message)
        return $false
    }
}

function Get-WtpAutomationProcessIdentity {
    param([int]$ProcessId)
    $p = Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_Process -Filter ('ProcessId=' + $ProcessId) -ErrorAction Stop
    if ($null -eq $p -or -not $p.ExecutablePath -or -not $p.CommandLine -or -not $p.CreationDate) { return $null }
    return [pscustomobject]@{ ProcessId=[int]$p.ProcessId; StartedAt=([datetime]$p.CreationDate).ToUniversalTime().ToString('o'); ExecutablePath=[string]$p.ExecutablePath; CommandLine=[string]$p.CommandLine }
}

function Test-WtpAutomationProcessIdentity {
    param($Saved)
    if ($null -eq $Saved) { return $false }
    try {
        foreach ($name in @('ProcessId','StartedAt','ExecutablePath','CommandLine')) {
            if (-not $Saved.PSObject.Properties[$name] -or -not $Saved.$name) { return $false }
        }
        $current = Get-WtpAutomationProcessIdentity -ProcessId ([int]$Saved.ProcessId)
        if ($null -eq $current) { return $false }
        foreach ($name in @('ProcessId','StartedAt','ExecutablePath','CommandLine')) {
            if ([string]$current.$name -cne [string]$Saved.$name) { return $false }
        }
        $command = [regex]::Match($current.CommandLine, '^\s*(?:"[^"\r\n]+"|\S+)\s+(.+)$')
        if (-not $command.Success) { return $false }
        $null = Assert-WtpTrustedScheduledAction -Executable $current.ExecutablePath -Arguments $command.Groups[1].Value -Mode Daemon
        return $true
    } catch { return $false }
}

function Invoke-AutomationDaemon {
    if ($DryRun) { Write-Host '[DRYRUN] Automation daemon was not started.'; return }
    # Polling loop. This daemon only switches power plans and writes diagnostic logs.
    $p = Get-AutomationPaths

    if (Test-Path -LiteralPath $p.Lock) {
        try {
            $saved = Get-Content -LiteralPath $p.Lock -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if (Test-WtpAutomationProcessIdentity -Saved $saved) { return }
        } catch { $null = $_ }
    }

    $identity = Get-WtpAutomationProcessIdentity -ProcessId $PID
    if (-not (Test-WtpAutomationProcessIdentity -Saved $identity)) { throw 'Daemon must run from its verified scheduled runtime.' }
    $identity | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $p.Lock -Encoding UTF8 -ErrorAction Stop
    $null = Restore-AutomationManagedPowerScheme
    $cfg = Get-AutomationConfig
    Write-DaemonLog ('Daemon started (PID {0}, poll {1}s).' -f $PID, $cfg.PollSeconds)

    $gamingGuid = Get-PowerSchemeGuidByName -Name $cfg.GamingPlanName
    if (-not $gamingGuid) { $gamingGuid = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' }
    $ecoGuid = 'a1841308-3541-4fab-bc81-f71556f20b4a'

    $restoreTries = 0
    $stateGame = $false
    $stateBatt = $false
    $cpuAlertArmed = $true

    try {
        while ($true) {
            try {
                $cfgNames = @($cfg.GameProcesses)
                $running = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $cfgNames -contains $_.ProcessName })
                $gameOn = ($running.Count -gt 0) -and [bool]$cfg.RuleGameToGaming

                $battOn = $false
                if ([bool]$cfg.RuleBatteryToEco) {
                    $b = Get-CimInstance -OperationTimeoutSec 30 Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
                    if ($b -and $b.BatteryStatus -eq 1) { $battOn = $true }
                }

                if ($gameOn -and -not $stateGame) {
                    $null = Set-AutomationManagedPowerScheme -TargetGuid $gamingGuid -Reason 'Game'
                    $restoreTries = 0
                    $stateGame = $true
                    $stateBatt = $false
                    Write-DaemonLog ('RULE game: detected [{0}] -> gaming plan.' -f ($running[0].ProcessName))
                }
                elseif (-not $gameOn -and $stateGame) {
                    if ($battOn) {
                        $null = Set-AutomationManagedPowerScheme -TargetGuid $ecoGuid -Reason 'Battery'
                        $stateBatt = $true
                        Write-DaemonLog 'RULE game ended -> battery still discharging -> eco plan.'
                    } else {
                        if (-not (Restore-AutomationManagedPowerScheme)) {
                            $restoreTries++
                            if ($restoreTries -ge 3) {
                                $stateGame = $false
                                Write-DaemonLog 'Automatic restore paused after three failures. Power recovery pending.'
                            }
                            throw 'Failed to restore the previous power plan.'
                        }
                        $stateBatt = $false
                        Write-DaemonLog 'RULE game ended -> previous plan restored.'
                    }
                    $stateGame = $false
                    $restoreTries = 0
                }
                elseif (-not $stateGame) {
                    if ($battOn -and -not $stateBatt) {
                        $null = Set-AutomationManagedPowerScheme -TargetGuid $ecoGuid -Reason 'Battery'
                        $stateBatt = $true
                        Write-DaemonLog 'RULE battery: discharging -> eco plan.'
                    }
                    elseif (-not $battOn -and $stateBatt) {
                        if (-not (Restore-AutomationManagedPowerScheme)) { throw 'Failed to restore the previous power plan.' }
                        $stateBatt = $false
                        Write-DaemonLog 'RULE battery: back on AC -> previous plan restored.'
                    }
                }

                if ([bool]$cfg.RuleCpuAlert) {
                    $cpu = Get-CounterValueSafe '\Processor(_Total)\% Processor Time'
                    if ($null -ne $cpu) {
                        if ($cpu -ge [double]$cfg.CpuAlertThreshold -and $cpuAlertArmed) {
                            $top = @(Get-Process | Sort-Object CPU -Descending | Select-Object -First 3)
                            $names = ($top | ForEach-Object { $_.ProcessName }) -join ', '
                            Write-DaemonLog ('ALERT CPU {0}% (threshold {1}%). Top: {2}. (log only - no action taken)' -f [math]::Round($cpu,0), $cfg.CpuAlertThreshold, $names)
                            $cpuAlertArmed = $false
                        }
                        elseif ($cpu -lt ([double]$cfg.CpuAlertThreshold - 15)) { $cpuAlertArmed = $true }
                    }
                }
            } catch {
                Write-DaemonLog ('Loop error: ' + $_.Exception.Message)
            }
            Start-Sleep -Seconds ([Math]::Max(2, [int]$cfg.PollSeconds))
        }
    } finally {
        $null = Restore-AutomationManagedPowerScheme
        Remove-Item -LiteralPath $p.Lock -Force -ErrorAction SilentlyContinue
        Write-DaemonLog 'Daemon stopped.'
    }
}

function Install-AutomationDaemon {
    if ($DryRun) { Write-Host '[DRYRUN] Automation task was not installed.'; return $false }
    $self = $script:ScriptFullPath
    if (-not $self) {
        Write-Host (UI 'Nie mozna zainstalowac automatu: skrypt nie zostal uruchomiony z zapisanego pliku .ps1.' 'Cannot install the daemon: the script was not started from a saved .ps1 file.') -ForegroundColor Yellow
        return $false
    }
    $pwsh = Get-WtpScheduledRuntimePath
    if (-not $pwsh) {
        Write-Host (UI 'Nie mozna zainstalowac automatu: nie znaleziono PowerShell 7 (pwsh.exe).' 'Cannot install the daemon: PowerShell 7 (pwsh.exe) was not found.') -ForegroundColor Yellow
        return $false
    }
    $trustedAction = New-WtpTrustedScheduledAction -ScriptPath $self -Executable $pwsh -Mode Daemon
    if ($null -eq $trustedAction) { return $false }
    $arguments = $trustedAction.Arguments
    if (Register-WtpLogonTask -TaskName $script:DaemonTaskName -Executable $pwsh -Arguments $arguments) { return $true }
    Write-Host (UI 'Nie udalo sie utworzyc zadania automatyzacji (Harmonogram zadan odrzucil rejestracje).' 'Failed to create the automation task (Task Scheduler rejected the registration).') -ForegroundColor Yellow
    Write-DaemonLog 'Install failed: scheduled-task registration returned false.'
    return $false
}

function Uninstall-AutomationDaemon {
    if ($DryRun) { Write-Host '[DRYRUN] Automation task and process unchanged.'; return }
    $removed = Unregister-WtpLogonTask -TaskName $script:DaemonTaskName
    $p = Get-AutomationPaths
    try {
        if (Test-Path -LiteralPath $p.Lock) {
            $saved = Get-Content -LiteralPath $p.Lock -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if (-not (Test-WtpAutomationProcessIdentity -Saved $saved)) {
                throw 'Daemon identity could not be verified. No process was stopped. Review the old task/lock manually.'
            }
            $process = Get-Process -Id ([int]$saved.ProcessId) -ErrorAction Stop
            $null = $process.Handle
            if ([math]::Abs(($process.StartTime.ToUniversalTime() - ([datetime]::Parse([string]$saved.StartedAt)).ToUniversalTime()).TotalMilliseconds) -ge 1) { throw 'Daemon process changed before stop.' }
            Stop-Process -InputObject $process -Force -ErrorAction Stop
            Remove-Item -LiteralPath $p.Lock -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Write-DaemonLog ('Daemon stop failed during uninstall: ' + $_.Exception.Message)
        throw
    }
    if (-not (Restore-AutomationManagedPowerScheme)) {
        throw 'Automation task was removed, but the previous power plan could not be restored.'
    }
    if (-not $removed -and (Test-DaemonInstalled)) {
        throw 'Failed to remove automation task.'
    }
}

function Test-DaemonInstalled {
    return (Test-WtpLogonTaskExists -TaskName $script:DaemonTaskName)
}

function Get-Wtp18CliManifest {
    # AUDIT: MIG-09 - the hashes come from the package list (SHA256.json next to v20), in the shape
    # the v19 PACKAGE-SHA256.json had: paths relative to v20.
    if ($null -ne $script:Wtp18CliManifest) { return $script:Wtp18CliManifest }
    $path = Join-Path (Split-Path -Parent $script:Wtp18CliProjectRoot) 'SHA256.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw ('Package manifest missing: ' + $path) }
    $package = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    $files = @(foreach ($entry in $package.PSObject.Properties) {
        if ($entry.Name -like 'v20/*') { [pscustomobject]@{ Path = $entry.Name.Substring(4); SHA256 = [string]$entry.Value } }
    })
    if (-not $files.Count) { throw 'Invalid package manifest.' }
    $script:Wtp18CliManifest = [pscustomobject]@{ Schema = 'WtpPackage-v1'; Files = $files }
    return $script:Wtp18CliManifest
}

function Get-Wtp18CliSha256 {
    param([Parameter(Mandatory = $true)][string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    try { return ([System.BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToUpperInvariant() }
    finally { $stream.Dispose(); $sha.Dispose() }
}

function Get-Wtp18CliHashMap {
    $existing = Get-Variable -Name Wtp18CliHashMap -Scope Script -ErrorAction SilentlyContinue
    if ($existing -and $existing.Value) { return $existing.Value }
    $manifest = Get-Wtp18CliManifest
    $map = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $counts = @{}
    foreach ($entry in @($manifest.Files)) {
        $relative = ([string]$entry.Path).Replace('/', '\')
        if ($counts.ContainsKey($relative)) { $counts[$relative]++ } else { $counts[$relative] = 1 }
        $map[$relative] = ([string]$entry.SHA256).ToUpperInvariant()
    }
    $script:Wtp18CliHashCounts = $counts
    $script:Wtp18CliHashMap = $map
    return $map
}

function Assert-Wtp18CliFileHash {
    param([Parameter(Mandatory = $true)][string]$Path)
    $full = [System.IO.Path]::GetFullPath($Path)
    $root = $script:Wtp18CliProjectRoot
    if (-not ($full.StartsWith($root + '\', [System.StringComparison]::OrdinalIgnoreCase) -or $full.StartsWith($root + '/', [System.StringComparison]::OrdinalIgnoreCase))) {
        throw ('Path escapes the package root: ' + $full)
    }
    $relative = $full.Substring($root.Length + 1).Replace('/', '\')
    if (-not (Get-Variable -Name Wtp18CliReparseClear -Scope Script -ErrorAction SilentlyContinue)) {
        $script:Wtp18CliReparseClear = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    }
    $cursor = $full
    while ($cursor -and -not $cursor.Equals($root, [System.StringComparison]::OrdinalIgnoreCase)) {
        if ($script:Wtp18CliReparseClear.Contains($cursor)) { break }
        $item = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw ('Reparse point in runtime path: ' + $cursor) }
        [void]$script:Wtp18CliReparseClear.Add($cursor)
        $cursor = [IO.Path]::GetDirectoryName($cursor.TrimEnd('\', '/'))
    }
    $map = Get-Wtp18CliHashMap
    $counts = $script:Wtp18CliHashCounts
    if (-not $counts.ContainsKey($relative) -or [int]$counts[$relative] -ne 1) { throw ('Runtime file must have exactly one manifest entry: ' + $relative) }
    $expected = [string]$map[$relative]
    $cacheRoot = Get-Variable -Name WtpHashCacheRoot -Scope Global -ErrorAction SilentlyContinue
    $cacheFiles = Get-Variable -Name WtpHashCacheFiles -Scope Global -ErrorAction SilentlyContinue
    if ($cacheRoot -and $cacheFiles -and [string]$cacheRoot.Value -eq $root -and $cacheFiles.Value -and $cacheFiles.Value.ContainsKey($relative)) {
        $meta = $cacheFiles.Value[$relative]
        $current = Get-Item -LiteralPath $full -Force -ErrorAction Stop
        if ([string]$meta.Hash -eq $expected -and [int64]$current.Length -eq [int64]$meta.Length -and $current.LastWriteTimeUtc.Ticks -eq [int64]$meta.Ticks) {
            return $full
        }
    }
    $actual = Get-Wtp18CliSha256 -Path $full
    if ($actual -ne $expected) {
        throw ('SHA-256 mismatch, refusing to load: ' + $relative + '. The package was modified after release.')
    }
    return $full
}

function Import-Wtp18CliModule {
    param(
        [Parameter(Mandatory = $true)][string]$RelativePath,
        [string[]]$Functions = @()
    )
    $full = Assert-Wtp18CliFileHash -Path (Join-Path $script:Wtp18CliProjectRoot $RelativePath)
    $module = Import-Module -Name $full -Force -Global -PassThru -DisableNameChecking -ErrorAction Stop
    if ($Functions.Count -gt 0) {
        foreach ($name in $Functions) {
            if (-not (Get-Command -Name $name -ErrorAction SilentlyContinue)) {
                throw ('Module ' + $RelativePath + ' did not export expected function: ' + $name)
            }
        }
    }
    return $module
}

function Initialize-Wtp18CliModules {
    $ready = Get-Variable -Name Wtp18CliModulesReady -Scope Script -ErrorAction SilentlyContinue
    if ($ready -and $ready.Value) { return }
    # AUDIT: MIG-09 - the v18 modules load from their v20 folders.
    Import-Wtp18CliModule -RelativePath 'hardening\WinTunePro.Hardening.psm1' -Functions @('Get-Wtp18Status','Request-Wtp18Cancel','New-Wtp18ImpactCards') | Out-Null
    Import-Wtp18CliModule -RelativePath 'engine\WinTunePro.Engine.V18.psm1' -Functions @('Get-Wtp18ActionState','New-Wtp18JournalFile') | Out-Null
    Import-Wtp18CliModule -RelativePath 'measure\WinTunePro.Measure.psm1' -Functions @('Invoke-Wtp18ReadOnlyMeasurements') | Out-Null
    Import-Wtp18CliModule -RelativePath 'games\WinTunePro.Games.psm1' -Functions @('Get-Wtp18GamePresetCatalog','Compare-Wtp18Benchmark') | Out-Null
    $script:Wtp18CliModulesReady = $true
}

# WinTunePro module - dot-sourced into the main process (shared $script: state). Do not run directly.

function Add-HtmlSection { param([string]$Html) $script:HtmlSections.Add($Html) }
