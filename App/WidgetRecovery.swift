import AppKit

/// WidgetKit may keep Glance running across a bundle exchange. Launch Services
/// still reports the original path, so compare the mapped executable with the
/// file at that path before asking a process to exit.
enum WidgetRecovery {
    private static let binary = "Contents/PlugIns/Glance.appex/Contents/MacOS/Glance"

    private struct FileID: Equatable {
        let device: UInt32
        let inode: UInt64

        static func onDisk(_ app: URL) -> Self? {
            let url = app.appending(path: binary)
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_mode & 0o111 != 0 else { return nil }
            return Self(device: UInt32(bitPattern: info.st_dev), inode: info.st_ino)
        }

        static func mapped(by pid: pid_t, installed: URL) -> Self? {
            var region = proc_regionwithpathinfo()
            let size = Int32(MemoryLayout.size(ofValue: region))
            // Only accept the executable's initial text mapping. If macOS
            // can't identify the file, leave the process alone.
            guard proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, 0, &region, size) == size,
                  region.prp_prinfo.pri_offset == 0,
                  region.prp_prinfo.pri_protection & UInt32(VM_PROT_EXECUTE) != 0 else { return nil }
            let path = withUnsafeBytes(of: region.prp_vip.vip_path) {
                String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            let info = region.prp_vip.vip_vi.vi_stat
            guard path.hasSuffix("/" + binary), info.vst_ino != 0 else { return nil }
            // A still-linked copy moved elsewhere can be a separate install.
            if info.vst_nlink != 0 {
                let source = URL(fileURLWithPath: String(path.dropLast(binary.count + 1)), isDirectory: true)
                let trash = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash")
                guard source.path == installed.path ||
                      source.deletingLastPathComponent().path == trash.path ||
                      UpdateSwap.destination(forBackup: source)?.path == installed.path else { return nil }
            }
            return Self(device: info.vst_dev, inode: info.vst_ino)
        }
    }

    private static func startTime(_ pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard pid > 1, pid != getpid(),
              proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == getuid(), info.pbi_ruid == getuid() else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    /// The updater knows which bundle was replaced. At launch the previous
    /// bundle may already have been deleted by Finder or an older updater.
    @MainActor @discardableResult
    static func retireStale(installed: URL, replaced: URL? = nil,
                            widgetID: String = "io.github.chenshanghu749beep.AgentPulseNext.Glance") async -> Bool {
        var candidates = NSRunningApplication.runningApplications(withBundleIdentifier: widgetID)
        if candidates.isEmpty {
            // Launch Services can briefly lose the registration during a swap.
            try? await Task.sleep(for: .milliseconds(100))
            candidates = NSRunningApplication.runningApplications(withBundleIdentifier: widgetID)
        }
        guard !candidates.isEmpty else { return false }
        let installed = installed.resolvingSymlinksInPath()
        let path = installed.appending(path: binary).path
        guard let current = FileID.onDisk(installed) else { return false }
        let previous = replaced.flatMap(FileID.onDisk)
        if replaced != nil && previous == nil { return false }
        var retiring = [pid_t: UInt64]()
        for app in candidates {
            let pid = app.processIdentifier
            guard let started = startTime(pid),
                  app.executableURL?.resolvingSymlinksInPath().path == path,
                  let loaded = FileID.mapped(by: pid, installed: installed), loaded != current,
                  previous == nil || loaded == previous,
                  FileID.onDisk(installed) == current,
                  !app.isTerminated, startTime(pid) == started else { continue }
            if kill(pid, SIGTERM) == 0 { retiring[pid] = started }
        }
        guard !retiring.isEmpty else { return false }
        // Don't block the main thread or force-quit an unresponsive extension.
        for _ in 0..<20 {
            if retiring.allSatisfy({ startTime($0.key) != $0.value }) { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }
}
