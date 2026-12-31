# AUDIT: F-04 - health report for a GitHub issue. One ZIP on the Desktop, built only from local
# readings; nothing is sent. The user name, computer name, SIDs, serial numbers, MAC and IP
# addresses are removed before the files are shown for review, and the saved ZIP contains exactly
# the reviewed text.

function Get-Wtp20HealthScrubRules {
    $rules=New-Object System.Collections.Generic.List[object]
    # AUDIT: A09
    $rules.Add([pscustomobject]@{Pattern='(?i)([\\/]+(?:Users|Documents and Settings)[\\/]+)[^\\/"\r\n]+';Value='$1%USERNAME%'})
    $rules.Add([pscustomobject]@{Pattern='(?i)S-1-12-1(?:-\d+)+';Value='%SID%'})
    $names=@()
    foreach ($candidate in @($env:USERNAME,[Environment]::UserName,(Split-Path -Leaf ([Environment]::GetFolderPath('UserProfile'))))) {
        if ($candidate -and $candidate.Length -ge 2 -and $candidate -notin $names) { $names+=$candidate }
    }
    foreach ($name in @($names | Sort-Object Length -Descending)) {
        $rules.Add([pscustomobject]@{Pattern=('(?i)(?<![\w])'+[regex]::Escape($name)+'(?![\w])');Value='%USERNAME%'})
    }
    $computers=@($env:COMPUTERNAME,[Environment]::MachineName) | Where-Object { $_ } | Select-Object -Unique
    foreach ($name in $computers) {
        $rules.Add([pscustomobject]@{Pattern=('(?i)(?<![\w-])'+[regex]::Escape($name)+'(?![\w-])');Value='%COMPUTERNAME%'})
    }
    $rules.Add([pscustomobject]@{Pattern='S-1-5-21(-\d+){3,4}';Value='S-1-5-21-%SID%'})
    $rules.Add([pscustomobject]@{Pattern='(?i)\b([0-9a-f]{2}[:-]){5}[0-9a-f]{2}\b';Value='%MAC%'})
    $rules.Add([pscustomobject]@{Pattern='(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])';Value='%IP%'})
    # IPv6: eight groups, or a compressed form with "::" that starts with a hex group (so times such
    # as 12:34:56 and .NET calls such as [IO.File]::Open stay readable).
    $rules.Add([pscustomobject]@{Pattern='(?i)(?<![\w:])(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4}(?![\w:])';Value='%IP%'})
    $rules.Add([pscustomobject]@{Pattern='(?i)(?<![\w:.])[0-9a-f]{1,4}(?::[0-9a-f]{1,4})*::(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4})*)?(?:%\w+)?(?![\w:])';Value='%IP%'})
    # AUDIT: N5 - also the JSON form "SerialNumber": "..." (a quoted key and a quoted value).
    $rules.Add([pscustomobject]@{Pattern='(?i)("(?:serial(?:number)?|sn|uuid|identifyingnumber)"\s*:\s*)"[^"]*"';Value='$1"%SERIAL%"'})
    $rules.Add([pscustomobject]@{Pattern='(?i)\b(serial(?:number)?|sn|uuid|identifyingnumber)\b(\s*[:=]\s*)\S+';Value='$1$2%SERIAL%'})
    return $rules.ToArray()
}

function Protect-Wtp20HealthText {
    param([AllowEmptyString()][string]$Text,$Rules=(Get-Wtp20HealthScrubRules))
    $value=[string]$Text
    foreach ($rule in @($Rules)) { $value=[regex]::Replace($value,$rule.Pattern,$rule.Value) }
    return $value
}

function Get-Wtp20HealthWindows {
    $key=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $build=if ($key) { [string]$key.CurrentBuild } else { [string][Environment]::OSVersion.Version.Build }
    $ubr=if ($key -and $key.PSObject.Properties['UBR']) { [string]$key.UBR } else { '' }
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $groups=@($identity.Groups | ForEach-Object { $_.Value })
        $principal=New-Object Security.Principal.WindowsPrincipal($identity)
        $elevated=$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } finally { $identity.Dispose() }
    $product=if ($key) { [string]$key.ProductName } else { '' }
    # Windows 11 keeps "Windows 10" in ProductName; build 22000 and later is Windows 11.
    $buildNumber=0
    $name=if ([int]::TryParse($build,[ref]$buildNumber) -and $buildNumber -ge 22000) { $product -replace 'Windows 10','Windows 11' } else { $product }
    [ordered]@{
        Name=$name
        ProductName=$product
        DisplayVersion=$(if ($key -and $key.PSObject.Properties['DisplayVersion']) { [string]$key.DisplayVersion } else { '' })
        Edition=$(if ($key) { [string]$key.EditionID } else { '' })
        Build=$(if ($ubr) { $build+'.'+$ubr } else { $build })
        UiLanguage=[Globalization.CultureInfo]::CurrentUICulture.Name
        Account=$(if ($groups -contains 'S-1-5-32-544') { 'administrator' } else { 'standard' })
        Elevated=[bool]$elevated
        PowerShell=[string]$PSVersionTable.PSVersion
        Is64BitProcess=[Environment]::Is64BitProcess
    }
}

function Get-Wtp20HealthTransactions {
    param([int]$Count=3)
    $rows=@()
    try { $rows=@(Get-Wtp20TechnicalHistory -ReportOnly) } catch { $rows=@() }
    @($rows | Sort-Object { [string]$_.Timestamp } -Descending | Select-Object -First $Count | ForEach-Object {
        [ordered]@{Kind=[string]$_.Kind;Id=[string]$_.Id;Timestamp=[string]$_.Timestamp;State=[string]$_.State;Action=[string]$_.Action
            Items=@($_.Items | ForEach-Object { [ordered]@{Id=[string]$_.Id;State=[string]$_.State} })}
    })
}

function Get-Wtp20HealthErrors {
    param([int]$Sessions=3,[int]$Lines=40)
    $out=New-Object System.Collections.Generic.List[string]
    foreach ($kind in @('repair','tune','profiles')) {
        try { $dir=Get-Wtp20StatePath $kind } catch { continue }
        if (![IO.Directory]::Exists($dir)) { continue }
        foreach ($file in @(Get-ChildItem -LiteralPath $dir -File -Filter '*.json' | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 20)) {
            try { $entry=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
            if (!(Test-Wtp20ReportOwner $file.FullName $entry)) { continue }
            if ([string]$entry.State -notin @('failed','recovery-required','timed-out','outcome-unknown','start-failed','partial')) { continue }
            $detail=if ($entry.PSObject.Properties['Output']) { [string]$entry.Output } elseif ($entry.PSObject.Properties['Error']) { [string]$entry.Error } else { '' }
            if ($detail.Length -gt 2000) { $detail=$detail.Substring($detail.Length-2000) }
            $out.Add('== v20 '+$kind+' '+[string]$entry.Timestamp+' '+[string]$entry.State+' '+[string]$entry.Action)
            if ($detail) { $out.Add($detail) }
        }
    }
    if (!$out.Count) { $out.Add('No recorded errors.') }
    return $out.ToArray()
}

function New-Wtp20HealthReportReview {
    # The files exactly as they will be written. Nothing is saved yet.
    param([ValidateSet('pl','en')][string]$Language='pl',[switch]$IncludeErrors)
    $rules=Get-Wtp20HealthScrubRules
    $hardware=$null
    try {
        $hw=Get-Wtp20Hardware
        $hardware=[ordered]@{IsLaptop=$hw.IsLaptop;Battery=$hw.Battery;MemoryGb=$hw.MemoryGb;DiscreteGpu=$hw.DiscreteGpu
            Gpus=@($hw.Gpus | ForEach-Object { [ordered]@{Name=$_.Name;Vendor=$_.Vendor;VramMb=$_.VramMb;Discrete=$_.Discrete;DriverVersion=$_.DriverVersion} })}
    } catch { $hardware=[ordered]@{Error=$_.Exception.Message} }
    try { $cpu=[string](Get-CimInstance Win32_Processor -OperationTimeoutSec 5 -ErrorAction Stop | Select-Object -First 1).Name } catch { $cpu='' }
    if ($hardware -and !$hardware.Contains('Error')) { $hardware['Cpu']=$cpu.Trim() }
    $system=[ordered]@{Schema='wtp20.health-report/1';Created=[DateTimeOffset]::UtcNow.ToString('o');WinTunePro=(Get-Wtp20ReleaseVersion)
        Windows=(Get-Wtp20HealthWindows);DomainMember=$(try { [bool](Test-Wtp20DomainMember) } catch { $null })}
    $files=[ordered]@{
        'system.json'=($system | ConvertTo-Json -Depth 6)
        'hardware.json'=($hardware | ConvertTo-Json -Depth 6)
        'transactions.json'=(ConvertTo-Json -InputObject @(Get-Wtp20HealthTransactions) -Depth 6)
        'README.txt'=$(if ($Language -eq 'pl') {
            "Raport WinTunePro do zgłoszenia błędu.`r`nNazwa użytkownika i komputera, identyfikatory SID, numery seryjne oraz adresy MAC i IP zostały zastąpione znacznikami %...%.`r`nPrzejrzyj pliki przed dołączeniem do zgłoszenia: https://github.com/jaqaes/WinTunePro/issues"
        } else {
            "WinTunePro report for a bug report.`r`nThe user and computer names, SIDs, serial numbers and MAC and IP addresses were replaced with %...% markers.`r`nReview the files before attaching them: https://github.com/jaqaes/WinTunePro/issues"
        })
    }
    if ($IncludeErrors) { $files['errors.txt']=(Get-Wtp20HealthErrors) -join [Environment]::NewLine }
    $clean=[ordered]@{}
    $total=0
    foreach ($name in $files.Keys) {
        $text=Protect-Wtp20HealthText -Text ([string]$files[$name]) -Rules $rules
        $bytes=[Text.Encoding]::UTF8.GetByteCount($text)
        if ($bytes -gt 600KB) { $text=$text.Substring($text.Length-200000); $bytes=[Text.Encoding]::UTF8.GetByteCount($text) }
        $clean[$name]=$text
        $total+=$bytes
    }
    $list=@($clean.Keys | ForEach-Object { '{0} ({1:N1} KB)' -f $_,([Text.Encoding]::UTF8.GetByteCount($clean[$_])/1KB) })
    $view=New-Wtp20Suite (@('Raport zawiera pliki:')+$list+@('Nic nie zostało zapisane ani wysłane.')) (@('The report contains:')+$list+@('Nothing was saved or sent.'))
    $view | Add-Member -NotePropertyName HealthReport -NotePropertyValue ([pscustomobject]@{Files=$clean;Bytes=$total})
    $view
}

function Save-Wtp20HealthReport {
    param([Parameter(Mandatory=$true)]$Review,[string]$Folder=([Environment]::GetFolderPath('Desktop')))
    if (!$Review -or !$Review.Files) { throw 'health_report_missing' }
    Add-Type -AssemblyName System.IO.Compression
    $name='WinTunePro-raport-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'.zip'
    $path=Join-Path $Folder $name
    $stream=[IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try {
        $zip=New-Object IO.Compression.ZipArchive($stream,[IO.Compression.ZipArchiveMode]::Create,$false)
        try {
            $files=$Review.Files
            $names=if ($files -is [Collections.IDictionary]) { @($files.Keys) } else { @($files.PSObject.Properties.Name) }
            foreach ($entryName in $names) {
                if ($entryName -notmatch '^[A-Za-z0-9._-]+$') { throw 'health_report_name_invalid' }
                $text=if ($files -is [Collections.IDictionary]) { [string]$files[$entryName] } else { [string]$files.$entryName }
                $entry=$zip.CreateEntry($entryName,[IO.Compression.CompressionLevel]::Optimal)
                $writer=New-Object IO.StreamWriter($entry.Open(),(New-Object Text.UTF8Encoding($true)))
                try { $writer.Write($text) } finally { $writer.Dispose() }
            }
        } finally { $zip.Dispose() }
    } finally { $stream.Dispose() }
    if (([IO.FileInfo]$path).Length -ge 2MB) { [IO.File]::Delete($path); throw 'health_report_too_large' }
    $view=New-Wtp20Suite @("Zapisano raport: $path",'Dołącz ten plik do zgłoszenia na GitHubie. Nic nie zostało wysłane.') @("Saved report: $path",'Attach this file to the GitHub issue. Nothing was sent.')
    $view | Add-Member -NotePropertyName Path -NotePropertyValue $path -PassThru
}
