import SwiftData
import XCTest

@MainActor final class ClaudeOpsStudyWorkflowsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var folder: URL!
    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-workflow-ops-tests-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory(); try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "workflow-ops-\(UUID())")!, keepsArchive: false)
        model.continuity.folder = folder
        model.location = .init(book: "Example", chapter: 1)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }
    func execute(_ ops: [[String: Any]], dry: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": UUID().uuidString, "model": "synthetic-model", "author": "Claude", "request": "Study this passage", "dryRun": dry, "ops": ops], name: "workflows", model: model)
    }
    func testMethodCopyStartAnswerAndProgressInOneBatch() throws {
        let report = execute([
            ["op": "studyMethod", "action": "copy", "method": "builtin:read-closely", "title": "My reading", "as": "method"],
            ["op": "studyRun", "method": "@method", "passage": "Example 1:1-2", "as": "run"],
            ["op": "studyRun", "action": "answer", "run": "@run", "body": "I notice the words", "step": "observe"],
            ["op": "studyRun", "action": "skip", "run": "@run"],
            ["op": "studyRun", "action": "go", "run": "@run", "step": "prayer"],
            ["op": "studyRun", "action": "finish", "run": "@run"],
            ["op": "studyRun", "action": "reopen", "run": "@run"]
        ])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let run = try XCTUnwrap(model.actions.workflowRuns().first)
        XCTAssertEqual(run.status, "active"); XCTAssertEqual(run.currentStepID, "prayer")
        let n = try XCTUnwrap(model.actions.workflowAnswer(run.uid, "observe")?.noteUID.flatMap(model.actions.note))
        let draft = try XCTUnwrap(model.actions.current(n)?.draftUID.flatMap(model.actions.draft))
        XCTAssertEqual(draft.status, "accepted"); XCTAssertEqual(draft.modelName, "synthetic-model")
        XCTAssertEqual(draft.request, "Study this passage")
        XCTAssertEqual(draft.resultNoteUID, n.uid)
    }
    func testDryRunWritesNothingAndReturnsEveryStep() {
        let result = execute([
            ["op": "studyRun", "method": "builtin:one-word", "passage": "Example 1:1", "as": "run"],
            ["op": "studyRun", "action": "answer", "run": "@run", "body": "Synthetic words"]
        ], dry: true)
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        XCTAssertEqual(result.outcomes.map(\.status), ["would", "would"])
        XCTAssertTrue(model.actions.workflowRuns().isEmpty); XCTAssertTrue(model.actions.fetch(Note.self).isEmpty)
    }
    /// Lane w1-studies: the role methods and the new step tools through the existing ops.
    func testRoleMethodsAndNewToolsThroughTheOps() throws {
        let dry = execute([
            ["op": "studyRun", "method": "builtin:topical", "passage": "Example 1:1-2", "as": "topic"],
            ["op": "studyRun", "action": "answer", "run": "@topic", "body": "My question", "step": "question"]
        ], dry: true)
        XCTAssertTrue(dry.problems.isEmpty, "\(dry.problems)")
        XCTAssertTrue(model.actions.workflowRuns().isEmpty); XCTAssertTrue(model.actions.fetch(Note.self).isEmpty)
        let report = execute([
            ["op": "studyRun", "method": "builtin:topical", "passage": "Example 1:1-2", "as": "topic"],
            ["op": "studyRun", "method": "builtin:sermon-prep", "passage": "Example 1:1", "as": "sermon"],
            ["op": "studyRun", "action": "answer", "run": "@sermon", "step": "main-point", "body": "Subject and complement"],
            ["op": "studyMethod", "action": "copy", "method": "builtin:doctrine", "title": "My doctrine", "as": "mine"],
            ["op": "studyMethod", "title": "Confessions first", "steps": [
                ["id": "a", "title": "Confessions", "instruction": "Read them.", "opens": "confessions"],
                ["id": "b", "title": "Compare", "instruction": "Compare them.", "opens": "compare"]
            ]]
        ])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(Set(model.actions.workflowRuns().compactMap(\.builtInID)), ["topical", "sermon-prep"])
        let copy = try XCTUnwrap(model.actions.workflowMethodRecords().first { $0.title == "My doctrine" })
        XCTAssertEqual(copy.builtInID, "doctrine")
        XCTAssertEqual(copy.steps.map(\.opens), StudyWorkflows.builtIns.first { $0.id == "builtin:doctrine" }?.steps.map(\.opens))
        let refused = execute([["op": "studyMethod", "title": "Shell", "steps": [
            ["id": "a", "title": "Run", "instruction": "Run it.", "opens": "shell"]]]])
        XCTAssertFalse(refused.problems.isEmpty)
        XCTAssertNil(model.actions.workflowMethodRecords().first { $0.title == "Shell" })
    }
    func testBadLaterStepRejectsEntireBatch() {
        let result = execute([
            ["op": "studyRun", "method": "builtin:one-word", "passage": "Example 1:1", "as": "run"],
            ["op": "studyRun", "action": "answer", "run": "@run", "step": "absent", "body": "Words"]
        ])
        XCTAssertFalse(result.problems.isEmpty); XCTAssertTrue(model.actions.workflowRuns().isEmpty)
        XCTAssertTrue(model.actions.fetch(Note.self).isEmpty)
    }
    func testShadowStateRejectsAnswerAfterTrashOrFinish() {
        for action in ["trash", "finish"] {
            let result = execute([
                ["op": "studyRun", "method": "builtin:one-word", "passage": "Example 1:1", "as": "run"],
                ["op": "studyRun", "action": action, "run": "@run"],
                ["op": "studyRun", "action": "answer", "run": "@run", "body": "Should not save"]
            ])
            XCTAssertFalse(result.problems.isEmpty); XCTAssertTrue(model.actions.workflowRuns().isEmpty)
        }
    }
    func testMethodTrashRestoreAndRunTrashRestoreKeepAnswers() throws {
        let first = execute([
            ["op": "studyMethod", "action": "copy", "method": "builtin:one-word", "as": "method"],
            ["op": "studyRun", "method": "@method", "passage": "Example 1:1", "as": "run"],
            ["op": "studyRun", "action": "answer", "run": "@run", "body": "Keep this"]
        ])
        XCTAssertTrue(first.problems.isEmpty, "\(first.problems)")
        let method = try XCTUnwrap(model.actions.fetch(StudyMethod.self).first), run = try XCTUnwrap(model.actions.workflowRuns().first)
        let result = execute([
            ["op": "studyMethod", "action": "trash", "method": method.uid],
            ["op": "studyMethod", "action": "restore", "method": method.uid],
            ["op": "studyRun", "action": "trash", "run": run.uid],
            ["op": "studyRun", "action": "restore", "run": run.uid]
        ])
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)"); XCTAssertNil(run.deletedAt); XCTAssertNil(method.deletedAt)
        XCTAssertEqual(model.actions.fetch(Note.self).count, 1)
    }
    func testStartOnSermonAndAnswerUsesSermonStudy() throws {
        let sermon = try model.actions.startSermon(title: "Synthetic sermon")
        let report = execute([
            ["op": "studyRun", "method": "builtin:after-sermon", "sermon": sermon.uid, "as": "run"],
            ["op": "studyRun", "action": "answer", "run": "@run", "body": "The main point"]
        ])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(model.actions.fetch(Note.self).first?.resource, sermon.resource)
        XCTAssertEqual(model.actions.items(in: sermon).first?.part, "study")
    }
    func testCustomMethodAndEditValidateStepsAndBuiltInsRequireCopies() throws {
        let report = execute([
            ["op": "studyMethod", "title": "Two steps", "steps": [["id": "first", "title": "Read", "instruction": "Read slowly"]], "as": "method"],
            ["op": "studyMethod", "action": "edit", "method": "@method", "title": "One step"]
        ])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(model.actions.fetch(StudyMethod.self).first?.title, "One step")
        XCTAssertFalse(execute([["op": "studyMethod", "action": "edit", "method": "builtin:one-word"]]).problems.isEmpty)
        XCTAssertFalse(execute([["op": "studyRun", "action": "start", "method": "builtin:one-word", "passage": "Example 1:99"]]).problems.isEmpty)
    }
    func testTrashedSermonStartRejectsDryRunAndApplyBeforeMethodCopy() throws {
        let sermon = try model.actions.startSermon(title: "Removed sermon")
        try model.actions.trash(sermon)
        let ops: [[String: Any]] = [
            ["op": "studyMethod", "action": "copy", "method": "builtin:after-sermon", "as": "method"],
            ["op": "studyRun", "method": "@method", "sermon": sermon.uid]
        ]
        for dry in [true, false] {
            let report = execute(ops, dry: dry)
            XCTAssertFalse(report.problems.isEmpty)
            XCTAssertTrue(model.actions.fetch(StudyMethod.self).isEmpty)
            XCTAssertTrue(model.actions.workflowRuns().isEmpty)
        }
    }

    func testEarlierSermonTrashRejectsWholeWorkflowBatch() throws {
        let sermon = try model.actions.startSermon(title: "Live sermon")
        let ops: [[String: Any]] = [
            ["op": "studyMethod", "action": "copy", "method": "builtin:after-sermon", "as": "method"],
            ["op": "trashSermon", "sermon": sermon.uid],
            ["op": "studyRun", "method": "@method", "sermon": sermon.uid]
        ]
        for dry in [true, false] {
            XCTAssertFalse(execute(ops, dry: dry).problems.isEmpty)
            XCTAssertNil(sermon.deletedAt)
            XCTAssertTrue(model.actions.fetch(StudyMethod.self).isEmpty)
        }
    }

    func testEarlierSermonRestoreAllowsStartAndLaterTrashRejectsIt() throws {
        let sermon = try model.actions.startSermon(title: "Restorable sermon")
        try model.actions.trash(sermon)
        let restore: [String: Any] = ["op": "restoreSermon", "sermon": sermon.uid]
        let start: [String: Any] = ["op": "studyRun", "method": "builtin:after-sermon", "sermon": sermon.uid]
        XCTAssertTrue(execute([restore, start], dry: true).problems.isEmpty)
        XCTAssertNotNil(sermon.deletedAt)
        XCTAssertFalse(execute([restore, ["op": "trashSermon", "sermon": sermon.uid], start]).problems.isEmpty)
        XCTAssertNotNil(sermon.deletedAt)
        let report = execute([restore, start])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertNil(sermon.deletedAt)
        XCTAssertEqual(model.actions.workflowRuns().first?.sermonUID, sermon.uid)
    }

    func testMismatchedAnswerNoteRejectsWholeOpsBatchBeforeOtherWrites() throws {
        let a = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let b = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        let run = try model.actions.startWorkflow(StudyWorkflows.builtIns[0], anchor: a)
        let note = try model.actions.newNote(b, body: "Keep these unrelated words")
        let link = StudyRunAnswer(runUID: run.uid, stepID: "observe"); link.noteUID = note.uid
        container.mainContext.insert(link); try container.mainContext.save()
        let report = execute([
            ["op": "studyMethod", "action": "copy", "method": "builtin:one-word"],
            ["op": "studyRun", "action": "answer", "run": run.uid, "body": "Wrong destination"]
        ])
        XCTAssertFalse(report.problems.isEmpty)
        XCTAssertTrue(model.actions.fetch(StudyMethod.self).isEmpty)
        XCTAssertEqual(model.actions.body(note), "Keep these unrelated words")
        XCTAssertEqual(model.actions.revisions(of: note.uid).count, 1)
    }

    func testTitleBasedSermonTrashRestoreUsesPreflightIdentityInDryRunAndApply() throws {
        let sermon = try model.actions.startSermon(title: "Unique synthetic sermon")
        let ops: [[String: Any]] = [
            ["op": "studyMethod", "action": "copy", "method": "builtin:after-sermon", "as": "method"],
            ["op": "trashSermon", "sermon": sermon.title],
            ["op": "restoreSermon", "sermon": sermon.title],
            ["op": "studyRun", "method": "@method", "sermon": sermon.uid]
        ]
        let dry = execute(ops, dry: true)
        XCTAssertTrue(dry.problems.isEmpty, "\(dry.problems)")
        XCTAssertEqual(dry.outcomes.map(\.status), ["would", "would", "would", "would"])
        XCTAssertNil(sermon.deletedAt)
        XCTAssertTrue(model.actions.workflowMethodRecords().isEmpty)
        XCTAssertTrue(model.actions.workflowRuns().isEmpty)

        let applied = execute(ops)
        XCTAssertTrue(applied.problems.isEmpty, "\(applied.problems)")
        XCTAssertEqual(applied.outcomes.map(\.status), ["did", "did", "did", "did"])
        XCTAssertEqual(applied.outcomes[1].made["sermon"], sermon.uid)
        XCTAssertEqual(applied.outcomes[2].made["sermon"], sermon.uid)
        XCTAssertNil(sermon.deletedAt)
        let method = try XCTUnwrap(model.actions.workflowMethodRecords().first)
        let run = try XCTUnwrap(model.actions.workflowRuns().first)
        XCTAssertEqual(model.actions.workflowMethodRecords().count, 1)
        XCTAssertEqual(model.actions.workflowRuns().count, 1)
        XCTAssertEqual(run.methodUID, method.uid)
        XCTAssertEqual(run.sermonUID, sermon.uid)
    }

    func testNewSermonAliasStillDefersTrashRestoreResolution() throws {
        let ops: [[String: Any]] = [
            ["op": "sermon", "title": "New synthetic sermon", "as": "new"],
            ["op": "trashSermon", "sermon": "@new"],
            ["op": "restoreSermon", "sermon": "@new"]
        ]
        let dry = execute(ops, dry: true)
        XCTAssertTrue(dry.problems.isEmpty, "\(dry.problems)")
        XCTAssertEqual(dry.outcomes.map(\.status), ["would", "would", "would"])
        XCTAssertTrue(model.actions.fetch(SermonSession.self).isEmpty)
        let applied = execute(ops)
        XCTAssertTrue(applied.problems.isEmpty, "\(applied.problems)")
        XCTAssertEqual(applied.outcomes.map(\.status), ["did", "did", "did"])
        let sermon = try XCTUnwrap(model.actions.sermons().first)
        XCTAssertEqual(applied.outcomes[1].made["sermon"], sermon.uid)
        XCTAssertEqual(applied.outcomes[2].made["sermon"], sermon.uid)
        XCTAssertNil(sermon.deletedAt)
        XCTAssertEqual(model.actions.fetch(SermonSession.self).count, 1)
    }

    func testUnresolvedNewSermonTitleRejectsDryRunAndApplyBeforeAnyWrites() {
        let ops: [[String: Any]] = [
            ["op": "studyMethod", "action": "copy", "method": "builtin:after-sermon"],
            ["op": "sermon", "title": "Deferred synthetic title", "as": "new"],
            ["op": "trashSermon", "sermon": "Deferred synthetic title"],
            ["op": "restoreSermon", "sermon": "Deferred synthetic title"]
        ]
        for dry in [true, false] {
            let report = execute(ops, dry: dry)
            XCTAssertFalse(report.problems.isEmpty)
            XCTAssertTrue(model.actions.workflowMethodRecords().isEmpty)
            XCTAssertTrue(model.actions.fetch(SermonSession.self).isEmpty)
            XCTAssertTrue(model.actions.fetch(HistoryEvent.self).isEmpty)
        }
    }

}
