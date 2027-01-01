import CryptoKit
import Darwin
import Foundation
import os

/// Configuration is separate from the move journal and never contains consent.
/// The actor handles writes. A directory lock also coordinates other processes
/// and the synchronous, non-suspending final dispatch path.
public actor PluginStore {
    static let registryName = "com.prgrnnr.Thoroughly.Plugins.v1"
    public static let local = PluginStore(home: FileManager.default.homeDirectoryForCurrentUser, discovery: .local,
        guidanceRules: { budget, home in RuleResolver.resolve(mode: .caches, discovery: budget, home: home) })
    nonisolated let home, directory: URL
    let discovery: DiscoveryCoordinator
    nonisolated let client: CatalogClient?
    enum AdmissionWrite { case intent, head }
    let admissionFault: @Sendable (AdmissionWrite) throws -> Void
    /// Exactly one active discovery per store. A superseding attempt revokes old previews.
    var discoveryGeneration: UUID?
    private nonisolated let guidanceBusy = OSAllocatedUnfairLock(initialState: false)
    private nonisolated let diagnosticBusy = OSAllocatedUnfairLock(initialState: false)
    private nonisolated let guidanceTimeout: Duration
    private nonisolated let guidanceRules: (@Sendable (Discovery, URL) -> RuleResolver)?
    private nonisolated let duringGuidanceWalk: (@Sendable (Int) -> Void)?
    private nonisolated let guidanceActivity: @Sendable () throws -> Activity
    private let beforeReplace: @Sendable () throws -> Void

    init(home: URL, discovery: DiscoveryCoordinator = .init(inventory: { _ in .init(installations: []) }),
         client: CatalogClient? = nil,
         admissionFault: @escaping @Sendable (AdmissionWrite) throws -> Void = { _ in },
         guidanceTimeout: Duration = .seconds(2),
         guidanceRules: (@Sendable (Discovery, URL) -> RuleResolver)? = nil,
         duringGuidanceWalk: (@Sendable (Int) -> Void)? = nil,
         guidanceActivity: @escaping @Sendable () throws -> Activity = Activity.current,
         beforeReplace: @escaping @Sendable () throws -> Void = {}) {
        self.client = client
        self.admissionFault = admissionFault
        self.home = home
        self.discovery = discovery
        directory = home.appending(path: "Library/Application Support/\(Self.registryName)",
                                   directoryHint: .isDirectory)
        self.beforeReplace = beforeReplace
        self.duringGuidanceWalk = duringGuidanceWalk
        self.guidanceActivity = guidanceActivity
        self.guidanceRules = guidanceRules
        self.guidanceTimeout = guidanceTimeout
    }

    public struct Revision: Codable, Sendable, Equatable {
        public let bytes: Data
        public let app: URL
        public let digest: Data

        init(_ bytes: Data, app: URL) {
            self.bytes = bytes
            self.app = app
            digest = Data(SHA256.hash(data: bytes))
        }

        func validate(id: String, origin: Item.Source) throws -> PersonalRevision {
            guard origin != .builtin else { throw Check.changed }
            let revision = try origin == .community ?
                PersonalRevision(bytes: bytes, document: Contribution.validate(bytes).document, community: true) :
                PluginValidator.personal(bytes)
            guard revision.active, revision.document.id == id, digest.elementsEqual(SHA256.hash(data: bytes)),
                  app.isFileURL, app.host(percentEncoded: false) == nil || app.host() == "",
                  app.pathExtension == "app", app.path.hasPrefix("/"), !app.pathComponents.contains(".."), !app.pathComponents.contains(".")
            else { throw Check.changed }
            return revision
        }
    }

    public struct Item: Codable, Sendable, Identifiable, Equatable {
        public enum Source: String, Codable, Sendable { case builtin, personal, community }
        public let source: Source
        public let id: String
        public internal(set) var enabled: Bool
        public internal(set) var active, previous, staged: Revision?
        public var activeDigest: Data { active?.digest ?? Data(BuiltinCatalog.digest.utf8) }
    }

    public struct State: Sendable, Equatable {
        public let items: [Item]
        public let readOnly: Bool
        let token: Data
        var index: CatalogIndex?
    }

    private struct Envelope: Codable {
        let format: Int
        let generation: UUID
        let catalog: String
        let items: [Item]
        var cache: CatalogCache?
        // The dynamic adapter does not consume one of the 64 persisted slots.
        // Omit its default so existing registries keep their canonical encoding.
        let workspaceDisabled: Bool?
        // Only enabled, reviewed extensions are persisted. Older decoders refuse
        // the new field via canonical byte equality, rather than forgetting consent.
        let optIns: [String: String]?

        // A veto carries no consent. Readers missing its exact declaration
        // cannot admit this registry, even after the user opted out.
        let requiredBoundaries: [String: String]?

        init(items: [Item], cache: CatalogCache? = nil, boundaries: [String: String]?) throws {
            requiredBoundaries = boundaries
            let workspace = items.filter { $0.id == BuiltinCatalog.workspaceID }
            guard workspace.count == 1, let item = workspace.first,
                  item == Item(source: .builtin, id: BuiltinCatalog.workspaceID, enabled: item.enabled)
            else { throw Check.changed }
            format = cache == nil ? 1 : 2
            generation = UUID()
            catalog = BuiltinCatalog.registryDigest
            self.cache = cache
            let additions = try BuiltinCatalog.reviewed(BuiltinCatalog.resource()).rules.filter(\.additive)
            var enabled = [String: String]()
            let extraIDs = Set(additions.map(\.id))
            for rule in additions {
                let matches = items.filter { $0.id == rule.id }
                guard matches.count == 1, let current = matches.first, let manager = rule.manager,
                      current == Item(source: .builtin, id: rule.id, enabled: current.enabled) else { throw Check.changed }
                if current.enabled { enabled[rule.id] = manager.revision }
            }
            optIns = enabled.isEmpty ? nil : enabled
            self.items = items.filter { $0.id != BuiltinCatalog.workspaceID && !extraIDs.contains($0.id) }
            workspaceDisabled = item.enabled ? nil : true
        }

        func encode() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(self)
            return Data(SHA256.hash(data: data)) + data
        }
    }

    private func requiredBoundaries() throws -> [String: String]? {
        let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
        var required = [String: String]()
        for rule in catalog.rules where rule.additive {
            guard let manager = rule.manager else { throw Check.changed }
            if !PathSafety.plainOrAbsent(home: home, components: rule.components) {
                required[rule.id] = manager.revision
            }
        }
        return required.isEmpty ? nil : required
    }

    private nonisolated func builtins() throws -> [Item] {
        let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
        return (catalog.rules + [catalog.workspace]).map { Item(source: .builtin, id: $0.id, enabled: !$0.additive) }
    }

    private nonisolated func decode(_ data: Data?) throws -> State {
        let bundled = try builtins()
        guard let data else { return State(items: bundled, readOnly: false, token: Data()) }
        guard data.count > 32, data.prefix(32).elementsEqual(SHA256.hash(data: data.dropFirst(32))) else {
            throw Check.changed
        }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data.dropFirst(32))
        let base = bundled.dropLast().filter(\.enabled)
        let additions = try BuiltinCatalog.reviewed(BuiltinCatalog.resource()).rules.filter(\.additive)
        let optIns = envelope.optIns ?? [:]
        guard envelope.requiredBoundaries?.isEmpty != true,
              (envelope.requiredBoundaries ?? [:]).allSatisfy({ key, revision in
                  additions.contains { $0.id == key && $0.manager?.revision == revision }
              }),
              envelope.optIns?.isEmpty != true, Set(optIns.keys).isSubset(of: Set(additions.map(\.id))),
              Set(envelope.items.map(\.id)).isDisjoint(with: additions.map(\.id)) else { throw Check.changed }
        var items = envelope.items
        let index = try envelope.cache?.verified(using: client)
        guard envelope.format == (index == nil ? 1 : 2), envelope.catalog == BuiltinCatalog.registryDigest,
              try envelope.encode() == data,
              items.count <= 64, Set(items.map(\.id)).count == items.count,
              items.filter({ $0.source == .builtin }).map(\.id) == base.map(\.id),
              envelope.workspaceDisabled != false else { throw Check.changed }
        for item in items {
            switch item.source {
            case .builtin:
                guard item.active == nil, item.previous == nil, item.staged == nil else { throw Check.changed }
            case .community:
                guard let index, let active = item.active, item.staged == nil,
                      !item.enabled || !index.manifest.revoked.contains(CatalogRelease.digest(active.bytes))
                else { throw Check.changed }
                let current = try index.validate(active, id: item.id)
                if let previous = item.previous {
                    let prior = try index.validate(previous, id: item.id)
                    guard previous.app == active.app, previous.bytes != active.bytes,
                          prior.document.application.bundleID == current.document.application.bundleID
                    else { throw Check.changed }
                }
            case .personal:
                guard let active = item.active else { throw Check.changed }
                let current = try active.validate(id: item.id, origin: item.source)
                if let previous = item.previous {
                    let old = try previous.validate(id: item.id, origin: item.source)
                    try checkUpdate(old, current)
                }
                if let staged = item.staged { try checkUpdate(current, staged.validate(id: item.id, origin: item.source)) }
            }
        }
        for (offset, rule) in additions.enumerated() {
            let revision = optIns[rule.id]
            guard revision == nil || revision == rule.manager?.revision else { throw Check.changed }
            items.insert(Item(source: .builtin, id: rule.id, enabled: revision != nil), at: base.count + offset)
        }
        items.insert(Item(source: .builtin, id: BuiltinCatalog.workspaceID, enabled: envelope.workspaceDisabled != true),
                     at: bundled.count - 1)
        return State(items: items, readOnly: false, token: Data(data.prefix(32)), index: index)
    }

    private nonisolated func checkUpdate(_ old: PersonalRevision, _ next: PersonalRevision) throws {
        guard old.document.application.bundleID == next.document.application.bundleID,
              let a = PluginValidator.version(old.document.version), let b = PluginValidator.version(next.document.version),
              a.lexicographicallyPrecedes(b) else {
            throw PluginIssue("version", "Use a newer version and keep the original application.")
        }
    }

    public func load() -> State {
        let state = stored()
        guard let client, !state.readOnly else { return state }
        do { return try reconcile(state, using: client.verifier) }
        catch { return State(items: state.items, readOnly: true, token: state.token) }
    }

    private nonisolated func stored() -> State {
        do {
            return try locked { files in
                do { return try current(files) }
                catch {
                    guard let bytes = try files.read("previous") else { throw Check.changed }
                    let previous = try decode(bytes)
                    return State(items: previous.items, readOnly: true, token: previous.token)
                }
            }
        } catch {
            return State(items: (try? builtins()) ?? [], readOnly: true, token: Data())
        }
    }

    private nonisolated func current(_ files: RegistryFiles) throws -> State {
        let data = try files.read("registry")
        if data == nil, try files.read("previous") != nil { throw Check.changed }
        return try decode(data)
    }

    /// Cross-process compare-and-swap. Never publish a staged candidate.
    func change(_ expected: State, source: PluginDraftBuilder? = nil,
                        _ update: (inout [Item]) throws -> Void) throws -> State {
        try operationLease {
            try write(expected, source: source, cache: expected.index?.cache, update)
        }
    }

    /// Only verified catalog metadata can cross the batch lease. It can
    /// disable revoked items, never enable or replace an active revision.
    func cache(_ cache: CatalogCache, in state: State, manifest: CatalogManifest) throws -> State {
        try write(state, source: nil, cache: cache) { items in
            for i in items.indices where items[i].source == .community {
                if let active = items[i].active, manifest.revoked.contains(CatalogRelease.digest(active.bytes)) {
                    items[i].enabled = false
                }
            }
        }
    }

    private func write(_ expected: State, source: PluginDraftBuilder?, cache: CatalogCache?,
                       _ update: (inout [Item]) throws -> Void) throws -> State {
        try locked { files in
            guard !expected.readOnly, try current(files) == expected else { throw Check.changed }
            var items = expected.items
            try update(&items)
            let boundaries = try requiredBoundaries()
            let bytes = try Envelope(items: items, cache: cache, boundaries: boundaries).encode()
            let next = try decode(bytes)
            try Task.checkCancellation()
            if let old = try files.read("registry") {
                guard try decode(old) == expected else { throw Check.changed }
                let backup = try files.read("previous")
                if let backup { _ = try decode(backup) }
                // Never leave withdrawn opt-ins in recovery. Keep every other
                // prior value, including personal revisions and the catalog cache.
                var recovery = expected.items
                let additions = try BuiltinCatalog.reviewed(BuiltinCatalog.resource()).rules.filter(\.additive)
                let withdrawn = Set(additions.map(\.id)).subtracting(items.filter(\.enabled).map(\.id))
                for index in recovery.indices where withdrawn.contains(recovery[index].id) {
                    recovery[index].enabled = false
                }
                let oldEnvelope = try JSONDecoder().decode(Envelope.self, from: old.dropFirst(32))
                let preserve = recovery == expected.items && oldEnvelope.requiredBoundaries == boundaries
                let prior = preserve ? old : try Envelope(items: recovery, cache: expected.index?.cache,
                                                          boundaries: boundaries).encode()
                try files.replace("previous", expected: backup, data: prior) { written in
                    guard try self.decode(written).items == recovery else { throw Check.changed }
                }
            }
            try files.replace("registry", expected: try files.read("registry"), data: bytes) { written in
                guard try self.decode(written) == next, try self.current(files) == expected else { throw Check.changed }
                try self.beforeReplace()
                try self.requireAdmitted(next)
                try source?.revalidate(using: self.discovery, home: self.home)
                try Task.checkCancellation()
                guard try self.requiredBoundaries() == boundaries else { throw Check.changed }
                // Before the first publication, persist evidence of the previous
                // (bundled-only) state. A crash in this window or later loss of the
                // registry must never be mistaken for a fresh writable install.
                if expected.token.isEmpty {
                    let initial = try Envelope(items: expected.items, boundaries: boundaries).encode()
                    try files.replace("previous", expected: nil, data: initial) { _ = try self.decode($0) }
                }
            }
            return next
        }
    }

    func publish(_ bytes: Data, app: URL, replacing: String?, in state: State,
                 source: PluginDraftBuilder? = nil) throws -> State {
        let revision = try PluginValidator.personal(bytes)
        let id = revision.document.id
        let next = Revision(bytes, app: app)
        return try change(state, source: source) { items in
            if let replacing {
                guard id == replacing, let i = items.firstIndex(where: { $0.id == id }),
                      items[i].source == .personal, let old = items[i].active else { throw Check.changed }
                try checkUpdate(old.validate(id: id, origin: .personal), revision)
                items[i].previous = old
                items[i].active = next
                items[i].staged = nil
            } else {
                guard !items.contains(where: { $0.id == id }) else { throw PluginIssue("id", "Already installed") }
                items.append(Item(source: .personal, id: id, enabled: true, active: next))
            }
        }
    }

    public func setEnabled(_ enabled: Bool, id: String, in state: State) throws -> State {
        try change(state) { items in
            guard let i = items.firstIndex(where: { $0.id == id }) else { throw Check.changed }
            guard !enabled || !state.revoked(id) else { throw PluginIssue("Revoked") }
            items[i].enabled = enabled
        }
    }

    /// Commit the exact bundled group in one registry revision, including from a mixed state.
    public func setEnabled(_ enabled: Bool, bundledGroup group: [Item], in state: State) throws -> State {
        try change(state) { items in
            guard group.count > 1, let bundle = group.first?.bundledApplicationID?.lowercased() else {
                throw Check.changed
            }
            let indices = items.indices.filter {
                items[$0].source == .builtin && items[$0].bundledApplicationID?.lowercased() == bundle
            }
            guard indices.map({ items[$0] }) == group else { throw Check.changed }
            for index in indices { items[index].enabled = enabled }
        }
    }

    public func remove(_ id: String, in state: State) throws -> State {
        try change(state) { items in
            guard let i = items.firstIndex(where: { $0.id == id && $0.source != .builtin }) else { throw Check.changed }
            items.remove(at: i)
        }
    }

    /// Only the temporary metadata report can borrow a verified first-run policy.
    /// Keep the empty token intact. No other consumer gains a new admission path.
    nonisolated func withTemporaryArtifactPolicy(
        watch: GuidanceWatch,
        _ inspect: (State, () -> Bool, () throws -> Void) throws -> TemporaryArtifactInspector.Report
    ) throws -> TemporaryArtifactInspector.Report {
        guard !catalogAvailable else { throw Check.changed }
        return try RegistryFiles.withExistingLock(directory: directory, watch: watch) { files in
            let state = try current(files)
            guard !state.readOnly else { throw Check.changed }
            if state.token.isEmpty { try files.requirePristine() }
            return try inspect(state, { files.unchanged }) {
                guard try self.current(files) == state, files.unchanged else { throw Check.changed }
                if state.token.isEmpty { try files.requirePristine() }
            }
        }
    }

    /// Inspection supports the local registry only. Never repair or create it here.
    nonisolated func withInspectionPolicy<T>(_ body: (State, () throws -> Void) throws -> T) throws -> T {
        guard !catalogAvailable else { throw Check.changed }
        return try RegistryFiles.withExistingLock(directory: directory) { files in
            let state = try current(files)
            return try body(state) {
                guard try self.current(files) == state else { throw Check.changed }
            }
        }
    }

    private struct GuidanceEvidence: Sendable {
        let rules: [Rule]
        let inputs: [Discovery.Input]
    }

    private nonisolated func requireGuidance(_ row: Entry, _ manager: PackageManager, in state: State) throws {
        try state.require(row.pluginToken)
        let reviewed = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
        guard state.items.contains(where: { $0.id == manager.ruleID && $0.enabled && $0.source == .builtin }),
              let declaration = reviewed.rules.first(where: { $0.manager == manager }),
              declaration.resolve(home: home, version: reviewed.version).id.utf8.elementsEqual(row.id.utf8)
        else { throw Check.changed }
    }

    /// Keep conflict evidence valid across the clipboard handoff. Observe
    /// exact objects only. A missing component depends on its parent's membership.
    /// Never follow an indirect boundary to install a watch.
    private nonisolated func watchBoundaries(_ evidence: GuidanceEvidence?, budget: Discovery,
                                             monitor: GuidanceWatch) throws {
        var watched = Set<Data>()
        var membership = Set<Data>()
        func attach(_ path: String, children: Bool) throws {
            try budget.checkDeadline()
            let key = Data(path.utf8)
            if children ? membership.contains(key) : watched.contains(key) { return }
            let fd = open(path, O_EVTONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { throw Check.changed }
            defer { close(fd) }
            try monitor.add(fd, allowMembershipChanges: !children)
            watched.insert(key)
            if children { membership.insert(key) }
        }
        func observe(_ url: URL, physical: String? = nil) throws {
            guard url.isFileURL, url.path.hasPrefix("/") else { throw Check.changed }
            var pending = Array(url.path.split(separator: "/").reversed())
            var parts = [Substring]()
            var links = 0
            while let component = pending.popLast() {
                try budget.checkDeadline()
                // Resolve only recorded aliases, one component at a time.
                // A directory crossed before ".." must stay under observation.
                if physical != nil, component == "." { continue }
                if physical != nil, component == ".." {
                    if !parts.isEmpty { parts.removeLast() }
                    continue
                }
                guard component != ".", component != ".." else { throw Check.changed }
                let parent = "/" + parts.joined(separator: "/")
                let path = (parts.isEmpty ? "/" : parent + "/") + component
                if !watched.contains(Data(path.utf8)) {
                    var info = stat()
                    guard lstat(path, &info) == 0 else {
                        guard physical == nil, errno == ENOENT, !parts.isEmpty else { throw Check.changed }
                        try attach(parent, children: true)
                        return
                    }
                    if info.st_mode & S_IFMT == S_IFLNK {
                        guard physical != nil, links < 32 else { throw Check.changed }
                        links += 1
                        try attach(parent, children: true)
                        let dest = try FileManager.default.destinationOfSymbolicLink(atPath: path)
                        if dest.hasPrefix("/") { parts.removeAll() }
                        pending.append(contentsOf: dest.split(separator: "/").reversed())
                        continue
                    }
                    guard pending.isEmpty || info.st_mode & S_IFMT == S_IFDIR else { throw Check.changed }
                    try attach(path, children: false)
                }
                parts.append(component)
            }
            let resolved = "/" + parts.joined(separator: "/")
            if let physical, !resolved.utf8.elementsEqual(physical.utf8) { throw Check.changed }
            try attach(resolved, children: true)
        }
        // flock coordinates app writers. Watch out-of-band writes, replacements
        // and the absence of first-run state through the clipboard handoff.
        try observe(directory)
        try observe(directory.appending(path: "registry"))
        guard let evidence else { return }
        for rule in evidence.rules {
            try budget.checkDeadline()
            // Disabled rules and exclusions still veto overlap. Bind existing
            // aliases to their current physical location, just as discovery does.
            if let raw = realpath(rule.id, nil) {
                defer { free(raw) }
                guard let physical = String(validatingCString: raw) else { throw Check.changed }
                try observe(rule.url, physical: physical)
            } else {
                guard errno == ENOENT else { throw Check.changed }
                try observe(rule.url)
            }
        }
        for input in evidence.inputs {
            switch input {
            case .location(let url, _): try observe(url)
            case .alias(let url, let physical): try observe(url, physical: physical)
            }
        }
    }

    private nonisolated func verifyGuidance(_ row: Entry, _ evidence: GuidanceEvidence?,
                                             deadline: ContinuousClock.Instant) throws -> GuidanceWatch {
        let budget = Discovery(deadline: deadline)
        let monitor = try GuidanceWatch(limit: Entry.guidanceWatchLimit)
        try watchBoundaries(evidence, budget: budget, monitor: monitor)
        guard let evidence else { return monitor }
        func checkBoundaries() throws {
            for input in evidence.inputs {
                try budget.checkDeadline()
                try input.verify()
            }
            guard EligibilityPolicy.Boundaries(evidence.rules, deadline: deadline).permits(row.rule)
            else { throw Check.changed }
        }
        try checkBoundaries()
        // Keep earlier branches under observation while the remaining
        // descendants and external conflict boundaries are checked.
        var visits = 0
        let tree = try PathSafety(row.rule, budget: budget, watch: monitor) { [duringGuidanceWalk] _ in
            visits += 1
            duringGuidanceWalk?(visits)
        }
        guard !tree.unsafeForGuidance, tree.chain == row.chain, tree.fingerprint == row.fingerprint,
              tree.files == row.files, tree.bytes == row.bytes else { throw Check.changed }
        // A sibling can become a conflicting alias without changing the store.
        // Recheck both sets of inputs in the same budget before returning to the clipboard.
        try checkBoundaries()
        try PathSafety.withTarget(row.rule.url) { _, chain in
            guard chain == row.chain else { throw Check.changed }
        }
        try budget.checkDeadline()
        return monitor
    }

    private nonisolated func requireIdle(_ row: Entry, _ manager: PackageManager) throws {
        let activity = try guidanceActivity()
        guard activity.reason(row.rule) == nil, activity.processes.isDisjoint(with: manager.additionalProcesses)
        else { throw Check.activity }
    }

    /// Probe activity off the main actor without holding the registry lock.
    /// No manager is launched.
    private nonisolated func guidanceEvidence(_ row: Entry, _ manager: PackageManager,
                                               expiry: ContinuousClock.Instant) throws -> GuidanceEvidence {
        let state = try withInspectionPolicy { state, recheck in
            try requireGuidance(row, manager, in: state)
            try recheck()
            return state
        }
        try Task.checkCancellation()
        guard ContinuousClock.now < expiry else { throw Check.changed }
        try requireIdle(row, manager)
        // Rediscover active and veto-only locations off the UI actor. Resolve
        // their physical aliases again inside the final registry lease.
        guard let guidanceRules else { throw Check.changed }
        let budget = Discovery(deadline: expiry, trackInputs: true)
        let base = guidanceRules(budget, home)
        let set = try state.applying(to: base, request: ScanRequest(), home: home, discovery: budget, dispatch: true)
        try budget.checkDeadline()
        guard budget.gaps.isEmpty, set.visible.contains(where: {
            $0 == row.rule && $0.packageManager == manager && $0.id.utf8.elementsEqual(row.id.utf8)
        }) else { throw Check.changed }
        let exclusions = row.guidanceExclusions.map {
            Rule("Excluded", "Review", home.appending(path: $0.rawValue), "", reviewOnly: true)
        }
        return GuidanceEvidence(rules: set.visible + set.constraints + exclusions, inputs: budget.inputs)
    }

    private enum GuidanceStep: Sendable {
        case review
        case commit(Int32, ContinuousClock.Instant)
    }

    /// The caller owns the clipboard. A single worker holds the registry, exclusion
    /// lease and watches. No delayed worker can retain or invoke the caller's copy.
    @MainActor public func copyGuidance(for row: Entry, role: ManagerStrategy.Role,
                                        underExclusions: @escaping @Sendable (() throws -> Void) throws -> Void,
                                        current: @MainActor () -> Bool,
                                        _ copy: @MainActor () -> Bool) async -> Bool {
        guard !Task.isCancelled, let manager = row.rule.packageManager,
              manager.supportsGuidance(for: row, role: role) else { return false }
        let requiresInventory = manager.additive || role == .cleanup
        // Bound each kind of worker independently. A stalled process probe
        // cannot monopolize diagnostics. All commits still share both leases.
        let admission = requiresInventory ? guidanceBusy : diagnosticBusy
        guard admission.withLock({ busy in
                  guard !busy else { return false }
                  busy = true
                  return true
              }) else { return false }
        // Existing location and diagnostic lines carry no inventory claim.
        // A busy UI need not fit them inside a filesystem freshness window.
        let expiry = ContinuousClock.now.advanced(by: requiresInventory ? guidanceTimeout : .seconds(5))
        let (steps, output) = AsyncStream<GuidanceStep>.makeStream()
        let resume = DispatchSemaphore(value: 0)
        let stopped = OSAllocatedUnfairLock(initialState: false)
        let timer = Task.detached {
            do { try await Task.sleep(until: expiry, clock: .continuous) } catch { return }
            output.finish()
        }
        defer {
            timer.cancel()
            stopped.withLock { $0 = true }
            output.finish()
            // A timed-out or cancelled caller never waits for blocked filesystem
            // or process calls. The worker retains its leases until it drains.
            resume.signal()
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            defer {
                admission.withLock { $0 = false }
                output.finish()
            }
            func check() throws {
                guard !stopped.withLock({ $0 }), ContinuousClock.now < expiry else { throw Check.changed }
            }
            do {
                try check()
                let evidence = requiresInventory
                    ? try guidanceEvidence(row, manager, expiry: expiry) : nil
                try check()
                output.yield(.review)
                resume.wait()
                try check()
                // Repeat the process and open-file check after rediscovery and
                // review, still outside both leases and within the same timeout.
                if requiresInventory { try requireIdle(row, manager) }
                try check()
                try withInspectionPolicy { state, recheck in
                    try requireGuidance(row, manager, in: state)
                    try withoutActuallyEscaping(recheck) { verifyRegistry in
                        try underExclusions {
                            try check()
                            try verifyRegistry()
                            let deadline = evidence == nil ? expiry : min(expiry, ContinuousClock.now.advanced(by: .milliseconds(250)))
                            let monitor = try self.verifyGuidance(row, evidence, deadline: deadline)
                            try verifyRegistry()
                            try check()
                            // Keep the borrowed queue valid for the entire main-actor
                            // turn, including the nonblocking poll and pasteboard write.
                            withExtendedLifetime(monitor) {
                                output.yield(.commit(monitor.queue, deadline))
                                resume.wait()
                            }
                        }
                    }
                }
            } catch { return }
        }
        var copied = false
        for await step in steps {
            guard !Task.isCancelled, ContinuousClock.now < expiry else { return copied }
            switch step {
            case .review:
                if !current() { stopped.withLock { $0 = true } }
            case .commit(let queue, let deadline):
                if current(), !Task.isCancelled, ContinuousClock.now < deadline,
                   (try? GuidanceWatch.poll(queue)) != nil {
                    copied = copy()
                }
            }
            resume.signal()
        }
        return copied
    }

    /// A revocation may publish between targets. Hold the registry from
    /// the final policy comparison through this target's adapter call.
    nonisolated func withPolicy<T>(_ operation: (State, DispatchUnderPolicy) throws -> T) throws -> T {
        if catalogAvailable {
            return try operationLease {
                let state = try locked(current)
                try requireAdmitted(state)
                return try operation(state) { dispatch in
                    try self.locked { files in
                        guard try self.current(files) == state else { throw Check.changed }
                        try self.requireAdmitted(state)
                        try dispatch { try self.requireAdmitted(state) }
                    }
                }
            }
        }
        return try locked { files in
            let state = try current(files)
            return try operation(state) { dispatch in
                try files.verify()
                guard try self.current(files) == state else { throw Check.changed }
                try dispatch {}
            }
        }
    }

    /// A separate lock keeps ordinary publications out of the whole batch
    /// while allowing a new revocation to invalidate its next target.
    private nonisolated func operationLease<T>(_ body: () throws -> T) throws -> T {
        guard catalogAvailable else { return try body() }
        let lease = directory.deletingLastPathComponent().appending(component: "com.prgrnnr.Thoroughly.Dispatch",
                                                                     directoryHint: .isDirectory)
        return try RegistryFiles.withLock(home: home, directory: lease) { _ in try body() }
    }

    private nonisolated func locked<T>(_ body: (RegistryFiles) throws -> T) throws -> T {
        try RegistryFiles.withLock(home: home, directory: directory, body)
    }
}
