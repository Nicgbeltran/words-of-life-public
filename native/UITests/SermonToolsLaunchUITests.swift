import XCTest

/// The Sermon button in a Release build with the iPad's 1 MB main stack (docs/ipad-reliability.md).
/// 0.71.0's simple sermon toolbar ran the stack out resolving its rows' generic type when Sermon
/// opened the box (2026-10-14); a Debug build or the simulator's usual stack never shows it.
final class SermonToolsLaunchUITests: XCTestCase {
    override func tearDown() { XCUIDevice.shared.turnToPortrait(); super.tearDown() }

    private func answers(_ app: XCUIApplication, _ element: XCUIElement, _ step: String,
                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(step): no answer", file: file, line: line)
        XCTAssertEqual(app.state, .runningForeground, step, file: file, line: line)
    }

    func testTheSermonToolsOpenInBothOrientations() throws {
        guard ReleaseGate.isOn("WOL_SERMON_TOOLS_REGRESSION") else { throw ReleaseGate.skip("Set TEST_RUNNER_WOL_SERMON_TOOLS_REGRESSION=1") }
        try ReleaseGate.requireIPadStack()
        continueAfterFailure = false
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let app = XCUIApplication()
            app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
            app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
            // The simple sermon tools each launch, whatever All tools chose in the run before.
            app.launchArguments = ["-besideOpen", "NO", "-drawingSermonTools", "simple"]
            app.launch(); defer { app.terminate() }
            SermonBoxJourney.open(app)
            let pens = app.descendants(matching: .any)["toolsPaletteRow"]
            if !pens.exists { app.buttons["toolsPalette"].tap() }
            answers(app, pens, "the sermon's tools")
            for name in ["Highlighter", "Eraser", "Pen"] {
                let tool = app.buttons["sermonTool \(name)"]
                answers(app, tool, "the \(name)"); tool.tap()
                answers(app, tool, "the \(name) chosen")
                XCTAssertTrue(app.textFields["sermonGoTo"].isHittable)
            }
            // Turned with the box open: the other layout is made then.
            XCUIDevice.shared.orientation = orientation == .portrait ? .landscapeLeft : .portrait
            answers(app, app.buttons["toolsPalette"], "turned with the sermon's tools open")
            app.buttons["sermonAllTools"].tap()
            answers(app, app.buttons["Lasso (select to move, resize, turn or recolour)"], "all the tools")
            SermonBoxJourney.simpleTools(app)
            let done = app.buttons["saveAndClose"]
            done.tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 10))
        }
    }
}
