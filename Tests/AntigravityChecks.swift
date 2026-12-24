import Foundation
import SQLite3

@main
struct AntigravityChecks {
    enum Failure: Error { case fixture, live }

    static func varint(_ number: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        var value = number
        while value >= 128 {
            bytes.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        return bytes + [UInt8(value)]
    }

    static func number(_ key: Int, _ value: Int) -> [UInt8] {
        varint(key * 8) + varint(value)
    }

    static func bytes(_ key: Int, _ data: [UInt8]) -> [UInt8] {
        varint(key * 8 + 2) + varint(data.count) + data
    }

    static func text(_ key: Int, _ string: String) -> [UInt8] { bytes(key, Array(string.utf8)) }

    static func timestamp(_ date: Date) -> [UInt8] {
        bytes(1, number(1, Int(date.timeIntervalSince1970)))
    }

    static func statement(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.fixture }
    }

    static func fixture(_ url: URL, source: Int = 17) throws -> OpaquePointer {
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let db = handle else { throw Failure.fixture }
        try statement(db, """
        CREATE TABLE trajectory_meta(source INTEGER);
        INSERT INTO trajectory_meta VALUES(\(source));
        CREATE TABLE steps(idx INTEGER PRIMARY KEY, metadata BLOB);
        CREATE TABLE gen_metadata(idx INTEGER PRIMARY KEY, data BLOB);
        """)
        return db
    }

    static func insert(_ db: OpaquePointer, _ value: [UInt8], generation: Bool = false) throws {
        let encoded = value.map { String(format: "%02x", $0) }.joined()
        let table = generation ? "gen_metadata(data)" : "steps(metadata)"
        try statement(db, "INSERT INTO \(table) VALUES(x'\(encoded)')")
    }

    static func add(_ db: OpaquePointer, time: Date, model: String?, id: String, input: Int) throws {
        let counts = number(2, input) + number(3, 7) + number(4, 2) + number(5, 17)
        let usage = counts + number(9, 4) + number(10, 3) + text(7, id)
        try insert(db, timestamp(time) + bytes(9, usage))
        if let model {
            let chat = text(1, "ignored") + bytes(4, usage) + text(19, model)
            try insert(db, bytes(1, chat), generation: true)
        }
    }

    static func main() async throws {
        let fs = FileManager.default
        let root = fs.temporaryDirectory.appending(path: UUID().uuidString)
        try fs.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fs.removeItem(at: root) }
        func path() -> URL { root.appending(path: UUID().uuidString + ".db") }
        let meter = AntigravityMeter(directory: root)
        let today = Calendar.current.startOfDay(for: Date())
        let now = today.addingTimeInterval(36000)
        func day(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: now)! }
        let empty = await meter.measure(at: now)
        precondition(empty.days.count == 112 && empty.days.allSatisfy { $0 == nil })

        let file = path()
        let db = try fixture(file)
        try add(db, time: day(-112), model: "outside", id: "a", input: 400)
        try add(db, time: day(-111), model: "older", id: "b", input: 1)
        try insert(db, timestamp(day(-1)) + bytes(9, number(2, 0)))
        try add(db, time: today, model: "alpha", id: "c", input: 2)
        try add(db, time: today, model: "alpha", id: "c", input: 2)
        try add(db, time: now, model: nil, id: "d", input: 3)
        try insert(db, timestamp(now) + bytes(9, [0x80]))
        try insert(db, [0x0a, 0xff, 0xff])
        try insert(db, [0x0a, 0x88], generation: true)
        sqlite3_close(db)
        let duplicate = path()
        try fs.copyItem(at: file, to: duplicate)
        let nonCLI = try fixture(path(), source: 22)
        try add(nonCLI, time: now, model: "ignored", id: "foreign", input: 500)
        sqlite3_close(nonCLI)
        try fs.createSymbolicLink(at: path(), withDestinationURL: file)
        try Data("unrecognized".utf8).write(to: path())

        var result = await meter.measure(at: now)
        precondition(result.days[0] == 27 && result.days[1] == nil && result.days[110] == 0)
        precondition(result.days[111] == 57 && result.leaders == ["alpha": 28] && result.latest == now)
        precondition(result.events == [UsageEvent(date: today, model: "alpha", tokens: 28),
                                       UsageEvent(date: now, model: "", tokens: 29)])
        let repeated = await meter.measure(at: now)
        precondition(repeated == result)
        try fs.removeItem(at: duplicate)
        var writer: OpaquePointer?
        guard sqlite3_open(file.path, &writer) == SQLITE_OK, let writer else { throw Failure.fixture }
        try statement(writer, "PRAGMA journal_mode=WAL")
        try add(writer, time: now.addingTimeInterval(1), model: "beta-tiered-high", id: "e", input: 10)
        result = await meter.measure(at: now.addingTimeInterval(2))
        precondition(result.days[111] == 93 && result.leaders["beta-tiered-high"] == 36)
        try add(writer, time: now.addingTimeInterval(3), model: "alpha", id: "f", input: 5)
        result = await meter.measure(at: now.addingTimeInterval(4))
        precondition(result.days[111] == 124 && result.leaders["alpha"] == 59)
        sqlite3_close(writer)
        result = await meter.measure(at: day(1))
        precondition(result.days[110] == 124 && result.days[111] == nil && result.days[0] == nil)
        precondition(result.events.isEmpty && result.leaders.isEmpty)
        try fs.removeItem(at: file)
        result = await meter.measure(at: now)
        precondition(result == empty)
        print("Antigravity CLI metadata checks OK")
        if CommandLine.arguments.contains("--live") {
            let live = await AntigravityMeter().measure(at: Date())
            guard live.days.count == 112, live.latest != nil,
                  live.days.contains(where: { $0 != nil }),
                  live.events.map(\.tokens).reduce(0, +) == live.days[111] ?? 0 else { throw Failure.live }
            print("Antigravity CLI read-only check OK")
        }
    }
}
