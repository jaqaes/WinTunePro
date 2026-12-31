# Part of v20\shared: v19 functions used by the WinTunePro 20 window and by v20\classic,
# from the WinTunePro 19 files scripts\menu_games_v181.ps1 (MIG-09 changes are marked AUDIT).

function ConvertTo-Wtp19NormalizedPath {
    # Steam writes SteamPath as c:/program files (x86)/steam; the libraries
    # file uses escaped backslashes. One normalized form avoids duplicates.
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    try { return ([IO.Path]::GetFullPath($Path.Replace('/','\'))).TrimEnd('\') } catch { return '' }
}

function Add-Wtp19UniquePath {
    param([System.Collections.Generic.List[string]]$List,[hashtable]$Seen,[string]$Path)
    $normalized = ConvertTo-Wtp19NormalizedPath -Path $Path
    if (-not $normalized) { return }
    $identity = $normalized.ToLowerInvariant()
    if ($Seen.ContainsKey($identity)) { return }
    $Seen[$identity] = $true
    [void]$List.Add($normalized)
}

function Get-Wtp19InstalledApplications {
    # Read only. Steam libraries, Epic manifests and Windows uninstall registration.
    $items=New-Object System.Collections.Generic.List[object]
    $steamRoots=New-Object System.Collections.Generic.List[string]
    $steamSeen=@{}
    foreach ($key in @('HKCU:\Software\Valve\Steam','HKLM:\SOFTWARE\WOW6432Node\Valve\Steam')) {
        $entry=Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
        foreach ($property in @('SteamPath','InstallPath')) {
            if ($null -ne $entry -and $entry.PSObject.Properties[$property] -and $entry.$property) { Add-Wtp19UniquePath -List $steamRoots -Seen $steamSeen -Path ([string]$entry.$property) }
        }
    }
    if (${env:ProgramFiles(x86)}) { Add-Wtp19UniquePath -List $steamRoots -Seen $steamSeen -Path (Join-Path ${env:ProgramFiles(x86)} 'Steam') }
    foreach ($steam in @($steamRoots.ToArray())) {
        $libraryFile=Join-Path $steam 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $libraryFile -PathType Leaf) {
            # AUDIT: N4 - Steam writes UTF-8 without a BOM; PS 5.1 would read it as ANSI and miss a
            # library folder with Polish letters in its path.
            $content=Get-Content -LiteralPath $libraryFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            foreach ($match in [regex]::Matches([string]$content,'"path"\s+"([^"]+)"')) { Add-Wtp19UniquePath -List $steamRoots -Seen $steamSeen -Path ($match.Groups[1].Value.Replace('\\','\')) }
        }
    }
    $gameSeen=@{}
    foreach ($steam in @($steamRoots.ToArray())) {
        $apps=Join-Path $steam 'steamapps'
        foreach ($manifest in @(Get-ChildItem -LiteralPath $apps -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) {
            $content=Get-Content -LiteralPath $manifest.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            $name=[regex]::Match([string]$content,'"name"\s+"([^"]+)"').Groups[1].Value
            $folder=[regex]::Match([string]$content,'"installdir"\s+"([^"]+)"').Groups[1].Value
            # Reject manifest traversal; discovery never trusts a launcher command.
            if (-not $name -or -not $folder -or $folder -match '[\\/:]' -or $folder -in @('.','..')) { continue }
            $path=Join-Path (Join-Path $apps 'common') $folder
            $gameIdentity=(ConvertTo-Wtp19NormalizedPath -Path $path).ToLowerInvariant()
            if ($gameSeen.ContainsKey($gameIdentity)) { continue }
            if (Test-Path -LiteralPath $path -PathType Container) { $gameSeen[$gameIdentity]=$true; [void]$items.Add([pscustomobject]@{Title=$name;InstallPath=$path;Source='Steam';Kind='game'}) }
        }
    }
    if ($env:ProgramData) {
        $epic=Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
        foreach ($manifest in @(Get-ChildItem -LiteralPath $epic -Filter '*.item' -File -ErrorAction SilentlyContinue)) {
            try {
                $entry=Get-Content -LiteralPath $manifest.FullName -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                if ($entry.DisplayName -and $entry.InstallLocation -and (Test-Path -LiteralPath $entry.InstallLocation -PathType Container)) {
                    [void]$items.Add([pscustomobject]@{Title=[string]$entry.DisplayName;InstallPath=[string]$entry.InstallLocation;Source='Epic';Kind='game'})
                }
            } catch { Write-Verbose ('Unreadable Epic manifest: '+$manifest.Name) }
        }
    }
    # AUDIT: NF-02 - GOG Galaxy and Ubisoft Connect register their games under HKLM; read only.
    foreach ($root in @('HKLM:\SOFTWARE\WOW6432Node\GOG.com\Games','HKLM:\SOFTWARE\GOG.com\Games')) {
        foreach ($key in @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
            $entry=Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
            if ($null -eq $entry) { continue }
            $name=if ($entry.PSObject.Properties['gameName']) { ([string]$entry.gameName).Trim() } else { '' }
            $path=if ($entry.PSObject.Properties['path']) { ConvertTo-Wtp19NormalizedPath -Path ([string]$entry.path) } else { '' }
            if (-not $name -or -not $path -or -not (Test-Path -LiteralPath $path -PathType Container)) { continue }
            $gameIdentity=$path.ToLowerInvariant()
            if ($gameSeen.ContainsKey($gameIdentity)) { continue }
            $gameSeen[$gameIdentity]=$true
            [void]$items.Add([pscustomobject]@{Title=$name;InstallPath=$path;Source='GOG';Kind='game'})
        }
    }
    foreach ($root in @('HKLM:\SOFTWARE\WOW6432Node\Ubisoft\Launcher\Installs','HKLM:\SOFTWARE\Ubisoft\Launcher\Installs')) {
        foreach ($key in @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
            $entry=Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
            $path=if ($null -ne $entry -and $entry.PSObject.Properties['InstallDir']) { ConvertTo-Wtp19NormalizedPath -Path ([string]$entry.InstallDir) } else { '' }
            if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Container)) { continue }
            $gameIdentity=$path.ToLowerInvariant()
            if ($gameSeen.ContainsKey($gameIdentity)) { continue }
            $gameSeen[$gameIdentity]=$true
            # Ubisoft keeps no title here; the game folder carries the name.
            [void]$items.Add([pscustomobject]@{Title=(Split-Path -Leaf $path);InstallPath=$path;Source='Ubisoft Connect';Kind='game'})
        }
    }
    foreach ($key in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')) {
        foreach ($entry in @(Get-ChildItem -LiteralPath $key -ErrorAction SilentlyContinue | Get-ItemProperty -ErrorAction SilentlyContinue)) {
            if (-not (Test-Wtp19UserFacingUninstallEntry -Entry $entry)) {continue}
            $path='';if ($entry.PSObject.Properties['InstallLocation']) {$path=[string]$entry.InstallLocation}
            [void]$items.Add([pscustomobject]@{Title=([string]$entry.DisplayName).Trim();InstallPath=$path;Source='Windows';Kind='application'})
        }
    }
    # x86/x64 and per-user/machine registrations of one product collapse to
    # one row; a game found in Steam/Epic wins over its Windows registration.
    $unique=New-Object System.Collections.Generic.List[object]
    $seen=@{}
    foreach ($item in @($items.ToArray() | Sort-Object @{Expression={if($_.Kind -eq 'game'){0}else{1}}},Title)) {
        $identity=([string]$item.Title).Trim().ToLowerInvariant()
        if ($seen.ContainsKey($identity)) {continue}
        $seen[$identity]=$true
        [void]$unique.Add($item)
    }
    return @($unique.ToArray() | Sort-Object @{Expression={if($_.Kind -eq 'game'){0}else{1}}},Title)
}

function Test-Wtp19UserFacingUninstallEntry {
    # Windows' own Programs list rules: hidden components, updates and child
    # entries of another product are not shown to the user.
    param($Entry)
    if ($null -eq $Entry) { return $false }
    if (-not $Entry.PSObject.Properties['DisplayName'] -or [string]::IsNullOrWhiteSpace([string]$Entry.DisplayName)) { return $false }
    if ($Entry.PSObject.Properties['SystemComponent'] -and [int]$Entry.SystemComponent -eq 1) { return $false }
    foreach ($name in @('ParentKeyName','ParentDisplayName')) {
        if ($Entry.PSObject.Properties[$name] -and -not [string]::IsNullOrWhiteSpace([string]$Entry.$name)) { return $false }
    }
    if ($Entry.PSObject.Properties['ReleaseType'] -and [string]$Entry.ReleaseType -match '(?i)update|hotfix|security') { return $false }
    if ([string]$Entry.DisplayName -match '^(?i)(Security Update|Update for|Hotfix for)\b|\bKB\d{6,}\b') { return $false }
    return $true
}

function Get-Wtp19RunningApplications {
    param([switch]$IncludeBrowsers)
    $catalog=Get-Wtp18GamePresetCatalog -ProjectRoot $script:Wtp181MenuProjectRoot
    $browsers=@{chrome='Google Chrome';msedge='Microsoft Edge';firefox='Mozilla Firefox';brave='Brave';opera='Opera';vivaldi='Vivaldi'}
    $currentSession=(Get-Process -Id $PID -ErrorAction Stop).SessionId
    foreach ($process in @(Get-Process -ErrorAction Stop | Sort-Object ProcessName,Id)) {
        try {
            if ($process.Id -eq $PID -or $process.SessionId -ne $currentSession) {continue}
            $known=@($catalog.Games | Where-Object { @($_.processNames | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) }) -contains $process.ProcessName })
            $browser=$browsers.ContainsKey($process.ProcessName)
            if ($browser -and -not $IncludeBrowsers) {continue}
            # javaw is accepted only if the existing Minecraft identity check succeeds.
            if ($process.ProcessName -ieq 'javaw' -and @((Get-Wtp18GameProcess -ProcessName javaw) | Where-Object Id -eq $process.Id).Count -ne 1) {continue}
            # An unknown/background process is not guessed to be a game. Browser
            # renderer/GPU processes are excluded: only a visible main window is offered.
            if (($browser -or $known.Count -eq 0) -and $process.MainWindowHandle -eq [IntPtr]::Zero) {continue}
            $title=if ($known.Count -gt 0) {$known[0].titles.($script:Wtp181MenuLanguage)} elseif ($browser) {$browsers[$process.ProcessName]} else {$process.ProcessName}
            $kind=if ($known.Count -gt 0) {'game'} elseif ($browser) {'browser'} else {'application'}
            [pscustomobject]@{Title=$title;Name=$process.ProcessName;Id=$process.Id;StartTimeTicks=$process.StartTime.ToUniversalTime().Ticks;Kind=$kind}
        } catch { Write-Verbose 'An exited or inaccessible process was skipped.' }
    }
}
