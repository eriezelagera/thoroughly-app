import CryptoKit
import Foundation

/// A provenance pin that stays in memory through the ordinary P5 editor and preview.
/// Only the standard document is serialized. The editor may change copy and age.
public struct PluginDraftBuilder: Sendable {
    public let document: PluginDocument
    let scope: DiscoveryScope

    public init(_ scope: DiscoveryScope, selected: Set<DiscoveryScope.Folder.ID>, days: Int) throws {
        let folders = scope.folders.filter { selected.contains($0.id) }
        guard !selected.isEmpty, folders.count == selected.count, folders.allSatisfy(\.canInclude),
              (1...365).contains(days) else { throw DiscoveryIssue.selection }
        var draft = PluginDocument.draft()
        draft.application.bundleID = scope.bundleID
        let digest = SHA256.hash(data: Data(scope.bundleID.utf8)).prefix(16)
        draft.id = "personal.discovery-" + digest.map { String(format: "%02x", $0) }.joined()
        let name = scope.app.deletingPathExtension().lastPathComponent
        draft.name = (try? PluginValidator.prose(name, field: "name")) == nil ? "Personal previews" : name
        draft.rules = try folders.map { folder in
            guard let ext = folder.files.first?.url.pathExtension else { throw DiscoveryIssue.selection }
            let thumbnails = folder.name == "Thumbnails"
            return .init(id: thumbnails ? "pages" : "render", label: thumbnails ? "Page thumbnails" : "Render previews",
                         purpose: "Identifies possible cached previews.",
                         impact: "The app may need to rebuild previews.",
                         root: "userCaches", components: [folder.name], extensions: [ext], minimumAgeDays: days)
        }
        _ = try draft.json()
        document = draft
        self.scope = scope
    }

    func check(_ draft: PluginDocument, app: URL, state: PluginStore.State) throws {
        guard state == scope.state, app == scope.app else { throw DiscoveryIssue.changed }
        guard draft.id == document.id, draft.application == document.application,
              draft.rules.count == document.rules.count, draft.mode == .standard,
              zip(draft.rules, document.rules).allSatisfy({ edited, original in
                  edited.id == original.id && edited.root == original.root &&
                  edited.components == original.components && edited.extensions == original.extensions
              }) else { throw DiscoveryIssue.selection }
    }

    /// Re-stat the bounded scope. The registry lock is already held during publication.
    func revalidate(using source: DiscoveryCoordinator, home: URL) throws {
        let fresh = try source.inspect(scope.app, home: home, state: scope.state, generation: scope.generation)
        guard fresh.installation == scope.installation, fresh.appIdentity == scope.appIdentity,
              fresh.root == scope.root, fresh.folders == scope.folders else { throw DiscoveryIssue.changed }
    }
}
