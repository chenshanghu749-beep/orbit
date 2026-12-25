import Foundation
import Security

/// Keys for balance services are unrelated to the active Agent logins.
enum CodeAPIBalance {
    static let preset = "https://codeapi.nexita.net/v1/usage"

    struct Amount: Equatable, Sendable {
        let value: Decimal
        let currency: String
    }

    enum Issue: String, LocalizedError {
        case invalidKey = "请检查密钥格式。"
        case endpoint = "请输入完整的 HTTPS 余额接口地址，不含账号、查询参数或片段。"
        case unauthorized = "密钥无效或无权查询余额。"
        case unavailable = "无法访问余额接口，请检查地址或稍后重试。"
        case response = "未识别到有效的账户余额，请检查接口返回格式和币种。"
        case keychain = "无法访问 Orbit 的登录钥匙串项目。"
        var errorDescription: String? { rawValue }
    }

    static func normalize(_ raw: String) throws -> String {
        // Reject control characters before trimming, including pasted header lines.
        guard raw.utf8.count <= 4096, raw.utf8.allSatisfy({ (32...126).contains($0) }) else {
            throw Issue.invalidKey
        }
        var key = raw.trimmingCharacters(in: .whitespaces)
        if key.lowercased().hasPrefix("bearer ") {
            key = String(key.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        }
        guard !key.isEmpty, !key.contains(" "), key.lowercased() != "bearer" else { throw Issue.invalidKey }
        return key
    }

    static func address(_ raw: String) throws -> URL {
        guard raw.utf8.count <= 1024,
              let url = URL(string: raw, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              (1...65535).contains(url.port ?? 443) else { throw Issue.endpoint }
        return url
    }

    static func text(_ amount: Decimal, currency: String = "USD") -> String {
        guard amount.isFinite else { return "—" }
        return amount.formatted(.currency(code: currency).locale(Locale(identifier: "en_US"))
            .grouping(.never).rounded(rule: .toNearestOrAwayFromZero))
    }

    typealias Fetch = @Sendable (URLRequest) async throws -> (status: Int, data: Data)

    static func query(_ key: String, endpoint: String = preset,
                      fetch: Fetch = { try await ReaderHTTP.fetch($0, byteLimit: 1024 * 1024) }) async throws -> Amount {
        try Task.checkCancellation()
        let token = try normalize(key)
        let url = try address(endpoint)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let result: (status: Int, data: Data)
        do { result = try await fetch(request) }
        catch is CancellationError { throw CancellationError() }
        catch {
            try Task.checkCancellation()
            throw Issue.unavailable
        }
        try Task.checkCancellation()
        if result.status == 401 || result.status == 403 { throw Issue.unauthorized }
        guard result.status == 200 else { throw Issue.unavailable }
        do {
            let usage = try JSONDecoder().decode(Usage.self, from: result.data)
            // Only CodeAPI is known to use a unitless quota as a dollar balance.
            guard !usage.unitlessQuota || endpoint == preset else { throw Issue.response }
            return usage.amount
        } catch let issue as Issue { throw issue }
        catch { throw Issue.response }
    }

    private struct Usage: Decodable {
        let amount: Amount
        let unitlessQuota: Bool

        private enum Field: String, CodingKey {
            case isValid, success, error, code, unit, currency, balance, remaining, quota
            case available_balance, total_balance, total_available, remaining_balance
            case data, result, balance_infos, total_credits, total_usage
        }

        private typealias Fields = KeyedDecodingContainer<Field>

        private static func validate(_ fields: Fields, currency: inout String?) throws {
            if try fields.decodeIfPresent(Bool.self, forKey: .isValid) == false { throw Issue.unauthorized }
            if try fields.decodeIfPresent(Bool.self, forKey: .success) == false { throw Issue.response }
            if fields.contains(.error), try !fields.decodeNil(forKey: .error),
               (try? fields.decode(Bool.self, forKey: .error)) != false { throw Issue.response }
            if fields.contains(.code) {
                let code = (try? fields.decode(Int.self, forKey: .code)).map(String.init)
                    ?? (try? fields.decode(String.self, forKey: .code))
                guard code == "0" || code == "200" else { throw Issue.response }
            }
            for field in [Field.currency, .unit] {
                guard let unit = try fields.decodeIfPresent(String.self, forKey: field)?.uppercased() else { continue }
                let code = ["$": "USD", "US$": "USD", "RMB": "CNY"][unit] ?? unit
                guard Locale.commonISOCurrencyCodes.contains(code), currency == nil || code == currency else {
                    throw Issue.response
                }
                currency = code
            }
        }

        private static func number(_ key: Field, in fields: Fields) throws -> Decimal {
            if let number = try? fields.decode(Decimal.self, forKey: key), number.isFinite { return number }
            let text = try fields.decode(String.self, forKey: key).trimmingCharacters(in: .whitespaces)
            guard text.utf8.count <= 128,
                  text.wholeMatch(of: /-?[0-9]+(\.[0-9]+)?([Ee][+-]?[0-9]+)?/) != nil,
                  let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
                  value.isFinite else { throw Issue.response }
            return value
        }

        init(from decoder: Decoder) throws {
            var fields = try decoder.container(keyedBy: Field.self)
            var currency: String?
            try Self.validate(fields, currency: &currency)
            let amounts: [Field] = [.balance, .remaining_balance, .available_balance, .total_balance,
                                    .total_available, .remaining, .quota]
            if !amounts.contains(where: fields.contains), !fields.contains(.balance_infos),
               let wrapper = [Field.data, .result].first(where: fields.contains) {
                fields = try fields.nestedContainer(keyedBy: Field.self, forKey: wrapper)
                try Self.validate(fields, currency: &currency)
            }
            if fields.contains(.balance_infos) {
                // Do not merge balances in distinct currencies.
                var accounts = try fields.nestedUnkeyedContainer(forKey: .balance_infos)
                guard accounts.count == 1 else { throw Issue.response }
                fields = try accounts.nestedContainer(keyedBy: Field.self)
                try Self.validate(fields, currency: &currency)
                guard currency != nil else { throw Issue.response }
            }
            for field in amounts where fields.contains(field) {
                if try fields.decodeNil(forKey: field) { continue }
                unitlessQuota = (field == .quota || field == .remaining) && currency == nil
                amount = Amount(value: try Self.number(field, in: fields), currency: currency ?? "USD")
                return
            }
            if fields.contains(.total_credits), fields.contains(.total_usage) {
                let remaining = try Self.number(.total_credits, in: fields) - Self.number(.total_usage, in: fields)
                guard remaining.isFinite else { throw Issue.response }
                unitlessQuota = false
                amount = Amount(value: remaining, currency: currency ?? "USD")
                return
            }
            throw Issue.response
        }
    }

    // Retain the original Keychain service for existing CodeAPI credentials.
    // The account supplied by BalanceService also binds each key to its URL.
    private static func item(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.chenshanghu749beep.AgentPulseNext.CodeAPI",
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    static func loadKey(_ account: String) throws -> String? {
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else { throw Issue.keychain }
        return try normalize(token)
    }

    static func saveKey(_ account: String, key: String) throws {
        let bytes = Data(try normalize(key).utf8)
        let attributes = [kSecValueData as String: bytes]
        let item = item(account)
        let status = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var entry = item
            entry[kSecValueData as String] = bytes
            entry[kSecAttrLabel as String] = "Orbit · 厂商余额"
            guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { throw Issue.keychain }
        } else if status != errSecSuccess { throw Issue.keychain }
    }

    static func deleteKey(_ account: String) throws {
        let status = SecItemDelete(item(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Issue.keychain }
    }
}
