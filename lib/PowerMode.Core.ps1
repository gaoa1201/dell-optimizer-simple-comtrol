#requires -Version 5.1
<#
    PowerMode.Core.ps1
    ------------------------------------------------------------------
    Dell Optimizer 电源（散热 / 热管理）模式的核心逻辑。

    实现方式：调用 Dell 官方命令行工具
        C:\Program Files\Dell\DellOptimizer\do-cli.exe
    读取：  /get -name=SystemPowerConfiguration.ThermalMode
    设置：  /configure -name=SystemPowerConfiguration.ThermalMode -value=<模式>

    不修改注册表、不动 BIOS、不依赖第三方驱动。
#>

$script:DellOptimizerSettingName = 'SystemPowerConfiguration.ThermalMode'
$script:ResolvedThermalSettingName = $script:DellOptimizerSettingName
$script:DellOptimizerCliPath = $null
if ($env:DELL_POWER_MODE_LOG) {
    $script:DellOptimizerLogPath = $env:DELL_POWER_MODE_LOG
}
elseif ($env:LOCALAPPDATA) {
    $script:DellOptimizerLogPath = Join-Path $env:LOCALAPPDATA 'DellPowerMode\power-mode.log'
}
else {
    $script:DellOptimizerLogPath = Join-Path $env:TEMP 'DellPowerMode\power-mode.log'
}

$script:PowerModeCatalog = @(
    [pscustomobject]@{
        Token       = 'Optimized'
        Label       = '优化'
        English     = 'Optimized'
        Description = '自动平衡性能、散热与风扇噪音（出厂默认）'
    }
    [pscustomobject]@{
        Token       = 'Cool'
        Label       = '冷却'
        English     = 'Cool'
        Description = '风扇更积极，机身更凉爽，噪音略增'
    }
    [pscustomobject]@{
        Token       = 'Quiet'
        Label       = '安静'
        English     = 'Quiet'
        Description = '降低风扇转速，更安静，机身温度略高'
    }
    [pscustomobject]@{
        Token       = 'Ultra'
        Label       = '超强性能'
        English     = 'Ultra Performance'
        Description = '释放最高性能，风扇噪音与温度最高'
    }
)

$script:PowerModeAliases = @{
    'optimized'        = 'Optimized'
    'optimised'        = 'Optimized'
    'optimize'         = 'Optimized'
    'balanced'         = 'Optimized'
    'balance'          = 'Optimized'
    'auto'             = 'Optimized'
    'default'          = 'Optimized'
    'normal'           = 'Optimized'
    '优化'             = 'Optimized'
    '默认'             = 'Optimized'
    '均衡'             = 'Optimized'
    '平衡'             = 'Optimized'
    'cool'             = 'Cool'
    '冷却'             = 'Cool'
    '清凉'             = 'Cool'
    'quiet'            = 'Quiet'
    'silent'           = 'Quiet'
    '安静'             = 'Quiet'
    '静音'             = 'Quiet'
    'ultra'            = 'Ultra'
    'ultraperformance' = 'Ultra'
    'performance'      = 'Ultra'
    'max'              = 'Ultra'
    '超强'             = 'Ultra'
    '超强性能'         = 'Ultra'
    '性能'             = 'Ultra'
    '极速'             = 'Ultra'
}

# ----------------------------------------------------------------------
#  模式目录
# ----------------------------------------------------------------------
function Get-PowerModeCatalog {
    <# 返回四种模式的元数据（按界面顺序）。 #>
    return $script:PowerModeCatalog
}

function Resolve-PowerMode {
    <# 把用户输入（中文/英文/别名）解析为模式对象；无法识别时返回 $null。 #>
    param([Parameter(Mandatory)][string]$Value)

    $key = $Value.Trim().ToLowerInvariant()
    $key = $key -replace '[\s_\-]', ''
    if ($script:PowerModeAliases.ContainsKey($key)) {
        $token = $script:PowerModeAliases[$key]
        return $script:PowerModeCatalog | Where-Object { $_.Token -eq $token } | Select-Object -First 1
    }
    return $null
}

function Get-PowerModeByToken {
    param([string]$Token)
    if (-not $Token) { return $null }
    return $script:PowerModeCatalog | Where-Object { $_.Token -eq $Token } | Select-Object -First 1
}

# ----------------------------------------------------------------------
#  do-cli.exe 定位与调用
# ----------------------------------------------------------------------
function Set-DellOptimizerCliPath {
    param([string]$Path)
    $script:DellOptimizerCliPath = $Path
}

function Resolve-DellOptimizerCliPath {
    <# 找到 do-cli.exe 的完整路径，找不到则抛出带中文说明的异常。 #>
    param([string]$Path)

    $candidates = New-Object System.Collections.Generic.List[string]
    if ($Path) { [void]$candidates.Add($Path) }
    if ($script:DellOptimizerCliPath) { [void]$candidates.Add($script:DellOptimizerCliPath) }
    if ($env:DO_CLI_PATH) { [void]$candidates.Add($env:DO_CLI_PATH) }

    foreach ($root in @($env:ProgramFiles, ${env:ProgramW6432}, ${env:ProgramFiles(x86)})) {
        if ($root) { [void]$candidates.Add((Join-Path $root 'Dell\DellOptimizer\do-cli.exe')) }
    }
    if ($env:SystemDrive) {
        [void]$candidates.Add((Join-Path $env:SystemDrive 'Program Files\Dell\DellOptimizer\do-cli.exe'))
    }

    foreach ($candidate in $candidates) {
        if (-not $candidate) { continue }
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    $msg = "未找到 Dell Optimizer 命令行工具 do-cli.exe。`r`n" +
           "请确认本机已安装 Dell Optimizer（预期路径：C:\Program Files\Dell\DellOptimizer\do-cli.exe），" +
           "或使用 -CliPath 参数 / DO_CLI_PATH 环境变量指定路径。"
    throw (New-Object System.IO.FileNotFoundException($msg))
}

function Invoke-DellOptimizerCli {
    <# 运行 do-cli.exe，返回退出码与输出。 #>
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [int]$TimeoutSeconds = 90
    )

    $exe = Resolve-DellOptimizerCliPath
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    # 带空格的参数（例如 -value=Ultra Performance）需要加引号，否则会被拆成两个参数。
    $quoted = foreach ($argument in $Arguments) {
        if ($argument -match '[\s"]') {
            '"{0}"' -f ($argument -replace '"', '\"')
        }
        else {
            $argument
        }
    }
    $psi.Arguments = ($quoted -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = Split-Path -Parent $exe

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi

    try {
        [void]$proc.Start()
    }
    catch {
        throw ("无法启动 do-cli.exe：{0}" -f $_.Exception.Message)
    }

    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()

    if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
        try { $proc.Kill() } catch { }
        throw ("do-cli.exe 在 {0} 秒内没有返回，已中止。" -f $TimeoutSeconds)
    }
    $proc.WaitForExit()

    return [pscustomobject]@{
        FilePath  = $exe
        Arguments = $psi.Arguments
        ExitCode  = $proc.ExitCode
        StdOut    = $stdoutTask.Result
        StdErr    = $stderrTask.Result
    }
}

function Get-DellCliReturnCodeText {
    param([int]$Code)
    switch ($Code) {
        0  { return '成功' }
        1  { return '操作失败（do-cli 返回 1）' }
        2  { return '已应用，需重启后生效' }
        3  { return '该设置是只读的，无法修改（可能被 BIOS 或 IT 策略锁定）' }
        4  { return '该功能需要许可证，当前不可用' }
        5  { return '未安装 Dell Optimizer 服务' }
        6  { return 'Dell Optimizer 服务已被禁用' }
        7  { return 'Dell Optimizer 服务未运行，请启动服务或重启电脑后重试' }
        8  { return '另一个 do-cli 实例正在运行，请稍后重试' }
        9  { return 'Dell Optimizer 界面正在运行，请先关闭后重试' }
        10 { return '需要管理员权限' }
        default { return ("未知错误（返回码 {0}）" -f $Code) }
    }
}

# ----------------------------------------------------------------------
#  设置名解析（不同版本的设置名可能略有差异，失败时自动发现）
# ----------------------------------------------------------------------
function Discover-DellThermalSettingName {
    <#
        用 /get 的完整输出寻找 "*ThermalMode" 设置名。
        找到且与当前不同则更新缓存并返回 $true。
    #>
    $candidate = $null
    try {
        $all = Invoke-DellOptimizerCli -Arguments @('/get')
        if ($all.ExitCode -eq 0 -and $all.StdOut) {
            $match = [regex]::Match($all.StdOut, '(?im)^\s*(?:Setting\s+)?Name\s*[:=]\s*(\S*ThermalMode)\s*$')
            if (-not $match.Success) {
                $match = [regex]::Match($all.StdOut, '(?im)\b([A-Za-z][A-Za-z0-9_]*\.[A-Za-z0-9_]*ThermalMode)\b')
            }
            if ($match.Success) { $candidate = $match.Groups[1].Value.Trim() }
        }
    }
    catch { }

    if ($candidate -and $candidate -ne $script:ResolvedThermalSettingName) {
        $script:ResolvedThermalSettingName = $candidate
        Write-DellPowerModeLog -Action 'discover' -Mode $candidate -ExitCode 0 -Detail '设置名由 /get 自动发现'
        return $true
    }
    return $false
}

# ----------------------------------------------------------------------
#  读取当前模式
# ----------------------------------------------------------------------
function ConvertFrom-DellThermalModeValue {
    <# 把 do-cli 返回的原始值（如 "Cool"、"Ultra Performance"）规范化为 Token。 #>
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return $null }

    $value = $Raw.Trim().Trim('"').Trim()
    $value = ($value -split '[\(\[]')[0].Trim()
    $normalized = $value.ToLowerInvariant() -replace '[\s_\-]', ''

    switch -Regex ($normalized) {
        '^optimi' { return 'Optimized' }
        '^cool'   { return 'Cool' }
        '^quiet'  { return 'Quiet' }
        '^silent' { return 'Quiet' }
        '^ultra'  { return 'Ultra' }
        '^performance' { return 'Ultra' }
    }
    return $null
}

function Get-DellThermalMode {
    <#
        读取当前散热模式。
        返回对象：Ok / Token / Label / RawValue / ExitCode / Message / StdOut / StdErr
    #>
    param([switch]$Raw)

    $result = $null
    try {
        $result = Invoke-DellOptimizerCli -Arguments @('/get', "-name=$script:ResolvedThermalSettingName")
    }
    catch {
        return [pscustomobject]@{
            Ok       = $false
            Token    = $null
            Label    = '未知'
            RawValue = $null
            ExitCode = -1
            Message  = $_.Exception.Message
            StdOut   = ''
            StdErr   = $_.Exception.Message
        }
    }

    # 设置名不对时（版本差异），自动发现一次并重试。
    if ($result.ExitCode -ne 0) {
        if (Discover-DellThermalSettingName) {
            try {
                $result = Invoke-DellOptimizerCli -Arguments @('/get', "-name=$script:ResolvedThermalSettingName")
            }
            catch { }
        }
    }

    if ($result.ExitCode -ne 0) {
        $detail = ($result.StdErr + $result.StdOut).Trim()
        $message = Get-DellCliReturnCodeText -Code $result.ExitCode
        if ($detail) { $message = "$message`r`n$detail" }
        return [pscustomobject]@{
            Ok       = $false
            Token    = $null
            Label    = '未知'
            RawValue = $null
            ExitCode = $result.ExitCode
            Message  = $message
            StdOut   = $result.StdOut
            StdErr   = $result.StdErr
        }
    }

    $rawValue = $null
    foreach ($pattern in @('(?im)^\s*Value\s*:\s*(?<v>.+?)\s*$', '(?im)^\s*Current\s*Value\s*:\s*(?<v>.+?)\s*$')) {
        $match = [regex]::Match($result.StdOut, $pattern)
        if ($match.Success) {
            $rawValue = $match.Groups['v'].Value.Trim()
            break
        }
    }

    $token = ConvertFrom-DellThermalModeValue -Raw $rawValue
    $mode = Get-PowerModeByToken -Token $token

    if (-not $token) {
        return [pscustomobject]@{
            Ok       = $false
            Token    = $null
            Label    = '未知'
            RawValue = $rawValue
            ExitCode = $result.ExitCode
            Message  = "无法从 do-cli 输出中识别当前模式（原始值：'$rawValue'）。"
            StdOut   = $result.StdOut
            StdErr   = $result.StdErr
        }
    }

    return [pscustomobject]@{
        Ok       = $true
        Token    = $token
        Label    = $mode.Label
        RawValue = $rawValue
        ExitCode = $result.ExitCode
        Message  = ''
        StdOut   = $result.StdOut
        StdErr   = $result.StdErr
    }
}

# ----------------------------------------------------------------------
#  设置模式
# ----------------------------------------------------------------------
function Set-DellThermalMode {
    <#
        把散热模式切换到指定值。
        参数 Mode 支持中文/英文/别名（优化、冷却、安静、超强性能、Cool、Quiet、Ultra ...）。
        返回对象：Ok / Token / Label / ExitCode / Message / RebootRequired
    #>
    param(
        [Parameter(Mandatory)][string]$Mode,
        [switch]$Verify
    )

    $catalogEntry = Resolve-PowerMode -Value $Mode
    if (-not $catalogEntry) {
        $valid = ($script:PowerModeCatalog | ForEach-Object { "$($_.Label)($($_.English))" }) -join '、'
        return [pscustomobject]@{
            Ok             = $false
            Token          = $null
            Label          = $null
            ExitCode       = -1
            Message        = "未知的模式 '$Mode'。可选值：$valid"
            RebootRequired = $false
        }
    }

    $result = Invoke-DellOptimizerCli -Arguments @(
        '/configure',
        "-name=$script:ResolvedThermalSettingName",
        "-value=$($catalogEntry.Token)"
    )

    # 个别版本的枚举值是 "Ultra Performance"，若 "Ultra" 被拒绝则自动重试一次。
    $combinedOutput = ($result.StdOut + $result.StdErr)
    if ($result.ExitCode -eq 1 -and $catalogEntry.Token -eq 'Ultra' -and
        $combinedOutput -match '(?i)does not match|not match any|invalid value') {
        $result = Invoke-DellOptimizerCli -Arguments @(
            '/configure',
            "-name=$script:ResolvedThermalSettingName",
            '-value=Ultra Performance'
        )
    }

    # 设置名失效时（版本差异），自动发现后重试一次。
    $combinedOutput = ($result.StdOut + $result.StdErr)
    if ($result.ExitCode -eq 1 -and
        $combinedOutput -match '(?i)setting name.*(invalid|not present)|parent feature has been disabled') {
        if (Discover-DellThermalSettingName) {
            $result = Invoke-DellOptimizerCli -Arguments @(
                '/configure',
                "-name=$script:ResolvedThermalSettingName",
                "-value=$($catalogEntry.Token)"
            )
        }
    }

    $rebootRequired = ($result.ExitCode -eq 2)
    $ok = ($result.ExitCode -eq 0 -or $rebootRequired)

    $message = ''
    if (-not $ok) {
        $message = Get-DellCliReturnCodeText -Code $result.ExitCode
        $detail = ($result.StdErr + $result.StdOut).Trim()
        if ($detail) { $message = "$message`r`n$detail" }
    }
    elseif ($rebootRequired) {
        $message = '设置已写入，重启后生效。'
    }

    if ($Verify -and $ok) {
        $current = Get-DellThermalMode
        if ($current.Ok -and $current.Token -ne $catalogEntry.Token) {
            $ok = $false
            $message = "do-cli 报告成功，但当前模式仍为 $($current.Label)。"
        }
    }

    Write-DellPowerModeLog -Action 'set' -Mode $catalogEntry.Token -ExitCode $result.ExitCode -Detail $message

    return [pscustomobject]@{
        Ok             = $ok
        Token          = $catalogEntry.Token
        Label          = $catalogEntry.Label
        ExitCode       = $result.ExitCode
        Message        = $message
        RebootRequired = $rebootRequired
    }
}

# ----------------------------------------------------------------------
#  杂项
# ----------------------------------------------------------------------
function Test-IsElevated {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-DellSystemModel {
    <# 机器型号，用于界面副标题。不依赖 WMI，普通用户也可读。 #>
    try {
        $bios = Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction Stop
        $name = $bios.SystemProductName
        if ($name) { return ([string]$name).Trim() }
    }
    catch { }
    if ($env:COMPUTERNAME) { return $env:COMPUTERNAME }
    return '此电脑'
}

function Write-DellPowerModeLog {
    param(
        [string]$Action,
        [string]$Mode,
        [int]$ExitCode,
        [string]$Detail
    )
    try {
        $dir = Split-Path -Parent $script:DellOptimizerLogPath
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $file = Get-Item -LiteralPath $script:DellOptimizerLogPath -ErrorAction SilentlyContinue
        if ($file -and $file.Length -gt 256KB) { Remove-Item -LiteralPath $script:DellOptimizerLogPath -Force -ErrorAction SilentlyContinue }
        $line = '{0}  user={1}  action={2}  mode={3}  exit={4}  {5}' -f `
            (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $env:USERNAME, $Action, $Mode, $ExitCode, ($Detail -replace "`r?`n", ' ')
        Add-Content -LiteralPath $script:DellOptimizerLogPath -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    }
    catch { }
}
