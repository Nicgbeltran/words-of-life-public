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

    /// Lane Everything blurbs: each work's first place carries a few lines of it, the paragraph
    /// citing the verses, never a paragraph that only prints the verse again; its other places stay
    /// title lines; a writer's first comment stands for him. Made-up words throughout, the verse's too.
    func testEachWorksFirstPlaceHasAFewLinesOfIt() throws {
        let verse = "Made-up promise: every trial turns toward good for those who love."
        func body(_ blocks: [(String, String)]) throws -> String {
            let json = "[" + blocks.map { #"{"t":"\#($0.0)","s":["\#($0.1)"]}"# }.joined(separator: ",") + "]"
            return "X'" + (try SermonsTests.zlib(json)).map { String(format: "%02X", $0) }.joined() + "'"
        }
        let reformer = "The reformer answers that the promise holds in every trial, and he says why at length."
        let works = "The writer of works says the trial is a school. It teaches patience."
        let exposition = "His made-up note on the promise itself: the trial is the tool and the good is the work."
        let bishop = "The bishop calls the promise a pillow for the weary. He says more after it."
        let long = "Day twelve: the promise holds when the day is dark. " + String(repeating: "It goes on in the same made-up way. ", count: 25)
        try make("books.sqlite3", """
            UPDATE sections SET body=\(try body([("h", "Chapter 24"), ("p", "First words."), ("p", "Second words here."), ("p", verse),
                                                 ("p", reformer)])) WHERE id=2;
            UPDATE sections SET body=\(try body([("p", "Opening words."), ("p", works)])) WHERE id=5;
            UPDATE sections SET body=\(try body([("p", "The bishop's own section, with words of its own.")])) WHERE id=6;
            UPDATE sections SET body=\(try body([("p", "A paragraph about something else entirely, where a footnote hangs.")])) WHERE id=5;
            INSERT INTO sections(id,book,ord,parent,depth,title,body,words,children)
              VALUES(7,'early-church-fathers',4,4,2,'On More Made-up Things',\(try body([("p", "Its opening."), ("p", works)])),5,0);
            INSERT INTO section_refs VALUES(7,'Romans',8028,8028,1,0);
            INSERT INTO section_writers VALUES(7,'A Writer of Works');
            """)
        try make("library.sqlite3", """
            UPDATE father_comments SET text='\(bishop)' WHERE id=1;
            UPDATE father_comments SET text='A second comment of his, which comes after the first.' WHERE id=2;
            UPDATE father_comments SET text='The early writer says the trial is short and the good is long.' WHERE id=3;
            UPDATE creed_items SET text='Everything here is made up, from the first word to the last.';
            UPDATE articles SET text='Providence is made up here. The writers cite Rom. 8:28 for the whole of it, and more besides. Then it goes on.' WHERE id=1;
            INSERT INTO articles VALUES(3,'vine','k3','Made-up Purpose','A-1 Noun Strongs 1013: boulema "a made-up will," occurs in Acts 27:43, in the best mss. (some have another), AV, "will." See WILL. A-2 Noun Strongs 4286: prothesis "a made-up setting forth," is used of the purposes of God, Rom. 8:28; 9:11. See MORE.',2);
            INSERT INTO article_refs VALUES(3,'Romans',8028,8028,0);
            """)
        try make("vault.sqlite3", """
            UPDATE refs SET excerpt='\(long)' WHERE doc=1;
            UPDATE refs SET excerpt='Day forty, a second place, which keeps its title line only.' WHERE doc=2;
            """)
        try make("sermons.sqlite3", """
            CREATE TABLE sermons(id INTEGER PRIMARY KEY, number INTEGER, suffix TEXT NOT NULL, volume INTEGER NOT NULL,
              title TEXT NOT NULL, preached TEXT, published TEXT, occasion TEXT NOT NULL, place TEXT, quote TEXT NOT NULL,
              texts TEXT NOT NULL, body BLOB NOT NULL, words INTEGER NOT NULL);
            CREATE TABLE sermon_texts(sermon INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL);
            CREATE TABLE sermon_refs(sermon INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
              para INTEGER NOT NULL);
            CREATE TABLE expositions(id INTEGER PRIMARY KEY, sermon INTEGER NOT NULL, para INTEGER NOT NULL, label TEXT NOT NULL);
            CREATE TABLE exposition_notes(exposition INTEGER NOT NULL, book TEXT NOT NULL, chapter INTEGER NOT NULL,
              verse INTEGER NOT NULL, last INTEGER NOT NULL, para INTEGER NOT NULL, text TEXT NOT NULL);
            INSERT INTO sermons VALUES(1,10,'',1,'On the Promise','1860-01-01',NULL,'','','\(verse)','Romans 8:28',
              \(try body([("p", verse), ("p", "The preacher opens with a storm at sea. Then he comes to the text.")])),100),
              (2,11,'',1,'In Passing','1861-01-01',NULL,'','','Another text','Psalm 1:1',
              \(try body([("p", "Its own text first."), ("p", "A citing paragraph: the promise quoted in passing, with more said.")])),100),
              (3,12,'',1,'An Evening Reading','1862-01-01',NULL,'','','Another text','Psalm 2:1',
              \(try body([("p", "Its sermon's last words."), ("p", "The reading begins at a made-up earlier verse, far from the promise."),
                          ("p", "A made-up note on the verses before it."), ("p", exposition)])),100);
            INSERT INTO sermon_texts VALUES(1,'Romans',8028,8028),(2,'Psalms',1001,1001),(3,'Psalms',2001,2001);
            INSERT INTO sermon_refs VALUES(2,'Romans',8028,8028,1);
            INSERT INTO expositions VALUES(1,3,1,'Romans 8:19–30');
            INSERT INTO exposition_notes VALUES(1,'Romans',8,19,25,1,'x'),(1,'Romans',8,26,30,2,'x'),(1,'Romans',8,28,28,3,'x');
            """)
        var s = sources()
        s.words = OpenLibrary.words(in: [verse])
        let groups = Citations.gather(book: "Romans", chapter: 8, start: 28, end: 28, from: s)
        func group(_ id: String) throws -> Citations.Group { try XCTUnwrap(groups.first { $0.id == id }, id) }

        // The books: the vault's paragraph cut to whole sentences; the classic book's citing
        // paragraph, the one before it that only prints the verse passed over.
        let books = try group("books")
        let day = books.entries[0].items[0].blurb
        XCTAssertTrue(day.hasPrefix("Day twelve: the promise holds when the day is dark."), day)
        XCTAssertLessThanOrEqual(day.count, Citations.blurbAbout * 2 + 1, "a few lines, never the whole paragraph")
        XCTAssertLessThan(day.count, long.count)
        XCTAssertEqual(books.entries[0].items[1].blurb, "", "only a work's first place has its few lines")
        XCTAssertEqual(books.entries[1].items[0].blurb, reformer)

        // The fathers: a writer with comments, his first; a writer with only his works, the citing
        // paragraph of the first place citing the verses in its text (a footnote's place has none:
        // the paragraph a note hangs on may be about something else); one blurb a writer.
        let fathers = try group("fathers")
        XCTAssertEqual(fathers.entries.map(\.name), ["An Early Writer", "A Made-up Bishop", "A Writer of Works"])
        XCTAssertEqual(fathers.entries[0].blurb, "The early writer says the trial is short and the good is long.")
        XCTAssertEqual(fathers.entries[1].blurb, bishop)
        XCTAssertEqual(fathers.entries[1].items.map(\.blurb), [""], "his comment stands for him; his works stay title lines")
        XCTAssertEqual(fathers.entries[2].blurb, "")
        XCTAssertEqual(fathers.entries[2].items.map(\.inNote), [true, false])
        XCTAssertNil(fathers.entries[2].items[0].lines)
        XCTAssertEqual(fathers.entries[2].items.map(\.blurb), ["", works])

        // Sermons: one preached on the verse from its opening after the text; one citing it, its paragraph.
        let sermons = try group("sermons")
        let on = try XCTUnwrap(sermons.entries.first { $0.id == "sermons-on" })
        XCTAssertEqual(on.items[0].blurb, "The preacher opens with a storm at sea. Then he comes to the text.")
        let citing = try XCTUnwrap(sermons.entries.first { $0.id == "sermons-citing" })
        XCTAssertEqual(citing.items[0].blurb, "A citing paragraph: the promise quoted in passing, with more said.")
        // An exposition: his note on the verse itself (nearest it), not his reading's opening, and it opens there.
        let expositions = try XCTUnwrap(sermons.entries.first { $0.id == "sermons-expositions" })
        XCTAssertEqual(expositions.items[0].blurb, exposition)
        XCTAssertEqual(expositions.items[0].open, .page(.sermon(3, at: 3)))

        // A confession's article; a dictionary's sentences around the reference; topics keep their headings.
        XCTAssertEqual(try group("confessions").entries[0].items[0].blurb, "Everything here is made up, from the first word to the last.")
        let isbe = try XCTUnwrap(try group("dictionary").entries.first { $0.id == "dictionary-isbe" })
        XCTAssertTrue(isbe.items[0].blurb.hasPrefix("The writers cite Rom. 8:28 for the whole of it"), isbe.items[0].blurb)
        // Vine's: from the sentence citing it (the last full stop before it, not the first), its labels out.
        let vine = try XCTUnwrap(try group("dictionary").entries.first { $0.id == "dictionary-vine" }).items[0].blurb
        XCTAssertTrue(vine.hasPrefix("…prothesis \"a made-up setting forth,\" is used of the purposes of God, Rom. 8:28"), vine)
        XCTAssertFalse(vine.contains("Strongs"), vine)
        XCTAssertTrue(try group("topics").entries.allSatisfy { $0.blurb.isEmpty && $0.items.allSatisfy(\.blurb.isEmpty) })

        // No blurb is ever the verse again.
        for g in groups { for e in g.entries {
            for text in [e.blurb] + e.items.map(\.blurb) where !text.isEmpty {
                XCTAssertFalse(Citations.onlyTheVerse(text, s.words), "\(e.name): \(text)")
            }
        } }
    }

    /// Only the works a group shows first are read while gathering (5, the fathers 8); the rest
    /// get theirs when the group is shown whole, read on a worker, by their first place's id.
    func testOnlyTheWorksShownFirstAreReadWhileGathering() async throws {
        func body(_ text: String) throws -> String {
            "X'" + (try SermonsTests.zlib(#"[{"t":"p","s":["\#(text)"]}]"#)).map { String(format: "%02X", $0) }.joined() + "'"
        }
        var more = ""
        for n in 1...6 {
            more += """
                INSERT INTO books VALUES('more-\(n)','Made-up Book \(n)','Writer \(n)','1700','Theology','PD',\(n + 1),1,10,1);
                INSERT INTO sections(id,book,ord,parent,depth,title,body,words,children)
                  VALUES(\(100 + n),'more-\(n)',0,NULL,0,'Part \(n)',\(try body("Book \(n) says the promise holds in a made-up way.")),5,0);
                INSERT INTO section_refs VALUES(\(100 + n),'Romans',8028,8028,0,0);

                """
        }
        try make("books.sqlite3", more)
        let s = sources()
        let groups = Citations.gather(book: "Romans", chapter: 8, start: 28, end: 28, from: s)
        let books = try XCTUnwrap(groups.first { $0.id == "books" })
        XCTAssertGreaterThan(books.entries.count, Citations.shownFirst("books"))
        let first = Set(Citations.firstShown(books).map(\.id))
        XCTAssertEqual(first.count, 5)
        let rest = books.entries.filter { !first.contains($0.id) }
        XCTAssertTrue(rest.allSatisfy { $0.items[0].blurb.isEmpty && $0.items[0].lines != nil }, "the rest wait, knowing where theirs are")
        // The made-up books with text that are shown first have theirs already (the fixture's
        // Institutes section has no text here).
        let shownWithText = books.entries.filter { first.contains($0.id) && $0.id.hasPrefix("book-more-") }
        XCTAssertFalse(shownWithText.isEmpty)
        for e in shownWithText { XCTAssertFalse(e.items[0].blurb.isEmpty, e.name) }

        let later = await Citations.linesLater(books.entries, library: s.library, words: s.words, folder: folder)
        XCTAssertEqual(Set(later.keys), Set(rest.map { $0.items[0].id }), "only the ones still without lines are read")
        XCTAssertFalse(rest.isEmpty)
        for e in rest {
            XCTAssertTrue(later[e.items[0].id]?.hasSuffix("says the promise holds in a made-up way.") == true, e.name)
        }
    }

    func testAParagraphThatOnlyPrintsTheVerseIsPassedOver() {
        let words = OpenLibrary.words(in: ["Made-up promise: every trial turns toward good for those who love."])
        // Another translation's wording of it, and its reference, still only the verse.
        XCTAssertTrue(Citations.onlyTheVerse("Romans 8:28. Every made-up trial turns toward good, for them who love.", words))
        XCTAssertFalse(Citations.onlyTheVerse("The promise is for those who love, he says, and it is no small comfort in a long trial of years.", words))
        XCTAssertEqual(Citations.blurb(["Every made-up trial turns toward good for those who love.", "What the made-up writer says of it."], verseWords: words),
                       "What the made-up writer says of it.")
        XCTAssertEqual(Citations.blurb(["Too short."], verseWords: words), "", "a stub isn't a few lines")
        // A comment opening by quoting the verse, whole or in part, in another wording: its few
        // lines are what it says of it.
        XCTAssertEqual(Citations.blurb(["\"Every made-up trial turns toward good for them who love.\" The writer then tells of a long winter and what it taught him."],
                                       verseWords: words),
                       "The writer then tells of a long winter and what it taught him.")
        XCTAssertEqual(Citations.blurb(["Every trial turns toward good. For those who love. Here the made-up writer stops to say why the promise is for them."],
                                       verseWords: words),
                       "Here the made-up writer stops to say why the promise is for them.")
        // A comment on the verses about it opening with the next one: passed over by the words around.
        let next = OpenLibrary.words(in: ["Made-up chain: those he chose he also shaped to the likeness of the son."])
        XCTAssertEqual(Citations.blurb(["Those he chose he also shaped to the likeness of the son. The made-up writer calls this the golden chain of the whole letter."],
                                       verseWords: words, around: next),
                       "The made-up writer calls this the golden chain of the whole letter.")
        // The verse in an older wording is the verse.
        XCTAssertTrue(Citations.onlyTheVerse("Those he did choose he also did shape to the likenesse of the son.", next))
        // Not prose: the vault's line for a bare link in a list, a reference alone.
        XCTAssertEqual(Citations.blurb(["Romans 8:28–30 — listed under “Scripture referenced”"], verseWords: words), "")
        XCTAssertEqual(Citations.blurb(["Romans 8:28; 8:31–39, Ephesians 1:11"], verseWords: words), "")
        // A paragraph a page break began mid-sentence.
        XCTAssertEqual(Citations.blurb(["will not be given unless the made-up seeker asks. Then it is given."], verseWords: words),
                       "…will not be given unless the made-up seeker asks. Then it is given.")
        // Nothing but the passage again, in two sentences: no few lines from it.
        XCTAssertEqual(Citations.blurb(["Every made-up trial turns toward good for those who love. Those he chose he also shaped to the likeness of the son."],
                                       verseWords: words, around: next), "")
        // Vine's labels, with a letter or without, one part of speech or two.
        XCTAssertEqual(OpenLibrary.withoutLabels("See WILL. A-2 Noun Strongs 4286: prothesis, Rom. 8:28; 9:11 B-1 Noun and Verb Strongs 12: x. 1 Strongs 2064: erchomai"),
                       "See WILL. prothesis, Rom. 8:28; 9:11 x. erchomai")
        // Nothing past the verse but a stub: the paragraph as it is.
        XCTAssertEqual(Citations.pastTheVerse("Every made-up trial turns toward good for those who love. Amen.", words),
                       "Every made-up trial turns toward good for those who love. Amen.")
    }

    /// Lane Everything blurbs' speed proof, on the real reference files when TEST_RUNNER_WOL_TIMING_REFERENCE
    /// names their folder (skipped otherwise): Romans 8:28 gathered with and without each work's few
    /// lines, the median of five. It prints times and counts only, never a word of any work.
    func testRomans828GatheredWithAndWithoutBlurbsTimed() throws {
        guard let path = ProcessInfo.processInfo.environment["WOL_TIMING_REFERENCE"] else { throw XCTSkip("needs WOL_TIMING_REFERENCE") }
        let real = URL(fileURLWithPath: path)
        let library = OpenLibrary(folder: real)
        let commentaries = library.commentaries(book: "Romans", chapter: 8, start: 28, end: 28)
            + [Sermons(folder: real).commentary(book: "Romans", chapter: 8, start: 28, end: 28)].compactMap { $0 }
        func timed(_ blurbs: Bool) -> (ms: Int, works: Int) {
            var times: [Double] = [], works = 0
            for _ in 0..<5 {
                var s = Citations.Sources(library: library, sermons: Sermons(folder: real), vault: VaultData(folder: real),
                                          books: Books(folder: real), commentaries: commentaries)
                s.blurbs = blurbs
                let began = Date()
                let groups = Citations.gather(book: "Romans", chapter: 8, start: 28, end: 28, from: s)
                times.append(Date().timeIntervalSince(began))
                works = groups.flatMap(\.entries).filter { !$0.blurb.isEmpty || !($0.items.first?.blurb ?? "").isEmpty }.count
            }
            return (Int(times.sorted()[2] * 1000), works)
        }
        let without = timed(false), with = timed(true)
        // And the rest of every group, as All N reads them later.
        var s = Citations.Sources(library: library, sermons: Sermons(folder: real), vault: VaultData(folder: real),
                                  books: Books(folder: real), commentaries: commentaries)
        s.blurbs = true
        let groups = Citations.gather(book: "Romans", chapter: 8, start: 28, end: 28, from: s)
        var allLater: [Double] = []
        for _ in 0..<3 {
            let began = Date()
            for g in groups {
                let rest = g.entries.filter { e in !Citations.firstShown(g).contains { $0.id == e.id } }
                _ = rest.map { Citations.withLines($0, library, s.sermons, s.books, s.words) }
            }
            allLater.append(Date().timeIntervalSince(began))
        }
        // The commentaries' lines alone (lane Everything commentary card): every one read as it gathers.
        let place = VersePlace(book: "Romans", chapter: 8, start: 28, end: 28)
        var lineTimes: [Double] = [], lines = 0
        for _ in 0..<5 {
            let began = Date()
            lines = EveryWork.items(commentaries, place: place, groups: [:]).filter { $0.tier != .earlier }
                .map { Citations.commentaryLine($0, place: place, library: library) }.filter { !$0.isEmpty }.count
            lineTimes.append(Date().timeIntervalSince(began))
        }
        print("BLURB TIMING Romans 8:28: without \(without.ms) ms, with \(with.ms) ms; \(with.works) works with a few lines;"
              + " the rest of every group \(Int(allLater.sorted()[1] * 1000)) ms;"
              + " every commentary's line (\(lines), read later on a worker for All N) \(String(format: "%.1f", lineTimes.sorted()[2] * 1000)) ms")
        XCTAssertEqual(without.works, 0)
    }

    /// Lane Everything commentary card: each commentary in Everything has At a glance's line, the
    /// part of its note on the verse (a passage's note cut to it), and none for a work with only an
    /// earlier note. Made-up works and words.
    @MainActor
    func testEachCommentaryHasAtAGlancesLine() throws {
        let passageText = "26. The made-up writer on the groaning first, at some length here. 28. On the promise the made-up writer says the trial serves the good. 29. Then the chain."
        let passage = OpenLibrary.Commentary(source: .init(id: "made-up-passage", name: "A Made-up Commentary on Passages", short: "Passages", licence: "PD"),
                                             comments: [.init(verse: 26, last: 30, text: passageText)])
        // Its note on the three verses comes first in the file; the line is its note on the verse, as At a glance picks.
        let plain = OpenLibrary.Commentary(source: .init(id: "made-up-plain", name: "A Plain Made-up Commentary", short: "Plain", licence: "PD"),
                                           comments: [.init(verse: 27, last: 29, text: "A made-up note on the three verses together, first in the file."),
                                                      .init(verse: 28, last: 28, text: "The plain made-up note says the promise holds for those who love.")])
        let before = OpenLibrary.Commentary(source: .init(id: "made-up-before", name: "Only Earlier", short: "Before", licence: "PD"),
                                            comments: [.init(verse: 20, last: 20, text: "An earlier made-up note.", earlier: true)])
        let s = sources(commentaries: [passage, plain, before])
        let groups = Citations.gather(book: "Romans", chapter: 8, start: 28, end: 28, from: s)
        let commentaries = try XCTUnwrap(groups.first { $0.id == "commentaries" })
        XCTAssertEqual(commentaries.entries.map(\.short), ["Passages", "Plain"])
        let line = commentaries.entries[0].blurb
        XCTAssertTrue(line.hasPrefix("On the promise the made-up writer says the trial serves the good."), line)
        XCTAssertEqual(commentaries.entries[1].blurb, "The plain made-up note says the promise holds for those who love.")
        XCTAssertEqual(commentaries.entries[1].count, 2)
        // The same line At a glance's card draws for each work (its memo, on the main thread).
        let place = VersePlace(book: "Romans", chapter: 8, start: 28, end: 28)
        let cards = EveryWork.items([passage, plain, before], place: place, groups: [:]).filter { $0.tier != .earlier }
        XCTAssertEqual(cards.count, 2)
        for item in cards {
            let glance = item.line(place: place) {
                PrintedVerseMemo.shared.opening(source: item.id, book: "Romans", chapter: 8, verse: $0.verse, last: $0.last, text: $0.text, library: s.library)
            }
            XCTAssertEqual(commentaries.entries.first { Citations.commentaryID($0) == item.id }?.blurb, glance, item.id)
        }
    }

    /// His works first, in his order (his template, then his recent picks: `leading`), then the
    /// library's; the first five shown, a work shown only when picked waiting for All N.
    func testTheCommentariesComeInHisOrder() {
        func entry(_ id: String) -> Citations.Entry { .init(id: "commentary-\(id)", name: id, short: id, count: 1, open: .commentary(id)) }
        let entries = ["a", "b", "sil-translators-notes", "c", "d", "e", "f", "g"].map(entry)
        XCTAssertEqual(Citations.inHisOrder(entries, leading: ["f", "c", "gone"]).map(\.name), ["f", "c", "a", "b", "sil-translators-notes", "d", "e", "g"])
        XCTAssertEqual(Citations.firstCommentaries(entries, leading: ["f", "c"]).map(\.name), ["f", "c", "a", "b", "d"])
        XCTAssertEqual(Citations.firstCommentaries(entries, leading: []).map(\.name), ["a", "b", "c", "d", "e"])
        XCTAssertEqual(Citations.firstCommentaries(entries, leading: ["sil-translators-notes"]).map(\.name).first, "sil-translators-notes", "picked, it leads")
        XCTAssertEqual(Citations.firstCommentaries(Array(entries.prefix(3)), leading: []).map(\.name), ["a", "b"])
    }

    /// Only the five shown first have their lines read as it gathers (every one's took 110 ms on
    /// Romans 8:28); the rest are asked for when he shows them all, and put in their places.
    @MainActor
    func testOnlyHisFirstFiveAreReadAsItGathers() throws {
        let ids = ["a", "b", "sil-translators-notes", "c", "d", "e", "f", "g"]
        let works = ids.map { id in
            OpenLibrary.Commentary(source: .init(id: id, name: "Made-up \(id)", short: id, licence: "PD"),
                                   comments: [.init(verse: 28, last: 28, text: "The made-up \(id) note on the promise.")])
        }
        var s = sources(commentaries: works)
        s.leading = ["g", "sil-translators-notes"]
        let group = try XCTUnwrap(Citations.gather(book: "Romans", chapter: 8, start: 28, end: 28, from: s).first { $0.id == "commentaries" })
        XCTAssertEqual(group.entries.filter { !$0.blurb.isEmpty }.map(\.name), ["Made-up a", "Made-up b", "Made-up sil-translators-notes", "Made-up c", "Made-up g"])
        XCTAssertEqual(Citations.linesToRead([group], whole: [], open: [], leading: s.leading, read: [:]), [], "his first five are read")
        XCTAssertEqual(Citations.linesToRead([group], whole: [], open: [], leading: ["f"], read: [:]), ["f", "d"], "his order changed: f leads, d moves into the five")
        let rest = Citations.linesToRead([group], whole: [], open: ["commentaries"], leading: s.leading, read: [:])
        XCTAssertEqual(rest, ["d", "e", "f"])
        let found = Citations.commentaryLines(Set(rest), place: VersePlace(book: "Romans", chapter: 8, start: 28, end: 28),
                                              commentaries: works, library: s.library)
        let whole = try XCTUnwrap(Citations.with(commentaries: found, [group]).first)
        XCTAssertTrue(whole.entries.allSatisfy { !$0.blurb.isEmpty })
        XCTAssertEqual(whole.entries.first { $0.name == "Made-up e" }?.blurb, "The made-up e note on the promise.")
        XCTAssertEqual(Citations.linesToRead([whole], whole: ["commentaries"], open: [], leading: s.leading, read: found), [])
    }

    func testNothingOnAVerse() {
        XCTAssertTrue(Citations.gather(book: "Genesis", chapter: 50, start: 1, end: 1, from: sources()).isEmpty)
        let none = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
        let missing = Citations.Sources(library: OpenLibrary(folder: none), sermons: Sermons(folder: none), vault: VaultData(folder: none),
                                        books: Books(folder: none), commentaries: [])
        XCTAssertTrue(Citations.gather(book: "Romans", chapter: 8, start: 28, end: 28, from: missing).isEmpty)
    }
}
