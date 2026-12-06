import Observation
import SwiftData
import XCTest

/// The start line (lane w1-launch-sermon, S10): one optional line in a new sermon's box head, Speaker · Title ·
/// Passage · Skip. Nothing is written until he types or takes something; the passage is the row's one passage field.
@MainActor final class SermonStartTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-sermon-start-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func stroke() -> DrawingData {
        DrawingData(height: 3000, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[100, 200, 0.5], [160, 220, 0.6]])])
    }

    // MARK: The logic

    func testTheRememberedSpeakerIsTheLatestOtherSermonsThatNamesOne() {
        let day = Date(timeIntervalSince1970: 0)
        let heard: [SermonStart.Heard] = [
            .init(uid: "a", speaker: "Pastor Ann", heldOn: "2026-11-08", createdAt: day),
            .init(uid: "b", speaker: "Pastor Ben", heldOn: "2026-11-15", createdAt: day),
            .init(uid: "c", speaker: "  ", heldOn: "2026-11-22", createdAt: day),
            .init(uid: "now", speaker: "Someone", heldOn: "2026-11-29", createdAt: day),
        ]
        XCTAssertEqual(SermonStart.rememberedSpeaker(heard, excluding: "now"), "Pastor Ben", "the latest other one that names a speaker")
        XCTAssertNil(SermonStart.rememberedSpeaker([], excluding: "now"))
    }

    func testOneBookIsOfferedForWhatsTyped() {
        let books: [(name: String, chapters: Int)] = [("Genesis", 50), ("Job", 42), ("John", 21), ("Jonah", 4),
                                                     ("Romans", 16), ("1 Corinthians", 16), ("1 Chronicles", 29)]
        XCTAssertEqual(SermonStart.bookCompletion("1 co", books: books), "1 Corinthians")
        XCTAssertEqual(SermonStart.bookCompletion("rom", books: books), "Romans")
        XCTAssertEqual(SermonStart.bookCompletion("joh", books: books), "John")
        XCTAssertNil(SermonStart.bookCompletion("jo", books: books), "more than one fits")
        XCTAssertNil(SermonStart.bookCompletion("r", books: books), "one letter fits too many")
        XCTAssertNil(SermonStart.bookCompletion("John 3", books: books), "a chapter typed: nothing to complete")
        XCTAssertNil(SermonStart.bookCompletion("Romans", books: books), "whole already")
        XCTAssertEqual(SermonStart.completing("1 co", with: "1 Corinthians"), "1 Corinthians ")
    }

    // MARK: Read inside the box head's update

    /// `showsStartLine` runs inside the box head's body, and Today's offer inside Today's: their lists are read as the
    /// session's state is made, so reading them never changes observed state during a view update (review, 2026-11-28).
    func testReadingTheSkippedAndPutOffListsChangesNothingObserved() throws {
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: model.today)
        let state = model.sermonSession
        var changed = false
        withObservationTracking {
            _ = state.startSkipped
            _ = state.reviewDismissed
        } onChange: { changed = true }
        _ = model.startSkipped
        _ = model.reviewDismissed
        _ = model.showsStartLine(sermon)
        _ = model.sermonReviewOffer()
        XCTAssertFalse(changed, "a getter wrote observed state")
        model.skipStartLine(sermon.uid)
        XCTAssertTrue(changed, "Skip itself is observed")
        XCTAssertEqual(model.startSkipped, [sermon.uid])
    }

    // MARK: On a sermon

    func testANewSermonOpensWithTheLineAndSkipWritesNothing() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.showsStartLine(sermon), "a new sermon's head holds the start line")
        let updated = sermon.updatedAt
        model.skipStartLine(sermon.uid)
        XCTAssertFalse(model.showsStartLine(sermon))
        XCTAssertEqual(sermon.updatedAt, updated, "Skip writes nothing in the study")
        model.drawing = nil
        XCTAssertEqual(model.untouchedSermonToday()?.uid, sermon.uid, "still untouched: another tap reuses it")
    }

    func testTheLineStaysThroughTheFirstStrokeAndASermonWithWritingOpensWithoutIt() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.keepLeafDrawing(stroke(), close: false), model.problem ?? "")
        XCTAssertTrue(model.showsStartLine(sermon), "decided once per run: the line doesn't vanish at the first stroke")
        model.drawing = nil
        // Another launch: the sermon reopened with writing (or restored) opens without it.
        let next = AppModel(library: library, context: container.mainContext, defaults: model.defaults, keepsArchive: false)
        next.location = .init(book: "Example", chapter: 1)
        next.openSermonBox(sermon)
        XCTAssertEqual(next.drawing?.sermonUID, sermon.uid)
        XCTAssertFalse(next.showsStartLine(sermon))
    }

    func testASuggestedSpeakerIsWrittenOnlyWhenTaken() throws {
        let last = try model.actions.startSermon(title: "Last week", speaker: "Pastor Ann", heldOn: Day.adding(-7, to: model.today))
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertNotEqual(sermon.uid, last.uid)
        XCTAssertEqual(model.rememberedSpeaker(excluding: sermon.uid), "Pastor Ann")
        XCTAssertEqual(sermon.speaker, "", "a suggestion only")
        model.keepStartField(sermon.uid, speaker: "Pastor Ann")
        XCTAssertEqual(model.actions.sermon(sermon.uid)?.speaker, "Pastor Ann")
        XCTAssertTrue(model.showsStartLine(sermon), "the line stays for the title and passage")
    }

    func testThePassageIsTheMainPassageAndEndsTheLine() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertNotNil(model.keepStartPassage(sermon.uid, typed: "Hezekiah 4"), "a problem said in the row")
        XCTAssertNil(sermon.mainPassage)
        XCTAssertNil(model.keepStartPassage(sermon.uid, typed: "Example 1:2; Example 1:3"))
        XCTAssertEqual(sermon.mainPassage?.formatted, "Example 1:2", "the first is the main passage")
        XCTAssertTrue(model.actions.passages(of: sermon).contains { $0.label == "Example 1:3" }, "the rest cited")
        XCTAssertFalse(model.showsStartLine(sermon), "the row is Go to & cite again")
        XCTAssertEqual(model.sermonBesidePassage(sermon.uid)?.passage.formatted, "Example 1:2", "and the passage beside shows it")
    }

    func testAFieldCommittedAfterTheSermonEndedLandsOnItsOwnSermon() throws {
        let first = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.keepLeafDrawing(stroke(), close: true), model.problem ?? "")
        model.endSermon()
        let second = try XCTUnwrap(model.startNewSermon(title: "Evening"))
        XCTAssertNotEqual(first.uid, second.uid)
        model.keepStartField(first.uid, title: "Morning")  // the first's field, committed late
        XCTAssertEqual(model.actions.sermon(first.uid)?.title, "Morning")
        XCTAssertEqual(model.actions.sermon(second.uid)?.title, "Evening")
    }

    /// The line keeps each field on what it last kept or loaded (Codex's data-safety review, 2026-11-28): title A
    /// submitted, then B set in the header's Details, then Skip (the line goes and keeps its fields): A is unchanged
    /// since it was kept, so nothing is written and B stands. Words typed on A while B arrived are refused as stale until
    /// he presses Return after being told.
    func testTheStartLineNeverWritesAnOldTitleOrSpeakerOverANewerOne() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertEqual(model.keepStartField(sermon.uid, .title, "A", base: ""), .kept)
        XCTAssertEqual(model.keepStartField(sermon.uid, .speaker, "Pastor Ann", base: ""), .kept)
        model.renameSermon(sermon, title: "B", speaker: "Pastor Ben")  // the header's Details
        model.skipStartLine(sermon.uid)
        // The line going away keeps its fields, still holding what they kept.
        XCTAssertEqual(model.keepStartField(sermon.uid, .title, "A", base: "A"), .unchanged)
        XCTAssertEqual(model.keepStartField(sermon.uid, .speaker, "Pastor Ann", base: "Pastor Ann"), .unchanged)
        XCTAssertEqual(sermon.title, "B", "the newer title stands")
        XCTAssertEqual(sermon.speaker, "Pastor Ben")
        // New words typed on A meanwhile: stale, refused, then his Return after being told keeps them.
        XCTAssertEqual(model.keepStartField(sermon.uid, .title, "C", base: "A"), .changedElsewhere("B"))
        XCTAssertEqual(sermon.title, "B")
        XCTAssertEqual(model.keepStartField(sermon.uid, .title, "C", base: "A", overriding: true), .kept)
        XCTAssertEqual(sermon.title, "C")
    }

    /// A field refused as the line goes (End sermon with a title changed elsewhere meanwhile) is said in the window with
    /// his words, never dropped without a word (Codex's data-safety review, round 2). Skip can't hide a refused line.
    func testARefusedStartFieldIsSaidWithHisWordsWhenTheLineGoes() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertEqual(model.keepStartField(sermon.uid, .title, "A", base: ""), .kept)
        model.renameSermon(sermon, title: "B")
        XCTAssertEqual(model.keepStartField(sermon.uid, .title, "C", base: "A"), .changedElsewhere("B"))
        XCTAssertEqual(model.keepStartField(sermon.uid, .speaker, "Pastor Cy", base: ""), .kept)
        model.renameSermon(sermon, speaker: "Pastor Dee")
        XCTAssertEqual(model.keepStartField(sermon.uid, .speaker, "Pastor Eve", base: "Pastor Cy"), .changedElsewhere("Pastor Dee"))
        // Both refused as the line goes: both said, in one problem (one never replaces the other).
        model.problem = nil
        model.startFieldsNotKept(title: ("C ", "B"), speaker: ("Pastor Eve", "Pastor Dee"))
        let said = try XCTUnwrap(model.problem)
        for words in ["“C”", "“B”", "“Pastor Eve”", "“Pastor Dee”"] { XCTAssertTrue(said.contains(words), said) }
        XCTAssertEqual(sermon.title, "B")
        XCTAssertNil(AppModel.startFieldsNotKeptProblem(title: nil, speaker: nil))
    }
}
