import Foundation
import XCTest

/// GoodNotes' pen gestures (Scribble to Erase, Circle to Lasso), the laser pointer, the Mac's ruled
/// line and who draws on the iPad (PenGestures.swift; decision 78): the readings of a stroke as plain
/// functions, and the Mac's box doing them with the mouse (MousePenGestures.swift).
@MainActor
final class PenGesturesTests: XCTestCase {
    typealias V = SIMD2<Double>

    /// A repeatable hand's wobble.
    struct Wobble {
        var seed: UInt64 = 7
        mutating func next(_ amount: Double) -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (Double(seed >> 33) / Double(1 << 31) - 0.5) * 2 * amount
        }
    }

    /// Points every `step` units through the corners, wobbling as a hand does.
    func trace(_ corners: [V], step: Double = 3, wobble amount: Double = 1.2) -> [[Double]] {
        var w = Wobble()
        var out: [[Double]] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            let n = max(1, Int(ShapeRecognizer.distance(a, b) / step))
            for k in 0..<n {
                let p = a + (b - a) * (Double(k) / Double(n))
                out.append([p.x + w.next(amount), p.y + w.next(amount), 0.5])
            }
        }
        out.append([corners.last!.x, corners.last!.y, 0.5])
        return out
    }

    func curve(_ n: Int, _ f: (Double) -> V) -> [[Double]] {
        (0...n).map { k in let p = f(Double(k) / Double(n)); return [p.x, p.y, 0.5] }
    }

    func pen(_ points: [[Double]], tool: String = "pen", size: Double = 4) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: tool, color: "ink", size: size, points: points)
    }

    /// A written word: three letters' worth of up-and-down strokes between x 300 and 470, y 258–286.
    var word: [DrawingData.Stroke] {
        [300.0, 362, 424].map { x0 in pen(curve(24) { t in V(x0 + 46 * t, 272 + 14 * sin(t * 2 * .pi)) }) }
    }

    /// Back and forth across the word, working down it (the way GoodNotes' guide shows a scribble).
    var zigzag: [[Double]] {
        trace((0..<10).map { leg in V(leg % 2 == 0 ? 290 : 480, 254 + 4.2 * Double(leg)) })
    }

    // MARK: Reading a scribble

    func testAScribbleBackAndForthIsOne() {
        XCTAssertTrue(PenGestures.isScribble(zigzag))
        // Tilted a little, as a hand scribbles.
        let tilted = PenGestures.points(zigzag).map { p -> [Double] in
            let d = p - V(385, 275), t = 20.0 * .pi / 180
            return [385 + d.x * cos(t) - d.y * sin(t), 275 + d.x * sin(t) + d.y * cos(t), 0.5]
        }
        XCTAssertTrue(PenGestures.isScribble(tilted))
    }

    /// Only back and forth along its length counts, through its middle, across the page: an
    /// up-and-down zigzag (as narrow handwriting runs), scribbling round and round in place (as a
    /// loop drawn twice round runs), and an upright back and forth are kept as ink (the review of
    /// 2026-10-08: err on the side of keeping ink).
    func testOnlyBackAndForthThroughTheMiddleAcrossThePageCounts() {
        let upAndDown = trace((0..<34).map { leg in V(292 + 5.6 * Double(leg), leg % 2 == 0 ? 256 : 290) })
        let round = curve(400) { t in V(380 + 40 * cos(t * 12 * .pi), 272 + 16 * sin(t * 12 * .pi + 0.4)) }
        let upright = trace((0..<10).map { leg in V(400 + 4 * Double(leg), leg % 2 == 0 ? 200 : 360) })
        for (name, s) in [("up and down", upAndDown), ("round in place", round), ("upright", upright)] {
            XCTAssertFalse(PenGestures.isScribble(s), name)
            XCTAssertEqual(PenGestures.scribbled(pen(s), on: word), [], name)
        }
    }

    // MARK: Writing over ink (the review's first finding)

    /// "WW" and "MM" at any width, M, N, m's and n's, a cursive word, tall l's, e's: none reads as a
    /// scribble, and none erases a pen underline (through its middle or at its foot) or a word it's
    /// written over.
    func testWritingOverInkNeverErasesIt() {
        func at(_ pts: [V]) -> [[Double]] { trace(pts.map { $0 + V(500, 300) }, step: 2, wobble: 0.8) }
        var writing: [(String, [[Double]])] = []
        for w in [80.0, 64, 48, 40, 32, 24] {
            let xs = (0...8).map { Double($0) * w / 8 }
            writing.append(("WW \(Int(w))", at(zip(xs, [0.0, 40, 10, 40, 0, 40, 10, 40, 0]).map { V($0, $1) })))
            writing.append(("MM \(Int(w))", at(zip(xs, [40.0, 0, 30, 0, 40, 0, 30, 0, 40]).map { V($0, $1) })))
        }
        writing.append(("M", at([V(0, 40), V(0, 0), V(16, 28), V(32, 0), V(32, 40)])))
        writing.append(("N", at([V(0, 40), V(0, 0), V(28, 40), V(28, 0)])))
        writing.append(("mm", curve(240) { t in V(500 + 50 * t, 340 - 30 * abs(sin(t * 6 * .pi))) }))
        writing.append(("nnnn", curve(240) { t in V(500 + 48 * t, 340 - 30 * abs(sin(t * 8 * .pi))) }))
        writing.append(("minimum", curve(400) { t in V(500 + 90 * t, 340 - 22 * abs(sin(t * 14 * .pi))) }))
        writing.append(("lll", curve(300) { t in let s = t * 3; return V(500 + 7 * s - 3 * sin(2 * .pi * s), 340 - 20 * (1 - cos(2 * .pi * s))) }))
        writing.append(("eeee", curve(300) { t in let s = t * 4; return V(500 + 9 * s - 6 * sin(2 * .pi * s), 330 - 6 * (1 - cos(2 * .pi * s))) }))
        let middle = pen(trace([V(495, 320), V(590, 320)]))
        let foot = pen(trace([V(495, 343), V(590, 343)]))
        let under = [300.0, 340, 380].map { x0 in pen(curve(24) { t in V(x0 + 200 + 30 * t, 322 + 10 * sin(t * 2 * .pi)) }) }
        for (name, s) in writing {
            XCTAssertFalse(PenGestures.isScribble(s), name)
            XCTAssertEqual(PenGestures.scribbled(pen(s), on: [middle, foot] + under), [], name)
        }
        // The same on the Mac's page, written over an underline: everything stays.
        let (box, _) = store()
        let tools = DrawingTools()
        draw(box, middle.points, tools: tools)
        for (_, s) in writing { draw(box, s, tools: tools) }
        XCTAssertEqual(box.strokesList.count, 1 + writing.count, "the underline and every word kept")
    }

    /// A loop drawn twice round one connected word (starting at its top, as a hand circles) grazing
    /// the word's first letter erases nothing: it runs round a perimeter (the review's second finding).
    func testALoopDrawnTwiceRoundOneConnectedWordErasesNothing() {
        let connected = pen(curve(160) { t in V(300 + 170 * t, 272 + 14 * sin(t * 6 * .pi)) })
        let twice = curve(200) { t in let a = t * 4 * .pi - .pi / 2; return V(400 + 105 * cos(a), 272 + 46 * sin(a)) }
        XCTAssertTrue(PenGestures.nearPath(V(300, 272), PenGestures.points(twice), reach: 6), "it grazes the first letter")
        XCTAssertFalse(PenGestures.isScribble(twice))
        XCTAssertEqual(PenGestures.scribbled(pen(twice), on: [connected]), [])
        XCTAssertNotNil(PenGestures.closedLoop(twice), "a loop to hold on, for the lasso")
        let (box, _) = store()
        let tools = DrawingTools()
        draw(box, connected.points, tools: tools)
        draw(box, twice, tools: tools)
        XCTAssertEqual(box.strokesList.count, 2)
    }

    /// What handwriting and drawings do never reads as a scribble.
    func testWritingAndDrawingsAreNotScribbles() {
        // Arches (m, n), a cursive line of loops (e, l), a W, a wavy line, a sawtooth border.
        let arches = curve(240) { t in V(100 + 120 * t, 300 - 20 * abs(sin(t * 12 * .pi))) }
        let loops = curve(300) { t in let s = t * 6; return V(100 + 12 * s - 7 * sin(2 * .pi * s), 300 - 10 * (1 - cos(2 * .pi * s))) }
        let w = trace([V(0, 0), V(10, 40), V(20, 10), V(30, 40), V(40, 0)].map { $0 + V(500, 300) })
        let ww = trace([V(0, 0), V(10, 40), V(20, 10), V(30, 40), V(40, 0), V(50, 40), V(60, 10), V(70, 40), V(80, 0)].map { $0 + V(500, 300) })
        let wavy = curve(200) { t in V(100 + 400 * t, 500 + 8 * sin(t * 16 * .pi)) }
        let sawtooth = trace((0..<16).map { k in V(100 + 20 * Double(k), k % 2 == 0 ? 600 : 615) })
        let line = trace([V(100, 700), V(600, 704)])
        let circle = curve(90) { t in V(300 + 80 * cos(t * 2 * .pi), 300 + 50 * sin(t * 2 * .pi)) }
        for (name, s) in [("arches", arches), ("loops", loops), ("W", w), ("WW", ww), ("wavy", wavy), ("sawtooth", sawtooth), ("line", line), ("circle", circle)] {
            XCTAssertFalse(PenGestures.isScribble(s), name)
        }
    }

    /// A loop drawn twice round some writing (to lasso it) turns back as often as a scribble, but
    /// goes round the writing, not through it: it erases nothing, even grazing a letter, and is a
    /// loop to hold on.
    func testALoopDrawnTwiceRoundErasesNothingAndCanLasso() {
        let twice = curve(180) { t in let a = t * 4 * .pi, r = 1 - 0.04 * t; return V(398 + 150 * r * cos(a), 272 + 56 * r * sin(a)) }
        XCTAssertEqual(PenGestures.scribbled(pen(twice), on: word), [])
        let grazed = word + [pen(trace([V(250, 272), V(262, 272)]))]  // a dash under the loop's left end
        XCTAssertEqual(PenGestures.scribbled(pen(twice), on: grazed), [])
        XCTAssertNotNil(PenGestures.closedLoop(twice))
    }

    // MARK: What a scribble erases

    func testAScribbleErasesThePenStrokesUnderIt() {
        let next = pen(curve(24) { t in V(560 + 46 * t, 272 + 14 * sin(t * 2 * .pi)) })  // the next word, outside
        let dot = pen([[470, 230, 0.5], [471, 231, 0.5]])  // an i's dot above it, outside the scribble
        let highlight = pen(trace([V(300, 272), V(470, 272)]), tool: "marker", size: 20)
        let strokes = word + [next, dot, highlight]
        XCTAssertEqual(PenGestures.scribbled(pen(zigzag), on: strokes), [0, 1, 2], "the word; not the next word, the dot or the highlighter")
    }

    func testAScribbleOnBlankPaperErasesNothing() {
        // Beside the word, not over it: its outline holds none of the word, and it touches nothing.
        let beside = trace((0..<10).map { leg in V(leg % 2 == 0 ? 600 : 790, 454 + 4.2 * Double(leg)) })
        XCTAssertTrue(PenGestures.isScribble(beside))
        XCTAssertEqual(PenGestures.scribbled(pen(beside), on: word), [])
    }

    // MARK: Circle to Lasso's loop

    func testALoopRoundSomething() {
        let closed = curve(76) { t in let a = t * 76 / 72 * 2 * .pi; return V(398 + 150 * cos(a), 272 + 56 * sin(a)) }
        XCTAssertNotNil(PenGestures.closedLoop(closed), "its end runs past its start")
        let shut = curve(72) { t in let a = t * 2 * .pi; return V(398 + 150 * cos(a), 272 + 56 * sin(a)) }
        XCTAssertNotNil(PenGestures.closedLoop(shut))
        let gap = curve(72) { t in let a = t * 1.86 * .pi; return V(398 + 150 * cos(a), 272 + 56 * sin(a)) }
        XCTAssertNotNil(PenGestures.closedLoop(gap), "a small gap still closes it")
        let arc = curve(40) { t in let a = t * 1.2 * .pi; return V(398 + 150 * cos(a), 272 + 56 * sin(a)) }
        XCTAssertNil(PenGestures.closedLoop(arc), "half a circle doesn't")
        let o = curve(30) { t in let a = t * 2 * .pi; return V(398 + 6 * cos(a), 272 + 8 * sin(a)) }
        XCTAssertNil(PenGestures.closedLoop(o), "a letter o is too small to hold writing")
        XCTAssertNil(PenGestures.closedLoop(zigzag), "a scribble isn't a loop")
        // Which strokes it would take, as the lasso takes them.
        let ring = PenGestures.closedLoop(closed)!
        XCTAssertEqual(DrawingSelection.selected(word, loop: ring), [0, 1, 2])
        XCTAssertTrue(PenGestures.nearPath(V(548, 272), ring, reach: 6))
        XCTAssertFalse(PenGestures.nearPath(V(398, 272), ring, reach: 6), "the middle isn't the line")
    }

    // MARK: The Mac's ruled line

    func testShiftRulesALineAtFifteenDegreeSteps() {
        let a = V(100, 100)
        XCTAssertEqual(PenGestures.ruled(from: a, to: V(400, 112)), V(400.24, 100), accuracy: 0.5)  // level
        let upright = PenGestures.ruled(from: a, to: V(108, 400))
        XCTAssertEqual(upright.x, 100, accuracy: 0.001)
        let diagonal = PenGestures.ruled(from: a, to: V(300, 310))
        XCTAssertEqual(diagonal.y - a.y, diagonal.x - a.x, accuracy: 0.001, "45°")
        let thirty = PenGestures.ruled(from: a, to: V(400, 270))
        XCTAssertEqual(atan2(thirty.y - a.y, thirty.x - a.x) * 180 / .pi, 30, accuracy: 0.001)
    }

    // MARK: Who draws on the iPad

    func testDrawWithFingerAndThePencil() {
        typealias P = DrawingInput.Policy
        XCTAssertEqual(DrawingInput.policy(fingerDraws: true, pencilUsed: true, simulator: false, simulatorPencilOnly: false), P.anyInput)
        XCTAssertEqual(DrawingInput.policy(fingerDraws: false, pencilUsed: true, simulator: false, simulatorPencilOnly: false), P.pencilOnly,
                       "once a Pencil has written here, a finger scrolls from the first touch")
        XCTAssertEqual(DrawingInput.policy(fingerDraws: false, pencilUsed: false, simulator: false, simulatorPencilOnly: false), P.system,
                       "before any Pencil, the iPad's own setting decides")
        XCTAssertEqual(DrawingInput.policy(fingerDraws: false, pencilUsed: false, simulator: true, simulatorPencilOnly: false), P.anyInput)
        XCTAssertEqual(DrawingInput.policy(fingerDraws: false, pencilUsed: false, simulator: true, simulatorPencilOnly: true), P.pencilOnly)
        XCTAssertEqual(DrawingInput.policy(fingerDraws: true, pencilUsed: false, simulator: true, simulatorPencilOnly: true), P.anyInput)
    }

    // MARK: The settings, kept on this device

    func testTheGestureSettingsAreKeptAndTheLaserIsNeverReopened() throws {
        var tools = DrawingTools()
        XCTAssertTrue(tools.scribbleErase)
        XCTAssertTrue(tools.circleLasso, "on, as GoodNotes has them")
        XCTAssertFalse(tools.fingerDraws)
        XCTAssertEqual(tools.laserStyle, .dot)
        tools.scribbleErase = false
        tools.circleLasso = false
        tools.fingerDraws = true
        tools.laserStyle = .trail
        tools.select(.ball)
        tools.select(.laser)
        let back = try JSONDecoder().decode(DrawingTools.self, from: JSONEncoder().encode(tools))
        XCTAssertFalse(back.scribbleErase)
        XCTAssertFalse(back.circleLasso)
        XCTAssertTrue(back.fingerDraws)
        XCTAssertEqual(back.laserStyle, .trail)
        XCTAssertEqual(back.mode, .ball, "the box opens with the pen before the laser, never the laser")
        // A set saved before these existed reads them as GoodNotes' defaults.
        let old = try JSONDecoder().decode(DrawingTools.self, from: Data(#"{"mode":"marker","previous":"pen"}"#.utf8))
        XCTAssertTrue(old.scribbleErase && old.circleLasso && !old.fingerDraws)
        XCTAssertEqual(old.mode, .marker)
        XCTAssertEqual(DrawingTools.range(.laser), DrawingTools.penRange)
    }

    // MARK: The laser pointer

    func testTheLaserDotFollowsAndFades() {
        let laser = LaserPointer()
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertFalse(laser.active)
        laser.begin(V(10, 10), style: .dot, at: t0)
        laser.move(V(20, 30))
        XCTAssertEqual(laser.dot, V(20, 30))
        XCTAssertTrue(laser.lines.isEmpty, "a dot leaves no line")
        XCTAssertEqual(laser.opacity(at: t0 + 5), 1, "showing while the Pencil is down")
        laser.end(at: t0 + 5)
        XCTAssertEqual(laser.opacity(at: t0 + 5), 1)
        XCTAssertEqual(laser.opacity(at: t0 + 5 + LaserPointer.dotFade / 2), 0.5, accuracy: 0.01)
        XCTAssertEqual(laser.opacity(at: t0 + 6), 0)
        laser.expire(at: t0 + 6)
        XCTAssertFalse(laser.active)
        // Hovering: it follows, then fades where it was.
        laser.hover(V(5, 5), at: t0 + 10)
        XCTAssertEqual(laser.opacity(at: t0 + 30), 1)
        laser.hover(nil, at: t0 + 30)
        XCTAssertEqual(laser.dot, V(5, 5))
        XCTAssertEqual(laser.opacity(at: t0 + 31), 0)
    }

    func testTheLaserTrailGoesASecondAfterTheLastLine() {
        let laser = LaserPointer()
        let t0 = Date(timeIntervalSince1970: 2000)
        laser.begin(V(0, 0), style: .trail, at: t0)
        for k in 1...10 { laser.move(V(Double(k) * 5, 0)) }
        laser.end(at: t0 + 1)
        // A second line within the second keeps the first.
        laser.begin(V(0, 50), style: .trail, at: t0 + 1.5)
        laser.move(V(40, 50))
        laser.end(at: t0 + 2)
        XCTAssertEqual(laser.lines.count, 2)
        XCTAssertEqual(laser.lines[0].count, 11)
        XCTAssertEqual(laser.opacity(at: t0 + 2.9), 1, "GoodNotes: it stays a second")
        XCTAssertLessThan(laser.opacity(at: t0 + 3.2), 1)
        XCTAssertEqual(laser.opacity(at: t0 + 3.4), 0)
        laser.expire(at: t0 + 3.4)
        XCTAssertTrue(laser.lines.isEmpty)
        // After it has gone, a new line starts afresh.
        laser.begin(V(0, 0), style: .trail, at: t0 + 10)
        XCTAssertEqual(laser.lines.count, 1)
    }

    // MARK: The Mac's box, by mouse

    func store() -> (StrokeStore, DrawingController) {
        let store = StrokeStore()
        let controller = DrawingController()
        store.controller = controller
        store.extras.controller = controller
        store.extras.scale = 1
        controller.surface = store
        return (store, controller)
    }

    func draw(_ s: StrokeStore, _ points: [[Double]], tools: DrawingTools) {
        s.begin(points[0], tools: tools)
        for p in points.dropFirst() { s.extend(p, tools: tools) }
        s.end(height: tools.height, tools: tools, at: points.last)
    }

    func testTheMacScribblesOutAndUndoBringsTheWritingBack() {
        let (s, controller) = store()
        let tools = DrawingTools()
        for w in word { draw(s, w.points, tools: tools) }
        draw(s, pen(trace([V(300, 340), V(470, 340)]), tool: "marker", size: 20).points, tools: { var t = tools; t.select(.marker); return t }())
        XCTAssertEqual(s.strokesList.count, 4)
        draw(s, zigzag, tools: tools)
        XCTAssertEqual(s.strokesList.map(\.tool), ["marker"], "the word and the scribble are gone; the highlighter stays")
        XCTAssertEqual(controller.gestureDone, 1)
        s.undo()
        XCTAssertEqual(s.strokesList.count, 4, "one Undo: the word is back, and no scribble")
        XCTAssertEqual(s.strokesList.prefix(3).map(\.points.count), word.map(\.points.count))
        // Off: the scribble stays as ink.
        var off = tools
        off.scribbleErase = false
        draw(s, zigzag, tools: off)
        XCTAssertEqual(s.strokesList.count, 5)
        // On blank paper it stays as ink too.
        s.undo()
        draw(s, trace((0..<10).map { leg in V(leg % 2 == 0 ? 600 : 790, 654 + 4.2 * Double(leg)) }), tools: tools)
        XCTAssertEqual(s.strokesList.count, 5)
    }

    func testTheMacCircleToLassoChoosesWhatTheLoopHolds() {
        let (s, controller) = store()
        var tools = DrawingTools()
        var chosen: [DrawingTools.Mode] = []
        controller.chooseTool = { chosen.append($0) }
        for w in word { draw(s, w.points, tools: tools) }
        let loop = curve(76) { t in let a = t * 76 / 72 * 2 * .pi - .pi / 2; return V(398 + 150 * cos(a), 272 + 56 * sin(a)) }
        draw(s, loop, tools: tools)
        XCTAssertEqual(s.strokesList.count, 4, "the loop is ink until it's held on")
        // Pressed on its line and held still for half a second: it becomes the lasso's.
        s.begin(loop[0], tools: tools)
        // The half second's timer, waited for (a loaded Mac ran it past a fixed 0.8 s: lane S2's gate).
        let held = Date().addingTimeInterval(5)
        repeat { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) } while controller.gestureDone == 0 && Date() < held
        XCTAssertEqual(s.strokesList.count, 3, "the loop goes")
        XCTAssertEqual(controller.selected, 3, "the word is chosen")
        XCTAssertEqual(chosen, [.lasso])
        XCTAssertEqual(controller.returnTool, .ball)
        XCTAssertEqual(controller.gestureDone, 1)
        s.end(height: tools.height, tools: tools, at: loop[0])
        XCTAssertEqual(s.strokesList.count, 3, "the mouse coming up adds no dot")
        // A click elsewhere with the lasso lets go, and the pen comes back.
        tools.select(.lasso)
        s.begin([800, 800, 0.5], tools: tools)
        s.end(height: tools.height, tools: tools, at: [800, 800, 0.5])
        XCTAssertEqual(controller.selected, 0)
        XCTAssertEqual(chosen, [.lasso, .ball])
        XCTAssertNil(controller.returnTool)
        s.undo()
        XCTAssertEqual(s.strokesList.count, 4, "Undo brings the loop back as ink")
    }

    func testAHoldOffTheLoopOrAMovingPressWritesAsUsual() {
        let (s, controller) = store()
        let tools = DrawingTools()
        for w in word { draw(s, w.points, tools: tools) }
        let loop = curve(76) { t in let a = t * 76 / 72 * 2 * .pi - .pi / 2; return V(398 + 150 * cos(a), 272 + 56 * sin(a)) }
        draw(s, loop, tools: tools)
        // A press that moves is writing: the hold is off, and the stroke goes on the page.
        s.begin(loop[0], tools: tools)
        for k in 1...10 { s.extend([loop[0][0] + 4 * Double(k), loop[0][1] + 6 * Double(k), 0.5], tools: tools) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        s.end(height: tools.height, tools: tools, at: [loop[0][0] + 40, loop[0][1] + 60, 0.5])
        XCTAssertEqual(s.strokesList.count, 5)
        XCTAssertEqual(controller.selected, 0)
        s.loopHeld(tools: tools)
        XCTAssertEqual(controller.selected, 0, "only the last stroke is remembered")
        // With nothing in it, a loop is just ink.
        let (empty, _) = store()
        draw(empty, loop, tools: tools)
        empty.holdBegan(loop[0], tools: tools)
        empty.loopHeld(tools: tools)
        XCTAssertEqual(empty.strokesList.count, 1)
        // Off: nothing is remembered.
        var off = tools
        off.circleLasso = false
        let (plain, plainController) = store()
        for w in word { draw(plain, w.points, tools: off) }
        draw(plain, loop, tools: off)
        plain.loopHeld(tools: off)
        XCTAssertEqual(plainController.selected, 0)
        XCTAssertEqual(plain.strokesList.count, 4)
    }

    // MARK: The review's third finding: the loop forgotten with the gesture or the pen

    func testCircleToLassoLivesOnlyWithThePenAndTheSwitch() {
        var tools = DrawingTools()
        XCTAssertTrue(PenGestures.loopLive(tools))
        tools.select(.ball)
        XCTAssertTrue(PenGestures.loopLive(tools))
        for mode in [DrawingTools.Mode.marker, .eraser, .lasso, .text, .shapes, .tape, .laser] {
            tools.select(mode)
            XCTAssertFalse(PenGestures.loopLive(tools), mode.rawValue)
        }
        tools.select(.pen)
        tools.circleLasso = false
        XCTAssertFalse(PenGestures.loopLive(tools))
    }

    func testTheMacForgetsTheLoopWhenTheGestureIsOffOrAnotherToolIsTaken() {
        let loop = curve(76) { t in let a = t * 76 / 72 * 2 * .pi - .pi / 2; return V(398 + 150 * cos(a), 272 + 56 * sin(a)) }
        let tools = DrawingTools()
        var off = tools
        off.circleLasso = false
        // Turned off after the loop was drawn: a hold on it writes a dot, nothing more.
        let (a, ac) = store()
        for w in word { draw(a, w.points, tools: tools) }
        draw(a, loop, tools: tools)
        a.forgetLoop()  // what the box does when the switch goes off
        a.begin(loop[0], tools: off)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        a.end(height: off.height, tools: off, at: loop[0])
        XCTAssertEqual(ac.selected, 0)
        XCTAssertEqual(a.strokesList.count, 5, "the word, the loop and the dot")
        // Even unforgotten, a hold with the switch off does nothing.
        let (b, bc) = store()
        for w in word { draw(b, w.points, tools: tools) }
        draw(b, loop, tools: tools)
        b.holdBegan(loop[0], tools: off)
        b.loopHeld(tools: off)
        XCTAssertEqual(bc.selected, 0)
        XCTAssertEqual(b.strokesList.count, 4)
        // Another tool taken up (the laser), then the pen again: the loop is forgotten.
        let (c, cc) = store()
        for w in word { draw(c, w.points, tools: tools) }
        draw(c, loop, tools: tools)
        c.forgetLoop()  // what the box does when the tool changes
        c.holdBegan(loop[0], tools: tools)
        c.loopHeld(tools: tools)
        XCTAssertEqual(cc.selected, 0)
        XCTAssertEqual(c.strokesList.count, 4)
        // A hold under way when the tool changes comes to nothing.
        let (d, dc) = store()
        for w in word { draw(d, w.points, tools: tools) }
        draw(d, loop, tools: tools)
        d.holdBegan(loop[0], tools: tools)
        d.forgetLoop()
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertEqual(dc.selected, 0)
        XCTAssertEqual(d.strokesList.count, 4)
    }

    /// Circle to Lasso and Scribble to Erase leave a page's shapes and tape as they are.
    func testTheMacGesturesKeepShapesAndTape() {
        let (s, controller) = store()
        let tools = DrawingTools()
        for w in word { draw(s, w.points, tools: tools) }
        s.shapeList = [DrawingData.Shape(kind: "rect", points: [[100, 600], [300, 600], [300, 700], [100, 700]], color: "blue", size: 2)]
        draw(s, zigzag, tools: tools)
        XCTAssertEqual(s.strokesList.count, 0)
        XCTAssertEqual(s.shapeList.count, 1, "the shape stays")
        s.undo()
        let loop = curve(76) { t in let a = t * 76 / 72 * 2 * .pi - .pi / 2; return V(398 + 150 * cos(a), 272 + 56 * sin(a)) }
        draw(s, loop, tools: tools)
        s.holdBegan(loop[0], tools: tools)
        s.loopHeld(tools: tools)
        XCTAssertEqual(controller.selected, 3)
        XCTAssertEqual(s.shapeList.count, 1)
    }

    // MARK: The review's fourth finding: a ruled line kept on the page

    func testShiftLinesStopAtThePagesEdgeAndSave() throws {
        let page = CGRect(x: 0, y: 0, width: 1000, height: Double(DrawingFormat.maxHeight))
        let drags: [(V, V)] = [
            (V(990, 100), V(1000, 150)),  // the review's: snapped to 75°, it ran past the right edge
            (V(10, 100), V(0, 150)), (V(500, 5), V(530, -20)), (V(500, 5995), V(560, 6040)),
            (V(995, 5), V(1010, -10)), (V(5, 5995), V(-10, 6010)), (V(900, 300), V(1200, 300)), (V(100, 300), V(-300, 280)),
        ]
        for (a, b) in drags {
            let end = PenGestures.ruled(from: a, to: b, within: page)
            XCTAssertTrue((0...1000).contains(end.x) && (0...page.maxY).contains(end.y), "\(a) → \(b): \(end)")
            if ShapeRecognizer.distance(end, a) > 0.01 {
                let degrees = atan2(end.y - a.y, end.x - a.x) * 180 / .pi
                XCTAssertEqual((degrees / 15).rounded() * 15, degrees, accuracy: 0.01, "its angle kept: \(a) → \(b)")
            }
            let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4,
                                            points: [[a.x, a.y, 0.5], [DrawingFormat.round1(end.x), DrawingFormat.round1(end.y), 0.5]])
            XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(width: 1000, height: DrawingFormat.maxHeight, paper: "plain", strokes: [stroke])),
                             "\(a) → \(b) saves")
        }
        // The review's line keeps its 75° and stops at the right edge.
        let end = PenGestures.ruled(from: V(990, 100), to: V(1000, 150), within: page)
        XCTAssertEqual(end.x, 1000, accuracy: 0.001)
        XCTAssertEqual(atan2(end.y - 100, end.x - 990) * 180 / .pi, 75, accuracy: 0.01)
    }

    func testTheMacLaserLeavesNothing() {
        let (s, controller) = store()
        var tools = DrawingTools()
        tools.select(.laser)
        draw(s, zigzag, tools: tools)
        XCTAssertTrue(s.strokesList.isEmpty)
        XCTAssertTrue(controller.laser.active, "it shows, fading")
        s.undo()
        XCTAssertTrue(s.strokesList.isEmpty, "no step to undo")
        tools.laserStyle = .trail
        draw(s, zigzag, tools: tools)
        XCTAssertEqual(controller.laser.lines.count, 1)
        XCTAssertTrue(s.strokesList.isEmpty)
        XCTAssertEqual(s.strokes(), [], "nothing to save")
    }
}

private func XCTAssertEqual(_ a: SIMD2<Double>, _ b: SIMD2<Double>, accuracy: Double, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.x, b.x, accuracy: accuracy, message, file: file, line: line)
    XCTAssertEqual(a.y, b.y, accuracy: accuracy, message, file: file, line: line)
}
