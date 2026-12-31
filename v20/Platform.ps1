# Loaded in the Engine module. Public operations expose fixed commands and data.
# AUDIT: MIG-06 - classic operations run from v20\classic.
$script:classicEntry = Join-Path $PSScriptRoot 'classic\Classic.ps1'
# AUDIT: MIG-08 - the v18 catalog, profiles and rules (data\v18) are read from v20.
$script:projectRoot = $PSScriptRoot
$script:domainMember = $null

function Import-Wtp20Component {
    param([ValidateSet('Engine.V18','Games')][string]$Name)
    # AUDIT: MIG-10 - the v18 modules load from their v20 folders (were Components\src).
    $modulePath = if ($Name -eq 'Games') { Join-Path $PSScriptRoot 'games\WinTunePro.Games.psm1' }
        else { Join-Path $PSScriptRoot 'engine\WinTunePro.Engine.V18.psm1' }
    if ($Name -eq 'Engine.V18') {
        $hardening = Join-Path $PSScriptRoot 'hardening\WinTunePro.Hardening.psm1'
        Import-Module $hardening -Global -DisableNameChecking -ErrorAction Stop
    }
    Import-Module $modulePath -DisableNameChecking -ErrorAction Stop
}

function Test-Wtp20ForeignAdmin {
    # AUDIT: P0-09 - set by Elevated.ps1 when another administrator approved UAC.
    return ([Environment]::GetEnvironmentVariable('WTP20_FOREIGN_ADMIN','Process') -eq '1')
}

function Get-Wtp20OwnerLocalAppData {
    # AUDIT: P0-09 D-08 - WinTunePro state belongs to the person at the desk, also when another
    # administrator approved UAC; Elevated.ps1 resolved that profile from ProfileList.
    $owner = [Environment]::GetEnvironmentVariable('WTP20_OWNER_LOCALAPPDATA','Process')
    if ($owner -and (Test-Wtp20ForeignAdmin)) { return $owner }
    return [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
}

function Get-Wtp20OwnerSid {
    # AUDIT: P0-09 - records written for the desk user carry that user's SID.
    $owner = [Environment]::GetEnvironmentVariable('WTP20_OWNER_SID','Process')
    if ($owner -and (Test-Wtp20ForeignAdmin)) { return $owner }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    try { return $identity.User.Value } finally { $identity.Dispose() }
}

function Get-Wtp20StatePath {
    param([string]$Child)
    $local = Get-Wtp20OwnerLocalAppData
    if (!$local) { throw 'local_state_unavailable' }
    return (Join-Path (Join-Path $local 'WinTunePro\v20-preview') $Child)
}

function Get-Wtp20RestorePointPolicy {
    # AUDIT: P1-09 - organization policies for System Restore (HKLM\SOFTWARE\Policies, readable without
    # UAC). DisableSR=1 turns System Restore off, so no restore point can be made. DisableConfig=1 only
    # stops turning System Protection on; a drive that already has it still gets a point.
    $values=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore' -ErrorAction SilentlyContinue
    $set=@{DisableSR=$false;DisableConfig=$false}
    foreach ($name in @('DisableSR','DisableConfig')) {
        if ($values -and $values.PSObject.Properties[$name]) {
            $number=0
            if ([int]::TryParse([string]$values.$name,[ref]$number)) { $set[$name]=$number -eq 1 }
        }
    }
    $drive=[IO.Path]::GetPathRoot([Environment]::SystemDirectory).TrimEnd('\')
    [pscustomobject]@{DisableSR=[bool]$set['DisableSR'];DisableConfig=[bool]$set['DisableConfig'];Drive=$drive}
}

function Test-Wtp20DomainMember {
    # AUDIT: NF-07 - a computer joined to an organisation's Active Directory domain. Its IT department
    # owns the settings, so WinTunePro only reads there. NetGetJoinInformation first (no WMI); CIM
    # with a time limit when the native helper is not available (for example Constrained Language).
    # A clear answer is kept for the process; no answer at all means "not a domain computer".
    if ($null -ne $script:domainMember) { return $script:domainMember }
    $state=-1
    try { $state=[int](Initialize-Wtp20Native)::JoinStatus() } catch { $state=-1 }
    if ($state -le 0) {
        try { $state=$(if ([bool](Get-CimInstance -ClassName Win32_ComputerSystem -OperationTimeoutSec 10 -ErrorAction Stop).PartOfDomain) { 3 } else { 2 }) } catch { return $false }
    }
    $script:domainMember=($state -eq 3)
    return $script:domainMember
}

function Assert-Wtp20LabConsent {
    # AUDIT: NF-07 - -AllowOnDomain only for taking a change back, an export or a shutdown.
    param([switch]$PowerLab,[switch]$HostConsent,[switch]$Consent,[switch]$AllowOnDomain)
    if (!$Consent) { throw 'consent_required' }
    if (!$AllowOnDomain -and (Test-Wtp20DomainMember)) { throw 'domain_read_only' }
    if (!$PowerLab -and $HostConsent) { return }
    $status = Get-Wtp20PowerLabStatus -PowerLab:$PowerLab
    if ($status -ne 'lab-ready') { throw $status }
}

function Get-Wtp20LocalFile {
    param([string]$Path,[string]$Extension,[long]$MaxBytes,[switch]$AllowEmpty)
    if ($Path -notmatch '\A[A-Za-z]:[\\/]') { throw 'local_path_required' }
    $full = [IO.Path]::GetFullPath($Path)
    if ($full.Substring(2).Contains(':') -or [IO.Path]::GetExtension($full) -ine $Extension) { throw 'unsupported_file' }
    $file = Get-Item -LiteralPath $full -Force
    if ($file -isnot [IO.FileInfo] -or (!$AllowEmpty -and $file.Length -eq 0) -or $file.Length -gt $MaxBytes) { throw 'unsupported_file' }
    for ($item = $file; $item; $item = $(if ($item -is [IO.FileInfo]) { $item.Directory } else { $item.Parent })) {
        # AUDIT: S11 - a OneDrive placeholder is not a link; junctions and symbolic links still are.
        if (Test-Wtp20LinkPoint $item.FullName) { throw 'reparse_path' }
    }
    return $file
}

function Get-Wtp20ExtendedAnalysis {
    Import-Wtp20Component Engine.V18
    $scan = Invoke-Wtp18SmartScan
    $findings = New-Object System.Collections.Generic.List[object]
    if ($scan.WindowsUpdate.PendingReboot) {
        $findings.Add([pscustomobject]@{Id='windows.pending-restart';Source='CBS/Windows Update';Severity='review';Confidence='marker';Value=$true})
    }
    if ($scan.Enterprise.DomainJoined -or $scan.Enterprise.MdmEnrollmentDetected) {
        $findings.Add([pscustomobject]@{Id='windows.managed';Source='Win32_ComputerSystem/MDM';Severity='review';Confidence='indicator';Value=$true})
    }
    $storage = @()
    $storageStatus = 'unavailable'
    try {
        $storage = @(Get-PhysicalDisk -ErrorAction Stop | Select-Object FriendlyName,MediaType,HealthStatus,OperationalStatus)
        if ($storage.Count) { $storageStatus = 'reported' }
        foreach ($disk in $storage) {
            if ([string]$disk.HealthStatus -in @('Warning','Unhealthy')) {
                $findings.Add([pscustomobject]@{Id='storage.health-warning';Source='Get-PhysicalDisk';Severity='review';Confidence='provider';Value=[string]$disk.HealthStatus})
            }
        }
    } catch { $storageStatus = 'unavailable' }
    $events = @()
    $eventStatus = 'reported'
    try {
        $ids = @(7,51,55,129,153,157,4101,1001)
        $recent = @(Get-WinEvent -FilterHashtable @{LogName='System';StartTime=(Get-Date).AddDays(-7);Id=$ids} -MaxEvents 100 -ErrorAction Stop)
        $events = @($recent | Group-Object ProviderName,Id | Sort-Object Count -Descending |
            Select-Object @{n='ProviderAndId';e={$_.Name}},Count)
    } catch {
        if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { $eventStatus = 'unavailable' }
    }
    $sensors = $null
    try { $sensors = Get-Wtp20GameReadiness } catch { $sensors = $null }
    [pscustomobject]@{
        SchemaVersion='wtp20.diagnostics/1'; Timestamp=[DateTimeOffset]::UtcNow.ToString('o')
        OS=$scan.System.Caption; Build=$scan.System.BuildNumber; CPU=$scan.Hardware.CPU
        MemoryGB=$scan.Hardware.TotalMemoryGB; StartupCount=$scan.Startup.Count
        CpuLoad=$(if ($scan.Performance.CpuPercentReliable) { $scan.Performance.CpuPercent } else { $null })
        GpuTemperature=$(if ($sensors) { $sensors.GpuTempC } else { $null })
        StorageStatus=$storageStatus; Storage=$storage; EventsStatus=$eventStatus; Events=$events
        EventDays=7; EventLimit=100; Findings=@($findings.ToArray())
    }
}

function Get-Wtp20RepairReview {
    Import-Wtp20Component Engine.V18
    $guard = Get-Wtp18WindowsUpdateGuardReport
    $os = Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 5
    $drive = Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='{0}'" -f $os.SystemDrive) -OperationTimeoutSec 5
    [pscustomobject]@{
        SchemaVersion='wtp20.repair-review/1'; Timestamp=[DateTimeOffset]::UtcNow.ToString('o')
        UpdateStatus=$guard.Summary.Status; UpdateFindings=@($guard.Findings | Select-Object Id,Status,Severity)
        SystemDriveFreeGB=$(if ($drive) { [Math]::Round($drive.FreeSpace/1GB,1) } else { $null })
        Admin=Test-Wtp18Administrator; SystemImage='not-checked'; Actions=@(
            [pscustomobject]@{Id='image-check';RequiresElevation=$true;Reversible=$false;Effect='diagnostic'},
            [pscustomobject]@{Id='image-repair';RequiresElevation=$true;Reversible=$false;Effect='servicing'},
            [pscustomobject]@{Id='files-repair';RequiresElevation=$true;Reversible=$false;Effect='servicing'}
        )
    }
}

function Assert-Wtp20ServicingPreconditions {
    # AUDIT: RC3-10 (P1-10) - one set of conditions for every Windows servicing repair (DISM, SFC),
    # whichever page starts it: the Repair page and the Renovation component-store repair (CBS).
    # Lab mode, administrator, no pending or unknown Windows Update state, 10 GB free, mains power,
    # and no earlier repair tool still running.
    param([switch]$PowerLab)
    if (!$PowerLab) { throw 'repair_lab_required' }
    Import-Wtp20Component Engine.V18
    if (!(Test-Wtp18Administrator)) { throw 'administrator_required' }
    $review = Get-Wtp20RepairReview
    if ($review.UpdateStatus -eq 'Deferred' -or @($review.UpdateFindings | Where-Object { $_.Severity -eq 'Critical' -or $_.Status -eq 'Unknown' }).Count) { throw 'repair_update_pending' }
    if ($null -eq $review.SystemDriveFreeGB -or $review.SystemDriveFreeGB -lt 10) { throw 'repair_disk_space' }
    $power = Get-Wtp20AcPowerState
    if (!$power.OnAC) { throw 'repair_ac_required' }
    $repairDir = Get-Wtp20StatePath 'repair'
    if ([IO.Directory]::Exists($repairDir)) {
        foreach ($fileRecord in Get-ChildItem -LiteralPath $repairDir -File -Filter '*.json') {
            $previous = try { Get-Content -LiteralPath $fileRecord.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
            if (!$previous -or $previous.State -notin @('running','timed-out','outcome-unknown') -or
                !$previous.PSObject.Properties['ProcessId'] -or !$previous.ProcessId) { continue }
            $prior = Get-Process -Id $previous.ProcessId -ErrorAction SilentlyContinue
            if ($prior -and $prior.StartTime.ToUniversalTime().ToString('o') -ceq $previous.ProcessStartedUtc) { throw 'repair_still_running' }
        }
    }
    return $review
}

function Invoke-Wtp20Repair {
    param([Parameter(Mandatory=$true)][ValidateSet('image-check','image-repair','files-repair')][string]$Action,
        [switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    # AUDIT: NF-07 - the image check only reads, so it also runs on a domain computer.
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain:($Action -eq 'image-check')
    if ($Action -ne 'image-check' -and !$PowerLab) { throw 'repair_lab_required' }
    Import-Wtp20Component Engine.V18
    if (!(Test-Wtp18Administrator)) { throw 'administrator_required' }
    if ($Action -ne 'image-check') {
        # AUDIT: RC3-10 (P1-10) - the same checks as the Renovation CBS repair (one function).
        $review = Assert-Wtp20ServicingPreconditions -PowerLab:$PowerLab
    } else {
        $review = Get-Wtp20RepairReview
    }
    $name = if ($Action -eq 'files-repair') { 'sfc.exe' } else { 'dism.exe' }
    $arguments = switch ($Action) {
        'image-check' { '/Online /Cleanup-Image /CheckHealth' }
        'image-repair' { '/Online /Cleanup-Image /RestoreHealth' }
        'files-repair' { '/scannow' }
    }
    $file = Get-Wtp20LocalFile (Join-Path ([Environment]::SystemDirectory) $name) '.exe' 20MB
    $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName
    if ($signature.Status -ne 'Valid' -or !$signature.SignerCertificate -or
        $signature.SignerCertificate.Subject -notmatch '(?i)(?:^|,\s*)O=Microsoft Corporation(?:,|$)') {
        throw 'repair_signature_invalid'
    }
    $scope = Get-Wtp20PowerStore
    $scope.Lock='Global\WinTunePro20.Repair.'+$scope.Machine
    Use-Wtp20PowerLock $scope {
        $repairDir=Get-Wtp20StatePath 'repair'
        if ([IO.Directory]::Exists($repairDir)) {
            foreach ($fileRecord in Get-ChildItem -LiteralPath $repairDir -File -Filter '*.json') {
                $previous=Get-Content -LiteralPath $fileRecord.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($previous.State -notin @('running','timed-out','outcome-unknown') -or
                    !$previous.PSObject.Properties['ProcessId'] -or !$previous.ProcessId) { continue }
                $prior=Get-Process -Id $previous.ProcessId -ErrorAction SilentlyContinue
                if ($prior -and $prior.StartTime.ToUniversalTime().ToString('o') -ceq $previous.ProcessStartedUtc) {
                    throw 'repair_still_running'
                }
            }
        }
        $id = [guid]::NewGuid().ToString()
        $date = [DateTimeOffset]::UtcNow.ToString('o')
        $path = Get-Wtp20StatePath ("repair\"+$id+'.json')
        $record = [pscustomobject]@{SchemaVersion='wtp20.repair-result/2';Id=$id;Action=$Action;Timestamp=$date
            State='starting';ExitCode=$null;Reversible=$false;Result='not-verified';Output='';ProcessId=$null;ProcessStartedUtc=$null}
        Write-Wtp20Json $path $record
        $runner = New-Object Diagnostics.ProcessStartInfo
        $runner.FileName=$file.FullName
        $runner.Arguments=$arguments
        $runner.UseShellExecute=$false
        $runner.CreateNoWindow=$true
        $runner.RedirectStandardOutput=$true
        $runner.RedirectStandardError=$true
        $process=$null
        try {
            $process=[Diagnostics.Process]::Start($runner)
            $record.ProcessId=$process.Id
            $record.ProcessStartedUtc=$process.StartTime.ToUniversalTime().ToString('o')
            $record.State='running'
            Write-Wtp20Json $path $record
            $stdout=$process.StandardOutput.ReadToEndAsync()
            $stderr=$process.StandardError.ReadToEndAsync()
            # AUDIT: Z-13 P0-10 - DISM and SFC get at most 30 minutes (the read-only check 10). After the limit
            # the tool and its child processes (DismHost) are ended by their own PID, never by name.
            $limit=if ($Action -eq 'image-check') { 600000 } else { 1800000 }
            if (!$process.WaitForExit($limit)) {
                $taskkill=Join-Path ([Environment]::SystemDirectory) 'taskkill.exe'
                try { $null=Invoke-Wtp20NativeTool -Path $taskkill -Arguments @('/PID',[string]$process.Id,'/T','/F') -TimeoutMs 30000 } catch { $null=$_ }
                if (!$process.WaitForExit(10000)) { try { $process.Kill() } catch { $null=$_ } }
                $ended=$process.WaitForExit(5000)
                $record.State=if ($ended) { 'timed-out' } else { 'outcome-unknown' }
                $record.Output=if ($ended) {
                    'The tool exceeded its time limit of {0} min and was ended (PID {1}). Run the repair again later.' -f [int]($limit/60000),$process.Id
                } else {
                    'The tool exceeded its time limit and could not be ended (PID {0}). Check it before retrying.' -f $process.Id
                }
                Write-Wtp20Json $path $record
                return $record
            }
            $record.ExitCode=$process.ExitCode
            $record.State=if ($process.ExitCode -eq 0) {'completed'} elseif ($process.ExitCode -eq 3010) {'restart-required'} else {'failed'}
            $combined=($stdout.GetAwaiter().GetResult()+"`n"+$stderr.GetAwaiter().GetResult()).Replace([string][char]0,'').Trim()
            $record.Output=$combined.Substring([Math]::Max(0,$combined.Length-12000))
            Write-Wtp20Json $path $record
            return $record
        } catch {
            $record.State=if ($process) {'outcome-unknown'} else {'start-failed'}
            $record.Output=$_.Exception.Message
            Write-Wtp20Json $path $record
            return $record
        } finally { if ($process) { $process.Dispose() } }
    }
}

# AUDIT: A09
function Test-Wtp20ReportOwner($File,$Entry) {
    try {
        $sid=Get-Wtp20OwnerSid
        if (!$sid -or (Get-Acl -LiteralPath $File).GetOwner([Security.Principal.SecurityIdentifier]).Value -ne $sid) { return $false }
        foreach ($key in 'UserSid','OwnerSid') {
            if ($Entry.PSObject.Properties[$key] -and $Entry.$key -ne $sid) { return $false }
        }
        return $true
    } catch { return $false }
}
function Get-Wtp20TechnicalHistory {
    param([switch]$ReportOnly)
    foreach ($kind in @('repair','tune','profiles')) {
        $dir=Get-Wtp20StatePath $kind
        if (Test-Path -LiteralPath $dir -PathType Container) {
            $closed=0
            foreach ($file in Get-ChildItem -LiteralPath $dir -File -Filter '*.json' | Sort-Object LastWriteTime -Descending) {
                try {
                    $entry=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($ReportOnly -and !(Test-Wtp20ReportOwner $file.FullName $entry)) { continue }
                    $ids=@()
                    $items=@()
                    if ($kind -eq 'tune' -and $entry.SchemaVersion -eq 'wtp20.tune-result/2') {
                        $items=@($entry.Items)
                        $ids=@($items | Where-Object State -in @('applying','committed','undoing','recovery-required') | ForEach-Object Id)
                    } elseif ($kind -eq 'tune' -and $entry.State -in @('committed','partial','rollback-recorded')) {
                        $ids=@($entry.ActionIds)
                    }
                    if (!$ids.Count -and $entry.State -notin @('running','committed','partial','recovery-required','undoing','applying')) {
                        if ($closed -ge 24) { continue }
                        $closed++
                    }
                    [pscustomobject]@{Kind=$kind;Id=$entry.Id;Timestamp=$entry.Timestamp;State=$entry.State;Action=$entry.Action;ActionIds=$ids;Items=$items}
                } catch {
                    if ($ReportOnly) { continue }
                    [pscustomobject]@{Kind=$kind;Id=$file.BaseName;Timestamp=$file.LastWriteTimeUtc.ToString('o')
                        State='journal-unreadable';Action='';ActionIds=@();Items=@()}
                }
            }
        }
    }
}
