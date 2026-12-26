import Foundation

/// Display data only. No field participates in matching or the native decision.
public struct RuleExplanation: Hashable, Sendable {
    public let source, pattern, purpose, impact, disclaimer: String
    var policy = InsightPolicy()

    static func fallback(pattern: String) -> Self {
        Self(source: String(localized: "Thoroughly"), pattern: pattern,
             purpose: String(localized: "The purpose of these files is unknown."),
             impact: String(localized: "Removing them may affect the app."),
             disclaimer: String(localized: "Purpose unverified."))
    }
}

extension PersonalRevision {
    func explanation(for rule: PluginDocument.Pattern) -> RuleExplanation {
        let types = rule.extensions.map { "*." + $0 }.joined(separator: ", ")
        let location = rule.components.joined(separator: "/")
        let source = document.id.hasPrefix("community.") ?
            String(localized: "Community plugin · \(document.name) · \(document.version)") :
            String(localized: "Personal plugin · \(document.name) · \(document.version)")
        return RuleExplanation(source: source,
                               pattern: String(localized: "\(types) directly in \(location), at least \(rule.minimumAgeDays) days old"),
                               purpose: rule.purpose, impact: rule.impact,
                               disclaimer: String(localized: "Plugin description is unverified. Review only."),
                               policy: InsightPolicy(document.intelligence))
    }
}

extension RuleExplanation {
    /// The compiled adapters do not infer the purpose of unverified leftovers.
    static func native(title: String, category: String, finding: String?, unit: UnitKind) -> Self {
        let pattern = unit == .wholeFolder ? String(localized: "Whole folder · \(title)") : title
        let source = String(localized: "Built-in adapters · 1.0.0")
        if category == "Xcode" || category == "Developer" {
            return Self(source: source, pattern: pattern,
                        purpose: String(localized: "Stores generated build data."),
                        impact: String(localized: "The next build may take longer."), disclaimer: "")
        }
        let copy = fallback(pattern: pattern)
        return Self(source: finding == nil ? copy.source : source, pattern: pattern, purpose: copy.purpose,
                    impact: copy.impact, disclaimer: copy.disclaimer)
    }
}
