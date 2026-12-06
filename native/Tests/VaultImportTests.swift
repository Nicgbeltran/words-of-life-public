import SQLite3
import SwiftData
import XCTest

/// Your own Obsidian writing into the study (VaultImport.swift), from the `imports` table
/// server/vault_import.py writes into vault.sqlite3 (tests/test_vault_daily.py checks that side),
/// against a made-up database in the same layout.
@MainActor
final class VaultImportTests: XCTestCase {
    var folder: URL!
    var container: ModelContainer!
    var library: Library!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-vault-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "vault.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE documents(id INTEGER PRIMARY KEY, path TEXT UNIQUE NOT NULL, kind TEXT NOT NULL, grp TEXT NOT NULL,
              collection TEXT NOT NULL, title TEXT NOT NULL, author TEXT, date TEXT, url TEXT, duration TEXT,
              topics TEXT NOT NULL DEFAULT '[]', body TEXT NOT NULL, plain TEXT NOT NULL, words INTEGER NOT NULL, ord INTEGER NOT NULL);
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE imports(doc INTEGER PRIMARY KEY, notebook TEXT NOT NULL, body TEXT NOT NULL, passages TEXT NOT NULL,
              passage TEXT, reason TEXT);
            INSERT INTO documents VALUES
              (1,'04 Research/Made-up grace.md','research','mine','04 Research','Made-up grace',NULL,'2026-01-02',NULL,NULL,'[]','x','Made-up words on grace.',40,1),
              (2,'90 Inbox/Made-up first.md','note','mine','Verse notes','Made-up first',NULL,NULL,NULL,NULL,'[]','x','First words.',3,2),
              (3,'07 Notebooks/Index.md','notebook','mine','Studies','Index',NULL,NULL,NULL,NULL,'[]','x','No Scripture.',2,3);
            INSERT INTO imports VALUES
              (1,'Research','**Made-up grace**\n\nOn grace.\n\n*From Obsidian: 04 Research/Made-up grace.md*',
               '[{"key":"Example|1|2|2","label":"Example 1:2","count":2,"text":"Another phrase of grace."},{"key":"Example|1|4|4","label":"Example 1:4","count":1,"text":"Grace and gracious words."}]',
               'Example|1|2|2',NULL),
              (2,'Verse notes','**Made-up first**\n\nFirst.\n\n*From Obsidian: 90 Inbox/Made-up first.md*',
               '[{"key":"Example|1|1|2","label":"Example 1:1–2","count":1,"text":"First phrase"}]','Example|1|1|2',NULL),
              (3,'Studies','**Index**\n\n*From Obsidian: 07 Notebooks/Index.md*','[]',NULL,'Names no passage to put it on');
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testYourWritingComesInOnItsPassage() throws {
        let vault = VaultData(folder: folder)
        let items = vault.importItems()
        XCTAssertEqual(items.map(\.card.title), ["Made-up grace", "Made-up first", "Index"])
        XCTAssertEqual(items[0].passages.map(\.label), ["Example 1:2", "Example 1:4"])
        XCTAssertEqual(items[0].passages[0].count, 2)
        XCTAssertEqual(items[2].reason, "Names no passage to put it on")
        let actions = StudyActions(context: container.mainContext, device: "Test")
        // The first on the other passage it cites, chosen; the index can't be placed.
        let report = VaultImport.bringIn([(items[0], "Example|1|4|4"), (items[1], nil), (items[2], nil)], library: library, actions: actions)
        XCTAssertEqual(report.added, 2)
        XCTAssertEqual(report.problems, ["Index: Names no passage to put it on"])
        let notes = actions.fetch(Note.self).sorted { $0.start < $1.start }
        XCTAssertEqual(notes.map { "\($0.start)-\($0.end) \($0.startOffset)" }, ["1-2 0", "4-4 0"])
        XCTAssertEqual(notes[1].quote, "Grace and gracious words.")  // whole verses
        XCTAssertTrue(actions.body(notes[1]).hasSuffix("*From Obsidian: 04 Research/Made-up grace.md*"))
        let notebooks = actions.fetch(Notebook.self).map(\.name).sorted()
        XCTAssertEqual(notebooks, ["Research", "Verse notes"])
        XCTAssertEqual(actions.tags(of: notes[0].uid).map(\.name), ["Obsidian"])
        // Again: those already in are left alone and found by the file they came from.
        XCTAssertEqual(Set(VaultImport.broughtIn(actions).keys), ["04 Research/Made-up grace.md", "90 Inbox/Made-up first.md"])
        let again = VaultImport.bringIn([(items[0], nil), (items[1], nil)], library: library, actions: actions)
        XCTAssertEqual([again.added, again.already], [0, 2])
        XCTAssertEqual(actions.fetch(Note.self).count, 2)
        // A notebook already there (any case) is used, not made again.
        try actions.trash(notes[1])
        _ = VaultImport.bringIn([(items[0], nil)], library: library, actions: actions)
        XCTAssertEqual(actions.fetch(Notebook.self).count, 2)
    }
}
