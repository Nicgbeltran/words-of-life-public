import CoreGraphics
import SwiftData
import XCTest

/// Round 2: synthetic fixtures only. Every test names the review's actual failing interleaving.
@MainActor
final class MarkReadingReviewTests: XCTestCase {
    nonisolated static func mixedReading(_ data: DrawingData) -> MarkReading.Result {
        MarkReading.evaluate(data, vocabulary: []) { _, _, _, _ in
            [.init(box: CGRect(x: 100, y: 100, width: 200, height: 20), candidates: [.init(text: "Written words", confidence: 1)])]
        }.result
    }
    struct Fixture {
        var container: ModelContainer
        var model: AppModel
        var controller: DrawingController
        var flagID: String
        var drawingID: String
        var note: Note
        var data: DrawingData
        @MainActor var actions: StudyActions { model.actions }
        @MainActor var flag: QuestionFlag { actions.questionFlag(flagID)! }
    }

    func fixture(mixed: Bool = false) throws -> Fixture {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "wol-mark-review-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        var data = DrawingData(width: 1000, height: 700, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [300, 120, 0.5]])])
        if mixed { data.texts = [.init(x: 20, y: 200, width: 250, size: 24, color: "ink", text: "Typed context")] }
        let drawing = try model.actions.saveDrawing(data)
        let note = try model.actions.newNote(StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1),
                                             body: DrawingFormat.reference(drawing.uid))
        let flag = try model.actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 5, y: 5, width: 600, height: 300))
        XCTAssertTrue(try model.actions.recordReading(.init(raw: "Initial words", text: "Initial words"), for: flag.uid))
        model.open(note)
        model.drawing = AppModel.DrawingRequest(replacing: drawing.uid, initial: data)
        let controller = DrawingController()
        controller.questions = model.actions.questionMarks(onDrawing: drawing.uid)
        controller.questionsBaseline = controller.questions
        controller.baseline = data.strokes; controller.baselineTexts = data.texts
        model.activeDrawing = controller
        model.prepareMarkReading(controller, replacing: drawing.uid)
        return Fixture(container: container, model: model, controller: controller, flagID: flag.uid, drawingID: drawing.uid, note: note, data: data)
    }

    /// B1/P0: actual labelQuestion op between opening and saving the canvas editor.
    func testStaleCanvasCorrectionDoesNotOverwriteOpsWordsAndKeepsDraft() throws {
        let f = try fixture(), opened = f.controller.questions[0], lease = f.controller.savedMarkLeases[f.flagID]
        var draft = MarkWordsDraft(); draft.open(opened, source: lease); draft.words = "My pending draft"
        let report = ClaudeOps.run(["id": UUID().uuidString, "model": "review-test", "request": "Synthetic correction",
                                   "ops": [["op": "labelQuestion", "question": f.flagID, "label": "Newer saved words"]]], name: "review", model: f.model)
        XCTAssertEqual(report.outcomes.map(\.status), ["did"])
        let rejected = f.controller.correctMark(opened, words: draft.words, source: draft.source)
        XCTAssertFalse(rejected.accepted)
        XCTAssertEqual(f.flag.wordLabel, "Newer saved words")
        XCTAssertEqual(f.controller.questions[0].label, "Newer saved words")
        draft.receive(try XCTUnwrap(rejected.mark), source: rejected.lease)
        XCTAssertEqual(draft.words, "My pending draft")
        XCTAssertEqual(draft.conflict?.label, "Newer saved words")
        // Only an explicit comparison/override permits replacing the newly observed words.
        draft.compare(try XCTUnwrap(draft.conflict), source: draft.conflictSource, keepDraft: true)
        XCTAssertTrue(f.controller.correctMark(try XCTUnwrap(draft.observed), words: draft.words, source: draft.source).accepted)
        XCTAssertEqual(f.flag.wordLabel, "My pending draft")
    }

    /// B2: both public save paths refuse before making an immutable drawing or note revision.
    func testMarkConflictPreflightsSaveAndSaveCloseAndKeepsRecovery() throws {
        for close in [false, true] {
            let f = try fixture(), opened = f.controller.questions[0]
            XCTAssertTrue(f.controller.correctMark(opened, words: "Canvas correction", source: f.controller.savedMarkLeases[f.flagID]).accepted)
            XCTAssertTrue(f.controller.questionsChanged, "pending page baseline must still detect a later conflicting correction")
            try f.actions.label(f.flag, "Remote correction")
            let folder = FileManager.default.temporaryDirectory.appending(path: "wol-mark-save-conflict-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            // Whole seconds: the checkpoint's ISO 8601 date drops fractions, so a read-back copy compares equal.
            let now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
            f.controller.saving.recoveryAt = now
            let copy = DrawingCheckpoint(editing: try XCTUnwrap(f.model.editing), replacing: f.drawingID, drawing: f.data,
                                         savedAt: now, questions: f.controller.questions)
            try DrawingCheckpoint.write(try copy.encoded(), in: folder)
            let beforeBody = f.actions.body(f.note), beforeRevisions = f.actions.revisions(of: f.note.uid).count
            let beforeDrawings = f.actions.fetch(Drawing.self).count, request = f.model.drawing?.id
            XCTAssertFalse(close ? f.model.finishDrawing(f.data) : f.model.keepDrawing(f.data))
            XCTAssertEqual(f.model.drawing?.id, request, "Save and close must keep the canvas on conflict")
            XCTAssertEqual(f.actions.body(f.note), beforeBody)
            XCTAssertEqual(f.actions.revisions(of: f.note.uid).count, beforeRevisions)
            XCTAssertEqual(f.actions.fetch(Drawing.self).count, beforeDrawings)
            XCTAssertEqual(f.flag.drawingUID, f.drawingID)
            XCTAssertEqual(f.actions.questions(of: f.note).map(\.text), ["Remote correction"], "the flag stays in its note's lists")
            XCTAssertEqual(f.controller.questions[0].label, "Canvas correction")
            XCTAssertEqual(f.controller.saving.recoveryAt, now)
            XCTAssertEqual(DrawingCheckpoint.read(in: folder), copy)
            XCTAssertNotNil(f.model.problem)
        }
    }

    func testRecordQuestionsPreflightDoesNotUnflagOtherMarksOnConflict() throws {
        let f = try fixture()
        let other = try f.actions.flagQuestion(on: f.note, drawing: f.drawingID, region: CGRect(x: 700, y: 400, width: 50, height: 50))
        let before = f.controller.questions[0]
        let pending = MarkLabel.correcting(before, words: "Pending")
        try f.actions.label(f.flag, "Newer")
        XCTAssertThrowsError(try f.actions.recordQuestions([pending], baseline: [before, MarkLabel.mark(other)], noteUID: f.note.uid,
                                                         drawing: "unsaved-new-drawing", replacing: f.drawingID))
        XCTAssertNil(other.removedAt)
        XCTAssertEqual(other.drawingUID, f.drawingID)
    }

    /// B3: source clocks/tombstones stay independent of correction clocks, including empty words.
    func testDuplicateMachineWinnerKeepsCorrectionInListsRereadAndArchiveRestore() throws {
        for correction in ["User correction", ""] {
            let f = try fixture()
            try f.actions.label(f.flag, correction)
            var nextData = f.data
            nextData.strokes.append(.init(tool: "pen", color: "ink", size: 3, points: [[400, 200, 0.5], [500, 200, 0.5]]))
            let newerDrawing = try f.actions.saveDrawing(nextData)
            let duplicate = QuestionFlag(uid: f.flagID, noteUID: f.note.uid)
            duplicate.drawingUID = newerDrawing.uid; duplicate.region = f.flag.region
            duplicate.label = "Later machine words"; duplicate.labelOrigin = "recognized"; duplicate.labelRevision = "later-machine"
            duplicate.updatedAt = Date.now.addingTimeInterval(60)
            f.container.mainContext.insert(duplicate)
            try f.container.mainContext.save()
            try f.actions.edit(f.note, from: f.actions.current(f.note), body: DrawingFormat.reference(newerDrawing.uid))
            XCTAssertEqual(f.flag.drawingUID, newerDrawing.uid, "keep the newest source")
            XCTAssertEqual(f.flag.wordLabel, correction)
            XCTAssertEqual(f.actions.questions(of: f.note).map(\.text), [correction])
            XCTAssertFalse(try f.actions.recordReading(.init(raw: "Another OCR", text: "Another OCR"), for: f.flagID, lease: .init(f.flag)))
            let section = Questions.exportRows(f.actions.fetch(QuestionFlag.self))
            let rows = try XCTUnwrap(section["questions"] as? [[String: Any]])
            XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows[0]["label"] as? String, correction)
            // Resolving/exporting an already-resolved subset must not forget the other copy.
            let subset = try XCTUnwrap(Questions.exportRows([f.flag])["questions"] as? [[String: Any]])
            XCTAssertEqual(subset[0]["corrected_label"] as? String, correction)
            let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            XCTAssertEqual(try Questions.importRows(section, context: other.mainContext), 1)
            let restored = try XCTUnwrap(other.mainContext.fetch(FetchDescriptor<QuestionFlag>()).first)
            XCTAssertEqual(restored.wordLabel, correction); XCTAssertEqual(restored.wordOrigin, "user")
            XCTAssertFalse(try StudyActions(context: other.mainContext).recordReading(.init(raw: "New OCR", text: "New OCR"), for: f.flagID))
            duplicate.removedAt = .now; duplicate.updatedAt = duplicate.updatedAt.addingTimeInterval(1)
            XCTAssertTrue(f.actions.questions(of: f.note).isEmpty, "an older correction never resurrects a newer tombstone")
            let removed = try XCTUnwrap(Questions.exportRows(f.actions.fetch(QuestionFlag.self))["questions"] as? [[String: Any]])
            XCTAssertEqual(removed[0]["corrected_label"] as? String, correction)
            XCTAssertTrue(removed[0]["removed_at"] is String)
        }
    }
    func testLegacyCorrectionDoesNotBorrowALaterSourceClock() throws {
        let f = try fixture(), legacy = f.flag
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        legacy.correctedLabel = "Legacy correction"; legacy.correctionRevision = "legacy"
        legacy.correctionUpdatedAt = nil; legacy.createdAt = start; legacy.updatedAt = start.addingTimeInterval(100)
        legacy.resolvedCorrection = nil
        let newerEdit = QuestionFlag(uid: f.flagID, noteUID: f.note.uid)
        newerEdit.drawingUID = f.drawingID; newerEdit.region = legacy.region
        newerEdit.correctedLabel = "New dated correction"; newerEdit.correctionRevision = "dated"
        newerEdit.correctionUpdatedAt = start.addingTimeInterval(10)
        newerEdit.createdAt = start; newerEdit.updatedAt = start.addingTimeInterval(20)
        f.container.mainContext.insert(newerEdit)
        try f.container.mainContext.save()
        XCTAssertEqual(f.flag.updatedAt, legacy.updatedAt, "the source still follows its own clock")
        XCTAssertEqual(f.flag.wordLabel, "New dated correction")
    }

    /// Real controller worker scheduling, but deterministic recognition and no Vision/model cost.
    func delayedRead(_ f: Fixture, text: String = "Delayed OCR") -> (XCTestExpectation, XCTestExpectation, DispatchSemaphore) {
        let started = expectation(description: "recognition began"), delivered = expectation(description: "saved-state decision made")
        let release = DispatchSemaphore(value: 0)
        f.controller.markRecognizer = { (_: DrawingData) -> MarkReading.Result in
            started.fulfill()
            _ = release.wait(timeout: .now() + 10)
            return .init(raw: text, text: text)
        }
        let actual = f.controller.readingRead!
        f.controller.readingRead = { (id: String, result: MarkReading.Result, observed: QuestionMark, source: MarkLabel.Lease?, matchesSavedInk: Bool) -> MarkLabel.Delivery in
            defer { delivered.fulfill() }
            return actual(id, result, observed, source, matchesSavedInk)
        }
        f.controller.readWords(for: f.flagID) { f.data }
        return (started, delivered, release)
    }

    /// B4: a saved correction arriving during OCR is refreshed, never replaced on the canvas.
    func testDelayedOCRRefreshesRemoteCorrectionBeforeCanvasDelivery() async throws {
        let f = try fixture(), (started, delivered, release) = delayedRead(f)
        await fulfillment(of: [started], timeout: 5)
        try f.actions.label(f.flag, "Remote words")
        release.signal()
        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertEqual(f.flag.wordLabel, "Remote words")
        XCTAssertEqual(f.controller.questions[0].label, "Remote words")
        XCTAssertEqual(f.controller.questionsBaseline[0].label, "Remote words")
        XCTAssertFalse(f.controller.questionsChanged)
    }

    func testDelayedOCRDoesNotLabelAReplacedDrawingWithOldInk() async throws {
        let f = try fixture(), (started, delivered, release) = delayedRead(f)
        await fulfillment(of: [started], timeout: 5)
        var newer = f.data
        newer.strokes[0].points = [[100, 100, 0.5], [400, 100, 0.5]]
        let drawing = try f.actions.saveDrawing(newer)
        let previousRevision = f.flag.wordRevision
        try f.actions.recordQuestions(nil, noteUID: f.note.uid, drawing: drawing.uid, replacing: f.drawingID)
        XCTAssertEqual(f.flag.wordRevision, previousRevision)
        release.signal()
        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertEqual(f.flag.wordLabel, "Initial words")
        XCTAssertEqual(f.flag.drawingUID, drawing.uid)
        XCTAssertEqual(f.controller.questions[0].label, "Initial words")
        XCTAssertEqual(f.controller.savedMarkLeases[f.flagID]?.drawingUID, drawing.uid)
        XCTAssertEqual(f.controller.savedDrawingUID, f.drawingID, "the canvas still shows its older source")
    }

    func testDelayedOCROwnSaveCanRebaseToTheSameInksNewDrawing() async throws {
        for close in [false, true] {
            let f = try fixture(), (started, delivered, release) = delayedRead(f)
            await fulfillment(of: [started], timeout: 5)
            XCTAssertTrue(close ? f.model.finishDrawing(f.data) : f.model.keepDrawing(f.data))
            XCTAssertNotEqual(f.flag.drawingUID, f.drawingID)
            release.signal()
            await fulfillment(of: [delivered], timeout: 5)
            XCTAssertEqual(f.flag.wordLabel, "Delayed OCR")
            XCTAssertEqual(f.controller.questions[0].label, "Delayed OCR")
        }
    }

    func testLeafOwnSaveAdoptsDelayedRecognitionForExistingAndNewFlags() async throws {
        for newFlag in [false, true] {
            var f = try fixture()
            XCTAssertTrue(try f.actions.moveNoteHandwriting(f.note))
            let leaf = try XCTUnwrap(f.actions.leaf(WritingLeaves.noteUID(f.note.uid)))
            f.model.drawing = nil; f.model.openLeaf(leaf)
            let request = try XCTUnwrap(f.model.drawing)
            f.controller.usesLeafHistory = true; f.controller.leafBaseline = request.leafBaseline
            f.controller.leafHistory.adoptBaseline(f.controller.canvasLeafBaseline)
            f.model.restoreMarkReading(f.controller, request: request)
            if newFlag {
                let mark = QuestionMark(rect: try XCTUnwrap(f.actions.leafFlagRegion(f.flag)))
                f.flagID = mark.id; f.controller.questions.append(mark)
            }
            let (started, delivered, release) = delayedRead(f)
            await fulfillment(of: [started], timeout: 5)
            XCTAssertTrue(f.model.keepDrawing(f.data))
            let saved = try XCTUnwrap(f.actions.questionFlag(f.flagID))
            XCTAssertEqual(saved.leafUID, leaf.uid)
            XCTAssertEqual(f.controller.savedMarkLeases[f.flagID]?.leafUID, leaf.uid)
            release.signal()
            await fulfillment(of: [delivered], timeout: 5)
            XCTAssertEqual(saved.wordLabel, "Delayed OCR")
            XCTAssertEqual(f.controller.questions.first { $0.id == f.flagID }?.label, "Delayed OCR")
            let snapshot = try XCTUnwrap(f.actions.markReadingSnapshot(saved))
            XCTAssertEqual(snapshot.drawing.strokes, f.data.strokes)
            XCTAssertEqual(snapshot.drawing.strokes[0].size, 3)
            XCTAssertEqual(DrawingSelection.bounds(snapshot.drawing.strokes), CGRect(x: 98.5, y: 98.5, width: 203, height: 23))
            XCTAssertEqual(650 / Double(snapshot.drawing.width) * snapshot.drawing.strokes[0].size, 1.95, accuracy: 0.001)
            var changedInk = snapshot.drawing
            changedInk.strokes.append(.init(tool: "pen", color: "blue", size: 4, points: [[110, 105, 0.5], [120, 110, 0.5]]))
            try f.actions.writeLeaf(leaf, page: try XCTUnwrap(request.pageUID), baseline: f.actions.leafElements(leaf), drawing: changedInk)
            XCTAssertFalse(try f.actions.recordReading(.init(raw: "Stale ink", text: "Stale ink"), for: f.flagID, lease: snapshot.lease))
            XCTAssertEqual(saved.wordLabel, "Delayed OCR")
            var draft = MarkWordsDraft(); draft.open(snapshot.mark, source: snapshot.lease); draft.words = "Pending correction"
            let newer = try XCTUnwrap(f.actions.markReadingSnapshot(saved))
            XCTAssertEqual(newer.mark.rect, snapshot.mark.rect, "the source ink changed without changing its bounding rectangle")
            XCTAssertFalse(draft.receive(newer.mark, source: newer.lease))
            XCTAssertEqual(draft.words, "Pending correction"); XCTAssertNotNil(draft.conflict)
        }
    }

    func testSavedRereadOwnsItsScratchContainerBeforeItsFirstActorTurn() async throws {
        #if !DEBUG
        throw XCTSkip("Injected recognition is available only in Debug")
        #endif
        let previousDirectory = ProcessInfo.processInfo.environment["WOL_STORE_DIR"]
        let previousRecognizer = ProcessInfo.processInfo.environment["WOL_MARK_RECOGNIZER"]
        setenv("WOL_STORE_DIR", NSTemporaryDirectory(), 1)
        setenv("WOL_MARK_RECOGNIZER", "Retained batch words", 1)
        defer {
            if let previousDirectory { setenv("WOL_STORE_DIR", previousDirectory, 1) } else { unsetenv("WOL_STORE_DIR") }
            if let previousRecognizer { setenv("WOL_MARK_RECOGNIZER", previousRecognizer, 1) } else { unsetenv("WOL_MARK_RECOGNIZER") }
        }
        var f: Fixture? = try fixture()
        let model = try XCTUnwrap(f?.model), flagID = try XCTUnwrap(f?.flagID)
        weak var container = f?.container
        let batch = model.rereadMarks([flagID])
        // No actor turn has run: the job must already own its container, rather than relying
        // on the caller's fixture or on the scheduler reaching the Task closure first.
        f = nil
        let retained = try XCTUnwrap(container, "the batch owns its scratch store before suspension")
        // The model's normal changed() observers may take another main-actor turn after the
        // batch completes; this test owns their fixture through its final assertions too.
        defer { withExtendedLifetime(retained) {} }
        await batch.value
        XCTAssertTrue(model.markReadingIDs.isEmpty)
        XCTAssertEqual(model.message, "Read words for 1 mark")
    }

    func testGlobalRereadIncludesLeafFlagsWithoutLegacyDrawingIDs() async throws {
        #if !DEBUG
        throw XCTSkip("Injected recognition is available only in Debug")
        #endif
        let f = try fixture()
        defer { withExtendedLifetime(f.container) {} }
        XCTAssertTrue(try f.actions.moveNoteHandwriting(f.note))
        let leaf = try XCTUnwrap(f.actions.leaf(WritingLeaves.noteUID(f.note.uid)))
        let mark = QuestionMark(rect: try XCTUnwrap(f.actions.leafFlagRegion(f.flag)))
        let opened = f.actions.leafQuestionMarks(leaf, page: f.drawingID)
        try f.actions.recordLeafQuestions(opened + [mark], baseline: opened, leaf: leaf, page: f.drawingID)
        let flag = try XCTUnwrap(f.actions.questionFlag(mark.id))
        XCTAssertTrue(flag.drawingUID.isEmpty)
        let previousDirectory = ProcessInfo.processInfo.environment["WOL_STORE_DIR"]
        let previousRecognizer = ProcessInfo.processInfo.environment["WOL_MARK_RECOGNIZER"]
        setenv("WOL_STORE_DIR", NSTemporaryDirectory(), 1)
        setenv("WOL_MARK_RECOGNIZER", "Leaf machine reading", 1)
        defer {
            if let previousDirectory { setenv("WOL_STORE_DIR", previousDirectory, 1) } else { unsetenv("WOL_STORE_DIR") }
            if let previousRecognizer { setenv("WOL_MARK_RECOGNIZER", previousRecognizer, 1) } else { unsetenv("WOL_MARK_RECOGNIZER") }
        }
        let batch = f.model.rereadAllMarks()
        await batch.value
        XCTAssertTrue(f.model.markReadingIDs.isEmpty, "the whole batch has finished, not just the first label")
        XCTAssertEqual(flag.wordLabel, "Leaf machine reading")
        let snapshot = try XCTUnwrap(f.actions.markReadingSnapshot(flag))
        XCTAssertEqual(snapshot.mark.rect, try XCTUnwrap(f.actions.leafFlagRegion(flag)))
        XCTAssertEqual(DrawingSelection.bounds(snapshot.drawing.strokes), CGRect(x: 98.5, y: 98.5, width: 203, height: 23))
        XCTAssertEqual(650 / Double(snapshot.drawing.width) * snapshot.drawing.strokes[0].size, 1.95, accuracy: 0.001)
        try f.actions.remove(leaf)
        XCTAssertFalse(f.model.questionReadingRead(flag.uid, .init(raw: "Removed leaf", text: "Removed leaf"),
            expected: snapshot.mark, source: snapshot.lease, matchesSavedInk: true).accepted)
        XCTAssertEqual(flag.wordLabel, "Leaf machine reading")
        try f.actions.remove(leaf, restore: true)
        let restored = try XCTUnwrap(f.actions.markReadingSnapshot(flag))
        XCTAssertTrue(f.model.correctMarkWords(restored.mark, words: "Corrected leaf words", source: restored.lease).accepted)
        XCTAssertEqual(flag.wordLabel, "Corrected leaf words")
    }
    func testOwnSaveOfDifferentInkDoesNotRebaseAnOlderReading() async throws {
        let f = try fixture(), (started, delivered, release) = delayedRead(f)
        delivered.isInverted = true
        await fulfillment(of: [started], timeout: 5)
        var otherInk = f.data
        otherInk.strokes[0].points = [[100, 100, 0.5], [500, 100, 0.5]]
        XCTAssertTrue(f.model.keepDrawing(otherInk))
        release.signal()
        for _ in 0..<500 where f.controller.isReading(f.flagID) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(f.controller.isReading(f.flagID), "await actual job completion, not a guessed delay")
        await fulfillment(of: [delivered], timeout: 0.01)
        XCTAssertEqual(f.flag.wordLabel, "Initial words")
        XCTAssertEqual(f.controller.questions[0].label, "Initial words")
    }

    /// B5: typed words survive a machine-only revision and save against its new lease.
    func testTypingDuringDelayedRereadRebasesTheDraftAndSaves() async throws {
        let f = try fixture()
        var draft = MarkWordsDraft(); draft.open(f.controller.questions[0], source: f.controller.savedMarkLeases[f.flagID])
        let (started, delivered, release) = delayedRead(f, text: "New machine reading")
        await fulfillment(of: [started], timeout: 5)
        draft.words = "Typed during reread"
        release.signal()
        await fulfillment(of: [delivered], timeout: 5)
        draft.receive(f.controller.questions[0], source: f.controller.savedMarkLeases[f.flagID])
        XCTAssertEqual(draft.words, "Typed during reread")
        XCTAssertEqual(draft.observed?.label, "New machine reading")
        XCTAssertNil(draft.conflict)
        XCTAssertTrue(f.controller.correctMark(try XCTUnwrap(draft.observed), words: draft.words, source: draft.source).accepted)
        XCTAssertEqual(f.flag.wordLabel, "Typed during reread")
        XCTAssertEqual(f.flag.wordOrigin, "user")
    }
    func testLastTickMachineRebaseKeepsAnUnchangedExplicitConfirmation() throws {
        let f = try fixture(), opened = f.controller.questions[0]
        var draft = MarkWordsDraft(); draft.open(opened, source: f.controller.savedMarkLeases[f.flagID])
        let delivery = f.model.questionReadingRead(f.flagID, .init(raw: "Later machine words", text: "Later machine words"),
                                                  expected: opened, source: draft.source, matchesSavedInk: true)
        XCTAssertTrue(delivery.accepted)
        let rejected = f.controller.correctMark(opened, words: draft.words, source: draft.source)
        XCTAssertFalse(rejected.accepted)
        XCTAssertTrue(draft.receive(try XCTUnwrap(rejected.mark), source: rejected.lease, preservingDraft: true))
        XCTAssertEqual(draft.words, "Initial words", "Save confirms these exact words, even without a typing change")
        XCTAssertTrue(f.controller.correctMark(try XCTUnwrap(draft.observed), words: draft.words, source: draft.source).accepted)
        XCTAssertEqual(f.flag.wordLabel, "Initial words")
        XCTAssertEqual(f.flag.wordOrigin, "user")
    }
    func testSavedRereadRefreshesTheCanvasLeaseWhileKeepingATypedDraft() async throws {
        #if !DEBUG
        // Its reading comes from the injected recognizer, which only a Debug build takes (MarkReading.swift).
        throw XCTSkip("A Release build reads marks with Vision only (WOL_MARK_RECOGNIZER is Debug's)")
        #endif
        let f = try fixture()
        defer { withExtendedLifetime(f.container) {} }
        let previousDirectory = ProcessInfo.processInfo.environment["WOL_STORE_DIR"]
        let previousRecognizer = ProcessInfo.processInfo.environment["WOL_MARK_RECOGNIZER"]
        setenv("WOL_STORE_DIR", NSTemporaryDirectory(), 1)
        setenv("WOL_MARK_RECOGNIZER", "Saved machine reading", 1)
        defer {
            if let previousDirectory { setenv("WOL_STORE_DIR", previousDirectory, 1) } else { unsetenv("WOL_STORE_DIR") }
            if let previousRecognizer { setenv("WOL_MARK_RECOGNIZER", previousRecognizer, 1) } else { unsetenv("WOL_MARK_RECOGNIZER") }
        }
        var draft = MarkWordsDraft(); draft.open(f.controller.questions[0], source: f.controller.savedMarkLeases[f.flagID])
        let batch = f.model.rereadMarks([f.flagID])
        draft.words = "Typed while saved reread runs"
        await batch.value
        XCTAssertEqual(f.flag.wordLabel, "Saved machine reading")
        XCTAssertEqual(f.controller.savedMarkLeases[f.flagID], MarkLabel.Lease(f.flag))
        draft.receive(f.controller.questions[0], source: f.controller.savedMarkLeases[f.flagID])
        XCTAssertEqual(draft.words, "Typed while saved reread runs")
        XCTAssertTrue(f.controller.correctMark(try XCTUnwrap(draft.observed), words: draft.words, source: draft.source).accepted)
        XCTAssertEqual(f.flag.wordLabel, "Typed while saved reread runs")
    }

    /// B8: initial lasso words, actual Save, saved-region reread, then canvas snapshot reread.
    func testMixedSelectionKeepsTypedWordsThroughSaveAndBothRereads() async throws {
        let f = try fixture(mixed: true)
        let store = StrokeStore()
        store.controller = f.controller; store.extras.controller = f.controller
        store.strokesList = f.data.strokes; store.textList = f.data.texts
        f.controller.surface = store
        let initial = await Task.detached { Self.mixedReading(f.data) }.value
        XCTAssertEqual(initial.text, "Written words Typed context")
        XCTAssertTrue(try f.actions.recordReading(initial, for: f.flagID))
        f.controller.questions = f.actions.questionMarks(onDrawing: f.drawingID)
        f.controller.questionsBaseline = f.controller.questions
        f.model.prepareMarkReading(f.controller, replacing: f.drawingID)
        XCTAssertTrue(f.model.keepDrawing(f.data))
        let saved = try XCTUnwrap(f.actions.drawing(f.flag.drawingUID)), mark = MarkLabel.mark(f.flag)
        let savedReading = await Task.detached { Self.mixedReading(MarkReading.region(saved, mark: mark)) }.value
        XCTAssertEqual(savedReading.text, initial.text)
        XCTAssertTrue(try f.actions.recordReading(savedReading, for: f.flagID, lease: .init(f.flag)))
        f.controller.adoptSavedMarks(f.actions.questionLeases(onDrawing: f.flag.drawingUID))
        f.controller.questionsBaseline = f.controller.questions
        let delivered = expectation(description: "mixed canvas reread")
        f.controller.markRecognizer = Self.mixedReading
        let actual = f.controller.readingRead!
        f.controller.readingRead = { (id: String, result: MarkReading.Result, observed: QuestionMark, source: MarkLabel.Lease?, matchesSavedInk: Bool) -> MarkLabel.Delivery in
            defer { delivered.fulfill() }
            return actual(id, result, observed, source, matchesSavedInk)
        }
        f.controller.readWords(in: f.controller.questions[0], page: CGSize(width: 1000, height: 700))
        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertEqual(f.controller.questions[0].label, initial.text)
        XCTAssertEqual(f.flag.wordLabel, initial.text)
    }

    /// Round 3/P0: actually reconstruct the canvas from disk after another writer corrected it.
    func testRecoveredCheckpointKeepsOriginalBaselineAcrossBothSavePaths() throws {
        for close in [false, true] {
            let f = try fixture(), original = f.controller.questions[0]
            XCTAssertTrue(f.controller.correctMark(original, words: "Checkpoint correction", source: f.controller.savedMarkLeases[f.flagID]).accepted)
            let folder = FileManager.default.temporaryDirectory.appending(path: "wol-reopened-mark-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let copy = DrawingCheckpoint(editing: try XCTUnwrap(f.model.editing), replacing: f.drawingID, drawing: f.data,
                                         savedAt: Date(timeIntervalSinceReferenceDate: 100), questions: f.controller.questions,
                                         questionsBaseline: f.controller.questionsBaseline, questionsNeedingComparison: [])
            try copy.write(in: folder)
            try f.actions.label(f.flag, "Newer correction")
            f.model.drawing = nil; f.model.activeDrawing = nil
            f.model.recoverDrawing(folder: folder)
            let reopened = try XCTUnwrap(f.model.drawing), controller = DrawingController()
            f.model.activeDrawing = controller
            f.model.restoreMarkReading(controller, request: reopened) // the actual DrawingSheet restoration path
            XCTAssertEqual(controller.questionsBaseline, [original])
            XCTAssertEqual(controller.questions[0].label, "Checkpoint correction")
            let count = f.actions.fetch(Drawing.self).count, body = f.actions.body(f.note)
            XCTAssertFalse(close ? f.model.finishDrawing(f.data) : f.model.keepDrawing(f.data))
            XCTAssertEqual(f.flag.wordLabel, "Newer correction")
            XCTAssertEqual(f.actions.fetch(Drawing.self).count, count)
            XCTAssertEqual(f.actions.body(f.note), body)
            XCTAssertEqual(f.model.drawing?.id, reopened.id)
            XCTAssertEqual(DrawingCheckpoint.read(in: folder), copy)
            // Resolve only after seeing the saved correction; the rejected draft survives.
            var draft = MarkWordsDraft()
            draft.open(controller.questions[0], source: controller.savedMarkLeases[f.flagID])
            let rejected = controller.correctMark(try XCTUnwrap(draft.observed), words: draft.words, source: draft.source)
            XCTAssertFalse(rejected.accepted)
            XCTAssertFalse(draft.receive(try XCTUnwrap(rejected.mark), source: rejected.lease, preservingDraft: true))
            XCTAssertEqual(draft.words, "Checkpoint correction")
            draft.compare(try XCTUnwrap(draft.conflict), source: draft.conflictSource, keepDraft: true)
            XCTAssertTrue(controller.correctMark(try XCTUnwrap(draft.observed), words: draft.words, source: draft.source).accepted)
            XCTAssertTrue(close ? f.model.finishDrawing(f.data) : f.model.keepDrawing(f.data))
            XCTAssertEqual(f.flag.wordLabel, "Checkpoint correction")
        }
    }

    func testOlderRecoveryRequiresComparisonAndKeepsThatRequirementOnRecheckpoint() throws {
        for close in [false, true] {
            let f = try fixture()
            let pending = MarkLabel.correcting(f.controller.questions[0], words: "Old checkpoint words")
            let folder = FileManager.default.temporaryDirectory.appending(path: "wol-legacy-mark-copy-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            // Exactly the old schema: no baseline or comparison field in the JSON.
            let old = DrawingCheckpoint(editing: try XCTUnwrap(f.model.editing), replacing: f.drawingID, drawing: f.data,
                                        savedAt: Date(timeIntervalSinceReferenceDate: 100), questions: [pending])
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: old.encoded()) as? [String: Any])
            XCTAssertNil(object["questionsBaseline"]); XCTAssertNil(object["questionsNeedingComparison"])
            try DrawingCheckpoint.write(try JSONSerialization.data(withJSONObject: object), in: folder)
            try f.actions.label(f.flag, "Newer correction")
            f.model.drawing = nil
            f.model.recoverDrawing(folder: folder)
            let controller = DrawingController()
            f.model.activeDrawing = controller
            f.model.restoreMarkReading(controller, request: try XCTUnwrap(f.model.drawing))
            XCTAssertEqual(controller.questionsNeedingComparison, [f.flagID])
            // A second recovery copy must not silently confer a trustworthy baseline on the old one.
            let recopy = DrawingCheckpoint(editing: try XCTUnwrap(f.model.editing), replacing: f.drawingID, drawing: f.data,
                                           savedAt: old.savedAt, questions: controller.questions,
                                           questionsBaseline: controller.questionsBaseline,
                                           questionsNeedingComparison: controller.questionsNeedingComparison.sorted())
            try recopy.write(in: folder)
            f.model.drawing = nil; f.model.recoverDrawing(folder: folder)
            f.model.restoreMarkReading(controller, request: try XCTUnwrap(f.model.drawing))
            let count = f.actions.fetch(Drawing.self).count
            XCTAssertFalse(close ? f.model.finishDrawing(f.data) : f.model.keepDrawing(f.data))
            XCTAssertEqual(f.actions.fetch(Drawing.self).count, count)
            XCTAssertEqual(f.flag.wordLabel, "Newer correction")
            let rejected = controller.correctMark(controller.questions[0], words: pending.label, source: controller.savedMarkLeases[f.flagID])
            XCTAssertFalse(rejected.accepted)
            XCTAssertTrue(controller.correctMark(try XCTUnwrap(rejected.mark), words: pending.label, source: rejected.lease).accepted)
            XCTAssertTrue(controller.questionsNeedingComparison.isEmpty)
            XCTAssertTrue(close ? f.model.finishDrawing(f.data) : f.model.keepDrawing(f.data))
            XCTAssertEqual(f.flag.wordLabel, pending.label)
        }
    }

    /// Round 3/P1: protected pre-origin words count as a correction, not just as a source field.
    func testProtectedLegacyDuplicateSurvivesReadAllExportAndFreshRestore() async throws {
        let f = try fixture(), legacy = f.flag
        legacy.label = "Protected legacy words"; legacy.labelOrigin = ""; legacy.labelRevision = ""
        legacy.correctedLabel = nil; legacy.correctionRevision = ""; legacy.correctionUpdatedAt = nil; legacy.resolvedCorrection = nil
        legacy.createdAt = Date(timeIntervalSinceReferenceDate: 1000)
        legacy.updatedAt = legacy.createdAt
        let duplicate = QuestionFlag(uid: f.flagID, noteUID: f.note.uid)
        duplicate.drawingUID = f.drawingID; duplicate.region = legacy.region
        duplicate.label = "Newer machine words"; duplicate.labelOrigin = "recognized"; duplicate.labelRevision = "machine"
        duplicate.updatedAt = legacy.updatedAt.addingTimeInterval(60)
        f.container.mainContext.insert(duplicate); try f.container.mainContext.save()
        XCTAssertEqual(f.flag.updatedAt, duplicate.updatedAt)
        XCTAssertEqual(f.flag.wordLabel, "Protected legacy words")
        XCTAssertEqual(f.flag.wordOrigin, "user")
        XCTAssertEqual(f.actions.questions(of: f.note).map(\.text), ["Protected legacy words"])
        XCTAssertFalse(try f.actions.recordReading(.init(raw: "Another OCR", text: "Another OCR"), for: f.flagID))
        let batch = f.model.rereadAllMarks()
        // Read all must not even enqueue an eligible job for the resolved UID.
        await batch.value
        XCTAssertFalse(f.model.markReadingIDs.contains(f.flagID))
        XCTAssertEqual(f.flag.wordLabel, "Protected legacy words")
        let section = Questions.exportRows(f.actions.fetch(QuestionFlag.self))
        let rows = try XCTUnwrap(section["questions"] as? [[String: Any]])
        XCTAssertEqual(rows[0]["corrected_label"] as? String, "Protected legacy words")
        let restoredStore = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try Questions.importRows(section, context: restoredStore.mainContext), 1)
        let restoredActions = StudyActions(context: restoredStore.mainContext)
        let restored = try XCTUnwrap(restoredActions.questionFlag(f.flagID))
        XCTAssertEqual(restored.wordLabel, "Protected legacy words")
        XCTAssertFalse(MarkLabel.canRead(label: restored.wordLabel, origin: restored.wordOrigin))
        XCTAssertFalse(try restoredActions.recordReading(.init(raw: "After restore OCR", text: "After restore OCR"), for: f.flagID))
    }

    /// Round 3/P1: neither changed geometry nor changed ink/text describes the old saved source.
    func testMovedOrEditedCanvasReadingStaysLocalUntilSuccessfulSave() async throws {
        for change in ["move", "ink", "text"] {
            let f = try fixture(mixed: change == "text")
            var data = f.data
            if change == "move" {
                f.controller.questions[0].x += 300
                data.strokes[0].points = [[400, 100, 0.5], [600, 120, 0.5]]
            } else if change == "ink" {
                data.strokes[0].points = [[100, 100, 0.5], [400, 160, 0.5]]
            } else { data.texts[0].text = "Changed typed words" }
            f.controller.changes += 1
            let original = MarkLabel.Lease(f.flag), baseline = f.controller.questionsBaseline
            let local = expectation(description: "local unsaved ink reading"), saved = expectation(description: "reading saved ink")
            f.controller.markRecognizer = { (_: DrawingData) -> MarkReading.Result in .init(raw: "Changed canvas words", text: "Changed canvas words") }
            let actual = f.controller.readingRead!
            f.controller.readingRead = { (id: String, result: MarkReading.Result, observed: QuestionMark, source: MarkLabel.Lease?, matches: Bool) -> MarkLabel.Delivery in
                let delivery = actual(id, result, observed, source, matches)
                if delivery.localOnly { local.fulfill() } else { saved.fulfill() }
                return delivery
            }
            f.controller.readWords(for: f.flagID) { data }
            await fulfillment(of: [local], timeout: 5)
            XCTAssertEqual(MarkLabel.Lease(f.flag), original, "unsaved ink must not relabel the old saved flag")
            XCTAssertEqual(f.controller.questions[0].label, "Changed canvas words")
            XCTAssertEqual(f.controller.questionsBaseline, baseline)
            XCTAssertTrue(f.controller.questionsChanged)
            XCTAssertTrue(f.model.keepDrawing(data))
            await fulfillment(of: [saved], timeout: 5)
            XCTAssertEqual(f.flag.wordLabel, "Changed canvas words")
            XCTAssertNotEqual(f.flag.drawingUID, f.drawingID)
            XCTAssertEqual(f.flag.region, f.controller.questions[0].rect)
        }
    }

    func testCanvasReadingProofAcceptsTheDrawingFormatsSavePrecision() async throws {
        let f = try fixture()
        var canvas = f.data
        canvas.strokes[0].points = [[100.014, 100.023, 0.504], [300.016, 120.019, 0.503]]
        let delivered = expectation(description: "canonical saved source read")
        f.controller.markRecognizer = { (_: DrawingData) -> MarkReading.Result in .init(raw: "Same saved ink", text: "Same saved ink") }
        let actual = f.controller.readingRead!
        f.controller.readingRead = { (id: String, result: MarkReading.Result, observed: QuestionMark, source: MarkLabel.Lease?, matches: Bool) -> MarkLabel.Delivery in
            defer { delivered.fulfill() }
            XCTAssertTrue(matches, "the format intentionally rounds these coordinates and pressures on Save")
            let delivery = actual(id, result, observed, source, matches)
            XCTAssertTrue(delivery.accepted); XCTAssertFalse(delivery.localOnly)
            return delivery
        }
        f.controller.readWords(for: f.flagID) { canvas }
        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertEqual(f.flag.wordLabel, "Same saved ink")
    }

    func testUnsavedCanvasReadingStillYieldsToANewerCorrection() async throws {
        let f = try fixture()
        var changed = f.data
        changed.strokes[0].points = [[100, 100, 0.5], [400, 180, 0.5]]
        let began = expectation(description: "changed ink captured"), delivered = expectation(description: "changed ink rejected")
        let release = DispatchSemaphore(value: 0)
        f.controller.markRecognizer = { (_: DrawingData) -> MarkReading.Result in
            began.fulfill(); _ = release.wait(timeout: .now() + 10)
            return .init(raw: "Unsaved OCR", text: "Unsaved OCR")
        }
        let actual = f.controller.readingRead!
        f.controller.readingRead = { (id: String, result: MarkReading.Result, observed: QuestionMark, source: MarkLabel.Lease?, matches: Bool) -> MarkLabel.Delivery in
            defer { delivered.fulfill() }
            return actual(id, result, observed, source, matches)
        }
        f.controller.readWords(for: f.flagID) { changed }
        await fulfillment(of: [began], timeout: 5)
        try f.actions.label(f.flag, "Newer user correction")
        release.signal()
        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertEqual(f.flag.wordLabel, "Newer user correction")
        XCTAssertEqual(f.controller.questions[0].label, "Newer user correction")
    }

    /// Round 3/P2: failed title validation leaves both save paths retryable with one reference.
    func testFailedDrawingNoteSaveThenRetryKeepsOneReference() throws {
        for close in [false, true] {
            let f = try fixture(), body = try XCTUnwrap(f.model.editing?.body), requestID = f.model.drawing?.id
            f.model.editing?.title = String(repeating: "x", count: 201)
            let originalLease = MarkLabel.Lease(f.flag)
            XCTAssertFalse(close ? f.model.finishDrawing(f.data) : f.model.keepDrawing(f.data))
            XCTAssertEqual(f.model.drawing?.id, requestID)
            XCTAssertEqual(f.model.drawing?.replacing, f.drawingID)
            XCTAssertEqual(f.model.editing?.body, body)
            XCTAssertEqual(MarkLabel.Lease(f.flag), originalLease)
            XCTAssertEqual(f.actions.body(f.note), body)
            f.model.editing?.title = "Short title"
            XCTAssertTrue(close ? f.model.finishDrawing(f.data) : f.model.keepDrawing(f.data))
            let refs = DrawingFormat.references(in: f.actions.body(f.note))
            XCTAssertEqual(refs, [f.flag.drawingUID])
            XCTAssertEqual(refs.count, 1)
            XCTAssertNotEqual(refs[0], f.drawingID)
            XCTAssertEqual(f.model.editing?.body, f.model.editing?.original)
            XCTAssertEqual(f.model.drawing == nil, close)
        }
    }

}

final class MarkReadingCandidateReviewTests: XCTestCase {
    /// B6: existing names cannot be moved by either candidate scoring or the model guard.
    func testPermutationIsRejectedByGuardChooseAndCleanup() {
        let raw = "Read Paul Saul", moved = "Read Saul Paul", vocabulary = MarkReading.vocabulary([])
        let candidates: [MarkReading.Candidate] = [.init(text: raw, confidence: 0.3), .init(text: moved, confidence: 0.99)]
        XCTAssertNil(MarkReading.guarded(moved, raw: raw, evidence: [raw], vocabulary: vocabulary))
        XCTAssertEqual(MarkReading.choose(candidates, vocabulary: vocabulary)?.text, raw)
        let reading = MarkReading.Result(raw: raw, text: raw)
        XCTAssertEqual(MarkReading.cleaned(reading, proposal: moved, evidence: [raw], vocabulary: vocabulary), reading)
        XCTAssertNil(MarkReading.guarded(raw + "?", raw: raw, evidence: [raw], vocabulary: vocabulary))
        XCTAssertEqual(MarkReading.choose([candidates[0], .init(text: raw + "?", confidence: 0.99)], vocabulary: vocabulary)?.text, raw)
        XCTAssertNil(MarkReading.guarded("Read Paul Pall", raw: "Read Paud Pall", evidence: ["Paul"], vocabulary: []),
                     "two distinct source words equally close to Paul are ambiguous")
    }
    /// Round 3/P1: whitespace candidates must preserve number boundaries and negative meaning.
    func testSpacingCannotSplitNumbersOrNegationInGuardChooseAndCleanup() {
        for (raw, proposed) in [("Read Romans 18", "Read Romans 1 8"), ("Go nowhere", "Go now here"),
                                ("Go nobody", "Go no body"), ("Read Romans 1 8", "Read Romans 18")] {
            let evidence = [raw, proposed], vocabulary = MarkReading.vocabulary([proposed])
            XCTAssertNil(MarkReading.guarded(proposed, raw: raw, evidence: evidence, vocabulary: vocabulary))
            let candidates: [MarkReading.Candidate] = [.init(text: raw, confidence: 0.1), .init(text: proposed, confidence: 0.99)]
            XCTAssertEqual(MarkReading.choose(candidates, vocabulary: vocabulary)?.text, raw)
            let original = MarkReading.Result(raw: raw, text: raw)
            XCTAssertEqual(MarkReading.cleaned(original, proposal: proposed, evidence: evidence, vocabulary: vocabulary), original)
        }
        XCTAssertNil(MarkReading.guarded("Read Romans", raw: "ReadRomans", evidence: ["Read Romans"], vocabulary: []),
                     "even familiar segmentation must be confirmed by a person")
    }
    /// Round 4/P1: candidate confidence/vocabulary cannot decide segmentation or a person's name.
    func testSegmentationIsRejectedByGuardChooseAndCleanup() {
        let examples = [("Help Ed win", "Help Edwin"), ("We are apart", "We are a part"),
                        ("Read Romans 18", "Read Romans 1 8"), ("Go nowhere", "Go now here"),
                        ("Read abcde fghij", "Read abcdef ghij")]
        for (raw, proposed) in examples {
            let vocabulary = MarkReading.vocabulary([proposed]), evidence = [raw, proposed]
            XCTAssertNil(MarkReading.guarded(proposed, raw: raw, evidence: evidence, vocabulary: vocabulary))
            let candidates: [MarkReading.Candidate] = [.init(text: raw, confidence: 0.1), .init(text: proposed, confidence: 0.99)]
            XCTAssertEqual(MarkReading.choose(candidates, vocabulary: vocabulary)?.text, raw)
            let original = MarkReading.Result(raw: raw, text: raw)
            XCTAssertEqual(MarkReading.cleaned(original, proposal: proposed, evidence: evidence, vocabulary: vocabulary), original)
        }
        XCTAssertEqual(MarkReading.guarded("Study covenant", raw: "Study covenent", evidence: ["Study covenant"], vocabulary: ["covenant"]), "Study covenant")
        XCTAssertEqual(MarkReading.guarded("Help  Ed win", raw: "Help Ed win", evidence: [], vocabulary: []), "Help Ed win",
                       "presentation whitespace does not change token boundaries")
    }
    /// B7: padded strip images can overlap, but each neighboring tiny row occurs once.
    func testTinyNeighborRowsHaveOneOwnerAndNoRepeatedWords() {
        let a = DrawingData.Stroke(tool: "pen", color: "ink", size: 1, points: [[100, 100, 0.5], [160, 104, 0.5]])
        let b = DrawingData.Stroke(tool: "pen", color: "ink", size: 1, points: [[100, 112, 0.5], [160, 116, 0.5]])
        let data = DrawingData(width: 1000, height: 400, paper: "plain", strokes: [a, b])
        let strips = MarkReading.bands(data)
        XCTAssertEqual(strips.count, 2)
        XCTAssertTrue(strips[0].intersects(strips[1]))
        let lines: [MarkReading.Line] = [
            .init(box: CGRect(x: 100, y: 99.5, width: 60, height: 5), candidates: [.init(text: "Alpha", confidence: 1)]),
            .init(box: CGRect(x: 100, y: 111.5, width: 60, height: 5), candidates: [.init(text: "Beta", confidence: 1)])]
        let result = MarkReading.evaluate(data, vocabulary: []) { _, _, _, _ in lines }
        XCTAssertEqual(result.result.raw, "Alpha Beta")
        XCTAssertEqual(result.result.text, "Alpha Beta")
        for pass in result.passes { XCTAssertEqual(pass.lines.map { $0.candidates[0].text }, ["Alpha", "Beta"]) }
    }
    func testRegionKeepsOverlappingTypedBoxUsingTheLassosRule() {
        let box = DrawingData.Text(x: 10, y: 10, width: 200, size: 20, color: "ink", text: "Typed words")
        let data = DrawingData(width: 1000, height: 400, paper: "plain", strokes: [], texts: [box])
        let mark = QuestionMark(rect: CGRect(x: 5, y: 5, width: 30, height: 60))
        XCTAssertFalse(mark.rect.contains(CGPoint(x: DrawingTexts.bounds(box).midX, y: DrawingTexts.bounds(box).midY)))
        XCTAssertEqual(MarkReading.region(data, mark: mark).texts, [box])
    }
}
