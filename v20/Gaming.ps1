. (Join-Path $PSScriptRoot 'shared\GameApps.ps1')
$script:Wtp181MenuProjectRoot=$script:projectRoot
$script:Wtp181MenuLanguage='en'

function Get-Wtp20GameTargets {
    param([ValidateSet('pl','en')][string]$Language='pl')
    Import-Wtp20Component Games
    Set-Wtp18GamesLanguage $Language | Out-Null
    $script:Wtp181MenuLanguage=$Language
    # AUDIT: NF-02 - browsers stay on the target list, so a cloud game (GeForce NOW, Xbox Cloud
    # Gaming) in a browser window can get game mode too.
    foreach ($row in @(Get-Wtp19RunningApplications -IncludeBrowsers)) {
        try { $path=(Get-Process -Id $row.Id -ErrorAction Stop).Path } catch { continue }
        if (!$path) { continue }
        [pscustomobject]@{GameId=$row.Kind+':'+$row.Name;Title=[pscustomobject]@{pl=$row.Title;en=$row.Title}
            ProcessId=$row.Id;ProcessName=$row.Name;StartTicks=$row.StartTimeTicks;Path=$path}
    }
}

function Resolve-Wtp20GameTarget {
    param($Target)
    $matches=@(Get-Wtp20GameTargets | Where-Object {
        $_.ProcessId -eq $Target.ProcessId -and $_.StartTicks -eq $Target.StartTicks -and
        $_.GameId -eq $Target.GameId -and $_.Path -eq $Target.Path
    })
    if ($matches.Count -ne 1) { throw 'game_identity_changed' }
    return $matches[0]
}

function Get-Wtp20GameJournalPaths {
    # v19 and v20 share the default journal; early v20 betas used the preview state folder.
    @((Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'WinTunePro\state\game-session.json'),
      (Get-Wtp20StatePath 'game-session.json'))
}

function Get-Wtp20GameJournalPath {
    # AUDIT: P0-07 - the window may name one of the known journals when two sessions are open.
    param([string]$Preferred='')
    $paths=Get-Wtp20GameJournalPaths
    if ($Preferred) {
        if ($Preferred -notin $paths) { throw 'invalid_game_journal' }
        return $Preferred
    }
    $open=@(foreach ($path in $paths) {
        if (![IO.File]::Exists($path)) { continue }
        if ((Read-Wtp18GameJournal -JournalPath $path).State -ne 'closed') { $path }
    })
    if ($open.Count -gt 1) { throw 'multiple_open_game_sessions' }
    if ($open.Count) { return $open[0] }
    return $paths[0]
}

function Get-Wtp20OpenGameSessions {
    # AUDIT: P0-07 - every unfinished session from the v19 and v20 journals, for the recovery
    # bar at start and for the choice list when more than one is open.
    Import-Wtp20Component Games
    $paths=Get-Wtp20GameJournalPaths
    foreach ($path in $paths) {
        if (![IO.File]::Exists($path)) { continue }
        $source=if ($path -eq $paths[0]) {'v19-v20'} else {'v20-beta'}
        try { $journal=Read-Wtp18GameJournal -JournalPath $path }
        catch {
            [pscustomobject]@{Path=$path;Source=$source;State='damaged';ProcessName='';ProcessId=0;StartedAt='';PowerChanged=$false;Running=$false;Error=$_.Exception.Message}
            continue
        }
        if ($null -eq $journal -or [string]$journal.State -eq 'closed') { continue }
        $running=$false
        try {
            $process=Get-Process -Id ([int]$journal.ProcessId) -ErrorAction Stop
            $running=$process.StartTime.ToUniversalTime().Ticks -eq ([datetime]$journal.ProcessStartTime).ToUniversalTime().Ticks
        } catch { $running=$false }
        $power=@($journal.Changes | Where-Object { [string]$_.Kind -eq 'powerPlan' -and [string]$_.Stage -ne 'restored' })
        [pscustomobject]@{Path=$path;Source=$source;State=[string]$journal.State;ProcessName=[string]$journal.ProcessName
            ProcessId=[int]$journal.ProcessId;StartedAt=[string]$journal.StartedAt;PowerChanged=($power.Count -gt 0);Running=$running;Error=''}
    }
}

function Get-Wtp20GameSession {
    param([string]$JournalPath='')
    Import-Wtp20Component Games
    Read-Wtp18GameJournal -JournalPath (Get-Wtp20GameJournalPath -Preferred $JournalPath)
}

function Start-Wtp20GameSession {
    param([Parameter(Mandatory=$true)]$Target,[ValidateSet('Normal','AboveNormal','High')][string]$Priority='AboveNormal',
        [switch]$HighPerformancePowerPlan,[switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    $confirmed=Resolve-Wtp20GameTarget $Target
    $null=Get-Wtp20LocalFile $confirmed.Path '.exe' 2GB
    $parameters=@{ProcessName=$confirmed.ProcessName;ProcessId=$confirmed.ProcessId;ExpectedStartTimeTicks=$confirmed.StartTicks
        Priority=$Priority;HighPerformancePowerPlan=[bool]$HighPerformancePowerPlan;JournalPath=(Get-Wtp20GameJournalPath);Confirm=$false}
    Start-Wtp18GameSession @parameters
}

function Stop-Wtp20GameSession {
    param([switch]$PowerLab,[switch]$HostConsent,[switch]$Consent,[switch]$OnProcessExit,[string]$JournalPath='',[string]$ExpectedSessionId='')
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    # AUDIT: P0-07 - restore exactly the session the user picked.
    $JournalPath=Get-Wtp20GameJournalPath -Preferred $JournalPath
    $journal=Get-Wtp20GameSession -JournalPath $JournalPath
    if (!$journal -or $journal.State -eq 'closed') { return [pscustomobject]@{Restored=$true;State='closed';Errors=@()} }
    if ($journal.PSObject.Properties['SessionId']) {
        if ($ExpectedSessionId -and $ExpectedSessionId -cne $journal.SessionId) { throw 'game_session_changed' }
        $ExpectedSessionId=[string]$journal.SessionId
    } elseif ($ExpectedSessionId) { throw 'game_session_changed' }
    $running=Get-Process -Id $journal.ProcessId -ErrorAction SilentlyContinue
    $same=$running -and $running.StartTime.ToUniversalTime().Ticks -eq ([datetime]$journal.ProcessStartTime).ToUniversalTime().Ticks
    if ($same -and $OnProcessExit) { return [pscustomobject]@{Restored=$false;State='running';Errors=@();JournalPath=$JournalPath} }
    foreach ($change in $journal.Changes | Where-Object Stage -ne 'restored') {
        if ($change.Kind -eq 'priority' -and $same -and [string]$running.PriorityClass -notin @([string]$change.Before,[string]$change.After)) {
            throw 'game_priority_changed'
        }
        if ($change.Kind -eq 'powerPlan' -and (Get-Wtp20ActivePowerGuid) -notin @([string]$change.Before,[string]$change.After)) {
            throw 'game_power_changed'
        }
    }
    $result=Stop-Wtp18GameSession -Force -JournalPath $JournalPath -ExpectedSessionId $ExpectedSessionId -Confirm:$false
    [pscustomobject]@{Restored=$result.Restored;State=$(if ($result.Restored) {'closed'} else {'recovery-required'});Errors=@($result.Errors);JournalPath=$JournalPath}
}

function Get-Wtp20FrameReport {
    param([Parameter(Mandatory=$true)][string]$CsvPath)
    $file=Get-Wtp20LocalFile $CsvPath '.csv' 32MB
    $rows=@(Import-Csv -LiteralPath $file.FullName)
    if (!$rows.Count) { throw 'frames_unavailable' }
    $columns=$rows[0].PSObject.Properties.Name
    $metric=if ('MsBetweenPresents' -in $columns) {'MsBetweenPresents'} elseif ('FrameTime' -in $columns) {'FrameTime'} else { throw 'frame_column_missing' }
    $groups=@()
    if ('ProcessID' -in $columns -and 'SwapChainAddress' -in $columns) {
        $groups=@($rows | Group-Object ProcessID,SwapChainAddress | Sort-Object Count -Descending)
        if ($groups.Count -gt 1 -and $groups[0].Count -eq $groups[1].Count) { throw 'frame_stream_ambiguous' }
        $rows=@($groups[0].Group)
    }
    $application=''
    if ('Application' -in $columns) {
        $apps=@($rows | ForEach-Object { ([string]$_.Application).Trim().ToLowerInvariant() } | Sort-Object -Unique)
        if ($apps.Count -eq 1) { $application=$apps[0] }
    }
    $frames=New-Object 'System.Collections.Generic.List[double]'
    foreach ($row in $rows) {
        $ms=0.0
        if ([double]::TryParse([string]$row.$metric,[Globalization.NumberStyles]::Float,
                [Globalization.CultureInfo]::InvariantCulture,[ref]$ms) -and $ms -gt 0 -and $ms -le 60000) {
            $frames.Add($ms)
        }
    }
    $n=$frames.Count
    if ($n -lt 10) { throw 'frames_unavailable' }
    $frames.Sort()
    $total=($frames | Measure-Object -Sum).Sum
    $median=$frames[[int][Math]::Ceiling($n*0.5)-1]
    $stutterLimit=[Math]::Max(1000/30,2*$median)
    $counts=@(0,0,0,0)
    $spikes=0
    foreach ($ms in $frames) {
        if ($ms -le 8.33) { $counts[0]++ } elseif ($ms -le 16.67) { $counts[1]++ }
        elseif ($ms -le 33.33) { $counts[2]++ } else { $counts[3]++ }
        if ($ms -gt $stutterLimit) { $spikes++ }
    }
    $tail1=[int][Math]::Ceiling($n*0.01)
    $tail01=[int][Math]::Ceiling($n*0.001)
    $sum1=($frames.GetRange($n-$tail1,$tail1) | Measure-Object -Sum).Sum
    $sum01=($frames.GetRange($n-$tail01,$tail01) | Measure-Object -Sum).Sum
    [pscustomobject]@{
        SchemaVersion='wtp20.frames/1';Application=$application;Measured=$true;Source='PresentMon CSV';Column=$metric
        CsvSha256=(Get-Wtp20FileSha256 $file.FullName)
        Frames=$n;Ignored=$rows.Count-$n;StreamCount=$groups.Count
        CaptureSeconds=[Math]::Round($total/1000,2);AvgFps=[Math]::Round(1000*$n/$total,2)
        OnePercentLow=[Math]::Round(1000*$tail1/$sum1,2);PointOneLow=[Math]::Round(1000*$tail01/$sum01,2)
        MedianMs=[Math]::Round($median,2);P95ms=[Math]::Round($frames[[int][Math]::Ceiling($n*0.95)-1],2)
        P99ms=[Math]::Round($frames[[int][Math]::Ceiling($n*0.99)-1],2)
        FrameBins=$counts;Spikes=$spikes;SpikeThresholdMs=[Math]::Round($stutterLimit,2)
        Quality=$(if ($groups.Count -eq 1 -and $n -ge 1000 -and $n -eq $rows.Count) {'usable'} else {'limited'})
        Cause='unverified'
    }
}

function Invoke-Wtp20Capture {
    # AUDIT: P1-03 - duration 30 s to 60 min and phase before/after, as in v19.
    param([Parameter(Mandatory=$true)]$Target,[string]$PresentMonPath,[string]$ExpectedSha256,
        [ValidateRange(30,3600)][int]$Duration=30,[ValidateSet('before','after')][string]$Phase='before',[string]$SessionId='',[switch]$Consent)
    if (!$Consent) { throw 'consent_required' }
    $confirmed=Resolve-Wtp20GameTarget $Target
    $exe=Get-Wtp20LocalFile $PresentMonPath '.exe' 128MB
    $ExpectedSha256=([string]$ExpectedSha256).Trim()
    # AUDIT: P1-04 - the executor verifies the Intel signature or an official, bundled hash.
    # Pin this file too so a file swap between selection and capture is detected.
    if (!$ExpectedSha256) { $ExpectedSha256=Get-Wtp20FileSha256 $exe.FullName }
    elseif ($ExpectedSha256 -notmatch '\A[0-9a-fA-F]{64}\z') { throw 'presentmon_hash_format' }
    $directory=Get-Wtp20StatePath ('captures\'+[guid]::NewGuid().ToString())
    $parameters=@{ProcessName=($confirmed.ProcessName+'.exe');DurationSeconds=$Duration;OutputDirectory=$directory
        PresentMonPath=$exe.FullName;ExpectedSha256=$ExpectedSha256;TargetProcessId=$confirmed.ProcessId;Phase=$Phase;Confirm=$false}
    $result=Invoke-Wtp18PresentMonCapture @parameters
    if (!$result.Measured) { return $result }
    $report=Get-Wtp20FrameReport -CsvPath $result.Csv
    $report | Add-Member GameId $confirmed.GameId
    # AUDIT: A2-10 - the capture carries the game session it belongs to, so the window groups
    # a before/after pair from one session instead of matching two unrelated runs.
    $report | Add-Member SessionId $SessionId
    $report | Add-Member CaptureIdentity 'checked-at-start'
    $report | Add-Member RequestedSeconds $Duration
    $report | Add-Member ProcessName $result.ProcessName
    $report | Add-Member DurationSec $result.DurationSec
    $report | Add-Member Phase $Phase
    $report | Add-Member CapturedAt $result.CapturedAt
    $benchmark=Join-Path $directory 'comparison-input.json'
    Write-Wtp20Json $benchmark @{Measured=$true;ProcessName=$result.ProcessName;DurationSec=$result.DurationSec;Phase=$Phase
        CapturedAt=$result.CapturedAt;GameId=$confirmed.GameId;SessionId=$SessionId;Stats=$report}
    $report | Add-Member BenchmarkFile $benchmark
    Write-Wtp20Json (Join-Path $directory 'wtp20-frames.json') $report
    return $report
}

function ConvertTo-Wtp20FrameInput {
    # AUDIT: P1-03 - one shape for every saved frame report:
    #   v19 benchmark-<phase>.json: CsvSha256 at the top, Stats from PresentMon;
    #   v20 comparison-input.json: Stats with Column and CsvSha256;
    #   v20 wtp20-frames.json: the report itself (SchemaVersion wtp20.frames/1).
    param([Parameter(Mandatory=$true)]$Document)
    $top=$Document.PSObject.Properties
    if ($top['Stats'] -and $null -ne $Document.Stats) {
        $stats=$Document.Stats
        $measured=[bool]($top['Measured'] -and $Document.Measured)
    } elseif ($top['SchemaVersion'] -and [string]$Document.SchemaVersion -eq 'wtp20.frames/1') {
        $stats=$Document
        $measured=[bool]($top['Measured'] -and $Document.Measured)
    } else { throw 'frames_not_comparable' }
    $inner=$stats.PSObject.Properties
    $read={ param($Name) if ($top[$Name] -and $null -ne $Document.$Name) { $Document.$Name } elseif ($inner[$Name] -and $null -ne $stats.$Name) { $stats.$Name } else { $null } }
    $column=[string](& $read 'Column')
    # v19 always captures with --v1_metrics, whose frame column is MsBetweenPresents.
    if (!$column) { $column='MsBetweenPresents' }
    $process=([string](& $read 'ProcessName')).Trim()
    if ($process -match '(?i)\.exe\z') { $process=$process.Substring(0,$process.Length-4) }
    $duration=& $read 'DurationSec'
    if ($null -eq $duration) { $duration=& $read 'RequestedSeconds' }
    $values=[ordered]@{}
    foreach ($metric in @('AvgFps','OnePercentLow','PointOneLow')) {
        $value=& $read $metric
        if ($null -eq $value) { throw 'frames_not_comparable' }
        $values[$metric]=[double]$value
    }
    [pscustomobject]@{SchemaVersion='wtp20.frame-input/1';Measured=$measured;ProcessName=$process.ToLowerInvariant()
        DurationSec=$(if ($null -ne $duration) {[int]$duration} else {0});Phase=[string](& $read 'Phase')
        SessionId=[string](& $read 'SessionId')
        Column=$column;CsvSha256=([string](& $read 'CsvSha256')).ToUpperInvariant()
        Stats=[pscustomobject]@{AvgFps=$values.AvgFps;OnePercentLow=$values.OnePercentLow;PointOneLow=$values.PointOneLow;Column=$column}}
}

function Get-Wtp20SavedCaptures {
    # AUDIT: P1-04 - saved captures listed with game, phase and time instead of two untitled file dialogs.
    $root=Get-Wtp20StatePath 'captures'
    if (![IO.Directory]::Exists($root)) { return }
    foreach ($folder in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
        $path=Join-Path $folder.FullName 'comparison-input.json'
        if (![IO.File]::Exists($path)) { continue }
        try {
            $document=Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            $frameInput=ConvertTo-Wtp20FrameInput $document
            $when=if ($document.PSObject.Properties['CapturedAt'] -and $document.CapturedAt) {[string]$document.CapturedAt} else {$folder.LastWriteTimeUtc.ToString('o')}
            [pscustomobject]@{Path=$path;ProcessName=$frameInput.ProcessName;Phase=$frameInput.Phase;DurationSec=$frameInput.DurationSec
                SessionId=$frameInput.SessionId;CapturedAt=$when;AvgFps=$frameInput.Stats.AvgFps;State='ok'}
        } catch {
            # AUDIT: P0-06 - a damaged capture is shown as damaged; the rest of the list stays.
            [pscustomobject]@{Path=$path;ProcessName='';Phase='';DurationSec=0;SessionId='';CapturedAt=$folder.LastWriteTimeUtc.ToString('o');AvgFps=0;State='damaged'}
        }
    }
}

function Get-Wtp20MinecraftPath {
    Join-Path ([Environment]::GetFolderPath('ApplicationData')) '.minecraft\options.txt'
}

function Get-Wtp20FileSha256([string]$Path) {
    $stream=[IO.File]::OpenRead($Path)
    try {
        $algorithm=[Security.Cryptography.SHA256]::Create()
        try { [BitConverter]::ToString($algorithm.ComputeHash($stream)).Replace('-','') }
        finally { $algorithm.Dispose() }
    } finally { $stream.Dispose() }
}

function Get-Wtp20BytesHash([byte[]]$Bytes) {
    $algorithm=[Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($algorithm.ComputeHash($Bytes)).Replace('-','') }
    finally { $algorithm.Dispose() }
}

function Convert-Wtp20MinecraftOptions {
    param([byte[]]$Bytes,$Settings)
    $encoding=[Text.UTF8Encoding]::new($false,$true)
    $prefix=0
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 239 -and $Bytes[1] -eq 187 -and $Bytes[2] -eq 191) {
        $prefix=3
    } elseif ($Bytes.Length -ge 2 -and (($Bytes[0] -eq 255 -and $Bytes[1] -eq 254) -or ($Bytes[0] -eq 254 -and $Bytes[1] -eq 255))) {
        $encoding=[Text.UnicodeEncoding]::new(($Bytes[0] -eq 254),$false,$true)
        $prefix=2
    }
    $text=$encoding.GetString($Bytes,$prefix,$Bytes.Length-$prefix)
    if ($text.Contains([char]0)) { throw 'unsupported_profile_encoding' }
    $changes=@(foreach ($setting in $Settings.PSObject.Properties) {
        $pattern='(?m)^[ \t]*'+[regex]::Escape($setting.Name)+':[ \t]*(?<value>[^\r\n]*)'
        $found=[regex]::Matches($text,$pattern)
        if ($found.Count -gt 1) { throw 'profile_keys_ambiguous' }
        if ($found.Count -ne 1) { continue }
        $value=$found[0].Groups['value']
        $replacement=[string]$setting.Value
        if ($value.Value -ceq $replacement) { continue }
        $text=$text.Remove($value.Index,$value.Length).Insert($value.Index,$replacement)
        [pscustomobject]@{Key=$setting.Name;Before=$value.Value;After=$replacement}
    })
    $body=$encoding.GetBytes($text)
    $after=[byte[]]::new($prefix+$body.Length)
    [Array]::Copy($Bytes,0,$after,0,$prefix)
    [Array]::Copy($body,0,$after,$prefix,$body.Length)
    [pscustomobject]@{Changes=$changes;Bytes=$after}
}

function Get-Wtp20MinecraftContext([string]$Preset) {
    Import-Wtp20Component Games
    $entry=Get-Wtp18GamePreset -GameId minecraft-java -Preset $Preset
    $target=$entry.Game.configTargets[0]
    $path=Get-Wtp20MinecraftPath
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw 'minecraft_options_missing' }
    $file=Get-Wtp20LocalFile $path '.txt' 2MB
    $bytes=[IO.File]::ReadAllBytes($file.FullName)
    if (!$bytes.Length -or $bytes.Length -gt 2MB) { throw 'unsupported_file' }
    $edit=Convert-Wtp20MinecraftOptions $bytes $target.presets.$Preset
    $review=[pscustomobject]@{SchemaVersion='wtp20.minecraft-review/1';Timestamp=[DateTimeOffset]::UtcNow.ToString('o')
        Preset=$Preset;Sha256=(Get-Wtp20BytesHash $bytes);Path=$file.FullName;Changes=$edit.Changes}
    [pscustomobject]@{Review=$review;Before=$bytes;After=$edit.Bytes}
}

function Get-Wtp20MinecraftReview {
    param([ValidateSet('quality','balanced','fps')][string]$Preset='balanced')
    return (Get-Wtp20MinecraftContext $Preset).Review
}

function Assert-Wtp20MinecraftClosed {
    $session=(Get-Process -Id $PID).SessionId
    if (@(Get-Process java,javaw -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session).Count) {
        throw 'minecraft_java_running'
    }
}

function Write-Wtp20ProfileBytes($Path,[byte[]]$Bytes) {
    $file=[IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $file.Write($Bytes,0,$Bytes.Length);$file.Flush($true) } finally { $file.Dispose() }
}

function Set-Wtp20MinecraftBytes($Path,[byte[]]$Bytes,$ExpectedHash) {
    $stage=$Path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try {
        Write-Wtp20ProfileBytes $stage $Bytes
        Assert-Wtp20MinecraftClosed
        Get-Wtp20LocalFile $Path '.txt' 2MB -AllowEmpty | Out-Null
        if ((Get-Wtp20FileSha256 $Path) -ne $ExpectedHash) { throw 'profile_context_changed' }
        [IO.File]::Replace($stage,$Path,[System.Management.Automation.Language.NullString]::Value)
        if ((Get-Wtp20FileSha256 $Path) -ne (Get-Wtp20BytesHash $Bytes)) { throw 'profile_write_unverified' }
    } finally {
        if ([IO.File]::Exists($stage)) { [IO.File]::Delete($stage) }
    }
}

function Invoke-Wtp20MinecraftProfile {
    param([Parameter(Mandatory=$true)]$Plan,[switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    if ($Plan.SchemaVersion -ne 'wtp20.minecraft-review/1' -or $Plan.Preset -notin @('quality','balanced','fps')) { throw 'unsupported_schema' }
    Assert-Wtp20FreshTimestamp $Plan.Timestamp
    $scope=Get-Wtp20PowerStore
    Use-Wtp20PowerLock $scope {
        Assert-Wtp20MinecraftClosed
        if (@(Get-Wtp20TechnicalHistory | Where-Object { $_.Kind -eq 'profiles' -and $_.State -in @('running','committed','recovery-required','undoing') }).Count) {
            throw 'profile_recovery_pending'
        }
        $context=Get-Wtp20MinecraftContext $Plan.Preset
        $review=$context.Review
        if ($review.Sha256 -ne $Plan.Sha256 -or !$review.Changes.Count) { throw 'profile_context_changed' }
        $id=[guid]::NewGuid().ToString()
        $path=Get-Wtp20StatePath ('profiles\'+$id+'.json')
        $backupRoot=Get-Wtp20StatePath ('profile-backups\'+$id)
        [void][IO.Directory]::CreateDirectory($backupRoot)
        $backup=Join-Path $backupRoot 'options.txt'
        Write-Wtp20ProfileBytes $backup $context.Before
        if ((Get-Wtp20FileSha256 $backup) -ne $review.Sha256) { throw 'profile_backup_unverified' }
        $receipt=[pscustomobject]@{SchemaVersion='wtp20.profile-result/2';Id=$id;Timestamp=[DateTimeOffset]::UtcNow.ToString('o')
            Action='minecraft-java';State='running';Path=$review.Path;BeforeSha256=$review.Sha256
            AfterSha256=(Get-Wtp20BytesHash $context.After);Backup=$backup;Owner=$scope.Owner;Machine=$scope.Machine;Code=''}
        Write-Wtp20Json $path $receipt
        try {
            Set-Wtp20MinecraftBytes $review.Path $context.After $review.Sha256
            $receipt.State='committed'
        } catch {
            $receipt.State='recovery-required'
            $receipt.Code=$_.Exception.Message
        }
        Write-Wtp20Json $path $receipt
        return $receipt
    }
}

function Undo-Wtp20MinecraftProfile {
    param([Parameter(Mandatory=$true)][guid]$ReceiptId,[switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    $scope=Get-Wtp20PowerStore
    Use-Wtp20PowerLock $scope {
        Assert-Wtp20MinecraftClosed
        $id=$ReceiptId.ToString()
        $path=Get-Wtp20StatePath ('profiles\'+$id+'.json')
        $record=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        $old=$record.SchemaVersion -eq 'wtp20.profile-result/1'
        if ($record.Id -ne $id -or $record.Path -ine (Get-Wtp20MinecraftPath) -or $record.BeforeSha256 -notmatch '\A[0-9A-F]{64}\z' -or
            ($old -and $record.State -notin @('committed','rolled-back')) -or
            (!$old -and ($record.SchemaVersion -ne 'wtp20.profile-result/2' -or $record.Owner -ne $scope.Owner -or $record.Machine -ne $scope.Machine -or
                $record.State -notin @('running','committed','recovery-required','undoing','rolled-back')))) { throw 'invalid_profile_receipt' }
        if ($record.State -eq 'rolled-back') { return $record }
        $config=Get-Wtp20LocalFile $record.Path '.txt' 2MB -AllowEmpty
        $active=(Get-Wtp20FileSha256 $config.FullName)
        if ($active -ne $record.BeforeSha256) {
            if ($active -ne $record.AfterSha256 -and ($old -or $config.Length -ne 0)) { throw 'profile_context_changed' }
            $backupRoot=Get-Wtp20StatePath ('profile-backups\'+$id)
            if (![IO.Path]::GetFullPath($record.Backup).StartsWith($backupRoot+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'invalid_profile_receipt' }
            $backup=Get-Wtp20LocalFile $record.Backup ([IO.Path]::GetExtension($record.Backup)) 2MB
            $bytes=[IO.File]::ReadAllBytes($backup.FullName)
            if ((Get-Wtp20BytesHash $bytes) -ne $record.BeforeSha256) { throw 'profile_backup_unverified' }
            if (!$old) {
                $record.State='undoing'
                Write-Wtp20Json $path $record
            }
            Set-Wtp20MinecraftBytes $config.FullName $bytes $active
        }
        $record.State='rolled-back'
        Write-Wtp20Json $path $record
        return $record
    }
}
