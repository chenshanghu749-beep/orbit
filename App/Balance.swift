import Foundation
import CryptoKit

extension Options {
    // Keep the original Keychain item, including accounts that used to have
    // an empty set of associations. Migrate metadata without reading a key.
    mutating func migrateBalance() -> Bool {
        guard codeAPIAgents != nil else { return false }
        if balanceProviders == nil { balanceProviders = [.legacy] }
        codeAPIAgents = nil
        return true
    }
}

extension Options.BalanceProvider {
    static let legacy = Self(id: UUID(uuidString: "AD48868E-5E4E-47D8-9BEB-CBEBAA0189F1")!,
                             name: "CodeAPI", endpoint: CodeAPIBalance.preset)

    // A changed URL in preferences must never receive the existing secret.
    var account: String {
        if id == Self.legacy.id && endpoint == Self.legacy.endpoint { return "codeapi.nexita.net" }
        let address = Data(SHA256.hash(data: Data(endpoint.utf8))).base64EncodedString()
        return "\(id.uuidString):\(address)"
    }
}

/// Keychain and network operations stay off the main actor. No account key is
/// retained in the model, preferences, widget payload or status messages.
struct BalanceService: Sendable {
    var load: @Sendable (String) throws -> String? = CodeAPIBalance.loadKey
    var save: @Sendable (String, String) throws -> Void = CodeAPIBalance.saveKey
    var remove: @Sendable (String) throws -> Void = CodeAPIBalance.deleteKey
    var query: @Sendable (String, String) async throws -> CodeAPIBalance.Amount = {
        try await CodeAPIBalance.query($0, endpoint: $1)
    }

    enum Operation: Equatable { case refresh, connect, disconnect }

    enum Problem: String, LocalizedError {
        case missing = "未找到已保存的 Key，请重新添加。"
        case name = "请填写不超过 48 个字符的厂商名称。"
        case embeddedKey = "请勿在厂商名称或接口地址中填写密钥。"
        var errorDescription: String? { rawValue }
    }

    func perform(_ operation: Operation, for provider: Options.BalanceProvider,
                 input: String) async throws -> CodeAPIBalance.Amount? {
        try Task.checkCancellation()
        switch operation {
        case .refresh:
            guard let key = try load(provider.account) else { throw Problem.missing }
            return try await query(key, provider.endpoint)
        case .connect:
            let key = try CodeAPIBalance.normalize(input)
            guard !provider.name.contains(key), !provider.endpoint.contains(key) else { throw Problem.embeddedKey }
            let amount = try await query(key, provider.endpoint)
            try Task.checkCancellation()
            // Never replace a working credential with a rejected one.
            try save(provider.account, key)
            return amount
        case .disconnect:
            try remove(provider.account)
            return nil
        }
    }
}

struct BalanceState {
    var amount: Decimal?
    var currency = "USD"
    var updated: Date?
    var error: String?
    var editingError: String?
    var operation: BalanceService.Operation?
    var nextCheck = Date.distantPast

    var display: String {
        if let amount { return CodeAPIBalance.text(amount, currency: currency) }
        if operation != nil { return "查询中…" }
        return error == nil ? "—" : "查询失败"
    }
}

extension Console {
    var balanceProviders: [Options.BalanceProvider] { options.balanceProviders ?? [] }

    func balance(for provider: Options.BalanceProvider) -> BalanceState {
        balances[provider.id] ?? BalanceState()
    }

    func refreshBalances(manual: Bool = true, now: Date = Date()) {
        for provider in balanceProviders where manual || now >= balance(for: provider).nextCheck {
            refreshBalance(provider, now: now)
        }
    }

    func refreshBalance(_ provider: Options.BalanceProvider, now: Date = Date()) {
        updateBalance(.refresh, for: provider, now: now)
    }

    func stopBalanceRequests() {
        for (id, task) in balanceTasks {
            task.cancel()
            balances[id]?.operation = nil
        }
        balanceTasks.removeAll()
    }

    func updateBalance(_ operation: BalanceService.Operation, for provider: Options.BalanceProvider,
                       key: String = "", now: Date = Date()) {
        let id = provider.id
        guard balanceTasks[id] == nil else { return }
        let stored = balanceProviders.first { $0.id == id }
        guard operation == .connect || stored == provider else { return }
        var candidate = provider
        if operation == .connect {
            candidate.name = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
            candidate.endpoint = candidate.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...48).contains(candidate.name.count),
                  candidate.name.rangeOfCharacter(from: .controlCharacters) == nil else {
                balances[id, default: .init()].editingError = BalanceService.Problem.name.rawValue
                return
            }
            guard (stored == nil || stored?.endpoint == candidate.endpoint),
                  (try? CodeAPIBalance.address(candidate.endpoint)) != nil else {
                balances[id, default: .init()].editingError = CodeAPIBalance.Issue.endpoint.rawValue
                return
            }
            if stored != nil, key.isEmpty {
                balances[id]?.editingError = nil
                saveProvider(candidate)
                return
            }
        }
        balances[id, default: .init()].operation = operation
        if operation != .refresh { balances[id]?.editingError = nil }
        balanceTasks[id] = Task { [weak self, balanceService, candidate] in
            do {
                let result = try await balanceService.perform(operation, for: candidate, input: key)
                guard !Task.isCancelled, let self else { return }
                if let result {
                    if operation == .connect { saveProvider(candidate) }
                    balances[id] = BalanceState(amount: result.value, currency: result.currency,
                                                updated: now, nextCheck: now.addingTimeInterval(300))
                } else {
                    options.balanceProviders?.removeAll { $0.id == id }
                    balances[id] = nil
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                let message = (error as? CodeAPIBalance.Issue)?.rawValue
                    ?? (error as? BalanceService.Problem)?.rawValue ?? "无法查询余额，请稍后重试。"
                if operation == .refresh {
                    balances[id] = BalanceState(error: message, nextCheck: now.addingTimeInterval(300))
                } else {
                    balances[id]?.operation = nil
                    balances[id]?.editingError = message
                }
            }
            self?.balanceTasks[id] = nil
        }
    }

    private func saveProvider(_ provider: Options.BalanceProvider) {
        var list = balanceProviders
        if let index = list.firstIndex(where: { $0.id == provider.id }) {
            list[index] = provider
        } else {
            list.append(provider)
        }
        options.balanceProviders = list
    }
}
