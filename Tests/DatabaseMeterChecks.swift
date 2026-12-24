import Foundation
import SQLite3

@main
struct DatabaseMeterChecks {
    enum Failure: Error {
        case fixture, read, counts, signals, rollover, changedFiles
        case v2Run, v2Wait, v2ToolStep, v2Idle, migration, cachedState
    }

    private static func create(_ url: URL) throws -> OpaquePointer {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else { throw Failure.fixture }
        return handle
    }

    private static func apply(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.fixture }
    }

    static func main() async throws {
        let fm = FileManager.default
        if CommandLine.arguments.contains("--live") {
            let meter = DatabaseMeter()
            let now = Date()
            let readings = await meter.measure(at: now)
            let again = await meter.measure(at: now)
            guard readings == again, readings.keys.sorted() == ["hermes", "opencode"],
                  readings.values.allSatisfy({ row in
                      row.signal.latest != nil && row.usage.days.count == 112 &&
                      row.usage.days.compactMap { $0 }.contains(where: { $0 > 0 }) &&
                      row.usage.events.map(\.tokens).reduce(0, +) == (row.usage.days[111] ?? 0)
                  }) else { print("Local database reader could not verify both sources"); exit(1) }
            print("DatabaseMeter live read OK")
            return
        }

        let home = fm.temporaryDirectory.appendingPathComponent("test # " + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: home) }
        let meter = DatabaseMeter(home: home)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let now = calendar.date(byAdding: .hour, value: 12, to: today)!
        let sec = Int(now.timeIntervalSince1970)
        let ms = sec * 1000
        let prior = Int(today.timeIntervalSince1970) - 1
        guard await meter.measure(at: now).isEmpty, !fm.fileExists(atPath: home.path) else { throw Failure.changedFiles }
        let openURL = home.appendingPathComponent(".local/share/opencode/opencode.db")
        let hermesURL = home.appendingPathComponent(".hermes/state.db")
        let open = try create(openURL)
        defer { sqlite3_close(open) }
        let hermes = try create(hermesURL)
        defer { sqlite3_close(hermes) }
        try apply(open, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE session(id TEXT PRIMARY KEY, time_archived INTEGER);
            CREATE TABLE message(id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT);
            CREATE TABLE part(message_id TEXT, data TEXT);
            INSERT INTO session VALUES('a',NULL),('b',NULL),('c',\(ms));
            INSERT INTO message VALUES
             ('1','a',\(prior*1000),\(prior*1000),'{"role":"assistant","time":{"completed":\(prior*1000)},"tokens":{"total":10}}'),
             ('2','a',\(ms-500),\(ms-500),'{"role":"assistant","time":{"completed":\(ms-500)},"modelID":"beta","tokens":{"total":20,"input":3,"output":1,"cache":{"read":15},"reasoning":1}}'),
             ('3','a',\(ms),\(ms),'{"role":"assistant","modelID":"beta","tokens":{"input":3,"output":5,"cache":{"read":9,"write":1},"reasoning":2}}'),
             ('4','b',\(ms),\(ms),'{"role":"user"}'),('5','c',\(ms),\(ms),'{"role":"user"}'),
             ('6','c',\(ms),\(ms),'invalid');
            INSERT INTO part VALUES ('3','{"type":"tool","state":{"status":"running"}}');
            """)
        try apply(hermes, """
            CREATE TABLE sessions(id TEXT PRIMARY KEY, model TEXT, started_at REAL, ended_at REAL, archived INTEGER,
                                  input_tokens INTEGER, output_tokens INTEGER, cache_read_tokens INTEGER, reasoning_tokens INTEGER);
            CREATE TABLE messages(id INTEGER PRIMARY KEY, session_id TEXT, role TEXT, timestamp REAL, finish_reason TEXT, active INTEGER);
            CREATE TABLE session_model_usage(session_id TEXT, model TEXT, task TEXT, last_seen REAL, input_tokens INTEGER,
                                        output_tokens INTEGER, cache_read_tokens INTEGER, cache_write_tokens INTEGER, reasoning_tokens INTEGER);
            INSERT INTO sessions VALUES('a','large',\(prior),NULL,0,4,6,10,3),
                                       ('b','small',\(prior),\(prior),0,4,1,5,0),('c','tiny',\(sec),NULL,0,0,0,0,0);
            INSERT INTO messages VALUES(1,'a','assistant',\(sec),'tool_calls',1),(2,'b','user',\(sec),NULL,1),
                                      (3,'c','user',\(sec),NULL,1),(4,'c','assistant',\(sec),'stop',0);
            INSERT INTO session_model_usage VALUES('a','large','',\(sec),4,6,10,0,3),
                                                 ('a','small','compression',\(sec),2,1,0,1,0);
            """)
        let before = try Data(contentsOf: hermesURL)
        var readings = await meter.measure(at: now)
        guard let o = readings["opencode"], let h = readings["hermes"] else { throw Failure.read }
        guard o.usage.days.count == 112, o.usage.days.suffix(3).elementsEqual([nil, 10, 40]),
              o.usage.leaders == ["beta": 40], o.usage.events.count == 2,
              o.usage.events[0].date == now.addingTimeInterval(-0.5),
              h.usage.days.suffix(3).elementsEqual([nil, 10, 24]), h.usage.leaders == ["large":20,"small":4],
              h.usage.events.count == 2 else { throw Failure.counts }
        guard [o, h].allSatisfy({ $0.signal == AgentSignal(active: 1, pending: 1, latest: now) }) else {
            throw Failure.signals
        }
        guard try Data(contentsOf: hermesURL) == before, !fm.fileExists(atPath: hermesURL.path + "-wal"),
              !fm.fileExists(atPath: hermesURL.path + "-shm") else { throw Failure.changedFiles }
        try apply(open, """
            UPDATE part SET data='{"type":"tool","state":{"status":"completed"}}';
            INSERT INTO message VALUES ('7','b',\(ms+1),\(ms+1),'{"role":"assistant","time":{"completed":\(ms+1)},"tokens":{"total":7}}');
            """)
        try apply(hermes, """
            DROP TABLE session_model_usage;
            INSERT INTO messages VALUES (5,'a','assistant',\(sec+1),'stop',1);
            """)
        readings = await meter.measure(at: now.addingTimeInterval(1))
        guard readings["opencode"]?.usage.days[111] == 47, readings["opencode"]?.signal.pending == 0,
              readings["opencode"]?.signal.active == 1, readings["hermes"]?.signal.active == 1,
              readings["hermes"]?.signal.pending == 0, readings["hermes"]?.usage.days[110] == 30 else {
            throw Failure.signals
        }
        readings = await meter.measure(at: now.addingTimeInterval(901))
        guard readings.count == 2, readings.values.allSatisfy({ $0.signal.pending + $0.signal.active == 0 }) else {
            throw Failure.signals
        }
        let next = calendar.date(byAdding: .day, value: 1, to: now)!
        readings = await meter.measure(at: next)
        guard readings["opencode"]?.usage.days[110] == 47, readings.values.allSatisfy({
            $0.usage.days[111] == nil && $0.usage.events.isEmpty && $0.usage.leaders.isEmpty
        }) else { throw Failure.rollover }
        try await openCodeV2(open, meter: meter, now: now)
        print("DatabaseMeter synthetic checks OK")
    }

    private static func openCodeV2(_ db: OpaquePointer, meter: DatabaseMeter, now: Date) async throws {
        let ms = Int(now.timeIntervalSince1970) * 1000
        try apply(db, """
            DROP TABLE part;
            DROP TABLE message;
            DROP TABLE session;
            CREATE TABLE session_v2(id TEXT PRIMARY KEY, time_archived INTEGER, time_busy INTEGER, time_idle INTEGER);
            CREATE TABLE session_message(id TEXT PRIMARY KEY, session_id TEXT, type TEXT, seq INTEGER,
                                         time_created INTEGER, time_updated INTEGER, data TEXT);
            CREATE TABLE session_part(message_id TEXT, type TEXT, data TEXT);
            INSERT INTO session_v2 VALUES ('a',NULL,\(ms),NULL);
            INSERT INTO session_message VALUES
              ('1','a','user',1,\(ms),\(ms),'{}'),
              ('2','a','assistant',2,\(ms),\(ms),'{"model":{"id":"alpha"}}');
            """)
        let running = await meter.measure(at: now)["opencode"]
        guard running?.signal == AgentSignal(active: 1, latest: now) else { throw Failure.v2Run }
        try apply(db, """
            INSERT INTO session_part VALUES ('2','tool','{"state":{"status":"running"}}');
            """)
        let waiting = await meter.measure(at: now)["opencode"]
        guard waiting?.signal == AgentSignal(pending: 1, latest: now) else { throw Failure.v2Wait }
        try apply(db, """
            UPDATE session_part SET data='{"state":{"status":"completed"}}';
            UPDATE session_message SET data='{"model":{"id":"alpha"},"time":{"completed":\(ms)},"finish":"tool-calls",
              "tokens":{"input":3,"output":5,"reasoning":2,"cache":{"read":9,"write":1}}}' WHERE id='2';
            """)
        let step = await meter.measure(at: now)["opencode"]
        guard step?.signal == AgentSignal(active: 1, latest: now),
              step?.usage.events == [UsageEvent(date: now, model: "alpha", tokens: 20)] else { throw Failure.v2ToolStep }
        // An interrupted assistant can leave a dangling tool and no completion.
        try apply(db, """
            INSERT INTO session_message VALUES
              ('3','a','assistant',3,\(ms),\(ms),'{}'),
              ('4','a','idle',4,\(ms),\(ms),'{"outcome":"interrupted"}');
            INSERT INTO session_part VALUES ('3','tool','{"state":{"status":"pending"}}');
            UPDATE session_v2 SET time_idle=\(ms);
            """)
        let idle = await meter.measure(at: now)["opencode"]
        guard idle?.signal == AgentSignal(latest: now), idle?.usage == step?.usage else { throw Failure.v2Idle }

        // Upgrades leave overlapping tables and some messages only in the old copy.
        try apply(db, """
            CREATE TABLE session(id TEXT PRIMARY KEY);
            CREATE TABLE message(id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT);
            INSERT INTO session VALUES ('a'), ('old');
            INSERT INTO message VALUES
              ('2','a',\(ms),\(ms),'{"role":"assistant","modelID":"alpha","tokens":{"total":20}}'),
              ('old-step','a',\(ms-500),\(ms-500),'{"role":"assistant","modelID":"beta","tokens":{"total":7}}'),
              ('old-user','a',\(ms),\(ms),'{"role":"user"}'),
              ('legacy','old',\(ms),\(ms),'{"role":"user"}');
            """)
        let mixed = await meter.measure(at: now)["opencode"]
        guard mixed?.signal == AgentSignal(active: 1, latest: now),
              mixed?.usage.leaders == ["alpha": 20, "beta": 7], mixed?.usage.days[111] == 27,
              mixed?.usage.events.count == 2 else { throw Failure.migration }
        // The poll clock can precede a commit already visible to its read transaction.
        try apply(db, """
            INSERT INTO session_message VALUES
              ('5','a','user',5,\(ms+1000),\(ms+1000),'{}');
            UPDATE session_v2 SET time_busy=\(ms+1000);
            """)
        let early = await meter.measure(at: now)["opencode"]
        let started = await meter.measure(at: now.addingTimeInterval(1))["opencode"]
        let expired = await meter.measure(at: now.addingTimeInterval(901))["opencode"]
        guard early == mixed, started?.signal.active == 2, expired?.signal.active == 0,
              started?.usage == mixed?.usage else { throw Failure.cachedState }
    }
}
