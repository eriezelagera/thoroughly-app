import XCTest

final class CleanupReviewUITests: FixtureTestCase {
    private func searchForHeader(_ app: XCUIApplication, keyboard: Bool = true) {
        let field = app.searchFields["Search"]
        if keyboard { app.typeKey("f", modifierFlags: .command) }
        else { field.click() }
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        app.typeText("header")
        XCTAssertEqual(field.value as? String, "header")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.windows["review"].firstMatch.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    func testPreviewAppFolderAndPatternsWithoutChangingResults() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        app.staticTexts["Safari"].firstMatch.rightClick()
        app.menuItems["Exclude App Group…"].click()
        XCTAssertTrue(app.staticTexts["Results affected in this scan (4)"].waitForExistence(timeout: 4))
        capture(app, "App exclusion")
        app.buttons["Cancel"].click()
        expandImages(app)
        app.staticTexts["Images"].firstMatch.rightClick()
        app.menuItems["Exclude Folder…"].click()
        XCTAssertTrue(app.staticTexts["Results affected in this scan (3)"].waitForExistence(timeout: 4))
        app.typeKey(.escape, modifierFlags: [])
        app.buttons["New Exclusion…"].click()
        let pattern = app.textFields["exclusion.pattern"]
        XCTAssertTrue(pattern.waitForExistence(timeout: 3))
        pattern.click()
        pattern.typeText("*.webp")
        XCTAssertTrue(app.staticTexts["Results affected in this scan (1)"].waitForExistence(timeout: 4))
        app.radioButtons["Full path"].click()
        pattern.click()
        pattern.typeKey("a", modifierFlags: .command)
        pattern.typeText("*/Images/*")
        XCTAssertTrue(app.staticTexts["Results affected in this scan (3)"].waitForExistence(timeout: 4))
        capture(app, "Path preview")
        app.buttons["Cancel"].click()
        XCTAssertFalse(app.buttons["Previous Filter"].exists)
        XCTAssertFalse(app.buttons["Next Filter"].exists)
        XCTAssertTrue(app.staticTexts["Safari"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
    }

    func testManualPackageGuidesAndXcodeMarkersStayOutsideSelection() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--manager-guides"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        for owner in ["Homebrew", "uv"] {
            let brew = owner == "Homebrew"
            expand(app, owner)
            expand(app, "Cached resources", inGroup: owner)
            let title = brew ? "Homebrew downloads" : "uv packages"
            let name = app.staticTexts[title].firstMatch
            XCTAssertTrue(name.waitForExistence(timeout: 3))
            name.rightClick()
            clickFixtureControl(app.menuItems["Get Info"], in: app)
            XCTAssertTrue(app.staticTexts[brew ? "High · Homebrew download names" : "High · uv cache layout"].waitForExistence(timeout: 3))
            app.buttons["Manage with " + owner + "…"].click()
            let path = app.textFields["maintenance.path"]
            XCTAssertTrue(path.waitForExistence(timeout: 3))
            XCTAssertTrue(app.staticTexts[brew ? "brew --cache" : "uv cache dir"].exists)
            path.click()
            path.typeText("/Example")
            XCTAssertTrue(app.staticTexts["Different cache location. Check your tool’s configuration before continuing."].exists)
            let copy = app.buttons["Copy cleanup command"]
            XCTAssertFalse(copy.exists)
            path.typeText(brew ? "/Library/Caches/Homebrew" : "/.cache/uv")
            XCTAssertTrue(copy.waitForExistence(timeout: 3))
            XCTAssertFalse(copy.isEnabled)
            XCTAssertTrue(app.staticTexts[brew ? "HOMEBREW_NO_AUTOREMOVE=1 brew cleanup --dry-run" : "uv cache size"].exists)
            if !brew {
                let warning = "Size covers the whole cache. There’s no prune preview. Pruning removes unused entries and centralized project environments. Symlinks to removed files will break."
                let exactWarning = NSPredicate(format: "value == %@ OR label == %@", warning, warning)
                XCTAssertTrue(app.staticTexts.matching(exactWarning).firstMatch.exists)
            }
            let ack = app.checkBoxes[brew ? "I reviewed the preview and its scope." : "I checked the environments and understand the scope."]
            ack.click()
            XCTAssertTrue(copy.isEnabled)
            capture(app, owner + " guidance")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(path.waitForNonExistence(timeout: 3))
            app.buttons["Done"].click()
            XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 3))
            expand(app, "Select visible items in " + owner, inGroup: owner)
        }
        expand(app, "Xcode")
        expand(app, "Compiler cache", inGroup: "Xcode")
        clickFixtureControl(app.buttons["Details for Xcode • ModuleCache.noindex"], in: app)
        XCTAssertTrue(app.staticTexts["Tombstone files"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Manage with uv…"].exists)
        XCTAssertFalse(app.buttons["Manage with Homebrew…"].exists)
        capture(app, "Compiler markers")
        app.buttons["Done"].click()
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
    }

    func testRecognizedWebCachesStayProtectedDuringPartialScan() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--web-confidence"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        let sheet = app.sheets.firstMatch
        for (owner, title) in [("Codex", "Codex • Web cache"), ("Steam", "Steam • Cache")] {
            app.buttons["Summary for " + owner].click()
            XCTAssertTrue(sheet.staticTexts["High · Chromium cache layout"].firstMatch.waitForExistence(timeout: 4))
            XCTAssertTrue(sheet.staticTexts["Partial scan · App inventory incomplete"].firstMatch.exists)
            XCTAssertTrue(sheet.staticTexts["Protected"].firstMatch.exists)
            capture(app, owner + " summary")
            sheet.buttons["Done"].click()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 3))
            expand(app, owner)
            expand(app, "Web cache", inGroup: owner)
            XCTAssertFalse(app.checkBoxes["Select " + title].exists)
            app.buttons["Details for " + title].click()
            XCTAssertTrue(sheet.waitForExistence(timeout: 4))
            for value in ["Match confidence", "High · Chromium cache layout", "Cleanup eligibility",
                          "Protected", "Scan coverage", "Partial scan · App inventory incomplete"] {
                XCTAssertTrue(sheet.staticTexts[value].firstMatch.exists, value)
            }
            capture(app, owner + " details")
            sheet.buttons["Done"].click()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 3))
            XCTAssertFalse(app.buttons["Review…"].isEnabled)
        }
    }

    func testLockedObservationHasAnEnabledGetInfoButton() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--observation"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        expand(app, "Studio")
        expand(app, "Previews")
        expand(app, "Images")
        let info = app.buttons["Get Info for preview.webp"]
        XCTAssertTrue(info.isEnabled)
        info.rightClick()
        XCTAssertTrue(app.menuItems["Reveal in Finder"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.menuItems["Reveal in Finder"].isEnabled)
        XCTAssertTrue(app.menuItems["Copy Path"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        info.click()
        XCTAssertTrue(app.staticTexts["/Example/Studio/Images/preview.webp"].waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
    }

    func testSaveExclusionAndRemoveInSettings() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        app.staticTexts["Safari"].firstMatch.rightClick()
        app.menuItems["Exclude App Group…"].click()
        app.buttons["Save Exclusion"].click()
        XCTAssertTrue(app.buttons["Scan My Mac"].waitForExistence(timeout: 4))
        app.terminate()
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        XCTAssertFalse(app.staticTexts["Safari"].firstMatch.exists)
        app.links["4 excluded"].click()
        XCTAssertTrue(app.staticTexts["Safari"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.checkBoxes["Select visible items in Safari"].isEnabled)
        capture(app, "Excluded")
        app.typeKey(",", modifierFlags: .command)
        // macOS restores the last Settings tab across launches.
        app.buttons["General"].click()
        app.buttons["settings.exclusions"].click()
        app.buttons["Remove exclusion for Safari"].click()
        XCTAssertTrue(app.buttons["Scan My Mac"].waitForExistence(timeout: 4))
        app.typeKey("w", modifierFlags: .command)
        app.buttons["Scan My Mac"].click()
        XCTAssertTrue(app.checkBoxes["Select visible items in Safari"].isEnabled)
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
    }

    func testSimulatedWebsiteExplanationAndProtectedCookies() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        expandImages(app)
        app.buttons["Get Info for header-background.webp"].click()
        XCTAssertTrue(app.staticTexts["Simulated Safari example"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Explain this result"].exists)
        app.links["About on-device AI"].click()
        app.buttons["Enable On-Device AI"].click()
        func answer() -> String {
            app.buttons["Explain this result"].click()
            let annotation = app.descendants(matching: .any)["insight.annotation"]
            XCTAssertTrue(annotation.waitForExistence(timeout: 6))
            return annotation.label + " " + (annotation.value as? String ?? "")
        }
        let web = answer()
        XCTAssertTrue(web.contains("Simulated answer"))
        XCTAssertTrue(web.contains("website images"))
        XCTAssertTrue(web.contains("download again"))
        app.buttons["Done"].click()
        expand(app, "Cookies and Site Data")
        app.buttons["Details for Safari • Cookies"].click()
        XCTAssertTrue(app.staticTexts["The type and purpose are uncertain. Check the original app. The effect of a change is unknown."]
            .waitForExistence(timeout: 3))
        XCTAssertFalse(app.sheets.firstMatch.staticTexts["inspection.privacyHelp"].exists)
        XCTAssertFalse(app.buttons["Explain this result"].exists)
        app.buttons["Done"].click()
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
    }

    func testPathCommandsUseResultRowsWithoutChangingSelection() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        func check(_ row: XCUIElement, exactPath: Bool = false, hasCommands: Bool = true) {
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.rightClick()
            XCTAssertTrue(app.menuItems["Get Info"].waitForExistence(timeout: 3))
            let reveal = app.menuItems["Reveal in Finder"]
            let copy = app.menuItems["Copy Path"]
            XCTAssertEqual(reveal.exists, hasCommands)
            XCTAssertEqual(copy.exists, hasCommands)
            if hasCommands {
                // The host may have no unique Safari installation.
                XCTAssertEqual(reveal.isEnabled, copy.isEnabled)
                if exactPath { XCTAssertTrue(copy.isEnabled) }
            }
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.menuItems["Get Info"].waitForNonExistence(timeout: 3))
        }
        check(app.staticTexts["Safari"].firstMatch)
        selectImages(app)
        check(app.staticTexts["Website Cache"].firstMatch, hasCommands: false)
        check(app.staticTexts["Images"].firstMatch, exactPath: true)
        check(app.buttons["Get Info for header-background.webp"], exactPath: true)
        expand(app, "Cookies and Site Data")
        check(app.staticTexts["Safari • Cookies"].firstMatch, exactPath: true)
        app.radioButtons["By Location"].click()
        let location = "/Example/Safari/Website Cache/Images"
        check(app.staticTexts[location].firstMatch, exactPath: true)
        expand(app, location)
        check(app.staticTexts["Safari"].firstMatch)
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
        capture(app, "Location after menu dismissal")
    }

    func testInspectedFileMenuKeepsWholeFolderSelection() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--inspected-file"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        expand(app, "Preview")
        expand(app, "Tests")
        let title = app.staticTexts["Preview • Covers"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        title.rightClick()
        app.menuItems["Get Info"].click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.staticTexts["On-device AI is off"].waitForExistence(timeout: 4))
        XCTAssertFalse(sheet.staticTexts["inspection.privacyHelp"].exists)
        sheet.buttons["Done"].click()
        let folder = app.checkBoxes["Select Preview • Covers"]
        folder.click()
        title.click()
        let path = "/Example/Library/Caches/Preview • Covers/Cover image.webp"
        let file = app.staticTexts[path].firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 4))
        file.rightClick()
        XCTAssertTrue(app.menuItems["Reveal in Finder"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.menuItems["Reveal in Finder"].isEnabled)
        XCTAssertTrue(app.menuItems["Copy Path"].isEnabled)
        XCTAssertFalse(app.menuItems["Move to Trash"].exists)
        app.menuItems["Get Info…"].click()
        XCTAssertTrue(sheet.staticTexts[path].waitForExistence(timeout: 3))
        XCTAssertTrue(sheet.staticTexts["Whole folder only. Files are shown for inspection."].exists)
        sheet.buttons["Done"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 3))
        XCTAssertEqual(folder.value as? Int, 1)
        XCTAssertFalse(app.checkBoxes["Select Cover image.webp"].exists)
        capture(app, "Inspection-only file")
    }

    func testGroupAndFolderInfoLeaveSelectionAlone() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        app.buttons["Summary for Safari"].click()
        let summary = app.sheets.firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 3))
        XCTAssertTrue(summary.staticTexts["162 MB"].firstMatch.exists)
        XCTAssertTrue(summary.staticTexts["Complete"].firstMatch.exists)
        XCTAssertTrue(summary.staticTexts["Available for review"].firstMatch.exists)
        XCTAssertTrue(summary.staticTexts["header-background.webp"].exists)
        capture(app, "Summary")
        XCTAssertTrue(app.staticTexts["File matches"].exists)
        XCTAssertTrue(app.staticTexts["Keeps sign-ins."].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["File matches"].waitForNonExistence(timeout: 3))
        selectImages(app)
        XCTAssertFalse(app.buttons["Details for header-background.webp"].exists)
        app.buttons["Summary for Images"].click()
        XCTAssertTrue(summary.staticTexts["/Example/Safari/Website Cache/Images"].waitForExistence(timeout: 3))
        XCTAssertFalse(summary.staticTexts["Keeps sign-ins."].exists)
        app.typeKey("a", modifierFlags: [.command, .shift])
        summary.buttons["Done"].click()
        XCTAssertTrue(summary.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
        app.staticTexts["Images"].firstMatch.rightClick()
        app.menuItems["Get Info"].click()
        XCTAssertTrue(app.staticTexts["File matches"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Keeps sign-ins."].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
        app.buttons["Get Info for header-background.webp"].rightClick()
        app.menuItems["Get Info"].click()
        XCTAssertTrue(app.staticTexts["/Example/Safari/Website Cache/Images/header-background.webp"].waitForExistence(timeout: 3))
        app.buttons["Done"].click()
        capture(app, "Results")
        let field = app.searchFields["Search"]
        let plugins = app.buttons["Cleaning Plugins"]
        let group = app.radioButtons["By Type"]
        let center = group.frame.midX
        let compact = field.frame
        let gap = compact.minX - plugins.frame.maxX
        XCTAssertLessThan(compact.width, 60)
        XCTAssertGreaterThan(gap, 0)
        if #available(macOS 26, *) {
            XCTAssertLessThan(gap, 20)
            XCTAssertEqual(center, app.windows["review"].firstMatch.frame.midX, accuracy: 5)
        }
        searchForHeader(app, keyboard: false)
        XCTAssertTrue(app.staticTexts["1 selected target hidden"].waitForExistence(timeout: 3))
        capture(app, "Search")
        XCTAssertTrue(app.buttons["Home"].isHittable)
        XCTAssertTrue(app.radioButtons["By App"].isHittable)
        XCTAssertTrue(plugins.isHittable)
        XCTAssertGreaterThan(field.frame.width, compact.width + 100)
        XCTAssertEqual(field.frame.maxX, compact.maxX, accuracy: 3)
        XCTAssertEqual(group.frame.midX, center, accuracy: 3)
        XCTAssertLessThan(plugins.frame.maxX, field.frame.minX)
        if #available(macOS 26, *) {
            XCTAssertEqual(field.frame.minX - plugins.frame.maxX, gap, accuracy: 3)
        }
        app.staticTexts["Safari"].firstMatch.rightClick()
        app.menuItems["Get Info"].click()
        XCTAssertTrue(app.staticTexts["File matches"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Keeps sign-ins."].exists)
    }

    func testCustomHotkeysAndRestore() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--combined"]
        func settings() {
            app.typeKey(",", modifierFlags: .command)
            let tab = app.buttons["Hotkeys"].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 4))
            tab.click()
        }
        launchFixture(app)
        settings()
        let all = app.buttons["hotkey.selectAll"]
        XCTAssertTrue(all.waitForExistence(timeout: 3))
        XCTAssertEqual(all.value as? String, "⌘A")
        all.click()
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Shortcut already in use."].waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(all.value as? String, "⌘A")
        app.buttons["hotkey.clear.selectAll"].click()
        XCTAssertEqual(all.value as? String, "Record Shortcut")
        all.click()
        app.typeKey("7", modifierFlags: .command)
        XCTAssertEqual(all.value as? String, "⌘7")
        let shot = XCTAttachment(screenshot: app.windows.containing(.button, identifier: "hotkey.selectAll").firstMatch.screenshot())
        shot.name = "Hotkeys"
        shot.lifetime = .keepAlways
        add(shot)
        app.typeKey("w", modifierFlags: .command)
        app.terminate()
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        let empty = app.staticTexts["Nothing selected"]
        XCTAssertTrue(empty.waitForExistence(timeout: 3))
        app.typeKey("a", modifierFlags: .command)
        XCTAssertTrue(empty.exists)
        app.typeKey("7", modifierFlags: .command)
        XCTAssertTrue(empty.waitForNonExistence(timeout: 3))
        settings()
        app.buttons["Restore Defaults"].click()
        app.typeKey("w", modifierFlags: .command)
        app.links["Clear"].click()
        app.typeKey("7", modifierFlags: .command)
        XCTAssertTrue(empty.exists)
        app.typeKey("a", modifierFlags: .command)
        XCTAssertTrue(empty.waitForNonExistence(timeout: 3))
    }

    func testRecorderFocusAndTextEditing() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--combined"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        app.links["Select All"].click()
        app.typeKey(",", modifierFlags: .command)
        app.buttons["Hotkeys"].click()
        let type = app.buttons["hotkey.type"]
        let rescan = app.buttons["hotkey.rescan"]
        type.click()
        app.typeKey("b", modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Use a different shortcut with ⌘ or ⌃."].waitForExistence(timeout: 3))
        app.buttons["General"].click()
        app.buttons["Hotkeys"].click()
        XCTAssertEqual(type.value as? String, "⌘2")
        type.click()
        rescan.click()
        app.typeKey("a", modifierFlags: [.control, .shift])
        XCTAssertEqual(rescan.value as? String, "⌃⇧A")
        type.click()
        app.typeKey("k", modifierFlags: [.control, .option, .shift])
        let shot = XCTAttachment(screenshot: app.windows.containing(.button, identifier: "hotkey.type").firstMatch.screenshot())
        shot.name = "Recorded"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertEqual(type.value as? String, "⌃⌥⇧K")
        app.buttons["hotkey.clearFilters"].click()
        app.typeKey("7", modifierFlags: .command)
        XCTAssertEqual(app.buttons["hotkey.clearFilters"].value as? String, "⌘7")
        app.typeKey("w", modifierFlags: .command)
        app.typeKey("k", modifierFlags: [.control, .option, .shift])
        XCTAssertEqual(app.radioButtons["By Type"].value as? Int, 1)
        app.popUpButtons["review.filter"].click()
        app.menuItems["Locked"].click()
        let hidden = app.staticTexts["2 selected targets hidden"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 3))
        let field = app.searchFields["Search"]
        field.click()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("preview")
        XCTAssertEqual(field.value as? String, "preview")
        app.typeKey("a", modifierFlags: [.control, .shift])
        XCTAssertEqual(field.value as? String, "preview")
        app.typeKey("7", modifierFlags: .command)
        XCTAssertTrue(hidden.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["2 files selected · 8 kB"].exists)
    }

    func testReviewKeyboardShortcuts() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--combined"]
        launchFixture(app)
        app.typeKey(.return, modifierFlags: .command)
        let all = app.links["Select All"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        for (key, title) in [("2", "By Type"), ("3", "By Location"), ("1", "By App")] {
            app.typeKey(key, modifierFlags: .command)
            XCTAssertEqual(app.radioButtons[title].value as? Int, 1)
        }
        let empty = app.staticTexts["Nothing selected"]
        app.typeKey("a", modifierFlags: .command)
        let selected = app.staticTexts["2 files selected · 8 kB"]
        XCTAssertTrue(selected.waitForExistence(timeout: 3))
        app.typeKey("a", modifierFlags: .command)
        XCTAssertTrue(selected.exists)
        capture(app, "Selected results")
        app.typeKey(.return, modifierFlags: .command)
        let review = app.staticTexts["Review Selection"]
        XCTAssertTrue(review.waitForExistence(timeout: 3))
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(review.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(review.waitForNonExistence(timeout: 3))
        app.typeKey("a", modifierFlags: [.command, .shift])
        XCTAssertTrue(empty.waitForExistence(timeout: 3))
        app.typeKey("f", modifierFlags: .command)
        app.typeText("Preview")
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Old")
        XCTAssertEqual(app.searchFields["Search"].value as? String, "Old")
        XCTAssertTrue(empty.exists)
        all.click()
        XCTAssertTrue(app.staticTexts["1 file selected · 4 kB"].waitForExistence(timeout: 3))
        app.typeKey("f", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.buttons["Summary for Preview"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["1 file selected · 4 kB"].exists)
        all.click()
        XCTAssertTrue(selected.waitForExistence(timeout: 3))
        app.links["Clear"].click()
        XCTAssertTrue(empty.exists)
    }

    func testDisclosureMovesFollowingSectionWithoutChangingSelection() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--combined"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        app.links["Select All"].click()
        let selected = app.staticTexts["2 files selected · 8 kB"]
        XCTAssertTrue(selected.waitForExistence(timeout: 3))
        let caches = app.staticTexts["Caches"].firstMatch
        let leftovers = app.staticTexts["App Leftovers"].firstMatch
        let top = caches.frame.minY
        let initial = leftovers.frame.minY

        expand(app, "Preview")
        let category = app.staticTexts["Tests"].firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: 3))
        XCTAssertGreaterThan(leftovers.frame.minY, initial)
        caches.doubleClick()
        XCTAssertTrue(category.waitForNonExistence(timeout: 3))
        XCTAssertLessThan(leftovers.frame.minY, initial)
        XCTAssertEqual(caches.frame.minY, top, accuracy: 1)
        XCTAssertTrue(selected.exists)

        caches.doubleClick()
        XCTAssertTrue(category.waitForExistence(timeout: 3))
        app.staticTexts["Preview"].firstMatch.doubleClick()
        XCTAssertTrue(category.waitForNonExistence(timeout: 3))
        XCTAssertEqual(leftovers.frame.minY, initial, accuracy: 1)
        XCTAssertEqual(caches.frame.minY, top, accuracy: 1)
        XCTAssertTrue(selected.exists)
    }

    func testNameClickDisclosesWithoutSelecting() throws {
        try checkRowDisclosure { _, label in label.click() }
    }

    func testDoubleClickDisclosesWithoutSelecting() throws {
        try checkRowDisclosure { _, label in label.doubleClick() }
    }

    func testRowWhitespaceDisclosesWithoutSelecting() throws {
        try checkRowDisclosure { window, label in
            // Use the label's height, since the disclosure frame also includes expanded children.
            let point = window.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0))
            point.withOffset(CGVector(dx: 0, dy: label.frame.midY - window.frame.minY)).click()
        }
    }

    private func checkRowDisclosure(_ activate: (XCUIElement, XCUIElement) -> Void) throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
        let labels = ["Caches", "Safari", "Website Cache", "Images"]
        let window = app.windows["review"].firstMatch
        let safari = app.staticTexts["Safari"].firstMatch
        XCTAssertTrue(safari.waitForExistence(timeout: 5))
        activate(window, app.staticTexts["Caches"].firstMatch)
        XCTAssertTrue(safari.waitForNonExistence(timeout: 3))
        for label in labels {
            let row = app.staticTexts[label].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 3), label)
            activate(window, row)
        }
        var child = app.buttons["Get Info for header-background.webp"]
        XCTAssertTrue(child.waitForExistence(timeout: 3))
        for label in labels.reversed() {
            let row = app.staticTexts[label].firstMatch
            activate(window, row)
            XCTAssertTrue(child.waitForNonExistence(timeout: 3), label)
            child = row
        }
        XCTAssertFalse(safari.exists)
        XCTAssertTrue(app.staticTexts["Nothing selected"].exists)
    }

    func testFilterPreservesSelectionAndHomeResetsReview() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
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
        searchForHeader(app)
        let hidden = app.staticTexts["1 selected target hidden"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(hidden.waitForNonExistence(timeout: 3))
        let search = app.searchFields["Search"]
        XCTAssertLessThan(search.frame.width, 60)
        if #available(macOS 26, *) {
            XCTAssertLessThan(search.frame.minX - app.buttons["Cleaning Plugins"].frame.maxX, 20)
        }
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
        searchForHeader(app)
        app.buttons["Home"].click()
        XCTAssertTrue(app.buttons["Scan My Mac"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Home"].exists)
        XCTAssertFalse(search.exists)
        app.buttons["Scan My Mac"].click()
        XCTAssertTrue(app.staticTexts["Nothing selected"].waitForExistence(timeout: 5))
        XCTAssertLessThan(search.frame.width, 60)
        XCTAssertFalse(app.buttons["Review…"].isEnabled)
    }

    func testSelectionCheckboxesAfterRegrouping() throws {
        let app = try fixture()
        app.launchArguments = ["--journal", UUID().uuidString, "--safari"]
        launchFixture(app)
        app.buttons["Scan My Mac"].click()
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
        XCTAssertTrue(app.buttons["Get Info for header-background.webp"].isHittable)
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
        app.buttons["Scan My Mac"].click()
        selectImages(app)
        app.radioButtons["By Type"].click()
        searchForHeader(app)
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
        app.buttons["Scan My Mac"].click()
        selectImages(app)
        app.radioButtons["By Type"].click()
        XCTAssertTrue(app.staticTexts["2 files selected · 104 MB"].exists)
        searchForHeader(app)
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
