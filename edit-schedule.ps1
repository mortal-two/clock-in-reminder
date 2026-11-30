#Requires -Version 5.1
<#
    可视化设置打卡提醒的时间和星期。
    保存后会先停掉常驻进程，再通过 launch.vbs 自动重启，立即生效。
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

$AppDir = $PSScriptRoot
if (-not $AppDir) { $AppDir = Split-Path -Parent $MyInvocation.MyCommand.Definition }
$ConfigFile = Join-Path $AppDir 'schedule.json'
$ScriptFile = Join-Path $AppDir 'clockin-reminder.ps1'
$Launcher    = Join-Path $AppDir 'launch.vbs'
$DayChars = '日','一','二','三','四','五','六'
$DayNames = '周日','周一','周二','周三','周四','周五','周六'
$script:Rows = New-Object System.Collections.ArrayList
$script:Changed = $false

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="打卡提醒 · 时间设置" Width="760" Height="620"
        MinWidth="680" MinHeight="500" WindowStartupLocation="CenterScreen"
        Background="#171B24" FontFamily="Microsoft YaHei UI, Segoe UI">
    <Window.Resources>
        <Style TargetType="TextBlock" x:Key="BodyText">
            <Setter Property="Foreground" Value="#C9D0DD"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="TextWrapping" Value="Wrap"/>
        </Style>
        <Style TargetType="TextBox" x:Key="Field">
            <Setter Property="Background" Value="#141924"/>
            <Setter Property="Foreground" Value="#F2F4F8"/>
            <Setter Property="CaretBrush" Value="#F2F4F8"/>
            <Setter Property="BorderBrush" Value="#3B465C"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="8,6"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
                            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsFocused" Value="True">
                                <Setter TargetName="Bd" Property="BorderBrush" Value="#3ECF8E"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="Button" x:Key="FlatButton">
            <Setter Property="Background" Value="#30394A"/>
            <Setter Property="Foreground" Value="#F2F4F8"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Padding" Value="16,9"/>
            <Setter Property="Margin" Value="8,0,0,0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="8"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.84"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.62"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="Button" x:Key="SaveButton" BasedOn="{StaticResource FlatButton}">
            <Setter Property="Background" Value="#3ECF8E"/>
            <Setter Property="Foreground" Value="#0B2A1F"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="Padding" Value="24,9"/>
        </Style>
        <Style TargetType="Button" x:Key="DeleteButton" BasedOn="{StaticResource FlatButton}">
            <Setter Property="Background" Value="#442A34"/>
            <Setter Property="Foreground" Value="#FF9A9A"/>
            <Setter Property="Padding" Value="8,6"/>
            <Setter Property="Margin" Value="4,0,0,0"/>
        </Style>
        <Style TargetType="ToggleButton" x:Key="DayToggle">
            <Setter Property="Width" Value="28"/>
            <Setter Property="Height" Value="28"/>
            <Setter Property="Margin" Value="0,0,4,0"/>
            <Setter Property="Foreground" Value="#DCE2EC"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ToggleButton">
                        <Border x:Name="Bd" Background="#30394A" CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.8"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#3ECF8E"/>
                                <Setter Property="Foreground" Value="#0B2A1F"/>
                                <Setter Property="FontWeight" Value="Bold"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Grid Margin="24">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <StackPanel>
            <TextBlock Text="打卡提醒 · 时间设置" Foreground="#F2F4F8" FontSize="24" FontWeight="Bold"/>
            <TextBlock Text="每一行是一个打卡点；星期可以多选。保存后会自动重启助手，立即生效。"
                       Style="{StaticResource BodyText}" Margin="0,6,0,0"/>
        </StackPanel>

        <Grid Grid.Row="1" Margin="0,18,0,8">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="215"/>
                <ColumnDefinition Width="88"/>
                <ColumnDefinition Width="250"/>
                <ColumnDefinition Width="58"/>
            </Grid.ColumnDefinitions>
            <TextBlock Grid.Column="0" Text="打卡内容" Foreground="#8E9AAF" FontSize="12"/>
            <TextBlock Grid.Column="1" Text="时间" Foreground="#8E9AAF" FontSize="12"/>
            <TextBlock Grid.Column="2" Text="提醒星期（绿色=已选）" Foreground="#8E9AAF" FontSize="12"/>
            <TextBlock Grid.Column="3" Text="操作" Foreground="#8E9AAF" FontSize="12" Margin="4,0,0,0"/>
        </Grid>

        <Border Grid.Row="2" Background="#1D2330" CornerRadius="10" Padding="8">
            <ScrollViewer x:Name="RowsScroll" VerticalScrollBarVisibility="Auto">
                <StackPanel x:Name="RowsPanel"/>
            </ScrollViewer>
        </Border>

        <TextBlock x:Name="Msg" Grid.Row="3" Text="可以增删时间点；点「保存并生效」才写盘。"
                   Style="{StaticResource BodyText}" Foreground="#8E9AAF" Margin="2,10,0,0" MinHeight="22"/>

        <StackPanel Grid.Row="4" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
            <Button x:Name="AddBtn" Content="+ 添加一个时间点" Style="{StaticResource FlatButton}"/>
            <Button x:Name="CancelBtn" Content="取消" Style="{StaticResource FlatButton}"/>
            <Button x:Name="SaveBtn" Content="保存并生效" Style="{StaticResource SaveButton}" IsDefault="True"/>
        </StackPanel>
    </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$Window = [System.Windows.Markup.XamlReader]::Load($reader)
$Panel      = $Window.FindName('RowsPanel')
$Scroll     = $Window.FindName('RowsScroll')
$Msg        = $Window.FindName('Msg')
$AddBtn     = $Window.FindName('AddBtn')
$CancelBtn  = $Window.FindName('CancelBtn')
$SaveBtn    = $Window.FindName('SaveBtn')
$script:Window = $Window
$script:AllowClose = $false

function Show-Message([string]$text, [string]$kind = 'normal') {
    $Msg.Text = $text
    $color = switch ($kind) { 'error' { '#FF7B7B' } 'ok' { '#3ECF8E' } default { '#8E9AAF' } }
    $Msg.Foreground = New-Object System.Windows.Media.SolidColorBrush $color
}

function Add-SettingsRow($slot) {
    $border = New-Object System.Windows.Controls.Border
    $border.Background = New-Object System.Windows.Media.SolidColorBrush '#232B3A'
    $border.CornerRadius = New-Object System.Windows.CornerRadius 8
    $border.Padding = New-Object System.Windows.Thickness 10,7,10,7
    $border.Margin = New-Object System.Windows.Thickness 0,0,0,6

    $grid = New-Object System.Windows.Controls.Grid
    foreach ($w in @(215,88,250,58)) {
        $col = New-Object System.Windows.Controls.ColumnDefinition
        $col.Width = New-Object System.Windows.GridLength $w
        [void]$grid.ColumnDefinitions.Add($col)
    }

    $nameBox = New-Object System.Windows.Controls.TextBox
    $nameBox.Style = $Window.FindResource('Field')
    $nameBox.Margin = New-Object System.Windows.Thickness 0,0,8,0
    [System.Windows.Controls.Grid]::SetColumn($nameBox, 0)
    [void]$grid.Children.Add($nameBox)

    $timeBox = New-Object System.Windows.Controls.TextBox
    $timeBox.Style = $Window.FindResource('Field')
    $timeBox.Margin = New-Object System.Windows.Thickness 0,0,8,0
    $timeBox.MaxLength = 5
    [System.Windows.Controls.Grid]::SetColumn($timeBox, 1)
    [void]$grid.Children.Add($timeBox)

    $dayPanel = New-Object System.Windows.Controls.StackPanel
    $dayPanel.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    $dayPanel.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [System.Windows.Controls.Grid]::SetColumn($dayPanel, 2)
    [void]$grid.Children.Add($dayPanel)

    $days = @($slot.days)
    $dayButtons = @()
    for ($i = 0; $i -lt 7; $i++) {
        $b = New-Object System.Windows.Controls.Primitives.ToggleButton
        $b.Style = $Window.FindResource('DayToggle')
        $b.Content = $DayChars[$i]
        $b.ToolTip = $DayNames[$i]
        $b.IsChecked = $days -contains $i
        [void]$dayPanel.Children.Add($b)
        $dayButtons += $b
    }

    $del = New-Object System.Windows.Controls.Button
    $del.Style = $Window.FindResource('DeleteButton')
    $del.Content = '删除'
    [System.Windows.Controls.Grid]::SetColumn($del, 3)
    [void]$grid.Children.Add($del)

    $border.Child = $grid
    $row = [pscustomobject]@{ Border = $border; NameBox = $nameBox; TimeBox = $timeBox; DayButtons = $dayButtons; DeleteBtn = $del }
    $del.Tag = $row
    [void]$Panel.Children.Add($border)
    [void]$script:Rows.Add($row)

    if ($slot) {
        $nameBox.Text = [string]$slot.label
        $timeBox.Text = [string]$slot.time
    } else {
        $nameBox.Text = '打卡提醒'
        $timeBox.Text = '09:00'
        for ($i = 0; $i -lt 7; $i++) { $dayButtons[$i].IsChecked = ($i -ge 1 -and $i -le 5) }
    }

    $del.Add_Click({
        param($senderButton, $eventArgs)
        $r = $senderButton.Tag
        [void]$script:Rows.Remove($r)
        [void]$script:Panel.Children.Remove($r.Border)
        $script:Changed = $true
        Show-Message '有未保存的修改。'
    })
    foreach ($b in @($nameBox, $timeBox)) {
        $b.Add_TextChanged({ $script:Changed = $true; Show-Message '有未保存的修改。' })
    }
    foreach ($b in $dayButtons) {
        $b.Add_Click({ $script:Changed = $true; Show-Message '有未保存的修改。' })
    }
    $row
}

function Save-Schedule {
    $slots = New-Object System.Collections.ArrayList
    foreach ($row in @($script:Rows)) {
        $label = $row.NameBox.Text.Trim()
        $time = $row.TimeBox.Text.Trim()
        $days = New-Object System.Collections.ArrayList
        for ($i = 0; $i -lt 7; $i++) { if ($row.DayButtons[$i].IsChecked) { [void]$days.Add($i) } }

        if (-not $label) { Show-Message '每个打卡点都要填「打卡内容」。' 'error'; $row.NameBox.Focus(); return }
        if ($time -notmatch '^\d{1,2}:\d{2}$') {
            Show-Message '时间要写成 HH:mm，例如 08:10 或 18:30。' 'error'; $row.TimeBox.Focus(); return
        }
        $hh = [int]$time.Split(':')[0]
        $mm = [int]$time.Split(':')[1]
        if ($hh -gt 23 -or $mm -gt 59) { Show-Message '时间超出范围：小时 00–23，分钟 00–59。' 'error'; $row.TimeBox.Focus(); return }
        if (@($days).Count -eq 0) { Show-Message ('「{0}」还没有选择任何星期。' -f $label) 'error'; return }

        [void]$slots.Add([pscustomobject]@{
            days = @($days)
            time = ('{0:D2}:{1:D2}' -f $hh, $mm)
            label = $label
        })
    }
    if (@($slots).Count -eq 0) { Show-Message '至少保留一个打卡点。' 'error'; return }

    $seen = @{}
    foreach ($s in @($slots)) {
        $key = $s.time + '|' + ((@($s.days) | Sort-Object) -join ',')
        if ($seen.ContainsKey($key)) { Show-Message ('有重复的打卡点：{0} {1}。请删掉重复行或改星期/时间。' -f $s.time, $s.label) 'error'; return }
        $seen[$key] = $true
    }

    $cfg = Get-Content -LiteralPath $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $cfg.slots = @($slots)
    $json = $cfg | ConvertTo-Json -Depth 6
    Set-Content -LiteralPath $ConfigFile -Value $json -Encoding UTF8

    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    & $psExe -NoProfile -ExecutionPolicy Bypass -File $ScriptFile -Stop 2>&1 | Out-Null
    Start-Sleep -Milliseconds 800
    $ws = New-Object -ComObject WScript.Shell
    $wscript = Join-Path $env:SystemRoot 'System32\wscript.exe'
    [void]$ws.Run('"' + $wscript + '" "' + $Launcher + '"', 0, $false)

    $script:Changed = $false
    Show-Message ('已保存 {0} 个打卡点，助手已重启生效。' -f @($slots).Count) 'ok'
}

$AddBtn.Add_Click({
    $r = Add-SettingsRow $null
    $Panel.UpdateLayout()
    $Scroll.ScrollToEnd()
    $r.TimeBox.Focus()
})
$CancelBtn.Add_Click({ $script:AllowClose = $true; $Window.Close() })
$SaveBtn.Add_Click({ Save-Schedule })
$Window.Add_Closing({
    if ($script:Changed -and -not $script:AllowClose) {
        $answer = [System.Windows.MessageBox]::Show('还有未保存的修改，确定关闭吗？', '打卡提醒', 'YesNo', 'Question')
        if ($answer -ne 'Yes') { $_.Cancel = $true }
    }
})
$Window.Add_KeyDown({
    if ($_.Key -eq [System.Windows.Input.Key]::Escape) { $script:AllowClose = $true; $Window.Close() }
})

$cfg = Get-Content -LiteralPath $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
foreach ($s in @($cfg.slots)) { [void](Add-SettingsRow $s) }
if (@($script:Rows).Count -eq 0) { [void](Add-SettingsRow $null) }
$script:Changed = $false
Show-Message '可以增删时间点；点「保存并生效」才写盘。'

[void]$Window.ShowDialog()
