@echo off
chcp 65001 >nul
rem 双击启动 GoldCage 可视化多环境启动器，并在桌面与开始菜单安装独立窗口应用「GoldCage」
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\launcher\server.ps1" %*
if errorlevel 1 pause
