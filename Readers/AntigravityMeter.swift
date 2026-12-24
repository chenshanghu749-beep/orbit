import Foundation
import SQLite3

/// The agy CLI stores a separate trajectory database per saved conversation.
/// Quota, authentication, live process state and IDE sessions are outside this reader.
actor AntigravityMeter {
    private struct Snapshot {
        let stamp: [FileStamp]
        var latest: Date?
        var samples: [Sample] = []
    }
    private struct Sample {
        let time: Date
        let message: Int?
        let amount: Int
        let model: String?
    }
    private struct FileStamp: Equatable {
        let inode: ino_t
        let size: off_t
        let seconds: Int
        let nanos: Int

        init?(_ path: String) {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    private let home: URL
    private var previous = [URL: Snapshot]()

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    func measure(at now: Date) -> UsageSlice {
        var result = UsageSlice(days: Array(repeating: nil, count: 112))
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let days = Dictionary(uniqueKeysWithValues: (0..<112).map {
            (calendar.date(byAdding: .day, value: $0 - 111, to: today)!, $0)
        })
        var seen = Set<Int>()
        var cache = [URL: Snapshot]()
        defer { previous = cache }
        let roots = [home.appending(path: ".gemini/antigravity-cli")] + AntigravityPaths.t3Roots(home: home)
        let files = roots.flatMap { root -> [URL] in
            let directory = root.appendingPathComponent("conversations", isDirectory: true)
            guard AntigravityPaths.isDirectory(directory) else { return [] }
            return (try? FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [], options: [.skipsHiddenFiles])) ?? []
        }

        for file in files.sorted(by: { $0.path < $1.path }) where file.pathExtension == "db" {
            guard UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil,
                  let base = FileStamp(file.path) else { continue }
            let wal = FileStamp(file.path + "-wal")
            let stamp = [base] + [wal].compactMap { $0 }
            let snapshot: Snapshot
            if let saved = previous[file], saved.stamp == stamp {
                snapshot = saved
            } else {
                guard let read = read(file, stamp: stamp, hasWAL: wal != nil) else { continue }
                snapshot = read
            }
            cache[file] = snapshot
            if let latest = snapshot.latest, latest <= now { result.latest = max(result.latest ?? latest, latest) }
            for item in snapshot.samples where item.time <= now {
                guard let index = days[calendar.startOfDay(for: item.time)] else { continue }
                if let message = item.message, !seen.insert(message).inserted { continue }
                let old = result.days[index] ?? 0
                guard item.amount <= Int.max - old else { continue }
                result.days[index] = old + item.amount
                guard index == 111, item.amount > 0 else { continue }
                if let name = item.model { result.leaders[name, default: 0] += item.amount }
                result.events.append(UsageEvent(date: item.time, model: item.model ?? "", tokens: item.amount))
            }
        }
        result.events.sort { $0.date < $1.date }
        return result
    }

    private func read(_ file: URL, stamp: [FileStamp], hasWAL: Bool) -> Snapshot? {
        var handle: OpaquePointer?
        // Only join an existing WAL if its shared memory already exists. In the
        // ordinary closed-file case SQLite must not create journal sidecars.
        let live = hasWAL && FileStamp(file.path + "-shm") != nil
        let uri = file.absoluteString + (live ? "?mode=ro" : "?mode=ro&immutable=1")
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(uri, &handle, flags, nil) == SQLITE_OK, let db = handle,
              sqlite3_exec(db, "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON; BEGIN", nil, nil, nil) == SQLITE_OK
        else { return nil }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        // CORTEX_TRAJECTORY_SOURCE_CLI = 17. No IDE or imported trajectories.
        guard sqlite3_prepare_v2(db, "SELECT source FROM trajectory_meta LIMIT 1", -1, &query, nil) == SQLITE_OK,
              sqlite3_step(query) == SQLITE_ROW, sqlite3_column_int(query, 0) == 17 else { return nil }

        var snapshot = Snapshot(stamp: stamp)
        var models = [Int: String]()
        // Match a ChatModelMetadata.response_model to the step by message ID.
        // A generation and its step represent the same work. Only count the step.
        _ = visit(db, table: "gen_metadata", column: "data") { entry in
            guard let chat = entry.fields([1])?[1]?.bytes?.fields([4, 19, 22]),
                  let usage = chat[4]?.bytes?.fields([7, 11]),
                  let id = messageID(usage),
                  let name = chat[22]?.bytes?.model ?? chat[19]?.bytes?.model else { return }
            models[id] = name
        }
        let complete = visit(db, table: "steps", column: "metadata") { entry in
            guard let step = entry.fields([1, 8, 9, 24]), let time = step[1]?.bytes?.date else { return }
            snapshot.latest = max(snapshot.latest ?? time, time, step[8]?.bytes?.date ?? time)
            // ModelUsageStats: input, output, cache_write, cache_read. Output
            // already includes thinking and response tokens (fields 9 and 10).
            guard let usage = step[9]?.bytes?.fields([2, 3, 4, 5, 7, 11]) else { return }
            var total: Int?
            for key in 2...5 {
                guard let field = usage[key] else { continue }
                guard let amount = field.number, amount < Int.max / 4096 else { return }
                total = (total ?? 0) + amount
            }
            guard let total else { return }
            let id = messageID(usage)
            let name = id.flatMap { models[$0] } ?? step[24]?.bytes?.fields([8])?[8]?.bytes?.model
            snapshot.samples.append(Sample(time: time, message: id, amount: total, model: name))
        }
        return complete ? snapshot : nil
    }

    private func messageID(_ fields: [Int: Wire.Field]) -> Int? {
        // Only an ephemeral hash is needed for joins and deduplication.
        (fields[7]?.bytes?.smallData ?? fields[11]?.bytes?.smallData)?.hashValue
    }

    private func visit(_ db: OpaquePointer, table: String, column: String, body: (Wire) -> Void) -> Bool {
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        let sql = "SELECT rowid FROM \(table) WHERE length(\(column)) > 0"
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return false }
        while !Task.isCancelled {
            let code = sqlite3_step(query)
            guard code == SQLITE_ROW else { return code == SQLITE_DONE }
            var blob: OpaquePointer?
            guard sqlite3_blob_open(db, "main", table, column, sqlite3_column_int64(query, 0), 0, &blob) == SQLITE_OK,
                  let blob else { return false }
            body(Wire(blob: blob, start: 0, end: Int(sqlite3_blob_bytes(blob))))
            sqlite3_blob_close(blob)
        }
        return false
    }

    /// Read only selected Protobuf fields through SQLite's incremental BLOB API.
    /// Length-delimited fields such as prompts and tool arguments are skipped by
    /// offset. No chat payload column, message text or response body is fetched.
    private struct Wire {
        let blob: OpaquePointer
        let start: Int
        let end: Int
        struct Field {
            var number: Int?
            var bytes: Wire?
        }

        var smallData: Data? {
            guard (1...256).contains(end - start) else { return nil }
            var result = Data(count: end - start)
            let rc = result.withUnsafeMutableBytes {
                sqlite3_blob_read(blob, $0.baseAddress, Int32($0.count), Int32(start))
            }
            return rc == SQLITE_OK ? result : nil
        }

        var model: String? {
            guard let data = smallData, data.count <= 128, let name = String(data: data, encoding: .utf8),
                  name.first?.isLetter == true || name.first?.isNumber == true,
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.:/+".contains($0)) })
            else { return nil }
            return name
        }

        var date: Date? {
            guard let stamp = fields([1, 2]), let seconds = stamp[1]?.number,
                  (1..<253402300800).contains(seconds) else { return nil }
            let nanos = stamp[2]?.number ?? 0
            guard nanos < 1_000_000_000 else { return nil }
            return Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1e9)
        }

        private func varint(_ cursor: inout Int) -> UInt64? {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                var byte: UInt8 = 0
                guard cursor < end, sqlite3_blob_read(blob, &byte, 1, Int32(cursor)) == SQLITE_OK,
                      shift < 63 || byte < 2 else { return nil }
                cursor += 1
                value |= UInt64(byte & 127) << shift
                if byte < 128 { return value }
            }
            return nil
        }

        func fields(_ wanted: Set<Int>) -> [Int: Field]? {
            var cursor = start
            var result = [Int: Field]()
            while cursor < end {
                guard let tag = varint(&cursor), tag >= 8, tag <= UInt32.max else { return nil }
                let key = Int(tag >> 3)
                switch tag & 7 {
                case 0:
                    guard let value = varint(&cursor) else { return nil }
                    if wanted.contains(key) { result[key] = Field(number: Int(exactly: value)) }
                case 1: cursor += 8
                case 2:
                    guard let count = varint(&cursor), count <= end - cursor else { return nil }
                    let next = cursor + Int(count)
                    if wanted.contains(key) { result[key] = Field(bytes: Wire(blob: blob, start: cursor, end: next)) }
                    cursor = next
                case 5: cursor += 4
                default: return nil
                }
            }
            return cursor == end ? result : nil
        }
    }
}
