# AUDIT: MIG-07 - the v19 functions these pages use (specification, user data backup and restore,
# classic undo), one copy in v20\shared that v20\classic loads too.
. (Join-Path $PSScriptRoot 'shared\SpecSheet.ps1')
. (Join-Path $PSScriptRoot 'shared\Backup.ps1')
. (Join-Path $PSScriptRoot 'shared\UserDataRestore.ps1')
. (Join-Path $PSScriptRoot 'shared\RegistryGuard.ps1')
# AUDIT: RC3-33 - helpers of Invoke-Rollback, moved out of ClassicRollback.ps1 (800-line rule).
. (Join-Path $PSScriptRoot 'shared\RollbackHelpers.ps1')
. (Join-Path $PSScriptRoot 'shared\ClassicRollback.ps1')

# v19 console functions as v20 data. Reads do not change Windows.
# Writes require the same consent gate as the rest of the window.

function New-Wtp20Suite {
    param([string[]]$Pl,[string[]]$En)
    [pscustomobject]@{SchemaVersion='wtp20.suite/1';LinesPl=@($Pl);LinesEn=@($En)}
}
function Format-Wtp20SuiteText {
    param($Result,[string]$Language='pl')
    if ($Result.SchemaVersion -ne 'wtp20.suite/1') { throw 'unsupported_schema' }
    $lines=$(if ($Language -like 'en*') { @($Result.LinesEn) } else { @($Result.LinesPl) })
    return ($lines -join [Environment]::NewLine)
}

. (Join-Path $PSScriptRoot 'DebloatCatalog.ps1')

function Get-Wtp20ImportPreview([string]$Path) {
    $file=Get-Wtp20LocalFile $Path '.json' 1MB
    $bytes=[IO.File]::ReadAllBytes($file.FullName)
    $hash=Get-Wtp20BytesHash $bytes
    $doc=[Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json -ErrorAction Stop
    $policy=Test-Wtp20DebloatPolicyEdition
    $lines=@(
        foreach ($t in $doc.tasks) { if ([string]$t[1] -notlike 'FamilySafety*') { [string]$t[0]+[string]$t[1] } }
        foreach ($r in $doc.regs) { if ([string]$r[1] -ne 'ToastEnabled' -and ($policy -or [string]$r[1] -ne 'DisableWindowsConsumerFeatures')) { $r -join '  ' } }
    )
    # The program's own full export has 52 entries; the allowlist is checked again before the change.
    if (!$lines.Count -or $lines.Count -gt 100) { throw 'debloat_catalog_changed' }
    [pscustomobject]@{Hash=$hash;Text=($lines -join [Environment]::NewLine)}
}


function Get-Wtp20DebloatPlan {
    # AUDIT: P0-05 D-09 - the plan comes from the code the executor runs (v19 bridge, no UAC).
    param([ValidateSet('standard','aggressive','maximum','ultra')][string]$Tier='standard',[bool]$Persist=$false,[ValidateSet('pl','en')][string]$Language='pl')
    $legacy=$script:classicEntry
    $rows=@(& $legacy -Wtp20Operation 'debloat-plan' -Wtp20Argument @{Tier=$Tier;Persist=$Persist} -Language $Language -NonInteractive |
        Where-Object { $null -ne $_ -and $_.PSObject.Properties['SchemaVersion'] -and [string]$_.SchemaVersion -eq 'wtp20.debloat-plan/1' })
    if ($rows.Count -ne 1) { throw 'debloat_plan_unavailable' }
    return $rows[0]
}

function Format-Wtp20DebloatPlanLines {
    # AUDIT: P0-05 - every change with its state now and after, the choices, and what stays and why.
    param($Plan,[ValidateSet('pl','en')][string]$Language='pl',[switch]$ForConsent)
    $pl=$Language -eq 'pl'
    $lines=New-Object System.Collections.Generic.List[string]
    $duration=if ($Plan.Persist) { if ($pl) { 'stały, do cofnięcia' } else { 'persistent, until undone' } } else { if ($pl) { 'do restartu' } else { 'until restart' } }
    [void]$lines.Add($(if ($pl) { 'Poziom: {0}, {1}. To odczyt, nic nie zostało zmienione.' -f $Plan.Tier,$duration } else { 'Tier: {0}, {1}. This is a reading; nothing was changed.' -f $Plan.Tier,$duration }))
    foreach ($group in @(
        @{Mode='do';Pl='Zmieni się';En='Will change'},
        @{Mode='optional';Pl='Do wyboru w oknie zgody ([x] zaznaczone z góry, możesz odznaczyć; [ ] niezaznaczone)';En='Your choice in the consent window ([x] ticked in advance, you can untick; [ ] unticked)'},
        @{Mode='skip';Pl='Zostaje bez zmian';En='Stays unchanged'},
        @{Mode='info';Pl='Uwagi';En='Notes'})) {
        # The consent window shows the optional items as check boxes instead.
        if ($ForConsent -and $group.Mode -eq 'optional') { continue }
        $rows=@($Plan.Items | Where-Object { [string]$_.Mode -eq $group.Mode })
        if (!$rows.Count) { continue }
        [void]$lines.Add('')
        [void]$lines.Add(('{0} ({1}):' -f $(if ($pl) { $group.Pl } else { $group.En }),$rows.Count))
        foreach ($row in $rows) {
            # AUDIT: B14-P2 - the reading shows which choices the consent window ticks in advance.
            $tick=if ($group.Mode -ne 'optional') { '' } elseif ($row.PSObject.Properties['Preselect'] -and $row.Preselect) { '[x] ' } else { '[ ] ' }
            [void]$lines.Add('• '+$tick+$(if ($pl) { [string]$row.Pl } else { [string]$row.En }))
        }
    }
    [void]$lines.Add('')
    [void]$lines.Add($(if ($pl) { 'Już zgodne, bez zmian: {0}.' -f $Plan.Unchanged } else { 'Already compliant, no change: {0}.' -f $Plan.Unchanged }))
    # AUDIT: P1-09 - the reading and the consent say that a restore point comes first and that System
    # Protection may be turned on for it; with System Restore off by policy they say why the tier is out.
    if (Test-Wtp20NeedsRestorePoint -Operation 'debloat' -Argument @{Tier=[string]$Plan.Tier;Persist=[bool]$Plan.Persist}) {
        $policy=Get-Wtp20RestorePointPolicy
        [void]$lines.Add('')
        if ($policy.DisableSR) {
            [void]$lines.Add($(if ($pl) { 'Organizacja wyłączyła Przywracanie systemu zasadą (DisableSR), więc punkt przywracania nie powstanie. Dlatego ten poziom jest tu niedostępny; bez punktu działa tylko Standard do restartu.' } else { 'Your organization turned off System Restore by policy (DisableSR), so no restore point can be made. That is why this tier is unavailable here; only Standard until restart works without one.' }))
        } else {
            [void]$lines.Add($(if ($pl) { 'Program spróbuje utworzyć punkt przywracania na dysku {0}. Przy limicie Windows zapyta o zgodę na użycie wcześniejszego punktu.' -f $policy.Drive } else { 'WinTunePro will try to create a restore point on drive {0}. If Windows limits creation, using a recent point requires approval.' -f $policy.Drive }))
            if ($policy.DisableConfig) {
                [void]$lines.Add($(if ($pl) { 'Zasada organizacji (DisableConfig) nie pozwala włączyć Ochrony systemu. Jeśli jest wyłączona, zmiana zatrzyma się przed startem.' } else { 'An organization policy (DisableConfig) does not allow turning System Protection on. If it is off, the change stops before it starts.' }))
            }
        }
    }
    return $lines.ToArray()
}

function Get-Wtp20DebloatScan {
    # AUDIT: P0-05 - the reading is the full plan the consent window shows.
    param([ValidateSet('standard','aggressive','maximum','ultra')][string]$Tier='standard',[bool]$Persist=$false,[ValidateSet('pl','en')][string]$Language='pl')
    if (!(Test-Wtp20DebloatDuration -Tier $Tier -Persist $Persist)) { $Persist=@((Get-Wtp20DebloatTierTable)[$Tier].Durations)[0] -eq 'persistent' }
    $plan=Get-Wtp20DebloatPlan -Tier $Tier -Persist $Persist -Language $Language
    $result=New-Wtp20Suite (Format-Wtp20DebloatPlanLines $plan 'pl') (Format-Wtp20DebloatPlanLines $plan 'en')
    $result | Add-Member -NotePropertyName Plan -NotePropertyValue $plan
    return $result
}

function Format-Wtp20DebloatCloseLines {
    # AUDIT: D-14 - result of the polite close, in both languages.
    param($Result)
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    [void]$pl.Add('Zamknięte: '+$(if (@($Result.Closed).Count) { @($Result.Closed) -join ', ' } else { 'brak' }))
    [void]$en.Add('Closed: '+$(if (@($Result.Closed).Count) { @($Result.Closed) -join ', ' } else { 'none' }))
    if (@($Result.Remaining).Count) {
        [void]$pl.Add('Nie zamknęły się w 10 s: '+(@($Result.Remaining) -join ', '))
        [void]$en.Add('Did not close in 10 s: '+(@($Result.Remaining) -join ', '))
    }
    if (@($Result.KeptForGame).Count) {
        [void]$pl.Add('Zostawione, bo działa gra ('+(@($Result.Games) -join ', ')+'): '+(@($Result.KeptForGame) -join ', '))
        [void]$en.Add('Kept open because a game is running ('+(@($Result.Games) -join ', ')+'): '+(@($Result.KeptForGame) -join ', '))
    }
    $view=New-Wtp20Suite $pl.ToArray() $en.ToArray()
    $view | Add-Member -NotePropertyName Close -NotePropertyValue $Result
    return $view
}
function Get-Wtp20DebloatJournalPath { Get-Wtp20StatePath 'suite\debloat-last.json' }
function Invoke-Wtp20DebloatRestore {
    param([string]$JournalPath,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    if (!$JournalPath) { $JournalPath=Get-Wtp20DebloatJournalPath }
    if (!(Test-Path -LiteralPath $JournalPath)) { throw 'debloat_journal_missing' }
    $old=Get-Content -LiteralPath $JournalPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($old.SchemaVersion -ne 'wtp20.debloat-journal/1' -or $old.Tier -notin @('standard','aggressive')) { throw 'invalid_debloat_journal' }
    $allowed=(Get-Wtp20DebloatTierTable)[$old.Tier].Services
    if (@($old.Stopped | Where-Object { $_ -notin $allowed }).Count) { throw 'invalid_debloat_journal' }
    $back=New-Object System.Collections.Generic.List[string]
    $failed=New-Object System.Collections.Generic.List[string]
    foreach ($name in @($old.Stopped)) {
        try {
            Start-Service -Name $name -ErrorAction Stop
            if ((Get-Service -Name $name -ErrorAction Stop).Status -ne 'Running') { throw 'service_restore_not_verified' }
            [void]$back.Add([string]$name)
        } catch { [void]$failed.Add([string]$name) }
    }
    $old.Open=$failed.Count -gt 0
    $old.Stopped=@($failed.ToArray())
    Write-Wtp20Json $JournalPath $old
    New-Wtp20Suite @(
        'Uruchomione ponownie: '+$(if ($back.Count) { $back -join ', ' } else { 'brak' })+'.',
        'Nie wróciły: '+$(if ($failed.Count) { $failed -join ', ' } else { 'brak' })+'.'
    ) @(
        'Started again: '+$(if ($back.Count) { $back -join ', ' } else { 'none' })+'.',
        'Did not return: '+$(if ($failed.Count) { $failed -join ', ' } else { 'none' })+'.'
    )
}

function Get-Wtp20PrivacyCatalog {
    @(
        @{Id='copilot';Pl='Copilot';En='Copilot';Path='HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot';Name='TurnOffWindowsCopilot';OnValue=1}
        @{Id='recall';Pl='Recall';En='Recall';Path='HKCU:\Software\Policies\Microsoft\Windows\WindowsAI';Name='DisableAIDataAnalysis';OnValue=1}
        @{Id='advertise';Pl='Identyfikator reklam';En='Advertising ID';Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo';Name='Enabled';OnValue=0}
        @{Id='telemetry';Pl='Telemetria';En='Telemetry';Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection';Name='AllowTelemetry';OnValue=0}
        @{Id='activity';Pl='Historia aktywności';En='Activity history';Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';Name='EnableActivityFeed';OnValue=0}
        @{Id='startsug';Pl='Sugestie w Start';En='Start suggestions';Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='SystemPaneSuggestionsEnabled';OnValue=0}
        @{Id='tips';Pl='Porady Windows';En='Windows tips';Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';Name='SoftLandingEnabled';OnValue=0}
        @{Id='edgeai';Pl='Pasek Edge';En='Edge bar';Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge';Name='HubsSidebarEnabled';OnValue=0}
    )
}
function Get-Wtp20WindowsEdition {
    # AUDIT: NF-06 - the edition decides what AllowTelemetry=0 really does.
    try { return [string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name EditionID -ErrorAction Stop).EditionID } catch { return '' }
}
function Test-Wtp20TelemetryOffHonored {
    # Diagnostic data level 0 (Security) exists only in Enterprise, Education, IoT Enterprise and
    # Server editions. Home and Pro (Pro Education and Pro for Workstations too) treat 0 as 1, Required.
    param([string]$Edition)
    return ($Edition -match '^(Enterprise|Education|IoTEnterprise|Server)')
}
function Get-Wtp20PrivacyState {
    # AUDIT: NF-06 - every switch with the value Windows holds now, plus what it really does on this
    # edition and build: AllowTelemetry=0 counts as Required on Home and Pro, and the Copilot policy
    # does not cover the Copilot app of Windows 11 24H2 (build 26100) and later.
    $edition=Get-Wtp20WindowsEdition
    $build=[Environment]::OSVersion.Version.Build
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    [void]$pl.Add('Defender zostaje. To te same przełączniki co Prywatność i AI w konsoli 19.')
    [void]$en.Add('Defender stays. These are the same switches as Privacy and AI in the v19 console.')
    foreach ($item in @(Get-Wtp20PrivacyCatalog)) {
        # AUDIT: A2-04 Z-06 - distinguish an unreadable registry value from a missing one.
        $current=$null
        $noAccess=$false
        $key=$null
        try {
            $hive=if ($item.Path -like 'HKLM:*') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
            $key=$hive.OpenSubKey($item.Path.Substring(6),$false)
            if ($key) { $current=$key.GetValue($item.Name,$null) }
        } catch { $noAccess=$true }
        finally { if ($key) { $key.Dispose() } }
        $pair='{0} = {1}' -f $item.Name,$current
        if ($noAccess) { $mark='brak dostępu'; $markEn='access unavailable' }
        elseif ($null -eq $current) { $mark='nieustawione (domyślne Windows)'; $markEn='not set (Windows default)' }
        elseif ([string]$current -eq [string]$item.OnValue) { $mark='ustawione ('+$pair+')'; $markEn='set ('+$pair+')' }
        else { $mark='inna wartość ('+$pair+')'; $markEn='another value ('+$pair+')' }
        [void]$pl.Add($item.Pl+' — '+$mark)
        [void]$en.Add($item.En+' — '+$markEn)
        if ($item.Id -eq 'telemetry' -and !(Test-Wtp20TelemetryOffHonored $edition)) {
            [void]$pl.Add(('    W edycji {0} wartość 0 działa jak 1 („Wymagane dane diagnostyczne”). Windows Home i Pro nie wyłączają diagnostyki całkowicie.' -f $(if ($edition) { $edition } else { '?' })))
            [void]$en.Add(('    In the {0} edition the value 0 works as 1 ("Required diagnostic data"). Windows Home and Pro do not turn diagnostics off completely.' -f $(if ($edition) { $edition } else { '?' })))
        }
        if ($item.Id -eq 'copilot' -and $build -ge 26100) {
            [void]$pl.Add(('    Na kompilacji {0} Copilot jest osobną aplikacją. Ta zasada jej nie obejmuje (Microsoft ją wycofał); aplikację usuniesz w Debloat (Appx).' -f $build))
            [void]$en.Add(('    On build {0} Copilot is a separate app. This policy does not cover it (Microsoft retired it); remove the app under Debloat (Appx).' -f $build))
        }
    }
    New-Wtp20Suite $pl.ToArray() $en.ToArray()
}
function Get-Wtp20FullSpec {
    $base=Get-Wtp20SpecSheet
    $board=Get-CimInstance Win32_BaseBoard -OperationTimeoutSec 5 -ErrorAction SilentlyContinue | Select-Object -First 1
    $modules=@(Get-CimInstance Win32_PhysicalMemory -OperationTimeoutSec 5 -ErrorAction SilentlyContinue)
    $nics=@(Get-CimInstance Win32_NetworkAdapter -Filter 'PhysicalAdapter=True' -OperationTimeoutSec 5 -ErrorAction SilentlyContinue | Where-Object { $_.NetConnectionID })
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    [void]$pl.Add('Komputer: '+$base.Computer)
    [void]$en.Add('Computer: '+$base.Computer)
    [void]$pl.Add('Procesor: '+$base.Cpu+' ('+$base.Cores+' rdzeni)')
    [void]$en.Add('Processor: '+$base.Cpu+' ('+$base.Cores+' cores)')
    [void]$pl.Add('Pamięć: '+$base.MemoryGB+' GB, moduły: '+$modules.Count)
    [void]$en.Add('Memory: '+$base.MemoryGB+' GB, modules: '+$modules.Count)
    [void]$pl.Add('System: '+$base.OS)
    [void]$en.Add('System: '+$base.OS)
    [void]$pl.Add('BIOS: '+$base.Bios)
    [void]$en.Add('BIOS: '+$base.Bios)
    if ($board) {
        [void]$pl.Add('Płyta: '+([string]$board.Manufacturer+' '+[string]$board.Product).Trim())
        [void]$en.Add('Board: '+([string]$board.Manufacturer+' '+[string]$board.Product).Trim())
    }
    foreach ($disk in @($base.Disks)) {
        [void]$pl.Add('Dysk '+$disk.Drive+': wolne '+$disk.FreeGB+' GB z '+$disk.SizeGB+' GB')
        [void]$en.Add('Disk '+$disk.Drive+': '+$disk.FreeGB+' GB free of '+$disk.SizeGB+' GB')
    }
    foreach ($gpu in @($base.Gpu)) {
        [void]$pl.Add('GPU: '+$gpu.Name+' '+$gpu.Driver)
        [void]$en.Add('GPU: '+$gpu.Name+' '+$gpu.Driver)
    }
    # AUDIT: P1-11c - every physical adapter with a connection name, not only the first six.
    foreach ($nic in @($nics | Sort-Object NetConnectionID)) {
        [void]$pl.Add('Sieć: '+[string]$nic.NetConnectionID+' — '+[string]$nic.Name)
        [void]$en.Add('Network: '+[string]$nic.NetConnectionID+' — '+[string]$nic.Name)
    }
    New-Wtp20Suite $pl.ToArray() $en.ToArray()
}
function Save-Wtp20FullSpec {
    param([ValidateSet('pl','en')][string]$Language='pl',[string]$OutputPath='')
    $script:Version=Get-Wtp20ReleaseVersion # AUDIT: P1-01c
    $script:BuildId='jaqoaes'
    $script:Author='jaqøæs'
    $script:RepoUrl='https://github.com/jaqaes/WinTunePro'
    $saved=Export-DeviceSpec -NoOpen -ReportLanguage $Language -OutputPath $OutputPath -StrictResult
    $text=Get-Content -LiteralPath $saved -Raw -Encoding UTF8 -ErrorAction Stop
    if (!$text) { throw 'empty_specification' }
    $result=New-Wtp20Suite @("Zapisano specyfikację: $saved",$text) @("Saved specification: $saved",$text)
    $result | Add-Member -NotePropertyName Path -NotePropertyValue $saved -PassThru
}

function Get-Wtp20BootReport {
    $channel='Microsoft-Windows-Diagnostics-Performance/Operational'
    try {
        $log=Get-WinEvent -ListLog $channel -ErrorAction Stop
        if (!$log.IsEnabled) { return (New-Wtp20Suite @('Dziennik rozruchu jest wyłączony.') @('The boot event log is disabled.')) }
        $lines=@(foreach ($event in @(Get-WinEvent -FilterHashtable @{LogName=$channel;Id=100} -MaxEvents 10 -ErrorAction Stop)) {
            $values=@{}
            foreach ($value in ([xml]$event.ToXml()).Event.EventData.Data) { $values[$value.Name]=$value.'#text' }
            if ($values['BootTime'] -match '^\d+$' -and $values['MainPathBootTime'] -match '^\d+$' -and
                $values['BootPostBootTime'] -match '^\d+$') {
                '{0:yyyy-MM-dd HH:mm} | {1:0.0} s | MainPath {2:0.0} s | PostBoot {3:0.0} s' -f $event.TimeCreated,
                    ([double]$values['BootTime']/1000),([double]$values['MainPathBootTime']/1000),([double]$values['BootPostBootTime']/1000)
            }
        })
        if (!$lines.Count) { throw 'Boot timing fields are missing or invalid.' }
        $delays=Get-Wtp20BootDelays -Channel $channel
        New-Wtp20Suite (@($lines)+@($delays.Pl)) (@($lines)+@($delays.En))
    } catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') {
            return (New-Wtp20Suite @('Brak zdarzeń rozruchu 100.') @('No boot event 100 was found.'))
        }
        New-Wtp20Suite @('Nie udało się odczytać czasu rozruchu.', $_.Exception.Message) @('Boot timing could not be read.', $_.Exception.Message)
    }
}

function Test-Wtp20BootLogReadable {
    # AUDIT: P1-11b D-08 - Windows lets only administrators read the boot performance log. False only
    # for a refused read; other errors are left to the report, which names them.
    try { [void](Get-WinEvent -ListLog 'Microsoft-Windows-Diagnostics-Performance/Operational' -ErrorAction Stop); return $true }
    catch {
        for ($problem=$_.Exception; $problem; $problem=$problem.InnerException) {
            if ($problem -is [UnauthorizedAccessException] -or $problem.HResult -eq -2147024891) { return $false }
        }
        return $true
    }
}

function Get-Wtp20BootDelays {
    # AUDIT: P1-11b - besides event 100 (how long the start took), events 101-110 name what slowed it:
    # programs, drivers, services, background work, devices and the session manager. Fields are read by
    # name from the event XML, so the Windows language does not matter.
    param([string]$Channel='Microsoft-Windows-Diagnostics-Performance/Operational',[int]$Days=30)
    $kinds=@{101=@('program','app');102=@('sterownik','driver');103=@('usługa','service');106=@('praca w tle','background work');109=@('urządzenie','device');110=@('menedżer sesji','session manager')}
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    [void]$pl.Add('')
    [void]$en.Add('')
    $events=@(try { Get-WinEvent -FilterHashtable @{LogName=$Channel;Id=@($kinds.Keys);StartTime=(Get-Date).AddDays(-$Days)} -MaxEvents 400 -ErrorAction Stop }
        catch { if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { throw } })
    if (!$events.Count) {
        [void]$pl.Add("Brak zdarzeń spowolnienia startu (101–110) z ostatnich $Days dni.")
        [void]$en.Add("No start-up slowdown events (101–110) in the last $Days days.")
        return [pscustomobject]@{Pl=$pl.ToArray();En=$en.ToArray()}
    }
    $groups=@{}
    foreach ($event in $events) {
        $values=@{}
        try { foreach ($value in @(([xml]$event.ToXml()).Event.EventData.Data)) { $values[[string]$value.Name]=[string]$value.InnerText } }
        catch { continue }
        $name=@(@($values['FriendlyName'],$values['Name'],$values['FileName']) | Where-Object { $_ }) | Select-Object -First 1
        if (!$name) { continue }
        $delay=0
        [void][int]::TryParse([string]$values['DegradationTime'],[ref]$delay)
        $key=[string]$event.Id+'|'+$name
        if (!$groups.ContainsKey($key)) { $groups[$key]=[pscustomobject]@{Id=[int]$event.Id;Name=[string]$name;Hits=0;Max=0} }
        $groups[$key].Hits++
        if ($delay -gt $groups[$key].Max) { $groups[$key].Max=$delay }
    }
    [void]$pl.Add("Co spowolniło start (zdarzenia 101–110, ostatnie $Days dni, od największego opóźnienia):")
    [void]$en.Add("What slowed the start (events 101–110, last $Days days, largest delay first):")
    foreach ($row in @($groups.Values | Sort-Object Max -Descending | Select-Object -First 15)) {
        [void]$pl.Add(('• {0} ({1}) | {2}× | +{3:0.0} s' -f $row.Name,$kinds[$row.Id][0],$row.Hits,($row.Max/1000)))
        [void]$en.Add(('• {0} ({1}) | {2}× | +{3:0.0} s' -f $row.Name,$kinds[$row.Id][1],$row.Hits,($row.Max/1000)))
    }
    [pscustomobject]@{Pl=$pl.ToArray();En=$en.ToArray()}
}

function Get-Wtp20OemPresets {
    # AUDIT: S7 - Hardware lists the services that drive the hardware: Fn keys (brightness, keyboard
    # backlight), performance and fan modes, battery charge limit. They are never ticked in advance and
    # carry a warning; only the add-ons (RGB, diagnostics, telemetry, app delivery) start ticked for
    # the detected maker. Services lists both, so the classic allowlist stays the same.
    @(
        @{Key='1';Vendor='ASUS';Match=@('ASUSTeK','ASUS');Services=@('ArmourySwAgent','AsusAppService','AsusCertService','ATKGFNEXSrv','ArmouryCrateService');Hardware=@('ArmourySwAgent','AsusAppService','ATKGFNEXSrv','ArmouryCrateService')}
        @{Key='2';Vendor='MSI';Match=@('Micro-Star','MSI');Services=@('MSI_Central_Service','MSI_Companion_Service','MSI Foundation Service','Micro Star SCM','MSI Sendevsvc','Mystic_Light_Service','LightKeeperService');Hardware=@('MSI_Central_Service','MSI_Companion_Service','MSI Foundation Service','Micro Star SCM','MSI Sendevsvc')}
        @{Key='3';Vendor='HP';Match=@('HP','Hewlett-Packard');Services=@('HPAppHelperCap','HPDiagsCap','HotKeyServiceUWP','HPNetworkCap','HPSysInfoCap','HPWMISvc');Hardware=@('HPAppHelperCap','HotKeyServiceUWP','HPWMISvc')}
        @{Key='4';Vendor='Dell';Match=@('Dell');Services=@('DellClientManagementService','Dell Digital Delivery Services','SupportAssistAgent');Hardware=@('DellClientManagementService')}
        @{Key='5';Vendor='Lenovo';Match=@('Lenovo');Services=@('ImControllerService','LenovoVantageService');Hardware=@('ImControllerService','LenovoVantageService')}
    )
}
function Get-Wtp20OemScan {
    $maker=''
    try { $cs=Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5 -ErrorAction Stop; $maker=([string]$cs.Manufacturer).Trim() } catch { $maker='' }
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    [void]$pl.Add('Producent: '+$(if ($maker) { $maker } else { 'nieodczytany' })+'. Sterowniki GPU, dźwięku i sieci nie są na tej liście.')
    [void]$en.Add('Maker: '+$(if ($maker) { $maker } else { 'not read' })+'. GPU, audio and network drivers are not on this list.')
    foreach ($preset in @(Get-Wtp20OemPresets)) {
        $hit=$false
        foreach ($token in @($preset.Match)) { if ($maker -like ('*'+$token+'*')) { $hit=$true } }
        $found=New-Object System.Collections.Generic.List[string]
        $foundEn=New-Object System.Collections.Generic.List[string]
        foreach ($name in @($preset.Services)) {
            if (!(Get-Service -Name $name -ErrorAction SilentlyContinue)) { continue }
            # AUDIT: S7 - the scan names the services that drive the hardware.
            $hardware=$name -in @($preset.Hardware)
            [void]$found.Add($(if ($hardware) { $name+' (steruje sprzętem: Fn, wentylatory, bateria)' } else { $name }))
            [void]$foundEn.Add($(if ($hardware) { $name+' (drives the hardware: Fn keys, fans, battery)' } else { $name }))
        }
        $mark=$(if ($hit) { 'wykryty' } else { 'nie ten producent' })
        $markEn=$(if ($hit) { 'detected' } else { 'not this maker' })
        $list=$(if ($found.Count) { $found -join ', ' } else { 'brak usług z listy' })
        $listEn=$(if ($foundEn.Count) { $foundEn -join ', ' } else { 'none of the listed services' })
        [void]$pl.Add($preset.Vendor+' — '+$mark+'. Usługi: '+$list+'.')
        [void]$en.Add($preset.Vendor+' — '+$markEn+'. Services: '+$listEn+'.')
    }
    New-Wtp20Suite $pl.ToArray() $en.ToArray()
}

function Get-Wtp20HardeningCatalog {
    # AUDIT: P0-04 D-09 - one list for the preview, the consent and the executor check. It mirrors
    # Invoke-HardeningApply in classic\System.ps1, the executor.
    param([ValidateSet('Recommended','Strict')][string]$Tier='Recommended')
    $all=@(
        @{Id='wdigest';Kind='registry';Tier='Recommended';Pl='WDigest bez haseł w pamięci';En='WDigest without reversible passwords';Path='HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest';Name='UseLogonCredential';OnValue=0}
        @{Id='autorun';Kind='registry';Tier='Recommended';Pl='AutoRun wyłączony';En='AutoRun off';Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer';Name='NoDriveTypeAutoRun';OnValue=255}
        @{Id='wsh';Kind='registry';Tier='Recommended';Pl='Windows Script Host wyłączony';En='Windows Script Host off';Path='HKLM:\SOFTWARE\Microsoft\Windows Script Host\Settings';Name='Enabled';OnValue=0}
        @{Id='llmnr';Kind='registry';Tier='Recommended';Pl='LLMNR wyłączony';En='LLMNR off';Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient';Name='EnableMulticast';OnValue=0}
        @{Id='scriptlog';Kind='registry';Tier='Recommended';Pl='Dziennik bloków PowerShell';En='PowerShell script block log';Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging';Name='EnableScriptBlockLogging';OnValue=1}
        @{Id='nla';Kind='registry';Tier='Recommended';Pl='RDP wymaga NLA';En='RDP requires NLA';Path='HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp';Name='UserAuthentication';OnValue=1}
        @{Id='guest';Kind='guest';Tier='Recommended';Pl='Konto Gość wyłączone, jeśli jest włączone';En='Guest account disabled if it is enabled';OnValue='disabled'}
        @{Id='smb1';Kind='smb1';Tier='Strict';Pl='SMBv1 wyłączony (stary NAS lub drukarka mogą zniknąć z sieci)';En='SMBv1 off (an old NAS or printer may disappear from the network)';OnValue='off'}
        @{Id='lsappl';Kind='registry';Tier='Strict';Pl='Ochrona LSA (RunAsPPL), działa po restarcie';En='LSA protection (RunAsPPL), active after a restart';Path='HKLM:\SYSTEM\CurrentControlSet\Control\Lsa';Name='RunAsPPL';OnValue=1}
        @{Id='smbsign';Kind='registry';Tier='Strict';Pl='Wymagane podpisywanie SMB po stronie klienta';En='SMB client signing required';Path='HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters';Name='RequireSecuritySignature';OnValue=1}
    )
    @($all | Where-Object { $Tier -eq 'Strict' -or $_.Tier -eq 'Recommended' })
}
function Get-Wtp20HardeningPlanHash {
    # AUDIT: P0-04 D-09 - bind the displayed state as well as the targets to the tier.
    param([ValidateSet('Recommended','Strict')][string]$Tier,$Known=@())
    $observations=@{}
    foreach ($row in @($Known | Where-Object { $_ })) {
        if ($observations.ContainsKey([string]$row.Id)) { throw 'hardening_plan_changed' }
        $observations[[string]$row.Id]=$row
    }
    $catalog=@(Get-Wtp20HardeningCatalog -Tier $Tier)
    if ($observations.Count -ne $catalog.Count) { throw 'hardening_plan_changed' }
    $items=@(foreach ($item in $catalog) {
        $row=$observations[$item.Id]
        if (!$row -or $row.State -notin @('set','current','absent','no-access')) { throw 'hardening_plan_changed' }
        [ordered]@{Id=$item.Id;Target=[string]$item.OnValue;State=[string]$row.State;Value=[string]$row.Value}
    })
    Get-Wtp20Digest ([ordered]@{Tier=$Tier.ToLowerInvariant();Items=$items} | ConvertTo-Json -Depth 5 -Compress)
}
function Get-Wtp20HardeningItemState {
    # AUDIT: P0-04 - four states: a value to change, already at the target, absent, no access.
    param($Item,[switch]$SkipSlow)
    switch ($Item.Kind) {
        'registry' {
            try {
                $key=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(($Item.Path -replace '^HKLM:\\',''),$false)
                if ($null -eq $key) { return @{State='absent';Value=$null} }
                try { $value=$key.GetValue($Item.Name,$null) } finally { $key.Dispose() }
                if ($null -eq $value) { return @{State='absent';Value=$null} }
                if ([string]$value -eq [string]$Item.OnValue) { return @{State='set';Value=$value} }
                return @{State='current';Value=$value}
            } catch { return @{State='no-access';Value=$null} }
        }
        'guest' {
            try { $guest=@(Get-LocalUser -ErrorAction Stop | Where-Object { $_.SID.Value -match '-501$' } | Select-Object -First 1) }
            catch { return @{State='no-access';Value=$null} }
            if (!$guest.Count) { return @{State='absent';Value=$null} }
            if (!$guest[0].Enabled) { return @{State='set';Value='disabled'} }
            return @{State='current';Value='enabled'}
        }
        'smb1' {
            if ($SkipSlow) { return @{State='no-access';Value=$null} }
            try { $config=Get-SmbServerConfiguration -ErrorAction Stop } catch { return @{State='no-access';Value=$null} }
            if (![bool]$config.EnableSMB1Protocol) { return @{State='set';Value='off'} }
            return @{State='current';Value='on'}
        }
    }
}
function Get-Wtp20HardeningState {
    param([ValidateSet('Recommended','Strict')][string]$Tier='Strict',[switch]$SkipSlow)
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    # AUDIT: P0-04 - the text says what really runs: Recommended also disables an enabled Guest
    # account; Strict also turns SMBv1 off and adds LSA protection and SMB signing.
    [void]$pl.Add('Zalecane: 6 wartości rejestru i wyłączenie konta Gość, jeśli jest włączone. Ścisłe dodatkowo: SMBv1 wyłączony, ochrona LSA (po restarcie) i wymagane podpisywanie SMB.')
    [void]$en.Add('Recommended: 6 registry values and disabling the Guest account if it is enabled. Strict also: SMBv1 off, LSA protection (after a restart) and required SMB signing.')
    $known=[Collections.Generic.List[object]]::new()
    foreach ($item in @(Get-Wtp20HardeningCatalog -Tier $Tier)) {
        $state=Get-Wtp20HardeningItemState $item -SkipSlow:$SkipSlow
        $known.Add([pscustomobject]@{Id=$item.Id;State=$state.State;Value=$state.Value})
        $mark=if ($item.Tier -eq 'Strict') { ' [Strict]' } else { '' }
        switch ($state.State) {
            'set' { $textPl='już ustawione — bez zmiany'; $textEn='already set — no change' }
            'absent' {
                if ($item.Kind -eq 'guest') { $textPl='brak konta Gość — bez zmiany'; $textEn='no Guest account — no change' }
                else { $textPl=('brak wartości → zostanie ustawione {0}' -f $item.OnValue); $textEn=('no value → will be set to {0}' -f $item.OnValue) }
            }
            'current' { $textPl=('teraz {0} → po zmianie {1}' -f $state.Value,$item.OnValue); $textEn=('now {0} → after {1}' -f $state.Value,$item.OnValue) }
            default { $textPl='brak dostępu do odczytu; stan sprawdzi proces administratora'; $textEn='cannot be read here; the administrator process checks it' }
        }
        if ($item.Kind -eq 'registry' -and $item.Path -like 'HKLM:\SOFTWARE\Policies\*' -and $state.State -eq 'current') {
            $textPl='istniejąca zasada systemowa — wymaga sprawdzenia przez administratora'
            $textEn='an existing machine policy must be checked by the administrator'
        }
        [void]$pl.Add($item.Pl+$mark+' — '+$textPl)
        [void]$en.Add($item.En+$mark+' — '+$textEn)
    }
    $result=New-Wtp20Suite $pl.ToArray() $en.ToArray()
    $result | Add-Member -NotePropertyName Known -NotePropertyValue $known.ToArray()
    $result
}
function Get-Wtp20SysprepReadiness {
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    [void]$pl.Add('Tylko odczyt. sysprep.exe nie jest uruchamiany.')
    [void]$en.Add('Read only. sysprep.exe is not started.')
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
        [void]$pl.Add('Jest znacznik restartu CBS.')
        [void]$en.Add('A CBS restart marker is present.')
    }
    $log=Join-Path $env:SystemRoot 'System32\Sysprep\Panther\setupact.log'
    if (Test-Path -LiteralPath $log) {
        [void]$pl.Add('Jest starszy log sysprep: '+$log)
        [void]$en.Add('An older sysprep log exists: '+$log)
    }
    $wu=Get-Service -Name wuauserv -ErrorAction SilentlyContinue
    if ($wu -and [string]$wu.Status -eq 'Running') {
        [void]$pl.Add('Usługa Windows Update działa.')
        [void]$en.Add('The Windows Update service is running.')
    }
    try {
        $drive=Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':')) -ErrorAction Stop
        if ($drive.Free -lt 10GB) {
            [void]$pl.Add('Na dysku systemowym jest mniej niż 10 GB.')
            [void]$en.Add('The system drive has less than 10 GB free.')
        }
    } catch {}
    if ($pl.Count -eq 1) {
        [void]$pl.Add('Nie widać przeszkód z tej listy.')
        [void]$en.Add('None of these blockers are visible.')
    }
    New-Wtp20Suite $pl.ToArray() $en.ToArray()
}

function Get-Wtp20DownloadsFolder {
    # AUDIT: Z-12 - .NET Framework has no SpecialFolder for Downloads; its real place (moved, or in
    # OneDrive) is the known-folder entry in User Shell Folders.
    $id='{374DE290-123F-4565-9164-39C4925E467B}'
    try {
        $raw=[string](Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -Name $id -ErrorAction Stop).$id
        if ($raw) { return [Environment]::ExpandEnvironmentVariables($raw) }
    } catch { $null=$_ }
    return (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads')
}

function Get-Wtp20BackupPreview {
    $folders=@(
        @{Pl='Pulpit';En='Desktop';Path=[Environment]::GetFolderPath('Desktop')}
        @{Pl='Dokumenty';En='Documents';Path=[Environment]::GetFolderPath('MyDocuments')}
        @{Pl='Obrazy';En='Pictures';Path=[Environment]::GetFolderPath('MyPictures')}
        @{Pl='Pobrane';En='Downloads';Path=(Get-Wtp20DownloadsFolder)}
        @{Pl='Ulubione';En='Favorites';Path=[Environment]::GetFolderPath('Favorites')}
    )
    $pl=New-Object System.Collections.Generic.List[string]
    $en=New-Object System.Collections.Generic.List[string]
    [void]$pl.Add('To lista z kopii konsoli 19. Kopiowanie startuje dopiero po wyborze folderu docelowego.')
    [void]$en.Add('This is the list from the v19 console backup. Copying starts only after you pick a destination folder.')
    foreach ($folder in $folders) {
        $exists=Test-Path -LiteralPath $folder.Path
        [void]$pl.Add($folder.Pl+': '+$folder.Path+' — '+$(if ($exists) { 'jest' } else { 'brak' }))
        [void]$en.Add($folder.En+': '+$folder.Path+' — '+$(if ($exists) { 'present' } else { 'missing' }))
    }
    New-Wtp20Suite $pl.ToArray() $en.ToArray()
}
function Get-Wtp20BackupReviewNote($Plan,[string]$Language) {
    # AUDIT: A03 - before consent an older backup without the SHA-256 file list is named as unverified.
    if ($Plan.PSObject.Properties['Verified'] -and !$Plan.Verified) {
        if ($Language -eq 'pl') { 'Kopia niezweryfikowana: starsza kopia nie ma wykazu sum SHA-256, więc po odtworzeniu sprawdzone zostaną tylko nazwy i rozmiary plików.' }
        else { 'Unverified backup: an older backup has no SHA-256 file list, so after the restore only file names and sizes are checked.' }
    }
}
function Invoke-Wtp20UserBackup {
    param([string]$Destination,[switch]$Restore,[object[]]$ExpectedPlan,[ValidateSet('pl','en')][string]$Language='pl')
    $DryRun=$false
    $script:UILang=$Language
    if ($Restore) {
        $result=Invoke-UserDataRestore -Source $Destination -Confirmation 'RESTORE USER FILES' -ExpectedPlan $ExpectedPlan -PassThru
        $folders=@($result.Folders | ForEach-Object { $_.Name+' | '+$_.ExitCode })
        if ($result.Status -eq 'Complete') {
            # AUDIT: A03 - an older backup without the SHA-256 file list is restored as unverified (names and sizes only).
            if ($result.PSObject.Properties['Verified'] -and !$result.Verified) {
                return (New-Wtp20Suite (@('Przywrócono bez pełnej kontroli (kopia niezweryfikowana): starsza kopia nie ma wykazu sum SHA-256, więc sprawdzono tylko nazwy i rozmiary plików. Źródło: '+$result.Source)+$folders) (@('Restored without a full check (unverified backup): an older backup has no SHA-256 file list, so only file names and sizes were checked. Source: '+$result.Source)+$folders))
            }
            return (New-Wtp20Suite (@('Przywrócono: '+$result.Source)+$folders) (@('Restored: '+$result.Source)+$folders))
        }
        # AUDIT: A03 - an incomplete restore says how many backup files are not in the profile and names the first ones.
        if ($result.Status -eq 'Incomplete') {
            $first=@($result.Missing | Select-Object -First 5) -join ', '
            return (New-Wtp20Suite (@(('Przywrócenie niepełne. Plików z kopii brakujących w profilu po kopiowaniu: {0} (np. {1}). Skopiuj je ręcznie z {2}.' -f @($result.Missing).Count,$first,$result.Source))+$folders) (@(('Incomplete restore. Backup files missing from the profile after copying: {0} (e.g. {1}). Copy them by hand from {2}.' -f @($result.Missing).Count,$first,$result.Source))+$folders))
        }
        $pl=if ($result.Partial) { 'Przywrócenie częściowe. Sprawdź ukończone foldery.' } else { 'Przywracanie przerwano przed kopiowaniem.' }
        $en=if ($result.Partial) { 'Partial restore. Check the completed folders.' } else { 'Restore stopped before copying.' }
        return (New-Wtp20Suite (@($pl,$result.Error)+$folders) (@($en,$result.Error)+$folders))
    }
    $result=Invoke-UserDataBackup -Destination $Destination -PassThru
    if (!$result -or $result.Status -ne 'Complete') { throw 'user_backup_incomplete' }
    # AUDIT: A2-08 - per folder the copied files and the skipped links; the full list is in backup_manifest.json.
    $lines=@(,@('backupSaved',[string]$result.Target))+@(@($result.Folders) | ForEach-Object { ,@('backupFolderLine',[string]$_.Name,[int]$_.Files,[int]$_.SkippedLinks) })
    $skippedTotal=(@($result.Folders) | ForEach-Object { [int]$_.SkippedLinks } | Measure-Object -Sum).Sum
    if ($skippedTotal) { $lines+=@(,@('backupSkippedNote',(Join-Path ([string]$result.Target) 'backup_manifest.json'))) }
    New-Wtp20SuiteText $lines
}

# AUDIT: MIG-11 - the suite functions continue in Suite.Tools.ps1 (parts of up to 800 lines),
# dot-sourced into the same module scope.
. (Join-Path $PSScriptRoot 'Suite.Tools.ps1')
