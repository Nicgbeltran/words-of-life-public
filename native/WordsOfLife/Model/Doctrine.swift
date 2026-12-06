import Foundation

/// A subject's Doctrine page (lane w1-doctrine, docs/lanes/w1-doctrine.md): what the library's
/// confessions and catechisms say on it, their articles side by side; the proof texts those articles
/// cite; the systematic works in the library on it (Strong's by its typed contents); and, in the view,
/// his own writing there. Read only, from library.sqlite3, subjects.sqlite3 and facsimiles.sqlite3.
///
/// Matching is by the confessions' own words, never guessed at run time: an article whose heading shares
/// a word of the subject's name or of its own words (`subject_words`), or holds one of its phrases; for
/// items with no heading of their own (a catechism's question, "Canon 4"), the confessions' full-text
/// index on the same words, three at most per confession; and `alsoMatches`, a short reviewed list of
/// exact headings for doctrine subjects whose words share none with them. When nothing matches, the page
/// says so.
enum Doctrine {
    // MARK: Words

    /// Words too common in headings to say what one is about ("Of God's Decree" isn't about the
    /// attributes of God because it says God).
    static let common: Set<String> = [
        "the", "a", "an", "of", "and", "in", "to", "our", "his", "her", "its", "their", "for", "on", "by", "with", "as", "at", "from",
        "into", "is", "be", "god", "christ", "jesus", "lord", "holy", "spirit", "ghost", "man", "men", "church", "believer",
        "believers", "life", "work", "person", "people", "one", "another", "things", "thing", "all", "son", "father", "faithful",
        "saint", "saints", "true", "doctrine", "christian", "word", "concerning", "about",
    ]

    /// A word cut back to what its forms share: "justification", "justified" and "justify" are "justif";
    /// "scriptures" and "scripture" are "scriptur"; "election" and "elected" are "elect".
    static func stem(_ raw: String) -> String {
        var w = raw.lowercased().replacingOccurrences(of: "’", with: "'")
        if w.hasSuffix("'s") { w.removeLast(2) }
        w = w.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
        let rules: [(String, String)] = [("ications", ""), ("ication", ""), ("ified", "if"), ("ifies", "if"), ("ify", "if"), ("ions", ""),
                                         ("ion", ""), ("ings", ""), ("ing", ""), ("ies", "y"), ("ed", ""), ("es", ""), ("s", "")]
        for (suffix, replacement) in rules where w.hasSuffix(suffix) && w.count - suffix.count >= 3 {
            let base = String(w.dropLast(suffix.count))
            if suffix.hasPrefix("ion"), !base.hasSuffix("t") { continue }
            if suffix == "s", w.hasSuffix("ss") || w.hasSuffix("us") || w.hasSuffix("is") { continue }
            if suffix == "es", !(base.hasSuffix("s") || base.hasSuffix("x") || base.hasSuffix("ch") || base.hasSuffix("sh")) {
                w.removeLast()
                break
            }
            w = base + replacement
            break
        }
        if w.hasSuffix("e"), w.count > 4 { w.removeLast() }
        return w
    }

    /// The raw words of a text, lower case, possessives cut.
    static func tokens(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !($0.isLetter || $0 == "'") }
            .map { w in
                var s = String(w).trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                if s.hasSuffix("'s") { s.removeLast(2) }
                return s
            }
            .filter { !$0.isEmpty }
    }

    /// The words of a text that say what it is about, as stems.
    static func words(_ text: String) -> [String] {
        tokens(text).compactMap { t in
            let s = stem(t)
            return common.contains(t) || common.contains(s) ? nil : s
        }
    }

    private static let roman = try! NSRegularExpression(pattern: "^m{0,3}(cm|cd|d?c{0,3})(xc|xl|l?x{0,3})(ix|iv|v?i{0,3})$")
    private static let numberWords: Set<String> = ["article", "art", "canon", "thesis", "q", "chapter", "section"]

    /// A heading in lower case, letters only, without its leading number ("XI. Justification" is
    /// "justification", "Canon 4" is "").
    static func normalized(_ heading: String) -> String {
        var t = tokens(heading.replacingOccurrences(of: "'", with: " ").replacingOccurrences(of: "’", with: " "))
        while let first = t.first, numberWords.contains(first)
                || roman.firstMatch(in: first, range: NSRange(first.startIndex..., in: first)) != nil {
            t.removeFirst()
        }
        return t.joined(separator: " ")
    }

    /// A heading that is only a number ("Canon 4", "Art. II", "XI", "Article 3"): its item is found by
    /// its words, as a catechism's answer is.
    static func isNumbered(_ heading: String) -> Bool { normalized(heading).isEmpty }

    // MARK: A subject's terms

    struct Terms: Equatable {
        /// Stems one word of a heading may share.
        var keys: Set<String>
        /// Stemmed phrases a heading may hold ("declar righteous").
        var phrases: [String]
        /// Whole headings, normalized, reviewed by hand (`alsoMatches`).
        var exact: Set<String>
        /// Words and phrases for the full-text index, as written (its tokenizer stems them).
        var search: [String]
    }

    static func terms(id: String, name: String, words subjectWords: [String]) -> Terms {
        var keys = Set(words(name)), phrases: [String] = [], search: [String] = []
        search += tokens(name).filter { !common.contains($0) && $0.count >= 3 }
        for raw in subjectWords {
            let w = raw.lowercased().trimmingCharacters(in: .whitespaces)
            let stems = words(w)
            guard !stems.isEmpty else { continue }
            if stems.count == 1, tokens(w).count == 1 {
                // A single word counts for a heading only as written (not "ordered", which would match
                // "Of the Order of the Church" through its stem).
                if w.count >= 5, stem(w) == w || stem(w) + "e" == w { keys.insert(stems[0]) }
                search.append(w)
            } else if stems.count > 1 {
                phrases.append(stems.joined(separator: " "))
                search.append(w)
            }
        }
        let exact = Set((alsoMatches[id] ?? []).map(normalized))
        var seen = Set<String>()
        return Terms(keys: keys, phrases: phrases, exact: exact, search: search.filter { seen.insert($0).inserted })
    }

    static func matches(heading: String, _ t: Terms) -> Bool {
        let normal = normalized(heading)
        guard !normal.isEmpty else { return false }
        if t.exact.contains(normal) { return true }
        let ws = words(heading)
        if !t.keys.isDisjoint(with: ws) { return true }
        let line = " " + ws.joined(separator: " ") + " "
        return t.phrases.contains { line.contains(" " + $0 + " ") }
    }

    /// The full-text index's expression for the terms in one column ("question", "text"); nil when
    /// there is nothing to look for.
    static func search(_ t: Terms, column: String) -> String? {
        let quoted = t.search.map { "\"" + $0.replacingOccurrences(of: "\"", with: "") + "\"" }
        return quoted.isEmpty ? nil : "\(column) : (" + quoted.joined(separator: " OR ") + ")"
    }

    /// Exact headings for the doctrine subjects whose own words share none with the confessions'
    /// headings, reviewed by hand against the library's 35 confessions (2026-11-28). Keys are subject
    /// ids in shared/subjects.json (DoctrineTests checks them).
    static let alsoMatches: [String: [String]] = [
        "attributes": ["God", "Of God", "The Only God", "Concerning God", "Of God, and of the Holy Trinity",
                       "Of God and of the Holy Trinity", "Of God, His Unity and Trinity"],
        "knowing-god": ["The Means by Which We Know God"],
        "person-of-christ": ["Of Christ the Mediator", "The Mediator", "The Two Natures of Christ", "Concerning Christ, True God and True Man",
                             "Of Jesus Christ, True God and Man, the Only Savior of the World",
                             "Why It Behoved the Mediator to be Very God and Very Man"],
        "propitiation": ["The Atonement", "Of the Death of Christ and the Redemption of Men Thereby",
                         "The Justice and Mercy of God in Christ"],
        "union-with-christ": ["Of the Communion of Saints", "Of the Communion of the Saints", "How Christ Communicates Himself to Us"],
        "elders": ["The Officers of the Church", "The Government of the Church", "Of the Ministers of the Church, Their Institution and Duties",
                   "The Ministers of the Word of God", "Of the Office, Dignity and Power of Ministers in the Church"],
        "second-coming": ["Of the Last Judgment", "The Last Judgement", "Concerning the Day of Judgment"],
        "holiness": ["Of Sanctification", "The Sanctification of Sinners", "Sanctification"],
        "obedience": ["Of Good Works", "The Cause of Good Works", "What Works are Reputed Good before God",
                      "Of Good Works, Proceeding out of Faith through Love"],
        "discipleship": ["Of the Duties of a Christian"],
        "idolatry": ["Of Idols or Images of God, Christ and The Saints", "Of Statues and Images"],
        "access": ["Of the Adoration, Worship and Invocation of God Through The Only Mediator Jesus Christ", "The Intercession of Christ"],
        "family": ["Of Celibacy, Marriage and the Management of Domestic Affairs"],
        "fathers": ["Of the Holy Fathers", "Of Interpreting The Holy Scripture; and of Fathers, Councils, and Traditions"],
    ]

    // MARK: What the page shows

    struct Article: Hashable, Identifiable {
        var creed: String
        var ord: Int
        var label: String
        var title: String
        var question: String
        var text: String
        var id: String { "\(creed)#\(ord)" }
        /// What the card heads it with: its heading, or its question.
        var heading: String { question.isEmpty ? title : question }
    }

    /// One confession's matched articles, in its own order. `byWords`: found by the full-text index
    /// (no headings of its own), not by its headings.
    struct Column: Identifiable {
        var creed: String
        var document: String
        var year: String
        var articles: [Article]
        var byWords: Bool
        var id: String { creed }
    }

    /// A proof text, joined where several articles cite overlapping verses, with how many confessions
    /// cite it.
    struct Proof: Hashable, Identifiable {
        var ref: OpenLibrary.Ref
        var confessions: Int
        var id: String { ref.id }
    }

    struct Loaded {
        var id: String
        var subject: Subjects.Subject?
        var area: String
        /// How many confessions and catechisms the library has (the "none" line's count).
        var confessionCount: Int
        var columns: [Column]
        var proofs: [Proof]
        /// The proofs are the subject's own verses (no confession matched).
        var proofsFromSubject: Bool
        var works: [Subjects.WorkScore]
        /// Strong's Systematic Theology contents rows on it.
        var strong: [Facsimiles.Place]
        var documents: [Subjects.Place]
        var articles: Int { columns.reduce(0) { $0 + $1.articles.count } }

        /// From readers of its own, on a worker (`folder` the reference files').
        static func read(_ id: String, folder: URL) -> Loaded {
            let subjects = Subjects(folder: folder)
            let subject = subjects.subject(id)
            var words: [String] = [], verses: [(String, Int)] = []
            if let db = SQLiteReader(folder.appending(path: Subjects.fileName)) {
                db.query("SELECT word FROM subject_words WHERE subject=?", [id]) { words.append($0.text(0)) }
                db.query("SELECT book,start FROM subject_verses WHERE subject=? ORDER BY weight DESC, rowid LIMIT 40", [id]) {
                    verses.append(($0.text(0), $0.int(1)))
                }
            }
            let terms = Doctrine.terms(id: id, name: subject?.name ?? "", words: words)
            let library = OpenLibrary(folder: folder)
            let creeds = library.creeds()
            let columns = subject == nil ? [] : Doctrine.columns(library, creeds: creeds, terms: terms)
            var proofs = Doctrine.proofs(library, columns: columns)
            let fromSubject = proofs.isEmpty && !verses.isEmpty
            if fromSubject { proofs = verses.map { Proof(ref: OpenLibrary.Ref(book: $0.0, start: $0.1, finish: $0.1), confessions: 0) } }
            let facsimiles = Facsimiles(folder: folder)
            let strong = subject == nil ? [] : facsimiles.works().filter { $0.id.hasPrefix("strong-theology") }.flatMap { w in
                facsimiles.contents(w.id).filter { $0.depth >= 1 && matches(heading: $0.title, terms) }
            }
            return Loaded(id: id, subject: subject, area: subject.flatMap { subjects.area($0.area)?.name } ?? "",
                          confessionCount: creeds.count, columns: columns, proofs: proofs, proofsFromSubject: fromSubject,
                          works: subject == nil ? [] : subjects.works(on: id, most: 30), strong: Array(strong.prefix(16)),
                          documents: subject == nil ? [] : subjects.places(on: id, kinds: ["vault"], most: 12))
        }
    }

    /// The matched articles, one column per confession, in `creedOrder` (then by year).
    static func columns(_ library: OpenLibrary, creeds: [OpenLibrary.CreedRow], terms: Terms) -> [Column] {
        var all: [String: [Article]] = [:]
        library.query("SELECT creed,ord,label,title,question,text FROM creed_items ORDER BY creed,ord") { r in
            all[r.text(0), default: []].append(Article(creed: r.text(0), ord: r.int(1), label: r.text(2), title: r.text(3), question: r.text(4),
                                                       text: r.text(5)))
        }
        // Items with no heading of their own, found by the full-text index, best first.
        var found: [String: [Int]] = [:]
        for column in ["question", "text"] {
            guard let expression = search(terms, column: column) else { continue }
            library.query("SELECT creed,ord FROM creeds_fts WHERE creeds_fts MATCH ? ORDER BY bm25(creeds_fts) LIMIT 400", [expression]) { r in
                found[column + "|" + r.text(0), default: []].append(Int(r.text(1)) ?? r.int(1))
            }
        }
        var out: [Column] = []
        for creed in creeds {
            let items = all[creed.id] ?? []
            let headed = items.filter { !$0.title.isEmpty && !isNumbered($0.title) && matches(heading: $0.title, terms) }
            if !headed.isEmpty {
                out.append(Column(creed: creed.id, document: creed.title, year: creed.year, articles: headed, byWords: false))
                continue
            }
            let byOrd = Dictionary(items.map { ($0.ord, $0) }, uniquingKeysWith: { a, _ in a })
            let unheaded = { (a: Article) in a.title.isEmpty || isNumbered(a.title) }
            var picked: [Article] = []
            for ord in (found["question|" + creed.id] ?? []) + (found["text|" + creed.id] ?? []) {
                guard let a = byOrd[ord], unheaded(a), !picked.contains(a) else { continue }
                // A catechism's answer is found by its question; an item with no question by its words.
                if a.question.isEmpty || (found["question|" + creed.id] ?? []).contains(ord) { picked.append(a) }
                if picked.count == 3 { break }
            }
            if !picked.isEmpty {
                out.append(Column(creed: creed.id, document: creed.title, year: creed.year, articles: picked.sorted { $0.ord < $1.ord },
                                  byWords: true))
            }
        }
        return out
    }

    /// The matched articles' proof texts, joined where they overlap in a book, most confessions first,
    /// then in Bible order.
    static func proofs(_ library: OpenLibrary, columns: [Column]) -> [Proof] {
        var cited: [(book: String, start: Int, finish: Int, creed: String)] = []
        for column in columns {
            let ords = Set(column.articles.map(\.ord))
            library.query("SELECT item,book,start,finish FROM creed_proofs WHERE creed=? ORDER BY rowid", [column.creed]) { r in
                if ords.contains(r.int(0)) { cited.append((r.text(1), r.int(2), max(r.int(2), r.int(3)), column.creed)) }
            }
        }
        return join(cited)
    }

    static func join(_ cited: [(book: String, start: Int, finish: Int, creed: String)]) -> [Proof] {
        var out: [(ref: OpenLibrary.Ref, creeds: Set<String>)] = []
        for (book, refs) in Dictionary(grouping: cited, by: \.book) {
            var current: (start: Int, finish: Int, creeds: Set<String>)?
            for r in refs.sorted(by: { ($0.start, $0.finish) < ($1.start, $1.finish) }) {
                if var c = current, r.start <= c.finish {
                    c.finish = max(c.finish, r.finish)
                    c.creeds.insert(r.creed)
                    current = c
                } else {
                    if let c = current { out.append((OpenLibrary.Ref(book: book, start: c.start, finish: c.finish), c.creeds)) }
                    current = (r.start, r.finish, [r.creed])
                }
            }
            if let c = current { out.append((OpenLibrary.Ref(book: book, start: c.start, finish: c.finish), c.creeds)) }
        }
        return out.sorted {
            (-$0.creeds.count, TopicStudies.canon($0.ref.book) ?? 99, $0.ref.start) < (-$1.creeds.count, TopicStudies.canon($1.ref.book) ?? 99, $1.ref.start)
        }.map { Proof(ref: $0.ref, confessions: $0.creeds.count) }
    }

    /// Each verse of the proof texts (a passage's first chapter, at most 60 verses each), as places for
    /// `AppModel.notes(on:)`, which reads only notes on NASB95.
    static func places(_ proofs: [Proof]) -> [ReferenceData.Place] {
        proofs.flatMap { p -> [ReferenceData.Place] in
            let (c1, v1) = OpenLibrary.unposition(p.ref.start), (c2, v2) = OpenLibrary.unposition(p.ref.finish)
            let last = c2 == c1 ? min(v2, v1 + 59) : v1 + 59
            return (max(1, v1)...max(max(1, v1), min(last, 176))).map { ReferenceData.Place(book: p.ref.book, chapter: c1, verse: $0) }
        }
    }

    /// The line under the confessions' heading.
    static func countLine(_ loaded: Loaded) -> String {
        let a = loaded.articles, c = loaded.columns.count
        return "\(a) \(a == 1 ? "article" : "articles") in \(c) \(c == 1 ? "confession" : "confessions")"
    }

    static func noneLine(_ count: Int) -> String {
        "None of the \(count) confessions in your library has an article on this subject."
    }

    // MARK: For the page

    /// How many confessions side by side at a width offered (never measured): three on a wide page,
    /// two at an iPad's portrait width, one on an iPhone.
    static func columnCount(for width: CGFloat) -> Int { width >= 900 ? 3 : width >= 540 ? 2 : 1 }

    /// A proof text's passages for a topic study (one running into the next chapter, both parts).
    static func studyItems(_ ref: OpenLibrary.Ref, reason: String, library: Library) -> [StudyItem] {
        let (c1, v1) = OpenLibrary.unposition(ref.start), (c2, v2) = OpenLibrary.unposition(ref.finish)
        let last = library.chapter(ref.book, c1)?.verses.last?.number
        let start = max(1, v1)
        if c2 == c1 {
            return [TopicStudies.item(book: ref.book, chapter: c1, start: start, end: v2 >= 999 ? (last ?? start) : max(start, v2), reason: reason)]
        }
        // Into the next chapter (to its end when the proof runs further, as a passage item holds two chapters at most).
        let nextLast = library.chapter(ref.book, c1 + 1)?.verses.last?.number ?? 1
        return TopicStudies.items(book: ref.book, chapter: c1, start: start, end: last ?? start, endChapter: c1 + 1,
                                  endVerse: c2 == c1 + 1 ? min(max(1, v2), nextLast) : nextLast, lastVerse: last, reason: reason)
    }

    /// A proof text "to the end of the chapter" (the confessions' data writes verse 999) with that
    /// chapter's real last verse, so it reads "Romans 3:22–31", not "3:22–999". A whole chapter
    /// (verse 1 to 999) stays as it is ("Romans 5"); `lastVerse` nil leaves it alone.
    static func toChapterEnd(_ ref: OpenLibrary.Ref, lastVerse: (String, Int) -> Int?) -> OpenLibrary.Ref {
        let (c1, v1) = OpenLibrary.unposition(ref.start), (c2, v2) = OpenLibrary.unposition(ref.finish)
        guard v2 >= 999, !(c1 == c2 && v1 <= 1), let last = lastVerse(ref.book, c2) else { return ref }
        return OpenLibrary.Ref(book: ref.book, start: ref.start, finish: OpenLibrary.position(c2, max(last, c1 == c2 ? v1 : 1)))
    }

    /// "Strong, Systematic Theology III, p. 81: IV. Justification".
    static func strongLabel(_ place: Facsimiles.Place) -> String {
        let volume = ["strong-theology-1": "I", "strong-theology-2": "II", "strong-theology-3": "III"][place.facsimile] ?? ""
        let page = place.printed.isEmpty ? "scan page \(place.page + 1)" : "p. \(place.printed)"
        return "Strong, Systematic Theology \(volume), \(page): \(place.title)"
    }

}
