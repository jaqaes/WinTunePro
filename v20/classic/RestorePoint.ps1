# Part of v20\classic: the system restore point before a change.
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\core.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function New-SystemRestorePointCompat {
    <#
    .SYNOPSIS
        FIX v14.0.1: Checkpoint-Computer i Enable-ComputerRestore NIE ISTNIEJA w PowerShell 7.
        Poprzednia wersja po cichu nie tworzyla zadnego punktu przywracania (CommandNotFoundException
        ladowal w pustym catch). Ta wersja wykonuje operacje przez Windows PowerShell 5.1
        i WERYFIKUJE, ze punkt faktycznie powstal.
    .OUTPUTS
        $true gdy punkt istnieje po operacji, $false w przeciwnym razie.
    #>
    param([Parameter(Mandatory)][string]$Description)
    $script:WtpReusedRestorePoint = ''
    $ps51 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path $ps51)) { return $false }
    # AUDIT: W3 - Checkpoint-Computer only warns and creates nothing within 24 hours of any earlier
    # point (Windows Update's too), and the callers pass fixed descriptions, so a point found by its
    # description alone could be days old. The description now carries the session and time, and
    # only a point with a higher SequenceNumber than before the call counts as created.
    $stamp = [guid]::NewGuid().ToString('N')
    $Description = ('{0} [{1}]' -f $Description.Substring(0,[Math]::Min(210,$Description.Length)), $stamp)
    $quoted = $Description.Replace("'", "''")
    $cmd = @"
`$before = [int64](@(Get-ComputerRestorePoint -ErrorAction SilentlyContinue | ForEach-Object { [int64]`$_.SequenceNumber }) + @(0) | Measure-Object -Maximum).Maximum
try {
    `$rpFailed = `$false
    `$ProgressPreference = 'SilentlyContinue'
    Checkpoint-Computer -Description '$quoted' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningVariable rpWarn -WarningAction SilentlyContinue
    if (`$rpWarn) { Write-Output ('RP_ERR: ' + (`$rpWarn -join ' ')) }
} catch { `$rpFailed = `$true; Write-Output ('RP_ERR: ' + `$_.Exception.Message) }
`$rp = Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Where-Object { [int64]`$_.SequenceNumber -gt `$before -and `$_.Description -eq '$quoted' } | Select-Object -First 1
if (`$rp) { Write-Output 'RP_VERIFIED' } else {
    Write-Output 'RP_MISSING'
    # Windows makes one point per 24 hours and only warns. A point made in that time also comes
    # before this change, so it is used; an older one, a cancelled one or an error is not.
    # Only a single, recognised frequency warning without a terminating error.
    if (!`$rpFailed -and @(`$rpWarn).Count -eq 1 -and
        [string]`$rpWarn -match '(?i)(restore point|punkt\w* przywracania)' -and
        [string]`$rpWarn -match '(?i)(already|już|juz|ostatni\w*|within the past)' -and
        [string]`$rpWarn -match '(?i)(1440\s*min|24\s*(hour|godz))') {
        `$recent = Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Where-Object { `$_.RestorePointType -ne 13 } | Sort-Object { [int64]`$_.SequenceNumber } | Select-Object -Last 1
        if (`$recent -and [string]`$recent.CreationTime -match '^(\d{14})\.\d{6}([+-]\d{3})`$') {
            `$made = [DateTime]::SpecifyKind([DateTime]::ParseExact(`$Matches[1], 'yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture), 'Utc').AddMinutes(-[int]`$Matches[2])
            `$age = ([DateTime]::UtcNow - `$made).TotalMinutes
            if (`$age -ge 0 -and `$age -lt 1440) { Write-Output ('RP_RECENT:' + `$made.ToLocalTime().ToString('dd.MM.yyyy HH:mm', [Globalization.CultureInfo]::InvariantCulture)) }
        }
    }
}
"@
    $out = & $ps51 -NoProfile -NonInteractive -Command $cmd 2>&1
    $outText = ($out | Out-String)
    if ($outText -match 'RP_ERR:') {
        $errMsg = (($out | Where-Object { "$_" -match 'RP_ERR:' }) -join '; ')
        Write-Log "Restore point: $errMsg" -Level 'WARN'
    }
    if ($LASTEXITCODE -eq 0 -and @($out) -ccontains 'RP_VERIFIED') { return $true }
    $reused = @($out | Where-Object { "$_" -cmatch '^RP_RECENT:\d{2}\.\d{2}\.\d{4} \d{2}:\d{2}$' })
    if ($LASTEXITCODE -eq 0 -and $reused.Count -eq 1) {
        if ($Silent -or $Daemon -or ![Environment]::UserInteractive) { return $false }
        $stampText=([string]$reused[0]).Substring(10)
        try {
            Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
            $question=UI "Windows nie utworzył nowego punktu. Użyć punktu z $stampText? Jego przywrócenie może cofnąć również inne późniejsze zmiany." "Windows did not create a new restore point. Use the point from $stampText? Restoring it could also undo later changes."
            if ([System.Windows.MessageBox]::Show($question,'WinTunePro','YesNo','Warning','No') -ne 'Yes') { throw 'restore_reuse_declined' }
        } catch { throw 'debloat_restore_point_required' }
        $script:WtpReusedRestorePoint = $stampText
        return $true
    }
    # AUDIT: U15-RP - respect Windows throttling and protection policy.
    return $false
}

function Initialize-RestorePoint {
    param([string]$Description = ("WinTunePro_{0}" -f $script:SessionId))
    if ($NoRestorePoint) {
        if (-not $ForceWithoutRestorePoint) {
            throw (UI 'Wybrano -NoRestorePoint bez -ForceWithoutRestorePoint. Tryb zaawansowany nie rozpocznie zmian bez jawnego obejscia.' 'You selected -NoRestorePoint without -ForceWithoutRestorePoint. Advanced mode will not start changes without an explicit override.')
        }
        Write-Log 'Restore point intentionally bypassed with ForceWithoutRestorePoint.' -Level 'WARN'
        $script:Manifest.Notes += 'Restore point bypassed explicitly with ForceWithoutRestorePoint.'
        Save-Manifest
        return $true
    }

    $created = New-SystemRestorePointCompat -Description $Description
    if ($created -and $script:WtpReusedRestorePoint) {
        $when = $script:WtpReusedRestorePoint
        Write-Log "Restore point: Windows 24-hour limit, using the point made $when." -Level 'WARN'
        Write-Status (UI "  Windows tworzy jeden punkt przywracania na 24 godziny. Używam punktu z $when." "  Windows makes one restore point per 24 hours. Using the point made $when.") 'Yellow'
        $script:Manifest.RestorePointVerified = $true
        $script:Manifest.Notes += "Restore point reused (Windows 24-hour limit): $when."
        Save-Manifest
        return $true
    }
    if ($created) {
        Write-Log 'Restore point created and verified (new SequenceNumber).' -Level 'CHANGE'
        Write-Status (UI '  OK: nowy punkt przywracania systemu utworzony i zweryfikowany.' '  OK: a new system restore point was created and verified.') 'Green'
        $script:Manifest.RestorePointVerified = $true
        Save-Manifest
        return $true
    }

    $script:Manifest.RestorePointVerified = $false
    Save-Manifest
    $message = UI 'Punkt przywracania nie zostal utworzony. Tryb zaawansowany zostal zatrzymany. Napraw Ochronę systemu albo uzyj jawnego -ForceWithoutRestorePoint.' 'The restore point was not created. Advanced mode was stopped. Repair System Protection or pass the explicit -ForceWithoutRestorePoint override.'
    Write-Log $message -Level 'ERROR'
    Write-Status $message 'Red'
    if (-not $ForceWithoutRestorePoint) { throw $message }

    $script:Manifest.Notes += 'Restore point creation failed; execution continued only because ForceWithoutRestorePoint was supplied.'
    Save-Manifest
    return $true
}
