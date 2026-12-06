import SwiftData
import XCTest

/// The end card's main point and "After Sunday's sermon" on Today (lane w1-launch-sermon, S12; § 5.2). The main point
/// is the answer to After the sermon's first step: no new field, and the same writes as the ops.
@MainActor final class SermonReviewTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-sermon-review-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func candidate(_ held: String, run: Bool = false, trash: Bool = false, writing: Bool = true, dismissed: Bool = false) -> SermonReview.Candidate {
        .init(uid: held, title: "Sermon \(held)", heldOn: held, inTrash: trash, hasWriting: writing, hasRun: run, dismissed: dismissed)
    }

    // MARK: The offer

    func testOfferedFromTheDayAfterForSixDaysAndOnlyWhileNoRunExists() {
        let today = "2026-11-28"  // a Saturday
        XCTAssertNil(SermonReview.offer([candidate("2026-11-28")], today: today), "never on the sermon's own day")
        XCTAssertEqual(SermonReview.offer([candidate("2026-11-27")], today: today)?.uid, "2026-11-27", "the day after")
        XCTAssertEqual(SermonReview.offer([candidate("2026-11-22")], today: today)?.uid, "2026-11-22", "six days after")
        XCTAssertNil(SermonReview.offer([candidate("2026-11-21")], today: today), "not after six days")
        XCTAssertNil(SermonReview.offer([candidate("2026-11-22", run: true)], today: today), "a run exists: Continue carries it")
        XCTAssertNil(SermonReview.offer([candidate("2026-11-22", trash: true)], today: today))
        XCTAssertNil(SermonReview.offer([candidate("2026-11-22", writing: false)], today: today), "nothing in it")
        XCTAssertNil(SermonReview.offer([candidate("2026-11-22", dismissed: true)], today: today), "Not now")
        let both = SermonReview.offer([candidate("2026-11-22"), candidate("2026-11-25")], today: today)
        XCTAssertEqual(both?.uid, "2026-11-25", "the latest")
        XCTAssertEqual(SermonReview.offer([candidate("2026-11-22")], today: today)?.heading, "After Sunday’s sermon")
    }

    func testTheStudysStepIDsAreTheOnesTheCardAnswers() throws {
        let method = try XCTUnwrap(StudyWorkflows.builtIns.first { $0.id == SermonReview.methodID })
        XCTAssertEqual(method.builtInID, SermonReview.builtInID)
        XCTAssertEqual(Array(method.steps.prefix(2)).map(\.id), [SermonReview.mainStep, SermonReview.nextStep], "frozen with lane studies")
    }

    func testTodaysOfferFromTheStudyAndStartOpensTheStudy() throws {
        let held = Day.adding(-2, to: model.today)
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: held)
        XCTAssertNil(model.sermonReviewOffer(), "nothing written in it")
        _ = try model.actions.addPage(to: sermon, body: "Grace first", kind: "point")
        model.changed()
        XCTAssertEqual(model.sermonReviewOffer()?.uid, sermon.uid)
        model.startSermonReview(sermon.uid)
        let run = try XCTUnwrap(model.afterSermonRun(sermon.uid))
        XCTAssertEqual(model.studyColumn.workflowUID, run.uid, "the study opens on it")
        XCTAssertNil(model.sermonReviewOffer(), "no second Continue: the run's own row carries it")
    }

    func testNotNowHidesItForThatSermon() throws {
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: Day.adding(-1, to: model.today))
        _ = try model.actions.addPage(to: sermon, body: "Grace first", kind: "point")
        model.changed()
        XCTAssertNotNil(model.sermonReviewOffer())
        model.dismissSermonReview(sermon.uid)
        XCTAssertNil(model.sermonReviewOffer())
    }

    // MARK: The end card

    func testEndSermonShowsTheEndCardForItsSermon() throws {
        let sermon = try XCTUnwrap(model.startNewSermon(title: "Held by God"))
        model.drawing = nil
        model.message = nil  // "Started …" from the start, not the ending's
        model.endSermon()
        XCTAssertEqual(model.sermonSession.endCard?.sermonUID, sermon.uid, "the end card, not a passing message")
        XCTAssertNil(model.message, "no “… ended” message beside the card")
        model.closeSermonEndCard()
        XCTAssertNil(model.sermonSession.endCard)
    }

    func testKeepingTheMainPointTwiceMakesOneRunAndKeepsBothRevisions() throws {
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: model.today)
        XCTAssertTrue(model.keepSermonMainPoint(sermon.uid, "God keeps his own."))
        let run = try XCTUnwrap(model.afterSermonRun(sermon.uid))
        XCTAssertEqual(run.builtInID, "after-sermon")
        XCTAssertEqual(run.currentStepID, "passages", "moved on to its passages")
        XCTAssertTrue(model.keepSermonMainPoint(sermon.uid, "God keeps his own, to the end."))
        XCTAssertEqual(model.actions.workflowRuns().filter { $0.sermonUID == sermon.uid }.count, 1, "one run")
        let note = try XCTUnwrap(model.actions.workflowAnswer(run.uid, "main")?.noteUID.flatMap(model.actions.note))
        XCTAssertEqual(model.actions.revisions(of: note.uid).count, 2, "both kept")
        XCTAssertEqual(model.sermonMainPoint(sermon.uid), "God keeps his own, to the end.")
        XCTAssertEqual(note.resource, sermon.resource, "a page of the sermon")
        XCTAssertEqual(run.currentStepID, "passages")
    }

    /// The card keeps on the revision it loaded: a newer main point kept meanwhile (Claude's `studyRun answer`, or After
    /// the sermon on the iPad by sync) is refused as a stale edit, never silently written over (review, 2026-11-28).
    func testTheEndCardRefusesAMainPointKeptMeanwhileElsewhere() throws {
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: model.today)
        XCTAssertTrue(model.keepSermonMainPoint(sermon.uid, "A"))
        let loaded = try XCTUnwrap(model.loadedSermonMainPoint(sermon.uid), "what the card loads")
        XCTAssertEqual(loaded.body, "A")
        let run = try XCTUnwrap(model.afterSermonRun(sermon.uid))
        let report = ClaudeOps.run(["id": UUID().uuidString, "model": "synthetic-model", "author": "Claude", "request": "Change the main point",
                                    "dryRun": false, "ops": [
                                        ["op": "studyRun", "action": "answer", "run": run.uid, "step": "main", "body": "B"],
                                    ]], name: "end-card-stale", model: model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(model.sermonMainPoint(sermon.uid), "B")
        model.problem = nil
        XCTAssertFalse(model.keepSermonMainPoint(sermon.uid, "C", loaded: loaded), "C was typed on A, not on B")
        XCTAssertEqual(model.problem, AppModel.newerMainPointProblem("B"))
        XCTAssertEqual(model.sermonMainPoint(sermon.uid), "B", "B stands")
        let note = try XCTUnwrap(model.actions.workflowAnswer(run.uid, "main")?.noteUID.flatMap(model.actions.note))
        XCTAssertEqual(model.actions.revisions(of: note.uid).count, 2)
        // A field losing focus or the card going away tries again on the same base: refused again, B stands.
        XCTAssertFalse(model.keepSermonMainPoint(sermon.uid, "C", loaded: loaded))
        XCTAssertEqual(model.sermonMainPoint(sermon.uid), "B")
        // Refused, his words go in the study at once, beside B: a main point page of the sermon, nothing written over.
        XCTAssertTrue(model.keepMainPointBeside(sermon.uid, "C"))
        let beside = model.actions.items(in: sermon).filter { $0.note.title == AppModel.mainPointBesideTitle }
        XCTAssertEqual(beside.count, 1)
        XCTAssertEqual(beside.first.flatMap { model.actions.current($0.note)?.body }, "C")
        XCTAssertEqual(model.sermonMainPoint(sermon.uid), "B", "B still the main point")
        XCTAssertEqual(model.actions.revisions(of: note.uid).count, 2)
        // Use mine as the main point: on what's kept now, his words follow it, and B stays in the history.
        let now = try XCTUnwrap(model.loadedSermonMainPoint(sermon.uid))
        XCTAssertTrue(model.keepSermonMainPoint(sermon.uid, "C", loaded: now))
        XCTAssertEqual(model.sermonMainPoint(sermon.uid), "C")
        XCTAssertEqual(model.actions.revisions(of: note.uid).count, 3)
        // Nothing loaded (no answer yet when the card opened) and one kept meanwhile: refused too.
        let other = try model.actions.startSermon(title: "Another", heldOn: model.today)
        let none = AppModel.LoadedMainPoint(body: "", revision: nil)
        XCTAssertTrue(model.keepSermonMainPoint(other.uid, "First"))
        XCTAssertFalse(model.keepSermonMainPoint(other.uid, "Mine", loaded: none))
    }

    /// Words typed on the card and never kept (no Return, no Done) survive a crash or a quit (Codex's data-safety
    /// review, 2026-11-28): kept on the device as typed, the next launch opens the card on them, on their sermon and
    /// the revision they were typed on.
    func testTheEndCardsWordsNotYetKeptComeBackAfterAQuit() throws {
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: model.today)
        XCTAssertTrue(model.keepSermonMainPoint(sermon.uid, "A"))
        let base = try XCTUnwrap(model.loadedSermonMainPoint(sermon.uid)?.revision)
        model.noteEndCardWords(for: sermon.uid, .init(sermonUID: sermon.uid, title: sermon.displayTitle, words: "Typed, never kept", base: base))
        // The app ends here; the next launch, on the same device and store.
        let next = AppModel(library: library, context: container.mainContext, defaults: model.defaults, keepsArchive: false)
        next.location = .init(book: "Example", chapter: 1)
        XCTAssertNil(next.sermonSession.endCard)
        next.recoverEndCard()
        XCTAssertEqual(next.sermonSession.endCard?.sermonUID, sermon.uid, "the card opens again on its sermon")
        let unkept = try XCTUnwrap(next.unkeptMainPoint(sermon.uid))
        XCTAssertEqual(unkept.words, "Typed, never kept")
        XCTAssertEqual(unkept.base, base, "on the revision it was typed on")
        XCTAssertTrue(next.keepSermonMainPoint(sermon.uid, unkept.words, loaded: .init(body: "A", revision: unkept.base)))
        next.noteEndCardWords(for: sermon.uid, nil)
        XCTAssertNil(next.unkeptMainPoint(sermon.uid))
        XCTAssertEqual(next.sermonMainPoint(sermon.uid), "Typed, never kept")
        // Nothing typed (or what's typed is what's kept): nothing waits.
        next.noteEndCardWords(for: sermon.uid, .init(sermonUID: sermon.uid, title: "", words: "   ", base: nil))
        XCTAssertNil(next.unkeptMainPoint(sermon.uid))
    }

    /// Another sermon's card can't take a refused card's words (Codex's data-safety review, round 2): each sermon keeps
    /// its own entry, a card replaced after its refusal leaves its words waiting, and closing a card opens the next one
    /// still waiting.
    func testARefusedCardsWordsWaitWhileAnotherSermonsCardIsTyped() throws {
        let first = try model.actions.startSermon(title: "Morning", heldOn: model.today)
        XCTAssertTrue(model.keepSermonMainPoint(first.uid, "A"))
        let base = model.loadedSermonMainPoint(first.uid)?.revision
        model.noteEndCardWords(for: first.uid, .init(sermonUID: first.uid, title: "Morning", words: "C, refused", base: base,
                                                     typedAt: .now.addingTimeInterval(-60)))
        let second = try model.actions.startSermon(title: "Evening", heldOn: model.today)
        model.sermonSession.endCard = .init(sermonUID: second.uid, title: "Evening", compared: nil)
        model.noteEndCardWords(for: second.uid, .init(sermonUID: second.uid, title: "Evening", words: "Evening's point", base: nil))
        XCTAssertEqual(model.unkeptMainPoint(first.uid)?.words, "C, refused", "not written over by the other card")
        XCTAssertEqual(model.unkeptMainPoint(first.uid)?.base, base, "with its base")
        // The evening card kept and closed: the morning's card, its words still waiting, opens.
        XCTAssertTrue(model.keepSermonMainPoint(second.uid, "Evening's point"))
        model.noteEndCardWords(for: second.uid, nil)
        model.closeSermonEndCard()
        XCTAssertEqual(model.sermonSession.endCard?.sermonUID, first.uid)
        XCTAssertNil(model.unkeptMainPoint(second.uid))
        XCTAssertEqual(model.unkeptMainPoint(first.uid)?.words, "C, refused")
        // Closed with nothing unkept: nothing else opens.
        model.noteEndCardWords(for: first.uid, nil)
        model.closeSermonEndCard()
        XCTAssertNil(model.sermonSession.endCard)
    }

    /// A main point changed on the end card after After the sermon was finished amends that study, where the card read
    /// it: no second After the sermon study, and the finished one keeps its step, status and finished date (w1-wave
    /// review, finding 1: the card read from any study but wrote only to one under way, so it started a second).
    func testChangingTheMainPointAfterTheStudyIsFinishedAmendsThatStudy() throws {
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: model.today)
        XCTAssertTrue(model.keepSermonMainPoint(sermon.uid, "A"))
        let run = try XCTUnwrap(model.afterSermonRun(sermon.uid))
        let last = try XCTUnwrap(run.steps.last?.id)
        try model.actions.moveWorkflow(run, to: last)
        try model.actions.finishWorkflow(run)
        let finished = try XCTUnwrap(run.completedAt)
        XCTAssertNil(model.afterSermonRun(sermon.uid), "none under way")
        let loaded = try XCTUnwrap(model.loadedSermonMainPoint(sermon.uid), "the card reads the finished study's")
        XCTAssertEqual(loaded.body, "A")
        XCTAssertTrue(model.keepSermonMainPoint(sermon.uid, "B", loaded: loaded))
        func runs() -> [StudyRun] { model.actions.workflowRuns(includeRemoved: true).filter { $0.sermonUID == sermon.uid } }
        XCTAssertEqual(runs().map(\.uid), [run.uid], "no second After the sermon study")
        let kept = try XCTUnwrap(model.actions.workflowRun(run.uid))
        XCTAssertEqual(kept.status, "done", "not reopened")
        XCTAssertEqual(kept.completedAt, finished, "its finished date stays")
        XCTAssertEqual(kept.currentStepID, last, "its step stays")
        XCTAssertFalse(model.actions.context.hasChanges, "kept in one commit")
        XCTAssertEqual(model.sermonMainPoint(sermon.uid), "B")
        let note = try XCTUnwrap(model.actions.workflowAnswer(run.uid, "main")?.noteUID.flatMap(model.actions.note))
        XCTAssertEqual(model.actions.revisions(of: note.uid).count, 2, "a new revision on the same answer note")
        // Kept again on what the card loads now: the same study, one more revision; a stale base is still refused.
        let now = try XCTUnwrap(model.loadedSermonMainPoint(sermon.uid))
        XCTAssertTrue(model.keepSermonMainPoint(sermon.uid, "C", loaded: now))
        XCTAssertFalse(model.keepSermonMainPoint(sermon.uid, "D", loaded: loaded), "typed on A, not on C")
        XCTAssertEqual(model.sermonMainPoint(sermon.uid), "C")
        XCTAssertEqual(model.actions.revisions(of: note.uid).count, 3)
        XCTAssertEqual(runs().count, 1)
        XCTAssertEqual(model.actions.workflowRun(run.uid)?.status, "done")
    }

    /// Only a sermon with no After the sermon study at all gets a new one: with its only one in Trash, the card's words
    /// are kept beside as a main point page, and neither a second study nor the one in Trash is written.
    func testTheEndCardStartsNoSecondStudyBesideOneInTrash() throws {
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: model.today)
        XCTAssertTrue(model.keepSermonMainPoint(sermon.uid, "A"))
        let run = try XCTUnwrap(model.afterSermonRun(sermon.uid))
        try model.actions.trashWorkflow(run)
        XCTAssertNil(model.loadedSermonMainPoint(sermon.uid))
        XCTAssertTrue(model.keepSermonMainPoint(sermon.uid, "B", loaded: .init(body: "", revision: nil)))
        XCTAssertEqual(model.actions.workflowRuns(includeRemoved: true).filter { $0.sermonUID == sermon.uid }.map(\.uid), [run.uid])
        let beside = model.actions.items(in: sermon).filter { $0.note.title == AppModel.mainPointBesideTitle }
        XCTAssertEqual(beside.first.flatMap { model.actions.current($0.note)?.body }, "B")
        XCTAssertEqual(model.message, AppModel.mainPointBesideTrashMessage)
        let note = try XCTUnwrap(model.actions.workflowAnswer(run.uid, "main")?.noteUID.flatMap(model.actions.note))
        XCTAssertEqual(model.actions.current(note)?.body, "A", "the study in Trash is untouched")
    }

    func testTheEndCardsMainPointIsTheSameAsTheOps() throws {
        let byCard = try model.actions.startSermon(title: "By the card", heldOn: model.today)
        let byOps = try model.actions.startSermon(title: "By the ops", heldOn: model.today)
        XCTAssertTrue(model.keepSermonMainPoint(byCard.uid, "The main point"))
        let report = ClaudeOps.run(["id": UUID().uuidString, "model": "synthetic-model", "author": "Claude", "request": "Keep the main point",
                                    "dryRun": false, "ops": [
                                        ["op": "studyRun", "method": "builtin:after-sermon", "sermon": byOps.uid, "as": "run"],
                                        ["op": "studyRun", "action": "answer", "run": "@run", "step": "main", "body": "The main point"],
                                        ["op": "studyRun", "action": "go", "run": "@run", "step": "passages"],
                                    ]], name: "end-card", model: model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let card = try XCTUnwrap(model.afterSermonRun(byCard.uid)), ops = try XCTUnwrap(model.afterSermonRun(byOps.uid))
        XCTAssertEqual(card.builtInID, ops.builtInID)
        XCTAssertEqual(card.currentStepID, ops.currentStepID)
        XCTAssertEqual(card.steps.map(\.id), ops.steps.map(\.id))
        func words(_ run: StudyRun) -> String? {
            model.actions.workflowAnswer(run.uid, "main")?.noteUID.flatMap(model.actions.note).flatMap { model.actions.current($0)?.body }
        }
        XCTAssertEqual(words(card), words(ops))
    }
}
