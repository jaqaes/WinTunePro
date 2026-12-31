. (Join-Path $PSScriptRoot "Verify-Package.ps1")
Assert-Wtp20Package -EngineOnly

Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
function Get-Wtp20Analysis {
    # AUDIT: SC-01 SC-02 SC-03 SC-04 SC-05 Z-10 - startup by the Task Manager list, antivirus by
    # Windows Security, CPU as a 10-second average from the live sampler (one reading only when the
    # sampler has none), available memory, hardware by PCI ids. The process count stays as
    # information without points.
    param($CpuAverage=$null)
    $measurements=@(); $now=[DateTime]::UtcNow.ToString('o')
    $powerPlans = $null
    $activePlan = $null
    try {
        $powerPlans = @(Get-Wtp20PowerPlans)
        $activePlan = $powerPlans | Where-Object Active
    } catch {
        $powerPlans = $null
    }
    $hardware = $null
    try { $hardware = Get-Wtp20Hardware } catch { $hardware = $null }
    $sources=@{os='Win32_OperatingSystem';memory='Win32_ComputerSystem';processes='Get-Process';power='powercfg /list';powerPlans='powercfg /list';battery='Win32_Battery';restart='CBS/WU markers';powerName='powercfg /list'
        gpu='Win32_VideoController, PNPDeviceID, qwMemorySize';startupCount='Run keys, Startup folders, StartupApproved';diskFree='Win32_LogicalDisk';memoryAvailable='Win32_OperatingSystem FreePhysicalMemory'
        antivirus='SecurityCenter2 AntiVirusProduct';hardware='Win32_SystemEnclosure, Win32_VideoController, display class keys'
        cpu=$(if ($null -ne $CpuAverage) { 'ProcessorInformation % Processor Utility, 10 s average' } else { 'ProcessorInformation % Processor Utility, one reading' })}
    $o=$null
    foreach($probe in @('os','memory','processes','power','powerPlans','battery','restart','powerName','hardware','gpu','startupCount','cpu','diskFree','memoryAvailable','antivirus')) {
        try {
            $value=switch($probe) {
                hardware {
                    if (!$hardware) { throw 'hardware_unreadable' }
                    $hardware
                }
                memoryAvailable {
                    (Read-Wtp20MemorySample).FreePercent
                }
                antivirus {
                    $av=Get-Wtp20Antivirus
                    [pscustomobject]@{Protected=[bool]$av.Protected;Names=@($av.Names)}
                }
                os { $o=Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 5 -ErrorAction Stop; "$($o.Caption) / $($o.BuildNumber)" }
                memory { if ($hardware -and $hardware.MemoryGb) { $hardware.MemoryGb } else { [math]::Round((Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5 -ErrorAction Stop).TotalPhysicalMemory/1GB,1) } }
                processes { @(Get-Process -ErrorAction Stop).Count }
                power {
                    if (!$activePlan) { throw 'power_read_failed' }
                    $activePlan.Guid
                }
                powerPlans {
                    if (!$powerPlans) { throw 'power_read_failed' }
                    ,$powerPlans
                }
                battery { $b=@(Get-CimInstance Win32_Battery -OperationTimeoutSec 5 -ErrorAction Stop); if($b.Count){@($b | Select-Object BatteryStatus,EstimatedChargeRemaining)}else{'absent'} }
                restart {
                    # Only these two markers; false does not prove a reboot is unnecessary.
                    Get-Wtp20RestartRequired
                }
                powerName {
                    if (!$activePlan) { throw 'power_read_failed' }
                    $activePlan.Name
                }
                startupCount {
                    # Entries switched on, as Task Manager counts them.
                    [int](Get-Wtp20StartupList).Enabled
                }
                cpu {
                    if ($null -ne $CpuAverage) { [int][math]::Round([double]$CpuAverage,0) }
                    else { (Read-Wtp20CpuSample).Load }
                }
                diskFree {
                    $osDisk=$o
                    if (!$osDisk) { $osDisk=Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 5 -ErrorAction Stop }
                    $drive=Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='{0}'" -f $osDisk.SystemDrive) -OperationTimeoutSec 5 -ErrorAction Stop
                    if(!$drive -or !$drive.Size){throw 'disk_missing'}
                    [int][math]::Round(100.0*$drive.FreeSpace/$drive.Size,0)
                }
                gpu {
                    $list=@(Get-CimInstance Win32_VideoController -OperationTimeoutSec 5 -ErrorAction Stop | Where-Object { $_.Name })
                    if($list.Count -eq 0){throw 'gpu_missing'}
                    # AUDIT: Z-10 - NVIDIA (VEN_10DE) or AMD (VEN_1002) by PCI vendor id, not by name.
                    $card=@($list | Where-Object { ([string]$_.PNPDeviceID) -match '(?i)VEN_(10DE|1002)&' -and $_.DriverVersion } | Select-Object -First 1)
                    if($card.Count -eq 0){$card=@($list | Where-Object { $_.DriverVersion -and $_.Name -notmatch 'Microsoft Basic' } | Select-Object -First 1)}
                    if($card.Count -eq 0){$card=@($list | Select-Object -First 1)}
                    $card=$card[0]
                    $age=$null
                    if($card.DriverDate){
                        try {
                            $driverDate=$(if($card.DriverDate -is [datetime]){[datetime]$card.DriverDate}else{[Management.ManagementDateTimeConverter]::ToDateTime([string]$card.DriverDate)})
                            if($driverDate -gt [datetime]'2006-01-01' -and $driverDate -lt [datetime]::Now.AddDays(1)){$age=[int]([datetime]::Now-$driverDate).TotalDays}
                        } catch { $age=$null }
                    }
                    $also=@($list | Where-Object { $_.Name -ne $card.Name } | ForEach-Object { [string]$_.Name })
                    $info=@()
                    if ($hardware) { $info=@($hardware.Gpus | Where-Object { $_.Name -eq [string]$card.Name } | Select-Object -First 1) }
                    [pscustomobject]@{Name=[string]$card.Name;DriverVersion=[string]$card.DriverVersion;AgeDays=$age;Also=$also
                        Vendor=$(if ($info.Count) { $info[0].Vendor } else { $null });VramMb=$(if ($info.Count) { $info[0].VramMb } else { $null })}
                }
            }
            $measurements+= [pscustomobject]@{Id=$probe;Status='measured';Value=$value;Timestamp=$now;Source=$sources[$probe]}
        } catch { $measurements+= [pscustomobject]@{Id=$probe;Status='unavailable';Value=$null;Timestamp=$now;Source=$probe} }
    }
    $score=Get-Wtp20Score $measurements
    [pscustomobject]@{SchemaVersion='wtp20.analysis/1';Id=[guid]::NewGuid().ToString();Timestamp=$now;Measurements=@($measurements);Score=$score.Score;ScoreStatus=$(if($null -eq $score.Score){'not-measured'}else{'measured'});ChecksPassed=$score.Passed;ChecksTotal=$score.Total;Penalties=@($score.Penalties);Sensors='not-measured'}
}
function Get-Wtp20Score {
    # Starts at 100. Each measured problem subtracts points, using the same bands as the v19 scan score.
    # A missing reading is skipped. 100 means none of the readings that exist triggered a penalty.
    param($Measurements)
    $by=@{}
    foreach($row in @($Measurements)){if($row -and $row.Id){$by[$row.Id]=$row}}
    $penalties=New-Object System.Collections.Generic.List[object]
    $passed=0
    $total=0
    $add={
        param($Failed,[int]$Points,[string]$Pl,[string]$En)
        $script:wtpScoreTotal++
        if($Failed){[void]$script:wtpScorePenalties.Add([pscustomobject]@{Points=$Points;Pl=$Pl;En=$En})}
        else{$script:wtpScorePassed++}
    }
    $script:wtpScorePenalties=$penalties
    $script:wtpScorePassed=0
    $script:wtpScoreTotal=0
    $restart=$by['restart']
    if($restart -and $restart.Status -eq 'measured'){
        & $add ([bool]$restart.Value) 12 'Jest znacznik restartu Windows Update albo CBS.' 'A Windows Update or CBS restart marker is present.'
    }
    $gpu=$by['gpu']
    if($gpu -and $gpu.Status -eq 'measured' -and $null -ne $gpu.Value -and $null -ne $gpu.Value.AgeDays){
        $age=[int]$gpu.Value.AgeDays
        $points=$(if($age -gt 365){8}elseif($age -gt 180){4}else{0})
        & $add ($points -gt 0) $points ("Sterownik GPU ma {0} dni." -f $age) ("The GPU driver is {0} days old." -f $age)
    }
    # AUDIT: SC-03 - the process count gives no points: it describes the moment, not a problem.
    $startup=$by['startupCount']
    if($startup -and $startup.Status -eq 'measured' -and $null -ne $startup.Value){
        # AUDIT: SC-01 - entries switched on in the Task Manager list.
        $count=[int]$startup.Value
        $points=$(if($count -gt 30){12}elseif($count -gt 15){6}elseif($count -gt 8){3}else{0})
        & $add ($points -gt 0) $points ("Autostart: {0} włączonych wpisów." -f $count) ("Startup: {0} entries switched on." -f $count)
    }
    # AUDIT: RC2-01 SC-04 SC-05 - transient CPU/RAM stay in Measurements only.
    $disk=$by['diskFree']
    if($disk -and $disk.Status -eq 'measured' -and $null -ne $disk.Value){
        $free=[int]$disk.Value
        $points=$(if($free -lt 15){15}elseif($free -lt 25){8}else{0})
        & $add ($points -gt 0) $points ("Wolne miejsce na dysku systemowym: {0}%." -f $free) ("Free space on the system drive: {0}%." -f $free)
    }
    $antivirus=$by['antivirus']
    if($antivirus -and $antivirus.Status -eq 'measured' -and $null -ne $antivirus.Value){
        # AUDIT: SC-02 - no penalty when another antivirus protects the computer and Defender rests.
        & $add (![bool]$antivirus.Value.Protected) 10 'Zabezpieczenia Windows nie widzą włączonego programu antywirusowego.' 'Windows Security reports no antivirus switched on.'
    }
    $passed=$script:wtpScorePassed
    $total=$script:wtpScoreTotal
    $items=@($penalties.ToArray())
    Remove-Variable wtpScorePenalties,wtpScorePassed,wtpScoreTotal -Scope Script
    if($total -eq 0){return [pscustomobject]@{Score=$null;Passed=0;Total=0;Penalties=@()}}
    $sum=0
    foreach($item in $items){ if($item){$sum+=[int]$item.Points} }
    $value=[int](100-[math]::Min(100,$sum))
    return [pscustomobject]@{Score=$value;Passed=$passed;Total=$total;Penalties=$items}
}
function ConvertFrom-Wtp20PowerList {
    param([string]$Text)
    $items=New-Object System.Collections.Generic.List[object]
    foreach($line in @(([string]$Text) -split '\r?\n')){
        $match=[regex]::Match($line,'([a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12})\s+\((.+)\)(?:\s+(\*))?\s*$')
        if($match.Success){[void]$items.Add([pscustomobject]@{Guid=$match.Groups[1].Value.ToLowerInvariant();Name=$match.Groups[2].Value.Trim();Active=[bool]$match.Groups[3].Value})}
    }
    return @($items.ToArray())
}
function Get-Wtp20PowerPlans {
    $raw = Invoke-Wtp20PowerCfg -Arguments @('/list')
    $plans = @(ConvertFrom-Wtp20PowerList ($raw -join "`n"))
    if (@($plans | Where-Object Active).Count -ne 1 -or
        @($plans.Guid | Select-Object -Unique).Count -ne $plans.Count) {
        throw 'power_inventory_invalid'
    }
    return $plans
}
function Get-Wtp20JournalRoot {
    param([string]$Directory)
    if($Directory){return $Directory}
    # AUDIT: P0-09 - the desk user's profile, also under another administrator.
    return (Join-Path (Get-Wtp20OwnerLocalAppData) 'WinTunePro\v20-preview\journal')
}
function Save-Wtp20Journal {
    param([Parameter(Mandatory=$true)]$Plan,[Parameter(Mandatory=$true)][ValidateSet('granted','denied')][string]$Consent,[string]$Directory,[switch]$ExcludeActions)
    if($Consent -ne 'granted'){throw 'consent_required'}
    if($Plan.SchemaVersion -notin @('wtp20.plan/1','wtp20.plan/2')){throw 'unsupported_schema'}
    $id=[guid]::NewGuid().ToString()
    $entry=[pscustomobject]@{
        SchemaVersion='wtp20.journal/1';Id=$id;AnalysisId=[string]$Plan.AnalysisId;Tier=[string]$Plan.Tier
        State='journaled';Consent='preview-only';Executable=$false;Actions=@();CandidateCount=@($Plan.Candidates).Count
        Reason=[string]$Plan.Reason;Result='not-executed';Rollback='not-required'
        PreviewActions=@($Plan.Candidates | Select-Object Id, BeforeGuid, TargetGuid, BeforeName, TargetName, Eligibility)
        SelectedActionCount=$(if ($ExcludeActions) { 0 } else { @($Plan.Actions).Count })
        Timestamp=[DateTimeOffset]::UtcNow.ToString('o')
    }
    Write-Wtp20Json (Join-Path (Get-Wtp20JournalRoot $Directory) ($id+'.json')) $entry
    return $entry
}
function Get-Wtp20Journal {
    param([string]$Directory)
    $root=Get-Wtp20JournalRoot $Directory
    if(-not (Test-Path -LiteralPath $root)){return @()}
    $rows=New-Object System.Collections.Generic.List[object]
    foreach($file in @(Get-ChildItem -LiteralPath $root -Filter '*.json' -File -ErrorAction SilentlyContinue)){
        try{
            $obj=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if($obj.SchemaVersion -eq 'wtp20.journal/1' -and $obj.Result -eq 'not-executed'){[void]$rows.Add($obj)}
        }catch{}
    }
    return @($rows | Sort-Object Timestamp -Descending)
}
function Undo-Wtp20Journal {
    param([Parameter(Mandatory=$true)]$Entry)
    if($Entry.SchemaVersion -ne 'wtp20.journal/1'){throw 'unsupported_schema'}
    if($Entry.Result -ne 'not-executed'){throw 'rollback_unproven'}
    return [pscustomobject]@{SchemaVersion='wtp20.journal/1';Id=[string]$Entry.Id;Status='not-executed';Changed=$false}
}
function Get-Wtp20InstalledGames {
    # AUDIT: NF-02 - a game whose folder holds a running process of this session gets Running and
    # goes to the top of the list.
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    $paths=@(foreach ($process in @(Get-Process -ErrorAction SilentlyContinue)) {
        try { if ($process.SessionId -eq $session -and $process.Path) { ([string]$process.Path).ToLowerInvariant() } } catch { $null=$_ }
    })
    @(Get-Wtp19InstalledApplications | ForEach-Object {
        $folder=([string]$_.InstallPath).TrimEnd('\').ToLowerInvariant()
        $running=$_.Kind -eq 'game' -and $folder.Length -gt 3 -and @($paths | Where-Object { $_.StartsWith($folder+'\') }).Count -gt 0
        $_ | Add-Member -NotePropertyName Running -NotePropertyValue ([bool]$running) -Force -PassThru
    } | Sort-Object @{Expression={if ($_.Running) {0} else {1}}},Title)
}
function Get-Wtp20RunningApps {
    Import-Wtp20Component Games
    @(Get-Wtp19RunningApplications -IncludeBrowsers)
}
function Invoke-Wtp20Command {
    param([Parameter(Mandatory=$true)]$Command)
    $allowed=@('SchemaVersion','Id','CorrelationId','Timestamp','Operation','Analysis','Tier')
    foreach($p in $Command.PSObject.Properties.Name){if($p -notin $allowed){throw 'unknown_field'}}
    if($Command.SchemaVersion -ne 'wtp20.command/1'){throw 'unsupported_schema'}
    $g=[guid]::Empty
    if(![guid]::TryParse([string]$Command.Id,[ref]$g) -or ![guid]::TryParse([string]$Command.CorrelationId,[ref]$g)){throw 'invalid_id'}
    $stamp=[DateTimeOffset]::Parse($Command.Timestamp)
    if([math]::Abs(([DateTimeOffset]::UtcNow-$stamp).TotalMinutes) -gt 15){throw 'stale_command'}
    $result=switch($Command.Operation){
        'analyze' {Get-Wtp20Analysis}
        'plan' {New-Wtp20Plan -Analysis $Command.Analysis -Tier $Command.Tier}
        default {throw 'unsupported_operation'}
    }
    [pscustomobject]@{SchemaVersion='wtp20.event/1';Id=$Command.Id;CorrelationId=$Command.CorrelationId;Status='completed';Result=$result}
}
function Import-Wtp20Measure {
    # AUDIT: MIG-10 - the measurement module loads from v20\measure.
    $path=Join-Path $PSScriptRoot 'measure\WinTunePro.Measure.psm1'
    if(-not (Test-Path -LiteralPath $path -PathType Leaf)){throw 'measure_module_missing'}
    Import-Module $path -Force -DisableNameChecking
}
function Get-Wtp20StartupList {
    # AUDIT: D-11 - the Task Manager list with each entry's on/off state (Sampler.ps1).
    return Get-Wtp20StartupEntries
}
function Get-Wtp20DnsComparison {
    Import-Wtp20Measure
    return Measure-Wtp18Dns -Samples 3
}
function Get-Wtp20GameReadiness {
    param([ValidateSet('pl','en')][string]$Language='pl')
    Import-Wtp20Measure
    Set-Wtp18MeasureLanguage $Language | Out-Null
    return Get-Wtp18GameReadiness
}
function Write-Wtp20Json {
    param([Parameter(Mandatory=$true)][string]$Path,[Parameter(Mandatory=$true)]$Value)
    $full=[IO.Path]::GetFullPath($Path);$dir=[IO.Path]::GetDirectoryName($full)
    [void][IO.Directory]::CreateDirectory($dir)
    $tmp=$full+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try {
        $bytes=[Text.Encoding]::UTF8.GetBytes(($Value | ConvertTo-Json -Depth 30))
        $fs=[IO.File]::Open($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try {$fs.Write($bytes,0,$bytes.Length);$fs.Flush($true)}finally{$fs.Dispose()}
        if([IO.File]::Exists($full)){[IO.File]::Replace($tmp,$full,($full+'.bak'))}else{[IO.File]::Move($tmp,$full)}
    } finally {if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}
. (Join-Path $PSScriptRoot 'EngineText.ps1')
. (Join-Path $PSScriptRoot 'Native.ps1')
. (Join-Path $PSScriptRoot 'Sampler.ps1')
. (Join-Path $PSScriptRoot 'PowerNative.ps1')
. (Join-Path $PSScriptRoot 'shared\Evidence.ps1')
. (Join-Path $PSScriptRoot 'PowerTransaction.ps1')
. (Join-Path $PSScriptRoot 'Platform.ps1')
. (Join-Path $PSScriptRoot 'TimedDebloat.ps1')
. (Join-Path $PSScriptRoot 'Guarded.ps1')
. (Join-Path $PSScriptRoot 'Tuning.ps1')
. (Join-Path $PSScriptRoot 'Gaming.ps1')
. (Join-Path $PSScriptRoot 'GamePresets.ps1')
. (Join-Path $PSScriptRoot 'Timeline.ps1')
. (Join-Path $PSScriptRoot 'RecoveryIndex.ps1')
Export-ModuleMember -Function Read-RcDebloat,Get-RcHistory,Set-Wtp20DarkTitleBar,Get-Wtp20AppxRecovery,Save-Wtp20RecoveryPlan
. (Join-Path $PSScriptRoot 'Commands.ps1')
. (Join-Path $PSScriptRoot 'Profiles.ps1')
. (Join-Path $PSScriptRoot 'PowerPresets.ps1')
. (Join-Path $PSScriptRoot 'Suite.ps1')
. (Join-Path $PSScriptRoot 'SelectionPlan.ps1')
# AUDIT: RC4-03 - leftovers of WinTunePro 19 in autostart (scan, repair with a copy, undo).
. (Join-Path $PSScriptRoot 'LegacyAutostart.ps1')
# AUDIT: RC4-06 - old WinTunePro 19 copies of the taskbar and the Start layout (checked import).
. (Join-Path $PSScriptRoot 'LegacyShell.ps1')
. (Join-Path $PSScriptRoot 'RemovalSets.ps1')
. (Join-Path $PSScriptRoot 'RepairViews.ps1')
. (Join-Path $PSScriptRoot 'LibraryTools.ps1')
. (Join-Path $PSScriptRoot 'HealthReport.ps1')
. (Join-Path $PSScriptRoot 'Recommend.ps1')
. (Join-Path $PSScriptRoot 'Drift.ps1')
. (Join-Path $PSScriptRoot 'GameProfiles.ps1')
. (Join-Path $PSScriptRoot 'Measurement.ps1')
. (Join-Path $PSScriptRoot 'SmartLab.ps1')
Export-ModuleMember -Function Invoke-WtpLab
. (Join-Path $PSScriptRoot 'RuleEngine.ps1')
# AUDIT: U18-RULES - Automation 2.0 for the window and the tests.
Export-ModuleMember -Function Assert-WtpRule,Find-WtpRule,Get-WtpRuleConflicts,Get-WtpRules,Save-WtpRules,Get-WtpRuleState,Invoke-WtpRuleTick
. (Join-Path $PSScriptRoot 'Extensions.ps1')
# AUDIT: U19-EXT - Extension Manager for the window and the tests.
Export-ModuleMember -Function Test-WtpExtManifest,Read-WtpExtPackage,Get-WtpExtensions,Get-WtpExtensionOffer,Install-WtpExtension,Set-WtpExtensionEnabled,Uninstall-WtpExtension,Export-WtpExtension,New-WtpExtensionPackage,Get-WtpExtensionReview,Invoke-WtpExtensionRecipe,Invoke-WtpExtensionOp,Get-WtpExtHistory,Add-WtpExtEvent,Assert-WtpExtensionApply
. (Join-Path $PSScriptRoot 'SelfTest.ps1')

Export-ModuleMember -Function Get-Wtp20Analysis,Get-Wtp20Score,ConvertFrom-Wtp20PowerList,Get-Wtp20PowerPlans,Get-Wtp20InstalledGames,Get-Wtp20RunningApps,Get-Wtp20StartupList,Get-Wtp20DnsComparison,Get-Wtp20GameReadiness,New-Wtp20Plan,New-Wtp20ManualPowerPlan,Get-Wtp20PowerLabStatus,Invoke-Wtp20PowerPlan,Get-Wtp20PowerTransactions,Undo-Wtp20PowerTransaction,Save-Wtp20Journal,Get-Wtp20Journal,Undo-Wtp20Journal,Invoke-Wtp20Command,Write-Wtp20Json
Export-ModuleMember -Function Get-Wtp20ProfileCatalog,Get-Wtp20Profile,Select-Wtp20SmartProfile,Get-Wtp20SpecSheet,Get-Wtp20DebloatCatalog,Invoke-Wtp20ProfilePreview,Invoke-Wtp20ProfileApply,New-Wtp20PowerPreset,Get-Wtp20ProfilePlanHash,Format-Wtp20PlanRow,Format-Wtp20PlanState,Get-Wtp20Recommendations,Get-Wtp20RecommendFacts,New-Wtp20HardwareAdvice,Get-Wtp20DriftReport,Format-Wtp20DriftRow,Get-Wtp20WindowsBuildRevision,Get-Wtp20GameProfiles,Find-Wtp20AssignedGame,Invoke-Wtp20MeasuredApply,Get-Wtp20MeasurementVerdict,Get-Wtp20Measurement
Export-ModuleMember -Function Get-Wtp20ExtendedAnalysis,Get-Wtp20RepairReview,Invoke-Wtp20Repair,Get-Wtp20TechnicalHistory,Get-Wtp20TuneOptions,New-Wtp20TunePlan,Invoke-Wtp20TunePlan,Undo-Wtp20TuneAction
Export-ModuleMember -Function Get-Wtp20GameTargets,Get-Wtp20GameSession,Start-Wtp20GameSession,Stop-Wtp20GameSession,Get-Wtp20FrameReport,Invoke-Wtp20Capture,Get-Wtp20MinecraftReview,Invoke-Wtp20MinecraftProfile,Undo-Wtp20MinecraftProfile
Export-ModuleMember -Function Get-Wtp20PerformanceSample,Get-Wtp20Timeline,Add-Wtp20TimelineSample,Compare-Wtp20PerformanceSample
Export-ModuleMember -Function Switch-Wtp20ManualPlan,Complete-Wtp20PowerTransaction
Export-ModuleMember -Function Invoke-Wtp20Workflow
Export-ModuleMember -Function New-Wtp20Suite,Format-Wtp20SuiteText,Invoke-Wtp20SuiteOp,Get-Wtp20DebloatScan,Get-Wtp20DebloatTierTable,Get-Wtp20PrivacyCatalog,Get-Wtp20PrivacyState,Get-Wtp20FullSpec,Get-Wtp20BootReport,Get-Wtp20OemScan,Get-Wtp20HardeningState,Get-Wtp20SysprepReadiness,Get-Wtp20BackupPreview,Get-Wtp20AppPack,Get-Wtp20AutomationStatus,Get-Wtp20LibraryIndex,Get-Wtp20VoiceCard,Get-Wtp20GamePresetIndex,Get-Wtp20CauseReport

Export-ModuleMember -Function Invoke-Wtp20GuardedOperation,Use-Wtp20Mutation

Export-ModuleMember -Function Invoke-Wtp20PowerManage

Export-ModuleMember -Function Get-Wtp20GamePresetChoices

Export-ModuleMember -Function Get-Wtp20ShellBackups,Get-Wtp20LegacyShellBackups

Export-ModuleMember -Function Get-Wtp20OemPresets

# AUDIT: P0-04 P0-07 P1-03 - functions the window calls directly.
Export-ModuleMember -Function Get-Wtp20HardeningPlanHash,Get-Wtp20HardeningCatalog,Get-Wtp20OpenGameSessions
# AUDIT: P1-05b - ranges for the custom power plan window.
Export-ModuleMember -Function Get-Wtp20PowerPresetLimits
# AUDIT: P0-05 - Debloat plan, durations and the approved-plan hash for the consent window.
Export-ModuleMember -Function Get-Wtp20ImportPreview,Get-Wtp20DebloatPlanHash,Test-Wtp20DebloatDuration,Format-Wtp20DebloatPlanLines,Get-Wtp20DebloatLaunchers,Get-Wtp20DebloatServiceRules,Get-Wtp20RunningGames
# AUDIT: D-01 D-11 D-12 SC-04 Z-10 - live sampler and the facts behind the health score.
Export-ModuleMember -Function Start-Wtp20Sampler,Get-Wtp20SamplerCpuAverage,Get-Wtp20Hardware,Get-Wtp20Antivirus,Get-Wtp20StartupEntries
# AUDIT: D-17 - Windows power mode with a read-back.
Export-ModuleMember -Function Get-Wtp20PowerMode,Set-Wtp20PowerMode
# AUDIT: P1-09 - restore point policy for the consent windows.
Export-ModuleMember -Function Get-Wtp20RestorePointPolicy,Test-Wtp20NeedsRestorePoint
# AUDIT: NF-03 NF-07
Export-ModuleMember -Function Get-Wtp20DnsProvider,Get-Wtp20DnsFastestPlan,Test-Wtp20DomainMember

Export-ModuleMember -Function Get-Wtp20TimedPlanHash
# AUDIT: D-09 - the selection plan (Privacy, Appx, OEM) for the window and the tests.
Export-ModuleMember -Function New-Wtp20SelectionRequest,Get-Wtp20SelectionState,Get-Wtp20SelectionPlanHash,Get-Wtp20RenovationChoiceState
# AUDIT: A2-03 A2-06 A2-07 A2-15 - restored WinTunePro 19 choices (Appx sets, vendor groups, Fast Startup, Renovation).
Export-ModuleMember -Function Get-Wtp20AppxPresets,Get-Wtp20VendorServiceGroups,Get-Wtp20FastStartupState,Get-Wtp20Text,Get-Wtp20PreviewOnlyProfiles
