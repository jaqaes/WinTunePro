# Part of v20\classic: trusted host and paths, the logon task.
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\core.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function Test-WtpTrustedPowerShellHost {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$ExpectedFileName)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    try {
        $resolved = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
        if ([IO.Path]::GetFileName($resolved) -ine $ExpectedFileName) { return $false }
        $signature = Get-AuthenticodeSignature -LiteralPath $resolved -ErrorAction Stop
        if ($signature.Status -ne [System.Management.Automation.SignatureStatus]::Valid) { return $false }
        $subject = [string]$signature.SignerCertificate.Subject
        return ($subject -match '(?i)CN=Microsoft (Corporation|Windows)(,|$)')
    } catch {
        return $false
    }
}

function Get-WtpScheduledRuntimePath {
    # The PS5 package always persists its canonical Windows PowerShell 5.1 host.
    # Never resolve an elevated scheduled-task executable through PATH.
    $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-WtpTrustedPowerShellHost -Path $windowsPowerShell -ExpectedFileName 'powershell.exe') { return $windowsPowerShell }
    return $null
}

function Register-WtpLogonTask {
    <#
        Shared logon-task registrar. Uses the ScheduledTasks module so the
        executable path and its arguments are stored SEPARATELY - a space in the
        install path (e.g. "v18.0 test") can no longer split a single schtasks
        /tr string into "Invalid argument". It also avoids native stderr, which
        throws under the global ErrorActionPreference=Stop on PowerShell 5.1.
    #>
    param(
        [Parameter(Mandatory)][string]$TaskName,
        [Parameter(Mandatory)][string]$Executable,
        [Parameter(Mandatory)][string]$Arguments
    )
    if ($DryRun) { Write-Host ('[DRYRUN] Scheduled task unchanged: ' + $TaskName); return $false }
    $null = Assert-WtpTrustedScheduledAction -Executable $Executable -Arguments $Arguments
    if (-not (Get-Command Register-ScheduledTask -ErrorAction SilentlyContinue)) { return $false }
    try {
        $action = New-ScheduledTaskAction -Execute $Executable -Argument $Arguments
        $trigger = New-ScheduledTaskTrigger -AtLogOn
        $principal = New-ScheduledTaskPrincipal -UserId ([System.Security.Principal.WindowsIdentity]::GetCurrent().Name) -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
        return $true
    } catch {
        return $false
    }
}

function Unregister-WtpLogonTask {
    # Returns $true when the task is absent afterwards (removed, or never existed).
    param([Parameter(Mandatory)][string]$TaskName)
    if ($DryRun) { Write-Host ('[DRYRUN] Scheduled task not removed: ' + $TaskName); return $false }
    if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { return $false }
    try {
        $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        if (-not $existing) { return $true }
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

function Test-WtpLogonTaskExists {
    param([Parameter(Mandatory)][string]$TaskName)
    if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { return $false }
    try { return ($null -ne (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)) }
    catch { return $false }
}

# Recovery input is privileged data. Never migrate Desktop manifests automatically.
function Get-WtpLegacyStateRoot {
    $common = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
    if ([string]::IsNullOrWhiteSpace($common)) { throw 'CommonApplicationData is unavailable.' }
    return Join-Path $common 'WinTunePro-State-v18\Legacy'
}

function Assert-WtpLegacyTrustedItem {
    param([Parameter(Mandatory)][string]$Path, [switch]$Recurse)
    $root = [IO.Path]::GetFullPath((Get-WtpLegacyStateRoot)).TrimEnd('\')
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($full -ne $root -and -not $full.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Untrusted legacy recovery location: $full. Desktop sessions require manual recovery."
    }
    $trustedSids = @('S-1-5-18','S-1-5-32-544')
    $writeMask = [Security.AccessControl.FileSystemRights]::Write -bor
        [Security.AccessControl.FileSystemRights]::Delete -bor
        [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor
        [Security.AccessControl.FileSystemRights]::ChangePermissions -bor
        [Security.AccessControl.FileSystemRights]::TakeOwnership
    # Check all ancestors as well: a protected child in a writable parent can be replaced.
    $items = New-Object System.Collections.Generic.List[string]
    $cursor = $full
    $base = Split-Path -Parent $root
    while ($cursor.Length -ge $base.Length) {
        [void]$items.Add($cursor)
        if ($cursor -eq $base) { break }
        $cursor = Split-Path -Parent $cursor
    }
    for ($index=0; $index -lt $items.Count; $index++) {
        $itemPath = $items[$index]
        $item = Get-Item -LiteralPath $itemPath -Force -ErrorAction Stop
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Recovery path contains a reparse point: $itemPath" }
        $acl = Get-Acl -LiteralPath $itemPath -ErrorAction Stop
        if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trustedSids) { throw "Untrusted recovery owner: $itemPath" }
        foreach ($rule in @($acl.Access)) {
            if ($rule.AccessControlType -eq [Security.AccessControl.AccessControlType]::Allow -and
                ($rule.FileSystemRights -band $writeMask) -ne 0 -and
                $rule.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value -notin $trustedSids) {
                throw "Recovery data is writable by a non-administrator: $itemPath"
            }
        }
        # Enumerate one level only after checking the directory. Do not follow junctions.
        if ($Recurse -and $item.PSIsContainer -and ($itemPath -eq $full -or $itemPath.StartsWith($full + '\', [StringComparison]::OrdinalIgnoreCase))) {
            foreach ($child in @(Get-ChildItem -LiteralPath $itemPath -Force -ErrorAction Stop)) { [void]$items.Add($child.FullName) }
        }
    }
}

function Assert-WtpLegacyBackupPath {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$SessionPath)
    $full = [IO.Path]::GetFullPath($Path)
    $prefix = [IO.Path]::GetFullPath($SessionPath).TrimEnd('\') + '\'
    if (-not $full.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) { throw "Backup escapes the original session: $Path" }
    Assert-WtpLegacyTrustedItem -Path $full
}
