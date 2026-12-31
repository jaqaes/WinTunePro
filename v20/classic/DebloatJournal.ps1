# Part of v20\classic: the Debloat restore state: protected folder, owner, entries.
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\debloat.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function Get-DebloatRestorePath {
    $base = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
    if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:ProgramData }
    if ([string]::IsNullOrWhiteSpace($base)) { throw 'CommonApplicationData/ProgramData is unavailable.' }
    return (Join-Path $base 'WinTunePro\state\debloat-restore.json')
}

function Protect-DebloatStateDirectory {
    param([Parameter(Mandatory=$true)][string]$Path)

    if (Get-Command Test-IsAdmin -ErrorAction SilentlyContinue) {
        if (-not (Test-IsAdmin)) { throw 'Debloat state initialization requires administrator privileges.' }
    }

    $commonData = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
    if ([string]::IsNullOrWhiteSpace($commonData)) { $commonData = $env:ProgramData }
    if ([string]::IsNullOrWhiteSpace($commonData)) { throw 'CommonApplicationData/ProgramData is unavailable.' }

    $basePath = [System.IO.Path]::GetFullPath($commonData).TrimEnd('\')
    $targetPath = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    $prefix = $basePath + '\'
    if (-not $targetPath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw ('Debloat state directory must be below CommonApplicationData: ' + $targetPath)
    }

    $systemSid = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-18')
    $adminsSid = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
    $usersSid = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')
    # Check only atomic write/delete/ACL-management bits. Composite values such
    # as Modify and FullControl also contain read bits and previously caused the
    # intentionally read-only Users ACE to be rejected as write-capable. That
    # stopped every Debloat run before its first mutation on a fresh machine.
    $writeMask = (
        [System.Security.AccessControl.FileSystemRights]::WriteData -bor
        [System.Security.AccessControl.FileSystemRights]::AppendData -bor
        [System.Security.AccessControl.FileSystemRights]::WriteExtendedAttributes -bor
        [System.Security.AccessControl.FileSystemRights]::WriteAttributes -bor
        [System.Security.AccessControl.FileSystemRights]::Delete -bor
        [System.Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor
        [System.Security.AccessControl.FileSystemRights]::ChangePermissions -bor
        [System.Security.AccessControl.FileSystemRights]::TakeOwnership
    )
    $readOnlyRights = [System.Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize'
    if (($readOnlyRights -band $writeMask) -ne 0) {
        throw 'internal Debloat ACL rights mask classifies read-only access as write-capable'
    }

    function Test-DebloatDirectoryAclTrusted {
        param([Parameter(Mandatory=$true)][string]$DirectoryPath)
        $acl = Get-Acl -LiteralPath $DirectoryPath -ErrorAction Stop
        $ownerSid = $acl.GetOwner([System.Security.Principal.SecurityIdentifier])
        if ($ownerSid.Value -notin @($systemSid.Value, $adminsSid.Value)) { return $false }
        foreach ($rule in @($acl.Access)) {
            if ($rule.AccessControlType -ne [System.Security.AccessControl.AccessControlType]::Allow) { continue }
            try {
                $ruleSid = $rule.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier])
            } catch {
                return $false
            }
            if (($rule.FileSystemRights -band $writeMask) -ne 0 -and
                $ruleSid.Value -notin @($systemSid.Value, $adminsSid.Value)) {
                return $false
            }
        }
        return $true
    }

    function Set-DebloatDirectoryAclTrusted {
        param([Parameter(Mandatory=$true)][string]$DirectoryPath)
        $acl = Get-Acl -LiteralPath $DirectoryPath -ErrorAction Stop
        $acl.SetAccessRuleProtection($true, $false)
        foreach ($existingRule in @($acl.Access)) {
            [void]$acl.RemoveAccessRuleAll($existingRule)
        }
        $acl.SetOwner($adminsSid)
        $inheritance = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
        $propagation = [System.Security.AccessControl.PropagationFlags]::None
        $allow = [System.Security.AccessControl.AccessControlType]::Allow
        foreach ($sid in @($systemSid,$adminsSid)) {
            $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new(
                $sid, [System.Security.AccessControl.FileSystemRights]::FullControl,
                $inheritance, $propagation, $allow
            ))
        }
        $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new(
            $usersSid, [System.Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize',
            $inheritance, $propagation, $allow
        ))
        Set-Acl -LiteralPath $DirectoryPath -AclObject $acl -ErrorAction Stop
    }

    try {
        $relative = $targetPath.Substring($prefix.Length)
        $parts = @($relative -split '[\\/]+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $cursor = $basePath
        foreach ($part in $parts) {
            $next = Join-Path $cursor $part
            if (Test-Path -LiteralPath $next) {
                if (-not (Test-Path -LiteralPath $next -PathType Container)) {
                    throw ('Debloat state path component is not a directory: ' + $next)
                }
                $info = [System.IO.DirectoryInfo]::new($next)
                if (($info.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                    throw ('Debloat state path contains a reparse point: ' + $next)
                }
                if (-not (Test-DebloatDirectoryAclTrusted -DirectoryPath $next)) {
                    throw ('existing Debloat state directory is not trusted; remove or quarantine it before retrying: ' + $next)
                }
            } else {
                New-Item -Path $next -ItemType Directory -ErrorAction Stop | Out-Null
                $info = [System.IO.DirectoryInfo]::new($next)
                if (($info.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                    throw ('new Debloat state path unexpectedly became a reparse point: ' + $next)
                }
                Set-DebloatDirectoryAclTrusted -DirectoryPath $next
                if (-not (Test-DebloatDirectoryAclTrusted -DirectoryPath $next)) {
                    throw ('new Debloat state directory ACL verification failed: ' + $next)
                }
            }
            $cursor = $next
        }
        return $targetPath
    } catch {
        throw ('Could not initialize trusted Debloat state directory "' + $targetPath + '": ' + $_.Exception.Message)
    }
}

function New-DebloatRestoreState {
    [pscustomobject][ordered]@{
        UserSid         = Get-CurrentDebloatUserSid
        Tool            = 'WinTunePro'
        SchemaVersion   = 2
        Version         = $script:Version
        Build           = $script:BuildId
        Created         = (Get-Date).ToString('o')
        Updated         = (Get-Date).ToString('o')
        Label           = ''
        ServiceStartup  = @()
        StoppedServices = @()
        DisabledTasks   = @()
        Registry        = @()
        RunEntries      = @()
        StartupFiles    = @()
        RemovedAppx     = @()
    }
}

function Get-DebloatUi {
    param([string]$Pl, [string]$En)
    if (Get-Command UI -ErrorAction SilentlyContinue) { return (UI $Pl $En) }
    if ((Get-Variable -Name UILang -Scope Script -ErrorAction SilentlyContinue) -and $script:UILang -eq 'pl') { return $Pl }
    return $En
}

function Test-DebloatSilentMode {
    if (Get-Variable -Name Silent -ErrorAction SilentlyContinue) { return [bool]$Silent }
    if (Get-Variable -Name Silent -Scope Script -ErrorAction SilentlyContinue) { return [bool]$script:Silent }
    return $false
}

function Get-CurrentDebloatUserSid {
    # AUDIT: P0-09 - under another administrator's UAC approval the restore state belongs to the desk user.
    if ($env:WTP20_FOREIGN_ADMIN -eq '1' -and $env:WTP20_OWNER_SID) { return [string]$env:WTP20_OWNER_SID }
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    if ($null -eq $identity -or $null -eq $identity.User) {
        throw (Get-DebloatUi 'Nie mozna odczytac SID biezacego konta Windows.' 'Cannot resolve the current Windows user SID.')
    }
    return [string]$identity.User.Value
}

function Get-DebloatStateOwnerSid {
    param($State)
    if ($null -eq $State) { return '' }
    $prop = $State.PSObject.Properties['UserSid']
    if ($null -eq $prop) { return '' }
    $raw = $prop.Value
    if ($null -eq $raw) { return '' }
    if ($raw -is [string]) { return $raw.Trim() }
    try {
        $nested = $raw.PSObject.Properties['Value']
        if ($null -ne $nested -and $null -ne $nested.Value) {
            return ([string]$nested.Value).Trim()
        }
    } catch { $null = $_ }
    return ([string]$raw).Trim()
}

function Get-DebloatRestoreEntryCounts {
    param($State)
    function _count([string]$Name) {
        if ($null -eq $State -or -not $State.PSObject.Properties[$Name] -or $null -eq $State.$Name) { return 0 }
        return @($State.$Name).Count
    }
    $counts = [ordered]@{
        ServiceStartup  = _count 'ServiceStartup'
        StoppedServices = _count 'StoppedServices'
        DisabledTasks   = _count 'DisabledTasks'
        Registry        = _count 'Registry'
        RunEntries      = _count 'RunEntries'
        StartupFiles    = _count 'StartupFiles'
        RemovedAppx     = _count 'RemovedAppx'
    }
    $total = 0
    foreach ($key in @($counts.Keys)) { $total += [int]$counts[$key] }
    $counts['Total'] = $total
    return [pscustomobject]$counts
}

function Move-DebloatRestoreFilesToArchive {
    param([Parameter(Mandatory=$true)][string]$Path, [Parameter(Mandatory=$true)][string]$ReasonTag)
    $directory = Split-Path -Parent $Path
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $archiveDir = Join-Path $directory ('debloat-archive-' + $ReasonTag + '-' + $stamp)
    New-Item -Path $archiveDir -ItemType Directory -Force -ErrorAction Stop | Out-Null
    foreach ($candidate in @($Path, ($Path + '.bak'))) {
        if (Test-Path -LiteralPath $candidate) {
            Move-Item -LiteralPath $candidate -Destination (Join-Path $archiveDir ([IO.Path]::GetFileName($candidate))) -Force -ErrorAction Stop
        }
    }
    return $archiveDir
}

function ConvertFrom-DebloatRestoreJson {
    param([Parameter(Mandatory=$true)][string]$FilePath)
    $raw = Get-Content -LiteralPath $FilePath -Raw -Encoding UTF8 -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) { throw 'state file is empty' }
    $state = $raw | ConvertFrom-Json -ErrorAction Stop
    if (-not $state.PSObject.Properties['Tool'] -or [string]$state.Tool -ne 'WinTunePro') {
        throw 'state Tool identity is invalid'
    }
    if (-not $state.PSObject.Properties['SchemaVersion'] -or [int]$state.SchemaVersion -ne 2) {
        throw 'unsupported state SchemaVersion'
    }
    return $state
}

function Set-DebloatRestoreStateOwner {
    param($State, [string]$CurrentSid)
    if (-not $State.PSObject.Properties['UserSid']) {
        $State | Add-Member -NotePropertyName UserSid -NotePropertyValue $CurrentSid
    } else {
        $State.UserSid = $CurrentSid
    }
    $now = (Get-Date).ToString('o')
    if (-not $State.PSObject.Properties['OwnerAdoptedAt']) {
        $State | Add-Member -NotePropertyName OwnerAdoptedAt -NotePropertyValue $now
    } else {
        $State.OwnerAdoptedAt = $now
    }
    if (-not $State.PSObject.Properties['PreviousUserSid']) {
        $State | Add-Member -NotePropertyName PreviousUserSid -NotePropertyValue ''
    }
    return $State
}

function Complete-DebloatRestoreStateShape {
    param($State)
    foreach ($prop in @('ServiceStartup','StoppedServices','DisabledTasks','Registry','RunEntries','StartupFiles','RemovedAppx')) {
        if (-not $State.PSObject.Properties[$prop]) {
            $State | Add-Member -NotePropertyName $prop -NotePropertyValue @()
        }
    }
    return $State
}

function Invoke-DebloatRestoreStateRecovery {
    param(
        [Parameter(Mandatory=$true)][string]$ReasonPl,
        [Parameter(Mandatory=$true)][string]$ReasonEn,
        [Parameter(Mandatory=$true)][string]$Path,
        [string]$OwnerSid = '',
        [string]$CurrentSid = '',
        $ParsedState = $null,
        [switch]$AllowPromoteBackup
    )
    $backupPath = $Path + '.bak'
    # AUDIT: W2 - WinTunePro 20 runs this through the bridge with -NonInteractive, where the console
    # menu below cannot be answered. The window asks instead: without a decision the operation stops
    # here, before any change, with a code that lists the possible choices; the window repeats the
    # operation with JournalDecision (adopt, archive or backup).
    $bridge = [bool](Get-Variable -Name WtpNonInteractive -Scope Script -ValueOnly -ErrorAction SilentlyContinue)
    if ($bridge) {
        $options = @()
        if ($null -ne $ParsedState) { $options += 'adopt' }
        $options += 'archive'
        if ($AllowPromoteBackup -and (Test-Path -LiteralPath $backupPath)) { $options += 'backup' }
        $reason = if ($OwnerSid -and $CurrentSid -and $OwnerSid -ne $CurrentSid -and $ReasonEn -like '*different Windows account*') { 'owner' } elseif ($ReasonEn -like '*missing*') { 'missing' } else { 'damaged' }
        $decision = [string](Get-Variable -Name DebloatJournalDecision -Scope Script -ValueOnly -ErrorAction SilentlyContinue)
        if (-not $decision) { throw ('debloat_journal_decision:' + ($options -join ',') + ':' + $reason) }
        if ($decision -notin $options) { throw 'debloat_journal_decision_invalid' }
        $choice = switch ($decision) { 'adopt' { '1' } 'archive' { '2' } 'backup' { '3' } }
        Write-Log ("Debloat journal decision from the window: {0} ({1})" -f $decision, $reason) -Level 'WARN'
    }
    elseif (Test-DebloatSilentMode) {
        $hint = ''
        if (Test-Path -LiteralPath $backupPath) {
            $hint = ' Backup: "' + $backupPath + '".'
        }
        throw (
            (Get-DebloatUi $ReasonPl $ReasonEn) + $hint + ' ' +
            (Get-DebloatUi 'Uruchom Debloat interaktywnie, aby przejac dziennik, zarchiwizowac go albo zaczac od nowa.' 'Run Debloat interactively to take ownership of the journal, archive it, or start a new one.')
        )
    }

    if (-not $bridge) {
    Write-Host ''
    Write-Host '=============================================' -ForegroundColor Yellow
    Write-Host (Get-DebloatUi '  Debloat: dziennik przywracania wymaga decyzji' '  Debloat: restore journal needs a decision') -ForegroundColor Yellow
    Write-Host '=============================================' -ForegroundColor Yellow
    Write-Host (Get-DebloatUi $ReasonPl $ReasonEn) -ForegroundColor Gray
    Write-Host (Get-DebloatUi ('Plik: ' + $Path) ('File: ' + $Path)) -ForegroundColor DarkGray
    if ($OwnerSid) {
        Write-Host (Get-DebloatUi ('SID zapisany w dzienniku: ' + $OwnerSid) ('SID stored in journal: ' + $OwnerSid)) -ForegroundColor DarkGray
    } else {
        Write-Host (Get-DebloatUi 'SID w dzienniku: brak (starszy lub niepelny plik)' 'Journal SID: missing (legacy or incomplete file)') -ForegroundColor DarkGray
    }
    Write-Host (Get-DebloatUi ('SID biezacego konta: ' + $CurrentSid) ('Current account SID: ' + $CurrentSid)) -ForegroundColor DarkGray
    if (Test-Path -LiteralPath $backupPath) {
        Write-Host (Get-DebloatUi ('Kopia .bak: ' + $backupPath) ('Backup .bak: ' + $backupPath)) -ForegroundColor DarkGray
    }
    if ($null -ne $ParsedState) {
        $counts = Get-DebloatRestoreEntryCounts -State $ParsedState
        $startupTotal = [int]$counts.RunEntries + [int]$counts.StartupFiles
        Write-Host (Get-DebloatUi ("Wpisy w dzienniku: uslugi $($counts.ServiceStartup), zatrzymane $($counts.StoppedServices), zadania $($counts.DisabledTasks), rejestr $($counts.Registry), autostart $startupTotal, Appx $($counts.RemovedAppx) (razem $($counts.Total)).") ("Journal entries: services $($counts.ServiceStartup), stopped $($counts.StoppedServices), tasks $($counts.DisabledTasks), registry $($counts.Registry), startup $startupTotal, Appx $($counts.RemovedAppx) (total $($counts.Total)).")) -ForegroundColor Cyan
        Write-Host (Get-DebloatUi 'Jesli wczesniej odchudzales ten komputer, wybierz [1], zeby zachowac cofanie przez menu [4].' 'If you previously debloated this PC, choose [1] so menu [4] can still undo those changes.') -ForegroundColor Cyan
    }
    Write-Host ''
    if ($null -ne $ParsedState) {
        Write-Host (Get-DebloatUi '  [1] Przejmij dziennik (zachowaj cofanie, przypisz do tego konta)' '  [1] Take ownership (keep undo journal, assign it to this account)') -ForegroundColor Green
    }
    Write-Host (Get-DebloatUi '  [2] Archiwizuj i zacznij od nowa (stary dziennik nie ginie)' '  [2] Archive and start fresh (old journal is kept on disk)') -ForegroundColor Yellow
    if ($AllowPromoteBackup) {
        Write-Host (Get-DebloatUi '  [3] Wczytaj kopie .bak i przejmi ja' '  [3] Load the .bak copy and take ownership') -ForegroundColor Magenta
    }
    Write-Host (Get-DebloatUi '  [0] Anuluj (nic nie zmieniaj)' '  [0] Cancel (make no changes)') -ForegroundColor Gray
    $choice = (Read-WtpInput (Get-DebloatUi 'Wybor' 'Choice')).Trim()
    }

    switch ($choice) {
        '1' {
            if ($null -eq $ParsedState) {
                throw (Get-DebloatUi 'Brak poprawnego dziennika do przejecia.' 'There is no valid journal to take over.')
            }
            $previous = Get-DebloatStateOwnerSid -State $ParsedState
            $adopted = Set-DebloatRestoreStateOwner -State $ParsedState -CurrentSid $CurrentSid
            $adopted.PreviousUserSid = $previous
            $script:DebloatRestoreState = Complete-DebloatRestoreStateShape -State $adopted
            Save-DebloatRestoreState
            Write-Host (Get-DebloatUi 'Dziennik Debloat przypisany do biezacego konta. Mozesz kontynuowac albo uzyc [4] Przywroc.' 'Debloat journal assigned to the current account. You can continue or use [4] Restore.') -ForegroundColor Green
            return $script:DebloatRestoreState
        }
        '2' {
            $archive = Move-DebloatRestoreFilesToArchive -Path $Path -ReasonTag 'owner'
            $script:DebloatRestoreState = New-DebloatRestoreState
            Save-DebloatRestoreState
            Write-Host (Get-DebloatUi ("Stary dziennik zarchiwizowany: $archive") ("Old journal archived: $archive")) -ForegroundColor Yellow
            Write-Host (Get-DebloatUi 'Utworzono pusty dziennik dla tego konta.' 'Created an empty journal for this account.') -ForegroundColor Green
            return $script:DebloatRestoreState
        }
        '3' {
            if (-not $AllowPromoteBackup -or -not (Test-Path -LiteralPath $backupPath)) {
                throw (Get-DebloatUi 'Anulowano: brak kopii .bak do wczytania.' 'Cancelled: no .bak copy to load.')
            }
            $bakState = ConvertFrom-DebloatRestoreJson -FilePath $backupPath
            $previous = Get-DebloatStateOwnerSid -State $bakState
            # AUDIT: A07 - recheck in the privileged worker and retain both originals.
            if (!$CurrentSid -or $previous -ne $CurrentSid -or $ReasonEn -like '*different Windows account*') { throw 'debloat_owner' }
            $archive=$Path+'.recovery-'+[guid]::NewGuid().ToString('N')
            Copy-Item -LiteralPath $backupPath -Destination ($archive+'.bak') -ErrorAction Stop
            if (Test-Path -LiteralPath $Path) { Copy-Item -LiteralPath $Path -Destination $archive -ErrorAction Stop }
            Copy-Item -LiteralPath $backupPath -Destination $Path -Force -ErrorAction Stop
            $adopted = Set-DebloatRestoreStateOwner -State $bakState -CurrentSid $CurrentSid
            $adopted.PreviousUserSid = $previous
            $script:DebloatRestoreState = Complete-DebloatRestoreStateShape -State $adopted
            Save-DebloatRestoreState
            Write-Host (Get-DebloatUi 'Wczytano kopie .bak i przypisano ja do biezacego konta.' 'Loaded the .bak copy and assigned it to the current account.') -ForegroundColor Green
            return $script:DebloatRestoreState
        }
        default {
            throw (New-Object System.OperationCanceledException (Get-DebloatUi 'Debloat: odzyskiwanie stanu anulowane. Nic nie zmieniono.' 'Debloat: state recovery cancelled. No changes were made.'))
        }
    }
}

function Get-DebloatRestoreState {
    if (Get-Variable -Name DebloatRestoreState -Scope Script -ErrorAction SilentlyContinue) {
        if ($script:DebloatRestoreState) { return $script:DebloatRestoreState }
    }

    $path = Get-DebloatRestorePath
    $stateDirectory = Split-Path -Parent $path
    if (Test-Path -LiteralPath $stateDirectory -PathType Container) {
        $null = Protect-DebloatStateDirectory -Path $stateDirectory
    }
    $backupPath = $path + '.bak'
    $currentSid = Get-CurrentDebloatUserSid

    if (-not (Test-Path -LiteralPath $path) -and -not (Test-Path -LiteralPath $backupPath)) {
        $script:DebloatRestoreState = New-DebloatRestoreState
        return $script:DebloatRestoreState
    }

    $state = $null
    $loadError = $null
    if (Test-Path -LiteralPath $path) {
        try {
            $state = ConvertFrom-DebloatRestoreJson -FilePath $path
        } catch {
            $loadError = $_.Exception.Message
        }
    } else {
        $loadError = 'primary-missing'
    }

    if ($null -ne $state) {
        $ownerSid = Get-DebloatStateOwnerSid -State $state
        if ([string]::IsNullOrWhiteSpace($ownerSid)) {
            $state = Set-DebloatRestoreStateOwner -State $state -CurrentSid $currentSid
            $script:DebloatRestoreState = Complete-DebloatRestoreStateShape -State $state
            Save-DebloatRestoreState
            if (-not (Test-DebloatSilentMode)) {
                Write-Host (Get-DebloatUi 'Uzupelniono brakujacego wlasciciela dziennika Debloat (starszy plik). Nic nie utracono.' 'Filled in the missing Debloat journal owner (legacy file). Nothing was lost.') -ForegroundColor Yellow
            }
            return $script:DebloatRestoreState
        }
        if ([string]$ownerSid -ne $currentSid) {
            return Invoke-DebloatRestoreStateRecovery `
                -ReasonPl 'Dziennik Debloat nalezy do innego konta Windows. Stan jest wspolny dla calego komputera (%ProgramData%), wiec po reinstalacji konta, innym administratorze albo "Uruchom jako" pojawia sie ta blokada.' `
                -ReasonEn 'The Debloat journal belongs to a different Windows account. The state is machine-wide (%ProgramData%), so a rebuilt profile, another administrator or "Run as" triggers this block.' `
                -Path $path -OwnerSid $ownerSid -CurrentSid $currentSid -ParsedState $state `
                -AllowPromoteBackup:((Test-Path -LiteralPath $backupPath))
        }
        $script:DebloatRestoreState = Complete-DebloatRestoreStateShape -State $state
        return $script:DebloatRestoreState
    }

    $backupState = $null
    if (Test-Path -LiteralPath $backupPath) {
        try { $backupState = ConvertFrom-DebloatRestoreJson -FilePath $backupPath } catch { $null = $_ }
    }

    if ($loadError -eq 'primary-missing') {
        $reasonPl = 'Brakuje glownego pliku dziennika Debloat. Jest kopia .bak — mozesz ja wczytac albo zaczac od nowa.'
        $reasonEn = 'The primary Debloat journal file is missing. A .bak copy exists — you can load it or start a new journal.'
    } else {
        $reasonPl = 'Glowny dziennik Debloat jest uszkodzony (' + $loadError + '). Mozesz wczytac kopie .bak albo zarchiwizowac pliki i zaczac od nowa.'
        $reasonEn = 'The primary Debloat journal is unreadable (' + $loadError + '). You can load the .bak copy or archive the files and start fresh.'
    }

    return Invoke-DebloatRestoreStateRecovery `
        -ReasonPl $reasonPl -ReasonEn $reasonEn `
        -Path $path -OwnerSid (Get-DebloatStateOwnerSid -State $backupState) -CurrentSid $currentSid `
        -ParsedState $backupState `
        -AllowPromoteBackup:($null -ne $backupState)
}

function Save-DebloatRestoreState {
    $state = Get-DebloatRestoreState
    $state.Updated = (Get-Date).ToString('o')
    $path = Get-DebloatRestorePath
    $directory = Split-Path -Parent $path
    $null = Protect-DebloatStateDirectory -Path $directory

    $json = $state | ConvertTo-Json -Depth 24 -WarningAction Stop
    $tmp = Join-Path $directory ('.debloat-restore.' + [guid]::NewGuid().ToString('N') + '.tmp')
    $replaceBackup = Join-Path $directory ('.debloat-restore.' + [guid]::NewGuid().ToString('N') + '.bak')
    $stableBackup = $path + '.bak'
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    try {
        [System.IO.File]::WriteAllText($tmp, ($json + [Environment]::NewLine), $utf8)
        $tmpRaw = Get-Content -LiteralPath $tmp -Raw -Encoding UTF8 -ErrorAction Stop
        $tmpState = $tmpRaw | ConvertFrom-Json -ErrorAction Stop
        if ([string]$tmpState.Tool -ne 'WinTunePro' -or [int]$tmpState.SchemaVersion -ne 2) {
            throw 'temporary Debloat restore state failed identity/schema validation'
        }
        if ([System.IO.File]::Exists($path)) {
            $replaced = $false
            try {
                [System.IO.File]::Replace($tmp, $path, $replaceBackup, $true)
                $replaced = $true
            }
            catch {
                Copy-Item -LiteralPath $path -Destination $stableBackup -Force -ErrorAction Stop
                Move-Item -LiteralPath $tmp -Destination $path -Force -ErrorAction Stop
            }
            if ($replaced -and (Test-Path -LiteralPath $replaceBackup)) {
                Move-Item -LiteralPath $replaceBackup -Destination $stableBackup -Force -ErrorAction Stop
            }
        }
        else {
            Move-Item -LiteralPath $tmp -Destination $path -ErrorAction Stop
        }

        $primaryRaw = Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop
        $primaryState = $primaryRaw | ConvertFrom-Json -ErrorAction Stop
        if ([string]$primaryState.Tool -ne 'WinTunePro' -or [int]$primaryState.SchemaVersion -ne 2) {
            throw 'written Debloat restore state failed identity/schema validation'
        }
    }
    finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $replaceBackup -Force -ErrorAction SilentlyContinue
    }
}

function Start-DebloatRestoreSession {
    param([string]$Label = '')
    if ($DryRun) { return $true }
    try {
        $state = Get-DebloatRestoreState
    } catch [System.OperationCanceledException] {
        # AUDIT: RC3-14 - only localized text reaches the console.
        Write-Log $_.Exception.Message -Level 'WARN'
        Write-Host (Get-DebloatUi 'Anulowano odzyskiwanie dziennika Debloat. Nic nie zmieniono.' 'Debloat journal recovery cancelled. Nothing was changed.') -ForegroundColor Yellow
        return $false
    }
    if ($Label -and -not $state.Label) { $state.Label = $Label }
    # AUDIT: RC3-18 (P1-01) - every Debloat run gets its own id. New journal entries carry it (RunId)
    # and the journal lists the runs (Runs), so the history can tell one run from the earlier ones
    # that share the same journal file.
    if (-not (Get-DebloatRunId)) {
        $script:DebloatRunId = [guid]::NewGuid().ToString('N')
        $version = Get-Variable -Name Version -Scope Script -ErrorAction SilentlyContinue
        $run = [pscustomobject][ordered]@{ RunId=$script:DebloatRunId; Started=(Get-Date).ToString('o'); Label=$Label; Version=$(if ($version) { [string]$version.Value } else { '' }) }
        if (-not $state.PSObject.Properties['Runs']) { $state | Add-Member -NotePropertyName Runs -NotePropertyValue @() }
        $state.Runs = @(@($state.Runs) | Where-Object { $_ }) + @($run)
    }
    Save-DebloatRestoreState
    return $true
}

function Get-DebloatRunId {
    # The id of the Debloat run in this process ('' before Start-DebloatRestoreSession). Strict mode safe.
    $variable = Get-Variable -Name DebloatRunId -Scope Script -ErrorAction SilentlyContinue
    if ($variable -and $variable.Value) { return [string]$variable.Value }
    return ''
}

function Test-DebloatEntryClosed {
    # AUDIT: RC3-18 (P1-01) - an entry is closed when the undo restored it (RolledBack), when Windows
    # refused the write so nothing changed (Unchanged), or when the undo kept a later setting of the
    # user on purpose (Skipped). Only RolledBack means "restored"; the history counts them apart.
    param($Entry)
    if ($null -eq $Entry -or $Entry -is [string]) { return $false }
    return ([string](Get-PropSafe $Entry 'Status' '') -in @('RolledBack','Unchanged','Skipped'))
}

function Test-DebloatEntryOpen {
    # AUDIT: W6 - only an entry that was not undone yet holds the original state. After an undo a
    # new Debloat writes a fresh entry with the state it finds, so the next undo takes it back too.
    param($Entry)
    if ($Entry -is [string]) { return $true }
    return -not (Test-DebloatEntryClosed $Entry)
}

function Get-DebloatServiceDelayedStart {
    # AUDIT: B14-P3 - "Automatic (Delayed Start)" is Start=2 plus DelayedAutoStart=1; both are saved.
    param([string]$Name)
    try {
        $key = Get-Item -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\' + $Name) -ErrorAction Stop
        return ([int]$key.GetValue('DelayedAutoStart', 0) -eq 1)
    } catch { return $false }
}

function Add-DebloatServiceStartupRestore {
    param([string]$Name,[string]$StartupType,[bool]$Delayed = $false,[string]$Expected)
    if ($DryRun -or -not $Name) { return }
    $state = Get-DebloatRestoreState
    $exists = @($state.ServiceStartup | Where-Object { [string]$_.Name -eq $Name -and (Test-DebloatEntryOpen $_) })
    if ($exists.Count -and $Expected) {
        foreach ($row in $exists) { $row | Add-Member -NotePropertyName Expected -NotePropertyValue $Expected -Force }
        Save-DebloatRestoreState
    }
    if ($exists.Count -eq 0) {
        $state.ServiceStartup += [pscustomobject][ordered]@{
            EntryId=[guid]::NewGuid().ToString('N'); RunId=(Get-DebloatRunId); Name=$Name; StartupType=$StartupType
            DelayedAutoStart=[bool]$Delayed; Expected=$Expected
            Status='Pending'; LastError=$null
        }
        Save-DebloatRestoreState
    }
}

function Set-DebloatServiceEntryUnchanged {
    # A startup type Windows refused to change: the entry that holds the same, still current value
    # has nothing to undo. An older entry with another saved value stays open.
    param([string]$Name,[string]$StartupType,[string]$Reason)
    $state = Get-DebloatRestoreState
    $open = @($state.ServiceStartup | Where-Object { [string]$_.Name -eq $Name -and [string]$_.StartupType -eq $StartupType -and (Test-DebloatEntryOpen $_) })
    foreach ($entry in $open) {
        $entry.Status = 'Unchanged'
        $entry.LastError = $Reason
    }
    if ($open.Count) { Save-DebloatRestoreState }
}

function Set-DebloatRegistryEntryUnchanged {
    # AUDIT: N11 - a write that Windows refused changed nothing; its journal entry is closed at once,
    # so the undo does not fail on the same protected value later.
    param([string]$Path,[string]$Name,[string]$Reason)
    $state = Get-DebloatRestoreState
    $open = @($state.Registry | Where-Object { [string]$_.Path -eq $Path -and [string]$_.Name -eq $Name -and (Test-DebloatEntryOpen $_) })
    foreach ($entry in $open) {
        # AUDIT: RC3-18 (P1-01) - was 'RolledBack', so a refused write was counted as a restored change.
        $entry.Status = 'Unchanged'
        $entry.LastError = $Reason
    }
    if ($open.Count) { Save-DebloatRestoreState }
}

function Add-DebloatStoppedServiceRestore {
    param([string]$Name)
    if ($DryRun -or -not $Name) { return }
    $state = Get-DebloatRestoreState
    $exists = @($state.StoppedServices | Where-Object {
        if ($_ -is [string]) { $_ -eq $Name } else { [string]$_.Name -eq $Name -and (Test-DebloatEntryOpen $_) }
    })
    if ($exists.Count -eq 0) {
        $state.StoppedServices += [pscustomobject][ordered]@{
            EntryId=[guid]::NewGuid().ToString('N'); RunId=(Get-DebloatRunId); Name=$Name; OldState='Running'
            Status='Pending'; LastError=$null
        }
        Save-DebloatRestoreState
    }
}

function Add-DebloatTaskRestore {
    param([string]$TaskPath,[string]$TaskName)
    if ($DryRun -or -not $TaskPath -or -not $TaskName) { return }
    $state = Get-DebloatRestoreState
    $exists = @($state.DisabledTasks | Where-Object { $_.TaskPath -eq $TaskPath -and $_.TaskName -eq $TaskName -and (Test-DebloatEntryOpen $_) })
    if ($exists.Count -eq 0) {
        $state.DisabledTasks += [pscustomobject][ordered]@{
            EntryId=[guid]::NewGuid().ToString('N'); RunId=(Get-DebloatRunId); WasEnabled=$true; TaskPath=$TaskPath; TaskName=$TaskName
            Status='Pending'; LastError=$null
        }
        Save-DebloatRestoreState
    }
}

function Get-DebloatRegistryValueInfo {
    param([string]$Path,[string]$Name)
    $exists = $false
    $old = $null
    $type = 'None'
    try {
        if (Test-Path -LiteralPath $Path) {
            $key = Get-Item -LiteralPath $Path -ErrorAction Stop
            $old = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($null -ne $old) {
                $exists = $true
                $type = [string]$key.GetValueKind($Name)
            }
        }
    }
    catch {
        throw "Cannot capture registry state for $Path\${Name}: $($_.Exception.Message)"
    }
    [pscustomobject][ordered]@{ Exists=$exists; OldValue=$old; OldType=$type }
}

function Add-DebloatRegistryRestore {
    param([string]$Path,[string]$Name,$Expected,[string]$Kind='DWord')
    if ($DryRun -or -not $Path -or -not $Name) { return }
    $state = Get-DebloatRestoreState
    $exists = @($state.Registry | Where-Object { $_.Path -eq $Path -and $_.Name -eq $Name -and (Test-DebloatEntryOpen $_) })
    if ($exists.Count -and $PSBoundParameters.ContainsKey('Expected')) {
        foreach ($row in $exists) {
            $row | Add-Member -NotePropertyName NewValue -NotePropertyValue $Expected -Force
            $row | Add-Member -NotePropertyName NewType -NotePropertyValue $Kind -Force
        }
        Save-DebloatRestoreState
    }
    if ($exists.Count -eq 0) {
        $info = Get-DebloatRegistryValueInfo -Path $Path -Name $Name
        $state.Registry += [pscustomobject][ordered]@{
            EntryId=[guid]::NewGuid().ToString('N'); RunId=(Get-DebloatRunId); Path=$Path; Name=$Name
            Exists=[bool]$info.Exists; OldType=$info.OldType; OldValue=$info.OldValue; NewValue=$Expected; NewType=$Kind
            Status='Pending'; LastError=$null
        }
        Save-DebloatRestoreState
    }
}

function Add-DebloatRunRestore {
    param([string]$Key,[string]$Name,$Value)
    if ($DryRun -or -not $Key -or -not $Name) { return }
    $state = Get-DebloatRestoreState
    $exists = @($state.RunEntries | Where-Object { $_.Key -eq $Key -and $_.Name -eq $Name -and (Test-DebloatEntryOpen $_) })
    if ($exists.Count -eq 0) {
        $type = 'String'
        try {
            $item = Get-Item -LiteralPath $Key -ErrorAction Stop
            $type = [string]$item.GetValueKind($Name)
        } catch { $null = $_ }
        $state.RunEntries += [pscustomobject][ordered]@{
            EntryId=[guid]::NewGuid().ToString('N'); RunId=(Get-DebloatRunId); Key=$Key; Name=$Name; Value=$Value; ValueType=$type
            Status='Pending'; LastError=$null
        }
        Save-DebloatRestoreState
    }
}

function Add-DebloatStartupFileRestore {
    param([string]$OriginalDirectory,[string]$BackupPath,[string]$FileName)
    if ($DryRun -or -not $OriginalDirectory -or -not $BackupPath -or -not $FileName) { return }
    $state = Get-DebloatRestoreState
    # AUDIT: RC3-24 (section 6 item 03) - one entry per real move. The same file name moved again (the
    # program put it back in Startup) goes to a new backup path and needs its own entry; only a second
    # call for the same backup path is a duplicate.
    $exists = @($state.StartupFiles | Where-Object { [string]$_.BackupPath -eq $BackupPath -and (Test-DebloatEntryOpen $_) })
    if ($exists.Count -eq 0) {
        $state.StartupFiles += [pscustomobject][ordered]@{
            EntryId=[guid]::NewGuid().ToString('N'); RunId=(Get-DebloatRunId); OriginalDirectory=$OriginalDirectory
            OriginalHash=(Get-FileHash -LiteralPath (Join-Path $OriginalDirectory $FileName) -Algorithm SHA256 -ErrorAction Stop).Hash
            BackupPath=$BackupPath; FileName=$FileName; Status='Pending'; LastError=$null
        }
        Save-DebloatRestoreState
    }
}
