import XCTest

/// Fresh study per run; NASB95 comes only from this simulator copy's Documents/Import.
/// Run with TEST_RUNNER_WOL_QA_STORE and -parallel-testing-enabled NO, as LogosFeaturesUITests.
final class MemoryPageUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder")
        }
        let store = base + "-memory-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "wait"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        // Reproduce a preceding test leaving another mode selected; arguments do not save preferences.
        app.launchArguments += ["-besideOpen", "NO", "-fontSize", "20", "-memoryInputMode", "handwriting", "-unsavedNote:" + store, ""]
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { alert in alert.label.contains("Keyboard Detected") }
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDown() {
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func button(prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
    }

    @discardableResult
    private func require(_ element: XCUIElement, _ name: String, timeout: TimeInterval = 8) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            shot("Missing: " + name)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail(name)
        }
        return element
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func pageScroll() -> XCUIElement {
        app.scrollViews.containing(.textField, identifier: "memory.add.field").firstMatch
    }

    private func visible(_ element: XCUIElement) -> XCUIElement {
        require(element, "Memory control exists")
        for _ in 0..<5 {
            if element.isHittable { return element }
            pageScroll().swipeUp()
        }
        for _ in 0..<5 {
            if element.isHittable { return element }
            pageScroll().swipeDown()
        }
        XCTAssertTrue(element.isHittable, "Memory control must be reachable")
        return element
    }

    private func tap(_ control: XCUIElement, opens result: XCUIElement, _ name: String) {
        visible(control).tap()
        if !result.waitForExistence(timeout: 3), control.exists, control.isHittable { control.tap() }
        require(result, name)
    }

    private func assertStatus(_ uid: String, _ status: String) {
        let found = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@", "memory.status." + uid, status)).firstMatch
        require(found, status)
    }

    private func practiseFreely(_ uid: String, initials: String) {
        beginFirstLetters(app.buttons["memory.practiseAny." + uid], "free practice")
        let field = require(app.textFields["memory.practice.field"], "first-letter field")
        visible(field).tap()
        if !((field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false) { field.tap() }
        // A real first-letter attempt with one intentional slip; no Scripture words in the test.
        let wrong = initials.first == "x" ? "z" : "x"
        field.typeText(wrong)
        let keyboard = require(app.keyboards.firstMatch, "the software keyboard (disable the simulator's hardware keyboard)")
        XCTAssertGreaterThanOrEqual(field.frame.height, 44)
        XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY + 2, "the practice field stays above the keyboard")
        XCTAssertTrue(field.isHittable)
        shot("First-letter field above the software keyboard")
        field.typeText(String(initials.dropFirst()))
        require(any("memory.practice.result"), "the recall result")
        XCTAssertTrue(any("memory.practice.result").label.contains("1 word missed"))
        XCTAssertFalse(app.buttons["memory.grade.good"].exists, "free practice offers no schedule grade")
        shot("Free recall: one slip shown")
        visible(app.buttons["memory.practice.next"]).tap()
        require(app.buttons["memory.practise"], "practice still responds after completion")
    }

    private func beginFirstLetters(_ control: XCUIElement, _ name: String) {
        let mode = app.buttons["memory.input.firstLetters"]
        tap(control, opens: mode, name)
        tap(mode, opens: app.textFields["memory.practice.field"], "the First letters practice field")
    }

    func testMemoryByTouchInLandscapeAndPortrait() {
        app.launch()
        let reader = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch
        require(reader, "fresh NASB95 reader", timeout: 120)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        if !app.buttons["memory.sidebar"].isHittable {
            require(app.buttons["Show Sidebar"].firstMatch, "Show Sidebar").tap()
        }
        tap(app.buttons["memory.sidebar"], opens: app.textFields["memory.add.field"], "Memory from the sidebar")
        require(any("memory.page"), "the Memory page")
        XCTAssertFalse(app.buttons["memory.practise"].isEnabled)
        shot("Landscape: empty Memory")

        let addField = app.textFields["memory.add.field"]
        visible(addField).tap()
        if !((addField.value(forKey: "hasKeyboardFocus") as? Bool) ?? false) { addField.tap() }
        addField.typeText("Ps 23:1")
        visible(app.buttons["memory.add.button"]).tap()
        let practise = require(button(prefix: "memory.practiseAny."), "the added verse")
        let uid = String(practise.identifier.dropFirst("memory.practiseAny.".count))
        assertStatus(uid, "Due now")
        // Read text only from the library-backed UI, then turn it into first letters.
        visible(app.buttons["memory.reveal." + uid]).tap()
        let words = require(any("memory.cue." + uid), "the revealed NASB95 words").label
        let initials = String(words.split(whereSeparator: \.isWhitespace).compactMap { word in
            word.first { $0.isLetter || $0.isNumber }.map { Character($0.lowercased()) }
        })
        XCTAssertFalse(initials.isEmpty)
        visible(app.buttons["memory.reveal." + uid]).tap()
        practiseFreely(uid, initials: initials)
        assertStatus(uid, "Due now") // free recall must not postpone this review

        beginFirstLetters(app.buttons["memory.practise"], "scheduled practice")
        visible(app.buttons["memory.practice.show"]).tap()
        visible(require(app.buttons["memory.grade.good"], "SM-2 Good grade")).tap()
        let next = require(any("memory.status." + uid), "the next due date").label
        XCTAssertTrue(next.hasPrefix("Next "))
        shot("Landscape: graded, scheduled for another day")

        XCUIDevice.shared.orientation = .portrait
        require(app.buttons["memory.practiseAll"], "Memory answers after portrait rotation")
        practiseFreely(uid, initials: initials)
        assertStatus(uid, next) // practising a future verse changes no schedule
        let retire = app.buttons["memory.retire." + uid]
        visible(retire).tap()
        assertStatus(uid, "Retired")
        XCTAssertEqual(retire.label, "Restore")
        shot("Portrait: retired")
        visible(retire).tap()
        assertStatus(uid, next)
        XCTAssertEqual(retire.label, "Retire")
        beginFirstLetters(app.buttons["memory.practiseAll"], "Practise all in portrait")
        visible(app.buttons["memory.practice.show"]).tap()
        XCTAssertFalse(app.buttons["memory.grade.good"].exists)
        visible(app.buttons["memory.practice.next"]).tap()
        assertStatus(uid, next)

        XCUIDevice.shared.orientation = .landscapeLeft
        require(app.buttons["memory.add.button"], "Memory answers after landscape rotation")
        shot("Landscape: restored, same schedule")
        tap(app.buttons["memory.open." + uid], opens: reader, "the verse in the Bible reader")
    }
}
