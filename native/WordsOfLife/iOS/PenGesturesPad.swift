import PencilKit
import UIKit

/// GoodNotes' pen gestures on the iPad's canvas (PenGestures reads the strokes; DrawingCanvas's
/// coordinator owns one):
/// - Scribble to Erase: a pen stroke that scribbles over writing takes the pen strokes under it
///   away, and itself, as one step to undo (Undo brings the writing back, without the scribble);
/// - Circle to Lasso: a pen stroke that loops round writing is remembered; a touch held still on it
///   (the Pencil or a finger, half a second) turns it into the lasso's selection of what it holds;
/// - three fingers swiped left undo, swiped right redo (the two- and three-finger double-taps stay);
/// - the laser pointer's dot follows a hovering Apple Pencil (or a pointer) as well as a touch;
/// - who draws: Draw with Finger, or Apple Pencil only once it has been used here (DrawingInput).
@MainActor
final class PadPenGestures: NSObject, UIGestureRecognizerDelegate {
    typealias V = SIMD2<Double>

    let controller: DrawingController
    weak var canvas: PKCanvasView?
    weak var extras: CanvasTools?
    /// Replaces the drawing as one step to undo (the coordinator's).
    var setDrawing: (PKDrawing) -> Void = { _ in }

    /// The drawing as a stroke began, to see what the stroke added.
    private var before: PKDrawing?
    /// The last stroke, when it loops round something: held on, it becomes a lasso selection.
    private var loop: (index: Int, created: Date, points: [V])?
    private let hold = LoopHold()
    private let hover = UIHoverGestureRecognizer()
    private let laser = LaserTrace()

    /// The tools in hand (from updateUIView, after the drawing policy is set): the laser watches
    /// the touches only while it's chosen, and a finger's only while fingers write.
    var tools = DrawingTools() {
        didSet {
            updateLaser()
            // Circle to Lasso turned off, or another tool taken up (the laser, the eraser…): a loop
            // drawn before is forgotten, and a hold already under way on it comes to nothing.
            if !PenGestures.loopLive(tools) { forgetLoop() }
        }
    }

    /// Forgets the remembered loop and cancels a hold on it.
    func forgetLoop() {
        guard loop != nil else { return }
        loop = nil
        if hold.state == .possible { hold.isEnabled = false; hold.isEnabled = true }
    }

    init(controller: DrawingController) {
        self.controller = controller
        super.init()
    }

    func install(on canvas: PKCanvasView, extras: CanvasTools, setDrawing: @escaping (PKDrawing) -> Void) {
        self.canvas = canvas
        self.extras = extras
        self.setDrawing = setDrawing
        hold.takes = { [weak self] point in self?.holdsLoop(at: point) ?? false }
        hold.onHold = { [weak self] in self?.loopHeld() }
        canvas.addGestureRecognizer(hold)
        for (direction, action) in [(UISwipeGestureRecognizer.Direction.left, #selector(swipedLeft)), (.right, #selector(swipedRight))] {
            let swipe = UISwipeGestureRecognizer(target: self, action: action)
            swipe.direction = direction
            swipe.numberOfTouchesRequired = 3
            swipe.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            swipe.cancelsTouchesInView = false
            swipe.delegate = self
            canvas.addGestureRecognizer(swipe)
        }
        hover.addTarget(self, action: #selector(hovered(_:)))
        hover.delegate = self
        canvas.addGestureRecognizer(hover)
        laser.point = { [weak canvas] p in
            let zoom = Double(max(canvas?.zoomScale ?? 1, 0.01))
            return V(Double(p.x) / zoom, Double(p.y) / zoom)
        }
        laser.began = { [weak self] p in
            guard let self else { return }
            self.controller.laser.begin(p, style: self.tools.laserStyle)
        }
        laser.moved = { [weak self] p in self?.controller.laser.move(p) }
        laser.ended = { [weak self] in
            guard let self else { return }
            self.controller.laser.end()
            self.trace("laser \(self.controller.laser.lines.map(\.count))")
        }
        laser.isEnabled = false
        canvas.addGestureRecognizer(laser)
    }

    private func updateLaser() {
        laser.isEnabled = tools.mode == .laser
        var kinds = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        if let canvas, canvas.drawingPolicy == .anyInput || (canvas.drawingPolicy == .default && !UIPencilInteraction.prefersPencilOnlyDrawing) {
            kinds.append(NSNumber(value: UITouch.TouchType.direct.rawValue))
        }
        if laser.allowedTouchTypes != kinds { laser.allowedTouchTypes = kinds }
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    // MARK: Who draws

    /// PencilKit's drawing policy for Draw with Finger, and whether Apple Pencil has been used here.
    static func drawingPolicy(fingerDraws: Bool, pencilSeen: Bool) -> PKCanvasViewDrawingPolicy {
        #if targetEnvironment(simulator)
        let simulator = true
        #else
        let simulator = false
        #endif
        let policy = DrawingInput.policy(fingerDraws: fingerDraws, pencilUsed: pencilSeen || DrawingInput.pencilUsedHere, simulator: simulator,
                                         // WOL_PENCIL_ONLY: as after Apple Pencil has touched the box, so a click is a finger's tap.
                                         simulatorPencilOnly: ProcessInfo.processInfo.environment["WOL_PENCIL_ONLY"] != nil)
        switch policy {
        case .anyInput: return .anyInput
        case .pencilOnly: return .pencilOnly
        case .system: return .default
        }
    }

    /// Whether a finger scrolls (and so may move, choose and hold) rather than writes under this policy: the one finger
    /// rule for the canvas's press and zoom tap, the board's card recognizer and the board's catchers (lane
    /// board-finger-cards; the system's "Only Draw with Apple Pencil" counts before a Pencil is seen here).
    static func fingersScroll(policy: PKCanvasViewDrawingPolicy) -> Bool {
        policy == .pencilOnly || (policy == .default && UIPencilInteraction.prefersPencilOnlyDrawing)
    }

    // MARK: After a stroke

    /// PencilKit begins a stroke (canvasViewDidBeginUsingTool).
    func began() {
        before = canvas?.drawing
        pending = false
        strokesBegun += 1
    }

    /// PencilKit ended one (canvasViewDidEndUsingTool), before the stroke is in the drawing: it's
    /// read at the drawing's next change, or let go of if none comes (a stroke cancelled).
    func ended() {
        pending = true
        let stroke = strokesBegun
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.pending, self.strokesBegun == stroke else { return }
            self.pending = false
            self.before = nil
        }
    }

    /// The drawing changed (canvasViewDrawingDidChange): a stroke just ended is in it now.
    func drawingChanged() {
        guard pending else { return }
        pending = false
        DispatchQueue.main.async { [weak self] in TimingWork.span(.penGestures) { self?.read() } }
    }

    private var pending = false
    private var strokesBegun = 0

    private func read() {
        guard let canvas, let before else { return trace("ended with no stroke begun") }
        self.before = nil
        let strokes = canvas.drawing.strokes
        guard PenGestures.writes(tools.mode), strokes.count == before.strokes.count + 1, let stroke = strokes.last,
              stroke.ink.inkType != .marker else {
            loop = nil
            return trace("not one pen stroke added (\(before.strokes.count) → \(strokes.count), \(tools.mode))")
        }
        let points = CanvasTools.points(stroke, every: 1.5)
        if tools.scribbleErase, PenGestures.isScribble(points) {
            let searchBox = stroke.renderBounds.insetBy(dx: -20, dy: -20)
            let nearby = before.strokes.enumerated().filter { $0.element.renderBounds.intersects(searchBox) }
            let coveredLocal = PenGestures.scribbled(points, width: Self.width(stroke), strokes: nearby.map {
                (points: CanvasTools.points($0.element, every: 2), width: Self.width($0.element), erasable: $0.element.ink.inkType != .marker)
            })
            if !coveredLocal.isEmpty {
                let covered = Set(coveredLocal.map { nearby[$0].offset })
                loop = nil
                return erase(covered, from: before, scribble: stroke)
            }
        }
        if PenGestures.loopLive(tools), let ring = PenGestures.closedLoop(points), holdsSomething(ring, in: before.strokes) {
            loop = (strokes.count - 1, stroke.path.creationDate, ring)
        } else {
            loop = nil
        }
        trace("stroke \(points.count) points; loop \(loop != nil)")
    }

    /// The stroke's width in units (its points' middle size).
    static func width(_ stroke: PKStroke) -> Double {
        let sizes = stroke.path.map { Double($0.size.width) }.sorted()
        return sizes.isEmpty ? 2 : sizes[sizes.count / 2]
    }

    /// The scribble and what it covers go as one step: PencilKit's own step for the scribble is
    /// undone first (when that's what is on top), so a single Undo brings the writing back without
    /// the scribble; otherwise both go as a new step after it.
    private func erase(_ covered: Set<Int>, from before: PKDrawing, scribble: PKStroke) {
        guard let canvas else { return }
        let kept = PKDrawing(strokes: before.strokes.indices.filter { !covered.contains($0) }.map { before.strokes[$0] })
        var undone = false
        if let undo = canvas.undoManager, undo.canUndo {
            undo.undo()
            if Self.same(canvas.drawing.strokes, before.strokes) { undone = true } else { undo.redo() }  // something else was on top: leave it
        }
        if !undone {
            // The scribble's own step stays under this one; the rest must be as the scribble found it.
            let rest = canvas.drawing.strokes.filter { $0.path.creationDate != scribble.path.creationDate }
            guard Self.same(rest, before.strokes) else { return trace("scribble: the page changed meanwhile; left as it is") }
        }
        setDrawing(kept)
        controller.gestureDone += 1
        let end = scribble.path.last.map { $0.location.applying(scribble.transform) } ?? .zero
        UICanvasFeedbackGenerator(view: canvas).pathCompleted(at: CGPoint(x: end.x * canvas.zoomScale, y: end.y * canvas.zoomScale))
        trace("scribble erased \(covered.count)")
    }

    /// The same strokes, as far as a stroke just written can tell (PKDrawing's own == also weighs
    /// what PencilKit keeps beside the strokes, and an undone page never compared equal to the page
    /// before the stroke in the simulator).
    static func same(_ a: [PKStroke], _ b: [PKStroke]) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).allSatisfy { x, y in
            x.path.creationDate == y.path.creationDate && x.path.count == y.path.count && x.ink.inkType == y.ink.inkType
                && abs(x.renderBounds.minX - y.renderBounds.minX) < 0.5 && abs(x.renderBounds.maxY - y.renderBounds.maxY) < 0.5
        }
    }

    // MARK: Circle to Lasso

    /// Whether a loop holds anything the lasso would take (Included in Selection).
    private func holdsSomething(_ ring: [V], in strokes: [PKStroke]) -> Bool {
        let ringBounds: CGRect = {
            guard let first = ring.first else { return .null }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in ring.dropFirst() {
                if p.x < minX { minX = p.x }
                if p.x > maxX { maxX = p.x }
                if p.y < minY { minY = p.y }
                if p.y > maxY { maxY = p.y }
            }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -4, dy: -4)
        }()
        let takesStrokes = strokes.contains { s in
            guard s.renderBounds.intersects(ringBounds) else { return false }
            return tools.lassoTakes(tool: CanvasTools.tool(s)) && DrawingSelection.encloses(ring, points: CanvasTools.points(s))
        }
        guard !takesStrokes else { return true }
        if tools.lassoTakes(.text), (extras?.texts ?? []).contains(where: { !$0.locked && DrawingSelection.takes(ring, box: $0) }) { return true }
        if tools.lassoTakes(.shapes), !DrawingShapes.selected(extras?.shapes ?? [], loop: ring).isEmpty { return true }
        return tools.lassoTakes(.tape) && !DrawingTape.selected(extras?.tapes ?? [], loop: ring).isEmpty
    }

    /// A touch at this point of the canvas (its own coordinates) is on the remembered loop.
    func holdsLoop(at point: CGPoint) -> Bool {
        guard PenGestures.loopLive(tools), let loop, let canvas else { return false }
        let zoom = max(canvas.zoomScale, 0.01)
        return PenGestures.nearPath(V(point.x / zoom, point.y / zoom), loop.points, reach: max(6, 22 / zoom))
    }

    /// Held on: the loop goes (Undo brings it back as ink) and the lasso holds what it went round,
    /// with the pen to come back once that's let go.
    private func loopHeld() {
        guard let canvas, let loop else { return }
        self.loop = nil
        guard PenGestures.loopLive(tools) else { return }
        // The touch held there may have started a stroke of its own: it's cancelled.
        if canvas.drawingGestureRecognizer.isEnabled {
            canvas.drawingGestureRecognizer.isEnabled = false
            canvas.drawingGestureRecognizer.isEnabled = true
        }
        extras?.ownInk.drop()  // or one of the app's own ink (the brush, a dashed pen…: OwnInk.swift)
        before = nil
        var strokes = canvas.drawing.strokes
        guard strokes.indices.contains(loop.index), strokes[loop.index].path.creationDate == loop.created else { return }
        strokes.remove(at: loop.index)
        setDrawing(PKDrawing(strokes: strokes))
        extras?.choose(inside: loop.points.map { CGPoint(x: $0.x, y: $0.y) })
        guard controller.selected > 0 else { return }
        controller.returnTool = tools.mode
        controller.chooseTool?(.lasso)
        controller.gestureDone += 1
        if let first = loop.points.first {
            UICanvasFeedbackGenerator(view: canvas).pathCompleted(at: CGPoint(x: first.x * canvas.zoomScale, y: first.y * canvas.zoomScale))
        }
        trace("circle to lasso \(controller.selected)")
    }

    // MARK: Three fingers

    @objc private func swipedLeft() {
        trace("three fingers left; typing \(Self.typing)")
        guard !Self.typing else { return }
        controller.surface?.undo()
    }

    @objc private func swipedRight() {
        trace("three fingers right; typing \(Self.typing)")
        guard !Self.typing else { return }
        controller.surface?.redo()
    }

    /// Words are being typed somewhere (a text box, the note's words): the system's own three-finger
    /// swipe undoes the typing there, so the page leaves it be. The chapter's text, chosen but not
    /// editable, doesn't count.
    static var typing: Bool {
        FirstResponder.found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.wolFindFirstResponder(_:)), to: nil, from: nil, for: nil)
        switch FirstResponder.found {
        case let field as UITextField: return field.isEnabled
        case let view as UITextView: return view.isEditable
        default: return false
        }
    }

    // MARK: The laser's dot, hovering

    @objc private func hovered(_ g: UIHoverGestureRecognizer) {
        guard let canvas, tools.mode == .laser, tools.laserStyle == .dot else { return }
        switch g.state {
        case .began, .changed:
            let p = g.location(in: canvas), zoom = max(canvas.zoomScale, 0.01)
            controller.laser.hover(V(p.x / zoom, p.y / zoom))
        default:
            controller.laser.hover(nil)
        }
    }

    // MARK: Debug

    private func trace(_ line: String) {
        CanvasTools.trace("gestures: " + line)
    }

    #if DEBUG
    /// Debug builds (PenGestureDebug): writes these strokes as one step, as PencilKit would.
    func debugWrite(_ strokes: [DrawingData.Stroke], tools: DrawingTools) {
        guard let canvas else { return }
        let drawn = PencilConversion.pencilKit(DrawingData(width: tools.width, height: tools.height, paper: tools.paper, strokes: strokes),
                                               width: DrawingFormat.width).strokes
        setDrawing(PKDrawing(strokes: canvas.drawing.strokes + drawn))
    }

    /// Debug builds: one pen stroke written as PencilKit writes one (its own step to undo), then
    /// read as the end of a stroke is.
    func debugStroke(_ stroke: DrawingData.Stroke, tools: DrawingTools) {
        guard let canvas else { return }
        self.tools = tools
        began()
        let drawn = PencilConversion.pencilKit(DrawingData(width: tools.width, height: tools.height, paper: tools.paper, strokes: [stroke]),
                                               width: DrawingFormat.width).strokes
        setDrawing(PKDrawing(strokes: canvas.drawing.strokes + drawn))
        read()
    }

    /// Debug builds: where the remembered loop's line is, in window points, for a UI test to hold.
    var debugLoopPoint: CGPoint? {
        guard let loop, let canvas, let p = loop.points.first else { return nil }
        let zoom = canvas.zoomScale
        return canvas.convert(CGPoint(x: p.x * zoom, y: p.y * zoom), to: nil)
    }

    var debugRuler: Bool { canvas?.isRulerActive ?? false }
    /// Where the page's 0, 0 is in window points, and points per unit.
    var debugPage: [Double] {
        guard let canvas else { return [] }
        let origin = canvas.convert(CGPoint.zero, to: nil)
        return [Double(origin.x), Double(origin.y), Double(canvas.zoomScale)]
    }
    var debugPolicy: String {
        switch canvas?.drawingPolicy {
        case .anyInput: "anyInput"
        case .pencilOnly: "pencilOnly"
        default: "default"
        }
    }
    #endif
}

/// The first responder, found by sending an action down the responder chain.
@MainActor
enum FirstResponder {
    static weak var found: UIResponder?
}

extension UIResponder {
    @objc func wolFindFirstResponder(_ sender: Any?) {
        MainActor.assumeIsolated { FirstResponder.found = self }
    }
}

/// A touch held still (half a second) where `takes` says, without taking part in anything else:
/// GoodNotes' "tap and hold on the stroke" for Circle to Lasso. Fails as soon as the touch moves.
final class LoopHold: UIGestureRecognizer {
    var takes: (CGPoint) -> Bool = { _ in false }
    var onHold: () -> Void = {}
    private var start: CGPoint = .zero
    private var timer: DispatchWorkItem?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue), NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }
    convenience init() { self.init(target: nil, action: nil) }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.count == 1, numberOfTouches == 1, let touch = touches.first, let view else { return fail() }
        start = touch.location(in: view)
        guard takes(start) else { return fail() }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.state == .possible else { return }
                self.state = .recognized
                self.onHold()
            }
        }
        timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first, let view else { return }
        let at = touch.location(in: view)
        if hypot(at.x - start.x, at.y - start.y) > 8 { fail() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { fail() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { fail() }

    override func reset() {
        timer?.cancel()
        timer = nil
    }

    private func fail() {
        timer?.cancel()
        if state == .possible { state = .failed }
    }
}

// MARK: - The laser on the page

/// The laser pointer under the Pencil (or a finger that writes), from every sample the touch
/// reports (coalesced touches: a busy frame never flattens the trail into a few straight lines).
/// Takes no part in any other gesture; the page's own tool gesture keeps PencilKit from drawing.
final class LaserTrace: UIGestureRecognizer {
    var point: (CGPoint) -> SIMD2<Double> = { SIMD2(Double($0.x), Double($0.y)) }
    var began: (SIMD2<Double>) -> Void = { _ in }
    var moved: (SIMD2<Double>) -> Void = { _ in }
    var ended: () -> Void = {}
    private weak var touch: UITouch?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    convenience init() { self.init(target: nil, action: nil) }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touch == nil, touches.count == 1, let first = touches.first, let view else { return }
        touch = first
        began(point(first.location(in: view)))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch), let view else { return }
        for sample in event.coalescedTouches(for: touch) ?? [touch] { moved(point(sample.location(in: view))) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish(touches) }

    private func finish(_ touches: Set<UITouch>) {
        guard let touch, touches.contains(touch) else { return }
        self.touch = nil
        ended()
        state = .failed
    }

    override func reset() { touch = nil }
}
