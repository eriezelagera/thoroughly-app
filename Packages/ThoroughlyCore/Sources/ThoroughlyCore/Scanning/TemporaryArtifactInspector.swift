import Darwin
import Foundation

/// Explicit, synchronous metadata inspection. Run off the main actor. There is no scan or move adapter.
public struct TemporaryArtifactInspector {
    public enum Family: Hashable, Sendable { case codex, thoroughlyFixtures }
    public enum Evidence: CaseIterable, Sendable {
        case codexFilePattern, codexDirectoryPattern, likelyFixtureRoot, matchingSample
        var family: Family {
            switch self {
            case .codexFilePattern, .codexDirectoryPattern: .codex
            case .likelyFixtureRoot, .matchingSample: .thoroughlyFixtures
            }
        }
    }
    public enum Coverage: Sendable { case complete, excluded, partial, unavailable, changed, limited }
    public enum SkipReason: CaseIterable, Sendable { case notPrivate, safety, inaccessible }
    public enum Comparison: Sendable { case notRequested, unavailable, differentRoot, available }

    /// A partial pass can still contain independently verified observations.
    public struct Pass: Sendable {
        public internal(set) var coverage: Coverage = .complete
        public internal(set) var contentsChanged = false
        public internal(set) var policyFiltered = false
        public internal(set) var skipped = [SkipReason: Int]()
    }
    public enum Activity: Sendable { case knownUse, unknown }

    struct Request: Equatable, Sendable {
        public let generation = UUID()
        let families: Set<Family>
        let plugins: PluginStore.State
        let exclusions: ReviewExclusions
        let knownUse: Set<Family>

        public init(families: Set<Family>, plugins: PluginStore.State, exclusions: ReviewExclusions,
                    knownUse: Set<Family>) {
            self.families = families
            self.plugins = plugins
            self.exclusions = exclusions
            self.knownUse = knownUse
        }

        fileprivate var enabledFamilies: Set<Family> {
            guard !plugins.readOnly, !exclusions.needsRepair,
                  let rules = exclusions.rules, rules.allSatisfy(\.valid),
                  !exclusions.locations.contains(.caches) else { return [] }
            let apps = Set(rules.filter { $0.kind == .app }.map { $0.value.lowercased() })
            var result = families
            let enabled = Set(plugins.items.filter { $0.source == .builtin && $0.enabled }.map(\.id))
            if apps.contains("codex") || !enabled.isSuperset(of: ["codex-cache", "codex-js"]) {
                result.remove(.codex)
            }
            if exclusions.locations.contains(.developer) || !apps.isDisjoint(with: ["thoroughly", "paper studio"]) {
                result.remove(.thoroughlyFixtures)
            }
            return result
        }
    }

    /// Totals describe measured regular files only. Directory allocation is unknown.
    public struct Group: Sendable {
        public let evidence: Evidence
        public let items: [Item]
        public let count: Int
        public let olderThanOneDay: Int
        public let unchangedMetadata: Int?
        public let changedMetadata: Int?
        public var unmatched: Int { count - (unchangedMetadata ?? 0) - (changedMetadata ?? 0) }
        public let logicalBytes, allocatedBytes: Int64?
        public let activity: Activity
    }

    /// Session-local display data. A name or a UUID can never authorize a filesystem action.
    public struct Item: Identifiable, Sendable, CustomReflectable {
        public let id = UUID()
        let root: Binding
        let chain: [PathSafety.Identity]?
        let branch: TemporaryArtifactWalk.Branch
        let binding: Binding
        public let allocatedBytes: Int64?
        public var name: String { String(binding.path.dropFirst(root.path.count + 1)) }
        public var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    public struct Report: Sendable, CustomReflectable {
        public let id = UUID()
        public var customMirror: Mirror { Mirror(self, children: [:]) }
        fileprivate let localToken: Data?
        fileprivate let exclusions: ReviewExclusions
        public let firstObserved: Date?
        public let firstGroups: [Group]
        public let observed: Date
        public let sharedObserved: Date
        public let usedVerifiedDefaults: Bool
        public let firstPass: Pass?
        public let latestPass, sharedPass: Pass
        public let comparison: Comparison
        public var userCoverage: Coverage { latestPass.coverage }
        public var sharedCoverage: Coverage { sharedPass.coverage }
        public let admitted: Set<Family>
        public let userGroups: [Group]
        /// Prefix alone never identifies an application in a shared namespace.
        public let sharedItems: [Item]?
        public var unattributedSharedDirectories: Int? { sharedItems?.count }
    }

    var userRoot: () -> String? = {
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let count = confstr(_CS_DARWIN_USER_TEMP_DIR, &bytes, bytes.count)
        guard count > 1, count <= bytes.count,
              let raw = String(bytes: bytes.prefix(count - 1).map { UInt8(bitPattern: $0) }, encoding: .utf8)
        else { return nil }
        return privatePath(raw)
    }
    var sharedRoot = "/private/tmp"
    var sharedOwner: uid_t = 0
    var now = { Date() }
    var clock = { ContinuousClock.now }
    var topLimit = 30_000
    var childLimit = 64
    var operationLimit = 50_000
    var watchLimit = 8_192
    var beforeProbe: (String, Int32) -> Void = { _, _ in }
    var afterOpen: (String) -> Void = { _ in }
    var beforeCommit: () -> Void = {}
    var beforePathDelivery: () -> Void = {}
    var localPolicy: () throws -> (PluginStore, MoveJournal, UserDefaults) = {
        guard let defaults = UserDefaults(suiteName: "com.prgrnnr.Thoroughly") else { throw Check.changed }
        return (.local, .local, defaults)
    }

    public init() {}

    static func privatePath(_ raw: String) -> String? {
        var path = raw.hasPrefix("/var/") ? "/private" + raw : raw
        if path.hasSuffix("/") { path.removeLast() }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 7, parts.prefix(4).elementsEqual(["", "private", "var", "folders"]),
              parts[6] == "T", parts[4...5].allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { return nil }
        return path
    }

    /// Read the Direct app's policy under both existing leases. No registry or journal is created.
    /// Deliver synchronously while the registry and exclusion locks still protect this result.
    public func inspectLocal(families: Set<Family>, knownUse: Set<Family>, compare: Bool = false,
                             publish: (Report) -> Void = { _ in },
                             isCurrent: @escaping () -> Bool) throws -> Report {
        try withLocalPolicy(families, knownUse, isCurrent) { request, unchanged, validate in
            let report = try withoutActuallyEscaping(unchanged) { stable in
                try observe(request, compare: compare, verifiedDefaults: request.plugins.token.isEmpty, local: true) {
                    isCurrent() && stable() ? request : nil
                }
            }
            try validate()
            publish(report)
            return report
        }
    }

    /// For an explicit local action only. Keep the leases and change watch through delivery.
    public func withVerifiedPath(_ item: Item, in report: Report,
                                 perform: @MainActor @Sendable (URL) -> Void) throws {
        guard !Thread.isMainThread, let token = report.localToken,
              report.sharedItems?.contains(where: { $0.id == item.id }) == true ||
              (report.firstGroups + report.userGroups).contains(where: { $0.items.contains { $0.id == item.id } })
        else { throw Check.changed }
        _ = try withLocalPolicy(report.admitted, [], { !Task.isCancelled }) { request, _, validate in
            guard request.plugins.token == token, request.exclusions == report.exclusions,
                  request.enabledFamilies == report.admitted else { throw Check.changed }
            let walk = TemporaryArtifactWalk(self, report.admitted, request.exclusions.rules ?? [], Task.checkCancellation)
            try walk.withVerifiedBranch(item) { stable in
                try validate()
                let url = URL(fileURLWithPath: item.binding.path, isDirectory: item.allocatedBytes == nil)
                guard url.path.utf8.elementsEqual(item.binding.path.utf8) else { throw Check.changed }
                beforePathDelivery()
                // A queued action can outlive the checked policy even while cooperative writers
                // are locked out. Borrow the leases synchronously for one final check.
                try withUnsafeCurrentTask { worker in
                    try Self.onMain {
                        try validate()
                        guard worker?.isCancelled != true else { throw CancellationError() }
                        try stable()
                        MainActor.assumeIsolated { perform(url) }
                    }
                }
            }
            return report
        }
    }

    private static func onMain(_ body: () throws -> Void) throws {
        try DispatchQueue.main.sync(execute: body)
    }

    private func withLocalPolicy(_ families: Set<Family>, _ knownUse: Set<Family>, _ isCurrent: () -> Bool,
                                 _ body: (Request, () -> Bool, () throws -> Void) throws -> Report) throws -> Report {
        try Task.checkCancellation()
        guard getuid() != 0, geteuid() == getuid(), getgid() == getegid() else { throw Check.unsafe }
        guard isCurrent() else { throw CancellationError() }
        let (store, journal, defaults) = try localPolicy()
        // Watch both directories before checking for absent records. A transient write
        // can disappear before the final read, even if the directory still resolves.
        let policyWatch = try GuidanceWatch(limit: 2)
        return try store.withTemporaryArtifactPolicy(watch: policyWatch) { state, unchanged, verify in
            try journal.withInspectionLock(watch: policyWatch) { lease in
                guard defaults.synchronize() else { throw Check.changed }
                let policy = ReviewExclusions(defaults)
                try policy.requireCurrent(in: defaults)
                try policyWatch.requireStable()
                let request = Request(families: families, plugins: state, exclusions: policy, knownUse: knownUse)
                return try withoutActuallyEscaping(body) { run in
                    try run(request, { unchanged() && ReviewExclusions(defaults) == policy }) {
                        try verify()
                        try lease.requireIdle()
                        try policy.requireCurrent(in: defaults)
                        guard isCurrent(), unchanged() else { throw CancellationError() }
                        try Task.checkCancellation()
                        try policyWatch.requireStable()
                    }
                }
            }
        }
    }

    /// Supply a cheap in-memory snapshot. Return nil when superseded or closed.
    /// Comparison is confined to this call and never implies inactivity.
    func inspect(_ request: Request, compare: Bool = false,
                        current: @escaping () -> Request?) throws -> Report {
        try observe(request, compare: compare, verifiedDefaults: false, current: current)
    }

    private func observe(_ request: Request, compare: Bool, verifiedDefaults: Bool, local: Bool = false,
                         current: @escaping () -> Request?) throws -> Report {
        func check() throws {
            try Task.checkCancellation()
            guard current() == request else { throw CancellationError() }
            try Task.checkCancellation()
        }
        try check()
        guard getuid() != 0, geteuid() == getuid(), getgid() == getegid() else { throw Check.unsafe }
        let admitted = verifiedDefaults || !request.plugins.token.isEmpty ? request.enabledFamilies : []
        let walk = TemporaryArtifactWalk(self, admitted, request.exclusions.rules ?? [], check)
        let previous = compare ? try walk.observe() : nil
        let result = try walk.observe()
        let comparison: Comparison
        if let previous {
            if let first = previous.root, let latest = result.root {
                comparison = first == latest ? .available : .differentRoot
            } else { comparison = .unavailable }
        } else { comparison = .notRequested }
        let first = try previous.map { try groups($0, knownUse: request.knownUse) } ?? []
        let latest = try groups(result, knownUse: request.knownUse, previous: comparison == .available ? previous : nil)
        let sharedObserved = now()
        let shared = try walk.shared()
        try check()
        return Report(localToken: local ? request.plugins.token : nil, exclusions: request.exclusions,
                      firstObserved: previous?.time, firstGroups: first, observed: result.time,
                      sharedObserved: sharedObserved, usedVerifiedDefaults: verifiedDefaults,
                      firstPass: previous?.pass, latestPass: result.pass, sharedPass: shared.0, comparison: comparison,
                      admitted: admitted, userGroups: latest, sharedItems: shared.1?.sorted { $0.name < $1.name })
    }

    private func groups(_ result: TemporaryArtifactWalk.Observation, knownUse: Set<Family>,
                        previous: TemporaryArtifactWalk.Observation? = nil) throws -> [Group] {
        try Evidence.allCases.compactMap { kind -> Group? in
            try Task.checkCancellation()
            let matches = result.items.values.filter { $0.kind == kind }
            guard !matches.isEmpty else { return nil }
            func total(_ key: KeyPath<Sample, Int64>) throws -> Int64? {
                guard kind == .codexFilePattern || kind == .matchingSample else { return nil }
                return try matches.reduce(Int64(0)) {
                    let (sum, overflow) = $0.addingReportingOverflow($1[keyPath: key])
                    guard !overflow else { throw Check.unsafe }
                    return sum
                }
            }
            var same = 0, changed = 0
            if let previous {
                for item in matches {
                    try Task.checkCancellation()
                    guard let old = previous.items[item.id], old.kind == kind, old.binding == item.binding else { continue }
                    if old == item { same += 1 } else { changed += 1 }
                }
            }
            let rows = matches.compactMap { result.rows[$0.id] }.sorted { $0.binding.path < $1.binding.path }
            guard rows.count == matches.count else { throw Check.changed }
            return Group(evidence: kind, items: rows, count: matches.count,
                         olderThanOneDay: matches.filter { result.time.timeIntervalSince($0.newest) > 86400 }.count,
                         unchangedMetadata: previous == nil ? nil : same,
                         changedMetadata: previous == nil ? nil : changed, logicalBytes: try total(\.logical),
                         allocatedBytes: try total(\.allocated),
                         activity: knownUse.contains(kind.family) ? .knownUse : .unknown)
        }
    }

    /// Identity is confined to the transient report.
    struct Binding: Equatable, Sendable {
        let id: Leaf.ID
        let birth: (seconds: Int, nanos: Int)
        let path: String

        init(_ path: String, _ info: stat) throws {
            guard info.st_birthtimespec.tv_sec > 0 else { throw Check.unsafe }
            self.path = path
            id = .init(volume: info.st_dev, file: info.st_ino)
            birth = (info.st_birthtimespec.tv_sec, info.st_birthtimespec.tv_nsec)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.birth == rhs.birth && lhs.path.utf8.elementsEqual(rhs.path.utf8)
        }
    }

    struct Sample: Equatable {
        let kind: Evidence
        let binding: Binding
        var id: Leaf.ID { binding.id }
        let identity: PathSafety.Identity
        let newest: Date
        let logical, allocated: Int64

        init(_ kind: Evidence, _ path: String, _ info: stat) throws {
            self.kind = kind
            binding = try Binding(path, info)
            identity = .init(info, target: true)
            let times = [info.st_birthtimespec, info.st_ctimespec, info.st_mtimespec]
            let (size, overflow) = info.st_blocks.multipliedReportingOverflow(by: 512)
            guard !overflow, size >= 0, info.st_size >= 0, times.allSatisfy({ $0.tv_sec > 0 }),
                  let latest = times.map({ Double($0.tv_sec) + Double($0.tv_nsec) / 1e9 }).max()
            else { throw Check.unsafe }
            newest = Date(timeIntervalSince1970: latest)
            logical = info.st_size
            allocated = size
        }
    }
}
