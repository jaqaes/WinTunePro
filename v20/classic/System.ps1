# Part of v20\classic: v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1),
# from the WinTunePro 19 files scripts\analyze.ps1, scripts\repair.ps1, scripts\hardening.ps1, scripts\privacy.ps1, scripts\newusers.ps1 (MIG-09 changes are marked AUDIT).

function Get-LocalizedCounterPath {
    <#
    .SYNOPSIS
        FIX v14.0.1: Get-Counter wymaga ZLOKALIZOWANYCH nazw licznikow. Na polskim Windows
        '\Processor(_Total)\% Processor Time' nie istnieje (jest '\Procesor...\Czas procesora (%)'),
        wiec wszystkie pomiary CPU/DPC/IO po cichu zwracaly pustke. Helper tlumaczy angielska
        sciezke na lokalna przez indeksy Perflib (HKLM\...\Perflib\009 vs CurrentLanguage).
    #>
    param([Parameter(Mandatory)][string]$EnglishPath)
    if ($null -eq $script:CounterNameMap) {
        $script:CounterNameMap = @{}
        try {
            $eng = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Perflib\009' -Name Counter -ErrorAction Stop).Counter
            $loc = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Perflib\CurrentLanguage' -Name Counter -ErrorAction Stop).Counter
            $locById = @{}
            for ($i = 0; $i -lt ($loc.Count - 1); $i += 2) { $locById[$loc[$i]] = $loc[$i + 1] }
            for ($i = 0; $i -lt ($eng.Count - 1); $i += 2) {
                $id = $eng[$i]; $name = $eng[$i + 1]
                if ($name -and $locById.ContainsKey($id) -and -not $script:CounterNameMap.ContainsKey($name)) {
                    $script:CounterNameMap[$name] = $locById[$id]
                }
            }
        } catch { Write-Log (UI "Perflib: nie udalo sie zbudowac mapy licznikow: $($_.Exception.Message)" "Perflib: could not build the counter-name map: $($_.Exception.Message)") -Level 'WARN' }
    }
    if ($script:CounterNameMap.Count -eq 0) { return $EnglishPath }
    if ($EnglishPath -match '^\\([^\\(]+)(\([^)]*\))?\\(.+)$') {
        $obj = $Matches[1]; $inst = $Matches[2]; $ctr = $Matches[3]
        $objL = if ($script:CounterNameMap.ContainsKey($obj)) { $script:CounterNameMap[$obj] } else { $obj }
        $ctrL = if ($script:CounterNameMap.ContainsKey($ctr)) { $script:CounterNameMap[$ctr] } else { $ctr }
        return ('\' + $objL + $inst + '\' + $ctrL)
    }
    return $EnglishPath
}

function Get-CounterValueSafe {
    <#
    .SYNOPSIS
        FIX v14.0.1: bezpieczny odczyt pojedynczego licznika. Probuje sciezki zlokalizowanej,
        potem oryginalnej (system EN). Zwraca [double] CookedValue albo $null — nigdy nie rzuca.
    #>
    param([Parameter(Mandatory)][string]$EnglishPath)
    foreach ($p in @((Get-LocalizedCounterPath -EnglishPath $EnglishPath), $EnglishPath) | Select-Object -Unique) {
        try {
            $s = Get-Counter $p -ErrorAction Stop
            if ($s -and $s.CounterSamples -and $s.CounterSamples.Count -gt 0) { return [double]$s.CounterSamples[0].CookedValue }
        } catch { $null = $_ }
    }
    return $null
}

function Get-BootPerformanceData {
    # Reads the boot timing Windows records itself. Event 100 = overall boot; 101-110 = per service/app/driver
    # degradation with millisecond figures. Returns ordered list of {Name, Type, Ms}.
    $out = New-Object System.Collections.Generic.List[object]
    try {
        $ev = Get-WinEvent -LogName 'Microsoft-Windows-Diagnostics-Performance/Operational' -MaxEvents 60 -ErrorAction Stop |
              Where-Object { $_.Id -ge 100 -and $_.Id -le 110 }
        # most recent boot first
        $latestBoot = $ev | Where-Object { $_.Id -eq 100 } | Sort-Object TimeCreated -Descending | Select-Object -First 1
        if ($latestBoot) {
            $bootMs = $null
            try { $bootMs = [int]$latestBoot.Properties[0].Value } catch { $null = $_ }
            if ($bootMs) { $out.Add([PSCustomObject]@{ Name='__TOTAL__'; Type='Boot'; Ms=$bootMs }) | Out-Null }
            $since = $latestBoot.TimeCreated.AddMinutes(-5)
            # degradation events around that boot: 101 app, 102 driver, 103 service, 106 background, 109 device
            foreach ($e in ($ev | Where-Object { $_.Id -in 101,102,103,106,109 -and $_.TimeCreated -ge $since })) {
                $nm = $null; $ms = $null
                try { $nm = [string]$e.Properties[0].Value } catch { $null = $_ }
                try { foreach ($p in $e.Properties) { if ($p.Value -is [int] -or $p.Value -is [long]) { if ([int64]$p.Value -gt 1000 -and [int64]$p.Value -lt 600000) { $ms = [int]$p.Value; break } } } } catch { $null = $_ }
                $typ = switch ($e.Id) { 101 {'App'} 102 {'Driver'} 103 {'Service'} 106 {'Background'} 109 {'Device'} default {'Other'} }
                if ($nm -and $ms) { $out.Add([PSCustomObject]@{ Name=$nm; Type=$typ; Ms=$ms }) | Out-Null }
            }
        }
    } catch { $null = $_ }
    return (Write-Output ([object[]]$out.ToArray()) -NoEnumerate)
}

function Get-DriverAnalysis {
    # Driver age / signature / known error footprint. Returns list of problem drivers.
    $out = New-Object System.Collections.Generic.List[object]
    try {
        $drv = Get-CimInstance -OperationTimeoutSec 60 Win32_PnPSignedDriver -ErrorAction SilentlyContinue |
               Where-Object { $_.DriverDate -and $_.DeviceName }
        $now = Get-Date
        foreach ($d in $drv) {
            $age = $null
            try { $dd = [Management.ManagementDateTimeConverter]::ToDateTime($d.DriverDate); $age = [int]($now - $dd).TotalDays } catch { $null = $_ }
            $unsigned = ($d.IsSigned -eq $false)
            if (($age -and $age -gt 730) -or $unsigned) {
                $out.Add([PSCustomObject]@{ Name=$d.DeviceName; Age=$age; Unsigned=$unsigned; Class=$d.DeviceClass }) | Out-Null
            }
        }
    } catch { $null = $_ }
    return (Write-Output ([object[]]$out.ToArray()) -NoEnumerate)
}

function Invoke-RootCauseEngine {
    # The rule-based brain: turns raw signals into ranked, human-readable CAUSES with weights.
    # Each cause: Text, Weight (string for sort: 'S<sec>' time-based or 'H'/'M'/'L'), Hint, RepairKey(optional).
    Write-Host (T 'rca.collect') -ForegroundColor Cyan
    $causes = New-Object System.Collections.Generic.List[object]
    function _cause($text,$weight,$hint,$rk){ $causes.Add([PSCustomObject]@{ Text=$text; Weight=$weight; Hint=$hint; RepairKey=$rk }) | Out-Null }

    # --- Boot timing rules ---
    $boot = Get-BootPerformanceData
    $total = $boot | Where-Object { $_.Name -eq '__TOTAL__' } | Select-Object -First 1
    if ($total -and $total.Ms -gt 40000) {
        _cause ((T 'rca.boot.slow') -f [math]::Round($total.Ms/1000,0)) 'M' (T 'rca.boot.slow.h') $null
    }
    $offenders = $boot | Where-Object { $_.Name -ne '__TOTAL__' -and $_.Ms -gt 8000 } | Sort-Object Ms -Descending | Select-Object -First 5
    foreach ($o in $offenders) {
        $sec = [math]::Round($o.Ms/1000,0)
        $typTxt = switch ($o.Type) { 'Service' {T 'rca.t.service'} 'App' {T 'rca.t.app'} 'Driver' {T 'rca.t.driver'} 'Background' {T 'rca.t.bg'} 'Device' {T 'rca.t.device'} default {''} }
        # AUDIT: RC3-31 (P2-01) - a slow service start is no reason to undo Debloat: its own route (BOOT),
        # the boot page with start times. Own Debloat (DEBLOAT) and marks of other tools (FOREIGN) are apart.
        $rk = if ($o.Type -eq 'Service') { 'BOOT' } else { $null }
        _cause ((T 'rca.boot.item') -f $typTxt, $o.Name, $sec) ('S{0:0000}' -f $sec) (T 'rca.boot.item.h') $rk
    }

    # --- Driver rules ---
    $drv = Get-DriverAnalysis
    $oldGpu = $drv | Where-Object { $_.Class -match 'Display' -and $_.Age -and $_.Age -gt 180 } | Select-Object -First 1
    if ($oldGpu) { _cause ((T 'rca.drv.gpu') -f $oldGpu.Age) 'H' (T 'rca.drv.gpu.h') $null }
    $unsigned = @($drv | Where-Object { $_.Unsigned })
    if ($unsigned.Count -gt 0) { _cause ((T 'rca.drv.unsigned') -f $unsigned.Count) 'M' (T 'rca.drv.unsigned.h') $null }
    $veryOld = @($drv | Where-Object { $_.Age -and $_.Age -gt 1095 -and $_.Class -notmatch 'Display' })
    if ($veryOld.Count -gt 2) { _cause ((T 'rca.drv.old') -f $veryOld.Count) 'L' (T 'rca.drv.old.h') $null }

    # --- Hardware error rules ---
    $hw = Get-HardwareErrorData
    if ($hw.DiskErrors -gt 0)    { _cause ((T 'rca.hw.disk') -f $hw.DiskErrors) 'H' (T 'rca.hw.disk.h') $null }
    if ($hw.WheaErrors -gt 0)    { _cause ((T 'rca.hw.whea') -f $hw.WheaErrors) 'H' (T 'rca.hw.whea.h') $null }
    if ($hw.DriverCrashes -gt 2) { _cause ((T 'rca.hw.crash') -f $hw.DriverCrashes) 'M' (T 'rca.hw.crash.h') $null }

    # --- Disk latency rule (reuse the counter helper from the optimizer) ---
    try {
        if (Get-Command Get-CounterValueSafe -ErrorAction SilentlyContinue) {
            $rl = Get-CounterValueSafe '\PhysicalDisk(_Total)\Avg. Disk sec/Read'
            if ($rl -and ($rl * 1000) -gt 10) { _cause ((T 'rca.disk.lat') -f [math]::Round($rl*1000,0)) 'M' (T 'rca.disk.lat.h') $null }
        }
    } catch { $null = $_ }

    # --- Cross with the renovation diagnosis (WU stuck, services off, debloater) for richer causes ---
    try {
        if (Get-Command Get-RenovationDiagnosis -ErrorAction SilentlyContinue) {
            # AUDIT: RC2-09 - no attribution without evidence. Only match the same verified setting.
            $own=Get-WtpOwnDebloatServices
            $our=@(@('DiagTrack','WSearch') | Where-Object { $own[$_] -eq 'Disabled' })
            # Own, verified and reversible: listed with a low weight and the route to Restore Debloat.
            if ($our.Count) { _cause ((T 'rca.own') -f ($our -join ', ')) 'L' (T 'rca.own.h') 'DEBLOAT' }
            # DEBLO01 needs two of three marks (DiagTrack off, WSearch off, update policy). The diagnosis
            # does not count marks that this program's own verified Debloat explains, so the generic
            # finding comes only when two marks remain without a source.
            # AUDIT: RC3-07 (P1-07) - the causes read the quick diagnosis; SFC stays a separate, chosen step.
            $rd = Get-RenovationDiagnosis -SkipSystemFileCheck
            foreach ($f in $rd) {
                if ($f.FixKey -in @('WU','WUSVC')) { _cause (T 'rca.wu')   'M' (T 'rca.wu.h')   'WU' }
                # AUDIT: RC3-31 (P2-01) - marks without a WinTunePro source: Renovation, not Restore Debloat.
                if ($f.Id -eq 'DEBLO01')  { _cause (T 'rca.deblo') 'M' (T 'rca.deblo.h') 'FOREIGN' }
                if ($f.FixKey -eq 'WMI')  { _cause (T 'rca.wmi')   'H' (T 'rca.wmi.h')  'WMI' }
            }
        }
    } catch { $null = $_ }

    Remove-Item Function:\_cause -ErrorAction SilentlyContinue
    return (Write-Output ([object[]]$causes.ToArray()) -NoEnumerate)
}

function Write-RepairLog {
    param(
        [Parameter(Mandatory)] [string] $Message,
        [ValidateSet("INFO","WARN","ERROR","OK","SKIP")] [string] $Level = "INFO"
    )
    $localizedMessage = if (Get-Command Convert-WtpUiText -ErrorAction SilentlyContinue) {
        Convert-WtpUiText $Message
    } else {
        $Message
    }
    $line = "[{0}] [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $localizedMessage
    Add-Content -Path $Script:LogPath -Value $line -Encoding UTF8
    switch ($Level) {
        "ERROR" { Write-Host $line -ForegroundColor Red }
        "WARN"  { Write-Host $line -ForegroundColor Yellow }
        "OK"    { Write-Host $line -ForegroundColor Green }
        "SKIP"  { Write-Host $line -ForegroundColor DarkGray }
        default { Write-Host $line }
    }
}

function Add-RepairResult {
    param(
        [Parameter(Mandatory)] [string] $Step,
        [Parameter(Mandatory)] [string] $Status,
        [string] $Details = "",
        [string] $Category = "General"
    )
    $localizedStep = if (Get-Command Convert-WtpUiText -ErrorAction SilentlyContinue) { Convert-WtpUiText $Step } else { $Step }
    $localizedDetails = if (Get-Command Convert-WtpUiText -ErrorAction SilentlyContinue) { Convert-WtpUiText $Details } else { $Details }
    $Script:Results.Add([pscustomobject]@{
        Time     = Get-Date
        Category = $Category
        Step     = $localizedStep
        Status   = $Status
        Details  = $localizedDetails
    }) | Out-Null
}

function Test-Wtp18ComponentStoreHealth {
    # Locale-independent check: only ImageHealthState is read, never localized output text.
    # Returns {Checked, State, Repairable, Error} so callers can decide without parsing.
    $result = [pscustomobject]@{ Checked = $false; State = 'Unknown'; Repairable = $false; Error = '' }
    try {
        $health = Repair-WindowsImage -Online -CheckHealth -ErrorAction Stop
        $result.Checked = $true
        $result.State = [string]$health.ImageHealthState
        $result.Repairable = ($result.State -eq 'Repairable' -or $result.State -eq 'NonRepairable')
    } catch {
        $result.Error = $_.Exception.Message
    }
    return $result
}

function Test-Wtp18SystemFileHealth {
    # Microsoft documents /verifyonly but does not specify exit-code meanings.
    # A nonzero code is inconclusive until a real Windows VM case establishes it,
    # so it is reported as an error, never as a confirmed repair finding.
    $result = [pscustomobject]@{ Checked = $false; ExitCode = $null; Clean = $false; Error = '' }
    try {
        # AUDIT: Z-13 - SFC at most 30 min, then ended by its own PID.
        $sfc = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\sfc.exe') -ArgumentList '/verifyonly' -PassThru -WindowStyle Hidden
        $null = $sfc.Handle
        if (-not $sfc.WaitForExit(1800000)) {
            try { & "$env:SystemRoot\System32\taskkill.exe" /PID $sfc.Id /T /F 2>&1 | Out-Null } catch { $null = $_ }
            throw ('SFC /verifyonly timed out after 1800 s and was ended (PID ' + $sfc.Id + ')')
        }
        $sfc.WaitForExit()
        $result.Checked = $true
        $result.ExitCode = [int]$sfc.ExitCode
        $result.Clean = ($sfc.ExitCode -eq 0)
        if (-not $result.Clean) { $result.Error = ('SFC /verifyonly returned undocumented exit code ' + $result.ExitCode) }
    } catch {
        $result.Error = $_.Exception.Message
    }
    return $result
}

function Get-WtpOwnDebloatServices {
    # AUDIT: RC2-09 - services that this program's Debloat changed, verified and still holds in the
    # state its journal expects (name -> expected startup type). Restore Debloat takes them back with the
    # state saved before, so the causes and Renovation do not count them as changes of a foreign tool,
    # and the Renovation service reset leaves them to the journal. Unreadable journal: no services.
    $own=@{}
    try {
        $journal=Get-DebloatRestorePath
        if (![IO.File]::Exists($journal) -or (Get-Item -LiteralPath $journal).Length -gt 16MB) { return $own }
        $stored=Get-Content -LiteralPath $journal -Raw -Encoding UTF8 | ConvertFrom-Json
        # AUDIT: RC3-05 (P0-05) - the same owner rule as the Debloat journal: under another administrator's
        # UAC approval the journal belongs to the desk user (WTP20_OWNER_SID), not to the elevated account.
        $ownerSid=if (Get-Command Get-CurrentDebloatUserSid -ErrorAction SilentlyContinue) { Get-CurrentDebloatUserSid }
            elseif ($env:WTP20_FOREIGN_ADMIN -eq '1' -and $env:WTP20_OWNER_SID) { [string]$env:WTP20_OWNER_SID }
            else { [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
        if ([string](Get-PropSafe $stored 'UserSid' '') -ne $ownerSid) { return $own }
        # Strict mode: each field through Get-PropSafe, so one older entry cannot hide the others.
        foreach ($entry in @(Get-PropSafe $stored 'ServiceStartup' @())) {
            if ($null -eq $entry -or $entry -is [string] -or !(Test-DebloatEntryOpen $entry)) { continue }
            $name=[string](Get-PropSafe $entry 'Name' '')
            $expected=[string](Get-PropSafe $entry 'Expected' '')
            if (!$name -or !$expected -or [string](Get-PropSafe (Get-PropSafe $entry 'Evidence' $null) 'Verification' '') -ne 'verified') { continue }
            $service=Get-Service -Name $name -ErrorAction SilentlyContinue
            if ($service -and [string]$service.StartType -eq $expected) { $own[$name]=$expected }
        }
    } catch { $own=@{} }
    return $own
}

function Get-RenovationFixClass {
    # AUDIT: RC3-08 (P1-08) - what a repair really leaves behind, per executor key (Renovation.ps1):
    #   Full    - every change goes to the session journal and the classic undo takes it back
    #             (PROFILE is manual guidance only and is never selected by default).
    #   Partial - part of it is journaled, part is not (netsh WinHTTP reset, signature update, clock resync,
    #             Windows Update rebuilding its folder after the reset);
    #   None    - no undo (DISM, WMI salvage, counters rebuild, deleted caches and print jobs, Appx re-register).
    # AUDIT: RC3-12 (P1-12) - Kind 'Config' marks a finding that shows a non-default setup (custom hosts,
    # proxy on, service startup types, folder size), not a proven fault; no mode ticks it by itself.
    # SeparateConsent: the window asks again with the exact count before this repair (P0-03).
    param([string]$FixKey)
    switch ($FixKey) {
        'SVC'      { return @{ Reversibility='Full';    Kind='Config'; SeparateConsent=$false } }
        'WUSVC'    { return @{ Reversibility='Full';    Kind='Fault';  SeparateConsent=$false } }
        'HOSTS'    { return @{ Reversibility='Full';    Kind='Config'; SeparateConsent=$false } }
        'PROFILE'  { return @{ Reversibility='None'; Kind='Manual'; SeparateConsent=$false } }
        'WU'       { return @{ Reversibility='Partial'; Kind='Config'; SeparateConsent=$false } }
        'PROXY'    { return @{ Reversibility='Partial'; Kind='Config'; SeparateConsent=$false } }
        'DEFENDER' { return @{ Reversibility='Partial'; Kind='Fault';  SeparateConsent=$false } }
        'TIME'     { return @{ Reversibility='Partial'; Kind='Fault';  SeparateConsent=$false } }
        'CACHE'    { return @{ Reversibility='None';    Kind='Config'; SeparateConsent=$false } }
        'SPOOL'    { return @{ Reversibility='None';    Kind='Fault';  SeparateConsent=$true } }
        default    { return @{ Reversibility='None';    Kind='Fault';  SeparateConsent=$false } }
    }
}

function Get-RenovationServiceMismatch {
    # AUDIT: RC3-12 (P1-12) - the services that really differ from the Windows default map by the
    # diagnosis rule (off while Windows wants them on, or manual while Windows starts them itself).
    # The SVC repair changes only these names, never the whole map. One CIM read for all services.
    param($Own = @{})
    $names = New-Object System.Collections.Generic.List[string]
    if (-not (Get-Command Get-WindowsDefaultServiceStartupMap -ErrorAction SilentlyContinue)) { return @() }
    $map = Get-WindowsDefaultServiceStartupMap
    $live = @{}
    foreach ($service in @(Get-CimInstance -OperationTimeoutSec 60 Win32_Service -ErrorAction Stop)) { $live[[string]$service.Name] = [string]$service.StartMode }
    foreach ($name in @($map.Keys | Sort-Object)) {
        if (-not $live.ContainsKey([string]$name)) { continue }
        if ($Own.ContainsKey([string]$name)) { continue }
        $have = $live[[string]$name]
        $norm = if ($have -eq 'Auto') { 'auto' } elseif ($have -eq 'Manual') { 'demand' } elseif ($have -eq 'Disabled') { 'disabled' } else { $have.ToLowerInvariant() }
        $wn = ([string]$map[$name] -replace 'delayed-auto','auto')
        if (($norm -eq 'disabled' -and $wn -ne 'disabled') -or ($wn -eq 'auto' -and $norm -eq 'demand')) { [void]$names.Add([string]$name) }
    }
    return @($names.ToArray())
}

function Get-RenovationSpoolFiles {
    param([string]$Folder, [int[]]$JobIds)
    # AUDIT: RC3-03 - fail closed on an unfamiliar layout, a link, a new document or an incomplete pair.
    $files = @(Get-ChildItem -LiteralPath $Folder -Force -ErrorAction Stop | Sort-Object Name)
    if (!$JobIds.Count -or $files.Count -ne 2 * $JobIds.Count) { throw 'spool_changed' }
    $expected = @{}
    foreach ($id in $JobIds) {
        if ($id -le 0) { throw 'spool_changed' }
        $expected["$id.shd"] = $true
        $expected["$id.spl"] = $true
    }
    foreach ($file in $files) {
        if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $file.Name -notmatch '^([0-9]+)\.(SHD|SPL)$') { throw 'spool_changed' }
        $key = [string][int]$Matches[1] + '.' + $Matches[2]
        if (!$expected.ContainsKey($key)) { throw 'spool_changed' }
        $expected.Remove($key)
    }
    if ($expected.Count) { throw 'spool_changed' }
    $stamp = @($files | ForEach-Object { '{0}|{1}|{2}|{3}' -f $_.Name,$_.Length,$_.CreationTimeUtc.Ticks,$_.LastWriteTimeUtc.Ticks }) -join ';'
    [pscustomobject]@{ Stamp=$stamp; Files=$files }
}

function Get-RenovationSpoolState {
    # AUDIT: RC3-03 - age alone cannot distinguish a long print, a paused job or a healthy queue.
    $state = [pscustomobject]@{ Read=$false; Documents=0; Stuck=0; Active=0; JobIds=@(); Stamp=''; Token='' }
    try {
        $jobs = @(Get-CimInstance -OperationTimeoutSec 30 Win32_PrintJob -ErrorAction Stop | Sort-Object JobId)
        $state.Documents = $jobs.Count
        foreach ($job in $jobs) {
            $mask = [int]$job.StatusMask
            if ($mask -band 24) { $state.Active++; continue }
            # Only explicit faults. Paused, completed and unknown states stay untouched.
            # AUDIT: RC4-07 - "Deleting - error" (Deleting 4 together with a fault) is stuck as well; Windows
            # shows it for a job that cannot be removed. Deleting alone may still be in progress and stays.
            $faults = 2 + 32 + 64 + 512 + 1024
            if (($mask -band $faults) -and !($mask -band (-bnot ($faults + 4)))) { $state.Stuck++ }
        }
        if ($jobs.Count -and $state.Stuck -eq $jobs.Count) {
            $state.JobIds = @($jobs | ForEach-Object { [int]$_.JobId })
            $folder = Join-Path ([Environment]::SystemDirectory) 'spool\PRINTERS'
            $state.Stamp = (Get-RenovationSpoolFiles $folder $state.JobIds).Stamp
            $identity = @($jobs | ForEach-Object { '{0}|{1}|{2}|{3}' -f $_.JobId,$_.Name,$_.StatusMask,([datetime]$_.TimeSubmitted).Ticks })
            $sha = [Security.Cryptography.SHA256]::Create()
            try { $state.Token = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($identity -join ';') + '|' + $state.Stamp))).Replace('-','') }
            finally { $sha.Dispose() }
        }
        $state.Read = $true
    } catch { $state.Read = $false; $state.Token = '' }
    return $state
}

function Get-RenovationWmiStatus {
    # AUDIT: RC3-16 - winmgmt documents ERROR_INTERNAL_DB_CORRUPTION (1358) for inconsistency.
    try {
        $null = Invoke-WtpToolLimited -Path (Join-Path $env:SystemRoot 'System32\wbem\winmgmt.exe') -Arguments @('/verifyrepository') -TimeoutSeconds 300
        $code = [int]$LASTEXITCODE
        if ($code -eq 0) { return 'Consistent' }
        if ($code -eq 1358) { return 'Inconsistent' }
        $script:Wtp18LastRenovationError = "winmgmt /verifyrepository: exit $code"
    } catch { $script:Wtp18LastRenovationError = $_.Exception.Message }
    return 'Unknown'
}

function Get-RenovationDiagnosis {
    # The diagnostic BRAIN. Returns a list of finding objects consumed by all three modes.
    # Each finding: Id, Area, Severity(1-3), Title, Why, Fixes(what we will do), OneWay(bool),
    #   FixKey(maps to executor), plus Detected(bool).
    # v15.4.1: NO Write-Host here (callers print). Build a typed list; Severity cast to [int] at creation.
    # _add is intentionally nested but only ever called within this function in the same run; we also
    # remove it from the script scope at the end so it cannot leak (addresses the leak report directly).
    # AUDIT: A2-03 - -SkipSystemFileCheck for the window's Renovation: SFC /verifyonly takes many minutes
    # and never produces a finding here (its result is only kept as an error note).
    param([switch]$SkipSystemFileCheck)
    $f = New-Object System.Collections.Generic.List[object]
    # AUDIT: RC2-09 - this program's own verified Debloat changes are not debloater damage (see above).
    $own = Get-WtpOwnDebloatServices
    function _add($id,$area,[int]$sev,$title,$why,$fix,[bool]$oneway,$key,[string]$detail='',[string[]]$targets=@()){
        # AUDIT: RC3-08 (P1-08) - OneWay is no longer a constant $false: it follows the real undo class of
        # the repair (Get-RenovationFixClass); Detail says what exactly will change, Targets which items.
        $class = Get-RenovationFixClass -FixKey $key
        $obj = [PSCustomObject]@{ Id=$id; Area=$area; Severity=$sev; Title=$title; Why=$why; Fixes=$fix
            OneWay=($class.Reversibility -ne 'Full'); FixKey=$key; Reversibility=$class.Reversibility; Kind=$class.Kind
            SeparateConsent=[bool]$class.SeparateConsent; Detail=$detail; Targets=@($targets) }
        [void]$f.Add($obj)
    }

    # 1) Component store (CBS) - object result, no localized text matching
    $cbsHealth = Test-Wtp18ComponentStoreHealth
    if ($cbsHealth.Checked -and $cbsHealth.Repairable) {
        _add 'CBS01' 'Components' 3 (T 'ren.f.cbs') (T 'ren.f.cbs.why') (T 'ren.f.cbs.fix') $false 'CBS'
    } elseif (-not [string]::IsNullOrWhiteSpace([string]$cbsHealth.Error)) {
        # Missing DISM module or access denied is a diagnostic gap, not a finding.
        $script:Wtp18LastRenovationError = [string]$cbsHealth.Error
    }

    # 2) SFC - record inconclusive nonzero status; do not create an SFC01
    # finding from undocumented exit codes or localized console text.
    $sfcHealth = if ($SkipSystemFileCheck) { [pscustomobject]@{ Error = '' } } else { Test-Wtp18SystemFileHealth }
    if (-not [string]::IsNullOrWhiteSpace([string]$sfcHealth.Error)) {
        $script:Wtp18LastRenovationError = [string]$sfcHealth.Error
    }

    # 3) Services vs default map (build-aware) — debloater damage
    try {
        # AUDIT: RC3-12 (P1-12) - the finding lists the exact services the repair would change.
        $mismatch = @(Get-RenovationServiceMismatch -Own $own)
        if ($mismatch.Count -ge 3) {
            _add 'SVC01' 'Services' 2 ((T 'ren.f.svc') -f $mismatch.Count) (T 'ren.f.svc.why') (T 'ren.f.svc.fix') $false 'SVC' ($mismatch -join ', ') $mismatch
        }
    } catch { $null = $_ }

    # 4) Windows Update health — SoftwareDistribution bloat / stuck
    try {
        $sd = "$env:WINDIR\SoftwareDistribution\Download"
        if (Test-Path $sd) {
            $sz = (Get-ChildItem $sd -Recurse -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            if ($sz -gt 4GB) { _add 'WU01' 'WindowsUpdate' 2 (T 'ren.f.wu') (T 'ren.f.wu.why') (T 'ren.f.wu.fix') $false 'WU' }
        }
        # AUDIT: RC3-09 (P1-09) - a disabled Windows Update service gets its own repair (WUSVC: startup
        # Manual and start), not the full reset of WU01 that also renames SoftwareDistribution.
        $wuauserv = Get-Service wuauserv -ErrorAction SilentlyContinue
        if ($wuauserv -and $wuauserv.StartType -eq 'Disabled') { _add 'WU02' 'WindowsUpdate' 3 (T 'ren.f.wud') (T 'ren.f.wud.why') (T 'ren.f.wud.fix') $false 'WUSVC' 'wuauserv' @('wuauserv') }
    } catch { $null = $_ }

    # 5) DNS cache / hosts tampering
    try {
        $hosts = "$env:WINDIR\System32\drivers\etc\hosts"
        if (Test-Path $hosts) {
            $hc = Get-Content $hosts -ErrorAction SilentlyContinue
            $susp = @($hc | Where-Object { $_ -match '^\s*[0-9.]+\s' -and $_ -notmatch '127\.0\.0\.1\s+localhost' -and $_ -notmatch '::1' })
            # AUDIT: RC3-12 (P1-12) - the detail names how many own entries the clean file would drop.
            if ($susp.Count -gt 0) { _add 'NET01' 'Network' 2 (T 'ren.f.hosts') (T 'ren.f.hosts.why') (T 'ren.f.hosts.fix') $false 'HOSTS' ((T 'ren.detail.hosts') -f $susp.Count) @((Get-FileHash -LiteralPath $hosts -ErrorAction Stop).Hash) }
        }
        $px = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name ProxyEnable -ErrorAction SilentlyContinue
        if ($px -and $px.ProxyEnable -eq 1) {
            $server = [string](Get-PropSafe (Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name ProxyServer -ErrorAction SilentlyContinue) 'ProxyServer' '')
            _add 'NET02' 'Network' 1 (T 'ren.f.proxy') (T 'ren.f.proxy.why') (T 'ren.f.proxy.fix') $false 'PROXY' $server
        }
    } catch { $null = $_ }

    # 6) Appx / Store packages in error state
    try {
        $bad = @(Get-AppxPackage -ErrorAction Stop | Where-Object { [string]$_.Status -and [string]$_.Status -ne 'Ok' })
        if ($bad.Count -gt 0) { _add 'APPX01' 'Appx' 2 ((T 'ren.f.appx') -f $bad.Count) (T 'ren.f.appx.why') (T 'ren.f.appx.fix') $false 'APPX' (($bad.Name | Sort-Object) -join ', ') @($bad.PackageFullName) }
    } catch { $null = $_ }

    # 7) WMI repository consistency
    # AUDIT: Z-03 RC3-16 - supervision, permission and unknown failures do not authorize a repair.
    if ((Get-RenovationWmiStatus) -eq 'Inconsistent') {
        _add 'WMI01' 'WMI' 3 (T 'ren.f.wmi') (T 'ren.f.wmi.why') (T 'ren.f.wmi.fix') $false 'WMI' 'winmgmt /verifyrepository: 1358'
    }

    # 8) Performance counters (Perflib) — the user's known weak spot
    # AUDIT: RC3-17 (section 6 item 14) - was the text of "lodctr /q" (it follows the Windows language
    # and the call had no time limit). Now the registry switch "Disable Performance Counters" of the
    # four system counter providers is read; any non-zero value means switched off.
    try {
        $offCounters = @(foreach ($provider in @('PerfOS','PerfDisk','PerfNet','PerfProc')) {
            $key = "HKLM:\SYSTEM\CurrentControlSet\Services\$provider\Performance"
            $value = Get-PropSafe (Get-ItemProperty -LiteralPath $key -Name 'Disable Performance Counters' -ErrorAction SilentlyContinue) 'Disable Performance Counters' 0
            if ([int]$value -ne 0) { $provider }
        })
        if ($offCounters.Count) {
            _add 'PERF01' 'Counters' 2 (T 'ren.f.perf') (T 'ren.f.perf.why') (T 'ren.f.perf.fix') $false 'PERF' ($offCounters -join ', ')
        }
    } catch { $null = $_ }

    # 9) User profile health — temp profile / ProfileList orphans
    try {
        $pl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
        $bak = Get-ChildItem $pl -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '\.bak$' }
        if (@($bak).Count -gt 0) { _add 'PROF01' 'Profile' 3 (T 'ren.f.prof') (T 'ren.f.prof.why') (T 'ren.f.prof.fix') $false 'PROFILE' }
    } catch { $null = $_ }

    # 10) Icon/thumbnail caches — only flag when ACTUALLY bloated (the .db always exists, so mere
    #     existence is not a problem — this was a false-positive on every system; report fixed).
    try {
        $thumbDir = "$env:LOCALAPPDATA\Microsoft\Windows\Explorer"
        if (Test-Path $thumbDir) {
            $thumbSz = (Get-ChildItem $thumbDir -Filter 'thumbcache_*.db' -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            if ($thumbSz -gt 600MB) { _add 'CACHE01' 'Caches' 1 (T 'ren.f.cache') (T 'ren.f.cache.why') (T 'ren.f.cache.fix') $false 'CACHE' }
        }
    } catch { $null = $_ }

    # 11) Print spooler stuck queue
    # AUDIT: RC3-03 (P0-03) - was "more than five files in spool\PRINTERS", which also matched a normal
    # print run. Now only jobs that the spooler reports stuck count; the finding carries the number of
    # documents that the repair would delete, and the repair is never ticked by a mode (SeparateConsent).
    try {
        $spool = Get-Service Spooler -ErrorAction SilentlyContinue
        if ($spool) {
            $queue = Get-RenovationSpoolState
            if ($queue.Read -and $queue.Token -and [string]$spool.Status -eq 'Running') {
                _add 'SPOOL01' 'Spooler' 1 ((T 'ren.f.spool') -f $queue.Stuck, $queue.Documents) (T 'ren.f.spool.why') ((T 'ren.f.spool.fix') -f $queue.Documents) $true 'SPOOL' ([string]$queue.Documents) @($queue.Token)
            }
        }
    } catch { $null = $_ }

    # 12) Defender disabled / stale
    try {
        $mp = Get-MpComputerStatus -ErrorAction SilentlyContinue
        if ($mp -and (-not $mp.RealTimeProtectionEnabled)) { _add 'DEF01' 'Defender' 2 (T 'ren.f.def') (T 'ren.f.def.why') (T 'ren.f.def.fix') $false 'DEFENDER' }
    } catch { $null = $_ }

    # 13) System clock skew (breaks updates/certs)
    try {
        # AUDIT: Z-03 - a missing Windows Time service or the exit code of w32tm (an error such as a stopped service), not its text.
        $timeService = Get-Service -Name W32Time -ErrorAction SilentlyContinue
        $null = Invoke-WtpToolLimited -Path (Join-Path $env:SystemRoot 'System32\w32tm.exe') -Arguments @('/query','/status') -TimeoutSeconds 60
        if (!$timeService -or $LASTEXITCODE -ne 0) { _add 'TIME01' 'Time' 2 (T 'ren.f.time') (T 'ren.f.time.why') (T 'ren.f.time.fix') $false 'TIME' }
    } catch { $null = $_ }

    # 14) Devices in error state (Code != 0)
    try {
        $dev = @(Get-CimInstance -OperationTimeoutSec 60 Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -ne 0 })
        if ($dev.Count -gt 0) { _add 'DEV01' 'Devices' 2 ((T 'ren.f.dev') -f $dev.Count) (T 'ren.f.dev.why') (T 'ren.f.dev.fix') $false 'DEVICES' }
    } catch { $null = $_ }

    # 15) Debloater footprints (Chris Titus / Ghost Spectre / generic optimizers)
    try {
        $marks = 0
        # AUDIT: RC3-12 (P1-12) - the SVC repair changes services only; the update policy key is a mark,
        # never a target (an organisation may set it on purpose).
        $markedServices = New-Object System.Collections.Generic.List[string]
        $dt = Get-Service DiagTrack -ErrorAction SilentlyContinue
        if ($dt -and $dt.StartType -eq 'Disabled' -and !$own.ContainsKey('DiagTrack')) { $marks++; [void]$markedServices.Add('DiagTrack') }
        if (Test-Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU') { $marks++ }
        $wsearch = Get-Service WSearch -ErrorAction SilentlyContinue
        if ($wsearch -and $wsearch.StartType -eq 'Disabled' -and !$own.ContainsKey('WSearch')) { $marks++; [void]$markedServices.Add('WSearch') }
        if ($marks -ge 2) { _add 'DEBLO01' 'Conflicts' 2 (T 'ren.f.deblo') (T 'ren.f.deblo.why') (T 'ren.f.deblo.fix') $false 'SVC' ($markedServices -join ', ') @($markedServices.ToArray()) }
    } catch { $null = $_ }

    Remove-Item Function:\_add -ErrorAction SilentlyContinue   # v15.4.1: prevent nested-function scope leak
    # v15.4.3: THE leading comma in 'return ,(...)' wrapped the array in a 1-element array, so @() saw the
    # whole finding list as a SINGLE object -> all findings glued together, Auto did nothing. Return the
    # array via -NoEnumerate so an empty/single result stays an array but multiple results stay separate.
    return (Write-Output ([object[]]$f.ToArray()) -NoEnumerate)
}

function Invoke-VbsDisable {
    Add-TweakMetadata -Id 'VBSDisable' -Name 'VBS / HVCI OFF' -Category 'Security' -Risk High -Evidence Medium -RecommendedFor @('Gaming','Maximum') -AvoidOn @('Laptop','Domain','MDM','BitLocker','HyperV') -RequiresRestart -Notes 'Wyrazny trade-off: FPS vs security.'
    if (-not (Test-TweakEligibility -TweakId 'VBSDisable' -BlockOnLaptop -BlockOnDomain -BlockOnMDM -BlockOnHyperV -BlockOnBitLocker)) { return }
    Write-Log (UI 'UWAGA: EnableVbsDisable — wylaczenie VBS/Memory Integrity obniza bezpieczenstwo systemu.' 'WARNING: EnableVbsDisable lowers system security by disabling VBS/Memory Integrity.') -Level 'WARN'
    Write-Status (UI '  UWAGA: VBS/Memory Integrity OFF obniza bezpieczenstwo. Zalecane tylko na dedykowanych komputerach do gier.' '  WARNING: VBS/Memory Integrity OFF reduces security. Recommended only for dedicated gaming PCs.') 'Yellow'
    # v16.9.2: in unattended (-Silent) mode, do NOT silently weaken kernel security unless the
    # operator explicitly opts in with -ForceRiskyInSilent. Prevents surprise HVCI-off on
    # managed/corporate images that pass -Silent with a broad flag set.
    if ($Silent -and -not $ForceRiskyInSilent) {
        Write-Log (UI 'Wyłączenie VBS/Memory Integrity pominięte w trybie -Silent bez -ForceRiskyInSilent.' 'Disabling VBS/Memory Integrity was skipped in -Silent mode without -ForceRiskyInSilent.') -Level 'WARN'
        Write-Status (UI '  VBS/Memory Integrity OFF pominiete w -Silent (dodaj -ForceRiskyInSilent, aby wymusic).' '  VBS/Memory Integrity OFF skipped in -Silent mode (add -ForceRiskyInSilent to force it).') 'Yellow'
        return
    }
    Invoke-Step -Name 'VBS/Memory Integrity OFF (realny zysk FPS, szczegolnie GTX/RTX 2000 i starsze)' -Action {
        if (-not (Set-RegistryDwordSafe -P 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard' -N 'EnableVirtualizationBasedSecurity' -V 0 -R 'VBS off — zysk FPS' -Rst)) { throw 'VBS registry write failed; restore captured changes using Library / module sessions.' }
        if (-not (Set-RegistryDwordSafe -P 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -N 'Enabled' -V 0 -R 'HVCI/Memory Integrity off' -Rst)) { throw 'VBS registry write failed; restore captured changes using Library / module sessions.' }
        Write-Log (UI 'VBS/HVCI wylaczone. Wymagany restart.' 'VBS/HVCI disabled. Restart required.') -Level 'CHANGE'
    } -ContinueOnError
    Add-AppliedModuleAfterSuccessfulStep -Name 'VbsDisable'
}

function Invoke-HardeningApply {
    param([Parameter(Mandatory)][ValidateSet('Recommended','Strict')][string]$Tier)
    if ($DryRun) { Write-Host (UI '[DRYRUN] Hardening: zmiany pominiete.' '[DRYRUN] Hardening: changes skipped.') -ForegroundColor Yellow; return }
    Initialize-RestorePoint | Out-Null
    Write-Host ''
    # Rejestr: WDigest - nie trzymaj hasel w pamieci w postaci odwracalnej
    if (-not (Set-RegistryDwordSafe -P 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' -N 'UseLogonCredential' -V 0 -R 'Hardening: WDigest plaintext creds off')) { throw 'Hardening registry write failed; restore captured changes using Library / module sessions.' }
    # AutoRun/AutoPlay dla wszystkich dyskow
    if (-not (Set-RegistryDwordSafe -P 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' -N 'NoDriveTypeAutoRun' -V 255 -R 'Hardening: AutoRun off (all drives)')) { throw 'Hardening registry write failed; restore captured changes using Library / module sessions.' }
    # Windows Script Host - blokuje klikniecie .vbs/.js jako klasyczny wektor infekcji
    if (-not (Set-RegistryDwordSafe -P 'HKLM:\SOFTWARE\Microsoft\Windows Script Host\Settings' -N 'Enabled' -V 0 -R 'Hardening: Windows Script Host off')) { throw 'Hardening registry write failed; restore captured changes using Library / module sessions.' }
    # LLMNR off (ogranicza spoofing w sieci lokalnej)
    if (-not (Set-RegistryDwordSafe -P 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' -N 'EnableMulticast' -V 0 -R 'Hardening: LLMNR off')) { throw 'Hardening registry write failed; restore captured changes using Library / module sessions.' }
    # PowerShell Script Block Logging - defensywne, pomaga wykryc zlosliwe skrypty
    if (-not (Set-RegistryDwordSafe -P 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -N 'EnableScriptBlockLogging' -V 1 -R 'Hardening: PowerShell script block logging on')) { throw 'Hardening registry write failed; restore captured changes using Library / module sessions.' }
    # RDP - wymagaj NLA jesli RDP jest uzywane (nieszkodliwe jesli RDP wylaczone)
    if (-not (Set-RegistryDwordSafe -P 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -N 'UserAuthentication' -V 1 -R 'Hardening: RDP requires NLA')) { throw 'Hardening registry write failed; restore captured changes using Library / module sessions.' }
    # Konto Gosc - wylacz jesli istnieje i jest wlaczone
    try {
        $guest = Get-LocalUser -ErrorAction Stop | Where-Object { $_.SID.Value -match '-501$' } | Select-Object -First 1
        if ($guest -and $guest.Enabled) {
            if (-not (Set-LocalUserEnabledSafe -Name $guest.Name -Enabled $false -Reason 'Hardening: Guest account disabled')) {
                throw 'Guest account state could not be changed and verified.'
            }
            Write-Host (UI '  Konto Gosc: wylaczone i zweryfikowane.' '  Guest account: disabled and verified.') -ForegroundColor Green
        }
    } catch { Write-Log (UI "Hardening: nie udalo sie sprawdzic lub wylaczyc konta Guest: $($_.Exception.Message)" "Hardening: could not inspect or disable the Guest account: $($_.Exception.Message)") -Level 'WARN'; throw }

    if ($Tier -eq 'Strict') {
        # SMBv1 - stary, podatny protokol; wylaczenie moze zerwac widocznosc starego NAS/drukarek sieciowych
        try {
            $smb1 = Get-SmbServerConfiguration -ErrorAction Stop
            if ($smb1 -and [bool](Get-PropSafe $smb1 'EnableSMB1Protocol' $false)) {
                if (-not (Set-SmbServerSettingSafe -Name 'EnableSMB1Protocol' -Value $false -Reason 'Hardening Strict: SMBv1 disabled')) {
                    throw 'SMBv1 state could not be changed and verified.'
                }
                Write-Host (UI '  SMBv1: wylaczone i zweryfikowane.' '  SMBv1: disabled and verified.') -ForegroundColor Green
            }
        } catch { Write-Log (UI "Hardening (Strict): błąd SMBv1: $($_.Exception.Message)" "Hardening (Strict): SMBv1 error: $($_.Exception.Message)") -Level 'WARN'; throw }
        # LSA Protection (RunAsPPL) - chroni LSASS przed zrzutem poswiadczen
        if (-not (Set-RegistryDwordSafe -P 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -N 'RunAsPPL' -V 1 -R 'Hardening (Strict): LSA Protection (RunAsPPL)' -Rst)) { throw 'Hardening registry write failed; restore captured changes using Library / module sessions.' }
        # Wymagane podpisywanie SMB po stronie klienta
        if (-not (Set-RegistryDwordSafe -P 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters' -N 'RequireSecuritySignature' -V 1 -R 'Hardening (Strict): SMB client signing required')) { throw 'Hardening registry write failed; restore captured changes using Library / module sessions.' }
    }
    Write-Host ''
    Write-Host (UI "Hardening ($Tier) zastosowany. Przywrocenie: [16] -> [4]." "Hardening ($Tier) applied. Restore: [16] -> [4].") -ForegroundColor Green
}

function Invoke-VbsEnable {
    Invoke-Step -Name (UI 'VBS/Memory Integrity ON (przywrocenie domyslnej ochrony)' 'VBS/Memory Integrity ON (restoring default protection)') -Action {
        if (-not (Set-RegistryDwordSafe -P 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard' -N 'EnableVirtualizationBasedSecurity' -V 1 -R 'VBS on — przywrocenie ochrony' -Rst)) { throw 'VBS registry write failed; restore captured changes using Library / module sessions.' }
        if (-not (Set-RegistryDwordSafe -P 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -N 'Enabled' -V 1 -R 'HVCI/Memory Integrity on' -Rst)) { throw 'VBS registry write failed; restore captured changes using Library / module sessions.' }
        Write-Log (UI 'VBS/HVCI wlaczone z powrotem. Wymagany restart.' 'VBS/HVCI re-enabled. Restart required.') -Level 'CHANGE'
    } -ContinueOnError
    if ($script:LastStepSucceeded) {
        Write-Host (UI 'VBS/Memory Integrity: wlaczone z powrotem. Restart wymagany dla pelnego efektu.' 'VBS/Memory Integrity: re-enabled. Restart required for full effect.') -ForegroundColor Green
    } elseif (-not $DryRun) {
        Write-Host (UI 'VBS/Memory Integrity: zapis nieudany. Stan nie zostal potwierdzony odczytem obu kluczy.' 'VBS/Memory Integrity: write failed. State was not confirmed by reading both keys.') -ForegroundColor Red
    }
}

# WinTunePro module - dot-sourced into the main process (shared $script: state). Do not run directly.

function Get-PrivacyItems {
    # Returns the catalog of privacy/AI toggles with their CURRENT state read live from the registry.
    # Each: Id, Title, Desc, Path, Name, OnValue (value that means "privacy-protected"), Type, plus Current.
    $items = @(
        @{ Id='copilot';   Title=(T 'priv.copilot');   Desc=(T 'priv.copilot.d');   Path='HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot'; Name='TurnOffWindowsCopilot'; OnValue=1; Type='DWord' },
        @{ Id='recall';    Title=(T 'priv.recall');    Desc=(T 'priv.recall.d');    Path='HKCU:\Software\Policies\Microsoft\Windows\WindowsAI'; Name='DisableAIDataAnalysis'; OnValue=1; Type='DWord' },
        @{ Id='advertise'; Title=(T 'priv.advertise'); Desc=(T 'priv.advertise.d'); Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo'; Name='Enabled'; OnValue=0; Type='DWord' },
        @{ Id='telemetry'; Title=(T 'priv.telemetry'); Desc=(T 'priv.telemetry.d'); Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name='AllowTelemetry'; OnValue=0; Type='DWord' },
        @{ Id='activity';  Title=(T 'priv.activity');  Desc=(T 'priv.activity.d');  Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name='EnableActivityFeed'; OnValue=0; Type='DWord' },
        @{ Id='startsug';  Title=(T 'priv.startsug');  Desc=(T 'priv.startsug.d');  Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name='SystemPaneSuggestionsEnabled'; OnValue=0; Type='DWord' },
        @{ Id='tips';      Title=(T 'priv.tips');      Desc=(T 'priv.tips.d');      Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name='SoftLandingEnabled'; OnValue=0; Type='DWord' },
        @{ Id='edgeai';    Title=(T 'priv.edgeai');    Desc=(T 'priv.edgeai.d');    Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='HubsSidebarEnabled'; OnValue=0; Type='DWord' }
    )
    foreach ($it in $items) {
        $cur = $null
        try {
            $p = Get-ItemProperty -Path $it.Path -Name $it.Name -ErrorAction SilentlyContinue
            if ($p) { $cur = $p.$($it.Name) }
        } catch { $null = $_ }
        $it.Current = $cur
        $it.Protected = ($cur -eq $it.OnValue)
    }
    return $items
}

function Set-PrivacyItem {
    # Applies one toggle through the same safe registry layer used by optimization,
    # so DryRun, manifest fields, rollback and StrictMode handling stay consistent.
    param($Item)
    try {
        $ok = Set-RegistryValueSafe -Path $Item.Path -Name $Item.Name -Value $Item.OnValue -Type $Item.Type -Reason ('Privacy: ' + $Item.Id)
        if (-not $ok) { return $false }
        if (-not $DryRun -and (Get-Command Write-Log -ErrorAction SilentlyContinue)) { Write-Log ("Privacy: " + $Item.Id + " -> protected") -Level 'CHANGE' }
        return $true
    } catch {
        if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log ("Privacy " + $Item.Id + " failed: " + $_.Exception.Message) -Level 'WARN' }
        return $false
    }
}

function Invoke-WtpPrivacyBatch {
    param([object[]]$Items)
    $start = @($script:Manifest.Registry).Count
    $applied = 0
    try {
        foreach ($item in $Items) {
            if ($item.Protected) { continue }
            if (-not (Set-PrivacyItem -Item $item)) { throw ('Privacy action failed: ' + $item.Id) }
            $applied++
        }
        return [pscustomobject]@{ Succeeded=$true; Applied=$applied; RolledBack=0; RollbackFailed=0; Error=$null }
    } catch {
        $failure = $_.Exception.Message
        $rollbackFailed = 0; $rolledBack = 0
        $entries = @($script:Manifest.Registry)
        for ($i = $entries.Count - 1; $i -ge $start; $i--) {
            $entry = $entries[$i]
            $ok = $false
            try { $ok = Restore-RegistryFromManifest -Path $entry.Path -Name $entry.Name -RestoreEntry $entry }
            catch { $failure += '; rollback ' + $entry.Name + ': ' + $_.Exception.Message }
            $state = if ($ok) { $rolledBack++; 'RolledBack' } else { $rollbackFailed++; 'RollbackFailed' }
            $entry | Add-Member -NotePropertyName RollbackStatus -NotePropertyValue $state -Force
        }
        try { Save-Manifest } catch { $rollbackFailed++; $failure += '; journal: ' + $_.Exception.Message }
        Write-Host ((UI 'Przerwano: ' 'Stopped: ') + $failure) -ForegroundColor Red
        Write-Host (('Rollback: verified={0}; failed={1}' -f $rolledBack,$rollbackFailed)) -ForegroundColor Yellow
        return [pscustomobject]@{ Succeeded=$false; Applied=0; RolledBack=$rolledBack; RollbackFailed=$rollbackFailed; Error=$failure }
    }
}

function Invoke-SysprepReadinessCheck {
    Write-Host ''
    Write-Host (UI 'Test gotowosci do Sysprep (tylko odczyt, nic nie zmienia, NIE uruchamia sysprep.exe):' 'Sysprep readiness check (read-only, changes nothing, does NOT run sysprep.exe):') -ForegroundColor Cyan
    $issues = @()
    try {
        $pending = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
        if ($pending) { $issues += (UI 'Oczekujacy restart (Component Based Servicing) - uruchom ponownie przed sysprep.' 'Pending reboot (Component Based Servicing) - restart before sysprep.') }
    } catch { $null = $_ }
    try {
        $cbsLog = Join-Path $env:SystemRoot 'System32\Sysprep\Panther\setupact.log'
        if (Test-Path $cbsLog) { $issues += (UI 'Znaleziono log z poprzedniej proby sysprep - sprawdz setupact.log przed ponownym uruchomieniem.' 'Found a log from a previous sysprep attempt - check setupact.log before running again.') }
    } catch { $null = $_ }
    try {
        $wu = Get-Service -Name wuauserv -ErrorAction SilentlyContinue
        if ($wu -and $wu.Status -eq 'Running') { $issues += (UI 'Windows Update dziala - poczekaj az skonczy instalacje przed sysprep.' 'Windows Update is running - let it finish installing before sysprep.') }
    } catch { $null = $_ }
    try {
        $sysDrive = Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':')) -ErrorAction SilentlyContinue
        if ($sysDrive -and $sysDrive.Free -lt 10GB) { $issues += (UI 'Malo wolnego miejsca na dysku systemowym (<10GB).' 'Low free space on the system drive (<10GB).') }
    } catch { $null = $_ }
    try {
        $appxErr = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue).Count -eq 0
        if ($appxErr) { $issues += (UI 'Nie udalo sie odczytac listy Appx provisioned - typowa przyczyna bledow sysprep (0x8007007E i podobne).' 'Could not read the provisioned Appx list - a common cause of sysprep errors (0x8007007E and similar).') }
    } catch { $issues += (UI 'Nie udalo sie odczytac listy Appx provisioned - typowa przyczyna bledow sysprep.' 'Could not read the provisioned Appx list - a common cause of sysprep errors.') }

    if ($issues.Count -eq 0) {
        Write-Host (UI '  Brak wykrytych przeszkod.' '  No blockers detected.') -ForegroundColor Green
    } else {
        foreach ($i in $issues) { Write-Host "  - $i" -ForegroundColor Yellow }
    }
    Write-Host ''
    Write-Host (UI 'UWAGA: sysprep /generalize NIE jest uruchamiany automatycznie przez to narzedzie - to operacja nieodwracalna.' 'NOTE: sysprep /generalize is NOT run automatically by this tool - it is an irreversible operation.') -ForegroundColor Red
    Write-Host (UI 'UWAGA: Microsoft oficjalnie nie wspiera CopyProfile do klonowania profilu biezacego uzytkownika - dlatego [18][1] uzywa innej, wspieranej metody (kopiowanie do hywu Default).' 'NOTE: Microsoft does not officially support CopyProfile for cloning the current user profile - that is why [18][1] uses a different, supported method (copying into the Default hive).') -ForegroundColor Gray
    Write-Host (UI 'Recznie: sysprep.exe /generalize /oobe /shutdown (dopiero po zweryfikowaniu powyzszej listy).' 'Manually: sysprep.exe /generalize /oobe /shutdown (only after verifying the list above).') -ForegroundColor Gray
    $outPath = Join-Path $script:ReportFolder 'sysprep_readiness.txt'
    try {
        $reportLines = if ($issues.Count -eq 0) { @((UI 'Brak wykrytych przeszkod.' 'No blockers detected.')) } else { $issues }
        $reportLines | Set-Content -Path $outPath -Encoding UTF8
        Write-Host (UI "Zapisano: $outPath" "Saved: $outPath") -ForegroundColor Gray
    } catch { $null = $_ }
}
