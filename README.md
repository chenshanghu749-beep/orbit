<p align="center">
  <img src="Project/Orbit.png" width="124" alt="Orbit">
</p>
<h1 align="center">Orbit</h1>
<p align="center">
  在 Mac 菜单栏看清哪些 Agent 正在运行、谁在等待操作，以及还剩多少额度。
</p>
<p align="center">
  <strong>简体中文</strong> · <a href="README_EN.md">English</a>
</p>
<p align="center">
  <a href="https://github.com/chenshanghu749-beep/orbit/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/chenshanghu749-beep/orbit?label=Release&amp;color=2864dc&amp;style=flat"></a>
  <a href="https://github.com/chenshanghu749-beep/orbit/stargazers"><img alt="Stars" src="https://img.shields.io/github/stars/chenshanghu749-beep/orbit?label=Stars&amp;color=f7b43c&amp;style=flat"></a>
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&amp;logoColor=white">
  <img alt="AppKit" src="https://img.shields.io/badge/AppKit-native-253255">
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-007AFF">
  <img alt="WidgetKit" src="https://img.shields.io/badge/WidgetKit-008774">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-22252a?logo=apple&amp;logoColor=white">
</p>
<p align="center">
  <a href="https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.5/Orbit-0.8.5-arm64.dmg"><strong>下载 Orbit v0.8.5 · Apple 芯片</strong></a>
  · <a href="https://github.com/chenshanghu749-beep/orbit/releases/latest">最新版本</a>
  · <a href="https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.5/SHA256SUMS.txt">SHA-256</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/overview-dark.png">
    <img src="docs/assets/overview-light.png" width="47%" alt="主面板展示今日 Token、七天曲线和三家提供商的剩余额度">
  </picture>
  &nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/activity-dark.png">
    <img src="docs/assets/activity-light.png" width="47%" alt="Agent 活动页按状态排列 11 行，展示今日用量和剩余额度">
  </picture>
</p>
<p align="center">
  <em>用量概览和 Agent 活动。所有截图均使用演示数据，提供浅色和深色版本。</em>
</p>

## 下载安装

适用于配备 **Apple 芯片** 的 Mac，需 **macOS 14 或更高版本**。应用界面以简体中文为主，菜单栏使用英文状态词。

1. 下载 [Orbit-0.8.5-arm64.dmg](https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.5/Orbit-0.8.5-arm64.dmg)。如需校验，将 [SHA256SUMS.txt](https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.5/SHA256SUMS.txt) 放在同一目录，再在该目录运行 `shasum -a 256 -c SHA256SUMS.txt`。
2. 退出正在运行的 Orbit 或 Agent Pulse Next。打开 DMG，将 **Orbit.app** 拖到 **Applications（应用程序）**。
3. 从「应用程序」启动 Orbit，点击菜单栏中的 Orbit 图标。要查看套餐额度，请先在这台 Mac 上登录相应的 CLI。

> 安装包中的应用采用临时签名，未经 Developer ID 签名或 Apple 公证。首次打开时 macOS 可能会阻止运行。请先核对来源和校验值，再参阅 [Apple 的安全打开指南](https://support.apple.com/zh-cn/102445)。

## 使用 Orbit

- **左键点菜单栏图标**，查看今日 Token、近 7 天趋势和剩余额度。将指针移到曲线上可查看每天的用量，最右侧是今天。
- **点状态行**，查看「Agent 活动」中的 11 行状态、今日 Token 和可用额度。等待处理的会话优先显示。关闭右上角「显示额度」可隐藏整列，菜单栏和主面板不受影响。点击 Token 数可查看精确值。
- **右键点菜单栏图标**，打开「显示设置」。勾选状态图标、状态文字、提供商 Logo 和额度，顶部会同步预览组合。Logo 随额度显示。轮播间隔可选 3、5、10、15 秒，切换提供商时宽度固定。
- **选择额度样式**。新安装默认显示单行百分比，优先使用 5 小时剩余额度，没有 5 小时窗口时显示周期最短的一项。升级时会保留原有布局，可选「仅百分比 · 优先 5h」启用新样式。「周期和百分比」与「重置时间和百分比」最多显示两个窗口，分别显示周期（如 `7d 75%`）和重置倒计时（如 `3d 75%`）。不足一天显示小时，不足一小时显示分钟，未知或已过期时显示 `—`。
- **选择状态图标**，共 10 款，默认使用卫星。将鼠标悬停在任一图标上，依次预览 Run、Wait、Idle，每种状态展示 2 秒。点击后才会切换菜单栏图标。面板可跟随系统，或固定为浅色或深色。

<p align="center">
  <img src="docs/assets/satellite.gif" width="384" alt="卫星图标在 Load 时显示静止蓝环，Run 时快转，Wait 时慢转，Idle 时显示绿底白勾">
</p>

| 状态 | 含义 | 默认卫星图标 |
| --- | --- | --- |
| `Load` | 正在读取初始数据 | 静止的蓝环 |
| `Run` | 正在执行任务 | 橙红色小球沿蓝环转动，1.2 秒一圈 |
| `Wait` | 可能需要审批或输入，部分工具在执行时也会报告这一状态 | 琥珀色小球沿蓝环转动，3 秒一圈 |
| `Idle` | 未检测到活跃会话 | 绿底白勾，保持静止 |

卫星的蓝环取自 Orbit 应用图标。从 Run 或 Wait 切换到 Idle 时，白勾只画一次，随后保持静止。启动时若已空闲，直接显示白勾。白勾仅表示当前没有活跃会话，无法据此判断任务是否成功。

黑白火箭始终指向右上方，机身绕纵轴自转。Run、Wait、Idle 三种状态下每圈分别约用 1 秒、2.2 秒和 5.3 秒，喷口分别显示 3、2、1 条线。还可选择红绿灯、灯泡、风车、齿轮、终端、声浪、弹球或像素兔。

从 v0.8.2 升级时，原来选择圆环、轨道或脉冲的用户会自动切换到卫星，其他显示偏好保留。Orbit 已移除「图标动画」开关，改为跟随 macOS「减弱动态效果」设置。

### 读懂额度

<p align="center">
  <img src="docs/assets/quota-time.png" width="460" alt="左侧显示额度周期，右侧显示距重置的时间，单行示例为 45m，双行示例为 59m 和 3d">
</p>

Codex、Antigravity 和 Grok Build 各占一行。百分比表示**剩余**额度。提供商同时返回 5 小时和每周限额时，面板并排显示两个时间窗。点击时间窗可查看准确的重置时间。「可重置」是剩余手动重置次数，0 表示已用完，横线表示 CLI 未提供数据。

**CodeAPI 余额**。进入「显示设置 → 额度与余额」，手动输入 Key，点「验证并保存」。验证通过后，主面板单独显示美元余额，每 5 分钟刷新一次，也可以手动刷新。「关联 Agent」默认勾选 Codex，可修改或取消关联。关联的 Agent 在活动页显示同一账户的余额，取消关联后恢复原来的套餐额度。

**Grok Build** 行合并显示 Cursor 和 Grok Build 的活动及今日 Token，额度只显示一个来源。Orbit 优先自动联网查询 Cursor CLI 账户的套餐额度和今日用量。如果没有取得额度，且本机安装了 `grok`，Orbit 会改用 Grok CLI 查询额度。要使用 Cursor 账户，请在终端运行 `cursor-agent login`，再点主面板的刷新按钮。仅登录 Cursor 桌面版无法查询。

### 桌面小组件

右键点桌面，选择「编辑小组件」，搜索 **Orbit**。三个尺寸均显示状态快照，优先展示最近使用的两家提供商。中号组件对比今天和七天趋势首日的用量。大号组件还显示 16 周活动热力图和今日模型排行，累计活跃天数可包含更早的记录。

保持 Orbit 运行以更新快照。刷新时间由 WidgetKit 调度，超过两分钟没有新快照时，组件会显示上次更新时间。

如果升级后小组件停在旧数据上，重新打开 Orbit 即可。启动时，Orbit 会检查是否有上个版本的小组件仍在运行，确认后将其关闭并请求刷新，无需移除或重新添加小组件。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/settings-dark.png">
    <img src="docs/assets/settings-light.png" width="44%" alt="显示设置与 10 款状态图标">
  </picture>
  &nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/widget-large-dark.png">
    <img src="docs/assets/widget-large-light.png" width="49%" alt="大号小组件与活动热力图、模型排行">
  </picture>
</p>

<details>
  <summary>查看小号和中号桌面小组件</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/widget-small-dark.png">
    <img src="docs/assets/widget-small-light.png" width="27%" alt="小号桌面小组件">
  </picture>
  &nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/widget-medium-dark.png">
    <img src="docs/assets/widget-medium-light.png" width="58%" alt="中号桌面小组件">
  </picture>
</p>

</details>

## 检查更新

Orbit 默认在启动时及之后每六小时检查一次 [GitHub 正式版](https://github.com/chenshanghu749-beep/orbit/releases)。在「显示设置」中可关闭「自动检查更新」或手动点「检查更新」。后台检查只提示新版。点击「更新并重启」后，Orbit 会下载并校验安装包，替换当前应用并重新打开。下载期间可以取消，收起面板不影响下载。发布说明可单独查看。

首次从旧版升级到带此功能的版本时，仍需手动安装一次。请将 Orbit 放入可写的应用程序目录后再运行。若缺少匹配的 Apple Silicon 安装包或校验信息，面板会提供手动更新入口。安装失败可以重试或手动下载。若新版启动后立即退出，重启助手会尝试恢复并打开旧版。

安装前会核对 GitHub 提供的文件大小和 SHA-256、应用和小组件的标识及版本、系统兼容性和代码签名。当前构建使用临时签名，校验依赖该 GitHub 仓库，无法独立认证发布者身份。

Orbit 使用 [latest release API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release) 查询稳定版，版本标签格式为 `vX.Y.Z`，只接受同一仓库对应版本的 HTTPS 详情页。404 显示暂无公开版本，联网异常和本地比较结果分别提示。请求不带账户凭据、会话信息或本机路径。

## 数据来源与限制

Orbit 汇总本地记录。极短的请求、日志格式变化和文件同步延迟都可能影响读数。计费以提供商账单为准。

<details>
  <summary>查看各 Agent 的状态判断、Token 统计和额度查询方式</summary>

| 项目 | 来源与边界 |
| --- | --- |
| Codex 状态 | 每 3 秒增量检查本地会话文件。15 分钟没有活动视为就绪。仅有 Codex 活跃且会话元数据明确标识来源时，主面板会显示 Orca（含 `orca_desktop`）或 T3 Code。 |
| Antigravity CLI 状态 | 每 750 毫秒检查当前用户的 `agy` 进程。普通 CLI 通过会话锁确认存活，T3 Code 的 ACP 会话通过进程打开的会话数据库确认存活。以对应目录的 `conversation_summaries.db` 判断执行、等待和最近活动，过滤额度和历史查询。 |
| 历史用量 | 从可选的 `~/Library/Application Support/Token Monitor/daily-history-calendars.json` 只读本时区按日、来源与模型的 Token 汇总。只取 days，避免叠加重复的 liveDays。历史上的其他来源由该文件提供。 |
| 今日汇总 | 按来源合并。已有历史汇总时以文件更新时间为界，只添加时间较新的逐次用量，若只有会话汇总则与同来源当日计数取较大值。无对应历史时直接使用 CLI 记录。快照写入时间与实际采集时间可能不同，交界处存在短暂误差。 |
| Codex 用量 | 使用 sessions 和 archived_sessions 的 `token_count` 增量，按会话和事件去重，排除分支会话回放。归档只计用量。 |
| Antigravity CLI 用量 | 只读 `~/.gemini/antigravity-cli` 和 `~/.t3/userdata/providers/antigravity/<hash>/antigravity-acp` 下 `conversations` 内的生成元数据，按消息 ID 去重，统计 input、output、cache read 和 cache write。思考 Token 已包含在输出中。缺失模型标识的用量只进总数。 |
| Grok Build 状态 | 读取本机 `~/.grok/sessions` 的 `events.jsonl` 与 `updates.jsonl`，合并同一轮的状态。支持交互提问和 `-p`、`--single`、`--prompt-file`、`--prompt-json` 等单次运行。等待模型与重试显示 Run，明确要求审批或输入显示 Wait，完成或取消后回到 Idle。无新事件时执行状态最长保留两分钟，等待最长保留十五分钟。约每三秒采样，过短的回合可能只更新最近活动时间。 |
| Grok Build 用量 | 同一会话仅取一份 `signals.json` 的 `contextTokensUsed` 快照，按最后活动日与主模型归集。与历史汇总重叠时，今天取两者较大值。采用上下文估算时，今日数字和受影响的模型带有 ≈，上下文压缩后可能下降。该值不能还原逐轮账单。 |
| Grok Build 额度 | 未取得 Cursor 套餐额度时，先调用 `grok usage --json`，无有效结果时尝试 CLI 的 `grok agent stdio` 账单查询。识别明确提供的周期、已用比例与重置时间。未提供比例时不按预付余额、上下文长度或历史 Token 推算。 |
| Grok Build Dashboard | 两个命令都未提供额度时，从 `~/.grok/trusted_folders.toml` 选取已经信任且无本地 `.grok` 的目录，在独立伪终端启动 Dashboard。只在识别出内置命令补全后调用 `/usage`。不接管现有终端，不确认目录信任，不保存终端输出。无可用目录、格式不匹配或超时时回报不可用。 |
| Claude Code 与 Gemini CLI | 从本地会话中读取调用、工具事件及用量。Claude 同一消息更新只计一次，Gemini 支持 JSON 与 JSONL。超过两分钟未更新的执行标记自动清除。 |
| OpenCode 与 Hermes | 只读本机 SQLite。OpenCode 支持旧表和 V2 表，按消息 ID 去重，通过会话、消息与工具状态识别 T3 Code 等客户端的活动。Hermes 按会话下各模型最后使用时间归集，跨日会话可能有日期偏差。 |
| Pi 与 Oh My Pi | 从本地 JSONL 提取模型、输入输出及缓存用量，处理分支和重复记录，按事件推断等待或运行。 |
| Cursor、GitHub Copilot、Kiro | 按回合、活跃文件及明确的非交互命令检测状态。Cursor 按最后用户事件和 45 秒内的修改时间估计，另两种工具未完成的回合按两分钟超时。Kiro 同时读取本地 Token 表。Copilot 用量和 Cursor 往日用量来自可选历史日历。 |
| Cursor 额度与用量 | 自动从 Cursor Dashboard 读取 CLI 账户的当前计费周期和本地零点至今的 Token 汇总。优先使用套餐已用百分比，缺失时才使用套餐内消耗与限额，不计额外按量付费。今日用量含输入、输出和缓存读写，与同来源的历史日历取较大值。即使没有套餐额度，也可能取得今日用量。 |
| Codex 额度 | 每分钟通过本机 `codex app-server --stdio` 查询 `account/rateLimits/read`。实时数据缺失时允许使用 30 分钟内的 Codex 会话快照，标注快照时间，过期窗口自动剔除。快照不推算可重置次数。 |
| Antigravity | 额度只取 `agy usage --json`，会话时间由 `agy conversations list` 和 CLI 元数据补充。优先展示 Gemini 额度池，缺失时使用返回的第一个有效池。不同额度池不相加。活动时间精确至分钟。 |
| 最近使用排序 | 按会话活动时间排序。刷新或修改界面偏好不会伪造使用记录。 |

Grok Build 行有额度时约每三分钟刷新，查询失败后通常约五分钟重试。缺少登录、订阅或受信任目录，或额度由团队管理时，重试间隔可能延长至一小时。可手动刷新。无有效数值时，主面板会提示原因，额度轮播和小组件会跳过此项。

Grok 两种数据格式的测试依据包括本机 CLI 帮助和公开的 [CLI 输出样例](https://github.com/steipete/CodexBar/blob/main/Tests/CodexBarTests/GrokUsageCommandTests.swift) 与 [ACP 响应样例](https://github.com/steipete/CodexBar/blob/main/Tests/CodexBarTests/GrokACPUnknownUsageTests.swift)。CLI 版本或终端界面变化可能影响识别。

查询额度需本机 CLI 已安装并登录。没有证据的字段显示横线。状态反映本地事件，Wait 也可能是工具执行中。命令处理超时后会停止本应用创建的查询进程。会话默认位于 `~/.codex/sessions`，也支持进程环境中的绝对路径 `CODEX_HOME`。超过 1 MiB 的单行或包含损坏数据的记录可能被忽略，旧日期目录新出现的会话最长约一分钟后发现。

</details>

## 隐私与兼容性

账户登录由各自的 CLI 处理。**从 v0.8.2 起，Cursor 用量查询改为自动执行，旧版开关设置不再生效。** 检测到 Cursor 或 Grok 的命令、数据目录或活动记录时，Orbit 会尝试从 macOS 钥匙串读取 Cursor CLI 的访问令牌，仅用于请求 `https://api2.cursor.sh` 的 `GetCurrentPeriodUsage` 和 `GetAggregatedUsageEvents`。Orbit 不保存令牌，不读取刷新令牌或解密桌面版登录数据。Cursor 接口变更可能影响读取。

只有手动添加 CodeAPI Key 后，Orbit 才会向 `https://codeapi.nexita.net/v1/usage` 查询余额。Key 保存在本机登录钥匙串中。替换前先验证新 Key，验证失败时保留旧 Key。「移除 Key」会删除 Orbit 保存的这条凭据并解除关联。Key 和金额均不写入显示偏好或小组件快照。

Orbit 将状态、图标、额度、用量历史、模型汇总和时间写入 `~/Library/Application Support/Agent Pulse Next/glance.json`。文件权限为 `0600`，只有当前用户可以读写。小组件扩展对该目录只有读取权限。快照不包含消息、工具参数、会话标题或登录凭据。

Orbit 原名 Agent Pulse Next，沿用之前的应用标识、数据目录和小组件标识，以保留菜单栏位置、显示偏好和已添加的小组件。Orbit 是独立项目，无需安装 Agent Pulse。

## 构建与测试

在 Apple 芯片 Mac 上安装带 Swift 6 的 Command Line Tools，在仓库根目录执行以下命令。

```sh
./build.sh
open "out/Orbit.app"
```

运行 `./package.sh` 可重新构建并在 `out/release/` 生成 DMG 和 `SHA256SUMS.txt`。构建脚本对应用、重启助手和扩展使用临时签名。

```sh
./test.sh
codesign --verify --strict --deep "out/Orbit.app"
```

默认测试使用合成数据和临时文件。10 款图标在 Run、Wait、Idle 三种状态下各检查 72 帧，共 2,160 帧。测试还覆盖三种尺寸的小组件。预览写入 `out/`。运行 `./test.sh --live` 可额外核验本机会话、额度 CLI 和 GitHub 版本检查。运行 `out/Orbit.app/Contents/MacOS/Orbit --inspect` 可一次性检查数据是否可读，不创建菜单栏图标或写入组件快照。

使用 `./test.sh --dmg out/release/Orbit-X.Y.Z-arm64.dmg X.Y.Z` 可在临时目录验证安装包、替换和回滚。将 `X.Y.Z` 换成对应版本号。此测试不会启动或替换已安装的 Orbit。

本机开发时可运行一次 `./build.sh --register-local-updates`，将本项目 `out/Orbit.app` 的路径登记到本机应用数据目录的 `local-build.txt`。后续普通构建沿用此位置。比较应用标识与三段版本号，版本相同时比较构建号。点击本机新版会在访达中显示对应文件。

### 工程与署名

- `App/` 提供菜单栏、界面、偏好及刷新调度。状态图标为原生绘制，风车和齿轮使用原版形状及转速，并适配黑白显示。
- `Readers/` 提供本机会话增量读取和 CLI 查询。
- `Shared/` 定义本应用和扩展使用的展示数据格式。扩展通过只读沙盒例外访问专用目录。厂商标识取自 [Lobe Icons](https://github.com/lobehub/lobe-icons)，见[随附的 MIT 许可证](Project/LobeIcons-LICENSE.txt)。
- `Widget/` 提供三个 WidgetKit 尺寸。`Project/` 存放打包配置，`Tooling/Icon.swift` 将 `Project/Orbit.png` 打包为多尺寸的 `Orbit.icns`。
- 主应用标识为 `io.github.chenshanghu749beep.AgentPulseNext`，扩展标识为 `io.github.chenshanghu749beep.AgentPulseNext.Glance`。

## 支持项目

如果 Orbit 对你有帮助，可以通过微信支持项目的持续维护。

<details>
  <summary>点击展开微信收款码</summary>

  <p align="center">
    <img src="docs/assets/wechat-pay.jpg" width="320" alt="支持 Orbit 的微信收款码">
  </p>
</details>
