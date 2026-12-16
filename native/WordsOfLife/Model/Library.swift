import Foundation
import SQLite3

/// Each device's own Bible library: verse text and an FTS5 index, built from the synced
/// SourceChapter records (or chapter files). A cache, never synced (docs/native-plan.md, decision 4).
final class Library {
    struct Book: Hashable, Identifiable {
        var name: String
        var order: Int
        var testament: String
        var chapters: Int
        var id: String { name }
    }
    struct Verse: Hashable, Identifiable {
        var number: Int
        var text: String
        var missing: Bool
        var id: Int { number }
    }
    struct Chapter: Equatable {
        var book: String
        var chapter: Int
        var sha256: String
        var verses: [Verse]
    }
    struct Hit: Hashable {
        var book: String
        var chapter: Int
        var verse: Int
        var text: String
        /// The words a search matched in `text` (FTS5's own `highlight`, W1-14), to light them.
        var lit: [NSRange] = []
    }

    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw ScriptureError.invalid("Could not open the Bible library")
        }
        try exec("""
        PRAGMA journal_mode=WAL;
        PRAGMA synchronous=NORMAL;
        PRAGMA temp_store=MEMORY;
        PRAGMA busy_timeout=5000;
        CREATE TABLE IF NOT EXISTS chapters(resource TEXT, book TEXT, chapter INTEGER, book_order INTEGER,
          testament TEXT, hash TEXT, PRIMARY KEY(resource, book, chapter));
        CREATE TABLE IF NOT EXISTS verses(resource TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT,
          missing INTEGER, PRIMARY KEY(resource, book, chapter, verse));
        CREATE VIRTUAL TABLE IF NOT EXISTS verse_search USING fts5(resource UNINDEXED, book UNINDEXED,
          chapter UNINDEXED, verse UNINDEXED, text, tokenize='unicode61');
        """)
    }

    deinit { sqlite3_close(db) }

    static func inMemory() throws -> Library { try Library(path: ":memory:") }

    private func exec(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? "SQLite error"
            sqlite3_free(error)
            throw ScriptureError.invalid(message)
        }
    }

    private func query(_ sql: String, _ args: [Any?] = [], row: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw ScriptureError.invalid(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        for (i, arg) in args.enumerated() {
            let index = Int32(i + 1)
            switch arg {
            case let v as Int: sqlite3_bind_int64(statement, index, Int64(v))
            case let v as String: sqlite3_bind_text(statement, index, v, -1, Self.transient)
            case let v as Bool: sqlite3_bind_int(statement, index, v ? 1 : 0)
            default: sqlite3_bind_null(statement, index)
            }
        }
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_ROW { row(statement!) } else if step == SQLITE_DONE { break } else {
                throw ScriptureError.invalid(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    private func text(_ s: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(s, column).map { String(cString: $0) } ?? ""
    }

    func hash(book: String, chapter: Int, resource: String = StudyBible.id) -> String? {
        var found: String?
        try? query("SELECT hash FROM chapters WHERE resource=? AND book=? AND chapter=?", [resource, book, chapter]) {
            found = self.text($0, 0)
        }
        return found
    }

    /// Every chapter's hash, by "book|chapter": what NASB's headings are checked against in the
    /// passage picker, in one query.
    func hashes(resource: String = StudyBible.id) -> [String: String] {
        var found: [String: String] = [:]
        try? query("SELECT book, chapter, hash FROM chapters WHERE resource=?", [resource]) {
            found["\(self.text($0, 0))|\(sqlite3_column_int64($0, 1))"] = self.text($0, 2)
        }
        return found
    }

    /// Adds a chapter once. The same chapter with different bytes is refused, so existing anchors
    /// never point at changed text.
    @discardableResult
    func add(_ c: ParsedChapter) throws -> Bool {
        if let existing = hash(book: c.book, chapter: c.chapter, resource: c.resource) {
            if existing != c.sha256 { throw ScriptureError.changed("\(c.book) \(c.chapter)") }
            return false
        }
        try transaction { try insert(c) }
        return true
    }

    /// Puts a repaired chapter (the vault's text corrected) in place of the one here. Only for a
    /// chapter nothing is anchored to: ScriptureImport checks that first.
    func replace(_ c: ParsedChapter) throws {
        try transaction {
            for table in ["chapters", "verses", "verse_search"] {
                try query("DELETE FROM \(table) WHERE resource=? AND book=? AND chapter=?", [c.resource, c.book, c.chapter]) { _ in }
            }
            try insert(c)
        }
    }

    private func insert(_ c: ParsedChapter) throws {
        try query("INSERT INTO chapters VALUES(?,?,?,?,?,?)",
                  [c.resource, c.book, c.chapter, c.bookOrder, c.testament, c.sha256]) { _ in }
        for v in c.verses {
            try query("INSERT INTO verses VALUES(?,?,?,?,?,?)", [c.resource, c.book, c.chapter, v.number, v.text, v.missing]) { _ in }
            if !v.missing {
                try query("INSERT INTO verse_search VALUES(?,?,?,?,?)", [c.resource, c.book, c.chapter, v.number, v.text]) { _ in }
            }
        }
        invalidateBookCaches()
    }

    private func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            try body()
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    func books(resource: String = StudyBible.id) -> [Book] {
        lastVersesLock.lock()
        if let cached = booksByResource[resource] {
            lastVersesLock.unlock()
            return cached
        }
        lastVersesLock.unlock()
        var found: [Book] = []
        try? query("""
            SELECT book, MIN(book_order), MIN(testament), MAX(chapter) FROM chapters WHERE resource=?
            GROUP BY book ORDER BY MIN(book_order)
            """, [resource]) {
            found.append(Book(name: self.text($0, 0), order: Int(sqlite3_column_int64($0, 1)),
                              testament: self.text($0, 2), chapters: Int(sqlite3_column_int64($0, 3))))
        }
        lastVersesLock.lock()
        booksByResource[resource] = found
        lastVersesLock.unlock()
        return found
    }

    func chapter(_ book: String, _ chapter: Int, resource: String = StudyBible.id) -> Chapter? {
        let key = "\(resource)|\(book)|\(chapter)"
        lastVersesLock.lock()
        if let cached = chapterCache[key] {
            if chapterOrder.last != key, let idx = chapterOrder.firstIndex(of: key) {
                chapterOrder.remove(at: idx)
                chapterOrder.append(key)
            }
            lastVersesLock.unlock()
            return cached
        }
        lastVersesLock.unlock()
        guard let sha = hash(book: book, chapter: chapter, resource: resource) else { return nil }
        var verses: [Verse] = []
        try? query("SELECT verse, text, missing FROM verses WHERE resource=? AND book=? AND chapter=? ORDER BY verse",
                   [resource, book, chapter]) {
            verses.append(Verse(number: Int(sqlite3_column_int64($0, 0)), text: self.text($0, 1),
                                missing: sqlite3_column_int64($0, 2) != 0))
        }
        let built = Chapter(book: book, chapter: chapter, sha256: sha, verses: verses)
        lastVersesLock.lock()
        if chapterCache.count >= 32, let oldest = chapterOrder.first {
            chapterOrder.removeFirst()
            chapterCache.removeValue(forKey: oldest)
        }
        chapterCache[key] = built
        chapterOrder.append(key)
        lastVersesLock.unlock()
        return built
    }

    private let lastVersesLock = NSLock()
    private var lastVersesByResource: [String: [String: [Int: Int]]] = [:]
    private var booksByResource: [String: [Book]] = [:]
    private var chapterCache: [String: Chapter] = [:]
    private var chapterOrder: [String] = []
    private var bookOrderCache: [String: Int]?
    private var testamentBooksCache: [String: [String]]?

    private func invalidateBookCaches() {
        lastVersesLock.lock()
        lastVersesByResource.removeAll()
        booksByResource.removeAll()
        chapterCache.removeAll()
        chapterOrder.removeAll()
        bookOrderCache = nil
        testamentBooksCache = nil
        lastVersesLock.unlock()
    }

    private func bookMeta() -> (order: [String: Int], byTestament: [String: [String]]) {
        lastVersesLock.lock()
        if let order = bookOrderCache, let byT = testamentBooksCache {
            lastVersesLock.unlock()
            return (order, byT)
        }
        lastVersesLock.unlock()
        var order: [String: Int] = [:]
        var byT: [String: [String]] = [:]
        try? query("SELECT DISTINCT book, book_order, testament FROM chapters ORDER BY book_order") {
            let name = self.text($0, 0)
            let ord = Int(sqlite3_column_int64($0, 1))
            let test = self.text($0, 2)
            order[name] = ord
            byT[test, default: []].append(name)
        }
        lastVersesLock.lock()
        bookOrderCache = order
        testamentBooksCache = byT
        lastVersesLock.unlock()
        return (order, byT)
    }

    /// The last verse of every chapter of a Bible, `[book: [chapter: last verse]]`, in one read
    /// (VerseCheck: a book a person adds checks its references against it; lane own-books).
    func lastVerses(resource: String = StudyBible.id) -> [String: [Int: Int]] {
        var found: [String: [Int: Int]] = [:]
        try? query("SELECT book, chapter, MAX(verse) FROM verses WHERE resource=? GROUP BY book, chapter", [resource]) {
            found[self.text($0, 0), default: [:]][Int(sqlite3_column_int64($0, 1))] = Int(sqlite3_column_int64($0, 2))
        }
        lastVersesLock.lock()
        lastVersesByResource[resource] = found
        lastVersesLock.unlock()
        return found
    }

    /// Cached last verse number for a single chapter (avoids loading all verse text just to get the count).
    func lastVerse(_ book: String, _ chapter: Int, resource: String = StudyBible.id) -> Int? {
        lastVersesLock.lock()
        if let cached = lastVersesByResource[resource] {
            lastVersesLock.unlock()
            return cached[book]?[chapter]
        }
        lastVersesLock.unlock()
        return lastVerses(resource: resource)[book]?[chapter]
    }

    /// Verses first...last of a chapter that the library has (not missing), at most `limit`: the
    /// open library's passages in your NASB95 (OpenLibrary.passage).
    func verses(_ book: String, _ chapter: Int, _ first: Int, _ last: Int, _ limit: Int, resource: String = StudyBible.id) -> [OpenLibrary.Verse] {
        var found: [OpenLibrary.Verse] = []
        try? query("""
            SELECT verse, text FROM verses WHERE resource=? AND book=? AND chapter=? AND verse BETWEEN ? AND ? AND missing=0
            ORDER BY verse LIMIT ?
            """, [resource, book, chapter, first, last, limit]) {
            found.append(OpenLibrary.Verse(verse: Int(sqlite3_column_int64($0, 0)), text: self.text($0, 1)))
        }
        return found
    }

    /// One verse's text, or nil when the library hasn't got it (or it is missing in the source).
    func verseText(_ book: String, _ chapter: Int, _ verse: Int, resource: String = StudyBible.id) -> String? {
        var found: String?
        try? query("SELECT text FROM verses WHERE resource=? AND book=? AND chapter=? AND verse=? AND missing=0",
                   [resource, book, chapter, verse]) { found = self.text($0, 0) }
        return found
    }

    var counts: (chapters: Int, verses: Int, missing: Int) {
        var result = (0, 0, 0)
        try? query("SELECT (SELECT COUNT(*) FROM chapters), (SELECT COUNT(*) FROM verses), (SELECT COUNT(*) FROM verses WHERE missing=1)") {
            result = (Int(sqlite3_column_int64($0, 0)), Int(sqlite3_column_int64($0, 1)), Int(sqlite3_column_int64($0, 2)))
        }
        return result
    }

    /// A Bible search as it is read (lane search, W1-67): what FTS5 is asked, the words to light in a
    /// verse, and a line saying what wasn't read.
    struct BibleQuery: Equatable {
        /// FTS5's MATCH expression; empty when there's nothing to look for.
        var expression: String
        /// The words looked for, as typed (a prefix keeps its *): lit in each verse found.
        var words: [String]
        /// What couldn't be read ("NEAR isn't read…"); nil when all of it was.
        var problem: String?
        /// The words and "phrases" looked for, as the notes list reads a search (prefix stars off: it
        /// matches within words), for Your notes and the books.
        var notesQuery = ""
        /// An OR or a word left out: the Bible's alone (the notes list and the books don't read them).
        var hasOr = false
        var hasLeftOut = false
    }

    /// Words all in one verse; "a phrase" (straight or curly quotes, several allowed); a prefix
    /// (`redeem*`); OR (or "or" between two words) between words or phrases; a word left out with
    /// -word, NOT word or AND NOT word (a minus only at a word's start). Every word typed is quoted:
    /// only these operators reach FTS5. NEAR and parentheses aren't read: they're said, never
    /// searched for as words.
    private static let queryTokenRegex = try! NSRegularExpression(pattern: #"-?"[^"]*"?|[()]|-?[\w’']+(?:-[\w’']+)*\*?|\S"#)

    static func query(_ text: String) -> BibleQuery {
        let q = text.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: "„", with: "\"").trimmingCharacters(in: .whitespacesAndNewlines)
        let token = Self.queryTokenRegex
        var groups: [[String]] = []   // each an OR of terms; the groups are ANDed
        var left: [String] = []       // terms left out
        var words: [String] = []
        var plainTerms: [String] = []
        var unread: [String] = []
        var joining = false, leaving = false
        for match in token.matches(in: q, range: NSRange(location: 0, length: (q as NSString).length)) {
            var piece = (q as NSString).substring(with: match.range)
            switch piece {
            case "OR": joining = !groups.isEmpty; continue
            // "or" between two words is OR too, as the Greek and Hebrew search reads it; alone, a word.
            case "or" where !groups.isEmpty: joining = true; continue
            case "AND": continue
            case "NOT": leaving = true; continue
            case "NEAR": if !unread.contains("NEAR") { unread.append("NEAR") }; continue
            case "(", ")": if !unread.contains("parentheses") { unread.append("parentheses") }; continue
            default: break
            }
            var out = leaving
            leaving = false
            if piece.hasPrefix("-"), piece.count > 1 { out = true; piece.removeFirst() }
            let term: String
            var looked: [String] = []
            if piece.hasPrefix("\"") {
                let inner = piece.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                let plain = inner.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }).map(String.init)
                guard !plain.isEmpty else { continue }
                term = "\"" + plain.joined(separator: " ") + "\""
                looked = plain
            } else if piece.first?.isLetter == true || piece.first?.isNumber == true {
                let prefix = piece.hasSuffix("*")
                let bare = prefix ? String(piece.dropLast()) : piece
                term = "\"\(bare)\"" + (prefix ? "*" : "")
                looked = [piece]
            } else {
                continue  // punctuation on its own
            }
            if out {
                left.append(term)
            } else {
                words += looked
                plainTerms.append(term.replacingOccurrences(of: "*", with: "").hasPrefix("\"") && looked.count > 1
                                  ? term : looked.joined(separator: " ").replacingOccurrences(of: "*", with: ""))
                if joining, !groups.isEmpty { groups[groups.count - 1].append(term) } else { groups.append([term]) }
            }
            joining = false
        }
        var problem: String?
        if !unread.isEmpty {
            problem = (unread.contains("NEAR") ? "NEAR isn’t read" : "Parentheses aren’t read")
                + (unread.count > 1 ? " (nor parentheses)" : "") + ": searching for the words themselves."
        }
        guard !groups.isEmpty else {
            if !left.isEmpty { problem = "Add a word to look for: a search can’t be only words left out." }
            return BibleQuery(expression: "", words: [], problem: problem, hasLeftOut: !left.isEmpty)
        }
        var expression = groups.map { $0.count > 1 ? "(" + $0.joined(separator: " OR ") + ")" : $0[0] }.joined(separator: " AND ")
        for term in left { expression += " NOT " + term }
        return BibleQuery(expression: expression, words: words, problem: problem, notesQuery: plainTerms.joined(separator: " "),
                          hasOr: groups.contains { $0.count > 1 }, hasLeftOut: !left.isEmpty)
    }

    /// The query's FTS5 expression (`query`), as the web app's search called it.
    static func expression(for query: String) -> String { Self.query(query).expression }

    /// Where a Bible search looks: all the Bible, one testament ("OT", "NT"), a group of books or one
    /// book, made from the notes list's Book choice (`NoteFilter.book`: "", "ot", "nt", "group:…", a book).
    enum Scope: Hashable, Sendable {
        case all
        case testament(String)
        case books([String])
        case book(String)

        init(_ spec: String) {
            switch spec {
            case "": self = .all
            case "ot", "nt": self = .testament(spec.uppercased())
            case let group where group.hasPrefix("group:"):
                self = .books(NoteFilter.groups.first { $0.name == String(group.dropFirst(6)) }?.books ?? [])
            default: self = .book(spec)
            }
        }

        fileprivate func ftsFilter(byTestament: [String: [String]]) -> (clause: String, args: [Any?], empty: Bool) {
            switch self {
            case .all: return ("", [], false)
            case .testament(let t):
                let names = byTestament[t] ?? []
                guard !names.isEmpty else { return ("", [], true) }
                return (" AND book IN (\(names.map { _ in "?" }.joined(separator: ",")))", names, false)
            case .books(let names):
                guard !names.isEmpty else { return ("", [], true) }
                return (" AND book IN (\(names.map { _ in "?" }.joined(separator: ",")))", names, false)
            case .book(let b): return (" AND book=?", [b], false)
            }
        }
    }

    func search(_ text: String, scope: Scope = .all, offset: Int = 0, limit: Int = 50) -> (hits: [Hit], total: Int) {
        let expression = Self.expression(for: text)
        guard !expression.isEmpty, text.count <= 250 else { return ([], 0) }
        let meta = bookMeta()
        let filter = scope.ftsFilter(byTestament: meta.byTestament)
        guard !filter.empty else { return ([], 0) }
        // Single FTS5 scan with no JOIN chapters and no highlight() over all rows:
        // sort lightweight (rowid, order, chapter, verse) in Swift and run highlight() ONLY on the ≤limit page.
        var matched: [(rowid: Int64, order: Int, book: String, chapter: Int, verse: Int)] = []
        try? query("""
            SELECT rowid, book, chapter, verse FROM verse_search
            WHERE verse_search MATCH ?\(filter.clause)
            """, [expression] + filter.args) {
            let book = self.text($0, 1)
            matched.append((sqlite3_column_int64($0, 0), meta.order[book] ?? 999, book,
                            Int(sqlite3_column_int64($0, 2)), Int(sqlite3_column_int64($0, 3))))
        }
        let total = matched.count
        guard total > 0, limit > 0 else { return ([], total) }
        let start = max(0, offset)
        guard start < total else { return ([], total) }
        matched.sort { ($0.order, $0.chapter, $0.verse) < ($1.order, $1.chapter, $1.verse) }
        let page = matched[start..<min(total, start + limit)]
        let placeholders = page.map { _ in "?" }.joined(separator: ",")
        let rowIDs: [Any?] = page.map { Int($0.rowid) }
        var byRowID: [Int64: (text: String, lit: [NSRange])] = [:]
        byRowID.reserveCapacity(page.count)
        try? query("""
            SELECT rowid, text, highlight(verse_search, 4, char(1), char(2)) FROM verse_search
            WHERE verse_search MATCH ? AND rowid IN (\(placeholders))
            """, [expression] + rowIDs) {
            let rid = sqlite3_column_int64($0, 0)
            byRowID[rid] = (self.text($0, 1), Self.marked(self.text($0, 2)))
        }
        let hits = page.compactMap { row -> Hit? in
            guard let body = byRowID[row.rowid] else { return nil }
            return Hit(book: row.book, chapter: row.chapter, verse: row.verse, text: body.text, lit: body.lit)
        }
        return (hits, total)
    }

    /// Where FTS5's `highlight` put its marks (\u{1} before a matched word, \u{2} after), as ranges of
    /// the unmarked text.
    static func marked(_ text: String) -> [NSRange] {
        var ranges: [NSRange] = [], at = 0, start: Int?
        for unit in text.utf16 {
            switch unit {
            case 1: start = at
            case 2: if let s = start { ranges.append(NSRange(location: s, length: at - s)) }; start = nil
            default: at += 1
            }
        }
        return ranges
    }

    /// How many verses each book has for a search, in the Bible's order (Search's By book row).
    func bookCounts(_ text: String, scope: Scope = .all) -> [(book: String, count: Int)] {
        let expression = Self.expression(for: text)
        guard !expression.isEmpty, text.count <= 250 else { return [] }
        let meta = bookMeta()
        let filter = scope.ftsFilter(byTestament: meta.byTestament)
        guard !filter.empty else { return [] }
        var found: [(book: String, count: Int)] = []
        try? query("""
            SELECT book, COUNT(*) FROM verse_search
            WHERE verse_search MATCH ?\(filter.clause) GROUP BY book
            """, [expression] + filter.args) {
            found.append((self.text($0, 0), Int(sqlite3_column_int64($0, 1))))
        }
        found.sort { (meta.order[$0.book] ?? 999) < (meta.order[$1.book] ?? 999) }
        return found
    }
}
