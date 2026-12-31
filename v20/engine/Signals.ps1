# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: system readings for the scan and the reason catalog.
# --- v18 Preview Stage3: Recommended Fix, Auto Profile and performance reporting MVP ---

function Get-Wtp18CollectionCount {
    param($Value)
    if ($null -eq $Value) { return 0 }
    try { return @($Value).Count } catch { return 0 }
}

function Get-Wtp18StartupEntries {
    $entries = New-Object System.Collections.Generic.List[object]
    $runKeys = @(
        @{ Scope='HKCU'; Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' },
        @{ Scope='HKLM'; Path='HKLM:\Software\Microsoft\Windows\CurrentVersion\Run' },
        @{ Scope='HKLM32'; Path='HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run' }
    )

    foreach ($rk in $runKeys) {
        try {
            if (Test-Path -LiteralPath $rk.Path) {
                $props = Get-ItemProperty -LiteralPath $rk.Path -ErrorAction Stop
                foreach ($p in @($props.PSObject.Properties)) {
                    if (@('PSPath','PSParentPath','PSChildName','PSDrive','PSProvider') -contains [string]$p.Name) { continue }
                    [void]$entries.Add([pscustomobject]@{
                        Source='RegistryRun'
                        Scope=[string]$rk.Scope
                        Path=[string]$rk.Path
                        Name=[string]$p.Name
                        Command=[string]$p.Value
                        Exists=$true
                    })
                }
            }
        } catch {
            [void]$entries.Add([pscustomobject]@{
                Source='RegistryRun'
                Scope=[string]$rk.Scope
                Path=[string]$rk.Path
                Name=$null
                Command=$null
                Exists=$false
                Error=$_.Exception.Message
            })
        }
    }

    $startupFolders = @()
    try { $startupFolders += [Environment]::GetFolderPath('Startup') } catch { $null = $_ }
    try { $startupFolders += [Environment]::GetFolderPath('CommonStartup') } catch { $null = $_ }
    foreach ($folder in @($startupFolders | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object -Unique)) {
        try {
            if (Test-Path -LiteralPath $folder) {
                foreach ($file in @(Get-ChildItem -LiteralPath $folder -File -ErrorAction Stop)) {
                    [void]$entries.Add([pscustomobject]@{
                        Source='StartupFolder'
                        Scope='FileSystem'
                        Path=$folder
                        Name=$file.Name
                        Command=$file.FullName
                        Exists=$true
                    })
                }
            }
        } catch {
            [void]$entries.Add([pscustomobject]@{
                Source='StartupFolder'
                Scope='FileSystem'
                Path=$folder
                Name=$null
                Command=$null
                Exists=$false
                Error=$_.Exception.Message
            })
        }
    }

    return @($entries.ToArray())
}

function Get-Wtp18IdleCpuSample {
    # AUDIT: P1-08 Z-03 - CIM first: its class names do not depend on the Windows language, while
    # the English Get-Counter path does not exist on a Polish system and only cost time. Two reads
    # one second apart, because the first formatted sample is often 0.
    $result = [ordered]@{ Value=$null; Source='none'; Reliable=$false; Error=$null }
    foreach ($class in @('Win32_PerfFormattedData_Counters_ProcessorInformation','Win32_PerfFormattedData_PerfOS_Processor')) {
        try {
            $perf = $null
            for ($read = 0; $read -lt 2; $read++) {
                if ($read -gt 0) { Start-Sleep -Seconds 1 }
                $perf = Get-CimInstance -ClassName $class -Filter "Name='_Total'" -OperationTimeoutSec 8 -ErrorAction Stop | Select-Object -First 1
            }
            if ($perf) {
                $value = $null
                if ($perf.PSObject.Properties['PercentProcessorUtility'] -and $null -ne $perf.PercentProcessorUtility) { $value = [math]::Min(100, [double]$perf.PercentProcessorUtility) }
                elseif ($null -ne $perf.PercentProcessorTime) { $value = [double]$perf.PercentProcessorTime }
                if ($null -ne $value) {
                    $result.Value = [math]::Round($value, 1)
                    $result.Source = $class
                    $result.Reliable = $true
                    $result.Error = $null
                    return [pscustomobject]$result
                }
            }
        } catch {
            if ([string]::IsNullOrWhiteSpace([string]$result.Error)) { $result.Error = $_.Exception.Message }
        }
    }

    try {
        if (Get-Command Get-Counter -ErrorAction SilentlyContinue) {
            $sample = Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 2 -ErrorAction Stop
            $last = @($sample.CounterSamples | Select-Object -Last 1)
            if ($last.Count -gt 0 -and $null -ne $last[0].CookedValue) {
                $result.Value = [math]::Round([double]$last[0].CookedValue, 1)
                $result.Source = 'Get-Counter'
                $result.Reliable = $true
                return [pscustomobject]$result
            }
        }
    } catch {
        if ([string]::IsNullOrWhiteSpace([string]$result.Error)) { $result.Error = $_.Exception.Message }
    }

    # Last-resort numeric fallback: keep Smart Analysis deterministic instead of writing null.
    # The value is intentionally marked unreliable, so scoring treats it conservatively.
    $result.Value = 0
    $result.Source = 'fallback-zero'
    $result.Reliable = $false
    return [pscustomobject]$result
}

function Get-Wtp18CommittedMemorySample {
    param([object[]]$Processes = @())

    $result = [ordered]@{ ValueMb=$null; Source='none'; Reliable=$false; Error=$null }
    try {
        $memory = Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_PerfFormattedData_PerfOS_Memory -ErrorAction Stop | Select-Object -First 1
        if ($memory -and $null -ne $memory.CommittedBytes) {
            $result.ValueMb = [math]::Round(([double]$memory.CommittedBytes / 1MB), 1)
            $result.Source = 'SystemCommittedBytes'
            $result.Reliable = $true
            return [pscustomobject]$result
        }
    } catch {
        $result.Error = $_.Exception.Message
    }

    # Process private bytes are not the system commit charge. They are a safe,
    # honestly labelled fallback when the system performance provider is absent.
    $sourceProcesses = @($Processes)
    if ($sourceProcesses.Count -eq 0) {
        try { $sourceProcesses = @(Get-Process -ErrorAction Stop) }
        catch {
            if ([string]::IsNullOrWhiteSpace([string]$result.Error)) { $result.Error = $_.Exception.Message }
            return [pscustomobject]$result
        }
    }
    $sumPrivate = [double]0
    $readCount = 0
    foreach ($process in $sourceProcesses) {
        try {
            $sumPrivate += [double]$process.PrivateMemorySize64
            $readCount++
        } catch { $null = $_ }
    }
    if ($readCount -gt 0) {
        $result.ValueMb = [math]::Round(($sumPrivate / 1MB), 1)
        $result.Source = 'ProcessPrivateMemorySum'
        $result.Reliable = ($readCount -eq $sourceProcesses.Count)
    }
    return [pscustomobject]$result
}

function Get-Wtp18PowerShellEdition {
    try {
        if ($PSVersionTable.PSObject.Properties['PSEdition'] -and -not [string]::IsNullOrWhiteSpace([string]$PSVersionTable.PSEdition)) {
            return [string]$PSVersionTable.PSEdition
        }
        if ($PSVersionTable.PSVersion.Major -ge 6) { return 'Core' }
    } catch {
        return 'Desktop'
    }
    return 'Desktop'
}

function Get-Wtp18SafeNumber {
    param($Value, [double]$Default = 0)
    try {
        if ($null -eq $Value) { return $Default }
        return [double]$Value
    } catch {
        return $Default
    }
}

function Get-Wtp18SafeBool {
    param($Value, [bool]$Default = $false)
    try {
        if ($null -eq $Value) { return $Default }
        return [bool]$Value
    } catch {
        return $Default
    }
}

function Get-Wtp18PendingRebootClass {
    param($WindowsUpdate)

    $pendingReboot = [bool](Get-Wtp18ObjectNoteProperty -InputObject $WindowsUpdate -Name 'PendingReboot' -Default $false)
    $pendingSources = @(Get-Wtp18ObjectArrayProperty -InputObject $WindowsUpdate -Name 'PendingSources' | ForEach-Object { [string]$_ })
    $blocking = @(
        $pendingSources | Where-Object {
            $_ -match 'Component Based Servicing\\RebootPending|WindowsUpdate\\Auto Update\\RebootRequired'
        }
    ).Count -gt 0

    [pscustomobject][ordered]@{
        Blocking = [bool]$blocking
        SoftOnly = [bool]($pendingReboot -and -not $blocking)
    }
}

# AUDIT: MIG-12 - the reason catalog comes from pl-PL.json/en-US.json (engine.reason.* keys);
# no Polish text stays in the engine code.
$script:Wtp18ReasonCatalog = Get-Wtp18CatalogPairs 'engine.reason.'

function Get-Wtp18ReasonText {
    param($Reason, [string]$Language = '', [hashtable]$Catalog = $script:Wtp18ReasonCatalog)
    $Language = Resolve-Wtp18Language -Language $Language
    $key = if ($Reason -is [string]) { [string]$Reason } else { [string]$Reason.Key }
    if (-not $Catalog.ContainsKey($key) -and $Reason -is [string]) {
        foreach ($catalogKey in $Catalog.Keys) {
            $english=[string]$Catalog[$catalogKey].en
            $pattern=[regex]::Escape($english)
            foreach ($placeholder in [regex]::Matches($english,'\{([A-Za-z]+)\}')) {
                $pattern=$pattern.Replace([regex]::Escape($placeholder.Value),'(?<'+$placeholder.Groups[1].Value+'>.+?)')
            }
            $match=[regex]::Match($key,'^'+$pattern+'$')
            if ($match.Success) {
                $parameters=@{}
                foreach ($placeholder in [regex]::Matches($english,'\{([A-Za-z]+)\}')) { $parameters[$placeholder.Groups[1].Value]=$match.Groups[$placeholder.Groups[1].Value].Value }
                return Get-Wtp18ReasonText -Reason ([pscustomobject]@{Key=$catalogKey;Params=$parameters}) -Language $Language -Catalog $Catalog
            }
        }
    }
    $catalogEntry = $Catalog[$key]
    $template = if ($null -ne $catalogEntry) {
        if ($Language -eq 'pl') { [string]$catalogEntry.pl } else { [string]$catalogEntry.en }
    } else {
        $key
    }
    if ($Reason -isnot [string] -and $null -ne $Reason.Params) {
        foreach ($name in @($Reason.Params.Keys)) {
            $template = $template.Replace('{' + [string]$name + '}', [string]$Reason.Params[$name])
        }
    }
    return $template
}
