import Foundation

/// Only the independently pinned part of the catalog can supply an inspection profile.
struct InspectionProfile: Codable, Sendable {
    enum Alias: String, Codable, Sendable { case paired, versioned }
    let version, prefix, secondary, additional, target: String
    let alias: Alias
    let files, absence, actions: [String]
    let pins, aliasPins: [String: [String]]
    let environment: [String: String]
    let measurementRoot: String?

    static var architecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unsupported"
        #endif
    }
}

/// Identity includes the approved document revision. Display strings never select behavior.
public struct PackageManager: Sendable, Hashable {
    public let id, name, confidence, scopeNote, warning, scope: String
    public let ruleID, revision: String
    let layout: BundledPlugin.Validation
    let additionalProcesses: Set<String>
    let inspection: InspectionProfile?
    let appended: [String]
    let additive: Bool

    public func supportsGuidance(for entry: Entry, role: ManagerStrategy.Role = .locate) -> Bool {
        guard entry.rule.packageManager == self, !entry.isExcluded else { return false }
        // Legacy read-only commands can help diagnose unfamiliar layouts.
        if !additive && role != .cleanup { return true }
        return entry.packageLayout == self && entry.permitsGuidance && !entry.exceedsGuidanceLimit
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.revision == rhs.revision && lhs.ruleID == rhs.ruleID
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(revision)
        hasher.combine(ruleID)
    }

    public func reportedDirectory(for resource: URL) -> URL {
        appended.reduce(resource) { url, _ in url.deletingLastPathComponent() }
    }

    init(plugin: BundledPlugin, rule: BundledPlugin.Resource, id: String,
         approval: BundledPlugin.Approval, extra: Bool) throws {
        guard let config = plugin.package, let ops = plugin.operations,
              let tool = plugin.detection["tool"], plugin.detection == ["type": "executable", "tool": tool],
              PluginValidator.matches(tool, #"[a-z][a-z0-9-]{0,47}"#),
              let confidence = config.confidence, let note = config.scopeNote, let warning = config.warning,
              let scope = rule.cleanup["scope"], rule.discovery.operation == "locate",
              rule.cleanup == ["operation": "cleanup", "scope": scope, "recovery": "unavailable"],
              ops["locate"]?.capability == "manager.resolve-directory",
              Set(ops.keys).isSubset(of: ["locate", "preview", "cleanup"]),
              ["manager.cleanup", "manager.prune"].contains(ops["cleanup"]?.capability ?? ""),
              config.payload == "cache", config.versioned == nil, config.exclusion == nil
        else { throw PluginIssue("operations") }
        var vectors = Set<[String]>()
        for operation in ops.values {
            guard operation.operationVersion == 1, (1...16).contains(operation.arguments.count),
                  vectors.insert(operation.arguments).inserted,
                  (operation.arguments + (operation.inspectionOptions ?? [])).allSatisfy({
                      PluginValidator.matches($0, #"[A-Za-z0-9_-][A-Za-z0-9_.-]{0,79}"#)
                  }) else { throw PluginIssue("arguments") }
            for (key, value) in operation.environment ?? [:] {
                guard !extra, PluginValidator.matches(key, #"[A-Z][A-Z0-9_]{0,63}"#),
                      PluginValidator.matches(value, #"[A-Za-z0-9_-]{1,32}"#) else { throw PluginIssue("environment") }
            }
        }
        switch ops["preview"]?.capability {
        case "manager.preview-cleanup":
            guard rule.preview == ["operation": "preview", "type": "dry-run"] else { throw PluginIssue("preview") }
        case "manager.measure-size":
            guard rule.preview == ["operation": "preview", "type": "measurement", "measures": "total-size"]
            else { throw PluginIssue("preview") }
        case nil:
            guard rule.preview == ["type": "inventory"] else { throw PluginIssue("preview") }
        default: throw PluginIssue("preview")
        }
        if extra {
            let text = [plugin.name, rule.name, rule.note, confidence, note, warning]
            guard text.allSatisfy({ (1...280).contains($0.count) &&
                $0.rangeOfCharacter(from: .controlCharacters) == nil &&
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) else { throw PluginIssue("package.text") }
            // Opt-in inventory is confined to a dedicated tool subtree outside legacy
            // mutation roots. Extensions cannot request app dispatch, selection or Trash.
            guard scope == "manager-maintained", rule.discovery.append == nil,
                  let components = rule.discovery.components, components.count >= 3,
                  components.starts(with: ["Library", tool]),
                  !["sudo", "su", "doas", "osascript", "env", "open", "exec", "eval", "sh", "bash",
                    "zsh", "fish", "rm", "rmdir", "find", "xargs", "launchctl", "kill"].contains(tool),
                  (3...8).contains(components.count), ["cache", "store", "packages"].contains(components[2]),
                  components.allSatisfy({ PluginValidator.matches($0, #"[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}"#) }),
                  !config.processes.isEmpty, config.processes.contains(tool),
                  (config.processes + (config.inspectionProcesses ?? [])).allSatisfy({
                      PluginValidator.matches($0, #"[a-z0-9_][a-z0-9_.-]{0,63}"#)
                  }),
                  !["caches", "developer", "containers", "preferences", "mail", "keychains"].contains(tool),
                  ops.values.allSatisfy({ op in
                      op.inspectionOptions == nil && op.environment == nil &&
                      op.arguments.allSatisfy { PluginValidator.matches($0, #"[A-Za-z0-9_][A-Za-z0-9_.-]{0,79}"#) }
                  }),
                  rule.validation.profile == "buckets", let dirs = rule.validation.directories, !dirs.isEmpty,
                  rule.validation.suffixes == nil, rule.validation.inspectionOnly == nil,
                  Set(dirs).count == dirs.count, (1...16).contains(dirs.count),
                  let objects = rule.validation.objects, Set(objects.keys) == Set(dirs),
                  objects.values.allSatisfy({ shapes in
                      (1...8).contains(shapes.count) && Set(shapes).count == shapes.count &&
                      shapes.allSatisfy(\.valid)
                  }),
                  (dirs + (rule.validation.optional ?? []) + [rule.validation.marker].compactMap { $0 })
                    .allSatisfy({ PluginValidator.matches($0, #"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,63}"#) })
            else { throw PluginIssue("extension") }
        }
        self.id = plugin.id
        self.ruleID = id
        self.name = plugin.name
        self.scope = scope
        self.scopeNote = note
        self.warning = warning
        self.confidence = confidence
        self.layout = rule.validation
        self.revision = approval.digest
        self.inspection = approval.inspection
        self.additionalProcesses = Set(config.inspectionProcesses ?? [])
        self.appended = rule.discovery.append ?? []
        self.additive = extra
    }
}

/// A role selects an approved literal vector. Only a separate grant can allow inspection.
public struct ManagerStrategy: Equatable, Sendable {
    public enum Role: String, Sendable { case locate, preview, cleanup }
    private let tool: String
    private let operations: [String: BundledPlugin.Operation]
    private let allowed: [String]
    public var dryRun: Bool { operations["preview"]?.capability == "manager.preview-cleanup" }

    public init(_ manager: PackageManager) throws {
        let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
        guard let current = catalog.rules.first(where: { $0.manager == manager })?.manager,
              let plugin = catalog.managers.first(where: { $0.id == current.id }),
              let tool = plugin.detection["tool"], let operations = plugin.operations else { throw Check.changed }
        self.tool = tool
        self.operations = operations
        self.allowed = current.inspection?.actions ?? []
    }

    public func manual(_ role: Role) -> String {
        guard let operation = operations[role.rawValue] else { return "" }
        let assignments = (operation.environment ?? [:]).map { $0.key + "=" + $0.value }.sorted()
        return (assignments + [tool] + operation.arguments).joined(separator: " ")
    }

    func inspection(_ role: Role) throws -> [String] {
        guard role != .cleanup, allowed.contains(role.rawValue), let operation = operations[role.rawValue],
              operation.capability == (role == .locate ? "manager.resolve-directory" : "manager.measure-size"),
              operation.environment == nil else { throw Check.changed }
        return operation.arguments + (operation.inspectionOptions ?? [])
    }
}
