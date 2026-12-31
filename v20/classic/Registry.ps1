# Part of v20\classic: registry reads, writes with backup, and restore from the manifest.
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\core.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function Get-RegistryValueOrDefault {
    param([string]$Path,[string]$Name,$Default=$null)
    try { return (Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop).$Name } catch { return $Default }
}

function Get-PropSafe {
    # v16.9.3: StrictMode-safe property read. Under Set-StrictMode -Version Latest, reading a
    # property that does not exist on an object THROWS (it does not return $null). Several
    # DeviceGuard / BitLocker / SMB reads hit this on machines where the value is absent
    # (e.g. Win11 Home without a VBS entry) -> the whole script aborted with
    # "The property 'X' cannot be found on this object". This returns $Default instead.
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    try {
        $p = $Object.PSObject.Properties[$Name]
        if ($p) { return $p.Value }
    } catch { $null = $_ }
    return $Default
}

# FIX v14.5.1: Depth 8 -> 16 (manifest deepened by module options; truncation would silently corrupt rollback data).
function Export-RegistryKeyIfExists {
    param([Parameter(Mandatory)][string]$RegPath,[Parameter(Mandatory)][string]$Tag,
          [Parameter(Mandatory)][string]$BackupFolder,[Parameter(Mandatory)][string]$SessionId)
    $native=$RegPath -replace '^HKLM:','HKEY_LOCAL_MACHINE' -replace '^HKCU:','HKEY_CURRENT_USER'
    $dest=Join-Path $BackupFolder ("${SessionId}_" + (($Tag -replace '[^a-zA-Z0-9_-]','_')+'.reg'))
    if (Test-Path $RegPath) { & "$env:SystemRoot\System32\reg.exe" export $native $dest /y|Out-Null; return $dest }
    return $null
}

function Test-WtpLegacyValueEquals {
    param($Left, $Right)
    if ($Left -is [byte[]] -or $Right -is [byte[]]) {
        try { return ([Convert]::ToBase64String([byte[]]$Left) -ceq [Convert]::ToBase64String([byte[]]$Right)) } catch { return $false }
    }
    if ($Left -is [System.Array] -or $Right -is [System.Array]) {
        return ((@($Left) | ForEach-Object { [string]$_ }) -join "`0") -ceq ((@($Right) | ForEach-Object { [string]$_ }) -join "`0")
    }
    return $Left -eq $Right
}

function ConvertTo-WtpLegacyRegistryValue {
    param([Parameter(Mandatory)][string]$Type, $Value)
    switch ($Type) {
        'DWord'       { return [uint32]$Value }
        'QWord'       { return [uint64]$Value }
        'Binary'      { return [byte[]]@($Value) }
        'MultiString' { return [string[]]@($Value) }
        'ExpandString'{ return [string]$Value }
        default       { return [string]$Value }
    }
}

function Set-RegistryValueSafe {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)]$Value,
        [Parameter(Mandatory)][ValidateSet('DWord','QWord','String','ExpandString','Binary','MultiString')][string]$Type,
        [string]$Reason='',
        [switch]$RequiresRestart
    )

    $pathExisted = Test-Path -LiteralPath $Path -ErrorAction Stop
    $valueExisted = $false
    $old = $null
    $oldType = 'None'
    if ($pathExisted) {
        try {
            $keyObject = Get-Item -LiteralPath $Path -ErrorAction Stop
            $old = $keyObject.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($null -ne $old) {
                $valueExisted = $true
                $oldType = [string]$keyObject.GetValueKind($Name)
            }
        } catch {
            throw ('Registry state capture failed; no write attempted: ' + $Path + '\' + $Name + ': ' + $_.Exception.Message)
        }
    }

    $desiredValue = ConvertTo-WtpLegacyRegistryValue -Type $Type -Value $Value
    if ($valueExisted -and $oldType -eq $Type -and (Test-WtpLegacyValueEquals -Left $old -Right $desiredValue)) {
        Write-Log "Registry unchanged: $Path\$Name=$Value"
        $script:SkippedCount++
        return $true
    }

    if ($DryRun) {
        Write-Status (UI "  [DRYRUN] Rejestr: $Path\$Name = $Value (bylo: $old / $oldType)" "  [DRYRUN] Registry: $Path\$Name = $Value (was: $old / $oldType)") 'DarkGray'
        Write-Log "[DRYRUN] Registry: $Path\$Name = $Value (was: $old / $oldType)"
        return $true
    }

    $backup = Export-RegistryKeyIfExists -RegPath $Path -BackupFolder $script:RegistryBackupFolder -SessionId $script:SessionId -Tag (($Path -replace '[:\\/]','_')+'_'+$Name)
    $entry = [pscustomobject][ordered]@{
        EntryId=[guid]::NewGuid().ToString('N')
        Path=$Path
        Name=$Name
        Existed=[bool]$valueExisted
        PathExisted=[bool]$pathExisted
        OldValue=$old
        OldType=$oldType
        NewValue=$desiredValue
        NewType=$Type
        BackupFile=$backup
        CreatedKey=(-not $pathExisted)
        Reason=$Reason
        RequiresRestart=[bool]$RequiresRestart
        Status='BackedUp'
        VerifyStatus='NotRun'
        Error=$null
        StartedAt=(Get-Date).ToString('o')
        CompletedAt=$null
    }
    Set-WtpEvidence $entry $old $desiredValue $null 'pending'
    $actual=$null
    $script:Manifest.Registry += $entry
    Save-Manifest

    try {
        if (-not $pathExisted) { New-Item -Path $Path -Force -ErrorAction Stop | Out-Null }
        New-ItemProperty -Path $Path -Name $Name -PropertyType $Type -Value $desiredValue -Force -ErrorAction Stop | Out-Null
        $entry.Status = 'Applied'
        Save-Manifest

        $verifyKey = Get-Item -LiteralPath $Path -ErrorAction Stop
        $actual = $verifyKey.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $actualType = [string]$verifyKey.GetValueKind($Name)
        if ($actualType -ne $Type -or -not (Test-WtpLegacyValueEquals -Left $actual -Right $desiredValue)) {
            throw "Registry read-back mismatch: expected type=$Type value=$desiredValue; actual type=$actualType value=$actual"
        }

        $entry.Status = 'Verified'
        $entry.VerifyStatus = 'Verified'
        Set-WtpEvidence $entry $old $desiredValue $actual 'verified'
        $entry.CompletedAt = (Get-Date).ToString('o')
        Save-Manifest
        Write-Log "Registry set and verified: $Path\$Name=$Value [$Type] ($Reason)" -Level 'CHANGE'
        if ($RequiresRestart) { Add-RestartFlag "Registry: $Path\$Name" }
        return $true
    } catch {
        $entry.Status = if ($entry.Status -eq 'Applied') { 'VerifyFailed' } else { 'Failed' }
        $entry.VerifyStatus = if ($entry.Status -eq 'VerifyFailed') { 'VerifyFailed' } else { 'NotRun' }
        $entry.Error = $_.Exception.Message
        Set-WtpEvidence $entry $old $desiredValue $actual $entry.VerifyStatus $entry.Error
        $entry.CompletedAt = (Get-Date).ToString('o')
        try { Save-Manifest } catch { Write-WtpJournalFailure -Operation 'Save-Manifest' -ErrorRecord $_ }
        Write-Log "Registry FAILED: $Path\$Name -> $($_.Exception.Message)" -Level 'ERROR'
        Write-Status (UI "  BLAD rejestru: $Path\$Name" "  Registry FAILED: $Path\$Name") 'Red'
        $script:ErrorsCount++
        return $false
    }
}

function Set-RegistryDwordSafe  { param([Parameter(Mandatory)][string]$P,[Parameter(Mandatory)][string]$N,[Parameter(Mandatory)][UInt32]$V,[string]$R='',[switch]$Rst) Set-RegistryValueSafe -Path $P -Name $N -Value $V -Type DWord  -Reason $R -RequiresRestart:$Rst }

function Restore-RegistryFromManifest {
    param([string]$Path, [string]$Name, $RestoreEntry=$null)
    if ($DryRun) { return $true }
    try {
        $entry = $RestoreEntry
        if ($null -eq $entry) { $entry = @($script:Manifest.Registry | Where-Object { $_.Path -eq $Path -and $_.Name -eq $Name }) | Select-Object -Last 1 }
        if ($null -eq $entry) { return $false }

        $existed = if ($entry.PSObject.Properties['Existed']) { [bool]$entry.Existed }
                   else { $null -ne (Get-PropSafe $entry 'OldValue' $null) }
        Assert-WtpRegistryPostImage $entry $path $name $existed
                if (-not $existed) {
            if (Test-Path -LiteralPath $Path) {
                Remove-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue
                $key = Get-Item -LiteralPath $Path -ErrorAction Stop
                if ($null -ne $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)) {
                    throw 'Registry value still exists after removal.'
                }
                if ($entry.PSObject.Properties['PathExisted'] -and -not [bool]$entry.PathExisted -and
                    $key.GetValueNames().Count -eq 0 -and $key.GetSubKeyNames().Count -eq 0) {
                    Remove-Item -LiteralPath $Path -ErrorAction Stop
                    if (Test-Path -LiteralPath $Path) { throw 'Created registry key remains after rollback.' }
                }
            }
            return $true
        }

        $type = [string](Get-PropSafe $entry 'OldType' (Get-PropSafe $entry 'Type' 'DWord'))
        if ($type -notin @('DWord','QWord','String','ExpandString','Binary','MultiString')) {
            throw "Unsupported original registry type: $type"
        }
        $value = ConvertTo-WtpLegacyRegistryValue -Type $type -Value $entry.OldValue
        if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force -ErrorAction Stop | Out-Null }
        New-ItemProperty -LiteralPath $Path -Name $Name -PropertyType $type -Value $value -Force -ErrorAction Stop | Out-Null

        $key = Get-Item -LiteralPath $Path -ErrorAction Stop
        $actualType = [string]$key.GetValueKind($Name)
        $actual = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($actualType -ne $type -or -not (Test-WtpLegacyValueEquals -Left $actual -Right $value)) {
            throw 'Registry read-back mismatch after direct restore.'
        }
        return $true
    }
    catch {
        Write-Log "Direct registry restore FAILED: $Path\$Name - $($_.Exception.Message)" -Level 'ERROR'
        $script:ErrorsCount++
        return $false
    }
}
