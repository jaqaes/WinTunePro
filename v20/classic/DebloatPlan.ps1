# Part of v20\classic: the Debloat plan, the approved keys and the external catalog.
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\debloat.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function Test-DebloatPlanned {
    # AUDIT: P0-05 D-09 - with a v20 plan only the keys the user approved change. Without a plan
    # (console menu, which prints its preview before YES) every listed item runs as before.
    param([string]$Kind, [string]$Name)
    $plan = Get-Variable -Name Wtp20DebloatPlan -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($null -eq $plan) { return $true }
    if ($plan.Contains(($Kind + '|' + $Name).ToLowerInvariant())) { return $true }
    # AUDIT: S6 - a service left out because of this computer's hardware is counted apart from the
    # options the user did not tick.
    $rules = Get-Variable -Name Wtp20DebloatRules -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($Kind -eq 'service' -and $rules -and $rules.ContainsKey($Name) -and [string]$rules[$Name].Mode -eq 'skip') {
        $hardware = Get-Variable -Name Wtp20DebloatHardwareSkipped -Scope Script -ValueOnly -ErrorAction SilentlyContinue
        $script:Wtp20DebloatHardwareSkipped = [int]$hardware + 1
        return $false
    }
    $count = Get-Variable -Name Wtp20DebloatUnplanned -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    $script:Wtp20DebloatUnplanned = [int]$count + 1
    return $false
}

function Get-DebloatPlan {
    # AUDIT: P0-05 D-09 DB-01 DB-02 DB-03 DB-04 DB-05 DB-06 DB-08 DB-09 DB-11 DB-12 - read-only
    # plan for the consent window. It walks the same lists and matching rules as the executor.
    # Every item has a Key; with a v20 plan the executor changes only approved keys.
    # Mode: do (listed change), optional (unchecked choice), skip (kept, with the reason), info.
    param([ValidateSet('standard','aggressive','maximum','ultra')][string]$Tier, [bool]$Persist)
    $table = (Get-Wtp20DebloatTierTable)[$Tier]
    $full = $Tier -in @('maximum','ultra')
    $ultra = $Tier -eq 'ultra'
    if ($full) { $Persist = $true }
    $rules = Get-Wtp20DebloatServiceRules
    $items = New-Object System.Collections.Generic.List[object]
    $unchanged = 0
    $startPl = @{ Automatic='automatyczny'; Manual='ręczny'; Disabled='wyłączony'; Boot='rozruch'; System='system' }
    $statePl = @{ Running='działa'; Stopped='zatrzymana'; Paused='wstrzymana' }
    # AUDIT: B14-P2 - Preselect: an optional item the consent window ticks in advance.
    $add = {
        param([string]$Kind, [string]$Name, [string]$Mode, [string]$Pl, [string]$En, [bool]$Preselect = $false)
        [void]$items.Add([pscustomobject]@{ Key=($Kind + '|' + $Name).ToLowerInvariant(); Kind=$Kind; Name=$Name; Mode=$Mode; Pl=$Pl; En=$En; Preselect=($Mode -eq 'optional' -and $Preselect) })
    }
    # AUDIT: W5 W7 - texts for the autostart entries and vendor tasks that are offered unticked.
    $vendorNote = @{
        hardware=@(' — program sterujący sprzętem: po restarcie nie wczyta profili myszy, podświetlenia, wentylatorów ani klawiszy Fn, dopóki go nie uruchomisz', ' — hardware software: after a restart mouse profiles, lighting, fan curves and Fn keys are not loaded until you start it')
        updater=@(' — aktualizator: program przestanie sam pobierać poprawki bezpieczeństwa; zaznacz tylko, jeśli będziesz go aktualizować ręcznie', ' — updater: the program stops fetching security fixes by itself; tick only if you will update it manually')
    }
    $disabledSets = Get-Wtp20DebloatDisabledServices
    # One read of all services and all tasks: a single CIM service query costs about 0.7 s and a
    # single task query about 1.3 s, so per-item reads made the plan take well over a minute.
    $serviceIndex = @{}
    try { foreach ($row in @(Get-CimInstance Win32_Service -OperationTimeoutSec 30 -ErrorAction Stop)) { $serviceIndex[[string]$row.Name] = $row } }
    catch { throw 'debloat_plan_unavailable' }
    $allTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
    $taskIndex = @{}
    foreach ($row in $allTasks) { $taskIndex[[string]$row.TaskPath + [string]$row.TaskName] = $row }

    foreach ($name in @($table.Services)) {
        $cim = $serviceIndex[$name]
        if (-not $cim) { continue }
        $start = if ([string]$cim.StartMode -eq 'Auto') { 'Automatic' } else { [string]$cim.StartMode }
        $state = [string]$cim.State
        # AUDIT: B14-P3 - Maximum and Ultra: services from the Disabled list get Disabled, so a
        # Manual one that is already stopped still changes; lfsvc and WerSvc get it as a ticked option.
        $target = if ($full -and @($disabledSets.Always) -contains $name) { 'Disabled' } else { 'Manual' }
        $startupChange = $Persist -and $start -ne $target -and $start -ne 'Disabled'
        $offerDisable = $full -and @($disabledSets.Optional) -contains $name -and $start -ne 'Disabled'
        if (-not ($startupChange -or $state -eq 'Running' -or $offerDisable)) { $unchanged++; continue }
        $rule = $rules[$name]
        $mode = if ($rule -and $rule.Mode -in @('skip','optional')) { [string]$rule.Mode } else { 'do' }
        $nowPl = if ($startPl.ContainsKey($start)) { $startPl[$start] } else { $start }
        $nowStatePl = if ($statePl.ContainsKey($state)) { $statePl[$state] } else { $state }
        if ($startupChange -or $state -eq 'Running') {
            $afterPl = if ($Persist) { 'ręczny, zatrzymana' } else { 'zatrzymana do restartu' }
            $afterEn = if ($Persist) { 'Manual, stopped' } else { 'stopped until restart' }
            if ($start -eq 'Disabled' -or ($Persist -and $target -eq 'Disabled')) { $afterPl = 'wyłączony, zatrzymana'; $afterEn = 'Disabled, stopped' }
            $pl = 'Usługa {0}: {1}, {2} → {3}' -f $name, $nowPl, $nowStatePl, $afterPl
            $en = 'Service {0}: {1}, {2} → {3}' -f $name, $start, $state, $afterEn
            if ($rule) { $pl += ' — ' + $rule.Pl; $en += ' — ' + $rule.En }
            & $add 'service' $name $mode $pl $en
        }
        if ($offerDisable -and $mode -ne 'skip') {
            & $add 'servicedisable' $name 'optional' ('Usługa {0}: typ startu „wyłączony”, żeby Windows nie uruchamiał jej sam (cofniesz przez Przywróć Debloat)' -f $name) ('Service {0}: startup type Disabled, so Windows does not start it by itself (undo with Restore Debloat)' -f $name) $true
        }
    }

    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $games = @(Get-Wtp20RunningGames -SessionId $session)
    $launchers = @(Get-Wtp20DebloatLaunchers)
    $peripherals = @(Get-Wtp20DebloatPeripheralApps)
    foreach ($name in @($table.Apps)) {
        $count = @(Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session }).Count
        if (-not $count) { continue }
        if ($games.Count -and $launchers -contains $name) {
            & $add 'process' $name 'skip' ('Program {0}: zostaje otwarty, bo działa gra ({1})' -f $name, ($games -join ', ')) ('Program {0}: stays open because a game is running ({1})' -f $name, ($games -join ', '))
            continue
        }
        $pl = 'Zamknij program {0} (procesów: {1})' -f $name, $count
        $en = 'Close {0} (processes: {1})' -f $name, $count
        if ($peripherals -contains $name) { $pl += ' — tu są ustawienia myszy, podświetlenia lub wentylatorów'; $en += ' — mouse, lighting or fan settings live here' }
        # AUDIT: B14-P2 S5 - messengers, cloud clients, launchers (no game running) and background
        # helpers are ticked in advance; browsers and peripheral software are not.
        $group = Get-Wtp20DebloatAppGroup -Name $name
        if ($group -eq 'browser') { $pl += ' — zamknięcie przeglądarki zamyka otwarte karty'; $en += ' — closing a browser closes its open tabs' }
        & $add 'process' $name 'optional' $pl $en ($group -notin @('browser','peripheral'))
    }

    if ($full) {
        $tasks = @($script:DebloatMaxTasks)
        $regs = @($script:DebloatMaxRegs)
        $autoTokens = @($script:DebloatAutostartTokens)
        $vendorTokens = @($script:DebloatVendorTaskTokens)
        $uwpTokens = @($script:DebloatUwpTokens)
        if ($ultra) {
            $tasks = @($tasks + $script:DebloatUltraTasks)
            $regs = @($regs + $script:DebloatUltraRegs)
            $autoTokens = @($autoTokens + $script:DebloatUltraAutostartTokens)
            $vendorTokens = @($vendorTokens + $script:DebloatUltraVendorTaskTokens)
            $uwpTokens = @($uwpTokens + $script:DebloatUltraUwpTokens)
        }
        foreach ($task in $tasks) {
            $taskName = [string]$task[0] + [string]$task[1]
            $current = $taskIndex[$taskName]
            if ($current -and (Test-WtpTaskDisabled $current)) { $unchanged++; continue }
            # AUDIT: N10 - Microsoft Family needs its two tasks; they are offered unticked.
            $taskMode = 'do'; $notePl = ''; $noteEn = ''
            if ([string]$task[1] -like 'FamilySafety*') { $taskMode = 'optional'; $notePl = ' — Microsoft Family (limity na koncie dziecka) przestanie działać; zaznacz tylko bez kont dzieci'; $noteEn = ' — Microsoft Family (limits on a child account) stops working; tick only without child accounts' }
            if ($current) { & $add 'task' $taskName $taskMode (('Zadanie {0}: włączone → wyłączone' -f $taskName) + $notePl) (('Task {0}: enabled → disabled' -f $taskName) + $noteEn) }
            else { & $add 'task' $taskName $taskMode (('Zadanie {0}: bez uprawnień administratora nie widać jego stanu; zostanie wyłączone tylko, jeśli istnieje i działa' -f $taskName) + $notePl) (('Task {0}: its state is not visible without administrator rights; it is disabled only if it exists and is enabled' -f $taskName) + $noteEn) }
        }
        $policyEdition = Test-Wtp20DebloatPolicyEdition
        foreach ($registry in $regs) {
            $path = [string]$registry[0]; $name = [string]$registry[1]; $value = [uint32]$registry[2]
            try { $current = Get-DebloatRegistryValueInfo -Path $path -Name $name } catch { $current = $null }
            if ($current -and $current.Exists -and $current.OldType -eq 'DWord' -and [uint32]$current.OldValue -eq $value) { $unchanged++; continue }
            $now = if ($current -and $current.Exists) { [string]$current.OldValue } else { '' }
            $pl = 'Rejestr {0}\{1}: {2} → {3}' -f $path, $name, $(if ($now) { $now } else { 'brak wartości' }), $value
            $en = 'Registry {0}\{1}: {2} → {3}' -f $path, $name, $(if ($now) { $now } else { 'no value' }), $value
            $regMode = 'do'
            # AUDIT: N9 - this policy works only in Enterprise and Education; Home and Pro ignore it.
            if ($name -eq 'DisableWindowsConsumerFeatures' -and -not $policyEdition) { $regMode = 'skip'; $pl += ' — pominięte: działa tylko w Windows Enterprise i Education'; $en += ' — skipped: works only in Windows Enterprise and Education' }
            # AUDIT: S8 - all notifications, from messengers and reminders too, would stop.
            if ($name -eq 'ToastEnabled') { $regMode = 'optional'; $pl += ' — wszystkie powiadomienia (komunikatory, przypomnienia) przestaną się pokazywać; zaznacz tylko, jeśli ich nie potrzebujesz'; $en += ' — all notifications (messengers, reminders) stop showing; tick only if you do not need them' }
            & $add 'reg' ($path + '\' + $name) $regMode $pl $en
        }
        foreach ($runKey in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run')) {
            $properties = Get-ItemProperty -LiteralPath $runKey -ErrorAction SilentlyContinue
            if (-not $properties) { continue }
            foreach ($property in $properties.PSObject.Properties) {
                if ($property.Name -like 'PS*') { continue }
                $command = ([string]$property.Value).ToLowerInvariant()
                if (-not $command -or -not @($autoTokens | Where-Object { $command.Contains($_) }).Count) { continue }
                $class = Get-Wtp20DebloatVendorClass -Text ($property.Name + ' ' + $command)
                $pl = 'Autostart (Run) {0}: usunięty z autostartu, kopia w dzienniku cofania' -f $property.Name
                $en = 'Startup (Run) {0}: removed from startup, copy kept in the undo journal' -f $property.Name
                if ($vendorNote.ContainsKey($class)) { $pl += $vendorNote[$class][0]; $en += $vendorNote[$class][1] }
                & $add 'run' ($runKey + '\' + $property.Name) $(if ($class -eq 'app') { 'do' } else { 'optional' }) $pl $en
            }
        }
        foreach ($startupDirectory in @([Environment]::GetFolderPath('Startup'), (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Startup'))) {
            if (-not $startupDirectory -or -not (Test-Path -LiteralPath $startupDirectory)) { continue }
            foreach ($file in @(Get-ChildItem -LiteralPath $startupDirectory -File -ErrorAction SilentlyContinue)) {
                $lowerName = $file.Name.ToLowerInvariant()
                if (-not @($autoTokens | Where-Object { $lowerName.Contains($_.Trim('\')) }).Count) { continue }
                $class = Get-Wtp20DebloatVendorClass -Text $lowerName
                $pl = 'Autostart (folder) {0}: przeniesiony do kopii zapasowej' -f $file.Name
                $en = 'Startup (folder) {0}: moved to a backup copy' -f $file.Name
                if ($vendorNote.ContainsKey($class)) { $pl += $vendorNote[$class][0]; $en += $vendorNote[$class][1] }
                & $add 'startup' $file.FullName $(if ($class -eq 'app') { 'do' } else { 'optional' }) $pl $en
            }
        }
        foreach ($task in $allTasks) {
            try {
                if ((Test-WtpTaskDisabled $task)) { continue }
                $executables = ((Get-WtpTaskPrograms $task) -join ' ').ToLowerInvariant()
                # AUDIT: RC2-07 - FPS overlay logon task is always opt-in.
                if ($task.TaskPath -eq '\' -and $task.TaskName -eq 'FRAPS' -and @($task.Actions).Count -eq 1 -and $executables -match '(?:^|\\)fraps\.exe"?$') {
                    & $add 'vendortask' '\FRAPS' 'optional' 'FRAPS • wyłącz start licznika FPS przy logowaniu' 'FRAPS • disable FPS counter at logon'
                    continue
                }
                if (-not $executables -or -not @($vendorTokens | Where-Object { $executables.Contains($_) }).Count) { continue }
                $taskName = [string]$task.TaskPath + [string]$task.TaskName
                # AUDIT: W5 W7 - updaters and hardware software are offered unticked, with what stops.
                $class = Get-Wtp20DebloatVendorClass -Text ($taskName + ' ' + $executables)
                $pl = 'Zadanie producenta {0}: włączone → wyłączone' -f $taskName
                $en = 'Vendor task {0}: enabled → disabled' -f $taskName
                if ($vendorNote.ContainsKey($class)) { $pl += $vendorNote[$class][0]; $en += $vendorNote[$class][1] }
                $mixed=@($task.Actions).Count -gt @(Get-WtpTaskPrograms $task).Count
                if ($mixed) {
                    $pl+=' — wyłączenie dotyczy wszystkich akcji, także COM'
                    $en+=' — disabling affects all actions, including COM'
                }
                & $add 'vendortask' $taskName $(if (!$mixed -and $class -eq 'app') { 'do' } else { 'optional' }) $pl $en
            } catch { continue }
        }
        $appModelBase = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
        if (Test-Path -LiteralPath $appModelBase) {
            foreach ($packageKey in @(Get-ChildItem -LiteralPath $appModelBase -ErrorAction SilentlyContinue)) {
                $packageName = $packageKey.PSChildName.ToLowerInvariant()
                if (-not @($uwpTokens | Where-Object { $packageName.Contains($_) }).Count) { continue }
                foreach ($subKey in @(Get-ChildItem -LiteralPath $packageKey.PSPath -ErrorAction SilentlyContinue)) {
                    try { $current = Get-DebloatRegistryValueInfo -Path $subKey.PSPath -Name 'State' } catch { continue }
                    if (-not $current.Exists -or [int]$current.OldValue -eq 1) { continue }
                    & $add 'uwptask' ($packageKey.PSChildName + '\' + $subKey.PSChildName) 'do' ('Autostart aplikacji ze Sklepu {0}: wyłączony' -f $packageKey.PSChildName) ('Store app startup {0}: disabled' -f $packageKey.PSChildName)
                }
            }
        }
        if ($ultra) {
            # AUDIT: W4 - per-user services change only in their template (the name without _<hex>):
            # the instances carry the logon session in their name and are gone after a restart.
            foreach ($template in @(Get-DebloatUserServiceTemplates)) {
                $info = Get-DebloatUserServiceTemplateState -Name $template
                if (-not $info) { continue }
                if ($info.Start -eq 4 -or $info.Start -eq 3) { $unchanged++; continue }
                $startName = switch ($info.Start) { 2 { 'Automatic' } 3 { 'Manual' } default { [string]$info.Start } }
                & $add 'userservice' $template 'do' ('Usługa użytkownika {0} (szablon): {1} → ręczny; działające kopie bez zmian: {2}' -f $template, $(if ($startPl.ContainsKey($startName)) { $startPl[$startName] } else { $startName }), @($info.Running).Count) ('User service {0} (template): {1} → Manual; live instances untouched: {2}' -f $template, $startName, @($info.Running).Count)
            }
        }
        & $add 'info' 'appx' 'info' 'Pakiety Appx: ten poziom ich nie usuwa. Do tego służy osobny przycisk „Usuń pakiety Appx”.' 'Appx packages: this tier does not remove them. Use the separate “Remove Appx packages” button.'
    }
    [pscustomobject]@{ SchemaVersion='wtp20.debloat-plan/1'; Tier=$Tier; Persist=$Persist; Items=$items.ToArray(); Unchanged=$unchanged; Games=$games }
}

function Get-ValidatedExternalDebloatCatalog {
    # AUDIT: S2 - ApprovedHash: the window already showed this file and asked for its word; when the
    # file still has that SHA-256 there is no second (console) question, which the bridge cannot answer.
    param([Parameter(Mandatory)][string]$Path, [string]$ApprovedHash = '')

    if (-not $EnableExternalDebloatCatalog) {
        throw 'External Debloat catalogs require -EnableExternalDebloatCatalog in the Advanced execution path.'
    }
    $resolved = Resolve-Path -LiteralPath $Path -ErrorAction Stop
    if ([string]$resolved.Provider.Name -ne 'FileSystem') { throw 'The catalog must be a local file-system file.' }
    $fullPath = [System.IO.Path]::GetFullPath([string]$resolved.ProviderPath)
    if ($fullPath.StartsWith('\\')) { throw 'UNC and network catalogs are not allowed.' }
    if ([System.IO.Path]::GetExtension($fullPath) -ine '.json') { throw 'The catalog must use the .json extension.' }
    $file = Get-Item -LiteralPath $fullPath -ErrorAction Stop
    if ($file.PSIsContainer) { throw 'The catalog path must point to a file.' }
    if (($file.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Reparse points are not allowed for external Debloat catalogs.'
    }
    $cursor = $file.Directory
    while ($cursor) {
        if (($cursor.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw ('Catalog parent directories cannot be reparse points: ' + $cursor.FullName)
        }
        $cursor = $cursor.Parent
    }
    if ($file.Length -gt 1MB) { throw 'The catalog exceeds the 1 MB size limit.' }

    $rootPath = [System.IO.Path]::GetPathRoot($fullPath).TrimEnd([System.IO.Path]::DirectorySeparatorChar)
    if ($rootPath -match '^[a-zA-Z]:$') {
        try {
            $escapedRoot = $rootPath.Replace("'", "''")
            $logicalDisk = Get-CimInstance -OperationTimeoutSec 30 Win32_LogicalDisk -Filter "DeviceID='$escapedRoot'" -ErrorAction Stop | Select-Object -First 1
            if ($logicalDisk -and [int]$logicalDisk.DriveType -eq 4) {
                throw 'Mapped network drives are not allowed for external Debloat catalogs.'
            }
        } catch {
            if ($_.Exception.Message -like '*Mapped network drives are not allowed*') { throw }
            throw ('The catalog drive could not be verified as local: ' + $_.Exception.Message)
        }
    }

    $bytes=[IO.File]::ReadAllBytes($fullPath)
    if ($bytes.Length -gt 1MB) { throw 'debloat_catalog_changed' }
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $hash=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') } finally { $sha.Dispose() }
    $catalog = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json -ErrorAction Stop
    if ([string]$catalog.tool -ne 'WinTunePro') { throw 'The catalog tool field must be WinTunePro.' }
    if (-not $catalog.PSObject.Properties['schemaVersion'] -or [string]$catalog.schemaVersion -ne '1.0') {
        throw 'The catalog schemaVersion must be 1.0.'
    }
    foreach ($requiredProperty in @('tasks','regs','appx')) {
        if (-not $catalog.PSObject.Properties[$requiredProperty]) {
            throw "The catalog is missing required property: $requiredProperty"
        }
    }

    $tasks = @($catalog.tasks | ForEach-Object {
        if (@($_).Count -ne 2) { throw 'Each task entry must contain exactly TaskPath and TaskName.' }
        ,@([string]$_[0], [string]$_[1])
    })
    $regs = @($catalog.regs | ForEach-Object {
        if (@($_).Count -ne 3) { throw 'Each registry entry must contain exactly Path, Name, and DWord value.' }
        ,@([string]$_[0], [string]$_[1], [int]$_[2])
    })
    $appx = @($catalog.appx | ForEach-Object { [string]$_ })

    # The export made after Ultra holds the Maximum and the Ultra lists, so both are the allowlist.
    $knownTasks = @($script:DebloatMaxTasks + $script:DebloatUltraTasks)
    $knownRegs = @($script:DebloatMaxRegs + $script:DebloatUltraRegs)
    $knownAppx = @($script:DebloatMaxAppx + $script:DebloatUltraAppx)
    if ($tasks.Count -gt $knownTasks.Count -or $regs.Count -gt $knownRegs.Count -or $appx.Count -gt $knownAppx.Count) {
        throw 'The catalog exceeds the built-in allowlist size.'
    }

    $allowedTasks = @{}
    foreach ($item in $knownTasks) { $allowedTasks[([string]$item[0] + "`0" + [string]$item[1])] = $true }
    foreach ($item in $tasks) {
        if (-not $allowedTasks.ContainsKey(([string]$item[0] + "`0" + [string]$item[1]))) {
            throw "Task is outside the built-in allowlist: $($item[0])$($item[1])"
        }
    }

    $allowedRegs = @{}
    foreach ($item in $knownRegs) { $allowedRegs[([string]$item[0] + "`0" + [string]$item[1] + "`0" + [string][int]$item[2])] = $true }
    foreach ($item in $regs) {
        $key = [string]$item[0] + "`0" + [string]$item[1] + "`0" + [string][int]$item[2]
        if (-not $allowedRegs.ContainsKey($key)) { throw "Registry entry is outside the built-in allowlist: $($item[0])\$($item[1])" }
    }
    foreach ($name in $appx) {
        if ($name -notin $knownAppx) { throw "Appx package is outside the built-in allowlist: $name" }
    }

    if ($ApprovedHash) {
        if ($hash -cne $ApprovedHash.ToUpperInvariant()) { throw 'debloat_catalog_changed' }
        Write-Host (UI "Zewnetrzny katalog Debloat zatwierdzony w oknie: $fullPath (SHA256 $hash)" "External Debloat catalog approved in the window: $fullPath (SHA256 $hash)") -ForegroundColor Yellow
    }
    elseif (-not $Silent) {
        Write-Host (UI "Zewnetrzny katalog Debloat: $fullPath" "External Debloat catalog: $fullPath") -ForegroundColor Yellow
        Write-Host "SHA256: $hash" -ForegroundColor Gray
        $expected = 'IMPORT ' + $hash.Substring(0,12)
        $answer = (Read-WtpInput (UI "Wpisz dokladnie $expected" "Type exactly $expected")).Trim()
        if ($answer -cne $expected) { throw 'External Debloat catalog import was not confirmed.' }
    }
    elseif (-not $ForceRiskyInSilent) {
        throw 'External Debloat catalog import in silent mode requires -ForceRiskyInSilent.'
    }

    return [pscustomobject][ordered]@{
        Path=$fullPath; Hash=$hash; Tasks=$tasks; Regs=$regs; Appx=$appx
    }
}

function Invoke-DebloatReapply {
    param([string]$Path, [string]$ApprovedHash = '')

    Test-BuildIntegrity
    $sessionOk = Start-DebloatRestoreSession -Label 'Re-apply Debloat'
    if ($sessionOk -eq $false) { return }

    # AUDIT: N9 N10 - the same conditions as the plan: no Family tasks, and the consumer-features
    # policy only where Windows reads it (Enterprise, Education).
    # ToastEnabled (all notifications off) is an unticked choice in the plan, so an import leaves it out.
    $policyEdition = Test-Wtp20DebloatPolicyEdition
    $tasks = @($script:DebloatMaxTasks | Where-Object { [string]$_[1] -notlike 'FamilySafety*' })
    $regs = @($script:DebloatMaxRegs | Where-Object { $policyEdition -or [string]$_[1] -ne 'DisableWindowsConsumerFeatures' })
    $appx = @($script:DebloatMaxAppx)
    if ($Path) {
        $catalog = Get-ValidatedExternalDebloatCatalog -Path $Path -ApprovedHash $ApprovedHash
        $tasks = @($catalog.Tasks | Where-Object { [string]$_[1] -notlike 'FamilySafety*' })
        $regs = @($catalog.Regs | Where-Object { [string]$_[1] -ne 'ToastEnabled' -and ($policyEdition -or [string]$_[1] -ne 'DisableWindowsConsumerFeatures') })
        $appx = @($catalog.Appx)
        Write-Log "Validated external Debloat catalog loaded: $($catalog.Path), SHA256=$($catalog.Hash)" -Level 'WARN'
    }

    $taskCount = 0
    $registryCount = 0
    $appxCount = 0
    $failures = 0

    foreach ($task in $tasks) {
        try {
            $current = Get-ScheduledTask -TaskPath $task[0] -TaskName $task[1] -ErrorAction SilentlyContinue
            if (-not $current -or (Test-WtpTaskDisabled $current)) { continue }
            if ($DryRun) {
                Write-Host "  [DRYRUN] Task: $($task[0])$($task[1])" -ForegroundColor DarkGray
                continue
            }
            Add-DebloatTaskRestore -TaskPath $task[0] -TaskName $task[1]
            Disable-ScheduledTask -TaskPath $task[0] -TaskName $task[1] -ErrorAction Stop | Out-Null
            $after = Get-ScheduledTask -TaskPath $task[0] -TaskName $task[1] -ErrorAction Stop
            if (!(Test-WtpTaskDisabled $after)) { throw 'Task disable read-back failed.' }
            $taskCount++
        }
        catch {
            $failures++
            Write-Log "Debloat re-apply task FAILED: $($task[0])$($task[1]) - $($_.Exception.Message)" -Level 'ERROR'
        }
    }

    foreach ($registry in $regs) {
        try {
            $path = [string]$registry[0]
            $name = [string]$registry[1]
            $value = [uint32]$registry[2]
            $currentInfo = Get-DebloatRegistryValueInfo -Path $path -Name $name
            if ($currentInfo.Exists -and $currentInfo.OldType -eq 'DWord' -and [uint32]$currentInfo.OldValue -eq $value) { continue }
            if ($DryRun) {
                Write-Host "  [DRYRUN] Registry: $path\$name=$value" -ForegroundColor DarkGray
                continue
            }
            Add-DebloatRegistryRestore -Path $path -Name $name -Expected $value
            if (-not (Test-Path -LiteralPath $path)) { New-Item -Path $path -Force -ErrorAction Stop | Out-Null }
            New-ItemProperty -LiteralPath $path -Name $name -Value $value -PropertyType DWord -Force -ErrorAction Stop | Out-Null
            $after = Get-DebloatRegistryValueInfo -Path $path -Name $name
            if (-not $after.Exists -or $after.OldType -ne 'DWord' -or [uint32]$after.OldValue -ne $value) {
                throw 'Registry read-back failed.'
            }
            $registryCount++
        }
        catch {
            # As in the Maximum and Ultra run (N11): a value Windows protects (TaskbarDa) stays as it was,
            # its journal entry is closed and it is not an error.
            $denied = $_.Exception -is [System.UnauthorizedAccessException] -or $_.Exception -is [System.Security.SecurityException] -or
                ($_.Exception.InnerException -is [System.UnauthorizedAccessException]) -or $_.FullyQualifiedErrorId -like '*UnauthorizedAccess*'
            $unchanged = $false
            if ($denied) {
                try { $check = Get-DebloatRegistryValueInfo -Path $path -Name $name; $unchanged = -not ($check.Exists -and $check.OldType -eq 'DWord' -and [uint32]$check.OldValue -eq $value) } catch { $unchanged = $false }
            }
            if ($denied -and $unchanged) {
                Set-DebloatRegistryEntryUnchanged -Path $path -Name $name -Reason 'not changed: access denied by Windows'
                Write-Log "Debloat re-apply registry value protected by Windows, left unchanged: $path\$name" -Level 'WARN'
                Write-Host ("  ~ " + $name + (UI ' - chronione przez Windows, bez zmiany' ' - protected by Windows, not changed')) -ForegroundColor DarkGray
                continue
            }
            $failures++
            Write-Log "Debloat re-apply registry FAILED: $path\$name - $($_.Exception.Message)" -Level 'ERROR'
        }
    }

    if ($EnableAdvancedAppxRemoval) {
        foreach ($name in $appx) {
            try { $appxCount += [int](Remove-DebloatAppxSafe -Name $name) }
            catch {
                $failures++
                Write-Log "Debloat re-apply Appx FAILED: $name - $($_.Exception.Message)" -Level 'ERROR'
            }
        }
    }
    elseif ($appx.Count -gt 0) {
        Write-Host (UI 'Appx pominiete. Wymagany jest jawny przelacznik inżynierski EnableAdvancedAppxRemoval.' 'Appx skipped. The explicit engineer switch EnableAdvancedAppxRemoval is required.') -ForegroundColor Yellow
    }

    $message = UI `
        ("Re-apply: zadania {0}, rejestr {1}, Appx {2}, bledy {3}." -f $taskCount,$registryCount,$appxCount,$failures) `
        ("Re-apply: tasks {0}, registry {1}, Appx {2}, errors {3}." -f $taskCount,$registryCount,$appxCount,$failures)
    Write-Host $message -ForegroundColor $(if ($failures -gt 0) { 'Red' } else { 'Green' })
    if ($failures -gt 0) { throw "Debloat re-apply completed with $failures errors." }
}
