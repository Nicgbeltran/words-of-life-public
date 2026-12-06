import Foundation
import SQLite3
import SwiftData
import XCTest

/// Regression tests for Wave 1 (`docs/lanes/wave1-speed-meaning.md`):
/// 1. Single-page sermon leaf decode (`leafPage` / `leafHasPage`) without decoding all leaf pages
/// 2. Lazy non-front `BookSession` loading (`lazy: true`) and deferred SQLite read
/// 3. Per-page `BookSession` layout caching across unrelated `model.revision` bumps
/// 4. Non-front macOS CloudKit `.import` coalescing + flush on active
/// 5. On-device Search by Meaning: 8-entry query LRU cache, book `section` results, `sermondoc` fallback
/// 6. Pre-stamped atomic `NativeArchive.writeAtomically` publish closing Codex F12 crash window
@MainActor
final class WaveOneSpeedMeaningTests: XCTestCase {
    var fixture: BooksTests!
    var shelf: ReadingShelf!
    var folder: URL!
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    let book = Reading.BookID(kind: .classic, id: "made-up")

    override func setUp() async throws {
        fixture = BooksTests()
        try fixture.setUpWithError()
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-wave1-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        shelf = ReadingShelf(classic: fixture.books, vault: VaultData(folder: folder), library: OpenLibrary(folder: folder))
        shelf.bible = [("Example", 1), ("John", 21), ("Romans", 16)]
        Reading.Names.shared.shelf = shelf
        Reading.Names.shared.forget()
        container = try ModelContainer(for: Schema(StudySchema.models),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-wave1-\(UUID().uuidString)")!,
                         keepsArchive: false, shelf: shelf)
        model.location = .init(book: "Example", chapter: 1)
    }

    override func tearDown() async throws {
        try fixture.tearDownWithError()
        try? FileManager.default.removeItem(at: folder)
    }

    private func anchor(_ verse: Int = 2) throws -> Anchor {
        try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: verse, end: verse)
    }

    // MARK: 1. Single-page leaf decode for sermon opening

    func testLeafPageAndLeafHasPageMatchLeafPagesWithoutFullLeafDecode() throws {
        let a = try anchor(2)
        let leaf = WritingLeaf(uid: "wave1-leaf-\(UUID().uuidString)", anchor: a, title: "Sermon notes")
        container.mainContext.insert(leaf)
        try container.mainContext.save()

        let strokeA = DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: [[10, 10, 0.5], [40, 20, 0.6]])
        let strokeB = DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: [[15, 25, 0.5], [60, 45, 0.7]])
        let strokeRemoved = DrawingData.Stroke(tool: "pen", color: "red", size: 2, points: [[5, 5, 0.5], [12, 12, 0.5]])

        let p0 = try model.actions.addPiece(placeKind: "leaf", place: leaf.uid, anchor: a, space: "drawing-1000",
                                            elements: [WritingElement.make(strokeA, kind: "stroke", id: "st-a")])
        p0.pageUID = "leaf-page-0"
        let p1 = try model.actions.addPiece(placeKind: "leaf", place: leaf.uid, anchor: a, space: "drawing-1000",
                                            elements: [WritingElement.make(strokeB, kind: "stroke", id: "st-b"),
                                                       WritingElement.make(strokeRemoved, kind: "stroke", id: "st-r")])
        p1.pageUID = "leaf-page-1"
        _ = try model.actions.removeElements(["st-r"], place: leaf.uid)
        let p2 = try model.actions.addPiece(placeKind: "leaf", place: leaf.uid, anchor: a, space: "drawing-1000",
                                            elements: [WritingElement.make(strokeA, kind: "stroke", id: "st-c")])
        p2.pageUID = "leaf-page-2"
        try container.mainContext.save()

        let fullPages = Dictionary(uniqueKeysWithValues: model.actions.leafPages(leaf))
        // Clear cache so leafPage executes its single-page path rather than hitting leafPages' cache.
        LeafMigrationCache.of(container.mainContext).pages.removeAll()
        let buildsBefore = ReaderWork.count(of: "leafPageBuilds")
        let singlePage = model.actions.leafPage(leaf, page: "leaf-page-1")
        XCTAssertEqual(ReaderWork.count(of: "leafPageBuilds"), buildsBefore, "single-page leafPage must not rebuild all leaf pages")
        XCTAssertEqual(singlePage?.strokes.count, 1)
        XCTAssertEqual(singlePage?.strokes.first, fullPages["leaf-page-1"]?.strokes.first)
        XCTAssertEqual(singlePage?.width, fullPages["leaf-page-1"]?.width)
        XCTAssertEqual(singlePage?.height, fullPages["leaf-page-1"]?.height)

        let cachedPieces = model.actions.writingPieces(place: leaf.uid)
        XCTAssertTrue(model.actions.leafHasPage(leaf, page: "leaf-page-1", pieces: cachedPieces))
        XCTAssertFalse(model.actions.leafHasPage(leaf, page: "leaf-page-99", pieces: cachedPieces))
        XCTAssertNil(model.actions.leafPage(leaf, page: "leaf-page-99", pieces: cachedPieces))
    }

    func testSinglePageHelpersRejectOrphansBlockedParentsCyclesAndSermonLastWrittenSkipsFullDecode() throws {
        let sermon = try model.actions.startSermon(title: "Continuations", heldOn: model.today)
        let leaf = try model.actions.sermonLeaf(sermon)
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: [[10, 10, 0.5], [40, 20, 0.6]])

        // 1. Live root page ("root")
        let root = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                                elements: [WritingElement.make(stroke, kind: "stroke", id: "st-root")], device: model.actions.device)
        root.sessionUID = sermon.uid; root.pageUID = "root"
        container.mainContext.insert(root)

        // 2. Orphan continuation ("orphan" -> missing parent)
        var orphanGeo = WritingLeaves.Geometry(DrawingData(height: 1000, paper: "plain", strokes: []))
        orphanGeo.continuationOf = "missing-parent"
        let orphan = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                                  elements: [WritingElement.make(stroke, kind: "stroke", id: "st-orphan")], device: model.actions.device)
        orphan.sessionUID = sermon.uid; orphan.pageUID = "orphan"; orphan.pageGeometryJSON = orphanGeo.json
        container.mainContext.insert(orphan)

        // 3. Cyclic continuation ("cyc-a" <-> "cyc-b")
        var cycAGeo = WritingLeaves.Geometry(DrawingData(height: 1000, paper: "plain", strokes: []))
        cycAGeo.continuationOf = "cyc-b"
        let cycA = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                                elements: [WritingElement.make(stroke, kind: "stroke", id: "st-cyca")], device: model.actions.device)
        cycA.sessionUID = sermon.uid; cycA.pageUID = "cyc-a"; cycA.pageGeometryJSON = cycAGeo.json
        var cycBGeo = WritingLeaves.Geometry(DrawingData(height: 1000, paper: "plain", strokes: []))
        cycBGeo.continuationOf = "cyc-a"
        let cycB = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                                elements: [WritingElement.make(stroke, kind: "stroke", id: "st-cycb")], device: model.actions.device)
        cycB.sessionUID = sermon.uid; cycB.pageUID = "cyc-b"; cycB.pageGeometryJSON = cycBGeo.json
        container.mainContext.insert(cycA); container.mainContext.insert(cycB)

        // 4. Child of a blocked/unsupported parent ("blocked-parent" has unsupported space)
        let blockedParent = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "future-unsupported-space",
                                         elements: [WritingElement.make(stroke, kind: "stroke", id: "st-bp")], device: model.actions.device)
        blockedParent.sessionUID = sermon.uid; blockedParent.pageUID = "blocked-parent"
        var blockedChildGeo = WritingLeaves.Geometry(DrawingData(height: 1000, paper: "plain", strokes: []))
        blockedChildGeo.continuationOf = "blocked-parent"
        let blockedChild = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                                        elements: [WritingElement.make(stroke, kind: "stroke", id: "st-bc")], device: model.actions.device)
        blockedChild.sessionUID = sermon.uid; blockedChild.pageUID = "blocked-child"; blockedChild.pageGeometryJSON = blockedChildGeo.json
        container.mainContext.insert(blockedParent); container.mainContext.insert(blockedChild)
        try container.mainContext.save()

        // Empty cache check: single-page helpers and sermonLastWritten must match leafPages with zero full-leaf builds.
        LeafMigrationCache.of(container.mainContext).pages.removeAll()
        let buildsBefore = ReaderWork.count(of: "leafPageBuilds")
        XCTAssertEqual(model.actions.leafPageUIDs(leaf), ["root"])
        XCTAssertNotNil(model.actions.leafPage(leaf, page: "root"))
        XCTAssertTrue(model.actions.leafHasPage(leaf, page: "root"))
        for hidden in ["orphan", "cyc-a", "cyc-b", "blocked-parent", "blocked-child"] {
            XCTAssertNil(model.actions.leafPage(leaf, page: hidden), "\(hidden) must be excluded when cache is empty")
            XCTAssertFalse(model.actions.leafHasPage(leaf, page: hidden), "\(hidden) must be excluded by leafHasPage")
        }
        let last = model.actions.sermonLastWritten(sermon)
        XCTAssertEqual(last?.leaf, leaf.uid)
        XCTAssertEqual(last?.page, "root")
        XCTAssertEqual(ReaderWork.count(of: "leafPageBuilds"), buildsBefore,
                       "leafPageUIDs, leafPage, leafHasPage, and sermonLastWritten must never trigger full leafPageBuilds")

        // Populated cache must give the exact same answer.
        XCTAssertEqual(model.actions.leafPages(leaf).map(\.0), ["root"])
        for hidden in ["orphan", "cyc-a", "cyc-b", "blocked-parent", "blocked-child"] {
            XCTAssertNil(model.actions.leafPage(leaf, page: hidden))
            XCTAssertFalse(model.actions.leafHasPage(leaf, page: hidden))
        }
    }

    // MARK: 2. Lazy non-front BookSession loading

    func testLazyBookSessionDefersLoadUntilEnsureLoadedOrGo() throws {
        let pageID = Reading.PageID(book: book, key: "made-up", number: 2)
        let lazy = BookSession(book: book, page: pageID, shelf: shelf, follow: .off, lazy: true, paragraph: 3)
        XCTAssertNil(lazy.page, "lazy BookSession must defer SQLite page load on cold launch")
        XCTAssertEqual(lazy.pageID, pageID)
        XCTAssertEqual(lazy.scrollParagraph, 3)

        lazy.ensureLoaded()
        XCTAssertNotNil(lazy.page, "ensureLoaded must hydrate the deferred page")
        XCTAssertEqual(lazy.page?.id, pageID)
        XCTAssertEqual(lazy.scrollParagraph, 3)

        // Calling go(to:) on a lazy session with the same pageID must also load it.
        let lazyGo = BookSession(book: book, page: pageID, shelf: shelf, follow: .off, lazy: true)
        XCTAssertNil(lazyGo.page)
        lazyGo.go(to: pageID, paragraph: 2)
        XCTAssertNotNil(lazyGo.page)
        XCTAssertEqual(lazyGo.scrollParagraph, 2)
    }

    // MARK: 3. Per-page BookSession layout cache survives unrelated model.revision bumps

    func testBookLayoutCacheHitAcrossUnrelatedRevisionBump() throws {
        let pageID = Reading.PageID(book: book, key: "made-up", number: 2)
        let session = BookSession(book: book, page: pageID, shelf: shelf, follow: .off)
        model.openBooks.append(session)
        let first = try XCTUnwrap(model.layout(session, dark: false))

        // Saving an unrelated Bible note bumps `model.revision`, but the book page's marks/notes/rooms are unchanged.
        _ = try model.actions.newNote(try anchor(2), body: "Unrelated Bible note")
        model.changed()
        let second = try XCTUnwrap(model.layout(session, dark: false))
        XCTAssertEqual(first.key, second.key, "book layout cache key must not invalidate on unrelated Bible edits")
        XCTAssertEqual(first.layout.text.string, second.layout.text.string)
    }

    func testBookLayoutCacheInvalidatesWhenNoteWordOffsetsChangeVisibleAndHidden() throws {
        let pageID = Reading.PageID(book: book, key: "made-up", number: 2)
        let session = BookSession(book: book, page: pageID, shelf: shelf, follow: .off)
        model.openBooks.append(session)
        let page = try XCTUnwrap(session.page)
        let chapter = page.asChapter
        let hidden = KeptWhileHidden<(key: String, layout: ChapterLayout)?>()

        // Attach a book note to word range 0..<5 on paragraph 1.
        let a1 = try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 0, endOffset: 5, resource: book.resource)
        let note = try model.actions.newNote(a1, body: "Word range note")
        let initial = try XCTUnwrap(hidden.value(front: true, key: "p2") { model.layout(session, dark: false) })

        // Replace note attachment with another word range in the SAME paragraph while visible.
        let a2 = try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 6, endOffset: 12, resource: book.resource)
        note.startOffset = a2.startOffset
        note.endOffset = a2.endOffset
        note.quote = a2.quote
        try container.mainContext.save()
        model.changed()
        let afterVisibleEdit = try XCTUnwrap(hidden.value(front: true, key: "p2") { model.layout(session, dark: false) })
        XCTAssertNotEqual(initial.key, afterVisibleEdit.key,
                          "changing a book note's word offsets in the same paragraph must invalidate BookSession.layout")

        // While hidden, KeptWhileHidden holds the previous layout; once brought back to front after another
        // word-offset change, the layout key updates immediately.
        let a3 = try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 12, endOffset: 18, resource: book.resource)
        note.startOffset = a3.startOffset
        note.endOffset = a3.endOffset
        note.quote = a3.quote
        try container.mainContext.save()
        model.changed()
        let whileHidden = try XCTUnwrap(hidden.value(front: false, key: "p2") { model.layout(session, dark: false) })
        XCTAssertEqual(whileHidden.key, afterVisibleEdit.key)
        let afterReturningFront = try XCTUnwrap(hidden.value(front: true, key: "p2") { model.layout(session, dark: false) })
        XCTAssertNotEqual(afterVisibleEdit.key, afterReturningFront.key,
                          "returning a hidden book to front after a note word-offset change must rebuild layout")
    }

    // MARK: 4. Non-front macOS CloudKit `.import` coalescing

    func testBackgroundCloudKitImportCoalescedUntilActiveFlush() {
        var active = false
        model.isAppActiveForSync = { active }
        let rev0 = model.revision
        let writingRev0 = model.writingRevision
        let inkRev0 = model.inkRevision

        // Simulate a burst of 4 background `.import` completions while the Mac app is hidden.
        for _ in 0..<4 {
            model.handleSuccessfulSyncImport()
        }
        XCTAssertEqual(model.revision, rev0, "hidden Mac app must coalesce CloudKit .import bursts")
        XCTAssertEqual(model.writingRevision, writingRev0)
        XCTAssertEqual(model.inkRevision, inkRev0)

        // Becoming active flushes the coalesced burst exactly once.
        active = true
        model.flushPendingSyncImportIfNeeded()
        XCTAssertEqual(model.revision, rev0 + 1)
        XCTAssertEqual(model.writingRevision, writingRev0 + 1)
        XCTAssertEqual(model.inkRevision, inkRev0 + 1)

        // A second flush with no pending import is a no-op.
        model.flushPendingSyncImportIfNeeded()
        XCTAssertEqual(model.revision, rev0 + 1)
    }

    // MARK: 5. Meaning LRU cache, book sections, and sermondoc fallback

    func testMeaningQueryLRUCacheAndSectionsAndSermonDocFallback() async throws {
        // Seed a temp meaning.sqlite3 with verse, section, and sermondoc vectors.
        var mdb: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "meaning.sqlite3").path, &mdb), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(mdb, "CREATE TABLE vectors(kind TEXT, ident TEXT, revision TEXT, vec BLOB, PRIMARY KEY(kind, ident))", nil, nil, nil), SQLITE_OK)
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(mdb, "INSERT INTO vectors VALUES(?,?,'',?)", -1, &stmt, nil)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        func insertVector(_ kind: String, _ ident: String, _ slot: Int) {
            var v = [Float](repeating: 0.01, count: 256)
            v[slot] = 1
            let data = VaultData.unit(v, dimensions: 256).withUnsafeBufferPointer { Data(buffer: $0) }
            sqlite3_reset(stmt)
            sqlite3_bind_text(stmt, 1, kind, -1, transient)
            sqlite3_bind_text(stmt, 2, ident, -1, transient)
            _ = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 3, $0.baseAddress, Int32(data.count), transient) }
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
        }
        insertVector("verse", "Romans|8|1", 0)
        insertVector("section", "made-up|2", 0)
        insertVector("section", "made-up|3", 1)
        insertVector("sermondoc", "101", 0)
        insertVector("sermondoc", "102", 1)
        sqlite3_finalize(stmt)
        sqlite3_close(mdb)

        // Seed a temp sermons.sqlite3 matching sermondoc ids 101 and 102.
        var sdb: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "sermons.sqlite3").path, &sdb), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(sdb, """
            CREATE TABLE sermons(
                id INTEGER PRIMARY KEY, number INTEGER, suffix TEXT, title TEXT, volume INTEGER,
                preached TEXT, published TEXT, place TEXT, texts TEXT, quote TEXT, body BLOB
            )
            """, nil, nil, nil), SQLITE_OK)
        var sstmt: OpaquePointer?
        sqlite3_prepare_v2(sdb, "INSERT INTO sermons VALUES(?,?,?,?,?,?,?,?,?,?,?)", -1, &sstmt, nil)
        func insertSermon(_ id: Int, _ title: String, _ bodyJSON: String) {
            let raw = try! (Data(bodyJSON.utf8) as NSData).compressed(using: .zlib) as Data
            let compressed = Data([0x78, 0x9c]) + raw + Data([0, 0, 0, 0])
            sqlite3_reset(sstmt)
            sqlite3_bind_int(sstmt, 1, Int32(id))
            sqlite3_bind_int(sstmt, 2, Int32(id))
            sqlite3_bind_text(sstmt, 3, "", -1, transient)
            sqlite3_bind_text(sstmt, 4, title, -1, transient)
            sqlite3_bind_int(sstmt, 5, 1)
            sqlite3_bind_text(sstmt, 6, "1856-01-01", -1, transient)
            sqlite3_bind_text(sstmt, 7, "1856-01-06", -1, transient)
            sqlite3_bind_text(sstmt, 8, "Exeter Hall", -1, transient)
            sqlite3_bind_text(sstmt, 9, "Romans 8:1", -1, transient)
            sqlite3_bind_text(sstmt, 10, "There is therefore now no condemnation", -1, transient)
            _ = compressed.withUnsafeBytes { sqlite3_bind_blob(sstmt, 11, $0.baseAddress, Int32(compressed.count), transient) }
            XCTAssertEqual(sqlite3_step(sstmt), SQLITE_DONE)
        }
        insertSermon(101, "No Condemnation", #"[{"t":"p","s":["There is therefore now no condemnation to those in Christ Jesus."]}]"#)
        insertSermon(102, "Walking by Faith", #"[{"t":"p","s":["We walk by faith and not by sight in every trial."]}]"#)
        sqlite3_finalize(sstmt)
        sqlite3_close(sdb)

        var embedCalls = 0
        let fakeEmbed: ([String]) async throws -> [[Float]] = { texts in
            embedCalls += texts.count
            return texts.map { text in
                var v = [Float](repeating: 0.01, count: 256)
                v[text.lowercased().contains("faith") ? 1 : 0] = 1
                return VaultData.unit(v, dimensions: 256)
            }
        }

        let meaning = Meaning(folder: folder, store: folder, embed: fakeEmbed)
        // Search with sections: true returns verses AND matching classic book sections.
        let found = try await meaning.search("grace no condemnation", notes: [], limit: 5, verses: true, sections: true)
        XCTAssertEqual(found.sectionsIndexed, 2)
        XCTAssertEqual(found.sections.first?.book, "made-up")
        XCTAssertEqual(found.sections.first?.ord, 2)
        XCTAssertEqual(embedCalls, 1)

        // LRU cache holds 8 distinct queries; repeating query 0 promotes it so query 1 is evicted on query 8.
        for i in 1..<8 {
            _ = try await meaning.search("query-\(i)", notes: [], limit: 2, verses: false)
        }
        XCTAssertEqual(embedCalls, 8)
        _ = try await meaning.search("grace no condemnation", notes: [], limit: 2, verses: false)
        XCTAssertEqual(embedCalls, 8, "repeating a cached query must hit the 8-entry LRU cache")
        _ = try await meaning.search("query-8", notes: [], limit: 2, verses: false)
        XCTAssertEqual(embedCalls, 9)
        _ = try await meaning.search("grace no condemnation", notes: [], limit: 2, verses: false)
        XCTAssertEqual(embedCalls, 9, "recently promoted query must stay in cache")
        _ = try await meaning.search("query-1", notes: [], limit: 2, verses: false)
        XCTAssertEqual(embedCalls, 10, "oldest unpromoted query must be evicted after 8 entries")

        // Sermons.byDocumentMeaning resolves ranked sermondoc rows cleanly in score order.
        let sermons = Sermons(folder: folder)
        XCTAssertEqual(sermons.sermonCount(), 2)
        let ranked = try await meaning.rank("faith in trial", notes: [], kinds: ["sermondoc"], limit: 10)
        let cards = sermons.byDocumentMeaning(ranked["sermondoc"] ?? [], most: 5)
        XCTAssertEqual(cards.map(\.id), [102, 101])
        XCTAssertTrue(cards[0].snippet?.contains("walk by faith") == true)
    }

    // MARK: 6. Pre-stamped atomic archive write (Codex F12)

    func testNativeArchiveWriteAtomicallyPreStampsAndHandlesInterveningSave() throws {
        let storeFile = folder.appending(path: "Study.store")
        let archiveFile = folder.appending(path: "Archive/study.json")
        let baseDate = Date(timeIntervalSince1970: 1_750_000_000)
        try Data("store-v1".utf8).write(to: storeFile)
        try FileManager.default.setAttributes([.modificationDate: baseDate], ofItemAtPath: storeFile.path)

        let stamp1 = try XCTUnwrap(NativeArchive.storeStamp(for: storeFile))
        try NativeArchive.writeAtomically(Data(#"{"v":1}"#.utf8), to: archiveFile, storeURL: storeFile,
                                          capturedStamp: stamp1, capturedAt: baseDate)
        XCTAssertTrue(NativeArchive.isFresh(storeURL: storeFile, file: archiveFile))
        XCTAssertEqual(try Data(contentsOf: archiveFile), Data(#"{"v":1}"#.utf8))

        // Simulate an intervening save updating the store AFTER capture but BEFORE writeAtomically finishes.
        let newerDate = baseDate.addingTimeInterval(10)
        try Data("store-v2-longer".utf8).write(to: storeFile)
        try FileManager.default.setAttributes([.modificationDate: newerDate], ofItemAtPath: storeFile.path)

        try NativeArchive.writeAtomically(Data(#"{"v":2}"#.utf8), to: archiveFile, storeURL: storeFile,
                                          capturedStamp: stamp1, capturedAt: baseDate)
        XCTAssertFalse(NativeArchive.isFresh(storeURL: storeFile, file: archiveFile),
                       "archive written from a stale capture must be stamped strictly behind the newer store")
        XCTAssertEqual(try Data(contentsOf: archiveFile), Data(#"{"v":2}"#.utf8))

        // No leftover hidden temp files in Archive/.
        let entries = try FileManager.default.contentsOfDirectory(atPath: archiveFile.deletingLastPathComponent().path)
        XCTAssertEqual(entries, ["study.json"], "atomic publish must leave no temporary files behind")
    }
}
