# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: automatic profile suggestion and Smart Scan.
function Get-Wtp18AutoProfileSuggestion {
    param([Parameter(Mandatory=$true)]$Scan)

    $traits = New-Object System.Collections.Generic.List[string]
    $globalReasons = New-Object System.Collections.Generic.List[object]
    $globalWarnings = New-Object System.Collections.Generic.List[object]

    $isLaptop = $false
    try { $isLaptop = [bool]$Scan.System.IsLaptop } catch { $null = $_ }
    $gamePass = $false
    try { $gamePass = [bool]$Scan.Gaming.GamePassDetected } catch { $null = $_ }
    $storeDetected = $false
    try { $storeDetected = [bool]$Scan.Appx.StoreDetected } catch { $null = $_ }
    $pendingReboot = $false
    try {
        $pendingRebootClass = Get-Wtp18PendingRebootClass -WindowsUpdate $Scan.WindowsUpdate
        $pendingReboot = [bool]$pendingRebootClass.Blocking
    } catch { $null = $_ }
    $processCount = [int](Get-Wtp18SafeNumber -Value $Scan.Performance.ProcessCount -Default 0)
    $startupCount = [int](Get-Wtp18SafeNumber -Value $Scan.Startup.Count -Default 0)
    $cpuPercent = Get-Wtp18SafeNumber -Value $Scan.Performance.CpuPercent -Default 0
    $ramGb = Get-Wtp18SafeNumber -Value $Scan.Hardware.TotalMemoryGB -Default 0
    $domainJoined = $false
    try { $domainJoined = [bool]$Scan.Enterprise.DomainJoined } catch { $null = $_ }
    $mdmDetected = $false
    try { $mdmDetected = [bool]$Scan.Enterprise.MdmEnrollmentDetected } catch { $null = $_ }
    $bitLockerProtected = 0
    try { $bitLockerProtected = [int]$Scan.Security.BitLocker.ProtectedVolumes } catch { $bitLockerProtected = 0 }
    $oemCount = 0
    try { $oemCount = @($Scan.Hardware.OEMToolsDetected).Count } catch { $oemCount = 0 }

    # XMP/EXPO: configured speed below the module's rated speed is a visible finding.
    $xmpOff = $false
    $xmpRated = 0
    $xmpConfigured = 0
    try {
        $memoryModules = @(Get-CimInstance -OperationTimeoutSec 30 Win32_PhysicalMemory -ErrorAction Stop)
        $rated = @($memoryModules | ForEach-Object { [int]$_.Speed } | Where-Object { $_ -gt 0 })
        $configured = @($memoryModules | ForEach-Object { [int]$_.ConfiguredClockSpeed } | Where-Object { $_ -gt 0 })
        if ($rated.Count -gt 0 -and $configured.Count -gt 0) {
            $xmpRated = ($rated | Measure-Object -Maximum).Maximum
            $xmpConfigured = ($configured | Measure-Object -Maximum).Maximum
            $xmpOff = ($xmpRated -gt 0 -and $xmpConfigured -gt 0 -and $xmpConfigured -lt $xmpRated)
        }
    } catch { $null = $_ }

    if ($isLaptop) { [void]$traits.Add('laptop') }
    else { [void]$traits.Add('desktop') }
    if ($gamePass) { [void]$traits.Add('gamepass') }
    if ($storeDetected) { [void]$traits.Add('store') }
    if ($pendingReboot) { [void]$traits.Add('pending-reboot') }
    if ($domainJoined -or $mdmDetected) { [void]$traits.Add('work-managed') }
    if ($bitLockerProtected -gt 0) { [void]$traits.Add('bitlocker') }
    if ($oemCount -gt 0) { [void]$traits.Add('oem-tools') }
    if ($ramGb -gt 0 -and $ramGb -lt 8) { [void]$traits.Add('low-ram') }
    if ($processCount -ge 170) { [void]$traits.Add('high-process-count') }
    if ($startupCount -ge 15) { [void]$traits.Add('heavy-startup') }
    if ($cpuPercent -ge 5) { [void]$traits.Add('high-idle-cpu') }
    if ($xmpOff) {
        [void]$traits.Add('xmp-off')
        [void]$globalWarnings.Add([pscustomobject]@{ Category='warning'; Points=0; Key='warning.xmp-off'; Params=@{ Configured=$xmpConfigured; Rated=$xmpRated } })
    }

    $candidates = [ordered]@{}
    foreach ($name in @('safe','gaming','performance','privacy','ultra-performance','ultra-debloat','comprehensive')) {
        $candidates[$name] = [ordered]@{
            Profile=$name
            Score=0
            Decision='Optional'
            Reasons=(New-Object System.Collections.Generic.List[string])
            ReasonObjects=(New-Object System.Collections.Generic.List[object])
            RiskNotes=(New-Object System.Collections.Generic.List[string])
            RiskNoteObjects=(New-Object System.Collections.Generic.List[object])
        }
    }

    function ConvertTo-ReasonKey {
        param([string]$Text)
        $slug = ($Text.ToLowerInvariant() -replace '[^a-z0-9]+','.').Trim('.')
        if ($slug.Length -gt 64) { $slug = $slug.Substring(0,64).Trim('.') }
        if ([string]::IsNullOrWhiteSpace($slug)) { $slug = 'reason' }
        return $slug
    }

    function Add-Score {
        param([string]$Name, [int]$Delta, [string]$Key, [hashtable]$Params = @{})
        if ($candidates.Contains($Name)) {
            $entry = $candidates[$Name]
            $entry['Score'] = [int]$entry['Score'] + $Delta
            if (-not [string]::IsNullOrWhiteSpace($Key)) {
                $reason = [pscustomobject]@{
                    Category = 'profile'
                    Points   = $Delta
                    Key      = $Key
                    Params   = $Params
                }
                [void]$entry['ReasonObjects'].Add($reason)
                [void]$entry['Reasons'].Add((Get-Wtp18ReasonText -Reason $reason -Language 'en'))
            }
        }
    }
    function Add-RiskNote {
        param([string]$Name, [string]$Key)
        if ($candidates.Contains($Name) -and -not [string]::IsNullOrWhiteSpace($Key)) {
            $entry = $candidates[$Name]
            $note = [pscustomobject]@{ Category='risk'; Points=0; Key=$Key; Params=@{} }
            [void]$entry['RiskNoteObjects'].Add($note)
            [void]$entry['RiskNotes'].Add((Get-Wtp18ReasonText -Reason $note -Language 'en'))
        }
    }

    Add-Score safe 45 'profile.safe.baseline'
    Add-Score privacy 8 'profile.privacy.telemetry'

    if ($isLaptop) {
        Add-Score safe 25 'profile.safe.laptop'
        Add-Score gaming 5 'profile.gaming.laptop-optional'
        Add-Score performance 8 'profile.performance.laptop-background'
        Add-Score ultra-performance -20 'profile.ultra-performance.laptop'
        Add-Score ultra-debloat -45 'profile.ultra-debloat.laptop'
        Add-RiskNote ultra-debloat 'risk.ultra-debloat.laptop'
        [void]$globalReasons.Add([pscustomobject]@{ Category='context'; Points=0; Key='context.laptop'; Params=@{} })
    } else {
        Add-Score performance 10 'profile.performance.desktop'
        Add-Score ultra-performance 8 'profile.ultra-performance.desktop'
    }

    if ($gamePass) {
        Add-Score gaming 35 'profile.gaming.gamepass'
        Add-Score ultra-debloat -55 'profile.ultra-debloat.gamepass'
        Add-RiskNote ultra-debloat 'risk.ultra-debloat.gamepass'
        [void]$globalReasons.Add([pscustomobject]@{ Category='context'; Points=0; Key='context.gamepass'; Params=@{} })
    }

    if ($processCount -ge 170) {
        Add-Score performance 25 'profile.performance.process-count-high' @{Count=$processCount}
        Add-Score ultra-performance 18 'profile.ultra-performance.process-count-high'
    } elseif ($processCount -ge 130) {
        Add-Score performance 12 'profile.performance.process-count-moderate' @{Count=$processCount}
    }

    if ($startupCount -ge 20) {
        Add-Score performance 18 'profile.performance.startup-high' @{Count=$startupCount}
        Add-Score safe 8 'profile.safe.startup'
    } elseif ($startupCount -ge 12) {
        Add-Score performance 10 'profile.performance.startup-review' @{Count=$startupCount}
    }

    if ($ramGb -gt 0 -and $ramGb -lt 8) {
        Add-Score performance 18 'profile.performance.ram-low' @{Gb=$ramGb}
        Add-Score safe 10 'profile.safe.ram-low'
        Add-Score ultra-debloat -10 'profile.ultra-debloat.ram-low'
    } elseif ($ramGb -ge 16) {
        Add-Score performance 4 'profile.performance.ram-enough'
    }

    if ($cpuPercent -ge 8) {
        Add-Score performance 18 'profile.performance.cpu-high' @{Percent=$cpuPercent}
        Add-Score ultra-performance 10 'profile.ultra-performance.cpu-high'
    } elseif ($cpuPercent -ge 4) {
        Add-Score performance 8 'profile.performance.cpu-elevated' @{Percent=$cpuPercent}
    }

    if ($domainJoined -or $mdmDetected) {
        Add-Score safe 40 'profile.safe.managed'
        Add-Score performance -15 'profile.performance.managed'
        Add-Score ultra-performance -35 'profile.ultra-performance.managed'
        Add-Score ultra-debloat -65 'profile.ultra-debloat.managed'
        Add-Score comprehensive -55 'profile.comprehensive.managed'
        Add-RiskNote performance 'risk.performance.managed'
        Add-RiskNote ultra-performance 'risk.ultra-performance.managed'
        Add-RiskNote ultra-debloat 'risk.ultra-debloat.managed'
        [void]$globalWarnings.Add([pscustomobject]@{ Category='warning'; Points=0; Key='warning.managed'; Params=@{} })
    }

    if ($pendingReboot) {
        Add-Score safe 20 'profile.safe.pending-reboot'
        Add-Score performance -10 'profile.performance.pending-reboot'
        Add-Score gaming -10 'profile.gaming.pending-reboot'
        Add-Score ultra-performance -25 'profile.ultra-performance.pending-reboot'
        Add-Score ultra-debloat -30 'profile.ultra-debloat.pending-reboot'
        [void]$globalWarnings.Add([pscustomobject]@{ Category='warning'; Points=0; Key='warning.pending-reboot'; Params=@{} })
    }

    if ($bitLockerProtected -gt 0) {
        Add-Score safe 10 'profile.safe.bitlocker'
        Add-RiskNote comprehensive 'risk.comprehensive.bitlocker'
    }

    if ($oemCount -gt 0) {
        Add-Score safe 8 'profile.safe.oem'
        Add-RiskNote performance 'risk.performance.oem'
        Add-RiskNote ultra-performance 'risk.ultra-performance.oem'
        Add-Score ultra-debloat -18 'profile.ultra-debloat.oem'
    }

    if (-not $gamePass -and -not $isLaptop -and -not $domainJoined -and -not $mdmDetected -and $processCount -ge 170) {
        Add-Score ultra-performance 22 'profile.ultra-performance.desktop-load'
    }

    if (-not $gamePass -and -not $isLaptop -and -not $domainJoined -and -not $mdmDetected -and $processCount -ge 190 -and $startupCount -ge 20) {
        Add-Score ultra-debloat 18 'profile.ultra-debloat.desktop-load'
        Add-RiskNote ultra-debloat 'risk.ultra-debloat.partial'
    }

    # These broad/aggressive modes are never the silent primary recommendation in v18.
    Add-Score comprehensive -25 'profile.comprehensive.broad'
    Add-Score ultra-debloat -20 'profile.ultra-debloat.destructive'

    $candidateObjects = New-Object System.Collections.Generic.List[object]
    foreach ($k in $candidates.Keys) {
        $entry = $candidates[$k]
        $rawScore = [int]$entry['Score']
        $score = [math]::Max(0,[math]::Min(100,$rawScore))
        if ($score -ne $rawScore) {
            $normalization=[pscustomobject]@{Category='profile';Points=($score-$rawScore);Key='score.normalized';Params=@{}}
            [void]$entry['ReasonObjects'].Add($normalization)
        }
        $decision = 'Optional'
        if ($k -eq 'ultra-debloat' -or $k -eq 'comprehensive') {
            $decision = 'ManualOnly'
            if ($score -lt 20) { $decision = 'NotRecommended' }
        } elseif ($score -ge 55) {
            $decision = 'Recommended'
        } elseif ($score -ge 30) {
            $decision = 'Optional'
        } else {
            $decision = 'NotRecommended'
        }
        if (($domainJoined -or $mdmDetected) -and ($k -in @('ultra-performance','ultra-debloat','comprehensive'))) { $decision = 'NotRecommended' }
        if ($isLaptop -and $k -eq 'ultra-debloat') { $decision = 'NotRecommended' }
        [void]$candidateObjects.Add([pscustomobject]@{
            Profile=$k
            Score=$score
            RawScore=$rawScore
            Decision=$decision
            Reasons=@($entry['Reasons'].ToArray())
            ReasonObjects=@($entry['ReasonObjects'].ToArray())
            RiskNotes=@($entry['RiskNotes'].ToArray())
            RiskNoteObjects=@($entry['RiskNoteObjects'].ToArray())
        })
    }

    $eligible = @($candidateObjects.ToArray() | Where-Object { $_.Profile -notin @('ultra-debloat','comprehensive') -and $_.Decision -ne 'NotRecommended' } | Sort-Object RawScore -Descending)
    if (-not $eligible -or $eligible.Count -eq 0) { $eligible = @($candidateObjects.ToArray() | Where-Object { $_.Profile -eq 'safe' }) }
    $best = $eligible | Select-Object -First 1
    $confidence = 'low'
    if ([int]$best.Score -ge 75) { $confidence = 'high' }
    elseif ([int]$best.Score -ge 50) { $confidence = 'medium' }

    # The score is computed from ReasonObjects only; text is resolved from the
    # i18n catalog after scoring, so wording changes cannot change the result.
    $summaryReasons = New-Object System.Collections.Generic.List[object]
    foreach ($r in @($best.ReasonObjects | Select-Object -First 8)) { if ($null -ne $r) { [void]$summaryReasons.Add($r) } }
    foreach ($r in @($globalReasons.ToArray() | Select-Object -First 6)) { if ($null -ne $r) { [void]$summaryReasons.Add($r) } }
    $reasonList = New-Object System.Collections.Generic.List[string]
    foreach ($r in $summaryReasons) { [void]$reasonList.Add((Get-Wtp18ReasonText -Reason $r -Language 'en')) }
    if ($reasonList.Count -eq 0) {
        $fallback = [pscustomobject]@{ Category='context'; Points=0; Key='context.no-signal'; Params=@{} }
        [void]$summaryReasons.Add($fallback)
        [void]$reasonList.Add((Get-Wtp18ReasonText -Reason $fallback -Language 'en'))
    }
    $warningTexts = New-Object System.Collections.Generic.List[string]
    foreach ($w in $globalWarnings) { [void]$warningTexts.Add((Get-Wtp18ReasonText -Reason $w -Language 'en')) }

    return [pscustomobject]@{
        Profile=[string]$best.Profile
        Confidence=$confidence
        Score=[int]$best.Score
        DeviceTraits=@($traits.ToArray() | Sort-Object -Unique)
        Reasons=@($reasonList.ToArray())
        ReasonObjects=@($summaryReasons.ToArray())
        Warnings=@($warningTexts.ToArray())
        WarningObjects=@($globalWarnings.ToArray())
        CandidateProfiles=@($candidateObjects.ToArray() | Sort-Object Score -Descending)
    }
}

function Invoke-Wtp18SmartScan {
    param([string]$ProjectRoot = '', [string]$OutputPath = '')
    $actions = @(Import-Wtp18Actions -ProjectRoot $ProjectRoot)
    $os = $null; try { $os = Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_OperatingSystem -ErrorAction Stop } catch { $os = $null }
    $battery = @(); try { $battery = @(Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_Battery -ErrorAction Stop) } catch { $battery = @() }
    $chassis = @(); try { $e = Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_SystemEnclosure -ErrorAction Stop | Select-Object -First 1; if ($e -and $e.ChassisTypes) { $chassis = @($e.ChassisTypes) } } catch { $chassis = @() }
    $isLaptop = ($battery.Count -gt 0); foreach ($c in $chassis) { try { if (@(8,9,10,11,12,14,18,21,30,31,32) -contains [int]$c) { $isLaptop = $true } } catch { $null = $_ } }
    $activePowerPlan = $null; try { $p = Invoke-Wtp18PowerCfgLimited @('/getactivescheme') -StdOutOnly; if ($p) { $activePowerPlan = ($p -join ' ').Trim() } } catch { $activePowerPlan = $null }

    $computerSystem = $null
    try { $computerSystem = Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_ComputerSystem -ErrorAction Stop | Select-Object -First 1 } catch { $computerSystem = $null }
    $processor = $null
    try { $processor = Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_Processor -ErrorAction Stop | Select-Object -First 1 } catch { $processor = $null }
    $totalMemoryGb = $null
    $manufacturer = $null
    $model = $null
    $domainJoined = $false
    $domainRole = $null
    if ($computerSystem) {
        try { $manufacturer = [string]$computerSystem.Manufacturer } catch { $manufacturer = $null }
        try { $model = [string]$computerSystem.Model } catch { $model = $null }
        try { if ($computerSystem.TotalPhysicalMemory) { $totalMemoryGb = [math]::Round(([double]$computerSystem.TotalPhysicalMemory / 1GB), 1) } } catch { $totalMemoryGb = $null }
        try { $domainJoined = [bool]$computerSystem.PartOfDomain } catch { $domainJoined = $false }
        try { $domainRole = $computerSystem.DomainRole } catch { $domainRole = $null }
    }
    $cpuInfo = [ordered]@{ Name=$null; Cores=$null; LogicalProcessors=$null; MaxClockMHz=$null }
    if ($processor) {
        try { $cpuInfo.Name = [string]$processor.Name } catch { $null = $_ }
        try { $cpuInfo.Cores = [int]$processor.NumberOfCores } catch { $null = $_ }
        try { $cpuInfo.LogicalProcessors = [int]$processor.NumberOfLogicalProcessors } catch { $null = $_ }
        try { $cpuInfo.MaxClockMHz = [int]$processor.MaxClockSpeed } catch { $null = $_ }
    }
    $diskInfo = @()
    try {
        $diskInfo = @(Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction Stop | ForEach-Object {
            $sizeGb = $null
            $freeGb = $null
            try { if ($_.Size) { $sizeGb = [math]::Round(([double]$_.Size / 1GB), 1) } } catch { $sizeGb = $null }
            try { if ($_.FreeSpace) { $freeGb = [math]::Round(([double]$_.FreeSpace / 1GB), 1) } } catch { $freeGb = $null }
            [pscustomobject]@{
                DeviceID=$_.DeviceID
                SizeGB=$sizeGb
                FreeGB=$freeGb
            }
        })
    } catch { $diskInfo = @() }
    $gpuInfo = @()
    try {
        $gpuInfo = @(Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_VideoController -ErrorAction Stop | ForEach-Object {
            $adapterRamMb = $null
            try { if ($_.AdapterRAM) { $adapterRamMb = [math]::Round(([double]$_.AdapterRAM / 1MB), 0) } } catch { $adapterRamMb = $null }
            [pscustomobject]@{
                Name=$_.Name
                DriverVersion=$_.DriverVersion
                DriverDate=$_.DriverDate
                AdapterRAMMB=$adapterRamMb
            }
        })
    } catch { $gpuInfo = @() }
    $mdmDetected = $false
    $workSchoolIndicators = New-Object System.Collections.Generic.List[string]
    $possibleMdmEnrollmentKeys = New-Object System.Collections.Generic.List[string]
    try {
        $enrollPath = 'HKLM:\SOFTWARE\Microsoft\Enrollments'
        if (Test-Path -LiteralPath $enrollPath) {
            foreach ($enrollment in @(Get-ChildItem -LiteralPath $enrollPath -ErrorAction SilentlyContinue)) {
                try {
                    [void]$possibleMdmEnrollmentKeys.Add($enrollment.PSChildName)
                    $props = Get-ItemProperty -LiteralPath $enrollment.PSPath -ErrorAction SilentlyContinue
                    # AUDIT: MIG-01 - Windows keeps the enrollments Local, Deploy and Cloud Authority (and the WMI
                    # bridge) on private computers too; their ProviderID is not a management server. An enrollment
                    # that is not active (EnrollmentState other than 1) does not count either (Test-Wtp20MdmEnrolled).
                    if (-not $props) { continue }
                    $stateProp = $props.PSObject.Properties['EnrollmentState']
                    if ($stateProp -and [string]$stateProp.Value -ne '' -and [int]$stateProp.Value -ne 1) { continue }
                    $builtInProviders = @('Local Authority','Deploy Authority','Cloud Authority','WMI_Bridge_Server')
                    $strongSignals = @('UPN','EmailAddress','UserPrincipalName','ProviderID','ManagementServiceAddress','DiscoveryServiceFullURL','AADResourceID','TenantID')
                    foreach ($signal in $strongSignals) {
                        $prop = $props.PSObject.Properties[$signal]
                        if ($signal -eq 'ProviderID' -and $prop -and [string]$prop.Value -in $builtInProviders) { continue }
                        if ($prop -and -not [string]::IsNullOrWhiteSpace([string]$prop.Value)) {
                            $mdmDetected = $true
                            [void]$workSchoolIndicators.Add(('MDM:' + $signal + ':' + $enrollment.PSChildName))
                            break
                        }
                    }
                    if ($mdmDetected) { break }
                } catch { $null = $_ }
            }
        }
    } catch { $null = $_ }
    if ($domainJoined) { [void]$workSchoolIndicators.Add('DomainJoined') }

    $serviceNames = New-Object System.Collections.Generic.List[string]
    $taskTargets = New-Object System.Collections.Generic.List[object]
    $taskTargetKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $regTargets = New-Object System.Collections.Generic.List[object]
    foreach ($a in $actions) {
        if (-not $a.PSObject.Properties['type']) { continue }
        switch (([string]$a.type).ToLowerInvariant()) {
            'service' { foreach ($t in @($a.targets)) { if ($t.PSObject.Properties['name']) { [void]$serviceNames.Add([string]$t.name) } } }
            'scheduledtask' {
                foreach ($t in @($a.targets)) {
                    $taskPath = if ($t.PSObject.Properties['taskPath']) { [string]$t.taskPath } else { '\' }
                    $taskName = if ($t.PSObject.Properties['taskName']) { [string]$t.taskName } else { '' }
                    if ($taskTargetKeys.Add($taskPath + "`0" + $taskName)) { [void]$taskTargets.Add($t) }
                }
            }
            'registry' { foreach ($t in @($a.targets)) { [void]$regTargets.Add($t) } }
        }
    }

    $services = New-Object System.Collections.Generic.List[object]
    foreach ($name in @($serviceNames.ToArray() | Sort-Object -Unique)) {
        try { $svc = Get-Service -Name $name -ErrorAction Stop; [void]$services.Add([pscustomobject]@{ Name=$svc.Name; DisplayName=$svc.DisplayName; Status=[string]$svc.Status; StartType=(Get-Wtp18ServiceStartModeSafe -Name $svc.Name -FallbackObject $svc); Exists=$true; Error=$null }) }
        catch { [void]$services.Add([pscustomobject]@{ Name=$name; DisplayName=$null; Status=$null; StartType=$null; Exists=$false; Error=$_.Exception.Message }) }
    }

    $tasks = New-Object System.Collections.Generic.List[object]
    foreach ($t in @($taskTargets.ToArray())) {
        $taskState = Get-Wtp18ScheduledTaskTargetState -Target $t
        $missingReason = $null
        if (-not [bool]$taskState.Exists) {
            $missingReason = if ([bool]$taskState.ReadSucceeded) { 'not-present' } else { 'read-failed' }
        }
        [void]$tasks.Add([pscustomobject]@{
            TaskPath=$taskState.TaskPath; TaskName=$taskState.TaskName; State=$taskState.State
            Enabled=$taskState.Enabled; Exists=[bool]$taskState.Exists; ReadSucceeded=[bool]$taskState.ReadSucceeded
            Error=$taskState.Error; MissingReason=$missingReason
        })
    }

    $registry = New-Object System.Collections.Generic.List[object]
    foreach ($t in @($regTargets.ToArray())) {
        $path = if ($t.PSObject.Properties['path']) { [string]$t.path } else { '' }
        $name = if ($t.PSObject.Properties['name']) { [string]$t.name } else { '' }
        if (-not [string]::IsNullOrWhiteSpace($path) -and -not [string]::IsNullOrWhiteSpace($name)) {
            $v = Get-Wtp18RegistryValue -Path $path -Name $name
            [void]$registry.Add([pscustomobject]@{ Path=$path; Name=$name; Exists=$v.Exists; Value=$v.Value; Error=$v.Error; MissingReason=$v.MissingReason })
        }
    }

    $updateServices = New-Object System.Collections.Generic.List[object]
    foreach ($name in @('wuauserv','bits','cryptsvc','trustedinstaller')) {
        try { $svc = Get-Service -Name $name -ErrorAction Stop; [void]$updateServices.Add([pscustomobject]@{ Name=$svc.Name; Status=[string]$svc.Status; StartType=(Get-Wtp18ServiceStartModeSafe -Name $svc.Name -FallbackObject $svc); Exists=$true; Error=$null }) }
        catch { [void]$updateServices.Add([pscustomobject]@{ Name=$name; Status=$null; StartType=$null; Exists=$false; Error=$_.Exception.Message }) }
    }

    $pendingReboot = $false; $pendingSources = New-Object System.Collections.Generic.List[string]
    foreach ($key in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')) {
        try { if (Test-Path -LiteralPath $key) { $pendingReboot = $true; [void]$pendingSources.Add($key) } } catch { $null = $_ }
    }
    try {
        $sm = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue
        if ($sm -and $sm.PendingFileRenameOperations) { $pendingReboot = $true; [void]$pendingSources.Add('HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\PendingFileRenameOperations') }
    } catch { $null = $_ }

    $processCount = $null; $workingSetMb = $null; $commitMb = $null; $processNames = @(); $procs = @()
    try {
        $procs = @(Get-Process -ErrorAction Stop)
        $processCount = $procs.Count
        $processNames = @($procs | Select-Object -ExpandProperty Name -Unique)
        $ws = 0
        foreach ($proc in $procs) { try { $ws += [double]$proc.WorkingSet64 } catch { $null = $_ } }
        $workingSetMb = [math]::Round($ws / 1MB, 1)
    } catch { $processNames = @() }
    $commitSample = Get-Wtp18CommittedMemorySample -Processes $procs
    $commitMb = $commitSample.ValueMb

    $cpuSample = Get-Wtp18IdleCpuSample
    $cpuPercent = Get-Wtp18ObjectNoteProperty -InputObject $cpuSample -Name 'Value' -Default 0
    $cpuPercentSource = Get-Wtp18ObjectNoteProperty -InputObject $cpuSample -Name 'Source' -Default 'unknown'
    $cpuPercentReliable = [bool](Get-Wtp18ObjectNoteProperty -InputObject $cpuSample -Name 'Reliable' -Default $false)
    $startupEntries = @(Get-Wtp18StartupEntries)

    $oemTools = New-Object System.Collections.Generic.List[string]
    foreach ($pattern in @('Armoury','Asus','MyASUS','MSI','Dragon','Lenovo','Vantage','Dell','SupportAssist','HP','OMEN','Razer','Synapse','Corsair','iCUE','Alienware')) {
        try {
            foreach ($pn in @($processNames | Where-Object { $_ -match $pattern })) { if (-not (@($oemTools.ToArray()) -contains $pn)) { [void]$oemTools.Add([string]$pn) } }
        } catch { $null = $_ }
    }

    $appxInventory = @()
    if (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue) {
        try { $appxInventory = @(Get-AppxPackage -ErrorAction Stop) } catch { $appxInventory = @() }
    }
    $xboxPackages = @($appxInventory | Where-Object { [string]$_.Name -like '*Xbox*' } | Select-Object -ExpandProperty Name -Unique)
    $gamingAppPackages = @($appxInventory | Where-Object { [string]$_.Name -ieq 'Microsoft.GamingApp' } | Select-Object -ExpandProperty Name -Unique)
    $gamingServicesPackages = @($appxInventory | Where-Object { [string]$_.Name -ieq 'Microsoft.GamingServices' } | Select-Object -ExpandProperty Name -Unique)
    $gamingServices = @()
    try { $gamingServices = @(Get-Service -Name @('GamingServices','GamingServicesNet') -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name -Unique) } catch { $gamingServices = @() }
    $gamePassSignals = @(@($gamingAppPackages) + @($gamingServicesPackages) + @($gamingServices | ForEach-Object { 'Service:' + [string]$_ }))

    $storePackages = @($appxInventory | Where-Object { [string]$_.Name -ieq 'Microsoft.WindowsStore' } | Select-Object -ExpandProperty Name -Unique)
    $oneDriveDetected = $false
    try {
        if (@($processNames | Where-Object { $_ -match '^OneDrive' }).Count -gt 0) { $oneDriveDetected = $true }
        $oneDriveExe = Join-Path $env:LOCALAPPDATA 'Microsoft\OneDrive\OneDrive.exe'
        if (Test-Path -LiteralPath $oneDriveExe) { $oneDriveDetected = $true }
    } catch { $null = $_ }

    $defender = [ordered]@{ Available=$false; RealtimeProtectionEnabled=$null; Error=$null }
    if (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) {
        try { $mp = Get-MpComputerStatus -ErrorAction Stop; $defender.Available = $true; $defender.RealtimeProtectionEnabled = $mp.RealTimeProtectionEnabled }
        catch { $defender.Error = $_.Exception.Message }
    }

    $vbs = [ordered]@{ Available=$false; VirtualizationBasedSecurityStatus=$null; SecurityServicesRunning=@(); Error=$null }
    try {
        $dg = Get-CimInstance -OperationTimeoutSec 30 -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop
        $vbs.Available = $true
        $vbs.VirtualizationBasedSecurityStatus = $dg.VirtualizationBasedSecurityStatus
        $vbs.SecurityServicesRunning = @($dg.SecurityServicesRunning)
    } catch { $vbs.Error = $_.Exception.Message }

    $secureBoot = [ordered]@{ Available=$false; Enabled=$null; Error=$null }
    if (Get-Command Confirm-SecureBootUEFI -ErrorAction SilentlyContinue) {
        try { $secureBoot.Available = $true; $secureBoot.Enabled = [bool](Confirm-SecureBootUEFI -ErrorAction Stop) }
        catch { $secureBoot.Error = $_.Exception.Message }
    }
    $bitLocker = [ordered]@{ Available=$false; ProtectedVolumes=0; Volumes=@(); Error=$null }
    if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
        try {
            $blv = @(Get-BitLockerVolume -ErrorAction Stop)
            $bitLocker.Available = $true
            $bitLocker.Volumes = @($blv | ForEach-Object { [pscustomobject]@{ MountPoint=$_.MountPoint; ProtectionStatus=[string]$_.ProtectionStatus; VolumeStatus=[string]$_.VolumeStatus } })
            $bitLocker.ProtectedVolumes = @($blv | Where-Object { [string]$_.ProtectionStatus -eq 'On' }).Count
        } catch { $bitLocker.Error = $_.Exception.Message }
    }

    $editionName = Get-Wtp18PowerShellEdition

    $osCaption = $null
    $osVersion = $null
    $osBuildNumber = $null
    $osArchitecture = $null
    $osEditionId = $null
    if ($os) {
        $osCaption = $os.Caption
        $osVersion = $os.Version
        $osBuildNumber = $os.BuildNumber
        $osArchitecture = $os.OSArchitecture
    }
    try {
        $editionProperties = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name EditionID -ErrorAction Stop
        $osEditionId = [string]$editionProperties.EditionID
    } catch { $osEditionId = $null }

    $scan = [ordered]@{
        SchemaVersion=$script:Wtp18SchemaVersion; GeneratedAt=(Get-Date).ToString('o'); Mode='SmartScan'; ReadOnly=$true
        Host=[ordered]@{ PowerShellVersion=$PSVersionTable.PSVersion.ToString(); PSEdition=$editionName }
        System=[ordered]@{ Caption=$osCaption; Version=$osVersion; BuildNumber=$osBuildNumber; OSArchitecture=$osArchitecture; EditionID=$osEditionId; IsLaptop=[bool]$isLaptop; BatteryPresent=[bool]($battery.Count -gt 0); ChassisTypes=@($chassis); Manufacturer=$manufacturer; Model=$model }
        Hardware=[ordered]@{ Manufacturer=$manufacturer; Model=$model; TotalMemoryGB=$totalMemoryGb; CPU=$cpuInfo; Disks=@($diskInfo); GPU=@($gpuInfo); OEMToolsDetected=@($oemTools.ToArray()) }
        Enterprise=[ordered]@{ DomainJoined=[bool]$domainJoined; DomainRole=$domainRole; MdmEnrollmentDetected=[bool]$mdmDetected; Indicators=@($workSchoolIndicators.ToArray()); PossibleMdmEnrollmentKeys=@($possibleMdmEnrollmentKeys.ToArray()) }
        Power=[ordered]@{ ActiveScheme=$activePowerPlan }
        Services=@($services.ToArray()); ScheduledTasks=@($tasks.ToArray()); Registry=@($registry.ToArray())
        Startup=[ordered]@{ Count=@($startupEntries).Count; Entries=@($startupEntries) }
        Appx=[ordered]@{ StoreDetected=(@($storePackages).Count -gt 0); StorePackages=@($storePackages); OneDriveDetected=[bool]$oneDriveDetected }
        Gaming=[ordered]@{ XboxPackages=@($xboxPackages); GamingAppPackages=@($gamingAppPackages); GamingServicesPackages=@($gamingServicesPackages); GamingServices=@($gamingServices); GamePassSignals=@($gamePassSignals); GamePassDetected=(@($gamePassSignals).Count -gt 0) }
        WindowsUpdate=[ordered]@{ PendingReboot=[bool]$pendingReboot; PendingSources=@($pendingSources.ToArray()); Services=@($updateServices.ToArray()) }
        Security=[ordered]@{ Defender=$defender; VBS=$vbs; SecureBoot=$secureBoot; BitLocker=$bitLocker }
        Performance=[ordered]@{ ProcessCount=$processCount; TotalWorkingSetMb=$workingSetMb; CommitMb=$commitMb; CommitMbSource=$commitSample.Source; CommitMbReliable=[bool]$commitSample.Reliable; CommitMbError=$commitSample.Error; CpuPercent=$cpuPercent; CpuPercentSource=$cpuPercentSource; CpuPercentReliable=$cpuPercentReliable; StartupEntryCount=@($startupEntries).Count }
    }

    $scan['AutoProfile'] = Get-Wtp18AutoProfileSuggestion -Scan ([pscustomobject]$scan)

    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) { Write-Wtp18Json -Path $OutputPath -InputObject $scan -Depth 32 | Out-Null }
    return [pscustomobject]$scan
}
