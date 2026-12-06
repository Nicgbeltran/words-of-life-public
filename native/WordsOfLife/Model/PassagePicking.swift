import Foundation

/// The passage picker (Views/PassagePicker.swift), as Logos's: a grid of books in their groups'
/// colours, then a book's chapters, then a chapter's verses. Typing drives the same grid: "jo"
/// narrows the books, "hag" (one book) shows Haggai's chapters, "hag 2:" its verses, "hag 2:7"
/// marks verse 7, and Return goes there. A tap writes into the same text ("Haggai 2:"), so typing
/// and tapping mix. Text that isn't a book or a reference searches the Bible, as the old box did.
enum PassagePicking {
    typealias BookInfo = (name: String, chapters: Int)

    /// Where the typed text has got to.
    enum Stage: Equatable {
        /// Books whose names (or usual abbreviations) start with what's typed, best first; all of
        /// them for nothing typed.
        case books([String])
        /// A book's chapters, with the chapter typed so far.
        case chapters(book: String, typed: Int?)
        /// A chapter's verses, with the verses typed so far (one, or a range).
        case verses(book: String, chapter: Int, typed: ClosedRange<Int>?)
        /// Not a book or a reference: Return searches the Bible (and its section headings) for it.
        case search(String)
        /// A reference that can't be: "Haggai has 2 chapters."
        case problem(String)
    }

    /// What Return (or Go) does.
    enum Action: Equatable {
        case go(PassageRef)
        /// Write this into the field: the stage after it ("Joshua " for "jo").
        case complete(String)
        case search(String)
        case problem(String)
        case nothing
    }

    // MARK: A bare verse (lane reader-nav, W1-10)

    /// A number alone, or a chapter and verse with no book, read against the chapter being read
    /// (decision D3): "28" in Romans 8 is "Romans 8:28", "9:1-5" is "Romans 9:1-5". "1", "2" and "3"
    /// alone still begin a book's name ("1 John"). A verse the chapter hasn't is that chapter of
    /// the book while the book has one ("119" in Psalm 23), else the text stays as typed (a search).
    /// `lastVerse` and `chapters`: the chapter's last verse and the book's chapters, when known.
    static func resolve(_ text: String, current: (book: String, chapter: Int)?, lastVerse: Int? = nil, chapters: Int? = nil) -> String {
        guard let current else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first.isNumber else { return text }
        if trimmed.allSatisfy(\.isNumber) {
            guard let n = Int(trimmed), n >= 1, trimmed.count > 1 || n > 3 else { return text }
            if let lastVerse, n > lastVerse {
                if let chapters, n <= chapters { return "\(current.book) \(n)" }
                return text
            }
            return "\(current.book) \(current.chapter):\(n)"
        }
        let ns = trimmed as NSString
        guard chapterAndVerse.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) != nil else { return text }
        return "\(current.book) \(trimmed)"
    }

    /// "8:28", "9:1-5", "12:" (a chapter, a colon, perhaps a verse or range).
    private static let chapterAndVerse = try! NSRegularExpression(pattern: #"^\d+\s*[:.]\s*(?:\d+(?:\s*[-–]\s*\d+)?)?$"#)

    // MARK: Reading what's typed

    /// `books`: names and chapter counts in canonical order.
    static func stage(_ text: String, books: [BookInfo]) -> Stage {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .books(books.map(\.name)) }
        let t = References.normalize(text)
        let ns = t as NSString
        guard let m = typed.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) else {
            // A reference the grid has no stage for ("Rom 8:38–9:2"): its first chapter's verses.
            if case .passage(let ref)? = References.parse(text, books: books) {
                return .verses(book: ref.book, chapter: ref.chapter, typed: ref.verse.map { $0...$0 })
            }
            return .search(trimmed)
        }
        func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
        let name = (group(1) ?? "") + (group(2) ?? "")
        let chapter = group(3).flatMap { Int($0) }, colon = group(4) != nil
        let verse = group(5).flatMap { Int($0) }, through = group(6).flatMap { Int($0) }
        let found = matches(name, in: books)
        // A book is settled when its name or abbreviation is complete, or only one book starts so.
        guard let book = References.findBook(name, in: books) ?? (found.count == 1 ? books.first { $0.name == found[0] } : nil) else {
            if found.isEmpty { return .search(trimmed) }
            return .books(found)
        }
        // With nothing after the book, a few more letters may still name another ("john" or "1 john"):
        // the books stay while the name is ambiguous and isn't finished with a space.
        if chapter == nil, found.count > 1, !(text.last?.isWhitespace ?? false), References.key(book.name) != References.key(name),
           References.aliases[References.key(name)] == nil {
            return .books(found)
        }
        guard let chapter else {
            return book.chapters == 1 ? .verses(book: book.name, chapter: 1, typed: nil) : .chapters(book: book.name, typed: nil)
        }
        if book.chapters == 1 && !colon {
            // "Jude 3" is verse 3, as References.parse reads it.
            if chapter < 1 { return .problem("Verse numbers start at 1.") }
            return .verses(book: book.name, chapter: 1, typed: chapter == 1 && through == nil ? nil : chapter...max(chapter, through ?? chapter))
        }
        if chapter < 1 || chapter > book.chapters {
            return .problem("\(book.name) has \(book.chapters) chapter\(book.chapters == 1 ? "" : "s").")
        }
        guard colon else { return .chapters(book: book.name, typed: chapter) }
        guard let verse else { return .verses(book: book.name, chapter: chapter, typed: nil) }
        if verse < 1 || (through ?? 1) < 1 { return .problem("Verse numbers start at 1.") }
        if let through, through < verse { return .problem("The range ends before it starts.") }
        return .verses(book: book.name, chapter: chapter, typed: verse...(through ?? verse))
    }

    /// A book, then perhaps a chapter, a colon and a verse or range. The colon may come alone
    /// ("Haggai 2:"), which the reference parser doesn't take.
    private static let typed = try! NSRegularExpression(
        pattern: #"^([123]?)\s*([a-z][a-z .]*?|)\.?\s*(?:(\d+)\s*(?:([:.])\s*(?:(\d+)(?:\s*-\s*(\d+))?)?)?)?\s*$"#)

    /// What Return does with the text.
    static func action(_ text: String, books: [BookInfo]) -> Action {
        switch stage(text, books: books) {
        case .books(let found):
            guard let first = found.first, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return .nothing }
            return .complete(first + " ")
        case .chapters(let book, let typed):
            return .go(PassageRef(book: book, chapter: typed ?? 1))
        case .verses(let book, let chapter, let typed):
            // The parser's own reading when it has one, for a range into the next chapter.
            if typed != nil, case .passage(let ref)? = References.parse(text, books: books), ref.book == book { return .go(ref) }
            return .go(PassageRef(book: book, chapter: chapter, verse: typed?.lowerBound,
                                  endVerse: typed.flatMap { $0.upperBound == $0.lowerBound ? nil : $0.upperBound }))
        case .search(let words): return .search(words)
        case .problem(let message): return .problem(message)
        }
    }

    /// What the picker's Go opens: the chapter (or a book's first) while you choose by tapping, and
    /// the verses once you've typed them ("john 3:16" opens 3:16, as Return does).
    static func goTarget(_ text: String, books: [BookInfo]) -> PassageRef? {
        switch stage(text, books: books) {
        case .chapters(let book, let typed): return PassageRef(book: book, chapter: typed ?? 1)
        case .verses(let book, let chapter, nil): return PassageRef(book: book, chapter: chapter)
        case .verses:
            if case .go(let ref) = action(text, books: books) { return ref }
            return nil
        default: return nil
        }
    }

    // MARK: Taps

    /// The text after tapping a book: its chapters (or a one-chapter book's verses).
    static func text(book: String) -> String { book + " " }
    /// The text after tapping a chapter: its verses.
    static func text(book: String, chapter: Int) -> String { "\(book) \(chapter):" }
    /// One level back: from verses to the chapters, from chapters to all the books.
    static func back(from stage: Stage, books: [BookInfo]) -> String {
        if case .verses(let book, _, _) = stage, books.first(where: { $0.name == book })?.chapters ?? 1 > 1 { return text(book: book) }
        return ""
    }

    // MARK: Matching books

    /// Books whose name, a word of it, or a usual abbreviation starts with `name`, best first: a
    /// whole name or abbreviation, then names that start so, then a later word ("john" → 1 John),
    /// each in Bible order.
    static func matches(_ name: String, in books: [BookInfo]) -> [String] {
        let wanted = References.key(name)
        if wanted.isEmpty { return books.map(\.name) }
        var exact: [String] = [], starts: [String] = [], words: [String] = []
        for book in books {
            let full = References.key(book.name)
            let short = References.key(abbreviation(book.name))
            let aliases = aliasesByBook[book.name] ?? []
            if full == wanted || short == wanted || aliases.contains(wanted) || (book.name == "Psalms" && wanted == "psalm") {
                exact.append(book.name)
            } else if full.hasPrefix(wanted) || short.hasPrefix(wanted) || aliases.contains(where: { $0.hasPrefix(wanted) }) {
                starts.append(book.name)
            } else if laterWords(book.name).contains(where: { $0.hasPrefix(wanted) }) {
                words.append(book.name)
            }
        }
        return exact + starts + words
    }

    /// "Song of Solomon" → "solomon"; "1 John" → "john".
    private static func laterWords(_ name: String) -> [String] {
        name.split(separator: " ").dropFirst().map { References.key(String($0)) }.filter { $0 != "of" }
    }

    private static let aliasesByBook: [String: [String]] = {
        var out: [String: [String]] = [:]
        for (alias, book) in References.aliases { out[book, default: []].append(alias) }
        return out
    }()

    // MARK: How a book looks in the grid

    /// The short names in the grid, as Logos's (SBL's, without the space).
    static func abbreviation(_ book: String) -> String { abbreviations[book] ?? book }

    static let abbreviations: [String: String] = [
        "Genesis": "Gen", "Exodus": "Exod", "Leviticus": "Lev", "Numbers": "Num", "Deuteronomy": "Deut",
        "Joshua": "Josh", "Judges": "Judg", "Ruth": "Ruth", "1 Samuel": "1Sam", "2 Samuel": "2Sam",
        "1 Kings": "1Kings", "2 Kings": "2Kings", "1 Chronicles": "1Chron", "2 Chronicles": "2Chron",
        "Ezra": "Ezra", "Nehemiah": "Neh", "Esther": "Esther", "Job": "Job", "Psalms": "Ps", "Proverbs": "Prov",
        "Ecclesiastes": "Eccles", "Song of Solomon": "Song", "Isaiah": "Isa", "Jeremiah": "Jer",
        "Lamentations": "Lam", "Ezekiel": "Ezek", "Daniel": "Dan", "Hosea": "Hos", "Joel": "Joel", "Amos": "Amos",
        "Obadiah": "Obad", "Jonah": "Jonah", "Micah": "Micah", "Nahum": "Nah", "Habakkuk": "Hab",
        "Zephaniah": "Zeph", "Haggai": "Haggai", "Zechariah": "Zech", "Malachi": "Mal",
        "Matthew": "Matt", "Mark": "Mark", "Luke": "Luke", "John": "John", "Acts": "Acts", "Romans": "Rom",
        "1 Corinthians": "1Cor", "2 Corinthians": "2Cor", "Galatians": "Gal", "Ephesians": "Eph",
        "Philippians": "Phil", "Colossians": "Col", "1 Thessalonians": "1Thess", "2 Thessalonians": "2Thess",
        "1 Timothy": "1Tim", "2 Timothy": "2Tim", "Titus": "Titus", "Philemon": "Philem", "Hebrews": "Heb",
        "James": "James", "1 Peter": "1Pet", "2 Peter": "2Pet", "1 John": "1John", "2 John": "2John",
        "3 John": "3John", "Jude": "Jude", "Revelation": "Rev",
    ]

    /// The book's group in shared/book-groups.json (its colour in the grid), and that group's place
    /// in the five colours, which go round once per testament as in Logos.
    static func group(of book: String) -> (name: String, shade: Int)? {
        guard let index = NoteFilter.groups.firstIndex(where: { $0.books.contains(book) }) else { return nil }
        return (NoteFilter.groups[index].name, index % 5)
    }

    // MARK: A chapter's sections

    /// NASB's section headings (and Psalm 119's stanzas) where they begin.
    struct Section: Hashable, Identifiable {
        var book: String
        var chapter: Int
        var verse: Int
        var title: String
        var id: String { "\(book) \(chapter):\(verse) \(title)" }
        var reference: String { "\(book) \(chapter):\(verse)" }
    }

    /// A chapter's verses in runs, each under the heading it begins with; one untitled run when
    /// the chapter has none (or before its first).
    static func runs(verses: Int, sections: [Section]) -> [(title: String?, verses: [Int])] {
        guard verses > 0 else { return [] }
        let starts = sections.enumerated().filter { (1...verses).contains($0.element.verse) }
            .sorted { ($0.element.verse, $0.offset) < ($1.element.verse, $1.offset) }.map(\.element)
        var out: [(title: String?, verses: [Int])] = []
        var at = 1, title: String? = nil
        for s in starts {
            if s.verse > at { out.append((title, Array(at..<s.verse))); at = s.verse; title = s.title }
            else if let t = title { title = t + " · " + s.title }  // two headings at one verse
            else { title = s.title }
        }
        out.append((title, Array(at...verses)))
        return out
    }
}
