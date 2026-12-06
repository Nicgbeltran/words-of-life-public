import AppKit
import XCTest

/// Lane ink-relayout (2026-10-22): the Mac crashed with a stack overflow when a fresh reader text
/// view's first update already carried ink for its chapter. That update comes before SwiftUI gives
/// the view a width, so the text container was 1 point wide (a glyph a line); placing the ink laid
/// the text out, the vertically resizable text view grew, `setFrameSize` placed the ink again inside
/// TextKit's layout, and so on (Romans 8 nested 7,497 times). The layer's placing never re-enters now,
/// and nothing is placed until the text has a real width.
extension ChapterSpliceTests {
    func testAFreshReaderWithInkOnItsFirstUpdateDoesNotLayOutTheInkOverAndOver() throws {
        let layout = Self.layout()
        let verse = 30
        let range = try XCTUnwrap(layout.verseRanges[verse])
        let stroke = InkStroke(color: "blue", width: 0.09, points: [[0, 0, 0.5], [2, 0.2, 0.5]])
        let mark = PlacedInk(id: "last", verse: verse, offset: 0, strokes: [stroke])
        // As makeNSView makes it: the scroll view has no size yet (no setFrameSize as Reader does).
        let (scroll, view) = ChapterTextView.scrollable()
        let coordinator = ChapterTextView.Coordinator()
        ChapterTextView(layout: layout, key: "k", onSelect: { _ in }, ink: ChapterInk(chapter: "k", inks: [mark]),
                        onInk: { _ in }).update(scroll, coordinator: coordinator)
        XCTAssertLessThanOrEqual(view.inkLayer.layoutGeneration, 3, "the ink was placed a few times at most, not once per line laid out")

        // The width arrives: the mark is placed where its words are.
        view.setFrameSize(NSSize(width: 600, height: 4000))
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let manager = try XCTUnwrap(view.layoutManager), container = try XCTUnwrap(view.textContainer)
        XCTAssertGreaterThan(container.containerSize.width, 400, "the text has its width")
        manager.ensureLayout(for: container)
        let index = try XCTUnwrap(layout.location(verse: verse, offset: 0, end: false))
        XCTAssertTrue(NSLocationInRange(index, range))
        let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
        let word = manager.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
        let placed = (view.inkLayer.layer?.sublayers ?? []).compactMap { $0 as? InkStrokesLayer }.filter { !$0.frame.isEmpty }
        XCTAssertEqual(placed.count, 1, "the mark is drawn once")
        let frame = try XCTUnwrap(placed.first?.frame)
        // Two ems across from the word's top left (20 points a em): 40 points wide, starting on the word.
        XCTAssertTrue(frame.contains(word.origin), "drawn from its word's top left: \(frame) vs \(word)")
        XCTAssertEqual(frame.midX, word.minX + 20, accuracy: 3, "two ems across from its word")
        XCTAssertEqual(frame.midY, word.minY + 2, accuracy: 3, "on its word's line")
        XCTAssertGreaterThan(word.minY, 200, "the last verse, well down the chapter")
    }
}
