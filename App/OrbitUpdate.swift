import Foundation
import MachO

/// Only an explicit user action enters this path. Scheduled checks use ReleaseProbe alone.
enum OrbitUpdate {
    enum Stage: Equatable, Sendable { case downloading(Int), preparing, restarting }

    enum Failure: LocalizedError {
        case location, stale, mount, invalid, install, relaunch, recovery(URL)

        var errorDescription: String? {
            switch self {
            case .location: "请将 Orbit 移至可写的应用程序目录，重新打开后再更新。"
            case .stale: "版本信息已变化，请重新检查更新。"
            case .mount: "无法打开或卸载更新镜像，请重试。"
            case .invalid: "安装包校验失败或与当前系统不兼容。"
            case .install: "无法替换 Orbit，请检查磁盘空间和写入权限。"
            case .relaunch: "重启助手启动失败，已恢复旧版。"
            case .recovery(let url): "无法自动恢复，旧版保留在 " + url.path
            }
        }
    }

    private static let helper = "Contents/Helpers/OrbitRelaunch"

    @MainActor static func install(_ release: ReleaseProbe.Release,
                                   progress: @escaping @MainActor @Sendable (Stage) -> Void) async throws {
        let installed = Bundle.main.bundleURL.resolvingSymlinksInPath()
        guard let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let asset = installer(for: release, current: current) else { throw Failure.stale }
        guard Bundle.main.bundleIdentifier == ReleaseProbe.bundleID, installed.pathExtension == "app",
              !installed.pathComponents.contains("AppTranslocation"),
              let oldID = UpdateSwap.identity(installed),
              FileManager.default.isWritableFile(atPath: installed.deletingLastPathComponent().path),
              FileManager.default.isExecutableFile(atPath: installed.appending(path: helper).path) else {
            throw Failure.location
        }
        try Task.checkCancellation()
        let work = try privateDirectory(in: FileManager.default.temporaryDirectory)
        let dmg = work.appending(path: "Orbit.dmg")
        defer {
            unlink(dmg.path)
            rmdir(work.path)
        }
        // Ignore callbacks already queued when a download finishes or is cancelled.
        let relay = DownloadProgress(progress)
        defer { relay.active = false }
        try await ReleaseDownload.fetch(asset, to: dmg) { value in
            Task { @MainActor in relay.report(value) }
        }
        relay.active = false
        try Task.checkCancellation()
        progress(.preparing)
        let plan = try await stage(dmg: dmg, version: release.version, installed: installed, oldID: oldID)
        // From the swap through starting the helper, don't yield to another UI action.
        defer { plan.discardUninstalledUpdate() }
        try Task.checkCancellation()
        guard try metadata(installed, name: "Orbit", version: current) == build else { throw Failure.stale }
        progress(.restarting)
        do { try activate(plan) }
        catch Failure.relaunch {
            // Starting the helper itself failed and activate restored the app.
            await WidgetRecovery.retireStale(installed: plan.installed, replaced: plan.staged)
            throw Failure.relaunch
        }
    }

    @MainActor private final class DownloadProgress {
        var active = true
        var last = -1
        let send: @MainActor @Sendable (Stage) -> Void

        init(_ send: @escaping @MainActor @Sendable (Stage) -> Void) { self.send = send }

        func report(_ value: Int) {
            guard active, value > last else { return }
            last = value
            send(.downloading(value))
        }
    }

    static func installer(for release: ReleaseProbe.Release, current: String) -> ReleaseProbe.Asset? {
        guard !release.url.isFileURL, let before = ReleaseProbe.Version(current),
              let after = ReleaseProbe.Version(release.version), after > before,
              let asset = release.asset, asset.isValid,
              asset.url.absoluteString == ReleaseProbe.Asset.downloadURL(version: release.version) else { return nil }
        return asset
    }

    private static func privateDirectory(in parent: URL) throws -> URL {
        let url = parent.appending(path: ".Orbit-update-" + UUID().uuidString, directoryHint: .isDirectory)
        guard mkdir(url.path, 0o700) == 0 else { throw Failure.location }
        return url
    }

    // Nonisolated async work runs off the main actor. The downloaded image is
    // mounted read-only, and only the app (never the Applications link) is copied.
    static func stage(dmg: URL, version: String, installed: URL, oldID: String) async throws -> UpdateSwap {
        try Task.checkCancellation()
        let folder = try privateDirectory(in: installed.deletingLastPathComponent())
        let staged = folder.appending(path: installed.lastPathComponent, directoryHint: .isDirectory)
        var prepared = false
        defer {
            if !prepared {
                try? FileManager.default.removeItem(at: staged)
                rmdir(folder.path)
            }
        }
        try copyFromImage(dmg, to: staged)
        try Task.checkCancellation()
        try validate(staged, version: version)
        guard let newID = UpdateSwap.identity(staged) else { throw Failure.invalid }
        prepared = true
        return UpdateSwap(installed: installed, staged: staged, oldID: oldID, newID: newID)
    }

    private static func copyFromImage(_ image: URL, to staged: URL) throws {
        let mount = try privateDirectory(in: image.deletingLastPathComponent())
        let tool = "/usr/bin/hdiutil"
        defer {
            // Never recursively delete a mount point or detach the host volume.
            if mounted(mount) { _ = run(tool, ["detach", "-quiet", mount.path]) }
            rmdir(mount.path)
        }
        guard run(tool, ["attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path,
                         image.path]), mounted(mount) else { throw Failure.mount }
        let app = mount.appending(path: "Orbit.app", directoryHint: .isDirectory)
        try checkTree(app)
        try FileManager.default.copyItem(at: app, to: staged)
        guard run(tool, ["detach", "-quiet", mount.path]) else { throw Failure.mount }
    }

    private static func mounted(_ url: URL) -> Bool {
        var parent = stat(), point = stat()
        return stat(url.deletingLastPathComponent().path, &parent) == 0 &&
            stat(url.path, &point) == 0 && parent.st_dev != point.st_dev
    }

    static func checkTree(_ app: URL) throws {
        var failed = false
        guard UpdateSwap.identity(app) != nil,
              let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: [],
                  errorHandler: { _, _ in failed = true; return false }) else { throw Failure.invalid }
        var count = 0, remaining = 256 * 1024 * 1024
        for case let file as URL in files {
            count += 1
            var info = stat()
            guard count <= 4096, lstat(file.path, &info) == 0 else { throw Failure.invalid }
            switch info.st_mode & S_IFMT {
            case S_IFDIR: continue
            case S_IFREG:
                guard info.st_size >= 0, info.st_size <= remaining else { throw Failure.invalid }
                remaining -= Int(info.st_size)
            default: throw Failure.invalid
            }
        }
        guard !failed else { throw Failure.invalid }
    }

    private static func metadata(_ app: URL, name: String, version: String) throws -> String {
        let plist = app.appending(path: "Contents/Info.plist")
        let identifier = ReleaseProbe.bundleID + (name == "Orbit" ? "" : "." + name)
        guard let size = try? plist.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1024 * 1024,
              let data = try? Data(contentsOf: plist),
              let fields = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              fields["CFBundleIdentifier"] as? String == identifier,
              fields["CFBundleExecutable"] as? String == name,
              fields["CFBundleShortVersionString"] as? String == version,
              let build = fields["CFBundleVersion"] as? String, let number = Int(build),
              number > 0, String(number) == build,
              let minimum = fields["LSMinimumSystemVersion"] as? String,
              let os = ReleaseProbe.Version(minimum) ?? ReleaseProbe.Version(minimum + ".0"),
              ProcessInfo.processInfo.isOperatingSystemAtLeast(
                .init(majorVersion: os.major, minorVersion: os.minor, patchVersion: os.patch)) else {
            throw Failure.invalid
        }
        return build
    }

    private static func checkExecutable(_ binary: URL) throws {
        guard FileManager.default.isExecutableFile(atPath: binary.path),
              let file = try? FileHandle(forReadingFrom: binary) else { throw Failure.invalid }
        defer { try? file.close() }
        let size = MemoryLayout<mach_header_64>.size
        guard let bytes = try file.read(upToCount: size), bytes.count == size else { throw Failure.invalid }
        let header = bytes.withUnsafeBytes { $0.loadUnaligned(as: mach_header_64.self) }
        guard header.magic == MH_MAGIC_64, header.cputype == CPU_TYPE_ARM64,
              header.filetype == MH_EXECUTE else { throw Failure.invalid }
    }

    static func validate(_ app: URL, version: String) throws {
        let widget = app.appending(path: "Contents/PlugIns/Glance.appex")
        let build = try metadata(app, name: "Orbit", version: version)
        guard try metadata(widget, name: "Glance", version: version) == build else { throw Failure.invalid }
        try checkExecutable(app.appending(path: "Contents/MacOS/Orbit"))
        try checkExecutable(widget.appending(path: "Contents/MacOS/Glance"))
        try checkExecutable(app.appending(path: helper))
        guard run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "--all-architectures", app.path]) else {
            throw Failure.invalid
        }
    }

    private static func process(_ executable: URL, _ arguments: [String]) -> Process {
        let task = Process()
        task.executableURL = executable
        task.arguments = arguments
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        return task
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let task = process(URL(fileURLWithPath: tool), arguments)
        task.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        do { try task.run() } catch { return false }
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while task.isRunning && ContinuousClock.now < deadline { usleep(50_000) }
        if task.isRunning {
            task.terminate()
            for _ in 0..<20 where task.isRunning { usleep(50_000) }
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
            return false
        }
        return task.terminationStatus == 0
    }

    static func activate(_ plan: UpdateSwap) throws {
        do { try plan.exchange() } catch { throw Failure.install }
        do {
            // Run the helper from the original bundle, now at the backup URL.
            let task = process(plan.staged.appending(path: helper), [String(getpid()), plan.oldID, plan.newID])
            try task.run()
        } catch {
            do { try plan.restore() } catch { throw Failure.recovery(plan.staged) }
            throw Failure.relaunch
        }
    }
}
