import AppKit
import PencilKit
import SwiftData
import XCTest

/// Writing on the Bible's page (PageWriting.swift, PageWritingSession.swift, PageWritingLayer.swift;
/// docs/written-on-the-page.md, lanes 4 and 5): the record, Make room (kept room, sized in whole
/// lines, never below its writing, removed only by tombstone), the text's spacing from saved heights
/// (never a measured view), the lane's widths and sections, headings that fold, the archive's
/// `page_writing`, and Claude's pageWriting op.
@MainActor
final class PageWritingTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var storages: [NSTextStorage] = []
    let lineEms = 1.52

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-writing-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.loadChapter()
    }

    let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 8, 0.5], [160, 12, 0.5]])

    // MARK: The record

    func testTheRecordIsCloudKitSafeAndInTheStudy() throws {
        let entity = try XCTUnwrap(Schema(StudySchema.models).entities.first { $0.name == "PageWriting" })
        XCTAssertTrue(entity.relationships.isEmpty)
        XCTAssertTrue(entity.uniquenessConstraints.isEmpty)
        for attribute in entity.attributes {
            XCTAssertFalse(attribute.isUnique, attribute.name)
            XCTAssertTrue(attribute.isOptional || attribute.defaultValue != nil, "\(attribute.name) has no default")
        }
        let names = Set(entity.attributes.map(\.name))
        for name in ["uid", "noteUID", "resource", "book", "chapter", "start", "end", "place", "title", "order", "folded", "height",
                     "keep", "drawing", "createdAt", "updatedAt", "removedAt"] {
            XCTAssertTrue(names.contains(name), name)
        }
    }

    /// Lane side-margins: a section's margin is kept ("" right, "left"), carried by a new section's op
    /// (its delayed save lands on its side), exported only for the left (right rows' archives unchanged),
    /// read back, and recorded in history.
    func testALeftSectionKeepsItsSideThroughOpsArchivesAndHistory() throws {
        model.strokeOps.hold = 0
        model.strokeOps.add(StrokeOp(target: .newSection(uid: "left-one", book: "Example", chapter: 1, verse: 2, noteUID: nil, side: .left),
                                     change: .add([line]), lineEms: lineEms))
        model.strokeOps.add(StrokeOp(target: .newSection(uid: "right-one", book: "Example", chapter: 1, verse: 2, noteUID: nil),
                                     change: .add([line]), lineEms: lineEms))
        model.strokeOps.drain()
        let left = try XCTUnwrap(actions.pageWriting("left-one")), right = try XCTUnwrap(actions.pageWriting("right-one"))
        XCTAssertEqual(left.side, "left")
        XCTAssertEqual(left.margin, .left)
        XCTAssertEqual(right.side, "")
        XCTAssertEqual(right.margin, .right)
        XCTAssertEqual(left.order, 0, "each margin orders its own sections at a verse")
        XCTAssertEqual(right.order, 0)
        let blocks = model.pageWritingBlocks()
        XCTAssertEqual(blocks.first { $0.uid == "left-one" }?.side, .left)
        XCTAssertEqual(blocks.first { $0.uid == "right-one" }?.side, .right)
        // The archive: "side" on the left row only; read back into another study.
        let section = PageWritings.exportRows([left, right])
        let rows = try XCTUnwrap(section["writing"] as? [[String: Any]])
        XCTAssertEqual(rows.first { $0["id"] as? String == "left-one" }?["side"] as? String, "left")
        XCTAssertNil(rows.first { $0["id"] as? String == "right-one" }?["side"], "right rows carry no side")
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try PageWritings.importRows(section, context: other.mainContext)
        let back = try other.mainContext.fetch(FetchDescriptor<PageWriting>())
        XCTAssertEqual(back.first { $0.uid == "left-one" }?.margin, .left)
        XCTAssertEqual(back.first { $0.uid == "right-one" }?.margin, .right)
        // History: the left section's state names its side; the right's has none (no churn).
        XCTAssertEqual(actions.historyField(left).values["side"], "left")
        XCTAssertNil(actions.historyField(right).values["side"])
    }

    func testStrokesAreKeptInTheSharedDrawingFormat() throws {
        let data = try PageWritings.encoded([line])
        let drawing = try DrawingFormat.decode(data)
        XCTAssertEqual(drawing.width, 1000)
        XCTAssertEqual(drawing.height, 100, "the format's least height")
        XCTAssertEqual(PageWritings.strokes(data), [line])
        XCTAssertTrue(PageWritings.isEmpty(Data()))
        XCTAssertFalse(PageWritings.isEmpty(data))
        XCTAssertEqual(try PageWritings.encoded([]), Data())
        // Writing past the format's page widens it; the text's size maps 1000 units to its width.
        let wide = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 8, 0.5], [1400, 12, 0.5]])
        XCTAssertEqual(try DrawingFormat.decode(PageWritings.encoded([wide])).width, 1410)
        XCTAssertEqual(PageWritings.canvasWidth(em: 18), 1000)
        XCTAssertEqual(PageWritings.canvasWidth(em: 27), 1500)
    }

    // MARK: A stroke on the page leaves the leaves alone (lane book-margin)

    /// A stroke in a margin showed in the next blocks without working out the chapter's leaves and sermon
    /// marks, which read the study's writing (0.4 s a stroke on his); a stroke on a leaf shows at once,
    /// and so does anything else that changes one.
    func testAMarginStrokeLeavesTheLeavesAloneAndALeafStrokeReachesThem() throws {
        func worked() -> Int { ReaderWork.counts["leafBlocksWorkedOut", default: 0] }
        func leafStrokes() -> Int { model.pageWritingBlocks().filter { $0.leafUID != nil }.map { PageWritings.strokes($0.drawing).count }.reduce(0, +) }
        func marginStrokes() -> Int { model.pageWritingBlocks().filter { $0.place == .margin }.map { PageWritings.strokes($0.drawing).count }.reduce(0, +) }
        model.strokeOps.hold = 0
        let section = "margin-section"
        model.strokeOps.add(StrokeOp(target: .newSection(uid: section, book: "Example", chapter: 1, verse: 2, noteUID: nil), change: .add([line]), lineEms: lineEms))
        model.strokeOps.drain()
        let anchor = try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 2, end: 2)
        let leaf = try actions.addLeaf(anchor)
        model.changed()
        XCTAssertEqual(marginStrokes(), 1)
        XCTAssertEqual(leafStrokes(), 0)
        let before = worked()

        for count in 2...4 {
            model.strokeOps.add(StrokeOp(target: .writing(uid: section), change: .add([line]), lineEms: lineEms))
            model.strokeOps.drain()
            XCTAssertEqual(marginStrokes(), count, "the margin's new stroke shows")
        }
        XCTAssertEqual(worked(), before, "the leaves weren't worked out again for a margin's strokes")

        model.strokeOps.add(StrokeOp(target: .leaf(uid: leaf.uid, page: "page"), change: .add([line]), lineEms: lineEms))
        model.strokeOps.drain()
        XCTAssertEqual(leafStrokes(), 1, "a stroke on the leaf shows")
        XCTAssertEqual(worked(), before + 1)

        model.toggleLeaf(leaf.uid)
        XCTAssertEqual(model.pageWritingBlocks().first { $0.leafUID == leaf.uid }?.folded, true, "folding a leaf shows")
        XCTAssertEqual(worked(), before + 2)
    }

    /// A row whose uid is a leaf page's (an archive may hold one) doesn't make that leaf's stroke page only (Codex, book-margin-r1).
    func testALeafStrokeReachesTheLeafWhateverRowSharesItsName() throws {
        model.strokeOps.hold = 0
        let anchor = try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 2, end: 2)
        let leaf = try actions.addLeaf(anchor)
        let row = PageWriting(uid: "leaf-page/" + leaf.uid + "/page", book: "Example", chapter: 3, start: 1, end: 1, place: .margin, height: 20)
        container.mainContext.insert(row); try container.mainContext.save()
        model.changed()
        XCTAssertEqual(model.pageWritingBlocks().filter { $0.leafUID != nil }.map { PageWritings.strokes($0.drawing).count }.reduce(0, +), 0)
        model.strokeOps.add(StrokeOp(target: .leaf(uid: leaf.uid, page: "page"), change: .add([line]), lineEms: lineEms))
        model.strokeOps.drain()
        XCTAssertEqual(model.pageWritingBlocks().filter { $0.leafUID != nil }.map { PageWritings.strokes($0.drawing).count }.reduce(0, +), 1,
                       "the leaf's stroke shows")
    }

    // MARK: Make room (lane 5: room on purpose, as many lines as he picks)

    func testAHighlightNoLongerOpensRoom() throws {
        model.selection = .init(start: 2, end: 2, startOffset: 0, endOffset: 7)
        model.highlight("gold")
        XCTAssertTrue(model.pageWritingBlocks().isEmpty, "no room opens by itself")
        XCTAssertTrue(actions.pageWritings(book: "Example", chapter: 1).isEmpty)
        XCTAssertTrue(model.pageRoomSpacing(try XCTUnwrap(model.chapter), fontSize: 20).isEmpty)
        XCTAssertNotNil(model.selection, "highlighting keeps the selection, as before")
    }

    func testMakeRoomOpensKeptRoomUnderTheLastSelectedVerse() throws {
        model.selection = .init(start: 1, end: 2, startOffset: 0, endOffset: 7)
        XCTAssertTrue(model.canMakeRoom)
        model.makeRoom(lines: 4)
        XCTAssertNil(model.selection, "the selection clears, as after the bar's other actions")
        XCTAssertEqual(model.deselectToken, 1, "the text view's own selection is taken off too")
        let room = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        XCTAssertEqual([room.place, "\(room.start)-\(room.end)"], ["room", "1-2"])
        XCTAssertTrue(room.keep, "kept while empty until he removes it")
        XCTAssertEqual(room.height, 4 * model.pageLineEms, accuracy: 0.001)
        XCTAssertEqual(PageWritings.lines(height: room.height, lineEms: model.pageLineEms), 4)
        // It shows, and the text opens that much room after verse 2, from the saved height.
        XCTAssertEqual(model.pageWritingBlocks().map(\.uid), [room.uid])
        let spacing = model.pageRoomSpacing(try XCTUnwrap(model.chapter), fontSize: 20)
        XCTAssertEqual(spacing[2] ?? 0, CGFloat(4 * model.pageLineEms * 20), accuracy: 0.01)
        // Empty, it stays after the chapter is left and the sweep runs.
        model.visitChapter("Example", 2)
        model.visitChapter("Example", 1)
        let swept = expectation(description: "the sweep runs a moment later")
        DispatchQueue.main.async { swept.fulfill() }
        wait(for: [swept], timeout: 2)
        XCTAssertEqual(model.pageWritingBlocks().map(\.uid), [room.uid], "kept room stays while empty")
        // Make room again under the same verse sets its size: no second room.
        model.selection = .init(start: 2, end: 2, startOffset: 0, endOffset: 7)
        model.makeRoom(lines: 12)
        XCTAssertEqual(actions.pageWritings(book: "Example", chapter: 1).count, 1)
        XCTAssertEqual(PageWritings.lines(height: room.height, lineEms: model.pageLineEms), 12)
        model.selection = .init(start: 2, end: 2, startOffset: 0, endOffset: 7)
        model.makeRoom(lines: 2)
        XCTAssertEqual(PageWritings.lines(height: room.height, lineEms: model.pageLineEms), 2)
        // The amounts offered.
    }

    func testMakeRoomIsOfferedOnlyOnNASB95Verses() throws {
        XCTAssertFalse(model.canMakeRoom, "nothing selected")
        model.makeRoom(lines: 4)
        XCTAssertTrue(actions.pageWritings(book: "Example", chapter: 1).isEmpty)
        model.selection = .init(start: 3, end: 3, startOffset: 0, endOffset: 4)
        XCTAssertFalse(model.canMakeRoom, "a verse missing in the source")
        model.selection = .init(start: 2, end: 2, startOffset: 0, endOffset: 4)
        XCTAssertTrue(model.canMakeRoom)
        // The words' menus offer Make Room: as much as the verses want (one verse, six lines).
        let menu = model.roomMenu(for: try XCTUnwrap(model.selection))
        XCTAssertEqual(menu.map(\.title), ["Space to Write"])
        XCTAssertTrue(menu.first?.children.isEmpty ?? false)
        menu.first?.action()
        XCTAssertEqual(PageWritings.lines(height: try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first).height,
                                          lineEms: model.pageLineEms), 6)
    }

    /// Make room with no size asked (the selection bar's one tap, decision 105; the author: "highlight a
    /// section and then tell you to open it, and then you choose how much"): six lines under one
    /// verse, two more for each verse after it, twelve at most; and a room keeps two clear lines
    /// under its writing as it's written in, so the next line is always there.

    func testRoomIsSizedInWholeLinesNeverBelowItsWriting() throws {
        model.selection = .init(start: 2, end: 2, startOffset: 0, endOffset: 4)
        model.makeRoom(lines: 4)
        let room = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        let em = model.pageLineEms
        // The grab handle: whole lines from the distance dragged (a line is 30 points here).
        XCTAssertEqual(PageWritings.draggedLines(from: 4, dy: 64, lineHeight: 30, least: 1), 6)
        XCTAssertEqual(PageWritings.draggedLines(from: 4, dy: 14, lineHeight: 30, least: 1), 4, "under half a line: no change")
        XCTAssertEqual(PageWritings.draggedLines(from: 4, dy: -200, lineHeight: 30, least: 1), 1, "1 line at least")
        XCTAssertEqual(PageWritings.draggedLines(from: 4, dy: -200, lineHeight: 30, least: 3), 3, "never cuts the writing off")
        XCTAssertEqual(PageWritings.draggedLines(from: 50, dy: 900, lineHeight: 30, least: 1), PageWritings.mostLines)
        // The handle's lift and More room / Less room come as one resize.
        model.pageWriting(.resize(uid: room.uid, lines: 6))
        XCTAssertEqual(PageWritings.lines(height: room.height, lineEms: em), 6)
        XCTAssertEqual(room.height, 6 * em, accuracy: 0.001)
        // Writing reaching its third line: Less room stops at three.
        let low = DrawingData.Stroke(tool: "pen", color: "ink", size: 2,
                                     points: [[10, 2.4 * em * PageWritings.referenceEm, 0.5], [160, 2.6 * em * PageWritings.referenceEm, 0.5]])
        model.pageWriting(.write(uid: room.uid, strokes: [low], height: room.height))
        XCTAssertEqual(PageWritings.inkLines(room.drawn, lineEms: em), 3)
        XCTAssertEqual(PageWritings.leastLines(room.drawn, lineEms: em), 3)
        XCTAssertEqual(PageWritings.leastLines(Data(), lineEms: em), 1)
        let kept = room.drawn
        model.pageWriting(.resize(uid: room.uid, lines: 1))
        XCTAssertEqual(PageWritings.lines(height: room.height, lineEms: em), 3, "never below what its ink needs")
        XCTAssertEqual(room.drawn, kept, "the writing is untouched")
        // Make room smaller than its writing keeps the writing too.
        model.selection = .init(start: 2, end: 2, startOffset: 0, endOffset: 4)
        model.makeRoom(lines: 2)
        XCTAssertEqual(PageWritings.lines(height: room.height, lineEms: em), 3)
        XCTAssertEqual(PageWritings.inkLines(lowest: 0, lineEms: em), 0)
        XCTAssertEqual(PageWritings.inkLines(lowest: em, lineEms: em), 1, "ink on the first line's foot is one line")
        XCTAssertEqual(PageWritings.linesLabel(1), "1 line")
        XCTAssertEqual(PageWritings.linesLabel(6), "6 lines")
        // A margin section isn't sized in lines.
        let section = try actions.addSection(book: "Example", chapter: 1, start: 1, end: 1, height: em * 2)
        XCTAssertThrowsError(try actions.resizeRoom(section, lines: 4, lineEms: em))
        model.pageWriting(.resize(uid: section.uid, lines: 9))
        XCTAssertEqual(section.height, em * 2, accuracy: 0.001)
    }

    func testRemovingRoomTombstonesItWithItsWriting() throws {
        model.selection = .init(start: 4, end: 4, startOffset: 0, endOffset: 4)
        model.makeRoom(lines: 8)
        let room = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        model.pageWriting(.write(uid: room.uid, strokes: [line], height: room.height))
        model.pageWriting(.remove(uid: room.uid))
        XCTAssertNotNil(room.removedAt)
        XCTAssertTrue(model.pageWritingBlocks().isEmpty, "it's gone from the page")
        XCTAssertTrue(actions.pageWritings(book: "Example", chapter: 1).isEmpty)
        let removed = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1, removed: true).first)
        XCTAssertEqual(PageWritings.strokes(removed.drawn), [line], "nothing is deleted for good")
        // Make room under the same verse afterwards makes new room; the removed one stays restorable.
        model.selection = .init(start: 4, end: 4, startOffset: 0, endOffset: 4)
        model.makeRoom(lines: 2)
        XCTAssertEqual(actions.pageWritings(book: "Example", chapter: 1).count, 1)
        XCTAssertEqual(actions.fetch(PageWriting.self).count, 2)
    }

    func testOldEmptyHighlightRoomNoLongerShowsAndClosesWhenTheChapterIsLeft() throws {
        // Room 0.77.0 opened under a highlight by itself (not kept, nothing written).
        _ = try actions.openRoom(book: "Example", chapter: 1, start: 1, end: 1, lineEms: lineEms)
        model.selection = .init(start: 1, end: 1, startOffset: 0, endOffset: 5)
        model.highlight("gold")
        model.changed()
        XCTAssertTrue(model.pageWritingBlocks().isEmpty)
        model.visitChapter("Example", 2)
        model.visitChapter("Example", 1)
        let closed = expectation(description: "the sweep runs a moment later")
        DispatchQueue.main.async { closed.fulfill() }
        wait(for: [closed], timeout: 2)
        XCTAssertTrue(actions.pageWritings(book: "Example", chapter: 1).isEmpty)
        XCTAssertEqual(actions.pageWritings(book: "Example", chapter: 1, removed: true).count, 1, "tombstoned, never deleted")
        // Room Claude opens on purpose stays while empty.
        _ = try actions.openRoom(book: "Example", chapter: 1, start: 4, end: 4, lineEms: lineEms, keep: true)
        model.changed()
        XCTAssertEqual(model.pageWritingBlocks().map(\.end), [4])
    }

    func testTheRulesForWhatShows() {
        func shows(_ place: PageWritings.Place, empty: Bool, keep: Bool = false, removed: Bool = false, lit: Bool, visit: Bool) -> Bool {
            PageWritings.shows(place: place, empty: empty, keep: keep, removed: removed, verse: 2, highlighted: lit ? [2] : [],
                               openedThisVisit: visit)
        }
        XCTAssertTrue(shows(.room, empty: true, lit: true, visit: true))
        XCTAssertFalse(shows(.room, empty: true, lit: false, visit: true), "the highlight went")
        XCTAssertFalse(shows(.room, empty: true, lit: true, visit: false), "the chapter was left")
        XCTAssertTrue(shows(.room, empty: false, lit: false, visit: false), "written room stays")
        XCTAssertTrue(shows(.room, empty: true, keep: true, lit: false, visit: false), "opened on purpose")
        XCTAssertTrue(shows(.margin, empty: true, lit: false, visit: false))
        XCTAssertFalse(shows(.room, empty: false, removed: true, lit: true, visit: true))
        XCTAssertEqual(PageWritings.highlighted([(2, 4), (7, 7)]), [2, 3, 4, 7])
    }

    // MARK: Rows grow from saved heights

    func testSpacingComesFromRoomsAloneNeverFromTheMargin() {
        let room = PageWritings.Block(uid: "r", place: .room, start: 1, end: 2, height: 4.56, keep: true)
        let tall = PageWritings.Block(uid: "m", place: .margin, start: 2, end: 2, height: 9.12)
        let short = PageWritings.Block(uid: "s", place: .margin, start: 3, end: 3, height: 1.52)
        let spacing = PageWritings.spacing([room, tall, short], lineEms: lineEms)
        // Room: its whole height, under its last verse. A margin section, however tall, sits beside
        // the text and never pushes it down (lane bible-space; before it, the tall section opened
        // 9.12 - 1.52 under verse 2).
        XCTAssertEqual(spacing[2] ?? 0, 4.56, accuracy: 0.001)
        XCTAssertNil(spacing[3])
        XCTAssertNil(spacing[1])
        XCTAssertTrue(PageWritings.spacing([tall, short], lineEms: lineEms).isEmpty, "the margin alone moves nothing")
        // A heading takes a line of its own.
        var titled = tall
        titled.title = "Called"
        XCTAssertEqual(PageWritings.shownHeight(titled, lineEms: lineEms), 9.12 + 1.52, accuracy: 0.001)
    }

    func testChapterLayoutOpensRoomAfterTheVerseFromTheData() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let plain = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false)
        let roomy = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, room: [1: 90])
        // Verse 1's words are where they were (anchors still map), its paragraph ends after it with 90
        // points of spacing below, and verse 2 starts a new line.
        XCTAssertEqual(roomy.verseLengths, plain.verseLengths)
        let index = try XCTUnwrap(roomy.roomBreaks[1])
        XCTAssertEqual((roomy.text.string as NSString).substring(with: NSRange(location: index, length: 1)), "\n")
        let style = try XCTUnwrap(roomy.text.attribute(.paragraphStyle, at: try XCTUnwrap(roomy.verseRanges[1]).location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.paragraphSpacing, 90)
        let after = try XCTUnwrap(roomy.text.attribute(.paragraphStyle, at: try XCTUnwrap(roomy.verseRanges[2]).location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(after.paragraphSpacing, 0)
        XCTAssertEqual(roomy.selection(for: try XCTUnwrap(roomy.verseRanges[2]))?.start, 2)
        // Laid out: verse 2 moves down by the room (and a new line), at any width.
        for width: CGFloat in [360, 620] {
            let a = geometry(plain, width: width), b = geometry(roomy, width: width)
            let moved = try XCTUnwrap(b.verseSpans()[2]).top - XCTUnwrap(a.verseSpans()[2]).top
            XCTAssertGreaterThanOrEqual(moved, 90, "width \(width)")
            XCTAssertLessThan(moved, 90 + 2 * 31, "width \(width)")
        }
        // Room under the chapter's last verse is laid out too.
        let last = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, room: [4: 90])
        let g = geometry(last, width: 400)
        g.manager.ensureLayout(for: g.container)
        XCTAssertGreaterThanOrEqual(g.manager.usedRect(for: g.container).height - geometry(plain, width: 400).manager.usedRect(for: g.container).height, 90)
    }

    func geometry(_ layout: ChapterLayout, width: CGFloat) -> InkGeometry {
        let storage = NSTextStorage(attributedString: layout.text)
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let box = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        manager.addTextContainer(box)
        manager.ensureLayout(for: box)
        storages.append(storage)
        return InkGeometry(layout: layout, manager: manager, container: box, origin: CGPoint(x: 28, y: 18))
    }


    func testTheLaneTakesItsWidthWhereTheTextKeepsItsMeasure() {
        // A wide page: a 300-point margin each side of the text at its measure (lane side-margins).
        let on = PageRoom.plan(pageWidth: 1100, side: 22, measure: 612, map: .top, glosses: true, lane: .note)
        XCTAssertEqual(on.lane, .note)
        XCTAssertEqual(on.gutter, PageRoom.marginWidth + PageRoom.glossGap)
        XCTAssertEqual(on.leftGutter, PageRoom.marginWidth + PageRoom.glossGap)
        XCTAssertEqual(on.measure, 612)
        XCTAssertTrue(on.glosses, "the glosses show in the right margin")
        // An iPad in portrait beside a tile: the same margins, the text no wider than the tile.
        let portrait = PageRoom.plan(pageWidth: 400, side: 22, measure: 612, map: .top, glosses: true, lane: .note)
        XCTAssertEqual(portrait.lane, .note)
        XCTAssertEqual(portrait.gutter, PageRoom.marginWidth + PageRoom.glossGap)
        XCTAssertEqual(portrait.measure, 356)
        // Off: the glosses' column as before.
        let off = PageRoom.plan(pageWidth: 1100, side: 22, measure: 612, map: .top, glosses: true)
        XCTAssertEqual([off.gutter], [PageRoom.glossGutter])
        XCTAssertEqual(off.lane, .off)
    }

    func testSectionsSitLevelWithTheirVerseAndNeverOverlap() {
        let spans = [1: VerseSpan(top: 20, bottom: 50), 2: VerseSpan(top: 50, bottom: 80), 3: VerseSpan(top: 80, bottom: 140)]
        let a = PageWritings.Block(uid: "a", place: .margin, start: 1, end: 1, height: 4.56)  // 3 lines at em 20: 91
        let b = PageWritings.Block(uid: "b", place: .margin, start: 2, end: 2, height: 1.52)
        let c = PageWritings.Block(uid: "c", place: .margin, start: 3, end: 3, folded: true, height: 30)
        let room = PageWritings.Block(uid: "r", place: .room, start: 3, end: 3, height: 3, keep: true)
        let placed = PageWritingPlacement.sections([c, room, b, a], spans: spans, laneX: 600, laneWidth: 250, em: 20, lineHeight: 30, lineEms: lineEms)
        XCTAssertEqual(placed.map(\.uid), ["a", "b", "c"])
        XCTAssertEqual(placed[0].frame, CGRect(x: 600, y: 20, width: 250, height: 91))
        XCTAssertEqual(placed[1].frame.minY, 115, "pushed below the one above it")
        XCTAssertEqual(placed[2].frame.height, 30, "folded: one line")
        XCTAssertEqual(PageWritingPlacement.verse(at: 60, spans: spans), 2)
        XCTAssertEqual(PageWritingPlacement.verse(at: 5, spans: spans), 1)
        XCTAssertEqual(PageWritings.section(for: 2, in: [a, b, c])?.uid, "b")
        XCTAssertNil(PageWritings.section(for: 4, in: [a, b, c]))
    }

    func testWritingBesideAVerseMakesOrExtendsItsSection() throws {
        model.pageWriting(.newSection(verse: 2, strokes: [line], height: 3.04))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        XCTAssertEqual([section.place, "\(section.start)-\(section.end)"], ["margin", "2-2"])
        XCTAssertEqual(PageWritings.strokes(section.drawn), [line])
        XCTAssertEqual(model.pageWritingSession.writing, section.uid)
        let more = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 60, 0.5], [160, 64, 0.5]])
        model.pageWriting(.write(uid: section.uid, strokes: [line, more], height: 6.08))
        XCTAssertEqual(PageWritings.strokes(section.drawn).count, 2)
        XCTAssertEqual(section.height, 6.08)
        XCTAssertEqual(actions.pageWritings(book: "Example", chapter: 1).count, 1)
    }

    // MARK: Headings that fold

    func testHeadingsFoldToOneLineAndTheOneBeingWrittenInStaysOpen() throws {
        model.pageWriting(.newSection(verse: 1, strokes: [line], height: 3.04))
        model.pageWriting(.newSection(verse: 4, strokes: [line], height: 3.04))
        let sections = actions.pageWritings(book: "Example", chapter: 1)
        let (first, second) = (sections[0], sections[1])
        model.pageWriting(.retitle(uid: first.uid, title: "  The call\n"))
        XCTAssertEqual(first.title, "The call")
        // Fold all: the section being written in (the last) stays open.
        XCTAssertEqual(model.pageWritingSession.writing, second.uid)
        model.pageWriting(.foldAll(true))
        XCTAssertEqual([first.folded, second.folded], [true, false])
        model.pageWriting(.fold(uid: second.uid, folded: true))
        XCTAssertTrue(second.folded, "folding it by hand is his call")
        model.pageWriting(.foldAll(false))
        XCTAssertEqual([first.folded, second.folded], [false, false])
        // The folded line: title, count, first words.
        let bounds = [CGRect(x: 0, y: 0.2, width: 5, height: 0.6), CGRect(x: 0, y: 0.3, width: 3, height: 0.5),
                      CGRect(x: 0, y: 1.7, width: 6, height: 0.7), CGRect(x: 0, y: 0, width: 4, height: 4)]
        let counts = PageWritings.counts(bounds, lineEms: lineEms)
        XCTAssertEqual([counts.lines, counts.drawings], [2, 1])
        XCTAssertEqual(PageWritings.foldedLine(title: "The call", lines: 6, drawings: 1, firstWords: "chosen before"),
                       "The call · 6 lines · 1 drawing · chosen before")
        XCTAssertEqual(PageWritings.countLine(lines: 1, drawings: 0), "1 line")
        XCTAssertEqual(PageWritings.countLine(lines: 0, drawings: 0), "Empty")
        XCTAssertEqual(PageWritings.toFold(model.pageWritingBlocks(), fold: true, writing: second.uid), [first.uid])
        XCTAssertThrowsError(try StudyActions.checkedTitle(String(repeating: "x", count: 121)))
    }

    // MARK: The archive and Claude

    func testThePageWritingSectionGoesOutAndComesBack() throws {
        model.pageWriting(.newSection(verse: 2, strokes: [line], height: 3.04))
        let room = try actions.openRoom(book: "Example", chapter: 1, start: 3, end: 4, lineEms: lineEms, keep: true)
        try actions.retitle(try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first { $0.kind == .margin }), "Grace")
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap((archive["page_writing"] as? [String: Any])?["writing"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.compactMap { $0["place"] as? String }), ["margin", "room"])
        XCTAssertEqual(rows.first { $0["place"] as? String == "margin" }?["title"] as? String, "Grace")
        XCTAssertTrue(rows.first { $0["id"] as? String == room.uid }?["drawing"] is NSNull)
        // Into another study by ID; a row whose drawing doesn't check is left out and said so.
        var bad = rows[0]
        bad["id"] = "writing-garbled"
        bad["drawing"] = "{\"v\":9}"
        var edited = archive
        edited["page_writing"] = ["version": 1, "writing": rows + [bad]]
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(try JSONSerialization.data(withJSONObject: edited), context: other.mainContext, library: library)
        XCTAssertTrue(report.problems.contains { $0.contains("1 pieces of writing") }, "\(report.problems)")
        let back = StudyActions(context: other.mainContext).pageWritings(book: "Example", chapter: 1)
        XCTAssertEqual(back.count, 2)
        XCTAssertEqual(PageWritings.strokes(try XCTUnwrap(back.first { $0.kind == .margin }).drawn), [line])
        XCTAssertTrue(try XCTUnwrap(back.first { $0.kind == .room }).keep)
        // A second import adds nothing.
        _ = try WebImport.run(try JSONSerialization.data(withJSONObject: edited), context: other.mainContext, library: library)
        XCTAssertEqual(StudyActions(context: other.mainContext).pageWritings(book: "Example", chapter: 1).count, 2)
    }

    func testClaudeFoldsRenamesOpensRoomAndRemovesNeverWrites() throws {
        model.pageWriting(.newSection(verse: 2, strokes: [line], height: 3.04))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        func run(_ ops: [[String: Any]]) -> ClaudeOps.Report {
            let report = ClaudeOps.run(["id": "t", "model": "claude-opus-5-5", "request": "tidy the margin", "ops": ops], name: "t", model: model)
            model.changed()
            return report
        }
        let id = String(section.uid.prefix(8))
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "fold": true, "title": "Grace"]]).outcomes.map(\.status), ["did"])
        XCTAssertEqual([section.title, "\(section.folded)"], ["Grace", "true"])
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "fold": true, "title": "Grace"]]).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(run([["op": "pageWriting", "foldAll": false, "passage": "Example 1"]]).outcomes.map(\.status), ["did"])
        XCTAssertFalse(section.folded)
        let opened = run([["op": "pageWriting", "openRoom": "Example 1:3", "lines": 4]])
        XCTAssertEqual(opened.outcomes.map(\.status), ["did"])
        let room = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first { $0.kind == .room })
        XCTAssertTrue(room.keep)
        XCTAssertEqual(room.height, 4 * PageWritings.lineEms(ReadingLook.shared.style), accuracy: 0.001)
        XCTAssertEqual(run([["op": "pageWriting", "section": "Example 1:4", "title": "Questions"]]).outcomes.map(\.status), ["did"])
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "remove": true]]).outcomes.map(\.status), ["did"])
        XCTAssertNotNil(section.removedAt)
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "restore": true]]).outcomes.map(\.status), ["did"])
        XCTAssertNil(section.removedAt)
        // No op writes strokes.
        XCTAssertFalse(run([["op": "pageWriting", "writing": id, "drawing": "{}"]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "pageWriting", "writing": String(room.uid.prefix(8)), "fold": true]]).problems.isEmpty, "rooms don't fold")
    }

    /// Writing in the margin lane moves into its section where it was written (2026-10-16): the
    /// lane's canvas starts at the lane, so its strokes are lane-relative across already. Until
    /// 0.80.1 they were moved left by the lane's x again, and every point landed at x 0.
    func testLaneWritingMovesIntoItsSectionWhereItWasWritten() {
        let lane = CGPoint(x: 460, y: 0), section = CGPoint(x: 460, y: 418)
        let move = PageWritingPlacement.move(from: lane, to: section)
        // 20 and 180 points into the lane, 12 below the section's top.
        XCTAssertEqual(CGPoint(x: 20, y: 430).applying(move), CGPoint(x: 20, y: 12))
        XCTAssertEqual(CGPoint(x: 180, y: 433).applying(move), CGPoint(x: 180, y: 15))
        // A canvas placed elsewhere in the layer moves by the difference of the two origins.
        XCTAssertEqual(CGPoint(x: 5, y: 5).applying(PageWritingPlacement.move(from: CGPoint(x: 100, y: 50), to: CGPoint(x: 90, y: 40))),
                       CGPoint(x: 15, y: 15))
    }

    /// Writing made beside a verse and kept after the page turned goes to the chapter and note it
    /// was written on (0.80.2; before, it became a section on the next chapter, beside whatever
    /// verse sat at that height).
    func testLaneWritingKeptAfterThePageTurnedGoesWhereItWasWritten() throws {
        let two = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2")
            .replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(two.utf8))))
        let note = try actions.newNote(StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1), body: "Synthetic note")
        let written = PageWritingWhere(book: "Example", chapter: 1, noteUID: note.uid)
        // The page has turned to Example 2 when the save runs.
        model.location = .init(book: "Example", chapter: 2)
        model.loadChapter()
        model.pageWriting(.newSection(verse: 3, strokes: [line], height: 3.04, at: written))
        XCTAssertTrue(actions.pageWritings(book: "Example", chapter: 2).isEmpty, "nothing on the next chapter")
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        XCTAssertEqual([section.start, section.end], [3, 3])
        XCTAssertEqual(section.noteUID, note.uid, "in the note open when it was written")
        XCTAssertEqual(PageWritings.strokes(section.drawn), [line])
    }


    /// Writing in the lane's empty space is kept across the section where it was drawn, its bounds
    /// and width as drawn (the R2 review's finding 1, 2026-10-16). From 0.77.0 to 0.80.0 the lane's
    /// x was taken off twice and clamped, so every point was kept at x 0: a tick with no width. A UI
    /// test counting strokes passed throughout; this checks where the ink is.
    func testLaneWritingKeepsItsBoundsAndWidthAsDrawn() throws {
        // The lane's canvas starts at x 460 in the layer; the section's canvas at (460, 418).
        let lane = CGPoint(x: 460, y: 0), section = CGPoint(x: 460, y: 418)
        for em: CGFloat in [18, 24] {
            let width = PageWritings.canvasWidth(em: em)
            // In the lane's own points: from 20 to 170 across, about 12 below the section's top.
            let scale = Double(DrawingFormat.width) / Double(width)
            let drawn = DrawingData(width: 1000, height: 1000, paper: "plain", strokes: [
                DrawingData.Stroke(tool: "pen", color: "ink", size: 2,
                                   points: [[20 * scale, 430 * scale, 0.5], [95 * scale, 431 * scale, 0.5], [170 * scale, 433 * scale, 0.5]]),
            ])
            let kept = PageWritingPlacement.laneStrokes(PencilConversion.pencilKit(drawn, width: width), lane: lane, section: section, em: em)
            XCTAssertEqual(kept.count, 1)
            let bounds = try XCTUnwrap(PageWritings.bounds(kept).first)
            // Ems of the text: 20 points in is 20/em ems, 150 points across is 150/em.
            XCTAssertEqual(bounds.minX, 20 / em, accuracy: 0.05, "where it starts across the section (em \(em))")
            XCTAssertEqual(bounds.width, 150 / em, accuracy: 0.08, "as wide as drawn (em \(em)); a tick is 0")
            XCTAssertEqual(bounds.minY, 12 / em, accuracy: 0.05, "how far below the section's top (em \(em))")
            // The same writing moved into a section's canvas (a section already there) lands in the
            // same place in that canvas's points.
            let moved = PageWritingPlacement.moved(PencilConversion.pencilKit(drawn, width: width), lane: lane, section: section)
            XCTAssertEqual(moved.bounds.minX, 20, accuracy: 2.5)
            XCTAssertEqual(moved.bounds.width, 150, accuracy: 5)
        }
    }

    /// The page's one canvas sends each stroke where it began (lane N1, PageWritingTargets): into a
    /// room, a margin section, a new section at its verse, or (anything that leaves its room or the
    /// lane, or starts above a section's ink) ink on the words. Nothing is clamped: until N1 a stroke
    /// crossing out of a room's or the lane's canvas flattened at its edge.
    func testAStrokeGoesWhereItBeganAndIsNeverClamped() {
        typealias T = PageWritingTargets
        let room = T.Area(uid: "room", place: .room, start: 4, end: 4, frame: CGRect(x: 40, y: 300, width: 600, height: 120),
                          inkOrigin: CGPoint(x: 40, y: 300))
        let section = T.Area(uid: "s2", place: .margin, start: 2, end: 2, frame: CGRect(x: 700, y: 100, width: 250, height: 90),
                             inkOrigin: CGPoint(x: 700, y: 130))  // a heading line above its ink
        let spans: [Int: VerseSpan] = [1: VerseSpan(top: 20, bottom: 90), 2: VerseSpan(top: 100, bottom: 190),
                                       3: VerseSpan(top: 200, bottom: 280), 4: VerseSpan(top: 290, bottom: 300)]
        let blocks = [PageWritings.Block(uid: "s2", place: .margin, start: 2, end: 2, title: "Head", height: 2)]
        let targets = T(areas: [room, section], lane: CGRect(x: 700, y: 0, width: 250, height: 2000), spans: spans, blocks: blocks,
                        em: 20, lineHeight: 30, lineEms: 1.5)
        func box(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect { CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) }

        XCTAssertEqual(targets.destination(start: CGPoint(x: 100, y: 340), bounds: box(100, 330, 300, 350)),
                       .area(uid: "room", origin: room.inkOrigin), "in the room")
        XCTAssertEqual(targets.destination(start: CGPoint(x: 100, y: 340), bounds: box(100, 330, 300, 470)),
                       .area(uid: "room", origin: room.inkOrigin), "below its foot: the room grows")
        XCTAssertNil(targets.destination(start: CGPoint(x: 100, y: 340), bounds: box(100, 260, 300, 350)),
                     "up out of the room, over the verse: ink on the words, not flattened at the room's top")
        XCTAssertNil(targets.destination(start: CGPoint(x: 100, y: 340), bounds: box(20, 330, 300, 350)), "out of its side")
        XCTAssertEqual(targets.destination(start: CGPoint(x: 720, y: 150), bounds: box(720, 140, 900, 160)),
                       .area(uid: "s2", origin: section.inkOrigin), "in the section, below its heading")
        XCTAssertNil(targets.destination(start: CGPoint(x: 720, y: 112), bounds: box(720, 108, 900, 118)),
                     "over its heading line, above its ink: ink on the words")
        XCTAssertEqual(targets.destination(start: CGPoint(x: 720, y: 215), bounds: box(720, 210, 900, 230)),
                       .newSection(verse: 3, origin: CGPoint(x: 700, y: 200)), "beside verse 3, where no section is: a new one there")
        XCTAssertNil(targets.destination(start: CGPoint(x: 720, y: 215), bounds: box(660, 210, 900, 230)),
                     "out of the lane to the left: ink on the words, not flattened at the lane's edge")
        // A tall section pushes the new one at verse 3 below the stroke: the section above takes it.
        var tall = section
        tall.frame = CGRect(x: 700, y: 100, width: 250, height: 160)
        let pushed = T(areas: [room, tall], lane: targets.lane, spans: spans,
                       blocks: [PageWritings.Block(uid: "s2", place: .margin, start: 2, end: 2, title: "Head", height: 7)], em: 20,
                       lineHeight: 30, lineEms: 1.5)
        XCTAssertEqual(pushed.destination(start: CGPoint(x: 720, y: 215), bounds: box(720, 210, 900, 230)),
                       .area(uid: "s2", origin: tall.inkOrigin), "the section above grows to take it")
        XCTAssertTrue(targets.takes(CGPoint(x: 800, y: 900)), "the lane takes the Pencil")
        XCTAssertTrue(targets.takes(CGPoint(x: 100, y: 340)), "a room takes the Pencil")
        XCTAssertFalse(targets.takes(CGPoint(x: 100, y: 120)), "the words don't (with the Reader option off)")
    }

    // MARK: Two canvases of one section, and earlier versions

    func stroke(_ y: Double, _ x0: Double = 10, _ x1: Double = 160) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[x0, y, 0.5], [(x0 + x1) / 2, y + 1, 0.5], [x1, y + 2, 0.5]])
    }

    /// A stroke drawn on a canvas now (its own creation time), from points in reference units.
    func drawn(_ s: DrawingData.Stroke, em: CGFloat, at made: Date) -> PKStroke {
        let one = PencilConversion.pencilKit(DrawingData(width: 1000, height: 1000, paper: "plain", strokes: [s]), width: PageWritings.canvasWidth(em: em))
        let pk = try! XCTUnwrap(one.strokes.first)
        return PKStroke(ink: PKInk(.pen, color: pk.ink.color), path: PKStrokePath(controlPoints: Array(pk.path), creationDate: made))
    }

    /// A canvas gives back every stroke it loaded and still holds exactly as kept, and its new ones in
    /// kept form, the same at every save; so the merge can tell what was erased where.
    func testACanvasGivesBackItsLoadedStrokesExactlyAsKept() throws {
        let kept = [stroke(8), stroke(40, 12.3, 151.7), stroke(70)]
        let data = try PageWritings.encoded(kept)
        for em: CGFloat in [18, 20, 24, 27] {
            let (drawing, copy) = PageWritingCopy.load(data, em: em)
            XCTAssertEqual(copy.strokes(drawing, em: em), PageWritings.strokes(data), "unchanged at em \(em)")
            // One erased (the vector eraser takes a whole stroke), one written.
            var after = drawing
            after.strokes.remove(at: 1)
            after.strokes.append(drawn(stroke(100), em: em, at: .distantPast))
            let saved = copy.strokes(after, em: em)
            XCTAssertEqual(Array(saved.prefix(2)), [PageWritings.strokes(data)[0], PageWritings.strokes(data)[2]], "the others exactly as kept")
            XCTAssertEqual(saved.count, 3)
            XCTAssertEqual(copy.strokes(after, em: em), saved, "the same at the next save")
            XCTAssertEqual(PageWritings.strokes(try PageWritings.encoded(saved)), saved, "the new one already in kept form")
        }
        // Nothing loaded: every stroke is new.
        let (empty, none) = PageWritingCopy.load(Data(), em: 20)
        XCTAssertTrue(empty.strokes.isEmpty)
        XCTAssertEqual(none.strokes(PKDrawing(strokes: [drawn(stroke(8), em: 20, at: .distantPast)]), em: 20).count, 1)
    }

    /// Two canvases of one section (the margin and the facing page's room, or two devices): an erase
    /// on one is taken off the other's next save, never brought back by it, and what the other wrote
    /// meanwhile is kept (2026-10-17; the day before, the erased stroke came back). The erased stroke
    /// isn't lost: Bring Back Earlier Writing returns it, without taking anything that's there.
    func testAnEraseOnOneCanvasStaysErasedWhenTheOtherSaves() throws {
        let (x, y, z) = (stroke(8), stroke(40), stroke(70))
        model.pageWriting(.newSection(verse: 2, strokes: [x, y], height: 4.56))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        let em: CGFloat = 20
        let (a, copyA) = PageWritingCopy.load(section.drawn, em: em)
        let (b, copyB) = PageWritingCopy.load(section.drawn, em: em * 1.2)  // the facing page's own size
        // B erases x and saves.
        var bAfter = b
        bAfter.strokes.remove(at: 0)
        model.pageWriting(.write(uid: section.uid, strokes: copyB.strokes(bAfter, em: em * 1.2), height: 4.56, base: copyB.data))
        XCTAssertEqual(PageWritings.strokes(section.drawn), [y])
        XCTAssertTrue(model.pagePlacesWithEarlier()?.rows.contains { $0.id == section.uid } ?? false, "what it held is kept")
        // A, which still shows x, writes z and saves from its copy.
        var aAfter = a
        aAfter.strokes.append(drawn(z, em: em, at: .distantPast))
        model.pageWriting(.write(uid: section.uid, strokes: copyA.strokes(aAfter, em: em), height: 6.08, base: copyA.data))
        let now = PageWritings.strokes(section.drawn)
        XCTAssertEqual(now.count, 2, "x stays erased: \(now.map(\.points))")
        XCTAssertTrue(now.contains(y))
        XCTAssertFalse(now.contains(x), "the erased stroke came back")
        XCTAssertEqual(actions.standingRemovals(section.uid).count, 1, "A's save took nothing the record held: no new removal")

        // Bring Back Earlier Writing: x comes back beside y and z; nothing goes. Again: nothing missing.
        // The page's Earlier Versions… lists it (lane margin-writing: the corner's ↺ is gone).
        model.openPageVersions()
        XCTAssertEqual(model.historyTarget?.kind, "page")
        XCTAssertEqual(model.historyPlaces?.rows.map(\.id), [section.uid], "the page's row opens Earlier Versions… with the section in it")
        // N2's restore-only primitive stays covered; N7 exact targets with later additions refuse.
        XCTAssertTrue(try actions.bringBackEarlier(section, lineEms: lineEms))
        let back = PageWritings.strokes(section.drawn)
        XCTAssertEqual(back.count, 3)
        XCTAssertTrue(back.contains(x) && back.contains(y))
        XCTAssertTrue(actions.standingRemovals(section.uid).isEmpty, "nothing earlier is missing now")
        XCTAssertFalse(try actions.bringBackEarlier(section, lineEms: lineEms))

        // The other way round: A erases y while B, still showing it, adds a stroke: y stays erased.
        let (a2, copyA2) = PageWritingCopy.load(section.drawn, em: em)
        let (b2, copyB2) = PageWritingCopy.load(section.drawn, em: em)
        var a2After = a2
        a2After.strokes.removeAll { stroke in copyA2.strokes(PKDrawing(strokes: [stroke]), em: em) == [y] }
        model.pageWriting(.write(uid: section.uid, strokes: copyA2.strokes(a2After, em: em), height: 6.08, base: copyA2.data))
        var b2After = b2
        b2After.strokes.append(drawn(stroke(100), em: em, at: .distantPast))
        model.pageWriting(.write(uid: section.uid, strokes: copyB2.strokes(b2After, em: em), height: 7.6, base: copyB2.data))
        XCTAssertFalse(PageWritings.strokes(section.drawn).contains(y), "y stays erased")
        XCTAssertEqual(PageWritings.strokes(section.drawn).count, 3, "x, z and B's new stroke")
    }

    /// R3's review3-1017-wol-1 (found on ebeb5d8): a plain pen, pencil or marker stroke carries no
    /// style mark, so reading a canvas back resamples it. A merge by value then took every earlier
    /// stroke for a new one and kept it twice. The margin and the facing page's room each write
    /// while the other has unsaved writing: every stroke is kept once, because a canvas gives back
    /// the strokes it loaded exactly as kept (PageWritingCopy).
    func testAMergeKeepsEveryEarlierStrokeOnce() throws {
        // Handwriting-like: curves through fractional points (straight lines resample alike on both canvases).
        func curve(_ tool: String, _ color: String, _ size: Double, _ y: Double) -> DrawingData.Stroke {
            DrawingData.Stroke(tool: tool, color: color, size: size, points: (0..<9).map { i in
                let t = Double(i)
                return [((12 + t * 17.3 + sin(t) * 4.7) * 10).rounded() / 10, ((y + cos(t * 1.3) * 6.1) * 10).rounded() / 10,
                        ((0.35 + 0.05 * t) * 100).rounded() / 100]
            })
        }
        let earlier = [curve("pen", "ink", 2, 10), curve("pen", "ink", 2.4, 40),
                       curve("pencil", "ink", 3, 70), curve("marker", "gold", 12, 100)]
        model.pageWriting(.newSection(verse: 2, strokes: earlier, height: 9.12))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        let kept = PageWritings.strokes(section.drawn)
        let (a, copyA) = PageWritingCopy.load(section.drawn, em: 20)
        let (b, copyB) = PageWritingCopy.load(section.drawn, em: 24)
        XCTAssertEqual(copyA.matched(a), kept.count, "every loaded stroke told")
        // The margin writes one stroke and saves; the room, holding its own new stroke, saves from
        // its older copy.
        var aAfter = a
        aAfter.strokes.append(drawn(stroke(130), em: 20, at: .distantPast))
        model.pageWriting(.write(uid: section.uid, strokes: copyA.strokes(aAfter, em: 20), height: 9.12, base: copyA.data))
        var bAfter = b
        bAfter.strokes.append(drawn(stroke(160), em: 24, at: Date(timeIntervalSinceReferenceDate: 1)))
        model.pageWriting(.write(uid: section.uid, strokes: copyB.strokes(bAfter, em: 24), height: 10.64, base: copyB.data))
        let now = PageWritings.strokes(section.drawn)
        XCTAssertEqual(now.count, kept.count + 2, "each stroke once: \(now.map(\.tool))")
        for s in kept { XCTAssertEqual(now.filter { $0 == s }.count, 1, "\(s.tool) at \(s.points[0]) kept once") }
        XCTAssertTrue(actions.earlierWriting(of: section.uid).isEmpty, "nothing taken off, so nothing kept earlier")
    }

    /// A save from a canvas loaded before the record gained writing elsewhere keeps both (the R2
    /// review's finding 3); only a save that takes a stroke off keeps an earlier version.
    func testBringingBackTallRoomInkNeverChangesItsDeliberateMinimum() throws {
        let room = try actions.openRoom(book: "Example", chapter: 1, start: 3, end: 3, lineEms: lineEms, keep: true)
        let minimum = room.height
        let tall = DrawingData.Stroke(tool: "pen", color: "red", size: 6, points: [[10, 20, 0.5], [100, 600, 0.5]])
        model.pageWriting(.write(uid: room.uid, strokes: [tall], height: minimum, base: room.drawn))
        model.pageWriting(.write(uid: room.uid, strokes: [], height: minimum, base: room.drawn))
        XCTAssertTrue(try actions.bringBackEarlier(room, lineEms: lineEms))
        XCTAssertEqual(room.height, minimum)
        XCTAssertEqual(PageWritings.strokes(actions.drawnDrawing(room)), [tall])
        XCTAssertEqual(PageWritings.strokes(actions.drawnDrawing(room)).first?.size, 6)
        XCTAssertEqual(DrawingSelection.bounds(PageWritings.strokes(actions.drawnDrawing(room))), CGRect(x: 7, y: 17, width: 96, height: 586))
        let restored = PageWritings.Block(uid: room.uid, place: .room, start: 3, end: 3, height: room.height, drawing: actions.drawnDrawing(room), keep: true)
        XCTAssertGreaterThan(PageWritings.shownHeight(restored, lineEms: lineEms), minimum)
        let view = WritingBlockView(uid: room.uid)
        view.frame = CGRect(x: 0, y: 0, width: 650, height: PageWritingPlacement.height(of: restored, em: 18, lineHeight: 27, lineEms: lineEms))
        view.show(restored, em: 18, lineHeight: 27, lineEms: lineEms, dark: false)
        XCTAssertEqual(view.strokesUnder(CGPoint(x: 100, y: 600), reach: 1), [tall])
        XCTAssertEqual(view.shown.first?.size, 6, "at reference size 18, the rendered pen stays six points wide")
        model.pageWriting(.write(uid: room.uid, strokes: [], height: minimum, base: room.drawn))
        XCTAssertEqual(room.height, minimum)
        let erased = PageWritings.Block(uid: room.uid, place: .room, start: 3, end: 3, height: room.height, keep: true)
        XCTAssertEqual(PageWritings.shownHeight(erased, lineEms: lineEms), minimum)
    }

    func testRoomControlsKeepSixWholeLinesAndSnapTheDragFromTheShownExtent() throws {
        for spacing in [1.36, 1.52, 1.74] {
            for lines in 1...60 {
                let block = PageWritings.Block(uid: "whole", place: .room, start: 2, end: 2, height: Double(lines) * spacing, keep: true)
                XCTAssertEqual(PageWritings.roomControlLines(block, lineEms: spacing), lines, "\(lines) whole lines at \(spacing) must not round up from floating point noise")
            }
        }
        let ink = DrawingData.Stroke(tool: "pen", color: "red", size: 4, points: [[10, 40, 0.5], [60, 43, 0.5]])
        let drawing = try DrawingFormat.encode(DrawingData(height: 200, paper: "plain", strokes: [ink]))
        let block = PageWritings.Block(uid: "six", place: .room, start: 2, end: 2, height: 6 * lineEms, drawing: drawing, keep: true)
        XCTAssertEqual(PageWritings.shownHeight(block, lineEms: lineEms), 6 * lineEms)
        let view = WritingBlockView(uid: block.uid)
        var resized: [Int] = []
        view.onEvent = { if case let .resize(_, lines) = $0 { resized.append(lines) } }
        view.frame = CGRect(x: 0, y: 0, width: 390, height: 6 * lineEms * 18)
        view.show(block, em: 18, lineHeight: lineEms * 18, lineEms: lineEms, dark: false)
        view.dragged(.began, dy: 0); view.dragged(.changed, dy: 2.6 * lineEms * 18); view.dragged(.ended, dy: 2.6 * lineEms * 18)
        try XCTUnwrap(view.roomChoices().first { $0.title.hasPrefix("More room") }).run()
        view.step(1)
        XCTAssertEqual(resized, [9, 7, 7], "drag, menu and VoiceOver start from six, without inventing a seventh line")
        XCTAssertEqual(DrawingSelection.bounds([ink]), CGRect(x: 8, y: 38, width: 54, height: 7))
        XCTAssertEqual(view.shown.first?.size, 4, "the rendered pen keeps its width")
        XCTAssertEqual(view.strokesUnder(CGPoint(x: 30, y: 41), reach: 2), [ink])
        // Ink written below the foot still rounds UP (lane bible-space: shown down to the ink, no
        // trailing line). At 1.5 ems, ink reaching 181 units (10.06 ems) is seven lines, and a
        // 2.6-line drag makes ten.
        let tall = DrawingData.Stroke(tool: "pen", color: "red", size: 2, points: [[10, 179, 0.5], [60, 180, 0.5]])
        let taller = PageWritings.Block(uid: "seven", place: .room, start: 2, end: 2, height: 9,
            drawing: try DrawingFormat.encode(DrawingData(height: 200, paper: "plain", strokes: [tall])), keep: true)
        XCTAssertEqual(PageWritings.shownHeight(taller, lineEms: 1.5), 181.0 / 18, accuracy: 0.0001)
        XCTAssertEqual(PageWritings.roomControlLines(taller, lineEms: 1.5), 7)
        XCTAssertEqual(PageWritings.draggedLines(from: PageWritings.roomControlLines(taller, lineEms: 1.5), dy: 2.6 * 27, lineHeight: 27, least: 1), 10)
        var justOver = block; justOver.height += 0.000001
        XCTAssertEqual(PageWritings.roomControlLines(justOver, lineEms: lineEms), 7, "real excess height still rounds up")
    }

    func testRoomControlsAdjustFromVisibleInkRatherThanTheStoredMinimum() throws {
        let room = try actions.openRoom(book: "Example", chapter: 1, start: 2, end: 2, lineEms: lineEms, keep: true)
        let minimum = room.height
        let tall = DrawingData.Stroke(tool: "pen", color: "red", size: 6, points: [[10, 20, 0.5], [100, 600, 0.5]])
        model.pageWriting(.write(uid: room.uid, strokes: [tall], height: minimum, base: room.drawn))
        let block = PageWritings.Block(uid: room.uid, place: .room, start: 2, end: 2, height: room.height, drawing: actions.drawnDrawing(room), keep: true)
        let shownLines = PageWritings.roomControlLines(block, lineEms: lineEms)
        XCTAssertGreaterThan(shownLines, PageWritings.lines(height: minimum, lineEms: lineEms))
        let dragged = PageWritings.draggedLines(from: shownLines, dy: 54, lineHeight: 27, least: 1)
        XCTAssertEqual(dragged, shownLines + 2)
        let view = WritingBlockView(uid: room.uid)
        view.onEvent = { [unowned self] in self.model.pageWriting($0) }
        view.frame = CGRect(x: 0, y: 0, width: 650, height: 800)
        view.show(block, em: 18, lineHeight: 27, lineEms: lineEms, dark: false)
        view.dragged(.began, dy: 0); view.dragged(.changed, dy: 54); view.dragged(.ended, dy: 54)
        XCTAssertEqual(PageWritings.lines(height: room.height, lineEms: lineEms), shownLines + 2)
        var grown = block; grown.height = room.height
        view.show(grown, em: 18, lineHeight: 27, lineEms: lineEms, dark: false)
        try XCTUnwrap(view.roomChoices().first { $0.title.hasPrefix("More room") }).run()
        XCTAssertEqual(PageWritings.lines(height: room.height, lineEms: lineEms), shownLines + 3)
        grown.height = room.height; view.show(grown, em: 18, lineHeight: 27, lineEms: lineEms, dark: false)
        view.step(1)
        XCTAssertEqual(PageWritings.lines(height: room.height, lineEms: lineEms), shownLines + 4)
        XCTAssertEqual(PageWritings.strokes(actions.drawnDrawing(room)), [tall])
        XCTAssertEqual(DrawingSelection.bounds([tall]), CGRect(x: 7, y: 17, width: 96, height: 586))
        XCTAssertEqual(view.strokesUnder(CGPoint(x: 100, y: 600), reach: 1), [tall])
        XCTAssertEqual(view.shown.first?.size, 6)
    }

    func testASaveFromAnOlderCopyMergesAndKeepsAnEarlierVersionOnlyWhenItTakesAStrokeOff() throws {
        let (s0, lane, mine) = (line, stroke(60), stroke(30, 10, 90))
        model.pageWriting(.newSection(verse: 2, strokes: [s0], height: 3.04))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        let loaded = section.drawn
        model.pageWriting(.write(uid: section.uid, strokes: [s0, lane], height: 4.56, base: loaded))
        model.pageWriting(.write(uid: section.uid, strokes: [s0, mine], height: 3.04, base: loaded))
        XCTAssertEqual(Set(PageWritings.strokes(section.drawn).map(\.points)), Set([s0, mine, lane].map(\.points)),
                       "the lane's stroke is kept beside the canvas's")
        XCTAssertEqual(section.height, 4.56, "merged writing keeps the height that holds it")
        XCTAssertTrue(actions.earlierWriting(of: section.uid).isEmpty, "nothing the record held was taken off")
        // The canvas, holding all three, erases s0: what it held is kept first, and comes back.
        model.pageWriting(.write(uid: section.uid, strokes: [mine, lane], height: 4.56, base: section.drawn))
        XCTAssertEqual(Set(PageWritings.strokes(section.drawn).map(\.points)), Set([mine, lane].map(\.points)))
        XCTAssertEqual(actions.standingRemovals(section.uid).count, 1, "what it took off is a removal (lane N2)")
        model.openPageVersions()
        XCTAssertEqual(model.historyPlaces?.rows.map(\.id), [section.uid])
        let moment = try XCTUnwrap(History.placeMoments(model.historyData, place: section.uid).first { $0.at < actions.standingRemovals(section.uid).first!.createdAt })
        XCTAssertTrue(model.performBringBack(.init(kind: "place", item: section.uid), version: moment.id))
        XCTAssertEqual(Set(PageWritings.strokes(section.drawn).map(\.points)), Set([mine, lane, s0].map(\.points)))
        // Writing only added keeps nothing earlier, and there's nothing to bring back.
        let room = try actions.openRoom(book: "Example", chapter: 1, start: 3, end: 3, lineEms: lineEms, keep: true)
        model.pageWriting(.write(uid: room.uid, strokes: [s0], height: room.height, base: room.drawn))
        model.pageWriting(.write(uid: room.uid, strokes: [s0, lane], height: room.height, base: room.drawn))
        XCTAssertTrue(actions.earlierWriting(of: room.uid).isEmpty)
        XCTAssertFalse(try actions.bringBackEarlier(room, lineEms: lineEms))
    }

    func testTheMergeTakesErasesFromBothSidesAndKeepsAdditionsFromBoth() throws {
        let (a, b, c, d) = (line, stroke(40), stroke(70), stroke(100))
        let base = try PageWritings.encoded([a, b]), stored = try PageWritings.encoded([b, c])  // a erased, c added elsewhere
        XCTAssertEqual(PageWritings.merged([a, b, d], stored: stored, base: base).strokes, [b, d, c], "a stays erased; c and d kept")
        XCTAssertEqual(PageWritings.merged([a], stored: stored, base: base).strokes, [c], "b erased here, a there: c is left")
        XCTAssertEqual(PageWritings.merged([a, b, c], stored: stored, base: base).strokes, [b, c], "already holding c: once")
        XCTAssertEqual(PageWritings.merged([a, d], stored: stored, base: stored).strokes, [a, d], "the copy the record is: as it is")
        XCTAssertEqual(PageWritings.merged([a, d], stored: stored, base: nil).strokes, [a, d], "no copy given: as it is")
        XCTAssertEqual(PageWritings.dropped(stored: stored, kept: [c]), [b])
        XCTAssertTrue(PageWritings.dropped(stored: stored, kept: [b, c, d]).isEmpty)
        // Two strokes the same: one of each taken.
        XCTAssertEqual(PageWritings.subtracting([a, a, b], [a]), [a, b])
    }

    // MARK: Earlier versions kept, and in the archive

    /// Every earlier version is kept (decision 111; lane ni-fixes, W1-01): past the 20 newest and
    /// the first of each day that pruning used to keep, none is deleted, its Drawing stays, and each
    /// goes out with a backup. Until this lane the 21st save past `earlierKept` deleted the rest for
    /// good, on whichever device erased (231 page-writing saves on the iPad in 18 days).
    func testEveryEarlierVersionIsKeptAndGoesOutWithABackup() throws {
        model.pageWriting(.newSection(verse: 2, strokes: [line], height: 3.04))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        // At noon, 400 days ago, so every version is long past what pruning kept.
        let start = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date(timeIntervalSinceNow: -400 * 86_400))!
        // Versions an older build kept (N2 keeps removals instead), each holding the section's writing.
        for i in 0..<30 { actions.keepEarlier(section, now: start.addingTimeInterval(Double(i) * 60), bytes: section.drawn) }
        actions.keepEarlier(section, now: start.addingTimeInterval(100 * 86_400), bytes: section.drawn)
        try container.mainContext.save()
        let kept = actions.earlierWriting(of: section.uid)
        XCTAssertEqual(kept.count, 31, "every version kept")
        XCTAssertEqual(kept.last?.event.at, start, "the oldest too")
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Drawing>()), 31, "each version's Drawing stays")
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(container.mainContext)) as? [String: Any])
        let earlier = try XCTUnwrap((archive["page_writing"] as? [String: Any])?["earlier"] as? [[String: Any]])
        XCTAssertEqual(Set(earlier.compactMap { $0["id"] as? String }), Set(kept.map(\.event.uid)), "every version in the backup")
    }

    /// 200 versions of one piece go out with a backup and come back by their IDs, in a verified fresh
    /// restore and an ordinary import (the data-safety review of lane ni-fixes); a second import adds none.
    func testTwoHundredEarlierVersionsOfOnePieceComeBackByID() throws {
        model.pageWriting(.newSection(verse: 2, strokes: [line], height: 3.04))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        let start = Date(timeIntervalSinceNow: -30 * 86_400)
        for i in 0..<200 {
            let extra = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 20 + Double(i % 50), 0.5], [60 + Double(i), 22, 0.5]])
            actions.keepEarlier(section, now: start.addingTimeInterval(Double(i) * 90), bytes: try PageWritings.encoded([line, extra]))
        }
        try container.mainContext.save()
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap((archive["page_writing"] as? [String: Any])?["earlier"] as? [[String: Any]])
        let ids = Set(rows.compactMap { $0["id"] as? String })
        XCTAssertEqual(ids.count, 200)
        XCTAssertEqual(ids, Set(actions.earlierWriting(of: section.uid).map(\.event.uid)))
        for mode in [WebImport.Mode.verifiedFreshRestore, .additiveImport] {
            let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            _ = try WebImport.run(data, context: fresh.mainContext, library: library, mode: mode)
            let there = StudyActions(context: fresh.mainContext)
            let back = there.earlierWriting(of: section.uid)
            XCTAssertEqual(Set(back.map(\.event.uid)), ids, "\(mode): the same page_writing.earlier ids")
            XCTAssertEqual(Set(back.map(\.drawingUID)), Set(rows.compactMap { $0["drawing_id"] as? String }))
            _ = try WebImport.run(data, context: fresh.mainContext, library: library)
            XCTAssertEqual(there.earlierWriting(of: section.uid).count, 200, "\(mode): a second import adds none")
        }
    }

    /// An archive's earlier version with nothing drawn in it isn't kept, as keepEarlier keeps none
    /// (round 2 of lane ni-fixes' review).
    func testAnEmptyEarlierVersionIsNotImported() throws {
        model.pageWriting(.newSection(verse: 2, strokes: [line, stroke(40)], height: 4.56))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        actions.keepEarlier(section, bytes: section.drawn)  // as an older build kept one
        try container.mainContext.save()
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(container.mainContext)) as? [String: Any])
        var writing = try XCTUnwrap(archive["page_writing"] as? [String: Any])
        var earlier = try XCTUnwrap(writing["earlier"] as? [[String: Any]])
        var empty = earlier[0]
        empty["id"] = "earlier-empty"
        empty["drawing_id"] = "drawing-empty"
        empty["drawing"] = #"{"v":1,"width":1000,"height":100,"paper":"plain","strokes":[]}"#
        earlier.append(empty)
        writing["earlier"] = earlier
        archive["page_writing"] = writing
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(try JSONSerialization.data(withJSONObject: archive), context: fresh.mainContext, library: library)
        let there = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(there.earlierWriting(of: section.uid).map(\.event.uid), [earlier[0]["id"] as? String].compactMap { $0 })
        XCTAssertEqual(try fresh.mainContext.fetchCount(FetchDescriptor<Drawing>(predicate: #Predicate { $0.uid == "drawing-empty" })), 0)
    }

    /// Two versions kept at the same moment (an archive keeps times to the millisecond) stay two:
    /// Bring Back Earlier Writing takes the newest one with something missing, never the two put
    /// together (Codex's fifth review of the N1 follow-up: grouped by their time, they wrote a stroke
    /// back a second time).
    func testBringBackKeepsVersionsOfOneMomentApart() throws {
        model.pageWriting(.newSection(verse: 2, strokes: [line], height: 3.04))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        let b = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 70, 0.5], [60, 70, 0.5]])
        let now = Date()
        actions.keepEarlier(section, now: now.addingTimeInterval(-60), bytes: try PageWritings.encoded([b]))
        actions.keepEarlier(section, now: now, bytes: section.drawn)
        actions.keepEarlier(section, now: now, bytes: section.drawn)
        XCTAssertTrue(try actions.bringBackEarlier(section, lineEms: 1.52))
        let back = PageWritings.strokes(section.drawn)
        XCTAssertEqual(back.count, 2, "the line once, and b")
        XCTAssertTrue(back.contains(PageWritings.asKept([b])[0]))
    }

    /// Bring Back Earlier Writing finds the one old version with something missing behind 120 that
    /// hold nothing new, again with their strokes known, and then nothing (the branch review of lane
    /// ni-fixes: it decoded every version on the main thread; now each version's strokes are known by
    /// their fingerprints and a version wholly held is passed over).
    func testBringBackFindsTheOneVersionWithSomethingMissingAmongMany() throws {
        model.pageWriting(.newSection(verse: 2, strokes: [line], height: 3.04))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        let old = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 70, 0.5], [60, 70, 0.5]])
        let start = Date(timeIntervalSinceNow: -86_400)
        actions.keepEarlier(section, now: start, bytes: try PageWritings.encoded(PageWritings.strokes(section.drawn) + [old]))
        for i in 1...120 { actions.keepEarlier(section, now: start.addingTimeInterval(Double(i)), bytes: section.drawn) }
        let oldKept = PageWritings.asKept([old])[0]
        for look in ["first", "again"] {
            let back = try XCTUnwrap(actions.earlierToBringBack(section), look)
            XCTAssertEqual(back, PageWritings.strokes(section.drawn) + [oldKept], look)
        }
        XCTAssertTrue(try actions.bringBackEarlier(section, lineEms: lineEms))
        XCTAssertNil(actions.earlierToBringBack(section), "everything held now")
        // A stroke the same but dashed is another stroke.
        var dashed = oldKept
        dashed.dash = "dashed"
        actions.keepEarlier(section, now: .now, bytes: try PageWritings.encoded(PageWritings.strokes(section.drawn) + [dashed]))
        XCTAssertEqual(actions.earlierToBringBack(section)?.last?.dash, "dashed")
    }

    /// Draw with Finger: a finger draws only while the ink bar shows, beside the text (the margin,
    /// rooms, the facing page) as on the words (the author, 2026-10-18; until then the margin and rooms
    /// took a finger whenever the toggle was on, the bar hidden too). PageWritingUITests checks it
    /// with a finger on the iPad.
    func testAFingerDrawsOnlyWhileTheInkBarShows() {
        model.scriptureInk.fingerDraws = true
        model.setInking(false)
        XCTAssertFalse(model.scriptureInk.fingerDrawsNow, "the bar hidden: a finger scrolls")
        model.setInking(true)
        XCTAssertTrue(model.scriptureInk.fingerDrawsNow, "the bar showing: a finger draws")
        model.scriptureInk.fingerDraws = false
        XCTAssertFalse(model.scriptureInk.fingerDrawsNow, "the toggle off")
    }

    /// Earlier versions go out with a backup (`page_writing.earlier`) and come back, also through a
    /// verified fresh restore; an archive from before them (no `earlier`) still imports.
    func testEarlierVersionsGoOutWithABackupAndComeBack() throws {
        // A section as an older build left it: one stroke erased, what it held kept as an earlier version.
        let section = try actions.addSection(book: "Example", chapter: 1, start: 2, end: 2, height: 4.56)
        actions.keepEarlier(section, bytes: try PageWritings.encoded([line, stroke(40)]))
        section.drawing = try PageWritings.encoded([stroke(40)])
        try container.mainContext.save()
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let earlier = try XCTUnwrap((archive["page_writing"] as? [String: Any])?["earlier"] as? [[String: Any]])
        XCTAssertEqual(earlier.count, 1)
        XCTAssertEqual(earlier.first?["writing_id"] as? String, section.uid)

        // A verified fresh restore keeps it exactly, and Bring Back works there.
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let there = StudyActions(context: fresh.mainContext)
        let restored = try XCTUnwrap(there.pageWriting(section.uid))
        XCTAssertEqual(there.earlierWriting(of: section.uid).count, 1)
        XCTAssertTrue(try there.bringBackEarlier(restored, lineEms: lineEms))
        XCTAssertEqual(Set(PageWritings.strokes(restored.drawn).map(\.points)), Set([stroke(40), line].map(\.points)))
        // A second import adds nothing.
        _ = try WebImport.run(data, context: fresh.mainContext, library: library)
        XCTAssertEqual(there.earlierWriting(of: section.uid).count, 1)

        // An archive from before earlier versions were kept: it imports, verified too.
        var older = archive
        var writing = try XCTUnwrap(archive["page_writing"] as? [String: Any])
        writing["earlier"] = nil
        older["page_writing"] = writing
        let oldData = try JSONSerialization.data(withJSONObject: older)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(oldData, context: other.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertNotNil(StudyActions(context: other.mainContext).pageWriting(section.uid))
        XCTAssertTrue(StudyActions(context: other.mainContext).earlierWriting(of: section.uid).isEmpty)
        // An archive with none at all has no `earlier` (older apps read it as before).
        let plain = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let plainModel = AppModel(library: library, context: plain.mainContext, defaults: UserDefaults(suiteName: "wol-plain-\(UUID().uuidString)")!,
                                  keepsArchive: false)
        plainModel.location = .init(book: "Example", chapter: 1)
        plainModel.loadChapter()
        plainModel.pageWriting(.newSection(verse: 2, strokes: [line], height: 3.04))
        let plainArchive = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(plain.mainContext)) as? [String: Any])
        XCTAssertNil((plainArchive["page_writing"] as? [String: Any])?["earlier"])

        // A row whose drawing doesn't check is left out and said so; the rest come in.
        var bad = earlier[0]
        bad["id"] = "earlier-garbled"
        bad["drawing"] = "{\"v\":9}"
        writing["earlier"] = earlier + [bad]
        var garbled = archive
        garbled["page_writing"] = writing
        let third = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(try JSONSerialization.data(withJSONObject: garbled), context: third.mainContext, library: library)
        XCTAssertTrue(report.problems.contains { $0.contains("1 earlier versions") }, "\(report.problems)")
        XCTAssertEqual(StudyActions(context: third.mainContext).earlierWriting(of: section.uid).count, 1)
    }

    func testClaudeBringsBackEarlierWriting() throws {
        model.pageWriting(.newSection(verse: 2, strokes: [line], height: 3.04))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        func run(_ ops: [[String: Any]]) -> ClaudeOps.Report {
            let report = ClaudeOps.run(["id": "t", "model": "claude-opus-5-5", "request": "bring back my margin", "ops": ops], name: "t", model: model)
            model.changed()
            return report
        }
        let id = String(section.uid.prefix(8))
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "earlier": true]]).outcomes.map(\.status), ["skip"], "nothing earlier yet")
        model.pageWriting(.write(uid: section.uid, strokes: [], height: 3.04, base: section.drawn))
        XCTAssertTrue(PageWritings.strokes(section.drawn).isEmpty, "erased")
        let report = run([["op": "pageWriting", "writing": id, "earlier": true]])
        XCTAssertEqual(report.outcomes.map(\.status), ["did"])
        XCTAssertEqual(report.outcomes.first?.op, "bringBack")
        XCTAssertNotNil(report.outcomes.first?.made["receipt"])
        XCTAssertEqual(PageWritings.strokes(section.drawn), [line], "back")
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "earlier": true]]).outcomes.map(\.status), ["skip"], "nothing missing now")
        XCTAssertFalse(run([["op": "pageWriting", "writing": id, "earlier": true, "fold": true]]).problems.isEmpty, "by itself")
        XCTAssertFalse(run([["op": "pageWriting", "writing": id, "earlier": false]]).problems.isEmpty)
    }

    // MARK: Lane tall-pages: the join follows a parent that grew

    /// A continuation is laid out at its parent's join. For every page stored before lane tall-pages
    /// that is 6,000 units, whatever the tallest page is now: its offset is what it was. With a parent
    /// 9,000 tall it starts at 9,000; and the room the parent takes is its join or its ink, whichever
    /// reaches lower, so nothing of it is cut.
    func testAContinuationIsLaidOutAtItsParentsJoin() {
        func leafPage(_ page: String, of parent: String? = nil, join: Double = LeafContinuation.limit, lowest: Double? = nil, continues: Bool = false) -> PageWritings.Block {
            PageWritings.Block(uid: "leaf-page/leaf/" + page, place: .room, start: 2, end: 2, height: 100, leafUID: "leaf", pageUID: page, leafWidth: 1300,
                               leafLowest: lowest, leafFirst: parent == nil, leafLast: parent != nil, leafContinuationOf: parent, leafContinues: continues, leafJoin: join)
        }
        // 32.5 ems across 1,300 units: 40 units an em. One line for the leaf's heading above its first page.
        let stored = [leafPage("a", lowest: 6010, continues: true), leafPage("b", of: "a", lowest: 104)]
        XCTAssertEqual(PageWritings.Block(uid: "x", place: .room, start: 1, end: 1, height: 1).leafJoin, 6000, "a block that says nothing joins at the old limit")
        var offsets = PageWritings.roomOffsets(stored, lineEms: lineEms, textWidthEms: 32.5)
        XCTAssertEqual(offsets[stored[1].uid] ?? 0, lineEms + 6000 / 40, accuracy: 0.001, "where every stored continuation has always been")
        XCTAssertEqual(PageWritings.shownHeight(stored[0], lineEms: lineEms, textWidthEms: 32.5), lineEms + 6010 / 40, accuracy: 0.001, "the outline past the join still shows")
        let grown = [leafPage("a", join: 9000, lowest: 9000, continues: true), leafPage("b", of: "a", lowest: 104)]
        offsets = PageWritings.roomOffsets(grown, lineEms: lineEms, textWidthEms: 32.5)
        XCTAssertEqual(offsets[grown[1].uid] ?? 0, lineEms + 9000 / 40, accuracy: 0.001, "a parent 9,000 tall: its continuation starts at 9,000")
        XCTAssertEqual(PageWritings.shownHeight(grown[0], lineEms: lineEms, textWidthEms: 32.5), lineEms + 9000 / 40, accuracy: 0.001)
        // Grown with nothing written past 6,000: the room is the join's, not the ink's.
        let roomy = leafPage("a", join: 9000, lowest: 3000, continues: true)
        XCTAssertEqual(PageWritings.shownHeight(roomy, lineEms: lineEms, textWidthEms: 32.5), lineEms + 9000 / 40, accuracy: 0.001)
    }
}
