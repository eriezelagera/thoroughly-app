import CryptoKit
import Foundation

/// Exact reviewed documents. An approval binds one whole plugin, including its rules.
struct BundledPlugin: Codable, Sendable {
    struct Catalog: Codable {
        let schemaVersion: Int
        let version: String
        let plugins: [BundledPlugin]
        let approvals: [Approval]

        func validateKeys() throws {
            for plugin in plugins {
                guard Set(plugin.detection.keys).isSubset(of: ["type", "tool", "bundleID"]) else { throw PluginIssue("detection") }
                for rule in plugin.rules.values {
                    guard Set(rule.preview.keys).isSubset(of: ["operation", "type", "measures"]),
                          Set(rule.cleanup.keys).isSubset(of: ["operation", "type", "scope", "recovery", "unit"])
                    else { throw PluginIssue("rules") }
                }
            }
        }
    }

    struct Approval: Codable, Sendable {
        let id, digest: String
        let inspection: InspectionProfile?
    }

    struct Package: Codable, Sendable {
        let processes: [String]
        let payload: String
        let disposition: Disposition
        enum Disposition: String, Codable, Sendable { case review, legacyFolder }
        let exclusion: String?
        let versioned: Versioned?
        let inspectionProcesses: [String]?
        let confidence, scopeNote, warning: String?

        struct Versioned: Codable, Sendable {
            let children, applications: [String]
            let note: String
        }
    }

    struct Operation: Codable, Equatable, Sendable {
        let capability: String
        let operationVersion: Int
        let arguments: [String]
        let inspectionOptions: [String]?
        let environment: [String: String]?
    }

    struct Discovery: Codable {
        let root, operation, defaultRoot: String?
        let components, append: [String]?
    }

    struct Validation: Codable {
        struct ObjectShape: Codable, Hashable {
            let shardHex, nameHex: Int
            let labelSeparator, suffix: String?

            var valid: Bool {
                guard (1...8).contains(shardHex), (16...128).contains(nameHex) else { return false }
                if let suffix, !PluginValidator.matches(suffix, #"[._-][a-zA-Z0-9._-]{1,23}"#) { return false }
                if let labelSeparator { return suffix != nil && ["-", "_", "."].contains(labelSeparator) }
                return true
            }
        }

        let objects: [String: [ObjectShape]]?
        let profile: String
        let inspectionOnly, suffixes, optional, directories: [String]?
        let marker: String?
    }

    struct Resource: Codable {
        let name, note, purpose, impact: String
        let discovery: Discovery
        let validation: Validation
        let preview, cleanup: [String: String]
    }

    let schemaVersion: Int
    let id, name, version, minimumHostVersion: String
    let package: Package?
    let detection: [String: String]
    let operations: [String: Operation]?
    let rules: [String: Resource]

    static func fingerprint<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return SHA256.hash(data: try encoder.encode(value)).map { String(format: "%02x", $0) }.joined()
    }

    // Preserve the ordering of the original persisted rules and native application adapters.
    // Additive profiles have no entry here and can never acquire a legacy adapter.
    private static let applications: [String: [String]] = [
        "steam": ["steam-cache", "steam-code"], "air": ["air-downloads", "air-artifacts", "air-code", "air-web"],
        "codex": ["codex-cache", "codex-js"], "xcode": ["xcode-sdk", "xcode-module", "xcode-stat"],
        "mobilebuildmcp": [BuiltinCatalog.workspaceID]
    ]

    static func declarations(in catalog: Catalog) throws -> [BuiltinCatalog.Declaration] {
        // Independently pin existing semantics, including ALL native inspection grants.
        // Reapproving catalog bytes cannot promote an extension or rebind a legacy rule.
        let legacy = 11
        guard catalog.schemaVersion == 1, catalog.version == "1.0.0",
              catalog.plugins.count == catalog.approvals.count, catalog.plugins.count >= legacy,
              try fingerprint(Array(catalog.approvals.prefix(legacy))) ==
                "d3121f0454bf8e495f613acce68ff143d6b74fd4fa4b0d7488645403b143fde2"
        else { throw PluginIssue("approvals") }
        var ids = Set<String>(), keys = Set<String>(), tools = Set<String>()
        var result: [BuiltinCatalog.Declaration] = []
        for (index, plugin) in catalog.plugins.enumerated() {
            let approval = catalog.approvals[index]
            let extra = index >= legacy
            guard plugin.schemaVersion == 1, plugin.version == catalog.version,
                  plugin.minimumHostVersion == "0.1.0", ids.insert(plugin.id).inserted,
                  PluginValidator.matches(plugin.id, #"thoroughly\.[a-z][a-z0-9-]{0,47}"#),
                  approval.id == plugin.id, try fingerprint(plugin) == approval.digest,
                  !extra || (approval.inspection == nil && plugin.operations != nil),
                  !plugin.rules.isEmpty else { throw PluginIssue("plugins") }
            let owner = String(plugin.id.dropFirst("thoroughly.".count))
            let order = applications[owner] ?? Array(plugin.rules.keys)
            guard Set(order) == Set(plugin.rules.keys) else { throw PluginIssue("rules") }
            if let tool = plugin.detection["tool"], !tools.insert(tool).inserted { throw PluginIssue("detection") }
            for id in order {
                guard keys.insert(id).inserted, let rule = plugin.rules[id],
                      PluginValidator.matches(id, #"[a-z][a-z0-9-]{0,47}"#) else { throw PluginIssue("rules.id") }
                let adapter: BuiltinCatalog.Adapter
                let path: [String]
                var manager: PackageManager?
                if let package = plugin.package {
                    adapter = .package
                    guard order.count == 1, !extra || package.disposition == .review, let components = rule.discovery.components,
                          rule.discovery.root == "home", (1...12).contains(components.count),
                          rule.discovery.defaultRoot == nil else { throw PluginIssue("discovery") }
                    path = components + (rule.discovery.append ?? [])
                    if plugin.operations != nil {
                        manager = try PackageManager(plugin: plugin, rule: rule, id: id, approval: approval, extra: extra)
                    } else if extra || package.versioned != nil && components.count < 2 {
                        throw PluginIssue("package")
                    }
                } else {
                    guard !extra, let native = BuiltinCatalog.Adapter(rawValue: id == "air-web" ? "airWeb" : owner),
                          native != .package, let root = rule.discovery.root else { throw PluginIssue("adapter") }
                    adapter = native
                    path = try plugin.path(for: rule, adapter: adapter, root: root)
                }
                result.append(.init(id: id, label: rule.name, note: rule.note, purpose: rule.purpose,
                                    impact: rule.impact, components: path, adapter: adapter,
                                    legacyName: adapter == .package ? owner : adapter.rawValue,
                                    package: plugin.package, manager: manager, additive: extra))
            }
        }
        return result
    }

    private func path(for rule: Resource, adapter: BuiltinCatalog.Adapter, root: String) throws -> [String] {
        let source = rule.discovery
        if adapter == .mobilebuildmcp {
            guard detection == ["type": "filesystem", "tool": adapter.rawValue], operations == nil,
                  source.root == root, source.components == nil, source.operation == nil,
                  source.defaultRoot == nil, source.append == nil,
                  rule.preview == ["type": "inventory"], rule.cleanup == ["type": "none"]
            else { throw PluginIssue("rules.discovery") }
            return ["Library", "Developer", "MobileBuildMCP", "workspaces"]
        }
        let target = adapter.iconBundleID.map { ["type": "application", "bundleID": $0] }
            ?? ["type": "filesystem", "tool": adapter.rawValue]
        guard detection == target, operations == nil, source.root == root, source.defaultRoot == nil,
              source.operation == nil, source.append == nil,
              let suffix = source.components, (1...12).contains(suffix.count),
              rule.preview == ["type": "inventory"], rule.cleanup == ["type": "trash", "unit": "whole-folder"]
        else { throw PluginIssue("rules.discovery") }
        switch root {
        case "userCaches": return ["Library", "Caches"] + suffix
        case "xcodeDerivedData": return ["Library", "Developer", "Xcode", "DerivedData"] + suffix
        default: throw PluginIssue("rules.root")
        }
    }
}

extension BundledPlugin.Catalog {
    private enum Key: String, CodingKey { case schemaVersion, version, plugins, approvals }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        schemaVersion = try fields.decode(Int.self, forKey: .schemaVersion)
        version = try fields.decode(String.self, forKey: .version)
        approvals = try fields.decode([BundledPlugin.Approval].self, forKey: .approvals)
        plugins = try fields.decode([PluginManifest].self, forKey: .plugins).map {
            guard case .resources(let plugin) = $0 else { throw PluginIssue("plugins") }
            return plugin
        }
    }
}
