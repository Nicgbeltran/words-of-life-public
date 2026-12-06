import XCTest
import SQLite3
import UIKit

/// Same class on iPad portrait/landscape and iPhone (402 pt). Synthetic font outlines only.
final class HandwritingFindingUITests: XCTestCase {
    // Record the runner's contract, not just the app version: test-without-building can pair
    // a newer app with an older installed runner. This activity is visible in each xcresult test.
    static let evidenceContract = "N6 UI runner: scoped All; coordinate reference tap; portrait phone"
    var app: XCUIApplication!
    var scratch: URL?
    override func setUpWithError() throws {
        guard ReleaseGate.isOn("WOL_HANDWRITING_FINDING") else { throw ReleaseGate.skip("Set TEST_RUNNER_WOL_HANDWRITING_FINDING=1") }
        try ReleaseGate.requireIPadStack()
        XCUIDevice.shared.turnToPortrait()
        XCTContext.runActivity(named: Self.evidenceContract) { activity in
            let receipt = XCTAttachment(string: Self.evidenceContract)
            receipt.name = "N6 UI runner contract"; receipt.lifetime = .keepAlways
            activity.add(receipt)
        }
    }
    override func tearDown() {
        app?.terminate(); XCUIDevice.shared.turnToPortrait()
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
        super.tearDown()
    }
    func launch() throws {
        guard let root = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("Name a scratch study with Romans 8 in TEST_RUNNER_WOL_QA_STORE") }
        guard !root.contains("Library/Application Support/Words of Life/Native") else { throw ReleaseGate.skip("Use a scratch study, never the real one") }
        let folder = FileManager.default.temporaryDirectory.appending(path: "n6-ui-" + UUID().uuidString)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: root), to: folder)
        scratch = folder
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = folder.path
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "handwritingFinding"
        app.launchArguments += ["-besideOpen", "NO"]
        app.launch()
        // A fresh simulator can answer before its window exists (an iPhone run once found none here).
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20), "the app's window")
        let width = app.windows.firstMatch.frame.width
        if UIDevice.current.userInterfaceIdiom == .phone { XCTAssertEqual(width, 402, accuracy: 1, "run the phone lane at the specified 402 pt") }
    }
    func testSearchAllFilterOpenAndCorrect() throws {
        try launch()
        let field = app.textFields["search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 90))
        let result = app.buttons["handwriting.result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 90), "Vision reads the font strokes across separate lifts")
        let all = app.buttons["handwriting.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 10)); all.tap()
        // Search remains in the hierarchy behind this sheet. Only All's rows answer its filter.
        let allResults = app.descendants(matching: .any).matching(identifier: "handwriting.allResults").firstMatch
        XCTAssertTrue(allResults.waitForExistence(timeout: 10))
        let filter = allResults.descendants(matching: .any).matching(identifier: "handwriting.filter").firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        XCTAssertTrue(allResults.buttons["handwriting.result"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["handwriting.saveCorrection"].exists, "All must not also invoke Correct")
        // Each menu remains usable after the results refresh, including an empty filter.
        for name in ["On the text", "Margins", "Rooms", "Sermons"] {
            filter.tap(); app.buttons[name].tap()
            let emptyCount = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "All 0"),
                object: allResults.staticTexts["handwriting.count"])
            XCTAssertEqual(XCTWaiter.wait(for: [emptyCount], timeout: 10), .completed)
            XCTAssertTrue(allResults.buttons["handwriting.result"].firstMatch.waitForNonExistence(timeout: 10))
            XCTAssertFalse(allResults.buttons["handwriting.correct"].exists)
            XCTAssertTrue(filter.isHittable, "All must stay open when its list changes")
        }
        filter.tap()
        app.buttons["Leaves"].tap()
        XCTAssertTrue(allResults.buttons["handwriting.result"].firstMatch.waitForExistence(timeout: 10))
        allResults.buttons["handwriting.correct"].firstMatch.tap()
        let editor = app.textViews["handwriting.correctionText"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["handwriting.confirmLink"].exists, "Correct must not invoke a reference action")
        editor.tap(); editor.typeText(" corrected")
        app.buttons["handwriting.saveCorrection"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        XCTAssertTrue(allResults.buttons["handwriting.result"].firstMatch.waitForExistence(timeout: 10))
        allResults.buttons["handwriting.result"].firstMatch.tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 15), "the existing leaf editor opens at the result")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "N6 found writing"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10))
    }
    func testReferenceDenialHidesItsOffer() throws {
        try launch()
        let field = app.textFields["search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 90)); field.tap()
        let current = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + "Lev\n")
        let reference = app.buttons["handwriting.reference"].firstMatch
        XCTAssertTrue(reference.waitForExistence(timeout: 90)); reference.tap()
        let deny = app.buttons["handwriting.notReference"]
        XCTAssertTrue(deny.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["handwriting.saveCorrection"].exists, "Reference must not also invoke Correct")
        deny.tap()
        XCTAssertTrue(deny.waitForNonExistence(timeout: 10))
        XCTAssertTrue(reference.waitForNonExistence(timeout: 10), "the answer persists independently of corrections")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
    }
    func testDottedReferenceOpensFromTheExistingLeafEditor() throws {
        try launch()
        let result = app.buttons["handwriting.result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 90)); result.tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 15))
        let dotted = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "handwriting.dotted.")).firstMatch
        guard dotted.waitForExistence(timeout: 20) else { return XCTFail("a native finger target in the leaf editor") }
        // UIKit's virtual element can activate even when XCUITest has no native hit point for
        // it. Tap its visible ink region by coordinates to exercise the actual finger recognizer.
        let window = app.windows.firstMatch
        let canvas = app.otherElements["handwriting.glow"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        let visible = dotted.frame.intersection(canvas.frame).intersection(window.frame)
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { return XCTFail("the written reference must lie on the visible leaf") }
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: visible.midX - window.frame.minX,
            dy: visible.midY - window.frame.minY)).tap()
        let confirm = app.buttons["handwriting.confirmLink"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 10), "the leaf is still open and usable")
    }
    func testConfirmTwiceMakesOneOrdinaryLink() throws {
        try launch()
        let field = app.textFields["search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 90)); field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (field.value as? String ?? "").count) + "Lev\n")
        let reference = app.buttons["handwriting.reference"].firstMatch
        for _ in 0..<2 {
            XCTAssertTrue(reference.waitForExistence(timeout: 90)); reference.tap()
            let confirm = app.buttons["handwriting.confirmLink"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["handwriting.saveCorrection"].exists, "Reference must open its own confirmation")
            confirm.tap()
            XCTAssertTrue(confirm.waitForNonExistence(timeout: 15))
            XCTAssertTrue(field.waitForExistence(timeout: 10))
        }
        var db: OpaquePointer?, statement: OpaquePointer?
        let path = try XCTUnwrap(scratch).appending(path: "Study.store").path
        XCTAssertEqual(sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM ZPASSAGELINK WHERE ZDELETEDAT IS NULL AND ZFROMBOOK='Romans' AND ZFROMCHAPTER=8 AND ZFROMSTART=28 AND ZTOBOOK='Leviticus' AND ZTOCHAPTER=11 AND ZTOSTART=44", -1, &statement, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(statement, 0), 1)
    }
    func testLandscapeKeepsSearchAndFiltersReachable() throws {
        try launch()
        let result = app.buttons["handwriting.result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 90))
        let canRotate = UIDevice.current.userInterfaceIdiom == .pad
        if canRotate {
            XCTAssertTrue(XCUIDevice.shared.turn(app, to: .landscapeLeft), "the app window must actually reach landscape")
        } else {
            XCTAssertLessThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height,
                "iPhone is portrait-only (project.yml); check Search and filters at 402 pt")
        }
        XCTAssertTrue(app.textFields["search.field"].waitForExistence(timeout: 10))
        app.buttons["handwriting.all"].tap()
        let allResults = app.descendants(matching: .any).matching(identifier: "handwriting.allResults").firstMatch
        XCTAssertTrue(allResults.waitForExistence(timeout: 10))
        let filter = allResults.descendants(matching: .any).matching(identifier: "handwriting.filter").firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        filter.tap(); app.buttons["Leaves"].tap()
        XCTAssertTrue(allResults.buttons["handwriting.result"].firstMatch.waitForExistence(timeout: 10))
        if canRotate { XCTAssertTrue(XCUIDevice.shared.turn(app, to: .portrait), "All stays open through a viewport change") }
        XCTAssertTrue(filter.waitForExistence(timeout: 10)); filter.tap()
        XCTAssertTrue(app.buttons["Rooms"].waitForExistence(timeout: 10))
    }
}
