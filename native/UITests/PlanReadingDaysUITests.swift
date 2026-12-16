import XCTest

/// Lane Plan reading days (docs/lanes/plan-reading-days.md): on Today's reading card, a plan's ⋯
/// skips today (Not a reading day, Skipped days with Undo), and Reading days… shows how each way of
/// fitting the weekdays comes out before saving. A fresh copy of the QA store, never a real study.
final class PlanReadingDaysUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        letKeyboardPromptPass()
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func launch(_ name: String) throws -> (XCUIApplication, String) {
        let env = ProcessInfo.processInfo.environment
        guard let source = env["WOL_QA_STORE"] else { throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE") }
        let store = source + "-plan-days-" + name
        try? FileManager.default.removeItem(atPath: store)
        try FileManager.default.copyItem(atPath: source, toPath: store)
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "booksplan=Romans,10,today"
        app.launchArguments += ["-besideOpen", "NO", "-unsavedNote:" + store, ""]
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        return (app, store)
    }

    private func shot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    private func options(_ app: XCUIApplication) -> XCUIElement {
        let menu = app.buttons["plan-options"]
        var swipes = 0
        while !(menu.exists && menu.isHittable) && swipes < 8 { app.swipeUp(); swipes += 1 }
        return menu
    }

    func testSkippingTodayMakesItADayOffWithUndo() throws {
        let (app, store) = try launch("skip")
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        let menu = options(app)
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "A plan's ⋯ must be on Today's reading card")
        menu.tap()
        let skip = app.buttons["Skip a day…"]
        if !skip.waitForExistence(timeout: 3) { menu.tap() }
        XCTAssertTrue(skip.waitForExistence(timeout: 8))
        skip.tap()
        let confirm = app.buttons["skip-day-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8), "Skip a day… opens on today")
        confirm.tap()
        let dayOff = app.staticTexts["plan-day-off"]
        XCTAssertTrue(dayOff.waitForExistence(timeout: 8), "today skipped: Not a reading day")
        XCTAssertTrue(dayOff.label.hasPrefix("Not a reading day"), dayOff.label)
        let skipped = app.descendants(matching: .any)["plan-skipped-days"]
        XCTAssertTrue(skipped.waitForExistence(timeout: 5), "Skipped days (1)")
        shot("plan-day-off", app)
        skipped.tap()
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(dayOff.waitForNonExistence(timeout: 8), "Undo: a reading day again")
    }

    func testReadingDaysShowsBothWaysBeforeSaving() throws {
        let (app, store) = try launch("days")
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        let menu = options(app)
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.tap()
        let days = app.buttons["Reading days…"]
        if !days.waitForExistence(timeout: 3) { menu.tap() }
        XCTAssertTrue(days.waitForExistence(timeout: 8))
        days.tap()
        // Saturday and Sunday off.
        for day in ["sat", "sun"] {
            let toggle = app.buttons["reading-day-\(day)"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 8))
            toggle.tap()
        }
        let keepEnd = app.buttons["reading-days-keep-end"], keepPace = app.buttons["reading-days-keep-pace"]
        XCTAssertTrue(keepEnd.waitForExistence(timeout: 5))
        XCTAssertTrue(keepPace.exists)
        XCTAssertTrue(keepEnd.label.contains("a reading day"), keepEnd.label)
        shot("reading-days-sheet", app)
        keepEnd.tap()
        XCTAssertTrue(keepEnd.waitForNonExistence(timeout: 8))
        let progress = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'reading days left'")).firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 8), "the progress line counts reading days now")
    }
}
