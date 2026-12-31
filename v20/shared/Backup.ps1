# Part of v20\shared: v19 functions used by the WinTunePro 20 window and by v20\classic,
# from the WinTunePro 19 files scripts\backup.ps1 (MIG-09 changes are marked AUDIT).

# AUDIT: S11 - OneDrive placeholders in Desktop, Documents or Pictures are reparse points too, but they
# point nowhere else: only a real link (Test-Wtp20LinkPoint, the name-surrogate tag) is refused.
function Test-WtpBackupLink([string]$Path) {
    if (Get-Command Test-Wtp20LinkPoint -ErrorAction SilentlyContinue) { return (Test-Wtp20LinkPoint $Path) }
    try { return (([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) -ne 0) } catch { return $false }
}

function Get-WtpUserDataFolders {
    @(
        @{ Name='Desktop';   Path=[Environment]::GetFolderPath('Desktop') },
        @{ Name='Documents'; Path=[Environment]::GetFolderPath('MyDocuments') },
        @{ Name='Pictures';  Path=[Environment]::GetFolderPath('MyPictures') },
        @{ Name='Downloads'; Path=$(if (Get-Command Get-Wtp20DownloadsFolder -ErrorAction SilentlyContinue) { Get-Wtp20DownloadsFolder } else { Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads' }) },
        @{ Name='Favorites'; Path=[Environment]::GetFolderPath('Favorites') }
    )
}

function Get-WtpUserDataSafePath {
    param([Parameter(Mandatory)][string]$Path, [switch]$MustExist)
    if ($Path -notmatch '^(?:[a-zA-Z]:[\\/]|\\\\[^\\/?\.][^\\/]*[\\/][^\\/]+)' -or $Path -match '^\\\\[?.]\\') {
        throw "Use an absolute drive or UNC filesystem path: $Path"
    }
    $full = [IO.Path]::GetFullPath($Path)
    # Check every existing ancestor: a lexical path comparison cannot detect a junction.
    $probe = $full
    while ($probe) {
        try { $item = Get-Item -LiteralPath $probe -Force -ErrorAction Stop }
        catch [System.Management.Automation.ItemNotFoundException] { $item = $null }
        if ($item) {
            if ($item.PSProvider.Name -ne 'FileSystem' -or -not $item.PSIsContainer) { throw "Not a directory: $probe" }
            if (Test-WtpBackupLink $item.FullName) { throw "Reparse-point paths are not supported: $probe" }
        }
        $parent = [IO.Directory]::GetParent($probe)
        if ($null -eq $parent) { break }
        $probe = $parent.FullName
    }
    if ($MustExist -and -not (Test-Path -LiteralPath $full -PathType Container -ErrorAction Stop)) { throw "Directory is missing: $full" }
    return $full
}

function Test-WtpUserDataPathWithin {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Root)
    $pathKey = [IO.Path]::GetFullPath($Path).TrimEnd([char[]]'\/')
    $rootKey = [IO.Path]::GetFullPath($Root).TrimEnd([char[]]'\/')
    return ($pathKey.Equals($rootKey, [StringComparison]::OrdinalIgnoreCase) -or
        $pathKey.StartsWith($rootKey + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase))
}

function Assert-WtpUserDataTargetTree {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Source)
    $null = Get-WtpUserDataSafePath -Path $Path
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return }
    # Do not follow existing destination links while overwriting files during restore.
    # Windows keeps the links My Music, My Pictures and My Videos in Documents. Robocopy writes only where the
    # copied folder has an entry, so a link blocks the copy only when an entry with the same relative path exists.
    $root = (Get-Item -LiteralPath $Path -Force -ErrorAction Stop).FullName.TrimEnd([char[]]'\/').Length + 1
    $pending = New-Object 'System.Collections.Generic.Queue[string]'
    $pending.Enqueue($Path)
    while ($pending.Count -gt 0) {
        foreach ($item in @(Get-ChildItem -LiteralPath $pending.Dequeue() -Force -ErrorAction Stop)) {
            if (Test-WtpBackupLink $item.FullName) {
                # Only a definite "not found" lets the link pass; any other read error stops the copy.
                try { $entry = Get-Item -LiteralPath (Join-Path $Source $item.FullName.Substring($root)) -Force -ErrorAction Stop }
                catch [System.Management.Automation.ItemNotFoundException] { $entry = $null }
                if ($entry) { throw "Destination contains a reparse point: $($item.FullName)" }
                continue
            }
            if ($item.PSIsContainer) { $pending.Enqueue($item.FullName) }
        }
    }
}

function Invoke-WtpUserDataCopy {
    param([Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][string]$Destination)
    $null = Get-WtpUserDataSafePath -Path $Source -MustExist
    Assert-WtpUserDataTargetTree -Path $Destination -Source $Source
    if ((Test-WtpUserDataPathWithin -Path $Destination -Root $Source) -or (Test-WtpUserDataPathWithin -Path $Source -Root $Destination)) {
        throw 'Copy source and destination must not overlap.'
    }
    # /XJ, /XJD and /XJF exclude nested directory/file junctions and links.
    # Native stderr must not abort before robocopy's documented exit status is read.
    $ErrorActionPreference = 'Continue'
    $PSNativeCommandUseErrorActionPreference = $false
    $global:LASTEXITCODE = $null
    $copyOutput = & "$env:SystemRoot\System32\robocopy.exe" $Source $Destination /E /R:1 /W:1 /XJ /XJD /XJF /COPY:DAT /DCOPY:DAT /NFL /NDL /NJH /NJS 2>&1
    $code = $global:LASTEXITCODE
    if ($null -eq $code -or $code -lt 0 -or $code -ge 8) {
        $detail = (@($copyOutput | Select-Object -Last 8) -join [Environment]::NewLine)
        throw "Robocopy failed (exit=$code). A partial copy may remain at $Destination. $detail"
    }
    if (-not (Test-Path -LiteralPath $Destination -PathType Container)) { throw "Robocopy returned $code but the destination is missing: $Destination" }
    Assert-WtpUserDataTargetTree -Path $Destination -Source $Source
    return [int]$code
}

function Get-WtpUserDataSkipped {
    # AUDIT: A2-08 - what the copy leaves out on purpose: junctions and symbolic links (/XJ /XJD /XJF).
    # A file that fails to copy ends the whole backup (robocopy exit 8 or more), so these links are the
    # complete list of skipped entries. The walk never enters a link, so it cannot loop.
    param([Parameter(Mandatory)][string]$Source)
    $found = New-Object System.Collections.Generic.List[string]
    $pending = New-Object System.Collections.Generic.Stack[System.IO.DirectoryInfo]
    $pending.Push((New-Object System.IO.DirectoryInfo $Source))
    $root = $Source.TrimEnd('\').Length + 1
    while ($pending.Count) {
        $folder = $pending.Pop()
        try { $entries = @($folder.GetFileSystemInfos()) } catch { continue }
        foreach ($entry in $entries) {
            if (($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Test-WtpBackupLink $entry.FullName)) { [void]$found.Add($entry.FullName.Substring([Math]::Min($root,$entry.FullName.Length))) }
            elseif ($entry -is [System.IO.DirectoryInfo]) { $pending.Push($entry) }
        }
    }
    return @($found.ToArray() | Sort-Object)
}

function Get-WtpUserDataSha256 {
    # AUDIT: A03 - SHA-256 of one file (hex, upper case); other programs may only read it meanwhile.
    param([Parameter(Mandatory)][string]$Path)
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { return ([BitConverter]::ToString($sha.ComputeHash($stream)) -replace '-','') } finally { $sha.Dispose() }
    } finally { $stream.Dispose() }
}

function Get-WtpUserDataFileList {
    # AUDIT: A03 - every file of one backup folder with its relative path, size and SHA-256.
    param([Parameter(Mandatory)][string]$Folder)
    $root = $Folder.TrimEnd('\').Length + 1
    foreach ($file in @(Get-ChildItem -LiteralPath $Folder -Recurse -Force -File -ErrorAction Stop)) {
        [pscustomobject]@{ Path=$file.FullName.Substring($root); Length=[long]$file.Length; Sha256=(Get-WtpUserDataSha256 -Path $file.FullName) }
    }
}

function Save-WtpUserDataManifest {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Manifest)
    $json = ConvertTo-Json -Depth 20 -InputObject $Manifest -ErrorAction Stop
    $temporaryPath = $Path + '.tmp'
    [IO.File]::WriteAllText($temporaryPath, $json, (New-Object System.Text.UTF8Encoding($true)))
    Move-Item -LiteralPath $temporaryPath -Destination $Path -Force -ErrorAction Stop
    if ((Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop) -cne $json) { throw "Manifest read-back failed: $Path" }
}

function Set-WtpUserDataResult {
    param([string]$Name, $Result)
    $manifestVariable = Get-Variable -Name Manifest -Scope Script -ErrorAction SilentlyContinue
    if ($manifestVariable -and $null -ne $manifestVariable.Value) {
        if ($manifestVariable.Value -is [System.Collections.IDictionary]) { $manifestVariable.Value[$Name] = $Result }
        else { $manifestVariable.Value | Add-Member -MemberType NoteProperty -Name $Name -Value $Result -Force }
    }
}

function Invoke-UserDataBackup {
    param([string]$Destination,[switch]$PassThru)
    function _dl([string]$pl, [string]$en) { if ($script:UILang -eq 'pl') { $pl } else { $en } }
    $dest = if ($Destination) { $Destination } else {(Read-WtpInput (_dl 'Folder docelowy (np. E:\Backup)' 'Destination folder (e.g. E:\Backup)')).Trim() }
    if (-not $dest) { Write-Host (_dl 'Anulowano - brak sciezki.' 'Cancelled - no path given.') -ForegroundColor Yellow; return }
    $target = $null
    $created = $false
    # AUDIT: A03 - SchemaVersion 2: backup_files.txt lists every copied file (SHA-256, size, Folder\path); its hash is in the manifest.
    $manifest = [ordered]@{ SchemaVersion=2; Status='InProgress'; Created=(Get-Date).ToString('o'); Folders=@(); FileList='backup_files.txt'; FileListSha256=$null; Error=$null }
    try {
        $dest = Get-WtpUserDataSafePath -Path $dest
        $target = Join-Path $dest ('WinTunePro_Backup_' + (Get-Date -Format 'yyyyMMdd_HHmmss_fff') + '_' + [Guid]::NewGuid().ToString('N').Substring(0,8))
        $folders = @()
        foreach ($f in @(Get-WtpUserDataFolders)) {
            if (-not $f.Path) { continue }
            $source = Get-WtpUserDataSafePath -Path $f.Path
            if (Test-WtpUserDataPathWithin -Path $target -Root $source) { throw "Backup destination is inside a source folder: $source" }
            if (Test-Path -LiteralPath $source -PathType Container -ErrorAction Stop) { $folders += @{Name=$f.Name; Path=$source} }
        }
        if ($folders.Count -eq 0) { throw 'No available user data folders were found.' }
        Write-Host (_dl 'Kopia plikow pomija junction/symlink. Zamknij aplikacje edytujace te pliki; to nie jest obraz systemu ani migawka otwartych plikow.' 'File backup excludes junctions/symlinks. Close applications editing these files; this is not a system image or an open-file snapshot.') -ForegroundColor Yellow
        if ($DryRun) { Write-Host (_dl "[DRYRUN] Skopiowalbym $($folders.Count) folderow do $target" "[DRYRUN] Would copy $($folders.Count) folders to $target") -ForegroundColor DarkGray; return }
        New-Item -ItemType Directory -Path $target -ErrorAction Stop | Out-Null
        $created = $true
        $manifestPath = Join-Path $target 'backup_manifest.json'
        $listPath = Join-Path $target 'backup_files.txt'
        $listEncoding = New-Object System.Text.UTF8Encoding($false)
        [IO.File]::WriteAllText($listPath, '', $listEncoding)
        Save-WtpUserDataManifest -Path $manifestPath -Manifest $manifest
        foreach ($f in $folders) {
            $dst = Join-Path $target $f.Name
            Write-Host (_dl "Kopiuje: $($f.Name)..." "Copying: $($f.Name)...") -ForegroundColor Cyan
            $code = Invoke-WtpUserDataCopy -Source $f.Path -Destination $dst
            $files = @(Get-WtpUserDataFileList -Folder $dst)
            $fileCount = $files.Count
            if ($fileCount) { [IO.File]::AppendAllText($listPath, ((@($files | ForEach-Object { $_.Sha256 + "`t" + $_.Length + "`t" + $f.Name + '\' + $_.Path }) -join "`r`n") + "`r`n"), $listEncoding) }
            $skipped = @(Get-WtpUserDataSkipped -Source $f.Path)
            $manifest.Folders += [ordered]@{ Name=$f.Name; Files=$fileCount; ExitCode=$code; SkippedLinks=$skipped.Count; Skipped=$skipped }
            Save-WtpUserDataManifest -Path $manifestPath -Manifest $manifest
        }
        $manifest.FileListSha256 = Get-WtpUserDataSha256 -Path $listPath
        $manifest.Status = 'Complete'
        Save-WtpUserDataManifest -Path $manifestPath -Manifest $manifest
        Set-WtpUserDataResult -Name 'UserDataBackup' -Result @{Status='Complete'; Target=$target; Folders=$manifest.Folders}
        Write-Host (_dl "Kopia zapasowa gotowa: $target" "Backup complete: $target") -ForegroundColor Green
        if ($PassThru) { [pscustomobject]@{Status='Complete';Target=$target;Folders=$manifest.Folders} }
    } catch {
        $failure = $_
        $manifest.Status = 'Failed'
        $manifest.Error = $failure.Exception.Message
        if ($created) {
            try { Save-WtpUserDataManifest -Path (Join-Path $target 'backup_manifest.json') -Manifest $manifest }
            # AUDIT: RC4-08 - a sentence first; the system message only as labelled details.
            catch { Write-Host (_dl "Nie można zapisać stanu kopii w folderze docelowym. Szczegóły techniczne: $($_.Exception.Message)" "Cannot save the backup state in the destination folder. Technical details: $($_.Exception.Message)") -ForegroundColor Red }
            Write-Host (_dl "Kopia przerwana. Czesciowe dane pozostaja w: $target. Nie traktuj ich jako kompletnej kopii." "Backup stopped. Partial data remains at: $target. Do not treat it as a complete backup.") -ForegroundColor Red
        }
        Set-WtpUserDataResult -Name 'UserDataBackup' -Result @{Status='Failed'; Target=$target; Error=$failure.Exception.Message}
        throw $failure
    }
}
