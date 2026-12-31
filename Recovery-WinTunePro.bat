@echo off
setlocal
rem AUDIT: RC4-04 - emergency recovery without the main window: the History list in a console, undo of
rem one open change at a time and a recovery plan saved to the Desktop. Same native PowerShell as Start.
if not defined SystemRoot set "SystemRoot=%windir%"
set "wtp_ps=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if defined PROCESSOR_ARCHITEW6432 if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "wtp_ps=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
set "PSModulePath="
"%wtp_ps%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0v20\Recovery.ps1" %*
set "wtp_exit=%errorlevel%"
if not "%wtp_exit%"=="0" (
    echo WinTunePro recovery could not start. Use System Restore: rstrui.exe
    echo If a managed Group Policy blocks PowerShell, this launcher cannot override it.
    pause
)
exit /b %wtp_exit%
