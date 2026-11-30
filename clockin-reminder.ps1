#Requires -Version 5.1
<#
    打卡提醒助手 —— Windows 桌面右下角到点弹窗
    常驻进程 + WPF 无边框置顶卡片：可拖动、没有关闭按钮，点「已打卡」后隐藏。
    没打卡就一直挂着提醒；下一个点到了还没打，前一个记为缺卡。
    用法：
        clockin-reminder.ps1                  常驻运行（由 launch.vbs / 开机自启调用）
        clockin-reminder.ps1 -ShowNow         立刻弹一次预览（已在运行就通知它弹）
        clockin-reminder.ps1 -SelfTest        只校验配置并打印未来安排，不弹窗
        clockin-reminder.ps1 -Status / -Stop  查看状态 / 结束常驻进程
#>
[CmdletBinding()]
param(
    [switch]$ShowNow,
    [switch]$SelfTest,
    [switch]$Stop,
    [switch]$Status
)

$ErrorActionPreference = 'Stop'

$AppDir = $PSScriptRoot
if (-not $AppDir) { $AppDir = Split-Path -Parent $MyInvocation.MyCommand.Definition }
$ConfigFile = Join-Path $AppDir 'schedule.json'
$StateFile  = Join-Path $AppDir 'state.json'
$PidFile    = Join-Path $AppDir 'clockin.pid'
$PokeFile   = Join-Path $AppDir 'poke.flag'
$DayNames   = '周日','周一','周二','周三','周四','周五','周六'
$MutexName  = 'Local\QoderClockInReminder'

# ------------------------------------------------------------ 配置与时间轴

function Read-Schedule {
    if (-not (Test-Path -LiteralPath $ConfigFile)) { throw "找不到配置文件：$ConfigFile" }
    $cfg = (Get-Content -LiteralPath $ConfigFile -Raw -Encoding UTF8) | ConvertFrom-Json
    if (-not $cfg.slots -or @($cfg.slots).Count -eq 0) { throw 'schedule.json 的 slots 是空的' }
    foreach ($s in @($cfg.slots)) {
        if ($s.time -notmatch '^\d{1,2}:\d{2}$') { throw "schedule.json 里有非法时间：'$($s.time)'" }
        if (@($s.days).Count -eq 0) { throw "schedule.json 里 '$($s.time)' 没有指定 days" }
    }
    if (-not $cfg.catchUpMinutes) { $cfg | Add-Member -NotePropertyName catchUpMinutes -NotePropertyValue 90 -Force }
    if (-not $cfg.snoozeMinutes)  { $cfg | Add-Member -NotePropertyName snoozeMinutes  -NotePropertyValue 10 -Force }
    $cfg
}

function Get-SlotsFor([datetime]$date, $cfg) {
    $dow = [int]$date.DayOfWeek
    $out = New-Object System.Collections.ArrayList
    foreach ($s in @($cfg.slots)) {
        if (@($s.days) -notcontains $dow) { continue }
        $at = $date.Date.Add([TimeSpan]::Parse($s.time))
        [void]$out.Add([pscustomobject]@{
            At    = $at
            Key   = ('{0:yyyy-MM-dd HH:mm}' -f $at)
            Time  = ('{0:HH:mm}' -f $at)
            Label = [string]$s.label
        })
    }
    @($out | Sort-Object At)
}

function Get-Upcoming([datetime]$from, $cfg, [int]$count) {
    $res = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt 8 -and @($res).Count -lt $count; $i++) {
        foreach ($sl in (Get-SlotsFor $from.Date.AddDays($i) $cfg)) {
            if ($sl.At -gt $from) { [void]$res.Add($sl) }
        }
    }
    @($res | Select-Object -First $count)
}

function Slot-FromKey([string]$key, $entry) {
    $at = [datetime]::ParseExact($key, 'yyyy-MM-dd HH:mm', $null)
    [pscustomobject]@{
        At    = $at
        Key   = $key
        Time  = ('{0:HH:mm}' -f $at)
        Label = if ($entry) { [string]$entry.Label } else { '' }
    }
}

function Format-After([TimeSpan]$span) {
    if ($span.TotalSeconds -lt 60) { return '不到 1 分钟' }
    if ($span.TotalHours -lt 1) { return ('{0} 分 {1} 秒' -f [int]$span.Minutes, [int]$span.Seconds) }
    '{0} 小时 {1} 分' -f [int][Math]::Floor($span.TotalHours), [int]$span.Minutes
}

# ------------------------------------------------------------ 打卡状态（跨重启保留）

function Read-SlotStates {
    $h = @{}
    if (-not (Test-Path -LiteralPath $StateFile)) { return $h }
    try {
        $raw = Get-Content -LiteralPath $StateFile -Raw -Encoding UTF8
        if (-not $raw -or -not $raw.Trim()) { return $h }
        $obj = $raw | ConvertFrom-Json
        if ($obj.slots) {
            foreach ($p in @($obj.slots.PSObject.Properties)) {
                $h[[string]$p.Name] = [pscustomobject]@{
                    Status = [string]$p.Value.status
                    AtText = [string]$p.Value.at
                    Label  = [string]$p.Value.label
                }
            }
        }
    } catch { }
    $h
}

function Write-SlotStates {
    $props = [ordered]@{}
    foreach ($k in @($script:State.Keys | Sort-Object)) {
        $e = $script:State[$k]
        $props[[string]$k] = [pscustomobject]@{ status = $e.Status; at = $e.AtText; label = $e.Label }
    }
    $json = [pscustomobject]@{ slots = [pscustomobject]$props } | ConvertTo-Json -Depth 4
    Set-Content -LiteralPath $StateFile -Value $json -Encoding UTF8
}

function Set-SlotState($slot, [string]$status, [datetime]$when) {
    $atText = ''
    if ($status -eq 'acked') { $atText = '{0:HH:mm:ss}' -f $when }
    $script:State[$slot.Key] = [pscustomobject]@{ Status = $status; AtText = $atText; Label = $slot.Label }
    Write-SlotStates
}

function Prune-SlotStates([datetime]$now, [int]$keepDays) {
    $cut = $now.Date.AddDays(-$keepDays)
    $changed = $false
    foreach ($k in @($script:State.Keys)) {
        try { if ([datetime]::ParseExact($k, 'yyyy-MM-dd HH:mm', $null) -lt $cut) { [void]$script:State.Remove($k); $changed = $true } } catch { }
    }
    if ($changed) { Write-SlotStates }
}

function Get-MissedToday([datetime]$day) {
    $list = New-Object System.Collections.ArrayList
    foreach ($s in @(Get-SlotsFor $day $script:Cfg)) {
        $e = $script:State[$s.Key]
        if ($e -and $e.Status -eq 'missed') { [void]$list.Add($s) }
    }
    @($list)
}

# 上一个点还没打，新的点已经到了 -> 前一个记缺卡
function Resolve-PendingBefore([datetime]$cutoff, [datetime]$now) {
    foreach ($k in @($script:State.Keys)) {
        $e = $script:State[$k]
        if ($e.Status -ne 'pending') { continue }
        $slot = Slot-FromKey $k $e
        if ($slot.At -lt $cutoff) {
            Set-SlotState $slot 'missed' $now
            if ($script:S.Active -and $script:S.Active.Key -eq $k) { $script:S.Active = $null }
        }
    }
}

# 跨过 0 点还没打的，按前一晚收尾记缺卡
function Resolve-StalePending([datetime]$now) {
    Resolve-PendingBefore $now.Date $now
}

function Get-PendingSlot([datetime]$now) {
    $best = $null
    foreach ($k in @($script:State.Keys)) {
        if ($script:State[$k].Status -ne 'pending') { continue }
        $slot = Slot-FromKey $k $script:State[$k]
        if ($slot.At -gt $now) { continue }
        if (-not $best -or $slot.At -gt $best.At) { $best = $slot }
    }
    $best
}

function Get-TriggerSlot([datetime]$now, $cfg) {
    $back = [TimeSpan]::FromMinutes([double]$cfg.catchUpMinutes)
    $today = @(Get-SlotsFor $now.Date $cfg)
    for ($i = $today.Count - 1; $i -ge 0; $i--) {
        if ($today[$i].At -le $now -and ($now - $today[$i].At) -le $back) { return $today[$i] }
    }
    $nx = @(Get-Upcoming $now $cfg 1)
    if (@($nx).Count) { return $nx[0] }
    $null
}

# ------------------------------------------------------------ 进程管理

function Get-RunningPid {
    if (-not (Test-Path -LiteralPath $PidFile)) { return $null }
    $p = $null
    try { $p = [int](Get-Content -LiteralPath $PidFile -Raw).Trim() } catch { return $null }
    if (Get-Process -Id $p -ErrorAction SilentlyContinue) { return $p }
    Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
    $null
}

function Invoke-Poke {
    $dir = Split-Path -Parent $PokeFile
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    Set-Content -LiteralPath $PokeFile -Value (Get-Date).ToString('o') -Encoding ASCII
}

if ($Status) {
    $running = Get-RunningPid
    if ($running) { "常驻进程：运行中，PID $running" } else { '常驻进程：未运行' }
    "配置文件：$ConfigFile"
    $cfg = Read-Schedule
    $now = Get-Date
    $states = Read-SlotStates
    "常驻时钟：alwaysVisible = $([bool]$cfg.alwaysVisible)    补弹窗口：$($cfg.catchUpMinutes) 分钟"
    '今天的打卡情况：'
    foreach ($s in @(Get-SlotsFor $now.Date $cfg)) {
        $e = $states[$s.Key]
        $txt = switch ($e.Status) {
            'acked'   { "已打卡 $($e.AtText)" }
            'pending' { '提醒中，还没打卡' }
            'missed'  { '缺卡' }
            'skipped' { '已跳过' }
            default   { if ($s.At -gt $now) { "还有 " + (Format-After ($s.At - $now)) } else { '还没到提醒' } }
        }
        "  $($s.Time)  $($s.Label)  →  $txt"
    }
    '接下来三次：'
    foreach ($s in @(Get-Upcoming $now $cfg 3)) { '  {0:yyyy-MM-dd HH:mm}  {1}' -f $s.At, $s.Label }
    return
}

if ($Stop) {
    $running = Get-RunningPid
    if (-not $running) { '打卡助手没有在运行。'; return }
    Stop-Process -Id $running -Force
    Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
    "已停止打卡助手（PID $running）。要取消开机自启请运行 uninstall.ps1。"
    return
}

if ($ShowNow) {
    $running = Get-RunningPid
    if ($running) { Invoke-Poke; "已让运行中的实例（PID $running）立即弹窗。"; return }
}

if ($SelfTest) {
    $cfg = Read-Schedule
    "配置解析正常：$ConfigFile"
    "常驻时钟：alwaysVisible = $([bool]$cfg.alwaysVisible)    补弹窗口：$($cfg.catchUpMinutes) 分钟"
    ''
    '未来 7 天安排：'
    for ($i = 0; $i -lt 7; $i++) {
        $d = (Get-Date).Date.AddDays($i)
        $sl = @(Get-SlotsFor $d $cfg)
        $head = '  {0:yyyy-MM-dd} {1}' -f $d, $DayNames[[int]$d.DayOfWeek]
        if (@($sl).Count -eq 0) { "$head  →  不提醒" }
        else { "$head  →  " + (($sl | ForEach-Object { "$($_.Time) $($_.Label)" }) -join ' / ') }
    }
    ''
    '接下来三次提醒：'
    foreach ($s in @(Get-Upcoming (Get-Date) $cfg 3)) { '  {0:yyyy-MM-dd HH:mm}  {1}' -f $s.At, $s.Label }
    ''
    $nowT = Get-Date
    '当前时间：{0:yyyy-MM-dd HH:mm:ss} {1}' -f $nowT, $DayNames[[int]$nowT.DayOfWeek]
    $trig = Get-TriggerSlot $nowT $cfg
    if ($trig) { '此刻弹窗会显示：{0:yyyy-MM-dd HH:mm}  {1}' -f $trig.At, $trig.Label }
    '自检模式没有创建任何窗口。'
    return
}

# 只有真正要常驻时才抢单实例锁
$script:Mutex = New-Object System.Threading.Mutex($false, $MutexName)
if (-not $script:Mutex.WaitOne(0, $false)) {
    if ($ShowNow) { Invoke-Poke }
    '已经有实例在运行，本次启动退出。'
    return
}

# ------------------------------------------------------------ 界面

Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName WindowsBase

# 宿主是 powershell.exe，可能没有 DPI 声明；抢先声明 Per-Monitor V2，避免高分屏下窗口被系统拉伸发虚。
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ClockInDpi {
    [DllImport("user32.dll")]
    private static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    public static bool TryPerMonitorV2() {
        try { return SetProcessDpiAwarenessContext(new IntPtr(-4)); }
        catch (Exception) { return false; }
    }
}
'@
[void][ClockInDpi]::TryPerMonitorV2()

$Xaml = @'
<Window
    xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
    xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
    Title="打卡提醒"
    WindowStyle="None"
    ResizeMode="NoResize"
    AllowsTransparency="True"
    ShowInTaskbar="False"
    Topmost="True"
    SizeToContent="WidthAndHeight"
    WindowStartupLocation="Manual"
    Background="Transparent"
    UseLayoutRounding="True"
    TextOptions.TextFormattingMode="Display">
  <Border x:Name="Card" Width="340" CornerRadius="16" Padding="20,15,20,17" Margin="14"
          BorderThickness="1.6" BorderBrush="#FFFFB454">
    <Border.Background>
      <LinearGradientBrush StartPoint="0,0" EndPoint="0.9,1">
        <GradientStop Color="#F51E2430" Offset="0"/>
        <GradientStop Color="#F52A3242" Offset="1"/>
      </LinearGradientBrush>
    </Border.Background>
    <Border.Effect>
      <DropShadowEffect Color="#FF000000" BlurRadius="24" ShadowDepth="4" Opacity="0.45"/>
    </Border.Effect>
    <StackPanel>
      <DockPanel LastChildFill="False">
        <Border x:Name="BadgeBox" DockPanel.Dock="Left" Background="#3DFFB454" CornerRadius="9" Padding="9,3">
          <TextBlock x:Name="Badge" Text="该打卡了" FontSize="12" FontWeight="SemiBold" Foreground="#FFFFD79A"/>
        </Border>
        <TextBlock x:Name="DateLine" DockPanel.Dock="Right" FontSize="12" Foreground="#B3DDE5F2" VerticalAlignment="Center"/>
      </DockPanel>
      <TextBlock x:Name="Clock" Text="00:00:00" FontSize="44" FontWeight="Bold" Margin="0,9,0,0"
                 FontFamily="Segoe UI, Microsoft YaHei UI" Foreground="#FFF6F9FF"/>
      <TextBlock x:Name="SlotLine" Text="" FontSize="14" FontWeight="SemiBold" Margin="0,1,0,0"
                 TextWrapping="Wrap" Foreground="#FFFFC978"/>
      <TextBlock x:Name="NextLine" Text="" FontSize="12" Margin="0,4,0,0" TextWrapping="Wrap" Foreground="#A6CBD5E6"/>
      <Border Height="1" Background="#24FFFFFF" Margin="0,12,0,9"/>
      <TextBlock x:Name="TodayLine" Text="" FontSize="12" TextWrapping="Wrap" Foreground="#CCE3EAF6"/>
      <TextBlock x:Name="LegendLine" Text="" FontSize="10.5" Margin="0,5,0,0" TextWrapping="Wrap" Foreground="#73A0AAB8"/>
      <TextBlock x:Name="MissedLine" Text="" FontSize="12" FontWeight="SemiBold" Margin="0,7,0,0"
                 TextWrapping="Wrap" Foreground="#FFFF7B7B"/>
      <Button x:Name="DoneBtn" Content="已打卡" Height="44" Margin="0,13,0,0" FontSize="16" FontWeight="Bold"
              Foreground="#FF101820" BorderThickness="0" Cursor="Hand">
        <Button.Template>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="10" Background="#FF3ECF8E">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#FF5FDDA5"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#FF2EB277"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Button.Template>
      </Button>
      <TextBlock x:Name="HintLine" Text="" FontSize="10.5" Margin="0,9,0,0" TextAlignment="Center"
                 TextWrapping="Wrap" Foreground="#80A9B4C6"/>
    </StackPanel>
  </Border>
</Window>
'@

$script:Window   = [System.Windows.Markup.XamlReader]::Parse($Xaml)
$script:Card     = $script:Window.FindName('Card')
$script:Badge    = $script:Window.FindName('Badge')
$script:BadgeBox = $script:Window.FindName('BadgeBox')
$script:DateLine = $script:Window.FindName('DateLine')
$script:ClockTb  = $script:Window.FindName('Clock')
$script:SlotLine = $script:Window.FindName('SlotLine')
$script:NextLine = $script:Window.FindName('NextLine')
$script:TodayTb  = $script:Window.FindName('TodayLine')
$script:LegendTb = $script:Window.FindName('LegendLine')
$script:MissedTb = $script:Window.FindName('MissedLine')
$script:DoneBtn  = $script:Window.FindName('DoneBtn')
$script:HintLine = $script:Window.FindName('HintLine')

$script:Cfg = Read-Schedule
$script:State = Read-SlotStates
$script:S = @{
    Active      = $null
    Preview     = $false
    Pos         = $null
    SnoozeUntil = $null
    SnoozeKey   = $null
    AllowClose  = $false
    HoldUntil   = $null
    Mode        = ''
    LastPoke    = ''
    ChimeLeft   = 0
    Day         = (Get-Date).Date
    TopmostTick = 0
}

function New-Brush([byte]$a, [byte]$r, [byte]$g, [byte]$b) {
    $br = New-Object System.Windows.Media.SolidColorBrush
    $br.Color = [System.Windows.Media.Color]::FromArgb($a, $r, $g, $b)
    $br
}

function Set-Accent([string]$mode) {
    if ($script:S.Mode -eq $mode) { return }
    $script:S.Mode = $mode
    if ($mode -eq 'danger') {
        $script:Card.BorderBrush = New-Brush 255 255 90 90
        $script:BadgeBox.Background = New-Brush 64 255 90 90
        $script:Badge.Foreground = New-Brush 255 255 168 168
        $script:Badge.Text = '缺卡了'
    } elseif ($mode -eq 'alert') {
        $script:Card.BorderBrush = New-Brush 255 255 180 84
        $script:BadgeBox.Background = New-Brush 61 255 180 84
        $script:Badge.Foreground = New-Brush 255 255 215 154
        $script:Badge.Text = '该打卡了'
    } elseif ($mode -eq 'ok') {
        $script:Card.BorderBrush = New-Brush 255 62 207 142
        $script:BadgeBox.Background = New-Brush 51 62 207 142
        $script:Badge.Foreground = New-Brush 255 150 235 197
        $script:Badge.Text = '已打卡'
    } else {
        $script:Card.BorderBrush = New-Brush 255 74 88 112
        $script:BadgeBox.Background = New-Brush 38 120 140 175
        $script:Badge.Foreground = New-Brush 255 205 215 232
        $script:Badge.Text = '打卡助手'
    }
}

function Get-CardSize {
    # 窗口第一次显示前 ActualWidth/Height 还是 0，得先手动量一次 SizeToContent 想要的尺寸
    $inf = New-Object System.Windows.Size([double]::PositiveInfinity, [double]::PositiveInfinity)
    $script:Window.Measure($inf)
    $d = $script:Window.DesiredSize
    $script:Window.Arrange((New-Object System.Windows.Rect(0, 0, [double]$d.Width, [double]$d.Height)))
    $w = [double]$d.Width
    $h = [double]$d.Height
    if ($w -le 1) { $w = [double]$script:Window.ActualWidth }
    if ($h -le 1) { $h = [double]$script:Window.ActualHeight }
    if ($w -le 1) { $w = 372 }
    if ($h -le 1) { $h = 344 }
    [pscustomobject]@{ W = $w; H = $h }
}

function Place-Window([bool]$useDefault) {
    $wa = [System.Windows.SystemParameters]::WorkArea
    $size = Get-CardSize
    $w = [double]$size.W
    $h = [double]$size.H
    if ($useDefault -or -not $script:S.Pos) {
        $left = [double]$wa.X + [double]$wa.Width - $w - 4
        $top  = [double]$wa.Y + [double]$wa.Height - $h - 4
    } else {
        $left = [double]$script:S.Pos.X
        $top  = [double]$script:S.Pos.Y
    }
    $maxL = [double]$wa.X + [double]$wa.Width - $w - 4
    $maxT = [double]$wa.Y + [double]$wa.Height - $h - 4
    if ($maxL -lt [double]$wa.X + 4) { $maxL = [double]$wa.X + 4 }
    if ($maxT -lt [double]$wa.Y + 4) { $maxT = [double]$wa.Y + 4 }
    $script:Window.Left = [Math]::Max([double]$wa.X + 4, [Math]::Min($left, $maxL))
    $script:Window.Top  = [Math]::Max([double]$wa.Y + 4, [Math]::Min($top,  $maxT))
}

function Update-Display([datetime]$now) {
    $script:ClockTb.Text = '{0:HH:mm:ss}' -f $now
    $script:DateLine.Text = '{0:yyyy-MM-dd} {1}' -f $now, $DayNames[[int]$now.DayOfWeek]

    $marks = New-Object System.Collections.ArrayList
    foreach ($s in @(Get-SlotsFor $now.Date $script:Cfg)) {
        $e = $script:State[$s.Key]
        $suffix = if ($script:S.Active -and $script:S.Active.Key -eq $s.Key) { '▶' }
                  elseif ($e.Status -eq 'acked') {
                      $act = [string]$e.AtText
                      if ($act.Length -ge 5) { '✓' + $act.Substring(0, 5) } else { '✓' }
                  }
                  elseif ($e.Status -eq 'missed') { '✗' }
                  elseif ($e.Status -eq 'skipped') { '×' }
                  elseif ($e.Status -eq 'pending') { '▶' }
                  elseif ($s.At -le $now) { '✗' }
                  else { '' }
        [void]$marks.Add($s.Time + $suffix)
    }
    if (@($marks).Count) {
        $script:TodayTb.Text = '今天  ' + (@($marks) -join '   ')
        $script:LegendTb.Text = '✓已打卡   ▶提醒中   ✗缺卡   ×跳过'
    } else {
        $script:TodayTb.Text = '今天没有打卡安排'
        $script:LegendTb.Text = ''
    }

    $missed = @(Get-MissedToday $now.Date)
    if (@($missed).Count -gt 0) {
        $list = ($missed | ForEach-Object { $_.Time }) -join '、'
        $script:MissedTb.Text = "今天已经缺卡 $(@($missed).Count) 次：$list"
    } else {
        $script:MissedTb.Text = ''
    }

    $slot = $script:S.Active
    if ($slot) {
        if (@($missed).Count -gt 0) { Set-Accent 'danger' } else { Set-Accent 'alert' }
        if ($script:S.Preview) {
            $script:SlotLine.Text = "$($slot.Label) · 计划 $($slot.Time)（预览）"
            $script:NextLine.Text = "真正的提醒会在 $($slot.Time) 弹出；预览不会改动今天的打卡状态。"
        } else {
            $script:SlotLine.Text = "$($slot.Label) · 计划 $($slot.Time)"
            $late = $now - $slot.At
            if ($late.TotalMinutes -lt 1) { $script:NextLine.Text = '就是现在，去打卡。不打卡这个卡片不会关闭。' }
            else { $script:NextLine.Text = "已经过了 $([int]$late.TotalMinutes) 分钟还没打卡，卡片会一直置顶显示。" }
        }
        $script:HintLine.Text = '拖动换位置 · 点「已打卡」隐藏 · 右键可稍后提醒或退出'
        return
    }

    if ($script:S.HoldUntil -and $now -lt $script:S.HoldUntil) {
        Set-Accent 'ok'
        $script:SlotLine.Text = '本时段已打卡'
        $script:NextLine.Text = '到下一个时间点会再提醒你。'
        $script:HintLine.Text = '拖动换位置 · 本窗口没有关闭按钮 · 右键可以退出'
        return
    }

    $script:S.HoldUntil = $null
    Set-Accent 'idle'
    $nx = @(Get-Upcoming $now $script:Cfg 1)
    if (@($nx).Count) {
        $script:SlotLine.Text = "下一个打卡点 $($nx[0].Time) · $($nx[0].Label)"
        $script:NextLine.Text = '还有 ' + (Format-After ($nx[0].At - $now))
    } else {
        $script:SlotLine.Text = '本周后续没有打卡安排'
        $script:NextLine.Text = ''
    }
    $script:HintLine.Text = '拖动换位置 · 本窗口没有关闭按钮 · 右键可以退出'
}

function Show-Alert($slot, [datetime]$now) {
    $script:S.Active = $slot
    $script:S.Preview = $now -lt $slot.At
    if (-not $script:S.Preview) {
        # 只结算比这个点更早的未打卡提醒，别把自己也算成缺卡
        Resolve-PendingBefore $slot.At $now
        Set-SlotState $slot 'pending' $now
    }
    $script:S.SnoozeKey = $null
    $script:S.SnoozeUntil = $null
    $script:S.HoldUntil = $null
    $script:S.Mode = ''
    Set-Accent 'alert'
    if (-not $script:Window.IsVisible) { Place-Window $false }
    $script:Window.Show()
    $script:Window.Activate()
    $script:S.ChimeLeft = 3
    Update-Display $now
}

function Ack-CheckIn([datetime]$now) {
    $slot = $script:S.Active
    $preview = [bool]($slot -and $script:S.Preview)
    if ($slot -and -not $preview) { Set-SlotState $slot 'acked' $now }
    $script:S.Active = $null
    $script:S.Preview = $false
    if ($preview) {
        $script:S.HoldUntil = $null
        if ($script:Cfg.alwaysVisible) { Update-Display $now; return }
        $script:Window.Hide()
        return
    }
    $script:S.HoldUntil = $now.AddSeconds(4)
    $script:S.Mode = ''
    Update-Display $now
    if ($script:Cfg.alwaysVisible) { return }
    $script:Window.Hide()
}

# ------------------------------------------------------------ 交互

$script:Window.Add_MouseLeftButtonDown({
    try { $script:Window.DragMove() } catch { }
    $script:S.Pos = [pscustomobject]@{ X = [double]$script:Window.Left; Y = [double]$script:Window.Top }
})

$script:DoneBtn.Add_Click({ Ack-CheckIn (Get-Date) })

$script:Window.Add_Closing({
    param($sender, $e)
    if ($script:S.AllowClose) { return }
    $e.Cancel = $true
    $script:S.Mode = ''
    Set-Accent 'alert'
    $script:S.HoldUntil = (Get-Date).AddSeconds(7)
    if (-not $script:S.Active) {
        $script:SlotLine.Text = '这个窗口不能被关闭'
        $script:NextLine.Text = '点「已打卡」会把它隐藏，右键可以退出打卡助手。'
    }
})

function New-MenuItem([string]$text, [scriptblock]$action) {
    $mi = New-Object System.Windows.Controls.MenuItem
    $mi.Header = $text
    $mi.Add_Click($action)
    $mi
}

$script:Ctx = New-Object System.Windows.Controls.ContextMenu
$script:Ctx.PlacementTarget = $script:Window
$script:Ctx.HorizontalOffset = 4
$script:Ctx.VerticalOffset = -4
[void]$script:Ctx.Items.Add((New-MenuItem '稍后提醒我（10 分钟）' {
    $slot = $script:S.Active
    if ($slot -and -not $script:S.Preview) {
        $script:S.SnoozeKey = $slot.Key
        $script:S.SnoozeUntil = (Get-Date).AddMinutes([double]$script:Cfg.snoozeMinutes)
    }
    $script:S.Active = $null
    $script:S.Preview = $false
    $script:S.Mode = ''
    Set-Accent 'idle'
    if (-not $script:Cfg.alwaysVisible) { $script:Window.Hide() }
}))
[void]$script:Ctx.Items.Add((New-MenuItem '今天不再提醒' {
    $now = Get-Date
    foreach ($s in @(Get-SlotsFor $now.Date $script:Cfg)) {
        $e = $script:State[$s.Key]
        if ($e.Status -eq 'acked' -or $e.Status -eq 'missed') { continue }
        Set-SlotState $s 'skipped' $now
    }
    $script:S.Active = $null
    $script:S.Preview = $false
    $script:S.SnoozeUntil = $null
    $script:S.SnoozeKey = $null
    $script:S.Mode = ''
    Set-Accent 'idle'
    if (-not $script:Cfg.alwaysVisible) { $script:Window.Hide() }
}))
[void]$script:Ctx.Items.Add((New-Object System.Windows.Controls.Separator))
[void]$script:Ctx.Items.Add((New-MenuItem '退出打卡助手' {
    $script:S.AllowClose = $true
    $script:Window.Close()
}))

$script:Window.Add_MouseRightButtonUp({
    if ($script:Ctx.IsOpen) { return }
    $script:Ctx.IsOpen = $true
})

# ------------------------------------------------------------ 到点检查

$script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromSeconds(1)
$script:Timer.Add_Tick({
    $now = Get-Date

    if ($script:S.ChimeLeft -gt 0) {
        $script:S.ChimeLeft = $script:S.ChimeLeft - 1
        try { [System.Media.SystemSounds]::Exclamation.Play() } catch { }
    }

    # 跨到第二天：前一天没打的按当晚 24:00 收尾记缺卡，卡片收起，第二天不再提
    if ($now.Date -ne $script:S.Day) {
        $script:S.Day = $now.Date
        Resolve-StalePending $now
        Prune-SlotStates $now 7
        if (-not $script:S.Active -and -not $script:Cfg.alwaysVisible) {
            if ($script:Window.IsVisible) { $script:Window.Hide() }
        } elseif ($script:Window.IsVisible) {
            Update-Display $now
        }
    }

    # 其他进程（例如「立即弹一次」）留下的唤醒标记
    if (Test-Path -LiteralPath $PokeFile) {
        try {
            $stamp = (Get-Content -LiteralPath $PokeFile -Raw).Trim()
            if ($stamp -and $stamp -ne $script:S.LastPoke) {
                $script:S.LastPoke = $stamp
                Remove-Item -LiteralPath $PokeFile -Force -ErrorAction SilentlyContinue
                $trig = $script:S.Active
                if (-not $trig) { $trig = Get-PendingSlot $now }
                if (-not $trig) { $trig = Get-TriggerSlot $now $script:Cfg }
                if ($trig) { Show-Alert $trig $now } else { $script:Window.Show() }
            }
        } catch { }
    }

    # 稍后提醒到点
    if ($script:S.SnoozeUntil -and $now -ge $script:S.SnoozeUntil) {
        $k = $script:S.SnoozeKey
        $script:S.SnoozeUntil = $null
        $script:S.SnoozeKey = $null
        if ($k -and $script:State[$k].Status -eq 'pending') {
            Show-Alert (Slot-FromKey $k $script:State[$k]) $now
        }
    }

    $catchUp = [TimeSpan]::FromMinutes([double]$script:Cfg.catchUpMinutes)
    $snoozed = [bool]($script:S.SnoozeUntil -and $now -lt $script:S.SnoozeUntil)
    $due = $null
    foreach ($s in @(Get-SlotsFor $now.Date $script:Cfg)) {
        if ($script:State[$s.Key].Status) { continue }
        if ($now -lt $s.At) { continue }
        if (($now - $s.At) -gt $catchUp) { Set-SlotState $s 'missed' $now; continue }
        if ($snoozed) { continue }
        $due = $s
        break
    }
    if ($due) { Show-Alert $due $now }

    if ($script:Cfg.alwaysVisible -and -not $script:Window.IsVisible) {
        Place-Window $false
        $script:Window.Show()
        $script:S.Mode = ''
    }

    # 没打卡就保持置顶，防止被别的窗口盖住
    if ($script:S.Active -and $script:Window.IsVisible) {
        $script:S.TopmostTick = $script:S.TopmostTick + 1
        if ($script:S.TopmostTick -ge 15) {
            $script:S.TopmostTick = 0
            $script:Window.Topmost = $false
            $script:Window.Topmost = $true
        }
    }

    if ($script:Window.IsVisible) { Update-Display $now }
})

$script:App = New-Object System.Windows.Application
$script:App.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown
$script:Window.Add_Closed({
    if ($script:App) { $script:App.Shutdown() }
})

Set-Content -LiteralPath $PidFile -Value $PID -Encoding ASCII
Remove-Item -LiteralPath $PokeFile -Force -ErrorAction SilentlyContinue

# 启动时先把前一天漏掉的结算掉，再把还没打的提醒恢复出来
$boot = Get-Date
Resolve-StalePending $boot
Prune-SlotStates $boot 7

Place-Window $true
Update-Display $boot
$restore = Get-PendingSlot $boot
if ($ShowNow) {
    $trig = Get-PendingSlot $boot
    if (-not $trig) { $trig = Get-TriggerSlot $boot $script:Cfg }
    if ($trig) { Show-Alert $trig $boot } else { $script:Window.Show() }
} elseif ($restore) {
    Show-Alert $restore $boot
} elseif ($script:Cfg.alwaysVisible) {
    $script:Window.Show()
}

$script:Timer.Start()
[void]$script:App.Run()
$script:Timer.Stop()
Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
[void]$script:Mutex.ReleaseMutex()
[void]$script:Mutex.Dispose()
'打卡助手已退出。'
