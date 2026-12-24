import Darwin
import Foundation
import SQLite3

/// Poll only Antigravity CLI, never the IDE. A CLI can spend hours open at a
/// prompt; a live process or a recently touched log alone is not a running turn.
actor AntigravityStatus {
    private let home: URL

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    func measure(at now: Date) -> AgentSignal {
        let root = home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        let profiles = Set(AntigravityPaths.t3Roots(home: home).map(Self.canonical))
        let clients = Self.clients(root: root, acpRoots: profiles)
        return Self.sample(root: root, clients: clients, now: now, acpRoots: profiles)
    }

    struct Client {
        var sessions: Set<UUID>
        var singleTurnStarted: Date?
        var acpRoot: String?
    }

    static func sample(root: URL, clients: [Client], now: Date, acpRoots: Set<String> = []) -> AgentSignal {
        let cli = canonical(root)
        var live = [String: Set<UUID>]()
        for client in clients { live[client.acpRoot ?? cli, default: []].formUnion(client.sessions) }
        var signal = AgentSignal()
        var matched = Set<UUID>(), pending = Set<UUID>()
        // Closed profiles still contribute recency. Only open UUIDs from this
        // exact profile can contribute running or waiting turns.
        for rootPath in acpRoots.union([cli]) {
            let ids = live[rootPath] ?? []
            read(path: rootPath + "/conversation_summaries.db") { id, updated, waiting, running in
                guard updated <= now else { return }
                signal.latest = max(signal.latest ?? updated, updated)
                guard ids.contains(id), now.timeIntervalSince(updated) < 900, waiting || running else { return }
                matched.insert(id)
                if waiting { pending.insert(id) }
            }
        }
        signal.pending = pending.count
        signal.active = matched.count - pending.count
        // Single-turn print clients can start before the first summary exists.
        // Do not double count once we have a matching live conversation.
        for client in clients {
            guard let start = client.singleTurnStarted, start <= now,
                  client.sessions.isDisjoint(with: matched) else { continue }
            signal.active += 1
            signal.latest = max(signal.latest ?? start, start)
        }
        return signal
    }

    // libproc reports /private/var paths, while URL resolves them to /var.
    private static func canonical(_ root: URL) -> String {
        guard let path = realpath(root.path, nil) else { return root.path }
        defer { free(path) }
        return String(cString: path)
    }

    private static func read(path: String, observe: (UUID, Date, Bool, Bool) -> Void) {
        // A closed WAL database may have no sidecars. Never create them, or
        // ignore a live WAL by opening its base file as immutable.
        var info = stat()
        let hasWAL = lstat(path + "-wal", &info) == 0
        if hasWAL {
            guard info.st_mode & S_IFMT == S_IFREG,
                  lstat(path + "-shm", &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return }
        } else if errno != ENOENT { return }
        let uri = URL(fileURLWithPath: path).absoluteString + (hasWAL ? "?mode=ro" : "?mode=ro&immutable=1")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK,
              sqlite3_exec(db, "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON", nil, nil, nil) == SQLITE_OK else { return }
        // CLI queries can checkpoint this database while we are polling.
        sqlite3_busy_timeout(db, 75)
        // agy usage creates temporary entries too. A real user input is required.
        // Never select previews, titles, messages, workspace paths, or raw summaries.
        let query = """
        SELECT conversation_id, max(unixepoch(last_user_input_time),coalesce(unixepoch(last_modified_time),0)),
               has_waiting_steps, not_fully_idle OR status='CASCADE_RUN_STATUS_RUNNING'
        FROM conversation_summaries
        WHERE unixepoch(last_user_input_time)>0 AND NOT coalesce(killed,0)
          AND NOT coalesce(non_top_level,0)
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let text = sqlite3_column_text(statement, 0),
                  let id = UUID(uuidString: String(cString: text)) else { continue }
            let date = Date(timeIntervalSince1970: sqlite3_column_double(statement, 1))
            observe(id, date, sqlite3_column_int(statement, 2) != 0, sqlite3_column_int(statement, 3) != 0)
        }
    }

    // An old presence file can survive a crash. Only the UUIDs of session lock or
    // conversation database files currently held open by the user's agy binary are
    // evidence of live sessions (standard CLI uses presence/*.lock; ACP hosts such
    // as T3 Code hold conversations/*.db directly).
    static func clients(root: URL, acpRoots: Set<String> = []) -> [Client] {
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: Int(bytes) / stride + 32)
        let count = pids.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_UID_ONLY), getuid(), $0.baseAddress, Int32($0.count))
        }
        let cli = canonical(root)
        var acpSessions = [String: Set<UUID>]()
        var name = [UInt8](repeating: 0, count: 64)
        var result = [Client]()
        for pid in pids.prefix(max(0, Int(count) / stride)) where pid > 0 {
            guard proc_name(pid, &name, 64) == 3, name.prefix(3).elementsEqual("agy".utf8) else { continue }
            let mode = invocation(pid: pid)
            guard mode != .query else { continue }
            let sessions = liveSessions(pid: pid, cli: cli, acpRoots: mode == .acp ? acpRoots : [],
                                        acpSessions: &acpSessions)
            var start: Date?
            if mode == .single {
                var info = proc_bsdinfo()
                let size = Int32(MemoryLayout.size(ofValue: info))
                if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size {
                    start = Date(timeIntervalSince1970: Double(info.pbi_start_tvsec))
                }
            }
            if !sessions.isEmpty || start != nil {
                result.append(Client(sessions: sessions, singleTurnStarted: start))
            }
        }
        for (profile, ids) in acpSessions {
            result.append(Client(sessions: ids, singleTurnStarted: nil, acpRoot: profile))
        }
        return result
    }

    private static func matchSession(path: UnsafeRawBufferPointer.SubSequence, folder: String, suffix: String) -> (root: String, id: UUID)? {
        let folderBytes = folder.utf8
        let suffixBytes = suffix.utf8
        let tailCount = folderBytes.count + 36 + suffixBytes.count
        guard path.count > tailCount, path.suffix(suffixBytes.count).elementsEqual(suffixBytes) else { return nil }
        let beforeSuffix = path.dropLast(suffixBytes.count)
        let rawID = beforeSuffix.suffix(36)
        let beforeID = beforeSuffix.dropLast(36)
        guard beforeID.suffix(folderBytes.count).elementsEqual(folderBytes) else { return nil }
        let rootBytes = beforeID.dropLast(folderBytes.count)
        guard !rootBytes.isEmpty, let id = UUID(uuidString: String(decoding: rawID, as: UTF8.self)) else { return nil }
        return (String(decoding: rootBytes, as: UTF8.self), id)
    }

    private static func liveSessions(pid: pid_t, cli: String, acpRoots: Set<String>,
                                     acpSessions: inout [String: Set<UUID>]) -> Set<UUID> {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var entries = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 8)
        let count = entries.withUnsafeMutableBytes {
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
        }
        var ids = Set<UUID>()
        for fd in entries.prefix(max(0, Int(count) / stride)) where fd.proc_fdtype == PROX_FDTYPE_VNODE {
            var file = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout.size(ofValue: file))
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &file, size) == size else { continue }
            withUnsafeBytes(of: file.pvip.vip_path) { buffer in
                let path = buffer.prefix(while: { $0 != 0 })
                if let lock = matchSession(path: path, folder: "/presence/", suffix: ".lock"), lock.root == cli {
                    ids.insert(lock.id)
                } else if !acpRoots.isEmpty,
                          let db = matchSession(path: path, folder: "/conversations/", suffix: ".db"),
                          acpRoots.contains(db.root) {
                    acpSessions[db.root, default: []].insert(db.id)
                }
            }
        }
        return ids
    }

    enum Invocation { case query, interactive, single, acp }

    private static func invocation(pid: pid_t) -> Invocation {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4, size <= 4_194_304 else { return .interactive }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return .interactive }
        return classify(buffer.prefix(size))
    }

    // KERN_PROCARGS2 begins with argc, executable, padding and argv[0].
    // Inspect option bytes in-place; never turn user arguments or environment
    // variables into strings, retain them in actor state, or log them.
    static func classify(_ buffer: ArraySlice<UInt8>) -> Invocation {
        guard buffer.count > 4 else { return .interactive }
        let argc = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard argc > 1, let end = buffer.dropFirst(4).firstIndex(of: 0) else { return .interactive }
        var tail = buffer[end...].drop(while: { $0 == 0 })
        var printMode = false
        enum Value { case option, input, prompt }
        var nextValue: Value?
        for i in 0..<argc {
            guard let zero = tail.firstIndex(of: 0) else { return .interactive }
            let arg = tail[..<zero]
            tail = tail[tail.index(after: zero)...]
            if i == 0 { continue }
            if let value = nextValue {
                if value == .input && arg.elementsEqual("stream-json".utf8) { return .interactive }
                if value == .prompt && localCommand(arg) { return .query }
                nextValue = nil
                continue
            }

            let key = arg.prefix(while: { $0 != 61 }) // '='
            func matches(_ flags: String...) -> Bool { flags.contains { key.elementsEqual($0.utf8) } }
            let attached = key.count != arg.count
            if matches("--help", "-h", "--version") { return .query }
            if matches("--prompt-interactive", "-i", "--hub") { return .interactive }
            if matches("--print", "--prompt", "-p") {
                if attached && localCommand(arg.dropFirst(key.count + 1)) { return .query }
                if !attached { nextValue = .prompt }
                printMode = true
            } else if matches("--input-format") {
                if attached && arg.suffix(11).elementsEqual("stream-json".utf8) { return .interactive }
                if !attached { nextValue = .input }
            } else if !attached && matches("--model", "--agent", "--project", "--mode", "--effort", "--log-file",
                                          "--settings", "--add-dir", "--conversation", "--resume", "-r",
                                          "--output-format", "--print-timeout", "--json-schema",
                                          "--gemini-dir", "--gemini_dir", "--app-data-dir", "--app_data_dir",
                                          "--cli_dir_name", "--cli_log_file", "--cloud_code_endpoint",
                                          "--ide-mcp-port", "--ide_mcp_port", "--override_user_agent_name") {
                nextValue = .option
            } else if arg.first != 45 { // Subcommands, including usage and conversations list.
                if matches("acp") { return .acp }
                return matches("server", "agentview") ? .interactive : .query
            }
        }
        return printMode && nextValue == nil ? .single : .interactive
    }

    private static func localCommand(_ value: ArraySlice<UInt8>) -> Bool {
        let word = value.prefix(while: { $0 > 32 })
        return ["/usage", "/help", "/models", "/status"].contains { word.elementsEqual($0.utf8) }
    }
}
