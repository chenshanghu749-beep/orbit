import Foundation
import Darwin
import SQLite3

/// Read only local execution signals. Idle IDEs, interactive shells and MCP
/// servers do not count. No estimates are made from transcript length.
actor ToolActivity {
    private let home: URL
    private let processes: @Sendable () -> [String: Int]
    private let calendarDays = 112

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         processes: @escaping @Sendable () -> [String: Int] = ToolActivity.runningCommands) {
        self.home = home
        self.processes = processes
    }

    private struct Activity {
        let time: Date
        let open: Bool
        var pending = false
        var stopOnly = false
        var stoppedAt: Date? = nil
    }

    private struct Stamp: Equatable {
        let modified: Date
        let bytes: Int
    }
    private struct Cached {
        let stamp: Stamp
        let activity: Activity?
    }
    private var cache = [URL: Cached]()

    func measure(at now: Date) -> [String: AgentReading] {
        var output = [String: AgentReading]()
        var current = [URL: Cached]()
        let running = processes()
        let kiro = home.appending(path: "Library/Application Support/Kiro/User/globalStorage/kiro.kiroagent")
        let usage = kiroUsage(in: kiro.appending(path: "dev_data/devdata.sqlite"), now: now)
        let sources = [
            ("grok", home.appending(path: ".grok/sessions"), ["*", "*", "events.jsonl"]),
            ("cursor", home.appending(path: ".cursor/projects"), ["*", "agent-transcripts", "*", "*.jsonl"]),
            ("copilot", home.appending(path: ".copilot/session-state"), ["*", "events.jsonl"]),
            ("kiro", kiro, ["*", "*.chat"])
        ]
        func read(_ key: String, _ url: URL) -> Activity? {
            guard let stamp = Self.stamp(url), stamp.bytes > 0 else { return nil }
            let item: Cached
            if let previous = cache[url], previous.stamp == stamp {
                item = previous
            } else {
                item = Cached(stamp: stamp, activity: Self.activity(key, url: url, stamp: stamp))
            }
            current[url] = item
            return item.activity
        }
        for (key, root, pattern) in sources {
            var reading = AgentReading()
            reading.usage = key == "kiro" ? usage : UsageSlice(days: Array(repeating: nil, count: calendarDays))
            reading.signal.latest = reading.usage.latest
            for url in files(under: root, matching: pattern) {
                var observed = read(key, url)
                if key == "grok" {
                    // Both journals describe the same turn. A retry or a terminal
                    // notification can appear only in the secondary journal.
                    let updates = url.deletingLastPathComponent().appending(path: "updates.jsonl")
                    observed = Self.mergedGrok(observed, read(key, updates))
                }
                guard let event = observed, event.time <= now else { continue }
                reading.signal.latest = max(reading.signal.latest ?? event.time, event.time)
                // A crash may leave an unmatched start. Cursor transcripts have
                // only file time and roles, so accept a shorter user-turn window.
                let age = now.timeIntervalSince(event.time)
                if event.pending && age < 900 {
                    reading.signal.pending += 1
                } else if event.open && age < (key == "cursor" ? 45 : 120) {
                    reading.signal.active += 1
                }
            }
            if let count = running[key], count > 0 {
                // A single run can also produce a transcript. Do not add twice.
                let executing = max(0, count - reading.signal.pending)
                reading.signal.active = max(reading.signal.active, executing)
                if executing > 0 { reading.signal.latest = now }
            }
            if reading.signal.latest != nil { output[key] = reading }
        }
        cache = current
        return output
    }

    private func files(under root: URL, matching pattern: [String]) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        var paths = [root]
        for component in pattern {
            paths = paths.flatMap { folder -> [URL] in
                guard let info = try? folder.resourceValues(forKeys: keys), info.isDirectory == true,
                      info.isSymbolicLink == false else { return [] }
                if !component.hasPrefix("*") { return [folder.appending(path: component)] }
                let suffix = component.dropFirst()
                let children = (try? FileManager.default.contentsOfDirectory(at: folder,
                    includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
                return children.filter { suffix.isEmpty || $0.lastPathComponent.hasSuffix(suffix) }
            }
        }
        return paths
    }

    private static func stamp(_ url: URL) -> Stamp? {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                          .contentModificationDateKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false,
              let modified = info.contentModificationDate, let bytes = info.fileSize else { return nil }
        return Stamp(modified: modified, bytes: bytes)
    }

    private struct KiroRun: Decodable {
        struct Timing: Decodable { let startTime: Double; let endTime: Double? }
        let metadata: Timing
    }

    private struct Event: Decodable {
        let type: String?
        let role: String?
        let ts: String?
        let timestamp: String?
    }

    private struct GrokEvent: Decodable {
        let ts: String
        let type: String
        let phase: String?
    }

    private struct GrokUpdate: Decodable {
        struct Params: Decodable {
            struct Meta: Decodable { let agentTimestampMs: Double? }
            struct Update: Decodable {
                let sessionUpdate: String?
                let event_name: String?
                let status: String?
            }
            let update: Update?
            let _meta: Meta?
        }
        let timestamp: Double?
        let timestamp_us: Double?
        let method: String?
        let params: Params?

        var time: Date? {
            guard let value = timestamp_us.map({ $0 / 1_000_000 }) ??
                    params?._meta?.agentTimestampMs.map({ $0 / 1_000 }) ?? timestamp,
                  value > 0 else { return nil }
            return Date(timeIntervalSince1970: value)
        }
    }

    private static func mergedGrok(_ event: Activity?, _ update: Activity?) -> Activity? {
        guard let update else { return event }
        guard let event else { return update.stopOnly ? nil : update }
        if let stopped = update.stoppedAt, event.time <= stopped {
            return Activity(time: max(event.time, update.time), open: false)
        }
        if event.time > update.time || (event.time == update.time && !event.open && !event.pending) {
            return event
        }
        if update.stopOnly { return Activity(time: event.time, open: false) }
        if event.time == update.time && event.pending && update.open { return event }
        return update
    }

    private static func grokActivity(_ data: Data, updates: Bool) -> Activity? {
        let decoder = JSONDecoder()
        var stopped: Date?
        for line in data.split(separator: 10).reversed() {
            let type: String
            let time: Date
            if updates {
                guard let entry = try? decoder.decode(GrokUpdate.self, from: line),
                      let date = entry.time else { continue }
                time = date
                let item = entry.params?.update
                switch item?.sessionUpdate {
                case "hook_execution": type = item?.event_name ?? ""
                case "tool_call", "tool_call_update": type = item?.status ?? ""
                default: type = item?.sessionUpdate ?? entry.method ?? ""
                }
            } else {
                guard let entry = try? decoder.decode(GrokEvent.self, from: line),
                      let date = (try? Date(entry.ts, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                              ?? (try? Date(entry.ts, strategy: .iso8601)) else { continue }
                type = entry.type == "phase_changed" ? entry.phase ?? "" : entry.type
                time = date
            }
            // These are metadata-only transitions. A model wait is not an
            // approval request, and a session start/stop can occur during setup.
            switch type {
            case "turn_ended", "turn_completed", "turn_failed", "turn_cancelled", "turn_aborted":
                return Activity(time: time, open: false, stoppedAt: stopped)
            case "session_end", "stop", "stop_cancelled":
                if stopped == nil { stopped = time }
            case "waiting_for_approval", "awaiting_approval", "approval_requested",
                 "waiting_for_permission", "permission_requested", "session/request_permission",
                 "waiting_for_user", "waiting_for_user_input", "awaiting_user_input", "input_requested":
                return Activity(time: time, open: false, pending: stopped == nil, stoppedAt: stopped)
            case "turn_started", "loop_started", "waiting_for_model", "executing_tools",
                 "retry_state", "user_prompt_submit", "permission_resolved", "approval_resolved",
                 "agent_message_chunk", "agent_thought_chunk", "in_progress":
                return Activity(time: time, open: stopped == nil, stoppedAt: stopped)
            default: continue
            }
        }
        return stopped.map { Activity(time: $0, open: false, stopOnly: true) }
    }

    private static func activity(_ key: String, url: URL, stamp: Stamp) -> Activity? {
        let decoder = JSONDecoder()
        if key == "kiro" {
            guard stamp.bytes <= 8 * 1024 * 1024, let data = try? Data(contentsOf: url),
                  let run = try? decoder.decode(KiroRun.self, from: data).metadata,
                  run.startTime > 0 else { return nil }
            let end = run.endTime ?? 0
            let time = Date(timeIntervalSince1970: max(run.startTime, end) / 1000)
            return Activity(time: time, open: end == 0)
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let limit = 256 * 1024
        do {
            try handle.seek(toOffset: UInt64(max(0, stamp.bytes - limit)))
            guard let data = try handle.read(upToCount: limit) else { return nil }
            if key == "grok" { return grokActivity(data, updates: url.lastPathComponent == "updates.jsonl") }
            var closed = false
            for line in data.split(separator: 10).reversed() {
                guard let event = try? decoder.decode(Event.self, from: line) else { continue }
                if key == "cursor" {
                    guard event.type == "turn_ended" || event.role == "user" || event.role == "assistant"
                    else { continue }
                    return Activity(time: stamp.modified, open: event.role == "user" && event.type != "turn_ended")
                }
                guard let stamp = event.ts ?? event.timestamp,
                      let time = (try? Date(stamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                              ?? (try? Date(stamp, strategy: .iso8601)) else { continue }
                switch (key, event.type) {
                case ("copilot", "assistant.turn_start"):
                    return Activity(time: time, open: !closed)
                case ("copilot", "assistant.turn_end"):
                    return Activity(time: time, open: false)
                case ("copilot", "session.shutdown"), ("copilot", "abort"),
                     ("copilot", "session.error"), ("copilot", "session.idle"):
                    // Shutdown by itself is not evidence of an assistant turn.
                    closed = true
                default: continue
                }
            }
        } catch { return nil }
        return nil
    }

    /// Kiro's timestamped table contains individual prompt and completion counts.
    /// The JSONL mirror has no timestamps and would double-count these rows.
    private func kiroUsage(in file: URL, now: Date) -> UsageSlice {
        var usage = UsageSlice(days: Array(repeating: nil, count: calendarDays))
        guard Self.stamp(file) != nil else { return usage }
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(file.absoluteString + "?mode=ro&immutable=1", &handle, flags, nil) == SQLITE_OK
        else { return usage }
        let sql = """
        SELECT strftime('%s', timestamp), model, tokens_prompt, tokens_generated
        FROM tokens_generated ORDER BY timestamp, id
        """
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &query, nil) == SQLITE_OK else { return usage }
        defer { sqlite3_finalize(query) }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        while sqlite3_step(query) == SQLITE_ROW {
            guard sqlite3_column_type(query, 0) != SQLITE_NULL, sqlite3_column_type(query, 2) == SQLITE_INTEGER,
                  sqlite3_column_type(query, 3) == SQLITE_INTEGER else { continue }
            let time = Date(timeIntervalSince1970: sqlite3_column_double(query, 0))
            let prompt = Int(sqlite3_column_int64(query, 2))
            let generated = Int(sqlite3_column_int64(query, 3))
            guard time <= now, prompt >= 0, generated >= 0, prompt <= Int.max - generated else { continue }
            let tokens = prompt + generated
            usage.latest = max(usage.latest ?? time, time)
            guard let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: time), to: today).day,
                  (0..<calendarDays).contains(ago) else { continue }
            let index = calendarDays - ago - 1
            let previous = usage.days[index] ?? 0
            guard previous <= Int.max - tokens else { continue }
            usage.days[index] = previous + tokens
            guard ago == 0, tokens > 0, let raw = sqlite3_column_text(query, 1) else { continue }
            let model = String(cString: raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty && model.utf8.count <= 128 else { continue }
            usage.leaders[model, default: 0] += tokens
            usage.events.append(UsageEvent(date: time, model: model, tokens: tokens))
        }
        return usage
    }

    static func tool(_ executable: String) -> String? {
        let name = (executable as NSString).lastPathComponent
        switch name {
        case "grok", "grok-build", "grokbuild": return "grok"
        case "agent", "gork":
            if executable.contains("/.grok/bin/") { return "grok" }
            if executable.contains("/cursor-agent/") { return "cursor" }
            return nil
        case "cursor-agent": return "cursor"
        case "copilot", "copilot-cli": return "copilot"
        case "kiro-cli", "kiro-cli-chat": return "kiro"
        case "node" where executable.contains("/cursor-agent/"): return "cursor"
        default:
            for prefix in ["grok-", "grok-build-"] where name.hasPrefix(prefix) {
                if name.dropFirst(prefix.count).first?.isNumber == true { return "grok" }
            }
            return nil
        }
    }

    // grok agent {stdio,serve,leader,headless} can stay open indefinitely.
    // TUI and server activity therefore comes from turns, never mere presence.
    private static let grokCommands: Set<String> = [
        "agent", "clone", "completions", "dashboard", "doctor", "export", "help", "inspect", "leader",
        "login", "logout", "mcp", "memory", "models", "plugin", "sessions", "setup", "trace", "update",
        "usage", "version", "v", "worker", "worktree", "wrap"
    ]
    private static let grokSingle: Set<String> = ["-p", "--single", "--prompt-file", "--prompt-json"]

    static func oneShot(_ key: String, flags: Set<String>) -> Bool {
        guard flags.isDisjoint(with: ["--help", "-h", "--version", "-V", "--list-models"]) else { return false }
        switch key {
        case "grok": return flags.isDisjoint(with: grokCommands) && !flags.isDisjoint(with: grokSingle)
        case "cursor": return !flags.isDisjoint(with: ["-p", "--print"])
        case "copilot": return !flags.isDisjoint(with: ["-p", "--prompt"])
        case "kiro": return flags.contains("--no-interactive") && flags.contains("chat")
        default: return false
        }
    }

    private static func runningCommands() -> [String: Int] {
        let filter = UInt32(PROC_UID_ONLY)
        let needed = proc_listpids(filter, getuid(), nil, 0)
        guard needed > 0 else { return [:] }
        let stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: Int(needed) / stride + 64)
        let capacity = Int32(pids.count * stride)
        let count = Int(proc_listpids(filter, getuid(), &pids, capacity)) / stride
        var commands = [pid_t: (key: String, parent: pid_t)]()
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(max(0, count)) where pid > 0 {
            let length = proc_pidpath(pid, &path, UInt32(path.count))
            guard length > 0 else { continue }
            let executable = String(decoding: path.prefix(Int(length)), as: UTF8.self)
            guard let key = tool(executable) else { continue }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid(),
                  info.pbi_status != SZOMB, info.pbi_status != SSTOP else { continue }
            var flags = commandFlags(pid, key: key)
            if executable.hasSuffix("/kiro-cli-chat") { flags.insert("chat") }
            if oneShot(key, flags: flags) { commands[pid] = (key, pid_t(info.pbi_ppid)) }
        }
        return commandCounts(commands)
    }

    static func commandCounts(_ commands: [pid_t: (key: String, parent: pid_t)]) -> [String: Int] {
        // Some launchers wait for a second process with the same flags.
        var result = [String: Int]()
        for command in commands.values where commands[command.parent]?.key != command.key {
            result[command.key, default: 0] += 1
        }
        return result
    }

    // Inspect only recognized CLI executables. Stop at argc, before the process
    // environment. Retain only known switches, never prompts, paths or values.
    private static func commandFlags(_ pid: pid_t, key: String) -> Set<String> {
        var request = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0, (5...2_097_152).contains(size) else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        defer { _ = buffer.withUnsafeMutableBytes { memset_s($0.baseAddress, $0.count, 0, $0.count) } }
        guard sysctl(&request, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var arguments = buffer[4..<size].drop(while: { $0 != 0 }).drop(while: { $0 == 0 })
        let known = ["--help", "-h", "--version", "-V", "--list-models", "--single", "-p",
                     "--prompt-file", "--prompt-json", "--print", "--prompt", "--no-interactive", "chat"]
        let takesValue = ["--add-dir", "--agent", "--agents", "--allow", "--cwd", "--debug-file",
                          "--deny", "--disallowed-tools", "--json-schema", "--leader-socket", "-m", "--model",
                          "--max-turns", "--output-format", "--permission-mode", "--reasoning-effort",
                          "--rules", "-s", "--session-id", "--sandbox", "--system-prompt", "--system-prompt-file",
                          "--system-prompt-override", "--tools", "--worktree-ref"]
        var skipNext = false
        var firstPositional = true
        var flags = Set<String>()
        guard argc > 1 else { return flags }
        for index in 0..<argc {
            guard let end = arguments.firstIndex(of: 0) else { break }
            let arg = arguments[..<end]
            arguments = arguments[arguments.index(after: end)...]
            if index == 0 { continue }
            if skipNext { skipNext = false; continue }
            if arg.elementsEqual("--".utf8) { break }
            if key == "grok", arg.first != 45 {
                // Only a leading positional token can be a subcommand. Never
                // interpret the payload of --single as a command name.
                if firstPositional, flags.isDisjoint(with: grokSingle),
                   let command = grokCommands.first(where: { arg.elementsEqual($0.utf8) }) {
                    flags.insert(command)
                    break
                }
                firstPositional = false
                continue
            }
            let flag = arg.prefix(while: { $0 != 61 })
            if key == "grok", flag.count == arg.count, takesValue.contains(where: { flag.elementsEqual($0.utf8) }) {
                skipNext = true
                continue
            }
            if let match = known.first(where: { flag.elementsEqual($0.utf8) }) {
                flags.insert(match)
                if key == "grok", flag.count == arg.count, ["--prompt-file", "--prompt-json"].contains(match) {
                    skipNext = true
                }
            }
        }
        return flags
    }
}
