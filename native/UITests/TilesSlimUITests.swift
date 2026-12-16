import XCTest

/// Top and bottom tiles give their room to the text (lane tiles-slim, docs/lanes/tiles-slim.md), on a scratch
/// study in landscape, the Bible over Every work: the head, the selection bar and Every work's head stay slim
/// with every tool still there, and the text gets the rest; a sermon's head leaves the paper its room; tiles
/// side by side, at full height, draw as before; upright and narrow, nothing hangs.
///
/// Opt-in: `TEST_RUNNER_WOL_TILES_SLIM=1` and `TEST_RUNNER_WOL_QA_STORE` (or the gate).
final class TilesSlimUITests: XCTestCase {
    private var app: XCUIApplication!
    private var scratch: String?

    static let headMost: CGFloat = 44
    static let barMost: CGFloat = 50
    static let textLeast: CGFloat = 300
    static let everyHeadMost: CGFloat = 82
    static let sermonHeadMost: CGFloat = 48
    static let stripTabMost: CGFloat = 46

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_TILES_SLIM") else { throw ReleaseGate.skip("Set TEST_RUNNER_WOL_TILES_SLIM=1 and TEST_RUNNER_WOL_QA_STORE") }
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("Set TEST_RUNNER_WOL_QA_STORE to a scratch study") }
        guard !base.contains("/Library/Application Support/Words of Life") else { throw ReleaseGate.skip("WOL_QA_STORE is the real study") }
        try ReleaseGate.requireIPadStack()
        let copy = base + "-slim-" + UUID().uuidString
        try FileManager.default.copyItem(atPath: base, toPath: copy)
        scratch = copy
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
    }

    override func tearDown() {
        app?.terminate()
        if let scratch { try? FileManager.default.removeItem(atPath: scratch) }
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    /// Two tiles by the debug scene's steps (a scratch run keeps no tiles of its own): the Bible first, Every work in front of the second.
    private func launch(arrangement: String, then: String = "", before: String = "") {
        let demo = "wait,\(before)arrange=\(arrangement),opentab=page:column/every-work:2" + (then.isEmpty ? "" : "," + then)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = scratch
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Isaiah 53"
        app.launchEnvironment["WOL_DEMO"] = demo
        app.launchArguments = ["-unsavedNote:" + scratch!, "", "-besideOpen", "NO", "-columnBroughtIntoTiles", "YES", "-fontSize", "20",
                               "-drawingTypedWordsOpen", "NO", "-drawingSermonTools", "simple"]
        app.launch()
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }

    @discardableResult private func require(_ element: XCUIElement, _ name: String, timeout: TimeInterval = 60) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(name) didn't appear")
        return element
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func say(_ line: String) { print("SLIM " + line) }

    func testAVerseSelectedInStackedTiles() throws {
        launch(arrangement: "twoStacked", then: "select=4,reveal")
        let head = require(any("reader.head"), "the Bible's head")
        let bar = require(any("selection-bar"), "the selection bar", timeout: 120)
        shot("a verse selected")
        let room = bar.frame.minY - head.frame.maxY
        let every = any("every-work-head")
        say("head \(head.frame.height) bar \(bar.frame.height) text \(room) tab \(any("tab.bible").frame.height) every \(every.exists ? every.frame.height : -1)")
        XCTAssertLessThanOrEqual(head.frame.height, Self.headMost, "the head is one slim row")
        XCTAssertLessThanOrEqual(bar.frame.height, Self.barMost, "the selection bar is one slim row")
        XCTAssertGreaterThanOrEqual(room, Self.textLeast, "the text has the tile's room")
        require(every, "Every work's head")
        XCTAssertLessThanOrEqual(every.frame.height, Self.everyHeadMost, "Every work's head is two slim rows")
        XCTAssertLessThanOrEqual(any("tab.bible").frame.height, Self.stripTabMost, "the tab's touch stays a finger's")
        XCTAssertGreaterThanOrEqual(any("tab.bible").frame.height, 44, "the tab's touch stays a finger's")
        // Nothing went: each tool on the bar's one row.
        for tool in ["selection-makeRoom", "selection-more", "Add note", "Write by hand", "Highlight gold", "Highlight purple", "Styles"] {
            let named = bar.buttons[tool].firstMatch
            let element = named.exists ? named : bar.descendants(matching: .any)[tool].firstMatch
            XCTAssertTrue(element.exists, "\(tool) on the bar")
            XCTAssertGreaterThanOrEqual(element.frame.minY, bar.frame.minY - 1, "\(tool) in the bar's row")
            XCTAssertLessThanOrEqual(element.frame.maxY, bar.frame.maxY + 1, "\(tool) in the bar's row")
        }
        XCTAssertTrue(any("reader.head").buttons["Show the chapter map down the side"].firstMatch.exists, "Show down the side stays in the slim head")
        XCTAssertFalse(app.staticTexts["Just colour"].exists, "the colours are on the row, not stacked under a caption")
        // Every work's own mode shows its filters: two slim rows.
        XCTAssertTrue(app.showEveryWorkMode("every"), "Every source's mode, by its button or the head's menu")
        require(any("every-work-tier-verse"), "the filters")
        Thread.sleep(forTimeInterval: 0.5)
        say("every in its own mode \(every.frame.height)")
        XCTAssertLessThanOrEqual(every.frame.height, Self.everyHeadMost, "Every work's head is two slim rows")
        for tool in ["every-work-order", "every-work-lines"] {
            XCTAssertTrue(any(tool).exists, "\(tool) in Every work's head")
        }
        // The modes stay in the head: their row, or one menu named for the mode showing (lane
        // Everything beside retired the row of short names).
        XCTAssertTrue(app.everyWorkModesShow(timeout: 2), "the modes in Every work's head")
    }

    func testASermonBelow() throws {
        launch(arrangement: "twoStacked")
        require(any("reader.head"), "the Bible's head")
        require(any("sermonButton"), "Sermon").tap()
        let head = require(any("box.head"), "the sermon's head", timeout: 40)
        require(any("saveAndClose"), "Done")
        Thread.sleep(forTimeInterval: 1)
        shot("a sermon's box")
        say("box head \(head.frame.height) top \(head.frame.minY) paper \(app.windows.firstMatch.frame.maxY - head.frame.maxY)")
        XCTAssertLessThanOrEqual(head.frame.height, Self.sermonHeadMost, "the sermon's controls are one row over the paper")
        for tool in ["sermonWritingContext", "sermonGoTo", "toolsPalette", "pageOnly", "saveAndClose", "toolsPaletteRow"] {
            XCTAssertTrue(any(tool).exists, "\(tool) in the box")
        }
        // End sermon is in the menu joined to Done (lane w1-launch-sermon, S12: one Done): its chevron is on the row.
        let doneMenu = require(any("doneMenu"), "End sermon's menu beside Done", timeout: 5)
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(any("saveAndClose").frame.maxX, window.maxX, "Done on the screen")
        XCTAssertLessThanOrEqual(doneMenu.frame.maxX, window.maxX, "End sermon's menu on the screen")
        XCTAssertLessThanOrEqual(any("pageOnly").frame.maxX, window.maxX, "Page only on the screen")
        XCTAssertTrue(any("clippings.sermonShelf").exists, "Clippings on the row")
        // And End sermon is in it, one tap from the row.
        doneMenu.tap()
        let end = require(any("endSermon"), "End sermon", timeout: 5)
        XCTAssertTrue(end.label.hasPrefix("End sermon"), "End sermon: \(end.label)")
    }

    func testTheHeadGoesBackToWriting() throws {
        launch(arrangement: "twoStacked")
        require(any("reader.head"), "the Bible's head")
        require(any("sermonButton"), "Sermon").tap()
        require(any("saveAndClose"), "Done", timeout: 40).tap()
        // Back on the Bible with the sermon going: no bar's row, the head's button goes back.
        XCTAssertFalse(any("sermonReaderBarTitle").waitForExistence(timeout: 3), "the sermon bar's row is folded into the head")
        // The bar's own name for it (other classes find it by this id).
        let back = require(any("sermonReaderBarWrite"), "Back to writing in the head")
        XCTAssertTrue(back.label.localizedCaseInsensitiveContains("writ"), "the head's button goes back to writing: \(back.label)")
        XCTAssertLessThanOrEqual(any("reader.head").frame.height, Self.headMost, "the head stays one row with the sermon going")
        shot("back to writing in the head")
    }

    /// Just under a slim strip (38 drawn) is the page: a tab let go there isn't put on that strip, as it was
    /// while drops still measured the 46 a full strip takes.
    func testAboveThePageOfASlimTileIsTheStripOnlyAsFarAsItsDrawn() throws {
        launch(arrangement: "twoStacked", then: "opentab=prayer:1")
        let prayer = require(any("tab.prayer"), "Prayer's tab")
        let every = require(any("tab.page:column/every-work"), "Every work's tab")
        let lower = every.frame
        XCTAssertGreaterThan(lower.minY, prayer.frame.maxY + 100, "the tiles are stacked")
        let face = prayer.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        // The band between the drawn strip and a full one's height, well along the tile, clear of the tabs.
        origin.withOffset(CGVector(dx: face.midX, dy: face.midY))
            .press(forDuration: 1.0, thenDragTo: origin.withOffset(CGVector(dx: lower.maxX + 300, dy: lower.minY + 42)),
                   withVelocity: .slow, thenHoldForDuration: 0.4)
        Thread.sleep(forTimeInterval: 0.8)
        require(any("tab.prayer"), "Prayer's tab after the drop")
        shot("just under a slim strip")
        XCTAssertGreaterThan(abs(any("tab.prayer").frame.midY - any("tab.page:column/every-work").frame.midY), 5,
                             "let go under the drawn strip, it didn't join that strip")
    }

    func testTilesSideBySideDrawAsBefore() throws {
        launch(arrangement: "twoSideBySide", then: "select=4,reveal")
        let head = require(any("reader.head"), "the Bible's head")
        require(any("selection-bar"), "the selection bar", timeout: 120)
        shot("side by side")
        say("full-height head \(head.frame.height)")
        XCTAssertGreaterThan(head.frame.height, Self.headMost, "a full-height tile keeps its head")
    }

    /// Four tab groups, so four tiles really show: half-width and short, the condensed slim head.
    func testFourTilesAreSlimAndCondensed() throws {
        launch(arrangement: "four", then: "select=4,reveal", before: "opentab=today,opentab=prayer,opentab=page:search,")
        let bar = require(any("selection-bar"), "the selection bar", timeout: 120)
        let head = require(any("reader.head"), "the Bible's head")
        Thread.sleep(forTimeInterval: 1)
        shot("four tiles")
        say("four tiles: head \(head.frame.height) wide \(head.frame.width) bar \(bar.frame.height)")
        XCTAssertLessThan(head.frame.width, 760, "a tile that's half the window")
        XCTAssertLessThanOrEqual(bar.frame.height, 60, "a half-width bar falls through the shorter rows and stays one row")
        XCTAssertTrue(bar.buttons["selection-more"].firstMatch.exists, "More on the bar")
        XCTAssertGreaterThan(head.buttons.count, 2, "the head keeps its buttons")
        // Back to writing's short face in a condensed slim head, the same name for VoiceOver.
        require(any("sermonButton"), "Sermon").tap()
        require(any("saveAndClose"), "Done", timeout: 40).tap()
        let back = require(any("sermonReaderBarWrite"), "Back to writing in the head")
        say("short back to writing \(back.frame.width) \(back.label)")
        XCTAssertLessThanOrEqual(back.frame.width, 90, "a word, in a condensed head")
        XCTAssertTrue(back.label.localizedCaseInsensitiveContains("writ"), "its name is the whole name")
    }

    /// Lane xref-popup (the author, 2026-11-27: "It should say Lamentations 5:22 … regardless of the
    /// shrink"): four tiles, upright, so the Bible's tile is about the narrowest he makes it; the bar is
    /// still one row and names the book.
    func testANarrowTileStillNamesTheVerse() throws {
        launch(arrangement: "four", then: "select=4,reveal", before: "opentab=today,opentab=prayer,opentab=page:search,")
        XCUIDevice.shared.orientation = .portrait
        let bar = require(any("selection-bar"), "the selection bar", timeout: 120)
        let head = require(any("reader.head"), "the Bible's head")
        Thread.sleep(forTimeInterval: 1.5)
        let reference = require(any("selection-reference"), "the verses named on the bar")
        shot("a narrow tile's bar")
        say("narrow: tile \(head.frame.width) bar \(bar.frame.height) reference \(reference.frame.width) \(reference.label)")
        XCTAssertLessThan(head.frame.width, 560, "a tile half the upright window")
        XCTAssertEqual(reference.label, "Isaiah 53:4")
        XCTAssertGreaterThanOrEqual(reference.frame.width, 70, "the book drawn, not 53:4 alone")
        XCTAssertGreaterThanOrEqual(reference.frame.minY, bar.frame.minY - 1, "on the bar's row")
        XCTAssertLessThanOrEqual(reference.frame.maxY, bar.frame.maxY + 1, "on the bar's row")
        XCTAssertTrue(bar.buttons["selection-more"].firstMatch.exists, "More on the bar")
    }

    /// A real sermon: its main passage and citations keep their room, and Done and Page only stay on the screen.
    func testARealSermonRow() throws {
        launch(arrangement: "twoStacked", then: "sermon-demo,sermon=first,sermon-cite=John 3:16,sermon-cite=Psalm 23:1,sermon-cite=Isaiah 53:4")
        require(any("sermonReaderBarWrite"), "Back to writing in the head", timeout: 60).tap()
        let head = require(any("box.head"), "the sermon's head", timeout: 40)
        let done = require(any("saveAndClose"), "Done")
        Thread.sleep(forTimeInterval: 1)
        let window = app.windows.firstMatch.frame
        let page = require(any("pageOnly"), "Page only")
        shot("a real sermon's row")
        let passages = any("This sermon's passages").firstMatch
        say("sermon row: head \(head.frame.height) done \(done.frame.maxX) page only \(page.frame.maxX) window \(window.maxX) passages \(passages.exists ? passages.frame.width : -1)")
        XCTAssertLessThanOrEqual(head.frame.height, Self.sermonHeadMost, "one row")
        XCTAssertLessThanOrEqual(done.frame.maxX, window.maxX, "Done on the screen")
        XCTAssertLessThanOrEqual(page.frame.maxX, window.maxX, "Page only on the screen")
        XCTAssertGreaterThanOrEqual(passages.frame.width, 300, "the passages' room")
        for name in ["John 3:16", "Isaiah 53:4"] {
            XCTAssertTrue(app.buttons[name].firstMatch.exists, "\(name) cited on the row")
        }
    }

    /// Typing in Go to & cite with the tile slim: the keyboard's coming up doesn't rebuild the field.
    func testGoToKeepsItsFocus() throws {
        launch(arrangement: "twoStacked")
        require(any("sermonButton"), "Sermon").tap()
        let field = require(any("sermonGoTo"), "Go to & cite", timeout: 40).firstMatch
        field.tap()
        field.typeText("Jo")
        Thread.sleep(forTimeInterval: 1.5)
        field.typeText("hn")
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(field.value(forKey: "hasKeyboardFocus") as? Bool, true, "the field keeps the focus")
        XCTAssertTrue((field.value as? String ?? "").contains("John"), "what was typed is all there")
    }

    func testUprightAndBackDoesNotHang() throws {
        launch(arrangement: "twoStacked", then: "select=4,reveal")
        require(any("selection-bar"), "the selection bar", timeout: 120)
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 2)
        require(any("reader.head"), "the head upright", timeout: 10)
        shot("upright")
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 2)
        require(any("selection-bar"), "the bar in landscape again", timeout: 10)
    }
}
