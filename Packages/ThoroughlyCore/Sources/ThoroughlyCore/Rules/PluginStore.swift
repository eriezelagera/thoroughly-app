import CryptoKit
import Darwin
import Foundation

/// Configuration is separate from the move journal and never contains consent.
/// The actor handles writes. A directory lock also coordinates other processes
/// and the synchronous, non-suspending final dispatch path.
public actor PluginStore {
    public static let local = PluginStore(home: FileManager.default.homeDirectoryForCurrentUser, discovery: .local)
    nonisolated let home, directory: URL
    let discovery: DiscoveryCoordinator
    nonisolated let client: CatalogClient?
    enum AdmissionWrite { case intent, head }
    let admissionFault: @Sendable (AdmissionWrite) throws -> Void
    /// Exactly one active discovery per store. A superseding attempt revokes old previews.
    var discoveryGeneration: UUID?
    private let beforeReplace: @Sendable () throws -> Void

    init(home: URL, discovery: DiscoveryCoordinator = .init(inventory: { _ in .init(installations: []) }),
         client: CatalogClient? = nil,
         admissionFault: @escaping @Sendable (AdmissionWrite) throws -> Void = { _ in },
         beforeReplace: @escaping @Sendable () throws -> Void = {}) {
        self.client = client
        self.admissionFault = admissionFault
        self.home = home
        self.discovery = discovery
        directory = home.appending(path: "Library/Application Support/com.prgrnnr.Thoroughly.Plugins",
                                   directoryHint: .isDirectory)
        self.beforeReplace = beforeReplace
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

        func validate(id: String) throws -> PersonalRevision {
            let revision = try id.hasPrefix("community.") ?
                PersonalRevision(bytes: bytes, document: Contribution.validate(bytes).document) :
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

        func encode() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(self)
            return Data(SHA256.hash(data: data)) + data
        }
    }

    private nonisolated func builtins() throws -> [Item] {
        let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
        return catalog.rules.map { Item(source: .builtin, id: $0.id, enabled: true) }
    }

    private nonisolated func decode(_ data: Data?) throws -> State {
        let bundled = try builtins()
        guard let data else { return State(items: bundled, readOnly: false, token: Data()) }
        guard data.count > 32, data.prefix(32).elementsEqual(SHA256.hash(data: data.dropFirst(32))) else {
            throw Check.changed
        }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data.dropFirst(32))
        let items = envelope.items
        let index = try envelope.cache?.verified(using: client)
        guard envelope.format == (index == nil ? 1 : 2), envelope.catalog == BuiltinCatalog.digest, try envelope.encode() == data,
              items.count <= 64, Set(items.map(\.id)).count == items.count,
              items.filter({ $0.source == .builtin }).map(\.id) == bundled.map(\.id) else { throw Check.changed }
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
                guard item.id.hasPrefix("personal."), let active = item.active else { throw Check.changed }
                let current = try active.validate(id: item.id)
                if let previous = item.previous {
                    let old = try previous.validate(id: item.id)
                    try checkUpdate(old, current)
                }
                if let staged = item.staged { try checkUpdate(current, staged.validate(id: item.id)) }
            }
        }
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
            let bytes = try Envelope(format: cache == nil ? 1 : 2, generation: UUID(), catalog: BuiltinCatalog.digest,
                                     items: items, cache: cache).encode()
            let next = try decode(bytes)
            try Task.checkCancellation()
            if let old = try files.read("registry") {
                guard try decode(old) == expected else { throw Check.changed }
                let backup = try files.read("previous")
                if let backup { _ = try decode(backup) }
                try files.replace("previous", expected: backup, data: old, validate: { _ = try self.decode($0) })
            }
            try files.replace("registry", expected: try files.read("registry"), data: bytes) { written in
                guard try self.decode(written) == next, try self.current(files) == expected else { throw Check.changed }
                try self.beforeReplace()
                try self.requireAdmitted(next)
                try source?.revalidate(using: self.discovery, home: self.home)
                try Task.checkCancellation()
                // Before the first publication, persist evidence of the previous
                // (bundled-only) state. A crash in this window or later loss of the
                // registry must never be mistaken for a fresh writable install.
                if expected.token.isEmpty {
                    let initial = try Envelope(format: 1, generation: UUID(), catalog: BuiltinCatalog.digest,
                                               items: expected.items).encode()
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
                try checkUpdate(old.validate(id: id), revision)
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
