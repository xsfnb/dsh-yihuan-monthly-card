# 《异环》月卡登录奖励（异晶开采凭证）

本技能记录这台 Windows 电脑上已经成功过的每日登录领奖路径，并附带上机可复用的提权输入脚本。目标是从启动器进入游戏，直到画面出现可核验的「获得物品」凭证；若用户要求完整收尾，再退出游戏、关闭启动器并清理临时提权进程。

## 先判断是否应该操作

- 只在用户明确要求领取、复现或排查这套流程时操作桌面。技能被加载本身不代表授权重复领奖。
- **当天已经领取过时不要再次操作领奖。** 用户说“今天已经领取过了”，或上下文已出现成功凭证时，不重新进游戏尝试第二次；如实说明该日只能按实际状态汇报，不把历史成功说成刚发生。只写插件、查资料或做验收时无需启动游戏。
- 不读取、不记录、不转发游戏账号、令牌、`Config.ini` 中的账号信息。只保留流程、通用窗口定位与输入代码。
- 不绕过 UAC。提权进程只做本机的窗口检查、截图和用户要求的输入，不读写游戏文件。

## 随技能提供的资源

以下文件在本技能的 `assets` 资源目录（`resourceBase`）中：

| 文件 | 用途 |
| --- | --- |
| `w32.ps1` | 可点源复用的 Win32 辅助函数：枚举窗口、检查前台、Alt 键解除前台锁、物理像素点击、虚拟键、精确截图。 |
| `elev_worker.ps1` | 临时 High 完整性输入 worker。隐藏窗口，只轮询自己的随机临时目录 `-BaseDir`。 |
| `elev_session.ps1` | Medium 侧客户端：`start` / `send` / `status` / `stop` / `cleanup`，原子提交任务并取回输出。 |

这台机器的 DSH `pwsh` 工具实际是 Windows PowerShell 5.1，且脚本执行策略会拦截直接点源或直接运行 `.ps1`。用子进程显式绕过单次调用的策略，不修改系统或用户的持久执行策略：

```powershell
$ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
# w32.ps1 只能在加了 -ExecutionPolicy Bypass 的进程中点源。
# elev_session.ps1 用下面的 -File 方式调用，worker 已自带 Bypass 参数。
```

## 已核实的路径与进程

| 项目 | 值 |
| --- | --- |
| 桌面快捷方式 | `%USERPROFILE%\Desktop\异环.lnk`（可用 `Join-Path $HOME 'Desktop\异环.lnk'` 定位） |
| 启动目标 / 工作目录 | `D:\Neverness To Everness\NTELauncher.exe` / `D:\Neverness To Everness` |
| CUA 启动后实际主进程 | `NTEGame.exe`，窗口标题「异环启动器」，High 完整性，Qt。还有 `NTEBrowser`、`NTEWebBooster` 子进程。 |
| 点开始后的游戏进程 | `HTGame.exe`，路径在 `D:\Neverness To Everness\Client\WindowsNoEditor\HT\Binaries\Win64\HTGame.exe`，主窗口标题「异环」。 |

`cua.findApps('异环')` 查不到它；受限 `pwsh Start-Process` 起的子进程可能在命令结束时被清理。用 CUA 的精确可执行路径可以持久启动。

## 步骤 0：告知 UAC 并准备队列

向 High 窗口发送输入需要临时 High 进程。开始前先明确告诉用户：“Windows 会弹一次 UAC，请点『是』；如果点『否』就停止。”不要反复触发提示。曾出现取消后 `consent.exe` 残留，应由用户手动关闭，不要用绕过手段。

在 `%TEMP%` 下选一个唯一、仅含字母数字连字符的目录。下面示例固定使用 `yihuan-elev-20261215-a7c3`；实际运行时请只选一次当天的唯一名字，并把它对应的**字面路径**用于本次所有调用。不同工具调用是独立进程，`$q`、`$ps`、`$assets` 不会保留，因此后续每段 Medium 侧命令都重新声明它们（如换了目录，只改各段的 `$q` 一行）。

提权启动会等待 UAC，所以作为后台任务启动，拿到返回的 job id 后用 `job_output` 等它结束：

```powershell
$q = Join-Path $env:TEMP 'yihuan-elev-20261215-a7c3'
$ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$assets = 'D:\deepseek\dsh-yihuan-monthly-card\assets'   # 也可用加载技能时返回的资源目录
& $ps -NoLogo -NoProfile -ExecutionPolicy Bypass -File "$assets\elev_session.ps1" start -QueueDir $q -TimeoutSec 90
```

成功时最后一行是类似 `{"status":"ready","pid":8096,"elevated":"True",...}` 的 JSON。`elevated=True` 说明 worker 已提权；否则停止。用户拒绝时 `start` 报 “not approved or failed”，清理该空队列即可，不重试 UAC。之后可随时查状态（新调用里重新声明变量）：

```powershell
$q = Join-Path $env:TEMP 'yihuan-elev-20261215-a7c3'
$ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$assets = 'D:\deepseek\dsh-yihuan-monthly-card\assets'
& $ps -NoLogo -NoProfile -ExecutionPolicy Bypass -File "$assets\elev_session.ps1" status -QueueDir $q
```

## 文件队列协议与发任务的方法

worker 就绪后写 `elev_ready.txt`。Medium 侧把 PowerShell 任务片段写到 `submit-*.tmp`，再原子改名成 `elev_job.ps1`。worker 认领为 `elev_running.ps1`，执行后写 `elev_out.txt` 和 `elev_done.txt`（`status=ok|error`）。`elev_stop.txt` 请求退出，`elev_exited.txt` 是退出凭证。`elev_session.ps1 send` 已封装清理旧结果、加 UTF-8 BOM、等待完成和返回输出；一次只发一个任务。

任务片段会自动点源 `w32.ps1`，**不要调用 `exit`**；返回字符串，推荐把对象 `ConvertTo-Json -Compress -Depth 5` 后输出。worker 捕获异常、把错误写入输出并把任务标为 `error`，自己仍继续服务。发任务示例：

```powershell
$q = Join-Path $env:TEMP 'yihuan-elev-20261215-a7c3'
$ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$assets = 'D:\deepseek\dsh-yihuan-monthly-card\assets'
$job = 'Get-YhForeground | Select-Object Hwnd,Pid,ProcessName,Title | ConvertTo-Json -Compress'
& $ps -NoLogo -NoProfile -ExecutionPolicy Bypass -File "$assets\elev_session.ps1" send -QueueDir $q -JobText $job -TimeoutSec 20
```

长片段或含单引号的片段，先写到临时 `.ps1` 文件（可放在该队列目录下，清理时一起删除），同样先声明 `$q/$ps/$assets`，再用 `send -QueueDir $q -JobFile <路径> -TimeoutSec 20`，避免命令行引号嵌套。命令输出是一段 UTF-8 文本；解析里面的 JSON 来判断画面状态，不要只看进程还在不在。**每个发往 worker 的任务也是独立脚本作用域，不继承上一个任务的 `$w/$h/$g`；每个任务都要自己重新枚举目标窗口、检查句柄/前台。**

### w32.ps1 速查

- `Get-YhWindow -ProcessName 'NTEGame'`：返回该进程可见窗口中面积最大的一个（对象含 `Hwnd, Pid, ProcessName, Title, Left, Top, Width, Height, ClientWidth, ClientHeight, IsForeground, IsMinimized`）。也可 `-Hwnd <long>` 或 `-TitleContains`。
- `Get-YhWindows`：全部可见顶层窗口。`Get-YhForeground`：当前前台窗口对象。
- `Set-YhForeground -Hwnd $h`：先点发 Alt 键，再 `SetForegroundWindow` 并检查 `GetForegroundWindow()`；失败返回 `$false`，不要盲点。
- `Invoke-YhClick -Hwnd $h -X <屏幕物理像素> -Y <屏幕物理像素>`：先验证/恢复前台，再 `SetCursorPos`、读回指针验证、`mouse_event` 左键按下/抬起。坐标是**整个屏幕的物理像素**，不是预览图坐标。
- `Send-YhKey -Hwnd $h -Name Escape`：发送虚拟键，支持 `Escape, Enter, Space, Tab, Alt, F4, Home, Left, Up, Right, Down`，也可传 `-VirtualKey`。单独按 ESC 用 `-Name Escape`。
- `Save-YhScreenshot -Hwnd $h -Path <png>` 或 `-FullScreen -Path <png>`：用 GDI 截取实际物理像素，返回含 `Path, Width, Height, Left, Top, ForegroundHwnd` 的对象。

Medium 权限可以读窗口信息和用 CUA 只读截图，但向 High 窗口 `SetCursorPos` / 输入会失败，`PostMessage` 伪鼠标消息 Qt 也不响应。不要把 Medium 的“点击没反应”误判为按钮位置错了。

## 步骤 1：用 CUA 打开启动器

先单独取得 CUA 应用对象（首次取得句柄可能需要几十秒，给足超时），再调用 `launch()`：

```js
const app = await cua.getApp('D:\\Neverness To Everness\\NTELauncher.exe')
const launched = await app.launch()
```

`launched.dispatched === true` 只是分派成功，不等于窗口已就绪。随后轮询 `cua.listApps()`，实际可见的条目是 `displayName: 'NTEGame'`，其 `id` 是 `...\NTELauncher\NTEGame.exe`。用该条目重新 `cua.getApp(entry.id)` 再 `getWindows()`；旧的或按路径新建的句柄可能暂时返回空数组。本次成功看到窗口标题「异环启动器」。

启动器截图可用 CUA 的 `window.getScreenshot()`（只读）。它为了预览会缩小，例如实际 2240×1260 的窗口只返回 1708×961 的图；**不要拿预览像素直接当屏幕坐标**。

## 步骤 2：识别启动器并点击「开始游戏」

用提权 worker 读取动态窗口几何并截精确图。把下面的路径换成实际 `$q` 下的截图文件，作为 `send` 的任务：

```powershell
$w = Get-YhWindow -ProcessName 'NTEGame'
if (-not $w) { throw 'NTEGame launcher window not found' }
$h = $w.Hwnd
if (-not (Set-YhForeground -Hwnd $h)) { throw 'launcher could not be focused' }
Start-Sleep -Milliseconds 450
$fg = Get-YhForeground
$shotPath = Join-Path $env:TEMP 'yihuan-elev-20261215-a7c3\launcher.png'
$s = Save-YhScreenshot -Hwnd $h -Path $shotPath
[pscustomobject]@{ window = $w; foreground = ($fg | Select-Object Hwnd, ProcessName, Title); shot = $s } | ConvertTo-Json -Compress -Depth 5
```

用 `read_image` 看这张 PNG。界面是蓝紫色人物宣传画，右下角白色胶囊按钮写着「开始游戏」，右上是关闭用的白 ×。`shot` 的 `Width/Height` 是 PNG 的真实像素。`read_image` 显示的预览可能仍被缩小；从预览量到目标中心 `(px, py)` 后，换算：

```text
screenX = window.Left + round(px / previewWidth  * shot.Width)
screenY = window.Top  + round(py / previewHeight * shot.Height)
```

同一窗口的 `Save-YhScreenshot` PNG 预览尺寸与实际尺寸之比也适用于它的 CUA 截图。历史成功点击：窗口位置 (150,102) 时物理屏幕 (2125,1235)；它约占窗口相对位置宽 0.882、高 0.899。交接记录的实际窗口坐标每次可能变化，**每次都动态取几何、截图、验证前台**，不要硬编码上一次的屏幕坐标。

确认截图里的 `foreground.ProcessName` 是 `NTEGame` 且 `Hwnd` 匹配，再把算出的两个整数填入下面的**独立提权任务片段**（它不沿用截图任务的 `$w/$h`，会重新枚举并核验）：

```powershell
$w = Get-YhWindow -ProcessName 'NTEGame'
if (-not $w) { throw 'NTEGame launcher window not found' }
$h = $w.Hwnd
if (-not (Set-YhForeground -Hwnd $h)) { throw 'launcher could not be focused' }
$fg = Get-YhForeground
if ($null -eq $fg -or $fg.Hwnd -ne $h -or $fg.ProcessName -ne 'NTEGame') { throw 'foreground verification failed' }
Invoke-YhClick -Hwnd $h -X <算出的 screenX 整数> -Y <算出的 screenY 整数>
```

点击后等待并观察：应出现 `HTGame.exe`（用 `cua.listApps()`、`Get-Process` 或提权 `Get-YhWindow -ProcessName 'HTGame'`）。游戏窗口全屏通常是 2560×1600，主窗口标题「异环」。加载可能要几十秒，分段截图，不要连点。

## 步骤 3：从标题页进入游戏

先看到城市天际线加载画面（资源校验、进度直到 100%），随后是城市夜景/立绘背景的标题页，底部中间有「进入游戏」。确认已经是标题页而不是还在加载，再确保 `HTGame` 是前台，按同样“预览归一化 → 实际物理像素”换算后点击「进入游戏」。

历史成功坐标：CUA 游戏预览 1610×1006 时按钮约在 (805,828)，换算物理约 (1280,1317)（2560×1600 全屏、原点 0,0 时）。这只是一次实测的定位提示；不同分辨率、窗口位置或界面版本必须重取。

点击后是暖色夕阳公路的过场加载，进度 0%→100%，可能持续几十秒，之后会自动弹出月卡今日奖励。不要在这段加载里重复点击。

## 步骤 4：核验并领取今日奖励

目标弹窗的特征（来自 2026-12-15 已确认领取成功的记录）：

- 标题「异晶开采凭证」，副标题「剩余天数：26天」（天数随日期变化，以画面为准）。
- 中间是票券形卡面，底部写「点击领取今日奖励」。

先提权截图确认，再检查 `Get-YhForeground` 确为 `HTGame`。历史成功点击：CUA 预览 (808,500) 约为全屏 2560×1600 的物理 (1288,800)，即卡面中部。用当前实际窗口/画面重新换算。确认无误后只点击一次卡面：

```powershell
$g = Get-YhWindow -ProcessName 'HTGame'
if (-not $g) { throw 'HTGame window not found' }
$fg = Get-YhForeground
if ($null -eq $fg -or $fg.Hwnd -ne $g.Hwnd) {
    if (-not (Set-YhForeground -Hwnd $g.Hwnd)) { throw 'game could not be focused' }
    $fg = Get-YhForeground
}
if ($null -eq $fg -or $fg.Hwnd -ne $g.Hwnd -or $fg.ProcessName -ne 'HTGame') { throw 'game is not foreground' }
Invoke-YhClick -Hwnd $g.Hwnd -X <screenX 整数> -Y <screenY 整数>
```

等待动画并再次截图核验。**唯一采用的成功凭证是「获得物品」弹窗**：蓝色球状道具 ×90，黑金卡片状道具 ×30,000，底部提示「点击空白区域关闭」。看到它就如实汇报领取成功和奖励；不要为了确认而先点空白处或继续连点，以免把凭证点没。

如果没出现该弹窗：可能是仍在动画/网络延迟、需要再次确认前台，或今天已经领取过/界面版本变化。先观察并如实描述，不要用进程存活或点击已发送来声称领奖成功，也不要连续点卡面。本技能不声称覆盖所有异常或活动规则；以实际画面为准。

## 步骤 5：按用户要求退出游戏并关闭启动器

只有当用户要求完整走完“领取后退出并关闭启动器”时才执行；如果用户只要求领取并保留画面，看到成功凭证后停下并询问。成功凭证先记录，再退出。

1. 确认 `HTGame` 仍在运行且为前台。向游戏发一次 ESC。使用下面的独立任务重新取 `$g` 并核验前台，不要沿用领奖任务的 `$g`：

   ```powershell
   $g = Get-YhWindow -ProcessName 'HTGame'
   if (-not $g) { throw 'HTGame window not found' }
   $fg = Get-YhForeground
   if ($null -eq $fg -or $fg.Hwnd -ne $g.Hwnd) {
       if (-not (Set-YhForeground -Hwnd $g.Hwnd)) { throw 'game could not be focused' }
       $fg = Get-YhForeground
   }
   if ($null -eq $fg -or $fg.Hwnd -ne $g.Hwnd -or $fg.ProcessName -ne 'HTGame') { throw 'game is not foreground' }
   Send-YhKey -Hwnd $g.Hwnd -Name Escape
   ```

   等待后截图核验。
2. **交接的成功记录只到「获得物品」确认画面，没有记录之后每一帧的界面。** ESC 后可能直接退出，也可能打开暂停/退出菜单或先关弹窗。必须看实时画面决定下一步：若出现退出确认，只点明确标为“退出游戏/确认退出”的控件；若只是菜单或弹窗，按实际提示操作，不要断言“一次 ESC 必定直接结束进程”。等待 `HTGame` 进程消失。
3. 游戏退出后启动器通常仍在。对仍存在的 `NTEGame` 窗口重新取 `Get-YhWindow -ProcessName 'NTEGame'`、前台核对、`Save-YhScreenshot`。点右上角的关闭 ×；也可以使用界面提供的关闭控件。2026-12-15 的脚本实测中，对窗口 (Left=161, Top=128, Width=2240, Height=1260) 的 × 中心发送物理屏幕坐标 (2344,183) 后，`NTEGame`、`NTEBrowser`、`NTEWebBooster` 全部退出；它对应窗口相对位置约 (0.975, 0.044)，仅作定位提示，仍须截图重取。普通 Medium `Stop-Process` 对 High 进程可能静默失败，不要靠它假装关闭成功。
4. 验证：提权 `Get-YhWindow -ProcessName 'NTEGame'`、`HTGame` 都不存在，普通 `Get-Process` 中 `NTE*` 与 `HTGame` 为 0，并且 CUA `listApps()` 不再显示它们。

## 步骤 6：无论成功或失败都清理

在 `finally` 语义下调用 `stop -Cleanup`。它会写 `elev_stop.txt`，等 worker 写 `elev_exited.txt`，确认后递归删除该随机临时队列（其中的脚本、输出和 PNG 一并消失）。清理命令也要在独立调用中重新声明变量：

```powershell
$q = Join-Path $env:TEMP 'yihuan-elev-20261215-a7c3'
$ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$assets = 'D:\deepseek\dsh-yihuan-monthly-card\assets'
& $ps -NoLogo -NoProfile -ExecutionPolicy Bypass -File "$assets\elev_session.ps1" stop -QueueDir $q -TimeoutSec 15 -Cleanup
```

成功输出类似 `{"status":"stopped-and-cleaned",...}`。再确认 `Test-Path -LiteralPath $q` 为 `False`、返回的 worker `pid` 不在进程列表、`consent.exe` 没有残留。若 UAC 被取消而从未就绪，仍可用 `cleanup -QueueDir $q` 删除这个空临时目录。不要删除游戏目录、用户配置或与本任务无关的截图。

## 最终汇报口径

- 只有亲眼看到「获得物品」蓝色球状道具 ×90 与黑金卡片 ×30,000，才把本次报告为领取成功；区分“本次新观察到的”与“交接文件记载的历史成功”。
- 明确写出游戏是否已退出、启动器是否已关闭、临时 worker 与目录是否清理，不把未验证的步骤说成已验证。
- 若用户说今天已经领取过，正确行为是不重复领奖，可完成插件开发/验证或解释流程；不要擅自再启动一轮并声称第二次领取成功。
