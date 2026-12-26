@echo off
setlocal
where.exe pwsh.exe >nul 2>&1
if errorlevel 1 (
    echo PowerShell 7.4 or later is required for upgrades.
    echo Install with: winget install --id Microsoft.PowerShell --exact
    pause
    exit /b 1
)
pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\Upgrade-GoldCage.ps1"
set "rc=%ERRORLEVEL%"
pause
exit /b %rc%
