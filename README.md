<<<<<<< HEAD
# Dell 电源模式切换器

切换 **Dell Optimizer 电源（散热）模式** 的小工具：优化 / 冷却 / 安静 / 超强性能。
带图形面板，也会常驻**通知区域（任务栏托盘）**；可以设置**开机自启**，登录后自动在托盘待命。

![界面预览](docs/preview.png)

它调用 Dell 预装的官方命令行工具 `do-cli.exe`，不修改注册表、不动 BIOS、不装驱动，也不替换 Dell 的任何文件。

---

## 快速开始

1. 双击 **`Dell 电源模式.lnk`**（或 `启动Dell电源模式.cmd`）。
2. 弹出 UAC 时点「是」——只有第一次启动需要，开机自启的托盘不弹 UAC。
3. 在面板里选择模式 → 点「应用」。
4. 点窗口右上角关闭时，程序不会退出，而是**缩到通知区域**继续运行；右键托盘图标可以随时切换模式或退出。

想开机自动常驻：在面板底部勾选 **「开机自启」** 即可。

---

## 四种模式

| 模式 | do-cli 值 | 说明 |
| --- | --- | --- |
| 优化（默认） | `Optimized` | 自动平衡性能、散热与风扇噪音 |
| 冷却 | `Cool` | 风扇更积极，机身更凉爽，噪音略增 |
| 安静 | `Quiet` | 降低风扇转速，更安静，机身温度略高 |
| 超强性能 | `Ultra` | 释放最高性能，风扇噪音与温度最高 |

「超强性能」在不同版本中枚举值可能是 `Ultra` 或 `Ultra Performance`，工具会先试 `Ultra`，被拒绝后自动换 `Ultra Performance` 重试。

---

## 通知区域常驻

程序运行期间托盘里始终有一个蓝色电源图标：

- **左键单击 / 双击**：打开面板
- **右键菜单**：
  - 当前模式（只读）
  - 直接切换四种模式（打勾表示当前生效）
  - 打开面板…
  - 开机自启（勾选开关）
  - 退出
- 鼠标悬停可看到当前模式提示

程序是**单实例**的：托盘已在运行时，再双击快捷方式不会启动第二个进程，只会把已有面板叫出来（通过 `%LOCALAPPDATA%\DellPowerMode\show.request` 跨进程通知，不需要再点 UAC）。

## 开机自启

面板底部的「开机自启」勾选框会在 Windows 计划任务里创建/删除一个任务：

- 任务名：`Dell Power Mode Tray`
- 触发：当前用户登录时
- 权限：**最高权限（管理员）**，所以登录时**不会弹 UAC**
- 动作：`powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "<程序路径>" -Tray`

为什么用计划任务而不是注册表 `Run` 键：`do-cli.exe` 必须管理员权限，`Run` 键启动每次都会弹 UAC，而「登录时运行 + 最高权限」的计划任务可以静默提权。

关闭方式：面板里取消勾选，或托盘菜单里取消「开机自启」，或手动删除该计划任务。

> **移动过程序目录？** 任务里存的是绝对路径，移动后会指向旧位置。双击目录里的 **`修复开机自启.cmd`** 即可按当前位置重建任务（会自动请求一次 UAC）。详见下面「常见问题」。

---

## 命令行用法

在**管理员** PowerShell 中执行（控制台命令需要管理员；图形界面的托盘不需要每次提权）：

```powershell
cd "C:\Application\dell-power-mode"

# 查看当前模式
powershell -ExecutionPolicy Bypass -File .\DellOptimizerPowerMode.ps1 -Status

# 列出全部模式，并标出当前模式
powershell -ExecutionPolicy Bypass -File .\DellOptimizerPowerMode.ps1 -List

# 切换模式（中英文都行）
powershell -ExecutionPolicy Bypass -File .\DellOptimizerPowerMode.ps1 -Mode 安静
powershell -ExecutionPolicy Bypass -File .\DellOptimizerPowerMode.ps1 -Mode Cool
powershell -ExecutionPolicy Bypass -File .\DellOptimizerPowerMode.ps1 -Mode Ultra

# 图形界面 / 仅托盘
powershell -ExecutionPolicy Bypass -File .\DellOptimizerPowerMode.ps1 -Gui
powershell -ExecutionPolicy Bypass -File .\DellOptimizerPowerMode.ps1 -Tray
```

参数：

| 参数 | 说明 |
| --- | --- |
| `-Status` | 显示当前模式（默认行为） |
| `-List` | 列出所有模式及当前模式 |
| `-Mode <值>` | 切换模式，可写 优化/冷却/安静/超强性能 或 Optimized/Cool/Quiet/Ultra |
| `-Gui` | 打开图形界面（非管理员时自动请求 UAC） |
| `-Tray` | 只启动通知区域图标（开机自启使用的模式） |
| `-Diagnose` | 打印 do-cli 原始输出，排错用（加 `-All` 可导出全部设置） |
| `-CliPath <路径>` | 手动指定 `do-cli.exe`（默认自动查找） |
| `-NoElevate` | 调试用，不自动提权 |

退出码：`0` 成功，`1` 失败，`10` 需要管理员权限。

---

## 常见问题

**每次启动都弹 UAC？**
只有「手动启动」才需要。勾选开机自启后，登录时由计划任务以最高权限静默启动，不会弹 UAC。

**怎么彻底退出？**
右键托盘图标 →「退出」。点窗口的 × 只是收进托盘。

**把程序目录移动到别处之后，开机自启还有效吗？**
计划任务里存的是启动那一刻的**绝对路径**，所以移动目录后旧任务会指向已经不存在的文件——登录时静默失败，托盘不会出现。
从新位置打开面板后，勾选框会显示为**未勾选**，下面用红字提示「指向旧位置（程序被移动过），点击勾选框可修复」，托盘菜单也会变成「开机自启（指向旧位置，点此修复）」；**点一下勾选框**就会按当前位置重建任务。
如果旧位置的实例还在运行（它内存里记着旧路径，点勾选会报「找不到程序文件」），先用任务管理器结束那个 `powershell.exe`，再从新位置启动。

不想进面板也可以直接双击 **`修复开机自启.cmd`**：它会提权、结束还指向旧路径的残留实例、按当前目录重建任务，并立刻拉一次托盘验证。

**提示「读取失败：需要管理员权限」**
用快捷方式启动（会提权），或在管理员终端运行。

**提示「Dell Optimizer 服务未运行」**
`Dell Optimizer` 的后台服务（`DellTechHub` / `DellClientManagementService`）被停用了。到「服务」里启动，或重启电脑。

**提示「该设置是只读的」/「需要许可证」**
机器型号不支持该散热模式，或设置被 BIOS / IT 策略（Dell Optimizer 的锁定功能）锁住了。

**改了之后风扇没变化？**
部分机型会把散热模式与 Windows 电源滑块联动（`SystemPowerConfiguration.SyncThermalModeAndWindowsPowerSlider`）。在 Dell Optimizer 里关闭联动后再试；另外插电/电池状态下策略可能不同。

**日志在哪？**
`%LOCALAPPDATA%\DellPowerMode\power-mode.log`（切换记录、错误码、自动发现设置名的记录）。

---

## 文件说明

```
dell-power-mode/
├─ DellOptimizerPowerMode.ps1   入口：参数解析、提权、控制台输出
├─ 启动Dell电源模式.cmd          双击启动（会请求 UAC）
├─ 修复开机自启.cmd              目录移动后重建开机自启任务（会请求 UAC）
├─ Dell 电源模式.lnk             带图标的快捷方式
├─ lib/
│  ├─ PowerMode.Core.ps1        调用 do-cli、解析输出、错误码翻译
│  ├─ PowerMode.Startup.ps1     开机自启（计划任务）、单实例辅助
│  └─ PowerMode.Gui.ps1         自绘界面 + 通知区域托盘 + 消息循环
├─ tools/
│  └─ Fix-Autostart.ps1         修复工具本体：按脚本所在位置重建计划任务
├─ assets/power-mode.ico        图标
├─ docs/preview.png             界面截图
└─ README.md
```

## 实现原理

```
DellOptimizerPowerMode.ps1  (以管理员身份运行)
        │
        ├─ 窗口模式：显示面板 + 托盘图标
        └─ 托盘模式：只显示托盘图标（开机自启）
                │
                ▼
C:\Program Files\Dell\DellOptimizer\do-cli.exe
        ├─ /get      -name=SystemPowerConfiguration.ThermalMode
        └─ /configure -name=SystemPowerConfiguration.ThermalMode -value=<模式>
```

读取时解析 `do-cli` 输出中的 `Value:` 行；设置时以退出码判断结果（`0` 成功、`2` 需重启、`3` 只读、`7` 服务未运行等）。若遇到版本差异导致设置名失效，会自动用 `/get` 的完整输出寻找 `*ThermalMode` 再重试。

## 系统要求

- Windows 10 / 11
- 已安装 **Dell Optimizer 6.x**（提供 `do-cli.exe`）
- Windows PowerShell 5.1（系统自带）

> 如果 `do-cli.exe` 不在默认路径，用 `-CliPath` 指定，或设置环境变量 `DO_CLI_PATH`。
=======
# dell-optimizer-simple-comtrol
>>>>>>> da797cfb42bc84208d7d5640d316a215d1f8144b
