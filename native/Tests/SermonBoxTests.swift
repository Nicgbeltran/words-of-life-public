import SwiftData
import XCTest

/// Sermons in the drawing box, in a tab (lane sermon-box, 2026-11-03: "I want ALL back").
@MainActor final class SermonBoxTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-sermon-box-" + UUID().uuidString)!, keepsArchive: false)
        // Recovery copies in a folder of the test's own: in the Mac's test host `Store.folder` is the installed
        // app's, and parking a sermon's box clears the copy there.
        model.continuity.folder = FileManager.default.temporaryDirectory.appendingPathComponent("wol-sermon-box-" + UUID().uuidString)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func stroke(_ x: Double, _ y: Double) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[x, y, 0.5], [x + 40, y + 10, 0.7]])
    }

    private func page(_ strokes: [DrawingData.Stroke], height: Int = 3000) -> DrawingData {
        DrawingData(height: height, paper: "plain", strokes: strokes)
    }

    private func bounds(_ leaf: WritingLeaf, _ page: String) -> [CGRect] {
        model.actions.leafElements(leaf, page: page).compactMap { WritingLeaves.bounds($0) }.sorted { $0.minY < $1.minY }
    }

    // MARK: The way in

    func testNewSermonOpensTheBoxNotTheScroll() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid)
        XCTAssertNil(model.sermonScrollUID, "nothing lands on the retired scroll")
        XCTAssertEqual(SermonRecord.sermonUID(of: try XCTUnwrap(model.editing).anchor.resource), sermon.uid,
                       "a sermon's anchor is what gives the box its head, passage row and pens")
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
    }

    func testAnUntouchedSermonIsReusedAndNoLeafIsMade() throws {
        let first = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.actions.fetch(WritingLeaf.self).isEmpty, "an untouched sermon draws no blank block on the Bible")
        model.drawing = nil
        let again = try XCTUnwrap(model.startNewSermon())
        XCTAssertEqual(first.uid, again.uid, "another tap makes no second row")
        XCTAssertEqual(model.actions.sermons().count, 1)
    }

    func testAStartedSermonGetsItsLeafWithItsFirstWritingOnly() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 200)]), close: false), model.problem ?? "")
        let leaf = try XCTUnwrap(model.actions.leaf(SermonScroll.leafUID(sermon.uid)))
        XCTAssertEqual(leaf.kind, "sermon")
        XCTAssertEqual(leaf.sessionUID, sermon.uid)
        let piece = try XCTUnwrap(model.actions.sermonPieces(sermon.uid).first)
        XCTAssertEqual(piece.sessionUID, sermon.uid)
        XCTAssertEqual(model.actions.sermonLastWritten(sermon)?.leaf, leaf.uid)
        XCTAssertEqual(model.actions.sermonStretches(sermon).flatMap(\.pages).count, 1, "the rest of the app reads it as a sermon's page")
    }

    /// Lane sermon-box-page: written only in the box, a sermon's page said "Nothing written yet".
    /// Sermon capture reads the box's pages, in the order begun, with what each shows; a page with
    /// nothing on it isn't one, and reading makes no leaf.
    func testTheSermonsPageFindsThePagesWrittenInTheBox() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.actions.sermonBoxPages(sermon).isEmpty)
        XCTAssertTrue(model.actions.fetch(WritingLeaf.self).isEmpty, "reading the pages made no leaf")
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 200)]), close: false), model.problem ?? "")
        let first = try XCTUnwrap(model.drawing?.pageUID)
        model.drawing = nil
        model.openSermonBox(sermon, newPage: true)
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(300, 900), stroke(120, 1400)]), close: false), model.problem ?? "")
        let second = try XCTUnwrap(model.drawing?.pageUID)
        XCTAssertNotEqual(first, second)
        let pages = model.actions.sermonBoxPages(sermon)
        XCTAssertEqual(pages.map(\.page), [first, second], "both pages, in the order begun")
        XCTAssertEqual(pages.map(\.leaf), [SermonScroll.leafUID(sermon.uid), SermonScroll.leafUID(sermon.uid)])
        // What each shows is where it was written (bounds, not a count).
        XCTAssertEqual(pages[0].data.strokes.count, 1)
        XCTAssertEqual(pages[0].data.strokes[0].points.first?.first ?? 0, 100, accuracy: 0.5)
        XCTAssertEqual(pages[1].data.strokes.map { $0.points.first?[1] ?? 0 }.sorted(), [900, 1400])
        XCTAssertTrue(model.actions.items(in: sermon).isEmpty, "they are the box's pages, not notes: the page lists them apart")
        XCTAssertEqual(pages.map(\.number), [1, 2], "numbered as the box's Pages menu numbers them")
    }

    /// True from keepLeafDrawing means in the store: another context, as a crash and relaunch would, reads it.
    func testASavedPageIsInTheStore() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 200)]), close: false), model.problem ?? "")
        let fresh = StudyActions(context: ModelContext(container))
        XCTAssertEqual(fresh.sermonPieces(sermon.uid).count, 1, "the page's save reached the store")
        let leaf = try XCTUnwrap(fresh.leaf(SermonScroll.leafUID(sermon.uid)))
        let written = try XCTUnwrap(model.drawing?.pageUID)
        XCTAssertEqual(fresh.leafElements(leaf, page: written).compactMap { WritingLeaves.bounds($0) }.count, 1)
    }

    /// A canvas not yet loaded reads empty. Nothing that moves or parks the box saves it.
    func testNoLoadedCanvasMeansNothingSavedAndTheBoxStays() throws {
        let sermon = try model.actions.startSermon(title: "Old", heldOn: model.today)
        try model.actions.writeSermonLeaf(sermon, drop: "start", anchor: nil, stroke: stroke(100, 200))
        try model.actions.saveWaiting()
        let leaf = try XCTUnwrap(model.actions.leaf(SermonScroll.leafUID(sermon.uid)))
        model.openSermonBox(sermon)
        let id = model.drawing?.id
        let pieces = model.actions.writingPieces(place: leaf.uid).count
        model.parkSermonBox(sermon.uid)
        XCTAssertEqual(model.drawing?.id, id, "not parked: its page isn't known to be saved")
        model.openSermonBox(sermon, newPage: true)
        XCTAssertEqual(model.drawing?.id, id, "not moved to a new page either")
        XCTAssertEqual(model.actions.writingPieces(place: leaf.uid).count, pieces)
        XCTAssertEqual(model.actions.writingChanges(place: leaf.uid).count, 0, "nothing removed")
    }

    /// Done closes the tab and stays in the sermon; a blank page leaves no leaf behind.
    func testDoneClosesTheTabAndStaysInTheSermon() throws {
        #if os(macOS)
        let sermon = try XCTUnwrap(model.startNewSermon())
        let tab = TabPage.sermonScroll(sermon.uid).id
        XCTAssertTrue(model.tiles.contains(tab))
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 200)]), close: true), model.problem ?? "")
        XCTAssertFalse(model.tiles.contains(tab))
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
        // Back to writing: the tab again, on that page.
        XCTAssertTrue(model.resumeSermonCapture(sermon))
        XCTAssertTrue(model.tiles.fronts.contains(tab))
        XCTAssertEqual(model.drawing?.initial?.strokes.count, 1)
        #endif
    }

    // MARK: Lane w1-launch-sermon: the tab it came from, and the passage beside

    /// End sermon went to the neighbouring tab (Clippings, in the audit): `tiles.close` brings forward the tab after
    /// it. It goes back to the tab the sermon's tab opened over.
    func testEndingReturnsToTheTabItCameFrom() throws {
        #if os(macOS)
        let tile = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible) ?? model.tiles.tiles.first)
        model.tiles.open(TabPage.clippings.id, in: tile.id)
        model.tiles.select(Tiles.Tab.bible)
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.bible)?.front, Tiles.Tab.bible)
        let sermon = try XCTUnwrap(model.startNewSermon())
        let tab = TabPage.sermonScroll(sermon.uid).id
        XCTAssertEqual(model.tiles.tile(holding: tab)?.id, tile.id, "opened over the Bible, in its tile")
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 200)]), close: true), model.problem ?? "")
        model.endSermon()
        XCTAssertFalse(model.tiles.contains(tab))
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.bible)?.front, Tiles.Tab.bible, "back on the Bible, not Clippings")
        XCTAssertEqual(model.actions.sermonPieces(sermon.uid).filter { !$0.elementList.isEmpty }.count, 1, "the page kept its stroke")
        #endif
    }

    func testTheBesidePassageFollowsTheBoxAndClearsOnEnd() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertNil(model.sermonBesidePassage(sermon.uid), "no main passage: the line asks for one")
        XCTAssertNil(model.keepStartPassage(sermon.uid, typed: "Example 1:1"))
        XCTAssertEqual(model.sermonBesidePassage(sermon.uid)?.passage.formatted, "Example 1:1")
        XCTAssertEqual(model.sermonBesidePassage(sermon.uid)?.fromBox, false)
        guard case .went = model.goWhileWriting("Example 1:3") else { return XCTFail("not a passage") }
        XCTAssertEqual(model.sermonBesidePassage(sermon.uid)?.passage.formatted, "Example 1:3", "turns to the passage gone to")
        XCTAssertEqual(model.sermonBesidePassage(sermon.uid)?.fromBox, true)
        model.sermonBesideBackToMain()
        XCTAssertEqual(model.sermonBesidePassage(sermon.uid)?.passage.formatted, "Example 1:1")
        _ = model.goWhileWriting("Example 1:3")
        model.drawing = nil
        model.endSermon()
        XCTAssertNil(model.sermonSession.beside, "cleared on End sermon")
    }

    /// A whole page moved with the lasso asks for four bodies a stroke (each stroke before and after, and each
    /// one's canvas form). On a page as full as his (1,700 strokes) each is worked out once and found after
    /// that. The first cache emptied itself whole at 5,000 bodies, midway through one put-down, and every body
    /// was worked out again: "if there are verses AND writings, they often freeze for a while before moving"
    /// (2026-11-21).
    func testAFullPagesBodiesAreWorkedOutOnce() {
        // On the page, and at eighths: a stroke's canvas form (rounded to tenths) is another stroke to keep.
        // Somewhere else on the page each run: the cache lasts as long as the test process does.
        let run = Double(Int.random(in: 0..<40_000)) * 0.125
        func stroke(_ k: Int, moved: Double) -> DrawingData.Stroke {
            let x = Double(k % 100) * 9 + 3.125, y = Double(k / 100) * 30 + 10.125 + moved + run
            return DrawingData.Stroke(tool: "pen", color: "ink", size: 2.5, points: [[x, y, 0.5], [x + 4.125, y + 2.75, 0.625]])
        }
        let page = (0..<1_700).map { stroke($0, moved: 0) } + (0..<1_700).map { stroke($0, moved: 7.25) }
        func ask() {
            for stroke in page {
                _ = WritingLeaves.canvasBody(WritingElement(id: "a", kind: "stroke", body: WritingBodies.stroke(stroke)))
            }
        }
        let before = WritingBodies.workedOut
        ask()
        let worked = WritingBodies.workedOut
        XCTAssertGreaterThanOrEqual(worked - before, 3 * page.count, "each stroke's body, its canvas form, and that form's own body")
        ask()
        XCTAssertEqual(WritingBodies.workedOut, worked, "bodies were worked out a second time")
    }

    /// The cache holds the fullest page the format allows, moved whole (four bodies a stroke), and what `forget`
    /// lets go is worked out again the same. Too small a cache works a big page out again at every save: a
    /// stroke added to a page of 5,000 froze it 0.7 s, and to one of 9,400 for 4 s (2026-11-21).
    func testTheCacheHoldsTheFullestPage() {
        XCTAssertGreaterThanOrEqual(WritingBodies.half, 4 * DrawingFormat.maxStrokes)
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 2.5, points: [[411.125, 77.25, 0.5], [415.25, 80, 0.625]])
        let body = WritingBodies.stroke(stroke)
        let worked = WritingBodies.workedOut
        XCTAssertEqual(WritingBodies.stroke(stroke), body)
        XCTAssertEqual(WritingBodies.workedOut, worked, "kept")
        WritingBodies.forget()
        XCTAssertEqual(WritingBodies.stroke(stroke), body, "the same body, worked out again")
        XCTAssertEqual(WritingBodies.workedOut, worked + 1)
    }

    /// The cache's halves: full, it lets go of what was asked for longest ago, never of everything.
    func testKeptBodiesNeverGoAllAtOnce() {
        var kept = KeptBodies<Int>(half: 3)
        for k in 0..<6 { kept.keep("b\(k)", for: k) }
        XCTAssertEqual(kept.count, 6)
        kept.keep("b6", for: 6)
        XCTAssertNil(kept.body(for: 0), "the older half went")
        XCTAssertEqual(kept.body(for: 5), "b5", "the newer half stayed")
        XCTAssertEqual(kept.body(for: 6), "b6")
        // Found in the older half, 5 is in the newer one now: it outlives the next turn-over.
        for k in 7..<9 { kept.keep("b\(k)", for: k) }
        XCTAssertEqual(kept.body(for: 5), "b5")
        XCTAssertLessThanOrEqual(kept.count, 6)
    }

    /// A body kept from an earlier save is the one encoding gives, for the same stroke and only that stroke.
    func testAKeptBodyIsWhatEncodingGives() {
        func stroke(_ x: Double) -> DrawingData.Stroke {
            DrawingData.Stroke(tool: "pen", color: "ink", size: 2.5, points: [[x, 10.25, 0.5], [x + 4.125, 12.75, 0.625]])
        }
        for x in [1.0, 2.0, 1.0] {
            let plain = WritingElement.make(stroke(x), kind: "stroke", id: "a").body
            XCTAssertEqual(WritingBodies.stroke(stroke(x)), plain)
            let element = WritingElement(id: "a", kind: "stroke", body: plain)
            XCTAssertEqual(WritingLeaves.canvasBody(element), WritingLeaves.uncachedCanvasBody(element))
        }
        // Equal by ==, so one slot: they must encode alike too.
        let zero = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[0, 1, 0.5]])
        let negative = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[-0.0, 1, 0.5]])
        XCTAssertEqual(WritingElement.make(negative, kind: "stroke").body, WritingElement.make(zero, kind: "stroke").body)
        XCTAssertEqual(WritingBodies.stroke(negative), WritingElement.make(negative, kind: "stroke").body)
        XCTAssertNotEqual(WritingBodies.stroke(stroke(1)), WritingBodies.stroke(stroke(2)))
        var dashed = stroke(1)
        dashed.dash = "dashed"
        XCTAssertNotEqual(WritingBodies.stroke(dashed), WritingBodies.stroke(stroke(1)))
        // Each element of a page has its own identity, whatever its body.
        let page = DrawingData(width: 1000, height: 1000, paper: "plain", strokes: [stroke(1), stroke(1)])
        let made = WritingLeaves.elements(page)
        XCTAssertEqual(made[0].body, made[1].body)
        XCTAssertNotEqual(made[0].id, made[1].id)
    }

    /// A sermon's box stays in the tab; another sermon opened meanwhile waits for it to finish.
    /// "I don't get why clicking write in sermon opens it in a new tab instead of taking that tab over."
    func testWriteOnTheSermonPageTakesTheNotesTabAndDoneGivesItBack() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        model.drawing = nil
        model.tiles.open(Tiles.Tab.study)
        let tile = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.study))
        let place = try XCTUnwrap(tile.tabs.firstIndex(of: Tiles.Tab.study))
        let tab = TabPage.sermonScroll(sermon.uid).id

        model.writeInSermonHere(sermon)
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid)
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.study), "the writing took the tab over")
        let now = try XCTUnwrap(model.tiles.tile(holding: tab))
        XCTAssertEqual(now.id, tile.id, "in that tile")
        XCTAssertEqual(now.tabs.firstIndex(of: tab), place, "and in that place")
        XCTAssertEqual(now.front, tab)

        model.drawing = nil
        XCTAssertFalse(model.tiles.contains(tab))
        let back = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.study))
        XCTAssertEqual(back.id, tile.id, "Done gives it back")
        XCTAssertEqual(back.tabs.firstIndex(of: Tiles.Tab.study), place)
        XCTAssertEqual(back.front, Tiles.Tab.study)
    }

    /// Notes' tile is narrower than the box: it's made room for, not folded into the Bible's, and gets its size back.
    func testTakingANarrowNotesTabMakesRoomAndGivesItBack() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        model.drawing = nil
        model.tilesRoom = CGSize(width: 1366, height: 1000)
        model.tiles.root = .split(.columns, [.leaf(Tiles.Tile(tabs: [Tiles.Tab.bible], front: Tiles.Tab.bible)),
                                             .leaf(Tiles.Tile(tabs: [Tiles.Tab.study], front: Tiles.Tab.study))], [0.7, 0.3])
        let before = model.tiles.allShares
        XCTAssertEqual(before, [[0.7, 0.3]])
        let tab = TabPage.sermonScroll(sermon.uid).id

        model.writeInSermonHere(sermon)
        let shown = model.tiles.shown(in: model.tilesRoom)
        XCTAssertEqual(shown.tiles.count, 2, "the tile didn't fold into the Bible's")
        XCTAssertTrue(shown.fronts.contains(tab))
        XCTAssertGreaterThan(model.tiles.allShares[0][1] * 1366, Double(Tiles.sermonMinWidth) - 1)

        model.drawing = nil
        XCTAssertEqual(model.tiles.allShares, before, "and the tiles are as they were")
        XCTAssertTrue(model.tiles.contains(Tiles.Tab.study))
    }

    /// A divider he moved while writing stays where he put it.
    func testAMovedDividerIsNotPutBack() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        model.drawing = nil
        model.tilesRoom = CGSize(width: 1366, height: 1000)
        model.tiles.root = .split(.columns, [.leaf(Tiles.Tile(tabs: [Tiles.Tab.bible], front: Tiles.Tab.bible)),
                                             .leaf(Tiles.Tile(tabs: [Tiles.Tab.study], front: Tiles.Tab.study))], [0.7, 0.3])
        model.writeInSermonHere(sermon)
        model.tiles.restoreShares([[0.5, 0.5]])
        model.drawing = nil
        XCTAssertEqual(model.tiles.allShares, [[0.5, 0.5]])
    }

    /// A sermon's first page: its first save reads no other page of the leaf, and every later save still sees its space.
    func testAFirstSaveAndAGrownPageKeepTheirGeometry() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 200)], height: 3000), close: false), model.problem ?? "")
        let leaf = try XCTUnwrap(model.actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let pageUID = try XCTUnwrap(model.drawing?.pageUID)
        XCTAssertEqual(model.actions.leafPageGeometries(leaf)[pageUID]?.height, 3000, "the first save keeps the page's space")
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 200), stroke(100, 300)], height: 3600), close: false), model.problem ?? "")
        XCTAssertEqual(model.actions.leafPageGeometries(leaf)[pageUID]?.height, 3600)
        XCTAssertEqual(try XCTUnwrap(model.actions.leafPages(leaf).first { $0.0 == pageUID }).1.strokes.count, 2)
    }

    /// The Sermon button's tab isn't Notes': it closes as ever, and a Notes tab he had stays.
    func testTheSermonButtonLeavesTheNotesTabAlone() throws {
        model.tiles.open(Tiles.Tab.study)
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.tiles.contains(Tiles.Tab.study))
        model.drawing = nil
        XCTAssertFalse(model.tiles.contains(TabPage.sermonScroll(sermon.uid).id))
        XCTAssertTrue(model.tiles.contains(Tiles.Tab.study))
    }

    /// A parked tab's ×: nothing to save, and the tab it took still comes back.
    func testClosingAParkedTabGivesTheNotesTabBack() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        model.drawing = nil
        model.tiles.open(Tiles.Tab.study)
        model.writeInSermonHere(sermon)
        model.sermonBoxKeepsTab = true
        model.drawing = nil
        model.sermonBoxKeepsTab = false
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.study))
        model.close(.page(.sermonScroll(sermon.uid)))
        XCTAssertTrue(model.tiles.contains(Tiles.Tab.study))
        XCTAssertFalse(model.tiles.contains(TabPage.sermonScroll(sermon.uid).id))
    }

    /// "I don't get why the top name of the tab is Notes for the sermon bar."
    func testTheNotesTabIsNamedForTheSermonItShows() throws {
        XCTAssertEqual(model.title(of: ReaderTab.study), "Notes")
        let sermon = try XCTUnwrap(model.startNewSermon())
        model.drawing = nil
        XCTAssertNil(model.editing)
        XCTAssertEqual(model.title(of: ReaderTab.study), sermon.displayTitle)
        model.tiles.open(TabPage.sermonScroll(sermon.uid).id)
        XCTAssertEqual(model.title(of: ReaderTab.study), sermon.displayTitle + " · Page", "never two tabs of one name")
        model.tiles.close(TabPage.sermonScroll(sermon.uid).id)
        model.closeSermon()
        XCTAssertEqual(model.title(of: ReaderTab.study), "Notes")
    }

    func testASecondSermonWaitsForTheOpenBox() throws {
        let first = try XCTUnwrap(model.startNewSermon())
        let second = try model.actions.startSermon(title: "Second", heldOn: model.today)
        model.openSermonBox(second)
        XCTAssertEqual(model.drawing?.sermonUID, first.uid)
        XCTAssertTrue(model.sermonOpenWaiting)
        model.drawing = nil
        model.openQueuedSermonBox()
        XCTAssertEqual(model.drawing?.sermonUID, second.uid)
        XCTAssertFalse(model.sermonOpenWaiting)
    }

    /// A note's page is still the box beside the app: only a sermon's has `sermonUID`.
    func testANotesPageIsNoSermonBox() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let note = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: "A note")
        model.open(note)
        model.openNoteLeaf(note)
        XCTAssertNotNil(model.drawing)
        XCTAssertNil(model.drawing?.sermonUID)
        XCTAssertNil(model.sermonBoxInTab)
    }

    func testEndingTheBoxLeavesNoStrayNoteAndNoOpenEditor() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 200)]), close: true), model.problem ?? "")
        XCTAssertNil(model.drawing)
        XCTAssertNil(model.editing, "an empty sermon page isn't left open to take typed words")
        XCTAssertTrue(model.actions.items(in: sermon).isEmpty, "no note, no sermon entry")
        XCTAssertTrue(model.actions.fetch(Note.self).isEmpty)
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid, "Done keeps him in the sermon; End sermon ends it")
    }

    func testAPlaceIsALeafAndAPage() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let a = try StudyActions.anchor(in: chapter, start: 1, end: 1)
        let verse = try model.actions.sermonLeaf(sermon, anchor: a)
        model.drawing = nil
        // The same page uid on two leaves: only the leaf says which writing it is.
        model.openSermonBox(sermon, leaf: verse.uid, page: "start")
        XCTAssertEqual(model.drawing?.leafUID, verse.uid)
        XCTAssertEqual(model.drawing?.pageUID, "start")
    }

    // MARK: A save leaves old writing alone

    func testASaveLeavesEveryOldPieceWhereItWas() throws {
        let sermon = try model.actions.startSermon(title: "Old", heldOn: model.today)
        let leaf = try model.actions.sermonLeaf(sermon)
        // As the scroll wrote it, one stroke at a time, then a kept-aside-wide page.
        try model.actions.writeSermonLeaf(sermon, drop: "start", anchor: nil, stroke: stroke(100, 200))
        try model.actions.writeSermonLeaf(sermon, drop: "start", anchor: nil, stroke: stroke(300, 900))
        try model.actions.saveWaiting()
        let before = bounds(leaf, "start")
        let piecesBefore = model.actions.writingPieces(place: leaf.uid).map(\.uid)
        let changesBefore = model.actions.writingChanges(place: leaf.uid).count

        model.openSermonBox(sermon)
        let request = try XCTUnwrap(model.drawing)
        XCTAssertEqual(request.leafUID, leaf.uid)
        XCTAssertEqual(request.pageUID, "start", "the page last written in")
        var data = try XCTUnwrap(request.initial)
        data.strokes.append(stroke(500, 1500))
        XCTAssertTrue(model.keepLeafDrawing(data, close: false), model.problem ?? "")

        XCTAssertEqual(model.actions.writingChanges(place: leaf.uid).count, changesBefore, "nothing removed")
        let pieces = model.actions.writingPieces(place: leaf.uid).map(\.uid)
        XCTAssertEqual(Set(piecesBefore).subtracting(pieces), [], "no old piece gone")
        XCTAssertEqual(pieces.count, piecesBefore.count + 1, "one new piece")
        let after = bounds(leaf, "start")
        XCTAssertEqual(after.count, before.count + 1, "exactly one new element")
        for rect in before { XCTAssertTrue(after.contains(rect), "old writing stays where it was: \(rect)") }
    }

    // MARK: Writing waiting from the scroll

    func testWaitingScrollWritingIsWrittenWithNoScrollOnScreen() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-box-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sermon = try model.actions.startSermon(title: "Waiting", heldOn: model.today)
        let input = model.sermonScrollInput
        input.model = model
        input.session = sermon.uid
        input.recover(in: folder)
        input.pending = [SermonScrollStroke(session: sermon.uid, page: "start", anchor: nil, words: false, stroke: stroke(100, 200))]
        XCTAssertTrue(input.hasUnsaved(session: sermon.uid))
        XCTAssertTrue(input.setAside(session: sermon.uid))
        XCTAssertEqual(input.waitingSessions, [sermon.uid], "kept in the copy")
        input.session = ""

        for session in input.waitingSessions {
            input.session = session
            input.recover(in: folder)
            XCTAssertTrue(input.flush(), input.problem ?? "")
        }
        XCTAssertEqual(model.actions.sermonPieces(sermon.uid).count, 1, "written, with no scroll view in sight")
        XCTAssertEqual(input.waitingSessions, [])
    }

    // MARK: The branch review's findings

    /// A continuation page's writing has arrived and the page it continues hasn't: a blank canvas
    /// saved over it would read as all of it erased.
    func testAPageStillArrivingIsNotOpenedBlank() throws {
        let sermon = try model.actions.startSermon(title: "Arriving", heldOn: model.today)
        let leaf = try model.actions.sermonLeaf(sermon)
        var geometry = WritingLeaves.Geometry(DrawingData(height: 1000, paper: "plain", strokes: []))
        geometry.continuationOf = "a-parent-not-here-yet"
        let piece = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                                 elements: [WritingElement.make(stroke(100, 200), kind: "stroke")], device: model.actions.device)
        piece.sessionUID = sermon.uid; piece.pageUID = "child"; piece.pageGeometryJSON = geometry.json
        model.context.insert(piece); try model.context.save()
        let elements = model.actions.leafElements(leaf, page: "child")
        XCTAssertFalse(elements.isEmpty, "the test's premise")
        XCTAssertFalse(model.actions.leafPages(leaf).contains { $0.0 == "child" }, "the test's premise: its page isn't listed yet")
        // Clear the page cache so openSermonBox exercises its single-page path directly with no cached leafPages.
        LeafMigrationCache.of(model.context).pages.removeAll()
        XCTAssertNil(model.actions.leafPage(leaf, page: "child"))
        XCTAssertFalse(model.actions.leafHasPage(leaf, page: "child"))
        model.openSermonBox(sermon, leaf: leaf.uid, page: "child")
        XCTAssertNil(model.drawing, "not opened blank over its writing")
        XCTAssertNotNil(model.problem)
        XCTAssertTrue(model.actions.writingChanges(place: leaf.uid).isEmpty)
    }

    func testAnotherWindowsCopyGoesOnlyWhenItsWritingIsKept() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-box-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sermon = try model.actions.startSermon(title: "Two windows", heldOn: model.today)
        let other = """
        {"strokes":[{"uid":"a","session":"\(sermon.uid)","page":"start","words":false,"erasing":false,"stroke":\(String(decoding: try JSONEncoder().encode(stroke(100, 200)), as: UTF8.self))}]}
        """
        let otherURL = folder.appending(path: "SermonScroll-1.json")
        try Data(other.utf8).write(to: otherURL)
        // This window's copy can't be read: it's kept for a build that can, so nothing can be added to it.
        try Data("not json".utf8).write(to: folder.appending(path: "SermonScroll-\(model.slot).json"))
        let input = model.sermonScrollInput
        input.model = model
        input.takeUpOtherWindows(in: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: otherURL.path), "never removed when its writing is in no file")
        XCTAssertEqual(input.waitingSessions, [])
    }

    func testAnotherWindowsCopyIsTakenUpAndWritten() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-box-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sermon = try model.actions.startSermon(title: "Two windows", heldOn: model.today)
        let other = """
        {"strokes":[{"uid":"a","session":"\(sermon.uid)","page":"start","words":false,"erasing":false,"stroke":\(String(decoding: try JSONEncoder().encode(stroke(100, 200)), as: UTF8.self))}]}
        """
        let otherURL = folder.appending(path: "SermonScroll-1.json")
        try Data(other.utf8).write(to: otherURL)
        let input = model.sermonScrollInput
        input.model = model
        input.takeUpOtherWindows(in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: otherURL.path))
        XCTAssertEqual(input.waitingSessions, [sermon.uid])
        input.session = sermon.uid
        input.recover(in: folder)
        XCTAssertTrue(input.flush(), input.problem ?? "")
        XCTAssertEqual(model.actions.sermonPieces(sermon.uid).count, 1)
    }

    func testAGeometryOnlyPieceIsNotThePageLastWritten() throws {
        let sermon = try model.actions.startSermon(title: "Read back", heldOn: model.today)
        let leaf = try model.actions.sermonLeaf(sermon)
        try model.actions.writeSermonLeaf(sermon, drop: "start", anchor: nil, stroke: stroke(100, 20))
        try model.actions.saveWaiting()
        let written = model.actions.sermonLastWrittenAt(sermon)
        let empty = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000", elements: [], device: model.actions.device)
        empty.sessionUID = sermon.uid; empty.pageUID = "other"; empty.createdAt = Date.now.addingTimeInterval(60)
        model.context.insert(empty); try model.context.save()
        XCTAssertEqual(model.actions.sermonLastWritten(sermon)?.page, "start")
        XCTAssertEqual(model.actions.sermonLastWrittenAt(sermon), written)
    }

    /// At a sermon's narrowest tile the head keeps Done and its menu with End sermon (480, `sermonTitleRow`; lane
    /// w1-launch-sermon moved End sermon there), and the strip holds
    /// the Bible's tab whole beside the sermon's: at 420 it scrolled, and showed a sliver of the Bible's.
    func testASermonsNarrowestTileKeepsEndSermonAndTheBiblesTab() {
        let tab = TabPage.sermonScroll("s").id
        let width = Tiles.minWidth(front: tab)
        XCTAssertGreaterThanOrEqual(width, 480)
        // The iPad's strip with the sidebar hidden: lead 122, insets 12, tail 105 (+ and Hide Other Tiles), front 168, gap 3, tab 112.
        XCTAssertGreaterThanOrEqual(width, 122 + 12 + 105 + 168 + 3 + 112)
        // This run's own platform, through the strip's own arithmetic.
        let strip = StripRoom(width: width, lead: 122, tabs: [Tiles.Tab.bible, tab], front: tab, controls: 2, sign: true)
        XCTAssertFalse(strip.scrolls)
    }

    // MARK: Lane tall-pages: every page stored before it reads, joins and saves as it did

    /// A page as his study holds them: full (6,000), with a stroke that crossed the join, so its
    /// part ends at y 6000 and is drawn 10 units past it (a size-20 marker), and one continuation.
    /// With the tallest page at 24,000 it still reads exactly 6,000 tall, its continuation is laid
    /// out where it was, and opening it in the box and saving one stroke at y 100 writes no geometry:
    /// read by its ink's outline it was 6,010, the box opened 6,010 tall and every save stored that.
    func testAFullPageWithAContinuationReadsJoinsAndSavesAsItDid() throws {
        for sermonPage in [false, true] {
            let sermon = sermonPage ? try model.actions.startSermon(title: "Full", heldOn: model.today) : nil
            let leaf = try sermon.map { try model.actions.sermonLeaf($0) }
                ?? model.actions.addLeaf(StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2))
            try model.actions.writeLeaf(leaf, page: "full", baseline: [], drawing: page([stroke(100, 300)], height: 6000))
            let crossing = DrawingData.Stroke(tool: "marker", color: "gold", size: 20, points: [[300, 5900, 0.5], [320, 6100, 0.5]])
            let op = StrokeOp(target: .leaf(uid: leaf.uid, page: "full"), change: .add([crossing]), lineEms: 1.5)
            model.strokeOps.add(op); model.strokeOps.drain()
            XCTAssertEqual(model.strokeOps.state(of: op.id), .committed)
            func read() throws -> (parent: DrawingData, child: (String, DrawingData)) {
                let pages = model.actions.leafPages(leaf)
                XCTAssertEqual(pages.count, 2)
                return (try XCTUnwrap(pages.first { $0.0 == "full" }?.1), try XCTUnwrap(pages.first { $0.0 != "full" }))
            }
            let before = try read()
            XCTAssertEqual(before.parent.strokes.last?.points.last?[1], 6000, "the parent's part ends on the join")
            XCTAssertEqual(WritingLeaves.bounds(before.parent)?.maxY, 6010, "and is drawn past it")
            XCTAssertEqual(before.parent.height, 6000, "the page reads 6,000 tall, as it always has")
            XCTAssertFalse(WritingLeaves.isTall(before.parent))
            XCTAssertEqual(before.child.1.strokes.first?.points.map { $0[1] }, [0, 100])
            XCTAssertEqual(model.actions.leafPageGeometries(leaf)[before.child.0]?.continuationOf, "full")
            XCTAssertEqual(LeafContinuation.join(height: before.parent.height), 6000, "its continuation is laid out at 6,000")
            XCTAssertEqual(LeafContinuation.reach(height: before.parent.height, continues: true), 6000, "and the next overflow splits there")
            func offset() throws -> Double? {
                guard !sermonPage else { return nil }  // a plain leaf's pages are rooms on the chapter's page
                let blocks = model.leafBlocks(book: "Example", chapter: 1).filter { $0.leafUID == leaf.uid }
                XCTAssertEqual(blocks.map(\.leafJoin), [6000, 6000])
                let offsets = PageWritings.roomOffsets(blocks, lineEms: 1.5, textWidthEms: 32.5)
                return try XCTUnwrap(offsets[blocks[1].uid]) - XCTUnwrap(offsets[blocks[0].uid])
            }
            let offsetBefore = try offset()
            // 32.5 ems across 1,000 units; a line for the leaf's heading above its first page.
            if let offsetBefore { XCTAssertEqual(offsetBefore, 1.5 + 6000 * 32.5 / 1000, accuracy: 0.001) }
            // Opened in the box, one stroke at y 100, saved.
            if let sermon { model.openSermonBox(sermon, leaf: leaf.uid, page: "full") } else { model.openLeaf(leaf, page: "full") }
            var data = try XCTUnwrap(model.drawing?.initial, model.problem ?? "the box didn't open")
            XCTAssertEqual(model.drawing?.pageUID, "full")
            XCTAssertEqual(data.height, 6000, "the box opens it 6,000 tall")
            let had = Set(model.actions.writingPieces(place: leaf.uid).map(\.uid))
            data.strokes.append(stroke(100, 100))
            XCTAssertTrue(model.keepLeafDrawing(data, close: true), model.problem ?? "")
            let made = model.actions.writingPieces(place: leaf.uid).filter { !had.contains($0.uid) }
            XCTAssertEqual(made.count, 1)
            XCTAssertEqual(made.flatMap(\.elementList).count, 1, "the one new stroke")
            XCTAssertEqual(made.compactMap(\.pageGeometryJSON), [], "and no new size for the page")
            XCTAssertEqual(model.actions.leafPageGeometries(leaf)["full"]?.height, 6000)
            let after = try read()
            XCTAssertEqual(after.parent.height, 6000)
            XCTAssertEqual(after.child.1, before.child.1, "the continuation is as it was")
            XCTAssertEqual(try offset(), offsetBefore, "and where it was")
        }
    }
}
