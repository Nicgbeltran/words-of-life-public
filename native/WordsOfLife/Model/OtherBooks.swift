import Foundation

/// The books outside the 66 (docs/native-plan.md decision 73, server/bibles.py): the Apocrypha
/// (the KJV's, the Douay's and the Vulgate's deuterocanonical books and additions) and the
/// Septuagint's own books, each verse at the KJV Apocrypha's numbering with every text's own number
/// where it differs, read from library.sqlite3's `extra_books` and `extra_verses`. Also the new
/// translations' own verse numbers (`bible_numbers`: the Vulgate's Psalm 22 at Psalm 23) and how
/// much of the Bible a partial translation has.
extension OpenLibrary {
    struct OtherBook: Identifiable, Hashable {
        var id: String
        var name: String
        var group: String
        var chapters: Int
        /// Who receives it as Scripture and where it's printed (server/bibles.py EXTRA_BOOKS).
        var status: String
        /// The texts that have it: the KJV's Apocrypha (whose numbers they're at), the translations, the Septuagint.
        var texts: [Source]
        /// The name used in tabs and places; the list retains the longer library name.
        var shortName: String { id == "PS2" ? "Psalm 151" : name.components(separatedBy: " (").first ?? name }
        /// "Psalm 151", or the book and a chapter.
        func title(_ chapter: Int) -> String { chapters == 1 ? shortName : "\(shortName) \(chapter)" }
    }

    func table(_ name: String) -> Bool {
        var found = false
        query("SELECT 1 FROM sqlite_master WHERE name=?", [name]) { _ in found = true }
        return found
    }

    var hasOtherBooks: Bool {
        var found = false
        if table("extra_books") { query("SELECT 1 FROM extra_books LIMIT 1") { _ in found = true } }
        return found
    }

    /// Every book outside the 66 some text has, in the KJV Apocrypha's order, then the Septuagint's own.
    func otherBooks() -> [OtherBook] {
        guard table("extra_books") else { return [] }
        var texts: [String: [Source]] = [:]
        query("""
            SELECT e.book, e.source, COALESCE(s.kind,''), COALESCE(s.name,e.source), COALESCE(s.short,e.source), COALESCE(s.licence,''), COUNT(*)
            FROM extra_verses e LEFT JOIN sources s ON s.id=e.source GROUP BY e.book, e.source ORDER BY (CASE s.kind WHEN 'apocrypha' THEN 0 WHEN 'translation' THEN 1 ELSE 2 END), s.ord
            """) { r in
            texts[r.text(0), default: []].append(Source(id: r.text(1), kind: r.text(2), name: r.text(3), short: r.text(4),
                                                         licence: r.text(5), rows: r.int(6)))
        }
        var books: [OtherBook] = []
        query("SELECT id, name, grp, chapters, status FROM extra_books ORDER BY ord") { r in
            books.append(OtherBook(id: r.text(0), name: r.text(1), group: r.text(2), chapters: r.int(3), status: r.text(4),
                                   texts: texts[r.text(0)] ?? []))
        }
        return books
    }

    func otherBook(_ id: String) -> OtherBook? { otherBooks().first { $0.id == id } }

    /// One text's row of a verse of a book outside the 66 (lane notes-outside-the-66): the words
    /// a page of the books' reader is made of.
    struct OtherRow {
        /// At the KJV Apocrypha's numbering; 0 for words before verse 1 (Sirach's prologue,
        /// Sirach 51's superscription).
        var verse: Int
        var text: String
        var native: String?
        var heading: String?
    }

    /// A chapter of a book in one text, verse by verse at the KJV Apocrypha's numbering.
    func otherRows(text: String, book: String, chapter: Int) -> [OtherRow] {
        guard table("extra_verses") else { return [] }
        var rows: [OtherRow] = []
        query("SELECT verse, text, native, heading FROM extra_verses WHERE source=? AND book=? AND chapter=? ORDER BY verse",
              [text, book, chapter]) { r in
            rows.append(OtherRow(verse: r.int(0), text: r.text(1), native: r.optionalText(2), heading: r.optionalText(3)))
        }
        return rows
    }

    /// The chapters one text has of a book, in order, and whether it has words before chapter 1's
    /// first verse (Sirach's prologue).
    func otherChapters(text: String, book: String) -> (chapters: [Int], prologue: Bool) {
        guard table("extra_verses") else { return ([], false) }
        var chapters: [Int] = [], prologue = false
        query("SELECT chapter, MIN(verse), MAX(verse) FROM extra_verses WHERE source=? AND book=? GROUP BY chapter ORDER BY chapter",
              [text, book]) { r in
            if r.int(2) >= 1 { chapters.append(r.int(0)) }
            if r.int(0) == 1, r.int(1) == 0 { prologue = true }
        }
        return (chapters, prologue)
    }

    /// {verse: the text's own number} where a translation numbers a chapter's verses otherwise
    /// (server/bibles.py `numbers`): the Vulgate's "Psalm 22:1" at Psalm 23:1.
    func numbers(source: String, book: String, chapter: Int) -> [Int: String] {
        guard table("bible_numbers") else { return [:] }
        var found: [Int: String] = [:]
        query("SELECT verse, native FROM bible_numbers WHERE source=? AND book=? AND chapter=?", [source, book, chapter]) {
            found[$0.int(0)] = $0.text(1)
        }
        return found
    }

    /// What part of the Bible a translation has, when it isn't all of it: "New Testament",
    /// "Genesis–Deuteronomy", "New Testament and 17 Old Testament books"; nil for the whole Bible.
    func coverage(_ source: Source) -> String? {
        if source.kind == "septuagint" { return "Old Testament" }
        guard source.kind == "translation", source.rows > 0, source.rows < 30_500 else { return nil }
        // Asked each time the reader's menus are drawn: the answer is kept for the library as built.
        let key = "\(ObjectIdentifier(self).hashValue)|\(source.id)|\(source.rows)|\(source.name)"
        if let known = CoverageCache.shared.value(key) { return known.isEmpty ? nil : known }
        let found = findCoverage(source)
        CoverageCache.shared.set(key, found ?? "")
        return found
    }

    private func findCoverage(_ source: Source) -> String? {
        var books = Set<String>()
        query("SELECT DISTINCT book FROM bible WHERE source=?", [source.id]) { books.insert($0.text(0)) }
        let old = Set(LinksOut.books.prefix(39)), new = Set(LinksOut.books.dropFirst(39))
        let hasOld = books.intersection(old), hasNew = books.intersection(new)
        func part(_ count: Int, of all: Int, _ testament: String) -> String {
            count == all ? testament : "\(count) \(testament) book\(count == 1 ? "" : "s")"
        }
        if hasOld.isEmpty { return part(hasNew.count, of: new.count, "New Testament") }
        if hasNew.isEmpty {
            if books == Set(LinksOut.books.prefix(5)) { return "Genesis–Deuteronomy" }
            return part(hasOld.count, of: old.count, "Old Testament")
        }
        return part(hasNew.count, of: new.count, "New Testament") + " and " + part(hasOld.count, of: old.count, "Old Testament")
    }

    /// What part of the Bible each partial translation has, as worked out once.
    final class CoverageCache: @unchecked Sendable {
        static let shared = CoverageCache()
        private var values: [String: String] = [:]
        private let lock = NSLock()
        func value(_ key: String) -> String? { lock.lock(); defer { lock.unlock() }; return values[key] }
        func set(_ key: String, _ value: String) { lock.lock(); values[key] = value; lock.unlock() }
    }

    /// True when most of a text's first letters are Greek, so it's set in a face that has Greek.
    static func isGreek(_ text: String) -> Bool {
        var greek = 0, letters = 0
        for scalar in text.unicodeScalars.prefix(200) where CharacterSet.letters.contains(scalar) {
            letters += 1
            if (0x370...0x3FF).contains(scalar.value) || (0x1F00...0x1FFF).contains(scalar.value) { greek += 1 }
        }
        return letters > 0 && greek * 2 > letters
    }
}
