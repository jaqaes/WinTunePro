# AUDIT: F-02 - settings that a Windows update (or anything else) put back after WinTunePro changed
# them. Checked once at start: the Windows build (CurrentBuild.UBR) against the last run, then every
# verified, not rolled back change from the v18 journals against the system now. This file only
# reads; re-applying goes through the normal preview, the typed consent and a new journaled session.
# Loaded inside Engine.psm1.

function Get-Wtp20WindowsBuildRevision {
    # AUDIT: N2 - CurrentBuild.UBR as text for the drift check; Appearance.ps1 keeps Get-Wtp20WindowsBuild (a number).
    $p=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    $ubr=if ($p.PSObject.Properties['UBR']) { [int]$p.UBR } else { 0 }
    return ('{0}.{1}' -f [string]$p.CurrentBuild,$ubr)
}

function Get-Wtp20DriftBaselinePath { Get-Wtp20StatePath 'drift\last-run.json' }

function Get-Wtp20DriftAppliedEntries {
    # The newest change per action decides: a later rollback or a later change of the same action
    # replaces an older entry. Only registry, service and scheduled-task changes are watched.
    param([string[]]$Roots)
    Import-Wtp20Component Engine.V18
    if (!$Roots) {
        $Roots=@((Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'WinTunePro\runs\v18'),
            (Join-Path (Get-Wtp20OwnerLocalAppData) 'WinTunePro\runs\v18'))
    }
    $sessions=@(foreach ($root in @($Roots)) {
        if (!(Test-Path -LiteralPath $root -PathType Container)) { continue }
        try { Get-Wtp18RecoverySessions -ProjectRoot $script:projectRoot -ReadRoot $root | Where-Object { $_.HasJournal -and !$_.Damaged -and !$_.PreviewOnly } }
        catch { continue }
    }) | Sort-Object @{Expression={[long]$_.CreatedSort};Descending=$true}
    $seen=@{}
    $out=New-Object System.Collections.Generic.List[object]
    foreach ($session in $sessions) {
        $journal=$null
        try { $journal=Get-Content -LiteralPath $session.JournalPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
        foreach ($entry in @($journal.Entries | Sort-Object @{Expression={[string]$_.CompletedAt};Descending=$true})) {
            $id=[string]$entry.ActionId
            if (!$id -or [string]$entry.ApplyStatus -ne 'Verified' -or $seen.ContainsKey($id)) { continue }
            $seen[$id]=$true
            if ([string]$entry.RollbackStatus -eq 'RolledBack') { continue }
            if (([string]$entry.Type).ToLowerInvariant() -notin @('registry','service','scheduledtask')) { continue }
            [void]$out.Add([pscustomobject]@{ActionId=$id;SessionId=[string]$session.SessionId;CompletedAt=[string]$entry.CompletedAt
                BeforeState=@($entry.BeforeState)})
        }
    }
    return @($out.ToArray())
}

function Get-Wtp20DriftReport {
    # -Record writes the current build as the new baseline after the check.
    param([ValidateSet('pl','en')][string]$Language='pl',[switch]$Record,[string[]]$Roots,[string]$BaselinePath)
    if (!$BaselinePath) { $BaselinePath=Get-Wtp20DriftBaselinePath }
    $build=Get-Wtp20WindowsBuildRevision
    $previous=''
    if (Test-Path -LiteralPath $BaselinePath -PathType Leaf) {
        try { $previous=[string](Get-Content -LiteralPath $BaselinePath -Raw -Encoding UTF8 | ConvertFrom-Json).Build } catch { $previous='' }
    }
    $firstRun=!$previous
    $changed=($previous -and $previous -cne $build)
    $items=@()
    $checked=0
    if ($firstRun -or $changed) {
        Import-Wtp20Component Engine.V18
        $catalog=@{}
        foreach ($action in @(Import-Wtp18Actions -ProjectRoot $script:projectRoot)) { $catalog[[string]$action.id]=$action }
        $domain=$false
        try { $domain=[bool](Test-Wtp20DomainMember) } catch { $domain=$false }
        $items=@(foreach ($entry in @(Get-Wtp20DriftAppliedEntries -Roots $Roots)) {
            $action=$catalog[$entry.ActionId]
            if (!$action) { continue }
            $checked++
            $verified=$false
            try { $verified=[bool](Test-Wtp18ActionVerified -Action $action).Verified } catch { $verified=$false }
            if ($verified) { continue }
            $title=if ($action.PSObject.Properties['title'] -and $action.title.PSObject.Properties[$Language]) { [string]$action.title.$Language } else { $entry.ActionId }
            [pscustomobject]@{Id=$entry.ActionId;Title=$title;SessionId=$entry.SessionId;ChangedAt=$entry.CompletedAt
                Was=(Format-Wtp20PlanState -Action $action -Language $Language -States $entry.BeforeState)
                Now=(Format-Wtp20PlanState -Action $action -Language $Language)
                WillSet=(Format-Wtp20PlanState -Action $action -Language $Language -Desired)
                Risk=$(if ([string]$action.risk) { [string]$action.risk } else { 'medium' })
                Eligible=!$domain}
        })
    }
    if ($Record) { Write-Wtp20Json $BaselinePath ([ordered]@{Build=$build;CheckedAt=[DateTimeOffset]::UtcNow.ToString('o')}) }
    [pscustomobject]@{SchemaVersion='wtp20.drift/1';Build=$build;PreviousBuild=$previous;BuildChanged=[bool]$changed;FirstRun=[bool]$firstRun
        Checked=$checked;Items=@($items)}
}

function Format-Wtp20DriftRow {
    # The three columns: what Windows had before WinTunePro, what it has now, what WinTunePro will set.
    param([Parameter(Mandatory=$true)]$Item,[ValidateSet('pl','en')][string]$Language='pl')
    $l=if ($Language -eq 'pl') { @{Was='było';Now='teraz';Will='ustawi'} } else { @{Was='was';Now='now';Will='will set'} }
    '{0} [{1}]{5}  {2}: {6}  ·  {3}: {7}  ·  {4}: {8}' -f $Item.Title,$Item.Id,$l.Was,$l.Now,$l.Will,[Environment]::NewLine,$Item.Was,$Item.Now,$Item.WillSet
}
