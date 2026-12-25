# Rex Lights

[![Latest release](https://img.shields.io/github/v/release/rampagege/rex-lights)](https://github.com/rampagege/rex-lights/releases)
[![License: MIT](https://img.shields.io/github/license/rampagege/rex-lights)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
[![Requires Rex](https://img.shields.io/badge/requires-Rex-6f42c1)](https://www.superlogical.com/rex)

[English](README.md) · **简体中文**

**不用切窗口，就知道你的 AI 编程 agent 在干什么。** macOS 悬浮灯条 + 菜单栏图标 + 桌面宠物，实时显示 [Rex](https://www.superlogical.com/rex) 里每个 agent（Claude Code、Codex，或任何上报状态的程序）是在工作、等你确认、已完成还是出错了。鼠标移到一颗灯上就能看到它的终端画面，直接在那里点选项回答。Rex 连接的其他机器上的 agent 也会显示。

> 非官方的配套工具，不是 Rex 的开发商 Superlogical 做的，与其无关。

<p align="center">
  <img src="docs/media/bar-zh.webp" width="720" alt="灯条和小恐龙 Rexy：几个 agent 在工作，一个等你授权，一个完成，一个出错">
</p>

一颗灯 = 一个 agent，竖线分隔不同 session，颜色就是状态：

| 灯 | 含义 |
| --- | --- |
| 🟠 琥珀色闪烁 | **等你**：要授权 / 要回答 / 要登录（`blocked`） |
| 🔴 红色呼吸 | 出错了（`error`，2 小时内且没看过） |
| 🔵 蓝色流光 | 工作中（`working`，有进度时显示进度条） |
| 🟢 绿色常亮 | 刚完成（`done`，30 分钟内且没看过） |
| ⚪ 暗灰 | 空闲，或已经看过的结果（「全部标为已看」会显示还有几个没看） |

## 功能一览（都可在设置里单独开关）

- **灯条**：一颗灯一个 agent。Claude Code 放到后台跑的 agent 和所在 pane 共用一颗灯，颜色取其中最紧急的状态，悬停时列出来。可调整体大小（75%–200%，含字幕文字）、灯珠宽度范围（agent 多时自动变窄）和高度（越高灯条越粗），会话分隔符可开关
- **字幕**：灯条右侧滚动显示最要紧 agent 的状态、标题和最新消息；有人等你时只轮播等你的那些
- **菜单栏图标** <img src="docs/media/menubar.png" width="61" alt="菜单栏图标：1 个等你" align="absmiddle">：一根和菜单栏同色的小灯条，有 agent 在工作或等你时灯亮，全部闲置时变暗。需要你处理时，角上亮一个彩色圆点、旁边写数量，只显示最急的一种：等你（琥珀）、出错（红）、刚完成（绿）。图标上有斜杠表示 Rex 没连上。鼠标停在上面能看到各状态的数量。
- **桌面宠物**：表情跟着最要紧的状态变——睡觉 / 干活 / 跳着喊 ! / 出错 / 开心 / 离线；点它直接跳到最需要你的 agent。
  内置「小恐龙 Rexy」（默认）、「橘猫」、「萤火虫 Glimmer」、「小章鱼 Inko」、「小机器人 Beep」和「灯团」，也可以自己做（见下文）
- **画面预览**：鼠标移到一颗灯上，看这个 agent 的终端画面；它等你确认时，编号选项变成按钮，点一下就回答。
- **总览**：灯条右端的四宫格按钮或 ⌥`，像看多路监控一样一次看所有 agent 的画面。
- **键盘**：可在「设置 → 画面预览」开启悬停数字键。总览里 Tab 按状态筛选、方向键选画面、回车跳过去、1–9 回答；⌥⇧` 跳到需要你的 agent（再按跳到下一个）。

<table>
  <tr>
    <td width="50%"><img src="docs/media/preview-zh.webp" alt="悬停一颗等你确认的灯：这个 agent 的画面，编号选项变成了按钮"></td>
    <td width="50%"><img src="docs/media/overview-zh.webp" alt="总览：一面同样大小的画面墙，每块标着 session 和 Tab，等你的排最前、带回答按钮"></td>
  </tr>
  <tr>
    <td align="center">悬停一颗灯：看画面，选项变成按钮</td>
    <td align="center">总览：所有 agent 的画面一屏看完</td>
  </tr>
</table>

<p align="center">
  <img src="docs/media/pets.webp" width="900" alt="内置宠物干活的样子：小恐龙、橘猫、萤火虫、小章鱼、小机器人、灯团">
</p>

界面默认跟随系统（中文系统显示中文，其他显示英文），也可以在 设置 → 通用 → 语言 里切换，立即生效；MCP 也跟着这个设置。

## 安装与更新

需要 macOS 14 以上，并先装好 [Rex](https://www.superlogical.com/rex)。

**终端一键安装：**

```sh
curl -fsSL https://raw.githubusercontent.com/rampagege/rex-lights/main/scripts/install.sh | sh
```

脚本会从 [Releases](https://github.com/rampagege/rex-lights/releases) 下载最新的 `RexLights-<版本>.zip`，校验 bundle ID、版本号与签名，将 `Rex Lights.app` 安装到 `/Applications`（无写权限时装到 `~/Applications`），清除隔离标记并启动。

**手动安装：**

从 [Releases](https://github.com/rampagege/rex-lights/releases) 下载 `RexLights-<版本>.zip`，解压后把 `Rex Lights.app` 拖进「应用程序」。
app 用的是自签名证书（没有 Apple 公证），第一次打开会被拦下：点「完成」，到 **系统设置 → 隐私与安全性**，往下拉点「仍要打开」，输密码确认；之后就不再问。（macOS 15 起「右键 → 打开」已经绕不过去了。）
也可以在终端里去掉隔离标记再打开：`xattr -dr com.apple.quarantine "/Applications/Rex Lights.app"`。

**在 Rex 中开启 Remote Control：**

然后在 Rex 里打开 **设置 → General**，把 **Remote Control** 打开（默认是关的）。点一颗灯会让 Rex 切到那个 agent 所在的会话，这个操作 Rex 只在 Remote Control 打开时才接受；没开的话点了只会把 Rex 调到前台，Rex Lights 会在鼠标旁边提示，并给一个按钮直接打开这一页设置。

之后的版本 app 会自己检查（设置 → 通用 → 更新，默认开）。有新版时菜单最上面出现「更新到 … 并重启…」，设置 → 通用 里能看到更新说明。下载的安装包要通过发布密钥的签名校验、是 Rex Lights 本身、版本号对得上、代码签名有效，才会在退出后替换并重新打开。

## 用法

- **悬停一颗灯**：弹出这个 agent 的实时画面（终端底部那一屏），不用切过去就能看到它在干嘛；卡片上显示它所在的项目文件夹
- **悬停**字幕或宠物：展开按会话分组的列表。等你的排在最前，其次是出错的。副标题优先显示项目文件夹，没有项目名时显示 Tab。列表打开后顺序保持稳定。
- 在**设置 → 提示音**里可以单独选择或关闭每种声音。多个提醒同时出现时，按「需要你」「出错」「完成」「只剩后台任务」的顺序播放第一个已开启的声音。出错时默认播放 Basso。
- **只剩后台任务**：agent（主要是 Claude Code）已经回完话，但它启动的命令、监视器或子 agent 还在跑。灯仍显示「工作中」，声音告诉你可以去看回复了。没单独选过时和「完成」用同一个声音，也可以关掉。Codex 回完话就会上报「完成」，由「完成」的声音提示；Antigravity 不上报这个区别，要等全部做完才响；想让它也提示，可以打开「Antigravity 也提示（需要读它的画面）」，默认关闭；这一项没有声音时不起作用。
- **多台机器**：Rex 里连着的其他机器（`rex hosts`，比如通过 Tailscale 连的 Mac mini）上的 agent 也会显示，会话名后面带机器名（「quiet-sierra · mac-mini」）；预览、回答、跳转都发到那台机器。连不上的机器只是暂时不显示它的灯
- **字幕**默认收起：鼠标移到灯条上，灯后面会出现 › ，点它展开滚动字幕；展开后同一位置变成 ‹ ，点它收起（和 设置 → 灯条 → 显示字幕 是同一个开关）
- **灯条右端的四宫格按钮**、**⌥`** 或菜单「所有 agent 的画面…」：全屏总览，像看多路监控：每个 agent 一块同样大小的画面，左上角标着 session 和 Tab；等你的排最前（琥珀色描边，回答按钮压在画面底部），然后是出错的。画面在一屏放得下的前提下尽量大，背景是磨砂玻璃。顶部的按钮（或 Tab 键）可以只看某一种状态：等你、工作中、空闲等；Esc 或再按 ⌥` 关闭
- 在**设置 → 画面预览**中，可以分别为总览和跳转设置**全局快捷键**。点「录制…」，按住 ⌘、⌥ 或 ⌃ 再按一个键，也可以同时按住 ⇧。按 Esc 取消。下拉菜单里可选预设或关闭，点「恢复默认」可还原。若与另一个动作冲突或 macOS 拒绝注册，会保留原设置。
- **点一颗灯**、列表里一行或画面：跳到 Rex 里那个 pane
- **拖动**：随便放，位置会记住；灯条在屏幕左/右侧时向内侧伸缩
- **右键**灯条/宠物或点菜单栏图标：快速开关、全部标为已看、设置…（⌘,）。关掉「显示空闲 / 已看过的 agent」后，灯条不显示它们，菜单把它们收进列表末尾的一行

**在预览里回答**（设置 → 画面预览，可关）：

- agent 等你确认时（`blocked`），画面底部的编号选项（Claude Code 的「Do you want to proceed? ❯ 1. Yes …」、Codex 的审批框）变成按钮，点哪个选哪个
- Codex 一边工作一边提问时，灯也会变黄。点「回答 2 个问题」会在终端里展开问题，再用同样的按钮逐题回答；选「Other」会跳到终端，由你自己输入
- 总览里用方向键选中画面后按 1–9 回答。提示会显示已发送的选项或发送失败的原因。
- **悬停预览的全局数字键默认关闭**，可在「设置 → 画面预览」开启。开启后，鼠标停在同一个确认框的预览上至少半秒，对应数字键就会用于回答，即使正在其他应用中输入。移开鼠标即可释放按键。
- 没有选项时是一个回复框，回车把这行字发给 agent
- 安全：只认带光标（❯ / ›）、贴着画面底部的编号列表；点之前重新读一次画面，确认框变了就不发；
  用方向键把光标移过去，再读一次确认落在你点的那项上，才按回车
- 画面只在预览打开时每秒读一次，只在内存里，不写磁盘。唯一的例外默认关闭：打开「Antigravity 也提示（需要读它的画面）」，并且「只剩后台任务」有声音（自己选的，或跟随「完成」的）时，会每两秒读一次正在工作的 Antigravity 的画面，包括其他机器上的

**什么算"看过"**（绿灯/红灯随之变暗）：
- 在 Rex 里切到它所在的 Tab 或 session（靠 Rex 显示终端时的 `size_changed` 事件判断）
- 它在你正看着的 Tab 里完成（Rex 在前台时）
- 点它的灯 / 列表行，或菜单"全部标为已看"
- 超过"绿灯保持"时长（默认 30 分钟，可调）

## 自定义宠物

宠物包就是一个文件夹：`~/Library/Application Support/Rex Lights/pets/<名字>/`，里面放 `pet.json` 和图片（SVG / PNG / GIF / JPG）。
改了文件宠物立刻更新；格式说明在同一个文件夹的 `README.md`。内置宠物都可以当模板：文件在旁边的 `built-in pets/<id>/`（`rexy`、`orange-cat`、`glimmer`、`inko`、`beep`；只读，每次启动按 app 自带的版本重写），复制出来改个名字就是自己的宠物；也可以让 Claude 用 MCP 的 `pet_get` 读出来照着画。设置 → 宠物 里选择、调大小。

```json
{ "size": 80, "moods": {
    "sleeping": { "frames": ["sleeping-1.svg", "sleeping-2.svg"], "fps": 1.5 },
    "needsYou": { "frames": ["alert.svg"], "motion": "hop" },
    "working": "working.gif" } }
```

六种表情 `sleeping / working / needsYou / failed / happy / offline`，没画的借用 `sleeping`；
App 会叠加整体动作（呼吸 / 晃 / 跳 / 抖 / 弹），所以一张静态图也会动。

### 用 MCP 让 Claude 画

同一个程序带一个 stdio MCP server（设置里有「复制 MCP 安装命令」）：

```sh
claude mcp add --scope user rex-lights -- "/path/to/Rex Lights.app/Contents/MacOS/RexLights" mcp
```

然后直接说「给我画一只柴犬当桌面宠物」。工具：

| 工具 | 作用 |
| --- | --- |
| `pet_list` | 列出宠物和当前用的哪只 |
| `pet_get` | 读 pet.json 和文件（可带 SVG 源码） |
| `pet_save` | 校验后原子写入，旧版移到 `_Archive/`，默认立即切换，返回六种表情预览图 |
| `pet_use` | 切换宠物 |
| `pet_preview` | 渲染预览图（每格左浅右深两种背景） |

不用 MCP 也行：`RexLights pet-preview 名字 out.png` 渲染预览，`REXLIGHTS_PETS_DIR` 可以换宠物文件夹（测试用）。

## 构建

需要 Xcode（Swift 6）和 macOS 14+。

```sh
scripts/build-app.sh            # 生成 build/Rex Lights.app
scripts/build-app.sh --install  # 复制到 ~/Applications 并启动
swift test                      # 单元测试
scripts/mcp-smoke.py            # MCP 冒烟测试（临时宠物文件夹、英文模式，不动你的宠物）
scripts/readme-media.sh         # 重新录制 README 里的动图和图片
```

发布（维护者）：改 `VERSION`，写 `docs/releases/<版本>.md`，提交，然后 `scripts/release.sh`。
它会跑测试、用「Rex Lights release」自签名身份打包（`scripts/make-signing-identity.sh`，每台 Mac 一次）、
检查二进制里没有本机路径、用 `~/.config/rex-lights-release/update.key`（不在仓库里；丢了就只能让大家手动重装）
签名 zip、打 tag、推送并上传到 GitHub Releases。

## 原理

Rex 实现了 [Program Status Protocol（OSC 7501）](https://www.superlogical.com/rex/docs/build/program-status)，
Claude Code、Codex 等程序会通过它上报 `idle / working / blocked / done / error`。

- 启动时用一个 Lua 脚本（`rex do -`）一次性拉取所有 session、Tab、终端的状态记录
- 之后用 `rex events --all --json` 实时接收 `program_status_changed / removed` 等事件
- 画面预览：另一个 Lua 脚本调用每个终端的 `format` 方法拿 HTML（`rex capture --format=html` 同款），
  只取最后「行数」那么多行；回答也走 Lua 脚本，终端上还是同一个确认框才按键
- 每 20 秒再拉一次快照兜底；server 断开会自动重连（不会替你启动 server）
- 灯的动画全部跑在 Core Animation 上，常驻时 CPU 约 0%

任何程序都能点亮一颗灯：

```sh
printf '\e]7501;state=working:app=my-script:msg=%s\e\\' "$(printf 'Syncing' | base64)"
```

找不到 `rex` 时，可以手动指定路径：

```sh
defaults write dev.rexlights.RexLights rexPath /path/to/rex
```

## 代码结构

```
Sources/RexLightsCore/   纯逻辑，有测试：事件/快照解析、状态模型、灯色策略、终端画面 HTML 解析、确认框识别、宠物包格式与存储、内置宠物（OriginalPets.swift、SampleCat.swift）、演示脚本（DemoScript.swift）
Sources/RexLights/       App：CLI 封装、AgentMonitor、灯条 + 字幕（CALayer）、宠物（CALayer，含皮肤与热加载）、MCP server、悬停列表、画面预览与总览、设置（SwiftUI）、菜单栏
scripts/                 安装、打包、发布、MCP 冒烟测试、录制 README 图片
```

文案都在代码里成对写（`L("English", "中文")`），测试时可用 `REXLIGHTS_LANG=en|zh` 强制语言。

调试用：
- `.build/debug/RexLights --render-preview DIR` 把详情列表、灯条、各宠物的各表情、设置页、悬停画面卡片（preview.png）和总览（overview.png）渲染成 PNG
- `RexLights --demo`：不连 Rex，显示虚构的 agent 和终端画面（`DemoScript.swift`、`DemoScreens.swift`），录屏用；`--demo-hold N` 停在脚本第 N 秒，`--demo-preview BLOCK` 让那颗灯的预览一直开着，`--demo-overview` 打开总览。`scripts/readme-media.sh [bar] [previews] [pets] [icon]` 就是用它在 Retina 屏上录 README 的图，录完把你的设置原样放回；它画的背景盖不住全屏 app，提交前要看一眼图
- `RexLights --install-update`：启动后立刻安装最新版，和菜单里点更新一样（测更新流程用）
- `RexLights check-update`：下载并校验最新版，不安装
- `RexLights screen-dump SESSION BLOCK`：打印预览读到的画面和识别出的确认框
- `RexLights answer SESSION BLOCK choose N | reply TEXT`：走和按钮一样的检查去回答，测试用

## 许可证

[MIT](LICENSE)
