$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$module=Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -Force -PassThru
function Check($Ok,[string]$Label){ if (!$Ok) {throw "FAIL $Label"}; Write-Output "PASS $Label" }
function Refuses([scriptblock]$Block,[string]$Code){
    try { & $Block | Out-Null } catch { if ($_.Exception.Message -like $Code) {return $true}; throw }
    return $false
}
$dir=Join-Path ([IO.Path]::GetTempPath()) ('wtp-u-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
try {
    $rp=Get-Content (Join-Path $PSScriptRoot 'classic/RestorePoint.ps1') -Raw
    Check ($rp -notmatch 'ItemProperty|New-Item|CreationFrequency' -and $rp -match 'SequenceNumber -gt' -and $rp -match 'RP_RECENT:' -and $rp -match 'age -lt 1440') 'restore-policy'
    $ultra=Get-Content (Join-Path $PSScriptRoot 'classic/DebloatServices.ps1') -Raw
    Check ($ultra -notmatch 'Stop-Service -Name \$instance') 'ultra-no-cross-user-stop'
    $stale=& $module {
        function Stop-Wtp20GameSession {param($ExpectedSessionId,$JournalPath,[switch]$HostConsent,[switch]$PowerLab,[switch]$Consent) [pscustomobject]@{State='running';Id=$ExpectedSessionId}}
        Stop-Wtp20AutoGameSession -JournalPath 'fake' -TaskName ('WinTunePro20-GameRestore-'+('a'*32))
    }
    Check ($stale.Id -ceq ('a'*32)) 'game-task-id'
    $shell=(Get-Process -Id $PID).Path
    $checker=Join-Path $PSScriptRoot 'Test-RollbackState.ps1'
    $guid=[guid]::NewGuid().ToString()
    foreach ($phase in @('before','after')) {
        # AUDIT: A10
        $fixture=@('HKCU:\Software\Fixture','HKLM:\SYSTEM\Fixture') | ForEach-Object { [ordered]@{Owner='fixture';Path=$_;Name='Value';Exists=$true;Type='DWord';Value=1} | ConvertTo-Json -Compress }
        $fixture | Set-Content (Join-Path $dir "$phase-targets.jsonl") -Encoding UTF8
        @('"Name","StartType"','"Stub","Manual"') | Set-Content (Join-Path $dir "$phase.csv") -Encoding UTF8
        @('Windows Registry Editor Version 5.00','[HKEY_LOCAL_MACHINE\SOFTWARE\Fixture]','"A"=dword:00000001') | Set-Content (Join-Path $dir "$phase.reg") -Encoding Unicode
        [IO.File]::WriteAllText((Join-Path $dir "$phase-power.txt"),$guid)
    }
    function Compare-Fixtures([int]$Expected,[string]$Name) {
        & $shell -NoProfile -File $checker -Phase Compare -Folder $dir | Out-Null
        Check ($LASTEXITCODE -eq $Expected) $Name
    }
    Compare-Fixtures 0 'rollback-identical'
    foreach ($ix in 0,1) {
        $copy=$fixture.Clone()
        $copy[$ix]=$copy[$ix].Replace('DWord','String')
        $copy | Set-Content (Join-Path $dir 'after-targets.jsonl') -Encoding UTF8
        Compare-Fixtures 1 ('rollback-plan-'+$ix)
    }
    $fixture | Set-Content (Join-Path $dir 'after-targets.jsonl') -Encoding UTF8
    [IO.File]::WriteAllText((Join-Path $dir 'after-power.txt'),[guid]::NewGuid().ToString())
    Compare-Fixtures 1 'rollback-power'
    [IO.File]::WriteAllText((Join-Path $dir 'after-power.txt'),$guid)
    Add-Content (Join-Path $dir 'after.reg') '"B"=dword:00000002' -Encoding Unicode
    Compare-Fixtures 1 'rollback-registry'
    [IO.File]::WriteAllText((Join-Path $dir 'after-power.txt'),'timeout')
    Compare-Fixtures 2 'rollback-invalid'
    $record=[pscustomobject]@{}
    & $module { param($r) Set-WtpEvidence $r 1 2 3 'mismatch' 'readback' } $record
    Check ($record.Evidence.Before -eq 1 -and $record.Evidence.Expected -eq 2 -and $record.Evidence.Actual -eq 3 -and $record.Evidence.Error -eq 'readback') 'evidence'
    $profiles=Get-ChildItem (Join-Path $PSScriptRoot 'data/v18/profiles') -Filter '*.json'
    $actions=@(Get-ChildItem (Join-Path $PSScriptRoot 'data/v18/actions') -Filter '*.json' | ForEach-Object { (Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json).actions })
    . (Join-Path $PSScriptRoot 'engine/Catalog.ps1')
    $sets=@{}
    foreach ($file in $profiles) {
        $profile=Get-Content $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        $ids=@($actions | Where-Object { (Test-Wtp18ProfileMatch $_ $profile).Match } | ForEach-Object Id) -join ','
        Check (!$sets.ContainsKey($ids)) ("profile "+$profile.name+" vs "+$sets[$ids])
        $sets[$ids]=$profile.name
    }
    Add-Type -AssemblyName PresentationFramework
    $app=Get-Content (Join-Path $PSScriptRoot 'App.ps1') -Raw
    $template=[regex]::Match($app,'(?s)<ControlTemplate xmlns=.*?</ControlTemplate>').Value
    Check ([Windows.Markup.XamlReader]::Parse($template) -is [Windows.Controls.ControlTemplate]) 'focus-template'
    $frame=[pscustomobject]@{Application='game.exe';Quality='usable';Column='FrameTime';CaptureSeconds=30;CsvSha256='a';AvgFps=60;OnePercentLow=45;PointOneLow=25;MedianMs=16;P95ms=23;P99ms=32}
    $copy=$frame.PSObject.Copy()
    foreach ($case in @(@('a',72,45,'measureUnknown'),@('b',72,45,'measureHelped'),@('b',72,25,'uMixed'),@('b',40,45,'measureHarmed'),@('b',60,45,'measureSame'))) {
        $copy.CsvSha256=$case[0];$copy.AvgFps=$case[1];$copy.OnePercentLow=$case[2]
        $comparison=& $module { param($a,$b) Compare-WtpLabFrames $a $b } $frame $copy
        Check ($comparison.Verdict -eq $case[3]) ('frames-'+$case[3])
    }
    foreach ($other in @('other.exe','')) {
        $copy.Application=$other
        $compareApps=& $module { param($a,$b) Compare-WtpLabFrames $a $b } $frame $copy
        Check ($compareApps.Verdict -eq 'measureUnknown') 'frames-application-identity'
    }
    & {
        . (Join-Path $PSScriptRoot 'classic/DebloatEvidence.ps1')
        $task=[pscustomobject]@{State='Running';Settings=[pscustomobject]@{Enabled=$false};Actions=@([pscustomobject]@{ClassId='test'},[pscustomobject]@{Execute='sample.exe'})}
        Check (Test-WtpTaskDisabled $task) 'running-disabled'
        $task.Settings.Enabled=$true
        Check (!(Test-WtpTaskDisabled $task)) 'running-enabled'
        Check ((Get-WtpTaskPrograms $task) -eq 'sample.exe') 'mixed-actions'
        . (Join-Path $PSScriptRoot 'classic/DebloatJournal.ps1')
        . (Join-Path $PSScriptRoot 'classic/DebloatServices.ps1')
        $DryRun=$false
        $probeState=[pscustomobject]@{ServiceStartup=@([pscustomobject]@{Name='SyntheticSvc';StartupType='Automatic';Expected='Manual';Status='Pending'});StoppedServices=@()}
        $sim=[pscustomobject]@{State='Running';StartMode='Manual'}
        function Get-Service { [pscustomobject]@{DependentServices=@()} }
        function Get-CimInstance { $sim }
        function Get-PropSafe($o,$k,$def) { if ($o.PSObject.Properties[$k]) { return $o.$k }; return $def }
        function Get-DebloatRestoreState { $probeState }
        function Save-DebloatRestoreState {}
        function Get-DebloatServiceDelayedStart { $false }
        function Test-DebloatPlanned { $true }
        function Stop-Service { $sim.State='Stopped' }
        function Set-Service { throw [UnauthorizedAccessException]::new('Synthetic refusal') }
        function Write-Log {}
        function UI($pl,$en) { $en }
        $result=Invoke-DebloatServiceChange -Name 'SyntheticSvc' -Persist $true -Target 'Disabled'
        Check ($result -eq 'protected' -and $probeState.ServiceStartup[0].Expected -eq 'Manual') 'service-retain-before-denial'
        Check ((Get-DebloatTally).ServicesChanged -eq 1 -and $probeState.StoppedServices.Count -eq 1) 'service-count-stop'
        . (Join-Path $PSScriptRoot 'engine/TargetState.ps1')
        $a=[pscustomobject]@{InterfaceGuid=[guid]::NewGuid()}
        $b=[pscustomobject]@{InterfaceGuid=[guid]::NewGuid()}
        $before=[pscustomobject]@{Adapters=@($a,$b)}
        Assert-WtpDnsSnapshots $before ([pscustomobject]@{Adapters=@($b,$a)})
        Check (Refuses { Assert-WtpDnsSnapshots $before ([pscustomobject]@{Adapters=@($a)}) } 'rollback_conflict') 'dns-disappeared'
    }
    $advice=& $module { Get-WtpLabAdvice ([pscustomobject]@{Gpu=99;Ram=79;Cpu=32;Disk=5;GB=8;Power='ac'}) games }
    Check ('uRam' -in $advice -and 'uGpuGame' -in $advice -and 'uCpu' -notin $advice) 'hardware-advice'
    # AUDIT: U18-RULES - matching, conflicts, hysteresis, cooldown, restore and recovery of rules.
    $rules=& $module {
        param($Root)
        $out=[ordered]@{}
        $planA='11111111-1111-1111-1111-111111111111'; $planB='22222222-2222-2222-2222-222222222222'; $base='33333333-3333-3333-3333-333333333333'
        function New-R([hashtable]$x) {
            $r=[ordered]@{Id=('a'*32);App='';Source='any';Days='1234567';Start='00:00';End='00:00';Cpu='0';Gpu='0';Ram='0';Priority='50';Plan=$planA}
            foreach ($k in $x.Keys) { $r[$k]=$x[$k] }
            [pscustomobject]$r
        }
        function Get-Code([scriptblock]$b) { try { & $b | Out-Null; 'none' } catch { $_.Exception.Message } }
        $mon=[datetime]::Today.AddHours(10); while ($mon.DayOfWeek -ne 'Monday') { $mon=$mon.AddDays(1) }
        $s=[pscustomobject]@{Cpu=60;Gpu=$null;Ram=40;Power='ac'}
        $out.bad=(Get-Code { Assert-WtpRule (New-R @{Start='25:00';Cpu='10'}) }) -eq 'uBadRule' -and (Get-Code { Assert-WtpRule (New-R @{}) }) -eq 'uBadRule' -and
            (Get-Code { Assert-WtpRule (New-R @{App='game.exe'}) }) -eq 'uBadRule' -and (Get-Code { Assert-WtpRule (New-R @{App='C:\G\..\x.exe'}) }) -eq 'uBadRule' -and
            (Get-Code { Assert-WtpRule (New-R @{Cpu='101'}) }) -eq 'uBadRule' -and (Get-Code { Assert-WtpRule (New-R @{App='C:\Games\a.exe'}) }) -eq 'none'
        $day=New-R @{Days='1';Start='09:00';End='17:00'}
        $out.window=[bool](Find-WtpRule @($day) $s @() $mon) -and !(Find-WtpRule @($day) $s @() $mon.AddHours(8)) -and !(Find-WtpRule @($day) $s @() $mon.AddDays(1))
        $night=New-R @{Days='1';Start='22:00';End='06:00'}
        $out.overnight=[bool](Find-WtpRule @($night) $s @() $mon.AddHours(13)) -and [bool](Find-WtpRule @($night) $s @() $mon.AddHours(19)) -and !(Find-WtpRule @($night) $s @() $mon.AddHours(-5))
        $out.source=!(Find-WtpRule @(New-R @{Source='battery'}) $s @() $mon) -and [bool](Find-WtpRule @(New-R @{Source='ac'}) $s @() $mon)
        $cpu=New-R @{Cpu='65'}
        $warm=[pscustomobject]@{Cpu=61;Gpu=$null;Ram=40;Power='ac'}
        $out.load=!(Find-WtpRule @($cpu) $s @() $mon) -and [bool](Find-WtpRule @($cpu) $warm @() $mon ('a'*32)) -and !(Find-WtpRule @($cpu) $warm @() $mon) -and !(Find-WtpRule @(New-R @{Gpu='10'}) $s @() $mon)
        $app=New-R @{App='C:\Games\Game.exe'}
        $out.app=[bool](Find-WtpRule @($app) $s @('c:\games\game.EXE') $mon) -and !(Find-WtpRule @($app) $s @('C:\Other\Game.exe') $mon)
        $hi=New-R @{Id=('b'*32);Priority='80';Plan=$planB;Cpu='10'}
        $lo=New-R @{Cpu='10'}
        $out.priority=(Find-WtpRule @($lo,$hi) $s @() $mon).Plan -eq $planB -and (Get-Code { Find-WtpRule @($lo,(New-R @{Id=('c'*32);Plan=$planB;Ram='10'})) $s @() $mon }) -eq 'uConflict' -and
            (Find-WtpRule @($lo,(New-R @{Id=('c'*32);Ram='10'})) $s @() $mon).Plan -eq $planA
        $out.static=@(Get-WtpRuleConflicts @($lo,(New-R @{Id=('c'*32);Plan=$planB;Ram='5'}))).Count -eq 1 -and
            @(Get-WtpRuleConflicts @((New-R @{Days='1';Cpu='5'}),(New-R @{Id=('c'*32);Days='2';Plan=$planB;Cpu='5'}))).Count -eq 0 -and
            @(Get-WtpRuleConflicts @((New-R @{Source='ac'}),(New-R @{Id=('c'*32);Source='battery';Plan=$planB}))).Count -eq 0 -and
            @(Get-WtpRuleConflicts @($night,(New-R @{Id=('c'*32);Days='2';Start='05:00';End='07:00';Plan=$planB}))).Count -eq 1 -and
            @(Get-WtpRuleConflicts @($lo,$hi)).Count -eq 0
        # Engine tick with an in-memory power store.
        $fake=@{Active=$base;Records=@{};Sample=$s;Games=@()}
        function Get-Wtp20StatePath([string]$Child) { Join-Path $Root $Child }
        function Use-Wtp20Mutation([scriptblock]$Action) { & $Action }
        function Assert-Wtp20LabConsent { param([switch]$PowerLab,[switch]$HostConsent,[switch]$Consent,[switch]$AllowOnDomain) if (!$HostConsent) { throw 'lab-disabled' } }
        function Read-WtpLabSample { $fake.Sample }
        function Get-Wtp20ActivePowerGuid { $fake.Active }
        function Get-Wtp20OpenGameSessions { $fake.Games }
        function New-Wtp20ManualPowerPlan([string]$Guid) { if ($Guid -eq $fake.Active) { throw 'already_active' }; [pscustomobject]@{Target=$Guid} }
        function Invoke-Wtp20PowerPlan { param($Plan,[string]$TransactionId,[switch]$Consent,[switch]$HostConsent,[switch]$PowerLab)
            $r=[pscustomobject]@{Id=$TransactionId;State='committed';TargetGuid=$Plan.Target;BeforeGuid=$fake.Active}
            $fake.Records[$TransactionId]=$r; $fake.Active=$Plan.Target; $r }
        function Get-Wtp20PowerTransactions { $fake.Records.Values }
        function Undo-Wtp20PowerTransaction { param([string]$Id,[switch]$Consent,[switch]$HostConsent,[switch]$PowerLab)
            $r=$fake.Records[$Id]; if ($fake.Active -ne $r.TargetGuid) { throw 'rollback_context_changed' }
            $fake.Active=$r.BeforeGuid; $r.State='rolled-back'; $r }
        function Set-Old { $p=Join-Path $Root 'rule-runtime.json'; $st=Get-Content $p -Raw | ConvertFrom-Json; $st.Changed=0; Write-Wtp20Json $p $st }
        $list=@(New-R @{Cpu='50'})
        $tick={ param([switch]$Stop) Invoke-WtpRuleTick -Rules $list -Consent -HostConsent -Stop:$Stop }
        $out.consent=(Get-Code { Invoke-WtpRuleTick -Rules $list }) -eq 'consent_required' -and (Get-Code { Invoke-WtpRuleTick -Rules $list -Consent }) -eq 'lab-disabled'
        $r1=& $tick; $tx=(Get-WtpRuleState).Tx
        $r2=& $tick
        $fake.Sample=[pscustomobject]@{Cpu=47;Gpu=$null;Ram=40;Power='ac'}; $r3=& $tick
        $out.activate=$r1.Code -eq 'uActive' -and $fake.Active -eq $planA -and $tx -and $r2.Code -eq 'uActive' -and $r3.Code -eq 'uActive' -and $fake.Records.Count -eq 1
        $fake.Sample=[pscustomobject]@{Cpu=10;Gpu=$null;Ram=40;Power='ac'}; $r4=& $tick
        $out.restore=$r4.Code -eq 'uRestored' -and $fake.Active -eq $base -and !(Get-WtpRuleState).Tx -and $fake.Records[$tx].State -eq 'rolled-back'
        $fake.Sample=$s; $r5=& $tick
        $out.cooldown=$r5.Code -eq 'uCooldown' -and $fake.Active -eq $base
        Set-Old; $fake.Games=@([pscustomobject]@{State='open'}); $r6=& $tick
        $fake.Games=@(); $r7=& $tick
        $out.games=$r6.Code -eq 'uGamesBusy' -and $r7.Code -eq 'uActive'
        $fake.Active=$planB
        $out.later=(Get-Code { & $tick }) -eq 'rollback_context_changed' -and $fake.Active -eq $planB -and (Get-WtpRuleState).Tx
        $fake.Records[(Get-WtpRuleState).Tx].State='kept'
        $r8=& $tick -Stop
        $out.cleared=$r8.Code -eq 'uCleared' -and !(Get-WtpRuleState).Tx -and $fake.Active -eq $planB
        $fake.Active=$base; Set-Old; $r9=& $tick; $r10=& $tick -Stop
        $out.stop=$r9.Code -eq 'uActive' -and $r10.Code -eq 'uRestored' -and $fake.Active -eq $base
        $fake.Active=$planA; Set-Old; $r11=& $tick
        $out.already=$r11.Code -eq 'uAlready' -and $fake.Records.Count -eq 3
        $codes=@((Get-WtpRuleState).Events | ForEach-Object Code)
        $out.history=('uIntent' -in $codes) -and ('uActive' -in $codes) -and ('uRestored' -in $codes) -and ('uCleared' -in $codes)
        Save-WtpRules @($lo,$hi)
        $out.store=@(Get-WtpRules).Count -eq 2 -and (Get-Code { Save-WtpRules @($lo,(New-R @{Id=('c'*32);Plan=$planB;Ram='5'})) }) -eq 'uConflictSave' -and @(Get-WtpRules).Count -eq 2 -and
            (Get-Code { Save-WtpRules @($lo,$lo) }) -eq 'uBadRule'
        [pscustomobject]$out
    } $dir
    foreach ($name in $rules.PSObject.Properties.Name) { Check ($rules.$name -eq $true) ('rules-'+$name) }
    $ruleUi=Get-Content (Join-Path $PSScriptRoot 'RuleUi.ps1') -Raw
    $events=Get-Content (Join-Path $PSScriptRoot 'App.Events.ps1') -Raw
    Check ($events -match "RuleUi\.ps1'\)\s+Install-URules" -and $ruleUi -match 'Stop-URulesOnClose' -and $ruleUi -match "-Word 'YES'" -and $ruleUi -match 'Invoke-WtpRuleTick -Rules @\(\$Rules\) -Stop:\$StopNow -Consent') 'rules-wired'
    foreach ($language in @('pl-PL','en-US')) {
        $texts=Get-Content (Join-Path $PSScriptRoot ($language+'.json')) -Raw -Encoding UTF8 | ConvertFrom-Json
        $keys=@([regex]::Matches($ruleUi+(Get-Content (Join-Path $PSScriptRoot 'RuleEngine.ps1') -Raw),"'(u[A-Z]\w+)'") | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
        $missing=@($keys | Where-Object { !$texts.PSObject.Properties[$_] -and $_ -notin @('uDay') })
        Check (!$missing.Count) ('rules-texts-'+$language+' '+($missing -join ','))
    }
    # AUDIT: U19-EXT - packages, schema, integrity, compatibility, permissions, versions, state, profile and recipe.
    $docs=Join-Path (Split-Path -Parent $PSScriptRoot) 'docs\extensions'
    $ext=& $module {
        param($Root,$Docs)
        [void][IO.Directory]::CreateDirectory($Root)
        $out=[ordered]@{}
        function Get-Wtp20StatePath([string]$Child) { Join-Path $Root $Child }
        function Get-Code([scriptblock]$b) { try { & $b | Out-Null; 'none' } catch { $_.Exception.Message } }
        $manifestText=[IO.File]::ReadAllText((Join-Path $Docs 'example-manifest.json'))
        function New-M { $manifestText | ConvertFrom-Json }
        function Save-Pkg($Manifest,[string]$Name,[switch]$BadHash) {
            $text=if ($Manifest -is [string]) { $Manifest } else { $Manifest | ConvertTo-Json -Depth 12 }
            $hash=Get-Wtp20Digest $text
            if ($BadHash) { $text=$text.Replace('Quiet office','Quiet 0ffice') }
            $path=Join-Path $Root ($Name+'.json')
            [IO.File]::WriteAllText($path,(@{Schema='wtp20.extension-package/1';Payload=$text;Sha256=$hash} | ConvertTo-Json),(New-Object Text.UTF8Encoding($false)))
            $path
        }
        function Read-Pkg([string]$Path) { Read-WtpExtPackage ([IO.File]::ReadAllText($Path)) }
        $example=Join-Path $Docs 'example.wtpext.json'
        $out.example=(Read-Pkg $example).Id -eq 'org.example.quiet-office'
        $out.integrity=(Get-Code { Read-Pkg (Save-Pkg $manifestText 'bad' -BadHash) }) -eq 'ext_integrity'
        $plain=Join-Path $Root 'plain.json'; [IO.File]::WriteAllText($plain,$manifestText)
        $out.plain=(Get-Code { Read-Pkg $plain }) -eq 'ext_not_package'
        $m=New-M; $m | Add-Member -NotePropertyName script -NotePropertyValue 'Remove-Item C:\ -Recurse'
        $step=New-M; $step.recipes[0].steps[0] | Add-Member -NotePropertyName command -NotePropertyValue 'calc.exe'
        $out.unknown=(Get-Code { Read-Pkg (Save-Pkg $m 'field') }) -eq 'ext_unknown_field' -and (Get-Code { Read-Pkg (Save-Pkg $step 'stepfield') }) -eq 'ext_unknown_field'
        $m=New-M; $m.requires.wintunepro.min='21.0.0'; $m.requires.wintunepro.max='21.9.0'
        $out.compat=(Get-Code { Read-Pkg (Save-Pkg $m 'compat') }) -eq 'ext_incompatible'
        $m=New-M; $m.profiles[0].include=@('no.such.action')
        $baseM=New-M; $baseM.profiles[0].base='extreme-lab'
        $out.catalog=(Get-Code { Read-Pkg (Save-Pkg $m 'action') }) -eq 'ext_unknown_action' -and (Get-Code { Read-Pkg (Save-Pkg $baseM 'base') }) -eq 'ext_unknown_base'
        $blocked=@((New-Wtp18Plan -ProjectRoot (Get-Wtp20ProjectRoot) -ProfileName 'safe').Items | Where-Object Status -eq 'Blocked' | ForEach-Object ActionId)
        if ($blocked.Count) { $m=New-M; $m.profiles[0].include=@($blocked[0]); $out.blocked=(Get-Code { Read-Pkg (Save-Pkg $m 'blocked') }) -eq 'ext_blocked_action' }
        $m=New-M; $m.permissions=@($m.permissions | Where-Object { $_ -ne 'read:registry' })
        $u=New-M; $u.recipes[0].steps=@($u.recipes[0].steps | Where-Object check -ne 'process')
        $c=New-M; $c.recipes[0].steps[0].check='shell'
        $out.permissions=(Get-Code { Read-Pkg (Save-Pkg $m 'perm') }) -eq 'ext_permission_missing' -and (Get-Code { Read-Pkg (Save-Pkg $u 'unused') }) -eq 'ext_permission_unused' -and
            (Get-Code { Read-Pkg (Save-Pkg $c 'check') }) -eq 'ext_unknown_check'
        $r=New-M; $r.recipes[0].steps[6].path='HKLM:\SYSTEM\CurrentControlSet'
        $out.registryScope=(Get-Code { Read-Pkg (Save-Pkg $r 'scope') }) -eq 'ext_schema'
        $offer=Get-WtpExtensionOffer -Path $example
        $out.offer=$offer.Action -eq 'install' -and !(@(Get-WtpExtensions).Count)
        $out.reviewGate=(Get-Code { Install-WtpExtension -Path $example -ExpectedSha256 ('0'*64) }) -eq 'ext_changed_since_review' -and !(@(Get-WtpExtensions).Count)
        Install-WtpExtension -Path $example -ExpectedSha256 $offer.Sha256 | Out-Null
        $row=@(Get-WtpExtensions)
        $out.installedOff=$row.Count -eq 1 -and $row[0].Status -eq 'disabled' -and (Get-Code { Invoke-WtpExtensionRecipe -Id $row[0].Id -Recipe 'slow-pc' }) -eq 'ext_disabled'
        $out.enableGate=(Get-Code { Set-WtpExtensionEnabled -Id $row[0].Id -Enabled $true -ExpectedSha256 ('0'*64) }) -eq 'ext_changed_since_review'
        Set-WtpExtensionEnabled -Id $row[0].Id -Enabled $true -ExpectedSha256 $offer.Sha256
        $out.enabled=@(Get-WtpExtensions)[0].Status -eq 'enabled' -and (Get-WtpExtensionOffer -Path $example).Action -eq 'same'
        $same=New-M; $same.author='someone else'
        $up=New-M; $up.version='1.1.0'
        $out.versions=(Get-Code { Get-WtpExtensionOffer -Path (Save-Pkg $same 'same') }) -eq 'ext_same_version_changed' -and (Get-WtpExtensionOffer -Path (Save-Pkg $up 'up')).Action -eq 'upgrade'
        $exported=Join-Path $Root 'exported.json'
        $hash=Export-WtpExtension -Id 'org.example.quiet-office' -Path $exported
        $out.export=$hash -eq $offer.Sha256 -and [IO.File]::ReadAllText($exported) -ceq [IO.File]::ReadAllText($example) -and (Get-WtpExtensionOffer -Path $exported).Action -eq 'same'
        function Invoke-Wtp20ProfilePreview { param([string]$Profile,[string]$Language,[string[]]$ExtraActionId)
            $script:seen=@{Profile=$Profile;Extra=@($ExtraActionId)}
            [pscustomobject]@{Profile=$Profile;EligibleCount=2;Language=$Language;ReviewedAt=[DateTime]::UtcNow.ToString('o');Items=@(
                [pscustomobject]@{Id='service.wersvc.manual';Eligible=$true;Selected=$true;Reason='a'}
                [pscustomobject]@{Id='privacy.disable_lock_screen_overlay_suggestions';Eligible=$true;Selected=$true;Reason='b'})} }
        $review=Get-WtpExtensionReview -Id 'org.example.quiet-office' -Profile 'quiet-office' -Language en
        $out.review=$review.Profile -eq 'balanced' -and $review.EligibleCount -eq 1 -and !@($review.Items | Where-Object Id -eq 'service.wersvc.manual')[0].Eligible -and
            $review.CanApply -and $review.ExtensionSha256 -eq $offer.Sha256 -and ($script:seen.Extra -join ',') -eq 'privacy.disable_lock_screen_overlay_suggestions,task.disable_disk_diagnostic_collector'
        $stale=$review.PSObject.Copy(); $stale.ExtensionSha256=('0'*64)
        $out.applyGate=(Get-Code { Assert-WtpExtensionApply $review }) -eq 'none' -and (Get-Code { Assert-WtpExtensionApply $stale }) -eq 'ext_changed_since_review' -and
            (Get-Code { Assert-WtpExtensionApply ([pscustomobject]@{Profile='balanced'}) }) -eq 'none'
        function Read-WtpLabSample { [pscustomobject]@{Cpu=95;Gpu=$null;Ram=40;Disk=5;Power='battery'} }
        function Read-Wtp20PowerSample { [pscustomobject]@{Source='battery'} }
        function Get-Wtp20StartupEntries { [pscustomobject]@{Enabled=3} }
        $recipe=Invoke-WtpExtensionRecipe -Id 'org.example.quiet-office' -Recipe 'slow-pc' -Language en
        $out.recipe=$recipe.Findings -ge 2 -and $recipe.Text -match '! The processor is busy' -and $recipe.Text -match 'i The PC runs on battery' -and $recipe.Text -match 'startup-count: 3'
        $tampered=Join-Path $Root 'extensions\installed\org.example.quiet-office.json'
        $keep=[IO.File]::ReadAllText($tampered)
        [IO.File]::WriteAllText($tampered,$keep.Replace('Quiet office','Quiet 0ffice'))
        $out.tamper=@(Get-WtpExtensions)[0].Status -eq 'damaged' -and (Get-Code { Get-WtpExtensionReview -Id 'org.example.quiet-office' -Profile 'quiet-office' }) -in @('ext_integrity','ext_schema')
        [IO.File]::WriteAllText($tampered,$keep)
        Set-WtpExtensionEnabled -Id 'org.example.quiet-office' -Enabled $false
        $out.disable=@(Get-WtpExtensions)[0].Status -eq 'disabled' -and (Get-Code { Assert-WtpExtensionApply $review }) -eq 'ext_disabled'
        Uninstall-WtpExtension -Id 'org.example.quiet-office'
        $codes=@(Get-WtpExtHistory | ForEach-Object Code)
        $out.uninstall=!(@(Get-WtpExtensions).Count) -and ![IO.File]::Exists($tampered) -and @(@('extInstalled','extEnabled','extExported','extRun','extDisabled','extRemoved') | Where-Object { $_ -notin $codes }).Count -eq 0
        $out.op=(Invoke-WtpExtensionOp -Op 'offer' -Data @{Path=$example}).Result.Action -eq 'install' -and (Get-Code { Invoke-WtpExtensionOp -Op 'run-script' -Data @{} }) -eq 'invalid_request'
        [pscustomobject]$out
    } (Join-Path $dir 'ext') $docs
    foreach ($name in $ext.PSObject.Properties.Name) { Check ($ext.$name -eq $true) ('ext-'+$name) }
    $engineSource=Get-Content (Join-Path $PSScriptRoot 'Extensions.ps1') -Raw
    Check ($engineSource -notmatch 'Invoke-Expression|\biex\b|ScriptBlock\]::Create|NewScriptBlock|Add-Type|Start-Process|Invoke-Command|\.Invoke\(') 'ext-no-code-execution'
    # The developer docs opened by the window name every check, permission and schema the engine accepts.
    $extDocs=Join-Path (Split-Path -Parent $PSScriptRoot) 'docs\EXTENSIONS.md'
    $docText=if ([IO.File]::Exists($extDocs)) { [IO.File]::ReadAllText($extDocs) } else { '' }
    $docNames=@('wtp20.extension/1','wtp20.extension-package/1','load','power-source','power-plan','service','startup-count','disk-free','memory-total','registry','process',
        'read:performance','read:power','read:services','read:startup','read:hardware','read:registry','read:processes','profile:preview','profile:apply')
    Check ($docText.Length -and !@($docNames | Where-Object { !$docText.Contains('`'+$_+'`') }).Count) 'ext-docs'
    $extUi=Get-Content (Join-Path $PSScriptRoot 'ExtensionUi.ps1') -Raw
    foreach ($language in @('pl-PL','en-US')) {
        $texts=Get-Content (Join-Path $PSScriptRoot ($language+'.json')) -Raw -Encoding UTF8 | ConvertFrom-Json
        $keys=@([regex]::Matches($extUi+$engineSource,"'((?:uExt|uPerm)\w+|ext_\w+|ext[A-Z]\w+)'") | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -notmatch '_\z' } | Select-Object -Unique)
        $keys+=@('enabled','disabled','damaged','incompatible' | ForEach-Object { 'uExtState_'+$_ })
        $missing=@($keys | Where-Object { !$texts.PSObject.Properties[$_] })
        Check (!$missing.Count) ('ext-texts-'+$language+' '+($missing -join ','))
    }
    $events=Get-Content (Join-Path $PSScriptRoot 'App.Events.ps1') -Raw
    Check ($events -match "ExtensionUi\.ps1'\)\s+Install-UExtensions" -and $events -match 'Resume-UExtension' -and $extUi -match "-Word 'YES'" -and
        (Get-Content (Join-Path $PSScriptRoot 'App.Pages.ps1') -Raw) -match "'ext' \{ Invoke-WtpExtensionOp" -and
        (Get-Content (Join-Path $PSScriptRoot 'App.Pages.ps1') -Raw) -match 'Assert-WtpExtensionApply \$Argument\.Review') 'ext-wired'
} finally { [IO.Directory]::Delete($dir,$true) }
'ULTIMATE-OK'
