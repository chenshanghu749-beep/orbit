import Foundation

enum AntigravityPaths {
    static func isDirectory(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    // T3 isolates each ACP provider in a hashed directory. Do not follow
    // symlinks or descend into other T3 stores.
    static func t3Roots(home: URL) -> [URL] {
        var base = home
        for component in [".t3", "userdata", "providers", "antigravity"] {
            base.appendPathComponent(component, isDirectory: true)
            guard isDirectory(base) else { return [] }
        }
        let profiles = (try? FileManager.default.contentsOfDirectory(at: base,
            includingPropertiesForKeys: [], options: [.skipsHiddenFiles])) ?? []
        return profiles.compactMap { profile in
            let name = profile.lastPathComponent
            guard name.utf8.count == 64, name.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  isDirectory(profile) else { return nil }
            let root = profile.appendingPathComponent("antigravity-acp", isDirectory: true)
            return isDirectory(root) ? root : nil
        }
    }
}
