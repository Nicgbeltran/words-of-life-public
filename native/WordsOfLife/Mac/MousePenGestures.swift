import AppKit
import Foundation

/// GoodNotes' pen gestures with a mouse or trackpad (the iPad's are PenGesturesPad), on the Mac's
/// strokes in the shared format (PenGestures reads them):
/// - Scribble to Erase: a pen stroke that scribbles over writing never goes on the page; the pen
///   strokes under it come off instead, as one step to undo;
/// - Circle to Lasso: a pen stroke that loops round writing is remembered; the mouse held still on
///   it for half a second turns it into the lasso's selection of what it holds;
/// - the ruler, as a mouse has it: Shift held while drawing rules a straight line (at 15° steps);
/// - the laser pointer: a dot that follows the pointer over the page (or the drag), or a trail
///   that fades a second after.
/// Not on the Mac: Draw with Finger (no Pencil), the three-finger swipes (the trackpad's belong to
/// macOS; ⌘Z and ⇧⌘Z undo and redo), PencilKit's ruler.
@MainActor
final class MousePenGestures {
    typealias V = SIMD2<Double>

    /// The last stroke, when it loops round something: held on, it becomes a lasso selection.
    fileprivate(set) var loop: (index: Int, stroke: DrawingData.Stroke, points: [V])?
    fileprivate var holdTimer: Timer?
    fileprivate var holdAt: V?
    /// This press became Circle to Lasso: the rest of its drag does nothing.
    fileprivate(set) var converted = false

    /// The same reach as the iPad's, in units at this zoom.
    static func reach(scale: Double) -> Double { max(4, 14 / max(scale, 0.01)) }
}

extension StrokeStore {
    typealias GestureV = SIMD2<Double>

    // MARK: The laser pointer

    /// The laser takes the mouse: nothing goes on the page. True when it did.
    func laser(_ phase: Int, _ p: [Double], tools: DrawingTools) -> Bool {
        guard tools.mode == .laser, let laser = controller?.laser else { return false }
        let at = GestureV(p[0], p[1])
        switch phase {
        case 0: laser.begin(at, style: tools.laserStyle)
        case 1: laser.move(at)
        default: laser.end()
        }
        return true
    }

    /// The pointer over the page (no button down): the laser's dot follows it; nil when it leaves.
    func hoverLaser(_ p: [Double]?, tools: DrawingTools) {
        guard tools.mode == .laser, tools.laserStyle == .dot, let laser = controller?.laser else { return }
        laser.hover(p.map { GestureV($0[0], $0[1]) })
    }

    // MARK: A ruled line

    /// Shift held while drawing: the stroke is a straight line from where it began, at 15° steps.
    func ruleLine(_ p: [Double], tools: DrawingTools) -> Bool {
        guard NSEvent.modifierFlags.contains(.shift), tools.writing,
              var stroke = current, let first = stroke.points.first, first.count >= 2, !extras.snapped else { return false }
        extras.stopHolding()
        // Cut short at the page's edge, its angle kept: a point past the edge can't be saved.
        let end = PenGestures.ruled(from: GestureV(first[0], first[1]), to: GestureV(p[0], p[1]),
                                    within: CGRect(x: 0, y: 0, width: Double(pageWidth), height: Double(DrawingFormat.maxHeight)))
        stroke.points = [first, [DrawingFormat.round1(end.x), DrawingFormat.round1(end.y), first.count == 3 ? first[2] : 0.5]]
        current = stroke
        return true
    }

    // MARK: Scribble to Erase

    /// A pen stroke done: when it scribbles over writing, the pen strokes under it come off (one
    /// step to undo) and the scribble isn't kept. True when it did.
    func scribbleOut(_ stroke: DrawingData.Stroke, tools: DrawingTools) -> Bool {
        guard tools.scribbleErase, PenGestures.writes(tools.mode), stroke.tool != "marker", PenGestures.isScribble(stroke.points) else { return false }
        let covered = Set(PenGestures.scribbled(stroke, on: strokesList))
        guard !covered.isEmpty else { return false }
        gestures.loop = nil
        // Only the pen strokes go: the page's words, shapes and tape stay as they are.
        var next = page
        next.strokes = strokesList.indices.filter { !covered.contains($0) }.map { strokesList[$0] }
        extras.commit(next)
        controller?.gestureDone += 1
        return true
    }

    // MARK: Circle to Lasso

    /// After a pen stroke goes on the page: remembered when it loops round something the lasso
    /// would take (Included in Selection).
    func noteLoop(_ stroke: DrawingData.Stroke, tools: DrawingTools) {
        gestures.loop = nil
        guard PenGestures.loopLive(tools), stroke.tool != "marker",
              let ring = PenGestures.closedLoop(stroke.points), let index = strokesList.indices.last, strokesList[index] == stroke else { return }
        let others = strokesList.dropLast()
        let holds = others.contains { s in
            tools.lassoTakes(tool: s.tool) && DrawingSelection.encloses(ring, points: PenGestures.points(s.points))
        } || (tools.lassoTakes(.text) && textList.contains { t in
            !t.locked && (DrawingTexts.samples(t).contains { DrawingSelection.contains(ring, $0) }
                          || ring.contains { DrawingTexts.contains(t, CGPoint(x: $0.x, y: $0.y)) })
        }) || (tools.lassoTakes(.shapes) && !DrawingShapes.selected(shapeList, loop: ring).isEmpty)
           || (tools.lassoTakes(.tape) && !DrawingTape.selected(tapeList, loop: ring).isEmpty)
        if holds { gestures.loop = (index, stroke, ring) }
    }

    /// A press with a pen: on the remembered loop, held still for half a second, it becomes the
    /// lasso's selection.
    func holdBegan(_ p: [Double], tools: DrawingTools) {
        gestures.converted = false
        gestures.holdTimer?.invalidate()
        gestures.holdAt = nil
        guard PenGestures.loopLive(tools), let loop = gestures.loop,
              PenGestures.nearPath(GestureV(p[0], p[1]), loop.points, reach: MousePenGestures.reach(scale: scale)) else { return }
        gestures.holdAt = GestureV(p[0], p[1])
        gestures.holdTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.loopHeld(tools: tools) }
        }
    }

    /// The press moved: not a hold. True while the press is Circle to Lasso's (the drag does nothing).
    func holdMoved(_ p: [Double]) -> Bool {
        if gestures.converted { return true }
        if let at = gestures.holdAt, ShapeRecognizer.distance(at, GestureV(p[0], p[1])) * scale > 4 {
            gestures.holdTimer?.invalidate()
            gestures.holdAt = nil
        }
        return false
    }

    /// The mouse came up. True when the press was Circle to Lasso's (nothing more to do).
    func holdEnded() -> Bool {
        gestures.holdTimer?.invalidate()
        gestures.holdAt = nil
        guard gestures.converted else { return false }
        gestures.converted = false
        return true
    }

    /// Held on the loop: it goes (Undo brings it back as ink) and the lasso takes what it held,
    /// with the pen to come back once that's let go.
    func loopHeld(tools: DrawingTools, now: Bool = false) {
        guard PenGestures.loopLive(tools), let loop = gestures.loop, strokesList.indices.contains(loop.index), strokesList[loop.index] == loop.stroke else {
            gestures.loop = nil
            return
        }
        gestures.loop = nil
        gestures.converted = true
        current = nil
        extras.stopHolding()
        var next = page  // the words, shapes and tape stay
        next.strokes.remove(at: loop.index)
        extras.commit(next)
        // The lasso's own loop, as a freehand loop: what it takes follows Included in Selection.
        var lasso = tools
        lasso.mode = .lasso
        lasso.lassoStyle = .freehand
        extras.lassoBegin(loop.points[0], tools: lasso, scale: scale)
        for p in loop.points.dropFirst() { extras.lassoMove(p, tools: lasso, page: CGSize(width: pageWidth, height: DrawingFormat.maxHeight)) }
        extras.lassoEnd(tools: lasso)
        guard let controller, controller.selected > 0 else { return }
        controller.returnTool = tools.mode
        controller.chooseTool?(.lasso)
        controller.gestureDone += 1
    }

    /// Circle to Lasso turned off, or another tool taken up: the loop drawn before is forgotten, and a
    /// hold already under way on it comes to nothing.
    func forgetLoop() {
        gestures.loop = nil
        gestures.holdTimer?.invalidate()
        gestures.holdAt = nil
    }

    /// With the lasso after Circle to Lasso: a click that let go of what it held gives the pen back.
    func returnToPenIfLetGo() {
        guard let controller, controller.selected == 0, let back = controller.returnTool else { return }
        controller.returnTool = nil
        controller.chooseTool?(back)
    }
}
