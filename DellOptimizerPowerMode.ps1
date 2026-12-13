<#
.SYNOPSIS
    查看和切换 Dell Optimizer 的电源（散热）模式。

.DESCRIPTION
    通过 Dell 官方工具 do-cli.exe 读写 SystemPowerConfiguration.ThermalMode，
    支持四种模式：优化 / 冷却 / 安静 / 超强性能。

    图形界面：双击「Dell 电源模式.lnk」，关闭窗口后会常驻通知区域。
    开机自启：界面底部勾选「开机自启」，登录 Windows 后静默启动托盘（计划任务）。
    命令行  ：-Status 查看、-List 列出、-Mode 切换（需要管理员权限）。

.PARAMETER Gui
    打开图形界面（非管理员时自动请求 UAC）。

.PARAMETER Tray
    只启动通知区域图标，不打开面板；开机自启使用的就是该模式。

.PARAMETER Status
    在控制台显示当前电源模式。

.PARAMETER List
    列出全部模式以及当前模式。

.PARAMETER Diagnose
    打印 do-cli 的原始输出，用于排查「读不到模式」等问题。

.PARAMETER All
    与 -Diagnose 一起使用，导出全部设置（/get 不带参数）。

.PARAMETER Mode
    要切换到的模式，支持：优化 / 冷却 / 安静 / 超强性能，
    以及 Optimized / Cool / Quiet / Ultra（大小写不敏感）。

.PARAMETER CliPath
    手动指定 do-cli.exe 路径。默认自动查找
    C:\Program Files\Dell\DellOptimizer\do-cli.exe。

.PARAMETER NoElevate
    不自动请求管理员权限（调试用）。

.EXAMPLE
    .\DellOptimizerPowerMode.ps1 -Status

.EXAMPLE
    .\DellOptimizerPowerMode.ps1 -Mode 安静

.EXAMPLE
    .\DellOptimizerPowerMode.ps1 -Mode Ultra

.EXAMPLE
    .\DellOptimizerPowerMode.ps1 -List

.EXAMPLE
    .\DellOptimizerPowerMode.ps1 -Diagnose
#>
#requires -Version 5.1
[CmdletBinding(DefaultParameterSetName = 'Status')]
param(
    [Parameter(ParameterSetName = 'Gui')]
    [switch]$Gui,

    [Parameter(ParameterSetName = 'Tray')]
    [switch]$Tray,

    [Parameter(ParameterSetName = 'Status')]
    [switch]$Status,

    [Parameter(ParameterSetName = 'List')]
    [switch]$List,

    [Parameter(ParameterSetName = 'Diagnose')]
    [switch]$Diagnose,

    [Parameter(ParameterSetName = 'Diagnose')]
    [switch]$All,

    [Parameter(ParameterSetName = 'Set', Mandatory = $true)]
    [string]$Mode,

    [string]$CliPath,

    [switch]$NoElevate
)

$ErrorActionPreference = 'Stop'

$scriptRoot = $PSScriptRoot
if (-not $scriptRoot) { $scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path }

$renderPreview = $env:DELL_POWER_MODE_RENDER

. (Join-Path $scriptRoot 'lib\PowerMode.Core.ps1')
. (Join-Path $scriptRoot 'lib\PowerMode.Startup.ps1')
. (Join-Path $scriptRoot 'lib\PowerMode.Gui.ps1')

if ($CliPath) {
    if (-not (Test-Path -LiteralPath $CliPath -PathType Leaf)) {
        Write-Host ''
        Write-Host ('  指定的 do-cli.exe 不存在：{0}' -f $CliPath) -ForegroundColor Red
        Write-Host ''
        exit 1
    }
    Set-DellOptimizerCliPath -Path $CliPath
}

# ----------------------------------------------------------------------
#  辅助
# ----------------------------------------------------------------------
function Show-ElevationFailure {
    param([string]$Message)
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [void][System.Windows.Forms.MessageBox]::Show(
            $Message,
            'Dell 电源模式',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning)
    }
    catch { }
}

function Start-ElevatedSelf {
    <# 以管理员身份重新启动本脚本。返回是否成功发起。 #>
    param([string]$ExtraArguments)

    $candidates = @(
        (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'),
        'powershell.exe'
    )
    $psExe = $null
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { $psExe = $candidate; break }
    }
    if (-not $psExe) { $psExe = 'powershell.exe' }

    $argumentLine = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $PSCommandPath
    if ($ExtraArguments) { $argumentLine = $argumentLine + ' ' + $ExtraArguments }

    try {
        Start-Process -FilePath $psExe -Verb RunAs -ArgumentList $argumentLine -ErrorAction Stop | Out-Null
        return $true
    }
    catch {
        $message = "无法获取管理员权限，电源模式需要管理员才能修改。`r`n`r`n{0}" -f $_.Exception.Message
        Show-ElevationFailure -Message $message
        return $false
    }
}

function Write-Header {
    Write-Host ''
    Write-Host '  Dell 电源模式' -ForegroundColor White -BackgroundColor DarkBlue
    Write-Host ('  ' + ('-' * 46)) -ForegroundColor DarkGray
}

function Get-ModeDisplay([string]$Token) {
    $entry = Get-PowerModeByToken -Token $Token
    if ($entry) { return ('{0}（{1}）' -f $entry.Label, $entry.English) }
    return '未知'
}

function Get-DisplayWidth([string]$Text) {
    $width = 0
    foreach ($character in $Text.ToCharArray()) {
        if ([int]$character -ge 0x2E80) { $width += 2 } else { $width += 1 }
    }
    return $width
}

function Format-PaddedText([string]$Text, [int]$Width) {
    $current = Get-DisplayWidth $Text
    if ($current -ge $Width) { return $Text }
    return $Text + (' ' * ($Width - $current))
}

function Write-DetailLines([string]$Text) {
    foreach ($line in ($Text -split "`r?`n")) {
        if ($line.Trim()) { Write-Host ('    ' + $line.Trim()) -ForegroundColor DarkGray }
    }
}

# ----------------------------------------------------------------------
#  入口
# ----------------------------------------------------------------------
$isElevated = Test-IsElevated
$wantsGui = ($PSCmdlet.ParameterSetName -eq 'Gui') -or ($PSCmdlet.ParameterSetName -eq 'Tray')

# 已经有一个托盘实例在跑：把请求转交给它，不重复启动、也不重复弹 UAC。
if ($wantsGui -and -not $NoElevate) {
    $trayPid = Get-DellPowerModeTrayPid
    if ($trayPid -and $trayPid -ne $PID) {
        if ($PSCmdlet.ParameterSetName -eq 'Gui') { Send-DellPowerModeShowRequest }
        exit 0
    }
}

if (-not $isElevated -and -not $NoElevate -and -not $renderPreview) {
    if ($wantsGui) {
        if ($Tray) { $elevateArgs = '-Tray' } else { $elevateArgs = '-Gui' }
        if ($CliPath) { $elevateArgs = $elevateArgs + (' -CliPath "{0}"' -f $CliPath) }
        if (Start-ElevatedSelf -ExtraArguments $elevateArgs) { exit 0 }
        exit 1
    }

    Write-Header
    Write-Host '  错误：do-cli.exe 需要管理员权限。' -ForegroundColor Red
    Write-Host ''
    Write-Host '  请任选一种方式：' -ForegroundColor Yellow
    Write-Host '   1. 双击「启动Dell电源模式.cmd」，在界面中切换（会自动弹出 UAC）。'
    Write-Host '   2. 右键开始菜单 →「终端(管理员)」或「Windows PowerShell(管理员)」，然后执行：'
    Write-Host ('      powershell -ExecutionPolicy Bypass -File "{0}" -Status' -f $PSCommandPath) -ForegroundColor Gray
    Write-Host ''
    exit 10
}

if ($renderPreview) {
    Start-DellPowerModeWindow -PreviewPath $renderPreview -PreviewCurrent 'Cool' -NoDialogs
    exit 0
}

switch ($PSCmdlet.ParameterSetName) {
    'Gui' {
        Start-DellPowerModeWindow -ScriptPath $PSCommandPath -CliPath $CliPath
        exit 0
    }
    'Tray' {
        Start-DellPowerModeWindow -TrayOnly -ScriptPath $PSCommandPath -CliPath $CliPath
        exit 0
    }
    'Set' {
        $entry = Resolve-PowerMode -Value $Mode
        if (-not $entry) {
            Write-Header
            Write-Host ("  无法识别的模式：'{0}'" -f $Mode) -ForegroundColor Red
            Write-Host '  可选值：优化 / 冷却 / 安静 / 超强性能（Optimized / Cool / Quiet / Ultra）' -ForegroundColor Yellow
            exit 1
        }

        try {
            $result = Set-DellThermalMode -Mode $entry.Token -Verify
        }
        catch {
            Write-Header
            Write-Host ('  切换失败：{0}' -f $_.Exception.Message) -ForegroundColor Red
            exit 1
        }
        Write-Header
        if ($result.Ok) {
            $suffix = ''
            if ($result.RebootRequired) { $suffix = '（重启后生效）' }
            Write-Host ('  已切换到「{0}」模式{1}' -f $result.Label, $suffix) -ForegroundColor Green
            exit 0
        }

        $lines = @($result.Message -split "`r?`n")
        Write-Host ('  切换失败：{0}' -f $lines[0]) -ForegroundColor Red
        if ($lines.Count -gt 1) { Write-DetailLines ($lines[1..($lines.Count - 1)] -join "`r`n") }
        exit 1
    }
    'Diagnose' {
        Write-Header
        try {
            if ($All) {
                $raw = Invoke-DellOptimizerCli -Arguments @('/get')
                Write-Host '  命令：do-cli.exe /get' -ForegroundColor Yellow
            }
            else {
                $raw = Invoke-DellOptimizerCli -Arguments @('/get', "-name=$script:DellOptimizerSettingName")
                Write-Host ('  命令：do-cli.exe /get -name={0}' -f $script:DellOptimizerSettingName) -ForegroundColor Yellow
            }
            Write-Host ('  退出码：{0}' -f $raw.ExitCode)
            Write-Host ''
            Write-Host '  stdout ----------------------------------------' -ForegroundColor DarkGray
            Write-Host $raw.StdOut
            Write-Host '  stderr ----------------------------------------' -ForegroundColor DarkGray
            Write-Host $raw.StdErr
            exit 0
        }
        catch {
            Write-Host ('  诊断失败：{0}' -f $_.Exception.Message) -ForegroundColor Red
            exit 1
        }
    }
    'List' {
        $current = Get-DellThermalMode
        Write-Header
        Write-Host ('  设备      : {0}' -f (Get-DellSystemModel))
        if ($current.Ok) {
            Write-Host ('  当前模式  : {0}' -f (Get-ModeDisplay -Token $current.Token)) -ForegroundColor Green
        }
        else {
            Write-Host ('  当前模式  : 读取失败 - {0}' -f ($current.Message -split "`r?`n")[0]) -ForegroundColor Red
        }
        Write-Host ''
        foreach ($item in Get-PowerModeCatalog) {
            $mark = '  '
            $color = 'Gray'
            if ($current.Ok -and $current.Token -eq $item.Token) { $mark = '> '; $color = 'Green' }
            $name = Format-PaddedText ('{0}（{1}）' -f $item.Label, $item.English) 32
            Write-Host ('  {0}{1}{2}' -f $mark, $name, $item.Description) -ForegroundColor $color
        }
        Write-Host ''
        exit 0
    }
    default {
        $current = Get-DellThermalMode
        Write-Header
        Write-Host ('  设备      : {0}' -f (Get-DellSystemModel))
        if ($current.Ok) {
            Write-Host ('  当前模式  : {0}' -f (Get-ModeDisplay -Token $current.Token)) -ForegroundColor Green
        }
        else {
            Write-Host ('  当前模式  : 读取失败 - {0}' -f ($current.Message -split "`r?`n")[0]) -ForegroundColor Red
            Write-DetailLines (($current.StdErr + $current.StdOut).Trim())
        }
        Write-Host ''
        Write-Host '  切换示例：powershell -ExecutionPolicy Bypass -File ".\DellOptimizerPowerMode.ps1" -Mode 冷却' -ForegroundColor DarkGray
        Write-Host ''
        exit $(if ($current.Ok) { 0 } else { 1 })
    }
}
