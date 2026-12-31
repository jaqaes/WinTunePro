# Window part for the WinTunePro 19 functions restored in beta 13: the Appx sets, Fast Startup and the
# guided Renovation. Loaded by App.Events.ps1 after SuiteUi.ps1; it uses the same suite worker and the
# same consent dialogs. AUDIT: A2-03 A2-06 A2-12 A2-15 D-09 - every change has a preview, a consent, a plan hash and an undo.

function New-Wtp20AppxPresetPicker {
    # The Appx set only pre-ticks the choice list; the user can untick every item.
    $picker=New-Object System.Windows.Controls.ComboBox
    $picker.DisplayMemberPath='Text'
    $picker.Width=300
    $picker.HorizontalAlignment='Left'
    $picker.Margin=(Thick 0 8 8 0)
    $script:windowState.appxPreset=$picker
    return $picker
}

function Update-Wtp20ToolsLabels {
    if ($script:windowState.ui.ContainsKey('Help')) { $script:windowState.ui.Help.ToolTip=$script:windowState.t.helpButton }
    if ($script:windowState.appxPreset) {
        $index=[Math]::Max(0,$script:windowState.appxPreset.SelectedIndex)
        $script:windowState.appxPreset.ItemsSource=@(foreach ($id in @((Get-Wtp20AppxPresets).Keys)) {
            [pscustomobject]@{Id=[string]$id;Text=[string]$script:windowState.t.('appxPreset_'+$id)}
        })
        $script:windowState.appxPreset.SelectedIndex=$index
    }
}

function Set-Wtp20AppxPresetTicks($Choices) {
    $id=if ($script:windowState.appxPreset -and $script:windowState.appxPreset.SelectedItem) { [string]$script:windowState.appxPreset.SelectedItem.Id } else { 'manual' }
    $names=@((Get-Wtp20AppxPresets)[$id])
    foreach ($choice in @($Choices)) { $choice.Selected=([string]$choice.Id -in $names) }
}

function Start-Wtp20ToolsChange([string]$Page,[string]$Op,$Arg) {
    $out=$script:windowState.ui['suiteOut_'+$Page]
    if ($Op -eq 'fast-startup') {
        # AUDIT: A2-15 D-09 - the consent shows the value now and after; the executor refuses another value.
        $target=[int]$Arg
        $items=@(Get-Wtp20SelectionState -Operation fast-startup -Ids @('HiberbootEnabled='+$target))
        $now=switch ([string]$items[0].State) { 'value:0' { $script:windowState.t.fastStartupStateOff } 'value:1' { $script:windowState.t.fastStartupStateOn } 'unset' { $script:windowState.t.fastStartupStateUnset } default { $script:windowState.t.fastStartupStateUnknown } }
        $after=if ($target -eq 1) { $script:windowState.t.fastStartupStateOn } else { $script:windowState.t.fastStartupStateOff }
        $title=if ($target -eq 1) { $script:windowState.t.fastStartupOn } else { $script:windowState.t.fastStartupOff }
        if (!(Request-Wtp20Word $title ($script:windowState.t.fastStartupConsent -f $now,$after))) { return }
        Start-Wtp20SuiteWorker $Page 'fast-startup' (New-Wtp20SelectionRequest -Operation fast-startup -Items $items) $true
        return
    }
    if ($Op -eq 'renovation') {
        # The diagnosis first (worker, UAC); the choice opens when it ends (Complete-Wtp20Suite).
        if ((Get-Wtp20RestorePointPolicy).DisableSR) { $out.Text=$script:windowState.t.restore_point_policy; return }
        $script:windowState.renovationMode=[string]$Arg
        Start-Wtp20SuiteWorker $Page 'renovation-diagnose' $null $false
    }
}

function Show-Wtp20RenovationChoice([string]$Page,$Result) {
    # One row per repair (several findings can share one repair); the mode decides what starts ticked.
    $mode=[string]$script:windowState.renovationMode
    $script:windowState.renovationMode=''
    $findings=@($Result.Renovation.Findings)
    if (!$findings.Count) { return }
    # AUDIT: RC3-08 RC3-12 RC3-03 (P1-08 P1-12 P0-03) - each row says whether it can be undone and what
    # exactly changes. Basic ticks only fully reversible fault repairs, automatic every fault repair;
    # no mode ticks a finding about the user's own setup (Kind Config) or a repair with its own consent
    # (the print queue). An older diagnosis without these fields falls back to OneWay (not ticked).
    $t=$script:windowState.t
    $field={ param($Row,[string]$Name,$Default) if ($null -ne $Row -and $null -ne $Row.PSObject.Properties[$Name] -and $null -ne $Row.PSObject.Properties[$Name].Value) { $Row.PSObject.Properties[$Name].Value } else { $Default } }
    $choices=@(foreach ($group in @($findings | Group-Object FixKey)) {
        $rows=@($group.Group)
        $oneWay=[bool]@($rows | Where-Object { [bool]$_.OneWay }).Count
        $rev=@($rows | ForEach-Object { [string](& $field $_ 'Reversibility' $(if ([bool]$_.OneWay) { 'None' } else { '' })) })
        $reversibility=if ($rev -contains 'None') { 'None' } elseif ($rev -contains 'Partial') { 'Partial' } elseif ($rev -contains 'Full') { 'Full' } else { 'Unknown' }
        $config=[bool]@($rows | Where-Object { [string](& $field $_ 'Kind' 'Config') -eq 'Config' }).Count
        $separate=[bool]@($rows | Where-Object { [bool](& $field $_ 'SeparateConsent' $false) }).Count
        $title=($rows | ForEach-Object {
            $line=$t.renovationItem -f [string]$_.Title,[string]$_.Why,[string]$_.Fixes
            $detail=[string](& $field $_ 'Detail' '')
            if ($detail) { $line+=' '+($t.renovationChange -f $detail) }
            $line
        }) -join ' | '
        $title+=' '+$(switch ($reversibility) { 'Full' { $t.renovationRevFull } 'Partial' { $t.renovationRevPartial } default { $t.renovationRevNone } })
        if ($config) { $title+=' '+$t.renovationKindConfig }
        $selected=if ($separate -or $config -or $group.Name -eq 'PROFILE') { $false } else { switch ($mode) { 'basic' { !$oneWay -and $reversibility -eq 'Full' } 'auto' { $true } default { $false } } }
        [pscustomobject]@{Id=[string]$group.Name;State=(Get-Wtp20RenovationChoiceState $rows);Title=$title;Selected=$selected;SeparateConsent=$separate
            Documents=$(if ($separate) { [string](& $field $rows[0] 'Detail' '?') } else { '' })}
    })
    $head=switch ($mode) { 'basic' { $t.renovationBasic } 'auto' { $t.renovationAuto } default { $t.renovationGuided } }
    $message=@($head,($t.renovationScore -f [int]$Result.Renovation.Score))
    if ($mode -eq 'guided') { $message+=$t.renovationGuidedNote }
    $message+=@('',$t.renovationConsent,($t.restorePointNote -f (Get-Wtp20RestorePointPolicy).Drive))
    $answer=Show-Wtp20DecisionDialog -Title $t.renovationTitle -Message ($message -join [Environment]::NewLine) -Word 'YES' -Items $choices
    if (!$answer.Accepted -or !@($answer.Selected).Count) { return }
    $chosen=@($choices | Where-Object { [string]$_.Id -in @($answer.Selected) })
    foreach ($choice in @($chosen | Where-Object { $_.SeparateConsent })) {
        # AUDIT: RC3-03 (P0-03) - a second, separate consent with the number of documents that will be lost.
        if (!(Request-Wtp20Word $t.renovationSpoolTitle ($t.renovationSpoolConsent -f $choice.Documents))) {
            $chosen=@($chosen | Where-Object { $_.Id -ne $choice.Id })
        }
    }
    if (!$chosen.Count) { return }
    Start-Wtp20SuiteWorker $Page 'renovation' (New-Wtp20SelectionRequest -Operation renovation -Items $chosen) $true
}
function Get-Wtp20RecipeArgument {
    # The current choice on the Optimize page becomes a recipe.
    if (!$script:windowState.chosenProfile -or $script:windowState.chosenProfile -in @(Get-Wtp20PreviewOnlyProfiles)) { return $null }
    @{Profile=[string]$script:windowState.chosenProfile;DnsMode=[string]$script:windowState.dnsPreference.SelectedItem;SearchIndexingMode=[string]$script:windowState.searchPreference.SelectedItem}
}

function Use-Wtp20Recipe($Recipe) {
    # A recipe only fills the choice; the plan, the consent and the undo are those of the profile.
    $script:windowState.chosenProfile=[string]$Recipe.Profile
    $script:windowState.dnsPreference.SelectedItem=[string]$Recipe.DnsMode
    $script:windowState.searchPreference.SelectedItem=[string]$Recipe.SearchIndexingMode
    Show-Page 'optimize'
    $script:windowState.ui.PlanText.Text=($script:windowState.t.recipeChosen -f [string]$Recipe.Name,[string]$Recipe.Profile,[string]$Recipe.DnsMode,[string]$Recipe.SearchIndexingMode)
}

function Complete-Wtp20ToolsStep([string]$Page,[string]$Op,$Result) {
    # Returns $true when the result opened the next step of a restored function.
    $out=$script:windowState.ui['suiteOut_'+$Page]
    switch ($Op) {
        'renovation-diagnose' {
            if ($Result.PSObject.Properties['Renovation'] -and $script:windowState.renovationMode) { Show-Wtp20RenovationChoice $Page $Result }
            return $true
        }
        'recipes' {
            $recipes=@($Result.Recipes)
            $items=@(foreach ($recipe in $recipes) {
                $text=[string]$recipe.Name+' — '+[string]$recipe.Profile+' · DNS '+[string]$recipe.DnsMode+' · '+[string]$recipe.SearchIndexingMode
                if ($recipe.Description) { $text+=' · '+[string]$recipe.Description }
                if ($recipe.EffectLabel) { $text+=' · '+[string]$recipe.EffectLabel }
                if ($recipe.Source -eq 'v19') { $text+=' · v19' }
                [pscustomobject]@{Id=[string]$recipe.Id;Selected=$false;Title=$text}
            })
            $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.recipeUse -Message $script:windowState.t.recipePick -Items $items
            if (!$answer.Accepted -or @($answer.Selected).Count -ne 1) { return $true }
            Use-Wtp20Recipe (@($recipes | Where-Object { [string]$_.Id -eq [string]@($answer.Selected)[0] }) | Select-Object -First 1)
            return $true
        }
        'session-measurements' {
            $sessions=@($Result.Sessions)
            if ($sessions.Count -lt 2) { $out.Text=$script:windowState.t.sessionCompareNeedTwo; return $true }
            $items=@(foreach ($row in $sessions) {
                $when=try { ([DateTimeOffset]::Parse([string]$row.MeasuredAt,[Globalization.CultureInfo]::InvariantCulture)).ToLocalTime().ToString('g') } catch { [string]$row.MeasuredAt }
                $verdict=switch ([string]$row.Verdict) { 'helped' { $script:windowState.t.measureHelped } 'harmed' { $script:windowState.t.measureHarmed } 'no-difference' { $script:windowState.t.measureSame } default { $script:windowState.t.measureUnknown } }
                [pscustomobject]@{Id=[string]$row.SessionId;Selected=$false;Title=('{0} · {1} · {2}' -f $when,$row.SessionId,$verdict)}
            })
            $answer=Show-Wtp20DecisionDialog -Title $script:windowState.t.sessionCompare -Message $script:windowState.t.sessionComparePick -Items $items
            if (!$answer.Accepted) { return $true }
            if (@($answer.Selected).Count -ne 2) { $out.Text=$script:windowState.t.sessionComparePickTwo; return $true }
            Start-Wtp20SuiteWorker $Page 'session-compare' @{First=[string]@($answer.Selected)[0];Second=[string]@($answer.Selected)[1]} $false
            return $true
        }
    }
    return $false
}

function Show-Wtp20PageHelp {
    # AUDIT: A2-12 - the v19 Guide as context help: what this page does, what it changes and how to undo it.
    $page=[string]$script:windowState.pageId
    $known=$script:windowState.t.PSObject.Properties['help_'+$page]
    $lines=@($(if ($known) { [string]$known.Value } else { $script:windowState.t.helpGeneric }))
    if ($page -eq 'optimize') {
        $lines+=@('',$script:windowState.t.helpProfiles)
        foreach ($row in @(Get-Wtp20ProfileCatalog)) { $lines+=('• '+(Profile-Name $row)+' — '+(Profile-Body $row)) }
    }
    $title=$script:windowState.t.helpTitle -f [string]$script:windowState.t.($script:windowState.pageTitle[$page])
    $null=Show-Wtp20DecisionDialog -Title $title -Message ($lines -join [Environment]::NewLine)
}

function Install-Wtp20ToolsUi {
    # The Renovation section on the Repair page, with its own result text.
    $script:windowState.renovationMode=''
    $box=New-Object System.Windows.Controls.StackPanel
    $head=New-Text Hero 19 SemiBold
    $head.Margin=(Thick 0 0 0 10)
    Add-SuiteLabel 'renovationTitle' $head
    $body=New-Text Text 14 $null
    $body.TextWrapping='Wrap'
    Add-SuiteLabel 'renovationBody' $body
    $row=New-Object System.Windows.Controls.WrapPanel
    foreach ($mode in @(@{Key='renovationBasic';Arg='basic'},@{Key='renovationAuto';Arg='auto'},@{Key='renovationGuided';Arg='guided'})) {
        [void]$row.Children.Add((Add-SuiteButton $mode.Key ([pscustomobject]@{Page='repair';Op='renovation';Write=$true;Key=$mode.Key;Arg=$mode.Arg})))
    }
    $result=New-Text Text 14 $null
    $result.Margin=(Thick 0 8 0 0)
    $script:windowState.ui['suiteOut_repair']=$result
    foreach ($part in @($head,$body,$row,$result)) { [void]$box.Children.Add($part) }
    $surface=New-Surface $box
    $surface.Margin=(Thick 0 10 0 0)
    [void]$script:windowState.pages['repair'].Children.Add($surface)
    # Context help: a ? button beside the language switch, for the page on screen.
    $help=New-Button
    $help.Padding=(Thick 14 8 14 8)
    $help.Margin=(Thick 0 0 8 0)
    $help.Content='?'
    Add-Role Raised $help | Out-Null
    $help.Add_Click({ Show-Wtp20PageHelp })
    $script:windowState.ui.Help=$help
    $script:windowState.ui.Language.Parent.Children.Insert(0,$help)
}
