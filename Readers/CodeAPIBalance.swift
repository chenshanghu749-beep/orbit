import Foundation
import Security

/// A user-supplied CodeAPI key is independent of the active Codex login.
enum CodeAPIBalance {
    enum Issue: String, LocalizedError {
        case invalidKey = "请检查 CodeAPI 密钥"
        case unauthorized = "CodeAPI 密钥无效或无权查询余额"
        case unavailable = "暂时无法查询 CodeAPI 余额"
        case response = "CodeAPI 未返回有效的美元余额"
        case keychain = "无法访问 Orbit 的登录钥匙串项目"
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

    static func text(_ amount: Decimal) -> String {
        guard amount.isFinite else { return "—" }
        return amount.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))
            .grouping(.never).rounded(rule: .toNearestOrAwayFromZero))
    }

    static func query(_ key: String) async throws -> Decimal {
        try await query(key) { try await ReaderHTTP.fetch($0, byteLimit: 1024 * 1024) }
    }

    typealias Fetch = @Sendable (URLRequest) async throws -> (status: Int, data: Data)

    static func query(_ key: String, fetch: Fetch) async throws -> Decimal {
        try Task.checkCancellation()
        let token = try normalize(key)
        let url = URL(string: "https://codeapi.nexita.net/v1/usage")!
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
        do { return try JSONDecoder().decode(Usage.self, from: result.data).amount }
        catch let issue as Issue { throw issue }
        catch { throw Issue.response }
    }

    private struct Usage: Decodable {
        let amount: Decimal

        private enum Field: String, CodingKey {
            case isValid, success, error, code, unit, balance, remaining, quota
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Field.self)
            if try fields.decodeIfPresent(Bool.self, forKey: .isValid) == false { throw Issue.unauthorized }
            if try fields.decodeIfPresent(Bool.self, forKey: .success) == false { throw Issue.response }
            if fields.contains(.error), try !fields.decodeNil(forKey: .error),
               (try? fields.decode(Bool.self, forKey: .error)) != false { throw Issue.response }
            if fields.contains(.code) {
                let code = (try? fields.decode(Int.self, forKey: .code)).map(String.init)
                    ?? (try? fields.decode(String.self, forKey: .code))
                guard code == "0" || code == "200" else { throw Issue.response }
            }
            if let unit = try fields.decodeIfPresent(String.self, forKey: .unit),
               !["USD", "$", "US$"].contains(unit.uppercased()) { throw Issue.response }

            // Different versions of /v1/usage use different top-level fields.
            // Never turn a missing or malformed amount into a zero balance.
            for field in [Field.balance, .remaining, .quota] where fields.contains(field) {
                if try fields.decodeNil(forKey: field) { continue }
                if let number = try? fields.decode(Decimal.self, forKey: field), number.isFinite {
                    amount = number
                } else {
                    let text = try fields.decode(String.self, forKey: field).trimmingCharacters(in: .whitespaces)
                    guard text.utf8.count <= 128,
                          text.wholeMatch(of: /-?[0-9]+(\.[0-9]+)?([Ee][+-]?[0-9]+)?/) != nil,
                          let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
                          value.isFinite else { throw Issue.response }
                    amount = value
                }
                return
            }
            throw Issue.response
        }
    }

    // Use the macOS login keychain. This ad hoc build has no shared access
    // group or data-protection entitlement. Keep this item local to the Mac.
    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.chenshanghu749beep.AgentPulseNext.CodeAPI",
         kSecAttrAccount as String: "codeapi.nexita.net",
         kSecAttrSynchronizable as String: false]
    }

    static func loadKey() throws -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else { throw Issue.keychain }
        return try normalize(token)
    }

    static func saveKey(_ key: String) throws {
        let bytes = Data(try normalize(key).utf8)
        let attributes = [kSecValueData as String: bytes]
        let status = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var entry = item
            entry[kSecValueData as String] = bytes
            entry[kSecAttrLabel as String] = "Orbit · CodeAPI"
            guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { throw Issue.keychain }
        } else if status != errSecSuccess { throw Issue.keychain }
    }

    static func deleteKey() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Issue.keychain }
    }
}
