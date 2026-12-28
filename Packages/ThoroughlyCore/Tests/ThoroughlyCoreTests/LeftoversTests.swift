import Foundation
import Testing
@testable import ThoroughlyCore

private let quiet = Activity(files: [], processes: [])

private func library(_ body: (URL) throws -> Void) throws {
    let fm = FileManager.default
    let home = fixtureParent.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: home) }
    try body(home)
}

private func make(_ home: URL, _ relative: String, age: Int = 50) throws {
    let fm = FileManager.default
    let file = home.appendingPathComponent("Library/" + relative)
    let parent = file.deletingLastPathComponent()
    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
    try Data("fixture".utf8).write(to: file)
    let date = Date().addingTimeInterval(Double(-age) * 86400)
    for p in [file, parent] {
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: p.path)
    }
}

@Test func combinedScanSharesSelectionAndSeparatesMissingApps() throws {
    try library { home in
        try make(home, "Caches/Codex/Default/Cache/Cache_Data/data_0")
        try make(home, "Caches/org.demo.Old/\(fixtureCacheFile)")
        try make(home, "Caches/org.sample.Studio/1.0/\(fixtureCacheFile)")
        let inventory = AppInventory(installed: ["org.sample.studio"], versions: ["org.sample.studio": ["2.0"]])
        let request = ScanRequest(mode: .combined)
        let snapshot = Review.inventory(request, activity: quiet) { discovery in
            RuleResolver.resolve(mode: request.mode, discovery: discovery, home: home, tmp: home, inventory: inventory)
        }
        var state = SelectionState(snapshot)
        #expect(state.selected.isEmpty)
        let old = try #require(snapshot.entries.first { $0.rule.title == "org.demo.Old" })
        #expect(old.matchConfidence == .limited)
        state.toggle(old)
        for grouping in [ReviewGrouping.app, .type, .location] {
            state.grouping = grouping
            let sections = state.sections
            #expect(sections.map(\.id) == [.caches, .leftovers])
            #expect(sections.last?.groups.flatMap(\.rows).map(\.id) == [old.id])
            #expect(sections.first?.groups.flatMap(\.rows).count == 2)
            #expect(sections.reduce(Int64(0)) { $0 + $1.bytes } == state.foundBytes)
        }
        state.query = "Codex"
        #expect(state.sections.map(\.id) == [.caches])
        #expect(state.selected == [old.id])
    }
}

@Test func missingAppCacheRequiresAgeAndRecheck() throws {
    try library { home in
        try make(home, "Caches/org.demo.Old/\(fixtureCacheFile)")
        try make(home, "Caches/org.other.New/\(fixtureCacheFile)", age: 2)
        try make(home, "Caches/com.apple.System/item")
        try make(home, "Caches/com.prgrnnr.Sample/\(fixtureCacheFile)")
        try make(home, "Caches/unidentified/item")
        let rules = Leftovers.rules(home: home, inventory: AppInventory())
        #expect(rules.count == 2)
        let old = try #require(rules.first { $0.title == "org.demo.Old" })
        let new = try #require(rules.first { $0.title == "org.other.New" })
        let candidate = try Review.inspect(old, activity: quiet)
        #expect(candidate.block == nil)
        #expect(try Review.inspect(new, activity: quiet).block != nil)
        var inventory = AppInventory()
        inventory.installed.insert("org.demo.old")
        #expect(!Leftovers.rules(home: home, inventory: inventory).contains(old))
        let active = Activity(files: [old.id + "/\(fixtureCacheFile)"], processes: [])
        #expect(throws: Check.self) {
            try Review.authorize(candidate, activity: active)
        }
    }
}

@Test func settingsAndAmbiguousMatchesRemainLocked() throws {
    try library { home in
        for file in ["Application Support/org.demo.Tool/profile", "Logs/org.demo.Tool/events",
                     "Preferences/org.demo.Tool.plist", "Saved Application State/org.demo.Tool.savedState/info",
                     "Caches/org.demo.HelperTool/index", "Caches/org.another.Tool/index"] {
            try make(home, file)
        }
        let index = AppInventory(installed: ["org.another.related"])
        let rules = Leftovers.rules(home: home, inventory: index)
        #expect(rules.count == 6)
        for rule in rules {
            let row = try Review.inspect(rule, activity: quiet)
            #expect(row.block != nil && rule.reviewOnly)
            #expect(throws: Check.self) {
                try Review.authorize(row, activity: quiet)
            }
        }
    }
}

@Test func protectIncompleteInventoryAndEvidence() throws {
    try library { home in
        try make(home, "Caches/org.demo.Tester/results.sqlite")
        try make(home, "Caches/org.demo.Old/data")
        let incomplete = Leftovers.rules(home: home, inventory: AppInventory(complete: false))
        #expect(incomplete.count == 2 && incomplete.allSatisfy(\.reviewOnly))
        let rule = try #require(Leftovers.rules(home: home, inventory: AppInventory()).first { $0.title == "org.demo.Tester" })
        #expect(try Review.inspect(rule, activity: quiet).block != nil)
    }
}

@Test func comparesNumericVersionsAndKeepsInstalledCopies() throws {
    try library { home in
        for v in ["1.9", "1.10.0", "1.11", "unknown"] {
            try make(home, "Caches/com.example.Editor/" + v + "/blob")
        }
        var index = AppInventory(installed: ["com.example.editor"], versions: ["com.example.editor": ["1.10"]])
        let rules = Leftovers.rules(home: home, inventory: index)
        #expect(rules.map(\.url.lastPathComponent) == ["1.9"])
        index.versions["com.example.editor"]?.insert("1.9")
        #expect(Leftovers.rules(home: home, inventory: index).isEmpty)
    }
}

@Test func jetBrainsKeepsOtherProductsHistoryAndMigrationData() throws {
    try library { home in
        for file in ["Application Support/JetBrains/IntelliJIdea2026.2/plugins/example.jar",
                     "Caches/JetBrains/IntelliJIdea2026.2/LocalHistory/content",
                     "Caches/JetBrains/IntelliJIdea2026.3/file",
                     "Caches/JetBrains/IntelliJIdea2025.3/file", "Caches/JetBrains/PyCharm2024.1/item"] {
            try make(home, file)
        }
        let index = AppInventory(products: ["IntelliJIdea2026.3"])
        let rules = Leftovers.rules(home: home, inventory: index)
        #expect(rules.count == 3)
        #expect(rules.filter { !$0.reviewOnly }.map(\.title) == ["IntelliJIdea2025.3"])
    }
}

@Test func exactAgeFloorAndReinstallationBeforeMove() throws {
    try library { home in
        try make(home, "Caches/org.demo.Old/\(fixtureCacheFile)")
        let rule = try #require(Leftovers.rules(home: home, inventory: AppInventory()).first)
        let entry = try Review.inspect(rule, activity: quiet)
        let threshold = try #require(entry.modified).addingTimeInterval(Leftovers.minimumAge)
        for delta in [-1.0, 0, 1] {
            let row = try Review.inspect(rule, activity: quiet, now: threshold.addingTimeInterval(delta))
            #expect((row.block == nil) == (delta >= 0))
        }
        var index = AppInventory()
        let c = TrashCoordinator(journal: MoveJournal(directory: home.appendingPathComponent("journal")),
            rules: { _ in Leftovers.rules(home: home, inventory: index) }, activity: { quiet },
            beforeFinalCheck: { index.installed.insert("org.demo.old") }) { _ in
            Issue.record("Reinstalled app reached adapter"); return nil
        }
        #expect(try c.run([entry]).items[0].state == .skipped)
    }
}

@Test func inventoryUncertaintyIsNotAbsence() throws {
    try library { home in
        try make(home, "Caches/org.demo.Editor/9.0/blob")
        try make(home, "Caches/org.demo.Helper/item")
        try make(home, "Caches/noID/item")
        let id = "org.demo.editor"
        for signal in ["running", "missingID", "disconnected", "registered", "unreadable"] {
            var index = AppInventory()
            switch signal {
            case "running": index.recordRunning(id)
            case "registered": index.recordRegistered(id, url: home.appendingPathComponent("Unknown.app"))
            case "missingID": index.record(home.appendingPathComponent("Missing.app"))
            case "disconnected": index.recordRegistered(id, url: home.appendingPathComponent("Offline/App.app"))
            default: index.complete = false
            }
            let rules = Leftovers.rules(home: home, inventory: index)
            #expect(!rules.isEmpty && rules.allSatisfy(\.reviewOnly))
            #expect(!rules.contains { $0.title == "noID" })
        }
        var index = AppInventory(installed: [id], versions: [id: ["10.0"]])
        let rules = Leftovers.rules(home: home, inventory: index)
        #expect(rules.contains { $0.title.hasSuffix("9.0") && !$0.reviewOnly })
        index.recordRunning(id)
        #expect(Leftovers.rules(home: home, inventory: index).allSatisfy { $0.reviewOnly })
    }
}

@Test func jetBrainsMetadataAndAirCrossModeConstraints() throws {
    try library { home in
        let fm = FileManager.default
        let app = home.appendingPathComponent("Air.app")
        let metadata = app.appendingPathComponent("Contents/Resources/product-info.json")
        try fm.createDirectory(at: metadata.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList:
            ["CFBundleIdentifier": "com.jetbrains.air", "CFBundleShortVersionString": "10.0"], format: .xml, options: 0)
        try data.write(to: app.appendingPathComponent("Contents/Info.plist"))
        var incomplete = AppInventory()
        incomplete.record(app)
        #expect(!incomplete.complete)
        try Data(#"{"dataDirectoryName":"Air2026.2"}"#.utf8).write(to: metadata)
        var verified = AppInventory()
        verified.recordRegistered("com.jetbrains.air", url: app)
        #expect(verified.complete && verified.products.contains("Air2026.2"))
        try make(home, "Caches/JetBrains/Air/cef_cache/data_0")
        func resolve(_ index: AppInventory) -> RuleResolver {
            RuleResolver.resolve(mode: .caches, discovery: Discovery(), home: home, tmp: home, inventory: index)
        }
        let known = resolve(verified)
        let row = try #require(ScanSnapshot.build(rules: known.visible, activity: quiet,
                                                   constraints: known.constraints).entries.first)
        #expect(row.block == nil)
        for index in [incomplete, AppInventory()] {
            let missing = resolve(index)
            let scan = ScanSnapshot.build(rules: missing.visible, activity: quiet, constraints: missing.constraints)
            #expect(scan.findings.first?.matches.count == 2)
            #expect(scan.entries.first?.block != nil)
            #expect(!EligibilityPolicy.permits(row.rule, among: missing.visible + missing.constraints))
            let combined = RuleResolver.resolve(mode: .combined, discovery: Discovery(), home: home, tmp: home, inventory: index)
            let together = ScanSnapshot.build(rules: combined.visible, activity: quiet, constraints: combined.constraints)
            #expect(together.entries.allSatisfy { !$0.selectable })
            #expect(together.findings.count == 1)
            #expect(SelectionState(together).foundBytes == SelectionState(scan).foundBytes)
        }
    }
}

@Test(arguments: [true, false])
func lateAliasOrRunningAirCannotBorrowSelection(_ alias: Bool) throws {
    try library { home in
        let cache = alias ? "org.other.Old" : "JetBrains/Air/cef_cache"
        try make(home, "Caches/" + cache + (alias ? "/\(fixtureCacheFile)" : "/data_0"))
        var index = AppInventory(installed: ["org.active.editor", "com.jetbrains.air"])
        func resolve() -> RuleResolver {
            RuleResolver.resolve(mode: alias ? .leftovers : .caches, discovery: Discovery(), home: home, tmp: home, inventory: index)
        }
        func scan() -> ScanSnapshot {
            let set = resolve()
            return ScanSnapshot.build(rules: set.visible, activity: quiet, constraints: set.constraints)
        }
        let entry = try #require(scan().entries.first { $0.block == nil })
        let receipt = try TrashCoordinator(journal: MoveJournal(directory: home.appendingPathComponent("journal")),
            rules: { _ in
                let fresh = resolve()
                return fresh.visible + fresh.constraints
            }, activity: { quiet }, beforeFinalCheck: {
                if alias {
                    try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("Library/Caches/org.active.Editor"),
                                                               withDestinationURL: entry.rule.url)
                } else { index.recordRunning("com.jetbrains.air") }
            }) { _ in Issue.record("Conflict dispatched"); return nil }.run([entry])
        #expect(receipt.items.first?.state == .skipped)
        #expect(scan().entries.first?.block != nil)
    }
}

@Test(arguments: [true, false])
func crossModeAliasesOnlyVeto(_ leftovers: Bool) throws {
    try library { home in
        let cache = leftovers ? "org.demo.Old/\(fixtureCacheFile)" : "Codex/Default/Cache/Cache_Data/data_0"
        try make(home, "Caches/" + cache)
        let alias = home.appendingPathComponent(leftovers ? ".cache/uv" : "Library/Application Support/org.demo.Active")
        try FileManager.default.createDirectory(at: alias.deletingLastPathComponent(), withIntermediateDirectories: true)
        func resolve() -> RuleResolver {
            RuleResolver.resolve(mode: leftovers ? .leftovers : .caches, discovery: Discovery(), home: home, tmp: home, inventory: AppInventory())
        }
        func scan() -> ScanSnapshot {
            let set = resolve()
            return ScanSnapshot.build(rules: set.visible, activity: quiet, constraints: set.constraints)
        }
        let entry = try #require(scan().entries.first { $0.block == nil })
        let receipt = try TrashCoordinator(journal: MoveJournal(directory: home.appendingPathComponent("journal")),
            rules: { _ in
                let set = resolve()
                return set.visible + set.constraints
            }, activity: { quiet }, beforeFinalCheck: {
                if !leftovers {
                    try FileManager.default.createSymbolicLink(at: alias.deletingLastPathComponent().appendingPathComponent("AAA"),
                                                               withDestinationURL: home.appendingPathComponent("missing"))
                }
                try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: entry.rule.url)
            }) { _ in Issue.record("Alias lost during mode switch"); return nil }.run([entry])
        #expect(receipt.items.first?.state == .skipped)
        #expect(scan().entries.first?.block != nil)
    }
}

@Test func workspaceObservationsShareTraversalBudget() throws {
    try library { home in
        var index = AppInventory()
        let d = Discovery(limit: 2)
        var reads = 0
        index.observe(identifiers: ["org.demo.app"], discovery: d, registeredURLs: { _ in
            [home.appendingPathComponent("First.app"), home.appendingPathComponent("Second.app")]
        }, runningApps: { [] }, readRegistration: { _, _, _ in reads += 1 })
        #expect(reads == 1 && !index.complete && d.gaps.contains(.budget))
        var busy = AppInventory()
        let activity = Discovery(limit: 1)
        busy.observe(identifiers: [], discovery: activity, registeredURLs: { _ in [] },
                     runningApps: { ["org.demo.first", "org.demo.second"] })
        #expect(busy.running.isEmpty && !busy.complete && activity.gaps.contains(.budget))
    }
}

@Test(arguments: ["visible", "hidden", "denied"])
func versionAliasAndLostAliasVisibilityBlockDispatch(_ mode: String) throws {
    let readable = mode != "denied"
    try library { home in
        try make(home, "Caches/Codex/Default/Cache/Cache_Data/data_0")
        let owner = home.appendingPathComponent("Library/Caches/org.demo.Editor")
        let support = home.appendingPathComponent("Library/Application Support")
        for root in [owner, support] { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        let index = AppInventory(installed: ["org.demo.editor"], versions: ["org.demo.editor": ["2.0"]])
        var late = false
        func resolve() -> RuleResolver {
            let deny = late && !readable
            let discovery = Discovery(permits: { !deny || $0.path != support.path })
            return RuleResolver.resolve(mode: .caches, discovery: discovery, home: home, tmp: home, inventory: index)
        }
        let rule = try #require(resolve().visible.first { $0.id.hasSuffix("/Cache_Data") })
        let entry = try Review.inspect(rule, activity: quiet)
        try #require(entry.block == nil)
        let receipt = try TrashCoordinator(journal: MoveJournal(directory: home.appendingPathComponent("journal")),
            rules: { _ in
                let set = resolve()
                return set.visible + set.constraints
            }, activity: { quiet }, beforeFinalCheck: {
                late = true
                if mode == "hidden" { try #require(chflags(owner.path, UInt32(UF_HIDDEN)) == 0) }
                let alias = readable ? owner.appendingPathComponent("1.0") : support.appendingPathComponent("org.demo.App")
                try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: entry.rule.url)
            }) { _ in Issue.record("Lost alias evidence"); return nil }.run([entry])
        #expect(receipt.items.first?.state == .skipped)
        let fresh = resolve()
        let result = ScanSnapshot.build(rules: fresh.visible, activity: quiet, constraints: fresh.constraints)
        #expect(result.entries.first?.block != nil)
    }
}

@Test(arguments: ["IntelliJIdea2026.2", "intellijidea2026.2", "IntelliJIdea2026.02", "IntelliJIdea2026.2.0", "offline"])
func registeredJetBrainsCopyIsRecheckedWithoutBundleNamedCache(_ selector: String) throws {
    try library { home in
        let id = "com.jetbrains.intellij"
        let current = home.appendingPathComponent("Current.app")
        let registered = home.appendingPathComponent("External.app")
        func install(_ app: URL, _ version: String) throws {
            let contents = app.appendingPathComponent("Contents")
            let resources = contents.appendingPathComponent("Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            try JSONSerialization.data(withJSONObject: ["dataDirectoryName": app == current ? "IntelliJIdea" + version : selector])
                .write(to: resources.appendingPathComponent("product-info.json"))
        }
        try install(current, "2026.3")
        try make(home, "Caches/JetBrains/IntelliJIdea2026.2/" + fixtureCacheFile)
        var late = false
        func rules() -> [Rule] {
            var inventory = AppInventory()
            inventory.record(current)
            inventory.observe(identifiers: ["com.jetbrains.air"], discovery: Discovery(),
                              registeredURLs: { $0 == id && late ? [registered] : [] }, runningApps: { [] })
            return Leftovers.rules(home: home, inventory: inventory)
        }
        let initial = try #require(rules().first)
        let entry = try Review.inspect(initial, activity: quiet)
        try #require(entry.block == nil)
        let receipt = try TrashCoordinator(journal: MoveJournal(directory: home.appendingPathComponent("journal")),
            rules: { _ in rules() }, activity: { quiet }, beforeFinalCheck: {
                late = true
                if selector != "offline" { try install(registered, "2026.2") }
            }) { _ in Issue.record("Existing or unavailable IDE copy"); return nil }.run([entry])
        #expect(receipt.items.first?.state == .skipped)
        #expect(rules().allSatisfy { $0.reviewOnly })
    }
}

@Test(arguments: ["10.1\n", "10.1\r", "10.1\u{2028}", "10.1x", "10..1", " 10.1"])
func malformedVersionsNeverReachDispatch(_ invalid: String) throws {
    try library { home in
        let id = "org.demo.editor"
        for folder in ["9.0", invalid] {
            try make(home, "Caches/" + id + "/" + folder + "/" + fixtureCacheFile)
        }
        var inventory = AppInventory(installed: [id], versions: [id: ["10.1"]])
        func rules() -> [Rule] { Leftovers.rules(home: home, inventory: inventory) }
        let candidates = rules()
        #expect(candidates.map(\.url.lastPathComponent) == ["9.0"])
        let entry = try Review.inspect(#require(candidates.first { $0.url.lastPathComponent == "9.0" }), activity: quiet)
        let receipt = try TrashCoordinator(journal: MoveJournal(directory: home.appendingPathComponent("journal")),
            rules: { _ in rules() }, activity: { quiet }, beforeFinalCheck: { inventory.versions[id] = [invalid] }
        ) { _ in Issue.record("Invalid version admitted"); return nil }.run([entry])
        #expect(receipt.items.first?.state == .skipped)
        #expect(rules().isEmpty)
    }
}

@Test func productAliasesCanOnlyRemoveAuthority() throws {
    try library { home in
        for name in ["IntelliJIdea2026.2", "IntelliJIdea2026.2.1", "intellijidea2026.1"] {
            try make(home, "Caches/JetBrains/" + name + "/" + fixtureCacheFile)
        }
        let index = AppInventory(products: ["IntelliJIdea2026.3"])
        let rules = Leftovers.rules(home: home, inventory: index)
        #expect(rules.filter { !$0.reviewOnly }.map(\.title) == ["IntelliJIdea2026.2"])
    }
}

@Test func nativeHiddenFlagNeverExpandsLeftoverAdmission() throws {
    try library { home in
        for folder in ["org.demo.Old", "org.other.Editor/1.0", "JetBrains/IntelliJIdea2026.2"] {
            try make(home, "Caches/" + folder + "/" + fixtureCacheFile)
        }
        let index = AppInventory(installed: ["org.other.editor"], versions: ["org.other.editor": ["2.0"]],
                                 products: ["IntelliJIdea2026.3"])
        func rules() -> [Rule] { Leftovers.rules(home: home, inventory: index) }
        let initial = rules()
        try #require(initial.count == 3)
        let entries = try initial.map { try Review.inspect($0, activity: quiet) }
        try #require(entries.allSatisfy { $0.block == nil })
        for rule in initial {
            try #require(chflags(rule.id, UInt32(UF_HIDDEN)) == 0)
            let previous = try FileManager.default.contentsOfDirectory(at: rule.url.deletingLastPathComponent(),
                includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            #expect(!previous.contains { $0.lastPathComponent == rule.url.lastPathComponent })
        }
        let receipt = try TrashCoordinator(journal: MoveJournal(directory: home.appendingPathComponent("journal")),
            rules: { _ in rules() }, activity: { quiet }) { _ in
                Issue.record("Hidden location dispatched"); return nil
            }.run(entries)
        #expect(receipt.items.allSatisfy { $0.state == .skipped })
        #expect(rules().isEmpty)
    }
}

@Test(arguments: ["app", "ancestor", "supplemental"])
func extraObservationsCannotNominateOlderProducts(_ source: String) throws {
    try library { home in
        try make(home, "Caches/JetBrains/IntelliJIdea2026.2/" + fixtureCacheFile)
        let apps = home.appendingPathComponent("Applications")
        let tools = apps.appendingPathComponent("Tools")
        let app = tools.appendingPathComponent("Idea.app")
        let contents = app.appendingPathComponent("Contents")
        let resources = contents.appendingPathComponent("Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let id = "com.jetbrains.intellij"
        let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": "2026.3"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        try Data(#"{"dataDirectoryName":"IntelliJIdea2026.3"}"#.utf8)
            .write(to: resources.appendingPathComponent("product-info.json"))
        var index = AppInventory()
        if source == "supplemental" {
            index = AppInventory(installed: [id], products: ["IntelliJIdea2025.1"])
            index.observe(identifiers: ["com.jetbrains.air"], discovery: Discovery(),
                          registeredURLs: { $0 == id ? [app] : [] }, runningApps: { [] })
        } else {
            let hidden = source == "app" ? app : tools
            try #require(chflags(hidden.path, UInt32(UF_HIDDEN)) == 0)
            index.visit(apps, depth: 2, discovery: Discovery())
        }
        let rules = Leftovers.rules(home: home, inventory: index)
        #expect(rules.allSatisfy { $0.reviewOnly })
    }
}

@Test(arguments: [".Editor.app", ".Tools/Editor.app"])
func dotHiddenReinstallCannotBorrowApproval(_ name: String) throws {
    try library { home in
        let apps = home.appendingPathComponent("Applications")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try make(home, "Caches/org.demo.Editor/" + fixtureCacheFile)
        func rules() -> [Rule] {
            var index = AppInventory()
            index.visit(apps, depth: 2, discovery: Discovery())
            return Leftovers.rules(home: home, inventory: index)
        }
        let entry = try Review.inspect(#require(rules().first), activity: quiet)
        try #require(entry.block == nil)
        let receipt = try TrashCoordinator(journal: MoveJournal(directory: home.appendingPathComponent("journal")),
            rules: { _ in rules() }, activity: { quiet }, beforeFinalCheck: {
                let contents = apps.appendingPathComponent(name + "/Contents")
                try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
                let info = ["CFBundleIdentifier": "org.demo.Editor", "CFBundleShortVersionString": "2.0"]
                try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                    .write(to: contents.appendingPathComponent("Info.plist"))
            }) { _ in Issue.record("Dot-hidden app bypassed recheck"); return nil }.run([entry])
        #expect(receipt.items.first?.state == .skipped)
        #expect(rules().allSatisfy { $0.reviewOnly })
    }
}

@Test(arguments: ["org.demo.plugins", "org.demo.helper", "org.demo.credentials", "org.demo.agent"])
func versionCannotHideProtectedOwner(_ id: String) throws {
    try library { home in
        try make(home, "Caches/" + id + "/9.0/" + fixtureCacheFile)
        let index = AppInventory(installed: [id], versions: [id: ["10.0"]])
        let rules = Leftovers.rules(home: home, inventory: index)
        let scan = ScanSnapshot.build(rules: rules, activity: quiet)
        #expect(scan.entries.count == 1 && scan.entries.first?.block != nil)
        let result = try TrashCoordinator(journal: MoveJournal(directory: home.appendingPathComponent("journal")),
            rules: { _ in rules }, activity: { quiet }) { _ in
                Issue.record("Protected owner lost"); return nil
            }.run(scan.entries)
        #expect(result.items.first?.state == .skipped)
    }
}

@Test(arguments: [true, false])
func vendorIdentityReappearingVetoesOrphan(_ running: Bool) throws {
    try library { home in
        try make(home, "Caches/org.demo.Editor/" + fixtureCacheFile)
        var index = AppInventory()
        func rules() -> [Rule] { Leftovers.rules(home: home, inventory: index) }
        let row = try Review.inspect(#require(rules().first), activity: quiet)
        try #require(row.block == nil)
        let receipt = try TrashCoordinator(journal: MoveJournal(directory: home.appendingPathComponent("journal")),
            rules: { _ in rules() }, activity: { quiet }, beforeFinalCheck: {
                if running { index.recordRunning("org.demo") } else { index.installed.insert("org.demo") }
            }) { _ in Issue.record("Related vendor overlooked"); return nil }.run([row])
        #expect(receipt.items.first?.state == .skipped)
    }
}

@Test(arguments: ["org.demo.editor.helper", "org.demo.worker", "org.demo"])
func activeHelperVetoesInstalledVersionAfterSelection(_ helper: String) throws {
    try library { home in
        let id = "org.demo.editor"
        try make(home, "Caches/" + id + "/9.0/" + fixtureCacheFile)
        var index = AppInventory(installed: [id], versions: [id: ["10.0"]])
        func rules() -> [Rule] { Leftovers.rules(home: home, inventory: index) }
        let row = try Review.inspect(#require(rules().first), activity: quiet)
        try #require(row.block == nil)
        let receipt = try TrashCoordinator(journal: MoveJournal(directory: home.appendingPathComponent("journal")),
            rules: { _ in rules() }, activity: { quiet }, beforeFinalCheck: { index.recordRunning(helper) }
        ) { _ in Issue.record("Active helper ignored"); return nil }.run([row])
        #expect(receipt.items.first?.state == .skipped)
        #expect(rules().allSatisfy { $0.reviewOnly })
    }
}

@Test(arguments: ["com.prgrnnr.Canvas", "org.example.MyHoMeAssistant"])
func protectedOwnersNeverOfferOldOrVersionedCaches(_ id: String) throws {
    try library { home in
        try make(home, "Caches/\(id)/1.0/\(fixtureCacheFile)")
        try make(home, "Caches/org.other.Canvas/1.0/\(fixtureCacheFile)")
        var installed = AppInventory()
        for key in [id.lowercased(), "org.other.canvas"] {
            installed.installed.insert(key)
            installed.versions[key] = ["2.0"]
        }
        for inventory in [AppInventory(), installed] {
            let rules = Leftovers.rules(home: home, inventory: inventory)
            #expect(!rules.contains { $0.id.contains(id) })
            #expect(rules.contains { $0.id.contains("org.other.Canvas") && !$0.reviewOnly })
        }
    }
}
