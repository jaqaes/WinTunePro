# Loaded in the Engine module (Engine.psm1).
function Get-Wtp20SelfTestFolder {
    # The report goes to the Desktop, like the WinTunePro 19 self-test; the profile folder is the fallback.
    try {
        $desktop=[Environment]::GetFolderPath('Desktop')
        if ($desktop -and [IO.Directory]::Exists($desktop)) { return $desktop }
    } catch { $null=$_ }
    if ($env:USERPROFILE -and [IO.Directory]::Exists($env:USERPROFILE)) { return $env:USERPROFILE }
    return [IO.Path]::GetTempPath()
}

function Invoke-Wtp20SelfTest {
    # AUDIT: MIG-10 P0-01 - the self-test of the Engineer page checks the WinTunePro 20 package itself
    # (it ran the WinTunePro 19 self-test before). It changes no system setting; it writes one
    # report file (WinTunePro-SELFTEST-<mode>-<time>.txt) to the Desktop, as WinTunePro 19 did.
    #   ParserOnly - the PowerShell parser on every script of the package list;
    #   Quick      - also the package hashes, every JSON file, the same text keys in pl-PL and en-US,
    #                and the four v18 modules;
    #   Full       - also the environment: Windows, Desktop write access, winget, DISM, SFC and
    #                Checkpoint-Computer (a missing tool is a warning, not an error).
    # The developer test set stays in Test-WinTunePro.bat (Run-Tests.ps1).
    param([ValidateSet('ParserOnly','Quick','Full')][string]$Mode='Quick')
    $root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')).TrimEnd('\')
    $state=@{ Pl=(New-Object Collections.Generic.List[string]); En=(New-Object Collections.Generic.List[string]); Ok=0; Warn=0; Fail=0 }
    # The parameter names differ from the list names: PowerShell variable names ignore case.
    function Add-Wtp20SelfTestLine([string]$Level,[string]$TextPl,[string]$TextEn) {
        switch ($Level) {
            'OK' { $state.Ok++; $markPl='[OK] '; $markEn='[OK] ' }
            'WARN' { $state.Warn++; $markPl='[UWAGA] '; $markEn='[WARN] ' }
            default { $state.Fail++; $markPl='[BŁĄD] '; $markEn='[FAIL] ' }
        }
        $state.Pl.Add($markPl+$TextPl)
        $state.En.Add($markEn+$TextEn)
    }
    function Add-Wtp20SelfTestDetail([string]$Text) { $state.Pl.Add('    '+$Text); $state.En.Add('    '+$Text) }
    function Get-Wtp20SelfTestLevel([bool]$Ok) { if ($Ok) { 'OK' } else { 'FAIL' } }

    $listed=@()
    try {
        $list=Get-Content -LiteralPath (Join-Path $root 'SHA256.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $listed=@($list.PSObject.Properties | ForEach-Object { $_.Name.Replace('/','\') })
    } catch { Add-Wtp20SelfTestLine 'FAIL' ('Lista plików SHA256.json: '+$_.Exception.Message) ('File list SHA256.json: '+$_.Exception.Message) }
    # 1. Parser.
    $scripts=@($listed | Where-Object { [IO.Path]::GetExtension($_) -in @('.ps1','.psm1','.psd1') })
    $errors=New-Object Collections.Generic.List[string]
    foreach ($relative in $scripts) {
        $tokens=$null; $parseErrors=$null
        try {
            [void][Management.Automation.Language.Parser]::ParseFile((Join-Path $root $relative),[ref]$tokens,[ref]$parseErrors)
            foreach ($e in @($parseErrors)) { $errors.Add($relative+':'+$e.Extent.StartLineNumber+': '+$e.Message) }
        } catch { $errors.Add($relative+': '+$_.Exception.Message) }
    }
    Add-Wtp20SelfTestLine (Get-Wtp20SelfTestLevel ($scripts.Count -and !$errors.Count)) ('Składnia: {0} skryptów, błędów: {1}.' -f $scripts.Count,$errors.Count) ('Syntax: {0} scripts, {1} errors.' -f $scripts.Count,$errors.Count)
    foreach ($e in @($errors | Select-Object -First 20)) { Add-Wtp20SelfTestDetail $e }
    if ($Mode -ne 'ParserOnly') {
        # 2. Package hashes.
        try { Assert-Wtp20Package; Add-Wtp20SelfTestLine 'OK' ('Sumy kontrolne: {0} plików zgodnych z SHA256.json.' -f $listed.Count) ('Checksums: {0} files match SHA256.json.' -f $listed.Count) }
        catch { Add-Wtp20SelfTestLine 'FAIL' ('Sumy kontrolne: '+$_.Exception.Message) ('Checksums: '+$_.Exception.Message) }
        # 3. JSON files.
        $badJson=@(foreach ($relative in @($listed | Where-Object { [IO.Path]::GetExtension($_) -eq '.json' })) {
            try { $null=Get-Content -LiteralPath (Join-Path $root $relative) -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop } catch { $relative }
        })
        Add-Wtp20SelfTestLine (Get-Wtp20SelfTestLevel (!$badJson.Count)) ('Pliki JSON: nieczytelnych {0}.' -f $badJson.Count) ('JSON files: {0} unreadable.' -f $badJson.Count)
        foreach ($b in $badJson) { Add-Wtp20SelfTestDetail $b }
        # 4. Window texts: the same keys in both languages.
        try {
            $keys=@{}
            foreach ($lang in @('pl-PL','en-US')) {
                $keys[$lang]=@((Get-Content -LiteralPath (Join-Path $PSScriptRoot ($lang+'.json')) -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop).PSObject.Properties.Name)
            }
            $diff=@(Compare-Object $keys['pl-PL'] $keys['en-US'] | ForEach-Object { $_.InputObject })
            Add-Wtp20SelfTestLine (Get-Wtp20SelfTestLevel (!$diff.Count)) ('Teksty okna: {0} kluczy, różnic PL/EN: {1}.' -f $keys['pl-PL'].Count,$diff.Count) ('Window texts: {0} keys, {1} PL/EN differences.' -f $keys['pl-PL'].Count,$diff.Count)
            foreach ($d in @($diff | Select-Object -First 20)) { Add-Wtp20SelfTestDetail $d }
        } catch { Add-Wtp20SelfTestLine 'FAIL' ('Teksty okna: '+$_.Exception.Message) ('Window texts: '+$_.Exception.Message) }
        # 5. The v18 modules.
        foreach ($module in @('engine\WinTunePro.Engine.V18.psm1','games\WinTunePro.Games.psm1','hardening\WinTunePro.Hardening.psm1','measure\WinTunePro.Measure.psm1')) {
            try {
                $loaded=Import-Module (Join-Path $PSScriptRoot $module) -Force -DisableNameChecking -PassThru -ErrorAction Stop
                Add-Wtp20SelfTestLine (Get-Wtp20SelfTestLevel ($loaded.ExportedFunctions.Count -gt 0)) ('Moduł {0}: {1} funkcji.' -f $loaded.Name,$loaded.ExportedFunctions.Count) ('Module {0}: {1} functions.' -f $loaded.Name,$loaded.ExportedFunctions.Count)
            } catch { Add-Wtp20SelfTestLine 'FAIL' ('Moduł {0}: {1}' -f $module,$_.Exception.Message) ('Module {0}: {1}' -f $module,$_.Exception.Message) }
        }
    }
    if ($Mode -eq 'Full') {
        # 6. The environment, as in the WinTunePro 19 Full self-test. Missing tools are warnings.
        try {
            $os=Get-CimInstance -ClassName Win32_OperatingSystem -OperationTimeoutSec 30 -ErrorAction Stop
            Add-Wtp20SelfTestLine 'OK' ('Windows: {0}, kompilacja {1}.' -f $os.Caption,$os.BuildNumber) ('Windows: {0}, build {1}.' -f $os.Caption,$os.BuildNumber)
        } catch { Add-Wtp20SelfTestLine 'WARN' ('Odczyt wersji Windows (CIM) nieudany: '+$_.Exception.Message) ('Windows version read (CIM) failed: '+$_.Exception.Message) }
        $folder=Get-Wtp20SelfTestFolder
        try {
            $probe=Join-Path $folder ('WinTunePro-SELFTEST-WRITE-'+[guid]::NewGuid().ToString('N')+'.tmp')
            [IO.File]::WriteAllText($probe,'write-test')
            [IO.File]::Delete($probe)
            Add-Wtp20SelfTestLine 'OK' ('Folder raportu zapisywalny: '+$folder) ('Report folder writable: '+$folder)
        } catch { Add-Wtp20SelfTestLine 'WARN' ('Nie można zapisać w folderze raportu: '+$_.Exception.Message) ('Cannot write to the report folder: '+$_.Exception.Message) }
        $system=Join-Path $env:SystemRoot 'System32'
        foreach ($tool in @(@('winget','winget.exe'),@('DISM',(Join-Path $system 'dism.exe')),@('SFC',(Join-Path $system 'sfc.exe')),@('powercfg',(Join-Path $system 'powercfg.exe')))) {
            $cmd=Get-Command $tool[1] -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($cmd) { Add-Wtp20SelfTestLine 'OK' ('{0} dostępny: {1}' -f $tool[0],$cmd.Source) ('{0} available: {1}' -f $tool[0],$cmd.Source) }
            else { Add-Wtp20SelfTestLine 'WARN' ('{0} nie znaleziony.' -f $tool[0]) ('{0} not found.' -f $tool[0]) }
        }
        if (Get-Command Checkpoint-Computer -ErrorAction SilentlyContinue) {
            Add-Wtp20SelfTestLine 'OK' 'Checkpoint-Computer (punkt przywracania) dostępny w tej sesji.' 'Checkpoint-Computer (restore point) available in this session.'
        } else {
            Add-Wtp20SelfTestLine 'WARN' 'Checkpoint-Computer niedostępny w tej sesji; punkt przywracania tworzy Windows PowerShell 5.1.' 'Checkpoint-Computer is not available in this session; Windows PowerShell 5.1 creates the restore point.'
        }
    }
    $summary='OK={0}  WARN={1}  FAIL={2}' -f $state.Ok,$state.Warn,$state.Fail
    $state.Pl.Add($(if ($state.Fail) { 'Autotest: błędów {0} ({1}).' -f $state.Fail,$summary } else { 'Autotest zakończony bez błędów ({0}).' -f $summary }))
    $state.En.Add($(if ($state.Fail) { 'Self-test: {0} failed ({1}).' -f $state.Fail,$summary } else { 'Self-test passed ({0}).' -f $summary }))
    # 7. The report file, both languages, for a bug report.
    try {
        $file=Join-Path (Get-Wtp20SelfTestFolder) ('WinTunePro-SELFTEST-'+$Mode+'-'+(Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')+'.txt')
        $report=New-Object Collections.Generic.List[string]
        $report.Add('WinTunePro - SELF-TEST')
        $report.Add('================================================')
        $report.Add('Data / Date      : '+(Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))
        $report.Add('Tryb / Mode      : '+$Mode)
        $report.Add('Wynik / Summary  : '+$summary)
        $report.Add('WinTunePro       : '+(Get-Wtp20ReleaseVersion -Label))
        $report.Add('PowerShell       : '+$PSVersionTable.PSVersion.ToString()+' / '+[string]$PSVersionTable.PSEdition)
        $report.Add('')
        $report.Add('Jeśli są wpisy [BŁĄD], wyślij cały plik autorowi. Test niczego w systemie nie zmienia.')
        $report.Add('If there are [FAIL] entries, send the whole file to the author. The test changes nothing in the system.')
        $report.Add('')
        foreach ($line in $state.Pl) { $report.Add($line) }
        $report.Add('')
        foreach ($line in $state.En) { $report.Add($line) }
        [IO.File]::WriteAllLines($file,$report,(New-Object Text.UTF8Encoding($true)))
        $state.Pl.Add('Raport zapisany: '+$file)
        $state.En.Add('Report saved: '+$file)
    } catch {
        $state.Pl.Add('Raportu nie zapisano: '+$_.Exception.Message)
        $state.En.Add('The report was not saved: '+$_.Exception.Message)
    }
    New-Wtp20Suite @($state.Pl) @($state.En)
}
