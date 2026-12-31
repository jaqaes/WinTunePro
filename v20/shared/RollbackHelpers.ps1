# Part of v20\shared: helpers of Invoke-Rollback (ClassicRollback.ps1) that need nothing from its scope.
# AUDIT: RC3-33 - moved out of Invoke-Rollback unchanged (only one indent level less), so ClassicRollback.ps1
# keeps the 800-line rule of Test-Classic.ps1 after the RC 3 changes. Loaded before ClassicRollback.ps1 by
# v20\classic\Classic.ps1 and v20\Suite.ps1.

function ConvertTo-WtpRollbackRegistryValue {
    param([string]$Type, $Value)
    switch ($Type) {
        'DWord'        { return [uint32]$Value }
        'QWord'        { return [uint64]$Value }
        'String'       { return [string]$Value }
        'ExpandString' { return [string]$Value }
        'Binary'       { return [byte[]]@($Value) }
        'MultiString'  { return [string[]]@($Value) }
        default        { return $Value }
    }
}

function Test-WtpRollbackValueEqual {
    param($Left, $Right)
    if ($Left -is [byte[]] -or $Right -is [byte[]]) {
        try {
            return [Convert]::ToBase64String([byte[]]$Left) -ceq [Convert]::ToBase64String([byte[]]$Right)
        } catch { return $false }
    }
    if ($Left -is [System.Array] -or $Right -is [System.Array]) {
        return ((@($Left) | ForEach-Object { [string]$_ }) -join "`0") -ceq ((@($Right) | ForEach-Object { [string]$_ }) -join "`0")
    }
    return $Left -eq $Right
}

# AUDIT: RC3-27 (section 6 item 09) - after a rollback each restored registry value and service
# startup type is compared with its state before the session. Invoke-PostValidation compared fixed
# optimisation targets (High performance, Fast Startup off...), which after an undo read as
# "different" even when the undo was right.
function Invoke-WtpPostRollbackValidation {
    param($ManifestObject)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add((UI '=== WALIDACJA PO COFNIĘCIU ===' '=== POST-ROLLBACK VALIDATION ==='))
    $lines.Add((UI 'Porównanie ze stanem sprzed sesji.' 'Compared with the state before the session.'))
    $lines.Add('')
    $html = New-Object System.Text.StringBuilder
    $tally = @{ Ok = 0; Different = 0 }
    $show = {
        param($Value)
        if ($null -eq $Value) { return (UI '(brak)' '(absent)') }
        if ($Value -is [byte[]]) { return ('hex:' + [BitConverter]::ToString($Value).Replace('-','')) }
        if ($Value -is [System.Array]) { return ((@($Value) | ForEach-Object { [string]$_ }) -join ',') }
        return [string]$Value
    }
    $check = {
        param([string]$Label, [bool]$Same, [string]$Before, [string]$Now)
        if ($Same) { $tally.Ok++; $mark = '[OK]       ' } else { $tally.Different++; $mark = (UI '[NIEZGODNE]' '[DIFFERENT]') }
        $lines.Add(('  {0} {1}  {2}={3}  {4}={5}' -f $mark, $Label, (UI 'przed' 'before'), $Before, (UI 'teraz' 'now'), $Now))
        $class = if ($Same) { 'lepiej' } else { 'gorzej' }
        [void]$html.Append("<tr class='$class'><td>" + [Net.WebUtility]::HtmlEncode($Label) + "</td><td>$mark</td><td>" + [Net.WebUtility]::HtmlEncode($Before) + '</td><td>' + [Net.WebUtility]::HtmlEncode($Now) + '</td></tr>')
    }
    foreach ($entry in @(Get-PropSafe $ManifestObject 'Registry' @())) {
        if ($null -eq $entry -or [string](Get-PropSafe $entry 'RollbackStatus' '') -ne 'RolledBack') { continue }
        $path = [string](Get-PropSafe $entry 'Path' '')
        $name = [string](Get-PropSafe $entry 'Name' '')
        $existed = if ($null -ne $entry.PSObject.Properties['Existed']) { [bool]$entry.Existed } else { $null -ne (Get-PropSafe $entry 'OldValue' $null) }
        $actual = $null
        try {
            if (Test-Path -LiteralPath $path -ErrorAction Stop) { $actual = (Get-Item -LiteralPath $path -ErrorAction Stop).GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }
        } catch { & $check "$path\$name" $false (UI 'wpis sesji' 'session entry') (UI '(bez odczytu)' '(unreadable)'); continue }
        if (-not $existed) { & $check "$path\$name" ($null -eq $actual) (& $show $null) (& $show $actual); continue }
        $same = $false
        $before = $null
        try {
            $before = ConvertTo-WtpRollbackRegistryValue -Type ([string](Get-PropSafe $entry 'OldType' (Get-PropSafe $entry 'Type' 'DWord'))) -Value (Get-PropSafe $entry 'OldValue' $null)
            $same = $null -ne $actual -and (Test-WtpRollbackValueEqual $actual $before)
        } catch { $same = $false }
        & $check "$path\$name" $same (& $show $before) (& $show $actual)
    }
    $serviceRows = @(@(Get-PropSafe $ManifestObject 'Services' @()) | Where-Object { $null -ne $_ -and [string](Get-PropSafe $_ 'RollbackStatus' '') -eq 'RolledBack' })
    if ($serviceRows.Count) {
        $live = @{}
        $readError = ''
        try { foreach ($row in @(Get-CimInstance -OperationTimeoutSec 30 Win32_Service -ErrorAction Stop)) { $live[[string]$row.Name] = $row } }
        catch { $readError = $_.Exception.Message }
        foreach ($entry in $serviceRows) {
            $name = [string](Get-PropSafe $entry 'Name' '')
            $before = [string](Get-PropSafe $entry 'OldStartMode' '')
            if ($before -eq 'Auto') { $before = 'Automatic' }
            $now = if ($readError) { UI '(bez odczytu)' '(unreadable)' } elseif ($live.ContainsKey($name)) { [string]$live[$name].StartMode } else { UI '(brak usługi)' '(no service)' }
            if ($now -eq 'Auto') { $now = 'Automatic' }
            & $check ((UI 'Usługa ' 'Service ') + $name) ($now -eq $before) $before $now
        }
    }
    if (($tally.Ok + $tally.Different) -eq 0) { $lines.Add((UI '  Brak cofniętych wartości rejestru i usług do porównania.' '  No restored registry values or services to compare.')) }
    $lines.Add('')
    $lines | Set-Content -Path $script:ValidationPath -Encoding UTF8
    Write-Log -Message (UI 'Walidacja po cofnięciu zapisana.' 'Post-rollback validation saved.') -Level 'ARTIFACT'
    Add-HtmlSection (UI "<h2>Walidacja po cofnięciu</h2><table><tr><th>Wpis</th><th>Status</th><th>Przed sesją</th><th>Teraz</th></tr>$($html.ToString())</table>" "<h2>Post-rollback validation</h2><table><tr><th>Entry</th><th>Status</th><th>Before the session</th><th>Now</th></tr>$($html.ToString())</table>")
    if ($tally.Different -gt 0) {
        Write-Status (UI "==> Walidacja: $($tally.Different) z $($tally.Ok + $tally.Different) wpisów różni się od stanu sprzed sesji (validation.txt)." "==> Validation: $($tally.Different) of $($tally.Ok + $tally.Different) entries differ from the state before the session (validation.txt).") 'Yellow'
        throw 'rollback_validation_mismatch'
    } else {
        Write-Status (UI "==> Walidacja: $($tally.Ok) wpisów zgodnych ze stanem sprzed sesji (validation.txt)." "==> Validation: $($tally.Ok) entries match the state before the session (validation.txt).") 'Cyan'
    }
}

function Get-WtpRollbackAdapter {
    param($Entry)
    $all = @(Get-NetAdapter -ErrorAction SilentlyContinue)
    $guid = [string](Get-PropSafe $Entry 'InterfaceGuid' '')
    if ($guid) {
        $match = @($all | Where-Object { [string]$_.InterfaceGuid -eq $guid } | Select-Object -First 1)
        if ($match.Count -gt 0) { return $match[0] }
    }
    $description = [string](Get-PropSafe $Entry 'InterfaceDescription' '')
    if ($description) {
        $match = @($all | Where-Object { [string]$_.InterfaceDescription -eq $description } | Select-Object -First 1)
        if ($match.Count -gt 0) { return $match[0] }
    }
    $name = [string](Get-PropSafe $Entry 'Name' '')
    if ($name) {
        $match = @($all | Where-Object { [string]$_.Name -eq $name } | Select-Object -First 1)
        if ($match.Count -gt 0) { return $match[0] }
    }
    return $null
}

function ConvertTo-WtpRollbackDnsList {
    param([object[]]$Addresses)
    $result = @()
    foreach ($address in @($Addresses)) {
        if ([string]::IsNullOrWhiteSpace([string]$address)) { continue }
        $result += [System.Net.IPAddress]::Parse(([string]$address).Trim()).ToString()
    }
    return @($result)
}

function Get-WtpRollbackDnsAssignmentSnapshot {
    param(
        [Parameter(Mandatory)]$Adapter,
        $Entry
    )

    $guid = [string]$Adapter.InterfaceGuid
    if ([string]::IsNullOrWhiteSpace($guid)) {
        throw "Adapter '$($Adapter.Name)' has no InterfaceGuid; DNS assignment mode cannot be verified."
    }
    if (-not $guid.StartsWith('{')) { $guid = '{' + $guid.Trim('{}') + '}' }
    $registryPath4 = [string](Get-PropSafe $Entry 'IPv4DnsRegistryPath' (Get-PropSafe $Entry 'DnsRegistryPath' ''))
    $registryPath6 = [string](Get-PropSafe $Entry 'IPv6DnsRegistryPath' '')
    if ([string]::IsNullOrWhiteSpace($registryPath4)) {
        $registryPath4 = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"
    }
    if ([string]::IsNullOrWhiteSpace($registryPath6)) {
        $registryPath6 = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$guid"
    }
    if (-not (Test-Path -LiteralPath $registryPath4)) {
        throw "IPv4 DNS configuration registry key was not found: $registryPath4"
    }

    $key4 = Get-Item -LiteralPath $registryPath4 -ErrorAction Stop
    $rawOverride4 = $key4.GetValue('NameServer', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $rawOverride6 = $null
    if (Test-Path -LiteralPath $registryPath6) {
        $key6 = Get-Item -LiteralPath $registryPath6 -ErrorAction Stop
        $rawOverride6 = $key6.GetValue('NameServer', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    }
    $mode4 = if ([string]::IsNullOrWhiteSpace([string]$rawOverride4)) { 'Automatic' } else { 'Static' }
    $mode6 = if ([string]::IsNullOrWhiteSpace([string]$rawOverride6)) { 'Automatic' } else { 'Static' }
    return [pscustomobject]@{
        IPv4RegistryPath   = $registryPath4
        IPv6RegistryPath   = $registryPath6
        IPv4AssignmentMode = $mode4
        IPv6AssignmentMode = $mode6
        AssignmentMode     = if ($mode4 -eq $mode6) { $mode4 } else { 'Mixed' }
    }
}

function Set-WtpRollbackDnsFamily {
    param(
        [Parameter(Mandatory)]$Adapter,
        [Parameter(Mandatory)][ValidateSet('IPv4','IPv6')][string]$AddressFamily,
        [Parameter(Mandatory)][ValidateSet('Automatic','Static')][string]$AssignmentMode,
        [string[]]$Addresses = @()
    )
    $familyObject = @(Get-DnsClientServerAddress -InterfaceIndex $Adapter.ifIndex -AddressFamily $AddressFamily -ErrorAction Stop | Select-Object -First 1)
    if ($familyObject.Count -ne 1) { throw "DNS $AddressFamily object is unavailable for adapter '$($Adapter.Name)'." }
    if ($AssignmentMode -eq 'Automatic') {
        Set-DnsClientServerAddress -InputObject $familyObject[0] -ResetServerAddresses -ErrorAction Stop
        return
    }
    if (@($Addresses).Count -eq 0) { throw "Static $AddressFamily rollback has no server addresses." }
    Set-DnsClientServerAddress -InputObject $familyObject[0] -ServerAddresses @($Addresses) -ErrorAction Stop
}

function Get-WtpRollbackActivePowerGuid {
    $text = (Invoke-WtpPowerCfgLimited @('/getactivescheme') | Out-String)
    if ($LASTEXITCODE -ne 0 -or $text -notmatch '(?i)([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})') {
        throw "Cannot read active power scheme: $($text.Trim())"
    }
    return $Matches[1].ToLowerInvariant()
}

function Test-WtpRollbackPowerScheme {
    param([string]$Guid)
    if (-not $Guid) { return $false }
    $text = (Invoke-WtpPowerCfgLimited @('/list') | Out-String)
    if ($LASTEXITCODE -ne 0) { throw "Cannot enumerate power schemes: $($text.Trim())" }
    return $text -match [regex]::Escape($Guid)
}

function Get-RenovationServiceMode {
    param([Parameter(Mandatory)][string]$Name)
    $escaped = $Name.Replace("'", "''")
    $service = Get-CimInstance -OperationTimeoutSec 30 Win32_Service -Filter ("Name='{0}'" -f $escaped) -ErrorAction Stop | Select-Object -First 1
    if (-not $service) { return $null }
    $delayed = 0
    if ([string]$service.StartMode -eq 'Auto') {
        try { $delayed = [int](Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" -Name DelayedAutoStart -ErrorAction Stop).DelayedAutoStart } catch { $delayed = 0 }
    }
    switch ([string]$service.StartMode) {
        'Auto'     { if ($delayed -eq 1) { 'delayed-auto' } else { 'auto' } }
        'Manual'   { 'demand' }
        'Disabled' { 'disabled' }
        'Boot'     { 'boot' }
        'System'   { 'system' }
        default    { [string]$service.StartMode }
    }
}
