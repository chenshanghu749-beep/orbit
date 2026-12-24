import Foundation

/// Calendar buckets, oldest first. Nil is an unavailable observation.
struct UsageSlice: Sendable, Equatable {
    var days: [Int?] = []
    var leaders: [String: Int] = [:]
    var latest: Date? = nil
    var events: [UsageEvent] = []
}

struct AgentSignal: Equatable, Sendable {
    var active = 0
    var pending = 0
    var latest: Date? = nil
}

/// Incremental, timestamped usage. Do not include prompts or session identifiers.
struct UsageEvent: Equatable, Sendable {
    let date: Date
    let model: String
    let tokens: Int
}

struct AgentReading: Sendable, Equatable {
    var usage = UsageSlice()
    var signal = AgentSignal()
    var budget: Budget? = nil
}
