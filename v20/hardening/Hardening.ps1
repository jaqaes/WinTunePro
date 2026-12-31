# Part of the WinTunePro.Hardening module, loaded by hardening\Hardening.Load.ps1: impact cards, status and lock helpers used by v20.
function Write-Wtp18JsonAtomic {
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)]$InputObject)
    $directory = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $directory)) { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
    $temp = $Path + '.tmp'
    $backup = $Path + '.bak'
    $json = $InputObject | ConvertTo-Json -Depth 20
    # UTF-8 without BOM so external JSON/JSONL readers can parse the file directly.
    [System.IO.File]::WriteAllText($temp, $json, (New-Object System.Text.UTF8Encoding($false)))
    if (Test-Path -LiteralPath $Path) { Copy-Item -LiteralPath $Path -Destination $backup -Force }
    Move-Item -LiteralPath $temp -Destination $Path -Force
}

function Set-Wtp18Status {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$State = '',
        [string]$CurrentAction = '',
        [int]$Completed = -1,
        [int]$Total = -1,
        [string]$LastError = '',
        [Nullable[bool]]$Busy = $null,
        [Nullable[bool]]$CancelRequested = $null
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw ('Status file not found: ' + $Path) }
    $status = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not [string]::IsNullOrWhiteSpace($State)) { $status.State = $State }
    if ($PSBoundParameters.ContainsKey('CurrentAction')) { $status.CurrentAction = $CurrentAction }
    if ($Completed -ge 0) { $status.Completed = $Completed }
    if ($Total -ge 0) { $status.Total = $Total }
    if ($PSBoundParameters.ContainsKey('LastError')) { $status.LastError = $LastError }
    if ($null -ne $Busy) { $status.Busy = [bool]$Busy }
    if ($null -ne $CancelRequested) { $status.CancelRequested = [bool]$CancelRequested }
    $status.UpdatedAt = (Get-Date).ToString('o')
    Write-Wtp18JsonAtomic -Path $Path -InputObject $status
    return $status
}

function Request-Wtp18Cancel {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw ('Status file not found: ' + $Path) }
    [IO.File]::WriteAllText($Path+'.cancel', (Get-Date).ToString('o'), (New-Object Text.UTF8Encoding($false)))
    return (Set-Wtp18Status -Path $Path -State 'cancel-requested' -CancelRequested $true -LastError '')
}

function Test-Wtp18MutationBusy {
    if (-not ('WinTunePro.MutexProbe' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Threading;
namespace WinTunePro {
    public static class MutexProbe {
        public static bool IsBusy(string name) {
            bool busy = true;
            var thread = new Thread(() => {
                try {
                    using (var mutex = Mutex.OpenExisting(name)) {
                        bool acquired = false;
                        try { acquired = mutex.WaitOne(0); }
                        catch (AbandonedMutexException) { acquired = true; }
                        busy = !acquired;
                        if (acquired) mutex.ReleaseMutex();
                    }
                } catch (WaitHandleCannotBeOpenedException) { busy = false; }
                catch (UnauthorizedAccessException) { busy = true; }
            });
            thread.IsBackground = true;
            thread.Start();
            thread.Join();
            return busy;
        }
    }
}
'@ -ErrorAction Stop
    }
    return [WinTunePro.MutexProbe]::IsBusy($script:Wtp18MutexName)
}

function Get-Wtp18Status {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw ('Status file not found: ' + $Path) }
    $status = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    $status | Add-Member -NotePropertyName Busy -NotePropertyValue (Test-Wtp18MutationBusy) -Force
    return $status
}

# ---------------------------------------------------------------------------
# Change records and claim boundary
# ---------------------------------------------------------------------------

function ConvertTo-Wtp18StateText {
    param([object]$State, [ValidateSet('pl','en')][string]$Language = 'en')
    $items = @($State)
    $notPresent = if ($Language -eq 'pl') { '(brak)' } else { '(not present)' }
    $nullText = if ($Language -eq 'pl') { '(puste)' } else { '(null)' }
    if ($items.Count -eq 0) { return $notPresent }
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($item in $items) {
        if ($null -eq $item) { [void]$parts.Add($nullText); continue }
        $pairs = New-Object System.Collections.Generic.List[string]
        foreach ($property in @($item.PSObject.Properties)) {
            if ($property.Name -in @('ReadSucceeded','Error')) { continue }
            $value = $property.Value
            if ($null -eq $value) { $value = '' }
            if ($value -is [array]) { $value = ($value -join ',') }
            [void]$pairs.Add($property.Name + '=' + [string]$value)
        }
        [void]$parts.Add(($pairs -join '; '))
    }
    return ($parts -join ' | ')
}

function New-Wtp18ChangeRecord {
    param(
        [Parameter(Mandatory = $true)]$Entry,
        [ValidateSet('pl','en')][string]$Language = 'pl'
    )
    $verified = ([string]$Entry.VerifyStatus -eq 'Verified') -and ([string]$Entry.ApplyStatus -eq 'Verified')
    if ($Entry.PSObject.Properties['Error'] -and -not [string]::IsNullOrWhiteSpace([string]$Entry.Error)) { $verified = $false }
    $rolledBack = $Entry.PSObject.Properties['RollbackStatus'] -and [string]$Entry.RollbackStatus -in @('RolledBack','RollbackFailed')
    if ($rolledBack) { $verified = $false }
    # AUDIT: UX-03 - distinguish a verified write from a verified pre-existing setting.
    $compliant = (-not $rolledBack) -and
        ([string]$Entry.ApplyStatus -eq 'Skipped') -and
        ([string]$Entry.VerifyStatus -eq 'Verified') -and
        ([string]$Entry.Error -like 'No change required;*')
    $rollback = if ($Entry.PSObject.Properties['RollbackStatus']) { [string]$Entry.RollbackStatus } else { '' }
    return [pscustomobject]@{
        Id          = if ($Entry.PSObject.Properties['EntryId']) { [string]$Entry.EntryId } else { '' }
        ActionId    = if ($Entry.PSObject.Properties['ActionId']) { [string]$Entry.ActionId } else { '' }
        Before      = ConvertTo-Wtp18StateText -State $Entry.BeforeState -Language $Language
        After       = ConvertTo-Wtp18StateText -State $Entry.AfterState -Language $Language
        Verified    = $verified
        Compliant   = $compliant
        Rollback    = $rollback
        Status      = if ($Entry.PSObject.Properties['ApplyStatus']) { [string]$Entry.ApplyStatus } else { '' }
        Error       = if ($Entry.PSObject.Properties['Error']) { [string]$Entry.Error } else { '' }
    }
}

function Format-Wtp18ChangeRecord {
    param(
        [Parameter(Mandatory = $true)]$Record,
        [ValidateSet('pl','en')][string]$Language = 'pl'
    )
    $before = if ($Language -eq 'pl') { 'było' } else { 'before' }
    $after = if ($Language -eq 'pl') { 'jest' } else { 'after' }
    $verified = if ($Record.Verified) {
        if ($Language -eq 'pl') { 'zweryfikowane' } else { 'verified' }
    } elseif (($Record.PSObject.Properties['Compliant'] -and $Record.Compliant) -or
        (!$Record.PSObject.Properties['Compliant'] -and $Record.Status -eq 'Skipped' -and
            $Record.Rollback -notin @('RolledBack','RollbackFailed') -and
            $Record.Error -eq 'No change required; desired state was already present.')) {
        if ($Language -eq 'pl') { 'już zgodne' } else { 'already compliant' }
    } else {
        if ($Language -eq 'pl') { 'NIEZWERYFIKOWANE' } else { 'NOT VERIFIED' }
    }
    return ('{0}: {1}: {2} → {3}: {4} [{5}]' -f $Record.ActionId, $before, $Record.Before, $after, $Record.After, $verified)
}

# ---------------------------------------------------------------------------
# Impact cards
# ---------------------------------------------------------------------------

function New-Wtp18ImpactCards {
    param(
        [string]$ScanPath = '',
        [ValidateSet('pl','en')][string]$Language = 'pl'
    )
    $cards = New-Object System.Collections.Generic.List[object]
    $scan = $null
    if (-not [string]::IsNullOrWhiteSpace($ScanPath) -and (Test-Path -LiteralPath $ScanPath -PathType Leaf)) {
        $scan = Get-Content -LiteralPath $ScanPath -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    $laptop = $false
    if ($null -ne $scan -and $scan.PSObject.Properties['System']) { $laptop = [bool]$scan.System.IsLaptop }
    if ($null -eq $scan) {
        try {
            $chassis = (Get-CimInstance -OperationTimeoutSec 30 Win32_SystemEnclosure -ErrorAction Stop).ChassisTypes
            $laptop = (@($chassis) -contains 8) -or (@($chassis) -contains 9) -or (@($chassis) -contains 10) -or (@($chassis) -contains 14)
        } catch { $laptop = $false }
    }

    # RAM: configured speed below rated speed means XMP/EXPO is off.
    try {
        $modules = @(Get-CimInstance -OperationTimeoutSec 30 Win32_PhysicalMemory -ErrorAction Stop)
        $rated = @($modules | ForEach-Object { [int]$_.Speed } | Where-Object { $_ -gt 0 })
        $configured = @($modules | ForEach-Object { [int]$_.ConfiguredClockSpeed } | Where-Object { $_ -gt 0 })
        if ($rated.Count -gt 0 -and $configured.Count -gt 0) {
            $maxRated = ($rated | Measure-Object -Maximum).Maximum
            $maxConfigured = ($configured | Measure-Object -Maximum).Maximum
            if ($maxRated -gt 0 -and $maxConfigured -gt 0 -and $maxConfigured -lt $maxRated) {
                [void]$cards.Add([pscustomobject]@{
                    Id = 'memory.xmp'
                    Title = if ($Language -eq 'pl') { 'Pamięć działa poniżej znamionowej' } else { 'Memory runs below its rated speed' }
                    Severity = 'warning'
                    Priority = 20
                    Source = 'Win32_PhysicalMemory.Speed / ConfiguredClockSpeed'
                    Detail = if ($Language -eq 'pl') { ('Skonfigurowano {0} MT/s, moduły obsługują {1} MT/s. Sprawdź obsługę XMP/EXPO w BIOS i ograniczenia płyty. Ten odczyt nie potwierdza stanu XMP/EXPO.' -f $maxConfigured, $maxRated) } else { ('Configured {0} MT/s, modules support {1} MT/s. Check BIOS XMP/EXPO support and board limits. This reading does not prove the XMP/EXPO state.' -f $maxConfigured, $maxRated) }
                    Action = if ($Language -eq 'pl') { 'BIOS -> XMP/EXPO -> zapisz i uruchom ponownie' } else { 'BIOS -> XMP/EXPO -> save and reboot' }
                })
            }
        }
    } catch { $null = $_ }

    # GPU driver age.
    try {
        $gpus = @(Get-CimInstance -OperationTimeoutSec 30 Win32_VideoController -ErrorAction Stop | Where-Object { $_.Name -notmatch 'Basic|Remote|Virtual' })
        foreach ($gpu in $gpus) {
            $date = $null
            try { $date = [datetime]$gpu.DriverDate } catch { $date = $null }
            if ($null -eq $date) { continue }
            $ageDays = [int]((Get-Date) - $date).TotalDays
            if ($ageDays -gt 180) {
                $vendor = if ($gpu.Name -match '(?i)nvidia') { 'https://www.nvidia.com/drivers' } elseif ($gpu.Name -match '(?i)amd|radeon') { 'https://www.amd.com/support' } else { 'https://www.intel.com/content/www/us/en/support/detect.html' }
                [void]$cards.Add([pscustomobject]@{
                    Id = 'gpu.driver-age'
                    Title = if ($Language -eq 'pl') { 'Sterownik GPU jest starszy niż 180 dni' } else { 'GPU driver is older than 180 days' }
                    Severity = 'info'
                    Priority = 30
                    Source = 'Win32_VideoController.DriverDate'
                    Detail = ('{0}: {1}, {2} ' -f $gpu.Name, $gpu.DriverVersion, $ageDays) + $(if ($Language -eq 'pl') { 'dni' } else { 'days' })
                    Action = $vendor
                })
            }
        }
    } catch { $null = $_ }

    # Invariant GUIDs and numeric CIM values, independent of powercfg language.
    try {
        $plan=Get-CimInstance -OperationTimeoutSec 30 -Namespace root/cimv2/power -ClassName Win32_PowerPlan -Filter 'IsActive=True' -ErrorAction Stop | Select-Object -First 1
        if ($plan) {
            $guid=[regex]::Match([string]$plan.InstanceID,'[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}').Value
            $minimum=Get-CimInstance -OperationTimeoutSec 30 -Namespace root/cimv2/power -ClassName Win32_PowerSettingDataIndex -ErrorAction Stop | Where-Object { $_.InstanceID -like ('*'+$guid+'*') -and $_.InstanceID -like '*893dee8e-2bef-41e0-89c6-b55d0929964c*' -and $_.InstanceID -like '*AC*' } | Select-Object -First 1
            [void]$cards.Add([pscustomobject]@{
                Id='power.plan'; Priority=10; Severity='info'; Source='root/cimv2/power: Win32_PowerPlan and Win32_PowerSettingDataIndex'
                Title=if ($Language -eq 'pl') { 'Plan zasilania' } else { 'Power plan' }
                Detail=([string]$plan.ElementName+'; GUID='+$guid+'; AC minimum='+$(if ($minimum) {[string]$minimum.SettingIndexValue} else {'unknown'}))
                Action=if ($laptop) { if ($Language -eq 'pl') { 'Porównaj wydajność i temperaturę na zasilaczu; zachowaj limity OEM.' } else { 'Compare performance and temperature on AC; preserve OEM limits.' } } else { if ($Language -eq 'pl') { 'Porównaj plany w tej samej grze i przy tym samym obciążeniu.' } else { 'Compare plans in the same game under the same workload.' } }
            })
        }
    } catch { $null = $_ }

    # Thermal throttling: current clock well below maximum while loaded.
    try {
        $cpu = Get-CimInstance -OperationTimeoutSec 30 Win32_Processor -ErrorAction Stop | Select-Object -First 1
        $max = [int]$cpu.MaxClockSpeed
        $current = [int]$cpu.CurrentClockSpeed
        $load = [int]$cpu.LoadPercentage
        if ($max -gt 0 -and $current -gt 0 -and $load -ge 40 -and $current -lt ($max * 0.7)) {
            [void]$cards.Add([pscustomobject]@{
                Id = 'cpu.thermal-throttle'
                Title = if ($Language -eq 'pl') { 'Możliwy throttling termiczny' } else { 'Possible thermal throttling' }
                Severity = 'warning'
                Priority = 15
                Source = 'Win32_Processor.CurrentClockSpeed / MaxClockSpeed / LoadPercentage'
                Detail = if ($Language -eq 'pl') { ('{0} MHz z {1} MHz przy obciążeniu {2}%.' -f $current, $max, $load) } else { ('{0} MHz of {1} MHz at {2}% load.' -f $current, $max, $load) }
                Action = if ($Language -eq 'pl') { 'Sprawdź czujniki temperatury i chłodzenie. Sam zegar CPU nie potwierdza przyczyny termicznej.' } else { 'Check temperature sensors and cooling. CPU clock alone does not establish a thermal cause.' }
            })
        }
    } catch { $null = $_ }

    return @($cards | Sort-Object Priority)
}
