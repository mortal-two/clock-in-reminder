#Requires -Version 5.1
<#
    安装打卡提醒助手：复制到 %LOCALAPPDATA%\ClockInReminder，注册登录自启，并立刻跑起来。
    不需要管理员权限（自启走 HKCU 的 Run 键）。
#>
[CmdletBinding()]
param(
    [string]$TargetDir = (Join-Path $env:LOCALAPPDATA 'ClockInReminder'),
    [switch]$ForceConfig,
    [switch]$NoAutostart
)

$ErrorActionPreference = 'Stop'

$Source = $PSScriptRoot
if (-not $Source) { $Source = Split-Path -Parent $MyInvocation.MyCommand.Definition }
$Files = @(
    'clockin-reminder.ps1',
    'schedule.json',
    'launch.vbs',
    'edit-schedule.ps1',
    '设置提醒时间.bat',
    'install.ps1',
    'uninstall.ps1',
    '启动打卡助手.bat',
    '立即弹一次.bat',
    '停止打卡助手.bat',
    '自检.bat',
    '卸载打卡助手.bat',
    'README.md'
)
$RunKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$RunValue = 'ClockInReminder'
$Wscript = Join-Path $env:SystemRoot 'System32\wscript.exe'

Write-Host ''
Write-Host '=== 打卡提醒助手 · 安装 ===' -ForegroundColor Cyan

# 1. 先停掉正在运行的实例，避免文件占用和双进程
$old = Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*clockin-reminder.ps1*' }
foreach ($p in @($old)) {
    if ($p.ProcessId -eq $PID) { continue }
    Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    Write-Host "  已停止旧实例 PID $($p.ProcessId)"
}

# 2. 复制文件（默认保留你已经改过的 schedule.json）
if (-not (Test-Path -LiteralPath $TargetDir)) { [void](New-Item -ItemType Directory -Path $TargetDir -Force) }
$kept = @()
foreach ($f in $Files) {
    $from = Join-Path $Source $f
    if (-not (Test-Path -LiteralPath $from)) { continue }
    $to = Join-Path $TargetDir $f
    if ($f -eq 'schedule.json' -and (Test-Path -LiteralPath $to) -and -not $ForceConfig) {
        $kept += $f
        continue
    }
    Copy-Item -LiteralPath $from -Destination $to -Force
}
Write-Host "  程序目录：$TargetDir"
if (@($kept).Count) { Write-Host '  已保留你原来的 schedule.json（想恢复默认时间表就加 -ForceConfig）' -ForegroundColor DarkGray }

$Script = Join-Path $TargetDir 'clockin-reminder.ps1'
$Launcher = Join-Path $TargetDir 'launch.vbs'

# 3. 登录自启
if ($NoAutostart) {
    Remove-ItemProperty -Path $RunKey -Name $RunValue -ErrorAction SilentlyContinue
    Write-Host '  自启：按你的要求没有注册（-NoAutostart）'
} else {
    New-ItemProperty -Path $RunKey -Name $RunValue -Value "`"$Wscript`" `"$Launcher`"" -PropertyType String -Force | Out-Null
    Write-Host "  自启：已写入 $RunKey\$RunValue"
}

# 4. 时间表校验
$self = & (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') `
    -NoProfile -ExecutionPolicy Bypass -File $Script -SelfTest 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) { throw "schedule.json 校验失败：`n$self" }
Write-Host '  时间表：' -NoNewline
Write-Host '校验通过' -ForegroundColor Green
foreach ($line in ($self -split "`r?`n")) {
    if ($line -match '^\s+\d{4}-\d{2}-\d{2}') { Write-Host "    $($line.Trim())" -ForegroundColor DarkGray }
}

# 5. 立即启动
$shell = New-Object -ComObject WScript.Shell
[void]$shell.Run("`"$Wscript`" `"$Launcher`"", 0, $false)
Start-Sleep -Seconds 3
$live = Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*clockin-reminder.ps1*' }
if (@($live).Count) {
    Write-Host "  运行状态：已启动（PID $((@($live)[0]).ProcessId)）" -ForegroundColor Green
} else {
    Write-Host '  运行状态：没能启动，请把上面的报错发给我' -ForegroundColor Yellow
}

Write-Host ''
Write-Host '装好了。到点会在屏幕右下角弹出提醒卡片。' -ForegroundColor Cyan
Write-Host '改时间：双击程序目录里的「设置提醒时间.bat」，可视化增删、保存后自动重启生效。' -ForegroundColor Cyan
Write-Host "  程序目录：$TargetDir"
Write-Host '想卸载：在程序目录双击「卸载打卡助手.bat」，或运行 uninstall.ps1 -Purge'
Write-Host ''
