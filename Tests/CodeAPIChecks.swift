import Foundation

@main
struct CodeAPIChecks {
    private static let token = "fixture-only-key"

    private static func rejection(_ issue: CodeAPIBalance.Issue, _ operation: @Sendable () async throws -> CodeAPIBalance.Amount) async {
        do {
            _ = try await operation()
            preconditionFailure("Unexpected CodeAPI success")
        } catch let failure as CodeAPIBalance.Issue {
            precondition(failure == issue && !failure.localizedDescription.contains(token))
        } catch { preconditionFailure("Leaked underlying CodeAPI error") }
    }

    static func main() async throws {
        for raw in [token, "  \(token)  ", "Bearer \(token)", "bearer  \(token)  "] {
            let parsed = try CodeAPIBalance.normalize(raw)
            precondition(parsed == token)
        }
        for raw in ["", "   ", "Bearer ", "bad key", "中文", "\(token)\n", "\t\(token)", "a\u{0}b",
                    "\(token)\r\nX-Test: bad", "\(token)\u{7f}", String(repeating: "a", count: 4097)] {
            await rejection(.invalidKey) {
                try await CodeAPIBalance.query(raw) { _ in preconditionFailure("Invalid key sent") }
            }
        }

        for (body, expected) in [
            (#"{"isValid":true,"balance":1234.56,"remaining":12,"quota":25,"unit":"USD"}"#, "1234.56"),
            (#"{"isValid":true,"balance":null,"remaining":" 0.00250 ","quota":100,"unit":"usd"}"#, "0.0025"),
            (#"{"quota":"2.5e1","unit":"$"}"#, "25"),
            (#"{"balance":0,"remaining":42,"error":null}"#, "0"),
            (#"{"balance":17,"data":null}"#, "17"),
            (#"{"balance":"-3.75","success":true,"code":200}"#, "-3.75")
        ] {
            let result = try await CodeAPIBalance.query("  \(token) ") { request in
                precondition(request.url?.absoluteString == "https://codeapi.nexita.net/v1/usage")
                precondition(request.httpMethod == "GET" && request.httpBody == nil)
                precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
                precondition(request.value(forHTTPHeaderField: "Accept") == "application/json")
                precondition(request.cachePolicy == .reloadIgnoringLocalCacheData && request.timeoutInterval <= 5)
                return (200, Data(body.utf8))
            }
            precondition(result.value == Decimal(string: expected, locale: Locale(identifier: "en_US_POSIX")))
            precondition(result.currency == "USD")
        }
        precondition(CodeAPIBalance.text(0) == "$0.00")
        precondition(CodeAPIBalance.text(1234567 / Decimal(1000)) == "$1234.57")
        precondition(CodeAPIBalance.text(1005 / Decimal(1000)) == "$1.01")
        precondition(CodeAPIBalance.text(.nan) == "—")

        for status in [204, 302, 401, 403, 429, 500] {
            await rejection([401, 403].contains(status) ? .unauthorized : .unavailable) {
                try await CodeAPIBalance.query(token) { _ in (status, Data(#"{"balance":42}"#.utf8)) }
            }
        }
        await rejection(.unauthorized) {
            try await CodeAPIBalance.query(token) { _ in (200, Data(#"{"isValid":false,"balance":42}"#.utf8)) }
        }
        for body in ["{}", "[]", "null", "invalid", #"{"balance":true}"#, #"{"remaining":false}"#,
                     #"{"balance":"1USD"}"#, #"{"balance":"NaN"}"#, #"{"quota":"INF"}"#,
                     #"{"balance":1e999}"#, #"{"balance":"1e999"}"#, #"{"balance":null}"#,
                     #"{"balance":true,"remaining":42}"#, #"{"unit":"tokens","balance":17}"#,
                     #"{"success":false,"balance":20}"#, #"{"isValid":"false","balance":12}"#,
                     #"{"code":403,"balance":9}"#, #"{"error":{"message":"fixture-only-key"},"balance":99}"#] {
            await rejection(.response) {
                try await CodeAPIBalance.query(token) { _ in (200, Data(body.utf8)) }
            }
        }
        await rejection(.unavailable) {
            try await CodeAPIBalance.query(token) { _ in
                throw NSError(domain: token, code: -1, userInfo: [NSLocalizedDescriptionKey: token])
            }
        }
        do {
            _ = try await CodeAPIBalance.query(token) { _ in throw CancellationError() }
            preconditionFailure("Ignored cancellation")
        } catch is CancellationError {}
        let url = "https://payments.example.org:8443/account/balance"
        for endpoint in ["", "https://", "ftp://example.org", "http://example.org/account/balance",
                         "https://staff:password@example.org", "https://example.org/api?key=secret",
                         "https://example.org:70000", "https://example.org/\r\n", "https://example.org/#secret"] {
            await rejection(.endpoint) {
                try await CodeAPIBalance.query(token, endpoint: endpoint) { _ in preconditionFailure("Sent key") }
            }
        }
        for (body, value, code) in [
            (#"{"data":{"balance":"3.25","currency":"CNY"}}"#, "3.25", "CNY"),
            (#"{"result":{"available_balance":"7.50"}}"#, "7.5", "USD"),
            (#"{"unit":"EUR","data":{"remaining":9}}"#, "9", "EUR"),
            (#"{"data":{"total_credits":36.12,"total_usage":"3.34"}}"#, "32.78", "USD"),
            (#"{"balance_infos":[{"currency":"CNY","total_balance":"64.20"}]}"#, "64.2", "CNY")
        ] {
            let amount = try await CodeAPIBalance.query(token, endpoint: url) { request in
                precondition(request.url?.absoluteString == url)
                precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
                return (200, Data(body.utf8))
            }
            precondition(amount.value == Decimal(string: value) && amount.currency == code)
        }
        for invalid in [#"{"quota":1500}"#, #"{"data":{"balance":12,"currency":"credits"}}"#,
                        #"{"currency":"USD","data":{"balance":12,"unit":"CNY"}}"#,
                        #"{"success":false,"data":{"balance":12}}"#, #"{"data":{"total_credits":20}}"#,
                        #"{"balance_infos":[{"currency":"USD","total_balance":3},{"currency":"CNY","total_balance":1}]}"#] {
            await rejection(.response) {
                try await CodeAPIBalance.query(token, endpoint: url) { _ in (200, Data(invalid.utf8)) }
            }
        }
        print("PASS  HTTPS provider requests, key validation, currency handling, errors and cancellation")
    }
}
