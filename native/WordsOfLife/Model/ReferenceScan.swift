import Foundation

/// References in prose as Logos and RefTagger find them (docs/lanes/passage-links.md), Swift only:
/// `References.parse` and `References.inText` (and the web app's TypeScript and Python parsers,
/// which share tests/reference-cases.json with them) are unchanged, and this builds on them.
///
/// Beyond `inText` it reads:
/// - verse suffixes: "Rom 8:28a", "3:16ff" (the verse is the passage; the suffix stays in the link);
/// - ranges with -, --, –, — (also across chapters: "3:16–4:2");
/// - continuations carrying the book ("; 4:5") and the chapter (", 8", "and 9", "or 9", "& 9"),
///   with an optional "cf."/"cp." and "v."/"vv."/"vs." between ("Rom 8:28; cf. v. 30");
/// - a version after a reference ("John 3:16 ESV", "Romans 8:4 (NASB95)"), which applies to it;
/// - single-chapter books reading the number as a verse ("Jude 3", "Phlm 6"), always;
/// - relative references against a context (`.relative`): "v. 5", "vv. 3–5", "ver. 5", "verse 5",
///   "verses 3-5", "ch. 4", "chapter 4" and a bare "12:3", resolved by the last reference earlier
///   in the same paragraph, else the surface's own passage (a commentary on John 3: "v. 5" is John 3:5);
/// - chapters alone ("Romans 8", "Ps 23; 24"), only with `.chapters`: lists, topic entries and notes
///   the author types, where a false one is unlikely; never in general prose by default.
/// A chapter the book hasn't (over 150 for the Psalms, 155 at most anywhere) is never a reference.
extension References {
    struct ScanOptions: OptionSet, Hashable, Sendable {
        let rawValue: Int
        init(rawValue: Int) { self.rawValue = rawValue }
        /// "Romans 8", "Ps 23": a book and a chapter alone.
        static let chapters = ScanOptions(rawValue: 1 << 0)
        /// "v. 5", "ch. 4", a bare "12:3": against the context.
        static let relative = ScanOptions(rawValue: 1 << 1)
        /// "ESV", "(NIV)" after a reference.
        static let versions = ScanOptions(rawValue: 1 << 2)
        /// Prose in general: relative references and versions, no chapters alone.
        static let prose: ScanOptions = [.relative, .versions]
        /// Lists of references, topic entries, notes typed by the author: chapters alone too.
        static let lists: ScanOptions = [.chapters, .relative, .versions]
    }

    struct Found: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            /// A book and its numbers ("Rom 8:28").
            case full
            /// Carried on from the reference before ("; 9:4", ", 30", "and 9").
            case continued
            /// Read against the context ("v. 5", "ch. 4", "12:3").
            case relative
        }
        /// The words linked, in UTF-16 units of the text scanned.
        var range: NSRange
        var passage: PassageRef
        var kind: Kind
        /// The version named after it ("ESV"), as written, upper case.
        var version: String? = nil
        /// "a"…"z", "f" or "ff" written after a verse.
        var suffix: String? = nil
    }

    /// Abbreviations RefTagger reads that shared/book-aliases.json hasn't (kept in Swift so the
    /// web app's parsers stay as they are).
    static let extraAliases: [String: String] = [
        "jno": "John", "phile": "Philemon", "sgs": "Song of Solomon", "songofsol": "Song of Solomon",
    ]

    /// Versions a reference may name after it. The preview shows that version when the library has it.
    static let versionNames: Set<String> = [
        "NASB95", "NASB", "NASB1995", "NASB20", "LSB", "ESV", "NIV", "NIV84", "NIV2011", "KJV", "AV", "NKJV", "BSB", "NLT",
        "CSB", "HCSB", "RSV", "NRSV", "NRSVUE", "ASV", "WEB", "YLT", "LXX", "NET", "AMP", "MSG", "GNT", "LEB", "DRA",
        "DRB", "GNV", "JPS", "VUL", "VULGATE", "BRENTON", "ERV", "RV", "NABRE", "NJB", "JB", "TLB", "NCV", "CEV", "ISV",
    ]

    /// A book by a name as written in prose: any name `findBook` takes (full names, aliases, a
    /// prefix of three letters or more) or one of `extraAliases`; with `strict`, the full name or
    /// an alias only (chapters alone: "Rom 8", never "Roma 8" or "The 8").
    static func scanBook(_ name: String, in books: [(name: String, chapters: Int)], strict: Bool) -> (name: String, chapters: Int)? {
        let wanted = key(name)
        if let extra = extraAliases[wanted] { return books.first { $0.name == extra } }
        if strict {
            if let book = books.first(where: { key($0.name) == wanted || ($0.name == "Psalms" && wanted == "psalm") }) { return book }
            return aliases[wanted].flatMap { alias in books.first { $0.name == alias } }
        }
        return findBook(name, in: books)
    }

    /// Every reference in `text`, in order, none overlapping. `context` is the surface's own passage
    /// (the verses a commentary entry is on, a sermon's text), for relative references.
    static func scan(_ text: String, books: [(name: String, chapters: Int)], context: PassageRef? = nil,
                     options: ScanOptions = .prose) -> [Found] {
        var scanner = ReferenceScanner(text: text, books: books, context: context, options: options)
        return scanner.run()
    }
}

/// The scanner behind `References.scan`: a cursor over the text's UTF-16 units, so every range it
/// gives is the one NSString, NSAttributedString and TextKit use.
private struct ReferenceScanner {
    let u: [UInt16]
    let text: String
    let books: [(name: String, chapters: Int)]
    let surface: PassageRef?
    let options: References.ScanOptions
    /// The last reference in the paragraph so far, else the surface's passage.
    var context: PassageRef?
    var found: [References.Found] = []

    init(text: String, books: [(name: String, chapters: Int)], context: PassageRef?, options: References.ScanOptions) {
        self.text = text
        u = Array(text.utf16)
        self.books = books
        surface = context
        self.context = context
        self.options = options
    }

    // MARK: Characters

    func at(_ i: Int) -> UInt16? { i >= 0 && i < u.count ? u[i] : nil }
    static func isDigit(_ c: UInt16?) -> Bool { c.map { $0 >= 0x30 && $0 <= 0x39 } ?? false }
    static func isUpper(_ c: UInt16?) -> Bool { c.map { $0 >= 0x41 && $0 <= 0x5A } ?? false }
    static func isLower(_ c: UInt16?) -> Bool { c.map { $0 >= 0x61 && $0 <= 0x7A } ?? false }
    static func isLetter(_ c: UInt16?) -> Bool {
        guard let c else { return false }
        if isUpper(c) || isLower(c) { return true }
        if c < 0x80 { return false }
        if c >= 0xD800 && c <= 0xDFFF { return true }  // a surrogate: part of a word
        return Unicode.Scalar(c).map { CharacterSet.letters.contains($0) } ?? false
    }
    static func isWordChar(_ c: UInt16?) -> Bool { isLetter(c) || isDigit(c) }
    /// A space inside a line (a line break ends a paragraph).
    static func isSpace(_ c: UInt16?) -> Bool {
        guard let c else { return false }
        return c == 0x20 || c == 0x09 || c == 0xA0 || c == 0x2009 || c == 0x202F || c == 0x2002 || c == 0x2003
    }
    static func isNewline(_ c: UInt16) -> Bool { c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029 }
    /// - -- – — ‒ − ‐ ‑
    static func dashLength(_ u: [UInt16], _ i: Int) -> Int {
        guard i < u.count else { return 0 }
        switch u[i] {
        case 0x2D: return i + 1 < u.count && u[i + 1] == 0x2D ? 2 : 1
        case 0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2212: return 1
        default: return 0
        }
    }

    func skipSpaces(_ i: Int) -> Int {
        var j = i
        while Self.isSpace(at(j)) { j += 1 }
        return j
    }

    func string(_ from: Int, _ to: Int) -> String {
        String(utf16CodeUnits: Array(u[from..<to]), count: to - from)
    }

    /// 1 to 3 digits, not part of a longer number: its value and end.
    func number(_ i: Int) -> (value: Int, end: Int)? {
        var j = i, value = 0
        while Self.isDigit(at(j)), j - i < 4 {
            value = value * 10 + Int(u[j] - 0x30)
            j += 1
        }
        guard j > i, j - i <= 3, value > 0 else { return nil }
        return (value, j)
    }

    /// Whether `word` (lowercase ASCII) is at `i`, matched without case, as a whole word.
    func word(_ word: String, at i: Int, caseless: Bool = true) -> Int? {
        let w = Array(word.utf16)
        guard i + w.count <= u.count else { return nil }
        for (k, c) in w.enumerated() {
            var d = u[i + k]
            if caseless, Self.isUpper(d) { d += 0x20 }
            if d != c { return nil }
        }
        if Self.isLetter(at(i + w.count)) { return nil }
        return i + w.count
    }

    /// A verse's suffix: "a"…"z" alone, or "f"/"ff", not followed by a letter.
    func suffix(_ i: Int) -> (text: String, end: Int)? {
        guard Self.isLower(at(i)) else { return nil }
        if at(i) == 0x66, at(i + 1) == 0x66, !Self.isLetter(at(i + 2)) { return ("ff", i + 2) }
        guard !Self.isLetter(at(i + 1)) else { return nil }
        return (string(i, i + 1), i + 1)
    }

    // MARK: Numbers after a book

    struct Numbers {
        var chapter: Int
        var verse: Int?
        var endChapter: Int?
        var endVerse: Int?
        var suffix: String?
        var end: Int
    }

    /// "8", "8:28", "8.28", "8:28a", "8:28-30", "8:38–9:2", "8-9" from `i`. `lone`: a number alone
    /// is a verse (a continuation's ", 30a"), so it may have a suffix too.
    func numbers(_ i: Int, lone: Bool = false) -> Numbers? {
        guard let first = number(i) else { return nil }
        var n = Numbers(chapter: first.value, end: first.end)
        var j = first.end
        // Chapter and verse: "8:28", "8 : 28", "8.28" (a full stop only with no space: "John 3. Then").
        let colon = skipSpaces(j)
        if at(colon) == 0x3A, let v = number(skipSpaces(colon + 1)) {
            n.verse = v.value
            j = v.end
        } else if at(j) == 0x2E, let v = number(j + 1) {
            n.verse = v.value
            j = v.end
        }
        if n.verse != nil || lone, let s = suffix(j) {
            n.suffix = s.text
            j = s.end
        }
        // A range: "-30", " – 30", "–9:2".
        var k = j
        if Self.isSpace(at(k)) { k += 1 }
        let dash = Self.dashLength(u, k)
        if dash > 0 {
            var m = k + dash
            if Self.isSpace(at(m)) { m += 1 }
            if let to = number(m) {
                var end = to.end
                var endChapter: Int?, endVerse: Int?
                if at(end) == 0x3A || (at(end) == 0x2E && Self.isDigit(at(end + 1))), let v = number(end + 1) {
                    endChapter = to.value
                    endVerse = v.value
                    end = v.end
                } else if n.verse != nil {
                    endVerse = to.value
                } else {
                    endChapter = to.value
                }
                if let s = n.verse != nil || endVerse != nil || lone ? suffix(end) : nil { end = s.end }
                if !Self.isWordChar(at(end)) {
                    n.endChapter = endChapter
                    n.endVerse = endVerse
                    j = end
                }
            }
        }
        n.end = j
        // Not part of a longer token: "8:28th", "10:30:15".
        if Self.isWordChar(at(j)) { return nil }
        if at(j) == 0x3A, Self.isDigit(at(j + 1)) { return nil }
        return n
    }

    /// The passage for a book and numbers, checked as `References.parse` checks it.
    func passage(_ book: (name: String, chapters: Int), _ n: Numbers) -> PassageRef? {
        var written = "\(book.name) \(n.chapter)"
        if let verse = n.verse { written += ":\(verse)" }
        if let endChapter = n.endChapter {
            written += "-\(endChapter)" + (n.endVerse.map { ":\($0)" } ?? "")
        } else if let endVerse = n.endVerse {
            written += "-\(endVerse)"
        }
        guard case .passage(let ref)? = References.parse(written, books: books) else { return nil }
        return ref
    }

    // MARK: Book names

    /// A book's name starting at `i` (a word's start) and running to just before a number: "Rom",
    /// "Rom.", "1 Cor", "1Cor", "I John", "II Tim.", "First John", "Song of Solomon". Its words,
    /// and where its numbers start.
    func bookName(_ i: Int) -> (name: String, numbers: Int)? {
        var j = i
        var prefix = ""
        // An ordinal: 1–3, I–III, First/Second/Third, 1st/2nd/3rd.
        if let c = at(j), c >= 0x31 && c <= 0x33 {
            var k = j + 1
            if let ordinal = word("st", at: k) ?? word("nd", at: k) ?? word("rd", at: k) { k = ordinal }
            let after = skipSpaces(k)
            guard Self.isUpper(at(after)), after - k <= 1 else { return nil }
            prefix = "\(Int(c) - 0x30) "
            j = after
        } else {
            for (written, n) in [("first", "1"), ("second", "2"), ("third", "3"), ("iii", "3"), ("ii", "2"), ("i", "1")] {
                guard let end = word(written, at: j) else { continue }
                // Roman numerals in capitals only ("I John"; "i" is never a book's number).
                if written.hasPrefix("i"), !Self.isUpper(at(j)) { continue }
                if written.count <= 3, written.hasPrefix("i"), !(j..<end).allSatisfy({ u[$0] == 0x49 }) { continue }
                guard Self.isSpace(at(end)), Self.isUpper(at(end + 1)) else { continue }
                prefix = n + " "
                j = end + 1
                break
            }
        }
        // The first word: a capital, then letters.
        guard Self.isUpper(at(j)) else { return nil }
        var words: [String] = []
        var k = j
        func readWord() -> Bool {
            let start = k
            while Self.isLetter(at(k)), k - start < 20 { k += 1 }
            guard k > start, !Self.isLetter(at(k)) else { return false }
            words.append(string(start, k))
            return true
        }
        guard readWord() else { return nil }
        // More words: "Song of Solomon", "Song of Songs" (each with a capital).
        while words.count < 4 {
            if at(k) == 0x2E { k += 1; break }  // "Rom." ends the name
            let save = k
            guard Self.isSpace(at(k)) else { break }
            var m = k + 1
            if let of = word("of", at: m, caseless: false), Self.isSpace(at(of)) { m = of + 1; words.append("of") }
            guard Self.isUpper(at(m)) else {
                if words.last == "of" { words.removeLast() }
                k = save
                break
            }
            k = m
            guard readWord() else {
                if words.last == "of" { words.removeLast() }
                k = save
                break
            }
        }
        let numbers = skipSpaces(k)
        guard Self.isDigit(at(numbers)) else { return nil }
        return (prefix + words.joined(separator: " "), numbers)
    }

    // MARK: Heads

    /// A reference with its book at `i`.
    mutating func fullHead(_ i: Int) -> (passage: PassageRef, suffix: String?, end: Int, chapterOnly: Bool)? {
        guard let name = bookName(i), let n = numbers(name.numbers) else { return nil }
        let loose = References.scanBook(name.name, in: books, strict: false)
        guard let book = loose else { return nil }
        if n.verse == nil && book.chapters > 1 {
            // A chapter alone: only where asked for, and only by a full name or a standard abbreviation.
            guard options.contains(.chapters), References.scanBook(name.name, in: books, strict: true) != nil else { return nil }
        }
        guard let ref = passage(book, n) else { return nil }
        return (ref, n.suffix, n.end, n.verse == nil && book.chapters > 1)
    }

    /// The chapter the context's verses run in (the last one when it runs over).
    var contextChapter: (book: (name: String, chapters: Int), chapter: Int)? {
        guard let context, let book = books.first(where: { $0.name == context.book }) else { return nil }
        return (book, context.endChapter ?? context.chapter)
    }

    static let verseWords = ["verses", "verse", "vers", "ver", "vss", "vv", "vs", "v"]
    static let chapterWords = ["chapters", "chapter", "chap", "chs", "ch"]

    /// "v. 5", "vv. 3–5", "verse 5", "Verse 28" at `i`: the end of the word and its full stop.
    func verseWord(_ i: Int) -> Int? {
        for w in Self.verseWords {
            guard let end = word(w, at: i) else { continue }
            // Lower case, or a capital opening it ("Verse 28."); never "VS".
            if Self.isUpper(at(i)), u[(i + 1)..<end].contains(where: { Self.isUpper($0) }) { continue }
            if at(end) == 0x2E { return skipSpaces(end + 1) }
            guard Self.isSpace(at(end)) else { continue }
            return skipSpaces(end)
        }
        return nil
    }

    /// "ch. 4", "chapter 4" (lower case: "Chapter 4" heads a book's own chapter).
    func chapterWord(_ i: Int) -> Int? {
        guard Self.isLower(at(i)) else { return nil }
        for w in Self.chapterWords {
            guard let end = word(w, at: i, caseless: false) else { continue }
            if at(end) == 0x2E { return skipSpaces(end + 1) }
            guard Self.isSpace(at(end)) else { continue }
            return skipSpaces(end)
        }
        return nil
    }

    /// Words before a bare "5:30" that make it a time.
    static let timeWords: Set<String> = ["at", "by", "till", "until", "around", "about", "before", "after", "since", "from", "between", "and"]

    /// A relative reference at `i`, read against the context.
    mutating func relativeHead(_ i: Int) -> (passage: PassageRef, suffix: String?, end: Int, chapterOnly: Bool)? {
        guard options.contains(.relative), let here = contextChapter else { return nil }
        if let at = verseWord(i), let first = number(at) {
            var n = Numbers(chapter: here.chapter, verse: first.value, end: first.end)
            var j = first.end
            if let s = suffix(j) { n.suffix = s.text; j = s.end }
            var k = j
            if Self.isSpace(self.at(k)) { k += 1 }
            let dash = Self.dashLength(u, k)
            if dash > 0 {
                var m = k + dash
                if Self.isSpace(self.at(m)) { m += 1 }
                if let to = number(m), !Self.isWordChar(self.at(to.end)), self.at(to.end) != 0x3A {
                    n.endVerse = to.value
                    j = to.end
                    if let s = suffix(j) { j = s.end }
                }
            }
            guard !Self.isWordChar(self.at(j)), self.at(j) != 0x3A, let ref = passage(here.book, n) else { return nil }
            return (ref, n.suffix, j, false)
        }
        if let at = chapterWord(i), let n = numbers(at), let ref = passage(here.book, n) {
            return (ref, n.suffix, n.end, n.verse == nil && here.book.chapters > 1)
        }
        // A bare "12:3": the context's book. Never a time ("at 5:30", "5:30 pm").
        if Self.isDigit(at(i)), let n = numbers(i), n.verse != nil {
            let colon = skipSpaces(number(i)!.end)
            guard at(colon) == 0x3A else { return nil }  // "12.3" is a number, not a reference
            if isTime(before: i, after: n.end) { return nil }
            guard let ref = passage(here.book, n) else { return nil }
            return (ref, n.suffix, n.end, false)
        }
        return nil
    }

    func isTime(before i: Int, after end: Int) -> Bool {
        // The word before.
        var j = i - 1
        while Self.isSpace(at(j)) { j -= 1 }
        var start = j
        while Self.isLetter(at(start - 1)) { start -= 1 }
        if j >= start, start >= 0, Self.timeWords.contains(string(start, j + 1).lowercased()) { return true }
        if at(j) == 0x24 { return true }  // "$5:30"
        // The word after: am, pm, a.m., p.m., o'clock.
        let k = skipSpaces(end)
        for w in ["am", "pm", "a.m", "p.m", "o’clock", "o'clock", "hrs", "hours", "minutes"] where word(w, at: k) != nil { return true }
        return false
    }

    // MARK: Continuations and versions

    enum Connector { case comma, semicolon, and }

    /// "; 9:4", ", 30", "and 9", "& 9", ", cf. v. 30" after a reference: each passage, the book
    /// carried, the chapter carried unless a new one is named. `chapters`: the head was a chapter alone.
    mutating func continuations(from start: Int, last: PassageRef, chapters: Bool) -> (pieces: [References.Found], end: Int) {
        var pieces: [References.Found] = []
        var end = start
        var current = last
        guard let book = books.first(where: { $0.name == last.book }) else { return ([], start) }
        while true {
            var j = skipSpaces(end)
            let connector: Connector
            if at(j) == 0x2C { connector = .comma; j += 1 }
            else if at(j) == 0x3B { connector = .semicolon; j += 1 }
            else if at(j) == 0x26 { connector = .and; j += 1 }
            else if let w = word("and", at: j, caseless: false) ?? word("or", at: j, caseless: false), Self.isSpace(at(w)) { connector = .and; j = w }
            else { break }
            j = skipSpaces(j)
            // "cf." / "cp." / "compare", then "v." / "vv." / "vs."
            for w in ["cf", "cp", "comp", "compare"] {
                if let e = word(w, at: j, caseless: false) {
                    j = skipSpaces(at(e) == 0x2E ? e + 1 : e)
                    break
                }
            }
            var verseOnly = false
            let wordStart = j
            if let v = verseWord(j) { verseOnly = true; j = v }
            // A "v. 30" link takes in its "v.".
            let pieceStart = verseOnly ? wordStart : j
            guard let n = numbers(j, lone: verseOnly || !chapters) else { break }
            // A bare number followed by a capitalised word starts a book ("; 2 Cor 6:18").
            if n.verse == nil {
                var k = n.end
                while Self.isSpace(at(k)) { k += 1 }
                if k > n.end, Self.isUpper(at(k)) { break }
            }
            if connector == .and, !closesAfter(n.end) { break }
            var piece: PassageRef?
            if let verse = n.verse, !verseOnly {
                // A chapter and verse: the book carried on.
                piece = passage(book, Numbers(chapter: n.chapter, verse: verse, endChapter: n.endChapter, endVerse: n.endVerse, end: n.end))
            } else if verseOnly && n.verse != nil {
                break  // "v. 3:4" isn't one
            } else if chapters && !verseOnly {
                piece = passage(book, Numbers(chapter: n.chapter, endChapter: n.endChapter ?? n.endVerse, end: n.end))
            } else {
                let chapter = current.endChapter ?? current.chapter
                piece = passage(book, Numbers(chapter: chapter, verse: n.chapter, endVerse: n.endChapter ?? n.endVerse, end: n.end))
            }
            guard let piece else { break }
            pieces.append(References.Found(range: NSRange(location: pieceStart, length: n.end - pieceStart),
                                           passage: piece, kind: .continued, suffix: n.suffix))
            current = piece
            end = n.end
        }
        return (pieces, end)
    }

    /// After "and 9": the end, a mark, another connector or a version, never a word ("and 9 others").
    func closesAfter(_ end: Int) -> Bool {
        let k = skipSpaces(end)
        guard let c = at(k) else { return true }
        if Self.isNewline(c) { return true }
        if [0x2C, 0x3B, 0x2E, 0x3A, 0x29, 0x5D, 0x21, 0x3F, 0x2013, 0x2014, 0x22, 0x201D, 0x2019].contains(c) { return true }
        if word("and", at: k, caseless: false) != nil || word("or", at: k, caseless: false) != nil { return true }
        if version(k) != nil { return true }
        return false
    }

    /// A version after a reference: "ESV", "(NIV)", " NASB95". Its name and end.
    func version(_ i: Int) -> (name: String, end: Int)? {
        var j = i
        let open = at(j) == 0x28
        if open { j += 1 }
        let start = j
        while Self.isUpper(at(j)) || (j > start && Self.isDigit(at(j))), j - start < 9 { j += 1 }
        guard j - start >= 2 else { return nil }
        let name = string(start, j)
        guard References.versionNames.contains(name) else { return nil }
        if open {
            guard at(j) == 0x29 else { return nil }
            j += 1
        }
        guard !Self.isWordChar(at(j)) else { return nil }
        return (name, j)
    }

    // MARK: The pass

    mutating func run() -> [References.Found] {
        var i = 0
        while i < u.count {
            let c = u[i]
            if Self.isNewline(c) {
                context = surface
                i += 1
                continue
            }
            // Only at a word's start.
            if Self.isWordChar(at(i - 1)) || !Self.isWordChar(c) || at(i - 1) == 0x3A || (at(i - 1) == 0x2E && Self.isDigit(at(i - 2))) {
                i += 1
                continue
            }
            var head = fullHead(i)
            var kind = References.Found.Kind.full
            if head == nil {
                head = relativeHead(i)
                kind = .relative
            }
            guard let head else {
                // On to the next word.
                var j = i
                while Self.isWordChar(at(j)) { j += 1 }
                i = max(j, i + 1)
                continue
            }
            var group = [References.Found(range: NSRange(location: i, length: head.end - i), passage: head.passage, kind: kind, suffix: head.suffix)]
            let carried = continuations(from: head.end, last: head.passage, chapters: head.chapterOnly)
            group += carried.pieces
            var end = carried.end
            if options.contains(.versions), let v = version(skipSpaces(end)) {
                for k in group.indices { group[k].version = v.name }
                end = v.end
            }
            found += group
            context = group.last?.passage ?? context
            i = end
        }
        return found
    }
}
