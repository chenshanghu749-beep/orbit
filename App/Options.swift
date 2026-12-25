import Foundation

enum ReadingMode: String, CaseIterable, Codable {
    case activity = "状态文案"
    case carousel = "额度轮播"
    case both = "同时展示"
    case badge = "仅图标"

    func caption(state: String, allowance: String?) -> String {
        guard let allowance else { return state }
        switch self {
        case .activity, .badge: return state
        case .carousel: return allowance
        case .both: return "\(state)  ·  \(allowance)"
        }
    }
}

enum QuotaStyle: String, CaseIterable {
    case percent = "仅百分比"
    case period = "额度周期"
    case countdown = "重置时间"
}

enum Face: String, Codable, CaseIterable {
    case satellite = "卫星"
    case lights = "红绿灯"
    case idea = "灯泡"
    case rotor = "风车"
    case cogs = "齿轮"
    case terminal = "终端"
    case rocket = "火箭"
    case equalizer = "声浪"
    case bounce = "弹球"
    case bunny = "像素兔"
    case kitten = "橘猫"

    init(from decoder: Decoder) throws {
        // A retired icon should not reset unrelated display and update preferences.
        let name = try decoder.singleValueContainer().decode(String.self)
        self = name == "金渐层" ? .kitten : Face(rawValue: name) ?? .satellite
    }
}

enum Tone: String, Codable, CaseIterable {
    case device = "跟随系统"
    case day = "浅色"
    case night = "深色"
}

struct Options: Codable, Equatable {
    var face: Face
    var mode: ReadingMode
    var seconds: Int
    var tone: Tone
    var checkUpdates: Bool?
    var resetTimeEnabled: Bool?
    private var agentQuotaEnabled: Bool?
    private var hiddenAgentQuotas: Set<String>?
    var codeAPIAgents: Set<String>?
    var balanceProviders: [BalanceProvider]?

    struct BalanceProvider: Identifiable, Codable, Equatable, Sendable {
        var id = UUID()
        var name: String
        var endpoint: String
    }

    private var badgeEnabled: Bool?
    private var logoEnabled: Bool?
    private var percentOnly: Bool?
    private var lowPowerEnabled: Bool?

    init(face: Face = .satellite, mode: ReadingMode = .both, seconds: Int = 5, tone: Tone = .device,
         checkUpdates: Bool? = nil, resetTimeEnabled: Bool? = nil) {
        self.face = face
        self.mode = mode
        self.seconds = seconds
        self.tone = tone
        self.checkUpdates = checkUpdates
        self.resetTimeEnabled = resetTimeEnabled
        // Existing JSON has no percentOnly key and keeps its period/countdown layout.
        if resetTimeEnabled == nil { percentOnly = true }
    }

    var automaticUpdates: Bool {
        get { checkUpdates ?? true }
        set { checkUpdates = newValue }
    }

    var lowPower: Bool {
        get { lowPowerEnabled == true }
        set { lowPowerEnabled = newValue ? true : nil }
    }

    // Only coalesce background counters. Status transitions bypass this delay.
    var widgetCounterInterval: TimeInterval { lowPower ? 30 : 15 }

    // Preserve the old global opt-out until the first individual edit.
    var hiddenQuotaKeys: Set<String> {
        hiddenAgentQuotas ?? (agentQuotaEnabled == false ? Set(Agents.keys) : [])
    }

    func showsQuota(for key: String) -> Bool {
        !hiddenQuotaKeys.contains(Agents.quotaKey(key))
    }

    mutating func setQuota(_ visible: Bool, for key: String) {
        var hidden = hiddenQuotaKeys
        let key = Agents.quotaKey(key)
        if visible { hidden.remove(key) } else { hidden.insert(key) }
        hiddenAgentQuotas = hidden.isEmpty ? nil : hidden
        agentQuotaEnabled = nil
    }

    // A provider logo identifies a quota and cannot be the only menu content.
    var canHideBadge: Bool { showStatus || showQuota }
    var canHideStatus: Bool { showBadge || showQuota }
    var canHideQuota: Bool { showBadge || showStatus }
    var showBadge: Bool {
        get { mode == .badge || badgeEnabled != false }
        set { if newValue || canHideBadge { badgeEnabled = newValue } }
    }
    var showStatus: Bool {
        get { mode == .activity || mode == .both }
        set {
            guard newValue || canHideStatus else { return }
            mode = showQuota ? (newValue ? .both : .carousel) : (newValue ? .activity : .badge)
        }
    }
    var showQuota: Bool {
        get { mode == .carousel || mode == .both }
        set {
            guard newValue || canHideQuota else { return }
            mode = showStatus ? (newValue ? .both : .activity) : (newValue ? .carousel : .badge)
        }
    }
    var showLogo: Bool {
        get { showQuota && logoEnabled != false }
        set { if showQuota { logoEnabled = newValue } }
    }
    var quotaStyle: QuotaStyle {
        get {
            if resetTimeEnabled == true { return .countdown }
            return percentOnly == true ? .percent : .period
        }
        set {
            percentOnly = newValue == .percent ? true : nil
            resetTimeEnabled = newValue == .countdown
        }
    }
    var showResetTime: Bool {
        get { quotaStyle == .countdown }
        set { quotaStyle = newValue ? .countdown : .period }
    }

    func menuCaption(work: Workload, budget: Budget?, now: Date) -> String {
        guard showQuota, let budget, showsQuota(for: budget.source),
              let window = budget.menuLimits(quotaStyle).first else { return work.text }
        let quota: String?
        if quotaStyle == .percent {
            let name = showLogo ? budget.source + "  " : ""
            quota = name + (budget.sessionStamp == nil ? "" : "≈") + "\(window.percent)%"
        } else {
            quota = budget.shortText(resetTimesAt: showResetTime ? now : nil, showSource: showLogo)
        }
        return mode.caption(state: work.text, allowance: quota)
    }
    static let periods = [3, 5, 10, 15]
    static let key = "next.preferences.1"

    static func load(_ domain: UserDefaults) -> Self {
        guard let bytes = domain.data(forKey: key),
              var value = try? JSONDecoder().decode(Self.self, from: bytes) else { return Self() }
        if !periods.contains(value.seconds) { value.seconds = 5 }
        return value
    }

    func save(to domain: UserDefaults) {
        if let bytes = try? JSONEncoder().encode(self) { domain.set(bytes, forKey: Self.key) }
    }
}

enum Lamp: Equatable {
    case working, pending, clear
}

enum Agents {
    static let keys = ["codex", "antigravity", "claude", "gemini", "grok",
                       "opencode", "copilot", "hermes", "kiro", "pi", "omp"]
    // Activity uses stable keys, while allowance readers return provider names.
    static func quotaKey(_ source: String) -> String {
        if source == "cursor" || source == "Cursor" { return "grok" }
        return keys.first { name($0) == source } ?? source
    }

    static func name(_ key: String) -> String {
        switch key {
        case "codex": "Codex"
        case "antigravity": "Antigravity"
        case "claude": "Claude Code"
        case "gemini": "Gemini CLI"
        case "cursor", "grok": "Grok Build"
        case "opencode": "OpenCode"
        case "copilot": "GitHub Copilot"
        case "hermes": "Hermes"
        case "kiro": "Kiro"
        case "pi": "Pi"
        case "omp": "Oh My Pi"
        default: key
        }
    }
}

struct Workload: Equatable {
    var running: Int = 0
    var blocked: Int = 0
    var clients: [String] = []
    var latest: Date?
    var sampled = false
    var antigravity = AgentSignal()
    var others = [String: AgentSignal]()

    var signals: [String: AgentSignal] {
        var list = others
        list["codex"] = AgentSignal(active: running, pending: blocked, latest: latest)
        list["antigravity"] = antigravity
        return list
    }

    var agyBusy: Bool { antigravity.active + antigravity.pending > 0 }
    var recentActivity: Date? { signals.values.compactMap(\.latest).max() }
    private var totalBlocked: Int { others.values.reduce(blocked + antigravity.pending) { $0 + $1.pending } }
    private var totalRunning: Int { others.values.reduce(running + antigravity.active) { $0 + $1.active } }

    var orderedKeys: [String] {
        let list = signals
        func priority(_ key: String) -> Int {
            guard let value = list[key] else { return 0 }
            if value.pending > 0 { return 3 }
            if value.active > 0 { return 2 }
            return value.latest == nil ? 0 : 1
        }
        return Agents.keys.sorted { a, b in
            let x = priority(a), y = priority(b)
            if x != y { return x > y }
            return (list[a]?.latest ?? .distantPast) > (list[b]?.latest ?? .distantPast)
        }
    }

    var sources: String {
        let list = signals
        let active = orderedKeys.filter { (list[$0]?.active ?? 0) + (list[$0]?.pending ?? 0) > 0 }
        if active.isEmpty {
            if let first = orderedKeys.first, list[first]?.latest != nil { return Agents.name(first) }
            return "Agent"
        }
        let first = active.prefix(2).map(Agents.name).joined(separator: " · ")
        return active.count > 2 ? first + " +\(active.count - 2)" : first
    }

    var headline: String {
        let name = lamp == .clear ? sources : orderedKeys.first.map(Agents.name) ?? "Agent"
        return name + " · " + englishText
    }

    var lamp: Lamp {
        totalBlocked > 0 ? .pending : (totalRunning > 0 ? .working : .clear)
    }

    var englishText: String {
        guard sampled || lamp != .clear else { return "Load" }
        switch lamp {
        case .working: return "Run"
        case .pending: return "Wait"
        case .clear: return "Idle"
        }
    }

    var text: String {
        if !sampled && lamp == .clear { return "读取中" }
        if totalBlocked > 0 { return totalBlocked == 1 ? "等待工具" : "\(totalBlocked) 等待工具" }
        if totalRunning > 0 { return totalRunning == 1 ? "执行中" : "\(totalRunning) 执行中" }
        return "已就绪"
    }

    var description: String {
        if totalBlocked > 0 && totalRunning > 0 { return "\(totalBlocked) 等待工具 · \(totalRunning) 执行中" }
        return text
    }
}

struct Rollup {
    var groups: [Budget] = []
    var issues = Set<String>()
    var lastAttempt: Date?
    var work = Workload()
    var week: [Int?] = Array(repeating: nil, count: 7)
    var sampleDay: Date?
    var estimate: Budget?

    var activityDays: [Int?] = []
    var leaders: [String: Int] = [:]
    var activeDayCount: Int?
    var sources: [String] = []
    var agyUsageTime: Date?
    var perClient = [String: Int]()
    var grokSnapshotModels: [String]?
    var otherBudgets = [Budget]()
    var grokNotice: String?
    var grokQuerying = false

    func rows(hiding hidden: Set<String> = []) -> [Budget] {
        // Distinct CLI pools have independent limits. Keep a single Gemini row when available.
        var order = ["Codex", "Antigravity"]
        if grokQuerying || grokNotice != nil || groups.contains(where: { $0.source == "Grok Build" }) {
            order.append("Grok Build")
        }
        let available = groups + otherBudgets
        for item in available where !order.contains(item.source) { order.append(item.source) }
        return order.compactMap { name in
            guard !hidden.contains(Agents.quotaKey(name)) else { return nil }
            let choices = available.filter { $0.source == name }
            let chosen = name == "Antigravity" ? choices.first { $0.tier == "Gemini" } : nil
            let entry = chosen ?? choices.first ?? (name == "Codex" ? estimate : nil)
            let windows = (entry?.limits ?? []).sorted { $0.minutes < $1.minutes }
            let activity: Date?
            switch name {
            case "Codex": activity = work.latest
            case "Grok Build":
                activity = [work.others["grok"]?.latest, work.others["cursor"]?.latest].compactMap { $0 }.max()
            case "Antigravity":
                activity = [work.antigravity.latest, agyUsageTime, entry?.activity].compactMap { $0 }.max()
            default: activity = entry?.activity
            }
            return Budget(source: name, tier: nil, limits: windows, credits: entry?.credits,
                          activity: activity, sessionStamp: entry?.sessionStamp)
        }
    }

    func recent(hiding hidden: Set<String> = []) -> [Budget] {
        // Filter before ranking so another visible provider can fill the slot.
        let available = rows(hiding: hidden).filter { !$0.limits.isEmpty || $0.credits != nil }
        return available.enumerated().sorted { a, b in
            let x = a.element.activity ?? .distantPast
            let y = b.element.activity ?? .distantPast
            return x == y ? a.offset < b.offset : x > y
        }.prefix(2).map(\.element)
    }

    func samples(at now: Date) -> [Int?] {
        guard let day = sampleDay else { return Array(repeating: nil, count: 7) }
        return recentSamples(week, from: day, to: now)
    }
}

extension Allowance {
    /// Report full 24-hour periods, independent of local midnight and DST.
    func menuResetText(at now: Date) -> String {
        guard let remaining = renews?.timeIntervalSince(now), remaining > 0,
              let minutes = Int(exactly: (remaining / 60).rounded(.down)) else { return "—" }
        if minutes < 60 { return "\(max(1, minutes))m" }
        let hours = minutes / 60
        return hours >= 24 ? "\(hours / 24)d" : "\(hours)h"
    }
}

extension Budget {
    func menuLimits(_ style: QuotaStyle) -> [Allowance] {
        guard style == .percent else { return Array(limits.prefix(2)) }
        // Single-line percentages use the five-hour pool even when the API
        // lists a shorter or longer window first.
        let primary = limits.first { $0.minutes == 300 } ?? limits.min { $0.minutes < $1.minutes }
        return primary.map { [$0] } ?? []
    }

    var shortText: String? { shortText(resetTimesAt: nil) }

    func shortText(resetTimesAt now: Date?, showSource: Bool = true) -> String? {
        guard !limits.isEmpty else { return nil }
        let values = limits.map { window in
            let label = now.map { window.menuResetText(at: $0) } ?? window.label
            return "\(label) \(window.percent)%"
        }.joined(separator: "  ")
        let reset = credits.map(String.init) ?? "—"
        let marker = sessionStamp == nil ? "" : " 快照"
        let prefix = showSource ? "\(source)\(marker)  " : (sessionStamp == nil ? "" : "≈")
        return "\(prefix)\(values)  ↻ \(reset)"
    }
}
