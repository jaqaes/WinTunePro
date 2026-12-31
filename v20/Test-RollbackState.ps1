# AUDIT: BETA-02 - VM rollback check (beta 10 list, tasks 2 and 3; ACC-04 ACC-05). Read-only:
# it saves the service start types, the active power plan and an export of HKLM\SOFTWARE, then
# compares a "before" and an "after" folder. It changes nothing in Windows.
#   powershell -ExecutionPolicy Bypass -File Test-RollbackState.ps1 -Phase Before -Folder C:\wtp-test
#   (apply profile, Hardening and Debloat; restart; undo everything; restart)
#   powershell -ExecutionPolicy Bypass -File Test-RollbackState.ps1 -Phase After -Folder C:\wtp-test
#   powershell -ExecutionPolicy Bypass -File Test-RollbackState.ps1 -Phase Compare -Folder C:\wtp-test
# Exit code of Compare: 0 = all identical, 1 = drift, 2 = missing or invalid evidence.
# AUDIT: U15-CHECK
param(
    [Parameter(Mandatory=$true)][ValidateSet('Before','After','Compare')][string]$Phase,
    [Parameter(Mandatory=$true)][string]$Folder
)
$ErrorActionPreference='Stop'

# AUDIT: A10 - freeze the test plan before applying changes.
function Save-WtpTargets($Name) {
    $file=Join-Path $Folder 'targets.json'
    if ($Name -eq 'before') {
        $targets=@(Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $Folder 'plan.json') | ConvertFrom-Json -ErrorAction Stop)
        if (!$targets.Count) { throw 'Empty plan' }
        $targets+=@([pscustomobject]@{Path='HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power';Name='HiberbootEnabled'})
        $targets | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $file -Encoding UTF8
    }
    $owner=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $rows=foreach ($t in @(Get-Content $file -Raw -Encoding UTF8 | ConvertFrom-Json)) {
        if ($t.Path -notmatch '^HK(CU|LM):\\(.+)$' -or !$t.Name) { throw 'Invalid plan target' }
        $root=if ($Matches[1] -eq 'CU') { [Microsoft.Win32.Registry]::CurrentUser } else { [Microsoft.Win32.Registry]::LocalMachine }
        $key=$root.OpenSubKey($Matches[2])
        try {
            $exists=$key -and $key.GetValueNames() -contains $t.Name
            [ordered]@{Owner=$owner;Path=$t.Path;Name=$t.Name;Exists=$exists
                Type=$(if ($exists) { [string]$key.GetValueKind($t.Name) })
                Value=$(if ($exists) { Write-Output -NoEnumerate ($key.GetValue($t.Name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)) })}
        } finally { if ($key) { $key.Dispose() } }
    }
    if (!@($rows).Count) { throw 'Missing targets' }
    $rows | ForEach-Object { ConvertTo-Json -InputObject $_ -Compress -Depth 6 } | Set-Content -LiteralPath (Join-Path $Folder ($Name+'-targets.jsonl')) -Encoding UTF8
}

function Save-WtpState([string]$Name) {
    [void][IO.Directory]::CreateDirectory($Folder)
    Save-WtpTargets $Name
    $csv=Join-Path $Folder ($Name+'.csv')
    $reg=Join-Path $Folder ($Name+'.reg')
    Get-Service | Sort-Object Name | Select-Object Name,StartType | Export-Csv -LiteralPath $csv -NoTypeInformation -Encoding UTF8
    $power=Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
    $start=New-Object Diagnostics.ProcessStartInfo
    $start.FileName=$power; $start.Arguments='/getactivescheme'; $start.UseShellExecute=$false
    $start.CreateNoWindow=$true; $start.RedirectStandardOutput=$true
    $process=[Diagnostics.Process]::Start($start)
    try {
        $text=$process.StandardOutput.ReadToEndAsync()
        if (!$process.WaitForExit(60000)) { try { $process.Kill() } catch { $null=$_ }; $plan='powercfg-timeout' }
        else { $plan=[regex]::Match($text.Result,'[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}').Value.ToLowerInvariant() }
    } finally { $process.Dispose() }
    [IO.File]::WriteAllText((Join-Path $Folder ($Name+'-power.txt')),$plan)
    $regExe=Join-Path ([Environment]::SystemDirectory) 'reg.exe'
    & $regExe export 'HKLM\SOFTWARE' $reg /y | Out-Null
    if ($LASTEXITCODE -ne 0 -or $plan -notmatch '^[a-f0-9-]{36}$') { throw 'Incomplete snapshot' }
    Write-Output ('Saved: '+$csv)
    Write-Output ('Saved: '+$reg)
    Write-Output ('Active power plan: '+$plan)
}

function Compare-WtpRegistry([string]$Before,[string]$After,[string]$Report) {
    if (-not ('WtpRegDiff' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO; using System.Text;
public static class WtpRegDiff {
    static IEnumerable<string> Entries(string path) {
        string key = ""; var sb = new StringBuilder();
        using (var r = new StreamReader(path, true)) {
            string line;
            while ((line = r.ReadLine()) != null) {
                if (sb.Length == 0 && line.StartsWith("[")) { key = line; continue; }
                sb.Append(line.TrimStart());
                if (line.EndsWith("\\")) { sb.Length--; continue; }
                if (sb.Length > 0) yield return key + " " + sb.ToString();
                sb.Clear();
            }
        }
    }
    static ulong Hash(string s) { ulong h = 14695981039346656037UL; foreach (char c in s) { h ^= c; h *= 1099511628211UL; } return h; }
    public static int[] Run(string before, string after, string report) {
        var b = new HashSet<ulong>(); foreach (var e in Entries(before)) b.Add(Hash(e));
        var a = new HashSet<ulong>(); int added = 0, removed = 0;
        using (var w = new StreamWriter(report, false, new UTF8Encoding(true))) {
            foreach (var e in Entries(after)) { var h = Hash(e); a.Add(h); if (!b.Contains(h)) { added++; w.WriteLine("+ " + e); } }
            foreach (var e in Entries(before)) { if (!a.Contains(Hash(e))) { removed++; w.WriteLine("- " + e); } }
        }
        return new[] { added, removed };
    }
}
'@
    }
    [WtpRegDiff]::Run($Before,$After,$Report)
}

if ($Phase -ne 'Compare') { Save-WtpState $Phase.ToLowerInvariant(); exit 0 }

$need=@('before.csv','after.csv','before.reg','after.reg','before-power.txt','after-power.txt') | ForEach-Object { Join-Path $Folder $_ }
$missing=@($need | Where-Object { -not [IO.File]::Exists($_) })
if ($missing.Count -or @($need | Where-Object { (Get-Item -LiteralPath $_).Length -eq 0 }).Count) { Write-Output ('Missing: '+($missing -join ', ')); exit 2 }
try {
    $snap=@{}
    foreach ($phaseName in 'before','after') {
        $snap[$phaseName]=@(Get-Content -LiteralPath (Join-Path $Folder ($phaseName+'-targets.jsonl')) -Encoding UTF8)
        if (!$snap[$phaseName].Count) { exit 2 }
        foreach ($line in $snap[$phaseName]) {
            $r=$line | ConvertFrom-Json -ErrorAction Stop
            if (!$r.Path -or !$r.Name -or !$r.Owner -or $r.Exists -isnot [bool] -or ($r.Exists -and (!$r.Type -or $null -eq $r.Value))) { exit 2 }
        }
    }
    $diff=@(Compare-Object $snap.before $snap.after -CaseSensitive)
    @($diff | ForEach-Object { $_.SideIndicator+' '+$_.InputObject }) -join [Environment]::NewLine | Set-Content -LiteralPath (Join-Path $Folder 'diff-targets.txt') -Encoding UTF8
    Write-Output ('PLAN: '+$diff.Count+' differing rows')
} catch { exit 2 }
$services=@(Compare-Object (Import-Csv -LiteralPath $need[0]) (Import-Csv -LiteralPath $need[1]) -Property Name,StartType)
$servicesReport=Join-Path $Folder 'diff-services.txt'
$services | Sort-Object Name,SideIndicator | Format-Table -AutoSize | Out-String -Width 200 | Set-Content -LiteralPath $servicesReport -Encoding UTF8
$powerBefore=[IO.File]::ReadAllText((Join-Path $Folder 'before-power.txt'))
$powerAfter=[IO.File]::ReadAllText((Join-Path $Folder 'after-power.txt'))
$powerBefore=$powerBefore.Trim()
$powerAfter=$powerAfter.Trim()
foreach ($value in @($powerBefore,$powerAfter)) { if ($value -notmatch '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$') { exit 2 } }
foreach ($file in $need[2..3]) { if ((Get-Content -LiteralPath $file -TotalCount 1) -notmatch '^Windows Registry Editor Version 5.00') { exit 2 } }
$registryReport=Join-Path $Folder 'diff-registry.txt'
$counts=Compare-WtpRegistry $need[2] $need[3] $registryReport
Write-Output ('SERVICES: '+$(if ($services.Count) { [string]$services.Count+' difference(s), see '+$servicesReport } else { 'identical (Compare-Object returned nothing)' }))
Write-Output ('POWER PLAN: '+$(if ($powerBefore -eq $powerAfter) { 'identical '+$powerAfter } else { 'before '+$powerBefore+', after '+$powerAfter }))
Write-Output ('HKLM\SOFTWARE: +{0} / -{1} value line(s), see {2}' -f $counts[0],$counts[1],$registryReport)
Write-Output 'Windows itself changes some registry values (Defender, Update, telemetry timestamps). Review the registry list for keys that WinTunePro changed.'
exit $(if ($diff.Count -or $services.Count -or $powerBefore -ne $powerAfter -or $counts[0] -or $counts[1]) { 1 } else { 0 })
