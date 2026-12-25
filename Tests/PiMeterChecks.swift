import Foundation

@main
struct PiMeterChecks {
    static func main() async throws {
        try await fixtures()
        print("Pi / Oh My Pi 统计、去重和会话状态测试通过")
        if CommandLine.arguments.contains("--live") {
            let meter = PiMeter()
            let now = Date(), start = ContinuousClock.now
            let observed = await meter.measure(at: now)
            let second = ContinuousClock.now
            let cached = await meter.measure(at: now)
            print("Pi / OMP 读取耗时 \(start.duration(to: second))，缓存耗时 \(second.duration(to: .now))")
            for key in ["pi", "omp"] {
                guard let item = observed[key] else { print("\(key) 未发现本地活动"); continue }
                precondition(item.usage.days.count == 112)
                precondition(item.usage.events.reduce(0) { $0 + $1.tokens } == item.usage.days[111] ?? 0)
                print("\(key) 记录可读，读数\(cached[key] == item ? "稳定" : "发生变化")")
            }
        }
    }

    private static func fixtures() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appending(path: UUID().uuidString)
        let pi = home.appending(path: ".pi/agent/sessions/ws")
        let omp = home.appending(path: ".omp/agent/sessions/ws")
        try fm.createDirectory(at: pi, withIntermediateDirectories: true)
        try fm.createDirectory(at: omp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let meter = PiMeter(home: home)
        let today = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 9))!
        let now = today.addingTimeInterval(300)
        let stamp = now.ISO8601Format()
        let before = today.addingTimeInterval(-1).ISO8601Format()
        let future = now.addingTimeInterval(100).ISO8601Format()
        let oldest = Calendar.current.date(byAdding: .day, value: -111, to: today)!.ISO8601Format()
        let file = pi.appending(path: "chat.jsonl")
        func write(_ text: String, to url: URL) throws { try Data(text.utf8).write(to: url) }

        let setup = """
        {"type":"session","id":"session","timestamp":"\(before)"}
        {"type":"model_change","id":"m","timestamp":"\(before)","modelId":"alpha"}
        {"type":"session_info","timestamp":"\(stamp)"}
        """
        try write(setup, to: file)
        let empty = await meter.measure(at: now)
        precondition(empty.isEmpty)
        let start = """
        \(setup)
        {"type":"message","id":"0","timestamp":"\(oldest)","message":{"role":"assistant","usage":{"totalTokens":0}}}
        {"type":"message","id":"1","timestamp":"\(before)","message":{"role":"assistant","usage":{"input":2,"output":4,"cacheRead":8,"cacheWrite":1,"reasoning":2}}}
        {"type":"message","id":"2","timestamp":"\(stamp)","message":{"role":"user","content":"omitted"}}
        """
        try write(start, to: file)
        let first = await meter.measure(at: now)
        precondition(first["pi"]?.signal == AgentSignal(active: 1, latest: now))
        precondition(first["pi"]?.usage.days[0] == 0 && first["pi"]?.usage.days[110] == 15)
        precondition(first["pi"]?.usage.days[111] == nil && first["omp"] == nil)
        let cached = await meter.measure(at: now)
        precondition(cached == first)

        let tool = """
        \(start)
        {"type":"message","id":"3","timestamp":"\(stamp)","message":{"role":"assistant","model":"beta","stopReason":"toolUse","content":[{"type":"toolCall","id":"a"},{"type":"toolCall","id":"b"}],"usage":{"totalTokens":45,"input":12,"cacheRead":15},"responseId":"R"}}
        {"type":"message","id":"4","timestamp":"\(stamp)","message":{"role":"toolResult","toolCallId":"b"}}
        """
        let copy = pi.appending(path: "fork.jsonl")
        try write(tool, to: file)
        try write(tool.replacingOccurrences(of: "\"id\":\"session\"", with: "\"id\":\"fork\""), to: copy)
        let waiting = await meter.measure(at: now)
        precondition(waiting["pi"]?.signal == AgentSignal(pending: 1, latest: now))
        precondition(waiting["pi"]?.usage.leaders == ["beta": 45])
        let reply = """
        \(tool)
        {"type":"message","id":"5","timestamp":"\(stamp)","message":{"role":"toolResult","toolCallId":"a"}}
        """
        try write(reply, to: file)
        let older = pi.appending(path: "z-older.jsonl")
        try write(tool, to: older)
        let active = await meter.measure(at: now)
        precondition(active["pi"]?.signal == AgentSignal(active: 1, latest: now))
        let timedOut = await meter.measure(at: now.addingTimeInterval(901))
        precondition(timedOut["pi"]?.signal == AgentSignal(latest: now))
        let final = """
        \(reply)
        {"type":"message","id":"6","timestamp":"\(stamp)","message":{"role":"assistant","model":"beta","stopReason":"stop","responseId":"R","usage":{"totalTokens":45}}}
        {"type":"compaction","id":"7","timestamp":"\(stamp)","usage":{"totalTokens":5}}
        {"type":"model_usage","id":"8","timestamp":"\(future)","model":"late","usage":{"totalTokens":3}}
        """
        try write(final, to: file)
        let idle = await meter.measure(at: now)
        precondition(idle["pi"]?.signal == AgentSignal(latest: now))
        precondition(idle["pi"]?.usage.leaders == ["beta": 45, "alpha": 5])
        precondition(idle["pi"]?.usage.events.count == 2)
        let later = await meter.measure(at: now.addingTimeInterval(101))
        precondition(later["pi"]?.usage.days[111] == 53)
        let earlier = await meter.measure(at: now)
        precondition(earlier == idle)
        // Removing the only file with compaction usage must invalidate totals
        // even when every remaining file still matches its cached stamp.
        try fm.removeItem(at: file)
        let remaining = await meter.measure(at: now)
        precondition(remaining["pi"]?.usage.days[111] == 45)
        try write(final, to: file)
        let restored = await meter.measure(at: now.addingTimeInterval(101))
        precondition(restored == later)
        let nextDay = await meter.measure(at: Calendar.current.date(byAdding: .day, value: 1, to: now)!)
        precondition(nextDay["pi"]?.usage.days[110] == 53 &&
                     nextDay["pi"]?.usage.leaders == [:] && nextDay["pi"]?.usage.events == [])

        let other = omp.appending(path: "other.jsonl")
        let aux = """
        {"type":"title","v":1}
        {"type":"model_usage","id":"B","timestamp":"\(stamp)","model":"background","usage":{"totalTokens":13}}
        {"type":"model_usage","id":"C","timestamp":"\(stamp)","model":"invalid","usage":{"totalTokens":-5}}
        {"type":"model_usage","id":"D","timestamp":"\(stamp)","usage":{"input":9223372036854775807,"output":1}}
        {"type":"message","id":"U","timestamp":"\(stamp)","message":{"role":"user"}}
        {"type":"message","id":"A","timestamp":"\(stamp)","message":{"role":"assistant","stopReason":"aborted","model":"bad name","usage":{"totalTokens":7}}}
        {"type":"custom","id":"junk","timestamp":"\(future)"}
        """
        let nested = omp.appending(path: "tool")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try write(start, to: nested.appending(path: "ignored.jsonl"))
        try fm.createSymbolicLink(at: omp.appending(path: "alias.jsonl"), withDestinationURL: file)
        try write(aux, to: other)
        let both = await meter.measure(at: now)
        precondition(both["omp"]?.usage.days.compactMap { $0 } == [20])
        precondition(both["omp"]?.usage.leaders == ["background": 13])
        precondition(both["omp"]?.signal == AgentSignal(latest: now))
        try write(String(aux.dropLast(120)), to: other)
        let partial = await meter.measure(at: now)
        precondition(partial["omp"]?.usage.days[111] == 13)
        try write(aux, to: other)
        try fm.removeItem(at: copy)
        try fm.removeItem(at: older)
        try fm.removeItem(at: file)
        let trimmed = await meter.measure(at: now)
        precondition(trimmed["pi"] == nil && trimmed["omp"] == both["omp"])
    }
}
