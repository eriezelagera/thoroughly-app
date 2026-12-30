import Foundation

enum UnitKind: Sendable { case wholeFolder, independentFile, observation }

enum Eligibility: Sendable, Equatable {
    case protected(String), reviewOnly(String), eligible(UnitKind)

    var reason: String? {
        switch self {
        case .protected(let text), .reviewOnly(let text): text
        case .eligible: nil
        }
    }
}

enum EligibilityPolicy {
    static let revision = "native-2"

    static func decide(_ rule: Rule, restricted: Bool, activity: Activity?, denied: Bool,
                       cooldown: String? = nil, conflict: Bool = false, incomplete: Bool = false) -> Eligibility {
        let active = activity?.reason(rule)
        let states = AccessDecision.reasons(protected: restricted || conflict, active: active != nil, denied: denied)
        var reasons = states.map(\.rawValue)
        if restricted { reasons.append(Check.unsafe.localizedDescription) }
        if conflict { reasons.append("Overlapping rules require review.") }
        if incomplete { reasons.append(String(localized: "Partial scan")) }
        if let active { reasons.append(active.localizedDescription) }
        if rule.reviewOnly || rule.unit == .observation { reasons.append(rule.note) }
        if activity == nil { reasons.append(Check.activity.localizedDescription) }
        if let cooldown { reasons.append(cooldown) }
        if rule.id.hasPrefix("/private/tmp/") { reasons.append("Shared temporary locations are for review only.") }
        if reasons.isEmpty { return .eligible(rule.unit) }
        let text = reasons.joined(separator: " · ")
        return states.first == .protected ? .protected(text) : .reviewOnly(text)
    }

    /// Index ancestor boundaries once. Canonicalization can only add a veto.
    /// Neither the resolved spelling nor a matching prefix becomes a move target.
    struct Boundaries: Sendable {
        private var rules = [String: Set<Rule>]()
        private var parents = Set<String>()
        private var knownParents = Set<String>()
        private(set) var unresolved: Gap?

        init(_ candidates: [Rule], deadline: ContinuousClock.Instant? = nil) {
            for rule in candidates {
                if Task.isCancelled || deadline.map({ ContinuousClock.now >= $0 }) == true {
                    unresolved = .budget
                    return
                }
                add(rule.id, rule)
                if let raw = realpath(rule.id, nil) {
                    defer { free(raw) }
                    guard let physical = String(validatingCString: raw) else {
                        unresolved = .unsafe
                        continue
                    }
                    if !physical.utf8.elementsEqual(rule.id.utf8) {
                        add(physical, rule)
                    }
                } else if errno != ENOENT && errno != ENOTDIR {
                    // Only a proven, direct self-link has no physical destination.
                    // Unreadable ancestors, longer cycles and I/O failures stay locked.
                    if errno == ELOOP, rule.isDormantManager,
                       let target = try? FileManager.default.destinationOfSymbolicLink(atPath: rule.id),
                       target.utf8.elementsEqual(rule.id.utf8) { continue }
                    unresolved = .current
                }
            }
        }

        private mutating func add(_ path: String, _ rule: Rule) {
            let key = path.lowercased()
            rules[key, default: []].insert(rule)
            for prefix in Self.ancestors(key) {
                parents.insert(prefix)
                if !rule.isCoverageVeto { knownParents.insert(prefix) }
            }
        }

        private static func ancestors(_ key: String) -> [String] {
            key.indices.filter { key[$0] == "/" }.map { String(key[..<$0]) }
        }

        func matches(_ path: String) -> Set<Rule> {
            let key = path.lowercased()
            var result = rules[key] ?? []
            for ancestor in Self.ancestors(key) {
                if let earlier = rules[ancestor] { result.formUnion(earlier) }
            }
            return result
        }

        // Display only. A failed directory read is not an independent policy veto.
        func hasKnownConflict(_ rule: Rule) -> Bool {
            knownParents.contains(rule.id.lowercased()) || matches(rule.id).contains {
                !$0.isCoverageVeto && ($0 != rule || !$0.id.utf8.elementsEqual(rule.id.utf8))
            }
        }

        // Authorization always checks every constraint, including coverage failures.
        func permits(_ rule: Rule) -> Bool {
            let matches = matches(rule.id)
            return unresolved == nil && !parents.contains(rule.id.lowercased()) && !matches.isEmpty &&
                matches.allSatisfy { $0 == rule && $0.id.utf8.elementsEqual(rule.id.utf8) }
        }
    }

    static func permits(_ rule: Rule, among rules: [Rule]) -> Bool {
        Boundaries(rules).permits(rule)
    }
}
