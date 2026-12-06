import XCTest

/// The Library as a tab and books in full-size tabs (decision 115, docs/lanes/library.md) by touch,
/// in a true Release build with the 1 MB stack: More › Library opens it full size; a kind filter
/// narrows it; picking a commentary turns the Library tab into the commentary; + brings the Library
/// back as a tab; the tab overview lists the tabs and goes to one; the iPad turned upright with the
/// Library showing; a relaunch keeps the tabs. After every risky step a real control is queried: a
/// hung app still reports `runningForeground` (docs/ipad-reliability.md).
///
/// Opt-in, on a populated simulator (a scratch study with NASB95 in the app's Native folder and the
/// reference files in Documents/Reference, sync off; release-gate.sh prepares it):
/// `TEST_RUNNER_WOL_LIBRARY_TAB=1`, or the gate's `TEST_RUNNER_WOL_RELEASE_GATE=1`.
final class LibraryTabUITests: XCTestCase {
    private var app: XCUIApplication!
    private var steps: [String] = []

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_LIBRARY_TAB") else {
            throw ReleaseGate.skip("Prepare a populated simulator (release-gate.sh does); set TEST_RUNNER_WOL_LIBRARY_TAB=1")
        }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        // No tabs kept from an earlier run at the first launch (the model reads these once).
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

    func testTheLibraryTabByTouchTurnedAndRelaunched() throws {
        try ReleaseGate.requireIPadStack()
        launch()

        // More › Library: the Library full size, as a tab.
        openLibraryFromMore()
        require(any("library.page"), "the Library page")
        require(any("tab.library"), "the Library's tab in the strip")
        alive("the Library opened", any("library.search"))
        shot("the Library, landscape")

        // A kind narrows it; a commentary picked turns the Library tab into the commentary.
        require(any("facet.kind.commentaries"), "Commentaries among the kinds").tap()
        alive("Commentaries chosen", any("library.search"))
        let commentary = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'work.commentary:'")).firstMatch
        require(commentary, "a commentary's cover").tap()
        XCTAssertTrue(any("library.page").waitForNonExistence(timeout: 10), "the Library tab became the commentary")
        XCTAssertFalse(any("tab.library").exists, "no Library tab left: it turned into the work")
        let bookTab = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.commentary:'")).firstMatch
        require(bookTab, "the commentary's own tab")
        alive("the commentary opened in its tab", bookTab)
        require(any("book.commentaryMenu"), "the commentary's menu of the others on the verse")
        shot("a commentary in its tab")

        // + brings the Library back as a new tab beside it.
        require(any("tabs.new"), "the tabs' +").tap()
        require(any("library.page"), "the Library again from +")
        alive("the Library from +", any("library.search"))

        // The tab overview from a tab's menu (the iPad's tab count went in lane Tidy strips): every
        // tab as a card; one tapped goes to it.
        let showAll = app.buttons["Show All Tabs"].firstMatch
        require(any("tab.library"), "the Library's tab").press(forDuration: 1.0)
        if !showAll.waitForExistence(timeout: 4) { any("tab.library").press(forDuration: 1.0) }
        require(showAll, "the tab's menu: Show All Tabs").tap()
        require(any("overview.bible"), "the Bible's card in the overview")
        alive("the overview opened", any("overview.bible"))
        shot("the tab overview")
        any("overview.bible").tap()
        require(reader(), "the Bible from the overview")
        alive("the Bible from the overview", reader())

        // Upright with the Library in front: still answering, filters by the room it's offered.
        require(any("tab.library"), "the Library's tab").tap()
        require(any("library.page"), "the Library in front")
        turn(to: .portrait)
        alive("turned upright with the Library showing", any("library.search"))
        shot("the Library, portrait")
        turn(to: .landscapeLeft)
        alive("turned back", any("library.search"))

        // A relaunch keeps the tabs (this device's, decision 47).
        app.terminate()
        app.launchArguments = ["-drawingTypedWordsOpen", "NO", "-besideOpen", "NO"]
        app.launch()
        turn(to: .landscapeLeft)
        require(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.commentary:'")).firstMatch,
                "the commentary's tab after a relaunch", timeout: 60)
        require(any("tab.library"), "the Library's tab after a relaunch")
        alive("relaunched", any("tab.library"))
    }

    /// Lane old-findings: the Library in a narrow tile (moved to a tile of its own between the
    /// Bible's and Notes') keeps its search row inside the tile, upright (about 280 points) and in
    /// landscape. It showed the wide row there, which can't shrink under about 500 points, so the
    /// page was centred and cut off at the left; now it's the folded row, the field with Options.
    func testTheLibraryInANarrowTileKeepsItsSearchRowInside() throws {
        if UIDevice.current.userInterfaceIdiom == .phone {
            throw XCTSkip("Tiles side by side are the iPad's; the iPhone shows one page at a time (decision 117)")
        }
        try ReleaseGate.requireIPadStack()
        // Upright first: the three tiles are fitted to their least there, the Library's to 280.
        launch(to: .portrait)
        if app.windows.firstMatch.frame.width < 1022 {
            throw XCTSkip("Three tiles side by side upright need 1,022 points: a 13-inch iPad")
        }
        require(any("tab.study"), "Notes open in its tile at the right")
        require(any("tabs.new"), "the Bible's strip's +").tap()
        require(any("library.page"), "the Library from +")
        alive("the Library opened", any("library.search"))

        // Its tab's menu: Move to a New Tile › Right.
        let move = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Move to a New Tile'")).firstMatch
        for _ in 0..<2 where !move.exists {
            require(any("tab.library"), "the Library's tab").press(forDuration: 1.2)
            _ = move.waitForExistence(timeout: 4)
        }
        require(move, "Move to a New Tile in the Library tab's menu")
        XCTAssertTrue(move.isEnabled, "there's room for a tile at the right: \(move.label)")
        move.tap()
        require(app.buttons["Right"].firstMatch, "Move to a New Tile › Right").tap()
        alive("the Library moved to a tile of its own", any("library.search"))
        requireTheSearchRowInsideItsTile("upright")
        shot("the Library in a narrow tile, upright")

        turn(to: .landscapeLeft)
        alive("turned to landscape", any("library.search"))
        requireTheSearchRowInsideItsTile("landscape")
        shot("the Library in a narrow tile, landscape")
    }

    /// The Library's tile runs from its own tab's face to Notes' tab's (the next tile's first): the
    /// search field and the folded row's Options both lie between them, and can be used.
    private func requireTheSearchRowInsideItsTile(_ how: String, file: StaticString = #filePath, line: UInt = #line) {
        let left = require(any("tab.library"), "the Library's tab, \(how)", file: file, line: line).frame.minX
        let right = require(any("tab.study"), "Notes' tab in the tile beyond, \(how)", file: file, line: line).frame.minX
        XCTAssertGreaterThan(right - left, 200, "\(how): the Library's tile stands left of Notes'", file: file, line: line)
        XCTAssertLessThan(right - left, 540, "\(how): the Library's tile is a narrow one", file: file, line: line)
        let search = require(any("library.search"), "the Library's search field, \(how)", file: file, line: line)
        let options = require(any("library.options"), "the folded row's Options, \(how): the wide row doesn't fit this tile", file: file, line: line)
        XCTAssertGreaterThanOrEqual(search.frame.minX, left - 16, "\(how): the search field starts left of its tile (\(search.frame) in \(left)…\(right))", file: file, line: line)
        XCTAssertLessThanOrEqual(options.frame.maxX, right + 1, "\(how): Options runs past its tile (\(options.frame) in \(left)…\(right))", file: file, line: line)
        XCTAssertGreaterThan(search.frame.width, 80, "\(how): the field keeps room to type in", file: file, line: line)
        XCTAssertTrue(search.isHittable, "\(how): the search field can't be tapped", file: file, line: line)
        XCTAssertTrue(options.isHittable, "\(how): Options can't be tapped", file: file, line: line)
    }

    // MARK: Steps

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

    // MARK: Helpers

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// The app is in front and a real control answers a query (which waits for the main thread).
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
