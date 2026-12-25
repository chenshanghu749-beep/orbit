import SwiftUI

struct BalanceSettings: View {
    @ObservedObject var monitor: Console
    @Environment(\.colorScheme) private var scheme
    @State private var draft = Options.BalanceProvider(name: "", endpoint: "")
    @State private var showingForm = false
    @State private var key = ""
    @State private var removing: Options.BalanceProvider?
    @FocusState private var focused: Field?

    private enum Field { case name, endpoint, key }
    private var editing: Bool { monitor.balanceProviders.contains { $0.id == draft.id } }
    private var state: BalanceState { monitor.balance(for: draft) }
    private var busy: Bool { state.operation != nil }
    private var visible: Bool { showingForm || monitor.balanceProviders.isEmpty }
    private var canSave: Bool {
        !busy && !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !draft.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (editing || !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if visible {
                editor
            } else {
                HStack {
                    Text("每 5 分钟自动刷新").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        showingForm = true
                        focused = .name
                    } label: {
                        Label("添加厂商", systemImage: "plus")
                    }.buttonStyle(SettingsButtonStyle(prominent: true))
                }
            }
            if !monitor.balanceProviders.isEmpty {
                SettingsGroup {
                    ForEach(monitor.balanceProviders) { provider in
                        if provider.id != monitor.balanceProviders.first?.id { SettingsDivider() }
                        row(provider)
                    }
                }
            }
        }
        .tint(.primary)
        .onDisappear { reset() }
        .alert("移除厂商？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { provider in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) { monitor.updateBalance(.disconnect, for: provider) }
        } message: { provider in
            Text("从本机钥匙串移除「\(provider.name)」的 Key，停止查询其余额。")
        }
    }

    private func row(_ provider: Options.BalanceProvider) -> some View {
        let value = monitor.balance(for: provider)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: "wallet.bifold").font(.system(size: 16, weight: .medium))
                    .frame(width: 22, height: 26)
                VStack(alignment: .leading, spacing: 4) {
                    Text(provider.name).fontWeight(.medium).truncationMode(.middle)
                    Text(URL(string: provider.endpoint)?.host ?? provider.endpoint)
                        .font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                }.lineLimit(1)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(value.display).monospacedDigit().font(.system(size: 13, weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    if let updated = value.updated {
                        Text("更新于 \(updated.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.layoutPriority(1)
                if value.operation != nil {
                    ProgressView().controlSize(.small).frame(width: 22)
                } else {
                    Button { monitor.refreshBalance(provider) } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 22, height: 26)
                    }.buttonStyle(.plain).accessibilityLabel("刷新 \(provider.name) 余额")
                }
                Menu {
                    Button("编辑厂商") {
                        draft = provider
                        key = ""
                        showingForm = true
                        focused = .name
                    }
                    Button("移除厂商", role: .destructive) { removing = provider }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 26)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("管理 \(provider.name)").disabled(visible || value.operation != nil)
            }
            if let message = value.error ?? value.editingError, !visible || provider.id != draft.id {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
        }.padding(.vertical, 12).padding(.horizontal, 15)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(editing ? "编辑厂商" : "添加厂商").fontWeight(.medium)
                Spacer()
                if !editing {
                    Button("填入 CodeAPI") {
                        key = ""
                        draft.name = "CodeAPI"
                        draft.endpoint = CodeAPIBalance.preset
                        focused = .key
                    }
                    .buttonStyle(SettingsButtonStyle()).disabled(busy)
                }
            }.frame(height: 27)

            SettingsGroup {
                field("厂商名称", .name) {
                    TextField("厂商名称", text: $draft.name, prompt: prompt("例如「开发账户」"))
                        .focused($focused, equals: .name)
                        .onSubmit { focused = editing ? .key : .endpoint }
                }
                SettingsDivider()
                field("余额接口", .endpoint) {
                    TextField("余额接口", text: $draft.endpoint, prompt: prompt("https://example.com/v1/usage"))
                        .focused($focused, equals: .endpoint)
                        .onSubmit { focused = .key }
                        .disabled(editing)
                }
                SettingsDivider()
                field("API Key", .key) {
                    SecureField("API Key", text: $key, prompt: prompt(editing ? "留空保留现有 Key" : "输入厂商提供的 Key"))
                        .focused($focused, equals: .key)
                        .onSubmit { save() }
                    Rectangle().fill(.primary.opacity(0.16)).frame(width: 1, height: 14)
                    Button("粘贴") {
                        if let input = NSPasteboard.general.string(forType: .string) { key = input }
                    }
                    .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(.primary.opacity(0.85))
                }
            }.disabled(busy)

            Text(editing ? "更换接口地址请添加新厂商，现有 Key 只用于原地址。" :
                    "填写完整的 HTTPS 余额查询地址。接口需支持 GET 请求和 Bearer 鉴权，未返回币种时按美元显示。")
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            if let message = state.editingError {
                Text(message).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Image(systemName: "lock").accessibilityHidden(true)
                Text("Key 只保存在本机钥匙串")
                Spacer()
                if !monitor.balanceProviders.isEmpty {
                    Button("取消") { reset() }.buttonStyle(SettingsButtonStyle()).disabled(busy)
                }
                Button(busy ? "验证中…" : (editing && key.isEmpty ? "保存" : "验证并保存")) { save() }
                    .buttonStyle(SettingsButtonStyle(prominent: true)).disabled(!canSave)
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary)
            .padding(.top, 4)
        }
    }

    private func prompt(_ text: String) -> Text {
        Text(text).foregroundStyle(.secondary)
    }

    private func field<Content: View>(_ label: String, _ field: Field,
                                      @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return SettingsRow(title: label) {
            HStack(spacing: 9) { content() }
                .textFieldStyle(.plain).font(.system(size: 12))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10).frame(width: 350, height: 30)
                .background(scheme.settingsCanvas, in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(focused == field ? 0.72 : 0.14),
                                            lineWidth: focused == field ? 1.5 : 1).allowsHitTesting(false))
        }
    }

    private func reset() {
        if !editing && !busy && monitor.balances[draft.id] != nil { monitor.balances[draft.id] = nil }
        draft = .init(name: "", endpoint: "")
        key = ""
        focused = nil
        showingForm = false
    }

    private func save() {
        guard canSave else { return }
        let id = draft.id
        monitor.updateBalance(.connect, for: draft, key: key)
        key = ""
        let task = monitor.balanceTasks[id]
        Task { @MainActor in
            await task?.value
            guard draft.id == id, editing, state.editingError == nil else { return }
            reset()
        }
    }
}
