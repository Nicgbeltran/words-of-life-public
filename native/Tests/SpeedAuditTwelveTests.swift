import SwiftData
import XCTest

/// Lane speed-audit-12 (2026-11-08): what a press doesn't wait for. A page hidden behind its tile's front
/// keeps what it last read; the sidebar's count of missing drawings is read a moment after a change.
@MainActor final class SpeedAuditTwelveTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-12-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func anchor(_ verse: Int = 2) throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: verse, end: verse) }

    func testAHiddenPageKeepsWhatItLastReadForTheSameKey() {
        let kept = KeptWhileHidden<Int>()
        var reads = 0
        func read() -> Int { reads += 1; return reads }
        XCTAssertEqual(kept.value(front: true, key: "a", make: read), 1, "in front: read")
        XCTAssertEqual(kept.value(front: true, key: "a", make: read), 2, "in front: read each time")
        XCTAssertEqual(kept.value(front: false, key: "a", make: read), 2, "hidden: what it last read")
        XCTAssertEqual(kept.value(front: false, key: "a", make: read), 2)
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(kept.value(front: false, key: "b", make: read), 3, "hidden, another chapter: read")
        XCTAssertEqual(kept.value(front: false, key: "b", make: read), 3)
        XCTAssertEqual(kept.value(front: true, key: "b", make: read), 4, "back in front: read fresh")
        let never = KeptWhileHidden<Int>()
        XCTAssertEqual(never.value(front: false, make: { 7 }), 7, "hidden with nothing read yet: read once")
    }

    /// The sidebar's count gives the last known at once and reads again a moment later; the readiness page
    /// reads now. The count moving is what redraws the row.
    func testTheSidebarsMissingDrawingCountWaitsForNoRead() async throws {
        _ = model.missingDrawingCount
        XCTAssertEqual(model.missingDrawingCountKept, 0)
        let epoch = model.missingDrawingsEpoch
        let missing = UUID().uuidString.lowercased()
        // As a synced note arrives before its drawing (saving one here is refused).
        let note = Note(anchor: try anchor())
        container.mainContext.insert(note)
        container.mainContext.insert(NoteRevision(noteUID: note.uid, parentUID: nil, body: "Lost: " + DrawingFormat.reference(missing), device: "iPad"))
        try container.mainContext.save()
        model.changed()
        XCTAssertEqual(model.missingDrawingCountKept, 0, "the last known, at once")
        XCTAssertEqual(actions.missingDrawings(), [missing])
        try await Task.sleep(for: AppModel.missingDrawingsPause + .milliseconds(300))
        XCTAssertEqual(model.missingDrawingCountKept, 1, "read a moment later")
        XCTAssertEqual(model.missingDrawingsEpoch, epoch + 1, "the row hears of it")
        XCTAssertEqual(model.readinessFacts().missingDrawings, 1, "the page reads it now")
        // Nothing changed: nothing is read again, and the row isn't told anything.
        _ = model.missingDrawingCountKept
        XCTAssertFalse(model.missingDrawingsReadComing)
    }

    /// The rail's counts give the last known at once and read again a moment later; `count` stays exact.
    func testTheRailsCountsWaitForNoRead() async throws {
        _ = try actions.newNote(try anchor(), body: "One")
        model.changed()
        XCTAssertEqual(model.railCount(NoteFilter(), notesOnly: true), 1)
        let epoch = model.railCountsEpoch
        _ = try actions.newNote(try anchor(4), body: "Two")
        model.changed()
        XCTAssertEqual(model.railCount(NoteFilter(), notesOnly: true), 1, "the last known, at once")
        try await Task.sleep(for: AppModel.missingDrawingsPause + .milliseconds(300))
        XCTAssertEqual(model.railCountsEpoch, epoch + 1, "the rows hear of it")
        XCTAssertEqual(model.railCount(NoteFilter(), notesOnly: true), 2, "read a moment later")
        XCTAssertEqual(model.noteCount(NoteFilter()), 2, "the exact count")
        XCTAssertFalse(model.railCountsReadComing)
    }

    /// The rail's sermons stand through a note's save; the sermon's own change shows at once.
    func testTheRailsSermonsAreKeptThroughANotesSave() throws {
        let sermon = try actions.startSermon(title: "On hope")
        model.changed()
        XCTAssertEqual(model.sermonRailCards().map(\.title), ["On hope"])
        XCTAssertEqual(model.sermonRailMemo?.cards.count, 1)
        let stamp = model.sermonRailMemo?.stamp
        _ = try actions.newNote(try anchor(), body: "A note")
        model.changed()
        XCTAssertEqual(model.sermonRailCards().map(\.title), ["On hope"])
        XCTAssertEqual(model.sermonRailMemo?.stamp, stamp, "a note's save keeps the rail's sermons")
        sermon.title = "On patience"
        try actions.context.save()
        model.changed()
        XCTAssertEqual(model.sermonRailCards().map(\.title), ["On patience"], "the sermon's own change shows at once")
    }

    /// The box's opening takes the last vocabulary after a save; a plain ask reads again.
    func testTheBoxTakesTheLastVocabularyAfterASave() throws {
        _ = try actions.newNote(try anchor(), body: "Propitiation")
        let first = model.markVocabularyKept()
        XCTAssertTrue(first.contains { $0.localizedCaseInsensitiveContains("propitiation") })
        _ = try actions.newNote(try anchor(4), body: "Justification")
        XCTAssertEqual(model.markVocabularyKept(settled: true), first, "the box's open: the last list")
        XCTAssertTrue(model.markVocabularyKept().contains { $0.localizedCaseInsensitiveContains("justification") }, "the quiet moment's read: fresh")
    }
}
