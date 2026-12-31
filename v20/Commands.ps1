function Invoke-Wtp20Workflow {
    param(
        [Parameter(Mandatory=$true)]
        [ValidateSet('adaptive','diagnostics','repair-review','repair-run','tune-review','tune-run','tune-undo',
            'game-targets','game-status','game-start','game-stop','game-recovery',
            'game-profiles','game-profile-set','game-profile-remove','game-auto-start','game-auto-stop','frame-csv','frame-capture','frame-captures','frame-compare','link','bufferbloat','impact',
            'profile-review','profile-run','profile-undo','game-preset-review','game-preset-run','game-preset-history','game-preset-undo','technical-history','sample','timeline','compare')]
        [string]$Operation,
        $Argument,
        [switch]$PowerLab,
        [switch]$HostConsent,
        [switch]$Consent
    )
    switch ($Operation) {
        'adaptive' {
            Import-Wtp20Component Engine.V18
            $language=if ($Argument -in @('pl','en')) { [string]$Argument } else { 'en' }
            $result=Invoke-Wtp18AdaptiveAnalysis -ProjectRoot $script:projectRoot
            $notes=@($result.NoteObjects | ForEach-Object { Get-Wtp18ReasonText -Reason $_ -Language $language })
            # AUDIT: P1-07a - RollbackHealth is only the report path; the object with Status is RollbackHealthCheck.
            [pscustomobject]@{SuggestedProfile=$result.SuggestedProfile;Confidence=$result.Confidence;Notes=$notes
                Candidates=@($result.CandidateProfiles);Summary=$result.Summary;SessionId=$result.SessionId;Path=$result.Path
                Health=$result.RollbackHealthCheck;HealthReport=$result.RollbackHealth;Conflicts=$result.PolicyConflicts;Verdict=$result.PostOptimizeVerdict}
        }
        'diagnostics' { Get-Wtp20ExtendedAnalysis }
        'repair-review' { Get-Wtp20RepairReview }
        'repair-run' {
            # AUDIT: P1-10 - the window runs as a standard user, so DISM and SFC go through UAC.
            if ([string]$Argument -notin @('image-check','image-repair','files-repair')) { throw 'unknown_repair_action' }
            Invoke-Wtp20GuardedOperation -Operation 'repair' -Argument @{Action=[string]$Argument} -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
        }
        'tune-review' { New-Wtp20TunePlan -Goals @($Argument | Where-Object { $_ }) }
        'tune-run' { Invoke-Wtp20TunePlan -Plan $Argument -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent }
        'tune-undo' { Undo-Wtp20TuneAction -ReceiptId $Argument.Id -ActionId $Argument.ActionId -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent }
        'game-targets' {
            # AUDIT: P0-07 - two open journals no longer break the game list; the recovery bar resolves them.
            $session=try { Get-Wtp20GameSession } catch { $null }
            [pscustomobject]@{Targets=@(Get-Wtp20GameTargets -Language $(if ($Argument -in @('pl','en')) {$Argument} else {'pl'}));Session=$session}
        }
        'game-status' { Get-Wtp20GameSession }
        'game-start' {
            if ($Argument -and (($Argument -is [Collections.IDictionary] -and $Argument.Contains('Target')) -or $Argument.PSObject.Properties['Target'])) {
                Start-Wtp20GameSession -Target $Argument.Target -Priority $Argument.Priority -HighPerformancePowerPlan:([bool]$Argument.Power) -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
            } else { Start-Wtp20GameSession -Target $Argument -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent }
        }
        'game-stop' {
            # AUDIT: P0-07 - the argument may name the journal chosen in the recovery bar.
            if ($Argument -is [Collections.IDictionary]) {
                $journal=if ($Argument.Contains('JournalPath')) {[string]$Argument.JournalPath} else {''}
                Stop-Wtp20GameSession -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -OnProcessExit:([bool]$Argument.OnProcessExit) -JournalPath $journal -ExpectedSessionId ([string]$Argument['SessionId'])
            } else { Stop-Wtp20GameSession -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -OnProcessExit:([bool]$Argument) }
        }
        'game-recovery' { [pscustomobject]@{Sessions=@(Get-Wtp20OpenGameSessions)} }
        # AUDIT: F-03 - game profiles: the list, assignment with consent, removal, automatic start and undo.
        'game-profiles' { [pscustomobject]@{Items=@(Get-Wtp20GameProfiles)} }
        'game-profile-set' {
            if (Test-Wtp20DomainMember) { throw 'domain_read_only' }
            Set-Wtp20GameProfile -Path ([string]$Argument.Path) -Priority ([string]$Argument.Priority) -Power ([bool]$Argument.Power) -Title ([string]$Argument.Title) -Consent:$Consent
        }
        'game-profile-remove' { Remove-Wtp20GameProfile -Id @($Argument) }
        'game-auto-start' { Start-Wtp20AutoGameSession -ProfileId ([string]$Argument.ProfileId) -ProcessId ([int]$Argument.ProcessId) -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent }
        'game-auto-stop' {
            $stopped=Stop-Wtp20AutoGameSession -JournalPath ([string]$Argument.JournalPath) -TaskName ([string]$Argument.TaskName) -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
            $stopped | Add-Member -NotePropertyName JournalPath -NotePropertyValue ([string]$Argument.JournalPath) -Force
            $stopped
        }
        'frame-csv' { Get-Wtp20FrameReport -CsvPath $Argument }
        'frame-capture' {
            # AUDIT: P1-03 P1-04 - duration and phase come from the window; the SHA-256 is optional.
            $duration=if ($Argument.Contains('Duration') -and $Argument.Duration) {[int]$Argument.Duration} else {30}
            $phase=if ($Argument.Contains('Phase') -and $Argument.Phase -in @('before','after')) {[string]$Argument.Phase} else {'before'}
            # AUDIT: A2-10 - the session the user started travels with the capture.
            $sessionId=if ($Argument.Contains('SessionId')) {[string]$Argument.SessionId} else {''}
            Invoke-Wtp20Capture -Target $Argument.Target -PresentMonPath $Argument.Path -ExpectedSha256 ([string]$Argument.Hash) -Duration $duration -Phase $phase -SessionId $sessionId -Consent:$Consent
        }
        'frame-captures' { [pscustomobject]@{Items=@(Get-Wtp20SavedCaptures)} }
        'frame-compare' {
            Import-Wtp20Component Games
            $before=Get-Wtp20LocalFile $Argument.Before '.json' 1MB
            $after=Get-Wtp20LocalFile $Argument.After '.json' 1MB
            if ($before.FullName -ieq $after.FullName) { throw 'different_captures_required' }
            # AUDIT: P1-03 - v19 (CsvSha256 at the top) and v20 (Stats.CsvSha256) reports get one shape first.
            $first=ConvertTo-Wtp20FrameInput (Get-Content -LiteralPath $before.FullName -Raw -Encoding UTF8 | ConvertFrom-Json)
            $second=ConvertTo-Wtp20FrameInput (Get-Content -LiteralPath $after.FullName -Raw -Encoding UTF8 | ConvertFrom-Json)
            if ($first.Column -cne $second.Column -or ($first.CsvSha256 -and $first.CsvSha256 -eq $second.CsvSha256)) { throw 'frames_not_comparable' }
            $folder=Get-Wtp20StatePath ('captures\compare-'+[guid]::NewGuid().ToString('N'))
            $beforeInput=Join-Path $folder 'before.json'
            $afterInput=Join-Path $folder 'after.json'
            Write-Wtp20Json $beforeInput $first
            Write-Wtp20Json $afterInput $second
            Compare-Wtp18Benchmark -BeforePath $beforeInput -AfterPath $afterInput -OutputPath (Join-Path $folder 'comparison.json')
        }
        'link' { Import-Wtp20Measure; Measure-Wtp18Link }
        'bufferbloat' {
            # AUDIT: A2-11 - the v18 bufferbloat measurement: delay at rest and while a download runs; read-only.
            Import-Wtp20Measure
            if ($Argument -in @('pl','en')) { $null=Set-Wtp18MeasureLanguage $Argument }
            Measure-Wtp18Bufferbloat
        }
        'impact' {
            # AUDIT: P1-02 - impact cards are 0..n objects; the worker returns one envelope.
            Import-Wtp20Component Engine.V18
            $language=if ($Argument -in @('pl','en')) { [string]$Argument } else { 'pl' }
            [pscustomobject]@{Ok=$true;Language=$language;Items=@(New-Wtp18ImpactCards -Language $language);Error=''}
        }
        'game-preset-review' { Get-Wtp20NativeGameReview $Argument }
        'game-preset-run' { Invoke-Wtp20NativeGamePreset -Plan $Argument -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent }
        'game-preset-history' { [pscustomobject]@{Items=@(Get-Wtp20GameReceipts)} }
        'game-preset-undo' { Undo-Wtp20NativeGamePreset -Id $Argument -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent }
        'profile-review' { Get-Wtp20MinecraftReview -Preset $Argument }
        'profile-run' { Invoke-Wtp20MinecraftProfile -Plan $Argument -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent }
        'profile-undo' { Undo-Wtp20MinecraftProfile -ReceiptId $Argument -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent }
        'technical-history' { [pscustomobject]@{Entries=@(Get-Wtp20TechnicalHistory)} }
        'sample' {
            # AUDIT: L-01 L-02 - five readings on demand, or one per background interval.
            $count=if ($Argument.Background -or !$Argument.Save) { 1 } else { 5 }
            $phase=Get-Wtp20ArgumentValue $Argument 'Phase'
            if ($phase -notin @('before','after')) { $phase='before' }
            $samples=@(for ($i=0;$i -lt $count;$i++) {
                if ($i) { Start-Sleep -Seconds 1 }
                Get-Wtp20PerformanceSample -Background:([bool]$Argument.Background) -Phase $phase -Live (Get-Wtp20ArgumentValue $Argument 'Live')
            })
            if ($Argument.Save -and $samples[0].Status -eq 'measured') {
                Add-Wtp20TimelineSample -Sample $samples -Days $Argument.Days -Consent:$Consent | Out-Null
            }
            $samples[-1]
        }
        'timeline' { [pscustomobject]@{Samples=@(Get-Wtp20Timeline)} }
        'compare' { Compare-Wtp20TimelinePhases -Samples @(Get-Wtp20Timeline) }
    }
}
