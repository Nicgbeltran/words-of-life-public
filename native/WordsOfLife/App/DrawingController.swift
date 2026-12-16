import Foundation
import Observation

/// The canvas behind the box: PencilKit on iPhone and iPad, a mouse and trackpad view on the Mac.
@MainActor
protocol DrawingSurface: AnyObject {
    /// Native host for direct reference taps; Pencil remains with its drawing recognizer.
    var handwritingTapView: InkBaseView? { get }
    func undo()
    func redo()
    func clear()
    func strokes() -> [DrawingData.Stroke]
    /// The strokes as they are now, to be converted later and off the main thread: the recovery
    /// copy is made while writing goes on (CheckpointClock), and turning a long page's PencilKit
    /// strokes into the format can take a tenth of a second, which the Pencil would feel.
    func strokeSnapshot() -> () -> [DrawingData.Stroke]
    /// The words pasted onto the page.
    func texts() -> [DrawingData.Text]
    /// Puts pasted words on the page as a text (DrawingTexts), at `at` in units (where the page was
    /// pressed) or where the view shows, and chooses it with the lasso so it can be moved.
    func pasteText(_ text: String, at: CGPoint?)
    /// Puts words at the end of the page (DrawingTexts.added: under everything on it), in `style`,
    /// and chooses them with the lasso, as a paste does: a verse from Add to note.
    func addText(_ text: String, style: TextStyle)
    /// Puts a passage's verses at the end of the page (DrawingTexts.verseBoxes, from under everything
    /// on it), in `style`, and chooses them all, so a drag moves them together: Add to note's verses.
    func addPassage(_ passage: PagePassage, style: TextStyle)
    /// Puts a FASTER stage's behaviour on a journal day's page under that stage (`FasterScale.added`; the
    /// stage by its place among `JournalDays.fasterStages`), as one step to undo. Not chosen: its list
    /// stays open for the next one. False, and nothing added, when the stage isn't on the page, the page
    /// holds as many texts as a page can, or the stage's room has no clear place left.
    @discardableResult
    func addBehaviour(_ words: String, stage: Int) -> Bool
    /// Puts photos on the page (PagePhotos.swift), each in its own box where the view shows (the
    /// Mac: under everything on the page), fanned out, and chooses them all so a drag moves them.
    func addPhotos(_ photos: [PagePhotos.Placed])
    /// Strokes put on the page as the canvas's own ink, not yet saved (lane study-board-zones: a first stroke
    /// in another zone its page couldn't take is kept on the canvas, so its save, recovery copy and a full
    /// zone's word hold it).
    func addStrokes(_ strokes: [DrawingData.Stroke])
    var isEmpty: Bool { get }
    /// Any ink at all (cheap: nothing converted). A sermon template's page prints text boxes and
    /// no strokes, so this tells an untouched template page from one written on.
    var hasStrokes: Bool { get }
    /// Zooms to this many times the width that fits (1 fits the page to the box).
    func zoom(to relative: CGFloat)
    /// Moves every stroke by this much, in the format's units (room was added above or to the left).
    func shift(dx: Double, dy: Double)
    /// A finger on the page or the page still sliding: a save waits, so moving it never catches a freeze.
    var pageMoving: Bool { get }
    /// A stroke under way (lane w1-ink): the Pencil or a finger writing on the iPad, a mouse or trackpad drag
    /// held on the Mac. The page's saves by themselves wait for it (`DrawingSaving.leafSaveWaits`).
    var strokeUnderWay: Bool { get }
    /// The lasso's strokes: recolour, duplicate, copy, cut, delete; or paste, or let go.
    func perform(_ action: DrawingController.SelectionAction)
    /// Scrolls so that this page point (in the format's units) is at the view's top left, as near
    /// as the page allows (the overview's jumps, a question opened at its place).
    func scroll(toPage point: CGPoint)
    /// What the lasso holds, in the format's units (the Question button flags it), or nil.
    func selectionBounds() -> CGRect?
    /// The free-form loop the lasso was drawn with round what it holds, in the format's units (moved
    /// with it since), or nil (a rectangle, a tap, nothing held): what the Question button marks.
    func selectionLoop() -> [CGPoint]?
    /// The stroke written last, in the format's units (Return to latest writing), or nil.
    func latestInk() -> CGRect?
    /// The Shapes tool's shapes and the Tape tool's strips on the page (DrawingShapes, DrawingTape).
    func shapes() -> [DrawingData.Shape]
    func tapes() -> [DrawingData.Tape]
    /// The page's marks changed with nothing else (a mark's kind, DrawingController.changeKind):
    /// one step in the canvas's history to undo, `before` the marks as they were.
    func marksChanged(_ before: [QuestionMark])
}

extension DrawingSurface {
    var handwritingTapView: InkBaseView? { nil }
    var pageMoving: Bool { false }
    var strokeUnderWay: Bool { false }

    func addPhotos(_ photos: [PagePhotos.Placed]) {}
    func addStrokes(_ strokes: [DrawingData.Stroke]) {}
    func marksChanged(_ before: [QuestionMark]) {}
    func scroll(toPage point: CGPoint) {}
    func selectionBounds() -> CGRect? { nil }
    func selectionLoop() -> [CGPoint]? { nil }
    func latestInk() -> CGRect? { nil }

    /// The page as it is now, everything on it, at this size and on this paper.
    func drawing(width: Int, height: Int, paper: String) -> DrawingData {
        DrawingData(width: width, height: height, paper: paper, strokes: strokes(), texts: texts(), shapes: shapes(), tapes: tapes())
    }
}

@MainActor
@Observable
final class DrawingController {
    var leafReplacements: [String: [String]] = [:]
    @ObservationIgnored var leafBaseline: [WritingElement] = []
    /// The request as the leaf's last save left it, for the box in the moment after it parks or closes (`DrawingSheet.request`).
    @ObservationIgnored var savedRequest: AppModel.DrawingRequest?
    @ObservationIgnored let leafHistory = LeafWritingHistory()
    @ObservationIgnored var usesLeafHistory = false
    /// PencilKit's immutable path creation identities, captured without converting ink in its delegate.
    @ObservationIgnored var leafNativeStrokeKeys: [String] = []
    /// Stable identifier for restoring scroll position and relative zoom across reopens of the same page.
    @ObservationIgnored var pageViewportKey: String?
    /// The box's page is a journal day's (lane journal; set as the box opens, from `DrawingRequest.journal`):
    /// a passage added from the Bible lands under Scripture while that spot is empty, and a page with no
    /// remembered view opens at its latest writing. False on a sermon's, a note's and a board's page,
    /// which keep their placement and their opening exactly. Observed: the Mac's FASTER stage dropdowns
    /// (`FasterStagesInPage`) show once it is set, which is after the page's first drawing.
    var journalPage = false
    /// The FASTER stage whose behaviours are open over a journal day's page (`FasterStageLayer`): one at a
    /// time, never saved. The iPad's canvas sets it from a finger's tap on a stage's button.
    var fasterOpen: Int?
    @ObservationIgnored private var nativeLeafVersions: [String: WritingElement] = [:]

    /// Persisted element bodies are authoritative. Native conversion is a display detail, never
    /// permission to mutate an immutable element while keeping its ID.
    var canvasLeafBaseline: [WritingElement] { leafBaseline }

    func leafSnapshot(_ drawing: DrawingData, kinds: [String] = LeafWritingHistory.kinds) -> LeafCanvasSnapshot? {
        guard baseline != nil || !leafBaseline.isEmpty else { return nil }
        var snapshot = leafHistory.capture(drawing, baseline: canvasLeafBaseline, kinds: kinds)
        let preservesPreparedAfter = leafHistory.isPreparedBefore(snapshot)
        if kinds.contains("stroke"), drawing.strokes.count == leafNativeStrokeKeys.count, !leafNativeStrokeKeys.isEmpty {
            var occurrence: [String: Int] = [:], index = 0
            for i in snapshot.elements.indices where snapshot.elements[i].kind == "stroke" {
                let e = snapshot.elements[i]
                let token = leafHistory.scope + "|" + leafNativeStrokeKeys[index] + "|" + e.body
                let n = occurrence[token, default: 0]; occurrence[token] = n + 1; index += 1
                let key = token + "|" + String(n)
                if var old = nativeLeafVersions[key] { old.id = leafHistory.resolvedID(old.id); snapshot.elements[i] = old; nativeLeafVersions[key] = old }
                else { nativeLeafVersions[key] = e }
            }
            if !preservesPreparedAfter { leafHistory.reconcileNative(snapshot) }
        }
        if kinds == LeafWritingHistory.kinds && !preservesPreparedAfter { leafHistory.endTransition() }
        return snapshot
    }

    func leafObjectsRestored(from before: DrawingData, to after: DrawingData, snapshot: LeafCanvasSnapshot? = nil) {
        if let snapshot { leafHistory.restore(snapshot) }
        // UIKit's registered callbacks restore partial snapshots; this full-page call only
        // reconciles their combined result. It never creates backward replacement ancestry.
        _ = leafSnapshot(after)
    }

    func leafObjectsEdited(from before: DrawingData, to after: DrawingData, snapshot: LeafCanvasSnapshot? = nil) {
        guard let old = snapshot ?? leafSnapshot(before) else { return }
        leafHistory.edited(old, to: after)
        updateLeafReplacements(after)
    }

    func leafHandwritingConverted(from before: DrawingData, strokes: [Int], to text: DrawingData.Text, snapshot: LeafCanvasSnapshot? = nil) {
        guard let old = snapshot ?? leafSnapshot(before) else { return }
        leafHistory.converted(old, drawing: before, strokes: strokes, text: text)
        var after = before; let gone = Set(strokes)
        after.strokes = before.strokes.enumerated().filter { !gone.contains($0.offset) }.map(\.element); after.texts.append(text)
        updateLeafReplacements(after)
    }

    private func updateLeafReplacements(_ drawing: DrawingData) {
        let saved = Set(leafBaseline.map(\.id))
        func roots(_ id: String, _ seen: Set<String> = []) -> [String] {
            if saved.contains(id) { return [id] }
            guard !seen.contains(id) else { return [] }
            return (leafHistory.replacements[id] ?? []).flatMap { roots($0, seen.union([id])) }
        }
        let normalized = LeafWritingHistory.normalized(drawing), raw = WritingLeaves.elements(drawing)
        for (i, element) in leafHistory.current.enumerated() {
            let ids = Array(Set((leafHistory.replacements[element.id] ?? []).flatMap { roots($0) })).sorted()
            guard !ids.isEmpty else { continue }
            for body in [element.body, WritingLeaves.canvasBody(element), normalized.indices.contains(i) ? normalized[i].body : element.body, raw.indices.contains(i) ? raw[i].body : element.body] {
                leafReplacements[body] = ids
            }
        }
    }

    @ObservationIgnored var pageWidth = 1000
    @ObservationIgnored var pageHeight = 1000
    @ObservationIgnored var pagePaper = "plain"
    weak var surface: DrawingSurface?
    /// Bumped by the canvas after each change, so the buttons update.
    var changes = 0
    var finishForNoPassage = 0
    var finishForSermonScroll = 0
    /// The request this box's canvas belongs to (lane leaf-tabs), set as the box appears. The model's savers
    /// read a canvas only for the request that is open: a tab's box that parked a moment ago is still built.
    @ObservationIgnored var requestID: UUID?
    /// That request is a study board's (set with `requestID`): the board's view reads its box's canvas through
    /// `AppModel.activeDrawing` as it did before leaves had tabs, so the model doesn't let it go early.
    @ObservationIgnored var requestOnBoard = false
    /// When a leaf's page first differed from what's in the study (DrawingSheet's capped pause).
    @ObservationIgnored var leafUnsavedSince: Date?
    var pencilSeen = false
    /// Points per unit of the shared format (1000 units fit the box at 100%), for size previews.
    @ObservationIgnored var scale: CGFloat = 1
    /// The zoom, as a multiple of the width that fits (shown as a percentage, 100% fitting).
    var zoom: CGFloat = 1
    static let zoomRange: ClosedRange<CGFloat> = 0.5...5
    /// How far the box zooms for a page this wide: out until the whole width shows, and never less
    /// far than half the usual page.
    static func zoomRange(width: Int) -> ClosedRange<CGFloat> {
        min(zoomRange.lowerBound, CGFloat(DrawingFormat.width) / CGFloat(max(width, 1)))...zoomRange.upperBound
    }
    /// On the study board (lane study-board-zones): the page width that fills the canvas, a zone's own
    /// width, so the canvas shows the zone at the board's zoom and never zooms by itself. Nil: the usual
    /// 1000 units fill the box at 100%.
    var boardFit: Double?
    /// The open area of a study board (Book notes): the canvas has no paper or desk, so the board's
    /// zones and cards show under the ink.
    var boardSeeThrough = false
    /// The pen in hand, for the study board's first stroke in another zone (lane study-board-zones): written with
    /// these tools, as the box would have.
    @ObservationIgnored var penTools: DrawingTools?
    /// On the study board: the part of the canvas (in its own points from its top left) that shows on the board,
    /// under the box's bars and inside the board's view. A zone runs past the board's edges with its canvas;
    /// a touch on the canvas outside this part isn't the canvas's (it was the bars' Done, the toolbar's Set Up
    /// Zones: the massive board's UI test). Nil off the board.
    @ObservationIgnored var boardCanvasClip: CGRect?
    /// On the study board, writing in a zone: a finger's drag on the zone's canvas (where fingers don't write, or
    /// two fingers where they do) pans the board, as a finger scrolls a sermon's page (lane board-fill-pan). The
    /// drag so far in screen points, and true when it lifts. Nil off the board and in Book notes, whose canvas
    /// scrolls by itself.
    @ObservationIgnored var boardPanBy: ((CGSize, Bool) -> Void)?
    /// On the study board, writing in Book notes: a finger's tap on the canvas that meant nothing else there, at a
    /// page point (the board's own units), sets the landing point (lane board-add-verses). Nil anywhere else.
    @ObservationIgnored var boardTapped: ((CGPoint) -> Void)?
    /// On the study board, writing in Book notes with fingers that scroll (lane board-finger-cards, decision 265): the
    /// card or grip under a point in the canvas's host (the board's view points), and a finger's drag of it so far in
    /// screen points, written once when it ends. Book notes only: nil in a zone (its paper hides the cards; a card in
    /// another zone is the catchers') and off the board.
    @ObservationIgnored var boardCardAt: ((CGPoint) -> BoardCardTouch.Hit?)?
    @ObservationIgnored var boardCardDragged: ((BoardCardTouch.Hit, CGSize, BoardCardTouch.Phase) -> Void)?
    /// Puts back a card a finger holds through another zone's catcher (the board's); and through the canvas (the
    /// canvas's own recognizer). Both from `cancelHeldCard`.
    @ObservationIgnored var boardCardCancel: (() -> Void)?
    @ObservationIgnored var cardGestureCancel: (() -> Void)?
    /// The Pencil lifted from the canvas (or the system took it), a turn later: a finger's stroke on a zone set aside while
    /// it wrote is kept now (`AppModel.keepBoardStrokesAside`).
    @ObservationIgnored var boardPencilLifted: (() -> Void)?
    /// The Pencil clock: when Apple Pencil last touched down, moved or lifted on the board (any tool, on the canvas or
    /// a catcher), in the touches' own time (system uptime), and whether it hovers now. No finger takes a card within
    /// `BoardCardTouch.pencilQuiet` of it, or while it hovers anywhere over the board (`BoardPencilHover`).
    @ObservationIgnored var lastPencilAt: TimeInterval?
    /// The last finger's contact size seen by a card route, for the board's UI tests (WOL_BOARD_SUMMARY).
    @ObservationIgnored var lastFingerRadius: CGFloat = 0
    #if DEBUG
    /// What the card recognizer saw last (the board's summary): its touch-down, the rule, its begin.
    @MainActor static var cardTrace = ""
    #endif

    /// The Pencil touched down: a card a finger holds goes back, on both routes, unwritten.
    func cancelHeldCard() {
        cardGestureCancel?()
        boardCardCancel?()
    }
    /// Asks for a taller page when writing reaches its foot (DrawingFormat.room).
    @ObservationIgnored var grow: ((Int) -> Void)?
    /// What Insert does (used by the debug scene to press it).
    @ObservationIgnored var insert: (() -> Void)?
    /// Apple Pencil's double-tap and squeeze, as the iPad's settings ask (Settings › Apple Pencil).
    @ObservationIgnored var pencil: ((PencilAction) -> Void)?
    /// How many strokes the lasso holds; the toolbar shows what can be done with them.
    var selected = 0
    /// A lasso move under way (from the lift to the put-down): the box's saves by itself wait for it
    /// (lane S2 step 2). Not watched by any view.
    @ObservationIgnored var lassoMoving = false
    /// The lasso's copies (in the shared format), for Paste in any drawing box while the app runs.
    static var clipboard: [DrawingData.Stroke] = []
    static var clipboardTexts: [DrawingData.Text] = []
    static var clipboardShapes: [DrawingData.Shape] = []
    static var clipboardTapes: [DrawingData.Tape] = []
    /// Everything the lasso copied.
    static var clipboardTotal: Int { clipboard.count + clipboardTexts.count + clipboardShapes.count + clipboardTapes.count }
    /// Tapes revealed in the box now (a tap, or Reveal All): not saved, and gone when the box closes.
    var revealedTapes = 0
    /// The system pasteboard's change count when the lasso copied: a copy made since (a verse from
    /// the chapter, words from another app) is what Paste then takes.
    static var clipboardChange = -1
    var clipboardCount = DrawingController.clipboardTotal
    /// Told what was pasted onto the page, however it was pasted (the toolbar, the page's menu, ⌘V).
    @ObservationIgnored var pasted: ((String) -> Void)?
    /// Told how many photos were put on the page (Add Photo, PagePhotos.swift).
    @ObservationIgnored var photosAdded: ((Int) -> Void)?
    /// The iPad's Zoom Window is open.
    var zoomWindow = false
    /// The iPad's ruler (PencilKit's) is on the page. Not kept: each box opens without it.
    var ruler = false
    /// The laser pointer's dot or trail (PenGestures.swift): shown over the page, never saved.
    let laser = LaserPointer()
    /// Circle to Lasso took up the lasso from this pen: once what it chose is let go, the pen comes
    /// back (PenGestureViews.swift), as GoodNotes keeps the pen in hand.
    @ObservationIgnored var returnTool: DrawingTools.Mode?
    /// Bumped each time Scribble to Erase or Circle to Lasso acts (the box explains them the first time).
    var gestureDone = 0
    /// Debug builds: the canvas's frames, for WOL_DRAWING_DUMP.
    @ObservationIgnored var debugInfo = ""
    /// The strokes as the canvas first loaded them (an edited drawing's, or none), in the shared
    /// format: anything else means there is ink to keep (Cancel asks; a checkpoint is written).
    @ObservationIgnored var baseline: [DrawingData.Stroke]?
    /// The pasted words as the canvas first loaded them.
    @ObservationIgnored var baselineTexts: [DrawingData.Text]?
    /// The shapes and tapes as the canvas first loaded them (or last saved).
    @ObservationIgnored var baselineShapes: [DrawingData.Shape]?
    @ObservationIgnored var baselineTapes: [DrawingData.Tape]?

    /// Whether this drawing differs from what the box opened with (or last saved): other strokes,
    /// pasted words, shapes or tape, or another page size or paper. An edited drawing's strokes are
    /// compared after their own round trip through the canvas, so opening and closing one unchanged
    /// never counts.
    func modified(_ now: DrawingData, from initial: DrawingData?) -> Bool {
        TimingWork.span(.inkCompare) {
            Self.modified(now, from: initial, baseline: baseline, baselineTexts: baselineTexts, baselineShapes: baselineShapes,
                          baselineTapes: baselineTapes) || questionsChanged
        }
    }

    /// The same, from anywhere (the recovery copy works it out off the main thread).
    nonisolated static func modified(_ now: DrawingData, from initial: DrawingData?, baseline: [DrawingData.Stroke]?,
                                     baselineTexts: [DrawingData.Text]?, baselineShapes: [DrawingData.Shape]? = nil,
                                     baselineTapes: [DrawingData.Tape]? = nil) -> Bool {
        if let initial, initial.width != now.width || initial.height != now.height || initial.paper != now.paper { return true }
        return now.strokes != (baseline ?? initial?.strokes ?? []) || now.texts != (baselineTexts ?? initial?.texts ?? [])
            || now.shapes != (baselineShapes ?? initial?.shapes ?? []) || now.tapes != (baselineTapes ?? initial?.tapes ?? [])
    }

    // MARK: Saving (DrawingSaving.swift)

    /// Where the ink is kept, for the status beside the note's verse.
    var saving = DrawingSaveState()
    /// `changes` when the page was last compared with the study (a recovery copy, or a Save): any
    /// change since means the page may hold ink that isn't saved. Nil until the first comparison.
    var changesChecked: Int?
    /// The page changed since it was last compared.
    var writing: Bool { changesChecked.map { $0 != changes } ?? false }

    // MARK: Lane w1-ink: what's shown takes the last comparison

    /// The page's last comparison with what the study holds, and `changes` when it was made: a lift's save or a
    /// recovery copy (both off the main thread), an action's exact comparison, a save, or the canvas loading (the
    /// page as loaded is its own baseline). Nil until the canvas has loaded.
    struct InkCheck: Equatable {
        var changes: Int
        var differs: Bool
    }
    var inkChecked: InkCheck?

    /// Whether the page shows ink not in the study, for what's shown only (Done or Close, the save status): the
    /// last comparison while nothing has changed since, "writing" (ink to keep) once anything has. Never converts
    /// or compares the page, so the box's body can ask it at every stroke ("I write and it adds it like 3-4 second
    /// later", 2026-11-05). Every decision that acts (Done, Save, the autosave, a window closing) compares the
    /// whole page again: a stale answer here can't drop or skip ink.
    func shownInkDiffers(width: Int, height: Int, paper: String, initial: DrawingData?) -> Bool {
        if questionsChanged { return true }
        if let initial, initial.width != width || initial.height != height || initial.paper != paper { return true }
        guard let inkChecked else { return false }
        return inkChecked.changes != changes || inkChecked.differs
    }

    /// Records a comparison made for `changes` (an older one than the last recorded is let go).
    func checkedInk(_ differs: Bool, at changesAt: Int) {
        if let inkChecked, inkChecked.changes > changesAt { return }
        let now = InkCheck(changes: changesAt, differs: differs)
        if inkChecked != now { inkChecked = now }
    }
    /// Bumped by Save and by closing the box: a recovery copy worked out before then is dropped
    /// rather than written over the newer state (or left behind after the box closed).
    @ObservationIgnored var generation = 0
    /// Recovery copies in the order they were begun, so one that finished late never replaces a newer one.
    @ObservationIgnored var copiesBegun = 0
    @ObservationIgnored var copyWritten = 0

    /// After Save: the page as saved is the new baseline, and it's in the study.
    func saved(_ data: DrawingData, at now: Date = .now) {
        if usesLeafHistory || !leafBaseline.isEmpty || !leafHistory.pendingRemovals.isEmpty || !leafHistory.ownedRemovals.isEmpty {
            leafHistory.saved(leafBaseline, drawing: data)
        }
        generation += 1
        baseline = data.strokes
        baselineTexts = data.texts
        baselineShapes = data.shapes
        baselineTapes = data.tapes
        questionsBaseline = questions
        questionsNeedingComparison = []
        saving.savedAt = now
        saving.inStudy = true
        saving.recoveryAt = nil
        saving.problem = nil
        changesChecked = changes
        checkedInk(false, at: changes)  // w1-ink: the page as saved is what the study holds
    }

    enum SelectionAction: Equatable {
        case recolor(String), duplicate, copy, cut, delete, paste, deselect
        /// The Object Menu's: a change to the chosen text boxes' style; Front (over the ink) and
        /// Back; Lock and Unlock; Edit Text (the one chosen box).
        case restyle(TextChange), front, back, lock, unlock, editText
        /// The lasso's Resize (GoodNotes' transform icon): the corners and Rotate show, or go.
        case transform
        /// More › Paste: what was copied (words, or the lasso's copies).
        case pasteClipboard
        /// The chosen shapes' fill (nil: none) or outline width (DrawingShapes).
        case shapeFill(String?), shapeWidth(Double)
        /// The Tape tool's Reveal All / Hide All (this page, for now, not saved) and Remove All Tape.
        case revealTape(Bool), removeAllTape
        /// GoodNotes' Take Screenshot and Convert to Text (SelectionTools.swift): the canvas hands
        /// what's chosen to `screenshot` or `convert`; the convert sheet's Convert then puts this text
        /// box in place of the chosen handwriting, as one step to undo.
        case screenshot, convertToText
        case replaceHandwriting(DrawingData.Text)
        /// More › Turn pasted verses into cards (true) or back into plain text (false), and a card's
        /// fold (VerseCards.swift): only the boxes' flags change, as one step to undo.
        case verseCards(Bool), foldCard(Int)
        /// Crop (PhotoCrop.swift): the canvas hands the one chosen photo's box to `cropPhoto`; the
        /// sheet's Crop then gives it a crop (nil: the whole photo again), only if the box at `index`
        /// is still exactly `was`, as one step to undo.
        case cropPhoto
        case setCrop(index: Int, was: DrawingData.Text, crop: [Double]?)
    }

    /// A card's reference tapped on the page (VerseCards.Tap): the box shows the passage.
    @ObservationIgnored var openPassage: ((Daily.Passage) -> Void)?

    /// One change to a text box's look, from the Object Menu or the Text tool's menu.
    enum TextChange: Equatable {
        case color(String), size(Double), font(String), bold(Bool), italic(Bool), underline(Bool), strike(Bool)
        case align(String), spacing(Double), list(String), fill(String?), border(String?), shadow(Bool)
        case borderWidth(Double), radius(Double), padding(Double)
        /// One of Textbox Style's presets (TextStyle.presets).
        case preset(Int)

        func apply(to style: inout TextStyle) {
            switch self {
            case .color(let v): style.color = v
            case .size(let v): style.size = min(DrawingFormat.textSizes.upperBound, max(DrawingFormat.textSizes.lowerBound, DrawingFormat.round1(v)))
            case .font(let v): style.font = v
            case .bold(let v): style.bold = v
            case .italic(let v): style.italic = v
            case .underline(let v): style.underline = v
            case .strike(let v): style.strike = v
            case .align(let v): style.align = v
            case .spacing(let v): style.spacing = min(DrawingFormat.textSpacings.upperBound, max(DrawingFormat.textSpacings.lowerBound, (v * 100).rounded() / 100))
            case .list(let v): style.list = v
            case .fill(let v): style.fill = v
            case .border(let v): style.border = v
            case .shadow(let v): style.shadow = v
            case .borderWidth(let v): style.borderWidth = min(DrawingFormat.textBorders.upperBound, max(0, DrawingFormat.round1(v)))
            case .radius(let v): style.radius = min(DrawingFormat.textRadii.upperBound, max(0, DrawingFormat.round1(v)))
            case .padding(let v): style.padding = min(DrawingFormat.textPaddings.upperBound, max(0, DrawingFormat.round1(v)))
            case .preset(let i): if TextStyle.presets.indices.contains(i) { style.apply(TextStyle.presets[i]) }
            }
        }

        func apply(to t: inout DrawingData.Text) {
            var style = TextStyle(t)
            apply(to: &style)
            style.apply(to: &t)
            // A numbered verse the menu leaves plain (None, or its fill and outline colour taken off)
            // stays plain for good: an outline colour with no width, so black words later don't make
            // it a verse box from before again (VerseBoxLook.plainMark; Codex, lane verse-boxes-old).
            if t.verseNumber, t.fill == nil, t.border == nil, t.borderWidth == 0 { t.border = VerseBoxLook.plainMark }
        }
    }

    /// What is chosen on the page, for the Object Menu above it (nil while nothing is, or while it
    /// is being dragged): where it is in the canvas's view, and what it holds.
    var menu: ObjectMenu?

    struct ObjectMenu: Equatable {
        /// The chosen things' box, in the canvas view's points.
        var rect: CGRect
        var strokes: Int
        var texts: Int
        /// The first chosen text box's style, when there are text boxes.
        var style: TextStyle?
        var locked = false
        var front = false
        /// A text box's words are being typed.
        var editing = false
        /// Chosen with the lasso (a loop), not a tap: GoodNotes' lasso menu, with Resize.
        var lasso = false
        /// The lasso's Resize is on: corners scale, Rotate turns.
        var transforming = false
        /// Shapes and tapes chosen, and the first shape's fill and outline width (its Fill and Width).
        var shapes = 0
        var tapes = 0
        var shapeFill: String?
        var shapeWidth: Double?
        /// Of `texts`, the photos (PagePhotos.swift): no words, so no Edit Text or word styles; `style`
        /// is the first box with words.
        var photos = 0
        /// The boxes chosen that hold words.
        var wordBoxes: Int { texts - photos }
        /// One photo is chosen alone, unlocked, and its picture is on this device: Crop shows.
        var photoReady = false
    }

    /// Asks the box to change tool (choosing a text box with a finger takes up the lasso, as in
    /// GoodNotes; making one with the Text tool goes back to the lasso unless the tool is pinned).
    @ObservationIgnored var chooseTool: ((DrawingTools.Mode) -> Void)?
    /// A text box's words are being typed: the box's own keys (Delete, ⌘C, ⌘V…) are the typing's then.
    var typing = false
    /// Save as Default from the Object Menu (the drawing box keeps the style for the Text tool too).
    @ObservationIgnored var saveTextDefault: ((TextStyle) -> Void)?
    /// Take Screenshot: what's chosen (its strokes and text boxes, in the format), for the picture.
    @ObservationIgnored var screenshot: ((DrawingData) -> Void)?
    /// Convert to Text: what's chosen, for its handwriting to be read.
    @ObservationIgnored var convert: ((DrawingData) -> Void)?
    /// Crop: the chosen photo's box and where it is, for the Crop Photo sheet (PhotoCropSheet.swift).
    @ObservationIgnored var cropPhoto: ((PhotoCrop.Job) -> Void)?
    /// The eraser lifted off the page (GoodNotes' Auto-deselect goes back to the tool before it).
    @ObservationIgnored var erased: (() -> Void)?

    enum PencilAction: Equatable {
        case toggleEraser, previousTool, showColors, showSizes
        /// Apple Pencil Pro's squeeze: the tools beside the Pencil, at this point on the canvas.
        case palette(CGPoint?)
    }

    // MARK: Questions, prayers and actions (Model/Questions.swift; the walkthrough's ideas 22, 34, 60; decision 81)

    /// The questions, prayers and actions marked on this page: the box's own (and the recovery
    /// copy's) until Save puts them in the study with the drawing (AppModel.questionsSaved).
    var questions: [QuestionMark] = []
    /// What the box opened with, or last saved: anything else is a change to keep.
    @ObservationIgnored var questionsBaseline: [QuestionMark] = []
    @ObservationIgnored var questionsNeedingComparison: Set<String> = []
    /// The Question (or Prayer, or Action) button was pressed: the next touch on the page (a tap,
    /// or a loop drawn round the writing) marks where. Nothing else changes: the pen in hand stays
    /// in hand.
    var placingQuestion = false
    /// What that next mark will be: a question, a prayer or an action.
    var placingPurpose: QuestionPurpose = .question
    var questionsChanged: Bool { questions != questionsBaseline }
    /// Told the words read from the ink a mark holds (AppModel.questionWordsRead gives them to the
    /// study's flag when it was saved before they came).
    @ObservationIgnored var wordsRead: ((String, String) -> Void)?
    @ObservationIgnored var readingRead: ((String, MarkReading.Result, QuestionMark, MarkLabel.Lease?, Bool) -> MarkLabel.Delivery)?
    @ObservationIgnored var wordsCorrected: ((QuestionMark, String, MarkLabel.Lease?) -> MarkLabel.Delivery)?
    var savedMarkLeases: [String: MarkLabel.Lease] = [:]
    @ObservationIgnored var savedDrawingUID: String?
    /// Snapshot immutable data on the context owner before doing comparisons on the worker.
    @ObservationIgnored var savedDrawingSnapshot: ((String) -> DrawingData?)?
    @ObservationIgnored private var localReadingIDs: Set<String> = []
    @ObservationIgnored var markVocabulary: [String] = MarkReading.vocabulary([])
    /// Per-controller injection avoids a global recognizer shared by unrelated tests.
    @ObservationIgnored var markRecognizer: ((DrawingData) -> MarkReading.Result)?
    @ObservationIgnored private var markReads: [String: UUID] = [:]
    @ObservationIgnored private var markReadSources: [String: MarkLabel.Lease] = [:]
    @ObservationIgnored private var markReadSavedInk: [String: DrawingData] = [:]
    func isReading(_ id: String) -> Bool { markReads[id] != nil }

    func addQuestion(_ mark: QuestionMark) {
        guard questions.count < Questions.mostPerDrawing else { return }
        questions.append(mark)
        placingQuestion = false
        changes += 1
    }

    /// Question, Prayer or Action pressed (QuestionButton): with the lasso holding something, it's
    /// marked at once and its words read; otherwise the next touch on the page marks where. The
    /// same button again stops; another one switches to it.
    func ask(_ purpose: QuestionPurpose, page: CGSize) {
        if !placingQuestion, flagSelection(purpose, page: page) { return }
        if placingQuestion, placingPurpose != purpose {
            placingPurpose = purpose
            return
        }
        placingPurpose = purpose
        placingQuestion.toggle()
    }

    /// Marks what the lasso holds as a question, a prayer or an action (the Question, Prayer and
    /// Action buttons, the lasso's bar and its Object Menu), lets it go, and reads its
    /// handwriting's words for the lists: marked with the loop the lasso was drawn with (a
    /// rectangle's, or a tap's, with the box round what it holds). False when it holds nothing.
    @discardableResult
    func flagSelection(_ purpose: QuestionPurpose, page: CGSize) -> Bool {
        guard let surface, let held = surface.selectionBounds(), !held.isNull, held.width > 0 else { return false }
        let drawn = surface.selectionLoop()
        // What the lasso holds, in the format's units, as both canvases hand it to Convert to Text
        // (at once, through `convert`): borrowed for a moment, so the words are read without the
        // Convert sheet and from exactly what was chosen.
        var chosen: DrawingData?
        let convert = self.convert
        self.convert = { chosen = $0 }
        surface.perform(.convertToText)
        self.convert = convert
        let loop = drawn.map { Questions.keptOnPage(Questions.thinned($0), page: page) } ?? []
        let mark = loop.count >= 3
            ? QuestionMark(rect: Questions.clamped(Questions.bounds(loop), page: page), purpose: purpose, outline: Questions.flat(loop))
            : QuestionMark(rect: Questions.clamped(held.insetBy(dx: -10, dy: -10), page: page), purpose: purpose)
        addQuestion(mark)
        surface.perform(.deselect)
        if let chosen { readWords(for: mark.id) { chosen } }
        return true
    }

    /// The words in a loop (or a box) drawn round writing after Question, Prayer or Action (a
    /// tapped spot marks a place, not words): the pen strokes mostly inside it, read as
    /// `readWords` reads them.
    func readWords(in mark: QuestionMark, page: CGSize) {
        guard let surface else { return }
        let make = surface.strokeSnapshot()
        let texts = surface.texts()
        readWords(for: mark.id) {
            DrawingData(width: Int(page.width), height: Int(page.height), paper: "plain", strokes: make(), texts: texts)
        }
    }

    /// Reads immutable selected ink on the worker. Only machine/untouched labels can change,
    /// and stale ink/label results are discarded. The result has one revision in the box and
    /// synced flag; late results still reach a page saved and closed without further edits.
    func readWords(for id: String, of selection: @escaping () -> DrawingData) {
        guard let expected = questions.first(where: { $0.id == id }),
              MarkLabel.canRead(label: expected.label, origin: expected.labelOrigin) else { return }
        let originalSource = savedMarkLeases[id]
        if let source = originalSource { guard source.drawingUID == savedDrawingUID else { return } }
        let savedInk = originalSource.flatMap { (source: MarkLabel.Lease) -> DrawingData? in savedDrawingSnapshot?(source.drawingUID) }
        let token = UUID(), beganAt = changes
        markReads[id] = token
        markReadSources[id] = savedMarkLeases[id]
        markReadSavedInk[id] = nil
        let vocabulary = markVocabulary, recognizer = markRecognizer
        Task { [weak self] in
            // Keep the controller until its callback: a Save-and-close can finish before OCR.
            guard let self else { return }
            let (result, input, originallyMatched) = await Task.detached(priority: .userInitiated) {
                let page = selection(), ink = MarkReading.region(page, mark: expected)
                // Compare using the immutable drawing format's save precision, before clipping:
                // otherwise harmless coordinate/pressure rounding would always look like new ink.
                let sourceInk = (try? DrawingFormat.checked(page)).map { (canonical: DrawingData) -> DrawingData in MarkReading.region(canonical, mark: expected) }
                let result: MarkReading.Result
                if let recognizer { result = recognizer(ink) }
                else { result = await MarkReadingWorker.shared.read({ ink }, vocabulary: vocabulary) }
                let matched: Bool
                if let savedInk, let source = originalSource, let sourceInk {
                    let savedRegion = MarkReading.region(savedInk, mark: source.mark)
                    matched = expected.rect == source.mark.rect && expected.outline == source.mark.outline
                        && expected.purpose == source.mark.purpose && sourceInk.strokes == savedRegion.strokes && sourceInk.texts == savedRegion.texts
                } else { matched = false }
                return (result, sourceInk, matched)
            }.value
            guard markReads[id] == token else { return }
            let leased = markReadSources[id]
            var matchesSavedInk = originallyMatched
            // An own save is allowed to move the source only when it saved this exact marked
            // ink/text. Do this potentially large comparison on a worker too.
            if let saved = markReadSavedInk[id] {
                let sameInk = await Task.detached(priority: .userInitiated) {
                    guard let input, let canonical = try? DrawingFormat.checked(saved) else { return false }
                    let savedRegion = MarkReading.region(canonical, mark: expected)
                    return input.strokes == savedRegion.strokes && input.texts == savedRegion.texts
                }.value
                guard markReads[id] == token else { return }
                guard sameInk, markReadSources[id] == leased else {
                    markReads[id] = nil; markReadSources[id] = nil; markReadSavedInk[id] = nil
                    return
                }
                matchesSavedInk = expected.rect == leased?.mark.rect && expected.outline == leased?.mark.outline
                    && expected.purpose == leased?.mark.purpose
            }
            markReads[id] = nil
            let source = markReadSources.removeValue(forKey: id)
            markReadSavedInk[id] = nil
            guard changes == beganAt, !result.text.isEmpty,
                  let current = questions.first(where: { $0.id == id }), MarkLabel.sameLabel(current, expected) else { return }
            let delivery = readingRead?(id, result, expected, source, matchesSavedInk)
                ?? MarkLabel.Delivery(accepted: true, mark: MarkLabel.applying(result, to: current, revision: result.revision), lease: nil)
            if let read = delivery.mark { receiveReading(read, expected: expected, updateBaseline: !delivery.localOnly) }
            if let lease = delivery.lease { savedMarkLeases[id] = lease }
            if delivery.accepted, delivery.localOnly { localReadingIDs.insert(id) }
            else { localReadingIDs.remove(id) }
            if delivery.accepted, !delivery.localOnly { wordsRead?(id, result.text) }
        }
    }

    /// Words read for a mark on this page, unless it has some. One saved already has them in its
    /// baseline too, as the study's flag takes them by itself (AppModel.questionWordsRead): they
    /// aren't a change to save.
    func labelMark(_ id: String, _ words: String) {
        guard let current = questions.first(where: { $0.id == id }), current.label.isEmpty,
              MarkLabel.canRead(label: current.label, origin: current.labelOrigin) else { return }
        let result = MarkReading.Result(raw: words, text: words)
        receiveReading(MarkLabel.applying(result, to: current, revision: result.revision), expected: current)
    }

    func receiveReading(_ read: QuestionMark, expected: QuestionMark, updateBaseline: Bool = true) {
        if let i = questions.firstIndex(where: { MarkLabel.sameLabel($0, expected) }) { questions[i] = MarkLabel.words(from: read, on: questions[i]) }
        if updateBaseline, let i = questionsBaseline.firstIndex(where: { MarkLabel.sameWords($0, expected) }) {
            questionsBaseline[i] = MarkLabel.words(from: read, on: questionsBaseline[i])
        }
    }

    @discardableResult
    func correctMark(_ observed: QuestionMark, words: String, source: MarkLabel.Lease?) -> MarkLabel.Delivery {
        guard words.count <= Questions.labelLimit, let current = questions.first(where: { $0.id == observed.id }),
              MarkLabel.sameLabel(current, observed) else {
            return .init(accepted: false, mark: questions.first(where: { $0.id == observed.id }), lease: savedMarkLeases[observed.id],
                         problem: "The mark changed. Your draft is kept; compare before saving.")
        }
        // Persist/validate BEFORE changing the controller or its baseline.
        let delivery = wordsCorrected?(observed, words, source)
            ?? .init(accepted: true, mark: MarkLabel.correcting(observed, words: words), lease: nil)
        if let mark = delivery.mark {
            if delivery.accepted, let i = questions.firstIndex(where: { $0.id == observed.id }) {
                // Keep the drawing-save baseline: a later remote correction must conflict with
                // this page's pending words rather than silently closing/clearing recovery.
                questions[i] = MarkLabel.words(from: mark, on: questions[i])
            } else { receiveReading(mark, expected: observed) }
        }
        if let lease = delivery.lease { savedMarkLeases[observed.id] = lease }
        if delivery.accepted {
            questionsNeedingComparison.remove(observed.id)
            localReadingIDs.remove(observed.id)
            markReads[observed.id] = nil; markReadSources[observed.id] = nil; markReadSavedInk[observed.id] = nil
            changes += 1
        }
        return delivery
    }

    /// Recovered machine words which differ from the original baseline were local to pending ink.
    /// They are never pushed directly to a saved flag; a successful save queues a fresh saved read.
    func restoreLocalReadings() {
        localReadingIDs = Set(questions.filter { (mark: QuestionMark) in
            mark.labelOrigin == "recognized" && questionsBaseline.contains { (before: QuestionMark) in
                before.id == mark.id && !MarkLabel.sameWords(before, mark)
            }
        }.map(\.id))
    }

    /// A successful OWN save can rebase a running read to the same ink's new immutable drawing.
    /// External relocations never use this route, so their old-source OCR is rejected.
    func adoptSavedMarks(_ leases: [String: MarkLabel.Lease], drawing: DrawingData? = nil) {
        let reread = localReadingIDs
        localReadingIDs = []
        savedMarkLeases = leases
        if let source = leases.values.first { savedDrawingUID = source.drawingUID }
        for i in questionsBaseline.indices {
            if let lease = leases[questionsBaseline[i].id] {
                questionsBaseline[i] = MarkLabel.words(from: lease.mark, on: questionsBaseline[i])
            }
        }
        for i in questions.indices {
            guard let lease = leases[questions[i].id] else { continue }
            questions[i] = MarkLabel.words(from: lease.mark, on: questions[i])
            if markReads[questions[i].id] != nil, let drawing {
                markReadSources[questions[i].id] = lease
                markReadSavedInk[questions[i].id] = drawing
            }
        }
        // Results from unsaved ink were local. After a successful save, read the immutable saved
        // ink again, rather than trusting a cache that may predate further writing or recovery.
        if let drawing {
            for id in reread where leases[id] != nil && markReads[id] == nil {
                readWords(for: id) { drawing }
            }
        }
    }

    func removeQuestion(_ id: String) {
        questions.removeAll { $0.id == id }
        changes += 1
    }

    /// Change to Prayer (or Question, or Action), from a mark's badge or the Object Menu: the same
    /// marks (their ids, words and places), now that kind, as one step to undo with the writing's
    /// (the canvas's history: the iPad's UndoManager, the Mac's own). Saved with the drawing like
    /// any change to the page's marks; the study's flag keeps its answer (recordQuestions).
    func changeKind(_ ids: [String], to purpose: QuestionPurpose) {
        let wanted = Set(ids)
        let before = questions.filter { wanted.contains($0.id) && $0.purpose != purpose }
        guard !before.isEmpty else { return }
        let changing = Set(before.map(\.id))
        questions = questions.map { m in
            guard changing.contains(m.id) else { return m }
            var changed = m
            changed.purpose = purpose
            return changed
        }
        changes += 1
        surface?.marksChanged(before)
    }

    /// The marks on what the lasso holds (their middle inside the loop it was drawn with, or the
    /// box round what it holds): what the Object Menu's Change to … switches.
    func marksChosen() -> [QuestionMark] {
        guard let surface, let held = surface.selectionBounds(), !held.isNull else { return [] }
        let loop = surface.selectionLoop() ?? []
        if loop.count >= 3 {
            let polygon = loop.map { DrawingSelection.V($0.x, $0.y) }
            return questions.filter { DrawingSelection.contains(polygon, .init($0.rect.midX, $0.rect.midY)) }
        }
        return questions.filter { held.insetBy(dx: -10, dy: -10).contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
    }

    /// Room added above or to the left: the questions move with the writing.
    func shiftQuestions(dx: Double, dy: Double) {
        guard dx != 0 || dy != 0, !questions.isEmpty else { return }
        questions = questions.map { $0.shifted(dx: dx, dy: dy) }
    }

    // MARK: Marks moved with the lasso's writing (decision 81)

    /// The marks riding along with a lasso move under way (those whose middle is inside what the
    /// lasso holds), and the move so far: QuestionLayer draws them moved, as the writing is.
    var movingMarks: Set<String> = []
    var marksMove: CGAffineTransform = .identity

    /// A move, resize or turn of the lasso's writing begins: the marks inside `loop` (the loop the
    /// lasso was drawn with, or the box round what it holds), in the format's units, go with it.
    func liftMarks(inside loop: [CGPoint]) {
        let polygon = loop.map { DrawingSelection.V($0.x, $0.y) }
        marksMove = .identity
        guard polygon.count >= 3 else { movingMarks = []; return }
        let inside = Set(questions.filter { DrawingSelection.contains(polygon, .init($0.rect.midX, $0.rect.midY)) }.map(\.id))
        if movingMarks != inside { movingMarks = inside }
    }

    /// The move so far (drawn, not kept).
    func dragMarks(_ t: CGAffineTransform) {
        guard !movingMarks.isEmpty, marksMove != t else { return }
        marksMove = t
    }

    /// The move ends as `t` (as kept on the page): the marks that went with it move for good, as
    /// one step with the writing's to undo (`undo`: the canvas's UndoManager, on the iPad; the
    /// Mac's own history keeps what comes back, the marks as they were). Nothing moved: nil.
    @discardableResult
    func putDownMarks(_ t: CGAffineTransform, page: CGSize, undo: UndoManager? = nil) -> [QuestionMark]? {
        let ids = movingMarks
        movingMarks = []
        marksMove = .identity
        guard !ids.isEmpty, t != .identity else { return nil }
        let before = questions.filter { ids.contains($0.id) }
        questions = questions.map { ids.contains($0.id) ? $0.applying(t, page: page) : $0 }
        changes += 1
        if let undo { registerMarksUndo(before, undo: undo) }
        return before
    }

    /// Puts these marks back as they were (Undo of a lasso move), and returns them as they are now,
    /// for Redo. Marks taken off the page since stay off.
    @discardableResult
    func restoreMarks(_ marks: [QuestionMark]) -> [QuestionMark] {
        let byID = Dictionary(marks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = questions.filter { byID[$0.id] != nil }
        questions = questions.map { byID[$0.id] ?? $0 }
        changes += 1
        return now
    }

    func registerMarksUndo(_ marks: [QuestionMark], undo: UndoManager) {
        undo.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                let now = target.restoreMarks(marks)
                target.registerMarksUndo(now, undo: undo)
            }
        }
    }

    // MARK: Where the page is (idea 16's overview, and opening a question at its place)

    /// The part of the page in view, in the format's units, as the canvas last reported it (bumped
    /// as it scrolls and zooms; only the overview and the question badges read it).
    var visible: CGRect = .zero
    /// Where the page's point (0, 0) is in the canvas view, and points per unit: for laying the
    /// question badges over the iPad's canvas (the Mac's sit inside its page).
    var pageOrigin: CGPoint = .zero
    var pageScale: CGFloat = 1

    // MARK: Verses added from the chapter (AppModel.addToHandwrittenPage)

    /// True while Add to note puts words on the page, so the box's line says "Added" (not "Pasted").
    @ObservationIgnored var addingVerse = false
    /// The canvas has loaded the page it opened with (its baseline is set): words added before then
    /// would be lost under the load, and counted as the page as it was.
    var loaded: Bool { surface != nil && baselineTexts != nil }

    /// Puts words at the end of the page in `style`, chosen for a drag, and scrolls to them when
    /// they land out of view (a long page, or the Mac's box opened at its top). False when the page
    /// took none (it holds as many texts as a page can).
    @discardableResult
    func addVerse(_ words: String, style: TextStyle) -> Bool {
        added { $0.addText(words, style: style) } > 0
    }

    /// Puts a passage's verses at the end of the page, as `addVerse` does words: how many of its
    /// verses the page took (fewer than all when it holds as many texts as a page can).
    @discardableResult
    func addPassage(_ passage: PagePassage, style: TextStyle) -> Int {
        added { $0.addPassage(passage, style: style) }
    }

    /// How many texts `add` put on the page, scrolled to when they land out of view.
    private func added(_ add: (DrawingSurface) -> Void) -> Int {
        guard let surface else { return 0 }
        let before = surface.texts().count
        addingVerse = true
        add(surface)
        addingVerse = false
        let count = surface.texts().count - before
        guard count > 0 else { return 0 }
        if let box = surface.selectionBounds(), let corner = Self.corner(showingAdded: box, in: visible) {
            // After the page has grown to hold them.
            Task { @MainActor [weak surface] in
                try? await Task.sleep(for: .milliseconds(150))
                surface?.scroll(toPage: corner)
            }
        }
        return count
    }

    /// Room kept between a box scrolled to and the view's left edge, in the format's units.
    nonisolated static let addedBoxMargin: CGFloat = 24

    /// Where the view's top left goes so a box just added to the page shows, or nil when all of it shows
    /// already (the page then stays where it is). Down the page: the box in the upper third of the view,
    /// as before. Across it: the view stays where it is while the box's left and right edges are in it;
    /// otherwise the box's left edge comes on screen, a little in from the view's edge (lane journal: the
    /// scroll kept the view's x, so a verse added while the view was over the right of a wide page landed
    /// out of sight to its left).
    nonisolated static func corner(showingAdded box: CGRect, in visible: CGRect) -> CGPoint? {
        guard visible.width > 0, !box.isNull, !visible.contains(box) else { return nil }
        let across = box.minX >= visible.minX && box.maxX <= visible.maxX
        let down = box.minY >= visible.minY && box.maxY <= visible.maxY
        return CGPoint(x: across ? visible.minX : max(0, box.minX - addedBoxMargin),
                       y: down ? visible.minY : max(0, box.minY - visible.height / 3))
    }

    /// Where the view's top left goes to show the latest writing: across the middle of the view, a third
    /// of the way down it (the page overview's Latest, and a journal day's page as it opens).
    nonisolated static func corner(showingLatest latest: CGRect, view: CGSize) -> CGPoint {
        CGPoint(x: max(0, latest.midX - view.width / 2), y: max(0, latest.midY - view.height / 3))
    }
}


extension DrawingController.SelectionAction {
    var replacesWriting: Bool {
        switch self {
        case .recolor, .restyle, .front, .back, .lock, .unlock, .shapeFill, .shapeWidth, .verseCards, .foldCard, .replaceHandwriting, .setCrop: true
        default: false
        }
    }
}

extension DrawingController {
    /// Exact badge frames, including a mark being dragged, in the overlay's coordinates.
    func questionBadgeFrames(page: CGSize, side: CGFloat) -> [CGRect] {
        questions.map { mark in
            let q = movingMarks.contains(mark.id) ? mark.applying(marksMove, page: page) : mark
            let point = q.badgePoint
            return CGRect(x: pageOrigin.x + point.x * pageScale - side / 2,
                          y: pageOrigin.y + point.y * pageScale - side / 2, width: side, height: side)
        }
    }
}
