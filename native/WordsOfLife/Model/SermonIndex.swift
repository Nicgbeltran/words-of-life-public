import Foundation

/// SermonIndex.net's preached sermons for a few chosen preachers (lane content-sermonindex,
/// docs/lanes/content-sermonindex.md): William MacDonald's and H. A. Ironside's recorded talks with
/// SermonIndex's transcripts, and Robert Murray M‘Cheyne's printed sermons. Read only from
/// `sermonindex.sqlite3` (server/sermonindex.py), which has the tables of Spurgeon's `sermons.sqlite3`
/// plus `preacher`, `sid`, `source_url` and `transcript`. Its sermon ids are fixed numbers from
/// 10,000,000 up and Spurgeon's are row numbers far below, so one id names one sermon in either file:
/// `Sermons.book(of:)` picks the file, and every page made from a bare id goes through it.
final class SermonIndex {
    /// The From name in the Library, Search › Sermons and the reader's head.
    static let name = "SermonIndex"
    static let book = Reading.BookID(kind: .sermons, id: "sermonindex")
    /// Its sermons' ids start here; Spurgeon's are all below.
    static let firstID = 10_000_000
    static let licence = "SermonIndex.net: freely available for personal edification; not to be packaged, sold or used commercially"

    private let db: SQLiteReader?
    var isAvailable: Bool { db != nil }

    init(folder: URL = ReferenceData.folder) {
        db = SQLiteReader(folder.appending(path: "sermonindex.sqlite3"))
    }

    static func holds(_ id: Int) -> Bool { id >= firstID }

    /// The columns of a card: Spurgeon's, then the preacher and whether it's a transcript.
    private static let columns = "s.id,s.title,s.texts,s.words,s.preacher,s.transcript,s.source_url"

    private static func card(_ r: SQLiteReader.Row, from i: Int32 = 0) -> Sermons.Card {
        var c = Sermons.Card(id: r.int(i), label: "", title: r.text(i + 1), volume: 0, preached: nil, published: nil, place: nil, texts: r.text(i + 2))
        c.words = r.int(i + 3)
        c.preacher = r.text(i + 4)
        c.from = name
        c.transcript = r.int(i + 5) != 0
        c.url = r.text(i + 6)
        return c
    }

    var count: Int {
        var n = 0
        db?.query("SELECT COUNT(*) FROM sermons") { n = $0.int(0) }
        return n
    }

    /// Every sermon, preacher by preacher, by title (the Library's items).
    func allCards() -> [Sermons.Card] {
        var found: [Sermons.Card] = []
        db?.query("SELECT \(Self.columns) FROM sermons s ORDER BY s.preacher, s.title, s.id") { found.append(Self.card($0)) }
        return found
    }

    /// A sermon's paragraphs from one on, as Sermons.paragraphs reads Spurgeon's (lane Everything blurbs).
    func paragraphs(sermon id: Int, from para: Int?, most: Int = 3) -> [String] {
        var body = Data()
        db?.query("SELECT body FROM sermons WHERE id=?", [id]) { body = $0.blob(0) }
        return body.isEmpty ? [] : Sermons.paragraphs(Sermons.blocks(body), from: para ?? 0, most: most)
    }

    /// "1 John 1" (its title, for a tab and a page head).
    func heading(_ id: Int) -> String? {
        var found: String?
        db?.query("SELECT title FROM sermons WHERE id=?", [id]) { found = $0.text(0) }
        return found
    }

    /// One sermon to read: its card, the transcript's note, its passages and paragraphs. No volume,
    /// number, expositions or neighbours: each is a sermon by itself.
    func sermon(_ id: Int) -> Sermons.Sermon? {
        guard let db, Self.holds(id) else { return nil }
        var found: Sermons.Sermon?
        db.query("SELECT \(Self.columns),s.occasion,s.body FROM sermons s WHERE s.id=?", [id]) { r in
            let card = Self.card(r)
            found = Sermons.Sermon(card: card, occasion: r.text(7), quote: "", words: card.words, originalWording: false, texts: [],
                                   blocks: Sermons.blocks(r.blob(8)), expositions: [])
        }
        guard var sermon = found else { return nil }
        db.query("SELECT book,start,finish FROM sermon_texts WHERE sermon=? ORDER BY rowid", [id]) { r in
            sermon.texts.append(OpenLibrary.Ref(book: r.text(0), start: r.int(1), finish: r.int(2)))
        }
        return sermon
    }

    /// One work per preacher in the Everything group's "works citing it most", so one preacher's name
    /// never stands over another's count: "sermons:sermonindex/William MacDonald".
    static func work(_ preacher: String) -> String { book.resource + "/" + preacher }

    /// Every place a sermon cites in a chapter (or a whole book), its own passage counting too.
    func citing(book: String, chapter: Int?) -> [CitingRow] {
        guard let db else { return [] }
        let low = chapter.map { OpenLibrary.position($0, 0) } ?? 0, high = chapter.map { OpenLibrary.position($0, 999) } ?? 999_999
        var out: [CitingRow] = []
        for (table, para) in [("sermon_texts", "0"), ("sermon_refs", "MIN(r.para)")] {
            db.query("""
                SELECT r.start,r.finish,s.id,\(para),s.title,s.preacher FROM \(table) r JOIN sermons s ON s.id=r.sermon
                WHERE r.book=? AND r.start<=? AND r.finish>=? GROUP BY s.id,r.start,r.finish
                """, [book, high, low]) { r in
                let id = r.int(2), preacher = r.text(5)
                out.append(CitingRow(start: r.int(0), finish: r.int(1), item: "sermon-\(id)", work: Self.work(preacher),
                                     name: "\(preacher)’s sermons", byline: Self.name, title: r.text(4),
                                     open: .page(.sermon(id, at: table == "sermon_refs" ? r.int(3) : nil))))
            }
        }
        return out
    }

    /// The sermons on the verses (their passage takes them in), and a page of those citing them.
    func forPassage(book: String, chapter: Int, start: Int, end: Int, quotingLimit: Int = 12) -> Sermons.OnPassage? {
        guard let db, start >= 1, end >= start else { return nil }
        let first = OpenLibrary.position(chapter, start), last = OpenLibrary.position(chapter, end)
        var out = Sermons.OnPassage(), seen = Set<Int>()
        db.query("""
            SELECT \(Self.columns),t.start,t.finish FROM sermon_texts t JOIN sermons s ON s.id=t.sermon
            WHERE t.book=? AND t.start<=? AND t.finish>=? ORDER BY (t.finish-t.start), s.preacher, s.title
            """, [book, last, first]) { r in
            guard seen.insert(r.int(0)).inserted else { return }
            var c = Self.card(r)
            c.on = OpenLibrary.label(book, r.int(7), r.int(8))
            c.wholeChapter = r.int(8) - r.int(7) >= 998
            out.texts.append(c)
        }
        out.texts = OpenLibrary.stable(out.texts) { $0.wholeChapter ? 1 : 0 }
        let quoting = """
            r.book=? AND r.start<=? AND r.finish>=? AND r.finish-r.start<1000 AND r.sermon NOT IN
            (SELECT sermon FROM sermon_texts WHERE book=? AND start<=? AND finish>=?)
            """
        let args: [Any?] = [book, last, first, book, last, first]
        db.query("SELECT COUNT(DISTINCT r.sermon) FROM sermon_refs r WHERE \(quoting)", args) { out.quotingTotal = $0.int(0) }
        db.query("""
            SELECT \(Self.columns),MIN(r.para),r.start,r.finish,COUNT(*) AS n FROM sermon_refs r JOIN sermons s ON s.id=r.sermon
            WHERE \(quoting) GROUP BY r.sermon ORDER BY n DESC, s.title LIMIT ?
            """, args + [quotingLimit]) { r in
            var c = Self.card(r)
            c.at = r.int(7)
            c.on = OpenLibrary.label(book, r.int(8), r.int(9))
            out.quoting.append(c)
        }
        return out
    }

    /// The sermons on the verses (the Sermons tab's count).
    func count(book: String, chapter: Int, start: Int, end: Int) -> Int {
        var n = 0
        db?.query("SELECT COUNT(DISTINCT sermon) FROM sermon_texts WHERE book=? AND start<=? AND finish>=?",
                  [book, OpenLibrary.position(chapter, end), OpenLibrary.position(chapter, start)]) { n = $0.int(0) }
        return n
    }

    // MARK: Search › Sermons

    func count(matching match: String) -> Int {
        var total = 0
        db?.query("SELECT COUNT(*) FROM sermons_fts WHERE sermons_fts MATCH ?", [match]) { total = $0.int(0) }
        return total
    }

    func cards(matching match: String, limit: Int) -> [(card: Sermons.Card, blocks: [Sermons.Block])] {
        var found: [(card: Sermons.Card, blocks: [Sermons.Block])] = []
        db?.query("""
            SELECT \(Self.columns),s.body FROM sermons_fts f JOIN sermons s ON s.id=f.rowid WHERE sermons_fts MATCH ?
            ORDER BY bm25(sermons_fts, 10.0, 1.0) LIMIT ?
            """, [match, limit]) { r in found.append((Self.card(r), Sermons.blocks(r.blob(7)))) }
        return found
    }

    /// The sermons holding a search's words, closest first (`SermonSearch.climb`), each opening at
    /// its paragraph in its own sermon tab.
    func hits(_ typed: String, most: Int = SermonSearch.most) -> SermonSearch.Found {
        SermonSearch.climb(typed, most: most, count: { self.count(matching: $0) }, run: { rung, room, seen in
            self.cards(matching: rung.match, limit: room + seen.count).compactMap { card, blocks -> SermonSearch.Hit? in
                if seen.contains(where: { if case .sermonIndex(card.id, _) = $0 { true } else { false } }) { return nil }
                let passage = SermonSearch.closest(in: blocks.map(\.plain), to: typed)
                return SermonSearch.Hit(place: .sermonIndex(id: card.id, block: passage?.paragraph), closeness: rung.closeness, source: Self.name,
                                        title: card.title, line: [Self.name, card.preacher].joined(separator: " · "), excerpt: passage?.excerpt ?? "")
            }
        })
    }
}

extension Sermons {
    /// The reader book a sermon id belongs to: SermonIndex's for its fixed ids, else Spurgeon's.
    static func book(of id: Int) -> Reading.BookID { SermonIndex.holds(id) ? SermonIndex.book : ReadingShelf.spurgeon }

    /// The page a sermon id names, in the file that holds it.
    static func page(of id: Int) -> Reading.PageID {
        let book = book(of: id)
        return Reading.PageID(book: book, key: book.id, number: id)
    }

    /// The From name of a sermon source's reader book ("Spurgeon’s sermons", "SermonIndex").
    static func sourceName(_ book: Reading.BookID) -> String { book == SermonIndex.book ? SermonIndex.name : SermonItems.spurgeon }
}
