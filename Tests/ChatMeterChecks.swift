import Foundation

@main
struct ChatMeterChecks {
    static func main() async throws {
        let fs = FileManager.default
        let folder = fs.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fs.removeItem(at: folder) }
        let projects = folder.appending(path: "projects")
        let tmp = folder.appending(path: "tmp")
        let project = projects.appending(path: "project")
        let chats = tmp.appending(path: "workspace/chats")
        for dir in [project, chats] { try fs.createDirectory(at: dir, withIntermediateDirectories: true) }
        let meter = ChatMeter(claude: projects, gemini: tmp)
        let today = Calendar.current.startOfDay(for: Date())
        let now = today.addingTimeInterval(36000)
        func day(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: now)! }
        let claude = project.appending(path: "main.jsonl")
        let gemini = chats.appending(path: "session-main.jsonl")
        func json(_ value: Any) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        }
        func row(_ time: Date, _ type: String, _ payload: [String: Any] = [:]) -> String {
            var fields = payload
            fields["timestamp"] = time.ISO8601Format()
            fields["type"] = type
            return json(fields) + "\n"
        }
        func write(_ file: URL, _ text: String) throws { try Data(text.utf8).write(to: file) }
        func append(_ file: URL, _ text: String) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        }
        func assistant(_ time: Date, _ id: String, _ output: Int, tools: [String] = []) -> String {
            let usage = ["input_tokens": 10, "output_tokens": output,
                         "cache_read_input_tokens": 30, "cache_creation_input_tokens": 20]
            let message: [String: Any] = [
                "id": id, "model": "claude-example", "usage": usage,
                "stop_reason": tools.isEmpty ? "end_turn" : "tool_use",
                "content": tools.map { ["type": "tool_use", "id": $0] }
            ]
            return row(time, "assistant", ["message": message, "sessionId": "main", "requestId": id])
        }
        func toolResult(_ id: String) -> String {
            row(now, "user", ["message": ["content": [["type": "tool_result", "tool_use_id": id]]]])
        }
        func response(_ time: Date, _ id: String, _ total: Int, status: String? = nil) -> String {
            var fields: [String: Any] = ["id": id, "model": "gemini-example",
                                        "tokens": ["total": total, "cached": 300, "thoughts": 100]]
            if let status { fields["toolCalls"] = [["status": status]] }
            return row(time, "gemini", fields)
        }
        try write(claude, row(now, "queue-operation") + row(now, "cost-state") + "malformed\n")
        try write(gemini, json(["kind": "main", "sessionId": "chat", "lastUpdated": now.ISO8601Format()]) + "\n")
        var output = await meter.measure(at: now)
        precondition(output.isEmpty)
        try append(claude, assistant(day(-112), "outside", 20) + assistant(day(-111), "old", 5)
                   + assistant(day(-1), "earlier", 4) + assistant(today, "same", 1)
                   + assistant(now, "same", 6, tools: ["first", "second"]))
        try append(gemini, row(now, "user"))
        output = await meter.measure(at: now)
        precondition(output["claude"]?.usage.days.count == 112)
        precondition(output["claude"]?.usage.days[0] == 65 && output["claude"]?.usage.days[110] == 64)
        precondition(output["claude"]?.usage.days[111] == 66)
        precondition(output["claude"]?.usage.leaders == ["claude-example": 66])
        precondition(output["claude"]?.signal.pending == 1 && output["gemini"]?.signal.active == 1)
        precondition(output["gemini"]?.usage.days.allSatisfy { $0 == nil } == true)
        try append(claude, toolResult("first"))
        try append(gemini, response(now, "m", 90, status: "awaiting_approval"))
        output = await meter.measure(at: now)
        precondition(output["claude"]?.signal.pending == 1 && output["gemini"]?.signal.pending == 1)
        try append(claude, toolResult("second"))
        try append(gemini, response(now, "m", 100, status: "success"))
        output = await meter.measure(at: now)
        precondition(output["claude"]?.signal.active == 1 && output["gemini"]?.signal.active == 1)
        let expired = await meter.measure(at: now.addingTimeInterval(120))
        precondition(expired.values.allSatisfy { $0.signal.active + $0.signal.pending == 0 })
        let partial = assistant(now, "final", 7)
        try append(claude, String(partial.prefix(13)))
        try append(gemini, response(now, "m2", 9) + response(now, "invalid", -4))
        output = await meter.measure(at: now)
        precondition(output["claude"]?.usage.days[111] == 66)
        precondition(output["gemini"]?.usage.days[111] == 109)
        precondition(output["gemini"]?.usage.leaders == ["gemini-example": 109])
        precondition(output["gemini"]?.usage.events.count == 2)
        try append(claude, String(partial.dropFirst(13).dropLast()))
        let duplicate = project.appending(path: "copy.jsonl")
        try fs.copyItem(at: claude, to: duplicate)
        output = await meter.measure(at: now)
        precondition(output["claude"]?.usage.days[111] == 133 && output["claude"]?.usage.events.count == 2)
        precondition(output.values.allSatisfy { $0.signal == AgentSignal(latest: now) && $0.budget == nil })
        let cached = await meter.measure(at: now)
        precondition(output == cached)
        let tomorrow = await meter.measure(at: day(1))
        precondition(tomorrow.values.allSatisfy { $0.usage.days[111] == nil && $0.usage.events.isEmpty && $0.usage.leaders.isEmpty })
        try fs.removeItem(at: duplicate)
        try write(claude, row(now, "user") + row(now, "system", ["subtype": "api_error"]))
        try fs.removeItem(at: gemini)
        let whole = chats.appending(path: "session-legacy.json")
        try write(whole, "{\"sessionId\":\"legacy\",\"messages\":[" + response(now, "old-format", 70) + "]}")
        output = await meter.measure(at: now)
        precondition(output["claude"]?.signal == AgentSignal(latest: now))
        precondition(output["claude"]?.usage.days[111] == nil && output["gemini"]?.usage.days[111] == 70)
        try fs.removeItem(at: claude)
        try fs.removeItem(at: whole)
        output = await meter.measure(at: now)
        precondition(output.isEmpty)
        print("Claude Code and Gemini CLI synthetic checks OK")
        if CommandLine.arguments.contains("--live") {
            let local = await ChatMeter().measure(at: Date())
            guard !local.isEmpty, local.values.allSatisfy({
                $0.signal.latest != nil && $0.usage.days.count == 112 &&
                    $0.usage.events.map(\.tokens).reduce(0, +) == ($0.usage.days[111] ?? 0)
            }) else { exit(1) }
            print("Local CLI metadata checks OK")
        }
    }
}
