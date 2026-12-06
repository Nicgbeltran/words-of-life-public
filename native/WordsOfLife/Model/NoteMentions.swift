import Foundation

/// The verses a note names in its words, apart from its own: pasted from the reader (Copy
/// selection and Add to note write "Romans 8:28 (NASB95)" under the words) or typed ("see Eph
/// 1:11"), or pasted onto the page of one of its drawings (DrawingTexts). The note shows at those
/// verses too, and each counts as a link between the note's verses and those. They are read from
/// the note's current words, so taking a reference out takes the link away; nothing more is
/// stored or synced.
enum NoteMentions {
    /// Only his own prose files a note by mention. Marked quotations offer explicit Attach instead.
    static func passages(in body: String, books: [(name: String, chapters: Int)], own: Daily.Passage? = nil,
                         lastVerse: ((String, Int) -> Int?)? = nil) -> [Daily.Passage] {
        var found: [Daily.Passage] = []
        for case let .passage(_, ref) in References.inText(split(body).own, books: books) {
            guard let verse = ref.verse else { continue }
            let last = ref.endChapter ?? ref.chapter
            guard last >= ref.chapter, last <= 150 else { continue }
            for chapter in ref.chapter...last {
                let start = chapter == ref.chapter ? verse : 1
                let end = chapter == last ? max(start, ref.endVerse ?? verse) : max(start, lastVerse?(ref.book, chapter) ?? start)
                let passage = Daily.Passage(book: ref.book, chapter: chapter, start: start, end: end)
                if let own, overlaps(own, passage) { continue }
                if !found.contains(passage) { found.append(passage) }
            }
        }
        return found
    }

    static func suggestions(in body: String, books: [(name: String, chapters: Int)]) -> [PassageRef] {
        var found: [PassageRef] = []
        for case let .passage(_, ref) in References.inText(split(body).quoted, books: books) where ref.verse != nil {
            if !found.contains(ref) { found.append(ref) }
        }
        return found
    }

    private static func split(_ body: String) -> (own: String, quoted: String) {
        let source = body as NSString, own = NSMutableString(string: body)
        let quoted = NSMutableString(string: String(repeating: " ", count: source.length))
        var ranges: [NSRange] = []
        var opening: Int?, depth = 0
        for index in 0..<source.length {
            if source.character(at: index) == 0x201C {
                if depth == 0 { opening = index }
                depth += 1
            } else if source.character(at: index) == 0x201D, depth > 0 {
                depth -= 1
                if depth == 0, let start = opening { ranges.append(NSRange(location: start, length: index - start + 1)) }
            }
        }
        for pattern in [#""[^"]*""#, #"(?m)^[ \t]*>[^\n]*"#] {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                ranges += regex.matches(in: body, range: NSRange(location: 0, length: source.length)).map(\.range)
            }
        }
        // Quotation.text's attribution belongs to the marked quotation immediately above it.
        if let regex = try? NSRegularExpression(pattern: #"[”"][ \t]*\n—[^\n]*"#) {
            ranges += regex.matches(in: body, range: NSRange(location: 0, length: source.length)).map(\.range)
        }
        for range in ranges {
            let words = source.substring(with: range)
            quoted.replaceCharacters(in: range, with: words)
            own.replaceCharacters(in: range, with: String(repeating: " ", count: range.length))
        }
        return (own as String, quoted as String)
    }

    static func overlaps(_ a: Daily.Passage, _ b: Daily.Passage) -> Bool {
        a.book == b.book && a.chapter == b.chapter && a.start <= b.end && b.start <= a.end
    }

    /// The words to paste for a selection: the quote, then its reference, as the web app copies them.
    static func quoted(_ anchor: Anchor) -> String {
        anchor.fullQuote + "\n" + anchor.reference + (anchor.isScripture ? " (\(StudyBible.id))" : "")
    }

    /// `quoted` added at the end of a note's words, after a blank line.
    static func appending(_ anchor: Anchor, to body: String) -> String {
        let trimmed = body.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        return trimmed.isEmpty ? quoted(anchor) : trimmed + "\n\n" + quoted(anchor)
    }
}
