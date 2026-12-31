# AUDIT: F-03 - a game profile per game: the user assigns a priority and an optional High performance
# plan to one game executable (Steam, Epic or any .exe) once, with a typed consent. The window looks
# for an assigned game every 5 seconds and starts the existing journaled game session for it; it
# undoes the session 30 seconds after the game has gone. A scheduled task undoes it after 6 hours
# if the window is no longer there. One session at a time.
# Loaded inside Engine.psm1.

function Get-Wtp20GameProfilePath { Get-Wtp20StatePath 'game-profiles.json' }

function Get-Wtp20GameProfiles {
    param([string]$Path)
    if (!$Path) { $Path=Get-Wtp20GameProfilePath }
    if (![IO.File]::Exists($Path)) { return @() }
    $document=Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$document.Schema -ne 'wtp20.game-profiles/1') { throw 'unsupported_schema' }
    return @($document.Items | Where-Object { $_ })
}

function Save-Wtp20GameProfiles {
    param([object[]]$Items,[string]$Path)
    if (!$Path) { $Path=Get-Wtp20GameProfilePath }
    Write-Wtp20Json $Path ([ordered]@{Schema='wtp20.game-profiles/1';Items=@($Items)})
}

function Get-Wtp20GameSource([string]$Path) {
    $lower=([string]$Path).ToLowerInvariant()
    if ($lower.Contains('\steamapps\common\')) { return 'steam' }
    if ($lower.Contains('\epic games\')) { return 'epic' }
    return 'exe'
}

function Set-Wtp20GameProfile {
    param([Parameter(Mandatory=$true)][string]$Path,[ValidateSet('Normal','AboveNormal','High')][string]$Priority='AboveNormal',
        [bool]$Power=$false,[string]$Title='',[string]$StorePath,[switch]$Consent)
    if (!$Consent) { throw 'consent_required' }
    $file=Get-Wtp20LocalFile $Path '.exe' 2GB
    $full=$file.FullName
    $name=[IO.Path]::GetFileNameWithoutExtension($full)
    if ($name -in @(Get-Wtp20DebloatLaunchers) -or $name -in @('explorer','powershell','pwsh','cmd')) { throw 'game_profile_not_a_game' }
    $item=[pscustomobject]@{Id=[guid]::NewGuid().ToString('N');Path=$full;ProcessName=$name
        Title=$(if ($Title) { $Title } else { $name });Source=(Get-Wtp20GameSource $full);Priority=$Priority;Power=[bool]$Power
        AssignedAt=[DateTimeOffset]::UtcNow.ToString('o')}
    $items=@(Get-Wtp20GameProfiles -Path $StorePath | Where-Object { [string]$_.Path -ine $full })+@($item)
    Save-Wtp20GameProfiles -Items $items -Path $StorePath
    return $item
}

function Remove-Wtp20GameProfile {
    param([string[]]$Id,[string]$StorePath)
    $before=@(Get-Wtp20GameProfiles -Path $StorePath)
    $after=@($before | Where-Object { [string]$_.Id -notin $Id })
    Save-Wtp20GameProfiles -Items $after -Path $StorePath
    [pscustomobject]@{Removed=($before.Count-$after.Count);Items=$after}
}

function Find-Wtp20AssignedGame {
    # Light enough for a 5-second timer: only processes named like an assigned game are opened.
    param([object[]]$Profiles,[int]$SessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId)
    $byName=@{}
    foreach ($profile in @($Profiles)) {
        $key=([string]$profile.ProcessName).ToLowerInvariant()
        if (!$key) { continue }
        if (!$byName.ContainsKey($key)) { $byName[$key]=New-Object System.Collections.Generic.List[object] }
        [void]$byName[$key].Add($profile)
    }
    if (!$byName.Count) { return $null }
    $candidates=@(Get-Process -Name @($byName.Keys) -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $SessionId })
    foreach ($process in @($candidates | Sort-Object { try { $_.StartTime } catch { [datetime]::MaxValue } })) {
        try {
            $path=[string]$process.Path
            if (!$path) { continue }
            $profile=@($byName[$process.ProcessName.ToLowerInvariant()] | Where-Object { [string]$_.Path -ieq $path }) | Select-Object -First 1
            if ($profile) { return [pscustomobject]@{Profile=$profile;ProcessId=$process.Id;Path=$path} }
        } catch { continue }
    }
    return $null
}

function Register-Wtp20GameFallback {
    # A task of the signed-in user (no administrator rights): GameRestore.ps1 ends the session.
    param([Parameter(Mandatory=$true)][string]$JournalPath,[double]$Hours=6,[Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{32}$')][string]$SessionId)
    $name='WinTunePro20-GameRestore-'+$SessionId
    $script=Join-Path $PSScriptRoot 'GameRestore.ps1'
    $arguments='-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -JournalPath "{1}" -TaskName {2}' -f $script,$JournalPath,$name
    $action=New-ScheduledTaskAction -Execute (Get-Wtp20WindowsPowerShellPath) -Argument $arguments -WorkingDirectory $PSScriptRoot
    $trigger=New-ScheduledTaskTrigger -Once -At ([DateTime]::Now.AddHours($Hours))
    $settings=New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::FromMinutes(10))
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try { $user=$identity.Name } finally { $identity.Dispose() }
    $principal=New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $name -Action $action -Trigger $trigger -Settings $settings -Principal $principal -ErrorAction Stop | Out-Null
    return $name
}

function Unregister-Wtp20GameFallback([string]$TaskName) {
    if ($TaskName -notmatch '\AWinTunePro20-GameRestore-[0-9a-f]{32}\z') { return }
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
}

function Start-Wtp20AutoGameSession {
    param([Parameter(Mandatory=$true)][string]$ProfileId,[Parameter(Mandatory=$true)][int]$ProcessId,
        [switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    $profile=@(Get-Wtp20GameProfiles | Where-Object { [string]$_.Id -eq $ProfileId }) | Select-Object -First 1
    if (!$profile) { throw 'game_profile_missing' }
    if (@(Get-Wtp20OpenGameSessions | Where-Object { $_.State -ne 'closed' }).Count) { throw 'game_session_already_open' }
    $target=@(Get-Wtp20GameTargets | Where-Object { $_.ProcessId -eq $ProcessId -and [string]$_.Path -ieq [string]$profile.Path })
    if ($target.Count -ne 1) { throw 'game_not_ready' }
    $session=Start-Wtp20GameSession -Target $target[0] -Priority ([string]$profile.Priority) -HighPerformancePowerPlan:([bool]$profile.Power) -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent
    $journal=Get-Wtp20GameJournalPath
    try { $task=Register-Wtp20GameFallback -JournalPath $journal -SessionId $session.SessionId }
    catch {
        # Without the safety net the session is not kept.
        try { Stop-Wtp20GameSession -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent -JournalPath $journal -ExpectedSessionId $session.SessionId | Out-Null } catch { $null=$_ }
        throw 'game_fallback_unavailable'
    }
    [pscustomobject]@{SchemaVersion='wtp20.auto-game/1';State=[string]$session.State;ProfileId=$ProfileId;Title=[string]$profile.Title
        ProcessId=$ProcessId;ProcessStartTime=$session.ProcessStartTime;JournalPath=$journal;TaskName=$task;Priority=[string]$profile.Priority;Power=[bool]$profile.Power}
}

function Stop-Wtp20AutoGameSession {
    param([Parameter(Mandatory=$true)][string]$JournalPath,[string]$TaskName,[switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    if ($TaskName -notmatch '\AWinTunePro20-GameRestore-([0-9a-f]{32})\z') { throw 'game_session_changed' }
    $result=Stop-Wtp20GameSession -ExpectedSessionId $Matches[1] -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -JournalPath $JournalPath
    if ($result.State -eq 'closed') { Unregister-Wtp20GameFallback $TaskName }
    return $result
}
