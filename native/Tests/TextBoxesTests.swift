import XCTest

/// GoodNotes' text boxes in the drawing box (2026-10-06): the formatting the format keeps, how a
/// styled box is laid out, the handles that move, scale, resize and turn it, and the Mac box's
/// Text tool, typing, choosing, Front and Back, and Lock.
@MainActor
final class TextBoxesTests: XCTestCase {
    typealias Text = DrawingData.Text

    func box(_ words: String = "Grace and peace to you all, in every place", width: Double = 400) -> Text {
        Text(x: 100, y: 200, width: width, size: 24, color: "ink", text: words)
    }

    // MARK: The format

    func testStylesAreStoredOnlyWhenTheyArentTheDefault() throws {
        let plain = box()
        let json = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        for key in ["font", "bold", "align", "spacing", "list", "fill", "borderWidth", "radius", "padding", "shadow", "angle", "height", "front", "locked"] {
            XCTAssertFalse(json.contains("\"\(key)\""), key)
        }
        var styled = plain
        styled.font = "technical"; styled.bold = true; styled.italic = true; styled.underline = true; styled.strike = true
        styled.align = "center"; styled.spacing = 1.5; styled.list = "bullet"; styled.fill = "#fff3b0"; styled.border = "blue"
        styled.shadow = true; styled.angle = -30; styled.height = 400; styled.front = true; styled.locked = true
        styled.borderWidth = 2; styled.radius = 10; styled.padding = 24
        XCTAssertEqual(try JSONDecoder().decode(Text.self, from: JSONEncoder().encode(styled)), styled)
    }

    func testStylesAreChecked() throws {
        let page = { (t: Text) in DrawingData(height: 800, paper: "plain", strokes: [], texts: [t]) }
        var good = box()
        good.spacing = 1.333; good.angle = 12.34; good.height = 300.04
        let clean = try DrawingFormat.checked(page(good)).texts[0]
        XCTAssertEqual([clean.spacing, clean.angle, clean.height ?? 0], [1.33, 12.3, 300])
        for change in [{ (t: inout Text) in t.font = "comic" }, { $0.align = "middle" }, { $0.list = "dashes" }, { $0.spacing = 0.5 },
                       { $0.spacing = 3.5 }, { $0.angle = 200 }, { $0.height = -1 }, { $0.fill = "mauve" }, { $0.border = "#FFF" },
                       { $0.padding = 61 }, { $0.radius = -1 }, { $0.borderWidth = 21 }] {
            var t = box()
            change(&t)
            XCTAssertThrowsError(try DrawingFormat.checked(page(t)), "\(t)")
        }
    }

    /// Byte for byte what server/drawings.py's check_drawing makes of it (tests/test_drawings.py).
    func testTheArchiveWritesStylesAsPythonDoes() throws {
        var t = Text(x: 40, y: 60, width: 500, size: 28, color: "blue", text: "Grace and peace")
        t.font = "modern"; t.bold = true; t.italic = true; t.underline = true; t.strike = true; t.align = "justify"; t.spacing = 1.5
        t.list = "number"; t.fill = "#fff3b0"; t.border = "ink"; t.borderWidth = 2; t.radius = 12; t.padding = 20; t.shadow = true
        t.angle = 12.5; t.height = 300; t.front = true; t.locked = true
        let d = DrawingData(height: 800, paper: "plain", strokes: [], texts: [t])
        let expected = ##"{"v":1,"width":1000,"height":800,"paper":"plain","strokes":[],"texts":[{"x":40.0,"y":60.0,"width":500.0,"size":28.0,"color":"blue","text":"Grace and peace","font":"modern","bold":true,"italic":true,"underline":true,"strike":true,"align":"justify","spacing":1.5,"list":"number","fill":"#fff3b0","border":"ink","borderWidth":2.0,"radius":12.0,"padding":20.0,"shadow":true,"angle":12.5,"height":300.0,"front":true,"locked":true}]}"##
        XCTAssertEqual(StudyExport.serverJSON(try DrawingFormat.checked(d)), expected)
    }

    // MARK: Layout

    /// The same lines, places and markers as server/drawings.py's text_layout.
    func testLayoutAlignsListsAndSpaces() {
        var t = Text(x: 40, y: 60, width: 300, size: 24, color: "ink", text: "One two three four five six seven eight\n\nNext")
        t.list = "bullet"
        t.align = "right"
        let lines = DrawingTexts.lines(t)
        XCTAssertEqual(lines.map(\.text), ["One two three four five", "six seven eight", "", "Next"])
        XCTAssertEqual(lines.map(\.marker), ["•", nil, nil, "•"])
        // Where right-aligned lines start differs by under a unit: CoreText kerns, Python's table doesn't.
        XCTAssertEqual(lines[0].x, 51.4, accuracy: 1.5)
        XCTAssertEqual(lines[1].x, 144.1, accuracy: 1.5)
        XCTAssertEqual(lines.map(\.baseline), [21.6, 51.6, 81.6, 111.6], accuracy: 0.001)

        t.list = "number"
        t.align = "justify"
        let justified = DrawingTexts.lines(t)
        XCTAssertEqual(justified.compactMap(\.marker), ["1.", "2."])
        XCTAssertGreaterThan(justified[0].gap, 0, "a paragraph's lines fill the width")
        XCTAssertEqual(justified[1].gap, 0, "but not its last")

        t.list = ""
        t.spacing = 2
        XCTAssertEqual(DrawingTexts.lines(t).first?.baseline ?? 0, (0.9 + 0.375) * 24, accuracy: 0.001)
        XCTAssertEqual(DrawingTexts.frame(t).height, 4 * 48, accuracy: 0.001)
        t.height = 500
        XCTAssertEqual(DrawingTexts.frame(t).height, 500, "a box dragged taller keeps its height")
        XCTAssertEqual(DrawingTexts.box(t), DrawingTexts.frame(t).insetBy(dx: -16, dy: -16), "every box has GoodNotes' 10 pt of room round its words")
    }

    func testTurnedBoxes() {
        var t = box()
        t.angle = 90
        let f = DrawingTexts.frame(t), c = DrawingTexts.center(t)
        let b = DrawingTexts.bounds(t)
        XCTAssertEqual(b.width, f.height + 2 * t.padding, accuracy: 0.01, "the box, padding and all, turned")
        XCTAssertEqual(b.height, f.width + 2 * t.padding, accuracy: 0.01)
        XCTAssertTrue(DrawingTexts.contains(t, CGPoint(x: c.x, y: c.y + f.width / 2 - 5)), "the turned box reaches down")
        XCTAssertFalse(DrawingTexts.contains(t, CGPoint(x: f.maxX - 5, y: c.y)), "and not across")
    }

    // MARK: Handles

    let page = CGSize(width: 1000, height: 6000)

    /// A box chosen with a tap has GoodNotes' side pills: they set its width, the words wrap again at
    /// the same size and the height follows; a drag inside moves it; a locked box stays.
    func testPillsResizeAndTheBoxMoves() {
        var t = box()
        t.height = 500
        let f = DrawingTexts.frame(t), b = DrawingTexts.box(t)
        let narrower = TextBoxes.dragged(t, .right, from: CGPoint(x: b.maxX, y: b.midY), to: CGPoint(x: f.minX + 200 + 16, y: b.midY), centred: false, page: page)
        XCTAssertEqual([narrower.width, narrower.size, narrower.x], [200, 24, 100])
        XCTAssertNil(narrower.height, "the height follows the words")
        XCTAssertGreaterThan(DrawingTexts.lines(narrower).count, DrawingTexts.lines(t).count)
        let wider = TextBoxes.dragged(t, .left, from: CGPoint(x: b.minX, y: b.midY), to: CGPoint(x: b.minX - 50, y: b.midY), centred: false, page: page)
        XCTAssertEqual([wider.width, wider.x], [450, 50], "the right edge stays")
        // From the centre (Option): both sides move.
        let centred = TextBoxes.dragged(t, .right, from: CGPoint(x: b.maxX, y: b.midY), to: CGPoint(x: b.maxX + 50, y: b.midY), centred: true, page: page)
        XCTAssertEqual(centred.width, 500)
        XCTAssertEqual(DrawingTexts.center(centred).x, DrawingTexts.center(t).x, accuracy: 0.11)
        // A drag inside moves it; a locked box stays.
        let moved = TextBoxes.dragged(t, .inside, from: CGPoint(x: 150, y: 210), to: CGPoint(x: 250, y: 310), centred: false, page: page)
        XCTAssertEqual([moved.x, moved.y], [200, 300])
        var locked = t
        locked.locked = true
        XCTAssertEqual(TextBoxes.dragged(locked, .inside, from: CGPoint(x: 150, y: 210), to: CGPoint(x: 250, y: 310), centred: false, page: page), locked)
        // The lasso's Resize scales and turns a box (about its centre).
        let turned = DrawingTexts.applying(DrawingSelection.turning(about: .init(DrawingTexts.center(t).x, DrawingTexts.center(t).y), by: .pi / 2),
                                           to: t, width: 1000, height: 6000)
        XCTAssertEqual(turned.angle, 90)
    }

    func testWhichHandleATouchTakes() {
        var t = box()
        let b = DrawingTexts.box(t)
        XCTAssertEqual(TextBoxes.handle(at: CGPoint(x: b.minX - 2, y: b.midY), of: t, reach: 10), .left)
        XCTAssertEqual(TextBoxes.handle(at: CGPoint(x: b.maxX + 3, y: b.midY + 4), of: t, reach: 10), .right)
        XCTAssertEqual(TextBoxes.handle(at: CGPoint(x: b.midX + 40, y: b.midY + 5), of: t, reach: 10), .inside)
        XCTAssertNil(TextBoxes.handle(at: CGPoint(x: b.maxX + 100, y: b.midY), of: t, reach: 10))
        XCTAssertNil(TextBoxes.handle(at: CGPoint(x: b.maxX + 1, y: b.maxY + 1), of: t, reach: 10).flatMap { $0 == .inside ? nil : $0 },
                     "no corner handles on a tapped box")
        // Turned a quarter: the right side's pill is now below the centre.
        t.angle = 90
        let c = DrawingTexts.center(t)
        XCTAssertEqual(TextBoxes.handle(at: CGPoint(x: c.x, y: c.y + b.width / 2), of: t, reach: 10), .right)
    }

    /// The Text tool's box grows to the right as it's typed in, to 72% of the page, then wraps.
    func testTheTextToolsBoxGrows() {
        var t = Text(x: 100, y: 100, width: 40, size: 40, color: "ink", text: "Grace")
        t.font = "modern"
        let short = TextBoxes.grown(t, pageWidth: 1000)
        XCTAssertLessThan(short.width, 200)
        XCTAssertEqual(DrawingTexts.lines(short).count, 1)
        t.text = "Grace and peace to you from God our Father and the Lord Jesus Christ"
        let long = TextBoxes.grown(t, pageWidth: 1000)
        XCTAssertEqual(long.width, 720)
        XCTAssertGreaterThan(DrawingTexts.lines(long).count, 1)
    }

    // MARK: The Mac's box

    func store() -> (StrokeStore, DrawingController) {
        let store = StrokeStore()
        let controller = DrawingController()
        store.controller = controller
        store.extras.controller = controller
        store.extras.scale = 1
        return (store, controller)
    }

    /// A click at (x, y), or a drag from there to `to` (through a few points, as a mouse sends).
    func click(_ s: StrokeStore, _ x: Double, _ y: Double, tools: DrawingTools, to: (Double, Double)? = nil) {
        s.begin([x, y, 0.5], tools: tools)
        if let to {
            for f in [0.25, 0.5, 0.75, 1] { s.extend([x + (to.0 - x) * f, y + (to.1 - y) * f, 0.5], tools: tools) }
        }
        s.end(height: 700, tools: tools, at: [to?.0 ?? x, to?.1 ?? y, 0.5])
    }

    func testTheMacTextToolTypesChoosesMovesAndArranges() throws {
        let (s, controller) = store()
        var chosen: [DrawingTools.Mode] = []
        controller.chooseTool = { chosen.append($0) }
        var tools = DrawingTools()
        tools.select(.text)
        tools.text = TextStyle()
        // A click with the Text tool: an empty box with its top left there (the words inside its
        // padding), being typed in; then the lasso (not pinned). It grows as it's typed in.
        click(s, 100, 100, tools: tools)
        XCTAssertEqual(s.extras.editing, 0)
        XCTAssertTrue(controller.typing)
        XCTAssertEqual(chosen, [.lasso])
        XCTAssertEqual([s.textList[0].x, s.textList[0].y], [116, 116])
        XCTAssertEqual(s.textList[0].font, "modern")
        s.extras.typed("Grace\nand peace")
        XCTAssertGreaterThan(s.textList[0].width, 40, "it grew")
        XCTAssertEqual(s.texts().map(\.text), ["Grace\nand peace"], "what's typed so far is what Insert takes")
        s.extras.perform(.restyle(.bold(true)), page: page)
        // A click on the page while typing goes back to the box chosen (GoodNotes).
        tools.select(.lasso)
        click(s, 900, 900, tools: tools)
        XCTAssertNil(s.extras.editing)
        XCTAssertFalse(controller.typing)
        XCTAssertEqual(s.extras.single, 0)
        XCTAssertEqual(s.textList.count, 1)
        XCTAssertTrue(s.textList[0].bold, "a style chosen while typing is kept with the words")
        // A second click outside lets go.
        click(s, 900, 900, tools: tools)
        XCTAssertNil(s.extras.single)
        // One step to undo, the box and its words.
        s.undo()
        XCTAssertEqual(s.textList, [])
        s.redo()
        XCTAssertEqual(s.textList.map(\.text), ["Grace\nand peace"])

        // An empty box goes when the typing ends.
        tools.select(.text)
        click(s, 100, 400, tools: tools)
        s.extras.commitEditing()
        XCTAssertEqual(s.textList.count, 1)

        // The lasso: a click chooses a box; a drag starting on a box that isn't chosen draws a loop
        // (it doesn't move it); a chosen box drags at once; a second click types in it.
        tools.select(.lasso)
        let t = s.textList[0], c = DrawingTexts.center(t)
        click(s, c.x, c.y, tools: tools, to: (Double(c.x) + 50, Double(c.y) + 40))
        XCTAssertEqual([s.textList[0].x, s.textList[0].y], [t.x, t.y], "a loop, not a move")
        XCTAssertNil(controller.menu, "a loop inside the box holds too little of it to take it (2026-10-28)")
        click(s, 900, 900, tools: tools)
        click(s, c.x, c.y, tools: tools)
        XCTAssertEqual(s.extras.single, 0)
        XCTAssertEqual(controller.menu?.texts, 1)
        XCTAssertEqual(controller.menu?.lasso, false)
        XCTAssertEqual(controller.menu?.style?.bold, true)
        click(s, c.x, c.y, tools: tools, to: (Double(c.x) + 50, Double(c.y) + 40))
        XCTAssertEqual([s.textList[0].x, s.textList[0].y], [t.x + 50, t.y + 40])
        click(s, c.x + 50, c.y + 40, tools: tools)
        XCTAssertEqual(s.extras.editing, 0)
        s.extras.commitEditing()

        // A loop round it: the lasso's selection, and Resize for its corners and Rotate.
        let r = DrawingTexts.bounds(s.textList[0])
        let (x0, y0, x1, y1) = (Double(r.minX) - 20, Double(r.minY) - 20, Double(r.maxX) + 20, Double(r.maxY) + 20)
        s.begin([x0, y0, 0.5], tools: tools)
        for p in [[x1, y0], [x1, y1], [x0, y1], [x0, y0]] {
            s.extend(p + [0.5], tools: tools)
        }
        s.end(height: 700, tools: tools, at: [x0, y0, 0.5])
        XCTAssertNil(s.extras.single)
        XCTAssertEqual(controller.menu?.lasso, true)
        XCTAssertEqual(controller.menu?.transforming, false)
        s.extras.perform(.transform, page: page)
        XCTAssertTrue(s.extras.transforming)

        // Front and Back; Lock keeps it from moving.
        s.extras.choose(texts: [0])
        s.extras.perform(.front, page: page)
        XCTAssertTrue(s.textList[0].front)
        s.extras.perform(.lock, page: page)
        let lockedAt = s.textList[0]
        let lc = DrawingTexts.center(lockedAt)
        click(s, lc.x, lc.y, tools: tools, to: (Double(lc.x) + 80, Double(lc.y)))
        XCTAssertEqual(s.textList[0].x, lockedAt.x)
        s.extras.choose(texts: [0])
        s.extras.perform(.unlock, page: page)
        s.extras.perform(.back, page: page)
        XCTAssertFalse(s.textList[0].front)
        XCTAssertFalse(s.textList[0].locked)
    }

    func testSaveAsDefault() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TextBoxesTests-\(UUID().uuidString)"))
        XCTAssertEqual(TextStyle.saved(defaults), TextStyle())
        var style = TextStyle()
        XCTAssertEqual([style.font, TextStyleControls.number(TextStyle.points(style.size))], ["modern", "24"], "GoodNotes' Modern 24")
        style.font = "classic"; style.size = 40; style.fill = "#dcfce7"; style.shadow = true
        style.save(defaults)
        XCTAssertEqual(TextStyle.saved(defaults), style)
        let placed = DrawingTexts.placed("Words", at: nil, visible: CGRect(x: 0, y: 0, width: 1000, height: 800), pageWidth: 1000, lowest: nil, style: style)
        XCTAssertEqual([placed.font, placed.fill ?? ""], ["classic", "#dcfce7"])
        // A preset sets the box's look (and white words on a dark one).
        var dark = style
        dark.apply(TextStyle.presets[1])
        XCTAssertEqual([dark.fill ?? "", dark.color], ["#334155", "#ffffff"])
        dark.apply(TextStyle.presets[0])
        XCTAssertNil(dark.fill)
        XCTAssertEqual(dark.color, "ink")
        XCTAssertEqual(placed.size, 40)
        XCTAssertTrue(placed.shadow)
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
