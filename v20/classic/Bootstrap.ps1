# Part of v20\classic: v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1),
# from the WinTunePro 19 files Pro-Universal-Windows-Optimizer-v19_0.ps1 (MIG-09 changes are marked AUDIT).

function Get-WtpBootstrapText {
    param([Parameter(Mandatory)][string]$Pl, [Parameter(Mandatory)][string]$En)
    if ($script:UILang -eq 'pl') { return $Pl }
    return $En
}

# ============================================================
# CRASH REPORT - on any hard error, write a .txt to the Desktop
# so a tester can just drag the file instead of retyping the error.
# ============================================================

function Write-CrashReport {
    param([System.Management.Automation.ErrorRecord]$ErrorRecord, [string]$Where = '')
    try {
        $desktop = [Environment]::GetFolderPath('Desktop')
        if (-not $desktop -or -not (Test-Path -LiteralPath $desktop)) { $desktop = $env:USERPROFILE }
        if (-not $desktop) { $desktop = (Get-Location).Path }

        $day = (Get-Date).ToString('yyyy-MM-dd')
        $sessionStamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
        $root = Join-Path $desktop 'WinTunePro-BLEDY'
        $dayRoot = Join-Path $root $day
        $sessionRoot = Join-Path $dayRoot ('Blad-sesji-' + $sessionStamp)
        foreach ($p in @($root,$dayRoot,$sessionRoot)) {
            if (-not [System.IO.Directory]::Exists($p)) { [void][System.IO.Directory]::CreateDirectory($p) }
        }

        $stamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss_fff')
        $file  = Join-Path $sessionRoot ("WinTunePro-BLAD-" + $stamp + ".txt")
        $index = Join-Path $dayRoot 'INDEX-bledow.txt'

        $ver = 'unknown'; try { if ($script:Version) { $ver = $script:Version } } catch { $null = $_ }
        $ii = $ErrorRecord.InvocationInfo
        $osCap=''; try { $osCap = (Get-CimInstance -OperationTimeoutSec 30 Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption } catch { $null = $_ }
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add('WinTunePro - RAPORT BLEDU / ERROR REPORT')
        $lines.Add('========================================')
        $lines.Add('Data / Date        : ' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))
        if ($Where) { $lines.Add('Miejsce / Where    : ' + $Where) }
        $lines.Add('Plik / File        : ' + [string]$ii.ScriptName)
        $lines.Add('Linia / Line       : ' + [string]$ii.ScriptLineNumber)
        $lines.Add('Blad / Error       : ' + $ErrorRecord.Exception.Message)
        if ($ii.Line) { $lines.Add('Kod / Code         : ' + $ii.Line.Trim()) }
        $lines.Add('Kategoria/Category : ' + [string]$ErrorRecord.CategoryInfo.Category)
        $lines.Add('')
        $lines.Add('WinTunePro         : ' + $ver)
        $lines.Add('PowerShell         : ' + $PSVersionTable.PSVersion.ToString() + ' (' + $PSVersionTable.PSEdition + ')')
        $lines.Add('Windows            : ' + $osCap + '  [' + [System.Environment]::OSVersion.Version.ToString() + ']')
        $lines.Add('')
        $lines.Add('Folder raportow    : ' + $sessionRoot)
        $lines.Add('')
        $lines.Add('Slad stosu / Stack trace:')
        $lines.Add([string]$ErrorRecord.ScriptStackTrace)
        [System.IO.File]::WriteAllLines($file, $lines.ToArray(), [System.Text.Encoding]::UTF8)

        $idxLine = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' | ' + $ver + ' | ' + $Where + ' | ' + $ErrorRecord.Exception.Message + ' | ' + $file
        [System.IO.File]::AppendAllText($index, $idxLine + [Environment]::NewLine, [System.Text.Encoding]::UTF8)

        Write-Host ''
        Write-Host (Get-WtpBootstrapText '  Zapisano raport bledu w folderze:' '  Error report saved in folder:') -ForegroundColor Cyan
        Write-Host ('  ' + $sessionRoot) -ForegroundColor Cyan
        Write-Host (Get-WtpBootstrapText '  Dolacz caly folder lub plik ZIP do zgloszenia.' '  Attach the whole folder or ZIP to your report.') -ForegroundColor Gray
        try { Start-Process explorer.exe $sessionRoot -ErrorAction SilentlyContinue } catch { $null = $_ }
    } catch {
        # crash reporter must never crash the crash handler
    }
}

function Show-HkcuElevationWarning {
    $script:HkcuAccountMismatch = $false
    try {
        $current = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        $owners = @()
        try {
            $explorers = @(Get-CimInstance -OperationTimeoutSec 30 Win32_Process -Filter "name='explorer.exe'" -ErrorAction SilentlyContinue)
            foreach ($p in $explorers) {
                try {
                    $o = Invoke-CimMethod -OperationTimeoutSec 30 -InputObject $p -MethodName GetOwner -ErrorAction SilentlyContinue
                    if ($o -and $o.User) {
                        $dom = if ($o.Domain) { $o.Domain } else { $env:COMPUTERNAME }
                        $owners += ($dom + '\' + $o.User)
                    }
                } catch { $null = $_ }
            }
        } catch { $null = $_ }

        $owners = @($owners | Where-Object { $_ } | Select-Object -Unique)
        if ($owners.Count -gt 0 -and ($owners -notcontains $current)) {
            $script:HkcuAccountMismatch = $true
            if (-not $Silent) {
                Write-Host ''
                Write-Host (Get-WtpBootstrapText '[BLOKADA] HKCU / inne konto administratora' '[BLOCKED] HKCU / different elevated account') -ForegroundColor Red
                Write-Host ((Get-WtpBootstrapText '       Biezace konto administratora : ' '       Current elevated account : ') + $current) -ForegroundColor Yellow
                Write-Host ((Get-WtpBootstrapText '       Wykryci uzytkownicy pulpitu : ' '       Desktop user(s) detected : ') + ($owners -join ', ')) -ForegroundColor Yellow
                Write-Host (Get-WtpBootstrapText '       Guarded Apply zostanie zablokowane, aby nie zapisac HKCU i rollbacku dla niewlasciwego konta.' '       Guarded Apply will be blocked so HKCU and rollback state are not written for the wrong account.') -ForegroundColor Yellow
            }
            Write-Log ('HKCU account mismatch: elevated account=' + $current + '; desktop owners=' + ($owners -join ', ')) -Level 'WARN'
        }
    } catch {
        try { Write-Log ('HKCU account check failed: ' + $_.Exception.Message) -Level 'WARN' } catch { $null = $_ }
    }
}

# =============================================================
# KONIEC MODUŁU: NAPRAWA I ODBUDOWA WINDOWS
# =============================================================

# =============================
# Main
# =============================
function Get-Wtp20BridgeVersion {
    # AUDIT: P1-01c - the release version comes from v20\version.json only.
    try { return [string](Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'version.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop).Version }
    catch { return '20.0.0' }
}

function Get-Wtp20BridgeArgument([string]$Name, $Default = $null) {
    # A hashtable when the window already runs as administrator, a JSON object after UAC.
    # StrictMode throws on a missing JSON property, so both shapes are read the same safe way.
    if ($null -eq $Wtp20Argument) { return $Default }
    if ($Wtp20Argument -is [Collections.IDictionary]) {
        if ($Wtp20Argument.Contains($Name)) { return $Wtp20Argument[$Name] }
        return $Default
    }
    $property = $Wtp20Argument.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $Default
}
