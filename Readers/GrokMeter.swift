import Darwin
import Foundation

/// The two available Grok CLI metadata files expose a per-session context snapshot.
/// Attribute contextTokensUsed once to the last active day and primary model.
/// Never emit an incremental UsageEvent from a context snapshot. A resumed
/// session can move between days and its context can shrink after compaction.
actor GrokMeter {
    private struct Signals: Decodable {
        let contextTokensUsed: Int
        let primaryModelId: String?
    }

    private struct Summary: Decodable {
        let last_active_at: String?
        let updated_at: String?
        let current_model_id: String?
    }

    private struct Snapshot {
        let time: Date
        let tokens: Int
        let model: String?
    }

    private struct Stamp: Equatable {
        let inode: ino_t
        let size: off_t
        let seconds: Int
        let nanos: Int

        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  (1...1024 * 1024).contains(info.st_size) else { return nil }
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    private struct Entry {
        let signals: Stamp
        let summary: Stamp
        let sample: Snapshot
    }

    private var cache: [URL: Entry] = [:]
    private let directory: URL
    private static let count = 112

    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".grok/sessions")) {
        self.directory = directory
    }

    func measure(at now: Date) -> UsageSlice {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var result = UsageSlice(days: Array(repeating: nil, count: Self.count))
        var sessions = [UUID: Snapshot]()
        var next = [URL: Entry]()
        for workspace in folders(in: directory) {
            for folder in folders(in: workspace) {
                guard let id = UUID(uuidString: folder.lastPathComponent),
                      let entry = snapshot(in: folder) else { continue }
                next[folder] = entry
                let sample = entry.sample
                guard sample.time <= now else { continue }
                if let previous = sessions[id], previous.time >= sample.time { continue }
                sessions[id] = sample
            }
        }
        cache = next
        for sample in sessions.values {
            result.latest = max(result.latest ?? sample.time, sample.time)
            let date = calendar.startOfDay(for: sample.time)
            guard let ago = calendar.dateComponents([.day], from: date, to: today).day,
                  (0..<Self.count).contains(ago) else { continue }
            let index = Self.count - 1 - ago
            result.days[index] = adding(sample.tokens, to: result.days[index] ?? 0)
            if ago == 0, sample.tokens > 0, let model = sample.model {
                result.leaders[model] = adding(sample.tokens, to: result.leaders[model] ?? 0)
            }
        }
        return result
    }

    private func adding(_ count: Int, to sum: Int) -> Int {
        sum + min(count, Int.max - sum)
    }

    private func folders(in root: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        func isFolder(_ url: URL) -> Bool {
            guard let value = try? url.resourceValues(forKeys: keys) else { return false }
            return value.isDirectory == true && value.isSymbolicLink != true
        }
        guard isFolder(root),
              let children = try? FileManager.default.contentsOfDirectory(at: root,
                  includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        return children.filter(isFolder).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func snapshot(in folder: URL) -> Entry? {
        // Only the two metadata files are needed. Never read prompts or chat history.
        let signalsURL = folder.appending(path: "signals.json")
        let summaryURL = folder.appending(path: "summary.json")
        guard let signalStamp = Stamp(signalsURL), let summaryStamp = Stamp(summaryURL) else { return nil }
        if let old = cache[folder], old.signals == signalStamp, old.summary == summaryStamp { return old }
        guard let signals: Signals = metadata(signalsURL, stamp: signalStamp),
              signals.contextTokensUsed >= 0,
              let summary: Summary = metadata(summaryURL, stamp: summaryStamp),
              let stamp = summary.last_active_at ?? summary.updated_at,
              let time = (try? Date(stamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                    ?? (try? Date(stamp, strategy: .iso8601)) else { return nil }
        let model = [signals.primaryModelId, summary.current_model_id]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && $0.utf8.count <= 128 }
        return Entry(signals: signalStamp, summary: summaryStamp,
                     sample: Snapshot(time: time, tokens: signals.contextTokensUsed, model: model))
    }

    private func metadata<T: Decodable>(_ path: URL, stamp: Stamp) -> T? {
        let fd = open(path.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_ino == stamp.inode else { return nil }
        var bytes = Data(count: Int(stamp.size))
        let n = bytes.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, 0) }
        guard n == stamp.size, Stamp(path) == stamp else { return nil }
        return try? JSONDecoder().decode(T.self, from: bytes)
    }
}
