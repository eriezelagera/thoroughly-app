import CatalogAnchor
import Foundation

/// Preferences can subtract these locations from review, never add a target.
public struct ScanLocation: RawRepresentable, CaseIterable, Hashable, Sendable {
    public let rawValue: String
    private init(_ value: String) { rawValue = value }
    public static let caches = Self("Library/Caches")
    public static let developer = Self("Library/Developer")
    public static var allCases: [Self] {
        let keys = String(cString: persistedExclusionLocations()).split(separator: ",")
        return [caches, developer] + keys.map { Self(String($0)) }
    }
    public init?(rawValue: String) {
        guard let match = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = match
    }
}

public struct ScanRequest: Sendable {
    public let generation = UUID()
    public enum Mode: Sendable { case caches, leftovers, combined }
    public let mode: Mode
    public let dropped: URL?
    let confirmedInventory: Bool
    let inspection: InspectionTarget?
    let timestamp: Date
    var pluginToken: Data?
    fileprivate(set) var inspectionID = UUID()
    // Preserve the complete scan's conflict decision across filter projections.
    fileprivate(set) var inspectionUnits = Set<String>()
    fileprivate var packageActivity = [String: PackageScanEvidence.Usage]()
    let excludedLocations: Set<ScanLocation>

    public init(mode: Mode = .caches, dropped: URL? = nil, now: Date = Date(),
                inspection: InspectionTarget? = nil, confirmedInventory: Bool = false,
                excludedLocations: Set<ScanLocation> = []) {
        self.excludedLocations = excludedLocations
        self.confirmedInventory = confirmedInventory
        self.inspection = inspection
        self.mode = mode
        self.dropped = dropped
        timestamp = now
    }
}

enum Coverage: Equatable, Sendable {
    case complete, partial(Set<Gap>), cancelled, failed(Gap)
}

/// Historical scan facts only. The manager has not confirmed this folder or its size.
/// Allocation describes the scanned subtree, never a reclaimable amount.
public struct PackageScanEvidence: Sendable {
    public enum Usage: Sendable { case unavailable, inUse, noUseObserved }
    public let manager: PackageManager
    public let scannedFolder: URL
    public let allocatedBytes: Int64
    public let fileCount: Int
    public let generation: UUID
    public let scannedAt: Date
    public let activity: Usage
    public var isPartial: Bool { activity == .unavailable }
    public var managerVerified: Bool { false }
}

public actor ScanCoordinator {
    public nonisolated let inspections = PackageInspection()
    private var worker: Task<ScanSnapshot, Never>?
    private var latest = UUID()
    private var evidenceRevision: UUID?
    public init() {}

    /// Get Info reads the existing registry without creating or repairing it.
    public func packageEvidence(for manager: PackageManager, in selection: SelectionState,
                                exclusions: ReviewExclusions, store: PluginStore) -> PackageScanEvidence? {
        guard !Task.isCancelled else { return nil }
        return try? store.withInspectionPolicy { policy, recheck in
            let result = packageEvidence(for: manager, in: selection, exclusions: exclusions, plugins: policy)
            try recheck()
            return result
        }
    }

    /// Supply the current policies and projection. Discard the result when review changes.
    public func packageEvidence(for manager: PackageManager, in selection: SelectionState,
                                exclusions: ReviewExclusions, plugins: PluginStore.State) -> PackageScanEvidence? {
        let snapshot = selection.snapshot
        let request = snapshot.request
        guard let evidenceRevision, request.inspectionID == latest,
              snapshot.coverage == .complete || snapshot.coverage == .partial([.activity]),
              selection.projectedExclusions == exclusions, exclusions.rules?.allSatisfy(\.valid) == true,
              !plugins.readOnly, request.pluginToken == plugins.token,
              let row = selection.visible.first(where: { $0.packageLayout == manager }),
              selection.matchesUnit(row), row.isFolder, !row.isExcluded, row.inspectionTarget == nil,
              row.pluginToken == plugins.token, let usage = request.packageActivity[row.id],
              !Task.isCancelled, inspections.isCurrentReview(evidenceRevision) else { return nil }
        return PackageScanEvidence(manager: manager, scannedFolder: row.rule.url, allocatedBytes: row.bytes,
                                   fileCount: row.files, generation: request.generation,
                                   scannedAt: request.timestamp, activity: usage)
    }

    func scan(_ request: ScanRequest, operation: @escaping @Sendable (ScanRequest) async -> ScanSnapshot) async -> ScanSnapshot {
        let revision = inspections.beginScan()
        let mayInspect = revision != nil
        evidenceRevision = revision
        worker?.cancel()
        let token = UUID()
        latest = token
        var invocation = request
        invocation.inspectionID = token
        let task = Task.detached(priority: .userInitiated) { [invocation] in await operation(invocation) }
        worker = task
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        guard latest == token, !Task.isCancelled, !task.isCancelled,
              request.generation == result.request.generation else { return ScanSnapshot(request, .cancelled) }
        worker = nil
        if mayInspect, result.canSelectAll, result.request.inspectionID == token { inspections.accept(token) }
        return result
    }
}

/// Immutable, bounded index. Views slice the same facts without a second filesystem walk.
public struct ScanSnapshot: Sendable {
    public let request: ScanRequest
    public let entries: [Entry]
    let coverage: Coverage
    let revision = EligibilityPolicy.revision
    let findings: [Finding]

    init(_ request: ScanRequest, _ coverage: Coverage, entries: [Entry] = [], findings: [Finding] = []) {
        self.request = request
        self.entries = entries
        self.coverage = coverage
        self.findings = findings
    }

    public var cancelled: Bool { coverage == .cancelled }
    var canSelectAll: Bool { coverage == .complete }
    public var warning: String? {
        switch coverage {
        case .complete: nil
        case .cancelled: String(localized: "Scan cancelled")
        case .partial(let gaps): String(localized: "Partial scan") + " · " + gaps.map(\.rawValue).sorted().joined(separator: ", ")
        case .failed(let gap): String(localized: "Scan unavailable") + " · " + gap.rawValue
        }
    }

    func page(offset: Int, limit: Int) -> ArraySlice<Finding> {
        findings.dropFirst(max(0, offset)).prefix(min(100, max(0, limit)))
    }

    static func build(rules: [Rule], activity: Activity?, discovery: Discovery = Discovery(),
                      constraints: [Rule] = [], request: ScanRequest = ScanRequest(),
                      home: URL = FileManager.default.homeDirectoryForCurrentUser,
                      packageRules: [Rule] = []) -> Self {
        var rows = [Entry]()
        var reviewedRequest = request
        reviewedRequest.inspectionUnits.removeAll()
        reviewedRequest.packageActivity.removeAll()
        var incompleteInventory = false
        var index = [Leaf.ID: Int]()
        var facts = [Finding]()
        var seen = Set<String>()
        let boundaries = request.inspection?.scope?.boundaries ?? EligibilityPolicy.Boundaries(rules + constraints)
        // Keep the full conflict index. A grant reuses the original exclusions
        // without probing any other location during its single-folder rescan.
        let excluded: Set<String>
        if let scope = request.inspection?.scope {
            guard scope.excludedLocations == request.excludedLocations else { return Self(request, .failed(.denied)) }
            excluded = scope.excludedPaths
        } else {
            excluded = Set(request.excludedLocations.flatMap { location in
                let root = home.appending(path: location.rawValue, directoryHint: .isDirectory)
                return [root.path.lowercased(), root.resolvingSymlinksInPath().path.lowercased()]
            })
        }
        if let gap = boundaries.unresolved { discovery.record(gap) }
        if activity == nil { discovery.record(.activity) }
        // A depth limit locks that tree. Other roots can still use the remaining visits
        // unless discovery itself ran out of budget before inspection began.
        let continueAfterDepthLimit = request.mode == .combined && !discovery.gaps.contains(.budget)
        for rule in rules.sorted(by: { $0.id.utf8.lexicographicallyPrecedes($1.id.utf8) }) {
            if Task.isCancelled { return Self(request, .cancelled) }
            if discovery.gaps.contains(.budget) && (!continueAfterDepthLimit || discovery.exhausted) { break }
            if !excluded.isEmpty {
                func overlaps(_ path: String) -> Bool {
                    let key = path.lowercased()
                    return excluded.contains { key == $0 || key.hasPrefix($0 + "/") || $0.hasPrefix(key + "/") }
                }
                if overlaps(rule.id) || overlaps(rule.url.resolvingSymlinksInPath().path) { continue }
            }
            // Keep all constraints in Boundaries, but inspect only matching units.
            if request.inspection?.scope == nil, let drop = request.dropped, !rule.matches(drop: drop) { continue }
            if let target = request.inspection {
                guard target.url.path.utf8.elementsEqual(rule.id.utf8) else { continue }
                guard target.readable else { return Self(request, .failed(.denied)) }
            }
            guard seen.insert(rule.id).inserted else { continue }
            let conflict = boundaries.hasKnownConflict(rule)
            if let gap = discovery.unavailableReason(rule.url) ?? boundaries.unresolved {
                let reason = EligibilityPolicy.decide(rule, restricted: gap == .unsafe, activity: activity,
                                                      denied: gap == .denied, cooldown: gap == .denied ? nil : gap.rawValue,
                                                      conflict: conflict)
                var unavailable = Entry(rule: rule, bytes: 0, files: 0, modified: nil,
                                        block: reason.reason, fingerprint: Data(), chain: [])
                unavailable.pluginToken = request.pluginToken
                unavailable.accessState = AccessDecision.reasons(protected: conflict || gap == .unsafe,
                    active: activity?.reason(rule) != nil, denied: gap == .denied).first
                rows.append(unavailable)
                continue
            }
            var info = stat()
            if lstat(rule.id, &info) != 0 && errno == ENOENT { continue }
            // A readable parent can still contain an incompletely resolved location.
            // Keep the row and every captured leaf locked without inventing a policy conflict.
            let incomplete = !conflict && !boundaries.permits(rule)
            // An existing activity gap can mask the fallback inventory gap below.
            if incomplete { incompleteInventory = true }
            if incomplete && discovery.gaps.isEmpty { discovery.record(.inventory) }
            do {
                var leaves = [Leaf]()
                let row = try Review.inspect(rule, activity: activity, now: request.timestamp,
                                             budget: discovery, conflict: conflict, incomplete: incomplete) { leaves.append($0) }
                guard row.files > 0 else { continue }
                let matches = boundaries.matches(rule.id)
                var bytes: Int64 = 0
                for leaf in leaves {
                    if Task.isCancelled { return Self(request, .cancelled) }
                    if let i = index[leaf.id] {
                        facts[i].matches.formUnion(matches)
                    } else {
                        bytes += leaf.allocated
                        index[leaf.id] = facts.count
                        facts.append(Finding(leaf: leaf, app: rule.app, category: rule.category, impact: rule.note,
                                             status: row.status, matches: matches))
                    }
                }
                let vetoes = matches.filter { $0 != rule && $0.reviewOnly }.map(\.note).sorted()
                let reasons = [row.block].compactMap { $0 } + vetoes
                var unit = Entry(rule: rule, bytes: bytes, files: row.files, modified: row.modified,
                                 block: reasons.isEmpty ? nil : reasons.joined(separator: " · "),
                                 fingerprint: row.fingerprint, chain: row.chain)
                unit.accessState = row.accessState
                unit.subdirectories = row.subdirectories
                unit.pluginToken = request.pluginToken
                if rule.packageManager != nil, !conflict, !incomplete,
                   let activity, activity.reason(rule) == nil {
                    reviewedRequest.inspectionUnits.insert(rule.id)
                }
                if let manager = rule.packageManager, !conflict, !incomplete,
                   row.files == leaves.count, bytes == row.bytes, bytes >= 0,
                   packageRules.contains(where: {
                       $0.packageManager == manager && $0 == rule && $0.id.utf8.elementsEqual(rule.id.utf8)
                   }) {
                    reviewedRequest.packageActivity[rule.id] = activity.map {
                        let running = !$0.processes.isDisjoint(with: manager.additionalProcesses)
                        return running || $0.reason(rule) != nil ? .inUse : .noUseObserved
                    } ?? .unavailable
                    unit.guidanceExclusions = request.excludedLocations
                    unit.permitsGuidance = !row.unsafeForGuidance && reviewedRequest.packageActivity[rule.id] == .noUseObserved
                }
                rows.append(unit)
            } catch {
                let gap = error as? Gap ?? .unsafe
                discovery.record(gap)
                let status = EligibilityPolicy.decide(rule, restricted: gap == .unsafe, activity: activity,
                                                      denied: gap == .denied, cooldown: gap == .denied ? nil : gap.rawValue,
                                                      conflict: conflict, incomplete: incomplete)
                var unavailable = Entry(rule: rule, bytes: 0, files: 0, modified: nil,
                                        block: status.reason, fingerprint: Data(), chain: [])
                unavailable.pluginToken = request.pluginToken
                unavailable.accessState = AccessDecision.reasons(protected: conflict || gap == .unsafe,
                    active: activity?.reason(rule) != nil, denied: gap == .denied).first
                if unavailable.accessState == .needed, !incomplete, !rule.reviewOnly, activity != nil,
                   rule.unit == .wholeFolder, rule.buildRoot == nil, rule.finding == nil,
                   !rule.id.hasPrefix("/private/tmp/") {
                    let scope = InspectionTarget.Scope(rule: rule, boundaries: boundaries,
                                                       dropped: request.dropped, mode: request.mode,
                                                       pluginToken: request.pluginToken,
                                                       excludedLocations: request.excludedLocations, excludedPaths: excluded)
                    unavailable.inspectionTarget = InspectionTarget(rule.url, scope: scope)
                }
                rows.append(unavailable)
            }
        }
        if Task.isCancelled { return Self(request, .cancelled) }
        let gaps = discovery.gaps
        if incompleteInventory { reviewedRequest.packageActivity.removeAll() }
        // Later discovery failures invalidate guidance even for earlier, complete rows.
        if incompleteInventory || !gaps.isEmpty {
            for index in rows.indices { rows[index].permitsGuidance = false }
        }
        return Self(reviewedRequest, gaps.isEmpty ? .complete : .partial(gaps),
                    entries: rows.sorted { $0.bytes > $1.bytes }, findings: facts)
    }
}
