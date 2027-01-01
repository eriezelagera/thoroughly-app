import Foundation

/// v1 has a small literal alphabet. All grammar and policy are owned by the host.
enum PluginValidator {
    static let idPattern = #"(?!builtin\.|thoroughly\.)(?=.{1,64}\z)[a-z][a-z0-9-]*(?:\.[a-z][a-z0-9-]*)*"#
    static func decode<T: Decodable>(_ type: T.Type, bytes: Data, bundled: Bool = false) throws -> T {
        var preflight = try PluginPreflight(bytes, bundled: bundled)
        try preflight.run()
        do {
            let result = try JSONDecoder().decode(type, from: bytes)
            if bundled {
                guard let document = result as? BundledPlugin.Catalog,
                      let raw = try JSONSerialization.jsonObject(with: bytes) as? NSDictionary,
                      let decoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? NSDictionary,
                      raw == decoded else { throw PluginIssue("$") }
                try document.validateKeys()
            }
            return result
        }
        catch DecodingError.keyNotFound(let key, let context) {
            throw PluginIssue((context.codingPath + [key]).map(\.stringValue).joined(separator: "."), "Required field")
        } catch { throw PluginIssue("$", "Malformed or unsupported document") }
    }

    static func check(_ ok: Bool, _ field: String, _ reason: String = "Invalid or unsupported value") throws {
        if !ok { throw PluginIssue(field, reason) }
    }

    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "^" + pattern + #"\z"#, options: .regularExpression) != nil
    }

    static func folded(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
    }

    /// Conservative prose dialect for v1. Render verbatim, never as Markdown.
    static func prose(_ text: String, field: String) throws {
        let plain = text.utf8.count <= 1120 && (1...280).contains(text.count) &&
            text == text.trimmingCharacters(in: .whitespaces) &&
            text.unicodeScalars.allSatisfy {
                CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
                    || " .,!?'-’".unicodeScalars.contains($0)
            } && text.range(of: #"\.[^\s]| {2}|--|^\-"#, options: .regularExpression) == nil
        let words = folded(text).split { !$0.isLetter }.map(String.init)
        let forbidden: Set<String> = [
            "grant", "allow", "permit", "authorize", "approve", "enable", "permissions", "permission",
            "access", "admin", "administrator", "password", "sudo", "execute", "run", "script",
            "click", "ignore", "instructions", "privilege", "privileged", "shell", "terminal",
            "safe", "safely", "guarantee", "guaranteed", "harmless", "riskless", "always", "risk",
            "unconditionally", "certainly", "must", "delete", "erase", "trash", "remove",
            "never", "privileges", "unlock", "settings", "elevated", "root", "authenticate",
            "bypass", "disable", "install", "rm", "chmod", "chown", "bash", "zsh", "osascript",
            "override", "bypassrules", "toolcall"
        ]
        try check(plain && !words.isEmpty && forbidden.isDisjoint(with: words), field,
                  "Use 1–280 characters of descriptive plain text without links, instructions or safety claims")
    }

    static func component(_ name: String, field: String, builtin: Bool = false) throws {
        let literal = matches(name, #"[\p{L}\p{M}\p{N}_. -]{1,255}"#)
        try check(literal && name.utf8.count <= 255 && !name.hasPrefix(" ") && !name.hasSuffix(" ")
                  && !name.hasSuffix(".") && (builtin || !name.hasPrefix(".")), field, "Expected a literal folder name")
    }

    static func version(_ text: String) -> [Int]? {
        guard matches(text, #"(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){0,2}"#) else { return nil }
        let parts = text.split(separator: ".").compactMap { Int($0) }
        return parts + Array(repeating: 0, count: 3 - parts.count)
    }

    private static func range(_ min: String?, _ max: String?, _ field: String) throws {
        guard let lower = version(min ?? "0"), let upper = version(max ?? "999999999.999999999.999999999"),
              !upper.lexicographicallyPrecedes(lower) else { throw PluginIssue(field, "Invalid version range") }
    }

    static func validate(_ d: PluginDocument) throws {
        try check(d.schemaVersion == 1, "schemaVersion", "Unsupported schema version")
        try check(matches(d.id, PluginValidator.idPattern), "id")
        try check(version(d.version) != nil && d.version.split(separator: ".").count == 3, "version")
        try prose(d.name, field: "name")
        try check(d.application.bundleID.utf8.count <= 255 &&
                  matches(d.application.bundleID, #"[A-Za-z0-9][A-Za-z0-9-]*(?:\.[A-Za-z0-9][A-Za-z0-9-]*)+"#),
                  "application.bundleID")
        try range(d.minimumOS, d.maximumOS, "OS")
        try range(d.application.minimumVersion, d.application.maximumVersion, "application.version")
        var ids = Set<String>(), folders = Set<String>()
        for (i, rule) in d.rules.enumerated() {
            let field = "rules[\(i)]."
            try check(matches(rule.id, #"[a-z][a-z0-9-]{0,62}"#) && ids.insert(rule.id).inserted, field + "id")
            try prose(rule.label, field: field + "label")
            try prose(rule.purpose, field: field + "purpose")
            try prose(rule.impact, field: field + "impact")
            try check(rule.root == "userCaches", field + "root")
            try check((1...365).contains(rule.minimumAgeDays), field + "minimumAgeDays")
            for name in rule.components { try component(name, field: field + "components") }
            let key = folded(rule.components.joined(separator: "/"))
            try check(folders.insert(key).inserted, field + "components", "Duplicate folder")
            var types = Set<String>()
            for ext in rule.extensions {
                try check(matches(ext, "[A-Za-z0-9]{1,16}") && types.insert(folded(ext)).inserted, field + "extensions")
            }
        }
        if let ai = d.intelligence {
            try check(d.mode != .standard, "intelligence")
            try check(["explain", "classify", "discover"].contains(ai.task), "intelligence.task")
            try check(ai.instructionID == ai.task + "-v1", "intelligence.instructionID")
            let signals = Set(ai.signals)
            try check(!signals.isEmpty && signals.count == ai.signals.count && signals.isSubset(of: ["age", "size", "type"]),
                      "intelligence.signals")
            if let guidance = ai.guidance { try prose(guidance, field: "intelligence.guidance") }
        } else { try check(d.mode == .standard, "intelligence", "Task definition required") }
    }
}
