import Foundation

public enum InsightTask: String, CaseIterable, Sendable { case explain, classify, discover }

/// A plugin may narrow the host vocabulary. No contributor strings survive this conversion.
struct InsightPolicy: Hashable, Sendable {
    let tasks: Set<InsightTask>
    let signals: Set<InsightInput.Signal>
    var hideType = false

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
public struct InsightFacts: Sendable {
    private var type: InsightInput.Category
    private var bytes: Int64?
    private var days: TimeInterval?
    private var policy: InsightPolicy
    private var discovery = false
    private var peer: InsightInput.Category?

    public init(_ entry: Entry, now: Date) {
        policy = entry.rule.explanation.policy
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
        }
    }

    public init(_ folder: DiscoveryScope.Folder, in scope: DiscoveryScope) {
        policy = InsightPolicy()
        bytes = folder.length
        days = folder.files.map(\.modified).max().map { scope.observed.timeIntervalSince($0) / 86400 }
        discovery = folder.canInclude && scope.folders.contains(folder)
        type = discovery ? (folder.name == "Thumbnails" ? .thumbnail : .render) : .unknown
        if discovery, let other = scope.folders.first(where: { $0.canInclude && $0.id != folder.id }) {
            peer = other.name == "Thumbnails" ? .thumbnail : .render
        }
    }

    public init(_ match: PluginPreview.Match, now: Date) {
        policy = match.explanation.policy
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
            peer: task == .discover ? peer : nil)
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

    var prompt: String {
        let instruction = switch task {
        case .classify: "Classify the item."
        case .explain: "Explain likely purpose and rebuilding impact."
        case .discover: "Find possible relationships and suggest a category for this item."
        }
        return [instruction, type.map { "type=" + $0.rawValue }, age.map { "age=" + $0.rawValue },
                size.map { "size=" + $0.rawValue }, peer.map { "pair=otherType:" + $0.rawValue }]
            .compactMap { $0 }.joined(separator: " ")
    }
}
