#if !APP_STORE && !LEGACY_REVIEW
import Foundation
import ThoroughlyCore

/// The disposable test target substitutes a host with generated roots and no system actions.
enum TemporaryArtifactHost {
    static var available: Bool {
        Bundle.main.bundleIdentifier == "com.prgrnnr.Thoroughly" && Bundle.main.bundleURL.pathExtension == "app"
    }

    static func inspect(_ publish: (TemporaryArtifactInspector.Report) -> Void) throws {
        _ = try TemporaryArtifactInspector().inspectLocal(
            families: [.codex, .thoroughlyFixtures], knownUse: [], compare: true,
            publish: publish, isCurrent: { !Task.isCancelled }
        )
    }

    static func withVerifiedPath(_ item: TemporaryArtifactInspector.Item, in report: TemporaryArtifactInspector.Report,
                                 perform: @MainActor @Sendable (URL) -> Void) throws {
        try TemporaryArtifactInspector().withVerifiedPath(item, in: report, perform: perform)
    }
}
#endif
