' Launches the clock-in reminder with no console window.
' Optional first argument: ShowNow  -> pop the card immediately.
Option Explicit
Dim fso, sh, appDir, psExe, cmd
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
appDir = fso.GetParentFolderName(WScript.ScriptFullName)
psExe = sh.ExpandEnvironmentStrings("%SystemRoot%") & "\System32\WindowsPowerShell\v1.0\powershell.exe"
cmd = """" & psExe & """ -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & appDir & "\clockin-reminder.ps1"""
If WScript.Arguments.Count > 0 Then
    If LCase(WScript.Arguments(0)) = "shownow" Then cmd = cmd & " -ShowNow"
End If
sh.Run cmd, 0, False
