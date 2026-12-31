# Part of v20\shared: progress of a long change and a stop between two steps.
# AUDIT: RC4-01 (audit 9.5) - the classic engine reports "step n of m" for Debloat, Renovation and the
# undo runs; the window shows it in the status bar every second. "Stop after this step" in the window
# writes stop.request; the engine reads it only before the next step, so a step that started always
# ends and stays in its journal. Undo runs report their steps but never stop half-way (-NoStop).
# Without WTP20_PROGRESS_DIR (set by Guarded.ps1 for one guarded change) every function does nothing.

$script:WtpFinalPathSource = @'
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

function Get-WtpProgressState {
    $state = Get-Variable -Name WtpProgressState -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($state) { return $state }
    $dir = [Environment]::GetEnvironmentVariable('WTP20_PROGRESS_DIR', 'Process')
    if (-not $dir -or -not [IO.Directory]::Exists($dir)) { return $null }
    $since = [DateTime]::UtcNow
    $ticks = 0L
    if ([long]::TryParse([string][Environment]::GetEnvironmentVariable('WTP20_PROGRESS_SINCE', 'Process'), [ref]$ticks) -and $ticks -gt 0) {
        $since = [DateTime]::new($ticks, [DateTimeKind]::Utc)
    }
    $script:WtpProgressState = @{ Dir = $dir; Since = $since; Started = [DateTime]::UtcNow; Step = 0; Total = 0; File = $null; Stopped = $false; Broken = $false }
    return $script:WtpProgressState
}

function Set-WtpProgressTotal {
    param([int]$Total)
    $state = Get-WtpProgressState
    if ($state) { $state.Total = [Math]::Max(0, $Total) }
}

function Test-WtpStopRequested {
    # The window writes stop.request; only a request newer than the start of this change counts.
    $state = Get-WtpProgressState
    if (-not $state) { return $false }
    try {
        $file = New-Object IO.FileInfo (Join-Path $state.Dir 'stop.request')
        return ($file.Exists -and $file.LastWriteTimeUtc -ge $state.Since)
    } catch { return $false }
}

function Write-WtpProgressFile {
    # Same rule as Elevated.ps1 (AUDIT: N6): the file is created through one handle and the real path
    # of that handle is read back before anything is written, so a link cannot redirect the write.
    param([string]$Path, [string]$Text)
    if (-not ('Wtp20.FinalPath' -as [type])) { Add-Type -TypeDefinition $script:WtpFinalPathSource }
    $expected = [IO.Path]::GetFullPath($Path)
    $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
    $stream = [IO.File]::Open($expected, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    $written = $false
    try {
        $actual = [Wtp20.FinalPath]::Get($stream.SafeFileHandle)
        if ($actual -and $actual -ieq $expected) {
            $stream.Write($bytes, 0, $bytes.Length)
            $stream.Flush($true)
            $written = $true
        }
    } finally { $stream.Dispose() }
    if (-not $written) { throw 'unsafe_progress_path' }
}

function Step-WtpProgress {
    # Starts the next step and reports it. Returns $false when the user asked to stop before it:
    # the caller then does not start the step. -NoStop: an undo step, reported but never stopped.
    param([string]$Pl, [string]$En, [switch]$NoStop)
    $state = Get-WtpProgressState
    if (-not $state) { return $true }
    if (-not $NoStop -and (Test-WtpStopRequested)) {
        $state.Stopped = $true
        if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log ('Stopped by the user before step {0}: {1}' -f ($state.Step + 1), $En) -Level 'WARN' }
        return $false
    }
    $state.Step++
    if ($state.Total -gt 0 -and $state.Total -lt $state.Step) { $state.Total = $state.Step }
    if ($state.Broken) { return $true }
    # Progress is only a display: a failed write never stops the change itself.
    try {
        $now = [DateTime]::UtcNow
        $text = [pscustomobject]@{
            Schema = 'wtp20.progress/1'; Pid = $PID; Step = $state.Step; Total = $state.Total; Pl = $Pl; En = $En
            CanStop = (-not $NoStop); StartedUtc = $state.Started.ToString('o'); UpdatedUtc = $now.ToString('o')
        } | ConvertTo-Json -Compress
        $path = Join-Path $state.Dir ('wtp-{0}-{1}.progress.json' -f $PID, [guid]::NewGuid().ToString('N'))
        Write-WtpProgressFile -Path $path -Text $text
        $previous = $state.File
        $state.File = $path
        if ($previous) { try { [IO.File]::Delete($previous) } catch { $null = $_ } }
    } catch { $state.Broken = $true }
    return $true
}

function Complete-WtpProgress {
    $state = Get-Variable -Name WtpProgressState -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($state -and $state.File) { try { [IO.File]::Delete($state.File) } catch { $null = $_ } }
    $script:WtpProgressState = $null
}
