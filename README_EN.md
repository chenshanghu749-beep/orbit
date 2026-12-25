<p align="center">
  <img src="Project/Orbit.png" width="80" alt="Orbit">
</p>
<h1 align="center">Orbit</h1>
<p align="center">
  See which agents are working and which are waiting for you.
</p>
<p align="center">
  <a href="https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.7/Orbit-0.8.7-arm64.dmg"><strong>Download v0.8.7</strong></a>
  · <a href="https://github.com/chenshanghu749-beep/orbit/releases/latest">Releases</a>
  · <a href="docs/guide-en.md">Guide</a>
  · <a href="README.md">简体中文</a>
</p>

## About Orbit

Orbit is a native macOS app for developers who use Codex, Claude Code, OpenCode, and other AI coding assistants. When several tasks run at once, you can check activity, token usage, and remaining quotas from the menu bar or desktop widgets without switching between terminals.

## Menu bar

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/menubar-dark.png">
    <img src="docs/assets/menubar-light.png" width="100%" alt="The menu bar cycles through red Run, yellow Wait, and green Idle next to the remaining Codex quota of 82%">
  </picture>
</p>

**Red (Run)** means an agent is working. **Yellow (Wait)** means it may need your approval or input. **Green (Idle)** means no active session was detected.

Click to see usage and quotas by agent, plus any provider balances you’ve added. Right-click to choose from 11 icons, including the traffic lights.

## Desktop widgets

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/widgets-dark.png">
    <img src="docs/assets/widgets-light.png" width="100%" alt="Small, medium, and large Orbit widgets with a seven-day usage chart, quota reset times, an activity heatmap, and top models">
  </picture>
</p>

Right-click the desktop, choose **Edit Widgets**, and search for **Orbit**. All three sizes show today’s tokens and the seven-day trend. Medium and large widgets add quota reset times. The large widget also shows 16 weeks of activity and today’s top models.

In the sample data above, **82%** in the menu bar matches the remaining five-hour Codex quota in the widgets.

## Install

Requires **Apple silicon and macOS 14 or later**. If upgrading, click **退出** (Quit) in the lower-right corner of the Orbit panel first. Open the DMG, drag **Orbit.app** to **Applications**, replace the old copy if prompted, and launch Orbit from Applications. The interface is in Simplified Chinese with English status labels.

Orbit is signed ad hoc and hasn’t been notarized by Apple. Follow the [installation guide](docs/guide-en.md#install-orbit) to verify the [SHA-256 checksum](https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.7/SHA256SUMS.txt) before opening it.

[Supported agents](docs/guide-en.md#data-sources-and-limits) · [Privacy](docs/guide-en.md#privacy-and-compatibility) · [Build and test](docs/guide-en.md#building-and-testing)

## Support Orbit

If Orbit helps you, you can support ongoing development via WeChat Pay.

<details>
  <summary>Show the WeChat Pay collection code</summary>

  <p align="center">
    <img src="docs/assets/wechat-pay.jpg" width="320" alt="WeChat Pay collection code for supporting Orbit">
  </p>
</details>
