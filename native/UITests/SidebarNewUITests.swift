import XCTest

/// The sidebar's + on Notebooks and Topic studies (the author, 2026-11-27: "make a new topic study and
/// notebook easily with a click"): on a fresh study both sections are there, empty; a + asks the
/// name, makes it, and opens it (the notebook in All notes, the study on its own page), and the new
/// one is listed in its section.
/// Fresh study per run; NASB95 comes only from this simulator copy's Documents/Import.
/// Run with TEST_RUNNER_WOL_QA_STORE and -parallel-testing-enabled NO, as MemoryPageUITests.
final class SidebarNewUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder")
        }
        let store = base + "-sidebar-new-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "wait"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchArguments += ["-besideOpen", "NO", "-unsavedNote:" + store, ""]
        letKeyboardPromptPass()
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDown() {
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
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

    /// The sidebar showing, scrolled until `element` is on screen. Its sections below the Library can
    /// sit under the screen's bottom edge in landscape (the first run's failure): the sidebar's own
    /// list is dragged, at a point in its column, never the page beside it.
    @discardableResult
    private func reveal(_ element: XCUIElement, _ name: String) -> XCUIElement {
        // The sidebar's own list showing, wherever it's scrolled to (lane w1-navigation: the sidebar
        // by purpose is taller than the window, and it keeps its place; the w1-wave gate's failure
        // was a list left scrolled down to Housekeeping, its Library row above the top edge).
        if !(app.sidebarList.waitForExistence(timeout: 2) && app.sidebarShows) {
            require(app.buttons["Show Sidebar"].firstMatch, "Show Sidebar").tap()
            require(app.sidebarList, "the sidebar")
        }
        // Swipes on the sidebar's own list: a slow press-and-drag there can land as a tap on a row,
        // which opens it and puts the sidebar away (run 3). Down, then back up (SidebarRows.swift).
        app.scrollSidebar(to: element)
        require(element, name)
        XCTAssertTrue(element.isHittable, "\(name) can be tapped")
        return element
    }

    /// The + itself: on the iPad the heading's whole row carries the +'s identifier too (its first
    /// match, the row, isn't the button), so the + is the one also named "New …" (run 2's failure).
    private func plus(_ id: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", id, "New ")).firstMatch
    }

    private func sidebar(showing id: String) -> XCUIElement { reveal(plus(id), id) }

    /// Taps the +, types the name into its prompt and taps Create.
    private func make(_ id: String, named name: String) {
        let plus = sidebar(showing: id)
        let field = app.textFields["textPrompt.field"]
        plus.tap()
        if !field.waitForExistence(timeout: 3) { plus.tap() } // the simulator drops a first touch now and then
        require(field, "the name prompt of \(id)")
        field.tap()
        field.typeText(name)
        shot("Naming: \(name)")
        require(app.buttons["Create"], "Create").tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the prompt closes once made")
    }

    /// A row of the sidebar named `name`: never the tab of that name (`tab.…`), which the open
    /// sidebar covers (run 3 matched the study's tab).
    private func row(_ name: String) -> XCUIElement {
        app.sidebarList
            .buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND NOT (identifier BEGINSWITH 'tab')", name)).firstMatch
    }

    func testNewNotebookAndTopicStudyFromTheSidebar() {
        app.launch()
        let reader = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch
        require(reader, "fresh NASB95 reader", timeout: 120)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])

        // A fresh study: both sections are there, empty, each with its +.
        _ = sidebar(showing: "rail.new.study")
        _ = sidebar(showing: "rail.new.notebook")
        shot("Fresh sidebar: Notebooks and Topic studies with +")

        // A notebook in one click and its name: listed in the sidebar, and shown in All notes.
        make("rail.new.notebook", named: "Grace")
        reveal(row("Grace"), "the new notebook in the sidebar")
        shot("Notebook Grace made")

        // A second one, with a notebook listed: the prompt stays closed. It was a sheet on every row and heading
        // of the sections, so it came back once for each (the author, 2026-12-15: "on a loop telling me to make new").
        let prompt = app.textFields["textPrompt.field"]
        XCTAssertFalse(prompt.waitForExistence(timeout: 3), "the prompt stays closed after the first notebook")
        make("rail.new.notebook", named: "Hope")
        XCTAssertFalse(prompt.waitForExistence(timeout: 3), "the prompt stays closed after the second notebook")
        reveal(row("Hope"), "the second notebook in the sidebar")
        shot("Notebook Hope made, the prompt closed")

        // A topic study the same way: opened on its own page, empty, its title as typed.
        make("rail.new.study", named: "Assurance")
        let title = app.textFields.matching(NSPredicate(format: "value == %@", "Assurance")).firstMatch
        require(title, "the new study's page with its title", timeout: 10)
        require(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Nothing in this study yet")).firstMatch,
                "the empty study's line")
        shot("Topic study Assurance opened")
        reveal(row("Assurance"), "the new study in the sidebar")

        // Turned upright, both +s are still there.
        XCUIDevice.shared.orientation = .portrait
        _ = sidebar(showing: "rail.new.study")
        _ = sidebar(showing: "rail.new.notebook")
        shot("Portrait sidebar")
    }

    // MARK: Lane w1-navigation (S3, S4)

    /// The tabs in the strips (`tab.<id>`), not the sidebar's own button or the newer-tabs chip.
    private func tabCount() -> Int {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.' AND identifier != 'tab.newer'")).count
    }

    /// Three places from the sidebar leave one new tab (S3, F7): Clippings, Today, then the Library;
    /// the groups by purpose with Housekeeping folded at the foot (S4).
    func testThreeSidebarPlacesLeaveOneNewTab() {
        app.launch()
        let reader = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch
        require(reader, "fresh NASB95 reader", timeout: 120)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let before = tabCount()
        reveal(app.buttons["library.sidebar"], "the sidebar")
        // Each heading scrolled to: since Study boards joined Write (lane sidebar-boards), Find sits
        // below the window's edge, and the list doesn't make rows it hasn't scrolled to.
        for group in ["Read", "Write", "Practice", "Find"] {
            _ = reveal(app.descendants(matching: .any)["rail.group.\(group)"].firstMatch, "the \(group) group")
        }
        shot("The sidebar by purpose")
        let housekeeping = reveal(app.buttons["rail.fold.Housekeeping"].firstMatch, "Housekeeping")
        if housekeeping.value as? String == "Folded" { housekeeping.tap() }
        let clippings = reveal(app.buttons["clippings.sidebar"], "Clippings in Housekeeping")
        shot("Housekeeping open")
        clippings.tap()
        require(app.descendants(matching: .any)["clippings.page"], "Clippings opened", timeout: 10)
        reveal(app.buttons["today.sidebar"], "Today").tap()
        reveal(app.buttons["library.sidebar"], "the Library").tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        if app.buttons["Hide Sidebar"].exists { app.buttons["Hide Sidebar"].tap() }
        shot("After three sidebar places")
        XCTAssertEqual(tabCount(), before + 1, "Clippings, Today, then the Library: one new tab, not three")
    }
}
