import Foundation
import SQLite3

/// One read transaction per changed source. Neither SQL projections nor the cache
/// contain message bodies, tool arguments, account details or credentials.
actor DatabaseMeter {
    private let home: URL
    private var cache: [String: (DatabaseStamp, DatabaseSample)] = [:]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    func measure(at now: Date) -> [String: AgentReading] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var result: [String: AgentReading] = [:]
        for (key, path) in [("opencode", ".local/share/opencode/opencode.db"), ("hermes", ".hermes/state.db")] {
            let url = home.appendingPathComponent(path)
            guard let stamp = DatabaseStamp(url, today: today) else {
                cache.removeValue(forKey: key)
                continue
            }
            if cache[key]?.0 != stamp || now >= (cache[key]?.1.nextUpdate ?? .distantFuture) {
                do {
                    let source = try ReadOnlyDatabase(url, hasWAL: stamp.hasWAL)
                    var sample = DatabaseSample(calendar: calendar, today: today)
                    if key == "opencode" { try sample.openCode(source, now: now) }
                    else { try sample.hermes(source, now: now) }
                    sample.usage.events.sort { $0.date < $1.date }
                    cache[key] = (stamp, sample)
                } catch {
                    // A busy, missing or unsupported database must not prevent the
                    // other provider from refreshing. Try again on the next poll.
                    cache.removeValue(forKey: key)
                }
            }
            if let reading = cache[key]?.1.reading(at: now) { result[key] = reading }
        }
        return result
    }
}

private struct DatabaseStamp: Equatable {
    private struct File: Equatable {
        let inode: UInt64
        let size: UInt64
        let modified: Date

        init?(_ path: String) {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  let inode = attrs[.systemFileNumber] as? NSNumber,
                  let size = attrs[.size] as? NSNumber,
                  let modified = attrs[.modificationDate] as? Date else { return nil }
            self.inode = inode.uint64Value
            self.size = size.uint64Value
            self.modified = modified
        }
    }
    private let database: File
    private let wal: File?
    private let today: Date
    var hasWAL: Bool { (wal?.size ?? 0) > 0 }

    init?(_ url: URL, today: Date) {
        guard let database = File(url.path) else { return nil }
        self.database = database
        self.wal = File(url.path + "-wal")
        self.today = today
        // Never ask SQLite to create a missing shared-memory file.
        if hasWAL && File(url.path + "-shm") == nil { return nil }
    }
}

private final class ReadOnlyDatabase {
    enum Problem: Error { case unavailable }
    private let db: OpaquePointer

    init(_ url: URL, hasWAL: Bool) throws {
        // An immutable connection cannot see uncheckpointed WAL transactions.
        // With no outstanding WAL, it avoids creating any sidecars at all.
        let uri = url.absoluteString + (hasWAL ? "?mode=ro" : "?mode=ro&immutable=1")
        var handle: OpaquePointer?
        guard sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let handle, sqlite3_db_readonly(handle, "main") == 1 else {
            sqlite3_close(handle)
            throw Problem.unavailable
        }
        sqlite3_busy_timeout(handle, 60)
        let settings = "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; PRAGMA temp_store=MEMORY; BEGIN;"
        guard sqlite3_exec(handle, settings, nil, nil, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            throw Problem.unavailable
        }
        db = handle
    }

    deinit { sqlite3_close(db) }

    func rows(_ sql: String, _ consume: (OpaquePointer) -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw Problem.unavailable }
        defer { sqlite3_finalize(stmt) }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: consume(stmt)
            case SQLITE_DONE: return
            default: throw Problem.unavailable
            }
        }
    }

    func columns(_ table: String) throws -> Set<String> {
        var fields = Set<String>()
        try rows("PRAGMA table_info(\(table))") { fields.insert(dbText($0, 1)) }
        return fields
    }
}

private func dbText(_ row: OpaquePointer, _ index: Int32) -> String {
    guard let bytes = sqlite3_column_text(row, index) else { return "" }
    return String(cString: bytes)
}

private func dbDate(_ row: OpaquePointer, _ index: Int32) -> Date? {
    let value = sqlite3_column_double(row, index)
    guard value.isFinite, value > 0 else { return nil }
    return Date(timeIntervalSince1970: value > 100_000_000_000 ? value / 1000 : value)
}

private struct DatabaseSample {
    let calendar: Calendar
    let today: Date
    private var recent: [(date: Date, waiting: Bool)] = []
    private var latest: Date?
    private(set) var nextUpdate = Date.distantFuture
    var usage = UsageSlice(days: [Int?](repeating: nil, count: 112))

    init(calendar: Calendar, today: Date) {
        self.calendar = calendar
        self.today = today
    }

    func reading(at now: Date) -> AgentReading? {
        guard let latest else { return nil }
        var signal = AgentSignal(latest: latest)
        for task in recent where (0..<900).contains(now.timeIntervalSince(task.date)) {
            if task.waiting { signal.pending += 1 } else { signal.active += 1 }
        }
        return AgentReading(usage: usage, signal: signal)
    }

    private mutating func observe(_ date: Date) {
        latest = max(latest ?? date, date)
    }

    private mutating func record(at date: Date, row: OpaquePointer, amount column: Int32, model: Int32) {
        guard sqlite3_column_type(row, column) == SQLITE_INTEGER else { return }
        let amount = Int(sqlite3_column_int64(row, column))
        guard amount >= 0 else { return }
        observe(date)
        usage.latest = max(usage.latest ?? date, date)
        let day = calendar.startOfDay(for: date)
        guard let age = calendar.dateComponents([.day], from: day, to: today).day,
              (0..<112).contains(age) else { return }
        let index = 111 - age
        guard (usage.days[index] ?? 0) <= Int.max - amount else { return }
        usage.days[index] = (usage.days[index] ?? 0) + amount
        guard age == 0, amount > 0 else { return }
        let name = dbText(row, model)
        let valid = (1...128).contains(name.utf8.count) && name.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || "-_.:/+".contains($0))
        }
        if valid { usage.leaders[name, default: 0] += amount }
        usage.events.append(UsageEvent(date: date, model: valid ? name : "", tokens: amount))
    }

    mutating func openCode(_ db: ReadOnlyDatabase, now: Date) throws {
        let v2 = try db.columns("session_message").isSuperset(of: ["id", "session_id", "type", "seq", "time_updated", "data"])
            && db.columns("session_v2").contains("id")
        let legacy = try db.columns("message").isSuperset(of: ["id", "session_id", "time_created", "time_updated", "data"])
            && db.columns("session").contains("id")
        // Prefer v2 for session state. Keep unmatched legacy usage even for
        // migrated sessions, but never count the same response twice.
        var seen = Set<String>()
        if v2 { try openCodeMessages(db, now: now, v2: true, seen: &seen) }
        if legacy {
            let filter = v2 ? "AND NOT EXISTS (SELECT 1 FROM session_message v WHERE v.id=m.id)" : ""
            try openCodeMessages(db, now: now, v2: false, filter: filter, seen: &seen)
        }
    }

    private mutating func openCodeMessages(_ db: ReadOnlyDatabase, now: Date, v2: Bool,
                                           filter: String = "", seen: inout Set<String>) throws {
        let sessions = v2 ? "session_v2" : "session"
        let messages = v2 ? "session_message" : "message"
        let role = v2 ? "m.type" : "json_extract(m.data,'$.role')"
        let order = v2 ? "m.seq" : "m.time_created"
        let model = v2 ? "$.model.id" : "$.modelID"
        let fields = try db.columns(sessions)
        let archive = fields.contains("time_archived") ? "s.time_archived" : "NULL"
        // Each assistant step can complete while the same turn is still running tools.
        let busy = v2 && fields.isSuperset(of: ["time_busy", "time_idle"])
            ? "s.time_busy > IFNULL(s.time_idle,0)" : "0"
        let parts = v2 ? "session_part" : "part"
        let partFields = try db.columns(parts)
        let partType = partFields.contains("type") ? "p.type" : "json_extract(p.data,'$.type')"
        let waiting = partFields.isSuperset(of: ["message_id", "data"]) ? """
            CASE WHEN m.time_updated >= \(Int(now.timeIntervalSince1970 - 900) * 1000) THEN EXISTS (
                SELECT 1 FROM \(parts) p WHERE p.message_id=m.id AND json_valid(p.data)
                  AND \(partType)='tool'
                  AND json_extract(p.data,'$.state.status') IN ('pending','running')
            ) ELSE 0 END
            """ : "0"
        // OpenCode stores per-response counters. Its session and step-finish
        // aggregates describe the same work, so neither is summed a second time.
        let sql = """
            SELECT m.session_id, \(role), m.time_updated,
                   json_extract(m.data,'$.time.completed'), json_extract(m.data,'\(model)'),
                   COALESCE(json_extract(m.data,'$.tokens.total'),
                     json_extract(m.data,'$.tokens.input') + json_extract(m.data,'$.tokens.output')
                     + IFNULL(json_extract(m.data,'$.tokens.cache.read'),0)
                     + IFNULL(json_extract(m.data,'$.tokens.cache.write'),0)
                     + IFNULL(json_extract(m.data,'$.tokens.reasoning'),0)),
                   \(archive), \(waiting), json_type(m.data,'$.error') IS NOT NULL, \(busy)
            FROM \(messages) m JOIN \(sessions) s ON s.id=m.session_id
            WHERE json_valid(m.data) AND \(role) IN ('user','assistant','idle')
              \(filter)
            ORDER BY \(order) DESC,m.id DESC
            """
        try db.rows(sql) { row in
            let completed = dbDate(row, 3)
            guard let date = completed ?? dbDate(row, 2) else { return }
            // A write committed between capturing the poll time and opening
            // SQLite will already be part of this stamp. Revisit it when due.
            guard date <= now else {
                nextUpdate = min(nextUpdate, date)
                return
            }
            observe(date)
            let kind = dbText(row, 1)
            if kind == "assistant" && (completed != nil || sqlite3_column_int64(row, 5) > 0) {
                record(at: date, row: row, amount: 5, model: 4)
            }
            guard seen.insert(dbText(row, 0)).inserted, now.timeIntervalSince(date) < 900,
                  kind != "idle", sqlite3_column_type(row, 6) == SQLITE_NULL,
                  sqlite3_column_int(row, 8) == 0 else { return }
            let pending = sqlite3_column_int(row, 7) != 0
            if pending || completed == nil || sqlite3_column_int(row, 9) != 0 { recent.append((date, pending)) }
        }
    }

    mutating func hermes(_ db: ReadOnlyDatabase, now: Date) throws {
        let session = try db.columns("sessions")
        let ledger = try db.columns("session_model_usage")
        let hasLedger = ledger.isSuperset(of: ["session_id", "model", "last_seen", "input_tokens", "output_tokens"])
        let archive = session.contains("archived") ? "s.archived" : "0"
        let current = try db.columns("messages").contains("active") ? "AND m.active=1" : ""
        var seen = Set<String>()
        try db.rows("""
            SELECT m.session_id, m.timestamp, m.role, m.finish_reason, s.ended_at, \(archive)
            FROM messages m JOIN sessions s ON s.id=m.session_id
            WHERE m.role IN ('user','assistant','tool') \(current)
            ORDER BY m.timestamp DESC,m.id DESC
            """) { row in
                guard let date = dbDate(row, 1), date <= now else { return }
                observe(date)
                guard now.timeIntervalSince(date) < 900, seen.insert(dbText(row, 0)).inserted,
                      dbDate(row, 4) == nil, sqlite3_column_int(row, 5) == 0 else { return }
                let pending = dbText(row, 3) == "tool_calls"
                if pending || dbText(row, 2) != "assistant" { recent.append((date, pending)) }
            }

        // The Hermes ledger is cumulative per session/model/task, not per
        // message. Count each row once at its last observation. Reasoning is
        // part of output. Empty-task rows replace the session-level totals.
        func amount(_ fields: Set<String>) -> String {
            ["input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens"]
                .filter(fields.contains).map { "IFNULL(\($0),0)" }.joined(separator: "+")
        }
        if hasLedger {
            let tokens = amount(ledger)
            try db.rows("SELECT last_seen, model, \(tokens) FROM session_model_usage WHERE (\(tokens))>0") { row in
                if let date = dbDate(row, 0), date <= now { record(at: date, row: row, amount: 2, model: 1) }
            }
        }
        guard session.isSuperset(of: ["model", "input_tokens", "output_tokens"]) else { return }
        let last = session.contains("last_activity_at") ? "last_activity_at," : ""
        let main = ledger.contains("task") ? "AND IFNULL(u.task,'')=''" : ""
        let fallback = hasLedger
            ? "AND NOT EXISTS (SELECT 1 FROM session_model_usage u WHERE u.session_id=s.id \(main))" : ""
        let tokens = amount(session)
        try db.rows("""
            SELECT COALESCE(\(last) ended_at, started_at), model, \(tokens)
            FROM sessions s WHERE (\(tokens))>0 \(fallback)
            """) { row in
                if let date = dbDate(row, 0), date <= now { record(at: date, row: row, amount: 2, model: 1) }
            }
    }
}
