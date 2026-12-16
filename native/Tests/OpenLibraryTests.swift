import SQLite3
import XCTest

/// The native reader of the web app's open library (server/library.py writes library.sqlite3),
/// against a small made-up database in the same layout; none of it is any work's text.
final class OpenLibraryTests: XCTestCase {
    var folder: URL!
    var library: OpenLibrary!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        // The tables as server/library.py (and server/septuagint.py) create them.
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE bible(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT, notes TEXT,
              PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
            CREATE TABLE comments(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, last INTEGER, text TEXT);
            CREATE TABLE intros(source TEXT, book TEXT, text TEXT, PRIMARY KEY(source, book));
            CREATE TABLE chapter_intros(source TEXT, book TEXT, chapter INTEGER, text TEXT, PRIMARY KEY(source, book, chapter));
            CREATE TABLE articles(id INTEGER PRIMARY KEY, source TEXT, key TEXT, title TEXT, text TEXT, refs INTEGER);
            CREATE TABLE article_refs(article INTEGER, book TEXT, start INTEGER, finish INTEGER, main INTEGER DEFAULT 0);
            CREATE TABLE daily_light(day TEXT, time TEXT, refs TEXT, PRIMARY KEY(day, time));
            CREATE TABLE fathers(name TEXT PRIMARY KEY, year INTEGER, category TEXT, wiki TEXT);
            CREATE TABLE father_comments(id INTEGER PRIMARY KEY, father TEXT, book TEXT, start INTEGER, finish INTEGER,
              year INTEGER, text TEXT, title TEXT, url TEXT, note TEXT);
            CREATE TABLE topics(id INTEGER PRIMARY KEY, source TEXT, name TEXT, refs INTEGER);
            CREATE TABLE topic_refs(topic INTEGER, ord INTEGER, heading TEXT, level INTEGER, book TEXT, start INTEGER, finish INTEGER);
            CREATE TABLE creeds(id TEXT PRIMARY KEY, title TEXT, year TEXT, format TEXT, authors TEXT, items INTEGER);
            CREATE TABLE creed_items(creed TEXT, ord INTEGER, label TEXT, title TEXT, question TEXT, text TEXT, PRIMARY KEY(creed, ord));
            CREATE TABLE creed_proofs(creed TEXT, item INTEGER, book TEXT, start INTEGER, finish INTEGER);
            CREATE TABLE devotional(source TEXT, day TEXT, time TEXT, title TEXT, quote TEXT, book TEXT, start INTEGER,
              finish INTEGER, text TEXT, PRIMARY KEY(source, day, time));
            CREATE TABLE parallels(grp INTEGER, book TEXT, start INTEGER, finish INTEGER);
            CREATE TABLE senses(strong TEXT, language TEXT, lemma TEXT, ord INTEGER, code TEXT, domains TEXT, definition TEXT,
              glosses TEXT, comments TEXT, refs TEXT, machine INTEGER);
            CREATE TABLE domains(language TEXT, code TEXT, label TEXT, description TEXT, PRIMARY KEY(language, code));
            CREATE TABLE domain_words(language TEXT, code TEXT, strong TEXT, lemma TEXT, gloss TEXT);
            CREATE TABLE lxx(book TEXT, chapter INTEGER, verse INTEGER, greek TEXT, english TEXT, PRIMARY KEY(book, chapter, verse)) WITHOUT ROWID;
            CREATE TABLE lxx_map(book TEXT, chapter INTEGER, verse INTEGER, lxx_book TEXT, lxx_chapter INTEGER, lxx_verse INTEGER, score REAL);
            CREATE TABLE pictures(id INTEGER PRIMARY KEY, source TEXT, title TEXT, image BLOB, ord INTEGER);
            CREATE TABLE picture_refs(picture INTEGER, book TEXT, start INTEGER, finish INTEGER);
            CREATE TABLE hymns(id INTEGER PRIMARY KEY, title TEXT, text TEXT, credits TEXT, copyright TEXT, score BLOB);
            CREATE TABLE hymn_refs(hymn INTEGER, book TEXT, start INTEGER, finish INTEGER);
            INSERT INTO pictures VALUES(1,'dore','Made-up Woodcut',X'0102',0),(2,'abs-maps','Made-up Map',X'03',0),(3,'dore','Another Woodcut',X'04',1);
            INSERT INTO picture_refs VALUES(1,'Romans',8014,8017),(2,'Romans',1000,999999),(3,'Romans',9001,9005);
            INSERT INTO hymns VALUES(1,'Made-up Hymn','1. Made-up first line\n\n2. Second','Words: Made Up','public domain.',X'4749'),
              (2,'Another Hymn','1. Other words',' ','public domain.',NULL);
            INSERT INTO hymn_refs VALUES(1,'Romans',8015,8016),(2,'Psalms',23001,23001);
            INSERT INTO sources VALUES('dore','pictures','Made-up Doré','Doré','Public domain',2,0),('abs-maps','maps','Made-up maps','ABS maps','Public domain',1,0),
              ('open-hymnal','hymns','Made-up Hymnal','Open Hymnal','Free',2,0);
            CREATE TABLE reading_calendar(plan TEXT, day TEXT, readings TEXT, PRIMARY KEY(plan, day));
            INSERT INTO reading_calendar VALUES('mcheyne','10-31','["Example 1","Example 2:1-21"]'),('mcheyne','02-29','[]');
            CREATE TABLE lexicon(source TEXT, strong TEXT, headword TEXT, text TEXT);
            INSERT INTO lexicon VALUES('middle-liddell','G0025','agapao','made-up classical senses'),('dodson','G0025','agapao','v. made up');
            INSERT INTO sources VALUES('middle-liddell','lexicon','Made-up Middle Liddell','Middle Liddell','CC BY-SA 4.0; CrossWire module',1,0),
              ('dodson','lexicon','Made-up Dodson','Dodson','Public domain; CrossWire module',1,1);
            CREATE TABLE article_strongs(article INTEGER, strong TEXT);
            INSERT INTO article_strongs VALUES(3,'G5206');
            CREATE TABLE source_groups(source TEXT PRIMARY KEY, grp TEXT, grp_ord INTEGER);
            INSERT INTO source_groups VALUES('henry','Whole Bible',1),('gill','Whole Bible',1),('tyndale','Study notes',0);
            CREATE TABLE bsb_words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, original_order INTEGER,
              language TEXT, original TEXT, translit TEXT, parsing TEXT, strong TEXT, english TEXT, punct TEXT);

            INSERT INTO sources VALUES('henry','commentary','Made-up Henry','Henry','Public domain',3,1),
              ('gill','commentary','Made-up Gill','Gill','Public domain',2,2),('empty','commentary','Nothing here','None','x',0,3),
              ('tyndale','commentary','Made-up Tyndale','Tyndale','Tyndale House Publishers, made up',0,4),
              ('KJV','translation','Made-up KJV','KJV','Public domain',2,0),
              ('fathers','fathers','Church fathers','Fathers','Made-up fathers licence',4,0),
              ('nave','topics','Made-up Nave','Nave','Public domain',3,0),('torrey','topics','Made-up Torrey','Torrey','Public domain',1,1),
              ('tyndale-profiles','dictionary','Made-up profiles','Tyndale','CC BY-SA',1,-3),('tyndale-themes','dictionary','Made-up themes','Tyndale','CC BY-SA',1,-2),
              ('isbe','dictionary','Made-up ISBE','ISBE','Public domain',2,0),('smith','dictionary','Made-up Smith','Smith','Public domain',1,1),
              ('creeds','creeds','Creeds','Confessions','Made-up creeds licence',3,0),
              ('spurgeon','devotional','Made-up Morning and Evening','Spurgeon','Public domain',2,0),
              ('daily-light','devotional','Made-up Daily Light','Daily Light','Public domain',2,1),
              ('parallels','parallels','Parallels','Parallels','Made-up parallels licence',3,0),
              ('ubs-G','senses','Made-up Greek dictionary','UBS','Made-up UBS licence',2,0),
              ('a-new-kind','sermons','A work added later','Later','Public domain',1,0),
              ('LXX','septuagint','Made-up Brenton','LXX','Public domain',2,0);
            INSERT INTO bsb_words VALUES('John',1,1,1,1,'Greek','en','En','Prep','G1722','In',''),
              ('John',1,1,2,2,'Greek','arche','archē','N-DFS','G0746','[the] beginning',''),
              ('John',1,1,3,4,'Greek','ho','ho','Art-NMS','G3588','vvv',''),
              ('John',1,1,4,5,'Greek','logos','Logos','N-NMS','G3056','Word',','),
              ('John',1,1,5,6,'Greek','ton','ton','Art-AMS','G3588','-',''),
              ('John',1,2,1,1,'Greek','houtos','houtos','DPro-NMS','G3778','He',''),
              ('John',1,3,1,1,'Greek','ho','ho','Art-NMS','G3588','The',''),
              ('Mark',1,1,1,1,'Greek','ho','ho','Art-NMS','G3588','the',''),('Mark',1,1,2,2,'Greek','ho','ho','Art-NMS','G3588','the',''),
              ('Mark',1,1,3,3,'Greek','ho','ho','Art-NMS','G3588','The',''),('Mark',1,1,4,4,'Greek','ho','ho','Art-NMS','G3588','this','');
            INSERT INTO comments VALUES('henry','Romans',8,10,16,'Henry on a section.'),('henry','Romans',8,15,15,'Henry on fifteen.'),
              ('gill','Romans',8,12,12,'Gill on twelve.'),('gill','Romans',8,20,20,'Gill on twenty.');
            INSERT INTO intros VALUES('henry','Romans','Henry introduces Romans.'),('tyndale','Romans','Tyndale introduces Romans.');
            INSERT INTO chapter_intros VALUES('henry','Romans',8,'Henry on the chapter.');
            INSERT INTO bible VALUES('KJV','Romans',8,15,'Made-up fifteen.',NULL,NULL),('KJV','Romans',8,16,'Made-up sixteen.',NULL,'["A made-up footnote."]');
            INSERT INTO articles VALUES(1,'tyndale-profiles','Paul','Paul','Made-up profile of Paul.',1),
              (2,'tyndale-themes','Adoption','Adoption','Made-up theme.',1),
              (3,'isbe','ADOPTION','Adoption','Made-up   encyclopedia\narticle on adoption.',2),
              (4,'smith','ABBA','Abba','Made-up dictionary entry.',1),(5,'isbe','SPIRIT','Spirit','Made-up spirit.',3);
            INSERT INTO article_refs VALUES(1,'Romans',8001,8039,1),(2,'Romans',8014,8017,1),(3,'Romans',8015,8015,0),(3,'Galatians',4005,4005,0),
              (4,'Romans',8015,8015,0),(5,'Romans',8001,8039,0),(5,'John',3005,3008,0),(5,'Acts',2001,2004,0);
            INSERT INTO fathers VALUES('Origen',254,'Ante-Nicene',''),('Augustine',430,'Post-Nicene',''),('Anon',NULL,'','');
            INSERT INTO father_comments VALUES(1,'Augustine','Romans',8015,8015,430,'Made-up Augustine.','On something','https://example.org/a',''),
              (2,'Origen','Romans',8014,8016,254,'Made-up Origen.','','',''),
              (3,'Origen','Romans',1001,16027,254,'Made-up on all of Romans.','','',''),
              (4,'Anon','Romans',8015,8015,9999,'Made-up, no year.','','',' (attributed)');
            INSERT INTO topics VALUES(1,'nave','Adoption',3),(2,'torrey','Adoption',2),(3,'nave','Prayer',1),(4,'nave','Whole Bible',1),
              (5,'openbible','Being adopted by God',3);
            INSERT INTO topic_refs VALUES(1,0,'Of believers',0,'Romans',8015,8015),(1,1,'Of believers',0,'Galatians',4005,4005),
              (1,2,'Illustrated',1,'Ephesians',1005,1005),(2,0,'Spiritual',0,'Romans',8014,8017),(2,1,'Spiritual',0,'Romans',9004,9004),
              (3,0,'',0,'Romans',8015,8016),(4,0,'All of it',0,'Romans',1001,16027),
              (5,0,'',0,'Romans',8015,8015),(5,1,'',0,'Galatians',4005,4005),(5,2,'',0,'Ephesians',1005,1005);
            INSERT INTO creeds VALUES('westminster_shorter_catechism','Made-up Shorter Catechism','1647','Catechism','',2),
              ('apostles_creed','Made-up Creed','200','Creed','',1),('other_doc','Made-up Other','1600','Confession','Nobody',1);
            INSERT INTO creed_items VALUES('westminster_shorter_catechism',0,'Q. 1','','What is first?','Made-up answer one.'),
              ('westminster_shorter_catechism',1,'Q. 2','','What next?','\(String(repeating: "made up ", count: 60))'),
              ('apostles_creed',0,'','','','Made-up creed.'),('other_doc',0,'1.1','Of Things','','Made-up section.');
            INSERT INTO creed_proofs VALUES('westminster_shorter_catechism',1,'Romans',8015,8015),('westminster_shorter_catechism',1,'Galatians',4006,4006),
              ('apostles_creed',0,'Romans',8014,8016),('other_doc',0,'Romans',8015,8015),('westminster_shorter_catechism',0,'John',1001,1001);
            INSERT INTO devotional VALUES('spurgeon','10-04','morning','Made-up title','Made-up quote','Romans',8015,8015,'Para one.\n\nPara two.'),
              ('spurgeon','10-04','evening','Evening title','Another quote',NULL,NULL,NULL,'Evening text.');
            INSERT INTO daily_light VALUES('10-04','morning','[["Romans", 8015, 8015], ["Galatians", 4006, 4006]]'),('10-04','evening','[["John", 1012, 1013]]');
            INSERT INTO parallels VALUES(1,'Matthew',3013,3017),(1,'Mark',1009,1011),(2,'Romans',8015,8015),(2,'Galatians',4006,4006),
              (3,'Romans',8015,8015),(3,'Galatians',4006,4006),(4,'Romans',8015,8015),(4,'Psalms',2007,2007);
            INSERT INTO lxx VALUES('PSA',2,7,'made-up greek','Made-up Brenton.'),('PSA',50,3,'made-up greek','Made-up fifty.'),
              ('PSA',50,4,'more made-up greek','Made-up fifty-four.');
            INSERT INTO lxx_map VALUES('Psalms',2,7,'PSA',2,7,0.9),('Psalms',51,1,'PSA',50,3,0.5),('Psalms',51,2,'PSA',50,4,0.1);
            INSERT INTO senses VALUES('G0025','G','agapao',0,'025001','[{"code": "025001", "label": "Love"}]','To love, made up.','["love"]','',
              '[["John", 3, 16], ["Romans", 8, 28]]',0),('G0025','G','agapao',1,'','[]','Second, made up.','["prize"]','A comment on {L:ἀγάπη<SDBG:ἀγάπη:000000>} ({S:04300301600000}){N:001}.','[]',1);
            INSERT INTO domains VALUES('G','02','Top','Made-up top'),('G','025','Attitudes','Made-up'),('G','025001','Love','Made-up love');
            INSERT INTO domain_words VALUES('G','025001','G0026','agape','love'),('G','025001','G0025','agapao','love'),('G','025001','G0025','agapao','cherish');
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
        library = OpenLibrary(folder: folder)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    /// The verses' own words: made up, standing in for NASB95.
    let words = OpenLibrary.words(in: ["Made-up words: the spirits of adoption cry Abba."])

    func testCommentariesOnVerses() {
        let found = library.commentaries(book: "Romans", chapter: 8, start: 15, end: 15)
        // One with nothing at all is left out; Tyndale, with no note, is in for its profiles and themes.
        XCTAssertEqual(found.map(\.source.short), ["Henry", "Gill", "Tyndale"])
        // Comments starting on the verses first, then a section taking them in; the chapter's overview.
        XCTAssertEqual(found[0].comments.map(\.label), ["Verse 15", "Verses 10–16"])
        XCTAssertEqual(found[0].overview, "Henry on the chapter.")
        XCTAssertTrue(found[0].introduction)
        // A verse-by-verse commentary with nothing on them gives its nearest earlier note, marked.
        XCTAssertEqual(found[1].comments.map(\.text), ["Gill on twelve."])
        XCTAssertTrue(found[1].comments[0].earlier)
        XCTAssertEqual(found[1].comments[0].label, "Verse 12 (the nearest note before these verses)")
        XCTAssertFalse(found[1].introduction)
        // Tyndale's themes, then profiles, whose main passage takes in the verses.
        XCTAssertEqual(found[2].articles.map(\.title), ["Adoption", "Paul"])
        XCTAssertEqual(found[2].articles.map(\.kindName), ["Theme", "Profile"])
        XCTAssertEqual(OpenLibrary.credit(found[2].source), "Made-up Tyndale: Tyndale House Publishers, made up.")
        XCTAssertEqual(OpenLibrary.credit(found[0].source), "Made-up Henry: Public domain. Via the Free Use Bible API (bible.helloao.org).")
    }

    func testTranslationsAndAMissingFile() {
        let kjv = library.translations(book: "Romans", chapter: 8, start: 15, end: 16)
        XCTAssertEqual(kjv.map(\.source.id), ["KJV"])
        XCTAssertEqual(kjv[0].verses.map(\.text), ["Made-up fifteen.", "Made-up sixteen."])
        XCTAssertEqual(kjv[0].verses.map(\.notes), [[], ["A made-up footnote."]])  // shown as †
        let none = OpenLibrary(folder: folder.appending(path: "nowhere"))
        XCTAssertFalse(none.isAvailable)
        XCTAssertTrue(none.commentaries(book: "Romans", chapter: 8, start: 15, end: 15).isEmpty)
        XCTAssertNil(none.fathers(book: "Romans", chapter: 8, start: 15, end: 15))
        XCTAssertNil(none.devotional(day: "10-04"))
        XCTAssertTrue(none.allSources().isEmpty)
    }

    func testSourcesByKindIncludeOnesAddedLater() {
        // A kind the app doesn't know yet is still listed, under its own name.
        XCTAssertTrue(library.allSources().contains { $0.kind == "sermons" && $0.name == "A work added later" })
        XCTAssertEqual(library.sources(kind: "devotional").map(\.id), ["spurgeon", "daily-light"])
    }

    func testCountsForTheTabs() {
        let c = library.counts(book: "Romans", chapter: 8, start: 15, end: 15)
        XCTAssertEqual(c, OpenLibrary.Counts(translations: 1, commentary: 2, fathers: 4, topics: 3, confessions: 3, parallels: 3, dictionary: 5))
    }

    func testLabelsAndPassages() {
        XCTAssertEqual(OpenLibrary.label("Romans", 8001, 8004), "Romans 8:1–4")
        XCTAssertEqual(OpenLibrary.label("Romans", 8028, 8028), "Romans 8:28")
        XCTAssertEqual(OpenLibrary.label("Genesis", 1001, 2003), "Genesis 1:1–2:3")
        XCTAssertEqual(OpenLibrary.label("Romans", 8028, 9999), "Romans 8:28–9")
        XCTAssertEqual(OpenLibrary.label("Psalms", 23001, 23999), "Psalm 23")
        XCTAssertEqual(OpenLibrary.label("Psalms", 23000, 23999), "Psalm 23")
        XCTAssertEqual(OpenLibrary.label("Psalms", 1001, 2003), "Psalms 1:1–2:3")
        // Your library's words, at most `most` verses, within the first chapter; verses 1–3 only exist.
        let stub: (String, Int, Int, Int, Int) -> [OpenLibrary.Verse] = { _, _, first, last, limit in
            (first...min(last, 3)).prefix(limit).map { OpenLibrary.Verse(verse: $0, text: "v\($0)") }
        }
        let short = OpenLibrary.passage(.init(book: "Jude", start: 1001, finish: 1002), most: 4, verses: stub)
        XCTAssertEqual([short.start, short.end], [1, 2])
        XCTAssertFalse(short.continues)
        XCTAssertEqual(short.text, "v1 v2")
        let long = OpenLibrary.passage(.init(book: "Jude", start: 1001, finish: 1999), most: 2, verses: stub)
        XCTAssertEqual(long.end, 2)
        XCTAssertTrue(long.continues)
        let across = OpenLibrary.passage(.init(book: "Jude", start: 1003, finish: 2001), most: 4, verses: stub)
        XCTAssertTrue(across.continues)
        XCTAssertEqual(across.label, "Jude 1:3–2:1")
        XCTAssertEqual(OpenLibrary.Ref(book: "Romans", start: 8014, finish: 8017).opening, PassageRef(book: "Romans", chapter: 8, verse: 14, endVerse: 17))
        XCTAssertEqual(OpenLibrary.Ref(book: "Psalms", start: 23001, finish: 23999).opening, PassageRef(book: "Psalms", chapter: 23, verse: 1, endVerse: nil))
    }

    func testWordsNamedInTheVerses() {
        XCTAssertTrue(words.contains("spirit"))  // crudely singular
        XCTAssertFalse(words.contains("of"))
        XCTAssertTrue(OpenLibrary.namedHere("Shadow of Death", ["death"]))
        XCTAssertFalse(OpenLibrary.namedHere("The Book", ["the", "book"]))  // only small words
    }

    func testChurchFathers() throws {
        let all = try XCTUnwrap(library.fathers(book: "Romans", chapter: 8, start: 15, end: 15))
        XCTAssertEqual(all.total, 4)
        // Oldest first; a comment on more than a chapter after those on these verses.
        XCTAssertEqual(all.entries.map(\.father), ["Origen", "Augustine", "Anon", "Origen"])
        XCTAssertEqual(all.entries.map(\.on), ["Romans 8:14–16", "Romans 8:15", "Romans 8:15", "Romans 1:1–16:27"])
        XCTAssertEqual(all.entries.map(\.year), [254, 430, nil, 254])  // 9999 means no year
        XCTAssertEqual(all.entries[1].category, "Post-Nicene")
        XCTAssertEqual(all.writers.map(\.name), ["Origen", "Augustine", "Anon"])
        XCTAssertEqual(all.writers.map(\.count), [2, 1, 1])
        let one = try XCTUnwrap(library.fathers(book: "Romans", chapter: 8, start: 15, end: 15, father: "Augustine"))
        XCTAssertEqual(one.total, 1)
        XCTAssertEqual(one.writers.count, 3)  // the chips stay
        let page = try XCTUnwrap(library.fathers(book: "Romans", chapter: 8, start: 15, end: 15, offset: 2, limit: 2))
        XCTAssertEqual(page.entries.map(\.text), ["Made-up, no year.", "Made-up on all of Romans."])
        XCTAssertEqual(library.licence(kind: "fathers"), "Made-up fathers licence")
    }

    func testTopics() async throws {
        // Not the whole-Bible one (a passage of 3,000 or more); named by the verses' words first.
        let found = library.topics(book: "Romans", chapter: 8, start: 15, end: 15, words: words)
        XCTAssertEqual(found.map(\.id), [2, 1, 3])
        XCTAssertEqual(found[0].headings, ["Spiritual"])
        XCTAssertEqual(found[2].headings, [])
        XCTAssertEqual(found.map(\.index), ["Torrey", "Nave", "Nave"])
        // Without the words, the most specific first.
        XCTAssertEqual(library.topics(book: "Romans", chapter: 8, start: 15, end: 15).map(\.id), [3, 2, 1])
        // OpenBible's searched-for topics are found by name, but not listed or counted by passage.
        XCTAssertEqual(library.findTopics("adop").map(\.id), [1, 2, 5])
        XCTAssertEqual(library.findTopics("adopted").map(\.index), ["OpenBible"])
        // A search field's (off the main actor, LatestSearch): the same topics in the same order.
        let named = await library.topicsNamed("adop")
        XCTAssertEqual(named.map(\.id), [1, 2, 5])
        let titled = await library.articlesTitled("a")
        XCTAssertEqual(titled, library.findArticles("a"))
        XCTAssertEqual(try XCTUnwrap(library.topic(5)).sections[0].refs.map(\.label), ["Romans 8:15", "Galatians 4:5", "Ephesians 1:5"])
        let topic = try XCTUnwrap(library.topic(1))
        XCTAssertEqual(topic.sections.map(\.heading), ["Of believers", "Illustrated"])
        XCTAssertEqual(topic.sections.map(\.level), [0, 1])
        XCTAssertEqual(topic.sections[0].refs.map(\.label), ["Romans 8:15", "Galatians 4:5"])
        XCTAssertEqual(topic.also.map(\.id), [2])
        XCTAssertEqual(topic.source?.name, "Made-up Nave")
        XCTAssertEqual(topic.places.map(\.id), ["Romans 8:15", "Galatians 4:5", "Ephesians 1:5"])
        XCTAssertNil(library.topic(99))
    }

    /// A topic's short definition (Manser's `topics.about`), when its index gives one; a library
    /// built before the column still opens its topics (lane content-wiring).
    func testATopicCarriesItsDefinition() throws {
        XCTAssertNil(try XCTUnwrap(library.topic(1)).about, "no about column: nil, the topic still opens")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            ALTER TABLE topics ADD COLUMN about TEXT;
            INSERT INTO sources VALUES('manser','topics','Made-up Themes','Manser','Made up',2,4);
            INSERT INTO topics VALUES(40,'manser','Made-up theme',1,'A made-up definition of the theme.'),(41,'manser','Bare theme',1,NULL);
            INSERT INTO topic_refs VALUES(40,0,'',0,'Romans',8015,8015),(41,0,'',0,'Romans',8016,8016);
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let fresh = OpenLibrary(folder: folder)
        let topic = try XCTUnwrap(fresh.topic(40))
        XCTAssertEqual(topic.about, "A made-up definition of the theme.")
        XCTAssertEqual(topic.row.index, "Manser")
        XCTAssertNil(try XCTUnwrap(fresh.topic(41)).about)
        XCTAssertNil(try XCTUnwrap(fresh.topic(1)).about)
    }

    func testDictionaries() throws {
        // Titles the verses name first, then by dictionary; the most specific first within each.
        let found = library.articles(book: "Romans", chapter: 8, start: 15, end: 15, words: words)
        XCTAssertEqual(found.map(\.title), ["Adoption", "Adoption", "Spirit", "Abba", "Paul"])
        XCTAssertEqual(found.map(\.source), ["tyndale-themes", "isbe", "isbe", "smith", "tyndale-profiles"])
        XCTAssertEqual(found[1].snippet, "Made-up encyclopedia article on adoption.")
        XCTAssertEqual(library.findArticles("adoption", exact: true).map(\.source), ["tyndale-themes", "isbe"])
        XCTAssertEqual(library.findArticles("a").count, 4)  // not Spirit
        let article = try XCTUnwrap(library.article(5))
        XCTAssertEqual(article.refs.map(\.label), ["Romans 8:1–39", "John 3:5–8", "Acts 2:1–4"])
        XCTAssertEqual(article.row.refs, 3)
        XCTAssertEqual(article.source?.name, "Made-up ISBE")
        XCTAssertEqual(try XCTUnwrap(library.article(3)).also.map(\.id), [2])
        XCTAssertEqual(library.dictionaryName("tyndale-themes"), "Tyndale theme")
        XCTAssertEqual(library.dictionaryName("tyndale-profiles"), "Tyndale profile")
    }

    /// A dictionary with no label fixed in Swift goes by its short name in the library's `sources`, so
    /// one added later is named with no Swift change: the Dictionary tab's badge, the word study's card
    /// and the "Also in" and person-page chips showed "nkjv-words" and "quest-articles" (2026-12-07).
    func testADictionaryAddedLaterGoesByTheLibrarysShortName() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            INSERT INTO sources VALUES('made-up-words','dictionary','Made-up Word Book','Made-up Words','made up',1,5),
              ('made-up-bare','dictionary','Made-up Bare Book','','made up',1,6);
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let fresh = OpenLibrary(folder: folder)
        XCTAssertEqual(fresh.dictionaryName("made-up-words"), "Made-up Words")
        XCTAssertEqual(fresh.dictionaryName("made-up-bare"), "Made-up Bare Book", "no short name: its full name")
        // The labels fixed in Swift stand ("Tyndale theme", not the library's "Tyndale"); an id it doesn't list stays the id.
        XCTAssertEqual(fresh.dictionaryName("tyndale-themes"), "Tyndale theme")
        XCTAssertEqual(fresh.dictionaryName("not-in-the-library"), "not-in-the-library")
        XCTAssertEqual(OpenLibrary(folder: folder.appending(path: "nowhere")).dictionaryName("vine"), "Vine")
    }

    func testIntroductions() throws {
        let tyndale = try XCTUnwrap(library.introduction(book: "Romans"))
        XCTAssertEqual(tyndale.source.id, "tyndale")
        XCTAssertEqual(tyndale.others.map(\.id), ["henry", "tyndale"])
        XCTAssertEqual(try XCTUnwrap(library.introduction(book: "Romans", source: "henry")).text, "Henry introduces Romans.")
        // A commentary that doesn't introduce the book gives the first that does.
        XCTAssertEqual(try XCTUnwrap(library.introduction(book: "Romans", source: "gill")).source.id, "henry")
        XCTAssertNil(library.introduction(book: "Jude"))
    }

    func testConfessions() throws {
        let found = library.confessions(book: "Romans", chapter: 8, start: 15, end: 15)
        // The Westminster standards first, then the order the app gives the others.
        XCTAssertEqual(found.map(\.creed), ["westminster_shorter_catechism", "apostles_creed", "other_doc"])
        XCTAssertEqual(found[0].question, "What next?")
        XCTAssertEqual(found[0].text.count, 401)
        XCTAssertTrue(found[0].text.hasSuffix("…"))
        XCTAssertEqual(library.creeds().map(\.id), ["westminster_shorter_catechism", "apostles_creed", "other_doc"])
        let creed = try XCTUnwrap(library.creed("westminster_shorter_catechism"))
        XCTAssertEqual(creed.format, "Catechism")
        XCTAssertEqual(creed.items.map(\.label), ["Q. 1", "Q. 2"])
        XCTAssertEqual(creed.items[1].proofs.map(\.label), ["Romans 8:15", "Galatians 4:6"])
        XCTAssertEqual(library.licence(kind: "creeds"), "Made-up creeds licence")
    }

    func testParallelsAndTheSeptuagint() {
        let sets = library.parallels(book: "Romans", chapter: 8, start: 15, end: 15)
        // The same set twice is shown once.
        XCTAssertEqual(sets.map(\.here), ["Romans 8:15", "Romans 8:15"])
        XCTAssertEqual(sets.map { $0.refs.map(\.label) }, [["Galatians 4:6"], ["Psalm 2:7"]])
        XCTAssertEqual(library.septuagint(book: "Psalms", chapter: 2, start: 7, end: 7), .init(label: "Psalm 2:7", english: "Made-up Brenton."))
        XCTAssertEqual(library.septuagint(book: "Psalms", chapter: 51, start: 1, end: 1)?.label, "Psalm 50:3")
        XCTAssertNil(library.septuagint(book: "Galatians", chapter: 4, start: 6, end: 6))
    }

    func testPicturesMapsAndHymns() throws {
        XCTAssertEqual(library.pictures(book: "Romans", chapter: 8, start: 15, end: 15).map(\.title), ["Made-up Woodcut"])
        XCTAssertEqual(library.pictures(book: "Romans", chapter: 9, start: 1, end: 999).map(\.id), [3])
        XCTAssertEqual(library.maps(book: "Romans").map(\.title), ["Made-up Map"])  // a map goes with whole books
        XCTAssertEqual(library.maps().map(\.id), [2])
        let picture = try XCTUnwrap(library.picture(1))
        XCTAssertEqual(picture.image, Data([1, 2]))
        XCTAssertEqual(picture.refs.map(\.label), ["Romans 8:14–17"])
        XCTAssertEqual(picture.source?.short, "Doré")
        XCTAssertEqual(library.hymns(book: "Romans", chapter: 8, start: 15, end: 15).map(\.firstLine), ["Made-up first line"])
        XCTAssertEqual(library.hymns().map(\.title), ["Another Hymn", "Made-up Hymn"])
        XCTAssertEqual(library.hymns(matching: "other words").map(\.id), [2])
        let hymn = try XCTUnwrap(library.hymn(1))
        XCTAssertEqual(hymn.stanzas, ["1. Made-up first line", "2. Second"])
        XCTAssertEqual([hymn.copyright, hymn.source?.short], ["public domain.", "Open Hymnal"])
        XCTAssertEqual(hymn.score, Data([0x47, 0x49]))
        XCTAssertNil(try XCTUnwrap(library.hymn(2)).score)
        XCTAssertNil(library.hymn(9))
        // Zooming a picture: as far as its own pixels allow, but always to 2× and never past 6×.
        XCTAssertEqual(OpenLibrary.zoomLimit(pixels: 432, shown: 1086), 2)  // the Smith atlas, already enlarged
        XCTAssertEqual(OpenLibrary.zoomLimit(pixels: 2301, shown: 1086), 2 * 2301 / 1086, accuracy: 0.001)
        XCTAssertEqual(OpenLibrary.zoomLimit(pixels: 9000, shown: 1086), 6)
        XCTAssertEqual(OpenLibrary.zoomLimit(pixels: 900, shown: 0), 2)
    }

    func testReadingCalendar() {
        XCTAssertEqual(library.calendar("mcheyne"), ["10-31": ["Example 1", "Example 2:1-21"], "02-29": []])
        XCTAssertTrue(library.calendar("other").isEmpty)
        XCTAssertEqual(Daily.calendarReading("Song of Solomon 2:1-7")?.verses, "1–7")
        XCTAssertEqual(Daily.calendarReading("2 John 1")?.book, "2 John")
        XCTAssertNil(Daily.calendarReading("Genesis"))
    }

    func testGreekLexiconsForAWord() {
        let entries = library.lexicons(strong: "G25")
        XCTAssertEqual(entries.map(\.source.short), ["Middle Liddell", "Dodson"])
        XCTAssertEqual(entries.map(\.text), ["made-up classical senses", "v. made up"])
        XCTAssertTrue(library.lexicons(strong: "G26").isEmpty)
        XCTAssertEqual(OpenLibrary.credit(entries[0].source), "Made-up Middle Liddell: CC BY-SA 4.0; CrossWire module.")
    }

    func testVinesArticlesOnAGreekWord() {
        // Vine's names the word it explains by its Strong's number; any spelling of the number finds it.
        XCTAssertEqual(library.articles(strong: "G5206").map(\.title), ["Adoption"])
        XCTAssertEqual(library.articles(strong: "g5206a").map(\.id), [3])
        XCTAssertTrue(library.articles(strong: "G25").isEmpty)
        XCTAssertEqual(library.dictionaryName("vine"), "Vine")
    }

    func testCommentariesInTheLibrarysGroups() {
        // The menus' sections: the groups in their order, each in the commentaries' order, the rest last.
        let ids = ["henry", "tyndale", "empty", "gill"]
        let grouped = OpenLibrary.grouped(ids, id: { $0 }, groups: library.commentaryGroups)
        XCTAssertEqual(grouped.map(\.name), ["Study notes", "Whole Bible", "Other"])
        XCTAssertEqual(grouped.map(\.items), [["tyndale"], ["henry", "gill"], ["empty"]])
        // A library from before groups: one unnamed list.
        XCTAssertEqual(OpenLibrary.grouped(ids, id: { $0 }, groups: [:]).map(\.name), [""])
        XCTAssertTrue(OpenLibrary.grouped([String](), id: { $0 }, groups: [:]).isEmpty)
        // SermonIndex's and Xiphos's modules are named as their own source, not the Free Use Bible API.
        let source = OpenLibrary.Source(id: "poole", kind: "commentary", name: "Poole", short: "Poole", licence: "Public domain; SermonIndex.net module")
        XCTAssertEqual(OpenLibrary.credit(source), "Poole: Public domain; SermonIndex.net module.")
    }

    func testReadingBesideNASB95() throws {
        XCTAssertEqual(library.besideChoices().map(\.id), ["KJV", "LXX"])  // translations, then the Septuagint
        let kjv = try XCTUnwrap(library.chapterText(book: "Romans", chapter: 8, source: "KJV"))
        XCTAssertEqual([kjv.short, kjv.name], ["KJV", "Made-up KJV"])
        XCTAssertEqual(kjv.verses, [15: "Made-up fifteen.", 16: "Made-up sixteen."])
        XCTAssertNil(library.chapterText(book: "Romans", chapter: 9, source: "KJV"))  // a chapter it doesn't have
        XCTAssertNil(library.chapterText(book: "Romans", chapter: 8, source: "NOPE"))
        // Brenton's English at the NASB95 verse the map matches, with its own reference where that differs.
        let psalm2 = try XCTUnwrap(library.chapterText(book: "Psalms", chapter: 2, source: "LXX"))
        XCTAssertEqual([psalm2.verses, psalm2.labels], [[7: "Made-up Brenton."], [:]])
        let psalm51 = try XCTUnwrap(library.chapterText(book: "Psalms", chapter: 51, source: "LXX"))
        XCTAssertEqual([psalm51.verses, psalm51.labels], [[1: "Made-up fifty.", 2: "Made-up fifty-four."], [1: "Psalm 50:3", 2: "Psalm 50:4"]])
        // In the Translations tab, verse by verse: Greek and English, its own number, ≈ for a loose match.
        let verses = library.septuagintVerses(book: "Psalms", chapter: 51, start: 1, end: 2)
        XCTAssertEqual(verses, [.init(verse: 1, lxx: "Psalm 50:3", renumbered: true, greek: "made-up greek", english: "Made-up fifty.", loose: false),
                                .init(verse: 2, lxx: "Psalm 50:4", renumbered: true, greek: "more made-up greek", english: "Made-up fifty-four.", loose: true)])
        XCTAssertEqual(library.septuagintVerses(book: "Psalms", chapter: 2, start: 7, end: 7).map(\.renumbered), [false])
        XCTAssertNil(library.chapterText(book: "Romans", chapter: 8, source: "LXX"))  // no New Testament
    }

    func testTheBSBsEnglishOrderAndRenderings() throws {
        XCTAssertTrue(library.hasBSBWords)
        let verses = library.bsbInterlinear(book: "John", chapter: 1, start: 1, end: 2)
        XCTAssertEqual(verses.map(\.verse), [1, 2])
        let words = verses[0].words
        XCTAssertEqual(words.map(\.english), ["In", "[the] beginning", "", "Word", ""])
        XCTAssertEqual(words.map(\.withNext), [false, false, true, false, false])  // "vvv": with the next word
        XCTAssertEqual(words.map(\.unrendered), [false, false, false, false, true])  // "-": not rendered
        XCTAssertEqual(words[3].punct, ",")
        // server/bsb.py `renderings`: "The" opening a sentence counts with "the", shown lower-case;
        // most often first, ties as first met; brackets trimmed from the ends only, as Python's strip does.
        let the = try XCTUnwrap(library.bsbRenderings("G3588"))
        XCTAssertEqual(the.total, 5)
        XCTAssertEqual(the.renderings.map(\.english), ["the", "this"])
        XCTAssertEqual(the.renderings.map(\.count), [4, 1])
        XCTAssertEqual(library.bsbRenderings("G746")?.renderings.map(\.english), ["the] beginning"])  // padded to G0746
        XCTAssertNil(library.bsbRenderings("G9999"))
        XCTAssertNil(library.bsbRenderings("nonsense"))
    }

    /// The word study's chart (Renderings.swift): every time with its verse, "The" opening a
    /// sentence with "the", the untranslated times ("vvv", "-") last; and the BSB's English for a
    /// word in one verse, by its time there.
    func testTheBSBsRenderingsForTheWordStudysChart() throws {
        let the = try XCTUnwrap(library.bsbRenderingBreakdown("G3588", order: ["Mark": 41, "John": 43]))
        XCTAssertEqual(the.total, 7)
        XCTAssertEqual(the.renderings.map(\.label), ["the", "this", ""])
        XCTAssertEqual(the.renderings.map(\.count), [4, 1, 2])
        XCTAssertEqual(the.renderings[0].places.map(\.id), ["Mark 1:1", "John 1:3"])  // once a verse, in the Bible's order
        XCTAssertEqual(the.renderings[0].spellings.map(\.english), ["The", "the"])  // two each: first met first
        XCTAssertEqual(library.bsbEnglish("G3588", book: "John", chapter: 1, verse: 1), "vvv")
        XCTAssertEqual(library.bsbEnglish("G3588A", book: "John", chapter: 1, verse: 1, nth: 1), "-")
        XCTAssertEqual(library.bsbEnglish("G3588", book: "John", chapter: 1, verse: 1, nth: 5), "vvv")  // past the last: the first
        XCTAssertNil(library.bsbEnglish("G3588", book: "John", chapter: 1, verse: 9))
        XCTAssertNil(library.bsbRenderingBreakdown("G9999", order: [:]))
    }

    func testDevotionals() throws {
        let day = try XCTUnwrap(library.devotional(day: "10-04"))
        XCTAssertEqual(day.sources.map(\.short), ["Spurgeon", "Daily Light"])
        XCTAssertEqual(day.readings.map(\.time), ["morning", "evening"])
        XCTAssertEqual(day.readings[0].ref?.label, "Romans 8:15")
        XCTAssertNil(day.readings[1].ref)
        XCTAssertEqual(day.dailyLight.map(\.time), ["morning", "evening"])
        XCTAssertEqual(day.dailyLight[0].refs.map(\.label), ["Romans 8:15", "Galatians 4:6"])
        XCTAssertNil(library.devotional(day: "02-30"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Vancouver")!
        XCTAssertEqual(OpenLibrary.day(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23))!, calendar: calendar), "03-07")
    }

    /// The UBS dictionaries' markup as words (server/library.py's ubs_text, test_library.py the same cases).
    func testUBSMarkupReadsAsWords() {
        let cases = [
            "between {L:ἀγαπάω<SDBG:ἀγαπάω:000000>}[a] and {L:Tyre<SDBH:צֹר>} ({A:ABD}), see {D:25.33}":
                "between ἀγαπάω[a] and Tyre (ABD), see 25.33",
            "the usage in {S:04302101500046 04302101600032 04302101700014 04302101700034} seems": "the usage in John 21:15, 16, 17 seems",
            "see {S:00502500500000-00502501000000}": "see Deuteronomy 25:5–10",
            "{S:05800501100000-05800601200000}; {S:04000500100000-04000700000000}": "Hebrews 5:11–6:12; Matthew 5–7",
            "{S:00100100000000} and {S:04300300100000 04400100100000}": "Genesis 1 and John 3:1; Acts 1:1",
            "an announcement{N:001}": "an announcement",
            "σπυρίς ({D:6.149).": "σπυρίς (6.149).",
            "Plain {braces} and John 3:16 stay": "Plain {braces} and John 3:16 stay",
            "": "",
        ]
        for (raw, words) in cases { XCTAssertEqual(OpenLibrary.ubsText(raw), words, raw) }
    }

    func testGreekAndHebrewMeanings() throws {
        XCTAssertEqual(OpenLibrary.bareStrong("G25"), "G0025")
        XCTAssertEqual(OpenLibrary.bareStrong("h7225"), "H7225")
        XCTAssertEqual(OpenLibrary.bareStrong("G0025a"), "G0025")
        XCTAssertNil(OpenLibrary.bareStrong("X1"))
        XCTAssertNil(OpenLibrary.bareStrong("G12345"))
        let senses = try XCTUnwrap(library.senses("G25"))
        XCTAssertEqual(senses.senses.map(\.glosses), [["love"], ["prize"]])
        XCTAssertEqual(senses.senses[0].domains, [.init(code: "025001", label: "Love")])
        XCTAssertEqual(senses.senses[0].refs.map(\.id), ["John 3:16", "Romans 8:28"])
        XCTAssertEqual(senses.senses.map(\.machine), [false, true])
        // The meaning a verse has, for the word study's Here.
        XCTAssertEqual(library.senses("G25", at: .init(book: "Romans", chapter: 8, verse: 28))?.senses.map(\.here), [true, false])
        XCTAssertEqual(library.senses("G25", at: .init(book: "Romans", chapter: 8, verse: 29))?.senses.map(\.here), [false, false])
        XCTAssertEqual(senses.senses.map(\.here), [false, false])
        XCTAssertEqual(senses.attribution, "Made-up UBS licence")
        XCTAssertEqual(senses.senses[1].comments, "A comment on ἀγάπη (John 3:16).", "the dictionary's markup reads as words")
        XCTAssertNil(library.senses("H1"))
        let domain = try XCTUnwrap(library.domain(language: "G", code: "025001"))
        XCTAssertEqual(domain.label, "Love")
        XCTAssertEqual(domain.parents.map(\.label), ["Top", "Attitudes"])
        XCTAssertEqual(domain.words.map(\.lemma), ["agapao", "agape"])
        XCTAssertEqual(domain.words[0].gloss, "cherish")  // MIN(gloss), as the server picks it
        XCTAssertNil(library.domain(language: "G", code: "x"))
    }

    func testTheCommentaryColumn() throws {
        let sources = library.columnSources(book: "Romans", chapter: 8)
        XCTAssertEqual(sources.map(\.source.short), ["Henry", "Gill", "None", "Tyndale"])
        XCTAssertEqual(sources.map(\.count), [2, 2, 0, 0])
        XCTAssertEqual(sources.map(\.overview), [true, false, false, false])
        let henry = try XCTUnwrap(library.chapterCommentary(book: "Romans", chapter: 8, source: "henry"))
        XCTAssertEqual(henry.entries.map { [$0.verse, $0.last] }, [[10, 16], [15, 15]])
        XCTAssertEqual(henry.overview, "Henry on the chapter.")
        XCTAssertTrue(henry.introduction)
        // Tyndale's profiles and themes on the chapter, at the verse each starts.
        let tyndale = try XCTUnwrap(library.chapterCommentary(book: "Romans", chapter: 8, source: "tyndale"))
        XCTAssertEqual(tyndale.articles.map(\.title), ["Paul", "Adoption"])
        XCTAssertEqual(tyndale.articles.map(\.verse), [1, 14])
        XCTAssertNil(library.chapterCommentary(book: "Romans", chapter: 8, source: "KJV"))
    }

    /// The MacArthur Study Bible (server/macarthur.py): its notes first among the study notes, its
    /// charts as chips on the verses in their own book, its doctrines and articles named as his.
    func testMacArthurStudyBible() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        let sql = """
            INSERT INTO sources VALUES('macarthur','commentary','Made-up MacArthur notes','MacArthur','All rights reserved, made up',2,-1),
              ('macarthur-charts','dictionary','Made-up charts','MacArthur chart','made up',1,-4),
              ('macarthur-doctrines','topics','Made-up doctrines','MacArthur','made up',1,-1);
            INSERT INTO source_groups VALUES('macarthur','Study notes',0);
            INSERT INTO comments VALUES('macarthur','Romans',8,15,15,'made-up words.\nWhat they mean.'),
              ('macarthur','Romans',8,1,999,'A made-up section note.');
            INSERT INTO articles VALUES(9,'macarthur-charts','Made-Up Chart','Made-Up Chart','Alpha — Beta',2);
            INSERT INTO article_refs VALUES(9,'Romans',8014,8016,1),(9,'Galatians',4005,4005,0);
            INSERT INTO topics VALUES(9,'macarthur-doctrines','Made-Up Doctrine',1);
            INSERT INTO topic_refs VALUES(9,0,'Is called: Alpha',1,'Romans',8015,8015);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let library = OpenLibrary(folder: folder)
        let found = library.commentaries(book: "Romans", chapter: 8, start: 15, end: 15)
        XCTAssertEqual(found.first?.source.short, "MacArthur")
        XCTAssertEqual(found.first?.comments.map(\.label), ["Verse 15", "From verse 1"])
        XCTAssertEqual(found.first?.articles.map(\.title), ["Made-Up Chart"])
        XCTAssertEqual(found.first?.articles.map(\.kindName), ["Chart"])
        XCTAssertEqual(OpenLibrary.grouped(found, id: \.source.id, groups: library.commentaryGroups).first?.items.map(\.source.id),
                       ["macarthur", "tyndale"])
        let column = try XCTUnwrap(library.chapterCommentary(book: "Romans", chapter: 8, source: "macarthur"))
        XCTAssertEqual(column.articles.map { "\($0.title) \($0.verse)" }, ["Made-Up Chart 14"])
        // A chart's passage elsewhere is in the Dictionary tab there, not a chip.
        XCTAssertTrue(library.commentaries(book: "Galatians", chapter: 4, start: 5, end: 5).allSatisfy { $0.articles.isEmpty })
        XCTAssertEqual(library.dictionaryName("macarthur-charts"), "MacArthur chart")
        XCTAssertEqual(library.topics(book: "Romans", chapter: 8, start: 15, end: 15).first { $0.source == "macarthur-doctrines" }?.index,
                       "MacArthur")
    }

    func testTheEntryThatFollowsYourReading() {
        typealias E = OpenLibrary.ColumnEntry
        let entries = [E(verse: 3, last: 5, text: "a"), E(verse: 4, last: 4, text: "b"), E(verse: 8, last: 8, text: "c"),
                       E(verse: 1, last: 999, text: "whole", whole: true)]
        XCTAssertEqual(OpenLibrary.entry(for: 4, in: entries), 1)  // the one starting nearest the verse
        XCTAssertEqual(OpenLibrary.entry(for: 5, in: entries), 0)  // the one taking it in
        XCTAssertEqual(OpenLibrary.entry(for: 6, in: entries), 1)  // none: the nearest before
        XCTAssertNil(OpenLibrary.entry(for: 2, in: entries))  // every one starts later (the whole-chapter one follows nothing)
        // A section taking in everything still gives way to a nearer note.
        let sections = [E(verse: 1, last: 999, text: "section"), E(verse: 7, last: 7, text: "note")]
        XCTAssertEqual(OpenLibrary.entry(for: 7, in: sections), 1)
        XCTAssertEqual(OpenLibrary.entry(for: 9, in: sections), 0)
        XCTAssertEqual(OpenLibrary.span(E(verse: 1, last: 999, text: ""), lastVerse: 39), "The whole chapter")
        XCTAssertEqual(OpenLibrary.span(E(verse: 3, last: 999, text: ""), lastVerse: 39), "Verses 3–39")
        XCTAssertEqual(OpenLibrary.span(E(verse: 39, last: 999, text: ""), lastVerse: 39), "Verse 39")
        XCTAssertEqual(OpenLibrary.span(E(verse: 3, last: 5, text: ""), lastVerse: 39), "Verses 3–5")
        XCTAssertEqual(OpenLibrary.span(E(verse: 4, last: 4, text: ""), lastVerse: 39), "Verse 4")
    }

    /// The reader's top line: which verse it is in, for following your reading.
    func testVerseAtAPlaceInTheChapter() {
        let chapter = Library.Chapter(book: "Jude", chapter: 1, sha256: "", verses: [
            .init(number: 1, text: "Made-up one.", missing: false), .init(number: 2, text: "", missing: true),
            .init(number: 3, text: "Made-up three.", missing: false),
        ])
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false)
        XCTAssertEqual(layout.verse(at: 0), 1)  // the verse number belongs to its verse
        XCTAssertEqual(layout.verse(at: layout.verseRanges[1]!.location + 3), 1)
        XCTAssertEqual(layout.verse(at: layout.verseRanges[3]!.location), 3)
        // The missing verse's placeholder counts as the next verse that has words.
        XCTAssertEqual(layout.verse(at: layout.verseRanges[1]!.location + layout.verseRanges[1]!.length + 4), 3)
        XCTAssertEqual(layout.verse(at: layout.text.length + 10), 3)
    }
}
