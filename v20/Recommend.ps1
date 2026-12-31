# AUDIT: F-06 - advice based on the hardware. The facts come from CIM and the registry only, never
# from the text of a tool; the rules live in data\recommend-rules.json. Everything here only reads.
# Loaded inside Engine.psm1.

function Get-Wtp20SystemDiskMedia {
    # MSFT_PhysicalDisk of the disk that holds the Windows partition: BusType 17 = NVMe,
    # MediaType 3 = HDD, 4 = SSD, 5 = SCM. Anything else stays "unknown" and no rule uses it.
    try {
        $letter=([IO.Path]::GetPathRoot([Environment]::SystemDirectory)).Substring(0,1)
        $partition=@(Get-CimInstance -Namespace 'root/Microsoft/Windows/Storage' -ClassName MSFT_Partition -OperationTimeoutSec 10 -ErrorAction Stop |
            Where-Object { [string]$_.DriveLetter -eq $letter }) | Select-Object -First 1
        if (!$partition) { return 'unknown' }
        $disk=@(Get-CimInstance -Namespace 'root/Microsoft/Windows/Storage' -ClassName MSFT_PhysicalDisk -Filter ("DeviceId='{0}'" -f [int]$partition.DiskNumber) -OperationTimeoutSec 10 -ErrorAction Stop) | Select-Object -First 1
        if (!$disk) { return 'unknown' }
        if ([int]$disk.BusType -eq 17) { return 'NVMe' }
        switch ([int]$disk.MediaType) { 3 { return 'HDD' } 4 { return 'SSD' } 5 { return 'SSD' } }
        return 'unknown'
    } catch { return 'unknown' }
}

function Test-Wtp20MdmEnrolled {
    # An active enrollment by a management server. Windows itself keeps enrollments named
    # Local, Deploy and Cloud Authority on private computers too, so those do not count.
    $builtIn=@('Local Authority','Deploy Authority','Cloud Authority','WMI_Bridge_Server')
    $path='HKLM:\SOFTWARE\Microsoft\Enrollments'
    if (!(Test-Path -LiteralPath $path)) { return $false }
    foreach ($key in @(Get-ChildItem -LiteralPath $path -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^[0-9A-Fa-f-]{36}$' })) {
        try {
            $p=Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction Stop
            if ($p.PSObject.Properties['EnrollmentState'] -and [int]$p.EnrollmentState -ne 1) { continue }
            $provider=if ($p.PSObject.Properties['ProviderID']) { [string]$p.ProviderID } else { '' }
            $upn=if ($p.PSObject.Properties['UPN']) { [string]$p.UPN } else { '' }
            $discovery=if ($p.PSObject.Properties['DiscoveryServiceFullURL']) { [string]$p.DiscoveryServiceFullURL } else { '' }
            if ($upn -or $discovery -or ($provider -and $provider -notin $builtIn)) { return $true }
        } catch { continue }
    }
    return $false
}

function Get-Wtp20RecommendFacts {
    $hw=$null
    try { $hw=Get-Wtp20Hardware } catch { $hw=$null }
    $domain=$false
    try { $domain=[bool](Test-Wtp20DomainMember) } catch { $domain=$false }
    $mdm=$false
    try { $mdm=[bool](Test-Wtp20MdmEnrolled) } catch { $mdm=$false }
    $gpus=if ($hw) { @($hw.Gpus) } else { @() }
    [pscustomobject]@{
        SchemaVersion='wtp20.recommend-facts/1'
        Laptop=$(if ($hw) { [bool]($hw.IsLaptop -or $hw.Battery) } else { $null })
        DiscreteGpu=$(if ($gpus.Count) { [bool]$hw.DiscreteGpu } else { $null })
        GpuVendors=@($gpus | Where-Object Discrete | ForEach-Object Vendor | Sort-Object -Unique)
        MemoryGB=$(if ($hw -and $null -ne $hw.MemoryGb) { [double]$hw.MemoryGb } else { $null })
        SystemDisk=(Get-Wtp20SystemDiskMedia)
        Domain=$domain
        Mdm=$mdm
        Managed=($domain -or $mdm)
    }
}

function Test-Wtp20RecommendCondition {
    param($Facts,$Condition)
    $name=[string]$Condition.Fact
    if (!$name -or !$Facts.PSObject.Properties[$name]) { return $false }
    $value=$Facts.$name
    if ($null -eq $value -or [string]$value -eq 'unknown') { return $false }
    # Read through PSObject.Properties: "Equals" is also a method name on every object.
    $equals=$Condition.PSObject.Properties['Equals']
    if ($equals) {
        if ($equals.Value -is [bool]) { return ([bool]$value -eq $equals.Value) }
        return ([string]$value -eq [string]$equals.Value)
    }
    if ($Condition.PSObject.Properties['Below']) { return ([double]$value -lt [double]$Condition.PSObject.Properties['Below'].Value) }
    if ($Condition.PSObject.Properties['AtLeast']) { return ([double]$value -ge [double]$Condition.PSObject.Properties['AtLeast'].Value) }
    if ($Condition.PSObject.Properties['In']) { return (@($Condition.PSObject.Properties['In'].Value | ForEach-Object { [string]$_ }) -contains [string]$value) }
    return $false
}

function Get-Wtp20RecommendCatalog {
    $actions=@{}
    foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $script:projectRoot 'data\v18\actions') -Filter '*.json' -File)) {
        foreach ($action in @((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json).actions)) { $actions[[string]$action.id]=$action }
    }
    $profiles=@{}
    foreach ($profile in @(Get-Wtp20ProfileCatalog)) { $profiles[[string]$profile.Id]=$profile }
    [pscustomobject]@{Actions=$actions;Profiles=$profiles}
}

function Get-Wtp20Recommendations {
    # Two lists, each item with its reasons. "Not recommended" wins over "recommended", so a
    # managed computer never gets a high-risk action or profile on the recommended list.
    param($Facts,[ValidateSet('pl','en')][string]$Language='pl',[string]$RulesPath='')
    if (!$RulesPath) { $RulesPath=Join-Path $PSScriptRoot 'data\recommend-rules.json' }
    $rules=Get-Content -LiteralPath $RulesPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($rules.SchemaVersion -ne 'wtp20.recommend-rules/1') { throw 'unsupported_schema' }
    if ($null -eq $Facts) { $Facts=Get-Wtp20RecommendFacts }
    $catalog=Get-Wtp20RecommendCatalog
    $recommended=[ordered]@{}
    $avoided=[ordered]@{}
    $applied=New-Object System.Collections.Generic.List[string]
    foreach ($rule in @($rules.Rules)) {
        $conditions=@($rule.When)
        $match=$conditions.Count -gt 0
        foreach ($condition in $conditions) { if (!(Test-Wtp20RecommendCondition -Facts $Facts -Condition $condition)) { $match=$false; break } }
        if (!$match) { continue }
        [void]$applied.Add([string]$rule.Id)
        $reason=[string]$rule.Reason.$Language
        $avoidItems=@($rule.Avoid)
        if ($rule.PSObject.Properties['AvoidRisk']) {
            $risks=@($rule.AvoidRisk | ForEach-Object { [string]$_ })
            $avoidItems+=@($catalog.Actions.Values | Where-Object { [string]$_.risk -in $risks } | Sort-Object id | ForEach-Object { [pscustomobject]@{Kind='action';Id=[string]$_.id} })
            $avoidItems+=@($catalog.Profiles.Values | Where-Object { [string]$_.Risk -in $risks } | Sort-Object Id | ForEach-Object { [pscustomobject]@{Kind='profile';Id=[string]$_.Id} })
        }
        foreach ($pair in @(@{Target=$recommended;Items=@($rule.Recommend)},@{Target=$avoided;Items=$avoidItems})) {
            foreach ($entry in @($pair.Items)) {
                if (!$entry) { continue }
                $kind=[string]$entry.Kind
                $id=[string]$entry.Id
                $source=if ($kind -eq 'profile') { $catalog.Profiles[$id] } elseif ($kind -eq 'action') { $catalog.Actions[$id] } else { $null }
                if (!$source) { continue }
                $key=$kind+':'+$id
                if (!$pair.Target.Contains($key)) {
                    $title=if ($kind -eq 'profile') { if ($Language -eq 'pl') { [string]$source.Pl } else { [string]$source.En } } else { [string]$source.title.$Language }
                    $risk=if ($kind -eq 'profile') { [string]$source.Risk } else { [string]$source.risk }
                    if (!$risk) { $risk='medium' }
                    $pair.Target[$key]=[pscustomobject]@{Kind=$kind;Id=$id;Title=$title;Risk=$risk;Reasons=(New-Object System.Collections.Generic.List[string])}
                }
                if (!$pair.Target[$key].Reasons.Contains($reason)) { [void]$pair.Target[$key].Reasons.Add($reason) }
            }
        }
    }
    foreach ($key in @($recommended.Keys)) { if ($avoided.Contains($key)) { $recommended.Remove($key) } }
    $shape={ param($Item) [pscustomobject]@{Kind=$Item.Kind;Id=$Item.Id;Title=$Item.Title;Risk=$Item.Risk;Reasons=@($Item.Reasons.ToArray())} }
    [pscustomobject]@{SchemaVersion='wtp20.recommendations/1';Facts=$Facts;Rules=@($applied.ToArray())
        Recommended=@($recommended.Values | ForEach-Object { & $shape $_ })
        NotRecommended=@($avoided.Values | ForEach-Object { & $shape $_ })}
}

function Format-Wtp20RecommendLines {
    param([Parameter(Mandatory=$true)]$Advice,[ValidateSet('pl','en')][string]$Language='pl')
    $f=$Advice.Facts
    $pl=($Language -eq 'pl')
    $facts=New-Object System.Collections.Generic.List[string]
    [void]$facts.Add($(if ($null -eq $f.Laptop) { if ($pl) { 'typ obudowy nieznany' } else { 'chassis unknown' } } elseif ($f.Laptop) { 'laptop' } elseif ($pl) { 'komputer stacjonarny' } else { 'desktop' }))
    [void]$facts.Add($(if ($null -eq $f.DiscreteGpu) { if ($pl) { 'grafika nieodczytana' } else { 'graphics not read' } }
        elseif ($f.DiscreteGpu) { $vendors=@($f.GpuVendors) -join '/'; if ($pl) { 'osobna karta graficzna'+$(if ($vendors) { " ($vendors)" }) } else { 'separate graphics card'+$(if ($vendors) { " ($vendors)" }) } }
        elseif ($pl) { 'tylko zintegrowana grafika' } else { 'integrated graphics only' }))
    if ($null -ne $f.MemoryGB) { [void]$facts.Add(('{0} GB RAM' -f $f.MemoryGB)) }
    $disk=if ([string]$f.SystemDisk -eq 'unknown') { if ($pl) { 'nieznany' } else { 'unknown' } } else { [string]$f.SystemDisk }
    [void]$facts.Add($(if ($pl) { 'dysk systemowy: '+$disk } else { 'system disk: '+$disk }))
    [void]$facts.Add($(if ($f.Managed) { if ($pl) { 'komputer zarządzany (domena lub MDM)' } else { 'managed computer (domain or MDM)' } } elseif ($pl) { 'bez domeny i MDM' } else { 'no domain or MDM' }))
    $kindText={ param($Kind) if ($Kind -eq 'profile') { if ($pl) { 'profil' } else { 'profile' } } elseif ($pl) { 'działanie' } else { 'action' } }
    $lines=New-Object System.Collections.Generic.List[string]
    [void]$lines.Add($(if ($pl) { 'Wykryto: ' } else { 'Detected: ' })+($facts -join ', ')+'.')
    [void]$lines.Add('')
    [void]$lines.Add($(if ($pl) { 'Polecane:' } else { 'Recommended:' }))
    if (!@($Advice.Recommended).Count) { [void]$lines.Add($(if ($pl) { '  (brak szczególnych zaleceń)' } else { '  (nothing specific)' })) }
    foreach ($item in @($Advice.Recommended)) { [void]$lines.Add(('  + {0} ({1}) – {2}' -f $item.Title,(& $kindText $item.Kind),(@($item.Reasons) -join ' '))) }
    [void]$lines.Add('')
    [void]$lines.Add($(if ($pl) { 'Niepolecane:' } else { 'Not recommended:' }))
    if (!@($Advice.NotRecommended).Count) { [void]$lines.Add($(if ($pl) { '  (brak)' } else { '  (none)' })) }
    foreach ($item in @($Advice.NotRecommended)) { [void]$lines.Add(('  – {0} ({1}) – {2}' -f $item.Title,(& $kindText $item.Kind),(@($item.Reasons) -join ' '))) }
    [void]$lines.Add('')
    [void]$lines.Add($(if ($pl) { 'To tylko rada. Niczego nie zmieniono; każda zmiana nadal przechodzi przez podgląd i Twoją zgodę.' } else { 'This is advice only. Nothing was changed; every change still goes through the preview and your consent.' }))
    return @($lines.ToArray())
}

function New-Wtp20HardwareAdvice {
    param($Facts)
    if ($null -eq $Facts) { $Facts=Get-Wtp20RecommendFacts }
    $pl=Get-Wtp20Recommendations -Facts $Facts -Language pl
    $en=Get-Wtp20Recommendations -Facts $Facts -Language en
    $view=New-Wtp20Suite (Format-Wtp20RecommendLines -Advice $pl -Language pl) (Format-Wtp20RecommendLines -Advice $en -Language en)
    $view | Add-Member -NotePropertyName Recommendations -NotePropertyValue $pl
    $view
}
