import CoreGraphics
import XCTest

/// The iPad's Zoom Window box as you write (WritingStrip; the newcomer walkthrough's idea 18): on
/// along the line past the marked edge, to the next line at the line's end, Next line by whole lines.
final class WritingStripTests: XCTestCase {
    let page = CGSize(width: 1000, height: 800)

    func testMovesOnPastTheEdgeAndWrapsAtTheLinesEnd() throws {
        let box = CGRect(x: 40, y: 80, width: 300, height: 80)
        XCTAssertNil(WritingStrip.after(reach: 250, box: box, page: page), "short of the edge (40 + 0.72 × 300 = 256): stays")
        let on = try XCTUnwrap(WritingStrip.after(reach: 300, box: box, page: page))
        XCTAssertEqual(on.minX, 216, accuracy: 0.001, "the writing ends up just before the edge")
        XCTAssertEqual(on.minY, 80)
        XCTAssertEqual(WritingStrip.after(reach: 990, box: CGRect(x: 600, y: 80, width: 300, height: 80), page: page)?.minX, 700,
                       "no further than the page's edge")
        let wrapped = try XCTUnwrap(WritingStrip.after(reach: 950, box: CGRect(x: 700, y: 80, width: 300, height: 80), page: page))
        XCTAssertEqual([wrapped.minX, wrapped.minY], [40, 160], "at the line's end: the next line, down the box's two lines")
    }

    func testNextLineGoesDownByWholeLines() {
        XCTAssertEqual(WritingStrip.nextLine(CGRect(x: 300, y: 40, width: 300, height: 50)).origin, CGPoint(x: 40, y: 80))
        XCTAssertEqual(WritingStrip.nextLine(CGRect(x: 300, y: 40, width: 300, height: 130)).origin, CGPoint(x: 40, y: 160))
        XCTAssertEqual(WritingStrip.nextLine(CGRect(x: 300, y: 40, width: 300, height: 10)).origin.y, 80, "at least one line")
    }
}
