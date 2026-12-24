import Foundation

struct VersionCheck {
    static let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.7.0"
    static let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 11

    // Registration is local to this Mac, outside the distributable app.
    static var localBuild: URL? {
        let file = DeskReport.file.deletingLastPathComponent().appending(path: "local-build.txt")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return ReleaseProbe.registeredApp(path: text)
    }

    var checking = false
    private(set) var available: ReleaseProbe.Release?
    private(set) var lastAttempt: Date?
    private(set) var remote = ReleaseProbe.Remote.disabled
    private(set) var localChecked = false

    mutating func apply(_ result: ReleaseProbe.Outcome, at time: Date) {
        lastAttempt = time
        checking = false
        remote = result.remote
        localChecked = result.localChecked
        available = result.available
    }

    var summary: String {
        if checking { return "正在检查更新…" }
        guard lastAttempt != nil else { return "尚未检查更新" }
        switch remote {
        case .checked: return "已是最新版本"
        case .unpublished: return localChecked ? "本机已是最新 · 暂无公开版本" : "暂无公开版本"
        case .unavailable: return localChecked ? "本机已是最新 · 联网检查失败" : "联网检查失败"
        case .disabled: return localChecked ? "本机已是最新" : "未找到更新源"
        }
    }

    var actionTitle: String {
        guard let available else { return "" }
        if available.url.isFileURL {
            let suffix = available.build.map { " (\($0))" } ?? ""
            return "查看本机新版 \(available.version)" + suffix
        }
        return "查看新版 \(available.version)"
    }

    var details: String {
        var lines = ["Orbit 当前版本 \(Self.installed) (\(Self.build))"]
        if let lastAttempt { lines.append("上次检查 " + lastAttempt.formatted(date: .abbreviated, time: .shortened)) }
        if let available {
            lines.append(available.url.isFileURL ? "在访达中显示新版本" : "查看 GitHub 发布说明")
        } else { lines.append(summary) }
        return lines.joined(separator: "\n")
    }
}
