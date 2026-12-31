# Part of v20\shared: v19 functions used by the WinTunePro 20 window and by v20\classic,
# from the WinTunePro 19 files scripts\profile-choices.ps1 (MIG-09 changes are marked AUDIT).

function Get-WtpSharedProfileChoices {
    param([string]$ProjectRoot,[string]$Lookup,[string]$SearchIndexingMode='Keep',[string]$DnsMode='Keep',[switch]$AllowCatalogOnly)
    $forceInclude = New-Object System.Collections.Generic.List[string]
    $forceExclude = New-Object System.Collections.Generic.List[string]
    $approved = New-Object System.Collections.Generic.List[string]

    # One authoritative map connects the 15 public menu profiles with v18 catalog
    # profiles. Keeping this outside the code prevents unrelated profiles from
    # silently collapsing to "safe".
    $profileMapPath = Join-Path $projectRoot 'data\v18\legacy-profile-map.json'
    if (-not (Test-Path -LiteralPath $profileMapPath)) {
        throw 'Missing profile map: data\v18\legacy-profile-map.json.'
    }
    try {
        $profileMapDocument = Get-Content -LiteralPath $profileMapPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch {
        throw ('Cannot read the profile map: ' + $_.Exception.Message)
    }

    $mapEntries = @($profileMapDocument.profiles | Where-Object { [string]$_.legacyName -eq $lookup -or [string]$_.catalogProfile -eq $lookup })
    if ($mapEntries.Count -eq 0 -and $AllowCatalogOnly -and $lookup -in @('performance','privacy','ultra-performance','ultra-debloat','comprehensive','extreme-lab')) {
        $mapEntries=@([pscustomobject]@{catalogProfile=$lookup})
    }
    if ($mapEntries.Count -ne 1) {
        throw "Profile $lookup does not have an unambiguous mapping in the engine."
    }
    $mapEntry = $mapEntries[0]
    $v18Profile = [string]$mapEntry.catalogProfile
    if ([string]::IsNullOrWhiteSpace($v18Profile)) {
        throw "Profile $lookup has an empty catalog mapping."
    }

    $profilePath = Join-Path $projectRoot ('data\v18\profiles\' + $v18Profile + '.json')
    if (-not (Test-Path -LiteralPath $profilePath)) {
        throw "The catalog profile does not exist: $v18Profile."
    }

    if ($mapEntry.PSObject.Properties['forceIncludeActionIds']) {
        foreach ($actionId in @($mapEntry.forceIncludeActionIds)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$actionId)) { [void]$forceInclude.Add([string]$actionId) }
        }
    }
    if ($mapEntry.PSObject.Properties['forceExcludeActionIds']) {
        foreach ($actionId in @($mapEntry.forceExcludeActionIds)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$actionId)) { [void]$forceExclude.Add([string]$actionId) }
        }
    }
    if ($mapEntry.PSObject.Properties['approvedActionIds']) {
        foreach ($actionId in @($mapEntry.approvedActionIds)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$actionId)) { [void]$approved.Add([string]$actionId) }
        }
    }

    if ($SearchIndexingMode -eq 'Manual') {
        [void]$forceInclude.Add('service.wsearch.manual')
        [void]$approved.Add('service.wsearch.manual')
    } else {
        [void]$forceExclude.Add('service.wsearch.manual')
    }

    $dnsActionMap = @{
        Google     = 'dns.google'
        Cloudflare = 'dns.cloudflare'
        Quad9      = 'dns.quad9'
    }
    foreach ($dnsActionId in @($dnsActionMap.Values)) {
        if ($DnsMode -eq 'Keep' -or [string]$dnsActionMap[$DnsMode] -ne [string]$dnsActionId) {
            [void]$forceExclude.Add([string]$dnsActionId)
        }
    }
    if ($DnsMode -ne 'Keep') {
        $selectedDnsAction = [string]$dnsActionMap[$DnsMode]
        [void]$forceInclude.Add($selectedDnsAction)
        [void]$approved.Add($selectedDnsAction)
    }


    [pscustomobject]@{Profile=$v18Profile;Include=$forceInclude;Exclude=$forceExclude;Approved=$approved}
}
