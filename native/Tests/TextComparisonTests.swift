import SQLite3
import SwiftData
import XCTest

/// Text Comparison (Model/TextComparison.swift): the word diff on made-up sentences (no Bible's
/// words), the % difference, the options, the verses of several versions at NASB95's numbers, and
/// the versions chosen. Then stepping the page through the Bibles that have its chapter
/// (BibleSwitcher.swift's `stepBible`) on a scratch library of made-up versions.
final class TextComparisonTests: XCTestCase {
    typealias T = TextComparison

    /// The pieces written compactly: same words plain, {+added+}, [-left out-], [-base-]{+own+}.
    func show(_ r: T.Result) -> String {
        r.pieces.map { piece -> String in
            switch piece {
            case .same(let words): return words.joined(separator: " ")
            case .differs(let words, let base):
                return (base.isEmpty ? "" : "[-\(base.joined(separator: " "))-]") + (words.isEmpty ? "" : "{+\(words.joined(separator: " "))+}")
            }
        }.joined(separator: " ")
    }

    func testTheSameWordsDifferInNothing() {
        let r = T.compare(base: "The small lamp stood on the table.", other: "The small lamp stood on the table.")
        XCTAssertEqual(r.difference, 0)
        XCTAssertEqual(r.pieces, [.same(["The", "small", "lamp", "stood", "on", "the", "table."])])
        XCTAssertEqual(r.marks, 0)
    }

    func testAWordForAnotherIsColouredWithTheBasesWords() {
        let r = T.compare(base: "the quick brown fox jumps", other: "the slow brown fox leaps")
        XCTAssertEqual(show(r), "the [-quick-]{+slow+} brown fox [-jumps-]{+leaps+}")
        // Two words unmatched on each side, of ten words in all.
        XCTAssertEqual(r.difference, 40)
        XCTAssertEqual(r.marks, 2)
    }

    func testWordsAddedAndLeftOut() {
        let r = T.compare(base: "a b c d", other: "a c d e")
        XCTAssertEqual(show(r), "a [-b-] c d {+e+}")
        XCTAssertEqual(r.difference, 25)
        // A dot where the base's words are left out; none where words are only added.
        XCTAssertEqual(r.marks, 1)
        XCTAssertEqual(T.compare(base: "one two", other: "").difference, 100)
        XCTAssertEqual(T.compare(base: "", other: "").difference, 0)
        XCTAssertEqual(T.compare(base: "red green", other: "blue yellow").difference, 100)
    }

    func testCapitalsPunctuationAndMarksAreIgnoredOrNot() {
        let base = "The Keeper said, “Come in.”", other = "the KEEPER said come in"
        XCTAssertEqual(T.compare(base: base, other: other).difference, 0)
        var options = T.Options()
        options.ignoreCase = false
        XCTAssertEqual(show(T.compare(base: base, other: other, options: options)), "[-The Keeper-]{+the KEEPER+} said [-“Come-]{+come+} in")
        options = T.Options()
        options.ignorePunctuation = false
        XCTAssertEqual(show(T.compare(base: base, other: other, options: options)), "the KEEPER [-said, “Come in.”-]{+said come in+}")
        // Accents and marks: a café is a cafe unless marks count.
        XCTAssertEqual(T.compare(base: "a naïve café", other: "a naive cafe").difference, 0)
        options = T.Options()
        options.ignoreMarks = false
        XCTAssertEqual(T.compare(base: "a naïve café", other: "a naive cafe", options: options).difference, 67)
        // One kind of apostrophe.
        options = T.Options()
        options.ignorePunctuation = false
        XCTAssertEqual(T.compare(base: "don’t go", other: "don't go", options: options).difference, 0)
    }

    func testAMarkStandingAloneJoinsTheWordBefore() {
        let words = T.words("first — second ¶ third")
        XCTAssertEqual(words.map(\.text), ["first —", "second ¶", "third"])
        XCTAssertEqual(words.map(\.key), ["first", "second", "third"])
        XCTAssertEqual(T.words("— first").map(\.text), ["— first"])
        var options = T.Options()
        options.ignorePunctuation = false
        XCTAssertEqual(T.words("first — second", options: options).map(\.text), ["first", "—", "second"])
    }

    func testVersesOfSeveralVersionsAtTheBasesNumbers() {
        let base = [1: "one two three", 2: "four five", 4: "eight nine"]
        let a = T.Version(id: "A", short: "A", name: "Made-up A", verses: [1: "one two three", 2: "four six", 3: "seven", 4: "eight nine"],
                          own: [2: "Example 1:3"])
        let b = T.Version(id: "B", short: "B", name: "Made-up B", verses: [1: "one three"])
        let c = T.Version(id: "C", short: "C", name: "Made-up C", verses: [9: "far away"])
        let found = T.blocks(first: 1, last: 5, base: base, versions: [a, b, c], options: .init())
        // C has none of these verses: named once, given no rows.
        XCTAssertEqual(found.absent.map(\.id), ["C"])
        // Verse 5 no text has; verse 3 the base hasn't (its source is missing it) but A has.
        XCTAssertEqual(found.blocks.map(\.verse), [1, 2, 3, 4])
        let v1 = found.blocks[0]
        XCTAssertEqual(v1.rows.map(\.id), ["A", "B"])
        XCTAssertEqual(v1.rows[0].result?.difference, 0)
        XCTAssertEqual(v1.rows[1].result?.difference, 20)
        let v2 = found.blocks[1]
        XCTAssertEqual(v2.rows[0].own, "Example 1:3")
        XCTAssertEqual(v2.rows[0].result?.difference, 50)
        // B hasn't verse 2: no text, nothing filled from another.
        XCTAssertNil(v2.rows[1].text)
        XCTAssertNil(v2.rows[1].result)
        let v3 = found.blocks[2]
        XCTAssertNil(v3.base)
        XCTAssertEqual(v3.rows[0].text, "seven")
        XCTAssertNil(v3.rows[0].result, "nothing to compare with where the base's source is missing the verse")
        XCTAssertTrue(T.blocks(first: 3, last: 2, base: base, versions: [a], options: .init()).blocks.isEmpty)
    }

    func testTheVersionsChosenAndKept() {
        let offered = ["ESV", "BSB", "KJV", "ASV", "WEB", "YLT"]
        // Before any is chosen, the usual handful the library holds.
        XCTAssertEqual(T.chosen("", offered: offered, base: "NASB95"), ["BSB", "KJV", "ASV", "YLT", "ESV"])
        // Never the base.
        XCTAssertEqual(T.chosen("", offered: offered, base: "ESV"), ["BSB", "KJV", "ASV", "YLT"])
        // Only those the library offers.
        XCTAssertEqual(T.chosen("WEB,GONE", offered: offered, base: "NASB95"), ["WEB"])
        var kept = T.toggled("WEB", in: "", offered: offered, base: "NASB95")
        XCTAssertEqual(kept, "ESV,BSB,KJV,ASV,WEB,YLT")
        kept = T.toggled("ESV", in: kept, offered: offered, base: "NASB95")
        XCTAssertEqual(kept, "BSB,KJV,ASV,WEB,YLT")
        // Every one turned off keeps none (not the usual ones back).
        kept = "KJV"
        kept = T.toggled("KJV", in: kept, offered: offered, base: "NASB95")
        XCTAssertEqual(T.chosen(kept, offered: offered, base: "NASB95"), [])
    }

    func testALongVerseIsQuick() {
        // A long made-up verse against a reworded one: the table is words × words.
        let base = (1...150).map { "w\($0)" }.joined(separator: " ")
        let other = (1...150).map { $0 % 7 == 0 ? "x\($0)" : "w\($0)" }.joined(separator: " ")
        measure { _ = T.compare(base: base, other: other) }
        XCTAssertEqual(T.compare(base: base, other: other).marks, 21)
    }
}

/// Stepping the page through the Bibles that have its chapter (⌥⌘← ⌥⌘→, BibleSwitcher.swift), and
/// reading versions for the comparison, on a scratch library of made-up versions.
@MainActor
final class BibleCycleTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var folder: URL!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-cycle-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        // FIRST and THIRD have Example 1; SECOND has another book only.
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE bible(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT, notes TEXT,
              PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
            CREATE TABLE bible_numbers(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, native TEXT);
            INSERT INTO sources VALUES('FIRST','translation','First Made-up Version','FIRST','made up',3,0),
              ('SECOND','translation','Second Made-up Version','SECOND','made up',1,1),
              ('THIRD','translation','Third Made-up Version','THIRD','made up',2,2);
            INSERT INTO bible VALUES('FIRST','Example',1,1,'Made-up first words.',NULL,NULL),
              ('FIRST','Example',1,2,'Another made-up phrase of grace.',NULL,NULL),
              ('FIRST','Example',1,4,'Made-up fourth.',NULL,NULL),
              ('SECOND','Elsewhere',1,1,'Not this chapter.',NULL,NULL),
              ('THIRD','Example',1,1,'Third''s first.',NULL,NULL),
              ('THIRD','Example',1,2,'Third''s second.',NULL,NULL);
            INSERT INTO bible_numbers VALUES('THIRD','Example',1,2,'Example 1:3');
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

    func testTheCycleIsTheBiblesWithTheChapter() {
        let model = makeModel()
        XCTAssertEqual(model.openLibrary.biblesWithChapter(book: "Example", chapter: 1), ["FIRST", "THIRD"])
        XCTAssertEqual(model.bibleCycle(), ["NASB95", "FIRST", "THIRD"])
    }

    func testStepsKeepTheVersesAndComeBackToNASB95() throws {
        let model = makeModel()
        model.selection = .init(start: 2, end: 2, startOffset: 3, endOffset: 9)
        model.stepBible(1)
        XCTAssertEqual(model.readerOptions.bible, "FIRST")
        // The same verse, whole: words chosen in NASB95's wording mean nothing in another's.
        XCTAssertEqual(model.selection, .init(start: 2, end: 2))
        XCTAssertTrue(model.message?.contains("2 of 3") == true, model.message ?? "")
        model.stepBible(1)
        XCTAssertEqual(model.readerOptions.bible, "THIRD", "SECOND hasn't the chapter and is passed over")
        model.stepBible(1)
        XCTAssertEqual(model.readerOptions.bible, "", "after the last, NASB95 again")
        model.stepBible(-1)
        XCTAssertEqual(model.readerOptions.bible, "THIRD")
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 1))
    }

    func testFromABibleWithoutTheChapterTheNextIsTheFirst() {
        let model = makeModel()
        model.location = .init(book: "Example", chapter: 1)
        model.readBible("SECOND")  // chosen elsewhere; it hasn't this chapter, so NASB95 shows
        model.stepBible(1)
        XCTAssertEqual(model.readerOptions.bible, "FIRST", "from a Bible not in the cycle, the first after NASB95")
    }

    func testVersionsAreReadForComparingAtNASB95sNumbers() throws {
        let model = makeModel()
        let third = try XCTUnwrap(model.openLibrary.comparisonText(book: "Example", chapter: 1, source: "THIRD"))
        XCTAssertEqual(third.verses, [1: "Third's first.", 2: "Third's second."])
        XCTAssertEqual(third.own, [2: "Example 1:3"])
        XCTAssertNil(model.openLibrary.comparisonText(book: "Example", chapter: 1, source: "SECOND"))
        // Against NASB95's own verses, read from the device's library: verse 3 is missing in the source.
        let nasb = try XCTUnwrap(model.library.chapter("Example", 1))
        let base = Dictionary(uniqueKeysWithValues: nasb.verses.filter { !$0.missing }.map { ($0.number, $0.text) })
        let first = try XCTUnwrap(model.openLibrary.comparisonText(book: "Example", chapter: 1, source: "FIRST"))
        let found = TextComparison.blocks(first: 1, last: 4, base: base, versions: [first, third], options: .init())
        XCTAssertEqual(found.blocks.map(\.verse), [1, 2, 4])
        // "Another phrase of grace." against "Another made-up phrase of grace.": one word added of nine.
        XCTAssertEqual(found.blocks[1].rows[0].result?.pieces,
                       [.same(["Another"]), .differs(words: ["made-up"], base: []), .same(["phrase", "of", "grace."])])
        XCTAssertEqual(found.blocks[1].rows[0].result?.difference, 11)
        XCTAssertNil(found.blocks[2].rows[1].text, "THIRD hasn't verse 4")
    }
}
