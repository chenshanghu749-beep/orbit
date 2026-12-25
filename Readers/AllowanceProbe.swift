import Foundation

enum AllowanceProbe {
    enum Failure: LocalizedError {
        case missing(String), timedOut, failed, noAllowance

        var errorDescription: String? {
            switch self {
            case .missing(let name): "未找到 \(name) 命令"
            case .timedOut: "查询额度超时"
            case .failed: "命令执行失败，请检查本机 CLI 的登录状态"
            case .noAllowance: "CLI 未返回可用的额度数据"
            }
        }
    }

    static func codex() async throws -> [Budget] {
        // Keep stdin open until the RPC reply arrives. Closing it immediately can
        // make app-server exit right after initialize, before it reads the limits.
        let requests = """
        {"method":"initialize","id":1,"params":{"clientInfo":{"name":"orbit","version":"0.8.6"},"capabilities":{"experimentalApi":true}}}
        {"method":"initialized","params":{}}
        {"method":"account/rateLimits/read","id":2,"params":null}

        """
        let data = try await run("codex", ["app-server", "--stdio"], rpc: requests)
        return try decodeCodex(data)
    }

    static func antigravity() async throws -> [Budget] {
        async let history = try? run("agy", ["conversations", "list", "--sort", "age", "--limit", "0"],
                                     utc: true, timeout: .seconds(5))
        let data = try await run("agy", ["usage", "--json"])
        let activity = await history.flatMap(lastActivity)
        try Task.checkCancellation()
        return try decodeAntigravity(data, activity: activity)
    }

    private struct CodexReply: Decodable {
        struct Result: Decodable {
            struct Limits: Decodable {
                struct Window: Decodable {
                    let usedPercent: Double?
                    let windowDurationMins: Int?
                    let resetsAt: Double?

                    var allowance: Allowance? {
                        guard let minutes = windowDurationMins, minutes > 0,
                              let usedPercent, (0...100).contains(usedPercent) else { return nil }
                        return Allowance(minutes: minutes, percent: Int((100 - usedPercent).rounded()),
                                         renews: resetsAt.map(Date.init(timeIntervalSince1970:)))
                    }
                }
                let primary: Window?
                let secondary: Window?
            }
            struct ResetCredits: Decodable { let availableCount: Int? }
            let rateLimits: Limits?
            let rateLimitsByLimitId: [String: Limits]?
            let rateLimitResetCredits: ResetCredits?
        }
        let result: Result?
    }

    static func decodeCodex(_ data: Data) throws -> [Budget] {
        guard let result = try? JSONDecoder().decode(CodexReply.self, from: data).result else {
            throw Failure.noAllowance
        }
        let limits = result.rateLimits ?? result.rateLimitsByLimitId?["codex"]
        let windows = [limits?.primary?.allowance, limits?.secondary?.allowance]
            .compactMap { $0 }.sorted { $0.minutes < $1.minutes }
        let credits = result.rateLimitResetCredits?.availableCount.flatMap { $0 >= 0 ? $0 : nil }
        guard !windows.isEmpty || credits != nil else { throw Failure.noAllowance }
        return [Budget(source: "Codex", tier: nil, limits: windows, credits: credits, activity: nil)]
    }

    private struct Usage: Decodable {
        struct Command: Decodable {
            struct Payload: Decodable {
                struct Group: Decodable {
                    struct Bucket: Decodable {
                        let window: String?
                        let remaining_fraction: Double?
                        let reset_time: String?
                    }
                    let name: String?
                    let buckets: [Bucket]?
                }
                let groups: [Group]
            }
            let data: Payload
        }
        let command: Command
    }

    static func decodeAntigravity(_ data: Data, activity: Date?) throws -> [Budget] {
        guard let groups = try? JSONDecoder().decode(Usage.self, from: data).command.data.groups else {
            throw Failure.noAllowance
        }
        let seconds = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let budgets: [Budget] = groups.compactMap { group in
            guard let name = group.name, !name.isEmpty, let buckets = group.buckets else { return nil }
            let tier: String
            switch name.lowercased() {
            case "gemini models": tier = "Gemini"
            case "claude and gpt models": tier = "Claude + GPT"
            default: tier = name
            }
            let windows: [Allowance] = buckets.compactMap { bucket in
                let minutes: Int
                switch bucket.window {
                case "5h": minutes = 300
                case "weekly": minutes = 10080
                default: return nil
                }
                guard let fraction = bucket.remaining_fraction, (0...1).contains(fraction) else { return nil }
                let date = bucket.reset_time.flatMap { seconds.date(from: $0) ?? fractional.date(from: $0) }
                return Allowance(minutes: minutes, percent: Int((fraction * 100).rounded()), renews: date)
            }
            guard !windows.isEmpty else { return nil }
            return Budget(source: "Antigravity", tier: tier, limits: windows.sorted { $0.minutes < $1.minutes },
                          credits: nil, activity: activity)
        }
        guard !budgets.isEmpty else { throw Failure.noAllowance }
        return budgets
    }

    // agy prints local MODIFIED times with minute precision, oldest first.
    // Run it with TZ=UTC and consider only the timestamp column, never the title.
    static func lastActivity(_ data: Data) -> Date? {
        let candidates = String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line -> String? in
            let cells = line.split(maxSplits: 5, whereSeparator: \.isWhitespace)
            guard cells.count >= 5, UUID(uuidString: String(cells[0])) != nil,
                  cells[3].count == 10, cells[4].count == 5 else { return nil }
            return "\(cells[3]) \(cells[4])"
        }
        guard let newest = candidates.max() else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: newest)
    }

    // Finder-launched apps do not source the shell profile. Resolve the CLI
    // directly, and provide the same PATH to scripts using /usr/bin/env.
    static func command(_ name: String) throws -> (URL, [String: String]) {
        // Never resolve a Keychain command from the caller’s PATH.
        if name == "security" { return (URL(fileURLWithPath: "/usr/bin/security"), [:]) }
        var environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths = (environment["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        if name == "grok" { paths.insert(home + "/.grok/bin", at: 0) }
        for path in ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin",
                     "\(home)/.volta/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"] where !paths.contains(path) {
            paths.append(path)
        }
        guard let directory = paths.first(where: { FileManager.default.isExecutableFile(atPath: "\($0)/\(name)") })
        else { throw Failure.missing(name) }
        environment["PATH"] = paths.joined(separator: ":")
        return (URL(fileURLWithPath: "\(directory)/\(name)"), environment)
    }

    static func run(_ name: String, _ arguments: [String], rpc: String? = nil, utc: Bool = false,
                    timeout: Duration = .seconds(25), afterInitialize: String? = nil) async throws -> Data {
        try Task.checkCancellation()
        var (executable, environment) = try command(name)
        if utc { environment["TZ"] = "UTC" }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        let output = Pipe()
        let input = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = input
        let fd = output.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw Failure.failed }
        do { try process.run() } catch { throw Failure.failed }
        defer {
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            reap(process)
        }
        if let rpc {
            do { try input.fileHandleForWriting.write(contentsOf: Data(rpc.utf8)) }
            catch { throw Failure.failed }
        } else {
            try? input.fileHandleForWriting.close()
        }

        let deadline = ContinuousClock.now.advanced(by: timeout)
        var bytes = [UInt8](repeating: 0, count: 16 * 1024)
        var data = Data()
        var pending = afterInitialize
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let count = read(fd, &bytes, bytes.count)
            if count > 0 {
                data.append(bytes, count: count)
                guard data.count <= 8 * 1024 * 1024 else { throw Failure.failed }
                if rpc != nil {
                    while let end = data.firstIndex(of: 10) {
                        let line = data[..<end]
                        data.removeSubrange(...end)
                        guard let packet = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                              let id = packet["id"] as? Int, packet["method"] == nil else { continue }
                        if packet["error"] != nil { throw Failure.failed }
                        if id == 1, let request = pending {
                            try input.fileHandleForWriting.write(contentsOf: Data(request.utf8))
                            pending = nil
                        }
                        if id == 2, pending == nil { return line }
                    }
                }
            } else if count == 0 && !process.isRunning {
                guard process.terminationStatus == 0, rpc == nil else { throw Failure.failed }
                return data
            } else if count < 0 && errno != EAGAIN && errno != EINTR {
                throw Failure.failed
            } else {
                try await Task.sleep(for: .milliseconds(35))
            }
        }
        throw Failure.timedOut
    }

    static func reap(_ process: Process) {
        // Closing stdin normally shuts down app-server. Escalate if a wrapper
        // or a child is unresponsive. Signal a group only if this is its leader.
        let pid = process.processIdentifier
        let target = getpgid(pid) == pid ? -pid : pid
        for signal in [SIGTERM, SIGKILL] {
            for _ in 0..<10 where process.isRunning { usleep(10_000) }
            guard process.isRunning else { return }
            kill(target, signal)
        }
        // waitUntilExit can stall a cancelled task's run loop even after the
        // child exits. Give Foundation a bounded interval to observe SIGKILL.
        for _ in 0..<10 where process.isRunning { usleep(10_000) }
    }
}
