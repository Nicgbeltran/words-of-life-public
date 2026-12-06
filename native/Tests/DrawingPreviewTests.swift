import XCTest

/// Note cards show the top of what's written, at a size you can read (idea 57 of
/// docs/newcomer-walkthrough.md), and tags typed in the field become tags as said (idea 7).
@MainActor
final class DrawingPreviewTests: XCTestCase {
    typealias Stroke = DrawingData.Stroke

    func line(_ x0: Double, _ x1: Double, y: Double, size: Double = 4) -> Stroke {
        Stroke(tool: "pen", color: "ink", size: size, points: [[x0, y, 0.5], [x1, y, 0.5]])
    }

    /// A long sermon page: the card shows its heading at the top, as wide as the writing, and says
    /// the writing goes on.
    func testALongPageShowsTheTopOfWhatsWritten() {
        let strokes = [line(100, 800, y: 120)] + (0..<60).map { line(100, 900, y: 200 + Double($0) * 40) }
        let d = DrawingData(height: 3000, paper: "lined", strokes: strokes)
        let p = DrawingPreview(d)
        XCTAssertEqual(p.region.minX, 100 - 2 - DrawingPreview.margin, accuracy: 0.01)
        XCTAssertEqual(p.region.maxX, 900 + 2 + DrawingPreview.margin, accuracy: 0.01)
        XCTAssertEqual(p.region.minY, 120 - 2 - DrawingPreview.margin, accuracy: 0.01)
        XCTAssertEqual(p.region.height, p.region.width * DrawingPreview.tallest, accuracy: 0.01, "a strip, not the page")
        XCTAssertTrue(p.more)
        // Only the strokes in the strip are kept to draw.
        XCTAssertLessThan(p.data.strokes.count, 12)
        XCTAssertEqual(p.data.strokes.first, strokes.first)
    }

    /// A few words: the whole of them, not blown up past half a page's width, and nothing more below.
    func testAShortNoteIsShownWhole() {
        let d = DrawingData(height: 1400, paper: "plain", strokes: [line(600, 700, y: 300), line(600, 680, y: 340)])
        let p = DrawingPreview(d)
        XCTAssertEqual(p.region.width, DrawingPreview.narrowest, accuracy: 0.01)
        XCTAssertEqual(p.region.midX, 650, accuracy: 0.01)
        XCTAssertFalse(p.more)
        XCTAssertGreaterThanOrEqual(p.region.height, p.region.width * DrawingPreview.shortest - 0.01)
        XCTAssertEqual(p.data.strokes.count, 2)
        // Near the page's edge it's moved in rather than run off it.
        let edge = DrawingPreview(DrawingData(height: 1400, paper: "plain", strokes: [line(950, 990, y: 300)]))
        XCTAssertEqual(edge.region.maxX, 1000, accuracy: 0.01)
        XCTAssertEqual(edge.region.width, DrawingPreview.narrowest, accuracy: 0.01)
    }

    /// Words pasted or typed onto the page count as writing.
    func testTextBoxesCountAsWriting() {
        let box = DrawingData.Text(x: 100, y: 500, width: 600, size: 28, color: "ink", text: "Held by God")
        let p = DrawingPreview(DrawingData(height: 2000, paper: "plain", strokes: [], texts: [box]))
        XCTAssertEqual(p.region.minY, DrawingTexts.box(box).minY - DrawingPreview.margin, accuracy: 0.5)
        XCTAssertEqual(DrawingTexts.box(box).minY, 500 - box.padding, accuracy: 0.01, "the box with its padding")
        XCTAssertEqual(p.data.texts, [box])
        XCTAssertFalse(p.more)
    }

    /// Nothing written: the top of the page, and a drawing worked out once.
    func testABlankPageAndTheKeptPreview() {
        let blank = DrawingPreview(DrawingData(height: 1400, paper: "lined", strokes: []))
        XCTAssertEqual(blank.region, CGRect(x: 0, y: 0, width: 1000, height: 1000 * DrawingPreview.tallest))
        XCTAssertFalse(blank.more)
        var loads = 0
        let uid = "preview-test-\(UUID().uuidString)"
        let d = DrawingData(height: 1400, paper: "plain", strokes: [line(100, 300, y: 100)])
        XCTAssertNil(DrawingPreview.of(uid) { loads += 1; return nil }, "not here yet")
        XCTAssertNotNil(DrawingPreview.of(uid) { loads += 1; return d })
        XCTAssertNotNil(DrawingPreview.of(uid) { loads += 1; return d })
        XCTAssertEqual(loads, 2, "asked again while missing, then kept")
    }

    func testTagsTypedInTheField() {
        XCTAssertEqual(TagEntry.names(in: "assurance, #hope ,  adoption  of  sons,,Hope"), ["assurance", "hope", "adoption of sons"])
        XCTAssertEqual(TagEntry.names(in: " , # "), [])
        XCTAssertEqual(TagEntry.others(["Hope", "assurance", "Adoption"], on: ["hope"]), ["Adoption", "assurance"])
    }
}
