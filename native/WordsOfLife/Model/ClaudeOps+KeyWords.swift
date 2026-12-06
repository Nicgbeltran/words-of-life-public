import Foundation

/// Claude's ops for a word highlighted through a book (lane w1-inductive, docs/claude-ops.md):
/// - `highlightEveryOccurrence`: an ordinary highlight at every place the word is in the book (by its
///   Greek or Hebrew word, the English word where a verse has no links), all in one Highlight change,
///   never restyling a highlight already there; keeps the word for later offers unless `keep` is
///   false. With the file's `dry_run` it only reports the places.
/// - `highlightThroughBook`: keeps the word (no highlights made), or with `stop` puts it away; its
///   highlights always stay.
/// The word: `passage` and `words` (one word in one verse: its Greek or Hebrew comes from there), or
/// `book` and `word` (and `strong`; without it, the original word most often behind that English
/// word in the book). `match`: `greek`/`hebrew`/`original` or `english`. The look: `meaning`, or
/// `color` and `style`. Nothing is deleted for good.
extension ClaudeOps {
    static let keyWordOpNames: Set<String> = ["highlightEveryOccurrence", "highlightThroughBook"]

    func checkKeyWordOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        let allowed: Set<String> = name == "highlightEveryOccurrence"
            ? ["op", "passage", "words", "occurrence", "book", "word", "strong", "match", "meaning", "color", "style", "from", "skip", "keep", "notebook"]
            : ["op", "passage", "words", "occurrence", "book", "word", "strong", "match", "meaning", "color", "style", "stop"]
        if let unknown = Set(op.keys).subtracting(allowed).sorted().first {
            throw Problem.message("\(name) doesn't take “\(unknown)”")
        }
        let target = try keyWordTarget(op)
        if name == "highlightThroughBook", (op["stop"] as? Bool) == true {
            guard let row = actions.markedWords(book: target.book).first(where: { $0.target.key == target.key }) else {
                return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "“\(target.word)” isn't highlighted through \(target.book)"), run: nil)
            }
            return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Stop offering “\(row.word)” through \(row.book) (its highlights stay)")) {
                try actions.stopOffering(row)
                return Outcome(index: index, op: name, status: "did", detail: "Stopped offering “\(row.word)” through \(row.book); every highlight stays",
                               made: ["word": row.uid])
            }
        }
        let look = try keyWordLook(op, plan: plan)
        if name == "highlightThroughBook" {
            if let row = actions.markedWords(book: target.book).first(where: { $0.target.key == target.key }), row.look == look {
                return Step(outcome: Outcome(index: index, op: name, status: "skip", detail: "“\(target.word)” is highlighted through \(target.book) so already"), run: nil)
            }
            return Step(outcome: Outcome(index: index, op: name, status: "did", detail: "Keep “\(target.word)” highlighted through \(target.book)")) {
                let row = try actions.saveMarkedWord(target, look: look)
                return Outcome(index: index, op: name, status: "did", detail: "Kept “\(row.word)” highlighted through \(row.book)", made: ["word": row.uid])
            }
        }

        // highlightEveryOccurrence
        let from = try keyWordFrom(op["from"])
        let skip = try keyWordSkip(op["skip"], book: target.book)
        let keep = (op["keep"] as? Bool) ?? true
        let notebookUID: String?
        if let nb = (op["notebook"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !nb.isEmpty, nb.lowercased() != "none" {
            guard let found = actions.fetch(Notebook.self).first(where: { $0.deletedAt == nil && $0.name.caseInsensitiveCompare(nb) == .orderedSame }) else {
                throw Problem.message("No notebook named “\(nb)”")
            }
            notebookUID = found.uid
        } else { notebookUID = nil }
        let checked = actions.keyWordPlan(target, look: look, library: model.library, reference: model.reference, from: from)
        let wanted = checked.toDo.filter { !skip.contains("\($0.chapter):\($0.verse)") }
        guard wanted.count <= KeyWordFinder.most else {
            throw Problem.message("That's \(wanted.count) places, more than \(KeyWordFinder.most) at once; give “from” to go by chapters")
        }
        let how = target.matchesByOriginal ? "the \(target.language) word \(target.original.isEmpty ? (target.strong ?? "") : target.original)" : "the English word"
        let refs = wanted.prefix(8).map { $0.reference(target.book) }.joined(separator: ", ") + (wanted.count > 8 ? ", …" : "")
        let english = target.matchesByOriginal && checked.byEnglish > 0 ? " (\(checked.byEnglish) by the English word, where a verse has no links)" : ""
        if wanted.isEmpty, !keep || actions.markedWords(book: target.book).contains(where: { $0.target.key == target.key && $0.look == look }) {
            return Step(outcome: Outcome(index: index, op: name, status: "skip",
                                         detail: "Every place of “\(target.word)” in \(target.book) is highlighted so already"), run: nil)
        }
        for place in wanted { plan.touched.insert("\(target.book)|\(place.chapter)") }
        return Step(outcome: Outcome(index: index, op: name, status: "did",
                                     detail: "Highlight \(wanted.count) places of “\(target.word)” in \(target.book) by \(how)\(english): \(refs)")) {
            // Found again now: a chapter changed since the check is found afresh, never written stale.
            let fresh = actions.keyWordPlan(target, look: look, library: model.library, reference: model.reference, from: from)
            let skipIDs = Set(fresh.places.filter { skip.contains("\($0.chapter):\($0.verse)") }.map(\.id))
            let result = try actions.highlightEveryOccurrence(fresh, look: look, skip: skipIDs, library: model.library, notebookUID: notebookUID)
            var made: [String: String] = result.action.map { ["change": $0] } ?? [:]
            if keep { made["word"] = try actions.saveMarkedWord(target, look: look).uid }
            return Outcome(index: index, op: name, status: "did",
                           detail: "Highlighted \(result.made.count) places of “\(target.word)” in \(target.book)"
                               + (result.skipped > 0 ? " (\(result.skipped) highlighted so already)" : "")
                               + "; one Undo highlight change takes them back", made: made)
        }
    }

    // MARK: Values

    private func text(_ op: [String: Any], _ key: String) -> String? {
        guard let value = op[key] as? String else { return nil }
        let t = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    func keyWordTarget(_ op: [String: Any]) throws -> KeyWordTarget {
        let wanted = text(op, "match")?.lowercased()
        guard wanted == nil || ["greek", "hebrew", "original", "english"].contains(wanted!) else {
            throw Problem.message("“match” is greek, hebrew, original or english")
        }
        let english = wanted == "english"
        var book: String, word: String, strong: String?
        if let passage = text(op, "passage") {
            guard let words = text(op, "words") else { throw Problem.message("Give the one word (“words”) in the passage") }
            var given: [String: Any] = ["passage": passage, "words": words]
            if let occurrence = op["occurrence"] { given["occurrence"] = occurrence }
            let anchor = try anchor(given)
            guard StudyActions.isOneWord(anchor) else { throw Problem.message("Give one word of one verse, e.g. “Spirit” in Rom 8:9") }
            book = anchor.book; word = anchor.quote
            strong = english ? nil : model.keyWordStrong(anchor)
        } else {
            guard let name = text(op, "book"), let given = text(op, "word") else {
                throw Problem.message("Give `passage` and `words` (one word), or `book` and `word`")
            }
            guard !given.contains(where: \.isWhitespace), (1...60).contains(given.count) else { throw Problem.message("“word” is one word") }
            guard let found = model.books.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.name
                    ?? (try? passage(name + " 1"))?.book else { throw Problem.message("“\(name)” isn't a book of the Bible here") }
            book = found; word = given
            if english {
                strong = nil
            } else if let s = text(op, "strong") {
                guard let normal = ReferenceData.normalized(s) else { throw Problem.message("“strong” is a Strong's number such as G4151") }
                strong = String(normal.prefix(5))
            } else {
                strong = mostLinked(word, book: book)
            }
        }
        if wanted == "greek" || wanted == "hebrew" || wanted == "original", strong == nil {
            throw Problem.message("No Greek or Hebrew word is linked to “\(word)” here; give match english")
        }
        let original = strong.map { model.keyWordOriginal($0) } ?? ""
        return KeyWordTarget(book: book, word: word, strong: strong, match: strong == nil ? .english : .original, original: original)
    }

    /// The original word most often behind an English word in a book.
    private func mostLinked(_ word: String, book: String) -> String? {
        var counts: [String: Int] = [:]
        let links = KeyWordLinks(reference: model.reference)
        for chapter in StudyActions.keyWordChapters(book, library: model.library) {
            guard let alignment = links.chapter(chapter) else { continue }
            for verse in chapter.verses {
                guard let verseLinks = alignment.verses[verse.number] else { continue }
                let ns = verse.text as NSString
                for (i, range) in NasbWords.words(in: verse.text).enumerated()
                where KeyWordFinder.matchesEnglish(ns.substring(with: range), word) {
                    if let strong = verseLinks[i]?.strong, !strong.isEmpty { counts[String(strong.prefix(5)), default: 0] += 1 }
                }
            }
        }
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    func keyWordLook(_ op: [String: Any], plan: Plan) throws -> KeyWordLook {
        if let reference = text(op, "meaning") {
            let meaning = try meaningValue(reference, plan: plan)
            if meaning.removed { throw Problem.message("Restore this meaning before using it") }
            let look = KeyWordLook(color: meaning.color, style: meaning.style, meaningUID: meaning.uid)
            try StudyActions.checkKeyWordLook(look)
            return look
        }
        let look = KeyWordLook(color: text(op, "color")?.lowercased() ?? "gold", style: text(op, "style") ?? "fill", meaningUID: nil)
        try StudyActions.checkKeyWordLook(look)
        return look
    }

    /// "8:9" or "8" (that chapter's first verse).
    func keyWordFrom(_ value: Any?) throws -> (chapter: Int, verse: Int)? {
        guard let value, !(value is NSNull) else { return nil }
        let parts = "\(value)".split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard (1...2).contains(parts.count), let chapter = parts[0], chapter > 0 else { throw Problem.message("“from” is a chapter and verse such as 8:9") }
        let verse = parts.count == 2 ? parts[1] : 1
        guard let verse, verse > 0 else { throw Problem.message("“from” is a chapter and verse such as 8:9") }
        return (chapter, verse)
    }

    /// Verses to leave alone ("Rom 8:16"), as "chapter:verse".
    private func keyWordSkip(_ value: Any?, book: String) throws -> Set<String> {
        guard let value, !(value is NSNull) else { return [] }
        guard let list = value as? [String] else { throw Problem.message("“skip” is a list of verses such as Rom 8:16") }
        var out = Set<String>()
        for item in list {
            let ref = try passage(item)
            guard ref.book == book, let verse = ref.verse, ref.endChapter == nil else {
                throw Problem.message("“\(item)” isn't one verse of \(book)")
            }
            for v in verse...(ref.endVerse ?? verse) { out.insert("\(ref.chapter):\(v)") }
        }
        return out
    }
}
