#requires -Version 5.1
<#
    Fix-Autostart.ps1
    ------------------------------------------------------------------
    把「开机自启」计划任务重新指向当前这份程序。

    什么时候需要它：把 dell-power-mode 整个目录移动或复制到别处之后。
    计划任务里存的是绝对路径，目录一动任务就指向旧位置，登录时静默失败，
    托盘不会出现。这个脚本会把任务重建到「本脚本所在目录的上一级」，
    所以无论程序被搬到哪里，双击它都能修好。

    用法：
      · 双击上一级目录里的「修复开机自启.cmd」（会自动请求 UAC）
      · 或管理员 PowerShell：powershell -ExecutionPolicy Bypass -File .\tools\Fix-Autostart.ps1
#>
[CmdletBinding()]
param(
    [switch]$NoStart
)

$ErrorActionPreference = 'Continue'

$projectRoot = Split-Path -Parent $PSScriptRoot
$scriptPath = Join-Path $projectRoot 'DellOptimizerPowerMode.ps1'
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$taskName = 'Dell Power Mode Tray'
$dataDir = Join-Path $env:LOCALAPPDATA 'DellPowerMode'
$logPath = Join-Path ([IO.Path]::GetTempPath()) 'dpm-fix.log'

# ----------------------------------------------------------------------
#  日志
# ----------------------------------------------------------------------
$logLines = New-Object System.Collections.Generic.List[string]
function Add-Log([string]$Message) {
    $logLines.Add($Message)
}

function Save-Log {
    try {
        $logLines -join "`r`n" | Set-Content -LiteralPath $logPath -Encoding UTF8
    }
    catch { }
}

function Test-Admin {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch { return $false }
}

# ----------------------------------------------------------------------
#  提权：不是管理员就以管理员身份重跑自己，跑完再把日志读回来显示
# ----------------------------------------------------------------------
if (-not (Test-Admin)) {
    Add-Log '正在请求管理员权限…（UAC 弹窗请点「是」）'
    try {
        Start-Process -FilePath $psExe `
            -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath)) `
            -Verb RunAs -Wait -ErrorAction Stop | Out-Null
    }
    catch {
        Write-Host ''
        Write-Host '  已取消管理员权限请求，开机自启没有改动。' -ForegroundColor Yellow
        Write-Host ('  {0}' -f $_.Exception.Message) -ForegroundColor DarkGray
        Write-Host ''
        exit 1
    }

    # 提权后的子进程写好了日志，这里读回来给用户看
    Write-Host ''
    if (Test-Path -LiteralPath $logPath) {
        Get-Content -LiteralPath $logPath -Encoding UTF8 | ForEach-Object { Write-Host $_ }
    }
    else {
        Write-Host '  提权后的进程没有留下日志。' -ForegroundColor Yellow
    }
    Write-Host ''
    if (Test-Path -LiteralPath $logPath) {
        $text = Get-Content -LiteralPath $logPath -Raw -Encoding UTF8
        if ($text -match '结果：OK') { exit 0 } else { exit 1 }
    }
    exit 1
}

# ----------------------------------------------------------------------
#  真正的修复（已在管理员上下文）
# ----------------------------------------------------------------------
Add-Log ('=== 修复开机自启  {0} ===' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Add-Log ('程序目录：{0}' -f $projectRoot)

if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
    Add-Log ('结果：失败——找不到程序文件 {0}' -f $scriptPath)
    Save-Log
    Write-Host ('  找不到程序文件：{0}' -f $scriptPath) -ForegroundColor Red
    exit 2
}

# 1) 结束仍指向旧路径的托盘 / 面板进程
$killed = @()
try {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
        $commandLine = [string]$_.CommandLine
        if ($_.ProcessId -ne $PID -and $commandLine -like '*DellOptimizerPowerMode.ps1*') {
            try {
                Stop-Process -Id $_.ProcessId -Force -ErrorAction Stop
                $killed += $_.ProcessId
            }
            catch {
                Add-Log ('  无法结束进程 {0}：{1}' -f $_.ProcessId, $_.Exception.Message)
            }
        }
    }
}
catch {
    Add-Log ('  进程扫描失败：{0}' -f $_.Exception.Message)
}
if ($killed.Count) { Add-Log ('已结束旧实例：{0}' -f ($killed -join ', ')) }
else { Add-Log '没有正在运行的旧实例。' }

# 2) 清理运行期残留标记（pid / 跨进程唤起的请求文件）
foreach ($name in @('tray.pid', 'show.request')) {
    Remove-Item -LiteralPath (Join-Path $dataDir $name) -Force -ErrorAction SilentlyContinue
}

# 3) 用当前位置重建登录任务
$arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Tray' -f $scriptPath
$currentUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name

try {
    $action = New-ScheduledTaskAction -Execute $psExe -Argument $arguments
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $currentUser
    $principal = New-ScheduledTaskPrincipal -UserId $currentUser -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger `
        -Principal $principal -Settings $settings -Force | Out-Null
}
catch {
    Add-Log ('结果：失败——写入计划任务出错：{0}' -f $_.Exception.Message)
    Save-Log
    Write-Host ('  写入计划任务失败：{0}' -f $_.Exception.Message) -ForegroundColor Red
    exit 3
}

Add-Log ('已重建计划任务「{0}」→ {1}' -f $taskName, $scriptPath)

$task = Get-ScheduledTask -TaskName $taskName
Add-Log ('  状态：{0} · 运行级别：{1} · 用户：{2}' -f $task.State, $task.Principal.RunLevel, $task.Principal.UserId)

# 4) 立刻启动一次，验证任务本身能把托盘拉起来
if (-not $NoStart) {
    try {
        Start-ScheduledTask -TaskName $taskName
        Start-Sleep -Seconds 6
        $info = Get-ScheduledTaskInfo -TaskName $taskName
        $marker = Join-Path $dataDir 'tray.pid'
        $trayPid = if (Test-Path -LiteralPath $marker) { ((Get-Content -LiteralPath $marker -Raw) -replace '\s', '') } else { '' }
        Add-Log ('  已触发一次启动：最近运行 {0}，返回码 0x{1:X}' -f $info.LastRunTime, $info.LastTaskResult)
        if ($trayPid) { Add-Log ('  托盘进程 PID：{0}' -f $trayPid) }
        else { Add-Log '  还没看到托盘进程（可能仍在启动中）' }
    }
    catch {
        Add-Log ('  触发启动失败：{0}' -f $_.Exception.Message)
    }
}

Add-Log '结果：OK——开机自启已指向当前程序目录，下次登录会静默启动托盘。'
Save-Log

foreach ($line in $logLines) { Write-Host ('  ' + $line) }
Write-Host ''
exit 0
