import SwiftData
import XCTest

/// Lane speed-audit-7 (2026-11-08): the archive's snapshot reads the writing in steps with the main
/// actor let go between them (`snapshotPaced`), the same archive as at once; a save between two steps
/// starts it over; and Today's question thumbnails decode their drawing on a worker.
@MainActor final class SpeedAuditSevenTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var context: ModelContext { container.mainContext }
    let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 8, 0.5], [160, 12, 0.5]])

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-7-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.loadChapter()
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }
    /// Lets the setup's own change notices land first: the store posts them from its queue and they reach the main
    /// thread later, so with `pause: {}` they would spoil the first try at the paced read's first real wait (the
    /// journal's worker read), as a save during the read does.
    private func settle() async {
        for _ in 0..<10 { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func anchor(_ verse: Int = 2) throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: verse, end: verse) }

    /// Writing of every kind the snapshot reads: a section written twice (pieces and a change), ink on
    /// the words, an unmoved blob from before the pieces, a note with a drawing, a highlight.
    private func study() throws {
        let section = try actions.addSection(book: "Example", chapter: 1, start: 2, end: 2, height: 100, noteUID: nil)
        try actions.write(section, strokes: [line], height: 100)
        try actions.write(section, strokes: [line, DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[20, 30, 0.5], [120, 34, 0.5]])], height: 100)
        try actions.write(section, strokes: [line], height: 100)
        let strokes = [InkStroke(color: "ink", width: 0.1, points: [[0, 0], [1, 0.5]])]
        let unmoved = ScriptureInk(anchor: try anchor(), strokes: strokes)
        context.insert(unmoved)
        try context.save()
        let drawing = try actions.saveDrawing(DrawingData(height: 300, paper: "plain", strokes: [line]))
        _ = try actions.newNote(try anchor(4), body: "A page\n\n" + DrawingFormat.reference(drawing.uid))
        _ = try actions.highlight(try anchor(1), color: "gold")
        // The five sections read beforehand, each with rows: ink on a book's words, a prayer, a typed
        // question and a flag by hand (the data-safety review).
        let onBook = Anchor(resource: "book:speed-7", book: "Speed", chapter: 1, start: 1, end: 1, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
        context.insert(ScriptureInk(anchor: onBook, strokes: strokes))
        try context.save()
        _ = try actions.addPrayer(title: "For the church", body: "That the word would run")
        let question = try actions.newNote(try anchor(1), body: "? Why does Paul say this")
        let flag = QuestionFlag(); flag.noteUID = question.uid; flag.drawingUID = drawing.uid; flag.kind = "ink"
        context.insert(flag)
        try context.save()
    }

    /// The first place two archives differ, as a key path with both values (for a failing comparison).
    private func difference(_ a: Any?, _ b: Any?, at path: String = "") -> String? {
        switch (a, b) {
        case let (x as [String: Any], y as [String: Any]):
            for key in Set(x.keys).union(y.keys).sorted() { if let d = difference(x[key], y[key], at: path + "." + key) { return d } }
            return nil
        case let (x as [Any], y as [Any]):
            guard x.count == y.count else { return "\(path): \(x.count) rows vs \(y.count)" }
            for (i, pair) in zip(x, y).enumerated() { if let d = difference(pair.0, pair.1, at: path + "[\(i)]") { return d } }
            return nil
        case let (x as String, y as String) where x != y && (x.hasPrefix("[") || x.hasPrefix("{")):
            // JSON text in a field (an ink's strokes): JSONEncoder writes an object's keys in a hash
            // order that can change between two encodes, at once too, so the meaning is compared.
            guard let l = try? JSONSerialization.jsonObject(with: Data(x.utf8)), let r = try? JSONSerialization.jsonObject(with: Data(y.utf8)) else {
                return "\(path): \(x) vs \(y)"
            }
            return difference(l, r, at: path)
        default:
            let l = a.map { "\($0)" } ?? "nil", r = b.map { "\($0)" } ?? "nil"
            return l == r ? nil : "\(path): \(l) vs \(r)"
        }
    }

    /// Two archives the same, field by field, the moment of export left out.
    private func assertSame(_ x: StudyExport.Snapshot, _ y: StudyExport.Snapshot, _ what: String = "", file: StaticString = #filePath, line: UInt = #line) throws {
        var a = try x.object(), b = try y.object()
        a["exported_at"] = nil; b["exported_at"] = nil
        XCTAssertNil(difference(a, b), what, file: file, line: line)
    }

    /// Paced, in the smallest chunks, the archive is the archive at once, field by field.
    func testThePacedSnapshotIsTheSnapshotAtOnce() async throws {
        try study()
        XCTAssertFalse(actions.writingRows().changes.isEmpty, "the study has change rows")
        let paced = count("snapshotPaced"), pauses = PauseCounter()
        let slow = try await StudyExport.snapshotPaced(context, chunk: 1, pause: { pauses.n += 1 })
        XCTAssertEqual(count("snapshotPaced"), paced + 1)
        XCTAssertGreaterThan(pauses.n, 4, "a pause after each fetch and each one-row chunk")
        try assertSame(slow, try StudyExport.snapshot(context))
        // The sections read beforehand had rows to compare (an empty one would pass anyway).
        let rows = try slow.object()
        XCTAssertFalse(((rows["book_study"] as? [String: Any])?["ink"] as? [[String: Any]] ?? []).isEmpty, "book ink")
        XCTAssertFalse((rows["question_study"] as? [String: Any] ?? [:]).isEmpty, "question study")
        XCTAssertFalse((rows["prayer_study"] as? [String: Any] ?? [:]).isEmpty, "prayer study")
        XCTAssertFalse(((rows["page_writing"] as? [String: Any])?["writing"] as? [[String: Any]] ?? []).isEmpty, "page writing")
    }

    /// A save between two steps starts the read over: the archive holds what was saved, and is the
    /// archive at once of the study as it ended.
    func testASaveBetweenStepsStartsItOver() async throws {
        try study()
        let restarted = count("snapshotRestarted"), saved = Box(false)
        await settle()
        let result = try await StudyExport.snapshotPaced(context, pause: { [self] in
            guard !saved.value else { return }
            saved.value = true
            _ = try? actions.highlight(try anchor(4), color: "blue")
            await settle()  // its own change notice lands within this step, not at a later one
        })
        XCTAssertEqual(count("snapshotRestarted"), restarted + 1)
        try assertSame(result, try StudyExport.snapshot(context), "one consistent state, with the new highlight")
        XCTAssertEqual((try result.object()["highlights"] as? [[String: Any]])?.count, 2)
    }

    /// Saves at every step: after three tries, the snapshot at once (a freeze once, never a mixed archive).
    func testSavesAtEveryStepFallBackToTheSnapshotAtOnce() async throws {
        try study()
        let atOnce = count("snapshotAtOnce"), verse = Box(0)
        let result = try await StudyExport.snapshotPaced(context, pause: { [self] in
            verse.value += 1
            _ = try? actions.highlight(try anchor(verse.value % 2 == 0 ? 4 : 1), color: verse.value % 2 == 0 ? "blue" : "green")
        })
        XCTAssertEqual(count("snapshotAtOnce"), atOnce + 1)
        try assertSame(result, try StudyExport.snapshot(context))
    }

    /// Unsaved changes in the context at the start: the snapshot at once, as before.
    func testUnsavedChangesReadAtOnce() async throws {
        try study()
        context.insert(Bookmark(book: "Example", chapter: 1, label: "Unsaved"))
        let atOnce = count("snapshotAtOnce")
        _ = try await StudyExport.snapshotPaced(context)
        XCTAssertEqual(count("snapshotAtOnce"), atOnce + 1)
        context.rollback()
    }

    /// A study with a writing file missing: the paced read reads at once, which refuses it with the
    /// body's own error before any missing bytes are read (the steps would read them first, a trap), and
    /// the archive already written stays as it was, its status "failed" (the data-safety review's P1).
    func testAMissingWritingFileFailsTheExportAsAtOnce() async throws {
        for kind in ["piece", "section"] {
            let folder = FileManager.default.temporaryDirectory.appending(path: "wol-speed-7-missing-\(kind)-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder); DrawingFiles.forget() }
            let url = folder.appending(path: "Study.store")
            do {
                let store = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
                let study = StudyActions(context: store.mainContext)
                let big = (0..<60).map { i in DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: (0..<400).map { j in [10 + Double(j) * 2.3, 20 + Double(i) * 9.7, 0.5] }) }
                if kind == "piece" {
                    let room = PageWriting(book: "Example", chapter: 1, start: 2, end: 2, place: .room, height: 12)
                    store.mainContext.insert(room)
                    store.mainContext.insert(WritingPiece(placeKind: "room", placeUID: room.uid, anchor: try anchor(), space: "page-ref18",
                        elements: big.enumerated().map { WritingElement.make($0.element, kind: "stroke", id: "s\($0.offset)") }, device: "other"))
                } else {
                    let section = try study.addSection(book: "Example", chapter: 1, start: 2, end: 2, height: 40)
                    section.drawing = try PageWritings.encoded(big)
                }
                try store.mainContext.save()
            }
            let external = folder.appending(path: ".Study_SUPPORT/_EXTERNAL_DATA", directoryHint: .isDirectory)
            let files = try FileManager.default.contentsOfDirectory(atPath: external.path)
            XCTAssertFalse(files.isEmpty, kind)
            for name in files { try FileManager.default.removeItem(at: external.appending(path: name)) }
            DrawingFiles.forget()
            let store = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
            XCTAssertThrowsError(try StudyExport.snapshot(store.mainContext), kind)
            do {
                _ = try await StudyExport.snapshotPaced(store.mainContext)
                XCTFail("the paced read exported a study with a missing \(kind) file")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("lost its file"), "\(kind): \(error.localizedDescription)")
            }
            let archive = folder.appending(path: "study.json")
            try Data("the last good archive".utf8).write(to: archive)
            await NativeArchive.writeAsynchronously(store.mainContext, to: archive, paced: true)
            XCTAssertEqual(try Data(contentsOf: archive), Data("the last good archive".utf8), "\(kind): the last archive kept")
            XCTAssertEqual(NativeArchive.lastStatus["state"] as? String, "failed", "\(kind): the status says so")
        }
    }

    /// A thumbnail's drawing bytes for a worker to decode: a drawing's, none for a leaf's page.
    func testStoredDrawingBytesAreADrawingsOnly() throws {
        let drawing = try actions.saveDrawing(DrawingData(height: 300, paper: "plain", strokes: [line]))
        let bytes = try XCTUnwrap(actions.storedDrawingBytes(drawing.uid))
        XCTAssertEqual(DecodedDrawings.read(drawing.uid, bytes), actions.drawing(drawing.uid))
        let leaf = WritingLeaf(uid: "speed-7-leaf", anchor: try anchor())
        context.insert(leaf)
        try context.save()
        XCTAssertNil(actions.storedDrawingBytes(leaf.uid), "a leaf's page is read through the leaf cache")
        XCTAssertNil(actions.storedDrawingBytes("not-here"))
    }

    // MARK: Lane journal-speed: a journal day's own pieces read on a worker

    /// Two journal days' strokes on their own leaves, one erased: the pieces the archive reads on a worker.
    @discardableResult private func journalDays() throws -> (pieces: [String], erase: String) {
        var uids: [String] = []
        var erase = ""
        for (i, day) in ["journal-2026-12-01", "journal-2026-12-02"].enumerated() {
            let leaf = SermonScroll.leafUID(day)
            for n in 0..<3 {
                let piece = WritingPiece(placeKind: "leaf", placeUID: leaf, anchor: try anchor(), space: "drawing-1000",
                                         elements: [WritingElement.make(line, kind: "stroke", id: "j\(i)-\(n)")], device: "test")
                piece.sessionUID = day; piece.pageUID = "page-1"
                context.insert(piece)
                uids.append(piece.uid)
            }
            if i == 0 {
                let change = WritingChange(placeUID: leaf, action: "remove", elementIDs: ["j0-0"], device: "test")
                context.insert(change)
                erase = change.uid
            }
        }
        try context.save()
        return (uids, erase)
    }

    /// Every piece row's id in an archive, the Bible's and the books'.
    private func pieceIDs(_ snapshot: StudyExport.Snapshot) throws -> Set<String> {
        let rows = try snapshot.object()
        let bible = rows["writing_pieces"] as? [[String: Any]] ?? []
        let books = (rows["book_study"] as? [String: Any])?["pieces"] as? [[String: Any]] ?? []
        return Set((bible + books).compactMap { $0["id"] as? String })
    }

    private func changeIDs(_ snapshot: StudyExport.Snapshot) throws -> Set<String> {
        let rows = try snapshot.object()
        let bible = rows["writing_changes"] as? [[String: Any]] ?? []
        let books = (rows["book_study"] as? [String: Any])?["piece_changes"] as? [[String: Any]] ?? []
        return Set((bible + books).compactMap { $0["id"] as? String })
    }

    /// With journal days, the paced archive is the archive at once, field by field, and the journal's pieces came
    /// from the worker's read, each kept and not one marked lost. Before the lane they were in the main actor's
    /// one fetch of every piece.
    func testWithJournalDaysThePacedSnapshotIsTheSnapshotAtOnce() async throws {
        try study()
        let journal = try journalDays()
        let asked = Box(0)
        await settle()
        let slow = try await StudyExport.snapshotPaced(context, chunk: 1, pause: {}, journal: { container, lost in
            await MainActor.run { asked.value += 1 }
            return await StudyExport.journalPieces(container, lost: lost)
        })
        XCTAssertEqual(asked.value, 1, "the journal's pieces were read on the worker")
        try assertSame(slow, try StudyExport.snapshot(context))
        XCTAssertTrue(Set(journal.pieces).isSubset(of: try pieceIDs(slow)), "every journal piece is in the archive")
        XCTAssertTrue(try changeIDs(slow).contains(journal.erase), "and its erase")
        let worker = await StudyExport.journalPieces(container, lost: [])
        let read = try XCTUnwrap(worker)
        XCTAssertEqual(Set(read.map(\.uid)), Set(journal.pieces), "the worker reads the journal's pieces and no other")
        XCTAssertFalse(read.contains(where: \.lost), "none is marked lost: `lost` is the worker's own")
    }

    /// A worker read that gives nothing back is never a journal without pieces: each try is spoiled, and after the
    /// tries it is the snapshot at once, which holds every journal piece.
    func testAWorkerReadThatGivesNothingNeverDropsTheJournal() async throws {
        try study()
        let journal = try journalDays()
        let atOnce = count("snapshotAtOnce"), unread = count("snapshotJournalUnread")
        let result = try await StudyExport.snapshotPaced(context, pause: {}, journal: { _, _ in nil })
        XCTAssertEqual(count("snapshotJournalUnread"), unread + 3, "each try spoiled")
        XCTAssertEqual(count("snapshotAtOnce"), atOnce + 1, "then the snapshot at once")
        XCTAssertTrue(Set(journal.pieces).isSubset(of: try pieceIDs(result)), "with every journal piece")
        try assertSame(result, try StudyExport.snapshot(context))
    }

    /// A journal day's ink on a verse's words (a "words" piece, as the sermon scroll's pens write one) is not on its
    /// own leaf: the paced archive would draw that ink from rows without it, so it is the snapshot at once instead.
    /// Before, the paced archive's `scripture_ink` row for it held no strokes (the branch review's question).
    func testAJournalDaysInkOnTheWordsIsTheSnapshotAtOnce() async throws {
        try study()
        try journalDays()
        let day = SermonSession(uid: "journal-2026-12-03")
        context.insert(day)
        try context.save()
        let ink = try actions.writeSermonInk(day, drop: "page-1", anchor: try anchor(),
                                             strokes: [InkStroke(color: "blue", width: 0.12, points: [[0.1, 0.2, 0.5], [1.2, 0.4, 0.7]])])
        XCTAssertTrue(try XCTUnwrap(actions.writingPieces(place: ink.uid).first).isJournalDays)
        let atOnce = count("snapshotAtOnce"), notLeaf = count("snapshotJournalNotLeaf")
        let result = try await StudyExport.snapshotPaced(context, pause: {})
        XCTAssertEqual(count("snapshotJournalNotLeaf"), notLeaf + 1, "seen once, not retried")
        XCTAssertEqual(count("snapshotAtOnce"), atOnce + 1, "then the snapshot at once")
        try assertSame(result, try StudyExport.snapshot(context))
    }

    /// A journal stroke and its erase saved from elsewhere while the worker reads: the archive never holds the
    /// stroke without its erase. Two things hold it: the changes are read after the pieces (the source guard
    /// `test_the_archive_reads_the_journal_on_a_worker_in_order`), and a save in this process reaches the save count
    /// before the read comes back, spoiling the try. In-process the second always comes first, so this test can't
    /// show the order alone; an arrival from iCloud whose notice comes late is what the order is for.
    func testAStrokeAndItsEraseSavedDuringTheReadComeTogether() async throws {
        try study()
        try journalDays()
        let day = "journal-2026-12-03", leaf = SermonScroll.leafUID(day)
        let made = Box<(piece: String, erase: String)?>(nil)
        let container = self.container!
        let result = try await StudyExport.snapshotPaced(context, pause: {}, journal: { reading, lost in
            // Saved once, through a context of its own, before the worker reads (the save count's bump may come later).
            guard await MainActor.run(body: { made.value == nil }) else { return await StudyExport.journalPieces(reading, lost: lost) }
            let other = ModelContext(container)
            let anchor = Anchor(book: "Example", chapter: 1, start: 2, end: 2, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
            let piece = WritingPiece(placeKind: "leaf", placeUID: leaf, anchor: anchor, space: "drawing-1000",
                                     elements: [WritingElement.make(DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[1, 1, 0.5], [9, 9, 0.5]]),
                                                                    kind: "stroke", id: "late")], device: "elsewhere")
            piece.sessionUID = day; piece.pageUID = "page-1"
            other.insert(piece)
            let erase = WritingChange(placeUID: leaf, action: "remove", elementIDs: ["late"], device: "elsewhere")
            other.insert(erase)
            let pair = (piece.uid, erase.uid)
            try? other.save()
            await MainActor.run { made.value = pair }
            return await StudyExport.journalPieces(reading, lost: lost)
        })
        let pair = try XCTUnwrap(made.value)
        let pieces = try pieceIDs(result), changes = try changeIDs(result)
        if pieces.contains(pair.piece) {
            XCTAssertTrue(changes.contains(pair.erase), "the stroke is never in the archive without its erase")
        }
        XCTAssertTrue(pieces.contains(pair.piece), "saved before the read, so it is in it")
    }
}

/// On a private copy of his study (WOL_RESPONSIVENESS_AUDIT=1, WOL_STORE_DIR under .local): the snapshot
/// at once against the paced read's longest hold of the main actor between two pauses, and its last step.
@MainActor final class SpeedAuditSevenStudyCopy: XCTestCase {
    func testPacedStepsOnCopiedStudy() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["WOL_RESPONSIVENESS_AUDIT"] == "1", let path = env["WOL_STORE_DIR"], path.contains("/.local/") else {
            throw XCTSkip("Use WOL_RESPONSIVENESS_AUDIT=1 with a private .local WOL_STORE_DIR fixture")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let container = try ModelContainer(for: Schema(StudySchema.models),
                                           configurations: ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none))
        let context = container.mainContext
        for round in 1...3 {
            let t0 = Date()
            _ = try StudyExport.snapshot(context)
            let atOnce = Date().timeIntervalSince(t0)
            let last = Box(Date()), longest = Box(0.0), steps = Box(0)
            let t1 = Date()
            _ = try await StudyExport.snapshotPaced(context, pause: {
                longest.value = max(longest.value, Date().timeIntervalSince(last.value)); steps.value += 1
                try? await Task.sleep(for: .milliseconds(8))
                last.value = Date()
            })
            let tail = Date().timeIntervalSince(last.value)
            print(String(format: "PACED round %d: at once %.3f s; paced longest step %.3f s, last step %.3f s, %d pauses, %.3f s in all",
                         round, atOnce, longest.value, tail, steps.value, Date().timeIntervalSince(t1)))
        }
        // Where the last step's time goes: the body's sections, timed on their own (the audit only).
        let actions = StudyActions(context: context)
        func time(_ name: String, _ work: () throws -> Void) rethrows {
            let t = Date(); try work(); print(String(format: "SECTION %-28@ %.3f s", name as NSString, Date().timeIntervalSince(t)))
        }
        func all<T: PersistentModel>(_ type: T.Type) throws -> [T] { try context.fetch(FetchDescriptor<T>()) }
        let rows = actions.writingRows()
        let stamp = ISO8601DateFormatter(); stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso: (Date?) -> Any = { $0.map { stamp.string(from: $0) } ?? NSNull() }
        try time("notes resolved, sorted") { _ = NoteRows.resolved(try all(Note.self)).sorted { $0.createdAt < $1.createdAt } }
        try time("marks, versions") { _ = try all(Mark.self); _ = try all(MarkVersion.self) }
        time("orphan marks (x2 in body)") { _ = actions.orphanMarks() }
        try time("revisions") { _ = try all(NoteRevision.self) }
        time("missing files checks") { _ = DrawingFiles.missingPageWriting(in: context).union(DrawingFiles.missingPieces(in: context)) }
        time("earlier writing bytes") { _ = actions.earlierWritingBytes() }
        try time("photos, drawings bytes") { for p in try all(PagePhoto.self) { _ = actions.photoBytes(p) }; for d in try all(Drawing.self) { _ = actions.drawingBytes(d) } }
        try time("scripture ink rows") { _ = ScriptureInks.exportRows(try all(ScriptureInk.self), strokes: { (try? JSONEncoder().encode(actions.drawnStrokes($0, rows: rows))) ?? $0.strokes }) }
        try time("page writing rows") { _ = PageWritings.exportRows(try all(PageWriting.self), drawing: { actions.drawnDrawing($0, rows: rows) }) }
        try time("retained context") { _ = StudyRetainedContext.exportRows(try all(HistoryEvent.self)) }
        try time("questions") { _ = Questions.exportRows(try all(QuestionFlag.self)) }
        try time("prayers") { _ = try Prayers.exportRows(context) }
        try time("drafts") { _ = StudyExport.drafts(try all(Draft.self), notes: Set(try all(Note.self).map(\.uid))) }
        try time("sermons") { _ = SermonRecord.exportRows(sermons: try all(SermonSession.self), passages: try all(SermonPassage.self), entries: try all(SermonEntry.self)) }
        try time("workflows, clippings") { _ = try StudyWorkflows.exportRows(context); _ = try Clippings.exportRows(context) }
        try time("feature use, leaves") { _ = FeatureUseArchive.rows(try all(FeatureUse.self)); _ = WritingLeaves.exportRows(try all(WritingLeaf.self), iso: iso) }
    }
}

@MainActor private final class PauseCounter { var n = 0 }
@MainActor private final class Box<T> { var value: T; init(_ value: T) { self.value = value } }
