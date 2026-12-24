import Foundation

@main
struct HistoryChecks {
    static func main() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let zone = TimeZone(identifier: "Asia/Shanghai")!
        let today = ISO8601DateFormatter().date(from: "2026-12-24T13:00:00+08:00")!
        let contents = """
        {"calendars":{"Asia/Shanghai":{"days":{
          "2026-01-01":{"observations":{"1":{"client":"a","tokens":48}}},
          "2026-01-02":{"observations":{"1":{"client":"a","tokens":0}}},
          "2026-12-18":{"observations":{"1":{"client":"codex","tokens":31}}},
          "2026-12-21":{"observations":{"1":{"client":"codex","tokens":26}}},
          "2026-12-22":{"observations":{"1":{"client":"hermes","tokens":21}}},
          "2026-12-23":{"observations":{"1":{"client":"pi","tokens":8}}},
          "2026-12-24":{"observations":{
            "1":{"client":"codex","modelId":"main","tokens":12},
            "2":{"client":"antigravity","modelId":"gemini","tokens":30},
            "3":{"client":"antigravity","modelId":"gemini","tokens":2},
            "4":{"client":"hermes","modelId":"main","tokens":1},
            "5":{"client":"grok","modelId":"grok","tokens":3}
          }},
          "2026-12-25":{"observations":{"1":{"client":"a","tokens":1234}}}
        },"liveDays":{"2026-12-24":{"observations":{"1":{"client":"codex","tokens":300}}}}}}}
        """
        try Data(contents.utf8).write(to: file)
        let reader = CalendarReader(file: file)
        let source = await reader.read(at: today, timeZone: zone)
        let blank = [Int?](repeating: nil, count: 111)
        let live: [String: UsageSlice] = [
            "codex": UsageSlice(days: blank + [21], leaders: ["main": 21]),
            "antigravity": UsageSlice(days: blank + [30], leaders: ["gemini": 30]),
            "grok": UsageSlice(days: blank + [3], leaders: ["grok": 3])
        ]
        let total = source.merged(with: live)
        precondition(total.days.count == 112 && total.activeDayCount == 6)
        precondition(total.days.suffix(7) == [31, 0, 0, 26, 21, 8, 57])
        precondition(total.leaders == ["main": 22, "gemini": 32, "grok": 3])
        precondition(total.grokSnapshotModels == nil)
        let inferred = source.merged(with: ["grok": UsageSlice(days: blank + [7], leaders: ["grok-4": 7])])
        precondition(inferred.grokSnapshotModels == ["grok-4"] && inferred.perClient["grok"] == 7)
        precondition(inferred.leaders["grok"] == nil && inferred.leaders["grok-4"] == 7)
        let unknown = UsageHistory().merged(with: ["grok": UsageSlice(days: blank + [12])])
        precondition(unknown.grokSnapshotModels == [])
        var limited = source
        limited.recordedAt = today
        var active = live
        active["antigravity"]?.events = [
            UsageEvent(date: today.addingTimeInterval(-5), model: "gemini", tokens: 10),
            UsageEvent(date: today, model: "gemini", tokens: 20),
            UsageEvent(date: today.addingTimeInterval(4), model: "gemini-new", tokens: 9)
        ]
        let fresh = limited.merged(with: active)
        precondition(fresh.days.last! == 66 && fresh.leaders["gemini-new"] == 9 && fresh.leaders["gemini"] == 32)
        limited.recordedAt = today.addingTimeInterval(5)
        limited.clients["antigravity"]?.days[111] = 41
        limited.clients["antigravity"]?.leaders["gemini-new"] = 9
        precondition(limited.merged(with: active) == fresh)
        let wrongZone = await reader.read(at: today, timeZone: TimeZone(identifier: "Europe/London")!)
        precondition(!wrongZone.hasCalendar && wrongZone.merged(with: live).days.last! == 54)
        let tomorrow = await reader.read(at: today.addingTimeInterval(86_400), timeZone: zone)
        precondition(tomorrow.merged(with: [:]).days.last! == 1234)
        try FileManager.default.removeItem(at: file)
        let missing = await reader.read(at: today, timeZone: zone)
        precondition(!missing.hasCalendar && missing.merged(with: [:]).days.allSatisfy { $0 == nil })
        print("PASS  multi-provider totals, duplicate sources, calendar gaps, rollover and optional history")
        if CommandLine.arguments.contains("--live") {
            let history = await CalendarReader().read(at: Date())
            let totals = history.merged(with: [:])
            print("Calendar available",history.hasCalendar,"active days",totals.activeDayCount ?? -1,
                  "today models",totals.leaders.count,"sources",totals.sources)
        }
    }
}
