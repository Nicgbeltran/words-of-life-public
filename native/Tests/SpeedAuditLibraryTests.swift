import CoreGraphics
import ImageIO
import SQLite3
import SwiftData
import UniformTypeIdentifiers
import XCTest

/// Lane speed-audit's fixes, each with the count that fails on the old code: a chapter read once
/// for the column beside the text and an entry's words made once (fix 1), the word study's queries
/// served by the index (10), the lexicon index built once however many threads ask (11), one kept
/// connection per reference file (13: Where they differ opened its file for every verse), a classic
/// section's page built once for its blocks (5), the reader's per-revision memo (14), pictures
/// decoded off the main thread (7, 12), the Everything tab's gathering on a worker equal to the main
/// actor's (3), and the Library's catalog warmed on a worker (9). Made-up databases in the layouts
/// the builders write; none of it is any work's text.
final class SpeedAuditLibraryTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-speed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        KeptReaders.dropAll()
        try? FileManager.default.removeItem(at: folder)
    }

    func make(_ name: String, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: name).path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    /// Two made-up commentaries on a made-up book, as server/library.py lays them out.
    func makeLibrary() throws {
        try make("library.sqlite3", """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE comments(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, last INTEGER, text TEXT);
            CREATE INDEX comments_at ON comments(book, chapter, verse);
            CREATE TABLE chapter_intros(source TEXT, book TEXT, chapter INTEGER, text TEXT);
            CREATE TABLE intros(source TEXT, book TEXT, text TEXT);
            INSERT INTO sources VALUES('made-up','commentary','A Made-up Commentary','Made-up','PD',2,0),
              ('other','commentary','Another Made-up Commentary','Other','PD',1,1);
            INSERT INTO comments VALUES('made-up','Example',1,1,1,'On verse one.'),('made-up','Example',1,2,3,'On two and three, λόγος.'),
              ('other','Example',1,1,1,'Other words.'),('made-up','Example',2,1,1,'On the next chapter.');
            INSERT INTO chapter_intros VALUES('made-up','Example',1,'An overview.');
            """)
    }

    /// Made-up Strong's numbers in server/wordstudy.py's layout, with its two indexes: a plain
    /// number, its extended numbers (a capital letter), a lowercase one and a two-letter one the old
    /// predicate left out, and the next number up.
    func makeWords() throws {
        try make("wordstudy.sqlite3", """
            CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, language TEXT,
              original TEXT, translit TEXT, gloss TEXT, strong TEXT, grammar TEXT);
            CREATE TABLE lexicon(strong TEXT PRIMARY KEY, lemma TEXT, translit TEXT, morph TEXT, gloss TEXT, definition TEXT);
            CREATE TABLE source(words INTEGER, entries INTEGER, attribution TEXT);
            INSERT INTO words VALUES
              ('Example',1,1,1,'G','αα','aa','one','G0025','V-A'),
              ('Example',1,2,1,'G','αβ','ab','two','G0025','V-B'),
              ('Example',1,3,1,'G','αγ','ag','three','G0025A','V-A'),
              ('Example',1,4,1,'G','αδ','ad','four','G0025v','N-A'),
              ('Example',1,5,1,'G','αε','ae','five','G0025AB','N-A'),
              ('Example',1,6,1,'G','αζ','az','six','G0026','A-A'),
              ('Example',2,1,1,'H','בא','ba','seven','H2617','HN'),
              ('Example',2,2,1,'H','בב','bb','eight','H2617A','HN'),
              ('Example',2,3,1,'H','בג','bg','nine','H2617B','HA'),
              ('Example',2,4,1,'H','בד','bd','ten','H2620','HV');
            INSERT INTO lexicon VALUES('G0025','αα','aa','G:V','one','1) one'),('G0025A','αγ','ag','G:V','three','1) three'),
              ('G0026','αζ','az','G:A','six','six'),('H2617','בא','ba','H:N','seven','seven');
            CREATE INDEX words_verse ON words(book,chapter,verse);
            CREATE INDEX words_strong ON words(strong);
            """)
    }

    // MARK: Fix 1: the column beside the text

    func testTheColumnReadsAChapterOnce() throws {
        try makeLibrary()
        let library = OpenLibrary(folder: folder)
        let first = try XCTUnwrap(library.chapterCommentary(book: "Example", chapter: 1, source: "made-up"))
        XCTAssertEqual(first.entries.map(\.verse), [1, 2])
        XCTAssertEqual(first.overview, "An overview.")
        XCTAssertEqual(first.hasGreek, true, "found when the chapter is read, not scanned at every redraw")
        _ = library.chapterCommentary(book: "Example", chapter: 1, source: "made-up")
        _ = library.chapterCommentary(book: "Example", chapter: 1, source: "made-up")
        XCTAssertEqual(library.memo.readCount("chapterCommentary"), 1, "read once, however often the column redraws")
        XCTAssertEqual(library.chapterCommentary(book: "Example", chapter: 2, source: "made-up")?.hasGreek, false)
        XCTAssertEqual(library.memo.readCount("chapterCommentary"), 2, "another chapter is another read")
        XCTAssertNil(library.chapterCommentary(book: "Example", chapter: 1, source: "nobody"))
        XCTAssertEqual(library.memo.readCount("chapterCommentary"), 3)
        _ = library.chapterCommentary(book: "Example", chapter: 1, source: "nobody")
        XCTAssertEqual(library.memo.readCount("chapterCommentary"), 3, "a source that isn't there is remembered too")

        let sources = library.columnSources(book: "Example", chapter: 1)
        XCTAssertEqual(sources.map { "\($0.id):\($0.count):\($0.overview)" }, ["made-up:2:true", "other:1:false"])
        _ = library.columnSources(book: "Example", chapter: 1)
        XCTAssertEqual(library.memo.readCount("columnSources"), 1, "the GROUP BY over the chapter's comments runs once")

        // The sources by kind and the tables asked once each for the library's lifetime (the tab
        // strip asked for the translations twice per Bible tab on every redraw).
        _ = library.sources(kind: "commentary")
        _ = library.readingChoices()
        _ = library.readingChoices()
        XCTAssertEqual(library.memo.readCount("sources"), 2, "commentary once, translation once")
        XCTAssertEqual(library.memo.readCount("hasTable"), 1, "lxx_map asked once")
    }

    @MainActor func testAnEntrysWordsAreMadeOnce() throws {
        try makeLibrary()
        let model = try makeModel()
        let memo = CommentTextMemo()
        let first = memo.text(source: "made-up", book: "Example", chapter: 1, verse: 1, last: 1, text: "On verse one.", greek: [], model: model)
        XCTAssertEqual(String(first.characters), "On verse one.")
        for _ in 0..<3 {
            _ = memo.text(source: "made-up", book: "Example", chapter: 1, verse: 1, last: 1, text: "On verse one.", greek: [], model: model)
        }
        XCTAssertEqual(memo.builds, 1, "a redraw builds nothing")
        _ = memo.text(source: "made-up", book: "Example", chapter: 1, verse: 2, last: 3, text: "On two and three.", greek: [], model: model)
        XCTAssertEqual(memo.builds, 2)
    }

    // MARK: Fix 10: the word study's queries

    func testWordStudyQueriesAreServedByTheIndexAndChooseTheSameRows() throws {
        try makeWords()
        let data = ReferenceData(folder: folder)
        // Exactly the rows the old predicate chose: the plain number and its capital-letter
        // meanings; never the lowercase one, the two-letter one or the next number.
        XCTAssertEqual(data.uses("G25").map(\.verse), [1, 2, 3])
        XCTAssertEqual(data.uses("G0025A").map(\.verse), [3])
        XCTAssertEqual(data.originalUses("H2617"), 3)
        XCTAssertEqual(data.originalUses("H2620"), 1)
        let usage = data.usage("G25")
        XCTAssertEqual(usage.byBook.map { "\($0.name):\($0.count)" }, ["Example:3"])
        XCTAssertEqual(usage.forms.map { "\($0.name):\($0.count)" }, ["V-A:2", "V-B:1"])
        let study = try XCTUnwrap(data.wordStudy("G25", order: ["Example": 0]))
        XCTAssertEqual(study.entry?.strong, "G0025", "the most-used meaning's entry")
        XCTAssertEqual(study.occurrences, 3)
        XCTAssertEqual(study.places.map(\.verse), [1, 2, 3])

        // The plans: a search of the index over a range, never a scan of the table (the old
        // predicate alone, an expression, scanned every row: 440,000 in his data).
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(folder.appending(path: "wordstudy.sqlite3").path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        for (match, args) in [ReferenceData.strongMatch("G0025"), ReferenceData.strongMatch("G0025A"), ReferenceData.bareMatch("H2617")] {
            let plan = Self.plan(db, "SELECT book,chapter,verse FROM words WHERE \(match)", args)
            XCTAssertTrue(plan.contains("words_strong"), plan)
            XCTAssertFalse(plan.contains("SCAN"), plan)
        }
        let old = Self.plan(db, "SELECT book FROM words WHERE (strong=? OR strong GLOB ? || '[A-Z]')", ["G0025", "G0025"])
        XCTAssertTrue(old.contains("SCAN"), "the old predicate: \(old)")
        let oldBare = Self.plan(db, "SELECT count(*) FROM words WHERE substr(strong, 1, 5)=?", ["H2617"])
        XCTAssertTrue(oldBare.contains("SCAN"), "the old count: \(oldBare)")
    }

    /// EXPLAIN QUERY PLAN's lines for a query, its strings bound.
    static func plan(_ db: OpaquePointer?, _ sql: String, _ args: [Any?]) -> String {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "EXPLAIN QUERY PLAN " + sql, -1, &statement, nil) == SQLITE_OK else { return "no plan" }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, arg) in args.enumerated() {
            if let text = arg as? String { sqlite3_bind_text(statement, Int32(i + 1), text, -1, transient) }
        }
        var lines: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW { lines.append(String(cString: sqlite3_column_text(statement, 3))) }
        return lines.joined(separator: "\n")
    }

    // MARK: Fix 11: the lexicon index

    func testTheLexiconIndexIsBuiltOnceHoweverManyThreadsAsk() throws {
        try makeWords()
        let data = ReferenceData(folder: folder)
        XCTAssertEqual(data.lexiconBuilds, 0)
        XCTAssertNil(data.greekLexicon(for: "No Greek here."))
        XCTAssertEqual(data.lexiconBuilds, 0, "a note without Greek asks for nothing")
        let lock = NSLock()
        var found = 0
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            if data.greekLexicon(for: "The word αα here.")?.isEmpty == false {
                lock.lock(); found += 1; lock.unlock()
            }
        }
        XCTAssertEqual(found, 8)
        XCTAssertEqual(data.lexiconBuilds, 1, "one index, whichever thread asked first")
        _ = data.greekLexicon(for: "Both αα and בא.")
        XCTAssertEqual(data.lexiconBuilds, 3, "the Hebrew index and the two together")
        data.warmLexicons()
        data.warmLexicons()
        XCTAssertEqual(data.lexiconBuilds, 3, "warming builds nothing already built")
    }

    // MARK: Fix 13: one kept reader per file

    func testAReferenceFileIsOpenedOnceAndAgainOnlyWhenReplaced() throws {
        let file = folder.appending(path: Differences.fileName)
        let differences = """
            CREATE TABLE differences(book TEXT, chapter INTEGER, start INTEGER, "end" INTEGER, questions TEXT, made_by TEXT, made_on TEXT);
            """
        let question = #"[{"question":"Made up?","answers":[{"answer":"Yes","works":[{"source":"made-up","quote":"On verse one."}]}]}]"#
        try make(Differences.fileName, differences + "INSERT INTO differences VALUES('Example',1,1,1,'\(question)','a test','2026-11-05');")
        KeptReaders.dropAll()
        let opens = KeptReaders.opens
        let first = try XCTUnwrap(KeptReaders.reader(for: file))
        XCTAssertTrue(first === KeptReaders.reader(for: file), "the same connection on the next ask")
        XCTAssertEqual(KeptReaders.opens - opens, 1)
        // Where they differ asks for every verse through it: one connection for all of them.
        let one = VersePlace(book: "Example", chapter: 1, start: 1, end: 1)
        XCTAssertEqual(Differences.on(one, folder: folder)?.questions.first?.question, "Made up?")
        for _ in 0..<5 { _ = Differences.on(one, folder: folder) }
        XCTAssertEqual(KeptReaders.opens - opens, 1, "opened once for six verses read")
        // The file replaced (a rebuild): a fresh connection, reading the new file.
        try FileManager.default.removeItem(at: file)
        try make(Differences.fileName, differences + "INSERT INTO differences VALUES('Example',1,2,2,'\(question)','a test','2026-11-05');")
        let second = try XCTUnwrap(KeptReaders.reader(for: file))
        XCTAssertFalse(first === second)
        XCTAssertEqual(KeptReaders.opens - opens, 2)
        XCTAssertNil(Differences.on(one, folder: folder), "the old file's row is gone")
        XCTAssertNotNil(Differences.on(VersePlace(book: "Example", chapter: 1, start: 2, end: 2), folder: folder))
        // The file gone: nothing kept, and nothing found.
        try FileManager.default.removeItem(at: file)
        XCTAssertNil(KeptReaders.reader(for: file))
        XCTAssertNil(Differences.on(one, folder: folder))
    }

    // MARK: Fix 5: a section's page built once

    func testASectionsBlocksLookUpTheirParagraphsInOnePage() throws {
        let id = Reading.PageID(book: Reading.BookID(kind: .classic, id: "made-up"), key: "made-up", number: 2)
        let page = Reading.Page(id: id, bookTitle: "A Made-up Book", author: "Someone", title: "Chapter 1", path: [], paragraphs: [
            Reading.Paragraph(kind: .text, text: "First.", block: 0),
            Reading.Paragraph(kind: .text, text: "First again.", block: 0),
            Reading.Paragraph(kind: .text, text: "Third.", block: 2),
            Reading.Paragraph(kind: .heading(2), text: "From no block"),
        ], previous: nil, next: nil, credit: "", sha256: "")
        // Each block's paragraph as anchors count them (1-based), the block's first paragraph standing for it.
        XCTAssertEqual(page.paragraphByBlock, [0: 1, 2: 3])
        // The shelf counts its page builds: a section's view builds one, not one per block.
        let shelf = ReadingShelf(classic: Books(folder: folder), vault: VaultData(folder: folder), library: OpenLibrary(folder: folder))
        XCTAssertEqual(shelf.pageBuilds, 0)
        _ = shelf.page(id)
        XCTAssertEqual(shelf.pageBuilds, 1)
    }

    // MARK: Fix 14: a value kept per revision

    func testAMemoBuildsOncePerKey() {
        let memo = RevisionMemo<Int>()
        var built = 0
        func value(_ key: String) -> Int { memo.value(for: key) { built += 1; return built } }
        XCTAssertEqual(value("1|Example 1"), 1)
        XCTAssertEqual(value("1|Example 1"), 1)
        XCTAssertEqual(value("1|Example 1"), 1)
        XCTAssertEqual(built, 1, "three redraws, one build")
        XCTAssertEqual(value("2|Example 1"), 2, "the study's revision moved: built again")
        XCTAssertEqual(value("2|Example 2"), 3, "the place moved: built again")
        XCTAssertEqual(memo.builds, 3)
        // A value that is nil is kept too (words with no Greek).
        let optional = RevisionMemo<String?>()
        var asked = 0
        for _ in 0..<3 { XCTAssertNil(optional.value(for: "k") { asked += 1; return nil }) }
        XCTAssertEqual(asked, 1)
    }

    // MARK: Fixes 7 and 12: pictures decoded off the main thread

    func testAPictureDecodesOffTheMainThread() throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(data: nil, width: 10, height: 6, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 10, height: 6))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let decoded = expectation(description: "decoded on a worker")
        var found: ImageDecoding.Decoded?
        var onMain = true
        DispatchQueue.global(qos: .userInitiated).async {
            onMain = Thread.isMainThread
            found = ImageDecoding.decode(data as Data)
            decoded.fulfill()
        }
        wait(for: [decoded], timeout: 5)
        XCTAssertFalse(onMain)
        XCTAssertEqual(found?.image.width, 10)
        XCTAssertEqual(found?.image.height, 6)
        XCTAssertEqual(found?.points, CGSize(width: 10, height: 6), "no DPI: a pixel a point, as PlatformImage(data:) sizes it")
        XCTAssertNil(ImageDecoding.decode(Data("not a picture".utf8)))
        XCTAssertNil(ImageDecoding.decode(Data()))
    }

    // MARK: Fix 3: the Everything tab's gathering on a worker

    func testGatheringOnAWorkerFindsWhatTheMainActorDid() async throws {
        try makeLibrary()
        let library = OpenLibrary(folder: folder)
        let commentaries = library.commentaries(book: "Example", chapter: 1, start: 1, end: 1)
        XCTAssertEqual(commentaries.map(\.id), ["made-up", "other"])
        let sources = Citations.Sources(library: library, sermons: Sermons(folder: folder), vault: VaultData(folder: folder),
                                        books: Books(folder: folder), commentaries: commentaries)
        let onMain = Citations.gather(book: "Example", chapter: 1, start: 1, end: 1, from: sources)
        XCTAssertFalse(onMain.isEmpty)
        let later = await Citations.gatherLater(book: "Example", chapter: 1, start: 1, end: 1, library: library, words: [], folder: folder)
        XCTAssertEqual(later.map(\.id), onMain.map(\.id))
        XCTAssertEqual(later.map { $0.entries.map(\.id) }, onMain.map { $0.entries.map(\.id) })
        // Given the commentaries read already (Every work's), the same again.
        let given = await Citations.gatherLater(book: "Example", chapter: 1, start: 1, end: 1, library: library,
                                                commentaries: commentaries, words: [], folder: folder)
        XCTAssertEqual(given.map { $0.entries.map(\.id) }, onMain.map { $0.entries.map(\.id) })
    }

    // MARK: Fix 9: the catalog warmed on a worker

    @MainActor func testTheCatalogIsWarmedOnAWorkerOnce() async throws {
        try makeLibrary()
        let model = try makeModel()
        XCTAssertFalse(model.catalogReady, "nothing built at launch")
        let task = try XCTUnwrap(model.warmCatalog())
        XCTAssertNil(model.warmCatalog(), "one worker at a time")
        await task.value
        XCTAssertTrue(model.catalogReady)
        XCTAssertTrue(model.catalog.contains { $0.kind == .commentaries && $0.title == "A Made-up Commentary" })
        XCTAssertNil(model.warmCatalog(), "built: nothing to warm")
    }

    @MainActor func makeModel() throws -> AppModel {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let empty = folder.appending(path: "none")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "wol-speed-\(UUID().uuidString)"))
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults,
                             keepsArchive: false, vault: VaultData(folder: empty), openLibrary: OpenLibrary(folder: folder),
                             sermons: Sermons(folder: empty), classicBooks: Books(folder: empty))
        model.location = .init(book: "Example", chapter: 1)
        return model
    }
}
