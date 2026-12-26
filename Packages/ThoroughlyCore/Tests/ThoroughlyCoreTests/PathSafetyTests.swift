import Darwin
import Foundation
import Testing
@testable import ThoroughlyCore

@Test func changedAncestorWithSameLeafIsNotApproved() throws {
    try Sandbox().run { s in
        let entry = try s.entries()[0]
        let fm = FileManager.default
        let old = s.root.appendingPathExtension("old")
        try fm.moveItem(at: s.root, to: old)
        defer { try? fm.removeItem(at: old) }
        try fm.createDirectory(at: s.root, withIntermediateDirectories: false)
        try fm.moveItem(at: old.appendingPathComponent("first"), to: entry.rule.url)
        #expect(throws: Check.self) {
            try Review.authorize(entry, activity: inactive)
        }
    }
}

@Test func packageAndSharedContentsStayLocked() throws {
    try Sandbox().run { s in
        let rule = s.rules[0]
        let dir = rule.url.appendingPathComponent("private.bundle")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let package = try? Review.inspect(rule, activity: inactive)
        #expect(package == nil || package?.block != nil)
        try FileManager.default.removeItem(at: dir)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: rule.id)
        let shared = try? Review.inspect(rule, activity: inactive)
        #expect(shared == nil || shared?.block != nil)
    }
}

@Test func changedOwnershipAndMountAreRejected() throws {
    var metadata = stat()
    metadata.st_mode = 0o100600
    metadata.st_dev = 24
    metadata.st_uid = getuid()
    try PathSafety.validate(metadata, device: 24)
    #expect(throws: Check.self) { try PathSafety.validate(metadata, device: 25) }
    metadata.st_uid = 0
    #expect(throws: Check.self) { try PathSafety.validate(metadata, device: 24) }
}

@Test func adversarialFilesNeverDispatch() throws {
    for fault in ["hardlink", "loop", "fifo", "alias", "unreadable", "deep", "leaf", "normalization", "case"] {
        try Sandbox().run { s in
            let fm = FileManager.default
            let row = try s.entries()[0]
            let root = row.rule.url
            let file = root.appendingPathComponent(fixtureCacheFile)
            let other = root.appendingPathComponent("other")
            switch fault {
            case "hardlink": try fm.linkItem(at: file, to: s.root.appendingPathComponent("outside"))
            case "loop": try fm.createSymbolicLink(at: other, withDestinationURL: other)
            case "fifo": try #require(mkfifo(other.path, 0o600) == 0)
            case "alias":
                let bookmark = try file.bookmarkData(options: .suitableForBookmarkFile)
                try URL.writeBookmarkData(bookmark, to: other)
            case "unreadable": try #require(chmod(file.path, 0) == 0)
            case "deep":
                var folder = root
                for _ in 1...97 { folder.appendPathComponent("d") }
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            case "leaf":
                try fm.moveItem(at: root, to: s.root.appendingPathComponent("old"))
                try fm.createDirectory(at: root, withIntermediateDirectories: false)
                try Data("test".utf8).write(to: file)
            case "normalization": try fm.moveItem(at: file, to: root.appendingPathComponent("cafe\u{301}"))
            default: try fm.moveItem(at: file, to: root.appendingPathComponent(fixtureCacheFile.uppercased()))
            }
            let c = TrashCoordinator(journal: s.journal, rules: { _ in s.rules }, activity: { inactive }) { _ in
                Issue.record("Unexpected move for \(fault)"); return nil
            }
            #expect(try c.run([row]).items[0].state == .skipped)
            if !["leaf", "normalization", "case"].contains(fault) {
                let inspected = try? Review.inspect(row.rule, activity: inactive)
                #expect(inspected == nil || inspected?.block != nil)
            }
        }
    }
}

@Test func lateParentReplacementCannotBorrowConfirmation() throws {
    try Sandbox().run { s in
        let fm = FileManager.default
        let parent = s.root.appendingPathComponent("user")
        let displaced = s.root.appendingPathComponent("old")
        try fm.createDirectory(at: parent, withIntermediateDirectories: false)
        let cache = parent.appendingPathComponent("first")
        try fm.moveItem(at: s.rules[0].url, to: cache)
        let rule = Rule("Fixture", "Apps", cache, "Generated")
        let entry = try Review.inspect(rule, activity: inactive)
        let c = TrashCoordinator(journal: s.journal, rules: { _ in [rule] }, activity: { inactive },
                                 beforeFinalCheck: {
            try fm.moveItem(at: parent, to: displaced)
            try fm.createSymbolicLink(at: parent, withDestinationURL: displaced)
        }) { _ in Issue.record("Moved through swapped parent"); return nil }
        #expect(try c.run([entry]).items[0].state == .skipped)
    }
}

@Test func distinctRuleSpellingsNeverShareApproval() throws {
    try Sandbox().run { s in
        let fm = FileManager.default
        let folder = s.root.appendingPathComponent("Caf\u{e9}", isDirectory: true)
        try fm.moveItem(at: s.rules[0].url, to: folder)
        let name = try #require(try fm.contentsOfDirectory(atPath: s.root.path).first { $0.hasPrefix("Caf") })
        let url = s.root.appendingPathComponent(name, isDirectory: true)
        let original = Rule("Fixture", "Apps", url, "Generated")
        let spelling = original.id.utf8.elementsEqual(original.id.precomposedStringWithCanonicalMapping.utf8)
            ? name.decomposedStringWithCanonicalMapping : name.precomposedStringWithCanonicalMapping
        // appendingPathComponent decomposes both spellings on Darwin. Construct the
        // alternate URL from percent-encoded bytes so the input actually differs.
        let changed = try [spelling, name.uppercased()].map { alternative in
            let encoded = try #require(alternative.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed))
            let url = try #require(URL(string: s.root.absoluteString + "/" + encoded + "/"))
            return Rule("Fixture", "Apps", url, "Generated")
        }
        #expect(original.id == changed[0].id)
        #expect(!original.id.utf8.elementsEqual(changed[0].id.utf8))
        let row = try Review.inspect(original, activity: inactive)
        let c = TrashCoordinator(journal: s.journal, rules: { _ in changed }, activity: { inactive }) { _ in
            Issue.record("Alternate spelling moved"); return nil
        }
        #expect(try c.run([row]).items[0].state == .skipped)
    }
}

@Test func lateEvidenceRequiresAnotherScan() throws {
    try Sandbox().run { s in
        let row = try s.entries()[0]
        let c = TrashCoordinator(journal: s.journal, rules: { _ in s.rules }, activity: { inactive },
                                 beforeFinalCheck: {
            try Data("proof".utf8).write(to: row.rule.url.appendingPathComponent("new.profdata"))
        }) { _ in Issue.record("New evidence reached the adapter"); return nil }
        #expect(try c.run([row]).items[0].state == .skipped)
    }
}

@Test func nestedEvidenceDuringLastProbeBlocksMove() throws {
    try Sandbox().run { s in
        let nested = s.rules[0].url.appendingPathComponent("Cache_Data")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        try Data("sample".utf8).write(to: nested.appendingPathComponent(fixtureCacheFile))
        let row = try s.entries()[0]
        var probes = 0
        let c = TrashCoordinator(journal: s.journal, rules: { _ in s.rules }, activity: {
            probes += 1
            if probes == 2 { try Data("evidence".utf8).write(to: nested.appendingPathComponent("proof.xcresult")) }
            return inactive
        }) { _ in Issue.record("Nested evidence dispatched"); return nil }
        #expect(try c.run([row]).items[0].state == .skipped)
        #expect(probes == 2)
    }
}
