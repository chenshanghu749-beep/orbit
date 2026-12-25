import Foundation
import Darwin

/// The plan allowance is independent of the context window and per-turn usage.
/// Both machine-readable paths use the already signed-in Grok CLI.
enum GrokAllowance {
    enum Issue: String, LocalizedError {
        case subscription = "需 SuperGrok 才能查看"
        case team = "额度由团队管理"
        case unavailable = "未获取到套餐额度"
        case noFolder = "请先在受信任目录启动 Grok"
        var errorDescription: String? { rawValue }
    }

    private struct Plan: Decodable {
        let status: String
        let period: String?
        let usedPercent: Double?
        let resetsAt: String?
        let partialFailure: String?
    }

    private struct Billing: Decodable {
        struct Result: Decodable {
            struct Config: Decodable {
                struct Period: Decodable { let type: String; let start: String?; let end: String? }
                let currentPeriod: Period?
                let creditUsagePercent: Double?
            }
            struct Units: Decodable { let val: Double }
            struct Cycle: Decodable { let billingPeriodStart: String?; let billingPeriodEnd: String }
            struct Usage: Decodable { let totalUsed: Units }
            let config: Config?
            let monthlyLimit: Units?
            let billingCycle: Cycle?
            let usage: Usage?
        }
        let result: Result
    }

    static func read() async throws -> Budget {
        let cli = try AllowanceProbe.command("grok")
        do {
            let result = try await AllowanceProbe.run("grok", ["usage", "--json"], timeout: .seconds(12))
            if String(decoding: result.prefix(200), as: UTF8.self).contains("Usage limits are managed by your team") {
                throw Issue.team
            }
            if let budget = decodePlan(result) { return budget }
        } catch Issue.team { throw Issue.team }
        catch { try Task.checkCancellation() }

        let initialize = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{},"clientInfo":{"name":"orbit","version":"0.8.5"}}}"# + "\n"
        let billing = #"{"jsonrpc":"2.0","id":2,"method":"_x.ai/billing","params":{}}"# + "\n"
        if let reply = try? await AllowanceProbe.run("grok", ["agent", "stdio"], rpc: initialize,
                                                     timeout: .seconds(16), afterInitialize: billing),
           let budget = decodeBilling(reply) { return budget }
        try Task.checkCancellation()
        return try await GrokDashboard.query(executable: cli.0, environment: cli.1)
    }

    private static func instant(_ value: String?) -> Date? {
        guard let value else { return nil }
        return (try? Date(value, strategy: .iso8601)) ??
            (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    private static func budget(period: String, used: Double, start: String? = nil, reset: String?,
                               now: Date) -> Budget? {
        guard used.isFinite, (0...100).contains(used) else { return nil }
        let end = instant(reset)
        if let start, (instant(start) ?? .distantFuture) > now { return nil }
        if reset != nil, (end ?? .distantPast) <= now { return nil }
        let minutes: Int
        switch period.lowercased() {
        case "weekly", "usage_period_type_weekly": minutes = 10080
        case "daily", "usage_period_type_daily": minutes = 1440
        case "monthly", "usage_period_type_monthly":
            guard let beginning = instant(start), let end else { return nil }
            let days = Int((end.timeIntervalSince(beginning) / 86400).rounded())
            guard (28...31).contains(days) else { return nil }
            minutes = days * 1440
        default: return nil
        }
        return Budget(source: "Grok Build", tier: nil,
                      limits: [Allowance(minutes: minutes, percent: Int((100 - used).rounded()), renews: end)],
                      credits: nil, activity: nil)
    }

    static func decodePlan(_ data: Data, now: Date = Date()) -> Budget? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["partialFailure"] is NSNull,
              let plan = try? JSONDecoder().decode(Plan.self, from: data),
              plan.status == "ok", let period = plan.period, let used = plan.usedPercent else { return nil }
        return budget(period: period, used: used, reset: plan.resetsAt, now: now)
    }

    static func decodeBilling(_ data: Data, now: Date = Date()) -> Budget? {
        guard let result = try? JSONDecoder().decode(Billing.self, from: data).result else { return nil }
        if let config = result.config {
            guard let used = config.creditUsagePercent, let window = config.currentPeriod else { return nil }
            return budget(period: window.type, used: used, start: window.start, reset: window.end, now: now)
        }
        guard let limit = result.monthlyLimit?.val, limit > 0, let usage = result.usage?.totalUsed.val,
              let cycle = result.billingCycle else { return nil }
        return budget(period: "monthly", used: usage / limit * 100, start: cycle.billingPeriodStart,
                      reset: cycle.billingPeriodEnd, now: now)
    }
}
