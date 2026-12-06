import SwiftData
import XCTest

/// "Did that save?" (the newcomer walkthrough's ideas 12, 13, 14 and 68, 2026-10-06): the recovery
/// copy's clock, the status's words, and Save with the box left open.
@MainActor
final class DrawingSavingTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    func makeModel() throws -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)))
        return model
    }

    func drawing(_ strokes: Int) -> DrawingData {
        DrawingData(height: 700, paper: "lined", strokes: (0..<strokes).map { i in
            .init(tool: "pen", color: "ink", size: 3, points: [[10 + Double(i) * 20, 10, 0.5], [30 + Double(i) * 20, 50, 0.6]])
        })
    }

    // MARK: The clock (idea 14)

    /// Steady writing with no pause of a second is still copied within ten seconds of its first
    /// stroke; a pause copies after a second, as before.
    func testSteadyWritingIsCopiedWithinTenSeconds() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        var clock = CheckpointClock()
        XCTAssertNil(clock.delay(now: t0), "nothing written, nothing to copy")
        clock.changed(at: t0)
        XCTAssertEqual(clock.delay(now: t0), 1)
        // A stroke every half second: each restarts the wait, which shrinks as the first change ages.
        var now = t0
        for _ in 0..<18 { now += 0.5; clock.changed(at: now) }
        XCTAssertEqual(clock.delay(now: now) ?? -1, 1, accuracy: 0.001, "9 s in: still a second")
        now += 0.5; clock.changed(at: now)
        XCTAssertEqual(clock.delay(now: now) ?? -1, 0.5, accuracy: 0.001, "no later than ten seconds in")
        now += 0.5; clock.changed(at: now)
        XCTAssertEqual(clock.delay(now: now) ?? -1, 0, accuracy: 0.001, "ten seconds in: at once")
        clock.wrote(startedAt: now)
        XCTAssertNil(clock.delay(now: now))
        // The first change after a copy starts the ten seconds again.
        now += 0.5; clock.changed(at: now)
        XCTAssertEqual(clock.delay(now: now) ?? -1, 1, accuracy: 0.001)
    }

    /// A change made while a copy was being made still waits for the next one.
    func testAChangeDuringACopyIsStillCopied() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        var clock = CheckpointClock()
        clock.changed(at: t0)
        let started = t0 + 1
        clock.changed(at: t0 + 1.05)  // while the copy begun at t0 + 1 was converting
        clock.wrote(startedAt: started)
        XCTAssertEqual(clock.delay(now: t0 + 1.1) ?? -1, 0.95, accuracy: 0.001, "the newer stroke isn't in the copy")
        // Steady writing from then on is copied ten seconds after that copy began.
        for k in 1...20 { clock.changed(at: started + Double(k) * 0.5) }
        XCTAssertEqual(clock.delay(now: started + 10) ?? -1, 0, accuracy: 0.001)
    }

    /// A copy that failed is tried again after five seconds, not at every stroke.
    func testAFailedCopyIsTriedAgainAfterAWhile() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        var clock = CheckpointClock()
        clock.changed(at: t0)
        clock.failed(at: t0 + 1)
        XCTAssertEqual(clock.delay(now: t0 + 1) ?? -1, 5, accuracy: 0.001)
        clock.changed(at: t0 + 2)
        XCTAssertEqual(clock.delay(now: t0 + 2) ?? -1, 4, accuracy: 0.001)
        XCTAssertEqual(clock.delay(now: t0 + 7) ?? -1, 0, accuracy: 0.001)
        clock.wrote(startedAt: t0 + 7)
        XCTAssertNil(clock.delay(now: t0 + 7))
        clock.changed(at: t0 + 8)
        XCTAssertEqual(clock.delay(now: t0 + 8), 1, "a copy that worked ends the wait")
    }

    // MARK: The status (idea 12)

    /// The status never calls a recovery copy saved, never says synced, and keeps a failure in view.
    func testTheStatusSaysWhereTheInkIs() throws {
        let time: (Date) -> String = { _ in "10:47" }
        var state = DrawingSaveState()
        XCTAssertNil(state.summary(writing: false, empty: true, device: "iPad", time: time), "a blank page says nothing")
        XCTAssertEqual(state.summary(writing: true, empty: false, device: "iPad", time: time)?.short, "Not saved yet")

        state.recoveryAt = .now
        let copy = try XCTUnwrap(state.summary(writing: true, empty: false, device: "iPad", time: time))
        XCTAssertEqual(copy.short, "Recovery copy 10:47")
        XCTAssertTrue(copy.detail.contains("on this iPad"))
        XCTAssertTrue(copy.detail.contains("isn’t in your study yet"))
        XCTAssertEqual(copy.tone, .waiting)

        state = DrawingSaveState(savedAt: .now, inStudy: true)
        let saved = try XCTUnwrap(state.summary(writing: false, empty: false, device: "Mac", time: time))
        XCTAssertEqual(saved.short, "Saved 10:47")
        XCTAssertTrue(saved.detail.contains("on this Mac"))
        XCTAssertTrue(saved.detail.contains("doesn’t check"), "saved here is not the other devices having it")
        XCTAssertEqual(state.summary(writing: true, empty: false, device: "Mac", time: time)?.short, "Not saved yet",
                       "ink written since the Save isn't saved")

        for summary in [copy, saved] {
            XCTAssertFalse(summary.short.lowercased().contains("sync"))
            XCTAssertFalse(summary.detail.contains("Synced"))
        }

        state.problem = .recovery(CocoaError(.fileWriteOutOfSpace), device: "iPad")
        let failed = try XCTUnwrap(state.summary(writing: false, empty: false, device: "iPad", time: time))
        XCTAssertEqual(failed.tone, .bad)
        XCTAssertEqual(failed.short, "No recovery copy")

        // A draft from Claude: the box can only put the drawing into the note.
        var draft = DrawingSaveState(recoveryAt: .now)
        draft.waits = .draft
        XCTAssertTrue(draft.summary(writing: false, empty: false, device: "iPad", time: time)?.detail.contains("Accept the draft") ?? false)
    }

    // MARK: Save, keeping the box open (ideas 13 and 68)

    /// Save puts the drawing into the note and saves it, and the box goes on as an edit of the
    /// drawing just saved: the same request (the canvas stays), now replacing that drawing.
    func testSaveKeepsTheBoxOpenOnTheSavedDrawing() throws {
        let model = try makeModel()
        model.editorText = "Held by God"
        model.drawing = AppModel.DrawingRequest()
        let request = try XCTUnwrap(model.drawing?.id)

        XCTAssertTrue(model.keepDrawing(drawing(1)))
        let open = try XCTUnwrap(model.drawing)
        XCTAssertEqual(open.id, request, "the same box, so the canvas, zoom and undo stay")
        let first = try XCTUnwrap(open.replacing)
        XCTAssertEqual(open.initial, drawing(1))
        let noteUID = try XCTUnwrap(model.editing?.noteUID)
        var body = try XCTUnwrap(model.actions.current(XCTUnwrap(model.actions.note(noteUID)))?.body)
        XCTAssertTrue(body.hasPrefix("Held by God"))
        XCTAssertEqual(DrawingFormat.references(in: body), [first])
        XCTAssertEqual(model.editing?.body, model.editing?.original, "nothing left unsaved")
        XCTAssertEqual(model.message, "Drawing saved in the note. Keep writing.")

        // More ink, Save again: the note now names the newer drawing, in a second revision; the
        // first drawing stays for the first revision.
        XCTAssertTrue(model.keepDrawing(drawing(3)))
        let second = try XCTUnwrap(model.drawing?.replacing)
        XCTAssertNotEqual(second, first)
        body = try XCTUnwrap(model.actions.current(XCTUnwrap(model.actions.note(noteUID)))?.body)
        XCTAssertEqual(DrawingFormat.references(in: body), [second])
        XCTAssertEqual(model.actions.revisions(of: noteUID).count, 2)
        XCTAssertNotNil(model.actions.drawing(first))

        // Save and close with more: one more revision, and the box closes.
        XCTAssertTrue(model.finishDrawing(drawing(4)))
        XCTAssertNil(model.drawing)
        XCTAssertEqual(model.actions.revisions(of: noteUID).count, 3)
        XCTAssertEqual(model.message, "Drawing updated and the note saved")
    }

    /// Save and close with nothing new since Save: the box closes, with no drawing or revision made.
    func testClosingAfterSaveMakesNoRevisionForNothing() throws {
        let model = try makeModel()
        model.drawing = AppModel.DrawingRequest()
        XCTAssertTrue(model.keepDrawing(drawing(2)))
        let noteUID = try XCTUnwrap(model.editing?.noteUID)
        let drawings = model.actions.fetch(Drawing.self, #Predicate { _ in true }).count
        model.closeSavedDrawing()
        XCTAssertNil(model.drawing)
        XCTAssertEqual(model.actions.revisions(of: noteUID).count, 1)
        XCTAssertEqual(model.actions.fetch(Drawing.self, #Predicate { _ in true }).count, drawings)
        XCTAssertEqual(model.message, "Drawing saved")
    }

    /// A draft from Claude, or a note with two versions: Save can't decide those, so it refuses and
    /// the box says Put in note; nothing is saved.
    func testSaveWaitsForADraftsOwnDecision() throws {
        let model = try makeModel()
        var e = try XCTUnwrap(model.editing)
        e.draftUID = "draft-being-edited"
        model.editing = e
        model.drawing = AppModel.DrawingRequest()
        XCTAssertEqual(model.drawingWaits, .draft)
        XCTAssertFalse(model.keepDrawing(drawing(1)))
        XCTAssertNil(model.drawing?.replacing)
        XCTAssertNil(model.editing?.noteUID, "no note saved")
        XCTAssertTrue(model.actions.fetch(Drawing.self, #Predicate { _ in true }).isEmpty)
        XCTAssertNotNil(model.problem)

        e.draftUID = nil
        e.otherHeads = ["another-head"]
        model.editing = e
        XCTAssertEqual(model.drawingWaits, .versions)
    }

    /// After Save the controller compares the page with what was saved: the same strokes are
    /// unchanged, another stroke is a change, and the status says saved until then.
    func testAfterSaveThePageIsComparedWithWhatWasSaved() throws {
        let controller = DrawingController()
        controller.baseline = []
        let saved = drawing(2)
        XCTAssertTrue(controller.modified(saved, from: nil))
        controller.changes = 7
        controller.saved(saved, at: Date(timeIntervalSinceReferenceDate: 0))
        XCTAssertFalse(controller.modified(saved, from: saved))
        XCTAssertTrue(controller.modified(drawing(3), from: saved))
        XCTAssertFalse(controller.writing)
        XCTAssertEqual(controller.saving.summary(writing: controller.writing, empty: false, device: "iPad")?.tone, .good)
        controller.changes += 1
        XCTAssertTrue(controller.writing)
        XCTAssertEqual(controller.saving.summary(writing: controller.writing, empty: false, device: "iPad")?.short, "Not saved yet")
        // The same comparison as the recovery copy makes off the main thread.
        XCTAssertFalse(DrawingController.modified(saved, from: saved, baseline: saved.strokes, baselineTexts: []))
    }

    /// The recovery copy's file is the checkpoint's own encoding, written whole.
    func testTheRecoveryCopyWrittenFromItsBytesReadsBack() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-copy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try makeModel()
        let copy = DrawingCheckpoint(editing: try XCTUnwrap(model.editing), replacing: nil, drawing: drawing(2),
                                     savedAt: Date(timeIntervalSinceReferenceDate: 100))
        try DrawingCheckpoint.write(try copy.encoded(), in: folder, slot: 1)
        XCTAssertEqual(DrawingCheckpoint.read(in: folder, slot: 1), copy)
        XCTAssertThrowsError(try DrawingCheckpoint.write(Data(), in: folder.appending(path: "missing")), "a failure is reported, not ignored")
    }

    /// A debug copy on a scratch store (`WOL_STORE_DIR`) shares the installed app's preferences:
    /// it writes none of its view settings there (AppModel.keepsViewSettings). Its text size
    /// changed the author's real one (2026-10-06). Only a Debug build takes `WOL_STORE_DIR`, so a
    /// Release run has no debug copy to check (wol-1015-release-debugcopy-test);
    /// StoreStartupTests checks that choice in both builds.
    func testADebugCopyKeepsItsViewSettingsToItself() throws {
        #if !DEBUG
        throw XCTSkip("A Release build takes no scratch store (StoreStartup reads WOL_STORE_DIR only in Debug)")
        #endif
        let model = try makeModel()
        let keys = ["fontSize", "besideOpen", "besideColumns", "lastColor", "fileNewIn", "recentStyles"]
        let before = keys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }
        setenv("WOL_STORE_DIR", NSTemporaryDirectory(), 1)
        defer { unsetenv("WOL_STORE_DIR") }
        XCTAssertFalse(AppModel.keepsViewSettings)
        model.fontSize = 31
        model.besideOpen.toggle()
        model.besideColumns = ["made-up"]
        model.lastColor = "rose"
        model.fileNewIn = "made-up"
        model.recentStyles = []
        XCTAssertEqual(keys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }, before)
    }

    /// A note whose drawing hasn't arrived through iCloud yet (its record comes apart from the
    /// note's): the typed words save, the link stays as it is, and the message says it's arriving.
    /// A link to a drawing the note never named is still refused.
    func testWordsSaveBesideADrawingStillArriving() throws {
        let model = try makeModel()
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2)
        let saved = try model.actions.saveDrawing(drawing(2))
        let note = try model.actions.newNote(anchor, body: "Before\n\n" + DrawingFormat.reference(saved.uid))
        // As on the other device before the drawing's record arrives.
        container.mainContext.delete(saved)
        try container.mainContext.save()
        XCTAssertEqual(model.actions.drawingsNotHere(in: model.actions.body(note)), [saved.uid])
        model.open(note)
        model.editorText = "Before and after\n\n[✎ drawing 1]"
        model.save()
        XCTAssertNil(model.problem)
        let body = model.actions.body(note)
        XCTAssertEqual(body, "Before and after\n\n" + DrawingFormat.reference(saved.uid), "the link is kept as it was")
        XCTAssertTrue(try XCTUnwrap(model.message).contains("still arriving") || model.message!.contains("not in this study"), model.message ?? "")
        // A drawing the note never named, missing here, is refused as before.
        let stranger = "0a1b2c3d-0000-4000-8000-000000000001"
        XCTAssertThrowsError(try model.actions.edit(note, from: model.actions.current(note), body: body + "\n" + DrawingFormat.reference(stranger)))
        XCTAssertThrowsError(try model.actions.newNote(anchor, body: DrawingFormat.reference(saved.uid)), "a new note names no drawing yet")
    }
}

/// One-time tips in the drawing box (ideas 11, 15, 17, 26, 69): each once on a device, at most one
/// unasked tip each time the box opens, and never remembered by a debug copy.
final class WritingTipsTests: XCTestCase {
    func testEachTipShowsOnceAndOnlyOneUnaskedPerBox() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)"))
        let tips = WritingTips(defaults: defaults, keeps: true, enabled: true)
        XCTAssertTrue(tips.shouldShow(.pencil, unaskedShown: false))
        tips.markSeen(.pencil)
        XCTAssertFalse(tips.shouldShow(.pencil, unaskedShown: false), "once on this device")
        // The page grows later the same sermon: it waits for another time the box opens.
        XCTAssertFalse(tips.shouldShow(.pageGrows, unaskedShown: true))
        XCTAssertTrue(tips.shouldShow(.pageGrows, unaskedShown: false))
        // Opening the Zoom Window or the box beside the chapter is the person's own doing.
        XCTAssertTrue(tips.shouldShow(.zoomWindow, unaskedShown: true))
        XCTAssertTrue(tips.shouldShow(.divider, unaskedShown: true))
        XCTAssertEqual(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("writingTip.") }, ["writingTip.pencil"])
    }

    func testADebugCopyRemembersNothing() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)"))
        let debug = WritingTips(defaults: defaults, keeps: false, enabled: true)
        debug.markSeen(.divider)
        XCTAssertNil(defaults.object(forKey: WritingTip.divider.key))
        XCTAssertFalse(WritingTips(defaults: defaults, keeps: false, enabled: false).shouldShow(.divider, unaskedShown: false))
    }

    func testThePensAreNamed() {
        // One pen since lane S2: the tip names its even line, and no fountain pen.
        XCTAssertTrue(WritingTip.pencil.words().contains("pen keeps an even line"))
        XCTAssertFalse(WritingTip.pencil.words().localizedCaseInsensitiveContains("fountain"))
        XCTAssertTrue(WritingTip.pencil.words(pencil: false).hasPrefix("A finger writes"))
        XCTAssertTrue(WritingTip.pageGrows.words().contains("doesn’t move what you see"))
    }
}
