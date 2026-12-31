# AUDIT: U18-RULES - Automation 2.0. Rules switch only the active power plan, through the power
# transactions of PowerTransaction.ps1 (state before, target, read-back, evidence, undo). Consent is
# per window session: the worker gets the list the user approved. A change the user made later is
# never overwritten; the tick stops with rollback_context_changed and Recovery offers Keep or Undo.
$script:ruleCooldownSeconds=60
$script:ruleHysteresis=5
function Assert-WtpRule($Rule) {
    if ($Rule.Id -notmatch '\A[a-f0-9]{32}\z' -or $Rule.Plan -notmatch $script:powerGuidPattern -or
        $Rule.Source -notin @('any','ac','battery') -or $Rule.Days -notmatch '\A[1-7]{1,7}\z' -or
        $Rule.Start -notmatch '\A([01]\d|2[0-3]):[0-5]\d\z' -or $Rule.End -notmatch '\A([01]\d|2[0-3]):[0-5]\d\z') { throw 'uBadRule' }
    foreach ($key in @('Cpu','Gpu','Ram','Priority')) {
        if ([string]$Rule.$key -notmatch '\A(0|[1-9][0-9]?|100)\z') { throw 'uBadRule' }
    }
    if ($Rule.App -and ($Rule.App -notmatch '\A[A-Za-z]:\\[^*?"<>|:]+\.exe\z' -or $Rule.App.Contains('..'))) { throw 'uBadRule' }
    # A rule without any condition would hold one plan for the whole session; the plan page does that.
    if (!$Rule.App -and $Rule.Source -eq 'any' -and !([int]$Rule.Cpu+[int]$Rule.Gpu+[int]$Rule.Ram) -and $Rule.Start -eq $Rule.End -and $Rule.Days -eq '1234567') { throw 'uBadRule' }
}
function Get-WtpRuleWeek($Rule) {
    # Minutes of the week (Monday 00:00 = 0) in which the time and day part of a rule holds.
    # The part after midnight of an overnight rule belongs to the day the rule started.
    $s=[int]$Rule.Start.Substring(0,2)*60+[int]$Rule.Start.Substring(3,2)
    $e=[int]$Rule.End.Substring(0,2)*60+[int]$Rule.End.Substring(3,2)
    foreach ($day in @($Rule.Days.ToCharArray() | Select-Object -Unique)) {
        $base=([int][string]$day-1)*1440
        if ($s -eq $e) { [pscustomobject]@{From=$base;To=$base+1440} }
        elseif ($s -lt $e) { [pscustomobject]@{From=$base+$s;To=$base+$e} }
        else {
            [pscustomobject]@{From=$base+$s;To=$base+1440}
            $next=([int][string]$day%7)*1440
            [pscustomobject]@{From=$next;To=$next+$e}
        }
    }
}
function Get-WtpRuleConflicts([object[]]$Rules) {
    # Two rules of the same priority with different plans that can hold at the same moment.
    # Programs and load are not compared: two programs can run together and load changes.
    $list=@($Rules)
    for ($i=0; $i -lt $list.Count; $i++) {
        for ($j=$i+1; $j -lt $list.Count; $j++) {
            $a=$list[$i]; $b=$list[$j]
            if ([int]$a.Priority -ne [int]$b.Priority -or $a.Plan -eq $b.Plan) { continue }
            if ($a.Source -ne 'any' -and $b.Source -ne 'any' -and $a.Source -ne $b.Source) { continue }
            $overlap=$false
            foreach ($x in @(Get-WtpRuleWeek $a)) {
                foreach ($y in @(Get-WtpRuleWeek $b)) { if ($x.From -lt $y.To -and $y.From -lt $x.To) { $overlap=$true } }
            }
            if ($overlap) { [pscustomobject]@{First=$a.Id;Second=$b.Id} }
        }
    }
}
function Find-WtpRule($Rules,$Sample,[string[]]$Apps,[datetime]$Now,[string]$Current='') {
    $time=$Now.ToString('HH:mm',[Globalization.CultureInfo]::InvariantCulture)
    $matched=@(foreach ($rule in $Rules) {
        Assert-WtpRule $rule
        $day=$Now
        if ($rule.Start -lt $rule.End) {
            if ($time -lt $rule.Start -or $time -ge $rule.End) { continue }
        } elseif ($rule.Start -gt $rule.End) {
            if ($time -lt $rule.End) { $day=$Now.AddDays(-1) }
            elseif ($time -lt $rule.Start) { continue }
        }
        if (!$rule.Days.Contains([string]((([int]$day.DayOfWeek+6)%7)+1))) { continue }
        if ($rule.App -and $rule.App -notin $Apps) { continue }
        if ($rule.Source -ne 'any' -and $rule.Source -ne $Sample.Power) { continue }
        $hit=$true
        foreach ($k in @('Cpu','Ram','Gpu')) {
            if (![int]$rule.$k) { continue }
            # AUDIT: U18-RULES - hysteresis: the active rule stays until the load drops 5 points below its floor.
            $floor=[int]$rule.$k
            if ($rule.Id -eq $Current) { $floor=[Math]::Max(0,$floor-$script:ruleHysteresis) }
            if ($null -eq $Sample.$k -or $Sample.$k -lt $floor) { $hit=$false }
        }
        if ($hit) { $rule }
    })
    $sorted=@($matched | Sort-Object @{Expression={[int]$_.Priority};Descending=$true},Id)
    if (!$sorted.Count) { return }
    if (@($sorted | Where-Object { [int]$_.Priority -eq [int]$sorted[0].Priority -and $_.Plan -ne $sorted[0].Plan }).Count) { throw 'uConflict' }
    return $sorted[0]
}
function Get-WtpRules {
    $path=Get-Wtp20StatePath 'rules-v2.json'
    if (![IO.File]::Exists($path)) { return }
    $data=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($data.Schema -ne 1 -or @($data.Items).Count -gt 50) { throw 'uBadRule' }
    foreach ($item in @($data.Items)) { Assert-WtpRule $item; $item }
}
function Save-WtpRules([object[]]$Rules) {
    $list=@($Rules | Where-Object { $null -ne $_ })
    if ($list.Count -gt 50) { throw 'uTooMany' }
    foreach ($item in $list) { Assert-WtpRule $item }
    if (@($list | Group-Object Id | Where-Object Count -gt 1).Count) { throw 'uBadRule' }
    if (@(Get-WtpRuleConflicts $list).Count) { throw 'uConflictSave' }
    Write-Wtp20Json (Get-Wtp20StatePath 'rules-v2.json') @{Schema=1;Items=@($list)}
}
function Write-WtpRuleEvent($State,$Code,$Rule,$Transaction) {
    $State.Events=@(@(@($State.Events | Where-Object { $null -ne $_ })+@([pscustomobject]@{
        Time=[DateTimeOffset]::Now.ToString('o');Code=$Code;Rule=$Rule;Transaction=$Transaction
    })) | Select-Object -Last 200)
}
function Get-WtpRuleState {
    $path=Get-Wtp20StatePath 'rule-runtime.json'
    if ([IO.File]::Exists($path)) {
        $state=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($name in @('Rule','Tx','Changed','Events')) { if (!$state.PSObject.Properties[$name]) { throw 'uUnreadable' } }
        if ($state.Tx -and $state.Tx -notmatch $script:powerGuidPattern) { throw 'uUnreadable' }
        $state.Events=@($state.Events | Where-Object { $null -ne $_ })
        return $state
    }
    [pscustomobject]@{Rule='';Tx='';Changed=0L;Events=@()}
}
function Invoke-WtpRuleTick {
    param([object[]]$Rules,[switch]$Consent,[switch]$HostConsent,[switch]$PowerLab,[switch]$Stop)
    if (!$Consent) { throw 'consent_required' }
    if (!$Stop) { Assert-Wtp20LabConsent -HostConsent:$HostConsent -PowerLab:$PowerLab -Consent }
    $file=Get-Wtp20StatePath 'rule-runtime.json'
    $sample=$null; $apps=@()
    if (!$Stop) {
        $sample=Read-WtpLabSample
        $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
        $names=@($Rules | Where-Object App | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_.App) } | Select-Object -Unique)
        if ($names.Count) {
            # Only programs of this Windows session; another signed-in user does not trigger a rule.
            $apps=@(Get-Process -Name $names -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session | ForEach-Object { try { $_.Path } catch { $null } } | Where-Object { $_ })
        }
    }
    Use-Wtp20Mutation {
        $state=Get-WtpRuleState
        $now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $winner=$null; $code='uIdle'
        if (!$Stop) {
            try { $winner=Find-WtpRule $Rules $sample $apps ([datetime]::Now) $state.Rule }
            catch { if ($_.Exception.Message -ne 'uConflict') { throw }; $code='uConflict' }
        }
        # AUDIT: A05 - an intent with no journal entry is a plan change that never started (the journal, damaged ones
        # included, is written before the plan changes), so it is cleared instead of blocking every later run.
        if ($state.Tx -and !@(Get-Wtp20PowerTransactions | Where-Object Id -eq $state.Tx).Count) {
            Write-WtpRuleEvent $state 'uRefused' $state.Rule $state.Tx
            $state.Tx=''; $state.Rule=''
            Write-Wtp20Json $file $state
        }
        if ($state.Tx) {
            $record=@(Get-Wtp20PowerTransactions | Where-Object Id -eq $state.Tx)
            if ($record.Count -ne 1) { throw 'uInspect' }
            # Undone or kept in Recovery: nothing left to restore.
            if ($record[0].State -in @('rolled-back','kept','failed','superseded')) {
                Write-WtpRuleEvent $state 'uCleared' $state.Rule $state.Tx
                $state.Tx=''; $state.Rule=''; $state.Changed=$now
                Write-Wtp20Json $file $state
                return [pscustomobject]@{Code='uCleared';Id=''}
            }
            if ($winner -and $winner.Id -eq $state.Rule -and $record[0].State -eq 'committed') {
                if ((Get-Wtp20ActivePowerGuid) -ne $record[0].TargetGuid) { throw 'rollback_context_changed' }
                return [pscustomobject]@{Code='uActive';Id=$state.Rule}
            }
            # AUDIT: U18-RULES - the condition ended (or Stop): the plan from before the rule comes back.
            $result=Undo-Wtp20PowerTransaction -Id $state.Tx -HostConsent:$HostConsent -PowerLab:$PowerLab -Consent
            if ($result.State -ne 'rolled-back') { throw 'uInspect' }
            Write-WtpRuleEvent $state 'uRestored' $state.Rule $state.Tx
            $state.Tx=''; $state.Rule=''; $state.Changed=$now
            Write-Wtp20Json $file $state
            if ($code -ne 'uConflict') { $code='uRestored' }
        }
        if ($winner) {
            if ($now-[long]$state.Changed -lt $script:ruleCooldownSeconds) { $code='uCooldown' }
            elseif ((Get-Wtp20ActivePowerGuid) -eq $winner.Plan) { $code='uAlready' }
            elseif (@(Get-Wtp20OpenGameSessions).Count) { $code='uGamesBusy' }
            # AUDIT: A05 - another open or damaged plan change would refuse this one: the rule waits, no intent is written.
            elseif (@(Get-Wtp20PowerTransactions | Where-Object { $_.State -in @($script:openPowerStates+'damaged') }).Count) { $code='uPowerBusy' }
            else {
                $plan=New-Wtp20ManualPowerPlan -Guid $winner.Plan
                # The intent is durable before the plan changes, so a crash leaves a transaction to inspect.
                $state.Rule=$winner.Id; $state.Tx=[guid]::NewGuid().ToString()
                $state.Changed=$now
                Write-WtpRuleEvent $state 'uIntent' $state.Rule $state.Tx
                Write-Wtp20Json $file $state
                try { $result=Invoke-Wtp20PowerPlan -Plan $plan -TransactionId $state.Tx -Consent -HostConsent:$HostConsent -PowerLab:$PowerLab }
                catch {
                    # AUDIT: A05 - refused before its journal entry was written (nothing changed): the intent is cleared now.
                    if (!@(Get-Wtp20PowerTransactions | Where-Object Id -eq $state.Tx).Count) {
                        Write-WtpRuleEvent $state 'uRefused' $state.Rule $state.Tx
                        $state.Tx=''; $state.Rule=''
                        Write-Wtp20Json $file $state
                    }
                    throw
                }
                if ($result.State -ne 'committed') { throw 'uInspect' }
                Write-WtpRuleEvent $state 'uActive' $state.Rule $state.Tx
                Write-Wtp20Json $file $state
                $code='uActive'
            }
        }
        if ($code -eq 'uConflict' -and (!$state.Events.Count -or $state.Events[-1].Code -ne $code)) {
            Write-WtpRuleEvent $state $code '' ''
            Write-Wtp20Json $file $state
        }
        [pscustomobject]@{Code=$code;Id=$state.Rule}
    }
}
