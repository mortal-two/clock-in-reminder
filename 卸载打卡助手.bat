@echo off
echo This keeps your state.json and schedule.json. Add -Purge to delete everything.
pause
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
echo.
pause
