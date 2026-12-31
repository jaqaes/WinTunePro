@echo off
setlocal
rem AUDIT: Z-02 Z-06 Z-08 - a 32-bit caller on 64-bit Windows reaches the native PowerShell through Sysnative.
if not defined SystemRoot set "SystemRoot=%windir%"
set "wtp_ps=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if defined PROCESSOR_ARCHITEW6432 if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "wtp_ps=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
echo Test silnika. Nie zmienia ustawien Windows.
set "PSModulePath="
"%wtp_ps%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0v20\Test-Engine.ps1"
set "win_tune_test_exit=%errorlevel%"
echo.
if "%win_tune_test_exit%"=="0" (
    echo Test zaliczony.
) else (
    echo Test niezaliczony.
    echo A managed Group Policy can block PowerShell even in this launcher.
)
if /i not "%~1"=="quiet" pause
exit /b %win_tune_test_exit%
