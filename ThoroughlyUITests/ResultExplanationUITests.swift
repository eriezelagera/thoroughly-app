import XCTest

/// This suite is available only in the isolated app with synthetic preferences and provider.
final class ResultExplanationUITests: FixtureTestCase {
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
        let generate = app.buttons["Explain this result"]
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
        app.terminate()
        inspect()
        XCTAssertTrue(generate.waitForExistence(timeout: 5))
        let result = app.descendants(matching: .any).matching(identifier: "insight.annotation")
        XCTAssertEqual(result.count, 0)
        generate.click()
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
