@echo off
chcp 65001 >nul
rem 隐私自检，并显示真机信息方便对比
cd /d "%~dp0.."
echo ############ 容器内看到的信息 ############
docker compose exec -u root desktop /usr/local/bin/box-check
echo.
echo ############ 真机信息（仅显示在你屏幕上，用于对比） ############
powershell -NoProfile -Command "Get-CimInstance Win32_BIOS | Format-List SerialNumber; Get-CimInstance Win32_ComputerSystemProduct | Format-List Name,UUID; Get-NetAdapter | Format-Table Name,MacAddress -AutoSize"
pause
