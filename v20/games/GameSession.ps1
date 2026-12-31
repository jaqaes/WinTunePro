# Part of the WinTunePro.Games module, loaded by games\Games.Load.ps1: language, power plan helpers, game process checks, session journal, start and stop, config backup and restore.
function Set-Wtp18GamesLanguage {
    param([ValidateSet('pl','en')][string]$Language)
    $previous=$script:Wtp18GamesLanguage
    $script:Wtp18GamesLanguage=$Language
    return $previous
}
function Get-Wtp18GamesText {
    param([string]$English,[string]$Polish)
    if($script:Wtp18GamesLanguage -eq 'pl') { return $Polish }
    return $English
}

function Invoke-Wtp18GamesPowerCfg {
    # AUDIT: Z-13 - powercfg with a 60-second limit; a hung call is ended by its own PID and reported.
    # Returns the output lines and sets $LASTEXITCODE like a direct call of the tool.
    param([string[]]$PowerCfgArguments=@(),[int]$TimeoutMs=60000,[switch]$StdOutOnly)
    $start=New-Object Diagnostics.ProcessStartInfo
    $start.FileName=Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
    $start.Arguments=(@($PowerCfgArguments | ForEach-Object {
        $value=[string]$_
        if ($value.Length -and $value -notmatch '[\s"]') { $value }
        else { '"'+[regex]::Replace([regex]::Replace($value,'(\\*)"','$1$1\"'),'(\\+)$','$1$1')+'"' }
    }) -join ' ')
    $start.UseShellExecute=$false
    $start.CreateNoWindow=$true
    $start.RedirectStandardOutput=$true
    $start.RedirectStandardError=$true
    $process=[Diagnostics.Process]::Start($start)
    try {
        $stdout=$process.StandardOutput.ReadToEndAsync()
        $stderr=$process.StandardError.ReadToEndAsync()
        if (!$process.WaitForExit($TimeoutMs)) {
            $processId=$process.Id
            try { Stop-Process -Id $processId -Force -ErrorAction Stop } catch { $null=$_ }
            $global:LASTEXITCODE=1460
            throw ('powercfg timed out after {0} s and was ended (PID {1})' -f [int]($TimeoutMs/1000),$processId)
        }
        $process.WaitForExit()
        $global:LASTEXITCODE=$process.ExitCode
        $text=if ($StdOutOnly) { $stdout.Result } else { $stdout.Result+$stderr.Result }
        $text=$text.TrimEnd("`r","`n")
        if ($text.Length) { [regex]::Split($text,'\r?\n') }
    } finally { $process.Dispose() }
}

function Get-Wtp18ActivePowerScheme {
    $output = (Invoke-Wtp18GamesPowerCfg @('/getactivescheme')) -join ' '
    if ($LASTEXITCODE -ne 0 -or $output -notmatch '([0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12})') { throw (Get-Wtp18GamesText 'Cannot read the active power scheme.' 'Nie można odczytać aktywnego planu zasilania.') }
    return $Matches[1].ToLowerInvariant()
}

function Set-Wtp18GamePowerScheme {
    param([Parameter(Mandatory=$true)][string]$Guid)
    Invoke-Wtp18GamesPowerCfg @('/setactive',$Guid) | Out-Null
    if ($LASTEXITCODE -ne 0) { throw ((Get-Wtp18GamesText 'powercfg /setactive failed: ' 'Nie udało się ustawić planu zasilania: ') + $LASTEXITCODE) }
    if ((Get-Wtp18ActivePowerScheme) -ne $Guid) { throw (Get-Wtp18GamesText 'The selected power scheme failed read-back verification.' 'Weryfikacja wybranego planu zasilania nie powiodła się.') }
}

function Get-Wtp18HighPerformanceScheme {
    $guid='8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    $output=(Invoke-Wtp18GamesPowerCfg @('/list')) -join ' '
    if ($LASTEXITCODE -ne 0) { throw (Get-Wtp18GamesText 'Cannot list available power schemes.' 'Nie można odczytać listy planów zasilania.') }
    if ($output -match [regex]::Escape($guid)) { return $guid }
    return $null
}

function Get-Wtp18GameProcess {
    param([Parameter(Mandatory = $true)][ValidatePattern('^[a-zA-Z0-9_. -]+$')][string]$ProcessName)
    $name = $ProcessName -replace '\.exe$',''
    $processes=@(Get-Process -Name $name -ErrorAction SilentlyContinue)
    if ($name -ine 'javaw') { return $processes }
    # javaw is shared by many programs. Accept only a recognized Minecraft
    # client main class, with a readable command line for this exact PID.
    return @($processes | Where-Object {
        try {
            $details=Get-CimInstance -OperationTimeoutSec 30 Win32_Process -Filter ('ProcessId='+[int]$_.Id) -ErrorAction Stop
            [string]$details.CommandLine -match '(?i)(?:net\.minecraft\.client\.main\.Main|net\.fabricmc\.loader\.impl\.launch\.knot\.KnotClient)'
        } catch { $false }
    })
}

function Test-Wtp18GameProcessIdentity {
    param($Process,$Journal)
    if ($null -eq $Process -or $null -eq $Journal -or $Process.Id -ne [int]$Journal.ProcessId) { return $false }
    return ($Process.StartTime.ToUniversalTime().Ticks -eq ([datetime]$Journal.ProcessStartTime).ToUniversalTime().Ticks)
}

function Assert-Wtp18GameSessionUser {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw (Get-Wtp18GamesText 'Run game sessions without elevation. Their journal and game processes belong to the interactive user.' 'Uruchom sesję gry bez uprawnień administratora. Dziennik i proces gry należą do zalogowanego użytkownika.')
    }
}

function Read-Wtp18GameJournal {
    param([string]$JournalPath = '')
    if (-not $JournalPath) { $JournalPath = $script:Wtp18GameJournal }
    if (-not (Test-Path -LiteralPath $JournalPath -PathType Leaf)) { return $null }
    $journal = Get-Content -LiteralPath $JournalPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    if ([string]$journal.SchemaVersion -ne 'WtpGameSession-v2') { throw (Get-Wtp18GamesText 'Unsupported game session journal. Manual review is required.' 'Nieobsługiwany dziennik sesji gry. Wymagana jest ręczna kontrola.') }
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    if ([string]$journal.OwnerSid -ne $sid) { throw (Get-Wtp18GamesText 'The game session belongs to another account.' 'Sesja gry należy do innego konta.') }
    return $journal
}

function Write-Wtp18GameJournal {
    param([Parameter(Mandatory = $true)]$Journal, [string]$JournalPath = '')
    if (-not $JournalPath) { $JournalPath = $script:Wtp18GameJournal }
    $parent = Split-Path -Parent $JournalPath
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    $Journal.UpdatedAt = (Get-Date).ToString('o')
    $temp = $JournalPath + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($temp, ($Journal | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding($false)))
        if (Test-Path -LiteralPath $JournalPath) { [IO.File]::Replace($temp, $JournalPath, $JournalPath + '.bak') }
        else { [IO.File]::Move($temp, $JournalPath) }
    } finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }
}

function Start-Wtp18GameSession {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)][string]$ProcessName,
        [switch]$HighPerformancePowerPlan,
        [ValidateSet('Normal','AboveNormal','High')][string]$Priority = 'AboveNormal',
        [string]$JournalPath = '',
        [ValidateRange(0,2147483647)][int]$ProcessId = 0,
        [long]$ExpectedStartTimeTicks = 0
    )
    Assert-Wtp18GameSessionUser
    $mutex = New-Object Threading.Mutex($false, 'Global\WinTunePro.V18.GameSession')
    $owned = $false
    $journal = $null
    try {
        try { $owned = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned=$true }
        if (-not $owned) { throw (Get-Wtp18GamesText 'Another game session transition is running.' 'Trwa inna operacja zmiany sesji gry.') }
        $existing = Read-Wtp18GameJournal -JournalPath $JournalPath
        if ($null -ne $existing -and [string]$existing.State -ne 'closed') { throw (Get-Wtp18GamesText 'An unfinished game session exists. Restore it before starting another session.' 'Istnieje niezakończona sesja gry. Przywróć ją przed rozpoczęciem następnej.') }
        $processes = @(Get-Wtp18GameProcess -ProcessName $ProcessName)
        if ($ProcessId -gt 0) { $processes=@($processes | Where-Object Id -eq $ProcessId) }
        if ($processes.Count -ne 1) { throw ((Get-Wtp18GamesText 'Expected exactly one selected process; found ' 'Oczekiwano dokładnie jednego wybranego procesu; znaleziono ') + $processes.Count) }
        $game = $processes[0]
        if ($ExpectedStartTimeTicks -ne 0 -and $game.StartTime.ToUniversalTime().Ticks -ne $ExpectedStartTimeTicks) { throw (Get-Wtp18GamesText 'The selected process identity changed. Refresh the application list.' 'Wybrany proces zmienił się. Odśwież listę aplikacji.') }
        # Resolve the optional plan before changing process priority.
        $powerTarget=$null
        if ($HighPerformancePowerPlan) {
            $activePower=Get-Wtp18ActivePowerScheme
            if ($activePower -notin @('8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c','e9a42b02-d5df-448d-aa00-03f14749eb61')) {
                $powerTarget=Get-Wtp18HighPerformanceScheme
            }
        }
        $journal = [pscustomobject]@{
            SchemaVersion='WtpGameSession-v2'; OwnerSid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            SessionId=[guid]::NewGuid().ToString('N'); State='open'; ProcessName=$game.ProcessName; ProcessId=$game.Id
            ProcessStartTime=$game.StartTime.ToUniversalTime().ToString('o')
            StartedAt=(Get-Date).ToString('o'); UpdatedAt=(Get-Date).ToString('o')
            Changes=@(); RestoreErrors=@(); RestoredAt=''
        }
        if (-not $PSCmdlet.ShouldProcess($game.ProcessName, 'Open reversible game session')) { return [pscustomobject]@{ Planned=$true; State='planned'; ProcessName=$game.ProcessName } }
        $journal.Changes += [pscustomobject]@{ Kind='priority'; Before=[string]$game.PriorityClass; After=$Priority; Stage='pending'; Error='' }
        Write-Wtp18GameJournal -Journal $journal -JournalPath $JournalPath
        try {
            $game.PriorityClass = $Priority
            $game.Refresh()
            if ([string]$game.PriorityClass -ne $Priority) { throw (Get-Wtp18GamesText 'Priority failed read-back verification.' 'Weryfikacja priorytetu nie powiodła się.') }
            $journal.Changes[-1].Stage='verified'
            $row=$journal.Changes[-1]
            Set-WtpEvidence $row $row.Before $row.After ([string]$game.PriorityClass) 'verified'
            Write-Wtp18GameJournal -Journal $journal -JournalPath $JournalPath
            if ($powerTarget) {
                $journal.Changes += [pscustomobject]@{ Kind='powerPlan'; Before=(Get-Wtp18ActivePowerScheme); After=$powerTarget; Stage='pending'; Error='' }
                Write-Wtp18GameJournal -Journal $journal -JournalPath $JournalPath
                Set-Wtp18GamePowerScheme -Guid $journal.Changes[-1].After
                $journal.Changes[-1].Stage='verified'
            $row=$journal.Changes[-1]
            Set-WtpEvidence $row $row.Before $row.After (Get-Wtp18ActivePowerScheme) 'verified'
                Write-Wtp18GameJournal -Journal $journal -JournalPath $JournalPath
            }
        } catch {
            $journal.Changes[-1].Error=$_.Exception.Message
            $journal.State='recovery-required'
            Write-Wtp18GameJournal -Journal $journal -JournalPath $JournalPath
            throw
        }
        return $journal
    } catch {
        $startError=$_.Exception.Message
        # Stop uses the same mutex. Release it before immediately restoring all changes.
        if ($owned) { $mutex.ReleaseMutex(); $owned=$false }
        if ($null -ne $journal -and $PSCmdlet.ShouldProcess($ProcessName,'Roll back failed game session start')) {
            try {
                $rollback=Stop-Wtp18GameSession -Force -JournalPath $JournalPath -ExpectedSessionId $journal.SessionId
                if (-not $rollback.Restored) { throw ($rollback.Errors -join '; ') }
            } catch { throw ((Get-Wtp18GamesText 'Game session start failed: ' 'Nie udało się rozpocząć sesji gry: ') + $startError + (Get-Wtp18GamesText '; rollback failed: ' '; przywracanie nie powiodło się: ') + $_.Exception.Message) }
        }
        throw
    } finally { if ($owned) { $mutex.ReleaseMutex() }; $mutex.Dispose() }
}

function Stop-Wtp18GameSession {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([switch]$Force, [string]$JournalPath = '',[string]$ExpectedSessionId='')
    Assert-Wtp18GameSessionUser
    $mutex = New-Object Threading.Mutex($false, 'Global\WinTunePro.V18.GameSession')
    $owned = $false
    try {
        try { $owned=$mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned=$true }
        if (-not $owned) { throw (Get-Wtp18GamesText 'Another game session transition is running.' 'Trwa inna operacja zmiany sesji gry.') }
        $journal = Read-Wtp18GameJournal -JournalPath $JournalPath
        if ($null -eq $journal) { throw (Get-Wtp18GamesText 'No game session journal found.' 'Nie znaleziono dziennika sesji gry.') }
        # AUDIT: U15-GAME - compare inside the session lock, before any mutation.
        if ($ExpectedSessionId -and (!$journal.PSObject.Properties['SessionId'] -or $journal.SessionId -cne $ExpectedSessionId)) { throw 'game_session_changed' }
        if ([string]$journal.State -eq 'closed') { return [pscustomobject]@{ Restored=$true; Reason=(Get-Wtp18GamesText 'already closed' 'sesja już zakończona') } }
        $running = @(Get-Wtp18GameProcess -ProcessName ([string]$journal.ProcessName) | Where-Object { Test-Wtp18GameProcessIdentity -Process $_ -Journal $journal })
        if ($running.Count -gt 0 -and -not $Force) { throw (Get-Wtp18GamesText 'Game is still running. Close it or use -Force.' 'Gra nadal działa. Zamknij ją albo użyj -Force.') }
        if (-not $PSCmdlet.ShouldProcess([string]$journal.ProcessName, 'Restore original game session state')) { return [pscustomobject]@{ Restored=$false; Planned=$true } }
        $errors = New-Object System.Collections.Generic.List[string]
        $changes=@($journal.Changes); [array]::Reverse($changes)
        foreach ($change in $changes) {
            if ([string]$change.Stage -eq 'restored') { continue }
            try {
                switch ([string]$change.Kind) {
                    'priority' {
                        foreach ($game in $running) {
                            $game.Refresh()
                            if ([string]$game.PriorityClass -eq [string]$change.Before) { continue }
                            if ([string]$game.PriorityClass -ne [string]$change.After) { throw 'game_priority_changed' }
                            $game.PriorityClass=[string]$change.Before
                            $game.Refresh()
                            if ([string]$game.PriorityClass -ne [string]$change.Before) { throw (Get-Wtp18GamesText 'Priority restoration failed verification.' 'Weryfikacja przywróconego priorytetu nie powiodła się.') }
                        }
                    }
                    'powerPlan' {
                        $parsed=[guid]::Empty
                        if (-not [guid]::TryParse([string]$change.Before,[ref]$parsed)) { throw (Get-Wtp18GamesText 'Invalid original power scheme; no fallback will be guessed.' 'Nieprawidłowy pierwotny plan zasilania; nie zostanie wybrany plan zastępczy.') }
                        $live=Get-Wtp18ActivePowerScheme
                        if ($live -ne $parsed.ToString()) {
                            if ($live -ne $change.After) { throw 'game_power_changed' }
                            Set-Wtp18GamePowerScheme -Guid $parsed.ToString()
                        }
                    }
                    default { throw ((Get-Wtp18GamesText 'Unknown game journal change: ' 'Nieznana zmiana w dzienniku gry: ') + $change.Kind) }
                }
                $change.Stage='restored'; $change.Error=''
            } catch { $change.Error=$_.Exception.Message; [void]$errors.Add($change.Kind + ': ' + $change.Error) }
            Write-Wtp18GameJournal -Journal $journal -JournalPath $JournalPath
        }
        $journal.State=if ($errors.Count -eq 0) { 'closed' } else { 'recovery-required' }
        $journal.RestoredAt=(Get-Date).ToString('o'); $journal.RestoreErrors=@($errors.ToArray())
        Write-Wtp18GameJournal -Journal $journal -JournalPath $JournalPath
        return [pscustomobject]@{ Restored=($errors.Count -eq 0); Errors=@($errors.ToArray()); Journal=$journal }
    } finally { if ($owned) { $mutex.ReleaseMutex() }; $mutex.Dispose() }
}


function Get-Wtp18FileSha256 {
    param([Parameter(Mandatory = $true)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant()
}

function Backup-Wtp18GameConfig {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$BackupDirectory
    )
    Assert-Wtp18GameSessionUser
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw ((Get-Wtp18GamesText 'Config file not found: ' 'Nie znaleziono pliku konfiguracji: ') + $Path) }
    if (-not (Test-Path -LiteralPath $BackupDirectory)) { New-Item -ItemType Directory -Path $BackupDirectory -Force | Out-Null }
    $hash = Get-Wtp18FileSha256 -Path $Path
    $name = [System.IO.Path]::GetFileName($Path)
    $backup = Join-Path $BackupDirectory ($name + '.' + $hash.Substring(0,12) + '.bak')
    Copy-Item -LiteralPath $Path -Destination $backup -Force
    if ((Get-Wtp18FileSha256 -Path $backup) -ne $hash) { throw (Get-Wtp18GamesText 'Backup hash does not match the source file.' 'Suma kontrolna kopii różni się od pliku źródłowego.') }
    return [pscustomobject]@{ Path=(Resolve-Path -LiteralPath $Path).Path; Backup=$backup; Sha256=$hash; Size=(Get-Item -LiteralPath $Path).Length }
}

function Write-Wtp18ConfigBytesPreservingMetadata {
    param([Parameter(Mandatory=$true)][string]$Path,[Parameter(Mandatory=$true)][byte[]]$Bytes)
    $attributes=[IO.File]::GetAttributes($Path)
    $writable=$attributes -band (-bnot [IO.FileAttributes]::ReadOnly)
    $tmp=Join-Path ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Path))) ([guid]::NewGuid().ToString('N')+'.tmp')
    $created=$false
    try {
        $stream=[IO.File]::Open($tmp,'CreateNew','Write','None')
        $created=$true
        try {
            $stream.Write($Bytes,0,$Bytes.Length)
            $stream.Flush($true)
        } finally { $stream.Dispose() }
        $sha=[Security.Cryptography.SHA256]::Create()
        try { $expected=[BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','') }
        finally { $sha.Dispose() }
        if ((Get-Wtp18FileSha256 $tmp) -ne $expected) { throw 'game_stage_not_verified' }
        try {
            if ($attributes -ne $writable) { [IO.File]::SetAttributes($Path,$writable) }
            [IO.File]::Replace($tmp,$Path,[System.Management.Automation.Language.NullString]::Value)
        } finally {
            if ([IO.File]::Exists($Path)) { [IO.File]::SetAttributes($Path,$attributes) }
        }
        if ((Get-Wtp18FileSha256 $Path) -ne $expected) { throw 'game_write_not_verified' }
    } finally { if ($created -and [IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}

function Restore-Wtp18GameConfig {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$BackupPath,
        [string]$ExpectedBackupSha256 = ''
    )
    Assert-Wtp18GameSessionUser
    if (-not (Test-Path -LiteralPath $BackupPath -PathType Leaf)) { throw ((Get-Wtp18GamesText 'Backup not found: ' 'Nie znaleziono kopii zapasowej: ') + $BackupPath) }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedBackupSha256)) {
        if ((Get-Wtp18FileSha256 -Path $BackupPath) -ne $ExpectedBackupSha256.ToUpperInvariant()) { throw (Get-Wtp18GamesText 'Backup hash mismatch.' 'Niezgodna suma kontrolna kopii zapasowej.') }
    }
    if (-not $PSCmdlet.ShouldProcess($Path, 'Restore game config from backup')) { return [pscustomobject]@{ Path=$Path; Sha256=''; ByteIdentical=$false; Planned=$true } }
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        Write-Wtp18ConfigBytesPreservingMetadata -Path $Path -Bytes ([IO.File]::ReadAllBytes($BackupPath))
    } else { Copy-Item -LiteralPath $BackupPath -Destination $Path -Force }
    $restored = Get-Wtp18FileSha256 -Path $Path
    return [pscustomobject]@{ Path=$Path; Sha256=$restored; ByteIdentical=($restored -eq (Get-Wtp18FileSha256 -Path $BackupPath)) }
}
