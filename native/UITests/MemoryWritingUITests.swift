import XCTest

/// Native input and real canvas touches. No literal Scripture; expected words come from Library UI.
final class MemoryWritingUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUpWithError() throws {
        continueAfterFailure = false
        letKeyboardPromptPass()
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE and prepare Documents/Import as for MemoryPageUITests")
        }
        let store = base + "-writing-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "wait"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_MEMORY_RECOGNIZER"] = "mixed"
        app.launchArguments += ["-besideOpen", "NO", "-fontSize", "20", "-memoryInputMode", "firstLetters", "-unsavedNote:" + store, ""]
        XCUIDevice.shared.orientation = .landscapeLeft
    }
    override func tearDown() {
        app?.terminate(); XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    @discardableResult private func require(_ control: XCUIElement, timeout: TimeInterval = 8) -> XCUIElement {
        XCTAssertTrue(control.waitForExistence(timeout: timeout), control.identifier)
        return control
    }
    private func visible(_ control: XCUIElement) -> XCUIElement {
        require(control)
        let scroll = app.scrollViews.containing(.textField, identifier: "memory.add.field").firstMatch
        // The middle of this scroll view is a finger-enabled PKCanvasView in DEBUG.
        // Swiping there writes more ink and correctly invalidates the check being inspected.
        func gutterScroll(up: Bool) {
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: up ? 0.8 : 0.2))
            let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: up ? 0.2 : 0.8))
            from.press(forDuration: 0.01, thenDragTo: to)
        }
        for _ in 0..<6 where !control.isHittable { gutterScroll(up: true) }
        for _ in 0..<6 where !control.isHittable { gutterScroll(up: false) }
        XCTAssertTrue(control.isHittable, control.identifier); return control
    }
    /// The handwriting canvas scrolled wholly into the page's view, by its frame: not `isHittable`, which
    /// asks accessibility. With the Bible kept built behind Memory in the same tile (its page a sideways
    /// scroller since lane side-margins), SwiftUI's accessibility hit test stops above the Memory page
    /// while touches reach the canvas (UIKit's hit test finds it; release gate, 2026-12-02). The stroke
    /// drawn on it next, and its count, are the proof that it takes touches.
    private func inView(_ canvas: XCUIElement) -> XCUIElement {
        require(canvas)
        let scroll = app.scrollViews.containing(.textField, identifier: "memory.add.field").firstMatch
        func gutterScroll(up: Bool) {
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: up ? 0.8 : 0.2))
            let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: up ? 0.2 : 0.8))
            from.press(forDuration: 0.01, thenDragTo: to)
        }
        for _ in 0..<6 where !scroll.frame.contains(canvas.frame) { gutterScroll(up: true) }
        for _ in 0..<6 where !scroll.frame.contains(canvas.frame) { gutterScroll(up: false) }
        XCTAssertTrue(scroll.frame.contains(canvas.frame), canvas.identifier); return canvas
    }
    private func tap(_ control: XCUIElement, opens result: XCUIElement) {
        visible(control).tap()
        if !result.waitForExistence(timeout: 2), control.exists, control.isHittable { control.tap() }
        require(result)
    }
    private func start() -> (uid: String, words: [String]) {
        app.launch()
        let reader = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch
        require(reader, timeout: 120)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        if !app.buttons["memory.sidebar"].isHittable { require(app.buttons["Show Sidebar"].firstMatch).tap() }
        tap(app.buttons["memory.sidebar"], opens: app.textFields["memory.add.field"])
        let field = visible(app.textFields["memory.add.field"]); field.tap(); field.typeText("Ps 23:1")
        visible(app.buttons["memory.add.button"]).tap()
        let practise = require(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "memory.practiseAny.")).firstMatch)
        let uid = String(practise.identifier.dropFirst("memory.practiseAny.".count))
        visible(app.buttons["memory.reveal." + uid]).tap()
        let text = require(any("memory.cue." + uid)).label
        visible(app.buttons["memory.reveal." + uid]).tap()
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        XCTAssertGreaterThan(words.count, 3)
        tap(app.buttons["memory.practise"], opens: app.buttons["memory.input.fullWords"])
        return (uid, words)
    }
    private func shot(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
    }
    func testFullWordsKeyboardSlipThenChosenGrade() {
        let verse = start()
        tap(app.buttons["memory.input.fullWords"], opens: app.textViews["memory.words.field"])
        let field = visible(app.textViews["memory.words.field"])
        field.tap()
        var answer = verse.words; answer[1] = "sample-slip"
        field.typeText(answer.joined(separator: " "))
        assertTypingActionsAboveKeyboard()
        XCUIDevice.shared.orientation = .portrait
        require(field); assertTypingActionsAboveKeyboard()
        XCTAssertEqual(field.value as? String, answer.joined(separator: " "))
        shot("Full words: native actions above the software keyboard in portrait")
        let check = require(app.buttons["memory.writing.check"])
        guard check.isHittable else { XCTFail("Do not tap a keyboard key where Check should be"); return }
        check.tap()
        XCTAssertTrue(require(any("memory.writing.result")).label.contains("1 slips"))
        require(any("memory.word.1.wrong"))
        XCTAssertEqual(field.value as? String, answer.joined(separator: " "), "no stray 3 key taps, exact answer retained")
        require(app.buttons["memory.grade.hard"])
        XCUIDevice.shared.orientation = .landscapeLeft
        require(app.buttons["memory.writing.check"])
        shot("Whole words: preserved answer and slip after rotation")
        visible(app.buttons["memory.grade.hard"]).tap()
        XCTAssertTrue(require(any("memory.status." + verse.uid)).label.hasPrefix("Next "))
        require(app.buttons["memory.practiseAll"])
    }
    private func assertTypingActionsAboveKeyboard() {
        let keyboard = require(app.keyboards.firstMatch)
        let q = keyboard.keys["q"]
        let topOfKeys = q.exists ? q.frame.minY : keyboard.frame.minY
        for identifier in ["memory.writing.check", "memory.writing.show", "memory.writing.again"] {
            let control = require(app.buttons[identifier])
            XCTAssertTrue(control.isHittable, identifier)
            XCTAssertGreaterThanOrEqual(control.frame.height, 40, "native keyboard accessory target")
            XCTAssertLessThanOrEqual(control.frame.maxY, topOfKeys + 2, "\(identifier) above typing keys")
        }
    }
    func testInkCheckUnclearCorrectionAndStableCanvasAcrossModesAndRotation() {
        let verse = start()
        tap(app.buttons["memory.input.handwriting"], opens: any("memory.ink.canvas"))
        let canvas = inView(any("memory.ink.canvas"))
        let from = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.2))
        let to = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.3))
        from.press(forDuration: 0.1, thenDragTo: to)
        if require(any("memory.ink.strokes")).label.hasPrefix("0 ") { from.press(forDuration: 0.1, thenDragTo: to) }
        XCTAssertFalse(require(any("memory.ink.strokes")).label.hasPrefix("0 "))
        let strokes = any("memory.ink.strokes").label
        visible(app.buttons["memory.writing.check"]).tap()
        require(any("memory.word.0.matched")); require(any("memory.word.1.wrong")); require(any("memory.word.2.unclear"))
        XCTAssertTrue(require(any("memory.writing.suggestion")).label.contains("unclear"))
        XCTAssertTrue(require(app.buttons["memory.writing.check"]).isEnabled, "a checked page can be checked again")
        XCUIDevice.shared.orientation = .portrait
        require(app.buttons["memory.writing.check"]); require(any("memory.ink.canvas"))
        require(any("memory.word.2.unclear"))
        tap(app.buttons["memory.input.fullWords"], opens: app.textViews["memory.words.field"])
        tap(app.buttons["memory.input.firstLetters"], opens: app.textFields["memory.practice.field"])
        tap(app.buttons["memory.input.handwriting"], opens: any("memory.ink.canvas"))
        require(any("memory.word.0.matched")); require(any("memory.word.1.wrong")); require(any("memory.word.2.unclear"))
        XCTAssertEqual(require(any("memory.ink.strokes")).label, strokes)
        XCTAssertTrue(require(app.buttons["memory.writing.check"]).isEnabled)
        tap(app.buttons["memory.fix.2"], opens: app.textFields["memory.correction.field"])
        // Cleared with the keyboard's delete key, not ⌘A: a hardware key in a text field makes a simulator that has
        // never seen one ask "French (Canada) Keyboard Detected" (this Mac's Canadian layout), and that system prompt
        // swallowed the typing and the Use reading tap on every new or erased gate simulator (train 4, 2026-12-07).
        let correction = require(app.textFields["memory.correction.field"])
        correction.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        let reading = (correction.value as? String) ?? ""
        correction.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: reading.count) + verse.words[2])
        XCTAssertEqual(correction.value as? String, verse.words[2])
        app.buttons["memory.correction.save"].tap()
        require(any("memory.word.2.matched"))
        XCTAssertTrue(require(any("memory.writing.suggestion")).label.contains("Hard"))
        XCTAssertEqual(require(any("memory.ink.strokes")).label, strokes)
        XCUIDevice.shared.orientation = .portrait
        require(app.buttons["memory.writing.check"]); require(any("memory.ink.canvas"))
        tap(app.buttons["memory.input.fullWords"], opens: app.textViews["memory.words.field"])
        tap(app.buttons["memory.input.handwriting"], opens: any("memory.ink.canvas"))
        XCTAssertEqual(require(any("memory.ink.strokes")).label, strokes)
        require(any("memory.word.2.matched"))
        XCTAssertTrue(require(any("memory.writing.suggestion")).label.contains("Hard"))
        visible(app.buttons["memory.writing.check"]).tap()
        require(any("memory.word.2.matched"))
        XCTAssertTrue(require(any("memory.writing.suggestion")).label.contains("Hard"))
        visible(app.buttons["memory.writing.show"]).tap()
        require(any("memory.writing.answer")); require(app.buttons["memory.grade.again"])
        shot("Ink retained, first attempt grading, portrait")
        visible(app.buttons["memory.grade.again"]).tap()
        require(app.buttons["memory.practiseAll"])
    }
    private func initials(_ words: [String]) -> String {
        String(words.compactMap { word in word.first { $0.isLetter || $0.isNumber }.map { Character($0.lowercased()) } })
    }
    func testFirstLettersRevealSurvivesWholeWordsAndReturn() {
        let verse = start()
        visible(app.buttons["memory.practice.show"]).tap()
        require(any("memory.practice.result"))
        tap(app.buttons["memory.input.fullWords"], opens: app.textViews["memory.words.field"])
        let field = visible(app.textViews["memory.words.field"]); field.tap(); field.typeText(verse.words.joined(separator: " "))
        require(app.buttons["memory.writing.check"]).tap()
        XCTAssertTrue(require(any("memory.writing.suggestion")).label.contains("Again"))
        tap(app.buttons["memory.input.firstLetters"], opens: any("memory.practice.result"))
        XCTAssertTrue(require(any("memory.first.suggestion")).label.contains("Again"))
        tap(app.buttons["memory.input.fullWords"], opens: app.textViews["memory.words.field"])
        XCTAssertTrue(require(any("memory.writing.suggestion")).label.contains("Again"))
        require(app.buttons["memory.writing.check"])
    }
    func testFailedRecallHistorySurvivesCrossingFirstLettersInBothDirections() {
        let verse = start()
        let letters = initials(verse.words)
        let field = visible(app.textFields["memory.practice.field"]); field.tap()
        field.typeText((letters.first == "x" ? "z" : "x") + String(letters.dropFirst()))
        require(any("memory.practice.result"))
        XCTAssertTrue(require(any("memory.first.suggestion")).label.contains("Hard"))
        tap(app.buttons["memory.input.fullWords"], opens: app.textViews["memory.words.field"])
        let full = visible(app.textViews["memory.words.field"]); full.tap(); full.typeText(verse.words.joined(separator: " "))
        require(app.buttons["memory.writing.check"]).tap()
        XCTAssertTrue(require(any("memory.writing.suggestion")).label.contains("Hard"))
        tap(app.buttons["memory.input.firstLetters"], opens: any("memory.practice.result"))
        XCTAssertTrue(require(any("memory.practice.result")).label.contains("1 word missed"))
        visible(app.buttons["memory.practice.again"]).tap()
        let again = visible(app.textFields["memory.practice.field"]); again.tap(); again.typeText(letters)
        XCTAssertTrue(require(any("memory.first.suggestion")).label.contains("Hard"))
        tap(app.buttons["memory.input.handwriting"], opens: any("memory.ink.canvas"))
        tap(app.buttons["memory.input.fullWords"], opens: app.textViews["memory.words.field"])
        XCTAssertTrue(require(any("memory.writing.suggestion")).label.contains("Hard"))
    }
}
