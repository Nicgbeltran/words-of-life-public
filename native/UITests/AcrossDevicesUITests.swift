import XCTest

/// Moving between devices on the iPad, by touch (lane E): unfinished work "from the Mac" is offered
/// in a banner, Continue opens it with the drawing box beside the chapter, and the drawing box's ⋯
/// menu chooses a pen set. Run with TEST_RUNNER_WOL_QA_STORE set to a scratch store folder with
/// Scripture imported (nothing syncs: a scratch store never does).
final class AcrossDevicesUITests: XCTestCase {
    /// Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.turnToPortrait()
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    func testContinueWorkFromTheMacAndChooseAPenSet() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? FileManager.default.removeItem(atPath: store + "/" + name)
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "pensets,select=15,away-work"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_PRETEND_SYNC"] = "1"
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()

        // The banner over the reader.
        let continueButton = app.buttons["Continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Continue the note you started on'")).firstMatch.exists)
        shot("offered")

        // Continue: the note's words in the editor, its page in the drawing box beside the chapter.
        continueButton.tap()
        // The simulator drops the first touch after launch (the banner stayed, 2026-10-07): again,
        // only while the banner still offers it.
        if !app.buttons["saveAndClose"].waitForExistence(timeout: 5), continueButton.exists { continueButton.tap() }
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 15))
        sleep(2)
        shot("continued")

        // The ⋯ menu's Pen Sets, then a set chosen.
        let more = app.buttons["drawingMore"]  // the toolbar's ⋯ (its label no longer starts "Paper:", lane ni-ink)
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let pens = app.buttons["Pen Sets"]
        if !pens.waitForExistence(timeout: 3) { more.tap() }  // the simulator can drop the first touch
        XCTAssertTrue(pens.waitForExistence(timeout: 5))
        pens.tap()
        let sermon = app.buttons["Sermon pens"]
        XCTAssertTrue(sermon.waitForExistence(timeout: 5))
        shot("pen sets")
        sermon.tap()
        sleep(1)
        shot("sermon pens chosen")
    }
}
