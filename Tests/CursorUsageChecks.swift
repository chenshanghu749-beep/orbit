import Foundation

@main
struct CursorUsageChecks {
    static func main() async throws {
        let (keychain, environment) = try AllowanceProbe.command("security")
        precondition(keychain.path == "/usr/bin/security" && environment.isEmpty)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let start = Calendar.current.startOfDay(for: now)
        let period = Data("""
        {"billingCycleStart":"1799913600000","billingCycleEnd":"1802505600000",
         "planUsage":{"totalPercentUsed":37.2,"totalSpend":9000,"includedSpend":900,"limit":1000},
         "spendLimitUsage":{"individualUsed":68,"individualLimit":100}}
        """.utf8)
        let daily = Data("""
        {"aggregations":[{"modelIntent":"model-a","inputTokens":"10","outputTokens":4,"cacheReadTokens":"25"},
                         {"modelIntent":"model-a","cacheWriteTokens":"3"},{"inputTokens":"5"}],
         "totalInputTokens":"15","totalOutputTokens":"4","totalCacheReadTokens":25,"totalCacheWriteTokens":"3"}
        """.utf8)
        let usage = try await CursorUsage.read(token: "fixture", now: now) { request in
            precondition(request.httpMethod == "POST" && request.timeoutInterval <= 10)
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
            precondition(request.value(forHTTPHeaderField: "Connect-Protocol-Version") == "1")
            let base = "https://api2.cursor.sh/aiserver.v1.DashboardService/"
            let body = try JSONDecoder().decode([String: String].self, from: request.httpBody!)
            if request.url?.absoluteString == base + "GetCurrentPeriodUsage" {
                precondition(body.isEmpty)
                return (200, period)
            }
            precondition(request.url?.absoluteString == base + "GetAggregatedUsageEvents")
            precondition(body == ["startDate": String(Int(start.timeIntervalSince1970 * 1000)),
                                  "endDate": "1800000000000"])
            return (200, daily)
        }
        let window = Allowance(minutes: 43200, percent: 63, renews: Date(timeIntervalSince1970: 1_802_505_600))
        precondition(usage.budget == Budget(source: "Grok Build", tier: nil, limits: [window], credits: nil, activity: nil))
        precondition(usage.day == start && usage.today?.days.count == 112 && usage.today?.days[111] == 47)
        precondition(usage.today?.leaders == ["model-a": 42] && usage.today?.events.isEmpty == true)
        var history = UsageHistory()
        history.clients["cursor"] = usage.today
        precondition(history.merged(with: ["cursor": usage.today!]).perClient["cursor"] == 47)

        func quota(_ plan: String, at date: Date = now) -> Int? {
            let data = Data("""
            {"billingCycleStart":1799913600000,"billingCycleEnd":1802505600000,"planUsage":\(plan)}
            """.utf8)
            return CursorUsage.decodeBudget(data, now: date)?.limits.first?.percent
        }
        precondition(quota(#"{"totalPercentUsed":0}"#) == 100)
        precondition(quota(#"{"totalPercentUsed":100}"#) == 0)
        precondition(quota(#"{"includedSpend":270,"limit":1000,"totalSpend":920}"#) == 73)
        precondition(quota(#"{"totalPercentUsed":37.2,"includedSpend":"900","limit":"1000"}"#) == 63)
        precondition(quota(#"{"includedSpend":"360","limit":"900"}"#) == 60)
        for invalid in ["{}", #"{"totalSpend":100,"limit":200}"#, #"{"totalPercentUsed":-1}"#,
                        #"{"totalPercentUsed":101}"#, #"{"includedSpend":1,"limit":0}"#] {
            precondition(quota(invalid) == nil)
        }
        precondition(quota(#"{"totalPercentUsed":10}"#, at: window.renews!) == nil)
        precondition(quota(#"{"totalPercentUsed":10}"#, at: now.addingTimeInterval(-86401)) == nil)
        for invalid in ["{}", #"{"totalInputTokens":-1}"#, #"{"totalOutputTokens":"bad"}"#,
                        #"{"aggregations":[{"inputTokens":"9223372036854775807"}]}"#] {
            precondition(CursorUsage.decodeToday(Data(invalid.utf8), day: start) == nil)
        }
        let conflict = Data(#"{"totalInputTokens":"12","aggregations":[{"modelIntent":"a","inputTokens":32}]}"#.utf8)
        let total = CursorUsage.decodeToday(conflict, day: start)
        precondition(total?.days[111] == 12 && total?.leaders.isEmpty == true)
        let grouped = Data(#"{"aggregations":[{"modelIntent":"a","outputTokens":"32"}]}"#.utf8)
        precondition(CursorUsage.decodeToday(grouped, day: start)?.days[111] == 32)
        let wrongDay = Data(#"{"startDate":"1600000000000","totalInputTokens":"20"}"#.utf8)
        precondition(CursorUsage.decodeToday(wrongDay, day: start) == nil)
        let standalone = try await CursorUsage.read(token: "fixture", now: now) { request in
            (200, request.url?.lastPathComponent == "GetCurrentPeriodUsage" ? Data("{}".utf8) : daily)
        }
        precondition(standalone.budget == nil && standalone.today == usage.today)
        let partial = try await CursorUsage.read(token: "fixture", now: now) { request in
            if request.url?.lastPathComponent == "GetCurrentPeriodUsage" { return (200, period) }
            throw URLError(.timedOut)
        }
        precondition(partial.budget == usage.budget && partial.today == nil)
        for code in [302, 401, 403, 429, 500] {
            do {
                _ = try await CursorUsage.read(token: "fixture", now: now) { _ in (code, period) }
                preconditionFailure("Accepted HTTP \(code)")
            } catch let issue as CursorUsage.Issue {
                precondition((issue == .login) == (code == 401))
            }
        }
        print("PASS  Cursor allowance, daily tokens, calendar overlap and request failures")
        if CommandLine.arguments.contains("--live") {
            do {
                let result = try await CursorUsage.read()
                print("Cursor quota \(result.budget != nil), today's usage \(result.today != nil)")
            } catch {
                print((error as? CursorUsage.Issue ?? .unavailable).rawValue)
                exit(1)
            }
        }
    }
}
