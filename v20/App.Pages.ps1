# Part of the WinTunePro 20 window script. App.ps1 dot-sources the parts in order, in its own
# script scope (AUDIT: MIG-11); run Start-WinTunePro.bat, not this file.

foreach($suiteId in @('suiteSpec','suiteDebloat','suitePrivacy','suiteBoot','suiteOem','suiteShell','suiteApps','suiteAutomation','suiteLibrary','suiteHardening','suiteUsers','suiteBackup','suiteVoice','suiteCauses')){
    $suiteLink=New-Button
    $suiteLink.Margin=(Thick 0 0 8 8)
    Connect-PageButton $suiteLink $suiteId
    Add-Role Raised $suiteLink | Out-Null
    $script:windowState.ui['home_'+$suiteId]=$suiteLink
    [void]$suiteWrap.Children.Add($suiteLink)
}
$script:windowState.ui.SuiteHome=$suiteHomeHead
[void]$suiteHome.Children.Add($suiteHomeHead)
[void]$suiteHome.Children.Add($suiteWrap)
[void]$dashboard.Children.Add($hero)
[void]$dashboard.Children.Add($statusGrid)
[void]$dashboard.Children.Add($plansHost)
[void]$dashboard.Children.Add($featureGrid)
[void]$dashboard.Children.Add($suiteHome)

$analysisPage=New-PageHost
$analysisText=New-RcOutput Text 15
$evidenceText=New-RcOutput Muted 13
$evidenceText.Margin=(Thick 0 12 0 0)
$analysisStack=New-Object System.Windows.Controls.StackPanel
[void]$analysisStack.Children.Add($analysisText)
[void]$analysisStack.Children.Add($evidenceText)
[void]$analysisPage.Children.Add((New-Surface $analysisStack))

$optimizePage=New-PageHost
$tierRow=New-Object System.Windows.Controls.StackPanel
$tierRow.Orientation='Horizontal'
$tierRow.Margin=(Thick 0 0 0 12)
$safeRadio=New-Object System.Windows.Controls.RadioButton
$balancedRadio=New-Object System.Windows.Controls.RadioButton
$advancedRadio=New-Object System.Windows.Controls.RadioButton
foreach($radio in @($safeRadio,$balancedRadio,$advancedRadio)){$radio.Margin=(Thick 0 0 18 0);$radio.GroupName='Tier';Add-Role Text $radio | Out-Null}
$safeRadio.IsChecked=$true
$tierRow.Visibility='Collapsed'
[void]$tierRow.Children.Add($safeRadio)
[void]$tierRow.Children.Add($balancedRadio)
[void]$tierRow.Children.Add($advancedRadio)
$profileIntro=New-Text Text 15 $null
$profileList=New-Object System.Windows.Controls.WrapPanel
$profileList.Margin=(Thick 0 8 0 8)
$prepareButton=New-Button
$prepareButton.HorizontalAlignment='Left'
$prepareButton.Margin=(Thick 0 0 0 12)
Add-Role Analyze $prepareButton | Out-Null
$planText=New-RcOutput Text 15
$includeAction=New-Object System.Windows.Controls.CheckBox
$includeAction.Margin=(Thick 0 14 0 0)
$includeAction.Visibility='Collapsed'
Add-Role Text $includeAction | Out-Null
$planStatus=New-RcOutput Muted 13
$planStatus.Margin=(Thick 0 10 0 0)
$applyButton=New-Button
$applyButton.HorizontalAlignment='Left'
$applyButton.Margin=(Thick 0 14 0 0)
$applyButton.IsEnabled=$false
Add-Role Raised $applyButton | Out-Null
$optimizeStack=New-Object System.Windows.Controls.StackPanel
[void]$optimizeStack.Children.Add($tierRow)
[void]$optimizeStack.Children.Add($profileIntro)
[void]$optimizeStack.Children.Add($profileList)

$profileOptions=[Windows.Controls.WrapPanel]::new()
foreach ($option in @(
    @{Label='profileDnsChoice';Name='dnsPreference';Values=@('Keep','Google','Cloudflare','Quad9')},
    @{Label='profileSearchChoice';Name='searchPreference';Values=@('Keep','Manual')}
)) {
    $label=New-Text Text 13 $null
    $script:windowState.ui[$option.Label]=$label
    $picker=[Windows.Controls.ComboBox]::new()
    $picker.ItemsSource=$option.Values
    $picker.SelectedIndex=0
    $picker.MinWidth=160
    $box=[Windows.Controls.StackPanel]::new()
    $box.Margin=(Thick 0 8 12 8)
    [void]$box.Children.Add($label)
    [void]$box.Children.Add($picker)
    [void]$profileOptions.Children.Add($box)
    $script:windowState[$option.Name]=$picker
}
[void]$optimizeStack.Children.Add($profileOptions)
[void]$optimizeStack.Children.Add($prepareButton)
[void]$optimizeStack.Children.Add($includeAction)
[void]$optimizeStack.Children.Add($applyButton)
$journalButton=New-Button
$journalButton.HorizontalAlignment='Left'
$journalButton.Margin=(Thick 0 10 0 0)
Add-Role Raised $journalButton | Out-Null
[void]$optimizeStack.Children.Add($journalButton)
[void]$optimizeStack.Children.Add($planStatus)
[void]$optimizeStack.Children.Add($planText)
$script:windowState.ui.JournalSave=$journalButton
$script:windowState.ui.PlanStatus=$planStatus
$script:windowState.ui.IncludeAction=$includeAction
$script:windowState.ui.ProfileIntro=$profileIntro
$script:windowState.ui.ProfileList=$profileList
[void]$optimizePage.Children.Add((New-Surface $optimizeStack))

$smartPage=New-PageHost
$smartBody=New-Text Text 15 $null
$smartText=New-RcOutput Text 15
$smartText.Margin=(Thick 0 12 0 0)
$smartPreview=New-Button
$smartPreview.HorizontalAlignment='Left'
$smartPreview.Margin=(Thick 0 12 0 0)
Add-Role Analyze $smartPreview | Out-Null
$smartApply=New-Button
$smartApply.HorizontalAlignment='Left'
$smartApply.Margin=(Thick 0 8 0 0)
$smartApply.IsEnabled=$false
Add-Role Raised $smartApply | Out-Null
# AUDIT: UX-01 - announce the outcome above the detailed journal summary.
$smartStatus=New-Text Text 16 SemiBold
$smartDetails=New-RcOutput Text 14
$smartStatus.Margin=(Thick 0 10 0 0)
$smartStack=New-Object System.Windows.Controls.StackPanel
[void]$smartStack.Children.Add($smartBody)
[void]$smartStack.Children.Add($smartPreview)
[void]$smartStack.Children.Add($smartApply)
[void]$smartStack.Children.Add($smartStatus)
[void]$smartStack.Children.Add($smartDetails)
[void]$smartStack.Children.Add($smartText)
[void]$smartPage.Children.Add((New-Surface $smartStack))
$script:windowState.ui.SmartBody=$smartBody
$script:windowState.ui.SmartText=$smartText
$script:windowState.ui.SmartPreview=$smartPreview
$script:windowState.ui.SmartApply=$smartApply
$script:windowState.ui.SmartStatus=$smartStatus
$script:windowState.ui.SmartDetails=$smartDetails

$systemPage=New-PageHost
$specButton=New-Button
$specButton.HorizontalAlignment='Left'
Add-Role Analyze $specButton | Out-Null
$specText=New-RcOutput Text 15
$specText.Margin=(Thick 0 10 0 12)
$debloatHead=New-Text Hero 18 SemiBold
$debloatNote=New-Text Muted 13 $null
$debloatNote.Margin=(Thick 0 6 0 8)
$debloatList=New-Object System.Windows.Controls.StackPanel
$debloatPreview=New-Button
$debloatPreview.HorizontalAlignment='Left'
$debloatPreview.Margin=(Thick 0 10 0 0)
Add-Role Raised $debloatPreview | Out-Null
$systemStatus=New-RcOutput Muted 13
$systemStatus.Margin=(Thick 0 10 0 0)
$systemStack=New-Object System.Windows.Controls.StackPanel
[void]$systemStack.Children.Add($specButton)
[void]$systemStack.Children.Add($specText)
[void]$systemStack.Children.Add($debloatHead)
[void]$systemStack.Children.Add($debloatNote)
[void]$systemStack.Children.Add($debloatList)
[void]$systemStack.Children.Add($debloatPreview)
[void]$systemStack.Children.Add($systemStatus)
[void]$systemPage.Children.Add((New-Surface $systemStack))
$script:windowState.ui.SpecButton=$specButton
$script:windowState.ui.SpecText=$specText
$script:windowState.ui.DebloatHead=$debloatHead
$script:windowState.ui.DebloatNote=$debloatNote
$script:windowState.ui.DebloatList=$debloatList
$script:windowState.ui.DebloatPreview=$debloatPreview
$script:windowState.ui.SystemStatus=$systemStatus

function Add-SimplePage([string]$Id,[string]$BodyKey){
    $page=New-PageHost
    $stack=New-Object System.Windows.Controls.StackPanel
    $body=New-Text Text 15 $null
    [void]$stack.Children.Add($body)
    $script:windowState.ui[$BodyKey]=$body
    [void]$page.Children.Add((New-Surface $stack))
    $script:windowState.pages[$Id]=$page
    [void]$pageHost.Children.Add($page)
}
Add-SimplePage 'gaming' 'gamingBody'
$gameList=New-Object System.Windows.Controls.StackPanel
$gameRefresh=New-Button
$gameRefresh.HorizontalAlignment='Left'
$gameRefresh.Margin=(Thick 0 0 0 10)
Add-Role Analyze $gameRefresh | Out-Null
[void]$gameList.Children.Add($gameRefresh)
$script:windowState.ui.GameList=$gameList
$script:windowState.ui.GameRefresh=$gameRefresh
[void]$script:windowState.pages['gaming'].Children.Add((New-Surface $gameList))
Add-SimplePage 'benchmark' 'benchmarkBody'
Add-SimplePage 'repair' 'repairBody'
Add-SimplePage 'recovery' 'recoveryBody'
$recoveryStack=New-Object System.Windows.Controls.StackPanel
$undoButton=New-Button
$undoButton.HorizontalAlignment='Left'
$undoButton.IsEnabled=$false
Add-Role Raised $undoButton | Out-Null
$keepPowerButton=New-Button
$keepPowerButton.HorizontalAlignment='Left'
$keepPowerButton.Margin=(Thick 0 6 0 0)
$keepPowerButton.IsEnabled=$false
Add-Role Raised $keepPowerButton | Out-Null
$recoveryStatus=New-RcOutput Muted 13
$recoveryStatus.Margin=(Thick 0 10 0 0)
[void]$recoveryStack.Children.Add($undoButton)
[void]$recoveryStack.Children.Add($keepPowerButton)
[void]$recoveryStack.Children.Add($recoveryStatus)
[void]$script:windowState.pages['recovery'].Children.Add((New-Surface $recoveryStack))
$script:windowState.ui.PowerUndo=$undoButton
$script:windowState.ui.RecoveryStatus=$recoveryStatus
Add-SimplePage 'settings' 'settingsBody'

$powerPage=New-PageHost
$powerBody=New-Text Text 15 $null
$powerValue=New-Text Hero 22 SemiBold
$powerValue.Margin=(Thick 0 10 0 4)
$powerGuid=New-RcOutput Muted 13
$powerList=New-Object System.Windows.Controls.StackPanel
$powerList.Margin=(Thick 0 12 0 8)
$powerUse=New-Button
$powerUse.HorizontalAlignment='Left'
$powerUse.Margin=(Thick 0 8 0 0)
$powerUse.IsEnabled=$false
$powerPageStatus=New-RcOutput Muted 13
$powerPageStatus.Margin=(Thick 0 10 0 0)
Add-Role Raised $powerUse | Out-Null
$powerStack=New-Object System.Windows.Controls.StackPanel
[void]$powerStack.Children.Add($powerBody)
[void]$powerStack.Children.Add($powerValue)
[void]$powerStack.Children.Add($powerGuid)
[void]$powerStack.Children.Add($powerUse)
$powerDetail=New-RcOutput Text 14
$powerDetail.Margin=(Thick 0 8 0 0)
$powerJournal=New-Button
$powerJournal.HorizontalAlignment='Left'
$powerJournal.Margin=(Thick 0 8 0 0)
$powerJournal.IsEnabled=$false
Add-Role Raised $powerJournal | Out-Null
$presetHead=New-Text Hero 18 SemiBold
$presetHead.Margin=(Thick 0 16 0 6)
$presetNote=New-Text Muted 13 $null
$presetRow=New-Object System.Windows.Controls.WrapPanel
$presetRow.Margin=(Thick 0 8 0 0)
[void]$powerStack.Children.Add($powerDetail)
[void]$powerStack.Children.Add($powerJournal)
[void]$powerStack.Children.Add($powerPageStatus)
[void]$powerStack.Children.Add($powerList)
[void]$powerStack.Children.Add($presetHead)
[void]$powerStack.Children.Add($presetNote)
[void]$powerStack.Children.Add($presetRow)
$script:windowState.ui.PowerDetail=$powerDetail
$script:windowState.ui.PowerJournal=$powerJournal
$script:windowState.ui.PresetHead=$presetHead
$script:windowState.ui.PresetNote=$presetNote
$script:windowState.ui.PresetRow=$presetRow
[void]$powerPage.Children.Add((New-Surface $powerStack))
$script:windowState.ui.PowerList=$powerList
$script:windowState.ui.PowerUse=$powerUse

$measurePage=New-PageHost
$measureBody=New-Text Text 15 $null
$dnsButton=New-Button
$dnsButton.HorizontalAlignment='Left'
$dnsButton.Margin=(Thick 0 12 0 8)
Add-Role Analyze $dnsButton | Out-Null
$dnsStatus=New-Text Muted 14 $null
$dnsList=New-Object System.Windows.Controls.StackPanel
$dnsList.Margin=(Thick 0 8 0 8)
$startupHead=New-Text Text 16 SemiBold
$startupHead.Margin=(Thick 0 16 0 6)
$startupList=New-Object System.Windows.Controls.StackPanel
$measureStack=New-Object System.Windows.Controls.StackPanel
[void]$measureStack.Children.Add($measureBody)
[void]$measureStack.Children.Add($dnsButton)
[void]$measureStack.Children.Add($dnsStatus)
[void]$measureStack.Children.Add($dnsList)
[void]$measureStack.Children.Add($startupHead)
[void]$measureStack.Children.Add($startupList)
[void]$measurePage.Children.Add((New-Surface $measureStack))
$script:windowState.ui.MeasureBody=$measureBody
$script:windowState.ui.DnsButton=$dnsButton
$script:windowState.ui.DnsStatus=$dnsStatus
$script:windowState.ui.DnsList=$dnsList
$script:windowState.ui.StartupHead=$startupHead
$script:windowState.ui.StartupList=$startupList

$reportsPage=New-PageHost
$saveButton=New-Button
$saveButton.HorizontalAlignment='Left'
$saveButton.Margin=(Thick 0 0 0 12)
$saveButton.IsEnabled=$false
Add-Role Analyze $saveButton | Out-Null
$reportText=New-Text Text 15 $null
$reportStack=New-Object System.Windows.Controls.StackPanel
[void]$reportStack.Children.Add($saveButton)
[void]$reportStack.Children.Add($reportText)
[void]$reportsPage.Children.Add((New-Surface $reportStack))

$engineerPage=New-PageHost
$engineerBody=New-Text Text 15 $null
$engineerEvidence=New-Text Muted 13 $null
$engineerEvidence.Margin=(Thick 0 14 0 0)
$engineerStack=New-Object System.Windows.Controls.StackPanel
[void]$engineerStack.Children.Add($engineerBody)
[void]$engineerStack.Children.Add($engineerEvidence)
[void]$engineerPage.Children.Add((New-Surface $engineerStack))

$script:windowState.pages['dashboard']=$dashboard
$script:windowState.pages['analysis']=$analysisPage
$script:windowState.pages['smart']=$smartPage
$script:windowState.pages['optimize']=$optimizePage
$script:windowState.pages['system']=$systemPage
$script:windowState.pages['power']=$powerPage
$script:windowState.pages['measure']=$measurePage
$script:windowState.pages['reports']=$reportsPage
$script:windowState.pages['engineer']=$engineerPage
foreach($page in @($dashboard,$analysisPage,$smartPage,$optimizePage,$systemPage,$powerPage,$measurePage,$reportsPage,$engineerPage)){[void]$pageHost.Children.Add($page)}

# AUDIT: P0-07 - recovery bar for an unfinished game session (v19 or v20 journal).
$script:windowState.gameBar=New-Object System.Windows.Controls.Border
$script:windowState.gameBar.Visibility='Collapsed'
$script:windowState.gameBar.Margin=(Thick 8 0 8 10)
$script:windowState.gameBar.Padding=(Thick 12 8 12 8)
$script:windowState.gameBar.CornerRadius=New-Object System.Windows.CornerRadius 10
$script:windowState.gameBar.BorderThickness=(Thick 1 1 1 1)
Add-Role Raised $script:windowState.gameBar | Out-Null
[System.Windows.Controls.DockPanel]::SetDock($script:windowState.gameBar,'Top')
$gameBarPanel=New-Object System.Windows.Controls.WrapPanel
$script:windowState.gameBarText=New-Text Text 14 SemiBold
$script:windowState.gameBarText.TextWrapping='Wrap'
$script:windowState.gameBarText.MaxWidth=640
$script:windowState.gameBarText.VerticalAlignment='Center'
$script:windowState.gameBarText.Margin=(Thick 0 4 12 4)
$script:windowState.gameBarPick=New-Object System.Windows.Controls.ComboBox
$script:windowState.gameBarPick.DisplayMemberPath='Text'
$script:windowState.gameBarPick.MinWidth=260
$script:windowState.gameBarPick.Margin=(Thick 0 4 8 4)
$script:windowState.gameBarPick.Visibility='Collapsed'
$script:windowState.gameBarRestore=New-Button
$script:windowState.gameBarRestore.Margin=(Thick 0 4 8 4)
Add-Role Raised $script:windowState.gameBarRestore | Out-Null
$script:windowState.gameBarKeep=New-Button
$script:windowState.gameBarKeep.Margin=(Thick 0 4 0 4)
Add-Role Raised $script:windowState.gameBarKeep | Out-Null
foreach ($part in @($script:windowState.gameBarText,$script:windowState.gameBarPick,$script:windowState.gameBarRestore,$script:windowState.gameBarKeep)) { [void]$gameBarPanel.Children.Add($part) }
$script:windowState.gameBar.Child=$gameBarPanel
$script:windowState.gameSessions=@()
$script:windowState.closeAfterGameStop=$false
$script:windowState.closePending=$false
$script:windowState.closeConfirmed=$false
$script:windowState.gameRecoveryPending=$false
$script:windowState.driftPending=$false
$script:windowState.driftReport=$null
$script:windowState.driftSelected=@()
$script:windowState.measureRollback=$null

[void]$main.Children.Add($header)
[void]$main.Children.Add($script:windowState.gameBar)
[void]$main.Children.Add($scroll)
[void]$root.Children.Add($rail)
[void]$root.Children.Add($main)
$w.Content=$root

$script:windowState.ui.BrandSub=$brandSub
$script:windowState.ui.Eyebrow=$eyebrow
$script:windowState.ui.Heading=$heading
$script:windowState.ui.Chip=$chipText
$script:windowState.ui.RingNote=$ringNote
$script:windowState.ui.RingValue=$ringValue
$script:windowState.ui.Score=$scoreLine
$script:windowState.ui.Sentence=$sentence
$script:windowState.ui.Detail=$detail
$script:windowState.ui.Analyze=$analyzeButton
$script:windowState.ui.Plan=$planButton
$script:windowState.ui.Cards=$cards
$script:windowState.ui.Analysis=$analysisText
$script:windowState.ui.Evidence=$evidenceText
$script:windowState.ui.PlanText=$planText
$script:windowState.ui.Prepare=$prepareButton
$script:windowState.ui.Apply=$applyButton
$script:windowState.ui.Safe=$safeRadio
$script:windowState.ui.Balanced=$balancedRadio
$script:windowState.ui.Advanced=$advancedRadio
$script:windowState.ui.PowerBody=$powerBody
$script:windowState.ui.PowerValue=$powerValue
$script:windowState.ui.PowerGuid=$powerGuid
$script:windowState.ui.Save=$saveButton
$script:windowState.ui.Reports=$reportText
$script:windowState.ui.EngineerBody=$engineerBody
$script:windowState.ui.EngineerEvidence=$engineerEvidence
$script:windowState.ui.Language=$languageButton
$script:windowState.ui.Standard=$standardButton
$script:windowState.ui.EngineerMode=$engineerButton
$script:windowState.ring=$ring
$script:windowState.themeButton=$themeButton

function Measure-Of([string]$Id){
    if(!$script:windowState.snapshot){return $null}
    foreach($row in @($script:windowState.snapshot.Measurements)){if($row.Id -eq $Id){return $row}}
    return $null
}
function Value-Of([string]$Id){
    $row=Measure-Of $Id
    if($null -eq $row -or $row.Status -ne 'measured'){return $null}
    return $row.Value
}
function Format-Age($Days){
    if($null -eq $Days){return $script:windowState.t.gpuAgeUnknown}
    $n=[int]$Days
    $word=$(if($n -eq 1){$script:windowState.t.dayOne}else{$script:windowState.t.dayMany})
    return "$n $word"
}
function Format-Any($Value){
    if($null -eq $Value){return $script:windowState.t.missing}
    if($Value -is [string] -or $Value -is [ValueType]){return [string]$Value}
    return ($Value | ConvertTo-Json -Compress -Depth 5)
}
function Evidence-Lines {
    if(!$script:windowState.snapshot){return $script:windowState.t.empty}
    $lines=New-Object System.Collections.Generic.List[string]
    foreach($row in @($script:windowState.snapshot.Measurements)){
        if($row.Id -eq 'powerPlans'){continue}
        $labelKey=@($row.Id,'powerName','currentPlan','gpu','gpuCard','processes','processCard')[$(if($row.Id -eq 'powerName'){2}elseif($row.Id -eq 'gpu'){4}elseif($row.Id -eq 'processes'){6}else{0})]
        $label=if($script:windowState.t.PSObject.Properties.Name -contains $labelKey){$script:windowState.t.$labelKey}else{$row.Id}
        # AUDIT: SC-02 Z-10 - antivirus and hardware in words, not as raw data.
        $shown=if($row.Status -ne 'measured'){$script:windowState.t.missing}
            elseif($row.Id -eq 'antivirus'){if($row.Value.Protected){$script:windowState.t.avOn -f (@($row.Value.Names) -join ', ')}else{$script:windowState.t.avOff}}
            elseif($row.Id -eq 'hardware'){
                $parts=@($(if($row.Value.IsLaptop){$script:windowState.t.hwLaptop}else{$script:windowState.t.hwDesktop}))
                foreach($card in @($row.Value.Gpus)){$parts+=$(if($null -ne $card.VramMb){'{0} ({1} MB)' -f $card.Name,$card.VramMb}else{[string]$card.Name})}
                $parts -join ', '
            }
            else{Format-Any $row.Value}
        [void]$lines.Add("$label`: $shown")
        if($script:windowState.mode -eq 'engineer'){[void]$lines.Add('  '+[string]$row.Source)}
    }
    [void]$lines.Add('')
    [void]$lines.Add($script:windowState.t.restartNote)
    [void]$lines.Add([string]$script:windowState.snapshot.Timestamp)
    return ($lines -join "`r`n")
}
function Plan-Tier {if($script:windowState.ui.Advanced.IsChecked){'Advanced'}elseif($script:windowState.ui.Balanced.IsChecked){'Balanced'}else{'Safe'}}
function Power-Message([string]$Code){
    if (!$Code) { return '' }
    $entry=$script:windowState.t.powerMessages.PSObject.Properties[$Code]
    if ($entry) { return [string]$entry.Value }
    # AUDIT: U18-RULES U19-EXT - codes of the Ultimate pages (uBadRule, ext_integrity...) and the older
    # snake_case codes (unsupported_file...) are top-level texts.
    if ($Code -cmatch '\A(?:u[A-Z]|ext[A-Z_])\w*\z|\A[a-z][a-z0-9]*(?:_[a-z0-9]+)+\z') {
        $entry=$script:windowState.t.PSObject.Properties[$Code]
        if ($entry -and $entry.Value -is [string]) { return [string]$entry.Value }
    }
    return ($script:windowState.t.powerUnknown -f $Code)
}
function Power-Transition($Action){
    $before=[string]$Action.BeforeName
    $target=[string]$Action.TargetName
    if ($before -eq $target -or @($script:windowState.powerPlans | Where-Object Name -eq $before).Count -gt 1) {
        $before+=' ('+$Action.BeforeGuid+')'
    }
    if ($Action.BeforeName -eq $target -or @($script:windowState.powerPlans | Where-Object Name -eq $target).Count -gt 1) {
        $target+=' ('+$Action.TargetGuid+')'
    }
    return ($script:windowState.t.powerTransition -f $before,$target)
}
function Test-HostExecution {
    if ($PowerLab) { return ($script:windowState.labStatus -eq 'lab-ready') }
    return $script:windowState.hostChanges
}
function Update-PowerControls {
    $available=(!$script:windowState.powerWorker -and !$script:windowState.worker -and !$script:windowState.flowWorker -and !$script:windowState.suiteWorker)
    $canExecute=Test-HostExecution
    $manual=$script:windowState.reviewPlan -and ($script:windowState.reviewPlan.PSObject.Properties.Name -contains 'Source') -and $script:windowState.reviewPlan.Source -eq 'manual'
    # AUDIT: NF-07 - on a domain computer profiles stay previews; undo below still works.
    $canChange=$canExecute -and !$script:windowState.domainReadOnly
    $script:windowState.ui.Apply.IsEnabled=$available -and [bool]$script:windowState.chosenProfile -and $script:windowState.chosenProfile -notin @(Get-Wtp20PreviewOnlyProfiles) -and $canChange -and !$script:windowState.extraWorker
    $script:windowState.ui.SmartApply.IsEnabled=$available -and $script:windowState.smartChoice -and $canChange -and !$script:windowState.extraWorker
    $script:windowState.ui.PowerJournal.IsEnabled=$available -and $manual
    $script:windowState.ui.Apply.ToolTip=$(if ($script:windowState.domainReadOnly) {$script:windowState.t.domainReadOnly} elseif ($canExecute -and $script:windowState.hostChanges) {$script:windowState.t.hostChangesOn} else {Power-Message $script:windowState.labStatus})
    $script:windowState.ui.SmartApply.ToolTip=$(if ($script:windowState.domainReadOnly) {$script:windowState.t.domainReadOnly} else {$null})
    $script:windowState.ui.JournalSave.IsEnabled=$available -and $manual
    $script:windowState.ui.PowerUndo.IsEnabled=$available -and [bool]$script:windowState.recoveryRecord -and ($canExecute -or (Test-DirectSwitch))
    $keepPowerButton.IsEnabled=$script:windowState.ui.PowerUndo.IsEnabled
    $script:windowState.ui.Analyze.IsEnabled=$available
    $script:windowState.ui.Prepare.IsEnabled=$available
    $script:windowState.ui.Plan.IsEnabled=$available
    Paint-Power
}
function Render-PowerPlan {
    $plan=$script:windowState.reviewPlan
    $lines=@($script:windowState.t.planEmpty)
    if ($plan -and ($plan.PSObject.Properties.Name -contains 'Reason')) {
        $lines=@((Power-Message $plan.Reason))
        if (($plan.PSObject.Properties.Name -contains 'Candidates') -and @($plan.Candidates).Count -eq 1) {
            $lines+=Power-Transition $plan.Candidates[0]
            $lines+=$script:windowState.t.powerEffect
            $lines+=$(if ($script:windowState.hostChanges -and $script:windowState.labStatus -ne 'lab-ready') {$script:windowState.t.hostChangesOn} else {Power-Message $script:windowState.labStatus})
        }
    }
    if ($plan -and $plan.Source -eq 'manual') { $script:windowState.ui.PowerDetail.Text=$lines -join "`r`n`r`n" }
    $script:windowState.ui.IncludeAction.Visibility='Collapsed'
    $script:windowState.ui.PlanStatus.Text=Power-Message $script:windowState.planMessage
    $powerPageStatus.Text=$script:windowState.ui.PlanStatus.Text
    $dashPowerStatus.Text=$script:windowState.ui.PlanStatus.Text
    Update-PowerControls
}
function Profile-Name($Row){ if($script:windowState.lang -eq 'pl-PL'){$Row.Pl}else{$Row.En} }
function Profile-Body($Row){ if($script:windowState.lang -eq 'pl-PL'){$Row.PlBody}else{$Row.EnBody} }
function Render-Profiles {
    $script:windowState.ui.ProfileIntro.Text=$script:windowState.t.profilePick
    Remove-Wtp20RoleElements $script:windowState.ui.ProfileList  # AUDIT: RC3-32 (P1-13) - old rows leave the theme lists.
    $script:windowState.ui.ProfileList.Children.Clear()
    foreach($row in @(Get-Wtp20ProfileCatalog)){
        $button=New-Button
        $button.Margin=(Thick 0 6 8 0)
        $button.Tag=$row.Id
        $button.Content=(Profile-Name $row)
        $button.Add_Click({param($sender,$eventArgs) $script:windowState.chosenProfile=[string]$sender.Tag;Render-Profiles})
        $on=$row.Id -eq $script:windowState.chosenProfile
        $button.Background=$(if($on){$script:windowState.brush.Sage}else{$script:windowState.brush.Raised})
        $button.Foreground=$(if($on){$script:windowState.brush.OnSage}else{$script:windowState.brush.Text})
        [void]$script:windowState.ui.ProfileList.Children.Add($button)
    }
    if($script:windowState.chosenProfile){
        $picked=Get-Wtp20Profile $script:windowState.chosenProfile
        if ($script:windowState.profileReviews['profile'] -and $script:windowState.profileReviews['profile'].Profile -eq $script:windowState.chosenProfile) {
            $script:windowState.ui.PlanText.Text=Format-ProfileReview $script:windowState.profileReviews['profile']
        } else { $script:windowState.ui.PlanText.Text=(Profile-Name $picked)+"`r`n"+$picked.Risk+"`r`n"+(Profile-Body $picked) }
    } else { $script:windowState.ui.PlanText.Text=$script:windowState.t.profileNone }
    Update-PowerControls
}
function Render-Smart {
    $script:windowState.ui.SmartBody.Text=$script:windowState.t.smartBody
    if(!$script:windowState.smartChoice){ $script:windowState.ui.SmartText.Text=$script:windowState.t.smartEmpty }
    else {
        $picked=Get-Wtp20Profile $script:windowState.smartChoice.Profile
        $why=@($script:windowState.smartChoice.Reasons | ForEach-Object { if($script:windowState.lang -eq 'pl-PL'){$_.Pl}else{$_.En} })
        $script:windowState.ui.SmartText.Text=(($script:windowState.t.smartChosen -f (Profile-Name $picked))+"`r`n"+(Profile-Body $picked)+"`r`n"+($why -join "`r`n"))
    }
    if ($script:windowState.profileReviews['smart']) {
        $review=$script:windowState.profileReviews['smart']
        $script:windowState.ui.SmartText.Text+="`r`n`r`n"+(Format-ProfileReview $review)
    }
    $result=$script:windowState.profileResults['smart']
    if ($script:windowState.smartMessage) {
        $script:windowState.ui.SmartStatus.Text=if ($script:windowState.smartMessage -eq 'profileNothing') {
            $script:windowState.t.profileNothing
        } else { Power-Message $script:windowState.smartMessage }
        $script:windowState.ui.SmartDetails.Text=''
    } elseif ($result) {
        $summary=Format-Wtp20ApplyOutcome $result
        $script:windowState.ui.SmartStatus.Text=$summary.Headline
        $script:windowState.ui.SmartDetails.Text=$summary.Details
    } else {
        $script:windowState.ui.SmartStatus.Text=''
        $script:windowState.ui.SmartDetails.Text=''
    }
    Update-PowerControls
}
function Render-Debloat {
    if($script:windowState.ui.DebloatList.Children.Count -gt 0){return}
    $langPl=$script:windowState.lang -eq 'pl-PL'
    foreach($item in @(Get-Wtp20DebloatCatalog | Select-Object -First 16)){
        $title=if($langPl){$item.TitlePl}else{$item.TitleEn}
        $text=if($langPl){$item.TextPl}else{$item.TextEn}
        Add-LooseLine $script:windowState.ui.DebloatList ($title+' — '+$text) 'Text' 14 | Out-Null
    }
}
function Render-Presets {
    Remove-Wtp20RoleElements $script:windowState.ui.PresetRow  # AUDIT: RC3-32 (P1-13) - old rows leave the theme lists.
    $script:windowState.ui.PresetRow.Children.Clear()
    foreach($pair in @(@('max','presetMax'),@('cool','presetCool'),@('silent','presetSilent'),@('work','presetWork'))){
        $button=New-Button
        $button.Margin=(Thick 0 6 8 0)
        $button.Tag=$pair[0]
        $button.Content=$script:windowState.t.($pair[1])
        Add-Role Raised $button | Out-Null
        $button.Add_Click({param($sender,$eventArgs) Start-Preset ([string]$sender.Tag)})
        [void]$script:windowState.ui.PresetRow.Children.Add($button)
    }
}
function Start-Extra([string]$Kind,$Argument,[string]$Target) {
    if ($script:windowState.extraWorker -or $script:windowState.worker -or $script:windowState.powerWorker -or $script:windowState.flowWorker -or $script:windowState.suiteWorker) { return }
    if ($Kind -in @('preview','review')) {
        $choices=Get-ProfileChoices $Target
        # AUDIT: F-02 - a drift review names the catalog actions to re-apply.
        $extra=if ($Argument -is [Collections.IDictionary]) { @($Argument.ExtraActionId) } else { @() }
        $name=if ($Argument -is [Collections.IDictionary]) { [string]$Argument.Profile } else { [string]$Argument }
        $Argument=@{Profile=$name;Language=$script:windowState.lang.Substring(0,2);DnsMode=$choices.DnsMode;SearchIndexingMode=$choices.SearchIndexingMode;ExtraActionId=$extra}
    }
    if ($Target -eq 'smart') {
        $script:windowState.smartMessage=$null
        if ($Kind -eq 'apply') {
            $script:windowState.profileResults.Remove('smart')
            $script:windowState.smartMessage='apply-running'
        }
        Render-Smart
    }
    $script:windowState.extraKind=$Kind
    $script:windowState.extraTarget=$Target
    $script:windowState.extraWorker=New-Wtp20WindowWorker
    try {
        [void]$script:windowState.extraWorker.AddScript({
            param($Kind,$Argument,$Lab,$AllowHost)
            $ErrorActionPreference='Stop'
            switch ($Kind) {
                { $_ -in @('preview','review') } {
                    Invoke-Wtp20ProfilePreview -Profile $Argument.Profile -Language $Argument.Language -DnsMode $Argument.DnsMode -SearchIndexingMode $Argument.SearchIndexingMode -ExtraActionId @($Argument.ExtraActionId)
                }
                'drift' { Get-Wtp20DriftReport -Language $Argument.Language -Record } # AUDIT: F-02
                'apply' {
                    # AUDIT: F-01 - five readings before and after the apply, with a verdict.
                    Assert-WtpExtensionApply $Argument.Review # AUDIT: U19-EXT
                    Invoke-Wtp20MeasuredApply -ActionIds @($Argument.SelectedId) -Apply { Invoke-Wtp20GuardedOperation -Operation 'apply' -Argument $Argument -PowerLab:$Lab -HostConsent:$AllowHost -Consent }
                }
                'dns-plan' { Get-Wtp20DnsFastestPlan -Server $Argument.Server -Language $Argument.Language } # AUDIT: NF-03
                'uLab' { Invoke-WtpLab $Argument $Argument.Language }
                'ext' { Invoke-WtpExtensionOp -Op $Argument.Op -Data $Argument.Data -Language $Argument.Language } # AUDIT: U19-EXT
                'spec' { Get-Wtp20SpecSheet }
                'preset' {
                    Invoke-Wtp20GuardedOperation -Operation 'power-preset' -Argument $Argument -PowerLab:$Lab -HostConsent:$AllowHost -Consent
                }
                'power-manage' { Invoke-Wtp20GuardedOperation -Operation 'power-manage' -Argument $Argument -PowerLab:$Lab -HostConsent:$AllowHost -Consent }
                'guarded' { Invoke-Wtp20GuardedOperation -Operation $Argument.Operation -Argument $Argument.Data -PowerLab:$Lab -HostConsent:$AllowHost -Consent }
            }
        }.ToString()).AddArgument($Kind).AddArgument($Argument).AddArgument($PowerLab.IsPresent).AddArgument([bool]$script:windowState.hostChanges)
        $script:windowState.extraAsync=$script:windowState.extraWorker.BeginInvoke()
    } catch {
        $script:windowState.extraWorker.Dispose()
        $script:windowState.extraWorker=$null
        if ($Target -eq 'smart') { $script:windowState.smartMessage=$_.Exception.Message; Render-Smart }
    }
    Update-PowerControls
}
function Get-Wtp20ResultCount($Summary,[string]$Name) {
    if ($null -ne $Summary -and $Summary.PSObject.Properties[$Name]) { return [int]$Summary.$Name }
    return 0
}
function Format-Wtp20ApplyOutcome($Result) {
    $changed=Get-Wtp20ResultCount $Result.Summary 'Changed'
    $compliant=Get-Wtp20ResultCount $Result.Summary 'AlreadyCompliant'
    $skipped=Get-Wtp20ResultCount $Result.Summary 'Skipped'
    $failed=Get-Wtp20ResultCount $Result.Summary 'Failed'
    $attention=$failed+(Get-Wtp20ResultCount $Result.Summary 'Blocked')+(Get-Wtp20ResultCount $Result.Summary 'ConsentSkipped')+(Get-Wtp20ResultCount $Result.Summary 'OtherSkipped')
    $headline=switch ([string]$Result.Outcome) {
        'Applied' { $script:windowState.t.applyDoneApplied -f $changed }
        'Compliant' { $script:windowState.t.applyDoneCompliant }
        'NoEligibleActions' { $script:windowState.t.applyDoneNoEligible }
        'Incomplete' { $script:windowState.t.applyDoneIncomplete -f $attention }
        'Failed' { $script:windowState.t.applyDoneFailed -f $failed }
        'FailedBeforeChanges' { $script:windowState.t.applyDoneBeforeChanges }
        'RolledBack' { $script:windowState.t.applyDoneRolledBack }
        'RollbackIncomplete' { $script:windowState.t.applyDoneRollbackIncomplete }
        default { $script:windowState.t.applyDoneUnknown }
    }
    $counts=$script:windowState.t.applyCounts -f $changed,$compliant,$skipped,$failed
    $sessionLine=if($Result.SessionId){$script:windowState.t.applySession -f $Result.SessionId}
    $lines=@($counts,$sessionLine,$Result.OperationError)+@($Result.PostProcessingErrors)+
        @($Result.AutomaticRollback | ForEach-Object { "$($_.ActionId) $($_.Status)" })
    [pscustomobject]@{Headline=$headline;Details=(@($lines | Where-Object { $_ }) -join [Environment]::NewLine)}
}
function Format-Wtp20MeasurementText($Result) {
    if ($Result.PSObject.Properties['MeasurementError']) { return ($script:windowState.t.measureFailed -f [string]$Result.MeasurementError) }
    if (!$Result.PSObject.Properties['Measurement'] -or !$Result.Measurement) { return '' }
    $m=$Result.Measurement
    $word=switch ([string]$m.Verdict) { 'helped' { $script:windowState.t.measureHelped } 'harmed' { $script:windowState.t.measureHarmed } 'no-difference' { $script:windowState.t.measureSame } default { $script:windowState.t.measureUnknown } }
    if ($m.ContextMatches -and $m.Mixed) { $word=$script:windowState.t.uMixed }
    $cpu=@($m.Metrics | Where-Object Name -eq 'CpuLoad') | Select-Object -First 1
    $mem=@($m.Metrics | Where-Object Name -eq 'MemoryFreeGB') | Select-Object -First 1
    $details=@()
    if ($cpu) { $details+=($script:windowState.t.measureCpu -f $cpu.Before,$cpu.After) }
    if ($mem) { $details+=($script:windowState.t.measureMemory -f $mem.Before,$mem.After) }
    ($script:windowState.t.measureLine -f $word,($details -join '; '))
}
function Show-ExtraResult($Result) {
    if ($script:windowState.extraKind -eq 'uLab') { $script:windowState.ultimate.LabOutput.Text=$Result.Text; return }
    if ($script:windowState.extraKind -eq 'ext') { Show-UExtResult $Result; return }
    if ($script:windowState.extraKind -eq 'spec') {
        $lines=New-Object System.Collections.Generic.List[string]
        [void]$lines.Add($Result.Computer)
        [void]$lines.Add($Result.Cpu+' / '+$Result.Cores)
        [void]$lines.Add([string]$Result.MemoryGB+' GB')
        [void]$lines.Add([string]$Result.OS)
        [void]$lines.Add([string]$Result.Bios)
        foreach($disk in @($Result.Disks)){[void]$lines.Add($disk.Drive+' '+$disk.FreeGB+' / '+$disk.SizeGB+' GB')}
        foreach($gpu in @($Result.Gpu)){[void]$lines.Add($gpu.Name+' '+$gpu.Driver)}
        $script:windowState.ui.SpecText.Text=$lines -join "`r`n"
        return
    }
    if ($script:windowState.extraKind -eq 'apply') {
        $summary=Format-Wtp20ApplyOutcome $Result
        $message=$summary.Headline+[Environment]::NewLine+$summary.Details
        # AUDIT: F-01 - the verdict of the measurement; "harmed" offers to undo this session.
        $measureText=Format-Wtp20MeasurementText $Result
        if ($measureText) { $message+=[Environment]::NewLine+$measureText }
        if ($Result.PSObject.Properties['Measurement'] -and [string]$Result.Measurement.Verdict -eq 'harmed' -and $Result.SessionId) {
            $script:windowState.measureRollback=[string]$Result.SessionId
        }
        if ($script:windowState.extraTarget -eq 'smart') {
            $script:windowState.smartMessage=$null
            $script:windowState.profileResults['smart']=$Result
            $script:windowState.profileReviews.Remove('smart')
        }
        $script:windowState.lastGuardedSession=$Result.SessionId
        if ($Result.SessionId) { $script:windowState.ultimate.uSession.Text=[string]$Result.SessionId }
        if ($script:windowState.extraTarget -eq 'profile') { $script:windowState.ui.PlanText.Text=$message }
        if ($script:windowState.extraTarget -eq 'ext') { Show-UExtApplied $message $Result } # AUDIT: U19-EXT
        if ($script:windowState.extraTarget -eq 'drift') { # AUDIT: F-02 - a new session in Recovery, undoable like any other.
            $script:windowState.profileReviews.Remove('drift')
            $script:windowState.driftSelected=@()
            [void](Show-RcMessage $message $script:windowState.t.driftHead)
        }
        if ($script:windowState.extraTarget -eq 'dns' -and $script:windowState.dnsPlan) { # AUDIT: NF-03
            $script:windowState.ui.DnsStatus.Text=($script:windowState.t.dnsFastestDone -f $script:windowState.dnsPlan.Provider)+[Environment]::NewLine+$message
            $script:windowState.dnsPlan=$null
        }
        Refresh-PowerPlans
        return
    }
    if ($script:windowState.extraKind -eq 'drift') { # AUDIT: F-02 - the question follows once this worker is gone.
        $script:windowState.driftReport=$Result
        return
    }
    if ($script:windowState.extraKind -eq 'dns-plan') { # AUDIT: NF-03 - the confirmation follows once this worker is gone.
        $script:windowState.dnsPlan=$Result
        return
    }
    if ($script:windowState.extraKind -eq 'guarded') {
        if ($script:windowState.extraTarget -eq 'power') {
            $script:windowState.ui.suiteOut_power.Text=Format-Wtp20SuiteText -Result $Result -Language $script:windowState.lang.Substring(0,2)
            Refresh-PowerPlans
        } else { Show-Wtp20GuardedOutput $Result }
        return
    }
    if ($script:windowState.extraKind -eq 'power-manage') {
        $script:windowState.ui.suiteOut_power.Text=Format-Wtp20SuiteText -Result $Result -Language $script:windowState.lang.Substring(0,2)
        Refresh-PowerPlans
        return
    }
    if ($script:windowState.extraKind -eq 'preset') {
        $script:windowState.planMessage='preset-ready'
        $script:windowState.ui.PowerDetail.Text=($script:windowState.t.presetReady -f $Result.Name)
        Refresh-PowerPlans
        return
    }
    $script:windowState.profileReviews[$script:windowState.extraTarget]=$Result
    $text=Format-ProfileReview $Result
    if ($script:windowState.extraTarget -eq 'system') { $script:windowState.ui.SystemStatus.Text=$text }
    elseif ($script:windowState.extraTarget -eq 'profile') { $script:windowState.ui.PlanText.Text=$text }
}
function Format-ProfileReview($Review) {
    (($script:windowState.t.profilePlanned -f $Review.Profile,$Review.EligibleCount)+[Environment]::NewLine+($Review.Lines -join [Environment]::NewLine))
}
function Get-ProfileChoices([string]$Target) {
    if ($Target -eq 'profile') {
        return @{DnsMode=[string]$script:windowState.dnsPreference.SelectedItem;SearchIndexingMode=[string]$script:windowState.searchPreference.SelectedItem}
    }
    return @{DnsMode='Keep';SearchIndexingMode='Keep'}
}
