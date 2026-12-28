import Foundation
import Testing
@testable import ThoroughlyCore

private let secondFile = String(repeating: "b", count: 32) + ".cache"
private let sibling = String(repeating: "c", count: 32) + ".cache"

/// Only this synthetic host issues independent units. The production resolver has no issuer.
private func fixtureUnits(_ root: URL) throws -> [Rule] {
    let expected = [fixtureCacheFile, secondFile, sibling]
    guard try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == expected else { throw Check.unsafe }
    return expected.map {
        Rule("Synthetic v1", "Tests", root.appendingPathComponent($0), "Regenerable fixture", unit: .independentFile)
    }
}

@Test func twoIndependentFilesAndAnUntouchedSibling() throws {
    try Sandbox().run { s in
        let root = s.rules[0].url
        for name in [secondFile, sibling] { try Data(name.utf8).write(to: root.appendingPathComponent(name)) }
        let rules = try fixtureUnits(root)
        let exact = Set(rules.prefix(2).map(\.id))
        let atomic = ScanSnapshot.build(rules: [s.rules[0]], activity: inactive)
        #expect(SelectionPlan(atomic, selecting: exact) == nil)
        #expect(SelectionPlan(atomic, selecting: [root.path])?.entries.count == 1)
        let snapshot = ScanSnapshot.build(rules: rules, activity: inactive)
        #expect(SelectionPlan(snapshot, selecting: [root.path]) == nil)
        let plan = try #require(SelectionPlan(snapshot, selecting: exact))
        #expect(plan.entries.map(\.id) == exact.sorted())
        #expect(plan.generation != atomic.request.generation)
        let receipt = try TrashCoordinator(journal: s.journal, rules: { _ in rules }, activity: { inactive }) { url in
            let dest = s.root.appendingPathComponent("moved-" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        }.run(plan.entries)
        #expect(receipt.items.map(\.state) == [.moved, .moved])
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [sibling])
        #expect(try Data(contentsOf: root.appendingPathComponent(sibling)) == Data(sibling.utf8))
    }
}

@Test func replacedFileSkipsWithoutPromotingOrReplaying() throws {
    try Sandbox().run { s in
        let fm = FileManager.default
        let root = s.rules[0].url
        for name in [secondFile, sibling] { try Data(name.utf8).write(to: root.appendingPathComponent(name)) }
        let rules = try fixtureUnits(root)
        let scan = ScanSnapshot.build(rules: rules, activity: inactive)
        var state = SelectionState(scan)
        for row in scan.entries where row.id != rules[2].id { state.toggle(row) }
        state.freeze()
        let id = try #require(state.plan?.id)
        let plan = state.consume(id)
        let exact = try #require(plan)
        let replaced = exact.entries[0].rule.url
        try Data("replacement".utf8).write(to: replaced, options: .atomic)
        var calls = [URL]()
        let move = TrashCoordinator(journal: s.journal, rules: { _ in rules }, activity: { inactive }) { url in
            calls.append(url)
            let destination = s.root.appendingPathComponent("adapter")
            try fm.moveItem(at: url, to: destination)
            return destination
        }
        let receipt = try move.run(exact.entries)
        #expect(receipt.items.map(\.state) == [.skipped, .moved])
        #expect(calls == [exact.entries[1].rule.url])
        #expect(try Data(contentsOf: replaced) == Data("replacement".utf8))
        #expect(try Data(contentsOf: rules[2].url) == Data(sibling.utf8))
        #expect(try s.journal.load()?.id == receipt.id)
    }
}

@Test func partialEnumerationDisablesAggregateAndPagesAreBounded() throws {
    try Sandbox().run { s in
        for i in 0...110 {
            try Data().write(to: s.rules[1].url.appendingPathComponent("data_\(i)"))
        }
        let full = ScanSnapshot.build(rules: s.rules, activity: inactive)
        #expect(full.page(offset: 0, limit: Int.max).count == 100)
        #expect(full.page(offset: 100, limit: 100).count == 13)
        #expect(full.page(offset: Int.max, limit: 1).isEmpty)
        let partial = ScanSnapshot.build(rules: s.rules, activity: inactive, discovery: Discovery(limit: 4))
        #expect(partial.coverage == .partial([.budget]))
        #expect(SelectionPlan(partial, selecting: [s.rules[0].id], aggregate: true) == nil)
        #expect(SelectionPlan(partial, selecting: [s.rules[1].id]) == nil)
        let discovery = Discovery(limit: 2)
        #expect(discovery.children(s.rules[1].url).isEmpty)
        #expect(discovery.gaps.contains(.budget))
    }
}

@Test func newerGenerationWinsEvenIfCancelledWorkerFinishesLast() async {
    let coordinator = ScanCoordinator()
    let (started, signal) = AsyncStream.makeStream(of: Bool.self)
    let (release, finish) = AsyncStream.makeStream(of: Bool.self)
    let old = Task {
        await coordinator.scan(ScanRequest()) { request in
            signal.yield(true)
            for await _ in release { break }
            return ScanSnapshot(request, .complete)
        }
    }
    for await _ in started { break }
    let current = await coordinator.scan(ScanRequest(mode: .leftovers)) { ScanSnapshot($0, .complete) }
    finish.finish()
    let stale = await old.value
    #expect(stale.cancelled && stale.entries.isEmpty)
    #expect(current.coverage == .complete && current.request.mode == .leftovers)
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return ScanSnapshot.build(rules: [], activity: inactive)
    }
    #expect(await cancelled.value.cancelled)
}
