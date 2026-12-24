<img src="Project/Orbit.png" width="110" alt="Orbit">

# Orbit

一个独立的 macOS 菜单栏应用，显示多 Agent 会话状态、多模型 Token 用量以及 Codex、Antigravity 和 Grok Build 的套餐额度。版本 0.7.0。支持 Apple Silicon Mac，最低 macOS 14。

Orbit 原名 Agent Pulse Next。升级时保留已有菜单栏位置、显示偏好、桌面小组件标识和本地数据目录。应用图标和可切换的菜单栏状态图标各自独立。

## 快速体验

使用带 Swift 6 的 Command Line Tools，在仓库根目录运行以下命令。

```sh
./build.sh
open "out/Orbit.app"
```

左键点菜单栏图标查看用量，点状态行右侧箭头查看 12 种 Agent 的活动、今日用量及可用额度。右键点图标或在面板右上角打开显示设置。

- 菜单栏可以显示状态文案、额度轮播或同时展示。内容左对齐，选好显示模式和状态图标后宽度固定。状态以 Run、Wait、Idle 和 Load 表示。轮播时厂商图标和数字在分隔点右侧一起上滑，短周期和周额度上下排列，间隔可选 3、5、10、15 秒。
- 新安装默认使用「卫星」。蓝色圆环上的卫星随运行状态改变颜色和速度。右键点击菜单栏图标可在「显示设置」中预览并切换十款动态图标。红绿灯、灯泡、圆环、轨道、终端、脉冲和火箭用红、黄、绿分别表示执行、等待和就绪。火箭随状态改变尾焰与飞行速度。黑白风车和齿轮以转速区分三种状态。等待优先于执行。
- 菜单栏和面板默认由 Core Animation 播放图标动画，状态变化时调整播放速度。关闭“图标动画”或打开系统的“减弱动态效果”可以暂停图标动画。桌面小组件展示同款图标的状态快照。
- 曲线的最后一个点代表今天。将指针移到某一天可以查看该日的用量。已有历史区间内没有记录的日期按 0 处理，区间外未观测的日期留空。
- 下拉面板每个厂商一行。外观支持跟随系统、浅色和深色。鼠标移到时间窗可查看 CLI 返回的重置时间。手动重置次数为 0 表示已用完，横线表示该 CLI 没有提供此项。
- 在 macOS 桌面右键选择“编辑小组件”，搜索 Orbit。三个尺寸都按最近观测到的使用时间排列最多两家。缺少最近使用时间时按固定顺序补位。中号显示今日用量、较七天趋势首日的变化、七天趋势和额度。大号另有从周日开始的 16 周活动热力图和今日模型排行。累计活跃天数包括可读取的更早日期。状态会同步到三个尺寸。超过两分钟没有新快照时，状态改为显示上次更新时间。实际刷新由 WidgetKit 调度。

## 检查更新

“显示设置”中的“自动检查更新”默认开启。启动时和每六小时比较一次版本，关闭后仍可以点“检查更新”。发现新版时，面板下方提供查看入口。不会自动下载、安装、覆盖或运行候选应用。

- 本机开发时可运行一次 `./build.sh --register-local-updates`，将本项目 `out/Orbit.app` 的路径登记到本机应用数据目录的 `local-build.txt`。后续普通构建沿用此位置。比较应用标识与三段版本号，版本相同时比较构建号。点击本机新版会在访达中显示对应文件。
- 公开更新源为 [独立仓库的 GitHub Releases](https://github.com/chenshanghu749-beep/orbit/releases)，使用 [latest release API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release) 查询稳定版，版本标签格式为 `vX.Y.Z`，只接受同一仓库对应版本的 HTTPS 详情页。404 显示暂无公开版本，联网异常和本地比较结果分别提示。请求不带账户凭据、会话信息或本机路径。

## 数据来源

| 项目 | 来源与边界 |
| --- | --- |
| Codex 状态 | 每 3 秒增量检查本地会话文件。15 分钟没有活动视为就绪。仅在会话元数据明确标识时显示 Orca 或 T3 Code。 |
| Antigravity CLI 状态 | 每 750 毫秒检查当前用户的 agy 进程与活跃会话锁，结合 CLI 的 `conversation_summaries.db` 执行、等待和最近活动字段，过滤额度和历史查询。没有更新的旧会话、过短的请求或 CLI 存储格式变更可能导致漏报。 |
| 历史用量 | 从可选的 `~/Library/Application Support/Token Monitor/daily-history-calendars.json` 只读本时区按日、来源与模型的 Token 汇总。只取 days，避免叠加重复的 liveDays。历史上的其他来源由该文件提供。 |
| 今日汇总 | 按来源合并。已有历史汇总时以文件更新时间为界，只添加时间较新的逐次用量，若只有会话汇总则与同来源当日计数取较大值。无对应历史时直接使用 CLI 记录。快照写入时间与实际采集时间可能不同，交界处存在短暂误差。 |
| Codex 用量 | 使用 sessions 和 archived_sessions 的 `token_count` 增量，按会话和事件去重，排除分支会话回放。归档只计用量。 |
| Antigravity CLI 用量 | 只读 `~/.gemini/antigravity-cli/conversations` 内 CLI 轨迹的生成元数据，统计 input、output、cache read 和 cache write。思考 Token 已包含在输出中。缺失模型标识的用量只进总数。 |
| Grok Build 状态 | 读取本机 `~/.grok/sessions` 的 `events.jsonl` 与 `updates.jsonl`，合并同一轮的状态。支持交互提问和 `-p`、`--single`、`--prompt-file`、`--prompt-json` 等单次运行。等待模型与重试显示 Run，明确要求审批或输入显示 Wait，完成或取消后回到 Idle。无新事件时执行状态最长保留两分钟，等待最长保留十五分钟。约每三秒采样，过短的回合可能只更新最近活动时间。 |
| Grok Build 用量 | 同一会话仅取一份 `signals.json` 的 `contextTokensUsed` 快照，按最后活动日与主模型归集。与历史汇总重叠时，今天取两者较大值。采用上下文估算时，今日数字和受影响的模型带有 ≈，上下文压缩后可能下降。该值不能还原逐轮账单。 |
| Grok Build 额度 | 调用 `grok usage --json`，无有效结果时尝试 CLI 的 `grok agent stdio` 账单查询。识别明确提供的周期、已用比例与重置时间。未提供比例时不按预付余额、上下文长度或历史 Token 推算。 |
| Grok Build Dashboard | 两个命令都未提供额度时，从 `~/.grok/trusted_folders.toml` 选取已经信任且无本地 `.grok` 的目录，在独立伪终端启动 Dashboard。只在识别出内置命令补全后调用 `/usage`。不接管现有终端，不确认目录信任，不保存终端输出。无可用目录、格式不匹配或超时时回报不可用。 |
| Claude Code 与 Gemini CLI | 从本地会话中读取调用、工具事件及用量。Claude 同一消息更新只计一次，Gemini 支持 JSON 与 JSONL。超过两分钟未更新的执行标记自动清除。 |
| OpenCode 与 Hermes | 只读本机 SQLite。OpenCode 按消息，Hermes 按会话下各模型最后使用时间归集，跨日会话可能有日期偏差。 |
| Pi 与 Oh My Pi | 从本地 JSONL 提取模型、输入输出及缓存用量，处理分支和重复记录，按事件推断等待或运行。 |
| Cursor、GitHub Copilot、Kiro | 按回合、活跃文件及明确的非交互命令检测状态。Cursor 按最后用户事件和 45 秒内的修改时间估计，另两种工具未完成的回合按两分钟超时。Kiro 同时读取本地 Token 表。Cursor 和 Copilot 仅在历史日历提供用量时显示对应计数。 |
| Codex 额度 | 每分钟通过本机 `codex app-server --stdio` 查询 `account/rateLimits/read`。实时数据缺失时允许使用 30 分钟内的 Codex 会话快照，标注快照时间，过期窗口自动剔除。快照不推算可重置次数。 |
| Antigravity | 额度只取 `agy usage --json`，会话时间由 `agy conversations list` 和 CLI 元数据补充。优先展示 Gemini 额度池，缺失时使用返回的第一个有效池。不同额度池不相加。活动时间精确至分钟。 |
| 最近使用排序 | 按会话活动时间排序。刷新或修改界面偏好不会伪造使用记录。 |

Grok Build 有数据时约每三分钟查询，失败后约五分钟重试，需订阅、团队托管或缺少受信任目录时改为每小时检查。可手动刷新。无有效数值时保留主面板的原因提示，跳过额度轮播与组件名额。账户鉴权由各自的 CLI 处理。

Grok 两种数据格式的测试依据包括本机 CLI 帮助和公开的 [CLI 输出样例](https://github.com/steipete/CodexBar/blob/main/Tests/CodexBarTests/GrokUsageCommandTests.swift)与 [ACP 响应样例](https://github.com/steipete/CodexBar/blob/main/Tests/CodexBarTests/GrokACPUnknownUsageTests.swift)。CLI 版本或终端界面变化可能影响识别。

查询额度需本机 CLI 已安装并登录。没有证据的字段显示横线。状态反映本地事件，Wait 也可能是工具执行中。命令处理超时后会停止本应用创建的查询进程。会话默认位于 `~/.codex/sessions`，也支持进程环境中的绝对路径 `CODEX_HOME`。超过 1 MiB 的单行或包含损坏数据的记录可能被忽略，旧日期目录新出现的会话最长约一分钟后发现。用量用于本机观察，不能替代提供商账单。

## 工程与存储

- `App/` 提供菜单栏、界面、偏好及刷新调度。状态图标为原生绘制，风车和齿轮使用原版形状及转速，并适配黑白显示。
- `Readers/` 提供本机会话增量读取和 CLI 查询。
- `Shared/` 定义本应用和扩展使用的展示数据格式。扩展通过只读沙盒例外访问专用目录。厂商标识取自 [Lobe Icons](https://github.com/lobehub/lobe-icons)，许可证位于 `Project/LobeIcons-LICENSE.txt`。
- `Widget/` 提供三个 WidgetKit 尺寸。`Project/` 存放打包配置，`Tooling/Icon.swift` 将 `Project/Orbit.png` 打包为多尺寸的 `Orbit.icns`。
- 主应用标识为 `io.github.chenshanghu749beep.AgentPulseNext`，扩展标识为 `io.github.chenshanghu749beep.AgentPulseNext.Glance`。
- 应用用自己的偏好域保存显示设置。仅向 `~/Library/Application Support/Agent Pulse Next/glance.json` 发布状态、图标、最近七日曲线、112 天用量、今日各模型用量、额度及时间。快照权限为 0600，不包含消息、工具参数、登录凭据或会话标题。
- 这是一个独立 Git 仓库，构建时无需访问同级项目。未提供路由切换、账号导入、配置迁移、自动安装或后台开机启动功能。

## 检查

```sh
./test.sh
./test.sh --live
"out/Orbit.app/Contents/MacOS/Orbit" --inspect
codesign --verify --strict --deep "out/Orbit.app"
```

默认测试使用合成数据与临时文件，检查十款图标在三种状态下的 2,160 帧。原生菜单栏、面板及组件预览写在 `out/`。带 `--live` 时额外核验本机用量、状态、三个额度 CLI 和 GitHub 正式版检查。`--inspect` 一次性执行实际读取和快照构造，仅报告字段是否可用，不创建菜单栏项目或写入组件快照。基础额度查询失败时返回非零退出码。Grok 的订阅限制及诊断单独输出。

扩展使用 `_NSExtensionMain` 作为启动入口。验证安装时，除签名和注册检查外，还应在桌面图库中实际搜索名称并添加组件，确认可以读取本机数据。

构建脚本生成本地临时签名的应用包，未进行 Developer ID 公证或发布。
