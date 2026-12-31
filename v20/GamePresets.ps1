
function Get-Wtp20GamePresetChoices([ValidateSet('pl','en')][string]$Language='pl') {
    Import-Wtp20Component Games
    $catalog=Get-Wtp18GamePresetCatalog -ProjectRoot $script:projectRoot
    foreach ($game in $catalog.Games) {
        [pscustomobject]@{Id=$game.id;Text=$game.titles.$Language;Targets=@($game.configTargets);Processes=@($game.processNames)}
    }
}

function Get-Wtp20NativeGameReview {
    param($Selection)
    Import-Wtp20Component Games
    Set-Wtp18GamesLanguage $Selection.Language | Out-Null
    $parameters=@{GameId=$Selection.Game;Preset=$Selection.Preset;ProjectRoot=$script:projectRoot}
    $choice=Get-Wtp18GamePreset @parameters
    $config=$null
    $exe=$null
    $gpu=$null
    $keys=@()
    if ($Selection.Config) {
        $extension=[IO.Path]::GetExtension($Selection.Config)
        if ($extension -notin @('.txt','.cfg','.ini','.json','.vcfg')) { throw 'unsupported_file' }
        $file=Get-Wtp20LocalFile $Selection.Config $extension 16MB
        $target=@($choice.Game.configTargets | Where-Object fileName -ieq $file.Name)
        if ($target.Count -ne 1) { throw 'wrong_game_config' }
        $config=[pscustomobject]@{Path=$file.FullName;Sha256=(Get-Wtp20FileSha256 $file.FullName)}
        $keys=@($target[0].presets.($Selection.Preset).PSObject.Properties | ForEach-Object { "$($_.Name) → $($_.Value)" })
    }
    if ($Selection.Exe) {
        $file=Get-Wtp20LocalFile $Selection.Exe '.exe' 8GB
        if ($file.Name -notin @($choice.Game.processNames | ForEach-Object {[IO.Path]::GetFileNameWithoutExtension($_)+'.exe'})) {
            throw 'wrong_game_executable'
        }
        $exe=$file.FullName
        $gpu=Get-Wtp18UserGpuPreference -ExecutablePath $exe
    }
    if (!$config -and !$exe) { throw 'select_game_file' }
    [pscustomobject]@{GameId=$choice.Game.id;Preset=$Selection.Preset;Config=$config;Exe=$exe
        CurrentGpu=$gpu;Gpu=[int]$choice.Preset.gpuPreference;Language=$Selection.Language;Keys=$keys}
}

function Invoke-Wtp20NativeGamePreset {
    param($Plan,[switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    Import-Wtp20Component Games
    Set-Wtp18GamesLanguage $Plan.Language | Out-Null
    $configPath=if ($Plan.Config) { $Plan.Config.Path } else { '' }
    $fresh=Get-Wtp20NativeGameReview @{Game=$Plan.GameId;Preset=$Plan.Preset;Config=$configPath;Exe=$Plan.Exe;Language=$Plan.Language}
    if (($fresh.Config -and $fresh.Config.Sha256 -cne $Plan.Config.Sha256) -or
        ($fresh.CurrentGpu -and $fresh.CurrentGpu.Raw -cne $Plan.CurrentGpu.Raw)) { throw 'profile_plan_changed' }
    $selection=Get-Wtp18GamePreset -GameId $Plan.GameId -Preset $Plan.Preset -ProjectRoot $script:projectRoot
    foreach ($name in @($selection.Game.processNames)) {
        if (@(Get-Wtp18GameProcess -ProcessName $name | Where-Object SessionId -eq ([Diagnostics.Process]::GetCurrentProcess().SessionId)).Count) {
            throw 'game_is_running'
        }
    }
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $id=[guid]::NewGuid().ToString('N')
    $folder=Get-Wtp20StatePath "game-presets\$id"
    $journal=Join-Path $folder 'receipt.json'
    $record=[pscustomobject]@{SchemaVersion='wtp20.game-preset/1';Id=$id;Owner=$identity.User.Value;GameId=$Plan.GameId
        Preset=$Plan.Preset;State='pending';Config=$null;Gpu=$null;Error='';Timestamp=[DateTime]::UtcNow.ToString('o')}
    Write-Wtp20Json $journal $record
    $stage=Join-Path $folder 'staged'
    try {
        if ($fresh.Config) {
            # AUDIT: P0-08 D-10 - the new file is computed on a staged copy first. The journal gets
            # State=applying and ExpectedAfter before the real file changes, so an interruption at
            # any moment leaves a journal that undo accepts (file equals Before or ExpectedAfter).
            [void][IO.Directory]::CreateDirectory($stage)
            $staged=Join-Path $stage ([IO.Path]::GetFileName($fresh.Config.Path))
            [IO.File]::Copy($fresh.Config.Path,$staged,$false)
            if ((Get-Wtp20FileSha256 $staged) -cne $fresh.Config.Sha256) { throw 'profile_plan_changed' }
            $preview=@{GameId=$Plan.GameId;Preset=$Plan.Preset;ConfigPath=$staged;BackupDirectory=(Join-Path $stage 'backup');ProjectRoot=$script:projectRoot;Confirm=$false}
            $expected=Set-Wtp18GamePreset @preview -AllowAddKeys:($Plan.GameId -eq 'minecraft-java')
            if (!$expected.Verified) { throw 'game_config_not_verified' }
            $backup=Backup-Wtp18GameConfig -Path $fresh.Config.Path -BackupDirectory $folder
            if ($backup.Sha256 -cne $fresh.Config.Sha256) { throw 'profile_plan_changed' }
            $record.Config=[pscustomobject]@{Path=$backup.Path;Backup=$backup.Backup;Before=$backup.Sha256
                ExpectedAfter=$expected.AfterSha256;After='';Keys=@($expected.ChangedKeys);Restored=$false}
            $record.State='applying'
            Write-Wtp20Json $journal $record
            $parameters=@{GameId=$Plan.GameId;Preset=$Plan.Preset;ConfigPath=$backup.Path;BackupDirectory=$folder;ProjectRoot=$script:projectRoot;Confirm=$false}
            $result=Set-Wtp18GamePreset @parameters -AllowAddKeys:($Plan.GameId -eq 'minecraft-java')
            if (!$result.Verified) { throw 'game_config_not_verified' }
            $record.Config.After=$result.AfterSha256
            $record.Config.Keys=@($result.ChangedKeys)
            Write-Wtp20Json $journal $record
            if ($result.AfterSha256 -cne $expected.AfterSha256) { throw 'game_config_not_verified' }
        }
        if ($fresh.Exe) {
            # AUDIT: P0-08 D-10 - the expected registry string is journaled before the write,
            # built exactly as Set-Wtp18UserGpuPreference builds it.
            $tokens=@(([string]$fresh.CurrentGpu.Raw) -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '(?i)^GpuPreference\s*=' })
            $expectedRaw=((@($tokens)+@('GpuPreference='+$fresh.Gpu)) -join ';')+';'
            $record.Gpu=[pscustomobject]@{ExecutablePath=$fresh.Exe;RegistryRoot=$fresh.CurrentGpu.RegistryRoot
                Before=$fresh.CurrentGpu;ExpectedAfter=[pscustomobject]@{Raw=$expectedRaw;GpuPreference=$fresh.Gpu};After=$null;Restored=$false}
            $record.State='applying'
            Write-Wtp20Json $journal $record
            $result=Set-Wtp18UserGpuPreference -ExecutablePath $fresh.Exe -GpuPreference $fresh.Gpu -Confirm:$false
            $record.Gpu.After=$result.After
        }
        $record.State='verified'
    } catch {
        $record.State='recovery-required'
        $record.Error=$_.Exception.Message
    } finally {
        if ([IO.Directory]::Exists($stage)) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
    Write-Wtp20Json $journal $record
    return $record
}

function Get-Wtp20PresetField($Object,[string]$Name) {
    if ($null -ne $Object -and $Object.PSObject.Properties[$Name]) { return $Object.$Name }
    return $null
}

function Get-Wtp20GameReceipts {
    # AUDIT: P0-06 - each receipt is read on its own; a damaged one is listed as damaged.
    $parent=Get-Wtp20StatePath 'game-presets'
    if ([IO.Directory]::Exists($parent)) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $parent -Directory | Sort-Object LastWriteTime -Descending)) {
            if ($dir.Name -notmatch '^[0-9a-f]{32}$' -or $dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            $receipt=Join-Path $dir.FullName 'receipt.json'
            if (![IO.File]::Exists($receipt)) { continue }
            try {
                $record=Get-Content -LiteralPath $receipt -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                # AUDIT: RC2-11 - an 'unchanged' receipt recorded no change, so it offers no undo.
                if ([string]$record.State -notin @('restored','unchanged')) { $record | Add-Member -NotePropertyName Source -NotePropertyValue 'v20' -Force; $record }
            } catch {
                [pscustomobject]@{Id=$dir.Name;GameId='?';Preset='?';Timestamp=$dir.LastWriteTimeUtc.ToString('o');State='damaged';Source='v20'}
            }
        }
    }
    # AUDIT: P0-08 - presets applied from the v19 console keep game-preset-record.json under
    # %LOCALAPPDATA%\WinTunePro\runs\v18-tools; they are listed and can be undone here too.
    $runs=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'WinTunePro\runs\v18-tools'
    if (![IO.Directory]::Exists($runs)) { return }
    foreach ($dir in @(Get-ChildItem -LiteralPath $runs -Directory -Filter '*-game-preset-*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        $path=Join-Path $dir.FullName 'game-preset-record.json'
        if (![IO.File]::Exists($path)) { continue }
        try {
            $legacy=Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if ([string](Get-Wtp20PresetField $legacy 'State') -in @('restored','unchanged')) { continue }
            [pscustomobject]@{Id=('v19:'+$dir.Name);GameId=[string](Get-Wtp20PresetField $legacy 'GameId');Preset=[string](Get-Wtp20PresetField $legacy 'Preset')
                Timestamp=[string](Get-Wtp20PresetField $legacy 'GeneratedAt');State=[string](Get-Wtp20PresetField $legacy 'State');Source='v19';Path=$path}
        } catch {
            [pscustomobject]@{Id=('v19:'+$dir.Name);GameId='?';Preset='?';Timestamp=$dir.LastWriteTimeUtc.ToString('o');State='damaged';Source='v19';Path=$path}
        }
    }
}

function Undo-Wtp20LegacyGamePreset {
    # AUDIT: P0-08 - undo for a v19 game-preset-record.json, with the same read-back rules as v20.
    param([Parameter(Mandatory=$true)][string]$Name)
    if ($Name -notmatch '\A[0-9]{8}-[0-9]{6}-game-preset-[A-Za-z0-9_.-]+\z') { throw 'invalid_game_receipt' }
    $runs=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'WinTunePro\runs\v18-tools'
    $journal=Get-Wtp20LocalFile (Join-Path (Join-Path $runs $Name) 'game-preset-record.json') '.json' 1MB
    $record=Get-Content -LiteralPath $journal.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    $game=@(Get-Wtp20GamePresetChoices | Where-Object Id -eq ([string](Get-Wtp20PresetField $record 'GameId')))
    if ($game.Count -ne 1) { throw 'invalid_game_receipt' }
    foreach ($process in $game[0].Processes) {
        if (@(Get-Wtp18GameProcess -ProcessName $process | Where-Object SessionId -eq ([Diagnostics.Process]::GetCurrentProcess().SessionId)).Count) { throw 'game_is_running' }
    }
    $config=Get-Wtp20PresetField $record 'Config'
    if ($config) {
        $target=Get-Wtp20LocalFile ([string]$config.ConfigPath) ([IO.Path]::GetExtension([string]$config.ConfigPath)) 16MB
        if ($target.Name -notin @($game[0].Targets | ForEach-Object fileName)) { throw 'invalid_game_receipt' }
        $backup=Get-Wtp20LocalFile ([string]$config.Backup) ([IO.Path]::GetExtension([string]$config.Backup)) 16MB
        if (!$backup.FullName.StartsWith($journal.DirectoryName+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'invalid_game_receipt' }
        $hash=Get-Wtp20FileSha256 $target.FullName
        if ($hash -cne [string]$config.BeforeSha256) {
            if ($hash -cne [string](Get-Wtp20PresetField $config 'AfterSha256')) { throw 'game_config_changed_after_apply' }
            $result=Restore-Wtp18GamePreset -Path $target.FullName -BackupPath $backup.FullName -ExpectedBackupSha256 ([string]$config.BeforeSha256) -Confirm:$false
            if (!$result.ByteIdentical) { throw 'game_restore_not_verified' }
        }
    }
    $gpu=Get-Wtp20PresetField $record 'GpuPreference'
    if ($gpu -and (Get-Wtp20PresetField $gpu 'Before')) {
        $current=Get-Wtp18UserGpuPreference -ExecutablePath ([string]$gpu.ExecutablePath)
        $after=Get-Wtp20PresetField $gpu 'After'
        if ($current.Raw -cne [string]$gpu.Before.Raw) {
            if (!$after -or $current.Raw -cne [string]$after.Raw) { throw 'game_gpu_changed_after_apply' }
            if (!(Restore-Wtp18UserGpuPreference -Record $gpu -Confirm:$false).Restored) { throw 'game_restore_not_verified' }
        }
    }
    $record.State='restored'
    Write-Wtp20Json $journal.FullName $record
    $record
}

function Undo-Wtp20NativeGamePreset {
    param([ValidatePattern('^(?:[0-9a-f]{32}|v19:[0-9A-Za-z_.-]+)$')][string]$Id,[switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    Import-Wtp20Component Games
    if ($Id.StartsWith('v19:')) { return (Undo-Wtp20LegacyGamePreset -Name $Id.Substring(4)) }
    $folder=Get-Wtp20StatePath "game-presets\$Id"
    $journal=Get-Wtp20LocalFile (Join-Path $folder 'receipt.json') '.json' 1MB
    $record=Get-Content -LiteralPath $journal.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($record.SchemaVersion -ne 'wtp20.game-preset/1' -or $record.Id -cne $Id -or
        $record.Owner -cne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) { throw 'invalid_game_receipt' }
    $game=@(Get-Wtp20GamePresetChoices | Where-Object Id -eq $record.GameId)
    if ($game.Count -ne 1) { throw 'invalid_game_receipt' }
    foreach ($name in $game[0].Processes) {
        if (@(Get-Wtp18GameProcess -ProcessName $name | Where-Object SessionId -eq ([Diagnostics.Process]::GetCurrentProcess().SessionId)).Count) {
            throw 'game_is_running'
        }
    }
    if ($record.Config -and !$record.Config.Restored) {
        if ([IO.Path]::GetFileName($record.Config.Path) -notin @($game[0].Targets | ForEach-Object fileName)) { throw 'invalid_game_receipt' }
        $target=Get-Wtp20LocalFile $record.Config.Path ([IO.Path]::GetExtension($record.Config.Path)) 16MB -AllowEmpty
        $backup=Get-Wtp20LocalFile $record.Config.Backup ([IO.Path]::GetExtension($record.Config.Backup)) 16MB
        if ($backup.DirectoryName -ine $folder) { throw 'invalid_game_receipt' }
        $hash=Get-Wtp20FileSha256 $target.FullName
        if ($hash -cne $record.Config.Before) {
            # AUDIT: P0-08 - the file may equal the recorded After or, after an interruption,
            # the ExpectedAfter journaled before the write.
            $known=@([string]$record.Config.After,[string](Get-Wtp20PresetField $record.Config 'ExpectedAfter') | Where-Object { $_ })
            if ($hash -cnotin $known) {
                if ((Get-Wtp20FileSha256 $backup.FullName) -ine $record.Config.Before) { throw 'game_restore_not_verified' }
                $copy=Join-Path $folder 'recovered-original.bak'
                if (![IO.File]::Exists($copy)) { [IO.File]::Copy($backup.FullName,$copy,$false) }
                if ((Get-Wtp20FileSha256 $copy) -ine $record.Config.Before) { throw 'game_restore_not_verified' }
                throw 'game_config_recovered_copy'
            }
            $result=Restore-Wtp18GamePreset -Path $target.FullName -BackupPath $backup.FullName -ExpectedBackupSha256 $record.Config.Before -Confirm:$false
            if (!$result.ByteIdentical) { throw 'game_restore_not_verified' }
        }
        $record.Config.Restored=$true
        Write-Wtp20Json $journal.FullName $record
    }
    if ($record.Gpu -and !$record.Gpu.Restored) {
        $current=Get-Wtp18UserGpuPreference -ExecutablePath $record.Gpu.ExecutablePath
        if ($current.Raw -cne $record.Gpu.Before.Raw) {
            # AUDIT: P0-08 - accept the recorded After or the journaled ExpectedAfter.
            $expectedGpu=Get-Wtp20PresetField $record.Gpu 'ExpectedAfter'
            $known=@($(if ($record.Gpu.After) {[string]$record.Gpu.After.Raw}),$(if ($expectedGpu) {[string]$expectedGpu.Raw}) | Where-Object { $_ })
            if ($current.Raw -cnotin $known) { throw 'game_gpu_changed_after_apply' }
            if (!(Restore-Wtp18UserGpuPreference -Record $record.Gpu -Confirm:$false).Restored) { throw 'game_restore_not_verified' }
        }
        $record.Gpu.Restored=$true
    }
    $record.State='restored'
    Write-Wtp20Json $journal.FullName $record
    $record
}
