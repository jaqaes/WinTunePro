# WinTunePro 20 - emergency recovery without the main window (Recovery-WinTunePro.bat).
# AUDIT: RC4-04 (audit 9.4) - when the window does not start, this console lists the same history as
# Recovery and takes back one open change at a time through the same validated commands (UAC bridge,
# journals, plan checks, the global change lock). "P" writes the recovery plan to a text file on the
# Desktop: every open change, how to undo it and what to do by hand (System Restore, safe mode).
# Nothing changes without a number and the typed word TAK / YES.
param([ValidateSet('', 'pl', 'en')][string]$Language = '', [switch]$PlanOnly)
$ErrorActionPreference = 'Stop'
if (!$Language) { $Language = if ((Get-UICulture).TwoLetterISOLanguageName -eq 'pl') { 'pl' } else { 'en' } }
function Get-RvText([string]$Pl, [string]$En) { if ($Language -eq 'pl') { $Pl } else { $En } }
try {
    . (Join-Path $PSScriptRoot 'Verify-Package.ps1')
    Assert-Wtp20Package
    Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -Force
} catch {
    Write-Host (Get-RvText 'Paczka WinTunePro jest niepełna albo zmieniona; rozpakuj ją ponownie. Do tego czasu użyj Przywracania systemu (rstrui.exe).' 'The WinTunePro package is incomplete or changed; extract it again. Until then use System Restore (rstrui.exe).') -ForegroundColor Red
    Write-Host $_.Exception.Message
    exit 2
}
$engine = Get-Module Engine

function Get-RvMessage([string]$Code) {
    # The window's catalog first (pl-PL.json / en-US.json), then the code itself.
    try { return (Get-Wtp20Text -Key $Code -Language $Language) } catch { $null = $_ }
    try { $power = (& $engine { param($l) Get-Wtp20TextCatalog $l } $Language).powerMessages; if ($power.PSObject.Properties[$Code]) { return [string]$power.$Code } } catch { $null = $_ }
    return $Code
}

function Get-RvKindText([string]$Kind) {
    $key = 'rcKind' + $Kind
    try { return (Get-Wtp20Text -Key $key -Language $Language) } catch { return $Kind }
}

function Get-RvOpen {
    # AUDIT: A07
    foreach ($item in @(Get-RcHistory)) {
        if ($item.State -eq 'damaged') {
            Write-Host ((Get-RvText 'Uszkodzony wpis' 'Damaged record')+' - '+$item.Title) -ForegroundColor Red
        }
        if ($item.Kind -eq 'debloat' -and ($item.State -eq 'damaged' -or ($item.Undo -eq 'debloat' -and @($item.Data.Issues | Where-Object Code -eq 'backup_only').Count))) {
            try {
                $file=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'WinTunePro\state\debloat-restore.json'
                $valid=& $engine {
                    param($path)
                    $owner=Get-Wtp20OwnerSid
                    if (Test-Path -LiteralPath $path) {
                        try { $primary=Get-Content -LiteralPath (Get-Wtp20LocalFile $path '.json' 16MB).FullName -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop } catch { $primary=$null }
                        if ($primary -and $primary.UserSid -ne $owner) { return $false }
                    }
                    $bak=Get-Content -LiteralPath (Get-Wtp20LocalFile ($path+'.bak') '.bak' 16MB).FullName -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                    if (!$owner -or $bak.UserSid -ne $owner) { return $false }
                    [bool](Get-RcDebloatSummary $bak).Open
                } $file
                if (!$valid) { throw 'debloat_journal_decision_invalid' }
                $item.Undo='debloat'
                $item.Title='Debloat (.bak)'
            } catch {
                Write-Host (Get-RvText 'Brak poprawnej otwartej kopii .bak tego konta.' 'No valid open .bak for this account.') -ForegroundColor Yellow
                continue
            }
        }
        if ($item.Undo) { $item }
    }
}

function Format-RvDate($At) {
    try { if ($At -and [DateTimeOffset]$At -ne [DateTimeOffset]::MinValue) { return ([DateTimeOffset]$At).ToLocalTime().ToString('dd.MM.yyyy HH:mm') } } catch { $null = $_ }
    return '—'
}

function Write-RvPlan($Open) { Save-Wtp20RecoveryPlan -Events $Open -Language $Language }

function Invoke-RvUndo($Event) {
    $data = $Event.Data
    $lang = $Language
    switch ([string]$Event.Undo) {
        'power' { return Invoke-Wtp20GuardedOperation -Operation 'power-transition' -Argument @{Operation = 'undo'; Data = $data.Id} -HostConsent -Consent }
        'rollback' { return Invoke-Wtp20GuardedOperation -Operation 'rollback' -Argument @{Id = $data.SessionId; ActionId = ''} -HostConsent -Consent }
        'classic' { return Invoke-Wtp20GuardedOperation -Operation 'classic-rollback' -Argument @{Id = $data.SessionId; Modules = @($data.Modules); Language = $lang} -HostConsent -Consent }
        'debloat' { return Invoke-Wtp20SuiteOp -Operation 'debloat-restore' -Argument @{JournalDecision=$(if ($Event.Title -eq 'Debloat (.bak)') {'backup'} else {''})} -HostConsent -Consent -Language $lang }
        'timed' { return Invoke-Wtp20SuiteOp -Operation 'timed-debloat-undo' -Argument @{Id = $data.Id} -HostConsent -Consent -Language $lang }
        'autostart' {
            # AUDIT: A04 - entries of an older record that may never have been removed by WinTunePro are restored only on Y.
            $uncertain = @(if ($data.PSObject.Properties['Uncertain']) { @($data.Uncertain) })
            $restoreUncertain = $false
            if ($uncertain.Count) { $restoreUncertain = (Read-Host (Get-RvText ('Nie wiadomo, czy WinTunePro usunął te wpisy: {0}. Przywrócić je z kopii? (T/N)' -f ($uncertain -join ', ')) ('Unknown whether WinTunePro removed these entries: {0}. Restore them from the copy? (Y/N)' -f ($uncertain -join ', ')))).Trim() -match '^(t|y)' }
            return Invoke-Wtp20GuardedOperation -Operation 'legacy-autostart-undo' -Argument @{Id = [string]$data.Id; RestoreUncertain = [bool]$restoreUncertain} -HostConsent -Consent
        }
        'tune' { return Use-Wtp20Mutation { Invoke-Wtp20Workflow -Operation 'tune-undo' -Argument $data -HostConsent -Consent } }
        'profile' { return Use-Wtp20Mutation { Invoke-Wtp20Workflow -Operation 'profile-undo' -Argument $data.Id -HostConsent -Consent } }
        'game' { return Use-Wtp20Mutation { Invoke-Wtp20Workflow -Operation 'game-stop' -Argument $data -HostConsent -Consent } }
        'preset' { return Use-Wtp20Mutation { Invoke-Wtp20Workflow -Operation 'game-preset-undo' -Argument $data.Id -HostConsent -Consent } }
    }
    throw 'unknown_undo'
}

function Format-RvResult($Result) {
    # AUDIT: A02 - only the text of the result; Get-RvVerdict decides whether the undo is done.
    if ($null -eq $Result) { return '' }
    if ($Result.PSObject.Properties['SchemaVersion'] -and [string]$Result.SchemaVersion -eq 'wtp20.suite/1') { return (Format-Wtp20SuiteText -Result $Result -Language $Language) }
    if ($Result.PSObject.Properties['State']) { return ((Get-RvText 'Stan: ' 'State: ') + [string]$Result.State) }
    return ''
}

function Get-RvKey($Event) {
    # AUDIT: A02 - the same change in a later history read: its kind, its undo and the ids the undo uses.
    $data = $Event.Data
    $ids = foreach ($name in @('SessionId', 'Id', 'ActionId', 'JournalPath')) {
        if ($data -is [Collections.IDictionary]) { if ($data.Contains($name)) { [string]$data[$name] } }
        elseif ($null -ne $data -and $data.PSObject.Properties[$name]) { [string]$data.$name }
    }
    (@([string]$Event.Kind, [string]$Event.Undo) + @($ids)) -join '|'
}

function Get-RvProblems($Result) {
    # AUDIT: A02 - the parts of a result that report a failed, refused or partial undo, with the reason.
    foreach ($item in @($Result)) {
        if ($null -eq $item -or $item -is [string] -or $item -is [ValueType]) { continue }
        $props = $item.PSObject.Properties
        $bad = @(foreach ($name in @('Status', 'State', 'Outcome')) { if ($props[$name] -and [string]$item.$name -match '(?i)fail|conflict|incomplete|partial|recovery-required|damaged') { [string]$item.$name } })
        $refused = $props['Succeeded'] -and $item.Succeeded -is [bool] -and !$item.Succeeded
        $errors = @(if ($props['Errors']) { $item.Errors | Where-Object { $_ } })
        if (!$bad.Count -and !$refused -and !$errors.Count) { continue }
        $what = @(foreach ($name in @('ActionId', 'Name', 'Id')) { if ($props[$name] -and $item.$name) { [string]$item.$name } }) | Select-Object -First 1
        $why = if ($props['Error'] -and $item.Error) { Get-RvMessage ([string]$item.Error) } elseif ($errors.Count) { @($errors | ForEach-Object { Get-RvMessage ([string]$_) }) -join '; ' } else { $bad -join ', ' }
        (@($what) + @($why) | Where-Object { $_ }) -join ' — '
    }
}

function Get-RvVerdict($Result, [bool]$StillOpen, [bool]$Damaged = $false) {
    # AUDIT: A02 - "done" only when the result names no failure and History no longer lists the change as open.
    # Full success needs a confirmation: an empty result is "unconfirmed", a History entry damaged by the undo is
    # "damaged", and Restore Debloat with Appx apps left for a reinstall by hand is "manual" (ManualCount).
    $problems = @(Get-RvProblems $Result)
    $items = @(@($Result) | Where-Object { $null -ne $_ -and $_ -isnot [string] })
    $manual = 0
    foreach ($item in $items) { if ($item.PSObject.Properties['ManualCount']) { $manual += [int]$item.ManualCount } }
    $state = if ($problems.Count) { 'failed' } elseif ($Damaged) { 'damaged' } elseif ($StillOpen) { 'open' } elseif (!$items.Count) { 'unconfirmed' } elseif ($manual -gt 0) { 'manual' } else { 'done' }
    [pscustomobject]@{State = $state; Problems = $problems; ManualCount = $manual}
}

function Get-RvVerdictLine($Verdict) {
    # AUDIT: A02 - the closing line of an undo in the console language, one per verdict state.
    $list = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'WinTunePro\state\debloat-appx-manual.json'
    switch ([string]$Verdict.State) {
        'done' { return [pscustomobject]@{Color = 'Green'; Text = (Get-RvText 'Gotowe: zmiana jest cofnięta.' 'Done: the change is undone.')} }
        'manual' { return [pscustomobject]@{Color = 'Yellow'; Text = ((Get-RvText 'Zmiana jest cofnięta, ale aplikacje Appx trzeba zainstalować ręcznie ze Sklepu Microsoft. Liczba aplikacji: {0}. Lista: {1}' 'The change is undone, but Appx apps must be reinstalled by hand from Microsoft Store. Number of apps: {0}. List: {1}') -f [int]$Verdict.ManualCount, $list)} }
        'failed' { return [pscustomobject]@{Color = 'Red'; Text = (Get-RvText 'Nie wszystko udało się cofnąć. Zmiana zostaje na liście: spróbuj ponownie albo użyj Przywracania systemu (S).' 'Not everything could be undone. The change stays on the list: try again or use System Restore (S).')} }
        'damaged' { return [pscustomobject]@{Color = 'Red'; Text = (Get-RvText 'Zapis tej zmiany w historii jest uszkodzony, więc wyniku nie da się potwierdzić. Zapisz plan (P) albo użyj Przywracania systemu (S).' 'The History record of this change is damaged, so the result cannot be confirmed. Save the plan (P) or use System Restore (S).')} }
        'unconfirmed' { return [pscustomobject]@{Color = 'Yellow'; Text = (Get-RvText 'Brak potwierdzenia wyniku: polecenie nie zwróciło stanu. Zmiany nie ma już na liście otwartych; sprawdź ją w oknie albo zapisz plan (P).' 'No confirmation of the result: the command returned no state. The change is no longer listed as open; check it in the window or save the plan (P).')} }
        default { return [pscustomobject]@{Color = 'Yellow'; Text = (Get-RvText 'Zmiana nadal jest otwarta: nie wszystko zostało cofnięte. Sprawdź szczegóły powyżej.' 'The change is still open: not everything was undone. Check the details above.')} }
    }
}

$open = @(Get-RvOpen)
if ($PlanOnly) { Write-Host (Write-RvPlan $open); exit 0 }
while ($true) {
    Write-Host ''
    Write-Host (Get-RvText 'WinTunePro 20 — awaryjne odzyskiwanie (bez głównego okna)' 'WinTunePro 20 — emergency recovery (without the main window)') -ForegroundColor Cyan
    if (!$open.Count) { Write-Host (Get-RvText 'Brak otwartych zmian do cofnięcia.' 'No open changes to undo.') }
    $i = 0
    foreach ($event in $open) {
        $i++
        Write-Host ('  {0}. {1} • {2} • {3}' -f $i, (Format-RvDate $event.At), (Get-RvKindText ([string]$event.Kind)), [string]$event.Title)
    }
    Write-Host (Get-RvText '  P. Zapisz plan odzyskiwania na Pulpicie   S. Przywracanie systemu (rstrui.exe)   Q. Zakończ' '  P. Save the recovery plan to the Desktop   S. System Restore (rstrui.exe)   Q. Quit')
    $answer = ([string](Read-Host (Get-RvText 'Wybór' 'Choice'))).Trim()
    if ($answer -in @('q', 'Q', '')) { break }
    if ($answer -in @('p', 'P')) { Write-Host ((Get-RvText 'Zapisano: ' 'Saved: ') + (Write-RvPlan $open)) -ForegroundColor Green; continue }
    if ($answer -in @('s', 'S')) { Start-Process -FilePath (Join-Path ([Environment]::SystemDirectory) 'rstrui.exe'); continue }
    $number = 0
    if (![int]::TryParse($answer, [ref]$number) -or $number -lt 1 -or $number -gt $open.Count) { Write-Host (Get-RvText 'Nie ma takiego numeru.' 'There is no such number.') -ForegroundColor Yellow; continue }
    $event = $open[$number - 1]
    if ($event.Title -eq 'Debloat (.bak)' -and (Read-Host (Get-RvText 'Wpisz BAK, aby użyć kopii. Enter anuluje' 'Type BAK to use the backup. Enter cancels')) -cne 'BAK') { continue }
    $word = Get-RvText 'TAK' 'YES'
    $typed = [string](Read-Host ((Get-RvText 'Cofnąć „{0}”? Wpisz {1}' 'Undo "{0}"? Type {1}') -f [string]$event.Title, $word))
    if ($typed.Trim() -cne $word) { Write-Host (Get-RvText 'Anulowano.' 'Cancelled.'); continue }
    try {
        Write-Host (Get-RvText 'Trwa… Windows może poprosić o zgodę administratora.' 'Working… Windows may ask for administrator approval.')
        $key = Get-RvKey $event
        $damagedBefore = @(Get-RcHistory | Where-Object { [string]$_.State -eq 'damaged' -and [string]$_.Kind -eq [string]$event.Kind }).Count
        $result = Invoke-RvUndo $event
        $text = Format-RvResult $result
        if ($text) { Write-Host $text }
        $history = @(Get-RcHistory)
        $stillOpen = @($history | Where-Object { $_.Undo -and (Get-RvKey $_) -eq $key }).Count -gt 0
        $damaged = @($history | Where-Object { [string]$_.State -eq 'damaged' -and [string]$_.Kind -eq [string]$event.Kind }).Count -gt $damagedBefore
        $verdict = Get-RvVerdict $result $stillOpen $damaged
        foreach ($problem in $verdict.Problems) { Write-Host ('  ! ' + $problem) -ForegroundColor Red }
        $line = Get-RvVerdictLine $verdict
        Write-Host $line.Text -ForegroundColor $line.Color
    } catch {
        Write-Host (Get-RvMessage $_.Exception.Message) -ForegroundColor Red
    }
    $open = @(Get-RvOpen)
}
exit 0
