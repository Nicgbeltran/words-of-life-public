import SwiftData
import XCTest

/// Lane speed-audit-4 (2026-11-07): what still held the Mac after a change while a page was
/// written on (Today's questions rescanned, the related index's fetch, the sermon marks' visible
/// set worked out again, a shown search's inventory rebuilt), each now served as kept until the
/// quiet moment (KeptReads.warmReads); and the Mac Library tab's own stack in place of SwiftUI's.
@MainActor final class SpeedAuditFourTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    let zero = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-4-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }
    private func anchor(_ verse: Int = 2) throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: verse, end: verse) }

    /// A change of the writing alone: a stroke on the words of a verse (a piece saved; no note,
    /// revision or flag touched).
    private func writeOnTheWords(place: String = "place", id: String) throws {
        let a = try anchor()
        if !actions.fetch(ScriptureInk.self).contains(where: { $0.uid == place }) {
            container.mainContext.insert(ScriptureInk(uid: place, anchor: a, strokes: []))
        }
        _ = try actions.addPiece(placeKind: "words", place: place, anchor: a, space: "word-em",
            elements: [WritingElement.make(InkStroke(color: "red", width: 0.2, points: [[0, 0], [10, 2]]), kind: "stroke", id: id)])
    }

    /// Today's questions: a stroke's save keeps the list (a sermon's open rescanned it, 2.8 s on
    /// his study); the quiet moment reads it again, once; a question written is in it at once.
    func testQuestionsKeepThroughAChangeOfTheWritingAlone() throws {
        _ = try actions.newNote(try anchor(), body: "? Why does Paul say this")
        let was = count("questionsScanned")
        let first = model.allQuestionsKept()
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(count("questionsScanned"), was + 1)
        let soft = model.stamp(of: AppModel.questionEntities), hard = model.stamp(of: AppModel.questionHardEntities)
        try writeOnTheWords(id: "stroke-1")
        XCTAssertNotEqual(model.stamp(of: AppModel.questionEntities), soft, "the writing is among what the scan reads")
        XCTAssertEqual(model.stamp(of: AppModel.questionHardEntities), hard, "no note, revision or flag changed")
        XCTAssertEqual(model.allQuestionsKept().map(\.id), first.map(\.id))
        XCTAssertEqual(count("questionsScanned"), was + 1, "a stroke's save keeps the list")
        let epoch = model.keptReadsEpoch
        model.refreshQuestions()
        XCTAssertEqual(count("questionsScanned"), was + 2, "the quiet moment reads it again")
        XCTAssertEqual(model.keptReadsEpoch, epoch + 1, "Today's lists follow the epoch")
        model.refreshQuestions()
        XCTAssertEqual(count("questionsScanned"), was + 2, "once; and only the lists kept so far (actions weren't)")
        XCTAssertEqual(model.keptReadsEpoch, epoch + 1)
        _ = try actions.newNote(try anchor(), body: "? Who are the saints here")
        XCTAssertEqual(model.allQuestionsKept().count, 2, "a question written is in the list at once")
        XCTAssertEqual(count("questionsScanned"), was + 3)
    }

    /// Related notes: the index is served as last built after a save (the editor isn't held for
    /// the fetch of every note) and rebuilt at the quiet moment, once, with the note written since.
    func testTheRelatedIndexIsServedAsLastBuiltUntilTheQuietMoment() throws {
        let first = try actions.newNote(try anchor(1), body: "Adoption of sons, crying Abba.")
        model.changed()
        model.editing = AppModel.Editing(noteUID: first.uid, anchor: first.anchor, body: "Adoption of sons, crying Abba.", original: "Adoption of sons, crying Abba.")
        let reads = count("relatedIndexReads")
        XCTAssertTrue(model.relatedNotes().isEmpty)
        XCTAssertEqual(count("relatedIndexReads") - reads, 1)
        let second = try actions.newNote(try anchor(4), body: "The Spirit of adoption: we are sons and cry Abba.")
        model.changed()
        XCTAssertTrue(model.relatedNotes().isEmpty, "as last built")
        XCTAssertEqual(count("relatedIndexReads") - reads, 1)
        let epoch = model.keptReadsEpoch
        model.refreshRelatedIndex()
        XCTAssertEqual(count("relatedIndexReads") - reads, 2)
        XCTAssertEqual(model.keptReadsEpoch, epoch + 1, "the editor's related list follows the epoch")
        XCTAssertEqual(model.relatedNotes().map(\.note.uid), [second.uid], "the note written since, after the quiet moment")
        model.refreshRelatedIndex()
        XCTAssertEqual(count("relatedIndexReads") - reads, 2, "unchanged since: not read again")
        XCTAssertEqual(model.keptReadsEpoch, epoch + 1)
    }

    /// The sermon marks on a chapter: the visible set over every piece is worked out once per life
    /// of the leaf cache (every layout pass asked for it), and again after a stroke's save drops it.
    func testTheSermonMarksVisibleSetIsKeptWithTheLeafCache() throws {
        let sermon = try actions.startSermon(), a = try anchor(2)
        try actions.startSermonScroll(sermon, at: zero)
        let drop = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 2), anchor: a)
        try actions.writeSermonLeaf(sermon, drop: drop.uid, anchor: a, stroke: .init(tool: "pen", color: "ink", size: 4, points: [[70, 5990, 0.5], [80, 6010, 0.7]]))
        let was = count("sermonVisibleComputed")
        let marks = actions.sermonMarkBlocks(book: "Example", chapter: 1)
        XCTAssertFalse(marks.isEmpty)
        XCTAssertEqual(count("sermonVisibleComputed"), was + 1)
        XCTAssertEqual(actions.sermonMarkBlocks(book: "Example", chapter: 1).map(\.sermonPageUID), marks.map(\.sermonPageUID))
        XCTAssertEqual(count("sermonVisibleComputed"), was + 1, "kept with the leaf cache")
        try actions.writeSermonLeaf(sermon, drop: drop.uid, anchor: a, stroke: .init(tool: "pen", color: "ink", size: 4, points: [[90, 6030, 0.5], [120, 6050, 0.7]]))
        XCTAssertFalse(actions.sermonMarkBlocks(book: "Example", chapter: 1).isEmpty)
        XCTAssertEqual(count("sermonVisibleComputed"), was + 2, "a stroke's save drops the leaf cache, and the set with it")
    }

    /// A shown search (the Search pane's handwriting group, the sermon search) reads the inventory
    /// as last kept after a change (a fresh read held the Mac a second a stroke); the quiet moment
    /// reads it fresh, once, and moves the epoch the search follows.
    func testAShownSearchReadsTheKeptInventoryUntilTheQuietMoment() throws {
        try writeOnTheWords(id: "element-1")
        let builds = count("handwritingInventoryBuilds")
        let first = model.handwritingInventory()
        XCTAssertEqual(first.sources.count, 1)
        XCTAssertEqual(count("handwritingInventoryBuilds") - builds, 1)
        let epoch = model.handwritingInventoryEpoch
        try writeOnTheWords(place: "place-2", id: "element-2")
        XCTAssertEqual(model.handwritingInventoryKept().sources.count, 1, "as last kept")
        XCTAssertEqual(count("handwritingInventoryBuilds") - builds, 1)
        XCTAssertEqual(model.handwritingInventoryEpoch, epoch)
        model.refreshHandwritingInventory()
        XCTAssertEqual(count("handwritingInventoryBuilds") - builds, 2)
        XCTAssertEqual(model.handwritingInventoryEpoch, epoch + 1, "the search runs again on the fresh inventory")
        XCTAssertEqual(model.handwritingInventoryKept().sources.count, 2)
        model.refreshHandwritingInventory()
        XCTAssertEqual(count("handwritingInventoryBuilds") - builds, 2, "unchanged since: not read again")
        XCTAssertEqual(model.handwritingInventoryEpoch, epoch + 1)
        // Read fresh when asked (a test, the decorations), as before.
        try writeOnTheWords(place: "place-3", id: "element-3")
        XCTAssertEqual(model.handwritingInventory().sources.count, 3)
    }

    /// A correction saved reads a shown search's inventory fresh (its corrected line has a new id, and
    /// a row from before it couldn't be opened: the gate's HandwritingFindingUITests); a stroke's save
    /// still serves the kept one.
    func testACorrectionReadsTheShownSearchFresh() throws {
        try writeOnTheWords(id: "element-1")
        XCTAssertTrue(model.handwritingInventory().corrections.isEmpty)
        let builds = count("handwritingInventoryBuilds")
        try writeOnTheWords(place: "place-2", id: "element-2")
        XCTAssertEqual(model.handwritingInventoryKept().sources.count, 1, "a stroke: as last kept")
        XCTAssertEqual(count("handwritingInventoryBuilds") - builds, 0)
        let piece = try XCTUnwrap(actions.writingPieces(place: "place").first)
        try actions.correctHandwriting(.piece(piece.uid), to: "lantern", recognized: "lanturn")
        let fresh = model.handwritingInventoryKept()
        XCTAssertEqual(fresh.corrections.count, 1, "the search's own answer, read at once")
        XCTAssertEqual(fresh.sources.count, 2, "and the writing since with it")
        XCTAssertEqual(count("handwritingInventoryBuilds") - builds, 1)
    }

    /// A row tapped whose line changed since it was drawn opens its place's line sharing its strokes;
    /// a place gone opens nothing.
    func testATappedRowWhoseLineChangedOpensItsPlacesLine() async throws {
        try writeOnTheWords(id: "element-1")
        let inventory = model.handwritingInventory(), library = library!
        let places = try await Task.detached { try PieceHandwritingStore.places(inventory, library: library) }.value
        let place = try XCTUnwrap(places.first)
        func hit(_ id: String, _ elements: Set<String>, on place: HandwritingPlace) -> HandwritingHit {
            HandwritingHit(place: place, line: IndexedHandwritingLine(id: id, reading: .init(text: "x", x: 0, y: 0, width: 0, height: 0),
                                                                      elementIDs: elements, pieceUIDs: []), text: "x")
        }
        let old = hit("old-line", ["element-1"], on: place)
        let corrected = hit(place.id + "|correction|c1", ["element-1"], on: place)
        let other = hit("other-line", ["element-9"], on: place)
        XCTAssertEqual(AppModel.currentHit(for: old, in: [old, other])?.id, "old-line", "the same line when it's there")
        XCTAssertEqual(AppModel.currentHit(for: old, in: [other, corrected])?.id, corrected.id, "else the place's line sharing its strokes")
        var elsewhere = place; elsewhere.id = "another-place"
        XCTAssertNil(AppModel.currentHit(for: old, in: [hit("x", ["element-1"], on: elsewhere)]), "a place gone opens nothing")
    }

    #if os(macOS)
    /// The Mac Library tab keeps its pushed pages itself: the kinds its stack shows push, another
    /// is left where it was; Back pops; opening the Library starts at its page.
    func testTheMacLibraryTabKeepsItsOwnStack() throws {
        model.openLibrary()
        XCTAssertEqual(model.libraryDepth, 0)
        model.pushLibrary(AnyHashable(OpenLibrary.Page.hymns))
        model.pushLibrary(AnyHashable(ReferenceData.Item(kind: .word, id: "G26", name: "ἀγάπη")))
        model.pushLibrary(AnyHashable(OutlinePlace(book: "Example", chapter: 1, start: 2, end: 2)))
        model.pushLibrary(AnyHashable(LibraryRoute.about("tske")))
        XCTAssertEqual(model.libraryDepth, 4)
        model.pushLibrary(AnyHashable("not a page"))
        XCTAssertEqual(model.libraryDepth, 4, "a kind the stack has no page for is left where it was")
        XCTAssertEqual(model.libraryStack.last?.base as? LibraryRoute, .about("tske"))
        model.popLibrary()
        XCTAssertEqual(model.libraryDepth, 3)
        XCTAssertEqual(model.libraryStack.last?.base as? OutlinePlace, OutlinePlace(book: "Example", chapter: 1, start: 2, end: 2))
        model.openLibrary()
        XCTAssertEqual(model.libraryDepth, 0, "opening the Library starts at its page")
        model.popLibrary()
        XCTAssertEqual(model.libraryDepth, 0)
        XCTAssertTrue(model.libraryPath.isEmpty, "the Mac never uses the navigation path")
    }
    #endif
}
