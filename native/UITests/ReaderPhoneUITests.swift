import XCTest

/// Lane reader-phone on the iPhone (402 points), on a scratch store with the reference files: the
/// selection's own row (W1-12), a cross reference's preview on the screen and By phrase answering
/// (W1-80), Browse's folds (W1-89), and the picker taking a bookmark off (W1-64).
final class ReaderPhoneUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("the iPhone's") }
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO"]
        for (key, value) in ["WOL_TYPEFACE": "charter", "WOL_SPACING": "book", "WOL_MEASURE": "book", "WOL_APPEARANCE": "white"] {
            app.launchEnvironment[key] = value
        }
    }

    private func launch(_ demo: String) {
        app.launchEnvironment["WOL_DEMO"] = demo
        app.launch()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private var screen: CGRect { app.windows.firstMatch.frame }

    /// W1-12: Note, Cross refs, Copy and × on the row; Share in More; × puts the selection away.
    func testThePhonesSelectionRow() {
        launch("select=28,reveal")
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        let bar = app.otherElements["selection-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        for id in ["selection-crossrefs", "selection-copy", "selection-clear", "selection-highlight"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout: 5), id)
            XCTAssertTrue(button.isHittable, "\(id) isn't on the row")
            XCTAssertLessThanOrEqual(button.frame.maxX, screen.maxX, "\(id) is off the screen")
        }
        XCTAssertTrue(app.buttons["Add note"].isHittable)
        XCTAssertEqual(app.buttons["selection-copy"].label, "Copy with reference")
        shot("the phone's row")
        app.buttons["selection-more"].tap()
        let share = app.buttons["selection-share"]
        XCTAssertTrue(share.waitForExistence(timeout: 5), "no Share quote in More")
        XCTAssertEqual(share.label, "Share quote…")
        XCTAssertFalse(app.buttons["Copy with reference"].exists && app.buttons["Copy with reference"].identifier != "selection-copy",
                       "More still has its own Copy with reference")
        shot("More")
        // Its sheet's own Copy is the plain copy (lane plain-quote).
        share.tap()
        // iOS's own sheet with the words as text, so it has Copy (ShareLink's had only Save to Files).
        XCTAssertTrue(app.descendants(matching: .any)["Copy"].waitForExistence(timeout: 15), "the share sheet has no Copy")
        shot("Share quote's sheet")
    }

    /// W1-12: × (Clear selection) puts the selection and its bar away.
    func testClearSelectionPutsTheBarAway() {
        launch("select=28,reveal")
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        let bar = app.otherElements["selection-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        let clear = app.buttons["selection-clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        XCTAssertEqual(clear.label, "Clear selection")
        clear.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5), "× didn't put the selection away")
        shot("after Clear selection")
    }

    /// W1-80: Cross refs › By phrase answers, and a reference's preview has its Open on the screen.
    func testACrossReferencePreviewFitsAndByPhraseAnswers() throws {
        launch("select=28,reveal")
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        let crossrefs = app.buttons["selection-crossrefs"]
        guard crossrefs.waitForExistence(timeout: 10) else { throw XCTSkip("no cross-reference data in this install") }
        crossrefs.tap()
        let byPhrase = app.buttons["By phrase"]
        XCTAssertTrue(byPhrase.waitForExistence(timeout: 10), "Cross refs › By phrase")
        byPhrase.tap()
        sleep(2)
        shot("By phrase")
        // A reference link in the list (TSK by phrase): its preview, Open on the screen.
        let link = app.links.firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10), "By phrase shows no reference links")
        link.tap()
        let open = app.buttons["Open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), "a By phrase link didn't answer")
        shot("the preview")
        XCTAssertGreaterThanOrEqual(open.frame.minX, screen.minX, "Open is off the screen's left")
        XCTAssertLessThanOrEqual(open.frame.maxX, screen.maxX, "Open is off the screen's right")
        XCTAssertTrue(open.isHittable, "Open is hidden (the popover is taller than its room)")
        let preview = app.otherElements["passage.preview"]
        XCTAssertTrue(preview.exists)
        XCTAssertLessThanOrEqual(preview.frame.width, screen.width, "the preview is wider than the screen")
        // Its foot (Open) on the screen, and the whole card within it.
        XCTAssertGreaterThanOrEqual(preview.frame.minY, screen.minY, "the preview's head is above the screen")
        XCTAssertGreaterThanOrEqual(open.frame.minY, screen.minY + 40, "Open is above the screen")
        XCTAssertLessThanOrEqual(open.frame.maxY, screen.maxY - 20, "Open is below the screen")
    }

    /// W1-80: By phrase's links keep answering: after a preview opened and closed, after a tab
    /// switch and after turning the device (the tour's Rom 5:8 links did nothing, A2 journal 121-122).
    func testByPhraseLinksKeepAnswering() throws {
        launch("select=28,reveal")
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        let crossrefs = app.buttons["selection-crossrefs"]
        guard crossrefs.waitForExistence(timeout: 10) else { throw XCTSkip("no cross-reference data in this install") }
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        func openByPhrase() {
            if app.links.firstMatch.exists { return }
            if !app.buttons["By phrase"].exists, crossrefs.exists { crossrefs.tap() }
            let byPhrase = app.buttons["By phrase"]
            XCTAssertTrue(byPhrase.waitForExistence(timeout: 10), "Cross refs › By phrase")
            byPhrase.tap()
            sleep(2)
        }
        /// A link that's on the screen answers with its preview, and the preview closes again.
        func answers(_ step: String, index: Int = 0) {
            openByPhrase()
            let visible = (0..<min(app.links.count, 30)).map { app.links.element(boundBy: $0) }.filter { $0.isHittable }
            XCTAssertGreaterThan(visible.count, index, "\(step): no reference link on the screen")
            guard visible.count > index else { return }
            visible[index].tap()
            let open = app.buttons["Open"]
            shot(step)
            XCTAssertTrue(open.waitForExistence(timeout: 10), "\(step): a By phrase link didn't answer")
            // A tap outside the card, on the screen's content, puts it away (the status bar doesn't).
            let card = app.otherElements["passage.preview"].frame
            let outside = card.minY > screen.minY + 110 ? card.minY - 20 : card.maxY + 20
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: screen.midX, dy: outside)).tap()
            XCTAssertTrue(open.waitForNonExistence(timeout: 8), "\(step): the preview didn't close")
            sleep(1)
        }
        answers("first link")
        answers("the same link again")
        answers("another link", index: 1)
        // The panel is the Notes tab's: away to Today and back to it, and through the Reader tab too.
        app.tabBars.buttons["Today"].tap()
        sleep(1)
        app.tabBars.buttons["Notes"].tap()
        sleep(2)
        answers("after a tab switch")
        app.tabBars.buttons["Reader"].tap()
        sleep(1)
        app.tabBars.buttons["Notes"].tap()
        sleep(2)
        answers("after the Reader tab")
        // The iPhone app is portrait only (project.yml): turning the device must change nothing.
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        answers("after turning the device")
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        answers("after turning it back")
    }

    /// W1-89: Browse's Tags row holds every chip whole on the phone, long names too, and the last
    /// one comes up above the tab bar.
    func testBrowseTagsAreWholeOnThePhone() {
        checkTags("Browse's Tags")
    }

    /// W1-89 at a large text size: a chip wider than the row shortens, it never runs off.
    func testBrowseTagsAreWholeAtALargeTextSize() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        checkTags("Browse's Tags, large text")
    }

    private func checkTags(_ title: String) {
        let names = ["grace", "faith", "hope", "the sovereignty of God in salvation",
                     "a very long tag name that fills the row!", "prayer", "church", "psalms"]
        launch("tags=" + names.joined(separator: "|"))
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Browse"].tap()
        sleep(1)
        let heading = app.buttons["rail.fold.Tags"]
        for _ in 0..<10 where !(heading.exists && heading.isHittable) { app.swipeUp() }
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "Browse has no Tags heading")
        if (heading.value as? String) != "Open" { heading.tap(); sleep(1) }
        for _ in 0..<3 { app.swipeUp() }
        sleep(1)
        shot(title)
        let tabTop = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : screen.maxY
        for name in names {
            let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "#" + name)).firstMatch
            XCTAssertTrue(chip.exists, "#\(name) isn't in Browse")
            // The list is at its end: a chip scrolled up under the bar comes back a little at a time.
            for _ in 0..<6 where chip.frame.minY < app.navigationBars.firstMatch.frame.maxY {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
                sleep(1)
            }
            XCTAssertGreaterThanOrEqual(chip.frame.minX, screen.minX, "#\(name) runs off the left")
            XCTAssertLessThanOrEqual(chip.frame.maxX, screen.maxX, "#\(name) runs off the right")
            XCTAssertLessThanOrEqual(chip.frame.maxY, tabTop, "#\(name) stays under the tab bar")
            XCTAssertTrue(chip.isHittable, "#\(name) can't be tapped")
        }
    }

    /// W1-89: Browse's folded Books of the Bible opens with a tap.
    func testBrowseFoldsOpenOnThePhone() {
        launch("")
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Browse"].tap()
        sleep(1)
        shot("Browse")
        let books = app.buttons["rail.fold.Books of the Bible"]
        // The last section: scrolled to first (the list draws only what's near).
        for _ in 0..<8 where !books.exists { app.swipeUp() }
        XCTAssertTrue(books.waitForExistence(timeout: 10), "the folded heading isn't a button")
        if (books.value as? String) == "Open" { books.tap(); sleep(1) }
        books.tap()
        let genesis = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Genesis'")).firstMatch
        for _ in 0..<6 where !genesis.exists { app.swipeUp() }
        XCTAssertTrue(genesis.waitForExistence(timeout: 5), "Books of the Bible didn't open")
        books.tap()  // folded again, as it was
    }

    /// W1-64: a bookmark made from ⋯ shows in the picker's Bookmarks, and its menu takes it off.
    func testThePickerTakesABookmarkOff() {
        launch("")
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        let more = app.buttons["More reader actions"]
        more.tap()
        let add = app.buttons["Bookmark Chapter"]
        if !add.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(add.waitForExistence(timeout: 5), "⋯ › Bookmark Chapter")
        add.tap()
        XCTAssertTrue(app.staticTexts["Bookmarked Romans 8"].waitForExistence(timeout: 5), "the message didn't say what it kept")
        app.buttons["Romans 8. Go to a passage"].tap()
        app.buttons["Bookmarks"].tap()
        let row = app.buttons["Romans 8"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1.0)
        let remove = app.buttons["Remove bookmark"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "no Remove bookmark in the row's menu")
        remove.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "the bookmark stayed")
    }
}
