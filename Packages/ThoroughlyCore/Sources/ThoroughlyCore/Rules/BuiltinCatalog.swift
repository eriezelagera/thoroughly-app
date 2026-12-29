import CryptoKit
import Darwin
import Foundation

/// A private bundled profile. Only exact reviewed bytes may reach native adapters.
/// Updating a declaration requires a new review and a new compiled revision pin.
struct BuiltinCatalog: Decodable {
    static let digest = "b2dcdedccc52170763d1797e51e36c822f8f11e88041e89bbd3a645a4eb03ed2"
    private final class Anchor: NSObject {}

    let schemaVersion: Int
    let version: String
    let rules: [Declaration]

    /// Bundle.module traps on missing data and can search the build directory.
    /// Apps read exclusively from their installed Resources. Unhosted tests
    /// resolve the same package bundle next to the test product.
    static func resource() -> Data? {
        let main = Bundle.main
        if main.bundleURL.pathExtension == "app" {
            guard let directory = main.resourceURL else { return nil }
            return readResource(directory: directory.path)
        }
        let anchor = Bundle(for: Anchor.self).bundleURL
        return testResource(products: anchor.deletingLastPathComponent().path,
                            unhosted: anchor.pathExtension == "xctest")
    }

    static func testResource(products: String, unhosted: Bool = true) -> Data? {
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
                return readCatalog(at: bundle + "/builtin/catalog.json")
            }
        }
        return readResource(directory: directory)
    }

    private static func readResource(directory: String) -> Data? {
        readCatalog(at: directory + "/ThoroughlyCore_ThoroughlyCore.bundle/Contents/Resources/builtin/catalog.json")
    }

    private static func readCatalog(at path: String) -> Data? {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, (1...65536).contains(info.st_size)
        else { return nil }
        return try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: 65537)
    }

    static func reviewed(_ data: Data?) throws -> Self {
        guard let data, data.count <= 65536,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest
        else { throw PluginIssue("catalog", "Missing or changed resource") }
        let catalog = try PluginValidator.decode(Self.self, bytes: data, bundled: true)
        try PluginValidator.check(catalog.schemaVersion == 1 && catalog.version == "1.0.0", "catalog.version")
        var ids = Set<String>(), paths = Set<String>()
        for item in catalog.rules {
            try PluginValidator.check(ids.insert(item.id).inserted, "rules.id")
            let key = PluginValidator.folded(item.components.joined(separator: "/"))
            try PluginValidator.check(paths.insert(key).inserted, "rules.components")
            for part in item.components { try PluginValidator.component(part, field: "rules.components", builtin: true) }
            try PluginValidator.prose(item.purpose, field: "rules.purpose")
            try PluginValidator.prose(item.impact, field: "rules.impact")
        }
        return catalog
    }

    struct Declaration: Decodable {
        let id, label, note, purpose, impact: String
        let components: [String]
        let adapter: Adapter

        func resolve(home: URL, version: String) -> Rule {
            let url = components.reduce(home) { $0.appending(component: $1, directoryHint: .isDirectory) }
            let (category, processes, payload) = adapter.policy
            let text = RuleExplanation(source: String(localized: "Thoroughly catalog · \(version)"),
                                       pattern: String(localized: "Whole folder · \(components.joined(separator: "/"))"),
                                       purpose: NSLocalizedString(purpose, comment: "Bundled rule purpose"),
                                       impact: NSLocalizedString(impact, comment: "Bundled rule effect"), disclaimer: "")
            return Rule(label, category, url, note, processes, reviewOnly: adapter == .uv,
                        payload: payload, explanation: text, iconBundleID: adapter.iconBundleID,
                        chromiumLayout: chromiumLayout)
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

    /// Process gates, payload grammar and exclusions remain compiled.
    enum Adapter: String, Decodable {
        case npm, npx, homebrew, pip, gradle, steam, air, airWeb, codex, uv, xcode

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
            case .npm, .npx: ("Developer", ["npm", "node", "npx"], self == .npm ? .contentAddressed : .cache)
            case .homebrew: ("Developer", ["brew", "ruby"], .cache)
            case .pip: ("Developer", ["pip", "python"], .cache)
            case .gradle: ("Developer", ["java", "gradle", "idea"], .cache)
            case .steam: ("Apps", ["steam", "steam_osx", "steamwebhelper"], .web)
            case .air, .airWeb: ("Apps", ["air", "jetbrainsd"], self == .airWeb ? .web : .cache)
            case .codex: ("Apps", ["codex"], .web)
            case .uv: ("Developer", [], .cache)
            case .xcode: ("Xcode", ["xcode", "xcodebuild", "xcbuildservice", "swift-frontend"], .compiler)
            }
        }
    }
}
