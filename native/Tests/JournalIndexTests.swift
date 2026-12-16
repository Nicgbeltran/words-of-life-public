import SQLite3
import SwiftData
import XCTest

/// Lane journal-speed (docs/lanes/journal-speed.md): the pieces table is indexed by session and by place, so a
/// journal of five years is read from the index, not by walking 1.1 GB; and the index is in the schema's
/// fingerprint, so a study from before it is copied before SwiftData migrates it.
@MainActor
final class JournalIndexTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "journal-index-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The model asks for the five indexes (the chapter's since lane ipad-2x), and a store it makes has them on the pieces table. Before the lane it
    /// had none, and every read scoped by session or place walked every row.
    func testThePiecesTableIsIndexedBySessionAndPlace() throws {
        let schema = Schema(StudySchema.models)
        let entity = try XCTUnwrap(schema.entitiesByName["WritingPiece"])
        // Each index leads with its kind: "binary" for an `#Index` of key paths.
        XCTAssertEqual(Set(entity.indices), [["binary", "sessionUID", "noteUID"], ["binary", "placeUID"], ["binary", "sessionUID", "pageUID"], ["binary", "uid"],
                                             ["binary", "book", "chapter"]])

        let url = folder.appending(path: "Study.store")
        do {
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
            let context = ModelContext(container)
            let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
            context.insert(WritingPiece(placeKind: "leaf", placeUID: "a-leaf", anchor: anchor, space: "drawing-1000", elements: [], device: "test"))
            try context.save()
        }
        let indexes = Self.indexColumns(url, table: "ZWRITINGPIECE")
        XCTAssertTrue(indexes.contains(["ZSESSIONUID", "ZNOTEUID"]), "an index on the session and the note: \(indexes)")
        XCTAssertTrue(indexes.contains(["ZPLACEUID"]), "an index on the place: \(indexes)")
        XCTAssertTrue(indexes.contains(["ZSESSIONUID", "ZPAGEUID"]), "an index on the session and the page: \(indexes)")
        XCTAssertTrue(indexes.contains(["ZUID"]), "an index on the uid: \(indexes)")
        XCTAssertTrue(indexes.contains(["ZBOOK", "ZCHAPTER"]), "an index on the chapter: \(indexes)")
    }

    /// A study recorded by a build from before the indexes is copied before the build with them opens it: the
    /// fingerprint names each model's indexes. Before the lane the fingerprint was the same with or without them,
    /// so SwiftData would have migrated the store with no copy kept.
    func testTheFingerprintNamesTheIndexesSoAStudyFromBeforeIsCopiedFirst() throws {
        let schema = Schema(StudySchema.models)
        let now = Store.fingerprint(schema)
        // As a build before the indexes wrote it: every model and attribute, no index.
        let before = now.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
        XCTAssertNotEqual(before, now, "the indexes are in the fingerprint")
        XCTAssertTrue(now.contains("[binary+book+chapter,binary+placeUID,binary+sessionUID+noteUID,binary+sessionUID+pageUID,binary+uid]"), "the pieces' five indexes, by name")

        let store = folder.appending(path: "Study.store")
        try Data("made-up store".utf8).write(to: store)
        try before.write(to: Store.schemaFile(store), atomically: true, encoding: .utf8)
        Store.copyBeforeSchemaChange(store, schema: schema)
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Backups").path).filter { $0.hasPrefix("before-schema-") }
        XCTAssertEqual(copies.count, 1, "the study is copied before it is migrated")

        // A study already recorded with them is not copied again.
        try now.write(to: Store.schemaFile(store), atomically: true, encoding: .utf8)
        Store.copyBeforeSchemaChange(store, schema: schema)
        let again = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Backups").path).filter { $0.hasPrefix("before-schema-") }
        XCTAssertEqual(again.count, 1, "no second copy")
    }

    /// A hash modifier, the way to force a migration SwiftData wouldn't make by itself, changes the fingerprint too,
    /// so that migration also takes the copy first. Before, the fingerprint named only each attribute's name and type.
    func testAHashModifierIsInTheFingerprint() {
        let plain = Store.fingerprint(Schema([FingerprintProbe.self]))
        let modified = Store.fingerprint(Schema([FingerprintProbeModified.self]))
        XCTAssertTrue(modified.contains("#journal-speed-probe"), modified)
        XCTAssertFalse(plain.contains("#"), plain)
    }

    /// The pieces' `sessionUID` carries the hash modifier that makes a study from before the indexes migrate and get
    /// them: an index alone left the version hash as it was, and the five-years seed opened by the indexed build kept
    /// no index (2026-12-06). Before, `sessionUID` had none. Changed with the chapter's index (lane ipad-2x), so a
    /// study that has the first four migrates once more and gets it.
    func testThePiecesSessionCarriesTheHashModifierThatBuildsTheIndexes() {
        let fingerprint = Store.fingerprint(Schema(StudySchema.models))
        XCTAssertNotNil(fingerprint.range(of: #"WritingPiece\([^)]*sessionUID:[^,)]*#ipad-2x-indexes"#, options: .regularExpression), fingerprint)
    }

    /// Each index's columns on `table`, read from the store file read-only.
    static func indexColumns(_ url: URL, table: String) -> Set<[String]> {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }
        // The container just closed may still hold the file for a moment: wait for it rather than read "busy" as no
        // indexes (all four checks failed once in a full run, 2026-12-06, and passed alone).
        sqlite3_busy_timeout(db, 5_000)
        func rows(_ sql: String, column: Int32) -> [String] {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(statement) }
            var found: [String] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                if let text = sqlite3_column_text(statement, column) { found.append(String(cString: text)) }
            }
            return found
        }
        var result: Set<[String]> = []
        for name in rows("PRAGMA index_list(\(table))", column: 1) {
            result.insert(rows("PRAGMA index_info(\"\(name)\")", column: 2))
        }
        return result
    }
}

/// Two made-up models for the fingerprint test: the same attribute, one with a hash modifier.
@Model
final class FingerprintProbe {
    var name: String?
    init() {}
}

@Model
final class FingerprintProbeModified {
    @Attribute(hashModifier: "journal-speed-probe") var name: String?
    init() {}
}
