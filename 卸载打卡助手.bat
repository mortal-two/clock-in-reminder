@echo off
echo This keeps your check-in log and schedule. Add -Purge to delete everything.
pause
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
echo.
pause
