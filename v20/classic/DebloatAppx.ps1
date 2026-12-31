# Part of v20\classic: Appx package removal with its journal.
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\debloat.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function Confirm-DebloatAdvancedAppxRemoval {
    if (-not $EnableAdvancedAppxRemoval) { return $false }
    if ($script:DebloatAdvancedAppxConfirmed) { return $true }

    if ($Silent) {
        if (-not $ForceRiskyInSilent) {
            throw 'Advanced Appx removal in silent mode requires -ForceRiskyInSilent.'
        }
        $script:DebloatAdvancedAppxConfirmed = $true
        return $true
    }

    Write-Host (UI '  TRYB INZYNIERSKI: usuwanie Appx nie ma gwarantowanego automatycznego rollbacku.' '  ENGINEER MODE: Appx removal does not have guaranteed automatic rollback.') -ForegroundColor Red
    Write-Host (UI '  Pakiety i dane identyfikacyjne zostana zapisane, lecz przywrocenie moze wymagac Microsoft Store lub recznego provisioningu.' '  Package identity data will be recorded, but restoration may require Microsoft Store or manual provisioning.') -ForegroundColor Yellow
    $answer = (Read-WtpInput (UI 'Wpisz dokladnie REMOVE APPX V18' 'Type exactly REMOVE APPX V18')).Trim()
    if ($answer -cne 'REMOVE APPX V18') {
        Write-Host (UI 'Usuwanie Appx anulowane.' 'Appx removal cancelled.') -ForegroundColor Yellow
        return $false
    }
    $script:DebloatAdvancedAppxConfirmed = $true
    return $true
}

function Add-DebloatAppxJournalEntry {
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$PackageFullName='',
        [string]$PackageFamilyName='',
        [string]$InstallLocation='',
        [string]$ProvisionedPackageName='',
        [string]$Scope='CurrentUser'
    )
    $state = Get-DebloatRestoreState
    $entry = [pscustomobject][ordered]@{
        EntryId=[guid]::NewGuid().ToString('N')
        RunId=(Get-DebloatRunId)
        Name=$Name
        PackageFullName=$PackageFullName
        PackageFamilyName=$PackageFamilyName
        InstallLocation=$InstallLocation
        ProvisionedPackageName=$ProvisionedPackageName
        Scope=$Scope
        RollbackMode='ManualReinstall'
        Status='BackedUp'
        LastError=$null
        StartedAt=(Get-Date).ToString('o')
        CompletedAt=$null
    }
    $state.RemovedAppx += $entry
    Save-DebloatRestoreState
    return $entry
}

function Remove-DebloatAppxSafe {
    param([Parameter(Mandatory)][string]$Name)

    if (-not (Confirm-DebloatAdvancedAppxRemoval)) {
        Write-Log "Advanced Appx removal skipped: $Name" -Level 'INFO'
        return 0
    }
    if ($Name -notin @($script:DebloatMaxAppx)) {
        throw "Appx package is outside the built-in allowlist: $Name"
    }

    $removed = 0
    foreach ($package in @(Get-AppxPackage -Name $Name -ErrorAction SilentlyContinue)) {
        if ($DryRun) {
            Write-Host "  [DRYRUN] Appx current user: $($package.PackageFullName)" -ForegroundColor DarkGray
            continue
        }
        $entry = Add-DebloatAppxJournalEntry -Name $Name `
            -PackageFullName ([string]$package.PackageFullName) `
            -PackageFamilyName ([string]$package.PackageFamilyName) `
            -InstallLocation ([string]$package.InstallLocation) `
            -Scope 'CurrentUser'
        try {
            Remove-AppxPackage -Package $package.PackageFullName -ErrorAction Stop
            $stillPresent = @(Get-AppxPackage -Name $Name -ErrorAction SilentlyContinue |
                Where-Object { [string]$_.PackageFullName -eq [string]$package.PackageFullName }).Count -gt 0
            if ($stillPresent) { throw 'Package is still present after Remove-AppxPackage.' }
            $entry.Status = 'Removed'
            $entry.CompletedAt = (Get-Date).ToString('o')
            Save-DebloatRestoreState
            $removed++
            Write-Log "Advanced Appx package removed and verified: $($package.PackageFullName)" -Level 'CHANGE'
        }
        catch {
            $entry.Status = 'RemoveFailed'
            $entry.LastError = $_.Exception.Message
            $entry.CompletedAt = (Get-Date).ToString('o')
            Save-DebloatRestoreState
            throw
        }
    }

    foreach ($package in @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object { $_.DisplayName -eq $Name })) {
        if ($DryRun) {
            Write-Host "  [DRYRUN] Appx provisioned: $($package.PackageName)" -ForegroundColor DarkGray
            continue
        }
        $entry = Add-DebloatAppxJournalEntry -Name $Name `
            -ProvisionedPackageName ([string]$package.PackageName) `
            -Scope 'Provisioned'
        try {
            $null = Remove-AppxProvisionedPackage -Online -PackageName $package.PackageName -ErrorAction Stop
            $stillPresent = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop |
                Where-Object { [string]$_.PackageName -eq [string]$package.PackageName }).Count -gt 0
            if ($stillPresent) { throw 'Provisioned package is still present after removal.' }
            $entry.Status = 'Removed'
            $entry.CompletedAt = (Get-Date).ToString('o')
            Save-DebloatRestoreState
            $removed++
            Write-Log "Advanced provisioned Appx package removed and verified: $($package.PackageName)" -Level 'CHANGE'
        }
        catch {
            $entry.Status = 'RemoveFailed'
            $entry.LastError = $_.Exception.Message
            $entry.CompletedAt = (Get-Date).ToString('o')
            Save-DebloatRestoreState
            throw
        }
    }
    return $removed
}
