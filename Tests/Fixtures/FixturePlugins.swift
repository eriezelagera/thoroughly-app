#if !APP_STORE && !LEGACY_REVIEW
import AppKit
import ThoroughlyCore

/// Test-only host, with no picker, workspace lookup, export or real registry.
@MainActor
enum PluginHost {
    static let store = RecoveryFixture.plugins
    static func selectApplication() throws -> URL? { try RecoveryFixture.discoveryApp() }
    static func chooseApp() throws -> (URL, String)? { try RecoveryFixture.pluginExample() }
    static func registered(_ bundleID: String) -> Bool {
        PluginListing.matchesRegistration("com.apple.dt.XCODE", requested: bundleID)
    }
    static func icon(_ details: PluginStore.Item.Details) -> NSImage? { nil }
    static func read() throws -> Data? { nil }
    static func export(_ bytes: Data, contribution: Bool = false) throws { throw CocoaError(.fileWriteNoPermission) }
}
#endif
