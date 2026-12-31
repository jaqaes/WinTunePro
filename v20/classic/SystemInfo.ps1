# Part of v20\classic: tool calls with time limits, administrator checks, system and service reads.
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\core.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function Invoke-WtpToolLimited {
    # AUDIT: Z-13 - an external tool with a time limit (DISM and SFC 30 min, winget 10 min, powercfg 60 s).
    # After the limit the tool and its children are ended by its own PID (taskkill /T), never by name.
    # Returns the output lines and sets $LASTEXITCODE like a direct call of the tool.
    param([Parameter(Mandatory)][string]$Path,[string[]]$Arguments=@(),[int]$TimeoutSeconds=1800,[switch]$StdOutOnly)
    $start=New-Object Diagnostics.ProcessStartInfo
    $start.FileName=$Path
    $start.Arguments=(@($Arguments | ForEach-Object {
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
        if (!$process.WaitForExit($TimeoutSeconds*1000)) {
            $processId=$process.Id
            try { & (Join-Path ([Environment]::SystemDirectory) 'taskkill.exe') /PID $processId /T /F 2>&1 | Out-Null } catch { $null=$_ }
            try { Stop-Process -Id $processId -Force -ErrorAction SilentlyContinue } catch { $null=$_ }
            $global:LASTEXITCODE=1460
            throw ('{0} timed out after {1} s and was ended (PID {2})' -f [IO.Path]::GetFileName($Path),$TimeoutSeconds,$processId)
        }
        $process.WaitForExit()
        $global:LASTEXITCODE=$process.ExitCode
        $text=if ($StdOutOnly) { $stdout.Result } else { $stdout.Result+$stderr.Result }
        $text=$text.TrimEnd("`r","`n")
        if ($text.Length) { [regex]::Split($text,'\r?\n') }
    } finally { $process.Dispose() }
}

function Assert-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    if (-not $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        # v15.3.1: friendly console lines before the throw (the throw itself IS caught and logged by Main).
        Write-Host ''
        Write-Host (UI '  Ten skrypt wymaga uprawnien administratora.' '  This script requires Administrator rights.') -ForegroundColor Red
        Write-Host (UI '  Kliknij PPM na PowerShell -> Uruchom jako administrator.' '  Right-click PowerShell and choose Run as administrator.') -ForegroundColor Yellow
        throw (UI 'Uruchom PowerShell jako Administrator.' 'Run PowerShell as Administrator.')
    }
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-OptionalFeatureStateSafe {
    # v16.9.3: Get-WindowsOptionalFeature comes from the DISM module, which PS7 loads through the
    # WinPS compatibility layer. On some machines that COM bridge fails with "Class not registered",
    # and -ErrorAction SilentlyContinue does NOT suppress it (it is an init error, not a cmdlet
    # error) -> the script aborted. This wraps it in a real try/catch and returns $null on failure,
    # optionally falling back to DISM.exe text output.
    param([string]$FeatureName)
    try {
        $f = Get-WindowsOptionalFeature -Online -FeatureName $FeatureName -ErrorAction Stop
        if ($f) { return [string]$f.State }
    } catch {
        try {
            # AUDIT: Z-03 - the state as a number from CIM, not the DISM text (a Polish DISM writes "Stan").
            $row = @(Get-CimInstance -ClassName Win32_OptionalFeature -Filter ("Name='{0}'" -f ($FeatureName -replace "'","''")) -OperationTimeoutSec 60 -ErrorAction Stop) | Select-Object -First 1
            if ($row -and [int]$row.InstallState -eq 1) { return 'Enabled' }
            if ($row -and [int]$row.InstallState -eq 2) { return 'Disabled' }
        } catch { $null = $_ }
    }
    return $null
}

function Get-ServiceListSafe {
    # v16.9.4: enumerating ALL services and reading .Status/.StartType throws PermissionDenied on
    # protected services (e.g. WaaSMedicSvc on Windows 11 - its ACL blocks even Administrators),
    # and a bare 'Get-Service | Select ...' pipeline aborts the whole script. This reads the names
    # first (never throws), then queries each service individually inside try/catch, skipping the
    # ones that deny access. Returns a list of {Name, DisplayName, Status, StartType} pscustomobjects.
    $result = New-Object System.Collections.Generic.List[object]
    $names = @()
    try { $names = @(Get-Service -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name) } catch { $null = $_ }
    if ($names.Count -eq 0) {
        try { $names = @(Get-CimInstance -OperationTimeoutSec 30 Win32_Service -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name) } catch { $null = $_ }
    }
    foreach ($n in $names) {
        try {
            $svc = Get-Service -Name $n -ErrorAction Stop
            $st = 'Unknown'; $st2 = 'Unknown'
            try { $st = [string]$svc.Status } catch { $null = $_ }
            try { $st2 = [string]$svc.StartType } catch { $st2 = 'AccessDenied' }
            $dn = ''
            try { $dn = [string]$svc.DisplayName } catch { $null = $_ }
            $result.Add([pscustomobject]@{ Name = $n; DisplayName = $dn; Status = $st; StartType = $st2 })
        } catch {
            # protected/denied service - record the name, skip the properties that throw
            $result.Add([pscustomobject]@{ Name = $n; DisplayName = ''; Status = 'AccessDenied'; StartType = 'AccessDenied' })
        }
    }
    return $result
}

function Get-SystemEnvironment {
    $os=Get-CimInstance -OperationTimeoutSec 30 Win32_OperatingSystem
    $cs=Get-CimInstance -OperationTimeoutSec 30 Win32_ComputerSystem
    $cpu=Get-CimInstance -OperationTimeoutSec 30 Win32_Processor|Select-Object -First 1
    $gpuList=Get-CimInstance -OperationTimeoutSec 30 Win32_VideoController|Select-Object Name,DriverVersion,DriverDate,AdapterRAM
    $disks=Get-PhysicalDisk -EA SilentlyContinue|Select-Object FriendlyName,MediaType,Size,BusType
    $battery=Get-CimInstance -OperationTimeoutSec 30 Win32_Battery -EA SilentlyContinue
    $product=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $buildLabEx = [string]($product.BuildLabEx)
    $isInsiderPreview = $false
    if (
        [string]$product.ProductName -match 'Insider' -or
        $buildLabEx -match 'Canary|Dev|Beta|ReleasePreview|Insider'
    ) { $isInsiderPreview = $true }
    $memMod=Get-CimInstance -OperationTimeoutSec 30 Win32_PhysicalMemory|Select-Object Capacity,Speed,Manufacturer,PartNumber
    $netAdp=Get-NetAdapter -EA SilentlyContinue|Select-Object Name,Status,LinkSpeed,InterfaceDescription
    $trimSt=$null; try{$trimSt=(& "$env:SystemRoot\System32\fsutil.exe" behavior query DisableDeleteNotify 2>$null) -join "`n"}catch { $null = $_ }
    $isLaptop=$false
    if ($battery) { $isLaptop=$true }
    if ($cs.PCSystemType -in 2,8,9,10,14) { $isLaptop=$true }
    $hags=$null; try{$hags=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name HwSchMode -EA Stop).HwSchMode}catch { $null = $_ }
    $dg=$null; try{$dg=Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard' -EA Stop}catch { $null = $_ }
    $hvci=$null; try{$hvci=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -Name Enabled -EA Stop).Enabled}catch { $null = $_ }
    $mdm=$false
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Enrollments') {
        # AUDIT: MIG-01 - only an active enrollment by a management server counts; Windows keeps Local, Deploy
        # and Cloud Authority enrollments on private computers too (the same rule as Test-Wtp20MdmEnrolled).
        try {
            foreach ($enrollKey in @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Enrollments' -EA SilentlyContinue | Where-Object { $_.PSChildName -match '^[0-9A-Fa-f-]{36}$' })) {
                $enrollProps = Get-ItemProperty -LiteralPath $enrollKey.PSPath -EA SilentlyContinue
                if (-not $enrollProps) { continue }
                if ($enrollProps.PSObject.Properties['EnrollmentState'] -and [int]$enrollProps.EnrollmentState -ne 1) { continue }
                $enrollProvider = if ($enrollProps.PSObject.Properties['ProviderID']) { [string]$enrollProps.ProviderID } else { '' }
                $enrollUpn = if ($enrollProps.PSObject.Properties['UPN']) { [string]$enrollProps.UPN } else { '' }
                $enrollUrl = if ($enrollProps.PSObject.Properties['DiscoveryServiceFullURL']) { [string]$enrollProps.DiscoveryServiceFullURL } else { '' }
                if ($enrollUpn -or $enrollUrl -or ($enrollProvider -and $enrollProvider -notin @('Local Authority','Deploy Authority','Cloud Authority','WMI_Bridge_Server'))) { $mdm = $true; break }
            }
        } catch { $null = $_ }
    }
    $bitlocker=$false
    try {
        $blv = Get-BitLockerVolume -MountPoint $env:SystemDrive -EA SilentlyContinue
        if ($blv) { $bsp = Get-PropSafe $blv 'ProtectionStatus' 'Off'; $bitlocker = ($bsp -eq 'On' -or $bsp -eq 1) }
    } catch { $null = $_ }
    [ordered]@{
        ComputerName=$env:COMPUTERNAME; UserName=$env:USERNAME; IsLaptop=$isLaptop
        Manufacturer=$cs.Manufacturer; Model=$cs.Model
        WindowsProductName=$product.ProductName; WindowsEdition=$product.EditionID; WindowsReleaseId=$product.DisplayVersion
        BuildLabEx=$buildLabEx; UBR=$product.UBR; IsInsiderPreview=[bool]$isInsiderPreview
        Build=$os.BuildNumber; Version=$os.Version; InstallDate=$os.InstallDate
        TotalRAMGB=[math]::Round($cs.TotalPhysicalMemory/1GB,2); MemoryModules=$memMod
        CPU=$cpu.Name; CPUCores=$cpu.NumberOfCores; CPULogical=$cpu.NumberOfLogicalProcessors; CPUMaxClockMHz=$cpu.MaxClockSpeed
        GPU=$gpuList; Disks=$disks; TrimStatus=$trimSt; HasBattery=[bool]$battery
        PowerScheme=(Invoke-WtpPowerCfgLimited @('/getactivescheme') -StdOutOnly)
        HyperV=[bool]((Get-OptionalFeatureStateSafe -FeatureName 'Microsoft-Hyper-V-All') -eq 'Enabled')
        WSL=[bool]((Get-OptionalFeatureStateSafe -FeatureName 'Microsoft-Windows-Subsystem-Linux') -eq 'Enabled')
        IsDomainJoined=[bool]$cs.PartOfDomain
        IsMDMManaged=[bool]$mdm
        BitLockerSystemDrive=[bool]$bitlocker
        VBS=[bool]((Get-PropSafe $dg 'EnableVirtualizationBasedSecurity' 0) -eq 1)
        HVCI=[bool]($hvci -eq 1)
        HAGS=$hags; NetworkAdapters=$netAdp
    }
}

function Test-PathIsUnsafeDefenderExclusion {
    param([Parameter(Mandatory)][string]$Path)
    try {
        $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
        $root = [System.IO.Path]::GetPathRoot($full).TrimEnd('\')
        if ($full -ieq $root) { return 'root dysku' }
        $unsafe = @($env:SystemDrive,$env:WINDIR,$env:USERPROFILE,(Join-Path $env:USERPROFILE 'Desktop'),(Join-Path $env:USERPROFILE 'Downloads'),(Join-Path $env:USERPROFILE 'Documents'),[Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('MyDocuments'),${env:ProgramFiles},${env:ProgramFiles(x86)}) | Where-Object { $_ } # AUDIT: Z-12 - also the real (moved or OneDrive) Desktop and Documents
        foreach ($u in $unsafe) {
            $uFull = [System.IO.Path]::GetFullPath($u).TrimEnd('\')
            if ($full -ieq $uFull) { return "zbyt szeroka sciezka: $uFull" }
        }
    } catch { return 'nie mozna bezpiecznie zweryfikowac sciezki' }
    return $null
}

function Test-V14HighRiskCompatibilityContext {
    $issues = New-Object System.Collections.Generic.List[string]
    try {
        $antiCheatServices = @(
            Get-ServiceListSafe |
            Where-Object { $_.Name -match 'EasyAntiCheat|BEService|vgk|FACEIT|xhunter|ACE-' -and $_.Status -eq 'Running' } |
            Select-Object -ExpandProperty Name
        )
        foreach ($svc in $antiCheatServices) { $issues.Add("anti-cheat: $svc") }
    } catch { $null = $_ }
    try {
        $tools = @(
            Get-Process -ErrorAction SilentlyContinue |
            Where-Object { $_.ProcessName -match 'RTSS|MSIAfterburner|ProcessLasso|HWiNFO|CapFrameX|PresentMon' } |
            Select-Object -ExpandProperty ProcessName
        )
        foreach ($tool in $tools) { $issues.Add("tool: $tool") }
    } catch { $null = $_ }
    return @($issues | Select-Object -Unique)
}

function Set-LocalUserEnabledSafe {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][bool]$Enabled,
        [string]$Reason = 'Local account hardening'
    )
    $user = Get-LocalUser -Name $Name -ErrorAction Stop
    $oldEnabled = [bool]$user.Enabled
    if ($oldEnabled -eq $Enabled) { return $true }
    if ($DryRun) {
        Write-Log "[DRYRUN] Local user: $Name Enabled=$Enabled ($Reason)"
        return $true
    }
    $entry = Add-WtpAdvancedOperation -OperationType 'LocalUserEnabled' -Module 'Hardening' -Data ([ordered]@{
        Name = $Name
        OldEnabled = $oldEnabled
        NewEnabled = $Enabled
        Reason = $Reason
    })
    try {
        if ($Enabled) { Enable-LocalUser -Name $Name -ErrorAction Stop }
        else { Disable-LocalUser -Name $Name -ErrorAction Stop }
        $entry.Status = 'Applied'
        Save-Manifest
        $actual = [bool](Get-LocalUser -Name $Name -ErrorAction Stop).Enabled
        if ($actual -ne $Enabled) { throw "Local-user read-back mismatch: expected Enabled=$Enabled actual Enabled=$actual" }
        Complete-WtpAdvancedOperation -Entry $entry -Status 'Verified'
        Write-Log "Local-user state set and verified: $Name Enabled=$Enabled" -Level 'CHANGE'
        return $true
    }
    catch {
        $status = if ($entry.Status -eq 'Applied') { 'VerifyFailed' } else { 'Failed' }
        try { Complete-WtpAdvancedOperation -Entry $entry -Status $status -ErrorMessage $_.Exception.Message } catch { Write-WtpJournalFailure -Operation 'Complete-WtpAdvancedOperation' -ErrorRecord $_ }
        Write-Log "Local-user state FAILED: $Name - $($_.Exception.Message)" -Level 'ERROR'
        return $false
    }
}

function Set-SmbServerSettingSafe {
    param(
        [Parameter(Mandatory)][ValidateSet('EnableSMB1Protocol')][string]$Name,
        [Parameter(Mandatory)][bool]$Value,
        [string]$Reason = 'SMB hardening'
    )
    $before = Get-SmbServerConfiguration -ErrorAction Stop
    $property = $before.PSObject.Properties[$Name]
    if (-not $property) { throw "SMB server setting is unavailable: $Name" }
    $oldValue = [bool]$property.Value
    if ($oldValue -eq $Value) { return $true }
    if ($DryRun) {
        Write-Log "[DRYRUN] SMB server setting: $Name=$Value ($Reason)"
        return $true
    }
    $entry = Add-WtpAdvancedOperation -OperationType 'SmbServerSetting' -Module 'Hardening' -Data ([ordered]@{
        Name = $Name
        OldValue = $oldValue
        NewValue = $Value
        Reason = $Reason
    })
    try {
        $parameters = @{ Force = $true; ErrorAction = 'Stop' }
        $parameters[$Name] = $Value
        Set-SmbServerConfiguration @parameters
        $entry.Status = 'Applied'
        Save-Manifest
        $after = Get-SmbServerConfiguration -ErrorAction Stop
        $actual = [bool]$after.PSObject.Properties[$Name].Value
        if ($actual -ne $Value) { throw "SMB setting read-back mismatch: $Name expected=$Value actual=$actual" }
        Complete-WtpAdvancedOperation -Entry $entry -Status 'Verified'
        Write-Log "SMB server setting set and verified: $Name=$Value" -Level 'CHANGE'
        return $true
    }
    catch {
        $status = if ($entry.Status -eq 'Applied') { 'VerifyFailed' } else { 'Failed' }
        try { Complete-WtpAdvancedOperation -Entry $entry -Status $status -ErrorMessage $_.Exception.Message } catch { Write-WtpJournalFailure -Operation 'Complete-WtpAdvancedOperation' -ErrorRecord $_ }
        Write-Log "SMB server setting FAILED: $Name - $($_.Exception.Message)" -Level 'ERROR'
        return $false
    }
}

function Get-WindowsDefaultServiceStartupMap {
    # Review map: najważniejsze usługi Windows 10/11 i często wyłączane przez debloatery.
    return [ordered]@{
        "AppIDSvc"="demand"; "Appinfo"="demand"; "AppMgmt"="demand"; "AppReadiness"="demand"; "AppXSvc"="demand";
        "AudioEndpointBuilder"="auto"; "AudioSrv"="auto"; "AxInstSV"="demand";
        "BFE"="auto"; "BITS"="delayed-auto"; "BrokerInfrastructure"="auto"; "BTAGService"="demand"; "bthserv"="demand";
        "camsvc"="demand"; "CDPSvc"="auto"; "CertPropSvc"="demand"; "ClipSVC"="demand"; "COMSysApp"="demand";
        "CoreMessagingRegistrar"="auto"; "CryptSvc"="auto"; "DcomLaunch"="auto"; "defragsvc"="demand"; "DeviceAssociationService"="demand";
        "DeviceInstall"="demand"; "DevQueryBroker"="demand"; "Dhcp"="auto"; "DiagTrack"="auto"; "DispBrokerDesktopSvc"="auto";
        "DisplayEnhancementService"="demand"; "DmEnrollmentSvc"="demand"; "dmwappushservice"="demand"; "Dnscache"="auto"; "DoSvc"="delayed-auto";
        "DPS"="auto"; "DsmSvc"="demand"; "DusmSvc"="auto"; "Eaphost"="demand"; "EventLog"="auto";
        "EventSystem"="auto"; "fdPHost"="demand"; "FDResPub"="demand"; "FontCache"="auto"; "FrameServer"="demand";
        "gpsvc"="auto"; "hidserv"="demand"; "HvHost"="demand"; "icssvc"="demand"; "InstallService"="demand";
        "iphlpsvc"="auto"; "KeyIso"="auto"; "LanmanServer"="auto"; "LanmanWorkstation"="auto"; "lfsvc"="demand";
        "LicenseManager"="demand"; "lmhosts"="demand"; "LSM"="auto"; "MapsBroker"="delayed-auto"; "MessagingService"="demand";
        "mpssvc"="auto"; "MSDTC"="demand"; "NaturalAuthentication"="demand"; "NcbService"="demand"; "NcdAutoSetup"="demand";
        "Netlogon"="demand"; "Netman"="demand"; "netprofm"="demand"; "NetSetupSvc"="demand"; "NgcCtnrSvc"="demand";
        "NgcSvc"="demand"; "NlaSvc"="auto"; "nsi"="auto"; "OneSyncSvc"="auto"; "PcaSvc"="auto";
        "PhoneSvc"="demand"; "PlugPlay"="demand"; "PNRPAutoReg"="demand"; "PNRPsvc"="demand"; "PolicyAgent"="demand";
        "Power"="auto"; "PrintNotify"="demand"; "ProfSvc"="auto"; "PushToInstall"="demand"; "QWAVE"="demand";
        "RasAuto"="demand"; "RasMan"="demand"; "RemoteAccess"="disabled"; "RemoteRegistry"="disabled"; "RetailDemo"="demand";
        "RpcEptMapper"="auto"; "RpcLocator"="demand"; "RpcSs"="auto"; "SamSs"="auto"; "SCardSvr"="demand";
        "Schedule"="auto"; "ScDeviceEnum"="demand"; "seclogon"="demand"; "SecurityHealthService"="demand"; "SEMgrSvc"="demand";
        "SENS"="auto"; "SensorDataService"="demand"; "SensorService"="demand"; "SensrSvc"="demand"; "SessionEnv"="demand";
        "SharedAccess"="demand"; "ShellHWDetection"="auto"; "Spooler"="auto"; "sppsvc"="delayed-auto"; "SSDPSRV"="demand";
        "StateRepository"="demand"; "stisvc"="demand"; "StorSvc"="demand"; "SysMain"="auto"; "SystemEventsBroker"="auto";
        "TabletInputService"="demand"; "TapiSrv"="demand"; "Themes"="auto"; "TimeBrokerSvc"="demand"; "TokenBroker"="demand";
        "TrkWks"="auto"; "TroubleshootingSvc"="demand"; "TrustedInstaller"="demand"; "tzautoupdate"="disabled"; "UevAgentService"="disabled";
        "UmRdpService"="demand"; "upnphost"="demand"; "UsoSvc"="demand"; "VaultSvc"="demand"; "vds"="demand";
        "vmicguestinterface"="demand"; "vmicheartbeat"="demand"; "vmickvpexchange"="demand"; "vmicrdv"="demand"; "vmicshutdown"="demand";
        "vmictimesync"="demand"; "vmicvmsession"="demand"; "vmicvss"="demand"; "VSS"="demand"; "W32Time"="demand";
        "WaaSMedicSvc"="demand"; "WalletService"="demand"; "WarpJITSvc"="demand"; "wbengine"="demand"; "WbioSrvc"="demand";
        "Wcmsvc"="auto"; "wcncsvc"="demand"; "WdiServiceHost"="demand"; "WdiSystemHost"="demand"; "WdNisSvc"="demand";
        "WebClient"="demand"; "Wecsvc"="demand"; "wercplsupport"="demand"; "WerSvc"="demand"; "WFDSConMgrSvc"="demand";
        "WiaRpc"="demand"; "WinDefend"="auto"; "WinHttpAutoProxySvc"="demand"; "Winmgmt"="auto"; "WinRM"="demand";
        "wisvc"="demand"; "WlanSvc"="auto"; "wlidsvc"="demand"; "wlpasvc"="demand"; "WManSvc"="demand";
        "wmiApSrv"="demand"; "WMPNetworkSvc"="demand"; "workfolderssvc"="demand"; "WpcMonSvc"="demand"; "WPDBusEnum"="demand";
        "WpnService"="auto"; "wscsvc"="delayed-auto"; "WSearch"="delayed-auto"; "wuauserv"="demand"; "WwanSvc"="demand";
        "XblAuthManager"="demand"; "XblGameSave"="demand"; "XboxGipSvc"="demand"; "XboxNetApiSvc"="demand"; "GamingServices"="demand"
    }
}

function Get-HardwareErrorData {
    # Recent disk / WHEA / driver-crash errors from the System log (last 7 days).
    $res = [ordered]@{ DiskErrors=0; WheaErrors=0; DriverCrashes=0 }
    try {
        $since = (Get-Date).AddDays(-7)
        $sys = Get-WinEvent -FilterHashtable @{ LogName='System'; StartTime=$since; Level=1,2,3 } -MaxEvents 400 -ErrorAction Stop
        foreach ($e in $sys) {
            if ($e.Id -in 7,11,51,153) { $res.DiskErrors++ }
            elseif ($e.ProviderName -match 'WHEA') { $res.WheaErrors++ }
            elseif ($e.Id -in 219,1000,1001) { $res.DriverCrashes++ }
        }
    } catch { $null = $_ }
    return $res
}

function Get-CauseSortKey {
    # Time-based 'Sxxxx' sorts highest (by seconds), then H > M > L.
    param($Cause)
    $w = [string]$Cause.Weight
    if ($w -like 'S*') { return (100000 - [int]($w.Substring(1))) }  # more seconds = smaller key = higher
    switch ($w) { 'H' { return 200001 } 'M' { return 200002 } 'L' { return 200003 } default { return 300000 } }
}
