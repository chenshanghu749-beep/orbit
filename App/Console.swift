import AppKit
import SwiftUI
import WidgetKit

@MainActor
final class Console: ObservableObject {
    @Published var options: Options {
        didSet {
            guard options != oldValue else { return }
            if let preferences { options.save(to: preferences) }
            if options.hiddenQuotaKeys != oldValue.hiddenQuotaKeys { publishWidget(quotaChanged: true) }
            if options.automaticUpdates != oldValue.automaticUpdates { scheduleUpdates() }
            onChange?(true)
        }
    }
    @Published private(set) var data: Rollup
    @Published private(set) var refreshing = false
    @Published private(set) var versionCheck = VersionCheck()
    private var versionTimer: Task<Void, Never>?
    private var versionTask: Task<Void, Never>?
    @Published var settingsPage = SettingsPage.menu
    @Published var listingAgents = false
    @Published private(set) var writeFailed = false
    private(set) var diagnostics: [String: String] = [:]
    var onChange: ((Bool) -> Void)?
    private let preferences: UserDefaults?
    private let meter: SessionMeter
    private let antigravity = AntigravityMeter()
    private let grok = GrokMeter()
    private let status = AntigravityStatus()
    private let calendarReader = CalendarReader()
    private let chatMeter = ChatMeter()
    private let databaseMeter = DatabaseMeter()
    private let piMeter = PiMeter()
    private let toolMeter = ToolActivity()
    private var statusObserver: Task<Void, Never>?
    private var observer: Task<Void, Never>?
    private var polling: Task<Void, Never>?
    private var request: Task<Void, Never>?
    private var grokRequest: Task<Void, Never>?
    let balanceService: BalanceService
    @Published var balances = [UUID: BalanceState]()
    var balanceTasks = [UUID: Task<Void, Never>]()
    private var grokAfter = Date.distantPast
    private var cursorUsage: CursorUsage?
    private var sent: DeskReport?
    private var lastReload: Date?
    private var pendingReload: Task<Void, Never>?
    private var forceModelReload = false

    init(preferences: UserDefaults? = .standard, initial: Rollup = Rollup(),
         balanceService: BalanceService = BalanceService()) {
        self.preferences = preferences
        self.balanceService = balanceService
        var settings = preferences.map(Options.load) ?? Options()
        if settings.migrateBalance(), let preferences { settings.save(to: preferences) }
        options = settings
        data = initial
        let root = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap {
            $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil
        } ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex")
        meter = SessionMeter(directory: root.appending(path: "sessions"))
    }

    var rows: [Budget] { data.rows(hiding: options.hiddenQuotaKeys) }
    var captions: [String] {
        let now = Date()
        let values = rows.filter { !$0.limits.isEmpty }
        if !options.showQuota || values.isEmpty { return [data.work.text] }
        return values.map { options.menuCaption(work: data.work, budget: $0, now: now) }
    }

    func start() {
        guard observer == nil else { return }
        scheduleUpdates()
        // Poll the tiny CLI status table independently. Initial history scans and
        // slow provider requests must never mask a short interactive question.
        statusObserver = Task {
            while !Task.isCancelled {
                await updateSignal()
                try? await Task.sleep(for: .milliseconds(750), tolerance: .milliseconds(100))
            }
        }
        observer = Task {
            while !Task.isCancelled {
                await sample()
                try? await Task.sleep(for: .seconds(3), tolerance: .milliseconds(400))
            }
        }
        polling = Task {
            while !Task.isCancelled {
                refresh(manual: false)
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(3))
            }
        }
    }

    private func scheduleUpdates() {
        versionTimer?.cancel()
        versionTimer = nil
        guard preferences != nil, options.automaticUpdates else { return }
        versionTimer = Task { [weak self] in
            while !Task.isCancelled {
                self?.checkVersion()
                do { try await Task.sleep(for: .seconds(6 * 3600), tolerance: .seconds(60)) }
                catch { return }
            }
        }
    }

    func checkVersion() {
        guard versionTask == nil else { return }
        versionCheck.checking = true
        versionTask = Task { [weak self] in
            let result = await ReleaseProbe.check(version: VersionCheck.installed, build: VersionCheck.build,
                                                  localApp: VersionCheck.localBuild, online: true)
            guard !Task.isCancelled, let self else { return }
            versionCheck.apply(result, at: Date())
            versionTask = nil
        }
    }

    func installUpdate(_ release: ReleaseProbe.Release) {
        guard versionTask == nil, versionCheck.beginInstall(release) else { return }
        versionTask = Task { [weak self] in
            do {
                try Task.checkCancellation()
                try await OrbitUpdate.install(release) { [weak self] stage in
                    guard self?.versionTask?.isCancelled == false else { return }
                    self?.versionCheck.advance(to: stage)
                }
                NSApp.terminate(nil)
            } catch {
                guard let self else { return }
                let cancelled = Task.isCancelled || error is CancellationError
                versionCheck.endInstall(error: cancelled ? nil : error.localizedDescription)
                versionTask = nil
            }
        }
    }

    func cancelUpdate() {
        guard versionCheck.canCancel else { return }
        versionTask?.cancel()
    }

    // A normal quit must allow the downloader and any active mount to clean up.
    // After the exchange, the relaunch helper is waiting for us to exit.
    func cancelUpdateForQuit() -> Task<Void, Never>? {
        guard let stage = versionCheck.stage, stage != .restarting, let versionTask else { return nil }
        versionTask.cancel()
        return versionTask
    }

    func stop() {
        versionTimer?.cancel()
        versionTimer = nil
        if versionCheck.stage != .restarting { versionTask?.cancel() }
        versionTask = nil
        versionCheck.checking = false
        pendingReload?.cancel()
        pendingReload = nil
        statusObserver?.cancel()
        statusObserver = nil
        observer?.cancel()
        polling?.cancel()
        request?.cancel()
        grokRequest?.cancel()
        grokRequest = nil
        stopBalanceRequests()
        observer = nil
        polling = nil
    }

    private func updateSignal() async {
        let signal = await status.measure(at: Date())
        guard !Task.isCancelled, data.work.antigravity != signal else { return }
        if data.work.agyBusy && signal.active + signal.pending == 0 { forceModelReload = true }
        data.work.antigravity = signal
        onChange?(false)
        publishWidget()
    }

    private func sample() async {
        let date = Date()
        async let calendar = calendarReader.read(at: date)
        async let gemini = antigravity.measure(at: date)
        async let grokUsage = grok.measure(at: date)
        async let metrics = meter.measure(at: date)
        async let chats = chatMeter.measure(at: date)
        async let databases = databaseMeter.measure(at: date)
        async let pi = piMeter.measure(at: date)
        async let tools = toolMeter.measure(at: date)
        let (history, agy, xai, reading) = await (calendar, gemini, grokUsage, metrics)
        var agents = await chats
        agents.merge(await databases) { first, _ in first }
        agents.merge(await pi) { first, _ in first }
        agents.merge(await tools) { first, _ in first }
        guard !Task.isCancelled, Calendar.current.isDateInToday(date) else { return }
        // Cursor and Grok Build share one product identity ("Grok Build"). Merge
        // local Cursor activity into "grok" while keeping daily usage deduplicated.
        if let cursorReading = agents.removeValue(forKey: "cursor") {
            var value = agents["grok"] ?? AgentReading()
            value.signal.active += cursorReading.signal.active
            value.signal.pending += cursorReading.signal.pending
            value.signal.latest = [value.signal.latest, cursorReading.signal.latest].compactMap { $0 }.max()
            agents["grok"] = value
        }
        if xai.latest != nil {
            var value = agents["grok"] ?? AgentReading()
            value.usage = xai
            value.signal.latest = [value.signal.latest, xai.latest].compactMap { $0 }.max()
            agents["grok"] = value
        }
        var live = agents.mapValues(\.usage)
        if let cursorUsage, cursorUsage.day == Calendar.current.startOfDay(for: date),
           let today = cursorUsage.today {
            live["cursor"] = today
        }
        // Hermes has cumulative per-session counters, not per-request timestamps.
        live["hermes"]?.events.removeAll()
        live["codex"] = UsageSlice(days: reading.activityDays, leaders: reading.leaders, latest: reading.latest, events: reading.events)
        live["antigravity"] = agy
        let all = history.merged(with: live)
        var perClient = all.perClient
        if let cursorTokens = perClient.removeValue(forKey: "cursor") {
            let existing = perClient["grok"] ?? 0
            perClient["grok"] = existing + min(cursorTokens, Int.max - existing)
        }
        var mergedSources = [String]()
        for source in all.sources {
            let key = source == "cursor" ? "grok" : source
            if !mergedSources.contains(key) { mergedSources.append(key) }
        }
        let work = Workload(running: reading.active, blocked: reading.pending, clients: reading.clients,
                            latest: reading.latest, sampled: true, antigravity: data.work.antigravity,
                            others: agents.mapValues(\.signal))
        let extra = agents.values.compactMap(\.budget).compactMap { $0.valid(at: date) }.sorted { $0.source < $1.source }
        let day = Calendar.current.startOfDay(for: date)
        guard data.work != work || data.sampleDay != day || data.activeDayCount != all.activeDayCount
                || data.activityDays != all.days || data.leaders != all.leaders || data.sources != mergedSources
                || data.grokSnapshotModels != all.grokSnapshotModels
                || data.perClient != perClient || data.otherBudgets != extra
                || data.estimate != reading.recentBudget || data.agyUsageTime != agy.latest || forceModelReload
        else {
            // An unchanged long-running turn still needs a fresh widget heartbeat.
            if date.timeIntervalSince(sent?.stamp ?? .distantPast) >= 60 { publishWidget() }
            return
        }
        var value = data
        value.sampleDay = day
        value.estimate = reading.recentBudget
        value.week = Array(all.days.suffix(7))
        value.activityDays = all.days
        value.activeDayCount = all.activeDayCount
        value.leaders = all.leaders
        value.sources = mergedSources
        value.perClient = perClient
        value.grokSnapshotModels = all.grokSnapshotModels
        value.otherBudgets = extra
        value.agyUsageTime = agy.latest
        value.work = work
        data = value
        onChange?(false)
        publishWidget()
    }

    func refresh(manual: Bool = true) {
        refreshBalances(manual: manual)
        if grokRequest == nil, manual || Date() >= grokAfter, shouldQueryGrok() {
            grokRequest = Task { [weak self] in
                await self?.readGrok()
                if !Task.isCancelled { self?.grokRequest = nil }
            }
        }
        guard !refreshing else { return }
        refreshing = true
        request = Task {
            defer { refreshing = false }
            await reloadAllowances()
        }
    }

    private func shouldQueryGrok() -> Bool {
        if cursorUsage != nil || data.work.others["grok"]?.latest != nil { return true }
        if (try? AllowanceProbe.command("grok")) != nil || (try? AllowanceProbe.command("cursor-agent")) != nil {
            return true
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return FileManager.default.fileExists(atPath: home.appending(path: ".cursor").path)
            || FileManager.default.fileExists(atPath: home.appending(path: ".grok").path)
    }

    // Query the unified Grok Build / Cursor plan directly: prefer the fast
    // Cursor CLI API when signed in, and fall back to the grok CLI billing paths.
    private func readGrok() async {
        let hadBudget = data.groups.contains { $0.source == "Grok Build" && !$0.limits.isEmpty }
        if !hadBudget { data.grokQuerying = true }
        var budget: Budget?
        var notice: String?
        var cooldown: TimeInterval = 300
        var cursorIssue: CursorUsage.Issue?
        do {
            let result = try await CursorUsage.read()
            cursorUsage = result
            if let found = result.budget {
                budget = found
                cooldown = 180
            } else {
                cursorIssue = .noPlan
            }
        } catch {
            let issue = error as? CursorUsage.Issue ?? .unavailable
            cursorIssue = issue
            if issue == .login { cursorUsage = nil }
        }
        guard !Task.isCancelled else { return }
        if budget == nil, (try? AllowanceProbe.command("grok")) != nil {
            do {
                budget = try await GrokAllowance.read()
                cooldown = 180
            } catch {
                let issue = error as? GrokAllowance.Issue ?? .unavailable
                notice = issue.rawValue
                cooldown = switch issue {
                case .subscription, .team, .noFolder: 3600
                case .unavailable: 300
                }
            }
        } else if budget == nil {
            if let cursorIssue {
                notice = cursorIssue.rawValue
                cooldown = cursorIssue == .login ? 3600 : 300
            }
        }
        guard !Task.isCancelled else { return }
        var value = data
        value.grokQuerying = false
        value.groups.removeAll { $0.source == "Grok Build" }
        if let budget { value.groups.append(budget) }
        value.grokNotice = budget == nil ? notice : nil
        data = value
        let reset = budget?.limits.compactMap(\.renews).min() ?? .distantFuture
        grokAfter = min(Date().addingTimeInterval(cooldown), reset)
        onChange?(false)
        publishWidget()
    }

    private struct Answer: Sendable {
        let name: String
        let groups: [Budget]
        let problem: String?
    }

    private func reloadAllowances() async {
        await withTaskGroup(of: Answer.self) { group in
            for name in ["Codex", "Antigravity"] {
                group.addTask {
                    do {
                        let values = try await (name == "Codex" ? AllowanceProbe.codex() : AllowanceProbe.antigravity())
                        return Answer(name: name, groups: values, problem: nil)
                    } catch {
                        return Answer(name: name, groups: [], problem: error.localizedDescription)
                    }
                }
            }
            for await result in group {
                guard !Task.isCancelled else { return }
                var updated = data
                updated.groups.removeAll { $0.source == result.name }
                updated.groups += result.groups
                diagnostics[result.name] = result.problem
                updated.issues = Set(diagnostics.keys)
                data = updated
                onChange?(false)
            }
        }
        guard !Task.isCancelled else { return }
        data.lastAttempt = Date()
        publishWidget()
    }

    /// For the read-only integration check, use the same pipeline without scheduling,
    /// writing preferences, creating a menu item, or notifying WidgetKit.
    func inspectOnce() async {
        precondition(preferences == nil)
        await updateSignal()
        if shouldQueryGrok() { await readGrok() }
        async let read: Void = sample()
        async let quota: Void = reloadAllowances()
        _ = await (read, quota)
    }

    func report(now: Date) -> DeskReport {
        let sameDay = data.sampleDay.map { Calendar.current.isDate($0, inSameDayAs: now) } == true
        // Activity determines the order, but changes to its timestamp alone
        // don't affect the widget. Keep sessionStamp for expiry checks.
        let budgets = data.recent(hiding: options.hiddenQuotaKeys).map {
            Budget(source: $0.source, tier: $0.tier, limits: $0.limits, credits: $0.credits,
                   activity: nil, sessionStamp: $0.sessionStamp)
        }
        return DeskReport(stamp: now, headline: data.work.headline, badge: nil,
                   series: data.samples(at: now), budgets: budgets,
                   activityDays: sameDay ? data.activityDays : [],
                   leaders: sameDay ? data.leaders : [:], activeDayCount: sameDay ? data.activeDayCount : nil,
                   grokSnapshotModels: sameDay ? data.grokSnapshotModels : nil)
    }

    private func publishWidget(quotaChanged: Bool = false) {
        guard preferences != nil, data.work.sampled else { return }
        let now = Date()
        let model = report(now: now)
        if !forceModelReload, let last = sent, Calendar.current.isDate(last.stamp, inSameDayAs: now),
           last.headline == model.headline,
           last.activityDays == model.activityDays, last.leaders == model.leaders, last.activeDayCount == model.activeDayCount,
           last.series == model.series, last.budgets == model.budgets,
           last.grokSnapshotModels == model.grokSnapshotModels,
           now.timeIntervalSince(last.stamp) < 60 { return }
        do {
            try Self.write(model, to: DeskReport.file)
            // Coalesce rapid in-turn counter changes. A new model, a completed
            // Antigravity turn or a new quota window should still appear promptly.
            let newModel = sent.map { Set($0.leaders.keys) != Set(model.leaders.keys) } ?? true
            let limits = sent?.budgets.map(\.limits) != model.budgets.map(\.limits)
            let changedState = model.headline != sent?.headline
            let interval = options.widgetCounterInterval
            let shouldReload = quotaChanged || forceModelReload || changedState || newModel || limits
                || now.timeIntervalSince(lastReload ?? .distantPast) >= interval
            sent = model
            writeFailed = false
            if shouldReload {
                pendingReload?.cancel()
                reloadWidget()
            } else if pendingReload == nil, let lastReload {
                let remaining = max(0, interval - now.timeIntervalSince(lastReload))
                pendingReload = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                    self?.reloadWidget()
                }
            }
        } catch {
            writeFailed = true
        }
    }

    private func reloadWidget() {
        forceModelReload = false
        pendingReload = nil
        lastReload = Date()
        WidgetCenter.shared.reloadTimelines(ofKind: DeskReport.kind)
    }

    static func write(_ report: DeskReport, to file: URL) throws {
        let fs = FileManager.default
        try fs.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(report).write(to: file, options: .atomic)
        try fs.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
