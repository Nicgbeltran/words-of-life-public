import CoreGraphics
import PencilKit
import XCTest

/// Draw-and-hold shapes and the lasso's geometry (the GoodNotes tools, 2026-10-05).
final class GoodNotesToolsTests: XCTestCase {
    typealias V = SIMD2<Double>

    /// A repeatable hand's wobble.
    struct Wobble {
        var seed: UInt64 = 42
        mutating func next(_ amount: Double) -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (Double(seed >> 33) / Double(1 << 31) - 0.5) * 2 * amount
        }
    }

    func trace(_ path: [V], step: Double = 3, wobble amount: Double = 1.5) -> [[Double]] {
        var w = Wobble()
        var out: [[Double]] = []
        for (a, b) in zip(path, path.dropFirst()) {
            let n = max(1, Int(ShapeRecognizer.distance(a, b) / step))
            for k in 0..<n {
                let p = a + (b - a) * (Double(k) / Double(n))
                out.append([p.x + w.next(amount), p.y + w.next(amount), 0.5 + w.next(0.1)])
            }
        }
        out.append([path.last!.x, path.last!.y, 0.5])
        return out
    }

    func loop(centre: V, rx: Double, ry: Double, degrees: Double = 0, wobble amount: Double = 1.5) -> [[Double]] {
        let t = degrees * .pi / 180
        let path = (0...90).map { k -> V in
            let s = Double(k) / 90 * 2 * .pi
            let (x, y) = (rx * cos(s), ry * sin(s))
            return centre + V(x * cos(t) - y * sin(t), x * sin(t) + y * cos(t))
        }
        return trace(path, wobble: amount)
    }

    // MARK: Shapes

    func testANearlyLevelLineBecomesLevel() {
        guard case .line(let a, let b) = ShapeRecognizer.recognize(trace([V(100, 200), V(500, 212)])) else { return XCTFail() }
        XCTAssertEqual(a.y, b.y, accuracy: 0.01)
        XCTAssertEqual(b.x - a.x, 400, accuracy: 6)
    }

    func testASlopingLineKeepsItsSlope() {
        guard case .line(let a, let b) = ShapeRecognizer.recognize(trace([V(100, 100), V(400, 273)])) else { return XCTFail() }
        XCTAssertEqual(atan2(b.y - a.y, b.x - a.x) * 180 / .pi, 30, accuracy: 2)
    }

    func testARoughRectangleBecomesARectangle() {
        let drawn = trace([V(100, 100), V(500, 108), V(496, 330), V(104, 322), V(100, 100)], wobble: 2)
        guard case .polygon(let corners) = ShapeRecognizer.recognize(drawn) else { return XCTFail("not a polygon") }
        XCTAssertEqual(corners.count, 4)
        for i in 0..<4 {  // right angles
            let (p, q, r) = (corners[(i + 3) % 4], corners[i], corners[(i + 1) % 4])
            XCTAssertEqual(((p - q) * (r - q)).sum(), 0, accuracy: 1)
        }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        XCTAssertEqual(xs.max()! - xs.min()!, 400, accuracy: 12)
        XCTAssertEqual(ys.max()! - ys.min()!, 225, accuracy: 12)
    }

    func testANearSquareBecomesASquare() {
        let drawn = trace([V(100, 100), V(300, 102), V(305, 290), V(98, 296), V(100, 100)], wobble: 2)
        guard case .polygon(let c) = ShapeRecognizer.recognize(drawn) else { return XCTFail() }
        XCTAssertEqual(ShapeRecognizer.distance(c[0], c[1]), ShapeRecognizer.distance(c[1], c[2]), accuracy: 0.5)
    }

    func testATriangle() {
        guard case .polygon(let c) = ShapeRecognizer.recognize(trace([V(300, 100), V(500, 400), V(100, 400), V(300, 100)], wobble: 2))
        else { return XCTFail() }
        XCTAssertEqual(c.count, 3)
    }

    func testACircleAndATurnedEllipse() {
        guard case .ellipse(let c, let rx, let ry, _) = ShapeRecognizer.recognize(loop(centre: V(400, 300), rx: 150, ry: 140))
        else { return XCTFail("circle") }
        XCTAssertEqual(rx, ry)
        XCTAssertEqual(rx, 145, accuracy: 8)
        XCTAssertEqual(c.x, 400, accuracy: 4)
        guard case .ellipse(_, let a, let b, let angle) = ShapeRecognizer.recognize(loop(centre: V(400, 300), rx: 220, ry: 90, degrees: 30))
        else { return XCTFail("ellipse") }
        XCTAssertEqual(max(a, b), 220, accuracy: 12)
        XCTAssertEqual(min(a, b), 90, accuracy: 8)
        let folded = (angle.truncatingRemainder(dividingBy: 180) + 180).truncatingRemainder(dividingBy: 180)
        XCTAssertEqual(folded, 30, accuracy: 4)
    }

    func testATickStaysATickWithStraightSides() {
        guard case .polyline(let c) = ShapeRecognizer.recognize(trace([V(100, 300), V(160, 380), V(330, 150)])) else { return XCTFail() }
        XCTAssertEqual(c.count, 3)
        XCTAssertEqual(c[1].x, 160, accuracy: 8)
    }

    func testWritingAndDotsAreLeftAlone() {
        // A cursive run of loops: not a shape.
        let writing = (0...200).map { k -> [Double] in
            let t = Double(k) / 200
            return [100 + t * 500 + 30 * cos(t * 30), 300 + 40 * sin(t * 30), 0.5]
        }
        XCTAssertNil(ShapeRecognizer.recognize(writing))
        XCTAssertNil(ShapeRecognizer.recognize([[100, 100, 0.5], [102, 101, 0.5]]))
    }

    func testASnappedStrokeKeepsItsPenAndSaves() throws {
        let stroke = DrawingData.Stroke(tool: "pen", color: "#2563eb", size: 5, points: loop(centre: V(400, 300), rx: 150, ry: 150))
        let shape = try XCTUnwrap(ShapeRecognizer.snapped(stroke))
        XCTAssertEqual(shape.tool, "pen")
        XCTAssertEqual(shape.color, "#2563eb")
        XCTAssertEqual(shape.size, 5)
        XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(height: 700, paper: "plain", strokes: [shape])))
        XCTAssertEqual(shape.points.first![0], shape.points.last![0], accuracy: 0.2)  // closed
    }

    // MARK: Lasso

    let strokes: [DrawingData.Stroke] = [
        .init(tool: "pen", color: "ink", size: 4, points: [[100, 100, 0.5], [200, 120, 0.5]]),
        .init(tool: "marker", color: "gold", size: 20, points: [[500, 500, 0.5], [700, 500, 0.5]]),
        .init(tool: "pen", color: "red", size: 4, points: [[150, 150, 0.5]]),
        // Half in, half out of the loop below: not taken.
        .init(tool: "pen", color: "blue", size: 4, points: [[250, 200, 0.5], [350, 200, 0.5], [450, 200, 0.5], [550, 200, 0.5]]),
    ]

    func testTheLassoTakesWhatItEncloses() {
        let loop = [V(50, 50), V(400, 50), V(400, 300), V(50, 300)]
        XCTAssertEqual(DrawingSelection.selected(strokes, loop: loop), [0, 2])
        XCTAssertEqual(DrawingSelection.selected(strokes, loop: DrawingSelection.rectangle(from: V(800, 800), to: V(450, 450))), [1])
        XCTAssertTrue(DrawingSelection.contains(loop, V(60, 60)))
        XCTAssertFalse(DrawingSelection.contains(loop, V(450, 60)))
    }

    func testTheBoxAndItsHandles() throws {
        let box = try XCTUnwrap(DrawingSelection.bounds([strokes[0], strokes[2]]))
        XCTAssertEqual(box, CGRect(x: 98, y: 98, width: 104, height: 54))
        XCTAssertEqual(DrawingSelection.handle(at: V(99, 99), box: box, reach: 10, lift: 30), .corner(0))
        XCTAssertEqual(DrawingSelection.handle(at: V(203, 151), box: box, reach: 10, lift: 30), .corner(2))
        XCTAssertEqual(DrawingSelection.handle(at: V(150, 180), box: box, reach: 10, lift: 30), .rotate, "below the box, as GoodNotes' Rotate")
        XCTAssertEqual(DrawingSelection.handle(at: V(150, 120), box: box, reach: 10, lift: 30), .inside)
        XCTAssertNil(DrawingSelection.handle(at: V(400, 400), box: box, reach: 10, lift: 30))
    }

    func testResizingTurningAndMoving() {
        let box = CGRect(x: 100, y: 100, width: 100, height: 50)
        let (anchor, factor) = DrawingSelection.resizeFactor(box: box, corner: 2, to: V(300, 200))
        XCTAssertEqual(anchor, V(100, 100))
        XCTAssertEqual(factor, 2, accuracy: 0.001)
        let bigger = DrawingSelection.applying(DrawingSelection.scaling(about: anchor, by: factor), to: strokes[0], width: 1000, height: 700)
        XCTAssertEqual(bigger.size, 8)
        XCTAssertEqual(bigger.points[1], [300, 140, 0.5])
        XCTAssertEqual(DrawingSelection.turn(box: box, from: V(150, 50), to: V(250, 125)), .pi / 2, accuracy: 0.001)
        let turned = DrawingSelection.applying(DrawingSelection.turning(about: V(150, 125), by: .pi / 2), to: strokes[0], width: 1000, height: 700)
        XCTAssertEqual(turned.points[0][0], 175, accuracy: 0.1)
        XCTAssertEqual(turned.points[0][1], 75, accuracy: 0.1)
        // Moves stop at the page's edge, and points never leave it.
        XCTAssertEqual(DrawingSelection.clampedMove(V(-500, 40), box: box, width: 1000, height: 700), V(-100, 40))
        let off = DrawingSelection.applying(DrawingSelection.moving(V(-500, 0)), to: strokes[0], width: 1000, height: 700)
        XCTAssertEqual(off.points[0][0], 0)
    }

    // MARK: Settings

    func testTheNewSettingsAreKeptAndOldSetsOpen() throws {
        var tools = DrawingTools()
        XCTAssertTrue(tools.snapShapes)
        XCTAssertEqual(tools.eraseFilter, .everything)
        tools.select(.lasso)
        XCTAssertEqual(tools.color, tools.pen.currentColor)  // the lasso shows the pen's colours
        tools.setColor("#123456", at: 0)  // and changes nothing
        XCTAssertEqual(tools.pen.colors[0], "ink")
        tools.lassoStyle = .rectangle
        tools.eraseFilter = .highlighter
        tools.snapShapes = false
        let back = try JSONDecoder().decode(DrawingTools.self, from: JSONEncoder().encode(tools))
        XCTAssertEqual(back.mode, .lasso)
        XCTAssertEqual(back.lassoStyle, .rectangle)
        XCTAssertEqual(back.eraseFilter, .highlighter)
        XCTAssertFalse(back.snapShapes)
        // A set saved before these existed.
        let old = try JSONDecoder().decode(DrawingTools.self, from: Data(#"{"mode":"marker"}"#.utf8))
        XCTAssertEqual(old.mode, .marker)
        XCTAssertTrue(old.snapShapes)
        XCTAssertEqual(old.lassoStyle, .freehand)
    }

    /// A stroke the lasso resized is saved at its new thickness, as PencilKit draws it.
    func testAResizedStrokeSavesItsNewThickness() {
        let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 6, points: [[100, 100, 0.5], [300, 100, 0.5], [500, 100, 0.5]])
        var stroke = PencilConversion.pencilKit(DrawingData(height: 700, paper: "plain", strokes: [line]), width: 1000).strokes[0]
        stroke.transform = DrawingSelection.scaling(about: .init(100, 100), by: 0.5)
        let back = PencilConversion.strokes(PKDrawing(strokes: [stroke]), width: 1000, height: 700)
        XCTAssertEqual(back[0].size, 3, accuracy: 0.3)
        XCTAssertEqual(back[0].points.last![0], 300, accuracy: 2)
    }

    func testATurnThatWouldLeaveThePageIsBroughtBack() {
        let box = CGRect(x: 60, y: 160, width: 820, height: 100)
        let upright = DrawingSelection.turning(about: .init(470, 210), by: .pi / 2)
        let kept = DrawingSelection.keptOnPage(upright, box: box, width: 1000)
        XCTAssertEqual(box.applying(kept).minY, 0, accuracy: 0.001)
        XCTAssertEqual(box.applying(kept).midX, 470, accuracy: 0.001)
        let off = DrawingSelection.keptOnPage(DrawingSelection.moving(.init(-200, 0)), box: box, width: 1000)
        XCTAssertEqual(box.applying(off).minX, 0, accuracy: 0.001)
    }
}
