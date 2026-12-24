import Foundation
import Darwin

/// A remaining allowance measured over one rolling or calendar window.
struct Allowance: Codable, Sendable, Equatable {
    let minutes: Int
    let percent: Int
    let renews: Date?

    var label: String {
        if minutes > 0 && minutes.isMultiple(of: 1440) { return "\(minutes / 1440)d" }
        if minutes > 0 && minutes.isMultiple(of: 60) { return "\(minutes / 60)h" }
        return "\(minutes)m"
    }
}

struct Budget: Codable, Sendable, Equatable {
    let source: String
    let tier: String?
    let limits: [Allowance]
    let credits: Int?
    let activity: Date?
    var sessionStamp: Date? = nil

    /// Never extend a session estimate past a reset or across an extended outage.
    func valid(at date: Date) -> Budget? {
        guard let sessionStamp else { return self }
        guard (0..<1800).contains(date.timeIntervalSince(sessionStamp)) else { return nil }
        let remaining = limits.filter { ($0.renews ?? .distantPast) > date }
        guard !remaining.isEmpty else { return nil }
        return Budget(source: source, tier: tier, limits: remaining, credits: nil,
                      activity: activity, sessionStamp: sessionStamp)
    }
}

/// Small, versioned wire format shared only by this application and its widget.
struct DeskReport: Codable, Sendable, Equatable {
    let stamp: Date
    let headline: String
    let badge: Data?
    let series: [Int?]
    let budgets: [Budget]
    var activityDays: [Int?] = []
    var leaders: [String: Int] = [:]
    var activeDayCount: Int? = nil
    var grokSnapshotModels: [String]? = nil

    static let kind = "io.github.chenshanghu749beep.AgentPulseNext.glance"
    static var file: URL {
        // The extension's own homeDirectory points inside its sandbox.
        let root: URL
        if let home = getpwuid(getuid())?.pointee.pw_dir {
            root = URL(fileURLWithPath: String(cString: home), isDirectory: true)
        } else {
            root = FileManager.default.homeDirectoryForCurrentUser
        }
        return root.appending(path: "Library/Application Support/Agent Pulse Next/glance.json")
    }
}

func recentSamples(_ week: [Int?], from stamp: Date, to now: Date,
                   calendar: Calendar = .current) -> [Int?] {
    let distance = calendar.dateComponents([.day], from: calendar.startOfDay(for: stamp),
                                          to: calendar.startOfDay(for: now)).day ?? 7
    guard week.count == 7, (0..<7).contains(distance) else { return Array(repeating: nil, count: 7) }
    return Array(week.dropFirst(distance)) + Array(repeating: nil, count: distance)
}

// A timeline refresh can arrive before an updated host has published its first report.
extension DeskReport {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        stamp = try fields.decode(Date.self, forKey: .stamp)
        headline = try fields.decode(String.self, forKey: .headline)
        badge = try fields.decodeIfPresent(Data.self, forKey: .badge)
        series = try fields.decode([Int?].self, forKey: .series)
        budgets = try fields.decode([Budget].self, forKey: .budgets)
        activityDays = try fields.decodeIfPresent([Int?].self, forKey: .activityDays) ?? []
        activeDayCount = try fields.decodeIfPresent(Int.self, forKey: .activeDayCount)
        grokSnapshotModels = try fields.decodeIfPresent([String].self, forKey: .grokSnapshotModels)
        leaders = try fields.decodeIfPresent([String: Int].self, forKey: .leaders) ?? [:]
    }
}
