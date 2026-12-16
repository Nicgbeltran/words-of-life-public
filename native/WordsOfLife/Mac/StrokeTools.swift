import AppKit
import Foundation
import Observation

/// The Mac canvas's lasso, text boxes and draw-and-hold (the iPad's are in CanvasTools), working
/// straight on the strokes and text boxes in the shared format: StrokeStore owns one and asks it
/// first in each mouse event. Text boxes work as GoodNotes' do: a click chooses one (the lasso or the
/// Text tool), a second click or a double-click types in it, a drag moves it, its corner squares
/// scale it, its side circles resize it (Option: from the centre) and the round handle turns it.
@MainActor
@Observable
final class StrokeTools {
    typealias V = DrawingSelection.V

    /// What is on the page: the strokes, the words pasted onto it, and the shapes and tape.
    struct Page: Equatable {
        var strokes: [DrawingData.Stroke]
        var texts: [DrawingData.Text]
        var shapes: [DrawingData.Shape] = []
        var tapes: [DrawingData.Tape] = []
        /// In the history only (StrokeStore's Undo and Redo): the questions, prayers and actions a
        /// lasso move took with its writing, as they're to be put back when this step is undone
        /// (or redone). Never part of what's drawn or saved.
        var marks: [QuestionMark]? = nil
        var leafSnapshot: LeafCanvasSnapshot? = nil
        var drawing: DrawingData { DrawingData(height: 100, paper: "plain", strokes: strokes, texts: texts, shapes: shapes, tapes: tapes) }

        /// The feet of the shapes and tapes, in units.
        var objectsBottom: [Double] { shapes.map { Double(DrawingShapes.bounds($0).maxY) } + tapes.map { Double(DrawingTape.bounds($0).maxY) } }
    }

    /// The loop being drawn, in units.
    var lassoLoop: [V] = []
    /// The free-form loop the selection was drawn with, moved with it since (nil for a rectangle,
    /// a click or none): the loop a question marked on it takes, and the marks that move with it
    /// are those inside it (DrawingController.liftMarks).
    @ObservationIgnored private(set) var chosenLoop: [V]?
    /// Tapes lifted with a click (DrawingTape): what's under them shows until it's clicked again.
    /// The box's own, never saved.
    var revealed: Set<DrawingData.Tape> = []
    /// The chosen strokes and texts, by index.
    private(set) var selected: [Int] = []
    private(set) var selectedTexts: [Int] = []
    /// The chosen shapes and tapes, by index (ShapesTapeTools.swift's half).
    var selectedShapes: [Int] = []
    var selectedTapes: [Int] = []
    /// The box round them, turned or resized with a drag under way.
    var box: CGRect? {
        let now = page()
        var box = DrawingSelection.bounds(selected.compactMap { now.strokes.indices.contains($0) ? now.strokes[$0] : nil }) ?? .null
        for i in selectedTexts where now.texts.indices.contains(i) { box = box.union(DrawingTexts.bounds(now.texts[i])) }
        for i in selectedShapes where now.shapes.indices.contains(i) { box = box.union(DrawingShapes.bounds(now.shapes[i])) }
        for i in selectedTapes where now.tapes.indices.contains(i) { box = box.union(DrawingTape.bounds(now.tapes[i])) }
        return box.isNull ? nil : box
    }
    private var hasSelection: Bool { !selected.isEmpty || !selectedTexts.isEmpty || !selectedShapes.isEmpty || !selectedTapes.isEmpty }
    /// How many things are chosen, for the toolbar.
    var chosenCount: Int { selected.count + selectedTexts.count + selectedShapes.count + selectedTapes.count }

    /// Points per unit, for handles' reach and the Object Menu's place.
    @ObservationIgnored var scale = 1.0
    /// The page's width, in units (StrokeStore's).
    @ObservationIgnored var pageWidth = DrawingFormat.width
    @ObservationIgnored var page: () -> Page = { Page(strokes: [], texts: []) }
    /// Replaces the page as one step to undo (StrokeStore's commit).
    @ObservationIgnored var commit: (Page) -> Void = { _ in }
    /// Replaces it while a drag is under way (no undo step yet).
    @ObservationIgnored var show: (Page) -> Void = { _ in }
    @ObservationIgnored weak var controller: DrawingController?

    @ObservationIgnored private var lassoStart: V?
    @ObservationIgnored private var dragging: DrawingSelection.Handle?
    @ObservationIgnored private var dragStart = V(0, 0)
    @ObservationIgnored private var dragBox = CGRect.zero
    @ObservationIgnored private var beforeDrag = Page(strokes: [], texts: [])
    /// The drag's change so far, as kept on the page.
    @ObservationIgnored private var dragChange = CGAffineTransform.identity

    // MARK: Lasso

    /// A mouse down in lasso mode: on the box's handles, a move, resize or turn; elsewhere a new loop.
    func lassoBegin(_ p: V, tools: DrawingTools, scale: Double) {
        // A lasso selection moves from inside it; its corners and Rotate only once Resize is on.
        if let box, single == nil, let handle = DrawingSelection.handle(at: p, box: box, reach: 10 / scale, lift: 30 / scale),
           transforming || handle == .inside {
            dragging = handle
            dragStart = p
            dragBox = box
            beforeDrag = page()
            dragChange = .identity
            controller?.lassoMoving = true
            // The questions, prayers and actions marked on what's chosen go with it.
            controller?.liftMarks(inside: (chosenLoop ?? DrawingSelection.corners(box)).map { CGPoint(x: $0.x, y: $0.y) })
        } else {
            deselect()
            lassoStart = p
            lassoLoop = [p]
        }
    }

    func lassoMove(_ p: V, tools: DrawingTools, page: CGSize) {
        if let dragging {
            let t: CGAffineTransform
            switch dragging {
            case .inside: t = DrawingSelection.moving(DrawingSelection.clampedMove(p - dragStart, box: dragBox, width: page.width, height: page.height))
            case .corner(let i):
                let (anchor, factor) = DrawingSelection.resizeFactor(box: dragBox, corner: i, to: p)
                t = DrawingSelection.scaling(about: anchor, by: factor)
            case .rotate:
                t = DrawingSelection.turning(about: V(dragBox.midX, dragBox.midY), by: DrawingSelection.turn(box: dragBox, from: dragStart, to: p))
            }
            let kept = DrawingSelection.keptOnPage(t, box: dragBox, width: page.width)
            dragChange = kept
            controller?.dragMarks(kept)
            var next = beforeDrag
            for i in selected { next.strokes[i] = DrawingSelection.applying(kept, to: beforeDrag.strokes[i], width: page.width, height: page.height) }
            for i in selectedTexts { next.texts[i] = DrawingTexts.applying(kept, to: beforeDrag.texts[i], width: page.width, height: page.height) }
            for i in selectedShapes { next.shapes[i] = DrawingShapes.applying(kept, to: beforeDrag.shapes[i], width: page.width, height: page.height) }
            for i in selectedTapes { next.tapes[i] = DrawingTape.applying(kept, to: beforeDrag.tapes[i], width: page.width, height: page.height) }
            show(next)
        } else if let start = lassoStart {
            if tools.lassoStyle == .rectangle {
                lassoLoop = DrawingSelection.rectangle(from: start, to: p)
            } else if let last = lassoLoop.last, ShapeRecognizer.distance(last, p) >= 1 {
                lassoLoop.append(p)
            }
        }
    }

    func lassoEnd(tools: DrawingTools = DrawingTools()) {
        if dragging != nil {
            var after = page()
            show(beforeDrag)
            // The marks that went with it move for good, in the same step to undo as the writing.
            let size = CGSize(width: pageWidth, height: Double(DrawingFormat.maxHeight))
            if let moved = controller?.putDownMarks(dragChange, page: size) { after.marks = moved }
            if dragChange != .identity { chosenLoop = chosenLoop?.map { let q = CGPoint(x: $0.x, y: $0.y).applying(dragChange); return V(q.x, q.y) } }
            controller?.leafObjectsEdited(from: beforeDrag.drawing, to: after.drawing, snapshot: beforeDrag.leafSnapshot)
            if after != beforeDrag { commit(after) }
            dragging = nil
            dragChange = .identity
            beforeDrag = Page(strokes: [], texts: [])
            controller?.lassoMoving = false
        } else {
            let loop = lassoLoop
            let tapped = lassoStart
            lassoLoop = []
            lassoStart = nil
            chosenLoop = nil
            let now = page()
            if loop.count >= 3 {
                // Included in Selection; a box when most of it is inside (DrawingSelection.takes); a locked
                // box stays out; and what's written on the boxes it takes goes with them (onBoxes).
                selectedTexts = tools.lassoTakes(.text) ? now.texts.indices.filter { i in
                    !now.texts[i].locked && DrawingSelection.takes(loop, box: now.texts[i])
                } : []
                let points = now.strokes.map { $0.points.compactMap { $0.count >= 2 ? V($0[0], $0[1]) : nil } }
                let onBoxes = DrawingSelection.onBoxes(points, boxes: selectedTexts.map { now.texts[$0] })
                selected = DrawingSelection.taken(enclosed: DrawingSelection.selected(now.strokes, loop: loop), onBoxes: onBoxes)
                    .filter { tools.lassoTakes(tool: now.strokes[$0].tool) }
                selectedShapes = tools.lassoTakes(.shapes) ? DrawingShapes.selected(now.shapes, loop: loop) : []
                selectedTapes = tools.lassoTakes(.tape) ? DrawingTape.selected(now.tapes, loop: loop) : []
                chosenByLasso = true
                transforming = false
                // A rectangle's four corners aren't a loop drawn round the writing.
                chosenLoop = loop.count > 4 ? loop : nil
            } else if let p = tapped, let i = DrawingTape.hit(now.tapes, at: p, slop: 3 / max(scale, 0.01)) {
                // A click on tape lifts it, or lays it down again (GoodNotes' tap on tape): tape lies
                // over everything, so it's the tape's even over a text box it hides.
                toggleReveal(now.tapes[i])
                selected = []
                selectedTexts = []
            } else if let p = tapped, let i = hit(p) {
                // A click on a text box chooses it (its outline and side pills).
                choose(texts: [i])
            } else if let p = tapped, let i = now.shapes.indices.last(where: { DrawingShapes.contains(now.shapes[$0], p, slop: 4 / max(scale, 0.01)) }) {
                // A click on a shape chooses it, as the lasso would, to move, resize, turn or restyle.
                selected = []
                selectedTexts = []
                selectedTapes = []
                selectedShapes = [i]
                chosenByLasso = true
                transforming = false
            } else {
                selected = []
                selectedTexts = []
                selectedShapes = []
                selectedTapes = []
            }
        }
        controller?.selected = chosenCount
        publishMenu()
    }

    func deselect() {
        chosenLoop = nil
        selected = []
        selectedTexts = []
        selectedShapes = []
        selectedTapes = []
        chosenByLasso = false
        transforming = false
        controller?.selected = 0
        publishMenu()
    }

    /// Chooses these texts (one just pasted), so a drag moves them.
    func choose(texts: [Int]) {
        chosenLoop = nil
        selected = []
        selectedTexts = texts
        selectedShapes = []
        selectedTapes = []
        // Several at once (a passage's verses) are a lasso's selection.
        chosenByLasso = texts.count > 1
        transforming = false
        controller?.selected = texts.count
    }

    /// The page changed some other way (undo, clear): drop a selection that no longer fits.
    func strokesChanged() {
        let now = page()
        if selected.contains(where: { $0 >= now.strokes.count }) || selectedTexts.contains(where: { $0 >= now.texts.count })
            || selectedShapes.contains(where: { $0 >= now.shapes.count }) || selectedTapes.contains(where: { $0 >= now.tapes.count }) { deselect() }
        forgetGoneTapes()
        publishMenu()
    }

    func perform(_ action: DrawingController.SelectionAction, page size: CGSize) {
        let before = page()
        defer { if action.replacesWriting { controller?.leafObjectsEdited(from: before.drawing, to: page().drawing, snapshot: before.leafSnapshot); controller?.leafHistory.endTransition() } }
        var now = page()
        // What's chosen after these isn't what the loop was drawn round.
        if [.duplicate, .cut, .delete, .paste, .pasteClipboard].contains(action) { chosenLoop = nil }
        let offset = DrawingSelection.moving(DrawingSelection.duplicateOffset)
        switch action {
        case .recolor(let color):
            guard hasSelection else { return }
            for i in selected { now.strokes[i].color = color }
            // Through the Object Menu's change, as the iPad's restyle does: a verse box from before
            // the look keeps its paper with the new colour (VerseBoxLook; Codex, lane verse-boxes-old).
            for i in selectedTexts { DrawingController.TextChange.color(color).apply(to: &now.texts[i]) }
            for i in selectedShapes { now.shapes[i].color = color }
            for i in selectedTapes { now.tapes[i].color = color }
            commit(now)
        case .shapeFill, .shapeWidth, .revealTape, .removeAllTape:
            performShapesTape(action, on: now)
        case .restyle(let change):
            let targets = editing.map { [$0] } ?? selectedTexts
            guard !targets.isEmpty else { return }
            for i in targets where now.texts.indices.contains(i) { change.apply(to: &now.texts[i]) }
            // While typing, the change shows at once and is kept with the words when the typing ends.
            if editing != nil { show(now) } else { commit(now) }
        case .front, .back:
            guard hasSelection else { return }
            let front = action == .front
            let strokes = Set(selected), texts = Set(selectedTexts)
            let keptStrokes = now.strokes.indices.filter { !strokes.contains($0) }.map { now.strokes[$0] }
            let movedStrokes = selected.map { now.strokes[$0] }
            let keptTexts = now.texts.indices.filter { !texts.contains($0) }.map { now.texts[$0] }
            let movedTexts = selectedTexts.map { i -> DrawingData.Text in var t = now.texts[i]; t.front = front; return t }
            // Shapes stay under everything and tape over it: Front and Back order them among their own.
            let (shapes, shapesChosen) = DrawingShapes.arranged(now.shapes, selectedShapes, front: front)
            let (tapes, tapesChosen) = DrawingShapes.arranged(now.tapes, selectedTapes, front: front)
            commit(Page(strokes: front ? keptStrokes + movedStrokes : movedStrokes + keptStrokes,
                        texts: front ? keptTexts + movedTexts : movedTexts + keptTexts, shapes: shapes, tapes: tapes))
            selected = front ? Array(keptStrokes.count..<now.strokes.count) : Array(0..<movedStrokes.count)
            selectedTexts = front ? Array(keptTexts.count..<now.texts.count) : Array(0..<movedTexts.count)
            selectedShapes = shapesChosen
            selectedTapes = tapesChosen
        case .lock, .unlock:
            guard !selectedTexts.isEmpty else { return }
            for i in selectedTexts { now.texts[i].locked = action == .lock }
            commit(now)
        case .editText:
            if let i = selectedTexts.first { startEditing(i) }
        case .transform:
            transforming.toggle()
        case .pasteClipboard:
            let board = NSPasteboard.general
            if board.changeCount != DrawingController.clipboardChange || DrawingController.clipboardTotal == 0,
               let words = board.string(forType: .string) {
                controller?.surface?.pasteText(words, at: nil)
                return
            }
            return perform(.paste, page: size)
        case .duplicate:
            guard hasSelection else { return }
            let copies = selected.map { DrawingSelection.applying(offset, to: now.strokes[$0], width: size.width, height: size.height) }
            let textCopies = selectedTexts.map { i -> DrawingData.Text in
                var copy = DrawingTexts.applying(offset, to: now.texts[i], width: size.width, height: size.height)
                copy.locked = false
                return copy
            }
            let shapeCopies = selectedShapes.map { DrawingShapes.applying(offset, to: now.shapes[$0], width: size.width, height: size.height) }
            let tapeCopies = selectedTapes.map { DrawingTape.applying(offset, to: now.tapes[$0], width: size.width, height: size.height) }
            // Past a limit Save would refuse the page: nothing is duplicated.
            guard DrawingShapes.withinLimits(strokes: now.strokes.count + copies.count, texts: now.texts.count + textCopies.count,
                                             shapes: now.shapes.count + shapeCopies.count, tapes: now.tapes.count + tapeCopies.count) else { return }
            commit(Page(strokes: now.strokes + copies, texts: now.texts + textCopies, shapes: now.shapes + shapeCopies, tapes: now.tapes + tapeCopies))
            selected = Array(now.strokes.count..<(now.strokes.count + copies.count))
            selectedTexts = Array(now.texts.count..<(now.texts.count + textCopies.count))
            selectedShapes = Array(now.shapes.count..<(now.shapes.count + shapeCopies.count))
            selectedTapes = Array(now.tapes.count..<(now.tapes.count + tapeCopies.count))
        case .copy, .cut:
            guard hasSelection else { return }
            DrawingController.clipboard = selected.map { now.strokes[$0] }
            DrawingController.clipboardTexts = selectedTexts.map { now.texts[$0] }
            DrawingController.clipboardShapes = selectedShapes.map { now.shapes[$0] }
            DrawingController.clipboardTapes = selectedTapes.map { now.tapes[$0] }
            // Copied words go on the system pasteboard too, for pasting elsewhere.
            if !DrawingController.clipboardTexts.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(DrawingController.clipboardTexts.map(\.text).joined(separator: "\n\n"), forType: .string)
            }
            DrawingController.clipboardChange = NSPasteboard.general.changeCount
            controller?.clipboardCount = DrawingController.clipboardTotal
            if case .cut = action { delete() }
        case .delete: delete()
        case .paste:
            let clip = DrawingController.clipboard.map { DrawingSelection.applying(offset, to: $0, width: size.width, height: size.height) }
            let clipTexts = DrawingController.clipboardTexts.map { DrawingTexts.applying(offset, to: $0, width: size.width, height: size.height) }
            let clipShapes = DrawingController.clipboardShapes.map { DrawingShapes.applying(offset, to: $0, width: size.width, height: size.height) }
            let clipTapes = DrawingController.clipboardTapes.map { DrawingTape.applying(offset, to: $0, width: size.width, height: size.height) }
            guard !clip.isEmpty || !clipTexts.isEmpty || !clipShapes.isEmpty || !clipTapes.isEmpty else { return }
            // Past a limit Save would refuse the page: nothing is pasted.
            guard DrawingShapes.withinLimits(strokes: now.strokes.count + clip.count, texts: now.texts.count + clipTexts.count,
                                             shapes: now.shapes.count + clipShapes.count, tapes: now.tapes.count + clipTapes.count) else { return }
            commit(Page(strokes: now.strokes + clip, texts: now.texts + clipTexts, shapes: now.shapes + clipShapes, tapes: now.tapes + clipTapes))
            selected = Array(now.strokes.count..<(now.strokes.count + clip.count))
            selectedTexts = Array(now.texts.count..<(now.texts.count + clipTexts.count))
            selectedShapes = Array(now.shapes.count..<(now.shapes.count + clipShapes.count))
            selectedTapes = Array(now.tapes.count..<(now.tapes.count + clipTapes.count))
        case .deselect:
            commitEditing()
            deselect()
        case .screenshot, .convertToText:
            guard hasSelection else { return }
            let chosen = DrawingData(width: Int(pageWidth), height: Int(size.height), paper: "plain",
                                     strokes: selected.map { now.strokes[$0] }, texts: selectedTexts.map { now.texts[$0] },
                                     shapes: selectedShapes.map { now.shapes[$0] }, tapes: selectedTapes.map { now.tapes[$0] })
            if action == .screenshot { controller?.screenshot?(chosen) } else { controller?.convert?(chosen) }
            return
        case .replaceHandwriting(let text):
            // The chosen pen strokes go and the text box takes their place, as one step to undo;
            // the highlighter's strokes and the chosen boxes stay. Then the new box is chosen.
            let gone = Set(selected.filter { now.strokes[$0].tool != "marker" })
            guard !gone.isEmpty, now.texts.count < DrawingFormat.maxTexts else { return }
            controller?.leafHandwritingConverted(from: now.drawing, strokes: gone.sorted(), to: text, snapshot: before.leafSnapshot)
            commit(Page(strokes: now.strokes.indices.filter { !gone.contains($0) }.map { now.strokes[$0] }, texts: now.texts + [text],
                        shapes: now.shapes, tapes: now.tapes))
            choose(texts: [now.texts.count])
        case .cropPhoto:
            guard let i = PhotoCrop.target(now.texts, chosen: selectedTexts, others: selected.count + selectedShapes.count + selectedTapes.count) else { return }
            commitEditing()
            controller?.cropPhoto?(.init(index: i, box: now.texts[i], pageWidth: Double(size.width)))
            return
        case .setCrop(let i, let was, let crop):
            // Only the box the sheet was opened on, as it was then; the kept part stays where it shows.
            guard now.texts.indices.contains(i), now.texts[i] == was, let uid = was.photo, let image = PagePhotos.image(uid) else { return }
            guard let box = PhotoCrop.cropped(was, to: crop, pixelWidth: image.width, pixelHeight: image.height, pageWidth: Double(size.width)),
                  box != was else { return }
            now.texts[i] = box
            commit(now)
            choose(texts: [i])
        case .verseCards(let on):
            commitEditing()
            now = page()
            let carded = VerseCards.carding(now.texts, on: on)
            if carded != now.texts { now.texts = carded; commit(now) }
        case .foldCard(let i):
            let folded = VerseCards.folding(now.texts, at: i)
            if folded != now.texts { now.texts = folded; commit(now) }
        }
        controller?.selected = chosenCount
        publishMenu()
    }

    private func delete() {
        guard hasSelection else { return }
        let gone = Set(selected), goneTexts = Set(selectedTexts), goneShapes = Set(selectedShapes), goneTapes = Set(selectedTapes)
        let now = page()
        selected = []
        selectedTexts = []
        selectedShapes = []
        selectedTapes = []
        commit(Page(strokes: now.strokes.indices.filter { !gone.contains($0) }.map { now.strokes[$0] },
                    texts: now.texts.indices.filter { !goneTexts.contains($0) }.map { now.texts[$0] },
                    shapes: now.shapes.indices.filter { !goneShapes.contains($0) }.map { now.shapes[$0] },
                    tapes: now.tapes.indices.filter { !goneTapes.contains($0) }.map { now.tapes[$0] }))
        controller?.selected = 0
    }

    // MARK: Text boxes

    private enum Press {
        case handle(TextBoxes.Handle, Int, DrawingData.Text, V)
        case box(Int, DrawingData.Text, V, chosen: Bool)
        case make(V)
        /// A click that only ended the typing (the box goes back to chosen).
        case consumed
    }
    @ObservationIgnored private var press: Press?
    @ObservationIgnored private var pressMoved = false
    @ObservationIgnored private var beforePress = Page(strokes: [], texts: [])
    /// The text box being typed in (MouseCanvas puts a text editor over it), and the page before.
    private(set) var editing: Int?
    @ObservationIgnored private var beforeEditing: Page?
    /// A new box from the Text tool grows to the right as it's typed in (GoodNotes).
    @ObservationIgnored private var editingGrows = false
    /// A new text box's dashed outline while the Text tool drags it out.
    var making: CGRect?
    /// The selection came from a loop: GoodNotes' dashed lasso box, and with Resize on, its corners
    /// scale and Rotate (below it) turns.
    private(set) var chosenByLasso = false
    private(set) var transforming = false

    /// The one text box chosen with a click, which gets GoodNotes' outline and side pills.
    var single: Int? { selected.isEmpty && selectedTexts.count == 1 && !chosenByLasso ? selectedTexts[0] : nil }
    var pressing: Bool { press != nil }
    private var reach: Double { 10 / max(scale, 0.01) }
    var lift: Double { 30 / max(scale, 0.01) }

    /// A chosen photo's picture size, for its side handles (nil while it's coming from iCloud).
    func photoPixels(_ t: DrawingData.Text) -> CGSize? {
        guard let uid = t.photo, let image = PagePhotos.image(uid) else { return nil }
        return CGSize(width: image.width, height: image.height)
    }

    /// Whether a chosen photo shows its side handles at this scale (TextBoxes.photoSides).
    func showsSides(_ t: DrawingData.Text) -> Bool {
        t.isPhoto && TextBoxes.photoSides(t, pixels: photoPixels(t), scale: scale)
    }

    /// The chosen box's handle under a page point, as paintLasso draws them.
    func boxHandle(at p: CGPoint, of t: DrawingData.Text) -> TextBoxes.Handle? {
        TextBoxes.handle(at: p, of: t, reach: reach, lift: lift, sides: showsSides(t))
    }

    /// The text box under a page point: front ones first, the last drawn of each layer first.
    func hit(_ p: V) -> Int? {
        let texts = page().texts
        let order = Array(texts.indices.filter { texts[$0].front }.reversed()) + Array(texts.indices.filter { !texts[$0].front }.reversed())
        return order.first { DrawingTexts.contains(texts[$0], CGPoint(x: p.x, y: p.y), slop: 4 / max(scale, 0.01)) }
    }

    /// A mouse down with the lasso or the Text tool, as GoodNotes takes it: while typing, a click
    /// elsewhere goes back to the box chosen; a chosen box's pills or the box itself; with the Text
    /// tool, a box (to type in) or the page (a new box). A box that isn't chosen is the lasso's: a
    /// drag there draws a loop, and a click chooses it (lassoEnd).
    func textBegin(_ p: V, tools: DrawingTools) -> Bool {
        let point = CGPoint(x: p.x, y: p.y)
        pressMoved = false
        if let i = editing {
            if page().texts.indices.contains(i), DrawingTexts.contains(page().texts[i], point, slop: 2 / max(scale, 0.01)) { return true }
            commitEditing(choose: true)
            press = .consumed
            return true
        }
        beforePress = page()
        let now = page().texts
        // A verse card's fold folds it; its reference opens the passage (VerseCards.swift).
        if let card = VerseCards.tap(now, at: point) {
            press = .consumed
            if case .open(let passage) = card.tap { controller?.openPassage?(passage) } else { perform(.foldCard(card.index), page: CGSize(width: pageWidth, height: Double(DrawingFormat.maxHeight))) }
            return true
        }
        // The lasso on tape: the tape's (a click lifts it, lassoEnd), even over a chosen text box,
        // all but the box's side pills.
        if tools.mode == .lasso, DrawingTape.hit(page().tapes, at: p, slop: 3 / max(scale, 0.01)) != nil,
           !(single.map { now.indices.contains($0) && boxHandle(at: point, of: now[$0]).map { $0 != .inside } == true } ?? false) {
            return false
        }
        if let i = single, now.indices.contains(i), let h = boxHandle(at: point, of: now[i]) {
            press = h == .inside ? .box(i, now[i], p, chosen: true) : .handle(h, i, now[i], p)
            return true
        }
        if tools.mode == .text {
            if let i = hit(p) {
                press = .box(i, now[i], p, chosen: false)
            } else {
                deselect()
                press = .make(p)
            }
            return true
        }
        return false
    }

    func textMove(_ p: V, page size: CGSize, centred: Bool) {
        guard let press else { return }
        var now = beforePress
        switch press {
        case .handle(let h, let i, let t0, let start):
            pressMoved = true
            now.texts[i] = TextBoxes.dragged(t0, h, from: CGPoint(x: start.x, y: start.y), to: CGPoint(x: p.x, y: p.y), centred: centred, page: size,
                                             pixels: photoPixels(t0))
            show(now)
        case .box(let i, let t0, let start, _):
            if !pressMoved, ShapeRecognizer.distance(p, start) * scale < 4 { return }
            if !pressMoved, single != i { choose(texts: [i]) }
            pressMoved = true
            now.texts[i] = TextBoxes.dragged(t0, .inside, from: CGPoint(x: start.x, y: start.y), to: CGPoint(x: p.x, y: p.y), centred: false, page: size)
            show(now)
        case .make(let start):
            pressMoved = ShapeRecognizer.distance(p, start) * scale >= 4
            making = pressMoved ? CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: max(40, abs(p.y - start.y))) : nil
        case .consumed:
            break
        }
        publishMenu()
    }

    func textEnd(_ p: V, tools: DrawingTools, page size: CGSize) {
        guard let pressed = press else { return }
        press = nil
        switch pressed {
        case .handle(let h, let i, let t0, _):
            if pressMoved, t0.isPhoto, page().texts.indices.contains(i), page().texts[i] != t0 { PhotoHandlesUse.count(h) }
            keep(i)
        case .box(let i, _, _, let chosen):
            if pressMoved {
                keep(i)
                tookUp(tools)
            } else if chosen || tools.mode == .text {
                // GoodNotes: a second click on a chosen box types in it; with the Text tool, any box.
                startEditing(i)
            } else {
                choose(texts: [i])
                tookUp(tools)
            }
        case .make(let start):
            making = nil
            let width: Double? = pressMoved ? max(120, abs(p.x - start.x)) : nil
            make(at: V(pressMoved ? min(start.x, p.x) : start.x, pressMoved ? min(start.y, p.y) : start.y), width: width, tools: tools, page: size)
        case .consumed:
            break
        }
        publishMenu()
    }

    /// A drag on a box ends: what it became is one step to undo, and the box stays chosen.
    private func keep(_ i: Int) {
        let after = page()
        show(beforePress)
        controller?.leafObjectsEdited(from: beforePress.drawing, to: after.drawing, snapshot: beforePress.leafSnapshot)
        if after != beforePress { commit(after) }
        choose(texts: [i])
    }

    private func tookUp(_ tools: DrawingTools) {
        if tools.mode != .lasso, tools.mode != .text { controller?.chooseTool?(.lasso) }
    }

    /// The Text tool's click: an empty box with its top left there, in the tool's style, being typed
    /// in; it grows to the right as it's typed in (or is as wide as the drag that made it).
    private func make(at p: V, width: Double?, tools: DrawingTools, page size: CGSize) {
        var now = page()
        guard now.texts.count < DrawingFormat.maxTexts else { return }
        var t = DrawingData.Text(x: 0, y: 0, width: 0, size: tools.text.size, color: tools.text.color, text: "")
        tools.text.apply(to: &t)
        let left = min(max(0, p.x), max(0, size.width - 2 * t.padding - 120))
        t.x = DrawingFormat.round1(left + t.padding)
        t.y = DrawingFormat.round1(max(0, p.y) + t.padding)
        t.width = DrawingFormat.round1(min(max(width ?? DrawingFormat.leastTextWidth, DrawingFormat.leastTextWidth), size.width - t.x - t.padding))
        deselect()
        beforeEditing = now
        now.texts.append(t)
        show(now)
        editing = now.texts.count - 1
        editingGrows = width == nil
        selectedTexts = [now.texts.count - 1]
        controller?.typing = true
        if !tools.pinText { controller?.chooseTool?(.lasso) }
        publishMenu()
    }

    func startEditing(_ i: Int) {
        // A verse card shows the Bible's words, not its own: More › cards back into text to type in it.
        // Nor a photo, which has no words (PagePhotos.swift).
        guard page().texts.indices.contains(i), !VerseCards.isCard(page().texts[i]), !page().texts[i].isPhoto else { return }
        commitEditing()
        beforeEditing = page()
        editing = i
        editingGrows = false
        selected = []
        selectedTexts = [i]
        chosenByLasso = false
        transforming = false
        controller?.typing = true
        publishMenu()
    }

    /// The words typed so far (shown at once; kept as one step when the typing ends).
    func typed(_ words: String) {
        guard let i = editing else { return }
        var now = page()
        guard now.texts.indices.contains(i) else { return }
        now.texts[i].text = words
        if editingGrows { now.texts[i] = TextBoxes.grown(now.texts[i], pageWidth: pageWidth) }
        show(now)
        controller?.changes += 1
        publishMenu()
    }

    /// The typing ends (a click elsewhere, Escape, another tool, Insert): the words are kept as one
    /// step to undo, and the box stays chosen when `choose` (GoodNotes' click outside); a box left
    /// empty goes.
    func commitEditing(choose keep: Bool = false) {
        guard let i = editing, let before = beforeEditing else { return }
        editing = nil
        beforeEditing = nil
        editingGrows = false
        controller?.typing = false
        var after = page()
        var chosen: Int?
        if after.texts.indices.contains(i) {
            after.texts[i].text = after.texts[i].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if after.texts[i].text.isEmpty { after.texts.remove(at: i) } else { chosen = i }
        }
        show(before)
        controller?.leafObjectsEdited(from: before.drawing, to: after.drawing, snapshot: before.leafSnapshot)
        if after != before { commit(after) }
        if keep, let chosen { choose(texts: [chosen]) } else { deselect() }
        publishMenu()
    }

    /// The Object Menu's place (in the canvas's content, which MouseCanvas draws it over) and contents.
    func publishMenu() {
        guard let controller else { return }
        var menu: DrawingController.ObjectMenu?
        let now = page()
        var pressing = press != nil
        if case .consumed? = press { pressing = false }
        if !pressing, dragging == nil, lassoLoop.isEmpty {
            if let i = editing, now.texts.indices.contains(i) {
                let b = DrawingTexts.bounds(now.texts[i])
                menu = .init(rect: CGRect(x: b.minX * scale, y: b.minY * scale, width: b.width * scale, height: b.height * scale),
                             strokes: 0, texts: 1, style: TextStyle(now.texts[i]), locked: now.texts[i].locked, front: now.texts[i].front, editing: true)
            } else if var b = box {
                let chosen = selectedTexts.filter { now.texts.indices.contains($0) }
                if let i = single, now.texts.indices.contains(i), now.texts[i].isPhoto, !now.texts[i].locked,
                   let r = TextBoxes.handles(now.texts[i], lift: lift, sides: false).first(where: { $0.0 == .rotate })?.1 {
                    // The bar keeps clear of a chosen photo's Rotate handle (lane photo-handles).
                    let s = 14 / max(scale, 0.01)
                    b = b.union(CGRect(x: r.x - s, y: r.y - s, width: 2 * s, height: 2 * s))
                }
                let shape = selectedShapes.first { now.shapes.indices.contains($0) }.map { now.shapes[$0] }
                menu = .init(rect: CGRect(x: b.minX * scale, y: b.minY * scale, width: b.width * scale, height: b.height * scale),
                             strokes: selected.count, texts: chosen.count, style: chosen.first { !now.texts[$0].isPhoto }.map { TextStyle(now.texts[$0]) },
                             locked: !chosen.isEmpty && chosen.allSatisfy { now.texts[$0].locked },
                             front: !chosen.isEmpty && chosen.allSatisfy { now.texts[$0].front },
                             lasso: single == nil, transforming: transforming,
                             shapes: selectedShapes.count, tapes: selectedTapes.count, shapeFill: shape?.fill, shapeWidth: shape?.size,
                             photos: chosen.filter { now.texts[$0].isPhoto }.count,
                             photoReady: PhotoCrop.target(now.texts, chosen: chosen, others: selected.count + selectedShapes.count + selectedTapes.count) != nil)
            }
        }
        if controller.menu != menu { controller.menu = menu }
    }

    // MARK: Draw and hold

    @ObservationIgnored private var holdTimer: Timer?
    /// Set once the stroke being drawn has become a shape; the rest of the drag leaves it be.
    @ObservationIgnored private(set) var snapped = false

    /// Called as a stroke starts and each time the mouse moves: half a second without moving
    /// turns the stroke into its shape, through `replace`.
    func holding(_ stroke: () -> DrawingData.Stroke?, replace: @escaping (DrawingData.Stroke) -> Void, starting: Bool) {
        if starting { snapped = false }
        holdTimer?.invalidate()
        guard !snapped, let current = stroke() else { return }
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.snapped, let shape = ShapeRecognizer.snapped(current) else { return }
                self.snapped = true
                replace(shape)
            }
        }
    }

    /// The mouse came up: no shape for a stroke that's finished.
    func stopHolding() { holdTimer?.invalidate() }
}

// MARK: Shapes and tape (DrawingShapes, DrawingTape)

extension StrokeTools {
    /// A click on tape: lifted, or laid down again.
    func toggleReveal(_ t: DrawingData.Tape) {
        revealed.formSymmetricDifference([t])
        controller?.revealedTapes = revealed.count
    }

    /// Tapes gone (undone, erased, moved) aren't lifted any more.
    func forgetGoneTapes() {
        let now = Set(page().tapes)
        guard !revealed.isSubset(of: now) else { return }
        revealed.formIntersection(now)
        controller?.revealedTapes = revealed.count
    }

    /// The chosen shapes' fill and outline width; Reveal All and Hide All; Remove All Tape.
    func performShapesTape(_ action: DrawingController.SelectionAction, on page: Page) {
        defer { if action.replacesWriting { controller?.leafObjectsEdited(from: page.drawing, to: self.page().drawing, snapshot: page.leafSnapshot); controller?.leafHistory.endTransition() } }
        var now = page
        switch action {
        case .shapeFill(let fill):
            guard !selectedShapes.isEmpty else { return }
            for i in selectedShapes where DrawingShapes.isClosed(now.shapes[i].kind) {
                now.shapes[i].fill = fill
                // Neither fill nor outline would leave nothing to see.
                if fill == nil, now.shapes[i].size == 0 { now.shapes[i].size = 2 }
            }
            if now != page { commit(now) }
        case .shapeWidth(let width):
            guard !selectedShapes.isEmpty else { return }
            let w = DrawingFormat.round1(min(DrawingShapes.sizes.upperBound, max(0, width)))
            for i in selectedShapes where w > 0 || (DrawingShapes.isClosed(now.shapes[i].kind) && now.shapes[i].fill != nil) {
                now.shapes[i].size = w
            }
            if now != page { commit(now) }
        case .revealTape(let on):
            revealed = on ? Set(now.tapes) : []
            controller?.revealedTapes = revealed.count
        case .removeAllTape:
            guard !now.tapes.isEmpty else { return }
            now.tapes = []
            selectedTapes = []
            revealed = []
            controller?.revealedTapes = 0
            commit(now)
        default:
            break
        }
    }
}
