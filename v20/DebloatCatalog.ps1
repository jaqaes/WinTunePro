# AUDIT: P0-05 - one Debloat catalog for the consent window and the executor. The window lists
# what these lists select on this computer; the executor changes only the items the user approved.

function Get-Wtp20DebloatTierTable {
    $standardServices=@('SysMain','WSearch','DiagTrack','dmwappushservice','MapsBroker','WMPNetworkSvc','RetailDemo','DoSvc','lfsvc','wisvc','WerSvc','PcaSvc','WdiSystemHost','diagnosticshub.standardcollector.service')
    $aggressiveServices=@($standardServices+@('Spooler','Fax','RemoteRegistry','XblAuthManager','XblGameSave','XboxNetApiSvc','XboxGipSvc','PhoneSvc','SCardSvr','SharedAccess'))
    # AUDIT: DB-07 - FontCache3.0.0.0 left the list: stopping it slows the start of every WPF program, WinTunePro too.
    $maximumServices=@($aggressiveServices+@('PrintNotify','WpnService','WPDBusEnum'))
    $ultraServices=@($maximumServices+@('WbioSrvc','TabletInputService','SEMgrSvc','WalletService','WpcMonSvc','stisvc','CscService','WebClient','TrkWks','icssvc','SensorDataService','SensorService','SensrSvc','perceptionsimulation'))
    # AUDIT: DB-10 - msedgewebview2 left the list: Widgets, Teams and the new Outlook start it again at once.
    $standardApps=@('chrome','msedge','firefox','brave','opera','discord','OneDrive','Teams','ms-teams','Slack','Spotify','Dropbox','GoogleDriveFS','Skype','WhatsApp','Telegram','YourPhone','PhoneExperienceHost','GameBar','GameBarFTServer','WidgetService','Widgets')
    $aggressiveApps=@($standardApps+@('steam','steamwebhelper','SteamService','EpicGamesLauncher','EpicWebHelper','EpicOnlineServices','Battle.net','GalaxyClient','RiotClient','EADesktop','Origin','lghub','lghub_agent','iCUE','ArmouryCrate.UserSessionHelper','RzSynapse','Zoom'))
    $maximumApps=@($aggressiveApps+@('AdobeARM','AdobeIPCBroker','CCXProcess','GoogleUpdate','GoogleUpdateCore','GoogleCrashHandler','jusched','vmware-tray'))
    # AUDIT: P0-05 - durations the window offers and the executor accepts: Standard until restart,
    # Aggressive until restart or persistent, Maximum and Ultra persistent only.
    $table=@{
        standard=@{Services=$standardServices;Apps=$standardApps;Persist=$false;Durations=@('temporary')}
        aggressive=@{Services=$aggressiveServices;Apps=$aggressiveApps;Persist=$false;Durations=@('temporary','persistent')}
        maximum=@{Services=$maximumServices;Apps=$maximumApps;Persist=$true;Durations=@('persistent')}
        ultra=@{Services=$ultraServices;Apps=$maximumApps;Persist=$true;Durations=@('persistent')}
    }
    return ,$table
}

function Test-Wtp20DebloatDuration {
    # AUDIT: P0-05 - true only for a tier and duration pair the window offers.
    param([string]$Tier,[bool]$Persist)
    $table=Get-Wtp20DebloatTierTable
    if (!$Tier -or !$table.ContainsKey($Tier)) { return $false }
    $id=if ($Persist) { 'persistent' } else { 'temporary' }
    return (@($table[$Tier].Durations) -contains $id)
}

function Get-Wtp20DebloatLaunchers {
    # AUDIT: DB-12 - game launchers and voice chat. None of them is closed while a game runs.
    @('steam','steamwebhelper','SteamService','EpicGamesLauncher','EpicWebHelper','EpicOnlineServices','Battle.net','GalaxyClient','RiotClient','RiotClientServices','RiotClientUx','EADesktop','Origin','upc','UbisoftConnect','discord')
}

function Get-Wtp20DebloatPeripheralApps {
    # AUDIT: DB-11 - mouse DPI, lighting and fan curves live in these apps. They are never preselected.
    @('lghub','lghub_agent','iCUE','ArmouryCrate.UserSessionHelper','RzSynapse')
}

function Get-Wtp20DebloatDisabledServices {
    # AUDIT: B14-P3 - Maximum and Ultra set these services to Disabled instead of Manual: Windows
    # starts them again through triggers within minutes, so Manual changed nothing the user could
    # see. Optional: Disabled only when the user keeps the tick (preselected). Everything else that
    # Debloat touches stays Manual (DoSvc, WSearch, WpnService, Spooler, WdiSystemHost, Xbox).
    [pscustomobject]@{
        Always=@('DiagTrack','dmwappushservice','MapsBroker','RetailDemo','WMPNetworkSvc','wisvc','PcaSvc','diagnosticshub.standardcollector.service','Fax','PhoneSvc','WalletService','SEMgrSvc','perceptionsimulation','TrkWks')
        Optional=@('lfsvc','WerSvc')
    }
}

function Get-Wtp20DebloatAppGroup {
    # AUDIT: B14-P2 S5 - which programs the consent window ticks in advance. Messengers, cloud
    # clients, launchers and background helpers are ticked; browsers (open tabs) and the
    # programs that hold mouse, lighting and fan settings (DB-11) are not.
    param([string]$Name)
    $lower=([string]$Name).ToLowerInvariant()
    if (@(Get-Wtp20DebloatPeripheralApps | ForEach-Object { $_.ToLowerInvariant() }) -contains $lower) { return 'peripheral' }
    if ($lower -in @('chrome','msedge','firefox','brave','opera')) { return 'browser' }
    if (@(Get-Wtp20DebloatLaunchers | ForEach-Object { $_.ToLowerInvariant() }) -contains $lower) { return 'launcher' }
    if ($lower -in @('onedrive','dropbox','googledrivefs')) { return 'cloud' }
    if ($lower -in @('teams','ms-teams','slack','skype','whatsapp','telegram','zoom','spotify')) { return 'messenger' }
    return 'background'
}

function Get-Wtp20DebloatVendorClass {
    # AUDIT: W5 W7 - autostart entries and vendor tasks: updaters and the software that drives the
    # hardware are offered unticked with what stops; the rest (messengers, cloud, launchers) stays
    # in the list. Updaters first: Lenovo and SupportAssist tasks also deliver BIOS updates.
    param([string]$Text)
    $lower=([string]$Text).ToLowerInvariant()
    # Discord and Teams start through "Update.exe --processStart App.exe": that entry starts the app.
    $lower=$lower -replace 'update\.exe("?\s+--?processstart)','$1'
    if ($lower -match 'update|adobearm|armsvc|c2rclient|clicktorun|onedrivestandalone|supportassist|\\lenovo\\|lenovo vantage|imcontroller|jusched') { return 'updater' }
    foreach ($token in @('armoury','\asus\','lightingservice','icue','corsair','razer','synapse','lghub','\logi','logi_','logitech','steelseries','nzxt','gigabyte','\msi\','msi\','mystic','dragon center','nahimic','lenovo','vantage','hpsupport','hp support','nvidia','geforce','realtek','dolby','alienware','omen')) {
        if ($lower.Contains($token)) { return 'hardware' }
    }
    return 'app'
}

function Test-Wtp20DebloatPolicyEdition {
    # AUDIT: N9 - DisableWindowsConsumerFeatures works only in Enterprise and Education.
    try {
        $edition=[string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name EditionID -ErrorAction Stop).EditionID
        return ($edition -match '^(Enterprise|Education|ServerStandard|ServerDatacenter|IoTEnterprise)')
    } catch { return $false }
}

function Get-Wtp20RunningGames {
    # AUDIT: DB-12 - a process with a window, started from a game library folder, counts as a
    # running game. Launcher folders and launcher processes do not count.
    param([int]$SessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId)
    $markers=@('\steamapps\common\','\epic games\','\riot games\','\gog galaxy\games\','\gog games\','\ea games\','\origin games\','\ubisoft game launcher\games\','\xboxgames\')
    $launcherFolders=@('\epic games\launcher\','\riot games\riot client\')
    $launchers=@(Get-Wtp20DebloatLaunchers)
    $found=New-Object System.Collections.Generic.List[string]
    foreach ($process in @(Get-Process -ErrorAction SilentlyContinue)) {
        try {
            if ($process.SessionId -ne $SessionId -or $launchers -contains $process.ProcessName) { continue }
            if ($process.MainWindowHandle -eq [IntPtr]::Zero) { continue }
            $path=[string]$process.Path
            if (!$path) { continue }
            $lower=$path.ToLowerInvariant()
            if (@($launcherFolders | Where-Object { $lower.Contains($_) }).Count) { continue }
            if (@($markers | Where-Object { $lower.Contains($_) }).Count) { [void]$found.Add([string]$process.ProcessName) }
        } catch { continue }
    }
    return @($found | Sort-Object -Unique)
}

function Get-Wtp20DebloatDeviceFacts {
    # AUDIT: DB-01 DB-02 DB-03 DB-04 DB-05 - read-only facts for the service rules. A read that
    # fails counts as "present", so the related services are skipped instead of guessed.
    $facts=[ordered]@{Xbox=$true;Biometric=$true;Touch=$true;Sensors=$true;Imaging=$true;SmartCard=$true;Domain=$true;Printers=$true;Virtualization=$true}
    # AUDIT: S9 - the Hyper-V default switch and WSL2 NAT use SharedAccess (ICS) for NAT and DHCP.
    try { $facts.Virtualization=[bool]@(Get-Service -Name 'vmms','vmcompute','WSLService','LxssManager' -ErrorAction SilentlyContinue).Count } catch { $facts.Virtualization=$true }
    try {
        $facts.Xbox=[bool](Get-Service -Name 'GamingServices' -ErrorAction SilentlyContinue) -or
            [bool]@(Get-AppxPackage -Name 'Microsoft.GamingApp' -ErrorAction Stop).Count -or
            [bool]@(Get-AppxPackage -Name 'Microsoft.XboxApp' -ErrorAction Stop).Count
    } catch { $facts.Xbox=$true }
    try {
        $devices=@(Get-CimInstance -Query 'SELECT PNPClass,CompatibleID FROM Win32_PnPEntity' -OperationTimeoutSec 15 -ErrorAction Stop)
        $classes=@($devices | ForEach-Object { [string]$_.PNPClass })
        $compatible=@($devices | ForEach-Object { @($_.CompatibleID) } | Where-Object { $_ } | ForEach-Object { [string]$_ })
        $facts.Biometric=$classes -contains 'Biometric'
        # HID digitizer page 0x0D: usage 0x04 is a touch screen, 0x02 a pen.
        $facts.Touch=[bool]@($compatible | Where-Object { $_ -like 'HID_DEVICE_UP:000D_U:0004*' -or $_ -like 'HID_DEVICE_UP:000D_U:0002*' }).Count
        $facts.Sensors=$classes -contains 'Sensor'
        $facts.Imaging=$classes -contains 'Image'
        $facts.SmartCard=$classes -contains 'SmartCardReader'
    } catch { $null=$_ }
    try { $facts.Domain=[bool](Get-CimInstance -ClassName Win32_ComputerSystem -OperationTimeoutSec 10 -ErrorAction Stop).PartOfDomain } catch { $facts.Domain=$true }
    try {
        # Print to PDF, XPS, Fax and OneNote are virtual; their ports are not real printers.
        $virtual='^(PORTPROMPT:|SHRFAX:|nul:|FILE:|XPSPort:|ONENOTE|OneNote|Microsoft\.Office\.OneNote)'
        $facts.Printers=[bool]@(Get-CimInstance -ClassName Win32_Printer -OperationTimeoutSec 10 -ErrorAction Stop | Where-Object { [string]$_.PortName -notmatch $virtual }).Count
    } catch { $facts.Printers=$true }
    return [pscustomobject]$facts
}

function Get-Wtp20DebloatServiceRules {
    # AUDIT: DB-01 DB-02 DB-03 DB-04 DB-05 DB-06 DB-08 DB-09 - per-service conditions.
    # Mode skip: not changed, with the reason. Mode optional: offered unchecked, runs only when
    # ticked. Mode note: changed as listed, with what the user will notice.
    param($Facts=(Get-Wtp20DebloatDeviceFacts))
    $rules=@{}
    $add={
        param([string[]]$Names,[string]$Mode,[string]$Pl,[string]$En)
        foreach ($name in $Names) { $rules[$name]=[pscustomobject]@{Mode=$Mode;Pl=$Pl;En=$En} }
    }
    if ($Facts.Xbox) { & $add @('XblAuthManager','XblGameSave','XboxNetApiSvc','XboxGipSvc') 'skip' 'pominięta: są Gaming Services lub aplikacja Xbox (logowanie, Game Pass, zapisy w chmurze, kontrolery)' 'skipped: Gaming Services or the Xbox app is installed (sign-in, Game Pass, cloud saves, controllers)' }
    if ($Facts.Biometric) { & $add @('WbioSrvc') 'skip' 'pominięta: komputer ma czytnik biometryczny (Windows Hello)' 'skipped: this computer has a biometric reader (Windows Hello)' }
    if ($Facts.Touch) { & $add @('TabletInputService') 'skip' 'pominięta: ekran dotykowy lub pióro (klawiatura dotykowa, pismo odręczne)' 'skipped: touch screen or pen (touch keyboard, handwriting)' }
    if ($Facts.Sensors -or $Facts.Touch) { & $add @('SensorDataService','SensorService','SensrSvc') 'skip' 'pominięta: komputer ma czujniki (autoobrót, automatyczna jasność)' 'skipped: this computer has sensors (auto-rotation, adaptive brightness)' }
    if ($Facts.Domain -or $Facts.SmartCard) { & $add @('SCardSvr') 'skip' 'pominięta: komputer w domenie albo z czytnikiem kart inteligentnych' 'skipped: domain computer or a smart card reader is present' }
    if ($Facts.Domain) { & $add @('WebClient','CscService') 'skip' 'pominięta: komputer w domenie (dyski WebDAV, pliki offline)' 'skipped: domain computer (WebDAV drives, offline files)' }
    if ($Facts.Printers) { & $add @('Spooler','PrintNotify') 'skip' 'pominięta: wykryto drukarkę' 'skipped: a printer was found' }
    if ($Facts.Imaging) { & $add @('stisvc') 'skip' 'pominięta: wykryto skaner lub urządzenie obrazu' 'skipped: a scanner or imaging device was found' }
    & $add @('SharedAccess','icssvc') 'optional' 'hotspot mobilny i udostępnianie internetu przestaną działać; zaznacz tylko, jeśli ich nie używasz' 'mobile hotspot and internet sharing stop working; tick only if you do not use them'
    # AUDIT: S9 - with Hyper-V, Windows Sandbox, Docker or WSL the NAT network needs SharedAccess.
    if ($Facts.PSObject.Properties['Virtualization'] -and $Facts.Virtualization) { & $add @('SharedAccess') 'skip' 'pominięta: jest Hyper-V, WSL lub kontenery (sieć NAT maszyn wirtualnych korzysta z tej usługi)' 'skipped: Hyper-V, WSL or containers are present (the virtual machines NAT network uses this service)' }
    # AUDIT: N10 - Microsoft Family (screen time, content limits for a child account) needs WpcMonSvc.
    & $add @('WpcMonSvc') 'optional' 'Microsoft Family (limity czasu i treści na koncie dziecka) przestanie działać; zaznacz tylko bez kont dzieci' 'Microsoft Family (screen time and content limits on a child account) stops working; tick only without child accounts'
    & $add @('WpnService') 'optional' 'powiadomienia, także z komunikatorów, przestaną przychodzić; zaznacz tylko, jeśli ich nie potrzebujesz' 'notifications, from messengers too, stop arriving; tick only if you do not need them'
    & $add @('WSearch') 'note' 'wyszukiwanie w menu Start i w Outlooku będzie wolniejsze lub niepełne' 'search in Start and in Outlook becomes slower or incomplete'
    & $add @('DoSvc') 'note' 'pobieranie aktualizacji i aplikacji ze Sklepu może być wolniejsze lub zawodzić' 'downloads of updates and Store apps can be slower or fail'
    return $rules
}

function Get-Wtp20DebloatPlanHash {
    # AUDIT: P0-05 D-09 - binds the approved list to the request. Ordinal sorting keeps the
    # value the same in the window and in the elevated process.
    param([string]$Tier,[bool]$Persist,[string[]]$Keys,$Known=@(),[string[]]$Apps=@())
    $list=New-Object System.Collections.Generic.List[string]
    foreach ($key in @($Keys)) { if ($key) { [void]$list.Add(([string]$key).ToLowerInvariant()) } }
    $sorted=$list.ToArray()
    [Array]::Sort($sorted,[StringComparer]::Ordinal)
    $unique=New-Object System.Collections.Generic.List[string]
    foreach ($key in $sorted) { if (!$unique.Count -or $unique[$unique.Count-1] -cne $key) { [void]$unique.Add($key) } }
    $observations=@(foreach ($row in @($Known | Where-Object { $_ } | Sort-Object Key)) {
        [ordered]@{Key=([string]$row.Key).ToLowerInvariant();Text=[string]$row.En}
    })
    $appsSorted=@($Apps | ForEach-Object { ([string]$_).ToLowerInvariant() } | Sort-Object -Unique)
    $text=[ordered]@{Tier=$Tier.ToLowerInvariant();Persist=$Persist;Keys=$unique.ToArray();Known=$observations;Apps=$appsSorted} | ConvertTo-Json -Depth 6 -Compress
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return (-join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text)) | ForEach-Object { $_.ToString('X2') })) }
    finally { $sha.Dispose() }
}

function Close-Wtp20DebloatApps {
    # AUDIT: D-14 P0-05 DB-12 - a polite close first: CloseMainWindow, then up to 10 s of waiting.
    # Programs that are still open come back to the window, which asks before any forced close.
    # Launchers stay open while a game runs.
    param([string[]]$Names,[ValidateRange(1,60)][int]$TimeoutSec=10)
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    $games=@(Get-Wtp20RunningGames -SessionId $session)
    $launchers=@(Get-Wtp20DebloatLaunchers)
    $allowed=@((Get-Wtp20DebloatTierTable).maximum.Apps)
    $targets=New-Object System.Collections.Generic.List[object]
    $kept=New-Object System.Collections.Generic.List[string]
    foreach ($name in @($Names | Where-Object { $_ } | Sort-Object -Unique)) {
        if ($allowed -notcontains $name) { continue }
        if ($games.Count -and $launchers -contains $name) { [void]$kept.Add($name); continue }
        foreach ($process in @(Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session })) {
            try { [void]$process.CloseMainWindow() } catch { $null=$_ }
            [void]$targets.Add([pscustomobject]@{Name=$name;Process=$process})
        }
    }
    $deadline=[DateTime]::UtcNow.AddSeconds($TimeoutSec)
    foreach ($target in $targets) {
        $left=[int][Math]::Max(0,($deadline-[DateTime]::UtcNow).TotalMilliseconds)
        try { [void]$target.Process.WaitForExit($left) } catch { $null=$_ }
    }
    $remaining=@($targets | Where-Object { try { !$_.Process.HasExited } catch { $false } } | ForEach-Object Name | Sort-Object -Unique)
    $closed=@($targets | ForEach-Object Name | Sort-Object -Unique | Where-Object { $remaining -notcontains $_ })
    [pscustomobject]@{Closed=$closed;Remaining=$remaining;KeptForGame=@($kept);Games=$games}
}
