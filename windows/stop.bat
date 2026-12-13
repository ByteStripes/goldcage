@echo off
chcp 65001 >nul
cd /d "%~dp0.."
docker compose stop
echo GoldCage 已停止（登录状态和设置会保留）。
timeout /t 3 >nul
