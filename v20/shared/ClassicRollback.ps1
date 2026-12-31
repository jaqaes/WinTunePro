# Part of v20\shared: undo of a classic session (named by responsibility in beta 13); v19 functions used by the window and by v20\classic,
# from the WinTunePro 19 files scripts\library.ps1 (MIG-09 changes are marked AUDIT).

function Invoke-Rollback {
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^(?!\.{1,2}$)[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$')]
        [string]$RollbackSessionId
    )

    if ($DryRun) { Write-Host (UI '[DRYRUN] Przywracanie sesji pominiete.' '[DRYRUN] Session restore skipped.') -ForegroundColor Yellow; return }
    Assert-Admin
    $rf = Join-Path $script:RootFolder $RollbackSessionId
    Assert-WtpLegacyTrustedItem -Path $rf
    $rm = Join-Path $rf 'manifest.json'
    $rmBackup = $rm + '.bak'
    foreach ($inputPath in @($rm,$rmBackup)) {
        if (Test-Path -LiteralPath $inputPath) { Assert-WtpLegacyTrustedItem -Path $inputPath }
    }
    if (-not (Test-Path -LiteralPath $rm)) {
        $available = @(
            Get-ChildItem -LiteralPath $script:RootFolder -Directory -ErrorAction SilentlyContinue |
                Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'manifest.json') } |
                Sort-Object Name -Descending |
                Select-Object -ExpandProperty Name
        )
        $availableStr = if ($available.Count -gt 0) {
            (UI "Dostepne sesje rollback:`n" "Available rollback sessions:`n") +
                (($available | ForEach-Object { "  - $_" }) -join [Environment]::NewLine)
        } else {
            UI "Brak zapisanych sesji w: $script:RootFolder" "No saved sessions in: $script:RootFolder"
        }
        throw (UI "Nie znaleziono manifestu sesji '$RollbackSessionId'.`n$availableStr" "Session manifest '$RollbackSessionId' was not found.`n$availableStr")
    }

    function Read-WtpRollbackManifest {
        param([string]$PrimaryPath, [string]$BackupPath)
        try {
            return Get-Content -LiteralPath $PrimaryPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        }
        catch {
            $corrupt = $PrimaryPath + '.corrupt-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
            try { Copy-Item -LiteralPath $PrimaryPath -Destination $corrupt -ErrorAction Stop } catch { $null = $_ }
            if (Test-Path -LiteralPath $BackupPath) {
                try {
                    Write-Log "Primary rollback manifest is invalid; using atomic backup: $BackupPath" -Level 'WARN'
                    return Get-Content -LiteralPath $BackupPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                }
                catch {
                    throw "Primary and backup rollback manifests are invalid. Corrupt copy: $corrupt"
                }
            }
            throw "Rollback manifest is invalid and no valid backup exists. Corrupt copy: $corrupt"
        }
    }

    function Save-WtpRollbackManifest {
        param([Parameter(Mandatory)]$ManifestObject)
        $parent = Split-Path -Parent $rm
        $leaf = Split-Path -Leaf $rm
        $tmp = Join-Path $parent ('.' + $leaf + '.' + [guid]::NewGuid().ToString('N') + '.rollback.tmp')
        $replaceBackup = Join-Path $parent ('.' + $leaf + '.' + [guid]::NewGuid().ToString('N') + '.rollback.bak')
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        try {
            $json = $ManifestObject | ConvertTo-Json -Depth 24 -WarningAction Stop
            [System.IO.File]::WriteAllText($tmp, ($json + [Environment]::NewLine), $utf8)
            if ([System.IO.File]::Exists($rm)) {
                try {
                    [System.IO.File]::Replace($tmp, $rm, $replaceBackup, $true)
                    Copy-Item -LiteralPath $replaceBackup -Destination $rmBackup -Force -ErrorAction Stop
                    Remove-Item -LiteralPath $replaceBackup -Force -ErrorAction SilentlyContinue
                }
                catch {
                    Copy-Item -LiteralPath $rm -Destination $rmBackup -Force -ErrorAction Stop
                    Move-Item -LiteralPath $tmp -Destination $rm -Force -ErrorAction Stop
                }
            }
            else {
                Move-Item -LiteralPath $tmp -Destination $rm -ErrorAction Stop
            }
        }
        finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $replaceBackup -Force -ErrorAction SilentlyContinue
        }
    }

    function Set-WtpRollbackEntryResult {
        param(
            [Parameter(Mandatory)]$Entry,
            [Parameter(Mandatory)][string]$Status,
            [string]$ErrorMessage = ''
        )
        foreach ($pair in @{
            RollbackStatus = $Status
            RollbackError = $ErrorMessage
            RollbackCompletedAt = (Get-Date).ToString('o')
        }.GetEnumerator()) {
            if ($Entry.PSObject.Properties[$pair.Key]) { $Entry.PSObject.Properties[$pair.Key].Value = $pair.Value }
            else { $Entry | Add-Member -NotePropertyName $pair.Key -NotePropertyValue $pair.Value }
        }
    }

    # AUDIT: RC3-04 (P0-04) - a repeated rollback must not touch entries that an earlier run
    # already restored (RolledBack) or deliberately left alone (Skipped). Only unfinished
    # entries (no status, RollbackFailed) are tried again; a later user change is reported
    # as rollback_conflict and left for the user instead of being overwritten.
    $script:WtpRollbackAlreadyDone = 0
    $restoredNow = @{ Registry = @(); Services = @() }
    function Test-WtpRollbackEntryFinished {
        param($Entry)
        if ($null -eq $Entry) { return $false }
        $statusProperty = $Entry.PSObject.Properties['RollbackStatus']
        if (-not $statusProperty) { return $false }
        if ([string]$statusProperty.Value -in @('RolledBack','Skipped')) {
            $script:WtpRollbackAlreadyDone++
            return $true
        }
        return $false
    }

    function Register-WtpRollbackFailure {
        param([string]$Context, $Entry, [System.Management.Automation.ErrorRecord]$Failure)
        $message = $Failure.Exception.Message
        if ($Entry) { Set-WtpRollbackEntryResult -Entry $Entry -Status 'RollbackFailed' -ErrorMessage $message }
        # Write-Log with ERROR increments ErrorsCount once.
        Write-Log "$Context FAILED: $message" -Level 'ERROR'
        try { Save-WtpRollbackManifest -ManifestObject $mf } catch { Write-Log "Could not persist rollback failure: $($_.Exception.Message)" -Level 'ERROR' }
    }

    # AUDIT: RC3-33 - the helpers that need nothing from this scope (registry value compare, DNS, power
    # scheme, post-rollback validation) are in shared\RollbackHelpers.ps1, loaded before this file.

    $mf = Read-WtpRollbackManifest -PrimaryPath $rm -BackupPath $rmBackup
    if ([string](Get-PropSafe $mf 'RecoverySchema' '') -ne 'TrustedLegacy-v1' -or
        [string](Get-PropSafe $mf 'SessionId' '') -cne $RollbackSessionId) { throw 'Legacy recovery metadata is missing or does not match the requested session.' }
    # AUDIT: P0-09 - under another administrator's UAC approval the desk user owns the session;
    # WinTunePro 20 refuses sessions with HKCU values in that case before this point.
    $currentSid = if ($env:WTP20_FOREIGN_ADMIN -eq '1' -and $env:WTP20_OWNER_SID) { [string]$env:WTP20_OWNER_SID } else { [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
    if ([string](Get-PropSafe $mf 'UserSid' '') -cne $currentSid) { throw 'Recovery blocked: use the same Windows account that created this session.' }
    # AUDIT: RC3-05 - inspect the actual manifest, even after fallback to the backup.
    if ($env:WTP20_FOREIGN_ADMIN -eq '1' -and ($mf | ConvertTo-Json -Depth 24 -Compress) -match 'HKCU:|HKEY_CURRENT_USER') {
        throw 'foreign_admin_user_scope'
    }
    # Imported registry code must come from the protected original session.
    # Keep a separate array even for older manifests and single-operation sessions.
    # AUDIT: RC3-01 (P0-01) - 0, 1 or many AdvancedOperations stay an array (fixed on 13.12, marker added in the night).
    $advancedEntries = @(Get-PropSafe $mf 'AdvancedOperations' @() | Where-Object { $null -ne $_ })
    foreach ($operation in $advancedEntries) {
        foreach ($field in @('BackupFile')) {
            if ([string](Get-PropSafe $operation 'RollbackStatus' '') -in @('RolledBack','Skipped')) { continue }
            $backupReference = [string](Get-PropSafe $operation $field '')
            if ($backupReference) { Assert-WtpLegacyBackupPath -Path $backupReference -SessionPath $rf }
        }
    }
    $restartRestores = New-Object System.Collections.Generic.List[string]
    Write-Status (UI "Rollback sesji: $RollbackSessionId" "Rolling back session: $RollbackSessionId") 'Yellow'
    $rollbackAll = $RollbackModules -contains 'All'

    # AUDIT: RC4-01 - each section of the undo is one step shown in the window; an undo never stops half-way.
    $undoStep = { param($Pl, $En) if (Get-Command Step-WtpProgress -ErrorAction SilentlyContinue) { Set-WtpProgressTotal 8; $null = Step-WtpProgress -Pl $Pl -En $En -NoStop } }
    & $undoStep 'Rejestr' 'Registry'
    if ($rollbackAll -or $RollbackModules -contains 'Registry') {
        $entries = @(Get-PropSafe $mf 'Registry' @() | Where-Object { $null -ne $_ })
        [array]::Reverse($entries)
        foreach ($entry in $entries) {
            if (Test-WtpRollbackEntryFinished $entry) { continue }
            try {
                $path = [string](Get-PropSafe $entry 'Path' '')
                $name = [string](Get-PropSafe $entry 'Name' '')
                if (-not $path -or -not $name) { throw 'registry manifest entry has no Path or Name' }

                $hasExisted = $null -ne $entry.PSObject.Properties['Existed']
                $existed = if ($hasExisted) { [bool]$entry.Existed } else { $null -ne (Get-PropSafe $entry 'OldValue' $null) }
                $oldValue = Get-PropSafe $entry 'OldValue' $null
                $oldType = [string](Get-PropSafe $entry 'OldType' (Get-PropSafe $entry 'Type' 'DWord'))

                Assert-WtpRegistryPostImage $entry $path $name $existed
                if (-not $existed) {
                    if (Test-Path -LiteralPath $path) {
                        Remove-ItemProperty -LiteralPath $path -Name $name -ErrorAction SilentlyContinue
                        $key = Get-Item -LiteralPath $path -ErrorAction Stop
                        if ($null -ne $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)) {
                            throw 'registry value still exists after removal'
                        }
                    }
                }
                else {
                    if ($oldType -notin @('DWord','QWord','String','ExpandString','Binary','MultiString')) {
                        throw "unsupported original registry type: $oldType"
                    }
                    if (-not (Test-Path -LiteralPath $path)) { New-Item -Path $path -Force -ErrorAction Stop | Out-Null }
                    $typedOld = ConvertTo-WtpRollbackRegistryValue -Type $oldType -Value $oldValue
                    New-ItemProperty -LiteralPath $path -Name $name -PropertyType $oldType -Value $typedOld -Force -ErrorAction Stop | Out-Null
                    $key = Get-Item -LiteralPath $path -ErrorAction Stop
                    $actualType = [string]$key.GetValueKind($name)
                    $actual = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                    if ($actualType -ne $oldType -or -not (Test-WtpRollbackValueEqual $actual $typedOld)) {
                        throw "registry read-back mismatch: expected $oldType/$typedOld, actual $actualType/$actual"
                    }
                }
                Set-WtpRollbackEntryResult -Entry $entry -Status 'RolledBack'
                $restoredNow.Registry += $entry
                Save-WtpRollbackManifest -ManifestObject $mf
                Write-Log "Registry restored and verified: $path\$name" -Level 'CHANGE'
                if ([bool](Get-PropSafe $entry 'RequiresRestart' $false)) {
                    [void]$restartRestores.Add("Registry rollback: $path\$name")
                }
            }
            catch { Register-WtpRollbackFailure -Context "Registry rollback $path\$name" -Entry $entry -Failure $_ }
        }
    }

    & $undoStep 'Usługi' 'Services'
    if ($rollbackAll -or $RollbackModules -contains 'Services') {
        $entries = @(Get-PropSafe $mf 'Services' @() | Where-Object { $null -ne $_ })
        [array]::Reverse($entries)
        foreach ($entry in $entries) {
            if (Test-WtpRollbackEntryFinished $entry) { continue }
            try {
                $name = [string](Get-PropSafe $entry 'Name' '')
                $oldStart = [string](Get-PropSafe $entry 'OldStartMode' '')
                if ($oldStart -eq 'Auto') { $oldStart = 'Automatic' }
                if ($oldStart -notin @('Automatic','Manual','Disabled')) { throw "invalid original startup type: $oldStart" }
                # AUDIT: RC3-04 (P0-04) - startup type changed after the session (neither the
                # value before nor the value set by the session): keep the user's choice.
                $newStart = [string](Get-PropSafe $entry 'NewStartMode' '')
                if ($newStart -eq 'Auto') { $newStart = 'Automatic' }
                if ($newStart) {
                    $escapedLive = $name.Replace("'", "''")
                    $live = Get-CimInstance -OperationTimeoutSec 30 Win32_Service -Filter "Name='$escapedLive'" -ErrorAction Stop | Select-Object -First 1
                    if (-not $live) { throw 'service missing before rollback' }
                    $liveStart = if ([string]$live.StartMode -eq 'Auto') { 'Automatic' } else { [string]$live.StartMode }
                    if ($liveStart -notin @($oldStart,$newStart)) { throw 'rollback_conflict' }
                }
                Set-Service -Name $name -StartupType $oldStart -ErrorAction Stop

                $oldState = [string](Get-PropSafe $entry 'OldState' '')
                $current = Get-Service -Name $name -ErrorAction Stop
                if ($oldState -eq 'Running' -and $current.Status -ne 'Running') { Start-Service -Name $name -ErrorAction Stop }
                if ($oldState -eq 'Stopped' -and $current.Status -ne 'Stopped') { Stop-Service -Name $name -Force -ErrorAction Stop }

                $escaped = $name.Replace("'", "''")
                $verify = Get-CimInstance -OperationTimeoutSec 30 Win32_Service -Filter "Name='$escaped'" -ErrorAction Stop | Select-Object -First 1
                if (-not $verify) { throw 'service missing during read-back' }
                $actualStart = if ([string]$verify.StartMode -eq 'Auto') { 'Automatic' } else { [string]$verify.StartMode }
                if ($actualStart -ne $oldStart) { throw "startup read-back mismatch: expected=$oldStart actual=$actualStart" }
                if ($oldState -in @('Running','Stopped') -and [string]$verify.State -ne $oldState) {
                    throw "state read-back mismatch: expected=$oldState actual=$($verify.State)"
                }
                Set-WtpRollbackEntryResult -Entry $entry -Status 'RolledBack'
                $restoredNow.Services += $entry
                Save-WtpRollbackManifest -ManifestObject $mf
                Write-Log "Service restored and verified: $name -> $oldStart / $oldState" -Level 'CHANGE'
            }
            catch { Register-WtpRollbackFailure -Context "Service rollback $name" -Entry $entry -Failure $_ }
        }
    }

    & $undoStep 'Plany zasilania' 'Power plans'
    if ($rollbackAll -or $RollbackModules -contains 'Power') {
        $power = Get-PropSafe $mf 'Power'
        $transactions = @(Get-PropSafe $power 'Transactions' @() | Where-Object { $null -ne $_ })
        [array]::Reverse($transactions)
        foreach ($entry in $transactions) {
            if (Test-WtpRollbackEntryFinished $entry) { continue }
            try {
                $activeBefore =([string](Get-PropSafe $entry 'ActiveBefore' '')).ToLowerInvariant()
                $createdGuid = ([string](Get-PropSafe $entry 'CreatedGuid' '')).ToLowerInvariant()
                if (-not $activeBefore) { throw 'missing original active power scheme GUID' }

                $target=[string](Get-PropSafe $entry 'ActiveAfter' (Get-PropSafe $entry 'TargetGuid' $createdGuid))
                if ($target -and (Get-WtpRollbackActivePowerGuid) -notin @($activeBefore,$target)) { throw 'rollback_conflict' }
                $out = Invoke-WtpPowerCfgLimited @('/setactive',$activeBefore)
                if ($LASTEXITCODE -ne 0) { throw "powercfg /setactive failed: $(($out | Out-String).Trim())" }
                if ((Get-WtpRollbackActivePowerGuid) -ne $activeBefore) { throw 'original power scheme was not reactivated' }

                if ([bool](Get-PropSafe $entry 'CreatedBySession' $false) -and $createdGuid -and (Test-WtpRollbackPowerScheme $createdGuid)) {
                    $out = Invoke-WtpPowerCfgLimited @('/delete',$createdGuid)
                    if ($LASTEXITCODE -ne 0) { throw "powercfg /delete failed: $(($out | Out-String).Trim())" }
                    if (Test-WtpRollbackPowerScheme $createdGuid) { throw 'session power scheme still exists after deletion' }
                }
                Set-WtpRollbackEntryResult -Entry $entry -Status 'RolledBack'
                Save-WtpRollbackManifest -ManifestObject $mf
                Write-Log "Power transaction restored and verified: active=$activeBefore removed=$createdGuid" -Level 'CHANGE'
            }
            catch { Register-WtpRollbackFailure -Context 'Power transaction rollback' -Entry $entry -Failure $_ }
        }

        # Backward compatibility for manifests created before power transactions existed.
        # AUDIT: RC3-04 (P0-04) - the legacy section is restored once; the result is stored on $mf.Power.
        if ($transactions.Count -eq 0 -and $power -and $power.PSObject.Properties['ActiveBefore'] -and -not (Test-WtpRollbackEntryFinished $power)) {
            try {
                $legacy = [string]$mf.Power.ActiveBefore
                if ($legacy -notmatch '(?i)([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})') { throw 'invalid legacy ActiveBefore value' }
                $legacyGuid = $Matches[1].ToLowerInvariant()
                $out = Invoke-WtpPowerCfgLimited @('/setactive',$legacyGuid)
                if ($LASTEXITCODE -ne 0 -or (Get-WtpRollbackActivePowerGuid) -ne $legacyGuid) { throw 'legacy power scheme restore failed' }
                Set-WtpRollbackEntryResult -Entry $mf.Power -Status 'RolledBack'
                Save-WtpRollbackManifest -ManifestObject $mf
                Write-Log "Legacy power scheme restored and verified: $legacyGuid" -Level 'CHANGE'
            }
            catch { Register-WtpRollbackFailure -Context 'Legacy power rollback' -Entry $mf.Power -Failure $_ }
        }
    }

    & $undoStep 'DNS' 'DNS'
    if ($rollbackAll -or $RollbackModules -contains 'DNS') {
        $transactions = @(Get-PropSafe $mf 'DnsTransactions' @() | Where-Object { $null -ne $_ })
        [array]::Reverse($transactions)
        foreach ($entry in $transactions) {
            if (Test-WtpRollbackEntryFinished $entry) { continue }
            try {
                $adapter = Get-WtpRollbackAdapter -Entry $entry
                if (-not $adapter) { throw 'network adapter cannot be resolved by GUID, description, or name' }

                $old4 = @(ConvertTo-WtpRollbackDnsList -Addresses @(Get-PropSafe $entry 'OldIPv4' @()))
                $old6 = @(ConvertTo-WtpRollbackDnsList -Addresses @(Get-PropSafe $entry 'OldIPv6' @()))
                $old = @($old4) + @($old6)
                $oldMode = [string](Get-PropSafe $entry 'OldAssignmentMode' '')
                $oldMode4 = [string](Get-PropSafe $entry 'OldIPv4AssignmentMode' '')
                $oldMode6 = [string](Get-PropSafe $entry 'OldIPv6AssignmentMode' '')

                if ($oldMode4 -in @('Automatic','Static') -and $oldMode6 -in @('Automatic','Static')) {
                    Set-WtpRollbackDnsFamily -Adapter $adapter -AddressFamily IPv4 -AssignmentMode $oldMode4 -Addresses $old4
                    Set-WtpRollbackDnsFamily -Adapter $adapter -AddressFamily IPv6 -AssignmentMode $oldMode6 -Addresses $old6
                } elseif ($oldMode -eq 'Automatic') {
                    Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ResetServerAddresses -ErrorAction Stop
                } elseif ($oldMode -eq 'Static') {
                    if ($old.Count -eq 0) { throw 'DNS manifest marks the original mode as Static but contains no original server addresses' }
                    Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $old -ErrorAction Stop
                } elseif ($old.Count -eq 0) {
                    Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ResetServerAddresses -ErrorAction Stop
                } else {
                    Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $old -ErrorAction Stop
                }

                $actual4 = @(ConvertTo-WtpRollbackDnsList -Addresses @(
                    (Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses
                ))
                $actual6 = @(ConvertTo-WtpRollbackDnsList -Addresses @(
                    (Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv6 -ErrorAction Stop).ServerAddresses
                ))
                $actualSnapshot = Get-WtpRollbackDnsAssignmentSnapshot -Adapter $adapter -Entry $entry
                $actualMode = [string]$actualSnapshot.AssignmentMode

                if ($oldMode4 -in @('Automatic','Static') -and $oldMode6 -in @('Automatic','Static')) {
                    if ([string]$actualSnapshot.IPv4AssignmentMode -ne $oldMode4 -or [string]$actualSnapshot.IPv6AssignmentMode -ne $oldMode6) {
                        throw "DNS assignment-mode read-back mismatch: expected v4=$oldMode4/v6=$oldMode6; actual v4=$($actualSnapshot.IPv4AssignmentMode)/v6=$($actualSnapshot.IPv6AssignmentMode)"
                    }
                    if ($oldMode4 -eq 'Static' -and (($actual4 -join "`0") -ne ($old4 -join "`0"))) {
                        throw "DNS IPv4 read-back mismatch: expected $($old4 -join ','), actual $($actual4 -join ',')"
                    }
                    if ($oldMode6 -eq 'Static' -and (($actual6 -join "`0") -ne ($old6 -join "`0"))) {
                        throw "DNS IPv6 read-back mismatch: expected $($old6 -join ','), actual $($actual6 -join ',')"
                    }
                } elseif ($oldMode -eq 'Automatic') {
                    if ($actualMode -ne 'Automatic') {
                        throw "DNS assignment-mode read-back mismatch: expected Automatic, actual $actualMode"
                    }
                }
                elseif ($oldMode -eq 'Static') {
                    if ($actualMode -ne 'Static') {
                        throw "DNS assignment-mode read-back mismatch: expected Static, actual $actualMode"
                    }
                    if (($actual4 -join "`0") -ne ($old4 -join "`0") -or ($actual6 -join "`0") -ne ($old6 -join "`0")) {
                        throw "DNS read-back mismatch: expected v4=$($old4 -join ',') v6=$($old6 -join ','); actual v4=$($actual4 -join ',') v6=$($actual6 -join ',')"
                    }
                }
                elseif ($old.Count -gt 0 -and (($actual4 -join "`0") -ne ($old4 -join "`0") -or ($actual6 -join "`0") -ne ($old6 -join "`0"))) {
                    throw "Legacy DNS read-back mismatch: expected v4=$($old4 -join ',') v6=$($old6 -join ','); actual v4=$($actual4 -join ',') v6=$($actual6 -join ',')"
                }

                Set-WtpRollbackEntryResult -Entry $entry -Status 'RolledBack'
                Save-WtpRollbackManifest -ManifestObject $mf
                Write-Log "DNS restored and verified: $($adapter.Name) / $actualMode" -Level 'CHANGE'
            }
            catch { Register-WtpRollbackFailure -Context 'DNS rollback' -Entry $entry -Failure $_ }
        }

        # Compatibility fallback for sessions created before per-adapter DNS journaling.
        $netBackupPath = Join-Path $rf 'Backups\network_before_full.json'
        # AUDIT: RC3-04 (P0-04) - legacy DNS backup is applied once; LegacyDnsRollbackStatus remembers it.
        $legacyDnsDone = [string](Get-PropSafe $mf 'LegacyDnsRollbackStatus' '') -eq 'RolledBack'
        if ($legacyDnsDone) { $script:WtpRollbackAlreadyDone++ }
        if ($transactions.Count -eq 0 -and -not $legacyDnsDone -and (Test-Path -LiteralPath $netBackupPath)) {
            try {
                Assert-WtpLegacyTrustedItem -Path $netBackupPath
                $netBackup = Get-Content -LiteralPath $netBackupPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                foreach ($group in @($netBackup.DNS | Group-Object InterfaceAlias)) {
                    $adapter = Get-NetAdapter -ErrorAction Stop | Where-Object Name -eq ([string]$group.Name) | Select-Object -First 1
                    if (-not $adapter) { throw "adapter not found: $($group.Name)" }
                    $old4 = @()
                    $old6 = @()
                    foreach ($item in @($group.Group)) {
                        if ([string]$item.AddressFamily -match '^(2|IPv4|InterNetwork)$') { $old4 += @($item.ServerAddresses) }
                        elseif ([string]$item.AddressFamily -match '^(23|IPv6|InterNetworkV6)$') { $old6 += @($item.ServerAddresses) }
                    }
                    $old4 = @(ConvertTo-WtpRollbackDnsList $old4)
                    $old6 = @(ConvertTo-WtpRollbackDnsList $old6)
                    $old = @($old4) + @($old6)
                    if ($old.Count -eq 0) { Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ResetServerAddresses -ErrorAction Stop }
                    else { Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $old -ErrorAction Stop }
                }
                if ($mf.PSObject.Properties['LegacyDnsRollbackStatus']) { $mf.LegacyDnsRollbackStatus = 'RolledBack' }
                else { $mf | Add-Member -NotePropertyName LegacyDnsRollbackStatus -NotePropertyValue 'RolledBack' }
                Save-WtpRollbackManifest -ManifestObject $mf
                Write-Log 'Legacy DNS backup restored.' -Level 'CHANGE'
            }
            catch { Register-WtpRollbackFailure -Context 'Legacy DNS rollback' -Entry $null -Failure $_ }
        }
    }

    & $undoStep 'Ustawienia karty sieciowej' 'Network adapter settings'
    if ($rollbackAll -or $RollbackModules -contains 'NetworkAdapterAdvanced') {
        $entries = @(Get-PropSafe $mf 'NetworkAdapterAdvanced' @() | Where-Object { $null -ne $_ })
        [array]::Reverse($entries)
        foreach ($entry in $entries) {
            if (Test-WtpRollbackEntryFinished $entry) { continue }
            try {
                $adapter = Get-WtpRollbackAdapter -Entry $entry
                if (-not $adapter) { throw 'network adapter cannot be resolved' }
                $keyword = [string](Get-PropSafe $entry 'RegistryKeyword' '')
                $old = @(Get-PropSafe $entry 'OldRegistryValue' @())
                Set-NetAdapterAdvancedProperty -Name $adapter.Name -RegistryKeyword $keyword -RegistryValue $old -ErrorAction Stop
                $actual = Get-NetAdapterAdvancedProperty -Name $adapter.Name -RegistryKeyword $keyword -ErrorAction Stop | Select-Object -First 1
                if (-not $actual -or ((@($actual.RegistryValue) -join "`0") -ne ($old -join "`0"))) {
                    throw "NIC advanced property read-back mismatch for $keyword"
                }
                Set-WtpRollbackEntryResult -Entry $entry -Status 'RolledBack'
                Save-WtpRollbackManifest -ManifestObject $mf
                Write-Log "NIC advanced property restored and verified: $($adapter.Name) / $keyword" -Level 'CHANGE'
            }
            catch { Register-WtpRollbackFailure -Context 'NIC advanced rollback' -Entry $entry -Failure $_ }
        }
    }

    & $undoStep 'Zasilanie karty sieciowej' 'Network adapter power'
    if ($rollbackAll -or $RollbackModules -contains 'NetworkAdapterPower') {
        $entries = @(Get-PropSafe $mf 'NetworkAdapterPower' @() | Where-Object { $null -ne $_ })
        [array]::Reverse($entries)
        foreach ($entry in $entries) {
            if (Test-WtpRollbackEntryFinished $entry) { continue }
            try {
                $adapter = Get-WtpRollbackAdapter -Entry $entry
                if (-not $adapter) { throw 'network adapter cannot be resolved' }
                $old = [string](Get-PropSafe $entry 'OldAllowComputerToTurnOffDevice' '')
                if ($old -notin @('Enabled','Disabled')) { throw "unsupported original adapter power value: $old" }
                Set-NetAdapterPowerManagement -Name $adapter.Name -AllowComputerToTurnOffDevice $old -ErrorAction Stop
                $actual = Get-NetAdapterPowerManagement -Name $adapter.Name -ErrorAction Stop | Select-Object -First 1
                if ([string](Get-PropSafe $actual 'AllowComputerToTurnOffDevice' '') -ne $old) {
                    throw 'adapter power read-back mismatch'
                }
                Set-WtpRollbackEntryResult -Entry $entry -Status 'RolledBack'
                Save-WtpRollbackManifest -ManifestObject $mf
                Write-Log "Adapter power restored and verified: $($adapter.Name) -> $old" -Level 'CHANGE'
            }
            catch { Register-WtpRollbackFailure -Context 'Adapter power rollback' -Entry $entry -Failure $_ }
        }
    }

    & $undoStep 'Wykluczenia Defendera' 'Defender exclusions'
    if ($rollbackAll -or $RollbackModules -contains 'Defender') {
        $entries = @(Get-PropSafe $mf 'DefenderExclusions' @() | Where-Object { $null -ne $_ })
        [array]::Reverse($entries)
        foreach ($entry in $entries) {
            if (Test-WtpRollbackEntryFinished $entry) { continue }
            try {
                $path = [string](Get-PropSafe $entry 'Path' '')
                if ([bool](Get-PropSafe $entry 'AddedBySession' $false)) {
                    Remove-MpPreference -ExclusionPath $path -ErrorAction Stop
                    $after = Get-MpPreference -ErrorAction Stop
                    $stillExists = @($after.ExclusionPath | Where-Object {
                        try { [System.IO.Path]::GetFullPath([string]$_).TrimEnd('\') -ieq [System.IO.Path]::GetFullPath($path).TrimEnd('\') }
                        catch { [string]$_ -ieq $path }
                    }).Count -gt 0
                    if ($stillExists) { throw 'Defender exclusion still exists after removal' }
                }
                Set-WtpRollbackEntryResult -Entry $entry -Status 'RolledBack'
                Save-WtpRollbackManifest -ManifestObject $mf
                Write-Log "Defender exclusion rollback verified: $path" -Level 'CHANGE'
            }
            catch { Register-WtpRollbackFailure -Context 'Defender exclusion rollback' -Entry $entry -Failure $_ }
        }
    }


    $advancedModulesRequested = @($RollbackModules)
    & $undoStep 'Pozostałe zmiany' 'Other changes'
    [array]::Reverse($advancedEntries)
    foreach ($entry in $advancedEntries) {
        $entryModule = [string](Get-PropSafe $entry 'Module' 'AdvancedOperations')
        $shouldRollback = $rollbackAll -or
            $advancedModulesRequested -contains 'AdvancedOperations' -or
            $advancedModulesRequested -contains $entryModule
        if (-not $shouldRollback) { continue }
        if (Test-WtpRollbackEntryFinished $entry) { continue }
        try {
            $operationType = [string](Get-PropSafe $entry 'OperationType' '')
            $keepProtection = $false
            switch ($operationType) {
                'DefenderPreference' {
                    $name = [string](Get-PropSafe $entry 'Name' '')
                    $oldValue = Get-PropSafe $entry 'OldValue' $null
                    # AUDIT: N7 - Renovation only turns Defender protection on. Undoing that would turn
                    # real-time (or another) protection off again, and with Tamper Protection the write
                    # fails anyway. Such an entry is skipped with a note instead of being undone.
                    if ($name -like 'Disable*' -and ($oldValue -eq $true -or [string]$oldValue -in @('True','1'))) {
                        $keepProtection = $true
                        break
                    }
                    $parameters = @{ ErrorAction = 'Stop' }
                    $parameters[$name] = $oldValue
                    Set-MpPreference @parameters
                    $after = Get-MpPreference -ErrorAction Stop
                    $actualProperty = $after.PSObject.Properties[$name]
                    if (-not $actualProperty) { throw "Defender preference unavailable during rollback: $name" }
                    $actual = $actualProperty.Value
                    if (-not (Test-WtpLegacyValueEquals -Left $actual -Right $oldValue) -and [string]$actual -ne [string]$oldValue) {
                        throw "Defender preference rollback mismatch: $name"
                    }
                }
                'ScheduledTaskEnabled' {
                    $taskPath = [string](Get-PropSafe $entry 'TaskPath' '')
                    $taskName = [string](Get-PropSafe $entry 'TaskName' '')
                    $oldEnabled = [bool](Get-PropSafe $entry 'OldEnabled' $false)
                    if ($oldEnabled) {
                        Enable-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction Stop | Out-Null
                    } else {
                        Disable-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction Stop | Out-Null
                    }
                    $actualTask = Get-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction Stop
                    $actualEnabled = [string]$actualTask.State -ne 'Disabled'
                    if ($actualEnabled -ne $oldEnabled) { throw "Scheduled-task rollback mismatch: $taskPath$taskName" }
                }
                'RegistryKeyDelete' {
                    $path = [string](Get-PropSafe $entry 'Path' '')
                    $backupFile = [string](Get-PropSafe $entry 'BackupFile' '')
                    if (-not (Test-Path -LiteralPath $backupFile -PathType Leaf)) { throw "Registry-key backup is missing: $backupFile" }
                    if (Test-Path -LiteralPath $path) { throw 'rollback_conflict' }
                    $output = & "$env:SystemRoot\System32\reg.exe" import $backupFile 2>&1
                    $exitCode = $LASTEXITCODE
                    if ($exitCode -ne 0) { throw "reg.exe import failed. ExitCode=$exitCode Output=$($output -join ' ')" }
                    if (-not (Test-Path -LiteralPath $path)) { throw "Registry key was not restored: $path" }
                }
                'LocalUserEnabled' {
                    $name = [string](Get-PropSafe $entry 'Name' '')
                    $oldEnabled = [bool](Get-PropSafe $entry 'OldEnabled' $false)
                    if ($oldEnabled) { Enable-LocalUser -Name $name -ErrorAction Stop }
                    else { Disable-LocalUser -Name $name -ErrorAction Stop }
                    $actualEnabled = [bool](Get-LocalUser -Name $name -ErrorAction Stop).Enabled
                    if ($actualEnabled -ne $oldEnabled) { throw "Local-user rollback mismatch: $name" }
                }
                'SmbServerSetting' {
                    $name = [string](Get-PropSafe $entry 'Name' '')
                    $oldValue = [bool](Get-PropSafe $entry 'OldValue' $false)
                    $parameters = @{ Force = $true; ErrorAction = 'Stop' }
                    $parameters[$name] = $oldValue
                    Set-SmbServerConfiguration @parameters
                    $after = Get-SmbServerConfiguration -ErrorAction Stop
                    $actual = [bool]$after.PSObject.Properties[$name].Value
                    if ($actual -ne $oldValue) { throw "SMB server-setting rollback mismatch: $name" }
                }
                'ServiceStartupExtended' {
                    $name = [string](Get-PropSafe $entry 'Name' '')
                    $oldMode = [string](Get-PropSafe $entry 'OldMode' '')
                    if ([string]::IsNullOrWhiteSpace($name) -or $oldMode -notin @('auto','delayed-auto','demand','disabled','boot','system')) {
                        throw 'Invalid extended service-startup rollback entry.'
                    }
                    # AUDIT: RC3-04 - Renovation journals these as advanced operations, not Services.
                    $newMode = [string](Get-PropSafe $entry 'NewMode' '')
                    $liveMode = Get-RenovationServiceMode -Name $name
                    if (!$liveMode -or ($newMode -and $liveMode -notin @($oldMode,$newMode))) { throw 'rollback_conflict' }
                    if ($liveMode -eq $oldMode) { break }
                    $output = & "$env:SystemRoot\System32\sc.exe" config $name start= $oldMode 2>&1
                    $exitCode = $LASTEXITCODE
                    if ($exitCode -ne 0) {
                        throw "sc.exe service-startup rollback failed. Service=$name ExitCode=$exitCode Output=$($output -join ' ')"
                    }
                    $escapedName = $name.Replace("'", "''")
                    $after = Get-CimInstance -OperationTimeoutSec 30 Win32_Service -Filter ("Name='{0}'" -f $escapedName) -ErrorAction Stop | Select-Object -First 1
                    if (-not $after) { throw "Service unavailable after startup rollback: $name" }
                    $serviceKey = "HKLM:\SYSTEM\CurrentControlSet\Services\$name"
                    $actualDelayed = 0
                    if ([string]$after.StartMode -eq 'Auto') {
                        try { $actualDelayed = [int](Get-ItemProperty -LiteralPath $serviceKey -Name DelayedAutoStart -ErrorAction Stop).DelayedAutoStart } catch { $actualDelayed = 0 }
                    }
                    $actualMode = switch ([string]$after.StartMode) {
                        'Auto'     { if ($actualDelayed -eq 1) { 'delayed-auto' } else { 'auto' } }
                        'Manual'   { 'demand' }
                        'Disabled' { 'disabled' }
                        'Boot'     { 'boot' }
                        'System'   { 'system' }
                        default    { [string]$after.StartMode }
                    }
                    if ($actualMode -ne $oldMode) {
                        throw "Service-startup rollback mismatch: $name expected=$oldMode actual=$actualMode"
                    }
                }
                'HibernationState' {
                    $oldEnabled = [bool](Get-PropSafe $entry 'OldEnabled' $false)
                    $mode = if ($oldEnabled) { 'on' } else { 'off' }
                    $output = Invoke-WtpPowerCfgLimited @('/hibernate',$mode)
                    $exitCode = $LASTEXITCODE
                    if ($exitCode -ne 0) {
                        throw "Hibernation rollback failed. ExitCode=$exitCode Output=$($output -join ' ')"
                    }
                    $actual = [int64](Get-ItemPropertyValue -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name 'HibernateEnabled' -ErrorAction Stop) -ne 0
                    if ($actual -ne $oldEnabled) {
                        throw "Hibernation rollback mismatch: expected=$oldEnabled actual=$actual"
                    }
                }
                'ServiceRunningState' {
                    $name = [string](Get-PropSafe $entry 'Name' '')
                    $oldState = [string](Get-PropSafe $entry 'OldState' '')
                    if ($oldState -notin @('Running','Stopped','Paused')) {
                        throw "Unsupported service state in rollback entry: $oldState"
                    }
                    $liveState = [string](Get-Service -Name $name -ErrorAction Stop).Status
                    $newState = [string](Get-PropSafe $entry 'NewState' '')
                    if ($newState -and $liveState -notin @($oldState,$newState)) { throw 'rollback_conflict' }
                    if ($liveState -eq $oldState) { break }
                    if ($oldState -eq 'Running') {
                        Start-Service -Name $name -ErrorAction Stop
                    }
                    elseif ($oldState -eq 'Stopped') {
                        Stop-Service -Name $name -ErrorAction Stop
                    }
                    else {
                        $currentService = Get-Service -Name $name -ErrorAction Stop
                        if ([string]$currentService.Status -eq 'Stopped') {
                            Start-Service -Name $name -ErrorAction Stop
                            $currentService.WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Running, [TimeSpan]::FromSeconds(35))
                        }
                        Suspend-Service -Name $name -ErrorAction Stop
                    }
                    $deadline = (Get-Date).AddSeconds(35)
                    do {
                        $actualService = Get-Service -Name $name -ErrorAction Stop
                        if ([string]$actualService.Status -eq $oldState) { break }
                        Start-Sleep -Milliseconds 500
                    } while ((Get-Date) -lt $deadline)
                    $actualService = Get-Service -Name $name -ErrorAction Stop
                    if ([string]$actualService.Status -ne $oldState) {
                        throw "Service-state rollback mismatch: $name expected=$oldState actual=$($actualService.Status)"
                    }
                }

                'FileMove' {
                    $originalPath = [string](Get-PropSafe $entry 'OriginalPath' '')
                    $backupPath = [string](Get-PropSafe $entry 'BackupPath' '')
                    if (-not (Test-Path -LiteralPath $backupPath -PathType Leaf)) {
                        throw "File backup is missing: $backupPath"
                    }
                    if (Test-Path -LiteralPath $originalPath) {
                        $conflictPath = $originalPath + '.rollback-conflict-' + (Get-Date -Format 'yyyyMMddHHmmssfff')
                        Move-Item -LiteralPath $originalPath -Destination $conflictPath -ErrorAction Stop
                        if ((Test-Path -LiteralPath $originalPath) -or -not (Test-Path -LiteralPath $conflictPath -PathType Leaf)) {
                            throw "Rollback conflict file could not be preserved: $originalPath"
                        }
                        $entry.RollbackConflictPath = $conflictPath
                        Save-WtpRollbackManifest -ManifestObject $mf
                    }
                    $originalParent = Split-Path -Parent $originalPath
                    if (-not (Test-Path -LiteralPath $originalParent -PathType Container)) {
                        New-Item -ItemType Directory -Path $originalParent -Force -ErrorAction Stop | Out-Null
                    }
                    Move-Item -LiteralPath $backupPath -Destination $originalPath -ErrorAction Stop
                    if (-not (Test-Path -LiteralPath $originalPath -PathType Leaf) -or (Test-Path -LiteralPath $backupPath)) {
                        throw "File rollback read-back failed: $originalPath"
                    }
                }
                'PowerSchemesFactoryResetBoundary' {
                    $backupFolder = [string](Get-PropSafe $entry 'BackupFolder' '')
                    throw "Factory power-scheme reset requires manual recovery from verified .pow exports: $backupFolder"
                }
                'WinREEnableBoundary' {
                    $bcdBackup = [string](Get-PropSafe $entry 'BcdBackup' '')
                    throw "WinRE enablement has no item-level automatic rollback. Use the verified restore point or BCD backup: $bcdBackup"
                }
                'DirectoryRename' {
                    $originalPath = [string](Get-PropSafe $entry 'OriginalPath' '')
                    $backupPath = [string](Get-PropSafe $entry 'BackupPath' '')
                    if (-not (Test-Path -LiteralPath $backupPath -PathType Container)) {
                        throw "Directory backup is missing: $backupPath"
                    }
                    if (Test-Path -LiteralPath $originalPath) {
                        $conflictPath = $originalPath + '.rollback-conflict-' + (Get-Date -Format 'yyyyMMddHHmmssfff')
                        Rename-Item -LiteralPath $originalPath -NewName ([System.IO.Path]::GetFileName($conflictPath)) -ErrorAction Stop
                        if ((Test-Path -LiteralPath $originalPath) -or -not (Test-Path -LiteralPath $conflictPath)) {
                            throw "Rollback conflict directory could not be preserved: $originalPath"
                        }
                        $entry.RollbackConflictPath = $conflictPath
                        Save-WtpRollbackManifest -ManifestObject $mf
                    }
                    Rename-Item -LiteralPath $backupPath -NewName ([System.IO.Path]::GetFileName($originalPath)) -ErrorAction Stop
                    if (-not (Test-Path -LiteralPath $originalPath -PathType Container) -or (Test-Path -LiteralPath $backupPath)) {
                        throw "Directory rollback read-back failed: $originalPath"
                    }
                }
                default {
                    throw "Unsupported advanced-operation rollback type: $operationType"
                }
            }
            if ($keepProtection) {
                $protectionName = [string](Get-PropSafe $entry 'Name' '')
                Set-WtpRollbackEntryResult -Entry $entry -Status 'Skipped' -ErrorMessage 'Defender protection stays on; not undone on purpose.'
                Save-WtpRollbackManifest -ManifestObject $mf
                Write-Log "Defender preference left on purpose (protection stays on): $protectionName" -Level 'WARN'
                Write-Host (UI ("  Pominieto: ochrona Defendera ($protectionName) zostaje wlaczona; cofanie nie wylacza zabezpieczen.") ("  Skipped: Defender protection ($protectionName) stays on; undo does not turn protection off.")) -ForegroundColor Yellow
                continue
            }
            Set-WtpRollbackEntryResult -Entry $entry -Status 'RolledBack'
            Save-WtpRollbackManifest -ManifestObject $mf
            Write-Log "Advanced operation restored and verified: $operationType / $entryModule" -Level 'CHANGE'
        }
        catch {
            Register-WtpRollbackFailure -Context ('Advanced operation rollback: ' + [string](Get-PropSafe $entry 'OperationType' 'unknown')) -Entry $entry -Failure $_
        }
    }

    if ($script:WtpRollbackAlreadyDone -gt 0) {
        Write-Log "Rollback skipped entries finished by an earlier run: $script:WtpRollbackAlreadyDone" -Level 'INFO'
        Write-Host (UI "  Pominięto $script:WtpRollbackAlreadyDone zmian cofniętych lub pominiętych wcześniej." "  Skipped $script:WtpRollbackAlreadyDone changes already restored or skipped earlier.") -ForegroundColor DarkGray
    }
    Write-Log "Rollback modules: $($RollbackModules -join ', ')" -Level 'INFO'
    $script:Manifest.Notes += "Rollback modules used: $($RollbackModules -join ', ')"
    foreach ($restartReason in @($restartRestores)) { Add-RestartFlag $restartReason }
    Write-Status (UI '==> Walidacja po rollbacku...' '==> Post-rollback validation...') 'Cyan'
    # AUDIT: RC3-27 - check only this run. An earlier rollback may have been followed by user changes.
    try { Invoke-WtpPostRollbackValidation -ManifestObject ([pscustomobject]$restoredNow) }
    catch { Write-Log "Post-rollback validation failed: $($_.Exception.Message)" -Level 'ERROR' }

    if ($script:ErrorsCount -gt 0) {
        Write-Status (UI "Rollback zakonczony z bledami: $script:ErrorsCount. Sprawdz log i manifest sesji." "Rollback completed with errors: $script:ErrorsCount. Check the log and session manifest.") 'Red'
        throw "Rollback did not fully complete. Errors: $script:ErrorsCount"
    }
    if ($restartRestores.Count -gt 0) {
        Write-Status (UI 'Rollback zakonczony i zweryfikowany. Cofniete zmiany jadra/sterownika wymagaja restartu.' 'Rollback completed and verified. Restored kernel/driver changes require a restart.') 'Yellow'
    } else {
        Write-Status (UI 'Rollback zakonczony i zweryfikowany. Restart systemu nie jest wymagany.' 'Rollback completed and verified. A system restart is not required.') 'Green'
    }
}
