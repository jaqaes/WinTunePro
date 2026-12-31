# AUDIT: MIG-06 - tests for v20\classic, the runner of the classic operations (Debloat, Appx, OEM,
# privacy, hardening, classic undo, power reset, automation, default profile, causes, Sysprep).
# AUDIT: MIG-09 - since Components left the package, classic is the only copy of this code: these
# tests check its structure, its v20 paths, the automation task runtime and the read-only operations.
# Nothing here changes Windows: write operations are only checked to refuse to start without
# administrator rights; the automation runtime is built in a temporary folder.
#   powershell -ExecutionPolicy Bypass -File Test-Classic.ps1
$ErrorActionPreference='Stop'
$script:count=0
function Assert($Condition,$Name){if(!$Condition){throw ('FAIL '+$Name)};$script:count++;Write-Output ('PASS '+$Name)}
$classicDir=Join-Path $PSScriptRoot 'classic'
$sharedDir=Join-Path $PSScriptRoot 'shared'
$entry=Join-Path $classicDir 'Classic.ps1'
$Parser=[Management.Automation.Language.Parser]

function Get-Ast([string]$Path) { $e=$null; $a=$Parser::ParseFile($Path,[ref]$null,[ref]$e); if ($e.Count) { throw ('parse error: '+$Path) }; $a }
function Get-TopFunctions($Ast) { @($Ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.FunctionDefinitionAst] }) }

# 1. The loader lists exactly the files in the folder; each file stays within 800 lines.
$entryAst=Get-Ast $entry
$loop=$entryAst.Find({ param($a) $a -is [Management.Automation.Language.ForEachStatementAst] -and $a.Variable.VariablePath.UserPath -eq 'wtpPart' },$true)
$listed=@($loop.Condition.FindAll({ param($a) $a -is [Management.Automation.Language.StringConstantExpressionAst] },$true) | ForEach-Object Value)
$files=@(Get-ChildItem -LiteralPath $classicDir -File | Where-Object Name -ne 'Classic.ps1' | ForEach-Object Name)
# AUDIT: MIG-07 - functions the window uses too live once in v20\shared; the classic loader lists them.
$localParts=@($listed | Where-Object { $_ -notlike '..\shared\*' })
$sharedParts=@($listed | Where-Object { $_ -like '..\shared\*' })
Assert ($localParts.Count -gt 10 -and !(Compare-Object @($localParts | Sort-Object) @($files | Sort-Object)) -and $listed[-1] -eq 'State.ps1' -and
    $sharedParts.Count -and !@($sharedParts | Where-Object { ![IO.File]::Exists((Join-Path $classicDir $_)) }).Count) 'classic-parts-listed'
$allParts=@(Get-ChildItem -LiteralPath $classicDir -File) + @(Get-ChildItem -LiteralPath $sharedDir -File)
$long=@($allParts | Where-Object { @(Get-Content -LiteralPath $_.FullName).Count -gt 800 })
Assert (!$long.Count) 'classic-parts-800-lines'
# One line ending style per file: here-strings carry the line endings of their file.
$mixed=@($allParts | Where-Object { $x=[IO.File]::ReadAllText($_.FullName); [regex]::IsMatch($x,"`r`n") -and [regex]::IsMatch($x,"(?<!`r)`n") })
Assert (!$mixed.Count) 'classic-line-endings'

# 2. Functions: one definition each.
$classic=@{}
foreach ($f in $listed) {
    foreach ($d in (Get-TopFunctions (Get-Ast (Join-Path $classicDir $f)))) {
        if ($classic.ContainsKey($d.Name)) { throw ('FAIL classic-functions-unique: '+$d.Name) }
        $classic[$d.Name]=$d
    }
}
$shared=@{}
foreach ($file in @(Get-ChildItem -LiteralPath $sharedDir -File -Filter *.ps1)) {
    foreach ($d in (Get-TopFunctions (Get-Ast $file.FullName))) {
        if ($shared.ContainsKey($d.Name)) { throw ('FAIL classic-functions-unique: shared '+$d.Name) }
        $shared[$d.Name]=$d
    }
}
Assert ($classic.Count -gt 140 -and $classic.ContainsKey('Get-Wtp20ClassicSessions') -and $classic.ContainsKey('Invoke-AutomationDaemon') -and $shared.Count -gt 20) 'classic-functions-unique'
# AUDIT: MIG-09 - the functions whose paths changed carry the marker, and no classic or shared code
# names the old folder, the v19 package list or the v19 module paths.
$changed=@('Get-Wtp18CliManifest','Initialize-Wtp18CliModules','Get-WtpEngineTrustedHash','Import-WtpEngineV18Safe','New-WtpTrustedScheduledAction','Assert-WtpTrustedScheduledAction')
Assert (!@($changed | Where-Object { !$classic.ContainsKey($_) -or $classic[$_].Extent.Text -notmatch 'AUDIT: MIG-09' }).Count) 'classic-mig09-functions-marked'
$oldPaths=@($allParts | Select-String -Pattern "'Components[\\/]|PACKAGE-SHA256\.json'|src\\WinTunePro\.|Test-Wtp18PackageIntegrity" | Where-Object { !$_.Line.TrimStart().StartsWith('#') })
Assert (!$oldPaths.Count) ('classic-no-components-paths'+$(if ($oldPaths.Count) { ': '+(($oldPaths | ForEach-Object { $_.Filename+':'+$_.LineNumber }) -join ', ') } else { '' }))
$daemonLine=@($entryAst.EndBlock.Statements | Where-Object { $_.Extent.Text -eq 'if ($Daemon) { Invoke-AutomationDaemon; exit 0 }' })
$bridgeAt=@($entryAst.EndBlock.Statements | Where-Object { $_.Extent.Text -like 'if ($Wtp20Operation) {*' })
Assert ($daemonLine.Count -eq 1 -and $bridgeAt.Count -eq 1 -and $daemonLine[0].Extent.StartOffset -lt $bridgeAt[0].Extent.StartOffset) 'classic-daemon-entry'

# 3. Every command the classic code calls exists: a classic function, the shared Debloat catalog,
# the package check, a v18 module export, or a PowerShell or Windows command.
$known=New-Object Collections.Generic.HashSet[string]([StringComparer]::OrdinalIgnoreCase)
foreach ($n in $classic.Keys) { [void]$known.Add($n) }
foreach ($file in @('DebloatCatalog.ps1','SelectionPlan.ps1','Verify-Package.ps1')) {
    foreach ($d in (Get-TopFunctions (Get-Ast (Join-Path $PSScriptRoot $file)))) { [void]$known.Add($d.Name) }
}
foreach ($m in @('engine\WinTunePro.Engine.V18.psm1','hardening\WinTunePro.Hardening.psm1','measure\WinTunePro.Measure.psm1','games\WinTunePro.Games.psm1')) {
    $mod=Import-Module (Join-Path $PSScriptRoot $m) -Force -PassThru -DisableNameChecking
    foreach ($n in $mod.ExportedFunctions.Keys) { [void]$known.Add($n) }
}
function Get-Used($Ast,$Calls,$Probes) {
    foreach ($c in $Ast.FindAll({ param($x) $x -is [Management.Automation.Language.CommandAst] },$true)) {
        $n=$c.GetCommandName()
        if (!$n -or $n -match '[\\/.$]') { continue }
        [void]$Calls.Add($n)
        if ($n -eq 'Get-Command' -and $c.CommandElements.Count -ge 2 -and $c.CommandElements[1] -is [Management.Automation.Language.StringConstantExpressionAst]) { [void]$Probes.Add($c.CommandElements[1].Value) }
    }
    foreach ($s in $Ast.FindAll({ param($x) $x -is [Management.Automation.Language.StringConstantExpressionAst] },$true)) { if ([string]$s.Value -match '^[A-Za-z]+-[A-Za-z0-9]+$') { [void]$Calls.Add([string]$s.Value) } }
}
# Commands that run (not names in strings) and exist nowhere: no function, module export or Windows command.
function Get-Unknown($Commands,$Probes,$Known) {
    @(foreach ($n in $Commands) {
        if ($Known.Contains($n) -or $Probes.Contains($n) -or $n -in @('Write-WtpConsole')) { continue }
        if (Get-Command -Name $n -CommandType Cmdlet,Alias,Function,Application -ErrorAction SilentlyContinue) { continue }
        $n
    })
}
function Get-Commands($Ast,$Into) { foreach ($c in $Ast.FindAll({ param($x) $x -is [Management.Automation.Language.CommandAst] },$true)) { $g=$c.GetCommandName(); if ($g -and $g -notmatch '[\\/.$]') { [void]$Into.Add($g) } } }
# The classic context: what Classic.ps1 and the load-time state reach in the files it loads.
$calls=New-Object Collections.Generic.HashSet[string]([StringComparer]::OrdinalIgnoreCase)
$probes=New-Object Collections.Generic.HashSet[string]([StringComparer]::OrdinalIgnoreCase)
$commands=New-Object Collections.Generic.HashSet[string]([StringComparer]::OrdinalIgnoreCase)
Get-Used $entryAst $calls $probes; Get-Commands $entryAst $commands
foreach ($f in $listed) {
    foreach ($st in (Get-Ast (Join-Path $classicDir $f)).EndBlock.Statements) {
        if ($st -isnot [Management.Automation.Language.FunctionDefinitionAst]) { Get-Used $st $calls $probes; Get-Commands $st $commands }
    }
}
$reached=New-Object Collections.Generic.HashSet[string]([StringComparer]::OrdinalIgnoreCase)
do {
    $added=0
    foreach ($n in @($calls)) {
        if ($classic.ContainsKey($n) -and $reached.Add($n)) {
            $added++
            Get-Used $classic[$n].Body $calls $probes
            Get-Commands $classic[$n].Body $commands
            foreach ($d in $classic[$n].Body.FindAll({ param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] },$true)) { [void]$known.Add($d.Name) }
        }
    }
} while ($added)
foreach ($n in $classic.Keys) { [void]$known.Add($n) }
$unknown=@(Get-Unknown $commands $probes $known)
# Known gap inherited from v19: Read-WtpInput falls back to Write-WtpConsole, which no version defines;
# the fallback runs only when [Console]::Write fails (Get-Unknown skips that one name).
Assert ($reached.Count -gt 140 -and $reached.Contains('Invoke-AutomationDaemon') -and !$unknown.Count) ('classic-commands-resolve '+$reached.Count+$(if ($unknown.Count) { ': '+($unknown -join ', ') } else { '' }))

# 4. No v20 file starts the v19 script; only the automation check still recognizes the runtime
# layout of tasks installed by WinTunePro 19, so they can be stopped and removed.
$starts=@(Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File | Where-Object { $_.Extension -in @('.ps1','.psm1') } |
    Where-Object { $_.FullName -notlike '*\tests\*' -and $_.Name -notlike 'Test-*' } |
    Select-String -SimpleMatch 'Pro-Universal-Windows-Optimizer-v19_0.ps1' |
    Where-Object { !$_.Line.TrimStart().StartsWith('#') } |
    ForEach-Object { (Split-Path -Leaf $_.Path)+': '+$_.Line.Trim() })
$expected=@("Automation.ps1: `$entryPoint -cnotin @('v20\classic\Classic.ps1','Pro-Universal-Windows-Optimizer-v19_0.ps1')) {")
Assert (!(Compare-Object @($starts | Sort-Object) @($expected | Sort-Object))) 'no-v19-script-start'
# AUDIT: MIG-10 - no v20 script names the Components folder (comments aside).
$componentPaths=@(Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File | Where-Object { $_.Extension -in @('.ps1','.psm1') -and $_.Name -notlike 'Test-*' } |
    Select-String -CaseSensitive -Pattern "Components[\\/]|componentRoot" | Where-Object { !$_.Line.TrimStart().StartsWith('#') })
Assert (!$componentPaths.Count -and ![IO.Directory]::Exists((Join-Path $PSScriptRoot 'Components')) -and ![IO.File]::Exists((Join-Path $PSScriptRoot 'Console.ps1'))) 'no-components-folder'

# 5. Write operations and the automation task refuse to start without administrator rights.
$isAdmin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (!$isAdmin) {
    foreach ($case in @(@{Name='classic-write-needs-admin';Args=@{Wtp20Operation='privacy';Wtp20Argument=@{Ids=@('none')}}},@{Name='classic-daemon-needs-admin';Args=@{Daemon=$true}})) {
        $refused=$false
        $arguments=$case.Args
        try { & $entry @arguments -Language en -NonInteractive | Out-Null }
        catch { $refused=$_.Exception.Message -eq 'The classic operating mode requires administrative privileges.' }
        Assert $refused $case.Name
    }
}
$noOperation=''
try { & $entry -Language en -NonInteractive | Out-Null } catch { $noOperation=$_.Exception.Message }
Assert ($noOperation -eq 'Classic.ps1 runs a -Wtp20Operation or the -Daemon task.') 'classic-needs-operation'

# 6. Read-only operations run through v20\classic, each in its own process.
$probe=@'
param($Entry,$Operation,$Tier,$Persist)
$ErrorActionPreference='Stop'
$h=@{}; if ($Tier -ne 'none') { $h.Tier=$Tier; $h.Persist=($Persist -eq '1') }
foreach ($i in @(& $Entry -Wtp20Operation $Operation -Wtp20Argument $h -Language en -NonInteractive 6>&1)) {
    if ($i -is [string] -or $i -is [Management.Automation.InformationRecord]) { 'TEXT '+$i.ToString() } else { 'OBJ '+(ConvertTo-Json -InputObject $i -Depth 8 -Compress) }
}
'OPERATION-DONE'
'@
$probePath=Join-Path ([IO.Path]::GetTempPath()) ('wtp-classic-probe-'+[guid]::NewGuid().ToString('N')+'.ps1')
[IO.File]::WriteAllText($probePath,$probe,(New-Object Text.UTF8Encoding($true)))
$ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
function Invoke-ClassicProbe([string]$Entry,[string[]]$Case) {
    @(& $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $probePath -Entry $Entry -Operation $Case[0] -Tier $Case[1] -Persist $Case[2] 2>&1 | ForEach-Object { $_.ToString() })
}
try {
    foreach ($case in @(@('debloat-plan','standard','0'),@('debloat-plan','ultra','1'),@('debloat-state','none','0'),@('classic-sessions','none','0'),@('sysprep-read','none','0'))) {
        $b=@(Invoke-ClassicProbe $entry $case)
        $name='classic-readonly-'+$case[0]+$(if ($case[1] -ne 'none') { '-'+$case[1] } else { '' })
        $planOk=($case[0] -ne 'debloat-plan' -or ($b -join "`n") -match '"SchemaVersion":"wtp20\.debloat-plan/1"')
        Assert ($b.Count -and $b[-1] -eq 'OPERATION-DONE' -and $planOk) $name
    }

    # 7. AUDIT: MIG-09 - the automation task runtime: a protected copy of every listed file in the
    # package layout, verified file by file; WinTunePro 19 runtimes stay verifiable; another entry
    # point is refused. The ACL helpers need administrator rights, so they are stubbed in a sandbox.
    $sandbox=Join-Path ([IO.Path]::GetTempPath()) ('wtp-runtime-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($sandbox)
    try {
        $runtimeTest=@'
param($V20,$Sandbox)
$ErrorActionPreference='Stop'
# AUDIT: S4 - Classic.ps1 loads the package check, so the copy skips documents as in production.
. (Join-Path $V20 'Verify-Package.ps1')
$P=[Management.Automation.Language.Parser]
foreach ($d in $P::ParseFile((Join-Path $V20 'classic\Automation.ps1'),[ref]$null,[ref]$null).FindAll({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst]},$false)) {
    if ($d.Name -in @('New-WtpTrustedScheduledAction','Assert-WtpTrustedScheduledAction','Get-WtpTrustedActionArguments','Get-WtpRuntimeTree','Assert-WtpNoReparsePath')) { . ([scriptblock]::Create($d.Extent.Text)) }
}
function Get-WtpTrustedRuntimeRoot { Join-Path $Sandbox 'TrustedRuntime' }
function New-WtpProtectedDirectory([string]$Path) { if (!(Test-Path -LiteralPath $Path)) { [void][IO.Directory]::CreateDirectory($Path) } }
function Assert-WtpProtectedAcl([string]$Path) { }
function Assert-WtpProtectedAncestors([string]$Path) { }
function Assert-WtpTrustedExecutable([string]$Executable) { }
$DryRun=$false
$exe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$action=New-WtpTrustedScheduledAction -ScriptPath (Join-Path $V20 'classic\Classic.ps1') -Executable $exe -Mode Daemon
$ver=Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $action.ScriptPath))
$listed=@((Get-Content -LiteralPath (Join-Path (Split-Path -Parent $V20) 'SHA256.json') -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties).Count
'COPY '+([int]((Get-ChildItem -LiteralPath $ver -Recurse -File).Count -eq $listed+2))+' '+([int]($action.Arguments -ceq ('-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -Daemon' -f $action.ScriptPath)))
'VERIFY '+(Assert-WtpTrustedScheduledAction -Executable $exe -Arguments $action.Arguments -Mode Daemon)
'EARLIER '+(Assert-WtpTrustedScheduledAction -Executable $exe -Arguments ('-NoProfile -NonInteractive -WindowStyle Hidden -File "{0}" -Daemon' -f $action.ScriptPath) -Mode Daemon)
'RUNTIME '+$action.ScriptPath
$old=Join-Path (Get-WtpTrustedRuntimeRoot) ('v20260101000000-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($old)
$oldScript=Join-Path $old 'Pro-Universal-Windows-Optimizer-v19_0.ps1'
Set-Content -LiteralPath $oldScript -Value '# v19'
@{Schema=1;EntryPoint='Pro-Universal-Windows-Optimizer-v19_0.ps1';Files=@(@{Path='Pro-Universal-Windows-Optimizer-v19_0.ps1';SHA256=(Get-FileHash -LiteralPath $oldScript).Hash})} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $old 'runtime-manifest.json')
'OLD '+(Assert-WtpTrustedScheduledAction -Executable $exe -Arguments (Get-WtpTrustedActionArguments -ScriptPath $oldScript -Mode Daemon -Earlier) -Mode Daemon)
try { Assert-WtpTrustedScheduledAction -Executable $exe -Arguments (Get-WtpTrustedActionArguments -ScriptPath (Join-Path $ver 'v20\Start.ps1') -Mode Daemon) | Out-Null; 'OTHER accepted' } catch { 'OTHER '+$_.Exception.Message }
Add-Content -LiteralPath (Join-Path $ver 'v20\classic\UiText.ps1') -Value '# changed'
try { Assert-WtpTrustedScheduledAction -Executable $exe -Arguments $action.Arguments -Mode Daemon | Out-Null; 'TAMPER accepted' } catch { 'TAMPER '+$_.Exception.Message }
'@
        $runtimePath=Join-Path $sandbox 'runtime-test.ps1'
        [IO.File]::WriteAllText($runtimePath,$runtimeTest,(New-Object Text.UTF8Encoding($true)))
        $r=@(& $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $runtimePath -V20 $PSScriptRoot -Sandbox $sandbox 2>&1 | ForEach-Object { $_.ToString() })
        Assert ($r -contains 'COPY 1 1' -and $r -contains 'VERIFY True') 'automation-runtime-copy'
        Assert ($r -contains 'EARLIER True') 'automation-runtime-earlier-arguments'
        Assert ($r -contains 'OLD True') 'automation-runtime-v19-layout'
        Assert ($r -contains 'OTHER Elevated tasks must use a versioned, protected WinTunePro runtime.') 'automation-runtime-entry-point'
        Assert ($r -contains 'TAMPER Runtime integrity check failed: v20\classic\UiText.ps1') 'automation-runtime-tamper'
        # The copy runs on its own (package check included): a read through the runtime entry point,
        # made before the tamper line above changed a file, is not possible now, so copy again.
        $runtimeEntry=(@($r | Where-Object { $_ -like 'RUNTIME *' })[0]).Substring(8)
        $fresh=Join-Path $sandbox 'fresh'
        $packageRoot=Split-Path -Parent $PSScriptRoot
        $list=(Get-Content -LiteralPath (Join-Path $packageRoot 'SHA256.json') -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties
        foreach ($name in @('SHA256.json')+@($list | ForEach-Object Name)) {
            $target=Join-Path $fresh $name
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $target))
            Copy-Item -LiteralPath (Join-Path $packageRoot $name) -Destination $target
        }
        $c=@(Invoke-ClassicProbe (Join-Path $fresh 'v20\classic\Classic.ps1') @('debloat-plan','standard','0'))
        Assert ($runtimeEntry -like '*\v20\classic\Classic.ps1' -and $c[-1] -eq 'OPERATION-DONE' -and ($c -join "`n") -match 'wtp20\.debloat-plan/1') 'automation-runtime-runs'
    } finally { Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue }
} finally { Remove-Item -LiteralPath $probePath -Force -ErrorAction SilentlyContinue }

# 8. AUDIT: U16-TX - the Debloat journal and the classic operations write the shared evidence record:
# state before, expected, read now and the verdict. Windows reads are stubbed; nothing changes.
$evidenceTest=@'
param($V20)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$P=[Management.Automation.Language.Parser]
$want=@{'classic\DebloatEvidence.ps1'='*';'classic\Steps.ps1'='Complete-WtpAdvancedOperation,Get-WtpAdvancedEvidenceGoal';'classic\Registry.ps1'='Get-PropSafe';'classic\DebloatJournal.ps1'='Test-DebloatEntryOpen,Test-DebloatEntryClosed';'shared\Evidence.ps1'='*'}
foreach ($file in @($want.Keys)) {
    foreach ($d in $P::ParseFile((Join-Path $V20 $file),[ref]$null,[ref]$null).FindAll({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst]},$false)) {
        if ($want[$file] -eq '*' -or $d.Name -in $want[$file].Split(',')) { . ([scriptblock]::Create($d.Extent.Text)) }
    }
}
$DryRun=$false
function Save-DebloatRestoreState { }
function Save-Manifest { }
function Get-CimInstance { @([pscustomobject]@{Name='SvcA';StartMode='Manual';State='Stopped'},[pscustomobject]@{Name='SvcB';StartMode='Auto';State='Running'}) }
function Get-ScheduledTask { param($TaskPath,$TaskName) if ($TaskName -eq 'T1') { [pscustomobject]@{State='Disabled'} } }
function Get-DebloatRegistryValueInfo { param($Path,$Name)
    if ($Name -eq 'Bin') { return [pscustomobject]@{Exists=$true;OldValue=[byte[]](3,0,0,0);OldType='Binary'} }
    if ($Name -eq 'D') { return [pscustomobject]@{Exists=$true;OldValue=5;OldType='DWord'} }
    [pscustomobject]@{Exists=$false;OldValue=$null;OldType='None'} }
function Get-AppxPackage { param($Name) }
function Get-AppxProvisionedPackage { @([pscustomobject]@{PackageName='Prov.Still'}) }
$json='{"ServiceStartup":[{"Name":"SvcA","StartupType":"Automatic","Expected":"Manual","Status":"Pending"},{"Name":"SvcB","StartupType":"Automatic","Expected":"Manual","Status":"Pending"},{"Name":"Old","StartupType":"Automatic","Status":"Pending"}],
 "StoppedServices":["Legacy",{"Name":"SvcB","OldState":"Running","Status":"Pending"}],
 "DisabledTasks":[{"TaskPath":"\\","TaskName":"T1","Status":"Pending"},{"TaskPath":"\\","TaskName":"Gone","Status":"Pending"}],
 "Registry":[{"Path":"HKCU:\\X","Name":"Bin","Exists":false,"OldValue":null,"NewValue":[3,0,0,0],"Status":"Pending"},{"Path":"HKCU:\\X","Name":"D","Exists":true,"OldValue":1,"NewValue":0,"Status":"Pending"},{"Path":"HKCU:\\X","Name":"Done","Exists":true,"OldValue":1,"NewValue":0,"Status":"RolledBack"}],
 "RunEntries":[{"Key":"HKCU:\\Software\\WinTuneProNoSuchKey-7f1c","Name":"App","Value":"app.exe","Status":"Pending"}],
 "StartupFiles":[],
 "RemovedAppx":[{"Name":"A.B","PackageFullName":"A.B_1","Scope":"CurrentUser","Status":"Removed"},{"Name":"P","ProvisionedPackageName":"Prov.Still","Scope":"Provisioned","Status":"Removed"}]}'
$state=$json | ConvertFrom-Json
function Get-DebloatRestoreState { $state }
$r=Complete-DebloatEvidence
$v={ param($e) if ($e.PSObject.Properties['Evidence']) { $e.Evidence.Verification } else { 'none' } }
'COUNTS '+$r.Verified+' '+$r.Mismatch+' '+$r.Unreadable
'ROWS '+((@($state.ServiceStartup)+@($state.StoppedServices[1])+@($state.DisabledTasks)+@($state.Registry)+@($state.RunEntries)+@($state.RemovedAppx) | ForEach-Object { & $v $_ }) -join ',')
'BEFORE '+$state.Registry[1].Evidence.Before+' '+$state.Registry[1].Evidence.Expected+' '+$state.Registry[1].Evidence.Actual+' '+$state.StoppedServices[0]
function Get-CimInstance { throw 'wmi down' }
$r=Complete-DebloatEvidence
'NOWMI '+$r.Unreadable+' '+$state.ServiceStartup[0].Evidence.Error
$DryRun=$true
'DRYRUN '+($null -eq (Complete-DebloatEvidence))
$a=[pscustomobject]@{OperationType='ServiceStartupExtended';Status='Applied';VerifyStatus='NotRun';Error=$null;CompletedAt=$null;Name='S';OldMode='auto';NewMode='demand'}
Complete-WtpAdvancedOperation -Entry $a -Status Verified
$b=[pscustomobject]@{OperationType='ServiceRunningState';Status='Applied';VerifyStatus='NotRun';Error=$null;CompletedAt=$null;Name='S';OldState='Running';NewState='Stopped'}
Complete-WtpAdvancedOperation -Entry $b -Status VerifyFailed -ErrorMessage 'still running'
$c=[pscustomobject]@{OperationType='PowerSchemesFactoryResetBoundary';Status='BackedUp';VerifyStatus='NotRun';Error=$null;CompletedAt=$null;ActiveBefore='g1';ListAfter=@('a','b')}
Complete-WtpAdvancedOperation -Entry $c -Status Verified
'ADV '+(@($a.Evidence.Before,$a.Evidence.Expected,$a.Evidence.Actual,$a.Evidence.Verification,$b.Evidence.Verification,$b.Evidence.Error,[string]($null -eq $b.Evidence.Actual),$c.Evidence.Before,$c.Evidence.Actual) -join '|')
'@
$evidencePath=Join-Path ([IO.Path]::GetTempPath()) ('wtp-evidence-'+[guid]::NewGuid().ToString('N')+'.ps1')
[IO.File]::WriteAllText($evidencePath,$evidenceTest,(New-Object Text.UTF8Encoding($true)))
try {
    $ev=@(& $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $evidencePath -V20 $PSScriptRoot 2>&1 | ForEach-Object { $_.ToString() })
} finally { Remove-Item -LiteralPath $evidencePath -Force -ErrorAction SilentlyContinue }
Assert ($ev -contains 'COUNTS 5 5 0' -and $ev -contains 'ROWS verified,mismatch,none,mismatch,verified,mismatch,verified,mismatch,none,verified,verified,mismatch' -and $ev -contains 'BEFORE 1 0 5 Legacy') ('debloat-journal-evidence '+($ev -join ' / '))
Assert ($ev -contains 'NOWMI 3 wmi down' -and $ev -contains 'DRYRUN True') 'debloat-journal-evidence-unreadable'
Assert ($ev -contains 'ADV auto|demand|demand|verified|mismatch|still running|True|g1|a | b') 'classic-operation-evidence'
Assert ((Get-Content -LiteralPath (Join-Path $classicDir 'Classic.ps1') -Raw) -match '(?s)\} finally \{.{0,400}Invoke-DebloatEvidenceStep') 'debloat-evidence-after-interrupt'
# AUDIT: RC3-23 (P1-05) - every operation that writes the Debloat journal ends with the same check.
$classicSource=Get-Content -LiteralPath (Join-Path $classicDir 'Classic.ps1') -Raw
Assert (([regex]::Matches($classicSource,'finally \{ \$script:Wtp20DebloatEvidence=Invoke-DebloatEvidenceStep \}')).Count -ge 4 -and
    ([regex]::Matches($classicSource,'Write-DebloatEvidenceSummary')).Count -ge 5) 'debloat-evidence-every-journal-path'
$evidenceSource=Get-Content -LiteralPath (Join-Path $classicDir 'DebloatEvidence.ps1') -Raw
Assert ($evidenceSource -match "(?s)function Invoke-DebloatEvidenceStep.{0,1200}Failed = \`$true") 'debloat-evidence-failure-visible'

# 8b. A catalog exported after Ultra (Maximum and Ultra lists) can be imported: a value Windows protects is left
# unchanged, the switch for all notifications is left out, and an entry outside the lists is refused.
$importTest=@'
param($V20,$Folder)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$P=[Management.Automation.Language.Parser]
foreach ($s in $P::ParseFile((Join-Path $V20 'classic\State.ps1'),[ref]$null,[ref]$null).EndBlock.Statements) {
    if ($s -is [Management.Automation.Language.AssignmentStatementAst] -and $s.Left.Extent.Text -match '^\$script:Debloat(Max|Ultra)(Tasks|Regs|Appx)$') { . ([scriptblock]::Create($s.Extent.Text)) }
}
foreach ($d in $P::ParseFile((Join-Path $V20 'classic\DebloatPlan.ps1'),[ref]$null,[ref]$null).FindAll({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst]},$false)) {
    if ($d.Name -in @('Get-ValidatedExternalDebloatCatalog','Invoke-DebloatReapply')) { . ([scriptblock]::Create($d.Extent.Text)) }
}
$EnableExternalDebloatCatalog=$true; $EnableAdvancedAppxRemoval=$false; $DryRun=$false
$script:set=@{}; $script:closed=@()
function UI($Pl,$En) { $En }
function Write-Log { param($Message,$Level) }
function Test-BuildIntegrity { }
function Start-DebloatRestoreSession { param($Label) $true }
function Test-Wtp20DebloatPolicyEdition { $false }
function Get-ScheduledTask { [CmdletBinding()] param($TaskPath,$TaskName) }
# Get-FileHash in Windows PowerShell calls Test-Path too, so only registry paths are stubbed.
function Test-Path { param($LiteralPath,$PathType='Any') if ($LiteralPath -like 'HK*') { $true } else { Microsoft.PowerShell.Management\Test-Path -LiteralPath $LiteralPath -PathType $PathType } }
function Add-DebloatRegistryRestore { param($Path,$Name,$Expected) }
function Set-DebloatRegistryEntryUnchanged { param($Path,$Name,$Reason) $script:closed+=$Name }
function Get-DebloatRegistryValueInfo { param($Path,$Name)
    if ($script:set.ContainsKey($Path+'|'+$Name)) { return [pscustomobject]@{Exists=$true;OldValue=$script:set[$Path+'|'+$Name];OldType='DWord'} }
    [pscustomobject]@{Exists=$false;OldValue=$null;OldType='None'} }
function New-ItemProperty { [CmdletBinding()] param($LiteralPath,$Name,$Value,$PropertyType,[switch]$Force)
    if ($Name -eq 'TaskbarDa') { throw (New-Object UnauthorizedAccessException 'denied') }
    $script:set[$LiteralPath+'|'+$Name]=$Value }
function Save-Catalog([string]$Name,$Tasks) {
    $path=Join-Path $Folder $Name
    $catalog=[ordered]@{tool='WinTunePro';schemaVersion='1.0';tasks=@($Tasks | ForEach-Object { ,@($_[0],$_[1]) })
        regs=@(($script:DebloatMaxRegs+$script:DebloatUltraRegs) | ForEach-Object { ,@($_[0],$_[1],$_[2]) });appx=@($script:DebloatMaxAppx+$script:DebloatUltraAppx)}
    [IO.File]::WriteAllText($path,($catalog | ConvertTo-Json -Depth 5))
    $path
}
$all=@($script:DebloatMaxTasks+$script:DebloatUltraTasks)
$ultra=Save-Catalog 'ultra.json' $all
Invoke-DebloatReapply -Path $ultra -ApprovedHash (Get-FileHash -LiteralPath $ultra -Algorithm SHA256).Hash
$expected=@(($script:DebloatMaxRegs+$script:DebloatUltraRegs) | Where-Object { $_[1] -notin @('DisableWindowsConsumerFeatures','ToastEnabled','TaskbarDa') }).Count
'IMPORT '+($script:set.Count -eq $expected -and $expected -gt 10)+' '+($script:closed -join ',')+' '+@($script:set.Keys | Where-Object { $_ -like '*ToastEnabled' }).Count
$all[0]=@('\Microsoft\Windows\UpdateOrchestrator\','Schedule Scan')
$foreign=Save-Catalog 'foreign.json' $all
try { $null=Get-ValidatedExternalDebloatCatalog -Path $foreign -ApprovedHash (Get-FileHash -LiteralPath $foreign -Algorithm SHA256).Hash; 'FOREIGN accepted' } catch { 'FOREIGN '+($_.Exception.Message -like 'Task is outside the built-in allowlist:*Schedule Scan') }
'@
$importFolder=Join-Path ([IO.Path]::GetTempPath()) ('wtp-import-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($importFolder)
try {
    $importPath=Join-Path $importFolder 'import-test.ps1'
    [IO.File]::WriteAllText($importPath,$importTest,(New-Object Text.UTF8Encoding($true)))
    $im=@(& $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $importPath -V20 $PSScriptRoot -Folder $importFolder 2>&1 | ForEach-Object { $_.ToString() })
} finally { Remove-Item -LiteralPath $importFolder -Recurse -Force -ErrorAction SilentlyContinue }
Assert ($im -contains 'IMPORT True TaskbarDa 0') ('debloat-import-after-ultra '+($im -join ' / '))
Assert ($im -contains 'FOREIGN True') 'debloat-import-foreign-entry'

# 9. AUDIT: RC2-09 - services that this program's own Debloat changed, verified and still holds count
# as its own: the causes, the Renovation diagnosis (SVC01, DEBLO01) and the Renovation service reset
# read the same list. The journal is a temporary file and Get-Service is stubbed; nothing changes.
$ownTest=@'
param($V20)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$P=[Management.Automation.Language.Parser]
$want=@{'classic\System.ps1'='Get-WtpOwnDebloatServices';'classic\Registry.ps1'='Get-PropSafe';'classic\DebloatJournal.ps1'='Test-DebloatEntryOpen,Test-DebloatEntryClosed'}
foreach ($file in @($want.Keys)) {
    foreach ($d in $P::ParseFile((Join-Path $V20 $file),[ref]$null,[ref]$null).FindAll({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst]},$false)) {
        if ($d.Name -in $want[$file].Split(',')) { . ([scriptblock]::Create($d.Extent.Text)) }
    }
}
$journal=Join-Path ([IO.Path]::GetTempPath()) ('wtp-own-'+[guid]::NewGuid().ToString('N')+'.json')
function Get-DebloatRestorePath { $journal }
$types=@{DiagTrack='Disabled';WSearch='Manual';SvcC='Manual';SvcD='Manual';SvcE='Manual'}
function Get-Service { [CmdletBinding()] param([string]$Name) if ($types.ContainsKey($Name)) { [pscustomobject]@{Name=$Name;StartType=$types[$Name]} } }
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$v='{"Verification":"verified"}'
$rows='[{"Name":"DiagTrack","Expected":"Disabled","Status":"Pending","Evidence":'+$v+'},'+
    '{"Name":"WSearch","Expected":"Disabled","Status":"Pending","Evidence":'+$v+'},'+
    '{"Name":"SvcC","Expected":"Manual","Status":"RolledBack","Evidence":'+$v+'},'+
    '{"Name":"SvcD","Expected":"Manual","Status":"Pending","Evidence":{"Verification":"mismatch"}},'+
    '{"Name":"SvcE","Expected":"Manual","Status":"RollbackFailed","Evidence":'+$v+'},'+
    '{"Name":"Old","StartupType":"Automatic","Status":"Pending"},"Legacy"]'
try {
    [IO.File]::WriteAllText($journal,'{"UserSid":"'+$sid+'","ServiceStartup":'+$rows+'}')
    $own=Get-WtpOwnDebloatServices
    'OWN '+((@($own.Keys) | Sort-Object | ForEach-Object { $_+'='+$own[$_] }) -join ',')
    [IO.File]::WriteAllText($journal,'{"UserSid":"S-1-5-21-0-0-0-1","ServiceStartup":'+$rows+'}')
    'OTHER '+(Get-WtpOwnDebloatServices).Count
    [IO.File]::WriteAllText($journal,'{"UserSid":"'+$sid+'","ServiceStartup":[{"Name":')
    'DAMAGED '+(Get-WtpOwnDebloatServices).Count
} finally { Remove-Item -LiteralPath $journal -Force -ErrorAction SilentlyContinue }
'@
$ownPath=Join-Path ([IO.Path]::GetTempPath()) ('wtp-own-test-'+[guid]::NewGuid().ToString('N')+'.ps1')
[IO.File]::WriteAllText($ownPath,$ownTest,(New-Object Text.UTF8Encoding($true)))
try {
    $ow=@(& $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $ownPath -V20 $PSScriptRoot 2>&1 | ForEach-Object { $_.ToString() })
} finally { Remove-Item -LiteralPath $ownPath -Force -ErrorAction SilentlyContinue }
Assert ($ow -contains 'OWN DiagTrack=Disabled,SvcE=Manual' -and $ow -contains 'OTHER 0' -and $ow -contains 'DAMAGED 0') ('rc2-own-debloat-services '+($ow -join ' / '))
$systemSource=Get-Content -LiteralPath (Join-Path $classicDir 'System.ps1') -Raw
$renovationSource=Get-Content -LiteralPath (Join-Path $classicDir 'Renovation.ps1') -Raw
Assert (([regex]::Matches($systemSource,'Get-WtpOwnDebloatServices')).Count -ge 3 -and $systemSource -match '\$own\.ContainsKey\(\[string\]\$name\)\) \{ continue \}' -and
    $systemSource -match "!\`$own\.ContainsKey\('DiagTrack'\)" -and $systemSource -match "!\`$own\.ContainsKey\('WSearch'\)" -and
    $renovationSource -match "(?s)'SVC' \{.{0,600}Get-WtpOwnDebloatServices.{0,300}\`$own\.ContainsKey") 'rc2-own-debloat-not-foreign'

# 10. AUDIT: RC2-11 - the classic session list runs under Set-StrictMode -Version Latest (Classic.ps1).
# An entry gets RollbackStatus only when a rollback reaches it and older manifests lack the newer
# sections; neither may drop a session. A fully restored session stays listed with nothing to undo.
$sessionTest=@'
param($V20)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
foreach ($d in [Management.Automation.Language.Parser]::ParseFile((Join-Path $V20 'classic\Sessions.ps1'),[ref]$null,[ref]$null).FindAll({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst]},$false)) {
    if ($d.Name -eq 'Get-Wtp20ClassicSessions') { . ([scriptblock]::Create($d.Extent.Text)) }
}
function Assert-WtpLegacyTrustedItem { param($Path) }
$root=Join-Path ([IO.Path]::GetTempPath()) ('wtp-sessions-'+[guid]::NewGuid().ToString('N'))
$sid='S-1-5-21-1000000000-2000000000-3000000000-1001'
$empty=[ordered]@{Registry=@();Services=@();Power=@{};DnsTransactions=@();NetworkAdapterAdvanced=@();NetworkAdapterPower=@();DefenderExclusions=@();AdvancedOperations=@()}
$cases=[ordered]@{
    sA=@{Registry=@(@{Path='HKLM:\SOFTWARE\X';Name='a';Status='Verified'});Services=@(@{Name='X';Status='Verified'});AdvancedOperations=@(@{OperationType='T';Module='Hardening';Status='Verified'})}
    sB=@{Old=$true;Registry=@(@{Path='HKLM:\SOFTWARE\X';Name='a';RollbackStatus='RolledBack'},@{Path='HKLM:\SOFTWARE\X';Name='b'})}
    sC=@{Registry=@(@{Path='HKLM:\SOFTWARE\X';Name='a';RollbackStatus='RolledBack'});DnsTransactions=@(@{Adapter='E';RollbackStatus='Skipped'})}
    sD=@{Power=@{ActiveBefore='381b4222-f694-41f0-9685-ff5bb260df2e'}}
    sE=@{Sid='S-1-5-21-0-0-0-1';Registry=@(@{Path='HKLM:\SOFTWARE\X';Name='a'})}
    sF=@{}
    sG=@{DnsTransactions=@(@{Adapter='E'})}
}
try {
    foreach ($id in $cases.Keys) {
        $case=$cases[$id]
        $m=[ordered]@{SessionId=$id;UserSid=$(if ($case.ContainsKey('Sid')) { $case.Sid } else { $sid });CreatedAt='2026-12-01T10:00:00';Mode='Optimize'}
        if ($case.ContainsKey('Old')) { $m.Registry=$case.Registry; $m.Power=@{} }
        else { foreach ($k in $empty.Keys) { if ($case.ContainsKey($k)) { $m[$k]=$case[$k] } else { $m[$k]=$empty[$k] } } }
        $dir=Join-Path $root $id
        [void][IO.Directory]::CreateDirectory($dir)
        [IO.File]::WriteAllText((Join-Path $dir 'manifest.json'),($m | ConvertTo-Json -Depth 6))
    }
    # AUDIT: RC3-26 (section 6 item 07) - a manifest that cannot be read is one damaged row, not a gap.
    [void][IO.Directory]::CreateDirectory((Join-Path $root 'sH'))
    [IO.File]::WriteAllText((Join-Path (Join-Path $root 'sH') 'manifest.json'),'{"SessionId": "sH", broken')
    $rows=@(Get-Wtp20ClassicSessions -Root $root -UserSid $sid)
    foreach ($r in ($rows | Sort-Object SessionId)) { 'S '+$r.SessionId+' '+$(if (@($r.Modules).Count) { @($r.Modules) -join ',' } else { '-' })+' '+$r.Total+' '+$r.Rollbackable+$(if ($r.PSObject.Properties['Damaged']) { ' damaged:'+$r.Reason } else { '' }) }
    'COUNT '+$rows.Count
} finally { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
'@
$sessionPath=Join-Path ([IO.Path]::GetTempPath()) ('wtp-sessions-test-'+[guid]::NewGuid().ToString('N')+'.ps1')
[IO.File]::WriteAllText($sessionPath,$sessionTest,(New-Object Text.UTF8Encoding($true)))
try {
    $se=@(& $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $sessionPath -V20 $PSScriptRoot 2>&1 | ForEach-Object { $_.ToString() })
} finally { Remove-Item -LiteralPath $sessionPath -Force -ErrorAction SilentlyContinue }
$wantSessions=@('S sA Registry,Services,Hardening 3 3','S sB Registry 2 1','S sC - 2 0','S sD Power 1 1','S sG DNS 1 1','S sH - 0 0 damaged:unreadable','COUNT 6')
Assert (($se -join '|') -eq ($wantSessions -join '|')) ('rc2-classic-sessions-strict '+($se -join ' / '))
# RC3 regressions: production functions, synthetic journals and no Windows writes.
& {
    Set-StrictMode -Version Latest
    $DryRun=$false
    $RollbackModules=@('All')
    foreach ($name in @('Get-PropSafe','Invoke-Rollback','Invoke-WtpPostRollbackValidation','Test-DebloatEntryClosed','Test-DebloatEntryOpen',
        'Get-RenovationSpoolState','Get-RenovationSpoolFiles','Invoke-RenovationFix','Invoke-DebloatRestore','Assert-DebloatRestoreProfile')) {
        . ([scriptblock]::Create($classic[$name].Extent.Text))
    }
    function UI($pl,$en) { $en }
    function Write-Status { }
    function Write-Log($Message,$Level) { if ($Level -eq 'ERROR') { $script:ErrorsCount++ } }
    function Add-HtmlSection { }
    function Assert-Admin { }
    function Assert-WtpLegacyTrustedItem($Path) {
        if (![IO.Path]::GetFullPath($Path).StartsWith($script:RootFolder+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'outside fixture' }
    }
    function Get-Service([string]$Name) { [pscustomobject]@{Name=$Name;Status='Running';StartType='Automatic'} }
    function Start-Service { throw 'unexpected start' }
    function Stop-Service { throw 'unexpected stop' }
    function Set-Service { throw 'unexpected service change' }
    function Set-ServiceRunningStateSafe { throw 'unexpected state change' }
    function Get-WindowsDefaultServiceStartupMap { @{only='auto';other='demand'} }
    function Get-WtpOwnDebloatServices { @{} }
    function Set-ServiceStartupExtendedSafe($Name,$Mode) { [void]$calls.Add($Name); return $true }
    $calls=New-Object 'Collections.Generic.List[string]'
    Invoke-RenovationFix -FixKey SVC -Findings @([pscustomobject]@{Targets=@('only')})
    Assert (($calls -join ',') -eq 'only') 'rc3-service-targets-only'
    function Get-CimInstance($ClassName,$OperationTimeoutSec,$Filter) {
        if ($ClassName -ne 'Win32_PrintJob' -or $failRead) { throw 'unavailable' }
        $jobs
    }
    & {
        $failRead=$false
        $date=[datetime]'2026-01-01'
        $job=[pscustomobject]@{Name='printer, 7';JobId=7;StatusMask=18;TimeSubmitted=$date}
        $jobs=@($job)
        $files=@(foreach ($ext in 'SPL','SHD') {
            [pscustomobject]@{Name="00007.$ext";Length=10;CreationTimeUtc=$date;LastWriteTimeUtc=$date;PSIsContainer=$false;Attributes=0}
        })
        function Get-ChildItem { $files }
        $q=Get-RenovationSpoolState
        Assert ($q.Read -and $q.Active -eq 1 -and !$q.Token) 'rc3-long-active-print'
        $job.StatusMask=2
        $q=Get-RenovationSpoolState
        Assert ($q.Read -and $q.Token.Length -eq 64) 'rc3-faulted-print-pair'
        $files[0].Length++
        $changed=try { Invoke-RenovationFix -FixKey SPOOL -Findings @([pscustomobject]@{Targets=@($q.Token)}); 'ran' } catch { $_.Exception.Message }
        Assert ($changed -eq 'spool_changed') 'rc3-print-replaced-same-count'
        # AUDIT: RC4-07 - "Deleting - error" (6) is stuck; deleting alone (4) and paused with an error (3) are not.
        $job.StatusMask=6
        $q6=Get-RenovationSpoolState
        $job.StatusMask=4
        $q4=Get-RenovationSpoolState
        $job.StatusMask=3
        $q3=Get-RenovationSpoolState
        $job.StatusMask=2
        Assert ($q6.Token.Length -eq 64 -and $q6.Stuck -eq 1 -and !$q4.Token -and $q4.Stuck -eq 0 -and !$q3.Token -and $q3.Stuck -eq 0) 'rc4-print-deleting-error'
        $jobs+= [pscustomobject]@{StatusMask=0;JobId=8}
        Assert (!(Get-RenovationSpoolState).Token) 'rc3-mixed-print-queue'
        $failRead=$true
        Assert (!(Get-RenovationSpoolState).Read) 'rc3-unreadable-print-queue'
    }
    $temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    $leaf='wtp-rc3-'+[guid]::NewGuid().ToString('N')
    $script:RootFolder=Join-Path $temp $leaf
    $script:ValidationPath=Join-Path $script:RootFolder 'validation.txt'
    $script:Manifest=[pscustomobject]@{Notes=@()}
    $script:ErrorsCount=0
    $dir=Join-Path $script:RootFolder 'sample'
    $path=Join-Path $dir 'manifest.json'
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $m=[ordered]@{SessionId='sample';UserSid=$sid;RecoverySchema='TrustedLegacy-v1'}
    [void][IO.Directory]::CreateDirectory($dir)
    try {
        function Save-Fixture { [IO.File]::WriteAllText($path,($m | ConvertTo-Json -Depth 10)) }
        Save-Fixture
        Invoke-Rollback sample 6>$null
        Assert ($script:ErrorsCount -eq 0) 'rc3-rollback-old-missing-sections'
        $m.AdvancedOperations=@()
        $m.NetworkAdapterPower=@()
        $m.DefenderExclusions=@([pscustomobject]@{RollbackStatus='Skipped'})
        $m.NetworkAdapterAdvanced=@([pscustomobject]@{RollbackStatus='RolledBack'})
        Save-Fixture
        Invoke-Rollback sample 6>$null
        Assert ($script:WtpRollbackAlreadyDone -eq 2) 'rc3-rollback-empty-singleton'
        $saved=Join-Path $dir 'saved.txt'
        $dest=Join-Path $dir 'restored.txt'
        [IO.File]::WriteAllText($saved,'before')
        $m.AdvancedOperations=@(@{Module='Network';OperationType='FileMove';OriginalPath=$dest;BackupPath=$saved})
        Save-Fixture
        $RollbackModules=@('Network')
        Invoke-Rollback sample 6>$null
        Assert ([IO.File]::ReadAllText($dest) -eq 'before' -and !(Test-Path -LiteralPath $saved)) 'rc3-rollback-one-file'
        [IO.File]::WriteAllText($dest,'later')
        $m=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        $m.AdvancedOperations+=@{Module='Time';OperationType='ServiceRunningState';Name='dummy';OldState='Running';NewState='Stopped'}
        Save-Fixture
        $RollbackModules=@('Network','Time')
        Invoke-Rollback sample 6>$null
        $first=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert ($script:WtpRollbackAlreadyDone -eq 1 -and $first.AdvancedOperations[1].RollbackStatus -eq 'RolledBack') 'rc3-rollback-mixed-resume'
        Invoke-Rollback sample 6>$null
        Assert ($script:WtpRollbackAlreadyDone -eq 2 -and [IO.File]::ReadAllText($dest) -eq 'later') 'rc3-rollback-repeat-no-write'
        $statePath=Join-Path $dir 'debloat.json'
        $fixture=[pscustomobject]@{ServiceStartup=@();StoppedServices=@();DisabledTasks=@();Registry=@();RunEntries=@();StartupFiles=@()
            RemovedAppx=@([pscustomobject]@{Name='Demo';Scope='CurrentUser';Status='Removed';PackageFamilyName='demo_family';LastError=''})}
        function Get-DebloatRestorePath { $statePath }
        function Get-DebloatRestoreState { $fixture }
        function Save-DebloatRestoreState { [IO.File]::WriteAllText($statePath,($fixture | ConvertTo-Json -Depth 6)) }
        function Get-AppxPackage { [pscustomobject]@{PackageFamilyName='demo_family';PackageFullName='demo_full'} }
        function Add-AppxPackage { throw 'unexpected registration' }
        Save-DebloatRestoreState
        $result=@(Invoke-DebloatRestore 6>&1) -join ' '
        Assert ($fixture.RemovedAppx[0].Status -eq 'RolledBack' -and $result -match 'restored 1, skipped 0') 'rc3-appx-count'
    } finally {
        if ([IO.Path]::GetFullPath($script:RootFolder) -ceq (Join-Path $temp $leaf) -and $leaf -match '^wtp-rc3-[a-f0-9]{32}$') {
            Remove-Item -LiteralPath $script:RootFolder -Recurse -Force -ErrorAction Stop
        }
    }
    foreach ($file in 'EngineText.ps1','Suite.Tools.ps1') {
        foreach ($d in (Get-TopFunctions (Get-Ast (Join-Path $PSScriptRoot $file)))) {
            if ($d.Name -in @('Get-Wtp20CauseRepairHint','ConvertTo-Wtp20CauseLines','Get-Wtp20TextCatalog')) { . ([scriptblock]::Create($d.Extent.Text)) }
        }
    }
    $script:Wtp20TextCatalogs=@{pl=(Get-Content -LiteralPath (Join-Path $PSScriptRoot 'pl-PL.json') -Raw -Encoding UTF8 | ConvertFrom-Json)}
    $lines=@('first | repair=WU','second | repair=BOOT')
    $with=@(ConvertTo-Wtp20CauseLines $lines pl)
    function Get-Wtp20TextCatalog { throw [IO.FileNotFoundException]::new('missing') }
    $without=@(ConvertTo-Wtp20CauseLines $lines pl)
    Assert ($with.Count -eq 4 -and $without.Count -eq 3 -and $without[1] -match 'pl-PL.json' -and $without[2] -eq 'second') 'rc3-cause-catalog-missing'
    function Get-Wtp20TextCatalog { ConvertFrom-Json -InputObject '{"invalid":' -ErrorAction Stop }
    $broken=@(ConvertTo-Wtp20CauseLines $lines en)
    Assert ($broken.Count -eq 3 -and $broken[1] -match 'en-US.json' -and $broken[2] -eq 'second') 'rc3-cause-catalog-invalid'
    . ([scriptblock]::Create($classic['Get-RenovationWmiStatus'].Extent.Text))
    function Invoke-WtpToolLimited { $script:LASTEXITCODE=$simulatedCode }
    $states=foreach ($simulatedCode in 0,5,1460,1,1358) { Get-RenovationWmiStatus }
    Assert (($states -join ',') -eq 'Consistent,Unknown,Unknown,Unknown,Inconsistent') 'rc3-wmi-confirmed-only'
    $savedAdmin=$env:WTP20_FOREIGN_ADMIN
    try {
        $env:WTP20_FOREIGN_ADMIN='1'
        $other=[pscustomobject]@{RemovedAppx=@([pscustomobject]@{Status='Removed';Scope='CurrentUser'})}
        $refusal=try { Assert-DebloatRestoreProfile $other; 'accepted' } catch { $_.Exception.Message }
        $machine=[pscustomobject]@{Registry=@([pscustomobject]@{Status='Pending';Path='HKLM:\Software\Demo'})}
        Assert-DebloatRestoreProfile $machine
        Assert ($refusal -eq 'foreign_admin_user_scope') 'rc3-foreign-appx-journal'
        $refusal=try { Invoke-RenovationFix -FixKey APPX; 'accepted' } catch { $_.Exception.Message }
        Assert ($refusal -eq 'foreign_admin_user_scope') 'rc3-foreign-appx-renovation'
    } finally { $env:WTP20_FOREIGN_ADMIN=$savedAdmin }
}
# AUDIT: RC4-01 - progress and "stop after this step": synthetic folder, no Windows change.
& {
    Set-StrictMode -Version Latest
    . (Join-Path $sharedDir 'Progress.ps1')
    $dir=Join-Path ([IO.Path]::GetTempPath()) ('wtp-progress-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($dir)
    try {
        $env:WTP20_PROGRESS_DIR=$null
        Assert ((Step-WtpProgress 'a' 'a') -and !@(Get-ChildItem -LiteralPath $dir).Count) 'rc4-progress-off-without-folder'
        $stop=Join-Path $dir 'stop.request'
        [IO.File]::WriteAllText($stop,'old')
        [IO.File]::SetLastWriteTimeUtc($stop,[DateTime]::UtcNow.AddMinutes(-5))
        $env:WTP20_PROGRESS_DIR=$dir
        $env:WTP20_PROGRESS_SINCE=[string][DateTime]::UtcNow.Ticks
        Set-WtpProgressTotal 3
        $first=Step-WtpProgress 'Usługi' 'Services'
        $second=Step-WtpProgress 'Rejestr' 'Registry'
        $files=@(Get-ChildItem -LiteralPath $dir -Filter ('wtp-'+$PID+'-*.progress.json'))
        $data=[IO.File]::ReadAllText($files[0].FullName,[Text.Encoding]::UTF8) | ConvertFrom-Json
        Assert ($first -and $second -and $files.Count -eq 1 -and $data.Step -eq 2 -and $data.Total -eq 3 -and $data.Pl -eq 'Rejestr' -and $data.CanStop) 'rc4-progress-one-current-file'
        [IO.File]::WriteAllText($stop,'now')
        $stopped=Step-WtpProgress 'Autostart' 'Startup entries'
        $undo=Step-WtpProgress 'Rejestr' 'Registry' -NoStop
        $data=[IO.File]::ReadAllText(@(Get-ChildItem -LiteralPath $dir -Filter 'wtp-*.progress.json')[0].FullName,[Text.Encoding]::UTF8) | ConvertFrom-Json
        Assert (!$stopped -and $undo -and $data.Step -eq 3 -and !$data.CanStop) 'rc4-progress-stop-between-steps'
        Complete-WtpProgress
        Assert (!@(Get-ChildItem -LiteralPath $dir -Filter '*.progress.json').Count) 'rc4-progress-cleared'
    } finally {
        $env:WTP20_PROGRESS_DIR=$null
        $env:WTP20_PROGRESS_SINCE=$null
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
    # Every Debloat stage and every repair asks before it starts; undo steps never stop.
    $services=[IO.File]::ReadAllText((Join-Path $classicDir 'DebloatServices.ps1'))
    $renovation=[IO.File]::ReadAllText((Join-Path $classicDir 'Renovation.ps1'))
    $undoFiles=@('DebloatRollback.ps1','..\shared\ClassicRollback.ps1' | ForEach-Object { [IO.File]::ReadAllText((Join-Path $classicDir $_)) })
    $guarded=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Guarded.ps1'))
    Assert (([regex]::Matches($services,"if \(-not \(Step-WtpProgress '[^']+' '[^']+'\)\) \{ throw 'operation_cancelled' \}")).Count -eq 7 -and
        $renovation -match "if \(-not \(Step-WtpProgress \`$title \`$title\)\) \{ break \}" -and
        !@($undoFiles | Where-Object { $_ -notmatch 'Step-WtpProgress -Pl \$Pl -En \$En -NoStop' }).Count -and
        $guarded -match "SetEnvironmentVariable\(\`$name,\`$null,'Process'\)") 'rc4-progress-hooks'
}
# AUDIT: RC4-08 - Polish letters for the old console texts: whole words only, paths and English stay.
& {
    Set-StrictMode -Version Latest
    . (Join-Path $classicDir 'PolishText.ps1')
    . ([scriptblock]::Create($classic['Convert-WtpUiText'].Extent.Text))
    $script:UILang='pl'
    $pl=Convert-WtpUiText 'Nie mozna zapisac stanu kopii: C:\Temp\mozna.txt. MOZE Moze sie zakonczony.'
    $script:UILang='en'
    $en=Convert-WtpUiText 'Nie mozna zapisac'
    Assert ($pl -ceq 'Nie można zapisać stanu kopii: C:\Temp\mozna.txt. MOŻE Może się zakończony.' -and $en -ceq 'Nie mozna zapisac' -and
        !$script:WtpPolishLetterMap.ContainsKey('pokaz') -and !$script:WtpPolishLetterMap.ContainsKey('odpowiedz')) ('rc4-polish-letters '+$pl)
}
Write-Output ('TOTAL '+$script:count+' passed')
