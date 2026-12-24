import Foundation

enum ReadingMode: String, CaseIterable, Codable {
    case activity = "状态文案"
    case carousel = "额度轮播"
    case both = "同时展示"

    func caption(state: String, allowance: String?) -> String {
        guard let allowance else { return state }
        switch self {
        case .activity: return state
        case .carousel: return allowance
        case .both: return "\(state)  ·  \(allowance)"
        }
    }
}

enum Face: String, Codable, CaseIterable {
    case satellite = "卫星"
    case lights = "红绿灯"
    case idea = "灯泡"
    case rotor = "风车"
    case cogs = "齿轮"
    case halo = "圆环"
    case orbit = "轨道"
    case terminal = "终端"
    case wave = "脉冲"
    case rocket = "火箭"
}

enum Tone: String, Codable, CaseIterable {
    case device = "跟随系统"
    case day = "浅色"
    case night = "深色"
}

struct Options: Codable, Equatable {
    var face = Face.satellite
    var mode = ReadingMode.both
    var seconds = 5
    var tone = Tone.device
    // The nil default also decodes preferences saved before animated icons.
    var motionEnabled: Bool?
    var animates: Bool {
        get { motionEnabled ?? true }
        set { motionEnabled = newValue }
    }
    var checkUpdates: Bool?
    var automaticUpdates: Bool {
        get { checkUpdates ?? true }
        set { checkUpdates = newValue }
    }
    var cursorUsage: Bool?
    var cursorEnabled: Bool {
        get { cursorUsage ?? false }
        set { cursorUsage = newValue }
    }
    var resetTimeEnabled: Bool?
    var showResetTime: Bool {
        get { resetTimeEnabled ?? false }
        set { resetTimeEnabled = newValue }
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
    static let keys = ["codex", "antigravity", "claude", "gemini", "grok", "cursor",
                       "opencode", "copilot", "hermes", "kiro", "pi", "omp"]
    static func name(_ key: String) -> String {
        switch key {
        case "codex": "Codex"
        case "antigravity": "Antigravity"
        case "claude": "Claude Code"
        case "gemini": "Gemini CLI"
        case "cursor": "Cursor"
        case "grok": "Grok Build"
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
        guard lamp != .clear, let key = orderedKeys.first else { return englishText }
        let name = Agents.name(key)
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
    var cursorNotice: String?

    func rows() -> [Budget] {
        // Distinct CLI pools have independent limits. Keep a single Gemini row when available.
        var order = ["Codex", "Antigravity"]
        if grokQuerying || grokNotice != nil || groups.contains(where: { $0.source == "Grok Build" }) {
            order.append("Grok Build")
        }
        if cursorNotice != nil { order.append("Cursor") }
        let available = groups + otherBudgets
        for item in available where !order.contains(item.source) { order.append(item.source) }
        return order.map { name in
            let choices = available.filter { $0.source == name }
            let chosen = name == "Antigravity" ? choices.first { $0.tier == "Gemini" } : nil
            let entry = chosen ?? choices.first ?? (name == "Codex" ? estimate : nil)
            let windows = (entry?.limits ?? []).sorted { $0.minutes < $1.minutes }
            let activity: Date?
            switch name {
            case "Codex": activity = work.latest
            case "Grok Build": activity = work.others["grok"]?.latest
            case "Cursor": activity = work.others["cursor"]?.latest
            case "Antigravity":
                activity = [work.antigravity.latest, agyUsageTime, entry?.activity].compactMap { $0 }.max()
            default: activity = entry?.activity
            }
            return Budget(source: name, tier: nil, limits: windows, credits: entry?.credits,
                          activity: activity, sessionStamp: entry?.sessionStamp)
        }
    }

    func recent() -> [Budget] {
        let available = rows().filter {
            !$0.limits.isEmpty || ($0.source != "Grok Build" && $0.source != "Cursor" && $0.activity != nil)
        }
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
    var shortText: String? { shortText(resetTimesAt: nil) }

    func shortText(resetTimesAt now: Date?) -> String? {
        guard !limits.isEmpty else { return nil }
        let values = limits.map { window in
            let label = now.map { window.menuResetText(at: $0) } ?? window.label
            return "\(label) \(window.percent)%"
        }.joined(separator: "  ")
        let reset = credits.map(String.init) ?? "—"
        let marker = sessionStamp == nil ? "" : " 快照"
        return "\(source)\(marker)  \(values)  ↻ \(reset)"
    }
}
