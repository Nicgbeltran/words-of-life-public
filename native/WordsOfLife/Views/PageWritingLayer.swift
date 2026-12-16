import PencilKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Writing on the Bible's page (Model/PageWriting.swift; docs/written-on-the-page.md, lane 4): a layer
// inside the chapter's text view, as the ink and the glosses are, so it scrolls with the words.
// It holds the room under verses (in the text's column, in the spacing ChapterLayout opened from
// each room's saved height) and the margin lane's sections (in the column at the text's right,
// level with their first verse, stacked so none overlaps the one above). On the iPad each is a
// small PencilKit canvas the Pencil writes in (a finger in the simulator); writing in the lane
// where no section is yet makes one for that verse. The Mac shows the writing, read only.
//
// Reliability (docs/ipad-reliability.md): everything here is placed from the text's layout and the
// records' saved heights. Nothing is measured from a SwiftUI view, and no size chosen here feeds
// back into the text: the text's spacing comes from the data alone (ChapterLayout's `room`).

/// What the chapter's text view needs to show the writing: the records, the lane's column, and
/// what to do with what's written.
struct PageWritingSpec {
    /// Changes when anything shown changes (the chapter, the study's revision, the lane).
    var key: String
    var blocks: [PageWritings.Block]
    /// The lane shows: its gap after the text and its column's width.
    var lane: Bool
    var laneGap: CGFloat
    var laneWidth: CGFloat
    /// A margin at the text's left too, as wide and as far from the text (lane side-margins).
    var leftLane = false
    var lineEms: Double
    /// The Pencil writes here (iPad and iPhone); the Mac only shows it.
    var editable: Bool
    /// A finger writes here now (ScriptureInkState.fingerDrawsNow: Draw with Finger with the ink bar
    /// showing, or a debug run's stand-in Pencil).
    var fingerDraws: Bool
    /// The ink bar's Eraser (or the Pencil's double-tap): the Pencil erases here too, a whole
    /// stroke at a time, as it takes whole marks off the words.
    var erasing = false
    /// The chapter and open note this page's writing goes to (new sections are made there).
    var at: PageWritingWhere? = nil
    /// The pen in hand on the Bible (the ink bar's: one of the drawing box's, its colour and size):
    /// the margin and room write with it too, so writing on the page is the writing on the words
    /// (decision 105; until 0.81 they had a fixed fine black pen of their own).
    var pen = InkPen()
    var dark: Bool
    var onEvent: (PageWritingEvent) -> Void
    var keepTyped: ((PageWritingEvent) -> Bool)? = nil
    /// A stroke (or an eraser's go) on a room or a section, to keep now (StrokeOps; lane N1).
    var onOp: (StrokeOp) -> Void = { _ in }
    /// Where an op is (the queue's state): a stroke shown on the page until its record shows it.
    var opState: (UUID) -> StrokeOpQueue.State? = { _ in nil }
    /// Ops not yet kept (the UI tests' dump).
    var pendingOps: () -> [StrokeOp] = { [] }
    /// Writing the eraser took before it was kept (those ops), in an eraser go and pass.
    var erasePending: (Set<UUID>, UUID?, UUID?) -> Void = { _, _, _ in }
    /// The study holds this record and it isn't removed (a section made a moment ago, not yet on
    /// this spec's page).
    var recordLive: (String) -> Bool = { _ in false }
    /// Keeps every op now (the debug builds' commit hold otherwise makes them wait).
    var drain: () -> Void = {}
    var onLeaf: (LeafEvent) -> Bool = { _ in true }
    /// History's read-only permission is separate from a margin's optional destination.
    var onSermon: (String, String?) -> Void = { _, _ in }
    /// Plays a sermon's recording from a stretch's moment (its mark's ▶︎).
    var onListen: (String, Double) -> Void = { _, _ in }
    var leafTypingAllowed = true
    /// How far, in ems, the margin's sections run below the page's last line (and any room under
    /// it): blank space after the last verse only, so margin writing near the end can be scrolled
    /// to and written in, while nothing above it moves (lane bible-space).
    var onEndOverflow: (Double) -> Void = { _ in }
}

/// Where the parts go, worked out from the text's layout and the records alone (tested in
/// PageWritingTests without a window).
enum PageWritingPlacement {
    /// Writing in a canvas whose origin is `from` (in the layer), moved into one whose origin is
    /// `to`. The lane's canvas starts at the lane, so its strokes are already lane-relative across:
    /// until 0.80.1 they were moved left by the lane's x again, and margin writing kept every point
    /// at x 0, a tick at the section's edge (2026-10-16).
    static func move(from: CGPoint, to: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: from.x - to.x, y: from.y - to.y)
    }

    /// The lane's writing (its canvas's own points, the canvas at `lane` in the layer) in the points of
    /// a section's canvas at `section`: what goes into a section's canvas.
    static func moved(_ drawn: PKDrawing, lane: CGPoint, section: CGPoint) -> PKDrawing {
        drawn.transformed(using: move(from: lane, to: section))
    }

    /// The lane's writing as a section at `section` keeps it, in reference units at text size `em`.
    /// PageWritingTests checks the bounds and width of what's kept against what was drawn: a count of
    /// strokes alone passed while every point was kept at x 0 (0.77.0 to 0.80.0).
    static func laneStrokes(_ drawn: PKDrawing, lane: CGPoint, section: CGPoint, em: CGFloat) -> [DrawingData.Stroke] {
        // A section's ink stays within the old limit (lane tall-pages; PageWritings.clamped).
        PencilConversion.strokes(moved(drawn, lane: lane, section: section), width: PageWritings.canvasWidth(em: em),
                                 height: DrawingFormat.oldMaxHeight, pageWidth: DrawingFormat.maxWidth)
    }

    struct Placed: Equatable {
        var uid: String
        var frame: CGRect
    }

    /// Each margin section's frame in the lane: at its first verse's top, pushed below the one
    /// above it (and `gap`), its height its shown height plus a heading line when it has a title.
    static func sections(_ blocks: [PageWritings.Block], spans: [Int: VerseSpan], laneX: CGFloat, laneWidth: CGFloat,
                         em: CGFloat, lineHeight: CGFloat, lineEms: Double, gap: CGFloat = 4) -> [Placed] {
        let ordered = PageWritings.ordered(blocks).filter { spans[$0.start] != nil }
        let heights = ordered.map { height(of: $0, em: em, lineHeight: lineHeight, lineEms: lineEms) }
        let ys = ChapterMapLayout.stack(ordered.map { spans[$0.start]!.top }, heights: heights, gap: gap)
        return zip(ordered, zip(ys, heights)).map { b, place in
            Placed(uid: b.uid, frame: CGRect(x: laneX, y: place.0, width: laneWidth, height: place.1))
        }
    }

    /// A section's or room's height in points: folded, one line; else its typed lines, its saved
    /// height for the ink (a line at least; none for typed lines with no ink room), and a line for
    /// a section's heading (PageWritings.shownHeight, in points).
    static func height(of b: PageWritings.Block, em: CGFloat, lineHeight: CGFloat, lineEms: Double, textWidth: CGFloat? = nil) -> CGFloat {
        if b.leafUID != nil { return CGFloat(PageWritings.shownHeight(b, lineEms: Double(lineHeight / em), textWidthEms: Double((textWidth ?? 32 * em) / em))) * em }
        if b.folded && (b.place == .margin || b.leafUID != nil) { return lineHeight }
        if b.place == .room && b.leafUID == nil { return CGFloat(PageWritings.shownHeight(b, lineEms: lineEms)) * em }
        let typed = PageWritings.typedLineCount(b)
        let ink = typed > 0 && b.height <= 0 ? 0 : max(lineHeight, (CGFloat(b.height) * em).rounded())
        return CGFloat(typed) * lineHeight + ink + (b.place == .margin && !b.title.isEmpty ? lineHeight : 0)
    }

    /// The type of typed margin lines: small, and never so big that `typedPerLine` letters don't
    /// fit the lane's width (an average letter is under 0.55 of the size), so the wrapping
    /// (PageWritings.typedLines) is the data's, never the view's.
    static func typedSize(em: CGFloat, laneWidth: CGFloat) -> CGFloat {
        max(8, min(em * 0.72, (laneWidth - 6) / (CGFloat(PageWritings.typedPerLine) * 0.55)))
    }
}

/// Where writing on the page can go, as placed now (lane N1: the one canvas's strokes are sent where
/// they began, ScriptureInkLayer.route). Worked out from the writing layer's placing alone, so it's
/// tested without a window (PageRoutingTests).
struct PageWritingTargets {
    /// A room or a margin section as placed: its frame and where its ink starts (under its heading
    /// and typed lines), in the writing layer's points (the text view's).
    struct Area: Equatable {
        var uid: String
        var place: PageWritings.Place
        var start: Int
        var end: Int
        var frame: CGRect
        var inkOrigin: CGPoint
        var folded = false
        var leafUID: String? = nil
        var pageUID: String? = nil
        var drawingWidth: Double = 1000
        var leafLast = false
        /// A margin section's margin (lane side-margins).
        var side: PageWritings.Side = .right
    }
    /// Where a stroke goes: an area there now, or a new section beside a verse (its frame as the stack
    /// would place it).
    enum Destination: Equatable {
        case area(uid: String, origin: CGPoint)
        case newSection(verse: Int, origin: CGPoint, side: PageWritings.Side = .right)
        case leaf(uid: String, page: String, origin: CGPoint, drawingEm: CGFloat)
        case newLeafPage(uid: String, origin: CGPoint, drawingEm: CGFloat)
    }

    var areas: [Area]
    /// The lane's column (nil: no lane, or not written in).
    var lane: CGRect?
    /// The left margin's column (lane side-margins; nil: none).
    var leftLane: CGRect? = nil
    var spans: [Int: VerseSpan]
    var blocks: [PageWritings.Block]
    var em: CGFloat
    var lineHeight: CGFloat
    var lineEms: Double
    /// Some leeway at a region's edges, in points (a stroke's ends wander).
    static let slack: CGFloat = 3

    /// Whether a point is somewhere writing on the page takes the Pencil (a room, the lane).
    func takes(_ p: CGPoint) -> Bool {
        if let lane, lane.insetBy(dx: -Self.slack, dy: 0).contains(p) { return true }
        if let leftLane, leftLane.insetBy(dx: -Self.slack, dy: 0).contains(p) { return true }
        return areas.contains { $0.place == .room && !$0.folded && $0.frame.contains(p) }
    }

    /// Where a stroke that began at `start`, with these `bounds`, goes; nil for ink on the words.
    /// Writing never opens space (lane bible-space): no stroke makes a room. A stroke begun in the
    /// lane stays margin writing, however far it runs past the lane's outer edge; only one that
    /// leaves it on the text's side is ink on the words (a kept stroke has no negative x, and
    /// clamping would reshape it).
    func destination(start: CGPoint, bounds: CGRect) -> Destination? {
        let s = Self.slack
        // Room under a verse: begun in its ink area, inside its width, never above its ink's top
        // (below its foot is fine: the room grows).
        for a in areas where a.place == .room && !a.folded {
            let ink = CGRect(x: a.frame.minX, y: a.inkOrigin.y, width: a.frame.width, height: max(0, a.frame.maxY - a.inkOrigin.y))
            guard ink.contains(start) else { continue }
            // Leaf DrawingFormat cannot represent negative coordinates. A path outside its
            // page uses the existing ink-on-words route whole, without clamping or a failed op.
            let edge = a.leafUID == nil ? s : 0
            guard bounds.minX >= a.frame.minX - edge, bounds.maxX <= a.frame.maxX + edge, bounds.minY >= a.inkOrigin.y - edge else { return nil }
            if let uid = a.leafUID, let page = a.pageUID {
                if a.leafLast, a.frame.maxY - a.inkOrigin.y < CGFloat(LeafContinuation.limit) * a.frame.width / a.drawingWidth, start.y >= a.frame.maxY - lineHeight {
                    guard bounds.minY >= a.frame.maxY - lineHeight else { return nil }
                    return .newLeafPage(uid: uid, origin: CGPoint(x: a.frame.minX, y: a.frame.maxY - lineHeight), drawingEm: a.frame.width / 1000 * 18)
                }
                return .leaf(uid: uid, page: page, origin: a.inkOrigin, drawingEm: a.frame.width / CGFloat(a.drawingWidth) * 18)
            }
            return .area(uid: a.uid, origin: a.inkOrigin)
        }
        // Which margin it began in (lane side-margins); only that margin's sections are looked at, so a
        // stroke is never kept in the other margin's record (where its x would fall below 0).
        let side: PageWritings.Side
        let lane: CGRect
        if let right = self.lane, right.insetBy(dx: -s, dy: 0).contains(start), right.contains(CGPoint(x: right.midX, y: start.y)) {
            // May run past the outer edge; one that leaves it on the text's side is ink on the words.
            guard bounds.minX >= right.minX - s else { return nil }
            side = .right; lane = right
        } else if let left = leftLane, left.insetBy(dx: -s, dy: 0).contains(start), left.contains(CGPoint(x: left.midX, y: start.y)) {
            // The mirror: it may run past the left margin's outer edge as far as its ink origin, never
            // onto the text; else it's ink on the words, whole (never clamped).
            guard bounds.maxX <= left.maxX + s, bounds.minX >= Self.leftOrigin(left, em: em) else { return nil }
            side = .left; lane = left
        } else {
            return nil
        }
        let top = bounds.minY
        let sections = areas.filter { $0.place == .margin && !$0.folded && $0.side == side }.sorted { $0.frame.minY < $1.frame.minY }
        // The section level with it: its verse's, unless the stack pushed that one below the stroke.
        let above = sections.last { $0.frame.minY <= top + s }
        guard let verse = PageWritingPlacement.verse(at: top, spans: spans) else { return nil }
        if let covering = sections.first(where: { $0.start <= verse && verse <= $0.end }), covering.frame.minY <= top + s,
           covering.inkOrigin.y <= top + s {
            return .area(uid: covering.uid, origin: covering.inkOrigin)
        }
        if !sections.contains(where: { $0.start <= verse && verse <= $0.end }) {
            // A new section at its verse, where the stack would put it: if that's at or above the
            // stroke, there; else the section above it (which pushed it down) grows to take it.
            let new = PageWritings.Block(uid: "new", place: .margin, start: verse, end: verse, height: lineEms, side: side)
            let placed = PageWritingPlacement.sections(blocks.filter { $0.place != .margin || $0.side == side } + [new], spans: spans,
                                                       laneX: lane.minX, laneWidth: lane.width, em: em, lineHeight: lineHeight, lineEms: lineEms)
            if let frame = placed.first(where: { $0.uid == "new" })?.frame, frame.minY <= top + s {
                let x = side == .left ? Self.leftOrigin(lane, em: em) : lane.minX
                return .newSection(verse: verse, origin: CGPoint(x: x, y: frame.minY), side: side)
            }
        }
        if let above, above.inkOrigin.y <= top + s { return .area(uid: above.uid, origin: above.inkOrigin) }
        return nil
    }

    /// A left section's ink origin: `PageWritings.leftInkReach` reference units in from the left margin's
    /// text-side edge, scaled with the text, so its strokes keep their gap to the verses at any size.
    static func leftOrigin(_ leftLane: CGRect, em: CGFloat) -> CGFloat {
        leftLane.maxX - CGFloat(PageWritings.leftInkReach) * em / CGFloat(PageWritings.referenceEm)
    }
}

/// A page canvas's copy of the record it shows (a margin section, room under a verse, or the facing
/// page's room): the drawing as it loaded it, and which canvas strokes it put there from which kept
/// stroke. A save gives every stroke it still holds unchanged back exactly as kept, and its new
/// strokes in kept form, so PageWritings.merged can tell a stroke erased here, or on another canvas
/// of the same record, from one that's still there (2026-10-17: an erase on one canvas came back
/// when the other saved). Strokes it loaded are told by PencilKit's creation time, which
/// PencilConversion.pencilKit gives each stroke its own.
struct PageWritingCopy {
    /// The record's drawing as loaded (empty: nothing yet).
    private(set) var data = Data()
    private var originals: [DrawingData.Stroke] = []
    private var kept: [Key: [DrawingData.Stroke]] = [:]

    private struct Key: Hashable {
        let made: Double
        let count: Int
        init(_ stroke: PKStroke) {
            made = stroke.path.creationDate.timeIntervalSinceReferenceDate
            count = stroke.path.count
        }
    }

    /// The record's drawing at text size `em`: what the canvas shows, and its copy.
    static func load(_ data: Data, em: CGFloat) -> (drawing: PKDrawing, copy: PageWritingCopy) {
        var copy = PageWritingCopy()
        copy.data = data
        guard !data.isEmpty, let d = try? DrawingFormat.decode(data) else { return (PKDrawing(), copy) }
        let drawing = PencilConversion.pencilKit(d, width: PageWritings.canvasWidth(em: em))
        copy.originals = d.strokes
        copy.shown(drawing)
        return (drawing, copy)
    }

    /// Which canvas stroke is which kept one, from the drawing the canvas holds once it was given it
    /// (stroke for stroke; when PencilKit holds them otherwise, none is matched and every stroke is
    /// read again, as before).
    mutating func shown(_ drawing: PKDrawing) {
        kept = [:]
        guard drawing.strokes.count == originals.count else { return }
        for (stroke, original) in zip(drawing.strokes, originals) { kept[Key(stroke), default: []].append(original) }
    }

    /// How many of `drawing`'s strokes are ones it loaded and gives back exactly as kept (the iPad
    /// UI tests check a real canvas keeps PencilKit's stroke identity, which this rests on).
    func matched(_ drawing: PKDrawing) -> Int {
        var left = kept, count = 0
        for stroke in drawing.strokes where stroke.transform == .identity {
            let key = Key(stroke)
            if var same = left[key], !same.isEmpty {
                same.removeFirst()
                left[key] = same
                count += 1
            }
        }
        return count
    }

    /// The canvas's strokes in reference units at text size `em`: each it loaded and still holds,
    /// unmoved, exactly as kept; the rest (new, moved in from the lane) read from PencilKit and put
    /// in kept form, in the canvas's order.
    func strokes(_ drawing: PKDrawing, em: CGFloat) -> [DrawingData.Stroke] {
        var left = kept, out: [DrawingData.Stroke] = [], run: [PKStroke] = []
        func read() {
            guard !run.isEmpty else { return }
            out += PageWritings.asKept(PencilConversion.strokes(PKDrawing(strokes: run), width: PageWritings.canvasWidth(em: em),
                                                                height: DrawingFormat.oldMaxHeight, pageWidth: DrawingFormat.maxWidth))
            run = []
        }
        for stroke in drawing.strokes {
            let key = Key(stroke)
            if stroke.transform == .identity, var same = left[key], !same.isEmpty {
                read()
                out.append(same.removeFirst())
                left[key] = same
            } else {
                run.append(stroke)
            }
        }
        read()
        return out
    }
}

/// Something beside the text that a tap opens (the glosses' column, MarginGlosses.swift): what a
/// tap at a point of it opens, or nil. The writing lane over the glosses asks it, so a finger's
/// tap on a gloss opens the gloss while a stroke there writes (PageWritingLayer).
@MainActor
protocol MarginTapTarget: AnyObject {
    func opener(at point: CGPoint) -> (() -> Void)?
}

extension PageWritingPlacement {
    /// The glosses' views in the text view (the margin layer's), under `root`, not inside them.
    @MainActor
    static func tapTargets(in root: InkBaseView) -> [(InkBaseView, MarginTapTarget)] {
        var found: [(InkBaseView, MarginTapTarget)] = []
        var queue: [InkBaseView] = [root]
        var seen = 0
        while let view = queue.popLast(), seen < 400 {
            seen += 1
            for sub in view.subviews where !(sub is PageWritingLayer) && !sub.isHidden {
                if let target = sub as? MarginTapTarget { found.append((sub, target)) } else { queue.append(sub) }
            }
        }
        return found
    }

    /// The verse a point in the lane is level with: the last whose top is at or above it.
    static func verse(at y: CGFloat, spans: [Int: VerseSpan]) -> Int? {
        let sorted = spans.sorted { $0.key < $1.key }
        return sorted.last { $0.value.top <= y + 2 }?.key ?? sorted.first?.key
    }
}

/// The writing layer in the chapter's text view: the rooms and margin sections, each a picture of its
/// writing with its rules, heading, fold, handle and menu (lane N1: no canvas of its own; the page's
/// one canvas writes here, PageCanvas), and the strokes written on them not yet kept.
@MainActor
final class PageWritingLayer: InkBaseView {
    var geometry: () -> InkGeometry? = { nil }
    private(set) var spec: PageWritingSpec?
    private var views: [String: WritingBlockView] = [:]
    private var sermonButtons: [String: SermonMarkButton] = [:]
    private var sermonListens: [String: StretchListenButton] = [:]
    /// Waiting writing the eraser's pass under way has hidden (passEnded lets it go).
    private var hiddenInPass: Set<UUID> = []
    private var pending = false
    private var spans: [Int: VerseSpan] = [:]
    private var laneX: CGFloat = 0
    /// The left margin's column's x (lane side-margins), when it shows.
    private var leftLaneX: CGFloat?
    /// Where the lane was last placed (nil: none), and the spec's way to keep what's waiting.
    private var placedLane: CGRect?
    private var lastSpec: (drain: () -> Void, pending: () -> [StrokeOp])?
    private var placedEm: CGFloat = 18
    private var placedLineHeight: CGFloat = 27
    /// Taps on the lane that opened the gloss under them (the UI tests read it from the dump).
    private(set) var glossOpens = 0
    #if DEBUG && os(iOS)
    /// The room being sized by its handle and the lines shown (the UI tests' dump).
    var dragging: (uid: String, lines: Int)?
    #endif
    /// Strokes written on a room or a section and not yet shown by its picture: each drawn where it was
    /// written until its op is kept and the record's picture holds it (or for good, if it failed).
    private var written: [UUID: (target: String, layer: InkStrokesLayer, lane: Bool, paths: [[CGPoint]], page: String?)] = [:]
    #if os(macOS)
    /// The lane where no section is yet, on the Mac: a click there (off a gloss) types a margin line.
    private var laneTyping: LaneTyping?
    private var typing: TypingField?
    #endif
    private var foldBar: FoldBar?

    #if os(macOS)
    override var isFlipped: Bool { true }
    override init(frame: NSRect) { super.init(frame: frame) }
    /// Only its controls take clicks; the words under it are the text view's. With the Pen on (the
    /// spec editable: lane Write on the Bible) only a room's handle and ⋯ and the fold buttons do:
    /// the ink layer under the writing takes the rest and writes there, as the iPad's canvas does.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point), hit !== self else { return nil }
        guard spec?.editable == true else { return hit }
        var view: NSView? = hit
        while let here = view, here !== self {
            if Self.isControl(here) { return hit }
            view = here.superview
        }
        return nil
    }
    #else
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        accessibilityIdentifier = "pageWriting"
    }
    /// Only its controls take touches (fold, handle, menu, fold all): the page's canvas under it
    /// writes, the words under that are the text view's. The rest of a block (its rules, picture,
    /// heading and typed lines) takes none, or a stroke on it was swallowed (lane N1's first iPad run).
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        var view: UIView? = hit
        while let here = view, here !== self {
            if Self.isControl(here) { return hit }
            view = here.superview
        }
        return nil
    }

    #endif

    /// The margin's column with the lane and no glosses: an empty view, never the glosses' view it
    /// showed before (with the writing margin on, glosses turned off stayed on the page until the
    /// chapter changed: the empty lane reused their view; lane Write on the Bible).
    static func emptyLane(reuse: InkBaseView?) -> InkBaseView {
        if let reuse, type(of: reuse) == InkBaseView.self { return reuse }
        return InkBaseView(frame: .zero)
    }

    /// A part of the writing that takes a touch (a click) of its own.
    static func isControl(_ view: InkBaseView) -> Bool {
        if view is HistoryCornerButton { return true }
        if view is SermonMarkButton || view is StretchListenButton { return true }
        if view is FoldButton || view is RoomHandle || view is RoomMenuButton || view is FoldBar { return true }
        #if os(macOS)
        return view is LeafTyping
        #else
        return false
        #endif
    }
    required init?(coder: NSCoder) { fatalError() }

    func finishPendingTyping() -> Bool {
        #if os(macOS)
        return typing?.keepNow() ?? true
        #else
        return true
        #endif
    }

    #if os(macOS)
    /// The page leaving its window (a tab closed, a tile gone) with a margin line being typed: the line
    /// is kept first, where it was begun (lane Pen on books; Codex's plan review).
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, let field = typing {
            DispatchQueue.main.async {
                field.window?.makeFirstResponder(nil)
                field.finish(true)
            }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            // A previous reader may have gone after a refused save. Retry its retained fields
            // outside the text view's update, once on window arrival, never on a timer/layout loop.
            DispatchQueue.main.async { TypingField.retryUnsaved() }
        }
    }
    #endif

    /// What to show now: placed again when it changed.
    func update(_ new: PageWritingSpec?) {
        #if os(macOS)
        // The Pen turned on while a margin line was being typed: the line is kept first (as a click
        // away keeps it), on the next turn of the main queue, before the Pen writes there (Codex's
        // plan review of lane Write on the Bible).
        // So too when the page changes under it (a page turned; a linked Bible moving a book): the
        // line is kept on the page it was begun on (lane Pen on books; Codex's plan review).
        if let field = typing, (new?.editable == true && spec?.editable != true) || new?.at?.page != spec?.at?.page {
            // Capture this field, not a later chapter's replacement. Even if its rendered block
            // or window is gone by the next turn, its saved handler and destination still stand.
            DispatchQueue.main.async {
                field.window?.makeFirstResponder(nil)
                field.finish(true)
            }
        }
        #endif
        // Another chapter: a stroke written on the one before isn't shown here, whatever its op's
        // state (it's kept on its own page and shows there). Before, a stroke still being kept
        // followed the page and stayed, and the eraser over it here took it off the other chapter's
        // record (data-safety review of N1).
        let page = new?.at.map(\.page)
        for (id, w) in written where w.page != page {
            w.layer.removeFromSuperlayer()
            written[id] = nil
        }
        let changed = new?.key != spec?.key || new?.lane != spec?.lane || new?.laneWidth != spec?.laneWidth || new?.leftLane != spec?.leftLane
            || new?.fingerDraws != spec?.fingerDraws || new?.dark != spec?.dark || new?.erasing != spec?.erasing
            || new?.pen != spec?.pen
        spec = new
        isHidden = new == nil
        // Placed again: settled there, once the new drawings are in (never the old drawing unmasked).
        if changed { relayoutSoon() } else { reconcileHidden() }
    }

    func relayoutSoon() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pending = false
            self.relayout()
        }
    }

    // MARK: Edge bars (lane side-margins)

    /// Bars at the tile's edges beside sections whose writing is out of view, and the sides they're on
    /// now (the UI tests' dump: "verse:side").
    private var edgeBars: [CALayer] = []
    private(set) var edgeBarSides: [String] = []
    private var edgeBarsKey = ""
    private var dumpedAtX: CGFloat = 0

    /// Where the tile shows the page, in this layer's points (the text view's bounds on iOS, the clip's
    /// visible part on the Mac): a thin bar in the ink's blue at that edge beside each section whose
    /// writing lies past it, so writing out of view always has a sign, locked or not.
    func showEdgeBars(shown given: CGRect? = nil) {
        #if os(iOS)
        let shown = given ?? ((superview as? ChapterTextView.QuotingTextView)?.shownRect ?? superview?.bounds ?? bounds)
        #else
        let shown = given ?? visibleRect
        #endif
        #if DEBUG
        // The UI tests read where the margins are as the page moves sideways.
        if abs(shown.minX - dumpedAtX) > 40 { dumpedAtX = shown.minX; writeDebugDump() }
        #endif
        let blocks = Dictionary((spec?.blocks ?? []).map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        var bars: [(CGRect, String)] = []
        if let spec, spec.lane, spec.leftLane, shown.width > 0 {
            for (uid, view) in views where view.superview === self {
                guard let b = blocks[uid], b.place == .margin, !view.isHidden else { continue }
                let f = view.frame
                if b.side == .right, f.minX + 24 > shown.maxX {
                    bars.append((CGRect(x: shown.maxX - 5, y: f.minY, width: 4, height: max(8, f.height)), "\(b.start):right"))
                } else if b.side == .left, f.maxX - 24 < shown.minX {
                    bars.append((CGRect(x: shown.minX + 1, y: f.minY, width: 4, height: max(8, f.height)), "\(b.start):left"))
                }
            }
        }
        bars.sort { ($0.0.minY, $0.1) < ($1.0.minY, $1.1) }
        let key = bars.map { "\($0.0)" }.joined(separator: ";") + "|\(spec?.dark == true)"
        guard key != edgeBarsKey else { return }
        edgeBarsKey = key
        edgeBarSides = bars.map(\.1)
        // The UI tests read where the margins are after a drag from the dump.
        defer { writeDebugDump() }
        #if os(macOS)
        wantsLayer = true
        guard let host = layer else { return }
        #else
        let host = layer
        #endif
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        while edgeBars.count < bars.count {
            let bar = CALayer()
            bar.cornerRadius = 2
            bar.zPosition = 10
            host.addSublayer(bar)
            edgeBars.append(bar)
        }
        let blue = spec?.dark == true ? CGColor(red: 0.45, green: 0.62, blue: 0.95, alpha: 0.85) : CGColor(red: 0.14, green: 0.31, blue: 0.56, alpha: 0.8)
        for (i, bar) in edgeBars.enumerated() {
            if i < bars.count {
                bar.isHidden = false
                bar.frame = bars[i].0
                bar.backgroundColor = blue
            } else {
                bar.isHidden = true
            }
        }
        CATransaction.commit()
    }

    /// Places every part again from where its verses are now.
    func relayout() {
        let began = CFAbsoluteTimeGetCurrent()
        let named = TimingWork.started()
        defer { ReaderWork.add("writingPlacements", since: began); TimingWork.add(.pagePlaced, since: named) }
        keepWaitingIfTheLaneMoves()
        guard let spec, let g = geometry(), bounds.width > 0 else {
            for view in views.values { view.removeFromSuperview() }
            views = [:]
            for button in sermonButtons.values { button.removeFromSuperview() }; sermonButtons = [:]
            for button in sermonListens.values { button.removeFromSuperview() }; sermonListens = [:]
            foldBar?.removeFromSuperview()
            foldBar = nil
            #if os(macOS)
            laneTyping?.removeFromSuperview()
            laneTyping = nil
            #endif
            dropKept()
            writeDebugDump()
            return
        }
        let em = g.em
        let lineHeight = (em * CGFloat(spec.lineEms)).rounded()
        placedEm = em
        placedLineHeight = lineHeight
        var keep = Set<String>()
        var textEnd: CGFloat = 0
        let containerWidth = g.container.size.width
        // Room under verses: in the spacing after the verse's last line; rooms under one verse stack,
        // each below the one before (PageWritings.spacing opens room for them all).
        let roomOffsets = PageWritings.roomOffsets(spec.blocks, lineEms: spec.lineEms, textWidthEms: Double(containerWidth / em), leafLineEms: Double(lineHeight / em))
        for b in spec.blocks where b.place == .room {
            guard let index = g.layout.roomBreaks[b.end], index < g.layout.text.length else { continue }
            g.manager.ensureLayout(forCharacterRange: NSRange(location: 0, length: index + 1))
            let glyph = g.manager.glyphIndexForCharacter(at: index)
            let used = g.manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            let height = PageWritingPlacement.height(of: b, em: em, lineHeight: lineHeight, lineEms: spec.lineEms, textWidth: containerWidth)
            var frame = CGRect(x: g.origin.x, y: used.maxY + g.origin.y + CGFloat(roomOffsets[b.uid, default: 0]) * em, width: containerWidth, height: height)
            if b.leafUID == nil { frame = frame.integral }
            place(b, frame: frame, em: em, lineHeight: lineHeight, spec: spec)
            keep.insert(b.uid)
            textEnd = max(textEnd, frame.maxY)
        }
        // The lane's sections.
        if spec.lane {
            let laneX = g.origin.x + containerWidth + spec.laneGap
            let spans = g.verseSpans()
            // Each margin stacks its own sections (lane side-margins); without a left margin every
            // section shows in the right one, as before.
            let leftX = spec.leftLane ? g.origin.x - spec.laneGap - spec.laneWidth : nil
            let sideOf = { (b: PageWritings.Block) in leftX == nil ? PageWritings.Side.right : b.side }
            var placed = PageWritingPlacement.sections(spec.blocks.filter { sideOf($0) == .right }, spans: spans, laneX: laneX,
                                                       laneWidth: spec.laneWidth, em: em, lineHeight: lineHeight, lineEms: spec.lineEms)
            if let leftX {
                placed += PageWritingPlacement.sections(spec.blocks.filter { $0.place == .margin && $0.side == .left }, spans: spans,
                                                        laneX: leftX, laneWidth: spec.laneWidth, em: em, lineHeight: lineHeight, lineEms: spec.lineEms)
            }
            self.leftLaneX = leftX
            let byUID = Dictionary(spec.blocks.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
            for p in placed {
                guard let b = byUID[p.uid] else { continue }
                place(b, frame: p.frame.integral, em: em, lineHeight: lineHeight, spec: spec)
                keep.insert(b.uid)
            }
            // The page's end: its last verse's last line as drawn (the used rect, without the
            // spacing after it, which is where the end space goes, so the measure never feeds on
            // itself), or a room under it.
            if let (_, range) = g.layout.verseRanges.max(by: { $0.key < $1.key }), range.length > 0, NSMaxRange(range) <= g.layout.text.length {
                let glyph = g.manager.glyphIndexForCharacter(at: NSMaxRange(range) - 1)
                textEnd = max(textEnd, g.manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).maxY + g.origin.y)
            }
            let lowest = placed.map(\.frame.maxY).max() ?? 0
            spec.onEndOverflow(PageWritings.endOverflow(lowest: lowest, textEnd: textEnd, em: em))
            self.spans = spans
            self.laneX = laneX
            #if os(macOS)
            let lane = laneTyping ?? {
                let made = LaneTyping()
                made.owner = self
                addSubview(made, positioned: .below, relativeTo: nil)
                laneTyping = made
                return made
            }()
            lane.frame = CGRect(x: laneX, y: 0, width: spec.laneWidth, height: bounds.height)
            #endif
            let sections = spec.blocks.filter { $0.place == .margin }
            if !sections.isEmpty {
                let bar = foldBar ?? {
                    let made = FoldBar()
                    addSubview(made)
                    foldBar = made
                    return made
                }()
                bar.onFold = { [weak self] fold in self?.spec?.onEvent(.foldAll(fold)) }
                bar.frame = CGRect(x: laneX, y: 0, width: spec.laneWidth, height: 18)
                bar.show(anyOpen: sections.contains { !$0.folded }, dark: spec.dark)
            } else {
                foldBar?.removeFromSuperview()
                foldBar = nil
            }
        } else {
            spec.onEndOverflow(0)
            spans = [:]
            leftLaneX = nil
            foldBar?.removeFromSuperview()
            foldBar = nil
            #if os(macOS)
            laneTyping?.removeFromSuperview()
            laneTyping = nil
            #endif
        }
        for (uid, view) in views where !keep.contains(uid) {
            view.removeFromSuperview()
            views[uid] = nil
        }
        for (uid, button) in sermonButtons where !keep.contains(uid) { button.removeFromSuperview(); sermonButtons[uid] = nil }
        for (uid, button) in sermonListens where !keep.contains(uid) { button.removeFromSuperview(); sermonListens[uid] = nil }
        dropKept()
        reconcileHidden()
        edgeBarsKey = ""
        showEdgeBars()
        writeDebugDump()
    }

    /// Whether `targets()` gives somewhere to write, without working the targets out: the text
    /// view asks after every update (`takeTouches`), and the targets' opening gaps lay out the whole
    /// chapter (`verseSpans`), which ran on the main thread at every launch (lane N3's gate).
    var hasTargets: Bool { spec?.editable == true }

    /// Where writing goes on the page as placed now (the page's canvas sends each stroke there;
    /// nil when the page has no writing to send to).
    func targets() -> PageWritingTargets? {
        guard let spec, spec.editable else { return nil }
        let areas = spec.blocks.compactMap { b -> PageWritingTargets.Area? in
            guard let view = views[b.uid], view.superview === self else { return nil }
            let origin = CGPoint(x: view.frame.minX + view.canvasOrigin.x, y: view.frame.minY + view.canvasOrigin.y)
            return PageWritingTargets.Area(uid: b.uid, place: b.place, start: b.start, end: b.end, frame: view.frame, inkOrigin: origin,
                                           folded: b.folded, leafUID: b.leafUID, pageUID: b.pageUID, drawingWidth: b.leafWidth, leafLast: b.leafLast,
                                           side: leftLaneX == nil ? .right : b.side)
        }
        let lane = spec.lane ? CGRect(x: laneX, y: 0, width: spec.laneWidth, height: bounds.height) : nil
        let left = spec.lane ? leftLaneX.map { CGRect(x: $0, y: 0, width: spec.laneWidth, height: bounds.height) } : nil
        return PageWritingTargets(areas: areas, lane: lane, leftLane: left, spans: spans, blocks: spec.blocks, em: placedEm,
                                  lineHeight: placedLineHeight, lineEms: spec.lineEms)
    }

    /// A stroke written on a room or a section (in this layer's points), shown where it was written
    /// until its op is kept and the record's picture holds it.
    func showWritten(_ op: UUID, target: String, strokes: [DrawingData.Stroke], scale: CGFloat, lane: Bool) {
        guard let spec else { return }
        let layer = InkStrokesLayer()
        #if os(iOS)
        self.layer.addSublayer(layer)
        layer.showPencil(ScriptureInkLayer.pencilStrokes(strokes), signature: "written \(op)", dark: spec.dark, scale: scale)
        #else
        wantsLayer = true
        self.layer?.addSublayer(layer)
        layer.show(strokes.map { InkArt(stroke: $0) }, dark: spec.dark, scale: scale)
        #endif
        written[op] = (target, layer, lane, strokes.map { $0.points.map { CGPoint(x: $0[0], y: $0[1]) } }, spec.at?.page)
        // Once the op is queued (the dump counts it as waiting).
        DispatchQueue.main.async { [weak self] in self?.writeDebugDump() }
    }

    /// The lane moved or hid (the iPad turned, the window or the text size changed): writing
    /// still waiting is kept at once, on the next turn of the main queue (never a change to the
    /// study inside a layout). Each op carries the place it was written from routing, so keeping it
    /// now or later lands it in the same place; this only keeps the page's writing from waiting
    /// behind a change it can't see (the debug builds' commit hold; with none, nothing waits).
    private func keepWaitingIfTheLaneMoves() {
        var lane: CGRect?
        if let spec, spec.lane, let g = geometry() {
            lane = CGRect(x: g.origin.x + g.container.size.width + spec.laneGap, y: g.em, width: spec.laneWidth, height: 0)
        }
        if let spec { lastSpec = (spec.drain, spec.pendingOps) }
        defer { placedLane = lane }
        guard let before = placedLane, lane != before, let last = lastSpec, !last.pending().isEmpty else { return }
        DispatchQueue.main.async { last.drain() }
    }

    /// Written strokes whose op is kept and whose record's picture now holds them are let go.
    private func dropKept() {
        guard let spec else {
            for (_, w) in written { w.layer.removeFromSuperlayer() }
            written = [:]
            return
        }
        for (id, w) in written {
            let state = spec.opState(id)
            // Waiting, being worked out, waiting again after a failed save, or refused: still shown where it was written.
            if let state, state != .committed { continue }
            // Kept: its record's picture shows it once the record is placed (a new section next time).
            if state == .committed, views[w.target] == nil { continue }
            w.layer.removeFromSuperlayer()
            written[id] = nil
        }
    }

    // MARK: The eraser on writing

    /// The kept strokes of rooms and sections the eraser's point is on (its reach round it), by record.
    /// Only where the page is written on (the iPad and the iPhone): the Mac's margin shows writing
    /// and types lines, and before N1 its eraser didn't reach writing either (the UX review of N1:
    /// it did, with no way back on the Mac).
    func strokesUnder(_ p: CGPoint, reach: CGFloat) -> [(uid: String, stroke: DrawingData.Stroke)] {
        guard spec?.editable == true else { return [] }
        var found: [(uid: String, stroke: DrawingData.Stroke)] = []
        for (uid, view) in views where view.superview === self && view.frame.insetBy(dx: -reach, dy: -reach).contains(p) {
            for s in view.strokesUnder(convert(p, to: view), reach: reach) { found.append((uid, s)) }
        }
        return found
    }

    /// Strokes written here and still shown as written (their op waiting, or kept and not yet in their
    /// record's picture) that the eraser's point is on: their ops.
    func pendingUnder(_ p: CGPoint, reach: CGFloat) -> [UUID] {
        guard spec?.editable == true else { return [] }
        return written.compactMap { id, w in
            guard !w.layer.isHidden else { return nil }
            let hit = w.paths.contains { pts in
                pts.count == 1 ? hypot(p.x - pts[0].x, p.y - pts[0].y) <= reach
                    : zip(pts, pts.dropFirst()).contains { ScriptureInkLayer.distance(p, $0, $1) <= reach }
            }
            return hit ? id : nil
        }
    }

    /// The eraser took this stroke before it was kept: hidden at once.
    func hidePending(_ op: UUID) {
        hiddenInPass.insert(op)
        written[op]?.layer.isHidden = true
    }

    /// The eraser took these strokes off a record: hidden at once (the pass under way).
    func hide(_ strokes: [DrawingData.Stroke], in uid: String) {
        views[uid]?.hide(strokes)
    }

    func strokeTarget(_ uid: String) -> StrokeOp.Target {
        guard let block = spec?.blocks.first(where: { $0.uid == uid }), let leaf = block.leafUID, let page = block.pageUID else { return .writing(uid: uid) }
        return .leaf(uid: leaf, page: page)
    }

    /// A record's strokes as its picture shows them now (the eraser's view of it; tests).
    func shownStrokes(_ uid: String) -> [DrawingData.Stroke] { views[uid]?.shown ?? [] }

    /// The eraser's pass is over and its ops are queued: what it took stays hidden only while they wait.
    func passEnded() {
        hiddenInPass = []
        reconcileHidden(passOver: true)
    }

    /// What the eraser took stays hidden only while it's still being taken: in the pass under way, or
    /// by an op still waiting to be kept. An erasing let go (Undo before it was kept, or refused)
    /// shows it again, and a stroke kept then erased stays hidden until the erasing is kept (Codex's
    /// second review of the N1 follow-up: hidden strokes stayed hidden after Undo let the erasing go).
    private func reconcileHidden(passOver: Bool = false) {
        let waiting = spec?.pendingOps() ?? []
        for (uid, view) in views {
            view.hide(removing: waiting.filter { $0.target.uid == uid }.flatMap(\.removing), passOver: passOver)
        }
        let erased = Set(waiting.flatMap(\.erases))
        for (id, w) in written { w.layer.isHidden = hiddenInPass.contains(id) || erased.contains(id) }
    }

    #if DEBUG && os(iOS)
    private var dumpWaiting = false
    #endif
    /// For the iPad UI tests (PageWritingUITests): where each part is on the screen and what it holds,
    /// written to `WOL_PAGE_WRITING_DUMP` after each placing and scroll (the text view's subviews
    /// aren't in the accessibility tree, the text view being one element).
    func writeDebugDump() {
        #if DEBUG && os(iOS)
        // A speed test times the app, not this file: at most one every 0.4 s, the last always written.
        if ProcessInfo.processInfo.environment["WOL_SPEED_DUMP"] != nil {
            guard !dumpWaiting else { return }
            dumpWaiting = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.dumpWaiting = false
                self?.writeDumpNow()
            }
        } else {
            writeDumpNow()
        }
        #endif
    }
    #if DEBUG && os(iOS)
    private func writeDumpNow() {
        guard var path = ProcessInfo.processInfo.environment["WOL_PAGE_WRITING_DUMP"], let window else { return }
        // A book page's layer writes its own file ("-book" before the extension; lane Pen on books), so the
        // Bible's, kept built behind its tab, doesn't overwrite it.
        if let resource = spec?.at?.resource, resource != StudyBible.id {
            path = (path as NSString).deletingPathExtension + "-book." + (path as NSString).pathExtension
        }
        guard let spec else {
            // Nothing to show (the last room removed, no lane, the iPhone): said so, not left as it
            // was, with where each verse's top is (ReadingPlaceUITests on the iPhone).
            var tops: [String: Double] = [:]
            if let g = geometry() {
                for (verse, span) in g.verseSpans() {
                    tops["\(verse)"] = (Double(convert(CGPoint(x: 0, y: span.top), to: window.screen.coordinateSpace).y) * 10).rounded() / 10
                }
            }
            let empty: [String: Any] = ["rooms": [], "sections": [], "verses": tops, "lane": false, "work": ReaderWork.report]
            if let data = try? JSONSerialization.data(withJSONObject: empty) { try? data.write(to: URL(fileURLWithPath: path), options: .atomic) }
            return
        }
        let space = window.screen.coordinateSpace
        func rect(_ r: CGRect, in view: UIView) -> [Double] {
            let s = view.convert(r, to: space)
            return [s.minX, s.minY, s.width, s.height].map { (Double($0) * 10).rounded() / 10 }
        }
        var rooms: [[String: Any]] = [], sections: [[String: Any]] = []
        for b in spec.blocks {
            guard let view = views[b.uid], view.superview != nil else { continue }
            let kept = PageWritings.strokes(b.drawing)
            var row: [String: Any] = ["uid": b.uid, "start": b.start, "end": b.end, "title": b.title, "folded": b.folded, "side": b.side.rawValue,
                                      "strokes": kept.count, "frame": rect(view.bounds, in: view),
                                      "height": b.height, "line": view.shownLine, "typed": b.text]
            if let leaf = b.leafUID {
                row["leaf_id"] = leaf; row["page_id"] = b.pageUID ?? ""; row["drawing_width"] = b.leafWidth
                if let parts = view.leafParts { row["leafFold"] = rect(parts.fold, in: view); row["leafMenu"] = rect(parts.menu, in: view) }
            }
            // How wide the ink is across, in ems (a stroke squashed to a tick is 0).
            let ink = PageWritings.bounds(kept)
            row["inkWidth"] = (ink.map(\.maxX).max() ?? 0) - (ink.map(\.minX).min() ?? 0)
            // Where its ink starts across, in ems from the section's left (0 for a tick at the edge).
            row["inkMinX"] = ink.map(\.minX).min() ?? 0
            // Strokes its picture shows exactly as the record keeps them (all of them: the picture is
            // drawn from the record, nothing held apart since lane N1).
            row["exact"] = view.shownStrokes
            row["note"] = b.noteUID ?? ""
            row["ruled"] = view.ruled
            if b.place == .margin { row["fold"] = rect(CGRect(x: view.bounds.width - 26, y: 0, width: 24, height: 24), in: view) }
            if let parts = view.roomParts {
                row["handle"] = rect(parts.handle, in: view)
                row["menu"] = rect(parts.menu, in: view)
                row["lines"] = PageWritings.lines(height: b.height, lineEms: spec.lineEms)
                row["shownHeight"] = PageWritings.shownHeight(b, lineEms: spec.lineEms)
                row["controlLines"] = PageWritings.roomControlLines(b, lineEms: spec.lineEms)
            }
            if b.place == .room { rooms.append(row) } else { sections.append(row) }
        }
        var verses: [String: Double] = [:]
        if let g = geometry() {
            for (verse, span) in g.verseSpans() { verses["\(verse)"] = rect(CGRect(x: 0, y: span.top, width: 1, height: 1), in: self)[1] }
        }
        var out: [String: Any] = ["rooms": rooms, "sections": sections, "verses": verses, "lane": spec.lane,
                                  "laneWidth": spec.lane ? Double(spec.laneWidth) : 0, "glossOpens": glossOpens]
        if let g = geometry() { out["em"] = Double(g.em) }
        if let dragging { out["dragging"] = ["uid": dragging.uid, "lines": dragging.lines] }
        if spec.lane {
            out["laneFrame"] = rect(CGRect(x: laneX, y: 0, width: spec.laneWidth, height: bounds.height), in: self)
            if let leftLaneX { out["leftLaneFrame"] = rect(CGRect(x: leftLaneX, y: 0, width: spec.laneWidth, height: bounds.height), in: self) }
            out["edgeBars"] = edgeBarSides
            // Strokes written in the lane and not yet kept (the commit hold makes them wait).
            let laneTargets = Set(spec.blocks.filter { $0.place == .margin }.map(\.uid))
            out["lanePending"] = spec.pendingOps().filter {
                if case .newSection = $0.target { return true }
                return laneTargets.contains($0.target.uid)
            }.count
        }
        out["pendingOps"] = spec.pendingOps().count
        if let foldBar { out["foldAll"] = rect(foldBar.bounds, in: foldBar) }
        // What the tile shows: the page scroller's frame (lane side-margins), else the text view's.
        let pager = superview?.superview as? ChapterTextView.PageScroller
        if let shown = pager ?? superview { out["visible"] = rect(shown.bounds, in: shown) }
        if let text = superview as? UITextView {
            out["offset"] = [Double(pager?.contentOffset.x ?? text.contentOffset.x), Double(text.contentOffset.y)]
            out["textView"] = ["id": "\(ObjectIdentifier(text).hashValue)", "width": Double(text.bounds.width), "content": Double(text.contentSize.width),
                               "left": Double(text.textContainerInset.left), "right": Double(text.textContainerInset.right),
                               "text": Double(text.textContainer.size.width)]
        }
        // The window on the screen (Windowed Apps can report an accessibility origin of zero).
        out["window"] = rect(window.bounds, in: window)
        // What the reader's text has done so far: layouts built, text set, overlays placed (ReaderWork).
        out["work"] = ReaderWork.report
        out["notes"] = ReaderWork.notes
        if let data = try? JSONSerialization.data(withJSONObject: out) { try? data.write(to: URL(fileURLWithPath: path), options: .atomic) }
    }
    #endif

    private func place(_ b: PageWritings.Block, frame: CGRect, em: CGFloat, lineHeight: CGFloat, spec: PageWritingSpec) {
        if let sermon = b.sermonUID {
            let button = sermonButtons[b.uid] ?? SermonMarkButton(frame: .zero)
            if button.superview == nil { addSubview(button) }; sermonButtons[b.uid] = button
            button.show(b.title, id: b.uid) { spec.onSermon(sermon, b.sermonPageUID) }
            // The stretch's ▶︎ "12:34" beside its mark when the sermon has a recording (decision 175).
            guard let seconds = b.listenSeconds else {
                button.frame = CGRect(x: frame.minX, y: frame.minY, width: min(frame.width, 220), height: frame.height)
                #if os(macOS)
                button.menu = nil
                #endif
                sermonListens.removeValue(forKey: b.uid)?.removeFromSuperview(); return
            }
            let listen = sermonListens[b.uid] ?? StretchListenButton(frame: .zero)
            if listen.superview == nil { addSubview(listen) }; sermonListens[b.uid] = listen
            let play = { spec.onListen(sermon, seconds) }
            listen.show(seconds, id: "sermon-mark-listen/" + b.uid, play: play)
            let listenWidth = min(frame.width / 2, listen.fittingWidth)
            let markWidth = max(0, min(frame.width - listenWidth, 220, ceil(button.intrinsicContentSize.width) + 6))
            button.frame = CGRect(x: frame.minX, y: frame.minY, width: markWidth, height: frame.height)
            listen.frame = CGRect(x: frame.minX + markWidth, y: frame.minY, width: listenWidth, height: frame.height)
            #if os(macOS)
            button.menu = StretchListenButton.menu(seconds, play: play)
            #endif
            return
        }
        let view = views[b.uid] ?? {
            let made = WritingBlockView(uid: b.uid)
            addSubview(made)
            views[b.uid] = made
            return made
        }()
        // This page's handler, kept by the view: a change asked for after the page changed still lands.
        view.onEvent = spec.onEvent
        view.onLeaf = spec.onLeaf
        view.frame = frame
        view.show(b, em: em, lineHeight: lineHeight, lineEms: spec.lineEms, dark: spec.dark)
    }

    #if os(iOS)
    /// Back in a window: the UI tests' dump written again (a placing done while out of the window
    /// wrote none, so the lane coming back after the facing page folded went unseen, 2026-10-17).
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { writeDebugDump() }
        // Taken off the screen (the facing page opening beside the Bible builds the chapter's text
        // view again): writing still waiting is kept now, as when the lane moves.
        if window == nil, let last = spec.map({ ($0.drain, $0.pendingOps) }) ?? lastSpec, !last.1().isEmpty {
            let drain = last.0
            DispatchQueue.main.async { drain() }
        }
    }

    /// A finger's tap on a gloss in the lane, where a finger draws (the ink bar's Draw with Finger,
    /// the bar showing, or the simulator's stand-in Pencil): the gloss opens and the dot is no stroke (the page's canvas
    /// asks before sending a dot here; ScriptureInkLayer.route).
    func tappedGloss(at point: CGPoint) -> Bool {
        guard let open = glossOpener(at: point) else { return false }
        glossOpens += 1
        open()
        writeDebugDump()
        return true
    }
    #endif

    /// What a tap at a point of this layer opens among the glosses beside the text (the margin
    /// layer's, a sibling in the text view), or nil.
    func glossOpener(at point: CGPoint) -> (() -> Void)? {
        guard let root = superview else { return nil }
        for (view, target) in PageWritingPlacement.tapTargets(in: root) {
            if let open = target.opener(at: convert(point, to: view)) { return open }
        }
        return nil
    }

    #if os(macOS)
    /// Types a margin line: in a section (its uid, its words so far) or, where none is yet, beside
    /// a verse (a new section there once something is typed). Return keeps it, ⌥Return starts a
    /// new line, Escape leaves it as it was.
    func beginTyping(uid: String?, verse: Int, text: String, frame: CGRect) {
        TypingField.retryUnsaved()
        guard spec?.at != nil, finishPendingTyping(), let spec else { return }
        // The page and handler as typing began: a page turned, or a linked Bible moving a book, before
        // Return keeps the line where it was begun (lane Pen on books; Codex's plan review).
        let onEvent = spec.onEvent, keepTyped = spec.keepTyped, at = spec.at
        let field = TypingField(frame: frame)
        field.stringValue = text
        field.font = NSFont.systemFont(ofSize: PageWritingPlacement.typedSize(em: placedEm, laneWidth: spec.laneWidth))
        field.placeholderString = "Type a margin line"
        field.onDone = { [weak self, weak field] keep in
            guard let field else { return true }
            let words = field.stringValue
            if keep, words != text {
                let event: PageWritingEvent = uid.map { .type(uid: $0, text: words) } ?? .newTyped(verse: verse, text: words, at: at)
                if let keepTyped {
                    guard keepTyped(event) else { return false }
                } else { onEvent(event) }
            }
            field.removeFromSuperview()
            if self?.typing === field { self?.typing = nil }
            return true
        }
        addSubview(field)
        typing = field
        window?.makeFirstResponder(field)
    }

    /// Leaf boxes share the lane's departure handling, but keep the leaf/page and save handler
    /// from the moment typing began. Neither the block nor the next chapter owns these words.
    func beginLeafTyping(leaf: String, page: String, point: CGPoint, frame: CGRect) {
        TypingField.retryUnsaved()
        typing?.finish(true)
        guard spec?.leafTypingAllowed == true, finishPendingTyping(), typing == nil, let spec else { return }
        let onLeaf = spec.onLeaf
        let field = TypingField(frame: frame)
        field.canFinish = { [weak field] keep in
            guard let field else { return true }
            let words = field.stringValue
            return !keep || words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || onLeaf(.type(leaf, page, point, words))
        }
        field.onDone = { [weak self, weak field] _ in
            guard let field else { return true }
            field.removeFromSuperview()
            if self?.typing === field { self?.typing = nil }
            return true
        }
        addSubview(field)
        typing = field
        window?.makeFirstResponder(field)
    }

    /// A click on the lane where no section is: typing beside its verse, or into the section that
    /// already covers it (placed further down).
    fileprivate func laneClicked(at point: CGPoint) {
        guard let spec, let verse = PageWritingPlacement.verse(at: point.y, spans: spans), let span = spans[verse] else { return }
        let lineHeight = (placedEm * CGFloat(spec.lineEms)).rounded()
        if let section = PageWritings.section(for: verse, in: spec.blocks), let view = views[section.uid] {
            view.beginTyping()
            return
        }
        beginTyping(uid: nil, verse: verse, text: "", frame: CGRect(x: laneX, y: span.top, width: spec.laneWidth, height: lineHeight * 3))
    }
    #endif
}

// MARK: One section or room

/// A margin section (plain paper) or a room (ruled to the text's lines); a heading line when it has a title; folded,
/// one line with its title, count and first words. On the iPad its writing is a PencilKit canvas.
@MainActor
final class WritingBlockView: InkBaseView {
    let uid: String
    var onEvent: (PageWritingEvent) -> Void = { _ in }
    var onLeaf: (LeafEvent) -> Bool = { _ in true }
    private(set) var block: PageWritings.Block?
    private var em: CGFloat = 18
    private var lineHeight: CGFloat = 27
    private var lineEms: Double = 1.5
    private var dark = false
    private let rules = RulesView()
    /// The ruled lines drawn (the UI tests' dump).
    var ruled: Int { rules.ruled }
    private let title = TextLine()
    /// "Its paragraph changed": writing on a book's page whose paragraph can't be found since the
    /// book's text changed, shown after the page's last paragraph (lane Pen on books).
    private let moved = TextLine()
    private let typed = TypedLinesView()
    private let foldButton = FoldButton()
    private let olderDeviceButton = HistoryCornerButton()
    /// The heading's or folded line's words as they show (the UI tests read them from the dump).
    private(set) var shownLine = ""
    private var laneWidth: CGFloat = 0
    /// Room's grab handle on its bottom edge and its ⋯ menu (More room, Less room, Remove room).
    private let handle = RoomHandle()
    private let roomMenu = RoomMenuButton()
    /// The size shown while the handle is dragged (in the layer, over the text; the text moves only
    /// once, from the saved height, when the drag ends).
    private var preview: RoomPreview?
    private var dragStart = 0, dragLeast = 1, dragLines = 0
    #if os(iOS)
    private let picture = UIImageView()
    #else
    private let picture = NSImageView()
    #endif
    /// Strokes the eraser has taken in the pass under way, hidden at once.
    private var erasedHere: [DrawingData.Stroke] = []
    /// Strokes ops still waiting take off this record, hidden until the record comes back without them.
    private var removing: [DrawingData.Stroke] = []
    var shown: [DrawingData.Stroke] { shownPaths.map(\.stroke) }
    /// Counts changes to what's hidden (the picture's key).
    private var hiddenVersion = 0
    private var hiddenStrokes: [DrawingData.Stroke] { removing + PageWritings.subtracting(erasedHere, removing) }
    /// The record's strokes as shown, in this view's points (the eraser's hit-testing).
    private var shownPaths: [(stroke: DrawingData.Stroke, points: [CGPoint])] = []
    /// What the picture, and the eraser's paths, were last made from.
    #if os(macOS)
    private var leafTyping: LeafTyping?
    #endif
    private let leafArt = LeafArtLayer()
    private var pictureKey = ""
    private var pathsKey = ""

    /// Room's handle and menu, in the view's bounds (the UI tests' dump).
    var roomParts: (handle: CGRect, menu: CGRect)? {
        guard block?.place == .room, !handle.isHidden else { return nil }
        return (handle.frame, roomMenu.frame)
    }

    var leafParts: (fold: CGRect, menu: CGRect)? {
        guard block?.leafFirst == true else { return nil }
        return (foldButton.frame, roomMenu.frame)
    }

    /// The record's strokes its picture shows (the UI tests' dump: all of them, exactly as kept).
    var shownStrokes: Int { shownPaths.count }

    /// Where the writing starts in the view: under the heading line and the typed lines.
    var canvasOrigin: CGPoint {
        guard let block else { return .zero }
        let headed = (block.place == .margin && !block.title.isEmpty) || block.leafFirst
        // A left section's ink starts `leftInkReach` in from its text-side edge (lane side-margins).
        let x = block.place == .margin && block.side == .left
            ? bounds.width - CGFloat(PageWritings.leftInkReach) * em / CGFloat(PageWritings.referenceEm) : 0
        return CGPoint(x: x, y: (headed ? lineHeight : 0) + (block.leafFirst && block.leafOlderDevice ? lineHeight : 0) + CGFloat(PageWritings.typedLineCount(block)) * lineHeight)
    }

    init(uid: String) {
        self.uid = uid
        super.init(frame: .zero)
        addSubview(rules)
        addSubview(typed)
        #if os(iOS)
        backgroundColor = .clear
        picture.contentMode = .topLeft
        picture.isUserInteractionEnabled = false
        addSubview(picture)
        #else
        picture.imageScaling = .scaleNone
        picture.imageAlignment = .alignTopLeft
        addSubview(picture)
        #endif
        #if os(iOS)
        picture.layer.addSublayer(leafArt)
        #else
        picture.wantsLayer = true; picture.layer?.addSublayer(leafArt)
        #endif
        addSubview(title)
        addSubview(moved)
        addSubview(foldButton)
        addSubview(olderDeviceButton)
        olderDeviceButton.showOlderDevice()
        olderDeviceButton.onTap = { [weak self] in
            guard let self, let uid = self.block?.leafUID else { return }
            _ = self.onLeaf(.olderDevice(uid))
        }
        foldButton.onTap = { [weak self] in self?.toggleFold() }
        #if os(iOS)
        foldButton.menu = { [weak self] in self?.menu() }
        #endif
        // On top of the canvas, so a touch on them is theirs, not the Pencil's page.
        addSubview(handle)
        addSubview(roomMenu)
        handle.onDrag = { [weak self] phase, dy in self?.dragged(phase, dy: dy) }
        handle.onStep = { [weak self] step in self?.step(step) }
        roomMenu.choices = { [weak self] in self?.roomChoices() ?? [] }
    }
    required init?(coder: NSCoder) { fatalError() }

    #if os(macOS)
    override var isFlipped: Bool { true }
    #endif

    func show(_ b: PageWritings.Block, em: CGFloat, lineHeight: CGFloat, lineEms: Double, dark: Bool) {
        // Strokes the eraser hid stay hidden only while the record still holds them.
        if block?.drawing != b.drawing {
            let now = PageWritings.strokes(b.drawing)
            erasedHere = erasedHere.filter { now.contains($0) }
            hiddenVersion += 1
        }
        block = b
        self.em = em
        self.lineHeight = lineHeight
        self.lineEms = lineEms
        self.dark = dark
        let folded = (b.place == .margin || b.leafUID != nil) && b.folded
        let headed = (b.place == .margin && !b.title.isEmpty) || b.leafFirst
        let id = b.leafUID != nil ? "leaf.\(b.leafUID!).\(b.pageUID ?? "")" : b.place == .room ? "pageWriting.room.\(b.end)" : "pageWriting.section.\(b.start)"
        setWritingID(id)
        rules.frame = CGRect(origin: .zero, size: bounds.size)
        rules.show(lineHeight: lineHeight, first: headed || folded ? 1 : 0, dark: dark, page: b.place == .margin, hidden: false)
        // The heading line, or the folded line (its first words come when the ink has been read).
        showTitle(b, ask: true)
        title.isHidden = !(headed || folded)
        // The typed lines, under the heading, wrapped as the data wraps them.
        let typedCount = PageWritings.typedLineCount(b)
        typed.isHidden = folded || typedCount == 0
        typed.frame = CGRect(x: 2, y: headed ? lineHeight : 0, width: max(0, bounds.width - 4), height: CGFloat(typedCount) * lineHeight)
        typed.show(folded ? [] : PageWritings.typedLines(b.text), lineHeight: lineHeight,
                   size: PageWritingPlacement.typedSize(em: em, laneWidth: bounds.width), dark: dark)
        title.frame = CGRect(x: 2, y: 0, width: max(0, bounds.width - 30), height: lineHeight)
        title.setWritingID(folded ? "pageWriting.folded.\(b.start)" : "pageWriting.heading.\(b.start)")
        // Over the block's top right, changing no height (heights are data).
        moved.isHidden = !b.unplaced
        if b.unplaced {
            moved.show("Its paragraph changed", bold: false, size: max(10, em * 0.55), dark: dark)
            moved.frame = CGRect(x: bounds.width * 0.4, y: 0, width: max(0, bounds.width * 0.6 - 30), height: lineHeight * 0.7)
        }
        olderDeviceButton.isHidden = !b.leafFirst || !b.leafOlderDevice
        olderDeviceButton.frame = CGRect(x: 2, y: lineHeight, width: max(0, bounds.width - 4), height: lineHeight)
        foldButton.isHidden = b.place != .margin && !b.leafFirst
        foldButton.frame = CGRect(x: bounds.width - 26, y: max(0, (min(lineHeight, bounds.height) - 24) / 2), width: 24, height: 24)
        foldButton.show(folded: folded, dark: dark, noun: b.leafFirst ? "Leaf" : "section")
        foldButton.setIdentifier(b.leafFirst ? "leaf.fold.\(b.leafUID!)" : "pageWriting.fold.\(b.start)")
        // Room's handle (bottom edge, centred) and ⋯ menu (top right), on the Mac too.
        let room = b.place == .room && b.leafUID == nil
        handle.isHidden = !room
        roomMenu.isHidden = !room && !b.leafFirst
        if b.leafFirst {
            roomMenu.frame = CGRect(x: max(0, bounds.width - 58), y: 0, width: 28, height: lineHeight)
            roomMenu.show(dark: dark, leaf: true); roomMenu.setIdentifier("leaf.menu.\(b.leafUID!)")
        }
        if room {
            let lines = PageWritings.lines(height: b.height, lineEms: lineEms)
            handle.frame = CGRect(x: max(0, (bounds.width - RoomHandle.size.width) / 2), y: max(0, bounds.height - RoomHandle.size.height),
                                  width: min(bounds.width, RoomHandle.size.width), height: min(bounds.height, RoomHandle.size.height))
            handle.show(dark: dark, lines: lines)
            handle.setWritingID("pageWriting.room.\(b.end).handle")
            roomMenu.frame = CGRect(x: max(0, bounds.width - 32), y: 0, width: 30, height: min(bounds.height, 26))
            roomMenu.show(dark: dark)
            roomMenu.setIdentifier("pageWriting.room.\(b.end).menu")
        }
        let writingFrame = CGRect(x: 0, y: canvasOrigin.y, width: bounds.width, height: max(0, bounds.height - canvasOrigin.y))
        picture.isHidden = folded
        // A left section's picture starts at its ink origin, left of the section (lane side-margins).
        picture.frame = canvasOrigin.x < 0
            ? CGRect(x: canvasOrigin.x, y: writingFrame.minY, width: bounds.width - canvasOrigin.x, height: writingFrame.height) : writingFrame
        #if os(macOS)
        if b.leafUID != nil, !b.folded {
            let entry = leafTyping ?? LeafTyping(frame: .zero)
            if entry.superview == nil { addSubview(entry, positioned: .below, relativeTo: foldButton) }
            leafTyping = entry; entry.frame = writingFrame
            entry.onType = { [weak self] p in
                guard let self, let leaf = b.leafUID, let page = b.pageUID, let layer = self.superview as? PageWritingLayer else { return }
                let point = CGPoint(x: p.x * b.leafWidth / self.bounds.width, y: p.y * b.leafWidth / self.bounds.width)
                layer.beginLeafTyping(leaf: leaf, page: page, point: point,
                    frame: CGRect(x: self.frame.minX + p.x, y: self.frame.minY + writingFrame.minY + p.y,
                                  width: min(360, self.bounds.width - p.x), height: 100))
            }
        } else { leafTyping?.removeFromSuperview(); leafTyping = nil }
        #endif
        drawPicture()
    }

    /// The record's writing as a picture (PencilKit draws it as the canvases did: the same conversion
    /// at the same width), drawn again only when the writing, the hidden strokes, the size or the
    /// appearance changed.
    private func drawPicture() {
        guard let block else { return }
        #if os(iOS)
        let scale = max(traitCollection.displayScale, 1)
        #else
        let scale = window?.backingScaleFactor ?? 2
        #endif
        let key = "\(block.drawing.hashValue)|\(hiddenVersion)|\(em)|\(dark)|\(scale)|\(block.folded)|\(bounds.width)|\(bounds.height)|\(block.leafWidth)|\(block.leafContinuationOf ?? "")"
        // The eraser's paths follow the writing's origin too (a heading or typed lines added move it
        // down without changing the picture; Codex's review of the N1 branch: the paths stayed
        // where the writing was, so the eraser missed what showed and took what was above it).
        let origin = canvasOrigin.y, originX = canvasOrigin.x
        let paths = key + "|\(origin)|\(originX)"
        guard key != pictureKey || paths != pathsKey else { return }
        let strokes = PageWritings.subtracting(PageWritings.strokes(block.drawing), hiddenStrokes)
        let unit = block.leafUID == nil ? Double(em) / PageWritings.referenceEm : Double(bounds.width) / block.leafWidth
        shownPaths = strokes.map { s in (s, s.points.map { CGPoint(x: $0[0] * unit + originX, y: $0[1] * unit + origin) }) }
        pathsKey = paths
        guard key != pictureKey else { return }
        pictureKey = key
        if block.leafUID != nil, var data = try? DrawingFormat.decode(block.drawing) {
            data.strokes = strokes
            picture.image = nil
            leafArt.isHidden = block.folded
            leafArt.frame = CGRect(origin: .zero, size: picture.bounds.size)
            leafArt.show(data, width: bounds.width, drawingWidth: block.leafWidth, dark: dark, scale: scale, background: block.leafContinuationOf == nil)
        } else { leafArt.isHidden = true; picture.image = Self.picture(strokes, em: em, dark: dark, scale: scale) }
    }

    /// Strokes of this record within `reach` of a point (this view's points), for the eraser.
    func strokesUnder(_ p: CGPoint, reach: CGFloat) -> [DrawingData.Stroke] {
        shownPaths.filter { item in
            let pts = item.points
            if pts.count == 1 { return hypot(p.x - pts[0].x, p.y - pts[0].y) <= reach }
            return zip(pts, pts.dropFirst()).contains { ScriptureInkLayer.distance(p, $0, $1) <= reach }
        }.map(\.stroke)
    }

    /// The eraser took these off in the pass under way (hidden at once).
    func hide(_ strokes: [DrawingData.Stroke]) {
        erasedHere += strokes
        hiddenVersion += 1
        drawPicture()
    }

    /// What waiting ops take off this record; `passOver`: the eraser's pass ended, so only they hide.
    func hide(removing: [DrawingData.Stroke], passOver: Bool) {
        let erased = passOver ? [] : erasedHere
        guard removing != self.removing || erased != erasedHere else { return }
        self.removing = removing
        erasedHere = erased
        hiddenVersion += 1
        drawPicture()
    }

    /// Strokes in reference units drawn as PencilKit draws them, from the top left of the ink area.
    static func picture(_ strokes: [DrawingData.Stroke], em: CGFloat, dark: Bool, scale: CGFloat) -> PlatformImage? {
        guard !strokes.isEmpty else { return nil }
        let pk = PencilConversion.pencilKit(DrawingData(width: Int(DrawingFormat.width), height: DrawingFormat.maxHeight, paper: "plain",
                                                        strokes: strokes), width: PageWritings.canvasWidth(em: em))
        let bounds = pk.bounds
        guard !bounds.isNull, bounds.width > 0 else { return nil }
        let area = CGRect(x: 0, y: 0, width: bounds.maxX + 4, height: bounds.maxY + 4)
        var image: PlatformImage?
        // No side past what PencilKit can draw (`DrawingFormat.pictureMaxSide`): a long room at a high scale.
        let drawnAt = DrawingFormat.pictureScale(scale, for: area.size)
        #if os(iOS)
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
            image = pk.image(from: area, scale: drawnAt)
        }
        #else
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            image = pk.image(from: area, scale: drawnAt)
        }
        #endif
        return image
    }

    /// The heading, or the folded line: its title, count (ink lines and typed lines) and first words
    /// (typed, or read from the ink by PageWritingWords; `ask` starts the reading, and its words
    /// come into this line, of the same height, when they're read).
    private func showTitle(_ b: PageWritings.Block, ask: Bool) {
        let folded = (b.place == .margin || b.leafUID != nil) && b.folded
        guard folded else {
            shownLine = b.leafFirst && b.title.isEmpty ? "Leaf" : b.title
            title.show(shownLine, bold: true, size: max(11, em * 0.72), dark: dark)
            return
        }
        let counts = PageWritings.counts(PageWritings.bounds(PageWritings.strokes(b.drawing)), lineEms: lineEms)
        let first: String?
        if !b.text.isEmpty {
            first = PageWritings.firstWords(b.text)
        } else if ask {
            first = PageWritingWords.shared.words(place: b.leafUID ?? b.uid, page: b.pageUID) { [weak self] in
                guard let self, let now = self.block, now.uid == b.uid, now.folded else { return }
                self.showTitle(now, ask: true)
                (self.superview as? PageWritingLayer)?.writeDebugDump()
            }
        } else {
            first = PageWritingWords.shared.known(place: b.leafUID ?? b.uid, page: b.pageUID)
        }
        if b.leafUID != nil {
            shownLine = b.title.isEmpty ? (first?.isEmpty == false ? first! : "Leaf") : b.title
            title.show(shownLine, bold: false, size: max(11, em * 0.72), dark: dark)
            return
        }
        shownLine = PageWritings.foldedLine(title: b.title.isEmpty ? (b.leafUID == nil ? "Margin" : "Leaf") : b.title,
                                            lines: counts.lines + (b.text.isEmpty ? 0 : PageWritings.typedLines(b.text).count),
                                            drawings: counts.drawings, firstWords: first)
        title.show(shownLine, bold: false, size: max(11, em * 0.66), dark: dark)
    }

    private func toggleFold() {
        guard let block else { return }
        if let uid = block.leafUID { _ = onLeaf(.fold(uid)); return }
        guard block.place == .margin else { return }
        onEvent(.fold(uid: block.uid, folded: !block.folded))
    }

    // MARK: Room's size, in whole lines

    /// The fewest lines this room may have: what its writing reaches, kept or still on the canvas.
    private func leastLines() -> Int {
        guard let block else { return 1 }
        return PageWritings.leastLines(block.drawing, lineEms: lineEms)
    }

    private var hasWriting: Bool {
        guard let block else { return false }
        return !PageWritings.isEmpty(block.drawing)
    }

    private func resize(to lines: Int) {
        guard let block, block.place == .room else { return }
        onEvent(.resize(uid: block.uid, lines: lines))
    }

    /// The grab handle: the new size shows while dragging (whole lines, never below the writing);
    /// the saved height changes once, on lift.
    func dragged(_ phase: RoomHandle.Phase, dy: CGFloat) {
        guard let block, block.place == .room else { return }
        switch phase {
        case .began:
            dragStart = PageWritings.roomControlLines(block, lineEms: lineEms)
            dragLeast = leastLines()
            dragLines = dragStart
            showPreview(dragStart)
        case .changed:
            let n = PageWritings.draggedLines(from: dragStart, dy: Double(dy), lineHeight: Double(lineHeight), least: dragLeast)
            if n != dragLines {
                dragLines = n
                showPreview(n)
            }
        case .ended:
            hidePreview()
            if dragLines != dragStart { resize(to: dragLines) }
        case .cancelled:
            hidePreview()
        }
    }

    /// VoiceOver's adjust on the handle: two lines more or fewer.
    func step(_ direction: Int) {
        guard let block, block.place == .room else { return }
        let lines = PageWritings.roomControlLines(block, lineEms: lineEms)
        let next = PageWritings.roomLines(lines + direction * 1, least: leastLines())
        if next != lines { resize(to: next) }
    }

    private func showPreview(_ lines: Int) {
        guard let layer = superview else { return }
        let view = preview ?? {
            let made = RoomPreview()
            preview = made
            return made
        }()
        if view.superview !== layer { layer.addSubview(view) }
        view.frame = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: CGFloat(lines) * lineHeight).integral
        view.show(PageWritings.linesLabel(lines), dark: dark)
        #if DEBUG && os(iOS)
        // The UI test reads the size shown while dragging.
        (layer as? PageWritingLayer)?.dragging = (block?.uid ?? "", lines)
        (layer as? PageWritingLayer)?.writeDebugDump()
        #endif
    }

    private func hidePreview() {
        preview?.removeFromSuperview()
        #if DEBUG && os(iOS)
        (superview as? PageWritingLayer)?.dragging = nil
        #endif
    }

    /// The ⋯ menu: More room, Less room, Remove room.
    func roomChoices() -> [RoomChoice] {
        guard let block, block.place == .room else { return [] }
        if let uid = block.leafUID {
            return [RoomChoice(title: "Open Leaf", symbol: "arrow.up.left.and.arrow.down.right") { [weak self] in _ = self?.onLeaf(.open(uid, block.pageUID)) },
                    RoomChoice(title: "Rename Leaf…", symbol: "textformat") { [weak self] in self?.askTitle() },
                    RoomChoice(title: "Remove Leaf", symbol: "trash", destructive: true) { [weak self] in _ = self?.onLeaf(.remove(uid)) }]
        }
        let lines = PageWritings.roomControlLines(block, lineEms: lineEms)
        let least = leastLines()
        let step = 1
        return [
            RoomChoice(title: "More room (+\(step) lines)", symbol: "plus", enabled: lines < PageWritings.mostLines) { [weak self] in
                self?.resize(to: PageWritings.roomLines(lines + step, least: least))
            },
            RoomChoice(title: "Less room (−\(step) lines)", symbol: "minus", enabled: lines > least) { [weak self] in
                self?.resize(to: PageWritings.roomLines(lines - step, least: least))
            },
            RoomChoice(title: "Remove room", symbol: "trash", destructive: true) { [weak self] in self?.removeRoom() },
        ]
    }

    /// Remove room: tombstoned, never deleted for good. With writing in it, asked first.
    private func removeRoom() {
        guard let block, block.place == .room else { return }
        let uid = block.uid
        guard hasWriting else { return onEvent(.remove(uid: uid)) }
        let title = "Remove this room?"
        let message = "Its writing isn’t deleted for good: the room is set aside with what’s written in it. Space to write’s menu on this verse brings it back."
        #if os(iOS)
        guard var top = window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Remove Room", style: .destructive) { [weak self] _ in
            self?.onEvent(.remove(uid: uid))
        })
        top.present(alert, animated: true)
        #else
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "Remove Room")
        alert.addButton(withTitle: "Cancel")
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .alertFirstButtonReturn { self?.onEvent(.remove(uid: uid)) }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
        #endif
    }

    #if os(iOS)
    private func menu() -> UIMenu? {
        guard let block, block.place == .margin else { return nil }
        let uid = block.uid
        return UIMenu(children: [
            UIAction(title: block.folded ? "Open" : "Fold", image: UIImage(systemName: block.folded ? "chevron.down" : "chevron.up")) { [weak self] _ in
                self?.onEvent(.fold(uid: uid, folded: !block.folded))
            },
            UIAction(title: block.title.isEmpty ? "Add Heading…" : "Rename Heading…", image: UIImage(systemName: "textformat")) { [weak self] _ in
                self?.askTitle()
            },
            UIAction(title: "Fold All", image: UIImage(systemName: "rectangle.compress.vertical")) { [weak self] _ in self?.onEvent(.foldAll(true)) },
            UIAction(title: "Open All", image: UIImage(systemName: "rectangle.expand.vertical")) { [weak self] _ in self?.onEvent(.foldAll(false)) },
            UIAction(title: "Remove Section", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                self?.onEvent(.remove(uid: uid))
            },
        ])
    }

    private func askTitle() {
        guard let block, var top = window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let alert = UIAlertController(title: "Heading", message: "The section's heading, its first line.", preferredStyle: .alert)
        alert.addTextField { field in
            field.text = block.title
            field.placeholder = "Heading"
            field.accessibilityIdentifier = "pageWriting.headingField"
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            let text = alert?.textFields?.first?.text ?? ""
            if let uid = block.leafUID { self?.onLeaf(.retitle(uid, text)) } else { self?.onEvent(.retitle(uid: block.uid, title: text)) }
        })
        top.present(alert, animated: true)
    }
    #else
    private func askTitle() {
        guard let block else { return }
        let alert = NSAlert(); alert.messageText = "Leaf title"
        let field = NSTextField(string: block.title); field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field; alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn, let uid = block.leafUID else { return }
            _ = self?.onLeaf(.retitle(uid, field.stringValue))
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
    }
    /// A click on an open section (off its fold) types its margin lines (the Mac's writing in the
    /// lane; the ink stays the iPad's, shown read only).
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit === foldButton || hit.isDescendant(of: foldButton) || hit === olderDeviceButton || hit.isDescendant(of: olderDeviceButton) { return hit }
        guard let block, block.place == .margin, !block.folded else { return hit }
        return self
    }

    override func mouseDown(with event: NSEvent) { beginTyping() }

    /// Its typed lines in a field over it, in the layer (PageWritingLayer.beginTyping).
    func beginTyping() {
        guard let block, block.place == .margin, !block.folded, let layer = superview as? PageWritingLayer else { return }
        let top = canvasOrigin.y - CGFloat(PageWritings.typedLineCount(block)) * lineHeight
        let lines = max(3, PageWritings.typedLineCount(block) + 1)
        layer.beginTyping(uid: block.uid, verse: block.start, text: block.text,
                          frame: CGRect(x: frame.minX, y: frame.minY + top, width: frame.width, height: CGFloat(lines) * lineHeight))
    }

    /// The writing as a picture (the Mac shows it, read only).
    static func image(_ drawing: Data, em: CGFloat, dark: Bool) -> NSImage? {
        guard let data = try? DrawingFormat.decode(drawing), !data.strokes.isEmpty else { return nil }
        let pk = PencilConversion.pencilKit(data, width: PageWritings.canvasWidth(em: em))
        let bounds = pk.bounds
        guard !bounds.isNull, bounds.width > 0 else { return nil }
        let area = CGRect(x: 0, y: 0, width: bounds.maxX + 4, height: bounds.maxY + 4)
        var image: NSImage?
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            image = pk.image(from: area, scale: 2)
        }
        return image
    }
    #endif
}

// MARK: Parts

/// A room's ruled lines: one under each line of text, faint, from `first` line down. A margin section's
/// is the page's paper with no lines ("I just want space not lines", 2026-11-05).
@MainActor
final class RulesView: InkBaseView {
    private var lineHeight: CGFloat = 27
    private var first = 0
    private var dark = false
    private var page = false
    /// The lines drawn (the UI tests' dump): none since lane bible-space, rooms and leaves included.
    var ruled: Int { 0 }

    #if os(macOS)
    override var isFlipped: Bool { true }
    #endif
    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(iOS)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
        #endif
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(lineHeight: CGFloat, first: Int, dark: Bool, page: Bool, hidden: Bool) {
        self.lineHeight = max(lineHeight, 8)
        self.first = first
        self.dark = dark
        self.page = page
        isHidden = hidden
        #if os(iOS)
        setNeedsDisplay()
        #else
        needsDisplay = true
        #endif
    }

    #if os(macOS)
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif

    override func draw(_ rect: CGRect) {
        #if os(iOS)
        guard let c = UIGraphicsGetCurrentContext() else { return }
        #else
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        #endif
        let palette = ReadingPalette.of(dark: dark)
        // A margin section sits on the page's paper (covering a gloss under it); a room or a leaf is
        // clear, blank paper with no ruled lines (lane bible-space, 2026-11-30: "No lines when I add
        // space, always just blank space").
        guard page else { return }
        c.setFillColor(PlatformColor(hex: palette.page).cgColor)
        c.fill(bounds)
    }
}

/// One line of text: a heading, or a folded section's line.
@MainActor
final class TextLine: InkBaseView {
    #if os(iOS)
    private let label = UILabel()
    #else
    private let label = NSTextField(labelWithString: "")
    override var isFlipped: Bool { true }
    #endif
    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(iOS)
        label.lineBreakMode = .byTruncatingTail
        isUserInteractionEnabled = false
        #else
        label.lineBreakMode = .byTruncatingTail
        label.cell?.truncatesLastVisibleLine = true
        #endif
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String, bold: Bool, size: CGFloat, dark: Bool) {
        let palette = ReadingPalette.of(dark: dark)
        let font = bold ? PlatformFont.boldSystemFont(ofSize: size) : PlatformFont.systemFont(ofSize: size)
        #if os(iOS)
        label.text = text
        label.font = font
        label.textColor = PlatformColor(hex: bold ? palette.ink : palette.muted)
        accessibilityLabel = text
        isAccessibilityElement = true
        #else
        label.stringValue = text
        label.font = font
        label.textColor = PlatformColor(hex: bold ? palette.ink : palette.muted)
        setAccessibilityLabel(text)
        setAccessibilityElement(true)
        #endif
    }

    #if os(iOS)
    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds
    }
    #else
    override func layout() {
        super.layout()
        let h = label.intrinsicContentSize.height
        label.frame = CGRect(x: 0, y: max(0, (bounds.height - h) / 2), width: bounds.width, height: h)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif
}

/// The fold chevron at a section's top right; on the iPad its menu has Heading…, Fold All, Open All.
@MainActor
final class FoldButton: InkBaseView {
    var onTap: () -> Void = {}
    #if os(iOS)
    var menu: () -> UIMenu? = { nil }
    private let button = UIButton(type: .system)
    #else
    private let button = NSButton(title: "", target: nil, action: nil)
    override var isFlipped: Bool { true }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(iOS)
        button.addAction(UIAction { [weak self] _ in self?.onTap() }, for: .primaryActionTriggered)
        button.showsMenuAsPrimaryAction = false
        let hold = UIContextMenuInteraction(delegate: self)
        button.addInteraction(hold)
        #else
        button.isBordered = false
        button.target = self
        button.action = #selector(tapped)
        #endif
        addSubview(button)
    }
    required init?(coder: NSCoder) { fatalError() }

    func setIdentifier(_ id: String) {
        #if os(iOS)
        button.accessibilityIdentifier = id
        #else
        button.setAccessibilityIdentifier(id)
        #endif
    }

    func show(folded: Bool, dark: Bool, noun: String = "section") {
        let name = folded ? "chevron.down" : "chevron.up"
        let palette = ReadingPalette.of(dark: dark)
        #if os(iOS)
        button.setImage(UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)), for: .normal)
        button.tintColor = PlatformColor(hex: palette.muted)
        button.accessibilityLabel = folded ? "Open \(noun)" : "Fold \(noun)"
        #else
        button.image = NSImage(systemSymbolName: name, accessibilityDescription: folded ? "Open \(noun)" : "Fold \(noun)")
        button.contentTintColor = PlatformColor(hex: palette.muted)
        #endif
    }

    #if os(iOS)
    override func layoutSubviews() {
        super.layoutSubviews()
        button.frame = bounds
    }
    #else
    override func layout() {
        super.layout()
        button.frame = bounds
    }
    @objc private func tapped() { onTap() }
    #endif
}

#if os(iOS)
extension FoldButton: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let made = menu() else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in made }
    }
}
#endif

/// Fold all / Open all at the lane's top.
@MainActor
final class FoldBar: InkBaseView {
    var onFold: (Bool) -> Void = { _ in }
    private var anyOpen = true
    #if os(iOS)
    private let button = UIButton(type: .system)
    #else
    private let button = NSButton(title: "", target: nil, action: nil)
    override var isFlipped: Bool { true }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(iOS)
        button.contentHorizontalAlignment = .trailing
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onFold(self.anyOpen)
        }, for: .primaryActionTriggered)
        button.accessibilityIdentifier = "pageWriting.foldAll"
        #else
        button.isBordered = false
        button.target = self
        button.action = #selector(tapped)
        button.setAccessibilityIdentifier("pageWriting.foldAll")
        #endif
        addSubview(button)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(anyOpen: Bool, dark: Bool) {
        self.anyOpen = anyOpen
        let words = anyOpen ? "Fold all" : "Open all"
        let palette = ReadingPalette.of(dark: dark)
        let font = PlatformFont.systemFont(ofSize: 11, weight: .medium)
        #if os(iOS)
        button.setAttributedTitle(NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: PlatformColor(hex: palette.muted)]), for: .normal)
        button.accessibilityLabel = words
        #else
        button.attributedTitle = NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: PlatformColor(hex: palette.muted)])
        button.alignment = .right
        #endif
    }

    #if os(iOS)
    override func layoutSubviews() {
        super.layoutSubviews()
        button.frame = bounds
    }
    #else
    override func layout() {
        super.layout()
        button.frame = bounds
    }
    @objc private func tapped() { onFold(anyOpen) }
    #endif
}

/// One choice on room's ⋯ menu.
struct RoomChoice {
    var title: String
    var symbol: String
    var enabled = true
    var destructive = false
    var run: () -> Void
}

/// Room's grab handle, on its bottom edge: a finger (or the Pencil, or the Mac's pointer) drags it
/// down for more room, up for less, in whole lines. It reports how far it was dragged; the room
/// shows the new size and keeps it on lift. VoiceOver adjusts it two lines at a time.
@MainActor
final class RoomHandle: InkBaseView {
    enum Phase { case began, changed, ended, cancelled }
    static let size = CGSize(width: 72, height: 22)
    var onDrag: (Phase, CGFloat) -> Void = { _, _ in }
    /// +1 more room, -1 less (VoiceOver).
    var onStep: (Int) -> Void = { _ in }
    private var dark = false
    #if os(iOS)
    private var startY: CGFloat = 0
    #else
    private var startY: CGFloat = 0
    override var isFlipped: Bool { true }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(iOS)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        // Takes the touch at once (no wait, no slop), so neither the chapter's scrolling nor the
        // canvas under it gets it.
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        addGestureRecognizer(press)
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        #endif
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(dark: Bool, lines: Int) {
        self.dark = dark
        #if os(iOS)
        accessibilityLabel = "Room's size"
        accessibilityValue = PageWritings.linesLabel(lines)
        accessibilityHint = "Drag down for more room, up for less"
        setNeedsDisplay()
        #else
        setAccessibilityLabel("Room's size: \(PageWritings.linesLabel(lines))")
        toolTip = "Drag to make the room taller or shorter"
        needsDisplay = true
        #endif
    }

    override func draw(_ rect: CGRect) {
        #if os(iOS)
        guard let c = UIGraphicsGetCurrentContext() else { return }
        #else
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        #endif
        let palette = ReadingPalette.of(dark: dark)
        // A grip on a small tab of the page's paper, so it shows over ruled lines and ink.
        let tab = CGRect(x: bounds.midX - 22, y: bounds.maxY - 14, width: 44, height: 12)
        c.addPath(CGPath(roundedRect: tab, cornerWidth: 6, cornerHeight: 6, transform: nil))
        c.setFillColor(PlatformColor(hex: palette.page).cgColor)
        c.setStrokeColor(PlatformColor(hex: palette.rule).cgColor)
        c.setLineWidth(1)
        c.drawPath(using: .fillStroke)
        let grip = CGRect(x: bounds.midX - 12, y: tab.midY - 1.5, width: 24, height: 3)
        c.addPath(CGPath(roundedRect: grip, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
        c.setFillColor(PlatformColor(hex: palette.muted).cgColor)
        c.fillPath()
    }

    #if os(iOS)
    @objc private func pressed(_ g: UILongPressGestureRecognizer) {
        let y = g.location(in: window).y
        switch g.state {
        case .began:
            startY = y
            onDrag(.began, 0)
        case .changed:
            onDrag(.changed, y - startY)
        case .ended:
            onDrag(.changed, y - startY)
            onDrag(.ended, y - startY)
        case .cancelled, .failed:
            onDrag(.cancelled, 0)
        default:
            break
        }
    }

    override func accessibilityIncrement() { onStep(1) }
    override func accessibilityDecrement() { onStep(-1) }
    #else
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }
    override func mouseDown(with event: NSEvent) {
        startY = event.locationInWindow.y
        onDrag(.began, 0)
    }
    override func mouseDragged(with event: NSEvent) { onDrag(.changed, startY - event.locationInWindow.y) }
    override func mouseUp(with event: NSEvent) {
        onDrag(.changed, startY - event.locationInWindow.y)
        onDrag(.ended, startY - event.locationInWindow.y)
    }
    #endif
}

/// Room's ⋯ button at its top right: More room, Less room, Remove room.
@MainActor
final class RoomMenuButton: InkBaseView {
    var choices: () -> [RoomChoice] = { [] }
    #if os(iOS)
    private let button = UIButton(type: .system)
    #else
    private let button = NSButton(title: "", target: nil, action: nil)
    override var isFlipped: Bool { true }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(iOS)
        button.showsMenuAsPrimaryAction = true
        // Built when it opens, from the room as it is then.
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
            done((self?.choices() ?? []).map { c in
                var attributes: UIMenuElement.Attributes = []
                if !c.enabled { attributes.insert(.disabled) }
                if c.destructive { attributes.insert(.destructive) }
                return UIAction(title: c.title, image: UIImage(systemName: c.symbol), attributes: attributes) { _ in c.run() }
            })
        }])
        #else
        button.isBordered = false
        button.target = self
        button.action = #selector(tapped)
        #endif
        addSubview(button)
    }
    required init?(coder: NSCoder) { fatalError() }

    func setIdentifier(_ id: String) {
        #if os(iOS)
        button.accessibilityIdentifier = id
        #else
        button.setAccessibilityIdentifier(id)
        #endif
    }

    func show(dark: Bool, leaf: Bool = false) {
        let palette = ReadingPalette.of(dark: dark)
        #if os(iOS)
        button.setImage(UIImage(systemName: "ellipsis.circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .regular)), for: .normal)
        button.tintColor = PlatformColor(hex: palette.muted)
        button.accessibilityLabel = leaf ? "Leaf: open, rename or remove" : "Room: more, less or remove"
        #else
        button.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: leaf ? "Leaf: open, rename or remove" : "Room: more, less or remove")
        button.contentTintColor = PlatformColor(hex: palette.muted)
        #endif
    }

    #if os(iOS)
    override func layoutSubviews() {
        super.layoutSubviews()
        button.frame = bounds
    }
    #else
    override func layout() {
        super.layout()
        button.frame = bounds
    }
    @objc private func tapped() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for c in choices() {
            let item = ActionMenuItem(WordMenuItem(title: c.title, action: c.run))
            item.image = NSImage(systemSymbolName: c.symbol, accessibilityDescription: nil)
            item.isEnabled = c.enabled
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height), in: self)
    }
    #endif
}

/// The size room will have, shown while its handle is dragged: a dashed outline from the room's top
/// and the number of lines. It takes no touches and moves nothing; the text moves once, on lift.
@MainActor
final class RoomPreview: InkBaseView {
    private let label = TextLine()
    private var dark = false
    #if os(macOS)
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(iOS)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
        #endif
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String, dark: Bool) {
        self.dark = dark
        label.show(text, bold: true, size: 12, dark: dark)
        label.frame = CGRect(x: max(0, bounds.width - 96), y: max(0, bounds.height - 22), width: 90, height: 20)
        #if os(iOS)
        setNeedsDisplay()
        #else
        needsDisplay = true
        #endif
    }

    override func draw(_ rect: CGRect) {
        #if os(iOS)
        guard let c = UIGraphicsGetCurrentContext() else { return }
        #else
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        #endif
        let palette = ReadingPalette.of(dark: dark)
        c.setFillColor(PlatformColor(hex: palette.page).withAlphaComponent(0.55).cgColor)
        c.fill(bounds)
        c.setStrokeColor(PlatformColor(hex: palette.accent).cgColor)
        c.setLineWidth(1.5)
        c.setLineDash(phase: 0, lengths: [6, 4])
        c.stroke(bounds.insetBy(dx: 1, dy: 1))
    }
}

/// A section's typed lines, a line to each of the text's lines, exactly as PageWritings.typedLines
/// wrapped them (a line too long for its width is cut, never wrapped again here).
@MainActor
final class TypedLinesView: InkBaseView {
    private var lines: [String] = []
    private var lineHeight: CGFloat = 27
    private var size: CGFloat = 13
    private var dark = false

    #if os(macOS)
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif
    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(iOS)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
        #endif
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ lines: [String], lineHeight: CGFloat, size: CGFloat, dark: Bool) {
        guard lines != self.lines || lineHeight != self.lineHeight || size != self.size || dark != self.dark else { return }
        self.lines = lines
        self.lineHeight = lineHeight
        self.size = size
        self.dark = dark
        #if os(iOS)
        accessibilityLabel = lines.joined(separator: " ")
        isAccessibilityElement = !lines.isEmpty
        setNeedsDisplay()
        #else
        setAccessibilityLabel(lines.joined(separator: " "))
        setAccessibilityElement(!lines.isEmpty)
        needsDisplay = true
        #endif
    }

    override func draw(_ rect: CGRect) {
        let palette = ReadingPalette.of(dark: dark)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: PlatformFont.systemFont(ofSize: size),
                                                         .foregroundColor: PlatformColor(hex: palette.ink), .paragraphStyle: style]
        for (i, line) in lines.enumerated() {
            // Where a ruled line would be (RulesView rules at 0.82 of a line).
            let y = CGFloat(i) * lineHeight + lineHeight * 0.82 - size * 1.05
            (line as NSString).draw(in: CGRect(x: 0, y: y, width: bounds.width, height: size * 1.3), withAttributes: attributes)
        }
    }
}

#if os(macOS)
/// The lane on the Mac where no section is yet: a click off a gloss types a margin line beside
/// its verse. Over a gloss it isn't there, so the gloss takes the click.
@MainActor
final class LeafTyping: NSView {
    var onType: (CGPoint) -> Void = { _ in }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { NSEvent.modifierFlags.contains(.command) && frame.contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) { onType(convert(event.locationInWindow, from: nil)) }
}

@MainActor
final class LaneTyping: NSView {
    weak var owner: PageWritingLayer?
    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let owner, frame.contains(point) else { return nil }
        // `point` is in the layer's coordinates (this view's superview).
        if owner.glossOpener(at: point) != nil { return nil }
        return self
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: owner?.spec?.editable == true ? .crosshair : .iBeam) }

    override func mouseDown(with event: NSEvent) {
        guard let owner else { return }
        owner.laneClicked(at: owner.convert(event.locationInWindow, from: nil))
    }
}

/// The field a margin line is typed in on the Mac: Return keeps it, ⌥Return starts a new line,
/// Escape leaves the section as it was; clicking away keeps it.
@MainActor
final class TypingField: NSTextField, NSTextFieldDelegate {
    var onDone: (Bool) -> Bool = { _ in true }
    var canFinish: (Bool) -> Bool = { _ in true }
    private var done = false
    private var finishing = false
    // Only refused leaf saves enter here. Keeping the field keeps its latest words and captured
    // destination even when its old reader/window is gone. Success or Escape releases it.
    private static var unsaved: [ObjectIdentifier: TypingField] = [:]
    private static var retrying = false
    static func retryUnsaved() {
        guard !retrying else { return }
        retrying = true
        defer { retrying = false }
        for field in Array(unsaved.values) { field.finish(true) }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isEditable = true
        isBordered = true
        bezelStyle = .roundedBezel
        usesSingleLineMode = false
        lineBreakMode = .byWordWrapping
        cell?.wraps = true
        cell?.isScrollable = false
        setAccessibilityIdentifier("pageWriting.typing")
        delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }

    fileprivate func finish(_ keep: Bool) {
        guard !done, !finishing else { return }
        finishing = true
        defer { finishing = false }
        guard canFinish(keep), onDone(keep) else { Self.unsaved[ObjectIdentifier(self)] = self; return }
        Self.unsaved[ObjectIdentifier(self)] = nil
        done = true
    }

    func keepNow() -> Bool { finish(true); return done }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            finish(true)
            return true
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            textView.insertText("\n", replacementRange: textView.selectedRange())
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            finish(false)
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) { finish(true) }
}
#endif

#if os(iOS)
extension PKCanvasView {
    /// The tool for writing on the page (the margin, room under a verse, the facing page): the
    /// ink bar's Eraser takes a stroke at a time, as the words' eraser takes a whole mark; otherwise
    /// the pen in hand on the Bible, as the page's canvas has it (PageCanvas.tool: the
    /// drawing box's pen, colour and width at the text's size; decision 105), so the margin, the room
    /// and the words are one writing. `pen` nil: the one the reader last set (`ScriptureInks.pagePen`).
    /// Until 0.80.1 these canvases kept the pen even with the Eraser chosen, so erasing wrote instead
    /// (2026-10-16); until 0.81 they had a fine black pen of their own.
    func useWritingTool(em: CGFloat, erasing: Bool, pen: InkPen? = nil) {
        if erasing {
            if !(tool is PKEraserTool) { tool = PKEraserTool(.vector) }
            return
        }
        let ink = PageCanvas.tool(pen ?? ScriptureInks.pagePen, em: em)
        let now = tool as? PKInkingTool
        if now?.inkType != ink.inkType || now?.width != ink.width || now?.color != ink.color { tool = ink }
    }
}
#endif

extension InkBaseView {
    /// Its name for UI tests and VoiceOver's rotor.
    func setWritingID(_ id: String) {
        #if os(iOS)
        accessibilityIdentifier = id
        #else
        setAccessibilityIdentifier(id)
        #endif
    }
}

// MARK: In the chapter's text view

extension PageWritingLayer {
    /// As big as the text view's content, on top of its words, the ink and the glosses (only its
    /// parts take touches); placed again when the text reflowed.
    func fit(in view: InkBaseView, size: CGSize, reflowed: Bool) {
        if superview !== view { view.addSubview(self) }
        let frame = CGRect(origin: .zero, size: size)
        if self.frame != frame {
            self.frame = frame
            relayoutSoon()
        } else if reflowed {
            relayoutSoon()
        }
        #if DEBUG
        writeDebugDump()
        #endif
    }

    #if os(iOS)
    /// The Pencil writes and never scrolls the chapter while there's writing room on it (a finger
    /// scrolls); with a finger drawing (the simulator) the chapter scrolls as before.
    func keepPencilForWriting(in view: UIScrollView) {
        guard let spec, spec.editable, !spec.fingerDraws, !spec.blocks.isEmpty || spec.lane else { return }
        let direct = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        if view.panGestureRecognizer.allowedTouchTypes != direct { view.panGestureRecognizer.allowedTouchTypes = direct }
    }
    #endif
}


/// A leaf block's "Edited on an older device" line. Until lane margin-writing it was also the ↺ every
/// place put at its own corner once it had an earlier version, by itself and under the pen (the author,
/// 2026-12-05: "NOT something just there auto generated"): a place's versions open from the page's
/// Earlier Versions… row now (PageVersions.swift), and nothing here asks about history.
@MainActor
final class HistoryCornerButton: InkBaseView {
    var onTap: () -> Void = {}
    #if os(iOS)
    private let button = UIButton(type: .system)
    #else
    private let button = NSButton(title: "", target: nil, action: nil)
    override var isFlipped: Bool { true }
    #endif
    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(iOS)
        button.addAction(UIAction { [weak self] _ in self?.onTap() }, for: .primaryActionTriggered)
        #else
        button.isBordered = false; button.target = self; button.action = #selector(tapped)
        #endif
        addSubview(button)
    }
    func showOlderDevice() {
        #if os(iOS)
        button.setTitle("Edited on an older device", for: .normal)
        button.contentHorizontalAlignment = .leading
        button.accessibilityLabel = "Edited on an older device. Open drawing"
        button.accessibilityIdentifier = "leaf.olderDevice"
        #else
        button.title = "Edited on an older device"; button.alignment = .left
        button.setAccessibilityLabel("Edited on an older device. Open drawing")
        button.setAccessibilityIdentifier("leaf.olderDevice")
        #endif
    }
    required init?(coder: NSCoder) { fatalError() }
    #if os(iOS)
    override func layoutSubviews() { super.layoutSubviews(); button.frame = bounds }
    #else
    override func layout() { super.layout(); button.frame = bounds }
    @objc private func tapped() { onTap() }
    #endif
}

/// A date under the verse it touched; it opens that occurrence on the existing scroll.
#if os(macOS)
final class SermonMarkButton: NSButton {
    var open: (() -> Void)?
    override init(frame: NSRect) { super.init(frame: frame); target = self; action = #selector(go); isBordered = false; alignment = .left; font = .systemFont(ofSize: 11) }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ date: String, id: String, open: @escaping () -> Void) {
        title = date; image = NSImage(systemSymbolName: "mic", accessibilityDescription: nil); imagePosition = .imageLeading; self.open = open; setAccessibilityIdentifier(id); setAccessibilityLabel("Sermon mark, " + date)
    }
    @objc private func go() { open?() }
}
#else
final class SermonMarkButton: UIButton {
    var open: (() -> Void)?
    override init(frame: CGRect) { super.init(frame: frame); addTarget(self, action: #selector(go), for: .touchUpInside); contentHorizontalAlignment = .left; titleLabel?.font = .systemFont(ofSize: 12); setTitleColor(.secondaryLabel, for: .normal) }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ date: String, id: String, open: @escaping () -> Void) {
        setTitle(date, for: .normal); setImage(UIImage(systemName: "mic"), for: .normal); self.open = open; accessibilityIdentifier = id; accessibilityLabel = "Sermon mark, " + date
    }
    @objc private func go() { open?() }
}
#endif
