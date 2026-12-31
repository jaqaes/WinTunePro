# AUDIT: MIG-03 - one test entry point for v20. Every step of the single-stack rewrite has to pass
# it: the PowerShell 5.1 parser on every script in the package, the package hashes, the engine
# tests, the journal compatibility tests and the migration test, each in a fresh process on
# Windows PowerShell 5.1 and (engine and compatibility tests) on PowerShell 7 when installed.
# AUDIT: MIG-10 - the v19 test runner left with Components. Nothing here needs
# administrator rights; the VM tools (Test-PowerLab.ps1, Test-RollbackState.ps1) are not run.
#   powershell -ExecutionPolicy Bypass -File v20\Run-Tests.ps1 [-OutputDirectory <new folder>] [-SkipPowerShell7]
[CmdletBinding()]
param([string]$OutputDirectory='',[switch]$SkipPowerShell7)
$ErrorActionPreference='Stop'
$v20=$PSScriptRoot
$root=Split-Path -Parent $v20
if (!$OutputDirectory) { $OutputDirectory=Join-Path ([IO.Path]::GetTempPath()) ('WinTunePro-tests-'+[guid]::NewGuid().ToString('N')) }
$OutputDirectory=[IO.Path]::GetFullPath($OutputDirectory)
if ([IO.Directory]::Exists($OutputDirectory) -and @(Get-ChildItem -LiteralPath $OutputDirectory -Force).Count) { throw 'Use a new or empty output directory.' }
[void][IO.Directory]::CreateDirectory($OutputDirectory)

$windows=if ($env:SystemRoot) { $env:SystemRoot } else { [Environment]::GetFolderPath('Windows') }
$ps51=Join-Path $windows 'System32\WindowsPowerShell\v1.0\powershell.exe'
$sysnative=Join-Path $windows 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'
if ([Environment]::Is64BitOperatingSystem -and ![Environment]::Is64BitProcess -and [IO.File]::Exists($sysnative)) { $ps51=$sysnative }
$ps7=$null
if (!$SkipPowerShell7) {
    $found=Get-Command pwsh.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($found) { $ps7=$found.Source }
}

$results=New-Object Collections.Generic.List[object]
function Invoke-Suite([string]$Name,[string]$Runtime,[string[]]$Arguments,[string]$Expect) {
    $log=Join-Path $OutputDirectory ($Name+'.log')
    $started=[DateTime]::UtcNow
    $old=$ErrorActionPreference
    try {
        $ErrorActionPreference='Continue'
        & $Runtime -NoProfile -NonInteractive -ExecutionPolicy Bypass @Arguments *> $log
        $code=$LASTEXITCODE
    } finally { $ErrorActionPreference=$old }
    $text=if ([IO.File]::Exists($log)) { [IO.File]::ReadAllText($log) } else { '' }
    $ok=($code -eq 0 -and (!$Expect -or $text -match $Expect))
    $summary=@([regex]::Matches($text,'(?m)^(TOTAL .*|PASS parser.*|PARSER .*|MIGRATION-TEST-OK|PACKAGE-OK)\s*$') | ForEach-Object { $_.Groups[1].Value }) -join '; '
    $results.Add([pscustomobject]@{Suite=$Name;ExitCode=$code;Passed=$ok;Seconds=[int]([DateTime]::UtcNow-$started).TotalSeconds;Summary=$summary;Log=$log})
    Write-Host ($(if ($ok) { 'PASS ' } else { 'FAIL ' })+$Name+$(if ($summary) { ' - '+$summary } else { '' }))
}

# 1. Parser: Windows PowerShell 5.1 must parse every script, also the ones only PowerShell 7 runs.
$parserScript=@'
param($Root)
$files=@(Get-ChildItem -LiteralPath $Root -Recurse -File | Where-Object { $_.Extension -in @('.ps1','.psm1','.psd1') })
$bad=@(foreach ($f in $files) {
    $t=$null;$e=$null
    [void][Management.Automation.Language.Parser]::ParseFile($f.FullName,[ref]$t,[ref]$e)
    foreach ($x in $e) { $f.FullName.Substring($Root.Length+1)+':'+$x.Extent.StartLineNumber+': '+$x.Message }
})
$bad | ForEach-Object { Write-Output $_ }
Write-Output ('PARSER '+$files.Count+' files, '+$bad.Count+' errors, PowerShell '+$PSVersionTable.PSVersion)
if ($bad.Count) { exit 1 }
'@
$parserPath=Join-Path $OutputDirectory 'parse-all.ps1'
[IO.File]::WriteAllText($parserPath,$parserScript,(New-Object Text.UTF8Encoding($true)))
Invoke-Suite 'parser-ps51' $ps51 @('-File',$parserPath,'-Root',$root) 'PARSER \d+ files, 0 errors'

# 2. Package hashes, exactly as the launcher checks them.
$packageCheck=". '"+($v20.Replace("'","''"))+"\Verify-Package.ps1'; Assert-Wtp20Package; 'PACKAGE-OK'"
Invoke-Suite 'package-ps51' $ps51 @('-Command',$packageCheck) 'PACKAGE-OK'

# 3. Engine and compatibility tests on both runtimes.
foreach ($runtime in @(@{Name='ps51';Path=$ps51},@{Name='ps7';Path=$ps7})) {
    if (!$runtime.Path) { continue }
    Invoke-Suite ('ultimate-'+$runtime.Name) $runtime.Path @('-File',(Join-Path $v20 'Test-Ultimate.ps1')) 'ULTIMATE-OK'
    Invoke-Suite ('engine-'+$runtime.Name) $runtime.Path @('-File',(Join-Path $v20 'Test-Engine.ps1')) 'TOTAL \d+ passed'
    Invoke-Suite ('compat-'+$runtime.Name) $runtime.Path @('-File',(Join-Path $v20 'Test-Compat.ps1')) 'TOTAL 11 passed'
    # AUDIT: MIG-06 MIG-09 - the classic runner: structure, v20 paths, automation runtime, read-only operations.
    Invoke-Suite ('classic-'+$runtime.Name) $runtime.Path @('-File',(Join-Path $v20 'Test-Classic.ps1')) 'TOTAL \d+ passed'
}

# 4. Migration test (profile preview, specification, backup round trip, game preset round trip).
Invoke-Suite 'migration-ps51' $ps51 @('-File',(Join-Path $v20 'Test-Migration.ps1'),'-OutputPath',(Join-Path $OutputDirectory 'migration')) 'MIGRATION-TEST-OK'

$results | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $OutputDirectory 'results.json') -Encoding UTF8
$failed=@($results | Where-Object { !$_.Passed })
Write-Host ('Logs: '+$OutputDirectory)
if ($failed.Count) { Write-Host ('RUN-TESTS-FAILED: '+(($failed | ForEach-Object Suite) -join ', ')); exit 1 }
Write-Host ('RUN-TESTS-OK '+$results.Count+' suites')
exit 0
