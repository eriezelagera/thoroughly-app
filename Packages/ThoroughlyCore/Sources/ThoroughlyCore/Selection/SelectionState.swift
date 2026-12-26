import Foundation

public enum ReviewGrouping: String, CaseIterable, Sendable { case app, type, location }
public enum ReviewFilter: CaseIterable, Sendable { case all, available, protected, selected }
public enum SelectionMark: Sendable { case off, mixed, on }

public struct ReviewGroup: Identifiable, Sendable {
    public let id: String
    public let rows: [Entry]
    public var bytes: Int64 { rows.reduce(0) { $0 + $1.bytes } }
    public var locked: Int { rows.count { !$0.selectable } }

    public static func partition(_ entries: [Entry], by key: (Entry) -> String) -> [Self] {
        Dictionary(grouping: entries, by: key).map { Self(id: $0.key, rows: $0.value) }
            .sorted { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes }
    }
}

public extension Entry {
    var appName: String { rule.app }
    var independent: Bool { rule.unit == .independentFile }
    var selectable: Bool { block == nil && !rule.reviewOnly && files > 0 }
    var displayName: String { rule.unit == .wholeFolder ? rule.title : rule.url.lastPathComponent }
    var location: String { rule.url.deletingLastPathComponent().path }
    var category: String {
        switch rule.category {
        case "Apps", "Developer", "Xcode":
            switch rule.payload {
            case .compiler: String(localized: "Compiler cache")
            case .web: String(localized: "Web cache")
            case .contentAddressed: String(localized: "Package cache")
            case .cache: String(localized: "Cached resources")
            }
        default: rule.category
        }
    }
}

/// A captured child is display evidence only. There is no conversion from this type to Entry.
public struct InspectedFile: Identifiable, Sendable {
    public let url: URL
    public let bytes: Int64
    public var id: Data { Data(url.path.utf8) }
}

/// Replacing the state replaces its generation, selection and unconsumed plan together.
public struct SelectionState: Sendable {
    public let snapshot: ScanSnapshot
    public let foundBytes: Int64
    public let eligibleBytes: Int64
    public var grouping: ReviewGrouping = .app
    public var filter: ReviewFilter = .all
    public var query = ""
    public private(set) var selected = Set<String>()
    public private(set) var plan: SelectionPlan?
    private let contents: [String: [InspectedFile]]

    public init(_ snapshot: ScanSnapshot) {
        self.snapshot = snapshot
        // ScanSnapshot assigns each physical leaf's allocation to just one row.
        foundBytes = snapshot.entries.reduce(0) { $0 + $1.bytes }
        eligibleBytes = snapshot.entries.reduce(0) { $0 + ($1.selectable ? $1.bytes : 0) }
        var index = [String: [InspectedFile]]()
        for fact in snapshot.findings {
            for rule in fact.matches where rule.unit == .wholeFolder &&
                fact.leaf.url.path.utf8.starts(with: (rule.id + "/").utf8) {
                index[rule.id, default: []].append(InspectedFile(url: fact.leaf.url, bytes: fact.leaf.allocated))
            }
        }
        contents = index
    }

    public func children(of entry: Entry) -> [InspectedFile] { contents[entry.id] ?? [] }
    public var complete: Bool { snapshot.canSelectAll }
    public var chosen: [Entry] { snapshot.entries.filter { selected.contains($0.id) } }
    public var selectedBytes: Int64 { chosen.reduce(0) { $0 + $1.bytes } }
    public var fileCount: Int { chosen.reduce(0) { $0 + $1.files } }
    public var hiddenCount: Int { selected.subtracting(visible.filter(canChoose).map(\.id)).count }

    public func matchesUnit(_ row: Entry) -> Bool {
        query.isEmpty || [row.id, row.rule.title, row.category, row.appName].contains {
            $0.localizedCaseInsensitiveContains(query)
        }
    }

    // A matching child is evidence only. Group actions must never promote it to a folder.
    public func canChoose(_ row: Entry) -> Bool { row.selectable && matchesUnit(row) }

    public func visibleChildren(of row: Entry) -> [InspectedFile] {
        let files = children(of: row)
        return matchesUnit(row) ? files : files.filter { $0.url.path.localizedCaseInsensitiveContains(query) }
    }

    public var visible: [Entry] {
        snapshot.entries.filter { row in
            guard matchesUnit(row) || children(of: row).contains(where: {
                $0.url.path.localizedCaseInsensitiveContains(query)
            }) else { return false }
            switch filter {
            case .all: return true
            case .available: return row.selectable
            case .protected: return !row.selectable
            case .selected: return selected.contains(row.id)
            }
        }
    }

    public var groups: [ReviewGroup] {
        ReviewGroup.partition(visible) { row in
            switch grouping {
            case .app: row.appName
            case .type: row.category
            case .location: row.location
            }
        }
    }

    public func mark(for rows: [Entry]) -> SelectionMark {
        let eligible = rows.filter(canChoose)
        let count = eligible.count { selected.contains($0.id) }
        return count == 0 ? .off : count == eligible.count ? .on : .mixed
    }

    public mutating func toggle(_ entry: Entry) {
        guard plan == nil, visible.contains(where: {
            canChoose($0) && $0.id.utf8.elementsEqual(entry.id.utf8)
        }) else { return }
        if !selected.insert(entry.id).inserted { selected.remove(entry.id) }
    }

    public mutating func toggleVisible(_ rows: [Entry]) {
        guard plan == nil, complete else { return }
        let ids = Set(rows.map { Data($0.id.utf8) })
        let scope = visible.filter { canChoose($0) && ids.contains(Data($0.id.utf8)) }.map(\.id)
        if selected.isSuperset(of: scope) { selected.subtract(scope) }
        else { selected.formUnion(scope) }
    }

    public mutating func clear() { selected.removeAll(); plan = nil }
    public mutating func cancel() { plan = nil }

    @discardableResult public mutating func freeze() -> SelectionPlan? {
        guard plan == nil else { return nil }
        plan = SelectionPlan(snapshot, selecting: selected)
        return plan
    }

    public mutating func remove(_ entry: Entry) {
        guard plan != nil, selected.remove(entry.id) != nil else { return }
        plan = SelectionPlan(snapshot, selecting: selected)
    }

    public mutating func consume(_ id: UUID) -> SelectionPlan? {
        guard let plan, plan.id == id, plan.generation == snapshot.request.generation,
              snapshot.revision == EligibilityPolicy.revision, Set(plan.entries.map(\.id)) == selected else { return nil }
        clear()
        return plan
    }
}
