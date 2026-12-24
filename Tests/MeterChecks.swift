import Foundation

@main
struct MeterChecks {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(description: message) }
    }

    static func main() async throws {
        if CommandLine.arguments.dropFirst().contains("--live") {
            let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
            let meter = SessionMeter(directory: root)
            let first = await meter.measure(at: Date())
            let second = await meter.measure(at: Date())
            guard first.latest != nil && second.latest != nil && second.days.count == 7,
                  second.activityDays.count == 112, second.activityDays.suffix(7).elementsEqual(second.days),
                  second.events.map(\.tokens).reduce(0, +) == (second.days[6] ?? 0),
                  second.leaders.values.allSatisfy({ $0 > 0 }) else {
                print("No readable session activity")
                exit(EXIT_FAILURE)
            }
            print("Live session reader OK")
            return
        }

        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let meter = SessionMeter(directory: folder)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let now = calendar.date(byAdding: .hour, value: 12, to: today)!
        func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: now)! }
        func file(_ name: String) -> URL { folder.appendingPathComponent(name + ".jsonl") }
        func write(_ url: URL, _ text: String) throws { try Data(text.utf8).write(to: url) }
        func append(_ url: URL, _ text: String) throws {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        }
        func row(_ time: Date, _ type: String, _ payload: [String: Any]) -> String {
            let json: [String: Any] = [
                "timestamp": time.ISO8601Format(.init(includingFractionalSeconds: true)),
                "type": type, "payload": payload
            ]
            return String(decoding: try! JSONSerialization.data(withJSONObject: json), as: UTF8.self) + "\n"
        }
        func meta(_ id: String, _ client: String, parent: String? = nil) -> String {
            var fields: [String: Any] = ["id": id, "originator": client, "timestamp": day(-8).ISO8601Format()]
            if let parent { fields["parent_thread_id"] = parent }
            return row(day(-8), "session_meta", fields)
        }
        func event(_ time: Date, _ kind: String, call: String? = nil) -> String {
            if let call { return row(time, "response_item", ["type": kind, "call_id": call]) }
            return row(time, "event_msg", ["type": kind])
        }
        func usage(_ time: Date, _ total: Int?, _ last: Int? = nil) -> String {
            var info = [String: Any]()
            if let total { info["total_token_usage"] = ["total_tokens": total] }
            if let last { info["last_token_usage"] = ["total_tokens": last] }
            return row(time, "event_msg", ["type": "token_count", "info": info])
        }
        func context(_ time: Date, _ model: String, turn: String = "t") -> String {
            row(time, "turn_context", ["model": model, "turn_id": turn])
        }

        let a = file("a"), b = file("b"), copy = file("copy")
        let blank = [Int?](repeating: nil, count: 7)
        // Orca Desktop and other Codex clients can both report "vscode".
        let clientCases: [(String, Any, [String])] = [
            ("orca_desktop", "vscode", ["Orca"]),
            ("orca_desktop", ["subagent": ["thread_spawn": ["depth": 1]]], ["Orca"]),
            ("codex_vscode", "vscode", []),
            ("not_orca_desktop", "vscode", [])
        ]
        for (originator, source, expected) in clientCases {
            let header = row(now, "session_meta", ["id": "client", "originator": originator, "source": source])
            try write(a, header + event(now, "turn_started"))
            let client = await meter.measure(at: now)
            try check(client.active == 1 && client.clients == expected, "Unexpected client for \(originator)")
        }
        try write(a, meta("a", "Orca") + usage(now, nil) + "broken\n")
        var reading = await meter.measure(at: now)
        try check(reading.days == blank && reading.latest == nil, "Metadata or quota snapshot counted")
        try check(reading.activityDays == Array(repeating: nil, count: 112) && reading.leaders.isEmpty,
                  "Empty archive should have no model or observed day")

        let inherited = usage(day(-7), 200) + usage(day(-6), 213, 13)
        var log = meta("a", "Orca") + inherited + usage(day(-5), 213, 13)
        log += usage(day(-4), 216) + usage(day(-3), 0) + usage(day(-2), nil, 8)
        log += usage(day(-2), nil, 8) + usage(day(-1), 10) + usage(today.addingTimeInterval(-1), 11)
        log += usage(today.addingTimeInterval(1), 16) + event(now, "task_started")
        try write(a, log)
        try write(copy, log)
        try write(b, meta("b", "T3_Code", parent: "a") + inherited + usage(now, 215, 2)
                  + event(now, "task_started") + event(now, "function_call", call: "one")
                  + event(now, "custom_tool_call", call: "two"))
        reading = await meter.measure(at: now)
        try check(reading.days == [13, nil, 3, 0, 8, 3, 7], "Window, fork, duplicate, delta or reset")
        try check(reading.activityDays.suffix(8).elementsEqual([200, 13, nil, 3, 0, 8, 3, 7]),
                  "Heatmap must use the same deduplicated readings")
        try check(reading.leaders.isEmpty, "Do not invent a model from the client name")
        try check(reading.latest == now && reading.active == 1 && reading.pending == 1, "Concurrent sessions")
        try check(reading.clients == ["Orca", "T3 Code"], "Client allowlist")
        try fm.removeItem(at: copy)
        try append(b, event(now, "function_call_output", call: "one"))
        reading = await meter.measure(at: now)
        try check(reading.pending == 1 && reading.days.last! == 7, "Second tool still waiting")
        try append(b, event(now, "custom_tool_call_output", call: "two"))
        reading = await meter.measure(at: now)
        try check(reading.active == 2 && reading.pending == 0, "Both calls finished")
        try append(a, event(now, "task_complete") + usage(now, 18, 2))
        reading = await meter.measure(at: now)
        try check(reading.active == 1 && reading.clients == ["T3 Code"], "Late token reopened finished turn")
        reading = await meter.measure(at: now.addingTimeInterval(900))
        try check(reading.active + reading.pending == 0 && reading.latest == now, "Idle timeout")
        reading = await meter.measure(at: day(1))
        try check(reading.days == [nil, 3, 0, 8, 3, 9, nil], "Midnight with unchanged files")

        try fm.removeItem(at: a)
        try write(b, meta("b2", "not-orca") + event(now, "user_message") + usage(now, 2))
        let next = usage(now, 9)
        try append(b, String(next.prefix(15)))
        reading = await meter.measure(at: now)
        try check(reading.days == [nil, nil, nil, nil, nil, nil, 2] && reading.clients.isEmpty, "Truncate")
        try append(b, String(next.dropFirst(15).dropLast()))
        reading = await meter.measure(at: now)
        try check(reading.days.last! == 9, "Partial JSON and missing newline")
        try append(b, "\n" + event(now, "turn_aborted"))
        reading = await meter.measure(at: now)
        try check(reading.active + reading.pending == 0 && reading.days.last! == 9, "Abort or repeated read")

        let giant = String(repeating: "x", count: 2 * 1024 * 1024)
        try write(b, meta("c", "unknown") + giant + "\n" + usage(now, 120, 4))
        reading = await meter.measure(at: now)
        try check(reading.days.last! == 4, "Rewrite and oversized record")
        try fm.createSymbolicLink(at: a, withDestinationURL: b)
        try fm.removeItem(at: b)
        reading = await meter.measure(at: now)
        try check(reading.days == blank && reading.latest == nil, "Stale data after deletion")

        let archive = folder.appendingPathComponent("2019/03/02", isDirectory: true)
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        let resumed = archive.appendingPathComponent("resumed.jsonl")
        try write(resumed, meta("r", "Unknown") + usage(day(-8), 400) + event(day(-8), "task_complete"))
        try fm.setAttributes([.modificationDate: day(-8)], ofItemAtPath: resumed.path)
        let archiveMeter = SessionMeter(directory: folder)
        reading = await archiveMeter.measure(at: now)
        try check(reading.days == blank && reading.latest == day(-8), "Historical latest outside window")
        let tick = usage(today, 405)
        try append(resumed, tick + usage(now, 407) + tick + usage(now, 410))
        reading = await archiveMeter.measure(at: now)
        try check(reading.days.last! == 10, "Resumed old file and out-of-order duplicate")
        try write(b, meta("d", "unknown") + usage(today, nil, 3) + usage(now, 4))
        reading = await archiveMeter.measure(at: now)
        try check(reading.days.last! == 14, "Increment followed by first counter")
        let quota = file("local-window")
        let moment = now.addingTimeInterval(-60)
        let record = row(moment, "event_msg", [
            "type": "token_count",
            "rate_limits": [
                "limit_id": "codex",
                "primary": ["window_minutes": 300, "used_percent": 57.0, "resets_at": now.addingTimeInterval(90).timeIntervalSince1970],
                "secondary": ["window_minutes": 10080, "used_percent": 81, "resets_at": now.addingTimeInterval(7200).timeIntervalSince1970]
            ]
        ])
        try write(quota, meta("q", "unknown") + record)
        let localMeter = SessionMeter(directory: folder)
        let estimate = await localMeter.measure(at: now)
        try check(estimate.recentBudget?.limits.map(\.percent) == [43,19], "Local quota not decoded")
        try check(estimate.recentBudget?.credits == nil, "Quota snapshot must not fabricate credits")
        let afterReset = await localMeter.measure(at: now.addingTimeInterval(100))
        try check(afterReset.recentBudget?.limits.map(\.percent) == [19], "Expired window survived")
        let old = await localMeter.measure(at: now.addingTimeInterval(1801))
        try check(old.recentBudget == nil, "Stale snapshot survived")

        let history = folder.appendingPathComponent("history", isDirectory: true)
        try fm.createDirectory(at: history, withIntermediateDirectories: true)
        let historical = history.appendingPathComponent("past.jsonl")
        let current = history.appendingPathComponent("current.jsonl")
        let duplicate = history.appendingPathComponent("duplicate.jsonl")
        let child = history.appendingPathComponent("child.jsonl")
        let timeline = SessionMeter(directory: history)
        try write(historical, meta("past", "Orca") + usage(day(-112), 100)
                  + usage(day(-111), 130) + usage(day(-10), 131))
        try fm.setAttributes([.modificationDate: day(-10)], ofItemAtPath: historical.path)
        let opening = context(day(-1), "alpha") + usage(day(-1), 10) + usage(today, 18)
        let mainLog = meta("main", "Orca") + opening + context(now, "beta", turn: "other") + usage(now, 21)
        try write(current, mainLog)
        try write(duplicate, mainLog)
        try write(child, meta("fork", "Orca", parent: "main") + opening
                  + context(now, "alpha") + usage(now, 20))
        reading = await timeline.measure(at: now)
        try check(reading.activityDays[0] == 30 && reading.activityDays[1] == nil && reading.activityDays[101] == 1,
                  "Inclusive 112-day window and missing observations")
        try check(reading.days.last! == 13 && reading.leaders == ["alpha": 10, "beta": 3],
                  "Model switch, midnight, copied file or inherited tokens")
        try check(reading.events == [
            UsageEvent(date: today, model: "alpha", tokens: 8),
            UsageEvent(date: now, model: "alpha", tokens: 2),
            UsageEvent(date: now, model: "beta", tokens: 3)
        ], "Today's events should retain only deduplicated increments")
        try append(current, event(now, "task_started") + usage(now, 24) + context(now, "invalid\nname")
                   + usage(now, 29) + context(now, "beta") + usage(now, 34))
        reading = await timeline.measure(at: now)
        try check(reading.leaders == ["alpha": 10, "beta": 8] && reading.activityDays.last! == 26,
                  "Unknown models contribute only to daily totals")
        try check(reading.events.filter { $0.model.isEmpty }.map(\.tokens).reduce(0, +) == 8,
                  "Unknown models need timestamped usage without a fabricated name")
        reading = await timeline.measure(at: day(1))
        try check(reading.leaders.isEmpty && reading.events.isEmpty
                  && reading.activityDays[0] == nil && reading.activityDays[110] == 26,
                  "Rollover did not advance the heatmap or clear the ranking")
        try write(current, meta("changed", "Orca") + usage(day(1), 3))
        reading = await timeline.measure(at: day(1))
        try check(reading.leaders.isEmpty && reading.days.last! == 3, "Old model survived file replacement")
        let differentTurn = row(day(1), "event_msg", [
            "type": "token_count", "turn_id": "unrelated", "info": ["total_token_usage": ["total_tokens": 5]]
        ])
        let labeled = row(day(1), "event_msg", [
            "type": "token_count", "model": "gamma", "info": ["total_token_usage": ["total_tokens": 9]]
        ])
        try write(current, meta("other", "Orca", parent: "main") + context(day(-9), "inherited")
                  + usage(day(1), 3) + context(day(1), "local") + differentTurn + labeled)
        reading = await timeline.measure(at: day(1))
        try check(reading.leaders == ["gamma": 4] && reading.days.last! == 9,
                  "Inherited context, conflicting turn ID or explicit model")

        // Exercise the background path with an archive above the synchronous budget.
        let heavy = history.appendingPathComponent("heavy.jsonl")
        try write(heavy, meta("heavy", "Orca") + String(repeating: giant + "\n", count: 4) + usage(day(-20), 6))
        try fm.setAttributes([.modificationDate: day(-20)], ofItemAtPath: heavy.path)
        let background = SessionMeter(directory: history)
        reading = await background.measure(at: now)
        try check(reading.activityDays[91] == nil && reading.days.last! == 13, "Cold archive blocked recent days")
        for _ in 0..<100 where reading.activityDays[91] == nil {
            try await Task.sleep(for: .milliseconds(10))
            reading = await background.measure(at: now)
        }
        try check(reading.activityDays[91] == 6, "Archive backfill did not reach the next reading")
        let sessions = folder.appendingPathComponent("sessions", isDirectory: true)
        let archived = folder.appendingPathComponent("archived_sessions", isDirectory: true)
        try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
        try fm.createDirectory(at: archived, withIntermediateDirectories: true)
        let archivedOnly = archived.appendingPathComponent("archived-only.jsonl")
        try write(archivedOnly, meta("archived-only", "Orca") + usage(day(-11), 42))
        let combined = SessionMeter(directory: sessions)
        reading = await combined.measure(at: now)
        try check(reading.activityDays[100] == 42, "Missing day recorded only in archived_sessions")
        let livePath = sessions.appendingPathComponent("active.jsonl")
        let savedPath = archived.appendingPathComponent("saved.jsonl")
        let liveLog = meta("shared-id", "Orca") + usage(day(-5), 110) + context(now, "test-model")
            + usage(now, 122, 12) + event(now, "task_started")
        try write(livePath, liveLog)
        try fm.copyItem(at: livePath, to: savedPath)
        reading = await combined.measure(at: now)
        try check(reading.days[1] == 110 && reading.days.last! == 12 && reading.active == 1,
                  "Archive and live copy must not duplicate usage or concurrent status")
        try fm.removeItem(at: livePath)
        reading = await combined.measure(at: now)
        try check(reading.leaders == ["test-model": 12] && reading.days.last! == 12 &&
                  reading.events == [UsageEvent(date: now, model: "test-model", tokens: 12)],
                  "Archiving should retain model usage")
        try check(reading.active == 0, "Archived session should not be active")
        try fm.moveItem(at: savedPath, to: livePath)
        reading = await combined.measure(at: now)
        try check(reading.days.last! == 12 && reading.active == 1, "Unarchive lost usage or status")
        let cutoff = now.addingTimeInterval(0.25)
        let afterCutoff = now.addingTimeInterval(0.5)
        try append(livePath, context(afterCutoff, "test-model") + usage(afterCutoff, 125))
        reading = await combined.measure(at: afterCutoff)
        try check(reading.events.filter { $0.date > cutoff } == [
            UsageEvent(date: afterCutoff, model: "test-model", tokens: 3)
        ], "Increment after an external snapshot needs the original subsecond time")
        let nested = archived.appendingPathComponent("old", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let oldOnly = nested.appendingPathComponent("old.jsonl")
        try write(oldOnly, meta("very-old", "Orca") + usage(day(-111), 31))
        try fm.setAttributes([.modificationDate: day(-111)], ofItemAtPath: oldOnly.path)
        reading = await combined.measure(at: now.addingTimeInterval(61))
        try check(reading.activityDays.first! == 31 && reading.activityDays[100] == 42,
                  "Nested archive entries missing after periodic inventory")
        print("SessionMeter synthetic checks OK")
    }
}
