@echo off
rem 双击或在 Windows Terminal / PowerShell 中运行：直接在本机原生终端启动容器内的官方 Claude Code CLI（无需打开网页远程桌面）
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0goldcage.ps1" -Action claude %*
if errorlevel 1 pause
