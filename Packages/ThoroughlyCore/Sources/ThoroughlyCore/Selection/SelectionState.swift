import Foundation

public enum ReviewGrouping: String, CaseIterable, Sendable { case app, type, location }
public enum ReviewFilter: CaseIterable, Sendable { case all, available, protected, selected, excluded }
public enum SelectionMark: Sendable { case off, mixed, on }

public struct ReviewSection: Identifiable, Sendable {
    public enum Kind: Sendable { case caches, leftovers }
    public let id: Kind
    public let groups: [ReviewGroup]
    public var bytes: Int64 { groups.reduce(0) { $0 + $1.bytes } }
}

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

extension Rule {
    var isAppLeftover: Bool { finding != nil && category == "Leftovers" }
}

public extension Entry {
    var isAppLeftover: Bool { rule.isAppLeftover }
    // This describes the strength of a match, never whether it is safe to move.
    enum MatchConfidence: Sendable { case unknown, limited, high }
    var matchConfidence: MatchConfidence {
        if matchesChromiumLayout || packageLayout != nil { return .high }
        if rule.packageManager != nil && baselineConfidence == .high { return .limited }
        return baselineConfidence
    }
    var isBuildWorkspace: Bool { rule.buildRoot != nil && rule.payload == .compiler && rule.reviewOnly }

    // Explain retains its original evidence threshold regardless of display-only recognition.
    internal var baselineConfidence: MatchConfidence {
        if files == 0 || accessState != nil || isExcluded { return .unknown }
        if rule.finding != nil || rule.unit == .observation || rule.reviewOnly || block != nil { return .limited }
        return .high
    }
    var appName: String { rule.app }
    var independent: Bool { rule.unit == .independentFile }
    /// Display personal file observations with files without granting independent selection.
    var isFolder: Bool { rule.unit == .wholeFolder }
    var selectable: Bool { block == nil && !rule.reviewOnly && files > 0 }
    var displayName: String { isFolder ? rule.title : rule.url.lastPathComponent }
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

private extension BundledPlugin.Validation.ObjectShape {
    func acceptsShard(_ part: Substring) -> Bool {
        part.utf8.count == shardHex && part.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func acceptsName(_ name: Substring) -> Bool {
        let tail = suffix ?? ""
        guard name.utf8.count <= 255, name.allSatisfy(\.isASCII), name.hasSuffix(tail),
              name.count >= nameHex + tail.count else { return false }
        let hash = name.prefix(nameHex)
        guard hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return false }
        let body = name.dropFirst(nameHex).dropLast(tail.count)
        guard let labelSeparator else { return body.isEmpty }
        guard body.hasPrefix(labelSeparator) else { return false }
        let label = body.dropFirst()
        return !label.contains("..") && label.wholeMatch(of: /[A-Za-z0-9@][A-Za-z0-9@+._-]{0,191}/) != nil
    }
}

private extension PackageManager {
    func matches(_ entry: Entry, children: [InspectedFile]) -> Bool {
        guard entry.files > 0, children.count == entry.files else { return false }
        let root = entry.id + "/"
        func relative(_ path: String) -> Substring? {
            guard path.utf8.starts(with: root.utf8) else { return nil }
            // A separator and a subsequent combining mark can form one Character.
            // Keep every byte of the next component when cutting a path.
            return Substring(String(decoding: path.utf8.dropFirst(root.utf8.count), as: UTF8.self))
        }
        func components(_ name: Substring) -> [Substring] {
            name.utf8.split(separator: 0x2f, maxSplits: 2, omittingEmptySubsequences: false)
                .map { Substring(String(decoding: $0, as: UTF8.self)) }
        }
        switch layout.profile {
        case "digest-files":
            guard entry.subdirectories.isEmpty, let suffixes = layout.suffixes else { return false }
            return children.allSatisfy {
                guard let name = relative($0.url.path),
                      name.wholeMatch(of: /[0-9a-f]{64}--[A-Za-z0-9][A-Za-z0-9._+@-]*/) != nil
                else { return false }
                return suffixes.contains { name.hasSuffix("." + $0) }
            }
        case "buckets":
            guard let directories = layout.directories else { return false }
            var buckets = Set<Substring>()
            var populated = Set<Substring>()
            for path in entry.subdirectories {
                guard let name = relative(path) else { return false }
                let parts = components(name)
                guard let top = parts.first, directories.contains(where: { $0.utf8.elementsEqual(top.utf8) })
                else { return false }
                if parts.count == 1 { buckets.insert(top) }
                else if additive {
                    guard parts.count == 2,
                          layout.objects?[String(top)]?.contains(where: { $0.acceptsShard(parts[1]) }) == true
                    else { return false }
                }
            }
            var marker = layout.marker == nil, payload = false
            for child in children {
                guard let name = relative(child.url.path) else { return false }
                if layout.marker?.utf8.elementsEqual(name.utf8) == true { marker = true; continue }
                if layout.optional?.contains(where: { $0.utf8.elementsEqual(name.utf8) }) == true { continue }
                let parts = components(name)
                guard parts.count >= 2, buckets.contains(where: { $0.utf8.elementsEqual(parts[0].utf8) })
                else { return false }
                if additive {
                    guard parts.count == 3, layout.objects?[String(parts[0])]?.contains(where: {
                        $0.acceptsShard(parts[1]) && $0.acceptsName(parts[2])
                    }) == true else { return false }
                    populated.insert(parts[0])
                }
                payload = true
            }
            return marker && payload && (!additive || populated.count == directories.count)
        default: return false
        }
    }
}

/// Only the reviewed catalog supplies these hints. Match the entire captured tree,
/// independently of the scan's wider coverage and the stricter move policy.
enum ChromiumLayout: Sendable {
    case direct, steamWeb, steamCode

    func matches(_ entry: Entry, children: [InspectedFile]) -> Bool {
        guard entry.files == children.count, children.count >= 3 else { return false }
        let root = (entry.id + "/").utf8
        func relative(_ path: String) -> String? {
            guard path.utf8.starts(with: root) else { return nil }
            let suffix = path.utf8.dropFirst(root.count)
            guard suffix.allSatisfy({ $0 < 128 }) else { return nil }
            return String(decoding: suffix, as: UTF8.self)
        }

        let directories = Set(entry.subdirectories.compactMap(relative))
        guard directories.count == entry.subdirectories.count else { return false }
        let stores: [String] = switch self {
        case .direct: [""]
        case .steamWeb: ["Cache_Data/"]
        case .steamCode: ["js", "wasm"].filter(directories.contains).map { $0 + "/" }
        }
        var expected = Set<String>()
        var markers = Set<String>()
        for store in stores {
            if !store.isEmpty { expected.insert(String(store.dropLast())) }
            expected.insert(store + "index-dir")
            markers.insert(store + "index")
            markers.insert(store + "index-dir/the-real-index")
        }
        guard directories == expected, children.count > markers.count else { return false }
        // Steam may have an indexed but empty sibling store. Require payload somewhere.
        let payload = /[0-9a-f]{16}_[01s]/
        for child in children {
            guard let name = relative(child.url.path) else { return false }
            if markers.remove(name) != nil { continue }
            guard let store = stores.first(where: { name.hasPrefix($0) }),
                  name.dropFirst(store.count).wholeMatch(of: payload) != nil else { return false }
        }
        return markers.isEmpty
    }
}

/// Local result rules can only subtract whole cleanup units. No filesystem access.
public struct ResultExclusion: Codable, Hashable, Identifiable, Sendable {
    public var id: Self { self }
    public enum Kind: String, Codable, Sendable { case app, folder, filename, path }
    public let kind: Kind
    public let value: String

    public init(_ kind: Kind, _ value: String) {
        self.kind = kind
        self.value = value
    }

    public var valid: Bool {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !value.utf8.contains(0) else { return false }
        switch kind {
        case .app: return true
        case .folder: return value.hasPrefix("/")
        case .filename: return !value.contains("/") && value.utf8.count <= 1024
        case .path: return value.utf8.count <= 4096
        }
    }

    // Fold comparison text only. Keep original paths and rule identities intact.
    private static func folded(_ text: String) -> String {
        text.folding(options: .caseInsensitive, locale: nil)
    }

    // Prepare the anchored literals once per preview or projection. Only * is special.
    func patternMatcher() -> (String) -> Bool {
        let pattern = Self.folded(value)
        guard pattern.contains("*") else { return { Self.folded($0) == pattern } }
        let parts = pattern.split(separator: "*", omittingEmptySubsequences: false)
        let first = parts[0], last = parts[parts.count - 1]
        let middle = parts.dropFirst().dropLast().filter { !$0.isEmpty }
        return { candidate in
            var rest = Self.folded(candidate)[...]
            guard rest.hasPrefix(first) else { return false }
            rest = rest.dropFirst(first.count)
            guard rest.hasSuffix(last) else { return false }
            rest = rest.dropLast(last.count)
            for part in middle {
                guard let match = rest.range(of: part) else { return false }
                rest = rest[match.upperBound...]
            }
            return true
        }
    }

    fileprivate func matcher() -> (Entry, [InspectedFile]) -> Bool {
        switch kind {
        case .app:
            // MobileBuildMCP workspaces were previously grouped under Xcode.
            return { row, _ in row.appName == value || (value == "Xcode" && row.isBuildWorkspace) }
        case .folder:
            let folder = Self.folded(value)
            return { row, _ in
                let path = Self.folded(row.id)
                return path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
                    || (row.isFolder && folder.hasPrefix(path + "/"))
            }
        case .filename:
            let matches = patternMatcher()
            return { row, files in
                if !row.isFolder { return matches(row.rule.url.lastPathComponent) }
                return (row.selectable && row.files != files.count) || files.contains { matches($0.url.lastPathComponent) }
            }
        case .path:
            let matches = patternMatcher()
            return { row, files in
                if matches(row.id) { return true }
                guard row.isFolder else { return false }
                return (row.selectable && row.files != files.count) || row.subdirectories.contains(where: matches)
                    || files.contains { matches($0.url.path) }
            }
        }
    }
}

/// Compare the actual rules, including fixed locations, across running copies.
public struct ReviewExclusions: Equatable, Sendable {
    // Equal rule lists can still be separated by an add/remove in another copy.
    private var revision: String?
    private var unreadableLocations = false
    public var locations = Set<ScanLocation>()
    public var rules: [ResultExclusion]? = []
    public var needsRepair: Bool { unreadableLocations || rules == nil }

    public init(_ defaults: UserDefaults? = nil) {
        revision = defaults?.string(forKey: "exclusionRevision")
        if let stored = defaults?.object(forKey: "excludedScanLocations") {
            // Keep recognizable entries for explicit repair, never for a partial scan.
            let values = stored as? [Any] ?? [stored]
            let known = values.compactMap { ($0 as? String).flatMap(ScanLocation.init(rawValue:)) }
            locations = Set(known)
            unreadableLocations = !(stored is [Any]) || known.count != values.count
        }
        if let stored = defaults?.object(forKey: "resultExclusions") {
            guard let data = stored as? Data,
                  let decoded = try? JSONDecoder().decode([ResultExclusion].self, from: data),
                  decoded.allSatisfy(\.valid), Set(decoded).count == decoded.count else {
                rules = nil
                return
            }
            rules = decoded
        }
    }

    public mutating func resetUnreadable() {
        unreadableLocations = false
        if rules == nil { rules = [] }
    }

    func requireCurrent(in defaults: UserDefaults) throws {
        guard !needsRepair, defaults.synchronize(), self == Self(defaults) else { throw Check.changed }
    }

    /// Called only inside the shared exclusion lock. Flush pending writes before releasing it.
    public mutating func saveChanges(from prior: Self, in defaults: UserDefaults) throws {
        guard !needsRepair, defaults.synchronize(), prior == Self(defaults) else { throw Check.changed }
        revision = UUID().uuidString
        defaults.set(revision, forKey: "exclusionRevision")
        if prior.unreadableLocations || locations != prior.locations {
            defaults.set(locations.map(\.rawValue).sorted(), forKey: "excludedScanLocations")
        }
        if rules != prior.rules, let rules {
            defaults.set(try JSONEncoder().encode(rules), forKey: "resultExclusions")
        }
        guard defaults.synchronize(), self == Self(defaults) else { throw Check.changed }
    }

    public func project(_ snapshot: ScanSnapshot) -> SelectionState? {
        guard !unreadableLocations, snapshot.request.excludedLocations == locations, let rules else { return nil }
        return SelectionState(snapshot, exclusions: rules, policy: self)
    }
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
    let projectedExclusions: ReviewExclusions?

    public init(_ snapshot: ScanSnapshot, exclusions: [ResultExclusion] = []) {
        self.init(snapshot, exclusions: exclusions, policy: nil)
    }

    fileprivate init(_ snapshot: ScanSnapshot, exclusions: [ResultExclusion], policy: ReviewExclusions?) {
        projectedExclusions = policy
        // ScanSnapshot assigns each physical leaf's allocation to just one row.
        foundBytes = snapshot.entries.reduce(0) { $0 + $1.bytes }
        var index = [String: [InspectedFile]]()
        for fact in snapshot.findings {
            for rule in fact.matches where rule.unit == .wholeFolder &&
                fact.leaf.url.path.utf8.starts(with: (rule.id + "/").utf8) {
                index[rule.id, default: []].append(InspectedFile(url: fact.leaf.url, bytes: fact.leaf.allocated))
            }
        }
        contents = index
        let matchers = exclusions.map { $0.matcher() }
        let rows = snapshot.entries.map { entry -> Entry in
            var row = entry
            if snapshot.coverage != .complete { row.permitsGuidance = false }
            let children = index[entry.id] ?? []
            row.matchesChromiumLayout = entry.rule.chromiumLayout?.matches(entry, children: children) == true
            row.packageLayout = entry.rule.packageManager.flatMap { $0.matches(entry, children: children) ? $0 : nil }
            // A captured marker is not evidence of abandonment or a new cleanup unit.
            row.tombstoneCount = entry.rule.payload == .compiler ? children.count {
                ["tombstone", ".tombstone"].contains($0.url.lastPathComponent)
            } : 0
            if matchers.contains(where: { $0(entry, children) }) {
                row.isExcluded = true
                row.block = entry.block ?? String(localized: "Excluded by you")
                row.inspectionTarget = nil
            }
            row.admittedBy = row.selectable ? policy : nil
            return row
        }
        self.snapshot = ScanSnapshot(snapshot.request, snapshot.coverage, entries: rows, findings: snapshot.findings)
        eligibleBytes = rows.reduce(0) { $0 + ($1.selectable ? $1.bytes : 0) }
    }

    public var excludedCount: Int { snapshot.entries.count(where: \.isExcluded) }

    public func preview(_ rule: ResultExclusion) -> [Entry] {
        let matches = rule.matcher()
        return snapshot.entries.filter { matches($0, children(of: $0)) }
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
            guard row.isExcluded == (filter == .excluded) else { return false }
            guard matchesUnit(row) || children(of: row).contains(where: {
                $0.url.path.localizedCaseInsensitiveContains(query)
            }) else { return false }
            switch filter {
            case .all, .excluded: return true
            case .available: return row.selectable
            case .protected: return !row.selectable
            case .selected: return selected.contains(row.id)
            }
        }
    }

    public var sections: [ReviewSection] {
        let buckets = Dictionary(grouping: visible) { row -> ReviewSection.Kind in
            row.isAppLeftover ? .leftovers : .caches
        }
        return [ReviewSection.Kind.caches, .leftovers].compactMap { kind in
            guard let rows = buckets[kind] else { return nil }
            let groups = ReviewGroup.partition(rows) { row in
                switch grouping {
                case .app: row.appName
                case .type: row.category
                case .location: row.location
                }
            }
            return ReviewSection(id: kind, groups: groups)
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

    public mutating func selectAllVisible() {
        guard plan == nil, complete else { return }
        selected.formUnion(visible.filter(canChoose).map(\.id))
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
