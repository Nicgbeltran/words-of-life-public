import Foundation

// What stands beside the chapter's text on the reader's page (docs/redesign.md › The reader page,
// decision 80): the chapter map, across the page's head (the strip) or down its left side (the
// thread, Lectern's), and the glosses beside each verse in a narrow column at the text's right
// (the Annotated Study's signature). The rules here are plain arithmetic, so they're tested
// without a window (PageMarginsTests); ChapterMap.swift and MarginGlosses.swift draw them.

/// Where a verse stands in the chapter's text view: the top of its first line and the foot of its
/// last, in the view's points (ScriptureInkView.swift's `InkGeometry.verseSpans` measures them).
struct VerseSpan: Equatable, Sendable {
    var top: CGFloat
    var bottom: CGFloat
}

/// Where the chapter map goes (Reader options › Chapter map, kept on this device): the strip across
/// the page's head, the thread down its left side, or neither. The author, 2026-10-09: "I like the top
/// one for 7 so maybe make it so I can choose to open the side one to replace the top at certain
/// screen size".
enum ChapterMapMode: String, CaseIterable, Identifiable, Sendable {
    case top, side, off
    var id: String { rawValue }
    var name: String {
        switch self {
        case .top: "On top"
        case .side: "Down the side"
        case .off: "Off"
        }
    }
}

/// What the page has room for beside the text. The text keeps its line length (Reader options ›
/// Line length) for the thread, which shows only while both fit (else the strip comes back on top,
/// and the thread returns when the room does); the glosses take their column from the text down to
/// its narrowest (ReaderLayout.textMin, about 40 letters a line), and are hidden below that (an iPad
/// in portrait, a narrow window).
enum PageRoom {
    /// The narrowest the text is let get beside the glosses.
    static let textMin: CGFloat = 380
    /// TextKit reserves this at each end of a line, inside the text container's width.
    /// Both chapter text views set it explicitly so the lane's fit uses the same geometry.
    static let lineFragmentPadding: CGFloat = 5
    /// The glosses' column, and the gap between the text and it.
    static let glossColumn: CGFloat = 140
    static let glossGap: CGFloat = 16
    static var glossGutter: CGFloat { glossColumn + glossGap }
    /// The thread down the page's left.
    static let threadWidth: CGFloat = 200

    struct Plan: Equatable {
        /// The map as it shows: the choice, or the strip when the thread hasn't room.
        var map: ChapterMapMode
        var glosses: Bool
        /// With the thread: the text view's width (its measure, the glosses and its margins), so the
        /// thread stands by the text rather than across a wide page; nil for the page's width.
        var textWidth: CGFloat?
        /// The writing margins (lane side-margins): off, or on (`.note`), a margin each side of the text.
        var lane: MarginLane = .off
        /// The room kept at the text's right (the gap and the column): the glosses' or the right margin's.
        var gutter: CGFloat = 0
        /// The room kept at the text's left for the left margin (its column and the gap), 0 with none.
        var leftGutter: CGFloat = 0
        /// The text's line length with the margins on: the chosen line length, never wider than the
        /// tile, so the text itself always fits and only the margins lie past the tile's edges.
        var measure: CGFloat? = nil
        /// The text's size against the chosen size. Always 1 since Study went (lane side-margins); kept so
        /// layouts read it from the plan, never from measuring the text.
        var textScale: CGFloat = 1
        /// The text container width from the incoming page plan, never a measured child.
        var writingWidth: CGFloat? = nil
    }

    /// The text's size on the page: the chosen size at the plan's scale, to the half point; no
    /// smaller than 11, nor ever larger than the chosen size (sizes go down to 8, lane Smaller type).
    static func textSize(_ fontSize: CGFloat, plan: Plan) -> CGFloat {
        plan.textScale == 1 ? fontSize : max(ReaderType.least(11, fontSize), (fontSize * plan.textScale * 2).rounded() / 2)
    }

    /// Each writing margin's width (lane side-margins): the same at every tile width, never
    /// narrowed or turned off by the room; where the page is wider than the tile, it moves sideways.
    static let marginWidth: CGFloat = 300

    /// `side`: the text view's least margin each side; `measure`: the text's line length (nil for
    /// Full, as wide as there is). `lane`: the writing margins, on (`.note`) or off. With them on the
    /// page is a margin, the text and a margin, wider than the tile when it must be (the text view
    /// scrolls sideways); the thread is judged against the text alone, and the glosses share the right
    /// margin. `narrow` is no longer used (it set Study's text).
    static func plan(pageWidth: CGFloat, side: CGFloat, measure: CGFloat?, map: ChapterMapMode, glosses: Bool,
                     lane: MarginLane = .off, narrow: CGFloat? = nil) -> Plan {
        let room = pageWidth - 2 * side
        if lane != .off {
            let threadFits = room - threadWidth >= (measure ?? textMin)
            let shown: ChapterMapMode = map == .side && !threadFits ? .top : map
            let viewWidth = pageWidth - (shown == .side ? threadWidth : 0)
            let fits = max(1, viewWidth - 2 * side)
            let lineLength = min(measure ?? fits, fits)
            let gutter = marginWidth + glossGap
            return Plan(map: shown, glosses: glosses, textWidth: nil, lane: .note, gutter: gutter, leftGutter: gutter,
                        measure: lineLength, textScale: 1, writingWidth: lineLength)
        }
        let glossesFit = glosses && room - glossGutter >= textMin
        let gutter = glossesFit ? glossGutter : 0
        let lineLength = measure
        let threadFits = room - gutter - threadWidth >= (lineLength ?? textMin)
        let shown: ChapterMapMode = map == .side && !threadFits ? .top : map
        let width = shown == .side ? lineLength.map { $0 + gutter + 2 * side } : nil
        let viewWidth = width ?? (pageWidth - (shown == .side ? threadWidth : 0))
        let inset = max(side, lineLength.map { ((viewWidth - gutter - $0) / 2).rounded() } ?? side)
        let writingWidth = max(1, viewWidth - gutter - 2 * inset)
        return Plan(map: shown, glosses: glossesFit, textWidth: width, lane: .off, gutter: gutter, measure: lineLength,
                    writingWidth: writingWidth)
    }
}

// MARK: The chapter map

/// A section of the chapter for the map: NASB's heading where it starts.
struct MapSection: Equatable, Sendable {
    var verse: Int
    var title: String
}

/// One of his highlights for the map: its first verse, its colour's name and its words.
struct MapHighlight: Equatable, Sendable {
    var verse: Int
    var color: String
    var words: String
}

/// What the strip and the thread show of a chapter, worked out once per chapter and change.
struct ChapterMapData: Equatable, Sendable {
    var key = ""
    /// The chapter's last verse.
    var verses = 0
    var sections: [MapSection] = []
    /// His notes starting at each verse.
    var notes: [Int: Int] = [:]
    var highlights: [MapHighlight] = []

    /// Each verse's first highlight colour (the strip's dot).
    var colors: [Int: String] {
        var found: [Int: String] = [:]
        for h in highlights where found[h.verse] == nil { found[h.verse] = h.color }
        return found
    }
}

/// One stop on the thread: a section's first verse and heading, and the words of his highlights in it.
struct ThreadEntry: Equatable, Identifiable, Sendable {
    var section: MapSection
    var highlights: [MapHighlight] = []
    var id: Int { section.verse }
    var height: CGFloat { ChapterMapLayout.headHeight + CGFloat(highlights.count) * ChapterMapLayout.lineHeight }
}

/// A word under the chapter strip: a section's name starting at its tick, or the first or last
/// verse's number (ChapterMapLayout.stripLabels).
struct StripLabel: Equatable, Identifiable, Sendable {
    /// How it's set: a number, another section's name, or the name of the section being read.
    enum Look: Equatable, Sendable { case number, section, current }
    var verse: Int
    var text: String
    /// Its left edge from the strip's, and its width (the current section's may be cut to fit).
    var x: CGFloat
    var width: CGFloat
    var look: Look
    var id: String { look == .number ? "#\(verse)" : "\(verse)" }
}

enum ChapterMapLayout {
    /// The thread's rows: a section's heading, and a highlight's words under it.
    static let headHeight: CGFloat = 20
    static let lineHeight: CGFloat = 17
    static let gap: CGFloat = 6

    /// A verse's place along the map, from 0 at the first verse to `length` at the last, the verses
    /// spread evenly (a click lands on the same verse whatever the chapter's words).
    static func position(of verse: Int, verses: Int, length: CGFloat) -> CGFloat {
        guard verses > 1 else { return 0 }
        let v = min(max(verse, 1), verses)
        return length * CGFloat(v - 1) / CGFloat(verses - 1)
    }

    /// The verse nearest a place along the map (a click, or a drag along it).
    static func verse(at position: CGFloat, verses: Int, length: CGFloat) -> Int {
        guard verses > 1, length > 0 else { return 1 }
        let fraction = min(max(position / length, 0), 1)
        return Int((fraction * CGFloat(verses - 1)).rounded()) + 1
    }

    /// Items wanted at these places down a column, in order, each pushed below the one above it
    /// (and `gap` after it) so none overlaps another.
    static func stack(_ wanted: [CGFloat], heights: [CGFloat], gap: CGFloat) -> [CGFloat] {
        var out: [CGFloat] = []
        var floor = -CGFloat.greatestFiniteMagnitude
        for (y, height) in zip(wanted, heights) {
            let at = max(y, floor)
            out.append(at)
            floor = at + height + gap
        }
        return out
    }

    /// The thread's stops: each section with the words of up to `most` of his highlights in it
    /// (from its first verse to the next section's). A chapter without headings (another Bible's,
    /// or NASB's notes not on this device) has its first verse and every tenth.
    static func entries(_ data: ChapterMapData, most: Int = 2) -> [ThreadEntry] {
        var sections = data.sections.filter { $0.verse >= 1 && $0.verse <= max(data.verses, 1) }
        if sections.isEmpty {
            sections = [MapSection(verse: 1, title: "")] + stride(from: 10, through: data.verses, by: 10).map { MapSection(verse: $0, title: "") }
        } else if sections[0].verse > 1 {
            sections.insert(MapSection(verse: 1, title: ""), at: 0)
        }
        // One stop for each first verse (Psalm 119's stanza and a heading on the same verse).
        var seen = Set<Int>()
        sections = sections.filter { seen.insert($0.verse).inserted }
        return sections.enumerated().map { i, section in
            let next = i + 1 < sections.count ? sections[i + 1].verse : Int.max
            let mine = data.highlights.filter { $0.verse >= section.verse && $0.verse < next }
            return ThreadEntry(section: section, highlights: Array(mine.prefix(most)))
        }
    }

    // MARK: The strip's labels

    /// The strip's narrowest with sections named under it; narrower, only its numbers.
    static let labelsFrom: CGFloat = 150
    /// The least room between two words under the strip.
    static let labelGap: CGFloat = 8

    /// The section being read: the last to start at or before `place`.
    static func section(at place: Int, in sections: [MapSection]) -> MapSection? {
        sections.last { $0.verse <= max(place, 1) }
    }

    /// The words under the strip (docs/redesign.md › Follow-ups built): the section being read
    /// always named, at its tick (cut short only when the strip is narrower than its name); then
    /// the other sections, nearest first, each only where it fits without touching another; then
    /// the last verse's number and the first's, where they still fit (a name at verse 1 marks
    /// where the chapter starts). Each starts at its tick, kept inside the strip. Narrower than
    /// `labelsFrom`, or with no section names (another Bible's page), only the numbers.
    /// `measure` gives a word's width in its look; `inset` is the track's own inset.
    static func stripLabels(sections: [MapSection], verses: Int, width: CGFloat, inset: CGFloat, place: Int,
                            measure: (String, StripLabel.Look) -> CGFloat, gap: CGFloat = labelGap) -> [StripLabel] {
        guard verses > 0, width > 0 else { return [] }
        let length = max(1, width - inset * 2)
        let edge = max(0, inset - 3)
        func tick(_ verse: Int) -> CGFloat { inset + position(of: verse, verses: verses, length: length) }
        let firstWidth = measure("1", .number)
        let first = StripLabel(verse: 1, text: "1", x: edge, width: firstWidth, look: .number)
        var last: StripLabel? = nil
        if verses > 1 {
            let w = measure("\(verses)", .number)
            last = StripLabel(verse: verses, text: "\(verses)", x: max(0, width - edge - w), width: w, look: .number)
        }
        // One name a verse (Psalm 119's stanza and a heading on the same verse), in the chapter.
        var seen = Set<Int>()
        let named = sections.filter {
            !$0.title.trimmingCharacters(in: .whitespaces).isEmpty && $0.verse >= 1 && $0.verse <= verses && seen.insert($0.verse).inserted
        }
        guard width >= labelsFrom, !named.isEmpty else { return [first] + (last.map { [$0] } ?? []) }

        var kept: [StripLabel] = []
        func fits(_ label: StripLabel) -> Bool {
            kept.allSatisfy { label.x + label.width + gap <= $0.x || $0.x + $0.width + gap <= label.x }
        }
        func label(_ section: MapSection, _ look: StripLabel.Look) -> StripLabel {
            let w = min(measure(section.title, look), width)
            return StripLabel(verse: section.verse, text: section.title, x: min(max(tick(section.verse) - 1, 0), width - w), width: w, look: look)
        }
        let here = section(at: place, in: named)
        if let here { kept.append(label(here, .current)) }
        let others = named.filter { $0.verse != here?.verse }
            .sorted { (abs($0.verse - place), $0.verse) < (abs($1.verse - place), $1.verse) }
        for section in others {
            let l = label(section, .section)
            // Another section's name is never cut short: it shows whole or not at all.
            if l.width >= measure(section.title, .section), fits(l) { kept.append(l) }
        }
        if let last, fits(last) { kept.append(last) }
        if fits(first) { kept.append(first) }
        return kept.sorted { $0.x < $1.x }
    }

    /// A highlight's words for the thread, cut to about `limit` letters at a word.
    static func trimmed(_ words: String, limit: Int = 26) -> String {
        let plain = words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard plain.count > limit else { return plain }
        var cut = String(plain.prefix(limit))
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > limit / 2 { cut = String(cut[..<space]) }
        return cut.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }

    /// Whether the stop at `i` ends a sentence: a semicolon before a space, or a full stop (or ! ?)
    /// at the end or before a capital or a quotation mark; not "v. 28" or "i.e. the".
    private static func ends(_ text: String, at i: String.Index) -> Bool {
        let next = text.index(after: i)
        guard next < text.endIndex else { return true }
        guard text[next] == " " else { return false }
        if text[i] == ";" { return true }
        let after = text.index(after: next)
        guard after < text.endIndex else { return true }
        return text[after].isUppercase || "“‘\"'(".contains(text[after])
    }
}

// MARK: Glosses beside the verse

/// The word a verse turns on (docs/redesign.md › The word a verse turns on): the author's rule "D",
/// the word three or more of the seven Greek word-study commentaries discuss, else the passage's
/// key word, else none. A row of library.sqlite3's `verse_words` (server/verse_words.py).
struct VerseKeyWord: Equatable, Sendable {
    /// The Greek word-study commentaries the rule counts (Vincent, Robertson, the Expositor's,
    /// the Cambridge Greek Testament, Alford, Bengel, Meyer).
    static let commentaries = 7
    var verse: Int
    /// Its Strong's number ("G4267").
    var strong: String
    /// The form in the verse ("προέγνω").
    var original: String
    /// Its place among the verse's words (the BSB's; the word study's once GlossReading finds it there).
    var position: Int
    /// The BSB's English for it here ("God foreknew"; empty where another word renders it).
    var english: String
    /// A short lexicon sense ("to know beforehand").
    var gloss: String
    /// Chosen by the commentators (else as the passage's key word), and by how many of them.
    var byCommentators: Bool
    var agree: Int

    /// Why it's the verse's word, for the gloss's tip.
    var why: String {
        let reason = byCommentators
            ? "The word this verse turns on: \(agree) of \(Self.commentaries) word-study commentaries discuss it"
            : "The word this verse turns on: repeated in the verses around it"
        return reason + (gloss.isEmpty ? "" : ". \(original), “\(gloss)”")
    }
}

/// One thing the margin can say about a verse: his notes, a Greek or Hebrew word his notes or
/// highlights pick out, the word the verse turns on, or a line from a commentary. (Its cross
/// references were here from decision 105 until lane Cross refs in the column moved them to the
/// commentary tab, ColumnCrossRefs.swift.)
struct MarginGloss: Equatable, Identifiable, Sendable {
    /// In the order a verse's glosses rank: his own first (his notes, the maps that quote the
    /// verse (VerseMaps), the words they or his highlights pick), then the verse's key word (off
    /// unless he turns it on), then a commentary's line.
    enum Kind: Int, Comparable, Sendable {
        case notes, map, word, keyWord, commentary
        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }
    var verse: Int
    var kind: Kind
    /// "Your notes", the word ("προέγνω"), the commentary's name.
    var title: String
    /// The rows under it: a note's title; the word's English; the commentary's words.
    var lines: [String] = []
    /// His notes it stands for (✎ 2).
    var count = 0
    /// What a click opens: the first note's uid, the word's Strong's number, the commentary's id.
    var target = ""
    /// The word's place in its verse, and whether it's Hebrew.
    var position: Int? = nil
    var hebrew = false
    /// Its tip, where the kind's own isn't enough: why the key word is the verse's; a commentary's
    /// full name.
    var why = ""
    /// A word he chose with the Key word style (W2-09): "Your key word".
    var chosen = false
    var id: String { "\(verse)-\(kind.rawValue)-\(target)" }
    /// The rows its lines take: a commentary's words run to two.
    var rows: Int { kind == .commentary ? min(2, lines.count * 2) : lines.count }
    /// Its name in a folded line ("Barnes · 2 more").
    var short: String {
        switch kind {
        case .notes: "Your notes"
        case .map: "Map · " + (lines.first ?? "")
        case .word, .keyWord: title
        case .commentary: title
        }
    }

    /// The verse's key word as a gloss: "α προέγνω" with its English under it ("God foreknew", else
    /// the lexicon's sense), and no count of notes, so it reads apart from a word his own notes or
    /// highlights pick out. (On one line the English was cut to a few letters in the margin's 140
    /// points.) A click opens its word study.
    static func keyWord(_ word: VerseKeyWord) -> MarginGloss {
        let english = word.english.isEmpty ? word.gloss : word.english
        return MarginGloss(verse: word.verse, kind: .keyWord, title: word.original, lines: english.isEmpty ? [] : [english],
                           target: word.strong, position: word.position, hebrew: word.strong.hasPrefix("H"), why: word.why)
    }
}

/// A verse's gloss: the one shown, and the rest folded into it.
struct VerseGloss: Equatable, Identifiable, Sendable {
    var main: MarginGloss
    var folded: [MarginGloss] = []
    var verse: Int { main.verse }
    var id: String { main.id }
    var sources: Int { 1 + folded.count }
    /// What VoiceOver reads: "Your notes, Not all things are good, Barnes".
    var spoken: String {
        let title = main.title
        let named = main.chosen ? ["Your key word"] : main.kind == .keyWord ? ["Key word"] : []
        // A commentary's gloss says who in full, and that it isn't his (lane w1-frontdoor, S6).
        if main.kind == .commentary {
            let who = main.why.isEmpty ? title : main.why
            return ([who, "a commentary, not your writing"] + main.lines + [foldLine ?? ""]).filter { !$0.isEmpty }.joined(separator: ", ")
        }
        return (named + [title] + main.lines + [foldLine ?? ""]).filter { !$0.isEmpty }.joined(separator: ", ")
    }
    /// "Barnes", "Barnes · 2 more": what's folded in.
    var foldLine: String? {
        guard let first = folded.first else { return nil }
        return folded.count > 1 ? "\(first.short) · \(folded.count - 1) more" : first.short
    }
}

/// A gloss where it goes in the margin: its top (the text view's points), and whether it was pushed
/// past its verse and is a compact row ("8:24 · 2 sources").
struct PlacedGloss: Equatable, Identifiable, Sendable {
    var gloss: VerseGloss
    var y: CGFloat
    var compact: Bool
    var height: CGFloat
    var id: String { gloss.id }
}

/// A gloss pinned at the margin's top as a compact row while its verse is still on screen and
/// the gloss itself has scrolled above the edge (GlossLayout.pinned): its top, the text view's points.
struct PinnedGloss: Equatable, Sendable {
    var gloss: VerseGloss
    var y: CGFloat
    /// How far down from `y` it covers: the row, or the rest of its own gloss below the edge if
    /// that's longer, so the gloss it stands for doesn't show under it.
    var cover: CGFloat = GlossLayout.compactHeight
}

/// The glosses' firm rules: one per verse, the others folded into it; each starts on its verse's
/// first line; none overlaps the one above (it's pushed down), and one pushed past its verse's
/// last line folds into a compact row. Their heights are fixed by their rows (each row one line),
/// so they're placed before they're drawn.
enum GlossLayout {
    static let titleHeight: CGFloat = 17
    static let rowHeight: CGFloat = 15
    static let padding: CGFloat = 3
    static let compactHeight: CGFloat = 20
    static let gap: CGFloat = 10

    static func height(_ gloss: VerseGloss) -> CGFloat {
        padding * 2 + titleHeight + CGFloat(gloss.main.rows) * rowHeight + (gloss.folded.isEmpty ? 0 : rowHeight)
    }

    /// One gloss for each verse: the first by kind (his notes, then his words, cross references, the
    /// verse's key word, a commentary), the rest folded into it in that order. A key word that is
    /// the word his notes or highlights pick in that verse shows once, as his.
    static func fold(_ glosses: [MarginGloss]) -> [VerseGloss] {
        let his = Set(glosses.filter { $0.kind == .word }.map { "\($0.verse)|\(strongKey($0.target))" })
        let kept = glosses.filter { $0.kind != .keyWord || !his.contains("\($0.verse)|\(strongKey($0.target))") }
        let byVerse = Dictionary(grouping: kept.enumerated(), by: { $0.element.verse })
        return byVerse.keys.sorted().compactMap { verse in
            let ranked = (byVerse[verse] ?? []).sorted { ($0.element.kind, $0.offset) < ($1.element.kind, $1.offset) }.map(\.element)
            guard let first = ranked.first else { return nil }
            return VerseGloss(main: first, folded: Array(ranked.dropFirst()))
        }
    }

    /// Each gloss at its verse's first line, or below the one above it (and `gap` after it); a
    /// gloss pushed down so far that its first line would be below its verse's last is a compact row.
    static func place(_ glosses: [VerseGloss], spans: [Int: VerseSpan], gap: CGFloat = gap) -> [PlacedGloss] {
        var placed: [PlacedGloss] = []
        var floor = -CGFloat.greatestFiniteMagnitude
        for gloss in glosses.sorted(by: { $0.verse < $1.verse }) {
            guard let span = spans[gloss.verse] else { continue }
            let y = max(span.top, floor)
            let compact = y > span.top && y + titleHeight > span.bottom
            let tall = compact ? compactHeight : height(gloss)
            placed.append(PlacedGloss(gloss: gloss, y: y, compact: compact, height: tall))
            floor = y + tall + gap
        }
        return placed
    }

    /// A Strong's number as one word, however a table writes it: "G4267", "G04267" and STEP's
    /// "G4267H" (a sense of it) are one.
    static func strongKey(_ strong: String) -> String {
        let s = strong.uppercased()
        guard let letter = s.first, letter == "G" || letter == "H" else { return s }
        let digits = s.dropFirst().prefix(while: \.isNumber)
        return digits.isEmpty ? s : "\(letter)\(Int(digits) ?? 0)"
    }

    /// The key word's place as the word study numbers the verse's words: the word with its Strong's
    /// number nearest the BSB's place for it, else the BSB's place (the two usually agree).
    static func wordPosition(_ word: VerseKeyWord, among words: [ReferenceData.Word]) -> Int {
        let key = strongKey(word.strong)
        let same = words.filter { $0.verse == word.verse && strongKey($0.strong) == key }
        return same.min { abs($0.position - word.position) < abs($1.position - word.position) }?.position ?? word.position
    }

    /// The room kept between a pinned row and the gloss coming up under it.
    static let pinGap: CGFloat = 4

    /// The compact row pinned at the top of the margin (the board's "8:24 · 2 sources ⌃"): when the
    /// text's top edge is at `top` (the text view's points), the gloss whose top has gone above the
    /// edge while its verse still shows at least `least` points below it. Of two (verses sharing the
    /// top line), the later. It sits at the edge, and the next gloss coming up pushes it up and away
    /// as a list's sticky heading is; nil when there's none, or it's pushed out of sight.
    static func pinned(_ placed: [PlacedGloss], spans: [Int: VerseSpan], top: CGFloat, least: CGFloat = 6) -> PinnedGloss? {
        let cut = placed.filter { p in
            guard let span = spans[p.gloss.verse] else { return false }
            return p.y < top && span.bottom - top >= least
        }
        guard let chosen = cut.max(by: { $0.gloss.verse < $1.gloss.verse }) else { return nil }
        var y = top
        if let next = placed.filter({ $0.gloss.verse > chosen.gloss.verse }).map(\.y).min() {
            y = min(y, next - compactHeight - pinGap)
        }
        guard y + compactHeight > top else { return nil }
        return PinnedGloss(gloss: chosen.gloss, y: y, cover: max(compactHeight, chosen.y + chosen.height - y))
    }

    /// Whether the key word of each verse is among the glosses before Reader options says otherwise:
    /// off since 2026-10-16 (the Greek beside nearly every verse confused more than it helped; his
    /// own words' Greek still shows).
    static let keyWordsByDefault = false

    /// The letters a row of short references takes at its narrowest (140 points at the small type;
    /// the margin's column once, the commentary tab's folded band now).
    static let referenceLetters = 20

    /// About how wide a letter of the small semibold type is: the iPad's caption is 12 points, the
    /// Mac's 10.
    #if os(macOS)
    static let referenceLetterWidth: CGFloat = 5.6
    #else
    static let referenceLetterWidth: CGFloat = 6.5
    #endif

    /// The letters a row of references takes in a column `width` points wide (the width it's given,
    /// never measured from the labels), its edge and padding taken off; never fewer than at the
    /// narrowest.
    static func referenceLetters(width: CGFloat, letterWidth: CGFloat = referenceLetterWidth) -> Int {
        max(referenceLetters, Int(((width - 24) / letterWidth).rounded(.down)))
    }

    /// A verse's references in at most `rows` rows of about `letters` letters, " · " between them,
    /// the last ending "+N more" (or "+N" where "more" doesn't fit) for the rest of `total`: as many
    /// labels as fit, strongest first, at least one. Worked out from the labels' letters, never from
    /// a measured view.
    static func referenceRows(_ labels: [String], total: Int, letters: Int = referenceLetters, rows: Int = 2) -> [String] {
        guard !labels.isEmpty else { return [] }
        let total = max(total, labels.count)
        for shown in stride(from: labels.count, through: 1, by: -1) {
            for word in [" more", ""] {
                var tokens = Array(labels.prefix(shown))
                if total > shown { tokens.append("+\(total - shown)" + word) }
                if let flowed = flow(tokens, letters: letters, rows: rows) { return flowed }
                if total <= shown { break }
            }
        }
        // Only with one row allowed: the strongest and the count on it, cut by the row if need be.
        return [labels[0] + (total > 1 ? " · +\(total - 1) more" : "")]
    }

    /// Tokens into rows of at most `letters` letters (one longer than that has a row to itself);
    /// nil when they need more than `rows` rows.
    private static func flow(_ tokens: [String], letters: Int, rows: Int) -> [String]? {
        var out: [String] = []
        for token in tokens {
            if let last = out.last, last.count + 3 + token.count <= letters {
                out[out.count - 1] = last + " · " + token
            } else {
                out.append(token)
            }
            if out.count > rows { return nil }
        }
        return out
    }

    /// A note's line for its gloss: the first line of its typed words, without Markdown's marks.
    static func firstLine(_ body: String) -> String? {
        for raw in body.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while let c = line.first, "#>*-•_".contains(c) { line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            if !line.isEmpty { return line }
        }
        return nil
    }

    /// A commentary's first sentence, at most about `limit` letters (cut at a word, with "…").
    static func sentence(_ text: String, limit: Int = 90) -> String {
        let plain = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var end = plain.endIndex
        var search = plain.startIndex
        while let stop = plain[search...].firstIndex(where: { ".;!?".contains($0) }) {
            let next = plain.index(after: stop)
            if plain.distance(from: plain.startIndex, to: stop) >= 24, Self.ends(plain, at: stop) {
                end = next
                break
            }
            search = next
        }
        let first = String(plain[..<end])
        guard first.count > limit else { return first }
        var cut = String(first.prefix(limit))
        if let space = cut.lastIndex(of: " ") { cut = String(cut[..<space]) }
        return cut.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }

    /// Whether the stop at `i` ends a sentence: a semicolon before a space, or a full stop (or ! ?)
    /// at the end or before a capital or a quotation mark; not "v. 28" or "i.e. the".
    private static func ends(_ text: String, at i: String.Index) -> Bool {
        let next = text.index(after: i)
        guard next < text.endIndex else { return true }
        guard text[next] == " " else { return false }
        if text[i] == ";" { return true }
        let after = text.index(after: next)
        guard after < text.endIndex else { return true }
        return text[after].isUppercase || "“‘\"'(".contains(text[after])
    }
}
