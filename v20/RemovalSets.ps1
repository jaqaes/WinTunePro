# Loaded in the Engine module (Engine.psm1).
# AUDIT: A2-06 A2-07 - what the WinTunePro 19 manual Debloat and OEM menus offered, for the window's choice lists:
# the Appx sets Minimal, Safe and Gaming (core.ps1 Invoke-AppxSelectMenu) and the vendor service groups with
# their warnings (State.ps1 $script:VendorServiceGroups, oem.ps1 Invoke-VendorServicesMenu). The classic
# executor checks every name against the same lists (Classic.ps1 appx-remove and oem-apply).

function Get-Wtp20AppxPresets {
    # Minimal is a part of Safe; Gaming is the whole WinTunePro 19 Maximum Appx list.
    $minimal=@('Microsoft.BingNews','Microsoft.BingWeather','Microsoft.549981C3F5F10')
    $safe=$minimal+@('Microsoft.GetHelp','Microsoft.Getstarted','Microsoft.MicrosoftSolitaireCollection','Microsoft.WindowsFeedbackHub','Microsoft.ZuneVideo','Microsoft.ZuneMusic','Microsoft.MicrosoftOfficeHub')
    $gaming=@('Microsoft.BingNews','Microsoft.BingWeather','Microsoft.GetHelp','Microsoft.Getstarted','Microsoft.MicrosoftSolitaireCollection','Microsoft.People','Microsoft.Todos','Microsoft.WindowsFeedbackHub','Microsoft.WindowsMaps','Microsoft.ZuneVideo','Microsoft.ZuneMusic','Clipchamp.Clipchamp','MicrosoftTeams','Microsoft.PowerAutomateDesktop','Microsoft.MicrosoftOfficeHub','Microsoft.windowscommunicationsapps','Microsoft.549981C3F5F10')
    [ordered]@{manual=@();minimal=$minimal;safe=$safe;gaming=$gaming}
}

function Get-Wtp20AppxAllowlist {
    # The packages WinTunePro 19 offered for removal: the Maximum list (as Gaming) and the Ultra additions
    # (Xbox, Phone Link, Copilot, ...). The classic executor accepts exactly these names.
    $ultra=@('Microsoft.Microsoft3DViewer','Microsoft.MixedReality.Portal','Microsoft.SkypeApp','Microsoft.Office.OneNote','Microsoft.BingSearch','Microsoft.OutlookForWindows','Microsoft.YourPhone','Microsoft.GamingApp','Microsoft.XboxApp','Microsoft.Xbox.TCUI','Microsoft.XboxGamingOverlay','Microsoft.XboxGameOverlay','Microsoft.XboxIdentityProvider','Microsoft.XboxSpeechToTextOverlay','Microsoft.Copilot','MicrosoftWindows.Client.WebExperience')
    [pscustomobject]@{Maximum=@((Get-Wtp20AppxPresets).gaming);Ultra=$ultra}
}

function Get-Wtp20VendorServiceGroups {
    # Hardware helper services, never a driver, the GPU display container or a Windows service.
    # High marks a group whose loss is easy to miss (protected video, audio panel, plug-in licences).
    @(
        @{Id='nvidia';Name='NVIDIA (extras)';High=$false;Services=@('NvContainerLocalSystem','FvSvc')}
        @{Id='msi';Name='MSI';High=$false;Services=@('MSI_Central_Service','MSI_Companion_Service','MSI Foundation Service','Micro Star SCM','MSI Sendevsvc','Mystic_Light_Service','LightKeeperService')}
        @{Id='nahimic';Name='Nahimic (audio FX)';High=$false;Services=@('NahimicService')}
        @{Id='realtek';Name='Realtek (audio panel)';High=$true;Services=@('RtkAudioUniversalService')}
        @{Id='intel';Name='Intel (graphics/mgmt)';High=$true;Services=@('igfxCUIService2.0.0.0','igccservice','cplspcon','cphs','LMS','jhi_service')}
        @{Id='logitech';Name='Logitech';High=$false;Services=@('LGHUBUpdaterService','logi_lamparray_service')}
        @{Id='thrustmaster';Name='Thrustmaster';High=$false;Services=@('TmWinService','tmInstall')}
        @{Id='pace';Name='PACE (iLok licenses)';High=$true;Services=@('PaceLicenseDServices')}
    )
}

function Get-Wtp20ComputerMaker {
    try { return ([string](Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5 -ErrorAction Stop).Manufacturer).Trim() } catch { return '' }
}

function Get-Wtp20RemovalCandidates {
    # AUDIT: P1-06 - Appx packages and OEM services are read in the worker with one call each,
    # not one call per list entry on the window thread (Get-AppxPackage costs about a second).
    # AUDIT: A2-07 - OEM also lists the vendor groups with their warning; the detected maker's services
    # start ticked, everything else starts unticked.
    param([ValidateSet('appx','oem')][string]$Kind,[ValidateSet('pl','en')][string]$Language='pl')
    $items=New-Object System.Collections.Generic.List[object]
    if ($Kind -eq 'appx') {
        $installed=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($package in @(Get-AppxPackage -ErrorAction SilentlyContinue)) { [void]$installed.Add([string]$package.Name) }
        # AUDIT: A2-06 - the whole WinTunePro 19 list (Maximum and Ultra), not only the catalog's eight packages,
        # so the Minimal, Safe and Gaming sets can tick every package they name.
        $allow=Get-Wtp20AppxAllowlist
        $ultraNote=Get-Wtp20Text -Key 'appxUltraItem' -Language $Language
        # AUDIT: S10 - without Xbox Identity Provider, Xbox TCUI or the Xbox app no game signs in with an
        # Xbox account (Minecraft Bedrock, Forza, Game Pass, also the Steam editions). With Gaming Services
        # or the Xbox app installed the three packages are not offered; otherwise they carry a high-risk
        # warning that names the games.
        $signIn=@('Microsoft.XboxIdentityProvider','Microsoft.Xbox.TCUI','Microsoft.GamingApp')
        $xbox=$installed.Contains('Microsoft.GamingApp') -or $installed.Contains('Microsoft.XboxApp') -or [bool](Get-Service -Name 'GamingServices' -ErrorAction SilentlyContinue)
        $signInNote=(Get-Wtp20Text -Key 'vendorGroupHigh' -Language $Language)+' '+(Get-Wtp20Text -Key 'appxXboxSignIn' -Language $Language)
        $seen=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($name in @(@($allow.Maximum)+@($allow.Ultra) | Sort-Object)) {
            if (!$installed.Contains([string]$name) -or !$seen.Add([string]$name)) { continue }
            if ([string]$name -in $signIn) {
                if ($xbox) { continue }
                [void]$items.Add([pscustomobject]@{Id=[string]$name;Selected=$false;Title=([string]$name+' — '+$signInNote);State='installed'})
                continue
            }
            $title=if ([string]$name -in @($allow.Ultra)) { [string]$name+' — '+$ultraNote } else { [string]$name }
            [void]$items.Add([pscustomobject]@{Id=[string]$name;Selected=$false;Title=$title;State='installed'})
        }
    } else {
        $present=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        $starts=@{}
        foreach ($service in @(Get-Service -ErrorAction SilentlyContinue)) { [void]$present.Add([string]$service.Name); $starts[[string]$service.Name]=[string]$service.StartType }
        $maker=Get-Wtp20ComputerMaker
        $seen=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        # AUDIT: S7 - for the detected maker only the add-ons start ticked; a service that drives the
        # hardware (Fn keys, fans and performance modes, battery charge limit) starts unticked with a warning.
        $hardwareNote=(Get-Wtp20Text -Key 'vendorGroupHigh' -Language $Language)+' '+(Get-Wtp20Text -Key 'oemHardwareService' -Language $Language)
        foreach ($preset in @(Get-Wtp20OemPresets)) {
            $hit=$false
            foreach ($token in @($preset.Match)) { if ($maker -and $maker -like ('*'+$token+'*')) { $hit=$true } }
            foreach ($name in @($preset.Services)) {
                if ($present.Contains([string]$name) -and $seen.Add([string]$name)) {
                    $hardware=[string]$name -in @($preset.Hardware)
                    $title=[string]$preset.Vendor+' | '+[string]$name+$(if ($hardware) { ' — '+$hardwareNote } else { '' })
                    [void]$items.Add([pscustomobject]@{Id=[string]$name;Selected=($hit -and !$hardware);Title=$title;State=('start:'+$starts[[string]$name])})
                }
            }
        }
        foreach ($group in @(Get-Wtp20VendorServiceGroups)) {
            $warning=Get-Wtp20Text -Key ('vendorGroup_'+$group.Id) -Language $Language
            if ($group.High) { $warning=(Get-Wtp20Text -Key 'vendorGroupHigh' -Language $Language)+' '+$warning }
            foreach ($name in @($group.Services)) {
                if ($present.Contains([string]$name) -and $seen.Add([string]$name)) {
                    [void]$items.Add([pscustomobject]@{Id=[string]$name;Selected=$false;Title=([string]$group.Name+' | '+[string]$name+' — '+$warning);State=('start:'+$starts[[string]$name])})
                }
            }
        }
    }
    $result=New-Wtp20SuiteText @(,@('removalListed',$items.Count))
    $result | Add-Member -NotePropertyName Candidates -NotePropertyValue $items.ToArray()
    return $result
}
