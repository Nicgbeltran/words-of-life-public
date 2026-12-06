import AppKit
import PencilKit
import XCTest

/// The drawing box's pens (GoodNotes-style presets, kept between drawings), custom colours in the
/// shared format, the precise eraser, and PencilKit's masked strokes and ball pen.
final class DrawingToolsTests: XCTestCase {
    func testCustomColoursAreLowercaseHex() throws {
        XCTAssertTrue(DrawingFormat.isColor("ink"))
        XCTAssertTrue(DrawingFormat.isColor("#2563eb"))
        for bad in ["#2563EB", "#f00", "2563eb", "#2563eg", "#2563eb0", "pink"] { XCTAssertFalse(DrawingFormat.isColor(bad), bad) }
        let stroke = DrawingData.Stroke(tool: "pen", color: "#2563eb", size: 4, points: [[1, 1, 0.5]])
        XCTAssertEqual(try DrawingFormat.checked(DrawingData(height: 300, paper: "plain", strokes: [stroke])).strokes[0].color, "#2563eb")
        XCTAssertThrowsError(try DrawingFormat.checked(DrawingData(height: 300, paper: "plain",
                                                                   strokes: [.init(tool: "pen", color: "#F00", size: 4, points: [[1, 1, 0.5]])])))
    }

    /// The same shades as server/drawings.py and src/drawing.ts (tests/test_drawings.py checks these too).
    func testDarkPaperShadesOfCustomColours() {
        XCTAssertEqual(DrawingFormat.shades("blue").dark, "#82b4ec")
        XCTAssertEqual(DrawingFormat.shades("#000000").dark, "#f2f2f2")
        XCTAssertEqual(DrawingFormat.shades("#1e40af").dark, "#92a7ec")
        XCTAssertEqual(DrawingFormat.shades("#ca8a04").dark, "#fdd581")
        XCTAssertEqual(DrawingFormat.shades("#f472b6").dark, "#f472b6")  // already light
        XCTAssertEqual(DrawingFormat.shades("#1e40af").light, "#1e40af")
        XCTAssertEqual(DrawingFormat.shades("nonsense").light, "#1f2a25")
    }

    func testThePreciseEraserCutsAStroke() {
        let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 100, 0.5], [500, 100, 0.5]])
        let pieces = DrawingFormat.erasing(line, x: 300, y: 100, radius: 20)
        XCTAssertEqual(pieces.count, 2)
        XCTAssertEqual(pieces[0].points.first?[0], 100)
        XCTAssertEqual(pieces[1].points.last?[0], 500)
        XCTAssertLessThan(pieces[0].points.last![0], 300 - 20)
        XCTAssertGreaterThan(pieces[1].points.first![0], 300 + 20)
        for piece in pieces {
            XCTAssertEqual(piece.color, "ink")
            XCTAssertFalse(piece.points.contains { hypot($0[0] - 300, $0[1] - 100) <= 22 })
        }
        // Missed: the stroke itself. The end: one piece. A dot: gone.
        XCTAssertEqual(DrawingFormat.erasing(line, x: 300, y: 300, radius: 20), [line])
        XCTAssertEqual(DrawingFormat.erasing(line, x: 500, y: 100, radius: 20).count, 1)
        let dot = DrawingData.Stroke(tool: "pen", color: "red", size: 4, points: [[50, 50, 0.5]])
        XCTAssertEqual(DrawingFormat.erasing(dot, x: 52, y: 50, radius: 5), [])
        XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(height: 300, paper: "plain", strokes: pieces)))
    }

    func testDoubleTapGoesToTheEraserAndBack() {
        var tools = DrawingTools()
        tools.select(.marker)
        tools.toggleEraser()
        XCTAssertEqual(tools.mode, .eraser)
        tools.toggleEraser()
        XCTAssertEqual(tools.mode, .marker)
        tools.select(.ball)
        tools.switchToPrevious()
        XCTAssertEqual(tools.mode, .marker)
        tools.switchToPrevious()
        XCTAssertEqual(tools.mode, .ball)
        tools.toggleEraser()
        tools.toggleEraser()
        XCTAssertEqual(tools.mode, .ball)
        // From the eraser with nothing before it: the pen, the ball pen.
        var stuck = DrawingTools()
        stuck.mode = .eraser
        stuck.previous = .eraser
        stuck.toggleEraser()
        XCTAssertEqual(stuck.mode, .ball)
    }

    /// One pen (the author, 2026-10-23: "Remove fountain pen entirely and just have ball pen as my only
    /// pen"): the ball pen is the pen a box opens with, a choice of the fountain pen from any path
    /// takes it up, and it saves as pen strokes no wider than PencilKit's even ink draws. The
    /// fountain pen's presets are left as they were (pen sets and exports keep them).
    func testTheBallPenIsTheOnePen() {
        var tools = DrawingTools()
        XCTAssertEqual(tools.mode, .ball)
        XCTAssertEqual(tools.previous, .ball)
        XCTAssertEqual(tools.color, "ink")
        XCTAssertEqual(tools.size, DrawingTools.defaultBall.currentSize)
        XCTAssertEqual(tools.strokeTool, "pen")
        tools.setColor("#dc2626", at: 2)
        tools.setSize(20, at: 2)
        XCTAssertEqual(tools.size, 4.8)  // 4 points of PencilKit's even ink
        XCTAssertLessThanOrEqual(tools.size * 0.825, PKInkingTool.InkType.monoline.validWidthRange.upperBound)
        tools.select(.marker)
        XCTAssertEqual(tools.strokeTool, "marker")
        tools.select(.pen)
        XCTAssertEqual(tools.mode, .ball, "the fountain pen is never taken up")
        XCTAssertEqual(tools.color, "#dc2626")
        XCTAssertEqual(tools.pen, DrawingTools.defaultPen, "its presets stay as they were")
        tools.restoreColors()
        XCTAssertEqual(tools.ball.colors, DrawingTools.defaultBall.colors)
        // The lasso, Text tool and laser show the pen's colours: the ball pen's.
        tools.ball.colors = ["#2563eb"]
        tools.ball.color = 0
        tools.select(.lasso)
        XCTAssertEqual(tools.color, "#2563eb")
    }

    /// No list of tools offers the fountain pen: the box's toolbar and squeeze palette, and the
    /// Bible's and books' ink bar.
    func testNothingOffersTheFountainPen() {
        XCTAssertFalse(DrawingTools.offeredModes.contains(.pen))
        XCTAssertTrue(DrawingTools.offeredModes.contains(.ball))
        XCTAssertEqual(BiblePen.offered, [.ball, .brush, .pencil])
        XCTAssertEqual(BiblePen.ball.name, "Pen")
        XCTAssertFalse(WritingTip.pencil.words().localizedCaseInsensitiveContains("fountain"))
        // (The box's toolbar names it "Pen (an even line)": WritingRoomUITests and the pen UI tests tap it so.)
    }

    /// What was saved with the fountain pen in hand reads as the pen: the box's set (the tool and
    /// the one before it) and the Bible's ink bar's choice. Nothing is rewritten until a pen changes.
    func testASavedFountainChoiceReadsAsThePen() throws {
        let json = ##"{"mode":"pen","previous":"pen","pen":{"colors":["ink","#2563eb"],"color":1,"sizes":[2,5,8],"size":2}}"##
        let tools = try JSONDecoder().decode(DrawingTools.self, from: Data(json.utf8))
        XCTAssertEqual(tools.mode, .ball)
        XCTAssertEqual(tools.previous, .ball)
        XCTAssertEqual(tools.pen.sizes, [2, 5, 8], "the fountain pen's presets are kept")
        let erasing = try JSONDecoder().decode(DrawingTools.self, from: Data(##"{"mode":"eraser","previous":"pen"}"##.utf8))
        XCTAssertEqual(erasing.mode, .eraser)
        XCTAssertEqual(erasing.previous, .ball)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "DrawingToolsTests.bible"))
        defaults.set(try JSONEncoder().encode(ScriptureInkState.Choice(pen: .pen, color: "blue", size: 1)), forKey: ScriptureInkState.choiceKey)
        var ink = ScriptureInkState()
        ink.loadChoice(defaults)
        XCTAssertEqual(ink.pen, .ball)
        XCTAssertEqual(ink.color, "blue")
        XCTAssertEqual(ScriptureInkState().pen, .ball)
        XCTAssertEqual(InkPen().pen, .ball)
        defaults.removePersistentDomain(forName: "DrawingToolsTests.bible")
    }

    /// A pen set used leaves the pen in hand: it brings presets only.
    func testUsingAPenSetLeavesThePenInHand() {
        var tools = DrawingTools()
        var other = DrawingTools()
        other.ball.colors = ["#16a34a"]
        tools.use(other.pens)
        XCTAssertEqual(tools.mode, .ball)
        XCTAssertEqual(tools.ball.colors, ["#16a34a"])
    }

    /// Strokes already written with the fountain pen stay exactly as drawn: their pressures, widths
    /// and bounds come through PencilKit and back unchanged, and the shared format's width for them
    /// is what it was.
    func testFountainStrokesStayAsWritten() throws {
        let fountain = DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: [[100, 100, 0.1], [160, 120, 0.9], [220, 100, 0.5]])
        let data = DrawingData(width: 1000, height: 700, paper: "plain", strokes: [fountain])
        let pk = PencilConversion.pencilKit(data, width: DrawingFormat.width)
        XCTAssertEqual(pk.strokes.first?.ink.inkType, .pen)
        let back = PencilConversion.strokes(pk, width: DrawingFormat.width, height: 700)
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back[0].tool, "pen")
        XCTAssertEqual(back[0].size, 4)
        XCTAssertEqual(back[0].points.map { $0[2] }.min()!, 0.1, accuracy: 0.02)
        XCTAssertEqual(back[0].points.map { $0[2] }.max()!, 0.9, accuracy: 0.02)
        XCTAssertEqual(DrawingFormat.penWidth(tool: "pen", size: 4, pressure: 0.9), 4 * (0.35 + 0.95 * 0.9), accuracy: 1e-9)
        let bounds = pk.bounds
        XCTAssertEqual(bounds.minX, 100 - 4 * 1.205 / 2, accuracy: 3)
        XCTAssertEqual(bounds.maxX, 220 + 4 * 1.205 / 2, accuracy: 3)
    }

    /// A set saved before the ball pen had its own button: its ball pen comes back chosen, with the
    /// pen's colours to start.
    func testAnOlderSetKeepsItsBallPen() throws {
        let json = ##"{"mode":"pen","previous":"marker","penStyle":"ball","pen":{"colors":["ink","#2563eb"],"color":1,"sizes":[2,5,8],"size":2}}"##
        let tools = try JSONDecoder().decode(DrawingTools.self, from: Data(json.utf8))
        XCTAssertEqual(tools.mode, .ball)
        XCTAssertEqual(tools.ball.colors, ["ink", "#2563eb"])
        XCTAssertEqual(tools.color, "#2563eb")
        XCTAssertEqual(tools.ball.sizes, DrawingTools.defaultBall.sizes)
        XCTAssertEqual(tools.pen.sizes, [2, 5, 8])
        let fountain = try JSONDecoder().decode(DrawingTools.self, from: Data(json.replacingOccurrences(of: "ball", with: "fountain").utf8))
        XCTAssertEqual(fountain.mode, .ball, "a set with the fountain pen in hand opens with the pen")
    }

    func testEachToolKeepsItsOwnPresets() {
        var tools = DrawingTools()
        XCTAssertEqual(tools.color, "ink")
        XCTAssertEqual(tools.size, 2.8)
        tools.setColor("#2563eb", at: 1)
        tools.setSize(3.5, at: 2)
        XCTAssertEqual(tools.color, "#2563eb")
        XCTAssertEqual(tools.size, 3.5)
        tools.select(.marker)
        XCTAssertEqual(tools.color, "gold")
        XCTAssertEqual(tools.size, 22)
        tools.setSize(500, at: 0)
        XCTAssertEqual(tools.size, 60)  // kept in the highlighter's range
        tools.select(.ball)
        XCTAssertEqual(tools.color, "#2563eb")
        XCTAssertEqual(tools.ball.colors, ["ink", "#2563eb", "red"])
        tools.setColor("not a colour", at: 0)
        XCTAssertEqual(tools.ball.colors[0], "ink")
    }

    func testAddingMovingAndRemovingColours() {
        var tools = DrawingTools()
        for i in 0..<20 { tools.addColor(String(format: "#0000%02x", i)) }
        XCTAssertEqual(tools.ball.colors.count, DrawingTools.maxColors)
        XCTAssertEqual(tools.ball.color, DrawingTools.maxColors - 1)
        tools.ball.color = 1
        tools.moveColor(at: 1, by: 1)
        XCTAssertEqual(tools.ball.colors[2], "blue")
        XCTAssertEqual(tools.ball.color, 2)
        tools.removeColor(at: 0)
        XCTAssertEqual(tools.ball.color, 1)
        XCTAssertEqual(tools.color, "blue")
        tools.removeColor(at: 1)  // the chosen one: the next takes its place
        XCTAssertEqual(tools.ball.color, 1)
        while tools.ball.colors.count > 1 { tools.removeColor(at: tools.ball.colors.count - 1) }
        tools.removeColor(at: 0)  // never the last
        XCTAssertEqual(tools.ball.colors.count, 1)
        tools.restoreColors()
        XCTAssertEqual(tools.ball.colors, DrawingTools.defaultBall.colors)
    }

    func testRecentColoursSkipThePresetGrid() {
        var tools = DrawingTools()
        tools.remember("#123456")
        tools.remember("#2563eb")  // in the grid already
        tools.remember("#abcdef")
        tools.remember("#123456")
        XCTAssertEqual(tools.recent, ["#123456", "#abcdef"])
        XCTAssertEqual(Set(DrawingTools.Palette.colors).count, DrawingTools.Palette.colors.count)
        XCTAssertTrue(DrawingTools.Palette.colors.allSatisfy(DrawingFormat.isColor))
    }

    func testThePensAreKeptButNotThePaperOrHeight() throws {
        let defaults = UserDefaults(suiteName: "DrawingToolsTests")!
        defaults.removePersistentDomain(forName: "DrawingToolsTests")
        XCTAssertEqual(DrawingTools.load(defaults), DrawingTools())
        var tools = DrawingTools()
        tools.select(.ball)
        tools.setSize(3, at: 0)
        tools.select(.marker)
        tools.addColor("#38bdf8")
        tools.eraserStyle = .stroke
        tools.height = 2000
        tools.paper = "grid"
        tools.save(defaults)
        var back = DrawingTools.load(defaults)
        XCTAssertEqual(back.mode, .marker)
        XCTAssertEqual(back.marker.colors.last, "#38bdf8")
        XCTAssertEqual(back.previous, .ball)
        XCTAssertEqual(back.ball.sizes[0], 3)
        XCTAssertEqual(back.ball.size, 0)
        XCTAssertEqual(back.eraserStyle, .stroke)
        XCTAssertEqual(back.height, 700)
        XCTAssertEqual(back.paper, "plain")
        defaults.set("lined", forKey: DrawingTools.paperKey)
        back = DrawingTools.load(defaults)
        XCTAssertEqual(back.paper, "lined")
        defaults.removePersistentDomain(forName: "DrawingToolsTests")
    }

    func testADamagedSetStillOpens() throws {
        let json = ##"{"mode":"spray","pen":{"colors":["#ZZZZZZ","red"],"color":9,"sizes":[2,1000,-5],"size":-1},"marker":{"colors":[]},"recent":["#123456","bad"]}"##
        let tools = try JSONDecoder().decode(DrawingTools.self, from: Data(json.utf8))
        XCTAssertEqual(tools.mode, .ball)
        XCTAssertEqual(tools.pen.colors, ["red"])
        XCTAssertEqual(tools.pen.color, 0)
        XCTAssertEqual(tools.pen.sizes, [2, 24, 1])
        XCTAssertEqual(tools.pen.size, 0)
        XCTAssertEqual(tools.marker, DrawingTools.defaultMarker)
        XCTAssertEqual(tools.recent, ["#123456"])
        XCTAssertEqual(try JSONDecoder().decode(DrawingTools.self, from: Data("{}".utf8)), DrawingTools())
    }

    // MARK: PencilKit

    private func line(_ ink: PKInk.InkType, color: NSColor = .black, from: CGFloat = 100, to: CGFloat = 700,
                      mask: NSBezierPath? = nil) -> PKStroke {
        let points = stride(from: 0, through: 60, by: 1).map { i -> PKStrokePoint in
            let t = CGFloat(i) / 60
            return PKStrokePoint(location: CGPoint(x: from + (to - from) * t, y: 200), timeOffset: TimeInterval(i) * 0.01,
                                 size: CGSize(width: 4, height: 4), opacity: 1, force: 0.5 + 3 * t, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(ink, color: color), path: PKStrokePath(controlPoints: points, creationDate: Date()),
                        transform: .identity, mask: mask)
    }

    /// The pixel eraser masks part of a stroke; only the part still showing is kept.
    func testMaskedStrokesKeepOnlyWhatShows() throws {
        let mask = NSBezierPath(rect: CGRect(x: 0, y: 0, width: 300, height: 1000))
        let stroke = line(.pen, mask: mask)
        try XCTSkipIf(stroke.maskedPathRanges.isEmpty, "PencilKit gave no masked ranges for a hand-made mask")
        let back = PencilConversion.strokes(PKDrawing(strokes: [stroke]), width: 1000, height: 500)
        XCTAssertFalse(back.isEmpty)
        let xs = back.flatMap { $0.points.map { $0[0] } }
        XCTAssertEqual(xs.min()!, 100, accuracy: 3)
        XCTAssertLessThan(xs.max()!, 320)
    }

    /// The ball pen draws an even line, kept as a pen stroke at one pressure.
    func testTheBallPenIsKeptEven() {
        let back = PencilConversion.strokes(PKDrawing(strokes: [line(.monoline, color: PencilConversion.inkColor("#2563eb"))]),
                                            width: 1000, height: 500)
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back[0].tool, "pen")
        XCTAssertEqual(back[0].color, "#2563eb")
        XCTAssertTrue(back[0].points.allSatisfy { $0[2] == 0.5 })
        XCTAssertEqual(back[0].size, 4 / 0.825, accuracy: 0.3)
        let round = PencilConversion.pencilKit(DrawingData(height: 500, paper: "plain", strokes: back), width: 1000)
        XCTAssertEqual(PencilConversion.colorName(round.strokes[0].ink.color), "#2563eb")
    }
}
