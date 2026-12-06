import PencilKit
import SwiftUI
#if os(macOS)
import AppKit
typealias InkBaseView = NSView
#else
import UIKit
typealias InkBaseView = UIView
#endif

// Ink on the chapter's words (Model/ScriptureInk.swift; the newcomer walkthrough's idea 23): a
// layer inside the chapter's text view, so it scrolls with the words, drawing each mark from where
// its word is now. On the iPad, with Reader options › "Apple Pencil writes on the Bible" (on by
// default; Written on the Page's step 1), the Pencil draws on it whenever it touches the text, and a
// finger scrolls and selects as before; the ink bar (the reader's Ink button) only chooses the tool.
// With the option off, or on the Mac, it draws only while the ink bar shows (a finger too, if asked).
// Each go is kept exactly as written, on the word nearest its middle (Model/InkKinds.swift): no
// stroke is turned into a shape, and nothing is redrawn by rule.

/// What the chapter's text view needs to show ink: the chapter's marks and the ink bar's tool.
struct ChapterInk: Equatable {
    /// A finger writes on the page now (Draw with Finger, the ink bar showing), so it doesn't select.
    var fingerWrites: Bool { active && fingerDraws }
    var handwriting: [HandwritingDecoration] = []
    /// Which chapter ("Romans 8"), so a go not yet kept never lands on the next one.
    var chapter = ""
    var historyOwner = ""
    var readOnly = false
    var hasWordReceipts = false
    var pendingWords: Set<String> = []
    var inks: [PlacedInk] = []
    /// The ink bar shows (the Mac's mouse draws only then; on the iPad a finger, when asked).
    var active = false
    var erasing = false
    var color = "red"
    /// The pen in hand: one of the drawing box's, with its colour and size (`color` is its colour).
    var pen = InkPen()
    var fingerDraws = false
    var dark = false
    /// Apple Pencil draws on the chapter with or without the bar (the iPad's Reader option).
    var pencilWrites = false
    /// The highlighter: a stroke highlights the words it crosses, in `highlightColor`.
    var highlighting = false
    var highlightColor = "gold"
    /// The note new marks go into now (a go of ink on the words ends when it changes).
    var note: String? = nil
    /// What the eraser takes (the ink bar's Eraser menu; lane N1).
    var eraserTakes: EraserTakes = .everything
}

/// What the eraser takes on the Bible's page: everything (ink on the words, writing in the margin and
/// room, and the highlights under words it crosses where it took no ink), or one kind only.
enum EraserTakes: String, CaseIterable, Identifiable, Sendable {
    case everything, words, writing, highlights
    var id: String { rawValue }
    /// As the drawing box names its eraser's choices ("Pens Only"…).
    var name: String {
        switch self {
        case .everything: "Everything"
        case .words: "Ink on the Words Only"
        case .writing: "Margin and Room Only"
        case .highlights: "Highlights Only"
        }
    }
    /// The bar's label ("Pens only" in the drawing box).
    var short: String {
        switch self {
        case .everything: "Everything"
        case .words: "Ink only"
        case .writing: "Margin and room only"
        case .highlights: "Highlights only"
        }
    }
    var icon: String {
        switch self {
        case .everything: "square.stack"
        case .words: "pencil.tip"
        case .writing: "text.append"
        case .highlights: "highlighter"
        }
    }
    var takesInk: Bool { self == .everything || self == .words }
    var takesWriting: Bool { self == .everything || self == .writing }
}

/// What the ink layer asks of the reader: keep a mark (ink on a word, as drawn), highlight words,
/// erase a mark, rub words out of their highlights, or the Pencil's double-tap or squeeze.
enum InkEvent {
    /// A go's first stroke: a new mark (its uid made here, so the go's next strokes join it).
    case add(uid: String, verse: Int, start: Int, end: Int, strokes: [InkStroke])
    /// A go's next stroke, added to its mark (lane N1: kept as the Pencil lifts).
    case append(uid: String, strokes: [InkStroke])
    case highlight(InkSpan)
    case erase(String)
    /// The eraser went over these words' letters (one go, in runs of words next to each other).
    case eraseHighlights([InkSpan])
    case toggleEraser
    case handwritingReference(String)
}

struct PendingWordInk {
    var event: InkEvent
    var place: InkPlace?
    var uid: String
}

/// Where words sit in the chapter's text view (TextKit 1's layout manager, which both the Mac's
/// and the iPad's text views use), to place ink and to anchor it.
@MainActor
struct InkGeometry {
    let layout: ChapterLayout
    let manager: NSLayoutManager
    let container: NSTextContainer
    /// The text container's top left in the view.
    let origin: CGPoint

    /// The text has a real width to place ink on: at least two ems. A reader's first update comes
    /// before SwiftUI gives the view a width, and its container is then 1 point wide (a glyph a
    /// line); laying the chapter out there to place ink grew the text view line by line and placed
    /// the ink again from inside TextKit, until the Mac's stack overflowed (lane ink-relayout).
    var hasWidth: Bool { container.size.width >= 2 * em }

    /// The top left of a verse's character at `offset`, and the text's size there (nil until the
    /// text has a real width, `hasWidth`: the marks are placed once it has).
    func place(verse: Int, offset: Int) -> (origin: CGPoint, em: CGFloat)? {
        guard hasWidth, let i = layout.location(verse: verse, offset: offset, end: false), i < layout.text.length else { return nil }
        let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: i, length: 1), actualCharacterRange: nil)
        let r = manager.boundingRect(forGlyphRange: glyphs, in: container)
        let font = layout.text.attribute(.font, at: i, effectiveRange: nil) as? PlatformFont
        return (CGPoint(x: r.minX + origin.x, y: r.minY + origin.y), font?.pointSize ?? 18)
    }

    /// The verses' type size (the layout's body size, else their first piece's font).
    var em: CGFloat {
        if let body = layout.bodyEm { return body }
        guard let first = layout.verseSegments.values.compactMap(\.first).min(by: { $0.range.location < $1.range.location }),
              first.range.location < layout.text.length else { return 18 }
        return (layout.text.attribute(.font, at: first.range.location, effectiveRange: nil) as? PlatformFont)?.pointSize ?? 18
    }

    /// The words as laid out, for the highlighter's words (InkKinds).
    var text: InkKinds.TextLayout { InkKinds.TextLayout(manager: manager, container: container, origin: origin) }

    /// Some characters of the text as verses and offsets (nil when they hold only verse numbers,
    /// headings and footnote letters).
    func span(_ range: NSRange) -> InkSpan? {
        guard let s = layout.selection(for: range) else { return nil }
        return InkSpan(start: s.start, end: s.end, startOffset: s.startOffset ?? 0, endOffset: s.endOffset ?? layout.verseLengths[s.end] ?? 0)
    }

    /// Where a span's words are in the text now (nil for words this layout hasn't).
    func range(_ span: InkSpan) -> NSRange? {
        guard let a = layout.location(verse: span.start, offset: span.startOffset, end: false),
              let b = layout.location(verse: span.end, offset: span.endOffset, end: true), b > a, b <= layout.text.length else { return nil }
        return NSRange(location: a, length: b - a)
    }

    /// The word drawn under a point, on its letters (not the nearest word, as `word(at:)` finds):
    /// where the eraser rubs a highlight off. Nil between lines, in the margin, or on a verse number.
    func wordUnder(_ p: CGPoint, slop: CGFloat = 3) -> (verse: Int, start: Int, end: Int)? {
        manager.ensureLayout(for: container)
        let q = CGPoint(x: p.x - origin.x, y: p.y - origin.y)
        guard manager.numberOfGlyphs > 0 else { return nil }
        let glyph = manager.glyphIndex(for: q, in: container)
        let line = manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        let box = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        // On the glyph across, and within its line's height (a highlight fills the line).
        guard q.x >= box.minX - slop, q.x <= box.maxX + slop, q.y >= line.minY - slop, q.y <= line.maxY + slop else { return nil }
        let i = manager.characterIndexForGlyph(at: glyph)
        guard i < layout.text.length, let s = layout.selection(for: NSRange(location: i, length: 1)),
              let w = ScriptureInks.word(in: verseText(s.start), at: s.startOffset ?? 0) else { return nil }
        return (s.start, w.start, w.end)
    }

    /// Words next to each other in a verse, joined into runs (only spaces and punctuation between
    /// them), in reading order: one erase each, so a stroke along a line is one change to undo.
    func runs(_ words: [(verse: Int, start: Int, end: Int)]) -> [InkSpan] {
        let sorted = Set(words.map { [$0.verse, $0.start, $0.end] }).sorted { $0.lexicographicallyPrecedes($1) }
        var runs: [InkSpan] = []
        for w in sorted {
            if var last = runs.last, last.end == w[0] {
                let text = verseText(w[0]) as NSString
                let gap = w[1] >= last.endOffset && w[1] <= text.length ? text.substring(with: NSRange(location: last.endOffset, length: w[1] - last.endOffset)) : "x"
                if gap.allSatisfy({ !$0.isLetter && !$0.isNumber }) {
                    last.endOffset = max(last.endOffset, w[2])
                    runs[runs.count - 1] = last
                    continue
                }
            }
            runs.append(InkSpan(start: w[0], end: w[0], startOffset: w[1], endOffset: w[2]))
        }
        return runs
    }

    /// A verse's text, as the layout holds it (its pieces in order).
    func verseText(_ n: Int) -> String {
        (layout.verseSegments[n] ?? []).map { (layout.text.string as NSString).substring(with: $0.range) }.joined()
    }

    /// Where each verse stands: the top of its first line and the foot of its last, in the view's
    /// points, for the glosses beside them (MarginGlosses.swift; PageMargins.swift places them).
    func verseSpans() -> [Int: VerseSpan] {
        manager.ensureLayout(for: container)
        var spans: [Int: VerseSpan] = [:]
        for (verse, range) in layout.verseRanges where range.length > 0 && NSMaxRange(range) <= layout.text.length {
            let first = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: range.location), effectiveRange: nil)
            let last = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: NSMaxRange(range) - 1), effectiveRange: nil)
            spans[verse] = VerseSpan(top: first.minY + origin.y, bottom: max(first.maxY, last.maxY) + origin.y)
        }
        return spans
    }

    /// The word nearest a point of the view: its verse and UTF-16 offsets in the verse.
    func word(at p: CGPoint) -> (verse: Int, start: Int, end: Int)? {
        manager.ensureLayout(for: container)
        var fraction: CGFloat = 0
        let i = manager.characterIndex(for: CGPoint(x: p.x - origin.x, y: p.y - origin.y), in: container,
                                       fractionOfDistanceBetweenInsertionPoints: &fraction)
        // The nearest character of a verse's words (not a verse number, heading or footnote letter).
        for d in 0..<60 {
            for j in (d == 0 ? [i] : [i - d, i + d]) where j >= 0 && j < layout.text.length {
                guard let s = layout.selection(for: NSRange(location: j, length: 1)) else { continue }
                let text = verseText(s.start)
                guard let w = ScriptureInks.word(in: text, at: s.startOffset ?? 0) else { continue }
                return (s.start, w.start, w.end)
            }
        }
        return nil
    }
}

/// The ink layer in the chapter's text view: a layer for each mark, placed from its word and drawn
/// exactly as written (decision 106: nothing is turned into a ruled line or an oval). On
/// the iPad every mark is drawn by PencilKit, as the drawing box's page draws its strokes (the same
/// conversion and renderer), and the pen (the ball pen) and the pencil write on PencilKit's
/// own canvas over the page (PageCanvas), so a line on the Bible is the line on the note's page
/// (decision 105). The brush, a pen with its own feel or line style, the highlighter and the eraser
/// come through the layer's own Pencil recognizer, the brush drawn as the box's OwnInk draws it. The
/// Mac draws with the box's StrokeArt, as its drawing box does.
@MainActor
final class ScriptureInkLayer: InkBaseView {
    var geometry: () -> InkGeometry? = { nil }
    var onEvent: (InkEvent) -> Void = { _ in }
    /// Save acknowledgement for word strokes, independent of the next SwiftUI projection.
    var onKeep: ((InkEvent) -> [InkStroke]?)?
    private(set) var ink = ChapterInk()
    private let handwritingArt = HandwritingReferenceArt()
    private var marks: [String: InkStrokesLayer] = [:]
    /// Each placed mark's strokes in the view's points, and the box round them (with the eraser's
    /// reach), for erasing: the eraser looks only at marks whose box it's in.
    private var placedPaths: [String: [[CGPoint]]] = [:]
    private var placedBoxes: [String: CGRect] = [:]
    /// The stroke under way with the layer's own ink (the brush, a pen with its own feel, the
    /// highlighter), in the view's points, and the pen writing it. Since lane N1 each stroke is kept
    /// the moment it lifts (`routeOwn`), never held for a pause.
    private var pen: PenInk? {
        didSet { if (pen == nil) != (oldValue == nil) { penSince = pen == nil ? nil : Date() } }
    }
    /// When the stroke under way began (a stroke that never ended holds nothing still for long).
    private var penSince: Date?
    private var predicted: [[Double]] = []
    /// The highlighter's stroke began in a room or the lane: it writes there with the pen in hand.
    private var penInWriting = false
    private let pendingLayer = InkStrokesLayer()
    private var erasedHere = Set<String>()
    /// Marks the eraser took in this go: hidden at once, asked to go when it lifts. Until 0.81 each
    /// mark it touched saved the study and redrew the reader there and then, and every Pencil sample
    /// looked at every point of every mark: the eraser lagged (the author, 2026-10-16).
    private var erasing: [String] = []
    /// Writing in rooms and margin sections the eraser took in this go, by record (hidden at once,
    /// kept off when it lifts, StrokeOps' removal), with each record's drawing as the eraser saw it.
    private var erasingWriting: [String: [DrawingData.Stroke]] = [:]
    /// Writing the eraser took before it was kept (its ops), in this go.
    private var erasingPending: Set<UUID> = []
    private var erasingSeen: [String: Data] = [:]
    /// The eraser's go: one earlier version per record per go (StrokeOps).
    private var eraserGo = UUID()
    #if os(iOS)
    /// The finger whose stroke this layer's own touches took (Draw with Finger with the bar showing).
    private weak var ownFinger: UITouch?
    /// Where and when that finger began on a gloss, its stroke not begun yet (a tap opens the gloss).
    private var onGloss: (point: CGPoint, time: TimeInterval)?
    #endif
    /// Eraser's reach round its point, in the view's points.
    static let eraserReach: CGFloat = 12
    /// Words the eraser went over in this go (their highlights are rubbed off when it lifts).
    private var rubbed: [(verse: Int, start: Int, end: Int)] = []
    /// Where the eraser last looked for a word under it (one look every few points).
    private var lastRub: CGPoint?
    /// This go of the eraser took ink: it leaves highlights alone (rubbing an underline off doesn't
    /// take the highlight under it as well).
    private var tookInk = false
    /// Where the eraser last was in this go: the path between it and the next point is erased too
    /// (a fast stroke's samples can be far apart, and words between them were left highlighted).
    private var lastErase: CGPoint?
    /// The page's writing (rooms and margin sections, a sibling in the text view): strokes that
    /// began there are kept there (lane N1).
    weak var writing: PageWritingLayer?

    /// A go of ink on the words: strokes with less than `ScriptureInks.pause` between them are one
    /// mark (an arrow's shaft and head), each kept as it lifts (its first makes the mark, the rest
    /// are added to it) and placed from that mark's word.
    private struct Go {
        var uid: String
        var origin: CGPoint
        var em: CGFloat
        var strokes: Int
        var points: Int
        var last: Date
        var chapter: String
        var note: String?
        var tool: String
        /// The layout its word's place was taken from (`layoutGeneration`).
        var generation: Int
    }
    private var go: Go?
    /// Each placing of the marks from a new layout (the text reflowed, another chapter or size).
    private(set) var layoutGeneration = 0

    /// The page as it was when the stroke under way began. A stroke's points are that page's, so it's
    /// kept against it: where it goes beside the text (`targets`), and, if the text reflowed while the
    /// Pencil was down (the window resized, the iPad turned), the word under its start. Codex's review
    /// of the N1 branch: both were looked up at lift, so a reflow mid-stroke sent it elsewhere.
    struct Begun {
        var targets: PageWritingTargets?
        /// The page's writing as it was (its chapter and note, where an op goes): a stroke begun in
        /// the margin is kept there even if the margin went before the lift (a tile narrowed, the
        /// Pen turned off; Codex's plan review of lane Write on the Bible).
        var spec: PageWritingSpec?
        var generation: Int
        var word: (verse: Int, start: Int, end: Int, origin: CGPoint, em: CGFloat)?
        var point: CGPoint? = nil
        var at = Date()
    }
    /// The layer's own pen's stroke under way (one at a time).
    private var ownBegun: Begun?
    /// The stroke under way began with the Eraser (and when).
    private var erasingGo = false {
        didSet { if erasingGo != oldValue { eraserSince = erasingGo ? Date() : nil } }
    }
    private var eraserSince: Date?
    /// PencilKit's strokes begun and not yet handed off, oldest first: a stroke can begin before the
    /// last one is handed over, and each keeps its own (Codex's second review of the N1 branch).
    private var canvasBegun: [Begun] = []

    /// The page now, for a stroke beginning at `p` (this layer's points; nil when not known).
    func snapshot(at p: CGPoint?) -> Begun {
        var word: (verse: Int, start: Int, end: Int, origin: CGPoint, em: CGFloat)?
        if let p, let g = geometry(), let w = g.word(at: p), let at = g.place(verse: w.verse, offset: w.start) {
            word = (w.verse, w.start, w.end, at.origin, at.em)
        }
        return Begun(targets: writing?.targets(), spec: writing?.spec, generation: layoutGeneration, word: word, point: p)
    }

    /// The snapshot of the PencilKit stroke begun at `made` (its path's creation date): the one begun
    /// nearest then, within a second, taken off with any older ones (strokes PencilKit dropped).
    func canvasBegun(for made: Date) -> Begun? {
        guard let i = canvasBegun.indices.min(by: { abs(canvasBegun[$0].at.timeIntervalSince(made)) < abs(canvasBegun[$1].at.timeIntervalSince(made)) }),
              abs(canvasBegun[i].at.timeIntervalSince(made)) < 1 else { return nil }
        let found = canvasBegun[i]
        canvasBegun.removeFirst(i + 1)
        return found
    }

    /// A PencilKit stroke began, the page as `begun` says (a few kept at most).
    func canvasStrokeBegins(_ begun: Begun) {
        canvasBegun.append(begun)
        if canvasBegun.count > 8 { canvasBegun.removeFirst(canvasBegun.count - 8) }
    }

    /// Where a stroke goes beside the text: the page's targets as they were when it began.
    private func routingTargets(_ begun: Begun?) -> PageWritingTargets? { begun.map(\.targets) ?? writing?.targets() }
    /// Marks drawn as written in this session (`origin` and `em`: the word's place and the type's
    /// size then; a mark moves and grows with its word), kept or still being kept (drawn either way,
    /// so nothing changes when the Pencil lifts).
    private struct LiveInk {
        var drawn: [DrawingData.Stroke]
        var acknowledged = 0
        var saved: [InkStroke] = []
        var origin: CGPoint
        var em: CGFloat
        #if os(iOS)
        /// PencilKit's own strokes as written (the sheet's), drawn in place of the format's.
        var pencil: [PKStroke?]
        #endif
    }
    private var live: [String: LiveInk] = [:]
    #if os(iOS)
    /// Apple Pencil on the chapter (on the text view, so it sees the Pencil wherever it touches the
    /// text), and the other gestures' own touch types, kept to give them back.
    let pencil = PencilInkRecognizer()
    let originalTouchTypes = NSMapTable<UIGestureRecognizer, NSArray>.weakToStrongObjects()
    /// When the Pencil last touched the chapter (its double-tap or squeeze is the Bible's then).
    var lastPencil: Date? { didSet { restHand(); PencilActivity.last = lastPencil } }
    /// The hand holding the Pencil rests on the glass: for a moment after the Pencil's last touch, with the
    /// Pen on, a finger's touch selects nothing (`restHand`).
    var handResting = false
    var handRestEnds = Date.distantPast
    /// When the Pencil last wrote on the page beside the words (the facing page's room): its
    /// double-tap there turns the eraser on or off as well.
    static var pencilOnPage: Date?
    /// The page's one PencilKit canvas (PageCanvas) for the pen (the ball pen) and the pencil.
    let canvas = PageCanvas()
    /// The canvas writes now: the pen in hand is one PencilKit writes (not the eraser or the highlighter).
    private(set) var canvasOn = false
    #endif

    #if os(macOS)
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(pendingLayer)
    }
    #else
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = false
        isUserInteractionEnabled = false
        layer.addSublayer(pendingLayer)
        accessibilityIdentifier = "scriptureInk"
        pencil.layer = self
        canvas.takes = { [weak self] type, point in self?.canvasTakes(type, at: point) ?? false }
        canvas.onControl = { PencilInkRecognizer.inWritingLayer($0) }
        canvas.onBegin = { [weak self] p in
            if let self { HandwritingIndex.current?.writing(self, true) }
            guard let self else { return }
            self.lastPencil = .now
            self.canvasStrokeBegins(self.snapshot(at: p.map { self.canvas.convert($0, to: self) }))
        }
        canvas.onStrokes = { [weak self] strokes in self?.route(strokes) }
        canvas.onIdle = { [weak self] in self?.canvasIdle() }
    }
    #endif
    required init?(coder: NSCoder) { fatalError() }

    private var host: CALayer? { layer }

    /// The screen's pixels to the point, for the marks' drawings.
    var scale: CGFloat {
        #if os(macOS)
        window?.backingScaleFactor ?? 2
        #else
        max(traitCollection.displayScale, 1)
        #endif
    }

    /// The Pencil writes on the whole page now (the iPad's Reader option, or the ink bar showing).
    private var pageOn: Bool { ink.pencilWrites || ink.active }

    /// Whether the Pencil writes at a point (the view's): anywhere when it writes on the page, else
    /// in a room or the lane only.
    func takesPencil(at p: CGPoint) -> Bool { !ink.readOnly && (pageOn || writing?.targets()?.takes(p) == true) }

    #if os(iOS)
    /// A stroke or an eraser pass is under way (the recognizer's or this layer's own), or this layer
    /// holds a finger (one waiting on a gloss too): no other starts until it ends (Codex's reviews of
    /// the Draw with Finger rule: a second finger restarted the first's stroke or took over its
    /// eraser pass, and a finger waiting on a gloss restarted a Pencil stroke when it moved).
    var busy: Bool { pen != nil || erasingGo || ownFinger != nil }
    #endif

    /// New marks, the tool, the colour or the appearance: redrawn when they changed. When only marks
    /// came or went on the same chapter (a stroke kept, a mark erased), only those are placed: the
    /// text didn't move, so nothing else did (lane N1; before, every mark was placed again).
    func update(_ new: ChapterInk) {
        if !new.historyOwner.isEmpty {
            HistoryCanvasRegistry.gates[new.historyOwner] = { [weak self] completion in
                guard let self else { completion(); return }
                self.afterStroke {
                    guard self.writing?.finishPendingTyping() != false else { return }
                    completion()
                }
            }
        }
        #if os(iOS)
        // The bar hid (Done) with a finger still drawing here: its stroke is kept now, as drawn, and
        // its later touches go nowhere (Codex's review of the Draw with Finger rule: the lift was
        // refused, the stroke lost and the page's updates held back a minute).
        if !new.active, ownFinger != nil {
            ownFinger = nil
            if onGloss != nil { onGloss = nil } else { ended() }
        }
        #else
        // The Pen turned off with the mouse still down: the stroke (or eraser pass) is kept now, as
        // drawn; the mouse-up after it keeps nothing more (lane Write on the Bible).
        if !new.active, ink.active, pen != nil || erasingGo, new.chapter == ink.chapter { ended() }
        #endif
        ReaderWork.count(new.inks == ink.inks ? "inkUpdatesSame" : "inkUpdatesNew")
        let onlyMarks = new.inks != ink.inks && new.dark == ink.dark && new.chapter == ink.chapter && new.handwriting == ink.handwriting && new.active == ink.active
        let changed = !onlyMarks && (new.dark != ink.dark || new.chapter != ink.chapter || new.handwriting != ink.handwriting || new.active != ink.active)
        let previous = ink.inks
        // Marks the eraser took in this go stay hidden until it lifts and they're gone.
        if new.inks != ink.inks { erasedHere = Set(erasing) }
        if new.hasWordReceipts {
            for id in Array(live.keys) where !new.pendingWords.contains(id) {
                guard var written = live[id] else { continue }
                written.acknowledged = written.drawn.count
                live[id] = written
            }
        }
        // Another chapter: the stroke under way belonged to the one before (dropped, never put on
        // this one); what was kept is kept.
        if new.chapter != ink.chapter {
            HandwritingIndex.current?.writing(self, false)
            pen = nil
            predicted = []
            go = nil
            live = [:]
            #if os(iOS)
            canvas.clear()
            #endif
        }
        // A go ends with another tool, note or chapter, an Undo (its mark gone) or the eraser.
        if let g = go, g.note != new.note || new.erasing || new.highlighting != ink.highlighting || new.pen != ink.pen || new.color != ink.color
            || (ink.inks.contains { $0.id == g.uid } && !new.inks.contains { $0.id == g.uid }) {
            go = nil
        }
        // A new eraser go.
        if new.erasing && !ink.erasing { eraserGo = UUID() }
        ink = new
        #if os(iOS)
        // The layer takes touches only for a finger drawing with its own ink (the ink bar's "Draw
        // with Finger"); the Pencil comes through `pencil` or the canvas.
        configureCanvas()
        isUserInteractionEnabled = new.active && new.fingerDraws && !ScriptureInks.fingerIsPencil && !canvasOn
        #endif
        if changed { relayout() } else if onlyMarks { place(changedFrom: previous) }
    }

    /// Places only the marks added or changed since `old`, and takes away the ones gone.
    private func place(changedFrom old: [PlacedInk]) {
        let began = CFAbsoluteTimeGetCurrent()
        defer { ReaderWork.add("inkMarksPlaced", since: began) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let g = geometry() else { return }
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Set(ink.inks.map(\.id))
        for id in before.keys where !now.contains(id) {
            marks[id]?.removeFromSuperlayer()
            marks[id] = nil
            placedPaths[id] = nil
            placedBoxes[id] = nil
        }
        for mark in ink.inks where before[mark.id] != mark && !erasedHere.contains(mark.id) {
            guard let at = g.place(verse: mark.verse, offset: mark.offset) else { continue }
            let placed = Self.strokes(of: mark, at: at, in: g)
            guard !placed.isEmpty else { continue }
            seenKept.insert(mark.id)
            let layer = marks[mark.id] ?? newMarkLayer(mark.id)
            layer.isHidden = false
            if let written = pendingLive(for: mark) {
                show(written, in: layer, id: mark.id, at: at)
            } else {
                #if os(iOS)
                layer.showPencil(Self.pencilStrokes(placed), signature: Self.signature(placed), dark: ink.dark, scale: scale)
                #else
                layer.show(placed.map { InkArt(stroke: $0) }, dark: ink.dark, scale: scale)
                #endif
            }
            let paths = placed.map { $0.points.map { CGPoint(x: $0[0], y: $0[1]) } }
            placedPaths[mark.id] = paths
            placedBoxes[mark.id] = Self.box(paths, reach: Self.eraserReach + 2)
        }
        live = live.filter { now.contains($0.key) || !seenKept.contains($0.key) }
        // The UI tests' dump says what was placed (the writing layer writes it), once this is counted.
        DispatchQueue.main.async { [weak self] in self?.writing?.writeDebugDump() }
    }

    /// A stroke is under way on the page (the canvas's or the layer's own): structural changes to
    /// the text (a room grown, a highlight) wait until it lifts (lane N1).
    var strokeUnderWay: Bool {
        #if os(iOS)
        if canvas.awaitingStroke { return true }
        if canvas.writing, let since = canvasBegun.last?.at, Date().timeIntervalSince(since) < 60 { return true }
        #endif
        // A minute at most: a stroke whose end never came (a cancelled touch lost on the way) doesn't
        // keep the text still for good. The eraser's go counts too (its highlights are words of the
        // page it began on; data-safety review of N1).
        guard pen != nil || erasingGo, let since = penSince ?? eraserSince else { return false }
        return Date().timeIntervalSince(since) < 60
    }
    /// Run once no stroke is under way (the text view's waiting update); at the latest when a stroke
    /// is no longer counted as under way (a minute), even if its end never came.
    var whenIdle: (() -> Void)? {
        didSet {
            guard whenIdle != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 61) { [weak self] in self?.idleNow() }
        }
    }
    private var historyIdle: [() -> Void] = []
    func afterStroke(_ run: @escaping () -> Void) {
        if !strokeUnderWay { run(); return }
        historyIdle.append(run)
        DispatchQueue.main.asyncAfter(deadline: .now() + 61) { [weak self] in self?.idleNow() }
    }
    private func idleNow() {
        if !strokeUnderWay { HandwritingIndex.current?.writing(self, false) }
        guard !strokeUnderWay else { return }
        let layout = whenIdle, kept = historyIdle
        whenIdle = nil; historyIdle.removeAll()
        DispatchQueue.main.async { layout?(); for run in kept { run() } }
    }

    /// A placing of the marks is under way (`relayout`), and another was asked for during it.
    private var relayingOut = false
    private var relayoutAgain = false

    /// Places every mark again from where its words are now (the text laid out afresh: another
    /// size, width or chapter). A mark whose strokes are the same where it now stands is moved,
    /// not drawn again. Never re-entered: placing a mark lays the text out, the text view grows,
    /// and its `setFrameSize` asks for a placing again from inside TextKit's layout; that one runs
    /// once, on the main queue's next turn, after this one (lane ink-relayout: a fresh Mac reader
    /// with ink nested this 7,497 times for Romans 8 and overflowed the stack).
    func relayout() {
        guard !relayingOut else {
            relayoutAgain = true
            return
        }
        relayingOut = true
        defer {
            relayingOut = false
            if relayoutAgain {
                relayoutAgain = false
                DispatchQueue.main.async { [weak self] in self?.relayout() }
            }
        }
        let began = CFAbsoluteTimeGetCurrent()
        defer { ReaderWork.add("inkPlacements", since: began) }
        layoutGeneration += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let g = geometry() else { return }
        handwritingArt.show(ink.handwriting, geometry: g, writing: writing?.targets(), host: self, penOn: ink.active) { [weak self] id in
            self?.onEvent(.handwritingReference(id))
        }
        var seen = Set<String>()
        placedPaths = [:]
        placedBoxes = [:]
        let scale = scale
        for mark in ink.inks where !erasedHere.contains(mark.id) {
            guard let at = g.place(verse: mark.verse, offset: mark.offset) else { continue }
            let placed = Self.strokes(of: mark, at: at, in: g)
            guard !placed.isEmpty else { continue }
            seen.insert(mark.id)
            let layer = marks[mark.id] ?? {
                let made = InkStrokesLayer()
                host?.insertSublayer(made, below: pendingLayer)
                marks[mark.id] = made
                return made
            }()
            layer.isHidden = false
            seenKept.insert(mark.id)
            if let written = pendingLive(for: mark) {
                // The strokes as written (this session's), moved and sized with their word.
                show(written, in: layer, id: mark.id, at: at)
            } else {
                #if os(iOS)
                layer.showPencil(Self.pencilStrokes(placed), signature: Self.signature(placed), dark: ink.dark, scale: scale)
                #else
                layer.show(placed.map { InkArt(stroke: $0) }, dark: ink.dark, scale: scale)
                #endif
            }
            let paths = placed.map { $0.points.map { CGPoint(x: $0[0], y: $0[1]) } }
            placedPaths[mark.id] = paths
            placedBoxes[mark.id] = Self.box(paths, reach: Self.eraserReach + 2)
        }
        // Marks written and not yet back from the study (a moment, or a failed save): drawn where
        // they were written.
        for (id, written) in live where !ink.readOnly && !seen.contains(id) && !seenKept.contains(id) && written.acknowledged < written.drawn.count {
            seen.insert(id)
            show(written, in: marks[id] ?? newMarkLayer(id), id: id, at: (written.origin, written.em))
        }
        for (id, layer) in marks where !seen.contains(id) {
            layer.removeFromSuperlayer()
            marks[id] = nil
        }
        // Kept marks gone (erased, undone) let go of their strokes as written.
        let kept = Set(ink.inks.map(\.id))
        live = live.filter { kept.contains($0.key) || !seenKept.contains($0.key) }
        drawPending()
    }

    /// Marks that have come back from the study at least once (a mark not among them is still being kept).
    private var seenKept = Set<String>()

    private func newMarkLayer(_ id: String) -> InkStrokesLayer {
        let made = InkStrokesLayer()
        host?.insertSublayer(made, below: pendingLayer)
        marks[id] = made
        return made
    }

    private func acknowledge(_ uid: String, strokes: [InkStroke]) {
        guard var written = live[uid] else { return }
        written.acknowledged = written.drawn.count
        written.saved = strokes
        live[uid] = written
    }
    private func emitWord(_ event: InkEvent, uid: String) -> Bool {
        if let onKeep {
            guard let strokes = onKeep(event) else { return false }
            acknowledge(uid, strokes: strokes)
            return true
        }
        onEvent(event)
        return false
    }
    private func projectedLive(_ written: LiveInk, strokes: [InkStroke], includingPending: Bool) -> LiveInk {
        var shown = written
        let tail = includingPending ? Array(written.drawn.dropFirst(written.acknowledged)) : []
        shown.drawn = strokes.map { $0.drawn(origin: written.origin, em: written.em) } + tail
        #if os(iOS)
        let kept = written.drawn.map { Self.kept($0, from: (written.origin, written.em)) }
        let originals: [PKStroke?] = strokes.map { stroke in kept.firstIndex(of: stroke).flatMap { written.pencil[$0] } }
        shown.pencil = originals + (includingPending ? Array(written.pencil.dropFirst(written.acknowledged)) : [])
        #endif
        return shown
    }
    /// A committed live picture is never evidence for a date projection or Bring Back. Keep
    /// only the unacknowledged tail, adding it to exactly the projected committed strokes.
    private func pendingLive(for mark: PlacedInk) -> LiveInk? {
        guard var written = live[mark.id] else { return nil }
        let kept = written.drawn.map { Self.kept($0, from: (written.origin, written.em)) }
        if mark.strokes.count <= kept.count && Array(kept.prefix(mark.strokes.count)) == mark.strokes {
            written.acknowledged = max(written.acknowledged, mark.strokes.count)
            live[mark.id] = written
        }
        guard !ink.readOnly, written.acknowledged < written.drawn.count else { return nil }
        return projectedLive(written, strokes: mark.strokes, includingPending: true)
    }

    /// A mark's strokes as written, moved and sized with its word (`at`: where the word is now).
    private func show(_ written: LiveInk, in layer: InkStrokesLayer, id: String, at: (origin: CGPoint, em: CGFloat)) {
        layer.isHidden = false
        let k = at.em / max(written.em, 1)
        let t = CGAffineTransform(translationX: -written.origin.x, y: -written.origin.y)
            .concatenating(CGAffineTransform(scaleX: k, y: k))
            .concatenating(CGAffineTransform(translationX: at.origin.x, y: at.origin.y))
        #if os(iOS)
        // PencilKit's own strokes where the sheet wrote them, the format's for the layer's own pens.
        let strokes = zip(written.pencil, written.drawn).flatMap { pk, drawn -> [PKStroke] in
            if let pk {
                var moved = pk
                moved.transform = pk.transform.concatenating(t)
                return [moved]
            }
            return Self.pencilStrokes([Self.moved(drawn, by: t, k: k)])
        }
        layer.showPencil(strokes, signature: "live \(id) " + Self.signature(written.drawn.map { Self.moved($0, by: t, k: k) }),
                         dark: ink.dark, scale: scale)
        #else
        layer.show(written.drawn.map { InkArt(stroke: Self.moved($0, by: t, k: k)) }, dark: ink.dark, scale: scale)
        #endif
    }

    /// A stroke in the view's points moved by `t` (its size scaled by `k`).
    static func moved(_ s: DrawingData.Stroke, by t: CGAffineTransform, k: CGFloat) -> DrawingData.Stroke {
        var out = s
        out.points = s.points.map { p in
            let q = CGPoint(x: p[0], y: p.count > 1 ? p[1] : 0).applying(t)
            return [Double(q.x), Double(q.y), p.count > 2 ? p[2] : 0.5]
        }
        out.size = s.size * Double(k)
        return out
    }

    /// Round a mark's lines, with `reach` round them.
    static func box(_ paths: [[CGPoint]], reach: CGFloat) -> CGRect {
        var r = CGRect.null
        for p in paths.joined() { r = r.union(CGRect(origin: p, size: .zero)) }
        return r.isNull ? .null : r.insetBy(dx: -reach, dy: -reach)
    }

    /// A mark's strokes in the view now, in the shared format (the view's points): exactly as
    /// drawn, from its word (`at`), whatever its kind. An underline or a loop kept before 0.81.1 is
    /// drawn from its own strokes too, never as ruled lines or ovals (decision 106).
    static func strokes(of mark: PlacedInk, at: (origin: CGPoint, em: CGFloat), in g: InkGeometry) -> [DrawingData.Stroke] {
        mark.strokes.map { $0.drawn(origin: at.origin, em: at.em) }
    }

    /// A mark's lines in the view now, as points (for erasing, and the tests).
    static func paths(of mark: PlacedInk, at: (origin: CGPoint, em: CGFloat), in g: InkGeometry) -> [[CGPoint]] {
        strokes(of: mark, at: at, in: g).map { $0.points.map { CGPoint(x: $0[0], y: $0[1]) } }
    }

    /// The format's strokes in the view's points as PencilKit draws them on the drawing box's page
    /// (PencilConversion: the pens' widths from their pressure, the brush's styled ink).
    static func pencilStrokes(_ strokes: [DrawingData.Stroke]) -> [PKStroke] {
        PencilConversion.pencilKit(DrawingData(width: Int(DrawingFormat.width), height: DrawingFormat.maxHeight, paper: "plain", strokes: strokes),
                                   width: DrawingFormat.width).strokes
    }

    /// What a mark's strokes look like wherever they are: each point from the first, its pen, colour
    /// and size (a mark moved by a reflow keeps its picture; InkStrokesLayer.showPencil).
    static func signature(_ strokes: [DrawingData.Stroke]) -> String {
        guard let first = strokes.first?.points.first, first.count >= 2 else { return "empty" }
        var hasher = Hasher()
        for s in strokes {
            hasher.combine(s.tool); hasher.combine(s.color); hasher.combine(s.dash); hasher.combine(Int((s.size * 100).rounded()))
            for p in s.points where p.count >= 2 {
                hasher.combine(Int(((p[0] - first[0]) * 100).rounded()))
                hasher.combine(Int(((p[1] - first[1]) * 100).rounded()))
                hasher.combine(Int(((p.count > 2 ? p[2] : 0.5) * 100).rounded()))
            }
        }
        return "f \(strokes.count) \(hasher.finalize())"
    }

    /// The go being drawn, in a layer over what's showing of the chapter (never the whole chapter's
    /// height: its drawing would be far too big to keep).
    private func drawPending() {
        var art: [InkArt] = []
        if var stroke = pen?.stroke {
            stroke.points += predicted
            art.append(InkArt(stroke: stroke, hex: highlightHex))
        }
        if art.isEmpty {
            pendingLayer.show([], dark: ink.dark, scale: scale, frame: .zero)
            return
        }
        pendingLayer.show(art, dark: ink.dark, scale: scale, frame: visibleArea)
    }

    /// The highlighter's colour while its stroke is drawn (wide and see-through, as the box's
    /// highlighter is), or nil for a pen's own colour.
    private var highlightHex: String? {
        guard ink.highlighting && !ink.erasing && !penInWriting else { return nil }
        let shades = ChapterLayout.highlightColors[ink.highlightColor] ?? ChapterLayout.highlightColors["gold"]!
        return ink.dark ? shades.dark : shades.light
    }

    /// What shows of the chapter, in this layer's points (it's as tall as the chapter, inside the
    /// text view's scrolling), with a margin round it.
    private var visibleArea: CGRect {
        #if os(macOS)
        let shown = visibleRect
        #else
        let shown = superview.map { convert($0.bounds, from: $0) } ?? bounds
        #endif
        return shown.insetBy(dx: -40, dy: -40).intersection(bounds.insetBy(dx: -40, dy: -40))
    }

    static func color(_ name: String, dark: Bool) -> CGColor {
        let shades = DrawingFormat.shades(name)
        return PlatformColor(hex: dark ? shades.dark : shades.light).cgColor
    }

    // MARK: Drawing and erasing

    /// The pen touched down: `pressure` 0–1 from Apple Pencil (nil for a finger or a mouse),
    /// `time` its timestamp (the brush reads speed where there's no pressure).
    func began(_ p: CGPoint, pressure: Double? = nil, time: Double? = nil) {
        HandwritingIndex.current?.writing(self, true)
        // A stroke ends as it began, whatever tool is chosen meanwhile (`erasingGo`).
        erasingGo = ink.erasing
        if erasingGo { lastErase = nil; lastRub = nil; erase(at: p); return }
        ownBegun = snapshot(at: p)
        let em = geometry()?.em ?? 18
        // The highlighter begun in a room or the lane writes there with the pen in hand (as the
        // room's and the margin's own canvases did before lane N1).
        penInWriting = ink.highlighting && writing?.targets()?.takes(p) == true
        if ink.highlighting && !penInWriting {
            // The highlighter: a wide, even, see-through stroke over the words it crosses.
            var marker = PenInk(mode: .marker, color: "gold", size: Double(em) * 1.05, dash: nil, feel: DrawingTools.Feel(), pressure: false)
            marker.leastStep = 0.8
            pen = marker
        } else {
            var hand = self.ink.pen
            hand.color = self.ink.color
            var ink = hand.ink(em: em, pressure: pressure != nil)
            ink.leastStep = 0.6
            pen = ink
        }
        predicted = []
        pen?.add(x: Double(p.x), y: Double(p.y), pressure: pressure, time: time)
        drawPending()
    }

    func moved(_ p: CGPoint, pressure: Double? = nil, time: Double? = nil) {
        if erasingGo { erase(at: p); return }
        guard pen != nil else { return }
        pen?.add(x: Double(p.x), y: Double(p.y), pressure: pressure, time: time)
    }

    /// Where the pen is expected next (Apple Pencil's predicted touches), drawn ahead of it so the
    /// line keeps up with the tip; never kept.
    func predict(_ points: [CGPoint], pressure: Double?) {
        guard pen != nil else { return }
        predicted = points.map { [Double($0.x), Double($0.y), pressure ?? 0.5] }
    }

    /// The touches of one moment are in: drawn once.
    func show() {
        guard pen != nil else { return }
        drawPending()
    }

    /// The pen lifted: the stroke is kept now, where it began (lane N1: never held for a pause).
    func ended() {
        // As it began: the Eraser chosen with the Pencil down (or the pen chosen mid-erase) changes
        // the next stroke, not this one. Codex's second review of the N1 branch: the pen's stroke was
        // left open, holding the text still.
        if erasingGo {
            erasingGo = false
            finishErasing()
            return idleNow()
        }
        guard let done = pen?.finished() else { return idleNow() }
        pen = nil
        predicted = []
        drawPending()
        let begun = ownBegun
        ownBegun = nil
        if !done.points.isEmpty { routeOwn(done, begun: begun) }
        idleNow()
    }

    /// The stroke under way, if any, kept as it is, and the go ended (the bar's Done, another chapter
    /// coming): the next stroke makes a new mark.
    func finishGo() {
        if let still = pen?.finished(), !still.points.isEmpty { routeOwn(still, begun: ownBegun) }
        ownBegun = nil
        pen = nil
        predicted = []
        go = nil
        drawPending()
        idleNow()
    }

    /// A stroke of the layer's own ink (the view's points), kept where it began: a room or a margin
    /// section, else ink on the words (or the highlighter's words).
    private func routeOwn(_ stroke: DrawingData.Stroke, begun: Begun?) {
        let points = stroke.points.map { CGPoint(x: $0[0], y: $0[1]) }
        guard let start = points.first else { return }
        if ink.highlighting && !penInWriting {
            guard InkKinds.size(points) >= InkKinds.tap, let g = geometry() else { return }
            if let range = g.text.crossed(by: [points], em: g.em), let span = g.span(range) { onEvent(.highlight(span)) }
            return
        }
        if let targets = routingTargets(begun), let destination = targets.destination(start: start, bounds: Self.box([points], reach: 0)) {
            write(stroke, pencil: nil, to: destination, targets: targets, begun: begun)
            return
        }
        keepOnWords(stroke, pencil: nil, begun: begun)
    }

    /// One stroke on the words (the view's points), kept at once: the first of a go makes a mark on
    /// the word nearest its middle, exactly as drawn (decision 106: nothing turned into a shape);
    /// the go's next strokes join that mark, placed from its word. Before a mark would pass the
    /// limits a mark keeps (`ScriptureInks.mostStrokes`, `mostPoints`), the go goes on in a new mark.
    /// A tap of the Pencil is no mark. `pencil`: PencilKit's stroke as the canvas wrote it.
    private func keepOnWords(_ drawn: DrawingData.Stroke, pencil: PKStroke?, begun: Begun?) {
        var stroke = drawn
        stroke.points = StrokeOps.thinned(stroke.points, most: ScriptureInks.mostPoints)
        let points = stroke.points.map { CGPoint(x: $0[0], y: $0[1]) }
        guard InkKinds.size(points) >= InkKinds.tap, let g = geometry() else { return ReaderWork.count("inkTapOrNoGeometry") }
        ReaderWork.count("inkOnWords")
        let now = Date()
        let tool = "\(ink.pen.pen.rawValue)|\(ink.color)|\(ink.pen.size)"
        // A go ends when the text reflowed since its word's place was taken (its next stroke would
        // be placed from where the word was; Codex's review of the N1 branch).
        if var going = go, going.chapter == ink.chapter, going.note == ink.note, going.tool == tool,
           going.generation == layoutGeneration, now.timeIntervalSince(going.last) < ScriptureInks.pause,
           going.strokes + 1 <= ScriptureInks.mostStrokes, going.points + stroke.points.count <= ScriptureInks.mostPoints {
            going.strokes += 1
            going.points += stroke.points.count
            going.last = now
            go = going
            live[going.uid]?.drawn.append(stroke)
            #if os(iOS)
            live[going.uid]?.pencil.append(pencil)
            #endif
            let saved = emitWord(.append(uid: going.uid, strokes: [Self.kept(stroke, from: (going.origin, going.em))]), uid: going.uid)
            redrawLive(going.uid, saved: saved)
            return
        }
        // A new go (or the last one full): on the word nearest this stroke's middle; if the text
        // reflowed while the Pencil was down, on the word under its start as it was then (its points
        // are that layout's).
        let box = Self.box([points], reach: 0)
        let word: (verse: Int, start: Int, end: Int), at: (origin: CGPoint, em: CGFloat)
        if let b = begun, b.generation != layoutGeneration {
            guard let w = b.word else { return ReaderWork.count("inkNoWord") }
            word = (w.verse, w.start, w.end)
            at = (w.origin, w.em)
            ReaderWork.count("inkKeptOnItsWordAfterAReflow")
        } else {
            guard let w = g.word(at: CGPoint(x: box.midX, y: box.midY)), let placed = g.place(verse: w.verse, offset: w.start) else {
                return ReaderWork.count("inkNoWord")
            }
            word = w
            at = (placed.origin, placed.em)
        }
        let uid = UUID().uuidString.lowercased()
        go = Go(uid: uid, origin: at.origin, em: at.em, strokes: 1, points: stroke.points.count, last: now, chapter: ink.chapter,
                note: ink.note, tool: tool, generation: begun?.generation ?? layoutGeneration)
        #if os(iOS)
        live[uid] = LiveInk(drawn: [stroke], origin: at.origin, em: at.em, pencil: [pencil])
        #else
        live[uid] = LiveInk(drawn: [stroke], origin: at.origin, em: at.em)
        #endif
        let event = InkEvent.add(uid: uid, verse: word.verse, start: word.start, end: word.end, strokes: [Self.kept(stroke, from: at)])
        let saved = emitWord(event, uid: uid)
        redrawLive(uid, saved: saved)
    }

    /// A stroke in the view's points as a mark keeps it: ems from its word's top left.
    static func kept(_ s: DrawingData.Stroke, from at: (origin: CGPoint, em: CGFloat)) -> InkStroke {
        InkStroke(color: s.color, width: ScriptureInks.round3(s.size / Double(at.em)),
                  points: ScriptureInks.relative(s.points.map { CGPoint(x: $0[0], y: $0[1]) }, pressure: s.points.map { $0.count > 2 ? $0[2] : 0.5 },
                                                 origin: at.origin, em: at.em),
                  tool: s.tool, dash: s.dash)
    }

    /// A mark written in this session drawn again now (a stroke added to it, before the study answers).
    private func redrawLive(_ uid: String, saved: Bool) {
        guard !ink.readOnly, let written = live[uid] else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let mark = ink.inks.first { $0.id == uid }
        let shown: LiveInk?
        if saved { shown = projectedLive(written, strokes: written.saved, includingPending: false) }
        else if let mark { shown = pendingLive(for: mark) }
        else { shown = projectedLive(written, strokes: [], includingPending: true) }
        guard let shown, !shown.drawn.isEmpty else { return }
        let at = mark.flatMap { mark in geometry()?.place(verse: mark.verse, offset: mark.offset) } ?? (written.origin, written.em)
        show(shown, in: marks[uid] ?? newMarkLayer(uid), id: uid, at: at)
    }

    /// A stroke for a room or a margin section (the view's points; `pencil` PencilKit's own, from the
    /// canvas): an op kept at once (StrokeOps), and the stroke shown where it was written until the
    /// record's picture holds it.
    private func write(_ stroke: DrawingData.Stroke, pencil: PKStroke?, to destination: PageWritingTargets.Destination,
                       targets: PageWritingTargets, begun: Begun? = nil) {
        guard let writing, let spec = begun?.spec ?? writing.spec else { return ReaderWork.count("writeNoSpec") }
        let target: StrokeOp.Target, origin: CGPoint
        var drawingEm = targets.em
        switch destination {
        case let .area(uid, at):
            target = .writing(uid: uid)
            origin = at
        case let .leaf(uid, page, at, em):
            target = .leaf(uid: uid, page: page); origin = at; drawingEm = em
        case let .newLeafPage(uid, at, em):
            let key = "leaf " + uid
            let waiting = spec.pendingOps().compactMap { op -> String? in
                if case let .leaf(leaf, page) = op.target, leaf == uid, !spec.blocks.contains(where: { $0.pageUID == page }) { return page }; return nil
            }
            let page = waiting.first ?? UUID().uuidString.lowercased()
            reservedSections[key] = page
            target = .leaf(uid: uid, page: page); origin = at; drawingEm = em
        case let .newSection(verse, at, side):
            let book = spec.at?.book ?? "", chapter = spec.at?.chapter ?? 0
            // By side too (lane side-margins): a left and a right stroke at one verse in quick succession
            // make two sections, never one record holding both margins' ink.
            let key = "\(spec.at?.page ?? "") \(verse)" + (side == .left ? " left" : "")
            // The section reserved here joins its strokes while it's being made or is on the page;
            // once it's gone (removed, or another page's) a stroke there makes a new one. Codex's
            // review of the N1 branch: the uid outlived Remove Section, so writing there again put
            // the stroke into the removed record and brought its old ink back.
            // Made and not removed counts too, though not yet on this spec's page: the text view waits
            // for a stroke under way, so a quick second stroke still sees the old page (data-safety
            // review of N1: it made a second section at the same verse, lower than drawn).
            let live = Set(spec.blocks.map(\.uid)), waiting = Set(spec.pendingOps().map(\.target.uid))
            let uid = reservedSections[key].flatMap { live.contains($0) || waiting.contains($0) || spec.recordLive($0) ? $0 : nil }
                ?? UUID().uuidString.lowercased()
            reservedSections[key] = uid
            // On a book's page, where its paragraph is (lane Pen on books).
            target = .newSection(uid: uid, book: book, chapter: chapter, verse: verse, noteUID: spec.at?.noteUID, at: spec.at?.anchors[verse], side: side)
            origin = at
        }
        let change: StrokeOp.Change
        if let pencil {
            change = .addPencil(PKDrawing(strokes: [pencil]), origin: origin, em: drawingEm)
        } else {
            change = .add([PageWritings.reference(stroke, origin: origin, em: drawingEm)])
        }
        let op = StrokeOp(target: target, change: change, lineEms: targets.lineEms)
        writing.showWritten(op.id, target: target.uid, strokes: [stroke], scale: scale, lane: targets.lane.map { $0.contains(origin) } ?? false)
        spec.onOp(op)
    }

    /// New sections' uids by place, reserved when their first stroke was routed (StrokeOps), so the
    /// strokes after it join it before it's kept.
    private var reservedSections: [String: String] = [:]

    /// The eraser takes a whole mark when it touches any of its strokes, and a stroke of a room or a
    /// margin section: hidden at once, asked to go when it lifts. Where it touches no ink but a word's
    /// letters, that word is rubbed out of its highlights once the eraser lifts (before 0.80.1 a
    /// highlight, the highlighter's included, couldn't be erased on the Bible at all). The ink bar's
    /// Eraser menu can keep it to one kind (EraserTakes).
    private func erase(at p: CGPoint) {
        defer { lastErase = p }
        if let last = lastErase {
            let gap = hypot(p.x - last.x, p.y - last.y), step: CGFloat = 4
            if gap > step {
                for i in 1..<Int(gap / step) { eraseHere(CGPoint(x: last.x + (p.x - last.x) * CGFloat(i) * step / gap,
                                                                 y: last.y + (p.y - last.y) * CGFloat(i) * step / gap)) }
            }
        }
        eraseHere(p)
    }

    private func eraseHere(_ p: CGPoint) {
        let reach = Self.eraserReach
        var onInk = false
        if ink.eraserTakes.takesInk {
            for (id, box) in placedBoxes where box.contains(p) {
                guard let paths = placedPaths[id] else { continue }
                let hit = paths.contains { stroke in
                    zip(stroke, stroke.dropFirst()).contains { a, b in Self.distance(p, a, b) <= reach } || (stroke.count == 1 && hypot(p.x - stroke[0].x, p.y - stroke[0].y) <= reach)
                }
                guard hit else { continue }
                onInk = true
                tookInk = true
                if !erasedHere.contains(id) {
                    erasedHere.insert(id)
                    erasing.append(id)
                    marks[id]?.isHidden = true
                }
            }
        }
        if ink.eraserTakes.takesWriting, let writing {
            // Writing still waiting to be kept, as well as kept writing.
            for id in writing.pendingUnder(p, reach: reach) where !erasingPending.contains(id) {
                erasingPending.insert(id)
                writing.hidePending(id)
                onInk = true
                tookInk = true
            }
            for hit in writing.strokesUnder(p, reach: reach) where !(erasingWriting[hit.uid] ?? []).contains(hit.stroke) {
                if erasingWriting[hit.uid] == nil {
                    erasingSeen[hit.uid] = writing.spec?.blocks.first { $0.uid == hit.uid }?.drawing ?? Data()
                }
                erasingWriting[hit.uid, default: []].append(hit.stroke)
                writing.hide([hit.stroke], in: hit.uid)
                onInk = true
                tookInk = true
            }
        }
        // A look for the word under it every few points (the layout's lookups are the cost here).
        guard ink.eraserTakes == .highlights || (ink.eraserTakes == .everything && !onInk) else { return }
        if let last = lastRub, hypot(p.x - last.x, p.y - last.y) < 3 { return }
        lastRub = p
        if let word = geometry()?.wordUnder(p) { rubbed.append(word) }
    }

    /// The eraser lifted: the marks it took go, the writing it took is kept off its records, and
    /// the words it went over come out of their highlights, in one go (unless it took ink).
    private func finishErasing() {
        defer { rubbed = []; tookInk = false; lastErase = nil; lastRub = nil; erasingWriting = [:]; erasingSeen = [:]; erasingPending = [] }
        let taken = erasing
        erasing = []
        for id in taken { onEvent(.erase(id)) }
        if let spec = writing?.spec {
            // One pass, one Undo step, whatever records it reached.
            let pass = UUID()
            if !erasingPending.isEmpty { spec.erasePending(erasingPending, eraserGo, pass) }
            for (uid, strokes) in erasingWriting.sorted(by: { $0.key < $1.key }) {
                spec.onOp(StrokeOp(target: writing?.strokeTarget(uid) ?? .writing(uid: uid), change: .remove(strokes, seen: erasingSeen[uid] ?? Data()), go: eraserGo,
                                   lineEms: spec.lineEms, pass: pass))
            }
        }
        writing?.passEnded()
        guard ink.eraserTakes == .highlights || (ink.eraserTakes == .everything && !tookInk), !rubbed.isEmpty, let g = geometry() else { return }
        let spans = g.runs(rubbed)
        if !spans.isEmpty { onEvent(.eraseHighlights(spans)) }
    }

    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = dx * dx + dy * dy
        let t = length == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    #if os(macOS)
    override func hitTest(_ point: NSPoint) -> NSView? { ink.active || handwritingArt.contains(convert(point, from: superview)) ? super.hitTest(point) : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { if ink.active { addCursorRect(bounds, cursor: .crosshair) } }
    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    override func mouseDown(with e: NSEvent) { MainActor.assumeIsolated { if !ink.active, handwritingArt.tap(point(e)) { return }; began(point(e), time: e.timestamp) } }
    override func mouseDragged(with e: NSEvent) { MainActor.assumeIsolated { moved(point(e), time: e.timestamp); show() } }
    override func mouseUp(with e: NSEvent) { MainActor.assumeIsolated { ended() } }
    /// The window closing (or the page leaving it) with the mouse still down: the stroke or eraser
    /// pass is kept now, as drawn, where it began; the mouse-up that may follow finds nothing to
    /// keep (lane Write on the Bible; Codex's plan review: only the lift kept it).
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, pen != nil || erasingGo { MainActor.assumeIsolated { ended() } }
        super.viewWillMove(toWindow: newWindow)
    }
    /// The app quitting with the mouse down (a stroke or an eraser pass under way): kept, then every
    /// op waiting is saved there and then (the queue saves on the next turn of the main queue, which a
    /// quit doesn't wait for). One observer while the layer is in a window, none after (Codex's
    /// branch review of lane Write on the Bible: an eraser pass begun first had none, a stroke's
    /// stroke went unsaved, and each layer's registration stayed).
    private var quitting: NSObjectProtocol?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, quitting == nil {
            quitting = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keepBeforeQuitting() }
            }
        } else if window == nil, let observer = quitting {
            NotificationCenter.default.removeObserver(observer)
            quitting = nil
        }
    }
    func keepBeforeQuitting() {
        let spec = ownBegun?.spec ?? writing?.spec
        if pen != nil || erasingGo { ended() }
        spec?.drain()
    }
    #else
    /// A finger draws here only with the ink bar's Draw with Finger, the bar showing (then two
    /// fingers scroll); the Pencil always comes through `pencil`, never here.
    private func takes(_ touch: UITouch) -> Bool { touch.type == .direct && ink.active && ink.fingerDraws }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // One stroke at a time: not while the recognizer's (or an eraser pass) is under way.
        guard ownFinger == nil, !busy, let t = touches.first, takes(t) else { return super.touchesBegan(touches, with: event) }
        ownFinger = t
        let p = t.location(in: self)
        // On a gloss in the margin (it lets a drawing finger through, MarginLayer.keepsTouch): the
        // stroke waits until the finger moves; a tap opens the gloss (Codex's reviews of the Draw
        // with Finger rule: the tap was swallowed, and the eraser took what was under it).
        if handwritingArt.contains(p) || (writing.map { $0.glossOpener(at: convert(p, to: $0)) != nil } ?? false) {
            onGloss = (p, t.timestamp)
            return
        }
        began(p, time: t.timestamp)
    }
    // The finger taken here goes on to its lift, whatever changed meanwhile.
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first(where: { $0 === ownFinger }) else { return super.touchesMoved(touches, with: event) }
        if let start = onGloss {
            let p = t.location(in: self)
            guard hypot(p.x - start.point.x, p.y - start.point.y) > Self.tapSlop else { return }
            onGloss = nil
            began(start.point, time: start.time)
        }
        for c in event?.coalescedTouches(for: t) ?? [t] { moved(c.location(in: self), time: c.timestamp) }
        predict((event?.predictedTouches(for: t) ?? []).map { $0.location(in: self) }, pressure: nil)
        show()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first(where: { $0 === ownFinger }) else { return super.touchesEnded(touches, with: event) }
        ownFinger = nil
        if let start = onGloss {
            onGloss = nil
            if !handwritingArt.tap(start.point), let writing { _ = writing.tappedGloss(at: convert(start.point, to: writing)) }
            return
        }
        moved(t.location(in: self), time: t.timestamp)
        ended()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard touches.contains(where: { $0 === ownFinger }) else { return super.touchesCancelled(touches, with: event) }
        ownFinger = nil
        if onGloss != nil { onGloss = nil; return }
        ended()
    }

    /// How far a finger that began on a gloss moves before it's a stroke rather than a tap.
    static let tapSlop: CGFloat = 8
    #endif
}

/// A stroke to draw on the chapter, in the view's points: in its own colour, or (the highlighter
/// while it's drawn) in a highlight colour.
struct InkArt: Equatable {
    var stroke: DrawingData.Stroke
    var hex: String? = nil
}

/// A layer that draws strokes in the shared format's look (StrokeArt, as the drawing box and its
/// pictures draw them), sized to the strokes (or to a given area), drawn again only when they change.
final class InkStrokesLayer: CALayer {
    private var art: [InkArt] = []
    private var dark = false
    /// What the PencilKit picture shows (showPencil): the strokes' look, where they fall on the
    /// screen's pixels, the size, appearance and scale.
    private var pencilKey = ""

    override init() {
        super.init()
        needsDisplayOnBoundsChange = true
        actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// Shows these strokes, framed round them (or in `frame`, for the go being drawn).
    func show(_ art: [InkArt], dark: Bool, scale: CGFloat, frame area: CGRect? = nil) {
        if !pencilKey.isEmpty {
            pencilKey = ""
            contents = nil
        }
        let rect = area ?? Self.bounds(art)
        let moved = frame != rect
        if moved { frame = rect }
        if contentsScale != scale { contentsScale = scale }
        guard moved || art != self.art || dark != self.dark else { return }
        self.art = art
        self.dark = dark
        setNeedsDisplay()
    }

    #if os(iOS)
    /// Shows PencilKit strokes (the view's points) as PencilKit draws them, framed round them on
    /// the screen's pixels. `signature`: their look wherever they are, so a mark the text only moved
    /// keeps its picture (drawn again only for a new look, size, appearance or place within a pixel).
    func showPencil(_ strokes: [PKStroke], signature: String, dark: Bool, scale: CGFloat) {
        var r = CGRect.null
        for s in strokes { r = r.union(s.renderBounds) }
        guard !r.isNull, r.width.isFinite, r.height.isFinite else {
            frame = .zero
            contents = nil
            pencilKey = ""
            return
        }
        let pad: CGFloat = 2
        let x = ((r.minX - pad) * scale).rounded(.down) / scale, y = ((r.minY - pad) * scale).rounded(.down) / scale
        let w = ((r.maxX + pad - x) * scale).rounded(.up) / scale, h = ((r.maxY + pad - y) * scale).rounded(.up) / scale
        let rect = CGRect(x: x, y: y, width: w, height: h)
        let phase = "\(Int(((r.minX - x) * scale * 4).rounded())),\(Int(((r.minY - y) * scale * 4).rounded()))"
        let key = "\(signature)|\(phase)|\(Int((w * scale).rounded()))x\(Int((h * scale).rounded()))|\(dark)|\(scale)"
        if frame != rect { frame = rect }
        if contentsScale != scale { contentsScale = scale }
        guard key != pencilKey else { return }
        pencilKey = key
        art = []
        var image: UIImage?
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
            image = PKDrawing(strokes: strokes).image(from: rect, scale: scale)
        }
        contents = image?.cgImage
    }
    #endif

    /// Round the strokes, as wide as their widest line, plus a little.
    static func bounds(_ art: [InkArt]) -> CGRect {
        var r = CGRect.null
        for a in art {
            let reach = CGFloat(DrawingFormat.penWidth(tool: a.stroke.tool, size: a.stroke.size, pressure: 1)) / 2 + 3
            for p in a.stroke.points where p.count >= 2 {
                r = r.union(CGRect(x: p[0] - reach, y: p[1] - reach, width: reach * 2, height: reach * 2))
            }
        }
        return r.isNull ? .zero : r.integral
    }

    override func draw(in cg: CGContext) {
        guard !art.isEmpty else { return }
        #if os(macOS)
        if !contentsAreFlipped() {
            cg.translateBy(x: 0, y: bounds.height)
            cg.scaleBy(x: 1, y: -1)
        }
        #endif
        cg.translateBy(x: -frame.minX, y: -frame.minY)
        for a in art {
            if let hex = a.hex { StrokeArt.draw(a.stroke, in: cg, hex: hex, dark: dark) } else { StrokeArt.draw(a.stroke, in: cg, dark: dark) }
        }
    }
}

#if os(iOS)
/// Apple Pencil on the chapter's text, with no mode: on the text view itself, so it has every
/// Pencil touch on the text whatever view inside it was hit. It begins at once, so the text view's
/// selection and scrolling (which ignore the Pencil anyway: `takeTouches`) never start under it.
final class PencilInkRecognizer: UIGestureRecognizer {
    weak var layer: ScriptureInkLayer?
    private weak var tracked: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // A stroke in the writing margin or the room under a verse is that page's (PageWritingLayer),
        // never ink on the words as well.
        // A finger never (but the debug run's stand-in Pencil): a drawing finger is the ink layer's
        // own touches, the margin letting it through off its glosses (MarginLayer.keepsTouch).
        guard tracked == nil, let t = touches.first, let layer, !layer.busy, !Self.inWritingLayer(t.view), !layer.canvasTakes(t),
              layer.takesPencil(at: t.location(in: layer)), t.type != .direct || ScriptureInks.fingerIsPencil else {
            for t in touches where t !== tracked { ignore(t, for: event) }
            return
        }
        tracked = t
        layer.lastPencil = .now
        layer.began(t.location(in: layer), pressure: Self.pressure(t), time: t.timestamp)
        for c in (event.coalescedTouches(for: t) ?? []).dropFirst() { layer.moved(c.location(in: layer), pressure: Self.pressure(c), time: c.timestamp) }
        layer.show()
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t), let layer else { return }
        for c in event.coalescedTouches(for: t) ?? [t] { layer.moved(c.location(in: layer), pressure: Self.pressure(c), time: c.timestamp) }
        layer.predict((event.predictedTouches(for: t) ?? []).map { $0.location(in: layer) }, pressure: Self.pressure(t))
        layer.show()
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t), let layer else { return }
        tracked = nil
        layer.moved(t.location(in: layer), pressure: Self.pressure(t), time: t.timestamp)
        layer.ended()
        state = .ended
    }

    /// Apple Pencil's pressure as the drawing box reads it (PencilConversion's full force); nil for
    /// a finger (the debug run's stand-in Pencil), which the pens then write evenly.
    static func pressure(_ t: UITouch) -> Double? {
        guard t.type == .pencil else { return nil }
        return min(1, max(0, Double(t.force / PencilConversion.fullForce)))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t), let layer else { return }
        tracked = nil
        layer.ended()
        state = .cancelled
    }

    /// A stroke or eraser pass it was taken from without its end (the recognizer turned off mid-way,
    /// as the bar's Done does with the Reader option off) is finished here, once, so it never stays
    /// under way (Codex's fourth review of the Draw with Finger rule: `busy` then refused every
    /// later stroke).
    override func reset() {
        super.reset()
        if tracked != nil {
            tracked = nil
            layer?.ended()
        }
    }

    /// The view a touch landed on is part of the page's writing (its canvases, fold buttons).
    static func inWritingLayer(_ view: UIView?) -> Bool {
        var v = view
        while let here = v {
            if here is PageWritingLayer { return true }
            v = here.superview
        }
        return false
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { true }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}

extension ScriptureInkLayer: UIPencilInteractionDelegate {
    /// The touch types that draw on the chapter: the Pencil, and in a debug run with
    /// `WOL_FINGER_IS_PENCIL=1` a finger too (the simulator has no Pencil: PencilOnBibleUITests).
    static var drawingTypes: [UITouch.TouchType] { ScriptureInks.fingerIsPencil ? [.pencil, .direct] : [.pencil] }

    /// Who takes which touches on the chapter's text view (ChapterTextView's `showInk` asks after
    /// each update). With Apple Pencil writing on the Bible (or the ink bar showing) the Pencil
    /// draws, through `pencil`, and every other gesture on the text (its scrolling, selection, taps
    /// and holds) ignores the Pencil, so a finger scrolls and selects as before. Otherwise every
    /// gesture has its own touch types back. While a finger draws (Draw with Finger, the bar showing), two fingers scroll.
    func takeTouches(in view: UITextView) {
        if pencil.view !== view {
            view.addGestureRecognizer(pencil)
            view.addInteraction(UIPencilInteraction(delegate: self))
        }
        let on = ink.pencilWrites || ink.active
        // The room and the margin take the Pencil even with the Reader option off (as their own
        // canvases did before lane N1).
        pencil.isEnabled = on || writing?.hasTargets == true
        let drawing = Self.drawingTypes
        // The recognizer leaves every finger at once (the ink layer's own touches take a drawing one).
        let pencilTypes = drawing.map { NSNumber(value: $0.rawValue) }
        if pencil.allowedTouchTypes != pencilTypes { pencil.allowedTouchTypes = pencilTypes }
        canvas.attach(to: view)
        for g in Self.recognizers(in: view) where g !== pencil && g !== canvas.drawingGestureRecognizer {
            let original = (originalTouchTypes.object(forKey: g) as? [NSNumber]) ?? g.allowedTouchTypes
            if originalTouchTypes.object(forKey: g) == nil { originalTouchTypes.setObject(original as NSArray, forKey: g) }
            // The scroll keeps a finger even when a finger is the debug run's Pencil (two of them).
            let taken = g === view.panGestureRecognizer ? [UITouch.TouchType.pencil] : drawing + (handResting ? [.direct] : [])
            let types = on ? original.filter { n in !taken.contains { $0.rawValue == n.intValue } } : original
            if g.allowedTouchTypes != types { g.allowedTouchTypes = types }
        }
        let pan = view.panGestureRecognizer
        let fingers = (ink.active && ink.fingerDraws) || (on && ScriptureInks.fingerIsPencil) ? 2 : 1
        if pan.minimumNumberOfTouches != fingers { pan.minimumNumberOfTouches = fingers }
        // The page's sideways scroller (lane side-margins) takes a finger (two while a finger draws) or
        // the trackpad, never the Pencil: with Pencil writes off the margins still take it (the branch
        // review: a long sideways stroke there slid the page and cut the stroke).
        if let outer = view.superview as? ChapterTextView.PageScroller {
            let sideways = outer.panGestureRecognizer
            let types = pan.allowedTouchTypes.filter { $0.intValue != UITouch.TouchType.pencil.rawValue }
            if sideways.allowedTouchTypes != types { sideways.allowedTouchTypes = types }
            if sideways.minimumNumberOfTouches != fingers { sideways.minimumNumberOfTouches = fingers }
        }
    }

    /// The gestures on the text view and inside it, but not the ink's or the glosses' column's.
    static func recognizers(in view: UIView) -> [UIGestureRecognizer] {
        var found = view.gestureRecognizers ?? []
        for sub in view.subviews where !(sub is ScriptureInkLayer) && !(sub is MarginLayer) && !(sub is PageWritingLayer) && !(sub is PageCanvas) {
            found += recognizers(in: sub)
        }
        return found
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        pencilAction(UIPencilInteraction.preferredTapAction)
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended else { return }
        pencilAction(UIPencilInteraction.preferredSqueezeAction)
    }

    /// Double-tap or squeeze: the eraser on or off, unless the Pencil's own setting is Off or a
    /// system shortcut, and only when the Pencil was last on the chapter (the drawing box beside it
    /// has its own double-tap).
    private func pencilAction(_ preferred: UIPencilPreferredAction) {
        guard ink.pencilWrites || ink.active, let last = [lastPencil, Self.pencilOnPage].compactMap({ $0 }).max(),
              Date.now.timeIntervalSince(last) < 120 else { return }
        switch preferred {
        case .ignore, .runSystemShortcut: return
        default: onEvent(.toggleEraser)
        }
    }
}
#endif

#if os(iOS)
// MARK: A hand resting on the glass

extension ScriptureInks {
    /// How long after the Pencil's last touch a finger's touch is taken for the hand that holds it.
    static let handRest: TimeInterval = 1
}

extension ScriptureInkLayer {
    /// The Pencil touched the page. With the Pen on a finger selects words (2026-11-09), and the palm of
    /// the hand writing mustn't: the text's gestures leave a finger alone until `handRest` after the Pencil's
    /// last touch, and let go of one already down (a palm lands before the tip). The scroll keeps it.
    func restHand() {
        handRestEnds = Date().addingTimeInterval(ScriptureInks.handRest)
        guard ink.active, !ink.fingerWrites, !handResting, let view = pencil.view as? UITextView else { return }
        handResting = true
        takeTouches(in: view)
        for g in Self.recognizers(in: view) where g !== view.panGestureRecognizer && g !== pencil && g !== canvas.drawingGestureRecognizer
            && g.isEnabled && g.state == .possible && g.numberOfTouches > 0 {
            g.isEnabled = false
            g.isEnabled = true
        }
        handBackSoon()
    }

    private func handBackSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.handResting else { return }
            if self.strokeUnderWay { self.handRestEnds = Date().addingTimeInterval(ScriptureInks.handRest) }
            if Date() < self.handRestEnds { return self.handBackSoon() }
            self.handResting = false
            if let view = self.pencil.view as? UITextView { self.takeTouches(in: view) }
        }
    }
}
#endif

#if os(iOS)
// MARK: The page's one canvas (lane N1; decision 105 before it)

extension ScriptureInkLayer {
    /// A finger writes on the words, in a room and in the margin alike while it draws: Draw with
    /// Finger with the ink bar showing (ScriptureInkState.fingerDrawsNow), or a debug run's stand-in
    /// Pencil (the simulator has none). Until 2026-10-18 a finger wrote beside the text whenever the
    /// toggle was on, the bar hidden too.
    private var fingersWrite: Bool { (ink.active && ink.fingerDraws) || ScriptureInks.fingerIsPencil }

    /// Whether the canvas takes a touch of this type at a point of it: the pen in hand is one
    /// PencilKit writes, and the Pencil writes on the whole page (the Reader option, or the ink bar
    /// showing) or this point is in a room or the lane, where it always writes.
    /// Whether PencilKit's drawing recognizer takes this touch (the ink layer's own recognizer
    /// then leaves it).
    func canvasTakes(_ touch: UITouch) -> Bool { canvasTakes(touch.type, at: touch.location(in: canvas)) }

    func canvasTakes(_ type: UITouch.TouchType, at point: CGPoint) -> Bool {
        guard canvasOn, type == .pencil || type == .direct else { return false }
        let beside = !ink.readOnly && writing?.targets()?.takes(canvas.convert(point, to: self)) == true
        if beside { return type == .pencil || fingersWrite }
        return (ink.pencilWrites || ink.active) && (type == .pencil || fingersWrite)
    }

    /// The canvas writes when the pen in hand is one PencilKit writes as the box does (not the eraser
    /// or the highlighter); the pen, its colour and size, at the text's size.
    func configureCanvas() {
        canvasOn = !ink.erasing && !ink.highlighting && PageCanvas.writes(ink.pen)
        canvas.isUserInteractionEnabled = canvasOn
        var pen = ink.pen
        pen.color = ink.color
        canvas.use(pen, em: geometry()?.em ?? 18, fingers: fingersWrite, dark: ink.dark)
    }

    /// Over what shows of the chapter and a screen either side, as wide as the text view, just above
    /// the ink and the glosses, under the writing's controls (they take a touch on their own parts
    /// first). Moved to where the chapter has scrolled only while it holds nothing, and only once
    /// what shows nears its edge.
    func placeCanvas(in view: UITextView) {
        if canvas.superview !== view {
            view.insertSubview(canvas, aboveSubview: self)
        }
        if let writing, writing.superview === view, let w = view.subviews.firstIndex(of: writing), let c = view.subviews.firstIndex(of: canvas), c > w {
            view.insertSubview(canvas, belowSubview: writing)
        }
        if let margin = view.subviews.first(where: { $0 is MarginLayer }), let m = view.subviews.firstIndex(of: margin),
           let c = view.subviews.firstIndex(of: canvas), c < m {
            view.insertSubview(canvas, aboveSubview: margin)
        }
        guard canvas.drawing.strokes.isEmpty, !canvas.writing, !canvas.awaitingStroke, frame.width > 0 else { return }
        let content = CGRect(origin: frame.origin, size: frame.size)
        let shown = view.bounds
        let wanted = CGRect(x: content.minX, y: shown.minY - shown.height, width: content.width, height: shown.height * 3).intersection(content)
        guard !wanted.isNull, wanted.height > 0 else { return }
        let need = shown.insetBy(dx: 0, dy: -shown.height * 0.25).intersection(content)
        if canvas.frame.width != wanted.width || canvas.frame.minX != wanted.minX || !canvas.frame.contains(need) {
            canvas.frame = wanted
            canvas.contentSize = wanted.size
        }
    }

    /// Strokes the canvas handed off (its points), each sent where it began: a room or a margin
    /// section (an op kept at once), else ink on the words. A finger's dot on a gloss in the lane,
    /// where a finger draws, is a tap: the gloss opens and the dot is no stroke.
    func route(_ strokes: [PKStroke]) {
        ReaderWork.count("strokesRouted")
        let shift = CGAffineTransform(translationX: canvas.frame.minX - frame.minX, y: canvas.frame.minY - frame.minY)
        let width = Int(bounds.width) + 200, height = Int(bounds.height) + 200
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for stroke in strokes {
            // The page as it was when this stroke began.
            let begun = canvasBegun(for: stroke.path.creationDate)
            // Made anew where it was written rather than moved (PencilStyles: a moved stroke's ranges
            // can't be trusted); the canvas's own strokes have no mask.
            let points = stroke.path.map { p -> PKStrokePoint in
                PKStrokePoint(location: p.location.applying(stroke.transform).applying(shift), timeOffset: p.timeOffset, size: p.size,
                              opacity: p.opacity, force: p.force, azimuth: p.azimuth, altitude: p.altitude)
            }
            let placed = PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: points, creationDate: stroke.path.creationDate))
            let bounds = placed.renderBounds
            // A gloss opens on a tap whoever made it (the simulator's finger stands in for the Pencil);
            // a dotted reference only on a real finger's, as its recognizer does: a Pencil dot is writing.
            if canvas.lastTouchType == .direct, bounds.width < 8, bounds.height < 8 {
                let point = CGPoint(x: bounds.midX, y: bounds.midY)
                if !ScriptureInks.fingerIsPencil, handwritingArt.tap(point) { continue }
                if writing?.tappedGloss(at: point) == true { ReaderWork.count("routeGlossTap"); continue }
            }
            guard let format = PencilConversion.strokes(PKDrawing(strokes: [placed]), width: DrawingFormat.width,
                                                        height: height, pageWidth: width).first else { ReaderWork.count("routeNoFormat"); continue }
            let start = points.first?.location ?? CGPoint(x: bounds.minX, y: bounds.minY)
            if let targets = routingTargets(begun), let destination = targets.destination(start: start, bounds: bounds) {
                ReaderWork.count("routeBeside")
                write(format, pencil: placed, to: destination, targets: targets, begun: begun)
            } else {
                keepOnWords(format, pencil: placed, begun: begun)
            }
        }
        idleNow()
    }

    /// The canvas has nothing waiting (its hand-off done): what waited runs.
    func canvasIdle() { idleNow() }
}
#endif

/// The column in the chapter's text view's right margin (ChapterMargin: the glosses beside the
/// verses, MarginGlosses.swift). Inside the text view, as the ink layer is, so it scrolls with the
/// words; made again from where the verses are when the text reflows or what it shows changes. It
/// covers only the margin, so clicks and touches on the words are the text view's as before.
@MainActor
final class MarginLayer: InkBaseView {
    var geometry: () -> InkGeometry? = { nil }
    private(set) var margin: ChapterMargin?
    private var shown: InkBaseView?
    private var pending = false

    #if os(macOS)
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
    }
    /// The pointer as it is over the page's controls, not the text's I-beam (the Pen's crosshair while
    /// it writes).
    override func resetCursorRects() { addCursorRect(bounds, cursor: passesClicks() ? .crosshair : .arrow) }
    /// The Pen is on (lane Write on the Bible): a click here is the Pen's, to write in the margin,
    /// so the glosses step aside for the ink layer under them.
    var passesClicks: () -> Bool = { false }
    override func hitTest(_ point: NSPoint) -> NSView? { passesClicks() ? nil : super.hitTest(point) }
    #else
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }
    #endif
    required init?(coder: NSCoder) { fatalError() }

    #if os(iOS)
    /// Whether the margin keeps a touch at a point of it. Not while the ink layer takes a finger with
    /// its own touches (Draw with Finger, a tool PencilKit doesn't draw): the finger reaches the ink
    /// layer under it and writes or erases there, and a tap on a gloss opens it from there
    /// (`tappedGloss`); cross references stand beside every verse, so keeping the glosses' touches
    /// kept nearly all of them (Codex's reviews of the Draw with Finger rule: it reached nothing). A
    /// hit test can't know a touch's type, so the Pencil passes too; its recognizer sits on the text
    /// view and takes it either way.
    var keepsTouch: (CGPoint) -> Bool = { _ in true }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        return keepsTouch(point) ? hit : nil
    }
    #endif

    /// The margin the reader asks for now (nil: none): made again when what it shows has changed.
    func update(_ new: ChapterMargin?) {
        let changed = new?.key != margin?.key
        margin = new
        isHidden = new == nil
        if changed { relayoutSoon() } else if let new, let shown { new.refresh(shown) }
    }

    /// Once the text has settled (a reflow or a new chapter runs several layout passes).
    func relayoutSoon() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pending = false
            self.relayout()
        }
    }

    func relayout() {
        let began = CFAbsoluteTimeGetCurrent()
        defer { ReaderWork.add("glossPlacements", since: began) }
        guard let margin, let g = geometry(), bounds.width > 0 else {
            shown?.removeFromSuperview()
            shown = nil
            return
        }
        let view = margin.make(g.verseSpans(), bounds.size, shown)
        if view !== shown {
            shown?.removeFromSuperview()
            addSubview(view)
            shown = view
        }
        view.frame = bounds
        #if os(macOS)
        view.autoresizingMask = [.width, .height]
        window?.invalidateCursorRects(for: self)
        #else
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #endif
    }
}

extension ScriptureInks {
    /// A debug run's finger is Apple Pencil on the chapter (`WOL_FINGER_IS_PENCIL=1`): the
    /// simulator has no Pencil, and PencilOnBibleUITests draws with a finger. Two fingers scroll.
    static let fingerIsPencil: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["WOL_FINGER_IS_PENCIL"] == "1"
        #else
        false
        #endif
    }()
}

extension AppModel {
    /// What the chapter's text view shows of ink now. `pencil`: Reader options › "Apple Pencil
    /// writes on the Bible" (the iPad's; the Mac has no Pencil, so it never applies there).
    func inkOnChapter(dark: Bool, pencil: Bool = false) -> ChapterInk {
        var ink = inkInHand(dark: dark, pencil: pencil)
        ink.chapter = chapter.map { "\($0.book) \($0.chapter)" } ?? ""
        ink.inks = chapterInk
        // Today's writing only: an earlier version's page has no dotted references to offer.
        ink.handwriting = historyIsNow ? handwritingDecorations.filter { $0.chapter == ink.chapter } : []
        ink.historyOwner = historyOwner
        ink.readOnly = !historyIsNow
        if !historyIsNow { ink.active = false; ink.pencilWrites = false; ink.fingerDraws = false; ink.erasing = false; ink.highlighting = false }
        return ink
    }

    /// The window's one Pen as a page's text view needs it (the Bible's, a book's), without the
    /// page's marks.
    func inkInHand(dark: Bool, pencil: Bool = false) -> ChapterInk {
        #if os(iOS)
        let pencilWrites = pencil
        #else
        let pencilWrites = false
        #endif
        var ink = ChapterInk(active: scriptureInk.active,
                          erasing: scriptureInk.erasing, color: scriptureInk.color, pen: scriptureInk.inkPen,
                          fingerDraws: scriptureInk.fingerDraws, dark: dark,
                          pencilWrites: pencilWrites, highlighting: scriptureInk.highlighting,
                          highlightColor: scriptureInk.highlightColor ?? lastColor, note: noteForNewMarks, eraserTakes: scriptureInk.eraserTakes)
        // Bible and book canvases share the same pending-word queue and save acknowledgements.
        ink.hasWordReceipts = true
        ink.pendingWords = Set(pendingWordInk.map(\.uid))
        return ink
    }

    /// The page shows the chapter `place` names (nil: not known, taken as yes).
    func showsPage(_ place: InkPlace?) -> Bool {
        guard let place else { return true }
        return place.book == chapter?.book && place.chapter == chapter?.chapter
    }

    /// The chapter and the note new marks go into, as the page shows them now.
    var inkPlace: InkPlace? {
        chapter.map { InkPlace(book: $0.book, chapter: $0.chapter, note: noteForNewMarks, highlightColor: scriptureInk.highlightColor ?? lastColor) }
    }

    func keepInk(_ event: InkEvent, drawnOn: InkPlace? = nil) -> [InkStroke]? {
        guard historyReturnToNow() else { return nil }
        let uid: String
        switch event {
        case .add(let value, _, _, _, _), .append(let value, _): uid = value
        default: ink(event, drawnOn: drawnOn); return nil
        }
        pendingWordInk.append(.init(event: event, place: drawnOn ?? inkPlace, uid: uid))
        guard drainWordInk(), let row = actions.ink(uid) else { return nil }
        return actions.drawnStrokes(row)
    }

    /// Ordered like the room/margin queue and owned by the window, not a disappearing view.
    /// Retry older groups too: a pause can start a new UID while an earlier group waits.
    @discardableResult
    func drainWordInk() -> Bool {
        while let pending = pendingWordInk.first {
            do { try keepPendingWord(pending) }
            catch { report(error); return false }
            pendingWordInk.removeFirst()
        }
        return true
    }

    /// The event was accepted on its captured page before any mode change. Replaying it is
    /// maintenance: never turn a window back to Now or lose its version/log to an owner gate.
    private func keepPendingWord(_ pending: PendingWordInk) throws {
        let actions = maintenanceActions
        if let pageSaveWaiting { try pageSaveWaiting() } else { try actions.saveWaiting() }
        var added: String?, joined = false
        do {
            switch pending.event {
            case let .append(uid, strokes):
                guard let ink = actions.ink(uid) else { throw StudyActions.Problem.message("This ink group has not arrived. Its pending stroke stays kept for retry.") }
                try actions.appendInk(ink, strokes: strokes, saving: false)
            case let .add(uid, verse, start, end, strokes):
                guard let place = pending.place else { throw StudyActions.Problem.message("This ink's original page is unavailable. Its pending stroke stays kept for retry.") }
                let anchor: Anchor
                if place.isBook {
                    guard let id = place.page, let page = readingPage(id) else { throw StudyActions.Problem.message("This book page has not arrived.") }
                    anchor = Reading.placeable(try StudyActions.anchor(in: page.asChapter, start: verse, end: verse,
                        startOffset: start, endOffset: end, resource: place.resource), in: page)
                } else {
                    guard let chapter = library.chapter(place.book, place.chapter) else { throw StudyActions.Problem.message("This ink's original chapter has not arrived.") }
                    anchor = try StudyActions.anchor(in: chapter, start: verse, end: verse, startOffset: start, endOffset: end)
                }
                let note = place.isBook ? nil : place.note
                _ = try actions.addInk(on: anchor, strokes: strokes, noteUID: note, uid: uid, saving: false)
                if let note { joined = try actions.joinNote(note, at: anchor, saving: false) }
                added = uid
            default: throw StudyActions.Problem.message("This pending word event cannot be kept by this build.")
            }
            try LeafMigrationCache.keepingPageStroke { try actions.saveHistory() }
        } catch { context.rollback(); throw error }
        if let added { scriptureInk.undo.append(.added(added)); scriptureInk.trimUndo() }
        let inkBefore = inkRevision
        pageChanged(ink: true)
        if pending.place?.isBook != true { patchChapterInk(pending.uid, before: inkBefore) }
        if joined { changed() }
    }

    /// What the ink layer asked for. `drawnOn`: the page the stroke was drawn on, when the handler
    /// knows it (ReaderView's); a mark is kept there even if the page has turned since. Codex's
    /// review of the N1 branch: a stroke lifted, the page turned, then PencilKit handed the stroke
    /// over, and it was anchored in the new chapter.
    func ink(_ event: InkEvent, drawnOn: InkPlace? = nil) {
        ReaderWork.count("inkEvents")
        // A book's page (lane Pen on books): kept on the page it was drawn on, whatever shows now.
        if let drawnOn, drawnOn.isBook { return bookInk(event, on: drawnOn) }
        switch event {
        case let .add(uid, verse, start, end, strokes):
            addInk(.free, on: InkSpan(start: verse, end: verse, startOffset: start, endOffset: end), strokes: strokes, uid: uid,
                   drawnOn: drawnOn)
        case let .append(uid, strokes): appendInk(uid, strokes: strokes)
        // A highlighter stroke, or the eraser's rub over highlighted words, names words of the page it
        // was drawn on: if the page has turned since, it's made there, not on the same verse and words
        // of the new chapter (data-safety review of N1; Codex's review of the follow-up: dropping it
        // lost what he drew on the page still showing).
        case let .highlight(span):
            if let drawnOn, !showsPage(drawnOn) || drawnOn.note != noteForNewMarks
                || drawnOn.highlightColor != (scriptureInk.highlightColor ?? lastColor) {
                highlightWithInk(span, drawnOn: drawnOn)
            } else {
                highlightWithInk(span)
            }
        case let .erase(id): eraseInk(id)
        case let .eraseHighlights(spans): eraseHighlights(spans, drawnOn: showsPage(drawnOn) ? nil : drawnOn)
        case let .handwritingReference(id): if historyIsNow { handwritingReference = handwritingOffers[id] }
        case .toggleEraser: toggleInkEraser()
        }
    }

    /// The chapter's marks by kind, for the ink bar's count ("2 free, 1 underline"; underlines and
    /// loops only from before 0.81.1).
    var inkKindsSummary: String {
        let counts = Dictionary(grouping: chapterInk, by: \.kind).mapValues(\.count)
        return InkKind.allCases.compactMap { kind in counts[kind].map { "\($0) \(kind.rawValue)" } }.joined(separator: ", ")
    }
}

/// The ink bar above the chapter: Pen, Highlighter or Eraser, their colours, Undo and Done (and on
/// the iPad, whether a finger draws). With Apple Pencil writing on the Bible it only chooses the
/// tool: the Pencil draws with the bar hidden too, and Done hides it.
struct ScriptureInkBar: View {
    @Environment(AppModel.self) private var model
    /// Reader options' Glosses beside the verses, here too, so the margin can be cleared for writing
    /// and brought back from the page (lane Write on the Bible; the iPhone's page has no margin).
    @AppStorage("marginGlosses") private var marginGlosses = true
    /// The page's marks, counted at the bar's end: a book's page (lane Pen on books); nil for the
    /// Bible's chapter.
    var marks: Int? = nil
    /// The page its Undo takes steps from: "NASB95" for the Bible's, a book page's id (lane Pen on
    /// books: a book's Undo never takes a Bible stroke, nor the Bible's a book's).
    var page = StudyBible.id
    /// Book pages it serves too, their marks counted and their steps undone: the iPhone's book in the
    /// column below the Bible, which has no bar of its own (Codex's branch review).
    var also: [Reading.Page] = []
    /// The Glosses switch: the Bible's page has glosses beside its verses, a book's has none.
    var glosses = true

    /// One row where it fits; else the tools above their colours and thicknesses; else (narrowest)
    /// one row that scrolls. Each its own `AnyView` (docs/ipad-reliability.md), chosen by
    /// `ViewThatFits` from the width offered, never from a measured size kept in state.
    var body: some View {
        let state = model.scriptureInk
        ViewThatFits(in: .horizontal) {
            AnyView(HStack(spacing: 10) {
                title
                tools(state)
                Divider().frame(height: 20)
                ink(state, glosses: true)
                Spacer(minLength: 0)
                end(state)
            })
            // The bar as it was before its Glosses switch: one row where that fitted, so the page
            // never moves down further than it did (the switch stays in View and Reader options).
            AnyView(HStack(spacing: 10) {
                title
                tools(state)
                Divider().frame(height: 20)
                ink(state, glosses: false)
                Spacer(minLength: 0)
                end(state)
            })
            AnyView(VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    title
                    tools(state)
                    Spacer(minLength: 0)
                    end(state)
                }
                ink(state)
            })
            AnyView(HStack(spacing: 10) {
                title
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        tools(state)
                        Divider().frame(height: 20)
                        ink(state)
                    }
                    .padding(.vertical, 4)
                }
                end(state)
            })
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(.bar)
        .accessibilityElement(children: .contain)
    }

    private var title: some View {
        Label("Ink on the text", systemImage: "pencil.tip.crop.circle").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .labelStyle(.iconOnly).lineLimit(1).fixedSize()
    }

    /// The drawing box's four pens, with its presets: written on the words as in the box. Icons
    /// only, as the box has them, with the chosen tool's name after them; then the highlighter and
    /// the eraser.
    private func tools(_ state: ScriptureInkState) -> AnyView {
        AnyView(HStack(spacing: 6) {
            ForEach(BiblePen.offered) { pen in
                tool(pen.name, icon: pen.icon, id: pen == .ball ? "inkPen" : "inkPen-\(pen.rawValue)",
                     chosen: !state.erasing && !state.highlighting && state.pen == pen,
                     help: pen.help + " (the drawing box's pen; what you draw stays as you drew it)") {
                    model.chooseInkPen(pen)
                }
            }
            tool("Highlighter", icon: "highlighter", id: "inkHighlighter", chosen: !state.erasing && state.highlighting,
                 help: "Highlight the words you draw across") {
                model.scriptureInk.highlighting = true; model.scriptureInk.erasing = false
            }
            tool("Eraser", icon: "eraser", id: "inkEraser", chosen: state.erasing,
                 help: "Erase: touch ink, writing in the margin or room, or a highlight to take it off (Undo brings it back)") {
                model.scriptureInk.erasing.toggle()
            }
            Text(state.erasing ? "Eraser" : state.highlighting ? "Highlighter" : state.pen.name)
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                .accessibilityHidden(true)
        }.fixedSize())
    }

    /// The tool's colours and thicknesses, the glosses' switch where there's room (`glosses`), and on
    /// the iPad whether a finger draws.
    private func ink(_ state: ScriptureInkState, glosses: Bool = true) -> AnyView {
        @Bindable var model = model
        return AnyView(HStack(spacing: 8) {
            colors(state)
            sizes(state)
            if glosses, self.glosses, !Device.isPhone {
                Toggle(isOn: $marginGlosses) { Label("Glosses", systemImage: "text.alignright") }
                    .toggleStyle(.button).controlSize(.small)
                    .help(marginGlosses ? "Hide the glosses beside the verses (your notes, a commentary's line) to write in the margin (⌥⌘X)"
                                        : "Show the glosses beside the verses again (⌥⌘X)")
                    .accessibilityIdentifier("inkGlosses")
            }
            #if os(iOS)
            Toggle("Draw with Finger", isOn: $model.scriptureInk.fingerDraws).toggleStyle(.button).controlSize(.small)
                .accessibilityIdentifier("inkDrawWithFinger")
                .help("Draw with a finger while the ink bar shows; then two fingers scroll")
            #endif
        }.fixedSize())
    }

    /// The count of marks (its value names their kinds), Undo and Done.
    private func end(_ state: ScriptureInkState) -> AnyView {
        let marks = (self.marks ?? model.chapterInk.count) + also.reduce(0) { $0 + model.inkOnPage($1).count }
        return AnyView(HStack(spacing: 10) {
            Text(marks == 1 ? "1 mark" : "\(marks) marks").font(.caption).foregroundStyle(.secondary).fixedSize()
                .accessibilityIdentifier("inkMarks")
                .accessibilityValue(self.marks == nil && also.isEmpty ? model.inkKindsSummary : "")
            Button { model.undoInk(on: page, also: also.map(\.id.id)) } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!model.canUndoInk(on: page, also: also.map(\.id.id)))
                .help("Undo the last mark drawn or erased")
                .accessibilityLabel("Undo ink")
            Button("Done") { model.setInking(false) }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .accessibilityIdentifier("inkDone")
        }.fixedSize())
    }

    private func tool(_ name: String, icon: String, id: String, chosen: Bool, help: String, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            Label(name, systemImage: icon).labelStyle(.iconOnly)
                .frame(minWidth: 30, minHeight: 30)
                .padding(.horizontal, 2)
                .background(Rectangle().fill(chosen ? Theme.accent.opacity(0.18) : .clear).clipShape(RoundedRectangle(cornerRadius: 6)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// The pen's ink colours, or the highlighter's highlight colours: one branch or the other, each
    /// its own `AnyView` (docs/ipad-reliability.md: no deep generic type across the bar's branches).
    private func colors(_ state: ScriptureInkState) -> AnyView {
        // The eraser: what it takes (everything, or one kind only; lane N1).
        if state.erasing {
            @Bindable var model = model
            // The drawing box's "Erases" (DrawingSheet's eraser filter): one name and look for both.
            return AnyView(Menu {
                Picker("Erases", selection: $model.scriptureInk.eraserTakes) {
                    ForEach(EraserTakes.allCases) { Label($0.name, systemImage: $0.icon).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(state.eraserTakes.short, systemImage: "line.3.horizontal.decrease.circle")
                    .font(.caption).labelStyle(.titleAndIcon).lineLimit(1)
            }
            .fixedSize()
            .help("What the eraser takes: everything, or only ink on the words, writing in the margin and room, or highlights")
            .accessibilityIdentifier("inkEraserTakes"))
        }
        if state.highlighting {
            let chosen = state.highlightColor ?? model.lastColor
            return AnyView(HStack(spacing: 8) {
                ForEach(ScriptureInks.highlightColors, id: \.self) { name in
                    let shades = ChapterLayout.highlightColors[name] ?? ChapterLayout.highlightColors["gold"]!
                    Button { model.scriptureInk.highlightColor = name; model.scriptureInk.erasing = false } label: {
                        RoundedRectangle(cornerRadius: 4).fill(Color(cgColor: PlatformColor(hex: shades.light).cgColor))
                            .frame(width: 26, height: 18)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.accent, lineWidth: !state.erasing && chosen == name ? 2.5 : 0).padding(-3))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Highlight \(name)")
                    .accessibilityAddTraits(!state.erasing && chosen == name ? .isSelected : [])
                }
            })
        }
        // The pen's colour presets from the drawing box, and the colour in hand if it isn't one of them.
        let presets = state.tools.presets(state.pen.mode).colors
        let shown = presets.contains(state.color) ? presets : [state.color] + presets
        return AnyView(HStack(spacing: 8) {
            ForEach(shown, id: \.self) { name in
                Button { model.chooseInkColor(name) } label: {
                    Circle().fill(Color(cgColor: ScriptureInkLayer.color(name, dark: false)))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().stroke(Theme.accent, lineWidth: !state.erasing && state.color == name ? 2.5 : 0).padding(-3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ink \(DrawingTools.Palette.name(name))")
                .accessibilityAddTraits(!state.erasing && state.color == name ? .isSelected : [])
            }
        })
    }

    /// The pen's three thickness presets from the drawing box (none for the highlighter, whose
    /// width is the line's).
    private func sizes(_ state: ScriptureInkState) -> AnyView {
        guard !state.highlighting else { return AnyView(EmptyView()) }
        let sizes = state.tools.presets(state.pen.mode).sizes
        return AnyView(HStack(spacing: 6) {
            Divider().frame(height: 20)
            ForEach(Array(sizes.enumerated()), id: \.offset) { i, size in
                let chosen = !state.erasing && state.sizeIndex == i
                Button { model.chooseInkSize(i) } label: {
                    let dot = CGFloat(DrawingTools.dot(size, state.pen.mode))
                    Circle().fill(Color.primary)
                        .frame(width: dot, height: dot)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(chosen ? Theme.accent.opacity(0.18) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Thickness \(i + 1) of \(sizes.count) (the drawing box's preset)")
                .accessibilityLabel("Thickness \(i + 1)")
                .accessibilityIdentifier("inkSize\(i)")
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        })
    }
}
