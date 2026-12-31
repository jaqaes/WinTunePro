# Part of v20\classic: evidence for the Debloat journal (U16-TX). Loaded by Classic.ps1 after DebloatJournal.ps1.

function ConvertTo-DebloatEvidenceText {
    # AUDIT: U16-TX - one comparable text for a journal value: absent, number, text or bytes. A byte
    # array read from the registry and the same bytes reloaded from JSON give the same text.
    param($Value)
    if ($null -eq $Value) { return '(absent)' }
    if ($Value -is [byte[]]) { return ('hex:' + [BitConverter]::ToString($Value).Replace('-','')) }
    if ($Value -is [string]) { return $Value }
    if ($Value -is [array] -or $Value -is [Collections.IList]) {
        $items = @($Value)
        $bytes = $items.Count -gt 0
        foreach ($item in $items) {
            if (-not ($item -is [int] -or $item -is [long] -or $item -is [byte] -or $item -is [int16]) -or [long]$item -lt 0 -or [long]$item -gt 255) { $bytes = $false; break }
        }
        if ($bytes) { return ('hex:' + (($items | ForEach-Object { ([int]$_).ToString('X2') }) -join '')) }
        return (($items | ForEach-Object { [string]$_ }) -join ',')
    }
    return [string]$Value
}

function Read-DebloatEntryActual {
    # AUDIT: U16-TX - the state of one journal entry as Windows shows it now. Read only.
    param([string]$Kind, $Entry, $Services, $Cache)
    switch ($Kind) {
        'ServiceStartup' {
            $row = $Services[[string]$Entry.Name]
            if ($null -eq $row) { return $null }
            if ([string]$row.StartMode -eq 'Auto') { return 'Automatic' }
            return [string]$row.StartMode
        }
        'StoppedServices' {
            $row = $Services[[string]$Entry.Name]
            if ($null -eq $row) { return $null }
            return [string]$row.State
        }
        'DisabledTasks' {
            # AUDIT: RC2-04 - one post-operation snapshot for the whole task journal.
            if (!$Cache.ContainsKey('TasksByPath')) {
                $Cache.TasksByPath=@{}
                try {
                    foreach ($row in Get-ScheduledTask -ErrorAction Stop) {
                        $Cache.TasksByPath[[string]$row.TaskPath+[string]$row.TaskName]=$row
                    }
                } catch { $Cache.TasksByPath=@{} }
            }
            $current=$Cache.TasksByPath[[string]$Entry.TaskPath+[string]$Entry.TaskName]
            if ($current) { if (Test-WtpTaskDisabled $current) { return "Disabled" }; return "Enabled" }
            $task = Get-ScheduledTask -TaskPath ([string]$Entry.TaskPath) -TaskName ([string]$Entry.TaskName) -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($null -eq $task) { return $null }
            if (Test-WtpTaskDisabled $task) { return "Disabled" }; return "Enabled"
        }
        'Registry' {
            $info = Get-DebloatRegistryValueInfo -Path ([string]$Entry.Path) -Name ([string]$Entry.Name)
            if ($info.Exists) { return $info.OldValue }
            return $null
        }
        'RunEntries' {
            if (-not (Test-Path -LiteralPath ([string]$Entry.Key))) { return $null }
            return (Get-Item -LiteralPath ([string]$Entry.Key) -ErrorAction Stop).GetValue([string]$Entry.Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        }
        'StartupFiles' {
            $original = [IO.File]::Exists((Join-Path ([string]$Entry.OriginalDirectory) ([string]$Entry.FileName)))
            $backup = [IO.File]::Exists([string]$Entry.BackupPath)
            return ('original=' + $(if ($original) { 'yes' } else { 'no' }) + ';backup=' + $(if ($backup) { 'yes' } else { 'no' }))
        }
        'RemovedAppx' {
            if ([string](Get-PropSafe $Entry 'Scope' '') -eq 'Provisioned') {
                if (-not $Cache.Contains('Provisioned')) { $Cache['Provisioned'] = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | ForEach-Object { [string]$_.PackageName }) }
                return $(if ([string]$Entry.ProvisionedPackageName -in @($Cache['Provisioned'])) { 'present' } else { 'absent' })
            }
            $full = [string]$Entry.PackageFullName
            return $(if (@(Get-AppxPackage -Name ([string]$Entry.Name) -ErrorAction Stop | Where-Object { [string]$_.PackageFullName -eq $full }).Count) { 'present' } else { 'absent' })
        }
    }
    throw ('unknown journal kind ' + $Kind)
}

function Get-DebloatEntryGoal {
    # AUDIT: U16-TX - state before and expected state of one entry, from what the journal saved.
    # Returns $null when an older entry does not hold enough to judge it.
    param([string]$Kind, $Entry)
    switch ($Kind) {
        'ServiceStartup' {
            $expected = [string](Get-PropSafe $Entry 'Expected' '')
            if (-not $expected) { return $null }
            return [pscustomobject]@{ Before = [string]$Entry.StartupType; Expected = $expected }
        }
        'StoppedServices' { return [pscustomobject]@{ Before = [string](Get-PropSafe $Entry 'OldState' 'Running'); Expected = 'Stopped' } }
        'DisabledTasks' { return [pscustomobject]@{ Before = 'enabled'; Expected = 'Disabled' } }
        'Registry' {
            if (-not $Entry.PSObject.Properties['NewValue']) { return $null }
            $old = $Entry.PSObject.Properties['OldValue']
            $before = $null
            if ([bool](Get-PropSafe $Entry 'Exists' $false) -and $null -ne $old) { $before = $old.Value }
            return [pscustomobject]@{ Before = $before; Expected = $Entry.NewValue }
        }
        'RunEntries' { return [pscustomobject]@{ Before = (Get-PropSafe $Entry 'Value' $null); Expected = $null } }
        'StartupFiles' { return [pscustomobject]@{ Before = 'original=yes;backup=no'; Expected = 'original=no;backup=yes' } }
        'RemovedAppx' { return [pscustomobject]@{ Before = 'present'; Expected = 'absent' } }
    }
    return $null
}

function Complete-DebloatEvidence {
    # AUDIT: U16-TX - after a Debloat run, finished or interrupted, every open journal entry gets the
    # shared evidence record (state before, expected, read now, verdict), like profiles, power and
    # classic registry. Reads only: a difference is reported, never changed here.
    if ($DryRun) { return $null }
    $state = Get-DebloatRestoreState
    $counts = [ordered]@{ Verified = 0; Mismatch = 0; Unreadable = 0 }
    $services = @{}
    $serviceError = ''
    try {
        foreach ($row in @(Get-CimInstance -OperationTimeoutSec 30 Win32_Service -ErrorAction Stop)) { $services[[string]$row.Name] = $row }
    } catch { $serviceError = $_.Exception.Message }
    $cache = @{}
    foreach ($kind in @('ServiceStartup','StoppedServices','DisabledTasks','Registry','RunEntries','StartupFiles','RemovedAppx')) {
        if (-not $state.PSObject.Properties[$kind]) { continue }
        foreach ($entry in @($state.$kind)) {
            if ($null -eq $entry -or $entry -is [string] -or -not (Test-DebloatEntryOpen $entry)) { continue }
            $goal = Get-DebloatEntryGoal -Kind $kind -Entry $entry
            if ($null -eq $goal) { continue }
            $actual = $null
            $failure = ''
            $verdict = 'unreadable'
            try {
                if ($kind -in @('ServiceStartup','StoppedServices') -and $serviceError) { throw $serviceError }
                $actual = Read-DebloatEntryActual -Kind $kind -Entry $entry -Services $services -Cache $cache
                $verdict = if ((ConvertTo-DebloatEvidenceText $actual) -ceq (ConvertTo-DebloatEvidenceText $goal.Expected)) { 'verified' } else { 'mismatch' }
            } catch { $failure = $_.Exception.Message }
            Set-WtpEvidence $entry $goal.Before $goal.Expected $actual $verdict $failure
            switch ($verdict) { 'verified' { $counts.Verified++ } 'mismatch' { $counts.Mismatch++ } default { $counts.Unreadable++ } }
        }
    }
    Save-DebloatRestoreState
    return [pscustomobject]$counts
}

function Invoke-DebloatEvidenceStep {
    # AUDIT: RC3-23 (P1-05, section 6 item 05) - every operation that writes the Debloat journal ends
    # with the same check: Debloat, Appx removal, OEM services, Fast Startup and the catalog re-apply.
    # A check or save that fails is returned as Failed, so the user sees it, not only the log.
    try { return (Complete-DebloatEvidence) }
    catch {
        $message = $_.Exception.Message
        Write-Log ('Debloat evidence failed: ' + $message) -Level 'ERROR'
        return [pscustomobject]@{ Verified = 0; Mismatch = 0; Unreadable = 0; Failed = $true; Error = $message }
    }
}

function Write-DebloatEvidenceSummary {
    # AUDIT: RC3-23 (P1-05, section 6 item 05) - one summary line of the journal check for each of these
    # operations; yellow when something differs, could not be read, or the check itself failed.
    param($Evidence)
    if ($null -eq $Evidence) { return }
    if ([bool](Get-PropSafe $Evidence 'Failed' $false)) {
        Write-Host (UI 'Nie udało się sprawdzić albo zapisać wyniku zmian w dzienniku Debloat. Wynik nie jest w pełni potwierdzony; szczegóły są w dzienniku programu.' 'The Debloat journal check could not be completed or saved. The result is not fully confirmed; details are in the program log.') -ForegroundColor Yellow
        return
    }
    $e = $Evidence
    Write-Host (UI ("Sprawdzenie dziennika: zgodne {0}, inne niż oczekiwano {1}, bez odczytu {2}." -f $e.Verified,$e.Mismatch,$e.Unreadable) ("Journal check: as expected {0}, different {1}, unreadable {2}." -f $e.Verified,$e.Mismatch,$e.Unreadable)) -ForegroundColor $(if ($e.Mismatch -or $e.Unreadable) { 'Yellow' } else { 'Green' })
}

function Test-WtpTaskDisabled($Task) {
    if (!$Task) { throw 'task_state_unknown' }
    if ($Task.PSObject.Properties['Settings'] -and $Task.Settings -and
        $Task.Settings.PSObject.Properties['Enabled'] -and $Task.Settings.Enabled -is [bool]) {
        return (-not $Task.Settings.Enabled)
    }
    if ([string]$Task.State -eq 'Disabled') { return $true }
    if ([string]$Task.State -eq 'Ready') { return $false }
    throw 'task_state_unknown'
}

function Get-WtpTaskPrograms($Task) {
    foreach ($action in @($Task.Actions)) {
        if ($action -and $action.PSObject.Properties['Execute']) { [string]$action.Execute }
    }
}

