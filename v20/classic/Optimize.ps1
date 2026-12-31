# Part of v20\classic: v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1),
# from the WinTunePro 19 files scripts\optimize.ps1, scripts\engine_v18.ps1 (MIG-09 changes are marked AUDIT).

# WinTunePro module - dot-sourced into the main process (shared $script: state). Do not run directly.

function Get-HardwareProfile {
    <#
    .SYNOPSIS
        Zbiera profil sprzętowy maszyny — używany do dynamicznych decyzji w tweakach.
    .NOTES
        v16.9.9-test-v9: hardened for broken WMI/CIM/Storage providers. The function should
        return a conservative fallback object instead of aborting the optimizer when a machine
        has damaged WMI, restricted policies, or missing Get-PhysicalDisk support.
    #>
    param([switch]$Refresh)
    if (-not $Refresh -and (Get-Variable -Name WtpHardwareCache -Scope Script -ErrorAction SilentlyContinue)) {
        if ($script:WtpHardwareCache -and ((Get-Date) - $script:WtpHardwareCacheAt).TotalSeconds -lt 60) { return $script:WtpHardwareCache }
    }
    $cpu = $null; $os = $null; $cs = $null; $gpu = $null; $disks = @(); $battery = $null
    try { $cpu = Get-CimInstance -OperationTimeoutSec 30 Win32_Processor -ErrorAction Stop | Select-Object -First 1 } catch { try { Write-Log ("Get-HardwareProfile: CPU CIM skipped: " + $_.Exception.Message) } catch { $null = $_ } }
    try { $os  = Get-CimInstance -OperationTimeoutSec 30 Win32_OperatingSystem -ErrorAction Stop } catch { try { Write-Log ("Get-HardwareProfile: OS CIM skipped: " + $_.Exception.Message) } catch { $null = $_ } }
    try { $cs  = Get-CimInstance -OperationTimeoutSec 30 Win32_ComputerSystem -ErrorAction Stop } catch { try { Write-Log ("Get-HardwareProfile: ComputerSystem CIM skipped: " + $_.Exception.Message) } catch { $null = $_ } }
    try { $gpu = @(Get-CimInstance -OperationTimeoutSec 30 Win32_VideoController -ErrorAction Stop | Where-Object { $_.Name }) } catch { try { Write-Log ("Get-HardwareProfile: GPU CIM skipped: " + $_.Exception.Message) } catch { $null = $_ } }
    try { $disks = @(Get-PhysicalDisk -ErrorAction Stop) } catch { try { Write-Log ("Get-HardwareProfile: PhysicalDisk skipped: " + $_.Exception.Message) } catch { $null = $_ }; $disks = @() }
    try { $battery = Get-CimInstance -OperationTimeoutSec 30 Win32_Battery -ErrorAction SilentlyContinue } catch { $battery = $null }

    $totalRAM = 0
    try { if ($cs -and $cs.TotalPhysicalMemory) { $totalRAM = [math]::Round(([double]$cs.TotalPhysicalMemory) / 1GB, 1) } } catch { $totalRAM = 0 }

    $cores = 1
    try { if ($cpu -and $cpu.NumberOfCores) { $cores = [int]$cpu.NumberOfCores } } catch { $cores = 1 }
    if ($cores -lt 1) { $cores = 1 }

    $logical = $cores
    try { if ($cpu -and $cpu.NumberOfLogicalProcessors) { $logical = [int]$cpu.NumberOfLogicalProcessors } } catch { $logical = $cores }
    if ($logical -lt $cores) { $logical = $cores }

    $gpuName = ''
    try { if (@($gpu).Count -gt 0) { $gpuName = (@($gpu | ForEach-Object { [string]$_.Name }) -join ' / ') } } catch { $gpuName = '' }
    $isNvidia = $gpuName -match 'NVIDIA|GeForce|RTX|GTX'
    $isAmd    = $gpuName -match 'AMD|Radeon|RX\s'
    $isIntel  = $gpuName -match 'Intel.*Graphics|Arc'

    $sysDisk = $null
    try {
        $systemDrive = [IO.Path]::GetPathRoot([Environment]::SystemDirectory).Substring(0,1)
        $disk = Get-Partition -DriveLetter $systemDrive -ErrorAction Stop | Get-Disk -ErrorAction Stop
        $matchingDisks = @($disks | Where-Object { [string]$_.DeviceId -eq [string]$disk.Number })
        if ($matchingDisks.Count -eq 1) { $sysDisk = $matchingDisks[0] }
    } catch { $sysDisk = $null }
    $isSSD = $false
    try { $isSSD = [bool]($sysDisk -and ($sysDisk.MediaType -match 'SSD|NVMe|Solid')) } catch { $isSSD = $false }

    $gpuDriverAgeDays = $null
    try {
        if ($gpu -and $gpu.DriverDate) {
            $driverDate = $gpu.DriverDate
            if (-not ($driverDate -is [datetime])) { $driverDate = [Management.ManagementDateTimeConverter]::ToDateTime([string]$gpu.DriverDate) }
            $gpuDriverAgeDays = [math]::Round(((Get-Date) - $driverDate).Days, 0)
        }
    } catch { $gpuDriverAgeDays = $null }

    $hasHT = $logical -gt $cores
    $isOldGpuDriver = $false
    try { $isOldGpuDriver = ($null -ne $gpuDriverAgeDays -and $gpuDriverAgeDays -gt 180) } catch { $isOldGpuDriver = $false }

    $script:WtpHardwareCache = [PSCustomObject]@{
        CPUName           = if ($cpu -and $cpu.Name) { [string]$cpu.Name } else { 'Unknown CPU' }
        Cores             = $cores
        LogicalProcessors = $logical
        HasHyperThreading = $hasHT
        IsHighEndCPU      = $cores -ge 8
        TotalRAM_GB       = $totalRAM
        IsLowRAM          = ($totalRAM -gt 0 -and $totalRAM -lt 16)
        IsMidRAM          = ($totalRAM -ge 16 -and $totalRAM -lt 32)
        IsHighRAM         = ($totalRAM -ge 32)
        GPUName           = $gpuName
        IsNvidia          = $isNvidia
        IsAmd             = $isAmd
        IsIntelGPU        = $isIntel
        GPUDriverAgeDays  = $gpuDriverAgeDays
        IsOldGPUDriver    = $isOldGpuDriver
        IsSSD             = $isSSD
        IsLaptop          = [bool]$battery
        SystemDiskKnown   = ($null -ne $sysDisk)
    }
    $script:WtpHardwareCacheAt = Get-Date
    return $script:WtpHardwareCache
}

function Get-TweakSafetyBucket {
    param(
        [Parameter(Mandatory)][string]$Risk,
        [string[]]$AvoidOn = @(),
        [string[]]$RecommendedFor = @()
    )

    if ($Risk -eq 'Experimental') { return 'Experimental' }
    if ($Risk -eq 'High') { return 'HighRisk' }
    if ($AvoidOn.Count -gt 0 -or $RecommendedFor.Count -gt 0) { return 'Conditional' }
    return 'Safe'
}

function Add-TweakMetadata {
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][ValidateSet('Low','Medium','High','Experimental')][string]$Risk,
        [Parameter(Mandatory)][ValidateSet('Strong','Medium','Weak')][string]$Evidence,
        [string[]]$RecommendedFor = @(),
        [string[]]$AvoidOn = @(),
        [ValidateSet('Safe','Conditional','Experimental','HighRisk')][string]$Bucket = '',
        [switch]$RequiresRestart,
        [string]$Notes = ''
    )

    $existing = @($script:Manifest.Tweaks) | Where-Object { $_.Id -eq $Id }
    if ($existing) { return }

    if (-not $Bucket) {
        $Bucket = Get-TweakSafetyBucket -Risk $Risk -AvoidOn $AvoidOn -RecommendedFor $RecommendedFor
    }

    $script:Manifest.Tweaks += [ordered]@{
        Id              = $Id
        Name            = $Name
        Category        = $Category
        Bucket          = $Bucket
        Risk            = $Risk
        Evidence        = $Evidence
        RecommendedFor  = $RecommendedFor
        AvoidOn         = $AvoidOn
        RequiresRestart = [bool]$RequiresRestart
        Notes           = $Notes
    }
}

function Add-SmartDecision {
    param(
        [Parameter(Mandatory)][string]$TweakId,
        [Parameter(Mandatory)][ValidateSet('Allow','Skip','Warn')][string]$Decision,
        [Parameter(Mandatory)][string]$Reason
    )
    if ($script:Manifest -and $script:Manifest.Contains('SmartDecisions')) {
        $script:Manifest.SmartDecisions += [ordered]@{
            Id=$TweakId; Decision=$Decision; Reason=$Reason; Timestamp=(Get-Date).ToString('o')
        }
    }
}

function Confirm-WtpEligibilityContext {
    # Menu modules (Hardening [16], OEM, Boot) reach the eligibility layer before
    # the main pipeline populates Manifest.Environment and HWProfile. Initialize
    # both lazily here, otherwise a direct menu entry crashes under StrictMode
    # with "property 'IsLaptop' cannot be found".
    $envReady = $false
    try {
        $environmentObject = $script:Manifest.Environment
        if ($environmentObject -is [System.Collections.IDictionary]) { $envReady = $environmentObject.Contains('IsLaptop') }
        elseif ($null -ne $environmentObject) { $envReady = ($null -ne $environmentObject.PSObject.Properties['IsLaptop']) }
    } catch { $envReady = $false }
    if (-not $envReady) {
        try { $script:Manifest.Environment = Get-SystemEnvironment } catch { $null = $_ }
    }
    if ($null -eq $script:HWProfile) {
        try { $script:HWProfile = Get-HardwareProfile } catch { $null = $_ }
    }
}

function Get-SmartTweakDecision {
    param([Parameter(Mandatory)][string]$TweakId)
    if (-not $script:SmartModeEnabled) { return [PSCustomObject]@{ Allow=$true; Level='Allow'; Reason='Smart Mode wylaczony przez -DisableSmartMode' } }
    Confirm-WtpEligibilityContext
    $envInfo = $script:Manifest.Environment
    $hw = $script:HWProfile
    $isLaptop = [bool]$envInfo.IsLaptop
    $onBattery = $isLaptop -and -not [bool]$script:LaptopOnAC
    $dedicatedGpu = $false
    if ($hw) { $dedicatedGpu = [bool]($hw.IsNvidia -or $hw.IsAmd) }

    switch ($TweakId) {
        'VBSDisable' {
            if ($isLaptop) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: laptop - VBS/HVCI zostawiam dla bezpieczenstwa'} }
            if ($envInfo.IsDomainJoined -or $envInfo.IsMDMManaged) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: komputer zarzadzany firmowo - nie wylaczam VBS/HVCI'} }
            if ($envInfo.BitLockerSystemDrive) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: BitLocker aktywny - nie obnizam izolacji kernela'} }
            if ($envInfo.HyperV) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: Hyper-V/virtualization aktywne - VBS moze byc wymagane'} }
            if ($envInfo.WSL) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: WSL aktywny - nie ruszam VBS/HVCI'} }
            if ($envInfo.IsInsiderPreview -and $OptimizerProfile -ne 'Maximum') { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: Insider Preview - VBS/HVCI zostawiam dla stabilnosci builda'} }
        }
        'GlobalTimer' {
            if ($onBattery) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: laptop na baterii - timer 0.5ms zwieksza pobor energii'} }
            if ($isLaptop -and $OptimizerProfile -notin @('Gaming','Maximum')) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: laptop - timer 0.5ms tylko dla Gaming/Maximum na AC'} }
        }
        'NetworkDriverTuning' {
            if ($isLaptop) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: laptop - pomijam agresywny tuning sterownikow sieciowych'} }
            try {
                $up = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
                $wifi = @($up | Where-Object { $_.InterfaceDescription -match 'Wi-?Fi|Wireless|802\.11|WLAN' })
                $eth  = @($up | Where-Object { $_.InterfaceDescription -match 'Ethernet|Realtek|Intel|Killer|I2[0-9]{2}' })
                if ($wifi.Count -gt 0 -and $eth.Count -eq 0) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: aktywne tylko Wi-Fi - tuning NIC zostawiam bez zmian'} }
            } catch { $null = $_ }
        }
        'GPUMsiMode' {
            if (-not $dedicatedGpu) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: brak dedykowanego GPU - MSI mode nie ma sensu'} }
            if ($isLaptop) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: laptop - GPU MSI mode jest zbyt ryzykowny'} }
            $compat = @(Test-V14HighRiskCompatibilityContext)
            if ($compat.Count -gt 0) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason="Smart Mode: konflikt kompatybilnosci ($($compat -join '; '))"} }
        }
        'HAGS' {
            if (-not $dedicatedGpu) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: brak NVIDIA/AMD GPU - HAGS pomijam'} }
            if ($onBattery) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: laptop na baterii - HAGS pomijam'} }
        }
        'MPODisable' {
            $compat = @(Test-V14HighRiskCompatibilityContext)
            if ($compat.Count -gt 0) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason="Smart Mode: zostawiam MPO przez aktywne narzedzia/anti-cheat ($($compat -join '; '))"} }
            try {
                $overlay = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'Discord|NVIDIA|RTSS|MSIAfterburner|Overwolf|SteamWebHelper' } | Select-Object -First 1
                if (-not $overlay) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: brak typowych overlayi - MPO disable pomijam'} }
            } catch { $null = $_ }
        }
        'Coolbits' {
            $compat = @(Test-V14HighRiskCompatibilityContext)
            if ($compat.Count -gt 0) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason="Smart Mode: pomijam Coolbits przez aktywne narzedzia/anti-cheat ($($compat -join '; '))"} }
            if ($isLaptop) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: laptop - Coolbits pomijam'} }
        }
        'ShaderCacheCleanup' {
            if (-not $dedicatedGpu) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: brak NVIDIA/AMD GPU cache do czyszczenia'} }
            if ($OptimizerProfile -notin @('Gaming','Maximum') -and -not $EnableExperimentalTweaks) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: nie czyszcze shader cache w Safe/Balanced - pierwszy start gier moze miec stutter'} }
        }
        'DefenderGameExclusion' {
            if ($GameFolder) {
                $unsafe = Test-PathIsUnsafeDefenderExclusion -Path $GameFolder
                if ($unsafe) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason="Smart Mode: Defender exclusion zablokowane ($unsafe)"} }
            }
        }
        'UltimatePerformance' {
            if ($onBattery) { return [PSCustomObject]@{Allow=$false;Level='Skip';Reason='Smart Mode: laptop na baterii - Ultimate/High Performance pomijam'} }
        }
    }
    return [PSCustomObject]@{ Allow=$true; Level='Allow'; Reason='Smart Mode: OK dla tego komputera' }
}

function Test-TweakEligibility {
    param(
        [Parameter(Mandatory)][string]$TweakId,
        [string[]]$AvoidOn = @(),
        [switch]$RequireExperimental,
        [switch]$RequireDesktop,
        [switch]$RequireAC,
        [switch]$RequireDedicatedGpu,
        [switch]$BlockOnDomain,
        [switch]$BlockOnMDM,
        [switch]$BlockOnHyperV,
        [switch]$BlockOnBitLocker,
        [switch]$BlockOnLaptop
    )

    $reasons = New-Object System.Collections.Generic.List[string]
    Confirm-WtpEligibilityContext
    $envInfo = $script:Manifest.Environment
    $hw = $script:HWProfile

    if ($RequireExperimental -and -not $EnableExperimentalTweaks) { $reasons.Add('wymaga -EnableExperimentalTweaks') }
    if ($RequireDesktop -and $envInfo.IsLaptop) { $reasons.Add('tylko desktop') }
    if ($RequireAC) {
        $acState = Get-WtpAcPowerState
        $script:LaptopOnAC = [bool]$acState.OnAC
        if (-not $acState.OnAC) {
            $reasons.Add(('wymaga zasilania AC (wykrywanie: {0})' -f $acState.Source))
        }
    }
    if ($BlockOnLaptop -and $envInfo.IsLaptop) { $reasons.Add('pomijam na laptopie') }
    if ($RequireDedicatedGpu -and $hw -and $hw.IsIntelGPU -and -not $hw.IsNvidia -and -not $hw.IsAmd) { $reasons.Add('wymaga dedykowanego GPU') }
    if ($BlockOnDomain -and $envInfo.IsDomainJoined) { $reasons.Add('system w domenie') }
    if ($BlockOnMDM -and $envInfo.IsMDMManaged) { $reasons.Add('system zarzadzany przez MDM/Intune') }
    if ($BlockOnHyperV -and $envInfo.HyperV) { $reasons.Add('Hyper-V wlaczony') }
    if ($BlockOnBitLocker -and $envInfo.BitLockerSystemDrive) { $reasons.Add('BitLocker aktywny') }

    foreach ($flag in $AvoidOn) {
        switch ($flag) {
            'Laptop' { if ($envInfo.IsLaptop) { $reasons.Add('AvoidOn: Laptop') } }
            'Domain' { if ($envInfo.IsDomainJoined) { $reasons.Add('AvoidOn: Domain') } }
            'MDM' { if ($envInfo.IsMDMManaged) { $reasons.Add('AvoidOn: MDM') } }
            'HyperV' { if ($envInfo.HyperV) { $reasons.Add('AvoidOn: HyperV') } }
            'BitLocker' { if ($envInfo.BitLockerSystemDrive) { $reasons.Add('AvoidOn: BitLocker') } }
        }
    }

    $smart = @(Get-SmartTweakDecision -TweakId $TweakId)
    if (-not $smart.Allow) { $reasons.Add($smart.Reason) }
    elseif ($smart.Level -eq 'Warn') { Add-SmartDecision -TweakId $TweakId -Decision Warn -Reason $smart.Reason }

    if ($reasons.Count -gt 0) {
        $reasonText = ($reasons -join ', ')
        Add-SmartDecision -TweakId $TweakId -Decision Skip -Reason $reasonText
        Write-Log (UI "${TweakId}: pominiety ($reasonText)." "${TweakId}: skipped ($reasonText).") -Level 'WARN'
        Write-Status "  SKIP: $TweakId — $reasonText" 'Yellow'
        $script:Manifest.Notes += "$TweakId skipped: $reasonText"
        $script:Manifest.SkippedTweaks += [ordered]@{ Id=$TweakId; Reason=$reasonText; Timestamp=(Get-Date).ToString('o') }
        $script:SkippedCount++
        return $false
    }

    return $true
}

function Get-WtpDefaultProfileHive {
    # AUDIT: Z-12 - the Default profile folder comes from ProfileList (Windows on another drive or a
    # moved profiles folder), not from a fixed C: path.
    $folder = $null
    try { $folder = [string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -Name Default -ErrorAction Stop).Default } catch { $folder = $null }
    if ([string]::IsNullOrWhiteSpace($folder)) { $folder = Join-Path ([IO.Path]::GetPathRoot([Environment]::SystemDirectory)) 'Users\Default' }
    return (Join-Path ([Environment]::ExpandEnvironmentVariables($folder)) 'NTUSER.DAT')
}

function Invoke-ApplyTweaksToDefaultProfile {
    $defaultHive = Get-WtpDefaultProfileHive
    if (-not (Test-Path -LiteralPath $defaultHive)) {
        Write-Host (UI "Nie znaleziono $defaultHive - operacja przerwana." "$defaultHive not found - aborting.") -ForegroundColor Red
        return
    }
    $backupDir = Join-Path $script:BackupFolder 'DefaultProfile'
    New-DirectorySafe -Path $backupDir
    $backupFile = Join-Path $backupDir ("NTUSER.DAT.{0}.bak" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
    if ($DryRun) {
        Write-Host (UI "[DRYRUN] Skopiowalbym $backupFile i nadpisal wybrane klucze w hywie Default." "[DRYRUN] Would copy $backupFile and overwrite selected keys in the Default hive.") -ForegroundColor DarkGray
        return
    }
    try { Copy-Item -LiteralPath $defaultHive -Destination $backupFile -Force -ErrorAction Stop }
    catch {
        # AUDIT: RC3-14 - the exception is logged, not displayed.
        Write-Log "Default backup failed: $($_.Exception.Message)" -Level 'ERROR'
        Write-Host (UI 'Nie udało się utworzyć kopii profilu Default. Sprawdź dziennik.' 'Could not back up the Default profile. See the log.') -ForegroundColor Red
        return
    }
    $script:Manifest.NewUserProfile = @{ BackupFile = $backupFile }
    Save-Manifest
    Write-Host (UI "Kopia hywu Default: $backupFile" "Default hive backup: $backupFile") -ForegroundColor Green

    $hiveName = 'WTP_Default_' + [guid]::NewGuid().ToString('N')
    $keysToCopy = @(
        'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced',
        'Software\Microsoft\Windows\CurrentVersion\Explorer\ShellState'
    )
    $loaded = $false
    try {
        & "$env:SystemRoot\System32\reg.exe" load "HKU\$hiveName" $defaultHive 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'reg load failed' }
        $loaded = $true
        $tmp = Join-Path $backupDir ('export-' + [guid]::NewGuid().ToString('N') + '.reg')
        $applied = 0
        foreach ($k in $keysToCopy) {
            $srcPath = "HKCU:\$k"
            if (-not (Test-Path $srcPath)) { continue }
            Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue
            & "$env:SystemRoot\System32\reg.exe" export "HKCU\$k" $tmp /y 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path $tmp)) { throw 'Default-profile registry export failed.' }
            (Get-Content -Path $tmp -Raw) -replace [regex]::Escape("[HKEY_CURRENT_USER\$k"), "[HKEY_USERS\$hiveName\$k" | Set-Content -Path $tmp -Encoding Unicode
            & "$env:SystemRoot\System32\reg.exe" import $tmp 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw 'Default-profile registry import failed; restore the saved hive backup.' }
            $applied++
            Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue
        }
        Write-Log (UI "New-user profile: skopiowano $applied kluczy do Default hive." "New-user profile: copied $applied keys to the Default hive.") -Level 'CHANGE'
        Write-Host (UI "Skopiowano $applied kluczy do profilu Default." "Copied $applied keys to the Default profile.") -ForegroundColor Green
    } catch {
        Write-Log "Default profile copy failed: $($_.Exception.Message)" -Level 'ERROR'
        Write-Host (UI 'Błąd kopiowania do profilu Default. Sprawdź dziennik.' 'Error copying to the Default profile. See the log.') -ForegroundColor Red
    } finally {
        if ($loaded) {
            [gc]::Collect(); [gc]::WaitForPendingFinalizers()
            & "$env:SystemRoot\System32\reg.exe" unload "HKU\$hiveName" 2>&1 | Out-Null
        }
    }
    Write-Host (UI 'Uwaga: dziala tylko dla NOWYCH kont utworzonych po tej operacji.' 'Note: this only affects NEW accounts created after this operation.') -ForegroundColor Gray
}

function Invoke-RestoreDefaultProfile {
    param([string]$Confirmation)
    if ($DryRun) { Write-Host (UI '[DRYRUN] Przywracanie profilu Default pominiete.' '[DRYRUN] Default profile restore skipped.') -ForegroundColor Yellow; return }
    $backupDir = Join-Path $script:BackupFolder 'DefaultProfile'
    $backups = @(Get-ChildItem -Path $backupDir -Filter 'NTUSER.DAT.*.bak' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    if ($backups.Count -eq 0) {
        # Szukaj tez w innych sesjach tej samej maszyny
        $backups = @(Get-ChildItem -Path $script:RootFolder -Recurse -Filter 'NTUSER.DAT.*.bak' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    }
    if ($backups.Count -eq 0) { Write-Host (UI 'Brak kopii zapasowej profilu Default.' 'No Default profile backup found.') -ForegroundColor Yellow; return }
    $latest = $backups[0]
    Assert-WtpLegacyTrustedItem -Path $latest.FullName
    Write-Host (UI "Znaleziono kopie: $($latest.FullName)" "Found backup: $($latest.FullName)") -ForegroundColor Cyan
    $cf=if ($PSBoundParameters.ContainsKey('Confirmation')) { $Confirmation } else { (Read-WtpInput (UI 'Przywrocic ta kopie? Wpisz YES' 'Restore this backup? Type YES')).Trim().ToUpper() }
    if ($cf -ne 'YES') { Write-Host (UI 'Anulowano.' 'Cancelled.') -ForegroundColor Yellow; return }
    try {
        Copy-Item -Path $latest.FullName -Destination (Get-WtpDefaultProfileHive) -Force -ErrorAction Stop
        Write-Host (UI 'Profil Default przywrocony.' 'Default profile restored.') -ForegroundColor Green
    } catch {
        Write-Log "Default restore failed: $($_.Exception.Message)" -Level 'ERROR'
        Write-Host (UI 'Nie udało się przywrócić profilu Default. Sprawdź dziennik.' 'Default profile restore failed. See the log.') -ForegroundColor Red
    }
}

# ============================================================
# WinTunePro v18 integrated tools - main panel module
# Loaded as a normal WinTunePro module. It routes the legacy main panel
# into the new v18 engine without replacing the whole UI yet.
# ============================================================

function Get-WtpEngineTrustedHash {
    # AUDIT: MIG-09 - one hash check for every runtime file: the package list (Assert-Wtp18CliFileHash).
    param([string]$Path, [string]$ProjectRoot)
    Assert-Wtp18CliFileHash -Path $Path | Out-Null
    return $true
}

function Import-WtpEngineV18Safe {
    $projectRoot = $script:WtpClassicProjectRoot
    # AUDIT: MIG-09 - the engine and hardening modules load from their v20 folders.
    $enginePath = Join-Path $projectRoot 'engine\WinTunePro.Engine.V18.psm1'
    if (-not (Test-Path -LiteralPath $enginePath)) { throw ((UI 'Brak silnika: ' 'Missing engine: ') + $enginePath) }
    # Verify the hash immediately before every import, not only at launcher start.
    Get-WtpEngineTrustedHash -Path $enginePath -ProjectRoot $projectRoot | Out-Null
    Import-Module $enginePath -Global -Force -ErrorAction Stop
    if ($script:UILang -in @('pl','en')) { Set-Wtp18UiLanguage -Language $script:UILang | Out-Null }
    $hardeningPath = Join-Path $projectRoot 'hardening\WinTunePro.Hardening.psm1'
    if (Test-Path -LiteralPath $hardeningPath) {
        Get-WtpEngineTrustedHash -Path $hardeningPath -ProjectRoot $projectRoot | Out-Null
        Import-Module $hardeningPath -Global -Force -ErrorAction Stop
    }
    return $projectRoot
}
