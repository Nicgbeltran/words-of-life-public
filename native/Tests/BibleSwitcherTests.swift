import SQLite3
import SwiftData
import XCTest

/// The Bible on the page (BibleSwitcher.swift, decision 66): another translation as the page's only
/// text, NASB95's marks and notes by verse on it, words selected there marked on NASB95's whole
/// verses, a new note begun with them. A made-up Bible ("MADE") in a scratch library.sqlite3; none
/// of it is any translation's text.
@MainActor
final class BibleSwitcherTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var folder: URL!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-bibles-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        // As server/library.py writes them; MADE has a fifth verse NASB95's chapter hasn't.
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE bible(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT, notes TEXT,
              PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
            INSERT INTO sources VALUES('MADE','translation','A Made-up Version','MADE','made up',5,-1),
              ('OTHER','translation','Another Made-up Version','OTHER','made up',1,0),
              ('LXX','septuagint','Made-up Septuagint','LXX','made up',0,0);
            INSERT INTO bible VALUES('MADE','Example',1,1,'Made-up words of the first verse.','A Made-up Heading',NULL),
              ('MADE','Example',1,2,'Made-up second words of grace.',NULL,'["Or made up"]'),
              ('MADE','Example',1,3,'A third that the study lacks.',NULL,NULL),
              ('MADE','Example',1,4,'Made-up fourth words.',NULL,'["Greek made up", "Or other"]'),
              ('MADE','Example',1,5,'A fifth verse.',NULL,NULL),
              ('OTHER','Example',1,1,'Other words.',NULL,NULL);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             openLibrary: OpenLibrary(folder: folder))
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testTheLibrarysBiblesAreTheChoices() {
        let model = makeModel()
        XCTAssertEqual(model.openLibrary.readingChoices().map(\.id), ["MADE", "OTHER"])
        let chapter = model.openLibrary.bibleChapter(book: "Example", chapter: 1, source: "MADE")
        XCTAssertEqual(chapter?.verses.count, 5)
        XCTAssertEqual(chapter?.headings[1], ["A Made-up Heading"])
        XCTAssertEqual(chapter?.notes[4], ["Greek made up", "Or other"])
        XCTAssertNil(model.openLibrary.bibleChapter(book: "Example", chapter: 2, source: "MADE"))
        XCTAssertNil(model.openLibrary.bibleChapter(book: "Example", chapter: 1, source: "LXX"))
    }

    func testAnotherBibleIsThePagesOnlyText() throws {
        let model = makeModel()
        XCTAssertFalse(model.showsOtherBible)
        XCTAssertEqual(model.pageBibleName, "NASB95")
        model.readBible("MADE")
        XCTAssertEqual(model.readerOptions.bible, "MADE")
        XCTAssertTrue(model.showsOtherBible)
        XCTAssertEqual(model.pageBibleName, "MADE")
        let chapter = try XCTUnwrap(model.chapter)
        let layout = model.layout(chapter, dark: false).layout
        XCTAssertTrue(layout.text.string.contains("Made-up second words of grace."))
        XCTAssertFalse(layout.text.string.contains("Another phrase of grace."), "NASB95's words aren't on the page")
        XCTAssertTrue(layout.text.string.contains("A Made-up Heading"))
        // Its footnotes are letters after their verses, a, b, c in the chapter.
        let extras = AppModel.extras(of: try XCTUnwrap(model.shownBible), book: "Example")
        XCTAssertEqual(extras.verses[2]?.notes.map(\.letter), ["a"])
        XCTAssertEqual(extras.verses[4]?.notes.map(\.letter), ["b", "c"])
        XCTAssertEqual(extras.verses[4]?.notes.first?.offset, ("Made-up fourth words." as NSString).length)
        // NASB95 again; the choice is a view setting of this device's.
        model.readBible("NASB95")
        XCTAssertEqual(model.readerOptions.bible, "")
        XCTAssertFalse(model.showsOtherBible)
        XCTAssertTrue(model.layout(chapter, dark: false).layout.text.string.contains("Another phrase of grace."))
    }

    func testMarksAndNotesShowByVerse() throws {
        let model = makeModel()
        let chapter = try XCTUnwrap(model.chapter)
        // A highlight on two NASB95 words of verse 2, a note on verse 4.
        try model.actions.highlight(StudyActions.anchor(in: chapter, start: 2, end: 2, startOffset: 8, endOffset: 14), color: "gold")
        _ = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 4, end: 4), body: "A made-up note")
        model.changed()
        model.readBible("MADE")
        let layout = model.layout(chapter, dark: false).layout
        let verse2 = try XCTUnwrap(layout.verseRanges[2])
        // The whole of MADE's verse 2 is tinted.
        var tinted = 0
        layout.text.enumerateAttribute(.backgroundColor, in: verse2) { value, range, _ in if value != nil { tinted += range.length } }
        XCTAssertEqual(tinted, verse2.length)
        // Verse 4 has its pen.
        XCTAssertTrue(layout.targets.contains(.notes(4)))
    }

    func testWordsSelectedThereAreMarkedOnNASB95sWholeVerses() throws {
        let model = makeModel()
        model.readBible("MADE")
        model.selection = .init(start: 2, end: 2, startOffset: 8, endOffset: 20)
        let anchor = try XCTUnwrap(model.selectedAnchor())
        XCTAssertEqual([anchor.resource, anchor.reference], ["NASB95", "Example 1:2"])
        XCTAssertEqual([anchor.startOffset, anchor.endOffset], [0, ("Another phrase of grace." as NSString).length])
        XCTAssertEqual(anchor.quote, "Another phrase of grace.")
        // Copy gives MADE's words, with their Bible.
        XCTAssertEqual(model.selectionCopy()?.plain, "second words\nExample 1:2 MADE")
        // Share quote… sends the same: that Bible's words with its name (source and edition kept).
        XCTAssertEqual(model.plainQuote(), "second words\nExample 1:2 MADE")
        // A new note is on NASB95's verse and begins with those words.
        model.noteOnSelection()
        let editing = try XCTUnwrap(model.editing)
        XCTAssertEqual(editing.anchor.reference, "Example 1:2")
        XCTAssertEqual(editing.body, "second words\nExample 1:2 MADE\n\n")
        // A highlight from there goes on the whole NASB95 verse.
        try model.actions.highlight(anchor, color: "blue")
        let mark = try XCTUnwrap(model.marksInChapter().first)
        XCTAssertEqual([mark.start, mark.end, mark.startOffset], [2, 2, 0])
        // A verse NASB95's chapter hasn't (MADE's fifth) is marked on the last it has.
        model.selection = .init(start: 4, end: 5)
        XCTAssertEqual(model.selectedAnchor()?.reference, "Example 1:4")
        // A verse missing in the study can't be marked.
        model.selection = .init(start: 3, end: 3)
        XCTAssertNil(model.selectedAnchor())
    }

    func testNASB95UnderAnotherBiblesVerses() throws {
        let model = makeModel()
        model.readBible("MADE")
        model.readerOptions.parallel = "NASB95"
        let under = try XCTUnwrap(model.besideText("Example", 1))
        XCTAssertEqual(under.short, "NASB95")
        XCTAssertEqual(under.verses[2], "Another phrase of grace.")
        XCTAssertNil(under.verses[3], "a missing verse isn't put under")
        XCTAssertEqual(model.pageBibleName, "MADE · with NASB95")
        // Back on NASB95, NASB95 under itself would repeat it: it goes.
        model.readBible("")
        XCTAssertEqual(model.readerOptions.parallel, "")
        // The same Bible under itself shows nothing.
        model.readBible("MADE")
        model.readerOptions.parallel = "MADE"
        XCTAssertNil(model.besideText("Example", 1))
    }

    func testClaudeOpensAPassageInABible() throws {
        let model = makeModel()
        let run = { (ops: [[String: Any]]) in
            ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "show it in MADE", "ops": ops], name: "test", model: model)
        }
        var report = run([["op": "open", "passage": "Example 1:2", "bible": "MADE", "under": "NASB95"]])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual([model.readerOptions.bible, model.readerOptions.parallel], ["MADE", "NASB95"])
        XCTAssertEqual(model.selection?.start, 2)
        report = run([["op": "open", "bible": "NASB95"]])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(model.readerOptions.bible, "")
        report = run([["op": "open", "bible": "NOPE"]])
        XCTAssertFalse(report.problems.isEmpty)
        XCTAssertEqual(model.readerOptions.bible, "")
        // In a Bible tab of its own (decision 116): NASB95's tab stays.
        report = run([["op": "open", "bible": "MADE", "tab": true]])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        // The Bible tabs (the window's other tabs, Today and Notes, are tabs too since decision 118).
        XCTAssertEqual(model.readerTabs.filter(\.isBible), [.bible, .bibleTab("MADE")])
        XCTAssertEqual(model.readerOptions.bible, "MADE")
        XCTAssertEqual(model.bible(of: .bible), AppModel.studyBible)
        model.close(.bibleTab("MADE"))
    }

    /// A Bible numbered otherwise (decision 73's bible_numbers: the Vulgate's Psalm 22 at Psalm 23) on
    /// the page: read at NASB95's verses, its own numbers named above them, NASB95's marks by verse.
    func testABibleNumberedOtherwiseKeepsMarksByVerse() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE bible_numbers(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, native TEXT,
              PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
            INSERT INTO bible_numbers VALUES('MADE','Example',1,1,'Example 2:1'),('MADE','Example',1,2,'Example 2:2');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let model = makeModel()
        let chapter = try XCTUnwrap(model.chapter)
        try model.actions.highlight(StudyActions.anchor(in: chapter, start: 2, end: 2, startOffset: 8, endOffset: 14), color: "gold")
        model.changed()
        model.readBible("MADE")
        XCTAssertEqual(model.shownBible?.own[1], "MADE: Example 2:1–2")
        let layout = model.layout(chapter, dark: false).layout
        XCTAssertTrue(layout.text.string.contains("MADE: Example 2:1–2"))
        let verse2 = try XCTUnwrap(layout.verseRanges[2])
        var tinted = 0
        layout.text.enumerateAttribute(.backgroundColor, in: verse2) { value, range, _ in if value != nil { tinted += range.length } }
        XCTAssertEqual(tinted, verse2.length, "the highlight covers MADE's whole verse 2, NASB95's verse 2")
        model.selection = .init(start: 1, end: 1)
        XCTAssertEqual(model.selectedAnchor()?.reference, "Example 1:1", "marked on NASB95's numbers, not the text's own")
    }

    /// The Septuagint on the page: read at NASB95's verses through its map, its own numbers named.
    func testTheSeptuagintOnThePage() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE lxx(book TEXT, chapter INTEGER, verse INTEGER, greek TEXT, english TEXT, updated TEXT, PRIMARY KEY(book, chapter, verse));
            CREATE TABLE lxx_map(book TEXT, chapter INTEGER, verse INTEGER, lxx_book TEXT, lxx_chapter INTEGER, lxx_verse INTEGER, score REAL);
            INSERT INTO lxx VALUES('PSA',22,1,'made-up greek','Made-up Septuagint one.',NULL),('PSA',22,2,'more greek','Made-up Septuagint two.',NULL);
            INSERT INTO lxx_map VALUES('Example',1,1,'PSA',22,1,0.9),('Example',1,2,'PSA',22,2,0.9);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let model = makeModel()
        XCTAssertEqual(model.openLibrary.readingChoices().map(\.id), ["MADE", "OTHER", "LXX"])
        model.readBible("LXX")
        let page = try XCTUnwrap(model.shownBible)
        XCTAssertEqual(page.verses[2], "Made-up Septuagint two.")
        XCTAssertEqual(page.own[1], "LXX: Psalm 22:1–2")
        let layout = model.layout(try XCTUnwrap(model.chapter), dark: false).layout
        XCTAssertTrue(layout.text.string.contains("Made-up Septuagint one."))
        model.selection = .init(start: 2, end: 2)
        XCTAssertEqual(model.selectedAnchor()?.reference, "Example 1:2")
    }

    func testArrangementsKeepTheBibleOnThePage() throws {
        let setup = StudyArrangement.Setup(parallel: "NASB95", bible: "MADE")
        let back = try JSONDecoder().decode(StudyArrangement.Setup.self, from: Data(StudyArrangement.json(setup).utf8))
        XCTAssertEqual(back.bible, "MADE")
        XCTAssertEqual(back.summary(name: { $0 }), "MADE on the page · NASB95 under each verse")
        // An arrangement saved before there was a Bible to choose opens on NASB95.
        let old = try JSONDecoder().decode(StudyArrangement.Setup.self, from: Data(#"{"parallel":"MADE"}"#.utf8))
        XCTAssertEqual(old.bible, "")
    }
}
