#if !APP_STORE && !LEGACY_REVIEW
import SwiftUI
import ThoroughlyCore

/// One sheet owns one live discovery. Cancellation invalidates every pending callback.
@MainActor @Observable
final class DiscoveryDraft: Identifiable {
    let id = UUID()
    let app: URL
    let manager: PluginManager
    private(set) var scope: DiscoveryScope?
    private(set) var selected = Set<DiscoveryScope.Folder.ID>()
    private(set) var confirmedNames = [DiscoveryScope.Folder.ID: String]()
    private var generation: UUID?
    private var task: Task<Void, Never>?
    var busy: Bool { task != nil }
    var days = "30"
    var age: Int? { Int(days).flatMap { (1...365).contains($0) ? $0 : nil } }

    init(app: URL, review: ReviewModel, store: PluginStore = PluginHost.store) {
        self.app = app
        manager = PluginManager(review, store: store)
    }

    func start() {
        guard !manager.review.artifactsBusy else { return }
        cancel()
        manager.problem = nil
        let token = UUID()
        generation = token
        manager.review.pendingPluginOperations += 1
        task = Task {
            defer {
                manager.review.pendingPluginOperations -= 1
                if generation == token { task = nil }
            }
            do {
                try Task.checkCancellation()
                let result = try await manager.store.discover(app)
                try Task.checkCancellation()
                let state = await manager.store.load()
                guard generation == token, !Task.isCancelled else { return }
                manager.state = state
                scope = result
            } catch {
                guard generation == token, !Task.isCancelled else { return }
                manager.problem = pluginMessage(error)
            }
        }
    }

    func cancel() {
        generation = nil
        task?.cancel()
        task = nil
        scope = nil
        selected.removeAll()
        confirmedNames.removeAll()
        days = "30"
    }

    func include(_ folder: DiscoveryScope.Folder, _ value: Bool) {
        guard folder.canInclude, scope?.folders.contains(folder) == true else { return }
        if value { selected.insert(folder.id) } else { selected.remove(folder.id) }
    }

    /// Only a deliberate click copies plain text. No automatic selection or pattern edits.
    func useName(_ name: String, for folder: DiscoveryScope.Folder) {
        guard folder.canInclude, scope?.folders.contains(folder) == true else { return }
        confirmedNames[folder.id] = name
    }

    func edit() {
        guard let scope, let age else { return }
        do {
            let source = try PluginDraftBuilder(scope, selected: selected, days: age)
            var document = source.document
            for folder in scope.folders where selected.contains(folder.id) {
                guard let name = confirmedNames[folder.id],
                      let index = document.rules.firstIndex(where: { $0.components == [folder.name] }) else { continue }
                document.rules[index].label = name
            }
            manager.draft = PluginDraft(document, app: app, source: source)
            manager.problem = nil
        } catch { manager.problem = pluginMessage(error) }
    }
}
#endif
