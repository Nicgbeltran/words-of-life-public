import SwiftData
import XCTest

/// Lane speed-audit-13 (2026-11-08): Today's question lists prepare their leaves only while Today is in front.
/// Running on behind the page he'd left, the steps took the main thread from whatever he opened next.
@MainActor final class SpeedAuditThirteenTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-13-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }

    private func flaggedLeaf(_ uid: String) throws {
        let anchor = try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 4, end: 4)
        let leaf = WritingLeaf(uid: uid, anchor: anchor)
        context.insert(leaf)
        let flag = QuestionFlag(); flag.leafUID = leaf.uid; flag.pageUID = "page"; flag.kind = "ink"
        context.insert(flag)
        try context.save()
    }

    func testThePreparationWaitsWhileTheListsPageIsHidden() async throws {
        try flaggedLeaf("speed-13-leaf")
        let page = PageShowing(); page.now = false
        let prepared = count("questionLeavesPrepared"), scanned = count("questionsScanned")
        let run = Task { @MainActor in await self.model.questionsKeptPaced(showing: { page.now }) }
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(count("questionLeavesPrepared"), prepared, "nothing prepared while the page is hidden")
        XCTAssertEqual(count("questionsScanned"), scanned, "and no scan")
        page.now = true
        let list = await run.value
        XCTAssertNotNil(list, "it carries on when the page comes forward")
        XCTAssertEqual(count("questionLeavesPrepared"), prepared + 1)
        XCTAssertEqual(count("questionsScanned"), scanned + 1)
    }

    /// The editor's related notes, the index first built on a worker: the same as built at once.
    func testTheEditorsRelatedNotesAreTheSameBuiltOnAWorker() async throws {
        let actions = model.actions
        let anchor = try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 2, end: 2)
        _ = try actions.newNote(anchor, body: "Grace abounding through patient hope and steadfast grace")
        let other = try actions.newNote(try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 4, end: 4), body: "Patient hope, steadfast grace abounding")
        model.changed()
        model.open(other)
        let reads = count("relatedIndexReads")
        let built = await model.relatedNotesBuilt().map(\.note.uid)
        XCTAssertEqual(count("relatedIndexReads") - reads, 1, "read once")
        XCTAssertEqual(built, model.relatedNotes().map(\.note.uid))
        XCTAssertEqual(count("relatedIndexReads") - reads, 1, "kept for the plain read")
    }

    /// The rail's cards show what the shelf's cards show, without their pages or words.
    func testTheRailsCardsShowWhatTheShelfsShow() throws {
        let actions = model.actions
        _ = try actions.startSermon(title: "On hope", speaker: "A. Speaker", heldOn: "2026-11-01", passage: nil)
        _ = try actions.startSermon(title: "", speaker: "", heldOn: "2026-11-02", passage: nil)
        model.changed()
        let rail = model.sermonRailCards(), shelf = model.sermonCards()
        XCTAssertEqual(rail.map(\.id), shelf.map(\.id), "the same sermons in the same order")
        XCTAssertEqual(rail.map(\.title), shelf.map(\.title))
        XCTAssertEqual(rail.map(\.untitled), shelf.map(\.untitled))
        XCTAssertEqual(rail.map(\.day), shelf.map(\.day))
        XCTAssertEqual(rail.map(\.dayLabel), shelf.map(\.dayLabel))
        XCTAssertEqual(rail.map(\.speaker), shelf.map(\.speaker))
        XCTAssertEqual(rail.map(\.passages), shelf.map(\.passages))
    }

    func testTheHandwritingInventoryWaitsLongerThanTheWarmUp() {
        XCTAssertGreaterThan(AppModel.inventoryIdle, AppModel.warmIdle * 2)
    }

    /// Steps that wake together still run one at a time, with the gap between one's end and the next's start.
    func testMainStepsRunOneAtATimeWithTheWindowAnsweringBetween() async {
        var spans: [(start: ContinuousClock.Instant, end: ContinuousClock.Instant)] = []
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<5 {
                group.addTask { @MainActor in
                    await MainSteps.step {
                        let start = ContinuousClock.now
                        Thread.sleep(forTimeInterval: 0.01)
                        spans.append((start, ContinuousClock.now))
                    }
                }
            }
        }
        XCTAssertEqual(spans.count, 5)
        for (earlier, later) in zip(spans, spans.dropFirst()) {
            XCTAssertGreaterThanOrEqual(later.start - earlier.end, MainSteps.gap, "the gap after each step")
        }
    }

    /// Tasks taking turns with begin and ended have the gap between them, as steps do.
    func testBeginAndEndedTakeTurns() async {
        var spans: [(start: ContinuousClock.Instant, end: ContinuousClock.Instant)] = []
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask { @MainActor in
                    await MainSteps.begin()
                    let start = ContinuousClock.now
                    Thread.sleep(forTimeInterval: 0.01)
                    spans.append((start, ContinuousClock.now))
                    MainSteps.ended()
                }
            }
        }
        for (earlier, later) in zip(spans, spans.dropFirst()) {
            XCTAssertGreaterThanOrEqual(later.start - earlier.end, MainSteps.gap)
        }
    }

    func testACancelledStepDoesntRun() async {
        await MainSteps.step {}
        var ran = false
        let waiting = Task { @MainActor in await MainSteps.step { ran = true } }
        waiting.cancel()
        await waiting.value
        XCTAssertFalse(ran)
    }

    func testAHiddenRunCancelledEndsWithoutAScan() async throws {
        try flaggedLeaf("speed-13-cancel")
        let page = PageShowing(); page.now = false
        let scanned = count("questionsScanned")
        let run = Task { @MainActor in await self.model.questionsKeptPaced(showing: { page.now }) }
        try await Task.sleep(for: .milliseconds(150))
        run.cancel()
        let list = await run.value
        XCTAssertNil(list)
        XCTAssertEqual(count("questionsScanned"), scanned)
    }
}
