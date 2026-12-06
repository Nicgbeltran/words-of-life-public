import SwiftData
import XCTest

/// Lane w1-inductive: Observe first (Model/KeyWordsObserveFirst.swift). Other writers' commentary
/// waits while a guided study's observing steps run: every step before its first tool step.
@MainActor
final class KeyWordsObserveFirstTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try KeyWordFixture.library()
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: KeyWordFixture.book, chapter: 1)
        return model
    }

    func method(_ id: String) throws -> StudyMethodChoice { try XCTUnwrap(StudyWorkflows.builtIns.first { $0.id == id }) }

    func start(_ model: AppModel, _ method: StudyMethodChoice) throws -> StudyRun {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter(KeyWordFixture.book, 1)), start: 1, end: 1)
        let run = try model.actions.startWorkflow(method, anchor: anchor)
        model.studyColumn.workflowUID = run.uid
        return run
    }

    func testReadCloselyHidesCommentariesOnNoticeAndAskOnly() throws {
        let read = try method("builtin:read-closely")
        XCTAssertEqual(ObserveFirst.observing(read.steps, current: "observe")?.until.title, "First readers")
        XCTAssertNotNil(ObserveFirst.observing(read.steps, current: "questions"))
        for later in ["first-readers", "scripture", "week", "prayer"] {
            XCTAssertNil(ObserveFirst.observing(read.steps, current: later), later)
        }
        XCTAssertEqual(ObserveFirst.observing(try method("builtin:one-word").steps, current: "choose")?.step.title, "Choose a word")
        XCTAssertNil(ObserveFirst.observing(try method("builtin:one-word").steps, current: "original"))

        let model = makeModel(), memory = ObserveFirstMemory()
        let run = try start(model, read)
        let hold = try XCTUnwrap(model.observeFirstHold(memory))
        XCTAssertEqual(hold.line, "Commentaries wait while you notice what the text says yourself (Read closely · Notice).")
        XCTAssertEqual(hold.until, "First readers")
        run.currentStepID = "first-readers"
        model.changed()
        XCTAssertNil(model.observeFirstHold(memory), "the step that opens the commentary lets it back")
    }

    func testShowAnywayHoldsForThatStudyOnly() throws {
        let model = makeModel(), memory = ObserveFirstMemory()
        let first = try start(model, try method("builtin:read-closely"))
        memory.showAnyway(first.uid)
        XCTAssertNil(model.observeFirstHold(memory))
        _ = try start(model, try method("builtin:read-closely"))
        XCTAssertNotNil(model.observeFirstHold(memory), "another study waits again")
        model.studyColumn.workflowUID = nil
        XCTAssertNil(model.observeFirstHold(memory), "no study, nothing waits")
    }

    func testVaultAndSermonsIHeardStayShown() {
        XCTAssertFalse(ObserveFirst.holdsBack(column: "vault-sermon"), "the sermons he heard, in his vault")
        XCTAssertFalse(ObserveFirst.holdsBack(column: "vault-mine"))
        XCTAssertFalse(ObserveFirst.holdsBack(column: "vault-book"))
        XCTAssertTrue(ObserveFirst.holdsBack(column: "tyndale"))
        XCTAssertTrue(ObserveFirst.holdsBack(column: Sermons.preached.id), "Spurgeon's sermons are another writer's")
        XCTAssertTrue(ObserveFirst.holdsBack(column: EveryWork.columnID))
        XCTAssertTrue(ObserveFirst.holdsBack(column: VerseByVerse.columnID))
    }

    func testCrossRefsAndWordsAreNeverHidden() {
        // The gate stands only around the commentary (ResearchTabs' .commentary, inside
        // WithColumnCrossRefs: tests/test_marked_words.py holds the views to it). The column's own
        // non-commentary tabs never wait.
        XCTAssertFalse(ObserveFirst.holdsBack(column: HandwritingColumn.id(note: "n", index: 0)))
        XCTAssertFalse(ObserveFirst.holdsBack(column: OutlineColumn.id("outline")))
    }

    func testAMethodWithNoToolStepHidesNothing() throws {
        let steps = [StudyMethodStep(id: "a", title: "Read", instruction: "Read it."),
                     StudyMethodStep(id: "b", title: "Write", instruction: "Write it.")]
        XCTAssertNil(ObserveFirst.observing(steps, current: "a"))
        let model = makeModel(), memory = ObserveFirstMemory()
        let saved = try model.actions.saveWorkflowMethod(title: "No tools", summary: "", steps: steps)
        _ = try start(model, try XCTUnwrap(model.actions.workflowMethod(saved.uid)))
        XCTAssertNil(model.observeFirstHold(memory))
    }

    func testAFinishedOrRemovedStudyHidesNothing() throws {
        let model = makeModel(), memory = ObserveFirstMemory()
        let run = try start(model, try method("builtin:read-closely"))
        run.status = "completed"
        XCTAssertNil(model.observeFirstHold(memory))
        run.status = "active"; run.deletedAt = .now
        XCTAssertNil(model.observeFirstHold(memory))
    }
}
