import XCTest

/// The staged app substitutes only synthetic app identity, clock, registry and scan inputs.
final class DiscoveryUITests: FixtureTestCase {
    func testPaperStudioOfflineDiscoveryAndRelaunch() throws {
        let app = try fixture()
        let arguments = ["--journal", UUID().uuidString, "--discovery"]
        app.launchArguments = arguments
        launchFixture(app, showingPlugins: true)
        func press(_ label: String) {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), label)
            XCTAssertTrue(button.isEnabled, label)
            button.click()
        }
        func shows(_ value: String) {
            XCTAssertTrue(app.staticTexts[value].firstMatch.waitForExistence(timeout: 5), value)
        }
        func capture(_ name: String) {
            let window = app.windows["plugins"].exists ? app.windows["plugins"] : app.windows["review"]
            let attachment = XCTAttachment(screenshot: window.firstMatch.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        press("Discover App…")
        press("Discover Files")
        shows("No folders selected")
        XCTAssertFalse(app.buttons["Create Plugin…"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["Move to Trash"].exists)
        XCTAssertTrue(app.buttons["Inspect Recovery"].exists)
        XCTAssertTrue(app.buttons["Inspect Staging"].exists)
        // Count every checkbox so a mislabeled control on a locked row also fails.
        XCTAssertEqual(app.windows["plugins"].sheets.firstMatch.checkBoxes.count, 2)
        capture("Discovery findings")
        press("Inspect Recovery")
        shows("page0.autosave")
        press("Inspect Recovery")
        for (id, label) in [("discovery.include.renderPreviews", "Include RenderPreviews"),
                            ("discovery.include.thumbnails", "Include Thumbnails")] {
            let matches = app.checkBoxes.matching(identifier: id)
            XCTAssertEqual(matches.count, 1, id)
            let box = matches.element
            XCTAssertEqual(box.identifier, id)
            XCTAssertEqual(box.label, label)
            XCTAssertTrue(box.isEnabled)
            XCTAssertEqual(box.value as? Int, 0)
            box.click()
            XCTAssertEqual(box.value as? Int, 1)
        }
        shows("2 selected")
        capture("Discovery selections")
        press("Create Plugin…")
        press("Test Rule")
        shows("7 matches · Review only")
        shows("Total file length · 826 MB")
        press("Cancel")
        let age = app.textFields["minimumDays"].firstMatch
        XCTAssertTrue(age.waitForExistence(timeout: 5))
        age.click()
        // Clear the line without leaving selected text for XCTest's next accessibility snapshot.
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: .command)
        app.typeText("68")
        XCTAssertEqual(age.value as? String, "68")
        let summary = app.buttons["Inspect Thumbnails"].firstMatch.value as? String
        XCTAssertTrue(summary?.contains("1 of 3 files meet the age rule") == true)
        capture("Age filter")
        press("Create Plugin…")
        press("Test Rule")
        shows("2 matches · Review only")
        shows("Total file length · 134 MB")
        press("Save Plugin")
        shows("Plugin saved")
        press("Done")
        closeFixturePlugins(app)
        app.terminate()
        app.launchArguments = arguments
        launchFixture(app)
        press("Scan My Mac")
        shows("Nothing selected")
        expand(app, "Paper Studio")
        expand(app, "Personal")
        expand(app, "RenderPreviews")
        expand(app, "Thumbnails")
        XCTAssertTrue(app.buttons["Get Info for page2.heic"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Get Info for page3.render"].exists)
        XCTAssertFalse(app.buttons["Get Info for page0.heic"].exists)
        XCTAssertFalse(app.buttons["Get Info for page1.render"].exists)
        XCTAssertTrue(app.buttons["Review…"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Review…"].firstMatch.isEnabled)
        capture("Cold discovery scan")
    }
}
