import SwiftData
import XCTest

/// Lane speed-audit-6 (2026-11-07): the sermon marks without a chapter parsed per piece, the chapter's
/// notes kept until a note is saved, undo's yes or no by a count, and a reused untouched sermon begun again.
@MainActor final class SpeedAuditSixTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var context: ModelContext { container.mainContext }
    let zero = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-6-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }
    private func anchor(_ verse: Int = 2) throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: verse, end: verse) }

    /// The mark's place for a sermon leaf is `sermonLeafAnchor`'s book, chapter and verse, whatever the
    /// main passage (a verse, none, no passage) and for a leaf that isn't a sermon's own.
    func testASermonLeafsMarkPlaceIsItsAnchorsPlace() throws {
        for passage in [PassageRef(book: "Example", chapter: 1, verse: 2), PassageRef(book: "Example", chapter: 1, verse: nil), nil] {
            let sermon = try actions.startSermon(title: "Placed", passage: passage)
            let leaf = try actions.sermonLeaf(sermon)
            let full = actions.sermonLeafAnchor(leaf), light = actions.sermonLeafMarkPlace(leaf) { actions.sermon($0) }
            XCTAssertEqual([light.resource, light.book], [full.resource, full.book], String(describing: passage))
            XCTAssertEqual([light.chapter, light.start], [full.chapter, full.start], String(describing: passage))
        }
        // A main passage whose verse isn't in the source (one arrived from elsewhere): the same place too.
        let missing = try actions.startSermon(title: "Verse 99")
        missing.mainPassage = PassageRef(book: "Example", chapter: 1, verse: 99)
        let missingLeaf = try actions.sermonLeaf(missing)
        let full = actions.sermonLeafAnchor(missingLeaf), light = actions.sermonLeafMarkPlace(missingLeaf) { actions.sermon($0) }
        XCTAssertEqual([light.chapter, light.start], [full.chapter, full.start], "a verse not in the source")
        let other = WritingLeaf(uid: "not-a-sermons", anchor: try anchor(4))
        XCTAssertEqual(actions.sermonLeafMarkPlace(other) { actions.sermon($0) }, actions.sermonLeafAnchor(other))
    }

    /// The sermon marks on a chapter: the pieces with a shown stroke worked out once per life of the leaf
    /// cache, the same marks each time.
    func testTheSermonMarksShownPiecesAreKeptWithTheCache() throws {
        let sermon = try actions.startSermon(), a = try anchor(2)
        try actions.startSermonScroll(sermon, at: zero)
        let drop = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 2), anchor: a)
        try actions.writeSermonLeaf(sermon, drop: drop.uid, anchor: a, stroke: .init(tool: "pen", color: "ink", size: 4, points: [[70, 5990, 0.5], [80, 6010, 0.7]]))
        let was = count("sermonShownPiecesComputed")
        let marks = actions.sermonMarkBlocks(book: "Example", chapter: 1)
        XCTAssertFalse(marks.isEmpty)
        XCTAssertEqual(actions.sermonMarkBlocks(book: "Example", chapter: 1).map(\.uid), marks.map(\.uid))
        XCTAssertEqual(count("sermonShownPiecesComputed"), was + 1, "kept with the visible set")
        // New writing under another verse: its mark is there (the save drops the set and the pieces with it).
        let second = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 4), anchor: try anchor(4))
        try actions.writeSermonLeaf(sermon, drop: second.uid, anchor: try anchor(4), stroke: .init(tool: "pen", color: "ink", size: 4, points: [[70, 6990, 0.5], [80, 7010, 0.7]]))
        let after = actions.sermonMarkBlocks(book: "Example", chapter: 1)
        XCTAssertTrue(after.contains { $0.start == 4 }, "the new writing's mark at verse 4")
        XCTAssertEqual(Set(marks.map(\.uid)).subtracting(after.map(\.uid)), [], "the first marks still there")
    }

    /// The chapter's notes: read once until a note is saved; a highlight's save keeps them; a note
    /// written is in them at once; another chapter is its own read.
    func testTheChaptersNotesAreKeptUntilANoteIsSaved() throws {
        _ = try actions.newNote(try anchor(2), body: "First")
        let was = count("chapterNotesRead")
        let first = model.notesInChapter()
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(model.notesInChapter().map(\.uid), first.map(\.uid))
        XCTAssertEqual(count("chapterNotesRead"), was + 1, "kept")
        _ = try actions.highlight(try anchor(4), color: "gold")
        XCTAssertEqual(model.notesInChapter().count, 1)
        XCTAssertEqual(count("chapterNotesRead"), was + 1, "a highlight's save keeps them")
        let second = try actions.newNote(try anchor(1), body: "Second")
        XCTAssertTrue(model.notesInChapter().contains { $0.uid == second.uid }, "a note written is in them at once")
        XCTAssertEqual(count("chapterNotesRead"), was + 2)
        try actions.trash(second)
        XCTAssertFalse(model.notesInChapter().contains { $0.uid == second.uid }, "a note trashed leaves them at once")
    }

    /// Undo's button: there when a highlight change can be undone, gone once it's undone.
    func testCanUndoHighlightFollowsTheActions() throws {
        XCTAssertFalse(model.canUndoHighlight)
        _ = try actions.highlight(try anchor(4), color: "gold")
        XCTAssertTrue(model.canUndoHighlight)
        try actions.undo(try XCTUnwrap(actions.latestHighlightAction()))
        XCTAssertFalse(model.canUndoHighlight)
    }

    /// The Sermon button restarts only a sermon it began: another device's untouched sermon keeps its
    /// start (its writing may not have arrived), one begun here long ago starts again.
    func testTheSermonButtonRestartsOnlyASermonItBegan() throws {
        let earlier = Date().addingTimeInterval(-2 * 3600)
        let theirs = try actions.startSermon(heldOn: model.today, startedAt: earlier)
        let reused = try XCTUnwrap(model.startNewSermon())
        XCTAssertEqual(reused.uid, theirs.uid, "today's untouched sermon is reused")
        XCTAssertEqual(reused.startedAt, earlier, "not begun here: its start stands")
        model.drawing = nil
        theirs.deletedAt = .now
        try context.save()
        let mine = try XCTUnwrap(model.startNewSermon())
        mine.startedAt = earlier
        try context.save()
        model.drawing = nil
        let again = try XCTUnwrap(model.startNewSermon())
        XCTAssertEqual(again.uid, mine.uid)
        XCTAssertGreaterThan(try XCTUnwrap(again.startedAt), earlier, "begun here: it starts again now")
    }

    /// Today's untouched sermon, reused by the Sermon button long after it was begun, begins again now;
    /// one begun moments ago, or with anything in it, keeps its start.
    func testAReusedUntouchedSermonBeginsAgain() throws {
        let now = Date()
        let old = try actions.startSermon(startedAt: now.addingTimeInterval(-2 * 3600))
        XCTAssertTrue(try actions.restartUntouchedSermon(old, at: now))
        XCTAssertEqual(old.startedAt, now)
        let recent = try actions.startSermon(startedAt: now.addingTimeInterval(-60))
        XCTAssertFalse(try actions.restartUntouchedSermon(recent, at: now), "within the start's slack")
        let written = try actions.startSermon(startedAt: now.addingTimeInterval(-2 * 3600))
        _ = try actions.addPage(to: written, body: "A page")
        XCTAssertFalse(try actions.restartUntouchedSermon(written, at: now), "something in it: its start stands")
    }
}
