import Foundation
import os
import SQLite3

/// The reference data the web app loads (README › Cross-references, Word study, People and places):
/// OpenBible.info cross-references, STEPBible's Hebrew and Greek words and lexicons, and
/// Theographic's people, places and events. Read only, from the same files: on the Mac the web
/// app's data folder; on iPhone and iPad the app's Documents/Reference folder (copied there with
/// Finder). Never synced or exported; a file that isn't there just turns its panel off.
final class ReferenceData {
    struct CrossRef: Hashable, Identifiable {
        var book: String, chapter: Int, start: Int, end: Int, votes: Int, fromVerse: Int, continues: Bool
        /// Where one that runs into the next chapter ends (lane library-fixes: kept whole in a topic study).
        var endChapter: Int? = nil, endVerse: Int? = nil
        /// One that runs on is told from a plain reference to its first verse.
        var id: String { "\(book) \(chapter):\(start)-\(end)" + (continues ? "+\(endChapter ?? 0):\(endVerse ?? 0)" : "") }
        var label: String { "\(book) \(chapter):\(start)" + (end != start ? "–\(end)" : "") + (continues ? " …" : "") }
    }
    struct Word: Hashable, Identifiable {
        var verse: Int, position: Int, language: String, original: String, translit: String, gloss: String
        var strong: String, grammar: String, lemma: String, lexicalGloss: String
        /// The dictionary form's transliteration (the lexicon's); only `chapterWords` reads it.
        var lemmaTranslit = ""
        var id: String { "\(verse).\(position)" }
        var hebrew: Bool { language == "H" }
    }
    struct Entry: Hashable {
        var strong: String, lemma: String, translit: String, morph: String, gloss: String, definition: String
    }
    struct Place: Hashable, Identifiable {
        var book: String, chapter: Int, verse: Int, detail: String = ""
        var id: String { "\(book) \(chapter):\(verse)" }
    }
    struct WordStudy {
        var strong: String, entry: Entry?, occurrences: Int, glosses: [(gloss: String, count: Int)], places: [Place]
    }
    /// A person, place or event to open (the drawer's item).
    struct Item: Hashable, Identifiable {
        enum Kind: String { case word, person, place, event }
        var kind: Kind
        var id: String
        var name: String
        /// A clipping opens this word at the exact source card, without saving a view preference.
        var clippingSource: String? = nil
    }
    struct Here {
        var people: [(item: Item, verses: [Int])] = []
        var places: [(item: Item, verses: [Int])] = []
        var events: [(item: Item, verses: [Int])] = []
        var isEmpty: Bool { people.isEmpty && places.isEmpty && events.isEmpty }
    }
    struct Detail {
        var item: Item
        var lines: [String] = []
        var description = ""
        var groups: [(label: String, items: [Item])] = []
        var latitude: Double?
        var longitude: Double?
        var places: [Place] = []
    }

    static let crossrefAttribution = "Cross-references from OpenBible.info, CC BY"
    static let wordAttribution = "Hebrew and Greek from STEPBible.org (Tyndale House, Cambridge), CC BY 4.0"
    static let peopleAttribution = "People, places and events from Theographic Bible Metadata by Robert Rouse (viz.bible), CC BY-SA 4.0; Easton’s Bible Dictionary"

    static var folder: URL {
        if Store.startup.isStrayCopy { return Store.folder.appendingPathComponent("Reference", isDirectory: true) }
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["WOL_REFERENCE_DIR"] { return URL(fileURLWithPath: dir, isDirectory: true) }
        #endif
        #if os(macOS)
        return URL.applicationSupportDirectory.appending(path: PublicEdition.supportFolder, directoryHint: .isDirectory)
        #else
        return URL.documentsDirectory.appending(path: "Reference", directoryHint: .isDirectory)
        #endif
    }

    private let crossrefs: SQLiteReader?
    private let words: SQLiteReader?
    private let people: SQLiteReader?
    private let nasbNotes: SQLiteReader?
    /// OpenBible's places with their possible sites, their photographs and the relief (Geo.swift).
    private let atlas: SQLiteReader?
    /// NASB95's words lined up with the Greek and Hebrew (NasbAlignment.swift).
    let nasbLinks: SQLiteReader?
    /// How NASB95, the ESV and the NIV render each word (Renderings.swift).
    let renderingRows: SQLiteReader?
    var hasCrossrefs: Bool { crossrefs != nil }
    /// The Treasury of Scripture Knowledge, Enhanced is in crossrefs.sqlite3 too (server/tske.py).
    let hasTSK: Bool
    var hasWords: Bool { words != nil }
    var hasPeople: Bool { people != nil }
    /// Textual variants (TextualVariants.swift), from variants.sqlite3 in the same folder.
    let variants: TextualVariants

    /// A query on people.sqlite3, for readers kept in their own files (Atlas.swift).
    func queryPeople(_ sql: String, _ args: [Any?] = [], row: (SQLiteReader.Row) -> Void) { people?.query(sql, args, row: row) }
    /// A query on atlas.sqlite3 (Geo.swift).
    func queryAtlas(_ sql: String, _ args: [Any?] = [], row: (SQLiteReader.Row) -> Void) { atlas?.query(sql, args, row: row) }

    init(folder: URL = ReferenceData.folder) {
        crossrefs = SQLiteReader(folder.appending(path: "crossrefs.sqlite3"))
        var tsk = false
        crossrefs?.query("SELECT 1 FROM sqlite_master WHERE name='tsk_refs'") { _ in tsk = true }
        hasTSK = tsk
        words = SQLiteReader(folder.appending(path: "wordstudy.sqlite3"))
        people = SQLiteReader(folder.appending(path: "people.sqlite3"))
        nasbNotes = SQLiteReader(folder.appending(path: "nasb95-notes.sqlite3"))
        atlas = SQLiteReader(folder.appending(path: "atlas.sqlite3"))
        nasbLinks = SQLiteReader(folder.appending(path: NasbWords.fileName))
        renderingRows = SQLiteReader(folder.appending(path: Renderings.fileName))
        variants = TextualVariants(folder: folder)
    }

    // MARK: Cross-references

    /// OpenBible's cross-references from verses, with the TSKe's (server/tske.py, votes 0, `ord` the
    /// Treasury's own order: its phrases' references, then the verses pointing back) when the file has
    /// them: one row a reference, the `from` filter in each half so both use their index. `phrase`: 1
    /// for a reference under one of the verse's phrases in the TSKe, 0 for its reciprocal links and
    /// OpenBible's.
    private func crossrefRows(_ where_: String) -> String {
        let openBible = "SELECT from_verse,to_book,to_chapter,to_start,to_end_chapter,to_end,votes,0 AS ord,0 AS phrase FROM crossrefs WHERE \(where_)"
        guard hasTSK else { return openBible }
        return openBible + " UNION ALL SELECT from_verse,to_book,to_chapter,to_start,to_end_chapter,to_end,0,rowid,reciprocal=0 FROM tsk_refs WHERE \(where_)"
    }

    private func crossrefArgs(_ args: [Any?]) -> [Any?] { hasTSK ? args + args : args }

    /// The votes that make an OpenBible reference strong. The margin's glosses count and name only
    /// the strong ones (decision 126: Romans 7:4 read "+44 more"): OpenBible's with this many votes
    /// or more and the TSKe's under the verse's phrases. Its reciprocal links (verses elsewhere that
    /// point here) and OpenBible's barely voted ones are in the Cross refs tab, which lists every one.
    static let strongVotes = 5

    /// Keeps a target's group only when one of its rows is strong (`strong`), else every group.
    private func strongOnly(_ strong: Bool) -> String {
        strong ? "HAVING MAX(votes) >= \(Self.strongVotes) OR MAX(phrase) = 1" : ""
    }

    /// The strongest cross-references from the chosen verses, one per target (its best votes; the
    /// TSKe's own at 0, after OpenBible's voted ones); every one with a nil `limit`, the strong ones
    /// only with `strong` (the margin's).
    func crossReferences(book: String, chapter: Int, start: Int, end: Int, limit: Int? = 12, strong: Bool = false) -> [CrossRef] {
        guard let crossrefs, start >= 1, end >= start else { return [] }
        var found: [CrossRef] = []
        crossrefs.query("""
            SELECT to_book,to_chapter,to_start,to_end_chapter,to_end,MAX(votes),MIN(from_verse) FROM (\(crossrefRows("from_book=? AND from_chapter=? AND from_verse BETWEEN ? AND ?")))
            GROUP BY to_book,to_chapter,to_start,to_end_chapter,to_end \(strongOnly(strong)) ORDER BY MAX(votes) DESC, MIN(ord), MIN(from_verse) LIMIT ?
            """, crossrefArgs([book, chapter, start, end]) + [limit ?? -1]) { r in
            let toChapter = r.int(1), endChapter = r.int(3)
            found.append(CrossRef(book: r.text(0), chapter: toChapter, start: r.int(2),
                                  end: endChapter == toChapter ? r.int(4) : r.int(2), votes: r.int(5), fromVerse: r.int(6),
                                  continues: endChapter != toChapter,
                                  endChapter: endChapter != toChapter ? endChapter : nil, endVerse: endChapter != toChapter ? r.int(4) : nil))
        }
        return found
    }

    /// How many passages the chosen verses point to, each counted once (as `crossReferences` lists
    /// them): the full count for the Cross refs tab's label.
    func crossReferenceCount(book: String, chapter: Int, start: Int, end: Int) -> Int {
        guard let crossrefs, start >= 1, end >= start else { return 0 }
        var count = 0
        crossrefs.query("""
            SELECT COUNT(*) FROM (SELECT 1 FROM (\(crossrefRows("from_book=? AND from_chapter=? AND from_verse BETWEEN ? AND ?")))
            GROUP BY to_book,to_chapter,to_start,to_end_chapter,to_end)
            """, crossrefArgs([book, chapter, start, end])) { count = $0.int(0) }
        return count
    }

    /// Each verse's count of passages it points to, for a whole chapter in one query (the margin's
    /// "+20 more", `strong`); verses with none are left out.
    func crossReferenceCounts(book: String, chapter: Int, strong: Bool = false) -> [Int: Int] {
        guard let crossrefs else { return [:] }
        var counts: [Int: Int] = [:]
        crossrefs.query("""
            SELECT from_verse, COUNT(*) FROM (SELECT from_verse FROM (\(crossrefRows("from_book=? AND from_chapter=?")))
            GROUP BY from_verse,to_book,to_chapter,to_start,to_end_chapter,to_end \(strongOnly(strong))) GROUP BY from_verse
            """, crossrefArgs([book, chapter])) { counts[$0.int(0)] = $0.int(1) }
        return counts
    }

    /// A verse's entry in the Treasury of Scripture Knowledge, Enhanced, as the book prints it: its
    /// references under the words of the verse they explain, notes, and the verses pointing here
    /// ("Reciprocal"); verse 0 is the chapter's outline. Nil without the TSKe or an entry.
    func tskEntry(book: String, chapter: Int, verse: Int) -> [TSK.Group]? {
        guard hasTSK, let crossrefs else { return nil }
        var body: Data?
        crossrefs.query("SELECT body FROM tsk_verses WHERE book=? AND chapter=? AND verse=?", [book, chapter, verse]) { body = $0.blob(0) }
        guard let body, let groups = TSK.groups(body), !groups.isEmpty else { return nil }
        return groups
    }

    // MARK: Hebrew and Greek

    /// The original-language words of verses; a psalm's title (verse 0) comes with verse 1.
    func verseWords(book: String, chapter: Int, start: Int, end: Int) -> [(verse: Int, words: [Word])] {
        guard let words, start >= 1, end >= start else { return [] }
        var byVerse: [Int: [Word]] = [:]
        words.query("""
            SELECT w.verse,w.position,w.language,w.original,w.translit,w.gloss,w.strong,w.grammar,IFNULL(l.lemma,''),IFNULL(l.gloss,'')
            FROM words w LEFT JOIN lexicon l ON l.strong=w.strong WHERE w.book=? AND w.chapter=? AND w.verse BETWEEN ? AND ?
            ORDER BY w.verse,w.position
            """, [book, chapter, start == 1 ? 0 : start, min(end, start + 2)]) { r in
            byVerse[r.int(0), default: []].append(Word(verse: r.int(0), position: r.int(1), language: r.text(2), original: r.text(3),
                                                       translit: r.text(4), gloss: r.text(5), strong: r.text(6), grammar: r.text(7),
                                                       lemma: r.text(8), lexicalGloss: r.text(9)))
        }
        return byVerse.keys.sorted().map { ($0, byVerse[$0]!) }
    }

    /// Every original-language word of a chapter, by verse (a psalm's title is verse 0), for
    /// reading under the English.
    func chapterWords(book: String, chapter: Int) -> [Int: [Word]] {
        guard let words else { return [:] }
        var byVerse: [Int: [Word]] = [:]
        words.query("""
            SELECT w.verse,w.position,w.language,w.original,w.translit,w.gloss,w.strong,w.grammar,IFNULL(l.lemma,''),IFNULL(l.gloss,''),
                   IFNULL(l.translit,'')
            FROM words w LEFT JOIN lexicon l ON l.strong=w.strong WHERE w.book=? AND w.chapter=? ORDER BY w.verse,w.position
            """, [book, chapter]) { r in
            byVerse[r.int(0), default: []].append(Word(verse: r.int(0), position: r.int(1), language: r.text(2), original: r.text(3),
                                                       translit: r.text(4), gloss: r.text(5), strong: r.text(6), grammar: r.text(7),
                                                       lemma: r.text(8), lexicalGloss: r.text(9), lemmaTranslit: r.text(10)))
        }
        return byVerse
    }

    // MARK: NASB's notes, italics and headings (NasbExtras.swift)

    var hasNasbNotes: Bool {
        #if PUBLIC_EDITION
        if Self.studyExtras != nil { return true }
        #endif
        return nasbNotes != nil
    }

    #if PUBLIC_EDITION
    /// The public edition's study Bible (the BSB) has no notes file of its own: its headings and
    /// footnotes come from the library, in the same form (AppModel.extras, set at launch).
    static var studyExtras: ((String, Int) -> NasbChapter?)?
    #endif

    /// A chapter's notes, italics and headings, when they were read against this very text.
    func nasb(book: String, chapter: Int, hash: String) -> NasbChapter? {
        #if PUBLIC_EDITION
        if let studyExtras = Self.studyExtras { return studyExtras(book, chapter) }
        #endif
        guard let nasbNotes else { return nil }
        var built: String?
        nasbNotes.query("SELECT hash FROM chapters WHERE book=? AND chapter=?", [book, chapter]) { built = $0.text(0) }
        guard built == hash else { return nil }
        var found = NasbChapter()
        nasbNotes.query(#"SELECT verse,start,"end" FROM italics WHERE book=? AND chapter=? ORDER BY verse,start"#, [book, chapter]) { r in
            if r.int(2) > r.int(1) { found.verses[r.int(0), default: NasbVerse()].italics.append(r.int(1)..<r.int(2)) }
        }
        nasbNotes.query(#"SELECT verse,"offset",letter,text FROM notes WHERE book=? AND chapter=? ORDER BY verse,"offset",letter"#,
                        [book, chapter]) { r in
            found.verses[r.int(0), default: NasbVerse()].notes.append(NasbNote(offset: r.int(1), letter: r.text(2), text: r.text(3)))
        }
        // A file built before poetry lines (lane Data honest) has no such table: the query returns nothing.
        nasbNotes.query(#"SELECT verse,"offset" FROM lines WHERE book=? AND chapter=? ORDER BY verse,"offset""#, [book, chapter]) { r in
            found.lines[r.int(0), default: []].append(r.int(1))
        }
        // A file built before headings (web 0.28) has no such table: the query returns nothing.
        nasbNotes.query(#"SELECT verse,"at",kind,text,italics,notes FROM headings WHERE book=? AND chapter=? ORDER BY position"#,
                        [book, chapter]) { r in
            guard let kind = NasbHeading.Kind(rawValue: r.text(2)) else { return }
            let italics = (try? JSONSerialization.jsonObject(with: Data(r.text(4).utf8)) as? [[Int]]) ?? []
            let notes = (try? JSONSerialization.jsonObject(with: Data(r.text(5).utf8)) as? [[String: Any]]) ?? []
            found.headings.append(NasbHeading(
                verse: r.int(0), at: r.int(1), kind: kind, text: r.text(3),
                italics: italics.compactMap { $0.count == 2 && $0[1] > $0[0] ? $0[0]..<$0[1] : nil },
                notes: notes.compactMap { n in
                    guard let offset = n["offset"] as? Int, let letter = n["letter"] as? String, let text = n["text"] as? String else { return nil }
                    return NasbNote(offset: offset, letter: letter, text: text)
                }))
        }
        return found
    }

    /// A book's section headings and Psalm 119's stanzas, for the passage picker's contents and
    /// its verse grid: only in chapters whose text is the one they were read against (`hashes`,
    /// Library.hashes), as in the reader.
    func sections(book: String, hashes: [String: String]) -> [PassagePicking.Section] {
        guard let nasbNotes else { return [] }
        var built: [Int: String] = [:]
        nasbNotes.query("SELECT chapter, hash FROM chapters WHERE book=?", [book]) { built[$0.int(0)] = $0.text(1) }
        var found: [PassagePicking.Section] = []
        nasbNotes.query("""
            SELECT chapter, verse, text FROM headings WHERE book=? AND kind IN ('section','stanza') ORDER BY chapter, position
            """, [book]) { r in
            let chapter = r.int(0)
            guard let hash = built[chapter], hashes["\(book)|\(chapter)"] == hash else { return }
            found.append(.init(book: book, chapter: chapter, verse: r.int(1), title: r.text(2)))
        }
        return found
    }

    /// Section headings holding every word typed ("sower" → The Parable of the Sower), in no
    /// particular order (the picker sorts them by book); the same check as `sections`.
    func findSections(_ text: String, hashes: [String: String], limit: Int = 60) -> [PassagePicking.Section] {
        guard let nasbNotes else { return [] }
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "’" && $0 != "'" })
            .map(String.init).filter { $0.count >= 2 }
        guard !words.isEmpty, words.joined().count >= 3 else { return [] }
        func escaped(_ w: String) -> String {
            "%" + w.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_") + "%"
        }
        let clauses = words.map { _ in #"h.text LIKE ? ESCAPE '\'"# }.joined(separator: " AND ")
        var found: [PassagePicking.Section] = []
        nasbNotes.query("""
            SELECT h.book, h.chapter, h.verse, h.text, c.hash FROM headings h
            JOIN chapters c ON c.book=h.book AND c.chapter=h.chapter
            WHERE h.kind IN ('section','stanza') AND \(clauses) LIMIT ?
            """, words.map { escaped($0) as Any? } + [limit * 2]) { r in
            let book = r.text(0), chapter = r.int(1)
            guard hashes["\(book)|\(chapter)"] == r.text(4) else { return }
            if found.count < limit { found.append(.init(book: book, chapter: chapter, verse: r.int(2), title: r.text(3))) }
        }
        return found
    }

    /// A chapter's Greek (or, since W1-94, Hebrew) words, verse by verse, for linking the Greek or
    /// Hebrew a commentary discusses (server/wordstudy.py `chapter_words`). The last chapter asked for
    /// is kept, since the commentary column asks again as you read.
    func chapterGreek(book: String, chapter: Int) -> [(verse: Int, words: [CommentGreek.Word])] {
        let key = "\(book)|\(chapter)"
        if let cached = greekCache, cached.key == key { return cached.verses }
        var byVerse: [Int: [CommentGreek.Word]] = [:]
        words?.query("""
            SELECT w.verse,w.original,w.strong,l.lemma FROM words w LEFT JOIN lexicon l ON l.strong=w.strong
            WHERE w.book=? AND w.chapter=? AND w.language IN ('G','H') ORDER BY w.verse,w.position
            """, [book, chapter]) { r in
            byVerse[r.int(0), default: []].append(.init(original: r.text(1), strong: r.text(2), lemma: r.optionalText(3)))
        }
        let verses = byVerse.keys.sorted().map { (verse: $0, words: byVerse[$0]!) }
        greekCache = (key, verses)
        return verses
    }
    private var greekCache: (key: String, verses: [(verse: Int, words: [CommentGreek.Word])])?

    /// The lexicon's dictionary forms (CommentGreek.lexiconIndex), Greek with the New Testament's word
    /// forms and, since W1-94, Hebrew, for words a note cites from outside its verses; nil for a text
    /// with neither. Each language is read the first time a note with its words is shown.
    func greekLexicon(for text: String) -> [String: CommentGreek.Word]? {
        guard CommentGreek.hasGreek(text) else { return nil }
        let hebrew = text.unicodeScalars.contains { (0x05D0...0x05EA).contains($0.value) }
        let greek = text.unicodeScalars.contains { CommentGreek.isLetter($0) && !(0x05D0...0x05EA).contains($0.value) }
        switch (greek, hebrew) {
        case (true, true): return bothLexicons()
        case (false, true): return hebrewLexicon()
        default: return greekLexicon()
        }
    }

    /// The indexes, built once each behind a lock the way PieceElements is (lane speed-audit, fix
    /// 11): `warmLexicons` builds them on a worker ahead of the first note with Greek, and a thread
    /// that asks before that builds its own, the first result stored standing. The lazy vars this
    /// replaces folded 22k Greek forms on the main thread at that first note, and weren't safe to
    /// ask from two threads.
    private let lexicons = LexiconMemo()
    final class LexiconMemo: @unchecked Sendable {
        private let lock = NSLock()
        private var built: [String: [String: CommentGreek.Word]] = [:]
        private var warming = false
        private var builds = 0

        /// The index under `key`, built outside the lock when it isn't there yet.
        func value(_ key: String, build: () -> [String: CommentGreek.Word]) -> [String: CommentGreek.Word] {
            lock.lock()
            if let known = built[key] { lock.unlock(); return known }
            lock.unlock()
            let made = build()
            lock.lock()
            defer { lock.unlock() }
            if let known = built[key] { return known }
            builds += 1
            built[key] = made
            return made
        }

        /// True the first time: the one worker that warms.
        func startWarming() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if warming { return false }
            warming = true
            return true
        }

        /// How many indexes were built and kept (the tests: once each, however many threads asked).
        var buildCount: Int { lock.lock(); defer { lock.unlock() }; return builds }
    }
    private func greekLexicon() -> [String: CommentGreek.Word] { lexicons.value("G") { lexicon(language: "G") } }
    private func hebrewLexicon() -> [String: CommentGreek.Word] { lexicons.value("H") { lexicon(language: "H") } }
    /// Both, made once (a note with Greek and Hebrew is drawn again and again); their keys never meet.
    private func bothLexicons() -> [String: CommentGreek.Word] {
        lexicons.value("GH") { greekLexicon().merging(hebrewLexicon()) { first, _ in first } }
    }
    /// How many lexicon indexes have been built (the tests).
    var lexiconBuilds: Int { lexicons.buildCount }

    /// Builds the Greek and Hebrew indexes on a worker, before the first note with Greek asks for
    /// them on the main thread (a commentary column, Every work or Verse by verse opening). Once:
    /// a later call finds them built or building.
    func warmLexicons() {
        guard words != nil, lexicons.startWarming() else { return }
        Task.detached(priority: .utility) { [self] in
            _ = greekLexicon()
            _ = hebrewLexicon()
        }
    }

    private func lexicon(language: String) -> [String: CommentGreek.Word] {
        guard let words = self.words else { return [:] }
        var entries: [(strong: String, lemma: String)] = [], forms: [(form: String, strong: String)] = []
        words.query("SELECT strong,lemma FROM lexicon WHERE strong LIKE ? AND lemma<>'' ORDER BY strong", [language + "%"]) { r in entries.append((r.text(0), r.text(1))) }
        // Greek's forms too (22k); Hebrew's dictionary forms only: its 120k forms took 470 ms to fold on an
        // M5 Mac, too long for the first draw of a note, and the note's own verses link their forms anyway.
        if language == "G" {
            words.query("SELECT DISTINCT original,strong FROM words WHERE language=? AND strong<>'' ORDER BY original,strong", [language]) { r in
                forms.append((r.text(0), r.text(1)))
            }
        }
        return CommentGreek.lexiconIndex(entries, forms: forms)
    }

    /// A Strong's number: its lexicon entry, glosses and every verse it occurs in. A plain number
    /// (G25) takes in its meanings (G0025, G0025A…) and the most-used meaning's entry.
    func wordStudy(_ value: String, order: [String: Int]) -> WordStudy? {
        guard let words, let strong = Self.normalized(value) else { return nil }
        let plain = !(strong.last?.isLetter ?? false)
        let (match, args) = Self.strongMatch(strong)
        var entry: Entry?
        let entrySQL = plain
            ? "SELECT * FROM lexicon l WHERE l.strong >= ? AND l.strong < ? AND (l.strong=? OR l.strong GLOB ? || '[A-Z]') ORDER BY (SELECT COUNT(*) FROM words w WHERE w.strong=l.strong) DESC LIMIT 1"
            : "SELECT * FROM lexicon WHERE strong IN (?, substr(?,1,5)) ORDER BY strong=? DESC LIMIT 1"
        words.query(entrySQL, plain ? [strong, strong + "~", strong, strong] : [strong, strong, strong]) { r in
            entry = Entry(strong: r.text(0), lemma: r.text(1), translit: r.text(2), morph: r.text(3), gloss: r.text(4), definition: r.text(5))
        }
        var places: [Place] = [], occurrences = 0
        words.query("SELECT book,chapter,verse,COUNT(*),GROUP_CONCAT(gloss,' | ') FROM words WHERE \(match) GROUP BY book,chapter,verse", args) { r in
            places.append(Place(book: r.text(0), chapter: r.int(1), verse: r.int(2), detail: r.text(4)))
            occurrences += r.int(3)
        }
        var glosses: [(String, Int)] = []
        words.query("SELECT gloss,COUNT(*) AS n FROM words WHERE \(match) GROUP BY gloss ORDER BY n DESC LIMIT 12", args) { r in
            glosses.append((r.text(0), r.int(1)))
        }
        places.sort { (order[$0.book] ?? 99, $0.chapter, $0.verse) < (order[$1.book] ?? 99, $1.chapter, $1.verse) }
        return WordStudy(strong: strong, entry: entry, occurrences: occurrences, glosses: glosses, places: places)
    }

    private final class PartsCache: @unchecked Sendable {
        private let lock = NSLock()
        private var cache: [String: WordParts?] = [:]
        func value(_ key: String, read: () -> WordParts?) -> WordParts? {
            lock.lock()
            if let known = cache[key] { lock.unlock(); return known }
            lock.unlock()
            let made = read()
            lock.lock()
            defer { lock.unlock() }
            if cache.count >= 128 { cache.removeAll(keepingCapacity: true) }
            cache[key] = .some(made)
            return made
        }
    }
    private let partsCache = PartsCache()

    /// What a Greek word is built from and, for a checked word, whether its parts still carry its
    /// meaning (WordParts.swift; server/word_parts.py). A meaning-level number (G2564G) or a plain one
    /// whose lexicon has only meanings finds its row; nil for Hebrew, a word without parts, or a word-study
    /// file built before lane word-parts (no table, so no rows).
    func parts(_ value: String) -> WordParts? {
        guard let words, let strong = Self.normalized(value), strong.hasPrefix("G") else { return nil }
        return partsCache.value(strong) {
            let bare = String(strong.prefix(5))
            var key: String?
            let upper = bare + "["  // ASCII 91, immediately after 'Z' (90): uses word_parts_strong B-tree index
            words.query("""
                SELECT strong FROM word_parts
                WHERE strong IN (?, ?) OR (strong >= ? AND strong < ? AND length(strong) = length(?) + 1)
                ORDER BY strong=? DESC, strong=? DESC, strong LIMIT 1
                """, [strong, bare, bare + "A", upper, bare, strong, bare]) { r in key = r.text(0) }
            guard let key else { return nil }
            var steps: [[WordParts.Part]] = []
            words.query("SELECT step,part,part_strong,gloss FROM word_parts WHERE strong=? ORDER BY step,ord", [key]) { r in
                let step = r.int(0)
                while steps.count <= step { steps.append([]) }
                let partStrong = r.text(2)
                steps[step].append(WordParts.Part(text: r.text(1), strong: partStrong.isEmpty ? nil : partStrong, gloss: r.text(3)))
            }
            var found = WordParts(steps: steps.filter { !$0.isEmpty })
            words.query("SELECT verdict,reason,source FROM word_parts_checked WHERE strong IN (?, ?) ORDER BY strong=? DESC LIMIT 1",
                        [key, bare, key]) { r in
                found.verdict = WordParts.Verdict(rawValue: r.text(0))
                found.reason = r.text(1)
                found.source = r.text(2)
            }
            return found.steps.isEmpty ? nil : found
        }
    }

    /// How a word is used across the Bible: how many times in each book (most first), and in which
    /// forms (its grammar codes, most first), for the word study's breakdown.
    struct Usage: Equatable {
        var byBook: [Count] = []
        var forms: [Count] = []
        struct Count: Hashable { var name: String; var count: Int }
    }

    /// How many times the original text has a Strong's number, every extended number under it
    /// counted (H2617A and H2617B are H2617), as the renderings count it.
    func originalUses(_ strong: String) -> Int {
        guard let words, let bare = OpenLibrary.bareStrong(strong) else { return 0 }
        var n = 0
        let (match, args) = Self.bareMatch(bare)
        words.query("SELECT count(*) FROM words WHERE \(match)", args) { n = $0.int(0) }
        return n
    }

    /// Derives `Usage` directly from an already-fetched `uses(_:)` array (in rowid order), avoiding two redundant GROUP BY queries.
    static func usage(from uses: [Use]) -> Usage {
        var bookCounts: [String: (count: Int, first: Int)] = [:]
        var formCounts: [String: Int] = [:]
        for (i, u) in uses.enumerated() {
            if var entry = bookCounts[u.book] { entry.count += 1; bookCounts[u.book] = entry }
            else { bookCounts[u.book] = (1, i) }
            formCounts[u.grammar, default: 0] += 1
        }
        var result = Usage()
        result.byBook = bookCounts.sorted {
            if $0.value.count != $1.value.count { return $0.value.count > $1.value.count }
            return $0.value.first < $1.value.first
        }.map { .init(name: $0.key, count: $0.value.count) }
        result.forms = formCounts.sorted {
            if $0.value != $1.value { return $0.value > $1.value }
            return $0.key < $1.key
        }.map { .init(name: $0.key, count: $0.value) }
        return result
    }

    func usage(_ value: String) -> Usage {
        guard let words, let strong = Self.normalized(value) else { return Usage() }
        let (match, args) = Self.strongMatch(strong)
        var usage = Usage()
        words.query("SELECT book,COUNT(*) AS n FROM words WHERE \(match) GROUP BY book ORDER BY n DESC,MIN(rowid)", args) {
            usage.byBook.append(.init(name: $0.text(0), count: $0.int(1)))
        }
        words.query("SELECT grammar,COUNT(*) AS n FROM words WHERE \(match) GROUP BY grammar ORDER BY n DESC,grammar", args) {
            usage.forms.append(.init(name: $0.text(0), count: $0.int(1)))
        }
        return usage
    }

    /// The `words` rows of a Strong's number, as the index serves them (lane speed-audit, fix 10). A
    /// plain number (G0025) takes in its meanings (G0025, G0025A…), an extended one only itself.
    /// The old predicate alone (`strong=? OR strong GLOB ?||'[A-Z]'`) is an expression the index
    /// `words_strong` can't serve, so every word study's first open scanned all 440,000 rows. A
    /// range on the column, `strong >= 'G0025' AND strong < 'G0025~'` ('~' sorts after every
    /// letter and digit), is served by the index, and the old predicate stays behind it so the rows
    /// are exactly those it chose (a lowercase suffix the data has, G0025v, is still left out).
    static func strongMatch(_ strong: String) -> (sql: String, args: [Any?]) {
        let plain = !(strong.last?.isLetter ?? false)
        guard plain else { return ("strong=?", [strong]) }
        return ("(strong >= ? AND strong < ? AND (strong=? OR strong GLOB ? || '[A-Z]'))", [strong, strong + "~", strong, strong])
    }

    /// Every extended number under a bare one (H2617, H2617A, H2617B…), as `originalUses` and the
    /// renderings count them: the same range, with the old `substr` test behind it.
    static func bareMatch(_ bare: String) -> (sql: String, args: [Any?]) {
        ("(strong >= ? AND strong < ? AND substr(strong, 1, 5)=?)", [bare, bare + "~", bare])
    }

    static func normalized(_ value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespaces).uppercased()
        guard let match = text.wholeMatch(of: #/([HG])(\d{1,4})([A-Z]?)/#), let number = Int(match.2) else { return nil }
        return "\(match.1)\(String(format: "%04d", number))\(match.3)"
    }

    // MARK: People, places and events

    func inChapter(book: String, chapter: Int) -> Here {
        guard let people else { return Here() }
        var here = Here()
        for (kind, table, name) in [(Item.Kind.person, "people", "display"), (.place, "places", "display"), (.event, "events", "title")] {
            var found: [(Item, [Int])] = []
            people.query("""
                SELECT t.id,t.\(name),GROUP_CONCAT(m.verse) FROM mentions m JOIN \(table) t ON t.id=m.ident
                WHERE m.kind=? AND m.book=? AND m.chapter=? GROUP BY t.id ORDER BY COUNT(*) DESC, MIN(m.verse)
                """, [kind.rawValue, book, chapter]) { r in
                found.append((Item(kind: kind, id: r.text(0), name: r.text(1)), r.text(2).split(separator: ",").compactMap { Int($0) }))
            }
            switch kind {
            case .person: here.people = found
            case .place: here.places = found
            default: here.events = found
            }
        }
        return here
    }

    func detail(_ item: Item, order: [String: Int]) -> Detail? {
        guard let people, item.kind != .word else { return nil }
        let table = item.kind == .person ? "people" : item.kind == .place ? "places" : "events"
        var row: [String: String] = [:]
        people.query("SELECT * FROM \(table) WHERE id=?", [item.id]) { r in row = r.dictionary() }
        guard !row.isEmpty else { return nil }
        var detail = Detail(item: item)
        func named(_ table: String, _ ids: [String], _ kind: Item.Kind) -> [Item] {
            ids.compactMap { id in
                var item: Item?
                people.query("SELECT \(table == "events" ? "title" : "display") FROM \(table) WHERE id=?", [id]) { r in
                    item = Item(kind: kind, id: id, name: r.text(0))
                }
                return item
            }
        }
        func list(_ key: String) -> [String] {
            (try? JSONDecoder().decode([String].self, from: Data((row[key] ?? "[]").utf8))) ?? []
        }
        switch item.kind {
        case .person:
            let birth = Int(row["birth"] ?? ""), death = Int(row["death"] ?? "")
            let span = birth != nil && death != nil ? "\(Self.year(birth!)) – \(Self.year(death!))"
                : birth.map { "born \(Self.year($0))" } ?? death.map { "died \(Self.year($0))" } ?? ""
            detail.lines = [[row["gender"] ?? "", span].filter { !$0.isEmpty }.joined(separator: " · ")]
            if let also = row["also_called"], !also.isEmpty, also != row["name"] { detail.lines.append("also called \(also)") }
            let groups = list("groups")
            if !groups.isEmpty { detail.lines.append(groups.joined(separator: " · ")) }
            let family = (try? JSONDecoder().decode([String: [String]].self, from: Data((row["family"] ?? "{}").utf8))) ?? [:]
            for (key, label) in [("father", "Father"), ("mother", "Mother"), ("partners", "Married to"), ("siblings", "Brothers and sisters"),
                                 ("halfSiblingsSameFather", "Half-siblings (father’s side)"),
                                 ("halfSiblingsSameMother", "Half-siblings (mother’s side)"), ("children", "Children")] {
                let items = named("people", family[key] ?? [], .person)
                if !items.isEmpty { detail.groups.append((label, items)) }
            }
            let events = named("events", list("events"), .event)
            if !events.isEmpty { detail.groups.append(("Events", events)) }
        case .place:
            detail.lines = [[row["feature"] ?? "", row["subtype"] ?? "", (row["aliases"] ?? "").isEmpty ? "" : "also \(row["aliases"]!)"]
                .filter { !$0.isEmpty }.joined(separator: " · ")]
            detail.latitude = Double(row["lat"] ?? "")
            detail.longitude = Double(row["lon"] ?? "")
            let events = named("events", list("events"), .event)
            if !events.isEmpty { detail.groups.append(("Events", events)) }
        default:
            if let start = Int(row["start"] ?? "") { detail.lines = [(row["approximate"] == "1" ? "c. " : "") + Self.year(start, about: false)] }
            let who = named("people", list("participants"), .person), at = named("places", list("locations"), .place)
            if !who.isEmpty { detail.groups.append(("Who", who)) }
            if !at.isEmpty { detail.groups.append(("Where", at)) }
        }
        detail.description = row["description"] ?? ""
        people.query("SELECT book,chapter,verse FROM mentions WHERE kind=? AND ident=?", [item.kind.rawValue, item.id]) { r in
            detail.places.append(Place(book: r.text(0), chapter: r.int(1), verse: r.int(2)))
        }
        detail.places.sort { (order[$0.book] ?? 99, $0.chapter, $0.verse) < (order[$1.book] ?? 99, $1.chapter, $1.verse) }
        return detail
    }

    /// Astronomical years (0 = 1 BC) as "c. 1086 BC" / "c. AD 30".
    static func year(_ y: Int, about: Bool = true) -> String {
        (about ? "c. " : "") + (y <= 0 ? "\(1 - y) BC" : "AD \(y)")
    }
}

/// A read-only SQLite connection, opened only when the file exists (the web app's reference
/// databases, its Obsidian vault and meaning vectors).
///
/// It follows the file when a rebuild replaces it (`server.library` and the books builder write a
/// new file and rename it over the old one). Apple's SQLite invalidates the descriptor of a file
/// renamed over ("invalidated open fd"), so a connection kept from launch failed every read after a
/// rebuild with `SQLITE_IOERR_VNODE`, and every query gave no rows: on 2026-11-21 the Mac app, open
/// through a day of library rebuilds, showed Generous Justice as "This page isn't on this device"
/// with empty Contents while the file on disk had all ten chapters. So at most every `recheck`
/// seconds a query asks SQLite whether the file has moved (`SQLITE_FCNTL_HAS_MOVED`; a failed ask
/// counts as moved) and, if so, opens the file now at the path; and a query failing with an I/O
/// error before any row is asked again of the file at the path. A query still running on the old
/// connection on another thread keeps it (each query holds its connection), and it closes when the
/// last one lets go. Row ids may differ in a rebuilt file; pages are found by place (Reading.PageID).
final class SQLiteReader {
    /// One open connection, closed when nothing holds it any more. Keeps a small pool of prepared
    /// statements per SQL string so hot queries skip `sqlite3_prepare_v2` parsing.
    private final class Connection {
        let handle: OpaquePointer
        private let stmtLock = NSLock()
        private var pool: [String: [OpaquePointer]] = [:]
        private var pooledCount = 0
        private static let maxPerSQL = 4
        private static let maxTotal = 160
        /// Its place among the connections this process has opened (an address could be used again).
        let number: Int
        private static let opened = OSAllocatedUnfairLock(initialState: 0)

        init(_ handle: OpaquePointer) {
            self.handle = handle
            number = Self.opened.withLock { $0 += 1; return $0 }
        }

        func borrow(_ sql: String) -> (stmt: OpaquePointer?, code: Int32) {
            stmtLock.lock()
            if var list = pool[sql], let cached = list.popLast() {
                if list.isEmpty { pool.removeValue(forKey: sql) } else { pool[sql] = list }
                pooledCount -= 1
                stmtLock.unlock()
                return (cached, SQLITE_OK)
            }
            stmtLock.unlock()
            var statement: OpaquePointer?
            let code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
            return (code == SQLITE_OK ? statement : nil, code)
        }

        func giveBack(_ sql: String, _ statement: OpaquePointer, reusable: Bool) {
            guard reusable else { sqlite3_finalize(statement); return }
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            stmtLock.lock()
            let bucket = pool[sql]?.count ?? 0
            if bucket < Self.maxPerSQL && pooledCount < Self.maxTotal {
                pool[sql, default: []].append(statement)
                pooledCount += 1
                stmtLock.unlock()
            } else {
                stmtLock.unlock()
                sqlite3_finalize(statement)
            }
        }

        deinit {
            for list in pool.values {
                for stmt in list { sqlite3_finalize(stmt) }
            }
            pool.removeAll()
            sqlite3_close(handle)
        }
    }

    private let path: String
    private let lock = NSLock()
    private var connection: Connection?
    private var checkedAt: UInt64
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    /// How often, at most, a query checks whether the file was replaced (the tests set 0).
    nonisolated(unsafe) static var recheck: TimeInterval = 2
    #if DEBUG
    /// How many times a reader moved to a replaced file (the tests count).
    nonisolated(unsafe) private(set) static var reopens = 0
    #endif

    init?(_ url: URL) {
        // Lazy open on first query: WordsOfLifeApp.init creates 15+ readers, most unused by the first frame.
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        path = url.path
        connection = nil
        checkedAt = 0
    }

    private static func open(_ path: String) -> Connection? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            return nil
        }
        #if os(macOS)
        let mmapBytes = 67_108_864  // 64 MB read-only page mmap on Mac
        #else
        let mmapBytes = 16_777_216  // 16 MB read-only page mmap on iOS/iPadOS
        #endif
        sqlite3_exec(db, "PRAGMA query_only=ON; PRAGMA temp_store=MEMORY; PRAGMA mmap_size=\(mmapBytes);", nil, nil, nil)
        return Connection(db)
    }

    /// The connection for the next query: lazily opened on first use, or reopened if a rebuild replaced it.
    private func current() -> Connection? {
        lock.lock()
        defer { lock.unlock() }
        let now = DispatchTime.now().uptimeNanoseconds
        guard let existing = connection else {
            guard let fresh = Self.open(path) else { return nil }
            connection = fresh
            checkedAt = now
            return fresh
        }
        guard Double(now &- checkedAt) >= Self.recheck * 1_000_000_000 else { return existing }
        checkedAt = now
        var moved: Int32 = 0
        let checked = sqlite3_file_control(existing.handle, "main", SQLITE_FCNTL_HAS_MOVED, &moved)
        guard checked != SQLITE_OK || moved != 0 else { return existing }
        return reopenLocked() ?? existing
    }

    /// Opens the file at the path in place of `stale`, unless another query already has; nil when
    /// it can't be opened (the file removed, not yet replaced).
    private func reopened(after stale: Connection) -> Connection? {
        lock.lock()
        defer { lock.unlock() }
        guard connection === stale else { return connection }
        checkedAt = DispatchTime.now().uptimeNanoseconds
        return reopenLocked()
    }

    private func reopenLocked() -> Connection? {
        guard FileManager.default.fileExists(atPath: path), let fresh = Self.open(path) else { return nil }
        connection = fresh
        #if DEBUG
        Self.reopens += 1
        #endif
        return fresh
    }

    struct Row {
        let statement: OpaquePointer
        func text(_ i: Int32) -> String { sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" }
        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(statement, i)) }
        func optionalInt(_ i: Int32) -> Int? { sqlite3_column_type(statement, i) == SQLITE_NULL ? nil : int(i) }
        func double(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
        func blob(_ i: Int32) -> Data {
            guard let bytes = sqlite3_column_blob(statement, i) else { return Data() }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, i)))
        }
        func dictionary() -> [String: String] {
            var found: [String: String] = [:]
            for i in 0..<sqlite3_column_count(statement) {
                found[String(cString: sqlite3_column_name(statement, i))] = sqlite3_column_type(statement, i) == SQLITE_NULL ? nil : text(i)
            }
            return found
        }
    }

    /// Which file the next query reads, and how often something else has written to it: what a kept answer is kept
    /// under. Asked before the query, so an answer is never kept under a version newer than itself. The file's date
    /// won't do: for up to `recheck` seconds after a rebuild replaces the file, a query may still be answered from the
    /// old one, and that answer would be kept as the new file's. Nil when the file can't be read (nothing is kept then).
    func version() -> String? {
        guard let now = current() else { return nil }
        var written = 0
        guard run(now, "PRAGMA data_version", [], row: { written = $0.int(0) }) == SQLITE_OK else { return nil }
        return "\(now.number)|\(written)"
    }

    /// Runs a query; a failure (an older or damaged file) just returns no rows.
    /// A file replaced between two checks fails its next read with an I/O error: the query is
    /// asked again of the file at the path, once, when it had given no rows yet.
    func query(_ sql: String, _ args: [Any?] = [], row: (Row) -> Void) {
        guard let first = current() else { return }
        var delivered = false
        let result = run(first, sql, args) { delivered = true; row($0) }
        guard result & 0xFF == SQLITE_IOERR, !delivered, let fresh = reopened(after: first), fresh !== first else { return }
        _ = run(fresh, sql, args, row: row)
    }

    /// Runs a query on one connection, held to the end so a reader moving to a rebuilt file
    /// meanwhile doesn't close it under the query. Returns the first code that wasn't a row.
    private func run(_ connection: Connection, _ sql: String, _ args: [Any?], row: (Row) -> Void) -> Int32 {
        withExtendedLifetime(connection) {
            let (maybeStmt, prepared) = connection.borrow(sql)
            guard prepared == SQLITE_OK, let statement = maybeStmt else { return sqlite3_extended_errcode(connection.handle) }
            var reusable = true
            defer { connection.giveBack(sql, statement, reusable: reusable) }
            for (i, arg) in args.enumerated() {
                let index = Int32(i + 1)
                switch arg {
                case let v as Int: sqlite3_bind_int64(statement, index, Int64(v))
                case let v as Double: sqlite3_bind_double(statement, index, v)
                case let v as String: sqlite3_bind_text(statement, index, v, -1, Self.transient)
                default: sqlite3_bind_null(statement, index)
                }
            }
            var step = sqlite3_step(statement)
            while step == SQLITE_ROW {
                row(Row(statement: statement))
                step = sqlite3_step(statement)
            }
            if step != SQLITE_DONE {
                reusable = false
                return sqlite3_extended_errcode(connection.handle)
            }
            return SQLITE_OK
        }
    }
}

// MARK: Every use of a word, with its form (the word study's concordance, WordConcordance.swift)

extension ReferenceData {
    /// One time a word is used: its verse, its place there, and its form and grammar.
    struct Use: Hashable {
        var book: String, chapter: Int, verse: Int, position: Int, original: String, grammar: String
    }

    /// Every time a Strong's number is used, in the order the data holds them, with its form
    /// there. A plain number (G25) takes in its meanings, as `wordStudy` does.
    func uses(_ value: String) -> [Use] {
        guard let words, let strong = Self.normalized(value) else { return [] }
        let (match, args) = Self.strongMatch(strong)
        var found: [Use] = []
        words.query("SELECT book,chapter,verse,position,original,grammar FROM words WHERE \(match) ORDER BY rowid", args) { r in
            found.append(Use(book: r.text(0), chapter: r.int(1), verse: r.int(2), position: r.int(3), original: r.text(4), grammar: r.text(5)))
        }
        return found
    }
}
