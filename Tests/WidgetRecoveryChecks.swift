import AppKit

/// The test executable doubles as a long-lived, independently registered
/// extension. Never register a real widget or target an installed Orbit.
@main @MainActor
struct WidgetRecoveryChecks {
    static let identifier = "org.example.WidgetRecovery.\(UUID().uuidString)"
    static let executable = "Contents/PlugIns/Glance.appex/Contents/MacOS/Glance"
    static let files = FileManager.default

    static func makeApp(_ url: URL) throws {
        let binary = url.appending(path: executable)
        try files.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: Bundle.main.executableURL!, to: binary)
        let info = ["CFBundleIdentifier": identifier, "CFBundleExecutable": "Glance", "CFBundlePackageType": "XPC!"]
        let contents = binary.deletingLastPathComponent().deletingLastPathComponent()
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
    }

    static func start(_ url: URL) async throws -> Process {
        let child = Process()
        child.executableURL = url.appending(path: executable)
        child.arguments = ["--fixture"]
        try child.run()
        for _ in 0..<100 {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .first(where: { $0.processIdentifier == child.processIdentifier }),
               !app.isTerminated, app.executableURL?.path == child.executableURL?.path { return child }
            try await Task.sleep(for: .milliseconds(30))
        }
        preconditionFailure("Could not discover test widget")
    }

    // Process and Launch Services may observe the exit on different run loops.
    static func checkExit(_ child: Process) async throws {
        for _ in 0..<50 {
            if !child.isRunning { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(!child.isRunning && child.terminationReason == .uncaughtSignal && child.terminationStatus == SIGTERM)
    }

    static func main() async throws {
        if CommandLine.arguments.last == "--fixture" {
            alarm(20)
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            app.run()
            return
        }
        let root = Bundle.main.executableURL!.deletingLastPathComponent().appending(path: "Widget Recovery \(UUID())")
        defer { try? files.removeItem(at: root) }
        let installed = root.appending(path: "Orbit.app")
        let staged = root.appending(path: ".Orbit-update-\(UUID())/Orbit.app")
        try makeApp(installed)
        try makeApp(staged)
        let plan = UpdateSwap(installed: installed, staged: staged,
                              oldID: UpdateSwap.identity(installed)!, newID: UpdateSwap.identity(staged)!)
        let old = try await start(installed)
        defer { if old.isRunning { old.terminate() } }
        let other = root.appending(path: "Other/Orbit.app")
        try makeApp(other)
        let independent = try await start(other)
        defer { if independent.isRunning { independent.terminate() } }
        let fresh = await WidgetRecovery.retireStale(installed: installed, widgetID: identifier)
        precondition(!fresh && old.isRunning && independent.isRunning)

        try plan.exchange()
        let unrelated = await WidgetRecovery.retireStale(installed: installed, replaced: other, widgetID: identifier)
        precondition(!unrelated && old.isRunning && independent.isRunning)
        let retired = await WidgetRecovery.retireStale(installed: installed, replaced: staged, widgetID: identifier)
        precondition(retired, "The old widget survived the app exchange")
        try await checkExit(old)

        let failed = try await start(installed)
        defer { if failed.isRunning { failed.terminate() } }
        try plan.restore()
        let restored = await WidgetRecovery.retireStale(installed: installed, replaced: staged, widgetID: identifier)
        precondition(restored, "Rollback left the failed version running")
        try await checkExit(failed)

        // An older updater can remove the backup before the new app checks.
        let leftover = try await start(installed)
        defer { if leftover.isRunning { leftover.terminate() } }
        try plan.exchange()
        try files.removeItem(at: staged)
        let current = try await start(installed)
        defer { if current.isRunning { current.terminate() } }
        let recovered = await WidgetRecovery.retireStale(installed: installed, widgetID: identifier)
        precondition(recovered, "The widget still uses a deleted executable")
        try await checkExit(leftover)
        precondition(current.isRunning && independent.isRunning)
        let again = await WidgetRecovery.retireStale(installed: installed, widgetID: identifier)
        precondition(!again && current.isRunning && independent.isRunning)

        // Launch Services may still report the original path after a move.
        try files.moveItem(at: installed, to: root.appending(path: "Renamed.app"))
        try makeApp(installed)
        let moved = await WidgetRecovery.retireStale(installed: installed, widgetID: identifier)
        precondition(!moved && current.isRunning, "Retired a widget belonging to a separate installation")

        let manual = try await start(installed)
        defer { if manual.isRunning { manual.terminate() } }
        try files.removeItem(at: installed)
        try makeApp(installed)
        let replaced = await WidgetRecovery.retireStale(installed: installed, widgetID: identifier)
        precondition(replaced, "Missed a direct overwrite at the same path")
        try await checkExit(manual)
        precondition(current.isRunning && independent.isRunning)
        print("Widget recovery after update, rollback and manual replacement passed")
    }
}
