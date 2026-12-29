import Foundation

public extension PluginDocument {
    /// The editor may hold incomplete fields. Neither view bypasses strict JSON validation.
    static func draft(example: Bool = false) -> Self {
        let name = example ? "Paper Studio" : ""
        let bundle = example ? "com.paperstudio.mac" : ""
        return Self(schemaVersion: 1, id: "personal.p" + UUID().uuidString.lowercased(),
                    version: "1.0.0", name: name, minimumOS: nil, maximumOS: nil, mode: .standard,
                    application: .init(bundleID: bundle, minimumVersion: nil, maximumVersion: nil),
                    rules: [example ? .init(id: "pages", label: "Page thumbnails",
                                            purpose: "Stores small previews of pages.",
                                            impact: "Previews may take longer to appear.",
                                            root: "userCaches", components: ["Thumbnails"],
                                            extensions: ["heic"], minimumAgeDays: 30) : .blank()],
                    intelligence: nil)
    }

    static func importing(_ data: Data) throws -> Self {
        let verified = try PluginValidator.personal(data)
        guard verified.active else { throw PluginIssue("mode", "Unsupported task for this plugin mode.") }
        return verified.document
    }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let bytes = try encoder.encode(self)
        _ = try Self.importing(bytes)
        return bytes
    }
}

public extension PluginDocument.Pattern {
    static func blank() -> Self {
        Self(id: "r" + UUID().uuidString.lowercased(), label: "", purpose: "", impact: "", root: "userCaches",
             components: [], extensions: [], minimumAgeDays: 30)
    }
}

/// A fixed line grammar, not a general YAML parser. No directives, evaluation, coercion or merging.
public enum TemplateCodec {
    public static func encode(_ document: PluginDocument) throws -> String {
        _ = try document.json()
        return try editorText(document)
    }

    /// Display incomplete form values. Import, preview and export still require a validated document.
    public static func editorText(_ document: PluginDocument) throws -> String {
        guard document.mode == .standard else { throw PluginIssue("mode", "YAML supports standard rules only. Use JSON.") }
        func literal<T: Encodable>(_ value: T) throws -> String {
            String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        }
        var lines = try ["schemaVersion: 1", "id: " + literal(document.id), "version: " + literal(document.version),
                         "name: " + literal(document.name), "mode: \"standard\""]
        if let value = document.minimumOS { lines.append("minimumOS: " + (try literal(value))) }
        if let value = document.maximumOS { lines.append("maximumOS: " + (try literal(value))) }
        let app = document.application
        lines += try ["application:", "  bundleID: " + literal(app.bundleID)]
        if let value = app.minimumVersion { lines.append("  minimumVersion: " + (try literal(value))) }
        if let value = app.maximumVersion { lines.append("  maximumVersion: " + (try literal(value))) }
        lines.append("rules:")
        for rule in document.rules {
            lines += try ["  - id: " + literal(rule.id), "    label: " + literal(rule.label),
                          "    purpose: " + literal(rule.purpose), "    impact: " + literal(rule.impact),
                          "    root: \"userCaches\"", "    components: " + literal(rule.components),
                          "    extensions: " + literal(rule.extensions), "    minimumAgeDays: \(rule.minimumAgeDays)"]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func decode(_ text: String) throws -> PluginDocument {
        var input = try Lines(text)
        try input.require("schemaVersion: 1")
        let id = try input.string("id")
        let version = try input.string("version")
        let name = try input.string("name")
        try input.require("mode: \"standard\"")
        let minimum = try input.optional("minimumOS")
        let maximum = try input.optional("maximumOS")
        try input.require("application:")
        let application = try PluginDocument.Application(bundleID: input.string("  bundleID"),
            minimumVersion: input.optional("  minimumVersion"), maximumVersion: input.optional("  maximumVersion"))
        try input.require("rules:")
        var patterns = [PluginDocument.Pattern]()
        while !input.lines.isEmpty {
            let rule = try PluginDocument.Pattern(id: input.string("  - id"), label: input.string("    label"),
                purpose: input.string("    purpose"), impact: input.string("    impact"),
                root: input.string("    root"), components: input.array("    components"),
                extensions: input.array("    extensions"), minimumAgeDays: input.integer("    minimumAgeDays"))
            patterns.append(rule)
        }
        let result = PluginDocument(schemaVersion: 1, id: id, version: version, name: name, minimumOS: minimum,
                                    maximumOS: maximum, mode: .standard, application: application,
                                    rules: patterns, intelligence: nil)
        _ = try result.json()
        return result
    }

    /// The six-line mock is incomplete by design. Explicitly bind an installation,
    /// confirm the exact paths and enter extensions before preview can succeed.
    public static func legacy(_ text: String) throws -> PluginDocument {
        var input = try Lines(text)
        try input.require("schemaVersion: 1")
        var draft = PluginDocument.draft()
        draft.name = try input.string("app")
        draft.rules[0].label = try input.string("rule")
        try input.require("root: userCaches")
        let parts = try input.string("folder").components(separatedBy: "/")
        guard parts.count >= 2 else { throw PluginIssue("folder") }
        draft.application.bundleID = parts[0]
        draft.rules[0].components = Array(parts.dropFirst())
        draft.rules[0].minimumAgeDays = try input.integer("minimumAgeDays")
        guard input.lines.isEmpty else { throw PluginIssue("template") }
        draft.rules[0].purpose = "The purpose of these files is unknown."
        draft.rules[0].impact = "Removing them may affect the app."
        try PluginValidator.validate(draft)
        return draft
    }

    private struct Lines {
        var lines: ArraySlice<String>
        init(_ text: String) throws {
            guard text.utf8.count <= 65536, !text.contains("\t"), !text.contains("\\") else {
                throw PluginIssue("template")
            }
            lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
            if lines.last == "" { lines.removeLast() }
        }

        mutating func require(_ value: String) throws {
            guard lines.popFirst() == value else { throw PluginIssue(value) }
        }

        mutating func value(_ key: String) throws -> String {
            let prefix = key + ": "
            guard let line = lines.popFirst(), line.hasPrefix(prefix) else { throw PluginIssue(key) }
            return String(line.dropFirst(prefix.count))
        }

        mutating func string(_ key: String) throws -> String {
            let literal = try value(key)
            guard literal.first == "\"", literal.last == "\"",
                  let result = try? JSONDecoder().decode(String.self, from: Data(literal.utf8))
            else { throw PluginIssue(key, "Use a quoted string.") }
            return result
        }

        mutating func optional(_ key: String) throws -> String? {
            try lines.first?.hasPrefix(key + ": ") == true ? string(key) : nil
        }

        mutating func array(_ key: String) throws -> [String] {
            let literal = try value(key)
            guard PluginValidator.matches(literal, #"\["[^"]+"(?:, *"[^"]+")*\]"#),
                  let values = try? JSONDecoder().decode([String].self, from: Data(literal.utf8))
            else { throw PluginIssue(key, "Use an array of quoted strings.") }
            return values
        }

        mutating func integer(_ key: String) throws -> Int {
            let literal = try value(key)
            guard let number = Int(literal), String(number) == literal else { throw PluginIssue(key) }
            return number
        }
    }
}
