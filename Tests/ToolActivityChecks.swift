import Foundation
import SQLite3

@main
struct ToolActivityChecks {
    private static let base = "Library/Application Support/Kiro/User/globalStorage/kiro.kiroagent"

    static func main() async throws {
        if CommandLine.arguments.contains("--fixture-wait") {
            try await Task.sleep(for: .seconds(10))
            return
        }
        try await fixtures()
        print("Grok Build 回合与审批、工具命令和 Kiro Token 统计测试通过")
        if CommandLine.arguments.contains("--live") {
            let reader = ToolActivity()
            let start = ContinuousClock.now
            let snapshot = await reader.measure(at: Date())
            let first = ContinuousClock.now
            _ = await reader.measure(at: Date())
            print("读取耗时 \(start.duration(to: first))，再次读取 \(first.duration(to: .now))")
            for name in ["grok", "cursor", "copilot", "kiro"] {
                guard let item = snapshot[name] else {
                    print("\(name) 缺少可验证的本地样本")
                    continue
                }
                precondition(item.signal.latest != nil && item.usage.days.count == 112)
                print("\(name) 活动元数据可用，独立用量样本\(item.usage.latest == nil ? "缺失" : "可用")")
            }
        }
    }

    private static func fixtures() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let stamp = now.ISO8601Format()
        let reader = ToolActivity(home: root, processes: { [:] })
        let none = await reader.measure(at: now)
        precondition(none.isEmpty)

        func write(_ name: String, _ data: String) throws {
            let path = root.appending(path: name)
            try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(data.utf8).write(to: path)
            try fm.setAttributes([.modificationDate: now], ofItemAtPath: path.path)
        }
        let grok = ".grok/sessions/group/id/events.jsonl"
        let cursor = ".cursor/projects/project/agent-transcripts/id/turn.jsonl"
        let copilot = ".copilot/session-state/id/events.jsonl"
        let kiro = base + "/id/one.chat"
        try write(grok, #"{"ts":"\#(stamp)","type":"mcp_init_completed"}"#)
        try write(copilot, #"{"timestamp":"\#(stamp)","type":"session.idle"}"#)
        let setup = await reader.measure(at: now)
        precondition(setup.isEmpty)

        try write(grok, #"{"ts":"\#(stamp)","type":"turn_started"}"#)
        try write(cursor, #"{"role":"user"}"#)
        try write(copilot, #"{"type":"assistant.turn_start","timestamp":"\#(stamp)"}"#)
        try write(kiro, #"{"metadata":{"startTime":1800000000000}}"#)
        let active = await reader.measure(at: now)
        precondition(active.count == 4 && active.values.allSatisfy { $0.signal.active == 1 })
        let mixed = ToolActivity(home: root, processes: { ["grok": 1, "cursor": 2] })
        let combined = await mixed.measure(at: now)
        precondition(combined["grok"]?.signal.active == 1 && combined["cursor"]?.signal.active == 2)
        let stale = await reader.measure(at: now.addingTimeInterval(121))
        precondition(stale.values.allSatisfy { $0.signal.active == 0 })

        // An atomically replaced journal can have exactly the previous length and mtime.
        try write("replacement", #"{"ts":"\#(stamp)","type":"turn_aborted"}"#)
        try fm.removeItem(at: root.appending(path: grok))
        try fm.moveItem(at: root.appending(path: "replacement"), to: root.appending(path: grok))
        let replaced = await reader.measure(at: now)
        precondition(replaced["grok"]?.signal == AgentSignal(latest: now))
        try write("outside/events.jsonl", #"{"ts":"\#(stamp)","type":"turn_started"}"#)
        try fm.createSymbolicLink(at: root.appending(path: ".grok/sessions/group/link"),
                                  withDestinationURL: root.appending(path: "outside"))
        try fm.createDirectory(at: root.appending(path: ".grok/sessions/group/alias"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root.appending(path: ".grok/sessions/group/alias/events.jsonl"),
                                  withDestinationURL: root.appending(path: "outside/events.jsonl"))
        let linked = await reader.measure(at: now)
        precondition(linked["grok"]?.signal == AgentSignal(latest: now))

        try write(grok, #"{"ts":"\#(stamp)","type":"turn_ended"}"#)
        try write(cursor, #"{"type":"turn_ended","status":"success"}"#)
        try write(copilot, #"{"type":"assistant.turn_end","timestamp":"\#(stamp)"}"#)
        try write(kiro, #"{"metadata":{"startTime":1799999990000,"endTime":1800000000000}}"#)
        try database(root: root)
        let ended = await reader.measure(at: now)
        precondition(ended.count == 4 && ended.values.allSatisfy { $0.signal.active == 0 })
        let usage = ended["kiro"]!.usage
        precondition(usage.days.count == 112 && usage.days[110] == 3 && usage.days[111] == 15)
        precondition(usage.leaders == ["test-model": 15])
        precondition(usage.events == [UsageEvent(date: now, model: "test-model", tokens: 15)])

        precondition(ToolActivity.tool("/Applications/Cursor.app/Contents/MacOS/Cursor") == nil)
        precondition(ToolActivity.tool("/usr/bin/node") == nil)
        precondition(ToolActivity.tool("/cursor-agent/versions/1/node") == "cursor")
        precondition(ToolActivity.tool("/grok-1.0-macos-aarch64") == "grok")
        precondition(ToolActivity.tool("/grok-build-1.0-macos-aarch64") == "grok")
        precondition(ToolActivity.tool("/usr/bin/grok-build") == "grok")
        precondition(ToolActivity.tool("/usr/bin/agent") == nil)
        precondition(ToolActivity.tool("/.grok/bin/agent") == "grok")
        precondition(ToolActivity.tool("/.grok/bin/gork") == "grok")
        precondition(ToolActivity.tool("/cursor-agent/versions/1/agent") == "cursor")
        precondition(ToolActivity.oneShot("grok", flags: ["--single"]))
        precondition(ToolActivity.oneShot("grok", flags: ["--prompt-file"]))
        precondition(ToolActivity.oneShot("grok", flags: ["--prompt-json"]))
        for command in ["usage", "sessions", "agent", "leader", "dashboard", "models", "worker", "wrap"] {
            precondition(!ToolActivity.oneShot("grok", flags: [command, "-p"]))
        }
        precondition(!ToolActivity.oneShot("grok", flags: ["--always-approve"]))
        precondition(ToolActivity.oneShot("cursor", flags: ["--print"]))
        precondition(ToolActivity.oneShot("copilot", flags: ["--prompt"]))
        precondition(ToolActivity.oneShot("kiro", flags: ["chat", "--no-interactive"]))
        precondition(!ToolActivity.oneShot("kiro", flags: ["chat"]))
        precondition(!ToolActivity.oneShot("cursor", flags: ["-p", "--help"]))
        precondition(!ToolActivity.oneShot("copilot", flags: []))
        let counts = ToolActivity.commandCounts([10: ("kiro", 1), 11: ("kiro", 10),
                                                12: ("cursor", 10), 13: ("kiro", 1)])
        precondition(counts == ["kiro": 2, "cursor": 1])
        try await grokTransitions(root: root.appending(path: "transitions"), now: now)
        try await mockCommand(root: root)
    }

    private static func grokTransitions(root: URL, now: Date) async throws {
        let directory = root.appending(path: ".grok/sessions/workspace/session")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let events = directory.appending(path: "events.jsonl")
        let updates = directory.appending(path: "updates.jsonl")
        let reader = ToolActivity(home: root, processes: { [:] })
        func write(_ file: URL, _ body: String) throws { try Data(body.utf8).write(to: file) }
        let stop = #"{"timestamp":1800000000,"params":{"update":{"sessionUpdate":"hook_execution","event_name":"session_end"}}}"#
        try write(updates, stop)
        let idle = await reader.measure(at: now)
        precondition(idle["grok"] == nil)
        let earlier = now.addingTimeInterval(-3).ISO8601Format()
        try write(events, #"{"ts":"\#(earlier)","type":"phase_changed","phase":"waiting_for_model"}"#)
        let closed = await reader.measure(at: now)
        precondition(closed["grok"]?.signal.active == 0)
        let prompt = #"{"timestamp":1799999996,"params":{"update":{"sessionUpdate":"hook_execution","event_name":"user_prompt_submit"}}}"#
        try write(updates, prompt)
        let model = await reader.measure(at: now)
        precondition(model["grok"]?.signal.active == 1 && model["grok"]?.signal.pending == 0)
        try write(updates, prompt + "\n" + stop)
        let stopped = await reader.measure(at: now)
        precondition(stopped["grok"]?.signal.active == 0)
        let permission = #"{"timestamp_us":1799999998500000,"method":"session/request_permission"}"#
        try write(updates, permission)
        let pending = await reader.measure(at: now)
        precondition(pending["grok"]?.signal.pending == 1 && pending["grok"]?.signal.active == 0)
        let process = ToolActivity(home: root, processes: { ["grok": 1] })
        let merged = await process.measure(at: now)
        precondition(merged["grok"]?.signal.pending == 1 && merged["grok"]?.signal.active == 0)
        let expired = await reader.measure(at: now.addingTimeInterval(901))
        precondition(expired["grok"]?.signal.pending == 0)
        let retry = #"{"timestamp":1799999999,"params":{"update":{"sessionUpdate":"retry_state"}}}"#
        try write(updates, permission + "\n" + retry)
        let resumed = await reader.measure(at: now)
        precondition(resumed["grok"]?.signal.active == 1 && resumed["grok"]?.signal.pending == 0)
        let stamp = now.ISO8601Format()
        try write(events, #"{"ts":"\#(stamp)","type":"phase_changed","phase":"waiting_for_approval"}"#)
        let waiting = await reader.measure(at: now)
        precondition(waiting["grok"]?.signal.pending == 1)
        let done = #"{"timestamp":1800000000,"params":{"update":{"sessionUpdate":"turn_completed","stop_reason":"cancelled"}}}"#
        try write(updates, done)
        let completed = await reader.measure(at: now)
        precondition(completed["grok"]?.signal == AgentSignal(active: 0, pending: 0, latest: now))
        try write(events, #"{"ts":"\#(stamp)","type":"turn_ended","outcome":"cancelled"}"#)
        try write(updates, permission)
        let cancelled = await reader.measure(at: now)
        precondition(cancelled["grok"]?.signal == AgentSignal(active: 0, pending: 0, latest: now))
    }

    // Run a copy of this fixture executable. No real CLI or network is involved.
    private static func mockCommand(root: URL) async throws {
        let copy = root.appending(path: "grok-build")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[0]), to: copy)
        let meter = ToolActivity(home: root.appending(path: "empty"))
        let before = await meter.measure(at: Date())["grok"]?.signal.active ?? 0
        for (args, expected) in [(["--single", "usage"], 1), (["usage", "--json"], 0),
                                 (["agent", "serve"], 0), (["--prompt-file", "fixture"], 1),
                                 (["--prompt-json={}"], 1), (["wrap", "echo", "-p"], 0),
                                 (["--model", "usage", "-p"], 1), (["--resume"], 0)] {
            let process = Process()
            process.executableURL = copy
            process.arguments = ["--fixture-wait"] + args
            try process.run()
            defer { if process.isRunning { process.terminate() }; process.waitUntilExit() }
            try await Task.sleep(for: .milliseconds(80))
            let during = await meter.measure(at: Date())["grok"]?.signal.active ?? 0
            precondition(during == before + expected)
        }
    }

    private static func database(root: URL) throws {
        let path = root.appending(path: base + "/dev_data/devdata.sqlite")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        guard sqlite3_open(path.path, &db) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE tokens_generated(id INTEGER PRIMARY KEY, model TEXT, tokens_generated INTEGER,
          tokens_prompt INTEGER, timestamp DATETIME);
        INSERT INTO tokens_generated VALUES
          (1, 'test-model', 5, 10, datetime(1800000000,'unixepoch')),
          (2, 'old', 2, 1, datetime(1799913600,'unixepoch')),
          (3, 'future', 2, 1, datetime(1800000001,'unixepoch')),
          (4, 'invalid', -1, 1, datetime(1800000000,'unixepoch'));
        """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }
}
