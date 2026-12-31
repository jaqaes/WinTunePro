# Loaded in the Engine module (Engine.psm1).
# AUDIT: D-09 - one plan for the preview and the change for the selection operations (Privacy, Appx,
# OEM services, Fast Startup and Renovation from beta 13): the window reads the state of each chosen item, shows it, and sends the SHA-256 of
# that plan with the request. The executor reads the state again with administrator rights and
# refuses a request without a hash, with another hash or with a state that changed since the preview.

function Get-Wtp20SelectionOperations { @('privacy','appx-remove','oem-apply','fast-startup','renovation','legacy-autostart') }

function Read-Wtp20SelectionValue {
    param([string]$Path,[string]$Name)
    $key=$null
    try {
        $hive=if ($Path -like 'HKLM:*') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
        $key=$hive.OpenSubKey($Path.Substring(6),$false)
        if (!$key) { return 'unset' }
        $value=$key.GetValue($Name,$null)
        if ($null -eq $value) { return 'unset' }
        return ('value:'+[Convert]::ToString($value,[Globalization.CultureInfo]::InvariantCulture))
    } catch { return 'no-access' }
    finally { if ($key) { $key.Dispose() } }
}

function Get-Wtp20SelectionItemState {
    # One string per item, stable across processes: what the executor would find before changing it.
    param([ValidateSet('privacy','appx-remove','oem-apply','fast-startup','renovation','legacy-autostart')][string]$Operation,[string]$Id,$Cache)
    switch ($Operation) {
        'privacy' {
            $item=@(Get-Wtp20PrivacyCatalog | Where-Object { $_.Id -eq $Id }) | Select-Object -First 1
            if (!$item) { return 'unknown' }
            return (Read-Wtp20SelectionValue -Path $item.Path -Name $item.Name)
        }
        'fast-startup' {
            # AUDIT: A2-15 - the id names the value and the target (HiberbootEnabled=0 or =1).
            if ($Id -notmatch '^HiberbootEnabled=[01]$') { return 'unknown' }
            return (Read-Wtp20SelectionValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled')
        }
        'renovation' {
            # The diagnosis needs administrator rights; the classic executor reads it again (Renovation.ps1).
            return 'detected'
        }
        'appx-remove' {
            if ($Cache.ContainsKey('appx')) { $installed=$Cache['appx'] } else {
                $installed=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
                foreach ($package in @(Get-AppxPackage -ErrorAction SilentlyContinue)) { [void]$installed.Add([string]$package.Name) }
                $Cache['appx']=$installed
            }
            if ($installed.Contains($Id)) { return 'installed' } else { return 'absent' }
        }
        'oem-apply' {
            $service=Get-Service -Name $Id -ErrorAction SilentlyContinue
            if (!$service) { return 'absent' }
            return ('start:'+[string]$service.StartType)
        }
        'legacy-autostart' {
            # AUDIT: RC4-03 - the state is a digest of the command, so a changed entry is refused.
            if (!$Cache.ContainsKey('legacy')) { $Cache['legacy']=@{}; foreach ($item in @(Get-Wtp20LegacyAutostartItems)) { $Cache['legacy'][$item.Id]=$item.State } }
            if ($Cache['legacy'].ContainsKey($Id.ToLowerInvariant())) { return [string]$Cache['legacy'][$Id.ToLowerInvariant()] } else { return 'absent' }
        }
    }
}

function Get-Wtp20SelectionState {
    param([ValidateSet('privacy','appx-remove','oem-apply','fast-startup','renovation','legacy-autostart')][string]$Operation,[string[]]$Ids)
    $cache=@{}
    @(foreach ($id in @($Ids | Where-Object { $_ } | Sort-Object -Unique)) {
        [pscustomobject]@{Id=[string]$id;State=(Get-Wtp20SelectionItemState -Operation $Operation -Id $id -Cache $cache)}
    })
}

function Get-Wtp20SelectionPlanHash {
    # Order and letter case of the ids do not matter; the state of each item does.
    param([ValidateSet('privacy','appx-remove','oem-apply','fast-startup','renovation','legacy-autostart')][string]$Operation,$Items)
    $lines=@(@($Items) | ForEach-Object { ([string]$_.Id).ToLowerInvariant()+'|'+[string]$_.State } | Sort-Object -Unique -CaseSensitive)
    $text='wtp20.selection/1|'+$Operation+[char]10+($lines -join [char]10)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))).Replace('-','') }
    finally { $sha.Dispose() }
}

function Get-Wtp20RenovationChoiceState {
    param([object[]]$Findings)
    # AUDIT: RC3-03 RC3-12 (P0-03 P1-12) - the undo class and the exact change (services, number of print
    # documents, hosts entries) are part of the approved plan: if they differ when the executor reads the
    # diagnosis again, the repair is refused (selection_plan_changed) instead of doing more than was shown.
    $rows=@(foreach ($finding in @($Findings | Sort-Object Id)) {
        $field={ param([string]$Name) if ($null -ne $finding.PSObject.Properties[$Name]) { [string]$finding.PSObject.Properties[$Name].Value } else { '' } }
        [ordered]@{Id=[string]$finding.Id;Severity=[int]$finding.Severity;OneWay=[bool]$finding.OneWay;Title=[string]$finding.Title
            Reversibility=(& $field 'Reversibility');Kind=(& $field 'Kind');Detail=(& $field 'Detail')
            Targets=@(if ($finding.PSObject.Properties['Targets']) { $finding.Targets | Sort-Object -Unique })
            SeparateConsent=(& $field 'SeparateConsent')}
    })
    ConvertTo-Json -InputObject $rows -Depth 4 -Compress
}

function New-Wtp20SelectionRequest {
    # The window builds the request from the items it showed: ids, their state and the hash.
    param([ValidateSet('privacy','appx-remove','oem-apply','fast-startup','renovation','legacy-autostart')][string]$Operation,$Items)
    $list=@($Items | Where-Object { $_ -and $_.Id })
    @{Ids=@($list | ForEach-Object { [string]$_.Id });Known=@($list | ForEach-Object { [pscustomobject]@{Id=[string]$_.Id;State=[string]$_.State} });PlanHash=(Get-Wtp20SelectionPlanHash -Operation $Operation -Items $list)}
}

function Assert-Wtp20SelectionPlan {
    # The executor side: the hash must match the items sent, and the system must still match them.
    param([ValidateSet('privacy','appx-remove','oem-apply','fast-startup','renovation','legacy-autostart')][string]$Operation,$Argument)
    $hash=[string](Get-Wtp20ArgumentValue $Argument 'PlanHash')
    $known=@(Get-Wtp20ArgumentValue $Argument 'Known')
    if (!$hash -or !$known.Count) { throw 'selection_plan_required' }
    if ((Get-Wtp20SelectionPlanHash -Operation $Operation -Items $known) -cne $hash) { throw 'selection_plan_changed' }
    $ids=@($known | ForEach-Object { [string]$_.Id })
    $sent=@(if ($Operation -eq 'privacy') { Get-Wtp20ArgumentValue $Argument 'Ids' } else { Get-Wtp20ArgumentValue $Argument 'Selection' })
    if ((@($sent | ForEach-Object { ([string]$_).ToLowerInvariant() } | Sort-Object -Unique) -join '|') -cne (@($ids | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique) -join '|')) { throw 'selection_plan_changed' }
    if ($Operation -eq 'privacy' -and (Test-Wtp20ForeignAdmin)) {
        # AUDIT: D-08 P0-09 - per-user switches change only in the owner's own account; the elevated
        # account of another administrator would write its own HKCU.
        $userItems=@(Get-Wtp20PrivacyCatalog | Where-Object { $_.Id -in $ids -and $_.Path -like 'HKCU:*' })
        if ($userItems.Count) { throw 'foreign_admin_user_scope' }
    }
    # AUDIT: A2-03 - Renovation findings are read again by the classic executor with administrator rights.
    if ($Operation -eq 'renovation') { return }
    if ($Operation -eq 'fast-startup' -and $ids.Count -ne 1) { throw 'selection_plan_changed' }
    $now=Get-Wtp20SelectionState -Operation $Operation -Ids $ids
    if ((Get-Wtp20SelectionPlanHash -Operation $Operation -Items $now) -cne $hash) { throw 'selection_plan_changed' }
}
