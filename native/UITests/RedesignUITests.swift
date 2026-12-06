import XCTest

/// Decision 80's actual iPad screens, on scratch data, at both appearances and orientations.
/// The attachments are the board-comparison evidence; semantic assertions cover the new seams.
final class RedesignUITests: XCTestCase {
    /// Each scene picks its orientation; portrait again after each test (one that failed in
    /// landscape too) and once the class is done, as the next classes expect (Orientation.swift).
    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func scene(_ name: String, steps: String, landscape: Bool, dark: Bool, drawingSteps: String = "", check: (XCUIApplication) -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        guard let source = env["WOL_QA_STORE"] else { throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE") }
        // A drawing in progress belongs to its study and reopens at launch. Each board screen
        // needs its own pristine study, including the two appearances of the same screen.
        let store = source + "-" + name
        let files = FileManager.default
        try? files.removeItem(atPath: store)
        try files.copyItem(atPath: source, toPath: store)
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_REFERENCE_DIR"] = env["WOL_REFERENCE_DIR"]
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = steps
        app.launchEnvironment["WOL_APPEARANCE"] = dark ? "dark" : "white"
        app.launchEnvironment["WOL_GLOSSES"] = "1"
        app.launchEnvironment["WOL_DRAWING_OPEN"] = drawingSteps
        app.launchArguments += ["-besideOpen", "NO", "-fontSize", "20", "-unsavedNote:" + store, ""]
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        check(app)
        sleep(2)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
        app.terminate()
    }

    func testReaderLandscapeLightAndDark() throws {
        for dark in [false, true] {
            try scene("reader-landscape-\(dark ? "dark" : "light")", steps: "select=28,reveal,commentary=barnes", landscape: true, dark: dark) { app in
                XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 20))
                XCTAssertFalse(app.buttons["saveAndClose"].exists, "a recovered drawing covered the reader")
                XCTAssertTrue(app.staticTexts["Romans 8:28"].exists)
                XCTAssertTrue(app.buttons["selection-crossrefs"].exists || app.buttons["selection-more"].exists)
            }
        }
    }

    func testReaderPortraitLightAndDark() throws {
        for dark in [false, true] {
            try scene("reader-portrait-\(dark ? "dark" : "light")", steps: "select=28,reveal,commentary=barnes", landscape: false, dark: dark) { app in
                XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 20))
                XCTAssertFalse(app.buttons["saveAndClose"].exists, "a recovered drawing covered the reader")
                XCTAssertTrue(app.staticTexts["Romans 8:28"].exists)
            }
        }
    }

    func testTodayLightAndDark() throws {
        for dark in [false, true] {
            try scene("today-\(dark ? "dark" : "light")", steps: "laneg-sermon,laneg-prayers,laneg-today", landscape: true, dark: dark) { app in
                XCTAssertTrue(app.buttons["Back to Romans 8"].waitForExistence(timeout: 20))
                XCTAssertFalse(app.buttons["saveAndClose"].exists, "a recovered drawing covered Today")
                XCTAssertTrue(app.staticTexts["Read today"].exists)
                XCTAssertTrue(app.staticTexts["Practise and think"].exists)
                let header = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                header.name = "today-header-\(dark ? "dark" : "light")"
                header.lifetime = .keepAlways; self.add(header)
                let practice = app.staticTexts["Practise and think"]
                let column = app.scrollViews.allElementsBoundByIndex.first { $0.frame.minX < app.frame.midX && $0.frame.height > 300 }
                for _ in 0..<8 where !practice.isHittable { column?.swipeUp() }
                XCTAssertTrue(practice.isHittable, "the practice cards can't be reached")
            }
        }
    }

    func testWordPopupLightAndDark() throws {
        for dark in [false, true] {
            try scene("word-\(dark ? "dark" : "light")", steps: "select=29,reveal,word=G4267", landscape: true, dark: dark) { app in
                XCTAssertTrue(app.staticTexts["wordStudy.title"].waitForExistence(timeout: 20))
                XCTAssertTrue(app.otherElements["wordStudyPopup"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.descendants(matching: .any)["wordStudy.verse"].firstMatch.label.hasPrefix("Romans 8:29"))
            }
        }
    }

    func testSermonNotebookLightAndDark() throws {
        for dark in [false, true] {
            try scene("sermon-\(dark ? "dark" : "light")", steps: "laneg-sermon,laneg-prayers,laneg-page,laneg-box", landscape: true, dark: dark) { app in
                XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 20))
                XCTAssertTrue(app.buttons["doneMenu"].exists, "End sermon is in Done's menu")
                XCTAssertTrue(app.buttons["sermonTab questions"].exists)
                XCTAssertTrue(app.buttons["sermonTab prayer"].exists)
            }
        }
    }

    func testEveryNoteListsQuestionsAndPrayers() throws {
        try scene("note-questions-prayers", steps: "laneg-sermon,laneg-prayers,laneg-page", landscape: true, dark: false) { app in
            XCTAssertTrue(app.buttons["Close note"].waitForExistence(timeout: 20))
            let prayers = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Prayers in this note'")).firstMatch
            let column = app.scrollViews.allElementsBoundByIndex.first { $0.frame.minX > app.frame.midX && $0.frame.height > 300 }
            for _ in 0..<8 where !prayers.isHittable { column?.swipeUp() }
            XCTAssertTrue(prayers.exists && prayers.isHittable, "the note's prayer list can't be reached")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Questions in this note'")).firstMatch.exists)
        }
    }
    func testLassoPrayerReadsTheHandwriting() throws {
        try scene("lasso-prayer", steps: "laneg-sermon,laneg-page,laneg-box", landscape: true, dark: false,
                  drawingSteps: "write,flag-prayer") { app in
            let prayer = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Held by God' AND label CONTAINS[c] 'prayer'")).firstMatch
            XCTAssertTrue(prayer.waitForExistence(timeout: 30), "the lasso's prayer did not receive the words read from its ink")
        }
    }

}
