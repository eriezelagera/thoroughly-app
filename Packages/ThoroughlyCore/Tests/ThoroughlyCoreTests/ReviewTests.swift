import Foundation
import Testing
@testable import ThoroughlyCore

private let idle = Activity(files: [], processes: [])

private func fixture(_ body: (Rule, URL) throws -> Void) throws {
    let fm = FileManager.default
    let root = fixtureParent.appendingPathComponent(UUID().uuidString)
    let cache = root.appendingPathComponent("Cache")
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let file = cache.appendingPathComponent(fixtureCacheFile)
    try Data("test".utf8).write(to: file)
    try body(Rule("Fixture", "Apps", cache, "Temporary", ["fixture"]), file)
}

@Test func movesOnlyConfirmedFolder() throws {
    try fixture { rule, file in
        let dest = rule.url.deletingLastPathComponent().appendingPathComponent("SimulatedTrash")
        let row = try Review.inspect(rule, activity: idle)
        #expect(row.files == 1)
        #expect(row.block == nil)
        let journal = MoveJournal(directory: dest.deletingLastPathComponent().appendingPathComponent("journal"))
        let receipt = try TrashCoordinator(journal: journal, rules: { _ in [rule] }, activity: { idle }) { url in
            #expect(url == rule.url)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        }.run([row])
        let moved = receipt.items.first?.destination
        #expect(moved == dest)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try Data(contentsOf: dest.appendingPathComponent(fixtureCacheFile)) == Data("test".utf8))
    }
}

@Test func refuseNewFilesAfterScan() throws {
    try fixture { rule, file in
        let row = try Review.inspect(rule, activity: idle)
        try Data("more".utf8).write(to: file.appendingPathExtension("new"))
        #expect(throws: Check.self) {
            try Review.authorize(row, activity: idle)
        }
    }
}

@Test func refuseReplacedFolderAndNestedLinks() throws {
    try fixture { rule, file in
        let fm = FileManager.default
        let row = try Review.inspect(rule, activity: idle)
        let link = rule.url.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(throws: Check.self) { try Review.inspect(rule, activity: idle) }
        let other = rule.url.deletingLastPathComponent().appendingPathComponent("Other")
        try fm.moveItem(at: rule.url, to: other)
        try fm.createSymbolicLink(at: rule.url, withDestinationURL: other)
        #expect(throws: Check.self) {
            try Review.authorize(row, activity: idle)
        }
    }
}

@Test func activityAndEvidenceBlockCleanup() throws {
    try fixture { rule, file in
        let row = try Review.inspect(rule, activity: idle)
        #expect(try Review.inspect(rule, activity: nil).block != nil)
        #expect(try Review.inspect(rule, activity: Activity(files: [], processes: ["fixture"])).block != nil)
        let busy = Activity(files: [file.path], processes: [])
        #expect(throws: Check.self) {
            try Review.authorize(row, activity: busy)
        }
        try FileManager.default.createDirectory(at: rule.url.appendingPathComponent("Evidence.xcresult"), withIntermediateDirectories: true)
        #expect(throws: Check.self) { try Review.authorize(row, activity: idle) }
    }
}

@Test func droppedItemsFilterAllowlist() throws {
    try fixture { rule, _ in
        let home = rule.url
        let list = Catalog.rules(home: home, tmp: home)
        let app = home.deletingLastPathComponent().appendingPathComponent("Renamed.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.valvesoftware.steam"],
            format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        let steam = list.filter { $0.matches(drop: app) }
        #expect(steam.count == 2)
        #expect(steam.allSatisfy { $0.id.contains("/Steam/config/htmlcache/Default/") })
        #expect(list.allSatisfy { !$0.matches(drop: home.appendingPathComponent("unknown.app")) })
        #expect(list.allSatisfy { !$0.id.contains("CoreSimulator") && !$0.id.contains("Intermediates") })
        #expect(list.allSatisfy { $0.matches(drop: home) })
        let unlisted = try Review.inspect(rule, activity: idle)
        let result = try TrashCoordinator(journal: MoveJournal(directory: home.deletingLastPathComponent().appendingPathComponent("journal")),
                                          rules: { _ in list }, activity: { idle }) { _ in
            Issue.record("Unexpected move"); return nil
        }.run([unlisted])
        #expect(result.items[0].state == .skipped)
    }
}

@Test func dropFilteringRequiresAnIdentifiedApplicationOrCanonicalParent() throws {
    try fixture { rule, file in
        let root = rule.url
        let fm = FileManager.default
        let malformed = root.appendingPathComponent("Xcode.app")
        try fm.createDirectory(at: malformed, withIntermediateDirectories: false)
        let xcode = Rule("Compiler cache", "Xcode", root.appendingPathComponent("Compiler"), "Fixture")
        #expect(!xcode.matches(drop: malformed))
        let alias = root.deletingLastPathComponent().appendingPathComponent("Alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: root)
        for invalid in [alias, file] {
            let impossible = Rule("Other", "Apps", invalid.appendingPathComponent("Child"), "Fixture")
            #expect(!impossible.matches(drop: invalid))
        }
        let sibling = root.deletingLastPathComponent().appendingPathComponent("Cache-Other/Child")
        #expect(!Rule("Other", "Apps", sibling, "Fixture").matches(drop: root))
        #expect(xcode.matches(drop: root))
        #expect(!rule.matches(drop: malformed))
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["THOROUGHLY_TRASH_TEST"] == "1"))
func trashAndRestoreDisposableFixture() throws {
    let fm = FileManager.default
    let temp = fixtureParent
    let folder = temp.appendingPathComponent("Thoroughly-Test-" + UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)

    let payload = Data(UUID().uuidString.utf8)
    let file = folder.appendingPathComponent(fixtureCacheFile)
    try payload.write(to: file)
    let row = try Review.inspect(Rule("Fixture", "Tests", folder, "Only for tests"), activity: idle)
    let journal = MoveJournal(directory: temp.appendingPathComponent("Thoroughly-Receipt-" + UUID().uuidString))
    let receipt = try TrashCoordinator(journal: journal, rules: { _ in [row.rule] },
                                       activity: { idle }, move: Review.trash).run([row])
    let moved = receipt.items.first?.destination
    let location = try #require(moved)
    try #require(!fm.fileExists(atPath: folder.path))
    try #require(location.lastPathComponent.hasPrefix("Thoroughly-Test-"))
    try #require(try journal.load()?.items.first?.destination == location)
    let stored = try Data(contentsOf: location.appendingPathComponent(fixtureCacheFile))
    try #require(stored == payload)
    try fm.moveItem(at: location, to: folder)
    try #require(try Data(contentsOf: file) == payload)
    try fm.removeItem(at: file)
    try #require(rmdir(folder.path) == 0)
    try journal.dismiss(receipt.id)
    try #require(rmdir(journal.directory.path) == 0)
}

@Test func recentBuildAndPinnedWorkspace() throws {
    try fixture { rule, _ in
        let fm = FileManager.default
        let workspaces = rule.url.appendingPathComponent("Library/Developer/MobileBuildMCP/workspaces")
        for name in ["Canvas-Test", "CanvasRepeatReset-Test"] {
            let root = workspaces.appendingPathComponent(name)
            for dir in ["Build", "Logs", "Index.noindex"] {
                try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
            }
            try Data().write(to: root.appendingPathComponent("info.plist"))
            try Data("index".utf8).write(to: root.appendingPathComponent("Index.noindex/Fixture-ABCD1234.pcm"))
        }
        let list = Catalog.rules(home: rule.url, tmp: rule.url)
        #expect(!list.contains { $0.id.contains("RepeatReset") })
        let index = try #require(list.first { $0.id.hasSuffix("Canvas-Test/Index.noindex") })
        #expect(try Review.inspect(index, activity: idle).block?.contains(String(localized: "Build cache updated within 72 hours.")) == true)
    }
}
