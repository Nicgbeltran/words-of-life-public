import Foundation
import SQLite3

/// Spurgeon's sermons and expositions (README › Open library), read only from the web app's
/// `sermons.sqlite3` as OpenLibrary reads `library.sqlite3`: on the Mac in the web app's data
/// folder, on iPhone and iPad from Documents/Reference. A port of the reading half of
/// server/sermons.py (`for_passage`, `add_counts`, `commentary`, `chapter_column`, `sermon`,
/// `search`): the same queries in the same order, but for `search`, which gives the order of
/// SermonSearch's ladder (lane sermon-search; `wol` and MCP keep Python's). Spurgeon's words stay as printed; the passages
/// they're on show in your NASB95.
final class Sermons {
    static let name = "Spurgeon’s sermons"
    static let licence = "Public domain (1855–1917); CCEL’s edition, free for personal, educational and non-profit use (ccel.org/ccel/spurgeon)"
    static var attribution: String { "\(name): \(licence)" }
    /// His expositions as one more commentary, and his sermons on texts in a chapter as a column source.
    static let expositions = OpenLibrary.Source(id: "spurgeon-expositions", kind: "sermons", name: "Spurgeon’s expositions (read with his sermons)",
                                                short: "Spurgeon (exp.)", licence: licence)
    static let preached = OpenLibrary.Source(id: "spurgeon-sermons", kind: "sermons", name: "Spurgeon’s sermons on texts in this chapter",
                                             short: "Sermons", licence: licence)
    /// Volumes CCEL keeps in the wording first printed; the others are a lightly modernized edition.
    static let originalWording: Set<Int> = [1, 2, 3, 4, 5, 17]

    /// A sermon in a list: its number, title, when and where, and why it's listed.
    struct Card: Hashable, Identifiable {
        var id: Int
        var label: String
        var title: String
        var volume: Int
        var preached: String?
        var published: String?
        var place: String?
        var texts: String
        /// The passage it's listed for ("John 6:37"), and the paragraph to open at.
        var on: String?
        var at: Int?
        /// His text as the sermon prints it, or a search's matching words.
        var snippet: String?
        var wholeChapter = false
        var exposition: Int?
        /// An exposition's note on the verses: the paragraph where he comments on them (lane
        /// Everything blurbs), nearest the first verse.
        var note: Int?
        /// Its length (the Library's list of every sermon, `allCards`).
        var words = 0
        /// Who preached it, and its source's From name (SermonIndex's sermons name their own).
        var preacher = "C. H. Spurgeon"
        var from = SermonItems.spurgeon
        /// A transcript of a recording (SermonIndex's), and its page there.
        var transcript = false
        var url: String?
        var year: String? { [preached, published].compactMap { $0 }.first.map { String($0.prefix(4)) } }
        /// "No. 1850 · 1885 · Exeter Hall"
        var line: String { [label, year ?? "", place ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    /// The sermon a commentary note or column entry names: it opens at that paragraph.
    struct Link: Hashable {
        var id: Int
        var label: String
        var title: String
        var year: String?
        var at: Int?
        var on: String?
        var line: String { [label, title, year.map { "(\($0))" } ?? ""].filter { !$0.isEmpty }.joined(separator: " ") }
    }

    private let db: SQLiteReader?
    var isAvailable: Bool { db != nil }
    /// SermonIndex's sermons, in their own file beside his (lane content-sermonindex): every list read
    /// here stays Spurgeon's only, and the places that show theirs too ask `index` for them.
    let index: SermonIndex

    init(folder: URL = ReferenceData.folder) {
        db = SQLiteReader(folder.appending(path: "sermons.sqlite3"))
        index = SermonIndex(folder: folder)
    }

    /// Every place a sermon cites somewhere in a chapter (or a whole Bible book), its text counting
    /// as a place too: the Everything group's Chapter and Book scopes (CitationSpread). SermonIndex's
    /// sermons are in it too, one work per preacher (lane content-sermonindex).
    func citing(book: String, chapter: Int?) -> [CitingRow] {
        spurgeonCiting(book: book, chapter: chapter) + index.citing(book: book, chapter: chapter)
    }

    private func spurgeonCiting(book: String, chapter: Int?) -> [CitingRow] {
        guard let db else { return [] }
        // Every reference overlapping the chapter (Isaiah 7:1–9:21 is on Isaiah 8 too).
        let low = chapter.map { OpenLibrary.position($0, 0) } ?? 0, high = chapter.map { OpenLibrary.position($0, 999) } ?? 999_999
        var out: [CitingRow] = []
        for (table, para) in [("sermon_texts", "0"), ("sermon_refs", "MIN(r.para)")] {
            db.query("""
                SELECT r.start,r.finish,s.id,\(para),s.title FROM \(table) r JOIN sermons s ON s.id=r.sermon
                WHERE r.book=? AND r.start<=? AND r.finish>=? GROUP BY s.id,r.start,r.finish
                """, [book, high, low]) { r in
                let id = r.int(2)
                out.append(CitingRow(start: r.int(0), finish: r.int(1), item: "sermon-\(id)", work: "sermons:spurgeon",
                                     name: "Spurgeon’s sermons", byline: "C. H. Spurgeon", title: r.text(4),
                                     open: .page(.sermon(id, at: table == "sermon_refs" ? r.int(3) : nil))))
            }
        }
        return out
    }

    private static let cardColumns = "s.id,s.number,s.suffix,s.title,s.volume,s.preached,s.published,s.place,s.texts,s.quote"

    /// A card from `cardColumns`, starting at column `i`.
    private static func card(_ r: SQLiteReader.Row, from i: Int32 = 0) -> Card {
        let number = r.optionalInt(i + 1)
        return Card(id: r.int(i), label: number.map { "No. \($0)\(r.text(i + 2))" } ?? "", title: r.text(i + 3), volume: r.int(i + 4),
                    preached: r.optionalText(i + 5), published: r.optionalText(i + 6), place: r.optionalText(i + 7), texts: r.text(i + 8))
    }

    private static func label(_ number: Int?, _ suffix: String) -> String { number.map { "No. \($0)\(suffix)" } ?? "" }

    // MARK: Read through as a book (Reading.swift: a sermon a page, the volumes its contents)

    /// The volumes and how many sermons each holds.
    func volumes() -> [(volume: Int, count: Int)] {
        var found: [(volume: Int, count: Int)] = []
        db?.query("SELECT volume, COUNT(*) FROM sermons GROUP BY volume ORDER BY volume") { found.append(($0.int(0), $0.int(1))) }
        return found
    }

    /// Volumes with their count and first sermon ID in one SQL query (avoids 63 per-volume queries).
    func volumesWithFirst() -> [(volume: Int, count: Int, first: Int)] {
        var found: [(volume: Int, count: Int, first: Int)] = []
        db?.query("SELECT volume, COUNT(*), MIN(id) FROM sermons GROUP BY volume ORDER BY volume") {
            found.append(($0.int(0), $0.int(1), $0.int(2)))
        }
        return found
    }

    /// A volume's sermons, in order.
    func cards(volume: Int) -> [Card] {
        var found: [Card] = []
        db?.query("SELECT \(Self.cardColumns) FROM sermons s WHERE s.volume=? ORDER BY s.id", [volume]) { found.append(Self.card($0)) }
        return found
    }

    /// Every sermon in order, with its length (lane sermon-items: each its own item in the Library).
    func allCards() -> [Card] {
        var found: [Card] = []
        db?.query("SELECT \(Self.cardColumns), s.words FROM sermons s ORDER BY s.id") { r in
            var card = Self.card(r)
            card.words = r.int(10)
            found.append(card)
        }
        return found
    }

    /// "No. 1 · The Immutability of God".
    func heading(_ id: Int) -> String? {
        var found: String?
        db?.query("SELECT number, suffix, title FROM sermons WHERE id=?", [id]) { r in
            found = [Self.label(r.optionalInt(0), r.text(1)), r.text(2)].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return found
    }

    var count: Int {
        var n = 0
        db?.query("SELECT COUNT(*) FROM sermons") { n = $0.int(0) }
        return n
    }

    /// The sermon preached on a verse (its text the narrowest holding it), for a linked reader.
    func preached(book: String, at position: Int) -> Int? {
        var found: Int?
        db?.query("""
            SELECT sermon FROM sermon_texts WHERE book=? AND start<=? AND finish>=? ORDER BY (finish-start), sermon LIMIT 1
            """, [book, position, position]) { found = $0.int(0) }
        return found
    }

    /// A sermon by words of its title.
    func find(title words: String) -> Int? {
        var found: Int?
        db?.query("SELECT id FROM sermons WHERE title LIKE ? ORDER BY id LIMIT 1", ["%" + words + "%"]) { found = $0.int(0) }
        return found
    }

    // MARK: On the selected verses

    /// The sermons preached on the verses (the Sermons tab's count).
    func count(book: String, chapter: Int, start: Int, end: Int) -> Int {
        guard let db else { return 0 }
        var n = 0
        db.query("SELECT COUNT(DISTINCT sermon) FROM sermon_texts WHERE book=? AND start<=? AND finish>=?",
                 [book, OpenLibrary.position(chapter, end), OpenLibrary.position(chapter, start)]) { n = $0.int(0) }
        return n
    }

    /// Whether an exposition takes in the verses (so the Commentary tab counts one more).
    func expounded(book: String, chapter: Int, start: Int, end: Int) -> Bool {
        var found = false
        db?.query("SELECT 1 FROM exposition_notes WHERE book=? AND chapter=? AND verse<=? AND last>=? LIMIT 1",
                  [book, chapter, end, start]) { _ in found = true }
        return found
    }

    struct OnPassage {
        var texts: [Card] = []
        var expositions: [Card] = []
        var quoting: [Card] = []
        var quotingTotal = 0
        var isEmpty: Bool { texts.isEmpty && expositions.isEmpty && quoting.isEmpty }
    }

    /// Spurgeon on the verses: the sermons preached on them (most specific text first, whole
    /// chapters last), the expositions taking them in, and a page of the sermons citing them.
    func forPassage(book: String, chapter: Int, start: Int, end: Int, quotingLimit: Int = 12, offset: Int = 0) -> OnPassage? {
        guard let db, start >= 1, end >= start else { return nil }
        let first = OpenLibrary.position(chapter, start), last = OpenLibrary.position(chapter, end)
        var out = OnPassage(), seen = Set<Int>()
        db.query("""
            SELECT \(Self.cardColumns),t.start,t.finish FROM sermon_texts t JOIN sermons s ON s.id=t.sermon
            WHERE t.book=? AND t.start<=? AND t.finish>=? ORDER BY (t.finish-t.start), s.number, s.id
            """, [book, last, first]) { r in
            guard seen.insert(r.int(0)).inserted else { return }
            var c = Self.card(r)
            c.on = OpenLibrary.label(book, r.int(10), r.int(11))
            c.snippet = r.text(9)
            c.wholeChapter = r.int(11) - r.int(10) >= 998
            out.texts.append(c)
        }
        out.texts = OpenLibrary.stable(out.texts) { $0.wholeChapter ? 1 : 0 }
        db.query("""
            SELECT \(Self.cardColumns),e.id,e.para,e.label,(SELECT m.para FROM exposition_notes m WHERE m.exposition=e.id AND m.book=n.book
            AND m.chapter=n.chapter AND m.verse<=? AND m.last>=? ORDER BY ABS(m.verse-?), m.para LIMIT 1)
            FROM exposition_notes n JOIN expositions e ON e.id=n.exposition
            JOIN sermons s ON s.id=e.sermon WHERE n.book=? AND n.chapter=? AND n.verse<=? AND n.last>=? GROUP BY e.id ORDER BY s.number, s.id
            """, [end, start, start, book, chapter, end, start]) { r in
            var c = Self.card(r)
            c.exposition = r.int(10)
            c.at = r.int(11)
            c.on = r.text(12)
            c.note = r.int(13)
            out.expositions.append(c)
        }
        // Sermons citing the verses (a chapter at most), other than those preached on them.
        let quoting = """
            r.book=? AND r.start<=? AND r.finish>=? AND r.finish-r.start<1000 AND r.sermon NOT IN
            (SELECT sermon FROM sermon_texts WHERE book=? AND start<=? AND finish>=?)
            """
        let args: [Any?] = [book, last, first, book, last, first]
        db.query("SELECT COUNT(DISTINCT r.sermon) FROM sermon_refs r WHERE \(quoting)", args) { out.quotingTotal = $0.int(0) }
        db.query("""
            SELECT \(Self.cardColumns),MIN(r.para),r.start,r.finish,COUNT(*) AS n FROM sermon_refs r JOIN sermons s ON s.id=r.sermon
            WHERE \(quoting) GROUP BY r.sermon ORDER BY n DESC, s.number LIMIT ? OFFSET ?
            """, args + [quotingLimit, offset]) { r in
            var c = Self.card(r)
            c.at = r.int(10)
            c.on = OpenLibrary.label(book, r.int(11), r.int(12))
            out.quoting.append(c)
        }
        return out
    }

    private func expositionEntries(book: String, chapter: Int, start: Int? = nil, end: Int? = nil) -> [(verse: Int, last: Int, text: String, link: Link)] {
        guard let db else { return [] }
        var sql = """
            SELECT n.verse,n.last,n.text,n.para,e.label,s.id,s.number,s.suffix,s.title,s.preached,s.published
            FROM exposition_notes n JOIN expositions e ON e.id=n.exposition JOIN sermons s ON s.id=e.sermon
            WHERE n.book=? AND n.chapter=?
            """
        var args: [Any?] = [book, chapter]
        if let start, let end {
            sql += " AND n.verse<=? AND n.last>=?"
            args += [end, start]
        }
        var found: [(Int, Int, String, Link)] = []
        db.query(sql + " ORDER BY n.verse, n.last, s.number, n.rowid", args) { r in
            let year = [r.optionalText(9), r.optionalText(10)].compactMap { $0 }.first.map { String($0.prefix(4)) }
            found.append((r.int(0), r.int(1), r.text(2),
                          Link(id: r.int(5), label: Self.label(r.optionalInt(6), r.text(7)), title: r.text(8), year: year, at: r.int(3), on: r.text(4))))
        }
        return found
    }

    /// His expositions on the verses as one more commentary (each note naming its sermon), or nil.
    func commentary(book: String, chapter: Int, start: Int, end: Int) -> OpenLibrary.Commentary? {
        let entries = expositionEntries(book: book, chapter: chapter, start: start, end: end)
        guard !entries.isEmpty else { return nil }
        let comments = entries.map { OpenLibrary.Comment(verse: $0.verse, last: $0.last, text: $0.text, sermon: $0.link) }
        return OpenLibrary.Commentary(source: Self.expositions,
                                      comments: OpenLibrary.stable(comments) { ($0.verse < start ? 1 : 0, $0.verse, $0.last) })
    }

    // MARK: The column beside the text

    /// His expositions and his sermons as two more sources, with their counts on the chapter.
    func columnSources(book: String, chapter: Int) -> [OpenLibrary.ColumnSource] {
        guard let db else { return [] }
        var notes = 0, preached = 0
        db.query("SELECT COUNT(*) FROM exposition_notes WHERE book=? AND chapter=?", [book, chapter]) { notes = $0.int(0) }
        db.query("SELECT COUNT(DISTINCT sermon) FROM sermon_texts WHERE book=? AND start<=? AND finish>=?",
                 [book, OpenLibrary.position(chapter, 999), OpenLibrary.position(chapter, 0)]) { preached = $0.int(0) }
        return [OpenLibrary.ColumnSource(source: Self.expositions, count: notes, overview: false),
                OpenLibrary.ColumnSource(source: Self.preached, count: preached, overview: false)]
    }

    /// The chosen source on the whole chapter: his expositions verse by verse, or his sermons on
    /// texts in it (each at its text's first verse here, those on the chapter as a whole last).
    func chapterColumn(book: String, chapter: Int, source: String) -> OpenLibrary.ChapterCommentary? {
        guard let db else { return nil }
        var entries: [OpenLibrary.ColumnEntry] = []
        if source == Self.expositions.id {
            entries = expositionEntries(book: book, chapter: chapter).map {
                OpenLibrary.ColumnEntry(verse: $0.verse, last: $0.last, text: $0.text, sermon: $0.link)
            }
            return OpenLibrary.ChapterCommentary(source: Self.expositions, entries: entries, overview: nil, introduction: false, articles: [])
        }
        guard source == Self.preached.id else { return nil }
        db.query("""
            SELECT \(Self.cardColumns),t.start,t.finish FROM sermon_texts t JOIN sermons s ON s.id=t.sermon
            WHERE t.book=? AND t.start<=? AND t.finish>=? ORDER BY t.start, t.finish, s.number
            """, [book, OpenLibrary.position(chapter, 999), OpenLibrary.position(chapter, 0)]) { r in
            let c = Self.card(r)
            let (c1, v1) = OpenLibrary.unposition(r.int(10)), (c2, v2) = OpenLibrary.unposition(r.int(11))
            let verse = c1 == chapter ? max(1, v1) : 1
            let last = max(verse, c2 == chapter ? v2 : 999)
            entries.append(OpenLibrary.ColumnEntry(
                verse: verse, last: last, text: r.text(9),
                sermon: Link(id: c.id, label: c.label, title: c.title, year: c.year, on: OpenLibrary.label(book, r.int(10), r.int(11))),
                whole: verse <= 1 && last >= 999))
        }
        entries = OpenLibrary.stable(entries) { ($0.whole ? 1 : 0, $0.verse, $0.last) }
        return OpenLibrary.ChapterCommentary(source: Self.preached, entries: entries, overview: nil, introduction: false, articles: [])
    }

    // MARK: One sermon

    /// A piece of a paragraph: words, italics, or a Scripture reference he gave (a link when it
    /// could be placed).
    enum Span: Hashable {
        case text(String)
        case italic(String)
        case ref(String, OpenLibrary.Ref?)
        /// A link out to a web page (`{"w": words, "u": address}`, http or https only): a
        /// BibleProject episode's Listen link, which opens its page in the browser (lane listen-links).
        case web(String, URL)
    }

    struct Block: Hashable {
        /// "p" a paragraph, "q" a hymn's lines, "h" a heading, "n" the edition's note.
        var kind: String
        var spans: [Span]
        var plain: String {
            spans.map { s in
                switch s {
                case .text(let t), .italic(let t), .ref(let t, _), .web(let t, _): t
                }
            }.joined()
        }
    }

    struct Sermon {
        var card: Card
        var occasion: String
        var quote: String
        var words: Int
        var originalWording: Bool
        /// His text(s), as passages.
        var texts: [OpenLibrary.Ref]
        var blocks: [Block]
        var expositions: [(id: Int, para: Int, label: String)]
        var previous: Link?
        var next: Link?
    }

    /// The paragraphs, from the zlib-compressed JSON server/sermons.py stores.
    static func blocks(_ body: Data) -> [Block] {
        guard let json = inflate(body), let rows = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]] else { return [] }
        return rows.map { row in
            let spans = (row["s"] as? [Any] ?? []).compactMap { item -> Span? in
                if let words = item as? String { return .text(words) }
                guard let parts = item as? [String: Any] else { return nil }
                if let words = parts["i"] as? String { return .italic(words) }
                if let words = parts["w"] as? String { return Self.web(words, parts["u"] as? String) }
                guard let label = parts["r"] as? String else { return nil }
                if let book = parts["b"] as? String, let start = parts["s"] as? Int, let finish = parts["f"] as? Int {
                    return .ref(label, OpenLibrary.Ref(book: book, start: start, finish: finish))
                }
                return .ref(label, nil)
            }
            return Block(kind: row["t"] as? String ?? "p", spans: spans)
        }
    }

    /// The paragraphs from block `from` on, headings and the edition's notes left out, up to `most`
    /// (a few lines for Everything, lane Everything blurbs).
    static func paragraphs(_ blocks: [Block], from: Int, most: Int = 3) -> [String] {
        guard from < blocks.count else { return [] }
        return Array(blocks[max(0, from)...].lazy.filter { $0.kind != "h" && $0.kind != "n" }.map(\.plain)
            .filter { !$0.allSatisfy(\.isWhitespace) }.prefix(most))
    }

    /// A sermon's paragraphs from one on (from its first, with none given): only its body is read.
    func paragraphs(sermon id: Int, from para: Int?, most: Int = 3) -> [String] {
        if SermonIndex.holds(id) { return index.paragraphs(sermon: id, from: para, most: most) }
        var body = Data()
        db?.query("SELECT body FROM sermons WHERE id=?", [id]) { body = $0.blob(0) }
        return body.isEmpty ? [] : Self.paragraphs(Self.blocks(body), from: para ?? 0, most: most)
    }

    /// A web link's span: a link only to an http or https page; any other address leaves its words as
    /// plain text, never a link.
    static func web(_ words: String, _ address: String?) -> Span {
        guard let address, let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host?.isEmpty == false else { return .text(words) }
        return .web(words, url)
    }

    /// zlib's format (Python's `zlib.compress`): a two-byte header, raw deflate, a four-byte check.
    static func inflate(_ data: Data) -> Data? {
        guard data.count > 6 else { return nil }
        return try? (Data(data.dropFirst(2).dropLast(4)) as NSData).decompressed(using: .zlib) as Data
    }

    func sermon(_ id: Int) -> Sermon? {
        guard let db else { return nil }
        var found: Sermon?
        db.query("SELECT \(Self.cardColumns),s.occasion,s.words,s.body FROM sermons s WHERE s.id=?", [id]) { r in
            let card = Self.card(r)
            found = Sermon(card: card, occasion: r.text(10), quote: r.text(9), words: r.int(11),
                           originalWording: Self.originalWording.contains(card.volume), texts: [], blocks: Self.blocks(r.blob(12)),
                           expositions: [])
        }
        guard var sermon = found else { return nil }
        db.query("SELECT book,start,finish FROM sermon_texts WHERE sermon=? ORDER BY rowid", [id]) { r in
            sermon.texts.append(OpenLibrary.Ref(book: r.text(0), start: r.int(1), finish: r.int(2)))
        }
        db.query("SELECT id,para,label FROM expositions WHERE sermon=? ORDER BY para", [id]) { r in
            sermon.expositions.append((r.int(0), r.int(1), r.text(2)))
        }
        for (delta, keyPath) in [(-1, \Sermon.previous), (1, \Sermon.next)] {
            db.query("SELECT id,number,suffix,title FROM sermons WHERE id=?", [id + delta]) { r in
                sermon[keyPath: keyPath] = Link(id: r.int(0), label: Self.label(r.optionalInt(1), r.text(2)), title: r.text(3))
            }
        }
        return sermon
    }

    // MARK: Search

    /// A sermon by its number ("1762", "No. 1451A").
    func find(number text: String) -> Int? {
        guard let db, let m = text.wholeMatch(of: #/\s*(?i:no\.?\s*)?(\d+)\s*([A-Za-z]?)\s*/#), let n = Int(m.1) else { return nil }
        var found: Int?
        db.query("SELECT id FROM sermons WHERE number=? AND suffix=? ORDER BY id LIMIT 1", [n, String(m.2).uppercased()]) { found = $0.int(0) }
        return found
    }

    /// Words as FTS5 terms: "quoted phrases" kept, every other word its own term.
    static func ftsQuery(_ text: String) -> String {
        var terms: [String] = []
        for m in text.matches(of: #/"([^"]+)"|(\S+)/#) {
            if let phrase = m.1 {
                let words = String(phrase).matches(of: #/\w+/#).map { String($0.0) }
                if !words.isEmpty { terms.append("\"" + words.joined(separator: " ") + "\"") }
            } else if let word = m.2 {
                terms += String(word).matches(of: #/\w+/#).map { "\"\($0.0)\"" }
            }
        }
        return terms.joined(separator: " ")
    }

    /// The first paragraph holding a searched "phrase" (else a searched word of four letters or
    /// more), around it: (paragraph, words).
    static func snippet(_ blocks: [Block], _ text: String, size: Int = 220) -> (Int?, String) {
        let phrases = text.matches(of: #/"([^"]+)"/#).compactMap { m -> [String]? in
            let words = String(m.1).lowercased().matches(of: #/\w+/#).map { String($0.0) }
            return words.isEmpty ? nil : words
        }
        let loose = text.replacing(#/"[^"]*"/#, with: " ")
        var stems = loose.matches(of: #/\w+/#).map { String($0.0).lowercased() }.filter { $0.count >= 4 }
            .map { String($0.prefix(max(4, $0.count - 2))) }
        if stems.isEmpty && phrases.isEmpty { stems = text.matches(of: #/\w+/#).map { String($0.0).lowercased() } }
        for (i, b) in blocks.enumerated() {
            let line = b.plain, low = line.lowercased()
            var hits: [String.Index] = []
            for words in phrases {
                let pattern = "\\b" + words.map(NSRegularExpression.escapedPattern).joined(separator: "\\W+") + "\\b"
                if let r = low.range(of: pattern, options: .regularExpression) { hits.append(r.lowerBound) }
            }
            if hits.isEmpty { hits = stems.compactMap { low.range(of: $0)?.lowerBound } }
            guard let at = hits.min() else { continue }
            let offset = low.distance(from: low.startIndex, to: at)
            let begin = max(0, offset - size / 3)
            let chars = Array(line)
            let piece = String(chars[min(begin, chars.count)..<min(begin + size, chars.count)])
            let words = piece.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return (i, (begin > 0 ? "…" : "") + words + (begin + size < chars.count ? "…" : ""))
        }
        return (nil, "")
    }

    struct Found {
        var total = 0
        var results: [Card] = []
    }

    /// Sermons by words (title words count most), or by number; a page at a time.
    func search(_ text: String, offset: Int = 0, limit: Int = 15) -> Found {
        guard let db else { return Found() }
        let query = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let id = find(number: query), let sermon = sermon(id) {
            var c = sermon.card
            c.snippet = sermon.quote
            return Found(total: 1, results: [c])
        }
        var found = Found()
        let rungs = SermonSearch.ladder(query)
        if rungs.isEmpty {
            db.query("SELECT COUNT(*) FROM sermons") { found.total = $0.int(0) }
            db.query("SELECT \(Self.cardColumns) FROM sermons s ORDER BY s.number IS NULL, s.number, s.id LIMIT ? OFFSET ?", [limit, offset]) { r in
                var c = Self.card(r)
                c.snippet = r.text(9)
                found.results.append(c)
            }
            return found
        }
        // Closest first (SermonSearch's ladder), each sermon on its closest rung, by pages.
        var order: [Int] = [], seen = Set<Int>()
        for rung in rungs {
            db.query("SELECT rowid FROM sermons_fts WHERE sermons_fts MATCH ? ORDER BY bm25(sermons_fts, 10.0, 1.0)", [rung.match]) { r in
                if seen.insert(r.int(0)).inserted { order.append(r.int(0)) }
            }
        }
        found.total = order.count
        for id in order.dropFirst(offset).prefix(limit) {
            db.query("SELECT \(Self.cardColumns),s.body FROM sermons s WHERE s.id=?", [id]) { r in
                var c = Self.card(r)
                let passage = SermonSearch.closest(in: Self.blocks(r.blob(10)).map(\.plain), to: query)
                c.snippet = passage?.excerpt ?? r.text(9)
                c.at = passage?.paragraph
                found.results.append(c)
            }
        }
        return found
    }

    /// How many sermons an FTS5 query finds, and the best of them with their paragraphs (SermonSearch.swift).
    func count(matching match: String) -> Int {
        var total = 0
        db?.query("SELECT COUNT(*) FROM sermons_fts WHERE sermons_fts MATCH ?", [match]) { total = $0.int(0) }
        return total
    }

    func cards(matching match: String, limit: Int) -> [(card: Card, blocks: [Block])] {
        var found: [(card: Card, blocks: [Block])] = []
        db?.query("""
            SELECT \(Self.cardColumns),s.body FROM sermons_fts f JOIN sermons s ON s.id=f.rowid WHERE sermons_fts MATCH ?
            ORDER BY bm25(sermons_fts, 10.0, 1.0) LIMIT ?
            """, [match, limit]) { r in found.append((Self.card(r), Self.blocks(r.blob(10)))) }
        return found
    }

    // MARK: By meaning (server/sermons.py `meaning_search`)

    /// How many passages the sermons are cut into for search by meaning.
    func passageCount() -> Int {
        var count = 0
        db?.query("SELECT COUNT(DISTINCT hash) FROM passages") { count = $0.int(0) }
        return count
    }

    /// How many Spurgeon sermons are in `sermons.sqlite3` (for whole-sermon `sermondoc` vectors).
    func sermonCount() -> Int {
        var count = 0
        db?.query("SELECT COUNT(*) FROM sermons") { count = $0.int(0) }
        return count
    }

    /// The sermons closest in meaning by whole-sermon vectors (`kind == "sermondoc"`, ident is the
    /// sermon's row id), used when passage-level `"sermon"` vectors aren't built.
    func byDocumentMeaning(_ ranked: [(score: Float, ident: String)], most: Int = 20) -> [Card] {
        guard let db, !ranked.isEmpty else { return [] }
        var scores: [Int: Float] = [:]
        for r in ranked {
            guard let id = Int(r.ident) else { continue }
            if let existing = scores[id], existing >= r.score { continue }
            scores[id] = r.score
        }
        guard !scores.isEmpty else { return [] }
        var hits: [(score: Float, card: Card, body: Data)] = []
        let ids = Array(scores.keys)
        for start in stride(from: 0, to: ids.count, by: 900) {
            let part = Array(ids[start..<min(start + 900, ids.count)])
            let marks = Array(repeating: "?", count: part.count).joined(separator: ",")
            db.query("SELECT \(Self.cardColumns),s.body FROM sermons s WHERE s.id IN (\(marks))", part) { r in
                let card = Self.card(r)
                guard let score = scores[card.id] else { return }
                hits.append((score, card, r.blob(10)))
            }
        }
        return hits.sorted { ($0.score, -$0.card.id) > ($1.score, -$1.card.id) }.prefix(most).map { hit in
            let blocks = Self.blocks(hit.body)
            let text = blocks.lazy.filter { $0.kind != "n" }
                .map { $0.plain.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(3)
                .joined(separator: " ")
            var card = hit.card
            if !text.isEmpty {
                card.snippet = text.count > 320 ? String(text.prefix(320)) + "…" : text
            }
            return card
        }
    }

    /// The sermons whose passages are closest in meaning, each once with its closest passage (as
    /// its snippet, and where it opens), from passages ranked by Meaning (`ranked`: score, hash).
    func byMeaning(_ ranked: [(score: Float, ident: String)], most: Int = 20) -> [Card] {
        guard let db, !ranked.isEmpty else { return [] }
        var scores: [String: Float] = [:]
        for r in ranked where scores[r.ident] == nil { scores[r.ident] = r.score }
        var best: [Int: (score: Float, card: Card, first: Int, last: Int, body: Data)] = [:]
        let hashes = Array(scores.keys)
        for start in stride(from: 0, to: hashes.count, by: 900) {
            let part = Array(hashes[start..<min(start + 900, hashes.count)])
            let marks = Array(repeating: "?", count: part.count).joined(separator: ",")
            db.query("SELECT p.hash,p.first,p.last,\(Self.cardColumns),s.body FROM passages p JOIN sermons s ON s.id=p.sermon WHERE p.hash IN (\(marks))",
                     part) { r in
                let score = scores[r.text(0)] ?? 0
                let id = r.int(3)
                if let have = best[id], have.score >= score { return }
                best[id] = (score, Self.card(r, from: 3), r.int(1), r.int(2), r.blob(13))
            }
        }
        return best.values.sorted { ($0.score, -$0.card.id) > ($1.score, -$1.card.id) }.prefix(most).map { hit in
            let blocks = Self.blocks(hit.body)
            let text = blocks.indices.filter { $0 >= hit.first && $0 <= hit.last && blocks[$0].kind != "n" }
                .map { blocks[$0].plain.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: " ")
            var card = hit.card
            card.snippet = text.count > 320 ? String(text.prefix(320)) + "…" : text
            card.at = hit.first
            return card
        }
    }

    /// "4 June 1885" from "1885-06-04"; a year alone stays a year.
    static func longDate(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        guard parts.count == 3, (1...12).contains(parts[1]) else { return String(iso.prefix(4)) }
        return "\(parts[2]) \(months[parts[1] - 1]) \(parts[0])"
    }
}
