import Foundation
import Testing
@testable import ThoroughlyCore

private func website(_ name: String, _ size: Int64, locked: Bool = false) -> Entry {
    let url = URL(fileURLWithPath: "/Sample/Website Cache/Images/" + name)
    let rule = Rule("Safari • Website Cache", "Website Cache", url, "Regenerated",
                    reviewOnly: locked, unit: .independentFile)
    return Entry(rule: rule, bytes: size * 1_000_000, files: 1, modified: nil,
                 block: locked ? "Protected" : nil, fingerprint: Data(), chain: [])
}

@Test func longWildcardPreviewMatchesProjectionAcrossLargeResults() {
    let target = website("header.webp", 1)
    let rows = (0..<10_000).map { website("image-\($0).avif", 1) } + [target]
    let snapshot = ScanSnapshot(ScanRequest(), .complete, entries: rows)
    let rule = ResultExclusion(.path, String(repeating: "*", count: 4091) + ".WEBP")
    #expect(rule.valid)
    let state = SelectionState(snapshot, exclusions: [rule])
    #expect(state.excludedCount == 1)
    #expect(state.preview(rule).map(\.id) == [target.id])
}

@Test func resultExclusionsPreviewEveryGroupAndLockOnlyWholeMatches() throws {
    let a = website("header-background.webp", 84), b = website("photo.avif", 56)
    let snapshot = ScanSnapshot(ScanRequest(), .complete, entries: [a, b])
    let rule = ResultExclusion(.filename, "H*der*.WEBP")
    var state = SelectionState(snapshot, exclusions: [rule])
    #expect(state.visible.map(\.id) == [b.id])
    #expect(state.eligibleBytes == b.bytes)
    state.query = "photo"
    #expect(state.preview(rule).map(\.id) == [a.id])
    #expect(state.preview(.init(.app, a.appName)).count == 2)
    #expect(state.preview(.init(.folder, a.location)).count == 2)
    #expect(state.preview(.init(.folder, String(a.location.dropLast()))).isEmpty)
    #expect(state.preview(.init(.path, "*/Website Cache/*/*.avif")).map(\.id) == [b.id])
    #expect(state.preview(.init(.filename, "***")).count == 2)
    #expect(state.preview(.init(.filename, "H**der***.WEBP")).map(\.id) == [a.id])
    #expect(state.preview(.init(.filename, "photo*oto.avif")).isEmpty)
    #expect(!ResultExclusion(.filename, "images/*").valid)
    #expect(!ResultExclusion(.path, " ").valid)
    state.query = ""
    state.filter = .excluded
    #expect(state.visible.map(\.id) == [a.id])
    state.toggle(a)
    state.toggleVisible(snapshot.entries)
    #expect(state.selected.isEmpty)
    #expect(SelectionPlan(state.snapshot, selecting: [a.id]) == nil)
}

@Test func unicodeCaseEquivalentExclusionsProtectCompilerFolder() throws {
    try Sandbox().run { s in
        let folder = s.root.appendingPathComponent("Studio", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = "Module-ABCDEF12.swiftmodule"
        try Data("generated".utf8).write(to: folder.appendingPathComponent(file))
        let root = Rule("Studio", "Fixtures", folder, "Generated", payload: .compiler)
        let snapshot = ScanSnapshot.build(rules: [root], activity: inactive)
        let baseline = SelectionState(snapshot)
        try #require(baseline.visible.first?.selectable == true)
        // U+017F (long s) folds to s, but lowercasing alone leaves it unchanged.
        for rule in [ResultExclusion(.filename, "*ſwiftmodule"), .init(.path, "*/ſtudio/*"),
                     .init(.filename, "Module-ABCDEF12.ſwiftmodule"), .init(.folder, s.root.path + "/ſtudio")] {
            #expect(baseline.preview(rule).map(\.id) == [root.id])
            var state = SelectionState(snapshot, exclusions: [rule])
            #expect(state.excludedCount == 1)
            state.toggleVisible(state.snapshot.entries)
            #expect(state.selected.isEmpty)
            #expect(SelectionPlan(state.snapshot, selecting: [root.id]) == nil)
        }
    }
}

@Test func exclusionOfChildOrEmptyDirectoryProtectsTheEntireUnit() throws {
    try Sandbox().run { s in
        let root = s.rules[0]
        try FileManager.default.createDirectory(at: root.url.appendingPathComponent("Cache"),
                                                withIntermediateDirectories: false)
        let snapshot = ScanSnapshot.build(rules: s.rules, activity: inactive)
        let baseline = SelectionState(snapshot)
        let entry = try #require(baseline.visible.first { $0.id == root.id })
        #expect(entry.selectable)
        let child = try #require(baseline.children(of: entry).first)
        for rule in [ResultExclusion(.filename, child.url.lastPathComponent), .init(.path, "*/first/cache"),
                     .init(.path, child.url.path), .init(.folder, root.id + "/Cache")] {
            let state = SelectionState(snapshot, exclusions: [rule])
            #expect(baseline.preview(rule).map(\.id) == state.snapshot.entries.filter(\.isExcluded).map(\.id))
            #expect(!state.visible.contains { $0.id == root.id })
            #expect(SelectionPlan(state.snapshot, selecting: [root.id]) == nil)
        }
    }
}

@Test func exactSafariUnitsSurviveProjectionAndConfirmation() throws {
    let a = website("header-background.webp", 84), b = website("product-gallery.avif", 56)
    let c = website("thumbnail-sprite.png", 20), d = website("cookies", 1, locked: true)
    let snapshot = ScanSnapshot(ScanRequest(), .complete, entries: [a, b, c, d])
    var state = SelectionState(snapshot)
    #expect(state.selected.isEmpty)
    state.toggle(a)
    state.toggle(c)
    state.toggle(d)
    for grouping in ReviewGrouping.allCases {
        state.grouping = grouping
        #expect(state.sections.flatMap(\.groups).flatMap(\.rows).count == 4)
        #expect(state.selectedBytes == 104_000_000)
        #expect(state.mark(for: state.visible) == .mixed)
    }
    state.query = "header"
    #expect(state.foundBytes == 161_000_000 && state.eligibleBytes == 160_000_000)
    #expect(state.visible.count(where: state.canChoose) == 1)
    #expect(state.hiddenCount == 1)
    state.toggleVisible(state.visible)
    #expect(state.selected == [c.id])
    state.toggleVisible([a, b, c, d])
    state.freeze()
    let first = try #require(state.plan)
    #expect(first.entries.map(\.id) == [a.id, c.id])
    state.cancel()
    #expect(state.consume(first.id) == nil)
    state.freeze()
    let second = try #require(state.plan)
    state.remove(c)
    #expect(state.consume(second.id) == nil)
    let final = try #require(state.plan)
    #expect(state.consume(final.id)?.entries.map(\.id) == [a.id])
    #expect(state.consume(final.id) == nil)
    #expect(state.selected.isEmpty)
    state = SelectionState(ScanSnapshot(ScanRequest(), .complete, entries: [a]))
    #expect(state.consume(first.id) == nil)
}

@Test func incompleteCoverageForbidsGroupSelectionAndStaleIntent() throws {
    let a = website("one", 1), b = website("two", 2)
    var state = SelectionState(ScanSnapshot(ScanRequest(), .partial([.denied]), entries: [a, b]))
    state.toggleVisible(state.visible)
    #expect(state.selected.isEmpty)
    state.toggle(a)
    #expect(state.selected == [a.id])
    state.freeze()
    let old = try #require(state.plan)
    state.remove(a)
    #expect(state.plan == nil)
    #expect(state.consume(old.id) == nil)
}

@Test func exactGrantRejectsWrongFolderAndStaleIdentity() throws {
    try Sandbox().run { s in
        let url = s.rules[0].url
        let target = try #require(InspectionTarget(url))
        #expect(target.accepts(url))
        #expect(!target.accepts(url.deletingLastPathComponent()))
        #expect(!target.accepts(s.rules[1].url))
        let old = s.root.appendingPathComponent("old")
        try FileManager.default.moveItem(at: url, to: old)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: old)
        #expect(!target.accepts(url))
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        #expect(!target.accepts(url))
    }
}

@Test func scopedScanRetainsVetoesAndExcludesUnrelatedTargets() throws {
    try Sandbox().run { s in
        let folder = s.rules[0]
        let target = try #require(InspectionTarget(folder.url))
        let request = ScanRequest(inspection: target)
        let snapshot = ScanSnapshot.build(rules: s.rules, activity: inactive, request: request)
        #expect(snapshot.entries.map(\.id) == [folder.id])
        let state = SelectionState(snapshot)
        let entry = try #require(state.visible.first)
        let child = try #require(state.children(of: entry).first)
        #expect(SelectionPlan(snapshot, selecting: [child.url.path]) == nil)
        let veto = Rule("Excluded", "Fixtures", child.url, "Protected", reviewOnly: true)
        let overlap = ScanSnapshot.build(rules: s.rules, activity: inactive, constraints: [veto], request: request)
        #expect(overlap.entries.first?.accessState == .protected)
        #expect(SelectionPlan(overlap, selecting: [folder.id]) == nil)
        let denied = ScanSnapshot.build(rules: s.rules, activity: inactive,
            discovery: Discovery(permits: { $0 != folder.url }))
        let blocked = try #require(denied.entries.first { $0.id == folder.id })
        #expect(blocked.accessState == .needed && !blocked.selectable)
        #expect(blocked.inspectionTarget?.accepts(folder.url) == true)
        let granted = try #require(blocked.inspectionTarget)
        let excluded = SelectionState(denied, exclusions: [.init(.folder, folder.id)])
        #expect(excluded.snapshot.entries.first { $0.id == folder.id }?.inspectionTarget == nil)
        let scoped = Review.inventory(ScanRequest(inspection: granted), activity: inactive) { _ in
            Issue.record("A grant must not enumerate unrelated roots")
            return RuleResolver(visible: [], constraints: [])
        }
        #expect(scoped.entries.map(\.id) == [folder.id])
        #expect(scoped.entries.first?.selectable == true)
        let unpinned = Review.inventory(request, activity: inactive) { _ in
            Issue.record("An unpinned grant must fail closed")
            return RuleResolver(visible: [], constraints: [])
        }
        #expect(unpinned.coverage == .failed(.denied))
        let busy = ScanSnapshot.build(rules: s.rules, activity: Activity(files: [child.url.path], processes: []),
            discovery: Discovery(permits: { $0 != folder.url }))
        let active = try #require(busy.entries.first { $0.id == folder.id })
        #expect(active.accessState == .inUse && active.inspectionTarget == nil)
    }
}

@Test func selectAllPreservesHiddenAndFrozenChoices() throws {
    let a = website("first.webp", 1), b = website("second.webp", 2)
    let rows = [a, b, website("locked.webp", 3, locked: true), website("excluded.webp", 4)]
    let snapshot = ScanSnapshot(ScanRequest(), .complete, entries: rows)
    var state = SelectionState(snapshot, exclusions: [.init(.filename, "excluded.webp")])
    state.query = "first"
    state.selectAllVisible()
    state.selectAllVisible()
    #expect(state.selected == [a.id])
    state.query = "second"
    state.selectAllVisible()
    #expect(state.hiddenCount == 1)
    state.query = ""
    state.selectAllVisible()
    state.filter = .excluded
    state.selectAllVisible()
    #expect(state.selected == [a.id, b.id])
    state.filter = .all
    state.toggle(b)
    let frozen = state.freeze()
    let plan = try #require(frozen)
    state.selectAllVisible()
    #expect(state.selected == [a.id] && state.plan?.id == plan.id)
    var partial = SelectionState(ScanSnapshot(ScanRequest(), .partial([.budget]), entries: rows))
    partial.selectAllVisible()
    #expect(partial.selected.isEmpty)
}

@Test func childSearchCannotPromoteAFileToWholeFolderConsent() throws {
    try Sandbox().run { s in
        var state = SelectionState(ScanSnapshot.build(rules: s.rules, activity: inactive))
        let row = try #require(state.visible.first)
        let file = try #require(state.children(of: row).first)
        state.query = file.url.lastPathComponent.uppercased()
        #expect(state.visible.contains { $0.id == row.id })
        state.query = file.url.path
        #expect(state.visible.map(\.id) == [row.id])
        #expect(state.visibleChildren(of: row).map(\.url) == [file.url])
        #expect(!state.canChoose(row))
        state.selectAllVisible()
        #expect(state.selected.isEmpty)
        state.toggle(row)
        #expect(state.selected.isEmpty)
        state.toggleVisible(state.visible)
        #expect(state.selected.isEmpty)
        state.query = row.id
        state.toggle(row)
        state.query = file.url.path
        state.toggleVisible(state.visible)
        #expect(state.hiddenCount == 1)
        #expect(state.freeze()?.entries.map(\.id) == [row.id])
    }
}

@Test func aDropAloneNeverStartsDiscovery() throws {
    try Sandbox().run { s in
        let folder = s.rules[0].url.deletingLastPathComponent()
        let pending = Review.inventory(ScanRequest(dropped: folder), activity: inactive) { _ in
            Issue.record("A drop is only a suggested filter")
            return RuleResolver(visible: [], constraints: [])
        }
        #expect(pending.coverage == .failed(.denied))
        #expect(pending.entries.isEmpty)
    }
}

@Test func aDropFiltersOnlyExistingRules() throws {
    try Sandbox().run { s in
        let root = s.rules[0].url
        let cache = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false)
        try Data("sample".utf8).write(to: cache.appendingPathComponent(fixtureCacheFile))
        let rule = Rule("Demo", "Fixture", cache, "Generated")
        let request = ScanRequest(dropped: root, confirmedInventory: true)
        let scoped = Review.inventory(request, activity: inactive) { _ in
            RuleResolver(visible: [rule, s.rules[1]], constraints: [])
        }
        #expect(scoped.entries.map(\.id) == [cache.path])
        let veto = Rule("Excluded", "Fixtures", root, "Protected", reviewOnly: true)
        let locked = Review.inventory(request, activity: inactive) { _ in
            RuleResolver(visible: [rule], constraints: [veto])
        }
        #expect(locked.entries.first?.selectable == false)
        #expect(!rule.matches(drop: cache))
        let app = root.appendingPathComponent("Steam.app/Contents")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "local.unrelated"],
            format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        let fake = Rule("Steam • Cache", "Apps", cache, "Generated")
        #expect(!fake.matches(drop: app.deletingLastPathComponent()))
    }
}
