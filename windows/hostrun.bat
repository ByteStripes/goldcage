@echo off
rem 双击一键开启或修复 Windows 宿主机 SSH 互通（hostrun：自动启用 OpenSSH Server、授权容器公钥、同步 Skill 与自检）
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0goldcage.ps1" -Action hostrun
if errorlevel 1 pause
