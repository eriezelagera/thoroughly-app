import Foundation

/// The policy transaction holds the registry through the move. The inner
/// decision admits exactly this target after the last local checks.
typealias DispatchUnderPolicy = (_ dispatch: (_ admitTarget: () throws -> Void) throws -> Void) throws -> Void

/// The only batch decision owner. Dependencies are internal to Core and disposable tests.
struct TrashCoordinator {
    let journal: MoveJournal
    let rules: (Rule) -> [Rule]
    let activity: () throws -> Activity
    var cancelled: () -> Bool = { Task.isCancelled }
    var beforeFinalCheck: () throws -> Void = {}
    var withCurrentPolicy: DispatchUnderPolicy = { try $0({}) }
    var permitsRemoval: (URL) -> Bool = AccessDecision.canRemove
    let move: (URL) throws -> URL?

    func run(_ rows: [Entry], exclusions: ReviewExclusions?) throws -> Receipt {
        try journal.exclusive { store in
            if let prior = try store.read() { return prior }
            guard !rows.isEmpty, Set(rows.map(\.id)).count == rows.count else { throw Check.unsafe }
            if let exclusions {
                guard !exclusions.needsRepair, rows.allSatisfy({ $0.admittedBy == exclusions }) else { throw Check.changed }
            }
            var receipt = Receipt(rows)
            try store.write(receipt)
            for (i, entry) in rows.enumerated() {
                if cancelled() { break }
                do {
                    receipt.items[i].state = .attempting
                    try store.write(receipt)
                    receipt.items[i] = dispatch(entry, store: store)
                    try store.write(receipt)
                } catch {
                    receipt.persistenceFailed = true
                    receipt.recover()
                    break
                }
            }
            return receipt
        }
    }

    private func freshActivity(for entry: Entry) throws -> Activity {
        guard EligibilityPolicy.permits(entry.rule, among: rules(entry.rule)), permitsRemoval(entry.rule.url)
        else { throw Check.changed }
        guard !cancelled() else { throw Check.cancelled }
        guard let snapshot = try? activity() else { throw Check.activity }
        if let reason = snapshot.reason(entry.rule) { throw reason }
        return snapshot
    }

    /// Only errors before entering the adapter prove that a folder was skipped.
    private func dispatch(_ entry: Entry, store: MoveJournal.Store) -> Outcome {
        var result = Outcome(id: entry.id)
        do {
            guard entry.block == nil, entry.files > 0, !entry.rule.reviewOnly else { throw Check.unsafe }
            let snapshot = try freshActivity(for: entry)
            try beforeFinalCheck()
            try Review.authorize(entry, activity: snapshot)
            // Traversal can take long enough for the owner or inventory to change.
            let finalActivity = try freshActivity(for: entry)
            // A nested write while probing may leave the target directory stamp unchanged.
            try Review.authorize(entry, activity: finalActivity)
            try withCurrentPolicy { admitTarget in
                try store.verifyAttempt()
                try PathSafety.withTarget(entry.rule.url, regular: entry.rule.unit == .independentFile) { _, chain in
                    guard chain == entry.chain, permitsRemoval(entry.rule.url) else { throw Check.changed }
                }
                guard !cancelled() else { throw Check.cancelled }
                // Linearization point. A later signed notice fences the next
                // target. Nothing may suspend or probe again before dispatch.
                try admitTarget()
                result.state = .uncertain
                if let destination = try? move(entry.rule.url), destination.isFileURL,
                   destination.path != entry.id {
                    result.destination = destination
                    result.state = .moved
                }
            }
        } catch {
            // Once an adapter has been entered, never report a known skip.
            if result.state == .pending {
                result.reason = error as? Check ?? .unsafe
                result.state = .skipped
            }
        }
        return result
    }
}
