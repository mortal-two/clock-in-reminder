@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0clockin-reminder.ps1" -SelfTest
echo.
pause
