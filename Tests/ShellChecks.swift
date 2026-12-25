import AppKit
import SwiftUI
import os

@main
struct ShellChecks {
    private static func checkUpdates(at clock: Date, local: URL) {
        var check = VersionCheck()
        check.apply(.init(available: nil, localChecked: true, remote: .unpublished), at: clock)
        precondition(check.summary.contains("暂无公开版本"))
        let build = ReleaseProbe.Release(version: "1.0.0", build: 12, url: local)
        check.apply(.init(available: build, localChecked: true, remote: .unavailable), at: clock)
        precondition(check.actionTitle.contains("1.0.0 (12)") && !check.beginInstall(build))

        let next = "\(ReleaseProbe.Version(VersionCheck.installed)!.major + 1).0.0"
        let page = URL(string: "https://github.com/chenshanghu749-beep/orbit/releases/tag/v\(next)")!
        let manual = ReleaseProbe.Release(version: next, build: nil, url: page)
        check.apply(.init(available: manual, localChecked: false, remote: .checked), at: clock)
        precondition(check.actionTitle.contains("手动更新") && !check.beginInstall(manual))
        let url = URL(string: ReleaseProbe.Asset.downloadURL(version: next))!
        let invalid = ReleaseProbe.Release(version: next, build: nil, url: page,
                                           asset: .init(url: url, size: 4096, sha256: ""))
        check.apply(.init(available: invalid, localChecked: false, remote: .checked), at: clock)
        precondition(check.actionTitle.contains("手动更新") && !check.beginInstall(invalid))
        let update = ReleaseProbe.Release(version: next, build: nil, url: page,
                                          asset: .init(url: url, size: 4096, sha256: String(repeating: "a", count: 64)))
        let result = ReleaseProbe.Outcome(available: update, localChecked: false, remote: .checked)
        check.apply(result, at: clock)
        precondition(check.stage == nil && check.actionTitle == "更新并重启 \(next)")
        check.checking = true
        precondition(!check.beginInstall(update))
        check.apply(result, at: clock)
        precondition(!check.beginInstall(manual) && check.beginInstall(update))
        precondition(check.stage == .downloading(0) && check.canCancel && !check.beginInstall(update))
        check.advance(to: .downloading(42))
        check.apply(.init(available: nil, localChecked: false, remote: .unavailable), at: clock)
        precondition(check.available == update && check.stage == .downloading(42))
        check.endInstall(error: nil)
        precondition(check.updateError == nil && check.stage == nil && check.beginInstall(update))
        check.advance(to: .preparing)
        check.advance(to: .downloading(100))
        precondition(check.stage == .preparing && !check.canCancel)
        check.endInstall(error: "安装包校验失败")
        precondition(check.actionTitle.contains("重试") && check.details.contains("安装包校验失败"))
        precondition(check.beginInstall(update) && check.updateError == nil)
        check.advance(to: .preparing)
        check.advance(to: .restarting)
        check.advance(to: .downloading(100))
        precondition(check.stage == .restarting && !check.canCancel)
    }

    @MainActor private static func checkBalance(_ clock: Date, data: Rollup) async throws {
        let store = OSAllocatedUnfairLock<String?>(initialState: nil)
        let service = BalanceService(
            load: { store.withLock { $0 } },
            save: { candidate in store.withLock { $0 = candidate } },
            remove: { store.withLock { $0 = nil } },
            query: { key in
                guard key == "orbit-fixture" else { throw CodeAPIBalance.Issue.unauthorized }
                return Decimal(12345) / 100
            }
        )
        let suite = "orbit.tests.balance." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let model = Console(preferences: prefs, initial: data, balanceService: service)
        model.updateBalance(.refresh, now: clock)
        precondition(model.balanceTask == nil && model.options.showAgentQuota)
        model.updateBalance(.connect, key: " orbit-fixture ", now: clock)
        model.updateBalance(.disconnect)
        await model.balanceTask?.value
        precondition(model.usesBalance("codex") && !model.usesBalance("claude"))
        precondition(model.balance.display == "$123.45")
        precondition(Options.load(prefs).codeAPIAgents == ["codex"])
        model.options.codeAPIAgents = ["codex", "claude"]
        model.options.showAgentQuota = false
        precondition(!model.usesBalance("codex") && !Options.load(prefs).showAgentQuota)
        model.options.showAgentQuota = true
        precondition(model.usesBalance("claude"))
        let snapshot = try JSONEncoder().encode(model.report(now: clock))
        for bytes in [snapshot, prefs.data(forKey: Options.key)!] {
            let text = String(decoding: bytes, as: UTF8.self)
            precondition(!text.contains("orbit-fixture") && !text.contains("123.45"))
        }
        model.updateBalance(.connect, key: "rejected", now: clock)
        await model.balanceTask?.value
        precondition(model.balance.editingError != nil && model.balance.display == "$123.45")
        precondition(store.withLock { $0 } == "orbit-fixture")
        let restored = Console(preferences: prefs, initial: data, balanceService: service)
        precondition(restored.usesBalance("claude"))
        restored.updateBalance(.refresh, manual: false, now: clock)
        await restored.balanceTask?.value
        precondition(restored.balance.display == "$123.45")
        restored.updateBalance(.refresh, manual: false, now: clock.addingTimeInterval(299))
        precondition(restored.balanceTask == nil)
        store.withLock { $0 = nil }
        restored.updateBalance(.refresh, manual: false, now: clock.addingTimeInterval(300))
        await restored.balanceTask?.value
        precondition(restored.balance.amount == nil && restored.balance.error != nil)
        restored.updateBalance(.disconnect)
        await restored.balanceTask?.value
        precondition(Options.load(prefs).codeAPIAgents == nil && !restored.usesBalance("codex"))
        precondition(restored.balance.display == "—")
    }

    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        let clock = Date(timeIntervalSince1970: 1_798_090_800)
        let standard = Allowance(minutes: 300, percent: 68, renews: nil)
        let week = Allowance(minutes: 10080, percent: 43, renews: nil)
        let weeklyOnly = Budget(source: "Codex", tier: nil, limits: [week], credits: 0, activity: nil)
        let other = Budget(source: "Antigravity", tier: "Gemini",
                           limits: [Allowance(minutes: 300, percent: 84, renews: nil),
                                    Allowance(minutes: 10080, percent: 57, renews: nil)],
                           credits: nil, activity: clock.addingTimeInterval(-3600))
        let alt = Budget(source: "Antigravity", tier: "Claude + GPT", limits: [week], credits: nil,
                         activity: other.activity)
        let sample = Budget(source: "Codex", tier: nil, limits: [week, standard], credits: 2, activity: nil)
        let state = Workload(running: 2, blocked: 1, clients: ["Orca"], latest: clock, sampled: true)
        let data = Rollup(groups: [alt, sample, other], lastAttempt: clock, work: state,
                          week: [123000, 295000, 210000, 502100, 232111, 279900, 412830], sampleDay: clock)
        try await checkBalance(clock, data: data)
        let preview = Console(preferences: nil, initial: data)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let file = root.appending(path: "glance.json")
        defer { try? FileManager.default.removeItem(at: root) }
        precondition(data.work.lamp == .pending && data.work.description.contains("2 执行中"))
        precondition(Workload(running: 1, sampled: true).lamp == .working)
        precondition(Workload(sampled: true).lamp == .clear)
        var joined = Workload(sampled: true)
        precondition(joined.englishText == "Idle")
        joined.antigravity = AgentSignal(active: 1, latest: clock)
        precondition(joined.lamp == .working && joined.englishText == "Run" && joined.sources == "Antigravity")
        joined.blocked = 1
        precondition(joined.lamp == .pending && joined.englishText == "Wait" && joined.sources == "Codex · Antigravity")
        joined = Workload(sampled: true, antigravity: AgentSignal(pending: 1, latest: clock))
        precondition(joined.lamp == .pending && joined.englishText == "Wait")
        let agyFirst = Rollup(groups: [other,sample], work: joined)
        precondition(agyFirst.recent().first?.source == "Antigravity")
        precondition(weeklyOnly.shortText?.hasSuffix("↻ 0") == true && other.shortText?.hasSuffix("↻ —") == true)
        precondition(preview.rows.count == 2 && preview.rows[0].limits.first?.minutes == 300)
        precondition(preview.captions.contains { $0.contains("等待工具") && $0.contains("Antigravity") })
        preview.options.mode = .activity
        precondition(preview.captions == ["等待工具"])
        preview.options.mode = .carousel
        precondition(preview.captions.contains { $0.hasPrefix("Antigravity") })
        precondition(preview.captions.first == "Codex  68%")
        preview.options.quotaStyle = .period
        precondition(preview.captions.first?.contains("5h 68%  7d 43%") == true)
        preview.options.showResetTime = true
        precondition(preview.captions.first?.contains("— 68%  — 43%") == true)
        precondition(preview.rows[1].limits == other.limits && preview.rows[1].tier == nil)
        preview.options = Options()
        var reordered = data
        reordered.groups.append(Budget(source: "Third", tier: nil, limits: [standard], credits: nil,
                                       activity: clock.addingTimeInterval(-100)))
        precondition(reordered.rows().count == 3)
        precondition(reordered.recent().map(\.source) == ["Codex", "Third"])
        let payload = preview.report(now: clock)
        try Console.write(payload, to: file)
        let bytes = try Data(contentsOf: file)
        let read = try JSONDecoder().decode(DeskReport.self, from: bytes)
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        precondition(read == payload && attrs[.posixPermissions] as? Int == 0o600)
        precondition(!String(decoding: bytes, as: UTF8.self).contains("Orca"))
        precondition(read.budgets.map(\.source) == ["Codex", "Antigravity"])
        var previous = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        previous.removeValue(forKey: "activityDays")
        previous.removeValue(forKey: "leaders")
        let older = try JSONDecoder().decode(DeskReport.self, from: JSONSerialization.data(withJSONObject: previous))
        precondition(older.activityDays.isEmpty && older.leaders.isEmpty && older.budgets == payload.budgets)
        var cross = Workload(sampled: true, others: ["claude": AgentSignal(active: 1, latest: clock)])
        precondition(cross.headline == "Claude Code · Run" && cross.orderedKeys.count == 11)
        cross.others["opencode"] = AgentSignal(pending: 1, latest: clock)
        precondition(cross.headline == "OpenCode · Wait")
        cross.others = [:]
        precondition(cross.headline == "Idle")
        var build = data
        build.work = Workload(sampled: true, others: ["grok": AgentSignal(active: 1, latest: clock)])
        build.grokSnapshotModels = ["grok-4"]
        build.leaders = ["grok-4": 3200]
        let grok = Console(preferences: nil, initial: build)
        grok.options.face = .rocket
        let rocket = grok.report(now: clock)
        precondition(rocket.headline == "Grok Build · Run" && rocket.badge == Beacon.png(.rocket, .working))
        let restored = try JSONDecoder().decode(DeskReport.self, from: JSONEncoder().encode(rocket))
        precondition(restored.grokSnapshotModels == ["grok-4"] && restored.leaders == build.leaders)
        precondition(grok.report(now: clock.addingTimeInterval(86400)).grokSnapshotModels == nil)
        build.work.others["grok"] = AgentSignal(pending: 1, latest: clock)
        precondition(build.work.headline == "Grok Build · Wait" && build.work.lamp == .pending)
        precondition(older.grokSnapshotModels == nil)
        let quota = Budget(source: "Grok Build", tier: nil, limits: [week], credits: nil, activity: nil)
        build.groups.append(quota)
        precondition(build.rows().count == 3 && build.recent().first?.source == "Grok Build")
        build.groups.removeLast()
        build.grokNotice = GrokAllowance.Issue.subscription.rawValue
        precondition(build.rows().count == 3 && !build.recent().contains(where: { $0.source == "Grok Build" }))
        let three = Console(preferences: nil, initial: build)
        let layout = NSHostingView(rootView: Panel(monitor: three, previewDate: clock))
        precondition(layout.fittingSize.width == 406 && layout.fittingSize.height < 530)
        var paid = build
        paid.grokNotice = nil
        paid.groups.append(quota)
        let paidConsole = Console(preferences: nil, initial: paid)
        precondition(paidConsole.captions.contains { $0.contains("Grok Build") && $0.contains("43%") })
        precondition(paidConsole.report(now: clock).budgets.first?.source == "Grok Build")
        let latest = clock.addingTimeInterval(60)
        let cycle = Allowance(minutes: 43200, percent: 63, renews: clock.addingTimeInterval(86400))
        paid.groups.removeAll { $0.source == "Grok Build" }
        paid.groups.append(Budget(source: "Grok Build", tier: nil, limits: [cycle], credits: nil, activity: nil))
        paid.work.others["grok"] = AgentSignal(latest: latest)
        let unified = Console(preferences: nil, initial: paid)
        unified.options.mode = .carousel
        precondition(unified.rows.count == 3 && unified.captions.contains { $0.hasPrefix("Grok Build") && $0.contains("63%") })
        let recent = unified.report(now: latest).budgets
        precondition(recent.map(\.source) == ["Grok Build", "Antigravity"] && recent.first?.limits == [cycle])
        let size = NSHostingView(rootView: Panel(monitor: unified, previewDate: latest)).fittingSize
        precondition(size.width == 406 && size.height > 300 && size.height < 530, "main \(size)")
        paid.groups.removeLast()
        paid.grokNotice = CursorUsage.Issue.login.rawValue
        precondition(paid.rows().last?.shortText == nil && !paid.recent().contains { $0.source == "Grok Build" })
        let suite = "io.github.chenshanghu749beep.tests." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let defaults = Options.load(prefs)
        precondition(defaults.face == .satellite && !defaults.showResetTime)
        let settings = Options(face: .cogs, mode: .activity, seconds: 10, tone: .night)
        settings.save(to: prefs)
        precondition(Options.load(prefs) == settings)
        precondition(Face.allCases == [.satellite, .lights, .idea, .rotor, .cogs,
                                       .terminal, .rocket, .equalizer, .bounce, .bunny])
        let retained = Options(face: .satellite, mode: .carousel, seconds: 15, tone: .day,
                               checkUpdates: false, resetTimeEnabled: true)
        for retired in ["圆环", "雷达", "轨道", "沙漏", "脉冲"] {
            let previous = #"""
            {"face":"\#(retired)","mode":"额度轮播","tone":"浅色","seconds":15,
             "motionEnabled":false,"checkUpdates":false,"resetTimeEnabled":true}
            """#
            prefs.set(Data(previous.utf8), forKey: Options.key)
            precondition(Options.load(prefs) == retained, "Failed to migrate \(retired)")
        }
        let olderOptions = try JSONDecoder().decode(Options.self, from: Data(#"{"face":"红绿灯","mode":"额度轮播","tone":"浅色","seconds":5}"#.utf8))
        precondition(olderOptions.face == .lights && olderOptions.mode == .carousel)
        let legacy = Data(#"{"face":"红绿灯","mode":"额度轮播","tone":"浅色","seconds":5,"motionEnabled":false}"#.utf8)
        prefs.set(legacy, forKey: Options.key)
        var migrated = Options.load(prefs)
        precondition(migrated == olderOptions, "A removed motion preference must not affect the other settings")
        precondition(olderOptions.automaticUpdates && !olderOptions.showResetTime)
        migrated.showResetTime = true
        migrated.save(to: prefs)
        let restoredOptions = Options.load(prefs)
        precondition(restoredOptions.showResetTime)
        migrated.showResetTime = false
        migrated.automaticUpdates = false
        checkUpdates(at: clock, local: file)
        migrated.face = .rocket
        migrated.save(to: prefs)
        precondition(Options.load(prefs) == migrated)
        var hover = IconPreview()
        precondition(hover.face == nil)
        hover.hover(.rocket, inside: true)
        precondition(hover.active(visible: true, reduceMotion: false) == .rocket)
        precondition(hover.active(visible: false, reduceMotion: false) == nil)
        precondition(hover.active(visible: true, reduceMotion: true) == nil)
        for lamp in [Lamp.working, .pending, .clear, .working] {
            precondition(hover.face == .rocket && hover.lamp == lamp)
            hover.advance()
        }
        hover.hover(.equalizer, inside: true)
        hover.hover(.rocket, inside: false) // Late exit from an adjacent tile.
        precondition(hover.face == .equalizer && hover.lamp == .working)
        hover.hover(.equalizer, inside: false)
        precondition(hover.face == nil)
        precondition(Agents.name("grok") == "Grok Build" && Agents.name("cursor") == "Grok Build")
        for face in Face.allCases {
            let icons = Set([Lamp.pending, .working, .clear].compactMap { Beacon.png(face, $0) })
            precondition(icons.count == 3)
            precondition(icons.allSatisfy { NSBitmapImageRep(data: $0)?.pixelsHigh == 36 })
        }
        let target = URL(fileURLWithPath: "out", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        for dark in [false, true] {
            for page in ["Menu","Settings","Agents","AgentsHidden","CodeAPI","Connected","Account","AgentsBalance"] {
                let connected = ["Connected", "Account", "AgentsBalance"].contains(page)
                preview.editing = ["Settings", "CodeAPI", "Connected"].contains(page)
                preview.configuringBalance = ["CodeAPI", "Connected"].contains(page)
                preview.listingAgents = page.hasPrefix("Agents")
                preview.options.showAgentQuota = page != "AgentsHidden"
                preview.options.codeAPIAgents = connected ? ["codex","claude"] : nil
                preview.balance = connected ? BalanceState(amount: Decimal(1248) / 100, updated: clock) : BalanceState()
                preview.options.tone = dark ? .night : .day
                preview.options.quotaStyle = dark ? .countdown : .percent
                let name = page + (dark ? "-Dark" : "-Light") + ".png"
                let layer = Panel(monitor: preview, previewDate: clock)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                    .environment(\.colorScheme, dark ? .light : .dark)
                let surface = NSHostingView(rootView: layer)
                let size = surface.fittingSize
                precondition(size.width == 406 && size.height > 300 && size.height < 530, "\(page) \(size)")
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                                      backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = surface
                window.displayIfNeeded()
                surface.layoutSubtreeIfNeeded()
                let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds)!
                surface.cacheDisplay(in: surface.bounds, to: bitmap)
                let edge = bitmap.colorAt(x: 4, y: 6)!.usingColorSpace(.sRGB)!
                precondition(edge.alphaComponent > 0.99)
                precondition(dark ? edge.brightnessComponent < 0.25 : edge.brightnessComponent > 0.9)
                try bitmap.representation(using: .png, properties: [:])!.write(to: target.appending(path: name))
            }
        }
        print("PASS  preferences, update states, modes, icon hover previews, provider ordering, CodeAPI lifecycle, private snapshot and 16 panel renders")
    }
}
