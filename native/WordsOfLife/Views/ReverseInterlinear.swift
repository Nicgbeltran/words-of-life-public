import CoreText
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// English order in the chapter's text (Model/Interlinear.swift; docs/lanes/reverse-interlinear.md).
//
// The English stays the chapter's own attributed string, every letter where it was, so selections,
// marks, notes, the word card, ink and anchors (UTF-16 offsets into the verses) work as they do
// without it. The rows under each word are never text: they're drawn beneath the word's glyphs, as
// ruby is, from where TextKit put the word.
//   - Room under every line: the verses' paragraph gets `lineSpacing` as tall as the rows, so each
//     line's rows sit in the space below it, inside its line fragment.
//   - Room beside each word: where a word's rows are wider than the word, the last character before
//     the next word (the word's own last letter, or its punctuation) gets that much more `.kern`.
//     Kerning changes an advance, not a character, so no offset moves, and the text wraps with the
//     columns' widths. An original word the English doesn't render takes room the same way, after
//     the column before it.
//   - The drawing: on the Mac in the text view's own draw (only what's on screen is drawn), on the
//     iPad in a tiled layer under the text, both through Core Text from a snapshot made here.
// Sympathetic highlighting is one overlay over the same text, keyed by original word (verse and
// STEPBible position): English words, columns, chips and Greek words lit together.

/// How the rows under each English word are set: which rows, in which face and colour, how tall.
struct InterlinearStyle {
    enum Slot: Hashable {
        case original, translit, lemma, lemmaTranslit, gloss, strong
        /// The parsing's line (the short form is one; the full form a line per part).
        case parsing(Int)
    }
    struct Face {
        let font: CTFont
        let color: CGColor
        let ascent: CGFloat
        let height: CGFloat
    }

    let rows: ReverseRows
    let hebrew: Bool
    let slots: [Slot]
    let faces: [Slot: Face]
    /// A bracketed word's rows, and a link that's only possible, in the muted ink.
    let muted: CGColor
    /// Above the first row, below the English line.
    let top: CGFloat
    /// The rows' room under a line: `lineSpacing` of the verses' paragraphs.
    let blockHeight: CGFloat
    /// Between a column and a bracketed word set after it.
    let gap: CGFloat

    init(rows: ReverseRows, originals: ChapterOriginals, fontSize: CGFloat, look: ReadingStyle, dark: Bool) {
        self.rows = rows
        hebrew = originals.hebrew
        let palette = ReadingPalette.of(dark: dark)
        let ink = palette.platform(palette.ink).cgColor
        let mutedColor = palette.platform(palette.muted).cgColor
        // Strong's numbers in the muted ink: baked into cached lines, they can't follow a new
        // binding, so they no longer take the accent; muted, not the verse numbers' paler ink, reads
        // at their 9 points (lane Binding; Codex, binding-b1-r1 and r2).
        let number = mutedColor
        let plum = PlatformColor(hex: dark ? "#c8abd4" : "#754b91").cgColor
        muted = mutedColor
        let small = max(ReaderType.least(10, fontSize), (fontSize * 0.5).rounded())
        let script = hebrew ? "Times New Roman" : "Palatino"
        func make(_ font: PlatformFont, _ color: CGColor) -> Face {
            let ct = font as CTFont
            let ascent = CTFontGetAscent(ct), descent = CTFontGetDescent(ct)
            return Face(font: ct, color: color, ascent: ceil(ascent), height: ceil(ascent + descent) + 1)
        }
        var slots: [Slot] = []
        var faces: [Slot: Face] = [:]
        func add(_ slot: Slot, _ on: Bool, _ face: @autoclosure () -> Face) {
            guard on else { return }
            slots.append(slot)
            faces[slot] = face()
        }
        add(.original, rows.original, make(PlatformFont(name: script, size: (fontSize * (hebrew ? 0.98 : 0.8)).rounded()) ?? look.font(fontSize * 0.8), plum))
        add(.translit, rows.translit, make(look.notesFont(small), mutedColor))
        add(.lemma, rows.lemma, make(PlatformFont(name: script, size: max(ReaderType.least(11, fontSize), (fontSize * (hebrew ? 0.72 : 0.6)).rounded())) ?? look.font(small), ink))
        add(.lemmaTranslit, rows.lemmaTranslit, make(look.notesFont(small, italic: true), mutedColor))
        add(.gloss, rows.gloss, make(look.notesFont(small), ink))
        add(.strong, rows.strong, make(PlatformFont.monospacedDigitSystemFont(ofSize: small - 1, weight: .regular), number))
        if rows.parsing || rows.expanded {
            // The full form a line per part ("aorist active indicative" / "third person singular"),
            // as many lines as the chapter's longest needs (at most four): data, not a measured view.
            let lines = rows.expanded ? min(4, max(1, originals.words.values.joined().map {
                Self.parsing($0, expanded: true).count
            }.max() ?? 1)) : 1
            for i in 0..<lines { add(.parsing(i), true, make(look.notesFont(small, italic: true), mutedColor)) }
        }
        self.slots = slots
        self.faces = faces
        top = (fontSize * 0.1).rounded()
        gap = (fontSize * 0.35).rounded()
        blockHeight = slots.isEmpty ? 0 : top + slots.compactMap { faces[$0]?.height }.reduce(0, +) + (fontSize * 0.5).rounded()
    }

    /// A word's parsing: the short form ("aor act ind 3s") or the full one, a line per part.
    static func parsing(_ word: ReferenceData.Word, expanded: Bool) -> [String] {
        let parsing = Morphology.parsing(word.grammar, hebrew: word.hebrew)
        if !expanded { return parsing.short.isEmpty ? [] : [parsing.short] }
        return parsing.full.components(separatedBy: ", ").filter { !$0.isEmpty }
    }
}

/// One line under an English word, as Core Text lays it out (immutable, so the iPad's tiles draw it
/// off the main thread).
struct InterlinearRow {
    let line: CTLine
    let width: CGFloat
}

/// One original word's column: under English words, or bracketed after a column (unrendered).
struct InterlinearCell {
    var key: WordKey
    var word: ReferenceData.Word
    /// The character whose glyph's left edge the column starts from, and how far right of it.
    var anchor: Int
    var dx: CGFloat
    var width: CGFloat
    /// One per slot (InterlinearStyle.slots); nil leaves the slot empty.
    var rows: [InterlinearRow?]
    var bracketed: Bool
    /// The English words above it (nil for a bracketed word).
    var english: NSRange?

    var target: ChapterLayout.Target { .word(strong: word.strong, original: word.original, verse: word.verse, position: word.position) }
}

/// English order laid into a chapter's text: the columns, how they're set, and the room each
/// character was given (to leave out of a lit word's box).
struct InterlinearLayout {
    var style: InterlinearStyle
    var cells: [InterlinearCell]
    /// Character index → kerning added after it for the columns.
    var kerns: [Int: CGFloat]
    /// Characters a line mustn't break before: the second and later words of a column spanning
    /// several English words ("He gave"), which keep one line so their column stays whole.
    var together: Set<Int> = []
}

/// Keeps a column's English words on one line (InterlinearLayout.together): the text view's layout
/// manager's delegate while English order shows, its only use in the chapter's text view.
final class InterlinearBreaks: NSObject, NSLayoutManagerDelegate {
    var together: Set<Int> = []

    func layoutManager(_ layoutManager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt charIndex: Int) -> Bool {
        !together.contains(charIndex)
    }

    #if DEBUG
    /// Lines laid out, counted as the debug builds' standing delegate counts them (ReaderLineCounter).
    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<CGRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<CGRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
        ReaderWork.count("linesLaidOut")
        return false
    }
    #endif

    /// Takes the layout manager's delegate if no one else has it (the debug builds' line counter
    /// gives way); true when it's this.
    @discardableResult
    func adopt(_ manager: NSLayoutManager) -> Bool {
        if manager.delegate == nil || manager.delegate is ReaderLineCounter { manager.delegate = self }
        return manager.delegate === self
    }

    func release(_ manager: NSLayoutManager?) {
        if let manager, manager.delegate === self { manager.delegate = ReaderLineCounter.standing }
    }
}

/// What lights together (sympathetic highlighting): for each original word, the ranges of the text
/// that stand for it (NASB95's words linked to it, its chip, its Greek word on the page or under
/// the verse), and the same by place, to find what a character stands for.
struct SympathyIndex {
    var place: String
    var ranges: [WordKey: [NSRange]] = [:]
    /// Sorted by location.
    var spans: [(range: NSRange, key: WordKey)] = []

    init(place: String, spans: [(range: NSRange, key: WordKey)]) {
        self.place = place
        self.spans = spans.sorted { $0.range.location < $1.range.location }
        for span in spans { ranges[span.key, default: []].append(span.range) }
    }

    /// The original word a character stands for.
    func key(at index: Int) -> WordKey? {
        var low = 0, high = spans.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let r = spans[mid].range
            if index < r.location { high = mid - 1 } else if index >= NSMaxRange(r) { low = mid + 1 } else { return spans[mid].key }
        }
        return nil
    }

    /// The original words a few selected words stand for: nil when the selection is wider than a
    /// few words of one verse (a whole passage would light everything).
    func keys(in range: NSRange, most: Int = 8) -> Set<WordKey>? {
        guard range.length > 0 else { return nil }
        let hits = spans.filter { NSIntersectionRange($0.range, range).length > 0 }
        guard !hits.isEmpty, hits.count <= most, Set(hits.map(\.key.verse)).count == 1 else { return nil }
        return Set(hits.map(\.key))
    }
}

extension ChapterLayout {
    /// English order's columns and kerning, and the index of what lights together: at the end of
    /// the layout, when every font (small capitals, marks' sizes) is final.
    mutating func layInterlinear(chapter: Library.Chapter, extras: ChapterExtras, style: InterlinearStyle?, byVerse: Bool) {
        guard let found = extras.originals else { return }
        if let style, !byVerse, let alignment = found.alignment, !style.slots.isEmpty {
            interlinear = layColumns(chapter: chapter, found: found, alignment: alignment, style: style)
        }
        sympathy = sympathyIndex(chapter: chapter, extras: extras, found: found, byVerse: byVerse)
    }

    /// A space (or line break) a line may break after.
    static func breaksAfter(_ c: unichar) -> Bool { c == 0x20 || c == 0x0A || c == 0x09 }

    /// A run of the text's width, as Core Text sets it (the fonts and kerning TextKit draws with).
    private func width(_ range: NSRange) -> CGFloat {
        guard range.length > 0, NSMaxRange(range) <= text.length else { return 0 }
        let line = CTLineCreateWithAttributedString(text.attributedSubstring(from: range))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    private mutating func layColumns(chapter: Library.Chapter, found: ChapterOriginals, alignment: ChapterAlignment,
                                     style: InterlinearStyle) -> InterlinearLayout {
        var cells: [InterlinearCell] = []
        var kerns: [Int: CGFloat] = [:]
        var together: Set<Int> = []
        // Each row's line, made once per chapter (a parsing or a Strong's number recurs often).
        var made: [String: InterlinearRow] = [:]
        func row(_ string: String, _ slot: InterlinearStyle.Slot, muted: Bool) -> InterlinearRow? {
            guard !string.isEmpty, let face = style.faces[slot] else { return nil }
            let memo = "\(slot)|\(muted)|\(string)"
            if let kept = made[memo] { return kept }
            let attributed = NSAttributedString(string: string, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): face.font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): muted ? style.muted : face.color,
            ])
            let line = CTLineCreateWithAttributedString(attributed)
            let made1 = InterlinearRow(line: line, width: ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))))
            made[memo] = made1
            return made1
        }
        func rows(_ word: ReferenceData.Word, bracketed: Bool, method: NasbWords.Method?) -> [InterlinearRow?] {
            let parsing = style.slots.contains(.parsing(0)) ? InterlinearStyle.parsing(word, expanded: style.rows.expanded) : []
            return style.slots.map { slot -> InterlinearRow? in
                switch slot {
                case .original:
                    // Only possibly linked (the word between two placed words): muted, as bracketed words are.
                    return row(bracketed ? "[\(word.original)]" : word.original, slot, muted: bracketed || method == .between)
                case .translit: return row(word.translit, slot, muted: false)
                case .lemma: return row(word.lemma, slot, muted: bracketed)
                case .lemmaTranslit: return row(word.lemmaTranslit, slot, muted: false)
                case .gloss: return row(word.gloss, slot, muted: bracketed)
                case .strong: return row(word.strong, slot, muted: bracketed)
                case .parsing(let i): return i < parsing.count ? row(parsing[i], slot, muted: false) : nil
                }
            }
        }
        let string = text.string as NSString
        for verse in chapter.verses where !verse.missing {
            let n = verse.number
            guard let links = alignment.verses[n], let verseText = verseTexts[n], let originals = found.words[n], !originals.isEmpty else { continue }
            let words = NasbWords.words(in: verseText)
            let italics = verseItalics[n] ?? []
            let supplied = Set(words.indices.filter { i in italics.contains { $0.lowerBound <= words[i].location && NSMaxRange(words[i]) <= $0.upperBound } })
            let byPosition = Dictionary(originals.map { ($0.position, $0) }, uniquingKeysWith: { a, _ in a })
            let columns = ReverseInterlinear.columns(wordCount: words.count, links: links, supplied: supplied, positions: originals.map(\.position))
            let ns = verseText as NSString
            // The column bracketed words go after: its first character, the character its room is
            // added to, its width as set and with its rows, the bracketed words' room after it,
            // and whether a space follows it (else the room ends with a gap, so columns don't touch).
            struct Host { var anchor: Int; var pad: Int; var natural: CGFloat; var width: CGFloat; var trail: CGFloat = 0; var spaced = true; var lead = false }
            var host: Host?
            // Before the verse's first word: the no-break space after its number.
            if let first = verseSegments[n]?.first, first.range.location > 0, string.character(at: first.range.location - 1) == 0x00A0 {
                let space = first.range.location - 1
                let w = width(NSRange(location: space, length: 1))
                host = Host(anchor: space, pad: space, natural: w, width: w, lead: true)
            }
            func close() {
                guard let h = host else { return }
                var room = h.width - h.natural + h.trail
                if h.trail > 0, h.lead || !h.spaced { room += style.gap }
                else if room > 0, !h.spaced { room += style.gap }
                if room > 0.5 { kerns[h.pad, default: 0] += room }
            }
            for column in columns {
                if column.bracketed {
                    guard var h = host, let p = column.position, let word = byPosition[p] else { continue }
                    let made = rows(word, bracketed: true, method: nil)
                    let w = made.compactMap { $0?.width }.max() ?? 0
                    let dx = h.width + h.trail + (h.lead ? 0 : style.gap)
                    cells.append(InterlinearCell(key: WordKey(verse: n, position: p), word: word, anchor: h.anchor, dx: dx, width: w,
                                                 rows: made, bracketed: true, english: nil))
                    h.trail += (h.lead ? 0 : style.gap) + w
                    if h.lead { h.trail += style.gap }
                    host = h
                    continue
                }
                close()
                host = nil
                let first = words[column.words.lowerBound], last = words[column.words.upperBound - 1]
                let next = column.words.upperBound < words.count ? words[column.words.upperBound].location : ns.length
                // The last character before the next word that isn't a space (its punctuation).
                var pad = NSMaxRange(last) - 1
                var spaced = column.words.upperBound >= words.count
                var j = next - 1
                while j >= NSMaxRange(last) {
                    let c = ns.character(at: j)
                    if c == 0x20 || c == 0x0A || c == 0x09 || c == 0x00A0 { spaced = true; j -= 1; continue }
                    pad = j
                    break
                }
                guard let a = location(verse: n, offset: first.location, end: false),
                      let z = location(verse: n, offset: pad, end: false), z >= a,
                      let wordsEnd = location(verse: n, offset: NSMaxRange(last), end: true) else { continue }
                let natural = width(NSRange(location: a, length: z - a + 1))
                var w = natural
                if let p = column.position, let word = byPosition[p] {
                    let made = rows(word, bracketed: false, method: column.method)
                    w = max(natural, made.compactMap { $0?.width }.max() ?? 0)
                    cells.append(InterlinearCell(key: WordKey(verse: n, position: p), word: word, anchor: a, dx: 0, width: w, rows: made,
                                                 bracketed: false, english: NSRange(location: a, length: max(0, wordsEnd - a))))
                    // Its words on one line, so the column under them stays whole: no break before
                    // each later word, nor before a footnote letter set just before it ("the ᵃpaths").
                    for k in column.words.dropFirst() {
                        guard var at = location(verse: n, offset: words[k].location, end: false),
                              let before = location(verse: n, offset: NSMaxRange(words[k - 1]), end: true) else { continue }
                        together.insert(at)
                        while at - 1 > before, !Self.breaksAfter(string.character(at: at - 1)) {
                            at -= 1
                            together.insert(at)
                        }
                    }
                }
                host = Host(anchor: a, pad: z, natural: natural, width: w, spaced: spaced)
            }
            close()
        }
        for (index, room) in kerns where index < text.length {
            let had = (text.attribute(.kern, at: index, effectiveRange: nil) as? CGFloat) ?? 0
            text.addAttribute(.kern, value: had + room, range: NSRange(location: index, length: 1))
        }
        // TextKit gives every line its spacing but the text's very last: a line break after the
        // last verse (outside every verse's words, as a room's line is) keeps its rows' room.
        if !cells.isEmpty, text.length > 0, !text.string.hasSuffix("\n") {
            let last = text.attributes(at: text.length - 1, effectiveRange: nil)
            text.append(NSAttributedString(string: "\n", attributes: last.filter { $0.key == .font || $0.key == .paragraphStyle }))
        }
        return InterlinearLayout(style: style, cells: cells, kerns: kerns, together: together)
    }

    /// What stands for each original word in this text.
    private func sympathyIndex(chapter: Library.Chapter, extras: ChapterExtras, found: ChapterOriginals, byVerse: Bool) -> SympathyIndex? {
        var spans: [(range: NSRange, key: WordKey)] = []
        func english(_ verse: Int, text: String, at place: (Int, Int) -> NSRange?) {
            guard let links = found.alignment?.verses[verse] else { return }
            let words = NasbWords.words(in: text)
            let known = Set((found.words[verse] ?? []).map(\.position))
            for (i, link) in links where i < words.count && known.contains(link.position) {
                if let r = place(words[i].location, NSMaxRange(words[i])) { spans.append((r, WordKey(verse: verse, position: link.position))) }
            }
        }
        func greek(_ verse: Int, text: String, at place: (Int, Int) -> NSRange?) {
            guard !found.hebrew, let originals = found.words[verse], OpenLibrary.isGreek(text) else { return }
            for (r, position) in GreekMatch.match(text: text, words: originals) {
                if let range = place(r.location, NSMaxRange(r)) { spans.append((range, WordKey(verse: verse, position: position))) }
            }
        }
        // The page's own words: NASB95's, or a Greek New Testament's.
        for verse in chapter.verses where !verse.missing {
            let n = verse.number
            let place: (Int, Int) -> NSRange? = { from, to in
                guard let a = location(verse: n, offset: from, end: false), let b = location(verse: n, offset: to, end: true), b > a else { return nil }
                return NSRange(location: a, length: b - a)
            }
            if byVerse { greek(n, text: verse.text, at: place) } else { english(n, text: verse.text, at: place) }
        }
        // The line under each verse: NASB95 (under another Bible), or a Greek New Testament.
        if let beside = extras.beside {
            for (n, span) in besideSpans {
                guard let words = beside.verses[n], (words as NSString).length == span.length else { continue }
                let place: (Int, Int) -> NSRange? = { from, to in to > from ? NSRange(location: span.location + from, length: to - from) : nil }
                if beside.id == AppModel.studyBible { english(n, text: words, at: place) } else { greek(n, text: words, at: place) }
            }
        }
        // Original order's chips.
        text.enumerateAttribute(Self.targetKey, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard case .word(_, _, let verse, let position)? = Self.target(value) else { return }
            spans.append((range, WordKey(verse: verse, position: position)))
        }
        guard !spans.isEmpty || interlinear != nil else { return nil }
        return SympathyIndex(place: found.place, spans: spans)
    }
}

// MARK: Where the columns are, and drawing them

/// Where each column is in the text view (its points), from where TextKit put its words.
struct InterlinearPlacement {
    /// One per cell (InterlinearLayout.cells), `.null` for one not placed.
    var frames: [CGRect]

    @MainActor
    static func make(_ laid: InterlinearLayout, manager: NSLayoutManager, container: NSTextContainer, origin: CGPoint) -> InterlinearPlacement {
        manager.ensureLayout(for: container)
        let length = manager.textStorage?.length ?? 0
        let frames = laid.cells.map { cell -> CGRect in
            guard cell.anchor < length else { return .null }
            let glyph = manager.glyphIndexForCharacter(at: cell.anchor)
            let fragment = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let used = manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            let x = fragment.minX + manager.location(forGlyphAt: glyph).x + origin.x + cell.dx
            // Below the line's letters: its text's height (the verses' fixed line height), where the
            // line's spacing, the rows' room, begins. TextKit counts that spacing in the used rect.
            let band = textBand(manager, character: cell.anchor, used: used)
            return CGRect(x: x, y: band.maxY + origin.y, width: cell.width, height: laid.style.blockHeight)
        }
        return InterlinearPlacement(frames: frames)
    }

    /// The part of a line its letters stand in (without the spacing under it), in the container.
    @MainActor
    static func textBand(_ manager: NSLayoutManager, character: Int, used: CGRect) -> CGRect {
        let style = manager.textStorage.flatMap { character < $0.length ? $0.attribute(.paragraphStyle, at: character, effectiveRange: nil) : nil }
            as? NSParagraphStyle
        let height = (style?.maximumLineHeight ?? 0) > 0 ? style!.maximumLineHeight : max(1, used.height - (style?.lineSpacing ?? 0))
        return CGRect(x: used.minX, y: used.minY, width: used.width, height: min(height, used.height))
    }

    func cell(at point: CGPoint) -> Int? {
        frames.firstIndex { !$0.isNull && $0.insetBy(dx: -2, dy: 0).contains(point) }
    }
}

/// Drawing the rows with Core Text: the Mac's text view calls it in its own draw, the iPad's tiles
/// on their threads, each with a flipped context (y down).
enum InterlinearDrawing {
    static func draw(_ laid: InterlinearLayout, frames: [CGRect], in rect: CGRect, context: CGContext) {
        let style = laid.style
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (i, frame) in frames.enumerated() where !frame.isNull && frame.intersects(rect) && i < laid.cells.count {
            var y = frame.minY + style.top
            for (slot, row) in zip(style.slots, laid.cells[i].rows) {
                guard let face = style.faces[slot] else { continue }
                if let row {
                    context.textPosition = CGPoint(x: frame.minX, y: y + face.ascent)
                    CTLineDraw(row.line, context)
                }
                y += face.height
            }
        }
        context.restoreGState()
    }

    static func fill(_ rects: [CGRect], color: CGColor, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.setFillColor(color)
        for r in rects where r.intersects(rect) {
            context.addPath(CGPath(roundedRect: r, cornerWidth: min(4, r.height / 2), cornerHeight: min(4, r.height / 2), transform: nil))
        }
        context.fillPath()
        context.restoreGState()
    }
}

// MARK: The overlay in the chapter's text view

/// What the overlay keeps for one text view: the layout it shows, where the columns are, and what's
/// lit. Each platform's view below holds one.
@MainActor
final class InterlinearState {
    private(set) var layout: ChapterLayout?
    private(set) var key = ""
    private(set) var placement: InterlinearPlacement?
    private var placedFor = ""
    /// The words pointed at (hover) and those the selection or the word card stand for.
    var hovered: Set<WordKey>?
    var pinned: Set<WordKey> = []
    /// What's drawn lit now, and where.
    private(set) var lit: Set<WordKey> = []
    private(set) var litRects: [CGRect] = []
    /// The text view's layout manager's delegate, keeping a column's words on one line.
    let breaks = InterlinearBreaks()

    var place: String? { layout?.sympathy?.place }

    /// A new layout to show; true when it's another. The text is laid out again with its columns'
    /// words kept together (TextKit may have laid some out before this saw the new layout).
    func update(_ layout: ChapterLayout, key: String, manager: NSLayoutManager?) -> Bool {
        guard key != self.key else { return false }
        self.layout = layout
        self.key = key
        breaks.together = layout.interlinear?.together ?? []
        if let manager, breaks.adopt(manager), !breaks.together.isEmpty, let length = manager.textStorage?.length, length > 0 {
            manager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: length), actualCharacterRange: nil)
        }
        placement = nil
        placedFor = ""
        hovered = nil
        pinned = []
        lit = []
        litRects = []
        return true
    }

    /// Where the columns are for the text as laid out now: made again when the width changes, and
    /// the lit boxes with them.
    @discardableResult
    func placed(manager: NSLayoutManager, container: NSTextContainer, origin: CGPoint) -> InterlinearPlacement? {
        guard layout != nil else { return nil }
        let stamp = "\(key)|\(container.size.width)|\(origin.x)|\(origin.y)|\(manager.textStorage?.length ?? 0)"
        guard placedFor != stamp else { return placement }
        placedFor = stamp
        placement = layout?.interlinear.map { InterlinearPlacement.make($0, manager: manager, container: container, origin: origin) }
        if !lit.isEmpty { litRects = rects(for: lit, manager: manager, container: container, origin: origin) }
        return placement
    }

    func forget() {
        placement = nil
        placedFor = ""
    }

    /// The original word under a point: a column's, or a character's that stands for one.
    func key(at point: CGPoint, manager: NSLayoutManager, container: NSTextContainer, origin: CGPoint) -> WordKey? {
        guard let layout else { return nil }
        if let placement = placed(manager: manager, container: container, origin: origin), let i = placement.cell(at: point),
           let cell = layout.interlinear?.cells[i] {
            return cell.key
        }
        guard let sympathy = layout.sympathy, manager.numberOfGlyphs > 0 else { return nil }
        let p = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = manager.glyphIndex(for: p, in: container)
        guard manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).insetBy(dx: -1, dy: -1).contains(p) else { return nil }
        return sympathy.key(at: manager.characterIndexForGlyph(at: glyph))
    }

    /// A column's word under a point, for a click or a tap.
    func target(at point: CGPoint, manager: NSLayoutManager, container: NSTextContainer, origin: CGPoint) -> ChapterLayout.Target? {
        guard let placement = placed(manager: manager, container: container, origin: origin), let i = placement.cell(at: point) else { return nil }
        return layout?.interlinear?.cells[i].target
    }

    /// The focus to show (the app's, when it's this chapter's), and the boxes it lights; returns the
    /// boxes lit before and now when they changed, to draw again.
    func light(_ keys: Set<WordKey>, manager: NSLayoutManager, container: NSTextContainer, origin: CGPoint) -> [CGRect]? {
        guard keys != lit else { return nil }
        let before = litRects
        lit = keys
        litRects = rects(for: keys, manager: manager, container: container, origin: origin)
        return before + litRects
    }

    /// The boxes of what stands for these words: their English words, chips and Greek words (each
    /// line's part of a range, as high as the line's letters), and their columns.
    func rects(for keys: Set<WordKey>, manager: NSLayoutManager, container: NSTextContainer, origin: CGPoint) -> [CGRect] {
        guard !keys.isEmpty, let layout else { return [] }
        var found: [CGRect] = []
        let length = manager.textStorage?.length ?? 0
        for key in keys {
            for range in layout.sympathy?.ranges[key] ?? [] where NSMaxRange(range) <= length {
                let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                manager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, lineGlyphs, _ in
                    let part = NSIntersectionRange(glyphs, lineGlyphs)
                    guard part.length > 0 else { return }
                    var box = manager.boundingRect(forGlyphRange: part, in: container)
                    // Leave out the room given to the column after the word's last letter.
                    let last = manager.characterIndexForGlyph(at: NSMaxRange(part) - 1)
                    if let room = layout.interlinear?.kerns[last] { box.size.width = max(1, box.width - room) }
                    let band = InterlinearPlacement.textBand(manager, character: manager.characterIndexForGlyph(at: part.location), used: used)
                    found.append(CGRect(x: box.minX + origin.x - 1, y: band.minY + origin.y, width: box.width + 2, height: band.height))
                }
            }
        }
        if let laid = layout.interlinear, let placement = placed(manager: manager, container: container, origin: origin) {
            for (i, cell) in laid.cells.enumerated() where keys.contains(cell.key) && !placement.frames[i].isNull {
                let frame = placement.frames[i]
                found.append(CGRect(x: frame.minX - 2, y: frame.minY, width: frame.width + 4, height: frame.height - laid.style.top * 2))
            }
        }
        return found
    }
}

/// The overlay's calls from the chapter's text view (ChapterText.swift): one in each platform's
/// update, one in the Mac's draw and one in the iPad's layout, and the click or tap on a column.
@MainActor
enum InterlinearOverlay {
    /// The selection's words, lit while nothing is hovered (a few words of one verse).
    static func pinned(_ layout: ChapterLayout, selected: NSRange) -> Set<WordKey> {
        layout.sympathy?.keys(in: selected) ?? []
    }

    /// The app-wide focus as this text view shows it: hovered words first, else the selection's.
    static func publish(_ state: InterlinearState, from owner: AnyObject) {
        guard let place = state.place else { return }
        let keys = state.hovered ?? state.pinned
        SympatheticFocus.shared.set(keys.isEmpty ? nil : .init(place: place, keys: keys), from: owner)
    }

    static func shownKeys(_ state: InterlinearState) -> Set<WordKey> {
        guard let place = state.place, let focus = SympatheticFocus.shared.current, focus.place == place else { return [] }
        return focus.keys
    }

    #if os(macOS)
    /// Shows a layout's columns and lighting in the text view (nothing at all for a layout with
    /// neither, which costs nothing).
    static func show(_ layout: ChapterLayout, key: String, in view: NSTextView) {
        let host = view.subviews.compactMap { $0 as? InterlinearHost }.first
        guard layout.interlinear != nil || layout.sympathy != nil else {
            if let host {
                host.detach()
                view.needsDisplay = true
            }
            return
        }
        let made = host ?? InterlinearHost(in: view)
        if made.state.update(layout, key: key, manager: view.layoutManager) { view.needsDisplay = true }
        let pinned = pinned(layout, selected: view.selectedRange())
        if pinned != made.state.pinned {
            made.state.pinned = pinned
            if made.state.hovered == nil { publish(made.state, from: made) }
        }
        made.refreshLit()
    }

    /// The columns and lit words, drawn under the text (the Mac's text view's draw).
    static func draw(in view: NSTextView, _ dirty: NSRect) {
        guard let host = view.subviews.compactMap({ $0 as? InterlinearHost }).first, let manager = view.layoutManager,
              let container = view.textContainer, let context = NSGraphicsContext.current?.cgContext else { return }
        let state = host.state
        state.placed(manager: manager, container: container, origin: view.textContainerOrigin)  // after a reflow, the lit boxes too
        if !state.litRects.isEmpty {
            InterlinearDrawing.fill(state.litRects, color: InterlinearHost.litColor(view), in: dirty, context: context)
        }
        if let laid = state.layout?.interlinear, let placement = state.placed(manager: manager, container: container, origin: view.textContainerOrigin) {
            InterlinearDrawing.draw(laid, frames: placement.frames, in: dirty, context: context)
        }
    }

    /// A click on a column: its word's study. (From the coordinator, on the main thread.)
    nonisolated static func target(at point: CGPoint, in view: NSTextView) -> ChapterLayout.Target? {
        MainActor.assumeIsolated {
            guard let host = view.subviews.compactMap({ $0 as? InterlinearHost }).first, let manager = view.layoutManager,
                  let container = view.textContainer else { return nil }
            return host.state.target(at: point, manager: manager, container: container, origin: view.textContainerOrigin)
        }
    }

    /// The word card's word (nil when it closes): lit while the mouse is elsewhere.
    nonisolated static func card(_ range: NSRange?, in view: NSTextView) {
        MainActor.assumeIsolated {
            guard let host = view.subviews.compactMap({ $0 as? InterlinearHost }).first, let layout = host.state.layout else { return }
            host.state.pinned = range.map { pinned(layout, selected: $0) } ?? pinned(layout, selected: view.selectedRange())
            if host.state.hovered == nil { publish(host.state, from: host) }
        }
    }
    #else
    static func show(_ layout: ChapterLayout, key: String, in view: UITextView) {
        let tiles = view.subviews.compactMap { $0 as? InterlinearTiles }.first
        guard layout.interlinear != nil || layout.sympathy != nil else {
            tiles?.detach()
            return
        }
        let made = tiles ?? InterlinearTiles(in: view)
        if made.state.update(layout, key: key, manager: view.layoutManager) { made.relayoutSoon() }
        let pinned = pinned(layout, selected: view.selectedRange)
        if pinned != made.state.pinned {
            made.state.pinned = pinned
            if made.state.hovered == nil { publish(made.state, from: made) }
        }
    }

    /// From the text view's layoutSubviews: as big as the text, placed again when it reflows.
    static func follow(in view: UITextView) {
        view.subviews.compactMap { $0 as? InterlinearTiles }.first?.follow()
    }

    nonisolated static func target(at point: CGPoint, in view: UITextView) -> ChapterLayout.Target? {
        MainActor.assumeIsolated {
            guard let tiles = view.subviews.compactMap({ $0 as? InterlinearTiles }).first else { return nil }
            return tiles.state.target(at: point, manager: view.layoutManager, container: view.textContainer, origin: tiles.origin)
        }
    }

    nonisolated static func card(_ range: NSRange?, in view: UITextView) {
        MainActor.assumeIsolated {
            guard let tiles = view.subviews.compactMap({ $0 as? InterlinearTiles }).first, let layout = tiles.state.layout else { return }
            tiles.state.pinned = range.map { pinned(layout, selected: $0) } ?? pinned(layout, selected: view.selectedRange)
            if tiles.state.hovered == nil { publish(tiles.state, from: tiles) }
        }
    }
    #endif
}

#if os(macOS)
/// The Mac's overlay: no drawing of its own (the text view draws the columns and the lit words
/// under its text, InterlinearOverlay.draw), but it keeps the state, follows the mouse (its own
/// tracking area, so the text view's events stay the text view's) and answers the app's focus.
@MainActor
final class InterlinearHost: NSView {
    let state = InterlinearState()
    private weak var textView: NSTextView?
    private var tracking: NSTrackingArea?

    init(in view: NSTextView) {
        textView = view
        super.init(frame: .zero)
        isHidden = true
        view.addSubview(self)
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        view.addTrackingArea(area)
        tracking = area
        NotificationCenter.default.addObserver(self, selector: #selector(focusChanged), name: SympatheticFocus.changed, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static func litColor(_ view: NSView) -> CGColor {
        let dark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return PlatformColor(hex: dark ? "#43344f" : "#eadcf3").cgColor
    }

    func detach() {
        if let tracking { textView?.removeTrackingArea(tracking) }
        state.breaks.release(textView?.layoutManager)
        NotificationCenter.default.removeObserver(self)
        if state.hovered != nil || !state.pinned.isEmpty, SympatheticFocus.shared.source == ObjectIdentifier(self) {
            SympatheticFocus.shared.set(nil, from: self)
        }
        removeFromSuperview()
    }

    @objc private func focusChanged() { refreshLit() }

    /// Lights what the app's focus names in this chapter, drawing again only where it changed.
    func refreshLit() {
        guard let view = textView, let manager = view.layoutManager, let container = view.textContainer else { return }
        guard let changed = state.light(InterlinearOverlay.shownKeys(state), manager: manager, container: container,
                                        origin: view.textContainerOrigin) else { return }
        for r in changed { view.setNeedsDisplay(r.insetBy(dx: -2, dy: -2)) }
    }

    override func mouseMoved(with event: NSEvent) {
        guard let view = textView, let manager = view.layoutManager, let container = view.textContainer else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        let key = state.key(at: point, manager: manager, container: container, origin: view.textContainerOrigin)
        let hovered = key.map { Set([$0]) }
        guard hovered != state.hovered else { return }
        state.hovered = hovered
        InterlinearOverlay.publish(state, from: self)
    }

    override func mouseExited(with event: NSEvent) {
        guard state.hovered != nil else { return }
        state.hovered = nil
        InterlinearOverlay.publish(state, from: self)
    }
}
#else
/// The iPad's and iPhone's overlay: a view under the text, as big as it, whose tiled layer draws
/// the columns (only the tiles on screen, on Core Animation's threads, from a snapshot) and whose
/// boxes light a word's partners under its letters. It follows the pointer (hover) and the app's
/// focus. It never takes a touch.
@MainActor
final class InterlinearTiles: UIView {
    let state = InterlinearState()
    private weak var textView: UITextView?
    private let tiles = InstantTiledLayer()
    private let drawer = InterlinearTileDrawer()
    private var boxes: [CALayer] = []
    private var laidOutSize = CGSize.zero
    private var pending = false
    private var hover: UIHoverGestureRecognizer?

    init(in view: UITextView) {
        textView = view
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        tiles.delegate = drawer
        tiles.contentsScale = view.traitCollection.displayScale > 0 ? view.traitCollection.displayScale : 2
        tiles.tileSize = CGSize(width: 1024, height: 1024)
        layer.addSublayer(tiles)
        // Under the text, so lit boxes sit behind the letters.
        view.insertSubview(self, at: 0)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
        view.addGestureRecognizer(hover)
        self.hover = hover
        NotificationCenter.default.addObserver(self, selector: #selector(focusChanged), name: SympatheticFocus.changed, object: nil)
        follow()
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

    var origin: CGPoint { CGPoint(x: textView?.textContainerInset.left ?? 0, y: textView?.textContainerInset.top ?? 0) }

    func detach() {
        if let hover { textView?.removeGestureRecognizer(hover) }
        state.breaks.release(textView?.layoutManager)
        NotificationCenter.default.removeObserver(self)
        if SympatheticFocus.shared.source == ObjectIdentifier(self) { SympatheticFocus.shared.set(nil, from: self) }
        tiles.delegate = nil
        removeFromSuperview()
    }

    /// As big as the text; placed again when the text reflows.
    func follow() {
        guard let view = textView else { return }
        let size = CGSize(width: view.bounds.width, height: max(view.contentSize.height, view.bounds.height))
        if frame != CGRect(origin: .zero, size: size) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            frame = CGRect(origin: .zero, size: size)
            tiles.frame = bounds
            CATransaction.commit()
        }
        if superview === view, view.subviews.first !== self { view.sendSubviewToBack(self) }
        if size != laidOutSize { relayoutSoon() }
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

    private func relayout() {
        guard let view = textView else { return }
        laidOutSize = bounds.size
        state.forget()
        let placement = state.placed(manager: view.layoutManager, container: view.textContainer, origin: origin)
        drawer.set(state.layout?.interlinear, frames: placement?.frames ?? [])
        tiles.setNeedsDisplay()
        refreshLit(force: true)
    }

    @objc private func focusChanged() { refreshLit() }

    private func refreshLit(force: Bool = false) {
        guard let view = textView else { return }
        let keys = InterlinearOverlay.shownKeys(state)
        if force { _ = state.light([], manager: view.layoutManager, container: view.textContainer, origin: origin) }
        guard state.light(keys, manager: view.layoutManager, container: view.textContainer, origin: origin) != nil || force else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        boxes.forEach { $0.removeFromSuperlayer() }
        let color = PlatformColor(hex: traitCollection.userInterfaceStyle == .dark ? "#43344f" : "#eadcf3").cgColor
        boxes = state.litRects.map { r in
            let box = CALayer()
            box.frame = r
            box.backgroundColor = color
            box.cornerRadius = min(4, r.height / 2)
            layer.insertSublayer(box, below: tiles)
            return box
        }
        CATransaction.commit()
    }

    @objc private func hovered(_ recognizer: UIHoverGestureRecognizer) {
        guard let view = textView else { return }
        switch recognizer.state {
        case .began, .changed:
            let key = state.key(at: recognizer.location(in: view), manager: view.layoutManager, container: view.textContainer, origin: origin)
            let hovered = key.map { Set([$0]) }
            guard hovered != state.hovered else { return }
            state.hovered = hovered
        default:
            guard state.hovered != nil else { return }
            state.hovered = nil
        }
        InterlinearOverlay.publish(state, from: self)
    }
}

/// Draws the columns' tiles from a snapshot, on whichever thread Core Animation asks.
final class InterlinearTileDrawer: NSObject, CALayerDelegate {
    private let lock = NSLock()
    private var laid: InterlinearLayout?
    private var frames: [CGRect] = []

    func set(_ laid: InterlinearLayout?, frames: [CGRect]) {
        lock.lock()
        self.laid = laid
        self.frames = frames
        lock.unlock()
    }

    func draw(_ layer: CALayer, in ctx: CGContext) {
        lock.lock()
        let laid = laid, frames = frames
        lock.unlock()
        guard let laid else { return }
        InterlinearDrawing.draw(laid, frames: frames, in: ctx.boundingBoxOfClipPath, context: ctx)
    }
}

/// Tiles drawn in at once, with no fade.
final class InstantTiledLayer: CATiledLayer {
    override class func fadeDuration() -> CFTimeInterval { 0 }
}
#endif
