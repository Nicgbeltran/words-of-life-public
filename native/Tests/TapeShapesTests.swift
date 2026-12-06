import CoreGraphics
import XCTest

/// GoodNotes' Tape and Shapes tools and dotted paper (2026-10-08, docs/native-plan.md decision 76):
/// the format both apps and the server share, the shapes and strips' geometry, and the Mac box's
/// tools, lasso, eraser and Object Menu on them.
@MainActor
final class TapeShapesTests: XCTestCase {
    typealias Shape = DrawingData.Shape
    typealias Tape = DrawingData.Tape
    typealias V = SIMD2<Double>

    let frame: [[Double]] = [[100, 100], [300, 100], [300, 200], [100, 200]]
    /// How far the tools may reach: the page's width, and the tallest page.
    static let page = CGSize(width: 1000, height: DrawingFormat.maxHeight)

    // MARK: The review's findings (gpt-6.1-sol, 2026-10-09)

    /// A drag that snapping carries past the page's edge is kept on it, still the shape meant,
    /// and the page can be saved (a square snapped to x = 1005, tape levelled to x = 1000.9).
    func testWhatSnappingCarriesPastTheEdgeStaysOnThePage() throws {
        let square = try XCTUnwrap(DrawingShapes.dragged("rect", from: V(900, 100), to: V(999, 205), color: "ink", size: 2, fill: nil, page: Self.page))
        let c = square.points.map(DrawingShapes.v)
        XCTAssertTrue(square.points.allSatisfy { $0[0] <= 1000 && $0[1] <= 6000 }, "\(square.points)")
        XCTAssertEqual(c[0], V(900, 100), "it keeps where the drag began")
        XCTAssertEqual(ShapeRecognizer.distance(c[0], c[1]), ShapeRecognizer.distance(c[1], c[2]), accuracy: 0.2, "still a square")
        let tape = try XCTUnwrap(DrawingTape.laid([[100, 100], [550, 120], [1000, 140]], straight: true, color: "blue", pattern: "", size: 30,
                                                  page: Self.page))
        XCTAssertEqual(tape.points[0], [100, 100])
        XCTAssertEqual(tape.points[1][1], 100, "still level")
        XCTAssertLessThanOrEqual(tape.points[1][0], 1000)
        let line = try XCTUnwrap(DrawingShapes.dragged("arrow", from: V(100, 100), to: V(1000, 140), color: "red", size: 3, fill: nil, page: Self.page))
        XCTAssertLessThanOrEqual(line.points[1][0], 1000)
        XCTAssertEqual(line.points[1][1], 100)
        // AutoShape: a circle drawn hard against the right edge comes back whole, still round.
        let circle = try XCTUnwrap(DrawingShapes.recognized(GoodNotesToolsTests().loop(centre: V(960, 300), rx: 80, ry: 80), color: "ink", size: 3,
                                                            fill: nil, page: Self.page))
        XCTAssertTrue(circle.points.allSatisfy { $0[0] >= 0 && $0[0] <= 1000 })
        let f = circle.points.map(DrawingShapes.v)
        XCTAssertEqual(ShapeRecognizer.distance(f[0], f[1]), ShapeRecognizer.distance(f[1], f[2]), accuracy: 0.5)
        var d = DrawingData(height: 700, paper: "plain", strokes: [])
        d.shapes = [square, line, circle]
        d.tapes = [tape]
        XCTAssertNoThrow(try DrawingFormat.checked(d))
        // The same through the Mac's tools, then saved.
        let (s, _) = store()
        var tools = DrawingTools()
        tools.select(.shapes)
        tools.shapeKind = "rect"
        drag(s, [(900, 100), (950, 150), (999, 205)], tools: tools)
        tools.select(.tape)
        drag(s, [(100, 300), (550, 320), (1000, 340)], tools: tools)
        XCTAssertEqual([s.shapeList.count, s.tapeList.count], [1, 1])
        XCTAssertNoThrow(try DrawingFormat.checked(s.drawing(width: 1000, height: 700, paper: "plain")))
    }

    /// A lasso turn near the foot of the tallest page keeps a frame a rectangle: the shape is moved
    /// back on whole, not two corners clamped to the edge.
    func testATurnAtThePagesFootKeepsTheShape() throws {
        let long = Shape(kind: "rect", points: [[100, 5890], [900, 5890], [900, 5990], [100, 5990]], color: "ink", size: 2)
        let turn = DrawingSelection.turning(about: V(500, 5940), by: .pi / 4)
        let turned = DrawingShapes.applying(turn, to: long, width: 1000, height: 6000)
        let c = turned.points.map(DrawingShapes.v)
        XCTAssertTrue(turned.points.allSatisfy { $0[1] <= 6000 && $0[1] >= 0 && $0[0] <= 1000 && $0[0] >= 0 }, "\(turned.points)")
        XCTAssertEqual(ShapeRecognizer.distance(c[0], c[1]), 800, accuracy: 0.3)
        XCTAssertEqual(ShapeRecognizer.distance(c[1], c[2]), 100, accuracy: 0.3)
        XCTAssertEqual(((c[0] - c[1]) * (c[2] - c[1])).sum() / (800 * 100), 0, accuracy: 0.002, "still square cornered (to a tenth's rounding)")
        // Tape the same: moved back whole, its points as far apart as before.
        let tape = Tape(color: "blue", size: 30, points: [[100, 5980], [900, 5980]])
        let moved = DrawingTape.applying(DrawingSelection.moving(V(0, 50)), to: tape, width: 1000, height: 6000)
        XCTAssertEqual(moved.points, [[100, 6000], [900, 6000]])
        let turnedTape = DrawingTape.applying(DrawingSelection.turning(about: V(500, 5980), by: .pi / 6), to: tape, width: 1000, height: 6000)
        let t = turnedTape.points.map(DrawingShapes.v)
        XCTAssertEqual(ShapeRecognizer.distance(t[0], t[1]), 800, accuracy: 0.3)
        var d = DrawingData(height: 6000, paper: "plain", strokes: [])
        d.shapes = [turned]
        d.tapes = [turnedTape]
        XCTAssertNoThrow(try DrawingFormat.checked(d))
    }

    /// Duplicate and Paste refuse, whole, what would take the page past 500 shapes or tapes (Save
    /// would refuse it).
    func testDuplicateAndPasteKeepToTheLimits() throws {
        let (s, _) = store()
        let size = CGSize(width: 1000, height: 6000)
        let one = Shape(kind: "line", points: [[100, 100], [200, 100]], color: "ink", size: 2)
        s.shapeList = Array(repeating: one, count: 251)
        s.tapeList = [Tape(color: "blue", size: 30, points: [[100, 300], [300, 300]])]
        var tools = DrawingTools()
        tools.select(.lasso)
        drag(s, [(50, 50), (950, 50), (950, 400), (50, 400), (50, 50)], tools: tools)
        XCTAssertEqual(s.extras.selectedShapes.count, 251)
        s.extras.perform(.duplicate, page: size)
        XCTAssertEqual([s.shapeList.count, s.tapeList.count], [251, 1], "502 shapes would be past the limit: nothing duplicated")
        s.extras.perform(.copy, page: size)
        s.extras.perform(.paste, page: size)
        XCTAssertEqual([s.shapeList.count, s.tapeList.count], [251, 1], "nor pasted")
        XCTAssertNoThrow(try DrawingFormat.checked(s.drawing(width: 1000, height: 700, paper: "plain")))
        XCTAssertTrue(DrawingShapes.withinLimits(strokes: 10_000, texts: 200, shapes: 500, tapes: 500))
        XCTAssertFalse(DrawingShapes.withinLimits(strokes: 0, texts: 0, shapes: 0, tapes: 501))
        XCTAssertFalse(DrawingShapes.withinLimits(strokes: 0, texts: 201, shapes: 0, tapes: 0))
        // Under the limit, both kinds come, chosen.
        s.shapeList = [one]
        s.extras.deselect()
        drag(s, [(50, 50), (950, 50), (950, 400), (50, 400), (50, 50)], tools: tools)
        s.extras.perform(.duplicate, page: size)
        XCTAssertEqual([s.shapeList.count, s.tapeList.count], [2, 2])
        XCTAssertEqual([s.extras.selectedShapes, s.extras.selectedTapes], [[1], [1]])
    }

    /// Tape over a text box is the tape's: a click lifts it rather than choosing the words it hides.
    func testTapeOverATextBoxIsTheTapes() throws {
        let (s, controller) = store()
        s.textList = [DrawingData.Text(x: 100, y: 100, width: 400, size: 32, color: "ink", text: "Hidden words")]
        s.tapeList = [Tape(color: "blue", size: 40, points: [[90, 120], [520, 120]])]
        var tools = DrawingTools()
        tools.select(.lasso)
        drag(s, [(200, 120)], tools: tools)
        XCTAssertEqual(s.extras.revealed.count, 1, "lifted")
        XCTAssertNil(s.extras.single, "the hidden box isn't chosen")
        XCTAssertEqual(controller.selected, 0)
        // Chosen already (below the tape), a click on the tape still lifts it, not typing.
        s.extras.choose(texts: [0])
        drag(s, [(200, 120)], tools: tools)
        XCTAssertNil(s.extras.editing, "no typing in the box under the tape")
        XCTAssertTrue(s.extras.revealed.isEmpty, "laid down again")
        // Off the tape, the box is the box's.
        drag(s, [(300, 150)], tools: tools)
        XCTAssertEqual(s.extras.single, 0)
    }

    /// Beside decision 75's selection tools: Convert to Text keeps the page's shapes and tape, and
    /// Take Screenshot shows the shapes and tape the lasso took.
    func testConvertAndScreenshotKeepShapesAndTape() throws {
        let (s, controller) = store()
        let size = CGSize(width: 1000, height: 6000)
        s.strokesList = [.init(tool: "pen", color: "ink", size: 4, points: [[100, 100, 0.5], [300, 120, 0.5]])]
        s.shapeList = [Shape(kind: "rect", points: [[80, 80], [320, 80], [320, 140], [80, 140]], color: "blue", size: 2)]
        s.tapeList = [Tape(color: "blue", size: 30, points: [[100, 400], [300, 400]])]
        var shot: DrawingData?
        controller.screenshot = { shot = $0 }
        var tools = DrawingTools()
        tools.select(.lasso)
        drag(s, [(50, 50), (500, 50), (500, 450), (50, 450), (50, 50)], tools: tools)
        s.extras.perform(.screenshot, page: size)
        XCTAssertEqual(shot?.shapes.count, 1)
        XCTAssertEqual(shot?.tapes.count, 1)
        s.extras.perform(.replaceHandwriting(DrawingData.Text(x: 100, y: 90, width: 300, size: 32, color: "ink", text: "Held")), page: size)
        XCTAssertEqual(s.strokesList.count, 0)
        XCTAssertEqual([s.shapeList.count, s.tapeList.count, s.textList.count], [1, 1, 1], "the shapes and tape stay")
    }

    /// The handwriting reader fits the page to what's written: shapes and tape lower down count.
    func testTheReaderFitsShapesAndTape() {
        var d = DrawingData(height: 3000, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[100, 100, 0.5], [400, 120, 0.5]])])
        d.shapes = [Shape(kind: "ellipse", points: [[100, 1800], [500, 1800], [500, 2000], [100, 2000]], color: "ink", size: 3)]
        d.tapes = [Tape(color: "blue", size: 30, points: [[100, 2400], [600, 2400]])]
        let region = HandwritingColumn.region(d, page: false)
        XCTAssertGreaterThanOrEqual(region.maxY, 2415, "the diagram and the tape below the writing are in the reader")
        XCTAssertGreaterThanOrEqual(region.maxX, 600)
    }

    // MARK: The format

    func testStoredOnlyWhenThereAreSome() throws {
        let plain = DrawingData(height: 400, paper: "lined", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[1, 1, 0.5]])])
        let json = String(decoding: try DrawingFormat.encode(plain), as: UTF8.self)
        XCTAssertFalse(json.contains("shapes"))
        XCTAssertFalse(json.contains("tapes"))
        var both = plain
        both.paper = "dotted"
        both.shapes = [Shape(kind: "rect", points: frame, color: "blue", size: 0, fill: "gold")]
        both.tapes = [Tape(color: "#f9a8d4", pattern: "dots", size: 30, points: [[10, 10], [200, 10]]),
                      Tape(color: "red", size: 20, points: [[10, 50], [200, 50]])]
        let back = try DrawingFormat.decode(DrawingFormat.encode(both))
        XCTAssertEqual(back, both)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(both.tapes[1]), as: UTF8.self).contains("pattern"), "solid keeps no pattern")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(Shape(kind: "line", points: [[1, 1], [9, 9]], color: "ink", size: 2)),
                              as: UTF8.self).contains("fill"))
        // Tape or shapes alone are a drawing.
        var tapeOnly = DrawingData(height: 400, paper: "plain", strokes: [])
        tapeOnly.tapes = both.tapes
        XCTAssertNoThrow(try DrawingFormat.checked(tapeOnly))
        XCTAssertThrowsError(try DrawingFormat.checked(DrawingData(height: 400, paper: "plain", strokes: [])))
    }

    func testTheyAreChecked() throws {
        func page(_ s: Shape? = nil, _ t: Tape? = nil) -> DrawingData {
            var d = DrawingData(height: 400, paper: "plain", strokes: [])
            d.shapes = s.map { [$0] } ?? []
            d.tapes = t.map { [$0] } ?? []
            return d
        }
        let shape = Shape(kind: "rect", points: frame, color: "ink", size: 2.04)
        let tape = Tape(color: "blue", size: 20.06, points: [[10.04, 10], [200, 10]])
        XCTAssertEqual(try DrawingFormat.checked(page(shape)).shapes[0].size, 2)
        XCTAssertEqual(try DrawingFormat.checked(page(nil, tape)).tapes[0].points[0], [10, 10])
        XCTAssertEqual(try DrawingFormat.checked(page(Shape(kind: "polygon", points: Array(frame.prefix(3)), color: "ink", size: 0, fill: "red"))).shapes.count, 1)
        let badShapes: [(inout Shape) -> Void] = [
            { $0.kind = "star" }, { $0.points = Array($0.points.prefix(3)) }, { $0.kind = "line" }, { $0.size = 31 }, { $0.size = 0 },
            { $0.size = 0.04 }, { $0.fill = "mauve" }, { $0.kind = "polyline"; $0.fill = "red" }, { $0.points[0] = [10, 10, 0.5] },
            { $0.points[0] = [10, 900] }, { $0.color = "#FFF" },
        ]
        for change in badShapes {
            var s = shape
            change(&s)
            XCTAssertThrowsError(try DrawingFormat.checked(page(s)), "\(s)")
        }
        let badTapes: [(inout Tape) -> Void] = [{ $0.pattern = "plaid" }, { $0.size = 2 }, { $0.size = 121 }, { $0.points = [[1, 1]] },
                                                { $0.points[1] = [1200, 10] }, { $0.color = "teal" }]
        for change in badTapes {
            var t = tape
            change(&t)
            XCTAssertThrowsError(try DrawingFormat.checked(page(nil, t)), "\(t)")
        }
        var paper = page(shape)
        paper.paper = "dots"
        XCTAssertThrowsError(try DrawingFormat.checked(paper))
        paper.paper = "dotted"
        XCTAssertNoThrow(try DrawingFormat.checked(paper))
    }

    /// Byte for byte what server/drawings.py's check_drawing makes of it (tests/test_drawings.py).
    func testTheArchiveWritesThemAsPythonDoes() throws {
        var d = DrawingData(height: 400, paper: "dotted", strokes: [])
        d.shapes = [Shape(kind: "ellipse", points: frame, color: "blue", size: 3, fill: "#fef08a"),
                    Shape(kind: "arrows", points: [[400, 50], [600.5, 150]], color: "red", size: 4)]
        d.tapes = [Tape(color: "#f9a8d4", pattern: "stripes", size: 32, points: [[50, 300], [500, 300]]),
                   Tape(color: "gold", size: 30, points: [[110, 150], [290, 150]])]
        let expected = ##"{"v":1,"width":1000,"height":400,"paper":"dotted","strokes":[],"shapes":[{"kind":"ellipse","points":[[100.0,100.0],[300.0,100.0],[300.0,200.0],[100.0,200.0]],"color":"blue","size":3.0,"fill":"#fef08a"},{"kind":"arrows","points":[[400.0,50.0],[600.5,150.0]],"color":"red","size":4.0}],"tapes":[{"color":"#f9a8d4","pattern":"stripes","size":32.0,"points":[[50.0,300.0],[500.0,300.0]]},{"color":"gold","size":30.0,"points":[[110.0,150.0],[290.0,150.0]]}]}"##
        XCTAssertEqual(StudyExport.serverJSON(try DrawingFormat.checked(d)), expected)
        // The Markdown picture: dotted paper, the shapes under, the tape over with its pattern.
        let svg = DrawingFormat.svg(d)
        XCTAssertTrue(svg.contains("<path d=\"M40 40h0m40 0h0"))
        XCTAssertTrue(svg.contains("fill=\"#fef08a\" fill-opacity=\"0.35\""))
        XCTAssertTrue(svg.contains("stroke=\"url(#wol-tape-stripes)\""))
        XCTAssertLessThan(svg.range(of: "fill-opacity")!.lowerBound, svg.range(of: "#f9a8d4")!.lowerBound)
    }

    // MARK: Geometry

    func testShapesAreDraggedOut() throws {
        let rect = try XCTUnwrap(DrawingShapes.dragged("rect", from: V(300, 200), to: V(100, 120), color: "ink", size: 2, fill: "gold", page: Self.page))
        XCTAssertEqual(rect.points, [[100, 120], [300, 120], [300, 200], [100, 200]], "a frame, top left first, whichever way it's dragged")
        XCTAssertEqual(rect.fill, "gold")
        let circle = try XCTUnwrap(DrawingShapes.dragged("ellipse", from: V(100, 100), to: V(300, 296), color: "ink", size: 2, fill: nil, page: Self.page))
        XCTAssertEqual(circle.points[2], [300, 300], "within 8% of a circle: a circle")
        let square = try XCTUnwrap(DrawingShapes.dragged("rect", from: V(100, 100), to: V(300, 150), color: "ink", size: 2, fill: nil, even: true, page: Self.page))
        XCTAssertEqual(square.points[2], [300, 300], "Shift (even): a square")
        let line = try XCTUnwrap(DrawingShapes.dragged("arrow", from: V(100, 100), to: V(400, 112), color: "red", size: 3, fill: "gold", page: Self.page))
        XCTAssertEqual(line.points[1][1], 100, accuracy: 0.1, "level within 5°")
        XCTAssertNil(line.fill, "a line has no fill")
        XCTAssertEqual(DrawingShapes.outline(line).count, 2, "a line and its head")
        XCTAssertNil(DrawingShapes.dragged("rect", from: V(100, 100), to: V(103, 102), color: "ink", size: 2, fill: nil, page: Self.page), "too small to be meant")
        // A triangle's apex is the middle of its frame's top; a diamond's corners its sides' middles.
        XCTAssertEqual(DrawingShapes.corners(Shape(kind: "triangle", points: frame, color: "ink", size: 2)), [V(200, 100), V(300, 200), V(100, 200)])
        XCTAssertEqual(DrawingShapes.corners(Shape(kind: "diamond", points: frame, color: "ink", size: 2)),
                       [V(200, 100), V(300, 150), V(200, 200), V(100, 150)])
    }

    func testAutoShapeMakesWhatsDrawnClean() throws {
        let tools = GoodNotesToolsTests()
        let rough = tools.trace([V(100, 100), V(500, 108), V(496, 330), V(104, 322), V(100, 100)], wobble: 2)
        let rect = try XCTUnwrap(DrawingShapes.recognized(rough, color: "ink", size: 3, fill: "gold", page: Self.page))
        XCTAssertEqual(rect.kind, "rect")
        XCTAssertEqual(rect.points.count, 4)
        XCTAssertEqual(rect.fill, "gold")
        let circle = try XCTUnwrap(DrawingShapes.recognized(tools.loop(centre: V(300, 300), rx: 100, ry: 100), color: "ink", size: 3, fill: nil, page: Self.page))
        XCTAssertEqual(circle.kind, "ellipse")
        let ring = DrawingShapes.ellipsePoints(circle)
        XCTAssertEqual(ring.map { ShapeRecognizer.distance($0, V(300, 300)) }.max()!, 100, accuracy: 6)
        let line = try XCTUnwrap(DrawingShapes.recognized(tools.trace([V(100, 200), V(500, 210)]), color: "ink", size: 3, fill: "gold", page: Self.page))
        XCTAssertEqual(line.kind, "line")
        XCTAssertNil(line.fill)
        // Not a shape it knows: kept as drawn, in short straight pieces.
        let squiggle = (0..<60).map { i -> [Double] in [100 + Double(i) * 6, 300 + 40 * sin(Double(i) / 3), 0.5] }
        let kept = try XCTUnwrap(DrawingShapes.recognized(squiggle, color: "ink", size: 3, fill: nil, page: Self.page))
        XCTAssertEqual(kept.kind, "polyline")
        XCTAssertLessThanOrEqual(kept.points.count, DrawingShapes.maxPoints)
        XCTAssertNoThrow(try DrawingFormat.checked({ var d = DrawingData(height: 700, paper: "plain", strokes: []); d.shapes = [rect, circle, line, kept]; return d }()))
    }

    func testHittingLassoingTurningAndErasing() {
        let open = Shape(kind: "rect", points: frame, color: "ink", size: 2)
        let filled = Shape(kind: "rect", points: frame, color: "ink", size: 2, fill: "gold")
        XCTAssertTrue(DrawingShapes.contains(open, V(100, 150)), "on its outline")
        XCTAssertFalse(DrawingShapes.contains(open, V(200, 150)), "an empty shape's middle isn't it")
        XCTAssertTrue(DrawingShapes.contains(filled, V(200, 150)), "a filled one's is")
        let loop = DrawingSelection.rectangle(from: V(80, 80), to: V(320, 220))
        XCTAssertEqual(DrawingShapes.selected([open, Shape(kind: "line", points: [[500, 500], [600, 600]], color: "ink", size: 2)], loop: loop), [0])
        // Turned a quarter about its middle, a frame stays the same rectangle, its top now upright.
        let turned = DrawingShapes.applying(DrawingSelection.turning(about: V(200, 150), by: .pi / 2), to: open, width: 1000, height: 6000)
        let c = turned.points.map(DrawingShapes.v)
        XCTAssertEqual(ShapeRecognizer.distance(c[0], c[1]), 200, accuracy: 0.2)
        XCTAssertEqual(ShapeRecognizer.distance(c[1], c[2]), 100, accuracy: 0.2)
        XCTAssertEqual(c[0].x, c[1].x, accuracy: 0.2)
        let doubled = DrawingShapes.applying(DrawingSelection.scaling(about: V(100, 100), by: 2), to: open, width: 1000, height: 6000)
        XCTAssertEqual(doubled.size, 4, "the outline scales with it")
        XCTAssertEqual(doubled.points[2], [500, 300])
        XCTAssertTrue(DrawingShapes.touches(open, V(95, 150), radius: 6))
        XCTAssertFalse(DrawingShapes.touches(open, V(80, 150), radius: 6))
        // Tape: hit along its strip, the last laid first; straight tape made level within 5°.
        let tapes = [Tape(color: "blue", size: 30, points: [[100, 100], [400, 100]]), Tape(color: "red", size: 30, points: [[300, 90], [500, 90]])]
        XCTAssertEqual(DrawingTape.hit(tapes, at: V(350, 100)), 1)
        XCTAssertEqual(DrawingTape.hit(tapes, at: V(150, 112)), 0)
        XCTAssertNil(DrawingTape.hit(tapes, at: V(150, 130)))
        let straight = try! XCTUnwrap(DrawingTape.laid([[100, 100], [250, 108], [400, 112]], straight: true, color: "blue", pattern: "", size: 30, page: Self.page))
        XCTAssertEqual(straight.points, [[100, 100], [DrawingFormat.round1(100 + hypot(300, 12)), 100]])
        let freehand = try! XCTUnwrap(DrawingTape.laid([[100, 100], [250, 140], [400, 100]], straight: false, color: "blue", pattern: "dots", size: 30, page: Self.page))
        XCTAssertEqual(freehand.points.count, 3)
        XCTAssertNil(DrawingTape.laid([[100, 100], [102, 101]], straight: true, color: "blue", pattern: "", size: 30, page: Self.page), "a tap isn't tape")
        XCTAssertEqual(DrawingTape.bounds(tapes[0]), CGRect(x: 85, y: 85, width: 330, height: 30), "half its width all round")
    }

    func testTapeHidesUntilRevealedAndDottedPaper() throws {
        // Ink under tape: hidden, the pixel is the tape's colour; revealed, the ink shows through.
        var d = DrawingData(height: 200, paper: "dotted", strokes: [.init(tool: "pen", color: "#000000", size: 20, points: [[50, 100, 0.5], [350, 100, 0.5]])])
        d.tapes = [Tape(color: "#ff0000", size: 40, points: [[40, 100], [360, 100]])]
        func pixel(_ reveal: Bool) -> (Int, Int, Int) {
            let ctx = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 1600, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 0, y: 200)
            ctx.scaleBy(x: 1, y: -1)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
            ctx.setStrokeColor(gray: 0, alpha: 1)
            ctx.setLineWidth(20)
            ctx.strokeLineSegments(between: [CGPoint(x: 50, y: 100), CGPoint(x: 350, y: 100)])
            DrawingTape.draw(d.tapes[0], in: ctx, dark: false, revealed: reveal)
            let bytes = ctx.data!.assumingMemoryBound(to: UInt8.self)
            let i = (100 * 400 + 200) * 4
            return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        }
        let hidden = pixel(false), shown = pixel(true)
        XCTAssertEqual(hidden.0, 255)
        XCTAssertLessThan(hidden.1, 10)
        XCTAssertLessThan(shown.0, 80, "the ink under it shows")
        // Dotted paper: a dot where grid paper's lines would cross, none on the edges.
        let dots = DrawingFormat.paperDots(width: 1000, height: 200)
        XCTAssertEqual(dots.count, 24 * 4)
        XCTAssertEqual(dots.first, CGPoint(x: 40, y: 40))
        XCTAssertTrue(DrawingFormat.papers.contains("dotted"))
    }

    func testPreviewsAndExportsKeepThem() {
        var d = DrawingData(height: 3000, paper: "plain", strokes: [])
        d.shapes = [Shape(kind: "rect", points: [[100, 2000], [300, 2000], [300, 2100], [100, 2100]], color: "ink", size: 2)]
        d.tapes = [Tape(color: "blue", size: 30, points: [[100, 2500], [600, 2500]])]
        XCTAssertEqual(DrawingPreview.inkBounds(d)?.minY ?? 0, 1999, accuracy: 0.01, "the card shows where they are")
        let preview = DrawingPreview(d)
        XCTAssertEqual(preview.data.shapes.count, 1)
        XCTAssertEqual(d.cropped(to: CGRect(x: 0, y: 2400, width: 1000, height: 200)).tapes.count, 1)
        XCTAssertEqual(d.cropped(to: CGRect(x: 0, y: 2400, width: 1000, height: 200)).shapes.count, 0)
        XCTAssertEqual(HandwritingExport.SheetView.piece(d, CGRect(x: 0, y: 1900, width: 1000, height: 300), lines: false).shapes.count, 1)
        // The export's choice to lift the tape is kept, and off unless chosen.
        var o = HandwritingExport.Options()
        XCTAssertFalse(o.revealTape)
        o.revealTape = true
        XCTAssertTrue(HandwritingExport.Options.decoded(o.json).revealTape)
        XCTAssertFalse(HandwritingExport.Options.decoded("{}").revealTape)
    }

    func testToolsAreKept() throws {
        var tools = DrawingTools()
        tools.select(.shapes)
        tools.shapeKind = "diamond"
        tools.shapeFill = "#bbf7d0"
        tools.setSize(5, at: 1)
        tools.select(.tape)
        tools.tapePattern = "grid"
        tools.tapeStraight = false
        tools.setSize(200, at: 2)
        XCTAssertEqual(tools.tape.sizes[2], 120, "kept within the tape's widths")
        tools.eraseFilter = .tape
        tools.lassoTape = false
        let back = try JSONDecoder().decode(DrawingTools.self, from: JSONEncoder().encode(tools))
        XCTAssertEqual([back.shapeKind, back.shapeFill, back.tapePattern], ["diamond", "#bbf7d0", "grid"])
        XCTAssertEqual(back.shape.sizes[1], 5)
        XCTAssertFalse(back.tapeStraight)
        XCTAssertEqual(back.eraseFilter, .tape)
        XCTAssertFalse(back.lassoTape)
        XCTAssertEqual(back.mode, .tape)
        // A set from before them opens with the defaults; a bad kind or pattern falls back.
        let old = try JSONDecoder().decode(DrawingTools.self, from: Data(#"{"mode":"pen","shapeKind":"star","tapePattern":"plaid"}"#.utf8))
        XCTAssertEqual(old.shape, DrawingTools.defaultShape)
        XCTAssertEqual(old.tape, DrawingTools.defaultTape)
        XCTAssertEqual([old.shapeKind, old.tapePattern], ["auto", ""])
        XCTAssertTrue(old.tapeStraight && old.lassoShapes && old.lassoTape)
    }

    // MARK: The Mac's box

    func store() -> (StrokeStore, DrawingController) {
        let store = StrokeStore()
        let controller = DrawingController()
        store.controller = controller
        store.extras.controller = controller
        store.extras.scale = 1
        controller.surface = store
        return (store, controller)
    }

    func drag(_ s: StrokeStore, _ points: [(Double, Double)], tools: DrawingTools) {
        s.begin([points[0].0, points[0].1, 0.5], tools: tools)
        for p in points.dropFirst() { s.extend([p.0, p.1, 0.5], tools: tools) }
        s.end(height: 700, tools: tools, at: [points.last!.0, points.last!.1, 0.5])
    }

    func testTheMacShapesAndTapeTools() throws {
        let (s, controller) = store()
        var tools = DrawingTools()
        tools.select(.shapes)
        tools.shapeKind = "rect"
        tools.shapeFill = "gold"
        drag(s, [(100, 100), (200, 150), (300, 200)], tools: tools)
        XCTAssertEqual(s.shapeList.count, 1)
        XCTAssertEqual(s.shapeList[0].points, [[100, 100], [300, 100], [300, 200], [100, 200]])
        XCTAssertEqual(s.shapeList[0].fill, "gold")
        XCTAssertEqual(s.shapeList[0].size, tools.size)
        XCTAssertNil(s.currentShape, "the preview goes when it's down")
        // AutoShape: drawn by hand, made clean.
        tools.shapeKind = "auto"
        let circle = GoodNotesToolsTests().loop(centre: V(600, 300), rx: 80, ry: 80)
        drag(s, circle.map { ($0[0], $0[1]) }, tools: tools)
        XCTAssertEqual(s.shapeList.last?.kind, "ellipse")
        // Tape, straight, over the rectangle; a click on it lifts it, and again lays it down.
        tools.select(.tape)
        drag(s, [(80, 150), (200, 152), (320, 150)], tools: tools)
        XCTAssertEqual(s.tapeList.count, 1)
        XCTAssertEqual(s.tapeList[0].points, [[80, 150], [320, 150]])
        drag(s, [(200, 150)], tools: tools)
        XCTAssertEqual(s.tapeList.count, 1, "a click lays no tape")
        XCTAssertEqual(s.extras.revealed, [s.tapeList[0]])
        XCTAssertEqual(controller.revealedTapes, 1)
        drag(s, [(200, 150)], tools: tools)
        XCTAssertTrue(s.extras.revealed.isEmpty)
        // With the lasso too.
        tools.select(.lasso)
        drag(s, [(200, 160)], tools: tools)
        XCTAssertEqual(s.extras.revealed.count, 1)
        s.extras.perform(.revealTape(false), page: CGSize(width: 1000, height: 6000))
        XCTAssertTrue(s.extras.revealed.isEmpty)
        // Each is a step to undo; what's saved has them.
        let page = try DrawingFormat.checked(s.drawing(width: 1000, height: 700, paper: "dotted"))
        XCTAssertEqual([page.shapes.count, page.tapes.count], [2, 1])
        XCTAssertTrue(controller.modified(page, from: DrawingData(height: 700, paper: "dotted", strokes: [])))
        s.undo()
        XCTAssertTrue(s.tapeList.isEmpty)
        s.undo()
        XCTAssertEqual(s.shapeList.count, 1)
        s.redo()
        s.redo()
        XCTAssertEqual([s.shapeList.count, s.tapeList.count], [2, 1])
        XCTAssertTrue(s.hasStrokes, "shapes and tape are writing on the page")
    }

    func testTheMacLassoEraserAndObjectMenuOnThem() throws {
        let (s, controller) = store()
        let size = CGSize(width: 1000, height: 6000)
        s.shapeList = [Shape(kind: "rect", points: frame, color: "ink", size: 2), Shape(kind: "line", points: [[600, 600], [700, 600]], color: "ink", size: 2)]
        s.tapeList = [Tape(color: "blue", size: 30, points: [[100, 300], [300, 300]])]
        var tools = DrawingTools()
        tools.select(.lasso)
        // A loop round the rectangle and the tape takes both; the menu offers the shape's fill and width.
        drag(s, [(80, 80), (320, 80), (320, 330), (80, 330), (80, 80)], tools: tools)
        XCTAssertEqual(s.extras.selectedShapes, [0])
        XCTAssertEqual(s.extras.selectedTapes, [0])
        XCTAssertEqual(controller.selected, 2)
        XCTAssertEqual(controller.menu?.shapes, 1)
        XCTAssertEqual(controller.menu?.tapes, 1)
        XCTAssertEqual(controller.menu?.shapeWidth, 2)
        s.extras.perform(.shapeFill("gold"), page: size)
        XCTAssertEqual(s.shapeList[0].fill, "gold")
        XCTAssertEqual(controller.menu?.shapeFill, "gold")
        s.extras.perform(.shapeWidth(0), page: size)
        XCTAssertEqual(s.shapeList[0].size, 0, "a filled shape can do without an outline")
        s.extras.perform(.shapeFill(nil), page: size)
        XCTAssertEqual(s.shapeList[0].size, 2, "neither fill nor outline would be nothing: the outline comes back")
        s.extras.perform(.recolor("red"), page: size)
        XCTAssertEqual([s.shapeList[0].color, s.tapeList[0].color], ["red", "red"])
        // Dragged from inside: both move.
        drag(s, [(200, 150), (250, 200)], tools: tools)
        XCTAssertEqual(s.shapeList[0].points[0], [150, 150])
        XCTAssertEqual(s.tapeList[0].points[0], [150, 350])
        s.extras.perform(.duplicate, page: size)
        XCTAssertEqual([s.shapeList.count, s.tapeList.count], [3, 2])
        XCTAssertEqual(s.extras.selectedShapes, [2])
        s.extras.perform(.copy, page: size)
        XCTAssertEqual(DrawingController.clipboardShapes.count, 1)
        s.extras.perform(.delete, page: size)
        XCTAssertEqual([s.shapeList.count, s.tapeList.count], [2, 1])
        s.extras.perform(.paste, page: size)
        XCTAssertEqual([s.shapeList.count, s.tapeList.count], [3, 2])
        // Front and Back keep each in its own layer.
        s.extras.perform(.back, page: size)
        XCTAssertEqual(s.extras.selectedShapes, [0])
        XCTAssertEqual(s.shapeList.count, 3)
        s.extras.deselect()
        // A click on a shape chooses it.
        drag(s, [(650, 600)], tools: tools)
        XCTAssertEqual(s.extras.selectedShapes.count, 1)
        s.extras.deselect()
        // The eraser: Tape Only takes the tape and leaves the shapes; Pens Only takes shapes.
        XCTAssertEqual(s.tapeList[0].points, [[198, 398], [398, 398]], "the pasted copy, sent to the back of the tapes")
        tools.select(.eraser)
        tools.eraseFilter = .tape
        drag(s, [(385, 400), (395, 400)], tools: tools)
        XCTAssertEqual(s.tapeList.count, 1)
        XCTAssertEqual(s.shapeList.count, 3)
        tools.eraseFilter = .pens
        drag(s, [(650, 600), (680, 600)], tools: tools)
        XCTAssertEqual(s.shapeList.count, 2, "the line went whole")
        XCTAssertEqual(s.tapeList.count, 1, "pens only leaves tape")
        s.undo()
        XCTAssertEqual(s.shapeList.count, 3)
        // Remove All Tape: one step.
        s.extras.perform(.removeAllTape, page: size)
        XCTAssertTrue(s.tapeList.isEmpty)
        s.undo()
        XCTAssertEqual(s.tapeList.count, 1)
        // Room added above moves them with the page.
        let before = s.shapeList[0].points[0]
        s.shift(dx: 0, dy: 300)
        XCTAssertEqual(s.shapeList[0].points[0], [before[0], before[1] + 300])
    }
}
