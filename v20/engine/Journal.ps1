# Part of the WinTunePro.Engine.V18 module, loaded by v20\engine\Engine.Load.ps1: session journal and manifest files.
function New-Wtp18JournalFile {
    param([Parameter(Mandatory=$true)][string]$Path, [Parameter(Mandatory=$true)][string]$SessionId, [Alias('Profile')][string]$ProfileName = '')
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    if ($null -eq $identity -or $null -eq $identity.User) {
        throw 'Cannot create a rollback journal because the current Windows identity SID is unavailable.'
    }
    $journal = [ordered]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        SessionId=$SessionId
        Profile=$ProfileName
        UserSid=[string]$identity.User.Value
        UserName=[string]$identity.Name
        CreatedAt=(Get-Date).ToString('o')
        UpdatedAt=(Get-Date).ToString('o')
        Entries=@()
        Summary=[ordered]@{ Total=0; BackedUp=0; PartiallyApplied=0; Applied=0; Verified=0; AlreadyCompliant=0; Failed=0; Skipped=0; UserExcluded=0; ConsentSkipped=0; OtherSkipped=0; Blocked=0; RolledBack=0; RollbackFailed=0; InterruptedBackups=0 }
    }
    Write-Wtp18Json -Path $Path -InputObject $journal -Depth 30 | Out-Null
    return [pscustomobject]$journal
}

function Update-Wtp18JournalSummary {
    param([Parameter(Mandatory=$true)]$Journal)
    $summary = [ordered]@{ Total=0; BackedUp=0; PartiallyApplied=0; Applied=0; Verified=0; AlreadyCompliant=0; Failed=0; Skipped=0; UserExcluded=0; ConsentSkipped=0; OtherSkipped=0; Blocked=0; RolledBack=0; RollbackFailed=0; InterruptedBackups=0 }
    foreach ($entry in @($Journal.Entries)) {
        $summary.Total++
        switch ([string]$entry.ApplyStatus) {
            'BackedUp' { $summary.BackedUp++ }
            'PartiallyApplied' { $summary.PartiallyApplied++ }
            'Applied' { $summary.Applied++ }
            'Verified' { $summary.Verified++ }
            'Failed' { $summary.Failed++ }
            'Skipped' {
                $summary.Skipped++
                if (([string]$entry.VerifyStatus -eq 'Verified') -and ([string]$entry.Error -like 'No change required;*')) {
                    $summary.AlreadyCompliant++
                } elseif (([string]$entry.Error -like 'Skipped by selective apply exclude filter*') -or ([string]$entry.Error -like 'Skipped by selective apply include filter*')) {
                    $summary.UserExcluded++
                } elseif ([string]$entry.Error -like '*requires consent*') {
                    $summary.ConsentSkipped++
                } else {
                    $summary.OtherSkipped++
                }
            }
            'Blocked' { $summary.Blocked++ }
        }
        if (([string]$entry.ApplyStatus) -eq 'BackedUp' -and $entry.PSObject.Properties['BeforeState']) { $summary.InterruptedBackups++ }
        switch ([string]$entry.RollbackStatus) {
            'RolledBack' { $summary.RolledBack++ }
            'RollbackFailed' { $summary.RollbackFailed++ }
        }
    }
    $Journal.Summary = $summary
    $Journal.UpdatedAt = (Get-Date).ToString('o')
    return $Journal
}

function Add-Wtp18JournalEntry {
    param([Parameter(Mandatory=$true)][string]$JournalPath, [Parameter(Mandatory=$true)]$Entry)
    if (-not (Test-Path -LiteralPath $JournalPath)) { throw ('journal file not found: ' + $JournalPath) }
    if ($Entry.PSObject.Properties['DesiredState'] -and $Entry.PSObject.Properties['VerifyStatus']) {
        $result=if ($Entry.RollbackStatus -eq 'RolledBack') {'RolledBack'} else {$Entry.VerifyStatus}
        Set-WtpEvidence $Entry $Entry.BeforeState $Entry.DesiredState $Entry.AfterState $result ([string]$Entry.Error)
    }
    $journal = Read-Wtp18Json -Path $JournalPath
    $entries = New-Object System.Collections.Generic.List[object]
    foreach ($e in @($journal.Entries)) { [void]$entries.Add($e) }
    [void]$entries.Add($Entry)
    $journal.Entries = @($entries.ToArray())
    $journal = Update-Wtp18JournalSummary -Journal $journal
    Write-Wtp18Json -Path $JournalPath -InputObject $journal -Depth 40 | Out-Null
    return $Entry
}

function Set-Wtp18JournalEntry {
    param([Parameter(Mandatory=$true)][string]$JournalPath, [Parameter(Mandatory=$true)]$Entry)
    if (-not $Entry.PSObject.Properties['EntryId']) { throw 'journal entry missing EntryId' }
    if ($Entry.PSObject.Properties['DesiredState'] -and $Entry.PSObject.Properties['VerifyStatus']) {
        $result=if ($Entry.RollbackStatus -eq 'RolledBack') {'RolledBack'} else {$Entry.VerifyStatus}
        Set-WtpEvidence $Entry $Entry.BeforeState $Entry.DesiredState $Entry.AfterState $result ([string]$Entry.Error)
    }
    $journal = Read-Wtp18Json -Path $JournalPath
    $entries = New-Object System.Collections.Generic.List[object]
    $found = $false
    foreach ($e in @($journal.Entries)) {
        if ($e.PSObject.Properties['EntryId'] -and ([string]$e.EntryId) -eq ([string]$Entry.EntryId)) {
            [void]$entries.Add($Entry)
            $found = $true
        } else {
            [void]$entries.Add($e)
        }
    }
    if (-not $found) { [void]$entries.Add($Entry) }
    $journal.Entries = @($entries.ToArray())
    $journal = Update-Wtp18JournalSummary -Journal $journal
    Write-Wtp18Json -Path $JournalPath -InputObject $journal -Depth 40 | Out-Null
    return $Entry
}


function New-Wtp18JournalEntryObject {
    param(
        [Parameter(Mandatory=$true)][string]$SessionId,
        [Parameter(Mandatory=$true)]$Action,
        [string]$ApplyStatus = 'Planned',
        $BeforeState = $null,
        $DesiredState = $null,
        [string]$ErrorMessage = ''
    )
    return [pscustomobject]@{
        EntryId=[System.Guid]::NewGuid().ToString('N')
        SessionId=$SessionId
        ActionId=[string]$Action.id
        Type=[string]$Action.type
        Category=[string]$Action.category
        Risk=[string]$Action.risk
        Rollback=[string]$Action.rollback
        RequiresRestart=[bool]$Action.requiresRestart
        StartedAt=(Get-Date).ToString('o')
        CompletedAt=$null
        ApplyStatus=$ApplyStatus
        VerifyStatus='NotRun'
        RollbackStatus='NotRun'
        RollbackAt=$null
        RollbackError=$null
        BeforeState=$BeforeState
        DesiredState=$DesiredState
        AfterState=$null
        Error=$ErrorMessage
    }
}

function New-Wtp18Manifest {
    param(
        [Parameter(Mandatory=$true)][string]$SessionId,
        [Alias('Profile')][string]$ProfileName = '',
        [string]$ScanPath = '',
        [string]$PlanPath = '',
        [string]$JournalPath = '',
        [string]$AfterScanPath = '',
        [string]$DiffPath = '',
        [string]$PostOptimizeVerdictPath = '',
        [string]$OutputPath = '',
        [bool]$PreviewOnly = $true
    )
    $coverage = [ordered]@{ Full=0; Partial=0; Manual=0; None=0 }
    if (-not [string]::IsNullOrWhiteSpace($PlanPath) -and (Test-Path -LiteralPath $PlanPath)) {
        try {
            $plan = Read-Wtp18Json -Path $PlanPath
            foreach ($item in @($plan.Items)) {
                if ([string]$item.Status -eq 'Planned') {
                    switch (([string]$item.Rollback).ToLowerInvariant()) {
                        'full' { $coverage.Full++ }
                        'partial' { $coverage.Partial++ }
                        'manual' { $coverage.Manual++ }
                        default { $coverage.None++ }
                    }
                }
            }
        } catch { $null = $_ }
    }
    $manifest = [ordered]@{
        SchemaVersion=$script:Wtp18SchemaVersion
        SessionId=$SessionId
        CreatedAt=(Get-Date).ToString('o')
        Profile=$ProfileName
        Engine='WinTunePro.Engine.V18'
        PreviewOnly=[bool]$PreviewOnly
        ScanPath=$ScanPath
        PlanPath=$PlanPath
        JournalPath=$JournalPath
        AfterScanPath=$AfterScanPath
        DiffPath=$DiffPath
        Journal=@()
        RollbackCoverage=$coverage
    }
    if (-not [string]::IsNullOrWhiteSpace($JournalPath) -and (Test-Path -LiteralPath $JournalPath)) {
        try { $journal = Read-Wtp18Json -Path $JournalPath; $manifest.Journal = @($journal.Entries) } catch { $null = $_ }
    }
    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) { Write-Wtp18Json -Path $OutputPath -InputObject $manifest -Depth 40 | Out-Null }
    return [pscustomobject]$manifest
}
