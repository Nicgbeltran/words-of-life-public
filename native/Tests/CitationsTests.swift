import SQLite3
import XCTest

/// The Everything tab's gathering (Citations.swift), against small made-up databases in the
/// layouts server/library.py, server/books.py and server/vault.py write; none of it is any work's text.
final class CitationsTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-citations-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try make("library.sqlite3", """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE fathers(name TEXT PRIMARY KEY, year INTEGER, category TEXT, wiki TEXT);
            CREATE TABLE father_comments(id INTEGER PRIMARY KEY, father TEXT, book TEXT, start INTEGER, finish INTEGER,
              year INTEGER, text TEXT, title TEXT, url TEXT, note TEXT);
            CREATE TABLE articles(id INTEGER PRIMARY KEY, source TEXT, key TEXT, title TEXT, text TEXT, refs INTEGER);
            CREATE TABLE article_refs(article INTEGER, book TEXT, start INTEGER, finish INTEGER, main INTEGER DEFAULT 0);
            CREATE TABLE topics(id INTEGER PRIMARY KEY, source TEXT, name TEXT, refs INTEGER);
            CREATE TABLE topic_refs(topic INTEGER, ord INTEGER, heading TEXT, level INTEGER, book TEXT, start INTEGER, finish INTEGER);
            CREATE TABLE creeds(id TEXT PRIMARY KEY, title TEXT, year TEXT, format TEXT, authors TEXT, items INTEGER);
            CREATE TABLE creed_items(creed TEXT, ord INTEGER, label TEXT, title TEXT, question TEXT, text TEXT, PRIMARY KEY(creed, ord));
            CREATE TABLE creed_proofs(creed TEXT, item INTEGER, book TEXT, start INTEGER, finish INTEGER);
            INSERT INTO fathers VALUES('A Made-up Bishop',350,'',''),('An Early Writer',180,'',''),('A Writer of Works',400,'','');
            INSERT INTO father_comments VALUES(1,'A Made-up Bishop','Romans',8028,8028,350,'Made up.','','',''),
              (2,'A Made-up Bishop','Romans',8028,8030,350,'Made up again.','','',''),(3,'An Early Writer','Romans',8028,8028,180,'Early.','','','');
            INSERT INTO articles VALUES(1,'isbe','k','Made-up Providence','Text.',3),(2,'easton','k2','Made-up Calling','Text.',2);
            INSERT INTO article_refs VALUES(1,'Romans',8028,8028,0),(2,'Romans',8028,8028,0);
            INSERT INTO topics VALUES(1,'nave','Made-up Providence',10),(2,'nave','Made-up Love',4),(3,'manser','Made-up Theme',20);
            INSERT INTO topic_refs VALUES(1,0,'',0,'Romans',8028,8028),(2,0,'',0,'Romans',8028,8028),(3,0,'',0,'Romans',8028,8028);
            INSERT INTO creeds VALUES('made-up-catechism','A Made-up Catechism','1600','catechism','',1);
            INSERT INTO creed_items VALUES('made-up-catechism',3,'Q. 3','','What is made up?','All of it.');
            INSERT INTO creed_proofs VALUES('made-up-catechism',3,'Romans',8028,8028);
            """)
        try make("books.sqlite3", """
            CREATE TABLE books(id TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL, written TEXT NOT NULL,
              grp TEXT NOT NULL, licence TEXT NOT NULL, ord INTEGER NOT NULL, sections INTEGER NOT NULL, words INTEGER NOT NULL,
              refs INTEGER NOT NULL);
            CREATE TABLE sections(id INTEGER PRIMARY KEY, book TEXT NOT NULL, ord INTEGER NOT NULL, parent INTEGER,
              depth INTEGER NOT NULL, title TEXT NOT NULL, body BLOB, words INTEGER NOT NULL, children INTEGER NOT NULL);
            CREATE TABLE section_refs(section INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
              para INTEGER NOT NULL, note INTEGER NOT NULL);
            CREATE TABLE section_writers(section INTEGER PRIMARY KEY, writer TEXT NOT NULL);
            INSERT INTO books VALUES('made-up','A Made-up Institutes','A Reformer','1559','Theology','PD',0,2,10,1),
              ('early-church-fathers','The Early Church Fathers','Many','1885','History and the fathers','PD',1,3,10,2);
            INSERT INTO sections(id,book,ord,parent,depth,title,body,words,children) VALUES
              (1,'made-up',0,NULL,0,'Book III',NULL,0,1),(2,'made-up',1,1,1,'Chapter 24',NULL,5,0),
              (3,'early-church-fathers',0,NULL,0,'A Made-up Volume',NULL,0,1),(4,'early-church-fathers',1,3,1,'A Writer of Works',NULL,0,1),
              (5,'early-church-fathers',2,4,2,'On Made-up Things',NULL,5,0),(6,'early-church-fathers',3,3,1,'A Made-up Bishop',NULL,5,0);
            INSERT INTO section_refs VALUES(2,'Romans',8028,8028,3,0),(5,'Romans',8028,8028,1,1),(6,'Romans',8028,8028,0,0);
            INSERT INTO section_writers VALUES(4,'A Writer of Works'),(5,'A Writer of Works'),(6,'A Made-up Bishop');
            """)
        try make("vault.sqlite3", """
            CREATE TABLE documents(id INTEGER PRIMARY KEY, path TEXT UNIQUE NOT NULL, kind TEXT NOT NULL, grp TEXT NOT NULL,
              collection TEXT NOT NULL, title TEXT NOT NULL, author TEXT, date TEXT, url TEXT, duration TEXT,
              topics TEXT NOT NULL DEFAULT '[]', body TEXT NOT NULL, plain TEXT NOT NULL, words INTEGER NOT NULL, ord INTEGER NOT NULL);
            CREATE TABLE refs(doc INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
              label TEXT NOT NULL, at INTEGER, excerpt TEXT NOT NULL);
            INSERT INTO documents VALUES(1,'a.md','book','book','A Made-up Devotional','Day 12',NULL,NULL,NULL,NULL,'[]','x','x',1,0),
              (2,'b.md','book','book','A Made-up Devotional','Day 40',NULL,NULL,NULL,NULL,'[]','x','x',1,1),
              (3,'c.md','sermon','sermon','A Made-up Chapel','A sermon','','2026-01-04',NULL,NULL,'[]','x','x',1,2);
            INSERT INTO refs VALUES(1,'Romans',8028,8028,'Romans 8:28',NULL,''),(2,'Romans',8026,8030,'Romans 8:26–30',NULL,''),
              (3,'Romans',8001,8999,'Romans 8',120,'');
            """)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func make(_ name: String, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: name).path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    private func sources(commentaries: [OpenLibrary.Commentary] = []) -> Citations.Sources {
        Citations.Sources(library: OpenLibrary(folder: folder), sermons: Sermons(folder: folder), vault: VaultData(folder: folder),
                          books: Books(folder: folder), commentaries: commentaries)
    }

    func testEverythingOnAVerse() throws {
        let henry = OpenLibrary.Commentary(source: .init(id: "henry", name: "Made-up Henry", short: "Henry", licence: "PD"),
                                           comments: [.init(verse: 28, last: 28, text: "Made up.")])
        let silent = OpenLibrary.Commentary(source: .init(id: "silent", name: "Says nothing here", short: "Silent", licence: "PD"), comments: [])
        let groups = Citations.gather(book: "Romans", chapter: 8, start: 28, end: 28, from: sources(commentaries: [henry, silent]))
        // Lane reshelving: the kinds as the Library has them. No writing of his own here (no Mine);
        // the books, his vault's and the classic books; the fathers, the commentaries; the sermons
        // (his vault's, though there's no Spurgeon database); the confessions, dictionaries, topics.
        XCTAssertEqual(groups.map(\.id), ["books", "fathers", "commentaries", "sermons", "confessions", "dictionary", "topics"])

        // His vault's book joins the books; the Fathers are listed by writer, not as a classic book.
        let books = groups[0]
        XCTAssertEqual(books.name, "Books")
        XCTAssertEqual(books.entries.map(\.name), ["A Made-up Devotional", "A Made-up Institutes"])
        XCTAssertEqual(books.entries[0].items.map(\.title), ["Day 12", "Day 40"])
        XCTAssertEqual(books.entries[0].items[0].open, .vault(VaultData.Opening(id: 1, at: nil)))
        XCTAssertEqual(books.entries[1].items.map(\.detail), ["Book III"])
        XCTAssertEqual(books.entries[1].items[0].open, .page(.book("made-up", section: 2, at: 3)))
        XCTAssertEqual(groups[3].entries.map(\.name), ["A Made-up Chapel"], "his vault's sermons are sermons")

        // Writers oldest first; a writer's comments and his works counted together.
        let fathers = groups[1]
        XCTAssertEqual(fathers.entries.map(\.name), ["An Early Writer", "A Made-up Bishop", "A Writer of Works"])
        XCTAssertEqual(fathers.entries.map(\.count), [1, 3, 1])
        XCTAssertEqual(fathers.entries[1].byline, "AD 350 · 2 comments on the verses · cited in 1 place in his works")
        XCTAssertEqual(fathers.entries[1].open, .fathers("A Made-up Bishop"))
        XCTAssertEqual(fathers.entries[2].byline, "AD 400 · cited in 1 place in his works")  // dated from library.sqlite3's fathers
        XCTAssertEqual(fathers.entries[2].items.map(\.inNote), [true])
        XCTAssertNil(fathers.entries[2].open)

        XCTAssertEqual(groups[2].entries.map(\.short), ["Henry"])  // a commentary with nothing here is left out
        XCTAssertEqual(groups[2].entries[0].open, .commentary("henry"))
        XCTAssertEqual(groups[4].entries.map(\.name), ["A Made-up Catechism"])
        XCTAssertEqual(groups[4].entries[0].items.map(\.title), ["Q. 3 What is made up?"])
        XCTAssertEqual(groups[4].entries[0].items[0].open, .page(.creed("made-up-catechism", item: 3)))
        XCTAssertEqual(Set(groups[5].entries.map(\.id)), ["dictionary-isbe", "dictionary-easton"])
        XCTAssertEqual(groups[6].entries.map(\.count), [2, 1])
        XCTAssertEqual(groups[6].total, 3)
        // Each index by its own name, Manser's too (lane content-wiring).
        XCTAssertEqual(groups[6].entries.map(\.name), ["Nave’s Topical Bible", "Manser’s Dictionary of Bible Themes"])
    }

    func testNothingOnAVerse() {
        XCTAssertTrue(Citations.gather(book: "Genesis", chapter: 50, start: 1, end: 1, from: sources()).isEmpty)
        let none = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
        let missing = Citations.Sources(library: OpenLibrary(folder: none), sermons: Sermons(folder: none), vault: VaultData(folder: none),
                                        books: Books(folder: none), commentaries: [])
        XCTAssertTrue(Citations.gather(book: "Romans", chapter: 8, start: 28, end: 28, from: missing).isEmpty)
    }
}
