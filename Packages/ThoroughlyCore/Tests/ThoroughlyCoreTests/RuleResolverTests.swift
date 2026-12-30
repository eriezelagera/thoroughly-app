import Foundation
import Testing
@testable import ThoroughlyCore

struct RuleResolverTests {
    @Test func savedApplicationWarningsDoNotFollowLinksOrGuessFromMissingMetadata() throws {
        try sample { sandbox, app, _, _ in
            let fm = FileManager.default
            let revision = PluginStore.Revision(try paper(), app: app)
            let item = PluginStore.Item(source: .personal, id: "personal.paperstudio", enabled: false, active: revision)
            #expect(item.applicationIssue == nil)
            let moved = sandbox.root.appendingPathComponent("Moved.app")
            try fm.moveItem(at: app, to: moved)
            #expect(item.applicationIssue == .missing)
            try fm.createSymbolicLink(at: app, withDestinationURL: moved)
            #expect(item.applicationIssue == .unverified)
            try fm.removeItem(at: app)
            try fm.moveItem(at: moved, to: app)
            let info = app.appendingPathComponent("Contents/Info.plist")
            try fm.removeItem(at: info)
            #expect(item.applicationIssue == .unverified)
            let other = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": "com.example.other"]
            try PropertyListSerialization.data(fromPropertyList: other, format: .binary, options: 0).write(to: info)
            #expect(item.applicationIssue == .changed)
            try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: app.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: app.path) }
            #expect(item.applicationIssue == .denied)
        }
    }

    private func sample(_ test: (Sandbox, URL, URL, Date) throws -> Void) throws {
        try Sandbox().run { s in
            let fm = FileManager.default
            let app = s.root.appendingPathComponent("Studio.app")
            let base = s.root.appendingPathComponent("Library/Caches/com.paperstudio.mac")
            try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            let plist = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": "com.paperstudio.mac",
                         "CFBundleShortVersionString": "2.0"]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
                .write(to: app.appendingPathComponent("Contents/Info.plist"))
            let now = PaperStudio.observed
            let groups = [("RenderPreviews", "render", [(260,54),(210,56),(190,56),(120,88)]),
                          ("Thumbnails", "heic", [(12,39),(20,41),(14,68)]),
                          ("Staging", "dat", [(40,122),(20,143)]),
                          ("RenderPreviews/Nested", "render", [(1,90)])]
            for (name, ext, files) in groups {
                let folder = base.appendingPathComponent(name)
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                for (mb, age) in files {
                    let file = folder.appendingPathComponent("\(mb).\(ext)")
                    try Data().write(to: file)
                    let handle = try FileHandle(forWritingTo: file)
                    try handle.truncate(atOffset: UInt64(mb * 1_000_000))
                    try handle.close()
                    let date = now.addingTimeInterval(Double(-age * 86400))
                    try fm.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: file.path)
                }
            }
            try test(s, app, base, now)
        }
    }

    @Test func preservedDatesDoNotAgeNewCopies() throws {
        try sample { s, app, base, now in
            let file = base.appendingPathComponent("Thumbnails/12.heic")
            let old = Date().addingTimeInterval(-60 * 86400)
            try FileManager.default.setAttributes([.creationDate: old, .modificationDate: old], ofItemAtPath: file.path)
            let revision = try PluginValidator.personal(paper())
            let rows = try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: Date())
            #expect(!rows.contains { $0.url == file })
            #expect(try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: now).contains { $0.url == file })
        }
    }

    @Test func newCopyWithOldModificationIsExcluded() throws {
        try sample { s, app, base, now in
            let file = base.appendingPathComponent("Thumbnails/12.heic")
            try FileManager.default.setAttributes([.creationDate: now.addingTimeInterval(-60)], ofItemAtPath: file.path)
            let dates = try file.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            #expect(try #require(dates.creationDate) > now.addingTimeInterval(-3600))
            #expect(try #require(dates.contentModificationDate) < now.addingTimeInterval(-30 * 86400))
            let revision = try PluginValidator.personal(paper())
            let rows = try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: now)
            #expect(rows.count == 6)
            #expect(!rows.contains { $0.url == file })
        }
    }

    @Test func ageRequiresBothTimestampsAtCutoff() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = now.addingTimeInterval(-30 * 86400)
        #expect(DiscoveryScope.File.matchesAge(createdOrChanged: old, modified: old, days: 30, at: now))
        #expect(!DiscoveryScope.File.matchesAge(createdOrChanged: nil, modified: old, days: 30, at: now))
        #expect(!DiscoveryScope.File.matchesAge(createdOrChanged: old, modified: old.addingTimeInterval(1), days: 30, at: now))
    }

    @Test func paperStudioDirectOnly() throws {
        try sample { s, app, base, now in
            let other = base.appendingPathComponent("RenderPreviews/260.dat")
            try Data().write(to: other)
            for (days, count, bytes) in [(30,7,826), (60,2,134), (68,2,134), (89,0,0)] {
                let revision = try PluginValidator.personal(paper([("30", "\(days)")]))
                let rows = try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: now)
                #expect(rows.count == count)
                #expect(rows.reduce(Int64(0)) { $0 + $1.length } == Int64(bytes * 1_000_000))
                #expect(rows.allSatisfy { $0.status.reason != nil })
                let replay = try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: now)
                #expect(rows.map(\.url) == replay.map(\.url))
            }
            #expect(FileManager.default.fileExists(atPath: other.path))
        }
    }

    @Test func confirmedAppVersionsAndCaseAreMandatory() throws {
        try sample { s, app, _, now in
            let revision = try PluginValidator.personal(paper())
            #expect(throws: PluginIssue.self) {
                try RuleResolver.preview(revision, confirmedApp: nil, home: s.root, now: now)
            }
            for change in [("com.paperstudio.mac", "com.PaperStudio.mac"),
                           (#""bundleID":"#, #""minimumVersion":"3","bundleID":"#),
                           (#""mode":"#, #""maximumOS":"10","mode":"#)] {
                let wrong = try PluginValidator.personal(paper([change]))
                #expect(throws: PluginIssue.self) {
                    try RuleResolver.preview(wrong, confirmedApp: app, home: s.root, now: now)
                }
            }
            let info = app.appendingPathComponent("Contents/Info.plist")
            let plist = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": "com.paperstudio.mac"]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: info)
            let matches = try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: now)
            #expect(matches.count == 7 && matches.allSatisfy { $0.status.reason?.contains("version") == true })
        }
    }

    @Test func noLinksPartialResultsOrEscalation() throws {
        try sample { s, app, base, now in
            let revision = try PluginValidator.personal(paper())
            let folder = base.appendingPathComponent("Thumbnails")
            let veto = Rule("Protected", "Recovery", folder, "Protected", reviewOnly: true)
            let results = try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: now,
                                                   constraints: [veto])
            #expect(results.filter { $0.status == .protected("Protected") }.count == 3)
            let linked = folder.appendingPathComponent("link.heic")
            try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: s.root)
            #expect(throws: (any Error).self) {
                try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: now)
            }
            try FileManager.default.moveItem(at: folder, to: s.root.appendingPathComponent("Original"))
            try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: s.root)
            #expect(throws: (any Error).self) {
                try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: now)
            }
        }
    }
}

extension RuleResolverTests {
    @Test func interruptedOrDeniedNeverReturnsPartialMatches() throws {
        try sample { s, app, base, now in
            let revision = try PluginValidator.personal(paper())
            for budget in [Discovery(limit: 5), Discovery(permits: { $0.lastPathComponent != "Thumbnails" })] {
                #expect(throws: Gap.self) {
                    try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: now, budget: budget)
                }
            }
            let root = base.appendingPathComponent("RenderPreviews")
            let alias = root.appendingPathComponent("alias.render")
            try FileManager.default.linkItem(at: root.appendingPathComponent("260.render"), to: alias)
            #expect(throws: Check.self) {
                try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: now)
            }
        }
    }

    @Test func hybridMatchesWithoutInferenceAndAppLinkIsRejected() throws {
        try sample { s, app, _, now in
            let alias = s.root.appendingPathComponent("Alias.app")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: app)
            let revision = try PluginValidator.personal(paper())
            #expect(throws: PluginIssue.self) {
                try RuleResolver.preview(revision, confirmedApp: alias, home: s.root, now: now)
            }
            let bytes = try paper([(#""standard""#,
                #""hybrid","intelligence":{"task":"classify","instructionID":"classify-v1","signals":["size"]}"#)])
            let hybrid = try PluginValidator.personal(bytes)
            let plain = try RuleResolver.preview(revision, confirmedApp: app, home: s.root, now: now)
            let matches = try RuleResolver.preview(hybrid, confirmedApp: app, home: s.root, now: now)
            #expect(matches.map(\.url) == plain.map(\.url))
            #expect(matches.map(\.status) == plain.map(\.status))
        }
    }
}
