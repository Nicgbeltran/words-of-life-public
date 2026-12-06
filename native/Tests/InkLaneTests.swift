import SwiftData
import XCTest

/// Lane ni-ink (docs/lanes/ni-ink.md): a removed room comes back from Make room's menu (W1-17),
/// the drawing box's tools (W1-33), export counts (W1-34), mark kinds (W1-48) and the phone's
/// sermon (W1-49). Synthetic text only (ModelTests' exampleSource).
@MainActor
final class InkLaneTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 20, 0.5], [70, 20, 0.5]])
    let other = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 40, 0.5], [90, 44, 0.5]])

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-inklane-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.loadChapter()
        model.strokeOps.hold = 0
    }

    func writeRoom(at verse: Int, _ strokes: [DrawingData.Stroke]) throws -> PageWriting {
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: verse, end: verse, lines: 4, lineEms: 1.5)
        model.strokeOps.add(StrokeOp(target: .writing(uid: room.uid), change: .add(strokes), lineEms: 1.5))
        model.strokeOps.drain()
        return room
    }

    // MARK: W1-17: a removed room comes back

    /// A removed room with writing is offered back under its verse (the words' edit menu and Make
    /// room's hold menu) and Restore brings it back with its strokes; an empty one isn't offered.
    func testARemovedRoomIsOfferedAndRestoredWithItsWriting() throws {
        let room = try writeRoom(at: 4, [line])
        let empty = try actions.makeRoom(book: "Example", chapter: 1, start: 2, end: 2, lines: 2, lineEms: 1.5)
        model.pageWriting(.remove(uid: room.uid))
        model.pageWriting(.remove(uid: empty.uid))
        XCTAssertEqual(model.removedRooms(at: 4).map(\.uid), [room.uid])
        XCTAssertTrue(model.removedRooms(at: 2).isEmpty, "an empty removed room is offered")
        let items = model.roomMenu(for: .init(start: 4, end: 4))
        XCTAssertEqual(items.first?.title, "Space to Write")
        XCTAssertTrue(items.dropFirst().first?.title.hasPrefix("Restore Removed Room") ?? false, items.map(\.title).description)
        XCTAssertTrue(AppModel.restoreRoomTitle(room, long: true).hasSuffix(", 1 stroke)"), AppModel.restoreRoomTitle(room, long: true))

        model.selection = .init(start: 4, end: 4)
        model.restoreRoom(try XCTUnwrap(model.removedRoomsForSelection().first))
        XCTAssertNil(room.removedAt)
        XCTAssertEqual(PageWritings.strokes(room.drawn), [line])
        XCTAssertEqual(model.pageWritingBlocks().map(\.uid), [room.uid], "back on the page")
        XCTAssertTrue(model.removedRooms(at: 4).isEmpty)
    }

    /// Undo after Remove Room neither changes the removed room out of sight nor brings it back;
    /// Restore then brings it back as it was removed (the data-safety review).
    func testUndoAfterRemovingARoomLeavesItAsItWasRemoved() throws {
        model.setInking(true)
        let room = try writeRoom(at: 4, [line])
        model.strokeOps.add(StrokeOp(target: .writing(uid: room.uid), change: .add([other]), go: UUID(), lineEms: 1.5))
        model.strokeOps.drain()
        let atRemoval = PageWritings.strokes(room.drawn)
        XCTAssertEqual(atRemoval.count, 2)
        model.pageWriting(.remove(uid: room.uid))
        model.undoInk()
        XCTAssertNotNil(room.removedAt, "Undo brought the removed room back")
        XCTAssertEqual(PageWritings.strokes(room.drawn), atRemoval, "Undo changed the removed room")
        model.restoreRoom(room)
        XCTAssertEqual(PageWritings.strokes(room.drawn), atRemoval)
    }

    /// A removed room restored beside a room made there since: both show and keep their own writing.
    func testTwoRoomsAtOneVerseBothShowAndKeepTheirWriting() throws {
        let first = try writeRoom(at: 4, [line])
        model.pageWriting(.remove(uid: first.uid))
        model.selection = .init(start: 4, end: 4, startOffset: 0, endOffset: 4)
        model.makeRoom(lines: 2)
        let second = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        XCTAssertNotEqual(second.uid, first.uid)
        model.strokeOps.add(StrokeOp(target: .writing(uid: second.uid), change: .add([other]), lineEms: 1.5))
        model.strokeOps.drain()
        model.restoreRoom(first)
        XCTAssertEqual(Set(model.pageWritingBlocks().map(\.uid)), [first.uid, second.uid])
        XCTAssertEqual(PageWritings.strokes(first.drawn), [line])
        XCTAssertEqual(PageWritings.strokes(second.drawn), [other])
        // Writing in the restored room afterwards stays in it (the branch review).
        let more = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[20, 60, 0.5], [80, 62, 0.5]])
        model.strokeOps.add(StrokeOp(target: .writing(uid: first.uid), change: .add([more]), lineEms: 1.5))
        model.strokeOps.drain()
        XCTAssertEqual(PageWritings.strokes(first.drawn), [line, more])
        XCTAssertEqual(PageWritings.strokes(second.drawn), [other])
    }

    // MARK: W1-34: export counts only pages with something on them

    /// A blank page (nothing drawn, typed, shaped or taped) isn't counted or exported; a source of
    /// blank pages makes no file and says so.
    func testBlankPagesAreLeftOutOfTheExport() throws {
        let written = DrawingData(height: 1000, paper: "lined", strokes: [line])
        let blank = DrawingData(height: 1000, paper: "lined", strokes: [])
        XCTAssertTrue(HandwritingExport.hasWriting(written))
        XCTAssertFalse(HandwritingExport.hasWriting(blank))
        let none = HandwritingExport.Source(title: "Synthetic", subtitle: "", drawings: [], blankLeftOut: 2)
        XCTAssertEqual(HandwritingExport.pagesLine(none), "Its pages have no handwriting to export")
        let some = HandwritingExport.Source(title: "Synthetic", subtitle: "", drawings: [written], blankLeftOut: 1)
        XCTAssertEqual(HandwritingExport.pagesLine(some), "1 page of handwriting (1 blank left out)")
        // An old caller's source holding only blank pages makes no empty file.
        let blanks = HandwritingExport.Source(title: "Synthetic", subtitle: "", drawings: [blank, blank])
        XCTAssertThrowsError(try HandwritingExport.file(blanks, options: HandwritingExport.Options()), "a blank page exported as a blank sheet")
    }

    // MARK: W1-48: three kinds, three colours

    /// Question, Prayer and Action have colours of their own (they shared one green); Prayer keeps
    /// its colour, which the Prayer page, Today's tile and the Prayed check use.
    func testQuestionPrayerAndActionHaveTheirOwnColours() {
        let kinds: [ContentKind] = [.question, .prayer, .action]
        XCTAssertEqual(Set(kinds.map(\.hex.light)).count, 3)
        XCTAssertEqual(Set(kinds.map(\.hex.dark)).count, 3)
        XCTAssertEqual(ContentKind.prayer.hex.light, ContentKind.note.hex.light, "Prayer kept its colour")
        // Apart from every other kind's colour too, by the bar BindingTests uses for the accents.
        for kind in [ContentKind.question, .action] {
            for other in ContentKind.allCases where other != kind && other.hex != kind.hex {
                XCTAssertGreaterThanOrEqual(BindingTests.cie76(kind.hex.light, other.hex.light), 15, "\(kind) and \(other), light")
                XCTAssertGreaterThanOrEqual(BindingTests.cie76(kind.hex.dark, other.hex.dark), 15, "\(kind) and \(other), dark")
            }
        }
    }

    // MARK: W1-34 through Claude's op

    /// Claude's export of a note whose pages are blank says so (not "not on this Mac yet"); with one
    /// written page and one blank, one page is saved.
    func testClaudesExportLeavesOutBlankPagesAndSaysWhenAllAre() throws {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let blank = Drawing(data: try DrawingFormat.encode(DrawingData(height: 1000, paper: "lined", strokes: [])))
        container.mainContext.insert(blank)
        try container.mainContext.save()
        let written = try actions.saveDrawing(DrawingData(height: 1000, paper: "lined", strokes: [line]))
        let empty = try actions.newNote(anchor, body: "Typed\n\n" + DrawingFormat.reference(blank.uid), title: "All blank")
        let mixed = try actions.newNote(anchor, body: DrawingFormat.reference(written.uid) + "\n\n" + DrawingFormat.reference(blank.uid), title: "Mixed")
        func run(_ note: Note) -> ClaudeOps.Report {
            ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "export it", "dryRun": false,
                           "ops": [["op": "exportHandwriting", "note": note.uid, "format": "onePage"]]], name: "test", model: model)
        }
        let none = run(empty)
        XCTAssertTrue(none.problems.joined().contains("no handwriting to export"), "\(none.problems)")
        XCTAssertFalse(none.problems.joined().contains("isn't on this Mac"))
        let some = run(mixed)
        XCTAssertTrue(some.problems.isEmpty, "\(some.problems)")
        XCTAssertTrue(some.outcomes.first?.detail.contains("Saved 1 page") ?? false, "\(some.outcomes.map(\.detail))")
        if let file = some.outcomes.first?.made["file"] { try? FileManager.default.removeItem(atPath: file) }
    }
}
