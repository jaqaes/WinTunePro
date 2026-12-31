# Checks of the beta 14 fixes from the beta 13 pre-release audit.
# AUDIT: W1 W2 W3 W5 W6 S3 S4 S7 S10 S11 N1 N2 N3 N4 N5 N6 N7 N8 B14-P2 B14-P3 - test side of the audit fixes.
# Test-Engine.Restored.ps1 dot-sources this file. Nothing here
# changes the system; the link check uses a junction in a temporary folder that is removed again.

$b14Read={ param($Relative) Get-Content -LiteralPath (Join-Path $PSScriptRoot $Relative) -Raw -Encoding UTF8 }

# B14-P3: Maximum and Ultra set the trigger-started services to Disabled; WSearch, DoSvc, WpnService,
# the print spooler and the Xbox services are never on the Disabled lists.
$disabledSets=& $nativeModule { Get-Wtp20DebloatDisabledServices }
Assert (@($disabledSets.Always) -contains 'DiagTrack' -and @($disabledSets.Always) -contains 'dmwappushservice' -and
    (@($disabledSets.Optional) -join ',') -eq 'lfsvc,WerSvc' -and
    !@(@($disabledSets.Always)+@($disabledSets.Optional) | Where-Object { $_ -in @('WSearch','DoSvc','WpnService','Spooler','XblAuthManager','XboxGipSvc') }).Count) 'b14-disabled-service-lists'
$b14Items=@($debloatScan.Plan.Items)
$b14Always=@($b14Items | Where-Object { $_.Kind -eq 'service' -and $_.Name -in @($disabledSets.Always) })
$b14Optional=@($b14Items | Where-Object { $_.Kind -eq 'servicedisable' })
Assert (!@($b14Always | Where-Object { [string]$_.En -notmatch 'Disabled, stopped' }).Count -and
    !@($b14Optional | Where-Object { $_.Mode -ne 'optional' -or !$_.Preselect -or $_.Name -notin @($disabledSets.Optional) }).Count -and
    !@($b14Items | Where-Object { !$_.PSObject.Properties['Preselect'] -or ($_.Preselect -and $_.Mode -ne 'optional') }).Count) ('b14-maximum-plan-disables '+$b14Always.Count+'/'+$b14Optional.Count)

# S9 N10: SharedAccess is skipped with Hyper-V or WSL; WpcMonSvc (Microsoft Family) is a choice.
$b14Facts=[pscustomobject]@{Xbox=$false;Biometric=$false;Touch=$false;Sensors=$false;Imaging=$false;SmartCard=$false;Domain=$false;Printers=$false;Virtualization=$true}
$b14Rules=Get-Wtp20DebloatServiceRules -Facts $b14Facts
Assert ($b14Rules['SharedAccess'].Mode -eq 'skip' -and $rulesNone['SharedAccess'].Mode -eq 'optional' -and $b14Rules['WpcMonSvc'].Mode -eq 'optional') 'b14-service-rules-virtualization-family'

# W4 S1 S2 S6 S8 N9 N10 N11: the classic executor parts that the engine tests can only read.
$b14Plan=& $b14Read 'classic\DebloatPlan.ps1'
$b14Services=& $b14Read 'classic\DebloatServices.ps1'
Assert ($b14Services -match 'function Invoke-DebloatServiceChange' -and $b14Services -match "return 'protected'" -and
    $b14Services -match 'Get-WtpTaskPrograms' -and $b14Plan -match 'Get-WtpTaskPrograms' -and (& $b14Read 'classic\DebloatEvidence.ps1') -match "PSObject\.Properties\['Execute'\]" -and $b14Services -notmatch 'ForEach-Object \{ \[string\]\$_\.Execute' -and $b14Services -match 'function Write-DebloatSummary' -and
    $b14Services -match 'function Get-DebloatTally' -and $b14Services -match 'function Get-DebloatUserServiceTemplates' -and
    $b14Services -match 'AUDIT: N11' -and $b14Plan -match "if \(\`$name -eq 'ToastEnabled'\) \{ \`$regMode = 'optional'" -and
    $b14Plan -match "-like 'FamilySafety\*'\) \{ \`$taskMode = 'optional'" -and $b14Plan -match 'Test-Wtp20DebloatPolicyEdition' -and
    $b14Plan -match "throw 'debloat_catalog_changed'") 'b14-classic-debloat-parts'

# B14-P2: messengers, cloud, launchers and background helpers start ticked; browsers and the programs
# with mouse, lighting and fan settings do not. W5 W7: vendor tasks and autostart are classified.
$b14Groups=& $nativeModule { @('chrome','discord','OneDrive','Teams','lghub','iCUE','SomeHelper') | ForEach-Object { Get-Wtp20DebloatAppGroup -Name $_ } }
$b14Vendor=& $nativeModule { @('GoogleUpdateTaskMachineUA','\Lenovo\ImController\Plugin','LGHUB Agent','Spotify','Discord "C:\Users\u\AppData\Local\Discord\Update.exe" --processStart Discord.exe') | ForEach-Object { Get-Wtp20DebloatVendorClass -Text $_ } }
Assert (($b14Groups -join ',') -eq 'browser,launcher,cloud,messenger,peripheral,peripheral,background' -and
    ($b14Vendor -join ',') -eq 'updater,updater,hardware,app,app') ('b14-app-groups '+($b14Groups -join ',')+' | '+($b14Vendor -join ','))

# S7: every OEM preset names its hardware services; they are part of the allowlist, never ticked in
# advance, and carry the warning. The add-ons (RGB, diagnostics) stay tickable.
$b14Oem=@(Get-Wtp20OemPresets)
$b14OemOk=$b14Oem.Count -eq 5
foreach ($preset in $b14Oem) {
    if (!@($preset.Hardware).Count -or @(@($preset.Hardware) | Where-Object { $_ -notin @($preset.Services) }).Count) { $b14OemOk=$false }
}
$b14Hardware=@($b14Oem | ForEach-Object { @($_.Hardware) })
$b14Want=@('ATKGFNEXSrv','ArmouryCrateService','Micro Star SCM','HotKeyServiceUWP','HPWMISvc','ImControllerService','LenovoVantageService')
$b14Removal=& $b14Read 'RemovalSets.ps1'
Assert ($b14OemOk -and !@($b14Want | Where-Object { $_ -notin $b14Hardware }).Count) 'b14-oem-hardware-services'
Assert ('Mystic_Light_Service' -notin $b14Hardware -and 'SupportAssistAgent' -notin $b14Hardware -and
    $b14Removal -match 'Selected=\(\$hit -and !\$hardware\)' -and $b14Removal -match "'oemHardwareService'") 'b14-oem-hardware-unticked'
# S10: the Xbox sign-in packages are hidden with the Xbox app and carry a warning otherwise.
Assert ($b14Removal -match "Microsoft\.XboxIdentityProvider','Microsoft\.Xbox\.TCUI','Microsoft\.GamingApp'" -and
    $b14Removal -match 'if \(\$xbox\) \{ continue \}' -and $b14Removal -match "'appxXboxSignIn'") 'b14-appx-xbox-sign-in'

# S3 S5 W2: every code the program throws has a text in both catalogs (the self-test's own codes and
# three internal control-flow codes excepted), and the new window texts exist in both languages.
$b14Pl=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'pl-PL.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$b14En=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'en-US.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$b14Has={ param($Catalog,$Key) [bool]($Catalog.PSObject.Properties[$Key] -or ($Catalog.PSObject.Properties['powerMessages'] -and $Catalog.powerMessages.PSObject.Properties[$Key])) }
$b14Codes=@(Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File | Where-Object { $_.Extension -in @('.ps1','.psm1') -and $_.Name -notlike 'Test-*' -and $_.Name -notin @('App.SelfTest.ps1','Run-Tests.ps1') } | ForEach-Object {
    foreach ($match in [regex]::Matches([IO.File]::ReadAllText($_.FullName),"throw\s+\(?\s*['""]([a-z][a-z0-9_]+)['""]")) { $match.Groups[1].Value }
} | Sort-Object -Unique | Where-Object { $_ -notin @('test_output_required','startup_skip','counter_empty') })
$b14Missing=@($b14Codes | Where-Object { !(& $b14Has $b14Pl $_) -or !(& $b14Has $b14En $_) })
Assert (!$b14Missing.Count) ('b14-error-codes-translated '+(@($b14Missing | Select-Object -First 8) -join ','))
$b14Keys=@('debloatServiceModes','debloat_journal_decision','debloatJournalQuestion','debloatJournal_adopt','debloatJournal_archive','debloatJournal_backup',
    'debloatJournalReason_owner','debloatJournalReason_missing','debloatJournalReason_damaged','appxXboxSignIn','oemHardwareService')
Assert (!@($b14Keys | Where-Object { !([string]$b14Pl.$_) -or !([string]$b14En.$_) -or [string]$b14Pl.$_ -eq [string]$b14En.$_ }).Count) 'b14-window-texts'

# W1: the timed digest covers the startup types only, not whether a service runs right now.
$b14Running=@([pscustomobject]@{Name='probe';Start=3;Delayed=$false;WasRunning=$true})
$b14Stopped=@([pscustomobject]@{Name='probe';Start=3;Delayed=$false;WasRunning=$false})
$b14Auto=@([pscustomobject]@{Name='probe';Start=2;Delayed=$false;WasRunning=$false})
Assert ((Get-Wtp20TimedPlanHash -Minutes 30 -Items $b14Running) -ceq (Get-Wtp20TimedPlanHash -Minutes 30 -Items $b14Stopped) -and
    (Get-Wtp20TimedPlanHash -Minutes 30 -Items $b14Running) -cne (Get-Wtp20TimedPlanHash -Minutes 30 -Items $b14Auto)) 'b14-timed-hash-ignores-running-state'

# W2 W3 W6: the journal decision travels from the window, a restore point counts only when it is new,
# and duplicate checks look only at open journal entries.
$b14Journal=& $b14Read 'classic\DebloatJournal.ps1'
$b14Ui=& $b14Read 'SuiteUi.ps1'
$b14Tools=& $b14Read 'Suite.Tools.ps1'
$b14Restore=& $b14Read 'classic\RestorePoint.ps1'
Assert ($b14Journal -match "throw \('debloat_journal_decision:'" -and $b14Journal -match 'function Test-DebloatEntryOpen' -and
    $b14Ui -match 'function Request-Wtp20JournalDecision' -and $b14Tools -match 'JournalDecision' -and
    $b14Restore -match 'SequenceNumber -gt') 'b14-journal-and-restore-point'

# S4: documents are listed but not runtime files; Git keeps the bytes.
Assert (!(Test-Wtp20RuntimeEntry 'README.md') -and !(Test-Wtp20RuntimeEntry 'docs/RELEASE.txt') -and !(Test-Wtp20RuntimeEntry '.github/ISSUE_TEMPLATE/bug_report.md') -and
    (Test-Wtp20RuntimeEntry 'Start-WinTunePro.bat') -and (Test-Wtp20RuntimeEntry 'v20/Engine.psm1') -and (Test-Wtp20RuntimeEntry 'v20/pl-PL.json') -and
    ((Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) '.gitattributes') -Encoding UTF8) -contains '* -text')) 'b14-runtime-entries'

# S11: a plain file or folder is not a link; a junction is.
$b14Temp=Join-Path ([IO.Path]::GetTempPath()) ('wtp-b14-'+[guid]::NewGuid().ToString('N'))
$b14Target=Join-Path $b14Temp 'target'
$b14Junction=Join-Path $b14Temp 'junction'
$b14File=Join-Path $b14Target 'file.txt'
try {
    [void][IO.Directory]::CreateDirectory($b14Target)
    [IO.File]::WriteAllText($b14File,'x')
    $null=& cmd.exe /d /c mklink /J "$b14Junction" "$b14Target" 2>&1
    Assert (!(Test-Wtp20LinkPoint $b14File) -and !(Test-Wtp20LinkPoint $b14Target) -and (Test-Wtp20LinkPoint $b14Junction) -and
        !(Test-Wtp20LinkPoint (Join-Path $b14Temp 'missing'))) 'b14-link-point'
} finally {
    if (Test-Path -LiteralPath $b14Junction) { [IO.Directory]::Delete($b14Junction) }
    if (Test-Path -LiteralPath $b14Temp) { Remove-Item -LiteralPath $b14Temp -Recurse -Force }
}

# N1 N2 N3 N4 N5 N6 N7: the small fixes.
$b14Report=& $b14Read 'engine\Report.ps1'
$b14Revision=& $nativeModule { Get-Wtp20WindowsBuildRevision }
$b14Scrub=& $nativeModule { Protect-Wtp20HealthText -Text '{"SerialNumber": "ABC123", "Name": "x"}' }
Assert ($b14Report -notmatch '19\.0\.0 Report' -and $b14Report -match '<title>\$reportTitle</title>' -and
    [string]$b14Revision -match '^\d+\.\d+$' -and !(Get-Module Engine).ExportedFunctions.ContainsKey('Get-Wtp20WindowsBuild') -and
    (& $b14Read 'classic\UiText.ps1') -notmatch 'Write-WtpConsole -Object' -and
    ([regex]::Matches((& $b14Read 'shared\GameApps.ps1'),'-Raw -Encoding UTF8 -ErrorAction SilentlyContinue')).Count -ge 2 -and
    $b14Scrub -eq '{"SerialNumber": "%SERIAL%", "Name": "x"}') ('b14-small-fixes '+$b14Revision)
$b14Elevated=& $b14Read 'Elevated.ps1'
$b14Rollback=& $b14Read 'shared\ClassicRollback.ps1'
Assert ($b14Elevated -match 'GetFinalPathNameByHandleW' -and $b14Elevated -match 'IO\.FileMode\]::CreateNew' -and $b14Elevated -notmatch 'Write-Wtp20Json \$reply' -and
    $b14Rollback -match '\$keepProtection = \$true' -and $b14Rollback -match "-Status 'Skipped'") 'b14-elevated-reply-and-defender-undo'

# AUDIT: N8 - every script under v20 has a BOM or is plain ASCII, and no script mixes line endings.
$b14Encoding=@(Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File | Where-Object { $_.Extension -in @('.ps1','.psm1','.psd1') } | ForEach-Object {
    $bytes=[IO.File]::ReadAllBytes($_.FullName)
    $bom=$bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $ascii=!@($bytes | Where-Object { $_ -gt 127 } | Select-Object -First 1).Count
    $text=[Text.Encoding]::UTF8.GetString($bytes)
    $mixed=$text.Contains("`r`n") -and [regex]::IsMatch($text,"(?<!`r)`n")
    if ((!$bom -and !$ascii) -or $mixed) { $_.Name }
})
Assert (!$b14Encoding.Count) ('b14-script-encoding '+(@($b14Encoding | Select-Object -First 8) -join ','))
# AUDIT: A01 A02 A03 A04 A05 A06 A07 A08 A09 A10 - the checks of the fixes after the verification of the RC 3 audit fixes.
. (Join-Path $PSScriptRoot 'Test-Engine.Release.ps1')
