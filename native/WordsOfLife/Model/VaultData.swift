import Accelerate
import Foundation

/// Your Obsidian vault's sermons, study notes and books, as the web app reads them in:
/// server/vault.py writes `vault.sqlite3` (documents, the Scripture each cites, passages) and
/// server/meaning.py the passages' meaning vectors in `meaning.sqlite3`. Read only, from the same
/// folder as ReferenceData (on the Mac the web app's data folder, on iPhone and iPad
/// Documents/Reference); the vault itself stays in Obsidian and is never touched. Search by
/// meaning embeds the query with the web app's model: Ollama on the Mac, the model in the app
/// elsewhere (EmbeddingModel); without either, words only.
final class VaultData {
    struct Card: Hashable, Identifiable {
        var id: Int
        var path: String
        var kind: String
        var group: String
        var collection: String
        var title: String
        var author: String?
        var date: String?
        var url: String?
        var label: String?
        var at: Int?
        /// The paragraph a sermon search opens it at (SermonSearch.swift).
        var block: Int? = nil
        var excerpt = ""
        var score: Double?

        /// The recording from the moment the passage comes up: YouTube's t=, or #t= for audio.
        var watch: URL? {
            guard let url, !url.isEmpty else { return nil }
            guard let at else { return URL(string: url) }
            if url.contains("youtube.com") || url.contains("youtu.be") {
                return URL(string: url + (url.contains("?") ? "&" : "?") + "t=\(at)")
            }
            return URL(string: (url.split(separator: "#").first.map(String.init) ?? url) + "#t=\(at)")
        }

        var kindName: String { VaultData.kindNames[kind] ?? kind }

        /// "Desiring God · 2017-03-20" or "Research".
        var described: String {
            let what = kind == "sermon" || kind == "book" ? collection : kindName
            var parts = [what]
            if kind == "notebook", collection != what { parts.append(collection) }
            if let date, !date.isEmpty { parts.append(date) }
            return parts.joined(separator: " · ")
        }
    }

    struct Group: Identifiable {
        var id: String
        var name: String
        var total: Int
        var items: [Card]
    }

    /// A passage a document cites (positions as the web app keeps them: Romans 8:28 is 8028).
    struct Ref: Hashable, Identifiable {
        var book: String
        var start: Int
        var finish: Int
        var label: String
        var at: Int?
        var id: String { "\(book) \(start)-\(finish)" }
        var passage: PassageRef {
            let chapter = start / 1000, verse = max(1, start % 1000), last = finish % 1000
            let sameChapter = finish / 1000 == chapter
            return PassageRef(book: book, chapter: chapter, verse: verse,
                              endVerse: sameChapter && last < 999 && last != verse ? last : nil)
        }
    }

    struct Document {
        var card: Card
        var body: String
        var topics: [String]
        var refs: [Ref]
        var tagged: [Card]
        /// How a transcript was made, from the note's `captions` field: auto, manual, whisper or cleaned.
        var captions: String? = nil

        /// What a sermon's page says about its transcript, by how it was made; nothing when the note doesn't
        /// say (or the database is older than the field), rather than a guess.
        var transcriptNote: String? {
            guard card.kind == "sermon" else { return nil }
            switch captions {
            case "auto": return "The transcript is YouTube’s automatic captions."
            case "manual": return "The transcript is the channel’s own subtitles."
            case "whisper": return "The transcript is a machine transcription (whisper) of the recording."
            case "cleaned": return "The transcript is cleaned up from the recording’s captions; the note at its top says how."
            default: return nil
            }
        }

        /// The line under a document: where it's from, and for a sermon how its transcript was made.
        var sourceLine: String { "From your Obsidian vault (read only; edit it in Obsidian)." + (transcriptNote.map { " " + $0 } ?? "") }
    }

    /// A document to read, and where in it (a sermon opens at the moment).
    struct Opening: Identifiable, Hashable {
        var id: Int
        var at: Int?
        var clippingBlock: Int? = nil
    }

    struct Status {
        var documents = 0
        var references = 0
        var builtAt = ""
        var vault = ""
        var counts: [String: Int] = [:]
        var passages = 0
        var indexed = 0
    }

    enum MeaningError: LocalizedError {
        case unavailable(String)
        var errorDescription: String? {
            switch self { case .unavailable(let why): why }
        }
    }

    static let kindNames = ["research": "Research", "lesson": "Lesson", "notebook": "Notebook", "note": "Verse note",
                            "topic": "Topic hub", "reference": "Reference", "sermon": "Sermon", "book": "Book"]
    static let groups = [("mine", "Mine"), ("sermon", "Sermons"), ("book", "Books")]
    /// As server/meaning.py: the instruction the model expects before a search, the leading
    /// dimensions kept, and the closeness below which a passage only shares the Bible with it.
    static let instruction = "Instruct: Given a question or theme, find Bible study notes and Bible verses about it\nQuery: "
    static let dimensions = 256
    static let close: Float = 0.4
    static let ollama = URL(string: ProcessInfo.processInfo.environment["WOL_OLLAMA"] ?? "http://127.0.0.1:11434")!
    static let model = ProcessInfo.processInfo.environment["WOL_EMBED_MODEL"] ?? "qwen3-embedding:0.6b"

    private let db: SQLiteReader?
    private let vaultFile: URL
    private let meaningFile: URL
    /// A database built before 2026-10-06 (FORMAT 4) has no `captions` column, until the web app rebuilds it.
    private let hasCaptions: Bool
    private let cacheLock = NSLock()
    private var cache: (stamp: String, hashes: [String], dims: Int, flat: ContiguousArray<Float>)?
    private var dailyCache: (stamp: String, entries: [String: [DailyEntry]])?
    private var collectionsCache: (version: String, found: [Collection])?
    var isAvailable: Bool { db != nil }

    init(folder: URL = ReferenceData.folder) {
        vaultFile = folder.appending(path: "vault.sqlite3")
        db = SQLiteReader(vaultFile)
        meaningFile = folder.appending(path: "meaning.sqlite3")
        var found = false
        db?.query("SELECT 1 FROM pragma_table_info('documents') WHERE name='captions'") { _ in found = true }
        hasCaptions = found
    }

    func clearCache() {
        cacheLock.withLock {
            cache = nil
            dailyCache = nil
            collectionsCache = nil
        }
    }

    /// A book or a sermon collection in the vault, counted.
    struct Collection {
        let name: String, author: String, kind: String
        let documents: Int, words: Int
    }
    #if DEBUG
    /// How many times the documents were counted, not found counted (the tests count them).
    private(set) var collectionCounts = 0
    #endif

    /// Your books, then the sermon collections (Example Chapel, Desiring God, Gospel in Life). Counting them reads every
    /// document's row (about 45 ms on the Mac), and the sidebar asks several times a redraw, so the count is kept
    /// until the vault's file is replaced or written to.
    func collections() -> [Collection] {
        guard let db else { return [] }
        let version = db.version()
        if let version, let hit = cacheLock.withLock({ collectionsCache?.version == version ? collectionsCache?.found : nil }) { return hit }
        var found: [Collection] = []
        db.query("""
            SELECT collection, COUNT(*), SUM(words), MAX(COALESCE(author,'')), MIN(kind) FROM documents WHERE kind IN ('book','sermon')
            GROUP BY collection ORDER BY MIN(kind), collection
            """) { r in
            found.append(Collection(name: r.text(0), author: r.text(3), kind: r.text(4), documents: r.int(1), words: r.int(2)))
        }
        cacheLock.withLock {
            #if DEBUG
            collectionCounts += 1
            #endif
            // Nothing found may be a query that failed (a file mid-swap): asked again, never kept.
            collectionsCache = found.isEmpty ? nil : version.map { ($0, found) }
        }
        return found
    }

    /// A document's id from its path in the vault (a topic study keeps documents by path).
    func documentID(path: String) -> Int? {
        var found: Int?
        db?.query("SELECT id FROM documents WHERE path=?", [path]) { found = $0.int(0) }
        return found
    }

    /// A query on vault.sqlite3, for readers kept in their own files (VaultImport.swift).
    func query(_ sql: String, _ args: [Any?] = [], row: (SQLiteReader.Row) -> Void) { db?.query(sql, args, row: row) }

    // MARK: What's there

    func status() -> Status {
        guard let db else { return Status() }
        var s = Status()
        db.query("SELECT key, value FROM meta") { r in
            switch r.text(0) {
            case "built_at": s.builtAt = r.text(1)
            case "refs": s.references = Int(r.text(1)) ?? 0
            case "vault": s.vault = r.text(1)
            case "counts":
                s.counts = (try? JSONSerialization.jsonObject(with: Data(r.text(1).utf8)) as? [String: Int]) ?? [:]
            default: break
            }
        }
        s.documents = s.counts.values.reduce(0, +)
        db.query("SELECT COUNT(DISTINCT hash) FROM chunks") { s.passages = $0.int(0) }
        if let meaning = KeptReaders.reader(for: meaningFile) {
            meaning.query("SELECT COUNT(*) FROM vectors WHERE kind='vault'") { s.indexed = min($0.int(0), s.passages) }
        }
        return s
    }

    private var vaultFolderLoaded = false
    private var vaultFolderCached: URL?

    /// The vault folder, for a notebook's canvas (on the Mac, where the vault is).
    /// Reads only `meta.vault` (cached) instead of `status()`, which runs full-table `COUNT(DISTINCT hash)` queries.
    var vaultFolder: URL? {
        cacheLock.withLock {
            if vaultFolderLoaded { return vaultFolderCached }
            var path = ""
            db?.query("SELECT value FROM meta WHERE key='vault' LIMIT 1") { path = $0.text(0) }
            let url = (!path.isEmpty && FileManager.default.fileExists(atPath: path))
                ? URL(fileURLWithPath: path, isDirectory: true) : nil
            vaultFolderCached = url
            vaultFolderLoaded = true
            return url
        }
    }

    private static let cardColumns = "d.id,d.path,d.kind,d.grp,d.collection,d.title,d.author,d.date,d.url"

    private func card(_ r: SQLiteReader.Row, from i: Int32 = 0) -> Card {
        Card(id: r.int(i), path: r.text(i + 1), kind: r.text(i + 2), group: r.text(i + 3), collection: r.text(i + 4),
             title: r.text(i + 5), author: r.optionalText(i + 6), date: r.optionalText(i + 7), url: r.optionalText(i + 8))
    }

    struct RecordingSuggestion: Identifiable, Equatable {
        var id: String { choice.vaultDocument }
        var title: String
        var choice: SermonRecordings.Choice
    }

    /// Same-day addresses from the indexed vault only; neither this nor confirmation writes the vault.
    func recordingSuggestions(on day: String?, passages: [PassageRef]) -> [RecordingSuggestion] {
        guard let day, SermonRecord.day(day) != nil else { return [] }
        var cards: [Card] = []
        db?.query("SELECT \(Self.cardColumns) FROM documents d WHERE d.date=? ORDER BY d.path", [day]) { cards.append(card($0)) }
        return cards.compactMap { c in
            guard let link = c.url, let url = URL(string: link) else { return nil }
            let isYouTube = SermonRecordings.youtube(url)
            let homeChurch = c.collection == "Example Bible Chapel" || c.path.hasPrefix("06 Media/Example Bible Chapel/")
            // The church's audio plays in the audio bar; a sermon it posted only on Vimeo can't.
            let playable = ["mp3", "m4a"].contains(url.pathExtension.lowercased())
            guard isYouTube || (homeChurch && playable) else { return nil }
            var moments: [Int] = []
            db?.query("SELECT book,start,finish,at FROM refs WHERE doc=? AND at IS NOT NULL ORDER BY at,rowid", [c.id]) { r in
                if passages.contains(where: { p in
                    p.book == r.text(0) && p.chapter * 1000 + (p.verse ?? 1) <= r.int(2)
                    && (p.endChapter ?? p.chapter) * 1000 + (p.endVerse ?? p.verse ?? 999) >= r.int(1)
                }), r.int(3) >= 0 { moments.append(r.int(3)) }
            }
            let choice = SermonRecordings.Choice(kind: isYouTube ? "youtube" : "vault", link: link,
                                                vaultDocument: c.path, startsAt: Double(moments.first ?? 0))
            guard (try? SermonRecordings.checked(choice)) != nil else { return nil }
            return RecordingSuggestion(title: c.title, choice: choice)
        }
    }

    // MARK: Citing a passage

    func count(book: String, chapter: Int, start: Int, end: Int) -> Int {
        guard let db, start >= 1, end >= start else { return 0 }
        var n = 0
        db.query("SELECT COUNT(DISTINCT doc) FROM refs WHERE book=? AND start<=? AND finish>=?",
                 [book, chapter * 1000 + end, chapter * 1000 + start]) { n = $0.int(0) }
        return n
    }

    /// What cites the chosen verses: your notes, then sermons (newest first), then books; in each,
    /// those on the verses themselves before those on the whole chapter. Once per document, at its
    /// most specific reference.
    /// Every place a vault document cites somewhere in a chapter (or a whole Bible book), work by
    /// collection: the Everything group's Chapter and Book scopes (CitationSpread).
    func citing(book: String, chapter: Int?) -> [CitingRow] {
        guard let db else { return [] }
        // Every reference overlapping the chapter (Isaiah 7:1–9:21 is on Isaiah 8 too).
        let low = chapter.map { OpenLibrary.position($0, 0) } ?? 0, high = chapter.map { OpenLibrary.position($0, 999) } ?? 999_999
        var out: [CitingRow] = []
        db.query("""
            SELECT r.start,r.finish,d.id,MIN(r.at),d.collection,d.title FROM refs r JOIN documents d ON d.id=r.doc
            WHERE r.book=? AND r.start<=? AND r.finish>=? GROUP BY d.id,r.start,r.finish
            """, [book, high, low]) { r in
            out.append(CitingRow(start: r.int(0), finish: r.int(1), item: "vault-\(r.int(2))", work: "vault:\(r.text(4))",
                                 name: r.text(4), byline: "Your vault", title: r.text(5),
                                 open: .vault(Opening(id: r.int(2), at: r.optionalInt(3)))))
        }
        return out
    }

    /// The sermons among these documents, by id: each one's page in its collection (lane sermon-items:
    /// a passage's sermons, each its own item in the Library).
    func sermonPages(ids: [Int]) -> [Int: Reading.PageID] {
        guard let db, !ids.isEmpty else { return [:] }
        var out: [Int: Reading.PageID] = [:]
        let list = Set(ids).map(String.init).joined(separator: ",")
        db.query("SELECT id, collection, path FROM documents WHERE kind='sermon' AND id IN (\(list))") { r in
            out[r.int(0)] = Reading.PageID(book: Reading.BookID(kind: .vault, id: r.text(1)), key: r.text(2), number: 1)
        }
        return out
    }

    func forPassage(book: String, chapter: Int, start: Int, end: Int, most: Int = 40) -> [Group] {
        guard let db, start >= 1, end >= start else { return [] }
        var seen = Set<Int>(), byGroup: [String: [(card: Card, whole: Bool)]] = [:]
        db.query("""
            SELECT \(Self.cardColumns), r.label, r.at, r.excerpt, r.finish-r.start FROM refs r JOIN documents d ON d.id=r.doc
            WHERE r.book=? AND r.start<=? AND r.finish>=? ORDER BY (r.finish-r.start), d.ord
            """, [book, chapter * 1000 + end, chapter * 1000 + start]) { r in
            var c = card(r)
            guard seen.insert(c.id).inserted else { return }
            c.label = r.text(9)
            c.at = r.optionalInt(10)
            c.excerpt = r.text(11)
            byGroup[c.group, default: []].append((c, r.int(12) >= 998))
        }
        return Self.groups.compactMap { id, name in
            var items = byGroup[id] ?? []
            if id == "sermon" { items.sort { ($0.card.date ?? "") > ($1.card.date ?? "") } }
            // Verses before whole chapters, keeping the order within each.
            items = items.filter { !$0.whole } + items.filter { $0.whole }
            return items.isEmpty ? nil : Group(id: id, name: name, total: items.count, items: Array(items.prefix(most).map(\.card)))
        }
    }

    // MARK: In the commentary column

    /// The vault's groups as more sources for the column beside the text (server/vault.py `COLUMN`).
    static let column = [(id: "vault-mine", group: "mine", name: "Mine (Obsidian)", short: "Mine"),
                         (id: "vault-sermon", group: "sermon", name: "Sermons (Obsidian)", short: "Sermons"),
                         (id: "vault-book", group: "book", name: "Books (Obsidian)", short: "Books")]
    static let columnLicence = "From your Obsidian vault (read-only)"

    private static func columnSource(_ c: (id: String, group: String, name: String, short: String)) -> OpenLibrary.Source {
        OpenLibrary.Source(id: c.id, kind: "vault", name: c.name, short: c.short, licence: columnLicence)
    }

    /// Each group with how many of its references fall in the chapter.
    func columnSources(book: String, chapter: Int) -> [OpenLibrary.ColumnSource] {
        guard let db else { return [] }
        var counts: [String: Int] = [:]
        db.query("SELECT d.grp, COUNT(*) FROM refs r JOIN documents d ON d.id=r.doc WHERE r.book=? AND r.start<=? AND r.finish>=? GROUP BY d.grp",
                 [book, chapter * 1000 + 999, chapter * 1000]) { counts[$0.text(0)] = $0.int(1) }
        return Self.column.map { OpenLibrary.ColumnSource(source: Self.columnSource($0), count: counts[$0.group] ?? 0, overview: false) }
    }

    /// One group's references in the chapter, in verse order, each with the words around it (server/vault.py
    /// `chapter_column`); those on the chapter as a whole come last.
    func chapterColumn(book: String, chapter: Int, source: String) -> OpenLibrary.ChapterCommentary? {
        guard let db, let c = Self.column.first(where: { $0.id == source }) else { return nil }
        var entries: [OpenLibrary.ColumnEntry] = []
        db.query("""
            SELECT \(Self.cardColumns), r.label, r.at, r.excerpt, r.start, r.finish FROM refs r JOIN documents d ON d.id=r.doc
            WHERE d.grp=? AND r.book=? AND r.start<=? AND r.finish>=? ORDER BY r.start, r.finish, d.ord
            """, [c.group, book, chapter * 1000 + 999, chapter * 1000]) { r in
            var doc = card(r)
            doc.label = r.text(9)
            doc.at = r.optionalInt(10)
            doc.excerpt = r.text(11)
            let start = r.int(12), finish = r.int(13)
            let verse = max(1, start / 1000 == chapter ? start % 1000 : 1)
            let last = max(verse, finish / 1000 == chapter ? finish % 1000 : 999)
            entries.append(.init(verse: verse, last: last, text: doc.excerpt, doc: doc, whole: verse <= 1 && last >= 999))
        }
        entries = OpenLibrary.stable(entries) { ($0.whole ? 1 : 0, $0.verse, $0.last) }
        return OpenLibrary.ChapterCommentary(source: Self.columnSource(c), entries: entries, overview: nil, introduction: false, articles: [])
    }

    // MARK: Today's readings

    /// A dated entry of a daily devotional in the vault (Keller's The Songs of Jesus and God's
    /// Wisdom for Navigating Life), as server/vault.py's build parses it into the `daily` table:
    /// the book's heading and reflection without its own translation of the passage, and the
    /// verses it is on.
    struct DailyEntry: Identifiable {
        var id: Int
        var collection: String
        var title: String
        var series: String?
        var heading: String?
        var reflection: String
        var refs: [OpenLibrary.Ref]

        /// "The Songs of Jesus" and "Keller", from "The Songs of Jesus (Keller)".
        var bookName: String { collection.replacingOccurrences(of: #" \([^)]*\)$"#, with: "", options: .regularExpression) }
        var author: String? {
            guard let open = collection.lastIndex(of: "("), collection.hasSuffix(")") else { return nil }
            return String(collection[collection.index(after: open)..<collection.index(before: collection.endIndex)])
        }
        /// The chapters it is on, in order, each once.
        var chapters: [(book: String, chapter: Int)] {
            var seen = Set<String>()
            return refs.compactMap { seen.insert("\($0.book)|\($0.chapter)").inserted ? ($0.book, $0.chapter) : nil }
        }
    }

    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
                         "November", "December"]

    /// Each daily devotional's entry for a day ("2026-10-05"). February 29 falls back to the 28th
    /// where a book has none. Empty for a database built before the `daily` table (the web app
    /// rebuilds it when it next starts).
    private func vaultFileStamp() -> String {
        let vals = try? vaultFile.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let mtime = vals?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let size = vals?.fileSize ?? 0
        return "\(mtime)|\(size)"
    }

    func daily(on day: String) -> [DailyEntry] {
        guard let db else { return [] }
        let stamp = vaultFileStamp()
        if let hit = cacheLock.withLock({ dailyCache?.stamp == stamp ? dailyCache?.entries[day] : nil }) { return hit }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]) else { return [] }
        let title = "\(Self.months[parts[1] - 1]) \(parts[2])"
        let titles = [title] + (parts[1] == 2 && parts[2] == 29 ? ["February 28"] : [])
        var exists = false
        db.query("SELECT 1 FROM sqlite_master WHERE name='daily'") { _ in exists = true }
        guard exists else { return [] }
        var found: [DailyEntry] = []
        db.query("""
            SELECT d.doc, d.collection, d.day, d.series, d.heading, d.reflection, d.book, d.passages
            FROM daily d JOIN documents o ON o.id=d.doc WHERE d.day IN (\(titles.map { _ in "?" }.joined(separator: ","))) ORDER BY o.ord
            """, titles.map { $0 as Any? }) { r in
            let pieces = (try? JSONSerialization.jsonObject(with: Data(r.text(7).utf8)) as? [[Int]]) ?? []
            let book = r.optionalText(6)
            let refs = book.map { b in pieces.filter { $0.count == 3 }.map { OpenLibrary.Ref(book: b, start: $0[0] * 1000 + $0[1], finish: $0[0] * 1000 + $0[2]) } } ?? []
            found.append(DailyEntry(id: r.int(0), collection: r.text(1), title: r.text(2), series: r.optionalText(3),
                                    heading: r.optionalText(4), reflection: r.text(5), refs: refs))
        }
        // One per book, the day itself before the 28th.
        let result = found.filter { entry in entry.title == title || !found.contains { $0.collection == entry.collection && $0.title == title } }
        cacheLock.withLock {
            var entries = dailyCache?.stamp == stamp ? (dailyCache?.entries ?? [:]) : [:]
            if entries.count > 16 { entries.removeAll(keepingCapacity: true) }
            entries[day] = result
            dailyCache = (stamp, entries)
        }
        return result
    }

    // MARK: Reading one

    /// A picture a document embeds, by its path in the vault, as server/vault.py copied it in
    /// (format 5, 2026-10-06); nil when it isn't there, as in a file built before.
    func image(_ path: String) -> Data? {
        var found: Data?
        db?.query("SELECT data FROM images WHERE path = ?", [path]) { found = $0.blob(0) }
        return found.flatMap { $0.isEmpty ? nil : $0 }
    }

    func document(_ id: Int) -> Document? {
        guard let db else { return nil }
        var found: Document?
        db.query("SELECT \(Self.cardColumns), d.body, d.topics FROM documents d WHERE d.id=?", [id]) { r in
            let topics = (try? JSONSerialization.jsonObject(with: Data(r.text(10).utf8)) as? [String]) ?? []
            found = Document(card: card(r), body: r.text(9), topics: topics, refs: [], tagged: [])
        }
        guard var doc = found else { return nil }
        if hasCaptions {
            db.query("SELECT captions FROM documents WHERE id=?", [id]) { doc.captions = $0.optionalText(0) }
        }
        db.query("SELECT book,start,finish,label,at FROM refs WHERE doc=? ORDER BY rowid", [id]) { r in
            doc.refs.append(Ref(book: r.text(0), start: r.int(1), finish: r.int(2), label: r.text(3), at: r.optionalInt(4)))
        }
        if doc.card.kind == "topic" {
            db.query("""
                SELECT \(Self.cardColumns) FROM documents d, json_each(d.topics) t WHERE t.value=? COLLATE NOCASE AND d.id<>?
                ORDER BY d.grp<>'mine', d.date DESC LIMIT 200
                """, [doc.card.title, id]) { doc.tagged.append(card($0)) }
        }
        return doc
    }

    /// The document a wikilink names: by its path in the vault, or its title.
    func documentID(linking target: String) -> Int? {
        guard let db else { return nil }
        let name = target.split(separator: "/").last.map(String.init) ?? target
        var found: Int?
        // An exact path first, then a title, then a file of that name anywhere.
        db.query("SELECT id FROM documents WHERE path=? OR path=? OR title=? COLLATE NOCASE OR path LIKE ? "
                 + "ORDER BY (path=? OR path=?) DESC, (title=? COLLATE NOCASE) DESC, ord LIMIT 1",
                 [target, target + ".md", name, "%/" + name + ".md", target, target + ".md", name]) { found = $0.int(0) }
        return found
    }

    // MARK: Search

    /// Documents by their words (titles first), or the newest sermons and your notes with no words.
    func search(_ words: String, group: String? = nil, most: Int = 50) -> [Card] {
        guard let db else { return [] }
        let terms = Self.terms(words)
        var found: [Card] = []
        let filter = group.map { _ in " AND d.grp=?" } ?? ""
        if terms.isEmpty {
            db.query("""
                SELECT \(Self.cardColumns), substr(d.plain,1,220) FROM documents d WHERE 1\(filter)
                ORDER BY d.grp<>'mine', CASE WHEN d.kind='sermon' THEN d.date END DESC, d.ord LIMIT ?
                """, (group.map { [$0] } ?? []) + [most]) { r in
                var c = card(r)
                c.excerpt = r.text(9)
                found.append(c)
            }
        } else {
            db.query("""
                SELECT \(Self.cardColumns), snippet(documents_fts, 1, '', '', '…', 24) FROM documents_fts f JOIN documents d ON d.id=f.rowid
                WHERE documents_fts MATCH ?\(filter) ORDER BY bm25(documents_fts, 8.0, 1.0) LIMIT ?
                """, [terms] + (group.map { [$0] } ?? []) + [most]) { r in
                var c = card(r)
                c.excerpt = r.text(9)
                found.append(c)
            }
        }
        return found
    }

    static let stop: Set<String> = ["a", "an", "and", "or", "the", "of", "to", "in", "on", "for", "with", "is", "are", "be",
                                            "as", "at", "by", "it", "my", "our", "his", "her", "their", "your", "from", "that",
                                            "this", "what", "how", "when", "about", "into"]

    /// Every word of a search (less the small ones), quoted for FTS5, as server/vault.py does.
    static func terms(_ text: String) -> String {
        let words = text.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }.map(String.init)
        let kept = words.filter { !stop.contains($0) }
        return (kept.isEmpty ? words : kept).prefix(12).map { "\"\($0)\"" }.joined(separator: " ")
    }

    /// Sermons for a rung of the sermon search: each one's card and body (SermonSearch.swift).
    func sermonRows(match: String, filter: String, also: [Any?], limit: Int, row: (Card, String) -> Void) {
        db?.query("""
            SELECT \(Self.cardColumns), d.body FROM documents_fts f JOIN documents d ON d.id=f.rowid
            WHERE documents_fts MATCH ? AND d.grp='sermon'\(filter) ORDER BY bm25(documents_fts, 8.0, 1.0) LIMIT ?
            """, [match] + also + [limit]) { r in row(card(r), r.text(9)) }
    }

    // MARK: Search by meaning

    /// Documents whose passages are closest in meaning to the query, each with its closest passage
    /// (a sermon's with the moment it's spoken). `embed` gives the query's vector (Ollama on the Mac).
    func meaningSearch(_ query: String, group: String? = nil, most: Int = 25,
                       embed: (String) async throws -> [Float] = VaultData.embed) async throws -> [Card] {
        guard let db else { return [] }
        let (hashes, dims, flat) = vaultVectors()
        guard !hashes.isEmpty, dims > 0 else { return [] }
        // The query keeps as many leading numbers as the passages' vectors have (256 from the app).
        let q = Self.unit(try await embed(Self.instruction + query), dimensions: dims)
        let dots = Meaning.scores(matrix: flat, rows: hashes.count, dims: dims, query: q)
        var scored: [(Float, Int)] = []
        for i in 0..<dots.count where dots[i] >= Self.close {
            scored.append((dots[i], i))
        }
        scored.sort { $0.0 > $1.0 }
        var score: [String: Float] = [:]
        for (s, i) in scored.prefix(group == nil ? 800 : 4000) where score[hashes[i]] == nil { score[hashes[i]] = s }
        guard !score.isEmpty else { return [] }
        var best: [Int: (Float, Card)] = [:]
        let keys = Array(score.keys)
        for start in stride(from: 0, to: keys.count, by: 900) {
            let part = Array(keys[start..<min(keys.count, start + 900)])
            db.query("""
                SELECT \(Self.cardColumns), c.hash, c.at, c.text FROM chunks c JOIN documents d ON d.id=c.doc
                WHERE c.hash IN (\(Array(repeating: "?", count: part.count).joined(separator: ",")))
                """, part) { r in
                var c = card(r)
                if let group, c.group != group { return }
                let s = score[r.text(9)] ?? 0
                if let had = best[c.id], had.0 >= s { return }
                c.at = r.optionalInt(10)
                c.excerpt = r.text(11)
                c.score = Double(s)
                best[c.id] = (s, c)
            }
        }
        return best.values.sorted { $0.0 > $1.0 }.prefix(most).map(\.1)
    }

    /// The vault passages' vectors from meaning.sqlite3, kept while the file doesn't change.
    private func vaultVectors() -> (hashes: [String], dims: Int, flat: ContiguousArray<Float>) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let meaning = KeptReaders.reader(for: meaningFile) else { return ([], 0, []) }
        var count = 0
        meaning.query("SELECT COUNT(*) FROM vectors WHERE kind='vault'") { count = $0.int(0) }
        let modified = (try? meaningFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let stamp = "\(count)|\(modified.timeIntervalSince1970)"
        if let cache, cache.stamp == stamp { return (cache.hashes, cache.dims, cache.flat) }
        var hashes: [String] = []
        hashes.reserveCapacity(count)
        var dims = 0
        var flat = ContiguousArray<Float>()
        meaning.query("SELECT ident, vec FROM vectors WHERE kind='vault'") { r in
            let data = r.blob(1)
            let floatsCount = data.count / MemoryLayout<Float>.stride
            if dims == 0, floatsCount > 0 {
                dims = floatsCount
                flat.reserveCapacity(count * dims)
            }
            guard dims > 0 else { return }
            hashes.append(r.text(0))
            if floatsCount == dims {
                data.withUnsafeBytes { raw in flat.append(contentsOf: raw.bindMemory(to: Float.self)) }
            } else {
                flat.append(contentsOf: repeatElement(0, count: dims))
            }
        }
        cache = (stamp, hashes, dims, flat)
        return (hashes, dims, flat)
    }

    static func unit(_ values: [Float], dimensions: Int = VaultData.dimensions) -> [Float] {
        let v = Array(values.prefix(dimensions))
        var norm: Float = 0
        vDSP_svesq(v, 1, &norm, vDSP_Length(v.count))
        norm = norm.squareRoot()
        return norm > 0 ? v.map { $0 / norm } : v
    }

    /// The query's vector: Ollama on the Mac (the model in the app when Ollama isn't running), the
    /// model in the app on iPhone and iPad (EmbeddingModel).
    static func embed(_ text: String) async throws -> [Float] {
        #if os(macOS) && !PUBLIC_EDITION
        do {
            return try await ollamaEmbed(text)
        } catch let error as MeaningError {
            guard EmbeddingModel.isAvailable else { throw error }
            return try await EmbeddingModel.embed([text])[0]
        }
        #else
        return try await EmbeddingModel.embed([text])[0]
        #endif
    }

    /// The query's vector from Ollama on this Mac (as server/meaning.py asks for it).
    static func ollamaEmbed(_ text: String) async throws -> [Float] {
        var request = URLRequest(url: ollama.appending(path: "api/embed"), timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "input": [text], "truncate": true, "keep_alive": "60s"])
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw MeaningError.unavailable("Ollama isn’t running on this Mac (open the Ollama app), so this is by words")
        }
        if (response as? HTTPURLResponse)?.statusCode == 404 {
            throw MeaningError.unavailable("The \(model) model isn’t installed in Ollama (ollama pull \(model))")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (object["embeddings"] as? [[Double]])?.first else {
            throw MeaningError.unavailable("Ollama didn’t answer with a vector")
        }
        return first.map(Float.init)
    }
}

extension SQLiteReader.Row {
    func optionalText(_ i: Int32) -> String? {
        let t = text(i)
        return optionalInt(i) == nil && t.isEmpty ? nil : t
    }
}

/// A vault note's Markdown, as blocks the reader draws: a port of src/Vault.tsx's renderer for
/// what the vault's notes use (headings, paragraphs, lists, quotes and callouts, tables, embeds).
enum VaultText {
    enum Block: Hashable {
        case heading(level: Int, text: String)
        case paragraph(text: String, at: Int?)
        case list(ordered: Bool, items: [ListItem])
        case quote(callout: String?, title: String?, body: String)
        case table([[String]])
        case embed(String)
        case rule
    }

    struct ListItem: Hashable {
        var text: String
        var depth: Int
    }

    /// An Obsidian wikilink: `[[target#fragment|alias]]`, `!` for an embed.
    struct Link: Hashable {
        var raw: String
        var embed: Bool
        var target: String
        var fragment: String?
        var alias: String?

        /// How it reads: its alias, or its note's name ("Psalms 023#^v1" reads "Psalm 23:1").
        var label: String {
            if let alias, !alias.isEmpty { return alias }
            let name = target.split(separator: "/").last.map(String.init) ?? target
            if let chapter = VaultText.chapterFile(name) {
                let verse = fragment.flatMap(VaultText.verseAnchor)
                return "\(chapter.book == "Psalms" ? "Psalm" : chapter.book) \(chapter.chapter)" + (verse.map { ":\($0)" } ?? "")
            }
            return name.hasSuffix(".md") ? String(name.dropLast(3)) : name
        }
    }

    static let wikilink = try! NSRegularExpression(pattern: #"(!?)\[\[([^\[\]|#]+?)(?:#([^\[\]|]*))?(?:\|([^\[\]]*))?\]\]"#)

    static func links(in text: String) -> [Link] {
        let ns = text as NSString
        return wikilink.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
            return Link(raw: ns.substring(with: m.range), embed: group(1) == "!", target: group(2)!.trimmingCharacters(in: .whitespaces),
                        fragment: group(3), alias: group(4))
        }
    }

    /// "Romans 08" → (Romans, 8): the vault names chapter files "<Book> NN" (Psalms "NNN").
    static func chapterFile(_ name: String) -> (book: String, chapter: Int)? {
        guard let space = name.lastIndex(of: " "), let n = Int(name[name.index(after: space)...]), n > 0 else { return nil }
        let book = String(name[..<space])
        return (book == "Psalm" ? "Psalms" : book, n)
    }

    static func verseAnchor(_ fragment: String) -> Int? {
        fragment.hasPrefix("^v") ? Int(fragment.dropFirst(2)) : nil
    }

    /// The passage a wikilink points at, when its target is a chapter of the Bible: the alias's
    /// range when it reads as one of the same chapter, else the ^vN anchor, else the chapter.
    static func passage(_ link: Link, books: [(name: String, chapters: Int)]) -> PassageRef? {
        let name = link.target.split(separator: "/").last.map(String.init) ?? link.target
        guard let (book, chapter) = chapterFile(name), books.contains(where: { $0.name == book }) else { return nil }
        if let alias = link.alias, case .passage(let p)? = References.parse(alias.replacingOccurrences(of: "–", with: "-"), books: books),
           p.book == book, p.chapter == chapter {
            return p
        }
        if let verse = link.fragment.flatMap(verseAnchor) { return PassageRef(book: book, chapter: chapter, verse: verse) }
        return PassageRef(book: book, chapter: chapter)
    }

    /// The body as blocks. A sermon paragraph opening with its timestamp knows its moment.
    static func blocks(_ body: String) -> [Block] {
        let lines = body.components(separatedBy: "\n")
        var out: [Block] = [], paragraph: [String] = []
        func flush() {
            guard !paragraph.isEmpty else { return }
            let text = paragraph.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            out.append(.paragraph(text: text, at: stamp(text)))
            paragraph = []
        }
        var i = 0
        while i < lines.count {
            let line = lines[i], trimmed = line.trimmingCharacters(in: .whitespaces)
            defer { i += 1 }
            if trimmed.isEmpty { flush(); continue }
            if let h = trimmed.firstMatch(of: #/^(#{1,6})\s+(.*)$/#) {
                flush()
                out.append(.heading(level: h.1.count, text: String(h.2)))
                continue
            }
            if trimmed.wholeMatch(of: #/(?:-{3,}|\*{3,}|_{3,})/#) != nil { flush(); out.append(.rule); continue }
            if trimmed.hasPrefix(">") {
                flush()
                var quoted: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    let q = lines[i].trimmingCharacters(in: .whitespaces).dropFirst()
                    quoted.append(String(q.hasPrefix(" ") ? q.dropFirst() : q))
                    i += 1
                }
                i -= 1
                if let c = quoted.first?.firstMatch(of: #/^\[!(\w+)\][-+]?\s*(.*)$/#) {
                    out.append(.quote(callout: String(c.1).lowercased(), title: String(c.2), body: quoted.dropFirst().joined(separator: "\n")))
                } else {
                    out.append(.quote(callout: nil, title: nil, body: quoted.joined(separator: "\n")))
                }
                continue
            }
            if trimmed.hasPrefix("|"), trimmed.hasSuffix("|") {
                flush()
                var rows: [[String]] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix("|"), t.hasSuffix("|"), t.count > 1 else { break }
                    let cells = t.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                    if !cells.allSatisfy({ $0.wholeMatch(of: #/:?-{2,}:?/#) != nil }) { rows.append(cells) }
                    i += 1
                }
                i -= 1
                out.append(.table(rows))
                continue
            }
            if let item = line.firstMatch(of: #/^(\s*)(?:[-*+]|(\d+)[.)])\s+(.*)$/#) {
                flush()
                let ordered = item.2 != nil
                let entry = ListItem(text: String(item.3), depth: min(4, item.1.replacingOccurrences(of: "\t", with: "  ").count / 2))
                if case .list(ordered, var items)? = out.last {
                    items.append(entry)
                    out[out.count - 1] = .list(ordered: ordered, items: items)
                } else {
                    out.append(.list(ordered: ordered, items: [entry]))
                }
                continue
            }
            if trimmed.wholeMatch(of: #/!\[\[[^\]]+\]\]/#) != nil || markdownImage(trimmed) != nil { flush(); out.append(.embed(trimmed)); continue }
            paragraph.append(trimmed)
        }
        flush()
        return out
    }

    /// A line that is only a Markdown image of a picture in the vault (`![](images/p001.jpeg)`, as the
    /// converted books have them): its path as written, relative to the note.
    static func markdownImage(_ line: String) -> String? {
        guard let m = line.wholeMatch(of: #/!\[[^\]]*\]\(<?([^)<>]+?)>?(?:\s+"[^"]*")?\)/#) else { return nil }
        let target = String(m.1)
        let ext = (target as NSString).pathExtension.lowercased()
        guard !target.contains("://"), ["png", "jpg", "jpeg", "gif", "webp"].contains(ext) else { return nil }
        return target.removingPercentEncoding ?? target
    }

    /// A Markdown image's path in the vault (server/vault.py `markdown_image`).
    static func markdownImagePath(_ target: String, note: String) -> String {
        var parts = (note as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
        for part in target.split(separator: "/") {
            if part == ".." { if !parts.isEmpty { parts.removeLast() } } else if part != "." { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }

    /// A sermon paragraph's opening timestamp in seconds: `[**12:34**](…)`.
    static func stamp(_ text: String) -> Int? {
        guard let m = text.firstMatch(of: #/^\[\*\*(\d+(?::\d\d){1,2})\*\*\]\(/#) else { return nil }
        return m.1.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    /// Inline Markdown with each wikilink made a link the reader can follow (`wol-passage:`,
    /// `wol-doc:`) or plain words, ready for AttributedString.
    static func markdown(_ text: String, resolve: (Link) -> URL?) -> String {
        var out = text
        for link in links(in: text).reversed() {
            let label = link.label.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            let replacement = resolve(link).map { "[\(label)](\($0.absoluteString))" } ?? label
            if let range = out.range(of: link.raw, options: .backwards) { out.replaceSubrange(range, with: replacement) }
        }
        return out.replacingOccurrences(of: "==", with: "")
    }

    static func passageURL(_ p: PassageRef) -> URL {
        var parts = URLComponents()
        parts.scheme = "wol-passage"
        parts.host = "open"
        parts.queryItems = [URLQueryItem(name: "book", value: p.book), URLQueryItem(name: "chapter", value: String(p.chapter))]
            + (p.verse.map { [URLQueryItem(name: "verse", value: String($0))] } ?? [])
            + (p.endVerse.map { [URLQueryItem(name: "end", value: String($0))] } ?? [])
            + (p.endChapter.map { [URLQueryItem(name: "endChapter", value: String($0))] } ?? [])
        return parts.url!
    }

    static func passage(from url: URL) -> PassageRef? {
        guard url.scheme == "wol-passage", let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let book = items.first(where: { $0.name == "book" })?.value,
              let chapter = items.first(where: { $0.name == "chapter" })?.value.flatMap(Int.init) else { return nil }
        let value = { (name: String) in items.first(where: { $0.name == name })?.value.flatMap(Int.init) }
        return PassageRef(book: book, chapter: chapter, verse: value("verse"), endChapter: value("endChapter"), endVerse: value("end"))
    }

    static func clock(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
