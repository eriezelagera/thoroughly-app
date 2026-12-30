import Foundation
import os

/// Owned by one scan coordinator. No scan, plugin or manual guide requests execution.
public final class PackageInspection: Sendable {
    public enum Observation: Equatable, Sendable { case defaultLocationMatches, estimatedBytes(Int64) }
    public enum Failure: Error, Equatable { case unavailable, cancelled, timeout, launch, nonzero, interrupted, invalidOutput }
    public struct Action: Sendable, Equatable, CaseIterable {
        public let manager: PackageManager
        public let role: ManagerStrategy.Role

        public static var allCases: [Action] {
            guard let catalog = try? BuiltinCatalog.reviewed(BuiltinCatalog.resource()) else { return [] }
            return catalog.rules.compactMap(\.manager).flatMap { manager in
                (manager.inspection?.actions ?? []).compactMap { name -> Action? in
                    guard let role = ManagerStrategy.Role(rawValue: name), role != .cleanup else { return nil }
                    return Action(manager: manager, role: role)
                }
            }
        }

        func arguments() throws -> [String] { try ManagerStrategy(manager).inspection(role) }

        func parse(_ data: Data, cache: URL) throws -> Observation {
            if role == .locate {
                guard data.elementsEqual((cache.path + "\n").utf8) else { throw Failure.invalidOutput }
                return .defaultLocationMatches
            }
            guard (2...20).contains(data.count), data.last == 10,
                  data.dropLast().allSatisfy({ (48...57).contains($0) }),
                  let value = Int64(String(decoding: data.dropLast(), as: UTF8.self)),
                  data.elementsEqual((String(value) + "\n").utf8) else { throw Failure.invalidOutput }
            return .estimatedBytes(value)
        }
    }

    public struct Confirmation: Sendable {
        public let action: Action
        public let generation: UUID
        public let cache: URL
        /// Show the installed origin and the actual, private launch path separately.
        public var installation: URL { tool.executable }
        public var executable: URL { copy?.executable ?? installation }
        fileprivate let copy: InspectionCopy?
        public var version: String { tool.version }
        public let arguments: [String]
        fileprivate let tool: InspectionTool
        fileprivate let row: Entry
        fileprivate let exclusions: ReviewExclusions
        fileprivate let revision: UUID
        fileprivate let invocation: UUID
    }

    struct Host: Sendable {
        let store: PluginStore
        let journalDirectory: URL
        let direct: @Sendable () -> Bool
        let preferences: @Sendable (ReviewExclusions) throws -> Void
        let resolve: @Sendable (PackageManager, URL, InspectionTool?) throws -> InspectionTool
        let spawn: InspectionProcess.Spawn
        var timeout: DispatchTimeInterval = .seconds(15)
    }

    private struct State {
        var invocation: UUID?
        var revision = UUID()
        var pending = false
        var worker: UUID?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let host: Host

    convenience init() {
        self.init(host: Host(store: .local, journalDirectory: MoveJournal.local.directory, direct: {
            Bundle.main.bundleIdentifier == "com.prgrnnr.Thoroughly" && Bundle.main.bundleURL.pathExtension == "app"
        }, preferences: { try $0.requireCurrent(in: .standard) }, resolve: InspectionTool.resolve,
           spawn: { process, finish in
            process.terminationHandler = { finish($0.terminationReason == .exit ? $0.terminationStatus : nil) }
            try process.run()
        }))
    }

    init(host: Host) { self.host = host }

    /// Return the new review revision only when no prior worker is still running.
    func beginScan() -> UUID? {
        state.withLock {
            $0.invocation = nil
            $0.revision = UUID()
            $0.pending = false
            return $0.worker == nil ? $0.revision : nil
        }
    }

    func isCurrentReview(_ revision: UUID) -> Bool { state.withLock { $0.revision == revision } }

    func accept(_ invocation: UUID) { state.withLock { $0.invocation = invocation } }

    /// The review owner must revoke before any change to visibility, scope,
    /// selection or presentation, including dismissal within the same scan.
    public func invalidateReview() {
        state.withLock {
            $0.pending = false
            $0.revision = UUID()
        }
    }

    private func requireHost() throws {
        guard host.direct(), getuid() != 0, getuid() == geteuid(), getgid() == getegid()
        else { throw Failure.unavailable }
    }

    private func target(_ action: Action, _ selection: SelectionState, _ exclusions: ReviewExclusions,
                        _ policy: PluginStore.State) throws -> Entry {
        let request = selection.snapshot.request
        try policy.require(request.pluginToken)
        let id = action.manager.ruleID
        let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
        guard selection.complete, selection.selected.isEmpty, selection.plan == nil,
              request.mode != .leftovers, request.inspection == nil, request.dropped == nil,
              policy.items.contains(where: { $0.id == id && $0.enabled && $0.source == .builtin }),
              let declaration = catalog.rules.first(where: { $0.id == id }),
              declaration.manager == action.manager else { throw Check.changed }
        let rule = declaration.resolve(home: host.store.home, version: catalog.version)
        guard request.inspectionUnits.contains(rule.id),
              let row = selection.visible.first(where: { $0.rule == rule }),
              selection.matchesUnit(row), row.isFolder, !row.isExcluded, !row.selectable,
              row.pluginToken == policy.token, row.id.utf8.elementsEqual(rule.id.utf8),
              row.packageLayout == action.manager, row.inspectionTarget == nil,
              let projected = exclusions.project(selection.snapshot),
              projected.visible.contains(where: { $0.rule == rule && $0.packageLayout == action.manager })
        else { throw Check.changed }
        return row
    }

    /// Prepare only reads local evidence. The returned values are the disclosure
    /// for one explicit confirmation. No process is launched here.
    public func prepare(_ action: Action, in selection: SelectionState,
                        exclusions: ReviewExclusions) async throws -> Confirmation {
        let request = selection.snapshot.request
        let worker = UUID()
        let revision = try state.withLock {
            guard $0.invocation == request.inspectionID, $0.worker == nil else { throw Failure.unavailable }
            guard !Task.isCancelled else { throw Failure.cancelled }
            $0.pending = false
            $0.worker = worker
            $0.revision = UUID()
            return $0.revision
        }
        return try await bounded(worker, revision: revision, preparing: true) { [self] deadline in
            try requireHost()
            let home = host.store.home
            let tool = try host.resolve(action.manager, home, nil)
            guard state.withLock({ $0.revision == revision }), DispatchTime.now() < deadline
            else { throw Failure.cancelled }
            let row = try host.store.withInspectionPolicy { policy, _ in
                try MoveJournal(directory: host.journalDirectory).withInspectionLock { _ in
                    try host.preferences(exclusions)
                    return try target(action, selection, exclusions, policy)
                }
            }
            return Confirmation(action: action, generation: request.generation,
                                cache: action.manager.reportedDirectory(for: row.rule.url),
                                copy: try InspectionCopy.prepare(tool),
                                arguments: try action.arguments(), tool: tool, row: row, exclusions: exclusions, revision: revision,
                                invocation: request.inspectionID)
        }
    }

    /// Consume once, including failed attempts. Caller cancellation and deadline
    /// never wait on a stalled launch or release the worker's filesystem locks.
    public func confirm(_ plan: Confirmation, in selection: SelectionState) async throws -> Observation {
        let worker = UUID()
        try state.withLock {
            guard $0.pending, $0.worker == nil, $0.revision == plan.revision else { throw Failure.unavailable }
            $0.pending = false
            guard !Task.isCancelled else { throw Failure.cancelled }
            guard selection.snapshot.request.inspectionID == plan.invocation,
                  selection.snapshot.request.generation == plan.generation else { throw Failure.unavailable }
            $0.worker = worker
        }
        return try await bounded(worker, revision: plan.revision, preparing: false) { [self] deadline in
            try execute(plan, selection, deadline)
        }
    }

    /// A preparation's timeout must never revoke a subsequent confirmation.
    private func bounded<Value: Sendable>(_ worker: UUID, revision: UUID, preparing: Bool,
                                          operation: @escaping @Sendable (DispatchTime) throws -> Value) async throws -> Value {
        let deadline = DispatchTime.now() + host.timeout
        let (stream, result) = AsyncStream<Result<Value, Failure>>.makeStream(bufferingPolicy: .bufferingOldest(1))
        defer { result.finish() }
        DispatchQueue.global().asyncAfter(deadline: deadline) { [weak self] in
            self?.abandon(worker)
            result.yield(.failure(.timeout))
        }
        return try await withTaskCancellationHandler {
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                let outcome: Result<Value, Failure>
                do {
                    guard state.withLock({ $0.revision == revision }), DispatchTime.now() < deadline
                    else { throw Failure.cancelled }
                    outcome = .success(try operation(deadline))
                }
                catch { outcome = .failure(error as? Failure ?? .unavailable) }
                state.withLock {
                    $0.worker = nil
                    let expired = DispatchTime.now() >= deadline
                    if expired || $0.revision != revision {
                        $0.invocation = nil
                        result.yield(.failure(expired ? .timeout : .cancelled))
                    } else {
                        if case .failure = outcome, !preparing { $0.invocation = nil }
                        result.yield(outcome)
                    }
                }
            }
            var iterator = stream.makeAsyncIterator()
            guard let value = await iterator.next(), !Task.isCancelled else { throw Failure.cancelled }
            let response = try value.get()
            try state.withLock {
                guard $0.revision == revision, !Task.isCancelled else { throw Failure.cancelled }
                if preparing { $0.pending = true }
            }
            return response
        } onCancel: { self.abandon(worker) }
    }

    private func abandon(_ id: UUID) {
        state.withLock {
            if $0.worker == id { $0.invocation = nil; $0.revision = UUID() }
        }
    }

    private func execute(_ plan: Confirmation, _ selection: SelectionState,
                         _ deadline: DispatchTime) throws -> Observation {
        var activityExpiry: ContinuousClock.Instant?
        // Commit each launch to the queue under the same lock as revocation.
        // Neither process startup nor the wait for completion holds this lock.
        func admit(_ launch: (@Sendable () -> Void)? = nil) throws {
            try requireHost()
            try state.withLock { [activityExpiry] review in
                if let activityExpiry, ContinuousClock.now >= activityExpiry { throw Check.activity }
                guard review.revision == plan.revision, review.invocation == plan.invocation,
                      DispatchTime.now() < deadline else { throw Failure.cancelled }
                if let launch { DispatchQueue.global(qos: .userInitiated).async(execute: launch) }
            }
        }
        try admit()
        return try host.store.withInspectionPolicy { policy, recheck in
            try MoveJournal(directory: host.journalDirectory).withInspectionLock { journal in
                try host.preferences(plan.exclusions)
                let row = try target(plan.action, selection, plan.exclusions, policy)
                guard row.chain == plan.row.chain, row.fingerprint == plan.row.fingerprint else { throw Check.changed }
                let process = InspectionProcess(spawn: host.spawn, lease: journal.fd, handoff: admit)
                func verify(atHandoff: Bool = false) throws {
                    try admit()
                    let tree = try PathSafety(row.rule)
                    guard tree.chain == row.chain, tree.fingerprint == row.fingerprint,
                          tree.files == row.files, tree.bytes == row.bytes else { throw Check.changed }
                    try recheck()
                    try journal.requireIdle()
                    try host.preferences(plan.exclusions)
                    let tool = try host.resolve(plan.action.manager, host.store.home, atHandoff ? plan.tool : nil)
                    guard tool == plan.tool, try plan.action.arguments() == plan.arguments else { throw Check.changed }
                    try PathSafety.withTarget(row.rule.url) { _, chain in
                        guard chain == row.chain else { throw Check.changed }
                    }
                }
                // A nested edit during a probe need not change the root stamp.
                // Repeat the walk and fail closed if probes plus recheck take over two seconds.
                try verify()
                func launch(_ validateCopy: () throws -> Void) throws -> Observation {
                    activityExpiry = ContinuousClock.now.advanced(by: .seconds(2))
                    let activity = try process.activity()
                    guard activity.reason(row.rule) == nil,
                          activity.processes.isDisjoint(with: plan.action.manager.additionalProcesses)
                    else { throw Check.activity }
                    try verify(atHandoff: true)
                    try validateCopy()
                    let result = try process.inspect(plan, home: host.store.home)
                    try validateCopy()
                    return result
                }
                let observation: Observation
                if let copy = plan.copy { observation = try copy.withFiles(launch) }
                else { observation = try launch({}) }
                activityExpiry = nil
                try verify()
                return observation
            }
        }
    }
}
