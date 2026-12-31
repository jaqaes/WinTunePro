param(
    [ValidateSet('analyze','plan','review-power','apply-power','undo-power','keep-power','history','lab-status')][string]$Operation='analyze',
    [string]$AnalysisPath,
    [ValidateSet('Safe','Balanced','Advanced')][string]$Tier='Safe',
    [string]$Guid,
    [string]$PlanPath,
    [string]$TransactionId,
    [switch]$Consent,
    [switch]$PowerLab,
    [switch]$HostConsent
)
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -Force
try {
    $c=[ordered]@{SchemaVersion='wtp20.command/1';Id=[guid]::NewGuid().ToString();CorrelationId=[guid]::NewGuid().ToString();Timestamp=[DateTime]::UtcNow.ToString('o');Operation=$Operation}
    if ($Operation -in @('analyze','plan')) {
        if($Operation -eq 'plan'){$c.Analysis=Get-Content -LiteralPath $AnalysisPath -Raw -Encoding UTF8 | ConvertFrom-Json;$c.Tier=$Tier}
        Invoke-Wtp20Command ([pscustomobject]$c) | ConvertTo-Json -Depth 30
        return
    }
    $result=switch ($Operation) {
        'review-power' { New-Wtp20ManualPowerPlan -Guid $Guid }
        'lab-status' { Get-Wtp20PowerLabStatus -PowerLab:$PowerLab }
        'history' { ,@(Get-Wtp20PowerTransactions) }
        'apply-power' {
            if (!$Consent) { throw 'consent_required' }
            $plan=Get-Content -LiteralPath $PlanPath -Raw -Encoding UTF8 | ConvertFrom-Json
            Invoke-Wtp20PowerPlan -Plan $plan -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent
        }
        'undo-power' { Undo-Wtp20PowerTransaction -Id $TransactionId -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent }
        'keep-power' { Complete-Wtp20PowerTransaction -Id $TransactionId -ExpectedActive $Guid -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent }
    }
    $status='completed'
    if ($Operation -in @('apply-power','undo-power') -and $result.State -notin @('committed','rolled-back')) {
        $status=$result.State
    }
    [pscustomobject]@{SchemaVersion='wtp20.event/1';Id=$c.Id;CorrelationId=$c.CorrelationId;Status=$status;Result=$result} | ConvertTo-Json -Depth 30
    if ($status -ne 'completed') { exit 1 }
} catch {
    [pscustomobject]@{SchemaVersion='wtp20.event/1';Status='failed';Code=$_.Exception.Message} | ConvertTo-Json
    exit 1
}
