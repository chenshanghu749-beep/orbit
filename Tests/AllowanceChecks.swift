import Foundation

@main
struct AllowanceChecks {
    static func main() async throws {
        try fixtures()
        try await subprocesses()
        print("额度解析与子进程测试通过")
        if CommandLine.arguments.contains("--live") {
            async let codex = AllowanceProbe.codex()
            async let agy = AllowanceProbe.antigravity()
            var failed = false
            do {
                let results = try await codex
                guard results.count == 1, !results[0].limits.isEmpty else {
                    throw AllowanceProbe.Failure.noAllowance
                }
                print("Codex 实测通过，重置次数字段\(results[0].credits == nil ? "缺失" : "可用")")
            } catch {
                failed = true
                print("Codex 查询失败，\(error.localizedDescription)")
            }
            do {
                let results = try await agy
                guard !results.isEmpty, results.allSatisfy({ $0.limits.map(\.minutes) == [300, 10080] }) else {
                    throw AllowanceProbe.Failure.noAllowance
                }
                print("Antigravity 实测通过，最近活动时间\(results.first?.activity == nil ? "缺失" : "可用")")
            } catch {
                failed = true
                print("Antigravity 查询失败，\(error.localizedDescription)")
            }
            if failed { exit(1) }
        }
    }

    static func fixtures() throws {
        let codex = Data("""
        {"result":{"rateLimits":{"primary":{"usedPercent":43,"windowDurationMins":300,"resetsAt":1800000000},
        "secondary":{"usedPercent":100,"windowDurationMins":10080},"credits":{"balance":"987"}},
        "rateLimitResetCredits":{"availableCount":0}}}
        """.utf8)
        let c = try AllowanceProbe.decodeCodex(codex)
        precondition(c == [Budget(source: "Codex", tier: nil, limits: [
            Allowance(minutes: 300, percent: 57, renews: Date(timeIntervalSince1970: 1800000000)),
            Allowance(minutes: 10080, percent: 0, renews: nil)
        ], credits: 0, activity: nil)])

        let weekly = Data("""
        {"result":{"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":0,"windowDurationMins":10080},
        "secondary":null,"credits":{"balance":"987"}}}}}
        """.utf8)
        let partial = try AllowanceProbe.decodeCodex(weekly)
        precondition(partial[0].credits == nil)
        precondition(partial[0].limits == [Allowance(minutes: 10080, percent: 100, renews: nil)])
        precondition((try? AllowanceProbe.decodeCodex(Data(#"{"result":{"rateLimits":{}}}"#.utf8))) == nil)

        let history = Data("""
        ID                                    SIZE      MODIFIED          STATUS  TITLE
        40000000-0000-0000-0000-000000000001  10.1 KB   2025-01-01 02:03  done    2099-06-06 12:12
        40000000-0000-0000-0000-000000000002  15.0 KB   2025-01-05 08:09  done    —
        40000000-0000-0000-0000-000000000003  1.2 MB    2025-01-04 13:05  done    —
        """.utf8)
        let activity = AllowanceProbe.lastActivity(history)
        precondition(activity == ISO8601DateFormatter().date(from: "2025-01-05T08:09:00Z"))
        precondition(AllowanceProbe.lastActivity(Data()) == nil)

        let usage = Data("""
        {"command":{"data":{"groups":[
        {"name":"Gemini Models","buckets":[
          {"window":"weekly","remaining_fraction":0.238,"reset_time":"2025-01-06T01:00:00.000Z"},
          {"window":"5h","remaining_fraction":0,"reset_time":"2025-01-05T08:09:00Z"}]},
        {"name":"Claude and GPT models","buckets":[
          {"window":"weekly","remaining_fraction":1},{"window":"5h"},{"window":"other","remaining_fraction":1}]}
        ]}}}
        """.utf8)
        let groups = try AllowanceProbe.decodeAntigravity(usage, activity: activity)
        precondition(groups == [
            Budget(source: "Antigravity", tier: "Gemini", limits: [
                Allowance(minutes: 300, percent: 0, renews: activity),
                Allowance(minutes: 10080, percent: 24, renews: ISO8601DateFormatter().date(from: "2025-01-06T01:00:00Z"))
            ], credits: nil, activity: activity),
            Budget(source: "Antigravity", tier: "Claude + GPT", limits: [
                Allowance(minutes: 10080, percent: 100, renews: nil)
            ], credits: nil, activity: activity)
        ])
        precondition((try? AllowanceProbe.decodeAntigravity(Data(), activity: nil)) == nil)
    }

    static func subprocesses() async throws {
        // Fail the suite even if the cancelled task never returns from cleanup.
        let watchdog = DispatchWorkItem { fatalError("额度查询子进程清理超时") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 6, execute: watchdog)
        defer { watchdog.cancel() }
        let script = #"read -r message; printf '{"id":1}\n{"method":"test"}\n{"id":2}\n'"#
        let response = try await AllowanceProbe.run("sh", ["-c", script], rpc: "test\n", timeout: .seconds(2))
        precondition(String(decoding: response, as: UTF8.self) == #"{"id":2}"#)
        let start = ContinuousClock.now
        do {
            _ = try await AllowanceProbe.run("sh", ["-c", "trap '' TERM; exec sleep 10"],
                                             timeout: .milliseconds(100))
            preconditionFailure("超时未生效")
        } catch AllowanceProbe.Failure.timedOut {
            precondition(start.duration(to: .now) < .seconds(2))
        }
        let pending = Task { try await AllowanceProbe.run("sleep", ["10"]) }
        try await Task.sleep(for: .milliseconds(100))
        let cancelled = ContinuousClock.now
        pending.cancel()
        do {
            _ = try await pending.value
            preconditionFailure("取消未生效")
        } catch is CancellationError {
            precondition(cancelled.duration(to: .now) < .seconds(2))
        }
    }
}
