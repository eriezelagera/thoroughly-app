import Foundation

/// A repository submission is data, never authority. Canonical JSON makes
/// duplicate fields, ignored fields and lossy schema conversions fail closed.
public struct Contribution: Codable, Sendable, Equatable {
    public let author, source, rationale: String
    public let exclusions, negativeFixtures: [String]
    public let document: PluginDocument
    static let idPattern = PluginValidator.idPattern

    private enum Field: String, CodingKey { case submission }
    private enum Metadata: String, CodingKey { case author, source, rationale, exclusions, negativeFixtures }

    public func encode(to encoder: Encoder) throws {
        try PluginManifest.patterns(document).encode(to: encoder)
        var fields = encoder.container(keyedBy: Field.self)
        var metadata = fields.nestedContainer(keyedBy: Metadata.self, forKey: .submission)
        try metadata.encode(author, forKey: .author)
        try metadata.encode(source, forKey: .source)
        try metadata.encode(rationale, forKey: .rationale)
        try metadata.encode(exclusions, forKey: .exclusions)
        try metadata.encode(negativeFixtures, forKey: .negativeFixtures)
    }

    public static func validate(_ bytes: Data) throws -> Self {
        let value = try CatalogJSON.decode(Self.self, bytes)
        let doc = value.document
        for text in [value.author, value.rationale] { try PluginValidator.prose(text, field: "attribution") }
        guard value.source == "eriezelagera/thoroughly-app",
              value.exclusions == ["Recovery", "Staging", "Drafts", "Autosaves"],
              value.negativeFixtures == ["Recovery/preview.heic", "Staging/sample.dat"],
              doc.minimumOS != nil, doc.maximumOS != nil,
              doc.application.minimumVersion != nil, doc.application.maximumVersion != nil,
              PersonalRevision(bytes: bytes, document: doc).active else { throw PluginIssue("contribution") }
        let wire = try CatalogJSON.encode(doc)
        var syntax = try PluginPreflight(wire, bundled: false)
        try syntax.run()
        try PluginValidator.validate(doc)
        for rule in doc.rules {
            for part in rule.components {
                guard !RuleResolver.protected(URL(filePath: "/" + part)),
                      PluginValidator.matches(part, "[A-Za-z0-9 _-]{1,64}") else { throw PluginIssue("components") }
            }
        }
        return value
    }

    /// Rebuild a fictional example. No personal identifier, app, free text,
    /// path fragment, extension, model task, file or scan history survives.
    public static func redacted(_ personal: PluginDocument) throws -> Data {
        _ = try personal.json()
        var rules = [PluginDocument.Pattern]()
        for (index, rule) in personal.rules.enumerated() {
            var sample = PluginDocument.draft(example: true).rules[0]
            sample.id = "preview-\(index)"
            if index != 0 { sample.components = ["Previews \(index)"] }
            sample.minimumAgeDays = rule.minimumAgeDays
            rules.append(sample)
        }
        let doc = PluginDocument(schemaVersion: 1, id: "community.example", version: "1.0.0",
            name: "Paper Studio", minimumOS: "14", maximumOS: "29", mode: .standard,
            application: .init(bundleID: "com.paperstudio.mac", minimumVersion: "1", maximumVersion: "3"),
            rules: rules, intelligence: nil)
        let bytes = try CatalogJSON.encode(Self(author: "Example Team", source: "eriezelagera/thoroughly-app",
            rationale: "Old page previews may be regenerated.",
            exclusions: ["Recovery", "Staging", "Drafts", "Autosaves"],
            negativeFixtures: ["Recovery/preview.heic", "Staging/sample.dat"], document: doc))
        _ = try validate(bytes)
        return bytes
    }
}

enum CatalogJSON {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func decode<T: Codable>(_ type: T.Type, _ bytes: Data) throws -> T {
        guard (1...65536).contains(bytes.count) else { throw PluginIssue("size") }
        let value = try JSONDecoder().decode(type, from: bytes)
        guard try encode(value) == bytes else { throw PluginIssue("canonical JSON") }
        return value
    }
}

extension Contribution {
    public init(from decoder: Decoder) throws {
        guard case .patterns(let plugin) = try PluginManifest(from: decoder) else { throw PluginIssue("rules") }
        document = plugin
        let fields = try decoder.container(keyedBy: Field.self)
        let metadata = try fields.nestedContainer(keyedBy: Metadata.self, forKey: .submission)
        author = try metadata.decode(String.self, forKey: .author)
        source = try metadata.decode(String.self, forKey: .source)
        rationale = try metadata.decode(String.self, forKey: .rationale)
        exclusions = try metadata.decode([String].self, forKey: .exclusions)
        negativeFixtures = try metadata.decode([String].self, forKey: .negativeFixtures)
    }
}
