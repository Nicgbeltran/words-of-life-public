import XCTest

/// The library's subjects by touch on the iPad (docs/lanes/library-topics.md), in a true Release
/// build with the 1 MB stack: More › Library, "prayer" typed names the subject first; its Topic
/// Guide shows In the library (books, sections, sermons, the Bible books cited); a section opens in
/// its book's own tab; the Library's About › Browse all subjects shows the areas, turned upright,
/// and one picked there. After every risky step a real control is queried (docs/ipad-reliability.md).
///
/// Opt-in, on a populated simulator (a scratch study with NASB95 in the app's Native folder and the
/// reference files, subjects.sqlite3 among them, in Documents/Reference, sync off; release-gate.sh
/// prepares it): `TEST_RUNNER_WOL_SUBJECTS=1`, or the gate's `TEST_RUNNER_WOL_RELEASE_GATE=1`.
final class SubjectsUITests: XCTestCase {
    private var app: XCUIApplication!
    private var steps: [String] = []

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_SUBJECTS") else {
            throw ReleaseGate.skip("Prepare a populated simulator (release-gate.sh does); set TEST_RUNNER_WOL_SUBJECTS=1")
        }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchArguments = ["-drawingTypedWordsOpen", "NO", "-readingTabs", "()", "-readingTabs.library", "-1",
                               "-readingTabs.showing", "", "-readingTabs.tiles", "", "-besideOpen", "NO"]
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { alert in alert.label.contains("Keyboard Detected") }
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
    }

    override func tearDown() {
        app?.terminate()
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    func testASubjectFromTheLibraryToABookByTouch() throws {
        try ReleaseGate.requireIPadStack()
        launch()

        // More › Library; "prayer" typed: the subject named first, with its Topic Guide.
        openLibraryFromMore()
        let search = require(any("library.search"), "the Library's search")
        search.tap()
        search.typeText("prayer")
        let subject = require(any("library.subject"), "the subject “Prayer” named by the search", timeout: 15)
        alive("prayer typed", search)
        shot("the Library searched for prayer")
        require(subject.buttons["Topic Guide"], "the subject's Topic Guide").tap()

        // The guide on it: In the library, with sections to open.
        require(any("guide.inTheLibrary"), "In the library on the guide", timeout: 30)
        alive("the guide on prayer", any("guide.inTheLibrary"))
        shot("the Topic Guide on prayer")
        let place = require(any("subject.place"), "a section on prayer")
        place.tap()
        let bookTab = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.book:'")).firstMatch
        require(bookTab, "the section's book in its own tab", timeout: 20)
        alive("a section on prayer opened", bookTab)
        shot("a section on prayer in its book")
    }

    func testTheAreasFromTheLibraryAndTurned() throws {
        try ReleaseGate.requireIPadStack()
        launch()
        openLibraryFromMore()
        // About › Browse all subjects: the Topic Guide's first page, every area.
        let browse = any("library.browseSubjects")
        if !browse.waitForExistence(timeout: 5) {
            require(any("library.moreFilters"), "the Filters menu (a narrow Library)").tap()
            require(app.buttons["About"].firstMatch, "Filters › About").tap()
            require(app.buttons["Browse All Subjects…"].firstMatch, "About › Browse All Subjects").tap()
        } else {
            browse.tap()
        }
        require(any("subjects.areas"), "the areas on the guide's first page", timeout: 15)
        alive("the guide's first page", any("subjects.areas"))
        shot("the areas, landscape")
        turn(to: .portrait)
        alive("turned upright with the areas", any("subjects.areas"))
        let prayer = require(any("subject.prayer"), "Prayer among the subjects upright")
        shot("the areas, upright")
        prayer.tap()
        require(any("guide.inTheLibrary"), "In the library on prayer, upright", timeout: 30)
        alive("a subject picked upright", any("guide.inTheLibrary"))
        shot("the Topic Guide on prayer, upright")
    }

    // MARK: Helpers (as LibraryTabUITests')

    private func launch(to orientation: UIDeviceOrientation = .landscapeLeft) {
        app.launch()
        turn(to: orientation)
        require(reader(), "the reader after launch: is the study in the app's Native folder?", timeout: 60)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let recovered = app.buttons["saveAndClose"]
        if recovered.waitForExistence(timeout: 3) {
            recovered.tap()
            XCTAssertTrue(recovered.waitForNonExistence(timeout: 10), "a recovered drawing closes")
        }
    }

    private func openLibraryFromMore() {
        let more = require(any("reader.more"), "the reader's More")
        more.tap()
        var item = app.buttons["Library"].firstMatch
        if !item.waitForExistence(timeout: 4) {
            more.tap()  // the first touch after launch can be dropped
            item = app.buttons["Library"].firstMatch
        }
        require(item, "More › Library").tap()
    }

    private func reader() -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func alive(_ step: String, _ control: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        steps.append(step)
        XCTAssertEqual(app.state, .runningForeground, step, file: file, line: line)
        require(control, "the app answers after \(steps.suffix(4).joined(separator: " › "))", file: file, line: line)
    }

    @discardableResult
    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            shot("missing: " + what)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "tree: " + what
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail(what, file: file, line: line)
        }
        return element
    }

    private func shot(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func turn(to orientation: UIDeviceOrientation, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: orientation),
                      "the app didn't turn \(orientation.isLandscape ? "to landscape" : "upright") (a simulator never shown doesn't)",
                      file: file, line: line)
    }
}
