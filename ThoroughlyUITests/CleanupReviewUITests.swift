import XCTest

final class CleanupReviewUITests: FixtureTestCase {
    func testFilterPreservesSelectionAndHomeResetsReview() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan All Caches"].click()
        selectImages(app)
        app.radioButtons["By Location"].click()
        let filter = app.popUpButtons["review.filter"]
        filter.click()
        app.menuItems["Locked"].click()
        XCTAssertTrue(app.staticTexts["2 selected targets hidden"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Review…"].isEnabled)
        filter.click()
        app.menuItems["Selected"].click()
        XCTAssertFalse(app.staticTexts["2 selected targets hidden"].exists)
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
        app.typeKey("f", modifierFlags: .command)
        app.typeText("header")
        let hidden = app.staticTexts["1 selected target hidden"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(hidden.waitForNonExistence(timeout: 3))
        XCTAssertEqual(app.searchFields["Search"].value as? String, "")
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
        app.buttons["Home"].click()
        XCTAssertTrue(app.buttons["Scan All Caches"].waitForExistence(timeout: 5))
        app.buttons["Scan All Caches"].click()
        XCTAssertTrue(app.staticTexts["Nothing selected"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
    }

    func testSelectionCheckboxesAfterRegrouping() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan All Caches"].click()
        selectImages(app)
        app.radioButtons["By Type"].click()
        app.radioButtons["By App"].click()
        expandImages(app)

        let safari = app.checkBoxes["Select visible items in Safari"]
        XCTAssertTrue(safari.waitForExistence(timeout: 3))
        XCTAssertEqual(safari.value as? Int, 2)
        XCTAssertTrue(safari.isEnabled)
        let cookies = app.checkBoxes["Select visible items in Cookies and Site Data"]
        XCTAssertTrue(cookies.exists)
        XCTAssertFalse(cookies.isEnabled)
        XCTAssertEqual(app.checkBoxes["Select header-background.webp"].value as? Int, 1)
        XCTAssertEqual(app.checkBoxes["Select product-gallery.avif"].value as? Int, 0)
        XCTAssertEqual(app.checkBoxes["Select thumbnail-sprite.png"].value as? Int, 1)

        safari.click()
        XCTAssertTrue(app.staticTexts["3 files selected · 160 MB"].waitForExistence(timeout: 3))
        XCTAssertEqual(safari.value as? Int, 1)
        XCTAssertFalse(cookies.isEnabled)
        safari.click()
        XCTAssertTrue(app.staticTexts["Nothing selected"].waitForExistence(timeout: 3))
        XCTAssertEqual(safari.value as? Int, 0)
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
    }

    func testEscapeCancelsAndReturnsFocusToReview() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan All Caches"].click()
        selectImages(app)
        app.radioButtons["By Type"].click()
        app.typeKey("f", modifierFlags: .command)
        app.typeText("header")
        let hidden = app.staticTexts["1 selected target hidden"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 3))
        app.buttons["Review…"].click()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 4))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 4))
        XCTAssertEqual(app.sheets.count, 0)
        XCTAssertEqual(app.searchFields["Search"].value as? String, "header")
        XCTAssertEqual(app.radioButtons["By Type"].value as? Int, 1)
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
        XCTAssertTrue(hidden.exists)
        XCTAssertFalse(app.buttons["Last receipt"].exists)

        // Space activates the focused control, unlike Return's default action.
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(cancel.waitForExistence(timeout: 4))
        XCTAssertTrue(app.checkBoxes["Include header-background.webp"].exists)
        XCTAssertTrue(app.checkBoxes["Include thumbnail-sprite.png"].exists)
        XCTAssertFalse(app.checkBoxes["Include product-gallery.avif"].exists)
        cancel.click()
    }

    func testWebsiteFilesRegroupSearchCancelAndReplacement() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari", "--replaced"]
        launchFixture(app)
        XCTAssertEqual(app.sheets.count, 0)
        app.buttons["Scan All Caches"].click()
        selectImages(app)
        app.radioButtons["By Type"].click()
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
        let search = app.searchFields["Search"]
        app.typeKey("f", modifierFlags: .command)
        app.typeText("header")
        XCTAssertEqual(search.value as? String, "header")
        XCTAssertTrue(app.staticTexts["1 selected target hidden"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Estimates · 162 MB found · 160 MB eligible"].exists)
        app.typeText("xyz")
        XCTAssertTrue(app.staticTexts["No search results"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["2 selected targets hidden"].exists)
        XCTAssertTrue(app.buttons["Review…"].isEnabled)
        app.buttons["Review…"].click()
        let base = "/Example/Safari/Website Cache/Images/"
        XCTAssertTrue(app.staticTexts[base + "header-background.webp"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[base + "thumbnail-sprite.png"].exists)
        XCTAssertFalse(app.staticTexts[base + "product-gallery.avif"].exists)
        app.buttons["Cancel"].click()
        app.radioButtons["By App"].click()
        app.buttons["Rescan"].click()
        XCTAssertTrue(app.staticTexts["Nothing selected"].waitForExistence(timeout: 5))
        selectImages(app)
        app.buttons["Review…"].click()
        app.buttons["Move to Trash"].click()
        XCTAssertTrue(app.staticTexts["Moved to Trash"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Skipped'")).firstMatch.exists)
    }

    private func expandImages(_ app: XCUIApplication) {
        expand(app, "Safari")
        expand(app, "Website Cache")
        expand(app, "Images")
    }

    private func selectImages(_ app: XCUIApplication) {
        expandImages(app)
        app.checkBoxes["Select header-background.webp"].click()
        app.checkBoxes["Select thumbnail-sprite.png"].click()
        XCTAssertEqual(app.checkBoxes["Select product-gallery.avif"].value as? Int, 0)
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
    }
}
