# Checks of the fixes after the verification of the external RC 3 audit (A01-A10). Test-Engine.Beta14.ps1
# dot-sources this file, so Assert, $engineModule and $engineV18 come from Test-Engine.ps1 and its parts.
# Every check uses temporary folders, fake readers and fake journal entries: nothing in Windows changes.

# AUDIT: A01 - a service whose start type was changed (WerSvc) keeps a running state chosen later when the
# change is undone, also on a second undo; a service the action stopped is started again. A read error before
# the first write stays in the journal but is no change to undo or to count (fake service, temporary journal).
$a01Root=Join-Path ([IO.Path]::GetTempPath()) ('wtp-a01-'+[guid]::NewGuid().ToString('N'))
try {
    $a01s=& $engineV18 {
        param($Root)
        $a01Fake=@{StartupType='Manual';State='Running'}
        $a01Calls=New-Object System.Collections.Generic.List[string]
        function Get-Wtp18ServiceTargetState { param($Target) [pscustomobject]@{Name=[string]$Target.name;Exists=$true;StartMode=$null;StartupType=$a01Fake.StartupType;DelayedAutoStartExists=$false;DelayedAutoStartValue=$null;State=$a01Fake.State;Status=$a01Fake.State;ReadSucceeded=$true;Error=$null} }
        function Set-Service { [CmdletBinding()] param([string]$Name,[string]$StartupType) $a01Calls.Add('type:'+$StartupType); $a01Fake.StartupType=$StartupType }
        function Stop-Service { [CmdletBinding()] param([string]$Name,[switch]$Force) $a01Calls.Add('stop'); $a01Fake.State='Stopped' }
        function Start-Service { [CmdletBinding()] param([string]$Name) $a01Calls.Add('start'); $a01Fake.State='Running' }
        function Get-Service { [CmdletBinding()] param([string]$Name) [pscustomobject]@{Status=$a01Fake.State} }
        function Test-Path { [CmdletBinding()] param([string]$LiteralPath) $true }
        function Remove-ItemProperty { [CmdletBinding()] param([string]$LiteralPath,[string]$Name,[switch]$Force) }
        $state={ param($Type,$Run) [pscustomobject]@{Name='WerSvc';Exists=$true;StartMode=$null;StartupType=$Type;DelayedAutoStartExists=$false;DelayedAutoStartValue=$null;State=$Run;Status=$Run;ReadSucceeded=$true;Error=$null} }
        $typeOnly=[pscustomobject]@{Type='service';AfterState=$null;BeforeState=@(& $state 'Automatic' 'Stopped')
            DesiredState=@([pscustomobject]@{Name='WerSvc';DesiredStartType='Manual';DesiredStatus=$null})}
        $out=@(foreach ($round in 1,2) {
            Invoke-Wtp18RollbackEntry -Entry $typeOnly
            '{0}:{1}:{2}' -f $a01Fake.StartupType,$a01Fake.State,(Test-Wtp18RollbackEntryVerified -Entry $typeOnly).Verified
        })
        $out+=@($a01Calls) -join ','
        $a01Calls.Clear(); $a01Fake.StartupType='Disabled'; $a01Fake.State='Stopped'
        $stopped=[pscustomobject]@{Type='service';AfterState=@(& $state 'Disabled' 'Stopped');BeforeState=@(& $state 'Manual' 'Running')
            DesiredState=@([pscustomobject]@{Name='WerSvc';DesiredStartType='Disabled';DesiredStatus='Stopped'})}
        Invoke-Wtp18RollbackEntry -Entry $stopped
        $out+='{0}:{1}:{2}' -f $a01Fake.StartupType,$a01Fake.State,(Test-Wtp18RollbackEntryVerified -Entry $stopped).Verified
        $out+=@($a01Calls) -join ','
        $readError=[pscustomobject]@{ApplyStatus='Failed';RollbackStatus='NotRequired';BeforeState=@();Error='state capture failed'}
        $olderReadError=[pscustomobject]@{ApplyStatus='Failed';RollbackStatus=$null;BeforeState=@();Error='state capture failed'}
        $verified=[pscustomobject]@{ApplyStatus='Verified';RollbackStatus='NotRun';BeforeState=@(& $state 'Automatic' 'Stopped')}
        $rolledBack=[pscustomobject]@{ApplyStatus='Verified';RollbackStatus='RolledBack';BeforeState=@(& $state 'Automatic' 'Stopped')}
        $out+=@((Test-Wtp18EntryRollbackable -Entry $readError),(Test-Wtp18EntryRollbackable -Entry $olderReadError),(Test-Wtp18EntryRollbackable -Entry $verified),
            (Test-Wtp18EntryRollbackable -Entry $rolledBack),(Test-Wtp18EntryRollbackable -Entry $rolledBack -IncludeRolledBack)) -join ','
        $session=Join-Path $Root '20261214-220000-selective-apply-safe-a01a01a0'
        [void][IO.Directory]::CreateDirectory($session)
        $journal=[pscustomobject]@{SessionId='20261214-220000-selective-apply-safe-a01a01a0';Summary=[pscustomobject]@{Total=2;Failed=1;Verified=1};Entries=@($readError,$verified)}
        [IO.File]::WriteAllText((Join-Path $session 'journal.json'),($journal | ConvertTo-Json -Depth 8),(New-Object Text.UTF8Encoding $false))
        $out+=[string](@(Get-Wtp18RecoverySessions -ReadRoot $Root)[0].RollbackableCount)
        $out -join '|'
    } $a01Root
    Assert ($a01s -ceq 'Automatic:Running:True|Automatic:Running:True|type:Automatic,type:Automatic|Manual:Running:True|type:Manual,start|False,False,True,False,True|1') ('a01-service-keeps-later-run-state '+$a01s)
} finally { Remove-Item -LiteralPath $a01Root -Recurse -Force -ErrorAction SilentlyContinue }
# AUDIT: A02 - the console names every outcome in both languages: done, failed, an empty result (unconfirmed), a
# History record damaged by the undo, and Restore Debloat that leaves one Appx app for a reinstall by hand. Restore
# Debloat counts the rows of its manual list (no list 0, one row 1, unreadable -1) before and after its run.
$a02Ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'Recovery.ps1'),[ref]$null,[ref]$null)
$a02Defs=@($a02Ast.FindAll({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -in @('Get-RvText','Get-RvMessage','Format-RvResult','Get-RvKey','Get-RvProblems','Get-RvVerdict','Get-RvVerdictLine') },$true))
$a02Out=foreach ($a02Lang in 'pl','en') {
    & {
        param($Language)
        $engine=$null
        function Get-Wtp20Text { throw 'no_text' }
        foreach ($def in $a02Defs) { . ([scriptblock]::Create($def.Extent.Text)) }
        $ok=[pscustomobject]@{ActionId='a';Status='RolledBack';Error=$null}
        $bad=[pscustomobject]@{ActionId='b';Status='RollbackFailed';Error='rollback_conflict'}
        $manual=[pscustomobject]@{SchemaVersion='wtp20.suite/1';LinesPl=@('x');LinesEn=@('x');Status='manual';ManualCount=1}
        $cases=@((Get-RvVerdict @($ok) $false),(Get-RvVerdict @($bad) $false),(Get-RvVerdict $null $false),(Get-RvVerdict @($ok) $false $true),(Get-RvVerdict $manual $false))
        (@($cases | ForEach-Object { $_.State+'='+(Get-RvVerdictLine $_).Color }) -join ',')+'#'+(@($cases | ForEach-Object { (Get-RvVerdictLine $_).Text.Substring(0,6) }) -join ',')+'#'+[bool]((Get-RvVerdictLine $cases[4]).Text -match ': 1\. ')
    } $a02Lang
}
$a02Dir=Join-Path ([IO.Path]::GetTempPath()) ('wtp-a02-'+[guid]::NewGuid().ToString('N'))
try {
    [void][IO.Directory]::CreateDirectory($a02Dir)
    $a02Counts=& $engineModule {
        param($Path)
        $missing=Get-Wtp20DebloatManualCount -Path $Path
        [IO.File]::WriteAllText($Path,'[{"Name":"Microsoft.WindowsCalculator","Scope":"CurrentUser"}]')
        $one=Get-Wtp20DebloatManualCount -Path $Path
        [IO.File]::WriteAllText($Path,'[{"Name":')
        @($missing,$one,(Get-Wtp20DebloatManualCount -Path $Path)) -join ','
    } (Join-Path $a02Dir 'debloat-appx-manual.json')
} finally { Remove-Item -LiteralPath $a02Dir -Recurse -Force -ErrorAction SilentlyContinue }
Assert ($a02Defs.Count -eq 7 -and ($a02Out -join '|') -ceq 'done=Green,failed=Red,unconfirmed=Yellow,damaged=Red,manual=Yellow#Gotowe,Nie ws,Brak p,Zapis ,Zmiana#True|done=Green,failed=Red,unconfirmed=Yellow,damaged=Red,manual=Yellow#Done: ,Not ev,No con,The Hi,The ch#True' -and $a02Counts -ceq '0,1,-1') ('a02-console-verdicts-pl-en '+($a02Out -join '|')+' '+$a02Counts)
# AUDIT: A04 - a new autostart repair marks the steps that have not started ('pending', schema 2) and the undo
# never restores them; a 'saved' entry of an older record that is missing now is restored only after a Yes. Two
# entries each for the Startup folder, the Run key and a task (fake registry and Task Scheduler, temporary folders).
$a04Root=Join-Path ([IO.Path]::GetTempPath()) ('wtp-a04b-'+[guid]::NewGuid().ToString('N'))
try {
    $a04s=& $engineModule {
        param($Root)
        $a04Store=Join-Path $Root 'store'; $a04Startup=Join-Path $Root 'startup'; $a04RunKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
        [void][IO.Directory]::CreateDirectory($a04Startup)
        $a04Fake=@{}
        function Get-Wtp20LegacyAutostartStore { $a04Store }
        function Assert-Wtp20TimedDirectory($Folder) { $null=$Folder }
        function Initialize-Wtp20TimedDirectory($Folder) { [void][IO.Directory]::CreateDirectory($Folder) }
        function Get-ScheduledTask { [CmdletBinding()] param([string]$TaskName,[string]$TaskPath) if ($a04Fake.ContainsKey('task|'+$TaskName)) { [pscustomobject]@{TaskName=$TaskName} } }
        function Register-ScheduledTask { [CmdletBinding()] param([string]$Xml,[string]$TaskName,[string]$TaskPath) $a04Fake['task|'+$TaskName]=$Xml }
        function Get-ItemProperty { [CmdletBinding()] param([string]$LiteralPath,[string]$Name) if ($a04Fake.ContainsKey('run|'+$Name)) { [pscustomobject]@{Value=$a04Fake['run|'+$Name]} } }
        function New-ItemProperty { [CmdletBinding()] param([string]$LiteralPath,[string]$Name,$Value,[string]$PropertyType) $a04Fake['run|'+$Name]=[string]$Value }
        if (@('Get-ScheduledTask','Register-ScheduledTask','Get-ItemProperty','New-ItemProperty' | Where-Object { (Get-Command $_).CommandType -ne 'Function' }).Count) { throw 'a04 fakes are not active' }
        $n=0
        $out=@(foreach ($kind in 'startup','run','task') {
            $rows=foreach ($case in '2','1-no','1-yes') {
                $n++
                $id='20200101-00000{0}-0000a04{0}' -f $n
                $folder=Join-Path $a04Store $id
                [void][IO.Directory]::CreateDirectory($folder)
                $states=if ($case -eq '2') { 'removing','pending' } else { 'removed','saved' }
                $items=@(foreach ($i in 0,1) {
                    [IO.File]::WriteAllText((Join-Path $folder "$i.bak"),"rem $kind $n $i")
                    [pscustomobject]@{Kind=$kind;Scope='user';Location=$(switch ($kind) { 'run' { $a04RunKey } 'task' { '\' } default { $a04Startup } });Name=('{0}-{1}-{2}.bat' -f $kind,$n,$i);Command='cmd';Backup="$i.bak";Data='cmd';ValueKind='String';State=$states[$i];Error=''}
                })
                Save-Wtp20LegacyRecord $folder ([pscustomobject]@{Schema=('wtp20.legacy-autostart/'+$case.Substring(0,1));Id=$id;CreatedUtc='2020-01-01T00:00:00Z';OwnerSid=(Get-Wtp20OwnerSid);Items=$items})
                $row=@(Get-Wtp20LegacyAutostartHistory | Where-Object { $_.Id -eq $id })[0]
                $null=Undo-Wtp20LegacyAutostart -Id $id -RestoreUncertain:($case -eq '1-yes')
                $after=@((Get-Content -LiteralPath (Join-Path $folder 'record.json') -Raw | ConvertFrom-Json).Items | ForEach-Object { $_.State }) -join ','
                '{0}:{1}:{2}:{3}:{4}' -f $case,@($row.Uncertain).Count,$after,(@($items | ForEach-Object { [int](Test-Wtp20LegacyEntryPresent $_) }) -join ''),[int]@(Get-Wtp20LegacyAutostartHistory | Where-Object { $_.Id -eq $id })[0].Open
            }
            $kind+'='+($rows -join ';')
        })
        $a04Items=@(foreach ($i in 'x','y') { [IO.File]::WriteAllText((Join-Path $a04Startup "new-$i.bat"),"rem $i"); New-Wtp20LegacyItem 'startup' 'user' $a04Startup "new-$i.bat" 'cmd' 'missing' })
        function Get-Wtp20LegacyAutostartItems { $a04Items }
        $a04Seen=New-Object System.Collections.Generic.List[string]
        function Remove-Item { [CmdletBinding()] param([string]$LiteralPath,[switch]$Force)
            $rec=@(Get-ChildItem -LiteralPath $a04Store -Directory | Where-Object { $_.Name -notlike '20200101-*' })[0]
            $data=Get-Content -LiteralPath (Join-Path $rec.FullName 'record.json') -Raw | ConvertFrom-Json
            $a04Seen.Add([string]$data.Schema+':'+(@($data.Items | ForEach-Object { $_.State }) -join ','))
            [IO.File]::Delete($LiteralPath)
        }
        $null=Invoke-Wtp20LegacyAutostartRepair @{Selection=@($a04Items | ForEach-Object { $_.Id })}
        ($out+@($a04Seen -join ';')) -join '|'
    } $a04Root
    $a04Kind='2:0:restored,pending:10:0;1-no:1:restored,kept:10:0;1-yes:1:restored,restored:11:0'
    Assert ($a04s -ceq ("startup=$a04Kind|run=$a04Kind|task=$a04Kind|wtp20.legacy-autostart/2:removing,pending;wtp20.legacy-autostart/2:removed,removing")) ('a04-pending-steps-and-uncertain-entries '+$a04s)
} finally { Remove-Item -LiteralPath $a04Root -Recurse -Force -ErrorAction SilentlyContinue }
# AUDIT: A05 - a rule refused because a manual plan change is open leaves no intent behind: a refusal before the
# journal entry clears it at once, an older intent without a journal entry is cleared at the next run, the rule
# waits while a manual change is open (uPowerBusy) and works again once that change is closed, without editing
# any file (in-memory power store, temporary state folder).
$a05Root=Join-Path ([IO.Path]::GetTempPath()) ('wtp-a05-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($a05Root)
try {
    $a05s=& $engineModule {
        param($Root)
        $planA='11111111-1111-1111-1111-111111111111'; $base='33333333-3333-3333-3333-333333333333'; $manualTx='44444444-4444-4444-4444-444444444444'
        $a05Fake=@{Active=$base;Records=@{};Refuse=$true}
        function Get-Wtp20StatePath([string]$Child) { Join-Path $Root $Child }
        function Use-Wtp20Mutation([scriptblock]$Action) { & $Action }
        function Assert-Wtp20LabConsent { param([switch]$PowerLab,[switch]$HostConsent,[switch]$Consent,[switch]$AllowOnDomain) }
        function Read-WtpLabSample { [pscustomobject]@{Cpu=60;Gpu=$null;Ram=40;Power='ac'} }
        function Get-Wtp20ActivePowerGuid { $a05Fake.Active }
        function Get-Wtp20OpenGameSessions { @() }
        function New-Wtp20ManualPowerPlan([string]$Guid) { [pscustomobject]@{Target=$Guid} }
        function Get-Wtp20PowerTransactions { $a05Fake.Records.Values }
        function Invoke-Wtp20PowerPlan { param($Plan,[string]$TransactionId,[switch]$Consent,[switch]$HostConsent,[switch]$PowerLab)
            if ($a05Fake.Refuse) { throw 'power_recovery_pending' }
            $r=[pscustomobject]@{Id=$TransactionId;State='committed';TargetGuid=$Plan.Target;BeforeGuid=$a05Fake.Active}
            $a05Fake.Records[$TransactionId]=$r; $a05Fake.Active=$Plan.Target; $r }
        $rule=[pscustomobject][ordered]@{Id=('a'*32);App='';Source='any';Days='1234567';Start='00:00';End='00:00';Cpu='10';Gpu='0';Ram='0';Priority='50';Plan=$planA}
        $tick={ try { (Invoke-WtpRuleTick -Rules @($rule) -Consent -HostConsent).Code } catch { $_.Exception.Message } }
        $out=@(& $tick)
        $out+=[string](Get-WtpRuleState).Tx
        $old=Get-WtpRuleState; $old.Rule=$rule.Id; $old.Tx='55555555-5555-5555-5555-555555555555'; $old.Changed=0
        Write-Wtp20Json (Join-Path $Root 'rule-runtime.json') $old
        $a05Fake.Records[$manualTx]=[pscustomobject]@{Id=$manualTx;State='committed';TargetGuid=$base;BeforeGuid=$planA}
        $out+=& $tick
        $out+=[string](Get-WtpRuleState).Tx
        $a05Fake.Records[$manualTx].State='kept'; $a05Fake.Refuse=$false
        $st=Get-WtpRuleState; $st.Changed=0; Write-Wtp20Json (Join-Path $Root 'rule-runtime.json') $st
        $out+=& $tick
        $out+=[string]($a05Fake.Active -eq $planA)
        $out+=(@((Get-WtpRuleState).Events | ForEach-Object { $_.Code }) -join ',')
        $out -join '|'
    } $a05Root
    Assert ($a05s -ceq 'power_recovery_pending||uPowerBusy||uActive|True|uIntent,uRefused,uRefused,uIntent,uActive') ('a05-refused-rule-leaves-no-intent '+$a05s)
} finally { Remove-Item -LiteralPath $a05Root -Recurse -Force -ErrorAction SilentlyContinue }

# AUDIT: A08
$a08=& $engineModule {
    function Get-AppxPackage { if ($u) { [pscustomobject]@{Name='X';PackageFamilyName='X_f'} } }
    function Get-AppxProvisionedPackage { if ($b -eq 2) { throw 'denied' }; if ($b) { [pscustomobject]@{DisplayName='X'} } }
    foreach ($u in 0,1) {
        foreach ($b in 0,1,2) {
            $r=@('CurrentUser','Provisioned' | ForEach-Object { [pscustomobject]@{Name='X';Family='X_f';Scope=$_;Status='manual';Present=$false} })
            Set-Wtp20AppxPresence $r
            if ($r[0].Present -ne [bool]$u -or ($b -lt 2 -and $r[1].Present -ne [bool]$b) -or ($b -eq 2 -and $r[1].Status -ne 'unchecked')) { return $false }
        }
    }
    return $true
}
Assert ($a08 -eq $true) 'a08-appx-scopes'
