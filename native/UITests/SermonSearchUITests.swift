import XCTest

/// Sermons by topic (lane sermon-search) on the iPad, on the real sermon files where the gate has
/// them: the Sermons scope, words, a sermon found opens; Search's own group leads to the same page; turned.
final class SermonSearchUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.turnToPortrait()
        app = XCUIApplication()
        let env = ProcessInfo.processInfo.environment
        if let store = env["WOL_QA_STORE"] { app.launchEnvironment["WOL_STORE_DIR"] = store }
        if let reference = env["WOL_REFERENCE_DIR"] { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
    }

    override func tearDown() { XCUIDevice.shared.turnToPortrait(); super.tearDown() }
    override class func tearDown() { XCUIDevice.shared.turnToPortrait(); super.tearDown() }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }

    /// Search from the sidebar, and the scope's segment: the way in with a finger.
    private func openSearch() -> XCUIElement {
        let search = app.textFields["search.field"].firstMatch
        if search.exists, search.isHittable { return search }
        let row = app.buttons["search.sidebar"].firstMatch
        if !row.waitForExistence(timeout: 2), !app.sidebarShows { app.buttons["tabs.sidebar"].firstMatch.tap() }
        // Search is in Find, under the window's edge on a study with notebooks and sermons (lane
        // w1-navigation: the sidebar by purpose): the sidebar's list scrolled to it.
        app.scrollSidebar(to: row)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no Search in the sidebar")
        row.tap()
        return search
    }

    private func openScope() throws -> XCUIElement {
        // Search's tab stays built behind a sermon: only a field he can touch means it's in front.
        let field = app.textFields["sermonSearch.field"].firstMatch
        if field.exists, field.isHittable { return field }
        XCTAssertTrue(openSearch().waitForExistence(timeout: 10), "Search opens")
        let segment = app.buttons["Sermons"].firstMatch
        XCTAssertTrue(segment.waitForExistence(timeout: 5), "the scope's third segment")
        segment.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Sermons is Search's third scope")
        return field
    }

    func testATopicFindsASermonAndOpensItThenSearchsGroupLeadsThere() throws {
        app.launch()
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let field = try openScope()
            // The words last searched are still there when it comes back.
            if (field.value as? String) != "ceremonial jars" {
                field.tap()
                field.typeText("ceremonial jars")
            }
            let hit = app.buttons["sermonSearch.hit"].firstMatch
            guard hit.waitForExistence(timeout: 15) else {
                // No sermon files in this run: the page says so, or that nothing matched; it answers.
                shot("no-sermon-files")
                throw XCTSkip("No sermon holds the words here (reference files not copied)")
            }
            XCTAssertTrue(app.staticTexts["sermonSearch.count"].exists)
            shot("sermons-found-\(orientation.rawValue)")
            hit.tap()
            // The Search tab stays built behind it; the document page shows its paragraphs.
            XCTAssertTrue(app.buttons["Keep as clipping"].firstMatch.waitForExistence(timeout: 10), "a sermon opens in front of Search")
            shot("sermon-open-\(orientation.rawValue)")
        }
        // Search's group, with the words, and on to the whole page.
        let search = openSearch()
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()
        search.typeText("ceremonial jars\n")
        let all = element("search.allSermons")
        XCTAssertTrue(all.waitForExistence(timeout: 15), "Inside the sermons leads to the scope")
        shot("search-group")
        all.tap()
        let field = app.textFields["sermonSearch.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "ceremonial jars", "the words come along")
    }
}

/// On the iPhone (the gate's simulators are iPads, and a skipped test fails the gate, so this class
/// isn't in it; run it on an iPhone simulator, as ReaderPhoneUITests is).
final class SermonSearchPhoneUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("the iPhone's") }
        app = XCUIApplication()
        let env = ProcessInfo.processInfo.environment
        if let store = env["WOL_QA_STORE"] { app.launchEnvironment["WOL_STORE_DIR"] = store }
        if let reference = env["WOL_REFERENCE_DIR"] { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// The iPhone has no scope to switch: Search's Inside the sermons opens the Sermons sheet, once
    /// Search's sheet has gone, and a sermon found opens from there.
    func testOnThePhoneTheGroupOpensTheSheet() throws {
        app.launch()
        let browse = app.buttons["Browse"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 30))
        browse.tap()
        let row = app.buttons["search.sidebar"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let search = app.textFields["search.field"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("ceremonial jars\n")
        let all = app.descendants(matching: .any)["search.allSermons"]
        for _ in 0..<6 where !all.exists || !all.isHittable { app.swipeUp() }
        XCTAssertTrue(all.waitForExistence(timeout: 10), "Inside the sermons leads to the sheet")
        shot("phone-group")
        all.tap()
        let field = app.textFields["sermonSearch.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "All N opens the Sermons sheet")
        XCTAssertEqual(field.value as? String, "ceremonial jars")
        let hit = app.buttons["sermonSearch.hit"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 15))
        shot("phone-sheet")
        hit.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "the sheet closes")
        XCTAssertTrue(app.buttons["Keep as clipping"].firstMatch.waitForExistence(timeout: 10), "a sermon opens")
        shot("phone-sermon")
    }
}
