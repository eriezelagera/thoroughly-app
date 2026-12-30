#if !APP_STORE
import AppKit
import ThoroughlyCore
import UniformTypeIdentifiers

/// Native choosers are user actions. An app selection is an identity hint only.
/// The resolver independently reads the installation before each test and scan.
@MainActor
enum PluginHost {
    static let store = PluginStore.local

    #if !LEGACY_REVIEW
    static func selectApplication() throws -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        panel.resolvesAliases = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseApp() throws -> (URL, String)? {
        guard let app = try selectApplication() else { return nil }
        guard let id = Bundle(url: app)?.bundleIdentifier else { throw CocoaError(.fileReadCorruptFile) }
        return (app, id)
    }

    static func registered(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID).contains {
            $0.isFileURL && $0.host()?.isEmpty != false &&
                (try? $0.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true &&
                PluginListing.matchesRegistration(Bundle(url: $0)?.bundleIdentifier, requested: bundleID)
        }
    }

    static func icon(_ details: PluginStore.Item.Details) -> NSImage? {
        ApplicationIcon.image(details.iconHint)
    }

    static func read() throws -> Data? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .yaml, .plainText]
        panel.resolvesAliases = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, (1...65536).contains(info.st_size),
              let bytes = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: 65537),
              bytes.count == info.st_size else { throw CocoaError(.fileReadCorruptFile) }
        return bytes
    }

    static func export(_ bytes: Data, contribution: Bool = false) throws {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = contribution ? "Contribution.json" : "Personal Plugin.json"
        if panel.runModal() == .OK, let url = panel.url {
            if contribution {
                let parent = url.deletingLastPathComponent()
                let values = try parent.resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey])
                guard url.isFileURL, values.volumeIsLocal == true, values.isUbiquitousItem != true else {
                    throw CocoaError(.fileWriteNoPermission)
                }
            }
            try bytes.write(to: url, options: .withoutOverwriting)
        }
    }
    #endif
}
#endif
