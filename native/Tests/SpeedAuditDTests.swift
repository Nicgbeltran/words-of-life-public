import PencilKit
import SwiftData
import XCTest

/// Lane speed-audit, part D (2026-11-05): what the iPad's Pencil feels on a sermon page of 400 strokes.
/// Each test counts the work a button did (ReaderWork's debug counters) and fails on the old code, and
/// checks that what's kept is what the old code kept: the same bytes, the same strokes where they were.
@MainActor final class SpeedAuditDTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-d-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func stroke(_ x: Double, _ y: Double) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[x, y, 0.5], [x + 40, y + 10, 0.7], [x + 60, y + 4, 0.6]])
    }

    /// A page as full as his fullest sermon's (442 strokes on 2026-11-05).
    private func page(_ count: Int, height: Int = 3000) -> DrawingData {
        DrawingData(height: height, paper: "plain", strokes: (0..<count).map { i in stroke(20 + Double(i % 20) * 45, 40 + Double(i / 20) * 60) })
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }

    // MARK: Fix 1: a page's strokes are interpolated once, however often the page is read

    /// Every read of the page (the save at each pause, a lasso drop, Undo, Add room) converted every
    /// PencilKit stroke written this session again. Now each is converted once per conversion, and what
    /// a read gives is what a plain conversion gives.
    func testAPagesStrokesAreInterpolatedOncePerConversion() throws {
        let data = page(400)
        let drawing = PencilConversion.pencilKit(data, width: DrawingFormat.width)
        let loaded = PencilConversion.LoadedStrokes()
        let plain = PencilConversion.strokes(drawing, width: DrawingFormat.width, height: data.height, pageWidth: data.width)
        // The global counter also counts the plain conversions this test compares against, so each memo
        // read is measured on its own: the count just before it against the count just after.
        func interpolated(_ read: () -> [DrawingData.Stroke]) -> (strokes: [DrawingData.Stroke], interpolated: Int) {
            let before = count("strokesInterpolated")
            let made = read()
            return (made, count("strokesInterpolated") - before)
        }
        let first = interpolated { loaded.strokes(drawing, width: DrawingFormat.width, height: data.height, pageWidth: data.width) }
        XCTAssertEqual(first.interpolated, 400, "the first read converts every stroke")
        let second = interpolated { loaded.strokes(drawing, width: DrawingFormat.width, height: data.height, pageWidth: data.width) }
        XCTAssertEqual(second.interpolated, 0, "the second read converts none (the old code: 400 again)")
        XCTAssertEqual(first.strokes, plain, "a read gives exactly what converting gives")
        XCTAssertEqual(second.strokes, first.strokes)
        XCTAssertEqual(first.strokes.count, 400)
        // The ink is where the conversion puts it (its own round trip reads a PencilKit stroke's spline a
        // little short of its control points, about 2.5 units at a stroke's start: the same for a read and
        // for a plain conversion, which `first == plain` holds to), each stroke's box to a tenth of a unit.
        for (made, converted) in zip(first.strokes, plain) {
            XCTAssertEqual(made.points.map { $0[0] }.min() ?? -1, converted.points.map { $0[0] }.min() ?? -2, accuracy: 0.05)
            XCTAssertEqual(made.points.map { $0[1] }.max() ?? -1, converted.points.map { $0[1] }.max() ?? -2, accuracy: 0.05)
            XCTAssertEqual(made.size, converted.size, accuracy: 0.05)
        }
        // And near where it was drawn: a stroke's box within 3 units of the points it was made from.
        for (made, drawn) in zip(first.strokes, data.strokes) {
            XCTAssertEqual(made.points.map { $0[0] }.min() ?? -1, drawn.points.map { $0[0] }.min() ?? -2, accuracy: 3)
            XCTAssertEqual(made.points.map { $0[1] }.max() ?? -1, drawn.points.map { $0[1] }.max() ?? -2, accuracy: 3)
            XCTAssertEqual(made.size, drawn.size, accuracy: 0.5)
        }
        // One more stroke written: only it is converted; the others are as they were.
        let added = PencilConversion.pencilKit(DrawingData(height: data.height, paper: "plain", strokes: [stroke(500, 2500)]), width: DrawingFormat.width).strokes
        let grown = PKDrawing(strokes: drawing.strokes + added)
        let third = interpolated { loaded.strokes(grown, width: DrawingFormat.width, height: data.height, pageWidth: data.width) }
        XCTAssertEqual(third.interpolated, 1, "only the new stroke is converted (the old code: 401)")
        XCTAssertEqual(third.strokes.count, 401)
        XCTAssertEqual(Array(third.strokes.prefix(400)), first.strokes)
        XCTAssertEqual(third.strokes, PencilConversion.strokes(grown, width: DrawingFormat.width, height: data.height, pageWidth: data.width))
        // Another conversion (the lasso's, unclamped) is its own, never served from the page's: worked out again, then kept.
        let unclamped = interpolated { loaded.strokes(grown, width: DrawingFormat.width, height: data.height, pageWidth: data.width, clampingToPage: false) }
        XCTAssertEqual(unclamped.interpolated, 401)
        XCTAssertEqual(unclamped.strokes, PencilConversion.strokes(grown, width: DrawingFormat.width, height: data.height, pageWidth: data.width, clampingToPage: false))
        let unclampedAgain = interpolated { loaded.strokes(grown, width: DrawingFormat.width, height: data.height, pageWidth: data.width, clampingToPage: false) }
        XCTAssertEqual(unclampedAgain.interpolated, 0, "and then kept too")
        XCTAssertEqual(unclampedAgain.strokes, unclamped.strokes)
        // A stroke the lasso moved (its transform) is converted again; the rest aren't.
        var moved = grown.strokes
        moved[3].transform = CGAffineTransform(translationX: 10, y: 20)
        let fourth = interpolated { loaded.strokes(PKDrawing(strokes: moved), width: DrawingFormat.width, height: data.height, pageWidth: data.width) }
        XCTAssertEqual(fourth.interpolated, 1)
        XCTAssertEqual(fourth.strokes, PencilConversion.strokes(PKDrawing(strokes: moved), width: DrawingFormat.width, height: data.height, pageWidth: data.width))
        XCTAssertEqual(fourth.strokes[3].points.map { $0[0] }.min() ?? -1, (plain[3].points.map { $0[0] }.min() ?? -2) + 10, accuracy: 0.05, "moved by its transform")
        // Loaded strokes keep their exact persisted bodies, as before, under any conversion.
        let kept = PencilConversion.LoadedStrokes(data.strokes, shown: drawing)
        let persisted = interpolated { kept.strokes(drawing, width: DrawingFormat.width, height: data.height, pageWidth: data.width, clampingToPage: false) }
        XCTAssertEqual(persisted.strokes, data.strokes)
        XCTAssertEqual(persisted.interpolated, 0)
    }

    /// Past the memo's cap only the strokes learned this session go: a loaded stroke's exact persisted
    /// body stays. The old code forgot them with the session's, so after a long sermon's growths every
    /// loaded stroke was read from its spline (2.5 units short), looked changed, and the next save
    /// removed them all and wrote them again shifted (data-safety review, round 2).
    func testTheMemosCapKeepsTheLoadedStrokesExactBodies() throws {
        let data = page(442)
        let drawing = PencilConversion.pencilKit(data, width: DrawingFormat.width)
        let kept = PencilConversion.LoadedStrokes(data.strokes, shown: drawing)
        // A session past the cap: 20,000 strokes learned in one read.
        let session = PencilConversion.pencilKit(page(20_000), width: DrawingFormat.width).strokes
        _ = kept.strokes(PKDrawing(strokes: drawing.strokes + session), width: DrawingFormat.width, height: data.height, pageWidth: data.width, clampingToPage: false)
        let before = count("strokesInterpolated")
        let read = kept.strokes(drawing, width: DrawingFormat.width, height: data.height, pageWidth: data.width, clampingToPage: false)
        XCTAssertEqual(count("strokesInterpolated") - before, 0, "the loaded strokes are still remembered past the cap (the old code: all 442 read again)")
        XCTAssertEqual(read, data.strokes, "their persisted bodies, exact")
    }

    // MARK: Fix 1: a leaf's save fetches the leaf's rows once

    /// `writeLeaf` fetched the leaf's pieces three times (its geometries, whether the page was touched, the
    /// pieces to match) and more through `leafPages`; once now, and the piece it keeps is the same.
    func testALeafsSaveFetchesItsRowsOnce() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.keepLeafDrawing(page(50), close: false), model.problem ?? "")
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let pageUID = try XCTUnwrap(model.drawing?.pageUID)
        let baseline = try XCTUnwrap(model.drawing?.leafBaseline)
        XCTAssertEqual(baseline.count, 50)
        var next = page(50)
        next.strokes.append(stroke(500, 2500))
        let piecesBefore = actions.writingPieces(place: leaf.uid).count
        let before = count("placePieceFetches")
        let kept = try actions.writeLeaf(leaf, page: pageUID, baseline: baseline, drawing: next)
        XCTAssertEqual(count("placePieceFetches") - before, 1, "the leaf's rows read once for the save (the old code: three times and more)")
        // The piece kept: the one new stroke, checked, under a fresh id; the 50 old ones under their ids and bodies.
        XCTAssertEqual(kept.count, 51)
        XCTAssertEqual(Array(kept.prefix(50)), baseline, "untouched strokes keep their identity and bodies")
        let pieces = actions.writingPieces(place: leaf.uid)
        XCTAssertEqual(pieces.count, piecesBefore + 1)
        let made = try XCTUnwrap(pieces.max { $0.createdAt < $1.createdAt })
        let checked = WritingLeaves.elements(try DrawingFormat.checked(next))
        XCTAssertEqual(made.elementList.map(\.body), [checked[50].body], "the new stroke's bytes are the checked stroke's")
        XCTAssertEqual(made.elementList.map(\.id), [kept[50].id])
        XCTAssertEqual(actions.leafElements(leaf, page: pageUID).count, 51)
        let box = try XCTUnwrap(WritingLeaves.bounds(made.elementList[0]))
        XCTAssertEqual(box.minX, 500 - 4, accuracy: 0.11); XCTAssertEqual(box.maxY, 2510 + 4, accuracy: 0.11)
    }

    // MARK: Fix 3: a leaf's own save patches the study's writing caches instead of dropping them

    /// After each save of a sermon page the next page turn, Done or End sermon replayed every change row
    /// in the study and rebuilt the index (about 11,000 rows on his). A save of this leaf's own new rows
    /// now patches the caches, and what they then give is what a rebuild gives.
    func testASermonPagesSaveKeepsTheStudysWritingCaches() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertTrue(model.keepLeafDrawing(page(50), close: false), model.problem ?? "")
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let pageUID = try XCTUnwrap(model.drawing?.pageUID)
        let cache = LeafMigrationCache.of(container.mainContext)
        // Primed: the leaf read as a page turn reads it.
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes.count, 50)
        func snapshot() -> (fetched: Int, built: Int, patched: Int) { (count("writingChangesFetched"), count("leafIndexBuilt"), count("leafCachePatched")) }
        var was = snapshot()
        var next = try XCTUnwrap(model.drawing?.initial)
        next.strokes.append(stroke(500, 2500))
        XCTAssertTrue(model.keepLeafDrawing(next, close: false), model.problem ?? "")
        XCTAssertEqual(count("leafCachePatched"), was.patched + 1, "the save was announced and the caches patched")
        let pages = actions.leafPages(leaf), shown = actions.leafElements(leaf)
        XCTAssertEqual(pages.first?.1.strokes.count, 51)
        XCTAssertEqual(count("writingChangesFetched"), was.fetched, "no replay of every change row (the old code dropped them all)")
        XCTAssertEqual(count("leafIndexBuilt"), was.built, "the index wasn't built again")
        // The patched caches give what a rebuild gives.
        cache.dropForTests()
        XCTAssertEqual(actions.leafElements(leaf), shown)
        XCTAssertEqual(actions.leafPages(leaf).map(\.0), pages.map(\.0))
        XCTAssertEqual(actions.leafPages(leaf).map(\.1), pages.map(\.1))
        XCTAssertEqual(count("leafIndexBuilt"), was.built + 1)
        // An erase (a removal) is patched too, and still equals a rebuild.
        was = snapshot()
        var erased = next
        erased.strokes.remove(at: 10)
        XCTAssertTrue(model.keepLeafDrawing(erased, close: false), model.problem ?? "")
        XCTAssertEqual(count("leafCachePatched"), was.patched + 1)
        let afterErase = actions.leafElements(leaf, page: pageUID)
        XCTAssertEqual(afterErase.count, 50)
        XCTAssertEqual(count("writingChangesFetched"), was.fetched)
        XCTAssertEqual(count("leafIndexBuilt"), was.built)
        cache.dropForTests()
        XCTAssertEqual(actions.leafElements(leaf, page: pageUID), afterErase)
        XCTAssertFalse(actions.leafElements(leaf, page: pageUID).contains { WritingLeaves.bounds($0)?.minY ?? 0 > 2000 && WritingLeaves.bounds($0)?.minX ?? 0 < 100 }, "nothing erased comes back")
        // A typed note's save keeps them (lane speed-audit-2); trashing it drops them: the index is built again at the next read.
        was = snapshot()
        let anchor = try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 2, end: 2)
        let note = try actions.newNote(anchor, body: "A note")
        _ = actions.leafElements(leaf)
        XCTAssertEqual(count("leafIndexBuilt"), was.built, "a typed note's save keeps the index")
        model.trash(note.uid)
        _ = actions.leafElements(leaf)
        XCTAssertEqual(count("leafIndexBuilt"), was.built + 1, "a trashed note isn't this leaf's own: dropped as before")
    }

    /// A save carrying a restore (an erase taken back) is patched like any other, but a restore can
    /// change what another leaf shows (a standing erase hides a legacy copy of the same stroke in another
    /// note, and taking it back shows the copy again), so with one every leaf's shown elements go, as
    /// with a removal (data-safety review, round 2).
    func testARestoreDropsEveryLeafsShownElements() throws {
        let cache = LeafMigrationCache.of(container.mainContext)
        let a = try actions.startSermon(), leafA = try actions.sermonLeaf(a), history = LeafWritingHistory()
        let full = page(3)
        let kept1 = try actions.writeLeaf(leafA, page: "start", baseline: [], drawing: full, history: history)
        history.saved(kept1)
        let beforeErase = history.capture(full, baseline: kept1)
        var erased = full
        erased.strokes.remove(at: 1)
        let kept2 = try actions.writeLeaf(leafA, page: "start", baseline: kept1, drawing: erased, history: history)
        history.saved(kept2)
        XCTAssertEqual(kept2.count, 2)
        // Another leaf, read and kept.
        let b = try actions.startSermon(), leafB = try actions.sermonLeaf(b)
        _ = try actions.writeLeaf(leafB, page: "start", baseline: [], drawing: page(2))
        let shownB = actions.leafElements(leafB)
        XCTAssertEqual(shownB.count, 2)
        XCTAssertNotNil(cache.shown[leafB.uid], "B's shown elements are kept")
        // Undo in A: the erase taken back, a restore written and the save patched.
        history.recover(beforeErase)
        let patched = count("leafCachePatched")
        let kept3 = try actions.writeLeaf(leafA, page: "start", baseline: kept2, drawing: full, history: history)
        history.saved(kept3)
        XCTAssertTrue(actions.writingChanges(place: leafA.uid).contains(where: \.isRestore), "the erase was taken back by a restore")
        XCTAssertEqual(count("leafCachePatched"), patched + 1, "the save was still patched, not dropped")
        XCTAssertNil(cache.shown[leafB.uid], "every leaf's shown elements went with the restore (the old code kept B's)")
        XCTAssertEqual(Set(actions.leafElements(leafA).map(\.id)), Set(kept1.map(\.id)), "the restored stroke shows again under its own id")
        XCTAssertEqual(actions.leafElements(leafB), shownB)
        // A plain addition in A leaves B's kept elements alone.
        var more = full
        more.strokes.append(stroke(600, 2600))
        _ = try actions.writeLeaf(leafA, page: "start", baseline: kept3, drawing: more, history: history)
        XCTAssertNotNil(cache.shown[leafB.uid])
    }

    // MARK: Fix 8: a Pencil stroke in a room or margin reads its place once

    /// Per stroke the op queue read the place's writing as drawn three times (to work the op out, to check
    /// the record still held it, and for the eraser's `seen`), each time fetching its rows and decoding
    /// every element. Now a place's drawn writing is kept until its record moves on.
    func testAPencilStrokeReadsItsPlaceOnce() throws {
        model.strokeOps.hold = 0
        let section = "margin-section"
        var lines: [DrawingData.Stroke] = []
        for i in 0..<300 {
            let x = 10.0 + Double(i % 10) * 80, y = 8.0 + Double(i / 10) * 12
            lines.append(DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[x, y, 0.5], [x + 50, y + 4, 0.5]]))
        }
        model.strokeOps.add(StrokeOp(target: .newSection(uid: section, book: "Example", chapter: 1, verse: 2, noteUID: nil), change: .add(lines), lineEms: 1.5))
        model.strokeOps.drain()
        let writing = try XCTUnwrap(actions.pageWriting(section))
        XCTAssertEqual(PageWritings.strokes(actions.drawnDrawing(writing)).count, 300)
        // As a page turn finds it: nothing kept yet.
        LeafMigrationCache.of(container.mainContext).dropForTests()
        let before = count("drawnWritingWorkedOut")
        let bytes = actions.drawnDrawing(writing)
        XCTAssertEqual(actions.drawnDrawing(writing), bytes)
        XCTAssertEqual(actions.drawnDrawing(writing), bytes)
        XCTAssertEqual(count("drawnWritingWorkedOut") - before, 1, "three reads of the place, worked out once (the old code: three times)")
        // What's kept is what an uncached read gives.
        LeafMigrationCache.of(container.mainContext).dropForTests()
        XCTAssertEqual(actions.drawnDrawing(writing), bytes)
        // One more stroke: nothing worked out before its save, once after.
        let primed = count("drawnWritingWorkedOut")
        let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 400, 0.5], [70, 404, 0.5]])
        model.strokeOps.add(StrokeOp(target: .writing(uid: section), change: .add([line]), lineEms: 1.5))
        model.strokeOps.drain()
        XCTAssertEqual(count("drawnWritingWorkedOut"), primed, "the op was worked out and checked against the kept reading")
        let after = try XCTUnwrap(actions.pageWriting(section))
        let strokes = PageWritings.strokes(actions.drawnDrawing(after))
        XCTAssertEqual(count("drawnWritingWorkedOut"), primed + 1, "read again once the record moved on")
        XCTAssertEqual(strokes.count, 301)
        XCTAssertEqual(strokes.last?.points.first?[1], 400, "the new stroke is where it was written")
        XCTAssertEqual(actions.drawnDrawing(after), actions.drawnDrawing(after))
        XCTAssertEqual(count("drawnWritingWorkedOut"), primed + 1)
    }

    // MARK: Fix 10: a change elsewhere leaves the leaf pages alone

    /// Every change worked the chapter's leaf blocks out again, decoding and encoding every page of every
    /// leaf. The pages and their bytes are kept now; a change on the leaf itself reaches them.
    func testAChangeElsewhereLeavesTheLeafPagesAlone() throws {
        let anchor = try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 2, end: 2)
        let leaf = try actions.addLeaf(anchor)
        let first = try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: page(50))
        // The other leaf is added before the baseline: adding one saves a WritingLeaf row, which the caches
        // read (a new leaf changes the chapter), so that save drops them as before. Added after the baseline
        // it cost three page builds: the other leaf's own read inside its save, then both leaves in the blocks.
        let other = try actions.addLeaf(try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 1, end: 1))
        model.pageChanged(ink: false)  // as a leaf's save tells the page (keepLeafDrawing)
        func leafStrokes() -> Int { model.pageWritingBlocks().filter { $0.leafUID == leaf.uid }.map { PageWritings.strokes($0.drawing).count }.reduce(0, +) }
        XCTAssertEqual(leafStrokes(), 50)
        let (worked, encoded, blocks, patched) = (count("leafPageBuilds"), count("leafPagesEncoded"), count("leafBlocksWorkedOut"), count("leafCachePatched"))
        // Writing elsewhere on the page (a stroke on the other leaf): its save is this leaf's own rows only, so
        // the caches are patched; the chapter's leaves are listed again, the other leaf's pages are worked
        // out once (its save read them from the cache, the blocks after it build them), and this leaf's
        // pages aren't decoded or encoded again.
        _ = try actions.writeLeaf(other, page: "page", baseline: [], drawing: page(3))
        model.pageChanged(ink: false)
        XCTAssertEqual(count("leafCachePatched"), patched + 1, "the other leaf's save patched the caches rather than dropping them")
        XCTAssertEqual(leafStrokes(), 50)
        XCTAssertEqual(count("leafBlocksWorkedOut"), blocks + 1, "the chapter's leaves are listed again for the change")
        XCTAssertEqual(count("leafPageBuilds"), worked + 1, "only the other leaf's pages are worked out (the old code: every leaf's, every change)")
        XCTAssertEqual(count("leafPagesEncoded"), encoded + 1)
        // Writing on the leaf: its pages worked out again, once, and the block shows the stroke where it is.
        var next = page(50)
        next.strokes.append(stroke(500, 2500))
        _ = try actions.writeLeaf(leaf, page: "page", baseline: first, drawing: next)
        model.pageChanged(ink: false)
        XCTAssertEqual(leafStrokes(), 51)
        XCTAssertEqual(count("leafPageBuilds"), worked + 2)
        XCTAssertEqual(count("leafPagesEncoded"), encoded + 2)
        let block = try XCTUnwrap(model.pageWritingBlocks().first { $0.leafUID == leaf.uid })
        XCTAssertEqual(block.leafLowest ?? 0, 2510 + 4, accuracy: 0.11, "the page's lowest ink is the new stroke's")
    }

    // MARK: Fix 9, retired by lane bible-space: the Pencil below a room's foot lays nothing out

    /// The room preview that followed the Pencil (decision 167's S-c) is gone: while the pen writes,
    /// nothing about the page's space changes, so the chapter is never laid out mid-stroke for it.
    func testThePencilBelowARoomsFootLaysNothingOut() throws {
        try model.actions.makeRoom(book: "Example", chapter: 1, start: 2, end: 2, lines: 4, lineEms: model.pageLineEms)
        let before = model.pageRoomSpacing(try XCTUnwrap(library.chapter("Example", 1)), fontSize: 18)
        let was = model.writingRevision
        XCTAssertFalse(model.pageWritingBlocks().isEmpty)
        XCTAssertEqual(model.writingRevision, was, "reading the page's writing lays nothing out")
        XCTAssertEqual(model.pageRoomSpacing(try XCTUnwrap(library.chapter("Example", 1)), fontSize: 18), before)
    }

    /// The writing layer's measure of margin writing past the page's end becomes space after the
    /// last verse alone, laid out once, and a measure within a tenth of an em lays nothing out.
    func testTheMarginsEndOverflowIsSpaceAfterTheLastVerseOnly() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let last = try XCTUnwrap(chapter.verses.map(\.number).max())
        let page = PageWritingWhere(book: "Example", chapter: 1, noteUID: nil).page
        let was = model.writingRevision
        model.pageEndOverflow(2.5, page: page)
        let laid = expectation(description: "after this pass")
        DispatchQueue.main.async { laid.fulfill() }
        wait(for: [laid], timeout: 2)
        XCTAssertEqual(model.writingRevision, was + 1)
        let spacing = model.pageRoomSpacing(chapter, fontSize: 20)
        XCTAssertEqual(spacing, [last: 50], "2.5 ems at 20 points, after the last verse, nowhere else")
        model.pageEndOverflow(2.55, page: page)
        let again = expectation(description: "after this pass")
        DispatchQueue.main.async { again.fulfill() }
        wait(for: [again], timeout: 2)
        XCTAssertEqual(model.writingRevision, was + 1, "settled: no second layout")
    }
}
