import Foundation
import Testing
@testable import ThoroughlyCore

/// Resolve the Darwin /var link physically. Foundation can present it as /var again.
let fixtureParent: URL = {
    guard let raw = realpath(FileManager.default.temporaryDirectory.path, nil) else { fatalError("No fixture root") }
    defer { free(raw) }
    return URL(fileURLWithPath: String(cString: raw), isDirectory: true)
}()

let fixtureCacheFile = String(repeating: "a", count: 32) + ".cache"
let inactive = Activity(files: [], processes: [])

// Lower-level adapter tests supply synthetic entries without an app preference domain.
extension TrashCoordinator {
    func run(_ rows: [Entry]) throws -> Receipt { try run(rows, exclusions: nil) }
}

/// Every simulated owner, folder, journal and destination is local to this test.
struct Sandbox {
    let root = fixtureParent
        .appendingPathComponent(UUID().uuidString)
    var journal: MoveJournal { MoveJournal(directory: root.appendingPathComponent("journal")) }
    var rules: [Rule] {
        ["first", "second"].map { Rule($0, "Fixtures", root.appendingPathComponent($0, isDirectory: true), "Generated", [$0]) }
    }
    func entries() throws -> [Entry] { try rules.map { try Review.inspect($0, activity: inactive) } }
    func run(_ body: (Sandbox) throws -> Void) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        for rule in rules {
            try FileManager.default.createDirectory(at: rule.url, withIntermediateDirectories: true)
            try Data("test".utf8).write(to: rule.url.appendingPathComponent(fixtureCacheFile))
        }
        try body(self)
    }
}

@Test func malformedLocationExclusionsBlockProjectionAndDispatch() throws {
    let domain = "local.thoroughly.exclusions." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let original = ReviewExclusions(defaults)
    let snapshot = ScanSnapshot.build(rules: [], activity: inactive)
    #expect(original.project(snapshot) != nil)
    try original.requireCurrent(in: defaults)
    for malformed: Any in [".npm", ["unknown"], [true], 42] as [Any] {
        defaults.set(malformed, forKey: "excludedScanLocations")
        let invalid = ReviewExclusions(defaults)
        #expect(invalid.project(snapshot) == nil)
        #expect(throws: Check.changed) { try invalid.requireCurrent(in: defaults) }
        #expect(throws: Check.changed) { try original.requireCurrent(in: defaults) }
    }
}

@Test func onlyRowsAdmittedByThePinnedExclusionsReachTheAdapter() throws {
    try Sandbox().run { s in
        let snapshot = ScanSnapshot.build(rules: s.rules, activity: inactive)
        let first = s.rules[0].id
        let raw = try #require(SelectionPlan(snapshot, selecting: [first]))
        let previous = try #require(ReviewExclusions().project(snapshot))
        var policy = ReviewExclusions()
        policy.rules = [.init(.path, "*/first/*.cache")]
        let projected = try #require(policy.project(snapshot))
        let allowed = try #require(SelectionPlan(projected.snapshot, selecting: [s.rules[1].id]))
        var calls = [URL]()
        let coordinator = TrashCoordinator(journal: s.journal, rules: { _ in s.rules }, activity: { inactive }) {
            calls.append($0)
            return nil
        }
        for rows in [raw.entries, previous.snapshot.entries, projected.snapshot.entries] {
            #expect(throws: Check.changed) { try coordinator.run(rows, exclusions: policy) }
            #expect(calls.isEmpty)
            #expect(try s.journal.load() == nil)
        }
        _ = try coordinator.run(allowed.entries, exclusions: policy)
        #expect(calls == [s.rules[1].url])
    }
}

@Test func changedSharedRulesStopTheAdapterUnderTheJournalLock() throws {
    let domain = "local.thoroughly.exclusions." + UUID().uuidString
    let reader = try #require(UserDefaults(suiteName: domain))
    let writer = try #require(UserDefaults(suiteName: domain))
    defer { writer.removePersistentDomain(forName: domain) }
    try Sandbox().run { s in
        let pinned = ReviewExclusions(reader)
        var changed = pinned
        changed.rules = [ResultExclusion(.filename, "*.cache")]
        try s.journal.withLock { _ in try changed.saveChanges(from: pinned, in: writer) }
        let blocked = try #require(changed.project(ScanSnapshot.build(rules: s.rules, activity: inactive)))
        #expect(blocked.excludedCount == 2)
        var restored = changed
        restored.rules = []
        try s.journal.withLock { _ in try restored.saveChanges(from: changed, in: writer) }
        #expect(pinned.rules == restored.rules && pinned != restored)
        try restored.requireCurrent(in: reader)
        #expect(throws: Check.changed) { try changed.requireCurrent(in: reader) }
        let result = try TrashCoordinator(journal: s.journal, rules: { _ in s.rules }, activity: { inactive },
            beforeFinalCheck: {
                #expect(throws: Check.journal) { try s.journal.withLock { _ in } }
                try pinned.requireCurrent(in: reader)
            }, move: { _ in Issue.record("Stale exclusions reached the adapter"); return nil }).run(s.entries())
        #expect(result.items.count == 2)
        #expect(result.items.allSatisfy { $0.state == .skipped && $0.reason == .changed })
    }
}

@Test func iconHintsNeverChangeAdmissionOrDispatch() throws {
    try Sandbox().run { s in
        let original = s.rules[0]
        func decorated(_ rule: Rule, _ id: String, locked: Bool = false) -> Rule {
            Rule(rule.title, rule.category, rule.url, rule.note, rule.processes,
                 reviewOnly: locked, iconBundleID: id)
        }
        let first = decorated(original, "example.one")
        let second = decorated(original, "example.two")
        #expect(first.iconHint != second.iconHint)
        #expect(Set([original, first, second]).count == 1)
        #expect([first].contains(original))
        let allowed = EligibilityPolicy.Boundaries([first, second])
        #expect(allowed.permits(original) && !allowed.hasKnownConflict(original))
        let locked = decorated(s.rules[1], "example.two", locked: true)
        let denied = EligibilityPolicy.Boundaries([locked])
        #expect(!denied.permits(s.rules[1]) && denied.hasKnownConflict(s.rules[1]))
        let veto = Rule.incompleteLocation(original.url, gap: .denied)
        #expect(!EligibilityPolicy.Boundaries([first, veto]).permits(original))
        func observation(_ name: String) -> Rule {
            Rule("Example", "Fixtures", original.url, "Generated", unit: .observation,
                 boundApplication: s.root.appendingPathComponent(name), iconBundleID: "example.one")
        }
        #expect(observation("One.app") != observation("Two.app"))

        var calls = [URL]()
        _ = try TrashCoordinator(journal: s.journal, rules: { _ in [first, locked] },
                                 activity: { inactive }) { url in
            calls.append(url)
            let dest = s.root.appendingPathComponent("moved-" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        }.run(s.entries())
        #expect(calls == [original.url])
        #expect(FileManager.default.fileExists(atPath: locked.id))
    }
}

@Test func secondTargetBlockedWhenOwnerStarts() throws {
    try Sandbox().run { s in
        var calls = [URL]()
        let result = try TrashCoordinator(journal: s.journal, rules: { _ in s.rules }, activity: {
            calls.isEmpty ? inactive : Activity(files: [], processes: ["second"])
        }, move: { path in
            calls.append(path)
            let dest = s.root.appendingPathComponent("moved-" + path.lastPathComponent)
            try FileManager.default.moveItem(at: path, to: dest)
            return dest
        }).run(s.entries()).items
        #expect(calls.map(\.path) == [s.rules[0].id])
        #expect(FileManager.default.fileExists(atPath: s.rules[1].id))
        #expect(result[1].message.contains("Running process"))
    }
}

@Test func taskCancellationKeepsTheCurrentOutcomeAndStopsTheRest() async throws {
    // Isolate cancellation from the test runner. The first call has already committed.
    try await Task.detached {
        try Sandbox().run { s in
            var calls = [URL]()
            let coordinator = TrashCoordinator(journal: s.journal, rules: { _ in s.rules },
                                               activity: { inactive }) { url in
                calls.append(url)
                let destination = s.root.appendingPathComponent("recorded")
                try FileManager.default.moveItem(at: url, to: destination)
                withUnsafeCurrentTask { $0?.cancel() }
                return destination
            }
            let record = try coordinator.run(s.entries())
            #expect(calls.map(\.path) == [s.rules[0].id])
            #expect(record.items.map(\.state) == [.moved, .pending])
            #expect(record.items[0].destination?.lastPathComponent == "recorded")
            #expect(FileManager.default.fileExists(atPath: s.rules[1].id))
            #expect(try s.journal.load()?.items.map(\.state) == [.moved, .pending])
        }
    }.value
}

@Test func perTargetRechecksFailClosed() throws {
    for fault in ["rule", "probe", "handle", "cancel", "evidence"] {
        try Sandbox().run { s in
            let entries = try s.entries()
            var calls = 0
            let c = TrashCoordinator(journal: s.journal, rules: { _ in
                calls > 0 && fault == "rule" ? [] : s.rules
            }, activity: {
                if calls > 0 {
                    if fault == "probe" { throw Check.activity }
                    if fault == "handle" { return Activity(files: [s.rules[1].id + "/nested/document"], processes: []) }
                }
                return inactive
            }, cancelled: { calls > 0 && fault == "cancel" }) { _ in
                calls += 1
                if fault == "evidence" { try Data().write(to: s.rules[1].url.appendingPathComponent("new.xcresult")) }
                return s.root.appendingPathComponent("renamed")
            }
            let receipt = try c.run(entries)
            #expect(calls == 1)
            #expect(receipt.items.map(\.state) == [.moved, fault == "cancel" ? .pending : .skipped])
            #expect(receipt.items[0].destination?.lastPathComponent == "renamed")
        }
    }
}

@Test func competingConfirmationAndDuplicates() throws {
    try Sandbox().run { s in
        let rows = try s.entries()
        var calls = 0
        let c = TrashCoordinator(journal: s.journal, rules: { _ in s.rules }, activity: { inactive }) { _ in
            calls += 1
            #expect(throws: Check.self) { try s.journal.load() }
            return s.root.appendingPathComponent("renamed")
        }
        #expect(throws: Check.self) { try c.run([rows[0], rows[0]]) }
        #expect(calls == 0)
        let first = try c.run(rows)
        #expect(try c.run(rows).id == first.id)
        #expect(calls == 2)
    }
}

@Test func activityRejectsIncompleteCoverage() throws {
    let valid = "p12\0\nf3\0tREG\0n/fixture/owner/blob\0\n"
    let commands = "/opt/tools/swift-frontend\n"
    let snapshot = try Activity.parse(handles: valid, commands: commands)
    #expect(snapshot.processes.contains("swift-frontend"))
    #expect(snapshot.files == ["/fixture/owner/blob"])
    for malformed in ["", "p1\0\n", String(valid.dropLast()), valid + "fNOFD\0\n", valid + "ferr\0\n"] {
        #expect(throws: Check.self) { try Activity.parse(handles: malformed, commands: commands) }
    }
    #expect(throws: Check.self) { try Activity.parse(handles: valid, commands: "") }
}

@Test func activityDecodesOpenPathsExactlyOnce() throws {
    let root = URL(fileURLWithPath: "/fixture/Café")
    let rule = Rule("Example", "Fixtures", root, "Generated", ["owner"])
    let handles = "p12\0\nfcwd\0tDIR\0n/fixture/unrelated\0\nf3\0tNPOLICY\0n\0\np13\0\nftxt\0tREG\0n" +
        #"/System/Volumes/Data/FIXTURE/Cafe\xcc\x81/\xf0\x9f\x94\xa5\\xc3\\xa9"# + "\0\n"
    let snapshot = try Activity.parse(handles: handles, commands: "/bin/another\n")
    #expect(snapshot.files == ["/fixture/unrelated", #"/System/Volumes/Data/FIXTURE/Café/🔥\xc3\xa9"#])
    #expect(snapshot.reason(rule) == .open)
    let combining = "p12\0\nf3\0tREG\0n/fixture/Caf\\xc3\\xa9/\\xcc\\x81file\0\n"
    #expect(try Activity.parse(handles: combining, commands: "/bin/another\n").reason(rule) == .open)
    let sibling = "p12\0\nf3\0tREG\0n/fixture/Caf\\xc3\\xa9s\0\n"
    #expect(try Activity.parse(handles: sibling, commands: "/bin/owner\n").reason(rule) == .running)
    #expect(try Activity.parse(handles: sibling, commands: "/bin/another\n").reason(rule) == nil)
}

@Test func activityRequiresTypedDescriptors() throws {
    let valid = "p12\0\nfcwd\0tDIR\0n/fixture\0\n"
    let nonFiles = "ffp.\0tPIPE\0n->pipe\0\nffp.\0tPSXSHM\0nshared\0\nf8\0tNEXUS\0n\0\n"
    let socket = "ffp.\0tunix\0n/fixture/socket\0\n"
    let activity = try Activity.parse(handles: valid + nonFiles + socket, commands: "idle\n")
    #expect(activity.files == ["/fixture", "/fixture/socket"])
    for incomplete in ["f3\0n(revoked)\0\n", "f3\0nno more information\0\n", "f3\0n/file\0\n",
                       "f3\0tREG\0nno more information (EPERM)\0\n", "f3\0tREG\0n\0\n",
                       "f3\0tDIR\0nrelative\0\n", "ffp.\0tREG\0n\0\n", "fcwd\0tPIPE\0n\0\n",
                       "f3\0tunknown\0n/file\0\n", "p13\0\n" + nonFiles] {
        #expect(throws: Check.self) { try Activity.parse(handles: valid + incomplete, commands: "idle\n") }
    }
}

@Test func activityRejectsEntireMalformedObservation() {
    let valid = "p12\0\nf3\0tREG\0n/fixture/blob\0\n"
    let badNames = ["\\", #"\x"#, #"\xc"#, #"\xzz"#, #"\xC3\xa9"#, #"\xc3"#, #"\xc3\x28"#,
                    #"\xc0\xaf"#, #"\xed\xa0\x80"#, #"\x2f"#, #"\x00"#, #"\xc2\x85"#,
                    #"\n"#, #"\t"#, #"\q"#, "^A", "^@", "^_", "\n", "\t"]
    let badRecords = ["p\0\n", "p5\0\n", "pX\0\nf4\0tREG\0n/foo\0\n", "f4\0\n", "n/foo\0\n",
                      "p13\0\nfcwd\0tDIR\0n\0\n", "p13\0\nf4\0tREG\0n\0\n", "fcwd\0tDIR\0nrelative\0\n",
                      "frtd\0tDIR\0n\0\n", "ftwd\0tDIR\0n\0\n", "ftxt\0tREG\0n\0\n", "fmem\0tREG\0n\0\n", "ffp.\0tREG\0n\0\n",
                      "fbad\0tREG\0n/foo\0\n", "f4\0tREG\0n\\x2fhidden\0\n", "f4\0tREG\0n/foo\0n/bar\0\n",
                      "f4\0tREG\0n/fixture/Permission denied\0\n", "\0\n"]
    for suffix in badRecords + badNames.map({ "f4\0tREG\0n/fixture/" + $0 + "\0\n" }) {
        #expect(throws: Check.self) { try Activity.parse(handles: valid + suffix, commands: "/bin/owner\n") }
    }
}

/// Explicit native coverage lane. No paths or process names from the host are logged.
@Test(.enabled(if: ProcessInfo.processInfo.environment["THOROUGHLY_ACTIVITY_TEST"] == "1"))
func nativeProbeFindsGeneratedOpenHandleAndCLI() throws {
    try Sandbox().run { s in
        let file = s.rules[0].url.appendingPathComponent(#"café-🔥-\xc3\xa9"#)
        try Data("fixture".utf8).write(to: file)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["3"]
        try process.run()
        defer { process.waitUntilExit() }
        let observation = try Activity.probe()
        // Independently prove positive coverage for these two known PIDs. Never feed
        // the restricted view to a move. The complete probe may correctly refuse.
        let allowed = ["p\(getpid())", "p\(process.processIdentifier)"]
        var handles = ""
        var include = false
        for line in observation.handles.split(separator: "\n") {
            if line.hasPrefix("p") { include = allowed.contains(String(line.prefix(while: { $0 != "\0" }))) }
            if include { handles += line + "\n" }
        }
        let snapshot = try Activity.parse(handles: handles, commands: observation.commands)
        if observation.handles.contains("ferr\0") || observation.handles.contains("\0n(revoked)\0") {
            #expect(throws: Check.self) {
                try Activity.parse(handles: observation.handles, commands: observation.commands)
            }
            print("Full activity probe incomplete. Dispatch refused.")
        } else {
            _ = try Activity.parse(handles: observation.handles, commands: observation.commands)
            print("Full activity probe complete.")
        }
        let detectsCLI = snapshot.processes.contains("sleep")
        let detectsOpen = snapshot.files.contains(file.path) && snapshot.reason(s.rules[0]) == .open
        #expect(detectsCLI && detectsOpen)
    }
}

@Test func activityChangesDuringFinalInspection() throws {
    for cause in ["owner", "handle", "visibility", "membership"] {
        try Sandbox().run { s in
            var changed = false
            let c = TrashCoordinator(journal: s.journal, rules: { _ in
                changed && cause == "membership" ? [] : s.rules
            }, activity: {
                if !changed { return inactive }
                switch cause {
                case "owner": return Activity(files: [], processes: ["first"])
                case "handle": return Activity(files: [s.rules[0].id + "/" + fixtureCacheFile], processes: [])
                case "visibility": throw Check.activity
                default: return inactive
                }
            }, beforeFinalCheck: { changed = true }) { _ in
                Issue.record("Dispatch with stale \(cause)"); return nil
            }
            let row = try s.entries()[0]
            #expect(try c.run([row]).items[0].state == .skipped)
        }
    }
}
