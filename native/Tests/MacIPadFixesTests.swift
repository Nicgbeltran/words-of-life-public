import Foundation
import SwiftData
import XCTest

/// Regression tests for the Mac and iPad fixes lane (`docs/lanes/mac-ipad-fixes.md`).
@MainActor
final class MacIPadFixesTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var folder: URL!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        defaults = UserDefaults(suiteName: "MacIPadFixesTests-\(UUID().uuidString)")
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-mac-ipad-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Security & Input Hardening

    func testClaudeOpsSafeReportIDRejectsTraversal() {
        XCTAssertEqual(ClaudeOps.safeReportID("batch-01_ok.json", fallback: "fb"), "batch-01_ok.json")
        XCTAssertEqual(ClaudeOps.safeReportID("../escape", fallback: "fb"), "fb")
        XCTAssertEqual(ClaudeOps.safeReportID("a/b", fallback: "fb"), "fb")
        XCTAssertEqual(ClaudeOps.safeReportID(".hidden", fallback: "fb"), "fb")
        XCTAssertEqual(ClaudeOps.safeReportID("a..b", fallback: "fb"), "fb")
        XCTAssertEqual(ClaudeOps.safeReportID("", fallback: "fb"), "fb")
        XCTAssertEqual(ClaudeOps.safeReportID(String(repeating: "x", count: 101), fallback: "fb").count, 100)
    }

    func testClaudeOpsCheckedRegularFileRejectsSymlinkAndOversize() throws {
        let regular = folder.appending(path: "ok.json")
        try Data("{}".utf8).write(to: regular)
        XCTAssertEqual(ClaudeOps.checkedRegularFile(regular, maxBytes: 100), Data("{}".utf8))

        let link = folder.appending(path: "link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: regular)
        XCTAssertNil(ClaudeOps.checkedRegularFile(link, maxBytes: 100), "symlinks must be rejected")

        let big = folder.appending(path: "big.json")
        try Data(repeating: 0x41, count: 200).write(to: big)
        XCTAssertNil(ClaudeOps.checkedRegularFile(big, maxBytes: 100), "files exceeding maxBytes must be rejected")
    }

    func testClaudeOpsMalformedFileQuarantinedToRefused() throws {
        let opsDir = folder.appending(path: "Ops", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: opsDir, withIntermediateDirectories: true)
        let bad = opsDir.appending(path: "bad.json")
        try Data("{not valid json".utf8).write(to: bad)

        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        let reports = ClaudeOps.take(from: opsDir, model: model)
        XCTAssertEqual(reports.count, 1)
        XCTAssertFalse(reports[0].problems.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: bad.path), "malformed ops file must be moved out of Ops/")
        let refused = opsDir.appending(path: "Refused/bad.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: refused.path), "malformed ops file must be quarantined to Ops/Refused/")
    }

    func testNoteShareInboxRejectsUnsafeSourceURLs() throws {
        XCTAssertTrue(NoteShareInbox.isSafeSourceURL(try XCTUnwrap(URL(string: "https://example.com/article"))))
        XCTAssertTrue(NoteShareInbox.isSafeSourceURL(try XCTUnwrap(URL(string: "http://example.com"))))
        XCTAssertFalse(NoteShareInbox.isSafeSourceURL(try XCTUnwrap(URL(string: "file:///etc/passwd"))))
        XCTAssertFalse(NoteShareInbox.isSafeSourceURL(try XCTUnwrap(URL(string: "javascript:alert(1)"))))
        XCTAssertFalse(NoteShareInbox.isSafeSourceURL(try XCTUnwrap(URL(string: "https://user:pass@example.com/a"))))
        XCTAssertFalse(NoteShareInbox.isSafeSourceURL(try XCTUnwrap(URL(string: "https://"))))
    }

    func testPassageURLHTMLEscapesAttributesAndText() throws {
        let url = try XCTUnwrap(URL(string: "wordsoflife://ref/Romans/8/28?note=a&b=c"))
        let html = PassageURL.html(url, named: #"Rom 8:28 <"grace"> & peace"#)
        XCTAssertFalse(html.contains("<\"grace\">"))
        XCTAssertTrue(html.contains("&lt;&quot;grace&quot;> &amp; peace"))
        XCTAssertTrue(html.contains("note=a&amp;b=c"))
    }

    func testSermonRecordingsRestrictsFileURLsAndOpenURL() throws {
        let okAudio = SermonRecordings.Choice(kind: "audio", link: "file:///synthetic.mp3", vaultDocument: "")
        XCTAssertNotNil(try SermonRecordings.checked(okAudio))

        let badNonAudio = SermonRecordings.Choice(kind: "audio", link: "file:///etc/passwd", vaultDocument: "")
        XCTAssertThrowsError(try SermonRecordings.checked(badNonAudio))

        let badVaultFile = SermonRecordings.Choice(kind: "vault", link: "file:///synthetic.mp3", vaultDocument: "06 Media/a.md")
        XCTAssertThrowsError(try SermonRecordings.checked(badVaultFile))

        let fileRec = SermonRecordings.Choice(kind: "audio", link: "file:///synthetic.mp3", vaultDocument: "")
        XCTAssertNil(SermonRecordings.openURL(fileRec, seconds: 10), "openURL must only open http/https URLs")

        let webRec = SermonRecordings.Choice(kind: "youtube", link: "https://youtu.be/dQw4w9WgXcQ", vaultDocument: "")
        XCTAssertEqual(SermonRecordings.openURL(webRec, seconds: 42)?.absoluteString, "https://youtu.be/dQw4w9WgXcQ?t=42")
    }

    // MARK: Speed, Vectors, Caching & Export

    func testMeaningMatrixScoresMatchesDotAndTopK() {
        let a: [Float] = [1, 0, 0, 0]
        let b: [Float] = [0.6, 0.8, 0, 0]
        let c: [Float] = [0, 1, 0, 0]
        let query: [Float] = [0.8, 0.6, 0, 0]
        let flat = ContiguousArray<Float>(a + b + c)
        let scores = Meaning.scores(matrix: flat, rows: 3, dims: 4, query: query)
        XCTAssertEqual(scores.count, 3)
        XCTAssertEqual(scores[0], Meaning.dot(a, query), accuracy: 1e-5)
        XCTAssertEqual(scores[1], Meaning.dot(b, query), accuracy: 1e-5)
        XCTAssertEqual(scores[2], Meaning.dot(c, query), accuracy: 1e-5)

        let top = Meaning.topK(["a", "b", "c"], scores: scores, limit: 2)
        XCTAssertEqual(top.map(\.ident), ["b", "a"])
        XCTAssertEqual(top[0].score, 0.96, accuracy: 1e-5)

        // Mismatched query length returns zeros safely without crashing.
        let bad = Meaning.scores(matrix: flat, rows: 3, dims: 4, query: [1, 0])
        XCTAssertEqual(bad, [0, 0, 0])
    }

    func testDrawingToolsSameSavedSettingsIgnoresPerDrawingState() {
        var a = DrawingTools()
        var b = a
        b.width = 2000
        b.height = 1400
        b.paper = "dotted"
        b.pinText = true
        XCTAssertTrue(a.sameSavedSettings(as: b))

        b.select(.eraser)
        XCTAssertFalse(a.sameSavedSettings(as: b))
        a.select(.eraser)
        XCTAssertTrue(a.sameSavedSettings(as: b))
    }

    func testCatalogSubjectCountsSinglePass() {
        var w1 = Catalog.Work(id: "w1", kind: .books, title: "A", author: "Author", when: "1600", opens: .about("w1"))
        w1.about = ["grace": 0.9, "faith": 0.5]
        var w2 = Catalog.Work(id: "w2", kind: .books, title: "B", author: "Author", when: "1700", opens: .about("w2"))
        w2.about = ["grace": 0.7]
        let counts = Catalog.subjectCounts([w1, w2])
        XCTAssertEqual(counts["grace"], 2)
        XCTAssertEqual(counts["faith"], 1)
        XCTAssertNil(counts["hope"])
    }

    func testAppModelHUDAndPerWindowWritingRoomAndMemoryCaches() {
        let m1 = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        let m2 = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        m1.writingRoomAppHidden = true
        XCTAssertFalse(m2.writingRoomAppHidden, "Stage Manager windows must not share writingRoomAppHidden")

        XCTAssertNil(m1.scriptureInkHud)
        m1.scriptureInk.active = false
        m1.toggleInkEraser()
        XCTAssertEqual(m1.scriptureInkHud?.label, "Eraser")
        m1.toggleInkEraser()
        XCTAssertEqual(m1.scriptureInkHud?.label, "Pen")

        // Calling releaseMemoryCaches must complete safely without errors.
        m1.releaseMemoryCaches()
    }

    func testNativeArchiveAsyncWriteCommitsOffMainActor() async throws {
        let target = folder.appending(path: "Archive/study.json")
        await NativeArchive.writeAsynchronously(container.mainContext, to: target)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        let data = try Data(contentsOf: target)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(obj["schema_version"] as? Int, 8)
    }

    // MARK: Codex R1 Finding Regressions (F1, F3, F6, F9)

    func testDrawingCheckpointStaleGenerationCannotOverwriteNewerOrCleared() throws {
        let staleGen = DrawingCheckpoint.beginSlotGeneration(in: folder, slot: 0)
        let newer = Data("{\"newer\":true}".utf8)
        let older = Data("{\"older\":true}".utf8)

        // Synchronous write supersedes staleGen.
        XCTAssertTrue(try DrawingCheckpoint.write(newer, in: folder, slot: 0))
        XCTAssertFalse(try DrawingCheckpoint.write(older, in: folder, slot: 0, expectedGeneration: staleGen),
                       "stale async checkpoint must not overwrite newer sync checkpoint")
        XCTAssertEqual(try Data(contentsOf: DrawingCheckpoint.url(in: folder, slot: 0)), newer)

        // Reversed encoding completion: snapshot A begins before B, so reserving B's generation at
        // capture time invalidates A even if A finishes encoding first or after B commits.
        let genA = DrawingCheckpoint.beginSlotGeneration(in: folder, slot: 0)
        let genB = DrawingCheckpoint.beginSlotGeneration(in: folder, slot: 0)
        XCTAssertFalse(try DrawingCheckpoint.write(older, in: folder, slot: 0, expectedGeneration: genA),
                       "older snapshot A finishing before B must not commit after B began")
        XCTAssertTrue(try DrawingCheckpoint.write(newer, in: folder, slot: 0, expectedGeneration: genB),
                      "newer snapshot B must still commit its reserved generation")
        XCTAssertFalse(try DrawingCheckpoint.write(older, in: folder, slot: 0, expectedGeneration: genA),
                       "older snapshot A finishing after B must not overwrite B")
        XCTAssertEqual(try Data(contentsOf: DrawingCheckpoint.url(in: folder, slot: 0)), newer)

        // Synchronous clear supersedes a fresh generation so Done cannot be undone by an in-flight writer.
        let beforeCloseGen = DrawingCheckpoint.beginSlotGeneration(in: folder, slot: 0)
        XCTAssertTrue(DrawingCheckpoint.clear(in: folder, slot: 0))
        XCTAssertFalse(try DrawingCheckpoint.write(older, in: folder, slot: 0, expectedGeneration: beforeCloseGen),
                       "stale async checkpoint must not recreate file cleared by Done")
        XCTAssertFalse(FileManager.default.fileExists(atPath: DrawingCheckpoint.url(in: folder, slot: 0).path))
    }

    func testDrawingCheckpointNotifyChangedRespectsGenerationAndMainActor() {
        let testSlot = 97
        let previous = DrawingCheckpoint.observers[testSlot]
        defer { DrawingCheckpoint.observers[testSlot] = previous }

        var received: [Data?] = []
        DrawingCheckpoint.observers[testSlot] = { data in
            XCTAssertTrue(Thread.isMainThread)
            received.append(data)
        }
        let gen1 = DrawingCheckpoint.beginSlotGeneration(in: Store.folder, slot: testSlot)
        let gen2 = DrawingCheckpoint.beginSlotGeneration(in: Store.folder, slot: testSlot)
        let stale = Data("stale".utf8)
        let fresh = Data("fresh".utf8)

        DrawingCheckpoint.notifyChanged(in: Store.folder, slot: testSlot, data: stale, expectedGeneration: gen1)
        DrawingCheckpoint.notifyChanged(in: Store.folder, slot: testSlot, data: fresh, expectedGeneration: gen2)
        XCTAssertEqual(received, [fresh])
    }

    func testFlushAllUnsavedFlushesSecondWindowThrottledDraft() throws {
        let first = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false, slot: 0)
        let second = first.anotherWindow(slot: 1)
        let a = Anchor(resource: "NASB95", book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "q", startOffset: 0, endOffset: 1)
        second.newNote(on: a)
        second.editorText = "First edit"
        // Second edit within 250ms throttle window stays pending until flushAllUnsaved().
        second.editorText = "Second edit within throttle"
        AppModel.flushAllUnsaved()

        let recovered = first.anotherWindow(slot: 1)
        recovered.recoverUnsavedNote()
        XCTAssertEqual(recovered.editing?.body, "Second edit within throttle")
    }

    func testClaudeOpsQuarantineFailurePreservesMalformedFile() throws {
        let opsDir = folder.appending(path: "Ops", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: opsDir, withIntermediateDirectories: true)
        // Block Ops/Refused with a regular file so quarantine move fails.
        let blocker = opsDir.appending(path: "Refused")
        try Data("blocker".utf8).write(to: blocker)
        let bad = opsDir.appending(path: "bad.json")
        try Data("{broken".utf8).write(to: bad)

        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        let reports = ClaudeOps.take(from: opsDir, model: model)
        XCTAssertEqual(reports.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bad.path),
                      "failed quarantine must preserve the malformed source file rather than deleting it")
        XCTAssertTrue(reports[0].problems.contains { $0.contains("Ops/Refused") })
    }

    func testOpacityHiddenOrBackgroundReaderDoesNotQualifyForShortcuts() {
        #if os(macOS)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        host.addSubview(tv)
        window.contentView = host

        XCTAssertTrue(ChapterTextView.Coordinator.isVisibleInWindow(tv))
        XCTAssertFalse(ChapterTextView.Coordinator.shouldHandleKeys(window: window, eventWindow: window, isFront: false, view: tv),
                       "non-front tab reader must never handle keyboard shortcuts")

        // Simulate TilesView retaining a background reader with .opacity(0) (alphaValue = 0, isHidden = false).
        host.alphaValue = 0
        XCTAssertFalse(tv.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(ChapterTextView.Coordinator.isVisibleInWindow(tv),
                       "opacity-hidden ancestor must disqualify reader from shortcuts")
        XCTAssertFalse(ChapterTextView.Coordinator.shouldHandleKeys(window: window, eventWindow: window, isFront: true, view: tv))

        host.alphaValue = 1
        XCTAssertTrue(ChapterTextView.Coordinator.isVisibleInWindow(tv))
        #endif
    }

    func testNativeArchiveInterveningSaveInvalidatesFreshness() async throws {
        let fakeStore = folder.appending(path: "Study.store")
        let fakeWal = URL(fileURLWithPath: fakeStore.path + "-wal")
        let archive = folder.appending(path: "Archive/study.json")
        try Data("store-v0".utf8).write(to: fakeStore)
        try Data("wal-v0".utf8).write(to: fakeWal)

        // Simulate S1 saving to Study.store-wal while S0 is encoding off-main.
        await NativeArchive.writeAsynchronously(container.mainContext, to: archive, storeURL: fakeStore) { snapshot in
            try Data("wal-v1-intervening-save".utf8).write(to: fakeWal)
            return try snapshot.data()
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
        XCTAssertFalse(NativeArchive.isFresh(storeURL: fakeStore, file: archive),
                       "stale archive written after an intervening store save must not be certified fresh")

        // When no save intervenes during capture/encode, the archive is certified fresh.
        await NativeArchive.writeAsynchronously(container.mainContext, to: archive, storeURL: fakeStore)
        XCTAssertTrue(NativeArchive.isFresh(storeURL: fakeStore, file: archive))
    }
}
