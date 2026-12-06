import Foundation

/// Where the commentators differ on a verse (decision 90): two to four real questions they answer
/// differently, each answer with the works that give it and, for each work, its own words. They're
/// prepared ahead (by Claude, or a model chosen later; server/differ.py checks every quote against
/// the library and writes differ.sqlite3 in the data home, which ReferenceSync takes to the iPad
/// and iPhone), never made up in the app. The app checks again: a work is named only when its quote
/// is in its text on the verse here, an answer only with a work left, a question only with two
/// answers left. So a library rebuilt since, or a wrong attribution, shows less, never something
/// the work doesn't say.
enum Differences {
    struct Work: Hashable, Codable, Sendable {
        var source: String
        var quote: String
        /// The note of the work the quote was found in (its comment id), once checked; not stored.
        var comment: String? = nil

        enum CodingKeys: String, CodingKey { case source, quote }
    }

    /// One of a work's notes as its card shows it: what a quote must be found inside.
    struct Note: Hashable, Sendable {
        var id: String
        var text: String
    }

    struct Answer: Hashable, Codable, Sendable {
        var answer: String
        var works: [Work]
    }

    struct Question: Hashable, Codable, Identifiable, Sendable {
        var question: String
        var answers: [Answer]
        var id: String { question }
    }

    struct Found: Equatable, Sendable {
        var questions: [Question]
        /// Who prepared them ("claude-opus-5-5"), and when ("2026-10-15").
        var madeBy: String
        var madeOn: String
    }

    static let fileName = "differ.sqlite3"

    /// The questions prepared on exactly these verses, unchecked (nil: none, or no file).
    static func on(_ place: VersePlace, folder: URL = ReferenceData.folder) -> Found? {
        // One kept connection (KeptReaders): this opened the file afresh for every verse read.
        guard let db = KeptReaders.reader(for: folder.appending(path: fileName)) else { return nil }
        var found: Found?
        db.query("SELECT questions,made_by,made_on FROM differences WHERE book=? AND chapter=? AND start=? AND end=?",
                 [place.book, place.chapter, place.start, place.end]) { r in
            guard let questions = try? JSONDecoder().decode([Question].self, from: Data(r.text(0).utf8)) else { return }
            found = Found(questions: questions, madeBy: r.text(1), madeOn: r.text(2))
        }
        return found
    }

    /// Only what each work's notes here bear out (`notes`: the notes each work's card shows, by
    /// source id). A quote must be inside one note (never across two run together), and the work
    /// keeps which note it was, so its card opens there.
    static func checked(_ found: Found, notes: [String: [Note]]) -> Found? {
        let haystacks = notes.mapValues { $0.map { (id: $0.id, text: normalized($0.text)) } }
        let questions: [Question] = found.questions.compactMap { q in
            let answers: [Answer] = q.answers.compactMap { a in
                let works: [Work] = a.works.compactMap { w in
                    let quote = normalized(w.quote)
                    guard quote.count >= 8, let note = haystacks[w.source]?.first(where: { $0.text.contains(quote) }) else { return nil }
                    return Work(source: w.source, quote: w.quote, comment: note.id)
                }
                return works.isEmpty ? nil : Answer(answer: a.answer, works: works)
            }
            return answers.count >= 2 ? Question(question: q.question, answers: answers) : nil
        }
        return questions.isEmpty ? nil : Found(questions: questions, madeBy: found.madeBy, madeOn: found.madeOn)
    }

    /// For comparing a quote with a text: lower case, one kind of quotation mark and dash, single spaces.
    static func normalized(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        var space = false
        for c in text.lowercased() {
            if c.isWhitespace { space = true; continue }
            if space, !out.isEmpty { out.append(" ") }
            space = false
            switch c {
            case "“", "”", "„", "«", "»": out.append("\"")
            case "‘", "’", "‚", "`": out.append("'")
            case "—", "–", "‑": out.append("-")
            default: out.append(c)
            }
        }
        return out
    }

    /// Where a quote starts and ends in a text, for marking it when the card opens at it: the whole
    /// quote, compared as `normalized` compares (spaces, marks and case may differ), mapped back to
    /// the text's own characters.
    static func range(of quote: String, in text: String) -> Range<String.Index>? {
        if let exact = text.range(of: quote, options: [.caseInsensitive]) { return exact }
        // The normalized text, with where each of its characters came from.
        var folded: [Character] = [], from: [String.Index] = []
        var space: String.Index?
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if c.isWhitespace {
                if space == nil { space = i }
            } else {
                if let s = space, !folded.isEmpty { folded.append(" "); from.append(s) }
                space = nil
                for f in normalized(String(c)) { folded.append(f); from.append(i) }
            }
            i = text.index(after: i)
        }
        let target = Array(normalized(quote))
        guard !target.isEmpty, target.count <= folded.count else { return nil }
        for start in 0...(folded.count - target.count) where folded[start] == target[0] {
            if Array(folded[start..<(start + target.count)]) == target {
                let last = from[start + target.count - 1]
                return from[start]..<text.index(after: last)
            }
        }
        return nil
    }
}
