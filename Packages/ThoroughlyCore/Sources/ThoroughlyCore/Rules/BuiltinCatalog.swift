import CatalogAnchor
import CryptoKit
import Darwin
import Foundation

/// Fixed package paths only. Each consumer independently pins its reviewed bytes.
enum CoreResource: String {
    case catalog = "builtin/catalog.json"
    case prompts = "Prompts/v1.json"
    private final class Anchor: NSObject {}

    /// Bundle.module traps on missing data and can search the build directory.
    /// Apps read exclusively from their installed Resources. Unhosted tests
    /// resolve the same package bundle next to the test product.
    func read() -> Data? {
        let main = Bundle.main
        if main.bundleURL.pathExtension == "app" {
            guard let directory = main.resourceURL else { return nil }
            return readResource(directory: directory.path)
        }
        let anchor = Bundle(for: Anchor.self).bundleURL
        return testResource(products: anchor.deletingLastPathComponent().path,
                            unhosted: anchor.pathExtension == "xctest")
    }

    func testResource(products: String, unhosted: Bool = true) -> Data? {
        // Foundation can shorten /private/tmp to /tmp. Expand only this system
        // alias, leaving every product and resource component subject to no-follow.
        let directory = products == "/tmp" || products.hasPrefix("/tmp/") ? "/private" + products : products
        // Native SwiftPM copies resources directly into the bundle. Select that layout
        // only for unhosted tests, never as recovery for a damaged structured resource.
        if unhosted {
            let bundle = directory + "/ThoroughlyCore_ThoroughlyCore.bundle"
            let fd = open(bundle, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            var info = stat()
            if fstatat(fd, "Contents", &info, AT_SYMLINK_NOFOLLOW) != 0 {
                guard errno == ENOENT else { return nil }
                return readFile(at: bundle + "/" + rawValue)
            }
        }
        return readResource(directory: directory)
    }

    private func readResource(directory: String) -> Data? {
        readFile(at: directory + "/ThoroughlyCore_ThoroughlyCore.bundle/Contents/Resources/" + rawValue)
    }

    private func readFile(at path: String) -> Data? {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, (1...65536).contains(info.st_size)
        else { return nil }
        return try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: 65537)
    }
}

/// A private bundled profile. Only exact reviewed bytes may reach native adapters.
/// Updating a declaration requires a new review and a new compiled revision pin.
struct BuiltinCatalog {
    static let digest = String(cString: reviewedCatalogDigest())
    static let workspaceID = "mobilebuildmcp-workspaces"
    // Keep the on-disk identity only for the byte-equivalent ordered v1 rule projection.
    static let registryDigest = "b2dcdedccc52170763d1797e51e36c822f8f11e88041e89bbd3a645a4eb03ed2"
    let schemaVersion: Int
    let version: String
    let managers: [BundledPlugin]
    let rules: [Declaration]
    // Dynamic discovery has no fixed target. Keep it out of every fixed rule projection.
    let workspace: Declaration

    static func resource() -> Data? { CoreResource.catalog.read() }

    static func testResource(products: String, unhosted: Bool = true) -> Data? {
        CoreResource.catalog.testResource(products: products, unhosted: unhosted)
    }

    static func reviewed(_ data: Data?) throws -> Self {
        guard let data, data.count <= 65536,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest
        else { throw PluginIssue("catalog", "Missing or changed resource") }
        let bundle = try PluginValidator.decode(BundledPlugin.Catalog.self, bytes: data, bundled: true)
        guard bundle.schemaVersion == 3, bundle.version == "1.0.0" else { throw PluginIssue("catalog.version") }
        var rules = try BundledPlugin.declarations(in: bundle)
        guard let position = rules.firstIndex(where: { $0.id == workspaceID }),
              rules[position].adapter == .mobilebuildmcp else { throw PluginIssue("catalog.workspace") }
        let workspace = rules.remove(at: position)
        // A new resource pin alone cannot silently rebind existing registry entries.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let projection = try encoder.encode(rules.filter { !$0.additive }.map(Projection.init))
        guard SHA256.hash(data: projection).map({ String(format: "%02x", $0) }).joined()
                == "3d2800da482e3e2e0cad451ffaffc9c536f552c60565d4f7b70d4c0ed805095f"
        else { throw PluginIssue("catalog.registry", "Incompatible rule definitions") }
        let catalog = Self(schemaVersion: bundle.schemaVersion, version: bundle.version,
                           managers: bundle.plugins.filter { $0.operations != nil }, rules: rules, workspace: workspace)
        var ids = Set<String>(), paths = Set<String>()
        for item in catalog.rules + [workspace] {
            try PluginValidator.check(ids.insert(item.id).inserted, "rules.id")
            let key = PluginValidator.folded(item.components.joined(separator: "/"))
            try PluginValidator.check(paths.insert(key).inserted, "rules.components")
            for part in item.components { try PluginValidator.component(part, field: "rules.components", builtin: true) }
            try PluginValidator.prose(item.purpose, field: "rules.purpose")
            try PluginValidator.prose(item.impact, field: "rules.impact")
        }
        return catalog
    }

    private struct Projection: Encodable {
        let id, label, note, purpose, impact, adapter: String
        let components: [String]
        init(_ d: Declaration) {
            (id, label, note, purpose, impact) = (d.id, d.label, d.note, d.purpose, d.impact)
            adapter = d.legacyName
            components = d.components
        }
    }

    struct Declaration {
        let id, label, note, purpose, impact: String
        let components: [String]
        let adapter: Adapter
        let legacyName: String
        let package: BundledPlugin.Package?
        let manager: PackageManager?
        let additive: Bool
        var reviewOnly: Bool { additive || adapter == .mobilebuildmcp || package?.disposition == .review }

        func explanation(version: String) -> RuleExplanation {
            let pattern = adapter == .mobilebuildmcp
                ? String(localized: "Compiler and index folders in MobileBuildMCP workspaces")
                : String(localized: "Whole folder · \(components.joined(separator: "/"))")
            return RuleExplanation(source: String(localized: "Thoroughly catalog · \(version)"), pattern: pattern,
                                   purpose: NSLocalizedString(purpose, comment: "Bundled rule purpose"),
                                   impact: NSLocalizedString(impact, comment: "Bundled rule effect"), disclaimer: "")
        }

        func resolve(home: URL, version: String) -> Rule {
            let url = components.reduce(home) { $0.appending(component: $1, directoryHint: .isDirectory) }
            let (category, processes, payload) = adapter.policy
            let gates = package?.processes ?? processes
            let kind: Rule.Payload = package?.payload == "contentAddressed" ? .contentAddressed : payload
            return Rule(label, category, url, note, gates, reviewOnly: reviewOnly,
                        payload: kind, explanation: explanation(version: version), iconBundleID: adapter.iconBundleID,
                        chromiumLayout: chromiumLayout, packageManager: manager)
        }

        private var chromiumLayout: ChromiumLayout? {
            switch (adapter, id) {
            case (.codex, "codex-cache"), (.codex, "codex-js"): .direct
            case (.steam, "steam-cache"): .steamWeb
            case (.steam, "steam-code"): .steamCode
            default: nil
            }
        }
    }

    /// Native application adapters stay separate from the declarative package profiles.
    enum Adapter: String, Codable {
        case package, steam, air, airWeb, codex, xcode, mobilebuildmcp

        var iconBundleID: String? {
            switch self {
            case .steam: "com.valvesoftware.steam"
            case .air, .airWeb: "com.jetbrains.air"
            case .codex: "com.openai.codex"
            case .xcode: "com.apple.dt.Xcode"
            default: nil
            }
        }

        var policy: (String, [String], Rule.Payload) {
            switch self {
            case .package: ("Developer", [], .cache)
            case .steam: ("Apps", ["steam", "steam_osx", "steamwebhelper"], .web)
            case .air, .airWeb: ("Apps", ["air", "jetbrainsd"], self == .airWeb ? .web : .cache)
            case .codex: ("Apps", ["codex"], .web)
            case .mobilebuildmcp:
                ("MobileBuildMCP", ["mobilebuildmcp", "xcodebuild", "swift-frontend", "xctest", "xcbuildservice"], .compiler)
            case .xcode: ("Xcode", ["xcode", "xcodebuild", "xcbuildservice", "swift-frontend"], .compiler)
            }
        }
    }
}
