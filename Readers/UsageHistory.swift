import Foundation

/// One source can appear in the local calendar and in a live reader. Never add
/// those two snapshots of the same traffic together.
struct UsageHistory: Sendable, Equatable {
    var clients: [String: UsageSlice] = [:]
    var earlierDays = 0
    var hasCalendar = false
    var recordedAt: Date?

    struct Total: Equatable, Sendable {
        var days = [Int?](repeating: nil, count: 112)
        var leaders = [String: Int]()
        var activeDayCount: Int?
        var sources = [String]()
        var perClient = [String: Int]()
        // nil means today's count did not use a Grok Build context snapshot.
        var grokSnapshotModels: [String]?
    }

    func merged(with live: [String: UsageSlice]) -> Total {
        var result = Total()
        for key in Set(clients.keys).union(live.keys).sorted() {
            let saved = clients[key]
            let current = live[key]
            for index in result.days.indices {
                let prior = saved?.days.count == 112 ? saved?.days[index] : nil
                let sample = current?.days.count == 112 ? current?.days[index] : nil
                // A live CLI can retain fewer events than the daily archive. Use
                // the archive as a baseline, then only add newer dated events.
                // Snapshots without event times (Grok) must not be added.
                var amount = prior ?? sample
                var models = prior == nil ? current?.leaders ?? [:] : saved?.leaders ?? [:]
                if index == 111, let prior, let current {
                    if let recordedAt, !current.events.isEmpty {
                        var combined = prior
                        for event in current.events where event.date > recordedAt && event.tokens > 0 {
                            guard event.tokens <= Int.max/4096 - combined else { continue }
                            combined += event.tokens
                            if !event.model.isEmpty { models[event.model, default: 0] += event.tokens }
                        }
                        amount = combined
                    } else if let sample, sample > prior {
                        amount = sample
                        models = current.leaders
                    }
                }
                guard let amount, amount >= 0, amount <= Int.max/4096 else { continue }
                let old = result.days[index] ?? 0
                guard amount <= Int.max - old else { continue }
                result.days[index] = old + amount
                guard index == 111, amount > 0 else { continue }
                result.sources.append(key)
                result.perClient[key] = amount
                if key == "grok", let sample, sample > (prior ?? 0), current?.events.isEmpty == true {
                    result.grokSnapshotModels = models.keys.sorted()
                }
                for (model, value) in models where !model.isEmpty && value > 0 && value <= amount {
                    result.leaders[model, default: 0] += value
                }
            }
        }
        // Days with no events inside the observed period are idle days. Leave
        // the unobserved prefix unknown, particularly for a fresh installation.
        if let first = earlierDays > 0 ? 0 : result.days.firstIndex(where: { $0 != nil }) {
            for index in first..<112 where result.days[index] == nil { result.days[index] = 0 }
        }
        if hasCalendar {
            result.activeDayCount = earlierDays + result.days.compactMap { $0 }.filter { $0 > 0 }.count
        }
        return result
    }
}

/// Read only daily counters from an optional local calendar. No session bodies,
/// credentials, project identifiers or billing details enter the widget.
actor CalendarReader {
    private struct Store: Decodable {
        struct CalendarDays: Decodable {
            struct Day: Decodable {
                struct Observation: Decodable {
                    let client: String?
                    let modelId: String?
                    let tokens: Int?
                }
                let observations: [String: Observation]?
            }
            let days: [String: Day]
        }
        let calendars: [String: CalendarDays]
    }
    private struct Stamp: Equatable {
        let day: Date
        let zone: String
        let modified: Date?
        let size: Int?
    }
    private let file: URL
    private var stamp: Stamp?
    private var history = UsageHistory()

    init(file: URL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/Token Monitor/daily-history-calendars.json")) {
        self.file = file
    }

    func read(at now: Date, timeZone: TimeZone = .current) -> UsageHistory {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        if stamp?.day != today || stamp?.zone != timeZone.identifier { history = UsageHistory(); stamp = nil }
        guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, (values.fileSize ?? 0) < 32 * 1024 * 1024 else {
            history = UsageHistory()
            stamp = nil
            return history
        }
        let check = Stamp(day: today, zone: timeZone.identifier, modified: values.contentModificationDate, size: values.fileSize)
        guard stamp != check else { return history }
        guard let bytes = try? Data(contentsOf: file),
              let store = try? JSONDecoder().decode(Store.self, from: bytes),
              let source = store.calendars[timeZone.identifier] else { return history }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        var result = UsageHistory()
        result.hasCalendar = !source.days.isEmpty
        result.recordedAt = values.contentModificationDate
        for (date, day) in source.days {
            guard let observations = day.observations, date.count == 10,
                  let start = formatter.date(from: date), start <= today,
                  let diff = calendar.dateComponents([.day], from: start, to: today).day else { continue }
            if diff >= 112 {
                if observations.values.contains(where: { ($0.tokens ?? 0) > 0 }) { result.earlierDays += 1 }
                continue
            }
            for item in observations.values {
                guard let client = item.client?.lowercased(), !client.isEmpty,
                      let tokens = item.tokens, tokens >= 0, tokens < Int.max / 4096 else { continue }
                if result.clients[client] == nil {
                    result.clients[client] = UsageSlice(days: Array(repeating: nil, count: 112))
                }
                let prior = result.clients[client]?.days[111-diff] ?? 0
                guard prior <= Int.max / 4096 - tokens else { continue }
                result.clients[client]?.days[111-diff] = prior + tokens
                if diff == 0, let name = item.modelId, !name.isEmpty, name.count <= 128 {
                    result.clients[client]?.leaders[name, default: 0] += tokens
                }
            }
        }
        stamp = check
        history = result
        return history
    }
}
