import CoreGraphics
import Foundation

// Lane board-add-verses (docs/lanes/board-add-verses.md): the study board's Pin field. He types or Scribbles
// "Rom 8:28-30; Jn 3:16; Ps 23" and Return pins one card per passage (a whole chapter one card, a range across
// chapters one card per chapter, at most 20 at once); what doesn't read stays in the field with the sermon box's
// words. Reading is pure (`BoardAddVerses.read`, with the Bible's verse counts handed in) so it is tested without
// a store; `StudyActions.pinTyped` works the whole Return out and writes it in one board row.

/// The one verse check for a typed passage, the board's Pin field and the sermon box's alike: each chapter on this
/// device, and the first and last verse within their chapters. Words end with a full stop, as References.check's do.
enum PassageCheck {
    /// "Psalm 23", not "Psalms 23"; any other book as named.
    static func name(_ book: String, _ chapter: Int) -> String { "\(book == "Psalms" ? "Psalm" : book) \(chapter)" }

    /// Nil when every verse of `ref` is on this device. `lastVerse`: a chapter's last verse, nil when the chapter
    /// isn't here.
    static func problem(_ ref: PassageRef, lastVerse: (String, Int) -> Int?) -> String? {
        let endChapter = ref.endChapter ?? ref.chapter
        guard endChapter >= ref.chapter else { return nil }  // References.check says this one
        for chapter in ref.chapter...endChapter {
            guard let last = lastVerse(ref.book, chapter) else { return "\(name(ref.book, chapter)) isn't on this device yet." }
            if chapter == ref.chapter, let verse = ref.verse, verse > last { return "\(name(ref.book, chapter)) has \(last) verses." }
            if chapter == endChapter, let end = ref.endVerse, end > last { return "\(name(ref.book, chapter)) has \(last) verses." }
        }
        return nil
    }
}

enum BoardAddVerses {
    /// One card a Return pins: verses `start`…`end` of one chapter. `whole`: the chapter itself was typed, and the
    /// card is named for it ("Psalms 23"); otherwise `title` is nil and the pin names it by its verses.
    struct Card: Equatable, Hashable {
        var book: String
        var chapter: Int
        var start: Int
        var end: Int
        var whole: Bool
        var title: String?

        init(book: String, chapter: Int, start: Int, end: Int, whole: Bool = false, title: String? = nil) {
            self.book = book; self.chapter = chapter; self.start = start; self.end = end; self.whole = whole
            self.title = title ?? (whole ? "\(book) \(chapter)" : nil)
        }

        /// As the line after a pin and the card name it.
        var label: String { title ?? (end == start ? "\(book) \(chapter):\(start)" : "\(book) \(chapter):\(start)–\(end)") }
    }

    /// What a Return reads: the cards to pin, what stays in the field (the bad pieces, "; " between them), and the
    /// first bad piece's problem.
    struct Read: Equatable {
        var cards: [Card] = []
        var left: String = ""
        var problem: String?
    }

    static let maxPerReturn = 20
    static let emptyProblem = "Type verses to pin: Rom 8:28; Ps 23"

    /// Words between references that are no passage of their own: dropped when left over, put back in lower case
    /// before reading (the iPad capitalises each word; the scanner reads them in lower case only).
    static let joiners: Set<String> = ["and", "or", "of", "cf", "cp", "comp", "compare", "v", "vv", "vs", "ver", "vers", "vss",
                                       "verse", "verses", "f", "ff"]
    /// More words a list may hold, dropped when left over.
    static let fillers: Set<String> = ["also", "see", "then"]

    /// The text with each word's capitals as the scanner reads them, the same length in UTF-16 units (so its ranges
    /// are the typed text's): a book name with its first letter up ("rom", "ROM" → "Rom"; "1cor" → "1Cor"); a
    /// letter or "ff" right after a digit down ("28a", "16ff"); joiners down; roman numerals and versions up.
    static func capitalised(_ text: String) -> String {
        var u = Array(text.utf16)
        func isLetter(_ c: UInt16) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) }
        func isDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }
        func lower(_ c: UInt16) -> UInt16 { c >= 0x41 && c <= 0x5A ? c + 0x20 : c }
        func upper(_ c: UInt16) -> UInt16 { c >= 0x61 && c <= 0x7A ? c - 0x20 : c }
        var i = 0
        while i < u.count {
            guard isLetter(u[i]), i == 0 || !isLetter(u[i - 1]) else { i += 1; continue }
            var j = i
            while j < u.count, isLetter(u[j]) { j += 1 }
            let word = String(utf16CodeUnits: u[i..<j].map(lower), count: j - i)
            let afterDigit = i > 0 && isDigit(u[i - 1])
            if afterDigit && (j - i == 1 || word == "ff") {
                for k in i..<j { u[k] = lower(u[k]) }
            } else if joiners.contains(word) || fillers.contains(word) {
                for k in i..<j { u[k] = lower(u[k]) }
            } else if !afterDigit, ["i", "ii", "iii"].contains(word) || References.versionNames.contains(word.uppercased()) {
                for k in i..<j { u[k] = upper(u[k]) }
            } else {
                u[i] = upper(u[i])
                for k in (i + 1)..<j { u[k] = lower(u[k]) }
            }
            i = j
        }
        return String(utf16CodeUnits: u, count: u.count)
    }

    /// The cards for one passage: one per chapter, a chapter typed with no verses whole.
    static func cards(_ p: PassageRef, lastVerse: (String, Int) -> Int?) -> [Card] {
        let endChapter = p.endChapter ?? p.chapter
        guard endChapter >= p.chapter else { return [] }
        return (p.chapter...endChapter).compactMap { chapter in
            guard let last = lastVerse(p.book, chapter) else { return nil }
            let first = chapter == p.chapter ? p.verse : nil
            let end = chapter == endChapter ? (p.endChapter == nil ? (p.endVerse ?? p.verse) : p.endVerse) : nil
            if first == nil && end == nil { return Card(book: p.book, chapter: chapter, start: 1, end: last, whole: true) }
            let start = first ?? 1
            return Card(book: p.book, chapter: chapter, start: start, end: max(start, end ?? last))
        }
    }

    /// Reads a Return. Books and chapter counts as `References.parse` takes them; `lastVerse`, a chapter's last verse
    /// on this device (nil: not here).
    static func read(_ typed: String, books: [(name: String, chapters: Int)], lastVerse: (String, Int) -> Int?) -> Read {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return Read(problem: emptyProblem) }
        let ns = text as NSString
        let found = References.scan(capitalised(text), books: books, options: [.chapters, .versions])
        var cards: [Card] = []
        var bad: [(text: String, problem: String)] = []
        var lastBook: String?

        func take(_ ref: PassageRef, written: String) {
            if let problem = PassageCheck.problem(ref, lastVerse: lastVerse) { bad.append((written, problem)); return }
            cards += Self.cards(ref, lastVerse: lastVerse)
        }
        func leftover(_ piece: String) {
            for raw in piece.components(separatedBy: CharacterSet(charactersIn: ";\n\r")) {
                let part = raw.trimmingCharacters(in: CharacterSet(charactersIn: ";,&").union(.whitespacesAndNewlines))
                guard !part.isEmpty else { continue }
                let words = part.lowercased().components(separatedBy: CharacterSet(charactersIn: " .()").union(.whitespaces)).filter { !$0.isEmpty }
                if words.allSatisfy({ joiners.contains($0) || fillers.contains($0) || References.versionNames.contains($0.uppercased()) }) { continue }
                guard part.rangeOfCharacter(from: .decimalDigits) != nil else {
                    if let book = References.findBook(part, in: books) {
                        bad.append((part, "\(book.name) needs a chapter: \(book.name) 1."))
                    } else {
                        bad.append((part, "“\(part)” isn't a passage: try John 3:16"))
                    }
                    continue
                }
                var written = part
                var parsed = References.parse(part, books: books)
                if parsed == nil, let lastBook, let first = part.unicodeScalars.first, CharacterSet.decimalDigits.contains(first) {
                    // A bad continuation keeps its book: "Rom 8:28; 17:1" leaves "Romans 17:1".
                    written = "\(lastBook) \(part)"
                    parsed = References.parse(written, books: books)
                }
                switch parsed {
                case .passage(let ref)?: lastBook = ref.book; take(ref, written: written)
                case .problem(let words)?: bad.append((written, words))
                case nil: bad.append((written, "“\(written)” isn't a passage: try John 3:16"))
                }
            }
        }

        var at = 0
        for f in found {
            if f.range.location > at { leftover(ns.substring(with: NSRange(location: at, length: f.range.location - at))) }
            take(f.passage, written: f.kind == .full ? ns.substring(with: f.range) : f.passage.formatted)
            lastBook = f.passage.book
            at = f.range.location + f.range.length
        }
        if at < ns.length { leftover(ns.substring(from: at)) }

        var seen = Set<Card>()
        cards = cards.filter { seen.insert($0).inserted }
        if cards.count > maxPerReturn {
            return Read(cards: [], left: text, problem: "That's \(cards.count) cards: pin at most \(maxPerReturn) at once.")
        }
        return Read(cards: cards, left: bad.map(\.text).joined(separator: "; "), problem: bad.first?.problem)
    }
}

extension Library {
    /// A card's text: the verses the library has (missing ones skipped, never filled), at most `limit`, then "…"
    /// when there were more.
    func pinText(_ book: String, _ chapter: Int, _ start: Int, _ end: Int, limit: Int = StudyBoards.pinVerseLimit) -> String {
        let found = verses(book, chapter, start, end, limit + 1)
        let text = found.prefix(limit).map { "\($0.verse) \($0.text)" }.joined(separator: " ")
        return found.count > limit ? text + " …" : text
    }
}

extension StudyActions {
    /// What a Return did: the text left in the field, its problem, and what was pinned (nil: nothing).
    struct TypedPin {
        var left: String
        var problem: String?
        var batch: PinnedBatch?
    }

    /// The Pin field's Return: reads the text, refuses a passage with no text on this device, and pins the rest in one
    /// board row (`pinPassages`). Nothing is written when nothing reads, or when the cap or the board refuses (the
    /// whole text is kept then, with the reason).
    func pinTyped(_ typed: String, to board: StudyBoard, library: Library, books: [(name: String, chapters: Int)],
                  landing: StudyBoards.Landing? = nil, viewCentre: CGPoint? = nil) -> TypedPin {
        var lasts: [String: Int?] = [:]
        let lastVerse: (String, Int) -> Int? = { book, chapter in
            let key = "\(book)|\(chapter)"
            if let known = lasts[key] { return known }
            let last = library.chapter(book, chapter)?.verses.last?.number
            lasts[key] = last
            return last
        }
        let read = BoardAddVerses.read(typed, books: books, lastVerse: lastVerse)
        var left = read.left.isEmpty ? [] : [read.left]
        var problem = read.problem
        var cards: [BoardAddVerses.Card] = [], texts: [String] = []
        for card in read.cards {
            let text = library.pinText(card.book, card.chapter, card.start, card.end)
            guard !text.isEmpty else {
                left.append(card.label)
                if problem == nil { problem = "\(PassageCheck.name(card.book, card.chapter)) isn't on this device yet." }
                continue
            }
            cards.append(card); texts.append(text)
        }
        guard !cards.isEmpty else { return TypedPin(left: left.joined(separator: "; "), problem: problem, batch: nil) }
        do {
            let batch = try pinPassages(board, cards, texts: texts, landing: landing, viewCentre: viewCentre)
            return TypedPin(left: left.joined(separator: "; "), problem: problem, batch: batch)
        } catch {
            return TypedPin(left: typed.trimmingCharacters(in: .whitespacesAndNewlines), problem: error.localizedDescription, batch: nil)
        }
    }
}
