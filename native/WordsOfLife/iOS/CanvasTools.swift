import PencilKit
import UIKit

/// The GoodNotes tools PencilKit doesn't have, on the iPad's canvas (DrawingCanvas owns one):
/// - the lasso: a loop (or a rectangle) takes the strokes mostly inside it; drag the box to move
///   them, a corner to resize, the round handle to turn; recolour, copy, cut, duplicate, delete
///   and paste from the toolbar;
/// - draw and hold: hold the Pencil still at the end of a stroke and it becomes the shape it looks
///   like (ShapeRecognizer);
/// - the eraser that leaves the pens or the highlighter alone;
/// - the Zoom Window: a strip along the bottom that writes, magnified, into a box on the page,
///   moving on along the line as you write;
/// - text boxes, as GoodNotes has them: pasted (a verse copied from the chapter, with its
///   reference) or made with the Text tool; a tap (a finger's, or the lasso's) chooses one, a second
///   tap or a double-tap types in it, a drag moves it, its corner squares scale it, its side circles
///   resize it and the round handle turns it; drawn under the ink, or over it once brought to the
///   front; the lasso takes them with the strokes.
/// Everything works in the drawing's own units (the format's), as the canvas does.
@MainActor
final class CanvasTools: NSObject, PKCanvasViewDelegate {
    let controller: DrawingController
    weak var canvas: PKCanvasView?
    weak var host: UIView?
    let overlay = ToolOverlay()
    var tools = DrawingTools()
    /// The page's size, in units.
    var page: CGSize { CGSize(width: Double(tools.width), height: Double(tools.height)) }
    /// How far down the lasso may move or paste strokes: the page grows to take them, as it does
    /// for writing below its foot.
    var reach: CGSize { CGSize(width: page.width, height: Double(DrawingFormat.maxHeight)) }
    /// Sets the main canvas's drawing (the coordinator's, which registers undo: back to the second
    /// drawing when given, else to the canvas's drawing as it was).
    /// The main canvas returns untouched loaded strokes verbatim, including in lasso snapshots.
    var loadedStrokeValues: ((PKDrawing) -> [DrawingData.Stroke])?
    private func strokeValues(_ drawing: PKDrawing) -> [DrawingData.Stroke] {
        loadedStrokeValues?(drawing) ?? PencilConversion.strokes(drawing, width: DrawingFormat.width,
            height: tools.height, pageWidth: tools.width, clampingToPage: false)
    }
    private var editingLeafObject = false
    var setDrawingUndoing: (PKDrawing, PKDrawing?) -> Void = { _, _ in }
    func setDrawing(_ drawing: PKDrawing, _ undoTo: PKDrawing? = nil) {
        if let before = undoTo ?? canvas?.drawing, dragging != nil || editingLeafObject {
            let old = strokeValues(before)
            let new = strokeValues(drawing)
            let before = DrawingData(height: tools.height, paper: tools.paper, strokes: old)
            controller.leafObjectsEdited(from: before, to: DrawingData(height: tools.height, paper: tools.paper, strokes: new),
                snapshot: controller.leafSnapshot(before, kinds: ["stroke"]))
        }
        setDrawingUndoing(drawing, undoTo)
    }

    private let toolGesture = ToolGesture()
    private let tracker = StrokeTracker()
    /// The Zoom Window's box on the page, to drag (or resize by its corner) with a finger.
    private let boxView = ZoomBoxView()
    /// The text boxes' views: under the ink, between the paper and the canvas, or over it (Front).
    let textLayer = UIView()
    let frontLayer = UIView()
    private var textViews: [TextBoxView] = []
    /// The Shapes and Tape tools' (CanvasShapesTape.swift): shapes under the text boxes, tape over
    /// everything; which are chosen; tape lifted with a tap (never saved); what's being drawn.
    var shapes: [DrawingData.Shape] = []
    var tapes: [DrawingData.Tape] = []
    var selectedShapes: [Int] = []
    var selectedTapes: [Int] = []
    var revealed: Set<DrawingData.Tape> = []
    let shapeLayer = UIView(), tapeLayer = UIView()
    let shapeContent = ObjectsView(), tapeContent = ObjectsView()
    var objectsShown: ObjectsShown?
    var making: [[Double]] = []
    var makingShape: DrawingData.Shape?
    var makingTape: DrawingData.Tape?
    let objectEraser = EraseWatcher()
    var objectsBeforeErase: ([DrawingData.Shape], [DrawingData.Tape])?
    var objectEraseAt: CGPoint?
    /// A finger on a text box (or the chosen things' handles) while fingers don't write: GoodNotes
    /// lets a finger choose, move and resize them with any tool.
    private let fingerGesture = ToolGesture()
    /// Typing in a text box (TypingBox).
    private var editor: TypingBox?
    /// A finger's tap on the page while fingers don't write: ends typing, makes a box with the Text
    /// tool, or lets go of what's chosen (GoodNotes' "tap outside").
    private let pageTap = UITapGestureRecognizer()
    /// The pens PencilKit can't draw (the brush, dashes, stabilization…), drawn by the app (OwnInk.swift).
    let ownInk = OwnInk()

    init(controller: DrawingController) {
        self.controller = controller
        super.init()
    }

    func install(in host: UIView, canvas: PKCanvasView) {
        self.host = host
        self.canvas = canvas
        overlay.frame = host.bounds
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(overlay)
        toolGesture.addTarget(self, action: #selector(toolMoved(_:)))
        toolGesture.isEnabled = false
        canvas.addGestureRecognizer(toolGesture)
        tracker.onHold = { [weak self] points in self?.snap(points) }
        tracker.point = { [weak self, weak canvas] touch in
            guard let self, let canvas else { return .zero }
            return self.units(touch.location(in: canvas))
        }
        canvas.addGestureRecognizer(tracker)
        boxView.isHidden = true
        boxView.moved = { [weak self] drag, state in self?.boxMoved(drag, state) }
        host.addSubview(boxView)
        for layer in [textLayer, frontLayer] {
            layer.frame = host.bounds
            layer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            layer.isUserInteractionEnabled = false
            layer.clipsToBounds = true
        }
        host.insertSubview(textLayer, belowSubview: canvas)
        host.insertSubview(frontLayer, belowSubview: overlay)
        installObjects(in: host)
        fingerGesture.addTarget(self, action: #selector(toolMoved(_:)))
        fingerGesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerGesture.takes = { [weak self] point in self?.fingerTakes(self?.units(point) ?? .zero) ?? false }
        canvas.addGestureRecognizer(fingerGesture)
        // Scrolling waits only as long as it takes to see that a finger isn't on a text box.
        canvas.panGestureRecognizer.require(toFail: fingerGesture)
        pageTap.addTarget(self, action: #selector(pageTapped(_:)))
        pageTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pageTap.cancelsTouchesInView = false
        pageTap.require(toFail: fingerGesture)
        canvas.addGestureRecognizer(pageTap)
        installOwnInk(in: host, canvas: canvas)
    }

    /// The canvas's settings changed (from updateUIView).
    func update(tools: DrawingTools, zoomWindow: Bool) {
        let modeChanged = tools.mode != self.tools.mode
        self.tools = tools
        guard let canvas else { return }
        let custom = Self.isCustom(tools)
        // The brush, dashes, stabilization… are the app's own ink, with PencilKit's drawing off.
        let own = !custom && PenInk.needsOwnInk(tools)
        canvas.drawingGestureRecognizer.isEnabled = !custom && !own
        toolGesture.isEnabled = custom
        var kinds = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        if fingersDraw { kinds.append(NSNumber(value: UITouch.TouchType.direct.rawValue)) }
        toolGesture.allowedTouchTypes = kinds
        tracker.allowedTouchTypes = kinds
        ownInk.tools = tools
        ownInk.gesture.allowedTouchTypes = kinds
        ownInk.gesture.isEnabled = own
        tracker.isEnabled = tools.snapShapes && tools.writing
        tracker.even = tools.mode == .ball || tools.mode == .marker
        fingerGesture.isEnabled = !fingersDraw
        pageTap.isEnabled = !fingersDraw
        updateObjectEraser(kinds: kinds)
        if modeChanged, tools.mode != .lasso, tools.mode != .text {
            commitEditing()
            deselect()  // a lasso move under way ends first, put back (`cancelDrag`)
        }
        if zoomWindow != (panel != nil) { zoomWindow ? openZoomWindow() : closeZoomWindow() }
        if let strip = panel?.canvas {
            strip.tool = canvas.tool
            strip.isUserInteractionEnabled = tools.mode != .lasso
            // The filtered eraser is our own gesture on the page; PencilKit's eraser in the strip
            // would take everything, so the strip doesn't erase with a filter on (erase on the page).
            strip.drawingGestureRecognizer.isEnabled = !custom
            // Fingers stop drawing once Apple Pencil has touched either canvas.
            if strip.drawingPolicy != canvas.drawingPolicy { strip.drawingPolicy = canvas.drawingPolicy }
        }
        refresh()
    }

    /// The lasso, the Text, Shapes and Tape tools, and the eraser with a filter use our own
    /// gesture; the rest is PencilKit's.
    static func isCustom(_ tools: DrawingTools) -> Bool {
        tools.mode == .lasso || tools.mode == .text || tools.mode == .shapes || tools.mode == .tape || tools.mode == .laser
            || (tools.mode == .eraser && tools.eraseFilter != .everything)
    }

    private var fingersDraw: Bool {
        guard let canvas else { return false }
        return canvas.drawingPolicy == .anyInput || (canvas.drawingPolicy == .default && !UIPencilInteraction.prefersPencilOnlyDrawing)
    }

    // MARK: Coordinates

    var zoom: CGFloat { canvas?.zoomScale ?? 1 }

    func units(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / zoom, y: p.y / zoom) }

    /// A point on the page (units) where it shows in the overlay.
    func onScreen(_ p: CGPoint) -> CGPoint {
        guard let canvas else { return p }
        return CGPoint(x: p.x * zoom - canvas.contentOffset.x + canvas.frame.minX, y: p.y * zoom - canvas.contentOffset.y + canvas.frame.minY)
    }

    /// Redraws the overlay after a scroll, zoom or change.
    func refresh() {
        layoutTexts()
        layoutObjects()
        layoutEditor()
        overlay.lasso = lassoLoop.map(onScreen)
        overlay.textBox = nil
        if let i = singleText, texts.indices.contains(i), editing == nil {
            // A box chosen with a tap: GoodNotes' thin outline and its left and right pills; a photo's
            // corners, sides and Rotate (lane photo-handles). None while it's dragged, or locked.
            let t = texts[i]
            let handles = draggingText || t.locked ? [] : TextBoxes.handles(t, lift: handleLift, sides: showsSides(t)).map { ($0.0, onScreen($0.1)) }
            let stem = t.isPhoto && !handles.isEmpty ? TextBoxes.rotateStem(t, lift: handleLift) : nil
            overlay.selection = nil
            overlay.textBox = (DrawingTexts.corners(t).map(onScreen), handles, stem.map { (onScreen($0.0), onScreen($0.1)) },
                               t.angle * .pi / 180, t.locked, t.isPhoto)
        } else if let i = editing, texts.indices.contains(i) {
            overlay.selection = nil
            overlay.textBox = (DrawingTexts.corners(texts[i]).map(onScreen), [], nil, 0, false, false)
        } else if let box = selectionBox {
            // A lasso selection: a dashed box; with Resize, a solid one with corners and Rotate below.
            let corners = DrawingSelection.corners(box).map { CGPoint(x: $0.x, y: $0.y).applying(live) }
            let turn = DrawingSelection.rotateHandle(box, lift: handleLift)
            let rotate = CGPoint(x: turn.x, y: turn.y).applying(live)
            overlay.selection = (corners.map(onScreen), onScreen(rotate), transforming && dragging == nil)
        } else {
            overlay.selection = nil
        }
        publishMenu()
        // The picture of the lifted ink: following the drag, or, once let go, standing where it was
        // put until PencilKit has drawn the ink there (`settling`).
        if let (lifted, live) = liftedBox.map({ ($0, live) }) ?? settling.map({ ($0.box, $0.change) }) {
            // Shown at once, never faded in (a layer of its own fades by itself when it's shown or
            // given its picture): the ink is cut out of the canvas the moment it's lifted.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            overlay.lifted.isHidden = false
            overlay.lifted.anchorPoint = .zero
            overlay.lifted.setAffineTransform(.identity)
            overlay.lifted.frame = CGRect(origin: onScreen(lifted.origin), size: CGSize(width: lifted.width * zoom, height: lifted.height * zoom))
            let moved = lifted.origin.applying(live)
            overlay.lifted.setAffineTransform(CGAffineTransform(a: live.a, b: live.b, c: live.c, d: live.d,
                                                                tx: (moved.x - lifted.origin.x) * zoom, ty: (moved.y - lifted.origin.y) * zoom))
            CATransaction.commit()
        } else if !overlay.lifted.isHidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            overlay.lifted.isHidden = true
            CATransaction.commit()
        }
        cutOut?.layout(zoom: zoom)
        overlay.eraser = eraserAt.map { (onScreen($0), tools.size / 2 * zoom) }
        if panel != nil {
            layoutPanel()
            let frame = CGRect(origin: onScreen(zoomBox.origin), size: CGSize(width: zoomBox.width * zoom, height: zoomBox.height * zoom))
            overlay.zoomBox = frame
            // Where Next line (or reaching the line's end) puts it.
            let next = WritingStrip.nextLine(zoomBox)
            overlay.nextZoomBox = CGRect(origin: onScreen(next.origin), size: CGSize(width: next.width * zoom, height: next.height * zoom))
            boxView.frame = frame
            boxView.isHidden = false
            if let panel { host?.bringSubviewToFront(panel) }
        } else {
            overlay.zoomBox = nil
            overlay.nextZoomBox = nil
            boxView.isHidden = true
        }
        overlay.redraw()
    }

    // MARK: Lasso

    private var lassoLoop: [CGPoint] = []
    private var lassoStart: CGPoint?
    /// The chosen strokes, by index in the drawing.
    private(set) var selected: [Int] = []
    private(set) var selectionBox: CGRect?
    /// The free-form loop the selection was drawn with, moved with it since (nil for a rectangle,
    /// a tap or none): the loop a question marked on it takes, and the marks that move with it are
    /// those inside it (DrawingController.liftMarks).
    private(set) var chosenLoop: [CGPoint]?
    /// A move, resize or turn under way: the change so far, and the strokes lifted off the page.
    private(set) var live = CGAffineTransform.identity
    private(set) var dragging: DrawingSelection.Handle?
    private var dragStart: CGPoint = .zero
    private var liftedBox: CGRect?
    private var liftedStrokes: [PKStroke] = []
    private var beforeDrag: PKDrawing?
    /// What was lifted, by index, as it was when the drag began: what's chosen can change during it
    /// (a Pencil double-tap or squeeze changing the tool lets go of the selection).
    private var lifted: (strokes: [Int], texts: [Int], shapes: [Int], tapes: [Int]) = ([], [], [], [])
    /// The page as it was when the lift took the chosen strokes off the canvas, while a lasso move
    /// is under way: what a recovery copy, a save or a check made mid-drag reads (PencilCanvas's
    /// `page`), so it never misses the lifted strokes (lane S2's data-safety review, 2026-10-24).
    var liftedFrom: PKDrawing? { beforeDrag }
    private var handleLift: CGFloat { 30 / zoom }

    // MARK: The lifted ink, between the canvas's drawings
    //
    // PencilKit draws a page given to it whole a while after it's given: about 0.1 s for a full page
    // in the simulator, about 2 s on his iPad (2026-11-21: a verse box let go stood in its new place
    // while the writing on it still showed where it had been, "it took like 2 seconds"). The boxes
    // are views and move at once, so the ink is kept in step by hand: at the lift it is cut out of
    // the canvas where it stood (`cutOut`, a mask, there at once), and at the put-down the picture
    // that followed the drag stays where it was let go (`settling`) until the canvas has drawn the
    // page (`pageDrawn`). Neither changes the page: the canvas's drawing is set as before.

    /// A move let go whose ink the canvas hasn't drawn in its place yet: the picture's box as lifted,
    /// and the change it ended with.
    private(set) var settling: (box: CGRect, change: CGAffineTransform)?
    /// The lifted ink cut out of the canvas where it stood, until the canvas has drawn the page
    /// without it (or, let go meanwhile, with it where it was put).
    private var cutOut: InkCutOut?
    /// Counts the waits for the canvas, so an older one's end changes nothing.
    private var drawnWaits = 0
    /// The pages given to the canvas in this move that it hasn't said it has drawn: the lift's (the
    /// page without the lifted ink) and the put-down's. A move let go before the lift's page is drawn
    /// hears of that page first, with the moved ink still to come: the picture waits for the second.
    /// Should the canvas draw both at once and say so once, the picture waits out `settleMost` (it
    /// shows the ink where it is, so nothing is wrong meanwhile).
    private var pagesOwed = 0
    /// How long the picture stays at most, should the canvas never say it has drawn the page.
    static let settleMost = 4.0
    /// After the canvas says it has drawn the page, this long without it saying so again: it says so
    /// once for each drawing it was given, and the lift's can come just before the put-down's.
    static let drawnQuiet = 0.12

    /// The canvas has finished drawing its page (PencilCanvas's delegate).
    func pageDrawn() {
        #if DEBUG
        drawnCalls += 1
        #endif
        guard settling != nil || cutOut != nil else { pagesOwed = 0; return }
        pagesOwed = max(0, pagesOwed - 1)
        // Let go, with the lift's page only now drawn: the moved ink is still to come.
        if settling != nil, pagesOwed > 0 { return }
        drawnWaits += 1
        let wait = drawnWaits
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.drawnQuiet) { [weak self] in
            guard let self, self.drawnWaits == wait else { return }
            // Still carried: the page under the picture is drawn without the lifted ink, so the mask
            // can go (it also cut what crossed that ink). Let go: the ink is drawn where it was put.
            if self.dragging != nil { self.dropCutOut() } else { self.endSettling() }
        }
    }

    /// The picture let go of and the mask taken off: the canvas shows the page by itself.
    func endSettling() {
        guard settling != nil || (cutOut != nil && dragging == nil) else { return }
        drawnWaits += 1
        pagesOwed = 0
        settling = nil
        setLiftedPicture(nil)
        dropCutOut()
        #if DEBUG
        settledAt = CACurrentMediaTime()
        #endif
        refresh()
    }

    /// The picture that follows the drag, put there or taken away at once (no fade).
    private func setLiftedPicture(_ picture: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.lifted.contents = picture
        CATransaction.commit()
    }

    private func dropCutOut() {
        guard let cutOut else { return }
        self.cutOut = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if canvas?.layer.mask === cutOut.root { canvas?.layer.mask = nil }
        CATransaction.commit()
    }

    @objc private func toolMoved(_ g: ToolGesture) {
        guard let canvas else { return }
        // The laser pointer leaves nothing: PenGesturesPad's LaserTrace shows it.
        if tools.mode == .laser { return }
        let p = units(g.location(in: canvas))
        let finger = g === fingerGesture
        // Text boxes first: their handles, a tap or drag on one, or the Text tool making one.
        if textPress != nil || (g.state == .began && textTouchBegan(at: p, finger: finger)) {
            textTouchMoved(g.state, at: p)
            refresh()
            return
        }
        if tools.mode == .eraser, !finger { return erase(at: p, state: g.state) }
        if tools.mode == .shapes || tools.mode == .tape, !finger { return makeObject(at: p, state: g.state) }
        switch g.state {
        case .began:
            // A lasso selection moves from inside it; its corners and Rotate only once Resize is on.
            if let box = selectionBox, singleText == nil,
               let handle = DrawingSelection.handle(at: .init(p.x, p.y), box: box, reach: 24 / zoom, lift: handleLift),
               transforming || handle == .inside {
                lift(handle, at: p)
            } else if finger {
                return
            } else {
                deselect()
                lassoStart = p
                lassoLoop = [p]
            }
        case .changed:
            if dragging != nil, selectionBox != nil {
                dragged(to: p)
            } else if let start = lassoStart {
                if tools.lassoStyle == .rectangle {
                    lassoLoop = DrawingSelection.rectangle(from: .init(start.x, start.y), to: .init(p.x, p.y)).map { CGPoint(x: $0.x, y: $0.y) }
                } else if let last = lassoLoop.last, hypot(p.x - last.x, p.y - last.y) * zoom >= 2 {
                    lassoLoop.append(p)
                }
            }
        case .ended:
            if dragging != nil { putDown() } else { finishLasso() }
        default:
            if dragging != nil { live = .identity; putDown() }
            lassoLoop = []
            lassoStart = nil
        }
        refresh()
    }

    /// A move, resize or turn of what's lifted, to `p` (the page's units).
    private func dragged(to p: CGPoint) {
        guard let dragging, let box = selectionBox else { return }
        let v = DrawingSelection.V(p.x, p.y)
        switch dragging {
        case .inside:
            let d = DrawingSelection.clampedMove(.init(p.x - dragStart.x, p.y - dragStart.y), box: box,
                                                 width: reach.width, height: reach.height)
            live = DrawingSelection.moving(d)
        case .corner(let i):
            let (anchor, factor) = DrawingSelection.resizeFactor(box: box, corner: i, to: v)
            live = DrawingSelection.scaling(about: anchor, by: factor)
        case .rotate:
            live = DrawingSelection.turning(about: .init(box.midX, box.midY),
                                            by: DrawingSelection.turn(box: box, from: .init(dragStart.x, dragStart.y), to: v))
        }
        controller.dragMarks(live)
    }

    private func finishLasso() {
        guard let canvas else { return }
        let loop = lassoLoop.map { DrawingSelection.V($0.x, $0.y) }
        let tapped = lassoStart
        lassoLoop = []
        lassoStart = nil
        chosenLoop = nil
        guard loop.count >= 3 else {
            // A tap on tape lifts it or lays it down (tape lies over everything, so it's the tape's
            // even over a text box it hides); on a text box, chooses it (GoodNotes' tap-selection,
            // with its side pills); on a shape, chooses it to move, resize or restyle.
            if let p = tapped, revealTape(at: p) {
                return
            } else if let p = tapped, let card = VerseCards.tap(texts, at: p) {
                // The Pencil's tap on a verse card's fold or reference, as a finger's (pageTapped).
                if case .open(let passage) = card.tap { controller.openPassage?(passage) } else { perform(.foldCard(card.index)) }
            } else if let p = tapped, let i = hitText(p) {
                choose(i)
            } else if let p = tapped,
                      let i = shapes.indices.last(where: { DrawingShapes.contains(shapes[$0], .init(p.x, p.y), slop: 8 / zoom) }) {
                selected = []
                selectedTexts = []
                selectedTapes = []
                selectedShapes = [i]
                chosenByLasso = true
                transforming = false
                updateSelection()
            }
            return
        }
        // What Included in Selection lets the lasso take: the pens' strokes, the highlighter's, text
        // boxes. A stroke or a box counts when most of it is inside (DrawingSelection.takes). A
        // locked box stays out.
        let strokes = canvas.drawing.strokes
        let points = strokes.map { Self.points($0) }
        selectedTexts = tools.lassoTakes(.text) ? texts.indices.filter { !texts[$0].locked && DrawingSelection.takes(loop, box: texts[$0]) } : []
        // And what's written on the boxes it takes goes with them (DrawingSelection.onBoxes).
        let enclosed = strokes.indices.filter { DrawingSelection.encloses(loop, points: points[$0]) }
        let onBoxes = DrawingSelection.onBoxes(points, boxes: selectedTexts.map { texts[$0] })
        selected = DrawingSelection.taken(enclosed: enclosed, onBoxes: onBoxes).filter { tools.lassoTakes(tool: Self.tool(strokes[$0])) }
        selectedShapes = tools.lassoTakes(.shapes) ? DrawingShapes.selected(shapes, loop: loop) : []
        selectedTapes = tools.lassoTakes(.tape) ? DrawingTape.selected(tapes, loop: loop) : []
        chosenByLasso = true
        transforming = false
        // A rectangle's four corners aren't a loop drawn round the writing.
        chosenLoop = loop.count > 4 ? loop.map { CGPoint(x: $0.x, y: $0.y) } : nil
        updateSelection()
    }

    /// A PencilKit stroke's tool in the shared format (the highlighter's "marker", else "pen"), for
    /// Included in Selection and Convert to Text.
    static func tool(_ stroke: PKStroke) -> String { stroke.ink.inkType == .marker ? "marker" : "pen" }

    /// Circle to Lasso (PenGesturesPad.swift): what a loop drawn with a pen holds, chosen as the
    /// lasso's own loop would choose it.
    func choose(inside loop: [CGPoint]) {
        guard loop.count >= 3 else { return }
        commitEditing()
        deselect()
        lassoLoop = loop
        lassoStart = loop.first
        finishLasso()
        refresh()
    }

    /// A stroke's points on the page (its transform applied, erased parts left out).
    static func points(_ stroke: PKStroke, every step: CGFloat = 5) -> [DrawingSelection.V] {
        // What shows of it, wherever it was moved (PencilStyles.visibleRuns).
        PencilStyles.visibleRuns(stroke, step: step).flatMap { run in
            run.map { point in
                let p = point.location.applying(stroke.transform)
                return DrawingSelection.V(p.x, p.y)
            }
        }
    }

    func updateSelection() {
        guard let canvas else { return }
        // The page's strokes read once: each `drawing.strokes` hands back a copy of every stroke on
        // the page, so asking per chosen stroke froze a full page (0.6 s for 1,567 of 1,628 strokes
        // in the simulator, 2026-11-21; his iPad logged stalls of 3 to 5 s) each time a loop closed
        // or a move was put down. Nothing chosen but boxes: the ink isn't read at all.
        let strokes = selected.isEmpty ? [] : canvas.drawing.strokes
        selected = selected.filter { strokes.indices.contains($0) }
        selectedTexts = selectedTexts.filter { texts.indices.contains($0) }
        selectedShapes = selectedShapes.filter { shapes.indices.contains($0) }
        selectedTapes = selectedTapes.filter { tapes.indices.contains($0) }
        var box = selected.reduce(CGRect.null) { $0.union(strokes[$1].renderBounds) }
        for i in selectedTexts { box = box.union(DrawingTexts.bounds(texts[i])) }
        for i in selectedShapes { box = box.union(DrawingShapes.bounds(shapes[i])) }
        for i in selectedTapes { box = box.union(DrawingTape.bounds(tapes[i])) }
        selectionBox = box.isNull ? nil : box
        if box.isNull { chosenLoop = nil }
        let count = selected.count + selectedTexts.count + selectedShapes.count + selectedTapes.count
        if controller.selected != count { controller.selected = count }
        refresh()
    }

    private var hasSelection: Bool { !selected.isEmpty || !selectedTexts.isEmpty || !selectedShapes.isEmpty || !selectedTapes.isEmpty }

    func deselect() {
        cancelDrag()
        chosenLoop = nil
        guard hasSelection || selectionBox != nil else { return }
        selected = []
        selectedTexts = []
        selectedShapes = []
        selectedTapes = []
        chosenByLasso = false
        transforming = false
        updateSelection()
    }

    /// One text box chosen with a tap (its outline and side pills, the formatting menu).
    private func choose(_ i: Int) { choose([i]) }

    /// Several boxes chosen at once (a passage's verses) are a lasso's selection: its dashed box and menu.
    private func choose(_ indices: [Int]) {
        chosenLoop = nil
        selected = []
        selectedTexts = indices
        selectedShapes = []
        selectedTapes = []
        chosenByLasso = indices.count > 1
        transforming = false
        updateSelection()
    }

    /// Takes the chosen strokes off the page into a picture that follows the drag, so a move
    /// redraws one layer rather than the whole drawing.
    private func lift(_ handle: DrawingSelection.Handle, at p: CGPoint) {
        guard let canvas, let box = selectionBox else { return }
        endSettling()  // a move let go a moment ago: its picture is this layer's
        TimingLog.action("drawing box.lasso lift")
        dragging = handle
        dragStart = p
        live = .identity
        beforeDrag = canvas.drawing
        controller.lassoMoving = true
        let strokes = canvas.drawing.strokes
        lifted = (selected.filter { strokes.indices.contains($0) }, selectedTexts, selectedShapes, selectedTapes)
        liftedStrokes = lifted.strokes.map { strokes[$0] }
        let picture = PKDrawing(strokes: liftedStrokes)
        var image = UIImage()
        #if DEBUG
        let began = CACurrentMediaTime()
        #endif
        // Within the picture budget: everything on a tall page chosen at once would ask for hundreds of
        // megabytes at the screen's scale (lane tall-pages). The layer shows it at the box's size either way.
        let scale = DrawingFormat.pictureScale((canvas.window?.screen.scale ?? 2) * zoom, for: box.size)
        UITraitCollection(userInterfaceStyle: canvas.traitCollection.userInterfaceStyle).performAsCurrent {
            image = picture.image(from: box, scale: scale)
        }
        setLiftedPicture(image.cgImage)
        #if DEBUG
        let pictured = CACurrentMediaTime()
        liftParts.pixels = Double(image.cgImage?.width ?? 0) * Double(image.cgImage?.height ?? 0)
        #endif
        liftedBox = box
        // The questions, prayers and actions marked on what's lifted go with it.
        controller.liftMarks(inside: chosenLoop ?? DrawingSelection.corners(box).map { CGPoint(x: $0.x, y: $0.y) })
        let kept = Set(lifted.strokes)
        if !kept.isEmpty {
            // Off the canvas where it stood, now: the canvas goes on showing it there until it has
            // drawn the page without it.
            let cut = InkCutOut(liftedStrokes, box: box, zoom: zoom)
            cutOut = cut
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvas.layer.mask = cut.root
            CATransaction.commit()
            pagesOwed = 1
            canvas.drawing = PKDrawing(strokes: strokes.indices.filter { !kept.contains($0) }.map { strokes[$0] })
        }
        #if DEBUG
        liftParts.picture = pictured - began
        liftParts.page = CACurrentMediaTime() - pictured
        #endif
    }

    /// Ends a lasso move under way with everything put back where it was (no step to undo), before
    /// anything else changes the page: an Undo, a tool change, a paste. Their indices would no
    /// longer match what was lifted.
    func cancelDrag() {
        guard dragging != nil, beforeDrag != nil else { return }
        live = .identity
        // At once, the picture gone: what ends the drag (an Undo, a paste) changes the page next.
        putDown(holdingPicture: false)
    }

    /// Puts the lifted strokes back, changed, as one step to undo: always rebuilt from the page as it
    /// was at the lift and what was lifted then, a moved stroke changed only by its transform (its
    /// path, and so what an eraser took off it, kept as they were). Nothing moved (a tap inside, a
    /// cancelled drag): the page as it was, and no step to undo.
    private func putDown(holdingPicture: Bool = true) {
        guard let canvas, let before = beforeDrag else { return }
        if let box = liftedBox { live = DrawingSelection.keptOnPage(live, box: box, width: page.width) }
        let change = live, taken = lifted
        TimingLog.action("drawing box.lasso put down")
        // The picture stays where it's let go until the canvas has drawn the ink there.
        let held = holdingPicture && !taken.strokes.isEmpty ? liftedBox.map { (box: $0, change: change) } : nil
        // The marks that went with it move for good, in the same step to undo as the writing.
        controller.putDownMarks(change, page: page, undo: change == .identity ? nil : canvas.undoManager)
        if change != .identity { chosenLoop = chosenLoop?.map { $0.applying(change) } }
        // What was lifted is let go first (so a page change below can't end this drag again), but the
        // drag stays under way until the page is put back: each change of the page would otherwise
        // work the selection out again.
        live = .identity
        liftedBox = nil
        liftedStrokes = []
        lifted = ([], [], [], [])
        beforeDrag = nil
        if held == nil {
            setLiftedPicture(nil)
            dropCutOut()
            pagesOwed = 0
        } else {
            pagesOwed += 1  // the page as put down, given to the canvas below
        }
        defer {
            dragging = nil
            controller.lassoMoving = false
            // Set after the page is: a change of the page from here on that isn't this put-down's
            // ends the wait (`drawingChanged`).
            if let held {
                settling = held
                drawnWaits += 1
                let wait = drawnWaits
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleMost) { [weak self] in
                    guard let self, self.drawnWaits == wait else { return }
                    self.endSettling()
                }
            }
            updateSelection()
        }
        if change == .identity {
            if !taken.strokes.isEmpty { canvas.drawing = before }
        } else {
            // One step to undo: the strokes and the texts change in the same event.
            if !taken.strokes.isEmpty {
                var strokes = before.strokes
                for i in taken.strokes where strokes.indices.contains(i) {
                    strokes[i].transform = strokes[i].transform.concatenating(change)
                }
                // Straight to the page as moved, never by way of the page as it was. Given that page
                // first (lane S2 did, for 11 ms saved at once on a small page), the canvas draws the ink
                // back where it had been and then leaves it there: PencilKit doesn't draw again for
                // strokes whose place alone changed, until something else touches the page. The boxes,
                // being views, were already in their new place: "the bible verse will move but if there
                // are verses AND writings, they often freeze for a while before moving" (2026-11-21;
                // `inkShownError` read 0.82 two seconds after a move that way, 0.06 this way). One step
                // to undo, back to the page as it was.
                setDrawing(PKDrawing(strokes: strokes), before)
            }
            let movedTexts = taken.texts.filter { texts.indices.contains($0) }
            if !movedTexts.isEmpty {
                var moved = texts
                for i in movedTexts { moved[i] = DrawingTexts.applying(change, to: texts[i], width: page.width, height: reach.height) }
                setTexts(moved)
                grow(for: movedTexts.map { moved[$0] })
            }
            let movedShapes = taken.shapes.filter { shapes.indices.contains($0) }
            if !movedShapes.isEmpty {
                var moved = shapes
                for i in movedShapes { moved[i] = DrawingShapes.applying(change, to: shapes[i], width: page.width, height: reach.height) }
                setShapes(moved)
                growForObjects(movedShapes.map { DrawingShapes.bounds(moved[$0]) })
            }
            let movedTapes = taken.tapes.filter { tapes.indices.contains($0) }
            if !movedTapes.isEmpty {
                var moved = tapes
                for i in movedTapes { moved[i] = DrawingTape.applying(change, to: tapes[i], width: page.width, height: reach.height) }
                setTapes(moved)
                growForObjects(movedTapes.map { DrawingTape.bounds(moved[$0]) })
            }
        }
    }

    /// The toolbar's and the Object Menu's actions on the chosen strokes and text boxes (and Paste).
    func perform(_ action: DrawingController.SelectionAction) {
        editingLeafObject = action.replacesWriting; defer { editingLeafObject = false }
        guard let canvas else { return }
        cancelDrag()
        // What's chosen after these isn't what the loop was drawn round.
        if [.duplicate, .cut, .delete, .paste, .pasteClipboard].contains(action) { chosenLoop = nil }
        var strokes = canvas.drawing.strokes
        let offset = DrawingSelection.moving(DrawingSelection.duplicateOffset)
        switch action {
        case .recolor(let color):
            guard hasSelection else { return }
            if !selected.isEmpty {
                for i in selected { strokes[i].ink = PKInk(strokes[i].ink.inkType, color: PencilConversion.inkColor(color)) }
                setDrawing(PKDrawing(strokes: strokes))
            }
            if !selectedTexts.isEmpty { restyle(.color(color)) }
            if !selectedShapes.isEmpty {
                var all = shapes
                for i in selectedShapes { all[i].color = color }
                setShapes(all)
            }
            if !selectedTapes.isEmpty {
                var all = tapes
                for i in selectedTapes { all[i].color = color }
                setTapes(all)
            }
        case .shapeFill, .shapeWidth, .revealTape, .removeAllTape:
            performObjects(action)
        case .duplicate:
            guard hasSelection else { return }
            let shift = CGAffineTransform(translationX: DrawingSelection.duplicateOffset.x, y: DrawingSelection.duplicateOffset.y)
            // Each copy a stroke of its own: moved, and made now (copies of one dashed line's parts
            // share their new moment, as the parts shared theirs), so none is read with its original.
            var fresh: [Date: Date] = [:]
            let now = Date()
            let copies = selected.map { i -> PKStroke in
                var s = strokes[i]
                let made = fresh[s.path.creationDate] ?? now.addingTimeInterval(Double(fresh.count) * 0.000001)
                fresh[s.path.creationDate] = made
                let path = PKStrokePath(controlPoints: Array(s.path), creationDate: made)
                if s.mask != nil {
                    // A masked stroke (dashed, dotted, or cut by PencilKit's eraser) made unmoved,
                    // then moved: from iPadOS 27 PencilKit reads its shown ranges when its path is
                    // set, against the transform it has then, and keeps them (PencilStyles.unmoved).
                    let moved = s.transform.concatenating(shift)
                    s = PKStroke(ink: s.ink, path: path, transform: .identity, mask: s.mask, randomSeed: s.randomSeed)
                    s.transform = moved
                } else {
                    s.transform = s.transform.concatenating(shift)
                    s.path = path
                }
                return s
            }
            let textCopies = selectedTexts.map { i -> DrawingData.Text in
                var copy = DrawingTexts.applying(offset, to: texts[i], width: page.width, height: reach.height)
                copy.locked = false
                return copy
            }
            let shapeCopies = selectedShapes.map { DrawingShapes.applying(offset, to: shapes[$0], width: page.width, height: reach.height) }
            let tapeCopies = selectedTapes.map { DrawingTape.applying(offset, to: tapes[$0], width: page.width, height: reach.height) }
            // Past a limit Save would refuse the page: nothing is duplicated.
            guard DrawingShapes.withinLimits(strokes: strokes.count + copies.count, texts: texts.count + textCopies.count,
                                             shapes: shapes.count + shapeCopies.count, tapes: tapes.count + tapeCopies.count) else { return }
            let ranges = (strokes.count..<(strokes.count + copies.count), texts.count..<(texts.count + textCopies.count),
                          shapes.count..<(shapes.count + shapeCopies.count), tapes.count..<(tapes.count + tapeCopies.count))
            // Everything in first, then what's chosen, so no index is checked against a list not yet grown.
            if !copies.isEmpty { setDrawing(PKDrawing(strokes: strokes + copies)) }
            if !textCopies.isEmpty { setTexts(texts + textCopies) }
            if !shapeCopies.isEmpty || !tapeCopies.isEmpty { setObjects(shapes: shapes + shapeCopies, tapes: tapes + tapeCopies) }
            selected = Array(ranges.0)
            selectedTexts = Array(ranges.1)
            selectedShapes = Array(ranges.2)
            selectedTapes = Array(ranges.3)
        case .copy, .cut:
            guard hasSelection else { return }
            DrawingController.clipboard = PencilConversion.strokes(PKDrawing(strokes: selected.map { strokes[$0] }),
                                                                   width: DrawingFormat.width, height: tools.height, pageWidth: tools.width)
            DrawingController.clipboardTexts = selectedTexts.map { texts[$0] }
            DrawingController.clipboardShapes = selectedShapes.map { shapes[$0] }
            DrawingController.clipboardTapes = selectedTapes.map { tapes[$0] }
            // Copied words go on the system pasteboard too, for pasting elsewhere.
            if !DrawingController.clipboardTexts.isEmpty {
                UIPasteboard.general.string = DrawingController.clipboardTexts.map(\.text).joined(separator: "\n\n")
            }
            DrawingController.clipboardChange = UIPasteboard.general.changeCount
            controller.clipboardCount = DrawingController.clipboardTotal
            if case .cut = action { delete() }
            return
        case .delete:
            delete()
            return
        case .paste:
            let clip = DrawingController.clipboard, clipTexts = DrawingController.clipboardTexts
            guard DrawingController.clipboardTotal > 0 else { return }
            // Where they were copied from, a little down and to the right, and kept on the page.
            let clipShapes = DrawingController.clipboardShapes.map { DrawingShapes.applying(offset, to: $0, width: page.width, height: reach.height) }
            let clipTapes = DrawingController.clipboardTapes.map { DrawingTape.applying(offset, to: $0, width: page.width, height: reach.height) }
            let moved = clip.map { DrawingSelection.applying(offset, to: $0, width: reach.width, height: reach.height) }
            let pasted = PencilConversion.pencilKit(DrawingData(width: tools.width, height: tools.height, paper: tools.paper, strokes: moved),
                                                    width: DrawingFormat.width).strokes
            let movedTexts = clipTexts.map { DrawingTexts.applying(offset, to: $0, width: page.width, height: reach.height) }
            // Past a limit Save would refuse the page: nothing is pasted.
            guard DrawingShapes.withinLimits(strokes: strokes.count + pasted.count, texts: texts.count + movedTexts.count,
                                             shapes: shapes.count + clipShapes.count, tapes: tapes.count + clipTapes.count) else { return }
            let ranges = (strokes.count..<(strokes.count + pasted.count), texts.count..<(texts.count + movedTexts.count),
                          shapes.count..<(shapes.count + clipShapes.count), tapes.count..<(tapes.count + clipTapes.count))
            // Everything in first, then what's chosen, so no index is checked against a list not yet grown.
            if !pasted.isEmpty { setDrawing(PKDrawing(strokes: strokes + pasted)) }
            if !movedTexts.isEmpty {
                setTexts(texts + movedTexts)
                grow(for: movedTexts)
            }
            if !clipShapes.isEmpty || !clipTapes.isEmpty {
                setObjects(shapes: shapes + clipShapes, tapes: tapes + clipTapes)
                growForObjects(clipShapes.map(DrawingShapes.bounds) + clipTapes.map(DrawingTape.bounds))
            }
            selected = Array(ranges.0)
            selectedTexts = Array(ranges.1)
            selectedShapes = Array(ranges.2)
            selectedTapes = Array(ranges.3)
        case .deselect:
            commitEditing()
            deselect()
            return
        case .restyle(let change):
            restyle(change)
        case .front, .back:
            arrange(front: action == .front)
        case .lock, .unlock:
            guard !selectedTexts.isEmpty else { return }
            var all = texts
            for i in selectedTexts { all[i].locked = action == .lock }
            setTexts(all)
        case .editText:
            if let i = singleText ?? selectedTexts.first { startEditing(i) }
            return
        case .transform:
            transforming.toggle()
        case .pasteClipboard:
            let board = UIPasteboard.general
            if board.changeCount != DrawingController.clipboardChange || controller.clipboardCount == 0, let words = board.string {
                return pasteText(words, at: nil)
            }
            return perform(.paste)
        case .screenshot, .convertToText:
            guard hasSelection else { return }
            commitEditing()
            let chosen = DrawingData(width: tools.width, height: tools.height, paper: "plain",
                                     strokes: PencilConversion.strokes(PKDrawing(strokes: selected.map { strokes[$0] }), width: DrawingFormat.width,
                                                                       height: tools.height, pageWidth: tools.width),
                                     texts: selectedTexts.map { texts[$0] }, shapes: selectedShapes.map { shapes[$0] },
                                     tapes: selectedTapes.map { tapes[$0] })
            if action == .screenshot { controller.screenshot?(chosen) } else { controller.convert?(chosen) }
            return
        case .replaceHandwriting(let text):
            // The chosen pen strokes go and the text box takes their place, in one event so it's one
            // step to undo; the highlighter's strokes and the chosen boxes stay. The new box is chosen.
            let gone = Set(selected.filter { Self.tool(strokes[$0]) != "marker" })
            guard !gone.isEmpty, texts.count < DrawingFormat.maxTexts else { return }
            let before = DrawingData(width: tools.width, height: tools.height, paper: tools.paper,
                strokes: strokeValues(PKDrawing(strokes: strokes)),
                texts: texts, shapes: shapes, tapes: tapes)
            controller.leafHandwritingConverted(from: before, strokes: gone.sorted(), to: text)
            selected = []
            selectedTexts = []
            setDrawing(PKDrawing(strokes: strokes.indices.filter { !gone.contains($0) }.map { strokes[$0] }))
            let index = texts.count
            setTexts(texts + [text])
            grow(for: [text])
            choose(index)
            return
        case .cropPhoto:
            guard let i = PhotoCrop.target(texts, chosen: selectedTexts, others: selected.count + selectedShapes.count + selectedTapes.count) else { return }
            commitEditing()
            controller.cropPhoto?(.init(index: i, box: texts[i], pageWidth: Double(page.width)))
            return
        case .setCrop(let i, let was, let crop):
            // Only the box the sheet was opened on, as it was then; the kept part stays where it shows.
            guard texts.indices.contains(i), texts[i] == was, let uid = was.photo, let image = PagePhotos.image(uid) else { return }
            guard let box = PhotoCrop.cropped(was, to: crop, pixelWidth: image.width, pixelHeight: image.height, pageWidth: Double(page.width)),
                  box != was else { return }
            var all = texts
            all[i] = box
            setTexts(all)
            grow(for: [box])
            choose(i)
            return
        case .verseCards(let on):
            commitEditing()
            setTexts(VerseCards.carding(texts, on: on))
        case .foldCard(let i):
            setTexts(VerseCards.folding(texts, at: i))
        }
        updateSelection()
    }

    private func delete() {
        guard let canvas, hasSelection else { return }
        let gone = Set(selected), goneTexts = Set(selectedTexts), goneShapes = Set(selectedShapes), goneTapes = Set(selectedTapes)
        let strokes = canvas.drawing.strokes
        selected = []
        selectedTexts = []
        selectedShapes = []
        selectedTapes = []
        if !gone.isEmpty { setDrawing(PKDrawing(strokes: strokes.indices.filter { !gone.contains($0) }.map { strokes[$0] })) }
        if !goneTexts.isEmpty { setTexts(texts.indices.filter { !goneTexts.contains($0) }.map { texts[$0] }) }
        if !goneShapes.isEmpty { setShapes(shapes.indices.filter { !goneShapes.contains($0) }.map { shapes[$0] }) }
        if !goneTapes.isEmpty { setTapes(tapes.indices.filter { !goneTapes.contains($0) }.map { tapes[$0] }) }
        updateSelection()
    }

    /// GoodNotes' Front and Back: text boxes over the ink or under it (and first or last of their
    /// layer); strokes drawn last or first.
    private func arrange(front: Bool) {
        guard let canvas, hasSelection else { return }
        if !selected.isEmpty {
            let strokes = canvas.drawing.strokes, chosen = Set(selected)
            let kept = strokes.indices.filter { !chosen.contains($0) }.map { strokes[$0] }, moved = selected.map { strokes[$0] }
            setDrawing(PKDrawing(strokes: front ? kept + moved : moved + kept))
            selected = front ? Array(kept.count..<strokes.count) : Array(0..<moved.count)
        }
        if !selectedTexts.isEmpty {
            let chosen = Set(selectedTexts)
            let kept = texts.indices.filter { !chosen.contains($0) }.map { texts[$0] }
            let moved = selectedTexts.map { i -> DrawingData.Text in var t = texts[i]; t.front = front; return t }
            selectedTexts = front ? Array(kept.count..<texts.count) : Array(0..<moved.count)
            setTexts(front ? kept + moved : moved + kept)
        }
        // Shapes stay under everything and tape over it: Front and Back order them among their own.
        if !selectedShapes.isEmpty {
            let (all, chosen) = DrawingShapes.arranged(shapes, selectedShapes, front: front)
            selectedShapes = chosen
            setShapes(all)
        }
        if !selectedTapes.isEmpty {
            let (all, chosen) = DrawingShapes.arranged(tapes, selectedTapes, front: front)
            selectedTapes = chosen
            setTapes(all)
        }
    }

    /// A style change to the chosen text boxes (or the one being typed in), as one step to undo.
    private func restyle(_ change: DrawingController.TextChange) {
        let targets = editing.map { [$0] } ?? selectedTexts
        guard !targets.isEmpty else { return }
        var all = texts
        for i in targets where all.indices.contains(i) { change.apply(to: &all[i]) }
        if let i = editing {
            // While typing, the change shows at once and is kept with the words when the typing ends.
            texts = all
            layoutTexts()
            if all.indices.contains(i) { editor?.style(all[i], zoom: zoom) }
            controller.changes += 1
        } else {
            setTexts(all)
        }
        grow(for: targets.compactMap { all.indices.contains($0) ? all[$0] : nil })
    }

    /// The drawing changed some other way (undo, a stroke): the chosen strokes may have gone.
    func drawingChanged() {
        // The page changed after a move was let go (an Undo, a stroke): the picture is of what it was.
        if dragging == nil, settling != nil { endSettling() }
        if dragging == nil, hasSelection { updateSelection() }
        #if DEBUG
        // The marked strokes as PencilKit holds them (the log of debug builds, for UI tests), and
        // the whole drawing beside the dump (`.pkdrawing`), to read on the Mac.
        if let canvas, ProcessInfo.processInfo.environment["WOL_DRAWING_DUMP"] != nil {
            let marked = canvas.drawing.strokes.filter { PencilStyles.styles($0)?.dash != nil }.map { s -> String in
                let first = s.path.first.map { "\(Int($0.location.x)),\(Int($0.location.y))" } ?? "-"
                let last = s.path.last.map { "\(Int($0.location.x)),\(Int($0.location.y))" } ?? "-"
                let plain = PencilStyles.unmoved(s)
                let shows = plain.maskedPathRanges.map { r in
                    "\(Int(plain.path.interpolatedLocation(at: r.lowerBound).x))-\(Int(plain.path.interpolatedLocation(at: r.upperBound).x))"
                }.joined(separator: ",")
                return "\(s.path.count)pts \(first)→\(last) shows \(shows) t\(Int(s.path.creationDate.timeIntervalSinceReferenceDate * 1e6) % 1_000_000)"
            }
            if !marked.isEmpty { Self.trace("pk dashed: " + marked.joined(separator: "; ")) }
            if let path = ProcessInfo.processInfo.environment["WOL_DRAWING_DUMP"] {
                try? canvas.drawing.dataRepresentation().write(to: URL(fileURLWithPath: path + ".pkdrawing"))
            }
        }
        #endif
    }

    // MARK: Text boxes

    /// The text boxes (the format's texts), shown by `textViews`.
    private(set) var texts: [DrawingData.Text] = []
    /// The chosen texts, by index, alongside the chosen strokes.
    private(set) var selectedTexts: [Int] = []
    /// The one text box chosen with a tap, which gets GoodNotes' outline and side pills.
    private var singleText: Int? { selected.isEmpty && selectedTexts.count == 1 && !chosenByLasso ? selectedTexts[0] : nil }
    /// The selection came from a loop (GoodNotes' lasso selection: a dashed box and the lasso menu);
    /// with Resize on, its corners scale and Rotate turns.
    private var chosenByLasso = false
    private var transforming = false
    /// The box being typed in, and what it was before (nil for a new one, not yet a step to undo).
    private(set) var editing: Int?
    private var editingOriginal: DrawingData.Text?
    private var editingNew = false
    /// A new box from the Text tool grows to the right as it's typed in (GoodNotes).
    private var editingGrows = false

    private enum TextPress {
        /// A chosen box's pill, from the box as it was and where the drag began.
        case handle(TextBoxes.Handle, Int, DrawingData.Text, CGPoint)
        /// A box pressed on: chosen already, or not yet.
        case box(Int, DrawingData.Text, CGPoint, chosen: Bool)
        /// The Text tool on the page: a new box there (as wide as the drag, if it drags).
        case make(CGPoint)
        /// A touch that only ended the typing (it goes back to the box chosen).
        case consumed
    }
    private var textPress: TextPress?
    private var pressMoved = false
    /// A text box being dragged: the Object Menu and the pills wait until it's let go.
    private var draggingText = false

    /// Debug builds: a line in `<WOL_DRAWING_DUMP>.log`, to follow touches in UI tests.
    static func trace(_ line: String) {
        #if DEBUG
        guard let path = ProcessInfo.processInfo.environment["WOL_DRAWING_DUMP"] else { return }
        let url = URL(fileURLWithPath: path + ".log")
        let data = Data((line + "\n").utf8)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() } else { try? data.write(to: url) }
        #endif
    }

    /// The texts as they'd be saved now: any being typed in with its words so far, an empty one left out.
    var savedTexts: [DrawingData.Text] {
        texts.compactMap { t in
            var t = t
            t.text = t.text.replacingOccurrences(of: "\r", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            // A photo's box has no words and is kept (PagePhotos.swift).
            return t.text.isEmpty && !t.isPhoto ? nil : t
        }
    }

    var fingerRecognizer: UIGestureRecognizer? { fingerGesture }
    var pageTapRecognizer: UIGestureRecognizer { pageTap }

    /// A finger's tap (fingers not writing), as GoodNotes takes it: while typing, a tap elsewhere goes
    /// back to the box chosen; a tap on a box chooses it, and on the chosen one types in it, the caret
    /// where the tap was; with the Text tool, a tap on the page makes a box; elsewhere, it lets go.
    @objc private func pageTapped(_ tap: UITapGestureRecognizer) {
        guard let canvas else { return }
        let p = units(tap.location(in: canvas))
        Self.trace("pageTapped editing=\(String(describing: editing)) hit=\(String(describing: hitText(p)))")
        // Off the page, on the grey either side: let go of everything, typing included (GoodNotes).
        if p.x < 0 || p.x > page.width {
            commitEditing()
            deselect()
            return refresh()
        }
        // A finger's tap on a FASTER stage's dropdown opens its behaviours, or closes them (FasterStages.swift):
        // the button lets touches through to here, so Apple Pencil writes where it stands.
        if controller.journalPage, !FasterScale.stages.isEmpty,
           let stage = FasterScale.hit(FasterScale.placed(savedTexts, stages: FasterScale.stages), at: p, perUnit: zoom) {
            controller.fasterOpen = controller.fasterOpen == stage ? nil : stage
            return
        }
        if let i = editing {
            if texts.indices.contains(i), DrawingTexts.contains(texts[i], p) { return }
            commitEditing(choose: true)
        } else if revealTape(at: p) {
            // A finger's tap on tape lifts it, or lays it down again (GoodNotes): tape lies over
            // everything, so it's the tape's even over a text box it hides.
        } else if let card = VerseCards.tap(texts, at: p) {
            // A verse card's fold folds it; its reference opens the passage (VerseCards.swift).
            if case .open(let passage) = card.tap { controller.openPassage?(passage) } else { perform(.foldCard(card.index)) }
        } else if let i = hitText(p) {
            if i == singleText { startEditing(i, at: p) } else { choose(i); tookUp() }
        } else if tools.mode == .text {
            makeText(at: p, width: nil)
        } else if hasSelection, !(selectionBox?.insetBy(dx: -12 / zoom, dy: -12 / zoom).contains(p) ?? false) {
            deselect()
        } else if !hasSelection {
            // A tap that meant nothing else on the page: on the study board's Book notes it is where the next card
            // goes (lane board-add-verses); nil anywhere else.
            controller.boardTapped?(p)
        }
        refresh()
    }

    func hasText(at p: CGPoint) -> Bool { hitText(p) != nil }

    /// Whether the page's own things lie at a page point for a finger: a text box (a photo and a verse card are text
    /// boxes), tape, or a lasso selection's box. They are drawn over a study board's cards, so a finger there is theirs
    /// (the canvas scrolls, as before), never the card's underneath (lane board-finger-cards).
    func ownsFinger(at p: CGPoint) -> Bool {
        if hitText(p) != nil { return true }
        if DrawingTape.hit(tapes, at: .init(p.x, p.y), slop: 6 / zoom) != nil { return true }
        if let box = selectionBox, box.insetBy(dx: -12 / zoom, dy: -12 / zoom).contains(p) { return true }
        return false
    }

    /// The text box under a page point: front ones first, the last drawn of each layer first.
    private func hitText(_ p: CGPoint) -> Int? {
        let order = Array(texts.indices.filter { texts[$0].front }.reversed()) + Array(texts.indices.filter { !texts[$0].front }.reversed())
        return order.first { DrawingTexts.contains(texts[$0], p, slop: 6 / zoom) }
    }

    /// A chosen photo's picture size, for its side handles (nil while it's coming from iCloud).
    private func photoPixels(_ t: DrawingData.Text) -> CGSize? {
        guard let uid = t.photo, let image = PagePhotos.image(uid) else { return nil }
        return CGSize(width: image.width, height: image.height)
    }

    /// Whether a chosen photo shows its side handles at this zoom (TextBoxes.photoSides).
    private func showsSides(_ t: DrawingData.Text) -> Bool {
        t.isPhoto && TextBoxes.photoSides(t, pixels: photoPixels(t), scale: zoom)
    }

    /// The chosen box's handle under a page point, as its overlay shows them.
    private func boxHandle(at p: CGPoint, of t: DrawingData.Text) -> TextBoxes.Handle? {
        TextBoxes.handle(at: p, of: t, reach: 24 / zoom, lift: handleLift, sides: showsSides(t))
    }

    /// Whether a finger's drag is for what's chosen (a box's pills, the box itself, a lasso
    /// selection), rather than scrolling the page. A box that isn't chosen scrolls under a finger.
    private func fingerTakes(_ p: CGPoint) -> Bool {
        let handle = singleText.flatMap { i in texts.indices.contains(i) ? boxHandle(at: p, of: texts[i]) : nil }
        // On tape, a finger's tap is the tape's (pageTapped lifts it), all but a chosen box's side
        // pills and a lasso selection's box, which a finger drags.
        let inLassoBox = singleText == nil && (selectionBox?.insetBy(dx: -12 / zoom, dy: -12 / zoom).contains(p) ?? false)
        if handle == nil || handle == .inside, !inLassoBox, DrawingTape.hit(tapes, at: .init(p.x, p.y), slop: 6 / zoom) != nil { return false }
        if handle != nil { return true }
        if singleText == nil, let box = selectionBox,
           let handle = DrawingSelection.handle(at: .init(p.x, p.y), box: box, reach: 24 / zoom, lift: handleLift) {
            return transforming || handle == .inside
        }
        return false
    }

    /// A touch starting (the Pencil, or a finger on what's chosen): a chosen box's pills or the box
    /// itself, the Text tool's page, or the end of typing. A box that isn't chosen is the lasso's: a
    /// drag there draws a loop and a tap chooses it (finishLasso), as in GoodNotes.
    private func textTouchBegan(at p: CGPoint, finger: Bool) -> Bool {
        Self.trace("began finger=\(finger) single=\(String(describing: singleText)) hit=\(String(describing: hitText(p))) editing=\(String(describing: editing)) p=\(p)")
        pressMoved = false
        if let i = editing {
            if texts.indices.contains(i), DrawingTexts.contains(texts[i], p, slop: 4 / zoom) { return false }
            commitEditing(choose: true)
            textPress = .consumed
            return true
        }
        let handle = singleText.flatMap { i in texts.indices.contains(i) ? boxHandle(at: p, of: texts[i]) : nil }
        // Tape lies over everything: a touch on it is the tape's (a tap lifts it, finishLasso), even
        // over a chosen text box, all but the box's side pills.
        if tools.mode != .text, handle == nil || handle == .inside, DrawingTape.hit(tapes, at: .init(p.x, p.y), slop: 6 / zoom) != nil {
            return false
        }
        if let i = singleText, let h = handle {
            textPress = h == .inside ? .box(i, texts[i], p, chosen: true) : .handle(h, i, texts[i], p)
            return true
        }
        if tools.mode == .text, !finger {
            if let i = hitText(p) {
                textPress = .box(i, texts[i], p, chosen: false)
            } else {
                deselect()
                textPress = .make(p)
            }
            return true
        }
        return false
    }

    private func textTouchMoved(_ state: UIGestureRecognizer.State, at p: CGPoint) {
        guard let press = textPress else { return }
        switch state {
        case .began:
            break
        case .changed:
            switch press {
            case .handle(let h, let i, let t0, let start):
                pressMoved = true
                draggingText = true
                texts[i] = TextBoxes.dragged(t0, h, from: start, to: p, centred: false, page: reach, pixels: photoPixels(t0))
            case .box(let i, let t0, let start, _):
                if !pressMoved, hypot(p.x - start.x, p.y - start.y) * zoom < 8 { return }
                if !pressMoved, singleText != i { choose(i) }
                pressMoved = true
                draggingText = true
                texts[i] = TextBoxes.dragged(t0, .inside, from: start, to: p, centred: false, page: reach)
            case .make(let start):
                pressMoved = hypot(p.x - start.x, p.y - start.y) * zoom >= 8
                lassoLoop = pressMoved ? DrawingSelection.rectangle(from: .init(start.x, start.y), to: .init(p.x, max(p.y, start.y + 40)))
                    .map { CGPoint(x: $0.x, y: $0.y) } : []
            case .consumed:
                break
            }
        case .ended:
            textPress = nil
            draggingText = false
            switch press {
            case .handle(let h, let i, let t0, _):
                if pressMoved, texts.indices.contains(i), texts[i] != t0, t0.isPhoto { PhotoHandlesUse.count(h) }
                keepTextChange(i, from: t0)
            case .box(let i, let t0, _, let chosen):
                if pressMoved {
                    keepTextChange(i, from: t0)
                    tookUp()
                } else if chosen || tools.mode == .text {
                    // GoodNotes: tap a chosen box again to type in it, the caret where the tap was;
                    // with the Text tool, any box.
                    startEditing(i, at: p)
                } else {
                    choose(i)
                    tookUp()
                }
            case .make(let start):
                lassoLoop = []
                let width: Double? = pressMoved ? Double(max(120, abs(p.x - start.x))) : nil
                makeText(at: CGPoint(x: pressMoved ? min(start.x, p.x) : start.x, y: pressMoved ? min(start.y, p.y) : start.y), width: width)
            case .consumed:
                break
            }
        default:
            textPress = nil
            draggingText = false
            lassoLoop = []
            switch press {
            case .handle(_, let i, let t0, _), .box(let i, let t0, _, _): if texts.indices.contains(i) { texts[i] = t0 }
            case .make, .consumed: break
            }
        }
    }

    /// A drag on a box ends: what it became is one step to undo, and the box stays chosen.
    private func keepTextChange(_ i: Int, from t0: DrawingData.Text) {
        guard texts.indices.contains(i) else { return }
        let now = texts[i]
        texts[i] = t0
        if now != t0 {
            var all = texts
            all[i] = now
            setTexts(all)
            grow(for: [now])
        }
        choose(i)
    }

    /// Choosing a box with any tool takes up the lasso, as GoodNotes does.
    private func tookUp() {
        if tools.mode != .lasso, tools.mode != .text { controller.chooseTool?(.lasso) }
    }

    /// The Text tool's tap: an empty box with its top left there, in the tool's style, being typed
    /// in; it grows to the right as it's typed in (or is as wide as the drag that made it).
    private func makeText(at p: CGPoint, width: Double?) {
        guard texts.count < DrawingFormat.maxTexts else { return }
        var t = DrawingData.Text(x: 0, y: 0, width: 0, size: tools.text.size, color: tools.text.color, text: "")
        tools.text.apply(to: &t)
        let left = min(max(0, p.x), max(0, page.width - 2 * t.padding - 120))
        t.x = DrawingFormat.round1(left + t.padding)
        t.y = DrawingFormat.round1(max(0, p.y) + t.padding)
        t.width = DrawingFormat.round1(min(max(width ?? DrawingFormat.leastTextWidth, DrawingFormat.leastTextWidth), page.width - t.x - t.padding))
        deselect()
        texts.append(t)
        editingNew = true
        editingGrows = width == nil
        editingOriginal = nil
        beginTyping(texts.count - 1, caret: nil)
        if !tools.pinText { controller.chooseTool?(.lasso) }
    }

    /// Typing in a box that's on the page (a second tap, the Text tool's tap, Edit Text), the caret
    /// at `at` (a page point) or at the end.
    func startEditing(_ i: Int, at: CGPoint? = nil) {
        // A verse card shows the Bible's words, not its own: More › cards back into text to type in it.
        // Nor a photo, which has no words (PagePhotos.swift).
        guard texts.indices.contains(i), !VerseCards.isCard(texts[i]), !texts[i].isPhoto else { return }
        commitEditing()
        editingNew = false
        editingGrows = false
        editingOriginal = texts[i]
        beginTyping(i, caret: at)
    }

    private func beginTyping(_ i: Int, caret: CGPoint?) {
        Self.trace("beginTyping \(i)")
        guard let host else { return }
        editing = i
        controller.typing = true
        selected = []
        selectedTexts = [i]
        chosenByLasso = false
        transforming = false
        let editor = TypingBox()
        editor.changed = { [weak self] words in
            guard let self, let i = self.editing, self.texts.indices.contains(i) else { return }
            self.texts[i].text = words
            if self.editingGrows { self.texts[i] = TextBoxes.grown(self.texts[i], pageWidth: self.page.width) }
            self.layoutTexts()
            self.refresh()
        }
        editor.ended = { [weak self] in self?.commitEditing(choose: true) }
        editor.key = { [weak self] change in self?.restyle(change) }
        host.addSubview(editor)
        self.editor = editor
        editor.text = texts[i].text
        editor.style(texts[i], zoom: zoom)
        layoutEditor()
        keepInView(texts[i])
        (canvas as? DrawingCanvas.QuietCanvas)?.dropSelectionInteraction()
        editor.becomeFirstResponder()
        let caretAt = caret.map(onScreen)
        // A tap that started the typing is still being handled, and its end can take the focus
        // back; take it again once the tap is over, and put the caret where the tap was.
        DispatchQueue.main.async { [weak editor, weak host] in
            guard let editor, editor.superview != nil else { return }
            if !editor.isFirstResponder { editor.becomeFirstResponder() }
            if let caretAt, let host, let spot = editor.closestPosition(to: editor.convert(caretAt, from: host)) {
                editor.selectedTextRange = editor.textRange(from: spot, to: spot)
            }
        }
        controller.changes += 1
        refresh()
    }

    /// The typing ends (a tap elsewhere, another tool, the keyboard put away, Insert): the words are
    /// kept as one step to undo, and the box stays chosen when `choose` (GoodNotes' tap outside); a
    /// box left empty goes.
    func commitEditing(choose keep: Bool = false) {
        guard let i = editing else { return }
        Self.trace("commit \(i)")
        editing = nil
        controller.typing = false
        let editor = self.editor
        self.editor = nil
        editor?.ended = nil
        editor?.removeFromSuperview()
        guard texts.indices.contains(i) else { return }
        var now = texts[i]
        now.text = now.text.replacingOccurrences(of: "\r", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let original = editingOriginal
        let fresh = editingNew
        editingOriginal = nil
        editingNew = false
        editingGrows = false
        // Put the page back as it was before the typing, then change it as one step.
        if fresh { texts.remove(at: i) } else if let original { texts[i] = original }
        var all = texts
        var chosen: Int?
        if now.text.isEmpty {
            if !fresh { all.remove(at: i) }
        } else if fresh {
            all.insert(now, at: min(i, all.count))
            chosen = min(i, all.count - 1)
        } else {
            all[i] = now
            chosen = i
        }
        selected = []
        selectedTexts = []
        if all != texts { setTexts(all) } else { layoutTexts() }
        if !now.text.isEmpty { grow(for: [now]) }
        if keep, let chosen { self.choose(chosen) } else { updateSelection() }
    }

    /// The typing box over its text, at the page's zoom and turned with it.
    private func layoutEditor() {
        guard let editor, let i = editing, texts.indices.contains(i) else { return }
        let t = texts[i], f = DrawingTexts.frame(t)
        editor.bounds = CGRect(x: 0, y: 0, width: f.width * zoom, height: max(f.height, DrawingTexts.lineHeight(t)) * zoom)
        editor.center = onScreen(DrawingTexts.center(t))
        editor.transform = CGAffineTransform(rotationAngle: t.angle * .pi / 180)
        editor.style(t, zoom: zoom)
    }

    /// Scrolls the page so a box being typed in sits in the top part of the view, above the keyboard.
    private func keepInView(_ t: DrawingData.Text) {
        guard let canvas else { return }
        let top = DrawingTexts.bounds(t).minY * zoom - canvas.contentOffset.y
        let room = canvas.bounds.height * 0.35
        guard top > room || top < 0 else { return }
        let y = min(max(-canvas.contentInset.top, canvas.contentOffset.y + top - canvas.bounds.height * 0.15),
                    max(0, canvas.contentSize.height - canvas.bounds.height))
        canvas.setContentOffset(CGPoint(x: canvas.contentOffset.x, y: y), animated: true)
    }

    /// The drawing being edited's texts, as it opens (not a step to undo).
    func loadTexts(_ loaded: [DrawingData.Text]) {
        texts = loaded
        layoutTexts()
    }

    /// Replaces the texts as a step to undo (on the canvas's undo manager, so it takes its turn with
    /// PencilKit's strokes; made in the same event as a change to the strokes, it is the same step).
    func setTexts(_ new: [DrawingData.Text], leafSnapshot: LeafCanvasSnapshot? = nil) {
        cancelDrag()  // nothing when put-down itself sets them: the drag has ended by then
        guard new != texts else { return }
        let old = texts
        let before = DrawingData(height: tools.height, paper: tools.paper, strokes: [], texts: old)
        let after = DrawingData(height: tools.height, paper: tools.paper, strokes: [], texts: new)
        let oldSnapshot = controller.leafSnapshot(before, kinds: ["text"])
        if let leafSnapshot { controller.leafHistory.restore(leafSnapshot) }
        else {
            controller.leafObjectsEdited(from: before, to: after, snapshot: oldSnapshot)
            _ = controller.leafSnapshot(after, kinds: ["text"])
        }
        texts = new
        canvas?.undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.commitEditing()
                target.setTexts(old, leafSnapshot: oldSnapshot)
            }
        }
        if dragging == nil, hasSelection { updateSelection() } else { layoutTexts() }
        controller.changes += 1
    }

    /// Puts pasted words on the page and chooses them, so a drag moves them into place: in the Text
    /// tool's style unless given one, and in view unless `atEnd` (under everything on the page, as
    /// Add to note puts a verse; DrawingController.addVerse then scrolls to it).
    func pasteText(_ raw: String, at point: CGPoint?, style: TextStyle? = nil, atEnd: Bool = false) {
        guard let canvas else { return }
        cancelDrag()
        commitEditing()
        let words = DrawingTexts.cleaned(raw)
        guard !words.isEmpty, texts.count < DrawingFormat.maxTexts else { return }
        let visible = atEnd ? CGRect(x: 0, y: 0, width: page.width, height: CGFloat(DrawingFormat.maxHeight))
            : CGRect(x: canvas.contentOffset.x / zoom, y: canvas.contentOffset.y / zoom,
                     width: canvas.bounds.width / zoom, height: canvas.bounds.height / zoom)
        let text = DrawingTexts.placed(words, at: point, visible: visible, pageWidth: page.width, lowest: lowest(),
                                       style: style ?? tools.pasteStyle)
        let index = texts.count
        setTexts(texts + [text])
        grow(for: [text])
        // Chosen, as GoodNotes leaves a pasted box: drag it, or its pills, straight away.
        choose(index)
        controller.pasted?(words)
    }

    /// A passage's verses under everything on the page (Add to note), all chosen so a drag moves them together.
    /// On a journal day's page they land under Scripture while that spot is empty (lane journal,
    /// `DrawingTexts.addedPassage`); a sermon's and a note's page are placed as before.
    func addPassage(_ passage: PagePassage, style: TextStyle) {
        guard canvas != nil else { return }
        cancelDrag()
        commitEditing()
        let boxes = DrawingTexts.addedPassage(passage, to: pageForPlacing(), journal: controller.journalPage, style: style, lowest: lowest())
        guard !boxes.isEmpty else { return }
        let first = texts.count
        setTexts(texts + boxes)
        grow(for: boxes)
        choose(Array(first..<texts.count))
        controller.pasted?(boxes.map(\.text).joined(separator: "\n\n"))
    }

    /// A FASTER stage's behaviour, tapped in its list, under its stage (lane journal, `FasterScale.added`):
    /// one step to undo, and not chosen, so the list stays open for the next one. Its place keeps clear of
    /// the ink about the stage, by the strokes' outlines: none is converted.
    @discardableResult
    func addBehaviour(_ words: String, stage: Int) -> Bool {
        guard let canvas, controller.journalPage else { return false }
        cancelDrag()
        commitEditing()
        guard texts.count < DrawingFormat.maxTexts,
              let under = FasterScale.placed(savedTexts, stages: FasterScale.stages).first(where: { $0.id == stage }) else { return false }
        let about = CGFloat(under.bottom - 40)...CGFloat(under.bottom + JournalDays.stageRoom)
        let ink = canvas.drawing.strokes.map(\.renderBounds).filter { $0.maxY >= about.lowerBound && $0.minY <= about.upperBound }
            + shapes.map { DrawingShapes.bounds($0) } + tapes.map { DrawingTape.bounds($0) }
        guard let box = FasterScale.added(words, under: under, texts: texts, ink: ink, pageWidth: Double(page.width)) else { return false }
        setTexts(texts + [box])
        grow(for: [box])
        return true
    }

    /// Photos where the view shows, fanned out, all chosen so a drag moves them (PagePhotos.swift).
    func addPhotos(_ photos: [PagePhotos.Placed]) {
        guard let canvas else { return }
        cancelDrag()
        commitEditing()
        let room = DrawingFormat.maxTexts - texts.count
        guard room > 0, !photos.isEmpty else { return }
        let visible = CGRect(x: canvas.contentOffset.x / zoom, y: canvas.contentOffset.y / zoom,
                             width: canvas.bounds.width / zoom, height: canvas.bounds.height / zoom)
        let boxes = photos.prefix(room).enumerated().map { i, p in
            PagePhotos.box(for: p.uid, pixelWidth: p.pixelWidth, pixelHeight: p.pixelHeight, visible: visible, pageWidth: Double(page.width), offset: i)
        }
        let first = texts.count
        setTexts(texts + boxes)
        grow(for: boxes)
        choose(Array(first..<texts.count))
        controller.photosAdded?(boxes.count)
    }

    /// The page as it is now, for placing a passage on it: its size and its text boxes, and, on a
    /// journal day's page only, the ink about its Scripture spot (the strokes whose outline reaches the
    /// first heading's band, which are few: no other page converts any ink here, and none converts the
    /// whole page's).
    private func pageForPlacing() -> DrawingData {
        var near: [DrawingData.Stroke] = []
        if controller.journalPage, let canvas {
            let band = CGFloat(JournalDays.bandTop(0))...CGFloat(JournalDays.bandTop(1))
            let about = canvas.drawing.strokes.filter { $0.renderBounds.maxY >= band.lowerBound && $0.renderBounds.minY <= band.upperBound }
            if !about.isEmpty {
                near = PencilConversion.strokes(PKDrawing(strokes: about), width: DrawingFormat.width, height: DrawingFormat.maxHeight,
                                                pageWidth: DrawingFormat.maxWidth, clampingToPage: false)
            }
        }
        return DrawingData(width: tools.width, height: tools.height, paper: tools.paper, strokes: near, texts: texts)
    }

    /// How far down anything on the page reaches, or nil on a blank page.
    private func lowest() -> Double? {
        guard let canvas else { return nil }
        return (canvas.drawing.strokes.map(\.renderBounds.maxY) + texts.map { DrawingTexts.bounds($0).maxY }
                + shapes.map { DrawingShapes.bounds($0).maxY } + tapes.map { DrawingTape.bounds($0).maxY }).max().map(Double.init)
    }

    /// Room added above or to the left: the texts move with the strokes.
    func shiftTexts(dx: Double, dy: Double) {
        cancelDrag()
        guard !texts.isEmpty else { return }
        commitEditing()
        setTexts(DrawingFormat.shifted(texts, dx: dx, dy: dy))
    }

    /// Texts that reach past the page's foot make it taller, as writing there does.
    private func grow(for placed: [DrawingData.Text]) {
        let lowest = placed.map { Double(DrawingTexts.bounds($0).maxY) }.max() ?? 0
        let room = DrawingFormat.room(below: lowest, height: Int(page.height))
        if room > Int(page.height) { controller.grow?(room) }
    }

    /// Places each text's view where it shows at this zoom (moved with a lasso drag), under the ink
    /// or over it.
    private func layoutTexts() {
        while textViews.count < texts.count { textViews.append(TextBoxView()) }
        while textViews.count > texts.count { textViews.removeLast().removeFromSuperview() }
        let moving = dragging == nil ? [] : Set(lifted.texts)
        for (i, view) in textViews.enumerated() {
            let t = texts[i]
            let layer = t.front ? frontLayer : textLayer
            if view.superview !== layer { layer.addSubview(view) }
            let b = DrawingTexts.bounds(t)
            // Shown where it is (its frame is set with no transform on it), then, while a lasso move
            // carries it, moved there by a transform: drawn once, not again at every step of the drag
            // (lane S2: the drag was slow with a passage's verse boxes in it).
            if view.transform != .identity { view.transform = .identity }
            view.show(t, origin: onScreen(b.origin), zoom: zoom, words: editing != i)
            if moving.contains(i), live != .identity { view.transform = screenTransform(live, center: view.center) }
        }
    }

    /// A change on the page (its units) as a transform of a view on the page's layers about its
    /// centre `c` (the host's points): the view's point q goes where the page point under it goes.
    private func screenTransform(_ t: CGAffineTransform, center c: CGPoint) -> CGAffineTransform {
        guard let canvas else { return .identity }
        // The page's point p is on screen at zoom × p + k.
        let d = CGPoint(x: canvas.frame.minX - canvas.contentOffset.x - c.x, y: canvas.frame.minY - canvas.contentOffset.y - c.y)
        let turned = CGPoint(x: t.a * d.x + t.c * d.y, y: t.b * d.x + t.d * d.y)
        return CGAffineTransform(a: t.a, b: t.b, c: t.c, d: t.d, tx: zoom * t.tx + d.x - turned.x, ty: zoom * t.ty + d.y - turned.y)
    }

    /// The Object Menu's place and contents (DrawingSheet draws it above the chosen things).
    private func publishMenu() {
        var menu: DrawingController.ObjectMenu?
        if lassoLoop.isEmpty, dragging == nil, !draggingText, textPress == nil {
            if let i = editing, texts.indices.contains(i) {
                let b = DrawingTexts.bounds(texts[i])
                menu = .init(rect: CGRect(origin: onScreen(b.origin), size: CGSize(width: b.width * zoom, height: b.height * zoom)),
                             strokes: 0, texts: 1, style: TextStyle(texts[i]), locked: texts[i].locked, front: texts[i].front, editing: true)
            } else if hasSelection, var box = selectionBox {
                let chosen = selectedTexts.filter { texts.indices.contains($0) }
                if let i = singleText, texts.indices.contains(i), texts[i].isPhoto, !texts[i].locked,
                   let r = TextBoxes.handles(texts[i], lift: handleLift, sides: false).first(where: { $0.0 == .rotate })?.1 {
                    // The bar keeps clear of a chosen photo's Rotate handle (lane photo-handles).
                    box = box.union(CGRect(x: r.x - 14 / zoom, y: r.y - 14 / zoom, width: 28 / zoom, height: 28 / zoom))
                }
                let shape = selectedShapes.first { shapes.indices.contains($0) }.map { shapes[$0] }
                menu = .init(rect: CGRect(origin: onScreen(box.origin), size: CGSize(width: box.width * zoom, height: box.height * zoom)),
                             strokes: selected.count, texts: chosen.count, style: chosen.first { !texts[$0].isPhoto }.map { TextStyle(texts[$0]) },
                             locked: !chosen.isEmpty && chosen.allSatisfy { texts[$0].locked },
                             front: !chosen.isEmpty && chosen.allSatisfy { texts[$0].front },
                             lasso: singleText == nil, transforming: transforming,
                             shapes: selectedShapes.count, tapes: selectedTapes.count, shapeFill: shape?.fill, shapeWidth: shape?.size,
                             photos: chosen.filter { texts[$0].isPhoto }.count,
                             photoReady: PhotoCrop.target(texts, chosen: chosen, others: selected.count + selectedShapes.count + selectedTapes.count) != nil)
            }
        }
        if controller.menu != menu { controller.menu = menu }
    }

    // MARK: Eraser that leaves some strokes alone

    private var eraserAt: CGPoint?
    private var beforeErase: PKDrawing?

    private func erase(at p: CGPoint, state: UIGestureRecognizer.State) {
        guard let canvas else { return }
        eraseObjects(at: p, state: state)
        switch state {
        case .began:
            beforeErase = canvas.drawing
            eraserAt = p
            eraseOnce(at: p)
        case .changed:
            // Fill in a quick sweep, so nothing between two samples is missed.
            if let last = eraserAt {
                let gap = hypot(p.x - last.x, p.y - last.y), step = max(1, tools.size / 4)
                let n = Int(gap / step)
                if n > 0 { for k in 1...n { eraseOnce(at: CGPoint(x: last.x + (p.x - last.x) * CGFloat(k) / CGFloat(n + 1),
                                                                  y: last.y + (p.y - last.y) * CGFloat(k) / CGFloat(n + 1))) } }
            }
            eraseOnce(at: p)
            eraserAt = p
        default:
            eraserAt = nil
            if let before = beforeErase, before != canvas.drawing {
                let after = canvas.drawing
                canvas.drawing = before
                setDrawing(after)
            }
            beforeErase = nil
            if state == .ended { controller.erased?() }  // Auto-deselect (SelectionTools.swift)
        }
        refresh()
    }

    private func eraseOnce(at p: CGPoint) {
        guard let canvas else { return }
        let radius = tools.size / 2
        var changed = false
        var out: [PKStroke] = []
        for stroke in canvas.drawing.strokes {
            let marker = stroke.ink.inkType == .marker
            let spared = tools.eraseFilter == .tape || (tools.eraseFilter == .pens && marker) || (tools.eraseFilter == .highlighter && !marker)
            guard !spared, stroke.renderBounds.insetBy(dx: -radius, dy: -radius).contains(p),
                  let pieces = Self.erasing(stroke, at: p, radius: radius, whole: tools.eraserStyle == .stroke) else {
                out.append(stroke)
                continue
            }
            changed = true
            out += pieces
        }
        if changed { canvas.drawing = PKDrawing(strokes: out) }
    }

    /// What is left of a stroke after erasing a circle (nil if the circle missed it): nothing for
    /// the stroke eraser; for the precise one, the pieces either side of each cut.
    static func erasing(_ stroke: PKStroke, at c: CGPoint, radius: CGFloat, whole: Bool) -> [PKStroke]? {
        // A dashed or dotted line is cut in the format, where its dashes keep their places (and what
        // PencilKit's own eraser took stays gone), then drawn again.
        if PencilStyles.styles(stroke)?.dash != nil {
            guard stroke.renderBounds.insetBy(dx: -radius, dy: -radius).contains(c) else { return nil }
            let lines = PencilConversion.strokes(PKDrawing(strokes: [stroke]), width: DrawingFormat.width, height: DrawingFormat.maxHeight,
                                                 pageWidth: DrawingFormat.maxWidth)
            let x = Double(c.x), y = Double(c.y), r = Double(radius)
            guard lines.contains(where: { DrawingFormat.touches($0, x: x, y: y, radius: r) }) else { return nil }
            if whole { return [] }
            let left = lines.flatMap { DrawingFormat.erasing($0, x: x, y: y, radius: r) }
            guard left != lines else { return nil }
            return PencilConversion.pencilKit(DrawingData(width: DrawingFormat.maxWidth, height: DrawingFormat.maxHeight, paper: "plain", strokes: left),
                                              width: DrawingFormat.width).strokes
        }
        var runs: [[PKStrokePoint]] = []
        var touched = false
        // What shows of it (PencilStyles.visibleRuns), cut where the circle touches.
        for visible in PencilStyles.visibleRuns(stroke, step: max(1, radius / 3)) {
            var run: [PKStrokePoint] = []
            for point in visible {
                let at = point.location.applying(stroke.transform)
                if hypot(at.x - c.x, at.y - c.y) <= radius + point.size.width / 2 {
                    touched = true
                    if run.count >= 2 { runs.append(run) }
                    run = []
                } else {
                    run.append(point)
                }
            }
            if run.count >= 2 { runs.append(run) }
        }
        guard touched else { return nil }
        if whole { return [] }
        // Each piece keeps the brush's mark, and a moment of its own.
        return runs.enumerated().map { i, run in
            PencilStyles.styled(PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: run, creationDate: stroke.path.creationDate.addingTimeInterval(Double(i + 1) * 0.000001)),
                                         transform: stroke.transform, mask: nil), like: stroke)
        }
    }

    // MARK: Draw and hold

    /// The Pencil held still at the end of a stroke: if it looks like a shape, PencilKit's stroke
    /// in progress is dropped and the shape goes in its place.
    private func snap(_ points: [[Double]]) {
        guard let canvas, let shape = ShapeRecognizer.snapped(DrawingData.Stroke(tool: tools.strokeTool, color: tools.color,
                                                                                  size: tools.size, points: points, dash: tools.dash)) else { return }
        // The pen's own ink (OwnInk) drops the stroke it was drawing; the shape goes in its place.
        ownInk.drop()
        let before = canvas.drawing
        // Turning PencilKit's gesture off and on cancels its stroke in progress (it stays off while
        // the app's own ink is drawing).
        let drawing = canvas.drawingGestureRecognizer.isEnabled
        canvas.drawingGestureRecognizer.isEnabled = false
        canvas.drawingGestureRecognizer.isEnabled = drawing
        // Everything but what this touch wrote (should PencilKit have kept any of its stroke).
        let strokes = canvas.drawing.strokes.filter { $0.path.creationDate < tracker.startedAt }
        var drawn = PencilConversion.pencilKit(DrawingData(width: tools.width, height: tools.height, paper: tools.paper, strokes: [shape]),
                                               width: DrawingFormat.width).strokes
        if tools.mode == .ball { drawn = drawn.map { var s = $0; s.ink = PKInk(.monoline, color: s.ink.color); return s } }
        canvas.drawing = before
        setDrawing(PKDrawing(strokes: strokes + drawn))
        tracker.done = true
        if let last = points.last {
            UICanvasFeedbackGenerator(view: canvas).pathCompleted(at: CGPoint(x: last[0] * zoom, y: last[1] * zoom))
        }
    }

    // MARK: Zoom Window

    private(set) var panel: ZoomPanel?
    /// The page's Apple Pencil handling (DrawingCanvas.Coordinator), given to the strip too.
    weak var pencilDelegate: UIPencilInteractionDelegate?
    var pencilSeen: (() -> Void)?
    /// The box on the page that the strip writes into, in units.
    private(set) var zoomBox = CGRect(x: 40, y: 40, width: 300, height: 80)
    private var syncing = false
    private var lastSyncedMainChanges = -1
    private var boxAtStart = CGRect.zero

    private func openZoomWindow() {
        guard let host, let canvas else { return }
        let panel = ZoomPanel()
        panel.canvas.delegate = self
        panel.canvas.drawingPolicy = canvas.drawingPolicy
        panel.canvas.drawing = canvas.drawing
        lastSyncedMainChanges = controller.changes
        panel.canvas.overrideUserInterfaceStyle = canvas.overrideUserInterfaceStyle
        panel.canvas.drawingGestureRecognizer.isEnabled = !Self.isCustom(tools)
        // As on the page: Apple Pencil's double-tap and squeeze, and its first touch turning finger drawing off.
        if let pencil = pencilDelegate { panel.canvas.addInteraction(UIPencilInteraction(delegate: pencil)) }
        if let pencilSeen { panel.canvas.addGestureRecognizer(DrawingCanvas.PencilWatcher(seen: pencilSeen)) }
        panel.action = { [weak self] in self?.zoomAction($0) }
        panel.advances = advances
        host.addSubview(panel)
        self.panel = panel
        // Start at the top left of what's showing, on a line.
        let gap = CGFloat(DrawingFormat.lineGap)
        let top = (canvas.contentOffset.y / zoom / gap).rounded(.down) * gap + gap
        zoomBox = CGRect(x: 40, y: top, width: min(320, page.width * 0.4), height: 80)
        layoutPanel()
        refresh()
    }

    private func closeZoomWindow() {
        panel?.removeFromSuperview()
        panel = nil
        lastSyncedMainChanges = -1
    }

    /// Sizes the strip along the bottom and points it at the box (whose shape follows the strip's).
    /// The strip is shallower when narrow (beside the chapter), so the box stays two or three lines high.
    private func layoutPanel() {
        guard let panel, let host else { return }
        // On a study board the canvas is the zone's, which can run past the board's view: the strip goes along the
        // foot of the part that shows (DrawingController.boardCanvasClip), never under the board's edge.
        let shown = controller.boardCanvasClip.map { $0.intersection(host.bounds) }.flatMap { $0.isNull || $0.height < 1 ? nil : $0 } ?? host.bounds
        let height = min(300, shown.height * 0.4, max(170, shown.width * 0.38 + 40))
        panel.frame = CGRect(x: shown.minX, y: shown.maxY - height, width: shown.width, height: height)
        panel.layoutIfNeeded()
        let area = panel.writingArea
        guard area.width > 0, area.height > 0 else { return }
        zoomBox.size.height = zoomBox.width * area.height / area.width
        zoomBox.origin.x = min(max(0, zoomBox.minX), max(0, page.width - zoomBox.width))
        zoomBox.origin.y = min(max(0, zoomBox.minY), max(0, page.height - zoomBox.height))
        panel.show(box: zoomBox, page: page, paper: tools.paper, tool: canvas?.tool)
    }

    private func zoomAction(_ action: ZoomPanel.Action) {
        let gap = CGFloat(DrawingFormat.lineGap)
        switch action {
        case .back: zoomBox.origin.x = max(0, zoomBox.minX - zoomBox.width / 2)
        case .forward: zoomBox.origin.x = min(page.width - zoomBox.width, zoomBox.minX + zoomBox.width / 2)
        case .newLine:
            zoomBox = WritingStrip.nextLine(zoomBox, gap: gap)
            growForBox()
        case .advance:
            // Moving on by itself, on or off (idea 18), kept on this device.
            advances.toggle()
            if AppModel.keepsViewSettings { UserDefaults.standard.set(advances, forKey: WritingStrip.advanceKey) }
            panel?.advances = advances
        case .close:
            controller.zoomWindow = false
            return
        }
        keepBoxInView()
        refresh()
    }

    /// Writing past the strip's marked edge moves the box on, so the hand can stay put; at the
    /// line's end it goes to the next line (WritingStrip). Off when turned off in the strip.
    private var advances = WritingStrip.advances

    private func advance(after stroke: PKStroke) {
        guard advances, let next = WritingStrip.after(reach: stroke.renderBounds.maxX, box: zoomBox, page: page) else { return }
        zoomBox = next
        growForBox()
        keepBoxInView()
        refresh()
    }

    /// A box gone below the page's foot: the page grows to take it.
    private func growForBox() {
        if zoomBox.maxY > page.height - 20 { controller.grow?(DrawingFormat.room(below: zoomBox.maxY + 40, height: Int(page.height))) }
    }

    /// Scrolls the page so the box shows above the strip.
    private func keepBoxInView() {
        guard let canvas, let panel else { return }
        let visibleHeight = canvas.bounds.height - panel.frame.height
        let top = canvas.contentOffset.y / zoom, bottom = (canvas.contentOffset.y + visibleHeight) / zoom
        guard zoomBox.minY < top || zoomBox.maxY > bottom else { return }
        let y = max(0, min(zoomBox.midY * zoom - visibleHeight / 2, canvas.contentSize.height - visibleHeight))
        canvas.setContentOffset(CGPoint(x: canvas.contentOffset.x, y: y), animated: true)
    }

    /// A drag on the box (screen points from where it began): moves it, or from its corner grip,
    /// resizes it (the strip then magnifies more or less).
    private func boxMoved(_ drag: ZoomBoxView.Drag, _ state: UIGestureRecognizer.State) {
        if state == .began { boxAtStart = zoomBox }
        let (dx, dy) = (drag.translation.x / zoom, drag.translation.y / zoom)
        if drag.resize {
            zoomBox.size.width = min(page.width * 0.8, max(120, boxAtStart.width + dx))
        } else {
            zoomBox.origin = CGPoint(x: boxAtStart.minX + dx, y: boxAtStart.minY + dy)
        }
        refresh()
    }

    // MARK: The strip's canvas

    /// The main canvas changed: the strip shows the same drawing (only when the Zoom Window is visible).
    /// Keyed on `controller.changes` (incremented on every stroke add, move, recolor, erase, undo, redo)
    /// so edits that preserve stroke count/timestamps always propagate to the Zoom Window.
    /// Lane w1-ink: the strip is always given the whole page. The strip writes its whole drawing back onto the page
    /// (`canvasViewDrawingDidChange`), so it must never drift from it; handing it one appended stroke alone was taken
    /// out in review, untested and unmeasured (the bench had the strip closed). The span names its time in the
    /// timing log, so his iPad's `wol timing` shows whether it's worth a driven test and a narrower hand-over.
    func mainDrawingChanged() {
        guard let panel, !panel.isHidden, !syncing, let canvas else { return }
        let named = TimingWork.started()
        defer { TimingWork.add(.zoomWindow, since: named) }
        guard lastSyncedMainChanges != controller.changes || panel.canvas.drawing != canvas.drawing else { return }
        syncing = true
        panel.canvas.drawing = canvas.drawing
        lastSyncedMainChanges = controller.changes
        syncing = false
    }

    func canvasViewDrawingDidChange(_ strip: PKCanvasView) {
        guard !syncing, let canvas, canvas.drawing != strip.drawing else { return }
        var added = strip.drawing.strokes.count > canvas.drawing.strokes.count ? strip.drawing.strokes.last : nil
        syncing = true
        // The strip writes with PencilKit; a pen it can't draw (the brush, dashes, stabilization…)
        // takes its look once the stroke is done.
        if let stroke = added, let styled = ownInkStyled(stroke) {
            var strokes = strip.drawing.strokes
            strokes.removeLast()
            strip.drawing = PKDrawing(strokes: strokes + styled)
            added = styled.last
        }
        canvas.drawing = strip.drawing
        lastSyncedMainChanges = controller.changes
        syncing = false
        if let added { advance(after: added) }
    }

    /// The strip's eraser lifted: Auto-deselect, as on the page (SelectionTools.swift).
    func canvasViewDidEndUsingTool(_ strip: PKCanvasView) {
        if strip.tool is PKEraserTool { controller.erased?() }
    }

    // MARK: The app's own ink (OwnInk.swift)

    private func installOwnInk(in host: UIView, canvas: PKCanvasView) {
        canvas.addGestureRecognizer(ownInk.gesture)
        ownInk.preview.frame = host.bounds
        ownInk.preview.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.insertSubview(ownInk.preview, aboveSubview: canvas)
        ownInk.units = { [weak self] in self?.units($0) ?? $0 }
        ownInk.zoom = { [weak self] in self?.zoom ?? 1 }
        ownInk.preview.place = { [weak self, weak canvas] in
            guard let self, let canvas else { return .identity }
            return CGAffineTransform(a: self.zoom, b: 0, c: 0, d: self.zoom,
                                     tx: canvas.frame.minX - canvas.contentOffset.x, ty: canvas.frame.minY - canvas.contentOffset.y)
        }
        ownInk.began = { [weak self] in self?.commitEditing() }
        ownInk.commit = { [weak self] in self?.addOwnStroke($0) }
    }

    /// Fast incremental append for OwnInk strokes (avoids full-page stroke conversion on every lift).
    var appendOwnStrokes: (([PKStroke]) -> Void)?

    /// A stroke of the app's own ink onto the page, as PencilKit strokes: one step to undo.
    private func addOwnStroke(_ stroke: DrawingData.Stroke) {
        guard let canvas else { return }
        var drawn = PencilConversion.pencilKit(DrawingData(width: tools.width, height: tools.height, paper: tools.paper, strokes: [stroke]),
                                               width: DrawingFormat.width).strokes
        // The ball pen's even ink, as PencilKit would have drawn it.
        if tools.mode == .ball { drawn = drawn.map { var s = $0; s.ink = PKInk(.monoline, color: s.ink.color); return s } }
        Self.trace("ownInk tool=\(stroke.tool) dash=\(stroke.dash ?? "solid") points=\(stroke.points.count)")
        // The pen gestures read it as they read PencilKit's strokes (Scribble to Erase, Circle to Lasso).
        aroundOwnStroke {
            if let appendOwnStrokes { appendOwnStrokes(drawn) }
            else { setDrawing(PKDrawing(strokes: canvas.drawing.strokes + drawn)) }
        }
    }

    /// Runs a stroke of the app's own ink onto the page, telling the pen gestures (PadPenGestures)
    /// a stroke began and ended around it, as PencilKit's delegate calls do for its own.
    var aroundOwnStroke: (() -> Void) -> Void = { $0() }

    /// A stroke PencilKit drew in the strip, as the pen in hand writes it, or nil if it's PencilKit's own.
    private func ownInkStyled(_ stroke: PKStroke) -> [PKStroke]? {
        guard PenInk.needsOwnInk(tools) else { return nil }
        let pen = PenInk(tools: tools, pressure: true)
        let strokes = PencilConversion.strokes(PKDrawing(strokes: [stroke]), width: DrawingFormat.width, height: DrawingFormat.maxHeight,
                                               pageWidth: tools.width).map { pen.applied(to: $0) }.filter { !$0.points.isEmpty }
        var drawn = PencilConversion.pencilKit(DrawingData(width: tools.width, height: DrawingFormat.maxHeight, paper: tools.paper, strokes: strokes),
                                               width: DrawingFormat.width).strokes
        if tools.mode == .ball { drawn = drawn.map { var s = $0; s.ink = PKInk(.monoline, color: s.ink.color); return s } }
        return drawn
    }

    #if DEBUG
    // MARK: The lasso bench (debug builds: WOL_DRAWING_OPEN=lasso-bench)

    /// Where the bench writes: WOL_LASSO_BENCH (a run without the dump, whose writes at each change
    /// would be timed too), else beside WOL_DRAWING_DUMP.
    static var benchPath: String? {
        ProcessInfo.processInfo.environment["WOL_LASSO_BENCH"] ?? ProcessInfo.processInfo.environment["WOL_DRAWING_DUMP"]
    }

    /// When PencilKit last finished drawing the page (PencilCanvas's delegate).
    var renderedAt: CFTimeInterval = 0

    /// The last lift's parts, in seconds: making the picture that follows the drag (and how many
    /// pixels it has), and taking the lifted strokes off the page.
    var liftParts: (picture: Double, page: Double, pixels: Double) = (0, 0, 0)
    /// How often the canvas has said it finished drawing the page, and when a move's picture was last let go.
    var drawnCalls = 0
    var settledAt: CFTimeInterval = 0

    /// How long after `start` PencilKit last finished drawing the page, within `window` seconds.
    private func renderedAfter(_ start: CFTimeInterval, window: Double = 2) async -> Double {
        try? await Task.sleep(for: .seconds(window))
        return renderedAt > start ? renderedAt - start : 0
    }

    /// A page like the author's sermon page of 2026-10-23: a passage's verse boxes down the left, with
    /// writing on each (an underline, a loop round a word, a bracket under it, a few words beside
    /// it, partly on the box) and three lines of writing above them that a loop round the boxes leaves.
    func benchSeed(boxes count: Int = 10) {
        guard let canvas else { return }
        // A page as full as his (WOL_BENCH_BOXES verse boxes, WOL_BENCH_WORDS more words of five
        // strokes each down the page beside and below them): his sermon pages hold 900 to 1,700
        // strokes and up to 21 boxes (counted 2026-11-21), the plain seed 170 and 10.
        // WOL_BENCH_HEIGHT: how tall the seeded page is, in units (lane tall-pages: a page grown past
        // 6,000, to the tallest there is); the boxes and words fill that much. Without it, 6,000 as ever.
        let env = ProcessInfo.processInfo.environment
        let count = env["WOL_BENCH_BOXES"].flatMap(Int.init) ?? count
        let more = env["WOL_BENCH_WORDS"].flatMap(Int.init) ?? 0
        let tall = env["WOL_BENCH_HEIGHT"].flatMap(Int.init).map { min(DrawingFormat.maxHeight, max(700, $0)) }
        let seedHeight = tall ?? DrawingFormat.oldMaxHeight
        if let tall { controller.grow?(tall) }
        let words = "Filler words for the lasso bench, long enough to wrap the box onto three lines at its size"
        let passage = PagePassage(book: "1 Peter", chapter: 1, verses: (0..<count).map { .init(number: 17 + $0, words: words) }, bible: "ESV")
        let boxes = DrawingTexts.verseBoxes(passage, style: .verse(font: "Helvetica Neue"), top: 320, pageWidth: Double(page.width),
                                            bottom: Double(seedHeight))
        setTexts(texts + boxes)
        grow(for: boxes)
        var strokes: [DrawingData.Stroke] = []
        func line(_ points: [(Double, Double)], color: String = "blue") {
            strokes.append(DrawingData.Stroke(tool: "pen", color: color, size: 2.8, points: points.map { [$0.0, $0.1, 0.5] }))
        }
        /// Handwriting's stand-in: a word as five little loops, each its own stroke.
        func word(_ x: Double, _ y: Double, letters: Int = 5, color: String = "blue") {
            for k in 0..<letters {
                let cx = x + Double(k) * 14
                line((0...12).map { i in let a = Double(i) / 12 * 2 * .pi; return (cx + 6 * sin(a), y - 8 + 9 * cos(a)) }, color: color)
            }
        }
        for row in 0..<3 { for col in 0..<4 { word(120 + Double(col) * 110, 80 + Double(row) * 60, color: "ink") } }
        for b in boxes.map(DrawingTexts.bounds) {
            line([(b.minX + 30, b.minY + 46), (b.minX + 260, b.minY + 47), (b.minX + 420, b.minY + 45)])
            line((0...20).map { i in let a = Double(i) / 20 * 2 * .pi; return (b.minX + 120 + 60 * cos(a), b.minY + 26 + 16 * sin(a)) }, color: "red")
            line([(b.minX + 60, b.maxY + 6), (b.minX + 62, b.maxY + 14), (b.minX + 300, b.maxY + 15), (b.minX + 302, b.maxY + 7)], color: "red")
            word(b.maxX - 40, b.maxY - 6, letters: 8)
        }
        if more > 0, let first = boxes.map(DrawingTexts.bounds).first {
            // Beside the boxes' column and on down the page, eight words to a row.
            // Rows fill the page's height once (6,000, or WOL_BENCH_HEIGHT), then start again a little
            // across and down, so a page of thousands of strokes stays a page.
            let left = Double(min(first.maxX + 150, page.width - 640)), top = Double(first.minY) + 30
            let rows = max(1, Int((Double(seedHeight) - 200 - top) / 44))
            for k in 0..<more {
                let row = k / 8, layer = Double(row / rows)
                word(left + Double(k % 8) * 78 + layer * 5, top + Double(row % rows) * 44 + layer * 7)
            }
        }
        let pk = PencilConversion.pencilKit(DrawingData(width: tools.width, height: DrawingFormat.maxHeight, paper: tools.paper, strokes: strokes),
                                            width: DrawingFormat.width).strokes
        setDrawing(PKDrawing(strokes: canvas.drawing.strokes + pk))
    }

    /// A level stroke at `y` (40 units above the page's foot when none is given), handed over as
    /// PencilKit hands one when the Pencil lifts: the y it was drawn at, or -1 (lane tall-pages' UI
    /// test: writing at the foot of a page grown past 6,000 is kept where it was drawn). `size` and
    /// `tool`: a fine pen, or a wide marker whose outline reaches well below its points.
    func benchFootStroke(at y: Double? = nil, size: Double = 2.8, tool: String = "pen") -> Double {
        guard let canvas else { return -1 }
        let y = y ?? Double(page.height) - 40
        let one = DrawingData.Stroke(tool: tool, color: "ink", size: size, points: (0...16).map { [200 + Double($0) * 6, y, 0.5] })
        guard let stroke = PencilConversion.pencilKit(DrawingData(width: tools.width, height: DrawingFormat.maxHeight, paper: tools.paper, strokes: [one]),
                                                      width: DrawingFormat.width).strokes.first else { return -1 }
        canvas.drawing = PKDrawing(strokes: canvas.drawing.strokes + [stroke])
        return y
    }

    /// Times a lasso move on the page as `benchSeed` left it: a loop round the boxes and what's on
    /// them, the lift, `steps` moves (each laid out and drawn, as a frame would), the put-down, and
    /// how long the main thread stays busy after the lift and after the put-down. Written beside
    /// the dump as `<dump>.bench.json`, with where the ink and the boxes ended up.
    func benchLasso(column: Bool, steps: Int = 60, by move: CGPoint = CGPoint(x: -120, y: 62)) async {
        guard let canvas, let path = Self.benchPath else { return }
        var move = move
        if let dy = ProcessInfo.processInfo.environment["WOL_BENCH_DY"].flatMap(Double.init) { move.y = dy }
        let boxes = texts.filter(VerseBoxLook.isVerseBox).map(DrawingTexts.bounds)
        guard let first = boxes.first, let last = boxes.last else { return }
        // Round everything under the top writing, or (column) round the column of boxes and the words
        // written beside them, leaving the rest of the page's width (a loop takes a box it mostly holds).
        let loop: [CGPoint] = column
            ? [CGPoint(x: first.minX - 10, y: first.minY - 10), CGPoint(x: first.maxX + 80, y: first.minY - 10),
               CGPoint(x: last.maxX + 80, y: last.maxY + 24), CGPoint(x: last.minX - 10, y: last.maxY + 24)]
            : [CGPoint(x: 4, y: first.minY - 20), CGPoint(x: page.width - 4, y: first.minY - 20),
               CGPoint(x: page.width - 4, y: last.maxY + 40), CGPoint(x: 4, y: last.maxY + 40)]
        let inkBefore = selectedInkBounds(all: true)
        var t = CACurrentMediaTime()
        choose(inside: loop)
        let chooseTime = CACurrentMediaTime() - t
        guard let box = selectionBox else { return }
        let taken = (strokes: selected.count, texts: selectedTexts.count, all: canvas.drawing.strokes.count)
        let start = CGPoint(x: box.midX, y: box.midY)
        t = CACurrentMediaTime()
        let drawnAtStart = drawnCalls
        lift(.inside, at: start)
        let liftTime = CACurrentMediaTime() - t
        let parts = liftParts
        // The hand-off: the lifted ink cut out of the canvas at once, the cut gone once the canvas has
        // drawn the page without it.
        let cutAtLift = canvas.layer.mask != nil
        let liftBusy = await busyUntilQuiet(from: t)
        let liftRender = await renderedAfter(t)
        let cutGoneCarried = canvas.layer.mask == nil
        let drawnAfterLift = drawnCalls - drawnAtStart
        var moves: [Double] = []
        let drawsBefore = TextBoxView.draws
        for i in 1...steps {
            let p = CGPoint(x: start.x + move.x * Double(i) / Double(steps), y: start.y + move.y * Double(i) / Double(steps))
            let m = CACurrentMediaTime()
            dragged(to: p)
            refresh()
            host?.layoutIfNeeded()
            for view in textLayer.subviews + frontLayer.subviews + overlay.subviews + [overlay] { view.layer.displayIfNeeded() }
            CATransaction.flush()
            moves.append(CACurrentMediaTime() - m)
            try? await Task.sleep(for: .milliseconds(8))
        }
        let redrawn = TextBoxView.draws - drawsBefore
        // How many stroke bodies the put-down works out (WritingBodies): three for each stroke moved, once.
        let bodiesBefore = WritingBodies.workedOut
        t = CACurrentMediaTime()
        putDown()
        let putTime = CACurrentMediaTime() - t
        let bodies = WritingBodies.workedOut - bodiesBefore
        // And at the put-down: the picture still there when the call returns, gone once the page is drawn.
        let heldAtPutDown = settling != nil && overlay.lifted.contents != nil && !overlay.lifted.isHidden
        let drawnAtPut = drawnCalls
        let putBusy = await busyUntilQuiet(from: t)
        let putRender = await renderedAfter(t)
        let letGoOnceDrawn = settling == nil && overlay.lifted.contents == nil && canvas.layer.mask == nil
        // And the canvas shows the ink where it now is.
        let shownAfterMove = inkShownError()
        let settle = settledAt > t ? settledAt - t : 0
        let drawnAfterPut = drawnCalls - drawnAtPut
        // Quick moves, let go before the canvas has drawn the page without the lifted ink: one in the
        // same turn of the run loop as the lift, one 30 ms after it (the canvas already drawing the
        // lift's page). The picture must outlast every drawing the canvas finishes.
        var quick: [String: Any] = [:]
        for (name, pause) in [("", 0), ("Later", 30)] {
            guard let box = selectionBox else { break }
            let at = CGPoint(x: box.midX, y: box.midY)
            let q = CACurrentMediaTime(), calls = drawnCalls
            lift(.inside, at: at)
            dragged(to: CGPoint(x: at.x + 60, y: at.y + 30))
            if pause > 0 { refresh(); try? await Task.sleep(for: .milliseconds(pause)) }
            putDown()
            quick["heldAtPutDown" + name] = settling != nil && overlay.lifted.contents != nil && !overlay.lifted.isHidden
            quick["cutAtPutDown" + name] = canvas.layer.mask != nil
            try? await Task.sleep(for: .seconds(Self.settleMost + 0.6))
            quick["letGoOnceDrawn" + name] = settling == nil && overlay.lifted.contents == nil && canvas.layer.mask == nil
            quick["settleMs" + name] = settledAt > q ? (settledAt - q) * 1000 : 0
            quick["renderedMs" + name] = renderedAt > q ? (renderedAt - q) * 1000 : 0
            quick["drawnCalls" + name] = drawnCalls - calls
            if let e = inkShownError() { quick["inkShownError" + name] = e }
        }
        let inkAfter = selectedInkBounds(all: true)
        let boxesAfter = texts.filter(VerseBoxLook.isVerseBox).map(DrawingTexts.bounds)
        let sorted = moves.sorted()
        let result: [String: Any] = [
            "column": column, "strokesTaken": taken.strokes, "textsTaken": taken.texts, "strokes": taken.all,
            "boxesRedrawnDuringDrag": redrawn,
            "chooseMs": chooseTime * 1000, "liftMs": liftTime * 1000, "liftBusyMs": liftBusy * 1000, "liftRenderedMs": liftRender * 1000,
            "bodiesWorkedOut": bodies,
            "cutAtLift": cutAtLift, "cutGoneWhileCarried": cutGoneCarried, "heldAtPutDown": heldAtPutDown,
            "letGoOnceDrawn": letGoOnceDrawn, "settleMs": settle * 1000, "drawnCallsAfterLift": drawnAfterLift,
            "drawnCallsAfterPutDown": drawnAfterPut, "quick": quick,
            "inkShownError": shownAfterMove ?? -1,
            "liftPictureMs": parts.picture * 1000, "liftPageMs": parts.page * 1000, "liftPictureMegapixels": parts.pixels / 1_000_000,
            "putDownRenderedMs": putRender * 1000, "zoom": Double(zoom),
            "moveMeanMs": moves.reduce(0, +) / Double(moves.count) * 1000, "moveP90Ms": sorted[sorted.count * 9 / 10] * 1000,
            "moveMaxMs": (sorted.last ?? 0) * 1000,
            "putDownMs": putTime * 1000, "putDownBusyMs": putBusy * 1000,
            "inkBefore": [inkBefore.minX, inkBefore.minY, inkBefore.maxX, inkBefore.maxY].map(Double.init),
            "inkAfter": [inkAfter.minX, inkAfter.minY, inkAfter.maxX, inkAfter.maxY].map(Double.init),
            "boxesBefore": boxes.map { [$0.minX, $0.minY].map(Double.init) },
            "boxesAfter": boxesAfter.map { [$0.minX, $0.minY].map(Double.init) },
        ]
        let suffix = column ? ".bench-column.json" : ".bench.json"
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path + suffix))
        }
    }

    /// What each thing he does costs on the page as it stands (after `benchSeed`), so the same run on
    /// pages of 170, 1,600, 5,000 and 10,000 strokes shows what grows with the page: a stroke added as
    /// PencilKit adds one and the pause that saves it, a verse added as Add to note does, a passage of
    /// ten, a scroll down the page, and a zoom. For each: how long the call took, the longest time the
    /// main thread couldn't answer in the seconds after it, all such time, and when PencilKit had
    /// drawn the page again. Written beside the bench as `<bench>.scale.json`.
    func benchScale() async {
        guard let canvas, let path = Self.benchPath else { return }
        var result: [String: Any] = ["strokes": canvas.drawing.strokes.count, "texts": texts.count,
                                     "pageHeight": Double(page.height), "zoom": Double(zoom)]
        func save() {
            if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: path + ".scale.json"))
            }
        }
        /// The main thread's gaps of 30 ms or more over `seconds`: the longest, and all of them.
        func felt(_ seconds: Double) async -> (longest: Double, all: Double) {
            var last = CACurrentMediaTime(), longest = 0.0, all = 0.0
            let end = last + seconds
            while last < end {
                try? await Task.sleep(for: .milliseconds(2))
                let now = CACurrentMediaTime(), gap = now - last
                if gap >= 0.03 { all += gap; longest = max(longest, gap) }
                last = now
            }
            return (longest, all)
        }
        func timed(_ name: String, watch seconds: Double = 4, _ act: () -> Void) async {
            let began = CACurrentMediaTime(), bodies = WritingBodies.workedOut
            act()
            let call = CACurrentMediaTime() - began
            let after = await felt(seconds)
            let drawn = renderedAt > began ? renderedAt - began : 0
            // And how many stroke bodies the action and its save worked out: a few for what's new,
            // never the page's (counted, so a loaded Mac reads the same).
            result[name] = ["callMs": call * 1000, "longestStallMs": max(call, after.longest) * 1000,
                            "stalledMs": (call + after.all) * 1000, "drawnAfterMs": drawn * 1000,
                            "bodiesWorkedOut": WritingBodies.workedOut - bodies]
            save()
        }
        _ = await felt(5)  // the seed's own saves
        func stroke(_ k: Int) -> PKStroke? {
            let y = 140.0 + Double(k) * 9
            let one = DrawingData.Stroke(tool: "pen", color: "ink", size: 2.8, points: (0...16).map { [200 + Double($0) * 6, y + 3 * sin(Double($0)), 0.5] })
            return PencilConversion.pencilKit(DrawingData(width: tools.width, height: DrawingFormat.maxHeight, paper: tools.paper, strokes: [one]),
                                              width: DrawingFormat.width).strokes.first
        }
        // A stroke as PencilKit hands one over when the Pencil lifts, then the pause that saves the page.
        for k in 0..<3 {
            guard let s = stroke(k) else { continue }
            await timed("stroke\(k + 1)") { canvas.drawing = PKDrawing(strokes: canvas.drawing.strokes + [s]) }
        }
        let style = TextStyle.verse(font: "Helvetica Neue")
        let words = "Filler words for the bench's verse, long enough to wrap the box onto two lines at its size"
        await timed("verse") { controller.addVerse("1 Peter 2:1 " + words, style: style) }
        let passage = PagePassage(book: "1 Peter", chapter: 2, verses: (0..<10).map { .init(number: 2 + $0, words: words) }, bible: "ESV")
        await timed("passage") { controller.addPassage(passage, style: style) }
        result["textsAfter"] = texts.count
        deselect()
        // A scroll down the page, a step a frame: each step lays the page's boxes out again.
        var steps: [Double] = []
        let far = max(0, canvas.contentSize.height - canvas.bounds.height)
        for i in 0...60 {
            let m = CACurrentMediaTime()
            canvas.setContentOffset(CGPoint(x: canvas.contentOffset.x, y: far * Double(i) / 60), animated: false)
            host?.layoutIfNeeded()
            CATransaction.flush()
            steps.append(CACurrentMediaTime() - m)
            try? await Task.sleep(for: .milliseconds(8))
        }
        let sorted = steps.sorted()
        result["scroll"] = ["meanMs": steps.reduce(0, +) / Double(steps.count) * 1000, "p90Ms": sorted[sorted.count * 9 / 10] * 1000,
                            "maxMs": (sorted.last ?? 0) * 1000]
        save()
        canvas.setContentOffset(.zero, animated: false)
        await timed("zoom", watch: 3) { controller.surface?.zoom(to: 2) }
        await timed("zoomBack", watch: 3) { controller.surface?.zoom(to: 1) }
        result["pageHeightAfter"] = Double(page.height)
        result["done"] = true
        save()
    }

    /// The data-safety checks of a lasso move (lane S2's review), on the page as `benchSeed` left it,
    /// written beside the dump as `<dump>.safety.json`: mid-drag the page as a save reads it still has
    /// every stroke where it was; an Undo mid-drag (here of a verse box added last) puts the drag
    /// back first, so nothing crashes or comes back; a move then Undo puts the page back and Redo
    /// moves it again; a lift put down where it was changes nothing and makes no step to undo.
    func benchSafety() async {
        guard let canvas, let surface = controller.surface, let path = Self.benchPath else { return }
        var result: [String: Any] = [:]
        func save() {
            if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: path + ".safety.json"))
            }
        }
        func bounds(_ strokes: [DrawingData.Stroke]) -> [Double] {
            let xs = strokes.flatMap { $0.points.map { $0[0] } }, ys = strokes.flatMap { $0.points.map { $0[1] } }
            return [xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 0, ys.max() ?? 0].map { ($0 * 10).rounded() / 10 }
        }
        let boxes = texts.filter(VerseBoxLook.isVerseBox).map(DrawingTexts.bounds)
        guard let first = boxes.first, let last = boxes.last else { return }
        let loop = [CGPoint(x: 4, y: first.minY - 20), CGPoint(x: page.width - 4, y: first.minY - 20),
                    CGPoint(x: page.width - 4, y: last.maxY + 140), CGPoint(x: 4, y: last.maxY + 140)]
        // A box added last, the step an Undo takes back.
        var extra = texts[texts.count - 1]
        extra.y = Double(last.maxY) + 30
        setTexts(texts + [extra])
        let before = surface.strokes(), textsBefore = texts.count
        result["strokes"] = before.count
        result["texts"] = textsBefore
        save()
        // 1. Mid-drag, the page as a save reads it.
        choose(inside: loop)
        guard let box = selectionBox else { return }
        let start = CGPoint(x: box.midX, y: box.midY)
        lift(.inside, at: start)
        dragged(to: CGPoint(x: start.x + 60, y: start.y + 80))
        refresh()
        let mid = surface.strokes()
        result["midDragStrokes"] = mid.count
        result["midDragKeepsBounds"] = bounds(mid) == bounds(before)
        save()
        // 2. Undo mid-drag, then the gesture's end as a real one would come.
        surface.undo()
        if dragging != nil { putDown() }
        result["afterUndoTexts"] = texts.count
        result["afterUndoStrokes"] = surface.strokes().count
        result["afterUndoKeepsBounds"] = bounds(surface.strokes()) == bounds(before)
        save()
        try? await Task.sleep(for: .milliseconds(300))
        // 3. A move, Undo, Redo.
        let unmoved = surface.strokes()
        choose(inside: loop)
        if let box = selectionBox {
            let s = CGPoint(x: box.midX, y: box.midY)
            lift(.inside, at: s)
            dragged(to: CGPoint(x: s.x - 10, y: s.y + 70))
            putDown()
        }
        let moved = surface.strokes()
        result["movedBy"] = zip(bounds(moved), bounds(unmoved)).map { $0 - $1 }
        surface.undo()
        result["undoPutsBack"] = bounds(surface.strokes()) == bounds(unmoved) && surface.strokes().count == unmoved.count
        surface.redo()
        result["redoMovesAgain"] = bounds(surface.strokes()) == bounds(moved)
        save()
        // 4. A lift put down where it was: nothing changes, and the next Undo takes back the move.
        choose(inside: loop)
        if let box = selectionBox {
            lift(.inside, at: CGPoint(x: box.midX, y: box.midY))
            putDown()
        }
        result["tapChangesNothing"] = bounds(surface.strokes()) == bounds(moved) && surface.strokes().count == moved.count
        surface.undo()
        result["tapMadeNoStep"] = bounds(surface.strokes()) == bounds(unmoved)
        result["canvasStrokes"] = canvas.drawing.strokes.count
        result["done"] = true
        save()
    }

    /// How far what the canvas shows is from where its ink is: the canvas as it stands on screen
    /// against its drawing drawn afresh over the same part of the page, each cut into small squares
    /// that hold ink or don't. The squares that differ, as a share of those that should hold ink: near
    /// 0 when they agree, 1 or more when the canvas shows the ink somewhere else (PencilKit left a
    /// moved page's ink where it had been, 2026-11-21), and the missing share when it shows none where
    /// there is some. nil when the canvas can't be pictured.
    func inkShownError() -> Double? {
        guard let canvas, canvas.bounds.width > 1, canvas.bounds.height > 1 else { return nil }
        let size = canvas.bounds.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let shown = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            canvas.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        let part = CGRect(x: canvas.contentOffset.x / zoom, y: canvas.contentOffset.y / zoom, width: size.width / zoom, height: size.height / zoom)
        var expected = UIImage()
        UITraitCollection(userInterfaceStyle: canvas.traitCollection.userInterfaceStyle).performAsCurrent {
            expected = canvas.drawing.image(from: part, scale: zoom)
        }
        if let path = Self.benchPath, ProcessInfo.processInfo.environment["WOL_BENCH_PICTURES"] != nil {
            try? shown.pngData()?.write(to: URL(fileURLWithPath: path + ".shown.png"))
            try? expected.pngData()?.write(to: URL(fileURLWithPath: path + ".expected.png"))
        }
        // Squares of about 8 points: the canvas draws its lines a little finer than the picture does.
        let cell = 4, w = 320, h = max(cell, Int((Double(320) * Double(size.height / size.width)).rounded()))
        func squares(_ image: UIImage) -> [Bool]? {
            guard let cg = image.cgImage,
                  let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let data = context.data else { return nil }
            let bytes = data.bindMemory(to: UInt8.self, capacity: w * h)
            var held = [Bool](repeating: false, count: (w / cell) * (h / cell))
            for y in 0..<(h / cell) * cell { for x in 0..<w where bytes[y * w + x] > 10 { held[(y / cell) * (w / cell) + x / cell] = true } }
            return held
        }
        guard let a = squares(shown), let b = squares(expected) else { return nil }
        let should = b.filter { $0 }.count
        let differ = zip(a, b).filter { $0 != $1 }.count
        return should > 0 ? Double(differ) / Double(should) : (differ > 0 ? 1 : 0)
    }

    /// The bounds of the page's strokes below the top writing (the bench's ink on the boxes).
    private func selectedInkBounds(all: Bool) -> CGRect {
        guard let canvas else { return .null }
        let top = texts.filter(VerseBoxLook.isVerseBox).map { DrawingTexts.bounds($0).minY }.min() ?? 0
        return canvas.drawing.strokes.map(\.renderBounds).filter { $0.maxY > top - 30 }.reduce(CGRect.null) { $0.union($1) }
    }

    /// How long the main thread stays busy after `start`: sleeps of 2 ms until ten in a row wake on
    /// time; the answer is when the last late one woke.
    private func busyUntilQuiet(from start: CFTimeInterval) async -> Double {
        var quiet = 0
        var last = CACurrentMediaTime()
        var lastBusy = last
        while quiet < 10, CACurrentMediaTime() - start < 5 {
            try? await Task.sleep(for: .milliseconds(2))
            let now = CACurrentMediaTime()
            if now - last > 0.008 { quiet = 0; lastBusy = now } else { quiet += 1 }
            last = now
        }
        return lastBusy - start
    }
    #endif
}

/// Starts as soon as a touch lands (no wait to see if it's a drag), one touch at a time. `takes`,
/// when set, decides from where the touch lands (in the view's points) whether it's this gesture's.
final class ToolGesture: UIGestureRecognizer {
    var takes: ((CGPoint) -> Bool)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if touches.count != 1 || numberOfTouches > 1 { state = state == .possible ? .failed : .cancelled; return }
        if let takes, let touch = touches.first, let view, !takes(touch.location(in: view)) { state = .failed; return }
        state = .began
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { if state == .began || state == .changed { state = .changed } }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = state == .possible ? .failed : .ended }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }
}

/// Watches a stroke being written, without taking part, and calls `onHold` with its points (in
/// units) when the Pencil stays still at its end for half a second.
final class StrokeTracker: UIGestureRecognizer {
    var onHold: (([[Double]]) -> Void)?
    var point: (UITouch) -> CGPoint = { _ in .zero }
    /// The ball pen and the highlighter keep one width: their points carry middle pressure.
    var even = false
    /// When the stroke began: strokes made since are this touch's own.
    var startedAt = Date.distantPast
    /// Set once the shape is in, so the rest of this stroke is left alone.
    var done = false
    private var points: [[Double]] = []
    private var still: CGPoint = .zero
    private var timer: DispatchWorkItem?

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
        guard touches.count == 1, numberOfTouches == 1, let touch = touches.first else { return fail() }
        done = false
        points = []
        startedAt = Date().addingTimeInterval(-0.02)
        add(touch, event)
        still = touch.location(in: view)
        wait()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard !done, let touch = touches.first else { return }
        add(touch, event)
        let at = touch.location(in: view)
        if hypot(at.x - still.x, at.y - still.y) > 3 { still = at; wait() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { fail() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { fail() }

    override func reset() {
        timer?.cancel()
        timer = nil
        points = []
    }

    private func fail() {
        timer?.cancel()
        state = .failed
    }

    private func add(_ touch: UITouch, _ event: UIEvent) {
        for t in event.coalescedTouches(for: touch) ?? [touch] {
            let p = point(t)
            let pressure = even || t.force <= 0 ? 0.5 : min(1, Double(t.force / PencilConversion.fullForce))
            points.append([Double(p.x), Double(p.y), pressure])
        }
    }

    private func wait() {
        timer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.done, self.points.count >= 2 else { return }
                self.onHold?(self.points)
            }
        }
        timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}

/// A mask for the canvas's layer that hides the lifted strokes where they stood and nothing else:
/// everything shows but the ink's own lines (a little wider than drawn). In the canvas's own
/// coordinates (the page's units times the zoom), so it scrolls with the page; `layout` when the zoom
/// changes. Made from the strokes' points, not from a picture of them: a highlighter's see-through
/// ink has to go wholly too.
final class InkCutOut {
    let root = CALayer()
    private let hole = CALayer()
    private let sides = (0..<4).map { _ in CALayer() }
    /// The part of the page the strokes are in (its units).
    let area: CGRect
    /// The most pixels the mask's picture has: it only has to be near enough.
    static let mostPixels = 2_000_000.0

    init(_ strokes: [PKStroke], box: CGRect, zoom: CGFloat) {
        area = box.insetBy(dx: -12, dy: -12)
        let scale = CGFloat(min(2 * Double(max(zoom, 0.1)), (Self.mostPixels / max(1, Double(area.width * area.height))).squareRoot()))
        let size = CGSize(width: max(1, (area.width * scale).rounded(.up)), height: max(1, (area.height * scale).rounded(.up)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let area = area
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            cg.setBlendMode(.clear)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.scaleBy(x: size.width / area.width, y: size.height / area.height)
            cg.translateBy(x: -area.minX, y: -area.minY)
            for stroke in strokes {
                let grown = max(1, (abs(stroke.transform.a * stroke.transform.d - stroke.transform.b * stroke.transform.c)).squareRoot())
                for run in PencilStyles.visibleRuns(stroke, step: 4) where !run.isEmpty {
                    let width = (run.map { max($0.size.width, $0.size.height) }.max() ?? 2) * grown + 4
                    let points = run.map { $0.location.applying(stroke.transform) }
                    if points.count == 1 {
                        cg.fillEllipse(in: CGRect(x: points[0].x - width / 2, y: points[0].y - width / 2, width: width, height: width))
                    } else {
                        cg.setLineWidth(width)
                        cg.addLines(between: points)
                        cg.strokePath()
                    }
                }
            }
        }
        hole.contents = picture.cgImage
        hole.contentsGravity = .resize
        for side in sides { side.backgroundColor = UIColor.black.cgColor }
        root.anchorPoint = .zero
        for layer in sides + [hole] { root.addSublayer(layer) }
        layout(zoom: zoom)
    }

    /// Everything shows round the strokes' part of the page, far past the page's edges (the canvas
    /// bounces and zooms out); that part shows but for the ink.
    func layout(zoom: CGFloat) {
        let r = CGRect(x: area.minX * zoom, y: area.minY * zoom, width: area.width * zoom, height: area.height * zoom)
        let far: CGFloat = 60_000
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.bounds = CGRect(x: -far, y: -far, width: 2 * far, height: 2 * far)
        root.position = CGPoint(x: -far, y: -far)
        hole.frame = r
        sides[0].frame = CGRect(x: -far, y: -far, width: 2 * far, height: far + r.minY)
        sides[1].frame = CGRect(x: -far, y: r.maxY, width: 2 * far, height: far - r.maxY)
        sides[2].frame = CGRect(x: -far, y: r.minY, width: far + r.minX, height: r.height)
        sides[3].frame = CGRect(x: r.maxX, y: r.minY, width: far - r.maxX, height: r.height)
        CATransaction.commit()
    }
}

/// What's drawn over the canvas: the lasso's loop, the chosen strokes' box and handles, the strokes
/// being moved, the eraser's circle and the Zoom Window's box. It never takes touches.
final class ToolOverlay: UIView {
    var lasso: [CGPoint] = []
    /// A lasso selection's box (dashed), with its corner squares and Rotate below when Resize is on.
    var selection: (corners: [CGPoint], rotate: CGPoint, transforming: Bool)?
    /// One text box chosen with a tap: its turned outline and its left and right pills (turned by
    /// `angle`); dashed when it's locked.
    var textBox: (corners: [CGPoint], handles: [(TextBoxes.Handle, CGPoint)], stem: (CGPoint, CGPoint)?, angle: CGFloat, locked: Bool, photo: Bool)?
    private let textFrameLayer = CAShapeLayer(), squaresLayer = CAShapeLayer(), circlesLayer = CAShapeLayer()
    var eraser: (CGPoint, CGFloat)?
    var zoomBox: CGRect?
    let lifted = CALayer()
    private let loopLayer = CAShapeLayer(), boxLayer = CAShapeLayer(), handleLayer = CAShapeLayer()
    private let eraserLayer = CAShapeLayer(), zoomLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        let blue = UIColor.systemBlue
        for l in [zoomLayer, lifted, loopLayer, boxLayer, handleLayer, eraserLayer, textFrameLayer, squaresLayer, circlesLayer] { layer.addSublayer(l) }
        textFrameLayer.strokeColor = blue.cgColor
        textFrameLayer.fillColor = nil
        textFrameLayer.lineWidth = 1.5
        squaresLayer.strokeColor = blue.cgColor
        squaresLayer.fillColor = UIColor.white.cgColor
        squaresLayer.lineWidth = 1.5
        circlesLayer.strokeColor = UIColor.white.cgColor
        circlesLayer.fillColor = blue.cgColor
        circlesLayer.lineWidth = 1.5
        loopLayer.strokeColor = blue.cgColor
        loopLayer.fillColor = blue.withAlphaComponent(0.06).cgColor
        loopLayer.lineDashPattern = [6, 4]
        loopLayer.lineWidth = 1.5
        boxLayer.strokeColor = blue.cgColor
        boxLayer.fillColor = nil
        boxLayer.lineDashPattern = [5, 4]
        boxLayer.lineWidth = 1.2
        handleLayer.strokeColor = blue.cgColor
        handleLayer.fillColor = UIColor.white.cgColor
        handleLayer.lineWidth = 1.5
        eraserLayer.strokeColor = UIColor.gray.cgColor
        eraserLayer.fillColor = UIColor.white.withAlphaComponent(0.3).cgColor
        eraserLayer.lineWidth = 1
        zoomLayer.strokeColor = blue.cgColor
        zoomLayer.fillColor = blue.withAlphaComponent(0.08).cgColor
        zoomLayer.lineWidth = 2
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The chosen text box and its handles, for VoiceOver (and UI tests): what each does, and where.
    private func describeHandles() {
        var elements: [UIAccessibilityElement] = []
        func element(_ label: String, at p: CGPoint, size: CGFloat = 30) {
            let e = UIAccessibilityElement(accessibilityContainer: self)
            e.accessibilityLabel = label
            e.accessibilityFrameInContainerSpace = CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
            elements.append(e)
        }
        func whole(_ label: String, _ corners: [CGPoint]) {
            let xs = corners.map(\.x), ys = corners.map(\.y)
            let e = UIAccessibilityElement(accessibilityContainer: self)
            e.accessibilityLabel = label
            e.accessibilityFrameInContainerSpace = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            elements.append(e)
        }
        if let textBox, textBox.corners.count == 4 {
            for (h, c) in textBox.handles {
                if let label = TextBoxes.label(h, photo: textBox.photo) { element(label, at: c) }
            }
            whole(textBox.photo ? "Chosen photo" : "Chosen text box", textBox.corners)
        } else if let selection, selection.corners.count == 4 {
            if selection.transforming {
                for (i, c) in selection.corners.enumerated() {
                    element(["Scale from the top left", "Scale from the top right", "Scale from the bottom right", "Scale from the bottom left"][i], at: c)
                }
                element("Rotate", at: selection.rotate)
            }
            whole("Lasso selection", selection.corners)
        }
        accessibilityElements = elements.isEmpty ? nil : elements
    }

    func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [loopLayer, boxLayer, handleLayer, eraserLayer, zoomLayer, textFrameLayer, squaresLayer, circlesLayer] { l.frame = bounds }
        let frame = UIBezierPath(), squares = UIBezierPath(), circles = UIBezierPath()
        if let textBox, let first = textBox.corners.first {
            frame.move(to: first)
            for c in textBox.corners.dropFirst() { frame.addLine(to: c) }
            frame.close()
            if textBox.photo {
                // A photo's handles, as Goodnotes draws a picture's: white corner squares turned with
                // it, blue side circles, and Rotate on its stem under the bottom edge.
                if let (from, to) = textBox.stem {
                    frame.move(to: from)
                    frame.addLine(to: CGPoint(x: to.x + (from.x - to.x) * 12 / max(hypot(from.x - to.x, from.y - to.y), 1),
                                              y: to.y + (from.y - to.y) * 12 / max(hypot(from.x - to.x, from.y - to.y), 1)))
                }
                for (h, c) in textBox.handles {
                    switch h {
                    case .corner:
                        let square = UIBezierPath(rect: CGRect(x: -5.5, y: -5.5, width: 11, height: 11))
                        square.apply(CGAffineTransform(rotationAngle: textBox.angle))
                        square.apply(CGAffineTransform(translationX: c.x, y: c.y))
                        squares.append(square)
                    case .rotate:
                        squares.append(UIBezierPath(ovalIn: CGRect(x: c.x - 12, y: c.y - 12, width: 24, height: 24)))
                        let arrow = UIBezierPath(arcCenter: c, radius: 6.5, startAngle: -.pi * 0.35, endAngle: .pi * 1.35, clockwise: true)
                        let tip = CGPoint(x: c.x + 6.5 * cos(-.pi * 0.35), y: c.y + 6.5 * sin(-.pi * 0.35))
                        arrow.move(to: CGPoint(x: tip.x - 4, y: tip.y - 1.5))
                        arrow.addLine(to: tip)
                        arrow.addLine(to: CGPoint(x: tip.x + 0.5, y: tip.y + 4))
                        // In the circle's own layer, so its blue stroke lands over the white fill (in
                        // the frame's layer, under it, the arrow didn't show), as the lasso's Rotate.
                        squares.append(arrow)
                    default:
                        circles.append(UIBezierPath(ovalIn: CGRect(x: c.x - 6.5, y: c.y - 6.5, width: 13, height: 13)))
                    }
                }
            } else {
                // GoodNotes' pills: upright capsules on the left and right sides, turned with the box.
                for (_, c) in textBox.handles {
                    let pill = UIBezierPath(roundedRect: CGRect(x: -4.5, y: -13, width: 9, height: 26), cornerRadius: 4.5)
                    pill.apply(CGAffineTransform(rotationAngle: textBox.angle))
                    pill.apply(CGAffineTransform(translationX: c.x, y: c.y))
                    circles.append(pill)
                }
            }
        }
        textFrameLayer.lineWidth = 1
        textFrameLayer.lineDashPattern = textBox?.locked == true ? [5, 4] : nil
        textFrameLayer.path = frame.cgPath
        squaresLayer.path = squares.cgPath
        circlesLayer.path = circles.cgPath
        describeHandles()
        let loop = UIBezierPath()
        if let first = lasso.first, lasso.count > 1 {
            loop.move(to: first)
            for p in lasso.dropFirst() { loop.addLine(to: p) }
            loop.close()
        }
        loopLayer.path = loop.cgPath
        let box = UIBezierPath(), handles = UIBezierPath()
        if let selection {
            box.move(to: selection.corners[0])
            for c in selection.corners.dropFirst() { box.addLine(to: c) }
            box.close()
            if selection.transforming {
                // GoodNotes' Resize: white corner squares, and the Rotate button below the box.
                for c in selection.corners { handles.append(UIBezierPath(rect: CGRect(x: c.x - 5.5, y: c.y - 5.5, width: 11, height: 11))) }
                let r = selection.rotate
                handles.append(UIBezierPath(ovalIn: CGRect(x: r.x - 12, y: r.y - 12, width: 24, height: 24)))
                let arrow = UIBezierPath(arcCenter: r, radius: 6.5, startAngle: -.pi * 0.35, endAngle: .pi * 1.35, clockwise: true)
                let tip = CGPoint(x: r.x + 6.5 * cos(-.pi * 0.35), y: r.y + 6.5 * sin(-.pi * 0.35))
                arrow.move(to: CGPoint(x: tip.x - 4, y: tip.y - 1.5))
                arrow.addLine(to: tip)
                arrow.addLine(to: CGPoint(x: tip.x + 0.5, y: tip.y + 4))
                handles.append(arrow)
            }
        }
        boxLayer.lineDashPattern = selection?.transforming == true ? nil : [5, 4]
        boxLayer.path = box.cgPath
        handleLayer.path = handles.cgPath
        eraserLayer.path = eraser.map { UIBezierPath(ovalIn: CGRect(x: $0.0.x - $0.1, y: $0.0.y - $0.1, width: $0.1 * 2, height: $0.1 * 2)).cgPath }
        if let zoomBox {
            let path = UIBezierPath(roundedRect: zoomBox, cornerRadius: 3)
            // The grip at the corner that resizes it.
            path.append(UIBezierPath(ovalIn: CGRect(x: zoomBox.maxX - 7, y: zoomBox.maxY - 7, width: 14, height: 14)))
            zoomLayer.path = path.cgPath
        } else {
            zoomLayer.path = nil
        }
        nextZoomLayer.path = nextZoomBox.map { UIBezierPath(roundedRect: $0, cornerRadius: 3).cgPath }
        CATransaction.commit()
    }

    /// Where the Zoom Window's Next line goes (idea 18): a faint dashed outline.
    var nextZoomBox: CGRect?
    private lazy var nextZoomLayer: CAShapeLayer = {
        let l = CAShapeLayer()
        l.strokeColor = UIColor.systemBlue.withAlphaComponent(0.45).cgColor
        l.fillColor = nil
        l.lineDashPattern = [4, 5]
        l.lineWidth = 1
        layer.insertSublayer(l, at: 0)
        return l
    }()
}

/// The Zoom Window's strip: a second canvas showing the box on the page magnified, with buttons
/// to move the box back, on, to the next line, and to close it.
final class ZoomPanel: UIView {
    enum Action { case back, forward, newLine, advance, close }
    /// Without PencilKit's Select All and Insert Space menu, like the page (the lasso selects).
    let canvas = DrawingCanvas.QuietCanvas()
    let paper = DrawingCanvas.PaperView()
    var action: (Action) -> Void = { _ in }
    private let bar = UIStackView()
    /// The marked edge (idea 18): writing past it moves the box on. Shown while that's on.
    private let edgeBand = UIView()
    private let edgeLine = CAShapeLayer()
    private weak var advanceButton: UIButton?
    var advances = true { didSet { showAdvance() } }

    /// Lit (a tinted square behind the icon) while writing past the marked edge moves the box on.
    /// Not the button's selected state: a system button selected draws its icon white, which
    /// vanished on the tint (seen in the simulator).
    private func showAdvance() {
        edgeBand.isHidden = !advances
        guard let b = advanceButton else { return }
        b.backgroundColor = advances ? UIColor.systemBlue.withAlphaComponent(0.16) : .clear
        b.tintColor = advances ? .systemBlue : .secondaryLabel
        b.layer.cornerRadius = 8
        b.accessibilityValue = advances ? "On" : "Off"
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemBackground
        layer.borderColor = UIColor.separator.cgColor
        layer.borderWidth = 0.75
        clipsToBounds = false
        let writing = UIView()
        writing.clipsToBounds = true
        writing.tag = 1
        writing.addSubview(paper)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.bounces = false
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.contentInsetAdjustmentBehavior = .never
        edgeBand.isUserInteractionEnabled = false
        edgeBand.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.06)
        edgeLine.strokeColor = UIColor.systemBlue.withAlphaComponent(0.5).cgColor
        edgeLine.lineDashPattern = [5, 5]
        edgeLine.lineWidth = 1.5
        edgeBand.layer.addSublayer(edgeLine)
        writing.addSubview(edgeBand)
        writing.addSubview(canvas)
        addSubview(writing)
        bar.axis = .horizontal
        bar.spacing = 4
        for (symbol, label, act) in [("chevron.left", "Move the box back", Action.back), ("chevron.right", "Move the box on", .forward),
                                     ("return", "Next line", .newLine), ("arrow.right.to.line", "Move on as I write", .advance),
                                     ("xmark", "Close the Zoom Window", .close)] {
            let button = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in self?.action(act) })
            button.setImage(UIImage(systemName: symbol), for: .normal)
            button.accessibilityLabel = label
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            if act == .advance {
                // Lit while writing past the marked edge moves the box on (and wraps at the line's end).
                button.accessibilityIdentifier = "zoomWindowAdvance"
                advanceButton = button
            }
            bar.addArrangedSubview(button)
        }
        addSubview(bar)
        showAdvance()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Where the writing goes, in the strip's own coordinates.
    var writingArea: CGRect { CGRect(x: 0, y: 40, width: bounds.width, height: max(0, bounds.height - 40)) }

    override func layoutSubviews() {
        super.layoutSubviews()
        bar.frame = CGRect(x: 8, y: 2, width: 5 * 48, height: 36)
        viewWithTag(1)?.frame = writingArea
        canvas.frame = CGRect(origin: .zero, size: writingArea.size)
        let edgeX = (writingArea.width * WritingStrip.edge).rounded()
        edgeBand.frame = CGRect(x: edgeX, y: 0, width: writingArea.width - edgeX, height: writingArea.height)
        let line = UIBezierPath()
        line.move(to: .zero)
        line.addLine(to: CGPoint(x: 0, y: writingArea.height))
        edgeLine.path = line.cgPath
    }

    /// Points the strip's canvas at the box: the zoom that makes the box fill it, scrolled there.
    func show(box: CGRect, page: CGSize, paper kind: String, tool: PKTool?) {
        let area = writingArea
        guard box.width > 0, area.width > 0 else { return }
        let zoom = area.width / box.width
        canvas.minimumZoomScale = zoom
        canvas.maximumZoomScale = zoom
        if abs(canvas.zoomScale - zoom) > 0.001 { canvas.zoomScale = zoom }
        canvas.contentSize = CGSize(width: page.width * zoom, height: page.height * zoom)
        let offset = CGPoint(x: box.minX * zoom, y: box.minY * zoom)
        if canvas.contentOffset != offset { canvas.contentOffset = offset }
        paper.show(kind, zoom: zoom, size: CGSize(width: page.width * zoom, height: page.height * zoom))
        paper.frame.origin = CGPoint(x: -offset.x, y: -offset.y)
        if let tool { canvas.tool = tool }
    }
}

/// The Zoom Window's box on the page: drag it to move it, or its corner grip to resize it.
final class ZoomBoxView: UIView {
    struct Drag { var translation: CGPoint; var resize: Bool }
    var moved: (Drag, UIGestureRecognizer.State) -> Void = { _, _ in }
    private var resizing = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        addGestureRecognizer(pan)
        accessibilityLabel = "Zoom Window box"
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A little beyond its edges, so the thin box and its grip are easy to catch.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: -12, dy: -12).contains(point) }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began {
            let at = pan.location(in: self)
            resizing = at.x > bounds.width - 36 && at.y > bounds.height - 36
        }
        moved(Drag(translation: pan.translation(in: superview), resize: resizing), pan.state)
    }
}

/// A text box on the page: drawn at the page's zoom (DrawingTexts), in its colours' light or
/// dark-paper shades, turned as it is. Redrawn only when the box or the zoom changes; a scroll just
/// moves it. While it's being typed in, only its Textbox Style shows (the typing box has the words).
final class TextBoxView: UIView {
    private var shown: (text: DrawingData.Text, zoom: CGFloat, words: Bool)?
    /// Room round the box for letters and a shadow that reach past it.
    private var margin: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TextBoxView, _: UITraitCollection) in view.setNeedsDisplay() }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Shows `t` with its turned box's top left at `origin` (the view's points).
    func show(_ t: DrawingData.Text, origin: CGPoint, zoom: CGFloat, words: Bool = true) {
        let bounds = DrawingTexts.bounds(t)
        margin = CGFloat(t.size) * 0.45 * zoom
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = CGRect(x: origin.x - margin, y: origin.y - margin, width: bounds.width * zoom + margin * 2, height: bounds.height * zoom + margin * 2)
        CATransaction.commit()
        // Drawn again only when what it shows changed: a box only moved (a lasso move put down)
        // keeps its picture, which is drawn from the box's own corner wherever it is.
        var unmoved = shown?.text
        unmoved?.x = t.x
        unmoved?.y = t.y
        if unmoved != t || shown?.zoom != zoom || shown?.words != words {
            shown = (t, zoom, words)
            setNeedsDisplay()
            // A verse card says which verse and whether it's folded (VerseCards.swift).
            let quote = t.card ? VerseCards.quote(t).map { VerseCards.shown(t, $0) } : nil
            isAccessibilityElement = quote != nil
            accessibilityIdentifier = quote.map { "verseCard." + $0.passage.label }
            accessibilityLabel = quote.map { "Verse card, " + $0.passage.label }
            accessibilityValue = quote == nil ? nil : t.folded ? "folded" : "open"
        } else if shown?.text != t {
            shown?.text = t
        }
    }

    #if DEBUG
    /// How many times any box has been drawn (the lasso bench counts those during a drag).
    static var draws = 0
    #endif

    override func draw(_ rect: CGRect) {
        #if DEBUG
        Self.draws += 1
        #endif
        guard let shown, let cg = UIGraphicsGetCurrentContext() else { return }
        let b = DrawingTexts.bounds(shown.text)
        cg.translateBy(x: margin, y: margin)
        cg.scaleBy(x: shown.zoom, y: shown.zoom)
        cg.translateBy(x: -b.minX, y: -b.minY)
        DrawingTexts.draw(shown.text, in: cg, dark: traitCollection.userInterfaceStyle == .dark, words: shown.words)
    }
}

/// Typing in a text box, over it on the page: a text view in the box's font, size, spacing and
/// alignment at the page's zoom, turned as the box is, so the words are typed where they'll stay.
/// ⌘B, ⌘I and ⌘U change the whole box (`key`), as the Object Menu does; Escape puts the keyboard
/// away, which ends the typing.
final class TypingBox: UITextView, UITextViewDelegate {
    var changed: ((String) -> Void)?
    var ended: (() -> Void)?
    var key: ((DrawingController.TextChange) -> Void)?
    private var styled: (DrawingData.Text, CGFloat)?

    init() {
        super.init(frame: .zero, textContainer: nil)
        delegate = self
        backgroundColor = .clear
        isScrollEnabled = false
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        autocorrectionType = .default
        smartQuotesType = .yes
        accessibilityLabel = "Text box"
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The box's style at this zoom, as the typing attributes and on the words typed so far.
    func style(_ t: DrawingData.Text, zoom: CGFloat) {
        var plain = t
        plain.text = ""
        if let styled, styled.0 == plain, styled.1 == zoom { return }
        styled = (plain, zoom)
        let size = CGFloat(t.size) * zoom
        let font = UIFont(name: DrawingTexts.fontName(t), size: size) ?? .systemFont(ofSize: size)
        let line = CGFloat(DrawingTexts.lineHeight(t)) * zoom
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line
        paragraph.maximumLineHeight = line
        paragraph.alignment = switch t.align { case "center": .center; case "right": .right; case "justify": .justified; default: .left }
        // A verse's number starts its first line, in the margin it hangs in once typed (`verseNumber`).
        paragraph.firstLineHeadIndent = CGFloat(t.verseNumber ? 0 : DrawingTexts.indent(t)) * zoom
        paragraph.headIndent = CGFloat(DrawingTexts.indent(t)) * zoom
        // TextKit sets the baseline at a line's foot less the font's descent; ours is 0.9 sizes down.
        let offset = line + font.descender - CGFloat(DrawingTexts.baseline(t)) * zoom
        let shades = DrawingFormat.shades(t.color)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font, .paragraphStyle: paragraph, .baselineOffset: offset,
            .foregroundColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: shades.dark) : UIColor(hex: shades.light) },
        ]
        if t.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if t.strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        let selection = selectedRange
        attributedText = NSAttributedString(string: text ?? "", attributes: attributes)
        typingAttributes = attributes
        selectedRange = selection
        tintColor = UIColor(hex: shades.light)
    }

    func textViewDidChange(_ textView: UITextView) {
        changed?(text ?? "")
    }

    /// The keyboard went away, or something else took the focus: the typing ends, unless the focus
    /// came straight back (a tap that passed through the page on its way).
    func textViewDidEndEditing(_ textView: UITextView) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isFirstResponder else { return }
            self.ended?()
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(finish))]
    }

    @objc private func finish() { resignFirstResponder() }


    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if [#selector(toggleBoldface(_:)), #selector(toggleItalics(_:)), #selector(toggleUnderline(_:))].contains(action) { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func toggleBoldface(_ sender: Any?) { if let t = styled?.0 { key?(.bold(!t.bold)) } }
    override func toggleItalics(_ sender: Any?) { if let t = styled?.0 { key?(.italic(!t.italic)) } }
    override func toggleUnderline(_ sender: Any?) { if let t = styled?.0 { key?(.underline(!t.underline)) } }
}
