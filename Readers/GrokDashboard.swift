import Foundation
import Darwin

/// Fallback for the shell route where "grok usage" requires the dashboard.
/// Use our own terminal and only the dashboard's built-in /usage completion.
/// Never type into an existing terminal, answer a trust prompt or dispatch a turn.
enum GrokDashboard {
    private typealias Issue = GrokAllowance.Issue

    static func trustedDirectory(home: URL) -> URL? {
        let file = home.appending(path: ".grok/trusted_folders.toml")
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false, (info.fileSize ?? Int.max) < 512_000,
              let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        // Only the explicit, literal folder entries written by the CLI are eligible.
        var candidate: URL?
        let prefix = "[folders.\""
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("[") {
                candidate = nil
                guard line.hasPrefix(prefix), line.hasSuffix("\"]") else { continue }
                let path = String(line.dropFirst(prefix.count).dropLast(2))
                guard path.hasPrefix(home.path + "/"), !path.contains("\\"), !path.contains("\"") else { continue }
                let url = URL(fileURLWithPath: path, isDirectory: true)
                guard url.resolvingSymlinksInPath().path == path, url.standardizedFileURL.path == path else { continue }
                candidate = url
            } else if line == "trusted = true", let candidate,
                      (try? candidate.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                      !FileManager.default.fileExists(atPath: candidate.appending(path: ".grok").path) {
                return candidate
            }
        }
        return nil
    }

    static func plain(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: #"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\x1b\[[0-?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
    }

    static func ready(_ value: String) -> Bool {
        let compact = value.lowercased().filter { !$0.isWhitespace }
        return compact.contains("newagent") && compact.contains("❯") && compact.contains("ctrl") && compact.contains("tab")
            && !compact.contains("doyoutrust") && !compact.contains("signin")
    }

    static func recognized(_ value: String) -> Bool {
        value.contains("❯ /usage") && value.contains("View usage") && value.lowercased().contains("dashboard")
    }

    static func completedCommand(_ buffer: Data) -> Bool {
        let echo = plain(buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        // With color enabled the terminal may redraw the command as well as erasing
        // the completion rows. Never confirm anything other than this literal command.
        guard echo.isEmpty || echo == "/usage" else { return false }
        return buffer.suffix(120).contains(Data("\u{1b}[40;14H".utf8))
    }

    static func interpret(_ value: String) throws -> Budget? {
        let text = value.lowercased().filter { !$0.isWhitespace }
        if text.contains("/usagerequiressupergrok") { throw Issue.subscription }
        if text.contains("usagelimitsaremanagedbyyourteam") { throw Issue.team }
        // Accept only an unambiguous allowance window and an explicit direction.
        // Never treat a context percentage or prepaid amount as plan allowance.
        guard let title = text.range(of: "usagelimit") else { return nil }
        let portion = String(text[title.upperBound...].prefix(550))
        let expression = #"(weekly|daily)(?:limit|credits|usage)?[:·]?(?:[─█░▓▏▕┃│▉▊▋▌▍▎=]+)?([0-9]{1,3}(?:\.[0-9]+)?)%(used|remaining|left)"#
        guard let regex = try? NSRegularExpression(pattern: expression),
              let m = regex.firstMatch(in: portion, range: NSRange(portion.startIndex..., in: portion)),
              let period = Range(m.range(at: 1), in: portion),
              let amount = Range(m.range(at: 2), in: portion), let number = Double(portion[amount]),
              (0...100).contains(number), let direction = Range(m.range(at: 3), in: portion) else { return nil }
        let remaining = portion[direction] == "used" ? 100 - number : number
        return Budget(source: "Grok Build", tier: nil, limits: [
            Allowance(minutes: portion[period] == "weekly" ? 10080 : 1440,
                      percent: Int(remaining.rounded()), renews: nil)
        ], credits: nil, activity: nil)
    }

    static func query(executable: URL, environment: [String: String]) async throws -> Budget {
        guard let directory = trustedDirectory(home: FileManager.default.homeDirectoryForCurrentUser)
            else { throw Issue.noFolder }
        var master: Int32 = -1
        var slave: Int32 = -1
        var size = winsize(ws_row: 44, ws_col: 132, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, nil, nil, &size) == 0 else { throw Issue.unavailable }
        let process = Process()
        let terminal = FileHandle(fileDescriptor: slave, closeOnDealloc: false)
        defer {
            // Close the master before waiting. A terminal can block on output during exit.
            close(master)
            if slave >= 0 { close(slave) }
            if process.isRunning { AllowanceProbe.reap(process) }
        }
        guard fcntl(master, F_SETFD, FD_CLOEXEC) == 0, fcntl(master, F_SETFL, O_NONBLOCK) == 0,
              fcntl(master, F_SETNOSIGPIPE, 1) == 0 else { throw Issue.unavailable }
        process.executableURL = executable
        process.arguments = ["--no-memory", "--no-subagents", "--disable-web-search", "dashboard"]
        process.currentDirectoryURL = directory
        var env = environment
        env["TERM"] = "xterm-256color"
        env["NO_COLOR"] = "1"
        env.removeValue(forKey: "COLORTERM")
        env["LANG"] = "en_US.UTF-8"
        process.environment = env
        process.standardInput = terminal
        process.standardOutput = terminal
        process.standardError = terminal
        try process.run()
        close(slave)
        slave = -1
        func send(_ text: String) throws {
            try Task.checkCancellation()
            guard process.isRunning, text.withCString({ write(master, $0, text.utf8.count) }) == text.utf8.count
                else { throw Issue.unavailable }
        }
        var bytes = [UInt8](repeating: 0, count: 16384)
        var buffer = Data()
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        enum Stage { case opening, completion, accepted, modal }
        var stage = Stage.opening
        var changed = ContinuousClock.now
        while process.isRunning && ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let n = read(master, &bytes, bytes.count)
            if n > 0 {
                guard buffer.count + n < 256_000 else { throw Issue.unavailable }
                buffer.append(bytes, count: n)
                changed = .now
                continue
            }
            guard n < 0 && (errno == EAGAIN || errno == EINTR) else { break }
            try await Task.sleep(for: .milliseconds(45))
            guard !buffer.isEmpty, changed.duration(to: .now) >= .milliseconds(220) else { continue }
            let text = plain(buffer)
            switch stage {
            case .opening:
                if text.isEmpty { continue }
                guard ready(text) else { throw Issue.unavailable }
                buffer.removeAll()
                for byte in "/usage".utf8 {
                    try send(String(UnicodeScalar(byte)))
                    try await Task.sleep(for: .milliseconds(65))
                }
                stage = .completion
            case .completion:
                guard recognized(text) else { throw Issue.unavailable }
                buffer.removeAll()
                try send("\r")
                stage = .accepted
            case .accepted:
                // In 1.0.116 the first Return only completes "/usage ".
                // The completion rows clear and the caret stays after the space.
                if completedCommand(buffer) {
                    try send("\r")
                    buffer.removeAll()
                }
                stage = .modal
            case .modal:
                if let answer = try interpret(text) { return answer }
                if text.contains("✗") { throw Issue.unavailable }
            }
        }
        throw Issue.unavailable
    }
}
