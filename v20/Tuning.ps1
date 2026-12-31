$script:tuneCatalog=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Preferences.json') -Raw -Encoding UTF8 | ConvertFrom-Json

function Get-Wtp20TuneKey {
    param($Option,[switch]$Writable)
    return [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Option.path,$Writable.IsPresent)
}

function Read-Wtp20TuneValue {
    param($Option,$Key)
    if (!$Key -or $Key.GetValueNames() -notcontains $Option.name -or $Key.GetValueKind($Option.name) -ne 'DWord') { return $null }
    return $Key.GetValue($Option.name)
}

function Set-Wtp20TuneValue {
    param($Option,[int]$Before,[int]$After)
    $key=Get-Wtp20TuneKey $Option -Writable
    if (!$key) { throw 'tune_context_changed' }
    try {
        if ((Read-Wtp20TuneValue $Option $key) -cne $Before) { throw 'tune_context_changed' }
        $key.SetValue($Option.name,$After,[Microsoft.Win32.RegistryValueKind]::DWord)
    } finally { $key.Dispose() }
}

function Get-Wtp20CurrentTuneValue($Option) {
    $key=Get-Wtp20TuneKey $Option
    try { Read-Wtp20TuneValue $Option $key } finally { if ($key) { $key.Dispose() } }
}

function Get-Wtp20TuneOptions {
    foreach ($entry in $script:tuneCatalog.PSObject.Properties) {
        $option=$entry.Value
        [pscustomobject]@{
            Goal=$entry.Name; Id=$option.id; Title=$option.title; Description=$option.description
            Current=(Get-Wtp20CurrentTuneValue $option); Desired=0; Source='HKCU'; Risk=$option.risk
            FindingId=('preference.'+$entry.Name); Confidence='observed-when-present'
            Reversible=$true; RequiresElevation=$false; RestartRequirement='none'; MeasuredImpact='not-measured'
        }
    }
}

function New-Wtp20TunePlan {
    param([ValidateSet('capture','advertising','suggestions')][string[]]$Goals=@())
    $decisions = @(Get-Wtp20TuneOptions | ForEach-Object {
        $decision = if ($_.Goal -notin $Goals) {'not-selected'} elseif ($null -eq $_.Current -or $_.Current -notin @(0,1)) {
            'insufficient-evidence'
        } elseif ($_.Current -eq 0) {'already-configured'} else {'proposed'}
        $_ | Add-Member -NotePropertyName Decision -NotePropertyValue $decision -PassThru
    })
    [pscustomobject]@{SchemaVersion='wtp20.tune-plan/1';Timestamp=[DateTimeOffset]::UtcNow.ToString('o')
        ExecutionScope='explicit-session-or-lab';Decisions=$decisions;Actions=@($decisions | Where-Object Decision -eq 'proposed')}
}

function Save-Wtp20TuneReceipt {
    param($Receipt,[string]$Path)
    $Receipt.Verified=@($Receipt.Items | Where-Object State -eq 'committed').Count
    $Receipt.State=if (@($Receipt.Items | Where-Object State -in @('applying','undoing','recovery-required')).Count) {'recovery-required'}
        elseif ($Receipt.Verified -eq $Receipt.Items.Count) {'committed'}
        elseif ($Receipt.Verified) {'partial'}
        elseif (@($Receipt.Items | Where-Object State -eq 'rolled-back').Count) {'rolled-back'}
        else {'not-verified'}
    Write-Wtp20Json $Path $Receipt
}

function Invoke-Wtp20TunePlan {
    param([Parameter(Mandatory=$true)]$Plan,[switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent
    if ($Plan.SchemaVersion -ne 'wtp20.tune-plan/1') { throw 'unsupported_schema' }
    Assert-Wtp20FreshTimestamp $Plan.Timestamp
    $actions=@($Plan.Actions)
    if (!$actions.Count -or $actions.Count -gt @($script:tuneCatalog.PSObject.Properties).Count) { throw 'no_executable_action' }
    $goals=@(foreach ($action in $actions) {
        $entry=$script:tuneCatalog.PSObject.Properties[[string]$action.Goal]
        if (!$entry -or $action.Id -ne $entry.Value.id -or $action.Current -ne 1 -or $action.Desired -ne 0) { throw 'unknown_tune_action' }
        $entry.Name
    })
    if (@($goals | Select-Object -Unique).Count -ne $goals.Count) { throw 'duplicate_action' }
    $store=Get-Wtp20PowerStore
    Use-Wtp20PowerLock $store {
        $ids=@($actions | ForEach-Object Id)
        $open=@(Get-Wtp20TechnicalHistory | Where-Object Kind -eq 'tune' | ForEach-Object { $_.ActionIds })
        if (@($ids | Where-Object { $_ -in $open }).Count) { throw 'tune_recovery_pending' }
        $fresh=New-Wtp20TunePlan -Goals $goals
        if ($fresh.Actions.Count -ne $goals.Count) { throw 'tune_context_changed' }
        $id=[guid]::NewGuid().ToString()
        $path=Get-Wtp20StatePath ("tune\"+$id+'.json')
        $items=@(foreach ($action in $fresh.Actions) {
            [pscustomobject]@{Id=$action.Id;Goal=$action.Goal;Before=1;Target=0;State='pending';Code=''}
        })
        $receipt=[pscustomobject]@{
            SchemaVersion='wtp20.tune-result/2';Id=$id;Timestamp=[DateTimeOffset]::UtcNow.ToString('o')
            Action='preferences';State='pending';ActionIds=@($items.Id);Items=$items;Verified=0
            Owner=$store.Owner;Machine=$store.Machine
        }
        Save-Wtp20TuneReceipt $receipt $path
        foreach ($item in $items) {
            $option=$script:tuneCatalog.($item.Goal)
            if ((Get-Wtp20CurrentTuneValue $option) -ne $item.Before) {
                $item.State='skipped'
                $item.Code='tune_context_changed'
                Save-Wtp20TuneReceipt $receipt $path
                continue
            }
            $item.State='applying'
            Save-Wtp20TuneReceipt $receipt $path
            try {
                Set-Wtp20TuneValue $option $item.Before $item.Target
                if ((Get-Wtp20CurrentTuneValue $option) -cne $item.Target) { throw 'tune_write_unverified' }
                $item.State='committed'
            } catch {
                $item.State='recovery-required'
                $item.Code=$_.Exception.Message
            }
            Save-Wtp20TuneReceipt $receipt $path
        }
        return $receipt
    }
}

function Undo-Wtp20TuneAction {
    param([Parameter(Mandatory=$true)][guid]$ReceiptId,[Parameter(Mandatory=$true)][string]$ActionId,
        [switch]$PowerLab,[switch]$HostConsent,[switch]$Consent)
    Assert-Wtp20LabConsent -PowerLab:$PowerLab -HostConsent:$HostConsent -Consent:$Consent -AllowOnDomain
    $option=$script:tuneCatalog.PSObject.Properties.Value | Where-Object id -eq $ActionId
    if (!$option) { throw 'unknown_tune_action' }
    $store=Get-Wtp20PowerStore
    Use-Wtp20PowerLock $store {
        $id=$ReceiptId.ToString()
        $path=Get-Wtp20StatePath ("tune\"+$id+'.json')
        $receipt=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($receipt.SchemaVersion -eq 'wtp20.tune-result/1') {
            return Undo-Wtp20OldTuneAction $receipt $ActionId $path
        }
        if ($receipt.SchemaVersion -ne 'wtp20.tune-result/2' -or $receipt.Id -ne $id -or
            $receipt.Owner -ne $store.Owner -or $receipt.Machine -ne $store.Machine) { throw 'invalid_tune_receipt' }
        $item=@($receipt.Items | Where-Object Id -eq $ActionId)
        if ($item.Count -ne 1 -or $item[0].Before -ne 1 -or $item[0].Target -ne 0 -or
            $item[0].State -notin @('applying','committed','recovery-required','undoing','rolled-back')) { throw 'invalid_tune_receipt' }
        $item=$item[0]
        if ($item.State -eq 'rolled-back') { return [pscustomobject]@{ActionId=$ActionId;Status='rolled-back'} }
        $current=Get-Wtp20CurrentTuneValue $option
        if ($current -eq $item.Target) {
            $item.State='undoing'
            Save-Wtp20TuneReceipt $receipt $path
            Set-Wtp20TuneValue $option $item.Target $item.Before
        } elseif ($current -ne $item.Before) { throw 'rollback_context_changed' }
        if ((Get-Wtp20CurrentTuneValue $option) -ne $item.Before) { throw 'tune_rollback_unverified' }
        $item.State='rolled-back'
        $item.Code=''
        Save-Wtp20TuneReceipt $receipt $path
        return [pscustomobject]@{ActionId=$ActionId;Status='rolled-back'}
    }
}

function Undo-Wtp20OldTuneAction($Receipt,[string]$ActionId,[string]$Path) {
    if (!$Receipt.SessionId -or $ActionId -notin @($Receipt.ActionIds)) { throw 'invalid_tune_receipt' }
    Import-Wtp20Component Engine.V18
    if (!(Test-Wtp18Administrator)) { throw 'administrator_required' }
    $current=(Get-Wtp20TuneOptions | Where-Object Id -eq $ActionId).Current
    if ($null -eq $current -or $current -notin @(0,1)) { throw 'rollback_context_changed' }
    if ($current -eq 0) {
        $out=@(Invoke-Wtp18Rollback -SessionId $Receipt.SessionId -ActionId $ActionId -Execute)
        if (@($out | Where-Object Status -eq 'RolledBack').Count -ne 1 -or
            (Get-Wtp20TuneOptions | Where-Object Id -eq $ActionId).Current -ne 1) { throw 'tune_rollback_unverified' }
    }
    $Receipt.ActionIds=@($Receipt.ActionIds | Where-Object {$_ -ne $ActionId})
    $Receipt.State=if ($Receipt.ActionIds.Count) {'partial'} else {'rolled-back'}
    Write-Wtp20Json $Path $Receipt
    return [pscustomobject]@{ActionId=$ActionId;Status='rolled-back'}
}

