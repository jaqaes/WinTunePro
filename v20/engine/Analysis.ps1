# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: policy conflicts, why-not-maximum, rollback health check.
function New-Wtp18PolicyConflictReport {
    [CmdletBinding()]
    param(
        [string]$ProjectRoot = '',
        [string]$ScanPath = '',
        [string]$PlanPath = '',
        [string]$OutputPath = '',
        [string]$Source = 'SmartAnalysis'
    )

    $scan = $null
    if (-not [string]::IsNullOrWhiteSpace($ScanPath) -and (Test-Path -LiteralPath $ScanPath)) { $scan = Read-Wtp18Json -Path $ScanPath }
    $plan = $null
    if (-not [string]::IsNullOrWhiteSpace($PlanPath) -and (Test-Path -LiteralPath $PlanPath)) { $plan = Read-Wtp18Json -Path $PlanPath }

    $findings = New-Object System.Collections.Generic.List[object]
    function Add-Wtp18PolicyFinding {
        param(
            [string]$Severity = 'Info',
            [string]$Area = '',
            [string]$Message = '',
            [string[]]$Evidence = @(),
            [string[]]$AffectedActionId = @(),
            [string]$Recommendation = '',
            [string]$MessageKey = ''
        )
        [void]$findings.Add([pscustomobject]@{
            Severity=$Severity
            Area=$Area
            Message=$Message
            MessageKey=$MessageKey
            Evidence=@($Evidence)
            AffectedActionId=@($AffectedActionId)
            Recommendation=$Recommendation
        })
    }

    $planned = @()
    if ($plan) {
        try { $planned = @($plan.Items | Where-Object { [string]$_.Status -eq 'Planned' }) } catch { $planned = @() }
    }
    $plannedAppx = @($planned | Where-Object { ([string]$_.Type).ToLowerInvariant() -eq 'appx' })
    $plannedPrivacyTelemetry = @($planned | Where-Object { (([string]$_.Category).ToLowerInvariant() -eq 'privacy') -or (([string]$_.ActionId).ToLowerInvariant() -match 'telemetry|diagtrack') })
    $plannedPower = @($planned | Where-Object { (([string]$_.Type).ToLowerInvariant() -eq 'power') -or (([string]$_.Category).ToLowerInvariant() -eq 'power') })
    $plannedService = @($planned | Where-Object { ([string]$_.Type).ToLowerInvariant() -eq 'service' })

    $domainJoined = $false
    $mdmDetected = $false
    $pendingReboot = $false
    $pendingSources = @()
    $hardPendingReboot = $false
    $oemTools = @()
    $policyReg = @()
    $gamePass = $false
    $storeDetected = $false
    $isLaptop = $false
    $vbsRunning = $false
    $bitLockerProtected = 0

    if ($scan) {
        try { $domainJoined = [bool]$scan.Enterprise.DomainJoined } catch { $domainJoined = $false }
        try { $mdmDetected = [bool]$scan.Enterprise.MdmEnrollmentDetected } catch { $mdmDetected = $false }
        try {
            $pendingReboot = [bool]$scan.WindowsUpdate.PendingReboot
            $pendingSources = @($scan.WindowsUpdate.PendingSources | ForEach-Object { [string]$_ })
            $hardPendingReboot = @($pendingSources | Where-Object {
                $_ -match 'Component Based Servicing\\RebootPending' -or $_ -match 'WindowsUpdate\\Auto Update\\RebootRequired'
            }).Count -gt 0
        } catch {
            $pendingReboot = $false
            $pendingSources = @()
            $hardPendingReboot = $false
        }
        try { $oemTools = @($scan.Hardware.OEMToolsDetected) } catch { $oemTools = @() }
        try { $gamePass = [bool]$scan.Gaming.GamePassDetected } catch { $gamePass = $false }
        try { $storeDetected = [bool]$scan.Appx.StoreDetected } catch { $storeDetected = $false }
        try { $isLaptop = [bool]$scan.System.IsLaptop } catch { $isLaptop = $false }
        try { $vbsRunning = ([int]$scan.Security.VBS.VirtualizationBasedSecurityStatus -gt 0) } catch { $vbsRunning = $false }
        try { $bitLockerProtected = [int]$scan.Security.BitLocker.ProtectedVolumes } catch { $bitLockerProtected = 0 }
        try {
            foreach ($r in @($scan.Registry)) {
                $p = [string](Get-Wtp18ObjectNoteProperty -InputObject $r -Name 'Path' -Default '')
                $exists = Get-Wtp18SafeBool -Value (Get-Wtp18ObjectNoteProperty -InputObject $r -Name 'Exists' -Default $false) -Default $false
                if ($exists -and $p -like 'HKLM:\SOFTWARE\Policies*') { $policyReg += $r }
            }
        } catch { $policyReg = @() }
    }

    if ($domainJoined -or $mdmDetected) {
        $ev = @()
        if ($domainJoined) { $ev += 'Computer is domain joined.' }
        if ($mdmDetected) { $ev += 'MDM / Work-School enrollment indicator detected.' }
        Add-Wtp18PolicyFinding -Severity 'High' -Area 'EnterprisePolicy' -MessageKey 'policy.managed' -Message 'Managed/work policies may overwrite or block optimizer changes.' -Evidence $ev -AffectedActionId @($planned | ForEach-Object { [string]$_.ActionId }) -Recommendation 'Use the Safe plan-and-review flow first. Do not recommend aggressive profiles until policy ownership is understood.'
    }

    if (@($policyReg).Count -gt 0) {
        $ev = @($policyReg | Select-Object -First 8 | ForEach-Object { ([string]$_.Path + '\' + [string]$_.Name + '=' + [string]$_.Value) })
        Add-Wtp18PolicyFinding -Severity 'Medium' -Area 'WindowsPolicies' -MessageKey 'policy.hklm' -Message 'Existing HKLM policy values were detected. Some settings may already be enforced outside WinTunePro.' -Evidence $ev -AffectedActionId @($plannedPrivacyTelemetry | ForEach-Object { [string]$_.ActionId }) -Recommendation 'Show this as review, not as failure. Policy-managed values should not be fought blindly.'
    }

    if ($pendingReboot) {
        if ($hardPendingReboot) {
            $restartSensitive = @($planned | Where-Object {
                [bool]$_.RequiresRestart -or
                (([string]$_.Type).ToLowerInvariant() -eq 'repairrecipe') -or
                (([string]$_.Category).ToLowerInvariant() -eq 'repair') -or
                (@($_.Tags | ForEach-Object { ([string]$_).ToLowerInvariant() }) -contains 'windows-update') -or
                (@($_.Tags | ForEach-Object { ([string]$_).ToLowerInvariant() }) -contains 'servicing')
            })
            Add-Wtp18PolicyFinding -Severity 'Medium' -Area 'WindowsServicing' -MessageKey 'policy.reboot.hard' -Message 'Windows servicing requires a reboot. Restart-sensitive actions are deferred, while reversible non-servicing actions remain eligible.' -Evidence $pendingSources -AffectedActionId @($restartSensitive | ForEach-Object { [string]$_.ActionId }) -Recommendation 'Restart before repair/servicing work. Ordinary reversible actions can continue when their read-back verification succeeds.'
        } else {
            Add-Wtp18PolicyFinding -Severity 'Info' -Area 'WindowsServicing' -MessageKey 'policy.reboot.soft' -Message 'PendingFileRenameOperations is present without a CBS or Windows Update reboot key. The marker is advisory and does not block reversible optimization actions.' -Evidence $pendingSources -AffectedActionId @() -Recommendation 'A restart is still reasonable, but this marker alone is not treated as proof that every optimization must be deferred.'
        }
    }

    if (@($oemTools).Count -gt 0 -and (@($plannedService).Count -gt 0 -or @($plannedPower).Count -gt 0)) {
        Add-Wtp18PolicyFinding -Severity 'Medium' -Area 'OEMTools' -MessageKey 'policy.oem' -Message 'OEM utilities may restore power, thermal or service settings after optimization.' -Evidence @($oemTools | Select-Object -First 8) -AffectedActionId @(@($plannedService + $plannedPower) | ForEach-Object { [string]$_.ActionId }) -Recommendation 'Avoid blind service/power cleanup on laptops and OEM-tuned machines.'
    }

    if (($gamePass -or $storeDetected) -and @($plannedAppx).Count -gt 0) {
        $ev = @()
        if ($storeDetected) { $ev += 'Microsoft Store detected.' }
        if ($gamePass) { $ev += 'Xbox/Game Pass components detected.' }
        Add-Wtp18PolicyFinding -Severity 'High' -Area 'StoreGamePass' -MessageKey 'policy.appx-store' -Message 'Appx debloat can break Store, Xbox or Game Pass workflows.' -Evidence $ev -AffectedActionId @($plannedAppx | ForEach-Object { [string]$_.ActionId }) -Recommendation 'Keep Appx debloat manual/blocked unless user explicitly accepts partial rollback.'
    }

    if ($isLaptop -and @($plannedPower).Count -gt 0) {
        Add-Wtp18PolicyFinding -Severity 'Medium' -Area 'LaptopPower' -MessageKey 'policy.laptop-power' -Message 'Power profile changes on laptops can reduce battery runtime or conflict with OEM thermal behavior.' -Evidence @('Battery/laptop chassis detected.') -AffectedActionId @($plannedPower | ForEach-Object { [string]$_.ActionId }) -Recommendation 'Prefer Safe/Laptop profile and explain the trade-off before applying high-performance power plans.'
    }

    if ($vbsRunning) {
        Add-Wtp18PolicyFinding -Severity 'Low' -Area 'SecurityBaseline' -MessageKey 'policy.vbs' -Message 'VBS/Memory Integrity appears active. Performance-only changes should not silently weaken security.' -Evidence @('VirtualizationBasedSecurityStatus > 0') -AffectedActionId @() -Recommendation 'Keep VBS/security changes outside Safe and require explicit consent.'
    }

    if ($bitLockerProtected -gt 0) {
        Add-Wtp18PolicyFinding -Severity 'Low' -Area 'BitLocker' -MessageKey 'policy.bitlocker' -Message 'BitLocker protected volumes detected; recovery-sensitive changes should stay conservative.' -Evidence @(('Protected volumes: ' + $bitLockerProtected)) -AffectedActionId @() -Recommendation 'Avoid aggressive boot/security changes without backup and recovery key verification.'
    }

    if (@($findings.ToArray()).Count -eq 0) {
        Add-Wtp18PolicyFinding -Severity 'Info' -Area 'PolicyConflict' -MessageKey 'policy.none' -Message 'No obvious policy conflict was detected by the current scan.' -Evidence @() -AffectedActionId @() -Recommendation 'Continue with the normal plan review.'
    }

    $high = @($findings.ToArray() | Where-Object { [string]$_.Severity -eq 'High' }).Count
    $medium = @($findings.ToArray() | Where-Object { [string]$_.Severity -eq 'Medium' }).Count
    $low = @($findings.ToArray() | Where-Object { [string]$_.Severity -eq 'Low' }).Count
    $info = @($findings.ToArray() | Where-Object { [string]$_.Severity -eq 'Info' }).Count
    $status = 'Clear'
    if ($medium -gt 0 -or $low -gt 0) { $status = 'Review' }
    if ($high -gt 0) { $status = 'PolicyRisk' }

    $out = [pscustomobject]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        GeneratedAt=(Get-Date).ToString('o')
        Mode='PolicyConflictReport'
        Source=$Source
        ScanPath=$ScanPath
        PlanPath=$PlanPath
        Status=$status
        Summary=[ordered]@{ Total=@($findings.ToArray()).Count; High=$high; Medium=$medium; Low=$low; Info=$info }
        Findings=@($findings.ToArray())
    }

    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) { Write-Wtp18Json -Path $OutputPath -InputObject $out -Depth 32 | Out-Null }
    return $out
}

function New-Wtp18WhyNotMaximumReport {
    [CmdletBinding()]
    param(
        [string]$ProjectRoot = '',
        [string]$ScanPath = '',
        [string]$OutputPath = '',
        [string]$SuggestedProfile = '',
        [string]$Source = 'SmartAnalysis'
    )

    $scan = $null
    if (-not [string]::IsNullOrWhiteSpace($ScanPath) -and (Test-Path -LiteralPath $ScanPath)) { $scan = Read-Wtp18Json -Path $ScanPath }

    $reasons = New-Object System.Collections.Generic.List[object]
    function Add-Wtp18MaximumReason {
        param([string]$Severity='Info',[string]$Reason='',[string]$Evidence='',[string]$Recommendation='',[string]$ReasonKey='')
        [void]$reasons.Add([pscustomobject]@{ Severity=$Severity; Reason=$Reason; ReasonKey=$ReasonKey; Evidence=$Evidence; Recommendation=$Recommendation })
    }

    $isLaptop = $false; $pendingReboot = $false; $softPendingReboot = $false; $gamePass = $false; $storeDetected = $false; $managed = $false; $oemCount = 0; $processCount = 0; $cpu = 0; $vbsRunning = $false
    if ($scan) {
        try { $isLaptop = [bool]$scan.System.IsLaptop } catch { $isLaptop = $false }
        try { $pendingRebootClass = Get-Wtp18PendingRebootClass -WindowsUpdate $scan.WindowsUpdate; $pendingReboot = [bool]$pendingRebootClass.Blocking; $softPendingReboot = [bool]$pendingRebootClass.SoftOnly } catch { $pendingReboot = $false; $softPendingReboot = $false }
        try { $gamePass = [bool]$scan.Gaming.GamePassDetected } catch { $gamePass = $false }
        try { $storeDetected = [bool]$scan.Appx.StoreDetected } catch { $storeDetected = $false }
        try { $managed = ([bool]$scan.Enterprise.DomainJoined -or [bool]$scan.Enterprise.MdmEnrollmentDetected) } catch { $managed = $false }
        try { $oemCount = @($scan.Hardware.OEMToolsDetected).Count } catch { $oemCount = 0 }
        try { $processCount = [int]$scan.Performance.ProcessCount } catch { $processCount = 0 }
        try { $cpu = [double]$scan.Performance.CpuPercent } catch { $cpu = 0 }
        try { $vbsRunning = ([int]$scan.Security.VBS.VirtualizationBasedSecurityStatus -gt 0) } catch { $vbsRunning = $false }
    }

    if ($isLaptop) { Add-Wtp18MaximumReason -Severity 'High' -ReasonKey 'maximum.laptop' -Reason 'Laptop/battery platform detected.' -Evidence 'Maximum-class profiles can fight OEM thermal and power behavior.' -Recommendation 'Prefer Safe/Laptop/Performance, not blind Maximum.' }
    if ($managed) { Add-Wtp18MaximumReason -Severity 'High' -ReasonKey 'maximum.managed' -Reason 'Work/domain/MDM indicators detected.' -Evidence 'Policies may overwrite changes or make them unsupported.' -Recommendation 'Review the plan and policy conflicts first.' }
    if ($pendingReboot) { Add-Wtp18MaximumReason -Severity 'High' -ReasonKey 'maximum.reboot.blocking' -Reason 'Blocking pending reboot detected.' -Evidence 'Windows servicing state is not stable.' -Recommendation 'Reboot, scan again, then decide.' }
    elseif ($softPendingReboot) { Add-Wtp18MaximumReason -Severity 'Low' -ReasonKey 'maximum.reboot.soft' -Reason 'Pending file rename operations detected.' -Evidence 'This is a soft reboot marker, not a servicing-stack blocker.' -Recommendation 'A reboot is still advisable, but this marker alone does not block profile recommendation.' }
    if ($oemCount -gt 0) { Add-Wtp18MaximumReason -Severity 'Medium' -ReasonKey 'maximum.oem' -Reason 'OEM utilities detected.' -Evidence ('OEM tools count: ' + $oemCount) -Recommendation 'Do not blindly disable vendor services/startup.' }
    if ($gamePass -or $storeDetected) { Add-Wtp18MaximumReason -Severity 'Medium' -ReasonKey 'maximum.store' -Reason 'Store/Xbox/Game Pass path detected.' -Evidence 'Aggressive debloat can break app restore/install/gaming flows.' -Recommendation 'Keep Appx debloat manual and reversible where possible.' }
    if ($vbsRunning) { Add-Wtp18MaximumReason -Severity 'Medium' -ReasonKey 'maximum.vbs' -Reason 'Security baseline/VBS appears active.' -Evidence 'Performance-only security weakening is not a Safe optimization.' -Recommendation 'Security changes must stay explicit and outside Safe.' }
    if ($processCount -gt 160) { Add-Wtp18MaximumReason -Severity 'Low' -ReasonKey 'maximum.process-count' -Reason 'High process count detected.' -Evidence ('Process count: ' + $processCount) -Recommendation 'Prefer startup/service review over Maximum preset.' }
    if ($cpu -gt 15) { Add-Wtp18MaximumReason -Severity 'Low' -ReasonKey 'maximum.cpu' -Reason 'Idle CPU is elevated.' -Evidence ('CPU sample: ' + $cpu + '%') -Recommendation 'Find the root cause before applying broad aggressive tweaks.' }

    if (@($reasons.ToArray()).Count -eq 0) {
        Add-Wtp18MaximumReason -Severity 'Info' -ReasonKey 'maximum.none' -Reason 'No hard blocker for aggressive profiles was detected.' -Evidence 'The current scan did not find laptop/managed/pending-reboot blockers.' -Recommendation 'Still keep Maximum/Ultra manual-only; do not auto-apply it.'
    }

    $decision = 'ManualOnly'
    if (@($reasons.ToArray() | Where-Object { [string]$_.Severity -eq 'High' }).Count -gt 0) { $decision = 'DoNotRecommend' }

    $out = [pscustomobject]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        GeneratedAt=(Get-Date).ToString('o')
        Mode='WhyNotMaximum'
        Source=$Source
        ScanPath=$ScanPath
        SuggestedProfile=$SuggestedProfile
        Decision=$decision
        Reasons=@($reasons.ToArray())
        Guidance='Maximum/Ultra-class optimization remains a manual experiment. Smart Analysis must explain why it is not the default.'
    }

    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) { Write-Wtp18Json -Path $OutputPath -InputObject $out -Depth 24 | Out-Null }
    return $out
}

function New-Wtp18RollbackHealthCheck {
    [CmdletBinding()]
    param(
        [string]$ProjectRoot = '',
        [string]$PlanPath = '',
        [string]$JournalPath = '',
        [string]$SessionPath = '',
        [string]$OutputPath = '',
        [string]$Source = 'SmartAnalysis'
    )

    $checks = New-Object System.Collections.Generic.List[object]
    function Add-Wtp18RollbackCheck {
        param([string]$Name='', [string]$Status='Info', [string]$Details='')
        [void]$checks.Add([pscustomobject]@{ Name=$Name; Status=$Status; Details=$Details })
    }

    $admin = Test-Wtp18Administrator
    if ($admin) { Add-Wtp18RollbackCheck -Name 'Elevation' -Status 'Pass' -Details 'Running as Administrator.' }
    else { Add-Wtp18RollbackCheck -Name 'Elevation' -Status 'Warn' -Details 'Not elevated. Apply requires Administrator.' }

    $targetPath = $SessionPath
    if ([string]::IsNullOrWhiteSpace($targetPath)) {
        try { $targetPath = Get-Wtp18RunsRoot -ProjectRoot $ProjectRoot } catch { $targetPath = $env:TEMP }
    }
    $writable = $false
    try {
        $dir = New-Wtp18Directory -Path $targetPath
        $probe = Join-Path $dir ('.wtp18-write-test-' + [System.Guid]::NewGuid().ToString('N') + '.tmp')
        [System.IO.File]::WriteAllText($probe, 'ok')
        [System.IO.File]::Delete($probe)
        $writable = $true
    } catch { $writable = $false }
    if ($writable) { Add-Wtp18RollbackCheck -Name 'SessionPathWritable' -Status 'Pass' -Details ('Writable: ' + $targetPath) }
    else { Add-Wtp18RollbackCheck -Name 'SessionPathWritable' -Status 'Fail' -Details ('Cannot write rollback/session data: ' + $targetPath) }

    $freeGb = $null
    try {
        $root = [System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($targetPath))
        $drive = New-Object System.IO.DriveInfo -ArgumentList $root
        $freeGb = [math]::Round(($drive.AvailableFreeSpace / 1GB), 2)
        if ($freeGb -ge 1) { Add-Wtp18RollbackCheck -Name 'DiskSpace' -Status 'Pass' -Details ('Free space: ' + $freeGb + ' GB') }
        else { Add-Wtp18RollbackCheck -Name 'DiskSpace' -Status 'Warn' -Details ('Low free space for logs/backups: ' + $freeGb + ' GB') }
    } catch { Add-Wtp18RollbackCheck -Name 'DiskSpace' -Status 'Warn' -Details 'Could not determine free space.' }

    $plan = $null
    if (-not [string]::IsNullOrWhiteSpace($PlanPath) -and (Test-Path -LiteralPath $PlanPath)) { $plan = Read-Wtp18Json -Path $PlanPath }
    $planned = @()
    if ($plan) { try { $planned = @($plan.Items | Where-Object { [string]$_.Status -eq 'Planned' }) } catch { $planned = @() } }
    $full = 0; $partial = 0; $manual = 0; $none = 0; $highRisk = 0; $consent = 0
    foreach ($item in @($planned)) {
        switch (([string]$item.Rollback).ToLowerInvariant()) {
            'full' { $full++ }
            'partial' { $partial++ }
            'manual' { $manual++ }
            default { $none++ }
        }
        if ((Get-Wtp18RiskRank -Risk ([string]$item.Risk)) -ge 3) { $highRisk++ }
        try { if ([bool]$item.RequiresConsent) { $consent++ } } catch { $null = $_ }
    }
    if (@($planned).Count -eq 0) {
        Add-Wtp18RollbackCheck -Name 'PlanRollbackCoverage' -Status 'Info' -Details 'No planned actions in the selected plan.'
    } elseif (($partial + $manual + $none) -eq 0) {
        Add-Wtp18RollbackCheck -Name 'PlanRollbackCoverage' -Status 'Pass' -Details ('Planned actions with full rollback: ' + $full + '/' + @($planned).Count)
    } else {
        Add-Wtp18RollbackCheck -Name 'PlanRollbackCoverage' -Status 'Warn' -Details ('Full=' + $full + ', Partial=' + $partial + ', Manual=' + $manual + ', None=' + $none)
    }

    if ($highRisk -gt 0 -or $consent -gt 0) {
        Add-Wtp18RollbackCheck -Name 'ConsentAndRisk' -Status 'Warn' -Details ('ConsentRequired=' + $consent + ', HighOrExperimentalRisk=' + $highRisk)
    } else {
        Add-Wtp18RollbackCheck -Name 'ConsentAndRisk' -Status 'Pass' -Details 'No high/experimental planned action requires silent apply.'
    }

    $journalOk = $false
    if (-not [string]::IsNullOrWhiteSpace($JournalPath)) {
        if (Test-Path -LiteralPath $JournalPath) {
            try { $null = Read-Wtp18Json -Path $JournalPath; $journalOk = $true } catch { $journalOk = $false }
            if ($journalOk) { Add-Wtp18RollbackCheck -Name 'JournalFile' -Status 'Pass' -Details ('Journal is readable: ' + $JournalPath) }
            else { Add-Wtp18RollbackCheck -Name 'JournalFile' -Status 'Fail' -Details ('Journal is not readable: ' + $JournalPath) }
        } else {
            Add-Wtp18RollbackCheck -Name 'JournalFile' -Status 'Info' -Details 'Journal does not exist yet; this is normal during read-only analysis.'
        }
    }

    try {
        $safety = Get-Wtp18SafetyPolicy -ProjectRoot $ProjectRoot
        $protectedCount = 0
        try { $protectedCount = @($safety.protectedServices).Count } catch { $protectedCount = 0 }
        Add-Wtp18RollbackCheck -Name 'SafetyPolicy' -Status 'Pass' -Details ('Protected services loaded: ' + $protectedCount)
    } catch {
        Add-Wtp18RollbackCheck -Name 'SafetyPolicy' -Status 'Fail' -Details ('Safety policy could not be loaded: ' + $_.Exception.Message)
    }

    $fail = @($checks.ToArray() | Where-Object { [string]$_.Status -eq 'Fail' }).Count
    $warn = @($checks.ToArray() | Where-Object { [string]$_.Status -eq 'Warn' }).Count
    $status = 'Ready'
    if ($warn -gt 0) { $status = 'Review' }
    if ($fail -gt 0) { $status = 'Blocked' }

    $out = [pscustomobject]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        GeneratedAt=(Get-Date).ToString('o')
        Mode='RollbackHealthCheck'
        Source=$Source
        PlanPath=$PlanPath
        JournalPath=$JournalPath
        SessionPath=$SessionPath
        Status=$status
        Summary=[ordered]@{
            Checks=@($checks.ToArray()).Count
            Fail=$fail
            Warn=$warn
            PlannedActions=@($planned).Count
            FullRollback=$full
            PartialRollback=$partial
            ManualRollback=$manual
            NoRollback=$none
            ConsentRequired=$consent
            HighOrExperimentalRisk=$highRisk
            FreeGB=$freeGb
        }
        Checks=@($checks.ToArray())
        Guidance='Apply should be blocked or converted to preview if rollback/session data cannot be written. Partial/manual rollback actions require explicit review.'
    }

    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) { Write-Wtp18Json -Path $OutputPath -InputObject $out -Depth 28 | Out-Null }
    return $out
}
