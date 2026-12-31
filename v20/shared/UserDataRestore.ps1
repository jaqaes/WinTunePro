# Part of v20\shared: restoring user files from a backup (named by responsibility in beta 13); v19 functions used by the window and by v20\classic,
# from the WinTunePro 19 files scripts\library.ps1 (MIG-09 changes are marked AUDIT).

# WinTunePro module - dot-sourced into the main process (shared $script: state). Do not run directly.

function Write-CatchWarn {
    <#
    .SYNOPSIS
        Block 3 helper: never swallow critical state-changing errors silently.
    #>
    param(
        [Parameter(Mandatory)][string]$Context,
        [object]$ErrorRecord = $null
    )
    $msg = $Context
    try {
        if ($ErrorRecord) {
            $em = $null
            try { $em = $ErrorRecord.Exception.Message } catch { $em = [string]$ErrorRecord }
            if ($em) { $msg = "$Context :: $em" }
        }
    } catch { $null = $_ }
    try {
        if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log $msg -Level 'WARN'; return }
    } catch { $null = $_ }
    try {
        if (Get-Command Write-RepairLog -ErrorAction SilentlyContinue) { Write-RepairLog $msg 'WARN'; return }
    } catch { $null = $_ }
    try { Write-Host ("[WARN] " + $msg) -ForegroundColor Yellow } catch { $null = $_ }
}

function Read-WtpUserDataManifest {
    param([Parameter(Mandatory)][string]$BackupRoot)
    $manifestPath = Join-Path $BackupRoot 'backup_manifest.json'
    $item = Get-Item -LiteralPath $manifestPath -Force -ErrorAction Stop
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $item.Length -gt 1MB) {
        throw 'The backup manifest must be a regular JSON file no larger than 1 MB.'
    }
    $data = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    if ($null -eq $data) { throw 'The backup manifest is empty.' }
    $listHash = $null
    if ($data.PSObject.Properties['SchemaVersion']) {
        if ($data.SchemaVersion -notin @(1,2) -or -not $data.PSObject.Properties['Status'] -or [string]$data.Status -cne 'Complete' -or -not $data.PSObject.Properties['Folders']) {
            throw 'Unsupported, incomplete or failed backup manifest.'
        }
        # AUDIT: A03 - SchemaVersion 2 names its file list (backup_files.txt) and that list's SHA-256.
        if ($data.SchemaVersion -eq 2) {
            if (-not $data.PSObject.Properties['FileList'] -or [string]$data.FileList -cne 'backup_files.txt' -or -not $data.PSObject.Properties['FileListSha256'] -or [string]$data.FileListSha256 -notmatch '^[0-9A-Fa-f]{64}$') {
                throw 'Unsupported, incomplete or failed backup manifest.'
            }
            $listHash = ([string]$data.FileListSha256).ToUpperInvariant()
        }
        $entries = @($data.Folders)
    } else {
        # Legacy manifests contain an array (or a single object) of folder records.
        # Source and Dest are historical metadata and are NEVER used as restore paths.
        $entries = @($data)
    }
    if ($entries.Count -eq 0 -or $entries.Count -gt 5) { throw 'The manifest must contain between one and five known user folders.' }
    $allowed = @('Desktop','Documents','Pictures','Downloads','Favorites')
    $seen = @{}
    $records = foreach ($entry in $entries) {
        if ($null -eq $entry -or -not $entry.PSObject.Properties['Name'] -or $entry.Name -isnot [string] -or $entry.Name -cnotin $allowed) {
            throw 'The manifest contains an invalid folder name.'
        }
        if ($seen.ContainsKey($entry.Name)) { throw "Duplicate folder in manifest: $($entry.Name)" }
        $seen[$entry.Name] = $true
        if ($entry.PSObject.Properties['Files'] -and ($entry.Files -isnot [ValueType] -or $entry.Files -lt 0 -or $entry.Files -ne [math]::Truncate([double]$entry.Files))) {
            throw "Invalid file count for $($entry.Name)."
        }
        if ($entry.PSObject.Properties['ExitCode'] -and ($entry.ExitCode -isnot [ValueType] -or $entry.ExitCode -lt 0 -or $entry.ExitCode -ge 8 -or $entry.ExitCode -ne [math]::Truncate([double]$entry.ExitCode))) {
            throw "Failed copy recorded for $($entry.Name)."
        }
        [pscustomobject]@{ Name=[string]$entry.Name; Files=$(if ($entry.PSObject.Properties['Files']) { [long]$entry.Files } else { -1 }); Items=$null }
    }
    # AUDIT: A03 - an older backup has no file list (Items stays empty: unverified); in a new one each folder must
    # list exactly as many files as its manifest records.
    if ($null -ne $listHash) {
        $lists = Read-WtpUserDataFileList -BackupRoot $BackupRoot -Sha256 $listHash -Folders @($records | ForEach-Object { $_.Name })
        foreach ($record in @($records)) {
            $record.Items = $lists[$record.Name].ToArray()
            if ($record.Items.Count -ne $record.Files) { throw 'backup_changed' }
        }
    }
    $records
}

function Read-WtpUserDataFileList {
    # AUDIT: A03 - the file list written with the backup: one line per file with SHA-256, size and Folder\path.
    # The list itself must have the SHA-256 from the manifest; any other content is refused.
    param([Parameter(Mandatory)][string]$BackupRoot, [Parameter(Mandatory)][string]$Sha256, [Parameter(Mandatory)][string[]]$Folders)
    $path = Join-Path $BackupRoot 'backup_files.txt'
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if (!$item -or $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'backup_changed' }
    if ((Get-WtpUserDataSha256 -Path $path) -cne $Sha256) { throw 'backup_changed' }
    $lists = @{}
    foreach ($name in $Folders) { $lists[$name] = New-Object System.Collections.Generic.List[object] }
    foreach ($line in [IO.File]::ReadAllLines($path, [Text.Encoding]::UTF8)) {
        if ($line -eq '') { continue }
        if ($line -cnotmatch '^([0-9A-F]{64})\t(\d{1,18})\t([A-Za-z]+)\\([^\t]+)$' -or -not $lists.ContainsKey($Matches[3]) -or ($Matches[4] -split '\\') -contains '..') { throw 'backup_changed' }
        $lists[$Matches[3]].Add([pscustomobject]@{ Path=$Matches[4]; Length=[long]$Matches[2]; Sha256=$Matches[1] })
    }
    $lists
}

function Get-WtpUserDataBackupChanges {
    # AUDIT: A03 - a backup folder against its file list: 'missing' when a listed name is gone (also after a
    # rename), 'changed' for a file outside the list, another size or, with -Hash, other content; '' when equal.
    param([Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items, [switch]$Hash)
    $root = $Source.TrimEnd('\').Length + 1
    $found = @{}
    foreach ($file in @(Get-ChildItem -LiteralPath $Source -Recurse -Force -File -ErrorAction Stop)) { $found[$file.FullName.Substring($root)] = $file }
    foreach ($record in $Items) { if (-not $found.ContainsKey($record.Path)) { return 'missing' } }
    if ($found.Count -ne $Items.Count) { return 'changed' }
    foreach ($record in $Items) { if ($found[$record.Path].Length -ne $record.Length) { return 'changed' } }
    if ($Hash) { foreach ($record in $Items) { if ((Get-WtpUserDataSha256 -Path $found[$record.Path].FullName) -cne $record.Sha256) { return 'changed' } } }
    return ''
}

function Get-WtpUserDataMissing {
    # AUDIT: A03 - read back after a restore: files of the backup folder that are not in the profile folder
    # with the same size (relative paths). Robocopy copies every file that differs, so after a run without
    # errors each of them must be there; a name taken by a folder (robocopy: mismatch) is reported here.
    # With the backup's file list (-Items) each file must also have the recorded SHA-256 in the profile.
    param([Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][string]$Destination, [object[]]$Items)
    if ($null -ne $Items) {
        foreach ($record in $Items) {
            $target = New-Object System.IO.FileInfo (Join-Path $Destination $record.Path)
            $hash = ''
            if ($target.Exists -and $target.Length -eq $record.Length) { try { $hash = Get-WtpUserDataSha256 -Path $target.FullName } catch { $hash = '' } }
            if ($hash -cne $record.Sha256) { $record.Path }
        }
        return
    }
    $root = $Source.TrimEnd('\').Length + 1
    foreach ($file in @(Get-ChildItem -LiteralPath $Source -Recurse -Force -File -ErrorAction Stop)) {
        $relative = $file.FullName.Substring($root)
        $target = New-Object System.IO.FileInfo (Join-Path $Destination $relative)
        if (-not $target.Exists -or $target.Length -ne $file.Length) { $relative }
    }
}

# AUDIT: A2-08 - the same source/target plan is shown before consent and used during restore.
function Get-WtpUserDataRestorePlan {
    param([Parameter(Mandatory)][string]$Source)
    $src = Get-WtpUserDataSafePath -Path $Source -MustExist
    $entries = @(Read-WtpUserDataManifest -BackupRoot $src)
    $targetMap = @{}
    foreach ($folder in @(Get-WtpUserDataFolders)) { $targetMap[$folder.Name] = $folder.Path }
    $plan = @()
    $lists = @{}
    $verified = $true
    foreach ($entry in $entries) {
        $sourcePath = Get-WtpUserDataSafePath -Path (Join-Path $src $entry.Name) -MustExist
        # AUDIT: A03 - with a file list the names and sizes are checked before consent (a renamed file is missing,
        # an extra one is a change); the content (SHA-256) is checked right before copying.
        if ($null -ne $entry.Items) {
            $change = Get-WtpUserDataBackupChanges -Source $sourcePath -Items $entry.Items
            if ($change -eq 'missing') { throw 'backup_incomplete' }
            if ($change) { throw 'backup_changed' }
            $lists[$entry.Name] = $entry.Items
        } else { $verified = $false }
        # AUDIT: A03 - a backup folder with fewer files than its manifest records is incomplete (cut off, damaged
        # or partly deleted later): nothing is restored from it, so a partial copy is never reported as restored.
        if ($entry.Files -ge 0 -and @(Get-ChildItem -LiteralPath $sourcePath -Recurse -Force -File -ErrorAction Stop).Count -lt $entry.Files) { throw 'backup_incomplete' }
        if (-not $targetMap[$entry.Name]) { throw "The profile folder is unavailable: $($entry.Name)" }
        $destinationPath = Get-WtpUserDataSafePath -Path $targetMap[$entry.Name]
        Assert-WtpUserDataTargetTree -Path $destinationPath -Source $sourcePath
        $plan += [pscustomobject]@{ Name=$entry.Name; Source=$sourcePath; Destination=$destinationPath }
    }
    foreach ($item in $plan) {
        foreach ($other in $plan) {
            if ((Test-WtpUserDataPathWithin -Path $item.Destination -Root $other.Source) -or (Test-WtpUserDataPathWithin -Path $other.Source -Root $item.Destination)) {
                throw 'Restore source and destination folders must not overlap.'
            }
        }
    }
    # AUDIT: A03 - Verified is false for an older backup without a file list (only names and sizes are checked).
    [pscustomobject]@{Root=$src;Items=@($plan);Verified=$verified;Lists=$lists}
}

function Invoke-UserDataRestore {
    param([string]$Source,[string]$Confirmation,[object[]]$ExpectedPlan,[switch]$PassThru)
    function _dl([string]$pl, [string]$en) { if ($script:UILang -eq 'pl') { $pl } else { $en } }
    $src = if ($Source) { $Source } else {(Read-WtpInput (_dl 'Folder z kopia zapasowa (np. E:\Backup\WinTunePro_Backup_20260101_120000)' 'Backup folder (e.g. E:\Backup\WinTunePro_Backup_20260101_120000)')).Trim() }
    if (-not $src) { Write-Host (_dl 'Anulowano - brak sciezki.' 'Cancelled - no path given.') -ForegroundColor Yellow; return }
    $completed = @()
    $notRestored = @()
    $copyStarted = $false
    try {
        $review=Get-WtpUserDataRestorePlan -Source $src
        $src=$review.Root
        $plan=$review.Items
        if ($ExpectedPlan) {
            $approved=@($ExpectedPlan | ForEach-Object { $_.Name+'|'+$_.Source+'|'+$_.Destination })
            $actual=@($plan | ForEach-Object { $_.Name+'|'+$_.Source+'|'+$_.Destination })
            if (($approved -join [Environment]::NewLine) -cne ($actual -join [Environment]::NewLine)) { throw 'backup_restore_plan_changed' }
        }
        foreach ($item in $plan) {
            Write-Host ("  {0}: {1} -> {2}" -f $item.Name,$item.Source,$item.Destination) -ForegroundColor Gray
        }
        Write-Host (_dl 'Zaawansowane przywracanie DODA/nadpisze pliki w profilu. Nie usuwa plikow spoza kopii. Junction/symlink sa pomijane.' 'Advanced restore will ADD/overwrite profile files. Files outside the backup are not deleted. Junctions/symlinks are excluded.') -ForegroundColor Yellow
        Write-Host (_dl 'Nadpisanych wersji nie da sie automatycznie cofnac. Najpierw wykonaj osobna kopie obecnych plikow i zamknij aplikacje. Punkt przywracania systemu nie odzyskuje dokumentow.' 'Overwritten versions cannot be automatically rolled back. First back up the current files separately and close applications. System Restore does not recover documents.') -ForegroundColor Yellow
        if ($DryRun) { Write-Host '[DRYRUN] Restore plan validated; no files copied or overwritten.' -ForegroundColor DarkGray; return }
        $cf = if ($PassThru) { $Confirmation } else {(Read-WtpInput (_dl 'Aby zaakceptowac nadpisanie i brak automatycznego cofania, wpisz: RESTORE USER FILES' 'To accept overwriting and the lack of automatic rollback, type: RESTORE USER FILES')).Trim() }
        if ($cf -cne 'RESTORE USER FILES') { Write-Host (_dl 'Anulowano.' 'Cancelled.') -ForegroundColor Yellow; return }
        # AUDIT: A03 - before anything is overwritten every backup file must still have its recorded SHA-256.
        foreach ($item in $plan) {
            if (-not $review.Lists.ContainsKey($item.Name)) { continue }
            $change = Get-WtpUserDataBackupChanges -Source $item.Source -Items $review.Lists[$item.Name] -Hash
            if ($change -eq 'missing') { throw 'backup_incomplete' }
            if ($change) { throw 'backup_changed' }
        }
        foreach ($item in $plan) {
            Write-Host (_dl "Przywracam: $($item.Name)..." "Restoring: $($item.Name)...") -ForegroundColor Cyan
            $copyStarted = $true
            $code = Invoke-WtpUserDataCopy -Source $item.Source -Destination $item.Destination
            # AUDIT: A03 - after copying, the profile files are compared with the list (size and SHA-256).
            $missing = @(if ($review.Lists.ContainsKey($item.Name)) { Get-WtpUserDataMissing -Source $item.Source -Destination $item.Destination -Items $review.Lists[$item.Name] } else { Get-WtpUserDataMissing -Source $item.Source -Destination $item.Destination })
            $completed += [ordered]@{ Name=$item.Name; ExitCode=$code; Missing=$missing.Count }
            $notRestored += @($missing | ForEach-Object { Join-Path $item.Name $_ })
        }
        # AUDIT: A03 - files of the backup that are not in the profile after the copy make the restore incomplete, never complete.
        if ($notRestored.Count) {
            Set-WtpUserDataResult -Name 'UserDataRestore' -Result @{Status='Incomplete'; Source=$src; Folders=$completed; Missing=@($notRestored); AutomaticRollback=$false}
            Write-Host (_dl "Przywracanie niepelne. Plikow z kopii brakujacych w profilu po kopiowaniu: $($notRestored.Count)." "Incomplete restore. Backup files missing from the profile after copying: $($notRestored.Count).") -ForegroundColor Red
            if ($PassThru) { return [pscustomobject]@{Status='Incomplete';Source=$src;Folders=$completed;Partial=$true;Missing=@($notRestored);Error=$null} }
            return
        }
        Set-WtpUserDataResult -Name 'UserDataRestore' -Result @{Status='Complete'; Source=$src; Folders=$completed; Verified=[bool]$review.Verified; AutomaticRollback=$false}
        Write-Host (_dl 'Przywracanie zakonczone.' 'Restore complete.') -ForegroundColor Green
        if ($PassThru) { [pscustomobject]@{Status='Complete';Source=$src;Folders=$completed;Verified=[bool]$review.Verified} }
    } catch {
        Set-WtpUserDataResult -Name 'UserDataRestore' -Result @{Status='Failed'; Source=$src; Folders=$completed; Partial=$copyStarted; Error=$_.Exception.Message; AutomaticRollback=$false}
        if ($copyStarted) {
            Write-Host (_dl 'Przywracanie przerwane. Czesc plikow mogla zostac dodana lub nadpisana. Nie wykonano automatycznego cofania; sprawdz profil i odzyskaj potrzebne wersje z osobnej kopii.' 'Restore stopped. Some files may have been added or overwritten. No automatic rollback was performed; inspect the profile and recover required versions from a separate backup.') -ForegroundColor Red
        }
        if ($PassThru) {
            return [pscustomobject]@{Status='Failed';Source=$src;Folders=$completed;Partial=$copyStarted;Error=$_.Exception.Message}
        }
        throw
    }
}
