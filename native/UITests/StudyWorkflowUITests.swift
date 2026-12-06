import XCTest
import UIKit

/// Synthetic populated workflow; run in Debug on an isolated iPad simulator.
/// Give TEST_RUNNER_WOL_QA_STORE a scratch folder. The opt-in seed checks scratch/local-only
/// flags, imports only made-up source words, and creates a full-length 4,000-character prompt.
final class StudyWorkflowUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func exercise(width: Int, height: Int, orientation: UIDeviceOrientation) throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Isolated simulator only")
        #else
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a fresh scratch folder")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_WORKFLOW_LONG_INSTRUCTION"] = "1"
        app.launchEnvironment["WOL_WORKFLOW_FIXTURE_ID"] = "workflow-layout-" + UUID().uuidString.lowercased()
        app.launchEnvironment["WOL_WINDOW"] = "\(width)x\(height)"
        app.launchArguments = ["-besideOpen", "NO", "-noteEditorMarkup", "NO", "-fontSize", "16"]
        XCUIDevice.shared.orientation = orientation
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        // In a compact layout Notes may initially be offscreen. The ordinary Notes command
        // presents the panel, where the opt-in seed runs and opens the synthetic answer.
        let editor = app.textViews["note-text"]
        if !editor.waitForExistence(timeout: 5) {
            app.typeKey("n", modifierFlags: [.command, .alternate])
        }
        let editorAppeared = editor.waitForExistence(timeout: 8)
        if !editorAppeared {
            // A note header does not prove its scrolling native editor is exposed. Keep
            // both the actual page and its AX tree for a missing-editor regression.
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Missing workflow editor hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "Missing workflow editor page"; screenshot.lifetime = .keepAlways; add(screenshot)
        }
        XCTAssertTrue(editorAppeared, "Query the actual editor to detect a layout hang")
        XCTAssertTrue(editor.isHittable, "The compact step must leave the answer visible before opening its controls")
        if height < 600 {
            let expand = app.buttons["workflow.expand"]
            XCTAssertTrue(expand.waitForExistence(timeout: 8), "Short windows must start with a one-line step heading")
            assertFingerTarget(expand)
            XCTAssertFalse(app.scrollViews["workflow.instruction"].exists)
        }
        openStepsIfNeeded(app)
        let panel = app.scrollViews["workflow.panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 8))
        for name in ["workflow.type", "workflow.handwrite", "workflow.skip", "workflow.next", "workflow.later"] {
            let control = app.buttons[name]
            XCTAssertTrue(control.waitForExistence(timeout: 8), "Missing \(name)")
            makeReachable(control, in: panel)
            XCTAssertTrue(control.isHittable, "Long instructions must leave \(name) reachable by scrolling the bounded panel")
            assertFingerTarget(control)
        }
        let instruction = app.scrollViews["workflow.instruction"]
        XCTAssertTrue(instruction.exists)
        XCTAssertLessThanOrEqual(instruction.frame.height, 130)
        if height < 600 {
            app.buttons["workflow.collapse"].tap()
            XCTAssertTrue(app.buttons["workflow.expand"].waitForExistence(timeout: 8))
        }
        XCTAssertTrue(editor.waitForExistence(timeout: 8), "Query the actual editor to detect a layout hang")
        XCTAssertTrue(editor.isHittable, "The instruction panel must leave visible room for the editor")
        XCTAssertTrue((editor.value as? String ?? "").contains("Synthetic saved answer"))
        let initial = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        initial.name = "Long instruction and editor at \(width)x\(height)"; initial.lifetime = .keepAlways; add(initial)
        openStepsIfNeeded(app)
        makeReachable(app.buttons["workflow.type"], in: panel)
        app.buttons["workflow.type"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertTrue(editor.isHittable)
        hideKeyboardIfShown(app)
        openStepsIfNeeded(app)
        makeReachable(app.buttons["workflow.next"], in: panel)
        app.buttons["workflow.next"].tap()
        XCTAssertTrue(app.buttons["workflow.type"].waitForExistence(timeout: 8))
        makeReachable(app.buttons["workflow.type"], in: panel)
        app.buttons["workflow.type"].tap()
        XCTAssertTrue(app.textViews["note-text"].waitForExistence(timeout: 8), "Next step must still allow writing")
        XCTAssertTrue(app.textViews["note-text"].isHittable, "The next answer must keep the short-window heading compact")
        hideKeyboardIfShown(app)
        openStepsIfNeeded(app)
        makeReachable(app.buttons["workflow.later"], in: panel)
        app.buttons["workflow.later"].tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 8), "Continue later must dismiss the panel")
        // Start a study and Saved studies are in Study tools: the reader head's button on a regular iPad
        // (lane w1-studies), the column's own where it stands alone; one "studyTools" is on screen either way.
        let tools = app.buttons["studyTools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 8))
        XCTAssertTrue(tools.isHittable)
        assertFingerTarget(tools)
        tools.tap()
        for name in ["workflow.start", "workflow.saved"] {
            let control = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ OR label == %@", name,
                                                                                name == "workflow.start" ? "Start a study" : "Saved studies…")).firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 8), "\(name) missing from Study tools")
            XCTAssertTrue(control.isHittable)
        }
        // Put away with a tap outside it, at the window's left edge (Escape leaves an iPad menu open).
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["workflow.saved"].waitForNonExistence(timeout: 5), "Study tools stayed open")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Workflow responds at \(width)x\(height)"; shot.lifetime = .keepAlways; add(shot)
        app.terminate()
        #endif
    }

    private func openStepsIfNeeded(_ app: XCUIApplication) {
        let expand = app.buttons["workflow.expand"]
        if expand.exists {
            XCTAssertTrue(expand.isHittable)
            assertFingerTarget(expand)
            expand.tap()
        }
        XCTAssertTrue(app.scrollViews["workflow.panel"].waitForExistence(timeout: 8))
    }

    private func hideKeyboardIfShown(_ app: XCUIApplication) {
        let hide = app.buttons["workflow.hideKeyboard"]
        if hide.exists {
            XCTAssertTrue(hide.isHittable)
            hide.tap()
            let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
            XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 8), .completed)
        }
    }

    private func makeReachable(_ element: XCUIElement, in panel: XCUIElement) {
        for _ in 0..<8 {
            if element.isHittable { return }
            let below = element.frame.midY >= panel.frame.midY
            // Scroll the panel's padding, outside the nested instruction scroll view.
            let start = panel.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: below ? 0.9 : 0.1))
            let end = panel.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: below ? 0.1 : 0.9))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
    }

    private func assertFingerTarget(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(element.frame.height, 44, "\(element.identifier) must have a 44-point finger target", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.width, 44, "\(element.identifier) must have a 44-point finger target", file: file, line: line)
    }

    func testLongInstructionsKeepControlsAndEditorReachableInNarrowPortrait() throws {
        try exercise(width: 500, height: 900, orientation: .portrait)
    }

    func testLongInstructionsKeepControlsAndEditorReachableInLandscapeWindow() throws {
        try exercise(width: 1000, height: 560, orientation: .landscapeLeft)
    }

    func testSoftwareKeyboardLeavesAnswerAndSaveVisibleInLandscape() throws {
        try exerciseSoftwareKeyboard(showMarkup: false)
    }

    func testMarkupEditorContinuesAfterSavedAnswerWithSoftwareKeyboard() throws {
        try exerciseSoftwareKeyboard(showMarkup: true)
    }

    private func exerciseSoftwareKeyboard(showMarkup: Bool) throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Isolated simulator only")
        #else
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a fresh scratch folder")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_WORKFLOW_LONG_INSTRUCTION"] = "1"
        app.launchEnvironment["WOL_WORKFLOW_FIXTURE_ID"] = "workflow-keyboard-" + UUID().uuidString.lowercased()
        // Use the actual landscape window so the system keyboard safe area is exercised,
        // rather than DebugScene.Window's fixed-size screenshot emulation.
        app.launchEnvironment["WOL_WINDOW"] = ""
        app.launchArguments = ["-besideOpen", "NO", "-noteEditorMarkup", showMarkup ? "YES" : "NO", "-fontSize", "16"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        defer { app.terminate() }
        if !app.buttons["workflow.type"].waitForExistence(timeout: 5) {
            app.typeKey("n", modifierFlags: [.command, .alternate])
        }
        let editor = app.textViews["note-text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let existingAnswer = editor.value as? String ?? ""
        XCTAssertTrue(existingAnswer.contains("Synthetic saved answer"))
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.85)).tap()  // a tap in the empty space below the answer, as a finger continuing it would; a tap on the first line puts the caret there
        let keyboard = app.keyboards.firstMatch
        if !keyboard.waitForExistence(timeout: 3) { editor.tap() }
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8),
                      "This regression requires the software keyboard: turn off Simulator > I/O > Keyboard > Connect Hardware Keyboard")
        let save = app.buttons["workflow.saveAnswer"]
        XCTAssertTrue(save.waitForExistence(timeout: 8), "The compact workflow heading must keep Save above the keyboard")
        XCTAssertFalse(app.scrollViews["workflow.instruction"].exists, "Collapse the instruction while typing")

        let lines = ["First synthetic line.", "Second synthetic line.", "Third synthetic line.", "Fourth synthetic line."]
        let words = "\n" + lines.joined(separator: "\n")
        editor.typeText(words)
        assertContinuedAnswer(editor, existing: existingAnswer, lines: lines)
        XCTAssertTrue(editor.isHittable)
        let window = app.windows.firstMatch.frame
        let aboveKeyboard = CGRect(x: window.minX, y: window.minY, width: window.width,
                                   height: max(0, keyboard.frame.minY - window.minY))
        // Both editors use preferred .body (the reader's -fontSize 16 does not set it).
        // Three full Body lines + the live editor's 4-point top and bottom insets:
        // at the default 17-point Body font, ceil(3 * ~20.3) + 8 = 69 points.
        let threeAnswerLines = ceil(3 * UIFont.preferredFont(forTextStyle: .body).lineHeight) + 8
        XCTAssertGreaterThanOrEqual(editor.frame.intersection(aboveKeyboard).height, threeAnswerLines,
                                    "The answer needs several visible lines above the software keyboard")
        XCTAssertTrue(save.isEnabled)
        XCTAssertTrue(save.isHittable)
        assertFingerTarget(save)
        XCTAssertLessThanOrEqual(save.frame.maxY, keyboard.frame.minY, "Save note must stay above the keyboard")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Workflow answer and Save with software keyboard, markup \(showMarkup)"; shot.lifetime = .keepAlways; add(shot)
        save.tap()
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 8), .completed, "Save must finish without leaving the workflow editor")
        XCTAssertTrue(keyboard.exists)
        XCTAssertTrue(editor.waitForExistence(timeout: 8), "Query the editor after saving to detect a hang")
        let hide = app.buttons["workflow.hideKeyboard"]
        XCTAssertTrue(hide.isHittable)
        assertFingerTarget(hide)
        hide.tap()
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 8), .completed)
        let panel = app.scrollViews["workflow.panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 8), "Instructions and controls must return after hiding the keyboard")
        makeReachable(app.buttons["workflow.type"], in: panel)
        app.buttons["workflow.type"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        assertContinuedAnswer(editor, existing: existingAnswer, lines: lines)
        // Type must focus the reopened answer at its end too, including when the native
        // editor was reused for the same note. No tap or leading-newline assertion here.
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "Type on an existing answer must focus its writing surface")
        // Repeat all four lines immediately after Type: a late caret placement used
        // to split "Second" and leave its "e" after the final line.
        editor.typeText(words)
        let continuedLines = lines + lines
        assertContinuedAnswer(editor, existing: existingAnswer, lines: continuedLines)
        XCTAssertTrue(save.isHittable)
        XCTAssertLessThanOrEqual(save.frame.maxY, keyboard.frame.minY)
        save.tap()
        let savedAgain = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [savedAgain], timeout: 8), .completed)
        hideKeyboardIfShown(app)
        makeReachable(app.buttons["workflow.type"], in: panel)
        app.buttons["workflow.type"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        assertContinuedAnswer(editor, existing: existingAnswer, lines: continuedLines)
        #endif
    }

    private func assertContinuedAnswer(_ editor: XCUIElement, existing: String, lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        // Saving trims outer whitespace. Compare the whole ordered answer, not a substring
        // starting with a newline that could accidentally have been inserted at the front.
        let actual = (editor.value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        let original = existing.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        XCTAssertEqual(actual, original + lines, "Every new line must follow the existing answer, in order", file: file, line: line)
    }
}
