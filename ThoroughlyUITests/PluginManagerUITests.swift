import XCTest

final class PluginManagerUITests: FixtureTestCase {
    func testToolbarSearchKeepsEachTabQuery() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--plugins"]
        launchFixture(app, showingPlugins: true)
        let window = app.windows["plugins"]
        let group = window.buttons["plugins.group.app.com.apple.dt.xcode"]
        XCTAssertTrue(group.waitForExistence(timeout: 6))
        let search = window.searchFields["Search"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        capture(window, "Installed")
        XCTAssertLessThan(search.frame.width, 60)
        func typeQuery(_ query: String) {
            search.click()
            XCTAssertTrue(search.waitForExistence(timeout: 3))
            XCTAssertGreaterThan(search.frame.width, 120)
            search.typeText(query)
            XCTAssertEqual(search.value as? String, query)
        }
        typeQuery("zznomatches")
        XCTAssertTrue(group.waitForNonExistence(timeout: 3))
        capture(window, "Searching")
        clickFixtureControl(window.radioButtons["Browse"], in: app)
        XCTAssertEqual(search.value as? String, "")
        typeQuery("xcode")
        clickFixtureControl(window.radioButtons["Installed"], in: app)
        XCTAssertEqual(search.value as? String, "zznomatches")
        clickFixtureControl(window.radioButtons["Browse"], in: app)
        XCTAssertEqual(search.value as? String, "xcode")
    }

    func testNewPluginModesAndInlineError() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--combined", "--discovery"]
        launchFixture(app, showingPlugins: true)
        let window = app.windows["plugins"]
        func press(_ title: String) {
            clickFixtureControl(window.buttons[title].firstMatch, in: app)
        }
        press("Add Plugin…")
        press("YAML")
        let editor = window.textViews.firstMatch
        guard editor.waitForExistence(timeout: 3) else { return XCTFail("Blank YAML editor did not open") }
        press("Form")
        press("Choose App…")
        XCTAssertTrue(window.staticTexts["com.paperstudio.mac"].waitForExistence(timeout: 3))
        press("YAML")
        XCTAssertTrue((editor.value as? String)?.contains("com.paperstudio.mac") == true)
        let header = window.staticTexts["New Plugin"]
        let top = header.frame.minY
        editor.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("invalid")
        press("Form")
        let error = window.staticTexts["plugins.error"]
        XCTAssertTrue(error.waitForExistence(timeout: 3))
        XCTAssertEqual(header.frame.minY, top, accuracy: 1)
        XCTAssertGreaterThan(error.frame.minY, editor.frame.maxY)
        XCTAssertEqual(editor.value as? String, "invalid")
        XCTAssertEqual(window.sheets.count, 0)
        capture(window, "Inline error")
        press("Cancel")
        XCTAssertFalse(error.exists)
    }

    private func capture(_ window: XCUIElement, _ name: String) {
        let shot = XCTAttachment(screenshot: window.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testAppDisclosureAndIndependentRuleControls() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--plugins"]
        launchFixture(app, showingPlugins: true)
        let window = app.windows["plugins"]
        let group = window.buttons["plugins.group.app.com.apple.dt.xcode"]
        let info = window.buttons["plugins.details.xcode-module"]
        XCTAssertTrue(group.waitForExistence(timeout: 6))
        XCTAssertFalse(info.exists)
        clickFixtureControl(group, in: app)
        let toggle = window.descendants(matching: .any)["plugins.toggle.xcode-module"]
        clickFixtureControl(toggle, in: app)
        XCTAssertTrue(group.wait(for: \.label, toEqual: "Xcode, 2 of 3 on", timeout: 6))
        clickFixtureControl(info, in: app)
        XCTAssertTrue(window.staticTexts["Disabled"].firstMatch.waitForExistence(timeout: 6))
        clickFixtureControl(window.buttons["Plugins"].firstMatch, in: app)
        XCTAssertTrue(info.waitForExistence(timeout: 6))
        clickFixtureControl(toggle, in: app)
        XCTAssertTrue(group.wait(for: \.label, toEqual: "Xcode, All on", timeout: 6))
        clickFixtureControl(group, in: app)
        XCTAssertTrue(info.waitForNonExistence(timeout: 6))
    }

    func testOfflineLifecycleLeavesCacheUntouched() throws {
        executionTimeAllowance = 90
        let app = try fixture()
        let id = UUID().uuidString
        let sample = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("plugins-" + id + "/Library/Caches/com.paperstudio.mac/Thumbnails/page.heic")
        app.launchArguments = ["--journal", id, "--plugins"]
        let window = app.windows["plugins"]
        func press(_ name: String) {
            clickFixtureControl(window.buttons[name].firstMatch, in: app)
        }
        func openManager() {
            launchFixture(app, showingPlugins: true)
            XCTAssertTrue(window.buttons["Add Plugin…"].firstMatch.waitForExistence(timeout: 6))
        }
        func save() {
            press("Test Rule")
            XCTAssertTrue(window.staticTexts["1 match · Review only"].firstMatch.waitForExistence(timeout: 6))
            press("Save Plugin")
            XCTAssertTrue(window.buttons["Save Plugin"].firstMatch.waitForNonExistence(timeout: 6))
        }

        openManager()
        press("Add Plugin…")
        clickFixtureControl(window.links["Use Example"].firstMatch, in: app)
        press("Choose App…")
        press("YAML")
        press("Form")
        let contents = try Data(contentsOf: sample)
        XCTAssertEqual(contents, Data("generated preview".utf8))
        save()
        let details = window.buttons["Details for Paper Studio"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 6))
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = "Installed personal plugin"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.terminate()
        openManager()
        press("Details for Paper Studio")
        press("Edit Plugin")
        // Native grouped Form exposes the field label as a neighboring static text.
        let fields = window.textFields
        let name = fields.matching(NSPredicate(format: "value == %@", "Paper Studio")).element
        clickFixtureControl(name, in: app)
        XCTAssertEqual(app.state, .runningForeground)
        // Clear the line without leaving selected text for XCTest's next accessibility snapshot.
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: .command)
        XCTAssertEqual(app.state, .runningForeground)
        app.typeText("Studio Copy")
        let renamed = fields.matching(NSPredicate(format: "value == %@", "Studio Copy"))
        XCTAssertEqual(renamed.count, 1)
        save()
        press("Disable Studio Copy")
        XCTAssertTrue(window.buttons["Enable Studio Copy"].waitForExistence(timeout: 6))
        press("Details for Studio Copy")
        press("Remove Plugin…")
        // A native confirmation can be exposed outside the window's AX subtree.
        XCTAssertTrue(window.exists)
        clickFixtureControl(app.buttons["Remove Configuration"], in: app)
        XCTAssertTrue(window.buttons["Details for Studio Copy"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try Data(contentsOf: sample), contents)
        closeFixturePlugins(app)
    }
}
