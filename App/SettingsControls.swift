import SwiftUI

// Keep the window, lists and controls neutral even with a custom macOS accent.
extension ColorScheme {
    var settingsCanvas: Color {
        self == .dark ? Color(red: 0.102, green: 0.102, blue: 0.121)
                      : Color(red: 0.969, green: 0.969, blue: 0.978)
    }

    var settingsSurface: Color {
        self == .dark ? Color(red: 0.137, green: 0.137, blue: 0.161) : .white
    }
}

struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(scheme.settingsSurface, in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.095), lineWidth: 1).allowsHitTesting(false))
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle().fill(.primary.opacity(0.065)).frame(height: 1).accessibilityHidden(true)
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(.primary.opacity(enabled ? 1 : 0.68))
                if let detail {
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control.opacity(enabled ? 1 : 0.56)
        }
        .padding(.horizontal, 15).padding(.vertical, 7)
        .frame(minHeight: 51)
    }
}

/// Each choice sizes to its title, so the two-state control stays compact.
struct SettingsSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let values: [Value]
    let label: (Value) -> String
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                Button {
                    if selection != value { selection = value }
                } label: {
                    Text(label(value)).lineLimit(1)
                        .padding(.horizontal, 10).frame(minWidth: 43).frame(height: 23)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ChoiceStyle(selected: selection == value, highlight: highlight))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selection)
        .padding(2)
        .background(.primary.opacity(0.063), in: RoundedRectangle(cornerRadius: 7))
        .fixedSize()
        .accessibilityRepresentation {
            Picker(title, selection: $selection) {
                ForEach(values, id: \.self) { value in Text(label(value)).tag(value) }
            }.pickerStyle(.segmented)
        }
    }

    private struct ChoiceStyle: ButtonStyle {
        let selected: Bool
        let highlight: Namespace.ID
        @State private var hovered = false
        @Environment(\.colorScheme) private var scheme

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: 11.5))
                .foregroundStyle(selected ? .white : Color.primary.opacity(hovered ? 1 : 0.71))
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(scheme == .dark ? scheme.settingsCanvas : .black)
                            .matchedGeometryEffect(id: "selection", in: highlight)
                    } else if hovered {
                        RoundedRectangle(cornerRadius: 5).fill(.primary.opacity(0.055))
                    }
                }
                .opacity(configuration.isPressed ? 0.7 : 1)
                .onHover { hovered = $0 }
        }
    }
}

extension SettingsSegments where Value == Bool {
    init(_ title: String, isOn: Binding<Bool>) {
        self.init(title: title, selection: isOn, values: [false, true]) { $0 ? "开启" : "关闭" }
    }
}

struct SettingsButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let ink = scheme == .dark ? Color.white : Color.black
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(prominent ? scheme.settingsSurface : Color.primary)
            .padding(.horizontal, 10).frame(height: 27)
            .background(prominent ? ink : ink.opacity(hovered ? 0.06 : 0), in: shape)
            .overlay(shape.strokeBorder(ink.opacity(prominent ? 0 : 0.14), lineWidth: 1))
            .contentShape(shape)
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.65 : prominent && hovered ? 0.85 : 1)
            .onHover { hovered = $0 }
    }
}

struct AgentQuotaToggle: View {
    @ObservedObject var monitor: Console
    let key: String
    var compact = false

    var body: some View {
        let label = "显示 \(Agents.name(key)) 额度"
        let binding = Binding(get: { monitor.options.showsQuota(for: key) },
                              set: { monitor.options.setQuota($0, for: key) })
        if compact {
            Toggle(label, isOn: binding).toggleStyle(CompactSwitch())
        } else {
            SettingsSegments(label, isOn: binding)
        }
    }
}

// The activity popover has room for only a single switch per agent.
private struct CompactSwitch: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Color.black : Color.secondary.opacity(0.32))
                .overlay(Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 0.8))
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.16), radius: 1, y: 0.6).padding(2)
                }
                .frame(width: 27, height: 16)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: configuration.isOn)
                .frame(minHeight: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}
