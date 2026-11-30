@echo off
rem Pop the reminder card right now (starts the resident process if it is not running).
wscript.exe //nologo "%~dp0launch.vbs" ShowNow
exit /b
