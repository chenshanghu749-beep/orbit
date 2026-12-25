<p align="center">
  <img src="Project/Orbit.png" width="124" alt="Orbit">
</p>
<h1 align="center">Orbit</h1>
<p align="center">
  See which coding agents are running, which need attention, and how much quota remains — right from your Mac menu bar.
</p>
<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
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
  <a href="https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.5/Orbit-0.8.5-arm64.dmg"><strong>Download Orbit v0.8.5 · Apple silicon</strong></a>
  · <a href="https://github.com/chenshanghu749-beep/orbit/releases/latest">Latest release</a>
  · <a href="https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.5/SHA256SUMS.txt">SHA-256</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/overview-dark.png">
    <img src="docs/assets/overview-light.png" width="47%" alt="Overview with today’s tokens, the seven-day trend, and quotas for three providers">
  </picture>
  &nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/activity-dark.png">
    <img src="docs/assets/activity-light.png" width="47%" alt="Agent activity with 11 rows of status, daily tokens, and remaining quotas">
  </picture>
</p>
<p align="center">
  <em>Overview and Agent activity. Screenshots use sample data and include light and dark variants.</em>
</p>

## Install Orbit

Requires **macOS 14 or later** on a Mac with **Apple silicon**. The app uses Simplified Chinese, with English status labels in the menu bar.

1. Download [Orbit-0.8.5-arm64.dmg](https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.5/Orbit-0.8.5-arm64.dmg). To check the download, save [SHA256SUMS.txt](https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.5/SHA256SUMS.txt) beside the DMG and run `shasum -a 256 -c SHA256SUMS.txt` in that folder.
2. Quit Orbit or Agent Pulse Next if it’s running. Open the DMG and drag **Orbit.app** to **Applications**.
3. Launch Orbit from Applications. Click the Orbit icon in the menu bar. For plan quotas, sign in to the relevant CLI on this Mac.

> The app is signed ad hoc, without a Developer ID signature or Apple notarization. macOS may block the first launch. Check the source and checksum, then see [Apple’s guide to opening apps safely](https://support.apple.com/en-us/102445).

## Using Orbit

- **Click the menu bar icon** to see today’s token count and the last seven days of usage. Hover over the chart to read a daily total. The rightmost point is today.
- **Click the status row** to open **Agent 活动** (Agent activity). Its 11 rows show status, daily tokens, and available quotas, with waiting sessions first. Turn off **显示额度** to hide the quota column on this page. Click a token count for its exact value.
- **Right-click the menu bar icon** to open **显示设置** (Display settings). Choose the status icon, state text, provider logo, and quota. The preview updates as you choose. The logo accompanies the quota. Providers rotate every 3, 5, 10, or 15 seconds without changing the item’s width.
- **Choose the quota format.** New installations show a single remaining percentage, preferring the five-hour window and otherwise using the shortest one. Upgrades preserve your existing layout. Select **仅百分比 · 优先 5h** to switch. **周期和百分比** shows up to two periods (such as `7d 75%`). **重置时间和百分比** shows the time until reset (such as `3d 75%`), using hours below one day, minutes below one hour, and `—` for missing or expired times.
- **Choose one of 10 icons** under **状态图标**. The default is **卫星** (Satellite). Hover over an icon to preview Run, Wait, and Idle for two seconds each. Click to change the menu bar icon. Under **面板外观**, choose the system appearance, light mode, or dark mode.

<p align="center">
  <img src="docs/assets/satellite.gif" width="384" alt="Satellite shows a stationary blue ring for Load, a fast orbit for Run, a slower orbit for Wait, and a white checkmark on green for Idle">
</p>

| Status | What it means | Satellite |
| --- | --- | --- |
| `Load` | Orbit is reading its first samples | Stationary blue ring |
| `Run` | An agent is working | A red-orange dot circles the ring every 1.2 seconds |
| `Wait` | An agent may need approval or input. Some tools also report this state while running. | An amber dot circles the ring every 3 seconds |
| `Idle` | No active session detected | Stationary white checkmark on green |

When the status changes from Run or Wait to Idle, Orbit draws the checkmark once and leaves it in place. If the first reading is Idle, the checkmark appears immediately. The checkmark alone cannot tell you whether a task succeeded.

The satellite uses the blue ring from the Orbit app icon. The monochrome rocket points up and to the right as it spins around its nose-to-tail axis. One turn takes about 1 second in Run, 2.2 seconds in Wait, and 5.3 seconds in Idle. The nozzle shows three, two, and one exhaust lines respectively. Other options include traffic lights, a light bulb, a pinwheel, gears, a terminal, an equalizer, bouncing balls, and a pixel bunny.

If you used Ring (圆环), Orbit (轨道), or Pulse (脉冲) in v0.8.2, the upgrade selects Satellite and keeps your other display preferences. Icon animations now follow the macOS Reduce Motion setting. The separate animation switch has been removed.

### Reading quotas

<p align="center">
  <img src="docs/assets/quota-time.png" width="460" alt="Quota periods on the left. Reset times on the right show 45m for a single quota and 59m and 3d for two quotas.">
</p>

Install and sign in to the relevant CLI on this Mac. Under **剩余额度**, each row shows a provider’s **remaining** quota, with five-hour and weekly limits side by side when available. Click a window for the exact reset time. **可重置** shows the number of manual resets left. A zero means you’ve used them all. A dash means the CLI didn’t report a value.

**CodeAPI balance.** In **显示设置 → 额度与余额**, enter your CodeAPI key and click **验证并保存**. After verification, the main panel shows the USD balance separately. Orbit refreshes it every five minutes and on demand. **关联 Agent** initially links Codex. Linked agents show the shared account balance in the activity list. Unlink an agent to restore its regular quota display.

The **Grok Build** row combines activity and daily tokens from Cursor and Grok Build but displays only one quota. Orbit automatically queries the Cursor CLI account online for plan quota and daily usage. If no quota is available and `grok` is installed, Orbit checks the Grok CLI instead. To use your Cursor account, run `cursor-agent login` in Terminal and click refresh in the main panel. A desktop sign-in alone is insufficient.

### Desktop widgets

Right-click the desktop, choose **Edit Widgets**, then search for **Orbit**. All three sizes show a snapshot of the current status and prioritize up to two providers by recent activity. The medium widget compares today’s usage with the first day of the seven-day chart. The large widget adds a 16-week activity grid and today’s top models. The active-day count can include earlier history.

Keep Orbit running to refresh the data. WidgetKit schedules updates. After two minutes without fresh data, the last update time replaces the live status.

If a widget stops updating after an upgrade, reopen Orbit. On launch, Orbit checks for a widget process left over from the previous version. If it finds one, it asks that process to quit and requests a refresh. Your widget stays in place.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/settings-dark.png">
    <img src="docs/assets/settings-light.png" width="44%" alt="Display settings and 10 status icons">
  </picture>
  &nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/widget-large-dark.png">
    <img src="docs/assets/widget-large-light.png" width="49%" alt="Large widget with activity and model totals">
  </picture>
</p>

<details>
  <summary>Show the small and medium desktop widgets</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/widget-small-dark.png">
    <img src="docs/assets/widget-small-light.png" width="27%" alt="Small desktop widget">
  </picture>
  &nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/widget-medium-dark.png">
    <img src="docs/assets/widget-medium-light.png" width="58%" alt="Medium desktop widget">
  </picture>
</p>

</details>

## Checking for updates

Orbit checks [GitHub Releases](https://github.com/chenshanghu749-beep/orbit/releases) at launch and every six hours. In **显示设置**, turn off **自动检查更新** to disable scheduled checks, or click **检查更新** to check manually. Background checks only notify you. Click **更新并重启** to download and verify the package, replace the current app, and reopen Orbit. You can cancel the download or close the panel and let it continue. Release notes open separately.

Older versions need one manual upgrade to get this feature. Run Orbit from a writable Applications folder. If the Apple Silicon package or verification data is missing, Orbit offers a manual download. You can retry a failed update or download it manually. If the new app exits immediately, the helper tries to restore and reopen the previous version.

Orbit checks GitHub's file size and SHA-256, the app and widget identifiers and versions, system compatibility, and code signatures. Current builds use ad hoc signatures. The checks rely on this GitHub repository and cannot independently authenticate the publisher.

Orbit uses GitHub’s [latest release API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release) and accepts stable tags in the form `vX.Y.Z` with a matching HTTPS release page in this repository. Requests exclude account credentials, session data, and local paths.

## Data sources and limits

Orbit can miss brief requests or changes in CLI output formats. Check your provider’s billing records for exact charges.

| Agent | Activity and token data |
| --- | --- |
| Codex | Checks local sessions about every three seconds. After 15 minutes without activity, the session appears idle. Counts unique `token_count` events from active and archived sessions, skipping replayed events from forks. The main panel shows Orca (including `orca_desktop`) or T3 Code only when Codex alone is active and session metadata identifies the client. |
| Antigravity CLI | Every 750 ms, checks session locks for the CLI or open conversation databases for T3 Code ACP against the corresponding `conversation_summaries.db`. Reads generation metadata in `conversations` under `~/.gemini/antigravity-cli` and `~/.t3/userdata/providers/antigravity/<hash>/antigravity-acp`. Deduplicates by message ID and counts input, output, cache reads, and cache writes. Output includes thinking tokens. |
| Grok Build | Reads `events.jsonl` and `updates.jsonl` under `~/.grok/sessions`. Without fresh events, running status expires after two minutes and waiting status after 15 minutes. Orbit marks context-based estimates with **≈**. They can decrease after context compaction. |
| Claude Code and Gemini CLI | Reads local session records and tool events. Repeated Claude message updates count once. Gemini supports JSON and JSONL. |
| OpenCode and Hermes | Reads local SQLite databases. OpenCode tracks session, message, and tool state for clients including T3 Code and deduplicates usage by message ID across legacy and V2 tables. Hermes assigns usage to the last activity for each model in a session, which can shift counts across midnight. |
| Pi and Oh My Pi | Reads local JSONL events, including model and cache usage, and accounts for branches and duplicate records. |
| Cursor, GitHub Copilot, and Kiro | Infers activity from local turns, file changes, and commands. Kiro also has a local token table. Copilot tokens and past days of Cursor usage require the optional history file. |

### Quota sources

- **Codex** — Orbit queries `account/rateLimits/read` through `codex app-server --stdio` about once a minute. If that fails, it can display a timestamped session snapshot up to 30 minutes old. Expired windows are dropped. Snapshots cannot supply manual reset counts.
- **Antigravity** — Only `agy usage --json` supplies quotas. Orbit prefers the Gemini pool and otherwise uses the first valid pool. It never adds pools together. CLI metadata and `agy conversations list` supply activity times.
- **Cursor** — Orbit automatically queries the CLI account’s current billing cycle and token totals since local midnight. It uses the reported plan percentage or, if absent, included spend divided by the plan limit. On-demand spending is excluded. Daily input, output, cache read and cache write tokens can still appear when plan data is missing. The larger of the online and historical daily counts is used.
- **Grok Build** — If the Cursor query yields no quota, Orbit tries `grok usage --json`, then the billing query in `grok agent stdio`. As a fallback, it can run the dashboard’s `/usage` command in a separate terminal session inside an already trusted directory. It leaves existing terminals alone, never approves trust prompts, and discards terminal output. If no quota is available, the main panel explains why and the quota carousel and widgets skip Grok.

The Grok Build row refreshes roughly every three minutes when quota is available. After an error, Orbit usually retries in five minutes. Sign-in, subscription, team-managed quota, or trusted directory restrictions can extend that interval to an hour. Click refresh to retry sooner.

Grok parser tests use CLI help and public [CLI output examples](https://github.com/steipete/CodexBar/blob/main/Tests/CodexBarTests/GrokUsageCommandTests.swift) and [ACP response examples](https://github.com/steipete/CodexBar/blob/main/Tests/CodexBarTests/GrokACPUnknownUsageTests.swift).

### How daily totals work

Orbit groups usage by local date and source. It can supplement the `days` entries in `~/Library/Application Support/Token Monitor/daily-history-calendars.json` with newer local events. When only session totals exist, Orbit takes the larger of the historical and local counts for today. File timestamps can cause a brief discrepancy during refresh. For Grok, the estimate uses the most recent context size per session, so it cannot reconstruct per-turn charges.

Days with no records inside the observed range count as zero. Dates outside that range stay blank. For Codex, Orbit reads `~/.codex/sessions` by default and honors an absolute `CODEX_HOME` path. It may skip malformed records or lines over 1 MiB.

## Privacy and compatibility

Each CLI handles sign-in. **Starting in v0.8.2, Orbit queries Cursor usage automatically, regardless of the previous switch setting.** When it detects a Cursor or Grok command, data directory, or activity record, Orbit attempts to read the Cursor CLI access token from macOS Keychain. It uses the token only for `GetCurrentPeriodUsage` and `GetAggregatedUsageEvents` at `https://api2.cursor.sh`. Orbit never saves the token, reads the refresh token, or decrypts the desktop login. Changes to Cursor’s endpoints may affect availability.

Orbit queries `https://codeapi.nexita.net/v1/usage` only after you provide a CodeAPI key. The key stays in your local macOS login Keychain. Orbit verifies a replacement before saving it. **移除 Key** deletes Orbit’s key and clears the linked agents. Neither the key nor the balance is written to display preferences or widget snapshots.

Orbit writes the widget snapshot to `~/Library/Application Support/Agent Pulse Next/glance.json` with owner-only permissions (`0600`). It contains the status, icon, quota windows, usage history, model totals, and timestamps. It excludes messages, tool arguments, session titles, and login credentials. The widget extension has read-only access to this directory.

Orbit was previously called Agent Pulse Next. It keeps the original data directory and bundle identifiers so upgrades preserve menu bar placement, display preferences, and existing widgets.

## Building and testing

Use a Mac with Apple silicon, macOS 14 or later, and Command Line Tools with Swift 6. Run these commands from the repository root.

```sh
./build.sh
open "out/Orbit.app"
```

Run `./package.sh` to rebuild and create a DMG and `SHA256SUMS.txt` in `out/release/`. The build uses ad hoc signatures for the app, relaunch helper, and widget.

```sh
./test.sh
codesign --verify --strict --deep "out/Orbit.app"
```

The default tests use synthetic data and temporary files. They check 72 frames per icon in each of three states (Run, Wait, and Idle), for a total of 2,160 frames across 10 icons. They also cover all three widget sizes and write menu bar, panel, and widget previews to `out/`.

For optional checks against local sessions, installed CLIs, and GitHub, run `./test.sh --live`. To report data availability once without opening a menu item or writing a widget snapshot, run `out/Orbit.app/Contents/MacOS/Orbit --inspect`.

Run `./test.sh --dmg out/release/Orbit-X.Y.Z-arm64.dmg X.Y.Z` with the actual version to test package validation, replacement, and rollback in a temporary directory. This test leaves the installed app untouched.

To monitor local builds, run `./build.sh --register-local-updates` once. It records the path to `out/Orbit.app` in `local-build.txt` in the app’s data directory. Orbit compares the bundle identifier, version, and build number. Clicking an update for a local build reveals it in Finder.

### Project layout and credits

- `App/` contains the AppKit menu bar item, SwiftUI panels, preferences, and refresh scheduling.
- `Readers/` reads local sessions and queries the CLIs. `Shared/` defines the data shared with the widget.
- `Widget/` implements the three WidgetKit sizes. `Project/` and `Tooling/` contain the build configuration and icon packaging code.
- Provider logos come from [Lobe Icons](https://github.com/lobehub/lobe-icons). See the [bundled MIT license](Project/LobeIcons-LICENSE.txt).

## Support Orbit

If Orbit helps you, you can support ongoing development via WeChat Pay.

<details>
  <summary>Show the WeChat Pay collection code</summary>

  <p align="center">
    <img src="docs/assets/wechat-pay.jpg" width="320" alt="WeChat Pay collection code for supporting Orbit">
  </p>
</details>
