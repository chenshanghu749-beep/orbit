import AppKit

/// Executed from the original, already trusted app after the exchange. A
/// separate process is needed because Launch Services disallows two Orbits.
@main @MainActor
struct OrbitRelaunch {
    static func main() async {
        let args = CommandLine.arguments
        guard args.count == 4, let oldPID = pid_t(args[1]), oldPID > 1,
              let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { exit(64) }
        let backup = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = backup.deletingLastPathComponent()
        let name = directory.lastPathComponent
        guard name.hasPrefix(".Orbit-update-"), UUID(uuidString: String(name.dropFirst(".Orbit-update-".count))) != nil,
              backup.pathExtension == "app" else { exit(64) }
        let destination = directory.deletingLastPathComponent().appending(path: backup.lastPathComponent)
        let plan = UpdateSwap(installed: destination, staged: backup, oldID: args[2], newID: args[3])
        guard plan.swapped else { exit(65) }

        // Wait for the old PID only. Leave a recoverable copy if it won't quit.
        for _ in 0..<150 {
            if kill(oldPID, 0) != 0 { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard kill(oldPID, 0) == -1, errno == ESRCH, plan.swapped else {
            if plan.swapped { try? plan.restore() }
            return
        }

        if await launch(destination), plan.swapped {
            try? FileManager.default.removeItem(at: backup)
            rmdir(directory.path)
            return
        }
        // Never swap out a different or still-running app.
        guard !NSWorkspace.shared.runningApplications.contains(where: {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == destination.path
        }), (try? plan.restore()) != nil else {
            notice("Orbit 新版未能正常启动。旧版保留在 " + backup.path)
            return
        }
        if await launch(destination) {
            plan.discardUninstalledUpdate()
            notice("Orbit 新版未能启动，已恢复并重新打开旧版。")
        } else {
            notice("已恢复旧版，请从应用程序重新打开 Orbit。")
        }
    }

    private static func launch(_ url: URL) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration),
              app.bundleURL?.resolvingSymlinksInPath().path == url.path else { return false }
        for _ in 0..<150 {
            if app.isTerminated { return false }
            if app.isFinishedLaunching {
                try? await Task.sleep(for: .seconds(2))
                return !app.isTerminated
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private static func notice(_ message: String) {
#if UPDATE_TESTS
        print(message)
#else
        _ = NSApplication.shared
        let alert = NSAlert()
        alert.messageText = "Orbit 更新未完成"
        alert.informativeText = message
        alert.runModal()
#endif
    }
}
