import Foundation

/// All modes and both dispatch checks resolve the identical bounded rule set.
/// The mode chooses the rows to inspect. It never removes a restriction.
struct RuleResolver {
    let visible: [Rule]
    let constraints: [Rule]
    // Display provenance only, supplied by the pinned built-in policy.
    var packageRules: [Rule] = []

    static func resolve(mode: ScanRequest.Mode, discovery: Discovery,
                        home: URL = FileManager.default.homeDirectoryForCurrentUser,
                        tmp: URL = URL(fileURLWithPath: "/private/tmp"),
                        inventory: AppInventory? = nil, resource: Data? = BuiltinCatalog.resource()) -> Self {
        let catalog = Catalog.rules(home: home, tmp: tmp, discovery: discovery, resource: resource)
        guard !discovery.gaps.contains(.catalog) else { return Self(visible: [], constraints: []) }
        let stale = Leftovers.rules(home: home, inventory: inventory, discovery: discovery)
        let candidates: [Rule]
        let hidden: [Rule]
        switch mode {
        case .caches: (candidates, hidden) = (catalog, stale)
        case .leftovers: (candidates, hidden) = (stale, catalog)
        case .combined: (candidates, hidden) = (catalog + stale, [])
        }
        let constraints = hidden + discovery.vetoes
        guard let failure = discovery.aliasFailure else {
            return Self(visible: candidates, constraints: constraints)
        }
        // The missing link could point outside the unreadable directory.
        let locked = candidates.map { rule in
            Rule(rule.title, rule.category, rule.url,
                 failure.rawValue + " · Linked locations could not be verified. " + rule.note,
                 rule.processes, reviewOnly: true, buildRoot: rule.buildRoot,
                 finding: rule.finding, unit: rule.unit, payload: rule.payload, explanation: rule.explanation)
        }
        return Self(visible: locked, constraints: constraints)
    }
}
