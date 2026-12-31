# AUDIT: RC4-06 A2-09 - old WinTunePro 19 copies of the taskbar and the Start layout (audit section 10 item 8).
# WinTunePro 19 kept them in ProgramData\WinTunePro-State-v18\Legacy\<session>\Backups\Shell. The files
# carry no owner and no checksum. A copy is offered only when:
#   - the session manifest names exactly that file and the same Windows account (UserSid),
#   - the file and its folders are not links, and the file belongs to an administrator, SYSTEM or this account,
#   - the content passes the checks below (taskbar: only Favorites, FavoritesResolve, FavoritesVersion
#     of the Taskband key; Start: start2.bin up to 32 MB).
# The import turns the copy into a normal v20 copy (wtp20.shell/2). The restore then saves the layout
# in use first, as for every v20 copy (RC3-28), so it can be taken back. startlayout_before.xml
# (Windows 10) is not offered: Windows applies such a file only to new profiles.

$script:Wtp20LegacyShellRoot = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)) 'WinTunePro-State-v18\Legacy'
$script:Wtp20LegacyTaskbandKey = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband'

function Read-Wtp20LegacyTaskband {
    # A reg.exe export of the Taskband key. Other values of that key are left out; a key outside it,
    # a wrong type or a damaged hex list makes the whole file invalid.
    param([string]$Path)
    $text = [IO.File]::ReadAllText($Path)
    $lines = New-Object System.Collections.Generic.List[string]
    $buffer = ''
    foreach ($raw in ($text -split "`r?`n")) {
        $line = $buffer + $raw.Trim()
        if ($line.EndsWith('\')) { $buffer = $line.Substring(0, $line.Length - 1); continue }
        $buffer = ''
        if ($line) { $lines.Add($line) }
    }
    if ($buffer -or !$lines.Count -or $lines[0] -cne 'Windows Registry Editor Version 5.00') { throw 'shell_backup_invalid' }
    $section = ''
    $values = @{}
    for ($i = 1; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($line -match '^\[(?<key>[^\]]+)\]$') {
            $section = $Matches['key']
            if ($section -ine $script:Wtp20LegacyTaskbandKey -and $section -inotlike ($script:Wtp20LegacyTaskbandKey + '\*')) { throw 'shell_backup_invalid' }
            continue
        }
        if ($section -ine $script:Wtp20LegacyTaskbandKey) { continue }
        if ($line -cmatch '^"(?<name>Favorites|FavoritesResolve)"=hex:(?<data>[0-9a-fA-F]{2}(,[0-9a-fA-F]{2})*)$') {
            $parts = $Matches['data'].Split(',')
            $bytes = New-Object byte[] $parts.Count
            for ($b = 0; $b -lt $parts.Count; $b++) { $bytes[$b] = [Convert]::ToByte($parts[$b], 16) }
            $values[$Matches['name']] = [pscustomobject]@{Name = $Matches['name']; Kind = 'Binary'; Data = [Convert]::ToBase64String($bytes)}
        } elseif ($line -cmatch '^"FavoritesVersion"=dword:(?<data>[0-9a-fA-F]{8})$') {
            $number = [BitConverter]::ToInt32([BitConverter]::GetBytes([Convert]::ToUInt32($Matches['data'], 16)), 0)
            $values['FavoritesVersion'] = [pscustomobject]@{Name = 'FavoritesVersion'; Kind = 'DWord'; Data = $number}
        } elseif ($line -cmatch '^"(Favorites|FavoritesResolve|FavoritesVersion)"=') { throw 'shell_backup_invalid' }
    }
    if (!$values.ContainsKey('Favorites')) { throw 'shell_backup_invalid' }
    @(foreach ($name in @('Favorites', 'FavoritesResolve', 'FavoritesVersion')) { if ($values.ContainsKey($name)) { $values[$name] } })
}

function Test-Wtp20LegacyShellOwner {
    param([string]$Path, [string]$Sid)
    $owner = (Get-Acl -LiteralPath $Path -ErrorAction Stop).GetOwner([Security.Principal.SecurityIdentifier]).Value
    return ($owner -in @('S-1-5-32-544', 'S-1-5-18', $Sid))
}

function Get-Wtp20LegacyShellImported {
    # Hashes of v19 copies already turned into v20 copies; the open ones map to their v20 id.
    $result = @{}
    $dir = Get-Wtp20StatePath 'suite\shell'
    if (![IO.Directory]::Exists($dir)) { return $result }
    foreach ($file in @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
        if ($file.BaseName -notmatch '^[0-9a-f]{32}$') { continue }
        try { $row = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop } catch { continue }
        if (!$row.PSObject.Properties['ImportedHash']) { continue }
        $hash = [string]$row.ImportedHash
        if (!$row.Restored) { $result[$hash] = [string]$row.Id } elseif (!$result.ContainsKey($hash)) { $result[$hash] = '' }
    }
    return $result
}

function Get-Wtp20LegacyShellBackups {
    # Read-only list for the restore choice; Id is v19-<32 hex of the content hash>.
    param([string]$Root = $script:Wtp20LegacyShellRoot, [switch]$All)
    if (![IO.Directory]::Exists($Root) -or (Test-Wtp20LinkPoint $Root)) { return }
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $imported = if ($All) { @{} } else { Get-Wtp20LegacyShellImported }
    $seen = @{}
    $kinds = @(
        @{Kind = 'taskbar'; Leaf = 'taskband_before.reg'; Property = 'ShellTaskbarBackup'; Extension = '.reg'; Max = 2MB},
        @{Kind = 'start'; Leaf = 'start2.bin.bak'; Property = 'ShellStartBackup'; Extension = '.bak'; Max = 32MB})
    foreach ($session in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
        if ($session.Name -notmatch '^\d{8}_\d{6}_\d{3}_[0-9a-f]{8}$' -or (Test-Wtp20LinkPoint $session.FullName)) { continue }
        $shell = Join-Path $session.FullName 'Backups\Shell'
        if (![IO.Directory]::Exists($shell)) { continue }
        try {
            $manifest = Get-Content -LiteralPath (Get-Wtp20LocalFile (Join-Path $session.FullName 'manifest.json') '.json' 16MB).FullName -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        } catch { Write-Verbose $_.Exception.Message; continue }
        if ([string]$manifest.SessionId -cne $session.Name -or [string]$manifest.UserSid -cne $sid) { continue }
        foreach ($kind in $kinds) {
            $path = Join-Path $shell $kind.Leaf
            if (!$manifest.PSObject.Properties[$kind.Property] -or [string]$manifest.($kind.Property) -ine $path -or ![IO.File]::Exists($path)) { continue }
            try {
                $file = Get-Wtp20LocalFile $path $kind.Extension $kind.Max
                if (!(Test-Wtp20LegacyShellOwner $file.FullName $sid)) { continue }
                if ($kind.Kind -eq 'taskbar') { $null = Read-Wtp20LegacyTaskband -Path $file.FullName }
                $hash = Get-Wtp20FileSha256 $file.FullName
            } catch { Write-Verbose $_.Exception.Message; continue }
            $id = 'v19-' + $hash.Substring(0, 32).ToLowerInvariant()
            if ($seen.ContainsKey($id) -or $imported.ContainsKey($hash)) { continue }
            $seen[$id] = $true
            [pscustomobject]@{Id = $id; Kind = $kind.Kind; Path = $file.FullName; Hash = $hash; Session = $session.Name
                Title = ("$($file.LastWriteTime.ToString('g')) | WinTunePro 19 | $($kind.Kind) | $($session.Name)"); Selected = $false}
        }
    }
}

function Import-Wtp20LegacyShellBackup {
    # Turns one listed v19 copy into a v20 copy of this account; returns the v20 id. An open import of
    # the same content is reused.
    param([ValidatePattern('^v19-[0-9a-f]{32}$')][string]$Id, [string]$Root = $script:Wtp20LegacyShellRoot)
    $row = @(Get-Wtp20LegacyShellBackups -Root $Root -All | Where-Object { $_.Id -ceq $Id }) | Select-Object -First 1
    if (!$row) { throw 'shell_backup_invalid' }
    $open = Get-Wtp20LegacyShellImported
    if ($open.ContainsKey($row.Hash) -and $open[$row.Hash]) { return $open[$row.Hash] }
    $newId = [guid]::NewGuid().ToString('N')
    $json = Get-Wtp20StatePath "suite\shell\$newId.json"
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $json))
    $record = [ordered]@{Schema = 'wtp20.shell/2'; Owner = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value; Id = $newId; Kind = $row.Kind}
    if ($row.Kind -eq 'taskbar') {
        $record.Values = @(Read-Wtp20LegacyTaskband -Path $row.Path)
        if ((Get-Wtp20FileSha256 $row.Path) -cne $row.Hash) { throw 'shell_backup_changed' }
    } else {
        $bin = Get-Wtp20StatePath "suite\shell\$newId.bin"
        [IO.File]::Copy($row.Path, $bin)
        if ((Get-Wtp20FileSha256 $bin) -cne $row.Hash) { Remove-Item -LiteralPath $bin -Force -ErrorAction SilentlyContinue; throw 'shell_backup_changed' }
        $record.Hash = $row.Hash
    }
    $record.Restored = $false
    $record.ImportedFrom = $row.Path
    $record.ImportedHash = $row.Hash
    $record.ImportedSession = $row.Session
    Write-Wtp20Json $json $record
    return $newId
}

function Resolve-Wtp20ShellRestoreId {
    # A v20 id passes through; a v19 id is imported first, after the same consent as the restore.
    param([string]$Id, [switch]$HostConsent, [switch]$Consent, [string]$Root = $script:Wtp20LegacyShellRoot)
    if ($Id -cmatch '^[0-9a-f]{32}$') { return $Id }
    if ($Id -cnotmatch '^v19-[0-9a-f]{32}$') { throw 'shell_backup_invalid' }
    Assert-Wtp20LabConsent -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    Import-Wtp20LegacyShellBackup -Id $Id -Root $Root
}
