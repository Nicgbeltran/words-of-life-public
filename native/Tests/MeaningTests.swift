import SQLite3
import XCTest

/// Search by meaning over notes and verses (Meaning.swift), with a stand-in for Ollama: each text's
/// vector says which of a few themes it mentions, so closeness is predictable.
final class MeaningTests: XCTestCase {
    var folder: URL!
    var embedded: [String] = []

    static let themes = ["grace", "law", "hope", "creation"]

    func fake(_ texts: [String]) async throws -> [[Float]] {
        embedded += texts
        return texts.map { text in
            let lower = text.lowercased()
            return VaultData.unit(Self.themes.map { lower.contains($0) ? 1 : 0.01 } + Array(repeating: 0, count: 300), dimensions: 304)
        }
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-meaning-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "meaning.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE vectors(kind TEXT, ident TEXT, revision TEXT, vec BLOB, PRIMARY KEY(kind, ident))", nil, nil, nil), SQLITE_OK)
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT INTO vectors VALUES('verse',?,'',?)", -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        // Verse vectors as server/meaning.py stores them: 256 float32 numbers.
        for (key, theme) in [("Romans|3|24", 0), ("Romans|7|12", 1), ("Romans|8|24", 2), ("Genesis|1|1", 3)] {
            var v = [Float](repeating: 0.01, count: 256)
            v[theme] = 1
            let unit = VaultData.unit(v, dimensions: 256)
            let data = unit.withUnsafeBufferPointer { Data(buffer: $0) }
            sqlite3_reset(statement)
            sqlite3_bind_text(statement, 1, key, -1, transient)
            _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32(data.count), transient) }
            XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testNotesAndVersesByMeaning() async throws {
        let meaning = Meaning(folder: folder, store: folder)
        let notes = [(uid: "a", revision: "a1", text: "Saved by grace alone"), (uid: "b", revision: "b1", text: "The law is holy"),
                     (uid: "c", revision: "c1", text: "Waiting in hope")]
        let found = try await meaning.search("free grace", notes: notes, limit: 2, embed: fake)
        XCTAssertEqual(found.notes.map(\.uid), ["a", found.notes[1].uid])
        XCTAssertGreaterThan(found.notes[0].score, 0.9)
        XCTAssertEqual(found.versesIndexed, 4)
        XCTAssertEqual(found.verses.first.map { "\($0.book) \($0.chapter):\($0.verse)" }, "Romans 3:24")
        XCTAssertEqual(embedded.count, 4)  // three notes, then the query with its instruction
        XCTAssertTrue(embedded.last?.hasPrefix(VaultData.instruction) == true)
        // Kept: only a changed note is embedded again, and a gone one is dropped.
        embedded = []
        let again = try await Meaning(folder: folder, store: folder).search(
            "the law", notes: [notes[0], (uid: "b", revision: "b2", text: "The law shows sin")], limit: 5, verses: false, embed: fake)
        XCTAssertEqual(embedded, ["The law shows sin", VaultData.instruction + "the law"])
        XCTAssertEqual(again.notes.map(\.uid), ["b", "a"])
        XCTAssertTrue(again.verses.isEmpty)
        XCTAssertEqual(Meaning.noteText(body: "**Bold** ![Handwritten note](drawing:x) ==mark==", reference: "Romans 8:1", quote: "no condemnation"),
                       "Bold mark\n(Romans 8:1: no condemnation)")
    }

    func testSermonPassagesOnceIndexed() async throws {
        let meaning = Meaning(folder: folder, store: folder)
        XCTAssertEqual(meaning.indexed("sermon"), 0)  // until `python3 -m server.meaning --sermons` runs
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "meaning.sqlite3").path, &db), SQLITE_OK)
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT INTO vectors VALUES('sermon',?,'',?)", -1, &statement, nil)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (hash, theme) in [("h-law", 1), ("h-hope", 2)] {
            var v = [Float](repeating: 0.01, count: 256)
            v[theme] = 1
            let data = VaultData.unit(v, dimensions: 256).withUnsafeBufferPointer { Data(buffer: $0) }
            sqlite3_reset(statement)
            sqlite3_bind_text(statement, 1, hash, -1, transient)
            _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32(data.count), transient) }
            XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
        }
        sqlite3_finalize(statement)
        sqlite3_close(db)
        XCTAssertEqual(meaning.indexed("sermon"), 2)
        let ranked = try await meaning.rank("a living hope", notes: [], kinds: ["sermon"], embed: fake)
        XCTAssertEqual(ranked["sermon"]?.map(\.ident), ["h-hope", "h-law"])
        XCTAssertNil(ranked["verse"])
    }

    /// The classic books' sections are ranked too, and many rankings at once share the caches
    /// safely (the Topic Guide's crashed on a corrupted cache, 2026-10-20, docs/lanes/library-topics.md).
    func testBookSectionsRankedAndRankingAtOnceIsSafe() async throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "meaning.sqlite3").path, &db), SQLITE_OK)
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT INTO vectors VALUES(?,?,'',?)", -1, &statement, nil)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for n in 0..<3000 {
            var v = [Float](repeating: 0.01, count: 256)
            v[n % 4] = 1
            let data = VaultData.unit(v, dimensions: 256).withUnsafeBufferPointer { Data(buffer: $0) }
            for kind in ["section", "topic"] {
                sqlite3_reset(statement)
                sqlite3_bind_text(statement, 1, kind, -1, transient)
                sqlite3_bind_text(statement, 2, "made-up|\(n)", -1, transient)
                _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32(data.count), transient) }
                XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
            }
        }
        sqlite3_finalize(statement)
        sqlite3_close(db)
        let meaning = Meaning(folder: folder, store: folder)
        // A pure stand-in: tasks at once share nothing in the test itself.
        let embed: @Sendable ([String]) async throws -> [[Float]] = { texts in
            texts.map { t in VaultData.unit(Self.themes.map { t.lowercased().contains($0) ? 1 : 0.01 } + Array(repeating: 0, count: 300),
                                            dimensions: 304) }
        }
        let results = try await withThrowingTaskGroup(of: Int.self) { group in
            for i in 0..<32 {
                group.addTask {
                    let ranked = try await meaning.rank(i % 2 == 0 ? "the law" : "a living hope \(i)", notes: [],
                                                        kinds: ["section", "topic", "verse"], limit: 5, embed: embed)
                    return ranked["section"]?.count ?? 0
                }
            }
            var counts: [Int] = []
            for try await n in group { counts.append(n) }
            return counts
        }
        XCTAssertEqual(results.count, 32)
        XCTAssertTrue(results.allSatisfy { $0 == 5 }, "each ranking has its five sections")
        let law = try await meaning.rank("the law", notes: [], kinds: ["section"], limit: 3, embed: embed)
        XCTAssertTrue(law["section"]?.allSatisfy { Int($0.ident.split(separator: "|")[1])! % 4 == 1 } ?? false, "the sections about the law")
    }
}
