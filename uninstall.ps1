#Requires -Version 5.1
<#
    卸载打卡提醒助手：结束常驻进程 + 取消登录自启。
    默认保留 state.json（今天的打卡状态）和 schedule.json；加 -Purge 连整个程序目录一起删掉。
#>
[CmdletBinding()]
param(
    [string]$TargetDir = (Join-Path $env:LOCALAPPDATA 'ClockInReminder'),
    [switch]$Purge
)

$ErrorActionPreference = 'Stop'
$RunKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$RunValue = 'ClockInReminder'

Write-Host ''
Write-Host '=== 打卡提醒助手 · 卸载 ===' -ForegroundColor Cyan

$live = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*clockin-reminder.ps1*' })
foreach ($p in $live) {
    if ($p.ProcessId -eq $PID) { continue }
    Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    Write-Host "  已结束进程 PID $($p.ProcessId)"
}

if (Test-Path -LiteralPath $RunKey) {
    $cur = (Get-ItemProperty -LiteralPath $RunKey -ErrorAction SilentlyContinue).$RunValue
    if ($null -ne $cur) {
        Remove-ItemProperty -LiteralPath $RunKey -Name $RunValue -ErrorAction SilentlyContinue
        Write-Host "  已取消登录自启（删除 $RunKey\$RunValue）"
    } else {
        Write-Host '  登录自启本来就没有注册过'
    }
}

if (-not (Test-Path -LiteralPath $TargetDir)) {
    Write-Host "  程序目录不存在，无需删除：$TargetDir"
    Write-Host ''
    return
}

if ($Purge) {
    $tmp = Join-Path $env:TEMP 'clockin-uninstall.cmd'
    $lines = @(
        '@echo off',
        'ping -n 4 127.0.0.1 >nul',
        'rmdir /s /q "' + $TargetDir + '"',
        'del /q "%~f0"'
    )
    Set-Content -LiteralPath $tmp -Value $lines -Encoding ASCII
    Start-Process -FilePath $tmp -WindowStyle Hidden
    Write-Host "  正在删除整个目录：$TargetDir" -ForegroundColor Yellow
} else {
    $keep = 'state.json', 'schedule.json'
    foreach ($f in @(Get-ChildItem -LiteralPath $TargetDir -File)) {
        if ($keep -contains $f.Name) { continue }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
    }
    Write-Host "  已删除程序文件，保留：$TargetDir\state.json（今天的打卡状态）和 schedule.json（时间表）"
    Write-Host '  想连状态和目录一起清掉：uninstall.ps1 -Purge'
}
Write-Host ''
Write-Host '卸载完成。' -ForegroundColor Green
Write-Host ''
