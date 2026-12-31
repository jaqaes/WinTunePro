#requires -Version 5.1
# AUDIT: MIG-06 - WinTunePro 20 runs its classic operations (Debloat, Appx, OEM, privacy, hardening,
# classic undo, power reset, automation, default profile, causes, Sysprep) from v20\classic. The code
# is the WinTunePro 19 code: the parameters and start-up lines of Pro-Universal-Windows-Optimizer-v19_0.ps1,
# the functions those operations reach (Bootstrap, Core, ...), the load-time state of its scripts
# (State.ps1) and its bridge block, without the v19 self-test and menus.
# AUDIT: MIG-09 - data, modules and the package list are the v20 ones; -Daemon runs the automation task.
# Each part is checked against SHA256.json before it runs.
[CmdletBinding()]
param(
    [ValidateSet('Analyze','Optimize','Rollback','Audit','Repair','Compare')]
    [string]$Mode = 'Analyze',

    # STAGE3 v14.2 / v16: UI language. Default is English (global-facing). 'auto' = detect from
    # system UI culture (pl-* -> Polish, otherwise English). Force Polish with -Language pl.
    [ValidateSet('pl','en','auto','system')]
    [string]$Language = 'en',

    [ValidateSet('Safe','Balanced','Maximum','Gaming','Workstation','LowEnd','Laptop','LaptopGamingSafe','GamingLaptop','OfficeLaptop','LowRAM','BatterySaver','Snappy','AutoSafe','AutoFull','Custom')]
    [string]$OptimizerProfile = 'Safe',

    [ValidatePattern('^(?!\.{1,2}$)[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$')]
    [string]$SessionId,
    [ValidatePattern('^(?!\.{1,2}$)[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$')]
    [string]$RollbackSessionId = '',
    [switch]$RollbackLatest, # One-click rollback: cofa najnowsza sesje Optimize bez wpisywania ID
    # AUDIT: RC3-02 (P0-02) - the module names the Renovation journal writes (WindowsUpdate, Network, Spooler, Time) are accepted.
    [ValidateSet('All','Registry','Services','Power','DNS','NetworkAdapterAdvanced','NetworkAdapterPower','Defender','ScheduledTasks','Hardening','AdvancedOperations','WindowsUpdate','Network','Spooler','Time')]
    [string[]]$RollbackModules = @('All'),

    [ValidateSet('Keep','Manual')]
    [string]$SearchIndexingMode = 'Keep',

    [ValidateSet('Keep','Google','Cloudflare','Quad9')]
    [string]$DnsMode = 'Keep',

    [switch]$EnablePowerTweaks,
    [switch]$EnableUiTweaks,
    [switch]$EnableGamingTweaks,
    [switch]$EnableNetworkTweaks,
    [switch]$EnableServiceTuning,
    [switch]$EnableCleanup,
    [switch]$EnableRepair,
    [switch]$EnableNetworkRepair,
    [switch]$EnableGamingSession,
    [switch]$EnableExperimentalTweaks,
    [switch]$NoRestorePoint,
    [switch]$NoPause,
    [switch]$Silent,
    [switch]$AutoRestart,
    [switch]$ForceCloseApps,        # Wymagane razem z -Silent aby zamykac procesy bez pytania
    [switch]$DryRun,                # Symulacja — pokazuje co zostanie zmienione bez zadnych zmian w systemie
    [switch]$Daemon,                # PHASE-A v15: background automation engine loop (started by the scheduled task)
    [switch]$ValidateState,         # PHASE-A v15: one-shot post-restart validation of applied tweaks
    [switch]$ResumeRenovation,      # RENOVATION 2.0 section D: resume a multi-restart renovation pipeline
    [switch]$DeepScan,              # Wolniejsze testy diagnostyczne: defrag /A, dxdiag, ping MTU, dluzsze logi
    [switch]$SkipV13Audit,          # Pomija rozszerzony audit v13.1, jesli chcesz tylko szybki run
    [switch]$EnableMemoryDiagnosticSchedule, # Opcjonalnie planuje mdsched.exe; nie robi sie samo bez tej flagi
    [string]$CustomProfilePath = '', # JSON preset uzytkownika dla -Profile Custom
    [switch]$EnableUltimatePerfPlan, # Ultimate Performance zamiast High Performance (realny zysk CPU)
    [switch]$EnableVbsDisable,       # Wylacz VBS/Memory Integrity — realny zysk FPS, obniza bezpieczenstwo
    [switch]$EnableTelemetryTuning,  # Opcjonalnie dla LaptopGamingSafe: DiagTrack -> Manual. Moze psuc Insider/rollout funkcji.
    [switch]$EnableWindowsUpdatePause,# Opcjonalnie dla LaptopGamingSafe: pauza WU 7 dni, mniej pracy w tle.
    [switch]$EnablePostDebloaterRepair, # Przywraca skladniki czesto psute przez debloatery: Insider telemetry, WU, Store/Xbox.
    [switch]$EnableStartupReview,     # Bezpieczny przeglad autostartu; nic nie wylacza bez potwierdzenia.
    [switch]$EnableNvidiaProfile,     # Opcjonalny profil NVIDIA przez nvidia-smi / rejestr, bez OC i bez Coolbits.
    [switch]$EnablePerformanceFeelMode, # Opcjonalny modul: responsywnosc UI/input lag/stutter/audio/gaming helper.
    [switch]$EnableBenchmarkReport,   # Rozszerzony benchmark/raport przed-po dla laptopa.
    [switch]$EnableRiskPackModule,    # Jeden duzy pakiet opcjonalny: telemetria/WU/uslugi/siec/VBS z uczciwym opisem ryzyka.
    [switch]$ForceRiskyInSilent,      # v16.9.2: allow risky ops (e.g. VBS/HVCI off) to run under -Silent on managed images.
    [ValidateSet('Guarded','Advanced')]
    [string]$ExecutionPath = 'Guarded', # Guarded uses the transactional v18 executor. Advanced exposes legacy engineer-only modules.
    [switch]$EnableNicAdvancedTuning,
    [switch]$EnableAdapterPowerTuning,
    [switch]$EnableDefenderExclusion,
    [switch]$EnableAdvancedAppxRemoval,
    [switch]$EnableExternalDebloatCatalog,
    [switch]$ForceWithoutRestorePoint,
    [ValidateSet('Auto','Esport','AAA','Silent','Work')]
    [string]$Scenario = 'Auto',
    [switch]$DisableSmartMode,       # Wylacza warstwe decyzyjna Smart Mode (domyslnie aktywna)
    [switch]$SkipProDashboard,        # Pomija raport Pro Dashboard v14
    [switch]$EnableFirstRunWizard,    # W trybie interaktywnym pokazuje kreator wyboru profilu
    [switch]$EngineeringCenter,
    [switch]$EngineeringSelfTest,
    [ValidateSet('debloat','debloat-plan','debloat-restore','privacy','hardening','classic-sessions','classic-rollback','power-reset','automation-install','automation-remove','automation-status','appx-remove','oem-apply','default-apply','default-restore','sysprep-read','causes','debloat-reapply','debloat-state','fast-startup','renovation-diagnose','renovation')][string]$Wtp20Operation,
    $Wtp20Argument,
    [switch]$NonInteractive,         # Engine-only mode: no prompts, no menus; functions return objects/JSON
    [string]$GameFolder = ''         # Sciezka do folderu z grami - wykluczona z Windows Defender (np. "D:\Games")
)
# AUDIT: MIG-09 - the folder with data\v18 and the v18 modules is v20 (was Components).
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$script:WtpClassicProjectRoot = $ProjectRoot
if (!$Daemon -and !$Wtp20Operation) { throw 'Classic.ps1 runs a -Wtp20Operation or the -Daemon task.' }
# AUDIT: P0-06 - classic-sessions only reads the Legacy store (Users have read access), so it needs no UAC.
# AUDIT: P0-05 - debloat-plan is a read for the consent window and needs no UAC either.
if (!$EngineeringCenter -and $Wtp20Operation -notin @('selftest','sysprep-read','causes','debloat-state','classic-sessions','debloat-plan')) {
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    if (!([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'The classic operating mode requires administrative privileges.'
    }
}
Set-StrictMode -Version Latest
if ($NonInteractive -or $env:WTP_NONINTERACTIVE -eq '1') { $script:WtpNonInteractive = $true }
# v16.9.9-PS5: on Windows PowerShell 5.1 the console defaults to a legacy code page, which
# garbles Polish characters and box-drawing used by the BIOS UI. Force UTF-8 output.
try { [System.Console]::OutputEncoding = [System.Text.Encoding]::UTF8; $OutputEncoding = [System.Text.Encoding]::UTF8 } catch { $null = $_ }
$ErrorActionPreference = 'Stop'
$script:WtpStartupQuiet = [bool]($Wtp20Operation -or $EngineeringCenter -or $NonInteractive -or $Silent -or $Daemon -or $ValidateState -or $ResumeRenovation -or $PSBoundParameters.ContainsKey('Mode') -or $PSBoundParameters.ContainsKey('OptimizerProfile'))
if (-not $script:WtpStartupQuiet) {
    try {
        if (-not [Console]::IsOutputRedirected) { Write-Host 'WinTunePro 19.0.0' -ForegroundColor Cyan }
    } catch { $null = $_ }
}
# AUDIT: MIG-09 - the whole package is checked against SHA256.json (was the v19 PACKAGE-SHA256.json check).
. (Join-Path $ProjectRoot 'Verify-Package.ps1')
Assert-Wtp20Package



# =============================
# Globals
# =============================
$script:AppName    = 'WinTunePro'
$script:Author     = 'jaqøæs'
$script:BuildId    = 'jaqoaes'         # ASCII build signature; part of program logic (reports, spec sheet, preview, integrity check)
$script:AuthorSeal = 740               # char-code sum of BuildId - verified at runtime by Test-BuildIntegrity
$script:RepoUrl    = 'https://github.com/jaqaes/WinTunePro'
$script:VersionFile = Join-Path $ProjectRoot 'data/v18/version.json'
try {
    if (Test-Path -LiteralPath $script:VersionFile) {
        $script:VersionInfo = Get-Content -LiteralPath $script:VersionFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $script:Version = [string]$script:VersionInfo.Version
    } else {
        $script:Version = '19.0.0'
    }
} catch {
    $script:Version = '19.0.0'
} # v18 release; detailed history lives in CHANGELOG.md
$script:Desktop    = [Environment]::GetFolderPath('Desktop')
$script:RootFolder = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)) 'WinTunePro-State-v18\Legacy'
# Stage22: persistent UI settings belong to the user profile, not to the elevated
# Desktop reports folder. When running as administrator, Desktop/HKCU can point to
# a different account; LOCALAPPDATA is the least surprising per-user location.
if ($env:LOCALAPPDATA) {
    $script:SettingsFolder = Join-Path $env:LOCALAPPDATA 'WinTunePro\settings'
} else {
    $script:SettingsFolder = Join-Path $script:RootFolder '_settings'
}
$script:LanguagePreferencePath = Join-Path $script:SettingsFolder 'ui-language.json'
$script:PersistedUILang = ''
if (-not $PSBoundParameters.ContainsKey('Language')) {
    try {
        if (Test-Path -LiteralPath $script:LanguagePreferencePath) {
            $pref = Get-Content -LiteralPath $script:LanguagePreferencePath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if ($pref.Language -in @('pl','en')) { $script:PersistedUILang = [string]$pref.Language }
        }
    } catch {
        $script:PersistedUILang = ''
    }
}
$script:Now        = Get-Date
if (-not $SessionId) { $SessionId = $script:Now.ToString('yyyyMMdd_HHmmss_fff') + '_' + [guid]::NewGuid().ToString('N').Substring(0,8) }
if ($SessionId -notmatch '^(?!\.{1,2}$)[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$') { throw 'Invalid SessionId.' }
$script:SessionId            = $SessionId
$script:SessionFolder        = Join-Path $script:RootFolder $script:SessionId
$script:LogFolder            = Join-Path $script:SessionFolder 'Logs'
$script:ReportFolder         = Join-Path $script:SessionFolder 'Reports'
$script:BackupFolder         = Join-Path $script:SessionFolder 'Backups'
$script:RegistryBackupFolder = Join-Path $script:BackupFolder 'Registry'
$script:ManifestPath         = Join-Path $script:SessionFolder 'manifest.json'
$script:TranscriptPath       = Join-Path $script:LogFolder 'transcript.log'
$script:MainLog              = Join-Path $script:LogFolder 'main.log'
$script:ErrorLog             = Join-Path $script:LogFolder 'errors.log'
$script:ChangeLog            = Join-Path $script:LogFolder 'changes.log'
$script:WarningLog           = Join-Path $script:LogFolder 'warnings.log'
$script:SummaryPath          = Join-Path $script:ReportFolder 'summary.txt'
$script:HtmlReportPath       = Join-Path $script:ReportFolder 'raport.html'
$script:BeforeSnapshotPath   = Join-Path $script:ReportFolder 'before.json'
$script:AfterSnapshotPath    = Join-Path $script:ReportFolder 'after.json'
$script:AnalyzeReportPath    = Join-Path $script:ReportFolder 'analyze_report.txt'
$script:BenchmarkPath        = Join-Path $script:ReportFolder 'benchmark.txt'
$script:ValidationPath       = Join-Path $script:ReportFolder 'validation.txt'
$script:BenchmarkBefore      = $null
$script:BenchmarkAfter       = $null
$script:AutoRolledBack       = New-Object System.Collections.Generic.List[PSCustomObject]
$script:ProfileDescription   = ''
$script:ProfileRisk          = ''
$script:EnableAutoRollback   = $false
$script:EnableAdvancedDiag   = $false
$script:GamingProfileActive  = $false
$script:AllowGlobalWindowsUpdatePause = $false
$script:WorkstationProfile   = $false
$script:LowEndProfile        = $false
$script:LaptopProfile        = $false
$script:EnableLaptopGamingSafeMode = $false
$script:LaptopOptionalTelemetryTuning = $false
$script:LaptopOptionalWindowsUpdatePause = $false
$script:LaptopOptionalVbsDisable = $false
$script:LaptopOptionalPostDebloaterRepair = $false
$script:LaptopOptionalStartupReview = $false
$script:LaptopOptionalNvidiaProfile = $false
$script:LaptopOptionalPerformanceFeelMode = $false
$script:LaptopOptionalBenchmarkReport = $false
$script:EnableRiskPackBundle = [bool]$EnableRiskPackModule
$script:RiskPackContext      = ''
$script:QuickPerformanceFeelOnly = $false
$script:LaptopOnAC           = $true
$script:ForceUltimatePerfPlan = $false
$script:SmartModeEnabled    = -not [bool]$DisableSmartMode
$script:ETWActive            = $false
$script:ETWProfile           = $null
$script:ETWOutput            = $null
$script:HWProfile            = $null
$script:MemTopology          = $null
$script:ExitCode             = 0
$script:SanityWarnings       = New-Object System.Collections.Generic.List[string]
$script:CounterNameMap       = $null   # FIX v14.0.1: cache tlumaczen nazw licznikow wydajnosci (locale)

# ============================================================
# STAGE3 v14.2: UI LANGUAGE LAYER (PL/EN)
# Code and logs stay in English; everything the user SEES in the console
# goes through T('key'). Adding a language = adding one table below.
# ============================================================
if ((-not $PSBoundParameters.ContainsKey('Language')) -and $script:PersistedUILang -in @('pl','en')) {
    $script:UILang = $script:PersistedUILang
}
elseif ($Language -notin @('auto','system')) {
    $script:UILang = $Language
}
elseif ((Get-UICulture).TwoLetterISOLanguageName -eq 'pl') {
    $script:UILang = 'pl'
}
else {
    $script:UILang = 'en'
}

$wtpPackageRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$wtpHashes = Get-Content -LiteralPath (Join-Path $wtpPackageRoot 'SHA256.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
foreach ($wtpPart in @(
    'Bootstrap.ps1',
    'UiText.ps1',
    'PolishText.ps1',
    'Steps.ps1',
    'Registry.ps1',
    'SystemInfo.ps1',
    'RestorePoint.ps1',
    'Trust.ps1',
    'Intro.ps1',
    'DebloatJournal.ps1',
    'DebloatEvidence.ps1',
    'DebloatRollback.ps1',
    'DebloatPlan.ps1',
    'DebloatServices.ps1',
    'DebloatAppx.ps1',
    'Optimize.ps1',
    'System.ps1',
    'Renovation.ps1',
    'Automation.ps1',
    'Strings.En.ps1',
    'Strings.Pl.ps1',
    'Sessions.ps1',
    '..\shared\Power.ps1',
    '..\shared\UserDataRestore.ps1',
    '..\shared\Evidence.ps1',
    '..\shared\RegistryGuard.ps1',
    '..\shared\Progress.ps1',
    '..\shared\RollbackHelpers.ps1',
    '..\shared\ClassicRollback.ps1',
    'State.ps1'
)) {
    $wtpFull = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot $wtpPart))
    $wtpRelative = $wtpFull.Substring($wtpPackageRoot.Length + 1).Replace('\','/')
    $wtpExpected = $wtpHashes.PSObject.Properties[$wtpRelative]
    if (-not $wtpExpected) { throw ('Refusing to load an unlisted classic part: ' + $wtpRelative) }
    $wtpActual = (Get-FileHash -LiteralPath $wtpFull -Algorithm SHA256 -ErrorAction Stop).Hash
    if ($wtpActual -ine [string]$wtpExpected.Value) { throw ('SHA-256 mismatch, refusing to load: ' + $wtpRelative) }
    . $wtpFull
}
Remove-Variable -Name wtpPackageRoot,wtpHashes,wtpPart,wtpFull,wtpRelative,wtpExpected,wtpActual -ErrorAction SilentlyContinue
$wtp20DebloatCatalog = Join-Path (Split-Path -Parent $PSScriptRoot) 'DebloatCatalog.ps1'
if (Test-Path -LiteralPath $wtp20DebloatCatalog -PathType Leaf) { . $wtp20DebloatCatalog }
# AUDIT: MIG-09 - the automation task entry point (scheduled: Classic.ps1 -Daemon).
if ($Daemon) { Invoke-AutomationDaemon; exit 0 }

if ($Wtp20Operation) {
    $script:Version=Get-Wtp20BridgeVersion
    if ($Wtp20Operation -eq 'debloat-plan') {
        # AUDIT: P0-05 D-09 - read-only plan for the consent window; runs without UAC.
        $tier = [string](Get-Wtp20BridgeArgument 'Tier' '')
        if ($tier -notin @('standard','aggressive','maximum','ultra')) { throw 'invalid_debloat_tier' }
        Get-DebloatPlan -Tier $tier -Persist ([bool](Get-Wtp20BridgeArgument 'Persist' $false))
        return
    }
    if ($Wtp20Operation -eq 'debloat-state') {
        $path=Get-DebloatStatePath
        if ([IO.File]::Exists($path)) { Write-Host $path }
        else { Write-Host (UI "Brak zapisanego eksportu: $path" "No state export was found at: $path") }
        return
    }
    if ($Wtp20Operation -eq 'sysprep-read') { Invoke-SysprepReadinessCheck; return }
    if ($Wtp20Operation -eq 'renovation-diagnose') {
        # AUDIT: A2-03 - a read for the Renovation choice, before Initialize-Folders: no classic session.
        Assert-Admin
        Invoke-Wtp20Renovation -DiagnoseOnly
        return
    }
    if ($Wtp20Operation -eq 'causes') {
        # AUDIT: P1-07b - heaviest cause first, a readable weight, and the repair key for the window.
        # AUDIT: RC4-09 - the console note "collecting signals" (Write-Host) is no result: with no cause found
        # the window showed it as the only line, which looked like a read still running.
        $findings=Invoke-RootCauseEngine 6>$null
        $findings | Where-Object { $_ } | Sort-Object { Get-CauseSortKey -Cause $_ } | ForEach-Object {
            $weight=[string]$_.Weight
            $badge=if ($weight -like 'S*') { '~'+[int]($weight.Substring(1))+' s' } else { switch ($weight) { 'H' { T 'rca.w.high' } 'M' { T 'rca.w.med' } 'L' { T 'rca.w.low' } default { $weight } } }
            "[$badge] $($_.Text) | $($_.Hint)"+$(if ($_.RepairKey) { ' | repair='+$_.RepairKey } else { '' })
        }
        return
    }
    if ($Wtp20Operation -in @('classic-sessions','automation-status')) {
        if ($Wtp20Operation -eq 'automation-status') {
            $paths=Get-AutomationPaths
            $status=try { Get-ScheduledTask -TaskName $script:DaemonTaskName -ErrorAction Stop }
              catch { if ($_.FullyQualifiedErrorId -notmatch 'CmdletizationQuery_NotFound') { throw }; $null }
            [pscustomobject]@{Task=$(if ($status) {[string]$status.State} else {'absent'});Paths=$paths}
            return
        }
        # AUDIT: MIG-06 - the list reads the Legacy store through a function with parameters.
        Get-Wtp20ClassicSessions -Root $script:RootFolder -UserSid $script:Manifest.UserSid
        return
    }
    Initialize-Folders
    # AUDIT: W2 - the Debloat journal is read before any change and before the restore point. A
    # journal of another account, a damaged one or a lone .bak stops here with
    # debloat_journal_decision:<choices>:<reason>; the window asks and repeats with JournalDecision.
    if ($Wtp20Operation -in @('debloat','debloat-restore','appx-remove','fast-startup','oem-apply','debloat-reapply')) {
        $journalDecision=[string](Get-Wtp20BridgeArgument 'JournalDecision' '')
        if ($journalDecision -and $journalDecision -notin @('adopt','archive','backup')) { throw 'debloat_journal_decision_invalid' }
        $script:DebloatJournalDecision=$journalDecision
        $journalPath=Get-DebloatRestorePath
        if ((Test-Path -LiteralPath $journalPath) -or (Test-Path -LiteralPath ($journalPath+'.bak'))) { $null=Get-DebloatRestoreState }
    }
    # AUDIT: S6 - one set of counters per run.
    $script:DebloatTally=$null
    if ($Wtp20Operation -eq 'default-apply') { Invoke-ApplyTweaksToDefaultProfile; return }
    if ($Wtp20Operation -eq 'default-restore') { Invoke-RestoreDefaultProfile -Confirmation YES; return }
    if ($Wtp20Operation -eq 'debloat-reapply') {
        $selection=Get-Wtp20BridgeArgument 'Selection' $null
        $path=''; $approvedHash=''
        if ($selection) {
            $path=if ($selection -is [Collections.IDictionary]) { [string]$selection['Path'] } elseif ($selection.PSObject.Properties['Path']) { [string]$selection.Path } else { '' }
            $approvedHash=if ($selection -is [Collections.IDictionary]) { [string]$selection['Hash'] } elseif ($selection.PSObject.Properties['Hash']) { [string]$selection.Hash } else { '' }
        }
        if ($path -and (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -cne $approvedHash) {
            throw 'debloat_catalog_changed'
        }
        if (!(Initialize-RestorePoint -Description 'WinTunePro 20 before Debloat reapply')) { throw 'debloat_restore_point_required' }
        $EnableExternalDebloatCatalog=[bool]$path
        # AUDIT: S2 - the hash the window showed replaces the console question.
        # AUDIT: RC3-23 (P1-05) - the same journal check as Debloat, also after an interrupted run.
        $script:Wtp20DebloatEvidence=$null
        try { Invoke-DebloatReapply -Path $path -ApprovedHash $approvedHash }
        finally { $script:Wtp20DebloatEvidence=Invoke-DebloatEvidenceStep }
        Write-DebloatEvidenceSummary $script:Wtp20DebloatEvidence
        return
    }
    if ($Wtp20Operation -eq 'appx-remove') {
        Assert-Admin
        $names=@($Wtp20Argument.Selection)
        $allow=@($script:DebloatMaxAppx+$script:DebloatUltraAppx)
        if (!$names.Count -or @($names | Where-Object { $_ -notin $allow }).Count) { throw 'package_outside_legacy_allowlist' }
        if (!(Initialize-RestorePoint -Description 'WinTunePro 20 before Appx removal')) { throw 'debloat_restore_point_required' }
        $script:DebloatMaxAppx=$allow
        $EnableAdvancedAppxRemoval=$true
        $script:DebloatAdvancedAppxConfirmed=$true
        if (!(Start-DebloatRestoreSession -Label 'Appx')) { throw 'debloat_state_unavailable' }
        # AUDIT: RC3-23 (P1-05) - the same journal check as Debloat, also after an interrupted run.
        $script:Wtp20DebloatEvidence=$null
        # AUDIT: RC4-01 - one step per package; a stop request is read before the next package.
        Set-WtpProgressTotal $names.Count
        try {
            foreach ($name in $names) {
                if (-not (Step-WtpProgress $name $name)) { throw 'operation_cancelled' }
                $count=Remove-DebloatAppxSafe -Name $name
                Write-Host "$name | $count"
            }
        } finally { $script:Wtp20DebloatEvidence=Invoke-DebloatEvidenceStep }
        Write-DebloatEvidenceSummary $script:Wtp20DebloatEvidence
        return
    }
    if ($Wtp20Operation -eq 'oem-apply') {
        $services=@($Wtp20Argument.Selection)
        $allowed=@($script:OemPresets | ForEach-Object Services)+@($script:VendorServiceGroups | ForEach-Object Svcs)
        if (!$services.Count -or @($services | Where-Object { $_ -notin $allowed }).Count) { throw 'vendor_service_outside_allowlist' }
        if (!(Initialize-RestorePoint -Description 'WinTunePro 20 before OEM Debloat')) { throw 'debloat_restore_point_required' }
        $script:Wtp20DebloatProcessSession=[Diagnostics.Process]::GetCurrentProcess().SessionId
        # AUDIT: RC3-23 (P1-05) - the same journal check as Debloat, also after an interrupted run.
        $script:Wtp20DebloatEvidence=$null
        try { Invoke-DebloatRun -Services $services -Apps @() -Persist -Label 'OEM' }
        finally { $script:Wtp20DebloatEvidence=Invoke-DebloatEvidenceStep }
        Write-DebloatSummary
        Write-DebloatEvidenceSummary $script:Wtp20DebloatEvidence
        return
    }
    if ($Wtp20Operation -eq 'fast-startup') {
        # AUDIT: A2-15 - Fast Startup on or off (WinTunePro 19 boot menu [3]). The old value goes to the
        # Debloat restore state first, so "Restore Debloat" takes it back; the value is read back.
        Assert-Admin
        $wanted=@($Wtp20Argument.Selection)
        if ($wanted.Count -ne 1 -or [string]$wanted[0] -notmatch '^HiberbootEnabled=([01])$') { throw 'invalid_fast_startup_selection' }
        $target=[int]$Matches[1]
        $fsPath='HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
        if (!(Start-DebloatRestoreSession -Label 'FastStartup')) { throw 'debloat_state_unavailable' }
        # AUDIT: RC3-23 (P1-05) - the same journal check as Debloat, also after a failed write.
        $script:Wtp20DebloatEvidence=$null
        try {
            Add-DebloatRegistryRestore -Path $fsPath -Name 'HiberbootEnabled' -Expected $target
            if (!(Test-Path -LiteralPath $fsPath)) { New-Item -Path $fsPath -Force -ErrorAction Stop | Out-Null }
            New-ItemProperty -LiteralPath $fsPath -Name 'HiberbootEnabled' -Value $target -PropertyType DWord -Force -ErrorAction Stop | Out-Null
            $after=Get-DebloatRegistryValueInfo -Path $fsPath -Name 'HiberbootEnabled'
            if (!$after.Exists -or $after.OldType -ne 'DWord' -or [uint32]$after.OldValue -ne [uint32]$target) { throw 'fast_startup_not_verified' }
        } finally { $script:Wtp20DebloatEvidence=Invoke-DebloatEvidenceStep }
        Write-Host (UI ('Ustawiono Fast Startup = {0}. Zadziała od następnego pełnego zamknięcia systemu.' -f $target) ('Fast Startup set to {0}. It takes effect from the next full shutdown.' -f $target))
        Write-DebloatEvidenceSummary $script:Wtp20DebloatEvidence
        return
    }
    if ($Wtp20Operation -eq 'renovation') {
        # AUDIT: A2-03 - the guided Renovation of WinTunePro 19 (Renovation.ps1).
        Assert-Admin
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'SelectionPlan.ps1')
        Invoke-Wtp20Renovation -Keys @($Wtp20Argument.Selection) -PlanHash ([string]$Wtp20Argument.PlanHash)
        return
    }
    if ($Wtp20Operation -eq 'classic-rollback') {
        Invoke-Rollback -RollbackSessionId $Wtp20Argument.Id
        return
    }
    if ($Wtp20Operation -eq 'privacy') {
        $items=@(Get-PrivacyItems | Where-Object { $_.Id -in @($Wtp20Argument.Ids) })
        if (!$items.Count -or $items.Count -ne @($Wtp20Argument.Ids).Count) { throw 'invalid_privacy_selection' }
        # AUDIT: P0-09 - HKCU items would change the approving administrator's account, not the desk user's.
        if ($env:WTP20_FOREIGN_ADMIN -eq '1' -and @($items | Where-Object { [string]$_.Path -like 'HKCU:*' }).Count) { throw 'foreign_admin_user_scope' }
        $script:Manifest.Mode='Privacy'
        $script:Manifest.Profile='Privacy'
        Save-Manifest
        $result=Invoke-WtpPrivacyBatch -Items $items
        $result | Add-Member -NotePropertyName SessionId -NotePropertyValue $script:SessionId
        ConvertTo-Json -InputObject $result -Depth 6
        if (!$result.Succeeded) { Write-Host $result.Error -ForegroundColor Red }
        return
    }
    if ($Wtp20Operation -eq 'hardening') {
        $script:Manifest.Mode='Hardening'
        $script:Manifest.Profile=$Wtp20Argument.Tier
        Save-Manifest
        Write-Host $script:SessionId
        if ($Wtp20Argument.Tier -eq 'EnableVbs') { Invoke-VbsEnable }
        # AUDIT: P0-04 - VBS / Memory Integrity can be switched off from WinTunePro 20 too (same gates as v19).
        elseif ($Wtp20Argument.Tier -eq 'DisableVbs') { Invoke-VbsDisable }
        else { Invoke-HardeningApply -Tier $Wtp20Argument.Tier }
        Save-Manifest
        return
    }
    if ($Wtp20Operation -eq 'power-reset') {
        $backup=Backup-AllPowerPlans -DestinationRoot $Wtp20Argument.BackupRoot
        Write-Host $backup[1]
        if (!(Invoke-WtpAdvancedPowerDefaultsReset -BackupFolder $backup[1])) { throw 'power_reset_incomplete' }
        return
    }
    if ($Wtp20Operation -eq 'automation-install') {
        if (!(Install-AutomationDaemon)) { throw 'automation_install_not_verified' }
        Write-Host (UI 'Zadanie automatyzacji zarejestrowane.' 'The automation task was registered.')
        return
    }
    if ($Wtp20Operation -eq 'automation-remove') {
        Uninstall-AutomationDaemon
        Write-Host (UI 'Zadanie automatyzacji usunięte.' 'The automation task was removed.')
        return
    }
    if ($Wtp20Operation -eq 'debloat-restore') {
        Invoke-DebloatRestore
        return
    }
    $tier=[string]$Wtp20Argument.Tier
    if ($tier -notin @('standard','aggressive','maximum','ultra')) { throw 'invalid_debloat_tier' }
    $shared=Join-Path (Split-Path -Parent $PSScriptRoot) 'DebloatCatalog.ps1'
    . $shared
    $table=(Get-Wtp20DebloatTierTable)[$tier]
    $persist=[bool](Get-Wtp20BridgeArgument 'Persist' $false)
    # AUDIT: P0-05 - only a duration the window offers for this tier is accepted.
    if (!(Test-Wtp20DebloatDuration -Tier $tier -Persist $persist)) { throw 'debloat_duration_not_allowed' }
    # AUDIT: P0-05 D-09 - only the plan the user approved runs; the hash ties it to the request.
    $planKeys=@(@(Get-Wtp20BridgeArgument 'PlanItems' @()) | Where-Object { $_ } | ForEach-Object { ([string]$_).ToLowerInvariant() })
    $known=@(Get-Wtp20BridgeArgument 'Known' @())
    $requestedApps=@(Get-Wtp20BridgeArgument 'Apps' @())
    if ([string](Get-Wtp20BridgeArgument 'PlanHash' '') -cne (Get-Wtp20DebloatPlanHash -Tier $tier -Persist $persist -Keys $planKeys -Known $known -Apps $requestedApps)) { throw 'debloat_plan_changed' }
    $knownKeys=@($known | ForEach-Object { ([string]$_.Key).ToLowerInvariant() } | Sort-Object -Unique)
    $expectedKeys=@($planKeys | Where-Object { $_ -match '^(service|reg|userservice)\|' } | Sort-Object -Unique)
    if (($knownKeys -join "`n") -cne ($expectedKeys -join "`n") -or $knownKeys.Count -ne $known.Count) { throw 'debloat_plan_changed' }
    $droppedKeys=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    if ($known.Count) {
        $current=Get-DebloatPlan -Tier $tier -Persist $persist
        $currentByKey=@{}
        foreach ($item in $current.Items) { $currentByKey[$item.Key]=$item }
        foreach ($item in $known) {
            $key=[string]$item.Key
            $observed=$currentByKey[$key]
            # AUDIT: W1 - services change state by themselves (trigger start, idle stop) during the
            # minute between the preview and UAC. A service no longer in the plan is skipped; a
            # different state text is accepted while it is still listed; the executor reads every
            # service again and changes only approved keys. Registry values stay strict.
            if ($key -match '^(service|userservice)\|') {
                if (!$observed -or $observed.Mode -notin @('do','optional')) { [void]$droppedKeys.Add($key) }
                continue
            }
            if (!$observed -or $observed.Mode -notin @('do','optional') -or [string]$observed.En -cne [string]$item.En) { throw 'debloat_plan_changed' }
        }
    }
    $script:Wtp20DebloatPlan=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($key in $planKeys) { if (!$droppedKeys.Contains($key)) { [void]$script:Wtp20DebloatPlan.Add($key) } }
    # AUDIT: B14-P3 - Maximum and Ultra: the Disabled list, plus lfsvc and WerSvc when their tick stayed.
    $script:Wtp20DebloatDisable=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    if ($tier -in @('maximum','ultra')) {
        $disabledSets=Get-Wtp20DebloatDisabledServices
        foreach ($name in @($disabledSets.Always)) { [void]$script:Wtp20DebloatDisable.Add($name) }
        foreach ($name in @($disabledSets.Optional)) {
            if ($script:Wtp20DebloatPlan.Contains('servicedisable|'+$name.ToLowerInvariant())) {
                [void]$script:Wtp20DebloatDisable.Add($name)
                [void]$script:Wtp20DebloatPlan.Add('service|'+$name.ToLowerInvariant())
            }
        }
    }
    $script:Wtp20DebloatRules=Get-Wtp20DebloatServiceRules
    $script:Wtp20DebloatHardwareSkipped=0
    $script:Wtp20DebloatUnplanned=0
    Test-BuildIntegrity
    if ($tier -ne 'standard' -or $persist) {
        if (!(Initialize-RestorePoint -Description 'WinTunePro 20 before Debloat')) { throw 'debloat_restore_point_required' }
    }
    # AUDIT: D-14 A06 - polite close only after authorization and any required checkpoint.
    $appIds=@($requestedApps | Where-Object { $_ -in $table.Apps })
    # AUDIT: A06
    $script:Wtp20DebloatForceApps=$false
    $sessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId
    $script:Wtp20DebloatProcessSession=$sessionId
    $script:Wtp20DebloatApps=$appIds
    $script:Wtp20DebloatEvidence=$null
    # AUDIT: RC4-01 - steps shown in the window: services and programs, then tasks, registry, Appx and
    # autostart for Maximum, and user services for Ultra. A stop request ends the run between two steps.
    Set-WtpProgressTotal $(switch ($tier) { 'maximum' { 6 } 'ultra' { 7 } default { 2 } })
    try {
        switch ($tier) {
            'maximum' { Invoke-DebloatMaximum -Services $table.Services -Apps $appIds }
            'ultra' { Invoke-DebloatUltra -Services ((Get-Wtp20DebloatTierTable).maximum.Services) -Apps $appIds }
            default { Invoke-DebloatRun -Services $table.Services -Apps $appIds -Persist:$persist -Label $tier }
        }
    } finally {
        # AUDIT: U16-TX - evidence for every open journal entry, also after an interrupted run, so
        # Recovery shows what changed before the error. A failed read never hides the run's own error.
        # AUDIT: RC3-23 (section 6 item 05) - a failed check is returned as Failed and shown below.
        $script:Wtp20DebloatEvidence=Invoke-DebloatEvidenceStep
    }
    # AUDIT: S6 - one summary for every category, with hardware skips apart from unticked options.
    # AUDIT: U15-PART - no successful response for an incomplete run.
    $counts=Get-DebloatTally
    if ($counts.ServicesFailed + $counts.ProcessesFailed + $counts.TasksFailed + $counts.RegistryFailed + $counts.AutostartFailed + $counts.UserServicesFailed -gt 0) { throw 'debloat_interrupted' }
    Write-DebloatSummary -Tally $counts -HardwareSkipped $script:Wtp20DebloatHardwareSkipped -NotApproved $script:Wtp20DebloatUnplanned
    Write-DebloatEvidenceSummary $script:Wtp20DebloatEvidence
    Write-Host (UI ("Zatwierdzony plan: {0} pozycji, skrót {1}." -f $planKeys.Count, ([string](Get-Wtp20BridgeArgument 'PlanHash' '')).Substring(0,12)) ("Approved plan: {0} items, digest {1}." -f $planKeys.Count, ([string](Get-Wtp20BridgeArgument 'PlanHash' '')).Substring(0,12)))
    return
}