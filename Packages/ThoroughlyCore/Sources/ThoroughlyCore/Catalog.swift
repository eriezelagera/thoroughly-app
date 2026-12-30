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
    private(set) var isDormantManager = false

    func disabledBoundary() -> Rule {
        guard reviewOnly, packageManager?.additive == true else { return self }
        var boundary = self
        boundary.isDormantManager = true
        return boundary
    }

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
        let manager: PackageManager?
        static func == (_: Self, _: Self) -> Bool { true }
        func hash(into hasher: inout Hasher) {}
    }
    private let presentation: Presentation
    public var iconHint: AppIconHint? { presentation.icon }
    var chromiumLayout: ChromiumLayout? { presentation.chromium }
    public var packageManager: PackageManager? { presentation.manager }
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
         chromiumLayout: ChromiumLayout? = nil, packageManager: PackageManager? = nil) {
        self.title = title
        self.explanation = explanation ?? .native(title: title, category: category, finding: finding, unit: unit)
        self.unit = unit
        self.boundApplication = unit == .observation ? boundApplication : nil
        let installation = self.boundApplication
        presentation = Presentation(icon: iconBundleID.map { AppIconHint(bundleID: $0, installation: installation) },
                                    chromium: chromiumLayout, manager: packageManager)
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
        let fixed = catalog.rules.filter { !$0.additive }.map { $0.resolve(home: home, version: catalog.version) }
        rules.append(contentsOf: fixed.prefix { $0.category == "Developer" && !$0.reviewOnly })
        let developers = rules.count
        for definition in catalog.rules {
            guard let family = definition.package?.versioned, let package = definition.package else { continue }
            let root = definition.resolve(home: home, version: catalog.version).url.deletingLastPathComponent()
            let title = definition.label.components(separatedBy: " ").first ?? definition.label
            for v in children(root) where v.range(of: #"^[0-9]+(\.[0-9]+){1,2}\z"#, options: .regularExpression) != nil {
                for item in family.children {
                    let url = root.appendingPathComponent(v + "/" + item)
                    rules.append(Rule("\(title) \(v) • \(item)", "Developer", url, family.note, package.processes))
                }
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
        let workspace = catalog.workspace
        let workspaces = workspace.components.reduce(home) { $0.appending(component: $1, directoryHint: .isDirectory) }
        let (category, processes, payload) = workspace.adapter.policy
        func inspectWorkspace(_ root: URL, derivedRoot: Bool = false) {
            guard reserveWorkspace() else { return }
            // A workspace name is a discovery hint only. Keep invalid layouts
            // as constraints so a cache link cannot hide a second owner.
            let name = root.lastPathComponent
            let verified = root.hasDirectoryPath && !root.path.lowercased().contains("repeatreset") &&
                (derivedRoot || name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*-[A-Za-z0-9]+\z"#, options: .regularExpression) != nil) &&
                discovery.workspaceMarker(root.appendingPathComponent("info.plist"), directory: false) &&
                discovery.workspaceMarker(root.appendingPathComponent("Build"), directory: true)
            for folder in folders {
                let cache = root.appending(component: folder, directoryHint: .isDirectory)
                guard verified else { discovery.veto(cache); continue }
                rules.append(Rule("\(workspace.label) • \(folder)", category, cache, workspace.note, processes,
                                  reviewOnly: true, buildRoot: root, payload: payload,
                                  explanation: workspace.explanation(version: catalog.version)))
            }
        }

        // Retain direct legacy roots. Current MobileBuildMCP uses DerivedData itself
        // or one project-specific child. Never follow a configured external location.
        for root in discovery.children(workspaces, workspaceOwner: getuid()) where root.lastPathComponent.contains("-") {
            if Task.isCancelled || discovery.gaps.contains(.budget) { break }
            inspectWorkspace(root)
            guard root.lastPathComponent.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9._-]{0,63}-[a-f0-9]{12}/) != nil
            else { continue }
            // The project names below a linked or unreadable branch are unknown.
            // A veto for the parent alone cannot cover their outbound cache links.
            guard root.hasDirectoryPath, discovery.workspaceMarker(root, directory: true) else {
                discovery.loseAliasCoverage(.unsafe)
                continue
            }
            let derived = root.appending(component: "DerivedData", directoryHint: .isDirectory)
            guard discovery.workspaceMarker(derived, directory: true, tracksAliases: true) else {
                discovery.veto(derived)
                continue
            }
            inspectWorkspace(derived, derivedRoot: true)
            for project in discovery.children(derived, workspaceOwner: getuid()) {
                if Task.isCancelled || discovery.gaps.contains(.budget) { break }
                guard project.lastPathComponent.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*-[a-f0-9]{12}/) != nil
                else { continue }
                inspectWorkspace(project)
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
        // Extensions come after the immutable legacy sequence. Include them in
        // the conflict index even when the registry hides them from inventory.
        rules += catalog.rules.filter(\.additive).map { $0.resolve(home: home, version: catalog.version) }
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
        default:
            let rules = try? BuiltinCatalog.reviewed(BuiltinCatalog.resource()).rules
            return rules?.first { $0.package?.versioned?.applications.contains(identifier.lowercased()) == true }?
                .label.components(separatedBy: " ").first
        }
    }
}
