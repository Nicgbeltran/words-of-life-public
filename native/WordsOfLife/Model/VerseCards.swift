import CoreGraphics
import CoreText
import Foundation

/// Verse cards on a handwritten page (docs/written-on-the-page.md › Pages with a lot on them, lane 3
/// "maps"): a text box that quotes a verse, as Add to note writes one ("…words.\nRomans 8:28
/// (NASB95)") or Copy does (its verse numbers and notes, then the same reference line), can show
/// as a card: the reference as a small label, the verse's words under it, and a fold that leaves
/// only the label. The box's words stay as they were pasted (so the note still names the verse,
/// NoteMentions, and the web app draws it as a plain box); a card shows the Bible's words as the
/// library has them now, with his highlights on them, falling back to the pasted words when the
/// library isn't to hand (an export off the main thread, a picture before the app's model is up).
///
/// Being a card is two flags on the text (`card`, `folded`), stored only when true, so a page that
/// never had one is stored and drawn exactly as before. Turning verses into cards only sets flags:
/// no stroke, shape or tape moves, and no box moves either (its top left and width stay; an open
/// card is never taller than the box was, its reference line having become the label).
enum VerseCards {
    // MARK: Which boxes quote a verse

    /// A verse quote: the passage its last line names and the words above that line.
    struct Quote: Equatable {
        var passage: Daily.Passage
        var words: String
    }

    /// "Romans 8:28 (NASB95)", "1 Corinthians 13:4–7 (NASB95)", "Song of Solomon 2:4 (NASB95)":
    /// a book's full name (as Anchor.reference and Daily.Passage.label write it), chapter and verse
    /// or verses, and the translation, alone on the box's last line.
    private static let referenceLine = try! NSRegularExpression(
        pattern: #"^((?:[1-3] )?[A-Z][A-Za-z]+(?: (?:of )?[A-Z][A-Za-z]+)*) (\d{1,3}):(\d{1,3})(?:\s?[–-]\s?(\d{1,3}))? \("#
            + NSRegularExpression.escapedPattern(for: StudyBible.id) + #"\)$"#)

    /// The verse a box's words quote, or nil when they don't end with a reference line under words.
    static func quote(in text: String) -> Quote? {
        var lines = text.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        guard lines.count >= 2, let last = lines.popLast()?.trimmingCharacters(in: .whitespaces) else { return nil }
        let ns = last as NSString
        guard let m = referenceLine.firstMatch(in: last, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
        guard let book = group(1), let chapter = group(2).flatMap(Int.init), let start = group(3).flatMap(Int.init),
              chapter >= 1, start >= 1 else { return nil }
        let end = group(4).flatMap(Int.init) ?? start
        guard end >= start else { return nil }
        let words = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        return Quote(passage: Daily.Passage(book: book, chapter: chapter, start: start, end: end), words: words)
    }

    static func quote(_ t: DrawingData.Text) -> Quote? {
        let key = t.text as NSString
        if let kept = parsed.object(forKey: key) { return kept.quote }
        let found = quote(in: t.text)
        parsed.setObject(QuoteBox(found), forKey: key)
        return found
    }
    private static let parsed = NSCache<NSString, QuoteBox>()
    private final class QuoteBox { let quote: Quote?; init(_ q: Quote?) { quote = q } }

    /// A box shown as a card: flagged, and still a verse quote (words typed over it since aren't).
    static func isCard(_ t: DrawingData.Text) -> Bool { t.card && quote(t) != nil }

    /// A box Turn Pasted Verses into Cards takes: a verse quote, but not a passage's verse box,
    /// which already shows as Scripture (VerseBoxLook; the integrator's review, 2026-10-20: carding
    /// only a passage's last box mixed one card among the boxes). One rule: what's drawn as a verse
    /// box isn't offered, from before the look or not.
    static func cardable(_ t: DrawingData.Text) -> Bool { quote(t) != nil && !VerseBoxLook.isVerseBox(t) }

    /// The quote a card shows: its own verse for a verse of a passage put on the page (PagePassage),
    /// whose last box ends with the whole passage's reference, its number off its words; else the quote.
    static func shown(_ t: DrawingData.Text, _ q: Quote) -> Quote {
        guard t.verseNumber, let first = q.words.split(separator: " ", maxSplits: 1).first.map(String.init),
              DrawingTexts.isVerseNumber(first), let n = Int(first), (q.passage.start...q.passage.end).contains(n) else { return q }
        var passage = q.passage
        passage.start = n
        passage.end = n
        let words = q.words.dropFirst(first.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return Quote(passage: passage, words: words.isEmpty ? q.words : words)
    }

    /// The page's boxes with every verse quote made a card (`on`), or every card a plain box again
    /// (open, so it shows as it was pasted). Only the flags change.
    static func carding(_ texts: [DrawingData.Text], on: Bool) -> [DrawingData.Text] {
        texts.map { t in
            var out = t
            if on {
                if cardable(t) { out.card = true }
            } else {
                out.card = false
                out.folded = false
            }
            return out
        }
    }

    /// The page's boxes with the card at `index` folded or opened (`folded`, else the other way).
    static func folding(_ texts: [DrawingData.Text], at index: Int, folded: Bool? = nil) -> [DrawingData.Text] {
        guard texts.indices.contains(index), isCard(texts[index]) else { return texts }
        var out = texts
        out[index].folded = folded ?? !texts[index].folded
        return out
    }

    /// How many of the page's boxes quote a verse and could be cards, and how many of them are.
    static func counts(_ texts: [DrawingData.Text]) -> (quotes: Int, cards: Int) {
        let quotes = texts.filter { cardable($0) || isCard($0) }
        return (quotes.count, quotes.filter(\.card).count)
    }

    // MARK: The Bible's words now, and his marks on them

    /// A verse's words as the library has them, with his highlights on them as ranges of those
    /// words (UTF-16, as marks' offsets are).
    struct Live: Equatable, Sendable {
        struct Mark: Equatable, Sendable {
            var start: Int
            var end: Int
            var color: String
        }
        var words: String
        var marks: [Mark] = []
    }

    /// The app's model gives cards the library's words and his marks (`install`), on the main
    /// thread. What it gave is kept, by passage, until the study changes (`generation`).
    @MainActor static var provider: ((Daily.Passage) -> Live?)?
    @MainActor static var generation: (() -> Int)?
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [Daily.Passage: (generation: Int, live: Live?)] = [:]

    /// The card's words: the library's (asked for on the main thread, else as last asked), or the
    /// words pasted.
    static func live(_ quote: Quote) -> Live {
        if Thread.isMainThread, let fresh = MainActor.assumeIsolated({ () -> Fresh? in
            guard let provider else { return nil }
            let now = generation?() ?? 0
            if let kept = kept(quote.passage), kept.generation == now { return Fresh(generation: now, live: kept.live) }
            return Fresh(generation: now, live: provider(quote.passage))
        }) {
            lock.lock()
            known[quote.passage] = (fresh.generation, fresh.live)
            lock.unlock()
            return fresh.live ?? Live(words: quote.words)
        }
        return kept(quote.passage)?.live ?? Live(words: quote.words)
    }

    private struct Fresh: Sendable {
        var generation: Int
        var live: Live?
    }

    private static func kept(_ p: Daily.Passage) -> (generation: Int, live: Live?)? {
        lock.lock()
        defer { lock.unlock() }
        return known[p]
    }

    /// Forgets what the model gave (tests; a new model).
    static func forget() {
        lock.lock()
        known = [:]
        lock.unlock()
    }

    // MARK: Laying out a card

    /// The label's size against the words', and the row it's on (with the fold at its end).
    static func labelSize(_ t: DrawingData.Text) -> Double { max(8, DrawingFormat.round1(t.size * 0.62)) }
    static func labelRow(_ t: DrawingData.Text) -> Double { labelSize(t) * 1.6 }

    /// The words as a plain text under the label, set as the box's are but from the left.
    static func wordsText(_ t: DrawingData.Text, words: String) -> DrawingData.Text {
        var w = t
        w.text = words.replacingOccurrences(of: "\n", with: " ")
        w.card = false
        w.folded = false
        w.verseNumber = false
        w.align = "left"
        w.list = ""
        w.fill = nil
        w.border = nil
        w.borderWidth = 0
        w.shadow = false
        w.padding = 0
        w.angle = 0
        w.height = nil
        w.y = t.y + labelRow(t)
        return w
    }

    /// A card's height on the page: the label's row, and the words' lines unless it's folded.
    static func height(_ t: DrawingData.Text, live: Live) -> Double {
        let row = labelRow(t)
        guard !t.folded else { return row }
        let words = wordsText(t, words: live.words)
        return max(row + Double(DrawingTexts.lines(words).count) * DrawingTexts.lineHeight(words), t.height ?? 0)
    }

    /// The card's words box (unturned), or nil for a box that isn't a card.
    static func frame(_ t: DrawingData.Text) -> CGRect? {
        guard t.card, let quote = quote(t) else { return nil }
        return CGRect(x: t.x, y: t.y, width: t.width, height: height(t, live: live(shown(t, quote))))
    }

    /// The fold's place at the label row's end, and the label's (the rest of the row), unturned.
    static func foldRect(_ t: DrawingData.Text) -> CGRect {
        let row = labelRow(t), w = max(row * 1.8, 44)
        return CGRect(x: t.x + t.width - w + t.padding, y: t.y - t.padding, width: w, height: row + t.padding)
    }

    static func labelRect(_ t: DrawingData.Text) -> CGRect {
        let fold = foldRect(t)
        return CGRect(x: t.x - t.padding, y: t.y - t.padding, width: max(0, fold.minX - (t.x - t.padding)), height: fold.height)
    }

    /// What a tap on a card does where it lands: fold it, open its passage, or nothing (the box's
    /// own handling: choose it, drag it).
    enum Tap: Equatable {
        case fold
        case open(Daily.Passage)
    }

    static func tap(_ t: DrawingData.Text, at p: CGPoint) -> Tap? {
        guard t.card, let quote = quote(t) else { return nil }
        let local = p.applying(DrawingTexts.turning(t, inverse: true))
        if foldRect(t).contains(local) { return .fold }
        if labelRect(t).contains(local) { return .open(shown(t, quote).passage) }
        return nil
    }

    /// The card under a page point among the page's boxes, front ones first (as hit-testing goes),
    /// with what a tap there does.
    static func tap(_ texts: [DrawingData.Text], at p: CGPoint) -> (index: Int, tap: Tap)? {
        let order = Array(texts.indices.filter { texts[$0].front }.reversed()) + Array(texts.indices.filter { !texts[$0].front }.reversed())
        for i in order where DrawingTexts.contains(texts[i], p, slop: 4) {
            guard let tap = tap(texts[i], at: p) else { return nil }
            return (i, tap)
        }
        return nil
    }

    // MARK: Drawing a card

    static let paper = (light: "#fbf6ea", dark: "#2b2721")
    static let edge = (light: "#dccba6", dark: "#5b5141")
    static let labelInk = (light: "#8a5a22", dark: "#d8b37a")

    /// Draws a card into a context whose y runs downwards and whose units are the page's, as
    /// DrawingTexts.draw does a box: its paper (or the box's own Textbox Style), the reference and
    /// fold, then (open) his highlights and the words. `words` false: the paper only.
    static func draw(_ t: DrawingData.Text, quote whole: Quote, in cg: CGContext, dark: Bool, words: Bool) {
        let quote = shown(t, whole)
        let live = live(quote)
        cg.saveGState()
        cg.concatenate(DrawingTexts.turning(t))
        let frame = CGRect(x: t.x, y: t.y, width: t.width, height: height(t, live: live))
        let box = frame.insetBy(dx: -t.padding, dy: -t.padding)
        let radius = min(max(t.radius, 10), box.height / 2, box.width / 2)
        let shape = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
        cg.addPath(shape)
        cg.setFillColor(t.fill.map { DrawingTexts.boxShade($0, dark: dark) } ?? DrawingTexts.cgColor(dark ? paper.dark : paper.light))
        cg.fillPath()
        cg.addPath(shape)
        cg.setStrokeColor(t.border.map { DrawingTexts.boxShade($0, dark: dark) } ?? DrawingTexts.cgColor(dark ? edge.dark : edge.light))
        cg.setLineWidth(t.borderWidth > 0 ? t.borderWidth : 1.5)
        cg.strokePath()
        guard words else { return cg.restoreGState() }

        // The reference, and the fold at the row's end: ▾ open, ▸ folded.
        let size = labelSize(t), row = labelRow(t)
        let ink = DrawingTexts.cgColor(dark ? labelInk.dark : labelInk.light)
        let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, CGFloat(size), nil)
        let fold = foldRect(t)
        let room = max(0, fold.minX - t.x - size * 0.4)
        show(fitted(quote.passage.label + " · \(StudyBible.id)", font: font, width: room), font: font, color: ink, at: t.x, baseline: t.y + row * 0.68, in: cg)
        // A filled triangle, large enough to see and aim at: pointing down open, right folded.
        let side = size * 0.8, cx = fold.midX + t.padding * 0.2 - side * 0.3, cy = t.y + row * 0.45
        let tri = CGMutablePath()
        if t.folded {
            tri.addLines(between: [CGPoint(x: cx - side * 0.35, y: cy - side * 0.5), CGPoint(x: cx + side * 0.45, y: cy),
                                   CGPoint(x: cx - side * 0.35, y: cy + side * 0.5)])
        } else {
            tri.addLines(between: [CGPoint(x: cx - side * 0.5, y: cy - side * 0.35), CGPoint(x: cx + side * 0.5, y: cy - side * 0.35),
                                   CGPoint(x: cx, y: cy + side * 0.45)])
        }
        tri.closeSubpath()
        cg.addPath(tri)
        cg.setFillColor(ink)
        cg.fillPath()
        if t.folded { return cg.restoreGState() }

        let text = wordsText(t, words: live.words)
        if !live.marks.isEmpty { highlight(text, marks: live.marks, in: cg, dark: dark) }
        DrawingTexts.draw(text, in: cg, dark: dark)
        cg.restoreGState()
    }

    /// His highlights behind the words they're on, line by line.
    static func highlight(_ text: DrawingData.Text, marks: [Live.Mark], in cg: CGContext, dark: Bool) {
        let font = DrawingTexts.font(text)
        let all = text.text as NSString
        var cursor = 0
        let height = DrawingTexts.lineHeight(text)
        for line in DrawingTexts.lines(text) where !line.text.isEmpty {
            let found = all.range(of: line.text, range: NSRange(location: cursor, length: all.length - cursor))
            guard found.location != NSNotFound else { continue }
            cursor = found.location + found.length
            let top = text.y + line.baseline - 0.9 * text.size - (height - text.size) / 2
            for m in marks {
                let a = max(m.start, found.location), b = min(m.end, found.location + found.length)
                guard a < b else { continue }
                let piece = line.text as NSString
                let x0 = DrawingTexts.width(piece.substring(to: a - found.location), font)
                let x1 = DrawingTexts.width(piece.substring(to: b - found.location), font)
                let shades = ChapterLayout.highlightColors[m.color] ?? ChapterLayout.highlightColors["gold"]!
                cg.setFillColor(DrawingTexts.cgColor(dark ? shades.dark : shades.light))
                cg.fill(CGRect(x: text.x + line.x + x0, y: top, width: x1 - x0, height: height))
            }
        }
    }

    private static func show(_ s: String, font: CTFont, color: CGColor, at x: Double, baseline: Double, in cg: CGContext) {
        guard !s.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attributes))
        cg.saveGState()
        cg.setFillColor(color)
        cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        cg.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    /// Words cut at the end with "…" to fit a width.
    static func fitted(_ s: String, font: CTFont, width: Double) -> String {
        guard DrawingTexts.width(s, font) > width else { return s }
        var cut = s
        while !cut.isEmpty, DrawingTexts.width(cut + "…", font) > width { cut.removeLast() }
        return cut.isEmpty ? "" : cut + "…"
    }
}

// MARK: Maps

/// A note whose handwritten pages quote verses from three or more books, counting the note's own
/// verse's book (docs/written-on-the-page.md: Titus 3:12–13 with six verses from five books round
/// one question): a topic map, not a passage study. Every verse it quotes shows a "↗ Map" gloss in
/// the Bible's margin beside that verse (PageMargins.swift), and the drawing box asks once for a
/// title when a page becomes one (`becameMap`).
enum VerseMaps {
    /// The books a page must reach (with the note's own) to be a map.
    static let least = 3

    struct Map: Equatable, Sendable {
        var noteUID: String
        /// The note's title, or its first typed words, or "" (the gloss says "Untitled map").
        var name: String
        var books: [String]
        /// The verses its pages quote, apart from the note's own, in page order, once each.
        var passages: [Daily.Passage]
    }

    /// The books quoted on these boxes, with the note's own book first when it's on the Bible, once each.
    static func books(_ texts: [DrawingData.Text], own: Daily.Passage?) -> [String] {
        var out: [String] = own.map { [$0.book] } ?? []
        for t in texts { if let q = VerseCards.quote(t), !out.contains(q.passage.book) { out.append(q.passage.book) } }
        return out
    }

    static func isMap(_ texts: [DrawingData.Text], own: Daily.Passage?) -> Bool { books(texts, own: own).count >= least }

    /// The note as a map, from its pages, or nil when they reach fewer than three books.
    static func map(noteUID: String, name: String, own: Daily.Passage?, texts: [DrawingData.Text]) -> Map? {
        let found = books(texts, own: own)
        guard found.count >= least else { return nil }
        var passages: [Daily.Passage] = []
        for t in texts {
            guard let q = VerseCards.quote(t), !passages.contains(q.passage) else { continue }
            if let own, NoteMentions.overlaps(own, q.passage) { continue }
            passages.append(q.passage)
        }
        return Map(noteUID: noteUID, name: name, books: found, passages: passages)
    }

    /// Whether the boxes now make the page a map and didn't before: a verse from a third book came.
    static func becameMap(before: [DrawingData.Text], after: [DrawingData.Text], own: Daily.Passage?) -> Bool {
        !isMap(before, own: own) && isMap(after, own: own)
    }

    /// The map's gloss line: "Why does God bring certain people…" (its name), or "Untitled map".
    static func line(_ map: Map) -> String {
        let name = map.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Untitled map" : name
    }

    /// The glosses maps leave beside the verses of one chapter they quote (a verse of a range each),
    /// for GlossLayout.fold to rank with the rest.
    static func glosses(_ maps: [Map], book: String, chapter: Int, verses: Int) -> [MarginGloss] {
        var out: [MarginGloss] = []
        for map in maps {
            var seen = Set<Int>()
            for p in map.passages where p.book == book && p.chapter == chapter {
                for verse in max(1, p.start)...max(p.start, min(p.end, verses > 0 ? verses : p.end)) where seen.insert(verse).inserted {
                    out.append(MarginGloss(verse: verse, kind: .map, title: "↗ Map", lines: [line(map)], target: map.noteUID))
                }
            }
        }
        return out
    }
}

// MARK: From the app's model

extension AppModel {
    /// A card's words now and his marks on them (VerseCards.provider): nil when a verse of it isn't
    /// in the library (the card keeps the words pasted).
    func verseCardLive(_ p: Daily.Passage) -> VerseCards.Live? {
        var parts: [String] = [], starts: [Int: Int] = [:], lengths: [Int: Int] = [:]
        var offset = 0
        for v in p.start...max(p.start, p.end) {
            guard let text = library.verseText(p.book, p.chapter, v) else { return nil }
            if !parts.isEmpty { offset += 1 }
            starts[v] = offset
            lengths[v] = (text as NSString).length
            parts.append(text)
            offset += (text as NSString).length
        }
        let book = p.book, chapter = p.chapter, first = p.start, last = max(p.start, p.end)
        let studyBibleID = StudyBible.id  // #Predicate takes a value, not a static
        let marks = actions.liveMarks(#Predicate { $0.book == book && $0.chapter == chapter && $0.resource == studyBibleID
            && $0.start <= last && $0.end >= first })
        let ranges = marks.compactMap { m -> VerseCards.Live.Mark? in
            let s = max(m.start, first), e = min(m.end, last)
            guard let sBase = starts[s], let eBase = starts[e], let eLength = lengths[e], let sLength = lengths[s] else { return nil }
            let a = sBase + (m.start == s ? min(max(0, m.startOffset), sLength) : 0)
            let b = eBase + (m.end == e ? min(max(0, m.endOffset), eLength) : eLength)
            return a < b ? .init(start: a, end: b, color: m.color) : nil
        }
        .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        return VerseCards.Live(words: parts.joined(separator: " "), marks: ranges)
    }

    /// Gives verse cards the library's words and his marks. Called where pages are shown (the drawing
    /// box, a note's pictures); a card drawn before that shows its pasted words.
    func installVerseCards() {
        VerseCards.provider = { [weak self] p in self?.verseCardLive(p) }
        VerseCards.generation = { [weak self] in self?.revision ?? 0 }
    }

    /// Every live note whose handwritten pages make a map (VerseMaps), worked out again only after
    /// the study changes. Drawings never change once saved, so each page is read once.
    func verseMaps() -> [VerseMaps.Map] {
        if let kept = VerseMapsCache.kept, kept.revision == revision, kept.model == ObjectIdentifier(self) { return kept.maps }
        let words = lookup().words
        var maps: [VerseMaps.Map] = []
        for note in actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }) {
            guard let body = words[note.uid]?.body else { continue }
            let ids = DrawingFormat.references(in: body)
            guard !ids.isEmpty else { continue }
            let texts = ids.flatMap { id -> [DrawingData.Text] in
                if let known = VerseMapsCache.texts[id] { return known }
                // Only a page with texts is decoded (StudyActions.drawingWords tells, cheaply).
                guard let found = actions.drawingTexts(id) else { return [] }  // not here yet: read again later
                VerseMapsCache.texts[id] = found
                return found
            }
            let own = note.resource == StudyBible.id ? Daily.Passage(book: note.book, chapter: note.chapter, start: note.start, end: note.end) : nil
            let name = note.title.isEmpty ? (GlossLayout.firstLine(DrawingFormat.typedWords(of: body)) ?? "") : note.title
            if let map = VerseMaps.map(noteUID: note.uid, name: name, own: own, texts: texts) { maps.append(map) }
        }
        VerseMapsCache.kept = (ObjectIdentifier(self), revision, maps)
        return maps
    }
}

@MainActor
enum VerseMapsCache {
    static var kept: (model: ObjectIdentifier, revision: Int, maps: [VerseMaps.Map])?
    /// Pages' text boxes by drawing ID (a saved drawing never changes).
    static var texts: [String: [DrawingData.Text]] = [:]
}
