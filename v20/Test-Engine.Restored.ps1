# Checks of the WinTunePro 19 functions restored in beta 13 (AUDIT: A2-03 A2-06 A2-07 A2-11 A2-12 A2-13 A2-14 A2-15 D-09). Test-Engine.Integration.ps1
# dot-sources this file; run Test-Engine.ps1. Nothing here changes the system: Fast Startup and Renovation are
# checked on the plan side only, recipes and measurements use files that the checks remove again.

$classicState=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'classic\State.ps1'),[ref]$null,[ref]$null)
$classicList={
    param($Name)
    $assign=$classicState.FindAll({ param($a) $a -is [Management.Automation.Language.AssignmentStatementAst] -and $a.Left.Extent.Text -eq ('$script:'+$Name) },$false) | Select-Object -First 1
    & ([scriptblock]::Create($assign.Right.Extent.Text))
}
$classicMax=@(& $classicList 'DebloatMaxAppx')
$classicUltra=@(& $classicList 'DebloatUltraAppx')
$classicVendor=@(& $classicList 'VendorServiceGroups')

# Appx sets: Gaming is the v19 Maximum list, Minimal is in Safe, Safe is in Gaming, and every name is one the
# classic executor accepts (Classic.ps1 appx-remove).
$presets=Get-Wtp20AppxPresets
Assert ((@($presets.Keys) -join ',') -eq 'manual,minimal,safe,gaming' -and !@($presets.manual).Count -and
    (@($presets.gaming) -join '|') -ceq ($classicMax -join '|') -and
    !@($presets.minimal | Where-Object { $_ -notin $presets.safe }).Count -and !@($presets.safe | Where-Object { $_ -notin $presets.gaming }).Count -and
    @($presets.minimal).Count -lt @($presets.safe).Count -and @($presets.safe).Count -lt @($presets.gaming).Count -and
    !@(@($presets.gaming) | Where-Object { $_ -notin @($classicMax+$classicUltra) }).Count) 'restored-appx-presets'
$appxAllow=& $nativeModule { Get-Wtp20AppxAllowlist }
$catalogPackages=@(@($appxAllow.Maximum)+@($appxAllow.Ultra)+@(& $nativeModule { Get-Wtp20DebloatCatalog } | ForEach-Object { [string]$_.Package } | Where-Object { $_ }))
Assert ((@($appxAllow.Maximum)+@($appxAllow.Ultra) -join '|') -ceq (@($classicMax+$classicUltra) -join '|') -and !@($catalogPackages | Where-Object { $_ -notin @($classicMax+$classicUltra) }).Count -and !@($presets.gaming | Where-Object { $_ -notin $catalogPackages }).Count) ('restored-appx-presets-listed '+(@($presets.gaming | Where-Object { $_ -notin $catalogPackages }) -join ','))

# Vendor groups: the same services and the same HIGH marks as the classic allowlist (Classic.ps1 oem-apply).
$windowVendor=@(Get-Wtp20VendorServiceGroups)
$vendorText={ param($Rows,$Svc,$High) (@($Rows | ForEach-Object { [string]$_.Name+'='+(@($_.$Svc) -join ';')+'='+[bool](& $High $_) }) -join '|') }
Assert ($windowVendor.Count -eq 8 -and
    (& $vendorText $windowVendor 'Services' { param($r) $r.High }) -ceq (& $vendorText $classicVendor 'Svcs' { param($r) $r.Warn -eq 'HIGH' }) -and
    !@($windowVendor | ForEach-Object Services | Where-Object { $_ -like 'NVDisplay*' }).Count) 'restored-vendor-groups'
$vendorKeys=@($windowVendor | ForEach-Object { 'vendorGroup_'+$_.Id })+@('vendorGroupHigh','removalListed')

# Fast Startup: one id, the hash covers the value read now; the executor refuses two ids, another value or a
# forged state. Renovation: the plan is required; the classic executor reads the findings again.
$restoredCodes=& $nativeModule {
    function Test-Wtp20ForeignAdmin { $false }
    $state=@(Get-Wtp20SelectionState -Operation fast-startup -Ids @('HiberbootEnabled=0'))
    $bad=@(Get-Wtp20SelectionState -Operation fast-startup -Ids @('HiberbootEnabled=7'))
    $request=New-Wtp20SelectionRequest -Operation fast-startup -Items $state
    $arg={ param($r) @{Selection=@($r.Ids);Known=$r.Known;PlanHash=$r.PlanHash} }
    $ok=try { Assert-Wtp20SelectionPlan -Operation fast-startup -Argument (& $arg $request); 'ok' } catch { $_.Exception.Message }
    $two=@($state)+@([pscustomobject]@{Id='HiberbootEnabled=1';State=$state[0].State})
    $twoHash=Get-Wtp20SelectionPlanHash -Operation fast-startup -Items $two
    $double=try { Assert-Wtp20SelectionPlan -Operation fast-startup -Argument @{Selection=@('HiberbootEnabled=0','HiberbootEnabled=1');Known=$two;PlanHash=$twoHash}; 'ok' } catch { $_.Exception.Message }
    $forged=@([pscustomobject]@{Id='HiberbootEnabled=0';State='value:forged'})
    $changed=try { Assert-Wtp20SelectionPlan -Operation fast-startup -Argument @{Selection=@('HiberbootEnabled=0');Known=$forged;PlanHash=(Get-Wtp20SelectionPlanHash -Operation fast-startup -Items $forged)}; 'ok' } catch { $_.Exception.Message }
    $other=try { Assert-Wtp20SelectionPlan -Operation fast-startup -Argument @{Selection=@('HiberbootEnabled=1');Known=$request.Known;PlanHash=$request.PlanHash}; 'ok' } catch { $_.Exception.Message }
    $renovation=New-Wtp20SelectionRequest -Operation renovation -Items @([pscustomobject]@{Id='WU';State='detected'},[pscustomobject]@{Id='SPOOL';State='detected'})
    $renOk=try { Assert-Wtp20SelectionPlan -Operation renovation -Argument (& $arg $renovation); 'ok' } catch { $_.Exception.Message }
    $renNone=try { Assert-Wtp20SelectionPlan -Operation renovation -Argument @{Selection=@('WU')}; 'ok' } catch { $_.Exception.Message }
    $renMore=try { Assert-Wtp20SelectionPlan -Operation renovation -Argument @{Selection=@('WU','SPOOL','CBS');Known=$renovation.Known;PlanHash=$renovation.PlanHash}; 'ok' } catch { $_.Exception.Message }
    $plainFast=try { Invoke-Wtp20SuiteOp -Operation fast-startup -Argument @{Ids=@('HiberbootEnabled=0')} -HostConsent -Consent; 'started' } catch { $_.Exception.Message }
    @(([string]$state[0].State -match '^(value:\d+|unset|no-access)$'),[string]$bad[0].State,$ok,$double,$changed,$other,$renOk,$renNone,$renMore,$plainFast) -join ','
}
Assert ($restoredCodes -eq 'True,unknown,ok,selection_plan_changed,selection_plan_changed,selection_plan_changed,ok,selection_plan_required,selection_plan_changed,selection_plan_required') ('restored-selection-plans '+$restoredCodes)
# AUDIT: D-09 - fingerprints bind the states the preview showed, not just the item IDs.
$hardening=@((Get-Wtp20HardeningState -Tier Recommended -SkipSlow).Known)
$hardeningHash=Get-Wtp20HardeningPlanHash -Tier Recommended -Known $hardening
$hardening[0].Value='changed'
$updatedHardeningHash=Get-Wtp20HardeningPlanHash -Tier Recommended -Known $hardening
$debloatProbe=@([pscustomobject]@{Key='service|probe';En='Manual, Running'})
$previewHash=Get-Wtp20DebloatPlanHash -Tier standard -Persist $false -Keys 'service|probe' -Known $debloatProbe
$forcedHash=Get-Wtp20DebloatPlanHash -Tier standard -Persist $false -Keys 'service|probe' -Known $debloatProbe -Apps 'example'
$debloatProbe[0].En='Automatic, Running'
$changedHash=Get-Wtp20DebloatPlanHash -Tier standard -Persist $false -Keys 'service|probe' -Known $debloatProbe
$finding=[pscustomobject]@{Id='WU02';Severity=3;OneWay=$false;Title='Windows Update'}
$renBefore=Get-Wtp20RenovationChoiceState @($finding)
$finding.Severity=2
$renAfter=Get-Wtp20RenovationChoiceState @($finding)
Assert ($hardeningHash -cne $updatedHardeningHash -and $previewHash -cne $forcedHash -and
    $previewHash -cne $changedHash -and $renBefore -cne $renAfter) 'preview-plan-digests'
$fastView=Invoke-Wtp20SuiteOp -Operation 'fast-startup-read'
Assert ($fastView.SchemaVersion -eq 'wtp20.suite/1' -and $fastView.PSObject.Properties['FastStartup'] -and (Format-Wtp20SuiteText -Result $fastView -Language 'en') -match 'Fast Startup now') 'restored-fast-startup-read'

# The classic side: every Renovation finding has its repair, the executor checks the plan state again and
# Fast Startup writes only HiberbootEnabled with a Debloat backup.
$systemSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'classic\System.ps1') -Raw -Encoding UTF8
$renovationSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'classic\Renovation.ps1') -Raw -Encoding UTF8
$classicSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'classic\Classic.ps1') -Raw -Encoding UTF8
$findingKeys=@([regex]::Matches($systemSource,'_add ''[A-Z]+\d+'' [^\r\n]*?\$(?:true|false) ''([A-Z]+)''') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$fixKeys=@([regex]::Matches($renovationSource,'(?m)^\s{8}''([A-Z]+)'' \{') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
Assert ($findingKeys.Count -ge 10 -and !@($findingKeys | Where-Object { $_ -notin $fixKeys }).Count -and
    $renovationSource -match "throw 'selection_plan_changed'" -and $renovationSource -match "throw 'debloat_restore_point_required'" -and
    $classicSource -match "(?s)'renovation-diagnose'\) \{\s+#[^\r\n]*\s+Assert-Admin\s+Invoke-Wtp20Renovation -DiagnoseOnly\s+return\s+\}" -and
    $classicSource -match 'Add-DebloatRegistryRestore' -and $classicSource -match "throw 'fast_startup_not_verified'") ('restored-classic-executors '+($findingKeys -join ','))
$guardedSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Guarded.ps1') -Raw -Encoding UTF8
Assert ($guardedSource -match "'renovation-diagnose'" -and $guardedSource -match "'fast-startup'" -and $guardedSource -match "'renovation'" -and
    (& $nativeModule { Test-Wtp20NeedsRestorePoint 'renovation' })) 'restored-guarded-wiring'

# Engine texts come from the catalogs; a missing key is an error, not an empty line.
$textPl=Get-Wtp20Text -Key 'fastStartupNow' -Language 'pl' -Values @(@{Key='fastStartupStateOn'})
$textEn=Get-Wtp20Text -Key 'fastStartupNow' -Language 'en' -Values @(@{Key='fastStartupStateOn'})
$missingText=try { Get-Wtp20Text -Key 'no_such_text_key' -Language 'en'; 'ok' } catch { $_.Exception.Message }
$suiteText=& $nativeModule { New-Wtp20SuiteText @('renovationNone',@('renovationScore',87),@{Raw='raw-line'}) }
Assert ($textPl -eq 'Fast Startup teraz: włączony.' -and $textEn -eq 'Fast Startup now: on.' -and $missingText -eq 'missing_text: no_such_text_key' -and
    (Format-Wtp20SuiteText -Result $suiteText -Language 'en') -match '87/100' -and (Format-Wtp20SuiteText -Result $suiteText -Language 'pl') -match 'raw-line') 'restored-engine-texts'

# Recipes: a WinTunePro 19 file maps to a window profile; saving writes a new file only.
$recipeCodes=& $nativeModule {
    $v19=ConvertTo-Wtp20Recipe ([pscustomobject]@{Name='Old';Profile='Laptop Gaming Safe';DnsMode='Cloudflare';SearchMode='Manual'}) 'v19' 'C:\x\old.json'
    $unknown=ConvertTo-Wtp20Recipe ([pscustomobject]@{Name='Bad';Profile='Ultra Debloat'}) 'v19' 'C:\x\bad.json'
    $badDns=ConvertTo-Wtp20Recipe ([pscustomobject]@{Name='Dns';Profile='safe';DnsMode='Evil'}) 'v20' 'C:\x\dns.json'
    $refused=try { Save-Wtp20Recipe -Profile 'ultra-debloat'; 'saved' } catch { $_.Exception.Message }
    $name='selftest-recipe-'+[guid]::NewGuid().ToString('N')
    $saved=Save-Wtp20Recipe -Profile 'balanced' -DnsMode 'Quad9' -SearchIndexingMode 'Manual' -Name $name
    $path=[string]@($saved.LinesEn)[-1]
    try {
        $found=@(Get-Wtp20Recipes -Language en | Where-Object { $_.Name -eq $name })
        $starter=@(Get-Wtp20Recipes -Language en)[0]
        @("$($v19.Profile)|$($v19.DnsMode)|$($v19.SearchIndexingMode)",[bool]$unknown,$badDns.DnsMode,$refused,"$($found.Count)|$($found[0].Profile)|$($found[0].Source)",$starter.Profile,[IO.File]::Exists($path)) -join ','
    } finally { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) } }
}
Assert ($recipeCodes -eq 'laptop-gaming-safe|Cloudflare|Manual,False,Keep,recipe_profile_invalid,1|balanced|v20,safe,True') ('restored-recipes '+$recipeCodes)

# Two sessions: the state after each one, with the F-01 threshold and the direction of each measure.
$sessionIds=@(('selftest-cmp-a-'+[guid]::NewGuid().ToString('N')),('selftest-cmp-b-'+[guid]::NewGuid().ToString('N')))
try {
    & $nativeModule {
        param($Ids)
        Save-Wtp20Measurement -SessionId $Ids[0] -Measurement ([pscustomobject]@{MeasuredAt='2026-11-01T10:00:00Z';Verdict='helped';Metrics=@([pscustomobject]@{Name='CpuLoad';After=40},[pscustomobject]@{Name='MemoryFreeGB';After=4})}) | Out-Null
        Save-Wtp20Measurement -SessionId $Ids[1] -Measurement ([pscustomobject]@{MeasuredAt='2026-11-02T10:00:00Z';Verdict='harmed';Metrics=@([pscustomobject]@{Name='CpuLoad';After=20},[pscustomobject]@{Name='MemoryFreeGB';After=4.1})}) | Out-Null
    } $sessionIds
    $compared=Invoke-Wtp20SuiteOp -Operation 'session-compare' -Argument @{First=$sessionIds[1];Second=$sessionIds[0]}
    $comparedText=Format-Wtp20SuiteText -Result $compared -Language 'en'
    $listed=@((Invoke-Wtp20SuiteOp -Operation 'session-measurements').Sessions | Where-Object { $_.SessionId -in $sessionIds })
    $same=try { Invoke-Wtp20SuiteOp -Operation 'session-compare' -Argument @{First=$sessionIds[0];Second=$sessionIds[0]} | Out-Null; 'ok' } catch { $_.Exception.Message }
    $gone=try { Invoke-Wtp20SuiteOp -Operation 'session-compare' -Argument @{First=$sessionIds[0];Second='selftest-no-such-session'} | Out-Null; 'ok' } catch { $_.Exception.Message }
    Assert ($comparedText -match [regex]::Escape($sessionIds[0]+' (older)') -and $comparedText -match 'CPU load \(median\): 40% → 20% \(-20 pp\) — better' -and
        $comparedText -match 'Free memory \(median\): 4 → 4[.,]1 GB \(2[.,]5%\) — no clear difference' -and $listed.Count -eq 2 -and
        $same -eq 'different_sessions_required' -and $gone -eq 'session_measurement_missing') ('restored-session-compare '+$same+','+$gone)
} finally {
    foreach ($id in $sessionIds) { $p=& $nativeModule { param($s) Get-Wtp20MeasurementPath $s } $id; if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) } }
}

# Bufferbloat runs in the measure module and is shown with catalog texts for each verdict it can return.
$measureSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'measure\Measure.ps1') -Raw -Encoding UTF8
$commandsSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Commands.ps1') -Raw -Encoding UTF8
$bloatVerdicts=@([regex]::Matches($measureSource,"Verdict=(?:if .*?)?'(good|fair|poor|not-measured)'|'(good|fair|poor|not-measured)'") | ForEach-Object { $_.Groups[1].Value+$_.Groups[2].Value } | Sort-Object -Unique)
Assert ($bloatVerdicts.Count -eq 4 -and $commandsSource -match "'bufferbloat'" -and $commandsSource -match 'Measure-Wtp18Bufferbloat') ('restored-bufferbloat '+($bloatVerdicts -join ','))

# Every text the restored parts use is in both catalogs, and every page has its context help.
$catalogs=@('pl-PL.json','en-US.json' | ForEach-Object { Get-Content -LiteralPath (Join-Path $PSScriptRoot $_) -Raw -Encoding UTF8 | ConvertFrom-Json })
$usedKeys=New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($file in @('ToolsUi.ps1','SuiteUi.ps1','Workflows.ps1')) {
    $src=Get-Content -LiteralPath (Join-Path $PSScriptRoot $file) -Raw -Encoding UTF8
    foreach ($m in [regex]::Matches($src,'windowState\.t\.([A-Za-z][A-Za-z0-9_]*)')) { if ($m.Groups[1].Value -ne 'PSObject') { [void]$usedKeys.Add($m.Groups[1].Value) } }
}
foreach ($file in @('LibraryTools.ps1','RepairViews.ps1','RemovalSets.ps1','EngineText.ps1')) {
    $src=(@(Get-Content -LiteralPath (Join-Path $PSScriptRoot $file) -Encoding UTF8) | Where-Object { $_ -notmatch '^\s*#' }) -join [Environment]::NewLine
    foreach ($m in [regex]::Matches($src,"(?:Get-Wtp20Text |@\(|@\(,@\(|Key=)'([a-z][A-Za-z0-9_-]+)'")) { [void]$usedKeys.Add($m.Groups[1].Value) }
}
foreach ($k in @($vendorKeys+@('bufferbloat_good','bufferbloat_fair','bufferbloat_poor','bufferbloat_not-measured','appxPreset_manual','appxPreset_minimal','appxPreset_safe','appxPreset_gaming',
    'invalid_fast_startup_selection','fast_startup_not_verified','renovation_selection_required','recipe_profile_invalid','different_sessions_required','session_measurement_missing','helpButton','helpTitle','helpGeneric','helpProfiles'))) { [void]$usedKeys.Add($k) }
$appMainSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'App.ps1') -Raw -Encoding UTF8
$suiteUiSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'SuiteUi.ps1') -Raw -Encoding UTF8
$pageIds=@([regex]::Match($appMainSource,'(?s)pageTitle=@\{(.*?)\}').Groups[1].Value -split '[;\r\n]' | ForEach-Object { ($_ -split '=')[0].Trim() } | Where-Object { $_ })+
    @([regex]::Matches($suiteUiSource,"(?:Add-SuitePage |Id=)'(suite[A-Za-z]+)'") | ForEach-Object { $_.Groups[1].Value })
$pageIds=@($pageIds | Sort-Object -Unique)
foreach ($id in $pageIds) { [void]$usedKeys.Add('help_'+$id) }
$missingKeys=@(foreach ($k in $usedKeys) { foreach ($c in $catalogs) { if (!$c.PSObject.Properties[$k] -or [string]::IsNullOrWhiteSpace([string]$c.PSObject.Properties[$k].Value)) { $k; break } } })
Assert ($pageIds.Count -ge 28 -and $usedKeys.Count -gt 100 -and !$missingKeys.Count) ('restored-texts-in-catalogs '+$pageIds.Count+' '+(@($missingKeys | Select-Object -First 8) -join ','))

# The window wiring: the Appx set, the Fast Startup, Renovation, recipe and comparison buttons, the help button.
$toolsSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'ToolsUi.ps1') -Raw -Encoding UTF8
$eventsSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'App.Events.ps1') -Raw -Encoding UTF8
$flowSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Workflows.ps1') -Raw -Encoding UTF8
Assert ($eventsSource -match "Join-Path \`$PSScriptRoot 'ToolsUi.ps1'" -and $eventsSource -match 'Install-Wtp20ToolsUi' -and
    $suiteUiSource -match 'New-Wtp20AppxPresetPicker' -and $suiteUiSource -match 'Set-Wtp20AppxPresetTicks' -and
    $suiteUiSource -match "Op='fast-startup'" -and $suiteUiSource -match "Op='fast-startup-read'" -and $suiteUiSource -match "Op='recipes'" -and
    $suiteUiSource -match "Op='recipe-save'" -and $suiteUiSource -match "Op='session-measurements'" -and
    $toolsSource -match "Op='renovation'" -and $toolsSource -match 'Show-Wtp20PageHelp' -and $toolsSource -match "-Word 'YES'" -and
    $flowSource -match "'bufferbloatMeasure'" -and $flowSource -match 'flowVerdictSaved') 'restored-window-wiring'

# AUDIT: MIG-01 - the v18 scan and the classic system read count only an active enrollment by a management
# server; on this computer they agree with Test-Wtp20MdmEnrolled.
$scanV18=& $engineModule { Import-Wtp20Component Engine.V18; Get-Module WinTunePro.Engine.V18 | Select-Object -First 1 }
$scanResult=& $scanV18 { Invoke-Wtp18SmartScan }
$scanSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'engine\Scan.ps1') -Raw -Encoding UTF8
$classicInfoSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'classic\SystemInfo.ps1') -Raw -Encoding UTF8
Assert ([bool]$scanResult.Enterprise.MdmEnrollmentDetected -eq [bool](& $engineModule { Test-Wtp20MdmEnrolled }) -and
    $scanSource -match "'Local Authority','Deploy Authority','Cloud Authority','WMI_Bridge_Server'" -and
    $classicInfoSource -match "'Local Authority','Deploy Authority','Cloud Authority','WMI_Bridge_Server'" -and
    $classicInfoSource -notmatch "Enrollments' -EA SilentlyContinue\)\)\.Count -gt 0") ('mdm-built-in-enrollments-everywhere '+[bool]$scanResult.Enterprise.MdmEnrollmentDetected)

# AUDIT: Z-03 Z-04 - no reading of console tool text that follows the system language, no wmic, and every CIM
# query has a time limit (splatted queries carry OperationTimeoutSec in their table).
$codeFiles=@(Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File -Include '*.ps1','*.psm1' | Where-Object { $_.Name -notlike 'Test-*' -and $_.FullName -notmatch '\\tests\\' })
$languageText=New-Object System.Collections.Generic.List[string]
$cimNoLimit=New-Object System.Collections.Generic.List[string]
foreach ($codeFile in $codeFiles) {
    $n=0
    foreach ($line in [IO.File]::ReadAllLines($codeFile.FullName)) {
        $n++
        if ($line -match '^\s*#') { continue }
        if ($line -match '\bwmic\b|-match ''[^'']*niespojne|''error\|blad|State\s\*:|-match ''[^'']*(Enabled\|Enable Pending|not consistent)') { [void]$languageText.Add($codeFile.Name+':'+$n) }
        if ($line -match '\b(Get-CimInstance|Get-WmiObject|Invoke-CimMethod|Get-CimAssociatedInstance)\b' -and $line -notmatch 'OperationTimeoutSec' -and $line -notmatch 'Get-CimInstance @(query|parameters)\)') { [void]$cimNoLimit.Add($codeFile.Name+':'+$n) }
    }
}
Assert (!$languageText.Count -and !$cimNoLimit.Count) ('no-language-text-cim-limits '+(@($languageText)+@($cimNoLimit) -join ','))

# AUDIT: A2-02 - all 21 WinTunePro 19 profile definitions have a place in the window: 15 menu profiles through
# the v19 map, the catalog-only ones, and the planning profiles comprehensive and extreme-lab as previews that
# the executor refuses, as the v19 publication gate did.
$profileIds=@(Get-Wtp20ProfileCatalog | ForEach-Object { [string]$_.Id })
$definitionIds=@(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'data\v18\profiles') -File -Filter '*.json' | ForEach-Object BaseName)
$legacyMap=@((Get-Content -LiteralPath (Join-Path $PSScriptRoot 'data\v18\legacy-profile-map.json') -Raw -Encoding UTF8 | ConvertFrom-Json).profiles)
$previewOnly=@(Get-Wtp20PreviewOnlyProfiles)
$refusals=@(foreach ($id in $previewOnly) {
    try { Invoke-Wtp20ProfileApply -Profile $id -HostConsent -Consent | Out-Null; 'applied' } catch { $_.Exception.Message }
})
$comprehensivePreview=Invoke-Wtp20ProfilePreview -Profile 'comprehensive' -Language 'en'
Assert ($definitionIds.Count -eq 21 -and !@($definitionIds | Where-Object { $_ -notin $profileIds }).Count -and $legacyMap.Count -eq 15 -and
    !@($legacyMap | Where-Object { [string]$_.catalogProfile -notin $profileIds }).Count -and ($previewOnly -join ',') -eq 'ultra-debloat,comprehensive,extreme-lab' -and
    ($refusals -join ',') -eq 'profile_not_executable,profile_not_executable,profile_not_executable' -and $comprehensivePreview) ('profiles-v19-reconciled '+($refusals -join ','))

# AUDIT: MIG-12 - step 10: engine source files must be free of Polish characters;
# the catalogs supply the same texts through the exported helpers in both languages.
$polishPattern='[\u0105\u0107\u0119\u0142\u0144\u00f3\u015b\u017a\u017c\u0104\u0106\u0118\u0141\u0143\u00d3\u015a\u0179\u017b]'
$polishEngine=@(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'engine') -Recurse -File |
    Where-Object Extension -in @('.ps1','.psm1','.psd1') |
    Select-String -Pattern $polishPattern -Encoding UTF8 |
    ForEach-Object { $_.Filename+':'+$_.LineNumber })
Assert (!$polishEngine.Count) ('engine-texts-in-catalogs '+(@($polishEngine | Select-Object -First 8) -join ','))
$engineTexts=& $nativeModule {
    Import-Wtp20Component Engine.V18
    @(
        (Get-Wtp18ReasonText -Reason 'profile.safe.baseline' -Language 'pl'),
        (Get-Wtp18ReasonText -Reason 'profile.safe.baseline' -Language 'en'),
        (Get-Wtp19VerdictLabel -Value 'Improved' -Language 'pl'),
        (Get-Wtp19VerdictLabel -Value 'NoMeasurableChange' -Language 'en')
    )
}
Assert ($engineTexts[0] -eq 'Profil bezpieczny jest bazą: niskie ryzyko i pełny rollback.' -and
    $engineTexts[1] -eq 'Safe profile is the baseline: low risk and full rollback.' -and
    $engineTexts[2] -eq 'Poprawa' -and $engineTexts[3] -eq 'No measurable change') ('engine-texts-from-catalogs '+($engineTexts -join '|'))

# AUDIT: A2-10 - an FPS capture carries the game session it belongs to. The saved list returns it,
# the window passes the running session to the capture, and the input shape reads it back.
$frameDocument=[pscustomobject]@{SchemaVersion='wtp20.frames/1';Measured=$true;ProcessName='game';DurationSec=30;Phase='before'
    SessionId='session-1';Column='MsBetweenPresents';CsvSha256='AA';AvgFps=60;OnePercentLow=50;PointOneLow=40}
$frameInput=& $nativeModule { param($document) ConvertTo-Wtp20FrameInput $document } $frameDocument
$captureSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Gaming.ps1') -Raw -Encoding UTF8
$commandSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Commands.ps1') -Raw -Encoding UTF8
$flowSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Workflows.ps1') -Raw -Encoding UTF8
Assert ($frameInput.SessionId -eq 'session-1' -and $captureSource -match 'Add-Member SessionId' -and
    $captureSource -match 'SessionId=\$SessionId' -and $commandSource -match '-SessionId \$sessionId' -and
    $flowSource -match 'SessionId=\$sessionId') ('restored-capture-session '+$frameInput.SessionId)

# AUDIT: N8 - the beta 14 audit checks live in their own file (each test file stays under 800 lines).
. (Join-Path $PSScriptRoot 'Test-Engine.Beta14.ps1')
