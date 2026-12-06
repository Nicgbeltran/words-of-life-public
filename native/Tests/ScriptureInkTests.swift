import AppKit
import SwiftData
import XCTest

/// Ink on Scripture (ScriptureInk.swift, ScriptureInkView.swift; the newcomer walkthrough's idea
/// 23): anchored to the word nearest its middle, kept in ems from that word, so it stays with its
/// word when the text's size or width changes; never a change to Scripture; erased and brought
/// back; the archive's `scripture_ink`; Claude's eraseInk and restoreInk.
@MainActor
final class ScriptureInkTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var storages: [NSTextStorage] = []

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-ink-\(UUID().uuidString)")!,
                         keepsArchive: false)
        // The tabs come back from UserDefaults.standard (BookSession), which every test run on this Mac shares:
        // a sermon preparation's tab left in front there failed the phone Bible test in every gate on the
        // evening of 2026-12-01, on main too. Start from the first-launch tabs.
        model.tiles = AppModel.startingTiles()
        model.location = .init(book: "Example", chapter: 1)
    }

    let circle = [InkStroke(color: "red", width: 0.09, points: [[-0.2, -0.1, 0.5], [2.6, -0.1, 0.5], [2.6, 1.3, 0.5], [-0.2, 1.3, 0.5]])]

    func testTheWordAroundAPlace() {
        let text = "Another phrase of grace."
        XCTAssertEqual(ScriptureInks.word(in: text, at: 19).map { [$0.start, $0.end] }, [18, 23], "inside “grace”")
        XCTAssertEqual(ScriptureInks.word(in: text, at: 14).map { [$0.start, $0.end] }, [8, 14], "just after a word: that word")
        XCTAssertEqual(ScriptureInks.word(in: text, at: 23).map { [$0.start, $0.end] }, [18, 23], "the full stop: the word before it")
        XCTAssertEqual(ScriptureInks.word(in: "God’s love", at: 2).map { [$0.start, $0.end] }, [0, 5], "an apostrophe stays in the word")
        XCTAssertNil(ScriptureInks.word(in: "   ", at: 1))
        let rel = ScriptureInks.relative([CGPoint(x: 110, y: 52)], origin: CGPoint(x: 100, y: 40), em: 20)
        XCTAssertEqual(rel, [[0.5, 0.6, 0.5]])
        XCTAssertEqual(ScriptureInks.absolute(rel, origin: CGPoint(x: 10, y: 10), em: 30), [CGPoint(x: 25, y: 28)])
    }

    /// A word's place, laid out as the reader lays it out (TextKit 1) at a size and a width.
    func geometry(fontSize: CGFloat, width: CGFloat, blocks: [PageWritings.Block] = [], originX: CGFloat = 28) throws -> InkGeometry {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let room = PageWritings.spacing(blocks, lineEms: 1.52, textWidthEms: Double(width / fontSize), fontSize: Double(fontSize))
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: fontSize, dark: false, room: room.mapValues { CGFloat($0) * fontSize })
        let storage = NSTextStorage(attributedString: layout.text)
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let box = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        manager.addTextContainer(box)
        manager.ensureLayout(for: box)
        storages.append(storage)  // the layout manager doesn't keep its text storage alive
        return InkGeometry(layout: layout, manager: manager, container: box, origin: CGPoint(x: originX, y: 18))
    }

    /// A deferred layer placement can outlive the test's local view scope. TextKit keeps its
    /// storage weakly, so the provider owns that storage for exactly as long as its geometry.
    func retainedGeometry(_ g: InkGeometry) -> () -> InkGeometry? {
        let storage = g.manager.textStorage
        return { withExtendedLifetime(storage) { g } }
    }

    /// Where a verse's words at these offsets are drawn, found independently of InkGeometry.place.
    func glyphOrigin(_ g: InkGeometry, verse: Int, offset: Int) throws -> CGPoint {
        let range = try XCTUnwrap(g.layout.textRanges(verse: verse, from: offset, to: offset + 1).first)
        let glyphs = g.manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let r = g.manager.boundingRect(forGlyphRange: glyphs, in: g.container)
        return CGPoint(x: r.minX + g.origin.x, y: r.minY + g.origin.y)
    }

    func testStandaloneLeafReturnsToThePhoneBibleAndSavesInlineAtCompactWidth() throws {
        for textWidth in [358.0, 370.0] {
            model.phoneTab = .bible
            model.selection = .init(start: 2, end: 2)
            let beforeNotes = actions.fetch(Note.self).count
            model.newLeafAfterSelection()
            let leaf = try XCTUnwrap(model.drawing?.leafUID.flatMap(actions.leaf))
            XCTAssertEqual(model.phoneTab, .bible, "opening a standalone leaf must not put Notes behind the drawing box")
            XCTAssertNil(model.editing?.noteUID)
            XCTAssertTrue(model.editing?.anchor.sameWords(leaf.anchor) == true)
            model.switchLeafPage(leaf, page: UUID().uuidString.lowercased())
            // Done on the untouched page takes finishBox's blank-page close path.
            model.closeDrawingBox()
            XCTAssertNil(model.drawing)
            XCTAssertTrue(model.bibleShown(onPhone: true), "the reader must receive the inline gesture after Done")
            guard model.bibleShown(onPhone: true) else { return }
            XCTAssertEqual(actions.fetch(Note.self).count, beforeNotes)
            let laidOut = try geometry(fontSize: 20, width: textWidth, blocks: model.leafBlocks(book: "Example", chapter: 1).filter { $0.leafUID == leaf.uid })
            let g = InkGeometry(layout: laidOut.layout, manager: laidOut.manager, container: laidOut.container,
                origin: CGPoint(x: 22, y: 18))
            let writing = PageWritingLayer(frame: CGRect(x: 0, y: 0, width: 402, height: 900))
            writing.geometry = retainedGeometry(g)
            var spec = PageWritingSpec(key: "compact-leaf", blocks: model.leafBlocks(book: "Example", chapter: 1).filter { $0.leafUID == leaf.uid },
                lane: false, laneGap: 16, laneWidth: 0, lineEms: 1.52, editable: true, fingerDraws: false,
                at: PageWritingWhere(book: "Example", chapter: 1, noteUID: nil), dark: false, onEvent: { _ in })
            var ops: [StrokeOp] = []
            spec.onOp = { [unowned self] op in ops.append(op); self.model.strokeOps.add(op) }
            spec.opState = { [unowned self] in self.model.strokeOps.state(of: $0) }
            spec.pendingOps = { [unowned self] in self.model.strokeOps.pending() }
            writing.update(spec); writing.relayout()
            let area = try XCTUnwrap(writing.targets()?.areas.first)
            XCTAssertEqual(area.frame.width, textWidth)
            let ink = ScriptureInkLayer(frame: writing.frame)
            ink.geometry = retainedGeometry(g); ink.writing = writing
            var words = 0
            ink.onEvent = { _ in words += 1 }
            ink.update(ChapterInk(chapter: "Example 1", active: true, color: "red", pen: InkPen(size: 2.5)))
            let from = CGPoint(x: area.frame.minX + 20, y: area.frame.minY + 50)
            let to = CGPoint(x: area.frame.minX + 140, y: area.frame.minY + 52)
            ink.began(from); ink.moved(to); ink.ended()
            model.strokeOps.drain()
            let op = try XCTUnwrap(ops.first, "the actual reader routing must enqueue the stroke on its leaf")
            XCTAssertEqual(ops.count, 1); XCTAssertEqual(words, 0)
            XCTAssertEqual(model.strokeOps.state(of: op.id), .committed)
            let pageID = try XCTUnwrap(area.pageUID)
            XCTAssertNotNil(UUID(uuidString: pageID))
            XCTAssertEqual(op.target, .leaf(uid: leaf.uid, page: pageID))
            let page = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == pageID }?.1)
            let kept = try XCTUnwrap(page.strokes.first)
            XCTAssertEqual(page.strokes.count, 1); XCTAssertEqual(page.width, 1000)
            XCTAssertNoThrow(try DrawingFormat.checked(page))
            let scale = textWidth / Double(page.width), expectedWidth = 2.5 * 20 / 18
            XCTAssertEqual(kept.points.first?[0] ?? 0, 20 / scale, accuracy: 0.1)
            XCTAssertEqual(kept.points.last?[0] ?? 0, 140 / scale, accuracy: 0.1)
            XCTAssertEqual(kept.size * scale, expectedWidth, accuracy: 0.05)
            spec.blocks = model.leafBlocks(book: "Example", chapter: 1).filter { $0.leafUID == leaf.uid }
            spec.key += "-saved"; writing.update(spec); writing.relayout()
            let shown = try XCTUnwrap(writing.targets()?.areas.first)
            let bounds = try XCTUnwrap(DrawingSelection.bounds([kept]))
            XCTAssertEqual(Double(shown.inkOrigin.x) + bounds.minX * scale, from.x - expectedWidth / 2, accuracy: 0.1)
            XCTAssertEqual(Double(shown.inkOrigin.y) + bounds.minY * scale, from.y - expectedWidth / 2, accuracy: 0.1)
            XCTAssertEqual(bounds.width * scale, 120 + expectedWidth, accuracy: 0.1)
            XCTAssertEqual(bounds.height * scale, 2 + expectedWidth, accuracy: 0.1)
        }
    }

    func testLeafEdgeRoutingSavesEveryAcceptedStrokeAndKeepsRejectedEdgesAsWholeWordInk() throws {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2)
        let leaf = try actions.addLeaf(anchor)
        try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: DrawingData(width: 1300, height: 700, paper: "grid", strokes: []))
        let g = try geometry(fontSize: 18, width: 650, blocks: model.leafBlocks(book: "Example", chapter: 1))
        let writing = PageWritingLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 900))
        writing.geometry = retainedGeometry(g)
        var spec = PageWritingSpec(key: "leaf-edge", blocks: model.leafBlocks(book: "Example", chapter: 1), lane: false,
            laneGap: 16, laneWidth: 250, lineEms: 1.5, editable: true, fingerDraws: false,
            at: PageWritingWhere(book: "Example", chapter: 1, noteUID: nil), dark: false, onEvent: { _ in })
        var queued: [StrokeOp] = []
        spec.onOp = { [unowned self] op in queued.append(op); self.model.strokeOps.add(op) }
        spec.opState = { [unowned self] in self.model.strokeOps.state(of: $0) }
        spec.pendingOps = { [unowned self] in self.model.strokeOps.pending() }
        writing.update(spec); writing.relayout()
        let area = try XCTUnwrap(writing.targets()?.areas.first)
        let layer = ScriptureInkLayer(frame: writing.frame)
        layer.geometry = retainedGeometry(g); layer.writing = writing
        var wordIDs: [String] = []
        layer.onEvent = { [unowned self] event in
            if case let .add(uid, verse, start, end, strokes) = event {
                wordIDs.append(uid); self.model.addInk(verse: verse, start: start, end: end, strokes: strokes, uid: uid)
            }
        }
        layer.update(ChapterInk(chapter: "Example 1", active: true, color: "red", pen: InkPen(size: 4)))
        let paths = [
            [CGPoint(x: area.frame.minX + 10, y: area.inkOrigin.y + 20), CGPoint(x: area.frame.minX - 1, y: area.inkOrigin.y + 22)],
            [CGPoint(x: area.frame.maxX - 10, y: area.inkOrigin.y + 40), CGPoint(x: area.frame.maxX + 1, y: area.inkOrigin.y + 42)],
            [CGPoint(x: area.frame.minX + 40, y: area.inkOrigin.y + 10), CGPoint(x: area.frame.minX + 42, y: area.inkOrigin.y - 1)]]
        for points in paths {
            layer.began(points[0]); layer.moved(points[1]); layer.ended(); layer.finishGo()
            model.strokeOps.drain()
            let uid = try XCTUnwrap(wordIDs.last, "the edge uses the existing ink-on-words route, never an unsaveable leaf op")
            let ink = try XCTUnwrap(actions.ink(uid))
            let at = try XCTUnwrap(g.place(verse: ink.anchor.start, offset: ink.anchor.startOffset))
            XCTAssertTrue(ink.inkStrokes.isEmpty, "N2 leaves the legacy blob frozen; the pieces hold the actual saved path")
            let saved = try XCTUnwrap(actions.drawnStrokes(ink).first).drawn(origin: at.origin, em: at.em)
            XCTAssertEqual(saved.points.first?[0] ?? 0, points[0].x, accuracy: 0.05)
            XCTAssertEqual(saved.points.first?[1] ?? 0, points[0].y, accuracy: 0.05)
            XCTAssertEqual(saved.points.last?[0] ?? 0, points[1].x, accuracy: 0.05)
            XCTAssertEqual(saved.points.last?[1] ?? 0, points[1].y, accuracy: 0.05)
            XCTAssertEqual(saved.size, 4, accuracy: 0.01)
            let bounds = try XCTUnwrap(DrawingSelection.bounds([saved]))
            XCTAssertEqual(bounds.minX, min(points[0].x, points[1].x) - 2, accuracy: 0.05)
            XCTAssertEqual(bounds.maxY, max(points[0].y, points[1].y) + 2, accuracy: 0.05)
        }
        XCTAssertEqual(wordIDs.count, 3); XCTAssertTrue(queued.isEmpty)
        let start = CGPoint(x: area.frame.minX + 20, y: area.inkOrigin.y + 60)
        layer.began(start); layer.moved(CGPoint(x: start.x + 50, y: start.y + 2)); layer.ended()
        model.strokeOps.drain()
        let op = try XCTUnwrap(queued.last)
        XCTAssertEqual(model.strokeOps.state(of: op.id), .committed)
        let page = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        let saved = try XCTUnwrap(page.strokes.first)
        XCTAssertEqual(page.width, 1300)
        XCTAssertEqual(saved.points.first?[0] ?? 0, 40, accuracy: 0.1)
        XCTAssertEqual(saved.points.last?[0] ?? 0, 140, accuracy: 0.1)
        XCTAssertEqual(DrawingSelection.bounds([saved]), CGRect(x: 36, y: 116, width: 108, height: 12))
        XCTAssertEqual(saved.size * 650 / Double(page.width), 4, accuracy: 0.01)
    }

    func testOverflowMarkerRedrawsAtTheActualPenPointsAfterQueueAndRelayout() throws {
        for widerLaterPage in [false, true] {
            let leaf = try actions.addLeaf(StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2))
            try actions.writeLeaf(leaf, page: "source", baseline: [], drawing: DrawingData(width: 1300, height: 6000, paper: "grid", strokes: []))
            let wide = DrawingData(width: 2600, height: 700, paper: "lined", strokes: [])
            if widerLaterPage { try actions.writeLeaf(leaf, page: "later", baseline: [], drawing: wide) }
            var blocks = model.leafBlocks(book: "Example", chapter: 1).filter { $0.leafUID == leaf.uid }
            var g = try geometry(fontSize: 20, width: 650, blocks: blocks)
            let layer = PageWritingLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 5000))
            layer.geometry = retainedGeometry(g)
            var spec = PageWritingSpec(key: "before", blocks: blocks, lane: false, laneGap: 16, laneWidth: 0,
                lineEms: 1.52, editable: true, fingerDraws: false, dark: false, onEvent: { _ in })
            layer.update(spec); layer.relayout()
            let origin = try XCTUnwrap(layer.targets()?.areas.first).inkOrigin
            let path = DrawingData.Stroke(tool: "marker", color: "gold", size: 40,
                points: [[1200, 5920, 0.5], [1250, 6100, 0.5]])
            let expected = path.points.map { CGPoint(x: origin.x + $0[0] * 0.5, y: origin.y + $0[1] * 0.5) }
            let op = StrokeOp(target: .leaf(uid: leaf.uid, page: "source"), change: .add([path]), lineEms: 1.52)
            model.strokeOps.add(op); model.strokeOps.drain()
            XCTAssertEqual(model.strokeOps.state(of: op.id), .committed)
            let pages = actions.leafPages(leaf)
            let tail = try XCTUnwrap(pages.first { $0.0 != "source" && $0.0 != "later" })
            XCTAssertEqual(pages.prefix(2).map { $0.0 }, ["source", tail.0], "overflow is inserted immediately after its source")
            if widerLaterPage { XCTAssertEqual(pages.last?.1, wide) }
            blocks = model.leafBlocks(book: "Example", chapter: 1).filter { $0.leafUID == leaf.uid }
            g = try geometry(fontSize: 20, width: 650, blocks: blocks)
            layer.geometry = retainedGeometry(g)
            spec.blocks = blocks; spec.key = "after"; layer.update(spec); layer.relayout()
            let areas = try XCTUnwrap(layer.targets()?.areas)
            var drawn: [DrawingData.Stroke] = []
            for (uid, page) in pages where uid != "later" {
                let at = try XCTUnwrap(areas.first { $0.pageUID == uid })
                XCTAssertEqual(page.width, 1300); XCTAssertEqual(page.paper, "grid")
                XCTAssertNoThrow(try DrawingFormat.checked(page))
                drawn += page.strokes.map { stroke in
                    var shown = stroke; shown.size *= 0.5
                    shown.points = stroke.points.map { [Double(at.inkOrigin.x) + $0[0] * 0.5, Double(at.inkOrigin.y) + $0[1] * 0.5, $0[2]] }
                    XCTAssertEqual(shown.size, 20, accuracy: 0.01)
                    return shown
                }
            }
            XCTAssertEqual(drawn.first?.points.first?[1] ?? 0, expected[0].y, accuracy: 0.1)
            XCTAssertEqual(drawn.last?.points.last?[1] ?? 0, expected[1].y, accuracy: 0.1)
            XCTAssertEqual(drawn.last?.points.last?[0] ?? 0, expected[1].x, accuracy: 0.1)
            XCTAssertEqual(drawn.first?.points.last, drawn.last?.points.first, "the split meets at the actual laid-out page origins")
            let bounds = try XCTUnwrap(DrawingSelection.bounds(drawn))
            XCTAssertEqual(bounds, CGRect(x: expected[0].x - 10, y: expected[0].y - 10, width: 45, height: 110))
            var taller = tail.1; taller.height = 800
            try actions.writeLeaf(leaf, page: tail.0, baseline: actions.leafElements(leaf, page: tail.0), drawing: taller)
            XCTAssertEqual(actions.leafPageGeometries(leaf)[tail.0]?.continuationOf, "source", "a settings-only save retains the immutable join")
            let archive = try StudyExport.data(container.mainContext)
            let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            _ = try WebImport.run(archive, context: restored.mainContext, library: library)
            let there = StudyActions(context: restored.mainContext)
            let restoredLeaf = try XCTUnwrap(there.leaf(leaf.uid))
            XCTAssertEqual(there.leafPages(restoredLeaf).map { $0.0 }, pages.map { $0.0 })
            XCTAssertEqual(there.leafPageGeometries(restoredLeaf), actions.leafPageGeometries(leaf), "every geometry field round-trips exactly")
        }
    }

    func testSeparateContinuationLiftsPaintBothPathsWithoutPaperCoveringEarlierInk() throws {
        let cg = try XCTUnwrap(CGContext(data: nil, width: 650, height: 100, bitsPerComponent: 8, bytesPerRow: 650 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        cg.setFillColor(gray: 1, alpha: 1); cg.fill(CGRect(x: 0, y: 0, width: 650, height: 100))
        for (index, color) in ["#ff0000", "#0000ff"].enumerated() {
            let stroke = DrawingData.Stroke(tool: "pen", color: color, size: 20,
                points: [[100 + Double(index) * 300, 60, 0.5], [200 + Double(index) * 300, 60, 0.5]])
            let data = DrawingData(width: 1300, height: 200, paper: "grid", strokes: [stroke])
            let view = WritingBlockView(uid: "part-\(index)"); view.frame = CGRect(x: 0, y: 0, width: 650, height: 100)
            let b = PageWritings.Block(uid: view.uid, place: .room, start: 2, end: 2, height: 200,
                drawing: try DrawingFormat.encode(data), leafUID: "leaf", pageUID: view.uid, leafWidth: 1300, leafContinuationOf: "source")
            view.show(b, em: 20, lineHeight: 30, lineEms: 1.5, dark: false)
            let picture = try XCTUnwrap(view.subviews.compactMap { $0 as? NSImageView }.first)
            let art = try XCTUnwrap(picture.layer?.sublayers?.compactMap { $0 as? LeafArtLayer }.first)
            art.draw(in: cg)
            XCTAssertEqual(stroke.size * 650 / Double(data.width), 10)
            let bounds = try XCTUnwrap(DrawingSelection.bounds([stroke]))
            XCTAssertEqual(bounds.width * 0.5, 60); XCTAssertEqual(bounds.height * 0.5, 10)
        }
        let bytes = try XCTUnwrap(cg.data).assumingMemoryBound(to: UInt8.self)
        var red = 0, blue = 0
        for i in stride(from: 0, to: 650 * 100 * 4, by: 4) {
            if bytes[i] > 200 && bytes[i+1] < 80 && bytes[i+2] < 80 { red += 1 }
            if bytes[i+2] > 200 && bytes[i+1] < 80 && bytes[i] < 80 { blue += 1 }
        }
        XCTAssertGreaterThan(red, 100, "a later continuation's paper must not cover an earlier lift")
        XCTAssertGreaterThan(blue, 100)
    }

    /// Draw the actual tiled art, clipped to each picture's real frame, in a small viewport
    /// across the join. AppKit gives the tile a y-up context; the image buffer is y-down here.
    private func paintedLeafJoin(_ leaf: WritingLeaf) throws -> [UInt8] {
        let blocks = model.leafBlocks(book: "Example", chapter: 1).filter { $0.leafUID == leaf.uid }
        let g = try geometry(fontSize: 20, width: 650, blocks: blocks)
        let layer = PageWritingLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 5000))
        layer.geometry = retainedGeometry(g)
        let spec = PageWritingSpec(key: UUID().uuidString, blocks: blocks, lane: false, laneGap: 16, laneWidth: 0,
            lineEms: 1.52, editable: true, fingerDraws: false, dark: false, onEvent: { _ in })
        layer.update(spec); layer.relayout()
        let areas = try XCTUnwrap(layer.targets()?.areas)
        let first = try XCTUnwrap(areas.first)
        let top = first.inkOrigin.y + 5880 * 0.5
        let cg = try XCTUnwrap(CGContext(data: nil, width: 400, height: 160, bitsPerComponent: 8, bytesPerRow: 400 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        cg.setFillColor(gray: 1, alpha: 1); cg.fill(CGRect(x: 0, y: 0, width: 400, height: 160))
        for b in blocks {
            let area = try XCTUnwrap(areas.first { $0.pageUID == b.pageUID })
            let view = try XCTUnwrap(layer.subviews.compactMap { $0 as? WritingBlockView }.first { $0.uid == b.uid })
            let picture = try XCTUnwrap(view.subviews.compactMap { $0 as? NSImageView }.first)
            let art = try XCTUnwrap(picture.layer?.sublayers?.compactMap { $0 as? LeafArtLayer }.first)
            cg.saveGState()
            cg.translateBy(x: area.inkOrigin.x - first.inkOrigin.x, y: area.inkOrigin.y - top)
            cg.clip(to: art.bounds)
            if !art.contentsAreFlipped() { cg.translateBy(x: 0, y: art.bounds.height); cg.scaleBy(x: 1, y: -1) }
            art.draw(in: cg)
            cg.restoreGState()
        }
        return Array(UnsafeBufferPointer(start: try XCTUnwrap(cg.data).assumingMemoryBound(to: UInt8.self), count: 400 * 160 * 4))
    }

    private func darkPixels(_ pixels: [UInt8], rows: Range<Int>) -> Int {
        rows.reduce(0) { count, y in
            count + (0..<400).filter { x in
                let i = (y * 400 + x) * 4
                return pixels[i] < 100 && pixels[i + 1] < 100 && pixels[i + 2] < 100
            }.count
        }
    }

    func testExistingLeafTextOverflowStillPaintsAfterAnInkContinuationArrives() throws {
        let leaf = try actions.addLeaf(StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2))
        var source = DrawingData(width: 1300, height: 6000, paper: "plain", strokes: [])
        source.texts = [.init(x: 100, y: 5900, width: 700, size: 20, color: "ink",
            text: "First line\nSecond line\nThird line\nFourth line\nFifth line\nSixth line\nSeventh line\nEighth line")]
        XCTAssertEqual(DrawingTexts.bounds(source.texts[0]), CGRect(x: 84, y: 5884, width: 732, height: 232))
        let original = try actions.writeLeaf(leaf, page: "source", baseline: [], drawing: source)
        let before = try paintedLeafJoin(leaf)
        XCTAssertGreaterThan(darkPixels(before, rows: 60..<130), 50, "the lower lines really painted before the join")
        let path = DrawingData.Stroke(tool: "pen", color: "blue", size: 8, points: [[1100, 5920, 0.5], [1150, 6100, 0.5]])
        let op = StrokeOp(target: .leaf(uid: leaf.uid, page: "source"), change: .add([path]), lineEms: 1.52)
        model.strokeOps.add(op); model.strokeOps.drain()
        XCTAssertEqual(model.strokeOps.state(of: op.id), .committed)
        let after = try paintedLeafJoin(leaf)
        XCTAssertEqual(after, before, "the actual picture clip must not remove existing text below y6000")
        XCTAssertTrue(Set(original.map(\.id)).isSubset(of: Set(actions.leafElements(leaf).map(\.id))), "show old overflow without rewriting its identities")
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.count, 2)
        XCTAssertEqual(pages.map { $0.1.width }, [1300, 1300])
        XCTAssertEqual(pages.last?.1.strokes.first?.size ?? 0, 8)
        XCTAssertEqual((pages.last?.1.strokes.first?.size ?? 0) * 0.5, 4)
        XCTAssertEqual(pages.last?.1.strokes.first?.points.last, [1150, 100, 0.5])
        let tailBounds = try XCTUnwrap(pages.last.flatMap { DrawingSelection.bounds($0.1.strokes) })
        XCTAssertEqual(tailBounds.maxX, 1154); XCTAssertEqual(tailBounds.minY, -4); XCTAssertEqual(tailBounds.maxY, 104)
    }

    func testTypedLeafLinesContinueByRenderedBoundsAndPaintAtTheirOriginalPositions() throws {
        let leaf = try actions.addLeaf(StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2))
        let words = "First  line\nSecond line\nThird line\nFourth line\nFifth line\nSixth line\nSeventh line\nEighth line"
        var source = DrawingData(width: 1300, height: 6000, paper: "plain", strokes: [])
        let original = DrawingData.Text(x: 100, y: 5900, width: 700, size: 20, color: "ink", text: words)
        source.texts = [original]
        let baseline = try actions.writeLeaf(leaf, page: "source", baseline: [], drawing: source)
        let expected = try paintedLeafJoin(leaf)
        source.texts = []
        _ = try actions.writeLeaf(leaf, page: "source", baseline: baseline, drawing: source)
        try actions.typeOnLeaf(leaf, page: "source", point: CGPoint(x: 100, y: 5900), text: words)
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.count, 2, "the box's lower rendered lines need a new named page even though its origin is below 6000")
        XCTAssertEqual(pages.flatMap { $0.1.texts }.map(\.text).joined(), words, "keep spaces and newlines exactly, not just the displayed words")
        XCTAssertEqual(pages.map { $0.1.width }, [1300, 1300]); XCTAssertEqual(pages.map { $0.1.paper }, ["plain", "plain"])
        let last = try XCTUnwrap(pages.last)
        XCTAssertNotEqual(last.0, "source")
        XCTAssertEqual(actions.leafPageGeometries(leaf)[last.0]?.continuationOf, "source")
        XCTAssertTrue(last.1.texts.first?.text.contains("Fifth line") == true)
        XCTAssertEqual(last.1.texts.first?.y, 0)
        for (_, drawing) in pages {
            XCTAssertNoThrow(try DrawingFormat.checked(drawing))
            for text in drawing.texts { XCTAssertEqual(text.size * 650 / Double(drawing.width), 10) }
        }
        let painted = try paintedLeafJoin(leaf)
        XCTAssertEqual(painted, expected, "all eight lines paint at the same screen points after pagination")
        XCTAssertGreaterThan(darkPixels(painted, rows: 60..<130), 50)
    }

    func testWrappedLeafTextAndBlankLinesKeepEveryCharacterAcrossPageJoins() throws {
        let samples = [String(repeating: "A  wrapped word ", count: 90),
            "Leading word\n" + String(repeating: "\n", count: 12),
            String(repeating: "\n", count: 12) + "Last  word\n",
            "Unicode 🖊️ words café\n" + String(repeating: "A word ", count: 80)]
        for words in samples {
            let leaf = try actions.addLeaf(StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2))
            var source = DrawingData(width: 1300, height: 6000, paper: "plain", strokes: [])
            source.texts = [.init(x: 100, y: 5990, width: 700, size: 20, color: "ink", text: words)]
            let original = try actions.writeLeaf(leaf, page: "source", baseline: [], drawing: source)
            let expected = try paintedLeafJoin(leaf)
            source.texts = []; _ = try actions.writeLeaf(leaf, page: "source", baseline: original, drawing: source)
            try actions.typeOnLeaf(leaf, page: "source", point: CGPoint(x: 100, y: 5990), text: words)
            let pages = actions.leafPages(leaf)
            XCTAssertGreaterThan(pages.count, 1)
            XCTAssertEqual(pages.flatMap { $0.1.texts }.map(\.text).joined(), words)
            XCTAssertEqual(try paintedLeafJoin(leaf), expected, "wrapping, blank lines and a line straddling 6000 paint at the same screen coordinates")
            for (_, drawing) in pages {
                XCTAssertEqual(drawing.width, 1300)
                if !drawing.texts.isEmpty { XCTAssertNoThrow(try DrawingFormat.checked(drawing)) }
                for text in drawing.texts { XCTAssertEqual(text.size * 650 / Double(drawing.width), 10) }
            }
        }
    }

    func testCommandTypingPastThePageLimitKeepsItsFieldUntilTheNewPageSaves() throws {
        let leaf = try actions.addLeaf(StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2))
        try actions.writeLeaf(leaf, page: "source", baseline: [], drawing: DrawingData(width: 1300, height: 6000, paper: "grid", strokes: []))
        let blocks = model.leafBlocks(book: "Example", chapter: 1)
        let g = try geometry(fontSize: 20, width: 650, blocks: blocks)
        let layer = PageWritingLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 5000))
        layer.geometry = retainedGeometry(g)
        var spec = PageWritingSpec(key: "typing", blocks: blocks, lane: false, laneGap: 16, laneWidth: 0,
            lineEms: 1.52, editable: true, fingerDraws: false, dark: false, onEvent: { _ in })
        spec.onLeaf = { [model = self.model!, container = self.container!] event in
            withExtendedLifetime(container) { model.leafEvent(event) }
        }
        layer.update(spec); layer.relayout()
        let block = try XCTUnwrap(layer.subviews.compactMap { $0 as? WritingBlockView }.first)
        let entry = try XCTUnwrap(block.subviews.compactMap { $0 as? LeafTyping }.first)
        entry.onType(CGPoint(x: 50, y: 3040)) // the same handler as Command-click, drawing y6080
        let field = try XCTUnwrap(layer.subviews.compactMap { $0 as? TypingField }.first)
        field.stringValue = "Words beyond the page stay whole"
        defer { _ = field.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))) }
        StudyActions.failSaves = true
        _ = field.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        StudyActions.failSaves = false
        XCTAssertTrue(field.superview === layer, "a refused save must leave the draft available for Return again")
        XCTAssertEqual(field.stringValue, "Words beyond the page stay whole")
        XCTAssertEqual(actions.leafPages(leaf).count, 1, "the failed continuation rolls back")
        field.removeFromSuperview() // a chapter tile/window can go while its save is refused
        TypingField.retryUnsaved()
        _ = field.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        XCTAssertNil(field.superview)
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.count, 2)
        let tail = try XCTUnwrap(pages.last?.1)
        XCTAssertEqual(tail.width, 1300); XCTAssertEqual(tail.paper, "grid")
        let text = try XCTUnwrap(tail.texts.first)
        XCTAssertEqual(text.text, "Words beyond the page stay whole")
        XCTAssertEqual(text.x, 100); XCTAssertEqual(text.y, 80); XCTAssertEqual(text.size * 650 / Double(tail.width), 10)
        XCTAssertNoThrow(try DrawingFormat.checked(tail))
        let newBlocks = model.leafBlocks(book: "Example", chapter: 1)
        let after = try geometry(fontSize: 20, width: 650, blocks: newBlocks)
        layer.geometry = retainedGeometry(after); spec.blocks = newBlocks; spec.key = "typed"; layer.update(spec); layer.relayout()
        let at = try XCTUnwrap(layer.targets()?.areas.last)
        let before = try XCTUnwrap(layer.targets()?.areas.first)
        XCTAssertEqual(at.inkOrigin.y + text.y * 0.5, before.inkOrigin.y + 3040, accuracy: 0.1)
        field.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification))
        XCTAssertEqual(actions.leafPages(leaf).flatMap { $0.1.texts }.count, 1)
    }

    func testInkStaysWithItsWordAtAnotherSizeAndWidth() throws {
        // Drawn round “grace” at 18 points, 420 wide: anchored to it.
        let small = try geometry(fontSize: 18, width: 420)
        let grace = try glyphOrigin(small, verse: 2, offset: 18)
        let word = try XCTUnwrap(small.word(at: CGPoint(x: grace.x + 12, y: grace.y + 8)))
        XCTAssertEqual([word.verse, word.start, word.end], [2, 18, 23])
        let at = try XCTUnwrap(small.place(verse: 2, offset: 18))
        XCTAssertEqual(at.origin, grace)
        XCTAssertEqual(at.em, 18)
        let drawn = ScriptureInks.absolute(circle[0].points, origin: at.origin, em: at.em)
        // At 30 points in a column 220 wide, “grace” is elsewhere; the ink comes with it, larger.
        let large = try geometry(fontSize: 30, width: 220)
        let moved = try glyphOrigin(large, verse: 2, offset: 18)
        XCTAssertNotEqual(moved, grace, "the text reflowed")
        let there = try XCTUnwrap(large.place(verse: 2, offset: 18))
        XCTAssertEqual(there.origin, moved)
        XCTAssertEqual(there.em, 30)
        let redrawn = ScriptureInks.absolute(circle[0].points, origin: there.origin, em: there.em)
        for (a, b) in zip(drawn, redrawn) {
            XCTAssertEqual((a.x - grace.x) / 18, (b.x - moved.x) / 30, accuracy: 0.001)
            XCTAssertEqual((a.y - grace.y) / 18, (b.y - moved.y) / 30, accuracy: 0.001)
        }
        // A point between verses, or on a verse number, still finds a word of Scripture.
        XCTAssertNotNil(large.word(at: CGPoint(x: 30, y: 20)))
    }

    /// Poetry as lines (lane Data honest): ink stays with the one word it is anchored to, exactly as
    /// drawn, so a stroke under several words drawn on prose reaches past a word that moves to the next
    /// line. Said plainly in decision 147; the author had no ink in any poetry book when it shipped.
    func testInkUnderSeveralWordsKeepsItsWordWhenTheVerseBecomesLines() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        func laidOut(_ lines: [Int: [Int]]) throws -> InkGeometry {
            var extras = ChapterExtras()
            var nasb = NasbChapter()
            nasb.lines = lines
            extras.nasb = nasb
            let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 18, dark: false, extras: extras)
            let storage = NSTextStorage(attributedString: layout.text)
            let manager = NSLayoutManager()
            storage.addLayoutManager(manager)
            let box = NSTextContainer(size: CGSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
            manager.addTextContainer(box)
            manager.ensureLayout(for: box)
            storages.append(storage)
            return InkGeometry(layout: layout, manager: manager, container: box, origin: CGPoint(x: 28, y: 18))
        }
        // An underline drawn on prose under "Another phrase" (verse 2), anchored to "Another".
        let prose = try laidOut([:])
        let another = try XCTUnwrap(prose.place(verse: 2, offset: 0))
        let phrase = try glyphOrigin(prose, verse: 2, offset: 8)
        XCTAssertEqual(phrase.y, another.origin.y, accuracy: 1, "one line in prose")
        let reach = Double((phrase.x - another.origin.x) / another.em) + 3  // to past "phrase"
        let underline: [[Double]] = [[0, 1.1, 0.5], [reach, 1.1, 0.5]]
        // The verse as lines: "Another " / "phrase of grace." "Another" keeps the stroke, as drawn.
        let poem = try laidOut([2: [0, 8]])
        let here = try XCTUnwrap(poem.place(verse: 2, offset: 0))
        let drawn = ScriptureInks.absolute(underline, origin: here.origin, em: here.em)
        XCTAssertEqual(drawn[0].x, here.origin.x, accuracy: 0.01)
        let moved = try glyphOrigin(poem, verse: 2, offset: 8)
        XCTAssertGreaterThan(moved.y, here.origin.y + here.em / 2, "\"phrase\" went to the next line")
        XCTAssertGreaterThan(drawn[1].x, moved.x, "the stroke still runs where \"phrase\" was, on \"Another\"'s line")
        XCTAssertLessThan(drawn[1].y, moved.y, "so it isn't under \"phrase\" any more: the known cost, as a narrower window has")
    }

    /// Where each verse's lines are, for the glosses beside them (decision 80): from its first
    /// line's top to its last line's foot, in the view's points, in reading order.
    func testEachVersesSpanIsWhereItsLinesAre() throws {
        let g = try geometry(fontSize: 20, width: 220)
        let spans = g.verseSpans()
        XCTAssertEqual(Set(spans.keys), [1, 2, 4], "verse 3 is missing in the source: no words, no span")
        let one = try XCTUnwrap(spans[1]), two = try XCTUnwrap(spans[2]), four = try XCTUnwrap(spans[4])
        XCTAssertEqual(one.top, 18, "the first line, below the text's inset")
        XCTAssertGreaterThan(one.bottom - one.top, 20 * 1.52 * 1.5, "verse 1 runs over more than one line at this width")
        XCTAssertLessThanOrEqual(one.top, two.top)
        XCTAssertLessThan(two.top, four.top)
        for span in [one, two, four] { XCTAssertLessThan(span.top, span.bottom) }
        let start = try glyphOrigin(g, verse: 2, offset: 0)
        XCTAssertTrue(start.y >= two.top && start.y < two.bottom, "verse 2's first word is inside its span")
    }

    /// The glosses' column in the text view: made from the verses' spans, made again only when
    /// what it shows changes, and gone with the margin.
    func testTheMarginColumnIsMadeFromTheSpansAndKeptUntilItChanges() throws {
        let g = try geometry(fontSize: 20, width: 220)
        let layer = MarginLayer(frame: CGRect(x: 0, y: 0, width: 140, height: 600))
        layer.geometry = { g }
        var made: [[Int: VerseSpan]] = []
        func margin(_ key: String) -> ChapterMargin {
            ChapterMargin(gap: 16, width: 156, key: key) { spans, size, reuse in
                made.append(spans)
                XCTAssertEqual(size, CGSize(width: 140, height: 600))
                return reuse ?? NSView()
            }
        }
        layer.update(margin("a"))
        layer.relayout()
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(made[0], g.verseSpans())
        let shown = try XCTUnwrap(layer.subviews.first)
        XCTAssertEqual(shown.frame, layer.bounds)
        layer.update(margin("a"))
        layer.relayout()
        XCTAssertTrue(layer.subviews.first === shown, "the same view, its contents redrawn")
        layer.update(nil)
        XCTAssertTrue(layer.isHidden)
        layer.relayout()
        XCTAssertTrue(layer.subviews.isEmpty)
    }

    /// The layer both apps draw with (the Mac's mouse and the iPad's Pencil call the same steps):
    /// a stroke across a word, kept the moment it lifts (lane N1; until then only once the pen
    /// paused), on that word, in the bar's colour; the go's next stroke joins the same mark, placed
    /// from its word; a stroke after the pause makes a new mark; the eraser touching the placed mark
    /// asks for it to go.
    func testTheLayerKeepsAStrokeOnItsWordAsItLiftsAndErasesIt() throws {
        let g = try geometry(fontSize: 20, width: 420)
        let grace = try glyphOrigin(g, verse: 2, offset: 18)
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 480, height: 400))
        layer.geometry = { g }
        var added: [(uid: String, verse: Int, start: Int, end: Int, strokes: [InkStroke])] = []
        var appended: [(uid: String, strokes: [InkStroke])] = []
        var erased: [String] = []
        layer.onEvent = { event in
            switch event {
            case let .add(uid, verse, start, end, strokes): added.append((uid, verse, start, end, strokes))
            case let .append(uid, strokes): appended.append((uid, strokes))
            case let .erase(id): erased.append(id)
            case .handwritingReference, .highlight, .eraseHighlights, .toggleEraser: XCTFail("not asked for")
            }
        }
        layer.update(ChapterInk(active: true, color: "blue"))
        // A slanting stroke across “grace”: ink on that word, as written, kept as it lifts.
        layer.began(CGPoint(x: grace.x - 4, y: grace.y + 2))
        for x in stride(from: grace.x, through: grace.x + 50, by: 5) { layer.moved(CGPoint(x: x, y: grace.y + 2 + (x - grace.x) * 0.5)) }
        layer.ended()
        let mark = try XCTUnwrap(added.first, "kept the moment the pen lifts")
        XCTAssertEqual([mark.verse, mark.start, mark.end], [2, 18, 23], "across “grace”: on “grace”")
        XCTAssertEqual(mark.strokes.map(\.color), ["blue"])
        XCTAssertEqual(mark.strokes[0].points[0][0], -0.2, accuracy: 0.001, "4 points left of the word at 20 points: -0.2 em")
        // A level stroke under it at once: the same go, added to the same mark from the same word,
        // as written (decision 106: never made an underline).
        layer.began(CGPoint(x: grace.x - 4, y: grace.y + 22))
        for x in stride(from: grace.x, through: grace.x + 50, by: 5) { layer.moved(CGPoint(x: x, y: grace.y + 23)) }
        layer.ended()
        XCTAssertEqual(added.count, 1, "no second mark")
        XCTAssertEqual(appended.map(\.uid), [mark.uid], "added to the go's mark")
        XCTAssertEqual(appended[0].strokes[0].points[0][1], 1.1, accuracy: 0.001, "22 points below the word's top at 20 points: 1.1 em")
        // After the pause, a new go: a new mark.
        RunLoop.current.run(until: Date().addingTimeInterval(ScriptureInks.pause + 0.1))
        layer.began(CGPoint(x: grace.x - 4, y: grace.y + 30))
        for x in stride(from: grace.x, through: grace.x + 40, by: 5) { layer.moved(CGPoint(x: x, y: grace.y + 31)) }
        layer.ended()
        XCTAssertEqual(added.count, 2, "a new go, a new mark")
        XCTAssertNotEqual(added[1].uid, mark.uid)
        // Placed, then erased by a touch on it.
        layer.update(ChapterInk(inks: [PlacedInk(id: "m1", verse: 2, offset: 18, strokes: mark.strokes)], active: true, erasing: true))
        layer.began(CGPoint(x: grace.x + 20, y: grace.y + 25))
        XCTAssertEqual(erased, [], "asked for once the eraser lifts")
        layer.ended()
        XCTAssertEqual(erased, ["m1"])
        XCTAssertEqual(added.count, 2, "the eraser draws nothing")
    }

    /// Each PencilKit stroke keeps the page as it was when it began, even when the next one begins
    /// before it's handed over: matched by when it began, never another's, and taking one leaves the
    /// next. Codex's second review of the N1 branch: one shared snapshot, overwritten by the next
    /// stroke's begin and cleared by the last one's hand-off.
    func testEachPencilKitStrokeKeepsItsOwnBeginning() throws {
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        let start = Date()
        var a = layer.snapshot(at: nil), b = layer.snapshot(at: nil)
        a.generation = 1; a.at = start
        b.generation = 2; b.at = start.addingTimeInterval(0.4)
        layer.canvasStrokeBegins(a)
        layer.canvasStrokeBegins(b)
        XCTAssertEqual(layer.canvasBegun(for: start.addingTimeInterval(0.01))?.generation, 1, "the first stroke's own")
        XCTAssertEqual(layer.canvasBegun(for: b.at.addingTimeInterval(0.01))?.generation, 2, "the second's, still there")
        XCTAssertNil(layer.canvasBegun(for: start.addingTimeInterval(5)), "none for a stroke begun at no time kept")
    }

    /// A stroke ends as it began: the Eraser chosen with the pen down (the other hand on the bar)
    /// leaves this stroke a pen's, kept on its word, and the text's waiting update runs. Codex's
    /// second review of the N1 branch: the lift went to the eraser, the pen's stroke stayed open and
    /// the text held still behind it.
    func testTheEraserChosenMidStrokeLeavesThatStrokeAPensAndFreesTheText() throws {
        let g = try geometry(fontSize: 20, width: 420)
        let grace = try glyphOrigin(g, verse: 2, offset: 18)
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 480, height: 400))
        layer.geometry = { g }
        var added = 0
        layer.onEvent = { if case .add = $0 { added += 1 } }
        layer.update(ChapterInk(active: true, color: "blue"))
        layer.began(CGPoint(x: grace.x, y: grace.y + 2))
        for x in stride(from: grace.x + 4, through: grace.x + 40, by: 4) { layer.moved(CGPoint(x: x, y: grace.y + 3)) }
        var ran = false
        layer.whenIdle = { ran = true }
        layer.update(ChapterInk(active: true, erasing: true))
        layer.ended()
        XCTAssertEqual(added, 1, "kept as the pen's stroke")
        XCTAssertFalse(layer.strokeUnderWay, "no stroke left under way")
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(ran, "the waiting update ran")
    }

    /// The eraser's go is a stroke under way too: the text keeps still under it, so the highlights
    /// it rubs out are the words it went over (data-safety review of N1).
    func testAnEraserGoCountsAsAStrokeUnderWay() throws {
        let g = try geometry(fontSize: 20, width: 420)
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 480, height: 400))
        layer.geometry = { g }
        layer.update(ChapterInk(active: true, erasing: true))
        layer.began(CGPoint(x: 100, y: 60))
        XCTAssertTrue(layer.strokeUnderWay, "erasing")
        layer.ended()
        XCTAssertFalse(layer.strokeUnderWay)
    }

    /// With the Pen off the Mac's margin shows writing and types lines: its eraser doesn't reach the
    /// writing there, kept or waiting (the UX review of N1). With the Pen on the page is written on
    /// (lane Write on the Bible) and it does, Undo bringing it back.
    func testTheEraserReachesWritingOnlyWhereThePageIsWrittenOn() throws {
        let g = try geometry(fontSize: 20, width: 420)
        let span = try XCTUnwrap(g.verseSpans()[2])
        let writing = PageWritingLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 600))
        writing.geometry = { g }
        var spec = PageWritingSpec(key: "k", blocks: [], lane: true, laneGap: 16, laneWidth: 250, lineEms: 1.52, editable: false,
                                   fingerDraws: false, at: PageWritingWhere(book: "Example", chapter: 1, noteUID: nil), dark: false,
                                   onEvent: { _ in })
        spec.opState = { _ in .queued }
        writing.update(spec)
        writing.relayout()
        let x = g.origin.x + g.container.size.width + 40, y = span.top + 8
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[Double(x), Double(y), 0.5], [Double(x) + 80, Double(y), 0.5]])
        let op = UUID()
        writing.showWritten(op, target: "s", strokes: [stroke], scale: 2, lane: true)
        XCTAssertTrue(writing.pendingUnder(CGPoint(x: x + 20, y: y), reach: 3).isEmpty, "not on the Mac")
        spec.editable = true
        writing.update(spec)
        XCTAssertEqual(writing.pendingUnder(CGPoint(x: x + 20, y: y), reach: 3), [op], "where the page is written on")
        // Another chapter: the stroke written on this one isn't there (data-safety review of N1: it
        // followed the page and the eraser there took it off this chapter's record).
        spec.at = PageWritingWhere(book: "Example", chapter: 2, noteUID: nil)
        writing.update(spec)
        XCTAssertTrue(writing.pendingUnder(CGPoint(x: x + 20, y: y), reach: 3).isEmpty, "not on another chapter")
    }

    /// The eraser takes writing still waiting to be kept (its picture on the page): hidden at once,
    /// and asked to go when the eraser lifts (StrokeOpQueue.erase keeps it, then takes it off).
    /// Codex's review of the N1 branch: the eraser looked only at kept strokes, so a waiting one
    /// stayed (the debug builds' commit hold; a save that failed kept it waiting for good).
    func testTheEraserTakesWritingStillWaitingToBeKept() throws {
        let g = try geometry(fontSize: 20, width: 420)
        let span = try XCTUnwrap(g.verseSpans()[2])
        let ink = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 600))
        ink.geometry = { g }
        let writing = PageWritingLayer(frame: ink.frame)
        writing.geometry = { g }
        ink.writing = writing
        var waiting: [StrokeOp] = []
        var erased: [Set<UUID>] = []
        var spec = PageWritingSpec(key: "k", blocks: [], lane: true, laneGap: 16, laneWidth: 250, lineEms: 1.52, editable: true,
                                   fingerDraws: false, at: PageWritingWhere(book: "Example", chapter: 1, noteUID: nil), dark: false,
                                   onEvent: { _ in })
        spec.onOp = { waiting.append($0) }
        spec.pendingOps = { waiting }
        var passes: [UUID?] = []
        spec.erasePending = { ids, _, pass in erased.append(ids); passes.append(pass) }
        writing.update(spec)
        writing.relayout()
        ink.update(ChapterInk(active: true, color: "blue"))
        let laneX = g.origin.x + g.container.size.width + 16, y = span.top + 6
        ink.began(CGPoint(x: laneX + 10, y: y))
        for x in stride(from: laneX + 15, through: laneX + 120, by: 15) { ink.moved(CGPoint(x: x, y: y + 2)) }
        ink.ended()
        let op = try XCTUnwrap(waiting.first, "written, waiting")
        // The eraser across it, before it's kept.
        ink.update(ChapterInk(active: true, erasing: true))
        ink.began(CGPoint(x: laneX + 60, y: y - 8))
        for dy in stride(from: CGFloat(-6), through: 12, by: 3) { ink.moved(CGPoint(x: laneX + 60, y: y + dy)) }
        XCTAssertTrue(writing.pendingUnder(CGPoint(x: laneX + 60, y: y + 1), reach: 3).isEmpty, "hidden at once")
        ink.ended()
        XCTAssertEqual(erased, [[op.id]], "asked to go when the eraser lifts")
        XCTAssertNotNil(passes.first ?? nil, "as one eraser pass (one Undo step)")
    }

    // MARK: Lane Write on the Bible (the Mac's Pen in the margin)

    /// A margin stroke is kept where it began even when the margin goes before the lift (a tile
    /// narrowed, the Pen turned off): the page's writing as it was is kept with the stroke. Codex's
    /// plan review of lane Write on the Bible: `write` read the live spec and dropped the stroke.
    func testAMarginStrokeIsKeptWhereItBeganWhenTheMarginGoesBeforeTheLift() throws {
        let g = try geometry(fontSize: 20, width: 420)
        let span = try XCTUnwrap(g.verseSpans()[2])
        let ink = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 600))
        ink.geometry = { g }
        let writing = PageWritingLayer(frame: ink.frame)
        writing.geometry = { g }
        ink.writing = writing
        var ops: [StrokeOp] = []
        var spec = PageWritingSpec(key: "k", blocks: [], lane: true, laneGap: 16, laneWidth: 250, lineEms: 1.52, editable: true,
                                   fingerDraws: false, at: PageWritingWhere(book: "Example", chapter: 1, noteUID: nil), dark: false,
                                   onEvent: { _ in })
        spec.onOp = { ops.append($0) }
        spec.pendingOps = { ops }
        writing.update(spec)
        writing.relayout()
        ink.update(ChapterInk(active: true, color: "blue"))
        let laneX = g.origin.x + g.container.size.width + 16, y = span.top + 6
        ink.began(CGPoint(x: laneX + 10, y: y))
        for x in stride(from: laneX + 15, through: laneX + 120, by: 15) { ink.moved(CGPoint(x: x, y: y + 2)) }
        writing.update(nil)  // the margin went (a narrower tile)
        ink.ended()
        let op = try XCTUnwrap(ops.first, "kept, though the margin went before the lift")
        guard case let .newSection(_, book, chapter, verse, _, _, _) = op.target else { return XCTFail("a new section: \(op.target)") }
        XCTAssertEqual("\(book) \(chapter):\(verse)", "Example 1:2", "beside the verse it was written at")
        guard case let .add(strokes) = op.change, let stroke = strokes.first else { return XCTFail("its stroke: \(op.change)") }
        let xs = stroke.points.map { $0[0] }
        XCTAssertGreaterThan(xs.max()! - xs.min()!, 0, "as wide as drawn, not a tick at x 0")
        XCTAssertEqual(ops.count, 1)
    }

    /// Glosses turned off with the writing margin on leave the page at once: the empty lane's column
    /// is a view of its own, never the glosses' view it showed before (found checking lane Write on the
    /// Bible on the iPad: the switch went off and the cross references stayed).
    func testTheEmptyLaneNeverKeepsTheGlossesView() {
        final class Glosses: InkBaseView {}
        let glosses = Glosses(frame: .zero)
        XCTAssertFalse(PageWritingLayer.emptyLane(reuse: glosses) === glosses, "the glosses' view isn't kept")
        let empty = PageWritingLayer.emptyLane(reuse: nil)
        XCTAssertTrue(PageWritingLayer.emptyLane(reuse: empty) === empty, "an empty column is kept")
    }

    #if os(macOS)
    /// Quitting with the mouse down keeps the stroke and saves every waiting op there and then; an
    /// eraser pass begun first is kept too (Codex's branch review: the stroke was only queued, and an
    /// eraser begun first had no quit handling).
    func testQuittingMidStrokeKeepsAndSavesTheStrokeAndAnEraserPass() throws {
        let g = try geometry(fontSize: 20, width: 420)
        let span = try XCTUnwrap(g.verseSpans()[2])
        let ink = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 600))
        ink.geometry = { g }
        let writing = PageWritingLayer(frame: ink.frame)
        writing.geometry = { g }
        ink.writing = writing
        var ops: [StrokeOp] = [], drained = 0, erased: [Set<UUID>] = []
        var spec = PageWritingSpec(key: "k", blocks: [], lane: true, laneGap: 16, laneWidth: 250, lineEms: 1.52, editable: true,
                                   fingerDraws: false, at: PageWritingWhere(book: "Example", chapter: 1, noteUID: nil), dark: false,
                                   onEvent: { _ in })
        spec.onOp = { ops.append($0) }
        spec.pendingOps = { ops }
        spec.drain = { drained += 1 }
        spec.erasePending = { ids, _, _ in erased.append(ids) }
        writing.update(spec)
        writing.relayout()
        ink.update(ChapterInk(active: true, color: "blue"))
        let laneX = g.origin.x + g.container.size.width + 16, y = span.top + 6
        ink.began(CGPoint(x: laneX + 10, y: y))
        for x in stride(from: laneX + 15, through: laneX + 120, by: 15) { ink.moved(CGPoint(x: x, y: y + 2)) }
        ink.keepBeforeQuitting()
        XCTAssertEqual(ops.count, 1, "the stroke kept")
        XCTAssertEqual(drained, 1, "and saved there and then")
        ink.ended()
        XCTAssertEqual(ops.count, 1, "once")
        // An eraser pass begun first, over that stroke, then a quit.
        ink.update(ChapterInk(active: true, erasing: true))
        ink.began(CGPoint(x: laneX + 60, y: y - 8))
        for dy in stride(from: CGFloat(-6), through: 12, by: 3) { ink.moved(CGPoint(x: laneX + 60, y: y + dy)) }
        ink.keepBeforeQuitting()
        XCTAssertEqual(erased.count, 1, "the eraser's pass kept")
        XCTAssertEqual(drained, 2)
    }
    #endif

    /// The Mac's Pen turned off with the mouse down keeps the stroke under way at once, as drawn, and
    /// the mouse-up after it keeps nothing more (Codex's plan review: only the lift kept it).
    func testThePenTurnedOffMidStrokeKeepsTheStrokeOnce() throws {
        let g = try geometry(fontSize: 20, width: 420)
        let span = try XCTUnwrap(g.verseSpans()[2])
        let ink = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 600))
        ink.geometry = { g }
        let writing = PageWritingLayer(frame: ink.frame)
        writing.geometry = { g }
        ink.writing = writing
        var ops: [StrokeOp] = []
        var spec = PageWritingSpec(key: "k", blocks: [], lane: true, laneGap: 16, laneWidth: 250, lineEms: 1.52, editable: true,
                                   fingerDraws: false, at: PageWritingWhere(book: "Example", chapter: 1, noteUID: nil), dark: false,
                                   onEvent: { _ in })
        spec.onOp = { ops.append($0) }
        spec.pendingOps = { ops }
        writing.update(spec)
        writing.relayout()
        ink.update(ChapterInk(active: true, color: "blue"))
        let laneX = g.origin.x + g.container.size.width + 16, y = span.top + 6
        ink.began(CGPoint(x: laneX + 10, y: y))
        for x in stride(from: laneX + 15, through: laneX + 120, by: 15) { ink.moved(CGPoint(x: x, y: y + 2)) }
        ink.update(ChapterInk(active: false, color: "blue"))
        #if os(macOS)
        XCTAssertEqual(ops.count, 1, "kept when the Pen went off")
        #endif
        ink.ended()  // the mouse-up after it
        XCTAssertEqual(ops.count, 1, "kept once")
    }

    /// Writing the eraser took stays hidden only while its erasing waits to be kept: let go before
    /// it's kept (Undo, or refused), it shows again (Codex's second review of the N1 follow-up: it
    /// stayed hidden though the record still held it).
    func testErasedWritingStaysHiddenOnlyWhileItsErasingWaits() throws {
        let g = try geometry(fontSize: 20, width: 420)
        let writing = PageWritingLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 600))
        writing.geometry = { g }
        let kept = PageWritings.asKept([DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 10, 0.5], [60, 12, 0.5]])])
        let drawing = try PageWritings.encoded(kept)
        var waiting: [StrokeOp] = []
        var spec = PageWritingSpec(key: "k", blocks: [PageWritings.Block(uid: "m", place: .margin, start: 2, end: 2, height: 3, drawing: drawing)],
                                   lane: true, laneGap: 16, laneWidth: 250, lineEms: 1.52, editable: true, fingerDraws: false,
                                   at: PageWritingWhere(book: "Example", chapter: 1, noteUID: nil), dark: false, onEvent: { _ in })
        spec.pendingOps = { waiting }
        writing.update(spec)
        writing.relayout()
        XCTAssertEqual(writing.shownStrokes("m"), kept)
        writing.hide(kept, in: "m")
        XCTAssertTrue(writing.shownStrokes("m").isEmpty, "hidden at once")
        waiting = [StrokeOp(target: .writing(uid: "m"), change: .remove(kept, seen: drawing), lineEms: 1.52)]
        writing.passEnded()
        XCTAssertTrue(writing.shownStrokes("m").isEmpty, "hidden while its erasing waits")
        writing.update(spec)
        XCTAssertTrue(writing.shownStrokes("m").isEmpty, "still, at the next update")
        waiting = []
        writing.update(spec)
        XCTAssertEqual(writing.shownStrokes("m"), kept, "its erasing let go: shown again")
    }

    /// The text reflowing (another width) ends a go: the next stroke makes a new mark placed from
    /// where its word is now, never added to the old one from where the word was. And a stroke during
    /// which the text reflowed is kept on the word under its start as it was when it began, exactly as
    /// with nothing reflowing (its points are that layout's). Codex's review of the N1 branch: the go
    /// went on from the word's old place, and the word was looked up in the new layout at lift.
    func testAReflowEndsAGoAndAStrokeKeepsTheWordItBeganOn() throws {
        let wide = try geometry(fontSize: 20, width: 420), narrow = try geometry(fontSize: 20, width: 300)
        func layer(_ g: InkGeometry) -> (ScriptureInkLayer, () -> [InkEvent]) {
            let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 480, height: 900))
            var events: [InkEvent] = []
            layer.geometry = { g }
            layer.onEvent = { events.append($0) }
            layer.update(ChapterInk(active: true, color: "blue"))
            return (layer, { events })
        }
        let grace = try glyphOrigin(wide, verse: 2, offset: 18)
        func across(_ layer: ScriptureInkLayer, dy: CGFloat = 2, during: () -> Void = {}) {
            layer.began(CGPoint(x: grace.x + 1, y: grace.y + dy))
            during()
            for x in stride(from: grace.x + 3, through: grace.x + 40, by: 4) { layer.moved(CGPoint(x: x, y: grace.y + dy + 1)) }
            layer.ended()
        }
        // The go: a stroke, the text narrower, a stroke at once: a new mark.
        var g = wide
        let (a, aEvents) = layer(wide)
        a.geometry = { g }
        across(a)
        g = narrow
        a.relayout()
        let graceNow = try glyphOrigin(narrow, verse: 2, offset: 18)
        a.began(CGPoint(x: graceNow.x + 1, y: graceNow.y + 2))
        for x in stride(from: graceNow.x + 3, through: graceNow.x + 40, by: 4) { a.moved(CGPoint(x: x, y: graceNow.y + 3)) }
        a.ended()
        let kinds = aEvents().map { if case .add = $0 { "add" } else if case .append = $0 { "append" } else { "other" } }
        XCTAssertEqual(kinds, ["add", "add"], "a new mark after the reflow, not added to the old one")
        // The stroke during which the text reflowed: as with nothing reflowing.
        let (still, stillEvents) = layer(wide)
        across(still)
        guard case let .add(_, verse0, start0, end0, strokes0)? = stillEvents().last else { return XCTFail("no mark") }
        var h = wide
        let (moving, movingEvents) = layer(wide)
        moving.geometry = { h }
        across(moving) {
            h = narrow
            moving.relayout()
        }
        guard case let .add(_, verse1, start1, end1, strokes1)? = movingEvents().last else { return XCTFail("no mark: \(movingEvents())") }
        XCTAssertEqual([verse1, start1, end1], [verse0, start0, end0], "on the word it began on")
        XCTAssertEqual(strokes1.first?.points.first ?? [], strokes0.first?.points.first ?? [], "placed from where that word was")
    }

    /// A stroke in the lane where no section is makes one, its uid reserved so the strokes after it
    /// join it while it's being made; once that section is gone (Remove Section), a stroke there
    /// makes a new one. Codex's review of the N1 branch: the reservation outlived the removal, so the
    /// stroke went into the removed record and brought its old ink back.
    func testANewSectionsUIDIsReusedOnlyWhileItIsMadeOrOnThePage() throws {
        let g = try geometry(fontSize: 20, width: 420)
        let span = try XCTUnwrap(g.verseSpans()[2])
        let ink = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 600))
        ink.geometry = { g }
        let writing = PageWritingLayer(frame: ink.frame)
        writing.geometry = { g }
        ink.writing = writing
        var ops: [StrokeOp] = []
        var waiting: [StrokeOp] = []
        var inStudy = Set<String>()
        var spec = PageWritingSpec(key: "k", blocks: [], lane: true, laneGap: 16, laneWidth: 250, lineEms: 1.52, editable: true,
                                   fingerDraws: false, at: PageWritingWhere(book: "Example", chapter: 1, noteUID: nil), dark: false,
                                   onEvent: { _ in })
        spec.onOp = { ops.append($0); waiting.append($0) }
        spec.pendingOps = { waiting }
        spec.recordLive = { inStudy.contains($0) }
        writing.update(spec)
        writing.relayout()
        ink.update(ChapterInk(active: true, color: "blue"))
        let laneX = g.origin.x + g.container.size.width + 16
        func stroke(_ y: CGFloat) {
            ink.began(CGPoint(x: laneX + 10, y: y))
            for x in stride(from: laneX + 15, through: laneX + 120, by: 15) { ink.moved(CGPoint(x: x, y: y + 2)) }
            ink.ended()
        }
        stroke(span.top + 6)
        guard case let .newSection(first, _, _, verse, _, _, _)? = ops.last?.target else { return XCTFail("no new section: \(ops)") }
        XCTAssertEqual(verse, 2)
        // Being made: the next stroke beside verse 2 joins it.
        stroke(span.top + 10)
        XCTAssertEqual(ops.last?.target.uid, first, "joins the section being made")
        // Made and kept, not yet on this page (the text view waits for a stroke under way, so the
        // writing's spec is the old one): still joins, never a second section at the verse (the
        // data-safety review of N1).
        waiting = []
        inStudy = [first]
        stroke(span.top + 12)
        XCTAssertEqual(ops.last?.target.uid, first, "the section made a moment ago")
        // Made and on the page: still joins.
        waiting = []
        spec.blocks = [PageWritings.Block(uid: first, place: .margin, start: 2, end: 2, height: 1.52)]
        spec.key = "k2"
        writing.update(spec)
        writing.relayout()
        stroke(span.top + 8)
        XCTAssertEqual(ops.last?.target.uid, first, "the section on the page")
        // Removed: a new section, never the removed one.
        waiting = []
        inStudy = []
        spec.blocks = []
        spec.key = "k3"
        writing.update(spec)
        writing.relayout()
        stroke(span.top + 6)
        guard case let .newSection(again, _, _, _, _, _, _)? = ops.last?.target else { return XCTFail("no new section: \(String(describing: ops.last))") }
        XCTAssertNotEqual(again, first, "the removed section isn't written into again")
    }

    /// Lane side-margins: a left and a right stroke at one verse in quick succession (the first not yet
    /// kept) make two sections, one per margin, each carrying its side (the data-safety review: the
    /// reserved key had no side, so both strokes went into one record and showed in the wrong margin).
    func testQuickLeftAndRightStrokesAtOneVerseMakeTwoSections() throws {
        let g = try geometry(fontSize: 20, width: 420, originX: 300)
        let span = try XCTUnwrap(g.verseSpans()[2])
        let ink = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 1100, height: 600))
        ink.geometry = { g }
        let writing = PageWritingLayer(frame: ink.frame)
        writing.geometry = { g }
        ink.writing = writing
        var ops: [StrokeOp] = []
        var spec = PageWritingSpec(key: "k", blocks: [], lane: true, laneGap: 16, laneWidth: 250, leftLane: true, lineEms: 1.52, editable: true,
                                   fingerDraws: false, at: PageWritingWhere(book: "Example", chapter: 1, noteUID: nil), dark: false,
                                   onEvent: { _ in })
        spec.onOp = { ops.append($0) }
        spec.pendingOps = { ops }
        writing.update(spec)
        writing.relayout()
        ink.update(ChapterInk(active: true, color: "blue"))
        let rightX = g.origin.x + g.container.size.width + 16, leftX = g.origin.x - 16 - 250
        func stroke(from x: CGFloat) {
            ink.began(CGPoint(x: x + 10, y: span.top + 6))
            for dx in stride(from: CGFloat(15), through: 120, by: 15) { ink.moved(CGPoint(x: x + dx, y: span.top + 8)) }
            ink.ended()
        }
        stroke(from: leftX)
        stroke(from: rightX)
        let made = ops.compactMap { op -> (String, PageWritings.Side)? in
            if case let .newSection(uid, _, _, verse, _, _, side) = op.target, verse == 2 { return (uid, side) }
            return nil
        }
        XCTAssertEqual(made.map(\.1), [.left, .right], "one new section per margin: \(ops.map(\.target))")
        XCTAssertEqual(Set(made.map(\.0)).count, 2, "two records, never one")
    }

    /// A go long enough to pass a mark's limits goes on in a new mark, every stroke kept exactly
    /// (until lane N1 the go was thinned whole and strokes past 60 were dropped).
    func testALongGoGoesOnInANewMarkKeepingEveryStroke() throws {
        let g = try geometry(fontSize: 20, width: 420)
        let grace = try glyphOrigin(g, verse: 2, offset: 18)
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 480, height: 400))
        layer.geometry = { g }
        var kept: [String: [InkStroke]] = [:]
        layer.onEvent = { event in
            switch event {
            case let .add(uid, _, _, _, strokes): kept[uid, default: []] += strokes
            case let .append(uid, strokes): kept[uid, default: []] += strokes
            default: break
            }
        }
        layer.update(ChapterInk(active: true, color: "blue"))
        for i in 0..<70 {
            let y = grace.y + 2 + CGFloat(i % 7) * 3
            layer.began(CGPoint(x: grace.x, y: y))
            for x in stride(from: grace.x, through: grace.x + 30, by: 3) { layer.moved(CGPoint(x: x, y: y + 1)) }
            layer.ended()
        }
        XCTAssertEqual(kept.count, 2, "two marks")
        XCTAssertEqual(kept.values.map(\.count).reduce(0, +), 70, "every stroke kept")
        XCTAssertTrue(kept.values.allSatisfy { $0.count <= ScriptureInks.mostStrokes }, "no mark past its limit")
        XCTAssertNoThrow(try kept.values.forEach { _ = try ScriptureInks.checked($0) })
    }

    /// The eraser on the Bible (2026-10-16: "eraser doesn't seem to work… when writing on the bible
    /// itself"). Over highlighted words' letters it rubs them out of their highlights when it lifts,
    /// words side by side as one change, and Undo ink brings them back; on ink it takes the ink
    /// and leaves the highlight; beside the words it does nothing. Until 0.80.1 a highlight (the
    /// highlighter's too) couldn't be erased on the page at all.
    func testTheEraserRubsWordsOutOfTheirHighlights() throws {
        model.loadChapter()
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        _ = chapter
        // The colours of the highlights over these words of verse 2.
        func highlighted(_ start: Int, _ end: Int) throws -> [String] {
            try container.mainContext.fetch(FetchDescriptor<Mark>())
                .filter { ($0.start, $0.startOffset) < (2, end) && ($0.end, $0.endOffset) > (2, start) }
                .map(\.color)
        }
        model.scriptureInk.highlightColor = "gold"
        model.ink(.highlight(InkSpan(start: 2, end: 2, startOffset: 0, endOffset: 23)))
        XCTAssertEqual(try highlighted(18, 23), ["gold"], "“Another phrase of grace” highlighted")

        let g = try geometry(fontSize: 20, width: 700)
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 400))
        layer.geometry = { g }
        var events: [InkEvent] = []
        layer.onEvent = { events.append($0) }
        layer.update(ChapterInk(active: true, erasing: true))
        func rub(_ points: [CGPoint]) {
            layer.began(points[0])
            for p in points.dropFirst() { layer.moved(p) }
            layer.ended()
        }
        func rubbed() -> [InkSpan] { events.compactMap { if case let .eraseHighlights(spans) = $0 { spans } else { nil } }.flatMap { $0 } }

        // Across “phrase of grace”, through the middle of the letters: one run, one change.
        let phrase = try glyphOrigin(g, verse: 2, offset: 8)
        let grace = try glyphOrigin(g, verse: 2, offset: 18)
        try XCTSkipUnless(phrase.y == grace.y && grace.x > phrase.x, "the words on one line")
        rub(stride(from: phrase.x + 2, through: grace.x + 40, by: 4).map { CGPoint(x: $0, y: grace.y + 11) })
        XCTAssertEqual(rubbed(), [InkSpan(start: 2, end: 2, startOffset: 8, endOffset: 23)])
        model.ink(events.removeLast())
        XCTAssertEqual(try highlighted(18, 23), [], "“grace” rubbed out")
        XCTAssertEqual(try highlighted(8, 14), [], "“phrase” rubbed out")
        XCTAssertEqual(try highlighted(0, 7), ["gold"], "“Another” keeps its highlight")
        guard case let .highlightChanges("NASB95", done)? = model.scriptureInk.undo.last else { return XCTFail("\(model.scriptureInk.undo)") }
        XCTAssertEqual(done.count, 1, "one change, taken back by its ID")
        model.undoInk()
        XCTAssertEqual(try highlighted(18, 23), ["gold"], "Undo ink brings it back")

        // A fast stroke whose samples are far apart (only its ends here): the words between are
        // rubbed out too.
        events = []
        rub([CGPoint(x: phrase.x + 2, y: grace.y + 11), CGPoint(x: grace.x + 40, y: grace.y + 11)])
        XCTAssertEqual(rubbed(), [InkSpan(start: 2, end: 2, startOffset: 8, endOffset: 23)], "the path between samples")

        // Beside the line's end, in the empty column: nothing.
        events = []
        rub([CGPoint(x: g.origin.x + 660, y: grace.y + 11), CGPoint(x: g.origin.x + 690, y: grace.y + 11)])
        XCTAssertTrue(events.isEmpty, "the eraser beside the words: \(events)")

        // On an underline under “grace”: the ink goes, the highlight stays.
        let under = [InkStroke(color: "blue", width: 0.08, points: [[0, 1.15, 0.5], [2.4, 1.15, 0.5]])]
        layer.update(ChapterInk(inks: [PlacedInk(id: "u1", verse: 2, offset: 18, strokes: under)], active: true, erasing: true))
        events = []
        rub([CGPoint(x: grace.x + 10, y: grace.y + 23), CGPoint(x: grace.x + 30, y: grace.y + 23)])
        XCTAssertEqual(events.count, 1)
        if case let .erase(id) = events.first { XCTAssertEqual(id, "u1") } else { XCTFail("the underline wasn't erased: \(events)") }
        XCTAssertTrue(rubbed().isEmpty, "the eraser on ink rubbed a highlight")
    }

    /// The eraser over a page of ink (the author, 2026-10-16: "It still lags out with erasing"): it
    /// takes what it touches at once, its picture hidden, asks the study only when it lifts (each
    /// mark once), and looks only at marks near it, so a long stroke over many marks stays quick.
    /// Until 0.81 each mark it touched saved the study and redrew every mark there and then, and
    /// every sample looked at every point of every mark.
    func testTheEraserIsQuickOverManyMarksAndAsksWhenItLifts() throws {
        let g = try geometry(fontSize: 20, width: 700)
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 1200))
        layer.geometry = { g }
        var erased: [String] = []
        layer.onEvent = { if case let .erase(id) = $0 { erased.append(id) } }
        // 150 marks of 80 points each, in rows of 15 from “grace”.
        var inks: [PlacedInk] = []
        for i in 0..<150 {
            let dx = Double(i % 15) * 2, dy = Double(i / 15) * 1.5
            let points = (0..<80).map { k in [dx + Double(k) * 0.02, dy + sin(Double(k) / 6) * 0.3, 0.5] }
            inks.append(PlacedInk(id: "m\(i)", verse: 2, offset: 18, strokes: [InkStroke(color: "blue", width: 0.09, points: points, tool: "pen")]))
        }
        layer.update(ChapterInk(inks: inks, active: true, erasing: true))
        let at = try XCTUnwrap(g.place(verse: 2, offset: 18))
        // Along the first row, 600 samples (a second of a Pencil's coalesced touches, and more).
        let start = Date()
        layer.began(CGPoint(x: at.origin.x - 5, y: at.origin.y))
        for k in 0..<600 { layer.moved(CGPoint(x: at.origin.x + CGFloat(k), y: at.origin.y)) }
        let moving = Date().timeIntervalSince(start)
        print("eraser-timing: 600 samples over 150 marks in \(moving) s")
        XCTAssertTrue(erased.isEmpty, "nothing asked of the study until the eraser lifts: \(erased.count)")
        layer.ended()
        XCTAssertEqual(erased.count, 15, "each mark of the first row once")
        XCTAssertEqual(Set(erased), Set((0..<15).map { "m\($0)" }))
        XCTAssertLessThan(moving, 0.25, "600 eraser samples over 150 marks took \(moving) s")
    }

    func testKeptErasedUndoneAndNeverScripture() throws {
        let before = try XCTUnwrap(library.chapter("Example", 1)).verses.map(\.text)
        model.addInk(verse: 2, start: 18, end: 23, strokes: circle)
        let ink = try XCTUnwrap(actions.inks(book: "Example", chapter: 1).first)
        XCTAssertEqual([ink.quote, ink.anchor.reference], ["grace", "Example 1:2"])
        XCTAssertEqual(ink.sourceHash, try XCTUnwrap(library.chapter("Example", 1)).sha256)
        XCTAssertEqual(ink.drawnInk, circle)
        XCTAssertEqual(model.chapterInk.map(\.id), [ink.uid])
        XCTAssertEqual(model.chapterInk.first.map { [$0.verse, $0.offset] }, [2, 18])
        // Erased in the reader, then Undo; a mark drawn and undone goes too.
        model.setInking(true)
        model.eraseInk(ink.uid)
        XCTAssertTrue(model.chapterInk.isEmpty)
        model.undoInk()
        XCTAssertEqual(model.chapterInk.count, 1)
        model.addInk(verse: 4, start: 0, end: 5, strokes: circle)
        XCTAssertEqual(model.chapterInk.count, 2)
        model.undoInk()
        XCTAssertEqual(model.chapterInk.count, 1, "undoing a mark erases it (restorably)")
        XCTAssertEqual(actions.inks(book: "Example", chapter: 1, removed: true).count, 1)
        // Done hides the bar; its Undo steps stay (the Pencil draws with the bar hidden too).
        model.setInking(false)
        XCTAssertEqual(model.scriptureInk.undo, [.added(ink.uid)], "the first mark's step is still there")
        // Ink on missing words, or that can't be kept, is refused; Scripture itself never changes.
        XCTAssertThrowsError(try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 3, end: 3))
        XCTAssertThrowsError(try actions.addInk(on: XCTUnwrap(actions.inks(book: "Example", chapter: 1).first).anchor,
                                                strokes: [InkStroke(color: "nonsense", width: 0.1, points: [[0, 0]])]))
        XCTAssertEqual(try XCTUnwrap(library.chapter("Example", 1)).verses.map(\.text), before)
    }

    func testTheArchiveAndClaudesOps() throws {
        model.addInk(verse: 2, start: 18, end: 23, strokes: circle)
        let ink = try XCTUnwrap(actions.inks(book: "Example", chapter: 1).first)
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var rows = try XCTUnwrap((archive["scripture_ink"] as? [String: Any])?["inks"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["quote"] as? String, "grace")
        // Into another study by ID; one whose words aren't in the library is left out and said so.
        var bad = rows[0]
        bad["id"] = "ink-on-nothing"
        bad["start"] = 3
        bad["end"] = 3
        rows.append(bad)
        var edited = archive
        edited["scripture_ink"] = ["version": 1, "inks": rows]
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(try JSONSerialization.data(withJSONObject: edited), context: other.mainContext, library: library)
        XCTAssertEqual(report.inks, 1)
        XCTAssertTrue(report.problems.contains { $0.contains("1 ink marks") }, "\(report.problems)")
        let back = try XCTUnwrap(other.mainContext.fetch(FetchDescriptor<ScriptureInk>()).first)
        XCTAssertEqual([back.uid, back.quote], [ink.uid, "grace"])
        XCTAssertEqual(back.drawnInk, circle)
        // Claude erases and brings back (never draws); the same again skips.
        let ops: (String) -> ClaudeOps.Report = { name in
            let report = ClaudeOps.run(["id": "t", "model": "claude-opus-5-5", "request": "tidy the ink", "ops": [["op": name, "ink": String(ink.uid.prefix(8))]]],
                                       name: "t", model: self.model)
            self.model.changed()  // as ClaudeOps.take does after a file
            return report
        }
        XCTAssertEqual(ops("eraseInk").outcomes.map(\.status), ["did"])
        XCTAssertTrue(model.chapterInk.isEmpty)
        XCTAssertEqual(ops("eraseInk").outcomes.map(\.status), ["skip"])
        XCTAssertEqual(ops("restoreInk").outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.chapterInk.count, 1)
    }
}
