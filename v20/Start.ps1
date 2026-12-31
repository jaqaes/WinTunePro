param(
    [switch]$PowerLab,
    [switch]$SelfTest,
    [ValidateSet('pl-PL','en-US')][string]$Language='pl-PL'
)
$ErrorActionPreference='Stop'
# AUDIT: Z-06 - an organization policy (AppLocker or WDAC) can force Constrained Language mode.
# The window, the integrity check and every change need full .NET access, so say why and stop
# before the first call that would fail with a cryptic error.
if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    if ($Language -eq 'en-US') {
        Write-Host 'WinTunePro cannot run: PowerShell works in Constrained Language mode, set by your organization (AppLocker or WDAC). That mode blocks the window and every system change. Ask the administrator for an exception for the WinTunePro folder, or use a computer without this policy. Nothing was changed.'
    } else {
        Write-Host 'WinTunePro nie może działać: PowerShell pracuje w trybie ograniczonym (Constrained Language), ustawionym przez organizację (AppLocker lub WDAC). Ten tryb blokuje okno i każdą zmianę systemu. Poproś administratora o wyjątek dla folderu WinTunePro albo użyj komputera bez tej zasady. Niczego nie zmieniono.'
    }
    exit 3
}
. (Join-Path $PSScriptRoot 'Verify-Package.ps1')
# AUDIT: Z-01 Z-02 - a 32-bit host on 64-bit Windows sees redirected System32 and registry views,
# and PowerShell 7 lacks the WPF and module behaviour this window was tested with. Both start the
# window again in the native 64-bit Windows PowerShell 5.1, in the same console.
$wrongHost=($PSVersionTable.PSEdition -eq 'Core') -or ([Environment]::Is64BitOperatingSystem -and ![Environment]::Is64BitProcess)
if ($wrongHost -and !$env:WTP20_RELAUNCHED) {
    $native=Get-Wtp20WindowsPowerShellPath
    if ([IO.File]::Exists($native)) {
        $env:WTP20_RELAUNCHED='1'
        $relaunch=@('-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',('"{0}"' -f $PSCommandPath),'-Language',$Language)
        if ($PowerLab) { $relaunch+='-PowerLab' }
        if ($SelfTest) { $relaunch+='-SelfTest' }
        $priorModules=$env:PSModulePath
        try {
            $env:PSModulePath=$null
            $child=Start-Process -FilePath $native -ArgumentList $relaunch -NoNewWindow -Wait -PassThru
        } finally { $env:PSModulePath=$priorModules }
        exit $child.ExitCode
    }
}
Assert-Wtp20Package
$app=Join-Path $PSScriptRoot 'App.ps1'
$arguments=@{PowerLab=$PowerLab;SelfTest=$SelfTest;Language=$Language}
if ($SelfTest) {
    $arguments.TestOutput=Join-Path (Split-Path -Parent $PSScriptRoot) ('evidence\gui-test-'+$Language+'-'+[guid]::NewGuid().ToString('N'))
}
# AUDIT: Z-14 - one window per user: a second start brings the open window forward and ends,
# so two windows never race for the same journals. The self-test may run beside an open window.
$instance=$null
if (!$SelfTest) {
    $created=$false
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $instance=[Threading.Mutex]::new($true,('Local\WinTunePro20.UI.'+$sid),[ref]$created)
    if (!$created) {
        $instance.Dispose()
        $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
        $open=@(Get-Process -Name powershell -ErrorAction SilentlyContinue | Where-Object {
            $_.Id -ne $PID -and $_.SessionId -eq $session -and [string]$_.MainWindowTitle -like 'WinTunePro 20*' } | Select-Object -First 1)
        if ($open.Count) {
            try { Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.Interaction]::AppActivate($open[0].Id) } catch { $null=$_ }
        }
        Write-Host $(if ($Language -eq 'en-US') { 'WinTunePro is already open; its window was brought forward.' } else { 'WinTunePro jest już otwarty; przełączono na jego okno.' })
        exit 0
    }
}
try { & $app @arguments }
finally {
    if ($instance) { try { $instance.ReleaseMutex() } catch { $null=$_ }; $instance.Dispose() }
    # AUDIT: P0-10 Z-13 - the user closed the window during an operation: journals are written atomically,
    # so the process ends now instead of waiting for a worker blocked in an external tool.
    if ($global:WTP20CloseWhileBusy) { [Environment]::Exit(0) }
}
