import Foundation

/// Opt-in, account-wide counters for the Cursor CLI login. The widget receives
/// only the same Budget and daily totals as for other providers.
struct CursorUsage: Sendable {
    let budget: Budget?
    let day: Date
    let today: UsageSlice?

    enum Issue: String, LocalizedError {
        case login = "请运行 cursor-agent login"
        case unavailable = "无法查询 Cursor 用量"
        case noPlan = "未返回套餐额度"
        var errorDescription: String? { rawValue }
    }

    static func read() async throws -> Self {
        let args = ["find-generic-password", "-s", "cursor-access-token", "-a", "cursor-user", "-w"]
        let bytes: Data
        do { bytes = try await AllowanceProbe.run("security", args, timeout: .seconds(30)) }
        catch AllowanceProbe.Failure.failed { throw Issue.login }
        guard let token = String(data: bytes, encoding: .utf8)?.trimmingCharacters(in: .newlines),
              (1...16384).contains(token.utf8.count), token.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw Issue.login }
        return try await read(token: token, now: Date()) { request in
            try await ReaderHTTP.fetch(request, byteLimit: 1024 * 1024)
        }
    }

    typealias Fetch = @Sendable (URLRequest) async throws -> (status: Int, data: Data)

    static func read(token: String, now: Date, fetch: Fetch) async throws -> Self {
        func query(_ method: String, _ body: [String: String]) async throws -> Data {
            try Task.checkCancellation()
            let url = URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/\(method)")!
            var request = URLRequest(url: url, timeoutInterval: 5)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
            request.setValue("cli", forHTTPHeaderField: "x-cursor-client-type")
            request.httpBody = try JSONEncoder().encode(body)
            let response = try await fetch(request)
            if response.status == 401 { throw Issue.login }
            guard response.status == 200 else { throw Issue.unavailable }
            return response.data
        }

        let period = try await query("GetCurrentPeriodUsage", [:])
        let budget = decodeBudget(period, now: now)
        let day = Calendar.current.startOfDay(for: now)
        // Daily statistics can be unavailable even when the plan is readable.
        let daily = try? await query("GetAggregatedUsageEvents", [
            "startDate": String(Int(day.timeIntervalSince1970 * 1000)),
            "endDate": String(Int(now.timeIntervalSince1970 * 1000))
        ])
        try Task.checkCancellation()
        return Self(budget: budget, day: day, today: daily.flatMap { decodeToday($0, day: day) })
    }

    // Connect JSON encodes int64s as decimal strings, but also accepts numbers.
    private struct Counter: Decodable {
        let value: Int
        init(from decoder: Decoder) throws {
            let field = try decoder.singleValueContainer()
            if let text = try? field.decode(String.self), let number = Int(text) { value = number }
            else { value = try field.decode(Int.self) }
        }
    }

    private struct Period: Decodable {
        struct Plan: Decodable {
            let totalPercentUsed: Double?
            let includedSpend, limit: Counter?
        }
        let billingCycleStart, billingCycleEnd: Counter
        let planUsage: Plan
    }

    static func decodeBudget(_ bytes: Data, now: Date) -> Budget? {
        guard let period = try? JSONDecoder().decode(Period.self, from: bytes) else { return nil }
        let start = Date(timeIntervalSince1970: Double(period.billingCycleStart.value) / 1000)
        let end = Date(timeIntervalSince1970: Double(period.billingCycleEnd.value) / 1000)
        let minutes = Int((end.timeIntervalSince(start) / 60).rounded())
        guard start <= now, now < end, (1...366 * 1440).contains(minutes) else { return nil }

        // A plan percentage is authoritative. Exclude bonuses and on-demand spend.
        let plan = period.planUsage
        let used: Double
        if let percent = plan.totalPercentUsed { used = percent }
        else if let included = plan.includedSpend?.value, let limit = plan.limit?.value, limit > 0 {
            used = 100 * Double(included) / Double(limit)
        } else { return nil }
        guard (0...100).contains(used) else { return nil }
        let window = Allowance(minutes: minutes, percent: Int((100 - used).rounded()), renews: end)
        return Budget(source: "Cursor", tier: nil, limits: [window], credits: nil, activity: nil)
    }

    private struct Daily: Decodable {
        struct Model: Decodable {
            let modelIntent: String?
            let inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens: Counter?
        }
        let startDate: Counter?
        let totalInputTokens, totalOutputTokens, totalCacheReadTokens, totalCacheWriteTokens: Counter?
        let aggregations: [Model]?
    }

    static func decodeToday(_ bytes: Data, day: Date) -> UsageSlice? {
        guard let daily = try? JSONDecoder().decode(Daily.self, from: bytes) else { return nil }
        if let start = daily.startDate, start.value != Int(day.timeIntervalSince1970 * 1000) { return nil }
        let cap = Int.max / 4096
        func sum(_ fields: [Counter?]) -> Int? {
            var result = 0
            for case let field? in fields {
                guard (0...cap - result).contains(field.value) else { return nil }
                result += field.value
            }
            return result
        }
        var usage = UsageSlice(days: Array(repeating: nil, count: 112))
        var grouped = 0
        for row in daily.aggregations ?? [] {
            guard let count = sum([row.inputTokens, row.outputTokens, row.cacheReadTokens, row.cacheWriteTokens]),
                  count <= cap - grouped else { return nil }
            grouped += count
            if let name = row.modelIntent, !name.isEmpty, name.utf8.count <= 128,
               name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.:/+".contains($0)) }) {
                usage.leaders[name, default: 0] += count
            }
        }
        // Totals and per-model rows describe the same traffic.
        let totals = [daily.totalInputTokens, daily.totalOutputTokens, daily.totalCacheReadTokens, daily.totalCacheWriteTokens]
        guard let total = sum(totals) else { return nil }
        let count = totals.allSatisfy { $0 == nil } ? grouped : total
        guard count > 0 else { return nil }
        if grouped > count { usage.leaders.removeAll() }
        usage.days[111] = count
        return usage
    }
}
