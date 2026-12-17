@echo off
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0setup_app_startup.ps1"
pause
