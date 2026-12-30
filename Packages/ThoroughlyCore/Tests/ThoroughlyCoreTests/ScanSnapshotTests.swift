import Foundation
import Testing
@testable import ThoroughlyCore

@Test func mobileBuildWorkspacesRemainInspectionOnlyAndKeepDisabledVetoes() async throws {
    let sandbox = Sandbox()
    let home = sandbox.root
    let fm = FileManager.default
    defer { try? fm.removeItem(at: home) }
    let base = home.appendingPathComponent("Library/Developer/MobileBuildMCP/workspaces")
    let workspace = base.appendingPathComponent("Demo-0123456789ab")
    let derived = workspace.appendingPathComponent("DerivedData")
    let project = derived.appendingPathComponent("Canvas-abcdef012345")
    let target = home.appendingPathComponent("Library/Caches/Codex/Default/Cache/Cache_Data")
    try fm.createDirectory(at: target, withIntermediateDirectories: true)
    try Data().write(to: target.appendingPathComponent("data_0"))
    for root in [workspace, derived, project, derived.appendingPathComponent("Unverified"),
                 workspace.appendingPathComponent("test-products/Other-abcdef012345"),
                 base.appendingPathComponent("Unverified-abc/DerivedData")] {
        for name in ["Build", "Logs", "Index.noindex"] {
            try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data().write(to: root.appendingPathComponent("info.plist"))
        try Data().write(to: root.appendingPathComponent("Index.noindex/Fixture-ABCD1234.pcm"))
    }
    let link = project.appendingPathComponent("ModuleCache.noindex")
    try fm.createSymbolicLink(at: link, withDestinationURL: target)
    let tmp = home.appendingPathComponent("tmp")
    let store = PluginStore(home: home)
    let enabled = await store.load()
    let request = ScanRequest()
    let resolver = RuleResolver.resolve(mode: .caches, discovery: Discovery(), home: home, tmp: tmp, inventory: AppInventory())
    let roots = resolver.visible.compactMap(\.buildRoot)
    #expect(roots.count == 15 && Set(roots.map(\.path)) == [workspace.path, derived.path, project.path])
    let index = try #require(resolver.visible.first { $0.id == project.path + "/Index.noindex" })
    let snapshot = ScanSnapshot.build(rules: [index], activity: inactive)
    let row = try #require(SelectionState(snapshot).visible.first)
    #expect(row.appName == "MobileBuildMCP" && row.isBuildWorkspace && !row.selectable)
    #expect(throws: Check.unsafe) { try Review.authorize(row, activity: inactive) }
    #expect(SelectionState(snapshot, exclusions: [.init(.app, "Xcode")]).visible.isEmpty)
    let disabled = try await store.setEnabled(false, id: BuiltinCatalog.workspaceID, in: enabled)
    for dispatch in [true, false] {
        let filtered = try disabled.applying(to: resolver, request: request, home: home,
                                             discovery: Discovery(), dispatch: dispatch)
        #expect(!filtered.visible.contains { $0.buildRoot != nil })
        #expect(filtered.constraints.contains { $0.id == link.path })
        let codex = try #require(filtered.visible.first { $0.id == target.path })
        #expect(!EligibilityPolicy.permits(codex, among: filtered.visible + filtered.constraints))
    }
}

@Test(arguments: [true, false], ["workspaceLink", "derivedLink", "denied"])
func uncertainNestedWorkspaceRevokesFinalMove(enabled: Bool, fault: String) async throws {
    let sandbox = Sandbox()
    let home = sandbox.root
    let fm = FileManager.default
    defer { try? fm.removeItem(at: home) }
    let workspace = home.appendingPathComponent("Library/Developer/MobileBuildMCP/workspaces/Demo-0123456789ab")
    let derived = workspace.appendingPathComponent("DerivedData")
    let target = home.appendingPathComponent("Library/Caches/Codex/Default/Cache/Cache_Data")
    for url in [workspace, target] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
    try Data().write(to: target.appendingPathComponent("data_0"))
    let store = PluginStore(home: home)
    let initial = await store.load()
    let policy = enabled ? initial : try await store.setEnabled(false, id: BuiltinCatalog.workspaceID, in: initial)
    var late = false
    func resolve(dispatch: Bool) throws -> RuleResolver {
        let denied = late && fault == "denied"
        let discovery = Discovery(permits: { !denied || $0.path != derived.path })
        let base = RuleResolver.resolve(mode: .caches, discovery: discovery, home: home,
                                        tmp: home.appendingPathComponent("tmp"), inventory: AppInventory())
        #expect((discovery.aliasFailure != nil) == late)
        return try policy.applying(to: base, request: ScanRequest(), home: home,
                                   discovery: discovery, dispatch: dispatch)
    }
    let rule = try #require(try resolve(dispatch: false).visible.first { $0.id == target.path })
    let row = try Review.inspect(rule, activity: inactive)
    try #require(row.selectable)
    let receipt = try TrashCoordinator(journal: sandbox.journal, rules: { _ in
        guard let policy = try? resolve(dispatch: true) else { Issue.record("Lost policy"); return [] }
        return policy.visible + policy.constraints
    }, activity: { inactive }, beforeFinalCheck: {
        let project = derived.appendingPathComponent("Canvas-abcdef012345")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: project.appendingPathComponent("ModuleCache.noindex"), withDestinationURL: target)
        if fault != "denied" {
            let original = fault == "workspaceLink" ? workspace : derived
            let relocated = home.appendingPathComponent("Relocated")
            try fm.moveItem(at: original, to: relocated)
            try fm.createSymbolicLink(at: original, withDestinationURL: relocated)
        }
        late = true
    }) { _ in Issue.record("Hidden workspace alias reached move adapter"); return nil }.run([row])
    #expect(late && receipt.items.first?.state == .skipped)
    let rescanned = try resolve(dispatch: false)
    #expect(rescanned.visible.first { $0.id == target.path }?.reviewOnly == true)
}

@Test func existingCatalogIsAnExactAllowlist() throws {
    try Sandbox().run { s in
        let fm = FileManager.default
        let work = "Library/Developer/MobileBuildMCP/workspaces/Canvas-fixture"
        let recognized = [work, "Library/Developer/MobileBuildMCP/workspaces/Sketch-123"]
        for name in recognized + ["Canvas-RepeatReset-DD", "CanvasUnrelated", work + "-RepeatReset", work + "-repeatreset", "Canvas-test-DD", "Other/DerivedData"] {
            let root = s.root.appendingPathComponent(name)
            try fm.createDirectory(at: root.appendingPathComponent("Build"), withIntermediateDirectories: true)
            try Data().write(to: root.appendingPathComponent("info.plist"))
        }
        for version in ["8.10.2", "current"] {
            try fm.createDirectory(at: s.root.appendingPathComponent(".gradle/caches/" + version), withIntermediateDirectories: true)
        }
        let rules = Catalog.rules(home: s.root, tmp: s.root)
        var paths = [".npm/_cacache", ".npm/_npx", "Library/Caches/Homebrew/downloads", "Library/Caches/pip/http-v2",
                     ".gradle/caches/jars-9", ".gradle/caches/8.10.2/transforms", ".gradle/caches/8.10.2/generated-gradle-jars", ".cache/uv"]
        paths += ["Cache", "Code Cache"].map { "Library/Caches/Steam/config/htmlcache/Default/" + $0 }
        paths += ["download-api/downloads", "downloaded_artifacts", "downloaded-code-cache", "cef_cache"].map { "Library/Caches/JetBrains/Air/" + $0 }
        paths += ["Cache/Cache_Data", "Code Cache/js"].map { "Library/Caches/Codex/Default/" + $0 }
        let shared = ["SDKExplicitPrecompiledModules", "ModuleCache.noindex", "SDKStatCaches.noindex"]
        paths += shared.map { "Library/Developer/Xcode/DerivedData/" + $0 }
        for name in recognized {
            paths += (shared + ["Index.noindex", "CompilationCache.noindex"]).map { name + "/" + $0 }
        }
        let extensions = try JSONDecoder().decode([ManagerCapabilityTests.Fixture].self,
            from: Data(contentsOf: plugins.appending(path: "fixtures/v3/acceptance.json")))
        paths += extensions.map(\.path)
        #expect(rules.map(\.id).sorted() == paths.map { s.root.path + "/" + $0 }.sorted())
        let locked = rules.filter { $0.buildRoot == nil && $0.reviewOnly }
        #expect(locked.filter { $0.packageManager?.additive != true }.map(\.title) == ["uv packages"])
        #expect(locked.compactMap { $0.packageManager?.additive == true ? $0.packageManager?.ruleID : nil } == extensions.map(\.id))
        #expect(rules.filter { $0.buildRoot != nil }.allSatisfy { $0.reviewOnly })
    }
}

@Test(arguments: ["screenshot.png", "CoreSimulator", ".env", "settings.plist", "personal.unknown", "data", "settings.cache", "credentials.cache",
                  "LocalHistory", "Evidence.xcresult", "plugins", "report.log", "backup.zip", "credentials"])
func protectsEvidenceAndUnrecognizedData(_ name: String) throws {
    try Sandbox().run { s in
        let rule = s.rules[0]
        try Data().write(to: rule.url.appendingPathComponent(name))
        #expect((try? Review.inspect(rule, activity: inactive).block) != nil)
    }
}

@Test(arguments: [0, 1])
func combinedScanUsesTheWholeTraversalBudget(larger: Int) throws {
    try Sandbox().run { s in
        var rules = s.rules
        rules[1] = Rule("Missing", "Leftovers", rules[1].url, "Generated", finding: "Missing app")
        for letter in ["b", "c"] {
            let name = String(repeating: letter, count: 32) + ".cache"
            try Data("test".utf8).write(to: rules[larger].url.appendingPathComponent(name))
        }
        // Two roots and four files. Either section can require four of the six visits.
        func scan(_ limit: Int) -> ScanSnapshot {
            ScanSnapshot.build(rules: rules, activity: inactive, discovery: Discovery(limit: limit),
                               request: ScanRequest(mode: .combined))
        }
        let complete = scan(6)
        #expect(complete.coverage == .complete)
        #expect(complete.findings.count == 4)
        let partial = scan(5)
        #expect(partial.coverage == .partial([.budget]))
        #expect(!partial.canSelectAll)
    }
}

@Test(arguments: [true, false])
func combinedBudgetIsolatesSections(deepLeftover: Bool) throws {
    try Sandbox().run { s in
        var path = s.rules[0].url
        for _ in 0..<33 { path.appendPathComponent("nested") }
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        var rules = s.rules
        let i = deepLeftover ? 0 : 1
        rules[i] = Rule("Missing", "Leftovers", rules[i].url, "Generated", finding: "Missing app")
        let snapshot = ScanSnapshot.build(rules: rules, activity: inactive, request: ScanRequest(mode: .combined))
        #expect(snapshot.coverage == .partial([.budget]))
        #expect(!snapshot.canSelectAll)
        #expect(snapshot.entries.contains { $0.rule == rules[1] && $0.files == 1 })
    }
}

@Test func overlappingParentsAliasesAndVersionsHaveOneAllocation() throws {
    try Sandbox().run { s in
        let parent = Rule("Parent", "Tests", s.root, "Protected", reviewOnly: true)
        let child = s.rules[0]
        let other = Rule("Older", "Leftovers", child.url, "Older version", reviewOnly: true)
        let baseline = try s.entries().reduce(Int64(0)) { $0 + $1.bytes }
        let scan = ScanSnapshot.build(rules: [child, child, other, parent], activity: inactive)
        #expect(scan.findings.count == 2)
        #expect(scan.findings.contains { $0.matches == [parent, child, other] })
        #expect(scan.entries.allSatisfy { $0.block != nil })
        #expect(scan.totals(selecting: [child.id]) == .init(found: baseline, eligible: 0, selected: 0))
        #expect(scan.entries.reduce(0) { $0 + $1.bytes } == baseline)
        for view in [ScanSnapshot.Grouping.app, .type, .location] {
            let rows = scan.grouped(by: view).values.flatMap { $0 }
            #expect(rows.reduce(0) { $0 + $1.leaf.allocated } == baseline)
            #expect(rows.allSatisfy { $0.status.reason != nil })
        }
        let alias = s.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: child.url)
        let link = Rule("Alias", "Tests", alias, "Unsafe", reviewOnly: true)
        let result = ScanSnapshot.build(rules: [child, link], activity: inactive)
        #expect(result.findings.count == 1 && !result.canSelectAll)
        #expect(result.entries.allSatisfy { $0.block != nil })
    }
}

@Test func hardLinksAreProtectedAndCountedOnce() throws {
    try Sandbox().run { s in
        let first = s.rules[0].url.appendingPathComponent(fixtureCacheFile)
        let second = s.rules[1].url.appendingPathComponent(fixtureCacheFile)
        try FileManager.default.removeItem(at: second)
        try FileManager.default.linkItem(at: first, to: second)
        let scan = ScanSnapshot.build(rules: s.rules, activity: inactive)
        #expect(scan.findings.count == 1 && scan.findings.first?.matches.count == 2)
        #expect(scan.entries.allSatisfy { $0.block != nil })
        #expect(scan.totals(selecting: []).found == scan.findings.first?.leaf.allocated)
    }
}

@Test func allocatedTotalsSeparateSelectionFromEligibility() throws {
    try Sandbox().run { s in
        let scan = ScanSnapshot.build(rules: s.rules + s.rules, activity: inactive)
        let one = try s.entries()[0].bytes
        let both = scan.entries.reduce(0) { $0 + $1.bytes }
        #expect(scan.entries.count == 2 && scan.coverage == .complete)
        #expect(scan.totals(selecting: [s.rules[0].id]) == .init(found: both, eligible: both, selected: one))
        let unknown = ScanSnapshot.build(rules: s.rules, activity: nil)
        #expect(unknown.coverage == .partial([.activity]))
        #expect(unknown.entries.allSatisfy { $0.block != nil })
    }
}

@Test func workspaceRootBuildAndLogsEachEnforce72Hours() throws {
    try Sandbox().run { s in
        let fm = FileManager.default
        let rule = Rule("ModuleCache.noindex", "Xcode", s.rules[0].url, "Generated", buildRoot: s.root)
        let paths = [s.root, s.root.appendingPathComponent("Build"), s.root.appendingPathComponent("Logs")]
        for path in paths.dropFirst() { try fm.createDirectory(at: path, withIntermediateDirectories: false) }
        let threshold = Date(timeIntervalSince1970: 2_000_000_000)
        let cutoff = threshold.addingTimeInterval(-72 * 3600)
        for path in paths + [rule.url, rule.url.appendingPathComponent(fixtureCacheFile)] {
            try fm.setAttributes([.modificationDate: cutoff], ofItemAtPath: path.path)
        }
        #expect(try Review.inspect(rule, activity: inactive, now: threshold).block == nil)
        for path in paths {
            try fm.setAttributes([.modificationDate: cutoff.addingTimeInterval(1)], ofItemAtPath: path.path)
            #expect(try Review.inspect(rule, activity: inactive, now: threshold).block != nil)
            try fm.setAttributes([.modificationDate: cutoff], ofItemAtPath: path.path)
        }
    }
}

@Test(arguments: ["Evidence", "Test Results", "Build Logs", "Logs.old", "Unsorted",
                  "Credential Store", "Local History.old", "Screenshots", "user settings"])
func protectedAncestorVetoesGeneratedLeaf(_ path: String) throws {
    try Sandbox().run { s in
        let rule = s.rules[0]
        let file = rule.url.appendingPathComponent(path).appendingPathComponent(fixtureCacheFile)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
        let snapshot = ScanSnapshot.build(rules: [rule], activity: inactive)
        #expect(snapshot.entries.first?.block != nil)
        let receipt = try TrashCoordinator(journal: s.journal, rules: { _ in [rule] }, activity: { inactive }) { _ in
            Issue.record("Protected subtree dispatched"); return nil
        }.run(snapshot.entries)
        #expect(receipt.items.first?.state == .skipped)
    }
}

@Test(arguments: ["api_key.cache", "id_rsa.cache", "notes.cache", "index.cache"])
func extensionAloneNeverAuthorizes(_ filename: String) throws {
    try Sandbox().run { s in
        let rule = s.rules[0]
        let dir = rule.url.appendingPathComponent("cache")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        try Data().write(to: dir.appendingPathComponent(filename))
        let row = try Review.inspect(rule, activity: inactive)
        #expect(row.block != nil)
        let receipt = try TrashCoordinator(journal: s.journal, rules: { _ in [rule] }, activity: { inactive }) { _ in
            Issue.record("Unrecognized payload dispatched"); return nil
        }.run([row])
        #expect(receipt.items.first?.state == .skipped)
    }
}

@Test func excludedLocationsKeepSafetyBoundariesAndRespectPathComponents() throws {
    try Sandbox().run { s in
        let fm = FileManager.default
        let root = s.root.appendingPathComponent(".npm")
        let child = root.appendingPathComponent("generated")
        let lookalike = s.root.appendingPathComponent(".npm-other")
        for url in [child, lookalike] {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: url.appendingPathComponent(fixtureCacheFile))
        }
        let alias = s.root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: child)
        let rows = [root, child, alias, lookalike].map { Rule("Sample", "Tests", $0, "Generated") }
        for mode in [ScanRequest.Mode.caches, .leftovers, .combined] {
            let request = ScanRequest(mode: mode, excludedLocations: [ScanLocation(rawValue: ".npm")!])
            let scan = ScanSnapshot.build(rules: rows, activity: inactive, request: request, home: s.root)
            #expect(scan.entries.map(\.id) == [lookalike.path])
            #expect(scan.entries.first?.selectable == true)
            #expect(scan.findings.count == 1)
            let ancestor = Rule("Parent", "Tests", s.root, "Keep", reviewOnly: true)
            let locked = ScanSnapshot.build(rules: rows + [ancestor], activity: inactive, request: request, home: s.root)
            #expect(locked.entries.map(\.id) == [lookalike.path])
            #expect(locked.entries.first?.selectable == false)
        }
    }
}

@Test func exclusionDoesNotDisappearThroughAnInspectionGrant() throws {
    try Sandbox().run { s in
        let rule = s.rules[0]
        let scope = InspectionTarget.Scope(rule: rule, boundaries: .init([rule]), dropped: nil, mode: .caches)
        let grant = try #require(InspectionTarget(rule.url, scope: scope))
        let widened = Review.inventory(ScanRequest(mode: .combined, inspection: grant), activity: inactive) { _ in
            Issue.record("Mismatched grant triggered discovery")
            return .init(visible: [], constraints: [])
        }
        #expect(widened.coverage == .failed(.denied) && widened.entries.isEmpty)
        let request = ScanRequest(inspection: grant, excludedLocations: [ScanLocation(rawValue: ".gradle")!])
        let result = Review.inventory(request, activity: inactive) { _ in
            Issue.record("Unexpected full scan")
            return .init(visible: [], constraints: [])
        }
        #expect(result.entries.isEmpty && result.warning != nil)
    }
}
