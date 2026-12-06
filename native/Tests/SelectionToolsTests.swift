import CoreGraphics
import ImageIO
import SwiftData
import XCTest

/// GoodNotes' Auto-deselect, Included in Selection, Take Screenshot and Convert to Text
/// (Model/SelectionTools.swift), on the Mac's box and in the shared model; Claude's
/// `convertHandwriting` op.
@MainActor
final class SelectionToolsTests: XCTestCase {
    // MARK: Auto-deselect

    func testAutoDeselectGoesBackToTheToolBeforeTheEraser() throws {
        var tools = DrawingTools()
        tools.select(.marker)
        tools.select(.eraser)
        XCTAssertFalse(tools.erased(), "off to start, as in GoodNotes")
        XCTAssertEqual(tools.mode, .eraser)
        tools.autoDeselect = true
        XCTAssertTrue(tools.erased())
        XCTAssertEqual(tools.mode, .marker)
        XCTAssertFalse(tools.erased(), "only the eraser goes back")
        // Back to the pen when the tool before was the eraser too, or one this device hasn't (the Mac's one pen).
        tools.select(.ball)
        tools.select(.eraser)
        XCTAssertTrue(tools.erased(available: [.marker, .eraser, .lasso, .text]))
        XCTAssertEqual(tools.mode, .ball)
        var stuck = DrawingTools()
        stuck.mode = .eraser
        stuck.previous = .eraser
        stuck.autoDeselect = true
        stuck.erased()
        XCTAssertEqual(stuck.mode, .ball)
        // Kept with the pens; a set saved before it reads it as off.
        let back = try JSONDecoder().decode(DrawingTools.self, from: JSONEncoder().encode(tools))
        XCTAssertTrue(back.autoDeselect)
        let old = try JSONDecoder().decode(DrawingTools.self, from: Data(#"{"mode":"eraser","previous":"pen"}"#.utf8))
        XCTAssertFalse(old.autoDeselect)
    }

    func testTheMacBoxGoesBackAfterEachErase() {
        let (s, controller) = store()
        var tools = DrawingTools()
        tools.select(.ball)
        tools.select(.eraser)
        tools.autoDeselect = true
        controller.erased = { _ = tools.erased(available: [.ball, .marker, .eraser, .lasso, .text]) }
        s.strokesList = [.init(tool: "pen", color: "ink", size: 4, points: [[100, 100, 0.5], [500, 100, 0.5]])]
        drag(s, from: (300, 60), to: (300, 140), tools: tools)
        XCTAssertEqual(s.strokesList.count, 2, "the precise eraser cut the line in two")
        XCTAssertEqual(tools.mode, .ball, "back to the pen once the eraser lifted")
        // A pen's stroke doesn't count as erasing.
        var erased = 0
        controller.erased = { erased += 1 }
        drag(s, from: (100, 300), to: (400, 300), tools: tools)
        XCTAssertEqual(erased, 0)
        s.undo()
        s.undo()
        XCTAssertEqual(s.strokesList.count, 1, "Undo puts the erased line back")
    }

    // MARK: Included in Selection

    func testIncludedInSelectionKeepsAKindAndSaysWhatItTakes() throws {
        var tools = DrawingTools()
        XCTAssertTrue(tools.lassoTakesAll)
        XCTAssertEqual(tools.lassoTakesSummary, "Everything")
        // Shapes and tape (decision 76) off, for what follows.
        tools.setLasso(.shapes, takes: false)
        tools.setLasso(.tape, takes: false)
        tools.setLasso(.highlighter, takes: false)
        XCTAssertEqual(tools.lassoTakesSummary, "Handwriting, Text Boxes")
        tools.setLasso(.handwriting, takes: false)
        XCTAssertEqual(tools.lassoTakesSummary, "Text Boxes only")
        tools.setLasso(.text, takes: false)
        XCTAssertTrue(tools.lassoTakes(.text), "the last kind on stays on")
        XCTAssertFalse(tools.lassoTakes(tool: "pen"))
        XCTAssertFalse(tools.lassoTakes(tool: "marker"))
        XCTAssertEqual(DrawingTools.LassoKind.of(tool: "marker"), .highlighter)
        XCTAssertEqual(DrawingTools.LassoKind.of(tool: "pen"), .handwriting)
        let back = try JSONDecoder().decode(DrawingTools.self, from: JSONEncoder().encode(tools))
        XCTAssertEqual(DrawingTools.LassoKind.allCases.map(back.lassoTakes), [false, false, true, false, false])
        // A set saved with everything off (before the last kind stayed on) takes everything.
        let none = try JSONDecoder().decode(DrawingTools.self, from: Data(#"{"lassoInk":false,"lassoMarker":false,"lassoText":false}"#.utf8))
        XCTAssertTrue(none.lassoTakesAll)
    }

    func testTheMacLassoTakesOnlyWhatsIncluded() {
        let (s, controller) = store()
        s.strokesList = [
            .init(tool: "pen", color: "ink", size: 4, points: [[100, 100, 0.5], [300, 120, 0.5]]),
            .init(tool: "marker", color: "gold", size: 20, points: [[100, 160, 0.5], [300, 160, 0.5]]),
        ]
        s.textList = [DrawingTexts.placed("Grace", at: CGPoint(x: 100, y: 200), visible: .zero, pageWidth: 400, lowest: nil)]
        var tools = DrawingTools()
        tools.select(.lasso)
        tools.lassoStyle = .rectangle
        let around = { self.drag(s, from: (50, 50), to: (950, 600), tools: tools) }
        around()
        XCTAssertEqual(controller.selected, 3, "everything")
        tools.setLasso(.text, takes: false)
        around()
        XCTAssertEqual(controller.selected, 2, "the strokes")
        tools.setLasso(.handwriting, takes: false)
        around()
        XCTAssertEqual(controller.selected, 1, "the highlighter only")
        XCTAssertEqual(s.extras.box.map { Int($0.minY) }, 150)
        tools.setLasso(.text, takes: true)
        tools.setLasso(.highlighter, takes: false)
        around()
        XCTAssertEqual(controller.menu?.texts, 1)
        XCTAssertEqual(controller.menu?.strokes, 0)
    }

    // MARK: Take Screenshot

    func testAScreenshotIsWhatsChosenOnWhite() throws {
        let (s, controller) = store()
        s.strokesList = [
            .init(tool: "pen", color: "blue", size: 6, points: [[100, 100, 0.5], [400, 140, 0.5]]),
            .init(tool: "pen", color: "red", size: 6, points: [[100, 500, 0.5], [400, 540, 0.5]]),
        ]
        var shot: DrawingData?
        controller.screenshot = { shot = $0 }
        var tools = DrawingTools()
        tools.select(.lasso)
        tools.lassoStyle = .rectangle
        drag(s, from: (50, 50), to: (450, 200), tools: tools)
        XCTAssertNotNil(controller.menu, "the Object Menu, with Take Screenshot in More")
        s.perform(.screenshot)
        let chosen = try XCTUnwrap(shot)
        XCTAssertEqual(chosen.strokes.map(\.color), ["blue"], "only what the lasso holds")
        let region = try XCTUnwrap(SelectionPicture.region(chosen))
        XCTAssertEqual(region.minX, 100 - 3 - SelectionPicture.margin, accuracy: 0.5)
        // Drawn three pixels a unit, white round blue ink.
        var copied: Data?
        let kept = PictureClipboard.copy
        PictureClipboard.copy = { copied = $0 }
        defer { PictureClipboard.copy = kept }
        let png = try SelectionPicture.png(chosen)
        PictureClipboard.copy(png)
        XCTAssertEqual(copied, png, "the picture goes to the clipboard as it is (a test's own, not the real one)")
        let image = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let px = SelectionPicture.pixelSize(region)
        XCTAssertEqual([image.width, image.height], [px.width, px.height])
        XCTAssertEqual(image.width, Int((region.width * 3).rounded()))
        let pixels = rgba(image)
        XCTAssertEqual(pixels(2, 2), [255, 255, 255], "white at the corner")
        let mid = pixels(image.width / 2, image.height / 2)
        XCTAssertGreaterThan(mid[2], mid[0] + 40, "the blue ink in the middle: \(mid)")
        // A huge selection stays within 4096 pixels a side.
        XCTAssertLessThanOrEqual(SelectionPicture.pixelSize(CGRect(x: 0, y: 0, width: 1000, height: 6000)).height, 4096)
        XCTAssertEqual(SelectionPicture.filename("Romans 8:28"), "Romans 8.28 screenshot")
    }

    /// A text box hundreds of lines long stays within 4096 pixels a side, and a narrow tall one is
    /// at least 64 pixels across.
    func testATallTextBoxScreenshotStaysWithinTheCap() throws {
        var tall = DrawingData.Text(x: 100, y: 100, width: 200, size: 40, color: "ink",
                                    text: Array(repeating: "a", count: 500).joined(separator: "\n"))
        XCTAssertEqual(tall.text.count, 999)
        let chosen = DrawingData(width: 1000, height: 6000, paper: "lined", strokes: [], texts: [tall])
        let region = try XCTUnwrap(SelectionPicture.region(chosen))
        XCTAssertGreaterThan(region.height, 20_000, "500 lines of 50 units")
        let png = try SelectionPicture.png(chosen)
        let image = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertLessThanOrEqual(image.height, 4096)
        XCTAssertGreaterThan(image.height, 4000)
        XCTAssertGreaterThanOrEqual(image.width, 64, "widened with white rather than a sliver")
        XCTAssertEqual([image.width, image.height], [SelectionPicture.pixelSize(region).width, SelectionPicture.pixelSize(region).height])
        // The tallest a box can be (the largest size, the widest spacing), and narrow.
        tall.size = DrawingFormat.textSizes.upperBound
        tall.spacing = DrawingFormat.textSpacings.upperBound
        tall.width = DrawingFormat.leastTextWidth
        let tallest = try XCTUnwrap(SelectionPicture.region(DrawingData(width: 1000, height: 6000, paper: "plain", strokes: [], texts: [tall])))
        let size = SelectionPicture.pixelSize(tallest)
        XCTAssertLessThanOrEqual(size.height, 4096)
        XCTAssertGreaterThanOrEqual(size.width, 64)
    }

    // MARK: Convert to Text

    func testConvertReadsTheHandwritingAndPutsATextBoxInItsPlace() throws {
        let written = HandwritingSearchTests.written("Held by God", x: 80, y: 100) + HandwritingSearchTests.written("Romans eight", x: 80, y: 190)
        let wash = DrawingData.Stroke(tool: "marker", color: "gold", size: 30, points: [[60, 140, 0.5], [520, 140, 0.5]])
        let selection = DrawingData(width: 1000, height: 700, paper: "plain", strokes: written + [wash])
        let reading = HandwritingConversion.read(selection)
        XCTAssertEqual(reading.rows.count, 2, "\(reading.rows)")
        XCTAssertTrue(reading.words.lowercased().contains("held by god"), reading.words)
        XCTAssertTrue(reading.words.lowercased().contains("romans"), reading.words)
        XCTAssertEqual(reading.strokes, written.count, "the highlighter isn't read")
        XCTAssertEqual(reading.color, "ink")
        let ink = try XCTUnwrap(reading.ink)
        var style = TextStyle()
        style.font = "classic"
        style.fill = "#fef08a"
        let box = try XCTUnwrap(HandwritingConversion.textBox(reading.words, reading: reading, style: style, pageWidth: 1000))
        XCTAssertEqual(box.text, reading.words)
        XCTAssertEqual(box.x, ink.minX, accuracy: 0.5, "the words start where the ink did")
        XCTAssertEqual(box.y, ink.minY, accuracy: 0.5)
        XCTAssertEqual(box.font, "classic", "the Text tool's font")
        XCTAssertNil(box.fill, "plain words in the ink's place")
        // Written 64 units tall (Helvetica at 64): typed about as tall, lines about as far apart.
        XCTAssertEqual(box.size, 64, accuracy: 64 * 0.1, "size \(box.size) from rows \(reading.rows.map(\.box.height))")
        XCTAssertEqual(box.spacing * box.size, 90, accuracy: 25)
        XCTAssertEqual(DrawingTexts.lines(box).count, 2, "a line typed for each line written")
        XCTAssertLessThanOrEqual(Double(DrawingTexts.box(box).maxX), 1000)
        let joined = try XCTUnwrap(HandwritingConversion.textBox(reading.words, reading: reading, style: style, pageWidth: 1000, join: true))
        XCTAssertFalse(joined.text.contains("\n"))
        // Nothing to convert: no words, or no handwriting.
        XCTAssertNil(HandwritingConversion.textBox("  ", reading: reading, style: style, pageWidth: 1000))
        let washOnly = HandwritingConversion.read(DrawingData(width: 1000, height: 700, paper: "plain", strokes: [wash]))
        XCTAssertNil(washOnly.ink)
        XCTAssertTrue(washOnly.rows.isEmpty)
        XCTAssertNil(HandwritingConversion.textBox("Held", reading: washOnly, style: style, pageWidth: 1000))
    }

    func testPiecesOfALineAreOneLine() {
        let lines: [HandwritingReading.Line] = [
            .init(text: "by God", x: 300, y: 104, width: 200, height: 52),
            .init(text: "Romans 8", x: 80, y: 200, width: 260, height: 60),
            .init(text: "Held", x: 80, y: 100, width: 140, height: 60),
        ]
        let rows = HandwritingConversion.rows(lines)
        XCTAssertEqual(rows.map(\.text), ["Held by God", "Romans 8"])
        XCTAssertEqual(rows[0].box, CGRect(x: 80, y: 100, width: 420, height: 60))
        XCTAssertEqual(HandwritingConversion.joined("Held by God\n  Romans 8\n\n"), "Held by God Romans 8")
        XCTAssertEqual(HandwritingConversion.color(of: [.init(tool: "pen", color: "blue", size: 3, points: []),
                                                        .init(tool: "pen", color: "ink", size: 3, points: []),
                                                        .init(tool: "pen", color: "blue", size: 3, points: [])]), "blue")
    }

    func testTheMacBoxConvertsAsOneStepToUndo() throws {
        let (s, controller) = store()
        let written = HandwritingSearchTests.written("Held by God", x: 80, y: 100)
        let wash = DrawingData.Stroke(tool: "marker", color: "gold", size: 30, points: [[60, 140, 0.5], [520, 140, 0.5]])
        let elsewhere = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 600, 0.5], [400, 620, 0.5]])
        s.strokesList = written + [wash, elsewhere]
        var handed: DrawingData?
        controller.convert = { handed = $0 }
        var tools = DrawingTools()
        tools.select(.lasso)
        tools.lassoStyle = .rectangle
        drag(s, from: (40, 60), to: (700, 260), tools: tools)
        XCTAssertEqual(controller.selected, written.count + 1, "the writing and the highlighter over it")
        s.perform(.convertToText)
        let chosen = try XCTUnwrap(handed)
        XCTAssertEqual(chosen.strokes.count, written.count + 1)
        let reading = HandwritingConversion.read(chosen)
        let box = try XCTUnwrap(HandwritingConversion.textBox("Held by God", reading: reading, style: TextStyle(), pageWidth: 1000))
        s.perform(.replaceHandwriting(box))
        XCTAssertEqual(s.strokesList, [wash, elsewhere], "the handwriting chosen went; the highlighter and the rest stayed")
        XCTAssertEqual(s.textList.map(\.text), ["Held by God"])
        XCTAssertEqual(s.extras.single, 0, "the new box is chosen, ready to move or restyle")
        s.undo()
        XCTAssertEqual(s.strokesList, written + [wash, elsewhere], "one Undo brings the handwriting back")
        XCTAssertTrue(s.textList.isEmpty)
        s.redo()
        XCTAssertEqual(s.textList.count, 1)
    }

    // MARK: Claude's op

    /// A model on an in-memory study with its own handwriting index (no pages read yet).
    func opsModel() throws -> (AppModel, Library) {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        containers.append(container)
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.handwritingIndex = HandwritingIndex(folder: nil)
        return (model, library)
    }
    var containers: [ModelContainer] = []

    func noteWith(_ model: AppModel, _ library: Library, drawing: String) throws -> Note {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        return try model.actions.newNote(anchor, body: "Sunday\n\n" + DrawingFormat.reference(drawing))
    }

    func run(_ ops: [[String: Any]], _ model: AppModel, dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "c", "model": "claude-opus-5-5", "request": "type up my handwriting", "dryRun": dryRun, "ops": ops], name: "c", model: model)
    }

    /// Recognition the op mustn't run (it's on the main thread): counted while `body` runs.
    func countingRecognition(_ body: () throws -> Void) rethrows -> Int {
        let kept = HandwritingConversion.recognize
        var calls = 0
        HandwritingConversion.recognize = { calls += 1; return kept($0) }
        defer { HandwritingConversion.recognize = kept }
        try body()
        return calls
    }

    func testClaudeConvertsAPagesHandwriting() throws {
        let (model, library) = try opsModel()
        let wash = DrawingData.Stroke(tool: "marker", color: "gold", size: 30, points: [[60, 140, 0.5], [520, 140, 0.5]])
        let page = DrawingData(width: 1000, height: 900, paper: "lined",
                               strokes: HandwritingSearchTests.written("Held by God", x: 80, y: 100) + [wash]
                                   + HandwritingSearchTests.written("Romans eight", x: 80, y: 600))
        let drawing = try model.actions.saveDrawing(page)
        let note = try noteWith(model, library, drawing: drawing.uid)
        let flag = try model.actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 60, y: 580, width: 300, height: 80), label: "")
        // A region with no writing in it, or a note with no drawing, is refused before anything runs.
        XCTAssertFalse(run([["op": "convertHandwriting", "note": note.uid, "region": [600, 300, 200, 100]]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "convertHandwriting", "note": note.uid, "drawing": 2]], model).problems.isEmpty)
        // Not read on this Mac yet, and no words given: refused, nothing changed.
        let unread = run([["op": "convertHandwriting", "note": note.uid, "region": [40, 60, 700, 200]]], model)
        XCTAssertTrue(unread.problems.first?.contains("hasn't read") ?? false, "\(unread.problems)")
        // Read in the background, as HandwritingIndex reads every page.
        model.handwritingIndex?.store(drawing.uid, HandwritingReading.read(page))
        let dry = run([["op": "convertHandwriting", "note": note.uid, "region": [40, 60, 700, 200]]], model, dryRun: true)
        XCTAssertEqual(dry.outcomes.map(\.status), ["would"])
        XCTAssertEqual(model.actions.body(note), "Sunday\n\n" + DrawingFormat.reference(drawing.uid), "a dry run changes nothing")
        // The first line, in the words this Mac read; no recognition runs in the op itself.
        var did: ClaudeOps.Report!
        XCTAssertEqual(countingRecognition { did = run([["op": "convertHandwriting", "note": note.uid, "region": [40, 60, 700, 200]]], model) }, 0)
        XCTAssertTrue(did.problems.isEmpty, "\(did.problems)")
        let made = try XCTUnwrap(did.outcomes.first?.made["drawing"])
        XCTAssertEqual((did.outcomes.first?.made["text"] ?? "").lowercased(), "held by god", "only the region's line: \(did.outcomes)")
        XCTAssertEqual(model.actions.body(note), "Sunday\n\n" + DrawingFormat.reference(made))
        let converted = try XCTUnwrap(model.actions.drawing(made))
        XCTAssertEqual(converted.texts.count, 1)
        XCTAssertEqual(converted.texts[0].size, 64, accuracy: 6.4, "as tall as the writing, from the page's reading")
        XCTAssertTrue(converted.strokes.contains(wash), "the highlighter stays")
        XCTAssertEqual(converted.strokes.count, page.strokes.count - HandwritingSearchTests.written("Held by God", x: 80, y: 100).count)
        XCTAssertNotNil(model.actions.drawing(drawing.uid), "the page as written is kept (the note's earlier revision names it)")
        XCTAssertEqual(model.actions.questionFlag(flag.uid)?.drawingUID, made, "the question moved to the new page")
        // The rest, with Claude's words, run together: nothing to read (the new page isn't read yet).
        var rest: ClaudeOps.Report!
        XCTAssertEqual(countingRecognition { rest = run([["op": "convertHandwriting", "note": note.uid, "text": "Romans 8", "join": true]], model) }, 0)
        XCTAssertTrue(rest.problems.isEmpty, "\(rest.problems)")
        let last = try XCTUnwrap(model.actions.drawing(try XCTUnwrap(rest.outcomes.first?.made["drawing"])))
        XCTAssertEqual(last.texts.map(\.text).last, "Romans 8")
        XCTAssertEqual(last.strokes, [wash])
        XCTAssertFalse(run([["op": "convertHandwriting", "note": note.uid, "text": "x"]], model).problems.isEmpty, "no handwriting left")
    }

    /// Two regions of one page converted by one file: the second finds the page the first made.
    func testTwoConversionsInOneFile() throws {
        let (model, library) = try opsModel()
        let top = HandwritingSearchTests.written("Held by God", x: 80, y: 100), bottom = HandwritingSearchTests.written("Romans eight", x: 80, y: 600)
        let page = DrawingData(width: 1000, height: 900, paper: "lined", strokes: top + bottom)
        let drawing = try model.actions.saveDrawing(page)
        let note = try noteWith(model, library, drawing: drawing.uid)
        model.handwritingIndex?.store(drawing.uid, HandwritingReading.read(page))
        // The same region twice in one file: the second has nothing left, so nothing runs.
        let twice = run([["op": "convertHandwriting", "note": note.uid, "region": [40, 60, 700, 200]],
                         ["op": "convertHandwriting", "note": note.uid, "region": [40, 60, 700, 200]]], model)
        XCTAssertEqual(twice.problems.count, 1, "\(twice.problems)")
        XCTAssertFalse(twice.ran)
        XCTAssertEqual(model.actions.body(note), "Sunday\n\n" + DrawingFormat.reference(drawing.uid))
        // Top and bottom (the second naming the drawing by its ID), then a note added: every op runs.
        let both = run([["op": "convertHandwriting", "note": note.uid, "region": [40, 60, 700, 200]],
                        ["op": "convertHandwriting", "note": note.uid, "drawing": drawing.uid, "region": [40, 560, 700, 200]],
                        ["op": "addNote", "passage": "Example 1:2", "body": "After the conversions"]], model)
        XCTAssertTrue(both.problems.isEmpty, "\(both.problems)")
        XCTAssertEqual(both.outcomes.map(\.status), ["did", "did", "did"])
        let first = try XCTUnwrap(both.outcomes[0].made["drawing"]), second = try XCTUnwrap(both.outcomes[1].made["drawing"])
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(model.actions.body(note), "Sunday\n\n" + DrawingFormat.reference(second), "the note names the last page")
        let final = try XCTUnwrap(model.actions.drawing(second))
        XCTAssertTrue(final.strokes.isEmpty, "both lines converted")
        XCTAssertEqual(final.texts.map { $0.text.lowercased() }, ["held by god", "romans eight"])
        XCTAssertEqual(try XCTUnwrap(model.actions.drawing(first)).strokes.count, bottom.count, "the page between keeps the second line's ink")
    }

    /// A box that runs below the page's foot makes the page taller (as writing there does), and
    /// one past the longest page is refused with the ink kept.
    func testAConversionGrowsThePageOrIsRefused() throws {
        let (model, library) = try opsModel()
        let page = DrawingData(width: 1000, height: 700, paper: "lined", strokes: HandwritingSearchTests.written("Held", x: 80, y: 600))
        let drawing = try model.actions.saveDrawing(page)
        let note = try noteWith(model, library, drawing: drawing.uid)
        let grown = run([["op": "convertHandwriting", "note": note.uid, "text": "Held\nby\nGod\nalways"]], model)
        XCTAssertTrue(grown.problems.isEmpty, "\(grown.problems)")
        let converted = try XCTUnwrap(model.actions.drawing(try XCTUnwrap(grown.outcomes.first?.made["drawing"])))
        let box = try XCTUnwrap(converted.texts.first)
        XCTAssertGreaterThan(Double(DrawingTexts.bounds(box).maxY), 700, "the words run below the old foot")
        XCTAssertGreaterThanOrEqual(Double(converted.height), Double(DrawingTexts.bounds(box).maxY), "the page grew to take them")
        XCTAssertNoThrow(try DrawingFormat.checked(converted))
        // At the foot of the longest page there's no room for them: refused, the ink kept.
        let foot = DrawingData(width: 1000, height: DrawingFormat.maxHeight, paper: "plain",
                               strokes: HandwritingSearchTests.written("Held", x: 80, y: Double(DrawingFormat.maxHeight) - 90))
        let deep = try model.actions.saveDrawing(foot)
        let deepNote = try noteWith(model, library, drawing: deep.uid)
        let refused = run([["op": "convertHandwriting", "note": deepNote.uid, "text": "Held\nby\nGod\nalways\nand\never"]], model)
        XCTAssertFalse(refused.problems.isEmpty)
        XCTAssertEqual(model.actions.body(deepNote), "Sunday\n\n" + DrawingFormat.reference(deep.uid))
        // The sheet's check, on its own.
        let reading = HandwritingConversion.reading(foot, lines: [])
        let tooLow = try XCTUnwrap(HandwritingConversion.textBox("Held\nby\nGod\nalways\nand\never", reading: reading, style: TextStyle(), pageWidth: 1000))
        XCTAssertFalse(HandwritingConversion.fitsOnPage(tooLow))
        XCTAssertNil(HandwritingConversion.replacing(foot, strokes: [0], with: tooLow))
    }

    /// Words longer than a text box holds are refused, not cut short with all the ink replaced.
    func testWordsLongerThanABoxAreRefused() throws {
        let (model, library) = try opsModel()
        let page = DrawingData(width: 1000, height: 700, paper: "plain", strokes: HandwritingSearchTests.written("Held", x: 80, y: 100))
        let drawing = try model.actions.saveDrawing(page)
        let note = try noteWith(model, library, drawing: drawing.uid)
        let long = String(repeating: "grace ", count: 900)  // 5,400 characters
        XCTAssertFalse(HandwritingConversion.fits(long))
        XCTAssertEqual(HandwritingConversion.length(long), 5399, "trimmed, as a box keeps its words")
        XCTAssertTrue(HandwritingConversion.fits(String(repeating: "g", count: DrawingFormat.maxTextLength) + "\n\t "))
        let reading = HandwritingConversion.reading(page, lines: [])
        XCTAssertNil(HandwritingConversion.textBox(long, reading: reading, style: TextStyle(), pageWidth: 1000))
        let refused = run([["op": "convertHandwriting", "note": note.uid, "text": long]], model)
        XCTAssertTrue(refused.problems.first?.contains("more than a text box holds") ?? false, "\(refused.problems)")
        XCTAssertEqual(model.actions.body(note), "Sunday\n\n" + DrawingFormat.reference(drawing.uid), "the ink stays")
        // Recognized words that long are refused when the op runs.
        model.handwritingIndex?.store(drawing.uid, [.init(text: long, x: 80, y: 110, width: 200, height: 60)])
        let read = run([["op": "convertHandwriting", "note": note.uid]], model)
        XCTAssertFalse(read.problems.isEmpty)
        XCTAssertEqual(model.actions.body(note), "Sunday\n\n" + DrawingFormat.reference(drawing.uid))
    }

    // MARK: Helpers

    /// A loop drawn round a passage's verse boxes takes the boxes it mostly holds and what's written
    /// on them, an underline that runs past the loop included (lane S2, the author 2026-10-23: "The lasso
    /// must take all not just the verses"); words beside a box outside the loop stay (2026-10-28);
    /// each stroke once, in the drawing's order. The iPad's lasso uses the same rules.
    func testTheLassoTakesWhatsWrittenOnTheBoxesItTakes() {
        let (s, controller) = store()
        let words = "Filler words long enough to wrap the box onto two lines at the least, and then some more"
        let passage = PagePassage(book: "John", chapter: 3, verses: [.init(number: 16, words: words), .init(number: 17, words: words)])
        s.textList = DrawingTexts.verseBoxes(passage, style: .verse(font: "Helvetica Neue"), top: 100, pageWidth: 1000)
        XCTAssertEqual(s.textList.count, 2)
        let b0 = DrawingTexts.bounds(s.textList[0]), b1 = DrawingTexts.bounds(s.textList[1])
        // The loop holds the boxes but their right-hand eighth.
        let right = b0.maxX - b0.width / 8
        s.strokesList = [
            line([(b0.midX + 40, b0.minY + 30), (right + 20, b0.minY + 31), (b0.maxX - 10, b0.minY + 30)]),  // an underline running past the loop
            line([(b0.maxX - 30, b0.maxY - 4), (b0.maxX + 60, b0.maxY - 3), (b0.maxX + 140, b0.maxY - 2)]),  // words beside it, a third on it
            line([(800, 40), (870, 41), (950, 40)]),  // elsewhere on the page
            line([(b1.midX - 10, b1.midY), (b1.midX, b1.midY + 1), (b1.midX + 10, b1.midY)]),  // inside the loop and on a box: taken once
        ]
        lasso(s, [[b0.minX - 10, b0.minY - 10], [right, b0.minY - 10], [right, b1.maxY + 10], [b0.minX - 10, b1.maxY + 10]])
        XCTAssertEqual(s.extras.selectedTexts, [0, 1])
        XCTAssertEqual(s.extras.selected, [0, 3], "the writing on the boxes goes with them; words beside them and elsewhere stay")
        XCTAssertEqual(controller.selected, 4)
        // The rule itself: a stroke mostly on a box is taken; one a third on it, or beside it in its row, isn't.
        let v = { (p: [(Double, Double)]) in p.map { DrawingSelection.V($0.0, $0.1) } }
        XCTAssertEqual(DrawingSelection.onBoxes([v([(b0.midX, b0.midY), (b0.maxX - 20, b0.midY), (b0.maxX + 60, b0.midY)]),
                                                 v([(b0.maxX - 5, b0.midY), (b0.maxX + 50, b0.midY), (b0.maxX + 90, b0.midY)]),
                                                 v([(b0.maxX + 140, b0.midY), (b0.maxX + 190, b0.midY)])], boxes: [s.textList[0]]), [0])
        XCTAssertEqual(DrawingSelection.taken(enclosed: [4, 2], onBoxes: [2, 0]), [0, 2, 4])
    }

    /// The author, 2026-10-28: "lasso seems to grab more than just what I highlighted in a box". A loop
    /// round a word written beside a verse box, grazing the box's edge, takes that word only: not the
    /// box, not the underline on it, not the writing in the box's rows outside the loop.
    func testTheLassoTakesOnlyWhatItsLoopHolds() {
        let (s, controller) = store()
        let words = "Filler words long enough to wrap the box onto two lines at the least, and then some more"
        s.textList = DrawingTexts.verseBoxes(PagePassage(book: "John", chapter: 3, verses: [.init(number: 16, words: words)]),
                                             style: .verse(font: "Helvetica Neue"), top: 100, pageWidth: 1000)
        let b = DrawingTexts.bounds(s.textList[0])
        s.strokesList = [
            line([(b.maxX + 40, b.midY), (b.maxX + 100, b.midY - 4), (b.maxX + 160, b.midY)]),  // the word beside the verse, looped
            line([(b.minX + 20, b.minY + 30), (b.midX, b.minY + 31), (b.maxX - 20, b.minY + 30)]),  // an underline on the verse
            line([(b.maxX + 40, b.maxY + 8), (b.maxX + 100, b.maxY + 9), (b.maxX + 160, b.maxY + 8)]),  // under the word, in the box's rows
        ]
        // A rectangle round the word whose left side lies just inside the box.
        lasso(s, [[b.maxX - 15, b.midY - 25], [b.maxX + 180, b.midY - 25], [b.maxX + 180, b.midY + 15], [b.maxX - 15, b.midY + 15]])
        XCTAssertEqual(s.extras.selectedTexts, [], "the box it only grazes stays")
        XCTAssertEqual(s.extras.selected, [0], "only the word inside the loop")
        XCTAssertEqual(controller.selected, 1)
        // A loop round the whole box takes it.
        lasso(s, [[b.minX - 10, b.minY - 10], [b.maxX + 10, b.minY - 10], [b.maxX + 10, b.maxY + 2], [b.minX - 10, b.maxY + 2]])
        XCTAssertEqual(s.extras.selectedTexts, [0])
        XCTAssertEqual(s.extras.selected, [1], "with the underline on it")
    }

    private func line(_ points: [(Double, Double)]) -> DrawingData.Stroke {
        .init(tool: "pen", color: "blue", size: 3, points: points.map { [$0.0, $0.1, 0.5] })
    }

    /// Draws a closed lasso loop through these corners on the Mac's canvas.
    private func lasso(_ s: StrokeStore, _ corners: [[Double]]) {
        var tools = DrawingTools()
        tools.select(.lasso)
        let loop = corners + [corners[0]]
        s.begin(loop[0] + [0.5], tools: tools)
        for p in loop.dropFirst() { s.extend(p + [0.5], tools: tools) }
        s.end(height: 700, tools: tools, at: loop[loop.count - 1] + [0.5])
    }

    func store() -> (StrokeStore, DrawingController) {
        let store = StrokeStore()
        let controller = DrawingController()
        store.controller = controller
        store.extras.controller = controller
        store.extras.scale = 1
        return (store, controller)
    }

    func drag(_ s: StrokeStore, from: (Double, Double), to: (Double, Double), tools: DrawingTools) {
        s.begin([from.0, from.1, 0.5], tools: tools)
        for f in [0.25, 0.5, 0.75, 1] { s.extend([from.0 + (to.0 - from.0) * f, from.1 + (to.1 - from.1) * f, 0.5], tools: tools) }
        s.end(height: 700, tools: tools, at: [to.0, to.1, 0.5])
    }

    /// A pixel's red, green and blue.
    func rgba(_ image: CGImage) -> (Int, Int) -> [Int] {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return { x, y in
            let i = (y * w + x) * 4
            return [Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])]
        }
    }
}
