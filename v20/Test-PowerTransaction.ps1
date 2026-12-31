# Called by Test-Engine.ps1. The platform adapter is a test double and never calls powercfg.
param([string]$CrashFixture)

function New-ProcessTestStore([string]$Directory,[switch]$ExitOnWrite) {
    $statePath=Join-Path $Directory 'active-scheme.txt'
    $exitAfterWrite=$ExitOnWrite.IsPresent
    $highGuid='8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    $balancedGuid='381b4222-f694-41f0-9685-ff5bb260df2e'
    [pscustomobject]@{
        Root=$Directory; Owner='process-test-owner'; Machine='process-test-machine'
        Lock='Local\WinTuneProTest.'+(Split-Path -Leaf $Directory)
        ReadActive={ [IO.File]::ReadAllText($statePath) }.GetNewClosure()
        Plans={
            [pscustomobject]@{Guid=$highGuid;Name='Test High performance'}
            [pscustomobject]@{Guid=$balancedGuid;Name='Test Balanced'}
        }.GetNewClosure()
        SetActive={
            param($Guid)
            [IO.File]::WriteAllText($statePath,$Guid)
            if ($exitAfterWrite) { [Environment]::Exit(73) }
        }.GetNewClosure()
    }
}

if ($CrashFixture) {
    $ErrorActionPreference='Stop'
    Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -Force
    $fixture=New-ProcessTestStore $CrashFixture -ExitOnWrite
    $fixturePlan=Get-Content -LiteralPath (Join-Path $CrashFixture 'plan.fixture') -Raw -Encoding UTF8 | ConvertFrom-Json
    & (Get-Module Engine) {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $fixture $fixturePlan
    throw 'test process did not exit at the write'
}

$engineModule = Get-Module Engine
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('wtp20-power-' + [guid]::NewGuid().ToString('N'))
$manual = $smart | ConvertTo-Json -Depth 20 | ConvertFrom-Json
$manual.Source = 'manual'
$manual.Tier = 'Manual'

function New-TestPowerStore($Name) {
    $state = [pscustomobject]@{Active=$high; Writes=0; Mode='normal'; Plans=$plans; IntentObserved=$false; BatteryStatus=1}
    $root = Join-Path $testRoot $Name
    [pscustomobject]@{
        Root=$root; Owner='test-owner'; Machine='test-machine'
        Lock='Local\WinTuneProTest.'+[guid]::NewGuid().ToString('N'); State=$state
        ReadActive={ $state.Active }.GetNewClosure()
        ReadBattery={ [pscustomobject]@{BatteryStatus=$state.BatteryStatus} }.GetNewClosure()
        Plans={ $state.Plans }.GetNewClosure()
        SetActive={
            param($Guid)
            $state.Writes++
            $files = @(Get-ChildItem -LiteralPath $root -Filter '*.json' -File)
            $state.IntentObserved = @($files | ForEach-Object {
                (Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json).Payload | ConvertFrom-Json
            } | Where-Object State -in @('applying','undoing')).Count -eq 1
            if ($state.Mode -eq 'deny') { throw 'simulated_access_denied' }
            if ($state.Mode -eq 'no-effect') { return }
            $state.Active=$Guid
            if ($state.Mode -eq 'effect-then-error') { throw 'simulated_interruption' }
        }.GetNewClosure()
    }
}

function Reject-Code($Block,$Code,$Name) {
    $actual = $null
    try { & $Block | Out-Null } catch { $actual = $_.Exception.Message }
    Assert ($actual -eq $Code) ("${Name}: expected $Code, got $actual")
}

[void][IO.Directory]::CreateDirectory($testRoot)
try {
    # AUDIT: RC2-08 - existing verified record, write failure, swap and undo.
    $chain=New-TestPowerStore 'chain'
    $first=& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $chain $manual
    $next=$manual | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $next.Actions[0].BeforeGuid=$balanced
    $next.Actions[0].TargetGuid=$high
    $chain.State.Mode='deny'
    $badSwitch=& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p -ManualSwitch} $chain $next
    $prior=& $engineModule {param($s,$id) Read-Wtp20PowerRecord $s $id} $chain $first.Id
    Assert ($badSwitch.State -eq 'failed' -and $prior.State -eq 'committed') 'manual-failure-keeps-undo'
    $chain.State.Mode='normal'
    $last=& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p -ManualSwitch} $chain $next
    $prior=& $engineModule {param($s,$id) Read-Wtp20PowerRecord $s $id} $chain $first.Id
    Assert ($last.State -eq 'committed' -and $prior.State -eq 'superseded') 'manual-supersedes'
    $undone=& $engineModule {param($s,$id) Invoke-Wtp20PowerUndo $s $id} $chain $last.Id
    Assert ($undone.State -eq 'rolled-back' -and $chain.State.Active -eq $balanced) 'manual-undo-last'
    $normal=New-TestPowerStore 'normal'
    $record=& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $normal $smart
    Assert ($record.State -eq 'committed' -and $normal.State.Active -eq $balanced) 'transaction-target-readback'
    Assert $normal.State.IntentObserved 'intent-written-before-adapter'
    Assert (($record.Events.State -join ',') -eq 'applying,committed' -and $record.Consent -eq 'granted') 'transaction-history'
    Reject-Code {& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $normal $smart} 'power_recovery_pending' 'one-open-change'
    Reject-Code {& $engineModule {param($s,$p,$id) Invoke-Wtp20PowerCommit $s $p $id} $normal $smart $record.Id} 'transaction_id_in_use' 'duplicate-id-cannot-overwrite-journal'
    $normal.State.Active=$third
    Reject-Code {& $engineModule {param($s,$id) Invoke-Wtp20PowerUndo $s $id} $normal $record.Id} 'rollback_context_changed' 'rollback-does-not-overwrite-external-plan'
    Assert ($normal.State.Active -eq $third -and $normal.State.Writes -eq 1) 'external-plan-preserved'
    $kept=New-TestPowerStore 'kept'
    $keptRecord=& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $kept $manual
    $kept.State.Active=$third
    Reject-Code {& $engineModule {param($s,$id,$guid) Complete-Wtp20PowerRecord $s $id $guid} $kept $keptRecord.Id $balanced} 'power_context_changed' 'keep-rechecks-active-plan'
    $closed=& $engineModule {param($s,$id,$guid) Complete-Wtp20PowerRecord $s $id $guid} $kept $keptRecord.Id $third
    Assert ($closed.State -eq 'kept' -and $closed.KeptGuid -eq $third -and $kept.State.Writes -eq 1) 'keep-closes-without-changing-power-plan'
    $normal.State.Active=$balanced
    $normal.State.Plans=@($plans[1],$plans[2])
    Reject-Code {& $engineModule {param($s,$id) Invoke-Wtp20PowerUndo $s $id} $normal $record.Id} 'power_scheme_missing' 'rollback-refuses-deleted-scheme'
    $normal.State.Plans=$plans
    $undo=& $engineModule {param($s,$id) Invoke-Wtp20PowerUndo $s $id} $normal $record.Id
    Assert ($undo.State -eq 'rolled-back' -and $normal.State.Active -eq $high -and $normal.State.IntentObserved) 'rollback-intent-and-readback'
    $again=& $engineModule {param($s,$id) Invoke-Wtp20PowerUndo $s $id} $normal $record.Id
    Assert ($again.State -eq 'rolled-back' -and $normal.State.Writes -eq 2) 'rollback-idempotent'

    $denied=New-TestPowerStore 'denied'
    $denied.State.Mode='deny'
    $record=& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $denied $manual
    Assert ($record.State -eq 'failed' -and $record.Code -eq 'original-still-active') 'access-denied-fails-with-original'
    $denied.State.Mode='no-effect'
    $record=& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $denied $manual
    Assert ($record.State -eq 'failed') 'success-exit-without-state-change-is-failure'

    $partial=New-TestPowerStore 'partial'
    $partial.State.Mode='effect-then-error'
    $record=& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $partial $manual
    Assert ($record.State -eq 'recovery-required' -and $partial.State.Active -eq $balanced) 'error-after-effect-recoverable'
    $partial.State.Mode='no-effect'
    $failedUndo=& $engineModule {param($s,$id) Invoke-Wtp20PowerUndo $s $id} $partial $record.Id
    Assert ($failedUndo.State -eq 'recovery-required' -and $partial.State.Active -eq $balanced) 'unverified-rollback-is-retryable'
    $partial.State.Active=$high
    $writes=$partial.State.Writes
    $verifiedUndo=& $engineModule {param($s,$id) Invoke-Wtp20PowerUndo $s $id} $partial $record.Id
    Assert ($verifiedUndo.State -eq 'rolled-back' -and $partial.State.Writes -eq $writes) 'already-restored-needs-no-extra-write'

    $fixtureDirectory=Join-Path $testRoot ('interrupted-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($fixtureDirectory)
    [IO.File]::WriteAllText((Join-Path $fixtureDirectory 'active-scheme.txt'),$high)
    Write-Wtp20Json (Join-Path $fixtureDirectory 'plan.fixture') $manual
    $runtime=Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') {'pwsh.exe'} else {'powershell.exe'})
    & $runtime -NoProfile -ExecutionPolicy Bypass -NonInteractive -File $PSCommandPath -CrashFixture $fixtureDirectory | Out-Null
    Assert ($LASTEXITCODE -eq 73) 'test-process-terminated-after-write'
    $interrupted=New-ProcessTestStore $fixtureDirectory
    $reloaded=& $engineModule {param($s) Get-Wtp20PowerRecords $s} $interrupted
    Assert ($reloaded.State -eq 'applying' -and (& $interrupted.ReadActive) -eq $balanced) 'restart-reads-durable-intent'
    $restored=& $engineModule {param($s,$id) Invoke-Wtp20PowerUndo $s $id} $interrupted $reloaded.Id
    Assert ($restored.State -eq 'rolled-back' -and (& $interrupted.ReadActive) -eq $high) 'interrupted-apply-can-be-restored'

    $stale=New-TestPowerStore 'stale'
    $stale.State.Active=$third
    Reject-Code {& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $stale $manual} 'power_context_changed' 'active-scheme-drift-prevents-apply'
    $stale.State.Active=$high
    $stale.State.BatteryStatus=2
    Reject-Code {& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $stale $smart} 'power_context_changed' 'battery-rechecked-before-apply'
    Assert ($stale.State.Writes -eq 0 -and !(Test-Path -LiteralPath $stale.Root)) 'rejected-preconditions-leave-no-transaction'
    $expired=$manual | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $expired.Timestamp=[DateTimeOffset]::UtcNow.AddMinutes(-16).ToString('o')
    Reject-Code {& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $stale $expired} 'stale_analysis' 'review-expiry-checked-at-execution'
    $expired.Timestamp=$manual.Timestamp
    $expired.Actions[0].Id='unknown-action'
    Reject-Code {& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $stale $expired} 'invalid_power_plan' 'unknown-action-cannot-reach-windows'

    $bad=New-TestPowerStore 'unwritable'
    [IO.File]::WriteAllText($bad.Root,'blocks directory creation')
    Reject {& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $bad $manual} 'backup-failure-stops-apply'
    Assert ($bad.State.Writes -eq 0) 'backup-failure-no-adapter-write'
    $corrupt=New-TestPowerStore 'corrupt'
    $record=& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $corrupt $manual
    $corrupt.Owner='other-account'
    Reject-Code {& $engineModule {param($s,$id) Invoke-Wtp20PowerUndo $s $id} $corrupt $record.Id} 'power_journal_invalid' 'journal-owner-binding'
    $corrupt.Owner='test-owner'
    $path=Join-Path $corrupt.Root ($record.Id+'.json')
    $envelope=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    $envelope.Payload=$envelope.Payload.Replace('committed','applying')
    Write-Wtp20Json $path $envelope
    Reject-Code {& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $corrupt $manual} 'power_journal_invalid' 'journal-checksum-prevents-unsafe-apply'
    Assert ($corrupt.State.Writes -eq 1) 'corruption-causes-no-new-write'

    $competing=New-TestPowerStore 'competing'
    $held=[Threading.ManualResetEventSlim]::new($false)
    $release=[Threading.ManualResetEventSlim]::new($false)
    $other=[PowerShell]::Create()
    $async=$null
    try {
        [void]$other.AddScript({
            param($Lock,$Held,$Release)
            $mutex=[Threading.Mutex]::new($false,$Lock)
            try {
                if (!$mutex.WaitOne(0)) { throw 'test_lock_not_acquired' }
                try { $Held.Set(); [void]$Release.Wait(10000) } finally { $mutex.ReleaseMutex() }
            } finally { $mutex.Dispose() }
        }.ToString()).AddArgument($competing.Lock).AddArgument($held).AddArgument($release)
        $async=$other.BeginInvoke()
        Assert ($held.Wait(5000)) 'second-instance-holds-machine-lock'
        Reject-Code {& $engineModule {param($s,$p) Invoke-Wtp20PowerCommit $s $p} $competing $manual} 'power_transaction_busy' 'concurrent-write-is-refused'
        Assert ($competing.State.Writes -eq 0) 'concurrent-write-never-reaches-adapter'
    } finally {
        $release.Set()
        if ($async) { $other.EndInvoke($async) | Out-Null }
        $other.Dispose()
        $held.Dispose()
        $release.Dispose()
    }
} finally {
    # The GUID path above was created by this test under the current user's temp directory.
    Get-ChildItem -LiteralPath $testRoot -File -Recurse | Remove-Item -Force
    foreach ($directory in Get-ChildItem -LiteralPath $testRoot -Directory) {
        [IO.Directory]::Delete($directory.FullName)
    }
    [IO.Directory]::Delete($testRoot)
}
