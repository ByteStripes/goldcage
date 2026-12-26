@echo off
setlocal
if not exist "%~dp0windows\goldcage.ps1" (
    echo Extract the entire GoldCage ZIP before starting.
    pause
    exit /b 1
)
"%~dp0windows\start.bat"
