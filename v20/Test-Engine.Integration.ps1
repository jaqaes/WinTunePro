# Integration checks of Test-Engine.ps1: suite operations, window wiring, measurement, package parts (AUDIT: MIG-11). Test-Engine.ps1 dot-sources this file; run Test-Engine.ps1.

$suiteGuidBefore=(@(Get-Wtp20PowerPlans | Where-Object Active)[0].Guid)
$suiteService=Get-Service -Name SysMain -ErrorAction SilentlyContinue
$suiteTypeBefore=$(if ($suiteService) { [string]$suiteService.StartType } else { '' })
$suiteStatusBefore=$(if ($suiteService) { [string]$suiteService.Status } else { '' })
Reject { Invoke-Wtp20SuiteOp -Operation 'debloat-apply' -Argument 'standard' } 'suite-consent-debloat-apply'
Reject { Invoke-Wtp20SuiteOp -Operation 'privacy-apply' } 'suite-consent-privacy-apply'
Reject { Invoke-Wtp20SuiteOp -Operation 'hardening-apply' } 'suite-consent-hardening-apply'
Reject { Invoke-Wtp20SuiteOp -Operation 'shell-clear' } 'suite-consent-shell-clear'
Reject { Invoke-Wtp20SuiteOp -Operation 'shell-taskbar' } 'suite-consent-shell-taskbar'
Reject { Invoke-Wtp20SuiteOp -Operation 'shell-start' } 'suite-consent-shell-start'
Reject { Invoke-Wtp20SuiteOp -Operation 'shell-restore' } 'suite-consent-shell-restore'
Reject { Invoke-Wtp20SuiteOp -Operation 'power-backup' } 'suite-consent-power-backup'
Reject { Invoke-Wtp20SuiteOp -Operation 'apps-install' } 'suite-consent-apps-install'
Reject { Invoke-Wtp20SuiteOp -Operation 'apps-export' } 'suite-consent-apps-export'
Reject { Invoke-Wtp20SuiteOp -Operation 'backup-run' -Argument 'C:\Users\Public' } 'suite-consent-backup-run'
$suiteShutdownConsent=$false
try { Invoke-Wtp20SuiteOp -Operation 'shutdown' -Argument 'schedule' | Out-Null } catch { $suiteShutdownConsent=$_.Exception.Message -eq 'consent_required' }
Assert $suiteShutdownConsent 'suite-shutdown-consent-code'
Reject { Invoke-Wtp20SuiteOp -Operation 'not-a-real-op' } 'suite-unknown-op'
$suiteScan=Invoke-Wtp20SuiteOp -Operation 'debloat-scan' -Argument 'standard'
Assert ($suiteScan.SchemaVersion -eq 'wtp20.suite/1' -and (Format-Wtp20SuiteText -Result $suiteScan -Language 'pl') -match 'standard') 'suite-debloat-scan'
Assert ((Format-Wtp20SuiteText -Result (Get-Wtp20DebloatScan -Tier 'aggressive') -Language 'en') -match 'aggressive') 'suite-debloat-aggressive'
if ($suiteService) {
    $suiteServiceAfter=Get-Service -Name SysMain
    Assert (([string]$suiteServiceAfter.StartType -eq $suiteTypeBefore) -and ([string]$suiteServiceAfter.Status -eq $suiteStatusBefore)) 'suite-scan-leaves-sysmain'
} else { Assert $true 'suite-scan-leaves-sysmain' }
Assert (@(Get-Wtp20PrivacyCatalog).Count -eq 8) 'suite-privacy-catalog'
Assert (@((Get-Wtp20DebloatTierTable).Keys).Count -eq 4) 'suite-debloat-tiers'
# AUDIT: P0-05 - durations offered per tier; the executor checks the same table.
Assert ((Test-Wtp20DebloatDuration -Tier 'standard' -Persist $false) -and !(Test-Wtp20DebloatDuration -Tier 'standard' -Persist $true) -and
    (Test-Wtp20DebloatDuration -Tier 'aggressive' -Persist $false) -and (Test-Wtp20DebloatDuration -Tier 'aggressive' -Persist $true) -and
    !(Test-Wtp20DebloatDuration -Tier 'maximum' -Persist $false) -and (Test-Wtp20DebloatDuration -Tier 'maximum' -Persist $true) -and
    !(Test-Wtp20DebloatDuration -Tier 'ultra' -Persist $false) -and (Test-Wtp20DebloatDuration -Tier 'ultra' -Persist $true) -and
    !(Test-Wtp20DebloatDuration -Tier 'nope' -Persist $true)) 'debloat-durations'
# AUDIT: DB-07 DB-10 - removed from every tier.
$debloatAll=@((Get-Wtp20DebloatTierTable).Values | ForEach-Object { @($_.Services)+@($_.Apps) })
Assert (($debloatAll -notcontains 'FontCache3.0.0.0') -and ($debloatAll -notcontains 'msedgewebview2')) 'debloat-catalog-removals'
# AUDIT: P0-05 D-09 - the approved-plan hash ignores order and case and changes with the list or duration.
$debloatHash=Get-Wtp20DebloatPlanHash -Tier 'aggressive' -Persist $true -Keys @('service|SysMain','task|\A\b')
Assert (($debloatHash -ceq (Get-Wtp20DebloatPlanHash -Tier 'Aggressive' -Persist $true -Keys @('TASK|\a\B','service|sysmain'))) -and
    ($debloatHash -cne (Get-Wtp20DebloatPlanHash -Tier 'aggressive' -Persist $false -Keys @('service|SysMain','task|\A\b'))) -and
    ($debloatHash -cne (Get-Wtp20DebloatPlanHash -Tier 'aggressive' -Persist $true -Keys @('service|SysMain'))) -and $debloatHash -match '^[0-9A-F]{64}$') 'debloat-plan-hash'
# AUDIT: D-09 - Privacy, Appx and OEM: the hash covers ids and their state, not order or case; the
# executor refuses a request without the plan, with another hash, other ids or a changed state.
$selA=@([pscustomobject]@{Id='Tips';State='unset'},[pscustomobject]@{Id='copilot';State='value:1'})
$selB=@([pscustomobject]@{Id='copilot';State='value:1'},[pscustomobject]@{Id='tips';State='unset'})
$selC=@([pscustomobject]@{Id='copilot';State='value:0'},[pscustomobject]@{Id='tips';State='unset'})
Assert ((Get-Wtp20SelectionPlanHash -Operation privacy -Items $selA) -ceq (Get-Wtp20SelectionPlanHash -Operation privacy -Items $selB) -and
    (Get-Wtp20SelectionPlanHash -Operation privacy -Items $selA) -cne (Get-Wtp20SelectionPlanHash -Operation privacy -Items $selC) -and
    (Get-Wtp20SelectionPlanHash -Operation privacy -Items $selA) -cne (Get-Wtp20SelectionPlanHash -Operation oem-apply -Items $selA)) 'selection-plan-hash'
$selectionCodes=& $nativeModule {
    function Test-Wtp20ForeignAdmin { $false }
    $request=New-Wtp20SelectionRequest -Operation privacy -Items (Get-Wtp20SelectionState -Operation privacy -Ids @('tips','advertise'))
    $ok=try { Assert-Wtp20SelectionPlan -Operation privacy -Argument $request; 'ok' } catch { $_.Exception.Message }
    $missing=try { Assert-Wtp20SelectionPlan -Operation privacy -Argument @{Ids=@('tips')}; 'ok' } catch { $_.Exception.Message }
    $otherIds=try { Assert-Wtp20SelectionPlan -Operation privacy -Argument @{Ids=@('tips','telemetry');Known=$request.Known;PlanHash=$request.PlanHash}; 'ok' } catch { $_.Exception.Message }
    $forged=@($request.Known | ForEach-Object { [pscustomobject]@{Id=$_.Id;State='value:forged'} })
    $changed=try { Assert-Wtp20SelectionPlan -Operation privacy -Argument @{Ids=$request.Ids;Known=$forged;PlanHash=(Get-Wtp20SelectionPlanHash -Operation privacy -Items $forged)}; 'ok' } catch { $_.Exception.Message }
    $badHash=try { Assert-Wtp20SelectionPlan -Operation privacy -Argument @{Ids=$request.Ids;Known=$request.Known;PlanHash=('0'*64)}; 'ok' } catch { $_.Exception.Message }
    function Test-Wtp20ForeignAdmin { $true }
    $foreign=try { Assert-Wtp20SelectionPlan -Operation privacy -Argument $request; 'ok' } catch { $_.Exception.Message }
    $plain=try { Invoke-Wtp20SuiteOp -Operation privacy-apply -Argument @('tips') -HostConsent -Consent; 'started' } catch { $_.Exception.Message }
    $appx=try { Invoke-Wtp20SuiteOp -Operation appx-remove -Argument @('Microsoft.BingNews') -HostConsent -Consent; 'started' } catch { $_.Exception.Message }
    @($ok,$missing,$otherIds,$changed,$badHash,$foreign,$plain,$appx) -join ','
}
Assert ($selectionCodes -eq 'ok,selection_plan_required,selection_plan_changed,selection_plan_changed,selection_plan_changed,foreign_admin_user_scope,selection_plan_required,selection_plan_required') ('selection-plan-executor-refuses '+$selectionCodes)
$oemCandidates=@((& $nativeModule { Get-Wtp20RemovalCandidates -Kind oem }).Candidates)
Assert (!@($oemCandidates | Where-Object { [string]$_.State -notlike 'start:*' }).Count) ('selection-candidates-carry-state '+$oemCandidates.Count)
# AUDIT: DB-01 DB-02 DB-03 DB-04 DB-05 DB-06 DB-08 DB-09 - rules follow the device facts.
$debloatNone=[pscustomobject]@{Xbox=$false;Biometric=$false;Touch=$false;Sensors=$false;Imaging=$false;SmartCard=$false;Domain=$false;Printers=$false}
$debloatAllFacts=[pscustomobject]@{Xbox=$true;Biometric=$true;Touch=$true;Sensors=$true;Imaging=$true;SmartCard=$true;Domain=$true;Printers=$true}
$rulesNone=Get-Wtp20DebloatServiceRules -Facts $debloatNone
$rulesAll=Get-Wtp20DebloatServiceRules -Facts $debloatAllFacts
Assert (!$rulesNone['XblAuthManager'] -and !$rulesNone['Spooler'] -and $rulesNone['SharedAccess'].Mode -eq 'optional' -and $rulesNone['icssvc'].Mode -eq 'optional' -and
    $rulesNone['WpnService'].Mode -eq 'optional' -and $rulesNone['WSearch'].Mode -eq 'note' -and $rulesNone['DoSvc'].Mode -eq 'note') 'debloat-rules-plain-pc'
Assert (@(@('XblAuthManager','XboxGipSvc','WbioSrvc','TabletInputService','SensorService','SCardSvr','WebClient','CscService','Spooler','PrintNotify','stisvc') |
    Where-Object { !$rulesAll[$_] -or $rulesAll[$_].Mode -ne 'skip' }).Count -eq 0) 'debloat-rules-device-skips'
Assert ((@(Get-Wtp20DebloatLaunchers) -contains 'steam') -and (@(Get-Wtp20DebloatLaunchers) -contains 'discord')) 'debloat-launchers'
$debloatScan=Get-Wtp20DebloatScan -Tier 'maximum' -Language 'en'
Assert ($debloatScan.Plan.SchemaVersion -eq 'wtp20.debloat-plan/1' -and $debloatScan.Plan.Persist -and
    @($debloatScan.Plan.Items | Where-Object { $_.Kind -eq 'service' -and $_.Name -in @('FontCache3.0.0.0') }).Count -eq 0 -and
    @($debloatScan.Plan.Items | Where-Object { [string]$_.Key -notmatch '^(service|servicedisable|process|task|reg|run|startup|vendortask|uwptask|userservice|info)\|' }).Count -eq 0) 'debloat-plan-shape'
# AUDIT: D-20 - one full hash per process; each later Engine import compares size and write time.
$packageRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')).TrimEnd('\')
$packageCache=[AppDomain]::CurrentDomain.GetData('WinTunePro20.PackageCheck|'+$packageRoot.ToLowerInvariant()+'|engine')
Assert ($null -ne $packageCache -and $packageCache.ContainsKey('v20\Engine.psm1') -and $packageCache.ContainsKey('SHA256.json')) 'package-check-once'
# AUDIT: P0-09 - another administrator's UAC: machine-wide operations run, account settings stop.
$engineModule=Get-Module Engine
$foreignNames=@('WTP20_FOREIGN_ADMIN','WTP20_OWNER_SID','WTP20_OWNER_LOCALAPPDATA')
try {
    [Environment]::SetEnvironmentVariable('WTP20_FOREIGN_ADMIN','1','Process')
    [Environment]::SetEnvironmentVariable('WTP20_OWNER_SID','S-1-5-21-1-2-3-1001','Process')
    [Environment]::SetEnvironmentVariable('WTP20_OWNER_LOCALAPPDATA',(Join-Path ([IO.Path]::GetTempPath()) 'wtp20-owner'),'Process')
    $scopeResult={ param($o,$a) try { & $engineModule { param($x,$y) Assert-Wtp20ForeignAdminScope -Operation $x -Argument $y } $o $a; 'ok' } catch { $_.Exception.Message } }
    Assert ((& $scopeResult 'appx-remove' @{}) -eq 'foreign_admin_user_scope' -and (& $scopeResult 'automation-install' @{}) -eq 'foreign_admin_user_scope' -and
        (& $scopeResult 'hardening' @{}) -eq 'ok' -and (& $scopeResult 'power-preset' @{}) -eq 'ok') 'foreign-admin-operations'
    Assert ((& $scopeResult 'debloat' @{PlanItems=@('service|sysmain','process|steam')}) -eq 'ok' -and
        (& $scopeResult 'debloat' @{PlanItems=@('run|hkcu:\software\microsoft\windows\currentversion\run\x')}) -eq 'foreign_admin_user_scope') 'foreign-admin-debloat-keys'
    Assert ((& $engineModule { Get-Wtp20StatePath 'x' }) -like '*wtp20-owner\WinTunePro\v20-preview\x' -and (& $engineModule { Get-Wtp20OwnerSid }) -eq 'S-1-5-21-1-2-3-1001') 'foreign-admin-owner-state'
} finally { foreach ($name in $foreignNames) { [Environment]::SetEnvironmentVariable($name,$null,'Process') } }
Assert (!(& $engineModule { Test-Wtp20ForeignAdmin }) -and (& $engineModule { Get-Wtp20ElevatedTimeLimit -Operation 'sessions' }) -eq 120) 'elevated-time-limit'
# AUDIT: D-11 SC-01 - the startup list is the Task Manager one, with on/off state and no tasks.
$startupNow=Get-Wtp20StartupList
Assert ($startupNow.PSObject.Properties['Enabled'] -and [int]$startupNow.Enabled -le [int]$startupNow.Count -and
    @($startupNow.Items | Where-Object { $_.Source -notin @('RegistryRun','StartupFolder') }).Count -eq 0) 'startup-task-manager-list'
# AUDIT: D-12 SC-02 - another antivirus counts as protection; only "none on" costs points.
$avScore=Get-Wtp20Score @([pscustomobject]@{Id='antivirus';Status='measured';Value=[pscustomobject]@{Protected=$true;Names=@('Other AV')}})
$noAvScore=Get-Wtp20Score @([pscustomobject]@{Id='antivirus';Status='measured';Value=[pscustomobject]@{Protected=$false;Names=@()}})
Assert ($avScore.Score -eq 100 -and $noAvScore.Score -eq 90) 'score-antivirus'
$avNow=$null; try { $avNow=Get-Wtp20Antivirus } catch { $avNow=$_.Exception.Message }
Assert (($avNow -is [string] -and $avNow -eq 'antivirus_unreadable') -or ($avNow.PSObject.Properties['Protected'] -and $avNow.Protected -is [bool])) 'antivirus-read'
# AUDIT: SC-05 RC2-01 - available memory, not a working-set sum; CPU load and free memory change from
# second to second, so they stay readings and never move the score.
foreach ($load in @(0,12,22,90,100)) {
    $rating=Get-Wtp20Score @([pscustomobject]@{Id='restart';Status='measured';Value=$false},
        [pscustomobject]@{Id='memoryAvailable';Status='measured';Value=(100-$load)},
        [pscustomobject]@{Id='cpu';Status='measured';Value=$load})
    Assert ($rating.Score -eq 100 -and $rating.Total -eq 1) ('transient-score-'+$load)
}
# AUDIT: Z-10 - vendor by PCI id; VRAM from qwMemorySize when the driver writes it.
$hardwareNow=Get-Wtp20Hardware
Assert ($hardwareNow.IsLaptop -is [bool] -and @($hardwareNow.Gpus | Where-Object { $_.Vendor -notin @('NVIDIA','AMD','Intel','Microsoft','other') }).Count -eq 0) 'hardware-read'
# AUDIT: SC-04 D-01 - live telemetry takes the sampler's 10-second CPU average when it is fresh.
$now=[DateTime]::UtcNow
$history=@(1..10 | ForEach-Object { [pscustomobject]@{Ticks=$now.Ticks;Value=10*$_} })
$history+=@([pscustomobject]@{Ticks=$now.AddSeconds(-11).Ticks;Value=0})
$syncFixture=[hashtable]::Synchronized(@{CpuAt=$now.Ticks;HistCpu=$history})
Assert ((Get-Wtp20SamplerCpuAverage -Sync $syncFixture) -eq 55 -and $null -eq (Get-Wtp20SamplerCpuAverage -Sync ([hashtable]::Synchronized(@{CpuAt=0L;HistCpu=$history})))) 'sampler-cpu-average'
# AUDIT: RC2-04 - at the 4-second cadence two readings in 10 s still give the average; one does not.
$quietHistory=@([pscustomobject]@{Ticks=$now.AddSeconds(-5).Ticks;Value=20},[pscustomobject]@{Ticks=$now.AddSeconds(-1).Ticks;Value=40})
Assert ((Get-Wtp20SamplerCpuAverage -Sync ([hashtable]::Synchronized(@{CpuAt=$now.AddSeconds(-1).Ticks;HistCpu=$quietHistory}))) -eq 30 -and
    $null -eq (Get-Wtp20SamplerCpuAverage -Sync ([hashtable]::Synchronized(@{CpuAt=$now.AddSeconds(-1).Ticks;HistCpu=@($quietHistory[1])}))) -and
    $null -eq (Get-Wtp20SamplerCpuAverage -Sync ([hashtable]::Synchronized(@{CpuAt=$now.AddSeconds(-7).Ticks;HistCpu=$quietHistory})))) 'sampler-cpu-average-quiet'
# AUDIT: D-02 D-03 D-21 - one native class; counters read through CIM in any Windows language.
$nativeType=& $engineModule { Initialize-Wtp20Native }
Assert ($nativeType.FullName -eq 'WinTunePro20.Native' -and $null -ne $nativeType::GpuTemperatures() -and $null -ne $nativeType::RefreshRates()) 'native-helper'
$cpuNow=& $engineModule { Read-Wtp20CpuSample }
Assert ($cpuNow.Load -ge 0 -and $cpuNow.Load -le 100) 'cpu-sample'
$liveSync=[hashtable]::Synchronized(@{})
$liveWorker=[PowerShell]::Create()
$liveAsync=$null
try {
    [void]$liveWorker.AddScript('param($m,$s) Import-Module $m -Force; Start-Wtp20Sampler -Sync $s').AddArgument((Join-Path $PSScriptRoot 'Engine.psm1')).AddArgument($liveSync)
    $liveAsync=$liveWorker.BeginInvoke()
    $liveDeadline=[DateTime]::UtcNow.AddSeconds(45)
    while ([DateTime]::UtcNow -lt $liveDeadline -and @($liveSync['HistCpu']).Count -lt 3) { Start-Sleep -Milliseconds 250 }
    Assert (@($liveSync['HistCpu']).Count -ge 3 -and $liveSync.ContainsKey('RamFree') -and $liveSync.ContainsKey('Heartbeat')) 'sampler-runs'
} finally {
    $liveSync.Stop=$true
    $stopDeadline=[DateTime]::UtcNow.AddSeconds(5)
    while ($liveAsync -and !$liveAsync.IsCompleted -and [DateTime]::UtcNow -lt $stopDeadline) { Start-Sleep -Milliseconds 100 }
    Assert ($liveAsync -and $liveAsync.IsCompleted) 'sampler-stops'
    $liveWorker.Dispose()
}
foreach ($suiteOp in @('privacy-read','spec','boot','oem-scan','hardening-read','users','backup-read','apps-read','automation','library','voice','games','causes')) {
    $suiteRow=Invoke-Wtp20SuiteOp -Operation $suiteOp
    Assert ($suiteRow.SchemaVersion -eq 'wtp20.suite/1' -and @($suiteRow.LinesPl).Count -gt 0 -and @($suiteRow.LinesEn).Count -gt 0) ('suite-read-'+$suiteOp)
}
# AUDIT: RC4-09 - the Causes result holds causes or the "no cause" line, never the console note
# "collecting signals" (it looked like a read still running).
$collectNotes=@(foreach ($catalog in 'Strings.Pl.ps1','Strings.En.ps1') {
    if ((Get-Content -LiteralPath (Join-Path $PSScriptRoot ('classic\'+$catalog)) -Raw -Encoding UTF8) -match "'rca\.collect'\s*=\s*'([^']+)'") { $Matches[1] }
})
$causesRead=Invoke-Wtp20SuiteOp -Operation causes
Assert ($collectNotes.Count -eq 2 -and @($causesRead.LinesPl).Count -and !@(@($causesRead.LinesPl)+@($causesRead.LinesEn) | Where-Object { $_ -in $collectNotes }).Count) 'rc4-causes-no-collect-note'
Assert ((@(Get-Wtp20PowerPlans | Where-Object Active)[0].Guid) -eq $suiteGuidBefore) 'suite-reads-keep-power-guid'
Reject { Format-Wtp20SuiteText -Result ([pscustomobject]@{SchemaVersion='nope'}) -Language 'pl' } 'suite-schema'
# AUDIT: RC2-05 RC2-07 RC2-11 RC2-12 - all checks below are read-only.
$summaryRc=& $engineModule {
    Get-RcDebloatSummary ([pscustomobject]@{Updated='2026-12-01T10:00:00Z';ServiceStartup=@(
        [pscustomobject]@{Name='A';Status='Pending';Evidence=[pscustomobject]@{Verification='verified'}},
        [pscustomobject]@{Name='B';Status='Pending';Evidence=[pscustomobject]@{Verification='mismatch';Actual='A';Expected='B'}},
        [pscustomobject]@{Name='C';Status='RolledBack'},
        [pscustomobject]@{Name='D';Status='RollbackFailed'},
        [pscustomobject]@{Name='E';Status='Pending'})})
}
Assert ($summaryRc.Open -and $summaryRc.Verified -eq 1 -and $summaryRc.Other -eq 1 -and $summaryRc.Unknown -eq 1 -and $summaryRc.Closed -eq 1 -and $summaryRc.Failed -eq 1 -and
    @($summaryRc.Kinds).Count -eq 1 -and $summaryRc.Kinds[0].Kind -eq 'ServiceStartup' -and $summaryRc.Kinds[0].Count -eq 1 -and @($summaryRc.Issues).Count -eq 3) 'rc2-journal-status'
# AUDIT: RC4-02 - the Appx recovery centre reads synthetic journals of this account only; no Windows change.
$appxDir=Join-Path ([IO.Path]::GetTempPath()) ('wtp-appx-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($appxDir)
try {
    $sidNow=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $appxRow={ param($n,$s,$at) [pscustomobject]@{Name=$n;PackageFamilyName=$n+'_8wekyb3d8bbwe';Scope='CurrentUser';Status=$s;CompletedAt=$at} }
    [IO.File]::WriteAllText((Join-Path $appxDir 'debloat-restore.json'),([pscustomobject]@{UserSid=$sidNow;RemovedAppx=@((& $appxRow 'Demo.Open' 'Removed' '2026-12-10T10:00:00Z'),(& $appxRow 'Demo.Failed' 'RemoveFailed' '2026-12-10T10:00:00Z'))} | ConvertTo-Json -Depth 5))
    [IO.File]::WriteAllText((Join-Path $appxDir 'debloat-restore-restored-20261201-100000.json'),([pscustomobject]@{UserSid=$sidNow;RemovedAppx=@((& $appxRow 'Demo.Manual' 'ManualRestoreRequired' '2026-12-01T09:00:00Z'))} | ConvertTo-Json -Depth 5))
    [IO.File]::WriteAllText((Join-Path $appxDir 'debloat-restore-restored-20261202-100000.json'),([pscustomobject]@{UserSid='S-1-5-21-1-2-3-999';RemovedAppx=@((& $appxRow 'Demo.Foreign' 'Removed' '2026-12-02T09:00:00Z'))} | ConvertTo-Json -Depth 5))
    $appxRows=@(Get-Wtp20AppxRecovery -Folder $appxDir -OwnerSid $sidNow)
    $appxText=($appxRows | ForEach-Object { $_.Name+'='+$_.Status+'@'+$_.StoreUri }) -join '|'
    Assert ($appxText -ceq 'Demo.Open=auto@ms-windows-store://pdp/?PFN=Demo.Open_8wekyb3d8bbwe|Demo.Manual=manual@ms-windows-store://pdp/?PFN=Demo.Manual_8wekyb3d8bbwe') ('rc4-appx-recovery '+$appxText)
    Assert ((& $engineModule { Get-Wtp20AppxStoreUri 'bad name&x' 'x y' }) -eq '') 'rc4-appx-store-link-safe'
} finally { Remove-Item -LiteralPath $appxDir -Recurse -Force -ErrorAction SilentlyContinue }
# AUDIT: RC4-03 - WinTunePro 19 autostart leftovers: the reason rules and a read-only scan; no Windows change.
$legacyCopy=Join-Path ([IO.Path]::GetTempPath()) ('WinTunePro19-'+[guid]::NewGuid().ToString('N')+'.ps1')
[IO.File]::WriteAllText($legacyCopy,'#')
try {
    $legacyCheck=& $engineModule { param($copy)
        $own=Join-Path $script:Wtp20LegacyPackageRoot 'v20\classic\Classic.ps1'
        @((Get-Wtp20LegacyReason 'powershell.exe -File "C:\Gone\WinTunePro 19\scripts\daemon.ps1"'),
          (Get-Wtp20LegacyReason ('powershell.exe -File "'+$own+'" -Daemon')),
          (Get-Wtp20LegacyReason 'C:\Program Files\Other\tool.exe /start'),
          (Get-Wtp20LegacyReason ('powershell.exe -File "'+$copy+'"')),
          (Get-Wtp20LegacyReason 'C:\Windows\System32\cmd.exe /c start' -Named),
          (New-Wtp20LegacyItem 'run' 'user' 'HKCU:\X' 'WinTunePro' 'cmd' 'missing').Id,
          (Get-Wtp20SelectionItemState -Operation 'legacy-autostart' -Id 'task|machine|\|nothing-here' -Cache @{}),
          [bool](Get-Wtp20LegacyAutostartCandidates -Language pl).PSObject.Properties['Candidates']) -join '|'
    } $legacyCopy
    Assert ($legacyCheck -ceq 'missing|||other-copy|missing|run|user|hkcu:\x|wintunepro|absent|True') ('rc4-legacy-autostart-rules '+$legacyCheck)
} finally { Remove-Item -LiteralPath $legacyCopy -Force -ErrorAction SilentlyContinue }
# AUDIT: A04 - a repair cut off during a removal ('removing') or before this fix ('saved') stays open in History;
# its undo brings back the missing entry and leaves the one still present. The repair writes 'removing' before
# it touches an entry. Temporary folders only: the store, the Startup folder and the scan are replaced here.
$a04Root=Join-Path ([IO.Path]::GetTempPath()) ('wtp-a04-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($a04Root)
try {
    $a04Check=& $engineModule { param($a04Root)
        $a04Store=Join-Path $a04Root 'store'; $a04Startup=Join-Path $a04Root 'startup'; $a04Id='20261214-120000-0000a004'
        $a04Run=Join-Path $a04Store $a04Id
        [void][IO.Directory]::CreateDirectory($a04Run); [void][IO.Directory]::CreateDirectory($a04Startup)
        function Get-Wtp20LegacyAutostartStore { $a04Store }
        function Assert-Wtp20TimedDirectory($Folder) { $null=$Folder }
        function Initialize-Wtp20TimedDirectory($Folder) { [void][IO.Directory]::CreateDirectory($Folder) }
        [IO.File]::WriteAllText((Join-Path $a04Run '1.bat'),'rem A')
        [IO.File]::WriteAllText((Join-Path $a04Run '2.bat'),'rem B')
        [IO.File]::WriteAllText((Join-Path $a04Startup 'WinTunePro19-b.bat'),'rem B now')
        $a04Entry={ param($n,$b,$s) [pscustomobject]@{Kind='startup';Scope='user';Location=$a04Startup;Name=$n;Command='cmd';Backup=$b;Data=$null;ValueKind='';State=$s;Error=''} }
        Save-Wtp20LegacyRecord $a04Run ([pscustomobject]@{Schema='wtp20.legacy-autostart/1';Id=$a04Id;CreatedUtc='2026-12-14T11:00:00Z';OwnerSid=(Get-Wtp20OwnerSid)
            Items=@((& $a04Entry 'WinTunePro19-a.bat' '1.bat' 'removing'),(& $a04Entry 'WinTunePro19-b.bat' '2.bat' 'saved'))})
        $a04Before=@(Get-Wtp20LegacyAutostartHistory | Where-Object { $_.Id -eq $a04Id })[0].Open
        $a04Undo=Undo-Wtp20LegacyAutostart -Id $a04Id
        $a04After=@(Get-Wtp20LegacyAutostartHistory | Where-Object { $_.Id -eq $a04Id })[0]
        $a04States=@((Get-Content -LiteralPath (Join-Path $a04Run 'record.json') -Raw | ConvertFrom-Json).Items | ForEach-Object { $_.State }) -join ','
        $a04Item=New-Wtp20LegacyItem 'startup' 'user' $a04Startup 'WinTunePro19-c.bat' 'cmd' 'missing'
        function Get-Wtp20LegacyAutostartItems { $a04Item }
        [IO.File]::WriteAllText((Join-Path $a04Startup 'WinTunePro19-c.bat'),'rem C')
        $a04Seen=@{State=''}
        function Remove-Item { [CmdletBinding()] param([string]$LiteralPath,[switch]$Force)
            $a04Rec=@(Get-ChildItem -LiteralPath $a04Store -Directory | Where-Object { $_.Name -ne $a04Id })[0]
            $a04Seen.State=[string]@((Get-Content -LiteralPath (Join-Path $a04Rec.FullName 'record.json') -Raw | ConvertFrom-Json).Items)[0].State
            [IO.File]::Delete($LiteralPath)
        }
        $null=Invoke-Wtp20LegacyAutostartRepair @{Selection=@($a04Item.Id)}
        @($a04Before,($a04Undo.LinesEn -join '/'),[IO.File]::ReadAllText((Join-Path $a04Startup 'WinTunePro19-a.bat')),[IO.File]::ReadAllText((Join-Path $a04Startup 'WinTunePro19-b.bat')),
          $a04States,$a04After.Open,$a04After.State,$a04Seen.State,[IO.File]::Exists((Join-Path $a04Startup 'WinTunePro19-c.bat'))) -join '|'
    } $a04Root
    Assert ($a04Check -ceq 'True|Restored: WinTunePro19-a.bat/Unchanged: WinTunePro19-b.bat (the entry is still in Windows)|rem A|rem B now|restored,unchanged|False|restored|removing|False') ('a04-cut-repair-stays-open '+$a04Check)
} finally { Remove-Item -LiteralPath $a04Root -Recurse -Force -ErrorAction SilentlyContinue }
# AUDIT: RC4-04 - the emergency plan lists the open changes only (temporary folder); the console and its launcher exist.
$planDir=Join-Path ([IO.Path]::GetTempPath()) ('wtp-plan-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($planDir)
try {
    $planEvents=@([pscustomobject]@{At=[DateTimeOffset]::Now;Kind='debloat';Title='Debloat';State='open';Undo='debloat'},[pscustomobject]@{At=[DateTimeOffset]::Now;Kind='power';Title='Closed plan';State='kept';Undo=''})
    $planText=[IO.File]::ReadAllText((Save-Wtp20RecoveryPlan -Events $planEvents -Language pl -Folder $planDir))
    $planBat=[IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'Recovery-WinTunePro.bat'))
    $planConsole=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Recovery.ps1'))
    Assert ($planText -match '1\. .+ • Debloat • open' -and $planText -notmatch 'Closed plan' -and $planText -match 'Recovery-WinTunePro\.bat' -and
        $planBat -match 'v20\\Recovery\.ps1' -and $planBat -match 'ExecutionPolicy Bypass' -and $planConsole -match "Read-Host \(\(Get-RvText 'Cofnąć") 'rc4-recovery-plan'
    # AUDIT: RC4-05 - a history entry names its folder, its report and its id (function from RecoveryUi.ps1 as written).
    $rcUiAst=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'RecoveryUi.ps1'),[ref]$null,[ref]$null)
    $linksDef=$rcUiAst.Find({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Get-RcEventLinks' },$true)
    [IO.File]::WriteAllText((Join-Path $planDir 'report.html'),'<html></html>')
    $links=& {
        . ([scriptblock]::Create($linksDef.Extent.Text))
        @((Get-RcEventLinks ([pscustomobject]@{Kind='profile';Data=[pscustomobject]@{SessionId='s-1';JournalPath=(Join-Path $planDir 'journal.json')}})),
          (Get-RcEventLinks ([pscustomobject]@{Kind='tune';Data=@{Id='t-2';ActionId='a'}})))
    }
    Assert ($links[0].Folder -eq $planDir -and $links[0].Report -eq (Join-Path $planDir 'report.html') -and $links[0].Id -eq 's-1' -and
        !$links[1].Folder -and !$links[1].Report -and $links[1].Id -eq 't-2') 'rc4-history-links'
} finally { Remove-Item -LiteralPath $planDir -Recurse -Force -ErrorAction SilentlyContinue }
# AUDIT: RC4-06 - old v19 taskbar and Start copies: only this account's checked files are offered and imported
# (temporary folders for the v19 sessions and for the v20 state; no Windows change).
$shellRoot=Join-Path ([IO.Path]::GetTempPath()) ('wtp-v19shell-'+[guid]::NewGuid().ToString('N'))
try {
    $shellCheck=& $engineModule { param($root,$sid)
        $v19ShellState=Join-Path $root 'state'
        function Get-Wtp20StatePath([string]$Child) { Join-Path $v19ShellState $Child }
        $legacy=Join-Path $root 'legacy'
        $make={ param($name,$owner,$reg)
            $shell=Join-Path $legacy "$name\Backups\Shell"
            [void][IO.Directory]::CreateDirectory($shell)
            $regPath=Join-Path $shell 'taskband_before.reg'
            $binPath=Join-Path $shell 'start2.bin.bak'
            [IO.File]::WriteAllText($regPath,$reg,[Text.Encoding]::Unicode)
            [IO.File]::WriteAllBytes($binPath,[Text.Encoding]::ASCII.GetBytes('start-'+$name))
            [IO.File]::WriteAllText((Join-Path $legacy "$name\manifest.json"),([pscustomobject]@{SessionId=$name;UserSid=$owner;ShellTaskbarBackup=$regPath;ShellStartBackup=$binPath} | ConvertTo-Json))
        }
        $key='[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband]'
        $good="Windows Registry Editor Version 5.00`r`n`r`n$key`r`n`"Favorites`"=hex:00,a4,01,\`r`n  02,ff`r`n`"FavoritesChanges`"=dword:00000005`r`n`"FavoritesVersion`"=dword:00000003`r`n"
        & $make '20260101_120000_000_0123abcd' $sid $good
        & $make '20260102_120000_000_0123abce' 'S-1-5-21-1-2-3-999' $good
        & $make '20260103_120000_000_0123abcf' $sid ($good+"[HKEY_LOCAL_MACHINE\Software\X]`r`n")
        $rows=@(Get-Wtp20LegacyShellBackups -Root $legacy)
        $first=($rows | ForEach-Object { $_.Session.Substring(6,2)+':'+$_.Kind }) -join ','
        $taskbarId=Import-Wtp20LegacyShellBackup -Id $rows[1].Id -Root $legacy
        $again=Import-Wtp20LegacyShellBackup -Id $rows[1].Id -Root $legacy
        $saved=Get-Content -LiteralPath (Get-Wtp20StatePath "suite\shell\$taskbarId.json") -Raw -Encoding UTF8 | ConvertFrom-Json
        $values=($saved.Values | ForEach-Object { $_.Name+'='+$_.Kind+':'+$_.Data }) -join ','
        $startId=Resolve-Wtp20ShellRestoreId -Id $rows[0].Id -Consent -HostConsent -Root $legacy
        $bin=[Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes((Get-Wtp20StatePath "suite\shell\$startId.bin")))
        $left=@(Get-Wtp20LegacyShellBackups -Root $legacy).Count
        $noConsent=try { Resolve-Wtp20ShellRestoreId -Id $rows[0].Id -Root $legacy; 'ran' } catch { $_.Exception.Message }
        $bad=try { Resolve-Wtp20ShellRestoreId -Id '..\x' -Consent -Root $legacy; 'ran' } catch { $_.Exception.Message }
        @($first,($taskbarId -ceq $again),$values,($saved.Owner -ceq $sid),$bin,$left,$noConsent,$bad,(Resolve-Wtp20ShellRestoreId -Id ('a'*32))) -join '|'
    } $shellRoot ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)
    $shellWant='03:start,01:taskbar,01:start|True|Favorites=Binary:AKQBAv8=,FavoritesVersion=DWord:3|True|start-20260103_120000_000_0123abcf|1|consent_required|shell_backup_invalid|'+('a'*32)
    Assert ($shellCheck -ceq $shellWant) ('rc4-legacy-shell-import '+$shellCheck)
} finally { Remove-Item -LiteralPath $shellRoot -Recurse -Force -ErrorAction SilentlyContinue }
# AUDIT: RC2-05 RC2-11 - every journal section and timeline state the window can show has a text in both languages.
$rcPl=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'pl-PL.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$rcEn=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'en-US.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$rcKeys=@(@('ServiceStartup','StoppedServices','DisabledTasks','Registry','RunEntries','StartupFiles','RemovedAppx') | ForEach-Object { 'rcDebloatKind_'+$_ })+
    @(@('applying','committed','recovery-required','undoing','failed','rolled-back','kept','superseded','damaged','open','recorded','closed','rcCompliant','active','restored') | ForEach-Object { 'rcState_'+$_ })+
    @(@('power','debloat','profile','profiles','classic','game','extension','tune','repair') | ForEach-Object { 'rcKind'+$_ })+@('rcPowerNow')+
    @(@('auto','manual','restored','installed') | ForEach-Object { 'rcAppx_'+$_ })+@('rcAppxHead','rcAppxNote','rcAppxRow','rcAppxStore','rcAppxStoreFailed','rcAppxRecheck','rcAppxAuto')+
    @(@('Healthy','Deferred','Attention','OK','Observed','Unknown','Missing','Blocked','PolicyPresent') | ForEach-Object { 'wuStatus_'+$_ })+
    @('wuIdReboot','wuIdRename','wuIdScanMissing','wuIdNotFound','wuIdDisabled','wuIdOk','wuIdPolicyError','wuIdPolicy','wuIdNone','shellRestoreV19','shell_backup_changed')  # AUDIT: RC4-06 RC4-08
$rcMissing=@($rcKeys | Where-Object { !$rcPl.PSObject.Properties[$_] -or !$rcEn.PSObject.Properties[$_] })
Assert (!$rcMissing.Count) ('rc2-timeline-texts '+($rcMissing -join ','))
# AUDIT: RC2-10 - the shell page is named after what it changes, in both languages.
Assert ($rcPl.suiteShell -ceq 'Pasek zadań i Start' -and $rcEn.suiteShell -ceq 'Taskbar and Start' -and
    $rcPl.help_suiteShell -clike 'Pasek zadań i Start:*' -and $rcEn.help_suiteShell -clike 'Taskbar and Start:*') 'rc2-shell-page-name'
# AUDIT: RC2-01 - the live facts keep the GPU card on the card the score reads (fake window state;
# the function comes from LiveUi.ps1 as written). Intel is listed first on purpose, as on hybrid laptops.
$liveAst=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'LiveUi.ps1'),[ref]$null,[ref]$null)
$factsDef=$liveAst.Find({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Update-Wtp20DashboardFacts' },$true)
$gpuCard=& {
    . ([scriptblock]::Create($factsDef.Extent.Text))
    $card={ @{Value=[pscustomobject]@{Text='analysis'};Sub=[pscustomobject]@{Text='age'}} }
    $hardware=[pscustomobject]@{Gpus=@([pscustomobject]@{Name='Intel UHD';Vendor='Intel';DriverVersion='31.0'},[pscustomobject]@{Name='RTX 3050';Vendor='NVIDIA';DriverVersion='32.0'})}
    $script:windowState=@{live=@{Facts=$null;Hardware=$hardware};snapshot=$null;t=@{driverPrefix='driver'};ui=@{Cards=@{gpu=(& $card)}}}
    Update-Wtp20DashboardFacts
    'NONE '+$script:windowState.ui.Cards.gpu.Value.Text+' / '+$script:windowState.ui.Cards.gpu.Sub.Text
    $script:windowState.ui.Cards.gpu=(& $card)
    $script:windowState.snapshot=[pscustomobject]@{Measurements=@([pscustomobject]@{Id='gpu';Status='measured';Value=[pscustomobject]@{Name='RTX 3050'}})}
    Update-Wtp20DashboardFacts
    'ANALYSIS '+$script:windowState.ui.Cards.gpu.Value.Text+' / '+$script:windowState.ui.Cards.gpu.Sub.Text
    Remove-Variable -Name windowState -Scope Script -ErrorAction SilentlyContinue
}
Assert (($gpuCard -join '|') -eq 'NONE RTX 3050 / driver 32.0|ANALYSIS analysis / age') ('rc2-live-gpu-card '+($gpuCard -join ' | '))
$cpurc=@(& $engineModule {
    Select-RcCpuItems @(
        [pscustomobject]@{Mode='do';Kind='service';Name='WSearch';Key='service|wsearch';Pl='PL';En='EN'},
        [pscustomobject]@{Mode='skip';Kind='service';Name='XboxGipSvc'},
        [pscustomobject]@{Mode='do';Kind='service';Name='WinDefend'},
        [pscustomobject]@{Mode='do';Kind='vendortask';Name='\FRAPS';Key='vendortask|\fraps';Pl='PL';En='EN'})
})
Assert ($cpurc.Count -eq 2 -and !@($cpurc | Where-Object { $_.Preselect -or $_.Mode -ne 'optional' }).Count) 'rc2-cpu-opt-in'
$inventoryRc=Invoke-Wtp20SuiteOp apps-local
Assert ($inventoryRc.LinesEn[0] -match 'registry' -and $inventoryRc.LinesPl[0] -match 'rejestrze') 'rc2-local-apps'
$timeRc=& $engineModule { New-RcEvent '2026-01-02T03:04:05Z' power 'X' committed power }
Assert ($timeRc.Open -and $timeRc.At.Year -eq 2026) 'rc2-history-event'
. (Join-Path $PSScriptRoot 'Test-PowerTransaction.ps1')
foreach($file in Get-ChildItem $PSScriptRoot -Filter '*.ps*'){$tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors);Assert ($errors.Count -eq 0) ('parse-'+$file.Name)}
# AUDIT: T-01 - every script of the release parses.
# -Include is ignored together with -LiteralPath in Windows PowerShell 5.1, so the extension is filtered here.
$parseFailures=@(foreach($file in Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File | Where-Object { $_.Extension -in @('.ps1','.psm1','.psd1') }){
    $tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    if($errors.Count){$file.FullName+': '+$errors[0].Message}
})
Assert ($parseFailures.Count -eq 0) ('parse-whole-release '+($parseFailures -join ' | '))
# AUDIT: T-02 T-04 - no control characters in text files; non-ASCII scripts carry a UTF-8 BOM.
$releaseRoot=Split-Path -Parent $PSScriptRoot
$latin1=[Text.Encoding]::GetEncoding(28591)
$hygiene=@(foreach($file in Get-ChildItem -LiteralPath $releaseRoot -Recurse -File | Where-Object { $_.Extension -in @('.ps1','.psm1','.psd1','.json','.bat','.txt','.md') -and $_.FullName -notmatch '\\(evidence|dist)\\' }){
    $bytes=[IO.File]::ReadAllBytes($file.FullName)
    $text=$latin1.GetString($bytes)
    $nonAscii=$text -match '[\x80-\xff]'
    $control=$text -match '[\x00-\x08\x0b\x0c\x0e-\x1f]'
    $bom=$bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    if($control){'control '+$file.Name}
    elseif($file.Extension -eq '.bat' -and ($nonAscii -or [Text.Encoding]::ASCII.GetString($bytes) -match '(?<!\r)\n')){'bat encoding or line endings '+$file.Name}
    elseif($nonAscii -and !$bom -and $file.Extension -in @('.ps1','.psm1','.psd1')){'bom '+$file.Name}
})
Assert ($hygiene.Count -eq 0) ('text-hygiene '+($hygiene -join ', '))
# AUDIT: T-03 - package paths written as literals in the window scripts exist.
# AUDIT: MIG-10 - paths are relative to v20 (data, module folders, shared and classic parts).
$missingPaths=@(foreach($file in Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter '*.ps1'){
    foreach($match in [regex]::Matches([IO.File]::ReadAllText($file.FullName),"'((?:Components|scripts|src|data|engine|games|measure|hardening|shared|classic)[\\/][^'`$*?]+?\.(?:ps1|psm1|json))'")){
        $relative=$match.Groups[1].Value
        if(!(Test-Path -LiteralPath (Join-Path $PSScriptRoot $relative) -PathType Leaf)){$file.Name+': '+$relative}
    }
})
Assert ($missingPaths.Count -eq 0) ('package-paths '+($missingPaths -join ', '))
Assert (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'voice-host.ps1') -PathType Leaf) 'voice-host-present'
. (Join-Path $PSScriptRoot 'Verify-Package.ps1')
Assert ([IO.File]::Exists((Get-Wtp20WindowsPowerShellPath))) 'windows-powershell-path'
Assert ((Get-Wtp20ReleaseVersion) -match '^20\.\d+\.\d+') 'release-version-file'
# AUDIT: F-04 - scrubbing rules and a real report: no user or computer name inside, ZIP under 2 MB.
$sample="C:\Users\$env:USERNAME\x on $env:COMPUTERNAME mac 00-1A-2B-3C-4D-5E ip 192.168.1.20 v6 fe80::1c2b:3a4d sid S-1-5-21-1111-2222-3333-1001 SerialNumber: ABC123 at 12:34:56 [IO.File]::Open 32.0.15.6094 C:\Users\OtherTest\a S-1-12-1-1-2-3-4"
$scrubbed=& $engineModule { param($s) Protect-Wtp20HealthText -Text $s } $sample
Assert ($scrubbed -notmatch 'OtherTest|S-1-12-1' -and $scrubbed -notmatch [regex]::Escape($env:USERNAME) -and $scrubbed -notmatch [regex]::Escape($env:COMPUTERNAME) -and $scrubbed -match '%USERNAME%' -and
    $scrubbed -match '%COMPUTERNAME%' -and $scrubbed -match 'mac %MAC%' -and $scrubbed -match 'ip %IP%' -and $scrubbed -match 'v6 %IP%' -and
    $scrubbed -match 'S-1-5-21-%SID%' -and $scrubbed -match 'SerialNumber: %SERIAL%' -and $scrubbed -match '12:34:56' -and
    $scrubbed -match '\[IO\.File\]::Open' -and $scrubbed -match '32\.0\.15\.6094') 'health-report-scrub-rules'
$reportDir=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-health-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($reportDir)
try {
    $review=Invoke-Wtp20SuiteOp -Operation 'health-report-review' -Language en
    $saved=& $engineModule { param($r,$d) Save-Wtp20HealthReport -Review $r -Folder $d } $review.HealthReport $reportDir
    $unzipped=Join-Path $reportDir 'x'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($saved.Path,$unzipped)
    $all=(Get-ChildItem -LiteralPath $unzipped -File | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
    $names=@(Get-ChildItem -LiteralPath $unzipped -File | ForEach-Object Name | Sort-Object) -join ','
    $system=Get-Content -LiteralPath (Join-Path $unzipped 'system.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert ($names -eq 'hardware.json,README.txt,system.json,transactions.json' -and $system.Windows.Name -match '^Windows' -and
        $all -notmatch ('(?i)(?<![\w])'+[regex]::Escape($env:USERNAME)+'(?![\w])') -and $all -notmatch ('(?i)(?<![\w-])'+[regex]::Escape($env:COMPUTERNAME)+'(?![\w-])') -and
        ([IO.FileInfo]$saved.Path).Length -lt 2MB -and $system.WinTunePro -eq (Get-Wtp20ReleaseVersion) -and $system.Windows.Account -in @('administrator','standard') -and
        $system.Windows.Build -match '^\d+(\.\d+)?$') 'health-report-zip'
} finally { [IO.Directory]::Delete($reportDir,$true) }
# AUDIT: F-05 - plan digest, preview row columns and the executor refusing a different plan.
$planItems=@([pscustomobject]@{Id='a.one';Key='a.one|Planned|Recommended|low|full|False';Current='X: Manual';Target='X: Disabled'}
    [pscustomobject]@{Id='b.two';Key='b.two|Planned|Recommended|medium|full|False';Current='V=—';Target='V=1'})
$planReview=[pscustomobject]@{Profile='safe';PowerAtReview='guid-1';Items=$planItems}
$hashAB=Get-Wtp20ProfilePlanHash -Review $planReview -SelectedId @('a.one','b.two')
$hashBA=Get-Wtp20ProfilePlanHash -Review ([pscustomobject]@{Profile='SAFE';PowerAtReview='guid-1';Items=@($planItems[1],$planItems[0])}) -SelectedId @('b.two','a.one')
$hashA=Get-Wtp20ProfilePlanHash -Review $planReview -SelectedId @('a.one')
$changedItems=@($planItems[0],[pscustomobject]@{Id='b.two';Key=$planItems[1].Key;Current='V=0';Target='V=1'})
$hashChanged=Get-Wtp20ProfilePlanHash -Review ([pscustomobject]@{Profile='safe';PowerAtReview='guid-1';Items=$changedItems}) -SelectedId @('a.one','b.two')
$hashPower=Get-Wtp20ProfilePlanHash -Review ([pscustomobject]@{Profile='safe';PowerAtReview='guid-2';Items=$planItems}) -SelectedId @('a.one','b.two')
Assert ($hashAB -match '^[0-9A-F]{64}$' -and $hashAB -ceq $hashBA -and $hashAB -cne $hashA -and $hashAB -cne $hashChanged -and $hashAB -cne $hashPower) 'profile-plan-hash'
$rowPl=Format-Wtp20PlanRow -Item ([pscustomobject]@{Id='a.one';Title='Usługa X';Current='X: Ręczny';Target='X: Wyłączony';Risk='high';Restart=$true;Rollback='full';Reason='powód'}) -Language pl
$rowEn=Format-Wtp20PlanRow -Item ([pscustomobject]@{Id='a.one';Title='Service X';Current='X: Manual';Target='X: Disabled';Risk='low';Restart=$false;Rollback='partial';Reason='why'}) -Language en
Assert ($rowPl -match 'teraz: X: Ręczny' -and $rowPl -match 'ustawi: X: Wyłączony' -and $rowPl -match 'ryzyko: wysokie' -and $rowPl -match 'wymaga restartu' -and
    $rowPl -match 'pełne cofanie' -and $rowEn -match 'now: X: Manual' -and $rowEn -match 'sets: X: Disabled' -and $rowEn -match 'risk: low' -and
    $rowEn -match 'no restart' -and $rowEn -match 'partial rollback') 'profile-plan-row-columns'
$fakeKey='HKCU:\Software\WinTunePro-F05-'+[guid]::NewGuid().ToString('N')
$fakeAction=[pscustomobject]@{id='registry.f05.test';type='registry';targets=@([pscustomobject]@{path=$fakeKey;name='Probe';desired=1;valueType='DWord'})}
$stateNow=& $engineModule { param($a) Import-Wtp20Component Engine.V18; Format-Wtp20PlanState -Action $a -Language en } $fakeAction
$stateNew=& $engineModule { param($a) Format-Wtp20PlanState -Action $a -Language en -Desired } $fakeAction
Assert ($stateNow -eq 'Probe=—' -and $stateNew -eq 'Probe=1' -and !(Test-Path -LiteralPath $fakeKey)) 'profile-plan-state-read-only'
$realId=[string](@(& $engineModule { Import-Wtp18Actions -ProjectRoot (Get-Wtp20ProjectRoot) } | Where-Object { $_.type -eq 'registry' -and @($_.targets | Where-Object { [string]$_.path -like 'HKLM:*' }).Count })[0].id)
$staleItem=[pscustomobject]@{Id=$realId;Eligible=$true;RequiresConsent=$false;Key="$realId|Planned|Recommended|low|full|False";Current='stale-value';Target='stale-target'}
$staleReview=[pscustomobject]@{Profile='safe';ReviewedAt=[DateTime]::UtcNow.ToString('o');Language='en';DnsMode='Keep';SearchIndexingMode='Keep';PowerAtReview='';Items=@($staleItem)}
$refused=foreach ($digest in @('BAD',(Get-Wtp20ProfilePlanHash -Review $staleReview -SelectedId @($realId)))) {
    try { Invoke-Wtp20ProfileApply -Profile safe -Review $staleReview -SelectedId @($realId) -PlanHash $digest -HostConsent -Consent | Out-Null; 'applied' }
    catch { $_.Exception.Message }
}
Assert ($realId -and ($refused -join ',') -eq 'profile_plan_hash_mismatch,profile_plan_changed') ('profile-plan-executor-refuses '+($refused -join ','))
$guardedSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Guarded.ps1') -Raw -Encoding UTF8
# AUDIT: MIG-11 - the window script is App.ps1 plus its dot-sourced parts App.*.ps1.
$appSource=(@(Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter 'App*.ps1' | Sort-Object Name | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 })) -join "`n"
Assert ($guardedSource -match 'Select-Object Id,Eligible,RequiresConsent,Key,Current,Target' -and $guardedSource -match '-PlanHash \(\[string\]\$Argument\.PlanHash\)' -and
    ([regex]::Matches($appSource,"Start-Extra 'apply' @\{[^\r\n]*PlanHash=\(Get-Wtp20ProfilePlanHash").Count -eq 2) -and $appSource -match 'Format-Wtp20PlanRow') 'profile-plan-hash-wired'
# AUDIT: F-06 - every rule names real catalog items; facts decide the two lists; managed means no high risk.
$recommendCatalog=& $engineModule { Get-Wtp20RecommendCatalog }
$recommendRules=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'data\recommend-rules.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$unknownItems=@(foreach ($rule in @($recommendRules.Rules)) {
    foreach ($entry in @(@($rule.Recommend)+@($rule.Avoid) | Where-Object { $_ })) {
        $known=if ($entry.Kind -eq 'profile') { $recommendCatalog.Profiles.ContainsKey([string]$entry.Id) } else { $entry.Kind -eq 'action' -and $recommendCatalog.Actions.ContainsKey([string]$entry.Id) }
        if (!$known) { "$($rule.Id):$($entry.Kind):$($entry.Id)" }
    }
    if (!$rule.Reason.pl -or !$rule.Reason.en -or !@($rule.When).Count) { "$($rule.Id):reason-or-when" }
})
Assert ($recommendRules.SchemaVersion -eq 'wtp20.recommend-rules/1' -and !$unknownItems.Count) ('recommend-rules-valid '+($unknownItems -join ','))
$factsGamer=[pscustomobject]@{Laptop=$false;DiscreteGpu=$true;GpuVendors=@('NVIDIA');MemoryGB=32;SystemDisk='NVMe';Domain=$false;Mdm=$false;Managed=$false}
$adviceGamer=Get-Wtp20Recommendations -Facts $factsGamer -Language en
$recIds=@($adviceGamer.Recommended | ForEach-Object { $_.Kind+':'+$_.Id })
$avoidIds=@($adviceGamer.NotRecommended | ForEach-Object { $_.Kind+':'+$_.Id })
Assert ('profile:gaming' -in $recIds -and 'action:power.use_high_performance' -in $recIds -and 'action:service.wsearch.manual' -in $avoidIds -and
    !@($recIds | Where-Object { $_ -in $avoidIds }).Count -and !@($adviceGamer.Recommended + $adviceGamer.NotRecommended | Where-Object { !@($_.Reasons).Count }).Count) 'recommend-desktop-gpu'
$factsManaged=[pscustomobject]@{Laptop=$true;DiscreteGpu=$true;GpuVendors=@('AMD');MemoryGB=6;SystemDisk='HDD';Domain=$false;Mdm=$true;Managed=$true}
$adviceManaged=Get-Wtp20Recommendations -Facts $factsManaged -Language pl
$highActions=@($recommendCatalog.Actions.Values | Where-Object risk -eq 'high' | ForEach-Object { 'action:'+$_.id })
$managedRec=@($adviceManaged.Recommended | ForEach-Object { $_.Kind+':'+$_.Id })
$managedAvoid=@($adviceManaged.NotRecommended | ForEach-Object { $_.Kind+':'+$_.Id })
Assert ($highActions.Count -ge 1 -and !@($adviceManaged.Recommended | Where-Object Risk -eq 'high').Count -and !@($highActions | Where-Object { $_ -notin $managedAvoid }).Count -and
    'profile:low-ram' -in $managedRec -and 'action:service.wsearch.manual' -in $managedRec -and 'action:power.use_high_performance' -in $managedAvoid -and
    'action:dns.google' -in $managedAvoid -and 'profile:maximum' -in $managedAvoid) 'recommend-managed-no-high-risk'
$factsUnknown=[pscustomobject]@{Laptop=$null;DiscreteGpu=$null;GpuVendors=@();MemoryGB=$null;SystemDisk='unknown';Domain=$false;Mdm=$false;Managed=$false}
$adviceUnknown=Get-Wtp20Recommendations -Facts $factsUnknown -Language en
Assert (!@($adviceUnknown.Rules).Count -and !@($adviceUnknown.Recommended).Count -and !@($adviceUnknown.NotRecommended).Count) 'recommend-unknown-facts-no-advice'
$liveAdvice=Invoke-Wtp20SuiteOp -Operation 'hardware-advice' -Language en
$liveText=Format-Wtp20SuiteText $liveAdvice 'en'
$recommendSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Recommend.ps1') -Raw -Encoding UTF8
Assert ($liveText -match '^Detected: ' -and $liveText -match 'Nothing was changed' -and $liveAdvice.Recommendations.SchemaVersion -eq 'wtp20.recommendations/1' -and
    $liveAdvice.Recommendations.Facts.SystemDisk -in @('NVMe','SSD','HDD','unknown') -and $recommendSource -notmatch 'Invoke-Wtp20Tool|Start-Process|\.exe') 'recommend-live-read-only'
$mdmOnThisPc=& $engineModule { Test-Wtp20MdmEnrolled }
$builtInOnly=@(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Enrollments' -ErrorAction SilentlyContinue | ForEach-Object { [string](Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue).ProviderID } |
    Where-Object { $_ -and $_ -notin @('Local Authority','Deploy Authority','Cloud Authority','WMI_Bridge_Server') }).Count -eq 0
Assert (!$builtInOnly -or $mdmOnThisPc -eq $false) 'recommend-mdm-ignores-built-in-enrollments'
# AUDIT: F-02 - drift: build baseline, newest verified change per action, rolled back and other types skipped.
$driftDir=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-drift-'+[guid]::NewGuid().ToString('N'))
try {
    $older=Join-Path $driftDir 'runs\older'
    $newer=Join-Path $driftDir 'runs\newer'
    foreach ($dir in @($older,$newer)) { [void][IO.Directory]::CreateDirectory($dir) }
    $stamp={ param($d) [DateTimeOffset]::UtcNow.AddDays(-$d).ToString('o') }
    [IO.File]::WriteAllText((Join-Path $older 'manifest.json'),(@{Profile='safe';PreviewOnly=$false;CreatedAt=(& $stamp 3)} | ConvertTo-Json))
    [IO.File]::WriteAllText((Join-Path $newer 'manifest.json'),(@{Profile='safe';PreviewOnly=$false;CreatedAt=(& $stamp 1)} | ConvertTo-Json))
    $adv=@{ActionId='privacy.disable_advertising_id';Type='registry';ApplyStatus='Verified';RollbackStatus='NotRun';CompletedAt=(& $stamp 3)
        BeforeState=@(@{Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo';Name='Enabled';PathExists=$true;Exists=$true;Value=1;ValueType='DWord';ReadSucceeded=$true;Error=$null})}
    $diagOld=@{ActionId='service.diagtrack.manual';Type='service';ApplyStatus='Verified';RollbackStatus='NotRun';CompletedAt=(& $stamp 3);BeforeState=@()}
    $diagNew=@{ActionId='service.diagtrack.manual';Type='service';ApplyStatus='Verified';RollbackStatus='RolledBack';CompletedAt=(& $stamp 1);BeforeState=@()}
    $dns=@{ActionId='dns.quad9';Type='dns';ApplyStatus='Verified';RollbackStatus='NotRun';CompletedAt=(& $stamp 1);BeforeState=@()}
    [IO.File]::WriteAllText((Join-Path $older 'journal.json'),(@{Summary=@{Total=2};Entries=@($adv,$diagOld)} | ConvertTo-Json -Depth 8))
    [IO.File]::WriteAllText((Join-Path $newer 'journal.json'),(@{Summary=@{Total=2};Entries=@($diagNew,$dns)} | ConvertTo-Json -Depth 8))
    $baseline=Join-Path $driftDir 'last-run.json'
    $runs=Join-Path $driftDir 'runs'
    $driftRuns=& $engineModule {
        param($runs,$baseline)
        function Test-Wtp18ActionVerified { [pscustomobject]@{Verified=$false} }
        $first=Get-Wtp20DriftReport -Language en -Record -Roots @($runs) -BaselinePath $baseline
        $same=Get-Wtp20DriftReport -Language en -Roots @($runs) -BaselinePath $baseline
        Write-Wtp20Json $baseline @{Build='1.0'}
        $updated=Get-Wtp20DriftReport -Language pl -Roots @($runs) -BaselinePath $baseline
        @($first,$same,$updated)
    } $runs $baseline
    $first,$same,$updated=$driftRuns
    $row=@($first.Items)[0]
    Assert ($first.FirstRun -and @($first.Items).Count -eq 1 -and $row.Id -eq 'privacy.disable_advertising_id' -and $row.Was -eq 'Enabled=1' -and
        $row.WillSet -eq 'Enabled=0' -and $row.Now -match '^Enabled=' -and $first.Checked -eq 1 -and $first.Build -match '^\d+\.\d+$') 'drift-first-run-journal'
    Assert (!$same.FirstRun -and !$same.BuildChanged -and !@($same.Items).Count -and $updated.BuildChanged -and $updated.PreviousBuild -eq '1.0' -and
        @($updated.Items).Count -eq 1 -and (Format-Wtp20DriftRow -Item @($updated.Items)[0] -Language pl) -match 'było: Enabled=1 .+ ustawi: Enabled=0') 'drift-build-baseline'
} finally { if ([IO.Directory]::Exists($driftDir)) { [IO.Directory]::Delete($driftDir,$true) } }
$driftPreview=Invoke-Wtp20ProfilePreview -Profile safe -Language en -ExtraActionId @('service.wsearch.manual')
$plainPreview=Invoke-Wtp20ProfilePreview -Profile safe -Language en
Assert (@($driftPreview.Items | Where-Object { $_.Id -eq 'service.wsearch.manual' -and $_.Status -eq 'Planned' }).Count -eq 1 -and
    @($plainPreview.Items | Where-Object { $_.Id -eq 'service.wsearch.manual' -and $_.Status -eq 'Planned' }).Count -eq 0 -and
    @($driftPreview.ExtraActionId) -contains 'service.wsearch.manual') 'drift-reapply-extra-action-in-plan'
Assert ($guardedSource -match 'ExtraActionId=@\(\$review\.ExtraActionId' -and $appSource -match "Start-Extra 'drift'" -and $appSource -match 'function Confirm-Drift' -and
    $appSource -match 'driftPending=\$true') 'drift-startup-wired'
# AUDIT: F-03 - game profiles: store with consent, launcher refusal, finding a running assigned game,
# the 6-hour task of the signed-in user, and the window wiring (5 s poll, 30 s grace).
$gpDir=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-gp-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($gpDir)
$gpStore=Join-Path $gpDir 'game-profiles.json'
$ping=Join-Path ([Environment]::SystemDirectory) 'PING.EXE'
$pingProcess=$null
$gpTask=''
try {
    $refusedWithoutConsent=$false
    try { & $engineModule { param($p,$s) Set-Wtp20GameProfile -Path $p -StorePath $s } $ping $gpStore | Out-Null } catch { $refusedWithoutConsent=$_.Exception.Message -eq 'consent_required' }
    $saved=& $engineModule { param($p,$s) Set-Wtp20GameProfile -Path $p -Priority High -Power $true -Title 'Ping' -StorePath $s -Consent } $ping $gpStore
    $again=& $engineModule { param($p,$s) Set-Wtp20GameProfile -Path $p -Priority Normal -StorePath $s -Consent } $ping $gpStore
    $stored=@(Get-Wtp20GameProfiles -Path $gpStore)
    $launcherCopy=Join-Path $gpDir 'steam.exe'
    [IO.File]::Copy($ping,$launcherCopy)
    $launcherRefused=$false
    try { & $engineModule { param($p,$s) Set-Wtp20GameProfile -Path $p -StorePath $s -Consent } $launcherCopy $gpStore | Out-Null } catch { $launcherRefused=$_.Exception.Message -eq 'game_profile_not_a_game' }
    $sources=& $engineModule { @((Get-Wtp20GameSource 'D:\Steam\steamapps\common\X\x.exe'),(Get-Wtp20GameSource 'C:\Program Files\Epic Games\Y\y.exe'),(Get-Wtp20GameSource 'C:\Games\z.exe')) -join ',' }
    Assert ($refusedWithoutConsent -and $launcherRefused -and $stored.Count -eq 1 -and $stored[0].Id -eq $again.Id -and $stored[0].Priority -eq 'Normal' -and
        $saved.Source -eq 'exe' -and $stored[0].ProcessName -ieq 'PING' -and $sources -eq 'steam,epic,exe') 'game-profile-store'
    $pingProcess=Start-Process -FilePath $ping -ArgumentList '-n','30','127.0.0.1' -WindowStyle Hidden -PassThru
    Start-Sleep -Milliseconds 500
    $found=Find-Wtp20AssignedGame -Profiles $stored
    $none=Find-Wtp20AssignedGame -Profiles @([pscustomobject]@{Id='x';ProcessName='PING';Path='C:\Other\PING.EXE'})
    Assert ($found -and $found.Profile.Id -eq $again.Id -and @(Get-Process -Name PING -ErrorAction SilentlyContinue | ForEach-Object Id) -contains $found.ProcessId -and !$none) 'game-profile-finds-running-game'
    $gpTask=& $engineModule { param($j) Register-Wtp20GameFallback -JournalPath $j -Hours 6 -SessionId ([guid]::NewGuid().ToString('N')) } (Join-Path $gpDir 'game-session.json')
    $taskInfo=Get-ScheduledTask -TaskName $gpTask -ErrorAction Stop
    $trigger=[datetime]$taskInfo.Triggers[0].StartBoundary
    Assert ($gpTask -match '\AWinTunePro20-GameRestore-[0-9a-f]{32}\z' -and [string]$taskInfo.Principal.RunLevel -eq 'Limited' -and
        [string]$taskInfo.Actions[0].Arguments -match 'GameRestore\.ps1' -and [Math]::Abs(($trigger-(Get-Date).AddHours(6)).TotalMinutes) -lt 5) 'game-profile-fallback-task'
    & $engineModule { param($n) Unregister-Wtp20GameFallback $n } $gpTask
    Assert (!(Get-ScheduledTask -TaskName $gpTask -ErrorAction SilentlyContinue)) 'game-profile-fallback-removed'
    $gpTask=''
    $removed=& $engineModule { param($i,$s) Remove-Wtp20GameProfile -Id @($i) -StorePath $s } $again.Id $gpStore
    $missing=''
    try { Invoke-Wtp20Workflow -Operation 'game-auto-start' -Argument @{ProfileId='nope';ProcessId=1} -HostConsent -Consent | Out-Null } catch { $missing=$_.Exception.Message }
    Assert ($removed.Removed -eq 1 -and !@(Get-Wtp20GameProfiles -Path $gpStore).Count -and $missing -eq 'game_profile_missing') 'game-profile-remove-and-missing'
} finally {
    if ($pingProcess -and !$pingProcess.HasExited) { $pingProcess.Kill() }
    if ($gpTask) { Unregister-ScheduledTask -TaskName $gpTask -Confirm:$false -ErrorAction SilentlyContinue }
    [IO.Directory]::Delete($gpDir,$true)
}
$workflowSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Workflows.ps1') -Raw -Encoding UTF8
Assert ($workflowSource -match 'gameAutoTimer\.Interval=\[TimeSpan\]::FromSeconds\(5\)' -and $workflowSource -match 'TotalSeconds -ge 30' -and
    $workflowSource -match "'game-auto-start'" -and $appSource -match "'game-auto-stop'") 'game-profile-window-wired'
# AUDIT: F-01 - verdict from medians with a 5% threshold, measured apply, record per session.
$fakeSample={ param($Phase,$Cpu,$Free,$Build='26100') [pscustomobject]@{SchemaVersion='wtp20.performance-sample/1';Status='measured';UtcMs=0;Phase=$Phase
    Build=$Build;Drivers=@('GPU 1');PowerGuid='g';MemoryFreeGB=$Free;MemoryTotalGB=32;CpuLoad=$Cpu} }
$measureSet={ param($Phase,$Cpu,$Free,$Build='26100') $base=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()+$(if ($Phase -eq 'after') {10000} else {0})
    @(0..4 | ForEach-Object { $s=& $fakeSample $Phase ($Cpu+($_ % 2)) $Free $Build; $s.UtcMs=$base+$_*100; $s }) }
$verdicts=@(
    (Get-Wtp20MeasurementVerdict -Before (& $measureSet before 40 10) -After (& $measureSet after 20 10)).Verdict
    (Get-Wtp20MeasurementVerdict -Before (& $measureSet before 20 10) -After (& $measureSet after 40 10)).Verdict
    (Get-Wtp20MeasurementVerdict -Before (& $measureSet before 40 10) -After (& $measureSet after 42 10.2)).Verdict
    (Get-Wtp20MeasurementVerdict -Before (& $measureSet before 40 10) -After (& $measureSet after 40 8)).Verdict
    (Get-Wtp20MeasurementVerdict -Before (& $measureSet before 40 10) -After (& $measureSet after 20 10 '26200')).Verdict
) -join ','
$short=''
try { Get-Wtp20MeasurementVerdict -Before @(& $fakeSample before 1 1) -After (& $measureSet after 1 1) | Out-Null } catch { $short=$_.Exception.Message }
Assert ($verdicts -eq 'helped,harmed,no-difference,harmed,unknown' -and $short -eq 'measurement_short') ('measure-verdict-threshold '+$verdicts)
$measureSession='selftest-measure-'+[guid]::NewGuid().ToString('N')
$readerState=@{N=0}
$reader={ param($Phase) $readerState.N++; $s=& $fakeSample $Phase $(if ($Phase -eq 'before') {50} else {30}) 12; $s.UtcMs=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds(); $s }.GetNewClosure()
try {
    $measured=Invoke-Wtp20MeasuredApply -Reader $reader -SettleSeconds 0 -IntervalMs 0 -Apply ([scriptblock]::Create("[pscustomobject]@{Outcome='Applied';SessionId='$measureSession'}"))
    $failed=Invoke-Wtp20MeasuredApply -Reader $reader -SettleSeconds 0 -IntervalMs 0 -Apply { [pscustomobject]@{Outcome='FailedBeforeChanges';SessionId='x'} }
    $stored=Get-Wtp20Measurement $measureSession
    Assert ($measured.Measurement.Verdict -eq 'helped' -and [IO.File]::Exists($measured.MeasurementPath) -and $stored.Verdict -eq 'helped' -and
        !$failed.PSObject.Properties['Measurement'] -and $readerState.N -eq 15) 'measure-apply-record'
} finally {
    $recordPath=& $engineModule { param($s) Get-Wtp20MeasurementPath $s } $measureSession
    if ([IO.File]::Exists($recordPath)) { [IO.File]::Delete($recordPath) }
}
$realSamples=& $engineModule { Get-Wtp20MeasureSamples -Phase before -Count 5 -IntervalMs 200 }
Assert (@($realSamples).Count -eq 5 -and @($realSamples | Where-Object { $_.Status -eq 'measured' -and $null -ne $_.MemoryFreeGB }).Count -eq 5 -and
    @($realSamples | ForEach-Object UtcMs | Sort-Object -Unique).Count -eq 5) 'measure-real-samples'
$appSourceNow=$appSource
# AUDIT: U17-LAB - the measured apply also names the selected actions for the effect history.
Assert ($appSourceNow -match 'Invoke-Wtp20MeasuredApply -ActionIds @\(\$Argument\.SelectedId\) -Apply' -and $appSourceNow -match "measureRollback=\[string\]\`$Result\.SessionId" -and
    $appSourceNow -match "Operation='rollback';Data=@\{Id=\`$sessionId") 'measure-window-wired'
# AUDIT: MIG-11 - App.ps1 and each window part have at most 800 lines; App.ps1 dot-sources every
# App.*.ps1 part, in its own scope, and no part is left unlisted.
$appMain=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'App.ps1') -Raw -Encoding UTF8
$appParts=@(Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter 'App.*.ps1')
$appDotted=@([regex]::Matches($appMain,'(?m)^(?:if \(\$SelfTest\) \{ )?\. \(Join-Path \$PSScriptRoot ''(App\.[A-Za-z]+\.ps1)''\)') | ForEach-Object { $_.Groups[1].Value })
$longParts=@(@($appParts)+@(Get-Item -LiteralPath (Join-Path $PSScriptRoot 'App.ps1')) | Where-Object { @(Get-Content -LiteralPath $_.FullName).Count -gt 800 } | ForEach-Object { $_.Name+' over 800 lines' })
Assert ($appParts.Count -ge 4 -and !$longParts.Count -and
    !@($appParts | Where-Object { $_.Name -notin $appDotted }).Count -and $appDotted.Count -eq $appParts.Count) ('app-split-parts '+((@($appDotted)+@($longParts)) -join ','))
# AUDIT: MIG-11 - one window state object: the window files keep no script variable other than
# $script:windowState, and App.ps1 creates it before it loads any window file.
$windowFiles=@(@($appParts | ForEach-Object Name)+@('App.ps1','ConfirmationUi.ps1','ControlsUi.ps1','RecoveryUi.ps1','LiveUi.ps1','ManagementUi.ps1','SuiteUi.ps1','ToolsUi.ps1','Workflows.ps1','Startup.ps1','Appearance.ps1'))
$otherState=@(foreach ($windowFile in $windowFiles) {
    $windowAst=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $windowFile),[ref]$null,[ref]$null)
    $windowAst.FindAll({ param($a) $a -is [Management.Automation.Language.VariableExpressionAst] -and $a.VariablePath.UserPath -like 'script:*' -and $a.VariablePath.UserPath -ine 'script:windowState' },$true) | ForEach-Object { $windowFile+':'+$_.Extent.StartLineNumber }
    if ((Get-Content -LiteralPath (Join-Path $PSScriptRoot $windowFile) -Raw) -match 'Set-Variable -Scope Script') { $windowFile+':Set-Variable' }
})
$stateInit=$appMain.IndexOf('$script:windowState=@{}')
Assert (!$otherState.Count -and $stateInit -gt 0 -and $stateInit -lt $appMain.IndexOf(". (Join-Path `$PSScriptRoot 'Appearance.ps1')")) ('window-state-object '+(@($otherState | Select-Object -First 5) -join ','))
# AUDIT: RC4-01 - the status bar reads the step of the change in progress when the window starts;
# under strict mode a key that was never set stops the window, so App.ps1 sets it before
# App.Events.ps1 loads LiveUi.ps1 and installs the status bar.
$liveLoad=$appMain.IndexOf(". (Join-Path `$PSScriptRoot 'App.Events.ps1')")
$taskKeys=@('taskSince','taskProgress','taskStop' | Where-Object { $at=$appMain.IndexOf('$script:windowState.'+$_+'='); $at -lt $stateInit -or $at -gt $liveLoad })
Assert (!$taskKeys.Count -and $liveLoad -gt 0) ('rc4-window-task-keys '+($taskKeys -join ','))
# AUDIT: MIG-11 - parts are named by what they do (Registry, DebloatAppx, ...), not numbered.
$numberedParts=@(Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File -Include '*.ps1','*.psm1' | Where-Object { $_.Name -match '\.(\d+|Part\d+)\.ps1$' })
Assert (!$numberedParts.Count) ('no-numbered-parts '+(@($numberedParts | ForEach-Object Name) -join ','))
# AUDIT: MIG-04 - the v18 engine in area files of up to 800 lines; the loader lists every part,
# and the module exports its 45 functions (MIG-10: the WinTunePro 19 Legacy parts are gone;
# MIG-12: Get-Wtp19VerdictLabel reads the verdict labels from the catalogs).
$engineDir=Join-Path $PSScriptRoot 'engine'
$engineParts=@(Get-ChildItem -LiteralPath $engineDir -File -Filter '*.ps1')
$engineV18=& $engineModule { Import-Wtp20Component Engine.V18; Get-Module WinTunePro.Engine.V18 | Select-Object -First 1 }
$listedParts=@(& $engineV18 { $script:Wtp18EngineParts })
Assert (!@($engineParts | Where-Object { @(Get-Content -LiteralPath $_.FullName).Count -gt 800 }).Count -and
    !@($engineParts | Where-Object { $_.Name -ne 'Engine.Load.ps1' -and $_.Name -notin $listedParts }).Count -and ($listedParts.Count -eq 15 -and $listedParts -contains '..\shared\Evidence.ps1') -and
    $engineV18.Path -eq (Join-Path $engineDir 'WinTunePro.Engine.V18.psm1') -and
    $engineV18.ExportedFunctions.Count -eq 45 -and $engineV18.ExportedFunctions.ContainsKey('Test-Wtp18EntryRollbackable')) ('engine-split-parts '+$engineV18.ExportedFunctions.Count)
# AUDIT: MIG-06 - the engine source used LF line endings and its here-strings (reports, scripts)
# carry them; the parts keep LF so those texts stay byte for byte as before the split.
Assert (!@($engineParts | Where-Object { [IO.File]::ReadAllText($_.FullName).Contains("`r`n") }).Count) 'engine-parts-line-endings'
# AUDIT: MIG-08 - the window and the engine read data\v18 from v20.
$dataV20=Join-Path $PSScriptRoot 'data\v18'
$engineData=& $engineV18 { Get-Wtp18DataRoot }
$windowRoot=& $engineModule { $script:projectRoot }
Assert ([IO.File]::Exists((Join-Path $dataV20 'version.json')) -and
    [IO.Path]::GetFullPath($engineData) -eq [IO.Path]::GetFullPath($dataV20) -and [IO.Path]::GetFullPath($windowRoot) -eq [IO.Path]::GetFullPath($PSScriptRoot)) 'data-v18-in-v20'
# AUDIT: MIG-05 - Games, Measure and Hardening in v20 folders: parts up to 800 lines, every part
# listed by its loader, the exports without the WinTunePro 19 Legacy parts (MIG-10).
$splitModules=@(@{Folder='games';Name='WinTunePro.Games';Load='Games.Load.ps1';Exports=20},
    @{Folder='measure';Name='WinTunePro.Measure';Load='Measure.Load.ps1';Exports=10},
    @{Folder='hardening';Name='WinTunePro.Hardening';Load='Hardening.Load.ps1';Exports=9})
$splitProblems=foreach ($sm in $splitModules) {
    $folder=Join-Path $PSScriptRoot $sm.Folder
    $module=Import-Module (Join-Path $folder ($sm.Name+'.psm1')) -PassThru -Force -DisableNameChecking
    try {
        $listed=@(& $module { $script:Wtp18ModuleParts })
        foreach ($part in @(Get-ChildItem -LiteralPath $folder -File -Filter '*.ps1')) {
            if (@(Get-Content -LiteralPath $part.FullName).Count -gt 800) { $sm.Folder+'\'+$part.Name+' too long' }
            if ($part.Name -ne $sm.Load -and $part.Name -notin $listed) { $sm.Folder+'\'+$part.Name+' not loaded' }
        }
        if ($module.ExportedFunctions.Count -ne $sm.Exports) { $sm.Name+' exports '+$module.ExportedFunctions.Count }
    } finally { Remove-Module $module -Force }
}
Assert (!@($splitProblems).Count) ('module-split-parts '+(@($splitProblems) -join '; '))
# AUDIT: BETA-03 BETA-05 - one version in version.json, README and the ZIP name; beta warning on top of README.
$releaseInfo=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'version.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$readme=@(Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'README.txt') -Encoding UTF8)
$releaseText=Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'docs\RELEASE.txt') -Raw -Encoding UTF8
# Ultimate RC: 20.0.0-rc.N is "20 RC N" in WinTunePro-20-rc-N.zip; a stable 20.0.0 is "20" in WinTunePro-20.0.0.zip.
$releaseKind=[regex]::Match([string]$releaseInfo.Version,'^20\.0\.0-(beta|rc)\.(\d+)$')
$releaseLabel=if ($releaseKind.Success) { '20 '+$(if ($releaseKind.Groups[1].Value -eq 'rc') { 'RC' } else { 'beta' })+' '+$releaseKind.Groups[2].Value } else { '20' }
$zipName='WinTunePro-'+$(if ($releaseKind.Success) { '20-'+$releaseKind.Groups[1].Value+'-'+$releaseKind.Groups[2].Value } else { [string]$releaseInfo.Version })+'.zip'
$releaseChannel=if (!$releaseKind.Success) { 'stable' } else { $releaseKind.Groups[1].Value }
Assert ($releaseInfo.Version -match '^20\.0\.0(-(beta|rc)\.\d+)?$' -and $releaseInfo.Label -eq $releaseLabel -and [string]$releaseInfo.Channel -eq $releaseChannel -and
    $readme[0].Contains($releaseInfo.Label) -and $readme[0].Contains($releaseInfo.Version) -and $releaseText.Contains($zipName) -and
    $releaseText.Contains('v'+$releaseInfo.Version)) 'release-version-unified'
$top=($readme | Select-Object -First 24) -join "`n"
Assert ($top -match $(if ($releaseChannel -eq 'rc') { '\(RC\)' } elseif ($releaseChannel -eq 'beta') { 'BETA' } else { 'Authenticode' }) -and $top -match 'Authenticode' -and $top -match 'punkt przywracania' -and $top -match 'restore point' -and
    ([regex]::Matches($top,'PowerShell 5\.1').Count -ge 2) -and ([regex]::Matches($top,'https://github\.com/\S+/issues').Count -ge 2)) 'readme-beta-warning'
# AUDIT: A11 - the bug template names the current version and channel; README does not promise a start check of every file.
$a11Template=[IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) '.github\ISSUE_TEMPLATE\bug_report.md'))
$a11Readme=[IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'README.md'))
Assert ($a11Template.Contains($releaseInfo.Version) -and ($releaseChannel -eq 'beta' -or $a11Template -cnotmatch '\bbeta\b') -and $a11Readme -notmatch 'sumy wszystkich plików|checks all files') 'a11-release-labels'
# AUDIT: A01 - undo of a change cut off before its journal update (no post-image): the saved value returns
# while the setting holds the value before the change or the value the action writes; a value changed
# later is kept with rollback_conflict (temporary HKCU\Software\WinTunePro-A01-<guid> key, removed).
$a01Key='HKCU:\Software\WinTunePro-A01-'+[guid]::NewGuid().ToString('N')
try {
    New-Item -Path $a01Key -Force | Out-Null
    $a01=foreach ($now in @(0,7,1)) {
        New-ItemProperty -Path $a01Key -Name Probe -Value $now -PropertyType DWord -Force | Out-Null
        $a01Entry=[pscustomobject]@{Type='registry';AfterState=$null
            BeforeState=@([pscustomobject]@{Path=$a01Key;Name='Probe';PathExists=$true;Exists=$true;Value=1;ValueType='DWord';ReadSucceeded=$true;Error=$null})
            DesiredState=@([pscustomobject]@{Path=$a01Key;Name='Probe';Desired=0;ValueType='DWord'})}
        $a01Code=try { & $engineV18 { param($e) Invoke-Wtp18RollbackEntry -Entry $e } $a01Entry | Out-Null; 'ok' } catch { $_.Exception.Message }
        '{0}:{1}:{2}' -f $now,$a01Code,(Get-ItemProperty -Path $a01Key -Name Probe).Probe
    }
    Assert (($a01 -join '|') -ceq '0:ok:1|7:rollback_conflict:7|1:ok:1') ('a01-crash-undo-keeps-later-change '+($a01 -join '|'))
} finally { Remove-Item -LiteralPath $a01Key -Recurse -Force -ErrorAction SilentlyContinue }
# AUDIT: A02 - the emergency console says "done" only when the result names no failure and History no
# longer lists the change as open (functions taken from Recovery.ps1 as written; no Windows change).
$rvAst=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'Recovery.ps1'),[ref]$null,[ref]$null)
$rvDefs=@($rvAst.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in @('Get-RvText','Get-RvMessage','Format-RvResult','Get-RvKey','Get-RvProblems','Get-RvVerdict') },$true))
$a02=& {
    $Language='pl'; $engine=$null
    function Get-Wtp20Text { throw 'no_text' }
    foreach ($def in $rvDefs) { . ([scriptblock]::Create($def.Extent.Text)) }
    $ok=[pscustomobject]@{ActionId='a';Status='RolledBack';Error=$null}
    $bad=[pscustomobject]@{ActionId='b';Status='RollbackFailed';Error='rollback_conflict'}
    $event=[pscustomobject]@{Kind='profile';Undo='rollback';Data=[pscustomobject]@{SessionId='s-1'}}
    @((Get-RvVerdict @($ok,$bad) $false).State,(Get-RvVerdict @($ok) $false).State,(Get-RvVerdict $null $true).State,
      (Get-RvVerdict ([pscustomobject]@{State='recovery-required'}) $false).State,(Get-RvVerdict ([pscustomobject]@{State='rolled-back'}) $false).State,
      (@((Get-RvVerdict @($bad) $true).Problems) -join ';'),[string](Format-RvResult $null),
      ((Get-RvKey $event) -eq (Get-RvKey ([pscustomobject]@{Kind='profile';Undo='rollback';Data=@{SessionId='s-1'}}))),
      ((Get-RvKey $event) -eq (Get-RvKey ([pscustomobject]@{Kind='profile';Undo='rollback';Data=[pscustomobject]@{SessionId='s-2'}})))) -join '|'
}
Assert ($rvDefs.Count -eq 6 -and $a02 -ceq 'failed|done|open|failed|done|b — rollback_conflict||True|False') ('a02-console-done-only-when-closed '+$a02)
# AUDIT: RC4-10 - power plan names keep their letters after the console encoding was switched to UTF-8 (as
# classic\Classic.ps1 does): the powercfg output is decoded with the system OEM code page.
$rc410=& $engineModule {
    $previous=[Console]::OutputEncoding
    try {
        try { [Console]::OutputEncoding=[Text.Encoding]::UTF8 } catch { $null=$_ }
        $names=@(Get-Wtp20PowerPlans | ForEach-Object { [string]$_.Name })
    } finally { try { [Console]::OutputEncoding=$previous } catch { $null=$_ } }
    $page=[int][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Nls\CodePage','OEMCP',0)
    @(((Get-Wtp20OemEncoding).CodePage -eq $page),($names.Count -gt 0),(($names -join '').IndexOf([char]0xFFFD) -lt 0)) -join '|'
}
Assert ($rc410 -ceq 'True|True|True') ('rc4-power-names-oem '+$rc410)
# AUDIT: A2-03 A2-06 A2-07 A2-11 A2-12 A2-13 A2-14 A2-15 - the WinTunePro 19 functions restored in beta 13 have their own checks.
. (Join-Path $PSScriptRoot 'Test-Engine.Restored.ps1')
Write-Output ('TOTAL '+$script:count+' passed; PowerShell '+$PSVersionTable.PSVersion)
