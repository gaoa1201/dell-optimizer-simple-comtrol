#requires -Version 5.1
<#
    PowerMode.Startup.ps1
    ------------------------------------------------------------------
    开机自启（计划任务）与单实例辅助。

    为什么用计划任务而不是注册表 Run 键：
      do-cli.exe 必须管理员权限。Run 键启动会每次都弹 UAC；
      「登录时运行 + 最高权限」的计划任务可以静默以管理员身份启动。

    任务名：Dell Power Mode Tray
#>

$script:DellPowerModeTaskName = 'Dell Power Mode Tray'

function Get-DellPowerModeDataDir {
    <# 运行期数据目录（pid 文件、显示请求、日志）。 #>
    if ($env:DELL_POWER_MODE_DATA_DIR) {
        return $env:DELL_POWER_MODE_DATA_DIR
    }
    if ($env:LOCALAPPDATA) {
        return (Join-Path $env:LOCALAPPDATA 'DellPowerMode')
    }
    return (Join-Path $env:TEMP 'DellPowerMode')
}

function Get-DellPowerModeAutostart {
    <#
        计划任务是否存在且未被禁用。
        传入 -ScriptPath 时，还要求任务指向的正是这一份脚本：
        程序目录被移动过之后，旧任务仍然存在但已经指向别处（甚至指向已删除的文件），
        此时返回 $false，界面上的勾选框会显示为未勾选，点一下即可按新位置重建任务。
    #>
    param([string]$ScriptPath)

    try {
        $task = Get-ScheduledTask -TaskName $script:DellPowerModeTaskName -ErrorAction Stop
    }
    catch {
        return $false
    }
    if ($task.State -eq 'Disabled') { return $false }
    if ($ScriptPath) { return (Test-DellPowerModeAutostartTargetsScript -Task $task -ScriptPath $ScriptPath) }
    return $true
}

function Get-DellPowerModeTaskScriptPath {
    <# 从任务的启动动作里取出 -File 指向的脚本路径；解析不出来时返回 $null。 #>
    param($Task)

    if (-not $Task) { return $null }
    foreach ($action in @($Task.Actions)) {
        if (-not $action) { continue }
        $arguments = [string]$action.Arguments
        if ($arguments -match '-File\s+"([^"]+)"') { return $Matches[1] }
        if ($arguments -match '-File\s+(\S+)') { return $Matches[1] }
    }
    return $null
}

function Resolve-DellPowerModePath {
    param([string]$Path)

    if (-not $Path) { return $null }
    try { return ([IO.Path]::GetFullPath($Path)).TrimEnd('\') }
    catch { return $Path.TrimEnd('\') }
}

function Test-DellPowerModeAutostartTargetsScript {
    <# 该任务的启动目标是否就是 $ScriptPath 这一份脚本。 #>
    param($Task, [Parameter(Mandatory)][string]$ScriptPath)

    $taskPath = Get-DellPowerModeTaskScriptPath -Task $Task
    if (-not $taskPath) { return $false }

    $left = Resolve-DellPowerModePath $taskPath
    $right = Resolve-DellPowerModePath $ScriptPath
    if (-not $left -or -not $right) { return $false }
    return [string]::Equals($left, $right, [StringComparison]::OrdinalIgnoreCase)
}

function Test-DellPowerModeAutostartStale {
    <#
        开机自启任务存在且启用，但指向的不是当前这份脚本
        （典型场景：把程序目录整个移动/复制到了别处）。
    #>
    param([Parameter(Mandatory)][string]$ScriptPath)

    $task = Get-DellPowerModeTaskInfo
    if (-not $task) { return $false }
    if ($task.State -eq 'Disabled') { return $false }
    return (-not (Test-DellPowerModeAutostartTargetsScript -Task $task -ScriptPath $ScriptPath))
}

function Get-DellPowerModeTaskInfo {
    <# 返回任务对象，供界面展示；不存在时返回 $null。 #>
    try { return (Get-ScheduledTask -TaskName $script:DellPowerModeTaskName -ErrorAction Stop) }
    catch { return $null }
}

function Set-DellPowerModeAutostart {
    <#
        开启或关闭开机自启（写入/删除计划任务）。
        需要管理员权限。
    #>
    param(
        [Parameter(Mandatory)][bool]$Enabled,
        [Parameter(Mandatory)][string]$ScriptPath,
        [string]$CliPath
    )

    if (-not (Test-IsElevated)) {
        throw '修改开机自启需要管理员权限。'
    }
    if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) {
        throw ("找不到程序文件：{0}" -f $ScriptPath)
    }

    if ($Enabled) {
        $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        if (-not (Test-Path -LiteralPath $psExe)) { $psExe = 'powershell.exe' }

        $arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Tray' -f $ScriptPath
        if ($CliPath) {
            $arguments = $arguments + (' -CliPath "{0}"' -f $CliPath)
        }

        $currentUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $action = New-ScheduledTaskAction -Execute $psExe -Argument $arguments
        $trigger = New-ScheduledTaskTrigger -AtLogOn -User $currentUser
        $principal = New-ScheduledTaskPrincipal -UserId $currentUser -LogonType Interactive -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
            -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable -MultipleInstances IgnoreNew

        Register-ScheduledTask -TaskName $script:DellPowerModeTaskName -Action $action -Trigger $trigger `
            -Principal $principal -Settings $settings -Force | Out-Null

        return (Get-DellPowerModeAutostart)
    }

    $task = Get-DellPowerModeTaskInfo
    if ($task) {
        Unregister-ScheduledTask -TaskName $script:DellPowerModeTaskName -Confirm:$false -ErrorAction Stop
    }
    return $false
}

function Get-DellPowerModeTrayPid {
    <# 正在运行的托盘进程 PID；没有则返回 0。 #>
    $marker = Join-Path (Get-DellPowerModeDataDir) 'tray.pid'
    if (-not (Test-Path -LiteralPath $marker)) { return 0 }

    $text = Get-Content -LiteralPath $marker -Raw -ErrorAction SilentlyContinue
    if (-not $text) { return 0 }

    $processId = 0
    if (-not [int]::TryParse(([string]$text).Trim(), [ref]$processId)) { return 0 }

    $process = Get-Process -Id $processId -ErrorAction SilentlyContinue
    if ($process -and $process.ProcessName -match '^(powershell|pwsh)$') { return $processId }
    return 0
}

function Send-DellPowerModeShowRequest {
    <# 请求正在运行的托盘实例把面板显示出来（跨进程，无需提权）。 #>
    try {
        $dir = Get-DellPowerModeDataDir
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        Set-Content -LiteralPath (Join-Path $dir 'show.request') -Value (Get-Date -Format 'o') -Encoding ASCII
    }
    catch {
        # 数据目录不可写时静默失败：托盘本身仍然可用。
    }
}
