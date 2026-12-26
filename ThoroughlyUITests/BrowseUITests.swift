import XCTest

final class BrowseUITests: FixtureTestCase {
    func testReviewedAddCancelUpdateAndOfflineRestart() throws {
        // Two real launches and two revision reviews need the Fixture plan's upper limit.
        executionTimeAllowance = 90
        let app = try fixture()
        let id = UUID().uuidString
        app.launchArguments = ["--journal", id, "--plugins", "--community"]
        let window = app.windows["plugins"]
        func press(_ name: String) {
            clickFixtureControl(window.buttons[name].firstMatch, in: app)
        }
        func visible(_ name: String) {
            XCTAssertTrue(window.staticTexts[name].firstMatch.waitForExistence(timeout: 6), name)
        }
        func openBrowse() {
            launchFixture(app, showingPlugins: true)
            XCTAssertTrue(window.waitForExistence(timeout: 6))
            let segment = window.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@ OR title == %@", "Browse", "Browse")).firstMatch
            clickFixtureControl(segment, in: app)
        }
        func capture(_ title: String) {
            let attachment = XCTAttachment(screenshot: window.screenshot())
            attachment.name = title
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        openBrowse()
        press("Allow Catalog Checks")
        press("Check for Updates")
        visible("Paper Studio")
        capture("Browse")
        press("View")
        press("Choose App…")
        visible("1 match · Review only")
        capture("Add")
        press("Add")
        XCTAssertTrue(window.buttons["View Installed"].firstMatch.waitForExistence(timeout: 6))
        press("Check for Updates")
        press("Review Update")
        visible("1.0.0 → 2.0.0")
        press("Cancel")
        press("Review Update")
        press("Test Update")
        visible("1 match · Review only")
        capture("Update")
        press("Apply Update")
        XCTAssertTrue(window.buttons["View Installed"].firstMatch.waitForExistence(timeout: 6))
        app.terminate()
        app.launchArguments.append("--offline")
        openBrowse()
        XCTAssertTrue(window.buttons["View Installed"].firstMatch.waitForExistence(timeout: 6))
        press("Allow Catalog Checks")
        press("Check for Updates")
        visible("Check failed. Saved rules remain available. The catalog may be stale.")
        capture("Offline")
        press("View Installed")
        press("Review Previous…")
        press("Test Update")
        visible("1 match · Review only")
        press("Restore Previous")
        visible("1.0.0")
        closeFixturePlugins(app)
    }
}
