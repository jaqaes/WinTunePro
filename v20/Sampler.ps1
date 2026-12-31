# Live measurements and the hardware, antivirus and startup facts behind the health score.
# Loaded inside Engine.psm1. Everything here only reads.

function Invoke-Wtp20Tool {
    # AUDIT: Z-13 - an external tool always runs with a time limit; on timeout it is ended.
    param([string]$Path,[string]$Arguments,[int]$TimeoutMs=5000)
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=$Path
    $info.Arguments=$Arguments
    $info.UseShellExecute=$false
    $info.RedirectStandardOutput=$true
    $info.CreateNoWindow=$true
    $process=[Diagnostics.Process]::Start($info)
    try {
        $reader=$process.StandardOutput.ReadToEndAsync()
        if (!$process.WaitForExit($TimeoutMs)) { try { $process.Kill() } catch { $null=$_ }; return $null }
        if (!$reader.Wait(1000)) { return $null }
        return [string]$reader.Result
    } finally { $process.Dispose() }
}

function Get-Wtp20Hardware {
    # AUDIT: Z-10 - a laptop by ChassisTypes, the GPU vendor by the PCI vendor id in
    # PNPDeviceID, and VRAM by the driver's qwMemorySize: AdapterRAM is 32-bit and stops at 4 GB.
    $chassis=@()
    try { $chassis=@(@((Get-CimInstance Win32_SystemEnclosure -OperationTimeoutSec 5 -ErrorAction Stop | Select-Object -First 1).ChassisTypes) | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ }) } catch { $chassis=@() }
    $battery=$false
    try { $battery=@(Get-CimInstance Win32_Battery -OperationTimeoutSec 5 -ErrorAction Stop).Count -gt 0 } catch { $battery=$false }
    # 8 Portable, 9 Laptop, 10 Notebook, 11 Hand Held, 12 Docking Station, 14 Sub Notebook,
    # 18 Expansion Chassis, 21 Peripheral Chassis, 30 Tablet, 31 Convertible, 32 Detachable.
    $portable=@(8,9,10,14,30,31,32)
    $laptop=@($chassis | Where-Object { $portable -contains $_ }).Count -gt 0
    $vram=@{}
    $class='HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
    foreach ($key in @(Get-ChildItem -LiteralPath $class -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' })) {
        try {
            $device=[string]$key.GetValue('MatchingDeviceId')
            $raw=$key.GetValue('HardwareInformation.qwMemorySize')
            if ($null -eq $raw) { $raw=$key.GetValue('HardwareInformation.MemorySize') }
            $size=$null
            if ($raw -is [byte[]]) {
                if ($raw.Length -ge 8) { $size=[BitConverter]::ToUInt64($raw,0) } elseif ($raw.Length -ge 4) { $size=[uint64][BitConverter]::ToUInt32($raw,0) }
            } elseif ($null -ne $raw) { $size=[uint64]$raw }
            $m=[regex]::Match($device.ToUpperInvariant(),'VEN_([0-9A-F]{4})&DEV_([0-9A-F]{4})')
            if ($m.Success -and $size) { $vram[$m.Groups[1].Value+'&'+$m.Groups[2].Value]=[uint64]$size }
        } catch { continue }
    }
    $gpus=@(Get-CimInstance Win32_VideoController -OperationTimeoutSec 5 -ErrorAction Stop | Where-Object { $_.Name } | ForEach-Object {
        $m=[regex]::Match(([string]$_.PNPDeviceID).ToUpperInvariant(),'VEN_([0-9A-F]{4})&DEV_([0-9A-F]{4})')
        $vendorId=if ($m.Success) { $m.Groups[1].Value } else { '' }
        $vendor=switch ($vendorId) { '10DE' {'NVIDIA'} '1002' {'AMD'} '1022' {'AMD'} '8086' {'Intel'} '1414' {'Microsoft'} default {'other'} }
        $id=if ($m.Success) { $m.Groups[1].Value+'&'+$m.Groups[2].Value } else { '' }
        $bytes=$null
        $source='none'
        if ($id -and $vram.ContainsKey($id)) { $bytes=[uint64]$vram[$id]; $source='qwMemorySize' }
        elseif ($_.AdapterRAM) { $bytes=[uint64][uint32]$_.AdapterRAM; $source='AdapterRAM' }
        $mb=if ($bytes) { [int]($bytes/1MB) } else { $null }
        # Heuristic: NVIDIA cards are discrete; AMD and Intel count as discrete with 2 GB / 4 GB of
        # their own memory, because integrated parts report a small carve-out.
        $discrete=($vendor -eq 'NVIDIA') -or ($vendor -eq 'AMD' -and $mb -ge 2048) -or ($vendor -eq 'Intel' -and ($mb -ge 4096 -or $_.Name -match '\bArc(?:\(TM\))?\s+[AB]\d{3}\b'))
        [pscustomobject]@{Name=[string]$_.Name;Vendor=$vendor;VramMb=$mb;VramSource=$source;Discrete=[bool]$discrete;DriverVersion=[string]$_.DriverVersion}
    })
    $memoryGb=$null
    try { $memoryGb=[math]::Round((Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5 -ErrorAction Stop).TotalPhysicalMemory/1GB,1) } catch { $memoryGb=$null }
    [pscustomobject]@{IsLaptop=[bool]$laptop;Battery=[bool]$battery;ChassisTypes=@($chassis);Gpus=@($gpus);
        DiscreteGpu=(@($gpus | Where-Object Discrete).Count -gt 0);MemoryGb=$memoryGb}
}

function Get-Wtp20RestartRequired {
    $paths=@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
    @($paths | Where-Object { Test-Path -LiteralPath $_ -ErrorAction Stop }).Count -gt 0
}

function Get-Wtp20Antivirus {
    # AUDIT: D-12 Z-11 SC-02 - antivirus as Windows Security lists it (productState: bits 12-15 = 1
    # means on, bits 4-7 = 0 means current). Windows Server has no Security Center, so Defender's
    # own status is read there.
    $products=$null
    try {
        $products=@(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -OperationTimeoutSec 5 -ErrorAction Stop | ForEach-Object {
            $state=[int64]$_.productState
            [pscustomobject]@{Name=[string]$_.displayName;Enabled=((($state -shr 12) -band 0xF) -eq 1);UpToDate=((($state -shr 4) -band 0xF) -eq 0);Source='SecurityCenter2'}
        })
    } catch { $products=$null }
    if ($null -eq $products -or !$products.Count) {
        try {
            $status=Get-MpComputerStatus -ErrorAction Stop
            $products=@([pscustomobject]@{Name='Microsoft Defender Antivirus';Enabled=([bool]$status.AntivirusEnabled -and [bool]$status.RealTimeProtectionEnabled)
                UpToDate=([int]$status.AntivirusSignatureAge -le 7);Source='Get-MpComputerStatus'})
        } catch { if ($null -eq $products) { throw 'antivirus_unreadable' } }
    }
    $active=@($products | Where-Object { $_.Enabled })
    [pscustomobject]@{Protected=($active.Count -gt 0);Names=@($active | ForEach-Object { [string]$_.Name });Products=@($products)}
}

function Get-Wtp20StartupEntries {
    # AUDIT: D-11 SC-01 - the list Task Manager shows: Run keys and Startup folders, each with its
    # StartupApproved state (an odd first byte means "disabled"). Scheduled tasks are not startup
    # apps there and were the reason the old count reached dozens.
    $approved='Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
    $sources=@(
        @{Source='RegistryRun';Scope='HKCU';Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run';Approved="HKCU:\$approved\Run";Folder=$false}
        @{Source='RegistryRun';Scope='HKLM';Path='HKLM:\Software\Microsoft\Windows\CurrentVersion\Run';Approved="HKLM:\$approved\Run";Folder=$false}
        @{Source='RegistryRun';Scope='HKLM32';Path='HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run';Approved="HKLM:\$approved\Run32";Folder=$false}
        @{Source='StartupFolder';Scope='User';Path=[Environment]::GetFolderPath('Startup');Approved="HKCU:\$approved\StartupFolder";Folder=$true}
        @{Source='StartupFolder';Scope='Common';Path=[Environment]::GetFolderPath('CommonStartup');Approved="HKLM:\$approved\StartupFolder";Folder=$true}
    )
    $items=New-Object System.Collections.Generic.List[object]
    foreach ($entry in $sources) {
        if (!$entry.Path) { continue }
        $states=@{}
        try {
            $key=Get-Item -LiteralPath $entry.Approved -ErrorAction Stop
            foreach ($name in @($key.GetValueNames())) { if ($name) { $states[$name]=$key.GetValue($name) } }
        } catch { $null=$_ }
        $rows=@()
        try {
            if ($entry.Folder) {
                $rows=@(Get-ChildItem -LiteralPath $entry.Path -File -ErrorAction Stop | Where-Object { $_.Name -ine 'desktop.ini' } |
                    ForEach-Object { @{Name=$_.Name;Command=$_.FullName} })
            } else {
                $key=Get-Item -LiteralPath $entry.Path -ErrorAction Stop
                $rows=@($key.GetValueNames() | Where-Object { $_ } | ForEach-Object { @{Name=[string]$_;Command=[string]$key.GetValue($_)} })
            }
        } catch { $rows=@() }
        foreach ($row in $rows) {
            $state=$states[$row.Name]
            $enabled=!($state -is [byte[]] -and $state.Length -ge 1 -and (($state[0] -band 1) -eq 1))
            [void]$items.Add([pscustomobject]@{Source=$entry.Source;Scope=$entry.Scope;Name=$row.Name;Command=$row.Command;Enabled=[bool]$enabled})
        }
    }
    $all=@($items.ToArray())
    [pscustomobject]@{ReadOnly=$true;Kind='startup';GeneratedAt=(Get-Date).ToString('o');Count=$all.Count
        Enabled=@($all | Where-Object Enabled).Count;Items=$all;Source='Run keys, Startup folders, StartupApproved'}
}

function Get-Wtp20Cim {
    # AUDIT: Z-04 - every CIM read has a time limit; the sampler passes its one local DCOM session.
    param([string]$Class,[string]$Filter,[string[]]$Property,$CimSession,[int]$TimeoutSec=5)
    $query=@{ClassName=$Class;OperationTimeoutSec=$TimeoutSec;ErrorAction='Stop'}
    if ($Filter) { $query.Filter=$Filter }
    if ($Property) { $query.Property=$Property }
    if ($CimSession) { $query.CimSession=$CimSession }
    return @(Get-CimInstance @query)
}

function Get-Wtp20CimErrorKind($ErrorRecord) {
    # A missing performance class means damaged counters (lodctr /R rebuilds them); an empty
    # class means the device is absent, for example a virtual machine without a GPU.
    $exception=$ErrorRecord.Exception
    if ($exception.GetType().Name -eq 'CimException' -and [string]$exception.NativeErrorCode -eq 'InvalidClass') { return 'class_missing' }
    if ([string]$exception.Message -eq 'counter_empty') { return 'no_data' }
    return [string]$exception.Message
}

function Read-Wtp20CpuSample {
    # AUDIT: D-02 D-05 Z-03 - CPU load as Task Manager shows it (% Processor Utility, capped at
    # 100) and the performance limit (below 100: heat or power holds the CPU back), through CIM,
    # so localized counter names do not matter.
    param($CimSession,[int]$TimeoutSec=5)
    try {
        $row=Get-Wtp20Cim -Class 'Win32_PerfFormattedData_Counters_ProcessorInformation' -Filter "Name='_Total'" -Property Name,PercentProcessorUtility,PercentProcessorTime,PercentPerformanceLimit,ProcessorFrequency,PercentProcessorPerformance -CimSession $CimSession -TimeoutSec $TimeoutSec | Select-Object -First 1
        if (!$row) { throw 'counter_empty' }
    } catch {
        $type=Initialize-Wtp20Native
        $total=$type::CpuLoad()
        if ($total -lt 0) { throw }
        return [pscustomobject]@{Load=[int][Math]::Round($total);Limit=$null;ClockGhz=$null;Source='GetSystemTimes'}
    }
    $load=if ($null -ne $row.PercentProcessorUtility) { [double]$row.PercentProcessorUtility } else { [double]$row.PercentProcessorTime }
    # Effective clock: base frequency times % Processor Performance, as Task Manager's speed.
    $clock=$null
    if ($row.ProcessorFrequency -and $null -ne $row.PercentProcessorPerformance) { $clock=[math]::Round([double]$row.ProcessorFrequency*[double]$row.PercentProcessorPerformance/100000,2) }
    [pscustomobject]@{Load=[int][math]::Round([math]::Min(100,[math]::Max(0,$load)));Limit=$(if ($null -ne $row.PercentPerformanceLimit) { [int]$row.PercentPerformanceLimit } else { $null });ClockGhz=$clock;Source='CIM'}
}

function Read-Wtp20MemorySample {
    # AUDIT: SC-05 - available memory as Windows reports it, not a sum of working sets.
    param($CimSession,[int]$TimeoutSec=5)
    $os=Get-Wtp20Cim -Class 'Win32_OperatingSystem' -Property FreePhysicalMemory,TotalVisibleMemorySize -CimSession $CimSession -TimeoutSec $TimeoutSec | Select-Object -First 1
    $total=[double]$os.TotalVisibleMemorySize*1KB
    $free=[double]$os.FreePhysicalMemory*1KB
    if ($total -le 0) { throw 'counter_empty' }
    [pscustomobject]@{FreePercent=[math]::Round(100.0*$free/$total,1);FreeGb=[math]::Round($free/1GB,2);UsedGb=[math]::Round(($total-$free)/1GB,1);TotalGb=[math]::Round($total/1GB,1)}
}

function Read-Wtp20GpuSample {
    # AUDIT: D-03 - GPU load as Task Manager shows it: each engine summed over processes, the
    # busiest engine wins. VRAM in use from the dedicated-usage counter. Both through CIM. No
    # engine at all (a virtual machine without a GPU) is "no data", never 0.
    param($CimSession,[int]$TimeoutSec=5)
    $engines=Get-Wtp20Cim -Class 'Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine' -Property Name,UtilizationPercentage -CimSession $CimSession -TimeoutSec $TimeoutSec
    $byEngine=@{}
    foreach ($row in $engines) {
        $m=[regex]::Match([string]$row.Name,'(luid_0x[0-9A-Fa-f]{8}_0x[0-9A-Fa-f]{8})_phys_(\d+)_eng_(\d+)')
        if (!$m.Success) { continue }
        $key=$m.Groups[1].Value.ToLowerInvariant()+'|'+$m.Groups[2].Value+'|'+$m.Groups[3].Value
        $byEngine[$key]=[double]$byEngine[$key]+[double]$row.UtilizationPercentage
    }
    if (!$byEngine.Count) { throw 'counter_empty' }
    $load=0.0
    foreach ($value in $byEngine.Values) { if ($value -gt $load) { $load=$value } }
    $used=$null
    try {
        foreach ($row in @(Get-Wtp20Cim -Class 'Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory' -Property Name,DedicatedUsage -CimSession $CimSession -TimeoutSec $TimeoutSec)) {
            $mb=[int]([double]$row.DedicatedUsage/1MB)
            if ($null -eq $used -or $mb -gt $used) { $used=$mb }
        }
    } catch { $used=$null }
    [pscustomobject]@{Load=[int][math]::Round([math]::Min(100,$load));VramUsedMb=$used;Engines=$byEngine.Count}
}

function Read-Wtp20DiskSample {
    # AUDIT: NF-01 - disk activity as Task Manager shows it (100 minus % idle time, the busiest
    # disk) and the transfer of all disks in MB/s.
    param($CimSession,[int]$TimeoutSec=5)
    $rows=Get-Wtp20Cim -Class 'Win32_PerfFormattedData_PerfDisk_PhysicalDisk' -Property Name,PercentIdleTime,DiskReadBytesPersec,DiskWriteBytesPersec -CimSession $CimSession -TimeoutSec $TimeoutSec
    $active=$null
    $bytes=0.0
    foreach ($row in $rows) {
        if ([string]$row.Name -eq '_Total') { $bytes=[double]$row.DiskReadBytesPersec+[double]$row.DiskWriteBytesPersec; continue }
        $busy=100-[double]$row.PercentIdleTime
        if ($null -eq $active -or $busy -gt $active) { $active=$busy }
    }
    if ($null -eq $active) { throw 'counter_empty' }
    [pscustomobject]@{Active=[int][math]::Round([math]::Min(100,[math]::Max(0,$active)));MBps=[math]::Round($bytes/1MB,1)}
}

function Read-Wtp20NetworkSample {
    # AUDIT: NF-01 - download and upload of the busiest network adapter, in megabits per second.
    # The busiest one, not a sum: virtual adapters (WSL, Hyper-V) repeat the physical traffic.
    param($CimSession,[int]$TimeoutSec=5)
    $rows=Get-Wtp20Cim -Class 'Win32_PerfFormattedData_Tcpip_NetworkInterface' -Property Name,BytesReceivedPersec,BytesSentPersec -CimSession $CimSession -TimeoutSec $TimeoutSec
    if (!$rows.Count) { throw 'counter_empty' }
    $best=$null
    foreach ($row in $rows) {
        $down=[double]$row.BytesReceivedPersec
        $up=[double]$row.BytesSentPersec
        if ($null -eq $best -or ($down+$up) -gt $best.Sum) { $best=@{Sum=$down+$up;Down=$down;Up=$up;Name=[string]$row.Name} }
    }
    [pscustomobject]@{DownMbps=[math]::Round($best.Down*8/1000000,2);UpMbps=[math]::Round($best.Up*8/1000000,2);Adapter=$best.Name}
}

function Get-Wtp20PowerCapabilities {
    # AUDIT: D-17 - Modern Standby (AoAc), lid and batteries from SYSTEM_POWER_CAPABILITIES.
    $type=Initialize-Wtp20Native
    $raw=[string]$type::PowerCapabilities()
    if (!$raw) { return $null }
    $parts=$raw.Split('|')
    [pscustomobject]@{ModernStandby=($parts[0] -eq '1');Lid=($parts[1] -eq '1');Batteries=($parts[2] -eq '1')}
}

function Read-Wtp20PowerSample {
    # AUDIT: NF-01 NF-04 - power source, battery, battery saver, active plan and power mode
    # through the power API (no powercfg text, Z-03).
    $type=Initialize-Wtp20Native
    $status=([string]$type::ReadPowerStatus()).Split('|')
    $plan=([string]$type::ActivePlan()).Split([char[]]'|',2)
    $mode=[string]$type::PowerMode()
    [pscustomobject]@{
        Source=$(switch ($status[0]) { '1' {'ac'} '0' {'battery'} default {'unknown'} })
        Percent=$(if ($status.Count -ge 2 -and $status[1] -match '^\d+$' -and [int]$status[1] -le 100) { [int]$status[1] } else { $null })
        Saver=($status.Count -ge 3 -and $status[2] -eq '1')
        PlanGuid=$(if ($plan[0]) { $plan[0] } else { $null })
        PlanName=$(if ($plan.Count -ge 2) { $plan[1] } else { $null })
        Mode=$(if ($mode) { $mode } else { $null })
    }
}

function Get-Wtp20NvidiaSmiPath {
    foreach ($candidate in @((Join-Path ([Environment]::SystemDirectory) 'nvidia-smi.exe'),(Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'NVIDIA Corporation\NVSMI\nvidia-smi.exe'))) {
        if ($candidate -and [IO.File]::Exists($candidate)) { return $candidate }
    }
    return $null
}

function Read-Wtp20GpuTemperature {
    # AUDIT: D-04 - GPU temperature from the graphics kernel (D3DKMT, WDDM 2.4 and later); with
    # no reading there, nvidia-smi when present. No CPU temperature: Windows has no reliable
    # source for it without a vendor driver.
    param([switch]$AllowTool)
    $type=Initialize-Wtp20Native
    $best=$null
    foreach ($entry in @($type::GpuTemperatures())) {
        $parts=([string]$entry).Split('=')
        if ($parts.Count -ne 2) { continue }
        $value=[double]$parts[1]/10
        if ($null -eq $best -or $value -gt $best) { $best=$value }
    }
    if ($null -ne $best) { return [pscustomobject]@{Celsius=[math]::Round($best,0);Source='D3DKMT'} }
    if ($AllowTool) {
        $tool=Get-Wtp20NvidiaSmiPath
        if ($tool) {
            $text=Invoke-Wtp20Tool -Path $tool -Arguments '--query-gpu=temperature.gpu --format=csv,noheader,nounits' -TimeoutMs 3000
            $values=@(([string]$text -split '\r?\n') | Where-Object { $_ -match '^\s*\d+\s*$' } | ForEach-Object { [double]$_.Trim() })
            if ($values.Count) { return [pscustomobject]@{Celsius=($values | Measure-Object -Maximum).Maximum;Source='nvidia-smi'} }
        }
    }
    return $null
}

function Get-Wtp20RefreshRates {
    # AUDIT: D-06 - refresh rate per monitor from EnumDisplaySettings (current mode).
    $type=Initialize-Wtp20Native
    @($type::RefreshRates() | ForEach-Object {
        $parts=([string]$_).Split('|')
        [pscustomobject]@{Device=$parts[0];Resolution=$parts[1];Hertz=[int]$parts[2]}
    })
}

function Add-Wtp20History([object[]]$History,[double]$Value) {
    # AUDIT: NF-01 - chart points use their own timestamp, including when a counter skips a cycle.
    $now=[DateTime]::UtcNow.Ticks
    $cutoff=$now-[TimeSpan]::FromSeconds(60).Ticks
    return ,(@($History | Where-Object { $_ -and $_.Ticks -ge $cutoff })+@([pscustomobject]@{Ticks=$now;Value=$Value}))
}

function Write-Wtp20GameSample {
    # AUDIT: L-03 - one UTF-8 CSV per session. A line is flushed before the next sample.
    param([hashtable]$Sync,[string]$Path)
    $row=[ordered]@{Utc=[DateTime]::UtcNow.ToString('o')}
    $now=[DateTime]::UtcNow.Ticks
    foreach ($metric in @(
        @{Name='CpuPercent';Key='Cpu';Stamp='CpuAt';Seconds=3}
        @{Name='RamUsedGB';Key='RamUsedGb';Stamp='RamAt';Seconds=3}
        @{Name='GpuPercent';Key='Gpu';Stamp='GpuAt';Seconds=6}
        @{Name='VramUsedMB';Key='VramUsedMb';Stamp='GpuAt';Seconds=6}
        @{Name='GpuTempC';Key='GpuTemp';Stamp='GpuTempAt';Seconds=15}
        @{Name='DiskMBps';Key='DiskMBps';Stamp='DiskAt';Seconds=6}
        @{Name='DownloadMbps';Key='NetDown';Stamp='NetAt';Seconds=6}
        @{Name='UploadMbps';Key='NetUp';Stamp='NetAt';Seconds=6}
    )) {
        $at=$Sync[$metric.Stamp]
        $value=$Sync[$metric.Key]
        $row[$metric.Name]=if ($at -and $null -ne $value -and $now-[long]$at -le [TimeSpan]::FromSeconds($metric.Seconds).Ticks) {
            ([double]$value).ToString([Globalization.CultureInfo]::InvariantCulture)
        } else { '' }
    }
    $encoding=[Text.UTF8Encoding]::new($false)
    if (![IO.File]::Exists($Path)) { [IO.File]::AppendAllText($Path,($row.Keys -join ',')+[Environment]::NewLine,$encoding) }
    [IO.File]::AppendAllText($Path,($row.Values -join ',')+[Environment]::NewLine,$encoding)
}

function Start-Wtp20Sampler {
    # AUDIT: D-01 D-18 NF-01 Z-04 - one background runspace started with the window. It reads
    # every 1 s (CPU, memory), 2 s (GPU load, VRAM, temperature, disk, network), 3 s (running
    # game), 5 s (power source, plan, power mode) and 10 s (refresh rates) into a synchronized
    # hashtable; the window only reads that table, so a slow counter never freezes it. Each value
    # carries its read time, so the window can mark old values. One local DCOM CIM session serves
    # every read; the first reading of each performance class is dropped because it is often 0.
    # $Sync['Paused'] (window minimized) stops the reads; $Sync['Stop'] ends the loop.
    # AUDIT: D-06 - a display-change message requests the next read; polling also covers older drivers.
    param([Parameter(Mandatory=$true)][hashtable]$Sync)
    $Sync.Started=[DateTime]::UtcNow.Ticks
    foreach ($name in @('HistCpu','HistRam','HistGpu','HistDisk','HistNet')) { $Sync[$name]=[object[]]@() }
    $cim=$null
    try { $cim=New-CimSession -SessionOption (New-CimSessionOption -Protocol Dcom) -OperationTimeoutSec 5 -ErrorAction Stop } catch { $cim=$null }
    $Sync.CimProtocol=$(if ($cim) { 'DCOM' } else { 'default' })
    try { $Sync.Hardware=Get-Wtp20Hardware } catch { $Sync.Hardware=$null }
    try { $Sync.PowerCaps=Get-Wtp20PowerCapabilities } catch { $Sync.PowerCaps=$null }
    # AUDIT: NF-07 - read once; the window switches to read-only mode when this is true.
    try { $Sync.Domain=[bool](Test-Wtp20DomainMember) } catch { $Sync.Domain=$false }
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    $nvidia=[bool](Get-Wtp20NvidiaSmiPath)
    $warm=@{}
    # One read: 8 s for the very first query of a class (a cold counter provider can take ~5 s),
    # 2 s after that; the first good reading of a performance class is not published.
    $read={
        param([string]$Name,[scriptblock]$Reader,[bool]$DropFirst)
        $limit=$(if ($warm.ContainsKey($Name)) { 2 } else { 8 })
        try {
            $value=& $Reader $limit
            $first=!$warm.ContainsKey($Name)
            $warm[$Name]=$true
            $Sync.Remove($Name+'Error')
            if ($DropFirst -and $first) { return $null }
            return $value
        } catch {
            $warm[$Name]=$true
            $Sync[$Name+'Error']=Get-Wtp20CimErrorKind $_
            return $null
        }
    }
    $tick=0
    $traceId=''
    $tracePath=$null
    $refreshFacts=[DateTime]::MinValue
    try {
        # Index syntax: under StrictMode a missing key read as a property throws on this table.
        while (!$Sync['Stop']) {
            $began=[DateTime]::UtcNow
            $record=$Sync['RecordGame']
            $gameActive=$false
            if ($record) {
                try {
                    $game=Get-Process -Id $record.Pid -ErrorAction Stop
                    $gameActive=$game.StartTime.ToUniversalTime().Ticks -eq $record.Started
                } catch { $gameActive=$false }
            }
            if ($Sync['Paused'] -and !$gameActive) {
                $Sync.Heartbeat=$began.Ticks
                Start-Sleep -Milliseconds 500
                continue
            }
            $cpu=& $read 'Cpu' { param($s) Read-Wtp20CpuSample -CimSession $cim -TimeoutSec $s } $true
            if ($cpu) {
                $Sync.Cpu=$cpu.Load
                $Sync.CpuSource=$cpu.Source
                $Sync.CpuLimit=$cpu.Limit
                $Sync.CpuClock=$cpu.ClockGhz
                $Sync.CpuAt=[DateTime]::UtcNow.Ticks
                $Sync.HistCpu=Add-Wtp20History $Sync.HistCpu $cpu.Load
            }
            $memory=& $read 'Ram' { param($s) Read-Wtp20MemorySample -CimSession $cim -TimeoutSec $s } $false
            if ($memory) {
                $Sync.RamFree=$memory.FreePercent
                $Sync.RamUsedGb=$memory.UsedGb
                $Sync.RamTotalGb=$memory.TotalGb
                $Sync.RamAt=[DateTime]::UtcNow.Ticks
                $Sync.HistRam=Add-Wtp20History $Sync.HistRam (100-$memory.FreePercent)
            }
            if ($tick % 2 -eq 0) {
                $gpu=& $read 'Gpu' { param($s) Read-Wtp20GpuSample -CimSession $cim -TimeoutSec $s } $true
                if ($gpu) {
                    $Sync.Gpu=$gpu.Load
                    $Sync.VramUsedMb=$gpu.VramUsedMb
                    $Sync.GpuAt=[DateTime]::UtcNow.Ticks
                    $Sync.HistGpu=Add-Wtp20History $Sync.HistGpu $gpu.Load
                }
                try {
                    $temperature=Read-Wtp20GpuTemperature -AllowTool:($nvidia -and $tick % 6 -eq 0)
                    if ($temperature) {
                        $Sync.GpuTemp=$temperature.Celsius
                        $Sync.GpuTempSource=$temperature.Source
                        $Sync.GpuTempAt=[DateTime]::UtcNow.Ticks
                    }
                } catch { $Sync.GpuTempError=$_.Exception.Message }
                $disk=& $read 'Disk' { param($s) Read-Wtp20DiskSample -CimSession $cim -TimeoutSec $s } $true
                if ($disk) {
                    $Sync.Disk=$disk.Active
                    $Sync.DiskMBps=$disk.MBps
                    $Sync.DiskAt=[DateTime]::UtcNow.Ticks
                    $Sync.HistDisk=Add-Wtp20History $Sync.HistDisk $disk.Active
                }
                $net=& $read 'Net' { param($s) Read-Wtp20NetworkSample -CimSession $cim -TimeoutSec $s } $true
                if ($net) {
                    $Sync.NetDown=$net.DownMbps
                    $Sync.NetUp=$net.UpMbps
                    $Sync.NetAt=[DateTime]::UtcNow.Ticks
                    $Sync.HistNet=Add-Wtp20History $Sync.HistNet ($net.DownMbps+$net.UpMbps)
                }
            }
            if ($tick % 3 -eq 0) {
                try { $Sync.Games=@(Get-Wtp20RunningGames -SessionId $session); $Sync.GamesAt=[DateTime]::UtcNow.Ticks }
                catch { $Sync.GamesError=$_.Exception.Message }
            }
            if ($tick % 5 -eq 0) {
                try { $Sync.Power=Read-Wtp20PowerSample; $Sync.PowerAt=[DateTime]::UtcNow.Ticks }
                catch { $Sync.PowerError=$_.Exception.Message }
            }
            if ($began -ge $refreshFacts -or $Sync['RefreshFacts']) {
                # AUDIT: L-04 - refresh dashboard facts in the sampler, independently of the score.
                $refreshFacts=$began.AddMinutes(5)
                $Sync.RefreshFacts=$false
                try { $Sync.Hardware=Get-Wtp20Hardware } catch { $null=$_ }
                $startup=try { (Get-Wtp20StartupEntries).Enabled } catch { $null }
                $restart=try { Get-Wtp20RestartRequired } catch { $null }
                $Sync.Facts=[pscustomobject]@{Restart=$restart;ProcessCount=@(Get-Process -ErrorAction SilentlyContinue).Count;Startup=$startup}
            }
            if ($tick % 30 -eq 0) {
                try {
                    $Sync.TimedDebloatPending=[bool]@(Get-Wtp20TimedDebloatHistory | Where-Object {
                        $_.State -in @('applying','recovery-required','damaged') -or
                        ($_.State -eq 'active' -and [DateTimeOffset]::Parse($_.DueUtc,[Globalization.CultureInfo]::InvariantCulture) -le [DateTimeOffset]::UtcNow)
                    }).Count
                } catch { $Sync.TimedDebloatPending=$true }
            }
            if ($tick % 10 -eq 0 -or $Sync['RefreshDisplays']) {
                $Sync.RefreshDisplays=$false
                try { $Sync.Displays=@(Get-Wtp20RefreshRates); $Sync.DisplaysAt=[DateTime]::UtcNow.Ticks }
                catch { $Sync.DisplaysError=$_.Exception.Message }
            }
            if ($gameActive) {
                try {
                    if ($traceId -ne $record.Id) {
                        $target=Get-Wtp20StatePath ('game-measurements\'+$record.Id+'.csv')
                        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $target))
                        $traceId=$record.Id
                        $tracePath=$target
                    }
                    Write-Wtp20GameSample -Sync $Sync -Path $tracePath
                } catch { $Sync['GameLogError']=$_.Exception.Message }
            }
            $Sync.Heartbeat=[DateTime]::UtcNow.Ticks
            $tick++
            # AUDIT: RC2-04 - keep the full cadence during game recording.
            $period=if ($gameActive) { 1000 } elseif ($Sync['Quiet']) { 4000 } else { 2000 }
            $wait=$period-[int]([DateTime]::UtcNow-$began).TotalMilliseconds
            if ($wait -lt 200) { $wait=200 }
            while ($wait -gt 0 -and !$Sync['Stop']) { Start-Sleep -Milliseconds ([math]::Min(500,$wait)); $wait-=500 }
        }
    } finally {
        if ($cim) { Remove-CimSession -CimSession $cim -ErrorAction SilentlyContinue }
    }
}

function Get-Wtp20SamplerCpuAverage {
    # AUDIT: SC-04 - telemetry uses a 10-second CPU average, not one instant reading.
    param([hashtable]$Sync)
    if (!$Sync -or !$Sync.ContainsKey('CpuAt') -or !$Sync.ContainsKey('HistCpu')) { return $null }
    # AUDIT: RC2-04 - the sampler reads every 2 s on the dashboard and every 4 s elsewhere, so a fresh
    # reading is at most about 5 s old and 10 s hold 2 to 5 readings.
    if (([DateTime]::UtcNow.Ticks-[long]$Sync.CpuAt) -gt [TimeSpan]::FromSeconds(6).Ticks) { return $null }
    $cutoff=[DateTime]::UtcNow.Ticks-[TimeSpan]::FromSeconds(10).Ticks
    $values=@($Sync.HistCpu | Where-Object { $_.Ticks -ge $cutoff } | ForEach-Object Value)
    if ($values.Count -lt 2) { return $null }
    return [math]::Round(($values | Measure-Object -Average).Average,1)
}
