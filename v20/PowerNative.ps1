function ConvertTo-Wtp20NativeArgument {
    # Windows argument quoting (CommandLineToArgvW rules): spaces, quotes and trailing backslashes
    # reach the tool as one argument.
    param([AllowEmptyString()][string]$Value)
    if ($Value.Length -and $Value -notmatch '[\s"]') { return $Value }
    $text=[regex]::Replace($Value,'(\\*)"','$1$1\"')
    $text=[regex]::Replace($text,'(\\+)$','$1$1')
    return '"'+$text+'"'
}

function Get-Wtp20OemEncoding {
    # AUDIT: RC4-10 - a console tool started without a window (powercfg) writes in the system OEM code page
    # (852 on Polish Windows), whatever [Console]::OutputEncoding says: classic\Classic.ps1 sets that to UTF-8
    # for the whole process, and plan names then lost their Polish letters (U+FFFD). $null: keep the default.
    try {
        $page=[int][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Nls\CodePage','OEMCP',0)
        if ($page -le 0) { $page=[Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage }
        return [Text.Encoding]::GetEncoding($page)
    } catch { return $null }
}

function Invoke-Wtp20NativeTool {
    # AUDIT: Z-13 - an external tool runs as a child process with a time limit; a hung call is ended
    # and reported instead of freezing the window or the elevated worker. Output is decoded with the
    # system OEM code page in which the tool writes (RC4-10).
    param([Parameter(Mandatory=$true)][string]$Path,[string[]]$Arguments=@(),[int]$TimeoutMs=60000)
    $start=New-Object System.Diagnostics.ProcessStartInfo
    $start.FileName=$Path
    $start.Arguments=(@($Arguments | ForEach-Object { ConvertTo-Wtp20NativeArgument ([string]$_) }) -join ' ')
    $start.UseShellExecute=$false
    $start.CreateNoWindow=$true
    $start.RedirectStandardOutput=$true
    $start.RedirectStandardError=$true
    $oem=Get-Wtp20OemEncoding
    if ($oem) { $start.StandardOutputEncoding=$oem; $start.StandardErrorEncoding=$oem }
    $process=[System.Diagnostics.Process]::Start($start)
    try {
        $output=$process.StandardOutput.ReadToEndAsync()
        $errors=$process.StandardError.ReadToEndAsync()
        if (!$process.WaitForExit($TimeoutMs)) {
            try { $process.Kill() } catch { $null=$_ }
            throw ('tool_timeout: '+[IO.Path]::GetFileName($Path))
        }
        if (![Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($output,$errors),1000)) { throw ('tool_output_timeout: '+[IO.Path]::GetFileName($Path)) }
        $text=($output.Result+$errors.Result).TrimEnd("`r","`n")
        $lines=if ($text.Length) { [regex]::Split($text,'\r?\n') } else { @() }
        [pscustomobject]@{ExitCode=$process.ExitCode;Lines=@($lines)}
    } finally { $process.Dispose() }
}

function Invoke-Wtp20PowerCfg {
    param([string[]]$Arguments)
    $path=Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
    # AUDIT: Z-13 - 60 seconds; after that powercfg is ended by its PID and the window names the cause.
    try { $run=Invoke-Wtp20NativeTool -Path $path -Arguments $Arguments -TimeoutMs 60000 }
    catch { if ([string]$_.Exception.Message -like 'tool_timeout*') { throw 'powercfg_timeout' }; throw }
    if ($run.ExitCode -ne 0) {
        $message=($run.Lines -join [Environment]::NewLine).Trim()
        if ($message -match '(?i)\b0x(?:522|5)\b|access is denied|odmowa dostępu') {
            throw 'powercfg_permission_denied'
        }
        throw ('powercfg_failed: '+$message)
    }
    return $run.Lines
}

function Get-Wtp20ActivePowerGuid {
    $output=Invoke-Wtp20PowerCfg '/getactivescheme'
    $matches=[regex]::Matches(($output -join ' '),'\b[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\b')
    if ($matches.Count -lt 1) { throw 'power_active_unavailable' }
    return $matches[0].Value.ToLowerInvariant()
}

function Set-Wtp20ActivePowerGuid {
    param([string]$Guid)
    if ($Guid -notmatch $script:powerGuidPattern) { throw 'invalid_power_guid' }
    Invoke-Wtp20PowerCfg @('/setactive',$Guid) | Out-Null
    for ($check=0; $check -lt 6; $check++) {
        if ((Get-Wtp20ActivePowerGuid) -eq $Guid) { return }
        Start-Sleep -Milliseconds 150
    }
    throw 'power_readback_mismatch'
}

# AUDIT: D-17 - the Windows power mode (the slider in Settings). On Modern Standby laptops it,
# not the plan, usually controls performance, and custom plans may be hidden. Overlay GUIDs:
$script:wtp20PowerModes=[ordered]@{
    efficiency='961cc777-2547-4f9d-8174-7d86181b8a7a'
    balanced='00000000-0000-0000-0000-000000000000'
    performance='3af9b8d9-7c97-431d-ad78-34a8bfea439f'
    best='ded574b5-45a0-4f42-8737-46345c09c238'
}

function Get-Wtp20PowerMode {
    $type=Initialize-Wtp20Native
    $guid=[string]$type::PowerMode()
    $name=$null
    foreach ($key in @($script:wtp20PowerModes.Keys)) { if ($script:wtp20PowerModes[$key] -eq $guid) { $name=$key } }
    $caps=$null
    try { $caps=Get-Wtp20PowerCapabilities } catch { $caps=$null }
    [pscustomobject]@{Available=[bool]$guid;Guid=$(if ($guid) { $guid } else { $null });Mode=$name
        ModernStandby=$(if ($caps) { [bool]$caps.ModernStandby } else { $null })}
}

function Set-Wtp20PowerMode {
    # The same per-user switch as the Settings slider; no administrator. The call is not
    # documented, so the mode is read back; "Verified" false means: use ms-settings:powersleep.
    param([Parameter(Mandatory=$true)][ValidateSet('efficiency','balanced','performance','best')][string]$Mode,[switch]$Consent)
    if (!$Consent) { throw 'consent_required' }
    if (Test-Wtp20DomainMember) { throw 'domain_read_only' } # AUDIT: NF-07
    $type=Initialize-Wtp20Native
    $before=[string]$type::PowerMode()
    if (!$before) { throw 'power_mode_unavailable' }
    $target=$script:wtp20PowerModes[$Mode]
    $code=$type::SetPowerMode($target)
    $after=$before
    for ($check=0; $check -lt 5; $check++) {
        Start-Sleep -Milliseconds 150
        $after=[string]$type::PowerMode()
        if ($after -eq $target) { break }
    }
    [pscustomobject]@{Mode=$Mode;Before=$before;After=$after;Code=[int]$code;Verified=($after -eq $target)}
}

function Get-Wtp20AcPowerState {
    # GetSystemPowerStatus exposes the AC line explicitly, including Unknown (255).
    # AUDIT: D-21 - from the one shared native class (Native.ps1).
    $type=Initialize-Wtp20Native
    $state=$type::ReadAcLine()
    [pscustomobject]@{OnAC=($state -eq 1);Source=$(switch ($state) {1 {'ac'} 0 {'battery'} default {'unknown'}})}
}
