import Darwin
import Foundation
import Testing
@testable import ThoroughlyCore

@Test func interruptionIsNeverReplayed() throws {
    try Sandbox().run { s in
        let rows = try s.entries()
        let journal = MoveJournal(directory: s.root.appendingPathComponent("journal"))
        let receipt = Receipt(rows)
        try journal.exclusive { store in try store.write(receipt) }
        #expect(try journal.load()?.items.map(\.state) == [.pending, .pending])
        var interrupted = receipt
        interrupted.items[0].state = .attempting
        try journal.exclusive { store in
            _ = try store.read()
            try store.write(interrupted)
        }
        let coordinator = TrashCoordinator(journal: journal, rules: { _ in s.rules }, activity: { inactive }) { _ in
            Issue.record("Replayed a move"); return nil
        }
        let result = try coordinator.run(rows)
        #expect(result.items.map(\.state) == [.uncertain, .pending])
        #expect(try journal.load()?.items.first?.state == .uncertain)
    }
}

@Test func ambiguousResultsAndPartialFailureSurviveLaunch() throws {
    for fault in ["denied", "missing", "crash"] {
        try Sandbox().run { s in
            var journal = s.journal
            journal.beforeWrite = { record in
                if fault == "crash", record.items[1].state == .moved { throw CocoaError(.fileWriteOutOfSpace) }
            }
            var calls = 0
            let c = TrashCoordinator(journal: journal, rules: { _ in s.rules }, activity: { inactive }) { path in
                calls += 1
                if calls == 2 && fault == "denied" { throw CocoaError(.fileWriteNoPermission) }
                let dest = s.root.appendingPathComponent("renamed-\(calls)")
                try FileManager.default.moveItem(at: path, to: dest)
                if calls == 2 && fault == "missing" { return nil }
                return dest
            }
            let receipt = try c.run(s.entries())
            #expect(receipt.persistenceFailed == (fault == "crash"))
            let recovered = try #require(try s.journal.load())
            #expect(recovered.items.map(\.state) == [.moved, .uncertain])
            #expect(recovered.items[0].destination?.lastPathComponent == "renamed-1")
            #expect(calls == 2)
            #expect(throws: Check.self) { try journal.dismiss(UUID()) }
            try journal.dismiss(receipt.id)
            #expect(try journal.load() == nil)
        }
    }
}

@Test func fullDiskStopsDispatchAndPreservesAttempt() throws {
    for failure in 1...4 {
        try Sandbox().run { s in
            var journal = s.journal
            var writes = 0, calls = 0
            journal.beforeWrite = { _ in
                writes += 1
                if writes == failure { throw CocoaError(.fileWriteOutOfSpace) }
            }
            let c = TrashCoordinator(journal: journal, rules: { _ in s.rules }, activity: { inactive }) { _ in
                calls += 1
                return s.root.appendingPathComponent("simulated")
            }
            let rows = try s.entries()
            if failure == 1 {
                #expect(throws: CocoaError.self) { try c.run(rows) }
                #expect(try journal.load() == nil)
            } else {
                #expect(try c.run(rows).persistenceFailed)
                let recovered = try #require(try journal.load())
                let first: Outcome.State = failure == 2 ? .pending : failure == 3 ? .uncertain : .moved
                #expect(recovered.items.map(\.state) == [first, .pending])
            }
            #expect(calls == (failure >= 3 ? 1 : 0))
        }
    }
}

@Test func corruptOrLinkedJournalBlocksAllMoves() throws {
    try Sandbox().run { s in
        let c = TrashCoordinator(journal: s.journal, rules: { _ in s.rules }, activity: { inactive }) { _ in
            Issue.record("Dispatch despite bad receipt"); return nil
        }
        let rows = try s.entries()
        try s.journal.exclusive { try $0.write(Receipt(rows)) }
        let file = s.journal.directory.appendingPathComponent("receipt-v1")
        let fm = FileManager.default
        for (url, mode) in [(s.journal.directory, 0o700), (file, 0o600)] {
            let actual = try fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
            #expect(actual == mode)
        }
        try Data("broken".utf8).write(to: file)
        #expect(throws: Check.self) { try c.run(rows) }
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: s.rules[0].url)
        #expect(throws: Check.self) { try c.run(rows) }
    }
}

@Test func interruptedScratchIsClearedUnderLockOnReloadOrDismissal() throws {
    try Sandbox().run { s in
        let journal = s.journal
        let rows = try s.entries()
        let receipt = Receipt(rows)
        let scratch = journal.directory.appendingPathComponent("receipt-v1.writing")
        let sibling = journal.directory.appendingPathComponent("keep")
        let fm = FileManager.default
        let privateData = try JSONEncoder().encode(receipt).prefix(40)
        func interrupt() throws {
            try #require(fm.createFile(atPath: scratch.path, contents: privateData, attributes: [.posixPermissions: 0o600]))
            var marker: UInt8 = 1
            try #require(setxattr(scratch.path, "com.prgrnnr.Thoroughly.journal", &marker, 1, 0, 0) == 0)
        }
        #expect(try journal.load() == nil)
        try Data("unrelated".utf8).write(to: sibling)
        try interrupt()
        #expect(try journal.load() == nil)
        #expect(!fm.fileExists(atPath: scratch.path))
        try journal.exclusive { try $0.write(receipt) }
        try interrupt()
        #expect(try journal.load()?.id == receipt.id)
        #expect(!fm.fileExists(atPath: scratch.path))
        try interrupt()
        try journal.dismiss(receipt.id)
        #expect(!fm.fileExists(atPath: scratch.path))
        #expect(try fm.contentsOfDirectory(atPath: journal.directory.path) == ["keep"])
    }
}

@Test func unsafeScratchCannotRemoveEvidenceOrBorrowAuthority() throws {
    try Sandbox().run { s in
        let receipt = try Receipt(s.entries())
        let journal = s.journal
        try journal.exclusive { try $0.write(receipt) }
        let scratch = journal.directory.appendingPathComponent("receipt-v1.writing")
        let file = journal.directory.appendingPathComponent("receipt-v1")
        let fm = FileManager.default
        try #require(fm.createFile(atPath: scratch.path, contents: Data("private".utf8), attributes: [.posixPermissions: 0o600]))
        #expect(try journal.load()?.stagingBlocked == true)
        #expect(throws: Check.self) { try journal.dismiss(receipt.id) }
        #expect(try Data(contentsOf: scratch) == Data("private".utf8))
        try fm.removeItem(at: scratch)
        try fm.createSymbolicLink(at: scratch, withDestinationURL: file)
        #expect(throws: Check.self) { try journal.dismiss(receipt.id) }
        #expect(fm.fileExists(atPath: file.path))
        try fm.removeItem(at: scratch)
        try fm.linkItem(at: file, to: scratch)
        #expect(throws: Check.self) { try journal.load() }
        #expect(throws: Check.self) { try journal.dismiss(receipt.id) }
        #expect(fm.fileExists(atPath: scratch.path))
        try fm.removeItem(at: scratch)
        #expect(try journal.load()?.id == receipt.id)
    }
}

@Test func unmarkedStagingDoesNotHideCommittedReceipt() throws {
    try Sandbox().run { s in
        let journal = s.journal
        let record = try Receipt(s.entries())
        try journal.exclusive { try $0.write(record) }
        let scratch = journal.directory.appendingPathComponent("receipt-v1.writing")
        let fm = FileManager.default
        try #require(fm.createFile(atPath: scratch.path, contents: Data(), attributes: [.posixPermissions: 0o600]))
        #expect(try journal.load()?.id == record.id)
        #expect(throws: Check.self) { try journal.dismiss(record.id) }
        #expect(try Data(contentsOf: scratch).isEmpty)
        // Simulate the user setting the unknown file aside. No automatic removal.
        let saved = s.root.appendingPathComponent("saved")
        try fm.moveItem(at: scratch, to: saved)
        try journal.dismiss(record.id)
        #expect(try journal.load() == nil)
        #expect(fm.fileExists(atPath: saved.path))
    }
}

@Test func replacedOrLostAttemptStopsBeforeDispatch() throws {
    for replace in [false, true] {
        try Sandbox().run { s in
            let committed = s.journal.directory.appendingPathComponent("receipt-v1")
            let saved = s.root.appendingPathComponent("saved")
            let other = Data("unrelated replacement".utf8)
            var calls = 0, probes = 0
            let c = TrashCoordinator(journal: s.journal, rules: { _ in s.rules }, activity: {
                probes += 1
                if probes == 4 {
                    try FileManager.default.moveItem(at: committed, to: saved)
                    if replace { try other.write(to: committed) }
                }
                return inactive
            }) { _ in
                calls += 1
                return s.root.appendingPathComponent("renamed")
            }
            let result = try c.run(s.entries())
            #expect(probes == 4 && calls == 1)
            #expect(result.persistenceFailed)
            #expect(result.items[0].state == .moved)
            if replace { #expect(try Data(contentsOf: committed) == other) }
            else { #expect(!FileManager.default.fileExists(atPath: committed.path)) }
        }
    }
}

@Test func replacementAfterAdapterIsNeverOverwritten() throws {
    try Sandbox().run { s in
        let committed = s.journal.directory.appendingPathComponent("receipt-v1")
        let other = Data("different".utf8)
        var moves = 0
        let c = TrashCoordinator(journal: s.journal, rules: { _ in s.rules }, activity: { inactive }) { _ in
            moves += 1
            try other.write(to: committed)
            return s.root.appendingPathComponent("renamed")
        }
        let result = try c.run(s.entries())
        #expect(moves == 1)
        #expect(result.persistenceFailed && result.items[0].state == .moved)
        #expect(try Data(contentsOf: committed) == other)
    }
}

@Test func displacedReceiptIsNeverDiscardedAsScratch() throws {
    try Sandbox().run { s in
        let journal = s.journal
        let rows = try s.entries()
        let record = Receipt(rows)
        let fm = FileManager.default
        let file = journal.directory.appendingPathComponent("receipt-v1")
        let scratch = journal.directory.appendingPathComponent("receipt-v1.writing")
        try journal.exclusive { try $0.write(record) }
        let expected = try Data(contentsOf: file)
        try fm.moveItem(at: file, to: scratch)
        #expect(throws: Check.self) { try journal.load() }
        try #require(fm.fileExists(atPath: scratch.path))
        // Also cover interruption immediately after rename, before marker removal.
        var version: UInt8 = 1
        try #require(setxattr(scratch.path, "com.prgrnnr.Thoroughly.journal", &version, 1, 0, 0) == 0)
        let c = TrashCoordinator(journal: journal, rules: { _ in s.rules }, activity: { inactive }) { _ in
            Issue.record("Displaced receipt did not block moves"); return nil
        }
        #expect(throws: Check.self) { try c.run(rows) }
        #expect(throws: Check.self) { try journal.dismiss(record.id) }
        #expect(try Data(contentsOf: scratch) == expected)
    }
}
