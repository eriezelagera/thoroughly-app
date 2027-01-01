import Foundation

/// One wire document for both literal file matches and native resource declarations.
/// Decoding a variant grants no permissions. Each host entry point selects its allowed variant.
enum PluginManifest: Codable, Sendable {
    case patterns(PluginDocument)
    case resources(BundledPlugin)

    private enum Field: String, CodingKey { case schemaVersion, detection, application }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Field.self)
        guard try fields.decode(Int.self, forKey: .schemaVersion) == 1,
              fields.contains(.detection) != fields.contains(.application) else {
            throw PluginIssue("schemaVersion", "Expected one v1 matching strategy")
        }
        if fields.contains(.detection) {
            self = .resources(try BundledPlugin(from: decoder))
        } else {
            self = .patterns(try PluginDocument(from: decoder))
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .patterns(let document): try document.encode(to: encoder)
        case .resources(let document): try document.encode(to: encoder)
        }
    }
}

/// The v1 wire format carries no provenance, policy, scan URLs or executable instructions.
public struct PluginDocument: Codable, Equatable, Sendable {
    enum Mode: String, Codable { case standard, intelligent, hybrid }
    public struct Application: Codable, Equatable, Sendable {
        public var bundleID: String
        public let minimumVersion, maximumVersion: String?
    }
    public struct Pattern: Codable, Equatable, Sendable {
        public var id, label, purpose, impact, root: String
        public var components, extensions: [String]
        public var minimumAgeDays: Int
    }
    struct Intelligence: Codable, Equatable, Sendable {
        let task, instructionID: String
        let signals: [String]
        let guidance: String?
    }
    let schemaVersion: Int
    public var id, version, name: String
    public let minimumOS, maximumOS: String?
    let mode: Mode
    public var application: Application
    public var rules: [Pattern]
    let intelligence: Intelligence?

    /// For review only. The provider never receives this description or the guidance.
    public var intelligenceSummary: String? {
        guard let intelligence else { return nil }
        return String(localized: "Optional on-device task · \(mode.rawValue) · \(intelligence.task) · \(intelligence.signals.joined(separator: ", "))")
    }
    public var contributorGuidance: String? { intelligence?.guidance }
}

public struct PluginIssue: LocalizedError {
    let field, reason: String
    init(_ field: String, _ reason: String = "Invalid or unsupported value") {
        self.field = field
        self.reason = reason
    }
    public var errorDescription: String? { field + " · " + reason }
}

/// Only a complete validation can construct a revision. Retain the input byte for byte.
struct PersonalRevision: Sendable {
    let bytes: Data
    let document: PluginDocument
    let community: Bool
    // Compatible modes retain deterministic review scopes even when AI is off.
    var active: Bool {
        switch (document.mode, document.intelligence?.task) {
        case (.standard, nil), (.hybrid, "classify"), (.hybrid, "explain"), (.intelligent, "discover"): true
        default: false
        }
    }

    init(bytes: Data, document: PluginDocument, community: Bool = false) {
        self.community = community
        self.bytes = bytes
        self.document = document
    }
}

extension PluginValidator {
    static func personal(_ bytes: Data) throws -> PersonalRevision {
        guard case .patterns(let document) = try decode(PluginManifest.self, bytes: bytes) else {
            throw PluginIssue("rules")
        }
        try validate(document)
        return PersonalRevision(bytes: bytes, document: document)
    }
}
