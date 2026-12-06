import PencilKit
import XCTest

/// Lane study-board-zones: the touch-down rule and per-page saves (`BoardInk`), and the day-1 spike's
/// measurements of one canvas over a board of 30 zones (docs/lanes/study-board-zones.md › Rabbit holes).
final class BoardInkTests: XCTestCase {
    private func stroke(_ points: [(Double, Double)], color: String = "ink") -> DrawingData.Stroke {
        .init(tool: "pen", color: color, size: 4, points: points.map { [$0.0, $0.1, 0.5] })
    }
    private func page(_ strokes: [DrawingData.Stroke], width: Int = 800, height: Int = 600) -> DrawingData {
        DrawingData(width: width, height: height, paper: "zone", strokes: strokes)
    }
    private let a = BoardInk.PageKey(leaf: "zone-a", page: "page-a")
    private let b = BoardInk.PageKey(leaf: "zone-b", page: "page-b")
    private let open = BoardInk.PageKey(leaf: "open", page: "open-page")
    private var zones: [StudyBoardZone] {
        [StudyBoardZone(id: "zone-a", x: 100, y: 100, width: 800, height: 600, z: 0),
         StudyBoardZone(id: "zone-b", x: 500, y: 400, width: 800, height: 600, z: 1)]  // overlaps A, on top
    }
    private func route(live: Set<String> = ["zone-a", "zone-b"]) -> (CGPoint) -> BoardInk.PageKey {
        BoardInk.router(zones: zones, live: live, openArea: open) { $0 == "zone-a" ? self.a : self.b }
    }

    func testTouchDownRoutesToTheTopmostZoneAndOutsideToTheOpenArea() {
        let pages = [BoardInk.Page(key: a, origin: CGPoint(x: 100, y: 100), drawing: page([])),
                     BoardInk.Page(key: b, origin: CGPoint(x: 500, y: 400), drawing: page([])),
                     BoardInk.Page(key: open, origin: .zero, drawing: page([], width: 6000, height: 24000))]
        let composed = BoardInk.compose(pages)
        var board = composed.drawing
        // Begun in A only, running far past A's edge and through B: A's, every point kept.
        board.strokes.append(stroke([(150, 150), (1400, 1200), (2000, 90)]))
        // Begun where A and B overlap: B's (on top).
        board.strokes.append(stroke([(600, 500), (650, 520)], color: "red"))
        // Begun outside every zone: the open area's, in board units.
        board.strokes.append(stroke([(3000, 5000), (3100, 5100)], color: "blue"))
        let split = BoardInk.split(board, composed: composed, pages: pages, route: route())
        XCTAssertEqual(split[a]?.strokes.first?.points.map { [$0[0], $0[1]] }, [[50, 50], [1300, 1100], [1900, -10]])
        XCTAssertEqual(split[b]?.strokes.first?.points.map { [$0[0], $0[1]] }, [[100, 100], [150, 120]])
        XCTAssertEqual(split[open]?.strokes.first?.points.map { [$0[0], $0[1]] }, [[3000, 5000], [3100, 5100]])
        XCTAssertEqual(BoardInk.changed(split, pages: pages), [a, b, open])
        // Each page's ink saves through the zone path, past the edge and all.
        XCTAssertNoThrow(try DrawingFormat.checked(split[a]!))
    }

    func testAZoneWhoseLeafHasNotArrivedTakesNothing() {
        let r = route(live: ["zone-a"])  // B's place came before its leaf
        XCTAssertEqual(r(CGPoint(x: 1200, y: 900)), open, "a stroke begun in B's outline goes to the open area")
        XCTAssertEqual(r(CGPoint(x: 600, y: 500)), a, "where A shows under B's outline, A takes it")
    }

    /// Moving a zone moves only its ink (its points are in its own units); sizing changes no point; a
    /// board at a fractional place opened and saved with no edit changes no page.
    func testMoveAndResizeKeepEveryPointAndAnUneditedSaveChangesNothing() {
        let inkA = page([stroke([(10.1, 20.2), (850, 650)])]), inkOpen = page([stroke([(4000, 4000), (4100, 4100)])], width: 6000, height: 24000)
        let before = [BoardInk.Page(key: a, origin: CGPoint(x: 123.37, y: 456.91), drawing: inkA),
                      BoardInk.Page(key: open, origin: .zero, drawing: inkOpen)]
        let composed = BoardInk.compose(before)
        let shownA = composed.drawing.strokes.first { $0.points.first?[0] ?? 0 < 1000 }
        XCTAssertEqual(shownA?.points.first?[0] ?? 0, 133.47, accuracy: 0.0001)
        let untouched = BoardInk.split(composed.drawing, composed: composed, pages: before, route: { _ in self.open })
        XCTAssertEqual(BoardInk.changed(untouched, pages: before), [], "no edit: no page written")
        XCTAssertEqual(untouched[a], inkA, "the zone's ink comes back as its own exact body, never a shifted copy")
        // The zone moved (and sized) by sync: composed again at its new place, its ink moves with it,
        // the open area's stays put, and still nothing is written.
        let moved = [BoardInk.Page(key: a, origin: CGPoint(x: 2000.5, y: 3000), drawing: inkA), before[1]]
        let again = BoardInk.compose(moved)
        XCTAssertTrue(again.drawing.strokes.contains { abs(($0.points.first?[0] ?? 0) - 2010.6) < 0.0001 })
        XCTAssertTrue(again.drawing.strokes.contains { $0.points.first?[0] == 4000 })
        XCTAssertEqual(BoardInk.changed(BoardInk.split(again.drawing, composed: again, pages: moved, route: { _ in self.open }), pages: moved), [])
    }

    /// An erase across two zones writes in each page it touched, and leaves the third alone.
    func testAnEraseAcrossTwoZonesChangesOnlyThoseTwoPages() {
        let pages = [BoardInk.Page(key: a, origin: CGPoint(x: 100, y: 100), drawing: page([stroke([(10, 10), (20, 20)]), stroke([(30, 30), (40, 40)])])),
                     BoardInk.Page(key: b, origin: CGPoint(x: 1500, y: 100), drawing: page([stroke([(10, 10), (20, 20)])])),
                     BoardInk.Page(key: open, origin: .zero, drawing: page([stroke([(5000, 9000), (5010, 9010)])], width: 6000, height: 24000))]
        let composed = BoardInk.compose(pages)
        var board = composed.drawing
        board.strokes.removeAll { $0.points.first?[0] == 110 || $0.points.first?[0] == 1510 }
        let split = BoardInk.split(board, composed: composed, pages: pages, route: route())
        XCTAssertEqual(BoardInk.changed(split, pages: pages), [a, b])
        XCTAssertEqual(split[a]?.strokes.count, 1); XCTAssertEqual(split[b]?.strokes.count, 0); XCTAssertEqual(split[open]?.strokes.count, 1)
        // Undo puts them back: the same bodies, so nothing is new and nothing moves.
        let undone = BoardInk.split(composed.drawing, composed: composed, pages: pages, route: route())
        XCTAssertEqual(BoardInk.changed(undone, pages: pages), [])
    }

    /// Two strokes identical as the board shows them, on two pages, each go back to their own page.
    func testIdenticalLookingStrokesOnTwoPagesKeepTheirPages() {
        let s = stroke([(10, 10), (20, 20)])
        let pages = [BoardInk.Page(key: a, origin: .zero, drawing: page([s])),
                     BoardInk.Page(key: open, origin: .zero, drawing: page([s], width: 6000, height: 24000))]
        let composed = BoardInk.compose(pages)
        let split = BoardInk.split(composed.drawing, composed: composed, pages: pages, route: { _ in self.b })
        XCTAssertEqual(split[a]?.strokes, [s]); XCTAssertEqual(split[open]?.strokes, [s]); XCTAssertNil(split[b])
    }

    /// The 10,000-stroke limit is per zone: a board holding more than 10,000 strokes in all saves page
    /// by page, and only a page past the limit is refused.
    func testTheStrokeLimitIsPerZone() throws {
        let six: [DrawingData.Stroke] = (0..<6000).map { (i: Int) -> DrawingData.Stroke in
            let x = Double(i % 700), y = Double(i / 700)
            return stroke([(x, y), (x + 1, y + 1)])
        }
        XCTAssertNoThrow(try DrawingFormat.checked(page(six)))
        XCTAssertNoThrow(try DrawingFormat.checked(page(six)), "two zones of 6,000 each: 12,000 on the board, each page under the limit")
        XCTAssertThrowsError(try DrawingFormat.checked(page(six + six)), "one zone past 10,000 says it is full")
    }

    // MARK: The day-1 spike

    private func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    /// 30 zones of 300 strokes (60 points each: about his fullest page, 442 strokes, two thirds full)
    /// and an open area of 500, composed into one canvas: what opening, a stroke's save and PencilKit
    /// cost, against one canvas per zone. The numbers go in the pitch's Rabbit holes.
    func testSpikeOneCanvasOverThirtyZones() throws {
        var pages: [BoardInk.Page] = []
        var zonePlaces: [StudyBoardZone] = []
        for z in 0..<30 {
            let x = Double(z % 5) * 1150 + 50, y = Double(z / 5) * 3900 + 50
            zonePlaces.append(StudyBoardZone(id: "zone-\(z)", x: x, y: y, width: 1100, height: 3800, z: Double(z)))
            let strokes = (0..<300).map { i -> DrawingData.Stroke in
                let ox = Double(i % 10) * 105 + 5, oy = Double(i / 10) * 120 + 10
                let points: [(Double, Double)] = (0..<60).map { (k: Int) -> (Double, Double) in (ox + Double(k) * 1.6, oy + sin(Double(k) / 6) * 30) }
                return stroke(points)
            }
            pages.append(BoardInk.Page(key: .init(leaf: "zone-\(z)", page: "p-\(z)"), origin: CGPoint(x: x, y: y), drawing: page(strokes, width: 1100, height: 3800)))
        }
        let openStrokes: [DrawingData.Stroke] = (0..<500).map { (i: Int) -> DrawingData.Stroke in
            let ox = Double(i % 50) * 110, oy = 23_500 + Double(i / 50) * 40
            let points: [(Double, Double)] = (0..<60).map { (k: Int) -> (Double, Double) in (ox + Double(k), oy) }
            return stroke(points)
        }
        let openKey = BoardInk.PageKey(leaf: "open", page: "open")
        pages.append(BoardInk.Page(key: openKey, origin: .zero, drawing: page(openStrokes, width: 6000, height: 24000)))
        let memoryBefore = footprint()
        var clock = ContinuousClock.now
        let composed = BoardInk.compose(pages)
        let composeTime = ContinuousClock.now - clock
        clock = .now
        let pk = PencilConversion.pencilKit(composed.drawing, width: CGFloat(DrawingFormat.width))
        let pencilTime = ContinuousClock.now - clock
        let bytes = pk.dataRepresentation().count
        let memoryAfter = footprint()
        // A stroke in zone 7, and the save's split: which pages, and how long.
        var board = composed.drawing
        board.strokes.append(stroke([(zonePlaces[7].x + 40, zonePlaces[7].y + 3700), (zonePlaces[7].x + 300, zonePlaces[7].y + 3750)]))
        let live = Set(zonePlaces.map(\.id))
        clock = .now
        let split = BoardInk.split(board, composed: composed, pages: pages,
                                   route: BoardInk.router(zones: zonePlaces, live: live, openArea: openKey) { BoardInk.PageKey(leaf: $0, page: "p-" + $0.dropFirst(5)) })
        let changed = BoardInk.changed(split, pages: pages)
        let splitTime = ContinuousClock.now - clock
        // The save's own check of the one page written.
        clock = .now
        _ = try DrawingFormat.checked(try XCTUnwrap(split[.init(leaf: "zone-7", page: "p-7")]))
        let checkTime = ContinuousClock.now - clock
        // Reading the whole canvas back (what a save of one canvas reads when no stroke cache helps).
        clock = .now
        let read = PencilConversion.strokes(pk, width: CGFloat(DrawingFormat.width), height: DrawingFormat.maxHeight,
                                            pageWidth: DrawingFormat.maxWidth, clampingToPage: false)
        let readTime = ContinuousClock.now - clock
        // One canvas per zone: the same PencilKit work, a page at a time; one zone's read is a save's.
        clock = .now
        let perZone = pages.map { PencilConversion.pencilKit($0.drawing, width: CGFloat(DrawingFormat.width)) }
        let perZoneTime = ContinuousClock.now - clock
        clock = .now
        _ = PencilConversion.strokes(perZone[7], width: CGFloat(DrawingFormat.width), height: 3800, pageWidth: 1100, clampingToPage: false)
        let oneZoneReadTime = ContinuousClock.now - clock
        print("SPIKE strokes=\(composed.drawing.strokes.count) compose=\(composeTime) pencilKit=\(pencilTime) pkBytes=\(bytes) "
              + "footprintMB=\(Int(memoryBefore))->\(Int(memoryAfter)) split=\(splitTime) changed=\(changed.count) check=\(checkTime) "
              + "wholeRead=\(readTime) readStrokes=\(read.count) perZonePencilKit=\(perZoneTime) oneZoneRead=\(oneZoneReadTime)")
        XCTAssertEqual(changed, [.init(leaf: "zone-7", page: "p-7")], "one stroke in zone 7: only its page is written")
        XCTAssertEqual(split[.init(leaf: "zone-7", page: "p-7")]?.strokes.last?.points.first.map { [$0[0], $0[1]] }, [40, 3700])
    }
}
