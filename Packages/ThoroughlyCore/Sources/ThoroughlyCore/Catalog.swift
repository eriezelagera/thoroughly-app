import Foundation

/// Presentation only. Never used for filtering, selection or move eligibility.
public struct AppIconHint: Hashable, Sendable {
    public let bundleID: String
    public let installation: URL?

    /// Recheck uncached metadata before returning even a cached image.
    public func cacheKey(for url: URL) -> String? {
        guard installation == nil || installation == url,
              let app = try? RuleResolver.Installation(url, expected: bundleID) else { return nil }
        return "\(bundleID):\(app.identity.device):\(app.identity.inode):\(app.identity.targetVersion ?? ""):\(url.path)"
    }
}

public struct Rule: Hashable, Sendable, Identifiable {
    public var id: String { url.path }
    public let title: String
    public let category: String
    public let url: URL
    public let note: String
    public let explanation: RuleExplanation
    public let finding: String?
    let processes: [String]
    public let reviewOnly: Bool
    private(set) var isCoverageVeto = false

    static func incompleteLocation(_ url: URL, gap: Gap) -> Rule {
        var veto = Rule("Incomplete location", "Review", url, gap.rawValue, reviewOnly: true)
        veto.isCoverageVeto = true
        return veto
    }
    let buildRoot: URL?
    enum Payload: Sendable { case cache, compiler, contentAddressed, web }
    let payload: Payload
    let unit: UnitKind
    /// An exact host-validated installation may filter read-only observations.
    private let boundApplication: URL?
    // Rules are compared again at dispatch. Keep all policy fields in synthesized
    // equality, including boundApplication, while ignoring display hints.
    private struct Presentation: Hashable, Sendable {
        let icon: AppIconHint?
        let chromium: ChromiumLayout?
        static func == (_: Self, _: Self) -> Bool { true }
        func hash(into hasher: inout Hasher) {}
    }
    private let presentation: Presentation
    public var iconHint: AppIconHint? { presentation.icon }
    var chromiumLayout: ChromiumLayout? { presentation.chromium }
    var app: String {
        if unit == .observation { return title }
        if category == "Xcode" { return category }
        if title.hasPrefix("JetBrains Air") { return "JetBrains Air" }
        if finding != nil { return title.components(separatedBy: " • ")[0] }
        return String(title.prefix { $0 != " " })
    }

    init(_ title: String, _ category: String, _ url: URL, _ note: String,
         _ processes: [String] = [], reviewOnly: Bool = false, buildRoot: URL? = nil,
         finding: String? = nil, unit: UnitKind = .wholeFolder, payload: Payload = .cache,
         explanation: RuleExplanation? = nil, boundApplication: URL? = nil, iconBundleID: String? = nil,
         chromiumLayout: ChromiumLayout? = nil) {
        self.title = title
        self.explanation = explanation ?? .native(title: title, category: category, finding: finding, unit: unit)
        self.unit = unit
        self.boundApplication = unit == .observation ? boundApplication : nil
        let installation = self.boundApplication
        presentation = Presentation(icon: iconBundleID.map { AppIconHint(bundleID: $0, installation: installation) },
                                    chromium: chromiumLayout)
        self.payload = payload
        self.category = category
        self.url = url
        self.note = note
        self.finding = finding
        self.processes = processes
        self.reviewOnly = reviewOnly || unit == .observation
        self.buildRoot = buildRoot
    }
}

public enum Catalog {
    /// Check packaged data without probing home, activity or app inventory.
    public static var available: Bool { (try? BuiltinCatalog.reviewed(BuiltinCatalog.resource())) != nil }

    /// Informational projection only. Store preview never resolves a home URL.
    public struct Example: Identifiable {
        public let id, title, relativePath: String
    }

    public static var examples: [Example] {
        guard let catalog = try? BuiltinCatalog.reviewed(BuiltinCatalog.resource()) else { return [] }
        return catalog.rules.compactMap { rule in
            guard ["steam-cache", "codex-cache"].contains(rule.id), rule.components.count > 2,
                  rule.components.starts(with: ["Library", "Caches"]) else { return nil }
            return Example(id: rule.id, title: rule.components[2],
                           relativePath: rule.components.dropFirst(2).joined(separator: "/"))
        }
    }

    public static func rules() -> [Rule] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let tmp = URL(fileURLWithPath: "/private/tmp")
        return rules(home: home, tmp: tmp)
    }

    static func rules(home: URL, tmp: URL, discovery: Discovery = Discovery(),
                      resource: Data? = BuiltinCatalog.resource()) -> [Rule] {
        guard let catalog = try? BuiltinCatalog.reviewed(resource) else {
            discovery.record(.catalog)
            return []
        }
        func children(_ url: URL) -> [String] { discovery.children(url).map(\.lastPathComponent) }
        guard discovery.exists(home, required: true) else { return [] }
        var rules: [Rule] = []
        let fixed = catalog.rules.map { $0.resolve(home: home, version: catalog.version) }
        rules.append(contentsOf: fixed.prefix { $0.category == "Developer" && !$0.reviewOnly })
        let developers = rules.count
        let gradle = home.appendingPathComponent(".gradle/caches")
        for v in children(gradle) where v.range(of: #"^[0-9]+(\.[0-9]+){1,2}\z"#, options: .regularExpression) != nil {
            for item in ["transforms", "generated-gradle-jars"] {
                let url = gradle.appendingPathComponent(v).appendingPathComponent(item)
                rules.append(Rule("Gradle \(v) • \(item)", "Developer", url,
                                  "Generated Gradle files. The next build may take longer.",
                                  BuiltinCatalog.Adapter.gradle.policy.1))
            }
        }
        rules.append(contentsOf: fixed.dropFirst(developers).prefix { $0.category != "Xcode" })

        let folders = ["Index.noindex", "SDKExplicitPrecompiledModules", "ModuleCache.noindex",
                       "SDKStatCaches.noindex", "CompilationCache.noindex"]
        // Each path will need its own boundary check, even for veto-only roots.
        func reserveWorkspace() -> Bool {
            do {
                for _ in folders { try discovery.consume() }
                return true
            } catch {
                discovery.loseAliasCoverage(error as? Gap ?? .unavailable)
                return false
            }
        }
        let workspaces = home.appendingPathComponent("Library/Developer/MobileBuildMCP/workspaces")
        for root in discovery.children(workspaces, workspaceOwner: getuid()) where root.lastPathComponent.contains("-") {
            guard reserveWorkspace() else { break }
            // A workspace name is a discovery hint only. Keep invalid layouts
            // as constraints so a cache link cannot hide a second owner.
            let name = root.lastPathComponent
            let verified = root.hasDirectoryPath && !root.path.lowercased().contains("repeatreset") &&
                name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*-[A-Za-z0-9]+\z"#, options: .regularExpression) != nil &&
                discovery.workspaceMarker(root.appendingPathComponent("info.plist"), directory: false) &&
                discovery.workspaceMarker(root.appendingPathComponent("Build"), directory: true)
            for folder in folders {
                let cache = root.appending(component: folder, directoryHint: .isDirectory)
                guard verified else { discovery.veto(cache); continue }
                rules.append(Rule(folder, "Xcode", cache,
                    "\(name) • Workspace cache for review only. Project ownership is unverified.",
                    ["xcodebuild", "swift-frontend", "xctest", "xcbuildservice"], reviewOnly: true,
                    buildRoot: root, payload: .compiler, iconBundleID: "com.apple.dt.Xcode"))
            }
        }

        // Retired temporary layouts can only veto moves. Never enumerate their
        // contents or use a shared directory name to nominate a cache.
        for root in discovery.children(tmp, workspaceOwner: getuid()) {
            if Task.isCancelled || discovery.gaps.contains(.budget) { break }
            let name = root.lastPathComponent
            func vetoCaches(in directory: URL) {
                guard reserveWorkspace() else { return }
                for folder in folders {
                    discovery.veto(directory.appending(component: folder, directoryHint: .isDirectory))
                }
            }
            if name.hasSuffix("-DD") || name.range(of: #"^[A-Za-z0-9]+-[A-Za-z]+-"#, options: .regularExpression) != nil {
                vetoCaches(in: root)
            }
            if name.range(of: #"^[A-Za-z0-9]+-[0-9]+-"#, options: .regularExpression) != nil {
                vetoCaches(in: root.appending(component: "DerivedData", directoryHint: .isDirectory))
            }
            if name.range(of: #"^[A-Za-z0-9]+Layers\."#, options: .regularExpression) != nil {
                vetoCaches(in: root.appending(component: "DD-reset", directoryHint: .isDirectory))
            }
        }
        rules.append(contentsOf: fixed.filter { $0.category == "Xcode" })
        return rules
    }

}

public extension Rule {
    func matches(drop: URL) -> Bool {
        guard drop.isFileURL, drop.path != "/", PathSafety.canonical(drop),
              (try? drop.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return false }
        if drop.pathExtension.lowercased() != "app" {
            return id.utf8.starts(with: (drop.path + "/").utf8)
        }
        if unit == .observation {
            return boundApplication?.path.utf8.elementsEqual(drop.path.utf8) == true
        }
        // A familiar filename alone cannot identify an app's cache family.
        guard let id = Bundle(url: drop)?.bundleIdentifier, let family = Self.family(id) else { return false }
        return family == "Xcode" ? category == family : app == family
    }

    internal static func family(_ identifier: String) -> String? {
        switch identifier.lowercased() {
        case "com.apple.dt.xcode": return "Xcode"
        case "com.valvesoftware.steam": return "Steam"
        case "com.openai.codex": return "Codex"
        case "com.jetbrains.air": return "JetBrains Air"
        case "com.jetbrains.intellij", "com.jetbrains.intellij.ce", "com.google.android.studio":
            return "Gradle"
        default: return nil
        }
    }
}
