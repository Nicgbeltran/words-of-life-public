import CoreText
import PDFKit
import SwiftData
import XCTest

/// Books a person adds with Add a Book… (lane own-books, docs/lanes/own-books.md): read once on the
/// device into the books file's format, their references checked against the chapter, kept in the
/// study under a uid from the file, indexed per device, archived without their file, restored from
/// their pages whatever happens to the file.
@MainActor
final class OwnBooksTests: XCTestCase {
    var container: ModelContainer!
    var folder: URL!
    /// What an AppModel made in a test reads from. Kept for the whole run (as ClaudeOpsTests keeps its own):
    /// the model's background reads outlive the test, and a library freed under them crashed the next test
    /// ("illegal multi-threaded access to database connection") in two release gates on 2026-12-01.
    private static var keptAlive: [AnyObject] = []

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-own-books-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        SQLiteReader.recheck = 0
    }

    override func tearDown() async throws {
        // The folder isn't deleted here: a reader opened on its files reads on in the background after
        // the test, and deleting them under it ("vnode unlinked while in use", then "illegal
        // multi-threaded access to database connection") crashed a later test in the zones gate of
        // 2026-12-02. They are small, in the temporary folder, which macOS clears.
        SQLiteReader.recheck = 2
    }

    var actions: StudyActions { StudyActions(context: container.mainContext) }

    /// A Bible of three books for the scanner, and their verse counts.
    let context = OwnBookReader.Context(
        books: [.init(name: "Genesis", chapters: 50), .init(name: "Romans", chapters: 16), .init(name: "Jude", chapters: 1)],
        check: VerseCheck(last: ["Genesis": [1: 31, 2: 25], "Romans": [8: 39, 9: 33, 16: 27], "Jude": [1: 25]]))

    // MARK: Checking references

    func testVerseCheckDropsAVerseTheChapterHasntAndCutsARangeAtItsEnd() {
        let check = context.check
        XCTAssertEqual(check.span(PassageRef(book: "Romans", chapter: 8, verse: 28))?.start, 8028)
        XCTAssertNil(check.span(PassageRef(book: "Romans", chapter: 8, verse: 40)), "Romans 8 has 39 verses")
        XCTAssertNil(check.span(PassageRef(book: "Romans", chapter: 30, verse: 1)), "Romans has no chapter 30")
        let cut = check.span(PassageRef(book: "Romans", chapter: 8, verse: 38, endVerse: 70))
        XCTAssertEqual(cut?.finish, 8039, "a range stops at the chapter's last verse")
        let across = check.span(PassageRef(book: "Romans", chapter: 8, verse: 38, endChapter: 9, endVerse: 5))
        XCTAssertEqual(across?.finish, 9005)
        let whole = check.span(PassageRef(book: "Romans", chapter: 8))
        XCTAssertEqual(whole.map { [$0.start, $0.finish] }, [8001, 8999], "a whole chapter is verse 1 to 999")
    }

    // MARK: Reading pages into a book

    private func line(_ text: String, size: Double = 11, page: Int, italic: Bool = false) -> OwnBookReader.Line {
        OwnBookReader.Line(runs: [(text, italic)], size: size, page: page)
    }

    /// Pages as a PDF gives them: a running head and a page number on each, chapters by "Chapter n".
    private func pages() -> [[OwnBookReader.Line]] {
        // Each page's own words (a real book's lines don't repeat from page to page; a running head does).
        let words = ["mercy", "truth", "light", "peace", "faith", "hope"]
        return (0..<6).map { p in
            let w = words[p]
            var lines = [line("THE BOOK OF GRACE", size: 9, page: p)]
            if p % 2 == 0 { lines.append(line("Chapter \(p / 2 + 1)", size: 16, page: p)) }
            lines.append(line("This is a line about \(w) that runs nearly the whole width of the page for the reader", page: p))
            lines.append(line("and it goes on about \(w), as Romans 8:28 says and Romans 8:99 doesn't, and as Jude 3 asks of us, conse-", page: p))
            lines.append(line("quently \(w) ends here.", page: p))
            lines.append(line("\(p + 1)", size: 9, page: p))
            return lines
        }
    }

    func testPagesBecomeChaptersAndParagraphsWithoutRunningHeadsOrPageNumbers() {
        let book = OwnBookReader.assemble(pages: pages(), outline: [], context: context, split: nil)
        XCTAssertEqual(book.split, .headings)
        XCTAssertEqual(book.sections.map(\.title), ["Chapter 1", "Chapter 2", "Chapter 3"])
        let text = book.sections.flatMap(\.blocks).map(\.plain).joined(separator: "\n")
        XCTAssertFalse(text.contains("THE BOOK OF GRACE"), "the running head is dropped")
        XCTAssertFalse(book.sections.flatMap(\.blocks).contains { $0.plain == "1" || $0.plain == "2" }, "page numbers are dropped")
        XCTAssertTrue(text.contains("consequently mercy ends here."), "a hyphen at a line's end is rejoined")
    }

    func testReferencesAreLinkedOnlyWhenTheChapterHasTheVerse() throws {
        let book = OwnBookReader.assemble(pages: pages(), outline: [], context: context, split: nil)
        let refs = book.sections.flatMap(\.blocks).flatMap(\.spans).compactMap { span -> OpenLibrary.Ref? in
            if case .ref(_, let r) = span { return r } else { return nil }
        }
        XCTAssertTrue(refs.contains { $0.book == "Romans" && $0.start == 8028 })
        XCTAssertTrue(refs.contains { $0.book == "Jude" && $0.start == 1003 }, "a single-chapter book's number is a verse")
        XCTAssertFalse(refs.contains { $0.start == 8099 }, "Romans 8:99 stays words")
        XCTAssertEqual(book.references, refs.count)
    }

    func testRunsOfPagesWhenAskedAndNoHeadings() {
        let book = OwnBookReader.assemble(pages: pages(), outline: [], context: context, split: .pages)
        XCTAssertEqual(book.split, .pages)
        XCTAssertEqual(book.sections.first?.title, "Pages 1–6")
    }

    /// A small PDF with text on each page and an outline (bookmarks).
    private func makePDF(_ pages: [String], outline: [(String, Int)]) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        let pdf = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        for text in pages {
            pdf.beginPDFPage(nil)
            let attributed = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attributed), CFRange(location: 0, length: 0),
                                                 CGPath(rect: box.insetBy(dx: 72, dy: 72), transform: nil), nil)
            CTFrameDraw(frame, pdf)
            pdf.endPDFPage()
        }
        // The outline as Core Graphics writes it (PDFKit's write drops an outline set on a document it read).
        let children: [[String: Any]] = outline.map { [kCGPDFOutlineTitle as String: $0.0, kCGPDFOutlineDestination as String: $0.1 + 1] }
        CGPDFContextSetOutline(pdf, [kCGPDFOutlineChildren as String: children] as CFDictionary)
        pdf.closePDF()
        return data as Data
    }

    func testAPDFIsSplitByItsOwnOutline() throws {
        let data = try makePDF([
            "The Grace of God\nThe first chapter begins here and tells how Romans 8:28 comforts the believer in every trial.",
            "The Hope of Glory\nThe second chapter looks to Romans 8:18 and the glory that is to be revealed.",
        ], outline: [("The Grace of God", 0), ("The Hope of Glory", 1)])
        let book = try OwnBookReader.read(data, fileName: "my-book.pdf", context: context)
        XCTAssertEqual(book.kind, .pdf)
        XCTAssertEqual(book.split, .outline)
        XCTAssertEqual(book.sections.map(\.title), ["The Grace of God", "The Hope of Glory"])
        XCTAssertGreaterThanOrEqual(book.references, 2)
        XCTAssertFalse(book.sections[0].blocks.map(\.plain).joined().hasPrefix("The Grace of God"), "the title line isn't repeated as text")
    }

    func testAnEPUBIsReadInSpineOrderAndAProtectedOneIsRefused() throws {
        let container = """
            <?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
            """
        let opf = """
            <?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/">
            <metadata><dc:title>Morning Thoughts</dc:title><dc:creator>A. Writer</dc:creator></metadata>
            <manifest><item id="a" href="one.xhtml" media-type="application/xhtml+xml"/><item id="b" href="two.xhtml" media-type="application/xhtml+xml"/></manifest>
            <spine><itemref idref="b"/><itemref idref="a"/></spine></package>
            """
        func chapter(_ title: String, _ text: String) -> Data {
            Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h1>\(title)</h1><p>\(text) <em>Selah</em>.</p></body></html>".utf8)
        }
        let epub = StoredZip.archive([("mimetype", Data("application/epub+zip".utf8)), ("META-INF/container.xml", Data(container.utf8)),
                                      ("OEBPS/content.opf", Data(opf.utf8)), ("OEBPS/one.xhtml", chapter("First", "Read Romans 8:28.")),
                                      ("OEBPS/two.xhtml", chapter("Second", "And Jude 3 too."))])
        let book = try OwnBookReader.read(epub, fileName: "thoughts.epub", context: context)
        XCTAssertEqual(book.title, "Morning Thoughts")
        XCTAssertEqual(book.author, "A. Writer")
        XCTAssertEqual(book.sections.map(\.title), ["Second", "First"], "the spine's order, not the manifest's")
        XCTAssertEqual(book.references, 2)
        XCTAssertTrue(book.sections[0].blocks[0].spans.contains(.italic("Selah")))

        let locked = StoredZip.archive([("META-INF/encryption.xml", Data(#"<encryption><EncryptedData><CipherReference URI="OEBPS/one.xhtml"/></EncryptedData></encryption>"#.utf8)),
                                        ("META-INF/container.xml", Data(container.utf8))])
        XCTAssertThrowsError(try OwnBookReader.read(locked, fileName: "locked.epub", context: context)) { error in
            XCTAssertEqual(error as? OwnBookReader.Failure, .protected)
        }
    }

    func testABooksPagesRoundTripThroughTheBooksFileFormat() throws {
        let book = OwnBookReader.assemble(pages: pages(), outline: [], context: context, split: nil)
        let content = OwnBooks.Content(book: book)
        let back = try XCTUnwrap(OwnBooks.Content.decoded(content.encoded()))
        XCTAssertEqual(back, content)
        // The reader's own decoder reads the body Python's way.
        XCTAssertEqual(Sermons.blocks(back.sections[0].body).map(\.plain), book.sections[0].blocks.map(\.plain))
    }

    // MARK: The index

    private func addedBook(title: String = "The Book of Grace", fileBytes: Data = Data("file one".utf8)) throws -> String {
        let book = OwnBookReader.assemble(pages: pages(), outline: [], context: context, split: nil)
        return try actions.addOwnBook(book, title: title, author: "A. Writer", fileName: "grace.pdf", file: fileBytes,
                                      fileSHA: OwnBookReader.sha256(fileBytes))
    }

    func testAnOwnBookIsFoundByPassageSearchAndPlaceAndItsIDsSurviveARebuild() throws {
        let uid = try addedBook()
        let url = OwnBooksIndex.url(store: folder)
        try OwnBooksIndex.write(actions.ownBookEntries(), to: url)
        let books = Books(folder: folder.appending(path: "no-library"), ownIndex: url)
        XCTAssertTrue(books.isAvailable)
        XCTAssertEqual(books.books().map(\.id), [uid])
        let onRomans = books.forPassage(book: "Romans", chapter: 8, start: 28, end: 28)
        XCTAssertEqual(onRomans.first?.book.id, uid)
        XCTAssertGreaterThan(books.count(book: "Romans", chapter: 8, start: 28, end: 28), 0)
        XCTAssertFalse(books.search("mercy").isEmpty)
        let first = try XCTUnwrap(books.sectionID(book: uid, ord: 0))
        XCTAssertLessThan(first, 0, "own books' section ids never meet the library's")
        XCTAssertEqual(books.section(first)?.row.title, "Chapter 1")
        // A rebuild (another book arriving) keeps every id.
        _ = try addedBook(title: "Another", fileBytes: Data("file two".utf8))
        try OwnBooksIndex.write(actions.ownBookEntries(), to: url)
        XCTAssertEqual(books.sectionID(book: uid, ord: 0), first)
        XCTAssertEqual(books.books().count, 2)
    }

    func testADebugStoresIndexIsBesideItsOwnStore() {
        let scratch = folder.appending(path: "scratch-store")
        XCTAssertTrue(OwnBooksIndex.url(store: scratch).path.hasPrefix(scratch.path))
    }

    // MARK: One book per file, every copy changed together

    func testTheSameFileIsOneBookAndComesBackFromTrashWithoutBeingReadAgain() throws {
        let uid = try addedBook()
        try actions.trashOwnBook(uid)
        XCTAssertTrue(actions.ownBookEntries().isEmpty, "a book in Trash isn't indexed")
        // Added again: no second record, and back from Trash (the reader isn't called: this passes a book of nothing).
        let empty = OwnBookReader.Book(title: "", author: "", kind: .pdf, sections: [], split: .whole, pages: 0, warnings: [])
        let again = try actions.addOwnBook(empty, title: "", author: "", fileName: "grace.pdf", file: Data("file one".utf8),
                                           fileSHA: OwnBookReader.sha256(Data("file one".utf8)))
        XCTAssertEqual(again, uid)
        XCTAssertEqual(actions.ownBookCopies(uid).count, 1)
        XCTAssertEqual(actions.ownBookEntries().first.flatMap { OwnBooks.Content.decoded($0.content) }?.sections.count, 3,
                       "its pages are the first reading's")
    }

    func testRenameTrashAndRestoreChangeEveryCopyAndEveryDevicePicksTheSameCopy() throws {
        let uid = try addedBook()
        let original = try XCTUnwrap(actions.ownBookCopies(uid).first)
        // A second record of the uid, as another device made before the two synced.
        let copy = OwnBook(uid: uid, title: original.title, author: original.author, fileName: original.fileName, kind: original.kind,
                           split: "pages", content: OwnBooks.Content(sections: []).encoded(), fileSHA: original.fileSHA,
                           sections: 0, words: 0, references: 0)
        copy.addedAt = original.addedAt.addingTimeInterval(60)
        container.mainContext.insert(copy)
        XCTAssertTrue(OwnBooks.chosen(actions.ownBookCopies(uid)) === original, "the earliest added copy is shown")
        try actions.renameOwnBook(uid, title: "Grace Renewed", author: nil)
        XCTAssertEqual(Set(actions.ownBookCopies(uid).map(\.title)), ["Grace Renewed"])
        try actions.trashOwnBook(uid)
        XCTAssertTrue(actions.ownBookCopies(uid).allSatisfy { $0.deletedAt != nil })
        try actions.restoreOwnBook(uid)
        XCTAssertTrue(actions.ownBookCopies(uid).allSatisfy { $0.deletedAt == nil })
        XCTAssertEqual(actions.ownBookCopies(uid).count, 2, "the other copy is never deleted")
    }

    // MARK: Archive and backups

    private func archived() throws -> [String: Any] {
        let rows = OwnBooksArchive.exportRows(actions.allOwnBooks())
        let data = try JSONSerialization.data(withJSONObject: ["own_books": rows])
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// Other studies (a restore's target), kept alive for the test: a context outlives no container.
    private var others: [ModelContainer] = []
    private func fresh() throws -> ModelContext {
        let made = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        others.append(made)
        return made.mainContext
    }

    func testTheArchiveCarriesPagesNotFilesAndRestoresABookWithoutItsFile() throws {
        let uid = try addedBook()
        let archive = try archived()
        let text = String(decoding: try JSONSerialization.data(withJSONObject: archive), as: UTF8.self)
        XCTAssertFalse(text.contains(Data("file one".utf8).base64EncodedString()), "the file isn't in the archive")
        let other = try fresh()
        XCTAssertEqual(OwnBooksArchive.importRows(archive, context: other, filesBeside: nil), 1)
        let restored = StudyActions(context: other)
        XCTAssertEqual(restored.ownBookEntries().first?.uid, uid)
        XCTAssertEqual(restored.ownBookEntries().first.flatMap { OwnBooks.Content.decoded($0.content) }?.sections.count, 3, "whole from its pages")
        XCTAssertNil(restored.ownBookFile(uid), "no file came, and none was made up")
    }

    func testRestoreTakesTheFileBesideTheArchiveOnlyWhenItsChecksumMatches() throws {
        let uid = try addedBook()
        let archive = try archived()
        let sha = OwnBookReader.sha256(Data("file one".utf8))
        let beside = folder.appending(path: "backup-folder")
        let sidecar = beside.appending(path: OwnBooksArchive.folderName).appending(path: OwnBooksArchive.sidecarName(sha: sha, kind: "pdf"))
        try FileManager.default.createDirectory(at: sidecar.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("damaged".utf8).write(to: sidecar)
        let first = try fresh()
        OwnBooksArchive.importRows(archive, context: first, filesBeside: beside)
        XCTAssertNil(StudyActions(context: first).ownBookFile(uid), "a damaged file isn't taken")
        XCTAssertNotNil(StudyActions(context: first).ownBookEntries().first, "the book is whole all the same")
        try Data("file one".utf8).write(to: sidecar)
        let second = try fresh()
        OwnBooksArchive.importRows(archive, context: second, filesBeside: beside)
        XCTAssertEqual(StudyActions(context: second).ownBookFile(uid)?.data, Data("file one".utf8))
    }

    func testRestoreKeepsANewerLocalTrashState() throws {
        let uid = try addedBook()
        let archive = try archived()  // not in Trash, state 0
        try actions.trashOwnBook(uid)  // newer here
        OwnBooksArchive.importRows(archive, context: container.mainContext, filesBeside: nil)
        XCTAssertTrue(OwnBooks.isTrashed(actions.ownBookCopies(uid)), "the newer local Trash is kept")
        XCTAssertEqual(actions.ownBookCopies(uid).count, 1, "no second copy from the restore")
    }

    func testBackupFilesGoOnlyWhenNoKeptBackupNamesThem() throws {
        let backups = folder.appending(path: "Backups")
        let files = backups.appending(path: OwnBooksArchive.folderName)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let kept = String(repeating: "a", count: 64), gone = String(repeating: "b", count: 64)
        try Data(#"{"own_books" : [{"file_sha" : "\#(kept)"}]}"#.utf8).write(to: backups.appending(path: "study-2026-11-29.json"))
        try Data("x".utf8).write(to: files.appending(path: "\(kept).pdf"))
        try Data("y".utf8).write(to: files.appending(path: "\(gone).pdf"))
        Backups.prune(backups)
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.appending(path: "\(kept).pdf").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.appending(path: "\(gone).pdf").path))
    }

    func testAVerifiedRestoreBringsBackAnOwnBookAndAnExportsFile() async throws {
        let uid = try addedBook()
        // An Export the person chooses: the archive with the book's file inline.
        let snapshot = try StudyExport.snapshot(container.mainContext)
        let data = try OwnBooksArchive.withFiles(snapshot.object(), OwnBooksArchive.fileBytes(container.mainContext))
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"own_book_files\""))
        let target = try fresh()
        _ = try WebImport.run(data, context: target, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: target)
        XCTAssertEqual(restored.ownBookEntries().map(\.uid), [uid])
        XCTAssertEqual(restored.ownBookFile(uid)?.data, Data("file one".utf8))
    }

    func testTheArchiveWritesEachFileBesideItOnceAndNeverInline() async throws {
        _ = try addedBook()
        let archive = folder.appending(path: "Archive").appending(path: "study.json")
        await NativeArchive.writeAsynchronously(container.mainContext, to: archive)
        let text = try String(contentsOf: archive, encoding: .utf8)
        XCTAssertTrue(text.contains("\"own_books\""))
        XCTAssertFalse(text.contains(Data("file one".utf8).base64EncodedString()), "no file inline in the archive")
        let rows = (try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])?["own_books"] as? [[String: Any]]
        XCTAssertFalse((rows?.first?["content"] as? String ?? "").isEmpty, "the pages are in it, put in on the worker")
        let sha = OwnBookReader.sha256(Data("file one".utf8))
        let sidecar = archive.deletingLastPathComponent().appending(path: OwnBooksArchive.folderName)
            .appending(path: OwnBooksArchive.sidecarName(sha: sha, kind: "pdf"))
        XCTAssertEqual(try Data(contentsOf: sidecar), Data("file one".utf8))
        let first = try FileManager.default.attributesOfItem(atPath: sidecar.path)[.modificationDate] as? Date
        await NativeArchive.writeAsynchronously(container.mainContext, to: archive)
        let second = try FileManager.default.attributesOfItem(atPath: sidecar.path)[.modificationDate] as? Date
        XCTAssertEqual(first, second, "written once")
    }

    func testTheIndexKeepsWhatItWasBuiltFrom() throws {
        _ = try addedBook()
        let url = OwnBooksIndex.url(store: folder)
        try OwnBooksIndex.write(actions.ownBookEntries(), stamp: ["a|1|x|true"], to: url)
        XCTAssertEqual(OwnBooksIndex.storedStamp(at: url), ["a|1|x|true"])
    }

    func testEveryDeviceReadsATieBetweenCopiesTheSameWay() throws {
        let uid = try addedBook()
        let first = try XCTUnwrap(actions.ownBookCopies(uid).first)
        let other = OwnBook(uid: uid, title: "Renamed elsewhere", author: "", fileName: first.fileName, kind: first.kind, split: first.split,
                            content: first.content, fileSHA: first.fileSHA, sections: first.sections, words: first.words, references: first.references)
        other.addedAt = first.addedAt.addingTimeInterval(30)
        first.deletedAt = .now   // trashed on one device at state 1…
        first.stateVersion = 1
        other.stateVersion = 1   // …renamed on another at state 1, before they synced
        container.mainContext.insert(other)
        XCTAssertEqual(OwnBooks.isTrashed([first, other]), OwnBooks.isTrashed([other, first]))
        XCTAssertTrue(OwnBooks.current([first, other]) === OwnBooks.current([other, first]))
    }

    // MARK: Claude's ops

    func testOpsRenameMoveToTrashAndRestore() throws {
        let uid = try addedBook()
        let library = try Library.inMemory()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)"))
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        Self.keptAlive += [library, model, container]
        func run(_ ops: [[String: Any]]) -> ClaudeOps.Report {
            ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "rename my book", "ops": ops], name: "test", model: model)
        }
        XCTAssertEqual(run([["op": "ownBook", "action": "rename", "book": uid, "title": "Grace Again"]]).outcomes.map(\.status), ["did"])
        XCTAssertEqual(actions.ownBookCopies(uid).first?.title, "Grace Again")
        XCTAssertEqual(run([["op": "ownBook", "action": "trash", "book": "book:" + uid]]).outcomes.map(\.status), ["did"])
        XCTAssertTrue(OwnBooks.isTrashed(actions.ownBookCopies(uid)))
        XCTAssertEqual(run([["op": "ownBook", "action": "trash", "book": uid]]).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(run([["op": "ownBook", "action": "restore", "book": uid]]).outcomes.map(\.status), ["did"])
        XCTAssertFalse(OwnBooks.isTrashed(actions.ownBookCopies(uid)))
        XCTAssertEqual(run([["op": "ownBook", "action": "trash", "book": "own-0000000000000000"]]).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(actions.ownBookCopies(uid).count, 1, "nothing deleted")
    }
}
