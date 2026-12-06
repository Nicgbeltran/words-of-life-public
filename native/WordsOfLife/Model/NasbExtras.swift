import Foundation

/// NASB's translators' notes ("Lit hour"), its italics (words the translators supplied), section
/// headings, psalm titles, Psalm 119's stanzas and the Psalter's five books, for the reader. Read
/// from `nasb95-notes.sqlite3`, which the web app's `scripts/nasb95_ebook.py notes` builds from
/// the author's own NASB 1995 e-book (README › Read and study). Offsets count the verse text's UTF-16
/// units, as anchors do (no verse has a character outside the BMP, so they're the web app's too).
/// A chapter's are given only while the library holds the very text they were read against.
struct NasbNote: Hashable {
    var offset: Int
    var letter: String
    var text: String
}

struct NasbHeading: Hashable {
    enum Kind: String { case title, section, stanza, book }
    var verse: Int
    /// Where in the verse's text: 0 before it, more where NASB begins a section mid-verse (Genesis 35:22).
    var at: Int
    var kind: Kind
    var text: String
    var italics: [Range<Int>] = []
    var notes: [NasbNote] = []
}

struct NasbVerse: Hashable {
    var italics: [Range<Int>] = []
    var notes: [NasbNote] = []
}

struct NasbChapter {
    var verses: [Int: NasbVerse] = [:]
    var headings: [NasbHeading] = []
    /// Where each line of poetry begins in a verse's text, as NASB's e-book sets it (0: the verse begins
    /// a line of its own); a verse with none is prose. Layout only, read whatever the Notes switch says,
    /// so the page never moves when notes are turned on or off (lane Data honest).
    var lines: [Int: [Int]] = [:]

    func isPoetry(_ verse: Int) -> Bool { lines[verse]?.contains(0) ?? false }
}

enum NasbPieces {
    enum Piece: Equatable {
        case text(Range<Int>, italic: Bool)
        case note(NasbNote)
        case heading(NasbHeading)
        /// A line of poetry begins here (before any footnote letter at the same place).
        case line
    }

    /// A verse's text (its UTF-16 length) as runs of plain and italic text, with each footnote
    /// letter and each mid-verse heading placed before the word it stands at. The text runs
    /// together cover the whole verse, so its offsets stay exact.
    static func pieces(length: Int, italics: [Range<Int>], notes: [NasbNote], headings: [NasbHeading] = [], lines: [Int] = []) -> [Piece] {
        var cuts: Set<Int> = [0, length]
        let breaks = Set(lines.filter { $0 > 0 && $0 < length })
        cuts.formUnion(breaks)
        for r in italics {
            if r.lowerBound > 0 && r.lowerBound < length { cuts.insert(r.lowerBound) }
            if r.upperBound > 0 && r.upperBound < length { cuts.insert(r.upperBound) }
        }
        for n in notes where n.offset > 0 && n.offset < length { cuts.insert(n.offset) }
        for h in headings where h.at > 0 && h.at < length { cuts.insert(h.at) }
        let points = cuts.sorted()
        var out: [Piece] = []
        for (i, at) in points.enumerated() {
            for h in headings where h.at == at && at > 0 { out.append(.heading(h)) }
            if breaks.contains(at) { out.append(.line) }
            for n in notes where min(n.offset, length) == at { out.append(.note(n)) }
            guard i + 1 < points.count else { break }
            let next = points[i + 1]
            out.append(.text(at..<next, italic: italics.contains { $0.lowerBound <= at && next <= $0.upperBound }))
        }
        return out
    }

    static let abbreviations: [(pattern: String, meaning: String)] = [
        (#"\bLit\b"#, "Lit = literally"), (#"^Or\b|; Or\b|\. Or\b"#, "Or = another possible translation"),
        (#"\bGr\b"#, "Gr = Greek"), (#"\bHeb\b"#, "Heb = Hebrew"), (#"\bAram\b"#, "Aram = Aramaic"),
        (#"(?i)\bI\.e\."#, "i.e. = that is"), (#"\bmss?\b"#, "ms(s) = manuscript(s)"),
        (#"\bM\.T\."#, "M.T. = the Masoretic (Hebrew) Text"), (#"\bDSS\b"#, "DSS = Dead Sea Scrolls"),
        (#"\bv\b|\bvv\b"#, "v = verse"), (#"\b[Cc]h\b"#, "ch = chapter"), (#"\b[Cc]f\b"#, "cf. = compare"),
    ]

    /// What NASB's note abbreviations stand for, for the ones a note uses.
    static func meanings(_ note: String) -> [String] {
        abbreviations.filter { note.range(of: $0.pattern, options: .regularExpression) != nil }.map(\.meaning)
    }
}
