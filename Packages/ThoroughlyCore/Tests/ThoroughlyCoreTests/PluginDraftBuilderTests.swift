import Foundation
import Testing
@testable import ThoroughlyCore

struct PluginDraftBuilderTests {
    @Test func newGenerationInvalidatesPreviewAndLateMutationCancelsPublication() async throws {
        let f = PaperStudio()
        try f.prepare()
        defer { f.dispose() }
        let store = f.store
        let scope = try await store.discover(f.app)
        let draft = try PluginDraftBuilder(scope, selected: [scope.folders[0].id], days: 30)
        let preview = try await store.preview(draft.document, app: f.app, in: scope.state, source: draft)
        _ = try await store.discover(f.app)
        await #expect(throws: DiscoveryIssue.changed) {
            try await store.save(draft.document, reviewed: preview, replacing: nil)
        }
        guard await store.load() == scope.state else { Issue.record("Stale preview was saved"); return }
        let racing = PluginStore(home: f.root, discovery: .init(inventory: { _ in f.inventory }, clock: { f.now }),
                                 beforeReplace: {
            try Data().write(to: f.cache.appendingPathComponent("Thumbnails/new.dat"), options: .withoutOverwriting)
        })
        let current = try await racing.discover(f.app)
        let newDraft = try PluginDraftBuilder(current, selected: [current.folders[0].id], days: 30)
        let tested = try await racing.preview(newDraft.document, app: f.app, in: current.state, source: newDraft)
        await #expect(throws: DiscoveryIssue.changed) {
            try await racing.save(newDraft.document, reviewed: tested, replacing: nil)
        }
        #expect(await store.load() == scope.state)
    }

    @Test func oracleAndColdRelaunch() async throws {
        let f = PaperStudio()
        try f.prepare()
        defer { f.dispose() }
        let store = f.store
        let scope = try await store.discover(f.app)
        let selected = Set(scope.folders.filter(\.canInclude).map(\.id))
        for (age, count, mb) in [(30,7,826), (60,2,134), (68,2,134)] {
            let draft = try PluginDraftBuilder(scope, selected: selected, days: age)
            let document = draft.document
            #expect(document.mode == .standard && document.intelligence == nil)
            #expect(document.rules.map(\.components) == [["RenderPreviews"], ["Thumbnails"]])
            #expect(document.rules.map(\.extensions) == [["render"], ["heic"]])
            #expect(document.rules.allSatisfy { $0.minimumAgeDays == age && $0.root == "userCaches" })
            let json = String(decoding: try document.json(), as: UTF8.self)
            #expect(!["page0", "Recovery", "Staging", "consent", "insight", "generation", f.root.path].contains(where: json.contains))
            let preview = try await store.preview(document, app: f.app, in: scope.state, source: draft)
            let matches = scope.folders.filter { selected.contains($0.id) }.flatMap(\.files)
                .filter { $0.matchesAge(days: age, at: scope.observed) }
            #expect(Set(matches.map(\.url)) == Set(preview.matches.map(\.url)))
            #expect(preview.matches.count == count)
            #expect(preview.matches.reduce(Int64(0)) { $0 + $1.length } == Int64(mb) * 1_000_000)
            if age == 68 {
                #expect(preview.matches.map { $0.url.lastPathComponent }.sorted() == ["page2.heic", "page3.render"])
                _ = try await store.save(document, reviewed: preview, replacing: nil)
            }
        }
        let relaunched = await PluginStore(home: f.root).load()
        let request = ScanRequest(dropped: f.app, now: f.now, confirmedInventory: true)
        func rerun() throws -> ScanSnapshot {
            let resolved = try relaunched.applying(to: .init(visible: [], constraints: []), request: request,
                                                    home: f.root, discovery: Discovery())
            return Review.inventory(request, activity: inactive) { _ in resolved }
        }
        let snapshot = try rerun()
        #expect(snapshot.entries.count == 2)
        #expect(snapshot.entries.allSatisfy { !$0.selectable && !$0.independent && $0.rule.reviewOnly })
        #expect(SelectionState(snapshot).selected.isEmpty)
        let folder = f.cache.appendingPathComponent("Thumbnails")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Nested"), withIntermediateDirectories: false)
        for name in ["Nested/extra.heic", "TestEvidence.heic", "page.ext"] {
            let file = folder.appendingPathComponent(name)
            try Data().write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: file.path)
        }
        #expect(try rerun().entries.map(\.id).sorted() == snapshot.entries.map(\.id).sorted())
        await #expect(throws: DiscoveryIssue.supported) { try await store.discover(f.app) }
    }

    @Test func rejectUnreviewedSelectionAndExpansion() async throws {
        let f = PaperStudio()
        try f.prepare()
        defer { f.dispose() }
        let store = f.store
        let scope = try await store.discover(f.app)
        let selected = Set(scope.folders.filter(\.canInclude).map(\.id))
        #expect(throws: DiscoveryIssue.self) { try PluginDraftBuilder(scope, selected: [], days: 30) }
        #expect(throws: DiscoveryIssue.self) {
            try PluginDraftBuilder(scope, selected: Set(scope.folders.map(\.id)), days: 30)
        }
        let draft = try PluginDraftBuilder(scope, selected: selected, days: 30)
        var expanded = draft.document
        expanded.rules[0].components = ["Staging"]
        expanded.rules[0].extensions = ["dat"]
        await #expect(throws: DiscoveryIssue.selection) {
            try await store.preview(expanded, app: f.app, in: scope.state, source: draft)
        }
        let other = try await store.discover(f.app)
        #expect(throws: DiscoveryIssue.self) { try PluginDraftBuilder(other, selected: selected, days: 30) }
    }

    @Test func invalidateEvenOnSameLengthReplacementOrUnrelatedChange() async throws {
        for kind in 0...3 {
            let f = PaperStudio()
            try f.prepare()
            defer { f.dispose() }
            let store = f.store
            let scope = try await store.discover(f.app)
            let draft = try PluginDraftBuilder(scope, selected: [scope.folders[0].id], days: 30)
            let preview = try await store.preview(draft.document, app: f.app, in: scope.state, source: draft)
            switch kind {
            case 0:
                let file = scope.folders[0].files[0]
                let copy = f.root.appendingPathComponent("replacement")
                try FileManager.default.copyItem(at: file.url, to: copy)
                try FileManager.default.removeItem(at: file.url)
                try FileManager.default.moveItem(at: copy, to: file.url)
            case 1:
                try Data(contentsOf: f.plist).write(to: f.plist, options: .atomic)
            case 2:
                try Data().write(to: f.cache.appendingPathComponent("Thumbnails/new.dat"))
            default:
                _ = try await store.setEnabled(false, id: scope.state.items[0].id, in: scope.state)
            }
            await #expect(throws: (any Error).self) { try await store.save(draft.document, reviewed: preview, replacing: nil) }
            #expect(await store.load().items.allSatisfy { $0.source == .builtin })
        }
    }
}
