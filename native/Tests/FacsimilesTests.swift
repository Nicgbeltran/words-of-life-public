import CryptoKit
import SQLite3
import XCTest

/// The scanned books' index and the WEB recording's list (server/facsimiles.py writes
/// facsimiles.sqlite3), against a small made-up database in the same layout.
final class FacsimilesTests: XCTestCase {
    var folder: URL!
    var facsimiles: Facsimiles!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-facsimiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "facsimiles.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE info(key TEXT PRIMARY KEY, value TEXT);
            CREATE TABLE facsimiles(id TEXT PRIMARY KEY, ord INTEGER, title TEXT, short TEXT, author TEXT, edition TEXT, about TEXT,
              licence TEXT, source TEXT, file TEXT, pages INTEGER, bytes INTEGER, sha256 TEXT, searchable INTEGER, opens TEXT);
            CREATE TABLE pages(facsimile TEXT, page INTEGER, label TEXT, PRIMARY KEY(facsimile, page));
            CREATE TABLE contents(facsimile TEXT, ord INTEGER, depth INTEGER, title TEXT, page INTEGER, label TEXT, key TEXT);
            CREATE TABLE entries(facsimile TEXT, kind TEXT, key TEXT, title TEXT, page INTEGER, last INTEGER, certain INTEGER);
            CREATE TABLE audio(ord INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, file TEXT, bytes INTEGER, sha256 TEXT, seconds REAL);
            INSERT INTO facsimiles VALUES
              ('moulton-milligan', 0, 'A Made-up Vocabulary', 'MM', 'Someone', '1914', 'about', 'Public domain', 'src', 'facsimile-moulton-milligan.pdf', 40, 100, '', 1, 'Greek word'),
              ('gesenius-kautzsch-cowley', 1, 'A Made-up Grammar', 'GKC', 'Someone', '1910', 'about', 'Public domain', 'src', 'facsimile-gesenius-kautzsch-cowley.pdf', 30, 100, '', 1, '§'),
              ('charles-pseudepigrapha', 2, 'Made-up Pseudepigrapha', 'Charles', 'Someone', '1913', 'about', 'Public domain', 'src', 'facsimile-charles-pseudepigrapha.pdf', 30, 100, '', 1, 'work and chapter');
            INSERT INTO pages VALUES ('moulton-milligan', 0, 'v'), ('moulton-milligan', 3, '1'), ('moulton-milligan', 4, '2'),
              ('moulton-milligan', 6, '3'), ('moulton-milligan', 7, '4'), ('gesenius-kautzsch-cowley', 10, '139'),
              ('charles-pseudepigrapha', 20, '191');
            INSERT INTO contents VALUES ('moulton-milligan', 0, 0, 'General Introduction', 0, 'v', NULL),
              ('moulton-milligan', 1, 1, 'Αα', 3, '1', 'α'), ('gesenius-kautzsch-cowley', 0, 3, 'Piʿēl and Puʿal', 10, '139', '52'),
              ('charles-pseudepigrapha', 0, 1, '1 Enoch (Charles)', 18, '189', '1-enoch');
            INSERT INTO entries VALUES ('moulton-milligan', 'strong', 'G3056', 'λόγος', 6, 6, 1),
              ('moulton-milligan', 'strong', 'G3056G', 'λόγος', 6, 6, 1), ('moulton-milligan', 'strong', 'G3057', 'λόγχη', 6, 7, 0),
              ('moulton-milligan', 'strong', 'G3004', 'λέγω', 4, 4, 1),
              ('gesenius-kautzsch-cowley', 'section', '52', '§ 52. Piʿēl and Puʿal', 10, 10, 1),
              ('gesenius-kautzsch-cowley', 'section', '84a', '§ 84a. Nouns derived from the Simple Stem', 12, 12, 1),
              ('charles-pseudepigrapha', 'work', '1-enoch', '1 Enoch', 18, 29, 1),
              ('charles-pseudepigrapha', 'chapter', '1-enoch 2', '1 Enoch 2', 19, 19, 1),
              ('charles-pseudepigrapha', 'chapter', '1-enoch 10', '1 Enoch 10', 21, 22, 0),
              ('charles-pseudepigrapha', 'chapter', '1-enoch 6', '1 Enoch 6', 20, 20, 1),
              ('charles-pseudepigrapha', 'chapter', 'testament-levi 3', 'Testament of Levi 3', 25, 25, 1);
            INSERT INTO info VALUES ('audio_title', 'World English Bible'), ('audio_reader', 'David Williams'), ('audio_base', 'https://example.org/web/');
            INSERT INTO audio VALUES (0, 'Malachi', 4, '39_Malachi_04.mp3', 5, 'x', 60.5), (1, 'Matthew', 1, '40_Matt_01.mp3', 7, 'y', 300),
              (2, 'Matthew', 2, '40_Matt_02.mp3', 9, 'z', 240), (3, 'John', 1, '43_John_01.mp3', 3, 'w', 330);
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
        facsimiles = Facsimiles(folder: folder)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testWorksAndTheirFiles() throws {
        XCTAssertTrue(facsimiles.isAvailable)
        XCTAssertEqual(facsimiles.works().map(\.id), ["moulton-milligan", "gesenius-kautzsch-cowley", "charles-pseudepigrapha"])
        let mm = try XCTUnwrap(facsimiles.work("moulton-milligan"))
        XCTAssertTrue(mm.searchable)
        XCTAssertNil(facsimiles.url(of: mm))  // not on this device yet
        try Data("%PDF".utf8).write(to: folder.appending(path: mm.file))
        XCTAssertNotNil(facsimiles.url(of: mm))
    }

    func testPrintedPages() {
        XCTAssertEqual(facsimiles.page("moulton-milligan", printed: "1"), 3)
        XCTAssertEqual(facsimiles.page("moulton-milligan", printed: "V"), 0)
        // Page 3 is printed on scan page 6: an unnumbered page (a plate) sits at 5.
        XCTAssertEqual(facsimiles.page("moulton-milligan", printed: "3"), 6)
        // A page past the last numbered one is counted on from it.
        XCTAssertEqual(facsimiles.page("moulton-milligan", printed: "6"), 9)
        XCTAssertNil(facsimiles.page("moulton-milligan", printed: "99"))
        XCTAssertEqual(facsimiles.label("moulton-milligan", page: 4), "2")
    }

    func testGreekWords() {
        let places = facsimiles.places(strong: "G3056")
        XCTAssertEqual(places.count, 1)  // G3056 and G3056G on the same page show once
        XCTAssertEqual(places.first?.printed, "3")
        XCTAssertEqual(places.first?.pageLabel(facsimiles), "p. 3")
        let unsure = facsimiles.places(strong: "G3057").first
        XCTAssertEqual(unsure?.certain, false)
        XCTAssertEqual(unsure.map { $0.pageLabel(facsimiles) }, "pp. 3–4")
        XCTAssertEqual(Facsimiles.plainGreek("Λόγος"), "λογοσ")
        XCTAssertEqual(facsimiles.places(lemmaStartingWith: "λογ", in: "moulton-milligan", most: 5).map(\.title), ["λόγος", "λόγχη"])
    }

    func testSectionsChaptersAndTypedPlaces() {
        XCTAssertEqual(facsimiles.section("gesenius-kautzsch-cowley", "§ 52")?.page, 10)
        XCTAssertEqual(facsimiles.find("gesenius-kautzsch-cowley", "84a")?.page, 12)
        XCTAssertEqual(facsimiles.find("gesenius-kautzsch-cowley", "139")?.page, 10)
        XCTAssertEqual(facsimiles.find("charles-pseudepigrapha", "1 Enoch 6")?.page, 20)
        XCTAssertEqual(facsimiles.find("charles-pseudepigrapha", "Testament of Levi 3:4")?.page, 25)
        XCTAssertEqual(facsimiles.find("charles-pseudepigrapha", "Enoch")?.page, 18)
        XCTAssertEqual(facsimiles.chapters(of: "1-enoch").map(\.key), ["1-enoch 2", "1-enoch 6", "1-enoch 10"])
        XCTAssertEqual(Facsimiles.charlesKey("The Book of Jubilees 21"), "jubilees 21")
        XCTAssertEqual(Facsimiles.charlesKey("Levi 2"), "testament-levi 2")
        XCTAssertNil(Facsimiles.charlesKey("Hezekiah 4"))
        XCTAssertEqual(facsimiles.contents("charles-pseudepigrapha").first?.printed, "189")  // the contents row's own label where the page has none
    }

    func testGeseniusForAVerbsForm() {
        XCTAssertEqual(Facsimiles.gkcSections(forCode: "HVpw3ms"), ["52", "49", "111"])  // piel, consecutive imperfect
        XCTAssertEqual(Facsimiles.gkcSections(forCode: "HVqp3ms"), ["43", "44", "106"])   // qal perfect
        XCTAssertEqual(Facsimiles.gkcSections(forCode: "HC/Vhv2ms"), ["53", "46", "110"])  // with a conjunction
        XCTAssertEqual(Facsimiles.gkcSections(forCode: "HNcmsa"), [])                       // a noun
        XCTAssertEqual(Facsimiles.gkcSections(forCode: "AVqp3ms"), [])                      // Aramaic
    }

    func testTheQueue() throws {
        let audio = ChapterAudio(facsimiles.audioChapters())
        XCTAssertEqual(facsimiles.audioInfo()["audio_reader"], "David Williams")
        let malachi = try XCTUnwrap(audio.chapter(book: "Malachi", chapter: 4))
        // On from the Old Testament's last chapter into Matthew, and back.
        XCTAssertEqual(audio.neighbour(of: malachi, 1)?.id, "Matthew 1")
        XCTAssertNil(audio.neighbour(of: malachi, -1))
        let john = try XCTUnwrap(audio.chapter(book: "John", chapter: 1))
        XCTAssertNil(audio.neighbour(of: john, 1))
        XCTAssertEqual(audio.books().map(\.book), ["Malachi", "Matthew", "John"])
        XCTAssertEqual(audio.books()[1].chapters, 2)
        XCTAssertEqual(audio.books()[1].seconds, 540)
        XCTAssertEqual(ChapterAudio.time(330), "5:30")
        XCTAssertEqual(ChapterAudio.time(3725), "1:02:05")
        XCTAssertEqual(ChapterAudio.source(john, base: "https://example.org/web/")?.absoluteString, "https://example.org/web/43_John_01.mp3")
    }

    func testFetchedFilesAreCheckedKeptAndRemoved() throws {
        let store = folder.appending(path: "Audio")
        let bytes = Data("abc".utf8)
        let sha = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let good = ChapterAudio.Chapter(book: "John", chapter: 1, file: "43_John_01.mp3", bytes: 3, sha256: sha, seconds: 1)
        let audio = ChapterAudio([good, ChapterAudio.Chapter(book: "John", chapter: 2, file: "43_John_02.mp3", bytes: 4, sha256: sha, seconds: 1)])
        // A file that doesn't match the Mac's SHA-256 is thrown away.
        let bad = folder.appending(path: "bad.tmp")
        try Data("abd".utf8).write(to: bad)
        XCTAssertThrowsError(try ChapterAudio.keep(bad, as: good, in: store))
        XCTAssertFalse(FileManager.default.fileExists(atPath: bad.path))
        XCTAssertNil(ChapterAudio.file(good, in: store))
        // One that does is kept, out of the backup.
        let fetched = folder.appending(path: "good.tmp")
        try bytes.write(to: fetched)
        let kept = try ChapterAudio.keep(fetched, as: good, in: store)
        XCTAssertEqual(ChapterAudio.file(good, in: store), kept)
        XCTAssertEqual(try kept.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(audio.missing(audio.book("John"), in: store).map(\.chapter), [2])
        XCTAssertEqual(audio.downloaded(in: store).first?.have, 1)
        XCTAssertEqual(audio.remove(book: "John", from: store), 1)
        XCTAssertTrue(audio.downloaded(in: store).isEmpty)
    }
}
