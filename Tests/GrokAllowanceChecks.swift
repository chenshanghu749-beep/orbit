import Foundation

@main struct GrokAllowanceChecks {
    static func main() async throws {
        let now = try Date("2026-06-10T12:00:00Z", strategy: .iso8601)
        let future = "2026-06-13T00:00:00.000Z"
        func read(_ snippet: String) -> Allowance? {
            GrokAllowance.decodePlan(Data(snippet.utf8), now: now)?.limits.first
        }
        let sample = #"{"status":"ok","period":"weekly","usedPercent":28.8,"resetsAt":"\#(future)","partialFailure":null}"#
        let weekly = read(sample)
        precondition(weekly?.minutes == 10080 && weekly?.percent == 71 && weekly?.renews != nil)
        for unusable in ["-0.1","100.01","true","false","null","\"29\""] {
            precondition(read(sample.replacingOccurrences(of: "28.8", with: unusable)) == nil)
        }
        precondition(read(sample.replacingOccurrences(of: "28.8", with: "0"))?.percent == 100)
        precondition(read(sample.replacingOccurrences(of: "28.8", with: "100"))?.percent == 0)
        for wrong in [sample.replacingOccurrences(of: "weekly", with: "unknown"),
                      sample.replacingOccurrences(of: "null", with: "\"incomplete\""),
                      sample.replacingOccurrences(of: "partialFailure", with: "other"),
                      sample.replacingOccurrences(of: "ok", with: "modelEndpoint"),
                      sample.replacingOccurrences(of: future, with: "2026-06-01T00:00:00Z"),
                      #"{"session":{"totalTokens":125}}"#] {
            precondition(read(wrong) == nil)
        }
        let billing = #"{"id":2,"result":{"config":{"creditUsagePercent":87,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","start":"2026-06-06T00:00:00Z","end":"\#(future)"},"prepaidBalance":{"val":900}}}}"#
        let quota = GrokAllowance.decodeBilling(Data(billing.utf8), now: now)
        precondition(quota?.limits.first?.percent == 13 && quota?.source == "Grok Build" && quota?.credits == nil)
        let balance = billing.replacingOccurrences(of: "creditUsagePercent", with: "contextTokensUsed")
        precondition(GrokAllowance.decodeBilling(Data(balance.utf8), now: now) == nil)
        let monthly = #"{"result":{"billingCycle":{"billingPeriodStart":"2026-06-01T00:00:00Z","billingPeriodEnd":"2026-07-01T00:00:00Z"},"monthlyLimit":{"val":4000},"usage":{"totalUsed":{"val":1200}}}}"#
        let month = GrokAllowance.decodeBilling(Data(monthly.utf8), now: now)?.limits.first
        precondition(month?.minutes == 30 * 1440 && month?.percent == 70)

        let sessionOnly = try GrokDashboard.interpret("No active session. 93% Context. Weekly 80% used")
        precondition(sessionOnly == nil)
        let rendered = GrokDashboard.plain(Data("\u{1b}[2JUsage limit\u{1b}[3;5HWeekly 35% used".utf8))
        let ratio = try GrokDashboard.interpret(rendered)
        precondition(ratio?.limits.first?.percent == 65)
        do {
            _ = try GrokDashboard.interpret("✗ /usage requires SuperGrok: upgrade")
            preconditionFailure("Must not return a free plan as 0% or 100%")
        } catch GrokAllowance.Issue.subscription {}
        precondition(!GrokDashboard.ready("Do you trust this directory? Yes, proceed"))
        precondition(!GrokDashboard.recognized("Send a message /usage"))
        precondition(GrokDashboard.recognized("Dashboard ❯ /usage View usage"))
        let caret = "\u{1b}[40;14H"
        for input in ["  ", " /usage "] {
            precondition(GrokDashboard.completedCommand(Data((input + caret).utf8)))
        }
        for input in ["/usage manage" + caret, "unrelated" + caret, "/usage", "yes" + caret] {
            precondition(!GrokDashboard.completedCommand(Data(input.utf8)))
        }
        let fm = FileManager.default
        let home = fm.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let folder = home.appending(path: "Example project")
        let trust = home.appending(path: ".grok/trusted_folders.toml")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.createDirectory(at: trust.deletingLastPathComponent(), withIntermediateDirectories: true)
        for flag in ["false","true"] {
            try "[folders.\"\(folder.path)\"]\ntrusted = \(flag)\n".write(to: trust, atomically: true, encoding: .utf8)
            precondition(GrokDashboard.trustedDirectory(home: home)?.path == (flag == "true" ? folder.path : nil))
        }
        print("PASS  Grok Build plan, billing periods, expired windows, trust prompts and subscription limits")
        if CommandLine.arguments.contains("--live") {
            do {
                let plan = try await GrokAllowance.read()
                print("Grok Build remaining quota returned",plan.limits.count,"window(s)")
            } catch GrokAllowance.Issue.subscription {
                print("Grok Build dashboard confirmed /usage requires SuperGrok")
            } catch {
                print("Grok Build unavailable", error.localizedDescription)
                exit(1)
            }
        }
    }
}
