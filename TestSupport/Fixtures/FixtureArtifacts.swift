import Foundation
@testable import ThoroughlyCore

enum TemporaryArtifactHost {
    static var available: Bool {
        Bundle.main.bundleIdentifier == "local.thoroughly.EmptyFixture"
            && CommandLine.arguments.contains("--temporary-artifacts")
    }

    static func inspect(_ publish: (TemporaryArtifactInspector.Report) -> Void) throws {
        let fm = FileManager.default
        guard let raw = realpath(fm.temporaryDirectory.path, nil) else { throw CocoaError(.fileReadUnknown) }
        defer { free(raw) }
        let root = URL(fileURLWithPath: String(cString: raw), isDirectory: true).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared")
        try fm.createDirectory(at: shared, withIntermediateDirectories: false)
        guard chmod(shared.path, 0o1700) == 0 else { throw CocoaError(.fileWriteUnknown) }
        let user = root.appendingPathComponent("T")
        try fm.createDirectory(at: user, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let file = user.appendingPathComponent(".com.openai.codex.ABC123")
        try Data([1]).write(to: file, options: .withoutOverwriting)
        guard chmod(file.path, 0o600) == 0 else { throw CocoaError(.fileWriteUnknown) }
        var inspector = TemporaryArtifactInspector()
        inspector.userRoot = { user.path }
        inspector.sharedRoot = shared.path
        inspector.sharedOwner = getuid()
        let items = ["codex-cache", "codex-js"].map { PluginStore.Item(source: .builtin, id: $0, enabled: true) }
        let request = TemporaryArtifactInspector.Request(
            families: [.codex, .thoroughlyFixtures],
            plugins: .init(items: items, readOnly: false, token: Data([1])),
            exclusions: ReviewExclusions(), knownUse: [])
        publish(try inspector.inspect(request, compare: true) { request })
    }

    static func withVerifiedPath(_ item: TemporaryArtifactInspector.Item, in report: TemporaryArtifactInspector.Report,
                                 perform: @MainActor @Sendable (URL) -> Void) throws {
        // Fixture rows expire as soon as inspection finishes.
        throw CancellationError()
    }
}
