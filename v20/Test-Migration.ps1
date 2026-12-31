
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$OutputPath)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$root=[IO.Path]::GetFullPath($OutputPath)
if ([IO.Directory]::Exists($root)) { throw 'Use a new output directory for the migration test.' }
[void][IO.Directory]::CreateDirectory($root)
$env:WTP18_RUNS_ROOT=Join-Path $root 'guarded-preview'
$engine=Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -Force -PassThru
$before=@(Get-Wtp20PowerPlans | Sort-Object Guid)
$policy=@(Get-ExecutionPolicy -List | ConvertTo-Json -Depth 2 -Compress)

$preview=Invoke-Wtp20ProfilePreview -Profile gaming -Language en
$nativePlan=Get-Content -LiteralPath (Join-Path (Split-Path -Parent $preview.Report) 'plan.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if (!$preview.Count -or $preview.Count -ne $nativePlan.Summary.Planned -or $preview.Lines.Count -ne $nativePlan.Items.Count) { throw 'Plan rendering disagrees with the native plan.' }
if ($preview.EligibleCount -ne @($preview.Items | Where-Object Eligible).Count) { throw 'Incorrect count of actions available for approval.' }
Write-Output 'PASS profile-eligible-count'
foreach ($excluded in @('service.xboxgipsvc.manual','service.xblauthmanager.manual','dns.google','dns.cloudflare','dns.quad9','service.wsearch.manual')) {
    if (@($preview.Items | Where-Object { $_.Id -eq $excluded -and $_.Status -eq 'Skipped' }).Count -ne 1) { throw "Exclusion missing: $excluded" }
}
if (@($preview.Items | Where-Object { $_.Id -eq 'power.use_high_performance' -and $_.Status -eq 'Planned' }).Count -ne 1) { throw 'Gaming plan is missing the original high-performance rule.' }
Write-Output 'PASS native Gaming plan, Xbox/DNS/indexing exclusions and complete list'

$chosen=Invoke-Wtp20ProfilePreview -Profile gaming -Language pl -DnsMode Quad9 -SearchIndexingMode Manual
if (@($chosen.Items | Where-Object { $_.Id -in @('dns.quad9','service.wsearch.manual') -and $_.Status -eq 'Planned' }).Count -ne 2) { throw 'Explicit DNS/indexing choice missing.' }
try { Invoke-Wtp20ProfileApply -Profile gaming -Review $preview -SelectedId @('service.xblauthmanager.manual') -HostConsent -Consent | Out-Null; throw 'Excluded action was accepted.' }
catch { if ($_.Exception.Message -ne 'profile_review_required') { throw } }
Write-Output 'PASS explicit DNS/indexing and rejection of excluded action'

foreach ($language in @('pl','en')) {
    $path=Join-Path $root "spec-$language.txt"
    $spec=Invoke-Wtp20SuiteOp -Operation spec-save -Argument $path -Language $language
    $text=Get-Content -LiteralPath $path -Raw -Encoding UTF8
    $heading=if ($language -eq 'en') { 'OPERATING SYSTEM ACTIVATION' } else { 'AKTYWACJA SYSTEMU OPERACYJNEGO' }
    $releaseVersion=[string](Get-Content -LiteralPath (Join-Path $PSScriptRoot 'version.json') -Raw -Encoding UTF8 | ConvertFrom-Json).Version
    if ($spec.Path -ne $path -or $text -notmatch $heading -or !$text.Contains($releaseVersion)) { throw "Specification mismatch ($language)." }
}
Write-Output 'PASS legacy full device export in PL and EN'

$target=Join-Path $root 'selected.pow'
$active=@($before | Where-Object Active)
if ($active.Count -ne 1) { throw 'Could not find the active power scheme.' }
try {
    $null=Invoke-Wtp20PowerManage -Operation 'export-one' -Argument @{Path=$target;Guid=$active[0].Guid}
    if ((Get-Item -LiteralPath $target).Length -lt 64) { throw 'The real Windows .pow export was not created.' }
    Write-Output 'PASS real power scheme export'
} catch {
    if ($_.Exception.Message -ne 'powercfg_permission_denied') { throw }
    [void](& $engine {
        param($Destination)
        function Invoke-Wtp20PowerCfg {
            param([string[]]$Arguments)
            if ($Arguments[0] -ne '/export') { throw 'Unexpected command in .pow fixture.' }
            [IO.File]::WriteAllText($Arguments[1], 'Fixture approved for .pow export orchestration only.')
        }
        Save-Wtp20PowerFile -File $Destination -Guid '381b4222-f694-41f0-9685-ff5bb260df2e'
    } (Join-Path $root 'export-fixture.pow'))
    if (![IO.File]::Exists((Join-Path $root 'export-fixture.pow'))) { throw 'Missing .pow export fixture.' }
    Write-Output 'PASS .pow fixture; native export requires elevation on this host'
}
$source=Join-Path $root 'fixture-documents'
$backupRoot=Join-Path $root 'fixture-backups'
[void][IO.Directory]::CreateDirectory($source)
[void][IO.Directory]::CreateDirectory($backupRoot)
$document=Join-Path $source 'test-data.txt'
[IO.File]::WriteAllText($document,'WinTunePro migration test data')
# AUDIT: A2-08 - a junction inside the source is not copied and is named in the manifest.
$linkTarget=Join-Path $root 'fixture-link-target'
[void][IO.Directory]::CreateDirectory($linkTarget)
[IO.File]::WriteAllText((Join-Path $linkTarget 'outside.txt'),'not part of the backup')
$null=New-Item -ItemType Junction -Path (Join-Path $source 'linked') -Target $linkTarget
& $engine {
    param($Path)
    $script:WtpMigrationSource=$Path
    function script:Get-WtpUserDataFolders { @{Name='Documents';Path=$script:WtpMigrationSource} }
} $source
$backup=Invoke-Wtp20SuiteOp -Operation 'backup-run' -Argument $backupRoot -Consent
$recovery=Get-ChildItem -LiteralPath $backupRoot -Directory | Select-Object -First 1
if (!$recovery) { throw 'Backup directory is missing.' }
$manifest=Get-Content -LiteralPath (Join-Path $recovery.FullName 'backup_manifest.json') -Raw | ConvertFrom-Json
if ($manifest.Status -ne 'Complete' -or $manifest.Folders[0].Files -ne 1) { throw 'Invalid backup manifest.' }
if ([int]$manifest.Folders[0].SkippedLinks -ne 1 -or [string]@($manifest.Folders[0].Skipped)[0] -ne 'linked' -or (Format-Wtp20SuiteText $backup 'en') -notmatch 'Documents: 1 files, 1 links skipped') { throw 'Skipped links are not listed.' }
# A junction that takes the place of a backup entry blocks the restore.
[IO.File]::Delete($document)
$null=New-Item -ItemType Junction -Path $document -Target $linkTarget
$blocked=$false
try {
    Invoke-Wtp20SuiteOp -Operation 'backup-restore-review' -Argument $recovery.FullName -Language en | Out-Null
} catch {
    if ($_.Exception.Message -notlike 'Destination contains a reparse point:*') { throw }
    $blocked=$true
}
if (!$blocked) { throw 'Restore accepted a junction in the place of a backup file.' }
[IO.Directory]::Delete($document)
[IO.File]::WriteAllText($document,'WinTunePro migration test data')
Write-Output 'PASS backup restore blocks destination links'
# The junction "linked" stays in the destination during the restore below, as My Music, My Pictures and My Videos
# do in Documents: the backup has no such entry, so the restore runs and leaves the junction and its target alone.
$review=(Invoke-Wtp20SuiteOp -Operation 'backup-restore-review' -Argument $recovery.FullName -Language en).UserRestore
if ($review.Items.Count -ne 1 -or $review.Items[0].Destination -cne $source) { throw 'Restore preview mapped the wrong destination.' }
$expected=(Get-FileHash -LiteralPath $document).Hash
[IO.File]::WriteAllText($document,'Modified test fixture')
$changedHash=(Get-FileHash -LiteralPath $document).Hash
$wrong=@([pscustomobject]@{Name='Documents';Source=$review.Items[0].Source;Destination=$linkTarget})
$rejected=Invoke-Wtp20SuiteOp -Operation 'backup-restore' -Argument @{Path=$review.Root;Items=$wrong} -Consent -Language en
if ($rejected.LinesEn -notcontains 'backup_restore_plan_changed' -or (Get-FileHash -LiteralPath $document).Hash -cne $changedHash) {
    throw 'Restore did not reject a changed mapping.'
}
$restored=Invoke-Wtp20SuiteOp -Operation 'backup-restore' -Argument @{Path=$review.Root;Items=$review.Items} -Consent -Language en
if ($restored.LinesEn[0] -notlike 'Restored:*' -or (Get-FileHash -LiteralPath $document).Hash -cne $expected) {
    throw ('File restoration differs from the backup: '+($restored.LinesEn -join ' | '))
}
if (![IO.Directory]::Exists((Join-Path $source 'linked')) -or @(Get-ChildItem -LiteralPath $linkTarget -Force).Count -ne 1 -or
    [IO.File]::ReadAllText((Join-Path $linkTarget 'outside.txt')) -cne 'not part of the backup') { throw 'The junction or its target was changed.' }
[IO.Directory]::Delete((Join-Path $source 'linked'))
Write-Output 'PASS original backup/migration manifest and byte-identical restoration'
# AUDIT: A03 - a backup file that is not in the profile after copying (here a folder holds its name, robocopy
# exit 4) makes the restore incomplete; a backup folder that lost a file is refused before copying.
$a03Before=@(& $engine { param($s,$d) Get-WtpUserDataMissing -Source $s -Destination $d } $review.Items[0].Source $source)
[IO.File]::Delete($document)
[void][IO.Directory]::CreateDirectory($document)
$a03Partial=Invoke-Wtp20SuiteOp -Operation 'backup-restore' -Argument @{Path=$review.Root;Items=$review.Items} -Consent -Language en
[IO.Directory]::Delete($document)
$a03After=@(& $engine { param($s,$d) Get-WtpUserDataMissing -Source $s -Destination $d } $review.Items[0].Source $source)
$a03Backup=Join-Path $review.Items[0].Source 'test-data.txt'
$a03Aside=Join-Path $root 'a03-taken-out-of-backup.txt'
[IO.File]::Move($a03Backup,$a03Aside)
$a03Refused=''
try { Invoke-Wtp20SuiteOp -Operation 'backup-restore-review' -Argument $recovery.FullName -Language en | Out-Null } catch { $a03Refused=$_.Exception.Message }
[IO.File]::Move($a03Aside,$a03Backup)
$a03Got=@($a03Before.Count,($a03After -join ','),($a03Partial.LinesEn[0] -like 'Incomplete restore. Backup files missing from the profile after copying: 1 (e.g. Documents\test-data.txt)*'),$a03Refused) -join '|'
if ($a03Got -cne '0|test-data.txt|True|backup_incomplete') { throw ('A03 incomplete backup or restore: '+$a03Got+' | '+($a03Partial.LinesEn -join ' / ')) }
Write-Output 'PASS A03 incomplete backup refused and missing files reported'
# AUDIT: A03 - the backup lists every file with its size and SHA-256 (backup_files.txt, SchemaVersion 2): a renamed
# backup file is refused in the preview, same-size changed content is refused before anything is overwritten, a
# profile file with the same size but other content is found after copying, and an older backup is unverified.
$a03Line=(@([IO.File]::ReadAllLines((Join-Path $recovery.FullName 'backup_files.txt'))) -join '|') -ceq ($expected+"`t30`tDocuments\test-data.txt")
$a03Renamed=Join-Path $review.Items[0].Source 'test-data-renamed.txt'
[IO.File]::Move($a03Backup,$a03Renamed)
$a03Rename=''
try { Invoke-Wtp20SuiteOp -Operation 'backup-restore-review' -Argument $recovery.FullName -Language en | Out-Null } catch { $a03Rename=$_.Exception.Message }
[IO.File]::Move($a03Renamed,$a03Backup)
$a03Bytes=[IO.File]::ReadAllBytes($a03Backup)
[IO.File]::WriteAllText($a03Backup,'WinTunePro migration test DATA')
$a03Review=(Invoke-Wtp20SuiteOp -Operation 'backup-restore-review' -Argument $recovery.FullName -Language en).UserRestore
$a03Same=Invoke-Wtp20SuiteOp -Operation 'backup-restore' -Argument @{Path=$a03Review.Root;Items=$a03Review.Items} -Consent -Language en
$a03Untouched=![IO.File]::Exists($document)
[IO.File]::WriteAllBytes($a03Backup,$a03Bytes)
$a03Full=Invoke-Wtp20SuiteOp -Operation 'backup-restore' -Argument @{Path=$a03Review.Root;Items=$a03Review.Items} -Consent -Language en
[IO.File]::WriteAllText($document,'WinTunePro migration test DATA')
$a03Lists=(& $engine { param($p) Get-WtpUserDataRestorePlan -Source $p } $recovery.FullName).Lists
$a03AfterHash=@(& $engine { param($s,$d,$i) Get-WtpUserDataMissing -Source $s -Destination $d -Items $i } $review.Items[0].Source $source $a03Lists['Documents'])
$a03AfterSize=@(& $engine { param($s,$d) Get-WtpUserDataMissing -Source $s -Destination $d } $review.Items[0].Source $source)
$a03Manifest=Join-Path $recovery.FullName 'backup_manifest.json'
$a03Old=Get-Content -LiteralPath $a03Manifest -Raw -Encoding UTF8 | ConvertFrom-Json
$a03Old.SchemaVersion=1
$a03Old.PSObject.Properties.Remove('FileList')
$a03Old.PSObject.Properties.Remove('FileListSha256')
[IO.File]::WriteAllText($a03Manifest,(ConvertTo-Json -InputObject $a03Old -Depth 10),(New-Object System.Text.UTF8Encoding($true)))
$a03OldReview=Invoke-Wtp20SuiteOp -Operation 'backup-restore-review' -Argument $recovery.FullName -Language en
$a03OldRestore=Invoke-Wtp20SuiteOp -Operation 'backup-restore' -Argument @{Path=$a03OldReview.UserRestore.Root;Items=$a03OldReview.UserRestore.Items} -Consent -Language en
$a03Got=@($manifest.SchemaVersion,$manifest.FileList,$a03Line,$a03Rename,($a03Same.LinesEn -contains 'backup_changed'),$a03Untouched,$a03Full.LinesEn[0].StartsWith('Restored: '),($a03AfterHash -join ','),$a03AfterSize.Count,(@($a03OldReview.LinesEn)[-1] -like 'Unverified backup:*'),($a03OldRestore.LinesEn[0] -like 'Restored without a full check (unverified backup)*'),((Get-FileHash -LiteralPath $document).Hash -ceq $expected)) -join '|'
if ($a03Got -cne '2|backup_files.txt|True|backup_incomplete|True|True|True|test-data.txt|0|True|True|True') { throw ('A03 file list with SHA-256: '+$a03Got) }
Write-Output 'PASS A03 file list with SHA-256: rename and same-size change refused, older backup unverified'

$gameIds=@(Get-Wtp20GamePresetChoices en | ForEach-Object Id)
if ($gameIds.Count -ne 8 -or 'minecraft-java' -notin $gameIds) { throw 'Game catalog is incomplete.' }
$config=Join-Path $root 'options.txt'
[IO.File]::WriteAllText($config, "maxFps:30" + [Environment]::NewLine + "maxFps:45" + [Environment]::NewLine)
$expected=(Get-FileHash -LiteralPath $config).Hash
& $engine {
    param($Path)
    $script:WtpMigrationState=$Path
    function script:Get-Wtp20StatePath([string]$Child) { Join-Path $script:WtpMigrationState $Child }
} (Join-Path $root 'isolated-state')
$review=Invoke-Wtp20Workflow -Operation 'game-preset-review' -Argument @{Game='minecraft-java';Preset='fps';Config=$config;Exe='';Language='en'}
if (!$review.Keys.Count) { throw 'Minecraft preset review has no keys.' }
$applied=Invoke-Wtp20Workflow -Operation 'game-preset-run' -Argument $review -HostConsent -Consent
if ($applied.State -ne 'verified' -or (Get-FileHash -LiteralPath $config).Hash -ceq $expected) { throw "Minecraft test fixture was not updated: $($applied.Error)" }
$restored=Invoke-Wtp20Workflow -Operation 'game-preset-undo' -Argument $applied.Id -HostConsent -Consent
if ($restored.State -ne 'restored' -or (Get-FileHash -LiteralPath $config).Hash -cne $expected) { throw 'Minecraft test fixture did not restore byte-for-byte.' }
Write-Output 'PASS eight game presets and round-trip of a temporary Minecraft config'

$after=@(Get-Wtp20PowerPlans | Sort-Object Guid)
if ((ConvertTo-Json -InputObject $before -Compress) -cne (ConvertTo-Json -InputObject $after -Compress)) { throw 'Power plans changed during the test.' }
if (($policy -join '') -cne ((Get-ExecutionPolicy -List | ConvertTo-Json -Depth 2 -Compress) -join '')) { throw 'Execution policy changed during the test.' }
Write-Output 'MIGRATION-TEST-OK'
