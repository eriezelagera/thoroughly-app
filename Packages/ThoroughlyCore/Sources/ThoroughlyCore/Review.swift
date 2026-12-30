import Foundation
import Darwin

public struct Entry: Identifiable, Sendable {
    public var id: String { rule.id }
    public let rule: Rule
    public let bytes: Int64
    public let files: Int
    public let modified: Date?
    public internal(set) var block: String?
    public internal(set) var isExcluded = false
    /// Display evidence from this projection only. Never used for authorization or Explain.
    public internal(set) var matchesChromiumLayout = false
    public internal(set) var packageLayout: PackageManager?
    public internal(set) var tombstoneCount = 0
    var subdirectories = [String]()
    public internal(set) var accessState: AccessDecision? = nil
    public internal(set) var inspectionTarget: InspectionTarget? = nil
    static let guidanceWatchLimit = 8_192
    // Reserve descriptors for conflict boundaries, the open directory chain
    // and other app work. The worker also checks actual capacity at commit.
    public var exceedsGuidanceLimit: Bool {
        let available = min(Self.guidanceWatchLimit - 1_024, max(0, sysconf(_SC_OPEN_MAX) - 128))
        return files + subdirectories.count + 1 > available
    }
    var permitsGuidance = false
    var guidanceExclusions = Set<ScanLocation>()
    var unsafeForGuidance = false
    var pluginToken: Data?
    // Set only for eligible rows after the full snapshot passes exclusion projection.
    var admittedBy: ReviewExclusions?
    let fingerprint: Data
    let chain: [PathSafety.Identity]
    var status: Eligibility {
        guard let block else { return .eligible(rule.unit) }
        return block.hasPrefix("Protected") ? .protected(block) : .reviewOnly(block)
    }
}

enum Check: String, LocalizedError, Codable {
    case activity, unsafe, changed, running, open, cancelled, journal, staging
    var errorDescription: String? {
        switch self {
        case .activity: String(localized: "Could not verify active processes. Cleanup disabled.")
        case .unsafe: String(localized: "Contains links, protected files or unreadable data.")
        case .changed: String(localized: "Contents or eligibility changed. Scan again before continuing.")
        case .running: String(localized: "Running process detected. Quit the app and scan again.")
        case .open: String(localized: "Open files detected. Close the app and scan again.")
        case .cancelled: String(localized: "Stopped before moving this folder.")
        case .staging: Review.stagingHelp
        case .journal: String(localized: "Could not verify the cleanup receipt. Close other copies of Thoroughly and try again.")
        }
    }
}

public enum Review {
    public static let stagingHelp = String(localized: "Receipt updates are paused. Quit Thoroughly. In Finder, open ~/.thoroughly and set receipt-v1.writing aside without deleting it. Leave receipt-v1 in place, then reopen Thoroughly.")

    public static func recoveryMessage(_ error: Error) -> String {
        if let issue = error as? PluginIssue { return issue.localizedDescription }
        if error as? Check == .staging { return stagingHelp }
        return String(localized: "Could not read or update the private receipt. Check available space and close other copies of Thoroughly. No moves will be retried.")
    }

    public static func scan(_ request: ScanRequest, using coordinator: ScanCoordinator) async -> ScanSnapshot {
        await coordinator.scan(request) { request in
            guard getuid() == geteuid(), getuid() != 0 else { return ScanSnapshot(request, .failed(.unsafe)) }
            let store = PluginStore.local
            let state = await store.load()
            guard !state.readOnly, request.inspection == nil || request.inspection?.scope?.pluginToken == state.token
            else { return ScanSnapshot(request, .failed(.registry)) }
            var pinned = request
            pinned.pluginToken = state.token
            let snapshot = inventory(pinned, activity: try? Activity.current()) { discovery in
                let base = RuleResolver.resolve(mode: request.mode, discovery: discovery)
                do {
                    return try state.applying(to: base, request: pinned, home: store.home, discovery: discovery)
                } catch {
                    discovery.record(.registry)
                    return RuleResolver(visible: [], constraints: [])
                }
            }
            guard await store.load() == state else { return ScanSnapshot(request, .failed(.registry)) }
            return snapshot
        }
    }

    static func inventory(_ request: ScanRequest, activity: @autoclosure () -> Activity?,
                          resolve: (Discovery) -> RuleResolver) -> ScanSnapshot {
        if Task.isCancelled { return ScanSnapshot(request, .cancelled) }
        if let target = request.inspection {
            guard let scope = target.scope, scope.mode == request.mode,
                  scope.dropped == request.dropped, target.readable,
                  scope.boundaries.permits(scope.rule) else { return ScanSnapshot(request, .failed(.denied)) }
            // Never rediscover the catalog or re-open the dropped app on a folder grant.
            // Dispatch still resolves all policy and activity evidence afresh.
            return ScanSnapshot.build(rules: [scope.rule], activity: activity(), request: request)
        }
        // A drop by itself never authorizes app, cache or leftover discovery.
        guard request.dropped == nil || request.confirmedInventory else {
            return ScanSnapshot(request, .failed(.denied))
        }
        let discovery = Discovery()
        let set = resolve(discovery)
        if Task.isCancelled { return ScanSnapshot(request, .cancelled) }
        if discovery.gaps.contains(.catalog) { return ScanSnapshot(request, .failed(.catalog)) }
        return ScanSnapshot.build(rules: set.visible, activity: activity(), discovery: discovery,
                                  constraints: set.constraints, request: request, packageRules: set.packageRules)
    }

    /// Apply the same inventory and protected-data policy at scan and at dispatch.
    static func inspect(_ rule: Rule, activity: Activity?, now: Date = Date(),
                        budget: Discovery = Discovery(), conflict: Bool = false, incomplete: Bool = false,
                        capture: @escaping (Leaf) -> Void = { _ in }) throws -> Entry {
        guard budget.permits(rule.url) else { throw Gap.denied }
        let tree = try PathSafety(rule, budget: budget, capture: capture)
        var newest = tree.newest
        var cooldown: String?
        if rule.finding != nil && now.timeIntervalSince(newest) < Leftovers.minimumAge {
            cooldown = String(localized: "Changed in the last 30 days. Kept for now.")
        }
        if let build = rule.buildRoot {
            for path in [build, build.appendingPathComponent("Build"), build.appendingPathComponent("Logs")] {
                try PathSafety.withTarget(path) { fd, _ in
                    var st = stat()
                    guard fstat(fd, &st) == 0 else { throw Check.unsafe }
                    newest = max(newest, Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec)
                                             + Double(st.st_mtimespec.tv_nsec) / 1e9))
                }
            }
            if now.timeIntervalSince(newest) < 72 * 3600 {
                cooldown = String(localized: "Build cache updated within 72 hours.")
            }
        }
        let denied = !AccessDecision.canRemove(rule.url)
        let status = EligibilityPolicy.decide(rule, restricted: tree.restricted, activity: activity,
                                              denied: denied,
                                              cooldown: cooldown, conflict: conflict, incomplete: incomplete)
        var entry = Entry(rule: rule, bytes: tree.bytes, files: tree.files, modified: newest,
                          block: status.reason, fingerprint: tree.fingerprint, chain: tree.chain)
        entry.subdirectories = tree.subdirectories
        entry.unsafeForGuidance = tree.unsafeForGuidance
        entry.accessState = AccessDecision.reasons(protected: tree.restricted || conflict,
                                                   active: activity?.reason(rule) != nil,
                                                   denied: denied).first
        return entry
    }

    static func authorize(_ entry: Entry, activity: Activity) throws {
        guard entry.block == nil, entry.files > 0, !entry.rule.reviewOnly else { throw Check.unsafe }
        let fresh = try inspect(entry.rule, activity: activity)
        guard fresh.block == nil, fresh.fingerprint == entry.fingerprint, fresh.chain == entry.chain,
              fresh.bytes == entry.bytes, fresh.files == entry.files else { throw Check.changed }
    }

    /// Serialize preference edits against a batch in another running copy. Never alter its receipt.
    public static func withExclusionChange(_ update: () throws -> Void) throws {
        try MoveJournal.local.withLock { store in
            guard try store.read() == nil else { throw Check.journal }
            try update()
        }
    }

    public static func moveToTrash(_ rows: [Entry], exclusions: ReviewExclusions) throws -> Receipt {
        let store = PluginStore.local
        return try store.withPolicy { state, underPolicy in
            do {
                for row in rows { try state.require(row.pluginToken) }
            } catch { throw PluginIssue("Cleaning Plugins", Gap.registry.rawValue) }
            return try withoutActuallyEscaping(underPolicy) { dispatch in
                try TrashCoordinator(journal: .local, rules: { rule in
                    let discovery = Discovery()
                    let base = RuleResolver.resolve(mode: rule.finding == nil ? .caches : .leftovers, discovery: discovery)
                    guard let set = try? state.applying(to: base, request: ScanRequest(), home: store.home,
                                                       discovery: discovery, dispatch: true),
                          set.visible.contains(rule), !discovery.gaps.contains(.budget) else { return [] }
                    return set.visible + set.constraints
                }, activity: Activity.current, beforeFinalCheck: { try exclusions.requireCurrent(in: .standard) },
                   withCurrentPolicy: dispatch, move: trash).run(rows, exclusions: exclusions)
            }
        }
    }

    public static func recover() throws -> Receipt? { try MoveJournal.local.load() }

    public static func dismiss(_ receipt: Receipt) throws { try MoveJournal.local.dismiss(receipt.id) }

    /// FileManager performs a URL-based move. There is no atomic compare-and-trash API here.
    static func trash(_ url: URL) throws -> URL? {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return result as URL?
    }
}
