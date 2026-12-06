import PDFKit
import SQLite3
import SwiftData
import XCTest

/// A Bible without the chapter shows NASB95 and says so in one wording (lane Data honest, W1-31): the
/// toast on choosing it and a tab's title never name a Bible that isn't on the page. Made-up Bibles in
/// a scratch library.sqlite3; none of it is any translation's text.
@MainActor
final class BibleCoverageTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var folder: URL!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-coverage-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        // HAS has the Example book; LACKS has only another book (as the JPS has no Romans).
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE bible(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT, notes TEXT,
              PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
            INSERT INTO sources VALUES('HAS','translation','A Made-up Version','HAS','made up',1,0),
              ('LACKS','translation','A Partial Made-up Version','LACKS','made up',1,1);
            INSERT INTO bible VALUES('HAS','Example',1,1,'Made-up words.',NULL,NULL),
              ('LACKS','Elsewhere',1,1,'Made-up words elsewhere.',NULL,NULL);
            CREATE TABLE gaps(source TEXT, book TEXT, kind TEXT);
            INSERT INTO gaps VALUES('made-up-commentary','Example','book'),('made-up-commentary','Elsewhere','introduction');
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

    func testTheWording() {
        XCTAssertEqual(BibleCoverage.missing("JPS", book: "Romans", part: "Old Testament"), "JPS has no Romans (Old Testament only) · NASB95 here")
        XCTAssertEqual(BibleCoverage.missing("LACKS", book: "Example"), "LACKS has no Example · NASB95 here")
        XCTAssertEqual(BibleCoverage.gap("K&D", book: "Song of Solomon"), "K&D has no Song of Solomon in this edition.")
    }

    func testKnownGapsAndCutIntroductionsAreKnown() {
        let library = OpenLibrary(folder: folder)
        XCTAssertTrue(library.hasGap(source: "made-up-commentary", book: "Example"))
        XCTAssertFalse(library.hasGap(source: "made-up-commentary", book: "Elsewhere"))
        XCTAssertTrue(library.introductionCutShort(source: "made-up-commentary", book: "Elsewhere"))
        XCTAssertFalse(library.introductionCutShort(source: "made-up-commentary", book: "Example"))
        // A library built before the lane has no gaps table: nothing is claimed.
        XCTAssertFalse(OpenLibrary(folder: FileManager.default.temporaryDirectory.appending(path: "wol-none-\(UUID().uuidString)"))
            .hasGap(source: "made-up-commentary", book: "Example"))
    }

    func testABibleWithoutTheChapterIsNeverNamedOverNASB95() {
        let model = makeModel()
        XCTAssertTrue(model.openLibrary.bible("HAS", has: "Example"))
        XCTAssertFalse(model.openLibrary.bible("LACKS", has: "Example"))
        // Choosing it: the page is NASB95, and the toast says so (it said "LACKS on the page").
        model.readBible("LACKS")
        XCTAssertFalse(model.showsOtherBible)
        // (Its part of the Bible, from OpenLibrary.coverage, sits in brackets before the dot.)
        XCTAssertEqual(model.message?.hasPrefix("LACKS has no Example"), true, model.message ?? "")
        XCTAssertEqual(model.message?.hasSuffix(" · NASB95 here"), true, model.message ?? "")
        model.readBible("HAS")
        XCTAssertEqual(model.message?.hasPrefix("HAS on the page"), true)
        // A tab of its own: never "LACKS · Example 1", never the same title as a real NASB95 tab.
        XCTAssertEqual(model.title(of: .bibleTab("LACKS")), "NASB95 · Example 1 (LACKS has no Example)")
        XCTAssertEqual(model.title(of: .bibleTab("HAS")), "HAS · Example 1")
    }
}

/// Strong's scans searchable (lane Data honest, W1-51): the invisible text layer server/facsimiles.py
/// lays under a page image is what the scan search finds, on the right page and over its own letters.
@MainActor
final class FacsimileTextLayerTests: XCTestCase {
    func testTheScanSearchFindsARecognisedWordOnItsPage() throws {
        let url = try XCTUnwrap(Bundle(for: FacsimileTextLayerTests.self).url(forResource: "facsimile-text-layer", withExtension: "pdf"))
        // As the scan search asks it (FacsimileHost.search: case and marks ignored).
        let document = try XCTUnwrap(PDFDocument(url: url))
        let search = { (text: String) in document.findString(text, withOptions: [.caseInsensitive, .diacriticInsensitive]) }
        let found = search("prolegomena")
        XCTAssertEqual(found.compactMap { $0.pages.first.map(document.index(for:)) }, [1], "the word is on the second page")
        let bounds = try XCTUnwrap(found.first?.bounds(for: try XCTUnwrap(document.page(at: 1))))
        // Placed over its own letters: a fifth of the page across, half way down (in PDF points from the bottom).
        XCTAssertEqual(bounds.minX, 0.2 * 200 * 72 / 100, accuracy: 3)
        XCTAssertEqual(bounds.midY, 300 * 72 / 100 * (1 - 0.52), accuracy: 6)
        XCTAssertTrue(search("λόγος").isEmpty, "Greek has no place in the layer's font: left out, never guessed")
    }
}

/// Side by side's fourth Bible (lane Data honest, W1-31): refused, and the reason said as text.
final class SideBySideLimitTests: XCTestCase {
    func testTheAddPillsAreOffOnlyWhenThreeAreOnAndAnotherCouldBeAdded() {
        let all: [Renderings.Bible] = [.nasb95, .esv, .niv, .bsb]
        XCTAssertTrue(Renderings.compareIsFull([.nasb95, .esv, .niv], available: all))
        XCTAssertFalse(Renderings.compareIsFull([.nasb95, .esv], available: all))
        XCTAssertFalse(Renderings.compareIsFull([.nasb95, .esv, .niv], available: [.nasb95, .esv, .niv]), "nothing left to add: nothing to say")
        XCTAssertEqual(Renderings.compareFullReason, "Three at most: turn one off")
    }
}
