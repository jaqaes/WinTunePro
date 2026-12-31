@echo off
setlocal
rem AUDIT: Z-02 Z-06 Z-08 - a 32-bit caller on 64-bit Windows reaches the native PowerShell through Sysnative.
if not defined SystemRoot set "SystemRoot=%windir%"
set "wtp_ps=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if defined PROCESSOR_ARCHITEW6432 if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "wtp_ps=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
set "wtp_start_mode="
set "wtp_selftest="
if /i "%~1"=="verify" (set "wtp_start_mode=-SelfTest" & set "wtp_selftest=1")
if /i "%~1"=="verify-en" (set "wtp_start_mode=-SelfTest -Language en-US" & set "wtp_selftest=1")
if /i "%~1"=="lab" set "wtp_start_mode=-PowerLab"
set "PSModulePath="
"%wtp_ps%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0v20\Start.ps1" %wtp_start_mode%
set "wtp_exit=%errorlevel%"
if not "%wtp_exit%"=="0" (
    echo WinTunePro could not start. See the error above and TESTING.txt.
    echo If a managed Group Policy blocks PowerShell, this launcher cannot override it.
    if not defined wtp_selftest pause
)
exit /b %wtp_exit%
