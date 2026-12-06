import XCTest

/// Research's return chain (W1-11), by touch on the iPhone and the iPad: a Scripture reference in a
/// dictionary article (ISBE's "Darius" cites "Da 6:1", the tour's case) previews like any other, and Back from a verse
/// opened from Search's results returns to the results. A control is queried after every step
/// (docs/ipad-reliability.md).
///
/// On a scratch store with Scripture (`TEST_RUNNER_WOL_QA_STORE`, a fresh copy for each run) and the
/// reference files (`TEST_RUNNER_WOL_REFERENCE_DIR`: library.sqlite3 for ISBE). The app writes where
/// each reference is drawn (`WOL_PASSAGE_TARGETS`, a debug hook): a link in selectable text has no
/// frame for XCUITest. Screenshots of each step are attached.
final class ResearchReturnUITests: XCTestCase {
    private var app: XCUIApplication!
    private var targets: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        guard let reference = env["WOL_REFERENCE_DIR"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_REFERENCE_DIR to a folder holding library.sqlite3")
        }
        XCUIDevice.shared.turnToPortrait()
        targets = URL(fileURLWithPath: store).appendingPathComponent("passage-targets.json")
        try? FileManager.default.removeItem(at: targets)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_PASSAGE_TARGETS"] = targets.path
        app.launchEnvironment["WOL_REFERENCE_DIR"] = reference
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchArguments += ["-fontSize", "18", "-besideOpen", "NO"]
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private var previewOpen: XCUIElement { app.buttons["passage.preview.open"] }

    /// Where a reference (its link's URL starting so) is drawn now, scrolling the page on until it is.
    private func reference(_ prefix: String) -> XCUICoordinate? {
        let window = app.windows.firstMatch
        for attempt in 0..<12 {
            let shown = window.frame
            for _ in 0..<8 {
                if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [[Double]]].self, from: data) {
                    for (url, all) in points where url.hasPrefix(prefix) {
                        for xy in all where xy.count == 2 {
                            let p = CGPoint(x: xy[0], y: xy[1])
                            if p.y > shown.height * 0.15, p.y < shown.height * 0.92, p.x > 0, p.x < shown.width {
                                return window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
                            }
                        }
                    }
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
            guard attempt < 11 else { break }
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        }
        shot("no \(prefix) on screen")
        return nil
    }

    func testAReferenceInADictionaryArticlePreviews() throws {
        // ISBE's "Darius" (library.sqlite3's article 2518) cites "Da 6:1" (the 2026-10-21 tour's case).
        app.launchEnvironment["WOL_DEMO"] = "library=article:2518"
        app.launch()
        XCTAssertTrue(app.staticTexts["Darius"].firstMatch.waitForExistence(timeout: 30), "ISBE's Darius didn't open")
        shot("ISBE Darius open")
        let at = try XCTUnwrap(reference("wol-passage://open?book=Daniel&chapter=6&verse=1"), "the article's Da 6:1 isn't drawn as a link")
        var previewed = false
        for _ in 0..<3 where !previewed {
            at.tap()
            previewed = previewOpen.waitForExistence(timeout: 4)
        }
        shot("after tapping Da 6:1")
        XCTAssertTrue(previewed, "a tap on the article's Da 6:1 showed no preview")
        XCTAssertTrue(app.buttons["Daniel 6:1"].exists, "the preview isn't of Daniel 6:1")
    }

    func testBackFromAVerseOpenedFromSearchReturnsToTheResults() throws {
        app.launchEnvironment["WOL_DEMO"] = "search=propitiation"
        app.launch()
        let count = app.descendants(matching: .any)["search.count"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 30), "Search's results didn't show")
        // The verses come after his notes and the commentaries: scrolled to.
        let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Romans 3:25")).firstMatch
        let window = app.windows.firstMatch
        for _ in 0..<8 where !(hit.exists && hit.isHittable) {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        }
        XCTAssertTrue(hit.waitForExistence(timeout: 5) && hit.isHittable, "no Romans 3:25 among the results for “propitiation”")
        shot("results for propitiation")
        hit.tap()
        XCTAssertTrue(app.buttons["Romans 3. Go to a passage"].waitForExistence(timeout: 10), "the hit didn't open Romans 3")
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Back to")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no Back after opening the hit")
        shot("Romans 3:25 open, with \(back.label)")
        back.tap()
        XCTAssertTrue(count.waitForExistence(timeout: 8) && count.isHittable, "Back didn't return to Search's results")
        shot("after Back")
    }
}
