import AppKit
import SwiftUI
import os

@main
struct ShellChecks {
    @MainActor private static func checkAgentQuotas() throws {
        let now = Date()
        let limit = Allowance(minutes: 300, percent: 67, renews: nil)
        let work = Workload(sampled: true, others: ["grok": AgentSignal(latest: now)])
        let groups = ["Grok Build", "Codex", "Antigravity"].map {
            Budget(source: $0, tier: nil, limits: [limit], credits: 1, activity: nil)
        }
        let model = Console(preferences: nil, initial: Rollup(groups: groups, work: work, week: [1,2,3,4,5,6,7],
                                                              sampleDay: now, leaders: ["grok-4": 7], perClient: ["grok": 7]))
        precondition(model.report(now: now).budgets.map(\.source) == ["Grok Build", "Codex"])
        model.options.setQuota(false, for: "grok")
        let report = model.report(now: now)
        precondition(report.headline == "Grok Build · Idle" && report.badge == nil)
        precondition(report.series.last == 7 && report.leaders["grok-4"] == 7 && model.data.perClient["grok"] == 7)
        precondition(report.budgets.map(\.source) == ["Codex", "Antigravity"])
        precondition(model.rows == report.budgets && model.captions.count == 2)
        model.options.setQuota(false, for: "codex")
        model.options.setQuota(false, for: "antigravity")
        let bytes = try JSONEncoder().encode(model.report(now: now))
        precondition(model.rows.isEmpty && model.captions == [work.text])
        let empty = try JSONDecoder().decode(DeskReport.self, from: bytes)
        precondition(empty.budgets.isEmpty && empty.headline == report.headline)
        model.options.setQuota(true, for: "codex")
        precondition(model.report(now: now).budgets.map(\.source) == ["Codex"])
    }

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
        let store = OSAllocatedUnfairLock(initialState: ["codeapi.nexita.net": "legacy-key"])
        let custom = Options.BalanceProvider(name: "开发账户", endpoint: "https://pay.example.org/balance")
        let service = BalanceService(
            load: { account in store.withLock { $0[account] } },
            save: { account, key in store.withLock { $0[account] = key } },
            remove: { account in store.withLock { $0[account] = nil } },
            query: { key, endpoint in
                if endpoint == CodeAPIBalance.preset && key == "legacy-key" {
                    return .init(value: 80, currency: "USD")
                }
                guard endpoint == custom.endpoint && key == "orbit-fixture" else {
                    throw CodeAPIBalance.Issue.unauthorized
                }
                return .init(value: Decimal(12345) / 100, currency: "CNY")
            }
        )
        let suite = "orbit.tests.balance." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let empty = Console(preferences: prefs, initial: data, balanceService: service)
        empty.refreshBalances()
        precondition(empty.balanceTasks.isEmpty && empty.balanceProviders.isEmpty)
        let invalid = Options.BalanceProvider(name: "orbit-fixture", endpoint: custom.endpoint)
        empty.updateBalance(.connect, for: invalid, key: "orbit-fixture")
        await empty.balanceTasks[invalid.id]?.value
        precondition(empty.balanceProviders.isEmpty && empty.balance(for: invalid).editingError != nil)
        // The old configuration could include a key with no Agent association.
        var old = Options()
        old.codeAPIAgents = []
        old.save(to: prefs)
        let model = Console(preferences: prefs, initial: data, balanceService: service)
        let original = Options.BalanceProvider.legacy
        precondition(model.balanceProviders == [original] && Options.load(prefs).codeAPIAgents == nil)
        model.refreshBalances(now: clock)
        model.updateBalance(.connect, for: custom, key: " orbit-fixture ", now: clock)
        model.updateBalance(.disconnect, for: custom)
        for task in model.balanceTasks.values { await task.value }
        precondition(model.balance(for: original).display == "$80.00")
        precondition(model.balance(for: custom).display == CodeAPIBalance.text(Decimal(12345) / 100, currency: "CNY"))
        precondition(Options.load(prefs).balanceProviders == [original, custom])
        let snapshot = try JSONEncoder().encode(model.report(now: clock))
        for bytes in [snapshot, prefs.data(forKey: Options.key)!] {
            let text = String(decoding: bytes, as: UTF8.self)
            precondition(!text.contains("orbit-fixture") && !text.contains("legacy-key") && !text.contains("123.45"))
        }
        precondition(!String(decoding: snapshot, as: UTF8.self).contains("pay.example.org"))
        model.updateBalance(.connect, for: custom, key: "rejected", now: clock)
        await model.balanceTasks[custom.id]?.value
        precondition(model.balance(for: custom).editingError != nil && model.balance(for: custom).amount != nil)
        precondition(store.withLock { $0[custom.account] == "orbit-fixture" })
        var renamed = custom
        renamed.name = "新名称"
        model.updateBalance(.connect, for: renamed)
        let restored = Console(preferences: prefs, initial: data, balanceService: service)
        precondition(restored.balanceProviders == [original, renamed])
        restored.refreshBalances(manual: false, now: clock)
        for task in restored.balanceTasks.values { await task.value }
        precondition(restored.balance(for: custom).amount != nil)
        restored.refreshBalances(manual: false, now: clock.addingTimeInterval(299))
        precondition(restored.balanceTasks.isEmpty)
        var redirected = renamed
        redirected.endpoint = "https://untrusted.example.org/"
        precondition(redirected.account != renamed.account)
        restored.updateBalance(.connect, for: redirected)
        precondition(restored.balanceProviders == [original, renamed])
        store.withLock { $0[original.account] = nil }
        restored.refreshBalances(manual: false, now: clock.addingTimeInterval(300))
        for task in restored.balanceTasks.values { await task.value }
        precondition(restored.balance(for: original).error != nil && restored.balance(for: custom).amount != nil)
        restored.updateBalance(.disconnect, for: renamed)
        await restored.balanceTasks[renamed.id]?.value
        precondition(Options.load(prefs).balanceProviders == [original])
        precondition(store.withLock { $0[custom.account] == nil })
        restored.updateBalance(.disconnect, for: original)
        await restored.balanceTasks[original.id]?.value
        precondition(Options.load(prefs).balanceProviders == [] && restored.balances.isEmpty)
    }

    @MainActor
    static func main() async throws {
        try checkAgentQuotas()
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
        var display = data
        display.perClient = ["codex": 300_000, "antigravity": 83_500, "claude": 29_330]
        display.work.antigravity = AgentSignal(latest: clock.addingTimeInterval(-3600))
        display.work.others["claude"] = AgentSignal(latest: clock.addingTimeInterval(-1800))
        let preview = Console(preferences: nil, initial: display)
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
        precondition(read.budgets.allSatisfy { $0.activity == nil })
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
        precondition(cross.headline == "Agent · Idle")
        var build = data
        build.work = Workload(sampled: true, others: ["grok": AgentSignal(active: 1, latest: clock)])
        build.grokSnapshotModels = ["grok-4"]
        build.leaders = ["grok-4": 3200]
        let grok = Console(preferences: nil, initial: build)
        grok.options.face = .rocket
        let rocket = grok.report(now: clock)
        precondition(rocket.headline == "Grok Build · Run" && rocket.badge == nil)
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
        precondition(!defaults.lowPower && defaults.widgetCounterInterval == 15)
        let settings = Options(face: .cogs, mode: .activity, seconds: 10, tone: .night)
        settings.save(to: prefs)
        precondition(Options.load(prefs) == settings)
        precondition(Face.allCases == [.satellite, .lights, .idea, .rotor, .cogs,
                                       .terminal, .rocket, .equalizer, .bounce, .bunny, .kitten])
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
        precondition(!olderOptions.lowPower)
        var saving = olderOptions
        saving.lowPower = true
        saving.save(to: prefs)
        let savedPower = Options.load(prefs)
        precondition(savedPower.lowPower && savedPower.widgetCounterInterval == 30 && savedPower == saving)
        saving.lowPower = false
        precondition(saving == olderOptions)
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
        migrated.face = .kitten
        migrated.save(to: prefs)
        precondition(Options.load(prefs) == migrated)
        let previousCat = Data(#"{"face":"金渐层","mode":"额度轮播","seconds":10,"tone":"浅色"}"#.utf8)
        prefs.set(previousCat, forKey: Options.key)
        let tabby = Options.load(prefs)
        precondition(tabby.face == .kitten && tabby.mode == .carousel && tabby.seconds == 10 && tabby.tone == .day)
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
            precondition(icons.allSatisfy { data in
                guard let bitmap = NSBitmapImageRep(data: data) else { return false }
                return bitmap.pixelsWide == Int(Beacon.width(face)) * 2 && bitmap.pixelsHigh == Int(Beacon.height(face)) * 2
            })
        }
        // The unbundled checks executable has no icon of its own.
        if let icon = NSImage(contentsOfFile: "Project/Orbit.png") {
            NSApplication.shared.applicationIconImage = icon
        }
        let target = URL(fileURLWithPath: "out", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let pages: [String: SettingsPage] = [
            "Settings": .menu, "BadgeOnly": .menu, "Quotas": .agents, "Balances": .balances,
            "Connected": .balances, "General": .general
        ]
        let vendor = Options.BalanceProvider(name: "CodeAPI", endpoint: "https://example.org/v1/usage")
        let vendor2 = Options.BalanceProvider(name: "开发账户", endpoint: "https://pay.example.org/balance")
        for dark in [false, true] {
            for page in ["Menu", "Settings", "BadgeOnly", "Agents", "AgentsHidden", "Quotas", "Balances", "Connected", "General", "Account"] {
                let connected = ["Connected", "Account"].contains(page)
                preview.listingAgents = page.hasPrefix("Agents")
                preview.options.face = page == "BadgeOnly" || (page == "Settings" && dark) ? .kitten : .satellite
                preview.options.mode = page == "BadgeOnly" ? .badge : .both
                preview.options.setQuota(page != "AgentsHidden" && page != "Quotas", for: "codex")
                preview.options.balanceProviders = connected ? [vendor, vendor2] : []
                preview.balances = connected ? [
                    vendor.id: BalanceState(amount: Decimal(1248) / 100, updated: clock),
                    vendor2.id: BalanceState(amount: Decimal(298) / 10, currency: "CNY", updated: clock)
                ] : [:]
                preview.options.tone = dark ? .night : .day
                preview.options.quotaStyle = dark ? (page == "Settings" ? .period : .countdown) : .percent
                let name = page + (dark ? "-Dark" : "-Light") + ".png"
                let surface: NSView
                let window: NSWindow
                if let section = pages[page] {
                    preview.settingsPage = section
                    // Exercise the same unified toolbar and full-size hosting view as the app.
                    window = SettingsWindow(rootView: OrbitSettings(monitor: preview, previewDate: clock))
                    let content = window.contentView!
                    precondition(content.fittingSize == OrbitSettings.size, "\(page) \(content.fittingSize)")
                    precondition(content.bounds.size == OrbitSettings.size)
                    precondition(window.styleMask.contains(.fullSizeContentView))
                    surface = content.superview!
                } else {
                    surface = NSHostingView(rootView: Panel(monitor: preview, previewDate: clock)
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                        .environment(\.colorScheme, dark ? .light : .dark))
                    let size = surface.fittingSize
                    precondition(size.width == 406 && size.height > 300 && size.height < 550, "\(page) \(size)")
                    window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                                      backing: .buffered, defer: false)
                    window.contentView = surface
                }
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.displayIfNeeded()
                surface.layoutSubtreeIfNeeded()
                let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds)!
                surface.cacheDisplay(in: surface.bounds, to: bitmap)
                let edge = bitmap.colorAt(x: 12, y: bitmap.pixelsHigh / 2)!.usingColorSpace(.sRGB)!
                precondition(edge.alphaComponent > 0.99)
                precondition(dark ? edge.brightnessComponent < 0.25 : edge.brightnessComponent > 0.9)
                if page == "Balances" {
                    let scale = CGFloat(bitmap.pixelsWide) / surface.bounds.width
                    let field = bitmap.colorAt(x: Int(690 * scale), y: Int(121 * scale))!.usingColorSpace(.sRGB)!
                    precondition(dark ? field.brightnessComponent < 0.25 : field.brightnessComponent > 0.9,
                                 "Provider input did not follow the selected appearance")
                }
                try bitmap.representation(using: .png, properties: [:])!.write(to: target.appending(path: name))
            }
        }
        print("PASS  preferences, update states, modes, icon hover previews, provider ordering, multi-provider balances, private snapshot and 20 panel / settings renders")
    }
}
