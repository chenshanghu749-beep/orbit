import Foundation
import SQLite3

@main
struct StatusChecks {
    typealias Client = AntigravityStatus.Client

    static func main() async throws {
        // A copy of this test executable acts as a CLI with an open session
        // descriptor. No prompts, CLI credentials or real conversations are used.
        if let lock = ProcessInfo.processInfo.environment["PULSE_TEST_AGY_LOCK"] {
            let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: lock))
            FileHandle.standardOutput.write(Data([1]))
            withExtendedLifetime(file) { _ = FileHandle.standardInput.readDataToEndOfFile() }
            return
        }
        commands()
        try states()
        print("Antigravity CLI 状态测试通过")
        if CommandLine.arguments.contains("--live") {
            let signal = await AntigravityStatus().measure(at: Date())
            print("Antigravity CLI 实测，执行中 \(signal.active)，等待 \(signal.pending)，最近活动\(signal.latest == nil ? "缺失" : "可读")")
        }
    }

    static func commands() {
        func mode(_ args: String...) -> AntigravityStatus.Invocation {
            var bytes = withUnsafeBytes(of: Int32(args.count + 1)) { Array($0) }
            bytes += Array("/test/bin/agy\0\0\0agy\0".utf8)
            for arg in args { bytes += arg.utf8; bytes.append(0) }
            // Bytes after argv must never be parsed as CLI flags.
            bytes += Array("--print\0test\0".utf8)
            return AntigravityStatus.classify(bytes[...])
        }
        precondition(mode() == .interactive)
        precondition(mode("--dangerously-skip-permissions") == .interactive)
        precondition(mode("usage", "--json") == .query)
        precondition(mode("conversations", "list", "--sort", "age", "--limit", "0") == .query)
        precondition(mode("--model", "sample", "usage") == .query)
        precondition(mode("--version") == .query)
        precondition(mode("--print", "/usage") == .query)
        precondition(mode("-p=/help") == .query)
        precondition(mode("--print", "usage") == .single)
        precondition(mode("--output-format", "json", "-p", "example") == .single)
        precondition(mode("--input-format", "stream-json", "-p", "") == .interactive)
        precondition(mode("--print=test", "--input-format=stream-json") == .interactive)
        precondition(mode("--input-format", "text", "--prompt=test") == .single)
        precondition(mode("server", "run") == .interactive)
        precondition(mode("--prompt-interactive", "example") == .interactive)
        precondition(AntigravityStatus.classify([0, 0][...]) == .interactive)
    }

    static func states() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let presence = root.appendingPathComponent("presence")
        try fm.createDirectory(at: presence, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let path = root.appendingPathComponent("conversation_summaries.db")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let latest = now.addingTimeInterval(-10)
        let one = UUID(), two = UUID(), other = UUID()
        let tui = Client(sessions: [one], singleTurnStarted: nil)
        let single = Client(sessions: [two], singleTurnStarted: now.addingTimeInterval(-15))
        func read(_ clients: [Client]) -> AgentSignal {
            AntigravityStatus.sample(root: root, clients: clients, now: now)
        }
        precondition(read([tui]) == AgentSignal())
        precondition(!fm.fileExists(atPath: path.path))
        precondition(read([single]) == AgentSignal(active: 1, latest: single.singleTurnStarted))
        var db: OpaquePointer?
        precondition(sqlite3_open(path.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        func run(_ sql: String) {
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }

        run("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE conversation_summaries (
            conversation_id TEXT PRIMARY KEY, last_user_input_time datetime, last_modified_time datetime,
            status TEXT, not_fully_idle NUMERIC, killed NUMERIC, non_top_level NUMERIC, has_waiting_steps NUMERIC
        );
        """)
        func record(_ id: UUID, age: Int = 10, input: Bool = true, running: Bool = false,
                    busy: Bool = false, killed: Bool = false, child: Bool = false, waiting: Bool = false) {
            let stamp = Int(now.timeIntervalSince1970) - age
            run("""
            INSERT OR REPLACE INTO conversation_summaries VALUES (
                '\(id.uuidString.lowercased())', datetime(\(input ? stamp - 10 : 0),'unixepoch'), datetime(\(stamp),'unixepoch'),
                'CASCADE_RUN_STATUS_\(running ? "RUNNING" : "IDLE")', \(busy), \(killed), \(child), \(waiting)
            )
            """)
        }
        // A poll or metadata-only session cannot move the last-use timestamp.
        record(one, input: false, running: true)
        precondition(read([tui]) == AgentSignal())
        record(one)
        precondition(read([tui]) == AgentSignal(latest: latest))
        record(one, running: true)
        precondition(read([]) == AgentSignal(latest: latest))
        precondition(read([tui]) == AgentSignal(active: 1, latest: latest))
        record(two, busy: true, waiting: true)
        precondition(read([tui, single]) == AgentSignal(active: 1, pending: 1, latest: latest))
        record(two, busy: true)
        precondition(read([tui, single]) == AgentSignal(active: 2, latest: latest))
        record(other, running: true, child: true)
        record(one, age: 901, running: true)
        record(two, running: true, killed: true)
        let all = Client(sessions: [one, two, other], singleTurnStarted: nil)
        precondition(read([all]) == AgentSignal(latest: now.addingTimeInterval(-901)))
        record(one, age: -20, running: true)
        precondition(read([all]) == AgentSignal())
        record(one, running: true)
        try processFixtures(root: root, id: one)
    }

    static func processFixtures(root: URL, id: UUID) throws {
        let lock = root.appendingPathComponent("presence/\(id.uuidString.lowercased()).lock")
        try Data().write(to: lock)
        let binary = root.appendingPathComponent("agy")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[0]), to: binary)
        for args in [[], ["usage", "--json"], ["conversations", "list"], ["--print", "sample"]] {
            let p = Process(), input = Pipe(), output = Pipe()
            p.executableURL = binary
            p.environment = ["PULSE_TEST_AGY_LOCK": lock.path]
            p.arguments = args
            p.standardInput = input
            p.standardOutput = output
            try p.run()
            defer { try? input.fileHandleForWriting.close(); p.waitUntilExit() }
            precondition(output.fileHandleForReading.readData(ofLength: 1) == Data([1]))
            let matches = AntigravityStatus.clients(root: root).filter { $0.sessions.contains(id) }
            if args.first == "usage" || args.first == "conversations" {
                precondition(matches.isEmpty)
            } else {
                precondition(matches.count == 1)
                precondition((matches[0].singleTurnStarted != nil) == (args.first == "--print"))
            }
        }
    }
}
