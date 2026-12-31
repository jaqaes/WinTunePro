
param(
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{32}$')][string]$Run,
    [Parameter(Mandatory=$true)][ValidatePattern('^S-[0-9]+(?:-[0-9]+)+$')][string]$Owner,
    [Parameter(Mandatory=$true)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$RequestHash
)
$ErrorActionPreference='Stop'
function Test-Wtp20ElevatedChain([string]$Path) {
    # True when no existing part of the path is a reparse point (junction or link).
    $probe=[IO.Path]::GetFullPath($Path)
    while ($probe -and !(Test-Path -LiteralPath $probe)) { $probe=[IO.Path]::GetDirectoryName($probe) }
    if (!$probe) { return $false }
    for ($item=Get-Item -LiteralPath $probe -Force; $item; $item=$(if ($item -is [IO.FileInfo]) { $item.Directory } else { $item.Parent })) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
    }
    return $true
}
function Write-Wtp20ElevatedReply([string]$Path,$Value) {
    # AUDIT: N6 - the folder check and the write were two steps; a standard account could swap the
    # folder for a junction in between. The reply is now created through one handle and the real
    # path of that handle is read back before anything is written: a redirected file is removed
    # again and nothing lands outside the checked folder.
    if (!('Wtp20.FinalPath' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace Wtp20 {
    public static class FinalPath {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern uint GetFinalPathNameByHandleW(SafeFileHandle handle, StringBuilder path, uint size, uint flags);
        public static string Get(SafeFileHandle handle) {
            StringBuilder buffer = new StringBuilder(1024);
            uint length = GetFinalPathNameByHandleW(handle, buffer, (uint)buffer.Capacity, 0);
            if (length == 0 || length >= buffer.Capacity) { return null; }
            string text = buffer.ToString();
            if (text.StartsWith(@"\\?\UNC\")) { return @"\\" + text.Substring(8); }
            if (text.StartsWith(@"\\?\")) { return text.Substring(4); }
            return text;
        }
    }
}
'@
    }
    $expected=[IO.Path]::GetFullPath($Path)
    $bytes=[Text.Encoding]::UTF8.GetBytes(($Value | ConvertTo-Json -Depth 30))
    $mode=[IO.FileMode]::CreateNew
    $stream=[IO.File]::Open($expected,$mode,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    $actual=$null
    try {
        $actual=[Wtp20.FinalPath]::Get($stream.SafeFileHandle)
        if ($actual -and $actual -ieq $expected) {
            $stream.SetLength(0)
            $stream.Write($bytes,0,$bytes.Length)
            $stream.Flush($true)
            return
        }
    } finally { $stream.Dispose() }
    throw 'unsafe_reply_path'
}
# AUDIT: P0-09 Z-05 D-08 - on a standard account Windows asks for another administrator's
# password, so this process runs under that administrator's SID. Membership in Administrators
# is what the change needs. The exchange files and WinTunePro state stay with the person at the
# desk; Guarded.ps1 refuses operations that would change the administrator's own HKCU, Startup
# folder, Appx packages or scheduled-task principal instead of the desk user's.
foreach ($name in @('WTP20_FOREIGN_ADMIN','WTP20_OWNER_SID','WTP20_OWNER_LOCALAPPDATA')) { [Environment]::SetEnvironmentVariable($name,$null,'Process') }
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
if (!([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { exit 73 }
if ($identity.User.Value -ne $Owner) {
    if (!([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { exit 73 }
    # The owner must be the account that runs the desktop in this Windows session.
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    try {
        $owners=@(Get-CimInstance Win32_Process -Filter ("Name='explorer.exe' AND SessionId="+$session) -OperationTimeoutSec 5 -ErrorAction Stop |
            ForEach-Object {
                $sid=Invoke-CimMethod -OperationTimeoutSec 30 -InputObject $_ -MethodName GetOwnerSid -ErrorAction Stop
                if ($sid.ReturnValue -eq 0 -and $sid.Sid) { [string]$sid.Sid }
            } | Select-Object -Unique)
    } catch { exit 73 }
    if ($owners.Count -ne 1 -or $owners[0] -ne $Owner) { exit 73 }
    $row=Get-ItemProperty -LiteralPath ('Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\'+$Owner) -ErrorAction SilentlyContinue
    $profilePath=if ($row -and $row.PSObject.Properties['ProfileImagePath']) { [Environment]::ExpandEnvironmentVariables([string]$row.ProfileImagePath) } else { '' }
    if (!$profilePath -or ![IO.Directory]::Exists($profilePath)) { exit 73 }
    $local=Join-Path $profilePath 'AppData\Local'
    # An administrator writes into a folder the desk user controls: no link may redirect it.
    if (!(Test-Wtp20ElevatedChain (Join-Path $local 'WinTunePro\v20-preview\elevation'))) { exit 74 }
    [Environment]::SetEnvironmentVariable('WTP20_FOREIGN_ADMIN','1','Process')
    [Environment]::SetEnvironmentVariable('WTP20_OWNER_SID',$Owner,'Process')
    [Environment]::SetEnvironmentVariable('WTP20_OWNER_LOCALAPPDATA',$local,'Process')
} else {
    $local=[Environment]::GetFolderPath('LocalApplicationData')
}
$base=Join-Path $local 'WinTunePro\v20-preview\elevation'
$request=Join-Path $base "$Run.request.json"
$reply=Join-Path $base "$Run.reply.json"
. (Join-Path $PSScriptRoot 'Verify-Package.ps1')
Assert-Wtp20Package
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -Force
$response=try {
    if (![IO.File]::Exists($request) -or !(Test-Wtp20ElevatedChain $request)) { throw 'unsafe_request_path' }
    $bytes=[IO.File]::ReadAllBytes($request)
    if ($bytes.Length -gt 262144) { throw 'invalid_request' }
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $hash=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') } finally { $sha.Dispose() }
    if ($hash -ine $RequestHash) { throw 'request_changed' }
    $payload=[Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff) | ConvertFrom-Json
    $result=Invoke-Wtp20GuardedOperation -Operation $payload.Operation -Argument $payload.Argument -PowerLab:([bool]$payload.Lab) -HostConsent:([bool]$payload.Allowed) -Consent:([bool]$payload.Consent) -Local -VerifiedOwner $Owner
    @{Ok=$true;Result=$result}
} catch { @{Ok=$false;Error=$_.Exception.Message} }
# AUDIT: P0-09 - the reply is written only while no part of its folder is a link.
if (!(Test-Wtp20ElevatedChain $base)) { exit 74 }
try { Write-Wtp20ElevatedReply $reply $response }
catch {
    exit 74
}
if (!$response.Ok) { exit 1 }
