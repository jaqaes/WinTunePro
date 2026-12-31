# Loaded in the Engine module (Engine.psm1).
# AUDIT: A2-15 A2-03 - Fast Startup (WinTunePro 19 boot menu [3]) and the Renovation diagnosis (WinTunePro 19
# Renovation 2.0) as window results. Changes run in the classic executor (Classic.ps1, Renovation.ps1).

function Get-Wtp20FastStartupState {
    # Fast Startup works only with hibernation on; an unset value means the Windows default (on).
    $now=Read-Wtp20SelectionValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled'
    $hibernate=Read-Wtp20SelectionValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name 'HibernateEnabled'
    $stateKey=switch ($now) { 'value:0' { 'fastStartupStateOff' } 'value:1' { 'fastStartupStateOn' } 'unset' { 'fastStartupStateUnset' } default { 'fastStartupStateUnknown' } }
    $hibernateKey=if ($hibernate -eq 'value:0') { 'fastStartupHibernateOff' } else { 'fastStartupHibernateOn' }
    $view=New-Wtp20SuiteText @(@('fastStartupNow',@{Key=$stateKey}),$hibernateKey,'fastStartupNote')
    $view | Add-Member -NotePropertyName FastStartup -NotePropertyValue ([pscustomobject]@{State=$now;Hibernate=$hibernate})
    return $view
}

function ConvertTo-Wtp20RenovationView {
    # One line per finding, the most serious first; the findings go to the window for the choice.
    param($Diagnosis)
    $findings=@($Diagnosis.Findings | Where-Object { $_ -and $_.FixKey } | Sort-Object @{Expression={[int]$_.Severity};Descending=$true},Id)
    $lines=New-Object System.Collections.Generic.List[object]
    [void]$lines.Add(@('renovationScore',[int]$Diagnosis.Score))
    if (!$findings.Count) { [void]$lines.Add('renovationNone') }
    foreach ($finding in $findings) {
        $mark=switch ([int]$finding.Severity) { 3 { '[!!!]' } 2 { '[!! ]' } default { '[!  ]' } }
        [void]$lines.Add(@{Raw=($mark+' '+[string]$finding.Title)})
    }
    [void]$lines.Add('renovationIntegrityNote')
    $view=New-Wtp20SuiteText $lines.ToArray()
    $view | Add-Member -NotePropertyName Renovation -NotePropertyValue ([pscustomobject]@{Score=[int]$Diagnosis.Score;Findings=$findings})
    return $view
}
