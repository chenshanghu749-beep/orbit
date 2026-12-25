import Foundation
import os

@main
struct ReleaseChecks {
    private static let repo = "https://github.com/chenshanghu749-beep/orbit"
    private static let endpoint = "https://api.github.com/repos/chenshanghu749-beep/orbit/releases/latest"
    private static let identifier = "io.github.chenshanghu749beep.AgentPulseNext"
    private static let dmg = "Orbit-1.2.3-arm64.dmg"
    private static let download = "\(repo)/releases/download/v1.2.3/\(dmg)"
    // SHA-256 of the three fixture bytes "abc".
    private static let hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    private static func release(_ tag: String, page: String? = nil, draft: Bool = false,
                                preview: Bool = false, assets: Any? = nil) throws -> Data {
        var fields: [String:Any] = [
            "tag_name": tag, "html_url": page ?? "\(repo)/releases/tag/\(tag)",
            "draft": draft, "prerelease": preview
        ]
        fields["assets"] = assets
        return try JSONSerialization.data(withJSONObject: fields)
    }

    private static func assetChecks(in directory: URL) async throws {
        let item: [String:Any] = ["name": dmg, "state": "uploaded", "size": 3,
                                  "digest": "sha256:\(hash)", "browser_download_url": download]
        let manifest = try release("v1.2.3", assets: [item, ["name": "SHA256SUMS.txt"]])
        let asset = ReleaseProbe.Asset(url: URL(string: download)!, size: 3, sha256: hash)
        let result = await check(manifest)
        precondition(result.available?.asset == asset)
        let local = directory.appending(path: "Same version/out/Orbit.app", directoryHint: .isDirectory)
        try fixture(local, "1.2.3", "10")
        let tie = await check(manifest, app: local)
        precondition(tie.available == ReleaseProbe.Release(version: "1.2.3", build: 10, url: local))
        let invalid: [[String:Any]] = [
            ["name": "Orbit-1.2.2-arm64.dmg"], ["state": "open"], ["size": 0], ["size": -1],
            ["size": 64 * 1024 * 1024 + 1], ["size": "3"], ["digest": NSNull()],
            ["digest": "sha256:abc"], ["digest": "md5:\(hash)"], ["digest": "sha256:" + String(repeating: "x", count: 64)],
            ["browser_download_url": "\(download)?other=1"],
            ["browser_download_url": download.replacingOccurrences(of: "v1.2.3", with: "v1.2.4")],
            ["browser_download_url": download.replacingOccurrences(of: "github.com", with: "github.com.example.com")]
        ]
        var badLists: [Any] = [[], [item, item], ["not": "an array"]]
        for change in invalid { badLists.append([item.merging(change) { _, new in new }]) }
        for list in badLists {
            let result = await check(try release("v1.2.3", assets: list))
            precondition(result.remote == .checked && result.available?.asset == nil)
            precondition(result.available?.url.absoluteString == "\(repo)/releases/tag/v1.2.3")
        }
        let cdn = "release-assets.githubusercontent.com"
        let path = "/github-production-release-asset/0123/abcd?token=test"
        precondition(ReleaseDownload.isReleaseCDN(URL(string: "https://\(cdn)\(path)")!))
        for host in ["http://\(cdn)", "https://user@\(cdn)", "https://\(cdn):444", "https://\(cdn).example.com",
                     "https://github.com", "https://localhost"] {
            precondition(!ReleaseDownload.isReleaseCDN(URL(string: host + path)!))
        }
        try await downloadChecks(asset, to: directory.appending(path: dmg))
    }

    // Every request is intercepted, including the simulated stalled transfer.
    private final class Fixture: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            precondition(request.url?.absoluteString == download && request.value(forHTTPHeaderField: "Authorization") == nil)
            let mode = request.value(forHTTPHeaderField: "X-Test")!
            let response = HTTPURLResponse(url: request.url!, statusCode: Int(mode) ?? 200, httpVersion: nil,
                                          headerFields: mode == "length" ? ["Content-Length": "7"] : nil)!
            client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if mode == "stall" {
                client!.urlProtocol(self, didLoad: Data(repeating: 1, count: 65536))
                return
            }
            let body = ["long": "abcd", "short": "ab", "wrong": "abd"][mode] ?? "abc"
            client!.urlProtocol(self, didLoad: Data(body.utf8))
            client!.urlProtocolDidFinishLoading(self)
        }
    }

    private static func downloadChecks(_ asset: ReleaseProbe.Asset, to file: URL) async throws {
        let updates = OSAllocatedUnfairLock(initialState: [Int]())
        func download(_ mode: String, _ target: ReleaseProbe.Asset) async throws {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [Fixture.self]
            config.httpAdditionalHeaders = ["X-Test": mode]
            try await ReleaseDownload.fetch(target, to: file, progress: { value in
                updates.withLock { $0.append(value) }
            }, configuration: config)
        }
        let fm = FileManager.default
        let unexpected = ReleaseProbe.Asset(url: asset.url.appending(queryItems: [URLQueryItem(name: "other", value: "1")]),
                                            size: asset.size, sha256: hash)
        do {
            try await download("ok", unexpected)
            preconditionFailure("Accepted a URL outside the canonical release path")
        } catch ReleaseDownload.Failure.invalidAsset {}
        precondition(updates.withLock { $0.isEmpty } && !fm.fileExists(atPath: file.path))
        for mode in ["302", "404", "length", "long", "short", "wrong"] {
            do {
                try await download(mode, asset)
                preconditionFailure("Accepted \(mode) response")
            } catch is ReleaseDownload.Failure {}
            precondition(!fm.fileExists(atPath: file.path))
        }
        let stalled = ReleaseProbe.Asset(url: asset.url, size: 131072, sha256: hash)
        let transfer = Task { try await download("stall", stalled) }
        for _ in 0..<200 where !updates.withLock({ $0.contains(50) }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(updates.withLock { $0.contains(50) && !$0.contains(100) })
        let start = ContinuousClock.now
        transfer.cancel()
        do {
            try await transfer.value
            preconditionFailure("Cancellation did not interrupt a stalled transfer")
        } catch is CancellationError {}
        precondition(ContinuousClock.now - start < .seconds(2) && !fm.fileExists(atPath: file.path))
        updates.withLock { $0.removeAll() }
        try await download("ok", asset)
        let done = updates.withLock { $0 }
        precondition(done.first == 0 && done.last == 100 && done == done.sorted())
        precondition(fm.contents(atPath: file.path) == Data("abc".utf8))
        do {
            try await download("wrong", asset)
            preconditionFailure("Overwrote an existing file")
        } catch let error as POSIXError { precondition(error.code == .EEXIST) }
        precondition(fm.contents(atPath: file.path) == Data("abc".utf8))
        try fm.removeItem(at: file)
    }

    private static func fixture(_ app: URL, _ version: String, _ build: String?, id: String = identifier) throws {
        let folder = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var fields = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version]
        fields["CFBundleVersion"] = build
        let data = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        try data.write(to: folder.appending(path: "Info.plist"), options: .atomic)
    }

    private static func check(_ bytes: Data = Data(), status: Int = 200, app: URL? = nil,
                              online: Bool = true, current: String = "0.9.0") async -> ReleaseProbe.Outcome {
        await ReleaseProbe.check(version: current, build: 8, localApp: app, online: online) { request in
            precondition(online, "Disabled network check made a request")
            precondition(request.url?.absoluteString == endpoint && request.httpMethod == "GET")
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            precondition(request.value(forHTTPHeaderField: "User-Agent") == "Orbit")
            precondition(request.timeoutInterval <= 7)
            return (status, bytes)
        }
    }

    static func main() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appending(path: UUID().uuidString)
        let app = directory.appending(path: "Local Copy/out/Orbit.app", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: directory) }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try await assetChecks(in: directory)
        precondition(ReleaseProbe.registeredApp(path: app.path)?.path == app.path)
        precondition(ReleaseProbe.registeredApp(path: app.path + "\n")?.path == app.path)
        for path in ["out/Orbit.app", "/tmp/out/Agent Pulse Next.app", "/tmp/Orbit.app",
                     "/tmp/out/Orbit.app.bak", "/tmp/out/orbit.app",
                     "/tmp/project/../out/Orbit.app", "/tmp/out/Orbit.app/Contents"] {
            precondition(ReleaseProbe.registeredApp(path: path) == nil)
        }
        var result = await check(online: false)
        precondition(result.remote == .disabled && !result.localChecked && result.available == nil)
        result = await check(status: 404)
        precondition(result.remote == .unpublished && result.available == nil)
        for code in [201, 301, 302, 401, 403, 429, 500] {
            result = await check(try release("v1.0.0"), status: code)
            precondition(result.remote == .unavailable && result.available == nil)
        }
        for data in [Data(), Data("{}".utf8), try release("v1.2.3", draft: true),
                     try release("v1.2.3", preview: true), Data(repeating: 32, count: 1_048_577)] {
            result = await check(data)
            precondition(result.remote == .unavailable && result.available == nil)
        }
        for tag in ["1.0.0", "v1.0", "v1.2.3.4", "v1.0.0-beta", "v1.00.0", "v0.9.-1", "v+2.0.0",
                    "v1.0.0+build", "v2.0.0/extra", "v99999999999999999999999.0.0"] {
            result = await check(try release(tag))
            precondition(result.available == nil && result.remote == .unavailable)
        }
        for page in ["http://github.com/chenshanghu749-beep/orbit/releases/tag/v1.0.0",
                     "https://github.com/chenshanghu749-beep/agent-pulse-next/releases/tag/v1.0.0",
                     "https://github.com/chenshanghu749-beep/agent-pulse/releases/tag/v1.0.0",
                     "https://github.com.example.com/chenshanghu749-beep/orbit/releases/tag/v1.0.0",
                     "\(repo)/releases/tag/v1.0.0?redirect=elsewhere", "\(repo)/releases/tag/v2.0.0"] {
            result = await check(try release("v1.0.0", page: page))
            precondition(result.available == nil && result.remote == .unavailable)
        }
        for tag in ["v0.9.0", "v0.8.9"] {
            result = await check(try release(tag))
            precondition(result.remote == .checked && result.available == nil)
        }
        let next = try release("v0.10.0")
        let remote = ReleaseProbe.Release(version: "0.10.0", build: nil,
            url: URL(string: "\(repo)/releases/tag/v0.10.0")!)
        result = await check(next)
        precondition(result.available == remote && result.remote == .checked && !result.localChecked)
        result = await check(next, current: "invalid")
        precondition(result.available == nil)

        for (version, build) in [("0.6.0", "10"), ("0.6.0", "100"), ("0.7.0", "11"), ("0.7.0", "12")] {
            try fixture(app, version, build)
            result = await ReleaseProbe.check(version: "0.7.0", build: 11,
                                               localApp: ReleaseProbe.registeredApp(path: app.path), online: false)
            precondition(result.localChecked && (result.available != nil) == (build == "12"))
        }
        for tag in ["v0.6.0", "v0.7.0"] {
            result = await check(try release(tag), current: "0.7.0")
            precondition(result.remote == .checked && result.available == nil)
        }
        let published = try release("v0.7.1")
        result = await check(published, current: "0.7.0")
        precondition(result.available?.url.absoluteString == "\(repo)/releases/tag/v0.7.1")
        try fixture(app, "0.9.0", "8")
        result = await check(status: 404, app: app)
        precondition(result.localChecked && result.available == nil && result.remote == .unpublished)
        // The same path now holds a different build. Cached Bundle metadata would miss this.
        try fixture(app, "0.9.0", "9")
        let rebuilt = ReleaseProbe.Release(version: "0.9.0", build: 9, url: app)
        result = await check(app: app, online: false)
        precondition(result.localChecked && result.available == rebuilt && result.remote == .disabled)
        result = await ReleaseProbe.check(version: "0.9.0", build: 8, localApp: app, online: true) { _ in
            throw URLError(.timedOut)
        }
        precondition(result.remote == .unavailable && result.available == rebuilt)
        result = await check(next, app: app)
        precondition(result.available == remote && result.localChecked)
        try fixture(app, "0.10.0", "10")
        result = await check(next, app: app)
        precondition(result.available?.url == app && result.available?.build == 10)
        try fixture(app, "1.0.0", "2")
        result = await check(next, app: app)
        precondition(result.available?.url == app && result.available?.version == "1.0.0")
        try fixture(app, "0.9.0", nil)
        result = await check(app: app, online: false)
        precondition(result.localChecked && result.available == nil)
        try fixture(app, "0.8.9", "100")
        result = await check(app: app, online: false)
        precondition(result.localChecked && result.available == nil)
        try fixture(app, "1.0.0", "10", id: "invalid.bundle")
        result = await check(next, app: app)
        precondition(!result.localChecked && result.available == remote)
        try fixture(app, "1.0.0-dev", "25")
        result = await check(app: app, online: false)
        precondition(!result.localChecked && result.available == nil)
        try fixture(app, "2.0.0", "1")
        let link = directory.appending(path: "Link.app")
        try fm.createSymbolicLink(at: link, withDestinationURL: app)
        result = await check(app: link, online: false)
        precondition(!result.localChecked && result.available == nil)
        let plist = app.appending(path: "Contents/Info.plist")
        let other = directory.appending(path: "other.plist")
        try fm.moveItem(at: plist, to: other)
        try fm.createSymbolicLink(at: plist, withDestinationURL: other)
        result = await check(app: app, online: false)
        precondition(!result.localChecked && result.available == nil)
        print("Release checks passed")
        if CommandLine.arguments.contains("--live") {
            let live = await ReleaseProbe.check(version: "0.0.0", build: 0, localApp: nil, online: true)
            switch live.remote {
            case .checked:
                guard let asset = live.available?.asset else { print("No verified installer"); exit(1) }
                do {
                    try await ReleaseDownload.fetch(asset, to: directory.appending(path: "live.dmg")) { _ in }
                    print("Public GitHub release verified", asset.url.lastPathComponent, asset.size, asset.sha256)
                } catch {
                    print("Public download failed", error.localizedDescription)
                    exit(1)
                }
            case .unpublished: print("GitHub has no visible stable release (404)")
            case .unavailable, .disabled: print("GitHub release check unavailable"); exit(1)
            }
        }
    }
}
