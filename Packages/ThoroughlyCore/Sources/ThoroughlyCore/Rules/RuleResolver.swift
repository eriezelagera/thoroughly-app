import Foundation

/// Both modes and both dispatch checks resolve the identical bounded rule set.
/// The mode chooses the rows to inspect. It never removes a restriction.
struct RuleResolver {
    let visible: [Rule]
    let constraints: [Rule]

    static func resolve(leftovers: Bool, discovery: Discovery,
                        home: URL = FileManager.default.homeDirectoryForCurrentUser,
                        tmp: URL = URL(fileURLWithPath: "/private/tmp"),
                        inventory: AppInventory? = nil, resource: Data? = BuiltinCatalog.resource()) -> Self {
        let catalog = Catalog.rules(home: home, tmp: tmp, discovery: discovery, resource: resource)
        guard !discovery.gaps.contains(.catalog) else { return Self(visible: [], constraints: []) }
        let stale = Leftovers.rules(home: home, inventory: inventory, discovery: discovery)
        let candidates = leftovers ? stale : catalog
        let constraints = (leftovers ? catalog : stale) + discovery.vetoes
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
