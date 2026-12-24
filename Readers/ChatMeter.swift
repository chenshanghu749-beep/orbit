import Darwin
import Foundation

/// Local Claude Code and Gemini CLI transcripts. Only message metadata is
/// decoded. A running process, a directory, or a file timestamp is not a turn.
actor ChatMeter {
    private let claude: URL
    private let gemini: URL
    private var logs: [URL: ChatLog] = [:]
    private let decoder = JSONDecoder()

    init(claude: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/projects"),
         gemini: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".gemini/tmp")) {
        self.claude = claude
        self.gemini = gemini
    }

    func measure(at now: Date) -> [String: AgentReading] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let indices = Dictionary(uniqueKeysWithValues: (0..<112).map {
            (calendar.date(byAdding: .day, value: $0 - 111, to: today)!, $0)
        })
        var next: [URL: ChatLog] = [:]
        var result: [String: AgentReading] = [:]
        for client in ["claude", "gemini"] {
            var sessions: [Int: ChatLog] = [:]
            var unique: [Int: UsageEvent] = [:]
            for file in files(for: client) {
                var info = stat()
                guard lstat(file.path, &info) == 0, let stamp = ChatStamp(info) else { continue }
                let log = logs[file] ?? ChatLog(file: file, claude: client == "claude")
                if stamp != log.stamp {
                    guard log.refresh(decoder: decoder) else { continue }
                }
                next[file] = log
                guard let time = log.latest else { continue }
                if time <= now, sessions[log.session]?.latest.map({ $0 > time }) != true {
                    sessions[log.session] = log
                }
                for (id, sample) in log.samples where sample.date <= now {
                    if let old = unique[id], old.date > sample.date ||
                        (old.date == sample.date && old.tokens >= sample.tokens) { continue }
                    unique[id] = sample
                }
            }
            guard !sessions.isEmpty || !unique.isEmpty else { continue }
            var reading = AgentReading()
            reading.usage.days = Array(repeating: nil, count: 112)
            for log in sessions.values {
                guard let date = log.latest else { continue }
                reading.signal.latest = max(reading.signal.latest ?? date, date)
                // These clients do not always log a cancellation or a crash.
                guard (0..<120).contains(now.timeIntervalSince(date)) else { continue }
                switch log.state {
                case .active: reading.signal.active += 1
                case .pending: reading.signal.pending += 1
                case .idle: break
                }
            }
            for sample in unique.values {
                reading.signal.latest = max(reading.signal.latest ?? sample.date, sample.date)
                guard let index = indices[calendar.startOfDay(for: sample.date)] else { continue }
                let old = reading.usage.days[index] ?? 0
                guard sample.tokens <= Int.max - old else { continue }
                reading.usage.days[index] = old + sample.tokens
                guard index == 111, sample.tokens > 0 else { continue }
                reading.usage.events.append(sample)
                if !sample.model.isEmpty { reading.usage.leaders[sample.model, default: 0] += sample.tokens }
            }
            reading.usage.events.sort {
                if $0.date != $1.date { return $0.date < $1.date }
                if $0.model != $1.model { return $0.model < $1.model }
                return $0.tokens < $1.tokens
            }
            reading.usage.latest = reading.signal.latest
            result[client] = reading
        }
        logs = next
        return result
    }

    private func children(_ directory: URL) -> [URL] {
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return [] }
        return (try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [], options: [.skipsHiddenFiles])) ?? []
    }

    private func files(for client: String) -> [URL] {
        var files: [URL] = []
        if client == "claude" {
            for project in children(claude) {
                for item in children(project) {
                    if item.pathExtension == "jsonl" {
                        files.append(item)
                    } else if UUID(uuidString: item.lastPathComponent) != nil,
                              (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false {
                        files += children(item.appending(path: "subagents")).filter {
                            $0.lastPathComponent.hasPrefix("agent-") && $0.pathExtension == "jsonl"
                        }
                    }
                }
            }
        } else {
            for project in children(gemini) {
                guard (try? project.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else { continue }
                files += children(project.appending(path: "chats")).filter {
                    $0.lastPathComponent.hasPrefix("session-") && ["jsonl", "json"].contains($0.pathExtension)
                }
            }
        }
        return files.sorted { $0.path < $1.path }
    }
}

private struct ChatStamp: Equatable {
    let inode: ino_t
    let size: off_t
    let seconds: Int
    let nanos: Int

    init?(_ info: stat) {
        guard info.st_mode & S_IFMT == S_IFREG else { return nil }
        inode = info.st_ino
        size = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanos = info.st_mtimespec.tv_nsec
    }
}

private struct ChatRecord: Decodable {
    let type, subtype, timestamp, sessionId, agentId, uuid, id, requestId, model: String?
    let isMeta, isApiErrorMessage: Bool?
    let message: Message?
    let tokens: GeminiTokens?
    let toolCalls: [Tool]?

    struct Tool: Decodable { let status: String? }
    struct GeminiTokens: Decodable { let total: Int? }
    struct Message: Decodable {
        let model, id, stop_reason: String?
        let usage: ClaudeTokens?
        let content: Blocks?
    }
    // Claude content may be plain text or an array. Decode only call lifecycle fields.
    struct Blocks: Decodable {
        struct Block: Decodable {
            let type, id, tool_use_id: String?
        }
        let items: [Block]
        init(from decoder: Decoder) throws {
            items = (try? [Block](from: decoder)) ?? []
        }
    }
    struct ClaudeTokens: Decodable {
        let input_tokens, output_tokens, cache_creation_input_tokens, cache_read_input_tokens: Int?
        var total: Int? {
            let parts = [input_tokens, output_tokens, cache_creation_input_tokens, cache_read_input_tokens]
                .compactMap { $0 }
            guard !parts.isEmpty, parts.allSatisfy({ (0..<(Int.max / 4096)).contains($0) }) else { return nil }
            return parts.reduce(0, +)
        }
    }
    struct Conversation: Decodable {
        let sessionId: String?
        let messages: [ChatRecord]
    }
}

private final class ChatLog {
    enum State { case idle, active, pending }
    let file: URL
    let claude: Bool
    var session: Int
    var stamp: ChatStamp?
    var samples: [Int: UsageEvent] = [:]
    var latest: Date?
    var state = State.idle
    private var calls: Set<Int> = []
    private var offset: off_t = 0
    private var checkpoint: Int?
    private var skipping = false

    init(file: URL, claude: Bool) {
        self.file = file
        self.claude = claude
        self.session = file.path.hashValue
    }

    private func fingerprint(_ fd: Int32, end: off_t) -> Int? {
        let count = Int(min(end, 256))
        var data = Data(count: count)
        let read = data.withUnsafeMutableBytes { pread(fd, $0.baseAddress, count, end - Int64(count)) }
        return read == count ? data.hashValue : nil
    }

    func refresh(decoder: JSONDecoder) -> Bool {
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, let current = ChatStamp(info) else { return false }
        let whole = file.pathExtension == "json"
        if let stamp, whole || stamp.inode != current.inode || current.size <= stamp.size ||
            fingerprint(fd, end: stamp.size) != checkpoint {
            session = file.path.hashValue
            samples.removeAll()
            latest = nil
            state = .idle
            calls.removeAll()
            offset = 0
            skipping = false
        }
        if whole {
            guard !claude, current.size <= 32 * 1024 * 1024 else { return false }
            var data = Data(count: Int(current.size))
            let count = data.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, 0) }
            guard count == current.size,
                  let history = try? decoder.decode(ChatRecord.Conversation.self, from: data) else { return false }
            if let id = history.sessionId { session = id.hashValue }
            for row in history.messages { apply(row) }
        } else {
            // Incremental JSONL; retain no message bytes between samples. Retry an
            // unfinished final line from the same byte offset after the next append.
            var buffer = [UInt8](repeating: 0, count: 128 * 1024)
            var line = Data()
            while offset < current.size {
                let count = pread(fd, &buffer, min(buffer.count, Int(current.size - offset)), offset)
                guard count > 0 else { return false }
                buffer.withUnsafeBufferPointer { bytes in
                    var index = 0
                    while index < count {
                        let start = bytes.baseAddress! + index
                        let end = memchr(start, 10, count - index)
                        let n = end.map { $0 - UnsafeMutableRawPointer(mutating: start) } ?? (count - index)
                        if line.count + n > 4 * 1024 * 1024 { skipping = true }
                        if !skipping { line.append(start, count: n) }
                        if end != nil {
                            if !skipping, let row = try? decoder.decode(ChatRecord.self, from: line) { apply(row) }
                            line.removeAll(keepingCapacity: true)
                            skipping = false
                        }
                        index += n + 1
                    }
                }
                offset += off_t(count)
            }
            if !skipping && !line.isEmpty {
                if let row = try? decoder.decode(ChatRecord.self, from: line) { apply(row) }
                else { offset -= off_t(line.count) }
            }
        }
        stamp = current
        checkpoint = fingerprint(fd, end: current.size)
        return checkpoint != nil
    }

    private func apply(_ row: ChatRecord) {
        if let id = row.agentId { session = id.hashValue }
        else if let id = row.sessionId, file.deletingLastPathComponent().lastPathComponent != "subagents" {
            session = id.hashValue
        }
        guard let stamp = row.timestamp,
              let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: stamp.contains(".")).parse(stamp)
        else { return }
        let fresh = date >= (latest ?? .distantPast)
        if claude {
            switch row.type {
            case "user" where row.isMeta != true:
                guard fresh else { return }
                let results = row.message?.content?.items.filter { $0.type == "tool_result" } ?? []
                if results.isEmpty { calls.removeAll() }
                for result in results {
                    if let id = result.tool_use_id { calls.remove(id.hashValue) }
                }
                state = calls.isEmpty ? .active : .pending
            case "assistant":
                if row.isApiErrorMessage != true, let amount = row.message?.usage?.total {
                    record(amount, at: date, model: row.message?.model, id: row.message?.id ?? row.requestId ?? row.uuid)
                }
                guard fresh else { return }
                for block in row.message?.content?.items ?? [] where block.type == "tool_use" {
                    if let id = block.id { calls.insert(id.hashValue) }
                }
                if row.isApiErrorMessage == true ||
                    (row.message?.stop_reason != nil && row.message?.stop_reason != "tool_use") {
                    state = .idle
                    calls.removeAll()
                } else if row.message?.stop_reason == "tool_use" || !calls.isEmpty {
                    state = .pending
                } else {
                    state = .active
                }
            case "system" where ["turn_duration", "api_error", "stop_hook_summary"].contains(row.subtype ?? ""):
                guard fresh else { return }
                calls.removeAll()
                state = .idle
            default: return
            }
        } else {
            switch row.type {
            case "user":
                guard fresh else { return }
                state = .active
            case "gemini":
                if let total = row.tokens?.total, (0..<(Int.max / 4096)).contains(total) {
                    record(total, at: date, model: row.model, id: row.id)
                }
                guard fresh else { return }
                let statuses = row.toolCalls?.compactMap(\.status) ?? []
                if statuses.contains(where: { ["awaiting_approval", "scheduled", "validating", "executing"].contains($0) }) {
                    state = .pending
                } else if !statuses.isEmpty && statuses.allSatisfy({ $0 == "success" }) {
                    state = .active
                } else { state = .idle }
            case "error", "cancelled":
                guard fresh else { return }
                state = .idle
            default: return
            }
        }
        latest = date
    }

    private func record(_ amount: Int, at date: Date, model: String?, id: String?) {
        // Both CLIs can append revised versions of the same message.
        let key = id?.hashValue ?? "\(session)-\(date.timeIntervalSince1970)-\(amount)".hashValue
        guard samples[key].map({ $0.date <= date }) ?? true else { return }
        var name = ""
        if let model, (1...128).contains(model.utf8.count),
           model.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.:/+".contains($0)) }) {
            name = model
        }
        samples[key] = UsageEvent(date: date, model: name, tokens: amount)
    }
}
