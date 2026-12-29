import SwiftUI
import XCTest
import ThoroughlyCore

/// The ordinary app never includes these adapters or their preferences.
private actor RecordingProvider: InsightProvider {
    nonisolated let unavailable: InsightFailure?
    let failure: InsightFailure?
    let delay: Duration
    let wrong: Bool
    private(set) var requests: [InsightInput] = []

    init(unavailable: InsightFailure? = nil, failure: InsightFailure? = nil, delay: Duration = .zero,
         wrong: Bool = false) {
        self.unavailable = unavailable
        self.failure = failure
        self.delay = delay
        self.wrong = wrong
    }

    func generate(_ input: InsightInput) async throws -> InsightProposal {
        requests.append(input)
        // Ignore cancellation to exercise a completion that escaped the framework.
        await Task.detached { try? await Task.sleep(for: self.delay) }.value
        if let failure { throw failure }
        if wrong { return .init(kind: .preview, impact: .rebuild, reference: .type) }
        return .init(kind: .unknown, impact: .unknown, reference: .type)
    }
}

@MainActor
final class InsightConsentTests: XCTestCase {
    func testApplicationDomainUsesStandardDefaultsWithoutOpeningANamedSuite() throws {
        let appID = try XCTUnwrap(Bundle.main.bundleIdentifier)
        XCTAssertTrue(InsightConsent.store(for: appID) === UserDefaults.standard)
        XCTAssertFalse(InsightConsent.store(for: domain) === UserDefaults.standard)
    }

    func testUnavailableStoreKeepsInspectionOffline() async throws {
        let provider = RecordingProvider()
        let consent = InsightConsent(domain: "", provider: provider)
        XCTAssertNil(InsightConsent.store(for: ""))
        XCTAssertFalse(consent.enabled)
        consent.setEnabled(true)
        consent.refresh()
        let input = try XCTUnwrap(facts.input(for: .explain))
        consent.start(input, for: UUID())
        await consent.waitForResponse()
        XCTAssertFalse(consent.enabled)
        XCTAssertFalse(input.offlineExplanation.isEmpty)
        let requests = await provider.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testSettingsDistinguishConsentFromModelAvailability() async {
        defer { preferences.removePersistentDomain(forName: domain) }
        for (failure, expected) in [(InsightFailure?.none, "Ready"), (.downloading, "Setting up"), (.service, "Unavailable")] {
            let provider = RecordingProvider(unavailable: failure)
            let consent = InsightConsent(domain: domain, provider: provider)
            XCTAssertEqual(consent.settingsStatus, "Off")
            consent.setEnabled(true)
            XCTAssertEqual(consent.settingsStatus, expected)
            consent.setEnabled(false)
            let requests = await provider.requests
            XCTAssertTrue(requests.isEmpty)
        }
    }

    private let domain = "local.thoroughly.test." + UUID().uuidString
    private var preferences: UserDefaults { UserDefaults(suiteName: domain)! }
    private var facts: InsightFacts {
        let draft = RecoveryFixture.websiteInventory(ScanRequest())
        return InsightFacts(draft.entries[0], now: .now)
    }

    func testVersionedConsentAndExplicitRequests() async throws {
        defer { preferences.removePersistentDomain(forName: domain) }
        let provider = RecordingProvider()
        let consent = InsightConsent(domain: domain, provider: provider)
        XCTAssertFalse(consent.enabled)
        let input = try XCTUnwrap(facts.input(for: .explain))
        let id = UUID()
        consent.start(input, for: id)
        consent.setEnabled(false)
        consent.start(input, for: id)
        consent.setEnabled(true)
        XCTAssertTrue(InsightConsent(domain: domain, provider: provider).enabled)
        let before = await provider.requests
        XCTAssertTrue(before.isEmpty)
        consent.start(input, for: id)
        consent.start(input, for: id)
        await consent.waitForResponse()
        XCTAssertNotNil(consent.answer(for: id))
        let requests = await provider.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(preferences.persistentDomain(forName: domain)?.count, 1)
        consent.setEnabled(false)
        XCTAssertNil(consent.answer(for: id))
        XCTAssertFalse(InsightConsent(domain: domain, provider: provider).enabled)
        preferences.set("old-disclosure", forKey: InsightConsent.key)
        XCTAssertFalse(InsightConsent(domain: domain, provider: provider).enabled)
    }

    func testRetiredScanBlocksDispatchAndPublication() async throws {
        defer { preferences.removePersistentDomain(forName: domain) }
        let provider = RecordingProvider()
        let consent = InsightConsent(domain: domain, provider: provider)
        consent.setEnabled(true)
        let input = try XCTUnwrap(facts.input(for: .explain))
        let id = UUID()
        consent.start(input, for: id, isCurrent: { false })
        await consent.waitForResponse()
        let skipped = await provider.requests
        XCTAssertTrue(skipped.isEmpty)
        var checks = 0
        consent.start(input, for: id, isCurrent: { checks += 1; return checks == 1 })
        await consent.waitForResponse()
        let requests = await provider.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertNil(consent.answer(for: id))
        XCTAssertFalse(consent.running(id))
    }

    func testLateCallbacksAndTimeout() async throws {
        defer { preferences.removePersistentDomain(forName: domain) }
        let input = try XCTUnwrap(facts.input(for: .classify))
        for mode in ["disable", "dismiss", "timeout", "supersede"] {
            let provider = RecordingProvider(delay: .milliseconds(150))
            let consent = InsightConsent(domain: domain, provider: provider,
                                         timeout: mode == "timeout" ? .milliseconds(15) : .seconds(10))
            let id = UUID()
            consent.setEnabled(true)
            consent.start(input, for: id)
            for _ in 0..<100 where await provider.requests.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
            let next = UUID()
            switch mode {
            case "disable": consent.setEnabled(false)
            case "dismiss": consent.clear(id)
            case "supersede": consent.start(input, for: next)
            default: break
            }
            try await Task.sleep(for: .milliseconds(320))
            XCTAssertNil(consent.answer(for: id))
            if mode == "timeout" { XCTAssertEqual(consent.problem(for: id), .timeout) }
            if mode == "supersede" { XCTAssertNotNil(consent.answer(for: next)) }
        }
    }

    func testKnownUnavailableAndFailureReasons() async throws {
        defer { preferences.removePersistentDomain(forName: domain) }
        let input = try XCTUnwrap(facts.input(for: .explain))
        for reason in InsightFailure.allCases {
            let unavailable = [.device, .locale, .service, .downloading, .unavailable].contains(reason)
            let provider = RecordingProvider(unavailable: unavailable ? reason : nil, failure: reason)
            let consent = InsightConsent(domain: domain, provider: provider)
            consent.setEnabled(true)
            let id = UUID()
            consent.start(input, for: id)
            await consent.waitForResponse()
            XCTAssertEqual(consent.problem(for: id), reason)
            XCTAssertFalse(reason.message.isEmpty)
            XCTAssertNil(consent.answer(for: id))
            let requests = await provider.requests
            XCTAssertEqual(requests.count, unavailable ? 0 : 1)
        }
    }

    func testIdenticalAuthorityWithConfidentlyWrongProvider() async throws {
        defer { preferences.removePersistentDomain(forName: domain) }
        let initialCalls = Review.calls.all
        var baseline = [Data]()
        for enabled in [false, true] {
            let provider = RecordingProvider(wrong: true)
            let consent = InsightConsent(domain: domain, provider: provider)
            consent.setEnabled(enabled)
            let (app, store) = try RecoveryFixture.discoveryBinding()
            let review = ReviewModel()
            let session = DiscoveryDraft(app: app, review: review, store: store)
            session.start()
            let deadline = ContinuousClock.now + .seconds(10)
            while session.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            let scope = try XCTUnwrap(session.scope)
            let ids = scope.folders.map(\.id)
            XCTAssertEqual(scope.length, 1_100_000_000)
            XCTAssertEqual(scope.folders.filter(\.canInclude).map(\.name), ["RenderPreviews", "Thumbnails"])
            let before = await provider.requests
            XCTAssertTrue(before.isEmpty)
            for folder in scope.folders {
                let facts = InsightFacts(folder, in: scope)
                let id = UUID()
                consent.start(try XCTUnwrap(facts.input(for: .classify)), for: id)
                await consent.waitForResponse()
                XCTAssertEqual(consent.answer(for: id) != nil, enabled && folder.canInclude)
                if enabled && !folder.canInclude { XCTAssertEqual(consent.problem(for: id), .malformed) }
            }
            XCTAssertTrue(session.selected.isEmpty)
            XCTAssertEqual(session.scope?.folders.map(\.id), ids)
            let calls = await provider.requests
            XCTAssertEqual(calls.count, enabled ? 4 : 0)
            for row in scope.folders { session.include(row, true) }
            XCTAssertEqual(session.selected, Set(scope.folders.filter(\.canInclude).map(\.id)))
            var saved = [Data]()
            for (days, count, bytes) in [("30", 7, 826_000_000), ("60", 2, 134_000_000), ("68", 2, 134_000_000)] {
                session.days = days
                session.edit()
                let draft = try XCTUnwrap(session.manager.draft)
                let preview = try await store.preview(draft.document, app: app, in: XCTUnwrap(session.manager.state),
                                                      source: XCTUnwrap(draft.source))
                XCTAssertEqual(preview.matches.count, count)
                XCTAssertEqual(preview.totalLength, Int64(bytes))
                saved.append(try draft.document.json())
                if days == "68" {
                    let installed = try await store.save(draft.document, reviewed: preview, replacing: nil)
                    let item = installed.items.first { $0.id == draft.document.id }
                    XCTAssertEqual(item?.active?.bytes, saved.last)
                }
            }
            if enabled { XCTAssertEqual(saved, baseline) } else { baseline = saved }
            consent.setEnabled(false)
            let snapshot = RecoveryFixture.reopenDiscovery(store)
            XCTAssertEqual(snapshot.entries.map(\.rule.url.lastPathComponent).sorted(), ["page2.heic", "page3.render"])
            XCTAssertTrue(snapshot.entries.allSatisfy { !$0.selectable && !$0.independent && $0.rule.reviewOnly })
            XCTAssertTrue(SelectionState(snapshot).selected.isEmpty)
            XCTAssertNil(review.selection)
            XCTAssertEqual(Review.calls.all, initialCalls)
        }
    }

    func testOnlyExplicitNameConfirmationChangesCopy() async throws {
        defer { preferences.removePersistentDomain(forName: domain) }
        let (app, store) = try RecoveryFixture.discoveryBinding()
        let session = DiscoveryDraft(app: app, review: ReviewModel(), store: store)
        session.start()
        let deadline = ContinuousClock.now + .seconds(10)
        while session.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let scope = try XCTUnwrap(session.scope)
        let folder = try XCTUnwrap(scope.folders.first { $0.name == "RenderPreviews" })
        let facts = InsightFacts(folder, in: scope)
        let consent = InsightConsent(domain: domain, provider: RecordingProvider(wrong: true))
        let id = UUID()
        consent.setEnabled(true)
        consent.start(try XCTUnwrap(facts.input(for: .discover)), for: id)
        await consent.waitForResponse()
        let suggested = try XCTUnwrap(consent.answer(for: id)?.label)
        XCTAssertTrue(session.confirmedNames.isEmpty)
        try await capture("Generated", facts, consent, id, dark: false)
        session.useName(suggested, for: folder)
        consent.setEnabled(false)
        try await capture("Off", facts, consent, id, dark: true)
        XCTAssertTrue(session.selected.isEmpty)
        session.include(folder, true)
        session.edit()
        let draft = try XCTUnwrap(session.manager.draft)
        var original = try XCTUnwrap(draft.source).document
        original.rules[0].label = suggested
        XCTAssertEqual(draft.document, original)
        session.cancel()
        XCTAssertTrue(session.confirmedNames.isEmpty)
    }

    private func capture(_ name: String, _ facts: InsightFacts, _ consent: InsightConsent,
                         _ id: UUID, dark: Bool) async throws {
        let content = VStack(alignment: .leading, spacing: 14) {
            Text("RenderPreviews").font(.title2.bold())
            Text("4 files · 780 MB file length · Modified 54 days ago")
            Text("Direct preview files match a supported scan pattern. Rebuilding them may take time.")
            Divider()
            InsightPanel(facts: facts, useLabel: { _ in }, consent: consent, id: id)
            Divider()
            Label("Eligible for a scan rule only", systemImage: "shield").bold()
        }.padding(20).frame(width: 530).background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: .init(origin: .zero, size: host.fittingSize),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
        attachment.name = "Insight-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
