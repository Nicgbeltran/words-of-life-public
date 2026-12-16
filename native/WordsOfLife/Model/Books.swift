import Foundation

/// The classic books (server/books.py writes books.sqlite3 beside the other reference data):
/// Calvin's Institutes, Hodge, Edersheim, Josephus, Owen, Edwards, Bunyan, Ryle, the Early Church
/// Fathers and the rest, each in sections with their paragraphs (the sermons' block format) and
/// every Scripture reference with the paragraph it's in. Read only; Python builds it.
final class Books {
    struct Book: Hashable, Identifiable {
        var id: String
        var title: String
        var author: String
        var written: String
        var group: String
        var licence: String
        var order: Int
        var sections: Int
        var words: Int
        var refs: Int
        /// "Calvin, Institutes of the Christian Religion"
        var byline: String { "\(author) · \(written)" }
    }

    struct SectionRow: Hashable, Identifiable {
        var id: Int
        var book: String
        var order: Int
        var parent: Int?
        var depth: Int
        var title: String
        var words: Int
        var children: Int
    }

    struct Section {
        var row: SectionRow
        var book: Book
        var blocks: [Sermons.Block]
        /// The sections above it, outermost first.
        var path: [SectionRow]
        /// The sections with text before and after it, in reading order.
        var previous: SectionRow?
        var next: SectionRow?
    }

    /// A section citing a passage: where in the book it is, and the paragraph to open at.
    struct Hit: Hashable, Identifiable {
        var section: SectionRow
        var path: [String]
        var para: Int
        /// Cited only in a footnote (the notes aren't shown).
        var inNote: Bool
        /// Who wrote it, in the Early Church Fathers (server/books.py `father_of`): the name the
        /// church fathers by verse use too, so the two can be listed together.
        var writer: String? = nil
        var id: Int { section.id }
        var place: String { (path + [section.title]).joined(separator: " › ") }
    }

    struct OnPassage: Identifiable {
        var book: Book
        var hits: [Hit]
        var total: Int
        var id: String { book.id }
    }

    /// One of the Fathers citing a passage, with the sections of his works that do.
    struct Writer: Identifiable {
        var name: String
        var hits: [Hit]
        var total: Int
        var id: String { name }
    }

    struct Found: Identifiable {
        var section: SectionRow
        var book: Book
        var snippet: String
        var at: Int?
        var id: Int { section.id }
    }

    /// The groups the books list under, as server/books.py `GROUPS` has them: "Background" (since
    /// 2026-10-07) holds Philo and the ancient Near Eastern texts.
    static let groups = ["Theology", "Christ and the Gospels", "The Christian life", "History and the fathers", "Brethren writers", "Background"]
    static let attribution = "Classic books from free SWORD modules (CrossWire, Xiphos), CCEL’s editions, Project Gutenberg’s and Faded Page’s, and STEM Publishing’s and On the Wing’s (for personal study); each names its source."

    private let db: SQLiteReader?
    var isAvailable: Bool { db != nil || own != nil }

    /// The books a person added (lane own-books): their own index, under the study's folder, read
    /// through a reader of its own. Ids `own-…` and negative section ids are theirs. Set at launch
    /// (WordsOfLifeApp); nil in tests unless a test sets it.
    nonisolated(unsafe) static var ownIndex: URL?
    private let ownURL: URL?
    private let ownLock = NSLock()
    private var ownDB: SQLiteReader?

    init(folder: URL = ReferenceData.folder, ownIndex: URL? = Books.ownIndex) {
        db = SQLiteReader(folder.appending(path: "books.sqlite3"))
        ownURL = ownIndex
    }

    /// The own books' index, opened once it exists (it is built after the first book is added).
    private var own: SQLiteReader? {
        ownLock.lock()
        defer { ownLock.unlock() }
        if ownDB == nil, let ownURL, FileManager.default.fileExists(atPath: ownURL.path) { ownDB = SQLiteReader(ownURL) }
        return ownDB
    }

    private func reader(book: String) -> SQLiteReader? { OwnBooks.isOwn(book) ? own : db }
    private func reader(section: Int) -> SQLiteReader? { section < 0 ? own : db }
    /// The library's file, then the own books'.
    private var readers: [SQLiteReader] { [db, own].compactMap { $0 } }

    private static func book(_ r: SQLiteReader.Row, from i: Int32 = 0) -> Book {
        Book(id: r.text(i), title: r.text(i + 1), author: r.text(i + 2), written: r.text(i + 3), group: r.text(i + 4),
             licence: r.text(i + 5), order: r.int(i + 6), sections: r.int(i + 7), words: r.int(i + 8), refs: r.int(i + 9))
    }

    private static func section(_ r: SQLiteReader.Row, from i: Int32 = 0) -> SectionRow {
        SectionRow(id: r.int(i), book: r.text(i + 1), order: r.int(i + 2), parent: r.optionalInt(i + 3), depth: r.int(i + 4),
                   title: r.text(i + 5), words: r.int(i + 6), children: r.int(i + 7))
    }

    private static let bookColumns = "b.id,b.title,b.author,b.written,b.grp,b.licence,b.ord,b.sections,b.words,b.refs"
    private static let sectionColumns = "s.id,s.book,s.ord,s.parent,s.depth,s.title,s.words,s.children"

    func books() -> [Book] {
        var found: [Book] = []
        for db in readers { db.query("SELECT \(Self.bookColumns) FROM books b ORDER BY b.ord") { found.append(Self.book($0)) } }
        return found
    }

    func book(_ id: String) -> Book? {
        var found: Book?
        reader(book: id)?.query("SELECT \(Self.bookColumns) FROM books b WHERE b.id=?", [id]) { found = Self.book($0) }
        return found
    }

    /// A book's top-level sections (`parent` nil), or a section's own, in reading order.
    func children(book: String, parent: Int?) -> [SectionRow] {
        var found: [SectionRow] = []
        if let parent {
            reader(section: parent)?.query("SELECT \(Self.sectionColumns) FROM sections s WHERE s.parent=? ORDER BY s.ord", [parent]) { found.append(Self.section($0)) }
        } else {
            reader(book: book)?.query("SELECT \(Self.sectionColumns) FROM sections s WHERE s.book=? AND s.parent IS NULL ORDER BY s.ord", [book]) {
                found.append(Self.section($0))
            }
        }
        return found
    }

    func section(_ id: Int) -> Section? {
        guard let db = reader(section: id) else { return nil }
        var row: SectionRow?, body = Data()
        db.query("SELECT \(Self.sectionColumns),s.body FROM sections s WHERE s.id=?", [id]) { r in
            row = Self.section(r)
            body = r.blob(8)
        }
        guard let row, let book = book(row.book) else { return nil }
        var section = Section(row: row, book: book, blocks: body.isEmpty ? [] : Sermons.blocks(body), path: path(row))
        db.query("""
            SELECT \(Self.sectionColumns) FROM sections s WHERE s.book=? AND s.ord<? AND s.body IS NOT NULL ORDER BY s.ord DESC LIMIT 1
            """, [row.book, row.order]) { section.previous = Self.section($0) }
        db.query("""
            SELECT \(Self.sectionColumns) FROM sections s WHERE s.book=? AND s.ord>? AND s.body IS NOT NULL ORDER BY s.ord LIMIT 1
            """, [row.book, row.order]) { section.next = Self.section($0) }
        return section
    }

    // MARK: By place in the book (Reading.swift: anchors keep a section's place, which a rebuild keeps)

    func sectionID(book: String, ord: Int) -> Int? {
        var found: Int?
        reader(book: book)?.query("SELECT id FROM sections WHERE book=? AND ord=?", [book, ord]) { found = $0.int(0) }
        return found
    }

    func sectionTitle(book: String, ord: Int) -> String? {
        var found: String?
        reader(book: book)?.query("SELECT title FROM sections WHERE book=? AND ord=?", [book, ord]) { found = $0.text(0) }
        return found
    }

    /// A section's paragraphs from the block a reference names (lane Everything blurbs): only that
    /// section's body is read. A footnote's reference names the paragraph the note hangs on.
    func paragraphs(section id: Int, from para: Int, most: Int = 3) -> [String] {
        var body = Data()
        reader(section: id)?.query("SELECT body FROM sections WHERE id=?", [id]) { body = $0.blob(0) }
        return body.isEmpty ? [] : Sermons.paragraphs(Sermons.blocks(body), from: para, most: most)
    }

    /// Bounded plain-text excerpt from a section's body paragraphs (preferring a paragraph matching `query`).
    func sectionExcerpt(book: String, ord: Int, matching query: String = "", maxChars: Int = 420) -> (title: String, excerpt: String)? {
        guard let db = reader(book: book) else { return nil }
        var foundTitle: String?
        var body = Data()
        db.query("SELECT title, body FROM sections WHERE book=? AND ord=? LIMIT 1", [book, ord]) { r in
            foundTitle = r.text(0)
            body = r.blob(1)
        }
        guard let title = foundTitle else { return nil }
        let blocks = body.isEmpty ? [] : Sermons.blocks(body)
        let paragraphs = blocks.map(\.plain).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !paragraphs.isEmpty else { return nil }
        if !query.isEmpty, let match = SermonSearch.closest(in: paragraphs, to: query), !match.excerpt.isEmpty {
            return (title, AskRetrieval.excerpt(match.excerpt, most: maxChars))
        }
        let joined = paragraphs.prefix(3).joined(separator: " ")
        let trimmed = AskRetrieval.excerpt(joined, most: maxChars)
        return trimmed.isEmpty ? nil : (title, trimmed)
    }

    /// The place of a book's first section whose title has these words (Claude's ops name a page so).
    func sectionPlace(book: String, titled words: String) -> Int? {
        var found: Int?
        reader(book: book)?.query("SELECT ord FROM sections WHERE book=? AND title LIKE ? ORDER BY (body IS NULL), ord LIMIT 1",
                  [book, "%" + words + "%"]) { found = $0.int(0) }
        return found
    }

    /// The place of a book's first section with words.
    func firstReadable(book: String) -> Int? {
        var found: Int?
        reader(book: book)?.query("SELECT ord FROM sections WHERE book=? AND body IS NOT NULL ORDER BY ord LIMIT 1", [book]) { found = $0.int(0) }
        return found
    }

    /// The titles of a book's sections with words, in order (up to `most`).
    func sectionTitles(book: String, most: Int) -> [String] {
        var found: [String] = []
        reader(book: book)?.query("SELECT title FROM sections WHERE book=? AND body IS NOT NULL ORDER BY ord LIMIT ?", [book, most]) { found.append($0.text(0)) }
        return found
    }

    /// The section of a book citing a verse most closely (its narrowest reference, then the
    /// earliest section), and the block the reference is in: its place and the block.
    func closest(book: String, bible: String, at position: Int) -> (ord: Int, block: Int)? {
        var found: (Int, Int)?
        reader(book: book)?.query("""
            SELECT s.ord, r.para FROM section_refs r JOIN sections s ON s.id=r.section
            WHERE s.book=? AND r.book=? AND r.start<=? AND r.finish>=? AND r.note=0
            ORDER BY (r.finish-r.start), s.ord, r.para LIMIT 1
            """, [book, bible, position, position]) { found = ($0.int(0), $0.int(1)) }
        return found
    }

    /// The sections above one, outermost first.
    func path(_ row: SectionRow) -> [SectionRow] {
        let db = reader(section: row.id)
        var out: [SectionRow] = [], parent = row.parent, seen = Set<Int>()
        while let id = parent, seen.insert(id).inserted {
            var found: SectionRow?
            db?.query("SELECT \(Self.sectionColumns) FROM sections s WHERE s.id=?", [id]) { found = Self.section($0) }
            guard let next = found else { break }
            out.insert(next, at: 0)
            parent = next.parent
        }
        return out
    }

    /// The paragraphs to show under a section's title: a first heading that only repeats the title
    /// ("Chapter 1." under "Chapter 1") is left out.
    static func shown(_ blocks: [Sermons.Block], title: String) -> [(offset: Int, block: Sermons.Block)] {
        let key = { (text: String) in text.lowercased().filter { $0.isLetter || $0.isNumber } }
        return blocks.enumerated().filter { i, block in
            !(i == 0 && block.kind == "h" && key(block.plain) == key(title))
        }.map { ($0.offset, $0.element) }
    }

    // MARK: On a passage

    /// How many sections cite these verses (the Books tab's count).
    func count(book: String, chapter: Int, start: Int, end: Int) -> Int {
        var n = 0
        for db in readers {
            db.query("SELECT COUNT(DISTINCT section) FROM section_refs WHERE book=? AND start<=? AND finish>=?",
                     [book, OpenLibrary.position(chapter, end), OpenLibrary.position(chapter, start)]) { n += $0.int(0) }
        }
        return n
    }

    /// The sections citing these verses, book by book in the books' order, each book's sections in
    /// reading order (up to `most` a book), opening at the paragraph that cites them.
    func forPassage(book: String, chapter: Int, start: Int, end: Int, most: Int = 8) -> [OnPassage] {
        var rows: [(section: SectionRow, para: Int, inNote: Bool, book: Book)] = []
        for db in readers { db.query("""
            SELECT \(Self.sectionColumns),MIN(r.para),MIN(r.note),\(Self.bookColumns) FROM section_refs r
            JOIN sections s ON s.id=r.section JOIN books b ON b.id=s.book
            WHERE r.book=? AND r.start<=? AND r.finish>=? GROUP BY r.section ORDER BY b.ord, s.ord
            """, [book, OpenLibrary.position(chapter, end), OpenLibrary.position(chapter, start)]) { r in
            rows.append((Self.section(r), r.int(8), r.int(9) == 1, Self.book(r, from: 10)))
        } }
        var out: [OnPassage] = []
        for row in rows {
            if out.last?.book.id != row.book.id { out.append(OnPassage(book: row.book, hits: [], total: 0)) }
            out[out.count - 1].total += 1
            if out[out.count - 1].hits.count < most {
                // A module's section named like the book itself ("Institutes of the Christian Religion") isn't repeated.
                let path = path(row.section).map(\.title).filter { $0 != row.book.title }
                out[out.count - 1].hits.append(Hit(section: row.section, path: path, para: row.para, inNote: row.inNote))
            }
        }
        return out
    }

    /// Every place a section cites somewhere in a chapter (or, with no chapter, anywhere in a Bible
    /// book): the Everything group's Chapter and Book scopes (CitationSpread).
    func citing(book: String, chapter: Int?) -> [CitingRow] {
        // Every reference overlapping the chapter (Isaiah 7:1–9:21 is on Isaiah 8 too).
        let low = chapter.map { OpenLibrary.position($0, 0) } ?? 0, high = chapter.map { OpenLibrary.position($0, 999) } ?? 999_999
        var out: [CitingRow] = []
        for db in readers { db.query("""
            SELECT r.start,r.finish,r.section,MIN(r.para),b.id,b.title,b.author,s.title FROM section_refs r
            JOIN sections s ON s.id=r.section JOIN books b ON b.id=s.book
            WHERE r.book=? AND r.start<=? AND r.finish>=? GROUP BY r.section,r.start,r.finish
            """, [book, high, low]) { r in
            let section = r.int(2), id = r.text(4)
            out.append(CitingRow(start: r.int(0), finish: r.int(1), item: "section-\(section)", work: "book:\(id)", name: r.text(5),
                                 byline: r.text(6), title: r.text(7), open: .page(.book(id, section: section, at: r.int(3)))))
        } }
        return out
    }

    /// Whether this database names the Fathers' writers (built by server/books.py's parser 2 on).
    private lazy var hasWriters: Bool = {
        var found = false
        db?.query("SELECT 1 FROM sqlite_master WHERE name='section_writers'") { _ in found = true }
        return found
    }()

    /// How many sections of the Fathers' works cite these verses (added to the Fathers tab's count).
    func fathersCount(book: String, chapter: Int, start: Int, end: Int) -> Int {
        guard hasWriters else { return 0 }
        var n = 0
        db?.query("""
            SELECT COUNT(DISTINCT r.section) FROM section_refs r JOIN section_writers w ON w.section=r.section
            WHERE r.book=? AND r.start<=? AND r.finish>=?
            """, [book, OpenLibrary.position(chapter, end), OpenLibrary.position(chapter, start)]) { n = $0.int(0) }
        return n
    }

    /// The Fathers citing these verses, writer by writer, those citing them in most sections first
    /// (then by name), each writer's sections in reading order (up to `most`).
    func fathers(book: String, chapter: Int, start: Int, end: Int, most: Int = 6) -> [Writer] {
        guard let db, hasWriters else { return [] }
        var byName: [String: Writer] = [:], order: [String] = []
        db.query("""
            SELECT \(Self.sectionColumns),MIN(r.para),MIN(r.note),w.writer FROM section_refs r
            JOIN sections s ON s.id=r.section JOIN section_writers w ON w.section=r.section
            WHERE r.book=? AND r.start<=? AND r.finish>=? GROUP BY r.section ORDER BY s.ord
            """, [book, OpenLibrary.position(chapter, end), OpenLibrary.position(chapter, start)]) { r in
            let name = r.text(10)
            if byName[name] == nil { byName[name] = Writer(name: name, hits: [], total: 0); order.append(name) }
            byName[name]!.total += 1
            if byName[name]!.hits.count < most {
                byName[name]!.hits.append(Hit(section: Self.section(r), path: [], para: r.int(8), inNote: r.int(9) == 1, writer: name))
            }
        }
        // The titles above each shown section, without the series' volume (the writer says who).
        let writers = order.compactMap { byName[$0] }.sorted { ($0.total, $1.name) > ($1.total, $0.name) }
        return writers.map { w in
            var w = w
            w.hits = w.hits.map { h in
                var h = h
                h.path = Self.shownPath(path(h.section).map(\.title).dropFirst(), writer: w.name)
                return h
            }
            return w
        }
    }

    /// A Fathers section's titles above it without the volume's levels that only say who wrote it:
    /// the writer's own ("Athanasius", "Basil The Great", "Irenæus" for Irenaeus) and the
    /// collections holding writers ("More Fathers", "Rules of Faith"); a work's title stays.
    static func shownPath<S: Sequence>(_ titles: S, writer: String) -> [String] where S.Element == String {
        let skip: Set<String> = ["st", "the", "of", "on", "a", "saint"]
        func words(_ text: String) -> [String] {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "æ", with: "ae")
                .split { !$0.isLetter }.map(String.init).filter { !skip.contains($0) }
        }
        let named = Set(words(writer))
        return titles.filter { title in
            guard !["More Fathers", "Rules of Faith"].contains(title) else { return false }
            let first = words(title).first.map { named.contains($0) } ?? false
            return !first
        }
    }

    // MARK: Searching

    /// Sections by their words ("a phrase" kept together), titles counting most, each with the
    /// paragraph that matched.
    /// `book`: within one book only (a book's own search, in the reader).
    func search(_ text: String, book: String? = nil, limit: Int = 30) -> [Found] {
        let match = Sermons.ftsQuery(text)
        guard !match.isEmpty else { return [] }
        var ids: [Int] = []
        if let book {
            reader(book: book)?.query("""
                SELECT rowid FROM sections_fts WHERE sections_fts MATCH ? AND rowid IN (SELECT id FROM sections WHERE book=?)
                ORDER BY bm25(sections_fts, 10.0, 1.0) LIMIT ?
                """, [match, book, limit]) { ids.append($0.int(0)) }
        } else {
            // Both files, best first by their scores (own books' index is small, so its scores run close).
            var scored: [(id: Int, score: Double)] = []
            for db in readers {
                db.query("""
                    SELECT rowid, bm25(sections_fts, 10.0, 1.0) FROM sections_fts WHERE sections_fts MATCH ?
                    ORDER BY bm25(sections_fts, 10.0, 1.0) LIMIT ?
                    """, [match, limit]) { scored.append(($0.int(0), $0.double(1))) }
            }
            ids = scored.sorted { $0.score < $1.score }.prefix(limit).map(\.id)
        }
        return ids.compactMap { id in
            guard let s = section(id) else { return nil }
            let (at, words) = Sermons.snippet(s.blocks, text)
            return Found(section: s.row, book: s.book, snippet: words, at: at)
        }
    }
}
