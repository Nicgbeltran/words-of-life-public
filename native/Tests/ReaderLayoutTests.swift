import XCTest

/// Where the commentary goes (ReaderLayout): by the reader's room, never leaving the text too narrow.
final class ReaderLayoutTests: XCTestCase {
    func testBesideOnlyWhenTheTextKeepsItsWidth() {
        XCTAssertFalse(ReaderLayout.beside(readerWidth: 560))  // iPad Air 13 in portrait, notes beside
        XCTAssertFalse(ReaderLayout.beside(readerWidth: 639))
        XCTAssertTrue(ReaderLayout.beside(readerWidth: 640))
        XCTAssertTrue(ReaderLayout.beside(readerWidth: 900))
    }

    /// The author, 2026-10-19: on the iPad held upright the column goes below the text, as before
    /// tiles, though the Bible's 70% tile (717 points) has room for both by width; turned, it's
    /// beside again by width.
    func testTheIPadUprightPutsTheColumnBelow() {
        XCTAssertTrue(ReaderLayout.beside(readerWidth: 717), "room for both by width")
        XCTAssertTrue(ReaderLayout.below(readerWidth: 717, chosen: false, upright: true), "upright: below")
        XCTAssertFalse(ReaderLayout.below(readerWidth: 956, chosen: false, upright: false), "turned: beside")
        XCTAssertTrue(ReaderLayout.below(readerWidth: 560, chosen: false, upright: false), "no room: below")
        XCTAssertTrue(ReaderLayout.below(readerWidth: 1200, chosen: true), "The Bible and One Below")
    }

    func testWidthBesideIsClampedToTheRoomLeft() {
        XCTAssertEqual(ReaderLayout.besideWidth(chosen: 0, columns: 1, readerWidth: 1200), 350)
        XCTAssertEqual(ReaderLayout.besideWidth(chosen: 0, columns: 2, readerWidth: 1200), 620)
        // A width dragged wide on a big window, then a narrower one: the text keeps 380 points.
        XCTAssertEqual(ReaderLayout.besideWidth(chosen: 960, columns: 1, readerWidth: 900), 520)
        XCTAssertEqual(ReaderLayout.besideWidth(chosen: 0, columns: 2, readerWidth: 700), 320)
        XCTAssertEqual(ReaderLayout.besideWidth(chosen: 100, columns: 1, readerWidth: 900), ReaderLayout.columnMin)
    }

    func testHeightBelowStaysWithinLimits() {
        XCTAssertEqual(ReaderLayout.belowHeight(share: 0, readerHeight: 1000), 450)
        XCTAssertEqual(ReaderLayout.belowHeight(share: 0.9, readerHeight: 1000), 780)  // the text keeps 220
        XCTAssertEqual(ReaderLayout.belowHeight(share: 0.05, readerHeight: 1000), 160)
    }

    /// The Mac's chapter column with something beside the text: room for both at 1440 and 1900
    /// points wide (the notes took all but 620 and the commentary fell below), less in a narrower
    /// window, never under the column's own least.
    func testTheMacsChapterColumnMakesRoomForWhatsBeside() {
        for window in [1440.0, 1900.0] {
            XCTAssertTrue(ReaderLayout.beside(readerWidth: ReaderLayout.macReaderMin(windowWidth: window)))
            XCTAssertEqual(ReaderLayout.besideWidth(chosen: 0, columns: 1, readerWidth: ReaderLayout.macReaderMin(windowWidth: window)), 350)
        }
        XCTAssertEqual(ReaderLayout.macReaderMin(windowWidth: 1100), 578)
        XCTAssertEqual(ReaderLayout.macReaderMin(windowWidth: 800), 380)
        XCTAssertTrue(ReaderLayout.beside(readerWidth: ReaderLayout.macBesideIdeal))
    }

    func testTwoCommentariesTakeTurnsWhenNarrow() {
        XCTAssertTrue(ReaderLayout.sideBySide(2, width: 560))
        XCTAssertFalse(ReaderLayout.sideBySide(2, width: 400))
        XCTAssertFalse(ReaderLayout.sideBySide(1, width: 900))
    }
}
