@echo off
rem 双击修改用户数据目录，改完会自动重启 GoldCage
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0goldcage.ps1" -Action config
if errorlevel 1 pause
