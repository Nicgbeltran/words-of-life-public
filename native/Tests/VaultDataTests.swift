import SQLite3
import XCTest

/// The native reader of the web app's Obsidian vault database (server/vault.py writes it) and the
/// vault passages' meaning vectors (server/meaning.py), against small made-up databases in the
/// same layout. None of the text is anyone's sermon or note.
final class VaultDataTests: XCTestCase {
    var folder: URL!
    var vault: VaultData!

    let books: [(name: String, chapters: Int)] = [("Romans", 16), ("Psalms", 150), ("Galatians", 6), ("Micah", 7)]

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-vault-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try run("vault.sqlite3", """
            CREATE TABLE documents(id INTEGER PRIMARY KEY, path TEXT UNIQUE NOT NULL, kind TEXT NOT NULL, grp TEXT NOT NULL,
              collection TEXT NOT NULL, title TEXT NOT NULL, author TEXT, date TEXT, url TEXT, duration TEXT,
              topics TEXT NOT NULL DEFAULT '[]', body TEXT NOT NULL, plain TEXT NOT NULL, words INTEGER NOT NULL, ord INTEGER NOT NULL);
            CREATE TABLE refs(doc INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
              label TEXT NOT NULL, at INTEGER, excerpt TEXT NOT NULL);
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE chunks(id INTEGER PRIMARY KEY, doc INTEGER NOT NULL, n INTEGER NOT NULL, at INTEGER, text TEXT NOT NULL, hash TEXT NOT NULL);
            CREATE VIRTUAL TABLE documents_fts USING fts5(title, plain, content='documents', content_rowid='id', tokenize='porter unicode61');
            INSERT INTO documents VALUES
              (1,'04 Research/Hope.md','research','mine','Research','Made-up research on hope',NULL,NULL,NULL,NULL,'["Hope"]',
               '# Made-up research on hope\n\n> ![[Romans 08#^v28]]\n\nMade-up claim, see [[Romans 08#^v1|Romans 8:1–4]] and [[Hope]].','Made-up claim on hope',8,0),
              (2,'06 Media/Made-up/2020-01-02.md','sermon','sermon','Made-up Channel','Made-up sermon',NULL,'2020-01-02','https://www.youtube.com/watch?v=abc',
               '10:00','["Hope"]','[**0:00**](https://www.youtube.com/watch?v=abc&t=0) made up opening words\n\n[**1:00**](https://www.youtube.com/watch?v=abc&t=60) made up words on all things','made up opening words',6,1),
              (3,'06 Media/Made-up/2019-01-01.md','sermon','sermon','Made-up Channel','Older made-up sermon',NULL,'2019-01-01','https://www.youtube.com/watch?v=old',
               NULL,'[]','[**0:00**](https://www.youtube.com/watch?v=old&t=0) older words','older words',2,2),
              (4,'00 Index/Topics/Hope.md','topic','mine','Topic hub','Hope',NULL,NULL,NULL,NULL,'[]','# Hope\n\n## Anchor verses\n\n- [[Romans 08]]','Hope Anchor verses',3,3),
              (5,'03 Books/A Book (Nobody)/01.md','book','book','A Book (Nobody)','Made-up chapter','Nobody',NULL,NULL,NULL,'[]','Made-up prose.','Made-up prose',2,4);
            INSERT INTO documents_fts(documents_fts) VALUES('rebuild');
            INSERT INTO refs VALUES(1,'Romans',8028,8028,'Romans 8:28',NULL,'Made-up claim'),(1,'Romans',8001,8004,'Romans 8:1–4',NULL,'Made-up claim'),
              (2,'Romans',8028,8028,'Romans 8:28',65,'made up words on all things'),(3,'Romans',8028,8030,'Romans 8:28–30',5,'older words'),
              (4,'Romans',8001,8999,'Romans 8',NULL,'Romans 8 — listed under “Anchor verses”'),(5,'Psalms',23001,23001,'Psalm 23:1',NULL,'Made-up prose');
            INSERT INTO chunks(doc,n,at,text,hash) VALUES(1,0,NULL,'Made-up claim on hope','h-research'),(2,0,0,'made up opening words','h-sermon-a'),
              (2,1,60,'made up words on all things','h-sermon-b'),(5,0,NULL,'Made-up prose','h-book');
            INSERT INTO meta VALUES('vault','/nowhere'),('built_at','2026-10-04T12:00:00'),('refs','6'),
              ('counts','{"research": 1, "sermon": 2, "topic": 1, "book": 1}');
            """)
        // Meaning vectors in four dimensions (the app keeps the first 256 of the query's).
        try run("meaning.sqlite3", "CREATE TABLE vectors(kind TEXT, ident TEXT, revision TEXT, vec BLOB, PRIMARY KEY(kind, ident));")
        try vectors(["h-research": [0.6, 0.8, 0, 0], "h-sermon-a": [0, 1, 0, 0], "h-sermon-b": [0, 0.6, 0.8, 0], "h-book": [0, 0, 0, 1]])
        vault = VaultData(folder: folder)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func run(_ name: String, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: name).path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }

    /// The sidebar asks for each book he's reading several times a redraw: the vault is counted once (since 0.180.0
    /// it was counted each time, about 45 ms on the Mac), and again when its file is written to or replaced.
    func testAVaultBooksNameIsCountedOnceUntilTheFileChanges() throws {
        let empty = folder.appending(path: "none")
        let shelf = ReadingShelf(classic: Books(folder: empty), vault: vault, library: OpenLibrary(folder: empty))
        let book = Reading.BookID(kind: .vault, id: "A Book (Nobody)"), later = Reading.BookID(kind: .vault, id: "Later (Somebody)")
        for _ in 0..<20 {
            let info = try XCTUnwrap(shelf.info(book))
            XCTAssertEqual([info.title, info.author, info.group], ["A Book", "Nobody", "Your books"])
            XCTAssertEqual([info.pages, info.words], [1, 2])
            XCTAssertNil(shelf.info(later), "not there yet")
        }
        XCTAssertEqual(shelf.books(.vault).map(\.title), ["A Book", "Made-up Channel"])
        XCTAssertEqual(vault.collectionCounts, 1, "counted once for forty-one askings")

        // Written to in place: seen at the next asking.
        try run("vault.sqlite3", "INSERT INTO documents VALUES (6,'03 Books/Later (Somebody)/01.md','book','book','Later (Somebody)','One','Somebody',NULL,NULL,NULL,'[]','x','x',1,5);")
        XCTAssertEqual(shelf.info(later)?.title, "Later")
        XCTAssertEqual(vault.collectionCounts, 2)
    }

    /// A rebuild replaces the file, and a reader may hold the old one for up to two seconds. Whichever file answers in
    /// that time, its books are never kept as the other's: the new one's are there once the reader has moved to it.
    func testARebuiltVaultsBooksComeInOnceTheReaderMovesToIt() throws {
        let saved = SQLiteReader.recheck
        defer { SQLiteReader.recheck = saved }
        let empty = folder.appending(path: "none")
        let shelf = ReadingShelf(classic: Books(folder: empty), vault: vault, library: OpenLibrary(folder: empty))
        let book = Reading.BookID(kind: .vault, id: "A Book (Nobody)"), renamed = Reading.BookID(kind: .vault, id: "Renamed (Nobody)")
        XCTAssertNotNil(shelf.info(book))
        SQLiteReader.recheck = 3600
        let path = folder.appending(path: "vault.sqlite3"), built = folder.appending(path: "built.sqlite3")
        try FileManager.default.copyItem(at: path, to: built)
        try run("built.sqlite3", "UPDATE documents SET collection='Renamed (Nobody)' WHERE id=5;")
        _ = try FileManager.default.replaceItemAt(path, withItemAt: built)
        for _ in 0..<3 { XCTAssertNotEqual(shelf.info(book) == nil, shelf.info(renamed) == nil, "one file's books or the other's") }
        SQLiteReader.recheck = 0
        XCTAssertEqual(shelf.info(renamed)?.title, "Renamed")
        XCTAssertNil(shelf.info(book))
    }

    func testRecordingSuggestionsOnlySameDayAndFirstSharedPassage() throws {
        try run("vault.sqlite3", """
            INSERT INTO documents VALUES (9,'06 Media/Example Bible Chapel/2020-01-02.md','sermon','sermon','Example Bible Chapel','Synthetic Example Chapel',NULL,'2020-01-02','https://example.invalid/talk.mp3',NULL,'[]','Synthetic transcript','Synthetic transcript',2,9);
            INSERT INTO refs VALUES (9,'Example',1002,1004,'Example 1:2-4',215,''),(9,'Example',1001,1001,'Example 1:1',50,'');
            INSERT INTO documents VALUES (10,'06 Media/Example Bible Chapel/2020-01-02 video.md','sermon','sermon','Example Bible Chapel','Synthetic Example Chapel video',NULL,'2020-01-02','https://player.vimeo.com/video/1?h=abc',NULL,'[]','Synthetic transcript','Synthetic transcript',2,10);
            """)
        let refs = [PassageRef(book: "Example", chapter: 1, verse: 3)]
        let suggestions = vault.recordingSuggestions(on: "2020-01-02", passages: refs)
        // The audio bar can't play a sermon the church posted only on Vimeo.
        XCTAssertEqual(Set(suggestions.map(\.title)), ["Synthetic Example Chapel", "Made-up sermon"])
        XCTAssertEqual(suggestions.first { $0.title == "Synthetic Example Chapel" }?.choice.startsAt, 215)
        XCTAssertEqual(suggestions.first { $0.title == "Made-up sermon" }?.choice.kind, "youtube")
        XCTAssertEqual(vault.recordingSuggestions(on: "2020-01-02", passages: []).first { $0.title == "Synthetic Example Chapel" }?.choice.startsAt, 0)
        XCTAssertTrue(vault.recordingSuggestions(on: "2020-01-03", passages: refs).isEmpty)
        XCTAssertTrue(vault.recordingSuggestions(on: nil, passages: refs).isEmpty)
    }

    func vectors(_ items: [String: [Float]]) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "meaning.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        for (ident, v) in items {
            var statement: OpaquePointer?
            sqlite3_prepare_v2(db, "INSERT INTO vectors VALUES('vault',?,'',?)", -1, &statement, nil)
            sqlite3_bind_text(statement, 1, ident, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            let data = v.withUnsafeBufferPointer { Data(buffer: $0) }
            _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
            sqlite3_finalize(statement)
        }
    }

    /// A sermon's page says how its transcript was made, from the note's `captions` field; a database built
    /// before the field says nothing rather than guess (2026-10-06: every sermon said "YouTube's automatic
    /// captions", Example Chapel's whisper transcripts and the cleaned ones too).
    func testWhatATranscriptIs() throws {
        XCTAssertNil(vault.document(2)?.captions)
        XCTAssertNil(vault.document(2)?.transcriptNote)
        try run("vault.sqlite3", """
            ALTER TABLE documents ADD COLUMN captions TEXT;
            UPDATE documents SET captions='cleaned' WHERE id=2; UPDATE documents SET captions='whisper' WHERE id=3;
            UPDATE documents SET captions='auto' WHERE id=5;
            """)
        let rebuilt = VaultData(folder: folder)
        XCTAssertEqual(rebuilt.document(2)?.captions, "cleaned")
        XCTAssertEqual(rebuilt.document(2)?.transcriptNote, "The transcript is cleaned up from the recording’s captions; the note at its top says how.")
        XCTAssertEqual(rebuilt.document(3)?.transcriptNote, "The transcript is a machine transcription (whisper) of the recording.")
        XCTAssertNil(rebuilt.document(5)?.transcriptNote)  // a book isn't a transcript, whatever its note says
        XCTAssertEqual(rebuilt.document(3)?.sourceLine,
                       "From your Obsidian vault (read only; edit it in Obsidian). The transcript is a machine transcription (whisper) of the recording.")
        XCTAssertEqual(vault.document(2)?.sourceLine, "From your Obsidian vault (read only; edit it in Obsidian).")
        var auto = try XCTUnwrap(rebuilt.document(2))
        auto.captions = "auto"
        XCTAssertEqual(auto.transcriptNote, "The transcript is YouTube’s automatic captions.")
        auto.captions = "manual"
        XCTAssertEqual(auto.transcriptNote, "The transcript is the channel’s own subtitles.")
    }

    func testWhatCitesAPassage() {
        let groups = vault.forPassage(book: "Romans", chapter: 8, start: 28, end: 28)
        XCTAssertEqual(groups.map(\.id), ["mine", "sermon"])
        // Your notes: the research on the verse itself before the hub on the whole chapter.
        XCTAssertEqual(groups[0].items.map(\.title), ["Made-up research on hope", "Hope"])
        // Sermons: newest first, each with where it comes to the verse.
        XCTAssertEqual(groups[1].items.map(\.title), ["Made-up sermon", "Older made-up sermon"])
        XCTAssertEqual(groups[1].items[0].at, 65)
        XCTAssertEqual(groups[1].items[0].watch?.absoluteString, "https://www.youtube.com/watch?v=abc&t=65")
        XCTAssertEqual(groups[1].items[0].described, "Made-up Channel · 2020-01-02")
        XCTAssertEqual(vault.count(book: "Romans", chapter: 8, start: 28, end: 28), 4)
        XCTAssertEqual(vault.count(book: "Romans", chapter: 9, start: 1, end: 1), 0)
        XCTAssertEqual(vault.status().documents, 5)
        XCTAssertEqual(vault.status().indexed, 4)
    }

    func testReadingADocument() throws {
        let doc = try XCTUnwrap(vault.document(1))
        XCTAssertEqual(doc.refs.map(\.label), ["Romans 8:28", "Romans 8:1–4"])
        XCTAssertEqual(doc.refs[1].passage, PassageRef(book: "Romans", chapter: 8, verse: 1, endVerse: 4))
        XCTAssertEqual(doc.topics, ["Hope"])
        XCTAssertEqual(vault.documentID(linking: "Hope"), 4)
        XCTAssertEqual(vault.document(4)?.tagged.map(\.title).sorted(), ["Made-up research on hope", "Made-up sermon"])

        let blocks = VaultText.blocks(doc.body)
        XCTAssertEqual(blocks.first, .heading(level: 1, text: "Made-up research on hope"))
        XCTAssertEqual(blocks[1], .quote(callout: nil, title: nil, body: "![[Romans 08#^v28]]"))
        let links = VaultText.links(in: doc.body)
        XCTAssertEqual(links.map(\.label), ["Romans 8:28", "Romans 8:1–4", "Hope"])
        XCTAssertEqual(VaultText.passage(links[0], books: books), PassageRef(book: "Romans", chapter: 8, verse: 28))
        XCTAssertEqual(VaultText.passage(links[1], books: books), PassageRef(book: "Romans", chapter: 8, verse: 1, endVerse: 4))
        XCTAssertNil(VaultText.passage(links[2], books: books))
        let md = VaultText.markdown("See [[Romans 08#^v1|Romans 8:1–4]] and [[Hope]] and [[Nowhere]] ==here==.") { link in
            if let p = VaultText.passage(link, books: books) { return VaultText.passageURL(p) }
            return link.target == "Hope" ? URL(string: "wol-doc://4") : nil
        }
        XCTAssertEqual(md, "See [Romans 8:1–4](wol-passage://open?book=Romans&chapter=8&verse=1&end=4) and [Hope](wol-doc://4) and Nowhere here.")
        XCTAssertEqual(VaultText.passage(from: VaultText.passageURL(PassageRef(book: "Psalms", chapter: 23, verse: 1))),
                       PassageRef(book: "Psalms", chapter: 23, verse: 1))
        // A passage running into the next chapter keeps its end (a dictionary's "Ro 8:38–9:2").
        let across = PassageRef(book: "Romans", chapter: 8, verse: 38, endChapter: 9, endVerse: 2)
        XCTAssertEqual(VaultText.passage(from: VaultText.passageURL(across)), across)

        let sermon = VaultText.blocks(try XCTUnwrap(vault.document(2)).body)
        XCTAssertEqual(sermon.compactMap { if case .paragraph(_, let at) = $0 { at } else { nil } }, [0, 60])
        XCTAssertEqual(VaultText.blocks("- one\n  - two\n1. first\n\n| a | b |\n|---|---|\n| c | d |\n\n---\n> [!tip]- Heads\n> body"), [
            .list(ordered: false, items: [.init(text: "one", depth: 0), .init(text: "two", depth: 1)]),
            .list(ordered: true, items: [.init(text: "first", depth: 0)]),
            .table([["a", "b"], ["c", "d"]]),
            .rule,
            .quote(callout: "tip", title: "Heads", body: "body"),
        ])
        XCTAssertEqual(VaultText.clock(3725), "1:02:05")
    }

    func testSearchByWords() {
        XCTAssertEqual(vault.search("opening words").map(\.title), ["Made-up sermon"])
        XCTAssertEqual(vault.search("made up prose", group: "book").map(\.title), ["Made-up chapter"])
        XCTAssertEqual(vault.search("", group: "sermon").map(\.title), ["Made-up sermon", "Older made-up sermon"])
        XCTAssertEqual(VaultData.terms("Work and abiding"), "\"work\" \"abiding\"")
    }

    func testSearchByMeaning() async throws {
        // A query pointing between the sermon's second passage and the research note.
        let query: [Float] = [0.1, 0.7, 0.7, 0] + Array(repeating: 0, count: 300)
        let found = try await vault.meaningSearch("all things", embed: { text in
            XCTAssertTrue(text.hasPrefix(VaultData.instruction))
            return query
        })
        // Each document once, with its closest passage; the book (orthogonal) isn't close enough.
        XCTAssertEqual(found.map(\.title), ["Made-up sermon", "Made-up research on hope"])
        XCTAssertEqual(found[0].excerpt, "made up words on all things")
        XCTAssertEqual(found[0].at, 60)
        XCTAssertGreaterThan(found[0].score ?? 0, found[1].score ?? 1)
        let mine = try await vault.meaningSearch("all things", group: "mine", embed: { _ in query })
        XCTAssertEqual(mine.map(\.title), ["Made-up research on hope"])
        // A query only the first dimensions of which are kept (the vectors are 256 or, here, 4 long).
        XCTAssertEqual(VaultData.unit([3, 4, 12], dimensions: 2), [0.6, 0.8])
    }

    /// The vault's groups as more sources for the commentary column (server/vault.py `chapter_column`).
    func testTheCommentaryColumn() throws {
        let sources = vault.columnSources(book: "Romans", chapter: 8)
        XCTAssertEqual(sources.map(\.source.id), ["vault-mine", "vault-sermon", "vault-book"])
        XCTAssertEqual(sources.map(\.count), [3, 2, 0])
        let mine = try XCTUnwrap(vault.chapterColumn(book: "Romans", chapter: 8, source: "vault-mine"))
        // In verse order, with the note on the chapter as a whole last.
        XCTAssertEqual(mine.entries.map { [$0.verse, $0.last] }, [[1, 4], [28, 28], [1, 999]])
        XCTAssertEqual(mine.entries.map(\.whole), [false, false, true])
        XCTAssertEqual(mine.entries.map { $0.doc?.title }, ["Made-up research on hope", "Made-up research on hope", "Hope"])
        XCTAssertEqual(mine.entries[0].text, "Made-up claim")
        XCTAssertEqual(OpenLibrary.credit(mine.source), "Mine (Obsidian): From your Obsidian vault (read-only).")
        let sermons = try XCTUnwrap(vault.chapterColumn(book: "Romans", chapter: 8, source: "vault-sermon"))
        XCTAssertEqual(sermons.entries.map { $0.doc?.at }, [65, 5])
        XCTAssertNil(vault.chapterColumn(book: "Romans", chapter: 8, source: "henry"))
    }

    func testTodaysReadings() throws {
        // A database built before the daily table has no readings (the web app rebuilds it at its next start).
        XCTAssertTrue(vault.daily(on: "2026-10-05").isEmpty)
        try run("vault.sqlite3", """
            CREATE TABLE daily(doc INTEGER PRIMARY KEY, collection TEXT NOT NULL, day TEXT NOT NULL, series TEXT, heading TEXT,
              reflection TEXT NOT NULL, book TEXT, passages TEXT NOT NULL);
            INSERT INTO documents VALUES
              (6,'03 Books/A Daily (Nobody)/10-05.md','book','book','A Daily (Nobody)','October 5',NULL,NULL,NULL,NULL,'[]','x','x',1,5),
              (7,'03 Books/A Daily (Nobody)/02-28.md','book','book','A Daily (Nobody)','February 28',NULL,NULL,NULL,NULL,'[]','x','x',1,6),
              (8,'03 Books/Another Daily/02-29.md','book','book','Another Daily','February 29',NULL,NULL,NULL,NULL,'[]','x','x',1,7),
              (9,'03 Books/Another Daily/02-28.md','book','book','Another Daily','February 28',NULL,NULL,NULL,NULL,'[]','x','x',1,8);
            INSERT INTO daily VALUES
              (6,'A Daily (Nobody)','October 5','Made-up series','MADE-UP HEADING.','A made-up reflection.\n\nPrayer: made up.','Psalms','[[23, 1, 3], [24, 1, 1]]'),
              (7,'A Daily (Nobody)','February 28',NULL,NULL,'Made up.','Psalms','[[1, 1, 6]]'),
              (8,'Another Daily','February 29',NULL,'LEAP.','Made up.','Romans','[[8, 28, 28]]'),
              (9,'Another Daily','February 28',NULL,'NOT TODAY.','Made up.','Romans','[[8, 1, 1]]');
            """)
        let october = vault.daily(on: "2026-10-05")
        XCTAssertEqual(october.count, 1)
        let entry = try XCTUnwrap(october.first)
        XCTAssertEqual(entry.bookName, "A Daily")
        XCTAssertEqual(entry.author, "Nobody")
        XCTAssertEqual(entry.heading, "MADE-UP HEADING.")
        XCTAssertEqual(entry.series, "Made-up series")
        XCTAssertEqual(entry.refs.map(\.label), ["Psalm 23:1–3", "Psalm 24:1"])
        XCTAssertEqual(entry.chapters.map(\.chapter), [23, 24])
        // February 29: a book with no 29th gives its 28th; one with a 29th gives only that.
        let leap = vault.daily(on: "2028-02-29")
        XCTAssertEqual(leap.map(\.title), ["February 28", "February 29"])
        XCTAssertEqual(leap.last?.heading, "LEAP.")
        XCTAssertTrue(vault.daily(on: "not a day").isEmpty)
    }

    func testEmbeddedPictures() throws {
        // A database built before the images table has none (iPhone and iPad then say it's in the vault).
        XCTAssertNil(vault.image("07 Notebooks/scans/page.png"))
        try run("vault.sqlite3", """
            CREATE TABLE images(path TEXT PRIMARY KEY, type TEXT NOT NULL, data BLOB NOT NULL);
            INSERT INTO images VALUES('07 Notebooks/scans/page.png','image/png',X'89504E470D0A1A0A6D6164652D7570');
            """)
        XCTAssertEqual(vault.image("07 Notebooks/scans/page.png"), Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + Array("made-up".utf8)))
        XCTAssertNil(vault.image("07 Notebooks/scans/other.png"))
    }

    /// The converted books embed their figures as Markdown images beside the note, not wikilinks.
    func testMarkdownPicturesInTheBooks() {
        XCTAssertEqual(VaultText.markdownImage("![](images/p001-1.jpeg)"), "images/p001-1.jpeg")
        XCTAssertEqual(VaultText.markdownImage(#"![Fig](../shared/My%20map.png "map")"#), "../shared/My map.png")
        XCTAssertNil(VaultText.markdownImage("![x](https://example.com/a.png)"))
        XCTAssertNil(VaultText.markdownImage("![x](notes.md)"))
        XCTAssertEqual(VaultText.markdownImagePath("images/p001-1.jpeg", note: "03 Books/A Book/01.md"), "03 Books/A Book/images/p001-1.jpeg")
        XCTAssertEqual(VaultText.markdownImagePath("../shared/My map.png", note: "03 Books/A Book/01.md"), "03 Books/shared/My map.png")
        XCTAssertEqual(VaultText.blocks("Made up.\n\n![](images/p001-1.jpeg)\n\nMore made up."),
                       [.paragraph(text: "Made up.", at: nil), .embed("![](images/p001-1.jpeg)"), .paragraph(text: "More made up.", at: nil)])
    }

    func testMissingFilesTurnItOff() {
        let empty = VaultData(folder: folder.appending(path: "nowhere"))
        XCTAssertFalse(empty.isAvailable)
        XCTAssertTrue(empty.forPassage(book: "Romans", chapter: 8, start: 28, end: 28).isEmpty)
        XCTAssertNil(empty.document(1))
    }
}
