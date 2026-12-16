import CoreGraphics
import Foundation
import SwiftData

// Writing on the Bible's page itself (docs/written-on-the-page.md; lane 4 of the Written on the
// Page build): the margin lane at the text's right, where the Pencil writes level with a verse
// (choice 4A), and room opened under a highlighted verse (choice 2B). Both are one record,
// `PageWriting`, beside or under verses, never inside Scripture.
//
// - `place` "margin": a section of the margin lane, level with its first verse. Its `title` is its
//   heading; a section folds to one line (title, count, first words) and `folded` syncs.
// - `place` "room": ruled room under its last verse, made on purpose (the selection bar's Make room,
//   with the number of lines he chooses, or Claude's openRoom): `keep`, so it stays while empty until
//   he removes it. Its grab handle and menu set its size in whole lines, never below its writing.
//   (0.77.0's highlights opened room by themselves, not kept; such empty room no longer shows and is
//   tombstoned when its chapter is left.)
// - `height` is in ems of the text (its saved height, never measured from a view): ChapterLayout
//   opens that much room after the verse (NSParagraphStyle.paragraphSpacing), so a verse's row
//   grows from data (docs/ipad-reliability.md › Drawing layout hang).
// - `drawing` is the shared drawing JSON (DrawingFormat), in units of the text at 18 points
//   (`PageWritings.referenceEm`): it grows and shrinks with the type as ScriptureInk does, and
//   server/drawings.py can draw it for `wol` and Claude.
// - Nothing is deleted for good: removing tombstones (`removedAt`); an empty highlight's room is
//   tombstoned when it closes.
// - `text` (lane B): a short typed text in a margin section, typed on the Mac (where no Pencil
//   writes) and shown on the iPad. It is wrapped by letters, never measured
//   (`PageWritings.typedLines`), so its height is data too.

/// Writing in the Bible page's margin lane or in room under a verse.
@Model
final class PageWriting {
    #Index<PageWriting>([\.uid], [\.resource, \.book, \.chapter])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    /// The note this writing went into (the open note's layer), if one was open.
    var noteUID: String?
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    /// The verses it sits beside ("margin") or under ("room": under `end`).
    var start: Int = 0
    var end: Int = 0
    /// "margin" or "room".
    var place: String = "margin"
    /// The section's heading ("" for none).
    @Attribute(.allowsCloudEncryption) var title: String = ""
    /// Its order among sections at the same verse.
    var order: Double = 0
    var folded: Bool = false
    /// Its saved height, in ems of the text.
    var height: Double = 0
    /// Room opened on purpose (not a highlight's side effect): it stays open while empty.
    var keep: Bool = false
    /// The strokes: DrawingFormat JSON in reference units (empty: nothing written yet).
    @Attribute(.externalStorage) var drawing: Data = Data()
    /// A short typed text in a margin section (the Mac's margin lines), above its ink; nil for none.
    @Attribute(.allowsCloudEncryption) var text: String?
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// Removed (restorable).
    var removedAt: Date?
    /// Which margin a section is in (lane side-margins): "" the right margin (every section before it),
    /// "left" the left. Rooms are "". Older builds ignore it and show a left section on the right.
    var side: String = ""
    /// On a book's page (lane Pen on books; `resource` names the book, `book` and `chapter` the page,
    /// `start` and `end` its paragraphs): the page's hash when it was written, its paragraph's words
    /// (up to 1,000 letters) and 32 letters of the paragraphs either side, so it finds its paragraph
    /// again when the book's text changes (Reading.paragraph). "" on the Bible's.
    var sourceHash: String = ""
    @Attribute(.allowsCloudEncryption) var quote: String = ""
    @Attribute(.allowsCloudEncryption) var contextBefore: String = ""
    @Attribute(.allowsCloudEncryption) var contextAfter: String = ""

    init(uid: String = UUID().uuidString.lowercased(), book: String, chapter: Int, start: Int, end: Int,
         place: PageWritings.Place, height: Double, noteUID: String? = nil) {
        self.uid = uid
        self.book = book
        self.chapter = chapter
        self.start = start
        self.end = end
        self.place = place.rawValue
        self.height = height
        self.noteUID = noteUID
    }

    var kind: PageWritings.Place { PageWritings.Place(rawValue: place) ?? .margin }
    var margin: PageWritings.Side { PageWritings.Side(stored: side) }

    /// Where it stands on a book's page (nil on the Bible's). Any "<kind>:<book>" resource counts, a
    /// kind this build doesn't know too (a later build's), so its words are kept and exported.
    var anchor: WritingAnchor? {
        get {
            !PageWritings.onABook(resource) ? nil
                : WritingAnchor(resource: resource, sourceHash: sourceHash, quote: quote, contextBefore: contextBefore, contextAfter: contextAfter)
        }
        set {
            resource = newValue?.resource ?? StudyBible.id
            sourceHash = newValue?.sourceHash ?? ""
            quote = newValue?.quote ?? ""
            contextBefore = newValue?.contextBefore ?? ""
            contextAfter = newValue?.contextAfter ?? ""
        }
    }
    /// Nothing written: no strokes in its legacy blob, no typed lines, and no pieces (lane N2: what
    /// N2 builds write goes in pieces, so a room written in since is never read as empty and closed).
    var isEmpty: Bool {
        // A blob whose file is missing (DrawingFiles) holds writing we can't read: kept, never empty,
        // and never read (reading it traps; Codex's review).
        if let context = modelContext, DrawingFiles.missingPageWriting(in: context).contains(uid) { return false }
        guard PageWritings.isEmpty(drawing) && (text ?? "").isEmpty else { return false }
        guard let context = modelContext else { return true }
        let place = uid
        var d = FetchDescriptor<WritingPiece>(predicate: #Predicate { $0.placeUID == place })
        d.fetchLimit = 1
        return ((try? context.fetchCount(d)) ?? 0) == 0
    }
    var reference: String { start == end ? "\(book) \(chapter):\(start)" : "\(book) \(chapter):\(start)–\(end)" }
}

/// The rules of writing on the page, as plain arithmetic and data, so they're tested without a
/// window (PageWritingTests).
enum PageWritings {
    /// How long the Pencil pauses before writing on the page is kept (`normal`, seconds). A debug run
    /// can lengthen it with WOL_WRITING_SAVE_DELAY, so a UI test can turn the page or switch notes
    /// before the save runs and check the writing still lands where it was written (0.80.2).
    static func saveDelay(_ normal: Double) -> Double {
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["WOL_WRITING_SAVE_DELAY"], let d = Double(s) { return d }
        #endif
        return normal
    }

    enum Place: String, CaseIterable, Sendable { case margin, room }
    /// The margin a section is in (lane side-margins). Stored as "" (right) or "left".
    enum Side: String, CaseIterable, Sendable {
        case right, left
        init(stored: String) { self = stored == "left" ? .left : .right }
        /// As kept in the record: "" for the right margin, so every older section reads as right.
        var stored: String { self == .left ? "left" : "" }
    }
    /// A left section's ink origin stands this far from the text's edge, in reference units (one a point
    /// of text at 18 pt), so its strokes keep x ≥ 0 at every type size down to 8 pt and keep their gap
    /// to the verses as the type changes, as the right margin's (origin at its text edge) do.
    static let leftInkReach: Double = 800

    /// The type size the stored strokes are drawn at: one unit is a point of text at 18 points.
    static let referenceEm: Double = 18
    /// Room opened without a size given (Claude's openRoom without `lines`): three ruled lines.
    static let roomLines = 3
    /// Make room opens a deliberate minimum; writing controls the shown height.
    static func autoRoomLines(verses: Int) -> Int { min(12, 6 + 2 * max(0, verses - 1)) }
    /// The most a section or room may grow to, in lines.
    static let mostLines = 60

    /// A line of the text, in ems (the reading look's spacing; ChapterLayout's line height).
    static func lineEms(_ look: ReadingStyle = .standard) -> Double { Double(look.spacing.lineHeight) }

    /// Nothing written in it.
    static func isEmpty(_ drawing: Data) -> Bool {
        guard !drawing.isEmpty, let d = try? DrawingFormat.decode(drawing) else { return true }
        return d.strokes.isEmpty && d.texts.isEmpty && d.shapes.isEmpty && d.tapes.isEmpty
    }

    // MARK: Which rooms are open

    /// Whether a record shows on the page: writing always does; an empty margin section does (it
    /// was made on purpose, with a heading or + Heading); empty room does when it was opened on
    /// purpose (`keep`), or by a highlight still on its verse in this visit to the chapter
    /// (`openedThisVisit`). So a well-marked chapter doesn't stay spread out (choice 2B).
    static func shows(place: Place, empty: Bool, keep: Bool, removed: Bool, verse: Int, highlighted: Set<Int>,
                      openedThisVisit: Bool) -> Bool {
        guard !removed else { return false }
        if !empty || place == .margin || keep { return true }
        return openedThisVisit && highlighted.contains(verse)
    }

    /// The verses some highlight covers.
    static func highlighted(_ ranges: [(start: Int, end: Int)]) -> Set<Int> {
        var verses = Set<Int>()
        for r in ranges where r.start <= r.end { verses.formUnion(r.start...r.end) }
        return verses
    }

    // MARK: Rows grow (paragraph spacing from saved heights)

    /// One record as the layout needs it.
    struct Block: Equatable, Sendable {
        var uid: String
        var place: Place
        var start: Int
        var end: Int
        var title: String = ""
        var folded = false
        /// Ems.
        var height: Double
        var order: Double = 0
        var drawing: Data = Data()
        var noteUID: String? = nil
        /// The section's typed lines ("" for none).
        var text: String = ""
        var keep = false
        var leafUID: String? = nil
        var pageUID: String? = nil
        var leafWidth: Double = 1000
        /// Drawing-unit extent prepared with the leaf block, never decoded during layout.
        var leafLowest: Double? = nil
        var leafFirst = false
        var leafOlderDevice = false
        var leafLast = false
        var leafContinuationOf: String? = nil
        var leafContinues = false
        /// Where this leaf page's continuations are laid out, in its drawing units
        /// (`LeafContinuation.join`): the old 6000-unit limit, or the page's own height once it has
        /// been grown past that. Not `height`, which is in the layout's terms and includes the
        /// leaf's least height.
        var leafJoin: Double = LeafContinuation.limit
        /// On a book's page, its paragraph wasn't found since the book's text changed: it stands after
        /// the page's last paragraph, labelled (lane Pen on books).
        var unplaced = false
        var sermonUID: String? = nil
        var sermonPageUID: String? = nil
        /// The stretch's moment in the sermon's recording, when it has one (the ▶︎ beside the mark).
        var listenSeconds: Double? = nil
        /// A margin section's margin (lane side-margins).
        var side: Side = .right
    }

    /// A margin section's height as it shows: folded, one line; else its typed lines, its saved
    /// height for the ink (a line at least; none when it holds typed lines and no ink room), and a
    /// line for its heading (PageWritingPlacement.height, in points).
    static func shownHeight(_ block: Block, lineEms: Double, textWidthEms: Double = 32) -> Double {
        if block.sermonUID != nil { return lineEms }
        if block.folded && (block.place == .margin || block.leafUID != nil) { return lineEms * (block.leafFirst && block.leafOlderDevice ? 2 : 1) }
        if block.leafUID != nil {
            let scale = textWidthEms / max(1000, block.leafWidth)
            if block.leafContinues {
                // The join remains at the page's `leafJoin` in roomOffsets (6000 for a page that never
                // grew). Painting has its own extent: older text boxes and a line/pen outline
                // straddling the join must stay visible.
                return max(block.leafJoin, block.leafLowest ?? 0) * scale + (block.leafFirst ? lineEms * (block.leafOlderDevice ? 2 : 1) : 0)
            }
            return WritingLeaves.pageHeight(height: block.height, lowest: block.leafLowest, scale: scale, lineHeight: lineEms, last: block.leafLast) * scale
                + (block.leafFirst ? lineEms * (block.leafOlderDevice ? 2 : 1) : 0) + lineEms
        }
        if block.place == .room {
            let drawing = try? DrawingFormat.decode(block.drawing)
            let lowest = drawing.flatMap(WritingLeaves.bounds).map { Double($0.maxY) / referenceEm }
            return roomShownHeight(keep: block.keep, height: block.height, lowest: lowest, lineEms: lineEms)
        }
        return Double(typedLineCount(block)) * lineEms + inkEms(block, lineEms: lineEms)
            + (block.place == .margin && !block.title.isEmpty ? lineEms : 0)
    }

    /// The ink's part of a block, in ems: its saved height, a line at least; nothing for a section
    /// that holds typed lines and no ink room.
    static func inkEms(_ block: Block, lineEms: Double) -> Double {
        typedLineCount(block) > 0 && block.height <= 0 ? 0 : max(block.height, lineEms)
    }

    // MARK: Typed margin lines (the Mac)

    /// The most a section's typed text may hold, and the letters a typed line takes: the layer sets
    /// the type so this many fit the lane's width (PageWritingLayer), so the wrapping is data.
    static let typedMost = 600
    static let typedPerLine = 28

    /// A typed text wrapped at `perLine` letters, a word at a time (a longer word is cut), each
    /// paragraph on a new line: the lines exactly as they show.
    static func typedLines(_ text: String, perLine: Int = typedPerLine) -> [String] {
        var out: [String] = []
        for paragraph in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = ""
            for word in paragraph.split(separator: " ") {
                var w = String(word)
                while w.count > perLine {
                    if !line.isEmpty { out.append(line); line = "" }
                    out.append(String(w.prefix(perLine)))
                    w = String(w.dropFirst(perLine))
                }
                if w.isEmpty { continue }
                if line.isEmpty {
                    line = w
                } else if line.count + 1 + w.count <= perLine {
                    line += " " + w
                } else {
                    out.append(line)
                    line = w
                }
            }
            out.append(line)
        }
        while out.last?.isEmpty == true { out.removeLast() }
        return out
    }

    static func typedLineCount(_ block: Block) -> Int {
        block.place == .margin && !block.text.isEmpty ? typedLines(block.text).count : 0
    }

    /// A typed text as kept: trimmed, at most `typedMost` letters.
    static func checkedText(_ text: String) throws -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count <= typedMost else { throw StudyActions.Problem.message("Typed margin lines are up to \(typedMost) characters") }
        return t
    }

    /// The first few words of some text (a folded heading's line).
    static func firstWords(_ text: String, most: Int = 6) -> String {
        let words = text.split(whereSeparator: { $0 == " " || $0 == "\n" })
        let first = words.prefix(most).joined(separator: " ")
        return words.count > most ? first + "…" : first
    }

    /// The room to open after each verse, in ems: the rooms under it (their whole height), and
    /// nothing else. Only Space to write (and a room's handle, More and Less) moves the text: a
    /// margin section sits beside the text and never pushes it down, however much is written in it
    /// (lane bible-space, 2026-11-30: "I DO NOT ever want self-opening space on the bible").
    static func spacing(_ blocks: [Block], lineEms: Double, textWidthEms: Double = 32, fontSize: Double? = nil) -> [Int: Double] {
        var out: [Int: Double] = [:], rooms: [Int: Double] = [:]
        let leafLine = fontSize.map { (lineEms * $0).rounded() / $0 } ?? lineEms
        let offsets = roomOffsets(blocks, lineEms: lineEms, textWidthEms: textWidthEms, leafLineEms: leafLine)
        for b in blocks where b.place == .room {
            // Rooms under one verse stack, one under the other (a book's writing whose paragraph is
            // gone stands after the page's last; Codex's review of lane Pen on books' step 2).
            rooms[b.end] = max(rooms[b.end, default: 0], offsets[b.uid, default: 0] + shownHeight(b, lineEms: b.leafUID == nil ? lineEms : leafLine, textWidthEms: textWidthEms))
            let extra = rooms[b.end] ?? 0
            guard extra > 0.01 else { continue }
            out[b.end] = max(out[b.end] ?? 0, (extra * 100).rounded() / 100)
        }
        return out
    }

    /// Room origins in ems. Continuations meet their parent's join exactly (`Block.leafJoin`: the old
    /// 6000-unit limit, or a grown parent's own height), with no display padding between them. Independent continuations of one page share that real origin;
    /// their extent reserves space once, so neither an intervening page nor another lift shifts ink.
    static func roomOffsets(_ blocks: [Block], lineEms: Double, textWidthEms: Double, leafLineEms: Double? = nil) -> [String: Double] {
        var offsets: [String: Double] = [:], bottoms: [Int: Double] = [:], pages: [String: Block] = [:]
        let leafLine = leafLineEms ?? lineEms
        for b in blocks where b.place == .room {
            var y = bottoms[b.end, default: 0]
            if let parent = b.leafContinuationOf, let p = pages[parent], p.leafUID == b.leafUID, !b.folded,
               let top = offsets[p.uid] {
                y = top + (p.leafFirst ? leafLine * (p.leafOlderDevice ? 2 : 1) : 0) + p.leafJoin * textWidthEms / p.leafWidth
            }
            offsets[b.uid] = y
            bottoms[b.end] = max(bottoms[b.end, default: 0], y + shownHeight(b, lineEms: b.leafUID == nil ? lineEms : leafLine, textWidthEms: textWidthEms))
            if let page = b.pageUID { pages[page] = b }
        }
        return offsets
    }

    /// How far the margin's lowest section runs below the page's end (its last line, or a room under
    /// it), in ems, to a tenth: the blank space after the last verse that keeps it in reach. Nothing
    /// when it ends above the end.
    static func endOverflow(lowest: CGFloat, textEnd: CGFloat, em: CGFloat) -> Double {
        guard em > 0, lowest > textEnd + 0.5 else { return 0 }
        return (Double((lowest - textEnd) / em) * 10).rounded(.up) / 10
    }

    /// The spacing with the margin's end overflow after the page's last verse (`last`), on top of any
    /// room there.
    static func withEndOverflow(_ spacing: [Int: Double], overflow: Double, last: Int?) -> [Int: Double] {
        guard overflow > 0, let last else { return spacing }
        var out = spacing
        out[last, default: 0] += overflow
        return out
    }

    /// A room as it shows: exactly the space he chose (Space to write, its handle, More and Less).
    /// Writing never opens or grows it (lane bible-space retired decision 167's space that followed
    /// the Pencil): the only exception keeps ink in sight, so a stroke he made below the foot shows
    /// down to its lowest point. A room nobody sized (made by writing before this lane, or by an
    /// older build) shows its ink and a line under it, as it always did.
    static func roomShownHeight(keep: Bool, height: Double, lowest: Double?, lineEms: Double) -> Double {
        keep ? max(height, lowest ?? 0) : (lowest.map { $0 + lineEms } ?? 0)
    }

    // MARK: Room in whole lines (Make room, the grab handle, More room / Less room)

    static func roomControlLines(_ block: Block, lineEms: Double) -> Int {
        let lines = shownHeight(block, lineEms: lineEms) / max(0.1, lineEms)
        // Multiplying a whole line count by 1.52 and dividing back can yield
        // 6.000000000000001. Ignore that one-ULP roundoff; real excess still rounds up.
        return max(1, Int(ceil(lines.nextDown)))
    }

    /// A height in ems as whole ruled lines (1 at least).
    static func lines(height: Double, lineEms: Double) -> Int {
        max(1, Int((height / max(lineEms, 0.1)).rounded()))
    }

    /// The ruled lines writing reaches down to, its lowest ink `lowest` ems from the top (0: none).
    static func inkLines(lowest: Double, lineEms: Double) -> Int {
        guard lowest > 0 else { return 0 }
        return Int((lowest / max(lineEms, 0.1) - 0.0001).rounded(.up))
    }

    /// The ruled lines a kept drawing's writing reaches down to (0 for none).
    static func inkLines(_ drawing: Data, lineEms: Double) -> Int {
        inkLines(lowest: Double(bounds(strokes(drawing)).map(\.maxY).max() ?? 0), lineEms: lineEms)
    }

    /// The fewest lines room may have: 1, or as many as its writing reaches (it never cuts ink off).
    static func leastLines(_ drawing: Data, lineEms: Double) -> Int { max(1, inkLines(drawing, lineEms: lineEms)) }

    /// Room `lines` lines high as asked, never below what its writing needs, at most `mostLines`.
    static func roomLines(_ lines: Int, least: Int) -> Int { min(mostLines, max(lines, least, 1)) }

    /// The height (ems) to keep for room `lines` high holding `drawing`.
    static func roomHeight(lines: Int, drawing: Data, lineEms: Double) -> Double {
        Double(roomLines(lines, least: leastLines(drawing, lineEms: lineEms))) * lineEms
    }

    /// The grab handle: the lines room has after dragging its bottom edge `dy` points, snapped to whole
    /// lines, between `least` and `mostLines`.
    static func draggedLines(from lines: Int, dy: Double, lineHeight: Double, least: Int) -> Int {
        roomLines(lines + Int((dy / max(lineHeight, 1)).rounded()), least: least)
    }

    /// "1 line", "6 lines".
    static func linesLabel(_ n: Int) -> String { n == 1 ? "1 line" : "\(n) lines" }

    // MARK: Folded headings

    /// What a folded heading counts: lines written (the ruled lines with small writing on them) and
    /// drawings (a stroke taller than two lines). `bounds` are strokes' extents, in ems from the top.
    static func counts(_ bounds: [CGRect], lineEms: Double) -> (lines: Int, drawings: Int) {
        var rows = Set<Int>(), drawings = 0
        let lh = CGFloat(max(lineEms, 0.1))
        for b in bounds where !b.isNull {
            if b.height > lh * 2 {
                drawings += 1
                continue
            }
            rows.insert(Int((b.midY / lh).rounded(.down)))
        }
        return (rows.count, drawings)
    }

    /// "6 lines · 1 drawing" (or "Empty").
    static func countLine(lines: Int, drawings: Int) -> String {
        var parts: [String] = []
        if lines > 0 { parts.append(lines == 1 ? "1 line" : "\(lines) lines") }
        if drawings > 0 { parts.append(drawings == 1 ? "1 drawing" : "\(drawings) drawings") }
        return parts.isEmpty ? "Empty" : parts.joined(separator: " · ")
    }

    /// A folded heading's line: its title, its count, and its first words (typed, or read from the
    /// ink once PageWritingWords has read it).
    static func foldedLine(title: String, lines: Int, drawings: Int, firstWords: String? = nil) -> String {
        var parts = [title.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }
        parts.append(countLine(lines: lines, drawings: drawings))
        if let words = firstWords?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty { parts.append(words) }
        return parts.joined(separator: " · ")
    }

    /// Fold all (or open all): the sections to change, leaving the one being written in open.
    static func toFold(_ blocks: [Block], fold: Bool, writing: String?) -> [String] {
        blocks.filter { $0.place == .margin && $0.folded != fold && !(fold && $0.uid == writing) }.map(\.uid)
    }

    // MARK: Where sections go in the lane

    /// The section a verse's writing goes into: one already covering it, else none (a new one).
    static func section(for verse: Int, in blocks: [Block]) -> Block? {
        blocks.filter { $0.place == .margin && $0.start <= verse && verse <= $0.end }.min { ($0.order, $0.uid) < ($1.order, $1.uid) }
    }

    /// Sections in the order they go down the lane: by first verse, then order.
    static func ordered(_ blocks: [Block]) -> [Block] {
        blocks.filter { $0.place == .margin }.sorted { ($0.start, $0.order, $0.uid) < ($1.start, $1.order, $1.uid) }
    }

    // MARK: Strokes in reference units

    /// The canvas width (points) that maps to DrawingFormat's 1000 units at text size `em`.
    static func canvasWidth(em: CGFloat) -> CGFloat { CGFloat(DrawingFormat.width) * em / CGFloat(referenceEm) }

    /// A stroke in the page's points (the ink layer's own pens) as a record whose ink starts at
    /// `origin` keeps it: reference units at text size `em`, its size with it.
    static func reference(_ stroke: DrawingData.Stroke, origin: CGPoint, em: CGFloat) -> DrawingData.Stroke {
        let k = referenceEm / Double(em.isFinite && em > 0 ? em : 1)
        var s = stroke
        s.points = stroke.points.map { [($0[0] - Double(origin.x)) * k, (($0.count > 1 ? $0[1] : 0) - Double(origin.y)) * k, $0.count > 2 ? $0[2] : 0.5] }
        s.size = stroke.size * k
        return s
    }

    /// A drawing kept from strokes: its page made to hold them, checked as the server checks.
    /// A stroke as it's kept: points inside the format's page (no negatives, nothing past its most),
    /// pressure 0–1, size 1–60, as `encoded` has always kept them (lane N2 keeps strokes as pieces).
    /// A book's resource ("<kind>:<book>"), of any kind, known to this build or not.
    static func onABook(_ resource: String) -> Bool {
        guard let colon = resource.firstIndex(of: ":") else { return false }
        return colon != resource.startIndex && resource.index(after: colon) != resource.endIndex
    }

    /// A room's or a margin section's ink stays within the old limit (lane tall-pages): a build before
    /// it has no "blocked" state for a room, and re-encodes the whole record clamped to 6000 at any
    /// stroke, so ink kept below that would be flattened onto y 6000 by an older device and synced so.
    static func clamped(_ s: DrawingData.Stroke) -> DrawingData.Stroke {
        var s = s
        let (w, h) = (Double(DrawingFormat.maxWidth), Double(DrawingFormat.oldMaxHeight))
        s.points = s.points.map { p in
            [min(max(p.count > 0 && p[0].isFinite ? p[0] : 0, 0), w), min(max(p.count > 1 && p[1].isFinite ? p[1] : 0, 0), h),
             min(max(p.count > 2 && p[2].isFinite ? p[2] : 0.5, 0), 1)]
        }
        s.size = min(max(s.size.isFinite ? s.size : 2, 1), 60)
        return s
    }

    /// `cap`: how far down a stroke may stand. The old limit for a room or a margin section (see
    /// `clamped`); a leaf page's strokes are passed with the tallest page (`DrawingFormat.maxHeight`),
    /// so the reader's eraser matches a stroke written below 6000 on a page grown past it.
    static func encoded(_ strokes: [DrawingData.Stroke], cap: Int = DrawingFormat.oldMaxHeight) throws -> Data {
        guard !strokes.isEmpty else { return Data() }
        let maxX = strokes.flatMap(\.points).map { $0[0] }.max() ?? 0
        let maxY = strokes.flatMap(\.points).map { $0[1] }.max() ?? 0
        let width = min(DrawingFormat.maxWidth, max(Int(DrawingFormat.width), Int(maxX.rounded(.up)) + 10))
        let height = min(cap, max(100, Int(maxY.rounded(.up)) + 10))
        let clamped = strokes.map { s -> DrawingData.Stroke in
            var s = s
            s.points = s.points.map { [min(max($0[0], 0), Double(width)), min(max($0[1], 0), Double(height)), min(max($0[2], 0), 1)] }
            s.size = min(max(s.size, 1), 60)
            return s
        }
        let data = try DrawingFormat.checked(DrawingData(width: width, height: height, paper: "plain", strokes: clamped))
        return try DrawingFormat.encode(data)
    }

    /// The strokes of a kept drawing (none for empty).
    static func strokes(_ drawing: Data) -> [DrawingData.Stroke] {
        guard !drawing.isEmpty, let d = try? DrawingFormat.decode(drawing) else { return [] }
        return d.strokes
    }

    /// A stroke's fingerprint, from everything that makes it the stroke it is (DrawingData.Stroke's
    /// equality): two strokes equal as kept have the same one. For passing over earlier versions
    /// whose strokes are all held (StudyActions.earlierToBringBack); never stored.
    static func fingerprint(_ s: DrawingData.Stroke) -> Int {
        var h = Hasher()
        h.combine(s.tool)
        h.combine(s.color)
        h.combine(s.size)
        h.combine(s.dash)
        h.combine(s.points.count)
        for p in s.points {
            h.combine(p.count)
            for v in p { h.combine(v) }
        }
        return h.finalize()
    }

    /// `strokes` without one of each of `taken` (strokes compared exactly, as kept).
    static func subtracting(_ strokes: [DrawingData.Stroke], _ taken: [DrawingData.Stroke]) -> [DrawingData.Stroke] {
        var left = taken
        return strokes.filter { s in
            guard let i = left.firstIndex(of: s) else { return true }
            left.remove(at: i)
            return false
        }
    }

    /// What a save keeps, merged three ways. The canvas loaded the record as `base`; the record is
    /// `stored` now; the canvas holds `strokes`, each one it loaded and still holds exactly as kept
    /// (PageWritingCopy). Strokes taken off the record since `base` (erased on another canvas or
    /// device) are taken off the canvas's too, and strokes added to the record since are kept beside
    /// them. A section is one record that the margin, the facing page's room and another device each
    /// write: until 2026-10-17 the last save won and the other's writing went (then, briefly, an erase
    /// there came back). Nothing is lost by it: a save that drops a stroke the record holds
    /// keeps what it held first (`dropped`, StudyActions.keepEarlier). With no base, or the base the
    /// record still is, the canvas's strokes are kept as they are.
    static func merged(_ strokes: [DrawingData.Stroke], stored: Data, base: Data?)
        -> (strokes: [DrawingData.Stroke], added: Int, removed: Int) {
        guard let base, base != stored else { return (strokes, 0, 0) }
        let before = Self.strokes(base), now = Self.strokes(stored)
        let kept = subtracting(strokes, subtracting(before, now))
        let since = subtracting(subtracting(now, before), strokes)
        return (kept + since, since.count, strokes.count - kept.count)
    }

    /// The strokes the record holds that a save of `kept` would take off: what an earlier version
    /// keeps, so it can be brought back (none, when only strokes are added).
    static func dropped(stored: Data, kept: [DrawingData.Stroke]) -> [DrawingData.Stroke] {
        subtracting(strokes(stored), kept)
    }

    /// Strokes in the form a record keeps them (rounded and clamped as `encoded` does, each stroke on
    /// its own), so a canvas's new strokes compare equal to themselves once saved.
    static func asKept(_ strokes: [DrawingData.Stroke], cap: Int = DrawingFormat.oldMaxHeight) -> [DrawingData.Stroke] {
        guard !strokes.isEmpty, let data = try? encoded(strokes, cap: cap), let d = try? DrawingFormat.decode(data) else { return strokes }
        return d.strokes
    }

    /// Strokes' extents in ems from the top left (units / referenceEm), for counts and growth.
    static func bounds(_ strokes: [DrawingData.Stroke]) -> [CGRect] {
        strokes.compactMap { s in
            let xs = s.points.map { $0[0] }, ys = s.points.map { $0[1] }
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
            let r = referenceEm
            return CGRect(x: x0 / r, y: y0 / r, width: (x1 - x0) / r, height: (y1 - y0) / r)
        }
    }

    // MARK: The archive (`page_writing`, StudyExport)

    /// `earlier`: every piece's earlier versions as rows (the archive adds them on its worker, StudyExport.Snapshot), in `earlier` when
    /// there are any, so an archive with none reads in apps from before they were kept.
    @MainActor
    /// `drawing`: what each section or room shows (lane N2: its pieces, the blob until it moves).
    static func exportRows(_ rows: [PageWriting], earlier: [[String: Any]] = [], drawing: @MainActor (PageWriting) -> Data = { row in
        row.modelContext.map { StudyActions(context: $0).drawnDrawing(row) } ?? row.drawing
    }) -> [String: Any] {
        let iso = StudyExport.iso
        var section: [String: Any] = [
            "version": 1,
            "writing": rows.sorted { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) }.map { w -> [String: Any] in
                var row: [String: Any] = [
                    "id": w.uid, "note_id": w.noteUID ?? NSNull(), "resource": w.resource, "book": w.book, "chapter": w.chapter,
                    "start": w.start, "end": w.end, "place": w.place, "title": w.title, "order": w.order, "folded": w.folded,
                    "height": w.height, "keep": w.keep, "text": w.text ?? NSNull(),
                    "drawing": { let d = drawing(w); return PageWritings.isEmpty(d) && w.drawing.isEmpty ? NSNull() : String(decoding: d, as: UTF8.self) as Any }(),
                    "created_at": iso(w.createdAt), "updated_at": iso(w.updatedAt), "removed_at": iso(w.removedAt),
                ]
                // The left margin's sections only (lane side-margins): archives of right-side writing are unchanged.
                if w.margin == .left { row["side"] = "left" }
                // On a book's page, where its paragraph is (lane Pen on books); the Bible's rows stay as they were.
                if let at = w.anchor {
                    row.merge(["source_hash": at.sourceHash, "quote": at.quote, "context_before": at.contextBefore,
                               "context_after": at.contextAfter]) { $1 }
                }
                return row
            },
        ]
        if !earlier.isEmpty { section["earlier"] = earlier }
        return section
    }

    /// An archive's `page_writing`, by ID: rows already here are kept as they are; a row whose
    /// drawing doesn't check is left out and counted. Its `earlier` versions (archives since
    /// 2026-10-17; older ones have none) come back the same way, by their history event's ID.
    @MainActor
    /// `withPieces`: records whose writing the archive keeps as pieces (lane N2): their `drawing` is
    /// only the view, set to the place's own afterwards (WritingArchive), so it isn't checked here.
    static func importRows(_ section: [String: Any], context: ModelContext, withPieces: Set<String> = []) throws
        -> (added: Int, problems: Int, earlier: Int, earlierProblems: Int) {
        var seen = Set(try context.fetch(FetchDescriptor<PageWriting>()).map(\.uid))
        var added = 0, problems = 0
        for r in section["writing"] as? [[String: Any]] ?? [] {
            guard let uid = r["id"] as? String, !uid.isEmpty, !seen.contains(uid) else { continue }
            guard let book = r["book"] as? String, let chapter = r["chapter"] as? Int, let start = r["start"] as? Int,
                  let end = r["end"] as? Int, start >= 1, end >= start,
                  let place = Place(rawValue: r["place"] as? String ?? "") else {
                problems += 1
                continue
            }
            var drawing = Data()
            if let text = r["drawing"] as? String, !text.isEmpty, withPieces.contains(uid) {
                drawing = Data(text.utf8)  // its paper and size; its writing is taken off (WritingArchive)
            } else if let text = r["drawing"] as? String, !text.isEmpty {
                guard let d = try? DrawingFormat.decode(Data(text.utf8)), let clean = try? DrawingFormat.checked(d),
                      let data = try? DrawingFormat.encode(clean) else {
                    problems += 1
                    continue
                }
                drawing = data
            }
            let height = (r["height"] as? NSNumber)?.doubleValue ?? 0
            let w = PageWriting(uid: uid, book: book, chapter: chapter, start: start, end: end, place: place,
                                height: height.isFinite ? min(max(height, 0), 200) : 0, noteUID: r["note_id"] as? String)
            w.resource = r["resource"] as? String ?? StudyBible.id
            if PageWritings.onABook(w.resource) {
                w.sourceHash = r["source_hash"] as? String ?? ""
                w.quote = r["quote"] as? String ?? ""
                w.contextBefore = r["context_before"] as? String ?? ""
                w.contextAfter = r["context_after"] as? String ?? ""
            }
            w.title = String((r["title"] as? String ?? "").prefix(120))
            w.order = (r["order"] as? NSNumber)?.doubleValue ?? 0
            w.folded = r["folded"] as? Bool ?? false
            w.keep = r["keep"] as? Bool ?? false
            if place == .margin, r["side"] as? String == "left" { w.side = Side.left.stored }
            w.drawing = drawing
            if let text = r["text"] as? String, !text.isEmpty, place == .margin { w.text = String(text.prefix(PageWritings.typedMost)) }
            w.createdAt = WebImport.date(r["created_at"]) ?? .now
            w.updatedAt = WebImport.date(r["updated_at"]) ?? w.createdAt
            w.removedAt = WebImport.date(r["removed_at"])
            context.insert(w)
            seen.insert(uid)
            added += 1
        }
        let (earlier, earlierProblems) = try importEarlier(section["earlier"] as? [[String: Any]] ?? [], context: context)
        return (added, problems, earlier, earlierProblems)
    }

    /// Earlier versions from an archive: a Drawing (unless one with its ID is here) and the history
    /// event naming it, by the event's ID; one whose drawing doesn't check is left out and counted.
    @MainActor
    private static func importEarlier(_ rows: [[String: Any]], context: ModelContext) throws -> (added: Int, problems: Int) {
        let kind = StudyActions.earlierWritingEvent
        var seen = Set(try context.fetch(FetchDescriptor<HistoryEvent>(predicate: #Predicate { $0.kind == kind })).map(\.uid))
        var added = 0, problems = 0
        for r in rows {
            guard let uid = r["id"] as? String, !uid.isEmpty, !seen.contains(uid) else { continue }
            guard let writing = r["writing_id"] as? String, !writing.isEmpty, let drawingUID = r["drawing_id"] as? String,
                  !drawingUID.isEmpty, let text = r["drawing"] as? String, let at = WebImport.date(r["kept_at"]),
                  let d = try? DrawingFormat.decode(Data(text.utf8)), let clean = try? DrawingFormat.checked(d),
                  let data = try? DrawingFormat.encode(clean) else {
                problems += 1
                continue
            }
            // An empty drawing is no earlier version (keepEarlier keeps none either).
            guard !PageWritings.isEmpty(data) else { continue }
            if try context.fetchCount(FetchDescriptor<Drawing>(predicate: #Predicate { $0.uid == drawingUID })) == 0 {
                context.insert(Drawing(uid: drawingUID, data: data, createdAt: at))
            }
            let event = HistoryEvent(kind: kind, itemUID: writing, detail: drawingUID, device: r["device"] as? String ?? "")
            event.uid = uid
            event.at = at
            context.insert(event)
            seen.insert(uid)
            added += 1
        }
        return (added, problems)
    }
}

/// Each earlier version's stroke fingerprints, by its Drawing's ID, worked out once in a run: a
/// Drawing never changes (StudyActions.earlierToBringBack).
@MainActor
enum EarlierStrokes {
    static var prints: [String: [Int]] = [:]
}

// MARK: Changing it

extension StudyActions {
    func pageWriting(_ uid: String) -> PageWriting? { fetch(PageWriting.self, #Predicate { $0.uid == uid }).first }

    /// A chapter's writing (the Bible's), removed writing too with `removed`.
    func pageWritings(book: String, chapter: Int, removed: Bool = false) -> [PageWriting] {
        pageWritings(resource: StudyBible.id, book: book, chapter: chapter, removed: removed)
    }

    /// A page's writing: the Bible's chapter (NASB95) or a book's page (lane Pen on books; a
    /// commentary's John 3 is book John, chapter 3 too, kept apart by `resource`).
    func pageWritings(resource: String, book: String, chapter: Int, removed: Bool = false) -> [PageWriting] {
        fetch(PageWriting.self, #Predicate { $0.book == book && $0.chapter == chapter && $0.resource == resource })
            .filter { ($0.removedAt != nil) == removed }
            .sorted { ($0.start, $0.order, $0.createdAt, $0.uid) < ($1.start, $1.order, $1.createdAt, $1.uid) }
    }

    /// Room under a verse range's last verse: the room already there, or new room `lines` lines high.
    /// `keep`: opened on purpose, it stays while empty. `at`: on a book's page, its book and the
    /// paragraph's anchors (nil: the Bible's).
    @discardableResult
    func openRoom(book: String, chapter: Int, start: Int, end: Int, lines: Int = PageWritings.roomLines, lineEms: Double,
                  keep: Bool = false, noteUID: String? = nil, at: WritingAnchor? = nil) throws -> PageWriting {
        try requireHistoryNow()

        guard start >= 1, end >= start else { throw Problem.message("Room goes under a verse") }
        let resource = at?.resource ?? StudyBible.id
        // On a book's page a room is the same one only on the same text and paragraph (its anchor): a
        // paragraph's number alone may be another paragraph's since the book's text changed (Codex's
        // branch review); the caller finds a room moved with its paragraph (AppModel.makeRoomOnBook).
        let all = fetch(PageWriting.self, #Predicate { $0.book == book && $0.chapter == chapter && $0.resource == resource })
            .filter { $0.kind == .room && $0.end == end && (at == nil || $0.anchor == at) }
        if let live = all.first(where: { $0.removedAt == nil }) {
            if keep && !live.keep {
                keepHistoryField(live.uid, historyField(live), baseline: true)
                live.keep = true
                live.updatedAt = .now
                keepHistoryField(live.uid, historyField(live))
                try context.save()
            }
            return live
        }
        let room = PageWriting(book: book, chapter: chapter, start: start, end: end, place: .room,
                               height: Double(max(1, min(lines, PageWritings.mostLines))) * lineEms, noteUID: noteUID)
        room.anchor = at
        room.keep = keep
        context.insert(room)
        keepHistoryField(room.uid, historyField(room), at: room.createdAt)
        log("room-opened", room.uid, room.reference)
        try context.save()
        return room
    }

    /// Make room (the selection bar, the words' menu, Claude's openRoom with `lines`): room under a
    /// verse range's last verse, `lines` ruled lines high and kept open while empty until he removes
    /// it. Room already under that verse is set to that size (never below what its writing needs).
    @discardableResult
    func makeRoom(book: String, chapter: Int, start: Int, end: Int, lines: Int, lineEms: Double,
                  noteUID: String? = nil, at: WritingAnchor? = nil) throws -> PageWriting {
        try requireHistoryNow()

        let room = try openRoom(book: book, chapter: chapter, start: start, end: end, lines: lines, lineEms: lineEms, keep: true,
                                noteUID: noteUID, at: at)
        try resizeRoom(room, lines: lines, lineEms: lineEms)
        return room
    }

    /// Sets room's height to `lines` ruled lines (1 to `mostLines`, never below what its writing
    /// reaches) and keeps it open; returns the lines it has now.
    @discardableResult
    func resizeRoom(_ room: PageWriting, lines: Int, lineEms: Double) throws -> Int {
        try requireHistoryNow()

        guard room.kind == .room else { throw Problem.message("Only room under a verse is sized in lines") }
        let height = PageWritings.roomHeight(lines: lines, drawing: drawnDrawing(room), lineEms: lineEms)
        if abs(room.height - height) > 0.0001 || !room.keep || room.removedAt != nil {
            keepHistoryField(room.uid, historyField(room), baseline: true)
            room.height = height
            room.keep = true
            room.removedAt = nil
            room.updatedAt = .now
            keepHistoryField(room.uid, historyField(room))
            log("room-sized", room.uid, "\(room.reference) · \(PageWritings.linesLabel(PageWritings.lines(height: height, lineEms: lineEms)))")
            try context.save()
        }
        return PageWritings.lines(height: room.height, lineEms: lineEms)
    }

    /// A margin section on verses (new), with a heading if given. `uid`: the one reserved for it when
    /// its first stroke was routed (StrokeOps); `saving` false leaves the save to the caller.
    @discardableResult
    func addSection(book: String, chapter: Int, start: Int, end: Int, title: String = "", text: String = "", height: Double,
                    noteUID: String? = nil, uid: String? = nil, saving: Bool = true, at: WritingAnchor? = nil,
                    side: PageWritings.Side = .right) throws -> PageWriting {
        try requireHistoryNow()

        guard start >= 1, end >= start else { throw Problem.message("A margin section is beside verses") }
        let here = pageWritings(resource: at?.resource ?? StudyBible.id, book: book, chapter: chapter)
            .filter { $0.kind == .margin && $0.start == start && $0.margin == side }
        let section = PageWriting(uid: uid ?? UUID().uuidString.lowercased(), book: book, chapter: chapter, start: start, end: end,
                                  place: .margin, height: height, noteUID: noteUID)
        section.anchor = at
        section.side = side.stored
        section.title = try Self.checkedTitle(title)
        let typed = try PageWritings.checkedText(text)
        section.text = typed.isEmpty ? nil : typed
        section.order = (here.map(\.order).max() ?? -1) + 1
        context.insert(section)
        keepHistoryField(section.uid, historyField(section), at: section.createdAt)
        log("margin-section-added", section.uid, section.reference)
        if saving { try context.save() }
        return section
    }

    static func checkedTitle(_ title: String) throws -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard t.count <= 120 else { throw Problem.message("A heading is up to 120 characters") }
        return t
    }

    /// Keeps what's written in a section or room (strokes in reference units), its height, and the
    /// verses it now covers. `base`: the record's drawing as the canvas loaded it (or last kept it);
    /// what the place gained or lost since is merged in (PageWritings.merged). A stroke the save takes
    /// off is a removal (lane N2), which bringBackEarlier takes back.
    func write(_ writing: PageWriting, strokes: [DrawingData.Stroke], height: Double, end: Int? = nil, base: Data? = nil) throws {
        try requireHistoryNow()

        // Merged with what the place shows (its pieces; lane N2), then kept as pieces: the blob is
        // never rewritten, and what a save takes off is a removal, restorable, not an earlier copy.
        keepHistoryField(writing.uid, historyField(writing), baseline: true)
        let stored = drawnDrawing(writing)
        let (kept, added, _) = PageWritings.merged(strokes, stored: stored, base: base)
        try setShownStrokes(writing, to: kept)
        // Merged writing came with the record's height, which already holds it.
        if writing.kind != .room { writing.height = min(max(added > 0 ? max(height, writing.height) : height, 0), 200) }
        if let end, end >= writing.start { writing.end = end }
        writing.updatedAt = .now
        writing.removedAt = nil
        keepHistoryField(writing.uid, historyField(writing))
        log("page-writing-written", writing.uid, added > 0 ? "\(writing.reference) · \(added) kept from elsewhere" : writing.reference)
        try context.save()
    }

    // MARK: Earlier versions

    /// The history event naming an earlier version of a piece's writing: its item is the piece, its
    /// detail the Drawing holding the drawing it had. Earlier versions are plain Drawing records (as
    /// a note's handwritten pages are), so they sync and need no new model; the archive carries them
    /// in `page_writing.earlier` (no note names them, so `drawings` doesn't).
    static let earlierWritingEvent = "page-writing-earlier"

    /// Keeps the piece's writing as it is now as an earlier version (nothing when it holds none).
    /// Every version stays (decision 111; lane ni-fixes, W1-01): until then the 21st past the newest
    /// 20 and each day's first was deleted for good, its Drawing with it, on whichever device erased.
    /// Since lane N2 (decision 162) the app keeps removals instead and calls this no more; versions an
    /// older build keeps still arrive, are exported and are replayed as removals when a record moves.
    /// Tests use it to make such a version.
    func keepEarlier(_ writing: PageWriting, now: Date = .now, bytes: Data? = nil) {
        let data = bytes ?? drawnDrawing(writing)
        guard !PageWritings.isEmpty(data) else { return }
        let earlier = Drawing(data: data, createdAt: now)
        context.insert(earlier)
        let event = HistoryEvent(kind: Self.earlierWritingEvent, itemUID: writing.uid, detail: earlier.uid, device: device)
        event.at = now
        context.insert(event)
    }

    private func earlierEvents(of uid: String) -> [HistoryEvent] {
        let kind = Self.earlierWritingEvent
        return fetch(HistoryEvent.self, #Predicate { $0.kind == kind && $0.itemUID == uid }).sorted { ($0.at, $0.uid) > ($1.at, $1.uid) }
    }

    /// A piece's earlier versions, newest first: their history event (its ID, when it was kept, on
    /// which device), their Drawing's ID and bytes (one whose file isn't here yet is left out).
    func earlierWriting(of uid: String) -> [(event: HistoryEvent, drawingUID: String, drawing: Data)] {
        earlierEvents(of: uid).compactMap(earlierVersion)
    }

    /// One earlier version's Drawing ID and bytes, nil while its file isn't here.
    private func earlierVersion(_ event: HistoryEvent) -> (event: HistoryEvent, drawingUID: String, drawing: Data)? {
        let id = event.detail
        guard let found = fetch(Drawing.self, #Predicate { $0.uid == id }).first, let bytes = drawingBytes(found),
              !PageWritings.isEmpty(bytes) else { return nil }
        return (event, id, bytes)
    }

    /// Every piece's earlier versions, oldest first, for the archive (`page_writing.earlier`): the
    /// history event's ID, the piece, the Drawing's ID and its raw bytes, when and on which device it
    /// was kept. One whose drawing's file isn't here is left out (it is a spare copy; the piece itself
    /// is in `writing`). One fetch of the events and one of their Drawings, nothing decoded: this runs
    /// on the model's actor for every archive and backup, and every version is kept (lane ni-fixes'
    /// review: a fetch and a decode a version took 1.8 s at 1,500). keepEarlier and importEarlier
    /// never keep an empty drawing.
    func earlierWritingBytes() -> [StudyExport.Snapshot.EarlierBytes] {
        let kind = Self.earlierWritingEvent
        let events = fetch(HistoryEvent.self, #Predicate { $0.kind == kind }).sorted { ($0.at, $0.uid) < ($1.at, $1.uid) }
        guard !events.isEmpty else { return [] }
        let ids = Array(Set(events.map(\.detail)))
        let drawings = Dictionary(fetch(Drawing.self, #Predicate { ids.contains($0.uid) }).map { ($0.uid, $0) },
                                  uniquingKeysWith: { a, _ in a })
        return events.compactMap { e in
            guard let d = drawings[e.detail], let bytes = drawingBytes(d), !bytes.isEmpty else { return nil }
            return .init(id: e.uid, writingID: e.itemUID, drawingID: d.uid, bytes: bytes, keptAt: e.at, device: e.device)
        }
    }

    /// The pieces among `uids` with something to bring back: a removal standing over their pieces
    /// (lane N2) or an earlier version an older build kept (their menus offer Bring Back Earlier
    /// Writing). One fetch of history rows and one of changes: it runs as the chapter's writing is
    /// shown, after every change, so it decodes no drawing.
    func withEarlierWriting(_ uids: Set<String>) -> Set<String> {
        guard !uids.isEmpty else { return [] }
        let kind = Self.earlierWritingEvent, among = Array(uids)
        let versions = Set(fetch(HistoryEvent.self, #Predicate { $0.kind == kind && among.contains($0.itemUID) }).map(\.itemUID))
        let changes = fetch(WritingChange.self, #Predicate { among.contains($0.placeUID) })
        let undone = Set(changes.filter(\.isRestore).compactMap(\.undoesUID))
        return versions.union(changes.filter { $0.isRemoval && !undone.contains($0.uid) }.map(\.placeUID))
    }

    /// What Bring Back Earlier Writing takes back: the strokes of the newest earlier version that
    /// the piece doesn't hold now (what an eraser or a save over it took), added to what it holds.
    /// Nothing it holds goes; done again, it reaches the next older version with strokes missing now,
    /// so an erase further back comes back too. Nil when no earlier version has any.
    /// Fast with every version kept (lane ni-fixes' review: with nothing missing it decoded each of
    /// 500 versions on the main thread, 0.2–1.9 s): one fetch of the versions' Drawings; each
    /// version's strokes known by their fingerprints, worked out once for a Drawing (which never
    /// changes) and kept for the run, side by side on the cores, a chunk at a time, newest first; a
    /// version whose strokes are all held now is passed over without decoding it, and only one with
    /// something missing is compared stroke by stroke.
    func earlierToBringBack(_ writing: PageWriting) -> [DrawingData.Stroke]? {
        let now = PageWritings.strokes(drawnDrawing(writing))
        var held: [Int: Int] = [:]
        for s in now { held[PageWritings.fingerprint(s), default: 0] += 1 }
        let events = earlierEvents(of: writing.uid)
        guard !events.isEmpty else { return nil }
        let ids = Array(Set(events.map(\.detail)))
        let drawings = Dictionary(fetch(Drawing.self, #Predicate { ids.contains($0.uid) }).map { ($0.uid, $0) },
                                  uniquingKeysWith: { a, _ in a })
        func allHeld(_ prints: [Int]) -> Bool {
            var need: [Int: Int] = [:]
            for p in prints { need[p, default: 0] += 1 }
            return need.allSatisfy { held[$0.key, default: 0] >= $0.value }
        }
        var next = 0
        while next < events.count {
            let chunk = events[next..<min(next + 32, events.count)]
            next += chunk.count
            // The bytes read here (SwiftData stays on its actor), their fingerprints worked out side by side.
            let unread: [(uid: String, bytes: Data)] = chunk.compactMap { e in
                guard EarlierStrokes.prints[e.detail] == nil, let d = drawings[e.detail], let bytes = drawingBytes(d) else { return nil }
                return (d.uid, bytes)
            }
            if !unread.isEmpty {
                var found = [[Int]](repeating: [], count: unread.count)
                found.withUnsafeMutableBufferPointer { out in
                    DispatchQueue.concurrentPerform(iterations: unread.count) { i in
                        out[i] = PageWritings.strokes(unread[i].bytes).map(PageWritings.fingerprint)
                    }
                }
                for (i, item) in unread.enumerated() { EarlierStrokes.prints[item.uid] = found[i] }
            }
            for e in chunk {
                guard let prints = EarlierStrokes.prints[e.detail], !prints.isEmpty, !allHeld(prints),
                      let d = drawings[e.detail], let bytes = drawingBytes(d) else { continue }
                let missing = PageWritings.subtracting(PageWritings.strokes(bytes), now)
                if !missing.isEmpty { return now + missing }
            }
        }
        return nil
    }

    /// Bring Back Earlier Writing (the section's and room's menus, Claude's op): the newest erasing's
    /// removals taken back (bringBackNewestRemovals; an older build's earlier versions become removals
    /// when the record moves). To undo it, erase what came back. Visible ink determines its extent;
    /// the deliberate minimum belongs only to Make room and its handle. False when nothing is erased.
    @discardableResult
    func bringBackEarlier(_ writing: PageWriting, lineEms: Double) throws -> Bool {
        try requireHistoryNow()

        // The newest moment's removals taken back (lane N2: earlier writing is removals, not copies).
        guard try bringBackNewestRemovals(writing) > 0 else { return false }
        keepHistoryField(writing.uid, historyField(writing), baseline: true)
        if writing.kind == .margin {
            let strokes = PageWritings.strokes(drawnDrawing(writing))
            let lowest = PageWritings.bounds(strokes).map(\.maxY).max() ?? 0
            writing.height = min(max(writing.height, Double(lowest) + lineEms), 200)
        }
        writing.updatedAt = .now
        writing.removedAt = nil
        keepHistoryField(writing.uid, historyField(writing))
        log("page-writing-brought-back", writing.uid, writing.reference)
        try context.save()
        return true
    }

    /// Keeps a margin section's typed lines ("" takes them off).
    func type(_ writing: PageWriting, _ text: String) throws {
        try requireHistoryNow()

        guard writing.kind == .margin else { throw Problem.message("Only margin sections take typed lines") }
        let t = try PageWritings.checkedText(text)
        keepHistoryField(writing.uid, historyField(writing), baseline: true)
        writing.text = t.isEmpty ? nil : t
        writing.updatedAt = .now
        writing.removedAt = nil
        keepHistoryField(writing.uid, historyField(writing))
        log("margin-typed", writing.uid, writing.reference)
        try context.save()
    }

    func fold(_ writings: [PageWriting], _ folded: Bool) throws {
        try requireHistoryNow()

        for w in writings where w.folded != folded {
            keepHistoryField(w.uid, historyField(w), baseline: true)
            w.folded = folded
            keepHistoryField(w.uid, historyField(w))
            w.updatedAt = .now
        }
        log(folded ? "margin-folded" : "margin-opened", writings.map(\.uid).joined(separator: ","))
        try context.save()
    }

    func retitle(_ writing: PageWriting, _ title: String) throws {
        try requireHistoryNow()

        let checked = try Self.checkedTitle(title)
        keepHistoryField(writing.uid, historyField(writing), baseline: true)
        writing.title = checked
        keepHistoryField(writing.uid, historyField(writing))
        writing.updatedAt = .now
        log("margin-retitled", writing.uid, writing.reference)
        try context.save()
    }

    /// Removes it (restorable), or brings it back.
    func remove(_ writing: PageWriting, restore: Bool = false) throws {
        try requireHistoryNow()

        keepHistoryField(writing.uid, historyField(writing), baseline: true)
        writing.removedAt = restore ? nil : .now
        keepHistoryField(writing.uid, historyField(writing))
        writing.updatedAt = .now
        log(restore ? "page-writing-restored" : "page-writing-removed", writing.uid, writing.reference)
        try context.save()
    }

    /// Closes the empty rooms highlights opened in a chapter that no longer show (the highlight
    /// went, or the visit ended), keeping `open`: tombstoned, as nothing was written in them.
    @discardableResult
    func closeEmptyRooms(book: String, chapter: Int, open: Set<String>, highlighted: Set<Int>) throws -> Int {
        try requireHistoryNow()

        var closed = 0
        for w in pageWritings(book: book, chapter: chapter) where w.kind == .room && !w.keep && w.isEmpty {
            if PageWritings.shows(place: .room, empty: true, keep: false, removed: false, verse: w.end, highlighted: highlighted,
                                  openedThisVisit: open.contains(w.uid)) { continue }
            keepHistoryField(w.uid, historyField(w), baseline: true)
            w.removedAt = .now
            w.updatedAt = .now
            keepHistoryField(w.uid, historyField(w))
            closed += 1
        }
        if closed > 0 {
            log("rooms-closed", "\(book) \(chapter)", "\(closed)")
            try context.save()
        }
        return closed
    }
}
