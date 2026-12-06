import XCTest

/// Lane daily-plain (W1-41, W1-22, W1-42, W1-53): Today's chips, Ready for Sunday and a plan's Add 30
/// days, on a fresh copy of the QA store. Never a real study.
private enum TodayChips { static let all = ["read", "pray", "review"] }

final class DailyPlainUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = .light
        super.tearDown()
    }

    private func launch(_ name: String, steps: String, textSize: String? = nil) throws -> (XCUIApplication, String) {
        let env = ProcessInfo.processInfo.environment
        guard let source = env["WOL_QA_STORE"] else { throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE") }
        let store = source + "-daily-plain-" + name
        try? FileManager.default.removeItem(atPath: store)
        try FileManager.default.copyItem(atPath: source, toPath: store)
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = steps
        app.launchEnvironment["WOL_PRAYER_ZONE"] = "UTC"
        app.launchArguments += ["-besideOpen", "NO", "-unsavedNote:" + store, ""]
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        return (app, store)
    }

    private func shot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// The room between the iPhone's bar and its tab bar, where something can be seen and tapped.
    private func room(_ app: XCUIApplication) -> (top: CGFloat, bottom: CGFloat) {
        let bar = app.navigationBars.firstMatch
        let tabs = app.tabBars.firstMatch
        return (bar.exists ? bar.frame.maxY : app.windows.firstMatch.frame.minY,
                tabs.exists ? tabs.frame.minY : app.windows.firstMatch.frame.maxY)
    }

    /// W1-41: Today opens with its Read / Pray / Review chips below the bar, where a tap reaches
    /// them, in both appearances and at a large text size. On the iPhone it opened scrolled to the
    /// date, with the chips under the bar and a tap on one going to the bar (2026-11-01).
    func testTodayOpensWithItsChipsBelowTheBar() throws {
        for (look, size) in [(XCUIDevice.Appearance.light, nil), (.dark, "UICTContentSizeCategoryAccessibilityL")] as [(XCUIDevice.Appearance, String?)] {
            XCUIDevice.shared.appearance = look
            let (app, store) = try launch("chips-open", steps: "prayer-fixture,today", textSize: size)
            defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
            let read = app.buttons["Go to Today’s read section"]
            XCTAssertTrue(read.waitForExistence(timeout: 30), "Today's chips must show")
            sleep(2)  // the opening scroll and the title settle
            shot("today-open-\(look == .dark ? "dark-large" : "light")", app)
            let top = room(app).top
            for anchor in TodayChips.all {
                let chip = app.buttons["Go to Today’s \(anchor) section"]
                XCTAssertGreaterThanOrEqual(chip.frame.minY + 1, top, "\(anchor)'s chip (\(chip.frame.minY)) is under the bar (\(top))")
                XCTAssertTrue(chip.isHittable, "\(anchor)'s chip can't be tapped")
            }
            app.terminate()
        }
    }

    /// W1-41: each of Today's chips brings its section onto the screen, below the bar and above the
    /// iPhone's tab bar (the iPad shares the jump); in both appearances and at a large text size.
    func testTodaysChipsBringTheirSectionOnScreen() throws {
        for (look, size) in [(XCUIDevice.Appearance.light, nil), (.dark, "UICTContentSizeCategoryAccessibilityL")] as [(XCUIDevice.Appearance, String?)] {
            XCUIDevice.shared.appearance = look
            let (app, store) = try launch("chips-jump", steps: "prayer-fixture,today", textSize: size)
            defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
            XCTAssertTrue(app.buttons["Go to Today’s pray section"].waitForExistence(timeout: 30), "Today's chips must show")
            let name = look == .dark ? "dark-large" : "light"
            for (anchor, target) in [("pray", app.otherElements["prayer-hand"]), ("review", app.staticTexts["Daily review"].firstMatch),
                                     ("read", app.staticTexts["Where you left off"].firstMatch)] {
                // The chips scroll with the page: back to the top for each, as he would.
                let chip = app.buttons["Go to Today’s \(anchor) section"]
                for _ in 0..<12 where !(chip.exists && chip.isHittable && chip.frame.minY >= room(app).top) { app.swipeDown() }
                XCTAssertTrue(chip.isHittable, "\(anchor)'s chip can't be reached")
                chip.tap()
                XCTAssertTrue(target.waitForExistence(timeout: 10), "\(anchor)'s section")
                sleep(2)  // the scroll and the title settle
                shot("today-\(anchor)-\(name)", app)
                let (top, bottom) = room(app)
                XCTAssertGreaterThanOrEqual(target.frame.minY + 1, top, "\(anchor): its section's top (\(target.frame.minY)) is under the bar (\(top))")
                XCTAssertLessThanOrEqual(target.frame.minY, bottom - 60, "\(anchor): its section (\(target.frame.minY)) isn't on the screen above the tab bar (\(bottom))")
                // Scrolled away again before the next chip.
                app.swipeUp(); app.swipeUp()
            }
            app.terminate()
        }
    }

    /// Lane old-findings: each square of Today's Bible map says which chapter it is and opens that
    /// chapter. The squares (8 points) had no label or identifier, so a walk's "opens the next
    /// chapter" could never be checked.
    func testABibleMapSquareSaysItsChapterAndOpensIt() throws {
        let (app, store) = try launch("bible-map", steps: "today")
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        XCTAssertTrue(app.buttons["Go to Today’s read section"].waitForExistence(timeout: 30), "Today must open")
        // The map's door is at the foot of the Reading card.
        let door = app.buttons["Bible map"]
        var swipes = 0
        while !(door.exists && door.isHittable) && swipes < 12 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(door.waitForExistence(timeout: 10), "The Reading card must offer the Bible map")
        door.tap()
        let cell = app.buttons["bibleMap.Micah.6"]
        XCTAssertTrue(cell.waitForExistence(timeout: 20), "The Bible map's squares must say which chapter they are")
        XCTAssertTrue(cell.label.hasPrefix("Micah 6"), cell.label)
        // Half a screen at a time: the square is 8 points tall.
        swipes = 0
        while !cell.isHittable && swipes < 20 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
            swipes += 1
        }
        XCTAssertTrue(cell.isHittable, "Micah 6's square can't be reached")
        shot("bible-map-micah-6", app)
        cell.tap()
        XCTAssertTrue(app.buttons["Micah 6. Go to a passage"].waitForExistence(timeout: 20), "Micah 6's square must open Micah 6")
    }

    /// W1-53: Ready for Sunday says where the daily backup stands, without claiming more than it checked.
    func testReadyForSundayHasABackupsLine() throws {
        let (app, store) = try launch("readiness", steps: "readiness")
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        let line = app.otherElements["readiness-backups"]
        XCTAssertTrue(app.staticTexts["NASB95 is on this \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")"].waitForExistence(timeout: 30), "Ready for Sunday must open")
        var swipes = 0  // below the library's lines when the simulator has no library files
        while !line.exists && swipes < 8 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(line.waitForExistence(timeout: 5), "Ready for Sunday must have a Backups line")
        let words = line.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        shot("ready-for-sunday-backups", app)
        XCTAssertTrue(words.contains("backup"), "The line must speak of the daily backup: \(words)")
        XCTAssertFalse(words.contains("iCloud syncs"), "This copy doesn't sync, so it must not say iCloud syncs: \(words)")
    }

    /// Lane old-findings: a saved layout's row in Ready for Sunday has a ⋯ menu, named for its row,
    /// holding what was only under a long press (Rename…, Remove, Save This Window’s Layout as): the
    /// row showed Use alone.
    func testASavedLayoutsRowHasItsCommandsUnderItsOwnMenu() throws {
        // The iPad, where Ready for Sunday is a tab and Save Layout…'s prompt opens over it.
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Layouts are saved from the iPad's or the Mac's Ready for Sunday here") }
        let (app, store) = try launch("layout-menu", steps: "readiness")
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        XCTAssertTrue(app.staticTexts["NASB95 is on this iPad"].waitForExistence(timeout: 30), "Ready for Sunday must open")
        // A layout to have a row for: saved by name from the page itself.
        let save = app.buttons["Save Layout…"]
        var swipes = 0
        while !(save.exists && save.isHittable) && swipes < 12 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(save.waitForExistence(timeout: 10), "Ready for Sunday's Layouts must offer Save Layout…")
        save.tap()
        let name = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Name' OR label == 'Name'")).firstMatch
        if !name.waitForExistence(timeout: 5) { save.tap() }
        XCTAssertTrue(name.waitForExistence(timeout: 10), "Save Layout… must ask for a name")
        name.tap()
        name.typeText("Sunday desk")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10), "the name's prompt must close")
        // Its row's own menu, named for the row.
        let menu = app.buttons["Layout Sunday desk actions"]
        swipes = 0
        while !(menu.exists && menu.isHittable) && swipes < 6 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "the layout's row must have a ⋯ menu named for it")
        XCTAssertEqual(menu.identifier, "readiness.layoutMenu")
        shot("ready-for-sunday-layout-row", app)
        menu.tap()
        let rename = app.buttons["Rename…"].firstMatch
        if !rename.waitForExistence(timeout: 4) { menu.tap() }
        XCTAssertTrue(rename.waitForExistence(timeout: 8), "the row's menu must hold Rename…")
        XCTAssertTrue(app.buttons["Remove"].firstMatch.exists, "and Remove")
        shot("ready-for-sunday-layout-menu", app)
        rename.tap()
        XCTAssertTrue(app.staticTexts["Rename the layout"].waitForExistence(timeout: 8), "Rename… must ask for the new name")
    }

    /// W1-42: Add 30 days says what it does to the pace before doing it, and Cancel changes nothing.
    func testAddThirtyDaysShowsThePaceFirst() throws {
        let (app, store) = try launch("pace", steps: "booksplan=Romans,10,today")
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        let add = app.buttons["plan-add-days"]
        var swipes = 0
        while !(add.exists && add.isHittable) && swipes < 8 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(add.waitForExistence(timeout: 20), "A books plan must offer Add 30 days")
        let before = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'days left'")).firstMatch.label
        add.tap()
        let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'With 30 more days'")).firstMatch
        if !message.waitForExistence(timeout: 3) { add.tap() }
        XCTAssertTrue(message.waitForExistence(timeout: 8), "The preview must show the pace with 30 more days")
        XCTAssertTrue(message.label.contains("a day"), message.label)
        XCTAssertTrue(message.label.contains("nothing is marked read"), message.label)
        shot("plan-pace-preview", app)
        // The iPhone's dialog has Cancel; the iPad's is a popover that a tap outside puts away.
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists { cancel.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.95)).tap() }
        XCTAssertTrue(message.waitForNonExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'days left'")).firstMatch.label, before, "Cancel changes nothing")
    }
}
