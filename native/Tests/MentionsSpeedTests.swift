import Observation
import SwiftData
import XCTest

/// Lane ipad-freezes (2026-12-05): the verses notes name are never worked out by reading every note's handwriting
/// inside the chapter's layout. On the iPad that read was 21 stalls and 109 s of one day (2026-12-04), in two
/// sizes: about 3 s, every writing piece in the study fetched once per handwritten note; and about 8 s, the
/// same with every leaf's pages built again.
@MainActor final class MentionsSpeedTests: XCTestCase {
    var container: ModelContainer!
    var model: AppModel!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-mentions-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func page(naming verse: Int) -> DrawingData {
        var page = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [])
        page.texts = [.init(x: 100, y: 100, width: 500, size: 20, color: "ink", text: "See Example 1:\(verse)")]
        return page
    }

    /// A note written on a leaf from the start, as every handwritten note of his since the leaf migration: no old
    /// drawing in its history, and no record of a move.
    private func leafNote(naming verse: Int) throws -> Note {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        let uid = UUID().uuidString.lowercased()
        // As the drawing box keeps a new handwritten note (`keepLeafDrawing`): its words hold its leaf's link.
        let note = try model.actions.newNote(anchor, body: "![Handwritten note](leaf:" + WritingLeaves.noteUID(uid) + ")", uid: uid)
        let leaf = try model.actions.addLeaf(note.anchor, noteUID: note.uid)
        _ = try model.actions.writeLeaf(leaf, page: UUID().uuidString.lowercased(), baseline: [], drawing: page(naming: verse))
        return note
    }

    /// Writes new words on the note's page, as the drawing box would, and tells the app writing was added.
    private func rewrite(_ note: Note, naming verse: Int) throws {
        let leaf = try XCTUnwrap(model.actions.leaf(WritingLeaves.noteUID(note.uid)))
        let base = model.actions.leafElements(leaf), page = try XCTUnwrap(model.actions.leafPages(leaf).first?.0)
        _ = try model.actions.writeLeaf(leaf, page: page, baseline: base, drawing: self.page(naming: verse))
        model.pageChanged(ink: false)
    }

    private func settle() async { await model.settleMentionWords(folder: nil, breath: .milliseconds(1)) }
    private func read(_ name: String) -> Int { ReaderWork.count(of: name) }

    // MARK: The 3 s stall

    /// Whether a note's handwriting is on its leaf was answered by fetching every writing piece in the study,
    /// once per note, before asking whether the note ever held an old drawing. A note written on a leaf never did.
    func testANoteWrittenOnALeafIsNotAskedAboutByFetchingEveryWritingPiece() throws {
        let notes = try (2...4).map(leafNote)
        _ = LeafMigrationCache.of(container.mainContext).index(model.actions)  // the move index, read once
        let before = read("everyPieceFetches")
        for note in notes { XCTAssertTrue(model.actions.noteHandwritingMoved(note), "on its leaf, as before") }
        XCTAssertEqual(read("everyPieceFetches") - before, 0, "answered from the note's own history")
    }

    /// And so a change after writing was added no longer costs a fetch of everything per handwritten note.
    func testMentionsAfterAChangeFetchEveryWritingPieceForNoNote() async throws {
        let notes = try (2...5).map(leafNote)
        model.changed()
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1, 3: 1, 4: 1, 5: 1])
        try rewrite(notes[0], naming: 6)
        let before = read("everyPieceFetches")
        _ = model.mentionedVersesInChapter()
        await settle()
        XCTAssertEqual(model.mentionedVersesInChapter(), [3: 1, 4: 1, 5: 1, 6: 1])
        XCTAssertLessThanOrEqual(read("everyPieceFetches") - before, 1, "not once per handwritten note (it was four)")
    }

    // MARK: The 8 s stall

    /// Writing added drops the words read from every note's handwriting. The layout goes on with the words as last
    /// read; the check reads them a note a step and tells what shows the mentions.
    func testALayoutAfterWritingWasAddedReadsNoHandwriting() async throws {
        let note = try leafNote(naming: 2)
        _ = try leafNote(naming: 3)
        model.changed()
        let chapter = try XCTUnwrap(model.chapter)
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1, 3: 1], "the first read, with nothing to stand in")
        XCTAssertNil(model.mentionWords)

        try rewrite(note, naming: 4)
        let before = read("handwritingWordsRead")
        let key = model.textInputs(chapter, fontSize: 18).key
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1, 3: 1], "as last read, for this layout")
        XCTAssertEqual(read("handwritingWordsRead") - before, 0, "no note's handwriting read in the layout's pass")
        XCTAssertNotNil(model.mentionWords, "the words as last read stand in")
        var heard = false
        withObservationTracking { _ = model.noteMentions() } onChange: { heard = true }

        await settle()
        XCTAssertNil(model.mentionWords)
        XCTAssertEqual(model.mentionedVersesInChapter(), [3: 1, 4: 1], "the new verse shows and the old one goes")
        XCTAssertEqual(model.mentionWordsSettled, 1)
        XCTAssertTrue(heard, "what drew the mentions draws again")
        XCTAssertNotEqual(model.textInputs(chapter, fontSize: 18).key, key, "the chapter's text takes them in")
        // Every other reader of the mentions follows the same count.
        XCTAssertEqual(model.notesMentioning(verse: 4).map(\.uid), [note.uid])
        XCTAssertEqual(model.notesMentioning(verse: 2).map(\.uid), [])
        var passage = NoteFilter(); passage.query = "Example 1:4"
        XCTAssertEqual(model.allNotes(passage).map(\.uid), [note.uid], "All notes' passage search")
        XCTAssertEqual(model.noteCount(passage), 1, "and the sidebar's count of it")
    }

    /// Another reader of a note's words (the search, a list, the quoted places) may rebuild the kept words first,
    /// reading only the note it asks about: the layout still reads none of the others.
    func testAnotherReaderGoingFirstDoesNotPutTheReadBackInTheLayout() async throws {
        let note = try leafNote(naming: 2)
        let other = try leafNote(naming: 3)
        _ = try leafNote(naming: 5)
        model.changed()
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1, 3: 1, 5: 1])

        try rewrite(note, naming: 4)
        XCTAssertTrue(model.drawingWords(in: model.actions.body(other), note: other).contains("Example 1:3"), "a search reads one note")
        let before = read("handwritingWordsRead")
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1, 3: 1, 5: 1], "every note's words as last read, none missing")
        XCTAssertEqual(read("handwritingWordsRead") - before, 0)
        await settle()
        XCTAssertEqual(model.mentionedVersesInChapter(), [3: 1, 4: 1, 5: 1])
    }

    /// The same words after the read: nothing draws again.
    func testADropThatChangedNoMentionRedrawsNothing() async throws {
        _ = try leafNote(naming: 2)
        model.changed()
        let chapter = try XCTUnwrap(model.chapter)
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1])
        model.pageChanged(ink: false)  // an arrival of writing that names nothing new
        let key = model.textInputs(chapter, fontSize: 18).key
        XCTAssertNotNil(model.mentionWords)
        var heard = false
        withObservationTracking { _ = model.noteMentions() } onChange: { heard = true }
        await settle()
        XCTAssertEqual(model.mentionWordsSettled, 0)
        XCTAssertFalse(heard)
        XCTAssertEqual(model.textInputs(chapter, fontSize: 18).key, key, "the page never built again")
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1])
    }

    /// A typed note's words are never behind: only handwriting waits for its read.
    func testATypedMentionShowsAtOnceWhileHandwritingWaits() async throws {
        let note = try leafNote(naming: 2)
        model.changed()
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1])
        try rewrite(note, naming: 4)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        _ = try model.actions.newNote(anchor, body: "See Example 1:5")
        model.changed()
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1, 5: 1], "typed at once, handwriting as last read")
        await settle()
        XCTAssertEqual(model.mentionedVersesInChapter(), [4: 1, 5: 1])
    }

    /// A save that added no writing keeps the words as ever: nothing stands in and nothing is read again.
    func testASaveThatAddedNoWritingHoldsNothing() throws {
        _ = try leafNote(naming: 2)
        model.changed()
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1])
        let before = read("handwritingWordsRead")
        model.changed()
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1])
        XCTAssertNil(model.mentionWords)
        XCTAssertEqual(read("handwritingWordsRead") - before, 0)
    }

    /// The data-safety review's finding: with no live note left to read, the check must still end. The closing ask
    /// found the kept words about to drop and stood them in again, at every pause, for good.
    func testTheCheckEndsWhenNoNoteIsLeftToRead() async throws {
        let note = try leafNote(naming: 2)
        model.changed()
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1])
        try model.actions.trash(note)
        model.changed()
        XCTAssertEqual(model.mentionedVersesInChapter(), [:], "a note in the trash names nothing, at once")
        XCTAssertNotNil(model.mentionWords, "its words were dropped, so the stand-in is up")
        await settle()
        XCTAssertNil(model.mentionWords, "ended, not stood in again")
        XCTAssertEqual(model.mentionedVersesInChapter(), [:])
    }

    /// A check that ends while the study is shown as of a past day has read nothing (History keeps nothing), so it
    /// must not write the words the next launch starts from: an empty file with today's signature would fit, and
    /// that launch would show no handwriting's verses and then read every note in one block.
    func testACheckEndingOnAPastDayKeepsNoWordsForTheNextLaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-mentions-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = try leafNote(naming: 2)
        model.changed()
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1])
        try rewrite(note, naming: 6)
        _ = model.mentionedVersesInChapter()
        XCTAssertNotNil(model.mentionWords, "the stand-in is up")
        model.showHistoryMode(.asOf(.distantPast))
        XCTAssertFalse(model.historyIsNow)
        await model.settleMentionWords(folder: folder, breath: .milliseconds(1))
        for _ in 0..<20 where !FileManager.default.fileExists(atPath: MentionWords.file(in: folder).path) {
            try await Task.sleep(for: .milliseconds(50))  // the write is detached
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: MentionWords.file(in: folder).path), "nothing read, nothing kept")
    }

    /// Saves that leave the writing alone (a typed note's, a highlight's) don't hold the check up: it used to end
    /// only after a pass with no change of the study at all, so steady typing kept the handwriting's mentions as
    /// last read.
    func testSavesThatLeaveTheWritingAloneDoNotHoldTheCheckUp() async throws {
        let note = try leafNote(naming: 2)
        for verse in 3...5 { _ = try leafNote(naming: verse) }
        model.changed()
        _ = model.mentionedVersesInChapter()
        try rewrite(note, naming: 6)
        _ = model.mentionedVersesInChapter()
        XCTAssertNotNil(model.mentionWords)
        var busy = true
        let typing = Task { @MainActor in
            while busy { self.model.changed(); try? await Task.sleep(for: .microseconds(300)) }
        }
        await model.settleMentionWords(folder: nil, breath: .milliseconds(3))
        busy = false
        await typing.value
        XCTAssertNil(model.mentionWords, "ended in its first pass")
        XCTAssertEqual(model.mentionedVersesInChapter(), [3: 1, 4: 1, 5: 1, 6: 1])
    }

    // MARK: Names in the timing log

    /// The fetch of every writing piece and a note's handwriting read name themselves in the stall they run in.
    func testTheStudyWideReadsNameThemselves() throws {
        let note = try leafNote(naming: 2)
        _ = TimingWork.endPass()
        _ = model.actions.readableWritingPieces()
        XCTAssertEqual(TimingWork.endPass().map(\.work), [.writingPieces])
        _ = model.drawingWords(in: model.actions.body(note), note: note)
        XCTAssertTrue(TimingWork.endPass().map(\.work).contains(.handwritingWords))
        _ = model.allQuestionsKept()
        XCTAssertTrue(TimingWork.endPass().map(\.work).contains(.questions))
        _ = model.handwritingInventory()
        XCTAssertTrue(TimingWork.endPass().map(\.work).contains(.handwritingIndex))
    }
}
