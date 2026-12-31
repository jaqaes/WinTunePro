# AUDIT: MIG-02 - journal compatibility across the single-stack rewrite. Sessions written by
# betas 10 and 11 must stay readable and undoable: v18 journals (schemas 18.0.0 and 19.0.0), the
# v19 classic manifest (TrustedLegacy-v1), the Debloat restore state (schema 2), the game session
# (WtpGameSession-v2) and the v20 preview journal (wtp20.journal/1).
# Fixtures in tests\compat are real files with the account, computer, SID and private addresses
# replaced (the classic manifest is built from the writer code, as no real one existed).
# Functions are found by name wherever v20 defines them, so the test keeps working while code
# moves out of Components. Changes nothing in Windows except a temporary
# HKCU\Software\WinTuneProCompatTest-<guid> key, which it removes.
#   powershell -ExecutionPolicy Bypass -File Test-Compat.ps1 [-Record]
param([switch]$Record)
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -Force
$engineModule=Get-Module Engine
$script:count=0
function Assert($Condition,$Name){if(!$Condition){throw ('FAIL '+$Name)};$script:count++;Write-Output ('PASS '+$Name)}
function Reject($Block,$Name){$failed=$false;try{& $Block | Out-Null}catch{$failed=$true};Assert $failed $Name}

$fixtures=Join-Path $PSScriptRoot 'tests\compat'
$expectedPath=Join-Path $fixtures 'expected.json'
$temp=Join-Path ([IO.Path]::GetTempPath()) ('wtp-compat-'+[guid]::NewGuid().ToString('N'))
$testKey='HKCU:\Software\WinTuneProCompatTest-'+[guid]::NewGuid().ToString('N')
$envNames=@('WTP20_FOREIGN_ADMIN','WTP20_OWNER_LOCALAPPDATA','WTP20_OWNER_SID')
$envBefore=@{}; foreach ($n in $envNames) { $envBefore[$n]=[Environment]::GetEnvironmentVariable($n,'Process') }

# Load the engine parts that hold journal code today; after the move these calls may be gone.
& $engineModule {
    if (Get-Command Import-Wtp20Component -ErrorAction SilentlyContinue) { Import-Wtp20Component Engine.V18; Import-Wtp20Component Games }
}
$script:sandbox=$null
function Get-CompatScope([string]$Name) {
    # The module that defines a function (public or private), else a sandbox with the definition
    # taken from the v20 source tree (plain scripts such as the Debloat code are not modules).
    $modules=@($engineModule)+@(& $engineModule { Get-Module })+@(Get-Module)
    foreach ($m in $modules) {
        if ($m -and $m.ModuleType -eq 'Script' -and (& $m { param($n) [bool](Get-Command $n -CommandType Function -ErrorAction SilentlyContinue) } $Name)) { return $m }
    }
    $files=@(Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File -Include *.ps1,*.psm1 | Where-Object { $_.FullName -notlike '*\tests\*' -and $_.Name -notlike 'Test-*' })
    foreach ($f in $files) {
        $tokens=$null;$errors=$null
        $ast=[Management.Automation.Language.Parser]::ParseFile($f.FullName,[ref]$tokens,[ref]$errors)
        $def=$ast.Find({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $Name },$true)
        if ($def) {
            if (!$script:sandbox) { $script:sandbox=New-Module -Name WtpCompatSandbox -ScriptBlock { } }
            & $script:sandbox { param($t) . ([scriptblock]::Create($t)) } ($def.Extent.Text -replace '\Afunction\s+','function script:')
            return $script:sandbox
        }
    }
    throw ('compat: function not found: '+$Name)
}
function Invoke-Compat([string]$Name,[hashtable]$Arguments=@{}) {
    $scope=Get-CompatScope $Name
    & $scope { param($n,$a) & $n @a } $Name $Arguments
}

try {
    [void][IO.Directory]::CreateDirectory($temp)
    Copy-Item -LiteralPath (Join-Path $fixtures 'v18') -Destination (Join-Path $temp 'v18') -Recurse
    Copy-Item -LiteralPath (Join-Path $fixtures 'legacy') -Destination (Join-Path $temp 'legacy') -Recurse
    $v18Root=Join-Path $temp 'v18'
    $observed=[ordered]@{}

    # 1. v18 session list, as the Recovery page reads it.
    $list=@(Invoke-Compat 'Get-Wtp18RecoverySessions' @{ReadRoot=$v18Root})
    $observed.v18List=@($list | Sort-Object SessionId | ForEach-Object { [ordered]@{SessionId=$_.SessionId;Damaged=[bool]$_.Damaged;Profile=$_.Profile;PreviewOnly=$_.PreviewOnly;RollbackableCount=[int]$_.RollbackableCount;Total=[int]$_.Summary.Total} })

    # 2. Each journal in full, with the entry types and statuses the undo uses.
    $observed.v18Entries=[ordered]@{}
    foreach ($s in @($list | Sort-Object SessionId)) {
        $session=Invoke-Compat 'Get-Wtp18RecoverySession' @{SessionId=$s.SessionId;ReadRoot=$v18Root}
        $observed.v18Entries[$s.SessionId]=@($session.Journal.Entries | ForEach-Object { '{0}|{1}|{2}|{3}' -f $_.ActionId,$_.Type,$_.ApplyStatus,$_.RollbackStatus })
    }

    # 3. Every change that can still be undone matches an action in today's catalog.
    $trustFailures=New-Object Collections.Generic.List[string]
    foreach ($s in $list) {
        $session=Invoke-Compat 'Get-Wtp18RecoverySession' @{SessionId=$s.SessionId;ReadRoot=$v18Root}
        foreach ($entry in @($session.Journal.Entries | Where-Object { $_.ApplyStatus -eq 'Verified' })) {
            try {
                $action=Invoke-Compat 'Get-Wtp18ActionById' @{ActionId=[string]$entry.ActionId}
                Invoke-Compat 'Assert-Wtp18RollbackEntryTrusted' @{Entry=$entry;Action=$action;SessionId=$s.SessionId} | Out-Null
            } catch { [void]$trustFailures.Add($entry.ActionId+': '+$_.Exception.Message) }
        }
    }
    $observed.v18Trusted=@($list | ForEach-Object { $_.SessionId }).Count

    # 4. The v20 history reader finds the sessions in the user's folder.
    $owner=Join-Path $temp 'owner'
    $ownerRuns=Join-Path $owner 'WinTunePro\runs\v18'
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $ownerRuns))
    Copy-Item -LiteralPath $v18Root -Destination $ownerRuns -Recurse
    [Environment]::SetEnvironmentVariable('WTP20_FOREIGN_ADMIN','1','Process')
    [Environment]::SetEnvironmentVariable('WTP20_OWNER_LOCALAPPDATA',$owner,'Process')
    $history=Invoke-Compat 'Invoke-Wtp20HistoryReadLocal' @{Operation='sessions';Argument=@{}}
    $fixtureIds=@($list | ForEach-Object SessionId)
    $observed.historyLocal=@($history.Items | Where-Object { $_.Source -eq 'LocalAppData' -and $_.SessionId -in $fixtureIds } | ForEach-Object SessionId | Sort-Object)
    $open=Invoke-Compat 'Invoke-Wtp20HistoryReadLocal' @{Operation='session';Argument=@{Id='20260728-195634-selective-apply-balanced-1efe89a5';Source='LocalAppData'}}
    $observed.historyOpenItems=@($open.Items | ForEach-Object ActionId | Sort-Object)
    foreach ($n in $envNames) { [Environment]::SetEnvironmentVariable($n,$envBefore[$n],'Process') }

    # 5. Undo of a recorded registry change, replayed on a test key (value existed, value absent).
    $session=Invoke-Compat 'Get-Wtp18RecoverySession' @{SessionId='20260728-195634-selective-apply-balanced-1efe89a5';ReadRoot=$v18Root}
    $source=@($session.Journal.Entries | Where-Object { $_.Type -eq 'registry' -and $_.ApplyStatus -eq 'Verified' })[0]
    New-Item -Path $testKey -Force | Out-Null
    $replay=foreach ($existed in @($true,$false)) {
        $entry=$source | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        $name='Probe'+[int]$existed
        foreach ($state in @($entry.BeforeState)+@($entry.AfterState)) { $state.Path=$testKey; $state.Name=$name }
        foreach ($state in @($entry.BeforeState)) { $state.Exists=$existed }
        New-ItemProperty -Path $testKey -Name $name -Value ([int]@($entry.AfterState)[0].Value) -PropertyType DWord -Force | Out-Null
        Invoke-Compat 'Invoke-Wtp18RollbackEntry' @{Entry=$entry} | Out-Null
        $verified=Invoke-Compat 'Test-Wtp18RollbackEntryVerified' @{Entry=$entry}
        $now=(Get-ItemProperty -Path $testKey -ErrorAction SilentlyContinue).PSObject.Properties[$name]
        '{0}:{1}:{2}' -f $existed,[bool]$verified.Verified,$(if ($now) { [string]$now.Value } else { 'absent' })
    }
    $observed.v18RegistryUndo=@($replay)

    # 6. The undo result is written back in the same journal format and read again.
    $copy=$source | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $copy.RollbackStatus='RolledBack'
    Invoke-Compat 'Set-Wtp18JournalEntry' @{JournalPath=$session.JournalPath;Entry=$copy} | Out-Null
    $after=@(Invoke-Compat 'Get-Wtp18RecoverySessions' @{ReadRoot=$v18Root} | Where-Object SessionId -eq $session.SessionId)[0]
    $observed.v18AfterWrite=[ordered]@{Damaged=[bool]$after.Damaged;RollbackableCount=[int]$after.RollbackableCount}

    # 7. Game session v2: read back for its owner, refused for another account.
    $gamePath=Join-Path $temp 'game-session.json'
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $gameText=[IO.File]::ReadAllText((Join-Path $fixtures 'game-session-v2.json'))
    [IO.File]::WriteAllText($gamePath,($gameText -replace 'S-1-5-21-1000000000-2000000000-3000000000-1001',$sid))
    $game=Invoke-Compat 'Read-Wtp18GameJournal' @{JournalPath=$gamePath}
    $observed.gameSession=[ordered]@{State=[string]$game.State;Changes=@($game.Changes | ForEach-Object { '{0}:{1}:{2}' -f $_.Kind,$_.Before,$_.Stage })}
    $foreignPath=Join-Path $temp 'game-session-foreign.json'
    [IO.File]::WriteAllText($foreignPath,$gameText)
    Reject { Invoke-Compat 'Read-Wtp18GameJournal' @{JournalPath=$foreignPath} } 'compat-game-session-other-account'

    # 8. Debloat restore state v2: parsed, shape completed, every kind of entry counted.
    $debloat=Invoke-Compat 'ConvertFrom-DebloatRestoreJson' @{FilePath=(Join-Path $fixtures 'debloat-restore-v2.json')}
    $debloat=Invoke-Compat 'Complete-DebloatRestoreStateShape' @{State=$debloat}
    $counts=Invoke-Compat 'Get-DebloatRestoreEntryCounts' @{State=$debloat}
    $observed.debloatCounts=[ordered]@{}
    foreach ($p in $counts.PSObject.Properties) { $observed.debloatCounts[$p.Name]=[int]$p.Value }

    # 9. Classic v19 session: the list shows the undo scope from what the manifest holds.
    $classic=$null
    # AUDIT: MIG-06 - since the move the list is Get-Wtp20ClassicSessions in v20\classic. The fixture
    # is not in the protected Legacy store, so the sandbox replaces only the trust check.
    $classicDefined=(& $engineModule { [bool](Get-Command Get-Wtp20ClassicSessions -ErrorAction SilentlyContinue) }) -or
        @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'classic') -Filter *.ps1 -File -ErrorAction SilentlyContinue | Select-String -Pattern '^function Get-Wtp20ClassicSessions\b').Count
    if (!$classicDefined) { throw 'compat: Get-Wtp20ClassicSessions not found in v20\classic' }
    $scope=Get-CompatScope 'Get-Wtp20ClassicSessions'
    if ($scope.Name -eq 'WtpCompatSandbox') { & $scope { function script:Assert-WtpLegacyTrustedItem { param($Path) } } }
    $classic=@(Invoke-Compat 'Get-Wtp20ClassicSessions' @{Root=(Join-Path $temp 'legacy');UserSid='S-1-5-21-1000000000-2000000000-3000000000-1001'})
    $observed.classic=@($classic | ForEach-Object { [ordered]@{SessionId=$_.SessionId;Mode=$_.Mode;Modules=@($_.Modules)} })

    # 10. v20 preview journal.
    $journalDir=Join-Path $temp 'wtp20-journal'
    [void][IO.Directory]::CreateDirectory($journalDir)
    Copy-Item -LiteralPath (Join-Path $fixtures 'wtp20-journal-v1.json') -Destination (Join-Path $journalDir '2fac8d51-492e-4bf5-b9b8-638d96a9e7fd.json')
    $observed.wtp20Journal=@(Get-Wtp20Journal -Directory $journalDir | ForEach-Object { '{0}|{1}|{2}' -f $_.Id,$_.Result,$_.Rollback })

    if ($Record) {
        [IO.File]::WriteAllText($expectedPath,(($observed | ConvertTo-Json -Depth 8) -replace "`r?`n","`r`n")+"`r`n",(New-Object Text.UTF8Encoding($false)))
        Write-Output ('RECORDED '+$expectedPath)
    }
    $expected=Get-Content -LiteralPath $expectedPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $same={ param($a,$b) ($a | ConvertTo-Json -Depth 8 -Compress) -ceq ($b | ConvertTo-Json -Depth 8 -Compress) }
    $exp=[ordered]@{}; foreach ($p in $expected.PSObject.Properties) { $exp[$p.Name]=$p.Value }
    $obs=$observed | ConvertTo-Json -Depth 8 | ConvertFrom-Json
    Assert (@($list).Count -eq 5 -and !@($list | Where-Object Damaged).Count -and (& $same $obs.v18List $exp.v18List)) 'compat-v18-session-list'
    Assert ((& $same $obs.v18Entries $exp.v18Entries) -and @($list | Where-Object { $_.Summary.Total -gt 0 }).Count -eq 5) 'compat-v18-journal-entries'
    Assert (!$trustFailures.Count) ('compat-v18-catalog-trust '+($trustFailures -join '; '))
    Assert (@($obs.historyLocal).Count -eq 5 -and (& $same $obs.historyLocal $exp.historyLocal) -and (& $same $obs.historyOpenItems $exp.historyOpenItems)) 'compat-v20-history-reader'
    Assert (($obs.v18RegistryUndo -join ',') -eq 'True:True:1,False:True:absent' -and (& $same $obs.v18RegistryUndo $exp.v18RegistryUndo)) 'compat-v18-registry-undo'
    Assert (!$obs.v18AfterWrite.Damaged -and (& $same $obs.v18AfterWrite $exp.v18AfterWrite)) 'compat-v18-journal-write'
    Assert ($obs.gameSession.State -eq 'open' -and (& $same $obs.gameSession $exp.gameSession)) 'compat-game-session-v2'
    Assert ($obs.debloatCounts.Total -gt 0 -and (& $same $obs.debloatCounts $exp.debloatCounts)) 'compat-debloat-restore-v2'
    Assert (@($obs.classic).Count -eq 1 -and (@($obs.classic[0].Modules) -join ',') -eq 'Registry,Services,Hardening' -and (& $same $obs.classic $exp.classic)) 'compat-classic-session-v1'
    Assert (@($obs.wtp20Journal).Count -eq 1 -and (& $same $obs.wtp20Journal $exp.wtp20Journal)) 'compat-wtp20-journal-v1'
} finally {
    foreach ($n in $envNames) { [Environment]::SetEnvironmentVariable($n,$envBefore[$n],'Process') }
    if (Test-Path -LiteralPath $testKey) { Remove-Item -LiteralPath $testKey -Recurse -Force }
    if ([IO.Directory]::Exists($temp)) { [IO.Directory]::Delete($temp,$true) }
}
Write-Output ('TOTAL '+$script:count+' passed; PowerShell '+$PSVersionTable.PSVersion)
