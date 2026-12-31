# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: action validation, profiles, safety policy, plan building, conflicts, HKCU context.
function Test-Wtp18Action {
    param([Parameter(Mandatory=$true)]$Action)
    $required = @('id','type','category','risk','rollback','requiresRestart','tags','description','targets')
    $errors = New-Object System.Collections.Generic.List[string]
    foreach ($name in $required) {
        if (-not $Action.PSObject.Properties[$name]) { [void]$errors.Add('missing field: ' + $name) }
    }

    # JSON booleans must remain booleans. PowerShell casts every non-empty
    # string (including "false") to $true, so accepting string values here
    # would invert safety gates later in planning and Apply.
    foreach ($name in @('requiresRestart','requiresConsent','manualOnly')) {
        if ($Action.PSObject.Properties[$name] -and $Action.PSObject.Properties[$name].Value -isnot [bool]) {
            [void]$errors.Add('field must be a JSON boolean: ' + $name)
        }
    }
    if ($Action.PSObject.Properties['supportedEditionIds']) {
        $editionIds = @($Action.supportedEditionIds)
        if ($editionIds.Count -eq 0 -or @($editionIds | Where-Object { [string]::IsNullOrWhiteSpace([string]$_) }).Count -gt 0) {
            [void]$errors.Add('supportedEditionIds must be a non-empty array of strings')
        }
    }

    $type = ''
    if ($Action.PSObject.Properties['type']) { $type = ([string]$Action.type).ToLowerInvariant() }
    $allowedTypes = @('registry','service','scheduledtask','dns','appx','power','startup','repairrecipe','commandreadonly')
    if (-not [string]::IsNullOrWhiteSpace($type) -and ($allowedTypes -notcontains $type)) {
        [void]$errors.Add('invalid action type: ' + [string]$Action.type)
    }

    if ($Action.PSObject.Properties['risk'] -and (@('low','medium','high','experimental') -notcontains ([string]$Action.risk).ToLowerInvariant())) {
        [void]$errors.Add('invalid risk: ' + [string]$Action.risk)
    }
    if ($Action.PSObject.Properties['rollback'] -and (@('full','partial','manual','none') -notcontains ([string]$Action.rollback).ToLowerInvariant())) {
        [void]$errors.Add('invalid rollback: ' + [string]$Action.rollback)
    }
    if ($Action.PSObject.Properties['targets']) {
        $targets = @($Action.targets)
        if ($targets.Count -eq 0) {
            [void]$errors.Add('targets cannot be empty')
        }
        foreach ($target in $targets) {
            switch ($type) {
                'registry' {
                    foreach ($name in @('path','name','desired','valueType')) {
                        if (-not $target.PSObject.Properties[$name]) { [void]$errors.Add('registry target missing field: ' + $name) }
                    }
                    if ($target.PSObject.Properties['valueType'] -and (@('String','ExpandString','DWord','QWord','Binary','MultiString') -notcontains [string]$target.valueType)) {
                        [void]$errors.Add('registry target invalid valueType: ' + [string]$target.valueType)
                    }
                }
                'service' {
                    foreach ($name in @('name','desiredStartType')) {
                        if (-not $target.PSObject.Properties[$name]) { [void]$errors.Add('service target missing field: ' + $name) }
                    }
                    if ($target.PSObject.Properties['desiredStartType'] -and (@('Automatic','Manual','Disabled') -notcontains [string]$target.desiredStartType)) {
                        [void]$errors.Add('service target invalid desiredStartType: ' + [string]$target.desiredStartType)
                    }
                    if ($target.PSObject.Properties['desiredStatus'] -and (@('Running','Stopped') -notcontains [string]$target.desiredStatus)) {
                        [void]$errors.Add('service target invalid desiredStatus: ' + [string]$target.desiredStatus)
                    }
                }
                'scheduledtask' {
                    foreach ($name in @('taskPath','taskName','desiredState')) {
                        if (-not $target.PSObject.Properties[$name]) { [void]$errors.Add('scheduledTask target missing field: ' + $name) }
                    }
                    if ($target.PSObject.Properties['desiredState'] -and (@('Enabled','Disabled') -notcontains [string]$target.desiredState)) {
                        [void]$errors.Add('scheduledTask target invalid desiredState: ' + [string]$target.desiredState)
                    }
                }
                'dns' {
                    foreach ($name in @('scope','serverAddresses')) {
                        if (-not $target.PSObject.Properties[$name]) { [void]$errors.Add('dns target missing field: ' + $name) }
                    }
                    if ($target.PSObject.Properties['scope'] -and [string]$target.scope -ne 'PhysicalUp') {
                        [void]$errors.Add('dns target invalid scope: ' + [string]$target.scope)
                    }
                    if ($target.PSObject.Properties['serverAddresses']) {
                        $dnsValues = @($target.serverAddresses)
                        if ($dnsValues.Count -eq 0) { [void]$errors.Add('dns target serverAddresses cannot be empty') }
                        foreach ($dnsValue in $dnsValues) {
                            $parsedAddress = $null
                            if (-not [System.Net.IPAddress]::TryParse([string]$dnsValue, [ref]$parsedAddress)) {
                                [void]$errors.Add('dns target invalid server address: ' + [string]$dnsValue)
                            }
                        }
                    }
                }
                'power' {
                    if (-not $target.PSObject.Properties['scheme']) {
                        [void]$errors.Add('power target missing field: scheme')
                    } elseif (@('High performance','Power saver','Balanced') -notcontains [string]$target.scheme) {
                        [void]$errors.Add('power target invalid scheme: ' + [string]$target.scheme)
                    }
                }
            }
        }
    }

    $guardedTypes = @('registry','service','scheduledtask','dns','power')
    if ($guardedTypes -contains $type) {
        if (-not $Action.PSObject.Properties['verify'] -or @($Action.verify).Count -eq 0) {
            [void]$errors.Add('guarded action requires a non-empty verify definition')
        }
    }

    if ($Action.PSObject.Properties['verify']) {
        foreach ($verify in @($Action.verify)) {
            switch ($type) {
                'registry' {
                    foreach ($name in @('path','name','equals')) {
                        if (-not $verify.PSObject.Properties[$name]) { [void]$errors.Add('registry verify missing field: ' + $name) }
                    }
                }
                'service' {
                    if (-not $verify.PSObject.Properties['name']) { [void]$errors.Add('service verify missing field: name') }
                    if (-not $verify.PSObject.Properties['startType'] -and -not $verify.PSObject.Properties['status']) {
                        [void]$errors.Add('service verify must contain startType or status')
                    }
                    if ($verify.PSObject.Properties['startType'] -and (@('Automatic','Manual','Disabled') -notcontains [string]$verify.startType)) {
                        [void]$errors.Add('service verify invalid startType: ' + [string]$verify.startType)
                    }
                    if ($verify.PSObject.Properties['status'] -and (@('Running','Stopped') -notcontains [string]$verify.status)) {
                        [void]$errors.Add('service verify invalid status: ' + [string]$verify.status)
                    }
                }
                'scheduledtask' {
                    foreach ($name in @('taskPath','taskName','state')) {
                        if (-not $verify.PSObject.Properties[$name]) { [void]$errors.Add('scheduledTask verify missing field: ' + $name) }
                    }
                    if ($verify.PSObject.Properties['state'] -and (@('Enabled','Disabled') -notcontains [string]$verify.state)) {
                        [void]$errors.Add('scheduledTask verify invalid state: ' + [string]$verify.state)
                    }
                }
                'dns' {
                    foreach ($name in @('scope','serverAddresses')) {
                        if (-not $verify.PSObject.Properties[$name]) { [void]$errors.Add('dns verify missing field: ' + $name) }
                    }
                    if ($verify.PSObject.Properties['scope'] -and [string]$verify.scope -ne 'PhysicalUp') {
                        [void]$errors.Add('dns verify invalid scope: ' + [string]$verify.scope)
                    }
                }
                'power' {
                    if (-not $verify.PSObject.Properties['scheme']) {
                        [void]$errors.Add('power verify missing field: scheme')
                    } elseif (@('High performance','Power saver','Balanced') -notcontains [string]$verify.scheme) {
                        [void]$errors.Add('power verify invalid scheme: ' + [string]$verify.scheme)
                    }
                }
            }
        }
    }

    return [pscustomobject]@{
        ActionId = if ($Action.PSObject.Properties['id']) { [string]$Action.id } else { '<missing-id>' }
        Valid    = ($errors.Count -eq 0)
        Errors   = @($errors.ToArray())
    }
}

function Get-Wtp18Profile {
    param([string]$ProjectRoot = '', [string]$Name = 'safe')
    $profileName = if ([string]::IsNullOrWhiteSpace($Name)) { 'safe' } else { $Name.ToLowerInvariant() }
    return (Read-Wtp18Json -Path (Join-Path (Join-Path (Get-Wtp18DataRoot -ProjectRoot $ProjectRoot) 'profiles') ($profileName + '.json')))
}

function Get-Wtp18SafetyPolicy {
    param([string]$ProjectRoot = '')
    $path = Join-Path (Join-Path (Get-Wtp18DataRoot -ProjectRoot $ProjectRoot) 'safety') 'blocked-actions.json'
    if (-not (Test-Path -LiteralPath $path)) { return [pscustomobject]@{ blockedActionIds=@(); protectedServices=@() } }
    return (Read-Wtp18Json -Path $path)
}

function Get-Wtp18RiskRank {
    param([string]$Risk)
    switch (($Risk + '').ToLowerInvariant()) {
        'low' { 1 }
        'medium' { 2 }
        'high' { 3 }
        'experimental' { 4 }
        default { 99 }
    }
}

function Test-Wtp18ProfileMatch {
    param([Parameter(Mandatory=$true)]$Action, [Parameter(Mandatory=$true)][Alias('Profile')]$ProfileName)
    $tags = @(); if ($Action.PSObject.Properties['tags']) { $tags = @($Action.tags | ForEach-Object { ([string]$_).ToLowerInvariant() }) }
    # AUDIT: U16-PROFILES - exclusions can narrow the profile, never bypass a safety gate.
    if ($ProfileName.PSObject.Properties['excludeActions'] -and $Action.PSObject.Properties['id'] -and $Action.id -in @($ProfileName.excludeActions)) {
        return [pscustomobject]@{Match=$false;Reason='excluded by profile'}
    }
    $includeTags = @(); if ($ProfileName.PSObject.Properties['includeTags']) { $includeTags = @($ProfileName.includeTags | ForEach-Object { ([string]$_).ToLowerInvariant() }) }
    $excludeTags = @(); if ($ProfileName.PSObject.Properties['excludeTags']) { $excludeTags = @($ProfileName.excludeTags | ForEach-Object { ([string]$_).ToLowerInvariant() }) }
    foreach ($tag in $excludeTags) { if ($tags -contains $tag) { return [pscustomobject]@{ Match=$false; Reason='excluded tag: ' + $tag } } }
    if ($includeTags.Count -gt 0) {
        $hit = $false
        foreach ($tag in $includeTags) { if ($tags -contains $tag) { $hit = $true; break } }
        if (-not $hit) { return [pscustomobject]@{ Match=$false; Reason='no included tag matched' } }
    }
    $maxRisk = if ($ProfileName.PSObject.Properties['maxRisk']) { [string]$ProfileName.maxRisk } else { 'low' }
    if ((Get-Wtp18RiskRank -Risk ([string]$Action.risk)) -gt (Get-Wtp18RiskRank -Risk $maxRisk)) {
        return [pscustomobject]@{ Match=$false; Reason='risk above profile maxRisk' }
    }
    $allowedRollback = @(); if ($ProfileName.PSObject.Properties['allowedRollback']) { $allowedRollback = @($ProfileName.allowedRollback | ForEach-Object { ([string]$_).ToLowerInvariant() }) }
    if ($allowedRollback.Count -gt 0 -and ($allowedRollback -notcontains ([string]$Action.rollback).ToLowerInvariant())) {
        return [pscustomobject]@{ Match=$false; Reason='rollback level not allowed by profile' }
    }
    return [pscustomobject]@{ Match=$true; Reason='matched profile policy' }
}


function Test-Wtp18SafetyBlock {
    param([Parameter(Mandatory=$true)]$Action, [Parameter(Mandatory=$true)]$SafetyPolicy)
    $actionId = if ($Action.PSObject.Properties['id']) { [string]$Action.id } else { '' }
    if ($SafetyPolicy.PSObject.Properties['blockedActionIds']) {
        foreach ($id in @($SafetyPolicy.blockedActionIds)) {
            if ($actionId -eq [string]$id) { return [pscustomobject]@{ Blocked=$true; Reason='blocked action id by safety policy' } }
        }
    }
    if ($SafetyPolicy.PSObject.Properties['protectedServices']) {
        if ($Action.PSObject.Properties['type'] -and ([string]$Action.type).ToLowerInvariant() -eq 'service') {
            foreach ($target in @($Action.targets)) {
                $serviceName = if ($target.PSObject.Properties['name']) { [string]$target.name } else { '' }
                foreach ($protected in @($SafetyPolicy.protectedServices)) {
                    if ($serviceName -ieq [string]$protected) { return [pscustomobject]@{ Blocked=$true; Reason='protected service: ' + $serviceName } }
                }
            }
        }
        if ($Action.PSObject.Properties['type'] -and ([string]$Action.type).ToLowerInvariant() -eq 'registry') {
            foreach ($target in @($Action.targets)) {
                $path = if ($target.PSObject.Properties['path']) { ([string]$target.path).Replace('/','\') } else { '' }
                foreach ($protected in @($SafetyPolicy.protectedServices)) {
                    $needle = '\services\' + ([string]$protected).ToLowerInvariant()
                    if ($path.ToLowerInvariant().Contains($needle)) {
                        return [pscustomobject]@{ Blocked=$true; Reason='protected service registry path: ' + [string]$protected }
                    }
                }
            }
        }
    }
    $riskRank = if ($Action.PSObject.Properties['risk']) { Get-Wtp18RiskRank -Risk ([string]$Action.risk) } else { 99 }
    $rollback = if ($Action.PSObject.Properties['rollback']) { ([string]$Action.rollback).ToLowerInvariant() } else { 'none' }
    if ($riskRank -ge 2 -and $rollback -eq 'none') { return [pscustomobject]@{ Blocked=$true; Reason='medium/high action without rollback metadata' } }
    return [pscustomobject]@{ Blocked=$false; Reason='' }
}

function Get-Wtp18RegistryValue {
    param([Parameter(Mandatory=$true)][string]$Path, [Parameter(Mandatory=$true)][string]$Name)
    try {
        if (-not (Test-Path -LiteralPath $Path)) {
            return [pscustomobject]@{ Exists=$false; Value=$null; Error=$null; MissingReason='path-not-present' }
        }
        $item = Get-ItemProperty -LiteralPath $Path -ErrorAction Stop
        $prop = $item.PSObject.Properties[$Name]
        if ($prop) {
            return [pscustomobject]@{ Exists=$true; Value=$prop.Value; Error=$null; MissingReason=$null }
        }
        return [pscustomobject]@{ Exists=$false; Value=$null; Error=$null; MissingReason='value-not-present' }
    } catch {
        return [pscustomobject]@{ Exists=$false; Value=$null; Error=$_.Exception.Message; MissingReason='read-error' }
    }
}

function New-Wtp18Plan {
    param([string]$ProjectRoot = '', [Alias('Profile')][string]$ProfileName = 'safe', [string]$ScanPath = '', [string]$OutputPath = '', [string[]]$ForceIncludeActionId = @(), [string[]]$ForceExcludeActionId = @())
    $profileObject = Get-Wtp18Profile -ProjectRoot $ProjectRoot -Name $ProfileName
    $safety = Get-Wtp18SafetyPolicy -ProjectRoot $ProjectRoot
    $forceIncludeSet = @($ForceIncludeActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
    $forceExcludeSet = @($ForceExcludeActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
    $actions = @(Import-Wtp18Actions -ProjectRoot $ProjectRoot)
    $scanEditionId = ''
    if (-not [string]::IsNullOrWhiteSpace($ScanPath) -and (Test-Path -LiteralPath $ScanPath -PathType Leaf)) {
        try {
            $planScan = Read-Wtp18Json -Path $ScanPath
            if ($planScan.System -and $planScan.System.PSObject.Properties['EditionID']) {
                $scanEditionId = [string]$planScan.System.EditionID
            }
        } catch { $scanEditionId = '' }
    }
    $items = New-Object System.Collections.Generic.List[object]
    $summary = [ordered]@{ Total=0; Planned=0; Skipped=0; Blocked=0; Invalid=0; ConsentRequired=0 }
    foreach ($action in $actions) {
        $summary.Total++
        $validation = Test-Wtp18Action -Action $action
        if (-not $validation.Valid) { $summary.Invalid++; [void]$items.Add([pscustomobject]@{ ActionId=$validation.ActionId; Status='Invalid'; Reason=($validation.Errors -join '; '); Risk=$null; Rollback=$null; Type=$null; Category=$null; RequiresConsent=$false }); continue }
        $block = Test-Wtp18SafetyBlock -Action $action -SafetyPolicy $safety
        if ($block.Blocked) { $summary.Blocked++; [void]$items.Add([pscustomobject]@{ ActionId=[string]$action.id; Status='Blocked'; Reason=$block.Reason; Risk=[string]$action.risk; Rollback=[string]$action.rollback; Type=[string]$action.type; Category=[string]$action.category; RequiresConsent=$false }); continue }
        if ($action.PSObject.Properties['supportedEditionIds']) {
            $supportedEditionIds = @($action.supportedEditionIds | ForEach-Object { [string]$_ })
            if ([string]::IsNullOrWhiteSpace($scanEditionId) -or ($supportedEditionIds -inotcontains $scanEditionId)) {
                $summary.Skipped++
                $editionReason = if ([string]::IsNullOrWhiteSpace($scanEditionId)) {
                    'Windows edition could not be verified for an edition-specific policy'
                } else {
                    'not applicable to Windows edition: ' + $scanEditionId
                }
                [void]$items.Add([pscustomobject]@{ ActionId=[string]$action.id; Status='Skipped'; Reason=$editionReason; Risk=[string]$action.risk; Rollback=[string]$action.rollback; Type=[string]$action.type; Category=[string]$action.category; RequiresConsent=$false })
                continue
            }
        }
        $actionIdLower = ([string]$action.id).ToLowerInvariant()
        if ($forceExcludeSet -contains $actionIdLower) {
            $summary.Skipped++
            [void]$items.Add([pscustomobject]@{ ActionId=[string]$action.id; Status='Skipped'; Reason='excluded by explicit user choice'; Risk=[string]$action.risk; Rollback=[string]$action.rollback; Type=[string]$action.type; Category=[string]$action.category; RequiresConsent=$false })
            continue
        }
        $match = if ($forceIncludeSet -contains $actionIdLower) {
            [pscustomobject]@{ Match=$true; Reason='included by explicit user choice' }
        } else {
            Test-Wtp18ProfileMatch -Action $action -Profile $profileObject
        }
        if (-not $match.Match) { $summary.Skipped++; [void]$items.Add([pscustomobject]@{ ActionId=[string]$action.id; Status='Skipped'; Reason=$match.Reason; Risk=[string]$action.risk; Rollback=[string]$action.rollback; Type=[string]$action.type; Category=[string]$action.category; RequiresConsent=$false }); continue }
        $requiresConsent = $false
        if ((Get-Wtp18RiskRank -Risk ([string]$action.risk)) -ge 3) { $requiresConsent = $true }
        if (([string]$action.rollback).ToLowerInvariant() -ne 'full') { $requiresConsent = $true }
        if (([string]$action.type).ToLowerInvariant() -eq 'appx') { $requiresConsent = $true }
        if ($action.PSObject.Properties['requiresConsent'] -and [bool]$action.requiresConsent) { $requiresConsent = $true }
        if ($requiresConsent) { $summary.ConsentRequired++ }
        $summary.Planned++
        $sourceFile = $null
        if ($action.PSObject.Properties['SourceFile']) { $sourceFile = [string]$action.SourceFile }
        [void]$items.Add([pscustomobject]@{ ActionId=[string]$action.id; Status='Planned'; Reason=[string]$match.Reason; Risk=[string]$action.risk; Rollback=[string]$action.rollback; Type=[string]$action.type; Category=[string]$action.category; RequiresRestart=[bool]$action.requiresRestart; RequiresConsent=[bool]$requiresConsent; Description=[string]$action.description; Tags=@($action.tags); SourceFile=$sourceFile })
    }
    $plan = [ordered]@{ SchemaVersion=$script:Wtp18SchemaVersion; GeneratedAt=(Get-Date).ToString('o'); Profile=$ProfileName; ReadOnly=$true; ScanPath=$ScanPath; Summary=$summary; Items=@($items.ToArray()) }
    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) { Write-Wtp18Json -Path $OutputPath -InputObject $plan -Depth 24 | Out-Null }
    return [pscustomobject]$plan
}

function Assert-Wtp18NoConflictingSelectedActions {
    param(
        [string]$ProjectRoot = '',
        [Parameter(Mandatory=$true)]$Plan,
        $Recommendation = $null,
        [string[]]$IncludeActionId = @(),
        [string[]]$ApprovedActionId = @(),
        [string[]]$ExcludeActionId = @(),
        [switch]$AllowConsentRequired
    )

    $includeSet = @($IncludeActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
    $approvedSet = @($ApprovedActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
    $excludeSet = @($ExcludeActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })

    $recommendationById = @{}
    if ($null -ne $Recommendation -and $Recommendation.PSObject.Properties['Items']) {
        foreach ($recItem in @($Recommendation.Items)) {
            if ($recItem.PSObject.Properties['ActionId']) {
                $recommendationById[([string]$recItem.ActionId).ToLowerInvariant()] = $recItem
            }
        }
    }

    $selected = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($Plan.Items)) {
        if ([string]$item.Status -ne 'Planned') { continue }
        $idLower = ([string]$item.ActionId).ToLowerInvariant()
        if ($includeSet.Count -gt 0 -and ($includeSet -notcontains $idLower)) { continue }
        if ($excludeSet -contains $idLower) { continue }

        if ($recommendationById.ContainsKey($idLower)) {
            $decision = [string]$recommendationById[$idLower].Decision
            if (@('Recommended','NeedsConsent') -notcontains $decision) { continue }
            if ($decision -eq 'NeedsConsent' -and -not $AllowConsentRequired -and ($approvedSet -notcontains $idLower)) { continue }
        }
        if ([bool]$item.RequiresConsent -and -not $AllowConsentRequired -and ($approvedSet -notcontains $idLower)) { continue }
        [void]$selected.Add($idLower)
    }
    if ($selected.Count -lt 2) { return }

    $owners = @{}
    foreach ($action in @(Import-Wtp18Actions -ProjectRoot $ProjectRoot)) {
        $idLower = ([string]$action.id).ToLowerInvariant()
        if ($selected -notcontains $idLower) { continue }
        $type = ([string]$action.type).ToLowerInvariant()
        foreach ($target in @($action.targets)) {
            $resource = switch ($type) {
                'registry' {
                    'registry|' + ([string]$target.path).ToLowerInvariant() + '|' + ([string]$target.name).ToLowerInvariant()
                    break
                }
                'service' {
                    'service|' + ([string]$target.name).ToLowerInvariant()
                    break
                }
                'scheduledtask' {
                    'scheduledtask|' + ([string]$target.taskPath).ToLowerInvariant() + '|' + ([string]$target.taskName).ToLowerInvariant()
                    break
                }
                'dns' {
                    'dns|' + ([string]$target.scope).ToLowerInvariant()
                    break
                }
                'power' {
                    'power|active-scheme'
                    break
                }
                default { $null }
            }
            if ([string]::IsNullOrWhiteSpace([string]$resource)) { continue }
            if ($owners.ContainsKey($resource)) {
                throw ('Guarded Apply blocked: selected actions target the same mutable resource: ' +
                    [string]$owners[$resource] + ' and ' + [string]$action.id + ' -> ' + $resource)
            }
            $owners[$resource] = [string]$action.id
        }
    }
}

function Assert-Wtp18InteractiveHkcuContext {
    param(
        [string]$ProjectRoot = '',
        [Parameter(Mandatory=$true)]$Plan,
        $Recommendation = $null,
        [string[]]$IncludeActionId = @(),
        [string[]]$ApprovedActionId = @(),
        [string[]]$ExcludeActionId = @(),
        [switch]$AllowConsentRequired
    )

    $includeSet = @($IncludeActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
    $approvedSet = @($ApprovedActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
    $excludeSet = @($ExcludeActionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })

    $recommendationById = @{}
    if ($null -ne $Recommendation -and $Recommendation.PSObject.Properties['Items']) {
        foreach ($recItem in @($Recommendation.Items)) {
            if ($recItem.PSObject.Properties['ActionId']) {
                $recommendationById[([string]$recItem.ActionId).ToLowerInvariant()] = $recItem
            }
        }
    }

    $plannedIds = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($Plan.Items)) {
        if ([string]$item.Status -ne 'Planned') { continue }
        $idLower = ([string]$item.ActionId).ToLowerInvariant()
        if ($includeSet.Count -gt 0 -and ($includeSet -notcontains $idLower)) { continue }
        if ($excludeSet -contains $idLower) { continue }

        if ($recommendationById.ContainsKey($idLower)) {
            $decision = [string]$recommendationById[$idLower].Decision
            if (@('Recommended','NeedsConsent') -notcontains $decision) { continue }
            if ($decision -eq 'NeedsConsent' -and -not $AllowConsentRequired -and ($approvedSet -notcontains $idLower)) { continue }
        }
        if ([bool]$item.RequiresConsent -and -not $AllowConsentRequired -and ($approvedSet -notcontains $idLower)) { continue }
        [void]$plannedIds.Add($idLower)
    }

    if ($plannedIds.Count -eq 0) { return }

    $hkcus = New-Object System.Collections.Generic.List[string]
    foreach ($action in @(Import-Wtp18Actions -ProjectRoot $ProjectRoot)) {
        $idLower = ([string]$action.id).ToLowerInvariant()
        if ($plannedIds -notcontains $idLower) { continue }
        foreach ($target in @($action.targets)) {
            $path = if ($target.PSObject.Properties['path']) { [string]$target.path } else { '' }
            if ($path -imatch '^(HKCU:|Registry::HKEY_CURRENT_USER\\)') {
                [void]$hkcus.Add([string]$action.id)
                break
            }
        }
    }
    if ($hkcus.Count -eq 0) { return }

    $currentIdentity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    if ($null -eq $currentIdentity -or $null -eq $currentIdentity.User) {
        throw 'Guarded Apply blocked: the current Windows account SID could not be determined for HKCU actions.'
    }
    $currentSid = [string]$currentIdentity.User.Value
    if ($currentSid -in @('S-1-5-18','S-1-5-19','S-1-5-20')) {
        throw ('Guarded Apply blocked: HKCU actions cannot run under a Windows service account (' + $currentSid + '). Run interactively as the intended user.')
    }

    $explorers = @(Get-CimInstance -OperationTimeoutSec 30 -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop)
    if ($explorers.Count -eq 0) {
        throw 'Guarded Apply blocked: no interactive Explorer session was detected, so the intended HKCU owner cannot be verified.'
    }

    $ownerSids = New-Object System.Collections.Generic.List[string]
    foreach ($process in $explorers) {
        try {
            $owner = Invoke-CimMethod -OperationTimeoutSec 30 -InputObject $process -MethodName GetOwnerSid -ErrorAction Stop
            if ($owner -and $owner.PSObject.Properties['Sid'] -and -not [string]::IsNullOrWhiteSpace([string]$owner.Sid)) {
                [void]$ownerSids.Add([string]$owner.Sid)
            }
        } catch {
            # One inaccessible process is not sufficient to fail the whole check.
            # The operation remains blocked unless at least one verified SID matches.
        }
    }

    if ($ownerSids.Count -eq 0) {
        throw 'Guarded Apply blocked: Explorer was found, but its owner SID could not be verified for HKCU actions.'
    }
    if ($ownerSids -notcontains $currentSid) {
        throw ('Guarded Apply blocked: the elevated account SID does not own an interactive Explorer session. HKCU actions: ' + (($hkcus | Select-Object -Unique) -join ', '))
    }
}

function ConvertTo-Wtp18HtmlText {
    param($Value)
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function Get-Wtp18ActionById {
    param([string]$ProjectRoot = '', [Parameter(Mandatory=$true)][string]$ActionId)
    foreach ($action in @(Import-Wtp18Actions -ProjectRoot $ProjectRoot)) {
        if ($action.PSObject.Properties['id'] -and ([string]$action.id) -eq $ActionId) { return $action }
    }
    throw ('v18 action not found: ' + $ActionId)
}
