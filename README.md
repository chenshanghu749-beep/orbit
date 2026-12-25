<p align="center">
  <img src="Project/Orbit.png" width="80" alt="Orbit">
</p>
<h1 align="center">Orbit</h1>
<p align="center">
  在 Mac 上，一眼看清哪些 Agent 在运行，哪些在等你。
</p>
<p align="center">
  <a href="https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.7/Orbit-0.8.7-arm64.dmg"><strong>下载 Orbit v0.8.7</strong></a>
  · <a href="https://github.com/chenshanghu749-beep/orbit/releases/latest">更新日志</a>
  · <a href="docs/guide.md">使用指南</a>
  · <a href="README_EN.md">English</a>
</p>

## 简介

Orbit 是一款原生 macOS 应用，支持 Codex、Claude Code、OpenCode 等 AI 编程助手。多个任务并行时，你可以直接在菜单栏和桌面小组件查看运行状态、Token 用量和剩余额度，无需逐个切回终端。

## 菜单栏

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/menubar-dark.png">
    <img src="docs/assets/menubar-light.png" width="100%" alt="菜单栏红绿灯依次显示红灯 Run、黄灯 Wait、绿灯 Idle，旁边是 Codex 的剩余额度 82%">
  </picture>
</p>

**红灯 Run** 表示正在执行，**黄灯 Wait** 表示可能需要审批或输入，**绿灯 Idle** 表示空闲。

点击图标查看各 Agent 的用量和剩余额度，以及你添加的厂商余额。右键打开设置，可选红绿灯等 11 款图标。

## 桌面小组件

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/widgets-dark.png">
    <img src="docs/assets/widgets-light.png" width="100%" alt="Orbit 小、中、大三种桌面小组件，展示七天用量曲线、额度重置倒计时、活动热力图和模型排行">
  </picture>
</p>

右键点击桌面，选择「编辑小组件」，搜索 **Orbit**。三种尺寸都显示今日 Token 用量和近 7 天趋势。中号和大号显示额度重置倒计时，大号还提供 16 周活动热力图和今日模型用量排行。

在这组演示数据中，菜单栏的 **82%** 对应小组件里 Codex 的 5 小时剩余额度。

## 安装

需要 **Apple 芯片和 macOS 14 或更高版本**。升级前先在 Orbit 面板右下角点「退出」。打开 DMG，将 **Orbit.app** 拖入「应用程序」，按提示替换旧版，再从「应用程序」启动。

应用采用临时签名，未经 Apple 公证。首次打开前请核对 [SHA-256](https://github.com/chenshanghu749-beep/orbit/releases/download/v0.8.7/SHA256SUMS.txt)，详见[安装指南](docs/guide.md#下载安装)。

[支持的 Agent](docs/guide.md#数据来源与限制) · [隐私说明](docs/guide.md#隐私与兼容性) · [构建与测试](docs/guide.md#构建与测试)

## 支持项目

如果 Orbit 对你有帮助，可以通过微信支持项目的持续维护。

<details>
  <summary>点击展开微信收款码</summary>

  <p align="center">
    <img src="docs/assets/wechat-pay.jpg" width="320" alt="支持 Orbit 的微信收款码">
  </p>
</details>
