# AUDIT: U19-EXT - Extension Manager on the Library page. Checks and changes run in the window worker
# (Invoke-WtpExtensionOp); each step that needs the user (install, permissions, apply) continues after it.
$script:extPermissionText=@{'read:performance'='uPermPerformance';'read:power'='uPermPower';'read:services'='uPermServices'
    'read:startup'='uPermStartup';'read:hardware'='uPermHardware';'read:registry'='uPermRegistry';'read:processes'='uPermProcesses'
    'profile:preview'='uPermPreview';'profile:apply'='uPermApply'}
function Get-UExtLanguage { $script:windowState.lang.Substring(0,2) }
function Get-UExtName($Value) {
    if ($null -eq $Value) { return '' }
    $language=Get-UExtLanguage
    if ($Value.PSObject.Properties[$language]) { return [string]$Value.$language }
    return [string]$Value.en
}
function Format-UExtPermissions([object[]]$Permissions) {
    @($Permissions | ForEach-Object { '• '+$_+' — '+[string]$script:windowState.t.($script:extPermissionText[[string]$_]) }) -join [Environment]::NewLine
}
function Format-UExtSummary($Summary) {
    $t=$script:windowState.t
    $m=$Summary.Manifest
    $lines=@(
        (Get-UExtName $m.name)+' '+$m.version+' · '+$m.author
        $(if ($m.PSObject.Properties['description']) { Get-UExtName $m.description })
        ($t.uExtCompat -f $m.requires.wintunepro.min,$m.requires.wintunepro.max)
        $t.uExtPermissions
        (Format-UExtPermissions $Summary.Permissions)
        ($t.uExtContent -f @($Summary.Profiles).Count,@($Summary.Recipes).Count)
    )
    foreach ($p in @($Summary.Profiles)) { $lines+=('  '+$t.uExtProfile+': '+(Get-UExtName $p.name)+' ('+$p.base+')') }
    foreach ($r in @($Summary.Recipes)) { $lines+=('  '+$t.uExtRecipe+': '+(Get-UExtName $r.name)+' · '+@($r.steps).Count) }
    $lines+=('SHA-256 '+$Summary.Sha256)
    (@($lines | Where-Object { $_ }) -join [Environment]::NewLine)
}
function Update-UExtensions {
    $u=$script:windowState.ultimate
    $t=$script:windowState.t
    try { $u.ExtList=@(Get-WtpExtensions) } catch { $u.ExtList=@(); $u.ExtOutput.Text=Power-Message $_.Exception.Message }
    $index=$u.uExtInstalled.SelectedIndex
    $u.uExtInstalled.ItemsSource=@(if ($u.ExtList.Count) {
        $u.ExtList | ForEach-Object {
            $name=if ($_.Summary) { Get-UExtName $_.Summary.Manifest.name } else { $_.Id }
            $name+' '+$_.Version+' · '+[string]$t.('uExtState_'+$_.Status)
        }
    } else { $t.uExtNone })
    $u.uExtInstalled.SelectedIndex=[Math]::Max(0,[Math]::Min($index,$u.ExtList.Count-1))
    $u.ExtItems=@(foreach ($row in @($u.ExtList | Where-Object Status -eq 'enabled')) {
        foreach ($p in @($row.Summary.Profiles)) { [pscustomobject]@{Kind='profile';Id=$row.Id;Item=$p.id;Title=$t.uExtProfile+': '+(Get-UExtName $p.name)+' · '+(Get-UExtName $row.Summary.Manifest.name)} }
        foreach ($r in @($row.Summary.Recipes)) { [pscustomobject]@{Kind='recipe';Id=$row.Id;Item=$r.id;Title=$t.uExtRecipe+': '+(Get-UExtName $r.name)+' · '+(Get-UExtName $row.Summary.Manifest.name)} }
    })
    $u.uExtItems.ItemsSource=@(if ($u.ExtItems.Count) { $u.ExtItems | ForEach-Object Title } else { $t.uExtNoItems })
    $u.uExtItems.SelectedIndex=0
    Show-UExtDetail
}
function Get-UExtSelected {
    $u=$script:windowState.ultimate
    if (!$u.ExtList.Count -or $u.uExtInstalled.SelectedIndex -lt 0) { throw 'ext_missing' }
    $u.ExtList[$u.uExtInstalled.SelectedIndex]
}
function Get-UExtItem {
    $u=$script:windowState.ultimate
    if (!$u.ExtItems.Count -or $u.uExtItems.SelectedIndex -lt 0) { throw 'ext_no_items' }
    $u.ExtItems[$u.uExtItems.SelectedIndex]
}
function Show-UExtDetail {
    $u=$script:windowState.ultimate
    if (!$u.ExtList.Count -or $u.uExtInstalled.SelectedIndex -lt 0) { $u.ExtDetail.Text=$script:windowState.t.uExtHowTo; return }
    $row=$u.ExtList[$u.uExtInstalled.SelectedIndex]
    $u.ExtDetail.Text=if ($row.Summary) { Format-UExtSummary $row.Summary } else { (Power-Message $row.Code)+[Environment]::NewLine+'SHA-256 '+$row.Sha256 }
    $u.Labels['uExtToggle'].Content=if ($row.Status -eq 'enabled') { $script:windowState.t.uExtDisable } else { $script:windowState.t.uExtEnable }
}
function Start-UExt([string]$Op,[hashtable]$Data,[string]$Next='') {
    $u=$script:windowState.ultimate
    if ($script:windowState.extraWorker -or $script:windowState.worker -or $script:windowState.powerWorker -or $script:windowState.flowWorker -or $script:windowState.suiteWorker) {
        $u.ExtOutput.Text=$script:windowState.t.uBusy; return
    }
    $u.ExtNext=$Next
    $u.ExtOutput.Text=$script:windowState.t.uReading
    Start-Extra 'ext' @{Op=$Op;Data=$Data;Language=(Get-UExtLanguage)} 'ext'
}
function Show-UExtResult($Envelope) {
    # Called by Show-ExtraResult; anything that needs a dialog waits for Resume-UExtension.
    $u=$script:windowState.ultimate
    $t=$script:windowState.t
    $u.ExtPending=$Envelope
    $r=$Envelope.Result
    switch ([string]$Envelope.Op) {
        'offer' { $u.ExtOutput.Text=Format-UExtSummary $r }
        'install' { $u.ExtOutput.Text=$(if ($r.Action -eq 'same') { $t.uExtSame } else { $t.uExtInstalledNow -f $r.Id,$r.Version }) }
        'check' { $u.ExtOutput.Text=$(if ($r -and $r.Summary) { Format-UExtSummary $r.Summary } else { Power-Message $(if ($r) { $r.Code } else { 'ext_missing' }) }) }
        'enable' { $u.ExtOutput.Text=$t.uExtEnabledNow }
        'disable' { $u.ExtOutput.Text=$t.uExtDisabledNow }
        'remove' { $u.ExtOutput.Text=$t.uExtRemovedNow }
        'export' { $u.ExtOutput.Text=$t.uExtExportedNow -f $Envelope.Data.Path,$r }
        'pack' { $u.ExtOutput.Text=$t.uExtPacked -f $r.Path,$r.Id,$r.Version,$r.Sha256 }
        'review' {
            $u.ExtReview=$r
            $lines=@($r.Items | Where-Object Eligible | ForEach-Object { Format-Wtp20PlanRow -Item $_ -Language $r.Language })
            $excluded=@($r.Items | Where-Object { !$_.Eligible -and $_.Reason -eq $t.uExtExcluded } | ForEach-Object Id)
            $u.ExtOutput.Text=($t.profilePlanned -f $r.Profile,$r.EligibleCount)+[Environment]::NewLine+($lines -join [Environment]::NewLine)+
                $(if ($excluded.Count) { [Environment]::NewLine+$t.uExtExcluded+': '+($excluded -join ', ') })+
                $(if (!$r.CanApply) { [Environment]::NewLine+$t.uExtPreviewOnly })
        }
        'recipe' { $u.ExtOutput.Text=$r.Text }
    }
    if ($Envelope.Op -in @('install','enable','disable','remove')) { Update-UExtensions }
}
function Resume-UExtension {
    $u=$script:windowState.ultimate
    $t=$script:windowState.t
    $envelope=$u.ExtPending; $next=$u.ExtNext
    $u.ExtPending=$null; $u.ExtNext=''
    if (!$envelope -or !$next) { return }
    $r=$envelope.Result
    if ($next -eq 'install' -and $envelope.Op -eq 'offer') {
        if ($r.Action -eq 'same') { $u.ExtOutput.Text=$t.uExtSame; return }
        $question=$(if ($r.Action -eq 'upgrade') { $t.uExtAskUpgrade } else { $t.uExtAskInstall })+[Environment]::NewLine+[Environment]::NewLine+(Format-UExtSummary $r)
        if ((Show-RcMessage $question $t.uExt 'YesNo') -ne 'Yes') { return }
        Start-UExt 'install' @{Path=$envelope.Data.Path;Sha256=$r.Sha256}
    } elseif ($next -eq 'enable' -and $envelope.Op -eq 'check') {
        if (!$r -or $r.Status -notin @('enabled','disabled')) { return }
        # AUDIT: U19-EXT - turning an extension on grants the permissions it declares: shown, then typed YES.
        $decision=Show-Wtp20DecisionDialog -Title $t.uExt -Message ($t.uExtAskEnable+[Environment]::NewLine+[Environment]::NewLine+(Format-UExtSummary $r.Summary)) -Word 'YES'
        if ($decision.Accepted) { Start-UExt 'enable' @{Id=$r.Id;Sha256=$r.Sha256} }
    } elseif ($next -eq 'apply' -and $envelope.Op -eq 'review') { Confirm-UExtApply }
}
function Confirm-UExtApply {
    $u=$script:windowState.ultimate
    $t=$script:windowState.t
    try {
        $item=Get-UExtItem
        $review=$u.ExtReview
        if (!$review -or $review.ExtensionId -cne $item.Id -or $review.ExtensionProfile -cne $item.Item -or $review.Language -ne (Get-UExtLanguage) -or
            [DateTimeOffset]::UtcNow-[DateTimeOffset]::Parse($review.ReviewedAt) -gt [TimeSpan]::FromMinutes(10)) {
            Start-UExt 'review' @{Id=$item.Id;Item=$item.Item} 'apply'; return
        }
        if (!$review.CanApply) { throw 'ext_preview_only' }
        if (!(Test-HostExecution)) { throw 'uEnable' }
        if ($script:windowState.domainReadOnly) { throw 'domain_read_only' }
        $items=@($review.Items | Where-Object Eligible | ForEach-Object { [pscustomobject]@{Id=$_.Id;Selected=$_.Selected;Title=(Format-Wtp20PlanRow -Item $_ -Language $review.Language)} })
        if (!$items.Count) { $u.ExtOutput.Text=$t.profileNothing; return }
        $decision=Show-Wtp20DecisionDialog -Title $t.profileApply -Message (($t.uExtApplyHead -f $review.ExtensionId,$review.Profile)+[Environment]::NewLine+$t.profileSelect) -Word 'YES' -Items $items
        if (!$decision.Accepted -or !$decision.Selected.Count) { return }
        $selected=@($decision.Selected)
        $u.ExtApplying=@{Id=$review.ExtensionId;Item=$review.ExtensionProfile}
        Start-Extra 'apply' @{Review=$review;SelectedId=$selected;PlanHash=(Get-Wtp20ProfilePlanHash -Review $review -SelectedId $selected)} 'ext'
    } catch { $u.ExtOutput.Text=Power-Message $_.Exception.Message }
}
function Show-UExtApplied([string]$Message,$Result) {
    $u=$script:windowState.ultimate
    $u.ExtOutput.Text=$Message
    $u.ExtReview=$null
    if ($u.ExtApplying -and $Result.SessionId) { try { Add-WtpExtEvent 'extApplied' $u.ExtApplying.Id ($u.ExtApplying.Item+' · '+$Result.SessionId) } catch { $null=$_ } }
    $u.ExtApplying=$null
}
function Install-UExtensions {
    $u=$script:windowState.ultimate
    $u.ExtList=@(); $u.ExtItems=@(); $u.ExtPending=$null; $u.ExtNext=''; $u.ExtReview=$null; $u.ExtApplying=$null
    $p=New-UGroup 'suiteLibrary' 'uExt' 'uExtHelp'
    Add-UInput $p 'uExtInstalled' '' @('—')
    Add-UOutput $p 'ExtDetail'
    $row=New-Object Windows.Controls.WrapPanel
    [void]$p.Children.Add($row)
    Add-UButton $row 'uExtImport' {
        $picker=New-Object Microsoft.Win32.OpenFileDialog
        $picker.Filter='WinTunePro extension|*.json'
        if ($picker.ShowDialog($w)) { Start-UExt 'offer' @{Path=$picker.FileName} 'install' }
    }
    Add-UButton $row 'uExtToggle' {
        $u=$script:windowState.ultimate
        try {
            $row=Get-UExtSelected
            if ($row.Status -eq 'enabled') { Start-UExt 'disable' @{Id=$row.Id} }
            else { Start-UExt 'check' @{Id=$row.Id} 'enable' }
        } catch { $u.ExtOutput.Text=Power-Message $_.Exception.Message }
    }
    Add-UButton $row 'uExtExport' {
        $u=$script:windowState.ultimate
        try {
            $row=Get-UExtSelected
            $picker=New-Object Microsoft.Win32.SaveFileDialog
            $picker.Filter='WinTunePro extension|*.json'
            $picker.FileName=$row.Id+'-'+$row.Version+'.json'
            if ($picker.ShowDialog($w)) { Start-UExt 'export' @{Id=$row.Id;Path=$picker.FileName} }
        } catch { $u.ExtOutput.Text=Power-Message $_.Exception.Message }
    }
    Add-UButton $row 'uExtRemove' {
        $u=$script:windowState.ultimate
        try {
            $row=Get-UExtSelected
            if ((Show-RcMessage ($script:windowState.t.uExtAskRemove -f $row.Id) $script:windowState.t.uExt 'YesNo') -eq 'Yes') { Start-UExt 'remove' @{Id=$row.Id} }
        } catch { $u.ExtOutput.Text=Power-Message $_.Exception.Message }
    }
    Add-UButton $row 'uExtHistory' {
        $u=$script:windowState.ultimate
        try {
            $lines=@(Get-WtpExtHistory | Select-Object -Last 50 | ForEach-Object { ([string]$_.Time)+' · '+(Power-Message ([string]$_.Code))+' · '+$_.Id+' '+$_.Detail })
            [array]::Reverse($lines)
            $u.ExtOutput.Text=if ($lines.Count) { $lines -join [Environment]::NewLine } else { $script:windowState.t.uEmpty }
        } catch { $u.ExtOutput.Text=$script:windowState.t.uUnreadable }
    }
    Add-UButton $row 'uExtPack' {
        $open=New-Object Microsoft.Win32.OpenFileDialog
        $open.Filter='manifest.json|*.json'
        if (!$open.ShowDialog($w)) { return }
        $save=New-Object Microsoft.Win32.SaveFileDialog
        $save.Filter='WinTunePro extension|*.json'
        $save.FileName=[IO.Path]::GetFileNameWithoutExtension($open.FileName)+'.wtpext.json'
        if ($save.ShowDialog($w)) { Start-UExt 'pack' @{Path=$open.FileName;Output=$save.FileName} }
    }
    Add-UButton $row 'uExtDocs' {
        $doc=Join-Path (Split-Path -Parent $PSScriptRoot) 'docs\EXTENSIONS.md'
        $script:windowState.ultimate.ExtOutput.Text=$doc
        if ([IO.File]::Exists($doc)) { Start-Process -FilePath (Join-Path ([Environment]::SystemDirectory) 'notepad.exe') -ArgumentList ('"'+$doc+'"') }
    }
    Add-UInput $p 'uExtItems' '' @('—')
    $run=New-Object Windows.Controls.WrapPanel
    [void]$p.Children.Add($run)
    Add-UButton $run 'uExtPreview' {
        $u=$script:windowState.ultimate
        try { $item=Get-UExtItem; if ($item.Kind -ne 'profile') { throw 'ext_not_profile' }; Start-UExt 'review' @{Id=$item.Id;Item=$item.Item} }
        catch { $u.ExtOutput.Text=Power-Message $_.Exception.Message }
    }
    Add-UButton $run 'uExtApply' {
        $u=$script:windowState.ultimate
        try { if ((Get-UExtItem).Kind -ne 'profile') { throw 'ext_not_profile' }; Confirm-UExtApply }
        catch { $u.ExtOutput.Text=Power-Message $_.Exception.Message }
    }
    Add-UButton $run 'uExtRun' {
        $u=$script:windowState.ultimate
        try { $item=Get-UExtItem; if ($item.Kind -ne 'recipe') { throw 'ext_not_recipe' }; Start-UExt 'recipe' @{Id=$item.Id;Item=$item.Item} }
        catch { $u.ExtOutput.Text=Power-Message $_.Exception.Message }
    }
    Add-UOutput $p 'ExtOutput'
    $u.uExtInstalled.Add_SelectionChanged({ try { Show-UExtDetail } catch { $null=$_ } })
}
