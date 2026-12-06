import XCTest

/// Driver runs on Mac, iPad wide/narrow and both orientations, and iPhone at 402 pt.
/// Each run names its own scratch study; no real notes or preferences are used.
final class LeavesUITests: XCTestCase {
    var app: XCUIApplication!
    var dump: URL!
    override func tearDown() { app?.terminate(); super.tearDown() }

    func launch() throws {
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["WOL_QA_STORE"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_WOL_QA_STORE"], "Name the scratch-store root")
        app = XCUIApplication()
        let store = root + "-n3-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        dump = URL(fileURLWithPath: store).appending(path: "leaf-page.json")
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_PAGE_WRITING_DUMP"] = dump.path
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "wait,select=2,reveal"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_FINGER_IS_PENCIL"] = "1"
        app.launchArguments += ["-besideOpen", "NO"]
        app.launch()
    }

    func testMakeWriteFoldRemoveAndRestoreLeafThroughTheExistingBox() throws {
        try launch()
        let more = app.buttons["selection-more"]
        if more.waitForExistence(timeout: 120) { more.tap() }
        let add = app.buttons["newLeafAfterSelection"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "New Leaf After in the selection's More menu")
        add.tap()
        let done = app.buttons["saveAndClose"]
        XCTAssertTrue(done.waitForExistence(timeout: 15), "the existing drawing box")
        let pages = app.buttons["leaf.pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 8)); pages.tap()
        let newPage = app.buttons["New Page"]
        XCTAssertTrue(newPage.waitForExistence(timeout: 8)); newPage.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        done.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10))
        let deadline = Date().addingTimeInterval(15)
        var leaf: [String: Any]?
        repeat {
            if let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                leaf = (json["rooms"] as? [[String: Any]])?.first { $0["leaf_id"] != nil }
            }
            if leaf != nil { break }; RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        var row = try XCTUnwrap(leaf)
        let frame = try XCTUnwrap(row["frame"] as? [Double])
        XCTAssertEqual(frame.count, 4)
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func point(_ x: Double, _ y: Double) -> XCUICoordinate { screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
        point(frame[0] + 20, frame[1] + 50).press(forDuration: 0.05, thenDragTo: point(frame[0] + 140, frame[1] + 52))
        row = try leafRow { ($0["strokes"] as? Int ?? 0) > 0 }
        XCTAssertNotNil((row["page_id"] as? String).flatMap(UUID.init(uuidString:)))
        XCTAssertGreaterThan(row["inkWidth"] as? Double ?? 0, 1, "the line kept its width")
        let fold = try XCTUnwrap(row["leafFold"] as? [Double])
        XCTAssertEqual(fold.count, 4)
        screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: fold[0] + fold[2] / 2, dy: fold[1] + fold[3] / 2)).tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 8))
        row = try leafRow { $0["folded"] as? Bool == true }
        XCTAssertEqual(row["strokes"] as? Int, 1)
        let menu = try XCTUnwrap(row["leafMenu"] as? [Double])
        point(menu[0] + menu[2] / 2, menu[1] + menu[3] / 2).tap()
        let remove = app.buttons["Remove Leaf"]
        XCTAssertTrue(remove.waitForExistence(timeout: 6)); remove.tap()
        let removed = app.buttons["leaves.removed"]
        XCTAssertTrue(removed.waitForExistence(timeout: 8))
        XCTAssertEqual(removed.label, "Removed (1)", "the chapter observes its first removed leaf")
        removed.tap()
        let restore = app.buttons["Restore Leaf after 2"]
        XCTAssertTrue(restore.waitForExistence(timeout: 6)); restore.tap()
        row = try leafRow { $0["strokes"] as? Int == 1 }
        XCTAssertGreaterThan(row["inkWidth"] as? Double ?? 0, 1)
        XCTAssertTrue(removed.waitForNonExistence(timeout: 8), "restoring the last leaf removes the chapter's Removed control")
    }

    func leafRow(_ predicate: ([String: Any]) -> Bool) throws -> [String: Any] {
        let end = Date().addingTimeInterval(15)
        repeat {
            if let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let row = (json["rooms"] as? [[String: Any]])?.first(where: { $0["leaf_id"] != nil && predicate($0) }) { return row }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        XCTFail("The leaf's expected bounds and writing did not appear")
        return [:]
    }
}
