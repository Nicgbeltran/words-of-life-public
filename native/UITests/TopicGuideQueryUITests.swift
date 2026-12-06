import XCTest

/// Runs the real query task and foot bar against deterministic synthetic notes, without reference data.
/// Fails on old GuidePage: a completed second query clears the retained common tick and a custom title.
final class TopicGuideQueryUITests: XCTestCase {
    func testQueryPrunesTicksFollowsSuggestedTitleAndSaveKeepsTicks() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Scratch simulator only")
        #else
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a fresh scratch folder; Debug build required")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_GUIDE_QUERY_FIXTURE"] = "1"
        app.launchEnvironment["WOL_DEMO"] = "guide-query-fixture,library=guide:firsttheme"
        app.launchEnvironment["WOL_WINDOW"] = "820x1180"
        app.launchArguments = ["-readingTabs.tiles", "", "-besideOpen", "NO"]
        app.launch()
        defer { app.terminate() }
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let first = app.buttons["guide.pick.note:qa-guide-first"]
        let common = app.buttons["guide.pick.note:qa-guide-common"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        first.tap(); common.tap()
        let title = app.textFields["guide.title"]
        XCTAssertEqual(title.value as? String, "Firsttheme")
        // The results are shown when the first theme's own note leaves (secondtheme) or comes back (firsttheme).
        func query(_ text: String, firstShown: Bool) {
            let field = app.textFields["guide.query"]
            focus(field)
            field.typeKey("a", modifierFlags: .command); field.typeText(text + "\n")
            let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == %@", NSNumber(value: firstShown)), object: first)
            XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 10), .completed, "the results for \(text)")
        }
        query("secondtheme", firstShown: false)
        XCTAssertFalse(first.exists)
        XCTAssertTrue(common.isSelected, "the common tick must survive the query; old code cleared all ticks")
        XCTAssertEqual(title.value as? String, "Secondtheme")
        focus(title)
        title.typeKey("a", modifierFlags: .command); title.typeText("My custom title")
        query("firsttheme", firstShown: true)
        XCTAssertEqual(title.value as? String, "My custom title", "old code overwrote this with Firsttheme")
        XCTAssertTrue(common.isSelected)
        XCTAssertFalse(first.isSelected)
        app.buttons["guide.save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["guide.saved"].waitForExistence(timeout: 8))
        XCTAssertTrue(common.isSelected, "Save keeps the ticks; old code cleared them")
        #endif
    }

    private func focus(_ field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertTrue(field.isHittable)
        // The first simulator tap can be dropped. Wait for this field's focus, not just
        // a visible keyboard, before sending Select All or any text to it.
        for _ in 0..<2 {
            field.tap()
            let focused = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (field.value(forKey: "hasKeyboardFocus") as? Bool) == true
            }, object: field)
            if XCTWaiter.wait(for: [focused], timeout: 4) == .completed { return }
        }
        XCTFail("\(field.identifier) did not take keyboard focus after tapping")
    }
}
