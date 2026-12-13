#requires -Version 5.1
<#
    PowerMode.Gui.ps1
    ------------------------------------------------------------------
    Dell 电源模式面板 + 通知区域常驻（托盘）。

    依赖：
        PowerMode.Core.ps1     模式目录 / 读写 do-cli
        PowerMode.Startup.ps1  开机自启 / 单实例
#>

function Start-DellPowerModeWindow {
    param(
        [switch]$TrayOnly,          # 只启动托盘（开机自启用）
        [string]$ScriptPath,        # 入口脚本路径，写入计划任务
        [string]$CliPath,           # 自定义 do-cli 路径，写入计划任务
        [string]$PreviewPath,       # 开发用：渲染 PNG
        [string]$PreviewCurrent = 'Optimized',
        [switch]$PreviewAutostart,
        [switch]$NoDialogs
    )

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    # 高 DPI 清晰（必须在创建窗口前调用）
    try {
        if (-not ('DellPowerModeDpi' -as [type])) {
            Add-Type -Namespace '' -Name 'DellPowerModeDpi' -WarningAction SilentlyContinue -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
'@
        }
        [void][DellPowerModeDpi]::SetProcessDPIAware()
    }
    catch { }

    [System.Windows.Forms.Application]::EnableVisualStyles()
    try { [System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false) } catch { }

    # ------------------------------------------------------------------
    #  配色 / 尺寸
    # ------------------------------------------------------------------
    $C = @{
        Bg        = [System.Drawing.ColorTranslator]::FromHtml('#F5F7FA')
        Card      = [System.Drawing.ColorTranslator]::FromHtml('#FFFFFF')
        CardHover = [System.Drawing.ColorTranslator]::FromHtml('#FBFCFE')
        CardSel   = [System.Drawing.ColorTranslator]::FromHtml('#EEF6FF')
        Border    = [System.Drawing.ColorTranslator]::FromHtml('#E2E8F0')
        BorderHov = [System.Drawing.ColorTranslator]::FromHtml('#C9D6E6')
        Divider   = [System.Drawing.ColorTranslator]::FromHtml('#E8EDF4')
        Text      = [System.Drawing.ColorTranslator]::FromHtml('#1E293B')
        Muted     = [System.Drawing.ColorTranslator]::FromHtml('#64748B')
        Faint     = [System.Drawing.ColorTranslator]::FromHtml('#94A3B8')
        Accent    = [System.Drawing.ColorTranslator]::FromHtml('#2B7CD3')
        AccentHi  = [System.Drawing.ColorTranslator]::FromHtml('#1B63B0')
        AccentLo  = [System.Drawing.ColorTranslator]::FromHtml('#A9C4E4')
        ChipBg    = [System.Drawing.ColorTranslator]::FromHtml('#E5EFFB')
        Ok        = [System.Drawing.ColorTranslator]::FromHtml('#15803D')
        Error     = [System.Drawing.ColorTranslator]::FromHtml('#B91C1C')
        Radio     = [System.Drawing.ColorTranslator]::FromHtml('#C7D2E0')
        ButtonHov = [System.Drawing.ColorTranslator]::FromHtml('#E9EFF7')
    }

    $logicalWidth = 480
    $logicalHeight = 600
    $cardX = 28
    $cardW = 424
    $cardH = 76
    $cardGap = 10
    $cardTop = 96

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Dell 电源模式'
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedSingle
    $form.MaximizeBox = $false
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.BackColor = $C.Bg
    $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $form.KeyPreview = $true

    $iconPath = Join-Path $PSScriptRoot '..\assets\power-mode.ico'
    if (Test-Path -LiteralPath $iconPath) {
        try { $form.Icon = New-Object System.Drawing.Icon($iconPath) } catch { }
    }

    if (-not ('DellPowerModeCanvas' -as [type])) {
        Add-Type -ReferencedAssemblies 'System.Windows.Forms', 'System.Drawing' -WarningAction SilentlyContinue -TypeDefinition @'
public class DellPowerModeCanvas : System.Windows.Forms.Panel
{
    public DellPowerModeCanvas()
    {
        this.DoubleBuffered = true;
        this.SetStyle(System.Windows.Forms.ControlStyles.AllPaintingInWmPaint
                    | System.Windows.Forms.ControlStyles.OptimizedDoubleBuffer
                    | System.Windows.Forms.ControlStyles.UserPaint, true);
    }
}
'@
    }
    $canvas = New-Object DellPowerModeCanvas
    $canvas.Dock = [System.Windows.Forms.DockStyle]::Fill
    $canvas.BackColor = $C.Bg
    $canvas.Cursor = [System.Windows.Forms.Cursors]::Default
    $form.Controls.Add($canvas)

    # ------------------------------------------------------------------
    #  DPI 缩放
    # ------------------------------------------------------------------
    $null = $form.Handle
    $probeGraphics = $form.CreateGraphics()
    $scale = $probeGraphics.DpiX / 96.0
    $probeGraphics.Dispose()
    if ($scale -le 0) { $scale = 1.0 }

    $form.ClientSize = New-Object System.Drawing.Size -ArgumentList `
        ([int][Math]::Round($logicalWidth * $scale)), ([int][Math]::Round($logicalHeight * $scale))

    $fontFamily = 'Microsoft YaHei UI'
    $installed = (New-Object System.Drawing.Text.InstalledFontCollection).Families | ForEach-Object { $_.Name }
    if ($installed -notcontains $fontFamily) { $fontFamily = 'Segoe UI' }

    function New-UiFont([double]$sizePixels, [System.Drawing.FontStyle]$style = [System.Drawing.FontStyle]::Regular) {
        return New-Object System.Drawing.Font($fontFamily, [single]($sizePixels * $scale), $style, [System.Drawing.GraphicsUnit]::Pixel)
    }

    $fonts = @{
        Title     = New-UiFont 25 ([System.Drawing.FontStyle]::Bold)
        Subtitle  = New-UiFont 12.5
        Chip      = New-UiFont 11.5
        CardName  = New-UiFont 15 ([System.Drawing.FontStyle]::Bold)
        CardDesc  = New-UiFont 11.5
        Badge     = New-UiFont 10
        Button    = New-UiFont 13.5 ([System.Drawing.FontStyle]::Bold)
        Link      = New-UiFont 11.5
        Status    = New-UiFont 11
        AutoTitle = New-UiFont 11.5
        AutoDesc  = New-UiFont 9.5
        Hint      = New-UiFont 10
    }

    $brushes = @{
        Bg        = New-Object System.Drawing.SolidBrush($C.Bg)
        Card      = New-Object System.Drawing.SolidBrush($C.Card)
        CardHover = New-Object System.Drawing.SolidBrush($C.CardHover)
        CardSel   = New-Object System.Drawing.SolidBrush($C.CardSel)
        Text      = New-Object System.Drawing.SolidBrush($C.Text)
        Muted     = New-Object System.Drawing.SolidBrush($C.Muted)
        Faint     = New-Object System.Drawing.SolidBrush($C.Faint)
        Accent    = New-Object System.Drawing.SolidBrush($C.Accent)
        AccentLo  = New-Object System.Drawing.SolidBrush($C.AccentLo)
        ChipBg    = New-Object System.Drawing.SolidBrush($C.ChipBg)
        Ok        = New-Object System.Drawing.SolidBrush($C.Ok)
        Error     = New-Object System.Drawing.SolidBrush($C.Error)
        White     = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
        ButtonHov = New-Object System.Drawing.SolidBrush($C.ButtonHov)
    }

    # ------------------------------------------------------------------
    #  状态
    # ------------------------------------------------------------------
    $state = @{
        Selected       = 'Optimized'
        Current        = $null
        HoverCard      = -1
        HoverApply     = $false
        HoverRefresh   = $false
        HoverAutostart = $false
        Autostart      = $false
        AutostartBusy  = $false
        AutostartStale = $false
        Busy           = $false
        Touched        = $false
        Exiting        = $false
        BalloonShown   = $false
        Status         = '正在读取当前模式…'
        StatusKind     = 'info'
    }

    function Update-AutostartState {
        <#
            同步「开机自启」状态。
            AutostartStale：任务还在，但指向的是别处（程序目录被移动过），
            这时勾选框显示为未勾选，点一下就会按当前位置重建任务。
        #>
        if (-not $ScriptPath) {
            $state.AutostartStale = $false
            $state.Autostart = Get-DellPowerModeAutostart
            return
        }
        $state.AutostartStale = Test-DellPowerModeAutostartStale -ScriptPath $ScriptPath
        $state.Autostart = Get-DellPowerModeAutostart -ScriptPath $ScriptPath
    }

    $catalog = @(Get-PowerModeCatalog)
    $model = Get-DellSystemModel
    Update-AutostartState

    $trayIcon = $null
    $trayMenu = $null
    $modeMenuItems = @{}
    $currentMenuItem = $null
    $autostartMenuItem = $null
    $showTimer = $null
    $appContext = $null

    # ------------------------------------------------------------------
    #  绘制辅助
    # ------------------------------------------------------------------
    function Get-RoundedPath([single]$x, [single]$y, [single]$w, [single]$h, [single]$radius) {
        $path = New-Object System.Drawing.Drawing2D.GraphicsPath
        if ($radius -le 0) {
            $path.AddRectangle((New-Object System.Drawing.RectangleF($x, $y, $w, $h)))
            return $path
        }
        $d = $radius * 2
        $path.AddArc($x, $y, $d, $d, 180, 90)
        $path.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
        $path.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
        $path.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
        $path.CloseFigure()
        return $path
    }

    function Draw-RoundRect($g, $brush, [single]$x, [single]$y, [single]$w, [single]$h, [single]$radius, $pen) {
        $path = Get-RoundedPath ($x * $scale) ($y * $scale) ($w * $scale) ($h * $scale) ($radius * $scale)
        if ($brush) { $g.FillPath($brush, $path) }
        if ($pen) { $g.DrawPath($pen, $path) }
        $path.Dispose()
    }

    function Draw-Text($g, [string]$text, $font, $brush, [single]$x, [single]$y, [single]$w, [single]$h,
                       $align = [System.Drawing.StringAlignment]::Near,
                       $valign = [System.Drawing.StringAlignment]::Center) {
        $format = New-Object System.Drawing.StringFormat
        $format.Alignment = $align
        $format.LineAlignment = $valign
        $format.Trimming = [System.Drawing.StringTrimming]::EllipsisCharacter
        $format.FormatFlags = [System.Drawing.StringFormatFlags]::NoWrap
        $rect = New-Object System.Drawing.RectangleF(
            [single]($x * $scale), [single]($y * $scale),
            [single]($w * $scale), [single]($h * $scale))
        $g.DrawString($text, $font, $brush, $rect, $format)
        $format.Dispose()
    }

    function Get-CardTop([int]$index) {
        return [single]($cardTop + $index * ($cardH + $cardGap))
    }

    # ------------------------------------------------------------------
    #  绘制
    # ------------------------------------------------------------------
    $render = {
        param($g)

        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
        $g.Clear($C.Bg)

        Draw-Text $g 'Dell 电源模式' $fonts.Title $brushes.Text 28 18 300 34 ([System.Drawing.StringAlignment]::Near)
        Draw-Text $g ("Dell Optimizer · {0}" -f $model) $fonts.Subtitle $brushes.Muted 29 52 300 18 ([System.Drawing.StringAlignment]::Near)

        # 当前模式标签
        $currentLabel = '未知'
        if ($state.Current) {
            $entry = Get-PowerModeByToken -Token $state.Current
            if ($entry) { $currentLabel = $entry.Label }
        }
        $chipText = '当前：' + $currentLabel
        $chipSize = $g.MeasureString($chipText, $fonts.Chip)
        $chipW = [Math]::Max(84, [int]($chipSize.Width / $scale) + 26)
        $chipX = 452 - $chipW
        Draw-RoundRect $g $brushes.ChipBg $chipX 26 $chipW 28 14 $null
        Draw-Text $g $chipText $fonts.Chip $brushes.Accent $chipX 26 $chipW 28 ([System.Drawing.StringAlignment]::Center)

        # 模式卡片
        for ($i = 0; $i -lt $catalog.Count; $i++) {
            $mode = $catalog[$i]
            $top = Get-CardTop $i
            $selected = ($state.Selected -eq $mode.Token)
            $isCurrent = ($state.Current -eq $mode.Token)
            $hovered = ($state.HoverCard -eq $i)

            $fill = $brushes.Card
            if ($selected) { $fill = $brushes.CardSel }
            elseif ($hovered) { $fill = $brushes.CardHover }

            $borderColor = $C.Border
            $borderWidth = 1.0
            if ($selected) { $borderColor = $C.Accent; $borderWidth = 1.6 }
            elseif ($hovered) { $borderColor = $C.BorderHov }

            $pen = New-Object System.Drawing.Pen($borderColor, [single]($borderWidth * $scale))
            Draw-RoundRect $g $fill $cardX $top $cardW $cardH 10 $pen
            $pen.Dispose()

            if ($selected) {
                Draw-RoundRect $g $brushes.Accent ($cardX + 1) ($top + 16) 4 ($cardH - 32) 2 $null
            }

            $cx = ($cardX + 40) * $scale
            $cy = ($top + $cardH / 2) * $scale
            $radius = 9 * $scale
            $radioPen = New-Object System.Drawing.Pen($(if ($selected) { $C.Accent } else { $C.Radio }), [single](1.6 * $scale))
            $g.DrawEllipse($radioPen, [single]($cx - $radius), [single]($cy - $radius), [single]($radius * 2), [single]($radius * 2))
            $radioPen.Dispose()
            if ($selected) {
                $inner = 4.6 * $scale
                $g.FillEllipse($brushes.Accent, [single]($cx - $inner), [single]($cy - $inner), [single]($inner * 2), [single]($inner * 2))
            }

            Draw-Text $g $mode.Label $fonts.CardName $brushes.Text ($cardX + 60) ($top + 16) ($cardW - 150) 22 ([System.Drawing.StringAlignment]::Near)
            Draw-Text $g $mode.Description $fonts.CardDesc $brushes.Muted ($cardX + 60) ($top + 41) ($cardW - 90) 18 ([System.Drawing.StringAlignment]::Near)

            if ($isCurrent) {
                $badgeW = 46
                $badgeX = $cardX + $cardW - $badgeW - 16
                Draw-RoundRect $g $brushes.ChipBg $badgeX ($top + 26) $badgeW 24 12 $null
                Draw-Text $g '当前' $fonts.Badge $brushes.Accent $badgeX ($top + 26) $badgeW 24 ([System.Drawing.StringAlignment]::Center)
            }
        }

        # 状态文字
        $statusBrush = $brushes.Muted
        if ($state.StatusKind -eq 'ok') { $statusBrush = $brushes.Ok }
        elseif ($state.StatusKind -eq 'error') { $statusBrush = $brushes.Error }
        Draw-Text $g $state.Status $fonts.Status $statusBrush 28 440 300 20 ([System.Drawing.StringAlignment]::Near)

        # 刷新按钮
        if ($state.HoverRefresh) {
            Draw-RoundRect $g $brushes.ButtonHov 20 462 88 34 8 $null
        }
        Draw-Text $g '刷新' $fonts.Link $brushes.Muted 28 462 72 34 ([System.Drawing.StringAlignment]::Center)

        # 应用按钮
        $buttonBrush = $brushes.Accent
        if ($state.Busy) { $buttonBrush = $brushes.AccentLo }
        elseif ($state.HoverApply) { $buttonBrush = New-Object System.Drawing.SolidBrush($C.AccentHi) }
        Draw-RoundRect $g $buttonBrush 340 460 112 40 9 $null
        if ($state.HoverApply -and -not $state.Busy) { $buttonBrush.Dispose() }
        Draw-Text $g $(if ($state.Busy) { '正在应用…' } else { '应用' }) $fonts.Button $brushes.White 340 460 112 40 ([System.Drawing.StringAlignment]::Center)

        # 分隔线
        $dividerPen = New-Object System.Drawing.Pen($C.Divider, [single](1 * $scale))
        $g.DrawLine($dividerPen, [single](28 * $scale), [single](512 * $scale), [single](452 * $scale), [single](512 * $scale))
        $dividerPen.Dispose()

        # 开机自启
        $boxX = 28; $boxY = 524; $boxSize = 20
        $checked = [bool]$state.Autostart
        if ($checked) {
            Draw-RoundRect $g $brushes.Accent $boxX $boxY $boxSize $boxSize 5 $null
            $checkPen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, [single](2.2 * $scale))
            $checkPen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
            $checkPen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
            $g.DrawLine($checkPen,
                [single](($boxX + 5.2) * $scale), [single](($boxY + 10.2) * $scale),
                [single](($boxX + 8.8) * $scale), [single](($boxY + 14) * $scale))
            $g.DrawLine($checkPen,
                [single](($boxX + 8.8) * $scale), [single](($boxY + 14) * $scale),
                [single](($boxX + 15.2) * $scale), [single](($boxY + 6.2) * $scale))
            $checkPen.Dispose()
        }
        else {
            $boxPen = New-Object System.Drawing.Pen($(if ($state.HoverAutostart -or $state.AutostartBusy) { $C.Accent } else { $C.Radio }), [single](1.4 * $scale))
            Draw-RoundRect $g $brushes.White $boxX $boxY $boxSize $boxSize 5 $boxPen
            $boxPen.Dispose()
        }

        Draw-Text $g '开机自启' $fonts.AutoTitle $brushes.Text 58 518 240 22 ([System.Drawing.StringAlignment]::Near)
        $autostartText = '登录 Windows 后自动在通知区域运行'
        if ($state.AutostartBusy) { $autostartText = '正在设置…' }
        elseif ($state.AutostartStale) { $autostartText = '指向旧位置，点击勾选框可修复' }
        elseif ($checked) { $autostartText = '已开启：登录后在通知区域自动运行' }
        $autostartBrush = $(if ($state.AutostartStale) { $brushes.Error } else { $brushes.Muted })
        Draw-Text $g $autostartText $fonts.AutoDesc $autostartBrush 58 541 350 16 ([System.Drawing.StringAlignment]::Near)

        # 底部说明
        Draw-Text $g '关闭窗口后仍在通知区域运行 · 右键托盘图标可退出' $fonts.Hint $brushes.Faint 28 576 424 16 ([System.Drawing.StringAlignment]::Near)
    }

    $canvas.Add_Paint({
        param($sender, $e)
        $render.Invoke($e.Graphics)
    })

    # ------------------------------------------------------------------
    #  行为
    # ------------------------------------------------------------------
    function Set-UiStatus([string]$text, [string]$kind = 'info') {
        $state.Status = $text
        $state.StatusKind = $kind
        $canvas.Invalidate()
    }

    function Sync-TrayMenu {
        if (-not $trayIcon) { return }
        $label = '未知'
        if ($state.Current) {
            $entry = Get-PowerModeByToken -Token $state.Current
            if ($entry) { $label = $entry.Label }
        }
        $trayIcon.Text = ('Dell 电源模式：{0}' -f $label)
        if ($currentMenuItem) { $currentMenuItem.Text = ('当前：{0}' -f $label) }
        foreach ($key in $modeMenuItems.Keys) {
            $modeMenuItems[$key].Checked = ($key -eq $state.Current)
        }
        if ($autostartMenuItem) {
            $autostartMenuItem.Checked = [bool]$state.Autostart
            if ($state.AutostartStale) { $autostartMenuItem.Text = '开机自启（指向旧位置，点此修复）' }
            else { $autostartMenuItem.Text = '开机自启' }
        }
    }

    function Update-CurrentMode([switch]$Quiet) {
        $result = Get-DellThermalMode
        if ($result.Ok) {
            $state.Current = $result.Token
            if (-not $state.Touched) { $state.Selected = $result.Token }
            if (-not $Quiet) { Set-UiStatus ("已刷新：当前为「{0}」" -f $result.Label) 'ok' }
            $canvas.Invalidate()
            Sync-TrayMenu
            return $true
        }
        else {
            $state.Current = $null
            $short = ($result.Message -split "`r?`n")[0]
            Set-UiStatus ("读取失败：" + $short) 'error'
            $canvas.Invalidate()
            Sync-TrayMenu
            return $false
        }
    }

    function Show-Panel {
        if ($state.Exiting) { return }
        if (-not $form.Visible) { $form.Show() }
        if ($form.WindowState -ne [System.Windows.Forms.FormWindowState]::Normal) {
            $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
        }
        $form.Activate()
        $form.BringToFront()
    }

    function Exit-App {
        if ($state.Exiting) { return }
        $state.Exiting = $true
        try { if ($showTimer) { $showTimer.Stop(); $showTimer.Dispose() } } catch { }
        try { if ($trayIcon) { $trayIcon.Visible = $false; $trayIcon.Dispose() } } catch { }
        try { $form.Close() } catch { }
        try { if ($appContext) { $appContext.ExitThread() } } catch { }
    }

    function Toggle-Autostart {
        if ($state.AutostartBusy) { return }
        $target = -not $state.Autostart
        $state.AutostartBusy = $true
        if ($target) { Set-UiStatus '正在开启开机自启…' 'info' } else { Set-UiStatus '正在关闭开机自启…' 'info' }
        $canvas.Invalidate()
        [System.Windows.Forms.Application]::DoEvents()

        $failure = $null
        try {
            [void](Set-DellPowerModeAutostart -Enabled $target -ScriptPath $ScriptPath -CliPath $CliPath)
            Update-AutostartState
            if ($state.Autostart) {
                Set-UiStatus '已开启开机自启：登录后在通知区域自动运行' 'ok'
            }
            else {
                Set-UiStatus '已关闭开机自启' 'info'
            }
        }
        catch {
            $failure = $_.Exception.Message
            Set-UiStatus ('设置开机自启失败：' + (($failure -split "`r?`n")[0])) 'error'
        }
        finally {
            $state.AutostartBusy = $false
            $canvas.Invalidate()
            Sync-TrayMenu
        }

        if ($failure -and -not $NoDialogs) {
            [void][System.Windows.Forms.MessageBox]::Show(
                $form,
                ("无法修改开机自启。`r`n`r`n{0}" -f $failure),
                'Dell 电源模式',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning)
        }
    }

    function Invoke-Apply {
        if ($state.Busy) { return }
        $mode = Get-PowerModeByToken -Token $state.Selected
        if (-not $mode) { return }

        if ($state.Current -eq $mode.Token) {
            Set-UiStatus ("当前已经是「{0}」模式" -f $mode.Label) 'info'
            Sync-TrayMenu
            return
        }

        $state.Busy = $true
        Set-UiStatus ("正在切换到「{0}」…" -f $mode.Label) 'info'
        $canvas.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        $canvas.Invalidate()
        [System.Windows.Forms.Application]::DoEvents()

        $failure = $null
        try {
            $result = Set-DellThermalMode -Mode $mode.Token
            if ($result.Ok) {
                $state.Current = $result.Token
                $text = "已切换到「{0}」模式" -f $mode.Label
                if ($result.RebootRequired) { $text = $text + '（重启后生效）' }
                Set-UiStatus $text 'ok'
            }
            else {
                $failure = $result.Message
                Set-UiStatus ("切换失败：" + (($failure -split "`r?`n")[0])) 'error'
            }
        }
        catch {
            $failure = $_.Exception.Message
            Set-UiStatus ("切换失败：" + (($failure -split "`r?`n")[0])) 'error'
        }
        finally {
            $state.Busy = $false
            $canvas.Cursor = [System.Windows.Forms.Cursors]::Default
            $canvas.Invalidate()
            Sync-TrayMenu
        }

        if ($failure -and -not $NoDialogs) {
            [void][System.Windows.Forms.MessageBox]::Show(
                $form,
                ("无法切换电源模式。`r`n`r`n{0}" -f $failure),
                'Dell 电源模式',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning)
        }
    }

    function Apply-FromTray([string]$token) {
        if (-not $token) { return }
        $state.Selected = $token
        $state.Touched = $true
        Invoke-Apply
        Sync-TrayMenu
    }

    function Get-HoveredCard([int]$x, [int]$y) {
        if ($x -lt $cardX -or $x -gt ($cardX + $cardW)) { return -1 }
        for ($i = 0; $i -lt $catalog.Count; $i++) {
            $top = Get-CardTop $i
            if ($y -ge $top -and $y -le ($top + $cardH)) { return $i }
        }
        return -1
    }

    $canvas.Add_MouseMove({
        param($sender, $e)
        $lx = [int]($e.X / $scale)
        $ly = [int]($e.Y / $scale)

        $card = Get-HoveredCard $lx $ly
        $apply = ($lx -ge 340 -and $lx -le 452 -and $ly -ge 460 -and $ly -le 500)
        $refresh = ($lx -ge 20 -and $lx -le 108 -and $ly -ge 462 -and $ly -le 496)
        $autostart = ($lx -ge 20 -and $lx -le 360 -and $ly -ge 512 -and $ly -le 566)

        $changed = $false
        if ($card -ne $state.HoverCard) { $state.HoverCard = $card; $changed = $true }
        if ($apply -ne $state.HoverApply) { $state.HoverApply = $apply; $changed = $true }
        if ($refresh -ne $state.HoverRefresh) { $state.HoverRefresh = $refresh; $changed = $true }
        if ($autostart -ne $state.HoverAutostart) { $state.HoverAutostart = $autostart; $changed = $true }

        if ($apply -or $refresh -or $autostart -or $card -ge 0) {
            $sender.Cursor = [System.Windows.Forms.Cursors]::Hand
        }
        else {
            $sender.Cursor = [System.Windows.Forms.Cursors]::Default
        }

        if ($changed) { $sender.Invalidate() }
    })

    $canvas.Add_MouseLeave({
        param($sender, $e)
        $state.HoverCard = -1
        $state.HoverApply = $false
        $state.HoverRefresh = $false
        $state.HoverAutostart = $false
        $sender.Invalidate()
    })

    $canvas.Add_MouseClick({
        param($sender, $e)
        $lx = [int]($e.X / $scale)
        $ly = [int]($e.Y / $scale)

        if ($lx -ge 340 -and $lx -le 452 -and $ly -ge 460 -and $ly -le 500) {
            Invoke-Apply
            return
        }
        if ($lx -ge 20 -and $lx -le 108 -and $ly -ge 462 -and $ly -le 496) {
            Set-UiStatus '正在读取…' 'info'
            [System.Windows.Forms.Application]::DoEvents()
            Update-CurrentMode
            return
        }
        if ($lx -ge 20 -and $lx -le 360 -and $ly -ge 512 -and $ly -le 566) {
            Toggle-Autostart
            return
        }

        $card = Get-HoveredCard $lx $ly
        if ($card -ge 0) {
            $state.Selected = $catalog[$card].Token
            $state.Touched = $true
            Set-UiStatus ("已选择「{0}」，点击「应用」生效" -f $catalog[$card].Label) 'info'
        }
    })

    $form.Add_KeyDown({
        param($sender, $e)
        $index = -1
        for ($i = 0; $i -lt $catalog.Count; $i++) {
            if ($catalog[$i].Token -eq $state.Selected) { $index = $i; break }
        }
        switch ($e.KeyCode) {
            'Up'    { if ($index -gt 0) { $state.Selected = $catalog[$index - 1].Token; $state.Touched = $true; $canvas.Invalidate() }; $e.Handled = $true }
            'Down'  { if ($index -ge 0 -and $index -lt $catalog.Count - 1) { $state.Selected = $catalog[$index + 1].Token; $state.Touched = $true; $canvas.Invalidate() }; $e.Handled = $true }
            'Enter' { Invoke-Apply; $e.Handled = $true }
            'F5'    { Update-CurrentMode; $e.Handled = $true }
            'Escape' { $form.Hide(); $e.Handled = $true }
        }
    })

    $form.Add_Shown({
        if (Update-CurrentMode -Quiet) {
            Set-UiStatus '选择模式后点击「应用」' 'info'
        }
        $form.Activate()
    })

    $form.Add_FormClosing({
        param($sender, $e)
        if ($state.Exiting) { return }
        $e.Cancel = $true
        $form.Hide()
        if (-not $state.BalloonShown -and $trayIcon) {
            $state.BalloonShown = $true
            try {
                $trayIcon.ShowBalloonTip(3000, 'Dell 电源模式',
                    '程序已转入通知区域，双击图标可重新打开面板。',
                    [System.Windows.Forms.ToolTipIcon]::Info)
            }
            catch { }
        }
    })

    $form.Add_FormClosed({
        foreach ($brush in $brushes.Values) { try { $brush.Dispose() } catch { } }
        foreach ($font in $fonts.Values) { try { $font.Dispose() } catch { } }
    })

    # ------------------------------------------------------------------
    #  预览渲染（开发 / 文档用）
    # ------------------------------------------------------------------
    if ($PreviewPath) {
        $state.Exiting = $true
        if ($PreviewAutostart) { $state.Autostart = $true }
        $state.Current = $PreviewCurrent
        $entry = Get-PowerModeByToken -Token $PreviewCurrent
        if ($entry) {
            $state.Selected = $PreviewCurrent
            $state.Status = '选择模式后点击「应用」'
            $state.StatusKind = 'info'
        }
        $form.Show()
        [System.Windows.Forms.Application]::DoEvents()
        $bitmap = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bitmap, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bitmap.Save($PreviewPath, [System.Drawing.Imaging.ImageFormat]::Png)
        $bitmap.Dispose()
        $form.Close()
        $form.Dispose()
        return
    }

    # ------------------------------------------------------------------
    #  单实例
    # ------------------------------------------------------------------
    $mutex = $null
    $acquired = $true
    try {
        $mutex = New-Object System.Threading.Mutex -ArgumentList $false, 'Local\DellPowerModeTray'
        $acquired = $mutex.WaitOne(0)
    }
    catch {
        $acquired = $true
    }

    if (-not $acquired) {
        if (-not $TrayOnly) { Send-DellPowerModeShowRequest }
        try { if ($mutex) { $mutex.Dispose() } } catch { }
        $form.Dispose()
        return
    }

    $dataDir = Get-DellPowerModeDataDir
    $markerPath = Join-Path $dataDir 'tray.pid'
    try {
        if (-not (Test-Path -LiteralPath $dataDir)) {
            New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
        }
        Set-Content -LiteralPath $markerPath -Value $PID -Encoding ASCII
    }
    catch {
        # 数据目录不可写时不影响托盘，只是无法跨进程唤起面板。
    }

    # ------------------------------------------------------------------
    #  托盘图标与菜单
    # ------------------------------------------------------------------
    $trayIcon = New-Object System.Windows.Forms.NotifyIcon
    if ($form.Icon) { $trayIcon.Icon = $form.Icon }
    else { $trayIcon.Icon = [System.Drawing.SystemIcons]::Application }
    $trayIcon.Text = 'Dell 电源模式'

    $trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
    $trayMenu.ShowImageMargin = $false

    $headerItem = New-Object System.Windows.Forms.ToolStripMenuItem -ArgumentList 'Dell 电源模式'
    $headerItem.Enabled = $false
    [void]$trayMenu.Items.Add($headerItem)

    $currentMenuItem = New-Object System.Windows.Forms.ToolStripMenuItem -ArgumentList '当前：未知'
    $currentMenuItem.Enabled = $false
    [void]$trayMenu.Items.Add($currentMenuItem)

    [void]$trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    foreach ($item in $catalog) {
        $menuItem = New-Object System.Windows.Forms.ToolStripMenuItem
        $menuItem.Text = ('{0}（{1}）' -f $item.Label, $item.English)
        $menuItem.Tag = $item.Token
        $menuItem.Add_Click({
            param($menuSender, $menuEvent)
            Apply-FromTray ([string]$menuSender.Tag)
        })
        [void]$trayMenu.Items.Add($menuItem)
        $modeMenuItems[$item.Token] = $menuItem
    }

    [void]$trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $openItem = New-Object System.Windows.Forms.ToolStripMenuItem -ArgumentList '打开面板…'
    $openItem.Add_Click({ Show-Panel })
    [void]$trayMenu.Items.Add($openItem)

    $autostartMenuItem = New-Object System.Windows.Forms.ToolStripMenuItem -ArgumentList '开机自启'
    $autostartMenuItem.Add_Click({
        Update-AutostartState
        Toggle-Autostart
    })
    [void]$trayMenu.Items.Add($autostartMenuItem)

    [void]$trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $exitItem = New-Object System.Windows.Forms.ToolStripMenuItem -ArgumentList '退出'
    $exitItem.Add_Click({ Exit-App })
    [void]$trayMenu.Items.Add($exitItem)

    $trayIcon.ContextMenuStrip = $trayMenu
    $trayIcon.Add_MouseClick({
        param($sender, $e)
        if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Show-Panel }
    })
    $trayIcon.Add_DoubleClick({ Show-Panel })
    $trayIcon.Visible = $true

    $trayMenu.Add_Opening({
        param($sender, $e)
        Update-AutostartState
        Sync-TrayMenu
    })

    Sync-TrayMenu

    # ------------------------------------------------------------------
    #  跨进程「显示面板」请求
    # ------------------------------------------------------------------
    $showTimer = New-Object System.Windows.Forms.Timer
    $showTimer.Interval = 400
    $showTimer.Add_Tick({
        $request = Join-Path (Get-DellPowerModeDataDir) 'show.request'
        if (Test-Path -LiteralPath $request) {
            Remove-Item -LiteralPath $request -Force -ErrorAction SilentlyContinue
            Show-Panel
        }
    })
    $showTimer.Start()

    if ($TrayOnly) {
        # 开机自启时窗口不显示，先把当前模式读出来，托盘提示才是准确的。
        [void](Update-CurrentMode -Quiet)
    }

    # ------------------------------------------------------------------
    #  消息循环
    # ------------------------------------------------------------------
    $appContext = New-Object System.Windows.Forms.ApplicationContext
    $appContext.MainForm = $form

    if (-not $TrayOnly) {
        $form.Show()
    }

    try {
        [System.Windows.Forms.Application]::Run($appContext)
    }
    finally {
        try { if ($showTimer) { $showTimer.Stop(); $showTimer.Dispose() } } catch { }
        try { if ($trayIcon) { $trayIcon.Visible = $false; $trayIcon.Dispose() } } catch { }
        Remove-Item -LiteralPath $markerPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $dataDir 'show.request') -Force -ErrorAction SilentlyContinue
        try { if ($mutex) { $mutex.ReleaseMutex(); $mutex.Dispose() } } catch { }
        try { $form.Dispose() } catch { }
    }
}
