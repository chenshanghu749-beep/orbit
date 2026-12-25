import Foundation

/// Read-only comparison of a registered local build and the project's public
/// stable GitHub release. This type never opens, downloads or installs an app.
struct ReleaseProbe: Sendable {
    struct Asset: Sendable, Equatable {
        let url: URL
        let size: Int
        let sha256: String

        static func downloadURL(version: String) -> String {
            "https://github.com/\(repository)/releases/download/v\(version)/Orbit-\(version)-arm64.dmg"
        }

        // Check again at the download boundary, even for a caller-created Asset.
        var isValid: Bool {
            let version = String(url.deletingLastPathComponent().lastPathComponent.dropFirst())
            return url.baseURL == nil && Version(version) != nil &&
                url.absoluteString == Self.downloadURL(version: version) &&
                (1...64 * 1024 * 1024).contains(size) && sha256.utf8.count == 64 &&
                sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
    }

    struct Release: Sendable, Equatable {
        let version: String
        let build: Int?
        let url: URL
        let asset: Asset?

        init(version: String, build: Int?, url: URL, asset: Asset? = nil) {
            self.version = version
            self.build = build
            self.url = url
            self.asset = asset
        }
    }

    struct Outcome: Sendable {
        let available: Release?
        let localChecked: Bool
        let remote: Remote
    }

    enum Remote: Sendable, Equatable {
        case checked, unpublished, unavailable, disabled
    }

    private static let repository = "chenshanghu749-beep/orbit"
    private static let userAgent = "Orbit"
    // Keep the bundle identifier stable across the Orbit rename.
    static let bundleID = "io.github.chenshanghu749beep.AgentPulseNext"
    private static let endpoint = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    private static let byteLimit = 1024 * 1024

    struct Version: Comparable {
        let major: Int
        let minor: Int
        let patch: Int

        init?(_ text: String) {
            let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
            guard pieces.count == 3,
                  let major = Int(pieces[0]), let minor = Int(pieces[1]), let patch = Int(pieces[2]),
                  major >= 0, minor >= 0, patch >= 0, "\(major).\(minor).\(patch)" == text else { return nil }
            self.major = major
            self.minor = minor
            self.patch = patch
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
        }
    }

    private struct Candidate {
        let version: Version
        let release: Release
    }

    static func registeredApp(path: String) -> URL? {
        let text = path.trimmingCharacters(in: .newlines)
        guard text.hasPrefix("/"), text.utf8.count < 4096, text.hasSuffix("/out/Orbit.app"),
              text.rangeOfCharacter(from: .controlCharacters) == nil,
              !text.split(separator: "/").contains("..") else { return nil }
        return URL(fileURLWithPath: text, isDirectory: true)
    }

    static func check(version: String, build: Int, localApp: URL?, online: Bool) async -> Outcome {
        await check(version: version, build: build, localApp: localApp, online: online, fetch: requestRelease)
    }

    typealias Fetch = @Sendable (URLRequest) async throws -> (status: Int, data: Data)

    static func check(version: String, build: Int, localApp: URL?, online: Bool, fetch: Fetch) async -> Outcome {
        let local = localApp.flatMap(localCandidate)
        let (status, remote) = online ? await remoteCandidate(fetch: fetch) : (Remote.disabled, nil)
        var best: Candidate?
        if let installed = Version(version) {
            // Equal public versions cannot prove a newer build. Prefer a
            // matching local candidate when both sources have the same version.
            for candidate in [local, remote].compactMap({ $0 }) {
                let newerBuild = candidate.version == installed && build >= 0 && (candidate.release.build ?? -1) > build
                guard candidate.version > installed || newerBuild else { continue }
                if let best, best.version >= candidate.version { continue }
                best = candidate
            }
        }
        return Outcome(available: best?.release, localChecked: local != nil, remote: status)
    }

    private static func localCandidate(_ app: URL) -> Candidate? {
        guard app.isFileURL, app.baseURL == nil, (app.host ?? "").isEmpty, app.user == nil, app.password == nil,
              app.port == nil, app.query == nil, app.fragment == nil, app.pathExtension == "app" else { return nil }
        let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
        for folder in [app, contents] {
            guard let info = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  info.isDirectory == true, info.isSymbolicLink == false else { return nil }
        }
        // Avoid Bundle's path cache when a build is replaced at the same URL.
        let plist = contents.appending(path: "Info.plist", directoryHint: .notDirectory)
        guard let info = try? plist.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false, let size = info.fileSize,
              (1...byteLimit).contains(size), let data = try? Data(contentsOf: plist), data.count <= byteLimit,
              let fields = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              fields["CFBundleIdentifier"] as? String == bundleID,
              let name = fields["CFBundleShortVersionString"] as? String, let version = Version(name) else { return nil }
        let build = (fields["CFBundleVersion"] as? String).flatMap { text -> Int? in
            guard text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(text)
        }
        return Candidate(version: version, release: Release(version: name, build: build, url: app))
    }

    private struct GitHubRelease: Decodable {
        let tag_name, html_url: String
        let draft, prerelease: Bool
    }

    // Decode separately so a missing or malformed asset list never hides the
    // validated release page. Only a single matching upload can be installed.
    private struct GitHubAssets: Decodable {
        struct Upload: Decodable {
            let name: String
            let browser_download_url, state, digest: String?
            let size: Int?
        }
        let assets: [Upload]

        func installer(version: String) -> Asset? {
            let matches = assets.filter { $0.name == "Orbit-\(version)-arm64.dmg" }
            guard matches.count == 1, let item = matches.first, item.state == "uploaded",
                  let size = item.size, let digest = item.digest, digest.hasPrefix("sha256:"),
                  item.browser_download_url == Asset.downloadURL(version: version),
                  let url = URL(string: Asset.downloadURL(version: version)) else { return nil }
            let asset = Asset(url: url, size: size, sha256: String(digest.dropFirst(7)).lowercased())
            return asset.isValid ? asset : nil
        }
    }

    private static func remoteCandidate(fetch: Fetch) async -> (Remote, Candidate?) {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3.5)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let response = try? await fetch(request) else { return (.unavailable, nil) }
        if response.status == 404 { return (.unpublished, nil) }
        guard response.status == 200, response.data.count <= byteLimit,
              let result = try? JSONDecoder().decode(GitHubRelease.self, from: response.data),
              !result.draft, !result.prerelease, result.tag_name.hasPrefix("v") else { return (.unavailable, nil) }
        let name = String(result.tag_name.dropFirst())
        guard let version = Version(name) else { return (.unavailable, nil) }
        let expected = "https://github.com/\(repository)/releases/tag/\(result.tag_name)"
        guard result.html_url == expected, let url = URL(string: expected) else { return (.unavailable, nil) }
        let uploads = try? JSONDecoder().decode(GitHubAssets.self, from: response.data)
        let release = Release(version: name, build: nil, url: url, asset: uploads?.installer(version: name))
        return (.checked, Candidate(version: version, release: release))
    }

    private static func requestRelease(_ request: URLRequest) async throws -> (status: Int, data: Data) {
        do {
            return try await ReaderHTTP.fetch(request, byteLimit: byteLimit)
        } catch let error as URLError where [.timedOut, .cannotConnectToHost, .cannotFindHost].contains(error.code) {
            // Some macOS networking configurations make only one transport
            // available. Do not retry server responses, redirects or TLS errors.
            try Task.checkCancellation()
            return try await systemCurl()
        }
    }

    private static func systemCurl() async throws -> (status: Int, data: Data) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        task.environment = [:]
        // --disable must be the first argument to prevent loading ~/.curlrc.
        // Only the hard-coded metadata URL is ever passed to this process.
        task.arguments = [
            "--disable", "--silent", "--no-location", "--proto", "=https",
            "--connect-timeout", "2", "--max-time", "3", "--max-filesize", String(byteLimit),
            "--header", "Accept: application/vnd.github+json", "--user-agent", userAgent,
            "--write-out", "%{http_code}", endpoint.absoluteString
        ]
        let pipe = Pipe()
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardOutput = pipe
        let fd = pipe.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw URLError(.cannotOpenFile) }
        try task.run()
        defer {
            try? pipe.fileHandleForReading.close()
            // Only terminate this direct child. Keep cancellation and cleanup bounded.
            if task.isRunning {
                task.terminate()
                for _ in 0..<10 where task.isRunning { usleep(10_000) }
                if task.isRunning { kill(task.processIdentifier, SIGKILL) }
                for _ in 0..<10 where task.isRunning { usleep(10_000) }
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(3300))
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        var bytes = Data()
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                guard bytes.count + count <= byteLimit + 3 else { throw URLError(.dataLengthExceedsMaximum) }
                bytes.append(buffer, count: count)
            } else if count == 0 && !task.isRunning {
                guard task.terminationStatus == 0, bytes.count >= 3,
                      let code = Int(String(decoding: bytes.suffix(3), as: UTF8.self)) else {
                    throw URLError(.badServerResponse)
                }
                bytes.removeLast(3)
                return (code, bytes)
            } else if count < 0 && errno != EAGAIN && errno != EINTR {
                throw URLError(.cannotDecodeContentData)
            } else {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        throw URLError(.timedOut)
    }
}
