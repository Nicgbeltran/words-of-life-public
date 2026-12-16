import CoreGraphics
import Foundation
import SwiftData

// Ink on Scripture itself (the newcomer walkthrough's idea 23; native-plan decision 59): a circle
// round a phrase the pastor stressed, an arrow, an underline, drawn with Apple Pencil on the
// chapter's text in an explicit mode (the reader's Ink button), shown wherever the chapter is
// read, Mac and iPad alike, and erased on either.
//
// - Scripture is never touched: the ink is a record of its own, `ScriptureInk`, anchored as a
//   highlight is (the same Anchor: verse and UTF-16 offsets, the chapter's source hash, the quote
//   checked against the library) to the word nearest the middle of what was drawn.
// - Its strokes are kept in ems of the text, from the top left of that word's first letter, so they
//   stay with their word when the text size, the column's width or the device changes: the text
//   reflows and the ink moves with its word, and grows or shrinks with the type.
// - One record is what was drawn in one go (strokes with less than a moment between them), so an
//   arrow's shaft and head stay together.
// - Erasing tombstones it (`removedAt`); Undo in the ink bar, and `restoreInk`, bring it back.
// - Since Written on the Page's step 1 (docs/written-on-the-page.md; Model/InkKinds.swift) the
//   Pencil writes on the chapter with no mode on the iPad, and each mark has a kind. Until 0.81.0 a
//   stroke that looked like an underline or a loop was kept as one, anchored to the range of words
//   it was under or round and redrawn from them by rule; since 0.81.1 (decision 106) every mark is
//   free ink and every mark, those older ones too, is drawn exactly as written. A mark made while a
//   note is open belongs to it (`noteUID`).

/// Ink drawn on a chapter's words.
@Model
final class ScriptureInk {
    #Index<ScriptureInk>([\.uid], [\.resource, \.book, \.chapter])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var start: Int = 0
    var end: Int = 0
    var sourceHash: String = ""
    @Attribute(.allowsCloudEncryption) var quote: String = ""
    var startOffset: Int = 0
    var endOffset: Int = 0
    /// The strokes ([InkStroke] as JSON), in ems from the top left of the anchored word's first letter.
    @Attribute(.allowsCloudEncryption) var strokes: Data = Data()
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// Erased (restorable).
    var removedAt: Date?
    /// What it was kept as (InkKind: "free", "underline" or "loop"; only records from before 0.81.1
    /// are underlines or loops). Every kind is drawn from its strokes. Older records are free ink.
    var kind: String = "free"
    /// The note it was made into (the note open while it was drawn), if any.
    var noteUID: String?
    /// The words either side of its word (32 letters each), so ink on a book finds its word again
    /// when the book's text changes, as a note does (Reading.locate; lane Pen on books). "" on the
    /// Bible's ink made before it.
    @Attribute(.allowsCloudEncryption) var contextBefore: String = ""
    @Attribute(.allowsCloudEncryption) var contextAfter: String = ""

    init(uid: String = UUID().uuidString.lowercased(), anchor: Anchor, strokes: [InkStroke], kind: InkKind = .free, noteUID: String? = nil) {
        self.uid = uid
        self.anchor = anchor
        self.strokes = (try? JSONEncoder().encode(strokes)) ?? Data()
        self.kind = kind.rawValue
        self.noteUID = noteUID
    }

    var inkKind: InkKind { InkKind(stored: kind) }

    var anchor: Anchor {
        get {
            Anchor(resource: resource, book: book, chapter: chapter, start: start, end: end, sourceHash: sourceHash,
                   quote: quote, startOffset: startOffset, endOffset: endOffset, contextBefore: contextBefore, contextAfter: contextAfter)
        }
        set {
            resource = newValue.resource; book = newValue.book; chapter = newValue.chapter
            start = newValue.start; end = newValue.end; sourceHash = newValue.sourceHash
            quote = newValue.quote; startOffset = newValue.startOffset; endOffset = newValue.endOffset
            contextBefore = newValue.contextBefore; contextAfter = newValue.contextAfter
        }
    }

    var inkStrokes: [InkStroke] { (try? JSONDecoder().decode([InkStroke].self, from: strokes)) ?? [] }
}

/// One stroke of ink on the text: a colour (DrawingFormat's names, or "#rrggbb"), a width and
/// points, all in ems of the text ([x, y, pressure 0–1]). Since 0.78 each stroke is written with one
/// of the drawing box's pens (`tool`: the shared format's "pen", "brush" or "pencil", with `width`
/// its size and `dash` its line style) and drawn as the box draws it (StrokeArt), pressure and all;
/// older ink has no tool and is an even line `width` wide, as before.
struct InkStroke: Codable, Equatable, Hashable {
    var color: String
    var width: Double
    var points: [[Double]]
    var tool: String? = nil
    var dash: String? = nil

    /// The tool older ink is drawn with: not one of the format's, so DrawingFormat.penWidth keeps
    /// its width whatever the pressure (an even line).
    static let evenLine = "line"

    /// The stroke in the shared format, in the view's points: from `origin` (its word's top left)
    /// at `em` points to the em.
    func drawn(origin: CGPoint, em: CGFloat) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: tool ?? Self.evenLine, color: color, size: width * Double(em),
                           points: ScriptureInks.absolutePoints(points, origin: origin, em: em), dash: dash)
    }
}

/// The pens the Bible's ink bar offers: the drawing box's own (DrawingTools: the pen, which is the
/// ball pen, the brush pen and the pencil), with the box's colour and thickness presets. `pen` was
/// the fountain pen, no longer offered (the author, 2026-10-23): kept so a saved choice decodes, and
/// read as the ball pen (`ScriptureInkState.loadChoice`).
enum BiblePen: String, CaseIterable, Codable, Identifiable, Sendable {
    case pen, ball, brush, pencil
    /// What the ink bar offers, in its order.
    static let offered: [BiblePen] = [.ball, .brush, .pencil]
    var id: String { rawValue }
    var mode: DrawingTools.Mode {
        switch self {
        case .pen: .pen
        case .ball: .ball
        case .brush: .brush
        case .pencil: .pencil
        }
    }
    var name: String {
        switch self {
        case .pen, .ball: "Pen"
        case .brush: "Brush"
        case .pencil: "Pencil"
        }
    }
    var icon: String {
        switch self {
        case .pen, .ball: "pencil.tip"
        case .brush: "paintbrush.pointed"
        case .pencil: "pencil"
        }
    }
    var help: String {
        switch self {
        case .pen, .ball: "Pen: an even line, however you press"
        case .brush: "Brush pen: from a hairline to bold as you press"
        case .pencil: "Pencil: graphite, darker as you press"
        }
    }
}

/// The pen in hand on the Bible, as the ink layer needs it: the pen, its colour, its size in the
/// format's units (the drawing box's; a unit is a point of text at 18 points), line style and feel.
struct InkPen: Equatable {
    var pen: BiblePen = .ball
    var color = "red"
    var size = 2.5
    var dash: String?
    var feel = DrawingTools.Feel()

    /// The box's pen for a stroke written in the text view's points, the type at `em` points.
    func ink(em: CGFloat, pressure: Bool) -> PenInk {
        PenInk(mode: pen.mode, color: color, size: size * Double(em) / ScriptureInks.unitsEm, dash: dash, feel: feel, pressure: pressure)
    }
}

/// A chapter's ink, placed for the reader: each record's anchor (where its word starts in the
/// verse) and its strokes; its kind and where its words end (an older underline's or loop's).
struct PlacedInk: Equatable, Identifiable {
    var id: String
    var verse: Int
    var offset: Int
    var strokes: [InkStroke]
    var kind: InkKind = .free
    var endVerse: Int? = nil
    var endOffset: Int? = nil

    /// The words it's on (an older underline's or loop's whole range; free ink's word).
    var span: InkSpan { InkSpan(start: verse, end: endVerse ?? verse, startOffset: offset, endOffset: endOffset ?? offset) }
}

enum ScriptureInks {
    /// The colours offered in the ink bar (a pen's red first: what a pastor's emphasis gets).
    static let colors = ["red", "blue", "ink", "gold", "green", "purple"]
    /// Ink's width, in ems (about a fine pen's at reading size).
    static let width = 0.09
    /// Strokes with less than this between them are one mark (an arrow's shaft and head).
    static let pause = 1.0
    static let mostStrokes = 60, mostPoints = 8000
    /// Reader options › "Apple Pencil writes on the text" (on by default, kept per device in the
    /// view settings, AppModel.viewDefaults, so a debug copy never writes the author's).
    static let pencilKey = "pencilWritesOnBible"
    /// The highlighter's colours in the ink bar (highlight colours, as the selection bar has them).
    static let highlightColors = ["gold", "green", "blue", "rose", "purple", "orange"]
    /// The pen in hand on the Bible as the reader last set it, for writing on the page where the
    /// pen isn't passed (the facing page's room; PageWritingViews sets it, decision 105).
    @MainActor static var pagePen = InkPen()

    /// Points of a stroke drawn in the view, in ems from `origin` (the anchored word's top left).
    static func relative(_ points: [CGPoint], pressure: [Double]? = nil, origin: CGPoint, em: CGFloat) -> [[Double]] {
        let e = max(Double(em), 1)
        return points.enumerated().map { i, p in
            [round3((Double(p.x - origin.x)) / e), round3((Double(p.y - origin.y)) / e), pressure.map { $0.indices.contains(i) ? $0[i] : 0.5 } ?? 0.5]
        }
    }

    /// The format's units to the em: the drawing box's sizes are points of text at 18 points
    /// (PageWritings uses the same scale), so a pen's size grows and shrinks with the type.
    static let unitsEm = 18.0

    /// Points back in the view with their pressure ([x, y, pressure]), from the word's top left.
    static func absolutePoints(_ points: [[Double]], origin: CGPoint, em: CGFloat) -> [[Double]] {
        points.map { [Double(origin.x) + ($0.first ?? 0) * Double(em), Double(origin.y) + ($0.count > 1 ? $0[1] : 0) * Double(em),
                      $0.count > 2 ? min(1, max(0, $0[2])) : 0.5] }
    }

    /// The same points back in the view, from where the word is now and the text's size now.
    static func absolute(_ points: [[Double]], origin: CGPoint, em: CGFloat) -> [CGPoint] {
        points.map { CGPoint(x: origin.x + CGFloat($0.first ?? 0) * em, y: origin.y + CGFloat($0.count > 1 ? $0[1] : 0) * em) }
    }

    static func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

    /// A go's strokes with no more points between them than a mark keeps: every other point taken
    /// out of the longest until they fit (each keeps its ends), so a long go of writing is kept,
    /// a little less finely, rather than refused.
    static func thinned(_ strokes: [DrawingData.Stroke]) -> [DrawingData.Stroke] {
        var out = Array(strokes.prefix(mostStrokes))
        while out.reduce(0, { $0 + $1.points.count }) > mostPoints,
              let i = out.indices.max(by: { out[$0].points.count < out[$1].points.count }), out[i].points.count > 2 {
            let p = out[i].points
            out[i].points = p.enumerated().filter { $0.offset % 2 == 0 || $0.offset == p.count - 1 }.map(\.element)
        }
        return out
    }

    /// The word around a place in a verse's text (UTF-16 offsets): letters, digits and apostrophes;
    /// a place between words takes the word before it, or after it at the start.
    static func word(in text: String, at offset: Int) -> (start: Int, end: Int)? {
        let units = Array(text.utf16)
        guard !units.isEmpty else { return nil }
        func isWord(_ i: Int) -> Bool {
            guard units.indices.contains(i), let s = Unicode.Scalar(units[i]) else { return false }
            return CharacterSet.alphanumerics.contains(s) || s == "'" || s == "’"
        }
        var i = min(max(0, offset), units.count - 1)
        if !isWord(i) {
            // The nearest word, before it first (a mark just after a word belongs to that word).
            guard let near = (1...24).lazy.flatMap({ [i - $0, i + $0] }).first(where: isWord) else {
                let s = Unicode.Scalar(units[i]).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? true
                return s ? nil : (i, i + 1)  // a dash or a quotation mark alone: that one character
            }
            i = near
        }
        var a = i, b = i + 1
        while isWord(a - 1) { a -= 1 }
        while isWord(b) { b += 1 }
        return (a, b)
    }

    /// Strokes checked as they're kept: colours known, points finite and not too many.
    static func checked(_ strokes: [InkStroke]) throws -> [InkStroke] {
        guard !strokes.isEmpty, strokes.count <= mostStrokes, strokes.reduce(0, { $0 + $1.points.count }) <= mostPoints else {
            throw StudyActions.Problem.message("Ink is up to \(mostStrokes) strokes at a time")
        }
        return try strokes.map { s in
            guard DrawingFormat.isColor(s.color), s.width > 0, s.width < 2, !s.points.isEmpty,
                  s.tool.map({ DrawingFormat.tools.contains($0) && $0 != "marker" }) ?? true,
                  s.dash.map({ $0 == "dashed" || $0 == "dotted" }) ?? true,
                  s.points.allSatisfy({ $0.count >= 2 && $0.allSatisfy(\.isFinite) && abs($0[0]) < 500 && abs($0[1]) < 500 }) else {
                throw StudyActions.Problem.message("That ink can't be kept")
            }
            return s
        }
    }

    // MARK: The archive (`scripture_ink`, StudyExport)

    @MainActor
    /// `strokes`: what each group shows (lane N2: its pieces, the blob until it moves), so `wol ink`
    /// and the web restore read the same strokes as before.
    static func exportRows(_ inks: [ScriptureInk], strokes: (ScriptureInk) -> Data = { $0.strokes }) -> [String: Any] {
        let iso = StudyExport.iso
        return [
            "version": 1,
            "inks": inks.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map { ink -> [String: Any] in
                var row = StudyExport.anchorRow(ink.anchor)
                row.merge(["id": ink.uid, "strokes": String(decoding: strokes(ink), as: UTF8.self), "created_at": iso(ink.createdAt),
                           "updated_at": iso(ink.updatedAt), "removed_at": iso(ink.removedAt),
                           "kind": ink.inkKind.rawValue, "note_uid": ink.noteUID.map { $0 as Any } ?? NSNull()]) { $1 }
                return row
            },
        ]
    }

    /// Inks of an archive's `scripture_ink`, by ID. With a library, each anchor is checked against
    /// it as a new highlight's is; one whose words can't be found is left out and counted in `problems`.
    /// `onBooks`: book_study's `ink` (lane Pen on books), each on a book's page, its shape checked
    /// (its words are found by quote when the page is read, as a note's on a book are).
    @MainActor
    /// `withPieces`: ink groups whose strokes the archive keeps as pieces (lane N2): their `strokes`
    /// row is only the view, which may be empty or long, so it isn't checked here.
    static func importRows(_ section: [String: Any], context: ModelContext, library: Library?, onBooks: Bool = false,
                           withPieces: Set<String> = []) throws -> (added: Int, problems: Int) {
        let have = Set(try context.fetch(FetchDescriptor<ScriptureInk>()).map(\.uid))
        var added = 0, problems = 0, seen = have
        func anchor(_ r: [String: Any]) -> Anchor? {
            // A book of any kind, one this build doesn't know too: kept and exported, drawn where it knows the kind.
            if onBooks { return WebImport.anchor(r).flatMap { PageWritings.onABook($0.resource) ? $0 : nil } }
            guard let library else { return WebImport.anchor(r) }
            guard let book = r["book"] as? String, let number = r["chapter"] as? Int, let chapter = library.chapter(book, number),
                  let start = r["start"] as? Int, let end = r["end"] as? Int else { return nil }
            guard var exact = try? StudyActions.anchor(in: chapter, start: start, end: end, startOffset: r["start_offset"] as? Int,
                                                       endOffset: r["end_offset"] as? Int) else { return nil }
            // The words either side as the archive kept them (none on ink made before lane Pen on
            // books), so a verified restore gives back the same rows.
            exact.contextBefore = r["context_before"] as? String ?? ""
            exact.contextAfter = r["context_after"] as? String ?? ""
            return exact
        }
        for r in section["inks"] as? [[String: Any]] ?? [] {
            guard let uid = r["id"] as? String, !uid.isEmpty, !seen.contains(uid) else { continue }
            let viewOnly = withPieces.contains(uid)
            guard let anchor = anchor(r), anchor.isScripture != onBooks,
                  let text = r["strokes"] as? String, let strokes = try? JSONDecoder().decode([InkStroke].self, from: Data(text.utf8)),
                  viewOnly || (try? checked(strokes)) != nil else {
                problems += 1
                continue
            }
            // Kinds came with Written on the Page's step 1: an older archive's rows are free ink in no note.
            let ink = ScriptureInk(uid: uid, anchor: anchor, strokes: strokes, kind: InkKind(stored: r["kind"] as? String),
                                   noteUID: (r["note_uid"] as? String).flatMap { $0.isEmpty ? nil : $0 })
            ink.createdAt = WebImport.date(r["created_at"]) ?? .now
            ink.updatedAt = WebImport.date(r["updated_at"]) ?? ink.createdAt
            ink.removedAt = WebImport.date(r["removed_at"])
            context.insert(ink)
            seen.insert(uid)
            added += 1
        }
        return (added, problems)
    }
}

/// The reader's ink bar (per window): showing or not, the pen, highlighter or eraser, the colours,
/// whether a finger draws too, and what Undo in the ink bar takes back. With Apple Pencil writing
/// on the Bible (the iPad's Reader option) the Pencil draws whether the bar shows or not: the bar
/// only chooses the tool, and Done hides it.
struct ScriptureInkState {
    var active = false
    var erasing = false
    var color = "red"
    /// The pen in hand (the drawing box's: the pen, brush or pencil) and which of its thickness
    /// presets; its presets themselves are the box's (`tools`, read when the bar shows).
    var pen: BiblePen = .ball
    var sizeIndex = 2
    var tools = DrawingTools.load()

    /// The pen in hand, for the ink layer.
    var inkPen: InkPen {
        let presets = tools.presets(pen.mode)
        let i = min(max(0, sizeIndex), presets.sizes.count - 1)
        let style = presets.styles.indices.contains(i) ? presets.styles[i] : .solid
        return InkPen(pen: pen, color: color, size: presets.sizes.isEmpty ? 2.5 : presets.sizes[i],
                      dash: DrawingTools.styledModes.contains(pen.mode) && style != .solid ? style.rawValue : nil,
                      feel: tools.feel(pen.mode))
    }

    /// The Bible's pen, colour and size, kept on this device (the view settings: a debug copy never writes the author's).
    static let choiceKey = "bibleInkPen"
    /// `sizes`: how many thicknesses the pen had when this was chosen (nil: from when each had three).
    struct Choice: Codable { var pen: BiblePen; var color: String; var size: Int; var sizes: Int? = nil }
    mutating func loadChoice(_ defaults: UserDefaults) {
        guard let data = defaults.data(forKey: Self.choiceKey), let c = try? JSONDecoder().decode(Choice.self, from: data) else { return }
        // A choice of the fountain pen, no longer offered, is the pen (the ball pen).
        pen = c.pen == .pen ? .ball : c.pen
        if DrawingFormat.isColor(c.color) { color = c.color }
        // A choice from when there were three stays on that thickness, the finer ones having come in below it.
        let count = tools.presets(pen.mode).sizes.count
        sizeIndex = max(0, min(count - 1, c.size + (c.sizes == nil ? count - 3 : 0)))
    }
    func saveChoice(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(Choice(pen: pen, color: color, size: sizeIndex, sizes: tools.presets(pen.mode).sizes.count)) { defaults.set(data, forKey: Self.choiceKey) }
    }
    /// The highlighter: a stroke across words highlights them (a real highlight, AppModel.highlight).
    var highlighting = false
    /// The highlighter's colour; nil for the last highlight colour used.
    var highlightColor: String?
    /// Draw with Finger (the ink bar's toggle): a finger draws as Apple Pencil does while the ink bar
    /// shows (then two fingers scroll); `fingerDrawsNow`. In the simulator, which has no Pencil, it
    /// starts on.
    var fingerDraws: Bool = {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }()
    /// A finger draws now: Draw with Finger is on and the ink bar shows. One rule for the words, the
    /// margin, rooms and the facing page; with the bar hidden a finger scrolls and taps, and only the
    /// Pencil writes (the author, 2026-10-18, after the UX review of N1: a finger wrote in the margin
    /// with the bar hidden, where nothing showed the toggle was on).
    var fingerDrawsNow: Bool { active && fingerDraws }
    enum Step: Equatable {
        case added(String), erased(String)
        /// The highlighter's stroke, or the eraser's rub of words out of their highlights, on a page
        /// ("NASB95" for the Bible's, a book page's id): the highlight changes it made, taken back by ID
        /// (lane Pen on books; Codex's reviews: by count it took back the newest change anywhere,
        /// another page's, and the highlighter's stroke had no step at all).
        case highlightChanges(page: String, actions: [String])
        /// A stroke written in a room or margin section, or an eraser's pass over them (lane N1's ops,
        /// by the stroke's op or the pass): its place among the steps is taken when the op is queued,
        /// what it changed is filled in when it's kept (`writingDone`). The UX review of N1: Undo
        /// skipped them and took back the ink before.
        case writing(UUID)
    }
    /// What each writing step changed, once kept: its ops' records, strokes added and taken off, and
    /// the record's strokes before.
    struct WritingChange: Equatable {
        var uid: String
        var added: [DrawingData.Stroke]
        var removed: [DrawingData.Stroke]
        var before: [DrawingData.Stroke]
        var target: StrokeOp.Target? = nil
        var leafUndo: LeafStrokeUndo? = nil
    }
    var writingDone: [UUID: [WritingChange]] = [:]

    /// The last 50 steps are kept, and what the writing steps let go changed with them.
    mutating func trimUndo() {
        guard undo.count > 50 else { return }
        for gone in undo.prefix(undo.count - 50) {
            if case .writing(let id) = gone { writingDone[id] = nil }
        }
        undo.removeFirst(undo.count - 50)
    }
    /// What the eraser takes (the ink bar's Eraser menu; lane N1), kept for the window.
    var eraserTakes: EraserTakes = .everything
    var undo: [Step] = []
    /// The chapter's placed ink, worked out once per change to the study.
    let cache = InkCache()
    /// Book pages' placed ink, the same way (lane Pen on books; BookPen.swift).
    let bookCache = BookInkCache()

    final class InkCache {
        var key = ""
        var placed: [PlacedInk] = []
    }
}

/// A book page's placed ink, worked out once per page and change (ScriptureInkState's `cache` is the
/// Bible's chapter's; App/BookPen.swift).
final class BookInkCache {
    var entries: [String: (key: String, placed: [PlacedInk])] = [:]
}

extension StudyActions {
    func ink(_ uid: String) -> ScriptureInk? { fetch(ScriptureInk.self, #Predicate { $0.uid == uid }).first }

    /// A chapter's ink (the Bible's: `resource` NASB95), erased ink too with `removed`.
    func inks(book: String, chapter: Int, removed: Bool = false) -> [ScriptureInk] {
        inks(resource: StudyBible.id, book: book, chapter: chapter, removed: removed)
    }

    /// A page's ink: the Bible's chapter (`resource` NASB95) or a book's page (`book:…`, `vault:…`,
    /// `commentary:…`, `sermons:…`, its page's key and number; lane Pen on books). A commentary's
    /// John 3 is book John, chapter 3 too: the resource keeps the two apart.
    func inks(resource: String, book: String, chapter: Int, removed: Bool = false) -> [ScriptureInk] {
        fetch(ScriptureInk.self, #Predicate { $0.book == book && $0.chapter == chapter && $0.resource == resource })
            .filter { ($0.removedAt != nil) == removed }
            .sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }
    }

    /// Keeps ink drawn on the words `anchor` names (checked against the library already, or a book's
    /// page as it reads now): free ink on its word, or an underline or a loop on the words it's under
    /// or round; in a note if one was open.
    @discardableResult
    func addInk(on anchor: Anchor, strokes: [InkStroke], kind: InkKind = .free, noteUID: String? = nil, uid: String? = nil, saving: Bool = true, sessionUID: String? = nil, pageUID: String? = nil) throws -> ScriptureInk {
        try requireHistoryNow()

        guard anchor.isScripture || Reading.BookID(resource: anchor.resource) != nil else {
            throw Problem.message("Ink goes on the Bible's words or a book's")
        }
        let checked = try ScriptureInks.checked(strokes)
        // The record is the ink group's place (its id, anchor and kind); its strokes are a piece, never
        // a blob rewritten on each stroke (lane N2). Older builds see the group with no strokes.
        let ink = ScriptureInk(uid: uid ?? UUID().uuidString.lowercased(), anchor: anchor, strokes: [], kind: kind, noteUID: noteUID)
        context.insert(ink)
        keepHistoryField(ink.uid, historyField(ink), at: ink.createdAt)
        let piece = WritingPiece(placeKind: "words", placeUID: ink.uid, anchor: anchor, space: "word-em",
                                    elements: checked.map { WritingElement.make($0, kind: "stroke") }, noteUID: noteUID, device: device)
        piece.sessionUID = sessionUID; piece.pageUID = pageUID
        context.insert(piece)
        log("ink-added", ink.uid, anchor.reference + (kind == .free ? "" : " (\(kind.rawValue))"))
        if saving { try saveHistory() }
        return ink
    }

    /// A go's next strokes added to its mark (lane N1: each kept as the Pencil lifts), as drawn.
    func appendInk(_ ink: ScriptureInk, strokes: [InkStroke], saving: Bool = true) throws {
        try requireHistoryNow()

        // Checked with what the group shows already (the stroke limit), then added as a piece: the
        // record's blob is never rewritten (lane N2), so another device's strokes are never lost.
        _ = try ScriptureInks.checked(drawnStrokes(ink) + strokes)
        context.insert(WritingPiece(placeKind: "words", placeUID: ink.uid, anchor: ink.anchor, space: "word-em",
                                    elements: strokes.map { WritingElement.make($0, kind: "stroke") }, noteUID: ink.noteUID, device: device))
        log("ink-added-to", ink.uid, ink.anchor.reference)
        if saving { try saveHistory() }
    }

    /// Erases ink (restorably), or brings it back.
    func erase(_ ink: ScriptureInk, restore: Bool = false) throws {
        try requireHistoryNow()

        keepHistoryField(ink.uid, historyField(ink), baseline: true)
        ink.removedAt = restore ? nil : .now
        keepHistoryField(ink.uid, historyField(ink))
        ink.updatedAt = .now
        log(restore ? "ink-restored" : "ink-erased", ink.uid, ink.anchor.reference)
        try saveHistory()
    }
}

extension AppModel {
    /// The chapter showing's ink, placed for the reader (worked out again after each change).
    var chapterInk: [PlacedInk] {
        if historyIsFresh { return [] }
        if let page = historyPage {
            return page.places.filter { $0.0.kind == "words" }.map { p, elements in
                PlacedInk(id: p.id, verse: p.anchor.start, offset: p.anchor.startOffset,
                    strokes: elements.compactMap { $0.kind == "stroke" ? $0.value(InkStroke.self) : nil }, kind: InkKind(rawValue: p.inkKind) ?? .free,
                    endVerse: p.anchor.end, endOffset: p.anchor.endOffset)
            }
        }
        guard let chapter, !showsOtherBible else { return [] }
        let key = "\(chapter.book) \(chapter.chapter) \(chapter.sha256) \(revision) \(inkRevision)"
        let cache = scriptureInk.cache
        if cache.key != key {
            cache.placed = actions.inks(book: chapter.book, chapter: chapter.chapter).filter { !UnanchoredMarks.isUnanchored($0.anchor, in: chapter, ink: true) }.map {
                PlacedInk(id: $0.uid, verse: $0.start, offset: $0.startOffset, strokes: actions.drawnStrokes($0), kind: $0.inkKind,
                          endVerse: $0.end, endOffset: $0.endOffset)
            }
            cache.key = key
        }
        return cache.placed
    }
}

extension AppModel {
    /// A word stroke just kept: its mark alone is read again, so the redraw after it doesn't read every
    /// mark of the chapter's strokes for each stroke (lane bible-ink-speed). `before`: `inkRevision` as
    /// it was: the marks kept must be what that showed, or they're read whole as ever.
    func patchChapterInk(_ uid: String, before: Int) {
        guard let chapter, !showsOtherBible, !historyIsFresh, historyPage == nil, let ink = actions.ink(uid),
              ink.resource == StudyBible.id, ink.book == chapter.book, ink.chapter == chapter.chapter else { return }
        // Erased meanwhile (another device, mid-go): the key stays old, so the next read leaves it off.
        guard ink.removedAt == nil else { return }
        func key(_ revisionOfInk: Int) -> String { "\(chapter.book) \(chapter.chapter) \(chapter.sha256) \(revision) \(revisionOfInk)" }
        let cache = scriptureInk.cache
        guard cache.key == key(before), !UnanchoredMarks.isUnanchored(ink.anchor, in: chapter, ink: true) else { return }
        let placed = PlacedInk(id: ink.uid, verse: ink.start, offset: ink.startOffset, strokes: actions.drawnStrokes(ink), kind: ink.inkKind,
                               endVerse: ink.end, endOffset: ink.endOffset)
        // In the order `chapterInk` reads them: oldest first, so a new mark goes last.
        if let at = cache.placed.firstIndex(where: { $0.id == uid }) { cache.placed[at] = placed } else { cache.placed.append(placed) }
        cache.key = key(inkRevision)
    }
}

/// Where a mark was drawn: its chapter, the note new marks went into then, and the highlighter's
/// colour then. On a book's page (lane Pen on books) `resource` names the book ("book:institutes")
/// and `book` and `chapter` its page's key and number, as an anchor on a book has them.
struct InkPlace: Equatable, Sendable {
    var book: String
    var chapter: Int
    var note: String?
    var highlightColor: String? = nil
    var resource = StudyBible.id

    /// On a book's page, not the Bible's.
    var isBook: Bool { Reading.BookID(resource: resource) != nil }
    /// The book's page it names (nil on the Bible).
    var page: Reading.PageID? { Reading.BookID(resource: resource).map { Reading.PageID(book: $0, key: book, number: chapter) } }
}

extension AppModel {
    /// Ink just drawn on the chapter, anchored to the word at `verse` and `start`–`end` (UTF-16
    /// offsets in its text), its strokes already in ems from that word.
    func addInk(verse: Int, start: Int, end: Int, strokes: [InkStroke], uid: String? = nil) {
        addInk(.free, on: InkSpan(start: verse, end: verse, startOffset: start, endOffset: end), strokes: strokes, uid: uid)
    }

    /// A go's next stroke, added to its mark (ScriptureInkLayer; lane N1).
    func appendInk(_ uid: String, strokes: [InkStroke]) {
        // A pending stroke can arrive after sync removes its group. Keep that stroke in the
        // same restorable group without restoring the group or blocking the window's queue.
        guard let ink = actions.ink(uid) else { return }
        _ = savePage(ink: true) { try actions.appendInk(ink, strokes: strokes) }
    }

    /// Ink of a kind on the words `span` names (free ink's word; an underline's or a loop's range,
    /// as records from before 0.81.1 have them). It goes into the note open now (Written on the Page: the open note is a layer),
    /// and the note is told its words joined it.
    func addInk(_ kind: InkKind, on span: InkSpan, strokes: [InkStroke], uid: String? = nil, drawnOn: InkPlace? = nil) {
        // The page it was drawn on, if the page has turned since (else the page showing now), and the
        // note new marks went into then, even on the same page (Codex's second review of the N1
        // follow-up: another note opened before the hand-off took the mark).
        let elsewhere = drawnOn.flatMap { place in
            place.book == chapter?.book && place.chapter == chapter?.chapter ? nil : place
        }
        guard let chapter = elsewhere.map({ library.chapter($0.book, $0.chapter) }) ?? chapter else { return }
        let noteUID = drawnOn.map(\.note) ?? noteForNewMarks
        var kept: Anchor?
        _ = savePage(ink: true) {
            let anchor = try StudyActions.anchor(in: chapter, start: span.start, end: span.end, startOffset: span.startOffset, endOffset: span.endOffset)
            let ink = try actions.addInk(on: anchor, strokes: strokes, kind: kind, noteUID: noteUID, uid: uid)
            scriptureInk.undo.append(.added(ink.uid))
            kept = anchor
        }
        // Joined to the note it went into, kept late or not (Codex's third review of the N1 branch:
        // a late mark skipped this, so its note didn't show at the words).
        if let kept { markJoinedNote(kept, into: noteUID) }
    }

    /// The highlighter's stroke: the words it crossed, highlighted through the app's own highlight
    /// path (the selection bar's), so they join the open note as any highlight does. The words are
    /// selected only for that moment; nothing stays selected.
    func highlightWithInk(_ span: InkSpan) {
        guard surface == nil, chapter != nil else { return }
        highlightWithInk(span, drawnOn: nil)
    }

    /// The highlighter's stroke handed over after the page turned or another note was opened
    /// (`drawnOn`): highlighted on the chapter it was drawn on, in the note new marks went into then,
    /// in the colour it was drawn in, as a late ink mark is kept (addInk). nil: the page showing.
    func highlightWithInk(_ span: InkSpan, drawnOn: InkPlace?) {
        if let drawnOn {
            guard let there = library.chapter(drawnOn.book, drawnOn.chapter),
                  let anchor = try? StudyActions.anchor(in: there, start: span.start, end: span.end,
                                                        startOffset: span.startOffset, endOffset: span.endOffset) else { return }
            let color = drawnOn.highlightColor ?? scriptureInk.highlightColor ?? lastColor
            do {
                let marks = actions.marks(on: anchor, in: there), target = marks.first
                let (made, action) = try actions.highlighting(anchor, color: color, style: target?.style ?? "fill", preset: nil, additive: false,
                                                              target: target, notebookUID: filingNotebookUID, noteUID: drawnOn.note, meaning: nil, in: there)
                // Joined to its note, or kept among the window's loose marks, as highlightMade does.
                if !marks.contains(where: { $0.uid == made.uid }) {
                    if made.noteUID != nil { markJoinedNote(made.anchor, into: made.noteUID) } else { looseMarkUIDs.insert(made.uid) }
                }
                scriptureInk.undo.append(.highlightChanges(page: StudyBible.id, actions: [action]))
                scriptureInk.trimUndo()
                changed()
            } catch { report(error) }
            return
        }
        let color = scriptureInk.highlightColor ?? lastColor
        selection = Selection(start: span.start, end: span.end, startOffset: span.startOffset, endOffset: span.endOffset)
        // A step of the ink bar's Undo, by the change it made (lane Pen on books; Codex's branch review).
        if let action = highlight(color) {
            scriptureInk.undo.append(.highlightChanges(page: StudyBible.id, actions: [action]))
            scriptureInk.trimUndo()
        }
        selection = nil
    }

    /// Apple Pencil's double-tap or squeeze: the eraser on or off (the pen or highlighter again).
    func toggleInkEraser() {
        scriptureInk.erasing.toggle()
        if !scriptureInk.active {
            let label = scriptureInk.erasing ? "Eraser" : (scriptureInk.highlighting ? "Highlighter" : "Pen")
            scriptureInkHud = (UUID(), label)
        }
    }

    /// The eraser went over highlighted words on the Bible: they come out of their highlights (the
    /// rest of each highlight and its notes stay), as the selection's Erase does. Undo ink brings
    /// them back.
    /// `drawnOn`: the chapter it was rubbed on, when the page has turned since (never the one showing).
    func eraseHighlights(_ spans: [InkSpan], drawnOn: InkPlace? = nil) {
        let there = drawnOn.map { library.chapter($0.book, $0.chapter) } ?? (surface == nil ? chapter : nil)
        guard let chapter = there else { return }
        var done: [String] = []
        for span in spans {
            guard let anchor = try? StudyActions.anchor(in: chapter, start: span.start, end: span.end,
                                                         startOffset: span.startOffset, endOffset: span.endOffset) else { continue }
            do {
                if let action = try actions.erasing(anchor, in: chapter).action { done.append(action) }
            } catch { report(error) }
        }
        guard !done.isEmpty else { return }
        scriptureInk.undo.append(.highlightChanges(page: StudyBible.id, actions: done))
        scriptureInk.trimUndo()
        changed()
    }

    func eraseInk(_ uid: String) {
        guard let ink = actions.ink(uid) else { return }
        if historyIsNow, !showsOtherBible, let chapter = library.chapter(ink.book, ink.chapter),
           UnanchoredMarks.isUnanchored(ink.anchor, in: chapter, ink: true) { return }
        _ = savePage(ink: true) {
            try actions.erase(ink)
            scriptureInk.undo.append(.erased(uid))
        }
    }

    /// The page an Undo step belongs to (lane Pen on books): "NASB95" for the Bible's (any chapter,
    /// as before), a book page's id (Reading.PageID's: "book:institutes|institutes|3") for a book's.
    func inkUndoPage(_ step: ScriptureInkState.Step) -> String {
        func page(_ resource: String, _ book: String, _ chapter: Int) -> String {
            Reading.BookID(resource: resource).map { Reading.PageID(book: $0, key: book, number: chapter).id } ?? StudyBible.id
        }
        switch step {
        case .added(let uid), .erased(let uid): return actions.ink(uid).map { page($0.resource, $0.book, $0.chapter) } ?? StudyBible.id
        case .highlightChanges(let at, _): return at
        case .writing(let id):
            if case let .leaf(uid, _) = scriptureInk.writingDone[id]?.first?.target, let leaf = actions.leaf(uid) { return page(leaf.resource, leaf.book, leaf.chapter) }
            if let uid = scriptureInk.writingDone[id]?.first?.uid, let record = actions.pageWriting(uid) {
                return page(record.resource, record.book, record.chapter)
            }
            if let op = strokeOps.pending().first(where: { ($0.pass ?? $0.id) == id }) {
                if let record = actions.pageWriting(op.target.uid) { return page(record.resource, record.book, record.chapter) }
                if case let .newSection(_, book, chapter, _, _, at, _) = op.target { return page(at?.resource ?? StudyBible.id, book, chapter) }
            }
            return StudyBible.id
        }
    }

    /// Whether a bar's Undo has a step on its page (`page`: "NASB95" for the Bible's, a book page's id)
    /// or the pages it also serves (`also`: the iPhone's book below the Bible).
    func canUndoInk(on page: String = StudyBible.id, also: [String] = []) -> Bool {
        let pages = Set([page] + also)
        return scriptureInk.undo.contains { pages.contains(inkUndoPage($0)) }
    }

    /// Takes back the last ink drawn or erased in this window's ink mode on `page` (the bar's: the
    /// Bible's, or a book page's id; lane Pen on books: a book's Undo never takes a Bible stroke, nor
    /// the Bible's a book's). Writing still waiting is kept first, so its step is filled in (Codex's
    /// review of the follow-up: Undo pressed while a stroke was being kept took back the ink before it).
    func undoInk(on page: String = StudyBible.id, also: [String] = []) {
        drainPageWriting()
        let pages = Set([page] + also)
        guard let i = scriptureInk.undo.lastIndex(where: { pages.contains(inkUndoPage($0)) }) else { return }
        let step = scriptureInk.undo.remove(at: i)
        switch step {
        case .added(let uid): if let ink = actions.ink(uid) { _ = save { try actions.erase(ink) } }
        case .erased(let uid): if let ink = actions.ink(uid) { _ = save { try actions.erase(ink, restore: true) } }
        case let .highlightChanges(_, done):
            // Its own changes, newest first; one changed since says so (StudyActions.undo refuses it).
            for uid in done.reversed() {
                guard let action = actions.fetch(HighlightAction.self, #Predicate { $0.uid == uid }).first, action.undoneAt == nil else { continue }
                do { try actions.undo(action) } catch { report(error) }
            }
            changed()
        case let .writing(step):
            // What wasn't kept (its save still failing) is let go; what was is taken back.
            strokeOps.cancel(step: step)
            for change in (scriptureInk.writingDone.removeValue(forKey: step) ?? []).reversed() {
                // A room removed since is left as it was removed: Undo neither changes it out of
                // sight nor brings it back (its Restore does; lane ni-ink's data-safety review).
                if case let .leaf(uid, page) = change.target {
                    guard let leaf = actions.leaf(uid), leaf.removedAt == nil, let lease = change.leafUndo else { continue }
                    strokeOps.add(StrokeOp(target: .leaf(uid: uid, page: page), change: .undoLeaf(lease), lineEms: pageLineEms, undoing: true))
                    continue
                }
                guard let record = actions.pageWriting(change.uid), record.removedAt == nil else { continue }
                // Written: taken off again (an occurrence each, kept as a removal; lane N2).
                if !change.added.isEmpty {
                    strokeOps.add(StrokeOp(target: .writing(uid: change.uid), change: .remove(change.added, seen: actions.drawnDrawing(record)), go: UUID(),
                                           lineEms: pageLineEms, undoing: true))
                }
                // Erased: only the occurrences still missing come back, worked out when the op is kept
                // (Bring Back Earlier Writing, in another window, may have brought some back already, or
                // do so while this op waits; Codex's reviews of the follow-up).
                if !change.removed.isEmpty {
                    strokeOps.add(StrokeOp(target: .writing(uid: change.uid), change: .restore(change.removed, before: change.before),
                                           lineEms: pageLineEms, undoing: true))
                }
            }
            strokeOps.drain()
        }
    }

    /// An op on the page's writing was queued: its Undo step takes its place now, so steps stay in
    /// the order things were done (a stroke's op is kept a moment after ink on the words would be).
    /// An eraser's pass is one step.
    func reserveWritingUndo(_ op: StrokeOp) {
        guard !op.undoing else { return }
        let step = op.pass ?? op.id
        if !scriptureInk.undo.contains(.writing(step)) { scriptureInk.undo.append(.writing(step)) }
        scriptureInk.trimUndo()
    }

    /// An op on the page's writing was kept and saved: what its Undo step takes back.
    func recordWritingUndo(_ op: StrokeOp, _ prepared: PreparedStrokes) {
        guard !op.undoing else { return }
        let step = op.pass ?? op.id
        guard scriptureInk.undo.contains(.writing(step)) else { return }
        scriptureInk.writingDone[step, default: []].append(ScriptureInkState.WritingChange(
            uid: op.target.uid, added: prepared.added, removed: prepared.removed, before: PageWritings.strokes(prepared.from), target: op.target, leafUndo: prepared.leafUndo))
    }

    /// The bar's pen (one of the drawing box's: the pen, brush or pencil), kept on this device; its
    /// presets are read from the box again, so a colour or size changed there shows here.
    func chooseInkPen(_ pen: BiblePen) {
        scriptureInk.pen = pen == .pen ? .ball : pen
        scriptureInk.highlighting = false
        scriptureInk.erasing = false
        scriptureInk.tools = DrawingTools.load()
        scriptureInk.saveChoice(AppModel.viewDefaults)
    }

    func chooseInkColor(_ color: String) {
        scriptureInk.color = color
        scriptureInk.highlighting = false
        scriptureInk.erasing = false
        scriptureInk.saveChoice(AppModel.viewDefaults)
    }

    func chooseInkSize(_ index: Int) {
        scriptureInk.sizeIndex = index
        scriptureInk.highlighting = false
        scriptureInk.erasing = false
        scriptureInk.saveChoice(AppModel.viewDefaults)
    }

    /// The ink bar shown or hidden (Done). Its Undo steps stay, the last 50: with Apple Pencil
    /// writing on the Bible the Pencil draws with the bar hidden too, and Undo is in the bar.
    func setInking(_ on: Bool) {
        guard !on || historyReturnToNow() else { return }
        scriptureInk.active = on
        // Done: the eraser takes everything again, so a narrowed eraser never acts out of sight (the
        // Pencil's double-tap erases with the bar hidden; the UX review of N1).
        if !on { scriptureInk.eraserTakes = .everything }
        if on { scriptureInk.tools = DrawingTools.load() }
        scriptureInk.trimUndo()
        if on { selection = nil }
    }
}
