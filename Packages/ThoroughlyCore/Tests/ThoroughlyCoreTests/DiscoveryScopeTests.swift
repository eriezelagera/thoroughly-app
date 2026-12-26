import Foundation
import Testing
@testable import ThoroughlyCore

extension PaperStudio {
    init() { self.init(root: Sandbox().root) }
    var inventory: DiscoveryCoordinator.Inventory { .init(installations: [app]) }
    var store: PluginStore {
        PluginStore(home: root, discovery: DiscoveryCoordinator(inventory: { _ in inventory }, clock: { now }))
    }

    func dispose() { try? FileManager.default.removeItem(at: root) }
}

struct DiscoveryScopeTests {
    @Test func exactMetadataOnly() async throws {
        let f = PaperStudio()
        try f.prepare()
        defer { f.dispose() }
        let outside = f.root.appendingPathComponent("Library/Caches/com.paperstudio.mac.helper/Thumbnails")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let scope = try await f.store.discover(f.app)
        #expect(scope.folders.count == 4)
        #expect(scope.length == 1_100_000_000)
        #expect(scope.folders.filter(\.canInclude).map(\.name) == ["RenderPreviews", "Thumbnails"])
        #expect(scope.folders.last?.reason == .protected)
        #expect(scope.folders.first { $0.name == "Staging" }?.reason == .unknown)
        #expect(scope.folders.flatMap(\.files).count == 11)
        #expect(scope.folders.allSatisfy { !$0.url.path.hasPrefix(outside.path) })
    }

    @Test func identityInventoryDenialAndBudgetFailClosed() async throws {
        let f = PaperStudio()
        try f.prepare()
        defer { f.dispose() }
        let cases: [DiscoveryCoordinator.Inventory] = [
            .init(installations: []), .init(installations: [f.app, f.root]),
            .init(installations: [f.app], running: [f.id + ".helper"]),
            .init(installations: [f.app], complete: false)
        ]
        for inventory in cases {
            let store = PluginStore(home: f.root, discovery: .init(inventory: { _ in inventory }))
            await #expect(throws: DiscoveryIssue.self) { try await store.discover(f.app) }
        }
        for limit in [1, 100] {
            let source = DiscoveryCoordinator(inventory: { _ in f.inventory }, limit: limit,
                permits: { !$0.path.hasSuffix("Staging") })
            let store = PluginStore(home: f.root, discovery: source)
            await #expect(throws: limit == 1 ? DiscoveryIssue.limit : .denied) { try await store.discover(f.app) }
        }
        await #expect(throws: DiscoveryIssue.identity) { try await f.store.discover(f.cache) }
        try Data().write(to: f.plist)
        await #expect(throws: DiscoveryIssue.identity) { try await f.store.discover(f.app) }
    }

    @Test func noImplicitSubtreesOrEvidence() async throws {
        let f = PaperStudio()
        try f.prepare()
        defer { f.dispose() }
        let fm = FileManager.default
        let folder = f.cache.appendingPathComponent("Thumbnails")
        try fm.createDirectory(at: folder.appendingPathComponent("Nested"), withIntermediateDirectories: false)
        try Data().write(to: folder.appendingPathComponent("Nested/secret.heic"))
        try Data().write(to: f.cache.appendingPathComponent("RenderPreviews/TestEvidence.render"))
        let scope = try await f.store.discover(f.app)
        #expect(scope.folders.allSatisfy { !$0.canInclude })
        #expect(scope.folders.flatMap(\.files).allSatisfy { $0.url.lastPathComponent != "secret.heic" })
        try fm.createSymbolicLink(at: folder.appendingPathComponent("foreign"), withDestinationURL: f.root)
        await #expect(throws: DiscoveryIssue.self) { try await f.store.discover(f.app) }
    }
}
