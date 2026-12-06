#if os(iOS)
import PencilKit
import XCTest

@MainActor final class MemoryInkCanvasTests: XCTestCase {
    func testRepeatedLayoutDelegateDoesNotInvalidateARealCheckedPage() {
        let page = MemoryInkPage(words: 40)
        let points = [CGPoint(x: 40, y: 50), CGPoint(x: 150, y: 50)].enumerated().map { (index: Int, point: CGPoint) in
            PKStrokePoint(location: point, timeOffset: Double(index), size: CGSize(width: 3, height: 3), opacity: 1,
                          force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: .now))
        let drawing = PKDrawing(strokes: [stroke])
        page.changed(drawing)
        let revision = page.revision
        let snapshot = page.snapshot().serialized()
        for _ in 0..<5 { page.changed(drawing) }
        XCTAssertEqual(page.revision, revision, "rotation/layout callbacks are not edits")
        XCTAssertEqual(page.snapshot().serialized().drawing, snapshot.drawing)
        page.changed(PKDrawing())
        XCTAssertGreaterThan(page.revision, revision, "a real erase still invalidates recognition")
    }

    /// Undo and Clear on the handwriting page act on its own strokes. They used the window's undo
    /// history, so Calibrate handwriting's Undo popped another view's action and crashed on its cast
    /// (the gap crawl's GAP-PAGES-1, 2026-10-20), and Clear wiped every other view's undo.
    func testUndoAndClearLeaveOtherViewsUndoAlone() throws {
        final class Other {}
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        let canvas = MemoryInkCanvas.Canvas(frame: window.bounds)
        window.addSubview(canvas)
        let page = MemoryInkPage(words: 40)
        page.canvas = canvas
        let shared = try XCTUnwrap(window.undoManager)
        shared.groupsByEvent = false
        let other = Other()
        var undoneElsewhere = false
        shared.beginUndoGrouping()
        shared.registerUndo(withTarget: other) { _ in undoneElsewhere = true }
        shared.endUndoGrouping()
        XCTAssertNotIdentical(canvas.undoManager, shared)
        page.undo()
        XCTAssertFalse(undoneElsewhere, "the page's Undo undid another view's action")
        page.clear()
        XCTAssertTrue(shared.canUndo, "the page's Clear wiped another view's undo")
    }

    /// Check and Save take the page without serializing it on the main actor: PencilKit's
    /// `dataRepresentation()` grows with every stroke (about 2 µs a stroke on an M5 Mac), and it
    /// ran there each time Check or Save was tapped. The worker serializes the same page.
    func testTakingThePageLeavesItsSerializingToTheWorker() throws {
        let page = MemoryInkPage(words: 400)
        let strokes = (0..<8000).map { (n: Int) -> PKStroke in
            let points = (0..<40).map { (i: Int) -> PKStrokePoint in
                let location = CGPoint(x: Double(20 + i * 20 + n % 40), y: Double(40 + (n / 50) * 30 + i % 5))
                return PKStrokePoint(location: location, timeOffset: Double(i) / 100, size: CGSize(width: 3, height: 3), opacity: 1,
                                     force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: .now))
        }
        page.changed(PKDrawing(strokes: strokes))
        var taking = Double.infinity, serializing = Double.infinity
        var taken: MemoryInkSnapshot.Pending?
        for _ in 0..<3 {
            let start = Date()
            taken = page.snapshot()
            taking = min(taking, Date().timeIntervalSince(start))
            let again = Date()
            _ = page.drawing.dataRepresentation()
            serializing = min(serializing, Date().timeIntervalSince(again))
        }
        XCTAssertLessThan(taking * 20, serializing, "taking the page took \(taking * 1000) ms; serializing it \(serializing * 1000) ms")
        let snapshot = try XCTUnwrap(taken).serialized()
        XCTAssertEqual(try PKDrawing(data: snapshot.drawing).strokes.count, 8000)
        XCTAssertEqual(snapshot.height, page.height)
    }
}
#endif
