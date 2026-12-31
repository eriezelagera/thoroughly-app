import XCTest

/// Exercise generated prose through the normal validator using only the isolated provider.
final class GeneratedExplainUITests: FixtureTestCase {
    private let web = "A page can reuse images to load faster. Downloading them again may take time."
    private let webOffline = "Web caches can store copies of website images, scripts and other page resources. Pages may load more slowly while these resources download again."

    private func offlineText(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        // The full web explanation exceeds XCTest's 128-character identifier limit.
        app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", text, text)).firstMatch
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.sheets.firstMatch.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func enable(_ app: XCUIApplication) {
        clickFixtureControl(app.links["About on-device AI"].firstMatch, in: app)
        clickFixtureControl(app.buttons["Enable On-Device AI"], in: app)
    }

    private func summary(_ flags: [String]) throws -> XCUIApplication {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari", "--fixture-prose"] + flags
        launchFixture(app)
        clickFixtureControl(app.buttons["Scan My Mac"], in: app)
        clickFixtureControl(app.buttons["Summary for Safari"], in: app)
        XCTAssertTrue(offlineText(app, webOffline).waitForExistence(timeout: 5))
        enable(app)
        clickFixtureControl(app.buttons["Explain Website Cache"], in: app)
        return app
    }

    private func verify(_ app: XCUIApplication, _ expected: String, replacing offline: String) {
        let annotation = app.descendants(matching: .any)["insight.annotation"]
        XCTAssertTrue(annotation.waitForExistence(timeout: 6))
        let text = annotation.label + " " + (annotation.value as? String ?? "")
        XCTAssertTrue(text.contains(expected), text)
        XCTAssertTrue(text.contains("Simulated answer · Example data"))
        XCTAssertTrue(text.contains("AI can make mistakes. Check the scan facts."))
        XCTAssertFalse(offlineText(app, offline).exists)
        XCTAssertFalse(app.buttons["Use name in draft"].exists)
    }

    func testNormalizedSafariAndDismiss() throws {
        let app = try summary([])
        verify(app, web, replacing: webOffline)
        capture(app, "Safari generated")
        clickFixtureControl(app.buttons["Dismiss answer"], in: app)
        XCTAssertTrue(app.buttons["Explain Website Cache"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.descendants(matching: .any)["insight.annotation"].exists)
        clickFixtureControl(app.buttons["Done"], in: app)
        XCTAssertTrue(app.staticTexts["Nothing selected"].waitForExistence(timeout: 4))
    }

    func testInvalidImpactFallsBack() throws {
        let app = try summary(["--mismatch"])
        XCTAssertTrue(app.staticTexts["The answer couldn’t be verified against the scan facts."].waitForExistence(timeout: 5))
        XCTAssertTrue(offlineText(app, webOffline).exists)
        XCTAssertTrue(app.buttons["Explain Website Cache"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["insight.annotation"].exists)
        capture(app, "Rejected pair and offline fallback")
    }

    func testCancelIgnoresLateAnswerAndAllowsRetry() throws {
        let app = try summary(["--cancel-late"])
        let cancel = app.buttons["Cancel request"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        capture(app, "Pending request")
        clickFixtureControl(cancel, in: app)
        let explain = app.buttons["Explain Website Cache"]
        XCTAssertTrue(explain.waitForExistence(timeout: 5))
        XCTAssertFalse(cancel.exists)
        XCTAssertFalse(app.descendants(matching: .any)["insight.annotation"].waitForExistence(timeout: 1))
        capture(app, "Cancelled request")
        clickFixtureControl(explain, in: app)
        verify(app, web, replacing: webOffline)
    }

    func testNormalizedPaperStudioPreview() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--discovery", "--fixture-prose"]
        launchFixture(app, showingPlugins: true)
        for name in ["Discover App…", "Discover Files", "Inspect RenderPreviews"] {
            clickFixtureControl(app.buttons[name].firstMatch, in: app)
        }
        enable(app)
        clickFixtureControl(app.buttons["Explain this result"].firstMatch, in: app)
        verify(app, "The app can reuse previews for faster display. Regenerating them may take time.",
               replacing: "These may be previews used to display a project. Rebuilding these files may take time.")
        XCTAssertTrue(app.staticTexts["No folders selected"].exists)
        XCTAssertFalse(app.buttons["Create Plugin…"].firstMatch.isEnabled)
        capture(app, "Paper Studio generated")
    }
}

/// This suite is available only in the isolated app with synthetic preferences and provider.
final class ResultExplanationUITests: FixtureTestCase {
    func testSummaryExplanationsRequireConsentAndStayInTheirSheet() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        app.buttons["Summary for Safari"].click()
        let explain = app.buttons["Explain Website Cache"]
        let answer = app.descendants(matching: .any)["insight.annotation"]
        XCTAssertTrue(app.links["About on-device AI"].waitForExistence(timeout: 5))
        XCTAssertFalse(explain.exists)
        app.links["About on-device AI"].click()
        app.buttons["Enable On-Device AI"].click()
        XCTAssertTrue(explain.waitForExistence(timeout: 5))
        XCTAssertFalse(answer.exists)
        XCTAssertFalse(app.buttons["Suggest a type"].exists)
        explain.click()
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        XCTAssertTrue((answer.label + " " + (answer.value as? String ?? "")).contains("download again"))
        app.buttons["Done"].click()
        XCTAssertTrue(answer.waitForNonExistence(timeout: 3))

        expand(app, "Safari")
        expand(app, "Website Cache")
        app.buttons["Summary for Images"].click()
        XCTAssertTrue(explain.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Explain Cookies and Site Data"].exists)
        XCTAssertFalse(answer.exists)
        explain.click()
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        app.buttons["Turn Off AI"].click()
        XCTAssertTrue(answer.waitForNonExistence(timeout: 3))
        XCTAssertFalse(explain.exists)
        app.buttons["Done"].click()
        XCTAssertTrue(app.staticTexts["Nothing selected"].exists)
    }

    func testExplicitExplanationAndPreferenceAcrossRestart() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--catalog"]
        func inspect() {
            launchFixture(app)
            app.buttons["Scan My Mac"].click()
            expand(app, "uv")
            expand(app, "Cached resources")
            app.buttons["Details for uv packages"].click()
            XCTAssertTrue(app.staticTexts["Thoroughly catalog · 1.0.0"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.staticTexts["Changing these files may disrupt active tools."].exists)
        }
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.windows["review"].firstMatch.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        inspect()
        // Review-only entries keep the offline explanation. Type suggestions still require consent.
        let generate = app.buttons["Suggest a type"]
        XCTAssertFalse(generate.exists)
        let info = app.links["About on-device AI"]
        info.click()
        XCTAssertTrue(app.staticTexts["Apple Foundation Models"].waitForExistence(timeout: 5))
        capture("Disclosure")
        app.buttons["Keep AI Off"].click()
        XCTAssertTrue(info.waitForExistence(timeout: 5))
        XCTAssertFalse(generate.exists)
        info.click()
        app.buttons["Enable On-Device AI"].click()
        XCTAssertTrue(generate.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Explain this result"].exists)
        app.terminate()
        inspect()
        XCTAssertTrue(generate.waitForExistence(timeout: 5))
        let result = app.descendants(matching: .any).matching(identifier: "insight.annotation")
        XCTAssertEqual(result.count, 0)
        // The offline explanation can push the action below the inspector's viewport.
        let inspector = app.windows["review"].sheets.firstMatch.scrollViews.firstMatch
        XCTAssertTrue(inspector.waitForExistence(timeout: 5))
        if generate.frame.maxY > inspector.frame.maxY {
            inspector.scroll(byDeltaX: 0, deltaY: -200)
        }
        clickFixtureControl(generate, in: app)
        XCTAssertTrue(result.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(result.count, 1)
        let annotation = result.firstMatch
        let speech = annotation.label + " " + (annotation.value as? String ?? "")
        XCTAssertTrue(speech.contains("Simulated answer · Example data"))
        XCTAssertTrue(speech.contains("Type confidence · Unknown"))
        XCTAssertTrue(speech.contains("AI can make mistakes. Check the scan facts."))
        capture("Labeled explanation")
        app.buttons["Dismiss answer"].click()
        XCTAssertTrue(annotation.waitForNonExistence(timeout: 4))
        app.buttons["Turn Off AI"].click()
        XCTAssertFalse(generate.exists)
        app.buttons["Done"].click()
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
        app.terminate()
        app.launchArguments.append("--ai-unavailable")
        inspect()
        XCTAssertFalse(generate.exists)
        info.click()
        app.buttons["Enable On-Device AI"].click()
        XCTAssertTrue(app.staticTexts["Apple Intelligence is turned off."].waitForExistence(timeout: 5))
        XCTAssertFalse(generate.exists)
        XCTAssertTrue(app.staticTexts["Thoroughly catalog · 1.0.0"].exists)
        capture("Unavailable")
        app.buttons["Turn Off AI"].click()
    }
}
