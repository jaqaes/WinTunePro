$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -Force
$script:count=0
function Assert($Condition,$Name){if(!$Condition){throw ('FAIL '+$Name)};$script:count++;Write-Output ('PASS '+$Name)}
function Reject($Block,$Name){$failed=$false;try{& $Block | Out-Null}catch{$failed=$true};Assert $failed $Name}
$a=[pscustomobject]@{SchemaVersion='wtp20.analysis/1';Id='test';Timestamp=[DateTime]::UtcNow.ToString('o');Measurements=@()}
foreach($tier in @('Safe','Balanced','Advanced')){$p=New-Wtp20Plan $a $tier;Assert ($p.Reason -eq 'insufficient-evidence' -and $p.Actions.Count -eq 0) ('insufficient-evidence-'+$tier)}
$high='8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$balanced='381b4222-f694-41f0-9685-ff5bb260df2e'
$third='a1841308-3541-4fab-bc81-f71556f20b4a'
$plans=@(
    [pscustomobject]@{Guid=$high;Name='High performance';Active=$true},
    [pscustomobject]@{Guid=$balanced;Name='Balanced (OEM)';Active=$false},
    [pscustomobject]@{Guid=$third;Name='Power saver';Active=$false}
)
$a.Measurements=@(
    [pscustomobject]@{Id='battery';Status='measured';Value=@([pscustomobject]@{BatteryStatus=1})},
    [pscustomobject]@{Id='power';Status='measured';Value=$high},
    [pscustomobject]@{Id='powerPlans';Status='measured';Value=$plans}
)
$p=New-Wtp20Plan $a
Assert ($p.Candidates.Count -eq 1 -and $p.Candidates[0].Eligibility -eq 'preview-only' -and $p.Actions.Count -eq 0) 'safe-tier-preview'
$smart=New-Wtp20Plan $a Balanced
Assert ($smart.Actions.Count -eq 1 -and $smart.Actions[0].TargetGuid -eq $balanced) 'balanced-selects-power-action'
Assert ((New-Wtp20Plan $a Advanced).Actions.Count -eq 1) 'advanced-does-not-add-speculative-actions'
$a.Measurements[0].Value[0].BatteryStatus=2
Assert ((New-Wtp20Plan $a Balanced).Actions.Count -eq 0) 'plugged-in-no-recommendation'
$a.Measurements[0].Value[0].BatteryStatus=1
$a.Measurements[2].Value=@($plans[0],$plans[2])
Assert ((New-Wtp20Plan $a Balanced).Reason -eq 'balanced-unavailable') 'stock-plan-absent'
$a.Measurements[2].Value=$plans
$p2=New-Wtp20Plan $a;Assert (($p | ConvertTo-Json -Depth 20 -Compress) -eq ($p2 | ConvertTo-Json -Depth 20 -Compress)) 'determinism'
$a.Measurements[0].Status='unavailable';Assert ((New-Wtp20Plan $a).Candidates.Count -eq 0) 'missing-evidence-no-inference'
$a.Measurements+= $a.Measurements[0];Reject {New-Wtp20Plan $a} 'duplicate-evidence'
$a.Measurements=@();$a.Timestamp=[DateTime]::UtcNow.AddHours(-1).ToString('o');Reject {New-Wtp20Plan $a} 'stale-analysis'
$a.Timestamp=[DateTime]::UtcNow.AddHours(1).ToString('o');Reject {New-Wtp20Plan $a} 'future-analysis'
$a.Timestamp=[DateTime]::UtcNow.ToString('o');$a.SchemaVersion='bad';Reject {New-Wtp20Plan $a} 'schema-rejected';$a.SchemaVersion='wtp20.analysis/1'
$c=[pscustomobject]@{SchemaVersion='wtp20.command/1';Id=[guid]::NewGuid().ToString();CorrelationId=[guid]::NewGuid().ToString();Timestamp=[DateTime]::UtcNow.ToString('o');Operation='apply'}
Reject {Invoke-Wtp20Command $c} 'apply-not-supported'
$c.Operation='plan';$c | Add-Member Analysis $a;$c | Add-Member Tier 'Safe';$e=Invoke-Wtp20Command $c;Assert ($e.Id -eq $c.Id -and $e.CorrelationId -eq $c.CorrelationId) 'correlation'
$c | Add-Member IsAdmin $true;Reject {Invoke-Wtp20Command $c} 'client-privilege-rejected'
$pl=Get-Content (Join-Path $PSScriptRoot 'pl-PL.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$en=Get-Content (Join-Path $PSScriptRoot 'en-US.json') -Raw -Encoding UTF8 | ConvertFrom-Json
Assert (($pl.PSObject.Properties.Name -join ',') -eq ($en.PSObject.Properties.Name -join ',')) 'catalog-parity'
Assert (($pl.powerMessages.PSObject.Properties.Name -join ',') -eq ($en.powerMessages.PSObject.Properties.Name -join ',')) 'power-message-parity'
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-test-'+[guid]::NewGuid().ToString('N')+'.json')
try {Write-Wtp20Json $tmp @{State='before'};Write-Wtp20Json $tmp @{State='after'};Assert ((Get-Content $tmp -Raw | ConvertFrom-Json).State -eq 'after') 'atomic-replace'}finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)};if([IO.File]::Exists($tmp+'.bak')){[IO.File]::Delete($tmp+'.bak')}}
$quiet=Get-Wtp20Score @([pscustomobject]@{Id='restart';Status='measured';Value=$false},[pscustomobject]@{Id='gpu';Status='measured';Value=[pscustomobject]@{AgeDays=30}})
Assert ($quiet.Score -eq 100 -and $quiet.Total -eq 2) 'score-clear'
$rough=Get-Wtp20Score @([pscustomobject]@{Id='restart';Status='measured';Value=$true},[pscustomobject]@{Id='gpu';Status='measured';Value=[pscustomobject]@{AgeDays=400}})
Assert ($rough.Score -eq 80 -and $rough.Passed -eq 0 -and $rough.Total -eq 2) 'score-failed-checks'
$heavy=Get-Wtp20Score @(
    [pscustomobject]@{Id='processes';Status='measured';Value=250},
    [pscustomobject]@{Id='startupCount';Status='measured';Value=40},
    [pscustomobject]@{Id='cpu';Status='measured';Value=50}
)
# AUDIT: SC-03 RC2-01 - transient load never changes the configuration rating.
Assert ($heavy.Score -eq 88 -and $heavy.Total -eq 1) 'score-startup-only'
$unknown=Get-Wtp20Score @([pscustomobject]@{Id='gpu';Status='measured';Value=[pscustomobject]@{AgeDays=$null}})
Assert ($null -eq $unknown.Score) 'score-skips-unknown'
$sample=ConvertFrom-Wtp20PowerList "GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced (OEM))`r`nGUID: 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c  (High performance) *"
Assert ($sample.Count -eq 2 -and $sample[1].Active -and $sample[0].Name -eq 'Balanced (OEM)') 'power-list-parse'
$startup=Get-Wtp20StartupList
Assert ($startup.ReadOnly -and $startup.Kind -eq 'startup' -and $startup.Count -ge 0) 'startup-readonly'
$clear=New-Wtp20Plan ([pscustomobject]@{
    SchemaVersion='wtp20.analysis/1';Id='clear';Timestamp=[DateTime]::UtcNow.ToString('o')
    Measurements=@([pscustomobject]@{Id='power';Status='measured';Value=$balanced})
})
Assert ($clear.Reason -eq 'no-recommended-changes' -and $clear.Candidates.Count -eq 0) 'no-recommended-changes'
$activePlan=@(Get-Wtp20PowerPlans | Where-Object {$_.Active} | Select-Object -First 1)
Reject {Invoke-Wtp20PowerPlan -Plan $smart -PowerLab} 'power-execution-requires-consent'
Reject {Invoke-Wtp20PowerPlan -Plan $smart -Consent} 'power-execution-requires-lab'
$still=@(Get-Wtp20PowerPlans | Where-Object {$_.Active} | Select-Object -First 1)
Assert ($activePlan.Guid -eq $still.Guid) 'power-switch-unchanged'
$desk=[pscustomobject]@{SchemaVersion='wtp20.analysis/1';Id='desk';Timestamp=[DateTime]::UtcNow.ToString('o');Measurements=@(
    [pscustomobject]@{Id='battery';Status='measured';Value='absent'},
    [pscustomobject]@{Id='processes';Status='measured';Value=40},
    [pscustomobject]@{Id='memory';Status='measured';Value=32},
    [pscustomobject]@{Id='power';Status='measured';Value=$balanced}
)}
Assert ((Select-Wtp20SmartProfile $desk).Profile -eq 'balanced') 'smart-balanced-desktop'
$busyDesk=$desk
$busyDesk.Measurements=@($desk.Measurements | Where-Object Id -ne 'processes')+@([pscustomobject]@{Id='processes';Status='measured';Value=200})
# AUDIT: SC-06 - a busy moment no longer picks the profile; the goal and the hardware do.
Assert ((Select-Wtp20SmartProfile $busyDesk).Profile -eq 'balanced') 'smart-ignores-process-count'
Assert ((Select-Wtp20SmartProfile $desk -Goal gaming).Profile -eq 'gaming' -and (Select-Wtp20SmartProfile $desk -Goal work).Profile -eq 'workstation') 'smart-goal-desktop'
$laptop=[pscustomobject]@{SchemaVersion='wtp20.analysis/1';Id='lap';Timestamp=[DateTime]::UtcNow.ToString('o');Measurements=@(
    [pscustomobject]@{Id='battery';Status='measured';Value=@([pscustomobject]@{BatteryStatus=2})},
    [pscustomobject]@{Id='processes';Status='measured';Value=40},
    [pscustomobject]@{Id='power';Status='measured';Value=$balanced}
)}
Assert ((Select-Wtp20SmartProfile $laptop).Profile -eq 'laptop') 'smart-laptop'
Assert ((Select-Wtp20SmartProfile $laptop -Goal gaming).Profile -eq 'laptop-gaming-safe' -and (Select-Wtp20SmartProfile $laptop -Goal work).Profile -eq 'office-laptop') 'smart-goal-laptop'
$onBattery=$laptop
$onBattery.Measurements[0].Value[0].BatteryStatus=1
Assert ((Select-Wtp20SmartProfile $onBattery).Profile -eq 'battery-saver') 'smart-battery'
Reject { New-Wtp20PowerPreset -Goal cool } 'preset-requires-consent'
$journalDir=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-journal-' + [guid]::NewGuid().ToString('N'))
try {
    Reject {Save-Wtp20Journal -Plan $clear -Consent denied -Directory $journalDir} 'journal-consent'
    $saved=Save-Wtp20Journal -Plan $clear -Consent granted -Directory $journalDir
    Assert ($saved.Result -eq 'not-executed' -and $saved.Consent -eq 'preview-only' -and $saved.Rollback -eq 'not-required') 'journal-not-executed'
    $undo=Undo-Wtp20Journal $saved
    Assert ((-not $undo.Changed) -and $undo.Status -eq 'not-executed') 'journal-undo-noop'
    $saved.Result='executed'
    Reject {Undo-Wtp20Journal $saved} 'journal-undo-unproven'
    $saved.Result='not-executed'
    $excluded=Save-Wtp20Journal -Plan $smart -Consent granted -Directory $journalDir -ExcludeActions
    Assert ($excluded.PreviewActions.Count -eq 1 -and $excluded.SelectedActionCount -eq 0 -and $excluded.Actions.Count -eq 0) 'journal-preserves-unselected-preview'
    Assert (@(Get-Wtp20Journal -Directory $journalDir).Count -eq 2) 'journal-read'
} finally {if(Test-Path -LiteralPath $journalDir){Remove-Item -LiteralPath $journalDir -Recurse -Force}}
$tune=New-Wtp20TunePlan
Assert ($tune.SchemaVersion -eq 'wtp20.tune-plan/1' -and @($tune.Decisions).Count -eq 3) 'tune-review'
Assert (@($tune.Actions | Where-Object Decision -ne 'proposed').Count -eq 0) 'tune-actions-are-proposed'
$repairReview=Get-Wtp20RepairReview
Assert ($repairReview.SchemaVersion -eq 'wtp20.repair-review/1' -and @($repairReview.Actions).Count -eq 3) 'repair-review'
$diag=Get-Wtp20ExtendedAnalysis
Assert ($diag.SchemaVersion -eq 'wtp20.diagnostics/1' -and $diag.CPU.Name) 'extended-analysis'
Reject { Invoke-Wtp20Workflow -Operation 'repair-run' -Argument 'image-check' } 'repair-requires-consent'
Reject { Invoke-Wtp20Workflow -Operation 'repair-run' -Argument 'image-check' -Consent } 'repair-blocked-without-host'
Reject { Invoke-Wtp20Workflow -Operation 'tune-run' -Argument $tune -Consent } 'tune-blocked-without-host'
$nativeModule=Get-Module Engine
$labRejection=& $nativeModule {
    function Get-Wtp20PowerLabStatus { 'lab-vm-required' }
    try { Assert-Wtp20LabConsent -PowerLab -HostConsent -Consent; 'unexpected-permission' }
    catch { $_.Exception.Message }
}
Assert ($labRejection -eq 'lab-vm-required') 'lab-ignores-host-consent'
Reject { Invoke-Wtp20Repair -Action files-repair -HostConsent -Consent } 'repair-write-is-lab-only'
# AUDIT: P1-10 - repair goes through the UAC bridge with a limit that fits the tool. Every call here
# stops before UAC: an unknown action first, then the missing consent.
$unknownRepair=try { Invoke-Wtp20Workflow -Operation 'repair-run' -Argument 'format-c' -HostConsent -Consent; 'started' } catch { $_.Exception.Message }
Assert ($unknownRepair -eq 'unknown_repair_action') 'repair-unknown-action'
$guardedRepair=& $nativeModule { try { Invoke-Wtp20GuardedOperation -Operation 'repair' -Argument @{Action='image-check'}; 'started' } catch { $_.Exception.Message } }
Assert ($guardedRepair -eq 'consent_required') 'repair-guarded-operation'
Assert ((& $nativeModule { Get-Wtp20ElevatedTimeLimit -Operation 'repair' -Argument @{Action='image-check'} }) -eq 900 -and
    (& $nativeModule { Get-Wtp20ElevatedTimeLimit -Operation 'repair' -Argument @{Action='files-repair'} }) -eq 2100) 'repair-elevated-time-limit'
# AUDIT: Z-13 P0-10 - limits from the beta 10 list and a real hung process ended by its own PID.
$platformText=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Platform.ps1') -Raw
$suiteText=(@(Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter 'Suite*.ps1' | Where-Object Name -ne 'SuiteUi.ps1' | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw })) -join "`n"  # AUDIT: MIG-11 - Suite.ps1 and Suite.Tools.ps1
Assert ($platformText -match "else \{ 1800000 \}" -and $platformText -match "'/PID',\[string\]\`$process\.Id,'/T','/F'" -and
    (& $nativeModule { Get-Wtp20WingetTimeoutMs }) -eq 600000 -and $suiteText -notmatch 'WaitForExit\(900000\)' -and
    ([regex]::Matches($suiteText,'Get-Wtp20WingetTimeoutMs\)').Count -ge 2) -and $suiteText -match '\$process\.Kill\(\)') 'tool-time-limits'
$pingPath=Join-Path ([Environment]::SystemDirectory) 'PING.EXE'
$pingBefore=@(Get-Process -Name PING -ErrorAction SilentlyContinue | ForEach-Object Id)
$hung=& $nativeModule { param($p) try { Invoke-Wtp20NativeTool -Path $p -Arguments @('-n','30','127.0.0.1') -TimeoutMs 1500; 'finished' } catch { $_.Exception.Message } } $pingPath
Start-Sleep -Milliseconds 300
# Only ping processes this test started: other test runs on the same computer may run ping too.
$pingLeft=@(Get-CimInstance -ClassName Win32_Process -Filter "Name='PING.EXE' AND ParentProcessId=$PID" -OperationTimeoutSec 30 -ErrorAction SilentlyContinue | Where-Object { $_.ProcessId -notin $pingBefore })
Assert ($hung -eq 'tool_timeout: PING.EXE' -and !$pingLeft.Count) 'tool-timeout-ends-process'
$direct=0
# AUDIT: MIG-04 MIG-06 MIG-07 MIG-10 - the v18 modules, v20\shared and v20\classic: powercfg runs only
# through the limited helpers (Invoke-WtpPowerCfgLimited, Invoke-Wtp18PowerCfgLimited, ...).
foreach ($file in @(foreach ($moduleFolder in @('engine','games','measure','hardening','shared','classic')) { Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot $moduleFolder) -File -Filter '*.ps1' })) {
    $text=Get-Content -LiteralPath $file.FullName -Raw
    $direct+=[regex]::Matches($text,'&\s*"\$env:SystemRoot\\System32\\powercfg\.exe"').Count
}
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'shared\Power.ps1'),[ref]$null,[ref]$null)
$helper=$ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-WtpPowerCfgLimited' },$true)
# AUDIT: Z-13 - the timeout path runs the same helper code against PING.EXE (about 4 s), so the 1 ms
# limit always hits; powercfg /list sometimes finished first and failed this test at random.
$slowHelper=$helper.Extent.Text.Replace('Invoke-WtpPowerCfgLimited','Invoke-WtpPowerCfgSlowProbe').Replace("'powercfg.exe'","'PING.EXE'")
$powerCheck=[scriptblock]::Create($helper.Extent.Text+"`r`n"+$slowHelper+@'

$active=Invoke-WtpPowerCfgLimited @('/getactivescheme')
$okCode=$LASTEXITCODE
$late=try { Invoke-WtpPowerCfgSlowProbe @('-n','5','127.0.0.1') -TimeoutMs 1; 'finished' } catch { $_.Exception.Message }
[pscustomobject]@{Guid=(($active -join ' ') -match '[0-9a-fA-F]{8}-');Code=$okCode;Late=$late;LateCode=$LASTEXITCODE}
'@)
$power=& $powerCheck
Assert ($direct -eq 0 -and $slowHelper.Contains("'PING.EXE'") -and $power.Guid -and $power.Code -eq 0 -and $power.Late -like 'powercfg timed out after 0 s and was ended (PID *)' -and $power.LateCode -eq 1460) 'powercfg-shared-time-limit'
# Every runtime script: no direct powercfg/DISM/SFC/winget call outside a limited helper, no kill by name.
$unbounded=@(Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter '*.ps1') + @(Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter '*.psm1') +
    @(foreach ($moduleFolder in @('engine','games','measure','hardening','shared','classic')) { Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot $moduleFolder) -File -Filter '*.ps1' })
$unboundedHits=@($unbounded | Where-Object { $_.Name -notlike 'Test-*' } | Select-String -Pattern '(&\s*"?\$env:SystemRoot\\System32\\(powercfg|dism|sfc)\.exe"?|^\s*(\$\w+\s*=\s*)?\(?\s*&?\s*(powercfg|winget|dism|sfc)(\.exe)?\s+[/-]|Start-Process[^\r\n]*(sfc|dism|winget|powercfg)[^\r\n]*-Wait|^\s*winget\s+\w)')
$coreText=@(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'classic') -Filter '*.ps1' | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n"  # beta 13: the core parts are named by responsibility
# AUDIT: MIG-10 - classic runs external tools through Invoke-WtpToolLimited (30 min by default); the
# v19 helper with the per-tool table was reached only by the v19 menus and left with them.
Assert (!$unboundedHits.Count -and $coreText -match 'function Invoke-WtpToolLimited \{' -and
    $coreText -notmatch 'Get-Process -Name \$pn') ('tool-time-limits-everywhere'+$(if ($unboundedHits.Count) { ': '+$unboundedHits[0].Filename+':'+$unboundedHits[0].LineNumber }))
# AUDIT: P1-09 - which changes need a restore point; the policy read works without UAC; with System
# Restore off by policy the change stops before UAC (fakes make sure nothing elevates or runs here).
Assert ((Test-Wtp20NeedsRestorePoint -Operation 'debloat' -Argument @{Tier='standard';Persist=$false}) -eq $false -and
    (Test-Wtp20NeedsRestorePoint -Operation 'debloat' -Argument @{Tier='maximum';Persist=$true}) -and
    (Test-Wtp20NeedsRestorePoint -Operation 'appx-remove' -Argument @{}) -and
    (Test-Wtp20NeedsRestorePoint -Operation 'hardening' -Argument @{Tier='DisableVbs'}) -eq $false) 'restore-point-operations'
$restorePolicy=Get-Wtp20RestorePointPolicy
Assert ($restorePolicy.Drive -match '^[A-Za-z]:$' -and $restorePolicy.DisableSR -is [bool] -and $restorePolicy.DisableConfig -is [bool]) 'restore-point-policy-read'
$policyBlock=& $nativeModule {
    function Get-Wtp20RestorePointPolicy { [pscustomobject]@{DisableSR=$true;DisableConfig=$false;Drive='C:'} }
    function Start-Process { throw 'test_must_not_elevate' }
    function Invoke-Wtp20GuardedLocal { throw 'test_must_not_run' }
    try { Invoke-Wtp20GuardedOperation -Operation 'appx-remove' -Argument @{Selection=@();Language='pl'} -HostConsent -Consent; 'started' } catch { $_.Exception.Message }
}
Assert ($policyBlock -eq 'restore_point_policy') 'restore-point-policy-blocks'
$restoreLines=(@(Format-Wtp20DebloatPlanLines ([pscustomobject]@{Tier='maximum';Persist=$true;Items=@();Unchanged=0}) 'pl') -join ' ')
$standardLines=(@(Format-Wtp20DebloatPlanLines ([pscustomobject]@{Tier='standard';Persist=$false;Items=@();Unchanged=0}) 'pl') -join ' ')
Assert ($restoreLines -match 'punkt przywracania' -and $standardLines -notmatch 'punkt przywracania') 'restore-point-consent-line'
# AUDIT: P1-07b - a cause with a repair key gets the place to repair it, named as in the window.
$causeLines=@(& $nativeModule { ConvertTo-Wtp20CauseLines -Lines @('[HIGH] WMI | hint | repair=WMI','[~12 s] Service | hint') -Language 'en' })
Assert ($causeLines.Count -eq 3 -and $causeLines[0] -eq '[HIGH] WMI | hint' -and $causeLines[1] -like '*Repair*winmgmt*' -and $causeLines[2] -eq '[~12 s] Service | hint') 'causes-repair-key'
# AUDIT: P1-11b - events 101-110 are grouped by name and sorted by the largest delay (fake log, no UAC).
$bootDelays=& $nativeModule {
    function Get-WinEvent { [CmdletBinding()] param($FilterHashtable,$MaxEvents,$ListLog)
        foreach ($row in @(@{Id=103;Name='SysMain';Delay=4100},@{Id=103;Name='SysMain';Delay=2500},@{Id=101;Name='Steam';Delay=9000})) {
            $xml='<Event><EventData><Data Name="FriendlyName">'+$row.Name+'</Data><Data Name="DegradationTime">'+$row.Delay+'</Data></EventData></Event>'
            [pscustomobject]@{Id=$row.Id} | Add-Member -MemberType ScriptMethod -Name ToXml -Value ([scriptblock]::Create("'"+$xml+"'")) -PassThru
        }
    }
    Get-Wtp20BootDelays
}
Assert (($bootDelays.En -join '|') -match 'Steam \(app\) \| 1× \| \+9[.,]0 s\|• SysMain \(service\) \| 2× \| \+4[.,]1 s') 'boot-delays'
Assert ((& $nativeModule { Test-Wtp20BootLogReadable }) -is [bool] -and (& $nativeModule { Get-Wtp20ElevatedTimeLimit -Operation 'boot-read' }) -eq 120) 'boot-read-route'
# AUDIT: P1-11d - the automation page shows the task state, its last run and its rules (fake task).
$automationView=& $nativeModule {
    function Get-ScheduledTask { [CmdletBinding()] param($TaskName) [pscustomobject]@{State='Ready';Triggers=@([pscustomobject]@{CimClass=[pscustomobject]@{CimClassName='MSFT_TaskLogonTrigger'}})} }
    function Get-ScheduledTaskInfo { [CmdletBinding()] param($InputObject) [pscustomobject]@{LastTaskResult=0;LastRunTime=[datetime]'2026-12-01 08:00'} }
    Get-Wtp20AutomationStatus
}
Assert (($automationView.LinesEn -join ' ') -match 'ready, starts at sign-in' -and ($automationView.LinesEn -join ' ') -match 'result: no error') 'automation-state'
# AUDIT: P1-11a P1-11e P1-11f D-15 - library without the 12-folder cap, winget result per exit code,
# Windows 10 Start keys picked by name only.
$libraryFixture=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-library-'+[guid]::NewGuid().ToString('N'))
try {
    foreach ($index in 1..15) { [void][IO.Directory]::CreateDirectory((Join-Path $libraryFixture ('session-'+$index))) }
    $library=Get-Wtp20LibraryIndex -Root $libraryFixture
    Assert (@($library.LinesEn | Where-Object { $_ -like 'session-*' }).Count -eq 15 -and $library.LinesEn -contains 'Folders: 15') 'library-all-folders'
} finally { if (Test-Path -LiteralPath $libraryFixture) { Remove-Item -LiteralPath $libraryFixture -Recurse -Force } }
$wingetKinds=@(0,3010,-1978335135,-1978335212,5 | ForEach-Object { (& $nativeModule { param($c) Get-Wtp20WingetResult -Code $c } $_).Kind }) -join ','
Assert ($wingetKinds -eq 'installed,installed,skipped,failed,failed') 'winget-per-package-codes'
$tileKeys=@(& $nativeModule { Get-Wtp20StartTileKeys -Names @('$de${1}$start.tilegrid$windows.data.curatedtilecollection.tilecollection','$de${2}$windows.data.notifications.quickactioncollection') })
Assert ($tileKeys.Count -eq 1 -and $tileKeys[0] -like '*start.tilegrid*') 'start10-keys'
# AUDIT: NF-07 - domain membership is read without WMI; on a domain computer every change stops
# before UAC, while undo stays allowed (fakes: nothing elevates and nothing changes here).
Assert ((& $nativeModule { [int](Initialize-Wtp20Native)::JoinStatus() }) -in @(1,2,3) -and (Test-Wtp20DomainMember) -is [bool]) 'domain-join-read'
$domainGate=& $nativeModule {
    function Test-Wtp20DomainMember { $true }
    function Start-Process { throw 'test_must_not_elevate' }
    function Invoke-Wtp20GuardedLocal { throw 'test_must_not_run' }
    $change=try { Invoke-Wtp20GuardedOperation -Operation 'privacy' -Argument @{Ids=@('tips');Language='pl'} -HostConsent -Consent; 'started' } catch { $_.Exception.Message }
    $mode=try { Set-Wtp20PowerMode -Mode balanced -Consent; 'changed' } catch { $_.Exception.Message }
    $undo=try { Assert-Wtp20LabConsent -HostConsent -Consent -AllowOnDomain; 'allowed' } catch { $_.Exception.Message }
    $plain=try { Assert-Wtp20LabConsent -HostConsent -Consent; 'allowed' } catch { $_.Exception.Message }
    $dns=try { Get-Wtp20DnsFastestPlan -Server '1.1.1.1'; 'planned' } catch { $_.Exception.Message }
    @($change,$mode,$undo,$plain,$dns) -join ','
}
Assert ($domainGate -eq 'domain_read_only,domain_read_only,allowed,domain_read_only,domain_read_only') 'domain-read-only'
$undoKinds=& $nativeModule {
    @((Test-Wtp20UndoOperation -Operation 'rollback'),(Test-Wtp20UndoOperation -Operation 'power-transition' -Argument @{Operation='undo'}),
        (Test-Wtp20UndoOperation -Operation 'power-transition' -Argument @{Operation='apply'}),(Test-Wtp20UndoOperation -Operation 'privacy')) -join ','
}
Assert ($undoKinds -eq 'True,True,False,False') 'domain-undo-allowed'
# AUDIT: NF-03 - the measured winner maps to one of the three v18 DNS actions; any other server is refused
# before a preview. The DNS change itself is never made in tests.
Assert ((Get-Wtp20DnsProvider '1.0.0.1') -eq 'Cloudflare' -and (Get-Wtp20DnsProvider '8.8.4.4') -eq 'Google' -and
    (Get-Wtp20DnsProvider '149.112.112.112') -eq 'Quad9' -and $null -eq (Get-Wtp20DnsProvider '192.168.1.1')) 'dns-provider-map'
$dnsOther=try { Get-Wtp20DnsFastestPlan -Server '192.168.1.1'; 'planned' } catch { $_.Exception.Message }
Assert ($dnsOther -eq 'dns_server_not_offered') 'dns-fastest-only-public'
# AUDIT: NF-06 - what AllowTelemetry=0 does per edition, and the Copilot note on 24H2 and later.
$telemetryEditions=& $nativeModule { @('Core','Professional','ProfessionalEducation','Enterprise','Education','ServerStandard') | ForEach-Object { Test-Wtp20TelemetryOffHonored $_ } }
Assert (($telemetryEditions -join ',') -eq 'False,False,False,True,True,True') 'privacy-telemetry-edition'
$privacyText=(Get-Wtp20PrivacyState).LinesEn -join ' '
Assert ($privacyText -match 'Telemetry — ' -and $privacyText -match 'Copilot — ' -and
    ([Environment]::OSVersion.Version.Build -lt 26100 -or $privacyText -match 'Copilot is a separate app')) 'privacy-honest-state'
$tuneFixture=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-tune-'+[guid]::NewGuid().ToString('N'))
try {
    $tuneTest=& $nativeModule {
        param($fixture)
        $storeFixture=[pscustomobject]@{Lock='Local\WinTunePro20.TuneTest.'+[guid]::NewGuid().ToString('N');Machine='test';Owner='test'}
        $values=@{AppCaptureEnabled=1;Enabled=1;SystemPaneSuggestionsEnabled=0}
        function Get-Wtp20PowerStore { $storeFixture }
        function Get-Wtp20StatePath([string]$Child) { Join-Path $fixture $Child }
        function Get-Wtp20CurrentTuneValue($Option) { $values[$Option.name] }
        function Set-Wtp20TuneValue($Option,$Before,$After) {
            if ($values[$Option.name] -ne $Before) { throw 'unexpected_tune_source' }
            $path=(Get-ChildItem -LiteralPath (Join-Path $fixture 'tune') -File -Filter '*.json' | Select-Object -First 1).FullName
            $checkpoint=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
            if (($checkpoint.Items | Where-Object Id -eq $Option.id).State -notin @('applying','undoing')) { throw 'tune_intent_missing' }
            $values[$Option.name]=$After
        }
        $preview=New-Wtp20TunePlan -Goals capture,advertising,suggestions
        $result=Invoke-Wtp20TunePlan $preview -HostConsent -Consent
        $first=Undo-Wtp20TuneAction $result.Id $result.Items[0].Id -HostConsent -Consent
        $resumable=@(Get-Wtp20TechnicalHistory | Where-Object Kind -eq 'tune')
        $second=Undo-Wtp20TuneAction $result.Id $result.Items[1].Id -HostConsent -Consent
        [pscustomobject]@{Result=$result;First=$first;Second=$second;Open=$resumable[0].ActionIds;Values=$values}
    } $tuneFixture
    Assert ($tuneTest.Result.Verified -eq 2 -and $tuneTest.Result.State -eq 'committed') 'tune-native-commit'
    Assert ($tuneTest.Open.Count -eq 1 -and $tuneTest.Open[0] -eq $tuneTest.Result.Items[1].Id) 'tune-restores-individual-preferences'
    Assert ($tuneTest.First.Status -eq 'rolled-back' -and $tuneTest.Second.Status -eq 'rolled-back' -and
        $tuneTest.Values.AppCaptureEnabled -eq 1 -and $tuneTest.Values.Enabled -eq 1 -and
        $tuneTest.Values.SystemPaneSuggestionsEnabled -eq 0) 'tune-recovery-keeps-unselected-preference'
} finally {
    if ([IO.Directory]::Exists($tuneFixture)) {
        Get-ChildItem -LiteralPath $tuneFixture -File -Recurse | Remove-Item -Force
        [IO.Directory]::Delete((Join-Path $tuneFixture 'tune'))
        [IO.Directory]::Delete($tuneFixture)
    }
}
Reject { Invoke-Wtp20Workflow -Operation 'game-start' -Argument @{ProcessId=1} -Consent } 'game-blocked-without-host'
$targets=@(Get-Wtp20GameTargets)
Assert ($targets.Count -ge 0) 'game-targets-read'
$minecraftRead=$false
try { $minecraftRead=(Get-Wtp20MinecraftReview).SchemaVersion -eq 'wtp20.minecraft-review/1' } catch { $minecraftRead=$_.Exception.Message -eq 'minecraft_options_missing' }
Assert $minecraftRead 'minecraft-review-or-missing'
$profileFixture=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-profile-'+[guid]::NewGuid().ToString('N')+'.txt')
try {
    $profileTest=& $nativeModule {
        param($path)
        function Assert-Wtp20MinecraftClosed {}
        $before=[byte[]](@(239,187,191)+[Text.Encoding]::UTF8.GetBytes("  graphics: 1`r`nkept:old`n"))
        $edited=Convert-Wtp20MinecraftOptions $before ([pscustomobject]@{graphics=2;unavailable=3})
        $expected=[byte[]](@(239,187,191)+[Text.Encoding]::UTF8.GetBytes("  graphics: 2`r`nkept:old`n"))
        Write-Wtp20ProfileBytes $path $before
        Set-Wtp20MinecraftBytes $path $edited.Bytes (Get-Wtp20BytesHash $before)
        $match=(Get-Wtp20FileSha256 $path) -eq (Get-Wtp20BytesHash $expected)
        Set-Wtp20MinecraftBytes $path $before (Get-Wtp20BytesHash $expected)
        $restored=(Get-Wtp20FileSha256 $path) -eq (Get-Wtp20BytesHash $before)
        [pscustomobject]@{Match=$match;Restored=$restored;Count=$edited.Changes.Count;Key=$edited.Changes[0].Key}
    } $profileFixture
    Assert ($profileTest.Match -and $profileTest.Count -eq 1 -and $profileTest.Key -eq 'graphics') 'profile-preview-and-write-match'
    Assert $profileTest.Restored 'profile-file-byte-identical-rollback'
} finally {
    if ([IO.File]::Exists($profileFixture)) { [IO.File]::Delete($profileFixture) }
}
$frameDir=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-frames-' + [guid]::NewGuid().ToString('N'))
try {
    New-Item -ItemType Directory -Path $frameDir | Out-Null
    $frameCsv=Join-Path $frameDir 'frames.csv'
    $frameLines=New-Object System.Collections.Generic.List[string]
    [void]$frameLines.Add('Application,ProcessID,SwapChainAddress,MsBetweenPresents')
    1..9 | ForEach-Object { [void]$frameLines.Add('game.exe,10,0x1,10.0') }
    1..3 | ForEach-Object { [void]$frameLines.Add('game.exe,10,0x1,20.0') }
    [IO.File]::WriteAllLines($frameCsv, $frameLines)
    $frameReport=Get-Wtp20FrameReport -CsvPath $frameCsv
    Assert ($frameReport.Frames -eq 12 -and $frameReport.AvgFps -eq 80 -and $frameReport.Column -eq 'MsBetweenPresents' -and $frameReport.Quality -eq 'limited') 'frame-csv'
    $cpuCsv=Join-Path $frameDir 'cpu.csv'
    $cpuLines=New-Object System.Collections.Generic.List[string]
    [void]$cpuLines.Add('Application,FrameTime')
    1..10 | ForEach-Object { [void]$cpuLines.Add('game.exe,16.67') }
    [IO.File]::WriteAllLines($cpuCsv, $cpuLines)
    Assert ((Get-Wtp20FrameReport -CsvPath $cpuCsv).Column -eq 'FrameTime') 'frame-time-column'
    $badCsv=Join-Path $frameDir 'bad.csv'
    [IO.File]::WriteAllLines($badCsv, @('Application,Other','game.exe,1'))
    Reject { Get-Wtp20FrameReport -CsvPath $badCsv } 'frame-column-missing'
} finally { if (Test-Path -LiteralPath $frameDir) { Remove-Item -LiteralPath $frameDir -Recurse -Force } }
$sampleBefore=[pscustomobject]@{SchemaVersion='wtp20.performance-sample/1';Build='1';PowerGuid='a';Drivers=@('gpu 1');MemoryTotalGB=16;CpuLoad=10;MemoryFreeGB=8}
$sampleAfter=[pscustomobject]@{SchemaVersion='wtp20.performance-sample/1';Build='1';PowerGuid='a';Drivers=@('gpu 1');MemoryTotalGB=16;CpuLoad=14;MemoryFreeGB=7}
$sampleCompare=Compare-Wtp20PerformanceSample -Before $sampleBefore -After $sampleAfter
Assert ($sampleCompare.ContextMatches -and $sampleCompare.Conclusion -eq 'inconclusive' -and $sampleCompare.DeltaCpu -eq 4) 'sample-compare'
# AUDIT: L-02 - test collection and the median comparison with synthetic readings.
$before=@(1..5 | ForEach-Object {
    [pscustomobject]@{SchemaVersion='wtp20.performance-sample/1';Build='1';PowerGuid='a';Drivers=@('gpu 1');MemoryTotalGB=16
        CpuLoad=29+$_;MemoryFreeGB=8;UtcMs=$_;Phase='before'}
})
$after=@(6..10 | ForEach-Object {
    [pscustomobject]@{SchemaVersion='wtp20.performance-sample/1';Build='1';PowerGuid='a';Drivers=@('gpu 1');MemoryTotalGB=16
        CpuLoad=2+$_;MemoryFreeGB=8;UtcMs=$_;Phase='after'}
})
$compare=& (Get-Module Engine) { param($samples) Compare-Wtp20TimelinePhases -Samples $samples } ($before+$after)
Assert ($compare.ContextMatches -and $compare.Conclusion -eq 'better' -and $compare.BeforeCount -eq 5 -and $compare.AfterCount -eq 5 -and $compare.DeltaCpu -eq -22) 'timeline-five-per-phase'
Assert ((Compare-Wtp20PerformanceSample -Before $after -After $before).Conclusion -eq 'worse') 'timeline-worse'
Assert ((Compare-Wtp20PerformanceSample -Before $before -After $before).Conclusion -eq 'unchanged') 'timeline-unchanged'
$after[0].PowerGuid='b'
Assert (!(Compare-Wtp20PerformanceSample -Before $before -After $after).ContextMatches) 'timeline-context-changed'
Reject { & (Get-Module Engine) { param($samples) Compare-Wtp20TimelinePhases -Samples $samples } ($before+$after[0]) } 'timeline-requires-five'
$sampleNow=Get-Wtp20PerformanceSample -Phase after
Assert ($sampleNow.Status -eq 'measured' -and $sampleNow.Phase -eq 'after' -and $sampleNow.MemoryTotalGB -gt 0) 'timeline-read-only'
$gameCsv=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-game-sample-'+[guid]::NewGuid().ToString('N')+'.csv')
try {
    & (Get-Module Engine) { param($p) Write-Wtp20GameSample -Sync @{RamUsedGb=2.75;RamAt=[DateTime]::UtcNow.Ticks} -Path $p } $gameCsv
    $row=Import-Csv -LiteralPath $gameCsv
    Assert ($row.RamUsedGB -eq '2.75' -and $row.GpuPercent -eq '') 'game-session-csv'
} finally { if ([IO.File]::Exists($gameCsv)) { [IO.File]::Delete($gameCsv) } }
# AUDIT: D-16 - preview and the durable journal can be checked without disabling a service.
$timed=Invoke-Wtp20SuiteOp -Operation 'timed-debloat-review' -Argument 60
Assert ($timed.TimedPlan.Minutes -eq 60 -and $timed.TimedPlan.Hash -match '^[A-F0-9]{64}$' -and
    !@($timed.TimedPlan.Items | Where-Object { $_.Start -notin @(2,3) -or $_.Stage -ne 'planned' }).Count) 'timed-debloat-preview'
Reject { Invoke-Wtp20SuiteOp -Operation 'timed-debloat-apply' -Argument @{} } 'timed-debloat-consent'
$timedFile=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-timed-test-'+[guid]::NewGuid().ToString('N')+'.json')
try {
    & (Get-Module Engine) { param($p) Save-Wtp20TimedDebloat $p @{State='applying'}; Save-Wtp20TimedDebloat $p @{State='active'} } $timedFile
    Assert ((Get-Content -LiteralPath $timedFile -Raw | ConvertFrom-Json).State -eq 'active' -and
        (Get-Content -LiteralPath ($timedFile+'.bak') -Raw | ConvertFrom-Json).State -eq 'applying') 'timed-debloat-durable-journal'
} finally {
    foreach ($file in @($timedFile,$timedFile+'.bak')) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
}
# AUDIT: BETA-01 - Manual instead of Disabled, checked on simulated services; no real service is changed.
$timedDir=Join-Path ([IO.Path]::GetTempPath()) ('wtp20-timed-restore-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($timedDir)
try {
    $timedCheck=& (Get-Module Engine) { param($dir)
        $fake=@{
            SysMain=@{Start=3;Delayed=$false;Status='Stopped'}
            WSearch=@{Start=3;Delayed=$false;Status='Stopped'}
            DiagTrack=@{Start=4;Delayed=$false;Status='Stopped'}
            MapsBroker=@{Start=3;Delayed=$false;Status='Stopped'}
            WerSvc=@{Start=2;Delayed=$false;Status='Running'}
        }
        function Get-Wtp20TimedRoot { $dir }
        function Assert-Wtp20TimedDirectory($Folder) { $null=$Folder }
        function Unregister-ScheduledTask { $null=$args }
        function Get-Wtp20TimedService([string]$Name) {
            $s=$fake[$Name]; [pscustomobject]@{Name=$Name;Start=$s.Start;Delayed=$s.Delayed;Status=$s.Status;CanStop=$true}
        }
        function Set-Wtp20TimedServiceStartup($Entry) { $fake[$Entry.Name].Start=[int]$Entry.Start; $fake[$Entry.Name].Delayed=[bool]$Entry.Delayed }
        function Get-Service([string]$Name) {
            $o=[pscustomobject]@{Name=$Name}
            $o | Add-Member ScriptMethod Start { $fake[$this.Name].Status='Running' }
            $o | Add-Member ScriptMethod WaitForStatus { $null=$args }
            $o | Add-Member ScriptMethod Dispose { }
            $o
        }
        $plan=Get-Wtp20TimedDebloatPlan -Names @('WerSvc','MapsBroker') -Minutes 30
        $id=[guid]::NewGuid().ToString('N')
        $record=[pscustomobject]@{Schema='wtp20.timed-debloat/1';Id=$id;DueUtc=[DateTimeOffset]::UtcNow.ToString('o');State='active';Errors=@()
            Services=@(
                [pscustomobject]@{Name='SysMain';Start=2;Delayed=$false;WasRunning=$true;Stage='applied'},
                [pscustomobject]@{Name='WSearch';Start=3;Delayed=$false;WasRunning=$true;Stage='applied'},
                [pscustomobject]@{Name='DiagTrack';Start=2;Delayed=$true;WasRunning=$false;Stage='applied'})}
        Save-Wtp20TimedDebloat (Join-Path $dir ($id+'.json')) $record
        $restored=Restore-Wtp20TimedDebloat $id
        [pscustomobject]@{Plan=@($plan.Items.Name);State=$restored.State;Fake=$fake}
    } $timedDir
    Assert ($timedCheck.Plan.Count -eq 1 -and $timedCheck.Plan[0] -eq 'WerSvc') 'timed-debloat-plan-skips-noop'
    Assert ($timedCheck.State -eq 'restored' -and $timedCheck.Fake.SysMain.Start -eq 2 -and $timedCheck.Fake.SysMain.Status -eq 'Running' -and
        $timedCheck.Fake.WSearch.Start -eq 3 -and $timedCheck.Fake.WSearch.Status -eq 'Running' -and
        $timedCheck.Fake.DiagTrack.Start -eq 2 -and $timedCheck.Fake.DiagTrack.Delayed -and $timedCheck.Fake.DiagTrack.Status -eq 'Stopped') 'timed-debloat-manual-restore'
    $source=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'TimedDebloat.ps1') -Raw
    Assert ($source -match '-StartupType Manual' -and $source -notmatch '-StartupType Disabled' -and $source -match '\$after\.Start -ne 3') 'timed-debloat-manual-source'
} finally { [IO.Directory]::Delete($timedDir,$true) }
Assert ((Use-Wtp20Mutation { Use-Wtp20Mutation {'ok'} }) -eq 'ok') 'mutation-lock-reentrant'

# AUDIT: MIG-11 - the remaining checks are in Test-Engine.Integration.ps1 (files of up to 800 lines); it is
# dot-sourced, so it runs in this script scope with the same variables and counter.
. (Join-Path $PSScriptRoot 'Test-Engine.Integration.ps1')
