import Foundation

public enum InsightTask: String, CaseIterable, Sendable { case explain, classify, discover }

/// A plugin may narrow the host vocabulary. No contributor strings survive this conversion.
struct InsightPolicy: Hashable, Sendable {
    let tasks: Set<InsightTask>
    let signals: Set<InsightInput.Signal>
    var hideType = false

    init(summarySignals: Set<InsightInput.Signal>) {
        tasks = [.explain]
        signals = summarySignals
    }

    init(_ definition: PluginDocument.Intelligence? = nil) {
        if let definition {
            tasks = Set([InsightTask(rawValue: definition.task)].compactMap { $0 })
            signals = Set(definition.signals.compactMap(InsightInput.Signal.init))
        } else {
            tasks = [.explain, .classify]
            signals = [.type, .age, .size]
        }
    }
}

/// Local projection. A second discovery folder can only be the other verified preview pattern
/// from the same frozen scope. Neither candidate's permanent identity crosses the boundary.
public struct InsightFacts: Sendable, Hashable {
    private var type: InsightInput.Category
    private var bytes: Int64?
    private var days: TimeInterval?
    private var policy: InsightPolicy
    private var discovery = false
    private var peer: InsightInput.Category?
    private var context: ExplanationContext?
    // Only explicit hybrid tasks on individual plugin results use fixed choices.
    private var pluginExplanation = false

    public init(_ entry: Entry, now: Date, complete: Bool = true, children: [InspectedFile] = []) {
        policy = entry.rule.explanation.policy
        pluginExplanation = entry.rule.unit == .observation && policy.tasks == [.explain]
            && complete && entry.files > 0 && !entry.isExcluded
        bytes = entry.files > 0 ? entry.bytes : nil
        days = entry.modified.map { now.timeIntervalSince($0) / 86400 }
        if entry.rule.unit == .observation && entry.accessState == nil && !policy.hideType {
            type = Self.category(entry.rule.url)
        } else if entry.rule.finding != nil || entry.accessState != nil || entry.rule.reviewOnly {
            type = .unknown
        } else {
            switch entry.rule.payload {
            case .compiler: type = .build
            case .web: type = .web
            default: type = .folder
            }
            if complete, entry.baselineConfidence == .high, entry.files > 0, policy.signals.contains(.type) {
                context = ExplanationContext(entry, children: children)
            }
        }
    }

    /// A captured child inherits its folder's evidence, never its selection or newest modification.
    public init?(file: InspectedFile, parentID: String, state: SelectionState) {
        guard state.complete, let row = state.snapshot.entries.first(where: { $0.id == parentID }),
              row.isFolder, row.baselineConfidence == .high,
              state.children(of: row).contains(where: { $0.id == file.id && $0.bytes == file.bytes })
        else { return nil }
        self.init(row, now: state.snapshot.request.timestamp)
        guard context != nil else { return nil }
        policy = InsightPolicy(summarySignals: policy.signals)
        context = ExplanationContext(row, file: file)
        bytes = file.bytes
        days = nil
    }

    /// Use only signals each visible member permits for Explain. A mixed type cannot
    /// support a shared purpose. Size is the total and age is the newest modification.
    public init?(summary group: ReviewGroup, scan: ScanRequest, complete: Bool = true, state: SelectionState? = nil) {
        guard !group.rows.isEmpty, state == nil || state?.snapshot.request.generation == scan.generation else { return nil }
        var signals: Set<InsightInput.Signal> = [.type, .age, .size]
        var shared: InsightInput.Category?
        var newest: TimeInterval?
        var total: Int64 = 0
        var count = 0
        var sharesContext = complete && state?.complete != false
        var allFormatsKnown = true
        var combined: ExplanationContext?
        for row in group.rows {
            let facts = Self(row, now: scan.timestamp, complete: complete, children: state?.children(of: row) ?? [])
            guard let input = facts.input(for: .explain) else { return nil }
            if let part = input.context, combined == nil || combined?.topic == part.topic {
                // Saturate at the largest bucket, even for very large scans.
                count = min(10, count + min(row.files, 10))
                if combined == nil { combined = part }
                allFormatsKnown = allFormatsKnown && !part.formats.isEmpty
                combined?.formats.formUnion(part.formats)
            } else {
                sharesContext = false
            }
            if let category = input.type {
                let agrees = shared == nil || shared == category
                switch row.status {
                case .protected: shared = .unknown
                case .reviewOnly where row.rule.unit != .observation: shared = .unknown
                default: shared = agrees && row.baselineConfidence != .unknown ? category : .unknown
                }
            } else { signals.remove(.type) }
            if input.age != nil, let days = facts.days {
                newest = min(newest ?? days, days)
            } else { signals.remove(.age) }
            if input.size != nil {
                let sum = total.addingReportingOverflow(row.bytes)
                if sum.overflow { signals.remove(.size) }
                else { total = sum.partialValue }
            } else { signals.remove(.size) }
            guard !signals.isEmpty else { return nil }
        }
        policy = InsightPolicy(summarySignals: signals)
        type = shared ?? .unknown
        days = signals.contains(.age) ? newest : nil
        bytes = signals.contains(.size) ? total : nil
        if sharesContext, signals.contains(.type), type != .unknown {
            combined?.quantity = .init(count)
            if !allFormatsKnown { combined?.formats = [] }
            context = combined
        }
    }

    public init(_ folder: DiscoveryScope.Folder, in scope: DiscoveryScope) {
        policy = InsightPolicy()
        bytes = folder.length
        days = folder.files.map(\.modified).max().map { scope.observed.timeIntervalSince($0) / 86400 }
        discovery = folder.canInclude && scope.folders.contains(folder)
        type = discovery ? (folder.name == "Thumbnails" ? .thumbnail : .render) : .unknown
        if discovery { context = ExplanationContext(topic: .preview) }
        if discovery, let other = scope.folders.first(where: { $0.canInclude && $0.id != folder.id }) {
            peer = other.name == "Thumbnails" ? .thumbnail : .render
        }
    }

    public init(_ match: PluginPreview.Match, now: Date) {
        policy = match.explanation.policy
        pluginExplanation = policy.tasks == [.explain]
        bytes = match.length
        days = now.timeIntervalSince(match.modified) / 86400
        type = match.protected ? .unknown : Self.category(match.url)
    }

    private static func category(_ url: URL) -> InsightInput.Category {
        switch url.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "heic", "webp", "avif": .image
        case "render": .renderFile
        default: .unknown
        }
    }

    public func input(for task: InsightTask) -> InsightInput? {
        guard policy.tasks.contains(task) || (task == .discover && discovery) else { return nil }
        let signals = policy.signals
        let input = InsightInput(task: task, type: signals.contains(.type) ? type : nil,
            age: signals.contains(.age) ? days.flatMap { $0 < 0 ? nil : $0 < 7 ? .recent : $0 < 30 ? .weeks : .older } : nil,
            size: signals.contains(.size) ? bytes.map { $0 < 1_000_000 ? .small : $0 < 100_000_000 ? .medium : .large } : nil,
            peer: task == .discover ? peer : nil, context: task == .explain ? context : nil,
            usesPluginChoices: task == .explain && pluginExplanation)
        return input.type == nil && input.age == nil && input.size == nil ? nil : input
    }
}

/// The provider receives only finite enums. No URLs, stable IDs, free text, exact numbers or tools.
public struct InsightInput: Sendable {
    enum Signal: String, Sendable { case type, age, size }
    enum Category: String, Sendable { case thumbnail, render, image, renderFile, web, build, folder, unknown }
    enum Age: String, Sendable { case recent, weeks, older }
    enum Size: String, Sendable { case small, medium, large }

    public let task: InsightTask
    let type: Category?
    let age: Age?
    let size: Size?
    let peer: Category?
    let context: ExplanationContext?
    let usesPluginChoices: Bool
    public var canGenerateExplanation: Bool { context != nil || usesPluginChoices }

    var prompt: String {
        let instruction = switch task {
        case .classify: "Classify the item."
        case .explain: "Explain likely purpose and rebuilding impact."
        case .discover: "Find possible relationships and suggest a category for this item."
        }
        return [instruction, type.map { "type=" + $0.rawValue }, age.map { "age=" + $0.rawValue },
                size.map { "size=" + $0.rawValue }, peer.map { "pair=otherType:" + $0.rawValue }, context?.metadata]
            .compactMap { $0 }.joined(separator: " ")
    }
}
