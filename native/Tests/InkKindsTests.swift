import AppKit
import SwiftData
import XCTest

/// Ink on the Bible's words (Model/InkKinds.swift; decision 106): every go is kept exactly as
/// written, on the word nearest its middle, and drawn from its own strokes at any size or width; no
/// stroke is turned into an underline or an oval, and the underlines and loops kept before 0.81.1 are
/// drawn as written too. The highlighter's stroke becomes a real highlight. Synthetic text only.
@MainActor
final class InkKindsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var storages: [NSTextStorage] = []

    /// Made-up verses, long enough to run over several lines in a narrow column.
    static let source = """
    ---
    book: "Inkland"
    chapter: 1
    testament: OT
    book_order: 1
    verses: 3
    translation: NASB95
    type: scripture
    ---
    # Inkland 1
    Inkland 1:1 — The quick brown fox jumps over the lazy dog while seven bright lanterns glow beside the quiet harbor wall. ^v1
    Inkland 1:2 — Morning bread and evening songs fill the narrow valley where shepherds count their wandering flocks. ^v2
    Inkland 1:3 — Every careful reader marks the pages slowly and returns to them again. ^v3

    """

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(Self.source.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-inkkinds-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Inkland", chapter: 1)
    }

    /// The chapter laid out as the reader lays it out (TextKit 1) at a size and a width.
    func geometry(fontSize: CGFloat, width: CGFloat) throws -> InkGeometry {
        let chapter = try XCTUnwrap(library.chapter("Inkland", 1))
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: fontSize, dark: false)
        let storage = NSTextStorage(attributedString: layout.text)
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let box = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        manager.addTextContainer(box)
        manager.ensureLayout(for: box)
        storages.append(storage)
        return InkGeometry(layout: layout, manager: manager, container: box, origin: CGPoint(x: 28, y: 18))
    }

    /// The span of some words of a verse, by their text.
    func span(verse: Int, _ words: String) throws -> InkSpan {
        let text = try XCTUnwrap(library.chapter("Inkland", 1)?.verses.first { $0.number == verse }?.text) as NSString
        let r = text.range(of: words)
        XCTAssertNotEqual(r.location, NSNotFound)
        return InkSpan(start: verse, end: verse, startOffset: r.location, endOffset: NSMaxRange(r))
    }

    /// The words a range of the laid-out text holds.
    func words(_ g: InkGeometry, _ range: NSRange) -> String {
        (g.layout.text.string as NSString).substring(with: range)
    }

    // MARK: As written

    /// A hand-drawn ring, centred on `c`, `rx` by `ry`, going a little past where it began.
    func ring(_ c: CGPoint, rx: CGFloat, ry: CGFloat, points n: Int = 44) -> [CGPoint] {
        (0...n).map { k -> CGPoint in
            let a = 3.3 + Double(k) / Double(n) * (2 * .pi + 0.25)
            return CGPoint(x: c.x + rx * cos(a) * (1 + 0.03 * sin(5 * a)), y: c.y + ry * sin(a))
        }
    }

    /// The underlines and loops kept before 0.81.1 are drawn exactly as they were written, at any
    /// size and width, even where their words now break over lines; never as a ruled line or an
    /// oval round each line's part (the author, 2026-10-17: "it just auto-shapes things? I hate that.").
    func testUnderlinesAndLoopsKeptBeforeAreDrawnAsWritten() throws {
        let words = try span(verse: 1, "seven bright lanterns glow")
        let g = try geometry(fontSize: 20, width: 2000)
        let part = try XCTUnwrap(g.text.parts(of: XCTUnwrap(g.range(words))).first)
        let em = g.em
        let under = stride(from: part.minX - 4, through: part.maxX + 3, by: 3).map { CGPoint(x: $0, y: part.baseline + 6 + sin($0 / 7) * 1.5) }
        let round = ring(CGPoint(x: (part.minX + part.maxX) / 2, y: part.baseline - 0.3 * em), rx: (part.maxX - part.minX) / 2 + 0.4 * em, ry: 0.75 * em)
        let origin = try XCTUnwrap(g.place(verse: 1, offset: words.startOffset))
        var broke = false
        for (kind, stroke) in [(InkKind.underline, under), (.loop, round)] {
            let ems = ScriptureInks.relative(stroke, origin: origin.origin, em: origin.em)
            let mark = PlacedInk(id: "old-\(kind.rawValue)", verse: 1, offset: words.startOffset,
                                 strokes: [InkStroke(color: "blue", width: 0.12, points: ems, tool: "pen")],
                                 kind: kind, endVerse: 1, endOffset: words.endOffset)
            for (size, width) in [(20.0, 2000.0), (34.0, 150.0), (14.0, 900.0), (28.0, 240.0)] {
                let h = try geometry(fontSize: size, width: width)
                if h.text.parts(of: try XCTUnwrap(h.range(words))).count > 1 { broke = true }
                let at = try XCTUnwrap(h.place(verse: 1, offset: words.startOffset))
                XCTAssertEqual(ScriptureInkLayer.paths(of: mark, at: at, in: h), [ScriptureInks.absolute(ems, origin: at.origin, em: at.em)],
                               "the \(kind.rawValue) as written at \(size) points, \(width) wide")
                XCTAssertEqual(ScriptureInkLayer.strokes(of: mark, at: at, in: h).map(\.tool), ["pen"], "in its own pen")
            }
        }
        XCTAssertTrue(broke, "a narrow column breaks the words over lines")
    }

    /// Free ink, or an underline whose words this layout lacks, shows as it was drawn.
    func testFreeInkAndLostWordsShowTheOriginalStrokes() throws {
        let g = try geometry(fontSize: 20, width: 500)
        let at = try XCTUnwrap(g.place(verse: 1, offset: 4))
        let strokes = [InkStroke(color: "red", width: 0.09, points: [[0, 0, 0.5], [2, 1, 0.5]])]
        let free = PlacedInk(id: "f", verse: 1, offset: 4, strokes: strokes)
        XCTAssertEqual(ScriptureInkLayer.paths(of: free, at: at, in: g), [ScriptureInks.absolute(strokes[0].points, origin: at.origin, em: at.em)])
        let lost = PlacedInk(id: "x", verse: 1, offset: 4, strokes: strokes, kind: .underline, endVerse: 9, endOffset: 3)
        XCTAssertEqual(ScriptureInkLayer.paths(of: lost, at: at, in: g), [ScriptureInks.absolute(strokes[0].points, origin: at.origin, em: at.em)])
    }

    // MARK: The layer, the highlighter and the study

    /// One go is one mark as written, on the word nearest its middle, whatever its strokes look
    /// like: a level line under words, a ring round words on one line or on several, or both in one
    /// go. A tap is nothing; the highlighter asks for a highlight of the words.
    func testTheLayerKeepsEachGoAsWritten() throws {
        let g = try geometry(fontSize: 20, width: 300)
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 360, height: 900))
        layer.geometry = { g }
        var events: [String] = []
        var kept: [(verse: Int, start: Int, strokes: [InkStroke])] = []
        var uids: [String] = []
        var spans: [InkSpan] = []
        layer.onEvent = { event in
            switch event {
            case let .add(uid, verse, start, _, strokes): events.append("free"); kept.append((verse, start, strokes)); uids.append(uid)
            // A go's next stroke joins its mark (each kept as it lifts, lane N1).
            case let .append(uid, strokes): if let i = uids.firstIndex(of: uid) { kept[i].strokes += strokes }
            case let .highlight(span): events.append("highlight"); spans.append(span)
            default: events.append("other")
            }
        }
        func draw(_ stroke: [CGPoint]) {
            layer.began(stroke[0])
            for p in stroke.dropFirst() { layer.moved(p) }
            layer.ended()
        }
        let em = g.em
        let fox = try XCTUnwrap(g.text.parts(of: XCTUnwrap(g.range(span(verse: 1, "brown fox")))).first)
        let underline = stride(from: fox.minX - 2, through: fox.maxX + 2, by: 4).map { CGPoint(x: $0, y: fox.baseline + 0.3 * em) }
        let flocks = try XCTUnwrap(g.text.parts(of: XCTUnwrap(g.range(span(verse: 2, "wandering flocks")))).first)
        let small = ring(CGPoint(x: (flocks.minX + flocks.maxX) / 2, y: flocks.baseline - 6), rx: (flocks.maxX - flocks.minX) / 2 + 8, ry: 15)
        // Round words the column breaks over three lines or more, as in John 14:26.
        let long = try XCTUnwrap(g.range(span(verse: 1, "seven bright lanterns glow beside the quiet harbor wall")))
        let parts = g.text.parts(of: long)
        XCTAssertGreaterThanOrEqual(parts.count, 3, "the words run over several lines")
        let x0 = parts.map(\.minX).min()!, x1 = parts.map(\.maxX).max()!
        let y0 = parts.first!.baseline - em, y1 = parts.last!.baseline + 0.4 * em
        let big = ring(CGPoint(x: (x0 + x1) / 2, y: (y0 + y1) / 2), rx: (x1 - x0) / 2 + 10, ry: (y1 - y0) / 2 + 10, points: 80)
        layer.update(ChapterInk(color: "blue", pencilWrites: true))
        for go in [[underline], [small], [big], [underline, small]] {
            for stroke in go { draw(stroke) }
            layer.finishGo()
        }
        XCTAssertEqual(events, ["free", "free", "free", "free"], "never an underline or a loop")
        XCTAssertEqual(kept.map(\.strokes.count), [1, 1, 1, 2], "one go, one mark, every stroke in it")
        // Drawn back from its word, the big ring is the one stroke written, where it was written,
        // not an oval round each line.
        let big2 = kept[2]
        let at = try XCTUnwrap(g.place(verse: big2.verse, offset: big2.start))
        let back = ScriptureInkLayer.paths(of: PlacedInk(id: "big", verse: big2.verse, offset: big2.start, strokes: big2.strokes), at: at, in: g)
        XCTAssertEqual(back.count, 1)
        let drawn = ScriptureInkLayer.box(back, reach: 0), wanted = ScriptureInkLayer.box([big], reach: 0)
        for (a, b) in [(drawn.minX, wanted.minX), (drawn.maxX, wanted.maxX), (drawn.minY, wanted.minY), (drawn.maxY, wanted.maxY)] {
            XCTAssertEqual(a, b, accuracy: 4, "the ring where it was drawn: \(drawn) against \(wanted)")
        }
        events = []
        layer.began(CGPoint(x: fox.minX, y: fox.baseline)); layer.ended(); layer.finishGo()
        XCTAssertEqual(events, [], "a tap of the Pencil is no mark")
        // The highlighter: a stroke through the words' letters asks for them to be highlighted.
        layer.update(ChapterInk(color: "blue", pencilWrites: true, highlighting: true, highlightColor: "green"))
        draw(stride(from: fox.minX + 2, through: fox.maxX - 2, by: 4).map { CGPoint(x: $0, y: fox.baseline - 0.35 * em) })
        layer.finishGo()
        XCTAssertEqual(events, ["highlight"])
        XCTAssertEqual(spans, [try span(verse: 1, "brown fox")])
    }

    /// Marks kept by kind, in the study and its archive (`scripture_ink`'s `kind` and `note_uid`;
    /// an older archive's rows are free ink); the highlighter's stroke is a real highlight and
    /// leaves nothing selected; the Pencil's double-tap toggles the eraser.
    func testKindsInTheStudyTheArchiveAndTheHighlighter() throws {
        let fox = try span(verse: 1, "quick brown fox")
        // An underline kept before 0.81.1 (no stroke is recognised as one now).
        model.addInk(.underline, on: fox, strokes: [InkStroke(color: "blue", width: 0.09, points: [[0, 1.2, 0.5], [7, 1.2, 0.5]])])
        let ink = try XCTUnwrap(actions.inks(book: "Inkland", chapter: 1).first)
        XCTAssertEqual([ink.kind, ink.quote], ["underline", "quick brown fox"])
        XCTAssertNil(ink.noteUID, "no note is open (Lane 1's noteForNewMarks)")
        XCTAssertEqual(model.chapterInk.first?.kind, .underline)
        XCTAssertEqual(model.chapterInk.first?.span, fox)
        XCTAssertEqual(model.inkKindsSummary, "1 underline")
        ink.noteUID = "note-1"
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var rows = try XCTUnwrap((archive["scripture_ink"] as? [String: Any])?["inks"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["kind"] as? String, "underline")
        XCTAssertEqual(rows.first?["note_uid"] as? String, "note-1")
        // An older row (no kind, no note) comes in as free ink in no note.
        var old = rows[0]
        old["id"] = "older-ink"
        old.removeValue(forKey: "kind")
        old.removeValue(forKey: "note_uid")
        rows.append(old)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try ScriptureInks.importRows(["version": 1, "inks": rows], context: other.mainContext, library: library)
        XCTAssertEqual(report.added, 2)
        let back = try other.mainContext.fetch(FetchDescriptor<ScriptureInk>()).sorted { $0.uid < $1.uid }
        XCTAssertEqual(back.map(\.uid), ["older-ink", ink.uid].sorted())
        XCTAssertEqual(back.first { $0.uid == ink.uid }.map { [$0.kind, $0.noteUID ?? ""] }, ["underline", "note-1"])
        XCTAssertEqual(back.first { $0.uid == "older-ink" }.map { [$0.kind, $0.noteUID ?? "nil"] }, ["free", "nil"])
        // The highlighter: a real highlight on the words, in its colour; nothing stays selected.
        model.scriptureInk.highlightColor = "green"
        let songs = try span(verse: 2, "evening songs")
        model.ink(.highlight(songs))
        let chapter = try XCTUnwrap(library.chapter("Inkland", 1))
        let anchor = try StudyActions.anchor(in: chapter, start: 2, end: 2, startOffset: songs.startOffset, endOffset: songs.endOffset)
        XCTAssertEqual(actions.marks(on: anchor).map(\.color), ["green"])
        XCTAssertNil(model.selection)
        XCTAssertEqual(model.chapterInk.count, 1, "a highlight, not ink")
        // Double-tap or squeeze: the eraser on, then off.
        model.ink(.toggleEraser)
        XCTAssertTrue(model.scriptureInk.erasing)
        model.ink(.toggleEraser)
        XCTAssertFalse(model.scriptureInk.erasing)
        // What the reader passes the layer: the Pencil only on the iPad, the highlighter's colour.
        XCTAssertFalse(model.inkOnChapter(dark: false, pencil: true).pencilWrites, "the Mac has no Pencil")
        XCTAssertEqual(model.inkOnChapter(dark: false).highlightColor, "green")
    }

    // MARK: The drawing box's pens (2026-10-16)

    /// Ink on the words is written with the drawing box's pens: the fountain pen keeps the Pencil's
    /// pressure and its size in ems of the box's units (a unit a point of 18-point text), the
    /// ballpoint writes evenly, the pencil is the format's pencil; older ink is an even line.
    func testInkIsWrittenWithTheDrawingBoxsPens() throws {
        let g = try geometry(fontSize: 20, width: 700)
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 760, height: 600))
        layer.geometry = { g }
        var kept: [[InkStroke]] = []
        layer.onEvent = { if case let .add(_, _, _, _, strokes) = $0 { kept.append(strokes) } }
        let fox = try XCTUnwrap(g.text.parts(of: XCTUnwrap(g.range(span(verse: 1, "brown fox")))).first)
        func scribble(_ pen: BiblePen, size: Double) {
            layer.update(ChapterInk(color: "blue", pen: InkPen(pen: pen, color: "blue", size: size), pencilWrites: true))
            let points = (0...20).map { k in CGPoint(x: fox.minX + CGFloat(k) * 3, y: fox.baseline - 30 + CGFloat(k) * 2.5) }
            layer.began(points[0], pressure: 0.1, time: 0)
            for (k, p) in points.enumerated().dropFirst() { layer.moved(p, pressure: Double(k) / 20, time: Double(k) / 120) }
            layer.ended()
            layer.finishGo()
        }
        scribble(.pen, size: 4)
        let fountain = try XCTUnwrap(kept.last?.first)
        XCTAssertEqual(fountain.tool, "pen")
        XCTAssertEqual(fountain.color, "blue")
        XCTAssertEqual(fountain.width, 4.0 / 18, accuracy: 0.001, "the box's size, in ems")
        let pressures = fountain.points.map { $0[2] }
        XCTAssertLessThan(try XCTUnwrap(pressures.first), 0.2)
        XCTAssertGreaterThan(try XCTUnwrap(pressures.last), 0.9, "the Pencil's pressure is kept")
        scribble(.ball, size: 2.8)
        XCTAssertEqual(Set(try XCTUnwrap(kept.last?.first).points.map { $0[2] }), [0.5], "the ballpoint is an even line")
        scribble(.pencil, size: 3.5)
        XCTAssertEqual(kept.last?.first?.tool, "pencil")
        // As drawn, in the view: the format's stroke at the type's size, pressure and all.
        let at = try XCTUnwrap(g.place(verse: 1, offset: 4))
        let drawn = fountain.drawn(origin: at.origin, em: at.em)
        XCTAssertEqual(drawn.size, 4.0 / 18 * 20, accuracy: 0.01)
        XCTAssertEqual(drawn.points.map { $0[2] }, pressures)
        // Older ink (no tool) is an even line its width wide, as it always was.
        let old = InkStroke(color: "red", width: 0.09, points: [[0, 0, 0.5], [2, 1, 0.5]]).drawn(origin: at.origin, em: at.em)
        XCTAssertEqual(DrawingFormat.penWidth(tool: old.tool, size: old.size, pressure: 0.9), 0.09 * 20, accuracy: 0.001)
        // Kept in the study and its archive with the pen; older JSON without one still reads.
        let json = try JSONEncoder().encode([fountain])
        XCTAssertEqual(try JSONDecoder().decode([InkStroke].self, from: json), [fountain])
        XCTAssertNoThrow(try ScriptureInks.checked([fountain]))
        let older = try JSONDecoder().decode([InkStroke].self, from: Data(#"[{"color":"red","width":0.09,"points":[[0,0,0.5]]}]"#.utf8))
        XCTAssertNil(older.first?.tool)
        XCTAssertThrowsError(try ScriptureInks.checked([InkStroke(color: "red", width: 0.2, points: [[0, 0, 0.5]], tool: "marker")]),
                             "the highlighter makes highlights, never ink")
    }

    /// A long go of writing is kept, a little less finely, rather than refused.
    func testALongGoIsThinnedNotRefused() {
        let long = DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: (0..<20000).map { [Double($0) * 0.1, 0, 0.5] })
        let thinned = ScriptureInks.thinned([long])
        XCTAssertLessThanOrEqual(thinned[0].points.count, ScriptureInks.mostPoints)
        XCTAssertEqual(thinned[0].points.first, long.points.first)
        XCTAssertEqual(thinned[0].points.last, long.points.last)
    }
}
