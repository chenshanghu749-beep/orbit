import SwiftUI
import AppKit

struct Panel: View {
    @ObservedObject var monitor: Console
    @Environment(\.colorScheme) private var systemScheme
    private var overrideScheme: ColorScheme? {
        switch monitor.options.tone {
        case .day: return .light
        case .night: return .dark
        case .device: return nil
        }
    }
    private var scheme: ColorScheme { overrideScheme ?? systemScheme }
    var previewDate: Date? = nil
    private var now: Date { previewDate ?? Date() }

    private var jade: Color {
        scheme == .dark ? Color(red: 0.31, green: 0.89, blue: 0.73)
                        : Color(red: 0.01, green: 0.55, blue: 0.42)
    }
    private var info: Rollup { monitor.data }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                if monitor.listingAgents {
                    symbolButton("chevron.left", "返回") { monitor.listingAgents = false }
                    Text("Agent 活动").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Toggle("显示额度", isOn: $monitor.options.showAgentQuota)
                        .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
                    Divider().frame(height: 14)
                    Button("完成") { monitor.listingAgents = false }.buttonStyle(.plain).foregroundStyle(jade)
                } else if monitor.editing {
                    symbolButton("chevron.left", "返回") {
                        if monitor.configuringBalance { monitor.configuringBalance = false }
                        else { monitor.editing = false }
                    }
                    Text(monitor.configuringBalance ? "额度与余额" : "显示设置")
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Button("完成") { monitor.editing = false }.buttonStyle(.plain).foregroundStyle(jade)
                } else {
                    AnimatedIcon(face: monitor.options.face, lamp: info.work.lamp,
                                 playing: monitor.panelVisible, height: 16, sampled: info.work.sampled)
                    Text("Orbit").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    symbolButton("arrow.clockwise", "刷新额度") { monitor.refresh() }
                        .disabled(monitor.refreshing)
                    symbolButton("slider.horizontal.3", "显示设置") { monitor.editing = true }
                }
            }.frame(height: 46)
            Divider().opacity(0.48)
            if monitor.listingAgents {
                agentList
            } else if monitor.editing && monitor.configuringBalance {
                BalanceSettings(monitor: monitor, jade: jade)
            } else if monitor.editing {
                configuration
            } else {
                mainBody
            }
            Divider().opacity(0.48)
            HStack(spacing: 6) {
                if let stage = monitor.versionCheck.stage {
                    updateProgress(stage)
                } else if monitor.listingAgents {
                    Text("\(Agents.keys.count) 个 Agent")
                } else if monitor.editing {
                    Text("v" + VersionCheck.installed).monospacedDigit()
                    if monitor.versionCheck.available != nil { updateLink }
                    else {
                        Text(monitor.versionCheck.summary)
                            .lineLimit(1).accessibilityHint(monitor.versionCheck.details)
                    }
                } else if monitor.versionCheck.available != nil {
                    updateLink
                } else if monitor.writeFailed {
                    Text("无法更新小组件").foregroundStyle(.orange)
                } else if monitor.refreshing {
                    ProgressView().controlSize(.mini)
                    Text("正在更新额度…")
                } else if let timestamp = info.lastAttempt {
                    Image(systemName: info.issues.isEmpty ? "clock" : "exclamationmark.circle")
                    Text(info.issues.isEmpty ? "更新于" : "最近尝试")
                    Text(timestamp, format: .dateTime.hour().minute().second()).monospacedDigit()
                } else {
                    Text("等待更新")
                }
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
                    .buttonStyle(.plain)
                    .disabled(monitor.versionCheck.stage != nil && !monitor.versionCheck.canCancel)
                    .accessibilityHint("退出 Orbit")
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary)
            .frame(height: 35)
        }
        .padding(.horizontal, 18)
        .frame(width: 406)
        .background(scheme == .dark ? Color(red: 0.113, green: 0.126, blue: 0.147)
                                    : Color(red: 0.985, green: 0.987, blue: 0.99))
        .environment(\.colorScheme, scheme)
        .preferredColorScheme(overrideScheme)
        .font(.system(size: 13))
        .lineLimit(1)
    }

    @ViewBuilder private var updateLink: some View {
        let check = monitor.versionCheck
        if let release = check.available {
            if let error = check.updateError {
                Label("更新失败", systemImage: "info.circle").foregroundStyle(.orange).detailOnClick(error)
            }
            Button {
                if release.url.isFileURL { NSWorkspace.shared.activateFileViewerSelecting([release.url]) }
                else if check.hasInstaller { monitor.installUpdate(release) }
                else { NSWorkspace.shared.open(release.url) }
            } label: {
                HStack(spacing: 4) {
                    if release.url.isFileURL { Image(systemName: "folder") }
                    else { Image(systemName: check.hasInstaller ? "arrow.down.circle.fill" : "arrow.up.right.square") }
                    Text(check.actionTitle)
                }
            }
            .buttonStyle(.plain).fontWeight(.medium).foregroundStyle(jade)
            .disabled(check.checking)
            .accessibilityHint(check.details)
            if check.hasInstaller {
                if check.updateError == nil {
                    symbolButton("doc.text", "查看 GitHub 发布说明") { NSWorkspace.shared.open(release.url) }
                } else {
                    Button("手动下载 ↗") { NSWorkspace.shared.open(release.url) }
                        .buttonStyle(.plain).accessibilityHint("打开 GitHub 发布页")
                }
            }
        }
    }

    @ViewBuilder private func updateProgress(_ stage: OrbitUpdate.Stage) -> some View {
        switch stage {
        case .downloading(let percent):
            Text("正在下载 \(monitor.versionCheck.available?.version ?? "")")
            ProgressView(value: Double(percent), total: 100)
                .progressViewStyle(.linear).tint(jade).frame(width: 80)
            Text("\(percent)%").monospacedDigit().frame(width: 34, alignment: .trailing)
            Button("取消") { monitor.cancelUpdate() }
                .buttonStyle(.plain).foregroundStyle(jade).accessibilityHint("取消下载")
        case .preparing, .restarting:
            ProgressView().controlSize(.mini)
            Text(stage == .preparing ? "正在准备安装…" : "正在重启 Orbit…")
        }
    }

    private func symbolButton(_ name: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 14.5, weight: .medium))
                .frame(width: 24, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(title)
    }

    private var mainBody: some View {
        VStack(spacing: 0) {
            Button { monitor.listingAgents = true } label: {
                HStack(spacing: 7) {
                    Text(info.work.sources).fontWeight(.semibold)
                    if !info.work.clients.isEmpty && info.work.sources == "Codex" {
                        Text(info.work.clients.joined(separator: " · ")).foregroundStyle(.secondary)
                    } else if let time = info.work.recentActivity, info.work.lamp == .clear {
                        Text(time, style: .relative).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Circle().fill(info.work.lamp.readable).frame(width: 7, height: 7)
                    Text(info.work.englishText).fontWeight(.medium).fixedSize()
                    Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                .frame(height: 42).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看全部 Agent")
            .accessibilityValue(info.work.description)
            TokenHistory(values: info.samples(at: now), time: now, tint: .blue, estimated: info.grokSnapshotModels != nil)
                .accessibilityHint(info.sources.isEmpty ? "按本地日期统计全部已记录的模型" : "今日来源 · " + info.sources.map(Agents.name).joined(separator: "、")
                      + (info.grokSnapshotModels == nil ? "" : "。含 Grok Build 上下文估算。"))
                .padding(.horizontal, 13).padding(.vertical, 12)
                .background(jade.opacity(scheme == .dark ? 0.075 : 0.055),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack {
                Text("剩余额度").fontWeight(.semibold)
                Spacer()
                Text("可重置").accessibilityHint("剩余手动重置次数，— 表示未提供")
            }.font(.system(size: 12)).foregroundStyle(.secondary)
                .padding(.top, 14).padding(.bottom, 3)
            ForEach(monitor.rows, id: \.source) { row in
                limits(row)
            }
            if monitor.options.codeAPIAgents != nil {
                Divider().opacity(0.48)
                Button {
                    monitor.editing = true
                    monitor.configuringBalance = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "wallet.bifold").frame(width: 18).foregroundStyle(jade)
                        Text("CodeAPI 余额").fontWeight(.medium)
                        Spacer()
                        Text(monitor.balance.display).monospacedDigit().fontWeight(.semibold)
                            .foregroundStyle(monitor.balance.error == nil ? Color.primary : Color.orange)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.frame(height: 39).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(.bottom, 7)
    }

    private var agentList: some View {
        let signals = info.work.signals
        let budgets = monitor.rows
        let keys = info.work.orderedKeys
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Agent").frame(maxWidth: .infinity, alignment: .leading)
                Text("状态").frame(width: 51, alignment: .leading)
                Text("今日 Token").frame(width: 78, alignment: .trailing)
                if monitor.options.showAgentQuota {
                    Text("剩余额度").frame(width: 72, alignment: .trailing)
                }
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            .frame(height: 29)
            ForEach(keys, id: \.self) { key in
                let name = Agents.name(key)
                let quota = budgets.first(where: { $0.source == name })
                let signal = signals[key]
                let wait = (signal?.pending ?? 0) > 0
                let run = (signal?.active ?? 0) > 0
                let seen = signal?.latest != nil
                let estimated = key == "grok" && info.grokSnapshotModels != nil
                HStack(spacing: 6) {
                    HStack(spacing: 8) {
                        ProviderLogo(name: name).frame(width: 16, height: 16)
                        Text(name).font(.system(size: 12.5, weight: .medium)).minimumScaleFactor(0.9)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 4) {
                        Circle().fill(wait ? Lamp.pending.readable : run ? Lamp.working.readable
                            : seen ? Lamp.clear.readable : Color.secondary.opacity(0.25))
                            .frame(width: 5.5, height: 5.5)
                        Text(wait ? "Wait" : run ? "Run" : seen ? "Idle" : "—")
                            .foregroundStyle(wait || run ? Color.primary : Color.secondary)
                    }
                    .frame(width: 51, alignment: .leading)
                    Text(info.perClient[key].map { (estimated ? "≈" : "") + $0.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US"))) } ?? "—")
                        .frame(width: 78, alignment: .trailing)
                        .foregroundStyle(info.perClient[key] == nil ? Color.secondary : Color.primary)
                        .detailOnClick(info.perClient[key].map { $0.formatted() + (estimated ? " Token，按最近会话上下文估算，无法还原逐轮用量。" : " Token") } ?? "今天没有可用的 Token 记录")
                    if monitor.options.showAgentQuota {
                        agentAllowance(key, quota)
                            .frame(width: 72, alignment: .trailing)
                    }
                }
                .frame(height: 31)
                .font(.system(size: 11.5)).monospacedDigit()
                .accessibilityHint(signal?.latest.map { "最近活动  " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "尚未观测到会话")
            }
        }
        .padding(.bottom, 8)
    }

    @ViewBuilder private func agentAllowance(_ key: String, _ quota: Budget?) -> some View {
        if monitor.usesBalance(key) {
            VStack(alignment: .trailing, spacing: 0) {
                Text(monitor.balance.display).fontWeight(.medium).minimumScaleFactor(0.75)
                Text("CodeAPI").font(.system(size: 10)).foregroundStyle(.secondary)
            }
        } else if let quota, !quota.limits.isEmpty {
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(Array(quota.limits.prefix(2).enumerated()), id: \.offset) { _, limit in
                    Text("\(limit.label)  \(limit.percent)%").font(.system(size: 10.5, weight: .medium))
                }
            }
        } else if key == "grok", quota != nil {
            let label: String = if info.grokQuerying { "读取中…" }
                else if info.grokNotice == CursorUsage.Issue.login.rawValue { "请登录 CLI" }
                else if info.grokNotice == GrokAllowance.Issue.subscription.rawValue { "需 SuperGrok" }
                else { "暂无额度" }
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary).minimumScaleFactor(0.85)
                .accessibilityHint(info.grokNotice ?? "正在查询 Grok Build 套餐额度")
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }

    private func limits(_ row: Budget) -> some View {
        return HStack(spacing: 10) {
            HStack(spacing: 7) {
                ProviderLogo(name: row.source)
                    .frame(width: 18, height: 18)
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.source).font(.system(size: 13, weight: .semibold))
                    if let captured = row.sessionStamp {
                        Text("快照 " + captured.formatted(.dateTime.hour().minute()))
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            .accessibilityHint("实时额度尚未返回，显示最近的会话额度快照")

                    }
                }
            }
            .frame(width: 115, alignment: .leading)
            if row.limits.isEmpty {
                let note = switch row.source {
                case "Grok Build": info.grokQuerying ? "读取中…" : info.grokNotice
                default: monitor.diagnostics[row.source]
                }
                Text(note ?? (monitor.refreshing ? "读取中…" : "暂无额度"))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .detailOnClick(note ?? "")
            } else {
                HStack(spacing: 13) {
                    ForEach(Array(row.limits.enumerated()), id: \.offset) { _, item in
                        let color = item.percent <= 10 ? Color.orange : (row.source == "Antigravity" ? Color.blue : Color.teal)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 3) {
                                Text(item.label).font(.caption).foregroundStyle(.secondary)
                                Spacer(minLength: 2)
                                Text("\(item.percent)%").fontWeight(.semibold)
                            }
                            GeometryReader { context in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.secondary.opacity(0.15))
                                    Capsule().fill(color).frame(width: context.size.width * CGFloat(item.percent) / 100)
                                }
                            }.frame(height: 4)
                            if let date = item.renews {
                                Text(untilRenewal(date))
                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                        .detailOnClick(item.renews.map { $0.formatted(date: .abbreviated, time: .shortened) + " 重置" }
                              ?? "重置时间未知")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            Text(row.credits.map { "\($0) 次" } ?? "—")
                .fontWeight(.medium)
                .frame(width: 43, alignment: .trailing)
                .accessibilityHint(row.credits == nil ? "该 CLI 未提供可重置次数" : "剩余可重置次数")
        }
        .monospacedDigit().minimumScaleFactor(0.83)
        .frame(height: 59)
        .contentShape(Rectangle())
    }

    private func untilRenewal(_ date: Date) -> String {
        let m = Int(ceil(date.timeIntervalSince(now) / 60))
        if m <= 0 { return "等待刷新" }
        if m >= 1440 { return "\(m / 1440)d \((m / 60) % 24)h 后重置" }
        return m < 60 ? "\(m)m 后重置" : "\(m / 60)h \(m % 60)m 后重置"
    }

    private var configuration: some View {
        let options = monitor.options
        let sample = monitor.rows.first { !$0.limits.isEmpty } ??
            Budget(source: "Codex", tier: nil,
                   limits: [Allowance(minutes: 300, percent: 68, renews: now.addingTimeInterval(7200)),
                            Allowance(minutes: 10080, percent: 43, renews: now.addingTimeInterval(259200))],
                   credits: nil, activity: nil)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                optionTitle("菜单栏预览")
                Spacer()
                Image(nsImage: CompactItem.image(options: options, work: info.work, budget: sample, now: now))
                    .renderingMode(.template).foregroundStyle(.primary)
                    .overlay(alignment: .leading) {
                        if options.showBadge {
                            AnimatedIcon(face: options.face, lamp: info.work.lamp, playing: false,
                                         sampled: info.work.sampled)
                        }
                    }
                    .accessibilityLabel(options.menuCaption(work: info.work, budget: sample, now: now))
            }.frame(height: 20)
            HStack(spacing: 0) {
                Toggle("状态图标", isOn: $monitor.options.showBadge).disabled(!options.canHideBadge)
                Spacer()
                Toggle("状态文字", isOn: $monitor.options.showStatus).disabled(!options.canHideStatus)
                Spacer()
                Toggle("Logo", isOn: $monitor.options.showLogo).disabled(!options.showQuota)
                Spacer()
                Toggle("额度", isOn: $monitor.options.showQuota).disabled(!options.canHideQuota)
            }.toggleStyle(.checkbox).font(.system(size: 12.5))
            HStack(spacing: 6) {
                Text("额度")
                Picker("额度显示", selection: $monitor.options.quotaStyle) {
                    Text("仅百分比 · 优先 5h").tag(QuotaStyle.percent)
                    Text("周期和百分比").tag(QuotaStyle.period)
                    Text("重置时间和百分比").tag(QuotaStyle.countdown)
                }.labelsHidden().frame(width: 154)
                Spacer()
                Text("轮播")
                Picker("轮播间隔", selection: $monitor.options.seconds) {
                    ForEach(Options.periods, id: \.self) { Text("\($0) 秒").tag($0) }
                }.labelsHidden().frame(width: 85)
            }.disabled(!options.showQuota)
            Divider()
            IconPicker(selection: $monitor.options.face, live: info.work.lamp,
                       sampled: info.work.sampled, visible: monitor.panelVisible, jade: jade)
            Divider()
            HStack {
                optionTitle("面板外观")
                Spacer()
                Picker("面板外观", selection: $monitor.options.tone) {
                    ForEach(Tone.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 242)
            }
            Button {
                monitor.configuringBalance = true
            } label: {
                HStack {
                    Text("额度与余额")
                    Spacer()
                    Text(options.codeAPIAgents == nil ? "添加 CodeAPI Key" : "管理 CodeAPI")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }.frame(height: 22).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Divider()
            HStack {
                Toggle("自动检查更新", isOn: $monitor.options.automaticUpdates)
                    .toggleStyle(.switch).controlSize(.small)
                    .accessibilityHint("每六小时检查一次，点击更新并重启后才会下载安装。")
                Spacer()
                Button(monitor.versionCheck.checking ? "检查中…" : "检查更新") { monitor.checkVersion() }
                    .disabled(monitor.versionCheck.checking || monitor.versionCheck.stage != nil).controlSize(.small)
                    .accessibilityHint(monitor.versionCheck.details)
            }.frame(height: 23)
        }.padding(.vertical, 12)
    }

    private func optionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
    }
}

// Keep precise values available on demand without raising tooltips as the pointer moves.
private struct ClickDetail: ViewModifier {
    let detail: String
    @State private var open = false

    func body(content: Content) -> some View {
        if detail.isEmpty {
            content
        } else {
            Button { open = true } label: { content.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityHint(detail)
                .popover(isPresented: $open) {
                    Text(detail).font(.callout).lineLimit(nil)
                        .frame(maxWidth: 250, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                }
        }
    }
}

private extension View {
    func detailOnClick(_ text: String) -> some View { modifier(ClickDetail(detail: text)) }
}

// Preview motion never writes a selection or changes the live menu bar status.
struct IconPreview {
    private(set) var face: Face?
    private(set) var lamp: Lamp = .working

    func active(visible: Bool, reduceMotion: Bool) -> Face? {
        visible && !reduceMotion ? face : nil
    }

    mutating func hover(_ target: Face, inside: Bool) {
        if inside {
            face = target
            lamp = .working
        } else if face == target {
            face = nil
        }
    }

    mutating func advance() {
        lamp = switch lamp {
        case .working: .pending
        case .pending: .clear
        case .clear: .working
        }
    }
}

private struct IconPicker: View {
    @Binding var selection: Face
    let live: Lamp
    let sampled: Bool
    let visible: Bool
    let jade: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var preview = IconPreview()

    private var active: Face? { preview.active(visible: visible, reduceMotion: reduceMotion) }

    var body: some View {
        VStack(spacing: 11) {
            HStack(spacing: 10) {
                Text("状态图标").font(.system(size: 12, weight: .semibold))
                Spacer()
                if reduceMotion {
                    Text("已减弱动态效果")
                }
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary)
            .frame(height: 17)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 5), spacing: 7) {
                ForEach(Face.allCases, id: \.self) { face in
                    let chosen = selection == face
                    let playing = active == face
                    Button { selection = face } label: {
                        VStack(spacing: 5) {
                            AnimatedIcon(face: face, lamp: playing ? preview.lamp : live,
                                         playing: playing, sampled: playing || sampled)
                            Text(face.rawValue).font(.system(size: 12, weight: .medium))
                        }
                        .frame(maxWidth: .infinity).frame(height: 60)
                        .background(chosen ? jade.opacity(0.12) : Color.secondary.opacity(playing ? 0.08 : 0),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(chosen ? jade : Color.secondary.opacity(playing ? 0.42 : 0.13),
                                          lineWidth: chosen ? 1.5 : 0.75))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { preview.hover(face, inside: $0) }
                    .accessibilityLabel(face.rawValue)
                    .accessibilityValue(chosen ? "已选中" : "")
                }
            }
        }
        .onChange(of: visible) { if !visible { preview = IconPreview() } }
        .task(id: active) {
            guard let active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard !Task.isCancelled, preview.face == active else { return }
                preview.advance()
            }
        }
    }

}

private struct TokenHistory: View {
    let values: [Int?]
    let time: Date
    let tint: Color
    let estimated: Bool
    @State private var cursor: Int?

    var body: some View {
        let index = cursor ?? 6
        let count = values[index]
        return VStack(spacing: 7) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(index == 6 ? "今日 Token" : "\(label(index))  Token")
                        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                    Text(count.map { (index == 6 && estimated ? "≈" : "") + $0.formatted() } ?? "—")
                        .font(.system(size: 26, weight: .bold, design: .default))
                        .monospacedDigit().minimumScaleFactor(0.7)
                }
                Spacer()
                Text("全部模型 · 近 7 天").font(.caption).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                let width = proxy.size.width
                let maxValue = max(1, values.compactMap { $0 }.max() ?? 0)
                let gap = (width - 28) / 6
                Canvas { canvas, size in
                    var line = Path()
                    var markers = Path()
                    var previous: CGPoint?
                    for i in values.indices {
                        guard let v = values[i] else { continue }
                        let x = CGFloat(i) * gap + 14
                        let y = 5 + (1 - CGFloat(v) / CGFloat(maxValue)) * (size.height - 10)
                        let point = CGPoint(x: x, y: y)
                        if let prev = previous {
                            let dx = (point.x - prev.x) * 0.44
                            line.addCurve(to: point, control1: CGPoint(x: prev.x + dx, y: prev.y),
                                          control2: CGPoint(x: x - dx, y: y))
                        } else { line.move(to: point) }
                        if index == i || (previous == nil && (i == 6 || values[i+1] == nil)) {
                            let r: CGFloat = index == i ? 3.5 : 2
                            markers.addEllipse(in: CGRect(x: x-r, y: y-r, width: r*2, height: r*2))
                        }
                        previous = point
                    }
                    canvas.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    canvas.fill(markers, with: .color(tint))
                }
                .overlay {
                    if values.allSatisfy({ $0 == nil }) {
                        Text("暂无用量记录").foregroundStyle(.secondary).font(.caption)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): cursor = min(6, max(0, Int(((p.x - 14) / max(1, gap)).rounded())))
                    case .ended: cursor = nil
                    }
                }
            }.frame(height: 47)
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    if i > 0 { Spacer(minLength: 0) }
                    Text(i == 6 ? "今天" : label(i))
                        .frame(width: 32)
                        .foregroundStyle(i == index ? Color.primary : .secondary)
                }
            }.font(.system(size: 10.5)).monospacedDigit()
        }
    }

    private func label(_ i: Int) -> String {
        let day = Calendar.current.date(byAdding: .day, value: i - 6, to: time) ?? time
        let parts = Calendar.current.dateComponents([.month, .day], from: day)
        return "\(parts.month ?? 0)/\(parts.day ?? 0)"
    }
}
