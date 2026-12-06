import Foundation

/// What a word means, for a reader who knows no Greek or Hebrew (lane word-study-learner): the
/// dictionary's meaning that fits the verse it was chosen in, the plain article that says what the
/// word is getting at, the few verses shown before Every use, and the Careful lines. Every sentence
/// shown comes from a named source (UBS, Translation Words) or from PlainGrammar's fixed wording;
/// nothing here writes a definition.
enum WordMeaning {
    /// The UBS meaning the page leads with.
    enum Here: Equatable {
        /// The meanings whose verses include this one (usually one).
        case here([OpenLibrary.Sense])
        /// The word has one meaning in the dictionary.
        case only(OpenLibrary.Sense)
        /// Several meanings, none listing this verse: the most used two.
        case canMean([OpenLibrary.Sense])
        case none

        var senses: [OpenLibrary.Sense] {
            switch self {
            case .here(let s), .canMean(let s): s
            case .only(let s): [s]
            case .none: []
            }
        }
        /// "Means here", or "It can mean" when the dictionary doesn't say which.
        var label: String {
            switch self {
            case .canMean: "It can mean"
            default: "Means here"
            }
        }
        /// The glosses, for the word card's line ("loyalty, faithfulness, devotion").
        var glosses: String {
            let s = senses
            if case .canMean = self { return s.map { $0.glosses.first ?? $0.lemma }.joined(separator: "; or ") }
            return s.map { $0.glosses.isEmpty ? $0.lemma : $0.glosses.joined(separator: ", ") }.joined(separator: "; ")
        }
    }

    static func here(_ senses: OpenLibrary.Senses?) -> Here {
        guard let all = senses?.senses, !all.isEmpty else { return .none }
        let marked = all.filter(\.here)
        if !marked.isEmpty { return .here(marked) }
        if all.count == 1 { return .only(all[0]) }
        return .canMean(Array(all.sorted { $0.count > $1.count }.prefix(2)))
    }

    /// A UBS definition as the page shows it: its leading "= " gone ("= state in which…").
    static func definition(_ sense: OpenLibrary.Sense) -> String {
        var d = sense.definition.trimmingCharacters(in: .whitespaces)
        if d.hasPrefix("=") { d = String(d.dropFirst()).trimmingCharacters(in: .whitespaces) }
        return d
    }

    // MARK: - The plain article (Translation Words)

    /// The checked Translation Words article for the meaning that applies (WordArticles.checked):
    /// shown only when the one meaning here is the meaning the article was checked against (or, with
    /// no verse, when that is the word's usual meaning). Never for two meanings in one verse (John
    /// 3:8's wind and Spirit), never where the dictionary doesn't say which meaning fits. Titles
    /// matched by rule alone chose wrong articles (Codex, 2026-10-19: a person's age for Matthew
    /// 12:32's "age", the creator for Dagon in Judges 16:23), so each pair was checked by reading.
    static func checkedArticle(_ strong: String, meaning: Here, senses: OpenLibrary.Senses?, hasVerse: Bool,
                               table: [String: WordArticles.Entry] = WordArticles.checked) -> WordArticles.Entry? {
        guard let bare = OpenLibrary.bareStrong(strong), let entry = table[bare] else { return nil }
        let applies: OpenLibrary.Sense?
        switch meaning {
        case .here(let s): applies = s.count == 1 ? s[0] : nil
        case .only(let s): applies = s
        case .canMean: applies = hasVerse ? nil : senses?.senses.max { $0.count < $1.count }
        case .none: applies = nil
        }
        // The meaning by its entry and number: a number alone names two meanings where a Strong's
        // number covers two words (H4135: מול "circumcise" and מלל "wither", both meaning 0).
        guard let applies, applies.ord == entry.sense, applies.lemma == entry.lemma else { return nil }
        return entry
    }

    /// What it's getting at for a word where it was chosen: its meanings read from the library (the
    /// one here marked), the checked article if that meaning is its, and the article's opening. The
    /// word study goes through this (WordStudyMemo caches it); so do the tests, against a made-up
    /// library.
    static func gettingAt(_ strong: String, at place: ReferenceData.Place?, library: OpenLibrary,
                          table: [String: WordArticles.Entry] = WordArticles.checked) -> (row: OpenLibrary.ArticleRow, lead: String, more: Bool)? {
        let senses = library.senses(strong, at: place)
        guard let entry = checkedArticle(strong, meaning: here(senses), senses: senses, hasVerse: place != nil, table: table) else { return nil }
        return library.plainArticle(title: entry.title, opening: entry.opening)
    }

    /// The article's opening: its definition paragraph and the bullets that follow it, without the
    /// translators' advice; `more` when the article goes on.
    static func lead(_ text: String, limit: Int = 520) -> (text: String, more: Bool) {
        var body = text
        if let r = body.range(of: "Definition:") { body = String(body[r.upperBound...]) }
        var kept: [String] = []
        var started = false
        for raw in body.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { if started && kept.last?.hasPrefix("•") == true { break }; continue }
            if line.hasPrefix("Translation Suggestions") || line.hasPrefix("(See also") || line.hasPrefix("Bible References") { break }
            started = true
            let sentence = line.hasPrefix("•") ? String(line.dropFirst()).trimmingCharacters(in: .whitespaces) : line
            // Advice to translators isn't about the word.
            if sentence.range(of: #"\btranslat"#, options: [.regularExpression, .caseInsensitive]) != nil, !kept.isEmpty { continue }
            kept.append(line.hasPrefix("•") ? "• " + sentence : sentence)
        }
        var out = ""
        for piece in kept {
            let plain = piece.hasPrefix("• ") ? String(piece.dropFirst(2)) : piece
            if !out.isEmpty, out.count + plain.count > limit { return (out, true) }
            out += (out.isEmpty ? "" : " ") + plain
        }
        let whole = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return (out, out.count + 40 < whole.count)
    }

    // MARK: - Where else

    /// The verses shown before Every use: this book's first (up to two), then one from each other
    /// book in the order given (the Bible's), the verse it was chosen in left out; at most `limit`.
    /// With `preferring` (the verses of the meaning here), only those while there are enough.
    static func chosenUses(_ places: [ReferenceData.Place], here: ReferenceData.Place?, preferring: Set<String> = [],
                           limit: Int = 6) -> [ReferenceData.Place] {
        let same = places.filter { preferring.contains($0.id) && $0.id != here?.id }
        let places = Set(same.map(\.id)).count >= limit ? same : places
        var seen = Set<String>()
        let others = places.filter { p in
            guard p.id != here?.id, seen.insert(p.id).inserted else { return false }
            return true
        }
        var chosen = Array(others.filter { $0.book == here?.book }.prefix(2))
        var books = Set(chosen.map(\.book))
        for p in others where chosen.count < limit && p.book != here?.book && books.insert(p.book).inserted {
            chosen.append(p)
        }
        // Few books: fill from the rest in order.
        for p in others where chosen.count < limit && !chosen.contains(p) { chosen.append(p) }
        let order = Dictionary(others.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        return chosen.sorted { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }
    }

    /// "34 times in 6 books, all in the New Testament; most in Revelation (12) and Luke (9)."
    static func usedLine(uses: Int, books: [(name: String, count: Int)], testament: String?) -> String {
        var line = "\(uses.formatted()) time\(uses == 1 ? "" : "s") in \(books.count) book\(books.count == 1 ? "" : "s")"
        if let testament { line += ", all in the \(testament)" }
        let top = books.sorted { $0.count > $1.count }.prefix(2).filter { $0.count > 1 }
        if books.count > 2, !top.isEmpty {
            line += "; most in " + top.map { "\($0.name) (\($0.count))" }.joined(separator: " and ")
        }
        return line + "."
    }

    // MARK: - Careful

    enum Careful: String, CaseIterable {
        case aorist, oneMeaning, parts

        /// The line's words; `who` names the source that explains the word from its parts, if one does
        /// (the line also shows for Built from's parts, lane word-parts).
        func text(who: String = "") -> String {
            switch self {
            case .aorist: PlainGrammar.Careful.aorist.text
            case .oneMeaning: "A verse uses one of these meanings, not all of them at once."
            case .parts: (who.isEmpty ? "" : "\(who) explains this word from its parts. ") + WordParts.caution
            }
        }
        /// "Got it" for this line, on this device.
        var storageKey: String { "wordStudy.careful.\(rawValue)" }
    }

    /// A note that explains the word from its parts ("A word compounded of the preposition …").
    static func arguesFromParts(_ text: String) -> Bool {
        text.range(of: #"\b(compounded of|compound of|compounded from|literally,? “|lit\.,)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// What it's getting at, kept per word and place (the word study's memo holds one): the same word
/// at another verse is looked up again, never given the first place's answer.
final class GettingAtCache {
    typealias Found = (row: OpenLibrary.ArticleRow, lead: String, more: Bool)
    private var found: [String: Found?] = [:]
    private let table: [String: WordArticles.Entry]

    init(table: [String: WordArticles.Entry] = WordArticles.checked) { self.table = table }

    func gettingAt(_ strong: String, at place: ReferenceData.Place?, library: OpenLibrary) -> Found? {
        let key = "\(strong)|\(place?.id ?? "")"
        if let cached = found[key] { return cached }
        let answer = WordMeaning.gettingAt(strong, at: place, library: library, table: table)
        found[key] = .some(answer)
        return answer
    }

    /// What's been read for this word and place: nil until `read` has been, and then the answer, which may be none.
    func known(_ strong: String, at place: ReferenceData.Place?) -> Found?? { found["\(strong)|\(place?.id ?? "")"] }

    /// Reads on a worker: the article's lookup scans the articles by title, 208 of the word study's 492 busy samples
    /// on the main thread in its first open (lane speed-audit-15). The library's database is read-only and serialized.
    @MainActor func read(_ strong: String, at place: ReferenceData.Place?, library: OpenLibrary) async {
        let key = "\(strong)|\(place?.id ?? "")", table = table
        guard found[key] == nil else { return }
        let answer = await Task.detached(priority: .userInitiated) {
            WordMeaning.gettingAt(strong, at: place, library: library, table: table)
        }.value
        found[key] = .some(answer)
    }
}

extension OpenLibrary {
    /// A Translation Words article's opening, by its title and how its opening begins (WordArticles
    /// names both: Translation Words splits some titles by meaning, four articles called
    /// "Generation"); none when no article with that title opens so.
    func plainArticle(title: String, opening: String) -> (row: ArticleRow, lead: String, more: Bool)? {
        guard let db else { return nil }
        var ids: [Int] = []
        db.query("SELECT id FROM articles WHERE source='translation-words' AND title=? ORDER BY id", [title]) { ids.append($0.int(0)) }
        for id in ids {
            guard let article = article(id) else { continue }
            let lead = WordMeaning.lead(article.text)
            if !lead.text.isEmpty, lead.text.hasPrefix(opening) { return (article.row, lead.text, lead.more) }
        }
        return nil
    }

    /// The other words of a meaning's group (a UBS domain), those used most *with this meaning*
    /// first (γεννάω is in "Change Behavior" for "born again", a small part of its use), for Words
    /// like it; the domain page holds them all. Place notes ("mother > faithful (town)") are left out.
    func similarWords(strong: String, language: String, code: String, limit: Int = 4) -> [(strong: String, lemma: String, gloss: String)] {
        guard let db, let bare = Self.bareStrong(strong), !code.isEmpty else { return [] }
        var found: [(strong: String, lemma: String, gloss: String)] = []
        db.query("""
            SELECT d.strong,d.lemma,MIN(d.gloss) FROM domain_words d
            LEFT JOIN senses s ON s.strong=d.strong AND s.domains LIKE '%"' || d.code || '"%'
            WHERE d.language=? AND d.code=? AND d.strong<>? AND d.gloss NOT LIKE '%>%'
            GROUP BY d.strong,d.lemma ORDER BY SUM(LENGTH(s.refs)) DESC, d.lemma LIMIT ?
            """, [language, code, bare, limit]) { found.append((strong: $0.text(0), lemma: $0.text(1), gloss: Self.ubsText($0.text(2)))) }
        return found
    }
}
