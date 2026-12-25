import Foundation

@main
struct UpdateChecks {
    static var files: FileManager { .default }

    static func reject(_ work: () throws -> Void) {
        do {
            try work()
            preconditionFailure("Unexpectedly accepted an invalid update")
        } catch {}
    }

    static func eligibility() {
        let version = "1.2.3"
        let asset = ReleaseProbe.Asset(url: URL(string: ReleaseProbe.Asset.downloadURL(version: version))!,
                                       size: 100, sha256: String(repeating: "a", count: 64))
        let url = URL(string: "https://github.com/chenshanghu749-beep/orbit/releases/tag/v1.2.3")!
        let release = ReleaseProbe.Release(version: version, build: nil, url: url, asset: asset)
        precondition(OrbitUpdate.installer(for: release, current: "1.2.2") == asset)
        for current in ["1.2.3", "1.2.4", "broken"] {
            precondition(OrbitUpdate.installer(for: release, current: current) == nil)
        }
        let wrongTag = ReleaseProbe.Release(version: "1.2.4", build: nil, url: url, asset: asset)
        precondition(OrbitUpdate.installer(for: wrongTag, current: "1.2.2") == nil)
        let local = ReleaseProbe.Release(version: version, build: 1, url: URL(fileURLWithPath: "/tmp"), asset: asset)
        precondition(OrbitUpdate.installer(for: local, current: "1.2.2") == nil)
    }

    static func swaps(_ installed: URL) throws {
        let staged = installed.deletingLastPathComponent().appending(path: ".Orbit-update-\(UUID())/Orbit.app")
        try files.createDirectory(at: staged, withIntermediateDirectories: true)
        let plan = UpdateSwap(installed: installed, staged: staged,
                              oldID: UpdateSwap.identity(installed)!, newID: UpdateSwap.identity(staged)!)
        reject { try plan.restore() }
        try plan.exchange()
        plan.discardUninstalledUpdate()
        precondition(plan.swapped)
        reject { try plan.exchange() }
        try plan.restore()
        // This fixture has no relaunch helper. The exchange must be undone.
        do {
            try OrbitUpdate.activate(plan)
            preconditionFailure("Launched missing helper")
        } catch OrbitUpdate.Failure.relaunch {}
        precondition(UpdateSwap.identity(installed) == plan.oldID)
        let other = staged.appendingPathExtension("other")
        try files.moveItem(at: staged, to: other)
        try files.createDirectory(at: staged, withIntermediateDirectories: false)
        reject { try plan.exchange() }
        plan.discardUninstalledUpdate()
        precondition(files.fileExists(atPath: staged.path))
        try files.removeItem(at: staged)
        try files.moveItem(at: other, to: staged)
        let link = staged.appending(path: "link")
        try files.createSymbolicLink(at: link, withDestinationURL: installed)
        precondition(UpdateSwap.identity(link) == nil)
        reject { try OrbitUpdate.checkTree(staged) }
        try files.removeItem(at: link)
        try OrbitUpdate.checkTree(staged)
        plan.discardUninstalledUpdate()
        precondition(!files.fileExists(atPath: staged.deletingLastPathComponent().path))
    }

    // Optional package smoke test. The real app is never launched or touched.
    static func image(_ path: String, version: String, installed: URL) async throws {
        let root = installed.deletingLastPathComponent()
        let dmg = root.appending(path: "package.dmg")
        try files.copyItem(at: URL(fileURLWithPath: path), to: dmg)
        let old = UpdateSwap.identity(installed)!
        let plan = try await OrbitUpdate.stage(dmg: dmg, version: version, installed: installed, oldID: old)
        try plan.exchange()
        precondition(plan.swapped)
        try plan.restore()
        reject { try OrbitUpdate.validate(plan.staged, version: "invalid") }
        let resource = plan.staged.appending(path: "Contents/Resources/Orbit.icns")
        try Data("changed".utf8).write(to: resource)
        reject { try OrbitUpdate.validate(plan.staged, version: version) }
        plan.discardUninstalledUpdate()
        do {
            _ = try await OrbitUpdate.stage(dmg: dmg, version: "invalid", installed: installed, oldID: old)
            preconditionFailure("Accepted a version mismatch")
        } catch OrbitUpdate.Failure.invalid {}
        precondition(UpdateSwap.identity(installed) == old)
        let leftovers = try files.contentsOfDirectory(atPath: root.path)
        precondition(leftovers.sorted() == [installed.lastPathComponent, dmg.lastPathComponent].sorted())
        print("Update package verification, staging and rollback passed")
    }

    static func main() async throws {
        let root = files.temporaryDirectory.appending(path: "Orbit Update \(UUID())", directoryHint: .isDirectory)
        let installed = root.appending(path: "Orbit Test.app", directoryHint: .isDirectory)
        try files.createDirectory(at: installed, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        eligibility()
        try swaps(installed)
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--dmg" {
            try await image(CommandLine.arguments[2], version: CommandLine.arguments[3], installed: installed)
        }
        print("Update eligibility, atomic swap, recovery and cleanup passed")
    }
}
