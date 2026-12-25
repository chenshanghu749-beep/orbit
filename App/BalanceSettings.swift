import SwiftUI

struct BalanceSettings: View {
    @ObservedObject var monitor: Console
    let jade: Color
    @State private var input = ""
    @State private var removing = false

    private var configured: Bool { monitor.options.codeAPIAgents != nil }
    private var busy: Bool { monitor.balance.operation != nil }
    private var canConnect: Bool { !busy && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Agent 活动页显示额度")
                Spacer()
                Toggle("显示额度", isOn: $monitor.options.showAgentQuota)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("CodeAPI").font(.system(size: 15, weight: .semibold))
                    Text("codeapi.nexita.net").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if configured {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(monitor.balance.display).font(.system(size: 18, weight: .semibold)).monospacedDigit()
                        if let date = monitor.balance.updated {
                            Text("更新于 \(date.formatted(date: .omitted, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button { monitor.updateBalance(.refresh) } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 24, height: 24)
                    }.buttonStyle(.plain).foregroundStyle(jade).disabled(busy).accessibilityLabel("刷新余额")
                } else {
                    Text("未连接").font(.caption).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    SecureField(configured ? "输入新 Key 以替换" : "输入 CodeAPI Key", text: $input)
                        .textFieldStyle(.roundedBorder).disabled(busy).onSubmit { connect() }
                    Button("粘贴") {
                        if let value = NSPasteboard.general.string(forType: .string) { input = value }
                    }.disabled(busy)
                    Button(configured ? "验证并替换" : "验证并保存") { connect() }
                        .disabled(!canConnect)
                }
                Text("Key 仅保存在本机钥匙串，用于向 CodeAPI 查询美元余额。")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Group {
                    if busy {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text(monitor.balance.operation == .connect ? "正在验证…" : "正在更新…")
                        }
                    } else if let error = monitor.balance.editingError ?? monitor.balance.error {
                        Text(error).foregroundStyle(.orange)
                    } else if configured {
                        Text("已连接 · 每 5 分钟刷新").foregroundStyle(jade)
                    } else {
                        Text("连接后可在主面板查看余额。")
                    }
                }.frame(height: 16).font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Text("关联 Agent")
                Spacer()
                Menu {
                    ForEach(Agents.keys, id: \.self) { key in
                        Toggle(Agents.name(key), isOn: association(key))
                    }
                } label: {
                    Text(associationText).truncationMode(.tail)
                }
                .frame(width: 210).disabled(!configured || busy)
            }
            Text("关联后，Agent 活动页将显示此账户余额。多个 Agent 共用同一余额。")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if configured {
                HStack {
                    if removing {
                        Text("从钥匙串移除 Key 并解除关联？").font(.caption)
                        Spacer()
                        Button("取消") { removing = false }
                        Button("确认移除", role: .destructive) {
                            clearInput()
                            monitor.updateBalance(.disconnect)
                        }
                    } else {
                        Button("移除 Key", role: .destructive) { removing = true }
                            .buttonStyle(.plain).foregroundStyle(.red)
                    }
                }.controlSize(.small).disabled(busy).frame(height: 23)
            }
        }
        .padding(.vertical, 16)
        .onDisappear { clearInput() }
        .onChange(of: monitor.panelVisible) { if !monitor.panelVisible { clearInput() } }
    }

    private func clearInput() {
        input = ""
        removing = false
    }

    private func connect() {
        guard canConnect else { return }
        monitor.updateBalance(.connect, key: input)
        clearInput()
    }

    private func association(_ key: String) -> Binding<Bool> {
        Binding(get: { monitor.options.codeAPIAgents?.contains(key) == true }, set: { selected in
            guard var agents = monitor.options.codeAPIAgents else { return }
            if selected { agents.insert(key) } else { agents.remove(key) }
            monitor.options.codeAPIAgents = agents
        })
    }

    private var associationText: String {
        guard let keys = monitor.options.codeAPIAgents else { return "默认关联 Codex" }
        let names = Agents.keys.filter(keys.contains).map(Agents.name)
        if names.isEmpty { return "仅在主面板显示" }
        if names.count == 1 { return names[0] }
        return "\(names[0]) 等 \(names.count) 个"
    }
}
