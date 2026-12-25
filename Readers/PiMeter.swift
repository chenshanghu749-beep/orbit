import Foundation
import Darwin

/// Pi and Oh My Pi share the session JSONL format. OMP also records
/// independent background model calls in top-level model_usage entries.
actor PiMeter {
    private let home: URL
    private var cache: [URL: Log] = [:]
    private let decoder = JSONDecoder()
    private var totals = [String: (day: Date, zone: TimeZone, fileCount: Int, usage: UsageSlice)]()

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    func measure(at now: Date) -> [String: AgentReading] {
        var output = [String: AgentReading]()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var updated = [URL: Log]()
        for agent in ["pi", "omp"] {
            let root = home.appending(path: ".\(agent)/agent/sessions")
            var reading = AgentReading()
            var logs = [Log]()
            var changed = false
            var superseded = Set<Int>()
            var live = [Int: Head]()
            for file in files(in: root) {
                guard let stamp = Stamp(file) else { continue }
                let log: Log
                if let old = cache[file], old.stamp == stamp, old.readAt <= now, now < old.recheck {
                    log = old
                } else {
                    guard let parsed = parse(file, stamp: stamp, now: now) else { continue }
                    log = parsed
                    changed = true
                }
                updated[file] = log
                logs.append(log)
                if let head = log.head {
                    reading.signal.latest = max(reading.signal.latest ?? head.date, head.date)
                    if now.timeIntervalSince(head.date) < 900 {
                        superseded.formUnion(log.prior)
                        // Prefer the longer prefix when a copied session ends
                        // in the same millisecond as its latest tool result.
                        if let old = live[log.session] {
                            if head.date > old.date || (head.date == old.date && log.prior.contains(old.entry)) {
                                live[log.session] = head
                            }
                        } else { live[log.session] = head }
                    }
                }
            }
            // Every reused log belongs to this agent's previous inventory. A
            // shorter inventory detects removals, and new or rechecked logs
            // invalidate the totals even if the number of files is unchanged.
            if !changed, let old = totals[agent], old.fileCount == logs.count,
               old.day == today, old.zone == calendar.timeZone {
                reading.usage = old.usage
            } else {
                reading.usage = usage(in: logs, today: today, calendar: calendar)
                totals[agent] = (today, calendar.timeZone, logs.count, reading.usage)
            }
            // A fork may still contain the prefix of a session that continued
            // elsewhere. Never light a second lamp for a copied/stale head.
            var heads = Set<Int>()
            for head in live.values where head.running && !superseded.contains(head.entry) {
                guard heads.insert(head.entry).inserted else { continue }
                if head.pending { reading.signal.pending += 1 } else { reading.signal.active += 1 }
            }
            if reading.signal.latest != nil || reading.usage.latest != nil {
                output[agent] = reading
            }
        }
        cache = updated
        return output
    }

    private func usage(in logs: [Log], today: Date, calendar: Calendar) -> UsageSlice {
        var usage = UsageSlice(days: Array(repeating: nil, count: 112))
        guard !logs.isEmpty else { return usage }
        var seen = Set<Int>(), responses = Set<Int>()
        let days = Dictionary(uniqueKeysWithValues: (0..<112).map {
            (calendar.date(byAdding: .day, value: $0 - 111, to: today)!, $0)
        })
        for log in logs {
            for sample in log.samples {
                let event = sample.event
                guard seen.insert(sample.entry).inserted else { continue }
                if let id = sample.response, !responses.insert(id).inserted { continue }
                usage.latest = max(usage.latest ?? event.date, event.date)
                guard let day = days[calendar.startOfDay(for: event.date)] else { continue }
                let amount = usage.days[day] ?? 0
                guard event.tokens <= Int.max / 4096 - amount else { continue }
                usage.days[day] = amount + event.tokens
                guard day == 111, event.tokens > 0 else { continue }
                if !event.model.isEmpty { usage.leaders[event.model, default: 0] += event.tokens }
                usage.events.append(event)
            }
        }
        usage.events.sort { $0.date < $1.date }
        return usage
    }

    private struct Head {
        let entry: Int
        let date: Date
        let running: Bool
        let pending: Bool
    }

    private struct Sample {
        let entry: Int
        let response: Int?
        let event: UsageEvent
    }

    private struct Stamp: Equatable {
        let inode: ino_t
        let size: off_t
        let seconds, nanos: Int

        init?(_ file: URL) {
            var stat = stat()
            guard lstat(file.path, &stat) == 0, stat.st_mode & S_IFMT == S_IFREG else { return nil }
            inode = stat.st_ino
            size = stat.st_size
            seconds = stat.st_mtimespec.tv_sec
            nanos = stat.st_mtimespec.tv_nsec
        }
    }

    private struct Log {
        let stamp: Stamp
        let readAt: Date
        var session: Int
        var samples = [Sample]()
        var head: Head?
        var prior = Set<Int>()
        var recheck = Date.distantFuture
    }

    // Limit discovery to session files, never OMP's nested tool transcripts,
    // patches, attachments or symlinked trees.
    private func files(in root: URL) -> [URL] {
        func children(_ dir: URL) -> [URL] {
            var stat = stat()
            guard lstat(dir.path, &stat) == 0, stat.st_mode & S_IFMT == S_IFDIR else { return [] }
            return (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [],
                         options: [.skipsHiddenFiles])) ?? []
        }
        var result = [URL]()
        for item in children(root) {
            if item.pathExtension == "jsonl" { result.append(item) }
            else { result += children(item).filter { $0.pathExtension == "jsonl" } }
        }
        return result.sorted { $0.path < $1.path }
    }

    // Ignore all message bodies, thinking, arguments, tool outputs, paths and
    // titles. For tool calls decode just the block type and correlation ID.
    private struct Entry: Decodable {
        let type, timestamp: String
        let id, model, modelId: String?
        let usage: Tokens?
        let message: Message?
        struct Message: Decodable {
            let role: String
            let model, responseId, stopReason, toolCallId: String?
            let usage: Tokens?
            let content: Blocks?
        }
        struct Blocks: Decodable {
            struct Block: Decodable { let type, id: String? }
            let calls: [Int]
            init(from decoder: Decoder) throws {
                let blocks = try? decoder.singleValueContainer().decode([Block].self)
                calls = blocks?.compactMap { $0.type == "toolCall" ? $0.id?.hashValue : nil } ?? []
            }
        }
        struct Tokens: Decodable {
            let totalTokens, input, output, cacheRead, cacheWrite: Int?
            var amount: Int? {
                // Reasoning is already included in output. Do not add cost,
                // contextTokens, or cache counters to an existing total.
                let fields = totalTokens.map { [$0] } ?? [input, output, cacheRead, cacheWrite].compactMap { $0 }
                guard !fields.isEmpty else { return nil }
                var sum = 0
                for value in fields {
                    guard value >= 0, value <= Int.max / 4096 - sum else { return nil }
                    sum += value
                }
                return sum
            }
        }
    }

    private func parse(_ file: URL, stamp: Stamp, now: Date) -> Log? {
        let fd = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var log = Log(stamp: stamp, readAt: now, session: file.hashValue)
        var model: String?
        var calls = Set<Int>()
        func consume(_ data: Data) {
            guard let e = try? decoder.decode(Entry.self, from: data),
                  let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: e.timestamp.contains("."))
                    .parse(e.timestamp) else { return }
            if date > now { log.recheck = min(date, log.recheck); return }
            if e.type == "session" { log.session = e.id?.hashValue ?? log.session; return }
            if e.type == "model_change" { model = e.modelId ?? e.model; return }
            let message = e.message
            let isMessage = e.type == "message"
            guard isMessage || e.type == "model_usage" || e.type == "compaction" else { return }
            let name = (isMessage ? message?.model : e.model) ?? model ?? ""
            var key = Hasher()
            key.combine(date)
            key.combine(e.type)
            if let id = e.id, !id.isEmpty { key.combine(id) }
            else {
                key.combine(log.session)
                key.combine(message?.role)
                key.combine(message?.toolCallId)
                key.combine(message?.responseId)
                key.combine(name)
            }
            let identity = key.finalize()
            if isMessage {
                guard let message else { return }
                var running = true, pending = false
                switch message.role {
                case "user": calls.removeAll()
                case "assistant":
                    calls = Set(message.content?.calls ?? [])
                    let terminal = ["error", "aborted", "length"].contains(message.stopReason)
                    pending = !terminal && (message.stopReason == "toolUse" || !calls.isEmpty)
                    running = pending
                    if !pending { calls.removeAll() }
                case "toolResult":
                    if let id = message.toolCallId { calls.remove(id.hashValue) }
                    pending = !calls.isEmpty
                default: return
                }
                if let previous = log.head, previous.entry != identity { log.prior.insert(previous.entry) }
                log.head = Head(entry: identity, date: date, running: running, pending: pending)
                guard message.role == "assistant" else { return }
            }
            guard let amount = (isMessage ? message?.usage : e.usage)?.amount else { return }
            let valid = name.utf8.count <= 128 && name.allSatisfy {
                $0.isASCII && ($0.isLetter || $0.isNumber || "-_.:/+".contains($0))
            }
            let event = UsageEvent(date: date, model: valid ? name : "", tokens: amount)
            let response = message?.responseId.flatMap { $0.isEmpty ? nil : $0.hashValue }
            log.samples.append(Sample(entry: identity, response: response, event: event))
        }

        // Keep at most one bounded JSON record in memory while scanning a
        // changed file. A partial final record is retried on its next write.
        var buffer = [UInt8](repeating: 0, count: 128 * 1024)
        var line = Data(), remaining = stamp.size
        var skip = false
        while remaining > 0 {
            let n = read(fd, &buffer, min(buffer.count, Int(remaining)))
            guard n > 0 else { return nil }
            remaining -= off_t(n)
            buffer.withUnsafeBufferPointer { bytes in
                var i = 0
                while i < n {
                    let start = bytes.baseAddress! + i
                    let newline = memchr(start, 10, n - i)
                    let count = newline.map { $0 - UnsafeMutableRawPointer(mutating: start) } ?? (n - i)
                    if line.count + count > 8 * 1024 * 1024 { skip = true }
                    if !skip { line.append(start, count: count) }
                    if newline != nil {
                        if !skip { consume(line) }
                        skip = false
                        line.removeAll(keepingCapacity: true)
                    }
                    i += count + 1
                }
            }
        }
        if !skip && !line.isEmpty { consume(line) }
        return log
    }
}
