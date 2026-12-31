# Private implementation, loaded in the scope of Engine.psm1.
$script:powerGuidPattern = '\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z'
$script:highPerformanceGuid = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$script:balancedGuid = '381b4222-f694-41f0-9685-ff5bb260df2e'
$script:openPowerStates = @('applying','committed','recovery-required','undoing')

function Assert-Wtp20FreshTimestamp {
    param($Timestamp)
    $now = [DateTimeOffset]::UtcNow
    $parsed = [DateTimeOffset]::MinValue
    if ($Timestamp -is [datetime] -or $Timestamp -is [DateTimeOffset]) {
        $parsed = [DateTimeOffset]$Timestamp
    } elseif (-not [DateTimeOffset]::TryParse([string]$Timestamp, [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::RoundtripKind, [ref]$parsed)) {
        throw 'invalid_timestamp'
    }
    if ($parsed -lt $now.AddMinutes(-15) -or $parsed -gt $now.AddMinutes(1)) { throw 'stale_analysis' }
}

function Test-Wtp20Discharging {
    param($Battery)
    $rows = @($Battery | Where-Object { $null -ne $_ })
    if ($rows.Count -eq 0) { return $false }
    foreach ($row in $rows) {
        if ($row -is [System.Collections.IDictionary]) {
            if ($row['BatteryStatus'] -ne 1) { return $false }
        } elseif (!$row.PSObject.Properties['BatteryStatus'] -or $row.BatteryStatus -ne 1) {
            return $false
        }
    }
    return $true
}

function New-Wtp20PowerAction {
    param($Before, $Target, $Evidence, [string]$FindingId, [string]$Eligibility)
    [pscustomobject]@{
        Id='power.set-active'; FindingId=$FindingId; Evidence=@($Evidence); Confidence='observed'
        CandidateActionIds=@('power.set-active'); Eligibility=$Eligibility
        BeforeGuid=[string]$Before.Guid; TargetGuid=[string]$Target.Guid
        BeforeName=[string]$Before.Name; TargetName=[string]$Target.Name
        Risk='moderate'; RequiresElevation=$false; ExpectedEffectType='power-policy'
        ExpectedEffectConfidence='unmeasured'; Prerequisites=@('existing-schemes','user-consent','fresh-evidence')
        Conflicts=@('active-power-scheme'); Reversible=$true; BackupMethod='active-scheme-guid'
        ApplyMethod='powercfg /setactive'; VerificationMethod='powercfg /getactivescheme'
        RollbackMethod='restore-previous-scheme-guid'; RestartRequirement='none'
        UserConsent='not-requested'; Result='not-executed'; LocalizationKeys=@('powerTransition','powerEffect')
    }
}

function New-Wtp20Plan {
    param([Parameter(Mandatory=$true)]$Analysis,[ValidateSet('Safe','Balanced','Advanced')][string]$Tier='Safe')
    if ($Analysis.SchemaVersion -ne 'wtp20.analysis/1') { throw 'unsupported_schema' }
    Assert-Wtp20FreshTimestamp $Analysis.Timestamp
    $observed = @{}
    foreach ($row in $Analysis.Measurements) {
        $id = [string]$row.Id
        if (!$id -or $observed.ContainsKey($id)) { throw 'duplicate_evidence' }
        $observed[$id] = $row
    }
    $plan = [pscustomobject]@{
        SchemaVersion='wtp20.plan/2'; AnalysisId=$Analysis.Id; Timestamp=$Analysis.Timestamp
        Source='smart'; Tier=$Tier; State='planned'; ExecutionScope='explicit-session-or-lab'
        Actions=@(); Candidates=@(); Reason='insufficient-evidence'
    }
    $battery = $observed['battery']
    $power = $observed['power']
    if (!$power -or $power.Status -ne 'measured' -or [string]$power.Value -notmatch $script:powerGuidPattern) { return $plan }
    $plan.Reason = 'no-recommended-changes'
    if ($power.Value -ne $script:highPerformanceGuid) { return $plan }
    if (!$battery -or $battery.Status -ne 'measured') {
        $plan.Reason = 'insufficient-evidence'
        return $plan
    }
    if ($battery.Value -eq 'absent') { return $plan }
    if (!(Test-Wtp20Discharging $battery.Value)) {
        $plan.Reason = 'battery-discharge-unconfirmed'
        return $plan
    }
    $inventory = $observed['powerPlans']
    if (!$inventory -or $inventory.Status -ne 'measured') {
        $plan.Reason = 'insufficient-evidence'
        return $plan
    }
    $before = @($inventory.Value | Where-Object Active)
    $target = @($inventory.Value | Where-Object Guid -eq $script:balancedGuid)
    if ($before.Count -ne 1 -or $before[0].Guid -ne $power.Value) {
        $plan.Reason = 'insufficient-evidence'
        return $plan
    }
    if ($target.Count -ne 1) {
        $plan.Reason = 'balanced-unavailable'
        return $plan
    }
    $eligibility = if ($Tier -eq 'Safe') { 'preview-only' } else { 'eligible' }
    $action = New-Wtp20PowerAction $before[0] $target[0] @($battery,$power,$inventory) 'power.discharging-high-performance' $eligibility
    $plan.Candidates = @($action)
    if ($Tier -eq 'Safe') {
        $plan.Reason = 'tier-excludes-power'
    } else {
        $plan.Actions = @($action)
        $plan.Reason = 'discharging-high-performance'
    }
    return $plan
}

function New-Wtp20ManualPowerPlan {
    param([Parameter(Mandatory=$true)][string]$Guid)
    if ($Guid -notmatch $script:powerGuidPattern) { throw 'invalid_power_guid' }
    $inventory = @(Get-Wtp20PowerPlans)
    $before = $inventory | Where-Object Active
    $target = $inventory | Where-Object Guid -eq $Guid
    if (!$target) { throw 'power_scheme_missing' }
    if ($before.Guid -eq $target.Guid) { throw 'already_active' }
    $action = New-Wtp20PowerAction $before $target @() 'power.manual-selection' 'eligible'
    [pscustomobject]@{
        SchemaVersion='wtp20.plan/2'; AnalysisId=$null; Timestamp=[DateTimeOffset]::UtcNow.ToString('o')
        Source='manual'; Tier='Manual'; State='planned'; ExecutionScope='explicit-session-or-lab'
        Actions=@($action); Candidates=@($action); Reason='manual-selection'
    }
}

function Get-Wtp20PowerLabStatus {
    param([switch]$PowerLab)
    if (!$PowerLab) { return 'lab-disabled' }
    try {
        $computer = Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5
        $os = Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 5
        if ($computer.Manufacturer -ne 'Microsoft Corporation' -or $computer.Model -ne 'Virtual Machine' -or
            !$computer.HypervisorPresent -or $os.ProductType -ne 1 -or [int]$os.BuildNumber -lt 22000) {
            return 'lab-vm-required'
        }
        if ($computer.PartOfDomain -or
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Policies\Microsoft\Power\PowerSettings') -or
            (Test-Path -LiteralPath 'HKCU:\SOFTWARE\Policies\Microsoft\Power\PowerSettings')) {
            return 'lab-policy-blocked'
        }
        return 'lab-ready'
    } catch {
        return 'lab-context-unavailable'
    }
}

function Get-Wtp20Digest {
    param([string]$Text)
    $sha256 = [Security.Cryptography.SHA256]::Create()
    try {
        return [BitConverter]::ToString($sha256.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))).Replace('-','')
    } finally { $sha256.Dispose() }
}

function Get-Wtp20PowerStore {
    # AUDIT: P0-09 - owner and folder of the person at the desk, also when another administrator
    # approved UAC, so the window still sees the transaction and offers Keep or Undo.
    $owner = Get-Wtp20OwnerSid
    $machineGuid = Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid
    if ([string]$machineGuid -notmatch $script:powerGuidPattern -or !$owner) { throw 'journal_identity_unavailable' }
    $machine = Get-Wtp20Digest $machineGuid.ToLowerInvariant()
    [pscustomobject]@{
        Root=Get-Wtp20StatePath 'power-lab'
        Owner=$owner; Machine=$machine; Lock='Global\WinTunePro20.Power.'+$machine
        ReadActive={ Get-Wtp20ActivePowerGuid }
        Plans={ Get-Wtp20PowerPlans }
        SetActive={ param($Guid) Set-Wtp20ActivePowerGuid -Guid $Guid }
        ReadBattery={ @(Get-CimInstance Win32_Battery -OperationTimeoutSec 5) }
    }
}

function Use-Wtp20PowerLock {
    param($Store,[scriptblock]$Work)
    try {
        $mutex=if ($Store.Lock -eq 'Global\WinTunePro20.Mutation') { Open-Wtp20MutationMutex }
            else { [Threading.Mutex]::new($false,$Store.Lock) }
    } catch [UnauthorizedAccessException] { throw 'power_transaction_busy' }
    $locked = $false
    try {
        try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
        if (!$locked) { throw 'power_transaction_busy' }
        & $Work
    } finally {
        if ($locked) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Read-Wtp20PowerRecord {
    param($Store,[string]$Id)
    if ($Id -notmatch $script:powerGuidPattern) { throw 'invalid_transaction_id' }
    $path = Join-Path $Store.Root ($Id+'.json')
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw 'transaction_missing' }
    try {
        $envelope = Get-Content -LiteralPath $path -Encoding UTF8 -Raw | ConvertFrom-Json
        if ($envelope.Payload -isnot [string] -or (Get-Wtp20Digest $envelope.Payload) -cne $envelope.Sha256) {
            throw 'checksum_mismatch'
        }
        $record = $envelope.Payload | ConvertFrom-Json
        if ($record.SchemaVersion -ne 'wtp20.power-transaction/1' -or $record.Id -ne $Id -or
            $record.Owner -ne $Store.Owner -or $record.Machine -ne $Store.Machine -or
            $record.ActionId -ne 'power.set-active' -or $record.Consent -ne 'granted' -or
            $record.BeforeGuid -notmatch $script:powerGuidPattern -or $record.TargetGuid -notmatch $script:powerGuidPattern -or
            $record.BeforeGuid -eq $record.TargetGuid -or $record.State -notin ($script:openPowerStates+@('failed','rolled-back','kept','superseded'))) {
            throw 'journal_schema_invalid'
        }
    } catch { throw 'power_journal_invalid' }
    return $record
}

function Get-Wtp20PowerRecords {
    param($Store,[switch]$Tolerant)
    if (!(Test-Path -LiteralPath $Store.Root -PathType Container)) { return }
    foreach ($file in Get-ChildItem -LiteralPath $Store.Root -File -Filter '*.json') {
        if (!$Tolerant) { Read-Wtp20PowerRecord $Store $file.BaseName; continue }
        # AUDIT: P0-06 - the list for display shows a damaged journal as damaged and keeps
        # the rest. The commit path stays strict: a damaged journal still blocks a new change.
        try { Read-Wtp20PowerRecord $Store $file.BaseName }
        catch {
            [pscustomobject]@{Id=$file.BaseName;State='damaged';Code='power_journal_invalid'
                UpdatedUtcMs=([DateTimeOffset]$file.LastWriteTimeUtc).ToUnixTimeMilliseconds()}
        }
    }
}

function Save-Wtp20PowerState {
    param($Store,$Record,[string]$State,[string]$Code)
    $actual=$null
    if ($State -eq 'committed') { $actual=$Record.TargetGuid }
    elseif ($State -eq 'rolled-back' -or $Code -eq 'original-still-active') { $actual=$Record.BeforeGuid }
    elseif ($State -eq 'superseded') { $actual=$Record.TargetGuid }
    elseif ($State -eq 'kept') { $actual=$Record.KeptGuid }
    elseif ($State -eq 'recovery-required') { try { $actual=& $Store.ReadActive } catch { $actual=$null } }
    $goal=if ($State -in @('undoing','rolled-back') -or $Code -eq 'undo-not-verified') { $Record.BeforeGuid } else { $Record.TargetGuid }
    Set-WtpEvidence $Record $Record.BeforeGuid $goal $actual $Code
    $Record.State = $State
    $Record.Code = $Code
    $Record.UpdatedUtcMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $Record.Events = @($Record.Events) + @([pscustomobject]@{State=$State; Code=$Code; AtUtcMs=$Record.UpdatedUtcMs;Evidence=$Record.Evidence})
    $payload = $Record | ConvertTo-Json -Depth 15 -Compress
    Write-Wtp20Json (Join-Path $Store.Root ($Record.Id+'.json')) @{Payload=$payload;Sha256=Get-Wtp20Digest $payload}
}

function Assert-Wtp20PowerAction {
    param($Plan)
    if ($Plan.SchemaVersion -ne 'wtp20.plan/2' -or $Plan.Source -notin @('manual','smart')) { throw 'invalid_power_plan' }
    Assert-Wtp20FreshTimestamp $Plan.Timestamp
    if (@($Plan.Actions).Count -ne 1) { throw 'no_executable_action' }
    $action = $Plan.Actions[0]
    if ($action.Id -ne 'power.set-active' -or $action.Eligibility -ne 'eligible' -or
        $action.BeforeGuid -notmatch $script:powerGuidPattern -or $action.TargetGuid -notmatch $script:powerGuidPattern -or
        $action.BeforeGuid -eq $action.TargetGuid) { throw 'invalid_power_plan' }
    if ($Plan.Source -eq 'smart' -and ($Plan.Tier -notin @('Balanced','Advanced') -or
        $action.BeforeGuid -ne $script:highPerformanceGuid -or $action.TargetGuid -ne $script:balancedGuid)) {
        throw 'invalid_power_plan'
    }
    return $action
}

function Invoke-Wtp20PowerCommit {
    param($Store,$Plan,[string]$Id=[guid]::NewGuid().ToString(),[switch]$ManualSwitch)
    if ($Id -notmatch $script:powerGuidPattern) { throw 'invalid_transaction_id' }
    Use-Wtp20PowerLock $Store {
        $action = Assert-Wtp20PowerAction $Plan
        if (Test-Path -LiteralPath (Join-Path $Store.Root ($Id+'.json'))) { throw 'transaction_id_in_use' }
        # AUDIT: RC2-08 - only a direct click may replace verified changes.
        $open=@(Get-Wtp20PowerRecords $Store | Where-Object State -in $script:openPowerStates)
        if ($open.Count -and (!$ManualSwitch -or $Plan.Source -ne 'manual' -or @($open | Where-Object State -ne 'committed').Count)) {
            throw 'power_recovery_pending'
        }
        $inventory = @(& $Store.Plans)
        $before = $inventory | Where-Object Guid -eq $action.BeforeGuid
        $target = $inventory | Where-Object Guid -eq $action.TargetGuid
        if (!$before -or !$target) { throw 'power_scheme_missing' }
        if ($Plan.Source -eq 'smart' -and !(Test-Wtp20Discharging (& $Store.ReadBattery))) {
            throw 'power_context_changed'
        }
        if ((& $Store.ReadActive) -ne $before.Guid) { throw 'power_context_changed' }
        $record = [pscustomobject]@{
            SchemaVersion='wtp20.power-transaction/1'; Id=$Id
            Owner=$Store.Owner; Machine=$Store.Machine; ActionId=$action.Id
            Source=$Plan.Source; AnalysisId=$Plan.AnalysisId; Consent='granted'
            BeforeGuid=$before.Guid; TargetGuid=$target.Guid; BeforeName=$before.Name; TargetName=$target.Name
            State='approved'; Code='approved'; UpdatedUtcMs=0; Events=@()
        }
        Save-Wtp20PowerState $Store $record 'applying' 'intent-durable'
        if ((& $Store.ReadActive) -ne $record.BeforeGuid) {
            Save-Wtp20PowerState $Store $record 'failed' 'context-changed-before-write'
            return $record
        }
        try {
            & $Store.SetActive $record.TargetGuid
            if ((& $Store.ReadActive) -ne $record.TargetGuid) { throw 'power_readback_mismatch' }
        } catch {
            $record | Add-Member -NotePropertyName Failure -NotePropertyValue ([string]$_.Exception.Message) -Force
            $active = $null
            try { $active = & $Store.ReadActive } catch { $active = $null }
            if ($active -eq $record.BeforeGuid) {
                Save-Wtp20PowerState $Store $record 'failed' 'original-still-active'
            } else {
                Save-Wtp20PowerState $Store $record 'recovery-required' 'apply-not-verified'
            }
            return $record
        }
        Save-Wtp20PowerState $Store $record 'committed' 'target-verified'
        # Preserve the last undo on failure. After a crash both records remain inspectable.
        foreach ($previous in $open) {
            Save-Wtp20PowerState $Store $previous 'superseded' ('replaced-by-'+$record.Id)
        }
        return $record
    }
}

function Switch-Wtp20ManualPlan {
    param([string]$Guid,[switch]$Consent)
    Assert-Wtp20LabConsent -HostConsent -Consent:$Consent
    Use-Wtp20Mutation {
        $plan=New-Wtp20ManualPowerPlan -Guid $Guid
        Invoke-Wtp20PowerCommit (Get-Wtp20PowerStore) $plan -ManualSwitch
    }
}

function Invoke-Wtp20PowerUndo {
    param($Store,[string]$Id)
    Use-Wtp20PowerLock $Store {
        $record = Read-Wtp20PowerRecord $Store $Id
        if ($record.State -eq 'rolled-back') { return $record }
        if ($record.State -notin $script:openPowerStates) { throw 'rollback_not_applicable' }
        $active = & $Store.ReadActive
        if ($active -ne $record.BeforeGuid -and $active -ne $record.TargetGuid) { throw 'rollback_context_changed' }
        if ($active -eq $record.TargetGuid) {
            if (!(@(& $Store.Plans) | Where-Object Guid -eq $record.BeforeGuid)) { throw 'power_scheme_missing' }
            Save-Wtp20PowerState $Store $record 'undoing' 'undo-intent-durable'
            if ((& $Store.ReadActive) -ne $record.TargetGuid) { throw 'rollback_context_changed' }
            try {
                & $Store.SetActive $record.BeforeGuid
            } catch {
                # Independent read-back below determines whether the write took effect.
            }
        }
        $restored = $false
        try { $restored = (& $Store.ReadActive) -eq $record.BeforeGuid } catch { $restored = $false }
        if ($restored) {
            Save-Wtp20PowerState $Store $record 'rolled-back' 'original-verified'
        } else {
            Save-Wtp20PowerState $Store $record 'recovery-required' 'undo-not-verified'
        }
        return $record
    }
}

function Invoke-Wtp20PowerPlan {
    param([Parameter(Mandatory=$true)]$Plan,[switch]$Consent,[switch]$PowerLab,[switch]$HostConsent,[string]$TransactionId=[guid]::NewGuid().ToString())
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    Invoke-Wtp20PowerCommit (Get-Wtp20PowerStore) $Plan $TransactionId
}

function Complete-Wtp20PowerRecord {
    param($Store,[string]$Id,[string]$ExpectedActive)
    if ($ExpectedActive -notmatch $script:powerGuidPattern) { throw 'invalid_power_guid' }
    Use-Wtp20PowerLock $Store {
        $record=Read-Wtp20PowerRecord $Store $Id
        if ($record.State -notin $script:openPowerStates) { throw 'rollback_not_applicable' }
        if ((& $Store.ReadActive) -ne $ExpectedActive) { throw 'power_context_changed' }
        $record | Add-Member -Force -NotePropertyName KeptGuid -NotePropertyValue $ExpectedActive
        Save-Wtp20PowerState $Store $record 'kept' 'active-plan-kept'
        return $record
    }
}

function Complete-Wtp20PowerTransaction {
    param([Parameter(Mandatory=$true)][string]$Id,[Parameter(Mandatory=$true)][string]$ExpectedActive,
        [switch]$Consent,[switch]$PowerLab,[switch]$HostConsent)
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    Complete-Wtp20PowerRecord (Get-Wtp20PowerStore) $Id $ExpectedActive
}

function Get-Wtp20PowerTransactions {
    # AUDIT: P0-06 - one damaged file does not hide the other entries.
    Get-Wtp20PowerRecords (Get-Wtp20PowerStore) -Tolerant | Sort-Object UpdatedUtcMs -Descending
}

function Undo-Wtp20PowerTransaction {
    param([Parameter(Mandatory=$true)][string]$Id,[switch]$Consent,[switch]$PowerLab,[switch]$HostConsent)
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    Invoke-Wtp20PowerUndo (Get-Wtp20PowerStore) $Id
}
