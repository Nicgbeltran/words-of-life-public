import XCTest

/// Old sermons and the resume card bring the sermon's box forward in its tab, with its typed page a tap away.
final class SermonWayBackUITests: XCTestCase {
    private var usedWindowing = false
    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        if usedWindowing { _ = SermonScrollWindow.multitasking("fullScreenApps") }
        super.tearDown()
    }
    func testOldSermonsPageAndContinueOpenTheBox() throws {
        if UIDevice.current.userInterfaceIdiom == .pad {
            usedWindowing = true
            _ = SermonScrollWindow.multitasking("windowedApps")
        }
        let (app, _, _) = try SermonBoxJourney.launch(demo: "sermon-demo,h-resume")
        defer { app.terminate() }
        if usedWindowing {
            SermonScrollWindow.resize(app, to: CGSize(width: 560, height: 900))
            XCTAssertLessThan(app.windows.firstMatch.frame.width, 700, "The real iPad window never narrowed")
        }
        let resume = app.buttons["resume-continue"]
        XCTAssertTrue(resume.waitForExistence(timeout: 60)); resume.tap()
        let done = app.buttons["saveAndClose"]
        XCTAssertTrue(done.waitForExistence(timeout: 15), "Continue opens the sermon's box")
        // Done stays in the sermon; its page is on the reader's bar's title, with Back to writing first.
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15))
        let title = app.buttons["sermonReaderBarTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 15)); title.tap()
        let back = app.buttons["sermonPageBackToWriting"]
        XCTAssertTrue(back.waitForExistence(timeout: 15)); back.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 15), "Back to writing opens the box")
        XCTAssertTrue(app.textFields["sermonGoTo"].waitForExistence(timeout: 10))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(done.waitForExistence(timeout: 10))
    }
}
