# Part of v20\classic: folders, the log, steps, the session manifest and its journal.
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\core.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function New-DirectorySafe {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null }
}

function Initialize-Folders {
    Assert-Admin
    $null = Import-WtpEngineV18Safe
    if ([IO.Path]::GetFullPath($script:RootFolder) -ne [IO.Path]::GetFullPath((Get-WtpLegacyStateRoot))) { throw 'Legacy state root is not trusted.' }
    $null = Protect-Wtp18StateDirectory -Path $script:RootFolder
    if (Test-Path -LiteralPath $script:SessionFolder) { throw 'Session folder already exists. Use a fresh SessionId; recovery uses RollbackSessionId.' }
    $null = Protect-Wtp18StateDirectory -Path $script:SessionFolder
    New-DirectorySafe -Path $script:SessionFolder
    New-DirectorySafe -Path $script:LogFolder
    New-DirectorySafe -Path $script:ReportFolder
    New-DirectorySafe -Path $script:BackupFolder
    New-DirectorySafe -Path $script:RegistryBackupFolder
}

function Write-Log {
    # ETAP2 v14.1: nowy poziom ARTIFACT — zapis raportu/pliku sesji. Trafia do changes.log jako slad,
    # ale NIE podbija licznika zmian systemowych (koniec z 'Zmiany: 5' w trybie Analyze).
    param([Parameter(Mandatory)][string]$Message,[ValidateSet('INFO','WARN','ERROR','CHANGE','ARTIFACT')][string]$Level='INFO')
    $localizedMessage = Convert-WtpUiText ([string]$Message)
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $localizedMessage
    # STAGE3 v14.2.1: explicit UTF8 (works on both PS 5.1 and 7; 'utf8BOM' is PS7-only and crashed on 5.1).
    Add-Content -Path $script:MainLog -Value $line -Encoding UTF8
    switch ($Level) {
        'WARN'     { Add-Content -Path $script:WarningLog -Value $line -Encoding UTF8; $script:WarningsCount++ }
        'ERROR'    { Add-Content -Path $script:ErrorLog   -Value $line -Encoding UTF8; $script:ErrorsCount++ }
        'CHANGE'   { Add-Content -Path $script:ChangeLog  -Value $line -Encoding UTF8; $script:ChangesCount++ }
        'ARTIFACT' { Add-Content -Path $script:ChangeLog  -Value $line -Encoding UTF8; $script:ArtifactsCount++ }
    }
}

function Write-Status {
    param([AllowEmptyString()][Parameter(Mandatory)][string]$Message,[ValidateSet('Gray','Green','Yellow','Red','Cyan','White','DarkGray','DarkYellow','Magenta','Blue','DarkRed')][string]$Color='Gray')
    if (-not $Silent) { Write-Host (Convert-WtpUiText $Message) -ForegroundColor $Color }
}

function Add-RestartFlag {
    param([Parameter(Mandatory)][string]$Reason)
    if (-not $script:RequiresRestart.Contains($Reason)) { $script:RequiresRestart.Add($Reason) }
}

function Invoke-Step {
    param([Parameter(Mandatory)][string]$Name,[Parameter(Mandatory)][scriptblock]$Action,[switch]$ContinueOnError)
    $script:LastStepSucceeded = $false
    if ($DryRun) { Write-Status ("[DRYRUN] $Name") 'Yellow'; return }
    Write-Status "==> $Name" 'Cyan'
    Write-Log -Message "START: $Name"
    try {
        & $Action
        $script:LastStepSucceeded = $true
        Write-Log -Message "DONE: $Name"
    }
    catch {
        $script:LastStepSucceeded = $false
        Write-Log -Message "FAILED: $Name | $($_.Exception.Message)" -Level 'ERROR'
        if (-not $ContinueOnError) { throw }
    }
}

function Add-AppliedModuleAfterSuccessfulStep {
    param([Parameter(Mandatory=$true)][string]$Name)
    if ($script:LastStepSucceeded) {
        if (-not $script:AppliedModules.Contains($Name)) {
            [void]$script:AppliedModules.Add($Name)
        }
    }
}

function Invoke-PostValidation {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('=== WALIDACJA PO ZASTOSOWANIU ==='); $lines.Add('')
    $htmlR = ''
    function Check { param($lbl,$val,$exp)
        $ok=$val -eq $exp; $st = if ($ok){'[OK]      '}else{'[NIEZGODNE]'}
        $lines.Add(('  {0} {1,-45} oczekiwano={2}  aktualne={3}' -f $st,$lbl,$exp,$val))
        $cls=if($ok){'lepiej'}else{'gorzej'}
        $script:_hvr+="<tr class='$cls'><td>$lbl</td><td>$st</td><td>$val</td></tr>"
    }
    $script:_hvr=''
    $ap=(Invoke-WtpPowerCfgLimited @('/getactivescheme') -StdOutOnly) -join ''
    Check 'Plan zasilania High Performance' ($ap -match 'High performance' -or $ap -match '8c5e7fda') $true
    Check 'HiberbootEnabled (Fast Startup off)' (Get-RegistryValueOrDefault 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' -1) 0
    Check 'GameDVR_Enabled (off)' (Get-RegistryValueOrDefault 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' -1) 0
    Check 'Win32PrioritySeparation' (Get-RegistryValueOrDefault 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' 'Win32PrioritySeparation' -1) 38
    $diagSvc = Get-Service DiagTrack -ErrorAction SilentlyContinue
    $diagStartType = if ($diagSvc) { [string]$diagSvc.StartType } else { '' }
    Check 'DiagTrack StartType (Manual)' $diagStartType 'Manual'
    if ($script:EnableNetworkTweaks -and $script:SelectedDns -ne 'Keep') {
        $adp=Get-NetAdapter -Physical -ErrorAction SilentlyContinue|Where-Object { $_.Status -eq 'Up' }|Select-Object -First 1
        if ($adp) {
            $dns=(Get-DnsClientServerAddress -InterfaceIndex $adp.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses
            $ok=switch($script:SelectedDns){'Google'{$dns -contains '8.8.8.8'}'Cloudflare'{$dns -contains '1.1.1.1'}'Quad9'{$dns -contains '9.9.9.9'}default{$true}}
            Check "DNS IPv4 $($script:SelectedDns) ($($adp.Name))" $ok $true
            $dns6=(Get-DnsClientServerAddress -InterfaceIndex $adp.ifIndex -AddressFamily IPv6 -ErrorAction SilentlyContinue).ServerAddresses
            $ok6=switch($script:SelectedDns){'Google'{$dns6 -contains '2001:4860:4860::8888'}'Cloudflare'{$dns6 -contains '2606:4700:4700::1111'}'Quad9'{$dns6 -contains '2620:fe::fe'}default{$true}}
            Check "DNS IPv6 $($script:SelectedDns) ($($adp.Name))" $ok6 $true
        }
    }
    $lines.Add('')
    $lines|Set-Content -Path $script:ValidationPath -Encoding UTF8
    Write-Log -Message (UI 'Walidacja zapisana.' 'Validation saved.') -Level 'ARTIFACT'
    Write-Status '==> Walidacja: validation.txt' 'Cyan'
    Add-HtmlSection (UI "<h2>Walidacja po zastosowaniu</h2><table><tr><th>Sprawdzenie</th><th>Status</th><th>Wartosc</th></tr>$($script:_hvr)</table>" "<h2>Post-apply validation</h2><table><tr><th>Check</th><th>Status</th><th>Value</th></tr>$($script:_hvr)</table>")
}

function Save-Manifest {
    if (-not $script:ManifestPath) { throw 'Manifest path is not initialized.' }
    $parent = Split-Path -Parent $script:ManifestPath
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -Path $parent -ItemType Directory -Force -ErrorAction Stop | Out-Null }

    $json = $script:Manifest | ConvertTo-Json -Depth 24 -WarningAction Stop
    $leaf = Split-Path -Leaf $script:ManifestPath
    $tmp = Join-Path $parent ('.' + $leaf + '.' + [guid]::NewGuid().ToString('N') + '.tmp')
    $replaceBackup = Join-Path $parent ('.' + $leaf + '.' + [guid]::NewGuid().ToString('N') + '.replace.bak')
    $stableBackup = $script:ManifestPath + '.bak'
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    try {
        [System.IO.File]::WriteAllText($tmp, ($json + [Environment]::NewLine), $utf8NoBom)
        if ([System.IO.File]::Exists($script:ManifestPath)) {
            $replaced = $false
            try {
                [System.IO.File]::Replace($tmp, $script:ManifestPath, $replaceBackup, $true)
                $replaced = $true
            }
            catch {
                # Portable fallback: preserve the previous primary before replacing it.
                Copy-Item -LiteralPath $script:ManifestPath -Destination $stableBackup -Force -ErrorAction Stop
                Move-Item -LiteralPath $tmp -Destination $script:ManifestPath -Force -ErrorAction Stop
            }
            if ($replaced -and (Test-Path -LiteralPath $replaceBackup)) {
                Move-Item -LiteralPath $replaceBackup -Destination $stableBackup -Force -ErrorAction Stop
            }
        } else {
            Move-Item -LiteralPath $tmp -Destination $script:ManifestPath -ErrorAction Stop
        }
    } catch {
        throw ('Atomic manifest write failed: ' + $_.Exception.Message)
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $replaceBackup) { Remove-Item -LiteralPath $replaceBackup -Force -ErrorAction SilentlyContinue }
    }
}

function Add-WtpAdvancedOperation {
    param(
        [Parameter(Mandatory)][string]$OperationType,
        [Parameter(Mandatory)][string]$Module,
        [Parameter(Mandatory)][hashtable]$Data
    )
    $entryData = [ordered]@{
        EntryId = [guid]::NewGuid().ToString('N')
        OperationType = $OperationType
        Module = $Module
        Status = 'BackedUp'
        VerifyStatus = 'NotRun'
        Error = $null
        StartedAt = (Get-Date).ToString('o')
        CompletedAt = $null
    }
    foreach ($key in $Data.Keys) { $entryData[$key] = $Data[$key] }
    $entry = [pscustomobject]$entryData
    $script:Manifest.AdvancedOperations += $entry
    Save-Manifest
    return $entry
}

function Write-WtpJournalFailure {
    # A failed journal write must never be silent: requirement 5 says every
    # mutation error is recorded and no path may look like success.
    param([string]$Operation = 'mutation', $ErrorRecord = $null)
    $message = if ($null -ne $ErrorRecord -and $ErrorRecord.Exception) { $ErrorRecord.Exception.Message } else { [string]$ErrorRecord }
    $text = 'JOURNAL WRITE FAILED after ' + $Operation + ': ' + $message
    try {
        if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log $text -Level 'ERROR' }
        else { [Console]::Error.WriteLine($text) }
    } catch {
        try { [Console]::Error.WriteLine($text) } catch { $null = $_ }
    }
    try {
        if (Get-Command Add-RepairResult -ErrorAction SilentlyContinue) {
            Add-RepairResult -Category 'Journal' -Step $Operation -Status 'ERROR' -Message $message
        }
    } catch { $null = $_ }
    throw [System.InvalidOperationException]::new($text)
}

function Complete-WtpAdvancedOperation {
    param(
        [Parameter(Mandatory)]$Entry,
        [Parameter(Mandatory)][ValidateSet('Applied','Verified','Failed','VerifyFailed')][string]$Status,
        [string]$ErrorMessage = ''
    )
    $Entry.Status = $Status
    $Entry.VerifyStatus = if ($Status -eq 'Verified') { 'Verified' } elseif ($Status -eq 'VerifyFailed') { 'VerifyFailed' } else { 'NotRun' }
    $Entry.Error = if ([string]::IsNullOrWhiteSpace($ErrorMessage)) { $null } else { $ErrorMessage }
    $Entry.CompletedAt = (Get-Date).ToString('o')
    # AUDIT: U16-TX - the shared evidence record for the classic operations as well. Each caller reads
    # the state back and completes with Verified only when it equals the goal, so Verified records the
    # goal as the value read; VerifyFailed and Failed keep the error text instead.
    $goal = Get-WtpAdvancedEvidenceGoal $Entry
    $actual = if ($goal.HasActual) { $goal.Actual } elseif ($Status -eq 'Verified') { $goal.Expected } else { $null }
    $verdict = switch ($Status) { 'Verified' { 'verified' } 'VerifyFailed' { 'mismatch' } 'Failed' { 'failed' } default { 'pending' } }
    Set-WtpEvidence $Entry $goal.Before $goal.Expected $actual $verdict ([string]$Entry.Error)
    Save-Manifest
}

function Get-WtpAdvancedEvidenceGoal {
    # AUDIT: U16-TX - state before and goal of one classic operation, from the fields it journals.
    param($Entry)
    $read = { param($Name) $p = $Entry.PSObject.Properties[$Name]; if ($p) { , $p.Value } else { $null } }
    if ([string]$Entry.OperationType -eq 'PowerSchemesFactoryResetBoundary') {
        $list = $Entry.PSObject.Properties['ListAfter']
        return [pscustomobject]@{ Before = (& $read 'ActiveBefore'); Expected = 'powercfg -restoredefaultschemes'; HasActual = [bool]$list; Actual = $(if ($list) { @($list.Value) -join ' | ' } else { $null }) }
    }
    foreach ($pair in @(@('OldMode','NewMode'),@('OldState','NewState'),@('OldValue','NewValue'),@('OldEnabled','NewEnabled'),@('OriginalPath','BackupPath'))) {
        if ($Entry.PSObject.Properties[$pair[0]]) {
            return [pscustomobject]@{ Before = (& $read $pair[0]); Expected = (& $read $pair[1]); HasActual = $false; Actual = $null }
        }
    }
    return [pscustomobject]@{ Before = $null; Expected = $null; HasActual = $false; Actual = $null }
}

function Test-BuildIntegrity {
    # Build metadata consistency only. This is NOT a signature or code-integrity check.
    # Contract: returns $true or throws. Never calls exit, so a caller in another
    # process (CI, scheduler, module host) can handle the failure without dying.
    $sum = 0
    foreach ($ch in $script:BuildId.ToCharArray()) { $sum += [int]$ch }
    if (($sum -ne $script:AuthorSeal) -or [string]::IsNullOrWhiteSpace($script:Author)) {
        throw [System.InvalidOperationException]::new(
            ('Build metadata check failed. Check the package source: ' + $script:RepoUrl)
        )
    }
    return $true
}
