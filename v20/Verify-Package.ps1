function Get-Wtp20ReleaseVersion {
    # AUDIT: P1-01c - one version source for the window, reports and the Engineering Center.
    param([switch]$Label)
    $path=Join-Path $PSScriptRoot 'version.json'
    try {
        $info=Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ($Label) { return [string]$info.Label }
        return [string]$info.Version
    } catch { if ($Label) { return '20' }; return '20.0.0' }
}

function Get-Wtp20WindowsPowerShellPath {
    # AUDIT: Z-02 - a 32-bit host sees SysWOW64 through System32; Sysnative
    # reaches the native 64-bit Windows PowerShell on a 64-bit Windows.
    $windows=$env:SystemRoot
    if (!$windows) { $windows=[Environment]::GetFolderPath('Windows') }
    $native=Join-Path $windows 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'
    if ([Environment]::Is64BitOperatingSystem -and ![Environment]::Is64BitProcess -and [IO.File]::Exists($native)) { return $native }
    return (Join-Path $windows 'System32\WindowsPowerShell\v1.0\powershell.exe')
}

function Test-Wtp20LinkPoint([string]$Path) {
    # AUDIT: S11 - a reparse point counts as a link only when it redirects to another name: symbolic
    # links, junctions, mount points (the name-surrogate bit 0x20000000 of the reparse tag). OneDrive
    # placeholders (Files On-Demand) are reparse points with a cloud tag and point nowhere else, so a
    # package, a backup or an import in a OneDrive folder is not refused. The tag is read only for a
    # path that has the ReparsePoint attribute; when it cannot be read the path counts as a link.
    try { $attributes=[IO.File]::GetAttributes($Path) } catch { return $false }
    if (!($attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    try {
        if (!('Wtp20.ReparseTag' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace Wtp20 {
    public static class ReparseTag {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct FindData {
            public uint Attributes; public uint CreatedLow; public uint CreatedHigh; public uint AccessedLow;
            public uint AccessedHigh; public uint WrittenLow; public uint WrittenHigh;
            public uint SizeHigh; public uint SizeLow; public uint Reserved0; public uint Reserved1;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string ShortName;
        }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr FindFirstFileW(string name, out FindData data);
        [DllImport("kernel32.dll")]
        static extern bool FindClose(IntPtr handle);
        public static uint Get(string path) {
            FindData data;
            IntPtr handle = FindFirstFileW(path.TrimEnd('\\'), out data);
            if (handle == new IntPtr(-1)) { return 0; }
            FindClose(handle);
            return (data.Attributes & 0x400) != 0 ? data.Reserved0 : 0;
        }
    }
}
'@
        }
        $tag=[Wtp20.ReparseTag]::Get($Path)
        if ($tag -eq 0) { return $true }
        return (($tag -band 0x20000000) -ne 0)
    } catch { return $true }
}

function Test-Wtp20RuntimeEntry([string]$Relative) {
    # AUDIT: S4 - what runs: everything under v20 and the launchers. README, TESTING, docs and
    # .github stay listed with their hashes for the release checks, but a changed document no longer
    # stops the program from starting.
    $name=$Relative.Replace('/','\')
    if ($name.StartsWith('v20\',[StringComparison]::OrdinalIgnoreCase)) { return $true }
    return ([IO.Path]::GetExtension($name) -in @('.bat','.cmd','.ps1','.psm1','.psd1','.vbs','.exe','.dll'))
}

function Get-Wtp20PackageStamp([string]$Path,[switch]$Folder) {
    # Size, write time and attributes; a link (reparse point) changes the attributes.
    if ($Folder) {
        $folderInfo=New-Object IO.DirectoryInfo $Path
        if (!$folderInfo.Exists) { return '' }
        return ('dir|'+[string][int]$folderInfo.Attributes)
    }
    $info=New-Object IO.FileInfo $Path
    if (!$info.Exists) { return '' }
    return ([string]$info.Length+'|'+[string]$info.LastWriteTimeUtc.Ticks+'|'+[string][int]$info.Attributes)
}

function Get-Wtp20PackageRuntimeFiles([string]$Root) {
    # AUDIT: MIG-04 - module folders under v20 (engine and the ones that follow) count as runtime
    # files too; an unlisted file anywhere there stops the start.
    # AUDIT: MIG-10 - every file under v20 is a runtime file (the Components exception is gone).
    return @(Get-ChildItem -LiteralPath (Join-Path $Root 'v20') -File -Force -Recurse)
}

function Assert-Wtp20Package {
    param([switch]$EngineOnly)
    $root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')).TrimEnd('\')
    # AUDIT: D-20 - the files are hashed once per process. Every later Engine import (each worker
    # runspace) compares only size, write time and attributes with the state that was hashed; any
    # difference, a missing file or an unlisted file means the full SHA-256 check again.
    $cacheKey='WinTunePro20.PackageCheck|'+$root.ToLowerInvariant()+'|'+$(if ($EngineOnly) { 'engine' } else { 'full' })
    $cached=[AppDomain]::CurrentDomain.GetData($cacheKey)
    if ($cached -is [Collections.Generic.Dictionary[string,string]]) {
        $same=$true
        foreach ($pair in $cached.GetEnumerator()) {
            $isFolder=$pair.Value.StartsWith('dir|')
            if ((Get-Wtp20PackageStamp -Path (Join-Path $root $pair.Key) -Folder:$isFolder) -ne $pair.Value) { $same=$false; break }
        }
        if ($same) {
            foreach ($file in @(Get-Wtp20PackageRuntimeFiles $root)) {
                if (!$cached.ContainsKey($file.FullName.Substring($root.Length+1))) { $same=$false; break }
            }
        }
        if ($same) { return }
    }
    $stamps=New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    $stamps['SHA256.json']=Get-Wtp20PackageStamp -Path (Join-Path $root 'SHA256.json')
    $manifest=Get-Content -LiteralPath (Join-Path $root 'SHA256.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    $entries=$manifest.PSObject.Properties
    $seen=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $sha=[Security.Cryptography.SHA256]::Create()
    $directories=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    try {
        foreach ($entry in $entries) {
            $relative=$entry.Name.Replace('/','\')
            if ($EngineOnly -and !$relative.StartsWith('v20\',[StringComparison]::OrdinalIgnoreCase)) { continue }
            if ([IO.Path]::IsPathRooted($relative) -or $relative -match '(^|\\)\.\.?(\\|$)|:' -or
                [string]$entry.Value -notmatch '^[A-Fa-f0-9]{64}$' -or !$seen.Add($relative)) {
                throw 'Invalid package checksum manifest.'
            }
            $path=[IO.Path]::GetFullPath((Join-Path $root $relative))
            if (!$path.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid package path.' }
            if (!(Test-Wtp20RuntimeEntry $relative)) { continue }
            if (Test-Wtp20LinkPoint $path) { throw "Invalid linked package file: $relative" }
            for ($folder=[IO.Path]::GetDirectoryName($path); $folder -ine $root -and $directories.Add($folder); $folder=[IO.Path]::GetDirectoryName($folder)) {
                if (Test-Wtp20LinkPoint $folder) { throw "Invalid linked package folder: $folder" }
                $stamps[$folder.Substring($root.Length+1)]=Get-Wtp20PackageStamp -Path $folder -Folder
            }
            $stamps[$relative]=Get-Wtp20PackageStamp -Path $path
            $stream=[IO.File]::OpenRead($path)
            try { $actual=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') }
            finally { $stream.Dispose() }
            if ($actual -ine $entry.Value) { throw "SHA-256 mismatch: $relative. Extract a fresh copy of WinTunePro." }
        }
        foreach ($file in @(Get-Wtp20PackageRuntimeFiles $root)) {
            $relative=$file.FullName.Substring($root.Length+1)
            if (!$seen.Contains($relative)) { throw "Unlisted runtime file: $relative" }
        }
    } finally { $sha.Dispose() }
    [AppDomain]::CurrentDomain.SetData($cacheKey,$stamps)
}
