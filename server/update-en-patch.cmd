@echo off
setlocal
set "PSModulePath=%ProgramFiles%\WindowsPowerShell\Modules;%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\update-en-patch.ps1" %*
set "result=%errorlevel%"
if not "%result%"=="0" pause
exit /b %result%
