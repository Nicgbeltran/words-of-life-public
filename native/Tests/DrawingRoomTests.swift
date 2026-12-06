import PencilKit
import XCTest

/// More room on any side of the drawing box (2026-10-05): pages wider than 1000, and strokes that
/// move with the page when room is added above or to the left.
final class DrawingRoomTests: XCTestCase {
    func page(width: Int, x: Double) -> DrawingData {
        DrawingData(width: width, height: 700, paper: "grid", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [x, 600, 0.75]]),
        ])
    }

    func testWiderPagesPassTheChecks() throws {
        let clean = try DrawingFormat.checked(page(width: 1600, x: 1500))
        XCTAssertEqual(clean.width, 1600)
        XCTAssertEqual(clean.strokes[0].points[1], [1500, 600, 0.75])
        XCTAssertEqual(try DrawingFormat.checked(page(width: 6000, x: 5999)).width, 6000)
        for width in [999, 6001] {
            XCTAssertThrowsError(try DrawingFormat.checked(page(width: width, x: 10)), "width \(width)")
        }
        XCTAssertThrowsError(try DrawingFormat.checked(page(width: 1600, x: 1700)), "a point past the page's edge")
        XCTAssertThrowsError(try DrawingFormat.checked(page(width: 1000, x: 1001)))
    }

    func testRoomOnEachSide() {
        func add(_ side: DrawingFormat.Side, _ width: Int = 1000, _ height: Int = 700) -> [Double] {
            let r = DrawingFormat.adding(300, on: side, width: width, height: height)
            return [Double(r.width), Double(r.height), r.dx, r.dy]
        }
        XCTAssertEqual(add(.top), [1000, 1000, 0, 300], "room above moves the writing down")
        XCTAssertEqual(add(.bottom), [1000, 1000, 0, 0])
        XCTAssertEqual(add(.left), [1300, 700, 300, 0], "room on the left moves it right")
        XCTAssertEqual(add(.right), [1300, 700, 0, 0])
        // Up to the largest page, and only as far as it allows.
        XCTAssertEqual(add(.left, 5900), [6000, 700, 100, 0])
        XCTAssertEqual(add(.right, 6000), [6000, 700, 0, 0])
        // Lane tall-pages: past the old 6,000 to the tallest page, 24,000, and no further.
        XCTAssertEqual(DrawingFormat.maxHeight, 24_000)
        XCTAssertEqual(DrawingFormat.oldMaxHeight, 6000)
        XCTAssertEqual(add(.top, 1000, 5800), [1000, 6100, 0, 300], "room above goes on past 6,000")
        XCTAssertEqual(add(.bottom, 1000, 6000), [1000, 6300, 0, 0], "and below")
        XCTAssertEqual(add(.top, 1000, 23_800), [1000, 24_000, 0, 200])
        XCTAssertEqual(add(.bottom, 1000, 24_000), [1000, 24_000, 0, 0])
    }

    /// Lane tall-pages: writing near the foot grows the page past the old limit and stops at the tallest
    /// page; Add room has room to add until then, and none below a page that has a continuation.
    func testThePageGrowsPastTheOldLimitToTheTallestAndStops() throws {
        XCTAssertEqual(DrawingFormat.room(below: 5990, height: 6000), 6200, "writing at the foot of a 6,000 page grows it")
        XCTAssertEqual(DrawingFormat.room(below: 12_345, height: 12_000), 12_600)
        XCTAssertEqual(DrawingFormat.room(below: 23_990, height: 23_900), 24_000, "to the tallest page and no further")
        XCTAssertEqual(DrawingFormat.room(below: 24_000, height: 24_000), 24_000)
        XCTAssertTrue(DrawingFormat.canAddRoom(.bottom, width: 1000, height: 6000))
        XCTAssertTrue(DrawingFormat.canAddRoom(.top, width: 1000, height: 23_900))
        XCTAssertFalse(DrawingFormat.canAddRoom(.bottom, width: 1000, height: 24_000))
        XCTAssertFalse(DrawingFormat.canAddRoom(.top, width: 1000, height: 24_000))
        XCTAssertTrue(DrawingFormat.canAddRoom(.right, width: 5900, height: 24_000))
        XCTAssertFalse(DrawingFormat.canAddRoom(.left, width: 6000, height: 700))
        // A page with a continuation: no room at its foot (a band would open through a stroke that
        // crosses the join); above and at the sides as ever.
        XCTAssertFalse(DrawingFormat.canAddRoom(.bottom, width: 1000, height: 6000, continues: true))
        XCTAssertTrue(DrawingFormat.canAddRoom(.top, width: 1000, height: 6000, continues: true))
        XCTAssertTrue(DrawingFormat.canAddRoom(.right, width: 1000, height: 6000, continues: true))
        // The format takes the tallest page and names the real number when it refuses one taller.
        let foot = DrawingData(height: 24_000, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[10, 23_990, 0.5], [60, 24_000, 0.5]])])
        XCTAssertEqual(try DrawingFormat.checked(foot).strokes[0].points.last, [60, 24_000, 0.5])
        var taller = foot; taller.height = 24_001
        XCTAssertThrowsError(try DrawingFormat.checked(taller)) { XCTAssertTrue("\($0)".contains("100–24000"), "\($0)") }
    }

    /// The canvas asks for room after a change from the whole drawing's lowest ink, an outline (a
    /// stroke's width included). A full 6,000 page whose last stroke ends at y 6000 has an outline of
    /// 6,002: asked at every change, one stroke at y 100 grew it to 6,300 and saved a new size, which
    /// the old 6,000 clamp hid (lane tall-pages). Room is asked for only when the lowest ink has
    /// moved down. This is the decision both canvases take (PencilCanvas.canvasViewDrawingDidChange,
    /// against the lowest the ink has been since the page loaded, so ink the lasso lifts and puts back
    /// where it was isn't ink moved down; MouseCanvas.growToFit, against the page before the change).
    /// The iPad's canvas itself can't be driven from this Mac suite.
    func testAFullPageGrowsOnlyWhenItsLowestInkMovesDown() {
        XCTAssertEqual(DrawingFormat.room(below: 6002, height: 6000), 6300, "what every change asked for before")
        XCTAssertEqual(DrawingFormat.room(below: 6002, was: 6002, height: 6000), 6000, "a stroke at y 100 on a full page: nothing lower, no room")
        XCTAssertEqual(DrawingFormat.room(below: 5000, was: 6002, height: 6000), 6000, "the lowest ink erased: none")
        XCTAssertEqual(DrawingFormat.room(below: 6002.3, was: 6002, height: 6000), 6000, "a hair's difference in an outline isn't ink moved down")
        XCTAssertEqual(DrawingFormat.room(below: 6040, was: 6002, height: 6000), 6300, "written or moved lower: the page grows")
        XCTAssertEqual(DrawingFormat.room(below: 660, was: nil, height: 700), 900, "the first ink on a blank page counts")
        XCTAssertEqual(DrawingFormat.room(below: 300, was: 200, height: 700), 700, "lower, but nowhere near the foot")
    }

    /// A room's or a margin section's ink stays within the old limit (lane tall-pages): a build before
    /// it re-encodes the whole record clamped to 6,000 at any stroke. A leaf page's strokes are kept
    /// to the tallest page, so the reader's eraser matches one written below 6,000.
    /// A picture PencilKit draws has no side past 8,000 pixels and stays inside the budget. PencilKit
    /// draws a longer one in pieces two pixels longer than the largest texture, and Metal aborts the app:
    /// the lasso bench chose everything on a page 24,000 units tall and the app was gone (2026-11-22).
    func testAPicturesSidesStayWithinWhatPencilKitDraws() {
        func pixels(_ size: CGSize, wanted: CGFloat) -> (w: Double, h: Double, scale: CGFloat) {
            let s = DrawingFormat.pictureScale(wanted, for: size)
            return (Double(size.width * s), Double(size.height * s), s)
        }
        XCTAssertLessThan(DrawingFormat.pictureMaxSide, 8_190, "one framebuffer on the simulator, whose largest texture is 8,192")
        let small = pixels(CGSize(width: 900, height: 3000), wanted: 2)
        XCTAssertEqual(small.scale, 2, "a selection that fits: at the screen's own scale")
        let whole = pixels(CGSize(width: 1000, height: 6000), wanted: 2)
        XCTAssertEqual(whole.h, DrawingFormat.pictureMaxSide, accuracy: 1, "a whole page of the old height: a little softer, one piece")
        for size in [CGSize(width: 1000, height: 6000), CGSize(width: 1000, height: 24_000), CGSize(width: 2800, height: 24_000),
                     CGSize(width: 6000, height: 24_000), CGSize(width: 24_000, height: 40)] {
            for wanted in [1.0, 2.0, 3.0, 4.0, 6.0] as [CGFloat] {
                let p = pixels(size, wanted: wanted)
                XCTAssertLessThanOrEqual(max(p.w, p.h), DrawingFormat.pictureMaxSide + 0.5, "\(size) at \(wanted)")
                XCTAssertLessThanOrEqual(p.w * p.h, DrawingFormat.pictureBudget * 1.001, "\(size) at \(wanted)")
                XCTAssertLessThanOrEqual(p.scale, wanted); XCTAssertGreaterThan(p.scale, 0)
            }
        }
        XCTAssertEqual(DrawingFormat.pictureScale(2, for: .zero), 2, "nothing to draw: as asked")
    }

    func testARoomsInkStaysWithinTheOldLimitAndALeafsFollowsTheTallestPage() throws {
        let low = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[10, 7990, 0.5], [60, 8000, 0.5]])
        XCTAssertEqual(PageWritings.clamped(low).points.map { $0[1] }, [6000, 6000])
        let room = try DrawingFormat.decode(PageWritings.encoded([low]))
        XCTAssertEqual(room.height, 6000)
        XCTAssertEqual(room.strokes[0].points.map { $0[1] }, [6000, 6000])
        XCTAssertEqual(PageWritings.asKept([low])[0].points.map { $0[1] }, [6000, 6000])
        let leaf = try DrawingFormat.decode(PageWritings.encoded([low], cap: DrawingFormat.maxHeight))
        XCTAssertEqual(leaf.strokes[0].points.map { $0[1] }, [7990, 8000], "a leaf page's stroke is kept where it is")
        XCTAssertEqual(PageWritings.asKept([low], cap: DrawingFormat.maxHeight), [low])
        // The Pencil's strokes in a room, read from PencilKit: clamped at the old limit too.
        let drawn = PencilConversion.pencilKit(DrawingData(height: 9000, paper: "plain", strokes: [low]), width: PageWritings.canvasWidth(em: 18))
        let kept = StrokeOps.kept(drawn, origin: .zero, em: 18)
        XCTAssertFalse(kept.isEmpty)
        XCTAssertLessThanOrEqual(kept.flatMap(\.points).map { $0[1] }.max() ?? .infinity, 6000)
    }

    func testShiftedStrokesKeepTheirShapeAndPressure() throws {
        let strokes = page(width: 1000, x: 900).strokes
        let moved = DrawingFormat.shifted(strokes, dx: 300, dy: 120)
        XCTAssertEqual(moved[0].points, [[310, 130, 0.5], [1200, 720, 0.75]])
        XCTAssertEqual(moved[0].size, strokes[0].size)
        XCTAssertEqual(DrawingFormat.shifted(strokes, dx: 0, dy: 0), strokes)
        // Moved by room on the left, it still fits the grown page.
        let grown = DrawingFormat.adding(300, on: .left, width: 1000, height: 700)
        XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(width: grown.width, height: 1000, paper: "plain",
                                                               strokes: DrawingFormat.shifted(strokes, dx: grown.dx, dy: 0))))
    }

    /// The iPad canvas keeps strokes in the format's units: a wide page's writing isn't cut at 1000,
    /// and PencilKit's transform (how the canvas moves strokes) is read back.
    func testPencilKitKeepsAWidePageAndMovedStrokes() throws {
        let wide = page(width: 1600, x: 1500)
        let pk = PencilConversion.pencilKit(wide, width: DrawingFormat.width)
        let back = PencilConversion.strokes(pk, width: DrawingFormat.width, height: 700, pageWidth: 1600)
        let last = try XCTUnwrap(back.first?.points.last)
        XCTAssertEqual(last[0], 1500, accuracy: 1.5)
        let cut = PencilConversion.strokes(pk, width: DrawingFormat.width, height: 700)
        XCTAssertEqual(try XCTUnwrap(cut.first?.points.map { $0[0] }.max()), 1000, "a 1000-wide page stops at its edge")

        let moved = pk.transformed(using: CGAffineTransform(translationX: 300, y: 50))
        let shifted = PencilConversion.strokes(moved, width: DrawingFormat.width, height: 800, pageWidth: 1900)
        let first = try XCTUnwrap(shifted.first?.points.first)
        XCTAssertEqual(first[0], 310, accuracy: 1.5)
        XCTAssertEqual(first[1], 60, accuracy: 1.5)
    }

    @MainActor
    func testTheBoxZoomsOutUntilAWidePageShowsWhole() {
        XCTAssertEqual(DrawingController.zoomRange(width: 1000), 0.5...5)
        XCTAssertEqual(DrawingController.zoomRange(width: 1600), 0.5...5)
        XCTAssertEqual(DrawingController.zoomRange(width: 4000).lowerBound, 0.25, accuracy: 0.0001)
        XCTAssertEqual(DrawingController.zoomRange(width: 6000).lowerBound, 1.0 / 6, accuracy: 0.0001)
    }

    @MainActor
    func testTheServerJSONCarriesTheWidth() throws {
        let json = StudyExport.serverJSON(try DrawingFormat.checked(page(width: 1300, x: 1250)))
        XCTAssertTrue(json.hasPrefix(#"{"v":1,"width":1300,"height":700,"paper":"grid","#), json)
        XCTAssertTrue(DrawingFormat.svg(try DrawingFormat.checked(page(width: 1300, x: 1250)))
            .hasPrefix(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1300 700""#))
    }

    // MARK: Lane tall-pages, the branch review's P2s

    /// The lowest-ink mark is an outline, and a page's height isn't. Where a wide stroke's outline is
    /// already past the foot, a finer stroke can dip below the foot without passing that outline:
    /// with no room it was flattened onto the foot when the page was read (iPad), or every save of
    /// the page was refused (Mac: "Drawing point is out of range"). Ink with a coordinate of its own
    /// below the foot gets room whether or not the outline moved; a full page's stroke that ends
    /// exactly on its foot still gets none.
    func testInkWithAPointOfItsOwnBelowTheFootGetsRoomThoughTheOutlineDidNotMove() {
        // iPad: a page 7,200 tall whose size-30 marker ends at y 7,200 (outline 7,215); a fine pen dips to 7,210.
        XCTAssertEqual(DrawingFormat.room(below: 7215, was: 7215, height: 7200), 7200, "by the outline alone: no room (the hole)")
        XCTAssertEqual(DrawingFormat.room(below: 7215, was: 7215, own: 7210, height: 7200), 7500, "its own point is past the foot: room")
        // Mac: a full 6000 page with a typed line whose frame reaches 6,020; a word moved to y 6,010.
        XCTAssertEqual(DrawingFormat.room(below: 6020, was: 6020, own: 6010, height: 6000), 6300)
        // The guard's point stands: a full page, a stroke at y 100. Its lowest own point is on the foot.
        XCTAssertEqual(DrawingFormat.room(below: 6002, was: 6002, own: 6000, height: 6000), 6000, "a stroke ending on the foot: none")
        XCTAssertEqual(DrawingFormat.room(below: 6002, was: 6002, own: nil, height: 6000), 6000)
        XCTAssertEqual(DrawingFormat.room(below: 6002, was: 6002, own: 6000.04, height: 6000), 6000, "kept as 6000: on the foot")
        XCTAssertEqual(DrawingFormat.room(below: 6002, was: 6002, own: 6000.06, height: 6000), 6300, "kept as 6000.1: past it")
        XCTAssertEqual(DrawingFormat.room(below: 300, was: 300, own: 290, height: 700), 700, "nowhere near the foot")
        XCTAssertEqual(DrawingFormat.room(below: 23_990, was: 23_990, own: 24_010, height: 23_900), 24_000, "never past the tallest page")
        // Moved down still grows as it did, own point or not.
        XCTAssertEqual(DrawingFormat.room(below: 6040, was: 6002, own: 5990, height: 6000), 6300)
        // What each canvas hands over as `own` for the Mac's case: the page's lowest own coordinate.
        var page = DrawingData(height: 6000, paper: "plain", strokes: [], texts: [.init(x: 100, y: 5990, width: 700, size: 20, color: "ink", text: "A typed line")])
        XCTAssertEqual(WritingLeaves.ownLowest(page), 5990, "a text box counts by its origin, not its frame")
        page.strokes = [.init(tool: "pen", color: "ink", size: 2, points: [[300, 6002, 0.5], [340, 6010, 0.5]])]
        XCTAssertEqual(WritingLeaves.ownLowest(page), 6010)
        XCTAssertThrowsError(try DrawingFormat.checked(page), "what every save said until the page had room")
        page.height = DrawingFormat.room(below: 6020, was: 6020, own: WritingLeaves.ownLowest(page), height: 6000)
        XCTAssertNoThrow(try DrawingFormat.checked(page))
    }

    /// A page whose foot is at its ink (written inline in the reader, or a continuation page) opens
    /// in the iPad's box with room under the ink, as its canvas's load gave it before the lowest-ink
    /// guard, where that is safe: never a page with a continuation, and never past 6,000 for a page
    /// that never grew (so a full page opens as it is). A page he has grown past 6,000, with no
    /// continuation, gets its room.
    func testAPageOpensWithRoomUnderInkAtItsFootWhereThatIsSafe() {
        func open(_ height: Int, ink: Double?, continues: Bool = false) -> Int {
            DrawingFormat.roomAtOpen(inkFoot: ink, height: height, continues: continues)
        }
        XCTAssertEqual(open(5950, ink: 5940), 6000, "5,950 with ink at 5,940: room, to 6,000 at most")
        XCTAssertEqual(open(3000, ink: 2998), 3200, "a page as tall as its ink: room as before")
        XCTAssertEqual(open(3000, ink: 2000), 3000, "ink nowhere near the foot: as it is")
        XCTAssertEqual(open(3000, ink: nil), 3000, "nothing written")
        XCTAssertEqual(open(6000, ink: 6002), 6000, "a full page whose outline is past its foot: as it is")
        XCTAssertEqual(open(6000, ink: 6002, continues: true), 6000)
        XCTAssertEqual(open(3000, ink: 2998, continues: true), 3000, "a page with a continuation never grows by being opened")
        XCTAssertEqual(open(7200, ink: 7215), 7500, "a page he grew past 6,000, ink at its foot, no continuation: room")
        XCTAssertEqual(open(7200, ink: 7215, continues: true), 7200, "the same with a continuation: as it is")
        XCTAssertEqual(open(24_000, ink: 24_000), 24_000, "the tallest page stays the tallest")
        XCTAssertEqual(open(23_900, ink: 23_890), 24_000)
        // The ink's foot: each stroke's lowest point and half its size.
        XCTAssertNil(DrawingFormat.inkFoot([]))
        XCTAssertEqual(DrawingFormat.inkFoot([.init(tool: "pen", color: "ink", size: 4, points: [[10, 100, 0.5], [60, 90, 0.5]]),
                                              .init(tool: "marker", color: "gold", size: 30, points: [[10, 7100, 0.5], [60, 7200, 0.5]])]), 7215)
    }

    /// A page's height as it reads (`WritingLeaves.readHeight`), case by case, as
    /// tests/test_leaves.py's test_page_height_stays_at_the_old_limit_unless_the_page_is_tall has it
    /// for the Python reader: a page that never grew reads its ink's outline, at most 6,000; a tall
    /// page (stored past 6,000, or an element's own coordinate past it) reads its elements' own
    /// coordinates, never the outline.
    func testAPagesHeightReadFromItsInkCaseByCase() {
        func read(_ stored: Int?, _ fill: (inout DrawingData) -> Void) -> (height: Int, tall: Bool, outline: Double) {
            var d = DrawingData(width: 1300, height: 100, paper: "grid", strokes: [])
            fill(&d)
            let original = stored.map { DrawingData(width: 1300, height: $0, paper: "grid", strokes: []) }
            let page = WritingLeaves.drawing(WritingLeaves.elements(d), original: original)
            var asStored = page; asStored.height = stored ?? 100
            return (page.height, WritingLeaves.isTall(asStored), Double(WritingLeaves.bounds(page)?.maxY ?? 0))
        }
        func stroke(_ y0: Double, _ y1: Double, size: Double = 8) -> DrawingData.Stroke {
            .init(tool: "marker", color: "gold", size: size, points: [[300, y0, 0.5], [320, y1, 0.5]])
        }
        func text(_ y: Double, height: Double? = nil) -> DrawingData.Text {
            var t = DrawingData.Text(x: 100, y: y, width: 700, size: 20, color: "ink", text: "One line")
            t.height = height
            return t
        }
        // A page that never grew: the outline, at most 6,000.
        let full = read(6000) { $0.strokes = [stroke(5900, 6000, size: 20)] }
        XCTAssertEqual(full.height, 6000); XCTAssertEqual(full.outline, 6010); XCTAssertFalse(full.tall)
        XCTAssertEqual(read(6000) { $0.texts = [text(5990)] }.height, 6000, "a typed line straddling the join")
        let box = read(6000) { $0.texts = [text(5000, height: 3000)] }
        XCTAssertEqual(box.height, 6000, "a box whose origin is inside the old page and whose body runs past it")
        XCTAssertGreaterThan(box.outline, 8000); XCTAssertFalse(box.tall)
        XCTAssertEqual(read(700) { $0.strokes = [stroke(5900, 5990)] }.height, 5994, "below the old limit a page reads its outline, as before")
        XCTAssertEqual(read(nil) { $0.strokes = [stroke(5900, 6000, size: 20)] }.height, 6000, "no stored geometry: the same rule")
        XCTAssertEqual(read(nil) { $0.strokes = [stroke(100, 200)] }.height, 204)
        // Shapes and tape count by their points, not their outlines.
        let shape = DrawingData.Shape(kind: "line", points: [[100, 5900], [200, 6000]], color: "ink", size: 20, fill: nil)
        let onFoot = read(6000) { $0.shapes = [shape] }
        XCTAssertEqual(onFoot.height, 6000); XCTAssertGreaterThan(onFoot.outline, 6000); XCTAssertFalse(onFoot.tall)
        let tape = DrawingData.Tape(color: "#f9a8d4", pattern: "", size: 30, points: [[60, 5990], [700, 6000]])
        let taped = read(6000) { $0.tapes = [tape] }
        XCTAssertEqual(taped.height, 6000); XCTAssertEqual(taped.outline, 6015); XCTAssertFalse(taped.tall)
        // Tall by its stored geometry.
        let grown = read(12_000) { $0.strokes = [stroke(7990, 8000)] }
        XCTAssertEqual(grown.height, 12_000); XCTAssertTrue(grown.tall)
        XCTAssertEqual(read(12_000) { $0.strokes = [stroke(100, 200)] }.height, 12_000, "room he added stays, written in or not")
        XCTAssertEqual(read(6300) { $0.strokes = [stroke(6200, 6300)] }.height, 6300, "never its outline (6,304): the join would creep")
        XCTAssertEqual(read(23_800) { $0.strokes = [stroke(23_900, 24_000)] }.height, 24_000)
        XCTAssertEqual(read(24_000) { $0.strokes = [stroke(23_900, 24_000, size: 20)] }.height, 24_000, "the tallest page, whatever its outline")
        // Tall by an element's own coordinate, each kind.
        let byStroke = read(6000) { $0.strokes = [stroke(6050, 6100)] }
        XCTAssertEqual(byStroke.height, 6100); XCTAssertTrue(byStroke.tall)
        XCTAssertEqual(read(6000) { $0.texts = [text(8000)] }.height, 8000, "a text box's origin")
        XCTAssertEqual(read(6000) { $0.shapes = [DrawingData.Shape(kind: "line", points: [[100, 5900], [200, 6100]], color: "ink", size: 20, fill: nil)] }.height, 6100)
        XCTAssertEqual(read(6000) { $0.tapes = [DrawingData.Tape(color: "#f9a8d4", pattern: "", size: 30, points: [[60, 5990], [700, 6100]])] }.height, 6100)
        XCTAssertEqual(read(nil) { $0.strokes = [stroke(6050, 6100)] }.height, 6100, "no stored geometry, an own coordinate past 6,000")
        // A later, smaller geometry on a page that was grown (an older build's racing save stores 6,000):
        // ink past 6,000 keeps the page tall where the ink is; with the room past 6,000 still empty the
        // page reads as one that never grew, until he grows it again.
        let kept = read(6000) { $0.strokes = [stroke(100, 200), stroke(7990, 8000)] }
        XCTAssertEqual(kept.height, 8000); XCTAssertTrue(kept.tall)
        let emptied = read(6000) { $0.strokes = [stroke(100, 200)] }
        XCTAssertEqual(emptied.height, 6000); XCTAssertFalse(emptied.tall)
    }
}
