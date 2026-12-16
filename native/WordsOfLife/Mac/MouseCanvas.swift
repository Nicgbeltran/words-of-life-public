import AppKit
import SwiftUI

/// The strokes and pasted texts in the Mac's drawing box, with undo, redo, the eraser (and its
/// filter), the lasso and draw-and-hold shapes (StrokeTools).
@MainActor
@Observable
final class StrokeStore: DrawingSurface {
    var strokesList: [DrawingData.Stroke] = []
    /// The words pasted onto the page (DrawingTexts).
    var textList: [DrawingData.Text] = []
    /// The Shapes tool's shapes and the Tape tool's strips (DrawingShapes, DrawingTape).
    var shapeList: [DrawingData.Shape] = []
    var tapeList: [DrawingData.Tape] = []
    var current: DrawingData.Stroke?
    /// A shape or tape being drawn, as it will be when the mouse comes up.
    var currentShape: DrawingData.Shape?
    var currentTape: DrawingData.Tape?
    /// The points of the drag making it.
    private var making: [[Double]] = []
    private var past: [StrokeTools.Page] = []
    private var future: [StrokeTools.Page] = []
    private var erasingFrom: StrokeTools.Page?
    /// Lane w1-ink: a pen, eraser, shape or tape drag held (mouse down to mouse up): the page's saves by themselves
    /// wait for it, as for the Pencil on the iPad.
    var strokeUnderWay: Bool { ink != nil || erasingFrom != nil || !making.isEmpty }
    weak var controller: DrawingController?
    /// The page's size, in the format's units (for how far the box zooms out, and the lasso's moves).
    var pageWidth = Int(DrawingFormat.width) { didSet { extras.pageWidth = Double(pageWidth) } }
    var pageHeight = 700
    /// Pasted words take the Text tool's style (Save as Default), in the pen's colour while writing.
    var pasteStyle = TextStyle.saved()
    /// Points per unit, for the size of the lasso's handles.
    var scale = 1.0
    let extras = StrokeTools()
    /// Scribble to Erase, Circle to Lasso, Shift's ruled line and the laser (MousePenGestures.swift).
    @ObservationIgnored let gestures = MousePenGestures()

    init() {
        extras.page = { [unowned self] in self.page }
        extras.commit = { [unowned self] next in
            self.commit(next)
            self.growToFit(next)
            self.controller?.changes += 1
        }
        extras.show = { [unowned self] in
            self.strokesList = $0.strokes
            self.textList = $0.texts
            self.shapeList = $0.shapes
            self.tapeList = $0.tapes
        }
    }

    var page: StrokeTools.Page {
        var p = StrokeTools.Page(strokes: strokesList, texts: textList, shapes: shapeList, tapes: tapeList)
        // Page is read repeatedly by lasso layout and hover. Keep this a cheap value snapshot;
        // reconciliation happens at commits and saves, never on every pointer movement.
        p.leafSnapshot = controller?.leafHistory.pageSnapshot
        return p
    }

    /// Moved or pasted below the page's foot: the page grows to take them. Called after the change
    /// is committed, and only when it moved the page's lowest ink down from where the page before it
    /// (`past.last`) had it: the lowest is an outline, and a full page's is past its foot already, so
    /// asked at every change a paste at its top grew it (DrawingFormat.room(below:was:), lane tall-pages).
    private func growToFit(_ next: StrokeTools.Page) {
        // And whenever something on it has an own coordinate below the foot, outline moved or not: a
        // word moved to y 6,010 under a typed line whose frame already reached 6,020 got no room, and
        // every save of the page was refused ("Drawing point is out of range").
        let room = DrawingFormat.room(below: Self.lowest(next) ?? 0, was: past.last.flatMap(Self.lowest),
                                      own: WritingLeaves.ownLowest(next.drawing), height: pageHeight)
        if room > pageHeight { controller?.grow?(room) }
    }

    /// How far down anything on a page reaches (its ink's outline), or nil on a blank page.
    private static func lowest(_ page: StrokeTools.Page) -> Double? {
        (page.strokes.flatMap { s in s.points.map { $0[1] + s.size / 2 } } + page.texts.map { Double(DrawingTexts.frame($0).maxY) }
         + page.objectsBottom).max()
    }

    /// How far the lasso may move or paste strokes: across the page, and down as far as it can grow.
    private var reach: CGSize { CGSize(width: pageWidth, height: DrawingFormat.maxHeight) }

    /// The pen being written with (PenInk: stabilization, the brush read from speed, the
    /// highlighter's straight line, the preset's dashes), from mouse down to mouse up.
    private var ink: PenInk?
    /// Shift ruled this stroke straight (the ruler, MousePenGestures): it's kept as ruled.
    private var ruled = false

    /// `time`: the event's, in seconds (the brush is fuller the slower the mouse moves).
    func begin(_ p: [Double], tools: DrawingTools, time: Double? = nil) {
        if laser(0, p, tools: tools) { return }
        if tools.mode == .lasso || tools.mode == .text {
            if extras.textBegin(.init(p[0], p[1]), tools: tools) { return }
            if tools.mode == .lasso { extras.lassoBegin(.init(p[0], p[1]), tools: tools, scale: scale) }
            return
        }
        extras.commitEditing()
        if controller?.selected ?? 0 > 0 { extras.deselect() }
        if tools.mode == .eraser {
            erasingFrom = page
            erase(p, tools: tools)
        } else if tools.mode == .shapes || tools.mode == .tape {
            making = [p]
            showMaking(tools)
        } else {
            // A mouse or trackpad reports no pressure.
            var pen = PenInk(tools: tools, pressure: false)
            pen.add(x: p[0], y: p[1], time: time)
            ink = pen
            ruled = false
            current = pen.stroke
            holdBegan(p, tools: tools)  // held on a loop just drawn: Circle to Lasso
            if tools.snapShapes { extras.holding({ self.current }, replace: { [unowned self] in self.current = $0 }, starting: true) }
        }
    }

    func extend(_ p: [Double], tools: DrawingTools, time: Double? = nil) {
        if laser(1, p, tools: tools) { return }
        if extras.pressing {
            return extras.textMove(.init(p[0], p[1]), page: reach, centred: NSEvent.modifierFlags.contains(.option))
        }
        if tools.mode == .text { return }
        if tools.mode == .lasso { return extras.lassoMove(.init(p[0], p[1]), tools: tools, page: reach) }
        if tools.mode == .eraser { erase(p, tools: tools); return }
        if tools.mode == .shapes || tools.mode == .tape {
            guard !making.isEmpty, let last = making.last, hypot(p[0] - last[0], p[1] - last[1]) >= 0.8, making.count < 5000 else { return }
            making.append(p)
            return showMaking(tools)
        }
        if holdMoved(p) { return }
        if ruleLine(p, tools: tools) { ruled = true; return }
        // Once held into a shape, the rest of the drag leaves it be.
        guard !extras.snapped, var pen = ink else { return }
        pen.add(x: p[0], y: p[1], time: time)
        ink = pen
        let stroke = pen.stroke
        guard stroke != current else { return }
        current = stroke
        if tools.snapShapes { extras.holding({ self.current }, replace: { [unowned self] in self.current = $0 }, starting: false) }
    }

    func end(height: Int, tools: DrawingTools, at p: [Double]? = nil) {
        extras.stopHolding()
        if laser(2, p ?? [0, 0], tools: tools) { return }
        if holdEnded() { return }  // Circle to Lasso took this press
        if extras.pressing {
            let at = p ?? [0, 0]
            extras.textEnd(.init(at[0], at[1]), tools: tools, page: reach)
            controller?.changes += 1
            return
        }
        if tools.mode == .text { return }
        if tools.mode == .lasso {
            extras.lassoEnd(tools: tools)
            returnToPenIfLetGo()  // after Circle to Lasso, a click that let go gives the pen back
            controller?.changes += 1
            return
        }
        if let before = erasingFrom {
            erasingFrom = nil
            if before != page { past.append(before); future = [] }
            _ = controller?.leafSnapshot(page.drawing)
            controller?.leafHistory.endTransition()
            extras.forgetGoneTapes()
            controller?.erased?()  // Auto-deselect (SelectionTools.swift)
        } else if tools.mode == .shapes || tools.mode == .tape, !making.isEmpty {
            finishMaking(tools)
        } else if let held = current {
            // The pen's finished stroke (caught up with the mouse, a brush tapered), or the shape it
            // was held into, or the line Shift ruled.
            let stroke = extras.snapped || ruled ? held : ink?.finished() ?? held
            current = nil
            ink = nil
            ruled = false
            if scribbleOut(stroke, tools: tools) { return }  // Scribble to Erase: the writing under it goes instead
            commit(strokesList + [stroke])
            noteLoop(stroke, tools: tools)  // Circle to Lasso: held on next, it chooses what it holds
            let lowest = stroke.points.map { $0[1] }.max() ?? 0
            let room = DrawingFormat.room(below: lowest + stroke.size / 2, height: height)
            if room > height { controller?.grow?(room) }
        }
        controller?.changes += 1
    }

    /// The precise eraser cuts away what the circle covers; the stroke eraser takes whole strokes.
    /// The filter spares the highlighter, or the pens.
    private func erase(_ p: [Double], tools: DrawingTools) {
        let radius = tools.size / 2
        let kept = strokesList.flatMap { s -> [DrawingData.Stroke] in
            let marker = s.tool == "marker"
            if tools.eraseFilter == .tape || (tools.eraseFilter == .pens && marker) || (tools.eraseFilter == .highlighter && !marker) { return [s] }
            return tools.eraserStyle == .stroke
                ? (DrawingFormat.touches(s, x: p[0], y: p[1], radius: radius) ? [] : [s])
                : DrawingFormat.erasing(s, x: p[0], y: p[1], radius: radius)
        }
        if kept != strokesList { strokesList = kept }
        // Shapes and tape go whole (Erase Tape Only takes tape and nothing else; shapes go with the pens).
        let at = DrawingShapes.V(p[0], p[1])
        if tools.eraseFilter == .everything || tools.eraseFilter == .pens {
            let shapes = shapeList.filter { !DrawingShapes.touches($0, at, radius: radius) }
            if shapes != shapeList { shapeList = shapes }
        }
        if tools.eraseFilter == .everything || tools.eraseFilter == .tape {
            let tapes = tapeList.filter { !DrawingTape.touches($0, at, radius: radius) }
            if tapes != tapeList { tapeList = tapes }
        }
    }

    /// The shape or tape the drag is making, shown as it goes: a shape dragged out corner to corner
    /// (or end to end), AutoShape's line as drawn until it's made clean, tape straight or following.
    private func showMaking(_ tools: DrawingTools) {
        guard let first = making.first, let last = making.last else { return }
        if tools.mode == .tape {
            currentTape = DrawingTape.laid(making, straight: tools.tapeStraight, color: tools.color, pattern: tools.tapePattern, size: tools.size,
                                           page: reach)
        } else if tools.shapeKind == "auto" {
            currentShape = making.count < 2 ? nil
                : DrawingData.Shape(kind: "polyline", points: making.map { [$0[0], $0[1]] }, color: tools.color, size: max(1, tools.size), fill: nil)
        } else {
            currentShape = DrawingShapes.dragged(tools.shapeKind, from: .init(first[0], first[1]), to: .init(last[0], last[1]), color: tools.color,
                                                 size: tools.size, fill: tools.shapeFill, even: NSEvent.modifierFlags.contains(.shift), page: reach)
        }
    }

    /// The mouse came up: the shape or tape goes on the page as one step to undo; a click with the
    /// Tape tool on tape lifts it or lays it down again.
    private func finishMaking(_ tools: DrawingTools) {
        defer { making = []; currentShape = nil; currentTape = nil }
        let points = making
        guard let first = points.first, let last = points.last else { return }
        let at = DrawingShapes.V(first[0], first[1])
        let moved = hypot(last[0] - first[0], last[1] - first[1]) * scale
        if tools.mode == .tape, moved < 4, let i = DrawingTape.hit(tapeList, at: at, slop: 3 / max(scale, 0.01)) {
            return extras.toggleReveal(tapeList[i])
        }
        var next = page
        if tools.mode == .tape {
            guard next.tapes.count < DrawingTape.maxTapes, let tape = currentTape else { return }
            next.tapes.append(tape)
        } else {
            let shape = tools.shapeKind == "auto"
                ? DrawingShapes.recognized(points, color: tools.color, size: tools.size, fill: tools.shapeFill, page: reach) : currentShape
            guard next.shapes.count < DrawingShapes.maxShapes, let shape else { return }
            next.shapes.append(shape)
        }
        commit(next)
        growToFit(next)
    }

    func addStrokes(_ strokes: [DrawingData.Stroke]) {
        guard !strokes.isEmpty else { return }
        commit(strokesList + strokes)
        controller?.changes += 1
    }

    private func commit(_ next: [DrawingData.Stroke]) {
        var p = page
        p.strokes = next
        commit(p)
    }

    /// One step to undo. `next.marks`, when a lasso move took questions with its writing, are
    /// those marks as they were: Undo puts them back, and Redo the moved ones (StrokeTools.Page).
    private func commit(_ next: StrokeTools.Page) {
        var was = page
        was.marks = next.marks
        past.append(was)
        future = []
        restore(next)
    }

    private func restore(_ p: StrokeTools.Page) {
        let actual = LeafWritingHistory.normalized(p.drawing)
        if let snapshot = p.leafSnapshot, snapshot.elements.map(\.body) == actual.map(\.body) {
            controller?.leafHistory.restore(snapshot)
        } else { _ = controller?.leafSnapshot(p.drawing) }
        controller?.leafHistory.endTransition()
        strokesList = p.strokes
        textList = p.texts
        shapeList = p.shapes
        tapeList = p.tapes
    }

    func undo() {
        extras.commitEditing()
        guard let last = past.popLast() else { return }
        var now = page
        if let marks = last.marks { now.marks = controller?.restoreMarks(marks) }
        future.append(now)
        controller?.leafObjectsRestored(from: now.drawing, to: last.drawing, snapshot: last.leafSnapshot)
        restore(last)
        extras.strokesChanged()
        controller?.changes += 1
    }
    func redo() {
        extras.commitEditing()
        guard let next = future.popLast() else { return }
        var now = page
        if let marks = next.marks { now.marks = controller?.restoreMarks(marks) }
        past.append(now)
        controller?.leafObjectsRestored(from: now.drawing, to: next.drawing, snapshot: next.leafSnapshot)
        restore(next)
        extras.strokesChanged()
        controller?.changes += 1
    }
    func clear() {
        extras.deselect()
        commit(StrokeTools.Page(strokes: [], texts: []))
        extras.forgetGoneTapes()
        controller?.changes += 1
    }
    func perform(_ action: DrawingController.SelectionAction) { extras.perform(action, page: reach) }
    func strokes() -> [DrawingData.Stroke] { strokesList }
    /// Already in the format: the list itself (a value), with nothing left to convert.
    func strokeSnapshot() -> () -> [DrawingData.Stroke] {
        let list = strokesList
        return { list }
    }
    /// The texts as they'd be saved now: any being typed in with its words so far, an empty one left out.
    func texts() -> [DrawingData.Text] {
        textList.compactMap { t in
            var t = t
            t.text = t.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // A photo's box has no words and is kept (PagePhotos.swift).
            return t.text.isEmpty && !t.isPhoto ? nil : t
        }
    }

    /// Pasted words go under what's written (or at the top of an empty page), chosen for moving.
    func pasteText(_ raw: String, at: CGPoint?) { paste(raw, at: at, style: pasteStyle) }
    /// The Mac's paste puts words under everything already (it can't tell what's in view), as
    /// adding them at the end does.
    func addText(_ raw: String, style: TextStyle) { paste(raw, at: nil, style: style) }

    /// On a journal day's page the passage lands under Scripture while that spot is empty (lane journal,
    /// `DrawingTexts.addedPassage`); a sermon's and a note's page are placed as before.
    func addPassage(_ passage: PagePassage, style: TextStyle) {
        let now = DrawingData(width: pageWidth, height: pageHeight, paper: "plain", strokes: strokesList, texts: textList)
        let boxes = DrawingTexts.addedPassage(passage, to: now, journal: controller?.journalPage ?? false, style: style, lowest: lowest())
        guard !boxes.isEmpty else { return }
        var next = page
        next.texts += boxes
        commit(next)
        growToFit(next)
        extras.choose(texts: Array(textList.count - boxes.count..<textList.count))
        controller?.changes += 1
        controller?.pasted?(boxes.map(\.text).joined(separator: "\n\n"))
    }

    /// A FASTER stage's behaviour, tapped in its list, under its stage (lane journal, `FasterScale.added`):
    /// one step to undo, and not chosen, so the list stays open for the next one.
    @discardableResult
    func addBehaviour(_ words: String, stage: Int) -> Bool { addBehaviour(words, stage: stage, stages: FasterScale.stages) }

    /// `stages`: the behaviours' file's (a test gives its own).
    @discardableResult
    func addBehaviour(_ words: String, stage: Int, stages: [FasterScale.Stage]) -> Bool {
        extras.commitEditing()
        guard controller?.journalPage == true, textList.count < DrawingFormat.maxTexts,
              let under = FasterScale.placed(texts(), stages: stages).first(where: { $0.id == stage }) else { return false }
        let ink = strokesList.compactMap { HandwritingColumn.bounds($0) } + shapeList.map { DrawingShapes.bounds($0) }
            + tapeList.map { DrawingTape.bounds($0) }
        guard let box = FasterScale.added(words, under: under, texts: textList, ink: ink, pageWidth: Double(pageWidth)) else { return false }
        var next = page
        next.texts.append(box)
        commit(next)
        growToFit(next)
        controller?.changes += 1
        return true
    }

    /// Photos under everything on the page (the Mac's paste can't tell what's in view either),
    /// fanned out, all chosen so a drag moves them (PagePhotos.swift).
    func addPhotos(_ photos: [PagePhotos.Placed]) {
        let room = DrawingFormat.maxTexts - textList.count
        guard room > 0, !photos.isEmpty else { return }
        let visible = CGRect(x: 0, y: lowest().map { $0 + 24 } ?? 0, width: Double(pageWidth), height: 900)
        let boxes = photos.prefix(room).enumerated().map { i, p in
            PagePhotos.box(for: p.uid, pixelWidth: p.pixelWidth, pixelHeight: p.pixelHeight, visible: visible, pageWidth: Double(pageWidth), offset: i)
        }
        var next = page
        next.texts += boxes
        commit(next)
        growToFit(next)
        extras.choose(texts: Array(textList.count - boxes.count..<textList.count))
        controller?.changes += 1
        controller?.photosAdded?(boxes.count)
    }

    /// How far down anything on the page reaches, or nil on a blank page.
    private func lowest() -> Double? { Self.lowest(page) }

    private func paste(_ raw: String, at: CGPoint?, style: TextStyle) {
        let words = DrawingTexts.cleaned(raw)
        guard !words.isEmpty, textList.count < DrawingFormat.maxTexts else { return }
        let text = DrawingTexts.placed(words, at: at, visible: CGRect(x: 0, y: 0, width: Double(pageWidth), height: Double(DrawingFormat.maxHeight)),
                                       pageWidth: Double(pageWidth), lowest: lowest(), style: style)
        var next = page
        next.texts.append(text)
        commit(next)
        growToFit(next)
        extras.choose(texts: [textList.count - 1])
        controller?.changes += 1
        controller?.pasted?(words)
    }
    func zoom(to relative: CGFloat) {
        let range = DrawingController.zoomRange(width: pageWidth)
        controller?.zoom = min(max(relative, range.lowerBound), range.upperBound)
    }
    /// Room added above or to the left: the strokes and texts move with the page, as one step Undo takes back.
    func shift(dx: Double, dy: Double) {
        guard dx != 0 || dy != 0, !isEmpty else { return }
        extras.commitEditing()
        let before = page
        var next = StrokeTools.Page(strokes: DrawingFormat.shifted(strokesList, dx: dx, dy: dy), texts: DrawingFormat.shifted(textList, dx: dx, dy: dy),
                                    shapes: DrawingShapes.shifted(shapeList, dx: dx, dy: dy), tapes: DrawingTape.shifted(tapeList, dx: dx, dy: dy))
        controller?.leafObjectsEdited(from: before.drawing, to: next.drawing, snapshot: controller?.leafSnapshot(before.drawing))
        next.leafSnapshot = controller?.leafHistory.recovery
        commit(next)
        extras.forgetGoneTapes()
        controller?.changes += 1
    }
    var isEmpty: Bool { strokesList.isEmpty && textList.isEmpty && shapeList.isEmpty && tapeList.isEmpty }
    /// Any ink at all: strokes, shapes or tape (a template's printed text boxes aren't).
    var hasStrokes: Bool { !strokesList.isEmpty || !shapeList.isEmpty || !tapeList.isEmpty }
    func shapes() -> [DrawingData.Shape] { shapeList }
    func tapes() -> [DrawingData.Tape] { tapeList }

    // MARK: Where the page is (Questions.swift, the page overview)

    /// Where the box should scroll next, in units (DrawingCanvas scrolls when the token moves).
    var scrollTarget: CGPoint = .zero
    var scrollToken = 0
    func scroll(toPage point: CGPoint) {
        scrollTarget = CGPoint(x: max(0, point.x), y: max(0, point.y))
        scrollToken += 1
    }
    func selectionBounds() -> CGRect? { extras.box }
    func selectionLoop() -> [CGPoint]? { extras.chosenLoop?.map { CGPoint(x: $0.x, y: $0.y) } }
    func latestInk() -> CGRect? { strokesList.last.flatMap(HandwritingColumn.bounds) }

    /// The page's marks changed alone (a mark's kind): a step with the page as it is, so Undo puts
    /// those marks back as they were and Redo as they are now (as a lasso move's marks go).
    func marksChanged(_ before: [QuestionMark]) {
        var next = page
        next.marks = before
        commit(next)
    }
}

#if DEBUG
/// Debug builds, and only when `WOL_TALL_BENCH` asks (DebugScene+TallBench.swift): how often the Mac
/// box's canvas painted its page, how long the last painting took and how big the canvas was. The
/// box paints the whole page at every change, so this is what one pointer move costs on a long page.
@MainActor
enum MacPaintMeter {
    static let on = ProcessInfo.processInfo.environment["WOL_TALL_BENCH"] != nil
    static var count = 0
    /// The last painting: how long it took in seconds, when it ended, the canvas's size in points.
    static var last = 0.0
    static var lastEnd = 0.0
    static var size = CGSize.zero
    /// Every painting's seconds since the bench last took them.
    static var taken: [Double] = []
    /// Paintings that ran off the main thread (none expected: the canvas doesn't render asynchronously).
    static var offMain = 0

    static func painted(since began: Double, size: CGSize) {
        let now = ProcessInfo.processInfo.systemUptime
        count += 1
        last = now - began
        lastEnd = now
        self.size = size
        taken.append(last)
        if !Thread.isMainThread { offMain += 1 }
    }
}
#endif

/// The Mac's drawing surface: SwiftUI draws the page (the same code as every drawing picture) and a
/// thin AppKit view under the pointer takes mouse and trackpad strokes. A mouse has no pressure, so
/// pen lines keep the middle width. Pinch on the trackpad (or ⌘+ and ⌘−) zooms, as on the iPad.
struct DrawingCanvas: View {
    let initial: DrawingData?
    let tools: DrawingTools
    let controller: DrawingController
    /// Dark paper in Dark Mode; otherwise the page is white.
    var darkPaper = false
    /// Dim paper: dark whatever the system appearance (this Mac only).
    var dim = false
    @State private var store = StrokeStore()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            // The usual 1000 units fill the box at 100%; a page made wider runs on to the right.
            // On the study board (lane study-board-zones) the zone's own width fills the canvas, at the board's zoom.
            let scale = controller.boardFit.map { max(geo.size.width, 1) / CGFloat(max($0, 1)) }
                ?? max(geo.size.width, 300) * controller.zoom / DrawingFormat.width
            let width = CGFloat(tools.width) * scale
            // Paper all the way down: the page, or the window's height if that is more.
            let shown = max(tools.height, Int((geo.size.height / scale).rounded(.down)))
            ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                ZStack {
                    Canvas { context, size in
                        #if DEBUG
                        let began = MacPaintMeter.on ? ProcessInfo.processInfo.systemUptime : 0
                        #endif
                        let page = DrawingData(width: tools.width, height: shown, paper: tools.paper,
                                               strokes: store.strokesList + (store.current.map { [$0] } ?? []), texts: store.textList,
                                               shapes: store.shapeList + (store.currentShape.map { [$0] } ?? []),
                                               tapes: store.tapeList + (store.currentTape.map { [$0] } ?? []))
                        DrawingPicture.paint(page, in: &context, size: size, dark: dim || (darkPaper && scheme == .dark),
                                             paper: !controller.boardSeeThrough, hiding: store.extras.editing,
                                             revealed: store.extras.revealed)
                        Self.paintLasso(store.extras, texts: store.textList, in: &context, scale: scale)
                        #if DEBUG
                        if MacPaintMeter.on { MacPaintMeter.painted(since: began, size: size) }
                        #endif
                    }
                    MouseInput(store: store, tools: tools, scale: scale, limit: Double(shown), right: Double(tools.width),
                               zone: DrawingFormat.isZone(tools.paper), clip: controller.boardCanvasClip)
                    typingBox(scale: scale)
                    objectMenu(width: width)
                    // The dropdowns beside a journal day's FASTER stages (FasterStages.swift), under the
                    // questions: a mark being placed on a stage is the mark's.
                    FasterStagesInPage(controller: controller, scale: scale)
                    // The page's questions (Questions.swift), and the click that marks one.
                    QuestionLayer(controller: controller, origin: .zero, scale: scale, page: CGSize(width: tools.width, height: tools.height))
                    // The laser pointer's dot or trail (never saved).
                    LaserOverlay(laser: controller.laser, origin: .zero, scale: scale)
                    // Where `scroll(toPage:)` asked to go: scrolled to its top left.
                    Color.clear.frame(width: 1, height: 1)
                        .position(x: store.scrollTarget.x * scale + 0.5, y: store.scrollTarget.y * scale + 0.5)
                        .id(Self.scrollMark)
                        .allowsHitTesting(false)
                }
                .frame(width: width, height: CGFloat(shown) * scale)
                .background { visibleReport(scale: scale, view: geo.size) }
                .frame(minWidth: geo.size.width)  // centred when zoomed out
            }
            .coordinateSpace(name: Self.scrollSpace)
            .onChange(of: store.scrollToken) {
                DispatchQueue.main.async { proxy.scrollTo(Self.scrollMark, anchor: .topLeading) }
            }
            }
            .background(controller.boardSeeThrough ? Color.clear : Color(hex: scheme == .dark ? "#111614" : "#e4e7eb"))
            .onChange(of: scale, initial: true) { _, now in
                controller.scale = now
                store.scale = now
                store.extras.scale = now
                store.extras.publishMenu()
            }
            .onChange(of: tools.width, initial: true) { _, now in store.pageWidth = now }
            .onChange(of: tools.height, initial: true) { _, now in store.pageHeight = now }
            .onChange(of: tools.pasteStyle, initial: true) { _, now in store.pasteStyle = now }
            .onChange(of: tools.mode) { _, now in
                if now != .lasso, now != .text {
                    store.extras.commitEditing()
                    store.extras.deselect()
                }
                if !PenGestures.loopLive(tools) { store.forgetLoop() }  // Circle to Lasso's loop goes with the pen
            }
            .onChange(of: tools.circleLasso) { _, on in if !on { store.forgetLoop() } }
        }
        .onAppear {
            store.strokesList = initial?.strokes ?? []
            store.textList = initial?.texts ?? []
            store.shapeList = initial?.shapes ?? []
            store.tapeList = initial?.tapes ?? []
            controller.baseline = store.strokesList
            controller.baselineTexts = store.textList
            controller.baselineShapes = store.shapeList
            controller.baselineTapes = store.tapeList
            controller.checkedInk(false, at: controller.changes)  // w1-ink: the page as loaded is its own baseline (what's shown)
            store.controller = controller
            store.extras.controller = controller
            controller.surface = store
            _ = controller.leafSnapshot(store.page.drawing)
            // A journal day's page comes back at its latest writing (lane journal): the Mac's box remembers
            // no view, so every opening is one. On the next turn, once the box has said whose page this is
            // (`journalPage`, set as the box appears) and the canvas what part of it shows.
            DispatchQueue.main.async {
                guard controller.journalPage else { return }
                let v = controller.visible
                let w = v.width > 1 ? v.width : DrawingFormat.width, h = v.height > 1 ? v.height : 700
                if let corner = JournalBox.opening(ink: store.latestInk(), texts: store.textList, view: CGSize(width: w, height: h)) {
                    store.scroll(toPage: corner)
                }
            }
        }
    }

    static let scrollMark = "wol-drawing-scroll-target"
    static let scrollSpace = "wol-drawing-scroll"

    /// Tells the controller what part of the page is in view (the page overview reads it), from
    /// where the page sits in the scroll view. Set only when it moved.
    private func visibleReport(scale: CGFloat, view: CGSize) -> some View {
        GeometryReader { g in
            let frame = g.frame(in: .named(Self.scrollSpace))
            Color.clear.onChange(of: frame, initial: true) { _, now in
                let s = max(scale, 0.001)
                let shown = CGRect(x: max(0, -now.minX) / s, y: max(0, -now.minY) / s, width: view.width / s, height: view.height / s)
                let v = controller.visible
                if abs(v.minX - shown.minX) > 0.5 || abs(v.minY - shown.minY) > 0.5 || abs(v.width - shown.width) > 0.5
                    || abs(v.height - shown.height) > 0.5 {
                    controller.visible = shown
                }
                if controller.pageScale != scale { controller.pageScale = scale }
                if abs(controller.pageOrigin.x - now.minX) > 0.5 || abs(controller.pageOrigin.y - now.minY) > 0.5 { controller.pageOrigin = now.origin }
            }
        }
    }

    /// The text box being typed in: a text editor over it, in its font and size at this zoom, turned
    /// as it is; Escape (or a click elsewhere) ends the typing.
    @ViewBuilder private func typingBox(scale: CGFloat) -> some View {
        if let i = store.extras.editing, store.textList.indices.contains(i) {
            let t = store.textList[i], f = DrawingTexts.frame(t), c = DrawingTexts.center(t)
            MacTypingBox(text: Binding(get: { store.textList.indices.contains(i) ? store.textList[i].text : "" }, set: { store.extras.typed($0) }),
                         style: t, scale: scale, done: { store.extras.commitEditing() })
                .frame(width: f.width * scale, height: max(f.height, DrawingTexts.lineHeight(t)) * scale + t.size * scale)
                .rotationEffect(.degrees(t.angle))
                .position(x: c.x * scale, y: c.y * scale + t.size * scale / 2)
        }
    }

    @State private var objectMenuSize = CGSize(width: 300, height: 52) // offered-space: measures only the floating menu position; its width is bounded by the canvas offer

    /// GoodNotes' Object Menu above what's chosen (below it at the page's top).
    @ViewBuilder private func objectMenu(width: CGFloat) -> some View {
        if let menu = controller.menu {
            let page = CGSize(width: tools.width, height: tools.height)
            let badges = controller.questionBadgeFrames(page: page, side: 30)
            if let frame = ObjectMenuPlacement.frame(selection: menu.rect, size: objectMenuSize,
                                                     bounds: CGRect(x: 0, y: 0, width: width, height: CGFloat(tools.height) * controller.pageScale), badges: badges) {
                ObjectMenuBar(menu: menu, presets: tools.pen.colors, compact: width < 640, perform: { controller.surface?.perform($0) },
                              saveDefault: { controller.saveTextDefault?($0) },
                              flag: { _ = controller.flagSelection($0, page: page) },
                              marked: controller.marksChosen(), changeKind: { controller.changeKind($0, to: $1) })
                    .frame(maxWidth: max(1, width - 16))
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { objectMenuSize = $0 } // offered-space: only positions a bounded floating menu; never chooses the canvas size
                    .position(x: frame.midX, y: frame.midY)
                    .accessibilityIdentifier("drawing.objectMenu")
            }
        }
    }

    /// The lasso's loop as it's drawn, then the chosen strokes' box with its corner handles and the
    /// round handle above it that turns them; for one text box, GoodNotes' frame, white corner
    /// squares, blue side circles and turning handle; a new box's outline as the Text tool drags it.
    static func paintLasso(_ tools: StrokeTools, texts: [DrawingData.Text], in context: inout GraphicsContext, scale: CGFloat) {
        let blue = Color.blue
        if let making = tools.making {
            let rect = CGRect(x: making.minX * scale, y: making.minY * scale, width: making.width * scale, height: making.height * scale)
            context.stroke(Path(rect), with: .color(blue), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        }
        if tools.lassoLoop.count > 1 {
            var loop = Path()
            loop.addLines(tools.lassoLoop.map { CGPoint(x: $0.x * scale, y: $0.y * scale) })
            loop.closeSubpath()
            context.fill(loop, with: .color(blue.opacity(0.06)))
            context.stroke(loop, with: .color(blue), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        }
        if let i = tools.editing ?? tools.single, texts.indices.contains(i) {
            // A box chosen with a click: GoodNotes' thin outline and its left and right pills; dashed
            // when it's locked; the outline alone while it's typed in.
            let t = texts[i]
            func s(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale, y: p.y * scale) }
            var frame = Path()
            frame.addLines(DrawingTexts.corners(t).map(s))
            frame.closeSubpath()
            context.stroke(frame, with: .color(blue), style: StrokeStyle(lineWidth: 1, dash: t.locked ? [5, 4] : []))
            guard tools.editing == nil, !t.locked, !tools.pressing else { return }
            if t.isPhoto {
                // A photo: Goodnotes' white corner squares, blue side circles and Rotate on its stem
                // under the bottom edge (lane photo-handles).
                let (from, to) = TextBoxes.rotateStem(t, lift: tools.lift)
                var stem = Path()
                stem.move(to: s(from))
                let a = s(from), b = s(to), d = max(hypot(a.x - b.x, a.y - b.y), 1)
                stem.addLine(to: CGPoint(x: b.x + (a.x - b.x) * 11 / d, y: b.y + (a.y - b.y) * 11 / d))
                context.stroke(stem, with: .color(blue), lineWidth: 1)
                for (h, c) in TextBoxes.handles(t, lift: tools.lift, sides: tools.showsSides(t)) {
                    let q = s(c)
                    switch h {
                    case .corner:
                        let square = Path(CGRect(x: -5, y: -5, width: 10, height: 10))
                            .applying(CGAffineTransform(rotationAngle: t.angle * .pi / 180)).applying(CGAffineTransform(translationX: q.x, y: q.y))
                        context.fill(square, with: .color(.white))
                        context.stroke(square, with: .color(blue), lineWidth: 1.5)
                    case .rotate:
                        let ring = Path(ellipseIn: CGRect(x: q.x - 11, y: q.y - 11, width: 22, height: 22))
                        context.fill(ring, with: .color(.white))
                        context.stroke(ring, with: .color(blue), lineWidth: 1.5)
                        var arrow = Path()
                        arrow.addArc(center: q, radius: 6, startAngle: .radians(-.pi * 0.35), endAngle: .radians(.pi * 1.35), clockwise: false)
                        context.stroke(arrow, with: .color(blue), lineWidth: 1.5)
                    default:
                        let dot = Path(ellipseIn: CGRect(x: q.x - 6, y: q.y - 6, width: 12, height: 12))
                        context.fill(dot, with: .color(blue))
                        context.stroke(dot, with: .color(.white), lineWidth: 1.5)
                    }
                }
                return
            }
            for (_, c) in TextBoxes.pills(t) {
                let q = s(c)
                let pill = Path(roundedRect: CGRect(x: -4.5, y: -13, width: 9, height: 26), cornerRadius: 4.5)
                    .applying(CGAffineTransform(rotationAngle: t.angle * .pi / 180)).applying(CGAffineTransform(translationX: q.x, y: q.y))
                context.fill(pill, with: .color(blue))
                context.stroke(pill, with: .color(.white), lineWidth: 1.5)
            }
            return
        }
        guard let box = tools.box else { return }
        let rect = CGRect(x: box.minX * scale, y: box.minY * scale, width: box.width * scale, height: box.height * scale)
        // A lasso selection: a dashed box; with Resize, a solid one, white corner squares and Rotate below.
        context.stroke(Path(rect), with: .color(blue), style: StrokeStyle(lineWidth: 1.2, dash: tools.transforming ? [] : [5, 4]))
        guard tools.transforming else { return }
        var handles = Path()
        for c in [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)] {
            handles.addRect(CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        }
        let r = CGPoint(x: rect.midX, y: rect.maxY + 30)
        handles.addEllipse(in: CGRect(x: r.x - 11, y: r.y - 11, width: 22, height: 22))
        context.fill(handles, with: .color(.white))
        context.stroke(handles, with: .color(blue), lineWidth: 1.5)
        var arrow = Path()
        arrow.addArc(center: r, radius: 6, startAngle: .radians(-.pi * 0.35), endAngle: .radians(.pi * 1.35), clockwise: false)
        context.stroke(arrow, with: .color(blue), lineWidth: 1.5)
    }
}

private struct MouseInput: NSViewRepresentable {
    let store: StrokeStore
    let tools: DrawingTools
    let scale: CGFloat
    /// How far down the paper goes, and how far across, in the format's units.
    let limit: Double
    let right: Double
    /// A zone's page (lane study-board-zones): the mouse writes past its edge, kept where it went, never
    /// clamped to the page.
    var zone = false
    /// On the study board, the part of the canvas that shows (DrawingController.boardCanvasClip).
    var clip: CGRect? = nil

    func makeNSView(context: Context) -> InputView { InputView() }

    func updateNSView(_ view: InputView, context: Context) {
        view.store = store
        view.tools = tools
        view.scale = scale
        view.limit = limit
        view.right = right
        view.zone = zone
        view.clip = clip
    }

    final class InputView: NSView {
        var store: StrokeStore?
        var tools = DrawingTools()
        var scale: CGFloat = 1
        var limit = 700.0
        var right = DrawingFormat.width
        var zone = false
        var clip: CGRect?

        override var isFlipped: Bool { true }
        /// A click outside the part of the canvas that shows on the board goes on to what's there.
        override func hitTest(_ point: NSPoint) -> NSView? {
            if let clip, let superview, !clip.contains(convert(point, from: superview)) { return nil }
            return super.hitTest(point)
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        /// The pointer over the page, for the laser's dot.
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseMoved(with event: NSEvent) { MainActor.assumeIsolated { store?.hoverLaser(point(event), tools: tools) } }
        override func mouseExited(with event: NSEvent) { MainActor.assumeIsolated { store?.hoverLaser(nil, tools: tools) } }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

        private func point(_ event: NSEvent) -> [Double] {
            let at = convert(event.locationInWindow, from: nil)
            // A zone's page: where the mouse went, never moved (a point past even a sheet's reach is
            // refused by the save, `DrawingFormat.checkedZone`, and said).
            if zone { return [at.x / scale, at.y / scale, 0.5] }
            return [min(right, max(0, at.x / scale)), min(min(limit, Double(DrawingFormat.maxHeight)), max(0, at.y / scale)), 0.5]
        }
        override func mouseDown(with event: NSEvent) { MainActor.assumeIsolated { store?.begin(point(event), tools: tools, time: event.timestamp) } }
        override func mouseDragged(with event: NSEvent) { MainActor.assumeIsolated { store?.extend(point(event), tools: tools, time: event.timestamp) } }
        override func mouseUp(with event: NSEvent) { MainActor.assumeIsolated { store?.end(height: tools.height, tools: tools, at: point(event)) } }
        override func magnify(with event: NSEvent) {
            MainActor.assumeIsolated {
                guard let store, let controller = store.controller else { return }
                store.zoom(to: controller.zoom * (1 + event.magnification))
            }
        }
    }
}

/// Typing in a text box on the Mac: a text editor in the box's font, size, spacing and alignment at
/// this zoom, in its colour, with the cursor in it; Escape ends the typing.
private struct MacTypingBox: View {
    @Binding var text: String
    let style: DrawingData.Text
    let scale: CGFloat
    let done: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(.custom(DrawingTexts.fontName(style), fixedSize: style.size * scale))
            .foregroundStyle(Color(hex: DrawingFormat.shades(style.color).light))
            .lineSpacing(max(0, (style.spacing - 1.15) * style.size * scale))
            .multilineTextAlignment(style.align == "center" ? .center : style.align == "right" ? .trailing : .leading)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .focused($focused)
            .onAppear { focused = true }
            .onExitCommand { done() }
            .accessibilityLabel("Text box")
    }
}
