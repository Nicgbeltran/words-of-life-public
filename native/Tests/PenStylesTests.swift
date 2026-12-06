import PencilKit
import XCTest

/// GoodNotes' other pens (decision 79): the brush pen, the pencil, dashed and dotted lines in the
/// shared format (as server/drawings.py and src/drawing.ts have them), the pen settings (PenInk),
/// the iPad's PencilKit strokes for them (PencilStyles), and the Mac canvas writing with them.
@MainActor
final class PenStylesFormatTests: XCTestCase {
    let styled = DrawingData(height: 400, paper: "plain", strokes: [
        .init(tool: "pencil", color: "#4b5563", size: 3, points: [[0, 50, 0.2], [10, 50, 0.25], [20, 50, 0.9], [30, 55, 0.9]]),
        .init(tool: "brush", color: "blue", size: 4, points: [[10, 300, 0.1], [60, 300, 0.9]], dash: "dashed"),
        .init(tool: "pen", color: "ink", size: 2, points: [[0, 380, 0.5], [10, 380, 0.5], [20, 380, 0.5]], dash: "dotted"),
        .init(tool: "pencil", color: "red", size: 2, points: [[500, 200, 0.55]]),
        .init(tool: "marker", color: "gold", size: 18, points: [[100, 100, 0.5], [300, 100, 0.5]]),
    ])

    func testToolsAndLineStylesAreCheckedAndKeptOnlyWhenSet() throws {
        let clean = try DrawingFormat.checked(styled)
        XCTAssertEqual(clean.strokes.map(\.tool), ["pencil", "brush", "pen", "pencil", "marker"])
        XCTAssertEqual(clean.strokes.map(\.dash), [nil, "dashed", "dotted", nil, nil])
        XCTAssertEqual(try DrawingFormat.decode(DrawingFormat.encode(clean)), clean)
        // A solid stroke is stored as before: no "dash" key.
        let plain = DrawingData(height: 400, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5]])])
        XCTAssertEqual(String(data: try DrawingFormat.encode(plain), encoding: .utf8),
                       #"{"height":400,"paper":"plain","strokes":[{"color":"ink","points":[[10,10,0.5]],"size":4,"tool":"pen"}],"v":1,"width":1000}"#)
        XCTAssertTrue(String(data: try DrawingFormat.encode(clean), encoding: .utf8)!.contains(#""dash":"dashed""#))
        for stroke in [DrawingData.Stroke(tool: "marker", color: "gold", size: 9, points: [[1, 1, 0.5]], dash: "dashed"),
                       .init(tool: "pencil", color: "ink", size: 3, points: [[1, 1, 0.5]], dash: "dotted"),
                       .init(tool: "pen", color: "ink", size: 3, points: [[1, 1, 0.5]], dash: "wavy"),
                       .init(tool: "crayon", color: "ink", size: 3, points: [[1, 1, 0.5]])] {
            XCTAssertThrowsError(try DrawingFormat.checked(DrawingData(height: 400, paper: "plain", strokes: [stroke])), stroke.tool)
        }
        // The server's exact JSON: the line style after the points (check_drawing's key order).
        let json = StudyExport.serverJSON(clean)
        XCTAssertTrue(json.contains(#"{"tool":"brush","color":"blue","size":4.0,"points":[[10.0,300.0,0.1],[60.0,300.0,0.9]],"dash":"dashed"}"#), json)
        XCTAssertFalse(json.contains(#""points":[[100.0,100.0,0.5],[300.0,100.0,0.5]],"dash""#))
    }

    func testWidthsPiecesAndPencilRunsMatchTheServer() {
        // Expected from server/drawings.py (pen_width, dash_pieces, pencil_runs) for the same strokes.
        XCTAssertEqual(DrawingFormat.penWidth(tool: "brush", size: 4, pressure: 0), 0.32, accuracy: 1e-12)
        XCTAssertEqual(DrawingFormat.penWidth(tool: "brush", size: 4, pressure: 1), 6.8, accuracy: 1e-12)
        XCTAssertEqual(DrawingFormat.penWidth(tool: "pencil", size: 4, pressure: 1), 5)
        let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[0, 0, 0.5], [10, 0, 0.5], [20, 0, 0.5]], dash: "dashed")
        XCTAssertEqual(DrawingFormat.pieces(line).map(\.points), [[[0, 0, 0.5], [5, 0, 0.5]], [[11, 0, 0.5], [16, 0, 0.5]]])
        XCTAssertTrue(DrawingFormat.pieces(line).allSatisfy { $0.dash == nil && $0.tool == "pen" && $0.size == 2 })
        var dotted = line
        dotted.dash = "dotted"
        XCTAssertEqual(DrawingFormat.pieces(dotted).map(\.points), [[[0, 0, 0.5]], [[5, 0, 0.5]], [[10, 0, 0.5]], [[15, 0, 0.5]], [[20, 0, 0.5]]])
        let bend = DrawingData.Stroke(tool: "brush", color: "ink", size: 1, points: [[0, 0, 0.2], [2, 0, 0.4], [2, 4, 0.8]], dash: "dashed")
        let pieces = DrawingFormat.pieces(bend).map(\.points)
        XCTAssertEqual(pieces.count, 2)
        XCTAssertEqual(pieces[0][0], [0, 0, 0.2])
        XCTAssertEqual(pieces[0][1], [2, 0, 0.4])
        for (got, want) in zip(pieces[0][2] + pieces[1][0] + pieces[1][1], [2, 0.5, 0.45, 2, 3.5, 0.75, 2, 4, 0.8]) {
            XCTAssertEqual(got, want, accuracy: 1e-12)
        }
        var solid = line
        solid.dash = nil
        XCTAssertEqual(DrawingFormat.pieces(solid), [solid])
        let (dot, runs) = DrawingFormat.pencilRuns(styled.strokes[0])
        XCTAssertNil(dot)
        XCTAssertEqual(runs.map(\.alpha), [0.42, 0.66, 0.84])
        XCTAssertEqual(runs.map(\.width)[1], 3.15, accuracy: 1e-9)
        XCTAssertEqual(runs.map(\.points.count), [2, 2, 2])
        let single = DrawingFormat.pencilRuns(styled.strokes[3]).dot
        XCTAssertEqual(single?.r ?? 0, 1.05, accuracy: 1e-9)
        XCTAssertEqual(single?.alpha ?? 0, 0.66, accuracy: 1e-9)
    }

    func testSVGIsTheServersOwn() throws {
        // server/drawings.py render_svg for the same drawing, light paper.
        let expected = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 400" width="1000" height="400"><rect width="1000" height="400" fill="#fffdf8"/><g fill="none" stroke="#4b5563" stroke-linejoin="round"><path d="M0 50L10 50" stroke-width="2.55" stroke-opacity="0.19" stroke-linecap="round"/><path d="M0 49.3L10 49.3" stroke-width="0.87" stroke-opacity="0.23" stroke-dasharray="1.6 0.5 0.9 0.4 2.2 0.6 0.7 0.5"/><path d="M0 50L10 50" stroke-width="1.02" stroke-opacity="0.21" stroke-dasharray="0.9 0.7 1.8 0.4 0.6 0.5 1.2 0.6"/><path d="M0 50.7L10 50.7" stroke-width="0.87" stroke-opacity="0.23" stroke-dasharray="2 0.6 0.8 0.5 1.4 0.4 0.6 0.7"/><path d="M10 50L20 50" stroke-width="3.15" stroke-opacity="0.3" stroke-linecap="round"/><path d="M10 49.1L20 49.1" stroke-width="1.07" stroke-opacity="0.36" stroke-dasharray="1.6 0.5 0.9 0.4 2.2 0.6 0.7 0.5"/><path d="M10 50L20 50" stroke-width="1.26" stroke-opacity="0.33" stroke-dasharray="0.9 0.7 1.8 0.4 0.6 0.5 1.2 0.6"/><path d="M10 50.9L20 50.9" stroke-width="1.07" stroke-opacity="0.36" stroke-dasharray="2 0.6 0.8 0.5 1.4 0.4 0.6 0.7"/><path d="M20 50L30 55" stroke-width="3.6" stroke-opacity="0.38" stroke-linecap="round"/><path d="M20.5 49.1L30.5 54.1" stroke-width="1.22" stroke-opacity="0.46" stroke-dasharray="1.6 0.5 0.9 0.4 2.2 0.6 0.7 0.5"/><path d="M20 50L30 55" stroke-width="1.44" stroke-opacity="0.42" stroke-dasharray="0.9 0.7 1.8 0.4 0.6 0.5 1.2 0.6"/><path d="M19.5 50.9L29.5 55.9" stroke-width="1.22" stroke-opacity="0.46" stroke-dasharray="2 0.6 0.8 0.5 1.4 0.4 0.6 0.7"/></g><g fill="none" stroke="#2f6fb5" stroke-linecap="round" stroke-linejoin="round"><path d="M10 300L20 300" stroke-width="1.5"/><path d="M32 300L42 300" stroke-width="4"/><path d="M54 300L60 300" stroke-width="6"/></g><g fill="none" stroke="#1f2a25" stroke-linecap="round" stroke-linejoin="round"><circle cx="0" cy="380" r="0.8" fill="#1f2a25" stroke="none"/><circle cx="5" cy="380" r="0.8" fill="#1f2a25" stroke="none"/><circle cx="10" cy="380" r="0.8" fill="#1f2a25" stroke="none"/><circle cx="15" cy="380" r="0.8" fill="#1f2a25" stroke="none"/><circle cx="20" cy="380" r="0.8" fill="#1f2a25" stroke="none"/></g><g fill="none" stroke="#c0392b" stroke-linejoin="round"><circle cx="500" cy="200" r="1.1" fill="#c0392b" fill-opacity="0.53" stroke="none"/></g><g fill="none" stroke="#d9a900" stroke-linecap="round" stroke-linejoin="round" opacity="0.35"><path d="M100 100L300 100" stroke-width="18"/></g></svg>"##
        XCTAssertEqual(DrawingFormat.svg(try DrawingFormat.checked(styled)), expected)
    }

    /// The pictures draw each pen's look: a dashed line leaves its gaps clear; the pencil is lighter
    /// than the pen at the same place; the brush is fuller where it's pressed.
    func testPicturesDrawDashesGrainAndTheBrush() throws {
        func image(_ strokes: [DrawingData.Stroke]) throws -> CGImage {
            let cg = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            cg.setFillColor(gray: 1, alpha: 1)
            cg.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
            for s in strokes { StrokeArt.draw(s, in: cg, dark: false) }
            return try XCTUnwrap(cg.makeImage())
        }
        func darkness(_ image: CGImage, x: ClosedRange<Int>, y: ClosedRange<Int>) -> Double {
            let data = image.dataProvider!.data! as Data
            var total = 0.0, n = 0.0
            for yy in y { for xx in x { total += 1 - Double(data[yy * image.bytesPerRow + xx]) / 255; n += 1 } }
            return total / n
        }
        // A dashed pen at size 4: dashes 10 long every 22 (round ends add 1.65 either side).
        let dashed = try image([.init(tool: "pen", color: "ink", size: 4, points: [[0, 50, 0.5], [200, 50, 0.5]], dash: "dashed")])
        XCTAssertGreaterThan(darkness(dashed, x: 3...7, y: 49...50), 0.6)
        XCTAssertLessThan(darkness(dashed, x: 14...18, y: 48...51), 0.05)  // in the gap
        let pen = try image([.init(tool: "pen", color: "ink", size: 4, points: [[0, 50, 0.5], [200, 50, 0.5]])])
        let pencil = try image([.init(tool: "pencil", color: "ink", size: 4, points: [[0, 50, 0.5], [200, 50, 0.5]])])
        XCTAssertGreaterThan(darkness(pen, x: 20...180, y: 49...50), darkness(pencil, x: 20...180, y: 49...50) + 0.15)
        XCTAssertGreaterThan(darkness(pencil, x: 20...180, y: 49...50), 0.2)
        let brush = try image([.init(tool: "brush", color: "ink", size: 6, points: [[0, 50, 0.05], [100, 50, 0.05], [100.5, 50, 0.95], [200, 50, 0.95]])])
        XCTAssertLessThan(darkness(brush, x: 20...80, y: 45...46), 0.05)  // a hairline where light
        XCTAssertGreaterThan(darkness(brush, x: 120...180, y: 45...46), 0.6)  // bold where pressed
    }
}

final class PenInkTests: XCTestCase {
    func tools(_ mode: DrawingTools.Mode, _ change: (inout DrawingTools) -> Void = { _ in }) -> DrawingTools {
        var t = DrawingTools()
        t.select(mode)
        // The fountain pen's ink (no longer offered, so `select` takes the ball pen for it) is
        // still PenInk's to test as it was.
        t.mode = mode
        change(&t)
        return t
    }

    func testPressureSensitivityAndEvenPens() {
        XCTAssertEqual(PenInk.gain(0.5), 1)
        XCTAssertEqual(PenInk.gain(0), 0.25)
        XCTAssertEqual(PenInk.gain(1), 1.75)
        func pressures(_ t: DrawingTools) -> [Double] {
            var ink = PenInk(tools: t, pressure: true)
            ink.add(x: 0, y: 0, pressure: 0.1)
            ink.add(x: 10, y: 0, pressure: 0.9)
            return ink.finished().points.map { $0[2] }
        }
        XCTAssertEqual(pressures(tools(.pen)), [0.1, 0.9])  // as it comes, at the middle setting
        let least = pressures(tools(.pen) { $0.penFeel.sensitivity = 0 })
        XCTAssertEqual(least[0], 0.4, accuracy: 1e-9)  // still follows pressure a little (GoodNotes' Min)
        XCTAssertEqual(least[1], 0.6, accuracy: 1e-9)
        XCTAssertEqual(pressures(tools(.brush) { $0.brushFeel.sensitivity = 1 }), [0, 1])
        XCTAssertEqual(pressures(tools(.ball)), [0.5, 0.5])
        XCTAssertEqual(pressures(tools(.marker)), [0.5, 0.5])
        let ink = PenInk(tools: tools(.brush) { $0.setStyle(.dotted, at: $0.presets.size) }, pressure: true)
        XCTAssertEqual([ink.tool, ink.dash], ["brush", "dotted"])
        XCTAssertNil(PenInk(tools: tools(.pencil), pressure: true).dash)
        XCTAssertNil(PenInk(tools: tools(.marker) { $0.marker.styles = [.dashed, .dashed, .dashed] }, pressure: true).dash)
    }

    func testStabilizationSmoothsShakesAndEndsWhereThePenLifted() {
        func written(_ amount: Double) -> DrawingData.Stroke {
            var ink = PenInk(tools: tools(.pen) { $0.penFeel.stabilization = amount }, pressure: false)
            for i in 0...200 { ink.add(x: Double(i) * 2, y: 300 + (i % 2 == 0 ? 2.5 : -2.5)) }
            return ink.finished()
        }
        func wobble(_ s: DrawingData.Stroke) -> Double {
            // How far the line strays from y = 300 along its middle.
            let middle = s.points.filter { $0[0] > 40 && $0[0] < 360 }
            return middle.map { abs($0[1] - 300) }.reduce(0, +) / Double(max(1, middle.count))
        }
        let raw = written(0), steady = written(0.8)
        XCTAssertGreaterThan(wobble(raw), 2)
        XCTAssertLessThan(wobble(steady), 0.6)
        XCTAssertEqual(steady.points.last![0], 400, accuracy: 0.01)
        XCTAssertEqual(steady.points.last![1], 302.5, accuracy: 0.01)
        XCTAssertLessThanOrEqual(steady.points.count, PenInk.mostPoints)
        // The line trails the pen while it's written.
        var live = PenInk(tools: tools(.pen) { $0.penFeel.stabilization = 1 }, pressure: false)
        for i in 0...50 { live.add(x: Double(i) * 4, y: 100) }
        XCTAssertLessThan(live.stroke.points.last![0], 195)
    }

    func testStraightHighlighterAndTheMouseBrush() {
        var marker = PenInk(tools: tools(.marker) { $0.straightMarker = true }, pressure: false)
        for i in 0...40 { marker.add(x: 100 + Double(i) * 10, y: 200 + sin(Double(i)) * 15) }
        XCTAssertEqual(marker.stroke.points.count, 2)
        XCTAssertEqual(marker.finished().points, [[100, 200, 0.5], [500, 200 + sin(40) * 15, 0.5]])
        XCTAssertEqual(marker.finished().tool, "marker")
        // A mouse's brush: slow is full, fast is fine, and it tapers as it lifts.
        var brush = PenInk(tools: tools(.brush), pressure: false)
        XCTAssertTrue(brush.speedPressure)
        var time = 0.0, x = 0.0
        for i in 0...60 {
            // 2 units every 50 ms (40 a second), then 8 every 8 ms (1000 a second).
            time += i < 30 ? 0.05 : 0.008
            x += i < 30 ? 2 : 8
            brush.add(x: x, y: 100, time: time)
        }
        let done = brush.finished().points
        let slow = done.filter { $0[0] > 22 && $0[0] < 58 }.map { $0[2] }, fast = done.filter { $0[0] > 160 && $0[0] < 290 }.map { $0[2] }
        XCTAssertGreaterThan(slow.min()!, 0.7)
        XCTAssertLessThan(fast.max()!, 0.4)
        XCTAssertLessThan(done.last![2], done[done.count - 4][2])
        XCTAssertFalse(PenInk(tools: tools(.brush), pressure: true).speedPressure)
    }

    func testWhichPensTheIPadDrawsItself() {
        XCTAssertFalse(PenInk.needsOwnInk(tools(.pen)))
        XCTAssertFalse(PenInk.needsOwnInk(tools(.ball)))
        XCTAssertFalse(PenInk.needsOwnInk(tools(.marker)))
        XCTAssertFalse(PenInk.needsOwnInk(tools(.pencil)))
        XCTAssertTrue(PenInk.needsOwnInk(tools(.brush)))
        XCTAssertTrue(PenInk.needsOwnInk(tools(.pen) { $0.setStyle(.dashed, at: $0.presets.size) }))
        XCTAssertFalse(PenInk.needsOwnInk(tools(.pen) { $0.setStyle(.dashed, at: ($0.presets.size + 1) % 3) }))  // another preset's
        XCTAssertTrue(PenInk.needsOwnInk(tools(.pen) { $0.penFeel.sensitivity = 0.8 }))
        XCTAssertTrue(PenInk.needsOwnInk(tools(.ball) { $0.ballFeel.stabilization = 0.3 }))
        XCTAssertFalse(PenInk.needsOwnInk(tools(.ball) { $0.ballFeel.sensitivity = 0.9 }))  // the ball pen has no pressure
        XCTAssertTrue(PenInk.needsOwnInk(tools(.marker) { $0.straightMarker = true }))
        // A PencilKit stroke from the Zoom Window's strip, as the pen in hand writes it.
        let strip = DrawingData.Stroke(tool: "pen", color: "blue", size: 3, points: [[0, 0, 0.2], [20, 0, 0.8], [40, 5, 0.6]])
        let brushed = PenInk(tools: tools(.brush) { $0.setStyle(.dashed, at: $0.presets.size) }, pressure: true).applied(to: strip)
        XCTAssertEqual([brushed.tool, brushed.dash], ["brush", "dashed"])
        XCTAssertEqual(brushed.points.first, [0, 0, 0.2])
    }
}

final class PenToolsTests: XCTestCase {
    func testNewSettingsAreKeptAndOlderSetsStillOpen() throws {
        var t = DrawingTools()
        t.select(.brush)
        t.setStyle(.dashed, at: t.brush.size)
        t.brushFeel = .init(sensitivity: 0.9, stabilization: 0.4)
        t.markerFeel.stabilization = 0.2
        t.straightMarker = true
        t.pencil.colors = ["#4b5563"]
        let back = try JSONDecoder().decode(DrawingTools.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(back.mode, .brush)
        XCTAssertEqual(back.brush.styles, [.solid, .solid, .solid, .dashed, .solid])
        XCTAssertEqual(back.dash, "dashed")
        XCTAssertEqual(back.brushFeel, .init(sensitivity: 0.9, stabilization: 0.4))
        XCTAssertEqual(back.markerFeel.stabilization, 0.2)
        XCTAssertTrue(back.straightMarker)
        XCTAssertEqual(back.pencil.colors, ["#4b5563"])
        XCTAssertEqual(back.strokeTool, "brush")
        // A set saved before the new pens: defaults for them, everything else as it was.
        let old = ##"{"mode":"ball","pen":{"colors":["ink","#2563eb"],"color":1,"sizes":[2,5,8],"size":2},"marker":{"colors":["gold"],"color":0,"sizes":[14,22,32],"size":0}}"##
        let read = try JSONDecoder().decode(DrawingTools.self, from: Data(old.utf8))
        XCTAssertEqual(read.mode, .ball)
        XCTAssertEqual(read.brush, DrawingTools.defaultBrush)
        XCTAssertEqual(read.pencil, DrawingTools.defaultPencil)
        XCTAssertEqual(read.penFeel, DrawingTools.Feel())
        XCTAssertEqual(read.pen.styles, [.solid, .solid, .solid])
        XCTAssertFalse(read.straightMarker)
        // Presets without a style are written as before (a pen set's JSON doesn't change).
        let presets = String(data: try JSONEncoder().encode(DrawingTools.defaultPen), encoding: .utf8)!
        XCTAssertFalse(presets.contains("styles"))
        // A feel out of range is brought back into it.
        let feel = try JSONDecoder().decode(DrawingTools.Feel.self, from: Data(#"{"sensitivity":7,"stabilization":-1}"#.utf8))
        XCTAssertEqual(feel, .init(sensitivity: 1, stabilization: 0))
        // Only the pens and the brush take a line style; the highlighter's stays solid.
        var m = DrawingTools()
        m.select(.marker)
        m.setStyle(.dotted, at: 0)
        XCTAssertEqual(m.marker.styles, [.solid, .solid, .solid])
    }

    func testPenSetsCarryTheBrushAndPencilAndLeaveThemBeWhenOlder() throws {
        var t = DrawingTools()
        t.brush.colors = ["red"]
        t.brush.styles = [.dotted, .solid, .solid, .solid, .solid]
        let set = PenSet(name: "Sermon pens", pens: t.pens)
        XCTAssertEqual(set.pens?.brush?.colors, ["red"])
        XCTAssertEqual(set.pens?.brush?.styles, [.dotted, .solid, .solid, .solid, .solid])
        // A set from before the brush and pencil: choosing it leaves this device's as they are.
        let older = PenSet(name: "Older", pens: t.pens)
        older.pensJSON = #"{"ball":{"color":0,"colors":["ink"],"size":1,"sizes":[1.8,2.8,4.2]},"eraserSizes":[10,24,48],"marker":{"color":0,"colors":["gold"],"size":1,"sizes":[14,22,32]},"pen":{"color":0,"colors":["blue"],"size":1,"sizes":[2.5,4,7]}}"#
        let pens = try XCTUnwrap(older.pens)
        XCTAssertNil(pens.brush)
        var device = DrawingTools()
        device.brush.colors = ["purple"]
        device.use(pens)
        XCTAssertEqual(device.brush.colors, ["purple"])
        XCTAssertEqual(device.pen.colors, ["blue"])
    }
}

/// The iPad's PencilKit strokes for the new pens (PencilStyles, PencilConversion): a brush or a
/// dashed line made from the format comes back as it went in; the pencil is PencilKit's pencil.
final class PencilStylesTests: XCTestCase {
    func testStyledStrokesComeBackAsTheyWent() throws {
        var points: [[Double]] = []
        for i in 0...40 {
            let t = Double(i) / 40
            points.append([DrawingFormat.round1(100 + t * 500), DrawingFormat.round1(200 + sin(t * .pi * 2) * 30), (0.1 + 0.8 * sin(t * .pi) * 100).rounded() / 100])
        }
        let original = DrawingData(height: 500, paper: "plain", strokes: [
            .init(tool: "brush", color: "blue", size: 5, points: points, dash: "dashed"),
            .init(tool: "pen", color: "ink", size: 3, points: points.map { [$0[0], $0[1] + 100, $0[2]] }, dash: "dotted"),
            .init(tool: "brush", color: "red", size: 6, points: points.map { [$0[0], $0[1] + 200, $0[2]] }),
            .init(tool: "pencil", color: "ink", size: 4, points: points.map { [$0[0], $0[1] + 250, $0[2]] }),
        ])
        let pk = PencilConversion.pencilKit(original, width: DrawingFormat.width)
        XCTAssertEqual(pk.strokes.map(\.ink.inkType), [.pen, .pen, .pen, .pencil])
        XCTAssertEqual(pk.strokes.map { PencilStyles.styles($0)?.tool }, ["brush", "pen", "brush", nil])
        XCTAssertEqual(pk.strokes.map { PencilStyles.styles($0)?.dash }, ["dashed", "dotted", nil, nil])
        XCTAssertNotNil(pk.strokes[0].mask)
        XCTAssertNil(pk.strokes[2].mask)
        for i in 0..<2 {  // all of it shows
            let pts = PencilStyles.points(pk.strokes[i].path), at = DrawingFormat.along(pts)
            let shown = PencilStyles.shown(pk.strokes[i], along: at, points: pts)
            XCTAssertNil(DrawingFormat.dashedRuns(original.strokes[i], showing: shown), "stroke \(i): \(shown)")
        }
        let back = try DrawingFormat.checked(DrawingData(height: 500, paper: "plain",
                                                         strokes: PencilConversion.strokes(pk, width: DrawingFormat.width, height: 500)))
        XCTAssertEqual(back.strokes.map(\.tool), ["brush", "pen", "brush", "pencil"])
        XCTAssertEqual(back.strokes.map(\.dash), ["dashed", "dotted", nil, nil])
        XCTAssertEqual(back.strokes.map(\.size), [5, 3, 6, 4])
        // Made from the format, so its own points come back (rounded as stored).
        for i in 0..<3 { XCTAssertEqual(back.strokes[i].points, original.strokes[i].points, "stroke \(i)") }
        XCTAssertEqual(back.strokes[3].points.first![0], 100, accuracy: 2)
        XCTAssertEqual(back.strokes[3].size, 4, accuracy: 0.6)
        // Moved with the lasso: the marks and masks go with it.
        var moved = pk.strokes[0]
        moved.transform = CGAffineTransform(translationX: 30, y: 10)
        let shifted = PencilConversion.strokes(PKDrawing(strokes: [moved]), width: DrawingFormat.width, height: 500)
        XCTAssertEqual(shifted.first?.dash, "dashed")
        XCTAssertEqual(shifted.first?.points.first?[0] ?? 0, 130, accuracy: 0.01)
        // Recoloured (the lasso changes the ink): still marked.
        var recoloured = pk.strokes[0]
        recoloured.ink = PKInk(recoloured.ink.inkType, color: PencilConversion.inkColor("green"))
        XCTAssertEqual(PencilStyles.styles(recoloured)?.dash, "dashed")
        // A stroke PencilKit drew itself isn't taken for a styled one.
        var own = pk.strokes[2]
        own.randomSeed = 12345
        XCTAssertNil(PencilStyles.styles(own))
    }

    /// PencilKit's pixel eraser narrows the mask: the dashes still a gap apart stay one dashed line,
    /// and where whole dashes were taken the line comes back as two.
    func testErasedDashedLineSplitsWhereDashesWereTaken() throws {
        let line = DrawingData(height: 500, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: (0...60).map { [100 + Double($0) * 10, 200, 0.5] }, dash: "dashed"),
        ])
        var stroke = PencilConversion.pencilKit(line, width: DrawingFormat.width).strokes[0]
        // Rub out x 290–370: the dashes at 298–308, 320–330 and 342–352 go, and the one at 364–374
        // loses its first 6 units.
        let mask = try XCTUnwrap(stroke.mask).cgPath
        let rubbed = mask.subtracting(CGPath(rect: CGRect(x: 290, y: 150, width: 80, height: 100), transform: nil))
        stroke.mask = InkMask(cgPath: rubbed)
        let back = PencilConversion.strokes(PKDrawing(strokes: [stroke]), width: DrawingFormat.width, height: 500)
        XCTAssertEqual(back.count, 3)
        XCTAssertTrue(back.allSatisfy { $0.dash == "dashed" && $0.tool == "pen" })
        // The dashes before, ending at the last whole one; what's left of the cut one; the rest,
        // starting at the next dash's start, so every dash is where it was.
        XCTAssertEqual(back[0].points.first![0], 100, accuracy: 0.01)
        XCTAssertEqual(back[0].points.last![0], 286, accuracy: 0.01)
        XCTAssertEqual(back[1].points.first![0], 370, accuracy: 0.6)
        XCTAssertEqual(back[1].points.last![0], 374, accuracy: 0.01)
        XCTAssertEqual(back[2].points.first![0], 386, accuracy: 0.01)
        XCTAssertEqual(back[2].points.last![0], 700, accuracy: 0.01)

        // As PencilKit's eraser leaves it on the iPad: a stroke for each dash still showing, made
        // at the same moment. The dashes a gap apart are one line; where some were taken, two.
        var original = PencilConversion.pencilKit(line, width: DrawingFormat.width).strokes[0]
        original.mask = InkMask(cgPath: mask)
        func dash(_ x: Double) -> PKStroke {
            var piece = original
            piece.mask = InkMask(cgPath: mask.intersection(CGPath(rect: CGRect(x: x - 4, y: 150, width: 20, height: 100), transform: nil)))
            return piece
        }
        let all = (0..<28).map { dash(100 + Double($0) * 22) }
        let whole = PencilConversion.strokes(PKDrawing(strokes: all), width: DrawingFormat.width, height: 500)
        XCTAssertEqual(whole.count, 1)
        XCTAssertEqual(whole.first?.dash, "dashed")
        XCTAssertEqual(whole.first?.points, line.strokes[0].points, "every dash showing: the line itself")
        // In no order, as PencilKit leaves them.
        let left = (0..<28).filter { $0 != 9 && $0 != 10 }
        let cut = PencilConversion.strokes(PKDrawing(strokes: (left.filter { $0 % 2 == 1 } + left.filter { $0 % 2 == 0 }.reversed()).map { all[$0] }),
                                           width: DrawingFormat.width, height: 500)
        XCTAssertEqual(cut.count, 2)
        XCTAssertEqual(cut[0].points.first![0], 100, accuracy: 0.01)
        XCTAssertEqual(cut[0].points.last![0], 286, accuracy: 0.01)
        XCTAssertEqual(cut[1].points.first![0], 342, accuracy: 0.01)
        XCTAssertTrue(cut.allSatisfy { s in zip(s.points, s.points.dropFirst()).allSatisfy { $0[0] <= $1[0] } }, "in order along the line")
        // Strokes made apart, though their ends meet, stay apart.
        var other = all[1]
        other.path = PKStrokePath(controlPoints: Array(other.path), creationDate: other.path.creationDate.addingTimeInterval(1))
        XCTAssertEqual(PencilConversion.strokes(PKDrawing(strokes: [all[0], other]), width: DrawingFormat.width, height: 500).count, 2)
    }
}

/// gpt-6.1-sol's review of the pens lane (2026-10-09): each finding held by a test.
final class PenReviewTests: XCTestCase {
    /// Saved, then opened (made into PencilKit's strokes again) and saved again, `times` times.
    func reopened(_ strokes: [DrawingData.Stroke], times: Int = 3) -> [DrawingData.Stroke] {
        var now = strokes
        for _ in 0..<times {
            let pk = PencilConversion.pencilKit(DrawingData(height: 600, paper: "plain", strokes: now), width: DrawingFormat.width)
            now = (try? DrawingFormat.checked(DrawingData(height: 600, paper: "plain",
                                                          strokes: PencilConversion.strokes(pk, width: DrawingFormat.width, height: 600))))?.strokes ?? []
        }
        return now
    }

    /// Where ink shows along y = 200, in x, to a tenth: the pictures' dashes.
    func inked(_ strokes: [DrawingData.Stroke]) -> Set<Int> {
        var xs = Set<Int>()
        for s in strokes {
            for piece in DrawingFormat.pieces(s) {
                let pts = piece.points
                if pts.count == 1 { xs.insert(Int((pts[0][0] * 10).rounded())); continue }
                for (a, b) in zip(pts, pts.dropFirst()) {
                    var x = a[0]
                    while x <= b[0] + 1e-9 { xs.insert(Int((x * 10).rounded())); x += 0.1 }
                }
            }
        }
        return xs
    }

    /// 1. Erased ink stays erased: a size-4 dashed pen with three units erased from its tail (or a
    /// cut inside a dash) comes back from saving and reopening with those units still gone, and
    /// every dash left where it was.
    func testErasedEndsAndCutsStayErasedThroughSaveAndReopen() throws {
        let original = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 200, 0.5], [282, 200, 0.5]], dash: "dashed")
        // Dashes 10 long every 22: the last is 276–282 (cut short by the line's end).
        var stroke = PencilConversion.pencilKit(DrawingData(height: 600, paper: "plain", strokes: [original]), width: DrawingFormat.width).strokes[0]
        let mask = try XCTUnwrap(stroke.mask).cgPath
        // PencilKit's pixel eraser takes the line from x 279 on: three units of its tail.
        stroke.mask = InkMask(cgPath: mask.subtracting(CGPath(rect: CGRect(x: 279, y: 150, width: 20, height: 100), transform: nil)))
        let saved = save([stroke])
        let ends = saved.map { $0.points.last![0] }
        XCTAssertLessThanOrEqual(ends.max() ?? 999, 279.6, "the erased tip came back: \(ends)")
        let before = inked([original]).filter { $0 < 2785 }
        XCTAssertEqual(inked(saved).filter { $0 < 2785 }, before, "only the erased tip is gone, every dash where it was")
        XCTAssertEqual(inked(reopened(saved)), inked(saved), "and it stays gone when reopened and saved again")

        // A cut inside a dash (x 146–149 of the dash at 144–154): both sides of it stay, nothing more.
        var inside = PencilConversion.pencilKit(DrawingData(height: 600, paper: "plain", strokes: [original]), width: DrawingFormat.width).strokes[0]
        inside.mask = InkMask(cgPath: mask.subtracting(CGPath(rect: CGRect(x: 146, y: 150, width: 3, height: 100), transform: nil)))
        let cut = save([inside])
        XCTAssertEqual(cut.count, 3)
        let gone = inked([original]).subtracting(inked(cut))
        XCTAssertFalse(gone.isEmpty)
        XCTAssertTrue(gone.allSatisfy { (1455...1495).contains($0) }, "only the cut: \(gone.sorted())")
        XCTAssertTrue(inked(cut).isSubset(of: inked([original])), "no dash moved")
        XCTAssertEqual(inked(reopened(cut)), inked(cut))

        // The same line as PencilKit's eraser leaves it: a stroke for each part still showing.
        let shown = stroke.maskedPathRanges
        let parts = shown.map { r -> PKStroke in
            var part = stroke
            let a = stroke.path.interpolatedLocation(at: r.lowerBound).x, b = stroke.path.interpolatedLocation(at: r.upperBound).x
            part.mask = InkMask(cgPath: mask.intersection(CGPath(rect: CGRect(x: a - 0.2, y: 150, width: b - a + 0.4, height: 100), transform: nil)))
            return part
        }
        XCTAssertGreaterThan(parts.count, 4)
        let split = save(parts.reversed())
        XCTAssertEqual(split.count, 1)
        XCTAssertLessThanOrEqual(split[0].points.last![0], 279.6)
        XCTAssertEqual(inked(split).filter { $0 < 2785 }, before)

        // The Mac's eraser (and the iPad's filtered one) on the format: the same.
        let erased = DrawingFormat.erasing(original, x: 285, y: 200, radius: 4)
        XCTAssertEqual(erased.count, 1)
        XCTAssertEqual(erased[0].points.last![0], 279, accuracy: 1e-9)
        XCTAssertEqual(inked(erased).filter { $0 < 2785 }, before)
        let middle = DrawingFormat.erasing(original, x: 147.5, y: 200, radius: 0.5)  // x 145–150
        XCTAssertEqual(middle.map { $0.points.first![0] }, [100, 150, 166])
        XCTAssertTrue(inked(middle).isSubset(of: inked([original])), "no dash moved")
        XCTAssertEqual(DrawingFormat.erasing(original, x: 138, y: 200, radius: 1), [original], "a circle in a gap takes nothing")
    }

    /// PencilKit's own eraser on the iPad, twice: across a dashed line's middle, then along its tail
    /// (`PenUITests`, the drawing as PencilKit held it, its dashed strokes only). One cut dash's mask
    /// holds x 693–697, but its `maskedPathRanges` say the line shows from its start to 697: read
    /// from those, the middle came back. Read from what the masks hold, the middle stays erased.
    func testPencilKitsEraserTwiceKeepsTheMiddleErased() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "../../tests/fixtures/pencilkit-dashed-erased-twice.pkdrawing").standardizedFileURL
        let drawing = try PKDrawing(data: Data(contentsOf: file))
        XCTAssertEqual(drawing.strokes.count, 23)
        let liar = try XCTUnwrap(drawing.strokes.first { $0.mask!.bounds.minX > 690 })
        XCTAssertEqual(liar.maskedPathRanges.first?.lowerBound ?? 1, 0, accuracy: 0.01, "PencilKit still says this dash shows from the start")
        let pts = PencilStyles.points(liar.path), at = DrawingFormat.along(pts)
        XCTAssertTrue(PencilStyles.shown(liar, along: at, points: pts).allSatisfy { at[0] + 500 < $0.lowerBound }, "only its own place")
        func save(_ d: PKDrawing) -> [DrawingData.Stroke] {
            (try? DrawingFormat.checked(DrawingData(height: 2000, paper: "plain", strokes: PencilConversion.strokes(d, width: DrawingFormat.width, height: 2000))))?.strokes ?? []
        }
        let saved = save(drawing)
        XCTAssertEqual(saved.count, 3)
        for (piece, x) in zip(saved, [190.2, 502, 520.2]) {
            XCTAssertEqual(piece.points.first![0], x, accuracy: 0.3, "the pieces either side of the cut, and a cut dash")
        }
        let ink = inked(saved)
        XCTAssertTrue(ink.contains(1950) && ink.contains(5250) && ink.contains(6965), "the dashes left")
        XCTAssertTrue(ink.allSatisfy { !(4570...4990).contains($0) }, "the erased middle came back")
        XCTAssertTrue(ink.allSatisfy { $0 <= 6990 }, "the erased tail came back")
        let again = PencilConversion.pencilKit(DrawingData(height: 2000, paper: "plain", strokes: saved), width: DrawingFormat.width)
        XCTAssertEqual(inked(save(again)), ink, "and opened and saved again, the same")
    }

    /// As the drawing box saves: converted from PencilKit and checked (rounded) as the store keeps it.
    func save(_ strokes: [PKStroke]) -> [DrawingData.Stroke] {
        let back = PencilConversion.strokes(PKDrawing(strokes: strokes), width: DrawingFormat.width, height: 600)
        return (try? DrawingFormat.checked(DrawingData(height: 600, paper: "plain", strokes: back)))?.strokes ?? []
    }

    /// 2. A copy is never read as part of its original: Duplicate moves a dashed diagonal by (24, 24),
    /// which puts the copy's start on the original's end; saved and reopened, they're still two.
    func testDuplicateStaysApartFromItsOriginal() {
        let diagonal = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 100, 0.5], [124, 124, 0.5]], dash: "dashed")
        let pk = PencilConversion.pencilKit(DrawingData(height: 600, paper: "plain", strokes: [diagonal]), width: DrawingFormat.width).strokes[0]
        var copy = pk  // as PencilKit's lasso copies it: the same path and moment, moved
        copy.transform = CGAffineTransform(translationX: 24, y: 24)
        XCTAssertFalse(PencilStyles.sameLine(pk, copy))
        var made = copy  // as the drawing box's Duplicate makes it now: a moment of its own too
        made.path = PKStrokePath(controlPoints: Array(copy.path), creationDate: copy.path.creationDate.addingTimeInterval(0.001))
        for pair in [[pk, copy], [pk, made], [copy, pk]] {
            let saved = save(pair)
            XCTAssertEqual(saved.count, 2)
            XCTAssertEqual(Set(saved.map(\.points)), [diagonal.points, [[124, 124, 0.5], [148, 148, 0.5]]], "each whole, where it is")
            XCTAssertEqual(Set(reopened(saved).map(\.points)), Set(saved.map(\.points)))
        }
    }

    /// A dashed line given its path while moved (`PKStroke(ink:path:transform:mask:)`, or a path set
    /// on a moved stroke) is read whole where it is: on macOS 27 PencilKit kept the mask's ranges read
    /// against the moved path, and the line saved as its first 0.6 points (PencilStyles.unmoved).
    func testALineMadeMovedIsReadWhole() {
        let diagonal = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 100, 0.5], [124, 124, 0.5]], dash: "dashed")
        let pk = PencilConversion.pencilKit(DrawingData(height: 600, paper: "plain", strokes: [diagonal]), width: DrawingFormat.width).strokes[0]
        let path = PKStrokePath(controlPoints: Array(pk.path), creationDate: pk.path.creationDate.addingTimeInterval(0.001))
        var made = PKStroke(ink: pk.ink, path: path, transform: CGAffineTransform(translationX: 24, y: 24), mask: pk.mask)
        made.randomSeed = pk.randomSeed
        var set = pk
        set.transform = CGAffineTransform(translationX: 24, y: 24)
        set.path = path
        for stroke in [made, set] {
            XCTAssertEqual(save([stroke]).map(\.points), [[[124, 124, 0.5], [148, 148, 0.5]]])
        }
    }

    /// A moved line keeps every dash: PencilKit draws a mask where the stroke is moved to, though
    /// it reads `maskedPathRanges` against the mask where it was (PencilStyles.unmoved).
    func testMovedLinesKeepTheirDashesAndWhatWasErased() throws {
        let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 200, 0.5], [300, 200, 0.5]], dash: "dashed")
        let pk = PencilConversion.pencilKit(DrawingData(height: 600, paper: "plain", strokes: [line]), width: DrawingFormat.width).strokes[0]
        var moved = pk
        moved.transform = CGAffineTransform(translationX: 0, y: 50)
        // What PencilKit draws: the dashes, 50 lower.
        let img = PKDrawing(strokes: [moved]).image(from: CGRect(x: 0, y: 0, width: 400, height: 400), scale: 1)
        let cg = try XCTUnwrap(img.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 1600,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 400, height: 400))
        let px = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        func inks(_ x: Int, _ y: Int) -> Bool { px[y * 1600 + x * 4 + 3] > 60 }
        XCTAssertTrue(inks(105, 250) && !inks(116, 250) && inks(127, 250) && !inks(105, 200))
        let back = save([moved])
        XCTAssertEqual(back.map(\.points), [[[100, 250, 0.5], [300, 250, 0.5]]])
        XCTAssertEqual(back.first?.dash, "dashed")

        // A pen stroke PencilKit's eraser cut in two, then moved: still two, where it now is.
        let pen = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: (0...20).map { [100 + Double($0) * 10, 300, 0.5] })
        var erased = PencilConversion.pencilKit(DrawingData(height: 600, paper: "plain", strokes: [pen]), width: DrawingFormat.width).strokes[0]
        let all = CGPath(rect: CGRect(x: 0, y: 0, width: 400, height: 400), transform: nil)
        erased.mask = InkMask(cgPath: all.subtracting(CGPath(rect: CGRect(x: 190, y: 0, width: 20, height: 400), transform: nil)))
        XCTAssertEqual(erased.maskedPathRanges.count, 2)
        erased.transform = CGAffineTransform(translationX: 0, y: 100)
        let parts = save([erased])
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(parts.allSatisfy { $0.points.allSatisfy { $0[1] == 400 } })
        XCTAssertLessThan(parts[0].points.last![0], 192)
        XCTAssertGreaterThan(parts[1].points.first![0], 208)
    }

    /// 3. A light stroke keeps its size: zero pressure (a brush at the most sensitive, written lightly)
    /// saved and reopened again and again.
    func testZeroPressureKeepsItsSize() {
        for tool in ["brush", "pen"] {
            let light = DrawingData.Stroke(tool: tool, color: "ink", size: 10, points: (0...20).map { [100 + Double($0) * 10, 300, 0] })
            for times in [1, 2, 5] {
                let back = reopened([light], times: times)
                XCTAssertEqual(back.map(\.size), [10], "\(tool) after \(times)")
                XCTAssertEqual(Set(back.first?.points.map { $0[2] } ?? []), [0], "\(tool) pressures after \(times)")
            }
        }
        XCTAssertEqual(PencilConversion.pressure(0), 0)
        XCTAssertEqual(PencilConversion.pressure(PencilConversion.leastForce), 0)
        XCTAssertEqual(PencilConversion.pressure(PencilConversion.fullForce / 2), 0.5)
    }

    /// 4. Widths round as the server's do (halves to even): a size-2.5 brush pressed hard is 4 wide.
    func testBrushWidthsRoundHalfToEven() {
        let brush = DrawingData.Stroke(tool: "brush", color: "ink", size: 2.5, points: [[0, 0, 1], [10, 0, 1]])
        XCTAssertEqual(DrawingFormat.runs(brush).runs.map(\.width), [4])
    }
}

/// The Mac's canvas writes the new pens with the mouse (StrokeStore through PenInk).
@MainActor
final class MacPensTests: XCTestCase {
    func testMouseWritesTheBrushDashesAndAStraightHighlighter() {
        let store = StrokeStore()
        var t = DrawingTools()
        t.snapShapes = false
        t.select(.brush)
        t.setStyle(.dashed, at: t.brush.size)
        store.begin([100, 100, 0.5], tools: t, time: 0)
        for i in 1...40 { store.extend([100 + Double(i) * 4, 100, 0.5], tools: t, time: Double(i) * (i < 20 ? 0.05 : 0.002)) }
        XCTAssertEqual(store.current?.dash, "dashed")
        store.end(height: 700, tools: t)
        let brush = store.strokesList.last!
        XCTAssertEqual([brush.tool, brush.dash], ["brush", "dashed"])
        XCTAssertGreaterThan(Set(brush.points.map { $0[2] }).count, 5)  // the mouse's speed sets its weight
        t.select(.marker)
        t.straightMarker = true
        store.begin([100, 300, 0.5], tools: t, time: 0)
        for i in 1...30 { store.extend([100 + Double(i) * 8, 300 + sin(Double(i)) * 12, 0.5], tools: t, time: Double(i) * 0.02) }
        store.end(height: 700, tools: t)
        XCTAssertEqual(store.strokesList.last?.points.count, 2)
        XCTAssertEqual(store.strokesList.last?.tool, "marker")
        t.select(.pencil)
        store.begin([100, 400, 0.5], tools: t)
        store.extend([200, 420, 0.5], tools: t)
        store.end(height: 700, tools: t)
        XCTAssertEqual(store.strokesList.last?.tool, "pencil")
        store.undo()
        XCTAssertEqual(store.strokesList.count, 2)
    }
}
