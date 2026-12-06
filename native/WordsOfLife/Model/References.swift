import Foundation

private final class ReferencesBundleToken {}

/// Bible references ("Rom 8:1–4", "Jn 3:16", "Jude 3", "Rom 8:38–9:2"): a port of
/// server/references.py and src/references.ts. All three read shared/book-aliases.json and must
/// pass tests/reference-cases.json.
struct PassageRef: Hashable {
    var book: String
    var chapter: Int
    var verse: Int?
    var endChapter: Int?
    var endVerse: Int?

    var formatted: String {
        var text = "\(book) \(chapter)"
        if let verse { text += ":\(verse)" }
        if let endChapter {
            text += "–\(endChapter)" + (endVerse.map { ":\($0)" } ?? "")
        } else if let endVerse {
            text += "–\(endVerse)"
        }
        return text
    }
}

enum References {
    enum Parsed: Equatable {
        case passage(PassageRef)
        case problem(String)
    }

    static let aliases: [String: String] = {
        guard let url = Bundle(for: ReferencesBundleToken.self).url(forResource: "book-aliases", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: [String]] else { return [:] }
        var index: [String: String] = [:]
        for (book, names) in object { for name in names { index[name] = book } }
        return index
    }()

    private static let pattern = try! NSRegularExpression(
        pattern: #"^([123]?)\s*([a-z][a-z .]*?)\.?\s*(?:(\d+)(?:\s*[:.]\s*(\d+))?(?:\s*-\s*(\d+)(?:\s*[:.]\s*(\d+))?)?)?$"#)

    static func key(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: #"[\s.]"#, with: "", options: .regularExpression)
    }

    /// `books`: names and chapter counts in canonical order. With `exact`, only a full book name counts.
    static func findBook(_ name: String, in books: [(name: String, chapters: Int)], exact: Bool = false) -> (name: String, chapters: Int)? {
        let wanted = key(name)
        guard !wanted.isEmpty else { return nil }
        if let book = books.first(where: { key($0.name) == wanted || ($0.name == "Psalms" && wanted == "psalm") }) { return book }
        if exact { return nil }
        if let alias = aliases[wanted] { return books.first { $0.name == alias } }
        if wanted.replacingOccurrences(of: #"^\d"#, with: "", options: .regularExpression).count < 3 { return nil }
        let prefixed = books.filter { key($0.name).hasPrefix(wanted) }
        return prefixed.count == 1 ? prefixed[0] : nil
    }

    static func normalize(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func sub(_ p: String, _ with: String) { t = t.replacingOccurrences(of: p, with: with, options: .regularExpression) }
        sub("[\u{2010}-\u{2015}\u{2212}]", "-")
        sub(#"\s+(?:through|thru|to)\s+(?=\d)"#, "-")
        sub(#"^(?:first|1st)\s+"#, "1 ")
        sub(#"^(?:second|2nd)\s+"#, "2 ")
        sub(#"^(?:third|3rd)\s+"#, "3 ")
        if let m = t.range(of: #"^(iii|ii|i)\s+(?=[a-z])"#, options: .regularExpression) {
            let roman = t[m].trimmingCharacters(in: .whitespaces)
            t.replaceSubrange(m, with: "\(roman.count) ")
        }
        sub(#"\s+"#, " ")
        return t
    }

    /// nil when the text isn't a reference (so it can be searched instead).
    static func parse(_ text: String, books: [(name: String, chapters: Int)]) -> Parsed? {
        let t = normalize(text)
        let ns = t as NSString
        guard let m = pattern.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
        func number(_ i: Int) -> Int? { group(i).flatMap { Int($0) } }
        let (a, b, c, d) = (number(3), number(4), number(5), number(6))
        guard let book = findBook((group(1) ?? "") + (group(2) ?? ""), in: books, exact: a == nil) else { return nil }
        var ref: PassageRef
        if a == nil {
            ref = PassageRef(book: book.name, chapter: 1)
        } else if let b {
            ref = d != nil ? PassageRef(book: book.name, chapter: a!, verse: b, endChapter: c, endVerse: d)
                : PassageRef(book: book.name, chapter: a!, verse: b, endVerse: c)
        } else if book.chapters == 1 && !(a == 1 && c == nil) {
            ref = PassageRef(book: book.name, chapter: 1, verse: a, endVerse: c)  // "Jude 3" is verse 3
        } else if c != nil, d != nil {
            ref = PassageRef(book: book.name, chapter: a!, endChapter: c, endVerse: d)
        } else {
            ref = PassageRef(book: book.name, chapter: a!, endChapter: c)
        }
        if ref.endChapter == ref.chapter { ref.endChapter = nil }
        if ref.endVerse != nil, ref.endVerse == ref.verse, ref.endChapter == nil { ref.endVerse = nil }
        if let problem = check(ref, book) { return .problem(problem) }
        return .passage(ref)
    }

    /// A piece of prose: words, or a reference in it to open.
    enum TextPiece: Equatable {
        case text(String)
        case passage(String, PassageRef)
    }

    private static let inText = try! NSRegularExpression(pattern:
        #"(?<![\w\d])((?:[1-3]\s?)?[A-Z][a-z]{0,14}\.?(?:\s(?:of\s)?[A-Z][a-z]+)?)\s?(\d{1,3}):(\d{1,3})((?:\s?[-–]\s?\d{1,3}(?::\d{1,3})?(?![\d:]))?(?:\s*[,;]\s*\d{1,3}(?::\d{1,3})?(?:\s?[-–]\s?\d{1,3})?(?![\d:]|\s+[A-Z]))*)"#)
    /// One carried-on piece: ", 23", "; 9:4", ", 16-17" (never "; 2 Cor", which starts a book).
    private static let carried = try! NSRegularExpression(pattern: #"(\s*[,;]\s*)(\d{1,3})(?::(\d{1,3}))?(?:\s?[-–]\s?(\d{1,3}))?(?![\d:]|\s+[A-Z])"#)
    private static let rangeHead = try! NSRegularExpression(pattern: #"^\s?[-–]\s?(\d{1,3})(?::(\d{1,3}))?"#)

    /// Scripture references inside prose ("Ga 4:5; Ro 8:15,23; 9:4; Eph 1:5"), as words and passages
    /// for making them links (src/references.ts `referencesInText`). The book carries on through
    /// "; 9:4" and the chapter through ",23"; a piece is a passage only when `parse` accepts it, so
    /// ordinary words stay words.
    static func inText(_ text: String, books: [(name: String, chapters: Int)]) -> [TextPiece] {
        let ns = text as NSString
        var out: [TextPiece] = [], last = 0
        func passage(_ s: String) -> PassageRef? {
            if case .passage(let ref)? = parse(s, books: books) { return ref }
            return nil
        }
        for m in inText.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            func group(_ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
            var name = group(1)
            if name.hasSuffix(".") { name.removeLast() }
            var start = m.range.location
            var chapter = group(2)
            let verse = group(3)
            var first = passage("\(name) \(chapter):\(verse)")
            if first == nil, let space = name.firstIndex(where: \.isWhitespace) {
                // "See Ro 8:14": the capitalised word before the book isn't part of it. A line break
                // counts too: a verse Add to note puts in a note ends "…the Spirit.\nRomans 8:4 (NASB95)".
                let word = String(name[...space])
                if !(word.count == 2 && "123".contains(word.first!)) {
                    name = String(name.dropFirst(word.count))
                    start += (word as NSString).length
                    first = passage("\(name) \(chapter):\(verse)")
                }
            }
            guard let first else { continue }
            if start > last { out.append(.text(ns.substring(with: NSRange(location: last, length: start - last)))) }
            let tail = group(4) as NSString
            let end = m.range.location + m.range.length
            // The first passage, with its range when one follows at once.
            let range = rangeHead.firstMatch(in: tail as String, range: NSRange(location: 0, length: tail.length))
            func rangeGroup(_ i: Int) -> String? {
                guard let range, range.range(at: i).location != NSNotFound else { return nil }
                return tail.substring(with: range.range(at: i))
            }
            let to = range == nil ? "" : "-\(rangeGroup(1)!)" + (rangeGroup(2).map { ":\($0)" } ?? "")
            let head = passage("\(name) \(chapter):\(verse)\(to)")
            let headEnd = end - tail.length + (range?.range.length ?? 0)
            if rangeGroup(2) != nil { chapter = rangeGroup(1)! }  // carried pieces after "8:38–9:2" are in chapter 9
            out.append(.passage(ns.substring(with: NSRange(location: start, length: headEnd - start)), head ?? first))
            var current = Int(chapter) ?? 0
            let rest = tail.substring(from: range?.range.length ?? 0) as NSString
            for piece in carried.matches(in: rest as String, range: NSRange(location: 0, length: rest.length)) {
                func pieceGroup(_ i: Int) -> String? { piece.range(at: i).location == NSNotFound ? nil : rest.substring(with: piece.range(at: i)) }
                let separator = pieceGroup(1) ?? ""
                out.append(.text(separator))
                let (c, v) = pieceGroup(3) != nil ? (Int(pieceGroup(2)!) ?? 0, Int(pieceGroup(3)!) ?? 0) : (current, Int(pieceGroup(2)!) ?? 0)
                current = c
                let label = (rest.substring(with: piece.range) as NSString).substring(from: (separator as NSString).length)
                if let ref = passage("\(name) \(c):\(v)" + (pieceGroup(4).map { "-\($0)" } ?? "")) {
                    out.append(.passage(label, ref))
                } else {
                    out.append(.text(label))
                }
            }
            last = end
        }
        if last < ns.length { out.append(.text(ns.substring(from: last))) }
        return out
    }

    static func check(_ ref: PassageRef, _ book: (name: String, chapters: Int)) -> String? {
        let chapters = "\(book.name) has \(book.chapters) chapter\(book.chapters == 1 ? "" : "s")."
        if book.chapters < 1 || !(1...book.chapters).contains(ref.chapter) { return chapters }
        if let end = ref.endChapter, !(ref.chapter...book.chapters).contains(end) { return chapters }
        if (ref.verse ?? 1) < 1 || (ref.endVerse ?? 1) < 1 { return "Verse numbers start at 1." }
        if ref.endChapter == nil, let verse = ref.verse, (ref.endVerse ?? verse) < verse { return "The range ends before it starts." }
        return nil
    }
}
