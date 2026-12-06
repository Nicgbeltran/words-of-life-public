import Foundation

/// The Greek and Hebrew search run (OriginalSearch.swift reads the query): on wordstudy.sqlite3,
/// read only, through a connection of its own, so it runs on a worker while the main actor answers
/// taps (docs/ipad-reliability.md). server/original_search.py `search` gives Claude the same counts.
extension OriginalSearch {
    /// What the results are narrowed to by a tap: a book in the chart, a word found, a form.
    struct Filter: Hashable {
        var book: String?
        var strong: String?
        var form: FormKey?
        var isEmpty: Bool { book == nil && strong == nil && form == nil }
    }

    /// A form: a word's Strong's number and its parsing code.
    struct FormKey: Hashable {
        var strong: String
        var grammar: String
    }

    struct BookCount: Hashable, Identifiable {
        var book: String
        var count: Int
        var id: String { book }
    }

    /// A dictionary word found, with how many of the uses are it.
    struct Lemma: Hashable, Identifiable {
        var strong: String
        var lemma: String
        var translit: String
        var gloss: String
        var count: Int
        var id: String { strong }
    }

    /// A form found: its most used spelling, how many spellings it has (accents, prefixes), how often.
    struct Form: Hashable, Identifiable {
        var key: FormKey
        var spelling: String
        var spellings: Int
        var count: Int
        var id: String { key.strong + " " + key.grammar }
    }

    /// One use in a verse, with the NASB95 words linked to it (their places among the verse's words).
    struct Hit: Hashable, Identifiable {
        var position: Int
        var original: String
        var translit: String
        var gloss: String
        var strong: String
        var grammar: String
        var nasbWords: [Int] = []
        var id: Int { position }
        var hebrew: Bool { strong.hasPrefix("H") }
    }

    /// A verse's uses, and the hash of the NASB95 text their links were made for (nil: no links).
    struct VerseHits: Hashable, Identifiable {
        var book: String
        var chapter: Int
        var verse: Int
        var hits: [Hit]
        var nasbHash: String?
        var id: String { "\(book) \(chapter):\(verse)" }
        var passage: PassageRef { PassageRef(book: book, chapter: chapter, verse: max(1, verse)) }
    }

    struct Results: Hashable {
        var total = 0
        var verses = 0
        /// In the Bible's order.
        var byBook: [BookCount] = []
        /// The most used first.
        var lemmas: [Lemma] = []
        /// The most used first, at most `Engine.formLimit`; `formCount` is all of them.
        var forms: [Form] = []
        var formCount = 0
        var page: [VerseHits] = []
        /// Hints (a word spelled like a book: "To search in a book, put “in” before it").
        var notes: [String] = []
    }

    /// The opening of a search: what's typed in its field, and a book chosen (the debug scene's).
    struct Opening: Identifiable, Hashable {
        var query: String
        var book: String? = nil
        var filter: Filter? = nil
        var id: String { query + "|" + (book ?? "") }
    }

    final class Engine: @unchecked Sendable {
        static let pageSize = 60
        static let formLimit = 500
        /// The app's, on the reference folder (the Mac's data folder; Documents/Reference on iPhone and iPad).
        static let shared = Engine(folder: ReferenceData.folder)

        let folder: URL
        /// One search at a time: the connections and what's kept from them.
        private let lock = NSLock()
        private var words: SQLiteReader?
        private var links: SQLiteReader?
        private var codes: [(language: String, grammar: String)]?
        private var counts: [String: Int]?
        private var lexicon: (lemmas: [String: [String]], translits: [String: [String]], loose: [String: [String]])?
        private var forms: [String: Set<String>]?

        init(folder: URL) { self.folder = folder }

        /// A query's uses: counts, the books chart, the words and forms found, and the first `limit`
        /// verses. Each count leaves out its own choice, so the chart stays whole while a book is chosen.
        func search(_ query: Query, filter: Filter = Filter(), verses limit: Int = Engine.pageSize) throws -> Results {
            lock.lock()
            defer { lock.unlock() }
            let words = try open()
            let (strongs, notes) = try resolve(query, words)
            let codes = query.parsing ? matchingCodes(query, words) : nil
            var r = Results(notes: notes)
            let all = clause(query, strongs, codes, book: filter.book, strong: filter.strong, form: filter.form)
            words.query("SELECT COUNT(*), COUNT(DISTINCT w.book||' '||w.chapter||':'||w.verse) FROM words w WHERE \(all.sql)", all.args) {
                r.total = $0.int(0)
                r.verses = $0.int(1)
            }
            let byBook = clause(query, strongs, codes, book: nil, strong: filter.strong, form: filter.form)
            words.query("SELECT w.book, COUNT(*) FROM words w WHERE \(byBook.sql) GROUP BY w.book", byBook.args) {
                r.byBook.append(BookCount(book: $0.text(0), count: $0.int(1)))
            }
            r.byBook.sort { bookIndex[$0.book, default: 99] < bookIndex[$1.book, default: 99] }
            let lemmas = clause(query, strongs, codes, book: filter.book, strong: nil, form: nil)
            words.query("""
                SELECT w.strong, COUNT(*) AS n, IFNULL(l.lemma,''), IFNULL(l.translit,''), IFNULL(l.gloss,'')
                FROM words w LEFT JOIN lexicon l ON l.strong=w.strong WHERE \(lemmas.sql) GROUP BY w.strong ORDER BY n DESC, w.strong
                """, lemmas.args) {
                r.lemmas.append(Lemma(strong: $0.text(0), lemma: $0.text(2), translit: $0.text(3), gloss: $0.text(4), count: $0.int(1)))
            }
            let formsWhere = clause(query, strongs, codes, book: filter.book, strong: filter.strong, form: nil)
            var found: [FormKey: (count: Int, spellings: [String: Int])] = [:]
            words.query("SELECT w.strong, w.grammar, w.original, COUNT(*) FROM words w WHERE \(formsWhere.sql) GROUP BY w.strong, w.grammar, w.original",
                        formsWhere.args) {
                let key = FormKey(strong: $0.text(0), grammar: $0.text(1))
                found[key, default: (0, [:])].count += $0.int(3)
                found[key, default: (0, [:])].spellings[$0.text(2), default: 0] += $0.int(3)
            }
            let forms = found.map { key, value in
                // The most used spelling; between equals, the first in the alphabet, as Python's.
                let spelling = value.spellings.min { ($0.value, $1.key) > ($1.value, $0.key) }?.key ?? ""
                return Form(key: key, spelling: spelling, spellings: value.spellings.count, count: value.count)
            }.sorted { ($1.count, $0.key.strong, $0.key.grammar) < ($0.count, $1.key.strong, $1.key.grammar) }
            r.formCount = forms.count
            r.forms = Array(forms.prefix(Self.formLimit))
            r.page = verses(words, all, offset: 0, limit: limit)
            return r
        }

        /// More verses of the same search, from `offset`.
        func page(_ query: Query, filter: Filter, offset: Int, limit: Int = Engine.pageSize) throws -> [VerseHits] {
            lock.lock()
            defer { lock.unlock() }
            let words = try open()
            let (strongs, _) = try resolve(query, words)
            let codes = query.parsing ? matchingCodes(query, words) : nil
            return verses(words, clause(query, strongs, codes, book: filter.book, strong: filter.strong, form: filter.form),
                          offset: offset, limit: limit)
        }

        /// Reads what every search uses (the codes in use, each number's count, the dictionary's
        /// spellings folded), so the first search doesn't wait for it. On a worker, as a search sheet opens.
        func warm() {
            lock.lock()
            defer { lock.unlock() }
            guard let words = try? open() else { return }
            _ = matchingCodes(Query(text: "", words: [], languages: [], parsing: true, codes: false, parsings: 0), words)
            _ = try? resolve(Query(text: "", words: [Word(strong: "G0001", typed: "")], languages: ["G"], parsing: false, codes: false,
                                   parsings: 0), words)
            _ = dictionary(words)
        }

        // MARK: Reading

        private func open() throws -> SQLiteReader {
            if words == nil { words = SQLiteReader(folder.appending(path: "wordstudy.sqlite3")) }
            if links == nil { links = SQLiteReader(folder.appending(path: NasbWords.fileName)) }
            guard let words else { throw Problem(message: "The Greek and Hebrew words aren’t on this device yet (wordstudy.sqlite3).") }
            return words
        }

        /// The Strong's numbers the query's words stand for (in the text, in its languages), and hints.
        private func resolve(_ query: Query, _ db: SQLiteReader) throws -> (strongs: [String], notes: [String]) {
            guard !query.words.isEmpty else { return ([], []) }
            let counts = self.counts ?? {
                var found: [String: Int] = [:]
                db.query("SELECT strong, COUNT(*) FROM words GROUP BY strong") { found[$0.text(0)] = $0.int(1) }
                self.counts = found
                return found
            }()
            var strongs: [String] = [], notes: [String] = []
            for word in query.words {
                var got: [String]
                if let s = word.strong {
                    // A plain number (G0025) takes in its meanings (G0025A…), as the word study counts it.
                    if s.last?.isLetter == true {
                        got = counts[s] != nil ? [s] : []
                    } else {
                        got = counts.keys.filter { k in k == s || (k.count == 6 && k.hasPrefix(s) && k.last?.isLetter == true) }.sorted()
                    }
                    if got.isEmpty { throw Problem(message: "No Greek or Hebrew word is numbered “\(word.typed)”.") }
                } else if let lemma = word.lemma {
                    got = (dictionary(db).lemmas[lemma] ?? []).filter { counts[$0] != nil }
                    if got.isEmpty { got = (textForms(db)[lemma] ?? []).sorted() }
                } else {
                    let translit = word.translit ?? ""
                    got = (dictionary(db).translits[translit] ?? []).filter { counts[$0] != nil }
                    if got.isEmpty { got = (dictionary(db).loose[OriginalSearch.loose(translit)] ?? []).filter { counts[$0] != nil } }
                    if let book = word.book { notes.append(inBook(book)) }
                }
                got = got.filter { query.languages.contains(String($0.prefix(1))) }
                if got.isEmpty {
                    let which = query.languages.count == 1 ? "\(languageNames[query.languages[0]] ?? "") word" : "Greek or Hebrew word"
                    throw Problem(message: "No \(which) is spelled “\(word.typed)”." + (word.book.map { " " + inBook($0) } ?? ""))
                }
                strongs += got.filter { !strongs.contains($0) }
            }
            return (strongs, notes)
        }

        /// Folded dictionary forms, transliterations and loose transliterations → Strong's numbers.
        private func dictionary(_ db: SQLiteReader) -> (lemmas: [String: [String]], translits: [String: [String]], loose: [String: [String]]) {
            if let lexicon { return lexicon }
            var lemmas: [String: [String]] = [:], translits: [String: [String]] = [:], loosely: [String: [String]] = [:]
            db.query("SELECT strong, lemma, translit FROM lexicon ORDER BY strong") { r in
                let strong = r.text(0)
                for form in r.text(1).split(separator: ",") {
                    let f = OriginalSearch.fold(String(form))
                    if !f.isEmpty { lemmas[f, default: []].append(strong) }
                }
                for form in r.text(2).split(separator: ",") {
                    let f = OriginalSearch.fold(String(form))
                    if !f.isEmpty {
                        translits[f, default: []].append(strong)
                        loosely[OriginalSearch.loose(String(form)), default: []].append(strong)
                    }
                }
            }
            lexicon = (lemmas, translits, loosely)
            return (lemmas, translits, loosely)
        }

        /// Every form in the text, folded → Strong's numbers (Greek or Hebrew that isn't a dictionary form).
        private func textForms(_ db: SQLiteReader) -> [String: Set<String>] {
            if let forms { return forms }
            var found: [String: Set<String>] = [:]
            db.query("SELECT DISTINCT original, strong FROM words WHERE strong<>''") { found[OriginalSearch.fold($0.text(0)), default: []].insert($0.text(1)) }
            forms = found
            return found
        }

        /// The codes in use that the query's parsing allows (about 4,200 codes, read once).
        private func matchingCodes(_ query: Query, _ db: SQLiteReader) -> [(language: String, grammar: String)] {
            if codes == nil {
                var found: [(String, String)] = []
                db.query("SELECT DISTINCT language, grammar FROM words") { found.append(($0.text(0), $0.text(1))) }
                codes = found
            }
            return (codes ?? []).filter { codeMatches(query, language: $0.language, code: $0.grammar) }
        }

        private func clause(_ query: Query, _ strongs: [String], _ codes: [(language: String, grammar: String)]?,
                            book: String?, strong: String?, form: FormKey?) -> (sql: String, args: [Any?]) {
            var clauses: [String] = [], args: [Any?] = []
            func marks(_ n: Int) -> String { Array(repeating: "?", count: n).joined(separator: ",") }
            if !strongs.isEmpty {
                clauses.append("w.strong IN (\(marks(strongs.count)))")
                args += strongs.map { $0 as Any? }
            }
            if let codes {
                var parts: [String] = []
                for language in ["G", "H"] {
                    let mine = codes.filter { $0.language == language }.map(\.grammar)
                    guard !mine.isEmpty else { continue }
                    parts.append("(w.language=? AND w.grammar IN (\(marks(mine.count))))")
                    args += ([language] + mine).map { $0 as Any? }
                }
                clauses.append("(" + (parts.isEmpty ? "0" : parts.joined(separator: " OR ")) + ")")
            } else if strongs.isEmpty {
                clauses.append("w.language IN (\(marks(query.languages.count)))")
                args += query.languages.map { $0 as Any? }
            }
            if let books = query.books {
                clauses.append("w.book IN (\(marks(books.count)))")
                args += books.map { $0 as Any? }
            }
            if let book { clauses.append("w.book=?"); args.append(book) }
            if let strong { clauses.append("w.strong=?"); args.append(strong) }
            if let form {
                clauses.append("w.strong=? AND w.grammar=?")
                args += [form.strong as Any?, form.grammar]
            }
            return (clauses.isEmpty ? "1" : clauses.joined(separator: " AND "), args)
        }

        private static let order = "CASE w.book " + books.enumerated().map { "WHEN '\($0.element)' THEN \($0.offset)" }.joined(separator: " ")
            + " ELSE 99 END"

        /// A page of verses in the Bible's order, each with its uses and their NASB95 words.
        private func verses(_ db: SQLiteReader, _ condition: (sql: String, args: [Any?]), offset: Int, limit: Int) -> [VerseHits] {
            var page: [VerseHits] = [], rows: [Int] = [], verseOf: [Int: Int] = [:]
            // The verses, each with its uses' rows, in one pass over the condition (not one per verse:
            // a broad parsing's condition holds a thousand codes).
            db.query("""
                SELECT w.book, w.chapter, w.verse, GROUP_CONCAT(w.rowid) FROM words w WHERE \(condition.sql)
                GROUP BY w.book, w.chapter, w.verse ORDER BY \(Self.order), w.chapter, w.verse LIMIT ? OFFSET ?
                """, condition.args + [max(1, min(limit, 500)), max(0, offset)]) { r in
                for id in r.text(3).split(separator: ",").compactMap({ Int($0) }) {
                    rows.append(id)
                    verseOf[id] = page.count
                }
                page.append(VerseHits(book: r.text(0), chapter: r.int(1), verse: r.int(2), hits: []))
            }
            if !rows.isEmpty {
                db.query("""
                    SELECT rowid, position, original, translit, gloss, strong, grammar FROM words
                    WHERE rowid IN (\(Array(repeating: "?", count: rows.count).joined(separator: ","))) ORDER BY rowid
                    """, rows.map { $0 as Any? }) {
                    guard let i = verseOf[$0.int(0)] else { return }
                    page[i].hits.append(Hit(position: $0.int(1), original: $0.text(2), translit: $0.text(3), gloss: $0.text(4),
                                            strong: $0.text(5), grammar: $0.text(6)))
                }
            }
            for i in page.indices {
                page[i].hits.sort { $0.position < $1.position }
            }
            if let links {
                let validIndices = page.indices.filter { page[$0].verse >= 1 }
                if !validIndices.isEmpty {
                    // Batch verse lookups and link lookups in two queries instead of 2N per page.
                    var indexByKey: [String: Int] = [:]
                    var verseClauses: [String] = []
                    var verseArgs: [Any?] = []
                    for i in validIndices {
                        let v = page[i]
                        let key = "\(v.book)|\(v.chapter)|\(v.verse)"
                        if indexByKey[key] == nil {
                            indexByKey[key] = i
                            verseClauses.append("(book=? AND chapter=? AND verse=?)")
                            verseArgs += [v.book as Any?, v.chapter, v.verse]
                        }
                    }
                    var pageIndexByVerseID: [Int: Int] = [:]
                    if !verseClauses.isEmpty {
                        links.query("SELECT id, book, chapter, verse, hash FROM verses WHERE \(verseClauses.joined(separator: " OR "))", verseArgs) { r in
                            let key = "\(r.text(1))|\(r.int(2))|\(r.int(3))"
                            if let idx = indexByKey[key] {
                                page[idx].nasbHash = r.text(4)
                                pageIndexByVerseID[r.int(0)] = idx
                            }
                        }
                    }
                    if !pageIndexByVerseID.isEmpty {
                        let ids = Array(pageIndexByVerseID.keys)
                        var byVerseAndPos: [Int: [Int: [Int]]] = [:]
                        let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
                        links.query("SELECT verse, word, position FROM links WHERE verse IN (\(placeholders)) ORDER BY verse, word",
                                    ids.map { $0 as Any? }) { r in
                            byVerseAndPos[r.int(0), default: [:]][r.int(2), default: []].append(r.int(1))
                        }
                        for (verseID, idx) in pageIndexByVerseID {
                            guard let byPosition = byVerseAndPos[verseID] else { continue }
                            for h in page[idx].hits.indices {
                                page[idx].hits[h].nasbWords = byPosition[page[idx].hits[h].position] ?? []
                            }
                        }
                    }
                }
            }
            return page
        }
    }

    // MARK: The English linked to a use

    /// A verse's NASB95 text in runs, the words given (their places among the verse's words, as
    /// nasb_align counts them) marked, when the text is the one the links were made for; else the
    /// text whole and unmarked.
    static func runs(_ text: String, hash: String?, words: Set<Int>) -> [(text: String, marked: Bool)] {
        guard let hash, !words.isEmpty, NasbWords.hash(text) == hash else { return [(text, false)] }
        let ns = text as NSString
        let ranges = NasbWords.words(in: text)
        var out: [(text: String, marked: Bool)] = []
        var at = 0
        func add(_ range: NSRange, _ marked: Bool) {
            guard range.length > 0 else { return }
            let piece = ns.substring(with: range)
            // Words next to each other are one marked run, the space between them included.
            if let last = out.last, last.marked == marked { out[out.count - 1].text += piece } else { out.append((piece, marked)) }
        }
        let marked = ranges.enumerated().filter { words.contains($0.offset) }.map(\.element)
        for (n, range) in marked.enumerated() {
            let gap = NSRange(location: at, length: range.location - at)
            // Between two marked words only a space: keep the run going.
            let joins = n > 0 && ns.substring(with: gap).allSatisfy(\.isWhitespace) && marked[n - 1].location + marked[n - 1].length == at
            add(gap, joins)
            add(range, true)
            at = range.location + range.length
        }
        add(NSRange(location: at, length: ns.length - at), false)
        return out
    }
}
