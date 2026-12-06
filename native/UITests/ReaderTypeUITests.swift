import XCTest

/// Lane Smaller type (2026-11-05: "The smallest font available is also wayy to large, make smaller
/// ones, make it easy to change fonts too"): a book's Aa takes its text down to 8 points (the floor
/// was 13) and offers the typeface the Bible and books share; Reader options shows the text's size
/// and typeface first and takes the Bible down to 8 points (the floor was 14). The book is the
/// Institutes' Introduction (books.sqlite3 among the reference files, as the gate's `empty` items have them).
final class ReaderTypeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        XCUIDevice.shared.turnToPortrait()
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_TYPEFACE"] = "charter"
        app.launchArguments += ["-besideOpen", "NO", "-unsavedNote:" + store, ""]
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    /// The book's Aa menu, opened (the first touch after launch can be dropped).
    private func openBookMenu() {
        let menu = app.buttons.matching(NSPredicate(format: "label == 'Book options'")).allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(menu, "the book's Aa")
        menu?.tap()
        let smaller = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Smaller text'")).firstMatch
        if !smaller.waitForExistence(timeout: 3) { menu?.tap() }
    }

    /// Closes an open menu (Escape doesn't on iPadOS): a tap on the empty notes column.
    private func closeMenu() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.8)).tap()
        sleep(1)
    }

    private func item(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch
    }

    private func header(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch
    }

    func testABooksTextGoesDownToEightPointsAndItsAaChangesTheTypeface() throws {
        app.launchEnvironment["WOL_DEMO"] = "readbook=book:institutes@institutes@4"
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        guard app.buttons.matching(NSPredicate(format: "label == 'Book options'")).firstMatch.waitForExistence(timeout: 30) else {
            throw XCTSkip("The Institutes isn't on this simulator (books.sqlite3 in Documents/Reference)")
        }
        // Down a point at a time past 13 (the old floor) to 8; each step closes the menu.
        var steps = 0
        while steps < 20 {
            openBookMenu()
            let smaller = item("Smaller text")
            XCTAssertTrue(smaller.waitForExistence(timeout: 5), "Smaller text after \(steps) steps")
            if header("Text · 8 point").exists { break }
            XCTAssertTrue(smaller.isEnabled, "Smaller text stopped above 8 points")
            smaller.tap()
            steps += 1
        }
        XCTAssertGreaterThanOrEqual(steps, 5, "at least 13 to 8")
        // The menu is open at 8 points.
        XCTAssertTrue(header("Text · 8 point").waitForExistence(timeout: 5), "the book's text at 8 points")
        XCTAssertFalse(item("Smaller text").isEnabled, "8 points is the smallest")
        shot("book menu at 8 points")
        // The typeface, one click from the book.
        let baskerville = item("Baskerville")
        XCTAssertTrue(baskerville.waitForExistence(timeout: 5), "the book's Aa offers the typeface")
        baskerville.tap()
        openBookMenu()
        XCTAssertTrue(item("Baskerville").waitForExistence(timeout: 5))
        XCTAssertTrue(item("Baskerville").isSelected, "Baskerville is the typeface now")
        closeMenu()
        shot("book at 8 points in Baskerville")
        // ⌘= sizes the book being read (View › Larger Text). The simulator can drop the first key
        // after a menu closes (run 5 of the landing, under load): press again only while it's still 8.
        var nine = false
        for _ in 0..<2 where !nine {
            app.typeKey("=", modifierFlags: .command)
            openBookMenu()
            nine = header("Text · 9 point").waitForExistence(timeout: 5)
            if !nine { XCTAssertTrue(header("Text · 8 point").exists, "⌘= went past 9 points") }
            closeMenu()
        }
        XCTAssertTrue(nine, "⌘= took the book to 9 points")
    }

    func testReaderOptionsShowsTheTextFirstAndGoesDownToEightPoints() throws {
        app.launchEnvironment["WOL_DEMO"] = "goto=John 3"
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        let aa = app.buttons["readerOptions"]
        XCTAssertTrue(aa.waitForExistence(timeout: 30))
        aa.tap()
        let size = app.staticTexts["readerType.bibleSize"]
        if !size.waitForExistence(timeout: 3) { aa.tap() }
        XCTAssertTrue(size.waitForExistence(timeout: 5), "Reader options' size")
        // Text first: the size row and the typefaces above Read Fresh.
        let fresh = app.buttons["history.readFresh"]
        XCTAssertTrue(fresh.waitForExistence(timeout: 5))
        XCTAssertLessThan(size.frame.minY, fresh.frame.minY, "the size row sits above Read Fresh")
        // Each typeface's button carries its name and its line about it.
        let baskerville = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Baskerville'")).firstMatch
        XCTAssertTrue(baskerville.waitForExistence(timeout: 5), "Reader options' typefaces")
        XCTAssertLessThan(baskerville.frame.minY, fresh.frame.minY, "the typefaces sit above Read Fresh")
        let smaller = app.buttons["Smaller text"]
        var seen: [String] = [size.label]
        for _ in 0..<20 where smaller.isEnabled { smaller.tap(); seen.append(size.label) }
        XCTAssertEqual(size.label, "8 point", "down a point at a time to 8: \(seen)")
        XCTAssertTrue(seen.contains("13 point") && seen.contains("12 point"), "past 14, the old floor: \(seen)")
        XCTAssertFalse(smaller.isEnabled, "8 points is the smallest")
        shot("Reader options at 8 points")
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        shot("John 3 at 8 points")
    }
}
