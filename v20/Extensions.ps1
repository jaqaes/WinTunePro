# AUDIT: U19-EXT - Extension Manager. An extension is data only: a JSON manifest in an envelope with its
# SHA-256 (the layout of the power journal). Nothing in it is executed. Profiles name a built-in base
# profile and catalog action ids, so the plan, the safety policy, the typed consent, the journal and the
# undo stay those of the engine. Recipes use a closed list of read-only checks. Unknown fields are refused.
$script:extSchema='wtp20.extension/1'
$script:extPackageSchema='wtp20.extension-package/1'
$script:extMaxBytes=262144
$script:extChecks=[ordered]@{
    'load'='read:performance';'power-source'='read:power';'power-plan'='read:power';'service'='read:services'
    'startup-count'='read:startup';'disk-free'='read:hardware';'memory-total'='read:hardware'
    'registry'='read:registry';'process'='read:processes'
}
$script:extPermissions=@(@($script:extChecks.Values | Select-Object -Unique)+@('profile:preview','profile:apply'))

function Get-WtpExtRoot { Get-Wtp20StatePath 'extensions' }
function Use-WtpExtLock([scriptblock]$Work) {
    try { Use-Wtp20PowerLock @{Lock='Global\WinTunePro20.Extensions'} $Work }
    catch { if ($_.Exception.Message -eq 'power_transaction_busy') { throw 'ext_busy' }; throw }
}
function Assert-WtpExtKeys($Object,[string[]]$Allowed,[string[]]$Required=@()) {
    if ($null -eq $Object -or $Object -isnot [Management.Automation.PSCustomObject]) { throw 'ext_schema' }
    $names=@($Object.PSObject.Properties | ForEach-Object Name)
    if (@($names | Where-Object { $_ -cnotin $Allowed }).Count) { throw 'ext_unknown_field' }
    if (@($Required | Where-Object { $_ -cnotin $names }).Count) { throw 'ext_schema' }
}
function Assert-WtpExtString($Value,[int]$Max,[string]$Pattern='') {
    if ($Value -isnot [string] -or !$Value.Length -or $Value.Length -gt $Max -or $Value -match '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]') { throw 'ext_schema' }
    if ($Pattern -and $Value -cnotmatch $Pattern) { throw 'ext_schema' }
}
function Assert-WtpExtText($Value,[int]$Max=400) {
    Assert-WtpExtKeys $Value @('pl','en') @('en')
    foreach ($property in $Value.PSObject.Properties) { Assert-WtpExtString $property.Value $Max }
}
function Get-WtpExtLocalText($Value,[string]$Language) {
    if ($null -eq $Value) { return '' }
    if ($Value.PSObject.Properties[$Language]) { return [string]$Value.$Language }
    return [string]$Value.en
}
function Get-WtpExtArray($Value,[int]$Max) {
    $list=@($Value)
    if ($null -eq $Value -or !($Value -is [array] -or $Value -is [Collections.IList])) { throw 'ext_schema' }
    if ($list.Count -gt $Max) { throw 'ext_limits' }
    return $list
}
function Get-WtpAppCoreVersion {
    $text=[string](Get-Wtp20ReleaseVersion)
    $m=[regex]::Match($text,'\A(\d+)\.(\d+)\.(\d+)')
    if (!$m.Success) { throw 'ext_incompatible' }
    [version]($m.Groups[1].Value+'.'+$m.Groups[2].Value+'.'+$m.Groups[3].Value)
}
function Test-WtpExtCheckStep($Step) {
    $check=[string]$Step.check
    if (!$script:extChecks.Contains($check)) { throw 'ext_unknown_check' }
    $common=@('check','op','value','message','level')
    $extra=switch ($check) { 'load' {@('metric')} 'service' {@('name','field')} 'registry' {@('path','name')} 'process' {@('name')} default {@()} }
    Assert-WtpExtKeys $Step (@($common)+@($extra)) (@('check','op','message')+@($extra))
    Assert-WtpExtText $Step.message 300
    if ($Step.PSObject.Properties['level'] -and [string]$Step.level -cnotin @('info','warn')) { throw 'ext_schema' }
    $op=[string]$Step.op
    $value=if ($Step.PSObject.Properties['value']) { $Step.value } else { $null }
    $number={ param($v,[double]$max) if ($v -isnot [int] -and $v -isnot [long] -and $v -isnot [double] -and $v -isnot [decimal]) { throw 'ext_schema' }; if ([double]$v -lt 0 -or [double]$v -gt $max) { throw 'ext_schema' } }
    switch ($check) {
        'load' { if ([string]$Step.metric -cnotin @('Cpu','Gpu','Ram','Disk') -or $op -cnotin @('gt','lt')) { throw 'ext_schema' }; & $number $value 100 }
        'power-source' { if ($op -cnotin @('eq','ne') -or [string]$value -cnotin @('ac','battery')) { throw 'ext_schema' } }
        'power-plan' { if ($op -cnotin @('eq','ne')) { throw 'ext_schema' }; Assert-WtpExtString $value 36 '\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z' }
        'service' {
            Assert-WtpExtString $Step.name 80 '\A[A-Za-z0-9_.-]+\z'
            if ($op -cnotin @('eq','ne')) { throw 'ext_schema' }
            $allowed=if ([string]$Step.field -ceq 'status') { @('Running','Stopped') } elseif ([string]$Step.field -ceq 'startType') { @('Automatic','Manual','Disabled') } else { throw 'ext_schema' }
            if ([string]$value -cnotin $allowed) { throw 'ext_schema' }
        }
        { $_ -in @('startup-count','disk-free','memory-total') } {
            if ($op -cnotin @('gt','lt')) { throw 'ext_schema' }
            & $number $value $(if ($check -eq 'startup-count') {500} elseif ($check -eq 'disk-free') {100} else {4096})
        }
        'registry' {
            Assert-WtpExtString $Step.path 260 '\A(?i:HKLM|HKCU):\\(?i:SOFTWARE)\\[^*?"<>|\x00-\x1F]+\z'
            if ($Step.path.Contains('..')) { throw 'ext_schema' }
            if ($Step.name -isnot [string] -or $Step.name.Length -gt 255) { throw 'ext_schema' }
            if ($op -cnotin @('eq','ne','exists','missing')) { throw 'ext_schema' }
            if ($op -in @('eq','ne')) { if ($value -is [string]) { Assert-WtpExtString $value 260 } else { & $number $value 4294967295 } }
        }
        'process' { Assert-WtpExtString $Step.name 64 '\A[A-Za-z0-9 ._-]+\z'; if ($op -cnotin @('exists','missing')) { throw 'ext_schema' } }
    }
    return $script:extChecks[$check]
}
function Test-WtpExtManifest {
    # Returns a summary of a valid manifest or throws an ext_* code. -Quick skips the catalog look-up.
    param([Parameter(Mandatory=$true)]$Manifest,[switch]$Quick)
    Assert-WtpExtKeys $Manifest @('schema','id','name','version','author','description','license','homepage','requires','permissions','profiles','recipes') @('schema','id','name','version','author','requires','permissions')
    if ([string]$Manifest.schema -cne $script:extSchema) { throw 'ext_schema_version' }
    Assert-WtpExtString $Manifest.id 64 '\A[a-z0-9]+(?:[.-][a-z0-9]+){1,7}\z'
    Assert-WtpExtText $Manifest.name 80
    Assert-WtpExtString $Manifest.version 16 '\A\d{1,4}\.\d{1,4}\.\d{1,4}\z'
    Assert-WtpExtString $Manifest.author 120
    foreach ($key in @('license','homepage')) { if ($Manifest.PSObject.Properties[$key]) { Assert-WtpExtString $Manifest.$key 200 } }
    if ($Manifest.PSObject.Properties['homepage'] -and $Manifest.homepage -notmatch '\Ahttps://[^\s"<>]+\z') { throw 'ext_schema' }
    if ($Manifest.PSObject.Properties['description']) { Assert-WtpExtText $Manifest.description 1000 }
    Assert-WtpExtKeys $Manifest.requires @('wintunepro') @('wintunepro')
    Assert-WtpExtKeys $Manifest.requires.wintunepro @('min','max') @('min','max')
    foreach ($key in @('min','max')) { Assert-WtpExtString $Manifest.requires.wintunepro.$key 16 '\A\d{1,4}\.\d{1,4}\.\d{1,4}\z' }
    $min=[version]$Manifest.requires.wintunepro.min; $max=[version]$Manifest.requires.wintunepro.max
    $app=Get-WtpAppCoreVersion
    if ($min -gt $max -or $app -lt $min -or $app -gt $max) { throw 'ext_incompatible' }
    $declared=@(Get-WtpExtArray $Manifest.permissions 12)
    foreach ($permission in $declared) { if ([string]$permission -cnotin $script:extPermissions) { throw 'ext_unknown_permission' } }
    if (@($declared | Select-Object -Unique).Count -ne $declared.Count) { throw 'ext_schema' }
    $profiles=@(if ($Manifest.PSObject.Properties['profiles']) { Get-WtpExtArray $Manifest.profiles 20 })
    $recipes=@(if ($Manifest.PSObject.Properties['recipes']) { Get-WtpExtArray $Manifest.recipes 20 })
    if (!$profiles.Count -and !$recipes.Count) { throw 'ext_empty' }
    $used=New-Object 'Collections.Generic.HashSet[string]'
    $ids=New-Object 'Collections.Generic.HashSet[string]'
    $actions=@{}; $gate=@{}
    if ($profiles.Count -and !$Quick) {
        Import-Wtp20Component Engine.V18
        $root=Get-Wtp20ProjectRoot
        foreach ($action in @(Import-Wtp18Actions -ProjectRoot $root)) { $actions[[string]$action.id]=$action }
        # The engine's own plan builder applies the safety policy; a blocked or invalid action cannot be added.
        foreach ($row in @((New-Wtp18Plan -ProjectRoot $root -ProfileName 'safe').Items)) { $gate[[string]$row.ActionId]=[string]$row.Status }
    }
    $bases=@(Get-Wtp20ProfileCatalog | ForEach-Object { $_.Id } | Where-Object { $_ -notin @(Get-Wtp20PreviewOnlyProfiles) })
    foreach ($profile in $profiles) {
        Assert-WtpExtKeys $profile @('id','name','description','base','include','exclude') @('id','name','base')
        Assert-WtpExtString $profile.id 40 '\A[a-z0-9][a-z0-9-]{1,39}\z'
        if (!$ids.Add('profile:'+$profile.id)) { throw 'ext_duplicate' }
        Assert-WtpExtText $profile.name 80
        if ($profile.PSObject.Properties['description']) { Assert-WtpExtText $profile.description 600 }
        if ([string]$profile.base -cnotin $bases) { throw 'ext_unknown_base' }
        $include=@(if ($profile.PSObject.Properties['include']) { Get-WtpExtArray $profile.include 40 })
        $exclude=@(if ($profile.PSObject.Properties['exclude']) { Get-WtpExtArray $profile.exclude 80 })
        if (!$include.Count -and !$exclude.Count) { throw 'ext_empty' }
        foreach ($id in @($include+$exclude)) {
            Assert-WtpExtString $id 120 '\A[a-z0-9_.-]+\z'
            if (!$Quick) {
                if (!$actions.ContainsKey($id)) { throw 'ext_unknown_action' }
                if ($id -in $include -and $gate[$id] -in @('Blocked','Invalid')) { throw 'ext_blocked_action' }
            }
        }
        if (@($include | Where-Object { $_ -in $exclude }).Count -or @($include | Select-Object -Unique).Count -ne $include.Count -or @($exclude | Select-Object -Unique).Count -ne $exclude.Count) { throw 'ext_duplicate' }
        [void]$used.Add('profile:preview')
    }
    foreach ($recipe in $recipes) {
        Assert-WtpExtKeys $recipe @('id','name','description','steps') @('id','name','steps')
        Assert-WtpExtString $recipe.id 40 '\A[a-z0-9][a-z0-9-]{1,39}\z'
        if (!$ids.Add('recipe:'+$recipe.id)) { throw 'ext_duplicate' }
        Assert-WtpExtText $recipe.name 80
        if ($recipe.PSObject.Properties['description']) { Assert-WtpExtText $recipe.description 600 }
        $steps=@(Get-WtpExtArray $recipe.steps 30)
        if (!$steps.Count) { throw 'ext_empty' }
        foreach ($step in $steps) { [void]$used.Add((Test-WtpExtCheckStep $step)) }
    }
    # AUDIT: U19-EXT - declared permissions must match what the extension uses; profile:apply is optional.
    foreach ($permission in $used) { if ($permission -cnotin $declared) { throw 'ext_permission_missing' } }
    foreach ($permission in $declared) { if ($permission -cne 'profile:apply' -and !$used.Contains($permission)) { throw 'ext_permission_unused' } }
    if ('profile:apply' -cin $declared -and !$profiles.Count) { throw 'ext_permission_unused' }
    [pscustomobject]@{Id=$Manifest.id;Version=$Manifest.version;Permissions=@($declared);Profiles=@($profiles);Recipes=@($recipes);Manifest=$Manifest}
}
function Read-WtpExtPackage([string]$Text,[switch]$Quick) {
    if ($Text.Length -gt $script:extMaxBytes) { throw 'ext_too_large' }
    try { $envelope=$Text | ConvertFrom-Json } catch { throw 'ext_not_json' }
    if ($envelope -isnot [Management.Automation.PSCustomObject] -or @($envelope.PSObject.Properties | ForEach-Object Name) -ccontains 'schema') { throw 'ext_not_package' }
    Assert-WtpExtKeys $envelope @('Schema','Payload','Sha256') @('Schema','Payload','Sha256')
    if ([string]$envelope.Schema -cne $script:extPackageSchema -or $envelope.Payload -isnot [string]) { throw 'ext_not_package' }
    $digest=Get-Wtp20Digest $envelope.Payload
    if ([string]$envelope.Sha256 -notmatch '\A[0-9A-Fa-f]{64}\z' -or $digest -cne ([string]$envelope.Sha256).ToUpperInvariant()) { throw 'ext_integrity' }
    try { $manifest=$envelope.Payload | ConvertFrom-Json } catch { throw 'ext_not_json' }
    $summary=Test-WtpExtManifest -Manifest $manifest -Quick:$Quick
    $summary | Add-Member -NotePropertyName Sha256 -NotePropertyValue $digest
    $summary | Add-Member -NotePropertyName Text -NotePropertyValue $Text
    return $summary
}
function Read-WtpExtFile([string]$Path) {
    $file=Get-Wtp20LocalFile -Path $Path -Extension '.json' -MaxBytes $script:extMaxBytes
    $bytes=[IO.File]::ReadAllBytes($file.FullName)
    $text=[Text.Encoding]::UTF8.GetString($bytes)
    if ($text.Length -and $text[0] -eq [char]0xFEFF) { $text=$text.Substring(1) }
    return $text
}
function Get-WtpExtState {
    $path=Join-Path (Get-WtpExtRoot) 'state.json'
    if (![IO.File]::Exists($path)) { return [pscustomobject]@{Schema='wtp20.extension-state/1';Items=@()} }
    $state=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$state.Schema -cne 'wtp20.extension-state/1') { throw 'ext_state_invalid' }
    $state.Items=@($state.Items | Where-Object { $null -ne $_ })
    return $state
}
function Save-WtpExtState($State) { Write-Wtp20Json (Join-Path (Get-WtpExtRoot) 'state.json') $State }
function Add-WtpExtEvent([string]$Code,[string]$Id,[string]$Detail='') {
    $path=Join-Path (Get-WtpExtRoot) 'history.json'
    $rows=@()
    if ([IO.File]::Exists($path)) { try { $rows=@((Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json).Items | Where-Object { $null -ne $_ }) } catch { $rows=@() } }
    $rows=@(@($rows+@([pscustomobject]@{Time=[DateTimeOffset]::Now.ToString('o');Code=$Code;Id=$Id;Detail=$Detail})) | Select-Object -Last 200)
    Write-Wtp20Json $path @{Schema='wtp20.extension-history/1';Items=@($rows)}
}
function Get-WtpExtHistory {
    $path=Join-Path (Get-WtpExtRoot) 'history.json'
    if (![IO.File]::Exists($path)) { return }
    @((Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json).Items | Where-Object { $null -ne $_ })
}
function Get-WtpExtPackagePath([string]$Id) {
    if ($Id -cnotmatch '\A[a-z0-9]+(?:[.-][a-z0-9]+){1,7}\z') { throw 'ext_schema' }
    Join-Path (Join-Path (Get-WtpExtRoot) 'installed') ($Id+'.json')
}
function Get-WtpExtensions {
    # Installed extensions; every listing checks the stored copy against the approved digest again.
    param([switch]$Full)
    foreach ($item in @((Get-WtpExtState).Items)) {
        $row=[pscustomobject]@{Id=[string]$item.Id;Version=[string]$item.Version;Enabled=[bool]$item.Enabled;Sha256=[string]$item.Sha256
            InstalledAt=[string]$item.InstalledAt;Status='disabled';Code='';Summary=$null}
        try {
            $path=Get-WtpExtPackagePath $row.Id
            if (![IO.File]::Exists($path)) { throw 'ext_missing' }
            $summary=Read-WtpExtPackage ([IO.File]::ReadAllText($path)) -Quick:(!$Full)
            if ($summary.Sha256 -cne $row.Sha256 -or $summary.Id -cne $row.Id -or $summary.Version -cne $row.Version) { throw 'ext_integrity' }
            $row.Summary=$summary
            $row.Status=if ($row.Enabled) {'enabled'} else {'disabled'}
        } catch {
            $row.Code=$_.Exception.Message
            $row.Status=if ($row.Code -eq 'ext_incompatible') {'incompatible'} else {'damaged'}
        }
        $row
    }
}
function Get-WtpExtensionOffer {
    # Validates a file for import and says what installing it would do. Changes nothing.
    param([Parameter(Mandatory=$true)][string]$Path)
    $summary=Read-WtpExtPackage (Read-WtpExtFile $Path)
    $current=@((Get-WtpExtState).Items | Where-Object Id -ceq $summary.Id)
    $action='install'
    if ($current.Count) {
        $old=[version]$current[0].Version; $new=[version]$summary.Version
        if ($new -lt $old) { throw 'ext_downgrade' }
        if ($new -eq $old) { if ([string]$current[0].Sha256 -ceq $summary.Sha256) { $action='same' } else { throw 'ext_same_version_changed' } }
        else { $action='upgrade' }
    }
    $summary | Add-Member -NotePropertyName Action -NotePropertyValue $action
    $summary | Add-Member -NotePropertyName Path -NotePropertyValue $Path
    return $summary
}
function Install-WtpExtension {
    # Installs exactly the file the user approved (same digest); a new or upgraded extension stays off
    # until the user turns it on with its permissions in view.
    param([Parameter(Mandatory=$true)][string]$Path,[Parameter(Mandatory=$true)][string]$ExpectedSha256)
    $offer=Get-WtpExtensionOffer -Path $Path
    if ($offer.Sha256 -cne $ExpectedSha256) { throw 'ext_changed_since_review' }
    if ($offer.Action -eq 'same') { return $offer }
    Use-WtpExtLock {
        $state=Get-WtpExtState
        $target=Get-WtpExtPackagePath $offer.Id
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $target))
        if (!(Test-Wtp20PathChainSafe $target)) { throw 'reparse_path' }
        [IO.File]::WriteAllText($target,$offer.Text,(New-Object Text.UTF8Encoding($false)))
        $items=@($state.Items | Where-Object Id -cne $offer.Id)
        $items+=[pscustomobject]@{Id=$offer.Id;Version=$offer.Version;Sha256=$offer.Sha256;Enabled=$false;InstalledAt=[DateTimeOffset]::Now.ToString('o');Permissions=@($offer.Permissions)}
        $state.Items=@($items | Sort-Object Id)
        Save-WtpExtState $state
        Add-WtpExtEvent $(if ($offer.Action -eq 'upgrade') {'extUpgraded'} else {'extInstalled'}) $offer.Id $offer.Version
    }
    return $offer
}
function Set-WtpExtensionEnabled {
    param([Parameter(Mandatory=$true)][string]$Id,[Parameter(Mandatory=$true)][bool]$Enabled,[string]$ExpectedSha256='')
    Use-WtpExtLock {
        $state=Get-WtpExtState
        $item=@($state.Items | Where-Object Id -ceq $Id)
        if ($item.Count -ne 1) { throw 'ext_missing' }
        if ($Enabled) {
            $row=@(Get-WtpExtensions -Full | Where-Object Id -ceq $Id)
            if ($row.Count -ne 1 -or $row[0].Status -notin @('enabled','disabled')) { throw $(if ($row.Count) { $row[0].Code } else { 'ext_missing' }) }
            if ($row[0].Sha256 -cne $ExpectedSha256) { throw 'ext_changed_since_review' }
        }
        $item[0].Enabled=$Enabled
        Save-WtpExtState $state
        Add-WtpExtEvent $(if ($Enabled) {'extEnabled'} else {'extDisabled'}) $Id
    }
}
function Uninstall-WtpExtension {
    param([Parameter(Mandatory=$true)][string]$Id)
    Use-WtpExtLock {
        $state=Get-WtpExtState
        if (!@($state.Items | Where-Object Id -ceq $Id).Count) { throw 'ext_missing' }
        $path=Get-WtpExtPackagePath $Id
        if ([IO.File]::Exists($path)) {
            if (!(Test-Wtp20PathChainSafe $path)) { throw 'reparse_path' }
            [IO.File]::Delete($path)
        }
        $state.Items=@($state.Items | Where-Object Id -cne $Id)
        Save-WtpExtState $state
        Add-WtpExtEvent 'extRemoved' $Id
    }
}
function Export-WtpExtension {
    # Writes the stored package byte for byte; the digest inside travels with it.
    param([Parameter(Mandatory=$true)][string]$Id,[Parameter(Mandatory=$true)][string]$Path)
    $row=@(Get-WtpExtensions | Where-Object Id -ceq $Id)
    if ($row.Count -ne 1 -or $row[0].Status -eq 'damaged') { throw $(if ($row.Count) { $row[0].Code } else { 'ext_missing' }) }
    if ($Path -notmatch '\A[A-Za-z]:[\\/]' -or [IO.Path]::GetExtension($Path) -ine '.json') { throw 'unsupported_file' }
    if (!(Test-Wtp20PathChainSafe $Path)) { throw 'reparse_path' }
    [IO.File]::WriteAllText($Path,[IO.File]::ReadAllText((Get-WtpExtPackagePath $Id)),(New-Object Text.UTF8Encoding($false)))
    Add-WtpExtEvent 'extExported' $Id
    return $row[0].Sha256
}
function New-WtpExtensionPackage {
    # For authors: validates a manifest.json and writes the package with its SHA-256.
    param([Parameter(Mandatory=$true)][string]$ManifestPath,[Parameter(Mandatory=$true)][string]$OutputPath)
    $text=Read-WtpExtFile $ManifestPath
    try { $manifest=$text | ConvertFrom-Json } catch { throw 'ext_not_json' }
    $summary=Test-WtpExtManifest -Manifest $manifest
    if ($OutputPath -notmatch '\A[A-Za-z]:[\\/]' -or [IO.Path]::GetExtension($OutputPath) -ine '.json' -or [IO.Path]::GetFullPath($OutputPath) -ieq [IO.Path]::GetFullPath($ManifestPath)) { throw 'unsupported_file' }
    if (!(Test-Wtp20PathChainSafe $OutputPath)) { throw 'reparse_path' }
    $package=[ordered]@{Schema=$script:extPackageSchema;Payload=$text;Sha256=(Get-Wtp20Digest $text)}
    [IO.File]::WriteAllText($OutputPath,($package | ConvertTo-Json -Depth 3),(New-Object Text.UTF8Encoding($false)))
    [pscustomobject]@{Id=$summary.Id;Version=$summary.Version;Sha256=$package.Sha256;Path=$OutputPath}
}
function Get-WtpEnabledExtension([string]$Id,[string]$Permission) {
    $row=@(Get-WtpExtensions -Full | Where-Object Id -ceq $Id)
    if ($row.Count -ne 1) { throw 'ext_missing' }
    if ($row[0].Status -ne 'enabled') { throw $(if ($row[0].Code) { $row[0].Code } else { 'ext_disabled' }) }
    if ($Permission -and $Permission -cnotin @($row[0].Summary.Permissions)) { throw 'ext_permission_missing' }
    return $row[0]
}
function Get-WtpExtensionReview {
    # AUDIT: U19-EXT - a profile of an extension becomes a normal preview of its built-in base profile
    # with the named catalog actions added; excluded actions cannot be ticked and so never run.
    param([Parameter(Mandatory=$true)][string]$Id,[Parameter(Mandatory=$true)][string]$Profile,[ValidateSet('pl','en')][string]$Language='pl')
    $ext=Get-WtpEnabledExtension $Id 'profile:preview'
    $definition=@($ext.Summary.Profiles | Where-Object id -ceq $Profile)
    if ($definition.Count -ne 1) { throw 'ext_missing' }
    $include=@($definition[0].PSObject.Properties['include'] | ForEach-Object { @($_.Value) })
    $exclude=@($definition[0].PSObject.Properties['exclude'] | ForEach-Object { @($_.Value) })
    $review=Invoke-Wtp20ProfilePreview -Profile ([string]$definition[0].base) -Language $Language -ExtraActionId $include
    foreach ($item in @($review.Items)) {
        if ([string]$item.Id -in $exclude) { $item.Eligible=$false; $item.Selected=$false; $item.Reason=Get-Wtp20Text 'uExtExcluded' $Language }
    }
    $review.EligibleCount=@($review.Items | Where-Object Eligible).Count
    foreach ($pair in @(@('ExtensionId',$Id),@('ExtensionProfile',$Profile),@('ExtensionSha256',$ext.Sha256),@('CanApply',('profile:apply' -cin @($ext.Summary.Permissions))))) {
        $review | Add-Member -NotePropertyName $pair[0] -NotePropertyValue $pair[1] -Force
    }
    return $review
}
function Assert-WtpExtensionApply($Review) {
    # AUDIT: U19-EXT - just before an apply the engine checks again that the extension behind the
    # reviewed plan is still on, unchanged since the review and allowed to apply (profile:apply).
    if ($null -eq $Review -or !$Review.PSObject.Properties['ExtensionId']) { return }
    $ext=Get-WtpEnabledExtension ([string]$Review.ExtensionId) 'profile:apply'
    if ($ext.Sha256 -cne [string]$Review.ExtensionSha256) { throw 'ext_changed_since_review' }
}
function Read-WtpExtFact($Step) {
    switch ([string]$Step.check) {
        'load' {
            $values=@(1..3 | ForEach-Object { if ($_ -gt 1) { Start-Sleep -Milliseconds 400 }; (Read-WtpLabSample).($Step.metric) } | Where-Object { $null -ne $_ })
            if ($values.Count -lt 2) { return $null }
            return (Get-Wtp20Median $values)
        }
        'power-source' { $s=(Read-Wtp20PowerSample).Source; if ($s -eq 'unknown') { return $null }; return $s }
        'power-plan' { return [string](Get-Wtp20ActivePowerGuid) }
        'service' {
            $service=Get-Service -Name $Step.name -ErrorAction SilentlyContinue | Select-Object -First 1
            if (!$service) { return $null }
            if ($Step.field -ceq 'status') { return [string]$service.Status }
            return [string]$service.StartType
        }
        'startup-count' { return [int](Get-Wtp20StartupEntries).Enabled }
        'disk-free' {
            $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot([Environment]::SystemDirectory))
            return [Math]::Round(100.0*$drive.AvailableFreeSpace/$drive.TotalSize,1)
        }
        'memory-total' { return [double](Read-Wtp20MemorySample).TotalGb }
        'registry' {
            try { $key=Get-Item -LiteralPath $Step.path -ErrorAction Stop }
            catch [System.Management.Automation.ItemNotFoundException] { return [pscustomobject]@{Missing=$true} }
            if (!$key) { return $null }
            if ($Step.name -and @($key.GetValueNames()) -inotcontains $Step.name) { return [pscustomobject]@{Missing=$true} }
            $value=$key.GetValue($Step.name,$null,'DoNotExpandEnvironmentNames')
            if ($null -eq $value) { return [pscustomobject]@{Missing=$true} }
            if ($value -is [array]) { $value=($value | ForEach-Object { [string]$_ }) -join ',' }
            return [pscustomobject]@{Missing=$false;Value=$value}
        }
        'process' {
            $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
            return [bool]@(Get-Process -Name $Step.name -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session).Count
        }
    }
}
function Test-WtpExtCondition($Step,$Fact) {
    $op=[string]$Step.op
    switch ([string]$Step.check) {
        'registry' {
            if ($op -eq 'exists') { return !$Fact.Missing }
            if ($op -eq 'missing') { return [bool]$Fact.Missing }
            if ($Fact.Missing) { return ($op -eq 'ne') }
            $same=if ($Step.value -is [string]) { [string]$Fact.Value -ceq $Step.value } else { try { [double]$Fact.Value -eq [double]$Step.value } catch { $false } }
            return $(if ($op -eq 'eq') { $same } else { !$same })
        }
        'process' { return $(if ($op -eq 'exists') { $Fact } else { !$Fact }) }
        default {
            if ($op -eq 'gt') { return ([double]$Fact -gt [double]$Step.value) }
            if ($op -eq 'lt') { return ([double]$Fact -lt [double]$Step.value) }
            $same=([string]$Fact -ieq [string]$Step.value)
            return $(if ($op -eq 'eq') { $same } else { !$same })
        }
    }
}
function Invoke-WtpExtensionRecipe {
    # AUDIT: U19-EXT - a recipe only reads. Each step names one check from the closed list; its result
    # line shows what was measured, so a finding can be checked by hand.
    param([Parameter(Mandatory=$true)][string]$Id,[Parameter(Mandatory=$true)][string]$Recipe,[ValidateSet('pl','en')][string]$Language='pl')
    $ext=Get-WtpEnabledExtension $Id ''
    $definition=@($ext.Summary.Recipes | Where-Object id -ceq $Recipe)
    if ($definition.Count -ne 1) { throw 'ext_missing' }
    $lines=New-Object 'Collections.Generic.List[string]'
    $lines.Add((Get-WtpExtLocalText $definition[0].name $Language))
    $hits=0
    foreach ($step in @($definition[0].steps)) {
        if ($script:extChecks[[string]$step.check] -cnotin @($ext.Summary.Permissions)) { throw 'ext_permission_missing' }
        $fact=$null
        try { $fact=Read-WtpExtFact $step } catch { $fact=$null }
        $shown=if ($null -eq $fact) { '—' } elseif ($fact -is [Management.Automation.PSCustomObject]) { if ($fact.Missing) { Get-Wtp20Text 'uExtAbsent' $Language } else { [string]$fact.Value } } else { [string]$fact }
        if ($null -eq $fact) { $lines.Add(('— {0}: {1}' -f $step.check,(Get-Wtp20Text 'uExtNoData' $Language))); continue }
        if (Test-WtpExtCondition $step $fact) {
            $hits++
            $mark=if ($step.PSObject.Properties['level'] -and [string]$step.level -eq 'info') { 'i' } else { '!' }
            $lines.Add(('{0} {1} ({2}: {3})' -f $mark,(Get-WtpExtLocalText $step.message $Language),$step.check,$shown))
        } else { $lines.Add(('✓ {0}: {1}' -f $step.check,$shown)) }
    }
    $lines.Add((Get-Wtp20Text 'uExtFindings' $Language @($hits)))
    Add-WtpExtEvent 'extRun' $Id $Recipe
    [pscustomobject]@{Text=($lines -join [Environment]::NewLine);Findings=$hits}
}
function Invoke-WtpExtensionOp {
    # The window's single entry point (worker thread). Each result is wrapped, so an operation that returns
    # nothing still completes.
    param([Parameter(Mandatory=$true)][string]$Op,$Data,[ValidateSet('pl','en')][string]$Language='pl')
    $result=switch ($Op) {
        'offer' { Get-WtpExtensionOffer -Path $Data.Path }
        'install' { Install-WtpExtension -Path $Data.Path -ExpectedSha256 $Data.Sha256 }
        'check' { @(Get-WtpExtensions -Full | Where-Object Id -ceq $Data.Id) | Select-Object -First 1 }
        'enable' { Set-WtpExtensionEnabled -Id $Data.Id -Enabled $true -ExpectedSha256 $Data.Sha256 }
        'disable' { Set-WtpExtensionEnabled -Id $Data.Id -Enabled $false }
        'remove' { Uninstall-WtpExtension -Id $Data.Id }
        'export' { Export-WtpExtension -Id $Data.Id -Path $Data.Path }
        'pack' { New-WtpExtensionPackage -ManifestPath $Data.Path -OutputPath $Data.Output }
        'review' { Get-WtpExtensionReview -Id $Data.Id -Profile $Data.Item -Language $Language }
        'recipe' { Invoke-WtpExtensionRecipe -Id $Data.Id -Recipe $Data.Item -Language $Language }
        default { throw 'invalid_request' }
    }
    [pscustomobject]@{Op=$Op;Data=$Data;Result=$result}
}