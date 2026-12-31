# Profile catalog, live score notes, specification and guarded v18 profile calls.
# Loaded inside Engine.psm1.

function Get-Wtp20ProfileCatalog {
    @(
        @{Id='safe';Risk='low';Pl='Bezpieczny';En='Safe';PlBody='Podstawy o niskim ryzyku i pełnym cofnięciu.';EnBody='Low-risk basics with full rollback.'}
        @{Id='balanced';Risk='low';Pl='Zrównoważony';En='Balanced';PlBody='Codzienne zmiany bez agresywnego debloatu.';EnBody='Everyday changes without aggressive debloat.'}
        @{Id='gaming';Risk='medium';Pl='Gaming';En='Gaming';PlBody='Niższe opóźnienia. Usługi Xbox zostają.';EnBody='Lower latency. Xbox services stay.'}
        @{Id='performance';Risk='medium';Pl='Wydajność';En='Performance';PlBody='Mniej usług i zadań w tle.';EnBody='Fewer background services and tasks.'}
        @{Id='workstation';Risk='low';Pl='Stacja robocza';En='Workstation';PlBody='Stabilna praca, bez profilu gracza.';EnBody='Stable work, without the gaming profile.'}
        @{Id='low-end';Risk='low';Pl='Słabszy PC';En='Modest PC';PlBody='Ten sam bezpieczny zestaw co przy małej pamięci.';EnBody='The same safe set used for low memory.'}
        @{Id='laptop';Risk='low';Pl='Laptop';En='Laptop';PlBody='Codzienny laptop, bez maksimum wydajności.';EnBody='Everyday laptop, without maximum performance.'}
        @{Id='laptop-gaming-safe';Risk='medium';Pl='Laptop gaming';En='Laptop gaming';PlBody='Gry na laptopie bez usuwania Appx.';EnBody='Laptop gaming without Appx removal.'}
        @{Id='gaming-laptop';Risk='high';Pl='Laptop max';En='Laptop max';PlBody='Pełniejszy zestaw gracza na laptopie.';EnBody='A fuller gaming set for a laptop.'}
        @{Id='office-laptop';Risk='low';Pl='Biuro';En='Office';PlBody='Zestaw jak przy zwykłym laptopie.';EnBody='The same set as the everyday laptop.'}
        @{Id='low-ram';Risk='low';Pl='Mało RAM';En='Low RAM';PlBody='Oszczędny zestaw przy małej pamięci.';EnBody='A lighter set when memory is small.'}
        @{Id='battery-saver';Risk='low';Pl='Bateria';En='Battery';PlBody='Dłuższa praca na baterii.';EnBody='Longer runtime on battery.'}
        @{Id='snappy';Risk='medium';Pl='Reakcja';En='Snappy';PlBody='Krótsza reakcja interfejsu.';EnBody='Shorter interface response.'}
        @{Id='maximum';Risk='high';Pl='Maksimum';En='Maximum';PlBody='Agresywny zestaw i plan Wysoka wydajność.';EnBody='Aggressive set and the High performance plan.'}
        @{Id='ultra-performance';Risk='high';Pl='Ultra wydajność';En='Ultra performance';PlBody='Najmocniejszy zestaw odwracalny. Cieplejszy sprzęt.';EnBody='Strongest reversible set. The PC runs warmer.'}
        @{Id='privacy';Risk='medium';Pl='Prywatność';En='Privacy';PlBody='Mniej identyfikatorów i sugestii. Defender zostaje.';EnBody='Fewer identifiers and suggestions. Defender stays.'}
        @{Id='auto-safe';Risk='low';Pl='Auto bezpieczne';En='Auto safe';PlBody='Dobór zachowawczy, bez pytań o DNS i eksperymenty.';EnBody='Conservative automatic choice, without DNS or experimental questions.'}
        @{Id='auto-full';Risk='high';Pl='Auto pełne';En='Auto full';PlBody='Pełny zestaw maksimum bez dodatkowych pytań.';EnBody='The full maximum set without extra questions.'}
        @{Id='ultra-debloat';Risk='high';Pl='Debloat';En='Debloat';PlBody='Usuwanie Appx. Cofnięcie bywa częściowe. Tylko podgląd i własna decyzja.';EnBody='Appx removal. Rollback can be partial. Preview and your own decision only.'}
        # AUDIT: A2-02 - the two v18 planning profiles of WinTunePro 19 (v18-extreme-preview.ps1): a plan to read,
        # never executed (Get-Wtp20PreviewOnlyProfiles; the v19 publication gate forbade applying them too).
        @{Id='comprehensive';Risk='high';Pl='Comprehensive (podgląd)';En='Comprehensive (preview)';PlBody='Najszerszy plan v18 do przeczytania. Nie jest wykonywany.';EnBody='The broadest v18 plan, to read. It is not executed.'}
        @{Id='extreme-lab';Risk='high';Pl='Extreme lab (podgląd)';En='Extreme lab (preview)';PlBody='Plan eksperymentalny na maszynę testową. Tylko do przeczytania.';EnBody='An experimental plan for a test machine. To read only.'}
    )
}

function Get-Wtp20PreviewOnlyProfiles { @('ultra-debloat','comprehensive','extreme-lab') }

function Get-Wtp20Profile {
    param([Parameter(Mandatory=$true)][string]$Id)
    $row = @(Get-Wtp20ProfileCatalog | Where-Object { $_.Id -eq $Id })
    if ($row.Count -ne 1) { throw 'unknown_profile' }
    return $row[0]
}

function Select-Wtp20SmartProfile {
    # AUDIT: SC-06 - the goal the user picks plus detected hardware decide. The process count no
    # longer does: it describes the moment, not the computer.
    param([Parameter(Mandatory=$true)]$Analysis,[ValidateSet('auto','gaming','work','quiet')][string]$Goal='auto')
    if ($Analysis.SchemaVersion -ne 'wtp20.analysis/1') { throw 'unsupported_schema' }
    $seen = @{}
    foreach ($row in @($Analysis.Measurements)) {
        $id = [string]$row.Id
        if (!$id -or $seen.ContainsKey($id)) { throw 'duplicate_evidence' }
        $seen[$id] = $row
    }
    $battery = $seen['battery']
    $memory = $seen['memory']
    $restart = $seen['restart']
    $hardware = $seen['hardware']
    $hw = if ($hardware -and $hardware.Status -eq 'measured') { $hardware.Value } else { $null }
    $hasBattery = $battery -and $battery.Status -eq 'measured' -and $battery.Value -ne 'absent'
    $isLaptop = $hasBattery -or ($null -ne $hw -and [bool]$hw.IsLaptop)
    $discrete = $null -ne $hw -and [bool]$hw.DiscreteGpu
    $memoryGb = $null
    if ($memory -and $memory.Status -eq 'measured' -and $null -ne $memory.Value) { $memoryGb = [double]$memory.Value }
    $reasons = New-Object System.Collections.Generic.List[object]
    $profile = 'balanced'
    if ($hasBattery -and (Test-Wtp20Discharging $battery.Value) -and $Goal -ne 'gaming') {
        $profile = 'battery-saver'
        [void]$reasons.Add([pscustomobject]@{Pl='Laptop pracuje na baterii.';En='The laptop is on battery.'})
    } elseif ($null -ne $memoryGb -and $memoryGb -lt 8) {
        $profile = 'low-ram'
        [void]$reasons.Add([pscustomobject]@{Pl='Pamięć jest poniżej 8 GB, więc zestaw jest lżejszy przy każdym celu.';En='Memory is below 8 GB, so the set is lighter for every goal.'})
    } elseif ($Goal -eq 'gaming') {
        $profile = if ($isLaptop) { 'laptop-gaming-safe' } else { 'gaming' }
        [void]$reasons.Add([pscustomobject]@{Pl='Wybrany cel: gry.';En='Chosen goal: games.'})
        if (!$discrete) { [void]$reasons.Add([pscustomobject]@{Pl='Nie wykryto osobnej karty graficznej; zysk w grach może być mały.';En='No separate graphics card was found; the gain in games may be small.'}) }
    } elseif ($Goal -eq 'work') {
        $profile = if ($isLaptop) { 'office-laptop' } else { 'workstation' }
        [void]$reasons.Add([pscustomobject]@{Pl='Wybrany cel: praca.';En='Chosen goal: work.'})
    } elseif ($Goal -eq 'quiet') {
        $profile = if ($isLaptop) { 'battery-saver' } else { 'balanced' }
        [void]$reasons.Add([pscustomobject]@{Pl='Wybrany cel: cisza i dłuższa praca na baterii.';En='Chosen goal: quiet and longer battery life.'})
    } elseif ($isLaptop) {
        $profile = 'laptop'
        [void]$reasons.Add([pscustomobject]@{Pl='Wykryto laptopa (obudowa albo bateria).';En='A laptop was detected (chassis or battery).'})
    } else {
        [void]$reasons.Add([pscustomobject]@{Pl='Komputer stacjonarny bez wybranego celu: zestaw zrównoważony. Wybierz cel, aby dobrać mocniejszy profil.';En='Desktop without a chosen goal: the balanced set. Pick a goal for a stronger profile.'})
    }
    if ($restart -and $restart.Status -eq 'measured' -and [bool]$restart.Value) {
        [void]$reasons.Add([pscustomobject]@{Pl='Jest znacznik restartu. Debloat i naprawy powinny poczekać.';En='A restart marker is present. Debloat and repairs should wait.'})
    }
    $power = $null
    try { $power = New-Wtp20Plan -Analysis $Analysis -Tier Balanced } catch { $power = $null }
    [pscustomobject]@{
        SchemaVersion='wtp20.smart-profile/1'
        AnalysisId=[string]$Analysis.Id
        Goal=$Goal
        Profile=$profile
        Reasons=@($reasons.ToArray())
        PowerPlan=$power
        Source='smart'
    }
}

function Get-Wtp20SpecSheet {
    $os = Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 5
    $cs = Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5
    $cpu = Get-CimInstance Win32_Processor -OperationTimeoutSec 5 | Select-Object -First 1
    $bios = Get-CimInstance Win32_BIOS -OperationTimeoutSec 5 | Select-Object -First 1
    $disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -OperationTimeoutSec 5 | ForEach-Object {
        [pscustomobject]@{
            Drive=$_.DeviceID
            FreeGB=$(if ($_.Size) { [math]::Round($_.FreeSpace/1GB,1) })
            SizeGB=$(if ($_.Size) { [math]::Round($_.Size/1GB,1) })
        }
    })
    $gpus = @(Get-CimInstance Win32_VideoController -OperationTimeoutSec 5 | Where-Object { $_.Name } | ForEach-Object {
        [pscustomobject]@{Name=[string]$_.Name;Driver=[string]$_.DriverVersion}
    })
    [pscustomobject]@{
        SchemaVersion='wtp20.spec/1'
        Computer=([string]$cs.Manufacturer+' '+[string]$cs.Model).Trim()
        Cpu=[string]$cpu.Name
        Cores=[int]$cpu.NumberOfCores
        MemoryGB=[math]::Round($cs.TotalPhysicalMemory/1GB,1)
        OS=([string]$os.Caption+' '+[string]$os.BuildNumber)
        Bios=[string]$bios.SMBIOSBIOSVersion
        Disks=$disks
        Gpu=$gpus
    }
}

function Get-Wtp20DebloatCatalog {
    $path = Join-Path $script:projectRoot 'data\v18\actions\appx.json'
    $raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    @($raw.actions | ForEach-Object {
        [pscustomobject]@{
            Id=[string]$_.id
            Risk=[string]$_.risk
            Package=[string]$_.targets[0].packageName
            TitlePl=[string]$_.title.pl
            TitleEn=[string]$_.title.en
            TextPl=[string]$_.userText.pl
            TextEn=[string]$_.userText.en
        }
    })
}

function Get-Wtp20ProjectRoot { return $PSScriptRoot } # AUDIT: MIG-08 - the folder that holds data\v18


. (Join-Path $PSScriptRoot 'shared\ProfileChoices.ps1')

function Format-Wtp20PlanValue($Value) {
    if ($null -eq $Value) { return '—' }
    if ($Value -is [byte[]]) { return (-join ($Value | ForEach-Object { $_.ToString('X2') })) }
    if ($Value -is [Array]) { return (@($Value | ForEach-Object { [string]$_ }) -join ',') }
    return [string]$Value
}

function Format-Wtp20PlanState {
    # AUDIT: F-05 - one short text per action: the value read now, or (-Desired) the value it sets.
    # Only stable fields are used (start type, task enabled, value), so a service that merely
    # starts or stops between the preview and the apply does not count as a changed system.
    # -States formats states saved earlier (for example BeforeState from a journal) instead of reading.
    param([Parameter(Mandatory=$true)]$Action,[ValidateSet('pl','en')][string]$Language='pl',[switch]$Desired,[object[]]$States)
    $words=if ($Language -eq 'pl') {
        @{Automatic='Automatyczny';Manual='Ręczny';Disabled='Wyłączony';Boot='Rozruch';System='System';Enabled='Włączone'
            TaskDisabled='Wyłączone';Stopped='Zatrzymana';Delayed='opóźniony';Dhcp='DHCP'}
    } else {
        @{Automatic='Automatic';Manual='Manual';Disabled='Disabled';Boot='Boot';System='System';Enabled='Enabled'
            TaskDisabled='Disabled';Stopped='Stopped';Delayed='delayed';Dhcp='DHCP'}
    }
    $word={ param($Text) if ($Text -and $words.ContainsKey([string]$Text)) { $words[[string]$Text] } elseif ($Text) { [string]$Text } else { '—' } }
    $type=([string]$Action.type).ToLowerInvariant()
    if ($PSBoundParameters.ContainsKey('States')) { $states=@($States) }
    else {
        try { $states=if ($Desired) { @(Get-Wtp18DesiredState -Action $Action) } else { @(Get-Wtp18ActionState -Action $Action) } }
        catch { return '?' }
    }
    $parts=@(foreach ($s in $states) {
        if (!$s -or ($s.PSObject.Properties['Error'] -and $s.Error)) { '?'; continue }
        switch ($type) {
            'registry' {
                if ($Desired) { '{0}={1}' -f $s.Name,(Format-Wtp20PlanValue $s.Desired) }
                elseif (!$s.Exists) { '{0}=—' -f $s.Name }
                else { '{0}={1}' -f $s.Name,(Format-Wtp20PlanValue $s.Value) }
            }
            'service' {
                if ($Desired) {
                    $bits=@((& $word $s.DesiredStartType))
                    if ($s.DesiredStatus -eq 'Stopped') { $bits+=(& $word 'Stopped') }
                    '{0}: {1}' -f $s.Name,($bits -join ', ')
                } elseif (!$s.Exists) { '{0}: —' -f $s.Name }
                else {
                    $start=& $word $s.StartupType
                    if ([string]$s.StartupType -eq 'Automatic' -and $s.DelayedAutoStartValue -eq 1) { $start+=' ('+$words.Delayed+')' }
                    '{0}: {1}' -f $s.Name,$start
                }
            }
            'scheduledtask' {
                if ($Desired) { '{0}: {1}' -f $s.TaskName,$(if ($s.DesiredState -eq 'Disabled') { $words.TaskDisabled } else { & $word $s.DesiredState }) }
                elseif (!$s.Exists) { '{0}: —' -f $s.TaskName }
                else { '{0}: {1}' -f $s.TaskName,$(if ($s.Enabled) { $words.Enabled } else { $words.TaskDisabled }) }
            }
            'dns' {
                if ($Desired) { @($s.ServerAddresses | ForEach-Object { [string]$_ }) -join ', ' }
                else {
                    @(foreach ($adapter in @($s.Adapters)) {
                        $list=@(@($adapter.IPv4)+@($adapter.IPv6) | Where-Object { $_ })
                        '{0}: {1}' -f $adapter.Name,$(if ($list.Count) { $list -join ', ' } else { $words.Dhcp })
                    }) -join '; '
                }
            }
            'power' { if ($Desired) { [string]$s.Scheme } elseif ($s.Name) { [string]$s.Name } else { [string]$s.ActiveGuid } }
            default { '?' }
        }
    })
    if (!$parts.Count) { return '—' }
    return ($parts -join '; ')
}

function Get-Wtp20ProfilePlanHash {
    # AUDIT: F-05 D-09 - SHA-256 of exactly what the user approved: the profile, the power plan at
    # review and, per ticked action, its plan key, the value read then and the value it will set.
    # Ordinal sorting keeps the digest the same in the window and in the elevated process.
    param([Parameter(Mandatory=$true)]$Review,[string[]]$SelectedId=@())
    $rows=New-Object System.Collections.Generic.List[string]
    foreach ($item in @($Review.Items)) {
        if ([string]$item.Id -notin $SelectedId) { continue }
        [void]$rows.Add(([string]$item.Key)+"`t"+([string]$item.Current)+"`t"+([string]$item.Target))
    }
    $sorted=$rows.ToArray()
    [Array]::Sort($sorted,[StringComparer]::Ordinal)
    $text=([string]$Review.Profile).ToLowerInvariant()+"`n"+[string]$Review.PowerAtReview+"`n"+($sorted -join "`n")
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return (-join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text)) | ForEach-Object { $_.ToString('X2') })) }
    finally { $sha.Dispose() }
}

function Format-Wtp20PlanRow {
    # AUDIT: F-05 - the preview row: action, current value, new value, risk, restart, rollback.
    param([Parameter(Mandatory=$true)]$Item,[ValidateSet('pl','en')][string]$Language='pl')
    $l=if ($Language -eq 'pl') {
        @{Now='teraz';New='ustawi';Risk='ryzyko';low='niskie';medium='średnie';high='wysokie';Restart='wymaga restartu'
            NoRestart='bez restartu';full='pełne cofanie';partial='częściowe cofanie';none='bez cofania'}
    } else {
        @{Now='now';New='sets';Risk='risk';low='low';medium='medium';high='high';Restart='restart needed'
            NoRestart='no restart';full='full rollback';partial='partial rollback';none='no rollback'}
    }
    $risk=[string]$Item.Risk
    $riskText=if ($l.ContainsKey($risk)) { $l[$risk] } else { $risk }
    $rollback=[string]$Item.Rollback
    $rollbackText=if ($l.ContainsKey($rollback)) { $l[$rollback] } else { $rollback }
    '{0} [{1}]{7}  {2}: {3}  →  {4}: {5}{7}  {6}' -f $Item.Title,$Item.Id,$l.Now,$Item.Current,$l.New,$Item.Target,
        (@(('{0}: {1}' -f $l.Risk,$riskText),$(if ($Item.Restart) { $l.Restart } else { $l.NoRestart }),$rollbackText,$Item.Reason) -join ' · '),
        [Environment]::NewLine
}

function Invoke-Wtp20ProfilePreview {
    param(
        [Parameter(Mandatory=$true)][string]$Profile,
        [ValidateSet('pl','en')][string]$Language='pl',
        [ValidateSet('Keep','Google','Cloudflare','Quad9')][string]$DnsMode='Keep',
        [ValidateSet('Keep','Manual')][string]$SearchIndexingMode='Keep',
        [string[]]$ExtraActionId=@()
    )
    Get-Wtp20Profile $Profile | Out-Null
    Import-Wtp20Component Engine.V18
    Set-Wtp18UiLanguage -Language $Language | Out-Null
    $root=Get-Wtp20ProjectRoot
    $choices=Get-WtpSharedProfileChoices -ProjectRoot $root -Lookup $Profile -DnsMode $DnsMode -SearchIndexingMode $SearchIndexingMode -AllowCatalogOnly
    # AUDIT: F-02 - re-applying drifted settings: the named catalog actions join the plan even when the profile skips them.
    $extra=@($ExtraActionId | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() })
    $preview=Invoke-Wtp18Preview -ProjectRoot $root -ProfileName $Profile -ForceIncludeActionId (@($choices.Include.ToArray())+$extra) -ForceExcludeActionId @($choices.Exclude.ToArray() | Where-Object { $_ -notin $extra })
    $plan=Read-Wtp18Json -Path $preview.Plan
    $rec=Read-Wtp18Json -Path $preview.RecommendedFix
    $titles=@{}
    $recommendations=@{}
    foreach ($action in @(Import-Wtp18Actions -ProjectRoot $root)) { $titles[[string]$action.id]=$action }
    foreach ($r in @($rec.Items)) { $recommendations[[string]$r.ActionId]=$r }
    $items=@(foreach ($item in @($plan.Items)) {
        $id=[string]$item.ActionId
        $action=$titles[$id]
        $r=$recommendations[$id]
        $decision=if ($r) { [string]$r.Decision } else { '' }
        $reasonKey=if ($item.Status -eq 'Planned' -and $r -and $r.ReasonKey) { [string]$r.ReasonKey } else { [string]$item.Reason }
        $reason=Get-Wtp18ReasonText -Reason $reasonKey -Language $Language
        if ($reason -ceq $reasonKey -and $r -and $item.Status -eq 'Planned') { $reason=[string]$r.Reason }
        if ($Language -eq 'pl' -and $reason -eq 'excluded by explicit user choice') { $reason='Wykluczono zgodnie z wyborem użytkownika.' }
        $title=if ($action -and $action.PSObject.Properties['title'] -and $action.title.PSObject.Properties[$Language]) {
            [string]$action.title.$Language
        } else { $id }
        $needsConsent=($item.RequiresConsent -or $decision -eq 'NeedsConsent')
        $eligible=($item.Status -eq 'Planned' -and $decision -in @('Recommended','NeedsConsent') -and
            $item.Type -in @('registry','service','scheduledtask','dns','power'))
        # AUDIT: F-05 - a missing risk counts as medium; current and new values only for what can run.
        $risk=if ([string]$item.Risk) { [string]$item.Risk } else { 'medium' }
        $restart=[bool]($action -and (($action.PSObject.Properties['requiresRestart'] -and $action.requiresRestart) -or
            ($action.PSObject.Properties['rebootRequired'] -and $action.rebootRequired)))
        $current=''
        $target=''
        if ($eligible -and $action) {
            $current=Format-Wtp20PlanState -Action $action -Language $Language
            $target=Format-Wtp20PlanState -Action $action -Language $Language -Desired
        }
        [pscustomobject]@{Id=$id;Title=$title;Status=$item.Status;Decision=$decision;Reason=$reason;Risk=$risk
            Current=$current;Target=$target;Restart=$restart
            Rollback=$item.Rollback;RequiresConsent=$needsConsent;Eligible=$eligible
            Selected=($eligible -and (!$needsConsent -or $id -in $choices.Approved))
            Key=(@($id,$item.Status,$decision,$item.Risk,$item.Rollback,[bool]$item.RequiresConsent) -join '|')}
    })
    $labels=if ($Language -eq 'pl') {
        @{Planned='W planie';Skipped='Pominięto';Blocked='Zablokowano';Invalid='Błąd danych';Recommended='Zalecane'
            NeedsConsent='Wymaga zgody';Deferred='Odroczone';NotRecommended='Niezalecane';low='niskie ryzyko'
            medium='średnie ryzyko';high='wysokie ryzyko';full='pełne cofanie';partial='częściowe cofanie';none='bez cofania'}
    } else { @{} }
    $lines=@($items | Sort-Object @{Expression={$_.Status -ne 'Planned'}},Id | ForEach-Object {
        $row=$_
        $details=@(foreach ($field in @($row.Status,$row.Decision,$row.Risk,$row.Rollback)) {
            if (!$field) { continue }
            if ($labels.ContainsKey($field)) { $labels[$field] } else { $field }
        })
        '{0} [{1}] | {2} | {3}' -f $row.Title,$row.Id,($details -join ' · '),$row.Reason
    })
    $scan=Read-Wtp18Json -Path $preview.Scan
    # AUDIT: UX-01 - the number shown in the UI follows the confirmation filter.
    [pscustomobject]@{Profile=$Profile;Count=@($items | Where-Object Status -eq Planned).Count
        EligibleCount=@($items | Where-Object Eligible).Count
        Items=$items;Lines=$lines;Report=$preview.Report;PowerAtReview=[string]$scan.Power.ActiveScheme
        DnsMode=$DnsMode;SearchIndexingMode=$SearchIndexingMode;Language=$Language;ReviewedAt=[DateTime]::UtcNow.ToString('o')
        ExtraActionId=$extra}
}

function Invoke-Wtp20ProfileApply {
    param(
        [Parameter(Mandatory=$true)][string]$Profile,
        $Review,
        [string[]]$SelectedId=@(),
        [string]$PlanHash='',
        [switch]$PowerLab,
        [switch]$HostConsent,
        [switch]$Consent
    )
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    if ($Profile -in @(Get-Wtp20PreviewOnlyProfiles)) { throw 'profile_not_executable' }
    if (!$Review -or $Review.Profile -ne $Profile -or !$SelectedId.Count) { throw 'profile_review_required' }
    $age=[DateTimeOffset]::UtcNow-[DateTimeOffset]::Parse($Review.ReviewedAt)
    if ($age.TotalMinutes -lt -1 -or $age.TotalMinutes -gt 10) { throw 'profile_review_expired' }
    Import-Wtp20Component Engine.V18
    if (!(Get-Command New-Wtp18ChangeRecord -ErrorAction SilentlyContinue)) { throw 'change_receipt_dependency_missing' }
    Set-Wtp18UiLanguage -Language $Review.Language | Out-Null
    $root=Get-Wtp20ProjectRoot
    $choices=Get-WtpSharedProfileChoices -ProjectRoot $root -Lookup $Profile -DnsMode $Review.DnsMode -SearchIndexingMode $Review.SearchIndexingMode -AllowCatalogOnly
    $selected=@($Review.Items | Where-Object { $_.Id -in $SelectedId -and $_.Eligible })
    if ($selected.Count -ne $SelectedId.Count) { throw 'profile_review_required' }
    # AUDIT: F-05 D-09 - the request must carry the digest of the approved plan, and the system read
    # again now must give the same digest. Both checks run before the v18 engine opens a session.
    if (!$PlanHash -or (Get-Wtp20ProfilePlanHash -Review $Review -SelectedId $SelectedId) -cne $PlanHash) { throw 'profile_plan_hash_mismatch' }
    $catalog=@{}
    foreach ($action in @(Import-Wtp18Actions -ProjectRoot $root)) { $catalog[[string]$action.id]=$action }
    $fresh=@(foreach ($row in $selected) {
        $action=$catalog[[string]$row.Id]
        if (!$action) { throw 'profile_plan_changed' }
        [pscustomobject]@{Id=[string]$row.Id;Key=[string]$row.Key
            Current=(Format-Wtp20PlanState -Action $action -Language $Review.Language)
            Target=(Format-Wtp20PlanState -Action $action -Language $Review.Language -Desired)}
    })
    $freshReview=[pscustomobject]@{Profile=$Review.Profile;PowerAtReview=$Review.PowerAtReview;Items=$fresh}
    if ((Get-Wtp20ProfilePlanHash -Review $freshReview -SelectedId $SelectedId) -cne $PlanHash) {
        # AUDIT: P0-09 - under another administrator HKCU reads that account's hive; keep the specific message.
        $userScope=@($selected | Where-Object { @($catalog[[string]$_.Id].targets | Where-Object { [string]$_.path -like 'HKCU:*' }).Count })
        if ($userScope.Count -and (Get-Command Test-Wtp20ForeignAdmin -ErrorAction SilentlyContinue) -and (Test-Wtp20ForeignAdmin)) { throw 'foreign_admin_user_scope' }
        throw 'profile_plan_changed'
    }
    $approved=@($selected | Where-Object RequiresConsent | ForEach-Object Id)
    # AUDIT: F-02 - the same extra catalog actions as in the preview, so the engine builds the same plan.
    $extra=@($Review.ExtraActionId | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() })
    if (@($extra | Where-Object { !$catalog.ContainsKey($_) }).Count) { throw 'profile_review_required' }
    $exclude=@($choices.Exclude.ToArray() | Where-Object { $_ -notin $extra })+@($Review.Items | Where-Object { $_.Eligible -and $_.Id -notin $SelectedId } | ForEach-Object Id)
    $parameters=@{ProjectRoot=$root;ProfileName=$Profile;Execute=$true;ForceIncludeActionId=(@($choices.Include.ToArray())+$extra)
        IncludeActionId=$SelectedId;ExcludeActionId=$exclude;ApprovedActionId=$approved
        ExpectedActionPlanKey=@($selected | ForEach-Object Key);ExpectedActiveScheme=$Review.PowerAtReview}
    Invoke-Wtp18Apply @parameters
}

function Get-Wtp20DnsProvider {
    # AUDIT: NF-03 - the public resolvers the DNS measurement compares, by provider.
    param([string]$Server)
    switch ([string]$Server) {
        { $_ -in @('1.1.1.1','1.0.0.1') } { return 'Cloudflare' }
        { $_ -in @('8.8.8.8','8.8.4.4') } { return 'Google' }
        { $_ -in @('9.9.9.9','149.112.112.112') } { return 'Quad9' }
    }
    return $null
}

function Get-Wtp20DnsFastestPlan {
    # AUDIT: NF-03 - "use the fastest": the measured winner becomes one v18 DNS action with a journal,
    # read-back and full undo in Recovery. This is the preview only; the change itself runs through
    # the guarded apply (one action selected) after the user types the confirmation word.
    param([Parameter(Mandatory=$true)][string]$Server,[ValidateSet('pl','en')][string]$Language='pl')
    $provider=Get-Wtp20DnsProvider $Server
    if (!$provider) { throw 'dns_server_not_offered' }
    if (Test-Wtp20DomainMember) { throw 'domain_read_only' }
    $review=Invoke-Wtp20ProfilePreview -Profile 'safe' -Language $Language -DnsMode $provider
    $id='dns.'+$provider.ToLowerInvariant()
    $action=Get-Wtp18ActionById -ProjectRoot (Get-Wtp20ProjectRoot) -ActionId $id
    $target=@($action.targets)[0]
    $wanted=@($target.serverAddresses | ForEach-Object { [string]$_ })
    $adapters=@(foreach ($state in @(Get-Wtp18ActionState -Action $action)) {
        foreach ($adapter in @($state.Adapters)) {
            [pscustomobject]@{Name=[string]$adapter.Name;IPv4=@($adapter.IPv4);IPv6=@($adapter.IPv6);Mode=[string]$adapter.AssignmentMode}
        }
    })
    if (!$adapters.Count) { throw 'dns_no_adapter' }
    $same=@($adapters | Where-Object { (@($_.IPv4)+@($_.IPv6) -join ',') -eq ($wanted -join ',') })
    if ($same.Count -eq $adapters.Count) { throw 'dns_already_set' }
    $item=@($review.Items | Where-Object Id -eq $id)
    if ($item.Count -ne 1 -or !$item[0].Eligible) { throw 'dns_action_not_eligible' }
    [pscustomobject]@{Provider=$provider;Server=$Server;ActionId=$id;Review=$review;Servers=$wanted;Adapters=$adapters
        Risk=[string]$item[0].Risk;Rollback=[string]$item[0].Rollback}
}
