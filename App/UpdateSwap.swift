import Foundation

/// A private directory beside the installed app keeps both halves of the
/// exchange on the same volume. Never roll back over a subsequent installation.
struct UpdateSwap: Sendable {
    let installed: URL
    let staged: URL
    let oldID: String
    let newID: String

    static func destination(forBackup backup: URL) -> URL? {
        let directory = backup.deletingLastPathComponent()
        let prefix = ".Orbit-update-"
        let name = directory.lastPathComponent
        guard backup.pathExtension == "app", name.hasPrefix(prefix),
              UUID(uuidString: String(name.dropFirst(prefix.count))) != nil else { return nil }
        return directory.deletingLastPathComponent().appending(path: backup.lastPathComponent)
    }

    static func identity(_ url: URL) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { return nil }
        return "\(info.st_dev):\(info.st_ino)"
    }

    var swapped: Bool {
        Self.identity(installed) == newID && Self.identity(staged) == oldID
    }

    func exchange() throws {
        guard Self.identity(installed) == oldID, Self.identity(staged) == newID,
              oldID != newID else { throw CocoaError(.fileWriteFileExists) }
        try swapPaths()
    }

    func restore() throws {
        guard swapped else { throw CocoaError(.fileWriteFileExists) }
        try swapPaths()
    }

    private func swapPaths() throws {
        guard renamex_np(installed.path, staged.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    func discardUninstalledUpdate() {
        guard Self.identity(installed) == oldID, Self.identity(staged) == newID else { return }
        try? FileManager.default.removeItem(at: staged)
        rmdir(staged.deletingLastPathComponent().path)
    }
}
