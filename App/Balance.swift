import Foundation

/// Keychain and network operations stay off the main actor. No account key is
/// retained in the model, preferences, widget payload or status messages.
struct BalanceService: Sendable {
    var load: @Sendable () throws -> String? = CodeAPIBalance.loadKey
    var save: @Sendable (String) throws -> Void = CodeAPIBalance.saveKey
    var remove: @Sendable () throws -> Void = CodeAPIBalance.deleteKey
    var query: @Sendable (String) async throws -> Decimal = CodeAPIBalance.query

    enum Operation: Equatable { case refresh, connect, disconnect }

    enum Problem: LocalizedError {
        case missing

        var errorDescription: String? { "未找到已保存的 Key，请重新添加。" }
    }

    func perform(_ operation: Operation, input: String) async throws -> Decimal? {
        try Task.checkCancellation()
        switch operation {
        case .refresh:
            guard let key = try load() else { throw Problem.missing }
            return try await query(key)
        case .connect:
            let key = try CodeAPIBalance.normalize(input)
            let amount = try await query(key)
            try Task.checkCancellation()
            // Never replace a working credential with a rejected one.
            try save(key)
            return amount
        case .disconnect:
            try remove()
            return nil
        }
    }
}

struct BalanceState {
    var amount: Decimal?
    var updated: Date?
    var error: String?
    var editingError: String?
    var operation: BalanceService.Operation?
    var nextCheck = Date.distantPast

    var display: String {
        if let amount { return CodeAPIBalance.text(amount) }
        if operation != nil { return "查询中…" }
        return error == nil ? "—" : "查询失败"
    }
}

extension Console {
    func updateBalance(_ operation: BalanceService.Operation, key: String = "",
                       manual: Bool = true, now: Date = Date()) {
        guard balance.operation == nil else { return }
        if operation != .connect, options.codeAPIAgents == nil { return }
        if !manual, now < balance.nextCheck { return }
        balance.operation = operation
        if operation != .refresh { balance.editingError = nil }
        balanceTask = Task { [weak self, balanceService] in
            do {
                let amount = try await balanceService.perform(operation, input: key)
                guard !Task.isCancelled, let self else { return }
                if operation == .disconnect {
                    options.codeAPIAgents = nil
                    balance = BalanceState()
                } else {
                    if operation == .connect && options.codeAPIAgents == nil {
                        options.codeAPIAgents = ["codex"]
                    }
                    balance = BalanceState(amount: amount, updated: now, nextCheck: now.addingTimeInterval(300))
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                let message = (error as? LocalizedError)?.errorDescription ?? "无法查询余额，请稍后重试。"
                if operation == .refresh {
                    balance = BalanceState(error: message, nextCheck: now.addingTimeInterval(300))
                } else {
                    balance.operation = nil
                    balance.editingError = message
                }
            }
            self?.balanceTask = nil
        }
    }

    func usesBalance(_ key: String) -> Bool {
        options.showAgentQuota && options.codeAPIAgents?.contains(key) == true
    }
}
