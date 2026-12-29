import AppKit
import Foundation

/// An absent bundle identifier is a clue, never proof that an app was uninstalled.
struct AppInventory {
    var installed: Set<String> = []
    var versions: [String: Set<String>] = [:]
    var products: Set<String> = []
    var vetoOnlyProducts: Set<String> = []
    var complete = true

    var running: Set<String> = []
    var unknownVersion: Set<String> = []
    var registered: Set<String> = []

    mutating func recordRunning(_ id: String) {
        installed.insert(id.lowercased())
        running.insert(id.lowercased())
    }

    mutating func recordRegistered(_ id: String, url: URL) {
        let key = id.lowercased()
        registered.insert(key)
        installed.insert(key)
        if record(url) != key { complete = false }
    }

    // Read current metadata instead of relying on Bundle's cached view across a reinstall.
    @discardableResult mutating func record(_ app: URL) -> String? {
        func metadata(_ path: String) -> Data? {
            let url = app.appendingPathComponent(path)
            var s = stat()
            guard PathSafety.canonical(url), lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG,
                  s.st_size <= 2_097_152 else { return nil }
            return try? Data(contentsOf: url)
        }
        guard let plist = metadata("Contents/Info.plist"),
              let info = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any],
              let id = (info["CFBundleIdentifier"] as? String)?.lowercased(),
              id.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\z"#, options: .regularExpression) != nil else {
            complete = false
            return nil
        }
        installed.insert(id)
        if let v = info["CFBundleShortVersionString"] as? String, !v.isEmpty {
            versions[id, default: []].insert(v)
        } else { unknownVersion.insert(id) }
        if id.hasPrefix("com.jetbrains.") {
            guard let data = metadata("Contents/Resources/product-info.json"),
                  let product = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let selector = product["dataDirectoryName"] as? String,
                  selector.range(of: #"^[A-Za-z0-9._-]+\z"#, options: .regularExpression) != nil else {
                complete = false
                return id
            }
            products.insert(selector)
        }
        return id
    }

    mutating func visit(_ url: URL, depth: Int, discovery: Discovery, required: Bool = false) {
        let children = discovery.children(url, required: required, applicationInventory: true)
        if !discovery.gaps.isEmpty { complete = false }
        for child in children {
            if Task.isCancelled || discovery.gaps.contains(.budget) { return }
            guard child.hasDirectoryPath || child.pathExtension.lowercased() == "app" else { continue }
            // The old application search skipped hidden subtrees. They cannot
            // establish a newer installation or make absence trustworthy.
            guard !child.lastPathComponent.hasPrefix("."),
                  (try? child.resourceValues(forKeys: [.isHiddenKey]).isHidden) == false else {
                complete = false
                continue
            }
            if child.pathExtension.lowercased() == "app" { record(child) }
            else if depth > 0, child.hasDirectoryPath {
                visit(child, depth: depth - 1, discovery: discovery)
            }
        }
    }

    static func discover(home: URL, identifiers: Set<String>, discovery: Discovery) -> AppInventory {
        var index = AppInventory()
        index.visit(URL(fileURLWithPath: "/Applications"), depth: 2, discovery: discovery, required: true)
        index.visit(home.appendingPathComponent("Applications"), depth: 2, discovery: discovery)
        index.observe(identifiers: identifiers, discovery: discovery,
                      registeredURLs: { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0) },
                      runningApps: {
                          NSWorkspace.shared.runningApplications.lazy.map { app in
                              app.bundleIdentifier ?? (app.bundleURL == nil ? "" : nil)
                          }
                      })
        if !discovery.gaps.isEmpty || Task.isCancelled { index.complete = false }
        return index
    }

    /// Charge each query and observation before any registration metadata is read.
    mutating func observe<Apps: Sequence>(identifiers: Set<String>, discovery: Discovery,
                                         registeredURLs: (String) -> [URL], runningApps: () -> Apps,
                                         readRegistration: (inout Self, String, URL) -> Void = { $0.recordRegistered($1, url: $2) })
    where Apps.Element == String? {
        do {
            // Product selectors need not have a corresponding reverse-DNS cache.
            // Query all known IDE identities for registered copies on other volumes.
            let productsToCheck = installed.filter { $0.hasPrefix("com.jetbrains.") }
            for id in identifiers.union(productsToCheck).sorted() {
                try discovery.consume()
                for url in registeredURLs(id) {
                    try discovery.consume()
                    if identifiers.contains(id) {
                        readRegistration(&self, id, url)
                    } else {
                        // Supplemental lookups can only rule out an old candidate.
                        var extra = AppInventory()
                        readRegistration(&extra, id, url)
                        vetoOnlyProducts.formUnion(extra.products)
                        if !extra.complete { complete = false }
                    }
                }
            }
            try discovery.consume()
            for identifier in runningApps() {
                try discovery.consume()
                if let id = identifier {
                    if !id.isEmpty { recordRunning(id) }
                } else { complete = false }
            }
        } catch {
            complete = false
            discovery.record(error as? Gap ?? .inventory)
        }
    }

    func related(_ id: String, among identifiers: Set<String>) -> Bool {
        let vendor = id.lowercased().split(separator: ".").prefix(2).joined(separator: ".")
        return identifiers.contains { $0 == vendor || $0.hasPrefix(vendor + ".") }
    }
}

enum Leftovers {
    static let minimumAge: TimeInterval = 30 * 86400
    static let locations = ["Caches", "Application Support", "Preferences", "Saved Application State", "Logs"]

    static func rules() -> [Rule] {
        rules(home: FileManager.default.homeDirectoryForCurrentUser, inventory: nil)
    }

    static func airLock(_ folder: URL, location: String) -> Rule {
        Rule("JetBrains Air", "Leftovers", folder,
             "Air installation unverified. This folder may include shared resources or settings. Review it in Finder.",
             reviewOnly: true, finding: "Possible leftover • " + location)
    }

    private static func bundleID(_ url: URL, location: String) -> String? {
        let suffix = location == "Preferences" ? ".plist" : location == "Saved Application State" ? ".savedState" : ""
        let file = url.lastPathComponent
        guard file.hasSuffix(suffix), url.hasDirectoryPath == (location != "Preferences") else { return nil }
        let id = String(file.dropLast(suffix.count))
        let lower = id.lowercased()
        guard id.range(of: #"^[a-zA-Z]{2,12}\.[a-zA-Z][a-zA-Z0-9-]*(\.[a-zA-Z][a-zA-Z0-9-]*)+\z"#,
                       options: .regularExpression) != nil,
              !["com.apple.", "group.", "system.", "local.", "com.prgrnnr.", "org.swift.", "com.microsoft.autoupdate."].contains(where: lower.hasPrefix),
              !lower.contains("xctest") else { return nil }
        return id
    }

    private static func version(_ value: String) -> [Int]? {
        guard value.range(of: #"^[0-9]{1,4}(\.[0-9]{1,5}){1,3}\z"#, options: .regularExpression) != nil else { return nil }
        var components = [Int]()
        for part in value.split(separator: ".", omittingEmptySubsequences: false) {
            guard let number = Int(part) else { return nil }
            components.append(number)
        }
        while components.count < 4 { components.append(0) }
        return components
    }

    /// Selectors can differ in case on a case-insensitive volume. Compare numeric
    /// components too so 2026.02 and 2026.2.0 veto a 2026.2 candidate.
    private struct Product {
        let name: String
        let spelling: String
        var family: String { spelling.lowercased() }
        let candidateShape: Bool
        let components: [Int]

        init?(_ name: String) {
            guard let suffix = name.range(of: #"[0-9]{4}(\.[0-9]{1,5}){1,3}\z"#, options: .regularExpression),
                  suffix.lowerBound != name.startIndex,
                  let components = Leftovers.version(String(name[suffix])) else { return nil }
            self.name = name
            spelling = String(name[..<suffix.lowerBound])
            candidateShape = name[suffix].split(separator: ".").count == 2
            self.components = components
        }
    }

    static func rules(home: URL, inventory supplied: AppInventory?, discovery: Discovery = Discovery()) -> [Rule] {
        func children(_ url: URL) -> [URL] { discovery.children(url, trackAliases: true) }
        let library = home.appendingPathComponent("Library")
        guard discovery.exists(library, required: true) else { return [] }
        var candidates: [(String, URL, String)] = []
        for location in locations {
            let root = library.appendingPathComponent(location)
            let visible = discovery.children(root, trackAliases: true) { hidden in
                // A hidden owner cannot become a target. Its immediate version links
                // still constrain visible targets under the same traversal budget.
                if location == "Caches", bundleID(hidden, location: location) != nil {
                    _ = children(hidden)
                }
            }
            for url in visible {
                if let id = bundleID(url, location: location) { candidates.append((location, url, id)) }
            }
        }
        let identifiers = Set(candidates.map { $0.2 }).union(["com.jetbrains.air"])
        let inventory = supplied ?? AppInventory.discover(home: home, identifiers: identifiers, discovery: discovery)
        if !inventory.complete { discovery.record(.inventory) }
        var result: [Rule] = []
        for (location, url, id) in candidates {
            if Task.isCancelled { return [] }
            let key = id.lowercased()
            let helper = ["helper", "agent", "daemon", "service", "shipit", "updater", "plugin", "extension", "crash", "installer"]
                .contains { key.contains($0) }
            let protectedOwner = helper || PathSafety.protectedComponent(url)
            // Index possible version links even if the owning app was just removed or became unreadable.
            let versionFolders = location == "Caches" ? children(url) : []
            // Exclude home-related identifiers across vendors, including helpers
            // and older versions. Keep their version links in the safety index.
            if key.contains("home") {
                discovery.vetoProtectedOwner(url)
                continue
            }
            if inventory.installed.contains(key) {
                guard location == "Caches", !inventory.unknownVersion.contains(key), let versions = inventory.versions[key], versions.count == 1,
                      let installed = versions.first, let current = version(installed) else { continue }
                for folder in versionFolders where folder.hasDirectoryPath {
                    guard let old = version(folder.lastPathComponent), old.lexicographicallyPrecedes(current) else { continue }
                    let busy = inventory.related(key, among: inventory.running)
                    var reason = "Lower cache version than installed (\(installed)). It may still be shared."
                    if busy { reason += " A related app or helper is in use." }
                    if protectedOwner { reason += " Protected owner or helper." }
                    if !inventory.complete { reason += " App inventory incomplete." }
                    result.append(Rule("\(id) • \(folder.lastPathComponent)", "Older caches", folder,
                        reason, [String(key.split(separator: ".").last ?? "")], reviewOnly: protectedOwner || !inventory.complete || busy,
                        finding: "Older cache", iconBundleID: id))
                }
                continue
            }
            let related = inventory.related(key, among: inventory.installed)
            let locked = location != "Caches" || related || protectedOwner || !inventory.complete
            var note = "No matching app was found for \(id). Apps on disconnected drives or in unusual locations may still use this folder."
            if location != "Caches" { note += " Preserved because it may contain settings, history or user data." }
            else if related || protectedOwner { note += " A related app or helper may own it." }
            if !inventory.complete { note += " Some app locations could not be checked." }
            result.append(Rule(id, "Leftovers", url, note, [String(key.split(separator: ".").last ?? "")],
                               reviewOnly: locked, finding: "Possible leftover • \(location)"))
        }

        // Index selectors once, including versions from non-default application locations.
        let allSelectors = inventory.products.union(inventory.vetoOnlyProducts)
        let installed = Dictionary(grouping: allSelectors.sorted().compactMap(Product.init), by: \.family)
        for location in ["Caches", "Application Support", "Logs"] {
            let jetbrains = library.appendingPathComponent(location + "/JetBrains")
            for folder in children(jetbrains) where folder.hasDirectoryPath {
                let name = folder.lastPathComponent
                if name.lowercased() == "air", inventory.related("com.jetbrains.air", among: inventory.running) {
                    result.append(Rule("JetBrains Air", "Leftovers", folder, "A JetBrains app or helper is in use.",
                                       reviewOnly: true, finding: "Running app • " + location, iconBundleID: "com.jetbrains.air"))
                    continue
                }
                if name.lowercased() == "air", !inventory.complete || !inventory.installed.contains("com.jetbrains.air") {
                    result.append(airLock(folder, location: location))
                    continue
                }
                // Normalization may veto a match. Positive evidence still requires the
                // original YYYY.N folder and an exact product family spelling.
                guard let old = Product(name), old.candidateShape, let family = installed[old.family],
                      !family.contains(where: { $0.components == old.components }),
                      let latest = family.filter({
                          inventory.products.contains($0.name) && $0.spelling.utf8.elementsEqual(old.spelling.utf8)
                      })
                          .max(by: { $0.components.lexicographicallyPrecedes($1.components) }),
                      old.components.lexicographicallyPrecedes(latest.components) else { continue }
                let newer = latest.name
                let busy = inventory.related("com.jetbrains", among: inventory.running)
                let protected = location != "Caches" || !inventory.complete || busy
                let note = "Installed product uses \(newer). " + (protected
                    ? "Keep settings, logs and plugins until migration and rollback needs are verified."
                    : "Only the older cache directory is listed. Settings and plugins are separate.")
                // Local History can be the only recovery copy of an edit.
                let history = discovery.exists(folder.appendingPathComponent("LocalHistory"))
                result.append(Rule(name, location == "Caches" ? "Older caches" : "Leftovers", folder,
                    note + (history ? " Contains Local History." : "") + (busy ? " In use." : ""), ["idea", "java", "jetbrainsd"],
                    reviewOnly: protected || history || !discovery.gaps.isEmpty, finding: "Older version • \(location)"))
            }
        }
        return result
    }
}
