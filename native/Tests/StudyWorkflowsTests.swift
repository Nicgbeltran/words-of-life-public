import SwiftData
import XCTest

@MainActor final class StudyWorkflowsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var folder: URL!
    var actions: StudyActions { StudyActions(context: container.mainContext) }
    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-workflow-tests-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }
    func anchor() throws -> Anchor { try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 2) }
    func makeRun() throws -> StudyRun { try actions.startWorkflow(StudyWorkflows.builtIns[0], anchor: anchor()) }
    func model() -> AppModel {
        let m = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "workflow-tests-\(UUID())")!, keepsArchive: false)
        m.continuity.folder = folder
        m.location = .init(book: "Example", chapter: 1); return m
    }
    func testBuiltInsStayOutOfTheStoreAndHaveOriginalSteps() throws {
        // The first three keep their places and steps; the role methods follow (lane w1-studies,
        // StudyWorkflowsRolesTests).
        XCTAssertEqual(actions.workflowMethods().prefix(3).map(\.title), ["Read closely", "After the sermon", "One word"])
        XCTAssertEqual(actions.workflowMethods().prefix(3).map { $0.steps.count }, [6, 6, 5])
        XCTAssertEqual(actions.workflowMethods().count, 11)
        XCTAssertTrue(actions.fetch(StudyMethod.self).isEmpty)
        for method in StudyWorkflows.builtIns { XCTAssertNoThrow(try StudyWorkflows.checkedSteps(method.steps)) }
    }
    func testCopyAndEditDoNotChangeBuiltInOrStartedRuns() throws {
        let built = StudyWorkflows.builtIns[0]
        let method = try actions.saveWorkflowMethod(title: "My method", summary: built.summary, steps: built.steps, builtInID: built.builtInID)
        let run = try actions.startWorkflow(XCTUnwrap(actions.workflowMethod(method.uid)), anchor: anchor())
        _ = try actions.answerWorkflow(run, step: "observe", body: "I notice a repeated word.", library: library)
        _ = try actions.saveWorkflowMethod(uid: method.uid, title: "Changed", summary: "Changed", steps: [.init(id: "new", title: "New step", instruction: "New instruction")])
        XCTAssertEqual(run.steps, built.steps)
        XCTAssertEqual(actions.workflowMethod(built.id)?.title, "Read closely")
        XCTAssertNotNil(actions.workflowAnswer(run.uid, "observe")?.noteUID)
    }
    func testAnswerIsAnOrdinaryNoteAndRevisionsKeepBothDeviceEdits() throws {
        let run = try makeRun()
        let note = try actions.answerWorkflow(run, step: "observe", body: "First answer", library: library)
        let first = try XCTUnwrap(actions.current(note)).uid
        _ = try actions.answerWorkflow(run, step: "observe", body: "Mac answer", baseUID: first, library: library)
        _ = try actions.answerWorkflow(run, step: "observe", body: "iPad answer", baseUID: first, library: library)
        XCTAssertEqual(note.anchor, run.anchor)
        XCTAssertEqual(Set(actions.heads(of: note.uid).map(\.body)), ["Mac answer", "iPad answer"])
        XCTAssertEqual(actions.fetch(Note.self).count, 1)
        XCTAssertEqual(actions.workflowAnswer(run.uid, "observe")?.noteUID, note.uid)
    }
    func testSkipRetainsAnswerAndProgressFinishReopenAndTrash() throws {
        let run = try makeRun(), note = try actions.answerWorkflow(run, step: "observe", body: "Keep me", library: library)
        try actions.moveWorkflow(run, to: "observe", skip: true)
        XCTAssertEqual(run.currentStepID, "questions")
        XCTAssertTrue(try XCTUnwrap(actions.workflowAnswer(run.uid, "observe")).skipped)
        XCTAssertEqual(actions.body(note), "Keep me")
        try actions.moveWorkflow(run, to: "observe")
        try actions.finishWorkflow(run); XCTAssertEqual(run.status, "done"); XCTAssertNotNil(run.completedAt)
        XCTAssertThrowsError(try actions.moveWorkflow(run, to: "questions"))
        try actions.finishWorkflow(run, reopen: true); XCTAssertNil(run.completedAt)
        try actions.trashWorkflow(run); XCTAssertTrue(actions.workflowRuns().isEmpty); XCTAssertNil(note.deletedAt)
        try actions.trashWorkflow(run, restore: true); XCTAssertEqual(actions.workflowRuns().count, 1)
        XCTAssertEqual(run.currentStepID, "observe")
        XCTAssertTrue(actions.fetch(HistoryEvent.self).contains { $0.kind == "study-run-restored" })
    }
    func testMissingAndTrashedNotesNeverBecomeReplacementAnswers() throws {
        let run = try makeRun(), note = try actions.answerWorkflow(run, step: "observe", body: "Saved", library: library)
        try actions.trash(note)
        XCTAssertThrowsError(try actions.answerWorkflow(run, step: "observe", body: "Replacement", library: library))
        try actions.trash(note, restore: true)
        let answer = try XCTUnwrap(actions.fetch(StudyRunAnswer.self).first); answer.noteUID = "arriving"; try container.mainContext.save()
        XCTAssertThrowsError(try actions.answerWorkflow(run, step: "observe", body: "Replacement", library: library))
        let m = model(); m.writeWorkflowAnswer(run, handwritten: false)
        XCTAssertNil(m.editing); XCTAssertEqual(actions.fetch(Note.self).count, 1)
    }
    func testSermonAnswersBelongToStudyNotCaptureAndExportSeparately() throws {
        let sermon = try actions.startSermon(title: "Synthetic sermon")
        let run = try actions.startWorkflow(StudyWorkflows.builtIns[1], anchor: SermonRecord.anchor(sermon.uid), sermonUID: sermon.uid)
        let note = try actions.answerWorkflow(run, step: "main", body: "A synthetic main point", library: library)
        XCTAssertEqual(note.resource, sermon.resource)
        XCTAssertEqual(actions.items(in: sermon).first?.part, "study")
        let archive = try StudyExport.build(container.mainContext)
        XCTAssertTrue((archive["notes"] as? [[String: Any]] ?? []).isEmpty)
        XCTAssertEqual((archive["sermon_study"] as? [String: Any])?["notes"] as? [[String: Any]] != nil, true)
    }
    func testArchiveRoundTripKeepsProgressAnswersAndRemovedRecords() throws {
        let method = try actions.saveWorkflowMethod(title: "Mine", summary: "Short", steps: StudyWorkflows.builtIns[2].steps)
        let run = try actions.startWorkflow(XCTUnwrap(actions.workflowMethod(method.uid)), anchor: anchor())
        _ = try actions.answerWorkflow(run, step: "choose", body: "A word to follow", library: library)
        try actions.moveWorkflow(run, to: "original", skip: true)
        try actions.trashWorkflowMethod(method)
        let data = try StudyExport.data(container.mainContext)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: other.mainContext, library: library)
        let imported = StudyActions(context: other.mainContext)
        XCTAssertEqual(imported.workflowRun(run.uid)?.currentStepID, "elsewhere")
        let answer = try XCTUnwrap(imported.workflowAnswer(run.uid, "choose"))
        XCTAssertEqual(imported.body(try XCTUnwrap(answer.noteUID.flatMap(imported.note))), "A word to follow")
        XCTAssertNotNil(imported.fetch(StudyMethod.self).first?.deletedAt)
        let section = try XCTUnwrap((JSONSerialization.jsonObject(with: data) as? [String: Any])?["study_workflows"] as? [String: Any])
        XCTAssertEqual(try StudyWorkflows.importRows(section, context: other.mainContext, library: library), 0)
        XCTAssertNoThrow(try WebImport.preview(data, context: other.mainContext))
    }
    func testMalformedStepsAndArchiveAreRejected() throws {
        let duplicate = [StudyMethodStep(id: "x", title: "One", instruction: "Look"), StudyMethodStep(id: "x", title: "Two", instruction: "Ask")]
        XCTAssertThrowsError(try actions.saveWorkflowMethod(title: "Bad", summary: "", steps: duplicate))
        XCTAssertThrowsError(try actions.saveWorkflowMethod(title: "Bad", summary: "", steps: [.init(id: "x", title: "One", instruction: "Look", opens: "shell")]))
        XCTAssertTrue(actions.fetch(StudyMethod.self).isEmpty)
        XCTAssertThrowsError(try StudyWorkflows.importRows(["version": 99], context: container.mainContext))
    }
    func testEditorRecoveryRetainsWorkflowLinkAndSaveLinksNewAnswer() throws {
        let run = try makeRun(), m = model()
        m.writeWorkflowAnswer(run, handwritten: false)
        m.editorText = "Words written through the existing editor"
        let saved = try JSONEncoder().encode(XCTUnwrap(m.editing))
        m.editing = try JSONDecoder().decode(AppModel.Editing.self, from: saved)
        XCTAssertEqual(m.editing?.workflowRunUID, run.uid)
        m.save()
        XCTAssertNil(m.problem)
        XCTAssertEqual(actions.workflowAnswer(run.uid, "observe")?.noteUID, m.editing?.noteUID)
        XCTAssertEqual(actions.body(try XCTUnwrap(m.editing?.noteUID.flatMap(actions.note))), "Words written through the existing editor")
    }
    func testHandwrittenWorkflowAnswerSavesItsLeafAndStepTogetherAndReopensIt() throws {
        let run = try makeRun(), m = model()
        m.writeWorkflowAnswer(run, handwritten: true)
        let request = try XCTUnwrap(m.drawing), pending = try XCTUnwrap(request.leafNoteUID)
        let ink = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[100,10,0.5],[540,60,0.6]])])
        // Fail after note creation: no note, revision, leaf or detached answer may commit.
        m.drawing?.pageUID = ""
        XCTAssertFalse(m.keepLeafDrawing(ink, close: true))
        let failed = StudyActions(context: ModelContext(container))
        XCTAssertTrue(failed.fetch(Note.self).isEmpty)
        XCTAssertTrue(failed.fetch(NoteRevision.self).isEmpty)
        XCTAssertTrue(failed.fetch(WritingLeaf.self).isEmpty)
        XCTAssertTrue(failed.fetch(StudyRunAnswer.self).isEmpty)
        XCTAssertEqual(m.drawing?.id, request.id)
        m.drawing?.pageUID = request.pageUID; m.problem = nil
        XCTAssertTrue(m.keepLeafDrawing(ink, close: true), m.problem ?? "")
        let persisted = StudyActions(context: ModelContext(container))
        XCTAssertEqual(persisted.workflowAnswer(run.uid, "observe")?.noteUID, pending)
        XCTAssertEqual(m.studyColumn.workflowUID, run.uid)
        let note = try XCTUnwrap(persisted.note(pending))
        XCTAssertEqual(persisted.revisions(of: pending).count, 1)
        let leaf = try XCTUnwrap(persisted.leaf(WritingLeaves.noteUID(pending)))
        XCTAssertEqual(persisted.leafPages(leaf).first?.1, ink)
        XCTAssertTrue(persisted.body(note).contains("leaf:" + leaf.uid))
        XCTAssertTrue(persisted.fetch(Drawing.self).isEmpty)
        m.resumeWorkflow(run); m.writeWorkflowAnswer(run, handwritten: true)
        XCTAssertEqual(m.editing?.noteUID, pending)
        XCTAssertEqual(m.drawing?.leafUID, leaf.uid)
        XCTAssertEqual(m.drawing?.initial, ink)
        XCTAssertEqual(m.drawing?.initial?.width, 1300)
        XCTAssertEqual(m.drawing?.initial.flatMap(WritingLeaves.bounds), CGRect(x: 98, y: 8, width: 444, height: 54))
        XCTAssertEqual(m.drawing?.initial?.strokes.map(\.size), [4])
    }

    func testFirstLeafSaveKeepsTheNewNotesHighlightLink() throws {
        let m = model(), a = try anchor()
        let mark = try actions.highlight(a, color: "gold")
        XCTAssertTrue(m.newNote(on: a, highlightUID: mark.uid))
        m.drawInNote()
        let ink = DrawingData(height: 700, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[10,10,0.5],[40,60,0.5]])])
        XCTAssertTrue(m.keepLeafDrawing(ink, close: true))
        let note = try XCTUnwrap(m.editing?.noteUID.flatMap(actions.note))
        XCTAssertEqual(note.highlightUID, mark.uid)
        XCTAssertEqual(actions.leafPages(try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))).first?.1, ink)
    }

    func testTypedWorkflowAnswerBeforeItsFirstLeafSaveKeepsTheReservedNoteID() throws {
        let run = try makeRun(), m = model()
        m.writeWorkflowAnswer(run, handwritten: true)
        let pending = try XCTUnwrap(m.drawing?.leafNoteUID)
        m.editorText = "Words typed before the first stroke "
        m.save(keepingTyped: true)
        XCTAssertEqual(m.editing?.noteUID, pending)
        XCTAssertEqual(actions.workflowAnswer(run.uid, "observe")?.noteUID, pending)
        let ink = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[100,10,0.5],[540,60,0.6]])])
        let original = actions.body(try XCTUnwrap(actions.note(pending)))
        let page = m.drawing?.pageUID
        m.drawing?.pageUID = ""
        XCTAssertFalse(m.keepLeafDrawing(ink, close: true))
        let failed = StudyActions(context: ModelContext(container))
        XCTAssertEqual(failed.body(try XCTUnwrap(failed.note(pending))), original)
        XCTAssertEqual(failed.revisions(of: pending).count, 1)
        XCTAssertTrue(failed.fetch(WritingLeaf.self).isEmpty)
        XCTAssertEqual(failed.workflowAnswer(run.uid, "observe")?.noteUID, pending)
        m.drawing?.pageUID = page; m.problem = nil
        XCTAssertTrue(m.keepLeafDrawing(ink, close: true), m.problem ?? "")
        XCTAssertEqual(actions.fetch(Note.self).count, 1)
        XCTAssertEqual(m.editing?.noteUID, pending)
        XCTAssertEqual(actions.workflowAnswer(run.uid, "observe")?.noteUID, pending)
        XCTAssertEqual(actions.leafPages(try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(pending)))).first?.1, ink)
    }

    func testNewDraftHandwritingKeepsTheDraftAcceptancePath() throws {
        let draft = Draft(uid: UUID().uuidString.lowercased(), kind: "new-note")
        draft.anchor = try anchor(); draft.body = "Synthetic proposed words"
        container.mainContext.insert(draft); try container.mainContext.save()
        let m = model(); m.editDraft(draft); m.drawInNote()
        XCTAssertNotNil(m.drawing)
        XCTAssertNil(m.drawing?.leafNoteUID, "a pending new draft needs the editor's checked acceptance save")
        let ink = DrawingData(height: 700, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[10,10,0.5],[40,60,0.5]])])
        XCTAssertTrue(m.finishDrawing(ink))
        XCTAssertEqual(draft.status, "pending", "Done keeps the drawing; accepting the draft still needs Save")
        XCTAssertTrue(actions.fetch(Note.self).isEmpty)
        m.save()
        XCTAssertEqual(draft.status, "accepted")
        XCTAssertEqual(draft.resultNoteUID, m.editing?.noteUID)
        XCTAssertEqual(actions.fetch(Note.self).count, 1)
    }
    func testWorkflowDoesNotReplaceLiveSermonDrawingOrUnsavedWords() throws {
        let m = model(); XCTAssertTrue(m.newNote(on: try anchor())); m.drawInNote()
        let before = m.editing
        m.beginWorkflow(StudyWorkflows.builtIns[1])
        XCTAssertEqual(m.editing, before); XCTAssertTrue(actions.workflowRuns().isEmpty)
        XCTAssertNotNil(m.drawing)
        let run = try makeRun(); m.writeWorkflowAnswer(run, handwritten: true)
        XCTAssertEqual(m.editing, before)
    }
    func testPendingStudyMutationIsNotRolledBackByWorkflow() throws {
        let note = try actions.newNote(anchor(), body: "A note")
        note.title = "Pending title"
        XCTAssertThrowsError(try makeRun())
        XCTAssertEqual(note.title, "Pending title")
        container.mainContext.rollback()
    }
    func testSavingNewWorkflowAnswerKeepsFilingAndRollsBackInvalidTags() throws {
        let run = try makeRun(), notebook = try actions.notebook(named: "Study")
        XCTAssertThrowsError(try actions.answerWorkflow(run, step: "observe", body: "Words", tags: [String(repeating: "x", count: 41)], library: library))
        XCTAssertTrue(actions.fetch(Note.self).isEmpty)
        XCTAssertNil(actions.workflowAnswer(run.uid, "observe"))
        let note = try actions.answerWorkflow(run, step: "observe", body: "Words", title: "My title", notebookUID: notebook.uid, tags: ["study"], library: library)
        XCTAssertEqual(note.title, "My title"); XCTAssertEqual(note.notebookUID, notebook.uid)
        XCTAssertEqual(actions.tags(of: note.uid).map(\.name), ["study"])
        XCTAssertEqual(actions.workflowAnswer(run.uid, "observe")?.noteUID, note.uid)
    }
    func testStartingFromSavedUnrelatedEditorClosesItAndUsesReaderContext() throws {
        let m = model(), note = try actions.newNote(anchor(), body: "Unrelated saved note")
        m.open(note)
        m.selection = .init(start: 1, end: 1)
        m.beginWorkflow(StudyWorkflows.builtIns[0])
        XCTAssertNil(m.editing)
        XCTAssertNotNil(m.studyColumn.workflowUID)
        XCTAssertEqual(actions.workflowRuns().first?.anchor?.resource, "NASB95")
    }

    func testNewEditorAnswerAndOtherDeviceAnswerBothKeepHeads() throws {
        let run = try makeRun(), m = model()
        m.writeWorkflowAnswer(run, handwritten: false)
        m.editorText = "Local words kept unsaved"
        let note = try actions.answerWorkflow(run, step: "observe", body: "Other device's answer", library: library)
        m.save()
        XCTAssertNil(m.problem)
        XCTAssertEqual(Set(actions.heads(of: note.uid).map(\.body)), ["Local words kept unsaved", "Other device's answer"])
        XCTAssertEqual(m.editing?.noteUID, note.uid)
    }

    func testDifferentAnswerStepsHaveDifferentRecoveryIdentities() throws {
        let run = try makeRun(), m = model()
        m.writeWorkflowAnswer(run, handwritten: false)
        XCTAssertFalse(try XCTUnwrap(m.editing).isUnsaved, "Opening an untouched answer does not create work")
        var first = try XCTUnwrap(m.editing); first.body = "Same words"
        var second = first; second.workflowStepID = "questions"
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(Unfinished.fingerprint(editing: first, ink: Data()), Unfinished.fingerprint(editing: second, ink: Data()))
    }

    func testOfflineDuplicateAnswerIDsExportOnceAndKeepEveryNote() throws {
        let run = try makeRun(), first = try actions.answerWorkflow(run, step: "observe", body: "First device's note", library: library)
        let second = try actions.newNote(try anchor(), body: "Second device's note")
        let duplicate = StudyRunAnswer(runUID: run.uid, stepID: "observe")
        duplicate.noteUID = second.uid; duplicate.updatedAt = .now.addingTimeInterval(1)
        container.mainContext.insert(duplicate); try container.mainContext.save()
        XCTAssertEqual(actions.workflowAnswer(run.uid, "observe")?.noteUID, second.uid)
        let section = try StudyWorkflows.exportRows(container.mainContext)
        XCTAssertEqual((section["answers"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual((section["answers"] as? [[String: Any]])?.first?["note_id"] as? String, second.uid)
        XCTAssertEqual(actions.body(first), "First device's note")
        XCTAssertEqual(actions.body(second), "Second device's note")
        XCTAssertNoThrow(try WebImport.preview(StudyExport.data(container.mainContext), context: container.mainContext))
    }

    func testNewerOfflineSkipKeepsSavedAnswerInReadExportAndEditor() throws {
        let run = try makeRun(), note = try actions.answerWorkflow(run, step: "observe", body: "Mac's saved answer", library: library)
        let answered = try XCTUnwrap(actions.fetch(StudyRunAnswer.self).first)
        answered.updatedAt = .now.addingTimeInterval(-2)
        let skip = StudyRunAnswer(runUID: run.uid, stepID: "observe")
        skip.skipped = true; skip.updatedAt = .now.addingTimeInterval(-1)
        container.mainContext.insert(skip); try container.mainContext.save()
        let state = try XCTUnwrap(actions.workflowAnswer(run.uid, "observe"))
        XCTAssertTrue(state.skipped); XCTAssertEqual(state.noteUID, note.uid)
        XCTAssertFalse(container.mainContext.hasChanges, "Reconciliation must not mutate the store on read")
        let rows = try XCTUnwrap(StudyWorkflows.exportRows(container.mainContext)["answers"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows[0]["note_id"] as? String, note.uid)
        XCTAssertEqual(rows[0]["skipped"] as? Bool, true)
        let m = model(); m.writeWorkflowAnswer(run, handwritten: false)
        XCTAssertEqual(m.editing?.noteUID, note.uid)
        XCTAssertEqual(m.editing?.body, "Mac's saved answer")
        _ = try actions.answerWorkflow(run, step: "observe", body: "Continued answer", library: library)
        XCTAssertEqual(actions.fetch(Note.self).count, 1)
        XCTAssertEqual(actions.workflowAnswer(run.uid, "observe")?.noteUID, note.uid)
    }

    func archiveWithAnswerLink(_ noteID: String, run: StudyRun) throws -> Data {
        var archive = try StudyExport.build(container.mainContext)
        var section = try XCTUnwrap(archive["study_workflows"] as? [String: Any])
        section["answers"] = [["id": run.uid + "/observe", "run_id": run.uid, "step_id": "observe", "note_id": noteID,
                               "skipped": false, "updated_at": StudyExport.iso(.now), "deleted_at": NSNull()]]
        archive["study_workflows"] = section
        return try JSONSerialization.data(withJSONObject: archive)
    }

    func testImportRejectsAnswerLinkedToAnotherPassagesNote() throws {
        let passage = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let other = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        let run = try actions.startWorkflow(StudyWorkflows.builtIns[0], anchor: passage)
        let note = try actions.newNote(other, body: "Do not change this unrelated note")
        let data = try archiveWithAnswerLink(note.uid, run: run)
        let destination = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertThrowsError(try WebImport.run(data, context: destination.mainContext, library: library))
        XCTAssertTrue(StudyActions(context: destination.mainContext).fetch(Note.self).isEmpty)
        XCTAssertTrue(StudyActions(context: destination.mainContext).workflowRuns().isEmpty)
        XCTAssertEqual(actions.body(note), "Do not change this unrelated note")
    }

    func testMissingImportedAnswerLinkIsKeptButWrongArrivingNoteCannotBeEdited() throws {
        let run = try makeRun(), data = try archiveWithAnswerLink("arriving-note", run: run)
        let destination = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: destination.mainContext, library: library)
        let target = StudyActions(context: destination.mainContext)
        let imported = try XCTUnwrap(target.workflowRun(run.uid))
        XCTAssertEqual(target.workflowAnswer(run.uid, "observe")?.noteUID, "arriving-note")
        let other = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 4, end: 4)
        let wrong = Note(uid: "arriving-note", anchor: other)
        let revision = NoteRevision(noteUID: wrong.uid, parentUID: nil, body: "Unrelated arriving words", device: "Synthetic device")
        destination.mainContext.insert(wrong); destination.mainContext.insert(revision); try destination.mainContext.save()
        XCTAssertThrowsError(try target.answerWorkflow(imported, step: "observe", body: "Redirected edit", library: library))
        XCTAssertEqual(target.body(wrong), "Unrelated arriving words")
        XCTAssertEqual(target.revisions(of: wrong.uid).count, 1)
        XCTAssertFalse(destination.mainContext.hasChanges)
    }

    func testWorkflowImportAndAnswerRejectInvalidRangeHashAndQuote() throws {
        let run = try makeRun(), valid = try XCTUnwrap(run.anchor)
        var range = valid; range.end = 99
        var hash = valid; hash.sourceHash = "not-the-source-hash"
        var quote = valid; quote.quote = "Words not in the source"
        for invalid in [range, hash, quote] {
            run.anchorJSON = StudyWorkflows.encode(invalid); try container.mainContext.save()
            let data = try StudyExport.data(container.mainContext)
            let destination = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            XCTAssertThrowsError(try WebImport.run(data, context: destination.mainContext, library: library))
            XCTAssertTrue(StudyActions(context: destination.mainContext).workflowRuns().isEmpty)
            XCTAssertThrowsError(try actions.answerWorkflow(run, step: "observe", body: "Must not be saved", library: library))
            XCTAssertTrue(actions.fetch(Note.self).isEmpty)
            XCTAssertFalse(container.mainContext.hasChanges)
        }
    }

    func testAnswerRevalidatesAfterScriptureSourceChanges() throws {
        let run = try makeRun()
        let changed = exampleSource.replacingOccurrences(of: "First phrase", with: "Changed synthetic phrase")
        try library.replace(XCTUnwrap(ScriptureParser.parse(Data(changed.utf8))))  // as a repaired chapter arrives
        XCTAssertThrowsError(try actions.answerWorkflow(run, step: "observe", body: "On an old source", library: library))
        XCTAssertTrue(actions.fetch(Note.self).isEmpty)
        let m = model(); m.writeWorkflowAnswer(run, handwritten: false)
        XCTAssertNil(m.editing)
        XCTAssertNotNil(m.problem)
    }

}
