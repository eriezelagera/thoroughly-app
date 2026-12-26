import XCTest

/// The staged app substitutes only synthetic app identity, clock, registry and scan inputs.
final class DiscoveryUITests: FixtureTestCase {
    func testPaperStudioOfflineDiscoveryAndRelaunch() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--discovery"]
        launchFixture(app)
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
            let attachment = XCTAttachment(screenshot: app.windows["review"].firstMatch.screenshot())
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
        XCTAssertEqual(app.checkBoxes.count, 2)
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
        press("Create Plugin…")
        press("Test Rule")
        shows("2 matches · Review only")
        shows("Total file length · 134 MB")
        press("Save Plugin")
        shows("Plugin saved")
        press("Done")
        app.terminate()
        launchFixture(app)
        press("Scan All Caches")
        shows("Nothing selected")
        expand(app, "Paper Studio")
        expand(app, "Personal")
        shows("page2.heic")
        shows("page3.render")
        XCTAssertTrue(app.buttons["Review…"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Review…"].firstMatch.isEnabled)
        capture("Cold discovery scan")
    }
}
