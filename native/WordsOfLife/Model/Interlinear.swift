import Foundation
import Observation

// The Greek and Hebrew with the English (docs/lanes/reverse-interlinear.md), as Logos reads them:
//   - Off.
//   - Original order: each verse's original words under it as chips, in their own order (decision 17).
//   - English order (a reverse interlinear): NASB95 stays as it is, in English order, real text you
//     select, mark, note and write on, and under each English word its original word's rows (the word
//     as written, transliteration, Strong's number, parsing, and others chosen). Words the English
//     supplies have an empty column; one original word rendered by several English words spans them;
//     original words the English doesn't render are bracketed where they fall.
// The words under the English come from nasb_align.sqlite3 (NasbAlignment.swift, decision 94), the
// rows from wordstudy.sqlite3. Nothing here is Scripture: it's the alignment's numbers and the rules
// that turn them into columns, kept apart from the drawing (Views/ReverseInterlinear.swift) so tests
// check them on made-up verses.

/// What Reader options › Greek and Hebrew shows.
enum InterlinearMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    /// The original words under each verse, in their order (the chips, decision 17).
    case original
    /// Under each English word, the original behind it (a reverse interlinear).
    case english

    var id: String { rawValue }
    var name: String {
        switch self {
        case .off: "Off"
        case .original: "Original order"
        case .english: "English order"
        }
    }

    /// What Reader options says about it.
    var about: String {
        switch self {
        case .off: "The text alone."
        case .original: "Each verse’s Greek or Hebrew under it, in its own order."
        case .english: "Under each English word, the Greek or Hebrew word behind it. Words the translators supplied have none; words the English doesn’t render are in brackets. On a narrow page it shows a verse at a time under the text."
        }
    }

    #if DEBUG
    /// A DebugScene step's mode for this run only (`interlinear=english`), so a scratch run never
    /// saves Reader options.
    @MainActor static var debugOverride: InterlinearMode?
    @MainActor static var debugRows: ReverseRows?
    /// `ribbon`: the run shows the ribbon whatever the page's width; `inline` never.
    @MainActor static var debugRibbon: Bool?
    #endif
}

/// What shows under each English word in English order. Logos's rows, as far as the data has
/// them: the word as written (Surface), its transliteration, the dictionary form (Lemma) and its
/// transliteration, STEPBible's gloss, Strong's number, and the parsing, short or in full.
struct ReverseRows: Codable, Hashable, Sendable {
    var original = true
    var translit = true
    var lemma = false
    var lemmaTranslit = false
    var gloss = false
    var strong = true
    var parsing = true
    /// The parsing in full ("aorist active indicative, third person singular"), a line per part,
    /// instead of its short form.
    var expanded = false

    init() {}

    init(original: Bool = true, translit: Bool = true, lemma: Bool = false, lemmaTranslit: Bool = false, gloss: Bool = false,
         strong: Bool = true, parsing: Bool = true, expanded: Bool = false) {
        self.original = original
        self.translit = translit
        self.lemma = lemma
        self.lemmaTranslit = lemmaTranslit
        self.gloss = gloss
        self.strong = strong
        self.parsing = parsing
        self.expanded = expanded
    }

    /// Reads what it can, so options saved by another version still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        original = (try? c.decode(Bool.self, forKey: .original)) ?? true
        translit = (try? c.decode(Bool.self, forKey: .translit)) ?? true
        lemma = (try? c.decode(Bool.self, forKey: .lemma)) ?? false
        lemmaTranslit = (try? c.decode(Bool.self, forKey: .lemmaTranslit)) ?? false
        gloss = (try? c.decode(Bool.self, forKey: .gloss)) ?? false
        strong = (try? c.decode(Bool.self, forKey: .strong)) ?? true
        parsing = (try? c.decode(Bool.self, forKey: .parsing)) ?? true
        expanded = (try? c.decode(Bool.self, forKey: .expanded)) ?? false
    }

    var key: String { [original, translit, lemma, lemmaTranslit, gloss, strong, parsing, expanded].map { $0 ? "1" : "0" }.joined() }
    var isEmpty: Bool { !(original || translit || lemma || lemmaTranslit || gloss || strong || parsing || expanded) }
}

/// One original word of a chapter: its verse and its place there (STEPBible's position).
struct WordKey: Hashable, Sendable, Comparable {
    var verse: Int
    var position: Int
    static func < (a: WordKey, b: WordKey) -> Bool { (a.verse, a.position) < (b.verse, b.position) }
}

/// A chapter's NASB95 words linked to the original words (nasb_align.sqlite3): for each verse whose
/// text is the one the links were made for, each English word's link by its place among the verse's
/// words (NasbWords.words). A verse missing here has no links (no file, or a repaired text).
struct ChapterAlignment: Equatable, Sendable {
    var verses: [Int: [Int: NasbWords.Link]] = [:]

    func link(verse: Int, word: Int) -> NasbWords.Link? { verses[verse]?[word] }

    /// The English words of a verse linked to any of these original positions, in order.
    func words(verse: Int, linkedTo positions: Set<Int>) -> [Int] {
        (verses[verse] ?? [:]).filter { positions.contains($0.value.position) }.map(\.key).sorted()
    }
}


// MARK: English order's columns

/// A verse in English order, as columns: each English word (or run of words rendering one original
/// word) with the original word under it, and the original words the English leaves unrendered,
/// bracketed where they fall.
enum ReverseInterlinear {
    struct Column: Equatable, Sendable {
        /// The verse's English words it spans (their places among NasbWords.words); empty for an
        /// original word the English doesn't render.
        var words: Range<Int>
        /// The original word under it: its position in the verse; nil for words the translators
        /// supplied (italics) or with no original found.
        var position: Int?
        var method: NasbWords.Method?
        /// In italics: the translators supplied it.
        var supplied = false

        /// An original word the English doesn't render, shown in brackets.
        var bracketed: Bool { words.isEmpty }
    }

    /// The columns of one verse. `wordCount`: the verse's English words; `links`: their links;
    /// `supplied`: the English words in italics (never linked, decision 94); `positions`: the
    /// verse's original words in their order. A link to a position the verse hasn't is dropped.
    ///
    /// Runs of English words linked to one original word make one column. An unrendered original
    /// word goes before the column of the next original word the English renders (an article
    /// before its noun: "For [ὁ] God"), else after the column of the one before it.
    static func columns(wordCount: Int, links: [Int: NasbWords.Link], supplied: Set<Int>, positions: [Int]) -> [Column] {
        let known = Set(positions)
        var english: [Column] = []
        var i = 0
        while i < wordCount {
            let link = supplied.contains(i) ? nil : links[i].flatMap { known.contains($0.position) ? $0 : nil }
            var end = i + 1
            if let link {
                while end < wordCount, !supplied.contains(end), let next = links[end], next.position == link.position { end += 1 }
            }
            english.append(Column(words: i..<end, position: link?.position, method: link?.method, supplied: supplied.contains(i)))
            i = end
        }
        let rendered = Set(english.compactMap(\.position))
        let unrendered = positions.filter { !rendered.contains($0) }
        guard !unrendered.isEmpty, !rendered.isEmpty else {
            // Nothing linked (no file for the verse, or a verse the English renders by none of its
            // words): no brackets, which would only be the whole verse in its own order.
            return english
        }
        // Where each unrendered word goes: before the English column at an index, or after the last.
        var before: [Int: [Int]] = [:]
        for p in unrendered {
            if let next = rendered.filter({ $0 > p }).min(), let at = english.firstIndex(where: { $0.position == next }) {
                before[at, default: []].append(p)
            } else if let previous = rendered.filter({ $0 < p }).max(),
                      let at = english.lastIndex(where: { $0.position == previous }) {
                before[at + 1, default: []].append(p)
            }
        }
        var columns: [Column] = []
        for index in 0...english.count {
            for p in (before[index] ?? []).sorted() {
                columns.append(Column(words: 0..<0, position: p, method: nil))
            }
            if index < english.count { columns.append(english[index]) }
        }
        return columns
    }
}

// MARK: Greek text on the page beside the alignment

/// A Greek New Testament on the page or under each verse (SBLGNT, the Statistical Restoration) set
/// beside STEPBible's words, so hovering one lights the other. The texts differ in places (STEPBible
/// keeps variants as words of their own), so a word is matched only to a STEPBible word of the same
/// form, accents and breathings aside, in the same order (their longest common run of forms): words
/// that differ are left unmatched rather than guessed.
enum GreekMatch {
    private static let pattern = try? NSRegularExpression(pattern: "[\\p{L}\\p{M}\\u02BC\\u1FBD\\u1FBF\\u2019'\\u02DA]+")

    /// A word's form for matching: lower case, no accents, breathings, elision marks or the
    /// Statistical Restoration's ˚, final sigma as sigma.
    static func normalized(_ word: String) -> String {
        var out = String.UnicodeScalarView()
        for u in word.decomposedStringWithCanonicalMapping.lowercased().unicodeScalars {
            switch u.properties.generalCategory {
            case .lowercaseLetter, .uppercaseLetter, .otherLetter, .titlecaseLetter:
                out.append(u == "\u{03C2}" ? "\u{03C3}" : u)
            default: continue
            }
        }
        return String(out)
    }

    /// Each Greek word of a text, as UTF-16 ranges, with its form for matching (words with no
    /// letters left out).
    static func tokens(in text: String) -> [(range: NSRange, form: String)] {
        guard let pattern else { return [] }
        let ns = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let form = normalized(ns.substring(with: m.range))
            return form.isEmpty ? nil : (m.range, form)
        }
    }

    /// Which of `a` match which of `b`: the longest common subsequence of equal forms, by index.
    static func align(_ a: [String], _ b: [String]) -> [Int: Int] {
        guard !a.isEmpty, !b.isEmpty else { return [:] }
        let n = a.count, m = b.count
        var table = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var found: [Int: Int] = [:]
        var i = 0, j = 0
        while i < n && j < m {
            if a[i] == b[j] {
                found[i] = j
                i += 1
                j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return found
    }

    /// A Greek verse's words matched to STEPBible's words of the verse: each matched word's range
    /// and the original word's position.
    static func match(text: String, words: [ReferenceData.Word]) -> [(range: NSRange, position: Int)] {
        let tokens = tokens(in: text)
        let forms = words.map { normalized($0.original) }
        return align(tokens.map(\.form), forms).sorted { $0.key < $1.key }.map { (tokens[$0.key].range, words[$0.value].position) }
    }
}

// MARK: Sympathetic highlighting

/// The original word(s) being pointed at, hovered or tapped, in any pane: the chapter's text view
/// lights the English words linked to them, their columns under the English, their chips and the
/// Greek words matched to them; the notes pane's word chips and the ribbon light theirs. One focus
/// for the app, keyed by verse and STEPBible position (Logos's "visual filters" keyed by word
/// number), so every view reads the same thing.
@MainActor @Observable
final class SympatheticFocus {
    static let shared = SympatheticFocus()

    struct Focus: Equatable {
        /// "Romans 8": the chapter the words are in.
        var place: String
        var keys: Set<WordKey>
    }

    private(set) var current: Focus?
    /// Who set it last (a text view, the ribbon), so a view doesn't answer its own change.
    @ObservationIgnored private(set) var source: ObjectIdentifier?

    static let changed = Notification.Name("WordsOfLifeSympatheticFocus")

    func set(_ focus: Focus?, from owner: AnyObject?) {
        let focus = focus?.keys.isEmpty == true ? nil : focus
        guard focus != current else { return }
        current = focus
        source = owner.map(ObjectIdentifier.init)
        NotificationCenter.default.post(name: Self.changed, object: owner)
    }

    /// Whether a word of a chapter is in focus.
    func lights(_ place: String, verse: Int, position: Int) -> Bool {
        guard let current, current.place == place else { return false }
        return current.keys.contains(WordKey(verse: verse, position: position))
    }

    /// Whether a word is in focus, by verse and position alone (a chip shown for the chapter being
    /// read, which doesn't know its chapter's name).
    func lights(verse: Int, position: Int) -> Bool {
        current?.keys.contains(WordKey(verse: verse, position: position)) ?? false
    }
}

// MARK: The chapter's words and links, kept

/// What English order and the highlighting read for a chapter: its original words and its links,
/// loaded once per chapter text (a note's change lays the chapter out again; it doesn't read them
/// again).
struct ChapterOriginals: Sendable {
    var place: String
    var words: [Int: [ReferenceData.Word]]
    var alignment: ChapterAlignment?

    var hebrew: Bool { words.values.first(where: { !$0.isEmpty })?.first?.hebrew ?? false }
}

extension AppModel {
    /// The Greek and Hebrew the reader shows (a DebugScene run's own, which it never saves).
    var interlinearShown: InterlinearMode {
        #if DEBUG
        if let mode = InterlinearMode.debugOverride { return mode }
        #endif
        return readerOptions.interlinearMode
    }

    var reverseRowsShown: ReverseRows {
        #if DEBUG
        if let rows = InterlinearMode.debugRows { return rows }
        #endif
        return readerOptions.reverseRows
    }

    /// English order can be shown: the word data and NASB95's links are here.
    var canShowEnglishOrder: Bool { reference.hasWords && reference.hasNasbLinks }

    /// A page narrower than this shows English order a verse at a time under the text (the
    /// ribbon), as the iPhone and a third of an iPad are: under 440 points the columns leave two or
    /// three words to a line (the Mac's Bible beside a commentary and the notes, about 470 points,
    /// still reads well inline). Chosen by the width the page is offered, never by what it holds.
    nonisolated static let ribbonBelow: CGFloat = 440

    /// Whether this page shows the ribbon instead of rows in the text.
    func showsRibbon(pageWidth: CGFloat) -> Bool {
        guard interlinearShown == .english, surface == nil, !showsOtherBible, canShowEnglishOrder else { return false }
        #if DEBUG
        if let ribbon = InterlinearMode.debugRibbon { return ribbon }
        #endif
        return pageWidth < Self.ribbonBelow
    }

    /// What the layout's key needs besides the saved options (a DebugScene run's mode, the ribbon).
    func interlinearKey(ribbon: Bool) -> String {
        "\(interlinearShown.rawValue)\(ribbon ? "r" : "")\(interlinearShown == .english ? reverseRowsShown.key : "")"
    }

    // MARK: Greek under chosen verses (the author, 2026-10-19: "if I highlight a verse, double fingers on
    // trackpad should give whole greek for it underneath")

    /// The verses of `chapter` showing their Greek or Hebrew underneath, for the layout's key.
    func greekUnderKey(_ chapter: Library.Chapter) -> String {
        (greekUnder["\(chapter.book) \(chapter.chapter)"] ?? []).sorted().map(String.init).joined(separator: ",")
    }

    /// First in the selected verses' menu (a two-finger click on the Mac, the iPad's menu): their
    /// whole Greek or Hebrew under them, in its own order, or put away again. Not while the
    /// interlinear shows every verse's already.
    func greekUnderMenu(for chosen: Selection) -> [WordMenuItem] {
        guard surface == nil, interlinearShown == .off, let chapter, chosen.start >= 1,
              let originals = chapterOriginals(chapter) else { return [] }
        let verses = Set(min(chosen.start, chosen.end)...max(chosen.start, chosen.end)).filter { originals.words[$0]?.isEmpty == false }
        guard !verses.isEmpty else { return [] }
        let place = "\(chapter.book) \(chapter.chapter)"
        let shown = verses.isSubset(of: greekUnder[place] ?? [])
        let language = originals.hebrew ? "Hebrew" : "Greek"
        let which = verses.count == 1 ? "Verse \(verses.first!)" : "Verses \(verses.min()!)–\(verses.max()!)"
        return [WordMenuItem(title: shown ? "Hide \(language) Under \(which)" : "\(language) Under \(which)") { [weak self] in
            guard let self else { return }
            if shown { self.greekUnder[place, default: []].subtract(verses) } else { self.greekUnder[place, default: []].formUnion(verses) }
        }]
    }

    /// The chapter's original words and NASB95's links to them, read once per chapter text.
    func chapterOriginals(_ chapter: Library.Chapter) -> ChapterOriginals? {
        guard reference.hasWords else { return nil }
        let key = "\(chapter.book) \(chapter.chapter)#\(chapter.sha256)"
        if let kept = originalsKept, kept.key == key { return kept.value }
        let words = reference.chapterWords(book: chapter.book, chapter: chapter.chapter)
        var texts: [Int: String] = [:]
        for verse in chapter.verses where !verse.missing { texts[verse.number] = verse.text }
        let value = words.isEmpty ? nil : ChapterOriginals(
            place: "\(chapter.book) \(chapter.chapter)", words: words,
            alignment: reference.nasbChapterLinks(book: chapter.book, chapter: chapter.chapter, texts: texts))
        originalsKept = (key, value)
        return value
    }

    /// The Greek and Hebrew for the reader's layout of NASB95's `chapter`: the chips (original
    /// order), the rows under each word (English order, inline unless `ribbon`), and what lights a
    /// word's partners. Nothing is read when nothing shows them: Off with no Greek text on the page
    /// costs nothing.
    func addOriginals(to extras: inout ChapterExtras, _ chapter: Library.Chapter, ribbon: Bool) {
        let mode = interlinearShown
        let otherPage = otherBible(chapter.book, chapter.chapter)
        // A Greek New Testament under the verses or as the page: its words light with NASB95's.
        let greek = [extras.beside?.verses.values.first, otherPage?.verses.values.first].compactMap { $0 }.contains { OpenLibrary.isGreek($0) }
        let under = greekUnder["\(chapter.book) \(chapter.chapter)"] ?? []
        guard mode != .off || greek || !under.isEmpty, let originals = chapterOriginals(chapter) else { return }
        extras.originals = originals
        switch mode {
        case .off:
            // Only the verses asked for (a two-finger click's Greek Under), as Original order shows every verse's.
            guard !under.isEmpty else { break }
            extras.words = originals.words.filter { under.contains($0.key) }
            extras.rows = readerOptions.rows
        case .original:
            extras.words = originals.words
            extras.rows = readerOptions.rows
        case .english:
            if otherPage != nil || originals.alignment == nil {
                // Another Bible's English isn't NASB95's, and without the links file there's no
                // English order: the verses' words in their own order.
                extras.words = originals.words
                extras.rows = readerOptions.rows
            } else if !ribbon {
                extras.reverseRows = reverseRowsShown
            }
        }
    }

    /// One verse in English order for the ribbon: each column's English words and its original.
    struct RibbonColumn: Identifiable {
        var id: Int
        var english: String
        var word: ReferenceData.Word?
        var method: NasbWords.Method?
        var supplied: Bool
        var bracketed: Bool
    }

    /// Kept per chapter text and verse, so the ribbon's redraws (a hover, reading on) read nothing.
    func ribbonColumns(verse: Int) -> [RibbonColumn] {
        guard let chapter else { return [] }
        let key = "\(chapter.book) \(chapter.chapter)#\(chapter.sha256)#\(verse)"
        if let kept = RibbonKept.columns[key] { return kept }
        guard let originals = chapterOriginals(chapter), let links = originals.alignment?.verses[verse],
              let text = chapter.verses.first(where: { $0.number == verse && !$0.missing })?.text,
              let words = originals.words[verse], !words.isEmpty else { return [] }
        let ranges = NasbWords.words(in: text)
        let italics = reference.nasb(book: chapter.book, chapter: chapter.chapter, hash: chapter.sha256)?.verses[verse]?.italics ?? []
        let supplied = Set(ranges.indices.filter { i in italics.contains { $0.lowerBound <= ranges[i].location && NSMaxRange(ranges[i]) <= $0.upperBound } })
        let byPosition = Dictionary(words.map { ($0.position, $0) }, uniquingKeysWith: { a, _ in a })
        let ns = text as NSString
        let columns = ReverseInterlinear.columns(wordCount: ranges.count, links: links, supplied: supplied, positions: words.map(\.position))
            .enumerated().map { i, column in
                let english = column.bracketed ? "" : column.words.map { ns.substring(with: ranges[$0]) }.joined(separator: " ")
                return RibbonColumn(id: i, english: english, word: column.position.flatMap { byPosition[$0] }, method: column.method,
                                    supplied: column.supplied, bracketed: column.bracketed)
            }
        if RibbonKept.columns.count > 200 { RibbonKept.columns.removeAll() }
        RibbonKept.columns[key] = columns
        return columns
    }
}

@MainActor
private enum RibbonKept {
    static var columns: [String: [AppModel.RibbonColumn]] = [:]
}
