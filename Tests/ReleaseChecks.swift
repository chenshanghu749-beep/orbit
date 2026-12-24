import Foundation

@main
struct ReleaseChecks {
    private static let repo = "https://github.com/chenshanghu749-beep/orbit"
    private static let endpoint = "https://api.github.com/repos/chenshanghu749-beep/orbit/releases/latest"
    private static let identifier = "io.github.chenshanghu749beep.AgentPulseNext"

    private static func release(_ tag: String, page: String? = nil, draft: Bool = false,
                                preview: Bool = false) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "tag_name": tag, "html_url": page ?? "\(repo)/releases/tag/\(tag)",
            "draft": draft, "prerelease": preview
        ])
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
            case .checked: print("Public GitHub release verified")
            case .unpublished: print("GitHub has no visible stable release (404)")
            case .unavailable, .disabled: print("GitHub release check unavailable"); exit(1)
            }
        }
    }
}
