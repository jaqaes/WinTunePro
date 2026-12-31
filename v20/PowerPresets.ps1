# Legacy power-plan templates. Creates a new scheme and does not activate it.
# Loaded inside Engine.psm1.

function Get-Wtp20PowerPresetTable {
    param([Parameter(Mandatory=$true)][string]$Goal)
    # AC/DC order: cpu min, cpu max, boost, cooling, usb, aspm, disk idle, screen, sleep.
    switch ($Goal) {
        'max' { return @{Name='WinTunePro Max';Note='Max performance';Ac=@(8,100,2,1,0,0,0,900,0);Dc=@(5,100,0,1,1,2,600,300,1800)} }
        'cool' { return @{Name='WinTunePro Gaming Cool';Note='Cooler gaming, turbo capped on AC';Ac=@(10,98,3,1,1,0,1200,300,900);Dc=@(10,100,0,1,1,2,600,180,600)} }
        'silent' { return @{Name='WinTunePro Silent';Note='Quiet work';Ac=@(5,85,0,1,1,1,1200,300,900);Dc=@(5,70,0,1,1,2,600,180,600)} }
        'work' { return @{Name='WinTunePro Balanced Work';Note='Balanced work';Ac=@(5,100,3,1,1,1,1200,600,1800);Dc=@(5,90,0,1,1,2,600,300,900)} }
        default { throw 'unknown_preset' }
    }
}

# AUDIT: MIG-07 - the v19 power functions the window and v20\classic use, one copy in v20\shared.
. (Join-Path $PSScriptRoot 'shared\Power.ps1')

function Get-Wtp20PowerPresetLimits {
    # AUDIT: P1-05b - one range table for the custom plan window and the engine check.
    # Order: cpu min %, cpu max %, boost 0-6, cooling 0-1, USB suspend 0-1, ASPM 0-2,
    # disk idle s, screen off s, sleep s (0 = never).
    @{Min=@(0,0,0,0,0,0,0,0,0);Max=@(100,100,6,1,1,2,86400,86400,86400)}
}

function New-Wtp20PowerPreset {
    param(
        [ValidateSet('max','cool','silent','work','custom')][string]$Goal,
        $Custom,
        [switch]$PowerLab,
        [switch]$HostConsent,
        [switch]$Consent
    )
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    $table = if ($Goal -eq 'custom') { $Custom } else { Get-Wtp20PowerPresetTable $Goal }
    if (!$table -or [string]$table.Name -notmatch '^[^"\p{C}]{1,64}$' -or
        @($table.Ac).Count -ne 9 -or @($table.Dc).Count -ne 9) { throw 'invalid_power_values' }
    $limits=Get-Wtp20PowerPresetLimits
    for ($i=0;$i -lt 9;$i++) {
        $min=$limits.Min[$i]
        $max=$limits.Max[$i]
        if ([long]$table.Ac[$i] -lt $min -or [long]$table.Ac[$i] -gt $max -or [long]$table.Dc[$i] -lt $min -or [long]$table.Dc[$i] -gt $max) { throw 'invalid_power_values' }
    }
    if ($table.Ac[0] -gt $table.Ac[1] -or $table.Dc[0] -gt $table.Dc[1]) { throw 'invalid_power_values' }
    $DryRun=$false
    $pairs = @(
        @{Sub='54533251-82be-4824-96c1-47b60b740d00';Set='893dee8e-2bef-41e0-89c6-b55d0929964c';Index=0;Required=$true}
        @{Sub='54533251-82be-4824-96c1-47b60b740d00';Set='bc5038f7-23e0-4960-96da-33abaf5935ec';Index=1;Required=$true}
        @{Sub='54533251-82be-4824-96c1-47b60b740d00';Set='be337238-0d82-4146-a960-4f3749d470c7';Index=2;Required=$false}
        @{Sub='54533251-82be-4824-96c1-47b60b740d00';Set='94d3a615-a899-4ac5-ae2b-e4d8f634367f';Index=3;Required=$false}
        @{Sub='2a737441-1930-4402-8d77-b2bebba308a3';Set='48e6b7a6-50f5-4782-a5d4-53bb8f07e226';Index=4;Required=$false}
        @{Sub='501a4d13-42af-4429-9fd1-a8218c268e20';Set='ee12f906-d277-404b-b6da-e5fa1a576df5';Index=5;Required=$false}
        @{Sub='0012ee47-9041-4b5d-9b77-535fba8b1442';Set='6738e2c4-e8a5-4a42-b16a-e040e769756e';Index=6;Required=$false}
        @{Sub='7516b95f-f776-4464-8c53-06167f40cc99';Set='3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e';Index=7;Required=$false}
        @{Sub='238c9fa8-0aad-41ed-83f4-97be242c8f20';Set='29f6c1db-86da-48c5-9fdb-f2b67b1f44da';Index=8;Required=$false}
    )
    $active = Get-Wtp20ActivePowerGuid
    $backupDir = Get-Wtp20StatePath 'power-backups'
    [void][IO.Directory]::CreateDirectory($backupDir)
    $backup = Join-Path $backupDir ('active-'+[guid]::NewGuid().ToString('N')+'.pow')
    Save-Wtp20PowerFile -File $backup -Guid $active
    $source=if ($Goal -eq 'custom') { [string]$Custom.Source } else { $active }
    $guid=(New-WtpPowerSchemeCloneVerified -SourceGuids @($source)).Guid
    # AUDIT: A2-05 - distinguish required settings from optional settings and report both outcomes.
    $verified = 0
    $skipped = 0
    try {
        Invoke-Wtp20PowerCfg @('/changename',$guid,[string]$table.Name,[string]$table.Note) | Out-Null
        foreach ($pair in $pairs) {
            foreach ($source in @('ac','dc')) {
                $value=[uint32]$(if ($source -eq 'ac') { $table.Ac[$pair.Index] } else { $table.Dc[$pair.Index] })
                try {
                    Set-WtpPowerSettingValueIndexVerified -Guid $guid -SubGroup $pair.Sub -Setting $pair.Set -Value $value -PowerSource $source | Out-Null
                    $verified++
                } catch {
                    if ($pair.Required) { throw }
                    $skipped++
                }
            }
        }
        # AUDIT: P1-05a - the final check sits inside the cleanup block, so a late failure no
        # longer leaves the new plan behind.
        $final=@(Get-Wtp20PowerPlans | Where-Object Guid -eq $guid)
        if ($final.Count -ne 1 -or $final[0].Name -cne $table.Name -or $final[0].Active) { throw 'power_creation_not_verified' }
    } catch {
        $failure=$_
        # AUDIT: P1-05a - the previous plan comes back first, then the new plan is removed.
        try {
            if ($active -and $active -ne $guid -and (Get-Wtp20ActivePowerGuid) -eq $guid) { Invoke-Wtp20PowerCfg @('/setactive',$active) | Out-Null }
        } catch { $null=$_ }
        try {
            if ((Get-Wtp20ActivePowerGuid) -ne $guid) { Invoke-Wtp20PowerCfg @('/delete',$guid) | Out-Null }
        } catch { $null=$_ }
        throw $failure
    }
    [pscustomobject]@{Guid=$guid;Name=[string]$table.Name;Backup=$backup;Activated=$false;Verified=$verified;Skipped=$skipped}
}

function Save-Wtp20PowerFile([string]$File,[string]$Guid) {
    Invoke-Wtp20PowerCfg @('/export',$File,$Guid) | Out-Null
    if (![IO.File]::Exists($File) -or (Get-Item -LiteralPath $File).Length -le 0) { throw 'power_export_failed' }
}

function Invoke-Wtp20PowerManage {
    param([string]$Operation,$Argument,[switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    $DryRun=$false
    if ($Operation -notin @('export-all','export-one')) {
        Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    }
    Use-Wtp20Mutation {
        $before=Get-Wtp20ActivePowerGuid
        $lines=switch ($Operation) {
            'export-all' {
                $saved=Backup-AllPowerPlans -DestinationRoot $Argument.Path
                "$($saved[0]) .pow | $($saved[1])"
            }
            'export-one' {
                if ([IO.File]::Exists($Argument.Path)) { throw 'power_export_destination_exists' }
                Save-Wtp20PowerFile -File $Argument.Path -Guid $Argument.Guid
                $Argument.Path
            }
            'create' {
                $created=New-Wtp20PowerPreset -Goal 'custom' -Custom $Argument -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent
                "$($created.Name) [$($created.Guid)]"
                "AC/DC: $($created.Verified) ✓ / $($created.Skipped) —"
                $created.Backup
            }
            'import' {
                $files=@(foreach ($candidate in @($Argument.Files)) { Get-Wtp20LocalFile $candidate '.pow' 16MB })
                if (!$files.Count -or $files.Count -gt 64) { throw 'invalid_power_import_selection' }
                if ($Argument.Reset) { throw 'factory_reset_requires_verified_restore_point' }
                $id=[guid]::NewGuid().ToString('N')
                $state=Get-Wtp20StatePath "power-backups\import-$id.json"
                $record=[ordered]@{Operation='import';ActiveBefore=$before;Entries=@();State='in-progress'}
                Write-Wtp20Json $state $record
                foreach ($file in $files) {
                    $guid=[guid]::NewGuid().ToString()
                    $entry=[ordered]@{Input=$file.FullName;Guid=$guid;State='pending';Error=''}
                    $record.Entries+=@($entry)
                    Write-Wtp20Json $state $record
                    try {
                        Invoke-WtpPowerCfgChecked -Arguments @('/import',$file.FullName,$guid) | Out-Null
                        if (!(Test-WtpPowerSchemeExists -Guid $guid)) { throw 'power_import_not_verified' }
                        $entry.State='verified'
                        "✓ $($file.Name) [$guid]"
                    } catch {
                        $entry.State='failed'
                        $entry.Error=$_.Exception.Message
                        "! $($file.Name) | $($entry.Error)"
                    }
                    Write-Wtp20Json $state $record
                }
                $record.State=if (@($record.Entries | Where-Object State -ne 'verified').Count) { 'partial' } else { 'verified' }
                Write-Wtp20Json $state $record
                $state
            }
            'delete' {
                $ids=@($Argument.Guids)
                if (!$ids.Count -or $before -in $ids) { throw 'power_active_cannot_delete' }
                foreach ($record in @(Get-Wtp20PowerRecords (Get-Wtp20PowerStore))) {
                    if ($record.State -in $script:openPowerStates -and
                        ($record.BeforeGuid -in $ids -or $record.TargetGuid -in $ids)) { throw 'power_recovery_pending' }
                }
                $listed=@(Get-WtpPowerSchemeGuidsVerified)
                foreach ($guid in $ids) { if ($guid -notin $listed) { throw 'power_selection_changed' } }
                $saved=Backup-AllPowerPlans -DestinationRoot (Get-Wtp20StatePath 'power-backups')
                $state=Join-Path $saved[1] 'delete.json'
                $record=[ordered]@{Operation='delete';ActiveBefore=$before;Entries=@();State='in-progress'}
                Write-Wtp20Json $state $record
                foreach ($guid in $ids) {
                    $entry=[ordered]@{Guid=$guid;State='pending';Error=''}
                    $record.Entries+=@($entry)
                    Write-Wtp20Json $state $record
                    try {
                        if ((Get-Wtp20ActivePowerGuid) -eq $guid) { throw 'power_active_cannot_delete' }
                        Invoke-WtpPowerCfgChecked -Arguments @('/delete',$guid) | Out-Null
                        if (Test-WtpPowerSchemeExists -Guid $guid) { throw 'power_delete_not_verified' }
                        $entry.State='verified'
                        "✓ $guid"
                    } catch {
                        $entry.State='failed'
                        $entry.Error=$_.Exception.Message
                        "! $guid | $($entry.Error)"
                    }
                    Write-Wtp20Json $state $record
                }
                $record.State=if (@($record.Entries | Where-Object State -ne 'verified').Count) { 'partial' } else { 'verified' }
                Write-Wtp20Json $state $record
                $saved[1]
            }
            default { throw 'unknown_power_operation' }
        }
        if ((Get-Wtp20ActivePowerGuid) -ne $before) { throw 'power_active_changed_during_operation' }
        New-Wtp20Suite @($lines) @($lines)
    }
}
