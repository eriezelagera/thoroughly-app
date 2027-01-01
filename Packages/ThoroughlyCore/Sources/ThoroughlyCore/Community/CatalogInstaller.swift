import Foundation

/// Hold exact signed input plus a complete set of staged documents. A nil
/// payload means the high water and revocations landed before the downloads.
struct CatalogCache: Codable, Sendable, Equatable {
    let signed: Data
    let assets: [Data]?
    var retained: [Data]?

    func verified(using client: CatalogClient?) throws -> CatalogIndex {
        guard let client else { throw Check.unsafe }
        let manifest = try client.verifier.open(signed, cached: true)
        var offers = [CatalogOffer]()
        if let assets {
            guard assets.count == manifest.available.count else { throw Check.changed }
            for (bytes, release) in zip(assets, manifest.available) {
                let value = try release.verify(bytes)
                offers.append(CatalogOffer(value: value, bytes: bytes, rollback: false))
            }
        }
        // The last complete catalog remains visible, never installable,
        // while a newer index is waiting for all of its immutable assets.
        let saved = try (retained ?? []).map { bytes in
            let digest = CatalogRelease.digest(bytes)
            guard assets == nil, !manifest.revoked.contains(digest),
                  let entry = manifest.releases.first(where: { $0.digest == digest }) else { throw Check.changed }
            return try entry.verify(bytes)
        }
        guard saved.count <= 32, Set(saved.map(\.document.id)).count == saved.count else { throw Check.changed }
        return CatalogIndex(cache: self, manifest: manifest, offers: offers, saved: saved)
    }
}

struct CatalogIndex: Sendable, Equatable {
    let cache: CatalogCache
    let manifest: CatalogManifest
    let offers: [CatalogOffer]
    let saved: [Contribution]

    func validate(_ revision: PluginStore.Revision, id: String) throws -> Contribution {
        let digest = CatalogRelease.digest(revision.bytes)
        guard let release = manifest.releases.first(where: { $0.id == id && $0.digest == digest })
        else { throw Check.changed }
        _ = try revision.validate(id: id, origin: .community)
        return try release.verify(revision.bytes)
    }
}

public struct CatalogOffer: Identifiable, Sendable, Equatable {
    public let value: Contribution
    let bytes: Data
    public let rollback: Bool
    public var id: String { value.document.id }
}

public struct CatalogReview: Sendable {
    public let offer: CatalogOffer
    public var matches: Int { preview.matches.count }
    public var locations: [URL] { preview.locations }
    public var protectedCount: Int { preview.matches.filter(\.protected).count }
    fileprivate let state: PluginStore.State
    fileprivate let preview: PluginPreview
    fileprivate let app: URL
    fileprivate let installation: RuleResolver.Installation
}

public extension PluginStore.State {
    var offers: [CatalogOffer] { readOnly ? [] : index?.offers ?? [] }
    var savedCatalog: [Contribution] { index?.saved ?? [] }
    var sequence: Int? { index?.manifest.sequence }
    var downloadsPending: Bool { index != nil && index?.cache.assets == nil }

    func revoked(_ id: String) -> Bool {
        guard let item = items.first(where: { $0.id == id && $0.source == .community }),
              let active = item.active else { return false }
        return index?.manifest.revoked.contains(CatalogRelease.digest(active.bytes)) != false
    }

    func rollback(for id: String) -> CatalogOffer? {
        guard !readOnly, let index,
              let item = items.first(where: { $0.id == id && $0.source == .community }),
              let previous = item.previous,
              !index.manifest.revoked.contains(CatalogRelease.digest(previous.bytes)),
              let value = try? index.validate(previous, id: id) else { return nil }
        return CatalogOffer(value: value, bytes: previous.bytes, rollback: true)
    }

    func update(for id: String) -> CatalogOffer? {
        guard let item = items.first(where: { $0.id == id && $0.source == .community }),
              let offer = offers.first(where: { $0.id == id }), item.active?.bytes != offer.bytes else { return nil }
        return offer
    }
}

extension PluginStore {
    public nonisolated var catalogAvailable: Bool { client != nil }

    /// Only an explicit network session calls this. Never send the registry,
    /// app inventory or selection. A replay cannot replace any local state.
    public func refreshCatalog() async throws -> State {
        guard let client else { throw PluginIssue("Catalog unavailable") }
        let signed = try await client.fetch()
        let manifest = try admit(signed, using: client.verifier)
        let state = load()
        guard !state.readOnly, let index = state.index, index.manifest == manifest else { throw Check.changed }
        if !state.downloadsPending { return state }
        var assets = [Data]()
        for entry in manifest.available {
            let bytes = try await client.fetch(entry)
            _ = try entry.verify(bytes)
            assets.append(bytes)
        }
        try Task.checkCancellation()
        return try cache(.init(signed: index.cache.signed, assets: assets), in: state, manifest: manifest)
    }

    /// View an exact signed revision against the user-confirmed local app.
    /// No foreign document can supply the installation or a move adapter.
    public func review(_ offer: CatalogOffer, app: URL, in state: State) throws -> CatalogReview {
        guard !state.readOnly, state == load(),
              offer.rollback ? state.rollback(for: offer.id) == offer : state.offers.contains(offer)
        else { throw Check.changed }
        let doc = offer.value.document
        let installation = try RuleResolver.Installation(app, expected: doc.application.bundleID)
        guard installation.version.flatMap(PluginValidator.version) != nil else { throw PluginIssue("App version") }
        if let item = state.items.first(where: { $0.id == offer.id }) {
            guard item.source == .community, let active = item.active, active.app == app,
                  active.bytes != offer.bytes,
                  try active.validate(id: item.id, origin: item.source).document.application.bundleID == doc.application.bundleID
            else { throw PluginIssue("Conflicting app or revision") }
        }
        let revision = Revision(offer.bytes, app: app)
        let preview = try resolvePreview(doc, revision: revision, in: state, source: nil, origin: .community)
        return CatalogReview(offer: offer, state: state, preview: preview, app: app, installation: installation)
    }

    /// Re-read the local scope, then compare-and-swap under the operation lease.
    public func approve(_ reviewed: CatalogReview) throws -> State {
        let offer = reviewed.offer
        let fresh = try review(offer, app: reviewed.app, in: reviewed.state)
        guard fresh.installation == reviewed.installation, fresh.preview.matches == reviewed.preview.matches,
              fresh.locations == reviewed.locations else { throw Check.changed }
        let revision = Revision(offer.bytes, app: reviewed.app)
        return try change(reviewed.state) { items in
            if let i = items.firstIndex(where: { $0.id == offer.id }) {
                items[i].previous = items[i].active
                items[i].active = revision
            } else {
                items.append(Item(source: .community, id: offer.id, enabled: true, active: revision))
            }
        }
    }
}
