import Foundation

/// JSONDecoder coalesces duplicate keys and ignores unknown ones. Walk just the
/// bounded v1 syntax first, decoding escaped keys before testing their identity.
/// Only strings, unsigned integers, arrays and objects occur in either profile.
struct PluginPreflight {
    private let bytes: [UInt8]
    private var i = 0
    private let bundled: Bool

    init(_ data: Data, bundled: Bool) throws {
        guard !data.isEmpty, data.count <= 65536 else { throw PluginIssue("$", "Expected 1–65536 bytes") }
        bytes = Array(data)
        self.bundled = bundled
    }

    mutating func run() throws {
        try object("$", fields: bundled ? ["schemaVersion", "version", "rules"] :
            ["schemaVersion", "id", "version", "name", "mode", "minimumOS", "maximumOS",
             "application", "rules", "intelligence"])
        space()
        guard i == bytes.count else { throw PluginIssue("$", "Trailing content") }
    }

    private mutating func space() {
        while i < bytes.count, [32, 9, 10, 13].contains(bytes[i]) { i += 1 }
    }

    private mutating func take(_ byte: UInt8) -> Bool {
        space()
        guard i < bytes.count, bytes[i] == byte else { return false }
        i += 1
        return true
    }

    private mutating func string(_ field: String) throws -> String {
        guard take(34) else { throw PluginIssue(field, "Expected a string") }
        let start = i - 1
        while i < bytes.count {
            let byte = bytes[i]
            i += 1
            if byte == 92 { i += 1 }
            if byte == 34 {
                guard let text = try? JSONDecoder().decode(String.self, from: Data(bytes[start..<i]))
                else { throw PluginIssue(field, "Invalid string") }
                return text
            }
        }
        throw PluginIssue(field, "Unterminated string")
    }

    private mutating func object(_ path: String, fields: Set<String>) throws {
        guard take(123) else { throw PluginIssue(path, "Expected an object") }
        var seen = Set<String>()
        repeat {
            let key = try string(path)
            guard fields.contains(key) else { throw PluginIssue(path, "Unsupported field") }
            let name = path + "." + key
            guard seen.insert(key).inserted else { throw PluginIssue(name, "Duplicate field") }
            guard take(58) else { throw PluginIssue(name) }
            switch key {
            case "application":
                try object(name, fields: ["bundleID", "minimumVersion", "maximumVersion"])
            case "intelligence":
                try object(name, fields: ["task", "instructionID", "signals", "guidance"])
            case "rules", "extensions", "components", "signals":
                try list(name, key: key)
            case "schemaVersion", "minimumAgeDays":
                space()
                let start = i
                while i < bytes.count, (48...57).contains(bytes[i]) { i += 1 }
                guard i > start, i - start <= 9, i - start == 1 || bytes[start] != 48,
                      i == bytes.count || [32, 9, 10, 13, 44, 125].contains(bytes[i])
                else { throw PluginIssue(name, "Expected an unsigned integer") }
            default:
                _ = try string(name)
            }
        } while take(44)
        guard take(125) else { throw PluginIssue(path, "Expected end of object") }
    }

    private mutating func list(_ path: String, key: String) throws {
        guard take(91) else { throw PluginIssue(path, "Expected a list") }
        let limit = key == "rules" ? 32 : key == "components" ? 12 : 16
        var count = 0
        repeat {
            guard count < limit else { throw PluginIssue(path, "Too many entries") }
            let item = "\(path)[\(count)]"
            if key == "rules" {
                try object(item, fields: bundled ?
                    ["id", "label", "purpose", "impact", "components", "adapter", "note"] :
                    ["id", "label", "purpose", "impact", "root", "components", "extensions", "minimumAgeDays"])
            } else {
                _ = try string(item)
            }
            count += 1
        } while take(44)
        guard take(93) else { throw PluginIssue(path, "Expected end of list") }
    }
}
