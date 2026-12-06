import CoreText
import UIKit
import XCTest

/// Add a Book… on the iPad (lane own-books): a PDF with two chapters is read, added, opens in the
/// reader, and is listed under the Library's Yours › Added by me. The system's file picker can't be
/// driven, so a debug step hands the app the file (`WOL_DEMO=ownbook=<path>,ownbook-add`); the read,
/// the check and the add are the app's own. A Debug build on a scratch copy of
/// `TEST_RUNNER_WOL_QA_STORE`, never the real study.
final class OwnBooksUITests: XCTestCase {
    private var app: XCUIApplication!
    private var store: String?

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw ReleaseGate.skip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        guard !base.contains("/Library/Application Support/Words of Life") else { throw ReleaseGate.skip("WOL_QA_STORE is the real study") }
        continueAfterFailure = false
        let copy = base + "-ownbooks-" + UUID().uuidString
        try FileManager.default.copyItem(atPath: base, toPath: copy)
        store = copy
        let pdf = copy + "/own-book-fixture.pdf"
        try Self.makePDF().write(to: URL(fileURLWithPath: pdf))
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = copy
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO"] = "ownbook=\(pdf),ownbook-add"
        app.launchArguments = ["-drawingTypedWordsOpen", "NO", "-readingTabs", "()", "-readingTabs.library", "-1",
                               "-readingTabs.showing", "", "-readingTabs.tiles", "", "-besideOpen", "NO"]
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { alert in alert.label.contains("Keyboard Detected") }
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
    }

    override func tearDown() {
        app?.terminate()
        if let store { try? FileManager.default.removeItem(atPath: store) }
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    /// Two pages, each a chapter in the PDF's own outline, citing Romans and John.
    static func makePDF() throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let pdf = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw NSError(domain: "OwnBooksUITests", code: 1)
        }
        let font = CTFontCreateWithName("Helvetica" as CFString, 13, nil)
        let pages = ["The Grace of God\nThe first chapter tells how Romans 8:28 comforts the believer in every trial, and how John 3:16 shows the love of God.",
                     "The Hope of Glory\nThe second chapter looks to Romans 8:18 and the glory that is to be revealed in us."]
        for text in pages {
            pdf.beginPDFPage(nil)
            let attributed = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attributed), CFRange(location: 0, length: 0),
                                                 CGPath(rect: box.insetBy(dx: 72, dy: 72), transform: nil), nil), pdf)
            pdf.endPDFPage()
        }
        let children: [[String: Any]] = [[kCGPDFOutlineTitle as String: "The Grace of God", kCGPDFOutlineDestination as String: 1],
                                         [kCGPDFOutlineTitle as String: "The Hope of Glory", kCGPDFOutlineDestination as String: 2]]
        CGPDFContextSetOutline(pdf, [kCGPDFOutlineChildren as String: children] as CFDictionary)
        pdf.closePDF()
        return data as Data
    }

    func testAnAddedPDFOpensAndIsListedUnderAddedByMe() throws {
        app.launch()
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .landscapeLeft), "the app didn't turn to landscape")
        // The debug step reads the file, adds it once read, and the book opens in the reader.
        let chapter = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Grace of God")).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 90), "the added book's first chapter shows")
        let reference = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Romans 8:28")).firstMatch
        XCTAssertTrue(reference.waitForExistence(timeout: 20), "its words show, with the reference it cites")
        shot("The added book in the reader")
        XCTAssertEqual(app.state, .runningForeground)

        // The Library, under Yours › Added by me.
        let more = require(any("reader.more"), "the reader's More")
        more.tap()
        var item = app.buttons["Library"].firstMatch
        if !item.waitForExistence(timeout: 4) {
            more.tap()
            item = app.buttons["Library"].firstMatch
        }
        require(item, "More › Library").tap()
        require(any("library.page"), "the Library")
        require(any("facet.status.addedByMe"), "Yours › Added by me", timeout: 20).tap()
        let listed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "added by you")).firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 20), "the book is listed with its tag")
        XCTAssertFalse(any("addBook.stoppedRow").exists, "a book just added isn't a read that stopped")
        shot("Added by me in the Library")
    }

    // MARK: Helpers

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    @discardableResult
    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(what) didn't appear")
        return element
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
