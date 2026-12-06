import Foundation

/// One sentence for the voice (lane read-aloud): the words it is given, where they came from on the
/// page, and the silence after them.
struct SpeechUnit: Hashable, Sendable {
    /// What the voice reads: already made speakable (SpeechScript.speakable).
    var text: String
    /// The Bible verses it comes from (a sentence can run across verses); nil for the chapter's title.
    var verses: ClosedRange<Int>? = nil
    /// A book page's paragraph it comes from (1-based, as `Reading.Page.paragraph(_:)`).
    var paragraph: Int? = nil
    /// Seconds of silence after it: a clause, a sentence, a paragraph, a heading.
    var pause: Double = SpeechScript.Pause.sentence
}

/// Makes the text on a page speakable before the voice sees it (lane read-aloud), so a Bible or any
/// book is read as a person would read it aloud: verse numbers and note marks never reach it (the
/// reader's verses are plain text already; notes and italics are offsets beside them), the chapter
/// is announced, a psalm's title is read and the editors' section headings aren't, references are
/// spoken ("Romans 8, verse 28"), common abbreviations expanded, LORD read as Lord, Greek and Hebrew
/// read from a transliteration, a parenthesis as an aside, and an all-capital opening lowered. It
/// never adds or changes a word of Scripture: it removes marks and spells out.
///
/// Then the text is cut into sentences, each a `SpeechUnit` that remembers its verses or paragraph,
/// so the reader can follow along and a seek lands on a sentence. Numbers stay digits: the voice's
/// own English reading (Phonon's normalizer) says them.
enum SpeechScript {
    /// Bumped whenever the rules change what a voice is given, so cached audio is made again.
    static let version = 2

    enum Pause {
        static let clause = 0.08
        static let sentence = 0.30
        static let paragraph = 0.65
        static let heading = 0.90
    }

    /// A sentence longer than this is cut at its last clause mark before it, so no take runs on.
    static let longest = 280

    // MARK: The Bible

    /// A chapter as the page shows it (any Bible: `AppModel.pageChapter`), with the headings that
    /// come with it. Only `.title` headings (a psalm's title, which is part of the text) are read; a
    /// section heading only begins a new paragraph.
    static func chapter(book: String, chapter: Int, verses: [Library.Verse], headings: [NasbHeading] = []) -> [SpeechUnit] {
        var units = [SpeechUnit(text: announcement(book: book, chapter: chapter), pause: Pause.heading)]
        var titles: [Int: [String]] = [:]
        var breaks = Set<Int>()
        for h in headings {
            switch h.kind {
            case .title: titles[h.verse, default: []].append(h.text)
            case .section, .stanza, .book: if h.at == 0 { breaks.insert(h.verse) }
            }
        }
        // The verses, run together a paragraph at a time, with where each verse's words lie.
        var run = "", spans: [(verse: Int, range: Range<Int>)] = []
        func flush(pause: Double) {
            guard !run.isEmpty else { return }
            for (sentence, range) in sentences(run) {
                let covered = spans.filter { $0.range.overlaps(range) }.map(\.verse)
                let span = covered.isEmpty ? nil : covered.min()!...covered.max()!
                units.append(SpeechUnit(text: sentence.text, verses: span, pause: sentence.pause))
            }
            if !units.isEmpty, units.count > 1 { units[units.count - 1].pause = max(units[units.count - 1].pause, pause) }
            run = ""; spans = []
        }
        for verse in verses where !verse.missing {
            if let lines = titles[verse.number] {
                flush(pause: Pause.paragraph)
                for line in lines {
                    let text = speakableVerse(line)
                    if !text.isEmpty { units.append(SpeechUnit(text: ensureStop(text), verses: verse.number...verse.number, pause: Pause.paragraph)) }
                }
            } else if breaks.contains(verse.number) {
                flush(pause: Pause.paragraph)
            }
            let text = speakableVerse(verse.text)
            guard !text.isEmpty else { continue }
            if !run.isEmpty { run += " " }
            let start = run.utf16.count
            run += text
            spans.append((verse.number, start..<run.utf16.count))
        }
        flush(pause: Pause.paragraph)
        return units
    }

    /// "Psalm 23." / "Genesis, chapter 1." / "Jude." (a book of one chapter).
    static func announcement(book: String, chapter: Int, chapters: Int? = nil) -> String {
        if book == "Psalms" { return "Psalm \(chapter)." }
        let name = spokenBook(book)
        if chapters == 1 || (chapters == nil && oneChapter.contains(book)) { return "\(name)." }
        return "\(name), chapter \(chapter)."
    }

    /// "1 Corinthians" as it's said: "First Corinthians" (a voice reads the digit as "one").
    static func spokenBook(_ name: String) -> String {
        for (digit, word) in [("1 ", "First "), ("2 ", "Second "), ("3 ", "Third ")] where name.hasPrefix(digit) {
            return word + name.dropFirst(2)
        }
        return name
    }

    static let oneChapter: Set<String> = ["Obadiah", "Philemon", "2 John", "3 John", "Jude"]

    // MARK: Books, commentaries, sermons, the vault

    /// A book page from a paragraph on (1-based): its title first when it starts at the top, then each
    /// paragraph's sentences. Pictures and the edition's notes are left out; a commentary's "Verses
    /// 1–3" label is spoken.
    static func page(title: String, paragraphs: [Reading.Paragraph], from first: Int = 1) -> [SpeechUnit] {
        var units: [SpeechUnit] = []
        let start = max(1, first)
        if start == 1, !title.isEmpty, !(paragraphs.first.map { isHeading($0) && sameWords($0.text, title) } ?? false) {
            let text = speakable(title)
            if !text.isEmpty { units.append(SpeechUnit(text: ensureStop(text), paragraph: 1, pause: Pause.heading)) }
        }
        for (i, p) in paragraphs.enumerated() where i + 1 >= start {
            let n = i + 1
            switch p.kind {
            case .picture, .note: continue
            case .heading:
                let text = speakable(p.text, refs: p.refs)
                if !text.isEmpty { units.append(SpeechUnit(text: ensureStop(text), paragraph: n, pause: Pause.heading)) }
            case .label:
                let text = speakable(p.text, refs: p.refs)
                if !text.isEmpty { units.append(SpeechUnit(text: ensureStop(text), paragraph: n, pause: Pause.sentence)) }
            case .text, .quote, .item, .verse:
                let text = lowerOpening(speakable(p.text, refs: p.refs))
                let parts = sentences(text)
                for (k, part) in parts.enumerated() {
                    let last = k == parts.count - 1
                    units.append(SpeechUnit(text: part.0.text, paragraph: n, pause: last ? Pause.paragraph : part.0.pause))
                }
            }
        }
        return units
    }

    private static func isHeading(_ p: Reading.Paragraph) -> Bool {
        if case .heading = p.kind { return true }
        return false
    }

    private static func sameWords(_ a: String, _ b: String) -> Bool {
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        return key(a) == key(b)
    }

    // MARK: Sentences

    struct Sentence: Equatable {
        var text: String
        var pause: Double
    }

    private static let sentenceEnd = try! NSRegularExpression(pattern: #"[.!?…]+["'”’)\]]*(?=\s|$)"#)

    /// The text cut into sentences, each with its UTF-16 range in `text` (for the verses it covers).
    /// A full stop after a single capital ("J. C. Ryle") ends nothing; a sentence longer than
    /// `longest` is cut at its last semicolon, colon or comma before that.
    static func sentences(_ text: String) -> [(Sentence, Range<Int>)] {
        let ns = text as NSString
        var cuts: [Int] = []
        for m in sentenceEnd.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let end = m.range.location + m.range.length
            // An initial: one capital letter before the stop, after a space or the start.
            if m.range.length == 1, ns.substring(with: m.range) == ".", m.range.location >= 1 {
                let before = ns.substring(with: NSRange(location: m.range.location - 1, length: 1))
                let gap = m.range.location >= 2 ? ns.substring(with: NSRange(location: m.range.location - 2, length: 1)) : " "
                if before.uppercased() == before, before.lowercased() != before, gap.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            }
            cuts.append(end)
        }
        if cuts.last != ns.length { cuts.append(ns.length) }
        var out: [(Sentence, Range<Int>)] = []
        var from = 0
        for cut in cuts where cut > from {
            for piece in clauses(ns, from..<cut) {
                let raw = ns.substring(with: NSRange(location: piece.range.lowerBound, length: piece.range.count))
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                out.append((Sentence(text: trimmed, pause: piece.last ? Pause.sentence : Pause.clause), piece.range))
            }
            from = cut
        }
        return out
    }

    /// A long sentence cut at clause marks, each piece at most `longest` (UTF-16) where it can be.
    private static func clauses(_ ns: NSString, _ range: Range<Int>) -> [(range: Range<Int>, last: Bool)] {
        var pieces: [(range: Range<Int>, last: Bool)] = []
        var start = range.lowerBound
        while range.upperBound - start > longest {
            let window = NSRange(location: start, length: longest)
            var cut: Int?
            for mark in ["; ", ": ", ", "] {
                let r = ns.range(of: mark, options: .backwards, range: window)
                if r.location != NSNotFound, r.location - start > longest / 3 { cut = r.location + 1; break }
            }
            guard let at = cut else { break }
            pieces.append((start..<at, false))
            start = at
        }
        pieces.append((start..<range.upperBound, true))
        return pieces
    }

    private static func ensureStop(_ text: String) -> String {
        guard let last = text.last else { return text }
        return ".!?…:".contains(last) ? text : text + "."
    }

    // MARK: Making text speakable

    /// The rules, in order. `refs`: the page's own links (`Reading.Paragraph.refs`, UTF-16 ranges in
    /// `text`), spoken in place of the reference as written.
    static func speakable(_ text: String, refs: [Reading.Link] = []) -> String {
        var t = text
        // References first, while their ranges still point at the words.
        for link in refs.sorted(by: { $0.range.location > $1.range.location }) {
            guard let r = Range(link.range, in: t) else { continue }
            t.replaceSubrange(r, with: spoken(link.passage))
        }
        t = sub(t, #"\[(?:\d{1,3}|[a-z])\]|[*†‡¶§]"#, "")
        t = verseWords(t)
        // A bare "8:28" is a reference; a clock time ("5:30 a.m.", "6:05") is not.
        t = sub(t, #"(?<![\w:])(\d{1,3}):([1-9]\d{0,2})(?:\s?[-–]\s?(\d{1,3}))?(?![\d:])(?!\s*(?:[aApP]\.?\s?[mM]\b|o['’]clock))"#) { g in
            "chapter \(g[1]), " + (g[3].isEmpty ? "verse \(g[2])" : "verses \(g[2]) to \(g[3])")
        }
        t = lordAndGod(t)
        for (pattern, words) in abbreviations { t = sub(t, pattern, words) }
        t = romanNumbers(t)
        t = originals(t)
        t = sub(t, #"\s*\(([^()]*)\)"#, ", $1,")
        t = sub(t, #"\s*\[([^\[\]]*)\]"#, ", $1,")
        t = sub(t, #",\s*([,.;:!?])"#, "$1")
        t = sub(t, #"^\s*,\s*"#, "")
        t = sub(t, #"\s+"#, " ")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A verse's words, made speakable without changing one: brackets round supplied words or a
    /// variant go and their words stay ("darkness [was] on" → "darkness was on"), an in-text verse label
    /// ("(22:43)") goes, a quotation set in capitals is read as words ("MAN SHALL NOT LIVE" → "Man Shall
    /// Not Live"), LORD as Lord. None of the prose rules (asides, note marks, bare references) run here.
    static func speakableVerse(_ text: String) -> String {
        var t = sub(text, #"\s*\(\d{1,3}:\d{1,3}\)"#, "")
        t = sub(t, #"[\[\]]"#, "")
        t = lowerShouting(t)
        t = lordAndGod(t)
        t = originals(t)
        t = sub(t, #"\s+"#, " ")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// LORD, LORD'S, LORDS; GOD likewise (NASB's small capitals stored as capitals).
    static func lordAndGod(_ text: String) -> String {
        var t = sub(text, #"\bLORD(['’]?)S\b"#, "Lord$1s")
        t = sub(t, #"\bLORD\b"#, "Lord")
        t = sub(t, #"\bGOD(['’]?)S\b"#, "God$1s")
        return sub(t, #"\bGOD\b"#, "God")
    }

    /// Two or more words in capitals in a row (an Old Testament quotation, "I AM WHO I AM", "KING OF
    /// KINGS") read as words, each capitalised; "I" stays "I".
    static func lowerShouting(_ text: String) -> String {
        sub(text, #"\b[A-Z][A-Z'’]*(?:[ ,;:—-]+[A-Z][A-Z'’]*)+\b"#) { g in
            sub(g[0], #"[A-Z][A-Z'’]*"#) { w in w[0] == "I" ? "I" : String(w[0].prefix(1)) + w[0].dropFirst().lowercased() }
        }
    }

    /// "Romans 8, verse 28", "Romans 8, verses 28 to 30", "Romans 8, verse 38, to 9, verse 2",
    /// "Romans 8 to 9", "Jude, verse 3".
    static func spoken(_ ref: PassageRef) -> String {
        let book = ref.book == "Psalms" && ref.endChapter == nil ? "Psalm" : spokenBook(ref.book)
        let one = oneChapter.contains(ref.book)
        if let verse = ref.verse {
            let head = one ? "\(book), verse" : "\(book) \(ref.chapter), verse"
            if let endChapter = ref.endChapter {
                return "\(book) \(ref.chapter), verse \(verse), to \(endChapter)" + (ref.endVerse.map { ", verse \($0)" } ?? "")
            }
            if let end = ref.endVerse { return (one ? "\(book), verses" : "\(book) \(ref.chapter), verses") + " \(verse) to \(end)" }
            return "\(head) \(verse)"
        }
        if let endChapter = ref.endChapter { return "\(book) \(ref.chapter) to \(endChapter)" }
        return one ? book : "\(book) \(ref.chapter)"
    }

    /// "v. 5" → "verse 5", "vv. 5–7" → "verses 5 to 7", "ver. 5", "vs. 5".
    private static func verseWords(_ text: String) -> String {
        var t = sub(text, #"\b(?:vv|vss)\.\s?(\d{1,3})\s?[-–]\s?(\d{1,3})"#, "verses $1 to $2")
        t = sub(t, #"\b(?:vv|vss)\.\s?(\d{1,3})"#, "verses $1")
        t = sub(t, #"\b(?:v|ver|vs)\.\s?(\d{1,3})\s?[-–]\s?(\d{1,3})"#, "verses $1 to $2")
        t = sub(t, #"\b(?:v|ver|vs)\.\s?(\d{1,3})"#, "verse $1")
        return t
    }

    /// Spelled out where an English voice would stumble or say the letters.
    static let abbreviations: [(String, String)] = [
        (#"\bcf\.\s?"#, "compare "), (#"\bCf\.\s?"#, "Compare "),
        (#"\be\.\s?g\.,?\s?"#, "for example, "), (#"\bE\.\s?g\.,?\s?"#, "For example, "),
        (#"\bi\.\s?e\.,?\s?"#, "that is, "), (#"\bI\.\s?e\.,?\s?"#, "That is, "),
        (#"\betc\.(?=\s+[a-z])"#, "et cetera"), (#"\betc\."#, "et cetera."),
        (#"\bviz\.,?\s?"#, "namely, "), (#"\bibid\."#, "in the same place."),
        (#"\bchs\.\s?"#, "chapters "), (#"\bch\.\s?"#, "chapter "), (#"\bChap\.\s?"#, "Chapter "),
        (#"\bpp\.\s?(?=\d)"#, "pages "), (#"\bp\.\s?(?=\d)"#, "page "),
        (#"\bvols?\.\s?(?=\d)"#, "volume "), (#"\bVol\.\s?(?=\d)"#, "Volume "),
        (#"(?<=\d)\s?ff\."#, " and following"), (#"(?<=\d)f\.(?=\s|$)"#, " and following"),
        (#"\bSt\.\s?(?=[A-Z])"#, "Saint "), (#"\bMr\.\s?"#, "Mister "), (#"\bMrs\.\s?"#, "Missus "), (#"\bDr\.\s?(?=[A-Z])"#, "Doctor "),
        (#"\bA\.\s?D\.(?=\s+[a-z])"#, "A D"), (#"\bA\.\s?D\."#, "A D."), (#"\bB\.\s?C\.(?=\s+[a-z])"#, "B C"), (#"\bB\.\s?C\."#, "B C."),
        (#"\bLXX\b"#, "the Septuagint"), (#"\bNT\b"#, "New Testament"), (#"\bOT\b"#, "Old Testament"),
        (#"\blit\.\s?"#, "literally "), (#"\bLit\.\s?"#, "Literally "), (#"\bGr\.\s?"#, "Greek "),
        (#"&"#, " and "),
    ]

    /// A Roman number after Book, Chapter, Part… ("Book II" → "Book 2"), which a voice reads as letters.
    private static func romanNumbers(_ text: String) -> String {
        sub(text, #"\b(Book|Chapter|Part|Section|Volume|Psalm|Lecture|Sermon|Article|Question)\s+([IVXLC]{1,7})\b"#) { g in
            guard let n = roman(g[2]) else { return g[0] }
            return "\(g[1]) \(n)"
        }
    }

    static func roman(_ s: String) -> Int? {
        let values: [Character: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100]
        var total = 0, previous = 0
        for ch in s.reversed() {
            guard let v = values[ch] else { return nil }
            if v < previous { total -= v } else { total += v; previous = v }
        }
        return total > 0 ? total : nil
    }

    /// "ONE of the sweetest" → "One of the sweetest": a paragraph's all-capital opening (Spurgeon's
    /// sermons) read as words, not letters. Short ones (an acronym, "I") stay.
    static func lowerOpening(_ text: String) -> String {
        // "III. Then…" (a sermon's head): "Third, then…"; an all-capital first word before words in
        // lower case ("ONE of the") lowered; Roman numerals and acronyms ("ESV renders") left alone.
        var t = sub(text, #"^([IVXLC]{1,7})\.\s+"#) { g in
            guard let n = roman(g[1]), ordinals.indices.contains(n) else { return g[0] }
            return ordinals[n] + ", "
        }
        t = sub(t, #"^([A-Z])([A-Z]{2,})\b(?=\s+[a-z])"#) { g in
            let word = g[1] + g[2]
            if acronyms.contains(word) || word.allSatisfy({ "IVXLC".contains($0) }) { return word }
            return g[1] + g[2].lowercased()
        }
        return t
    }

    static let ordinals = ["", "First", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh", "Eighth", "Ninth", "Tenth",
                           "Eleventh", "Twelfth", "Thirteenth", "Fourteenth", "Fifteenth", "Sixteenth", "Seventeenth",
                           "Eighteenth", "Nineteenth", "Twentieth"]
    static let acronyms: Set<String> = ["ESV", "NASB", "KJV", "NKJV", "NIV", "RSV", "NRSV", "ASV", "BSB", "CSB", "NET", "WEB",
                                        "LXX", "NT", "OT", "MSS", "MS", "USA", "BCE", "CE"]

    // MARK: Greek and Hebrew

    /// Greek and Hebrew words read from a transliteration (an English voice spells the letters out
    /// otherwise: the bake-off's "pi alpha nu tau alpha"). Lane Pronunciation refines these.
    static func originals(_ text: String) -> String {
        var t = sub(text, #"[\x{0370}-\x{03FF}\x{1F00}-\x{1FFF}][\x{0300}-\x{036F}\x{0370}-\x{03FF}\x{1F00}-\x{1FFF}]*"#) { g in greek(g[0]) }
        t = sub(t, #"[\x{0590}-\x{05FF}\x{FB1D}-\x{FB4F}]+"#) { g in hebrew(g[0]) }
        return t
    }

    static func greek(_ word: String) -> String {
        let decomposed = word.decomposedStringWithCanonicalMapping
        let rough = decomposed.unicodeScalars.prefix(4).contains { $0.value == 0x0314 }
        var letters = String(String.UnicodeScalarView(decomposed.unicodeScalars.filter { !(0x0300...0x036F).contains($0.value) })).lowercased()
        for (pair, sound) in [("γγ", "ng"), ("γκ", "nk"), ("γξ", "nx"), ("γχ", "nch"), ("ου", "ou"), ("αυ", "au"), ("ευ", "eu"), ("ηυ", "eu"), ("υι", "ui")] {
            letters = letters.replacingOccurrences(of: pair, with: sound)
        }
        let map: [Character: String] = [
            "α": "a", "β": "b", "γ": "g", "δ": "d", "ε": "e", "ζ": "z", "η": "ay", "θ": "th", "ι": "i",
            "κ": "k", "λ": "l", "μ": "m", "ν": "n", "ξ": "x", "ο": "o", "π": "p", "ρ": "r", "σ": "s",
            "ς": "s", "τ": "t", "υ": "u", "φ": "ph", "χ": "ch", "ψ": "ps", "ω": "o", "ϊ": "i", "ϋ": "u",
        ]
        var out = String(letters.map { map[$0] ?? String($0) }.joined())
        if rough { out = (out.first.map { "aeiou".contains($0) } ?? false) ? "h" + out : out.replacingOccurrences(of: "^r", with: "rh", options: .regularExpression) }
        return out
    }

    static func hebrew(_ word: String) -> String {
        let scalars = Array(word.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !(0x0591...0x05AF).contains($0.value) && $0.value != 0x05BD && $0.value != 0x05C0 && $0.value != 0x05C3 })
        var out = ""
        var i = 0
        func has(_ v: UInt32, after index: Int) -> Bool {
            var j = index + 1
            while j < scalars.count, (0x05B0...0x05C7).contains(scalars[j].value) { if scalars[j].value == v { return true }; j += 1 }
            return false
        }
        while i < scalars.count {
            let v = scalars[i].value
            let dagesh = has(0x05BC, after: i)
            switch v {
            case 0x05D0, 0x05E2: break  // aleph, ayin: carried by their vowel
            case 0x05D1: out += dagesh ? "b" : "v"
            case 0x05D2: out += "g"
            case 0x05D3: out += "d"
            case 0x05D4: out += "h"
            case 0x05D5:
                if has(0x05B9, after: i) { out += "o" } else if dagesh && !(out.last.map { "aeiou".contains($0) } ?? false) && i > 0 { out += "u" } else { out += "v" }
            case 0x05D6: out += "z"
            case 0x05D7: out += "ch"
            case 0x05D8, 0x05EA: out += "t"
            case 0x05D9: out += "y"
            case 0x05DA, 0x05DB: out += dagesh ? "k" : "kh"
            case 0x05DC: out += "l"
            case 0x05DD, 0x05DE: out += "m"
            case 0x05DF, 0x05E0: out += "n"
            case 0x05E1: out += "s"
            case 0x05E3, 0x05E4: out += dagesh ? "p" : "f"
            case 0x05E5, 0x05E6: out += "ts"
            case 0x05E7: out += "q"
            case 0x05E8: out += "r"
            case 0x05E9: out += has(0x05C2, after: i) ? "s" : "sh"
            case 0x05B7, 0x05B8, 0x05B2: out += "a"
            case 0x05B6, 0x05B5, 0x05B1: out += "e"
            case 0x05B4: out += "i"
            case 0x05B9, 0x05BA, 0x05B3: if !out.hasSuffix("o") { out += "o" }
            case 0x05BB: out += "u"
            default: break  // sheva, dagesh, shin and sin dots, maqaf
            }
            if v == 0x05BE { out += "-" }
            i += 1
        }
        return out.isEmpty ? word : out
    }

    // MARK: Regular expressions

    private static var cache: [String: NSRegularExpression] = [:]
    private static let lock = NSLock()

    private static func regex(_ pattern: String) -> NSRegularExpression {
        lock.lock(); defer { lock.unlock() }
        if let r = cache[pattern] { return r }
        let r = try! NSRegularExpression(pattern: pattern)
        cache[pattern] = r
        return r
    }

    private static func sub(_ text: String, _ pattern: String, _ template: String) -> String {
        let ns = text as NSString
        return regex(pattern).stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }

    private static func sub(_ text: String, _ pattern: String, _ make: ([String]) -> String) -> String {
        let ns = text as NSString
        let matches = regex(pattern).matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var out = "", last = 0
        for m in matches {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups = (0..<m.numberOfRanges).map { i in m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
            out += make(groups)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}
