
function Use-Wtp20Mutation([scriptblock]$Action) {
    Use-Wtp20PowerLock @{Lock='Global\WinTunePro20.Mutation'} $Action
}

function Get-Wtp20ArgumentValue($Argument,[string]$Name) {
    # A hashtable when the window already runs as administrator, a JSON object after UAC.
    if ($null -eq $Argument) { return $null }
    if ($Argument -is [Collections.IDictionary]) { if ($Argument.Contains($Name)) { return $Argument[$Name] }; return $null }
    $property=$Argument.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $null
}

function Test-Wtp20NeedsRestorePoint {
    # AUDIT: P1-09 - operations whose executor makes a restore point first (v19 bridge and core.ps1).
    param([string]$Operation,$Argument)
    switch ($Operation) {
        { $_ -in @('appx-remove','oem-apply','debloat-reapply','power-reset','renovation') } { return $true }
        'debloat' { return ([string](Get-Wtp20ArgumentValue $Argument 'Tier') -ne 'standard' -or [bool](Get-Wtp20ArgumentValue $Argument 'Persist')) }
        'hardening' { return ([string](Get-Wtp20ArgumentValue $Argument 'Tier') -in @('Recommended','Strict')) }
    }
    return $false
}

function Test-Wtp20PathChainSafe([string]$Path) {
    # True when no existing part of the path is a reparse point (junction or link).
    if (!$Path) { return $false }
    $probe=[IO.Path]::GetFullPath($Path)
    while ($probe -and !(Test-Path -LiteralPath $probe)) { $probe=[IO.Path]::GetDirectoryName($probe) }
    if (!$probe) { return $false }
    for ($item=Get-Item -LiteralPath $probe -Force; $item; $item=$(if ($item -is [IO.FileInfo]) { $item.Directory } else { $item.Parent })) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
    }
    return $true
}

function Assert-Wtp20ForeignAdminScope {
    # AUDIT: P0-09 Z-05 - another administrator approved UAC for a standard account. HKCU, the
    # Startup folder, Appx packages and the principal of a new scheduled task belong to that
    # administrator, so a change there would land in the wrong account. Machine-wide changes
    # (power, hardening, services, tasks, the default profile, history) run; the rest stops
    # before any change with one clear message.
    param([string]$Operation,$Argument)
    if (!(Test-Wtp20ForeignAdmin)) { return }
    $common=[Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
    $userScope=$false
    switch ($Operation) {
        { $_ -in @('appx-remove','automation-install','debloat-reapply') } { $userScope=$true }
        { $_ -in @('debloat','timed-debloat-apply') } {
            $commonStartup=([Environment]::GetFolderPath([Environment+SpecialFolder]::CommonStartup)).ToLowerInvariant()
            foreach ($key in @(Get-Wtp20ArgumentValue $Argument 'PlanItems')) {
                $text=([string]$key).ToLowerInvariant()
                if ($text.StartsWith('uwptask|') -or $text -match '^(run|reg)\|(hkcu:|registry::hkey_current_user)' -or
                    ($text.StartsWith('startup|') -and !($commonStartup -and $text.StartsWith('startup|'+$commonStartup)))) { $userScope=$true }
            }
        }
        'debloat-restore' {
            # A journal written by an administrator desk user may hold that user's HKCU entries.
            foreach ($journal in @((Join-Path $common 'WinTunePro\state\debloat-restore.json'),(Get-Wtp20DebloatJournalPath),(Join-Path $common 'WinTunePro\state\debloat-restore.json.bak'))) {
                if ($journal -and [IO.File]::Exists($journal) -and (Get-Content -LiteralPath $journal -Raw -Encoding UTF8) -match '(?i)HKCU:|HKEY_CURRENT_USER') { $userScope=$true }
            }
        }
        'renovation' {
            # AUDIT: A2-03 - the proxy switch is in HKCU and the icon cache in the profile of the account
            # that runs the repair.
            # AUDIT: RC3-05 (P0-05) - the Appx repair re-registers the packages of the account that runs
            # it (Get-AppxPackage without -AllUsers), so it is the same user scope.
            if (@(Get-Wtp20ArgumentValue $Argument 'Selection') | Where-Object { [string]$_ -in @('PROXY','CACHE','APPX') }) { $userScope=$true }
        }
        'classic-rollback' {
            $id=[string](Get-Wtp20ArgumentValue $Argument 'Id')
            $manifest=if ($id -match '^[A-Za-z0-9_.-]+$') { Join-Path $common ("WinTunePro-State-v18\Legacy\$id\manifest.json") } else { '' }
            if ($manifest -and [IO.File]::Exists($manifest) -and (Get-Content -LiteralPath $manifest -Raw -Encoding UTF8) -match '(?i)HKCU:|HKEY_CURRENT_USER') { $userScope=$true }
        }
        'power-manage' {
            $data=Get-Wtp20ArgumentValue $Argument 'Data'
            if ([string](Get-Wtp20ArgumentValue $Argument 'Operation') -in @('export-all','export-one') -and
                !(Test-Wtp20PathChainSafe ([string](Get-Wtp20ArgumentValue $data 'Path')))) { throw 'reparse_path' }
        }
    }
    if ($userScope) { throw 'foreign_admin_user_scope' }
}

function Test-Wtp20UndoOperation {
    # AUDIT: NF-07 - taking a change back (and removing WinTunePro's own task) stays possible on a
    # domain computer; everything else that changes the system stops there.
    param([string]$Operation,$Argument)
    if ($Operation -in @('rollback','classic-rollback','debloat-restore','default-restore','automation-remove','timed-debloat-undo','legacy-autostart-undo')) { return $true }
    if ($Operation -eq 'power-transition') { return ([string](Get-Wtp20ArgumentValue $Argument 'Operation') -in @('undo','keep')) }
    return $false
}

function Invoke-Wtp20GuardedLocal {
    param([string]$Operation,$Argument,[switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20ForeignAdminScope -Operation $Operation -Argument $Argument
    if ($Operation -eq 'sessions') {
        Import-Wtp20Component Engine.V18
        [pscustomobject]@{Items=@(Get-Wtp18RecoverySessions -ProjectRoot $script:projectRoot | Where-Object {
            !$_.PreviewOnly -and $_.JournalPath
        })}
        return
    }
    if ($Operation -eq 'session') {
        Import-Wtp20Component Engine.V18
        $session=Get-Wtp18RecoverySession -ProjectRoot $script:projectRoot -SessionId $Argument.Id
        # AUDIT: A01 - the same rule as the engine: a read error before the first write is no change to undo.
        [pscustomobject]@{Items=@($session.Journal.Entries | Where-Object { Test-Wtp18EntryRollbackable -Entry $_ })
            Report=(Join-Path $session.Path 'report.html')}
        return
    }
    if ($Operation -eq 'power-manage') {
        return Invoke-Wtp20PowerManage -Operation $Argument.Operation -Argument $Argument.Data -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    }
    if ($Operation -eq 'classic-sessions') {
        $legacy=$script:classicEntry
        return [pscustomobject]@{Classic=$true;Items=@(& $legacy -Wtp20Operation 'classic-sessions' -Language $Argument.Language -NonInteractive)}
    }
    if ($Operation -eq 'renovation-diagnose') {
        # AUDIT: A2-03 - a read: the Renovation diagnosis needs administrator rights (DISM, WMI, Defender).
        $legacy=$script:classicEntry
        $language=if ([string](Get-Wtp20ArgumentValue $Argument 'Language') -eq 'en') { 'en' } else { 'pl' }
        $text=@(& $legacy -Wtp20Operation 'renovation-diagnose' -Language $language -NonInteractive 6>$null) | ForEach-Object { [string]$_ } | Where-Object { $_.StartsWith('{') } | Select-Object -Last 1
        if (!$text) { throw 'operation_no_result' }
        return ($text | ConvertFrom-Json)
    }
    if ($Operation -eq 'boot-read') {
        # AUDIT: P1-11b D-08 - a read only: the boot performance log, which only administrators may open.
        return Get-Wtp20BootReport
    }
    if ($Operation -eq 'repair') {
        # AUDIT: P1-10 - DISM and SFC need an administrator, so the repair page goes through the same
        # UAC bridge as every other change. The repair keeps its own machine lock and PID record
        # (Invoke-Wtp20Repair); it does not hold the global change lock, which would block every
        # other change for up to an hour while DISM runs.
        return Invoke-Wtp20Repair -Action ([string](Get-Wtp20ArgumentValue $Argument 'Action')) -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    }
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain:(Test-Wtp20UndoOperation -Operation $Operation -Argument $Argument)
    Use-Wtp20Mutation {
        if ($Operation -in @('debloat','debloat-restore','debloat-reapply','oem-apply') -and
            @(Get-Wtp20TimedDebloatHistory | Where-Object State -ne 'restored').Count) { throw 'timed_debloat_already_open' }
        switch ($Operation) {
            'timed-debloat-apply' {
                Format-Wtp20TimedDebloatResult (Start-Wtp20TimedDebloat $Argument)
            }
            'timed-debloat-undo' {
                Format-Wtp20TimedDebloatResult (Restore-Wtp20TimedDebloat ([string]$Argument.Id))
            }
            'power-preset' {
                New-Wtp20PowerPreset -Goal $Argument -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent
            }
            'power-transition' {
                switch ($Argument.Operation) {
                    'apply' { Invoke-Wtp20PowerPlan -Plan $Argument.Data -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent }
                    'undo' { Undo-Wtp20PowerTransaction -Id $Argument.Data -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent }
                    'keep' { Complete-Wtp20PowerTransaction -Id $Argument.Data.Id -ExpectedActive $Argument.Data.Guid -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent }
                    default { throw 'unknown_power_operation' }
                }
            }
            'apply' {
                try {
                    Invoke-Wtp20ProfileApply -Profile $Argument.Review.Profile -Review $Argument.Review -SelectedId @($Argument.SelectedId) -PlanHash ([string]$Argument.PlanHash) -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent
                } catch {
                    # AUDIT: P0-09 - the v18 engine stops HKCU items before any change when the elevated
                    # account does not own the desktop; under another administrator that is the expected case.
                    if ((Test-Wtp20ForeignAdmin) -and $_.Exception.Message -like 'Guarded Apply blocked*') { throw 'foreign_admin_user_scope' }
                    throw
                }
            }
            { $_ -in @('debloat','debloat-restore','privacy','hardening','classic-rollback','power-reset','automation-install','automation-remove','appx-remove','oem-apply','default-apply','default-restore','debloat-reapply','fast-startup','renovation') } {
                if ($Operation -eq 'hardening' -and [string]$Argument.Tier -in @('Recommended','Strict')) {
                    # AUDIT: P0-04 D-09 - the executor refuses a plan other than the one the user approved.
                    $known=@(Get-Wtp20ArgumentValue $Argument 'Known')
                    if ([string]$Argument.PlanHash -cne (Get-Wtp20HardeningPlanHash -Tier ([string]$Argument.Tier) -Known $known)) { throw 'hardening_plan_changed' }
                    $expected=@{}
                    foreach ($entry in $known) {
                        if ($entry) { $expected[[string]$entry.Id]=$entry }
                    }
                    foreach ($item in @(Get-Wtp20HardeningCatalog -Tier ([string]$Argument.Tier))) {
                        $observed=Get-Wtp20HardeningItemState $item
                        $before=$expected[$item.Id]
                        # AUDIT: D-09 - validate every observed value again after elevation.
                        if ($before.State -ne 'no-access' -and ($before.State -ne $observed.State -or [string]$before.Value -cne [string]$observed.Value)) { throw 'hardening_plan_changed' }
                        # AUDIT: Z-06 - a differing machine policy is left to the administrator.
                        if ($item.Kind -eq 'registry' -and $item.Path -like 'HKLM:\SOFTWARE\Policies\*' -and
                            $observed.State -in @('current','no-access')) { throw 'machine_policy_present' }
                    }
                }
                if ($Operation -in (Get-Wtp20SelectionOperations)) {
                    # AUDIT: D-09 - the executor reads the chosen items again and refuses another plan.
                    Assert-Wtp20SelectionPlan -Operation $Operation -Argument $Argument
                }
                if ($Operation -eq 'renovation' -and @(Get-Wtp20ArgumentValue $Argument 'Selection' | Where-Object { [string]$_ -eq 'CBS' }).Count) {
                    # AUDIT: RC3-10 (P1-10) - DISM from Renovation needs the same conditions as the Repair page.
                    $null = Assert-Wtp20ServicingPreconditions -PowerLab:$PowerLab
                }
                $legacy=$script:classicEntry
                $manualBefore=if ($Operation -eq 'debloat-restore') { Get-Wtp20DebloatManualCount } else { 0 }
                $options=@{Wtp20Operation=$Operation;Wtp20Argument=$Argument;Language=$Argument.Language;NonInteractive=$true}
                if ($Operation -eq 'power-reset') {
                    if ($Argument.Confirmation -cne 'RESET POWER SCHEMES V18') { throw 'consent_required' }
                    $options.ExecutionPath='Advanced'
                    $options.Silent=$true
                    $options.ForceRiskyInSilent=$true
                }
                if ($Operation -eq 'classic-rollback') { $options.RollbackModules=@($Argument.Modules) }
                # AUDIT: RC4-01 - the classic engine reports its steps into the owner's exchange folder and reads
                # the window's stop request there (shared\Progress.ps1); only for this one change.
                $progressDir=Get-Wtp20StatePath 'elevation'
                try { if (![IO.Directory]::Exists($progressDir)) { [void][IO.Directory]::CreateDirectory($progressDir) } } catch { $null=$_ }
                [Environment]::SetEnvironmentVariable('WTP20_PROGRESS_DIR',$progressDir,'Process')
                [Environment]::SetEnvironmentVariable('WTP20_PROGRESS_SINCE',[string][DateTime]::UtcNow.Ticks,'Process')
                try {
                    $log=@(& $legacy @options 6>&1 |
                        ForEach-Object { $_.ToString() })
                } catch {
                    # AUDIT: P1-09 - the classic engine stops with a console text that names a command-line
                    # switch; the window gets its own code and message instead.
                    if ($_.Exception.Message -like 'Punkt przywracania nie zostal utworzony*' -or $_.Exception.Message -like 'The restore point was not created*') { throw 'debloat_restore_point_required' }
                    throw
                } finally {
                    foreach ($name in @('WTP20_PROGRESS_DIR','WTP20_PROGRESS_SINCE')) { [Environment]::SetEnvironmentVariable($name,$null,'Process') }
                    Get-ChildItem -LiteralPath $progressDir -Filter ('wtp-'+$PID+'-*.progress.json') -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
                }
                $betaOpen=$false
                if ($Operation -eq 'debloat-restore') {
                    $beta=Get-Wtp20DebloatJournalPath
                    if ([IO.File]::Exists($beta) -and (Get-Content -LiteralPath $beta -Raw -Encoding UTF8 | ConvertFrom-Json).Open) {
                        $restored=Invoke-Wtp20DebloatRestore -HostConsent -Consent
                        $log+=if ($Argument.Language -eq 'pl') { $restored.LinesPl } else { $restored.LinesEn }
                        $betaOpen=[bool](Get-Content -LiteralPath $beta -Raw -Encoding UTF8 | ConvertFrom-Json).Open
                    }
                }
                if (!$log.Count) { throw 'operation_no_result' }
                $suite=New-Wtp20Suite $log $log
                if ($Operation -in @('debloat-restore','classic-rollback')) {
                    # AUDIT: A02 - an undo names its outcome: Status done, manual (Appx apps listed in this run for a
                    # reinstall by hand, ManualCount) or partial (a service of the v20 Debloat journal did not start, or
                    # the manual list became unreadable). The classic engine itself throws when its undo is incomplete.
                    $manual=if ($Operation -eq 'debloat-restore') { Get-Wtp20DebloatManualCount } else { 0 }
                    $added=if ($manual -lt 0) { if ($manualBefore -lt 0) { 0 } else { -1 } } elseif ($manualBefore -lt 0) { $manual } else { [Math]::Max(0,$manual-$manualBefore) }
                    $status=if ($betaOpen -or $added -lt 0) { 'partial' } elseif ($added -gt 0) { 'manual' } else { 'done' }
                    $suite | Add-Member -NotePropertyName Status -NotePropertyValue $status
                    $suite | Add-Member -NotePropertyName ManualCount -NotePropertyValue ([Math]::Max(0,$added))
                }
                $suite
            }
            'legacy-autostart' {
                # AUDIT: RC4-03 - leftovers of WinTunePro 19 in autostart: same plan check, a copy first.
                Assert-Wtp20SelectionPlan -Operation $Operation -Argument $Argument
                Invoke-Wtp20LegacyAutostartRepair -Argument $Argument
            }
            # AUDIT: A04 - RestoreUncertain is the user's answer to the question about uncertain entries of an older record.
            'legacy-autostart-undo' { Undo-Wtp20LegacyAutostart -Id ([string](Get-Wtp20ArgumentValue $Argument 'Id')) -RestoreUncertain:([bool](Get-Wtp20ArgumentValue $Argument 'RestoreUncertain')) }
            'rollback' {
                Import-Wtp20Component Engine.V18
                try {
                    Invoke-Wtp18Rollback -ProjectRoot $script:projectRoot -SessionId $Argument.Id -ActionId $Argument.ActionId -Execute
                } catch {
                    # AUDIT: P0-09 - same rule for undo: HKCU values return only in the owner's own account.
                    if ((Test-Wtp20ForeignAdmin) -and $_.Exception.Message -like 'HKCU rollback blocked*') { throw 'foreign_admin_user_scope' }
                    throw
                }
            }
            default { throw 'unknown_guarded_operation' }
        }
    }
}

function Get-Wtp20DebloatManualCount {
    # AUDIT: A02 - rows in the list of Appx apps to reinstall by hand (debloat-appx-manual.json): 0 without the
    # list, -1 when it cannot be read. Restore Debloat compares the count before and after its own run.
    param([string]$Path=(Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'WinTunePro\state\debloat-appx-manual.json'))
    if (![IO.File]::Exists($Path)) { return 0 }
    try { return @(Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ } | Where-Object { $null -ne $_ }).Count }
    catch { return -1 }
}

function Invoke-Wtp20HistoryReadLocal {
    # AUDIT: P0-06 D-08 - histories are read without UAC, from the machine and own profile.
    param([string]$Operation,$Argument)
    if ($Operation -eq 'classic-sessions') {
        return (Invoke-Wtp20GuardedLocal -Operation $Operation -Argument $Argument)
    }
    Import-Wtp20Component Engine.V18
    $roots=[ordered]@{
        ProgramData=(Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'WinTunePro\runs\v18')
        LocalAppData=(Join-Path (Get-Wtp20OwnerLocalAppData) 'WinTunePro\runs\v18')
    }
    if ($Operation -eq 'session') {
        $id=[string]$Argument.Id
        if ($id -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$') { throw 'invalid_session_id' }
        $source=[string](Get-Wtp20ArgumentValue $Argument 'Source')
        if ($source -in @('ProgramData','LocalAppData')) { $paths=@($roots[$source]) } else { $paths=@($roots.Values) }
        foreach ($root in $paths) {
            if (!(Test-Path -LiteralPath (Join-Path $root $id) -PathType Container)) { continue }
            $session=Get-Wtp18RecoverySession -ProjectRoot $script:projectRoot -SessionId $id -ReadRoot $root
            [pscustomobject]@{Items=@($session.Journal.Entries | Where-Object { Test-Wtp18EntryRollbackable -Entry $_ });Report=(Join-Path $session.Path 'report.html')}
            return
        }
        throw 'recovery_session_unavailable'
    }
    $sessions=@(foreach ($entry in $roots.GetEnumerator()) {
        try {
            Get-Wtp18RecoverySessions -ProjectRoot $script:projectRoot -ReadRoot $entry.Value | Where-Object {
                $_.HasJournal -and ($_.Damaged -or !$_.PreviewOnly)
            } | Select-Object *,@{Name='Source';Expression={$entry.Key}}
        } catch { continue }
    })
    [pscustomobject]@{Items=@($sessions | Sort-Object CreatedSort -Descending)}
}

function Get-Wtp20ElevatedTimeLimit {
    # AUDIT: P0-10 Z-13 - seconds the window waits for one administrator process. A restore point
    # alone can take several minutes, so changes get generous limits; reads get short ones.
    param([string]$Operation,$Argument)
    switch ($Operation) {
        { $_ -in @('sessions','session','classic-sessions','boot-read') } { return 120 }
        # AUDIT: A2-03 - the diagnosis, and the repairs with two DISM runs of up to 30 min each.
        'renovation-diagnose' { return 900 }
        'renovation' { return 4500 }
        'fast-startup' { return 300 }
        # AUDIT: P1-10 Z-13 - the tool limits in Invoke-Wtp20Repair (10 min check, 30 min repair) plus a margin.
        'repair' { if ([string](Get-Wtp20ArgumentValue $Argument 'Action') -eq 'image-check') { return 900 }; return 2100 }
        { $_ -in @('power-preset','power-transition','power-manage','automation-install','automation-remove','legacy-autostart','legacy-autostart-undo') } { return 300 }
        { $_ -in @('power-reset','privacy','default-apply','default-restore') } { return 600 }
        { $_ -in @('hardening','oem-apply','debloat-restore') } { return 900 }
        { $_ -in @('debloat','debloat-reapply','appx-remove','rollback','classic-rollback') } { return 1200 }
        default { return 1800 }
    }
}

function Invoke-Wtp20GuardedOperation {
    param([ValidateSet('apply','sessions','session','rollback','debloat','debloat-restore','privacy','hardening','classic-sessions','classic-rollback','power-reset','automation-install','automation-remove','appx-remove','oem-apply','default-apply','default-restore','debloat-reapply','power-manage','power-preset','power-transition','repair','boot-read','timed-debloat-apply','timed-debloat-undo','fast-startup','renovation-diagnose','renovation','legacy-autostart','legacy-autostart-undo')][string]$Operation,$Argument,
        [switch]$PowerLab,[switch]$HostConsent,[switch]$Consent,[switch]$Local,[string]$VerifiedOwner='')
    $export=$Operation -eq 'power-manage' -and $Argument.Operation -in @('export-all','export-one')
    # AUDIT: NF-07 - on a domain computer a change stops here, before UAC; undo is still allowed.
    $undo=(Test-Wtp20UndoOperation -Operation $Operation -Argument $Argument) -or ($Operation -eq 'repair' -and [string](Get-Wtp20ArgumentValue $Argument 'Action') -eq 'image-check')
    if (!$export -and $Operation -notin @('sessions','session','classic-sessions','boot-read','renovation-diagnose')) { Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain:$undo }
    # AUDIT: P1-09 - with System Restore off by policy no restore point can be made, so a change that
    # needs one stops here, before UAC, with the reason.
    if ((Test-Wtp20NeedsRestorePoint -Operation $Operation -Argument $Argument) -and (Get-Wtp20RestorePointPolicy).DisableSR) { throw 'restore_point_policy' }
    if ($Operation -in @('sessions','session','classic-sessions')) {
        return (Invoke-Wtp20HistoryReadLocal -Operation $Operation -Argument $Argument)
    }
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=[Security.Principal.WindowsPrincipal]::new($identity)
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Import-Wtp20Component Games
        $context=Resolve-Wtp18InteractiveUserSid
        # AUDIT: U15-UAC - verify the interactive owner again for a credential prompt.
        $foreign=$Local -and (Test-Wtp20ForeignAdmin)
        if ($foreign -and (!$VerifiedOwner -or $VerifiedOwner -ne $env:WTP20_OWNER_SID -or $VerifiedOwner -eq $identity.User.Value)) { throw 'administrator_account_mismatch' }
        if ($foreign -or !$context.SameUser) {
            $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
            $owners=@(Get-CimInstance Win32_Process -Filter ("Name='explorer.exe' AND SessionId="+$session) -OperationTimeoutSec 5 -ErrorAction Stop |
                ForEach-Object {
                    $owner=Invoke-CimMethod -OperationTimeoutSec 30 -InputObject $_ -MethodName GetOwnerSid -ErrorAction Stop
                    if ($owner.ReturnValue -eq 0 -and $owner.Sid) { [string]$owner.Sid }
                } | Select-Object -Unique)
            # AUDIT: P0-09 - the window itself was started as another account ("Run as administrator"
            # with another account's password). That case stays refused, with the way out in the text.
            $expectedOwner=if ($foreign) { $VerifiedOwner } else { $identity.User.Value }
            if ($owners.Count -ne 1 -or $owners[0] -ne $expectedOwner) { throw 'administrator_window_other_account' }
        }
        return Invoke-Wtp20GuardedLocal -Operation $Operation -Argument $Argument -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    }
    if ($Local) { throw 'administrator_required' }
    # AUDIT: P0-10 - replies of workers that outlived their time limit are removed after a day.
    try {
        $exchange=Get-Wtp20StatePath 'elevation'
        if ([IO.Directory]::Exists($exchange)) {
            foreach ($old in @(Get-ChildItem -LiteralPath $exchange -File -Filter '*.json' -ErrorAction Stop | Where-Object { $_.LastWriteTimeUtc -lt [DateTime]::UtcNow.AddDays(-1) })) {
                Remove-Item -LiteralPath $old.FullName -Force -ErrorAction SilentlyContinue
            }
        }
    } catch { $null=$_ }
    $run=[guid]::NewGuid().ToString('N')
    $request=Get-Wtp20StatePath "elevation\$run.request.json"
    $reply=Get-Wtp20StatePath "elevation\$run.reply.json"
    if ($Operation -eq 'apply') {
        $review=$Argument.Review
        # AUDIT: F-05 - the approved digest and the values it covers travel to the elevated process.
        $Argument=@{SelectedId=$Argument.SelectedId;PlanHash=[string]$Argument.PlanHash;Review=@{
            Profile=$review.Profile;ReviewedAt=$review.ReviewedAt;Language=$review.Language;DnsMode=$review.DnsMode
            SearchIndexingMode=$review.SearchIndexingMode;PowerAtReview=$review.PowerAtReview
            ExtraActionId=@($review.ExtraActionId | Where-Object { $_ })
            Items=@($review.Items | Where-Object Id -in $Argument.SelectedId | Select-Object Id,Eligible,RequiresConsent,Key,Current,Target)
        }}
    }
    Write-Wtp20Json $request @{Operation=$Operation;Argument=$Argument;Lab=[bool]$PowerLab;Allowed=[bool]$HostConsent;Consent=[bool]$Consent}
    $hash=(Get-FileHash -LiteralPath $request -Algorithm SHA256).Hash
    $worker=Join-Path $PSScriptRoot 'Elevated.ps1'
    $exe=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $argsList=@('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $worker),'-Run',$run,'-Owner',$identity.User.Value,'-RequestHash',$hash)
    try {
        try {
            $process=Start-Process -FilePath $exe -ArgumentList $argsList -Verb RunAs -WindowStyle Hidden -PassThru -ErrorAction Stop
        } catch [ComponentModel.Win32Exception] {
            if ($_.Exception.NativeErrorCode -eq 1223) { throw 'elevation_cancelled' }
            throw
        }
        # AUDIT: P0-10 D-07 - no endless -Wait: short waits let the window stop this worker when it
        # closes, and a time limit per operation ends the wait for a hung administrator process.
        # A standard process has no right to end an elevated one, so it is left to finish; the
        # Global mutation lock keeps a second change from starting meanwhile.
        $deadline=[DateTime]::UtcNow.AddSeconds((Get-Wtp20ElevatedTimeLimit -Operation $Operation -Argument $Argument))
        while (!$process.WaitForExit(500)) {
            if ([DateTime]::UtcNow -ge $deadline) { throw 'elevated_timeout' }
        }
        if ($process.ExitCode -eq 73) { throw 'administrator_account_mismatch' }
        # AUDIT: P0-09 - 74: a link in the exchange folder; the administrator wrote nothing there.
        if ($process.ExitCode -eq 74) { throw 'elevation_exchange_unsafe' }
        if (![IO.File]::Exists($reply)) { throw ('elevated_worker_no_result: '+$process.ExitCode) }
        $response=Get-Content -LiteralPath $reply -Raw -Encoding UTF8 | ConvertFrom-Json
        if (!$response.Ok) { throw $response.Error }
        if ($process.ExitCode -ne 0) { throw 'elevated_worker_no_result' }
        return $response.Result
    } finally {
        foreach ($path in @($request,$reply)) { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) } }
    }
}
