import XCTest

/// The private fixture copy uses its own bundle ID, service and journal.
/// Never launch the Direct app when this plan is selected in a normal checkout.
@MainActor
class FixtureTestCase: XCTestCase {
    func fixture() throws -> XCUIApplication {
        continueAfterFailure = false
        let products = Bundle.main.bundleURL.deletingLastPathComponent()
        let app = products.appendingPathComponent("Thoroughly.app")
        try XCTSkipUnless(Bundle(url: app)?.bundleIdentifier == "local.thoroughly.EmptyFixture",
                          "Use Tests/Fixtures/build-empty.command --test")
        return XCUIApplication(url: app)
    }

    /// macOS can restore the fixture's Plugins scene even after a genuine cold launch.
    /// Keep the journal and preferences intact and touch only that scene in the staged app.
    func launchFixture(_ app: XCUIApplication, showingPlugins: Bool = false) {
        // Keep the generated registry and journal, but don't restore a second
        // scene underneath Review on either launch of the plugin scenarios.
        if showingPlugins && !app.launchArguments.contains("-ApplePersistenceIgnoreState") {
            app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        }
        app.launch()
        let review = app.windows["review"]
        if showingPlugins {
            // A cold launch can expose just the menu bar. Explicitly open or
            // raise the singleton Review scene before using its toolbar.
            foregroundFixture(app)
            let windowMenu = app.menuBars.menuBarItems["Window"]
            clickFixtureControl(windowMenu, in: app)
            clickFixtureControl(windowMenu.menuItems["Thoroughly"].firstMatch, in: app)
        }
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        let plugins = app.windows["plugins"]
        if showingPlugins {
            clickFixtureControl(review.buttons["Cleaning Plugins"], in: app)
            XCTAssertTrue(plugins.waitForExistence(timeout: 5))
        } else if plugins.exists {
            closeFixturePlugins(app)
        }
    }

    /// A second app may take focus while a control loads. Activate only the
    /// running fixture, then fail before sending input to an obscured target.
    func foregroundFixture(_ app: XCUIApplication) {
        if app.state == .runningBackground { app.activate() }
        XCTAssertEqual(app.state, .runningForeground)
    }

    func clickFixtureControl(_ control: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(control.waitForExistence(timeout: 6))
        foregroundFixture(app)
        if !control.isEnabled {
            XCTAssertTrue(control.wait(for: \.isEnabled, toEqual: true, timeout: 6))
        }
        if !control.isHittable {
            XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 6))
        }
        XCTAssertEqual(app.state, .runningForeground)
        control.click()
    }

    func closeFixturePlugins(_ app: XCUIApplication) {
        let plugins = app.windows["plugins"]
        XCTAssertFalse(plugins.sheets.firstMatch.exists)
        let close = plugins.buttons[XCUIIdentifierCloseWindow]
        clickFixtureControl(close, in: app)
        XCTAssertTrue(plugins.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.windows["review"].exists)
    }

    func expand(_ app: XCUIApplication, _ name: String, inGroup group: String? = nil) {
        var matches = app.disclosureTriangles.matching(NSPredicate(format: "label CONTAINS %@", name))
        if let group {
            matches = matches.matching(identifier: "group." + group)
        }
        let row = matches.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.coordinate(withNormalizedOffset: CGVector(dx: 27 / max(row.frame.width, 28), dy: 0.5)).click()
    }
}

final class ReviewFlowTests: FixtureTestCase {
    func testBundledExplanationAndNativeLock() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--catalog"]
        launchFixture(app)
        app.buttons["Scan All Caches"].click()
        expand(app, "uv")
        expand(app, "Cached resources")
        app.buttons["Details for uv packages"].click()
        XCTAssertTrue(app.staticTexts["Thoroughly catalog · 1.0.0"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Whole folder · .cache/uv"].exists)
        XCTAssertTrue(app.staticTexts["Stores packages and potentially linked environments for uv."].exists)
        XCTAssertTrue(app.staticTexts["Changing these files may disrupt active tools."].exists)
        XCTAssertTrue(app.staticTexts["Managed by uv. May include active tools and linked environments. Review only."].firstMatch.exists)
        app.buttons["Done"].click()
        XCTAssertFalse(app.checkBoxes["Select uv packages"].exists)
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
    }

    func testEmptyAndPartialCoverage() throws {
        let app = try fixture()
        launchFixture(app)
        let window = app.windows["review"]
        func capture(_ title: String) {
            let shot = XCTAttachment(screenshot: window.screenshot())
            shot.name = title
            shot.lifetime = .keepAlways
            add(shot)
        }
        let home = window.frame.size
        XCTAssertLessThanOrEqual(home.width, 530)
        XCTAssertLessThanOrEqual(home.height, 390)
        for title in ["Scan All Caches", "App Leftovers", "Discover App…"] {
            XCTAssertTrue(window.buttons[title].isHittable, title)
        }
        capture("Compact home")
        app.buttons["Scan All Caches"].click()
        XCTAssertTrue(app.staticTexts["No matching caches"].waitForExistence(timeout: 5))
        XCTAssertGreaterThan(window.frame.width, home.width)
        XCTAssertGreaterThan(window.frame.height, home.height)
        capture("Expanded results")
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
        app.buttons["Drop view"].click()
        XCTAssertTrue(window.buttons["App Leftovers"].waitForExistence(timeout: 5))
        XCTAssertEqual(window.frame.width, home.width, accuracy: 2)
        XCTAssertEqual(window.frame.height, home.height, accuracy: 2)
        app.buttons["App Leftovers"].click()
        XCTAssertTrue(app.staticTexts["Scan incomplete"].waitForExistence(timeout: 5))
        XCTAssertGreaterThan(window.frame.height, home.height)
        XCTAssertTrue(app.staticTexts["Partial scan · Access needed"].exists)
        XCTAssertTrue(app.staticTexts["Size unavailable"].exists)
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
    }

    func testLockedRowCancelAndPartialOutcome() throws {
        let app = try fixture()
        let journal = ["--journal", UUID().uuidString]
        // Keep the journal UUID next to its flag before any standalone scenario flag.
        app.launchArguments = journal + ["--rows"]
        launchFixture(app)
        app.buttons["Scan All Caches"].click()
        expand(app, "Protected")
        expand(app, "Tests")
        let locked = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Protected settings", "Protected settings"))
        XCTAssertTrue(locked.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.checkBoxes["Select Protected settings"].exists)
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
        app.buttons["Rescan"].click()
        expand(app, "Preview")
        expand(app, "Tests")
        app.checkBoxes["Select Preview"].click()
        // Leave Preview open. Its expanded frame includes children, so a second click can miss its header.
        let thumbnails = app.disclosureTriangles["group.Thumbnails"].firstMatch
        XCTAssertTrue(thumbnails.waitForExistence(timeout: 5))
        let expanded = NSPredicate(format: "value == 1 OR value == '1'")
        if !expanded.evaluate(with: thumbnails) {
            let header = thumbnails.checkBoxes["Select visible items in Thumbnails"]
            XCTAssertTrue(header.wait(for: \.isHittable, toEqual: true, timeout: 5))
            // The chevron is immediately before the checkbox, at the same vertical center.
            header.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
                .withOffset(CGVector(dx: -6, dy: 0)).click()
            wait(for: [XCTNSPredicateExpectation(predicate: expanded, object: thumbnails)], timeout: 5)
        }
        expand(app, "Tests", inGroup: "Thumbnails")
        let selection = app.checkBoxes["Select Thumbnails"]
        XCTAssertTrue(selection.waitForExistence(timeout: 5))
        selection.click()
        app.buttons["Review…"].click()
        XCTAssertTrue(app.staticTexts["/Example/Library/Caches/Preview"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].click()
        XCTAssertFalse(app.staticTexts["Cleanup receipt"].exists)
        app.buttons["Review…"].click()
        app.buttons["Move to Trash"].click()
        XCTAssertTrue(app.staticTexts["Moved to Trash"].waitForExistence(timeout: 5))
        let skipped = app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Skipped'")).firstMatch
        XCTAssertTrue(skipped.exists)
        app.terminate()
        app.launchArguments = journal
        launchFixture(app)
        XCTAssertTrue(app.staticTexts["Moved to Trash"].waitForExistence(timeout: 5))
        XCTAssertTrue(skipped.exists)
        try dismissAndReopen(app)
    }

    private func dismissAndReopen(_ app: XCUIApplication) throws {
        app.buttons["Dismiss receipt…"].click()
        app.buttons["Dismiss receipt"].click()
        XCTAssertTrue(app.staticTexts["Cleanup receipt"].waitForNonExistence(timeout: 5))
        app.terminate()
        launchFixture(app)
        XCTAssertTrue(app.buttons["Scan All Caches"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Cleanup receipt"].exists)
        XCTAssertFalse(app.buttons["Last receipt"].exists)
    }

    func testInterruptedReceiptSurvivesUntilDismissal() throws {
        let app = try fixture()
        let args = ["--journal", UUID().uuidString]
        app.launchArguments = args + ["--seed-recovery"]
        launchFixture(app)
        let message = "Move unconfirmed. Check the original folder and Trash."
        XCTAssertTrue(app.staticTexts[message].waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = args
        launchFixture(app)
        XCTAssertTrue(app.staticTexts[message].waitForExistence(timeout: 5))
        try dismissAndReopen(app)
    }
}
