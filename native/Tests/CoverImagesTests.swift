import CoreGraphics
import ImageIO
import SQLite3
import UniformTypeIdentifiers
import XCTest

/// The Library's cover images (CoverImages.swift, coverimages.sqlite3; lane library-covers) on a made-up
/// file: which key a work shows, shared images for a set, the source card, labels for Mine and single
/// sermons, and labels everywhere when the file isn't there.
final class CoverImagesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "covers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A made-up 30 × 45 picture, as a JPEG.
    private func jpeg(_ red: CGFloat) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 30, height: 45, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: red, green: 0.3, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 30, height: 45))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// As server/cover_images.py writes it: two images, one shared by a set, one by a sermon source's card.
    private func makeFile() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: CoverImages.fileName).path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE images(id INTEGER PRIMARY KEY, jpeg BLOB NOT NULL, width INTEGER, height INTEGER, provider TEXT, source TEXT);
            CREATE TABLE covers(work TEXT PRIMARY KEY, image INTEGER NOT NULL);
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
            """, nil, nil, nil), SQLITE_OK)
        for (id, red) in [(1, 0.9), (2, 0.1)] {
            var statement: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, "INSERT INTO images(id,jpeg,width,height,provider,source) VALUES (?,?,30,45,'made-up','')", -1, &statement, nil), SQLITE_OK)
            let bytes = try jpeg(red)
            sqlite3_bind_int(statement, 1, Int32(id))
            _ = bytes.withUnsafeBytes { sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32(bytes.count), nil) }
            XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
            sqlite3_finalize(statement)
        }
        XCTAssertEqual(sqlite3_exec(db, """
            INSERT INTO covers VALUES('commentary:made-up-study',1),('source:made-up-study-charts',1),
              ('book:made-up-classic',2),('from:Made-up Feed',2);
            """, nil, nil, nil), SQLITE_OK)
    }

    private func work(_ id: String, _ kind: Catalog.Kind, from: String? = nil, aliases: [String] = [],
                      opens: Catalog.Opens = .about("made up")) -> Catalog.Work {
        Catalog.Work(id: id, kind: kind, title: "Made-up " + id, author: "", when: "", aliases: aliases, from: from, opens: opens)
    }

    func testKeysAndSharedImages() throws {
        try makeFile()
        let covers = CoverImages(folder: folder)
        XCTAssertTrue(covers.isAvailable)
        XCTAssertEqual(covers.keys(), ["commentary:made-up-study", "source:made-up-study-charts", "book:made-up-classic", "from:Made-up Feed"])
        let notes = try XCTUnwrap(covers.image("commentary:made-up-study"))
        let charts = try XCTUnwrap(covers.image("source:made-up-study-charts"))
        XCTAssertEqual(notes.id, charts.id, "a set shares one image, read once")
        XCTAssertNotNil(ImageDecoding.decode(notes.jpeg), "the bytes are a picture")
        XCTAssertNotEqual(covers.image("book:made-up-classic")?.id, notes.id)
        XCTAssertNil(covers.image("book:no-such-work"))
    }

    func testWhichKeyAWorkShows() throws {
        try makeFile()
        let keys = CoverImages(folder: folder).keys()
        XCTAssertEqual(CoverImages.key(for: work("commentary:made-up-study", .studyBibles), in: keys), "commentary:made-up-study")
        // The vault's copy of a classic: one work, its image under the other edition's id.
        let vaultCopy = work("vault:Made-up Classic", .books, aliases: ["book:made-up-classic"])
        XCTAssertEqual(CoverImages.key(for: vaultCopy, in: keys), "book:made-up-classic")
        XCTAssertNil(CoverImages.key(for: work("book:nothing-found", .books), in: keys), "no image: the drawn label")
        XCTAssertNil(CoverImages.key(for: work("mine:3", .mine), in: keys), "his own writing keeps its label")
        // A single sermon carries its source card's key, and shows it only on the card.
        let page = Reading.PageID(book: Reading.BookID(kind: .vault, id: "Made-up Feed"), key: "made-up.md", number: 1)
        var sermon = work("preached:vault:Made-up Feed#made-up.md", .sermons, from: "Made-up Feed", opens: .sermon(page))
        sermon.coverImage = CoverImages.key(for: sermon, in: keys)
        XCTAssertEqual(sermon.coverImage, "from:Made-up Feed")
        XCTAssertNil(sermon.shownCoverImage, "a sermon's own cover keeps its title on its label")
        var other = work("preached:vault:Other Feed#x.md", .sermons, from: "Other Feed", opens: .sermon(page))
        other.coverImage = CoverImages.key(for: other, in: keys)
        XCTAssertNil(other.coverImage, "a source with no image: its card keeps the label")
        let card = try XCTUnwrap(Catalog.foldingSermons([sermon]).first)
        XCTAssertEqual(card.id, "from:Made-up Feed")
        XCTAssertEqual(card.shownCoverImage, "from:Made-up Feed", "the source's card shows its image")
    }

    func testNoFileMeansLabels() {
        let covers = CoverImages(folder: folder)
        XCTAssertFalse(covers.isAvailable)
        XCTAssertTrue(covers.keys().isEmpty)
        XCTAssertNil(covers.image("commentary:made-up-study"))
        XCTAssertNil(CoverImages.key(for: work("commentary:made-up-study", .studyBibles), in: covers.keys()))
        XCTAssertTrue(ReferenceSync.files.contains(CoverImages.fileName), "the iPad and iPhone get the file")
        XCTAssertEqual(LibraryFiles.label(CoverImages.fileName), "cover images")
        let scanned = LibraryFiles.scan(folder)
        XCTAssertFalse(scanned.missing.contains(CoverImages.fileName), "no cover images is labels, never \"not ready\"")
        XCTAssertFalse(scanned.here.contains(CoverImages.fileName))
    }

    @MainActor
    func testDecodedOnceAndKeptBySharedImage() async throws {
        try makeFile()
        CoverImageCache.reset()
        let covers = CoverImages(folder: folder)
        XCTAssertNil(CoverImageCache.cached("commentary:made-up-study"))
        let notes = await CoverImageCache.load("commentary:made-up-study", from: covers)
        XCTAssertNotNil(notes)
        XCTAssertNotNil(CoverImageCache.cached("commentary:made-up-study"), "scrolled back to: shown at once")
        let charts = await CoverImageCache.load("source:made-up-study-charts", from: covers)
        XCTAssertTrue(notes === charts, "one decoded image for the set")
        let missing = await CoverImageCache.load("book:no-such-work", from: covers)
        XCTAssertNil(missing)
        CoverImageCache.reset()
    }

    /// A rebuild while the app is open (add_book.py, a hint) shows the key's new picture, never the old one or
    /// another work's (the review of lane library-covers: ids were row numbers and the cache trusted them).
    @MainActor
    func testARebuiltFileShowsItsNewPicture() async throws {
        try makeFile()
        CoverImageCache.reset()
        let saved = SQLiteReader.recheck
        SQLiteReader.recheck = 0
        defer { SQLiteReader.recheck = saved; CoverImageCache.reset() }
        let covers = CoverImages(folder: folder)
        let before = await CoverImageCache.load("commentary:made-up-study", from: covers)
        let classic = await CoverImageCache.load("book:made-up-classic", from: covers)
        XCTAssertFalse(before === classic)
        // Rebuilt beside and renamed over, as server/cover_images.py publishes it: the study's key now shows image 2.
        let fresh: URL = folder.appending(path: "rebuilt")
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        let original: URL = folder
        folder = fresh
        try makeFile()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(fresh.appending(path: CoverImages.fileName).path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "UPDATE covers SET image = 2 WHERE work = 'commentary:made-up-study'", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        _ = try FileManager.default.replaceItemAt(original.appending(path: CoverImages.fileName),
                                                  withItemAt: fresh.appending(path: CoverImages.fileName))
        folder = original
        let after = await CoverImageCache.load("commentary:made-up-study", from: covers)
        XCTAssertTrue(after === classic, "the key's picture now, decoded once for both keys")
        XCTAssertTrue(CoverImageCache.cached("commentary:made-up-study") === classic)
    }

    /// The cache bounds memory: past its limit the image used longest ago goes, and the covers on screen keep
    /// nothing of their own (LibraryCoverImage reads the cache as it draws).
    @MainActor
    func testTheCacheKeepsAtMostItsLimit() async throws {
        try makeFile()
        CoverImageCache.reset()
        let saved = CoverImageCache.limit
        CoverImageCache.limit = 1
        defer { CoverImageCache.limit = saved; CoverImageCache.reset() }
        let covers = CoverImages(folder: folder)
        _ = await CoverImageCache.load("commentary:made-up-study", from: covers)
        _ = await CoverImageCache.load("book:made-up-classic", from: covers)
        XCTAssertEqual(CoverImageCache.count, 1)
        XCTAssertNil(CoverImageCache.cached("commentary:made-up-study"), "the one used longest ago went")
        XCTAssertNotNil(CoverImageCache.cached("book:made-up-classic"))
        let back = await CoverImageCache.load("commentary:made-up-study", from: covers)
        XCTAssertNotNil(back, "and comes back when shown again")
    }
}
