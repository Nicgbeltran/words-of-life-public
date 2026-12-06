import Foundation

/// Words from a work in the library put into a note with where they come from (docs/newcomer-
/// walkthrough.md idea 42): the excerpt in quotation marks, then a line naming the work and the
/// place in it ("— Matthew Henry's Commentary, on Romans 8:28"). Plain note text, as a passage
/// added with Add to note is, so the web app, `wol` and the archive read it unchanged; it's saved
/// through the note's revisions like any other words.
struct Quotation: Equatable {
    /// The excerpt, as the work has it (trimmed to the part wanted).
    var words: String
    /// The work's title, which names its writer in most cases ("Matthew Henry's Commentary").
    var work: String
    /// Where in it: "on Romans 8:28", "on ἀγαπάω (G0025)".
    var place: String

    /// The lines the note gets.
    var text: String {
        let w = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.marked(w) + "\n— " + work + (place.isEmpty ? "" : ", " + place)
    }

    /// Words in double quotation marks, with no mark added where the words already open or close
    /// with one: NASB95's John 10:11 opens with Jesus's own “, so a note on it showed ““I am the
    /// good shepherd…” (2026-10-06). The words themselves are never changed; a single mark (‘ ’)
    /// still gets a double one around it, as a quotation within a quotation does. No words (a
    /// sermon's own page is on no words) get no marks, never an empty “”.
    /// Only curly marks count: a straight " in the library's texts is an inner quotation's.
    static func marked(_ words: String) -> String {
        guard !words.isEmpty else { return "" }
        let opens = words.first == "“"
        let closes = words.count > 1 && words.last == "”"
        return (opens ? "" : "“") + words + (closes ? "" : "”")
    }

    /// The words selected in the Quote window's text (QuoteWordsEditor), spaces at either end left
    /// off: what's quoted when any are selected. Nil for a cursor, only spaces, or a range the text
    /// no longer has.
    static func selectedWords(in text: String, _ range: Range<String.Index>) -> String? {
        guard !range.isEmpty, range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex else { return nil }
        let words = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? nil : words
    }

    /// At the end of a note's words, after a blank line (as Add to note puts a passage).
    static func appending(_ q: Quotation, to body: String) -> String {
        let trimmed = body.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        return trimmed.isEmpty ? q.text : trimmed + "\n\n" + q.text
    }

    /// "on Romans 8:28", "on Romans 8:28–30", "on Romans 8:12 and following", "on Romans 8".
    static func place(book: String, chapter: Int, verse: Int, last: Int) -> String {
        let name = book == "Psalms" ? "Psalm" : book
        if verse <= 1 && last >= 999 { return "on \(name) \(chapter)" }
        if last >= 999 { return "on \(name) \(chapter):\(verse) and following" }
        return "on \(name) \(chapter):\(verse)" + (last > verse ? "–\(last)" : "")
    }

    /// The source's own words matching `words` (any case and spacing, curly or straight quotes),
    /// or nil when they aren't in it.
    static func find(_ words: String, in text: String) -> String? {
        let pattern = NoteFilter.fold(words).split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
            .joined(separator: #"\s+"#)
        guard !pattern.isEmpty, let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        // Each character folded keeps its length in UTF-16, so a match's range is the source's too.
        let folded = text.map { c -> String in
            let s = String(c), f = NoteFilter.fold(s)
            return f.utf16.count == s.utf16.count ? f : s
        }.joined()
        guard let match = regex.firstMatch(in: folded, range: NSRange(location: 0, length: (folded as NSString).length)) else { return nil }
        return (text as NSString).substring(with: match.range)
    }
}
