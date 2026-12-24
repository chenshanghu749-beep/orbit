import AppKit

@main
struct Orbit {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let switches = CommandLine.arguments.dropFirst()
        if switches.first == "--inspect" {
            Task { @MainActor in
                let console = Console(preferences: nil)
                await console.inspectOnce()
                let snapshot = console.report(now: Date())
                let codex = console.rows.first { $0.source == "Codex" }
                let ag = console.rows.first { $0.source == "Antigravity" }
                print("Codex live \(!console.data.issues.contains("Codex")), using timestamped fallback \(codex?.sessionStamp != nil)")
                print("Codex quota \(codex?.limits.isEmpty == false), credits \(codex?.credits != nil)")
                print("Antigravity quota \(ag?.limits.isEmpty == false)")
                if let row = console.rows.first(where: { $0.source == "Grok Build" }) {
                    print("Grok Build quota \(!row.limits.isEmpty) \(console.data.grokNotice ?? "")")
                }
                if let row = console.rows.first(where: { $0.source == "Cursor" }) {
                    print("Cursor quota \(!row.limits.isEmpty) \(console.data.cursorNotice ?? "")")
                }
                print("Version check enabled \(console.options.automaticUpdates), local source \(VersionCheck.localBuild != nil)")
                print("Snapshot badge \(snapshot.badge != nil), week \(snapshot.series.count == 7), today \(snapshot.series.last as? Int != nil)")
                print("Local meter sampled \(console.data.work.sampled), provider rows \(snapshot.budgets.count)")
                exit(console.data.issues.isEmpty && snapshot.series.count == 7 && snapshot.badge != nil ? 0 : 1)
            }
            app.run()
            return
        }
        guard switches.isEmpty || switches.allSatisfy({ $0.hasPrefix("-psn_") }) else {
            print("Usage: Orbit [--inspect]")
            exit(64)
        }
        let agent = MenuAgent()
        app.delegate = agent
        withExtendedLifetime(agent) { app.run() }
    }
}
