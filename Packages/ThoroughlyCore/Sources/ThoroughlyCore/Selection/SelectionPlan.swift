import Foundation

/// Immutable confirmation payload. Only complete, exact units from this generation enter it.
public struct SelectionPlan: Sendable, Identifiable {
    public let id = UUID()
    public let generation: UUID
    public let entries: [Entry]

    public init?(_ snapshot: ScanSnapshot, selecting ids: Set<String>, aggregate: Bool = false) {
        guard !ids.isEmpty, !snapshot.cancelled, !aggregate || snapshot.canSelectAll else { return nil }
        let selected = snapshot.entries.filter { ids.contains($0.id) && $0.selectable }
        guard selected.count == ids.count, Set(selected.map { Data($0.id.utf8) }) == Set(ids.map { Data($0.utf8) })
        else { return nil }
        generation = snapshot.request.generation
        entries = selected.sorted { $0.id.utf8.lexicographicallyPrecedes($1.id.utf8) }
    }
}

extension ScanSnapshot {
    struct Totals: Equatable {
        let found, eligible, selected: Int64
    }

    func totals(selecting ids: Set<String>) -> Totals {
        let available = entries.filter { $0.block == nil }
        return Totals(found: findings.reduce(0) { $0 + $1.leaf.allocated },
                      eligible: available.reduce(0) { $0 + $1.bytes },
                      selected: available.filter { ids.contains($0.id) }.reduce(0) { $0 + $1.bytes })
    }

    enum Grouping { case app, type, location }

    func grouped(by grouping: Grouping) -> [String: [Finding]] {
        Dictionary(grouping: findings) { finding in
            switch grouping {
            case .app: finding.app
            case .type: finding.category
            case .location: finding.leaf.url.deletingLastPathComponent().path
            }
        }
    }
}
