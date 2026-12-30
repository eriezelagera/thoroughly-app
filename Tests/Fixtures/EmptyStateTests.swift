import SwiftUI
import ThoroughlyCore
import XCTest

/// Render generated data in an unhosted window. No screen capture or screen permissions.
@MainActor
final class EmptyStateTests: XCTestCase {
    private func render(_ view: some View, name: String, width: CGFloat, height: CGFloat,
                        dark: Bool, edgeBand: CGFloat = 44) async throws {
        let host = NSHostingView(rootView: view.frame(width: width, height: height)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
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
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        // Look for controls in both edge bands without pinning fonts, scale or specific RGB values.
        let band = Int(edgeBand * CGFloat(bitmap.pixelsHigh) / height)
        for y in [0, bitmap.pixelsHigh - band] {
            var low: CGFloat = 1, high: CGFloat = 0
            for row in stride(from: y, to: y + band, by: 3) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                    guard let color = bitmap.colorAt(x: x, y: row)?.usingColorSpace(.sRGB) else { continue }
                    // HSB brightness gives pure blue and white the same value.
                    // Sample luma so an accent-colored glyph counts against a white window.
                    let luma = 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
                    low = min(low, luma)
                    high = max(high, luma)
                }
            }
            XCTAssertGreaterThan(high - low, 0.2, "\(name) has an empty outer band at y=\(y)")
        }
    }

    func testSettingsAndAboutInBothAppearances() async throws {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let app = try XCTUnwrap(Bundle(url: products.appendingPathComponent("Thoroughly.app")))
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            let review = ReviewModel()
            if dark { review.exclude(ScanLocation(rawValue: ".gradle")!, enabled: true) }
            try await render(AppSettings(review: review, bundle: app), name: "Settings-" + suffix,
                             width: 520, height: 628, dark: dark, edgeBand: 78)
            let about = AboutThoroughly(bundle: app)
            let size = NSHostingView(rootView: about).fittingSize
            XCTAssertEqual(size.width, 380, accuracy: 1)
            try await render(about, name: "About-" + suffix, width: size.width,
                             height: size.height, dark: dark, edgeBand: 100)
        }
    }

    func testReviewSurfacesKeepActionsVisible() async throws {
        // Welcome centers the drop icon and buttons. Closing its host resets that review.
        try await render(ReviewWindow(model: ReviewModel()), name: "Welcome",
                         width: 500, height: 280, dark: false, edgeBand: 75)
        let model = ReviewModel()
        model.start()
        let deadline = ContinuousClock.now + .seconds(3)
        while !model.idle && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let row = try XCTUnwrap(model.selection?.visible.first(where: \.selectable))
        try await render(FindingInspector(entry: row, model: model), name: "Finding",
                         width: 530, height: 560, dark: true, edgeBand: 86)
        model.toggle(row)
        model.review()
        XCTAssertNotNil(model.plan)
        try await render(ConfirmationSheet(model: model), name: "Confirm",
                         width: 555, height: 470, dark: false, edgeBand: 68)
        model.cancel()
        XCTAssertNil(model.plan)
        let sample = RecoveryFixture.scopedReceipt([row], moved: true, saveFailed: true)
        try await render(ReceiptView(record: sample, close: {}, dismiss: {}), name: "Receipt",
                         width: 580, height: 410, dark: true, edgeBand: 68)
    }

    func testReviewKeepsHeaderAndFooterWithNoRows() async throws {
        enum Scenario: String, CaseIterable {
            case empty = "Empty", incomplete = "Incomplete", filter = "Filter", hidden = "HiddenSelection"
        }
        for scenario in Scenario.allCases {
            for dark in [false, true] {
                let model = ReviewModel()
                Review.$emptyInventory.withValue(scenario == .empty) {
                    Review.$partialInventory.withValue(scenario == .incomplete) { model.start() }
                }
                let deadline = ContinuousClock.now + .seconds(3)
                while !model.idle && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
                let state = try XCTUnwrap(model.selection)
                if scenario == .filter {
                    model.filter = .selected
                } else if scenario == .hidden {
                    model.toggle(try XCTUnwrap(state.visible.first))
                    model.query = "no matching filename"
                }
                XCTAssertTrue(try XCTUnwrap(model.selection).sections.isEmpty)
                XCTAssertEqual(state.snapshot.warning != nil, scenario == .incomplete)
                XCTAssertEqual(model.selection?.hiddenCount, scenario == .hidden ? 1 : 0)
                XCTAssertEqual(model.mayReview, scenario == .hidden)
                try await render(ReviewWindow(model: model), name: scenario.rawValue + (dark ? "-min" : "-regular"),
                                 width: dark ? 510 : 560, height: dark ? 350 : 440, dark: dark)
            }
        }
    }

    func testDiscoveryWithoutFoldersKeepsRescanAndNoSelection() async throws {
        for dark in [false, true] {
            let (app, store) = try RecoveryFixture.discoveryBinding(withFolders: false)
            let session = DiscoveryDraft(app: app, review: ReviewModel(), store: store)
            session.start()
            let deadline = ContinuousClock.now + .seconds(4)
            while session.busy && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertTrue(try XCTUnwrap(session.scope).folders.isEmpty)
            XCTAssertTrue(session.selected.isEmpty)
            XCTAssertNil(session.manager.draft)
            try await render(DiscoveryWindow(session: session), name: dark ? "NoFolders-min" : "NoFolders-regular",
                             width: dark ? 640 : 680, height: dark ? 530 : 600, dark: dark)
        }
    }

    func testBlankEditorNeverFillsInDraftOrCreatesPreview() async throws {
        let manager = PluginManager(ReviewModel())
        await manager.reload()
        let original = PluginDocument.draft()
        let draft = PluginDraft(original)
        manager.draft = draft
        for dark in [false, true] {
            try await render(VStack(spacing: 0) { PluginEditor(draft: draft, manager: manager) },
                             name: dark ? "BlankPlugin-min" : "BlankPlugin-regular",
                             width: dark ? 620 : 700, height: dark ? 500 : 660, dark: dark)
        }
        XCTAssertEqual(draft.document, original)
        XCTAssertNil(draft.app)
        XCTAssertNil(draft.preview)
        XCTAssertThrowsError(try draft.document.json())
    }

    func testApplicationWarningsRefreshWithoutChangingPlugins() async throws {
        let (app, store) = try RecoveryFixture.discoveryBinding()
        let manager = PluginManager(ReviewModel(), store: store)
        let initial = await store.load()
        let document = PluginDocument.draft(example: true)
        let preview = try await store.preview(document, app: app, in: initial)
        let saved = try await store.save(document, reviewed: preview, replacing: nil)
        await manager.reload()
        await manager.refreshApplications()
        XCTAssertNil(manager.appWarnings[document.id])
        XCTAssertNotNil(manager.appWarnings["steam-cache"])
        XCTAssertNil(manager.appWarnings["xcode-module"])
        XCTAssertNil(manager.appWarnings["mobilebuildmcp-workspaces"])
        XCTAssertNil(manager.appWarnings["brew-downloads"])
        let moved = app.deletingLastPathComponent().appendingPathComponent("Moved.app")
        try FileManager.default.moveItem(at: app, to: moved)
        await manager.refreshApplications()
        XCTAssertTrue(manager.appWarnings[document.id]?.contains("saved location") == true)
        XCTAssertEqual(manager.state, saved)
        try FileManager.default.moveItem(at: moved, to: app)
        await manager.refreshApplications()
        XCTAssertNil(manager.appWarnings[document.id])
        let after = await store.load()
        XCTAssertEqual(after, saved)
    }

    func testDownloadedOfferWarnsBeforeInstallation() async throws {
        let store = try RecoveryFixture.catalogBinding()
        let manager = PluginManager(ReviewModel(), store: store)
        await manager.reload()
        manager.allowChecks = true
        manager.refresh()
        await manager.refreshTask?.value
        let offer = try XCTUnwrap(manager.state?.offers.first)
        manager.endChecks()
        await manager.refreshApplications()
        XCTAssertNotNil(manager.appWarnings[offer.id])
        XCTAssertFalse(manager.state?.items.contains { $0.id == offer.id } ?? true)
        XCTAssertFalse(manager.checking)
    }

    func testPluginLabelsRespectOriginAndInstalledVisibilityIsLocal() async throws {
        XCTAssertTrue(PluginListing.matchesRegistration("com.valvesoftware.Steam", requested: "com.valvesoftware.steam"))
        XCTAssertFalse(PluginListing.matchesRegistration("com.valvesoftware.steam.helper", requested: "com.valvesoftware.steam"))
        XCTAssertFalse(PluginListing.matchesRegistration(nil, requested: "com.valvesoftware.steam"))
        XCTAssertEqual(PluginListing.label(.builtin, "com.apple.Safari"), "Built-in")
        XCTAssertEqual(PluginListing.label(.builtin, "com.apple.dt.Xcode"), "Thoroughly")
        XCTAssertEqual(PluginListing.label(.builtin, nil), "Thoroughly")
        XCTAssertEqual(PluginListing.label(.community, "com.apple.mail"), "Community")
        XCTAssertEqual(PluginListing.label(.personal, "com.apple.mail"), "Personal")

        let manager = PluginManager(ReviewModel())
        await manager.reload()
        let state = try XCTUnwrap(manager.state)
        let steam = try XCTUnwrap(state.items.first { $0.id == "steam-cache" })
        let xcode = try XCTUnwrap(state.items.first { $0.id == "xcode-sdk" })
        XCTAssertEqual(steam.source, .builtin)
        XCTAssertEqual(PluginListing.label(steam.source, steam.bundledApplicationID), "Thoroughly")
        let registered = Set(state.items.compactMap(\.bundledApplicationID).filter { PluginHost.registered($0) })
        let list = PluginListing(installed: registered, results: [])
        let mobile = try XCTUnwrap(state.items.first { $0.id == "mobilebuildmcp-workspaces" })
        XCTAssertFalse(list.includes(mobile, showAll: false))
        let workspace = PluginListing(installed: [], results: [("MobileBuildMCP", "MobileBuildMCP • Index.noindex")])
        XCTAssertTrue(workspace.includes(mobile, showAll: false))
        XCTAssertEqual(PluginListing.official(state, search: "MobileBuildMCP").first?.items.first?.id, mobile.id)
        XCTAssertTrue(list.includes(xcode, showAll: false))
        XCTAssertFalse(list.includes(steam, showAll: false))
        XCTAssertTrue(list.includes(steam, showAll: true))
        let leftover = PluginListing(installed: [], results: [("Leftovers", "com.valvesoftware.Steam")])
        XCTAssertTrue(leftover.includes(steam, showAll: false))
        let unrelated = PluginListing(installed: [], results: [("Leftovers", "com.valvesoftware.steam.helper")])
        XCTAssertFalse(unrelated.includes(steam, showAll: false))
        let cached = PluginListing(installed: [], results: [("Apps", "Steam • Cache")])
        XCTAssertTrue(cached.includes(steam, showAll: false))
        let steamGroups = PluginListing.official(state, search: "steam")
        XCTAssertEqual(steamGroups.count, 1)
        XCTAssertEqual(steamGroups.first?.items.map(\.id), ["steam-cache", "steam-code"])
        XCTAssertEqual(PluginListing.official(state, search: "Code Cache").first?.id, steamGroups.first?.id)
        XCTAssertEqual(PluginListing.official(state, search: "").flatMap(\.items).count, state.items.filter { $0.source == .builtin }.count)
        XCTAssertEqual(state, manager.state)
        XCTAssertFalse(manager.allowChecks)
        XCTAssertNil(manager.refreshTask)
    }

    func testGroupedPluginsKeepEachStoreIDAndIndependentSwitch() async throws {
        let (_, store) = try RecoveryFixture.discoveryBinding()
        let manager = PluginManager(ReviewModel(), store: store)
        await manager.reload()
        let initial = try XCTUnwrap(manager.state)
        let groups = PluginListing.official(initial, search: "")
        let owners = try initial.items.map { item -> String in
            let document = try JSONSerialization.jsonObject(with: Data(item.configurationJSON().utf8))
            return try XCTUnwrap((document as? [String: Any])?["id"] as? String)
        }
        XCTAssertEqual(groups.count, Set(owners).count)
        XCTAssertEqual(Set(groups.flatMap(\.items).map(\.id)), Set(initial.items.map(\.id)))
        XCTAssertEqual(groups.filter { $0.appName == nil }.count,
                       initial.items.filter { $0.bundledApplicationID == nil }.count)
        for item in initial.items {
            let json = try JSONSerialization.jsonObject(with: Data(item.configurationJSON().utf8))
            guard (json as? [String: Any])?["operations"] != nil else { continue }
            let detail = VStack(spacing: 0) { PluginDetail(item: item, manager: manager) }
            try await render(detail, name: "Manager-" + item.id, width: 620, height: 640,
                             dark: false, edgeBand: 60)
        }
        let apps = groups.filter { ["Steam", "Codex", "Xcode"].contains($0.appName ?? "") }
        XCTAssertEqual(apps.compactMap(\.appName), ["Steam", "Codex", "Xcode"])
        XCTAssertEqual(apps.map(\.enabledCount), [2, 2, 3])
        let xcode = try XCTUnwrap(apps.last)
        let module = try XCTUnwrap(xcode.items.first { $0.id == "xcode-module" })
        func preview(_ rows: [PluginGroup], dark: Bool) async throws {
            let view = VStack(spacing: 0) {
                Text("Installed").padding(12)
                Divider()
                List(rows) { group in
                    PluginGroupRow(group: group, manager: manager, search: "")
                }.listStyle(.plain)
                Divider()
                Text("Local only").padding(12)
            }
            try await render(view, name: dark ? "Grouped-mixed" : "Grouped-collapsed",
                             width: 620, height: 500, dark: dark)
        }
        try await preview(apps, dark: false)
        manager.expandedApps.insert(xcode.id)
        let afterExpand = await store.load()
        XCTAssertEqual(initial, afterExpand)
        manager.busy = true
        manager.setEnabled(false, for: module)
        manager.busy = false
        XCTAssertEqual(manager.state, initial)
        manager.setEnabled(false, for: module)
        let limit = ContinuousClock.now + .seconds(4)
        while manager.busy && .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(manager.busy)
        let saved = await store.load()
        XCTAssertEqual(manager.state, saved)
        let priorDisabled = Set(initial.items.filter { !$0.enabled }.map(\.id))
        XCTAssertEqual(Set(saved.items.filter { !$0.enabled }.map(\.id)), priorDisabled.union([module.id]))
        XCTAssertEqual(saved.items.filter { $0.id != module.id }, initial.items.filter { $0.id != module.id })
        let updated = PluginListing.official(saved, search: "").filter { group in apps.contains { $0.id == group.id } }
        XCTAssertEqual(updated.map(\.enabledCount), [2, 2, 2])
        XCTAssertEqual(PluginListing.official(saved, search: "modulecache").first?.id, xcode.id)
        XCTAssertTrue(manager.expandedApps.contains(xcode.id))
        try await preview(updated, dark: true)
        manager.setEnabled(false, for: module)
        XCTAssertFalse(manager.busy, "A stale item must not dispatch a write")
        let current = try XCTUnwrap(saved.items.first { $0.id == module.id })
        manager.expandedApps.removeAll()
        let search = Binding.constant("ModuleCache")
        let results = VStack(spacing: 0) {
            CatalogBrowse(manager: manager, state: saved, search: search)
            Divider()
            Text("Local only").padding(12)
        }
        try await render(results, name: "Grouped-search", width: 620, height: 500, dark: false)
        XCTAssertTrue(manager.expandedApps.isEmpty)
        let detail = VStack(spacing: 0) { PluginDetail(item: current, manager: manager) }
        try await render(detail, name: "Grouped-detail", width: 620, height: 500, dark: false, edgeBand: 60)
        manager.setEnabled(true, for: current)
        let end = ContinuousClock.now + .seconds(4)
        while manager.busy && .now < end { try await Task.sleep(for: .milliseconds(10)) }
        let restored = await store.load()
        XCTAssertEqual(restored.items, initial.items)
    }

    func testCatalogUnavailableAndUncheckedStayLocal() async throws {
        for available in [false, true] {
            let store = try available ? RecoveryFixture.catalogBinding() : PluginHost.store
            let manager = PluginManager(ReviewModel(), store: store)
            await manager.reload()
            let state = try XCTUnwrap(manager.state)
            XCTAssertEqual(manager.store.catalogAvailable, available)
            XCTAssertTrue(state.offers.isEmpty)
            let content = VStack(spacing: 0) {
                Text("Browse").padding(12)
                Divider()
                CatalogBrowse(manager: manager, state: state, search: .constant(""))
                Divider()
                Text("Local only").padding(12)
            }
            try await render(content, name: available ? "UncheckedCatalog" : "UnavailableCatalog",
                             width: 620, height: 500, dark: available)
            XCTAssertFalse(manager.allowChecks)
            XCTAssertFalse(manager.automaticChecks)
            XCTAssertNil(manager.refreshTask)
            XCTAssertNil(manager.state?.sequence)
        }
    }
}
