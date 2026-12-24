import Darwin
import Foundation

struct MeterReading: Sendable {
    let days: [Int?] // Seven local calendar days, oldest first. nil means no observation.
    let latest: Date?
    let active: Int
    let pending: Int
    let clients: [String]
    var recentBudget: Budget? = nil
    var activityDays: [Int?] = [] // Oldest first, including today.
    var leaders: [String: Int] = [:] // Only today's tokens with an identified model.
    var events: [UsageEvent] = [] // Today's deduplicated increments, including unknown models.

    init(days: [Int?], latest: Date?, active: Int, pending: Int, clients: [String] = []) {
        self.days = days
        self.latest = latest
        self.active = active
        self.pending = pending
        self.clients = clients
    }
}

actor SessionMeter {
    private static let dayCount = 112
    private let directory: URL
    private let archive: URL?
    private var logs: [URL: SessionLog] = [:]
    private var lastWalk: Date?
    private var firstDay: Date?
    private var activity = [Int?](repeating: nil, count: dayCount)
    private var leaders = [String: Int]()
    private var events = [UsageEvent]()
    private var backfill: Task<Void, Never>?
    private var historyChanged = false
    private let decoder = JSONDecoder()

    init(directory: URL) {
        let root = directory.standardizedFileURL
        self.directory = root
        // Codex moves a rollout to this sibling when the user archives a thread.
        // A custom input directory must not widen the read scope to arbitrary siblings.
        self.archive = root.lastPathComponent == "sessions"
            ? root.deletingLastPathComponent().appendingPathComponent("archived_sessions", isDirectory: true)
            : nil
    }

    func measure(at now: Date) -> MeterReading {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: 1 - Self.dayCount, to: today)!
        let week = calendar.date(byAdding: .day, value: -6, to: today)!
        if let firstDay, start < firstDay { logs.removeAll() }
        let walk = firstDay != start || lastWalk.map { !(0..<60).contains(now.timeIntervalSince($0)) } ?? true
        var changed = firstDay != start || historyChanged
        historyChanged = false
        if firstDay != start {
            backfill?.cancel()
            backfill = nil
        }
        if walk { lastWalk = now }
        firstDay = start

        let files = discover(walk: walk, now: now)
        var keep: Set<URL> = []
        var latest: Date?
        var sessions: [String: SessionLog] = [:]
        // Make the current week available promptly, even for a large archive.
        var archiveBudget: off_t = 8 * 1024 * 1024
        var deferred = [(URL, Bool)]()
        for (url, stamp, archived) in files {
            // A resumed session can be in any date folder. Once a newer real activity
            // is known, files older than both it and the window need no body scan.
            if stamp.modified < start, let latest, stamp.modified < latest { continue }
            if stamp.modified < week, latest != nil, logs[url] == nil {
                // A normal poll can discover a move into the flat archive.
                // Keep a large backfill running across periodic inventories.
                guard backfill == nil else { continue }
                if stamp.size > archiveBudget {
                    deferred.append((url, archived))
                    continue
                }
                archiveBudget -= stamp.size
            }
            let log = logs[url] ?? SessionLog(archived: archived)
            if stamp != log.stamp {
                guard log.refresh(url: url, since: start, decoder: decoder) else { continue }
                if log.usageChanged { changed = true }
                logs[url] = log
            }
            keep.insert(url)
            guard let date = log.latest else { continue }
            latest = max(latest ?? date, date)
            guard !archived else { continue }
            let key = log.id ?? url.path
            if let previous = sessions[key], let time = previous.latest, time >= date { continue }
            sessions[key] = log
        }
        if keep.count != logs.count {
            logs = logs.filter { keep.contains($0.key) }
            changed = true
        }
        if !deferred.isEmpty {
            // A single old file can be huge. Decode away from the actor so
            // live state can continue polling while the archive is loading.
            backfill = Task.detached(priority: .background) { [weak self, deferred] in
                let decoder = JSONDecoder()
                for (url, archived) in deferred {
                    guard !Task.isCancelled, self != nil else { return }
                    let log = SessionLog(archived: archived)
                    guard log.refresh(url: url, since: start, decoder: decoder) else { continue }
                    await self?.acceptHistory(log, url: url, since: start)
                }
                await self?.finishedHistory()
            }
        }
        if changed { updateTotals(start: start, calendar: calendar) }

        var active = 0, pending = 0
        var clients = Set<String>()
        for session in sessions.values {
            guard session.running, let time = session.latest,
                  (0..<900).contains(now.timeIntervalSince(time)) else { continue }
            if session.calls.isEmpty { active += 1 } else { pending += 1 }
            if let client = session.client { clients.insert(client) }
        }
        var output = MeterReading(days: Array(activity.suffix(7)), latest: latest, active: active,
                                  pending: pending, clients: clients.sorted())
        output.activityDays = activity
        output.leaders = leaders
        output.events = events
        let newest = logs.values.compactMap { $0.archived ? nil : $0.observed }.max {
            ($0.sessionStamp ?? .distantPast) < ($1.sessionStamp ?? .distantPast)
        }
        output.recentBudget = newest?.valid(at: now)
        return output
    }

    private func acceptHistory(_ log: sending SessionLog, url: URL, since start: Date) {
        guard !Task.isCancelled, start == firstDay, logs[url] == nil else { return }
        logs[url] = log
        historyChanged = true
    }

    private func finishedHistory() {
        guard !Task.isCancelled else { return }
        backfill = nil
    }

    private func updateTotals(start: Date, calendar: Calendar) {
        var result = [Int?](repeating: nil, count: Self.dayCount)
        var models = [String: Int]()
        var increments = [UsageEvent]()
        var unique = [String: [TokenSample: TokenObservation]]()
        var parents = [String: String]()
        for log in logs.values {
            log.usageChanged = false
            if log.samples.keys.contains(where: { $0.time < start }) {
                log.samples = log.samples.filter { $0.key.time >= start }
            }
            let key = log.id ?? ""
            if let parent = log.parent { parents[key] = parent }
            if unique[key] == nil { unique[key] = log.samples }
            else {
                unique[key]!.merge(log.samples) {
                    TokenObservation(amount: min($0.amount, $1.amount), model: $0.model == $1.model ? $0.model : nil)
                }
            }
        }
        let boundaries = (1...Self.dayCount).map { calendar.date(byAdding: .day, value: $0, to: start)! }
        for (key, samples) in unique {
            let inherited = parents[key].flatMap { unique[$0] }
            for (sample, observation) in samples {
                guard inherited?[sample] == nil,
                      let index = boundaries.firstIndex(where: { sample.time < $0 }) else { continue }
                result[index] = (result[index] ?? 0).addingTokens(observation.amount)
                guard index == Self.dayCount - 1, observation.amount > 0 else { continue }
                increments.append(UsageEvent(date: sample.time, model: observation.model ?? "",
                                             tokens: observation.amount))
                if let model = observation.model {
                    models[model] = (models[model] ?? 0).addingTokens(observation.amount)
                }
            }
        }
        activity = result
        leaders = models
        events = increments.sorted { ($0.date, $0.model, $0.tokens) < ($1.date, $1.model, $1.tokens) }
    }

    // Poll existing recent files and the likely creation directories. A periodic
    // full inventory also catches sessions resumed in old folders and other layouts.
    private func discover(walk: Bool, now: Date) -> [(URL, FileStamp, Bool)] {
        let fm = FileManager.default
        // Preserve the source root explicitly. Foundation can return children
        // with a different /private prefix from their parent URL.
        var urls: [URL: Bool] = [:]
        var roots: Set<URL> = [directory]
        if let archive { roots.insert(archive) }
        if walk {
            for root in roots {
                guard let tree = fm.enumerator(at: root, includingPropertiesForKeys: [],
                                               options: [.skipsHiddenFiles, .skipsPackageDescendants])
                else { continue }
                for case let url as URL in tree where url.pathExtension == "jsonl" {
                    urls[url] = root == archive
                }
            }
        } else {
            urls = logs.mapValues(\.archived)
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = .gmt
            var folders = roots
            for calendar in [utc, Calendar.current] {
                let c = calendar.dateComponents([.year, .month, .day], from: now)
                folders.insert(directory.appendingPathComponent(
                    String(format: "%04d/%02d/%02d", c.year!, c.month!, c.day!), isDirectory: true))
            }
            for folder in folders {
                let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [],
                                                          options: .skipsHiddenFiles)
                for url in entries ?? [] where url.pathExtension == "jsonl" {
                    urls[url] = folder == archive
                }
            }
        }
        return urls.compactMap { url, archived in
            var info = stat()
            guard lstat(url.path, &info) == 0, let stamp = FileStamp(info) else { return nil }
            return (url, stamp, archived)
        }.sorted { $0.1.modified > $1.1.modified }
    }
}

private struct FileStamp: Equatable {
    let inode: ino_t
    let size: off_t
    let seconds: Int
    let nanos: Int
    var modified: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1e9) }

    init?(_ info: stat) {
        guard info.st_mode & S_IFMT == S_IFREG else { return nil }
        inode = info.st_ino
        size = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanos = info.st_mtimespec.tv_nsec
    }
}

private struct TokenSample: Hashable {
    let time: Date
    let total: Int?
    let last: Int?
}

private struct TokenObservation {
    let amount: Int
    let model: String?
}

private extension Int {
    func addingTokens(_ more: Int) -> Int {
        self > Int.max - more ? Int.max : self + more
    }
}

// Decode only the fields used below. In particular no message text, tool
// arguments, output, paths, or prompts are kept by the meter.
private struct SessionEvent: Decodable {
    let type: String
    let timestamp: String
    let payload: Payload

    struct Payload: Decodable {
        let type, id, session_id, parent_thread_id, forked_from_id, forked_from_session_id: String?
        let timestamp, thread_id, call_id, role, phase, originator: String?
        let source, model: Name?
        let turn_id: String?
        let info: Info?
        let rate_limits: LimitRecord?
    }
    struct LimitRecord: Decodable {
        let limit_id: String?
        let primary, secondary: Slice?
        struct Slice: Decodable {
            let used_percent: Double?
            let window_minutes: Int?
            let resets_at: Double?

            var parsed: Allowance? {
                guard let length = window_minutes, length > 0, let used = used_percent,
                      (0...100).contains(used), let expiry = resets_at else { return nil }
                return Allowance(minutes: length, percent: Int((100 - used).rounded()),
                                 renews: Date(timeIntervalSince1970: expiry))
            }
        }

    }
    struct Name: Decodable {
        let name: String?
        init(from decoder: Decoder) throws {
            name = try? decoder.singleValueContainer().decode(String.self)
        }

        var modelID: String? {
            guard let name, (1...128).contains(name.utf8.count),
                  name.first?.isLetter == true || name.first?.isNumber == true,
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.:/+".contains($0)) })
            else { return nil }
            return name
        }
    }
    struct Info: Decodable {
        let total_token_usage, last_token_usage: Usage?
    }
    struct Usage: Decodable { let total_tokens: Int? }

    static func date(_ string: String) -> Date? {
        try? Date.ISO8601FormatStyle(includingFractionalSeconds: string.contains(".")).parse(string)
    }
}

private final class SessionLog {
    let archived: Bool
    var stamp: FileStamp?
    private var offset: off_t = 0
    private var checkpoint: Int?
    private var skipping = false
    var id: String?
    var parent: String?
    var client: String?
    private var created: Date?
    private var previousTotal: Int?
    private var previousSample: TokenSample?
    private var turnID: String?
    private var turnModel: String?
    var samples = [TokenSample: TokenObservation]()
    var usageChanged = false
    var latest: Date?
    var running = false
    var calls = Set<String>()
    var observed: Budget?

    init(archived: Bool) {
        self.archived = archived
    }

    // A bounded suffix fingerprint detects truncation followed by regrowth
    // between polls. It stays in memory and contains no log text.
    private func fingerprint(_ fd: Int32, end: off_t) -> Int? {
        let count = Int(min(end, 256))
        var data = Data(count: count)
        let n = data.withUnsafeMutableBytes { pread(fd, $0.baseAddress, count, end - Int64(count)) }
        return n == count ? data.hashValue : nil
    }

    func refresh(url: URL, since start: Date, decoder: JSONDecoder) -> Bool {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, let new = FileStamp(info) else { return false }
        if let old = stamp, old.inode != new.inode || new.size <= old.size ||
            fingerprint(fd, end: old.size) != checkpoint {
            offset = 0
            skipping = false
            id = nil
            parent = nil
            client = nil
            created = nil
            previousTotal = nil
            previousSample = nil
            turnID = nil
            turnModel = nil
            usageChanged = true
            samples.removeAll()
            observed = nil
            latest = nil
            running = false
            calls.removeAll()
        }

        var buffer = [UInt8](repeating: 0, count: 128 * 1024)
        var line = Data()
        while offset < new.size {
            let count = min(buffer.count, Int(new.size - offset))
            let n = pread(fd, &buffer, count, offset)
            guard n > 0 else { return false }
            buffer.withUnsafeBufferPointer { bytes in
                var i = 0
                while i < n {
                    let p = bytes.baseAddress! + i
                    let newline = memchr(p, 10, n - i)
                    let length = newline.map { $0 - UnsafeMutableRawPointer(mutating: p) } ?? (n - i)
                    if line.count + length > 1024 * 1024 { skipping = true }
                    if !skipping { line.append(p, count: length) }
                    if newline != nil {
                        if !skipping { _ = consume(line, since: start, decoder: decoder) }
                        line.removeAll(keepingCapacity: true)
                        skipping = false
                    }
                    i += length + 1
                }
            }
            offset += off_t(n)
        }
        // A writer may be between two writes of one JSON object.
        if !skipping && !line.isEmpty && !consume(line, since: start, decoder: decoder) {
            offset -= off_t(line.count)
        }
        checkpoint = fingerprint(fd, end: new.size)
        stamp = new
        return checkpoint != nil
    }

    private func consume(_ data: Data, since start: Date, decoder: JSONDecoder) -> Bool {
        guard !data.isEmpty, let event = try? decoder.decode(SessionEvent.self, from: data) else { return false }
        let payload = event.payload
        if event.type == "session_meta" {
            guard id == nil else { return true }
            id = payload.id ?? payload.session_id
            parent = payload.forked_from_id ?? payload.forked_from_session_id ?? payload.parent_thread_id
            created = payload.timestamp.flatMap(SessionEvent.date) ?? SessionEvent.date(event.timestamp)
            for value in [payload.originator, payload.source?.name].compactMap({ $0 }) {
                let normalized = value.lowercased().filter { $0.isLetter || $0.isNumber }
                if normalized == "orca" || normalized == "orcadesktop" { client = "Orca" }
                if normalized == "t3code" { client = "T3 Code" }
            }
            return true
        }
        guard event.type == "event_msg" || event.type == "response_item" || event.type == "turn_context",
              let time = SessionEvent.date(event.timestamp) else { return true }
        let inherited = (parent != nil && created.map { time < $0 } == true)
            || (payload.thread_id != nil && id != nil && id != payload.thread_id)
        if event.type == "turn_context" {
            guard !inherited else { return true }
            turnID = payload.turn_id
            turnModel = payload.model?.modelID
            return true
        }
        guard let kind = payload.type else { return true }
        if kind == "token_count" {
            // A limit-only event updates the optional estimate, never recency or token usage.
            if !inherited, let limits = payload.rate_limits, limits.limit_id == "codex",
               time >= (observed?.sessionStamp ?? .distantPast) {
                let slices = [limits.primary?.parsed, limits.secondary?.parsed].compactMap { $0 }
                if !slices.isEmpty {
                    observed = Budget(source: "Codex", tier: nil, limits: slices, credits: nil,
                                      activity: nil, sessionStamp: time)
                }
            }
            let context = payload.turn_id == nil || payload.turn_id == turnID ? turnModel : nil
            let model = payload.model == nil ? context : payload.model?.modelID
            guard let info = payload.info, record(info, at: time, since: start, inherited: inherited,
                                                  model: model) else { return true }
        } else {
            guard !inherited else { return true }
            switch kind {
            case "turn_started", "task_started":
                if payload.turn_id == nil || payload.turn_id != turnID { turnModel = nil }
                turnID = payload.turn_id
                running = true
                calls.removeAll()
            case "user_message", "agent_message", "agent_reasoning", "reasoning":
                running = true
            case "function_call", "custom_tool_call", "tool_call":
                running = true
                calls.insert(payload.call_id ?? payload.id ?? "")
            case "function_call_output", "custom_tool_call_output", "tool_result":
                calls.remove(payload.call_id ?? payload.id ?? "")
            case "turn_complete", "turn_completed", "task_complete", "turn_aborted", "task_aborted", "error":
                running = false
                calls.removeAll()
            case "message" where payload.role == "assistant" && payload.phase == "final_answer":
                running = false
                calls.removeAll()
            default: return true
            }
        }
        latest = max(latest ?? time, time)
        return true
    }

    private func record(_ info: SessionEvent.Info, at time: Date, since start: Date, inherited: Bool,
                        model: String?) -> Bool {
        let total = info.total_token_usage?.total_tokens
        let last = info.last_token_usage?.total_tokens
        guard (total != nil || last != nil), (total ?? 0) >= 0, (last ?? 0) >= 0 else { return false }
        let sample = TokenSample(time: time, total: total, last: last)
        guard sample != previousSample, samples[sample] == nil else { return false }
        previousSample = sample
        let amount: Int
        if let total {
            let before = previousTotal
            previousTotal = total
            if let before, total >= before {
                guard total != before || total == 0 else { return false }
                amount = total - before
            } else {
                // A fork, reset or truncated log can begin mid-counter.
                amount = last ?? total
            }
        } else {
            amount = last!
            previousTotal = (previousTotal ?? 0).addingTokens(amount)
        }
        guard !inherited else { return false }
        if time >= start {
            samples[sample] = TokenObservation(amount: amount, model: model)
            usageChanged = true
        }
        return true
    }
}
