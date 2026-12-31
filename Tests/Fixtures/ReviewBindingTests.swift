import SwiftUI
import XCTest
import os
@testable import ThoroughlyCore

/// Unhosted private harness. No production scanner, journal, picker or Trash adapter.
enum Review {
    static let stagingHelp = "Unavailable"
    static func recover() throws -> Receipt? { nil }
    @MainActor static var failDismiss = false
    @MainActor static func dismiss(_ receipt: Receipt) throws {
        if failDismiss { throw CancellationError() }
    }
    static func recoveryMessage(_ error: Error) -> String { "Blocked" }
    @MainActor static var sample: URL?
    @MainActor static var busy: Bool?
    @TaskLocal static var emptyInventory = false
    @TaskLocal static var partialInventory = false
    @TaskLocal static var managerInventory = false
    @TaskLocal static var managerActivityKnown: Bool?
    @MainActor static func scan(_ request: ScanRequest, using coordinator: ScanCoordinator) async -> ScanSnapshot {
        if let managerActivityKnown {
            return await RecoveryFixture.managerScan(request, using: coordinator, activityKnown: managerActivityKnown)
        }
        if managerInventory { return RecoveryFixture.managerInventory(request) }
        if emptyInventory || partialInventory { return RecoveryFixture.inventory(request, partial: partialInventory) }
        if let busy { return RecoveryFixture.preview(request, busy: busy) }
        if let sample, let result = try? RecoveryFixture.accessInventory(request, generated: sample) { return result }
        return RecoveryFixture.websiteInventory(request)
    }
    static let exclusionBusy = OSAllocatedUnfairLock(initialState: false)
    static func withExclusionChange(_ update: () throws -> Void) throws {
        guard !exclusionBusy.withLock({ $0 }) else { throw CancellationError() }
        try update()
    }

    static func moveToTrash(_ entries: [Entry], exclusions: ReviewExclusions) throws -> Receipt {
        if entries.count == 1, entries.first?.independent == true {
            return RecoveryFixture.scopedReceipt(entries, moved: true, saveFailed: true)
        }
        if entries.count == 1, entries.first?.rule.title == "Demo • Preview" {
            return RecoveryFixture.scopedReceipt(entries, moved: calls.scopedMove)
        }
        calls.record(entries.map(\.id))
        throw CancellationError()
    }

    // Dispatch is detached, while assertions and user intent live on MainActor.
    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var batches = [[String]]()
        private var moved = false
        var scopedMove: Bool {
            get { lock.withLock { moved } }
            set { lock.withLock { moved = newValue } }
        }
        func record(_ ids: [String]) { lock.withLock { batches.append(ids) } }
        var all: [[String]] { lock.withLock { batches } }
    }
    static let calls = Calls()
}

@MainActor
final class ReviewBindingTests: XCTestCase {
    func testTemporaryReportIsExplicitAndPreservesSelection() async throws {
        let model = ReviewModel()
        XCTAssertFalse(TemporaryArtifactSession.available)
        model.presentArtifacts()
        XCTAssertNil(model.artifacts)
        model.start()
        try await idle(model)
        let row = try XCTUnwrap(model.selection?.visible.first { $0.selectable })
        model.toggle(row)
        let selected = model.selection?.selected
        let generation = model.selection?.snapshot.request.generation
        let report = try await emptyTemporaryReport()
        let session = TemporaryArtifactSession { publish in publish(report) }
        let manager = PluginManager(model)
        await manager.reload()
        XCTAssertTrue(manager.writable)
        model.presentArtifacts(session)
        XCTAssertTrue(model.artifacts === session)
        XCTAssertFalse(session.running)
        XCTAssertNil(session.report)
        XCTAssertFalse(manager.writable)
        manager.change { _, _ in
            XCTFail("A presented report must prevent a plugin write")
            throw CancellationError()
        }
        XCTAssertFalse(manager.busy)
        XCTAssertTrue(model.artifacts === session)
        model.clear()
        model.review()
        XCTAssertNil(model.plan)
        session.start()
        XCTAssertFalse(manager.writable)
        try await finished(session)
        XCTAssertEqual(session.report?.observed, report.observed)
        XCTAssertFalse(manager.writable)
        session.suspend()
        XCTAssertTrue(model.artifacts === session)
        XCTAssertNotNil(session.message)
        XCTAssertNil(session.report)
        session.start()
        try await finished(session)
        XCTAssertNotNil(session.report)
        model.artifacts = nil
        XCTAssertTrue(manager.writable)
        XCTAssertNil(session.report)
        XCTAssertEqual(model.selection?.selected, selected)
        XCTAssertEqual(model.selection?.snapshot.request.generation, generation)
        XCTAssertTrue(model.mayReview)
    }

    func testTemporaryReportCancellationWaitsForWorkerBeforeReload() async throws {
        let model = ReviewModel()
        let manager = PluginManager(model)
        await manager.reload()
        model.start()
        try await idle(model)
        let row = try XCTUnwrap(model.selection?.visible.first { $0.selectable })
        model.toggle(row)
        let selected = model.selection?.selected
        let report = try await emptyTemporaryReport()
        let release = DispatchSemaphore(value: 0)
        let session = TemporaryArtifactSession { publish in
            guard release.wait(timeout: .now() + 3) == .success else { throw CancellationError() }
            publish(report)
        }
        model.artifacts = session
        session.start()
        session.cancel()
        model.artifacts = nil
        XCTAssertTrue(model.artifactsBusy)
        XCTAssertFalse(manager.writable)
        await manager.reload()
        XCTAssertFalse(model.idle)
        XCTAssertFalse(model.mayPresentArtifacts)
        release.signal()
        try await idle(model)
        await manager.reload()
        XCTAssertTrue(manager.writable)
        XCTAssertNil(session.report)
        XCTAssertFalse(session.failed)
        XCTAssertEqual(model.selection?.selected, selected)
        XCTAssertTrue(model.mayReview)
    }

    func testTemporaryReportWaitsForAcceptedPluginChange() async throws {
        let model = ReviewModel()
        let manager = PluginManager(model)
        await manager.reload()
        XCTAssertTrue(model.mayPresentArtifacts)
        manager.change { _, state in
            await Task.yield()
            XCTAssertFalse(model.mayPresentArtifacts)
            return state
        }
        XCTAssertTrue(manager.busy)
        XCTAssertNotNil(model.artifactBlocker)
        model.presentArtifacts(TemporaryArtifactSession { _ in XCTFail("Unexpected automatic inspection") })
        XCTAssertNotNil(model.artifactMessage)
        XCTAssertNil(model.artifacts)
        XCTAssertFalse(model.mayPresentArtifacts)
        let deadline = ContinuousClock.now + .seconds(3)
        while manager.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(model.mayPresentArtifacts)
        XCTAssertNil(model.artifactBlocker)
    }

    func testPluginInfoClonesToNewUntestedDraftOnly() async throws {
        let model = ReviewModel()
        let manager = PluginManager(model)
        await manager.reload()
        let state = try XCTUnwrap(manager.state)
        let item = try XCTUnwrap(state.items.first { $0.id == "codex-cache" })
        manager.detail = item
        let configuration = try item.configurationJSON()
        XCTAssertTrue(configuration.contains("codex-cache") && configuration.contains("codex-js"))
        manager.clone(item)
        let draft = try XCTUnwrap(manager.draft)
        XCTAssertNil(manager.detail)
        XCTAssertNil(draft.app)
        XCTAssertNil(draft.preview)
        XCTAssertNil(draft.replacing)
        XCTAssertNil(draft.source)
        XCTAssertEqual(draft.clonedFrom, .builtin)
        XCTAssertEqual(draft.document.application.bundleID, "com.openai.codex")
        XCTAssertTrue(draft.document.id.hasPrefix("personal."))
        XCTAssertThrowsError(try draft.choose(PluginHost.chooseApp()))
        draft.document.name = "Customized"
        manager.draft = nil
        XCTAssertEqual(try item.configurationJSON(), configuration)
        let stored = await manager.store.load()
        XCTAssertEqual(state, stored)
        let report = try await emptyTemporaryReport()
        model.artifacts = TemporaryArtifactSession { $0(report) }
        manager.clone(item)
        XCTAssertNil(manager.draft)
    }

    func testTemporaryReportRetiresWorkAndReportsFailure() async throws {
        let model = ReviewModel()
        let report = try await emptyTemporaryReport()
        let session = TemporaryArtifactSession { publish in publish(report) }
        model.artifacts = session
        session.start()
        XCTAssertTrue(session.running)
        model.pluginsChanged()
        XCTAssertNil(model.artifacts)
        XCTAssertFalse(session.running)
        let failed = TemporaryArtifactSession { _ in throw CancellationError() }
        model.artifacts = failed
        failed.start()
        try await finished(failed)
        XCTAssertTrue(failed.failed)
        XCTAssertNil(session.report)
        XCTAssertNil(failed.report)
        model.closeWindow()
        XCTAssertNil(model.artifacts)
        XCTAssertFalse(failed.failed)
    }

    private func emptyTemporaryReport() async throws -> TemporaryArtifactInspector.Report {
        // Fixture store only. An empty family request admits neither temporary root.
        let request = TemporaryArtifactInspector.Request(families: [], plugins: await PluginHost.store.load(),
                                                         exclusions: ReviewExclusions(), knownUse: [])
        return try TemporaryArtifactInspector().inspect(request) { request }
    }

    private func finished(_ session: TemporaryArtifactSession) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while session.running && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(session.running)
    }

    func testManagerMeasurementsAreUnverifiedAndSeparateFromGuide() async throws {
        for known in [false, true] {
            let model = ReviewModel()
            let started = Date()
            Review.$managerActivityKnown.withValue(known) { model.start() }
            try await idle(model)
            let state = try XCTUnwrap(model.selection)
            XCTAssertEqual(state.complete, known)
            for manager in [PackageManager.homebrew, .uv] {
                let row = try XCTUnwrap(state.visible.first { $0.packageLayout == manager })
                model.details = row
                let guide = try XCTUnwrap(ManagerCommands(row))
                let result = await model.packageEvidence(for: row, revision: model.inspectorRevision)
                let facts = try XCTUnwrap(result)
                XCTAssertEqual(facts.scannedFolder.path, row.id)
                XCTAssertEqual(facts.generation, state.snapshot.request.generation)
                XCTAssertTrue((started...Date()).contains(facts.scannedAt))
                XCTAssertEqual(facts.allocatedBytes, 0)
                XCTAssertEqual(facts.fileCount, manager == .homebrew ? 1 : 2)
                XCTAssertEqual(facts.isPartial, !known)
                XCTAssertEqual(facts.activityLabel, known ? (manager == .uv ? "In use" : "No use observed") : "Unavailable")
                XCTAssertTrue(facts.scopeNote.contains(manager == .homebrew ? "downloads" : "uv"))
                XCTAssertFalse(facts.managerVerified)
                XCTAssertTrue(guide.reported.isEmpty)
                XCTAssertFalse(guide.matches || guide.acknowledged)
                XCTAssertTrue(model.selection?.selected.isEmpty == true)
                XCTAssertNil(model.plan)
                if !known { XCTAssertFalse(row.selectable) }
            }
        }
    }

    func testManagerEvidenceRejectsRetiredPresentations() async throws {
        let model = ReviewModel()
        Review.$managerActivityKnown.withValue(false) { model.start() }
        try await idle(model)
        let row = try XCTUnwrap(model.selection?.visible.first { $0.packageLayout == .uv })
        model.details = row
        let old = model.inspectorRevision
        model.details = nil
        model.details = row
        let retired = await model.packageEvidence(for: row, revision: old)
        XCTAssertNil(retired)
        let reopened = await model.packageEvidence(for: row, revision: model.inspectorRevision)
        XCTAssertNotNil(reopened)
        model.query = "sample.whl"
        XCTAssertEqual(model.selection?.visible.count, 1)
        let child = await model.packageEvidence(for: row, revision: model.inspectorRevision)
        XCTAssertNil(child)
        model.query = ""
        let cancelled = await Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return await model.packageEvidence(for: row, revision: model.inspectorRevision)
        }.value
        XCTAssertNil(cancelled)
        model.pluginsChanged()
        let stale = await model.packageEvidence(for: row, revision: model.inspectorRevision)
        XCTAssertNil(stale)
    }

    func testManualCommandsRequireExactLocationAndCurrentReview() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = ReviewModel()
        Review.$managerInventory.withValue(true) { model.start() }
        try await idle(model)
        let state = try XCTUnwrap(model.selection)
        let scan = state.snapshot.request.generation
        for manager in [PackageManager.homebrew, .uv] {
            let row = try XCTUnwrap(state.visible.first { $0.rule.packageManager == manager })
            model.details = row
            let guide = try XCTUnwrap(ManagerCommands(row))
            func current() -> Bool { model.acceptsManualGuide(row, scan: scan) }
            let brew = manager == .homebrew
            let copied0 = await guide.copy(guide.begin(guide.location), to: board, current: current)
            XCTAssertTrue(copied0)
            XCTAssertEqual(board.string(forType: .string), brew ? "brew --cache" : "uv cache dir")
            XCTAssertEqual(guide.expected, brew ? row.rule.url.deletingLastPathComponent().path : row.rule.url.path)
            for suffix in ["/downloads", "-other", "\nextra", "/..", " "] {
                guide.reported = guide.expected + suffix
                guide.acknowledged = true
                let copied1 = await guide.copy(guide.begin(guide.check), to: board, current: current)
                XCTAssertFalse(copied1)
                let copied2 = await guide.copy(guide.begin(guide.cleanup), to: board, current: current)
                XCTAssertFalse(copied2)
            }
            guide.reported = guide.expected
            XCTAssertFalse(guide.acknowledged)
            let copied3 = await guide.copy(guide.begin(guide.check), to: board, current: current)
            XCTAssertTrue(copied3)
            XCTAssertEqual(board.string(forType: .string), brew ? "HOMEBREW_NO_AUTOREMOVE=1 brew cleanup --dry-run" : "uv cache size")
            let copied4 = await guide.copy(guide.begin(guide.cleanup), to: board, current: current)
            XCTAssertFalse(copied4)
            guide.acknowledged = true
            let other = try ManagerStrategy(brew ? .uv : .homebrew)
            let copied5 = await guide.copy(guide.begin(other.manual(.cleanup)), to: board, current: current)
            XCTAssertFalse(copied5)
            let copied6 = await guide.copy(guide.begin(guide.cleanup + " --force"), to: board, current: current)
            XCTAssertFalse(copied6)
            // Withdraw at the final live review check, after initial validation.
            let before = board.changeCount
            for revoke in [{ guide.acknowledged = false }, { guide.reported = guide.expected + "-other" },
                           { guide.cancel() }, { _ = guide.begin(guide.cleanup) },
                           { guide.acknowledged = false; guide.acknowledged = true }] {
                guide.reported = guide.expected
                guide.acknowledged = true
                var checks = 0
                let result = await guide.copy(guide.begin(guide.cleanup), to: board) {
                    checks += 1
                    if checks == 2 { revoke() }
                    return current()
                }
                XCTAssertEqual(checks, 2)
                XCTAssertFalse(result)
                XCTAssertEqual(board.changeCount, before)
            }
            Review.exclusionBusy.withLock { $0 = true }
            let leased = await guide.copy(guide.begin(guide.cleanup), to: board, current: current)
            Review.exclusionBusy.withLock { $0 = false }
            XCTAssertFalse(leased)
            XCTAssertEqual(board.changeCount, before)
            let copied7 = await guide.copy(guide.begin(guide.cleanup), to: board, current: current)
            XCTAssertTrue(copied7)
            let literal = brew ? "HOMEBREW_NO_AUTOREMOVE=1 brew cleanup" : "uv cache prune"
            XCTAssertEqual(board.string(forType: .string), literal)
            let count = board.changeCount
            let changed = row.rule.url.appending(path: "changed")
            var checks = 0
            let stale = await guide.copy(guide.begin(guide.cleanup), to: board) {
                checks += 1
                if checks == 2 {
                    do { try Data([1]).write(to: changed, options: .withoutOverwriting) }
                    catch { XCTFail("Could not change the disposable store") }
                }
                return current()
            }
            XCTAssertEqual(checks, 2)
            try FileManager.default.removeItem(at: changed)
            XCTAssertFalse(stale)
            XCTAssertEqual(board.changeCount, count)
            model.details = nil
            let copied8 = await guide.copy(guide.begin(guide.location), to: board, current: current)
            XCTAssertFalse(copied8)
            XCTAssertEqual(board.string(forType: .string), literal)
            XCTAssertTrue(model.selection?.selected.isEmpty == true)
        }
        for manager in [PackageManager.homebrew, .uv] {
            let row = try XCTUnwrap(state.visible.first { $0.rule.packageManager == manager })
            let changed = row.rule.url.appending(path: "unexpected")
            try Data([1]).write(to: changed, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: changed) }
            let changedState = SelectionState(RecoveryFixture.managerInventory(ScanRequest()))
            let unknown = try XCTUnwrap(changedState.visible.first { $0.rule.packageManager == manager })
            XCTAssertNil(unknown.packageLayout)
            let diagnostic = try XCTUnwrap(ManagerCommands(unknown))
            diagnostic.reported = diagnostic.expected
            diagnostic.acknowledged = true
            for line in [diagnostic.location, diagnostic.check] {
                let copied = await diagnostic.copy(diagnostic.begin(line), to: board) { true }
                XCTAssertTrue(copied)
                XCTAssertEqual(board.string(forType: .string), line)
            }
            let denied = await diagnostic.copy(diagnostic.begin(diagnostic.cleanup), to: board) { true }
            XCTAssertFalse(denied)
            XCTAssertEqual(board.string(forType: .string), diagnostic.check)
        }
        let marker = try XCTUnwrap(state.visible.first { $0.tombstoneCount == 2 })
        XCTAssertNil(ManagerCommands(marker))
        let row = try XCTUnwrap(state.visible.first { $0.rule.packageManager == .uv })
        model.pluginsChanged()
        XCTAssertFalse(model.acceptsManualGuide(row, scan: scan))
    }

    func testRemovingAnExclusionInAnotherCopyCannotReviveAnApproval() async throws {
        let domain = "local.thoroughly.settings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let first = ReviewModel(preferences: defaults)
        let other = ReviewModel(preferences: try XCTUnwrap(UserDefaults(suiteName: domain)))
        first.start()
        other.start()
        try await idle(first)
        try await idle(other)
        let row = try XCTUnwrap(first.selection?.visible.first(where: \.selectable))
        first.toggle(row)
        first.review()
        let plan = try XCTUnwrap(first.plan)
        let rule = ResultExclusion(.app, row.appName)
        other.exclusionDraft = rule
        other.saveExclusion(rule)
        other.removeExclusion(rule)
        XCTAssertTrue(other.resultExclusions.isEmpty)
        first.confirm(plan.id)
        XCTAssertTrue(first.idle)
        XCTAssertNil(first.selection)
        XCTAssertFalse(first.reviewing)
    }

    func testOtherCopyInvalidatesApprovalAndCannotBeOverwritten() async throws {
        let domain = "local.thoroughly.settings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let first = ReviewModel(preferences: defaults)
        let other = ReviewModel(preferences: try XCTUnwrap(UserDefaults(suiteName: domain)))
        let stale = ReviewModel(preferences: defaults)
        first.start()
        other.start()
        try await idle(first)
        try await idle(other)
        let row = try XCTUnwrap(first.selection?.visible.first(where: \.selectable))
        first.toggle(row)
        first.review()
        let plan = try XCTUnwrap(first.plan)
        let rule = ResultExclusion(.app, row.appName)
        other.exclusionDraft = rule
        other.saveExclusion(rule)
        first.confirm(plan.id)
        XCTAssertNil(first.selection)
        XCTAssertTrue(first.idle)
        XCTAssertFalse(first.reviewing)
        stale.exclude(ScanLocation(rawValue: ".npm")!, enabled: true)
        XCTAssertEqual(stale.resultExclusions, [rule])
        XCTAssertTrue(stale.exclusions.isEmpty)
        first.start()
        try await idle(first)
        XCTAssertEqual(first.selection?.excludedCount, 4)
        XCTAssertFalse(first.mayReview)
    }

    func testExclusionsInvalidateApprovalPersistAndReverseOnlyOnFreshScan() async throws {
        let domain = "local.thoroughly.settings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = ReviewModel(preferences: defaults)
        let rule = ResultExclusion(.path, "*/Images/*.webp")
        model.start()
        try await idle(model)
        let row = try XCTUnwrap(model.selection?.preview(rule).first)
        model.toggle(row)
        model.review()
        let plan = try XCTUnwrap(model.plan)
        model.clear()
        model.selectAll()
        XCTAssertEqual(model.plan?.id, plan.id)
        XCTAssertEqual(model.selection?.selected, [row.id])
        model.exclusionDraft = rule
        model.saveExclusion(rule)
        XCTAssertTrue(model.resultExclusions.isEmpty)
        model.cancel()
        model.saveExclusion(rule)
        XCTAssertTrue(model.resultExclusions.isEmpty)
        model.clear()
        model.saveExclusion(rule)
        XCTAssertNil(model.selection)
        model.confirm(plan.id)
        XCTAssertTrue(model.idle)
        let next = ReviewModel(preferences: defaults)
        next.start()
        try await idle(next)
        XCTAssertEqual(next.selection?.excludedCount, 1)
        next.filter = .excluded
        XCTAssertEqual(next.selection?.visible.map(\.id), [row.id])
        next.toggle(row)
        XCTAssertFalse(next.mayReview)
        next.removeExclusion(rule)
        XCTAssertNil(next.selection)
        next.start()
        try await idle(next)
        XCTAssertEqual(next.selection?.excludedCount, 0)
        XCTAssertFalse(next.mayReview)
        XCTAssertTrue(ReviewModel(preferences: defaults).resultExclusions.isEmpty)
        defaults.set(Data([0]), forKey: "resultExclusions")
        let invalid = ReviewModel(preferences: defaults)
        invalid.start()
        XCTAssertTrue(invalid.invalidExclusions && invalid.idle)
        XCTAssertNil(invalid.selection)
        invalid.resetInvalidExclusions()
        XCTAssertFalse(ReviewModel(preferences: defaults).invalidExclusions)
    }

    func testRecordedChordsRoundTripAndYieldToSearch() {
        let model = ReviewModel()
        for action in ReviewHotkey.allCases {
            let standard = model.shortcut(action)
            XCTAssertEqual(standard.map { ReviewHotkey.chord($0.key, $0.modifiers) }, action.standard)
        }
        let chord = ReviewHotkey.chord("c", [.control, .option, .shift])
        XCTAssertEqual(chord, "⌃⌥⇧C")
        model.hotkeys[.type] = chord
        XCTAssertEqual(model.shortcut(.type), KeyboardShortcut("c", modifiers: [.control, .option, .shift]))
        model.hotkeys[.rescan] = "⌃⇧A"
        model.showingSearch = true
        XCTAssertNil(model.shortcut(.rescan))
        XCTAssertNil(model.shortcut(.selectAll))
        XCTAssertNil(model.shortcut(.type))
        XCTAssertNotNil(model.shortcut(.clearFilters))
        model.hotkeys[.clearFilters] = "⌘7"
        XCTAssertEqual(model.shortcut(.clearFilters), KeyboardShortcut("7", modifiers: .command))
        model.hotkeys[.clearFilters] = "⌃⇧E"
        XCTAssertNil(model.shortcut(.clearFilters))
        model.showingSearch = false
        XCTAssertEqual(model.shortcut(.rescan), KeyboardShortcut("a", modifiers: [.control, .shift]))
        for key in ["⌘Q", "⌘X", "⌘W", "⌘Z", "⌘A", "W", "⇧Q", "⌘⌘A"] {
            XCTAssertFalse(ReviewHotkey.rescan.accepts(key))
        }
    }

    func testHotkeysRejectConflictsPersistAndReset() throws {
        let domain = "local.thoroughly.hotkeys." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = ReviewModel(preferences: defaults)
        model.hotkeys[.type] = "⌘1"
        model.hotkeys[.selectAll] = "⌘Q"
        XCTAssertTrue(model.hotkeys.overrides.isEmpty)
        model.hotkeys[.type] = "⌘6"
        model.hotkeys[.selectAll] = "⌥⌘9"
        model.hotkeys[.clear] = ""
        let reopened = ReviewModel(preferences: defaults)
        XCTAssertEqual(reopened.hotkeys, model.hotkeys)
        XCTAssertEqual(reopened.hotkeys.shortcut(.type), KeyboardShortcut("6"))
        XCTAssertEqual(reopened.hotkeys.shortcut(.selectAll), KeyboardShortcut("9", modifiers: [.command, .option]))
        XCTAssertNil(reopened.hotkeys.shortcut(.clear))
        reopened.hotkeys = ReviewHotkeys()
        XCTAssertEqual(ReviewModel(preferences: defaults).hotkeys, ReviewHotkeys())
        defaults.set(["primary": "⌘1"], forKey: "reviewHotkeys")
        XCTAssertEqual(ReviewModel(preferences: defaults).hotkeys, ReviewHotkeys())
    }

    func testSettingsPersistWithoutTransferringSelectionOrConfirmation() async throws {
        let domain = "local.thoroughly.settings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = ReviewModel(preferences: defaults)
        XCTAssertEqual(model.appearance, .system)
        XCTAssertTrue(model.exclusions.isEmpty)
        model.appearance = .dark
        model.defaultGrouping = .location
        model.start()
        model.exclude(ScanLocation(rawValue: ".npm")!, enabled: true)
        XCTAssertTrue(model.exclusions.isEmpty)
        try await idle(model)
        XCTAssertEqual(model.selection?.grouping, .location)
        let row = try XCTUnwrap(model.selection?.visible.first(where: \.selectable))
        model.toggle(row)
        model.exclude(ScanLocation(rawValue: ".npm")!, enabled: true)
        XCTAssertTrue(model.exclusions.isEmpty)
        model.review()
        let plan = try XCTUnwrap(model.plan)
        model.exclude(ScanLocation(rawValue: ".npm")!, enabled: true)
        XCTAssertTrue(model.exclusions.isEmpty)
        model.cancel()
        model.clear()
        model.exclude(ScanLocation(rawValue: ".npm")!, enabled: true)
        XCTAssertNil(model.selection)
        model.confirm(plan.id)
        XCTAssertTrue(model.idle)
        let next = ReviewModel(preferences: defaults)
        XCTAssertEqual(next.appearance, .dark)
        XCTAssertEqual(next.defaultGrouping, .location)
        XCTAssertEqual(next.exclusions, [ScanLocation(rawValue: ".npm")!])
        next.exclude(ScanLocation(rawValue: ".npm")!, enabled: false)
        XCTAssertTrue(ReviewModel(preferences: defaults).exclusions.isEmpty)
    }

    func testAboutMatchesBuiltProduct() throws {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let app = try XCTUnwrap(Bundle(url: products.appendingPathComponent("Thoroughly.app")))
        let version = try XCTUnwrap(app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let build = try XCTUnwrap(app.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        XCTAssertTrue(AboutThoroughly.version(app).contains("\(version) (\(build))"))
        XCTAssertEqual(AboutThoroughly.repository.absoluteString, "https://github.com/eriezelagera/thoroughly-app")
    }

    private func idle(_ model: ReviewModel) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !model.idle && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(model.idle)
    }

    func testUnwrittenDestinationSurvivesDismissFailureRetryAndReopen() async throws {
        let model = ReviewModel()
        model.recover()
        model.start()
        try await idle(model)
        model.toggle(try XCTUnwrap(model.selection?.visible.first))
        model.review()
        model.confirm(try XCTUnwrap(model.plan).id)
        try await idle(model)
        let record = try XCTUnwrap(model.receipt)
        XCTAssertTrue(record.persistenceFailed)
        let destination = try XCTUnwrap(record.items.first?.destination)
        Review.failDismiss = true
        model.dismissReceipt(record)
        Review.failDismiss = false
        XCTAssertNotNil(model.journalError)
        model.retryReceipt()
        XCTAssertEqual(model.receipt?.items.first?.destination, destination)
        model.closeWindow()
        model.recover()
        XCTAssertEqual(model.receipt?.id, record.id)
        XCTAssertEqual(model.receipt?.items.first?.destination, destination)
        XCTAssertTrue(model.showingReceipt)
        XCTAssertFalse(model.mayChoose)
        model.dismissReceipt(record)
        XCTAssertNil(model.receipt)
        XCTAssertNil(model.journalError)
    }

    func testLocationRepairKeepsKnownLocationsAndSavedPatterns() throws {
        let domain = "local.thoroughly.settings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let rules = [ResultExclusion(.filename, "*.webp")]
        defaults.set(try JSONEncoder().encode(rules), forKey: "resultExclusions")
        defaults.set([".npm", "unknown"], forKey: "excludedScanLocations")
        let model = ReviewModel(preferences: defaults)
        model.start()
        XCTAssertTrue(model.invalidExclusions && model.idle)
        XCTAssertNil(model.selection)
        model.resetInvalidExclusions()
        let saved = ReviewModel(preferences: defaults)
        XCTAssertFalse(saved.invalidExclusions)
        XCTAssertEqual(saved.resultExclusions, rules)
        XCTAssertEqual(saved.exclusions, [ScanLocation(rawValue: ".npm")!])

        defaults.set(".npm", forKey: "excludedScanLocations")
        let repaired = try DashboardSession().resetExclusions(ReviewExclusions(defaults), in: defaults)
        XCTAssertEqual(repaired.locations, [ScanLocation(rawValue: ".npm")!])
        XCTAssertEqual(repaired.rules, rules)
        XCTAssertEqual(defaults.stringArray(forKey: "excludedScanLocations"), [".npm"])
    }

    func testRollbackResetsOnlyUnreadableExclusionsAndPreservesFixedLocations() throws {
        let domain = "local.thoroughly.settings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set([".npm"], forKey: "excludedScanLocations")
        defaults.set(Data([0]), forKey: "resultExclusions")
        let invalid = ReviewExclusions(defaults)
        XCTAssertNil(invalid.rules)
        let session = DashboardSession()
        session.journalMessage = "blocked"
        XCTAssertThrowsError(try session.resetExclusions(invalid, in: defaults))
        session.journalMessage = ""
        let saved = try session.resetExclusions(invalid, in: defaults)
        XCTAssertEqual(saved.locations, [ScanLocation(rawValue: ".npm")!])
        XCTAssertEqual(saved.rules, [])
        XCTAssertEqual(saved, ReviewExclusions(defaults))
        XCTAssertThrowsError(try session.resetExclusions(invalid, in: defaults))
        XCTAssertThrowsError(try session.resetExclusions(saved, in: defaults))
    }

    func testRollbackRetainsWorkerAndDestinationWhenWindowIsRecreated() async throws {
        let session = DashboardSession()
        let first = Dashboard(session: session)
        let rows = RecoveryFixture.websiteInventory(ScanRequest()).entries
        let result = RecoveryFixture.scopedReceipt([rows[0]], moved: true, saveFailed: true)
        first.session.worker = Task { result }
        first.session.closeWindow()
        let reopened = Dashboard(session: session)
        let task = try XCTUnwrap(reopened.session.worker)
        XCTAssertTrue(task.isCancelled)
        let live = try await task.value
        first.session.worker = nil
        first.session.recovery.retain(live)
        Review.failDismiss = true
        defer { Review.failDismiss = false }
        XCTAssertThrowsError(try reopened.session.recovery.dismiss(live))
        try reopened.session.recovery.reload()
        let retained = try XCTUnwrap(reopened.session.recovery.record)
        XCTAssertEqual(retained.id, result.id)
        XCTAssertEqual(retained.items.first?.destination?.path, "/Example/.Trash/Preview")
        Review.failDismiss = false
        try reopened.session.recovery.dismiss(retained)
        XCTAssertNil(first.session.recovery.record)
    }

    func testIdleOwnerRequiresFreshUnselectedScan() async throws {
        Review.busy = true
        defer { Review.busy = nil }
        let model = ReviewModel()
        model.start()
        try await idle(model)
        let locked = try XCTUnwrap(model.selection?.visible.first)
        XCTAssertEqual(locked.accessState, .inUse)
        XCTAssertNil(locked.inspectionTarget)
        Review.busy = false
        model.toggle(locked)
        XCTAssertFalse(model.mayReview)
        model.rescan()
        try await idle(model)
        let available = try XCTUnwrap(model.selection?.visible.first)
        XCTAssertEqual(available.id, locked.id)
        XCTAssertTrue(available.selectable)
        XCTAssertFalse(model.mayReview)
    }

    func testPathActionsRequireOneUnchangedInstallation() throws {
        let (first, _) = try RecoveryFixture.discoveryBinding(withFolders: false)
        let (second, _) = try RecoveryFixture.discoveryBinding(withFolders: false)
        var state = SelectionState(RecoveryFixture.pathInventory())
        var installed = [first]
        func commands() -> ResultPathActions {
            .app("Studio", in: state, current: { state }, applications: { _ in installed })
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var revealed = [URL]()
        func rejected(_ actions: ResultPathActions) {
            XCTAssertFalse(actions.reveal { revealed = $0 })
            XCTAssertFalse(actions.copy(to: board))
            XCTAssertTrue(revealed.isEmpty)
            XCTAssertEqual(board.string(forType: .string), "unchanged")
        }
        let menu = commands()
        XCTAssertTrue(menu.reveal { revealed = $0 })
        XCTAssertEqual(revealed, [first])
        XCTAssertTrue(menu.copy(to: board))
        XCTAssertEqual(board.string(forType: .string), first.path)
        revealed = []
        board.clearContents()
        XCTAssertTrue(board.setString("unchanged", forType: .string))
        installed = []
        rejected(menu)
        installed = [first, second]
        rejected(commands())
        installed = [second]
        rejected(menu)
        installed = [first]
        let plist = first.appendingPathComponent("Contents/Info.plist")
        try Data(contentsOf: plist).write(to: plist, options: .atomic)
        rejected(menu)

        let reopened = commands()
        XCTAssertEqual(reopened.url, first)
        let fm = FileManager.default
        let old = first.deletingLastPathComponent().appendingPathComponent("Previous.app")
        try fm.moveItem(at: first, to: old)
        try fm.createDirectory(at: first, withIntermediateDirectories: false)
        try fm.moveItem(at: old.appendingPathComponent("Contents"), to: first.appendingPathComponent("Contents"))
        rejected(reopened)
        let beforeRescan = commands()
        XCTAssertEqual(beforeRescan.url, first)
        state = SelectionState(RecoveryFixture.pathInventory(conflict: true))
        state.query = "paperstudio"
        XCTAssertEqual(state.visible.count, 1)
        rejected(beforeRescan)
        XCTAssertNil(commands().url)
        rejected(commands())
    }

    func testFileCommandsRequireTheCurrentFileAndParent() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let web = SelectionState(RecoveryFixture.websiteInventory(ScanRequest()))
        let image = try XCTUnwrap(web.visible.first { !$0.isFolder })
        let nested = SelectionState(RecoveryFixture.inspectedInventory(ScanRequest()))
        let folder = try XCTUnwrap(nested.visible.first)
        let child = try XCTUnwrap(nested.children(of: folder).first)
        for (state, row, url) in [(web, image, image.rule.url), (nested, folder, child.url)] {
            var current: SelectionState? = state
            let actions = ResultPathActions.file(url, of: row, in: state, current: { current })
            var revealed = [URL]()
            XCTAssertTrue(actions.reveal { revealed = $0 })
            XCTAssertEqual(revealed, [url])
            XCTAssertTrue(actions.copy(to: board))
            XCTAssertEqual(board.string(forType: .string), url.path)
            XCTAssertTrue(state.selected.isEmpty)
            let wrong = ResultPathActions.file(url.deletingLastPathComponent(), of: row,
                                               in: state, current: { state })
            XCTAssertFalse(wrong.reveal { _ in XCTFail("Revealed a parent") })
            XCTAssertFalse(wrong.copy(to: board))
            current = SelectionState(RecoveryFixture.inspectedInventory(ScanRequest()))
            XCTAssertFalse(actions.reveal { _ in XCTFail("Revealed a stale result") })
            current = nil
            XCTAssertFalse(actions.copy(to: board))
            XCTAssertEqual(board.string(forType: .string), url.path)
        }
        XCTAssertEqual(nested.snapshot.entries.map(\.id), [folder.id])
    }

    func testFolderCommandsUseTheDisplayedPath() throws {
        let state = SelectionState(RecoveryFixture.websiteInventory(ScanRequest()))
        let image = try XCTUnwrap(state.visible.first { !$0.isFolder })
        let folder = try XCTUnwrap(state.visible.first { $0.isFolder })
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for (url, path) in [(URL(fileURLWithPath: image.location), "/Example/Safari/Website Cache/Images"),
                            (folder.rule.url, "/Example/Safari/Cookies")] {
            let actions = ResultPathActions.folder(url, in: state, current: { state })
            XCTAssertTrue(actions.reveal { XCTAssertEqual($0.map(\.path), [path]) })
            XCTAssertTrue(actions.copy(to: board))
            XCTAssertEqual(board.string(forType: .string), path)
        }
    }

    func testIconLookupRejectsAmbiguousAndMismatchedApps() throws {
        let rows = RecoveryFixture.websiteInventory(ScanRequest()).entries
        let safari = try XCTUnwrap(ApplicationIcon.hint(for: rows))
        XCTAssertEqual(safari.bundleID, "com.apple.Safari")
        XCTAssertNil(ApplicationIcon.image(safari) { _ in [] })
        let (other, _) = try RecoveryFixture.discoveryBinding()
        XCTAssertNil(ApplicationIcon.image(safari) { _ in [other] })
        let candidates = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: safari.bundleID)
        if candidates.count == 1, let installed = candidates.first {
            XCTAssertNil(ApplicationIcon.image(safari) { _ in [installed, other] })
            let image = try XCTUnwrap(ApplicationIcon.image(safari))
            XCTAssertTrue(image.isValid)
            XCTAssertTrue(image === ApplicationIcon.image(safari))
        }
    }

    func testReviewAppearanceAndMixedGroupAccessibility() async throws {
        for dark in [false, true] {
            let model = ReviewModel()
            model.start()
            try await idle(model)
            let rows = try XCTUnwrap(model.selection?.visible)
            model.toggle(rows[0])
            model.toggle(rows[2])
            func path(_ components: String...) -> String {
                components.map { "\($0.utf8.count):\($0)" }.joined()
            }
            model.expanded = [path("Safari"), path("Safari", "Website Cache"),
                              path("Safari", "Website Cache", rows[0].location),
                              path("Safari", "Cookies and Site Data")]
            let size = NSSize(width: dark ? 540 : 820, height: 560)
            let host = NSHostingView(rootView: ReviewWindow(model: model)
                .frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, dark ? .dark : .light))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
            attachment.name = dark ? "Review-dark" : "Review-light"
            attachment.lifetime = .keepAlways
            add(attachment)
            func buttons(in view: NSView) -> [NSButton] {
                view.subviews.compactMap { $0 as? NSButton } + view.subviews.flatMap { buttons(in: $0) }
            }
            let group = try XCTUnwrap(buttons(in: host).first {
                $0.accessibilityLabel()?.contains("Safari") == true && $0.allowsMixedState
            })
            XCTAssertEqual(group.state, .mixed)
            XCTAssertEqual(group.accessibilityValueDescription(), "Mixed")
            XCTAssertTrue(group.isEnabled)
            let protected = try XCTUnwrap(buttons(in: host).first {
                $0.accessibilityLabel()?.contains("Cookies and Site Data") == true && $0.allowsMixedState
            })
            XCTAssertFalse(protected.isEnabled)
            XCTAssertFalse(protected.isAccessibilityEnabled())
            XCTAssertEqual(protected.accessibilityValueDescription(), "Unavailable")
            for (name, value) in [("header-background.webp", "Checked"),
                                  ("product-gallery.avif", "Unchecked"),
                                  ("thumbnail-sprite.png", "Checked")] {
                let file = try XCTUnwrap(buttons(in: host).first {
                    $0.accessibilityLabel() == "Select \(name)"
                })
                XCTAssertEqual(file.accessibilityValueDescription(), value)
            }
            XCTAssertEqual(model.selection?.selectedBytes, 104_000_000)
        }
    }

    func testConfirmedFilterIsClearedOnReturnHome() async throws {
        let model = ReviewModel()
        let url = URL(fileURLWithPath: "/Example/Safari")
        model.start(confirmedFilter: url)
        try await idle(model)
        XCTAssertEqual(model.selection?.snapshot.request.dropped, url)
        XCTAssertFalse(model.mayReview)
        model.home()
        XCTAssertNil(model.drop)
        XCTAssertNil(model.selection)
    }

    func testReviewBindsExactHiddenSelectionOnce() async throws {
        let model = ReviewModel()
        model.start()
        try await idle(model)
        let rows = try XCTUnwrap(model.selection?.visible)
        XCTAssertEqual(rows.count, 4)
        model.toggle(rows[0])
        model.toggle(rows[2])
        model.toggle(rows[3])
        model.grouping = .location
        model.query = "header"
        XCTAssertEqual(model.selection?.hiddenCount, 1)
        XCTAssertEqual(model.selection?.selectedBytes, 104_000_000)
        model.review()
        let sheet = NSHostingView(rootView: ConfirmationSheet(model: model))
        XCTAssertGreaterThan(sheet.fittingSize.height, 300)
        let first = try XCTUnwrap(model.plan)
        model.cancel()
        model.confirm(first.id)
        XCTAssertTrue(Review.calls.all.isEmpty)
        model.review()
        let current = try XCTUnwrap(model.plan)
        model.confirm(current.id)
        model.confirm(current.id)
        try await idle(model)
        XCTAssertEqual(Review.calls.all, [[rows[0].id, rows[2].id]])
        XCTAssertNil(model.plan)
        XCTAssertFalse(model.mayChoose)
    }

    func testCancelAndRescanInvalidateReview() async throws {
        let model = ReviewModel()
        model.start()
        model.stop()
        XCTAssertNil(model.selection)
        model.start()
        try await idle(model)
        let row = try XCTUnwrap(model.selection?.visible.first)
        model.toggle(row)
        model.review()
        let plan = try XCTUnwrap(model.plan)
        model.remove(row)
        XCTAssertFalse(model.reviewing)
        model.rescan()
        try await idle(model)
        model.confirm(plan.id)
        XCTAssertNil(model.plan)
        XCTAssertEqual(model.selection?.selected.count, 0)
        XCTAssertNotEqual(model.selection?.snapshot.request.generation, plan.generation)
    }

    func testExplicitGrantWrongFolderCancelAndRevocation() async throws {
        let fm = FileManager.default
        // Match PathSafety's exact descriptor path even when Foundation aliases /private/var.
        let raw = try XCTUnwrap(realpath(fm.temporaryDirectory.path, nil))
        defer { free(raw) }
        let root = URL(fileURLWithPath: String(cString: raw), isDirectory: true)
            .appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer {
            FolderPicker.response = nil
            Review.sample = nil
            Review.calls.scopedMove = false
            try? fm.removeItem(at: root)
        }
        Review.sample = root
        var requests = 0
        FolderPicker.response = { _ in requests += 1; return nil }
        let model = ReviewModel()
        model.recover()
        model.start()
        try await idle(model)
        XCTAssertEqual(requests, 0)
        let blocked = try XCTUnwrap(model.selection?.visible.first)
        let unaffected = try XCTUnwrap(model.selection?.visible.last)
        XCTAssertEqual(blocked.accessState, .needed)
        _ = try XCTUnwrap(blocked.inspectionTarget)
        model.toggle(unaffected)
        model.grant(blocked)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(model.selection?.selected, [unaffected.id])
        FolderPicker.response = { _ in requests += 1; return root }
        model.grant(blocked)
        XCTAssertEqual(requests, 2)
        XCTAssertNil(model.requestedFolder)
        XCTAssertEqual(model.selection?.selected, [unaffected.id])
        FolderPicker.response = { url in requests += 1; return url }
        model.grant(blocked)
        try await idle(model)
        XCTAssertEqual(requests, 3)
        XCTAssertEqual(model.selection?.visible.count, 1)
        XCTAssertFalse(model.mayReview)
        let granted = try XCTUnwrap(model.selection?.visible.first)
        _ = try XCTUnwrap(model.requestedFolder)
        XCTAssertEqual(granted.id, blocked.id)
        model.toggle(granted)
        model.review()
        let plan = try XCTUnwrap(model.plan)
        try fm.moveItem(at: granted.rule.url, to: root.appendingPathComponent("moved"))
        let calls = Review.calls.all
        model.confirm(plan.id)
        XCTAssertNil(model.plan)
        XCTAssertFalse(model.reviewing)
        XCTAssertNil(model.requestedFolder)
        XCTAssertEqual(requests, 3)
        XCTAssertEqual(Review.calls.all, calls)

        // Re-grant a generated folder. Close synchronously before the main actor can
        // observe completion, even if the recording adapter has already returned.
        try fm.moveItem(at: root.appendingPathComponent("moved"), to: granted.rule.url)
        model.start()
        try await idle(model)
        model.grant(try XCTUnwrap(model.selection?.visible.first))
        try await idle(model)
        model.toggle(try XCTUnwrap(model.selection?.visible.first))
        model.review()
        model.confirm(try XCTUnwrap(model.plan).id)
        XCTAssertFalse(model.idle)
        model.closeWindow()
        try await idle(model)
        model.recover()
        XCTAssertNil(model.requestedFolder)
        let pending = try XCTUnwrap(model.receipt)
        XCTAssertEqual(pending.items.first?.state, .pending)
        XCTAssertEqual(pending.items.map(\.id), [granted.id])
        model.dismissReceipt(pending)
        XCTAssertTrue(model.idle)
        XCTAssertNil(model.selection)

        // A successful receipt for the inspected unit ends that exact scope.
        Review.calls.scopedMove = true
        model.start()
        try await idle(model)
        model.grant(try XCTUnwrap(model.selection?.visible.first))
        try await idle(model)
        model.toggle(try XCTUnwrap(model.selection?.visible.first))
        model.review()
        model.confirm(try XCTUnwrap(model.plan).id)
        try await idle(model)
        let completed = try XCTUnwrap(model.receipt)
        XCTAssertEqual(completed.items.first?.state, .moved)
        try fm.moveItem(at: granted.rule.url, to: root.appendingPathComponent("moved"))
        model.revalidateAccess()
        model.dismissReceipt(completed)
        XCTAssertNil(model.requestedFolder)
        XCTAssertTrue(model.idle)
        XCTAssertNil(model.selection)
        XCTAssertEqual(model.notice, "The inspected folder was moved to Trash. Its access session has ended.")
        XCTAssertEqual(requests, 5)
    }
}

@MainActor
final class PluginBindingTests: XCTestCase {
    func testDiscoveryBindsOnlyFreshPatternsAndRendersBothStates() async throws {
        let (app, store) = try RecoveryFixture.discoveryBinding()
        let review = ReviewModel()
        let calls = Review.calls.all
        let session = DiscoveryDraft(app: app, review: review, store: store)
        // A released NSHostingView sends onDisappear asynchronously. Keep the
        // snapshots alive until the shared session has finished its save.
        var windows = [NSWindow]()
        defer { windows.forEach { $0.close() } }
        func discover() async throws -> DiscoveryScope {
            session.start()
            let deadline = ContinuousClock.now + .seconds(4)
            while session.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            return try XCTUnwrap(session.scope)
        }
        func render(_ label: String, dark: Bool) async throws {
            let size = NSSize(width: 680, height: 590)
            let host = NSHostingView(rootView: DiscoveryWindow(session: session)
                .frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, dark ? .dark : .light))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            windows.append(window)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
            attachment.name = label
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let first = try await discover()
        XCTAssertTrue(session.selected.isEmpty)
        XCTAssertEqual(first.length, 1_100_000_000)
        try await render("Discovery-empty", dark: false)
        let current = try await discover()
        for row in first.folders { session.include(row, true) }
        XCTAssertTrue(session.selected.isEmpty)
        for row in current.folders { session.include(row, true) }
        XCTAssertEqual(session.selected.count, 2)
        session.days = "60"
        try await render("Discovery-selected", dark: true)
        session.edit()
        let manager = session.manager
        let draft = try XCTUnwrap(manager.draft)
        let preview = try await store.preview(draft.document, app: app, in: XCTUnwrap(manager.state),
                                              source: XCTUnwrap(draft.source))
        XCTAssertEqual(preview.matches.map(\.length).sorted(), [14_000_000, 120_000_000])
        draft.preview = preview
        manager.change { store, _ in try await store.save(draft.document, reviewed: preview, replacing: nil) }
        let deadline = ContinuousClock.now + .seconds(5)
        while manager.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(manager.savedDiscovery)
        let entries = RecoveryFixture.reopenDiscovery(store).entries
        let hint = try XCTUnwrap(ApplicationIcon.hint(for: entries))
        XCTAssertEqual(hint.installation, app)
        XCTAssertEqual(hint.bundleID, "com.paperstudio.mac")
        XCTAssertNotNil(ApplicationIcon.image(hint) { _ in XCTFail("Ignore unrelated installations"); return [] })
        XCTAssertNil(ApplicationIcon.hint(for: entries + RecoveryFixture.websiteInventory(ScanRequest()).entries))
        XCTAssertNil(review.selection)
        XCTAssertEqual(Review.calls.all, calls)
    }

    func testCancelledDiscoveryCannotPublishOrSelect() async throws {
        let model = ReviewModel()
        let app = try RecoveryFixture.pluginExample().0
        let draft = DiscoveryDraft(app: app, review: model)
        XCTAssertTrue(draft.selected.isEmpty)
        model.presentArtifacts(TemporaryArtifactSession { _ in XCTFail("Unexpected inspection") })
        draft.start()
        XCTAssertFalse(draft.busy)
        model.artifacts = nil
        draft.start()
        XCTAssertTrue(draft.busy)
        XCTAssertFalse(model.mayPresentArtifacts)
        draft.cancel()
        XCTAssertFalse(model.mayPresentArtifacts)
        let deadline = ContinuousClock.now + .seconds(3)
        while !model.mayPresentArtifacts && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(model.mayPresentArtifacts)
        XCTAssertFalse(draft.busy)
        XCTAssertNil(draft.scope)
        XCTAssertNil(draft.manager.draft)
        XCTAssertTrue(draft.selected.isEmpty)
        XCTAssertNil(model.selection)
    }

    func testUnfinishedDraftRoundTripAndAppReselection() throws {
        let draft = PluginDraft(.draft())
        let original = draft.document
        try draft.switchMode()
        XCTAssertTrue(draft.advanced)
        try draft.switchMode()
        XCTAssertEqual(draft.document, original)
        let first = (URL(filePath: "/Example/First.app"), "com.example.first")
        let second = (URL(filePath: "/Example/Second.app"), "com.example.second")
        try draft.choose(first)
        try draft.choose(nil)
        XCTAssertEqual(draft.app, first.0)
        try draft.choose(second)
        XCTAssertEqual(draft.document.application.bundleID, second.1)
        XCTAssertEqual(draft.document.name, "Second")
        draft.document.name = "Custom"
        try draft.choose(first)
        XCTAssertEqual(draft.document.name, "Custom")
        try draft.switchMode()
        draft.yaml = try TemplateCodec.encode(.draft(example: true))
        try draft.switchMode()
        XCTAssertNil(draft.app)
        XCTAssertThrowsError(try draft.choose(first))
        let imported = PluginDraft(.draft(example: true))
        XCTAssertThrowsError(try imported.choose(second))
        XCTAssertNil(imported.app)
    }

    func testEditableJSONRetainsInvalidTextAndRejectsStaleBase() async throws {
        let draft = PluginDraft(.draft(example: true))
        let original = draft.document
        try draft.switchJSON()
        let valid = draft.json
        draft.json = "{"
        XCTAssertThrowsError(try draft.switchJSON())
        XCTAssertTrue(draft.editingJSON)
        XCTAssertEqual(draft.json, "{")
        XCTAssertEqual(draft.document, original)
        draft.json = valid.replacingOccurrences(of: "Paper Studio", with: "Custom Studio")
        try draft.switchJSON()
        XCTAssertEqual(draft.document.name, "Custom Studio")
        let state = await PluginHost.store.load()
        let stale = PluginDraft(original, replacing: original.id)
        XCTAssertFalse(stale.current(in: state))
    }

    func testInvalidYAMLRemainsEditableWithoutChangingForm() throws {
        let initial = PluginDocument.draft(example: true)
        let draft = PluginDraft(initial)
        try draft.switchMode()
        let invalid = draft.yaml + "---"
        draft.yaml = invalid
        XCTAssertThrowsError(try draft.switchMode())
        XCTAssertEqual(draft.yaml, invalid)
        XCTAssertTrue(draft.advanced)
        XCTAssertEqual(draft.document, initial)
    }
}

extension PluginBindingTests {
    func testOfflineDraftInvalidationAndNativePresentation() async throws {
        let model = ReviewModel()
        let manager = PluginManager(model)
        await manager.reload()
        let store = PluginHost.store
        let initial = try XCTUnwrap(manager.state)
        XCTAssertFalse(initial.readOnly)
        let draft = PluginDraft(.draft(example: true))
        manager.draft = draft
        try draft.choose(PluginHost.chooseApp())
        let app = try XCTUnwrap(draft.app)
        try draft.switchMode()
        try draft.switchMode()
        draft.preview = try await store.preview(draft.document, app: app, in: initial)
        XCTAssertEqual(draft.preview?.matches.count, 1)
        draft.document.name = "Studio Previews"
        XCTAssertNil(draft.preview)
        let unchanged = await store.load()
        XCTAssertEqual(unchanged, initial)
        let preview = try await store.preview(draft.document, app: app, in: initial)
        let sample = try XCTUnwrap(preview.matches.first?.url)
        let bytes = try Data(contentsOf: sample)
        let saved = try await store.save(draft.document, reviewed: preview, replacing: nil)
        let item = try XCTUnwrap(saved.items.first { $0.source == .personal })
        manager.open(item)
        let edit = try XCTUnwrap(manager.draft)
        XCTAssertEqual(edit.document.version, "1.0.1")
        let changed = try await store.preview(edit.document, app: app, in: saved)
        let updated = try await store.save(edit.document, reviewed: changed, replacing: item.id)
        let disabled = try await store.setEnabled(false, id: item.id, in: updated)
        XCTAssertEqual(disabled.items.first { $0.id == item.id }?.enabled, false)
        let removed = try await store.remove(item.id, in: disabled)
        XCTAssertEqual(removed.items, initial.items)
        XCTAssertEqual(try Data(contentsOf: sample), bytes)

        let synthetic = PluginDraft(.draft(example: true), app: URL(filePath: "/Applications/Paper Studio.app"))
        manager.draft = synthetic
        let size = NSSize(width: 700, height: 790)
        let host = NSHostingView(rootView: PluginEditor(draft: synthetic, manager: manager)
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
        attachment.name = "Plugin-editor"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testChangingPluginsRevokesExistingConfirmation() async throws {
        let model = ReviewModel()
        model.start()
        let deadline = ContinuousClock.now + .seconds(3)
        while !model.idle && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        model.toggle(try XCTUnwrap(model.selection?.visible.first))
        model.review()
        let plan = try XCTUnwrap(model.plan)
        model.pluginsChanged()
        XCTAssertFalse(model.reviewing)
        XCTAssertNil(model.selection)
        model.confirm(plan.id)
        XCTAssertNil(model.work)
    }
}

extension PluginBindingTests {
    func testBrowseDefaultsOffAndAConfirmedOperationBlocksApproval() async throws {
        let review = ReviewModel()
        let manager = PluginManager(review)
        await manager.reload()
        XCTAssertFalse(manager.allowChecks)
        XCTAssertFalse(manager.automaticChecks)
        XCTAssertFalse(manager.store.catalogAvailable)
        XCTAssertNil(manager.offer)
        manager.refresh()
        XCTAssertFalse(manager.checking)
        review.reviewing = true
        XCTAssertFalse(manager.canApprove)
        review.reviewing = false
        XCTAssertTrue(manager.canApprove)
    }
}

extension PluginBindingTests {
    func testSessionOptInScheduledRefreshAndRevocationOfChoice() async throws {
        let store = try RecoveryFixture.catalogBinding()
        let review = ReviewModel()
        let manager = PluginManager(review, store: store)
        await manager.reload()
        manager.refresh()
        XCTAssertFalse(manager.checking)
        XCTAssertNil(manager.state?.sequence)
        manager.allowChecks = true
        XCTAssertNil(manager.state?.sequence)
        manager.automaticChecks = true
        try await manager.scheduledCheck(after: .milliseconds(10))
        await manager.refreshTask?.value
        XCTAssertEqual(manager.state?.sequence, 1)
        XCTAssertEqual(manager.state?.offers.count, 1)
        XCTAssertFalse(manager.state?.items.contains { $0.source == .community } ?? true)
        manager.endChecks()
        try await manager.scheduledCheck(after: .milliseconds(10))
        XCTAssertFalse(manager.automaticChecks)
        XCTAssertFalse(manager.allowChecks)
        XCTAssertEqual(manager.state?.sequence, 1)
        let reopened = PluginManager(review, store: store)
        await reopened.reload()
        XCTAssertEqual(reopened.state?.sequence, 1)
        XCTAssertFalse(reopened.allowChecks)
        XCTAssertFalse(reopened.automaticChecks)
    }
}
