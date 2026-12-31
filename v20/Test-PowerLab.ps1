[CmdletBinding(SupportsShouldProcess,ConfirmImpact='High')]
param([switch]$DisposableGuest)

$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -Force
if (!$DisposableGuest) { throw 'Confirm that this is a disposable Windows 11 Hyper-V guest with -DisposableGuest.' }
$labStatus = Get-Wtp20PowerLabStatus -PowerLab
if ($labStatus -ne 'lab-ready') { throw $labStatus }
if (@(Get-Wtp20PowerTransactions | Where-Object State -in @('applying','committed','recovery-required','undoing')).Count) {
    throw 'Resolve the existing transaction in Recovery before running the lab test.'
}

$plans = @(Get-Wtp20PowerPlans)
$before = $plans | Where-Object Active
$target = $plans | Where-Object { !$_.Active } | Select-Object -First 1
if (!$target) { throw 'The guest needs two existing power schemes.' }
$plan = New-Wtp20ManualPowerPlan -Guid $target.Guid
if ($plan.Actions[0].BeforeGuid -ne $before.Guid) { throw 'Active scheme changed during review.' }
$transition = "'$($before.Name)' to '$($target.Name)' and back"
if (!$PSCmdlet.ShouldProcess($transition, 'Test the active power scheme in the disposable guest')) { return }
$entry = $null
$labId = [guid]::NewGuid().ToString()
$restored = $null
$observedTarget = $null
$after = $null
try {
    $entry = Invoke-Wtp20PowerPlan -Plan $plan -PowerLab -Consent -TransactionId $labId
    if ($entry.State -ne 'committed') { throw "Apply ended in $($entry.State)." }
    $observedTarget = Get-Wtp20PowerPlans | Where-Object Active
    if ($observedTarget.Guid -ne $target.Guid) { throw 'Independent active scheme read-back did not match the target.' }
} finally {
    if (!$entry) {
        $entry = Get-Wtp20PowerTransactions | Where-Object Id -eq $labId
    }
    if ($entry -and $entry.State -in @('applying','committed','recovery-required','undoing')) {
        $restored = Undo-Wtp20PowerTransaction -Id $entry.Id -PowerLab -Consent
        if ($restored.State -ne 'rolled-back') { throw "Restore ended in $($restored.State)." }
    }
    $after = Get-Wtp20PowerPlans | Where-Object Active
    if ($after.Guid -ne $before.Guid) { throw 'The original scheme is not active. Inspect Recovery in the guest.' }
}

$retry = Undo-Wtp20PowerTransaction -Id $entry.Id -PowerLab -Consent
if ($retry.State -ne 'rolled-back' -or $retry.Events.Count -ne $restored.Events.Count) {
    throw 'Repeat rollback changed the finished transaction.'
}
$os = Get-CimInstance -OperationTimeoutSec 30 Win32_OperatingSystem
[pscustomobject]@{
    Status='passed'; WindowsBuild=$os.BuildNumber; PowerShell=$PSVersionTable.PSVersion.ToString()
    Before=$before.Guid; VerifiedTarget=$observedTarget.Guid; VerifiedAfter=$after.Guid
    TransactionId=$entry.Id; RollbackRetry='idempotent'
} | ConvertTo-Json
