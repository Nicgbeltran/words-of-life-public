import XCTest

/// Run in Release on a fresh simulator prepared by tools/seed-drawing-launch.py.
/// Its 1 MB stack matches the physical iPad (project.yml); the simulator's default
/// stack and Debug's type erasure both hid the launch crash in modeOptions.
final class DrawingLaunchUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testRestoredLassoOpensAndEveryToolSurvivesRotationAndRelaunch() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Synthetic recovery test: simulator only")
        #else
        guard ReleaseGate.isOn("WOL_LAUNCH_REGRESSION") else {
            throw ReleaseGate.skip("Prepare a fresh simulator with seed-drawing-launch.py; run in Release with TEST_RUNNER_WOL_LAUNCH_REGRESSION=1")
        }
        try ReleaseGate.requireIPadStack()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launch()
        let close = app.buttons["saveAndClose"]
        XCTAssertTrue(close.waitForExistence(timeout: 30), "Recovered drawing must open")
        XCTAssertTrue(app.buttons["includedInSelection"].exists, "Saved lasso must be restored")
        // The typed words, folded each time the box opens (lane S2), their first line on the chip.
        XCTAssertEqual(app.buttons["typedWords"].label, "Typed words: Launch regression fixture")

        let tools = [
            "Pen (an even line)",
            "Brush pen (from a hairline to bold as you press)", "Pencil (graphite that shades)",
            "Highlighter", "Eraser", "Text (tap the page for a text box)",
            "Shapes (draw one and it's made clean, or drag one out)",
            "Tape (hide words to learn them; tap tape to see under it)",
            "Laser pointer (shows, never saves)", "Lasso (select to move, resize, turn or recolour)"
        ]
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            for tool in tools {
                let button = app.buttons[tool]
                XCTAssertTrue(button.waitForExistence(timeout: 8), tool)
                button.tap()
                // A simulator can drop the first touch after launch or rotation.
                if !button.isSelected { button.tap() }
                XCTAssertTrue(button.isSelected, "The \(tool) controls must actually be selected")
                XCTAssertTrue(close.waitForExistence(timeout: 8), "App must answer after choosing \(tool)")
            }
        }
        app.terminate()
        app.launch()
        XCTAssertTrue(close.waitForExistence(timeout: 30), "A second launch must recover the same drawing")
        XCTAssertTrue(app.buttons["includedInSelection"].exists)
        // The typed words, folded each time the box opens (lane S2), their first line on the chip.
        XCTAssertEqual(app.buttons["typedWords"].label, "Typed words: Launch regression fixture")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Recovered drawing after release relaunch"
        shot.lifetime = .keepAlways
        add(shot)
        #endif
    }
}
