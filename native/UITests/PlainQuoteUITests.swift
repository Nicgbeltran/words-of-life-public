import XCTest

/// Lane plain-quote (decision 177) on the iPad and the iPhone, on a scratch store
/// (TEST_RUNNER_WOL_QA_STORE): the selection's More has Share quote…, and its sheet (iOS's own,
/// with the words as text) has Copy, the plain copy.
final class PlainQuoteUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "bible=NASB95,select=28,reveal"
        app.launchArguments += ["-besideOpen", "NO"]
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testShareQuoteOpensASheetWithCopy() {
        app.launch()
        let more = app.descendants(matching: .any)["selection-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 60), "no selection bar")
        let share = app.buttons["selection-share"]
        for _ in 0..<3 where !share.exists {  // the simulator drops the first touch after launch
            more.tap()
            _ = share.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(share.exists, "More has no Share quote…")
        XCTAssertEqual(share.label, "Share quote…")
        shot("More")
        share.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Copy"].waitForExistence(timeout: 15), "the share sheet has no Copy")
        shot("Share quote's sheet")
    }
}
