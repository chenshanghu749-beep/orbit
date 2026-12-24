import Foundation

@main
struct GrokChecks {
    static func main() async throws {
        try await fixtures()
        print("Grok 日期、模型、会话去重与缺失数据测试通过")
        if CommandLine.arguments.contains("--live") {
            let start = ContinuousClock.now
            let result = await GrokMeter().measure(at: Date())
            precondition(result.events.isEmpty, "上下文快照不能用作逐回合增量")
            print("Grok 元数据读取\(result.latest == nil ? "未发现有效样本" : "成功")，耗时 \(start.duration(to: .now))")
        }
    }

    private static func fixtures() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let meter = GrokMeter(directory: root)
        let calendar = Calendar.current
        let today = calendar.date(from: DateComponents(year: 2026, month: 3, day: 9))!
        let now = today.addingTimeInterval(300)
        let empty = await meter.measure(at: now)
        precondition(empty.days == Array(repeating: nil, count: 112) && empty.latest == nil)

        @discardableResult
        func write(_ tokens: Int, at time: Date, model: String = "grok-4.6",
                   workspace: String = "test", id: UUID = UUID()) throws -> URL {
            let folder = root.appending(path: workspace).appending(path: id.uuidString)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let stamp = time.ISO8601Format().replacingOccurrences(of: "Z", with: ".000000Z")
            let summary = #"{"last_active_at":"\#(stamp)","current_model_id":"fallback"}"#
            let signals = #"{"primaryModelId":"\#(model)","contextTokensUsed":\#(tokens),"contextWindowTokens":9999}"#
            try Data(summary.utf8).write(to: folder.appending(path: "summary.json"))
            try Data(signals.utf8).write(to: folder.appending(path: "signals.json"))
            return folder
        }

        let id = UUID()
        try write(4444, at: today.addingTimeInterval(-10), workspace: "duplicate", id: id)
        try write(1200, at: today, id: id)
        try write(10, at: now, model: "grok-test")
        try write(2, at: now, model: "grok-test")
        try write(3, at: now, model: " ")
        try write(27, at: today.addingTimeInterval(-1))
        try write(0, at: calendar.date(byAdding: .day, value: -111, to: today)!)
        try write(555, at: calendar.date(byAdding: .day, value: -112, to: today)!)
        try write(88, at: now.addingTimeInterval(1))
        try write(-5, at: now)
        let invalid = try write(3, at: now)
        try Data("{}".utf8).write(to: invalid.appending(path: "signals.json"))
        let link = root.appending(path: "test").appending(path: UUID().uuidString)
        try files.createSymbolicLink(at: link, withDestinationURL: link.deletingLastPathComponent().appending(path: id.uuidString))

        let result = await meter.measure(at: now)
        precondition(result.days.compactMap { $0 } == [0, 27, 1215])
        precondition(result.days[0] == 0 && result.days[110] == 27 && result.days[111] == 1215)
        precondition(result.leaders == ["grok-4.6": 1200, "grok-test": 12, "fallback": 3])
        precondition(result.latest == now && result.events.isEmpty)
        let again = await meter.measure(at: now)
        precondition(again == result)
        try write(4, at: now, id: id)
        let refreshed = await meter.measure(at: now)
        precondition(refreshed.days[111] == 19 && refreshed.leaders["grok-4.6"] == 4 && refreshed.events.isEmpty)

        // Resume an existing session across midnight, then compact the context.
        // Never add a previous snapshot, turn counters or pre-compaction volume.
        let session = try write(400, at: today.addingTimeInterval(-15), model: "grok-test")
        let yesterday = await meter.measure(at: now)
        precondition(yesterday.days[110] == 427 && yesterday.days[111] == 19)
        let summary = session.appending(path: "summary.json")
        let updated = #"{"updated_at":"\#(now.ISO8601Format())","current_model_id":"grok-test"}"#
        try Data(updated.utf8).write(to: summary, options: .atomic)
        let resumed = await meter.measure(at: now)
        precondition(resumed.days[110] == 27 && resumed.days[111] == 419 && resumed.events.isEmpty)
        let signals = session.appending(path: "signals.json")
        let compacted = #"{"contextTokensUsed":8,"turnCount":7,"totalTokensBeforeCompaction":400}"#
        try Data(compacted.utf8).write(to: signals, options: .atomic)
        let compact = await meter.measure(at: now)
        precondition(compact.days[111] == 27 && compact.leaders["grok-test"] == 20 && compact.events.isEmpty)
        try files.removeItem(at: signals)
        try files.createSymbolicLink(at: signals, withDestinationURL: summary)
        let missing = await meter.measure(at: now)
        precondition(missing == refreshed)
        try files.removeItem(at: session)
        let removed = await meter.measure(at: now)
        precondition(removed == refreshed)
    }
}
