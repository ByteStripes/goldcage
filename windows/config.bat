@echo off
rem 双击修改用户数据目录与宿主机共享目录 / hostrun 互通开关，改完会自动重启 GoldCage
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0goldcage.ps1" -Action config
if errorlevel 1 pause
