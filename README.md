# 《异环》月卡登录奖励 · DSH 插件

[![License: MIT](https://img.shields.io/badge/License-MIT-2ea44f.svg)](LICENSE)

仓库：[`xsfnb/dsh-yihuan-monthly-card`](https://github.com/xsfnb/dsh-yihuan-monthly-card)

这是一个只安装到 DSH Host 的本地 bundle。它不修改游戏文件、不保存账号信息，也不靠改 agent preset 注入技能；安装后由 Host 根上下文向 `ctx.skills` 注册一个全局 runtime skill。

## 安装后能得到什么

- **全局技能 `yihuan-monthly-card`**：新会话的模型即可在技能目录看到摘要并按名加载；用户也可以直接调用。内容是基于 2026-12-15 实际成功路径整理的中文操作手册，覆盖启动器、进入游戏、核验奖励、退出收尾、UAC 注意事项和失败时的汇报口径。
- **可复用提权输入脚本**：放在 [`assets`](assets) 中，技能正文以它为资源目录。
  - `w32.ps1`：Win32 窗口枚举、前台核验、Alt 解锁、`SetForegroundWindow`、物理像素点击、按键、窗口/全屏截图。
  - `elev_worker.ps1`：临时 High 完整性 worker，用随机本地目录的文件队列接收任务，捕获异常，收到停止文件后写退出标记。
  - `elev_session.ps1`：Medium 侧 `start` / `send` / `status` / `stop` / `cleanup` 客户端，启动时只通过正常 Windows UAC 提权。
- **显示资源**：原创透明 SVG 票券图标 [`icon.svg`](icon.svg)，中英显示元数据和详情文档 [`locale/zh.json`](locale/zh.json)、[`locale/en.json`](locale/en.json)、[`docs/DETAIL.md`](docs/DETAIL.md)、[`docs/DETAIL.zh.md`](docs/DETAIL.zh.md)，以及纯矢量、无文字的自绘预览图 [`docs/preview.svg`](docs/preview.svg)。图标与预览都是通用的月牙票券几何图形，没有拷贝游戏品牌素材。

## 目录

```text
dsh-yihuan-monthly-card/
├─ index.js                 Host 入口：inject=['skills']，读取正文并注册全局技能
├─ cordis.patch.yml         插入 id=yihuan-monthly-card 的 Host 行
├─ package.json             DSH bundle 清单、engines、exports、files
├─ icon.svg                 原创 36×36 透明图标
├─ locale/{zh,en}.json      Plugin Manager 标题、描述、详情入口
├─ assets/
│  ├─ SKILL.md              技能正文（操作手册）
│  ├─ w32.ps1               Win32 输入/窗口/截图函数
│  ├─ elev_worker.ps1       仅经用户同意 UAC 的临时输入 worker
│  └─ elev_session.ps1      文件队列客户端
├─ docs/
│  ├─ DETAIL.md             英文详情（单张预览图）
│  ├─ DETAIL.zh.md          中文详情（单张预览图）
│  └─ preview.svg           640×300 原创流程示意
├─ LICENSE                  MIT 许可证
├─ .gitignore               Git 忽略规则
└─ README.md
```

## 使用

从 GitHub 获取源码：

```powershell
git clone https://github.com/xsfnb/dsh-yihuan-monthly-card.git
```

把仓库目录作为本地 bundle 安装到 DSH 的 `desktop` profile（Plugin Manager 的本地目录安装，或由 Agent 调用 `plugin_manager install_bundle`）。本仓库发布的是插件源码，不发布游戏安装包或任何账号数据。

技能由 DSH 自动进入模型可见目录。新对话中提出领取《异环》月卡每日奖励，或直接点名 `yihuan-monthly-card`，即可加载完整步骤。运行时 Windows 会为 High 权限窗口输入弹一次 UAC，由用户点「是」授权临时 worker；任务结束发停止标记、等待其退出并删除 `%TEMP%\yihuan-elev-*` 临时目录。

**当天已经领取过就不要再次领奖。** 技能明确要求区分历史成功与本次观察；只有实时出现「获得物品」弹窗（蓝色球状道具 ×90、黑金卡片状道具 ×30,000）才报告为本次领取成功。退出游戏阶段的 ESC 后续界面以实时画面为准，手册不把交接未记录的部分伪装成已验证。

## 已验证范围（2026-12-15）

- Host 版本 `0.3.0-rc.2`，要求 `engines.dsh: "^0.3.0-rc.2"`。
- 提权脚本已在真实 High 权限启动器上实测：UAC 同意后 `elevated=True`，文件队列任务返回；Alt 键 + `SetForegroundWindow` 成功聚焦、GDI 截图得到真实 2240×1260 PNG、`Invoke-YhClick` 点击启动器右上关闭控件后相关进程全部退出；故意让任务抛出异常时 worker 正确回报 `error` 并保持可用；最后 `stop -Cleanup` 停止 worker 且临时目录不存在。
- `plugin_manager install_bundle` 返回 `application: applied`、`warnings: []`；独立新会话能发现并加载 `yihuan-monthly-card`，运行时读取的正文与修订后的资源一致。
- 游戏内领奖步骤来自此前已确认的实际领取成功经验。整理插件时用户说明当天已经领取过，因此没有再进入游戏重复领奖，也没有把历史成功写成当轮重新领取；ESC 退出后的具体界面以实时截图为准。Plugin Manager 中的实际栅格渲染未取得页面控制，只核验了安装资源、元数据、SVG 结构与引用完整性。

## 许可证

[MIT](LICENSE) © 2026 xsfnb
