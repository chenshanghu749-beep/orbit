import Foundation

struct VersionCheck {
    static let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.8.7"
    static let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 19

    // Registration is local to this Mac, outside the distributable app.
    static var localBuild: URL? {
        let file = DeskReport.file.deletingLastPathComponent().appending(path: "local-build.txt")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return ReleaseProbe.registeredApp(path: text)
    }

    var checking = false
    private(set) var available: ReleaseProbe.Release?
    private(set) var hasInstaller = false
    private(set) var lastAttempt: Date?
    private(set) var remote = ReleaseProbe.Remote.disabled
    private(set) var localChecked = false
    private(set) var stage: OrbitUpdate.Stage?
    private(set) var updateError: String?

    var canCancel: Bool {
        if case .downloading = stage { return true }
        return false
    }

    mutating func apply(_ result: ReleaseProbe.Outcome, at time: Date) {
        guard stage == nil else { return }
        lastAttempt = time
        checking = false
        remote = result.remote
        localChecked = result.localChecked
        available = result.available
        hasInstaller = available.flatMap { OrbitUpdate.installer(for: $0, current: Self.installed) } != nil
        updateError = nil
    }

    mutating func beginInstall(_ release: ReleaseProbe.Release) -> Bool {
        guard !checking, stage == nil, available == release, hasInstaller else { return false }
        stage = .downloading(0)
        updateError = nil
        return true
    }

    mutating func advance(to next: OrbitUpdate.Stage) {
        // Late download callbacks must not bring back the cancel button.
        switch (stage, next) {
        case let (.downloading(previous), .downloading(current)) where current < previous: return
        case (.downloading, _), (.preparing, .restarting): stage = next
        default: return
        }
    }

    mutating func endInstall(error: String?) {
        stage = nil
        updateError = error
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
        if !hasInstaller { return "手动更新 \(available.version)" }
        return (updateError == nil ? "更新并重启 " : "重试并重启 ") + available.version
    }

    var details: String {
        var lines = ["Orbit 当前版本 \(Self.installed) (\(Self.build))"]
        if let lastAttempt { lines.append("上次检查 " + lastAttempt.formatted(date: .abbreviated, time: .shortened)) }
        if let updateError { lines.append(updateError) }
        if let available {
            if available.url.isFileURL { lines.append("在访达中显示新版本") }
            else if hasInstaller { lines.append("下载并安装 Orbit \(available.version)，完成后自动重启 Orbit") }
            else { lines.append("暂无可自动安装的更新包，前往 GitHub 发布页手动下载") }
        } else { lines.append(summary) }
        return lines.joined(separator: "\n")
    }
}
