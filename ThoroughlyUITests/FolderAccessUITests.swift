import XCTest

/// Only the isolated build contains the deterministic picker and generated permission scenarios.
final class FolderAccessUITests: FixtureTestCase {
    private func launch(_ scenario: String, id: String = UUID().uuidString) throws -> XCUIApplication {
        let app = try fixture()
        app.launchArguments = ["--journal", id, "--access", scenario]
        launchFixture(app)
        XCTAssertTrue(app.buttons["Scan My Mac"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.sheets.count, 0)
        app.buttons["Scan My Mac"].click()
        XCTAssertTrue(app.staticTexts["Partial scan · Access needed"].waitForExistence(timeout: 5))
        expand(app, "Demo")
        expand(app, "Images")
        return app
    }

    private func request(_ app: XCUIApplication) {
        app.buttons["Details for Demo • Preview"].click()
        app.buttons["Grant Access…"].click()
    }

    func testWrongFolderAndExplicitRetry() throws {
        let app = try launch("--wrong")
        app.buttons["Details for Demo • Preview"].click()
        let sheet = app.sheets.firstMatch
        let help = sheet.staticTexts["inspection.privacyHelp"]
        XCTAssertTrue(help.waitForExistence(timeout: 4))
        XCTAssertTrue((help.value as? String ?? help.label).contains("Privacy & Security → Files & Folders"))
        XCTAssertTrue(sheet.buttons["Grant Access…"].isEnabled)
        let shot = XCTAttachment(screenshot: sheet.screenshot())
        shot.name = "Folder access guidance"
        shot.lifetime = .keepAlways
        add(shot)
        sheet.buttons["Skip"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
        request(app)
        XCTAssertTrue(app.staticTexts["Choose only the folder shown in Details."].waitForExistence(timeout: 5))
        request(app)
        XCTAssertTrue(app.staticTexts["Nothing selected"].waitForExistence(timeout: 5))
    }

    func testCancelOrDenyKeepsPartialResults() throws {
        for option in ["--cancel", "--deny"] {
            let app = try launch(option)
            request(app)
            XCTAssertTrue(app.staticTexts["Access skipped. Other results are still available."].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Thumbnails"].exists)
            XCTAssertFalse(app.buttons["Review…"].isEnabled)
            app.terminate()
        }
    }

    private func reviewAfterGrant(_ app: XCUIApplication) {
        request(app)
        XCTAssertTrue(app.links["Scan My Mac"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
        expand(app, "Demo")
        expand(app, "Images")
        app.checkBoxes["Select Demo • Preview"].click()
        app.buttons["Review…"].click()
        XCTAssertTrue(app.buttons["Move to Trash"].waitForExistence(timeout: 5))
    }

    func testRevocationInvalidatesOpenReview() throws {
        let app = try launch("--revoke")
        reviewAfterGrant(app)
        // The sandboxed runner cannot mutate the app's generated folders.
        // Keep the original review open while the fixture changes the real directory.
        app.buttons["Replace generated Preview"].click()
        XCTAssertTrue(app.staticTexts["Preview identity changed"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Move to Trash"].isEnabled)
        app.buttons["Move to Trash"].click()
        XCTAssertTrue(app.staticTexts["Access needed. The folder changed or is no longer readable. Scan again to continue."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Cleanup receipt"].exists)
        XCTAssertFalse(app.buttons["Last receipt"].exists)
    }

    func testPermissionLossAtCommitSkipsMove() throws {
        let app = try launch("--loss")
        reviewAfterGrant(app)
        app.buttons["Move to Trash"].click()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Skipped'"))
            .firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Moved to Trash"].exists)
    }

    func testBusyToIdleRequiresRescan() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--busy"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        expand(app, "Preview")
        expand(app, "Tests")
        XCTAssertTrue(app.staticTexts["In use"].exists)
        app.buttons["Details for Preview"].click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))
        XCTAssertFalse(sheet.staticTexts["inspection.privacyHelp"].exists)
        sheet.buttons["Done"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 3))
        app.buttons["Rescan"].click()
        expand(app, "Preview")
        expand(app, "Tests")
        XCTAssertTrue(app.checkBoxes["Select Preview"].exists)
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
    }
}
