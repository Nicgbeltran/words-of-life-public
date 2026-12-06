import AppKit
import SwiftData
import XCTest

/// Lane B's finishing of writing on the page (docs/lanes/laneB-margin-polish.md): a tap on the lane
/// finds the gloss under it, the Mac's typed margin lines (wrapped as data, kept, archived, typed by
/// Claude as asked), the Study lane's smaller type chosen from the plan, folded headings' first words
/// read from the ink on a worker.
@MainActor
final class PageWritingPolishTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    let lineEms = 1.52
    let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 8, 0.5], [160, 12, 0.5]])

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-writing-b-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.loadChapter()
    }

    // MARK: Typed margin lines

    func testLeafTypingWithoutMarginAnchorStillRespectsHistoryPermission() throws {
        let layer = PageWritingLayer(frame: CGRect(x: 0, y: 0, width: 650, height: 600))
        var first = spec { _ in }; first.at = nil; first.leafTypingAllowed = false
        var saved = 0
        first.onLeaf = { event in
            guard case let .type(leaf, page, point, words) = event else { XCTFail("Expected captured leaf typing"); return false }
            XCTAssertEqual(leaf, "leaf"); XCTAssertEqual(page, "page")
            XCTAssertEqual(point, CGPoint(x: 100, y: 6080)); XCTAssertEqual(words, "Kept words")
            saved += 1; return true
        }
        layer.update(first)
        layer.beginLeafTyping(leaf: "leaf", page: "page", point: CGPoint(x: 100, y: 6080), frame: CGRect(x: 50, y: 3040, width: 300, height: 100))
        XCTAssertTrue(layer.subviews.compactMap { $0 as? TypingField }.isEmpty)
        first.leafTypingAllowed = true; layer.update(first)
        layer.beginLeafTyping(leaf: "leaf", page: "page", point: CGPoint(x: 100, y: 6080), frame: CGRect(x: 50, y: 3040, width: 300, height: 100))
        let field = try XCTUnwrap(layer.subviews.compactMap { $0 as? TypingField }.first)
        field.stringValue = "Kept words"
        _ = field.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(saved, 1); XCTAssertNil(field.superview)
    }

    func testLeafResizeRefreshesPictureFrameAndEraserScaleWithoutMovingInk() throws {
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 6, points: [[1000, 100, 0.5], [1200, 100, 0.5]])
        let drawing = try DrawingFormat.encode(DrawingData(width: 1300, height: 500, paper: "plain", strokes: [stroke]))
        let block = PageWritings.Block(uid: "leaf-page", place: .room, start: 1, end: 1, height: 500, drawing: drawing,
            leafUID: "leaf", pageUID: "page", leafWidth: 1300)
        let view = WritingBlockView(uid: block.uid)
        func show(_ width: CGFloat, _ height: CGFloat) { view.frame = CGRect(x: 0, y: 0, width: width, height: height); view.show(block, em: 18, lineHeight: 27, lineEms: lineEms, dark: false) }
        show(650, 250)
        XCTAssertEqual(view.strokesUnder(CGPoint(x: 550, y: 50), reach: 1), [stroke])
        show(325, 160)
        XCTAssertEqual(view.strokesUnder(CGPoint(x: 275, y: 25), reach: 1), [stroke])
        XCTAssertTrue(view.strokesUnder(CGPoint(x: 550, y: 50), reach: 1).isEmpty)
        let picture = try XCTUnwrap(view.subviews.compactMap { $0 as? NSImageView }.first)
        let art = try XCTUnwrap(picture.layer?.sublayers?.compactMap { $0 as? LeafArtLayer }.first)
        XCTAssertEqual(art.frame.size, CGSize(width: 325, height: 160))
        XCTAssertEqual(view.shown.first?.size, 6)
        XCTAssertEqual(view.shown.first?.points, stroke.points)
        show(325, 200)
        XCTAssertEqual(art.frame.size, CGSize(width: 325, height: 200))
    }

    func testLeafTextSavesToCapturedPageAfterItsBlockLeavesBeforeReturn() throws {
        let layer = PageWritingLayer(frame: CGRect(x: 0, y: 0, width: 650, height: 600))
        var events: [LeafEvent] = [], later: [LeafEvent] = []
        var first = spec { _ in }; first.at = .init(book: "Example", chapter: 1, noteUID: nil)
        first.onLeaf = { events.append($0); return true }; layer.update(first)
        weak var released: WritingBlockView?
        // AppKit can autorelease hierarchy/layout references. Drain those, and end the local
        // entry's lifetime too, before checking release; no main-queue save can run in this scope.
        let field = try autoreleasepool { () throws -> TypingField in
            let view = WritingBlockView(uid: "leaf-page"); released = view
            view.onLeaf = first.onLeaf; layer.addSubview(view)
            view.frame = CGRect(x: 20, y: 80, width: 650, height: 400)
            let block = PageWritings.Block(uid: "leaf-page", place: .room, start: 1, end: 1, height: 500,
                leafUID: "leaf-one", pageUID: "page-one", leafWidth: 1300)
            view.show(block, em: 18, lineHeight: 27, lineEms: lineEms, dark: false)
            let entry = try XCTUnwrap(view.subviews.compactMap { $0 as? LeafTyping }.first)
            entry.onType(CGPoint(x: 100, y: 50))
            let field = try XCTUnwrap(layer.subviews.compactMap { $0 as? TypingField }.first)
            field.stringValue = "Unfinished words stay on the first page"
            var next = first; next.at = .init(book: "Example", chapter: 2, noteUID: nil); next.onLeaf = { later.append($0); return true }
            layer.update(next)
            XCTAssertTrue(events.isEmpty, "no study changes inside the text view update")
            view.removeFromSuperview()
            return field
        }
        XCTAssertNil(released, "the block is gone before its captured field finishes")
        XCTAssertTrue(events.isEmpty, "release is proved before the deferred save runs")
        let end = Date().addingTimeInterval(2)
        while events.isEmpty, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(events.count, 1); XCTAssertTrue(later.isEmpty)
        guard case let .type(leaf, page, point, words)? = events.first else { return XCTFail("departing leaf typing was lost") }
        XCTAssertEqual(leaf, "leaf-one"); XCTAssertEqual(page, "page-one")
        XCTAssertEqual(point, CGPoint(x: 200, y: 100))
        XCTAssertEqual(words, "Unfinished words stay on the first page")
        field.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification))
        XCTAssertEqual(events.count, 1, "late editing completion does not duplicate the text")
    }

    func testTypedLinesWrapByLettersAndSetTheHeight() {
        XCTAssertEqual(PageWritings.typedLines("Grace upon grace"), ["Grace upon grace"])
        // 28 letters a line, a word at a time; a paragraph starts a line; a long word is cut.
        XCTAssertEqual(PageWritings.typedLines("Not by works of righteousness which we have done"),
                       ["Not by works of", "righteousness which we have", "done"])
        XCTAssertEqual(PageWritings.typedLines("One\ntwo  three\n"), ["One", "two three"])
        XCTAssertEqual(PageWritings.typedLines(String(repeating: "x", count: 60)).map(\.count), [28, 28, 4])
        XCTAssertTrue(PageWritings.typedLines("").isEmpty)
        // A typed-only section is as tall as its lines; with ink room too, both; folded, one line.
        let typed = PageWritings.Block(uid: "t", place: .margin, start: 2, end: 2, height: 0, text: "Not by works of righteousness which we have done")
        XCTAssertEqual(PageWritings.shownHeight(typed, lineEms: lineEms), 3 * lineEms, accuracy: 0.001)
        XCTAssertEqual(PageWritingPlacement.height(of: typed, em: 20, lineHeight: 30, lineEms: lineEms), 90)
        var both = typed
        both.height = 3.04
        both.title = "Works"
        XCTAssertEqual(PageWritings.shownHeight(both, lineEms: lineEms), 3 * lineEms + 3.04 + lineEms, accuracy: 0.001)
        XCTAssertEqual(PageWritingPlacement.height(of: both, em: 20, lineHeight: 30, lineEms: lineEms), 90 + 61 + 30)
        both.folded = true
        XCTAssertEqual(PageWritingPlacement.height(of: both, em: 20, lineHeight: 30, lineEms: lineEms), 30)
        // A room's text never counts (rooms hold ink only).
        XCTAssertEqual(PageWritings.typedLineCount(PageWritings.Block(uid: "r", place: .room, start: 1, end: 1, height: 3, text: "x")), 0)
        // The type is small enough for 28 letters in the lane's width, never bigger than the text's.
        XCTAssertEqual(PageWritingPlacement.typedSize(em: 20, laneWidth: 250), 20 * 0.72, accuracy: 0.001)
        XCTAssertEqual(PageWritingPlacement.typedSize(em: 20, laneWidth: 170), (170 - 6) / (28 * 0.55), accuracy: 0.001)
        XCTAssertLessThan(PageWritingPlacement.typedSize(em: 20, laneWidth: 170), PageWritingPlacement.typedSize(em: 20, laneWidth: 250))
    }

    func testTypedLinesAreKeptChangedAndTakenOff() throws {
        // CloudKit-safe: optional (PageWritingTests checks every attribute of the record).
        let entity = try XCTUnwrap(Schema(StudySchema.models).entities.first { $0.name == "PageWriting" })
        XCTAssertEqual(entity.attributes.first { $0.name == "text" }?.isOptional, true)
        model.pageWriting(.newTyped(verse: 3, text: "  Grace upon grace \n"))
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        XCTAssertEqual([section.place, "\(section.start)", section.text ?? "-"], ["margin", "3", "Grace upon grace"])
        XCTAssertEqual(section.height, 0, "typed lines only: no ink room")
        XCTAssertFalse(section.isEmpty)
        XCTAssertEqual(model.pageWritingSession.writing, section.uid)
        XCTAssertEqual(model.pageWritingBlocks().first?.text, "Grace upon grace")
        // Nothing typed makes nothing.
        model.pageWriting(.newTyped(verse: 4, text: "   "))
        XCTAssertEqual(actions.pageWritings(book: "Example", chapter: 1).count, 1)
        model.pageWriting(.type(uid: section.uid, text: "Grace for grace"))
        XCTAssertEqual(section.text, "Grace for grace")
        model.pageWriting(.type(uid: section.uid, text: ""))
        XCTAssertNil(section.text)
        XCTAssertTrue(section.isEmpty)
        XCTAssertThrowsError(try actions.type(section, String(repeating: "x", count: PageWritings.typedMost + 1)))
        let room = try actions.openRoom(book: "Example", chapter: 1, start: 2, end: 2, lineEms: lineEms, keep: true)
        XCTAssertThrowsError(try actions.type(room, "rooms hold ink"))
        // Folded, a typed section's line has its count and first words.
        let view = WritingBlockView(uid: "v")
        view.frame = CGRect(x: 0, y: 0, width: 250, height: 30)
        view.show(PageWritings.Block(uid: "v", place: .margin, start: 3, end: 3, folded: true, height: 0, text: "Grace upon grace, and truth"),
                  em: 20, lineHeight: 30, lineEms: lineEms, dark: false)
        XCTAssertEqual(view.shownLine, "Margin · 1 line · Grace upon grace, and truth")
    }

    func testTypedLinesGoOutAndComeBackAndClaudeTypesThemAsAsked() throws {
        model.pageWriting(.newTyped(verse: 2, text: "Grace upon grace"))
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap((archive["page_writing"] as? [String: Any])?["writing"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["text"] as? String, "Grace upon grace")
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: other.mainContext, library: library)
        XCTAssertEqual(StudyActions(context: other.mainContext).pageWritings(book: "Example", chapter: 1).first?.text, "Grace upon grace")

        func run(_ ops: [[String: Any]]) -> ClaudeOps.Report {
            let report = ClaudeOps.run(["id": "t", "model": "claude-opus-5-5", "request": "type it in the margin", "ops": ops], name: "t", model: model)
            model.changed()
            return report
        }
        let section = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first)
        let id = String(section.uid.prefix(8))
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "text": "Grace for grace"]]).outcomes.map(\.status), ["did"])
        XCTAssertEqual(section.text, "Grace for grace")
        XCTAssertEqual(run([["op": "pageWriting", "writing": id, "text": "Grace for grace"]]).outcomes.map(\.status), ["skip"])
        // A section with typed lines alone (no heading needed), and none with neither.
        XCTAssertEqual(run([["op": "pageWriting", "section": "Example 1:4", "text": "Ask about this"]]).outcomes.map(\.status), ["did"])
        let typed = try XCTUnwrap(actions.pageWritings(book: "Example", chapter: 1).first { $0.start == 4 })
        XCTAssertEqual([typed.text ?? "", "\(typed.height)", typed.title], ["Ask about this", "0.0", ""])
        XCTAssertFalse(run([["op": "pageWriting", "section": "Example 1:5"]]).problems.isEmpty)
        let room = try actions.openRoom(book: "Example", chapter: 1, start: 1, end: 1, lineEms: lineEms, keep: true)
        XCTAssertFalse(run([["op": "pageWriting", "writing": String(room.uid.prefix(8)), "text": "no"]]).problems.isEmpty, "rooms take no typed lines")
        XCTAssertFalse(run([["op": "pageWriting", "writing": id, "text": String(repeating: "x", count: 601)]]).problems.isEmpty)
    }

    // MARK: The text's size with the margins on

    /// Study went with lane side-margins (the author, 2026-12-01: "Retire Study"): the text keeps the size
    /// chosen with the margins on or off, and the chapter laid out for either plan is set at it.
    func testTheMarginsNeverSetTheTextSmaller() throws {
        let on = PageRoom.plan(pageWidth: 1300, side: 22, measure: 680, map: .top, glosses: false, lane: .note, narrow: 580)
        XCTAssertEqual(on.textScale, 1)
        XCTAssertEqual(on.measure, 680)
        XCTAssertEqual(PageRoom.textSize(20, plan: on), 20)
        model.fontSize = 20
        func em(_ layout: ChapterLayout) -> CGFloat {
            let first = layout.verseSegments.values.compactMap(\.first).min { $0.range.location < $1.range.location }!
            return (layout.text.attribute(.font, at: first.range.location, effectiveRange: nil) as! NSFont).pointSize
        }
        let chapter = try XCTUnwrap(model.chapter)
        XCTAssertEqual(em(model.layout(chapter, dark: false, plan: on).layout), 20)
        XCTAssertEqual(em(model.layout(chapter, dark: false).layout), 20)
    }

    // MARK: Folded headings' first words

    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var onMain: [Bool] = []
        func add(_ main: Bool) { lock.lock(); onMain.append(main); lock.unlock() }
        var all: [Bool] { lock.lock(); defer { lock.unlock() }; return onMain }
    }

    /// The eraser finds the writing where it shows: a heading moves a section's ink down a line,
    /// and the paths the eraser tests move with it (Codex's review of the N1 branch: the picture was
    /// the same, so the paths weren't made again and stayed a line up; the eraser missed the ink and
    /// took it from the line above).
    func testTheEraserFindsWritingWhereItShowsWhenAHeadingComes() throws {
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[18, 9, 0.5], [90, 9, 0.5]])
        let drawing = try PageWritings.encoded([stroke])
        let view = WritingBlockView(uid: "e")
        view.frame = CGRect(x: 0, y: 0, width: 250, height: 120)
        var block = PageWritings.Block(uid: "e", place: .margin, start: 2, end: 2, height: 3.04, drawing: drawing)
        view.show(block, em: 18, lineHeight: 27, lineEms: lineEms, dark: false)
        XCTAssertEqual(view.strokesUnder(CGPoint(x: 50, y: 9), reach: 3).count, 1, "on its line, with no heading")
        block.title = "Chosen"
        view.show(block, em: 18, lineHeight: 27, lineEms: lineEms, dark: false)
        XCTAssertEqual(view.strokesUnder(CGPoint(x: 50, y: 9 + 27), reach: 3).count, 1, "a line down, under its heading")
        XCTAssertEqual(view.strokesUnder(CGPoint(x: 50, y: 9), reach: 3).count, 0, "nothing where the heading is")
    }

    func testFoldedHeadingsWaitForSharedPlaceIndexWithoutStartingTheirOwnReader() {
        let words = PageWritingWords.shared
        words.reset(); defer { words.reset() }
        let previous = HandwritingIndex.current
        HandwritingIndex.current = nil; defer { HandwritingIndex.current = previous }
        XCTAssertNil(words.words(place: "not-read"))
        var called = false
        XCTAssertNil(words.words(place: "not-read") { called = true })
        words.changed()
        XCTAssertTrue(called)
        XCTAssertNil(words.known(place: "not-read"), "a heading must never invent a successful empty read")
    }

    // MARK: A tap on the lane, and the Mac's lane

    final class Flipped: NSView { override var isFlipped: Bool { true } }

    final class FakeGlosses: NSView, MarginTapTarget {
        var opened: [String] = []
        override var isFlipped: Bool { true }
        /// One gloss, at the column's top 40 points.
        func opener(at point: CGPoint) -> (() -> Void)? {
            guard bounds.contains(point), point.y < 40 else { return nil }
            return { [weak self] in self?.opened.append("gloss at \(Int(point.y))") }
        }
    }

    func spec(_ events: @escaping (PageWritingEvent) -> Void) -> PageWritingSpec {
        PageWritingSpec(key: "k", blocks: [], lane: true, laneGap: 16, laneWidth: 250, lineEms: lineEms, editable: false,
                        fingerDraws: false, at: .init(book: "Example", chapter: 1, noteUID: nil), dark: false, onEvent: events)
    }

    func testATapOnTheLaneFindsTheGlossUnderIt() {
        // The text view: the glosses' column (the margin layer's) and the writing layer over it.
        let root = Flipped(frame: CGRect(x: 0, y: 0, width: 900, height: 600))
        let margin = Flipped(frame: CGRect(x: 600, y: 100, width: 250, height: 500))
        let glosses = FakeGlosses(frame: margin.bounds)
        margin.addSubview(glosses)
        root.addSubview(margin)
        let layer = PageWritingLayer(frame: root.bounds)
        root.addSubview(layer)
        // On the gloss (the column's top 40 points, the layer's 100–140): it opens.
        let open = layer.glossOpener(at: CGPoint(x: 700, y: 110))
        XCTAssertNotNil(open)
        open?()
        XCTAssertEqual(glosses.opened, ["gloss at 10"])
        // Below it, or in the text: nothing.
        XCTAssertNil(layer.glossOpener(at: CGPoint(x: 700, y: 200)))
        XCTAssertNil(layer.glossOpener(at: CGPoint(x: 100, y: 110)))
        // Hidden glosses take nothing.
        margin.isHidden = true
        XCTAssertNil(layer.glossOpener(at: CGPoint(x: 700, y: 110)))
    }

    func testPendingTypingFailureKeepsTheFieldAndRefusesReplacingIt() throws {
        let layer = PageWritingLayer(frame: CGRect(x: 0, y: 0, width: 900, height: 600))
        var input = spec { _ in }; input.keepTyped = { _ in false }
        layer.update(input)
        layer.beginTyping(uid: "section", verse: 2, text: "", frame: CGRect(x: 600, y: 50, width: 250, height: 90))
        let field = try XCTUnwrap(layer.subviews.compactMap { $0 as? TypingField }.first)
        field.stringValue = "Keep these pending words"
        XCTAssertFalse(layer.finishPendingTyping())
        layer.beginTyping(uid: "other", verse: 3, text: "", frame: CGRect(x: 600, y: 150, width: 250, height: 90))
        XCTAssertTrue(layer.subviews.compactMap { $0 as? TypingField }.first === field)
        XCTAssertEqual(field.stringValue, "Keep these pending words")
        input.keepTyped = { _ in true }; layer.update(input)
        // The field keeps its original action until that save succeeds; an update cannot discard it.
        XCTAssertFalse(layer.finishPendingTyping())
        let historical = PageWritingLayer(frame: layer.frame)
        input.at = nil; historical.update(input)
        historical.beginTyping(uid: "other", verse: 3, text: "", frame: layer.frame)
        XCTAssertTrue(historical.subviews.compactMap { $0 as? TypingField }.isEmpty)
    }

    func testTheMacLaneTypesALineOffTheGlosses() throws {
        let root = Flipped(frame: CGRect(x: 0, y: 0, width: 900, height: 600))
        let margin = Flipped(frame: CGRect(x: 600, y: 100, width: 250, height: 500))
        margin.addSubview(FakeGlosses(frame: margin.bounds))
        root.addSubview(margin)
        let layer = PageWritingLayer(frame: root.bounds)
        root.addSubview(layer)
        var events: [PageWritingEvent] = []
        layer.update(spec { events.append($0) })
        let lane = LaneTyping(frame: CGRect(x: 600, y: 0, width: 250, height: 600))
        lane.owner = layer
        layer.addSubview(lane)
        // Over a gloss the lane isn't there (the gloss takes the click); elsewhere it is.
        XCTAssertNil(lane.hitTest(CGPoint(x: 700, y: 110)))
        XCTAssertTrue(lane.hitTest(CGPoint(x: 700, y: 300)) === lane)
        XCTAssertNil(lane.hitTest(CGPoint(x: 100, y: 300)), "the text is the text view's")
        // Typing beside verse 3: Return keeps it as a new section's line; Escape leaves nothing.
        layer.beginTyping(uid: nil, verse: 3, text: "", frame: CGRect(x: 616, y: 300, width: 250, height: 90))
        var field = try XCTUnwrap(layer.subviews.compactMap { $0 as? TypingField }.first)
        field.stringValue = "Ask Tom about this"
        _ = field.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(layer.subviews.allSatisfy { !($0 is TypingField) }, "the field goes")
        guard case .newTyped(let verse, let text, _)? = events.last else { return XCTFail("nothing typed: \(events)") }
        XCTAssertEqual([verse], [3])
        XCTAssertEqual(text, "Ask Tom about this")
        layer.beginTyping(uid: "s", verse: 3, text: "Ask Tom", frame: CGRect(x: 616, y: 300, width: 250, height: 90))
        field = try XCTUnwrap(layer.subviews.compactMap { $0 as? TypingField }.first)
        field.stringValue = "Ask Tom tomorrow"
        _ = field.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertEqual(events.count, 1, "Escape keeps nothing")
        layer.beginTyping(uid: "s", verse: 3, text: "Ask Tom", frame: CGRect(x: 616, y: 300, width: 250, height: 90))
        field = try XCTUnwrap(layer.subviews.compactMap { $0 as? TypingField }.first)
        field.stringValue = "Ask Tom tomorrow"
        field.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification))
        guard case .type(let uid, let words)? = events.last else { return XCTFail("the section's line wasn't kept") }
        XCTAssertEqual([uid, words], ["s", "Ask Tom tomorrow"])
    }
}
