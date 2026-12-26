import XCTest

final class CleanupReviewUITests: FixtureTestCase {
    func testWebsiteFilesRegroupSearchCancelAndReplacement() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari", "--replaced"]
        launchFixture(app)
        XCTAssertEqual(app.sheets.count, 0)
        app.buttons["Scan All Caches"].click()
        selectImages(app)
        app.radioButtons["By Type"].click()
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
        let search = app.textFields["Search"]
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

    private func selectImages(_ app: XCUIApplication) {
        expand(app, "Safari")
        expand(app, "Website Cache")
        expand(app, "Images")
        app.checkBoxes["Select header-background.webp"].click()
        app.checkBoxes["Select thumbnail-sprite.png"].click()
        XCTAssertEqual(app.checkBoxes["Select product-gallery.avif"].value as? Int, 0)
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
    }
}
