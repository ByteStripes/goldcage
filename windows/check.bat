@echo off
chcp 65001 >nul
rem 隐私与网络防漏自检（支持多实例选择），并显示真机信息方便对比
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0goldcage.ps1" -Action check %*
echo.
echo ############ 真机信息（仅显示在你屏幕上，用于对比） ############
powershell -NoProfile -Command "Get-CimInstance Win32_BIOS | Format-List SerialNumber; Get-CimInstance Win32_ComputerSystemProduct | Format-List Name,UUID; Get-NetAdapter | Format-Table Name,MacAddress -AutoSize"
pause
