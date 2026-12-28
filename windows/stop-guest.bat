@echo off
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0goldcage.ps1" -Action start -Desktop stopGuest
set "rc=%ERRORLEVEL%"
if not "%rc%"=="0" pause
exit /b %rc%
