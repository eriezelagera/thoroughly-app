import Foundation
import Testing
@testable import ThoroughlyCore

@Test func coldDiscoveryPreservesEachScanIdentityAndFrozenAge() async throws {
    let paper = PaperStudio()
    try paper.prepare()
    defer { paper.dispose() }
    let store = paper.store
    let scope = try await store.discover(paper.app)
    let selected = Set(scope.folders.filter(\.canInclude).map(\.id))
    let draft = try PluginDraftBuilder(scope, selected: selected, days: 68)
    let preview = try await store.preview(draft.document, app: paper.app, in: scope.state, source: draft)
    _ = try await store.save(draft.document, reviewed: preview, replacing: nil)

    let reopened = PluginStore(home: paper.root)
    // Either caller clock would change the set of matches without the fixture clock.
    let requests = [-1, 45].map { ScanRequest(now: paper.now.addingTimeInterval(Double($0 * 86400))) }
    #expect(requests[0].generation != requests[1].generation)
    for request in requests {
        let snapshot = RecoveryFixture.discoveryInventory(request, store: reopened, now: paper.now)
        #expect(snapshot.request.generation == request.generation)
        #expect(snapshot.coverage == .complete)
        #expect(snapshot.entries.map(\.displayName).sorted() == ["page2.heic", "page3.render"])
        #expect(snapshot.findings.count == 2)
        #expect(snapshot.entries.allSatisfy { !$0.selectable && !$0.independent && $0.rule.reviewOnly })
        let state = SelectionState(snapshot)
        #expect(state.selected.isEmpty && state.plan == nil)
    }
    for scoped in [ScanRequest(mode: .leftovers), ScanRequest(dropped: paper.app, confirmedInventory: true)] {
        let rejected = RecoveryFixture.discoveryInventory(scoped, store: reopened, now: paper.now)
        #expect(rejected.request.generation == scoped.generation)
        #expect(rejected.coverage == .failed(.unavailable) && rejected.entries.isEmpty)
    }
}

@Test func previewReplacementChangesIdentityOnceAndRetainsTheOriginal() throws {
    try Sandbox().run { sample in
        let root = sample.rules[0].url
        let preview = root.appendingPathComponent("Preview")
        let retained = root.appendingPathComponent("Replaced")
        try FileManager.default.createDirectory(at: preview, withIntermediateDirectories: false)
        let original = try #require(InspectionTarget(preview))
        try RecoveryFixture.replacePreview(in: root)
        #expect(!original.accepts(preview))
        let replacement = try #require(InspectionTarget(preview))
        let held = try #require(InspectionTarget(retained))
        #expect(throws: Check.self) { try RecoveryFixture.replacePreview(in: root) }
        #expect(replacement.readable && held.readable)
    }
}

@Test func revokedPermissionSkipsBeforeAdapter() throws {
    try Sandbox().run { sample in
        let entry = RecoveryFixture.safari()[0]
        let result = try RecoveryFixture.simulatedBatch([entry], journal: sample.journal, replaced: false,
                                                       revoked: true) { _ in Issue.record("Unexpected dispatch") }
        #expect(result.items.first?.state == .skipped)
    }
}

@Test(arguments: [false, true])
func safariAdapterReceivesOnlyReviewedUnchangedFiles(replaced: Bool) throws {
    try Sandbox().run { sample in
        let rows = RecoveryFixture.safari()
        var state = SelectionState(ScanSnapshot(ScanRequest(), .complete, entries: rows))
        state.toggle(rows[0])
        state.toggle(rows[2])
        state.grouping = .type
        state.query = "header"
        #expect(state.hiddenCount == 1 && state.selectedBytes == 104_000_000)
        state.freeze()
        let id = try #require(state.plan?.id)
        let payload = state.consume(id)
        let reviewed = try #require(payload)
        var calls = [String]()
        let record = try RecoveryFixture.simulatedBatch(reviewed.entries, journal: sample.journal,
            replaced: replaced, revoked: false) { calls.append($0) }
        #expect(calls == (replaced ? [rows[2].id] : [rows[0].id, rows[2].id]))
        #expect(!calls.contains(rows[1].id))
        #expect(record.items.first?.state == (replaced ? .skipped : .moved))
        #expect(try sample.journal.load()?.id == record.id)
    }
}

@Test func reviewFixtureReceiptsRoundTrip() throws {
    try Sandbox().run { sample in
        let journal = sample.journal
        let partial = try RecoveryFixture.writePartial(in: journal)
        let stored = try #require(try RecoveryFixture.recover(in: journal, seed: false))
        #expect(stored.id == partial.id)
        #expect(stored.items.map(\.state) == [.moved, .skipped])
        #expect(stored.items.first?.destination?.lastPathComponent == "Preview 2")
        try journal.dismiss(stored.id)
        #expect(try journal.load() == nil)

        let interrupted = try #require(try RecoveryFixture.recover(in: journal, seed: true))
        let reopened = try #require(try RecoveryFixture.recover(in: journal, seed: false))
        #expect(reopened.id == interrupted.id)
        #expect(reopened.items.map(\.state) == [.moved, .uncertain, .pending])
        try journal.dismiss(reopened.id)
        #expect(try journal.load() == nil)
    }
}
