import SwiftData
import XCTest

/// Add to note on a handwritten note (decision 82, the author 2026-10-11: "when I add a verse to a
/// handwritten note, It will add it to the page in black size 14 font automatically as a box I can
/// then move"): the verse goes on the page as a text box at its end, chosen for a drag, not in the
/// note's typed words; the box opens on the note's last page when it was closed; Claude's
/// `addToPage` does the same to a saved page. Since 2026-10-17 (PagePassage) verses go on as a
/// passage: each its own box, its number beside its words, about three fifths of the page wide, a
/// little room between, and the passage's reference once, under the last.
@MainActor
final class VersesOnPageTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    /// Example 1:4 as words, as a quotation or another page pastes it.
    let added = "Grace and gracious words.\nExample 1:4 (NASB95)"
    /// Example 1:4 as Add to note puts it on a handwritten page.
    let addedVerse = "4 Grace and gracious words.\nExample 1:4 (NASB95)"
    let verse4 = PagePassage(book: "Example", chapter: 1, verses: [.init(number: 4, words: "Grace and gracious words.")])

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.refreshLibrary()
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func written(_ y: Double) -> DrawingData.Stroke {
        .init(tool: "pen", color: "ink", size: 4, points: [[40, y, 0.5], [500, y, 0.5]])
    }

    /// The Mac's canvas standing in for the open box, its page loaded.
    func openBox(_ model: AppModel, strokes: [DrawingData.Stroke] = []) -> (StrokeStore, DrawingController) {
        let store = StrokeStore()
        let controller = DrawingController()
        store.controller = controller
        store.extras.controller = controller
        store.strokesList = strokes
        controller.baseline = strokes
        controller.baselineTexts = []
        controller.surface = store
        model.activeDrawing = controller
        return (store, controller)
    }

    // MARK: The look

    func testAVerseIsBlackAtFourteenPoints() {
        let style = TextStyle.verse(font: "classic")
        XCTAssertEqual(style.color, "#000000")
        XCTAssertEqual(TextStyle.points(style.size), 14, "14 in the size menus, which show points")
        XCTAssertEqual(style.size, 23.3)
        XCTAssertEqual(style.font, "classic", "the Text tool's font")
        XCTAssertNil(style.fill, "a plain box")
        XCTAssertTrue(style.isValid)
        XCTAssertEqual(TextStyle.verse(font: "nonsense").font, TextStyle().font)
        XCTAssertEqual(DrawingTexts.shade(style.color, dark: false), DrawingTexts.cgColor("#000000"), "black on white paper")
    }

    /// At the end of the page: under everything on it, from the left margin, to the right edge.
    func testAddedWordsGoUnderEverythingOnThePage() {
        let page = DrawingData(height: 900, paper: "lined", strokes: [written(100), written(520)])
        let box = DrawingTexts.added(added, to: page, style: .verse(font: "modern"))
        XCTAssertEqual(box.y, 520 + 2 + 24 + 16, "under the lowest ink (its half width), then the paste's gap and the padding")
        XCTAssertEqual(box.x, 40)
        XCTAssertEqual(DrawingTexts.box(box).maxX, 1000)
        XCTAssertEqual(box.size, 23.3)
        XCTAssertEqual(DrawingTexts.added(added, to: DrawingData(height: 900, paper: "lined", strokes: []), style: .verse()).y, 56,
                       "a blank page: near its top")
        XCTAssertNil(DrawingTexts.lowest(DrawingData(height: 900, paper: "lined", strokes: [])))
    }

    // MARK: Add to note

    /// The box open (beside the chapter on the iPad): the verse goes on the page, chosen to drag,
    /// and the note's typed words are left alone.
    func testWithTheBoxOpenTheVerseGoesOnThePage() throws {
        let model = makeModel()
        model.selection = .init(start: 1, end: 1)
        model.handwrite()
        XCTAssertNotNil(model.drawing)
        let (store, controller) = openBox(model, strokes: [written(300)])
        var told: [String] = []
        controller.pasted = { told.append($0 + (controller.addingVerse ? " (added)" : "")) }
        let before = try XCTUnwrap(model.editing?.body)
        XCTAssertTrue(model.addsToHandwriting)
        model.selection = .init(start: 4, end: 4)
        model.addSelectionToNote()
        XCTAssertEqual(model.editing?.body, before, "not in the typed words")
        let text = try XCTUnwrap(store.texts().last)
        XCTAssertEqual(text.text, addedVerse)
        XCTAssertTrue(text.verseNumber, "its number beside its words")
        XCTAssertTrue(VerseBoxLook.isVerseBox(text), "on a verse card's paper (lane sermon-verse-cards)")
        XCTAssertEqual(text.color, VerseBoxLook.color)
        XCTAssertEqual(text.size, 23.3)
        XCTAssertEqual(text.x, 40)
        XCTAssertEqual(text.width, DrawingTexts.verseWidth, "not the page's whole width")
        XCTAssertEqual(text.y, 342, "under the writing (its half width), then the paste's gap and the padding")
        XCTAssertEqual(controller.selected, 1, "chosen with the lasso, so a drag moves it")
        XCTAssertEqual(told, [addedVerse + " (added)"], "the box's line says Added")
        XCTAssertFalse(controller.addingVerse)
        // A cross-reference's Add to note does the same, under the first.
        model.addPassageToNote(Daily.Passage(book: "Example", chapter: 1, start: 2, end: 2))
        XCTAssertEqual(store.texts().map(\.text), [addedVerse, "2 Another phrase of grace.\nExample 1:2 (NASB95)"])
        XCTAssertGreaterThan(store.texts()[1].y, Double(DrawingTexts.frame(store.texts()[0]).maxY))
        // Two verses at once: one box (the author, 2026-10-28), the first number hung beside the words,
        // the second raised in them, the reference under them, chosen to drag.
        model.selection = .init(start: 1, end: 2)
        model.addSelectionToNote()
        let one = try XCTUnwrap(store.texts().last)
        XCTAssertEqual(one.text, "1 First phrase, with “punctuation” and <script>literal</script>. ² Another phrase of grace.\nExample 1:1–2 (NASB95)")
        XCTAssertTrue(one.verseNumber)
        XCTAssertTrue(VerseBoxLook.isVerseBox(one))
        XCTAssertEqual(one.width, DrawingTexts.verseWidth)
        XCTAssertEqual(DrawingTexts.lines(one).first?.marker, "1", "the first number in the margin")
        XCTAssertEqual(controller.selected, 1)
        XCTAssertEqual(store.texts().count, 3)
        // Box per verse: a box each, the reference under the last, both chosen to drag together.
        model.addSelectionToNote(perVerse: true)
        XCTAssertEqual(store.texts().suffix(2).map(\.text), ["1 First phrase, with “punctuation” and <script>literal</script>.",
                                                            "2 Another phrase of grace.\nExample 1:1–2 (NASB95)"])
        XCTAssertEqual(controller.selected, 2)
        let pair = store.texts().suffix(2).map { DrawingTexts.box($0) }
        XCTAssertEqual(Double(pair[1].minY - pair[0].maxY), DrawingTexts.verseRoom, accuracy: 0.11)
        // Saved, the note links to the verse on its page.
        XCTAssertTrue(model.finishDrawing(store.drawing(width: 1000, height: 900, paper: "lined")))
        let uid = try XCTUnwrap(model.editing?.noteUID)
        // (Example 1:1–2 takes in the note's own verse, which a note never links to.)
        XCTAssertEqual(Set(model.noteMentions()[uid]?.map(\.label) ?? []), ["Example 1:2", "Example 1:4"])
    }

    // MARK: Write by hand on verses (the author, 2026-10-15)

    /// Write by hand on selected verses: the box opens on a page that starts with each verse in its
    /// own black 14-point box, its number beside it, a little room between them, the passage's
    /// reference under the last, and room beside them and under the last to write; nothing written yet.
    func testWritingByHandStartsThePageWithEachVerse() throws {
        let model = makeModel()
        model.selection = .init(start: 1, end: 2)
        model.handwrite()
        let page = try XCTUnwrap(model.drawing?.initial)
        XCTAssertNil(model.drawing?.replacing, "a new page")
        XCTAssertEqual(model.editing?.body, "", "the typed words are left empty")
        XCTAssertEqual(page.texts.map(\.text), ["1 First phrase, with “punctuation” and <script>literal</script>.",
                                                "2 Another phrase of grace.\nExample 1:1–2 (NASB95)"], "one reference, for the passage")
        XCTAssertTrue(page.strokes.isEmpty)
        XCTAssertEqual(page.paper, DrawingTools.load().paper, "the paper new pages take")
        XCTAssertEqual(page.width, 1000)
        for t in page.texts {
            XCTAssertTrue(VerseBoxLook.isVerseBox(t), "a verse box (lane sermon-verse-cards)")
            XCTAssertEqual(t.color, VerseBoxLook.color)
            XCTAssertEqual(TextStyle.points(t.size), 14)
            XCTAssertEqual(t.x, 40, "from the left margin, as Add to note puts one")
            XCTAssertTrue(t.verseNumber)
            XCTAssertEqual(t.width, 580)
            XCTAssertLessThanOrEqual(Double(DrawingTexts.box(t).maxX), 640, "the right of the page left to write in")
            XCTAssertFalse(t.locked, "the lasso moves it")
        }
        XCTAssertEqual(page.texts[0].y, 56, "near the top")
        let first = DrawingTexts.box(page.texts[0]), second = DrawingTexts.box(page.texts[1])
        XCTAssertEqual(Double(second.minY - first.maxY), 48, accuracy: 0.11, "a little room between the verses")
        XCTAssertGreaterThanOrEqual(Double(page.height), Double(second.maxY) + Double(DrawingFormat.lineGap * 8),
                                    "and room under the last")
        XCTAssertNoThrow(try DrawingFormat.checked(page), "a page the format keeps")
        XCTAssertEqual(try DrawingFormat.checked(page).texts, page.texts, "the numbers' flag kept")
        // The saved page links to the passage.
        XCTAssertEqual(DrawingTexts.words(page).components(separatedBy: "\n").last, "Example 1:1–2 (NASB95)")
    }

    /// The number hangs in the box's margin, in bold, the words and the reference in line beside it
    /// (the same lines as server/drawings.py's test_a_verse_number_hangs_beside_its_words).
    func testAVerseNumberHangsBesideItsWords() throws {
        var verse = DrawingData.Text(x: 40, y: 56, width: 580, size: 23.3, color: "#000000",
                                     text: "13 Grace, and more grace, for all of it, and grace again for every day that comes after this one.\nExample 1:13 (NASB95)")
        verse.font = "modern"
        verse.spacing = 1.17
        verse.verseNumber = true
        let lines = DrawingTexts.lines(verse)
        XCTAssertEqual(lines.map(\.text), ["Grace, and more grace, for all of it, and grace again", "for every day that comes after this one.",
                                           "Example 1:13 (NASB95)"])
        XCTAssertEqual(lines.map(\.marker), ["13", nil, nil])
        XCTAssertEqual(Set(lines.map { ($0.x * 100).rounded() / 100 }), [37.28])
        // Without the flag the number is a word like any other; a first word that isn't a number doesn't hang.
        var plain = verse
        plain.verseNumber = false
        XCTAssertEqual(DrawingTexts.lines(plain).map(\.marker), [nil, nil, nil])
        XCTAssertEqual(DrawingTexts.lines(plain).first?.text, "13 Grace, and more grace, for all of it, and grace again")
        var edited = verse
        edited.text = "Grace first\nExample 1:13 (NASB95)"
        XCTAssertNil(DrawingTexts.lines(edited).first?.marker)
        var listed = verse
        listed.list = "number"
        XCTAssertEqual(DrawingTexts.lines(listed).first?.marker, "13", "a list gives way to the verse")
        // Stored only when set, and read back.
        let data = try JSONEncoder().encode(verse)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"verseNumber\":true"))
        XCTAssertEqual(try JSONDecoder().decode(DrawingData.Text.self, from: data), verse)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("verseNumber"))
    }

    /// Drawn, the numbers sit in the margin left of the words and the right of the page stays clear.
    func testAPassagePageLeavesTheRightToWriteIn() throws {
        let passage = PagePassage(book: "Example", chapter: 1, verses: (13...18).map {
            .init(number: $0, words: "Words of verse \($0), long enough to run onto a second line of the box at fourteen points, and a little more.")
        })
        let page = DrawingTexts.versePage(passage, paper: "plain", style: .verse(font: "modern"))
        XCTAssertEqual(page.texts.count, 6)
        XCTAssertEqual(page.texts.last?.text.components(separatedBy: "\n").last, "Example 1:13–18 (NASB95)")
        let width = page.width, height = page.height
        let cg = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        cg.setFillColor(gray: 1, alpha: 1)
        cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
        cg.translateBy(x: 0, y: CGFloat(height))
        cg.scaleBy(x: 1, y: -1)
        for t in page.texts { DrawingTexts.draw(t, in: cg, dark: false) }
        let image = try XCTUnwrap(cg.makeImage())
        if let dir = ProcessInfo.processInfo.environment["WOL_VERSE_PAGE_PNG"] {
            let url = URL(fileURLWithPath: dir).appending(path: "verse-page.png")
            let out = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(out, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(out))
        }
        let pixels = try XCTUnwrap(cg.data).assumingMemoryBound(to: UInt8.self)
        // Drawn: darker than the verse box's paper and edge (red 251 and 220), as its brown number
        // (138) and its words are.
        func inked(_ xs: Range<Int>, _ ys: Range<Int>) -> Bool {
            for y in ys { for x in xs where pixels[(y * width + x) * 4] < 200 { return true } }
            return false
        }
        let top = Int(DrawingTexts.frame(page.texts[0]).minY), firstLine = top..<(top + 27)
        XCTAssertTrue(inked(40..<70, firstLine), "the first verse's number in the margin")
        XCTAssertFalse(inked(70..<77, firstLine), "a gap between the number and the words")
        XCTAssertTrue(inked(77..<120, firstLine), "the words beside it")
        XCTAssertFalse(inked(640..<width, 0..<height), "the right of the page clear to write in")
        XCTAssertFalse(inked(0..<40, 0..<height), "nothing in the left margin")
    }

    /// Words selected inside a verse: the page starts with those words, not the whole verse.
    func testWritingByHandOnSomeWordsStartsWithThoseWords() throws {
        let model = makeModel()
        model.selection = .init(start: 1, end: 1, startOffset: 6, endOffset: 12)
        model.handwrite()
        XCTAssertEqual(model.drawing?.initial?.texts.map(\.text), ["1 phrase\nExample 1:1 (NASB95)"])
    }

    /// A long run of verses still fits the tallest page: less room under each, never under the
    /// paste's gap, and every box on the page; past what the page holds, the first that fit.
    func testALongRunOfVersesFitsThePage() {
        func run(_ count: Int) -> PagePassage {
            PagePassage(book: "Example", chapter: 1, verses: (1...count).map {
                .init(number: $0, words: "Verse \($0) words that run on long enough to wrap onto a second line of the page at fourteen points.")
            })
        }
        let page = DrawingTexts.versePage(run(45), paper: "lined", style: .verse())
        XCTAssertEqual(page.texts.count, 45)
        XCTAssertLessThanOrEqual(page.height, DrawingFormat.oldMaxHeight, "a page starts within the old limit")
        XCTAssertLessThanOrEqual(Double(page.texts.map { DrawingTexts.box($0).maxY }.max() ?? 0), Double(page.height))
        let gaps = zip(page.texts, page.texts.dropFirst()).map { Double(DrawingTexts.box($1).minY - DrawingTexts.box($0).maxY) }
        XCTAssertTrue(gaps.allSatisfy { $0 >= 23.9 && $0 < DrawingTexts.verseRoom }, "less room between them: \(gaps.prefix(3))")
        XCTAssertEqual(page.texts.last?.text.components(separatedBy: "\n").last, "Example 1:1–45 (NASB95)")
        XCTAssertTrue(DrawingTexts.versePage(PagePassage(book: "Example", chapter: 1, verses: []), paper: "plain", style: .verse()).texts.isEmpty)
        // Too many for the tallest page: the first that fit, each still on it, the reference naming those.
        let all = run(70)
        let full = DrawingTexts.versePage(all, paper: "lined", style: .verse())
        let n = full.texts.count
        XCTAssertLessThan(n, 70)
        XCTAssertGreaterThan(n, 40)
        XCTAssertEqual(full.texts.dropLast().map(\.text), all.verses.prefix(n - 1).map { PagePassage.boxText($0, reference: nil) })
        XCTAssertEqual(full.texts.last?.text, PagePassage.boxText(all.verses[n - 1], reference: "Example 1:1–\(n) (NASB95)"))
        XCTAssertLessThanOrEqual(Double(full.texts.map { DrawingTexts.box($0).maxY }.max() ?? 0), Double(DrawingFormat.oldMaxHeight))
        XCTAssertEqual(DrawingTexts.verseBoxes(all, style: .verse(), top: 40, pageWidth: 1000, most: 3).count, 3, "no more than the page holds")
    }

    /// A card on a verse of a passage shows that verse, though its box ends with the passage's
    /// reference; a page's map still reads the passage (VerseCards).
    func testACardOnAPassageShowsItsOwnVerse() throws {
        let boxes = DrawingTexts.verseBoxes(PagePassage(book: "Example", chapter: 1, verses: [.init(number: 1, words: "First."), .init(number: 2, words: "Second.")]),
                                            style: .verse(), top: 40, pageWidth: 1000)
        XCTAssertNil(VerseCards.quote(boxes[0]), "no reference under it")
        let whole = try XCTUnwrap(VerseCards.quote(boxes[1]))
        XCTAssertEqual(whole.passage, Daily.Passage(book: "Example", chapter: 1, start: 1, end: 2), "the page quotes the passage")
        let shown = VerseCards.shown(boxes[1], whole)
        XCTAssertEqual(shown.passage, Daily.Passage(book: "Example", chapter: 1, start: 2, end: 2))
        XCTAssertEqual(shown.words, "Second.")
        var pasted = DrawingData.Text(x: 40, y: 40, width: 500, size: 23.3, color: "#000000", text: added)
        XCTAssertEqual(VerseCards.shown(pasted, try XCTUnwrap(VerseCards.quote(pasted))).words, "Grace and gracious words.", "a pasted quote as it was")
        pasted.card = true
        XCTAssertFalse(VerseCards.wordsText(boxes[1], words: "2 Second.").verseNumber, "a card's words hang no number")
    }

    /// A verse missing from the source starts no note, as before (no verse is made up for the page).
    func testAMissingVerseStartsNoHandwrittenNote() {
        let model = makeModel()
        model.selection = .init(start: 3, end: 3)
        model.handwrite()
        XCTAssertNil(model.drawing)
    }

    /// A handwritten note open with its box closed (the Mac, where the box covers the window): the
    /// box opens on the note's last page with the verse to add once it loads.
    func testWithTheBoxClosedTheBoxOpensOnTheLastPage() throws {
        let model = makeModel()
        let first = try model.actions.saveDrawing(DrawingData(height: 600, paper: "lined", strokes: [written(100)]))
        let last = try model.actions.saveDrawing(DrawingData(height: 600, paper: "lined", strokes: [written(200)]))
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        let body = "Sunday\n\n" + DrawingFormat.reference(first.uid) + "\n\n" + DrawingFormat.reference(last.uid)
        let note = try model.actions.newNote(anchor, body: body)
        model.open(note)
        XCTAssertNil(model.drawing)
        XCTAssertTrue(model.addsToHandwriting)
        model.selection = .init(start: 4, end: 4)
        model.addSelectionToNote()
        let request = try XCTUnwrap(model.drawing)
        XCTAssertEqual(request.replacing, last.uid)
        XCTAssertEqual(request.adding, .init(words: "", style: TextStyle.verse(), passage: verse4))
        XCTAssertEqual(model.editing?.body, body, "the typed words are left alone")
        // The page loads, then takes the verse (DrawingSheet does this once the canvas has loaded).
        let (store, controller) = openBox(model, strokes: request.initial?.strokes ?? [])
        XCTAssertTrue(controller.loaded)
        XCTAssertEqual(controller.addPassage(verse4, style: TextStyle.verse()), 1)
        XCTAssertEqual(store.texts().map(\.text), [addedVerse])
        XCTAssertTrue(controller.addVerse(added, style: TextStyle.verse()), "words, as a quotation brings them")
        XCTAssertEqual(store.texts().map(\.text), [addedVerse, added])
    }

    /// A commentary's words quoted into a handwritten note go on its page too (the author, 2026-10-12),
    /// in quotation marks with their work and place under them, as a typed note has them.
    func testAQuotationGoesOnTheHandwrittenPage() throws {
        let model = makeModel()
        model.selection = .init(start: 1, end: 1)
        model.handwrite()
        let (store, controller) = openBox(model, strokes: [written(300)])
        var said: [Bool] = []
        controller.pasted = { _ in said.append(controller.addingVerse) }
        let before = try XCTUnwrap(model.editing?.body)
        let q = Quotation(words: "Grace upon grace.", work: "Matthew Henry's Commentary", place: "on Example 1:4")
        XCTAssertTrue(model.addQuotation(q))
        XCTAssertEqual(model.editing?.body, before, "not in the typed words")
        let text = try XCTUnwrap(store.texts().last)
        XCTAssertEqual(text.text, "“Grace upon grace.”\n— Matthew Henry's Commentary, on Example 1:4")
        XCTAssertEqual(text.color, "#000000")
        XCTAssertEqual(text.size, 23.3)
        XCTAssertEqual(controller.selected, 1)
        XCTAssertEqual(said, [true], "the box's line says Added")
    }

    /// The Quote window quotes the words selected in it, trimmed; a cursor alone selects nothing.
    func testTheQuoteWindowTakesTheSelectedWords() throws {
        let text = "First phrase. Grace and gracious words. Last phrase."
        let start = try XCTUnwrap(text.range(of: " Grace and gracious words. ")).lowerBound
        let end = try XCTUnwrap(text.range(of: "Last")).lowerBound
        XCTAssertEqual(Quotation.selectedWords(in: text, start..<end), "Grace and gracious words.")
        XCTAssertNil(Quotation.selectedWords(in: text, start..<start), "a cursor")
        XCTAssertNil(Quotation.selectedWords(in: text, try XCTUnwrap(text.range(of: " "))), "only a space")
        XCTAssertNil(Quotation.selectedWords(in: "Short", start..<end), "a range the text no longer has")
    }

    /// A typed note takes the verse in its words, as before.
    func testATypedNoteTakesTheVerseInItsWords() throws {
        let model = makeModel()
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        model.open(try model.actions.newNote(anchor, body: "Typed"))
        XCTAssertFalse(model.addsToHandwriting)
        model.selection = .init(start: 4, end: 4)
        model.addSelectionToNote()
        XCTAssertNil(model.drawing)
        XCTAssertEqual(model.editing?.body, "Typed\n\n" + added)
    }

    // MARK: Claude's addToPage

    func run(_ ops: [[String: Any]], _ model: AppModel, dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "v", "model": "claude-opus-5-5", "request": "put Example 1:4 on my sermon page", "dryRun": dryRun, "ops": ops],
                      name: "v", model: model)
    }

    func testClaudePutsAVerseOnAHandwrittenPage() throws {
        let model = makeModel()
        let page = try model.actions.saveDrawing(DrawingData(height: 600, paper: "lined", strokes: [written(540)]))
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        let note = try model.actions.newNote(anchor, body: "Sunday\n\n" + DrawingFormat.reference(page.uid))
        let flag = try model.actions.flagQuestion(on: note, drawing: page.uid, region: CGRect(x: 30, y: 520, width: 300, height: 60), label: "")
        let dry = run([["op": "addToPage", "note": note.uid, "passage": "Example 1:4"]], model, dryRun: true)
        XCTAssertEqual(dry.outcomes.map(\.status), ["would"], "\(dry.problems)")
        XCTAssertEqual(model.actions.body(note), "Sunday\n\n" + DrawingFormat.reference(page.uid), "a dry run changes nothing")
        let did = run([["op": "addToPage", "note": note.uid, "passage": "Example 1:4"]], model)
        XCTAssertTrue(did.problems.isEmpty, "\(did.problems)")
        let made = try XCTUnwrap(did.outcomes.first?.made["drawing"])
        XCTAssertEqual(model.actions.body(note), "Sunday\n\n" + DrawingFormat.reference(made))
        let now = try XCTUnwrap(model.actions.drawing(made))
        let box = try XCTUnwrap(now.texts.last)
        XCTAssertEqual(box.text, addedVerse)
        XCTAssertTrue(box.verseNumber)
        XCTAssertEqual(box.width, DrawingTexts.verseWidth)
        XCTAssertTrue(VerseBoxLook.isVerseBox(box), "a verse box (lane sermon-verse-cards)")
        XCTAssertEqual(box.size, 23.3)
        XCTAssertGreaterThan(Double(now.height), Double(DrawingTexts.bounds(box).maxY), "the page grew to take it")
        XCTAssertNoThrow(try DrawingFormat.checked(now))
        XCTAssertEqual(now.strokes, [written(540)], "the ink as written")
        XCTAssertNotNil(model.actions.drawing(page.uid), "the page before stays in the note's history")
        XCTAssertEqual(model.actions.questionFlag(flag.uid)?.drawingUID, made, "the question moved to the new page")
        XCTAssertEqual(model.noteMentions()[note.uid]?.map(\.label), ["Example 1:4"])
        // Again: the page has it already.
        XCTAssertEqual(run([["op": "addToPage", "note": note.uid, "passage": "Example 1:4"]], model).outcomes.map(\.status), ["skip"])
        // Two verses: a box each under the first, the passage's reference under the last.
        let two = run([["op": "addToPage", "note": note.uid, "passage": "Example 1:1–2"]], model)
        XCTAssertTrue(two.problems.isEmpty, "\(two.problems)")
        let after = try XCTUnwrap(model.actions.drawing(try XCTUnwrap(two.outcomes.first?.made["drawing"])))
        XCTAssertEqual(after.texts.map(\.text), [addedVerse, "1 First phrase, with “punctuation” and <script>literal</script>.",
                                                 "2 Another phrase of grace.\nExample 1:1–2 (NASB95)"])
        XCTAssertGreaterThan(after.texts[1].y, Double(DrawingTexts.frame(after.texts[0]).maxY))
        XCTAssertNoThrow(try DrawingFormat.checked(after))
        // A typed note, a missing verse, a page that isn't there: refused before anything runs.
        let typed = try model.actions.newNote(anchor, body: "Typed")
        XCTAssertFalse(run([["op": "addToPage", "note": typed.uid, "passage": "Example 1:4"]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "addToPage", "note": note.uid, "passage": "Example 1:3"]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "addToPage", "note": note.uid, "passage": "Example 1:2", "drawing": 2]], model).problems.isEmpty)
    }

    // MARK: Lane tall-pages

    /// Write by hand on a whole long chapter (176 verses): the page still starts no taller than 6,000
    /// units, with the verses that fit it, and it saves. (With the tallest page at 24,000 the boxes ran
    /// on down to it while the page said 6,000: a page that couldn't be saved.)
    func testWritingByHandOnAVeryLongPassageStartsAPageThatSaves() throws {
        let passage = PagePassage(book: "Example", chapter: 1, verses: (1...176).map {
            .init(number: $0, words: "Verse \($0) words that run on long enough to wrap onto a second line of the page at fourteen points.")
        })
        let page = DrawingTexts.versePage(passage, paper: "lined", style: .verse())
        XCTAssertLessThanOrEqual(page.height, 6000)
        XCTAssertGreaterThan(page.texts.count, 40)
        XCTAssertLessThan(page.texts.count, 176, "the first that fit, the reference naming those")
        XCTAssertLessThanOrEqual(Double(page.texts.map { DrawingTexts.box($0).maxY }.max() ?? 0), 6000)
        XCTAssertNoThrow(try DrawingFormat.checked(page), "a page the format keeps")
        XCTAssertEqual(page.texts.last?.text.components(separatedBy: "\n").last, "Example 1:1–\(page.texts.count) (NASB95)")
        // Added to a page that's there, the same passage runs on as far as the tallest page.
        let added = DrawingTexts.addedVerses(passage, to: page, style: .verse())
        XCTAssertGreaterThan(Double(added.map { DrawingTexts.box($0).maxY }.max() ?? 0), 6000)
        XCTAssertLessThanOrEqual(Double(added.map { DrawingTexts.box($0).maxY }.max() ?? 0), Double(DrawingFormat.maxHeight))
    }

    /// A verse added at the foot of a page written down to 5,990 goes under the writing, past the
    /// old 6,000 units, and the page grows to take it. It was refused, and with the wrong reason:
    /// "The page holds as many text boxes as a page can (200)".
    func testAVerseAddedAtTheFootGoesOnPastTheOldLimit() throws {
        let model = makeModel()
        model.selection = .init(start: 1, end: 1)
        model.handwrite()
        let (store, controller) = openBox(model, strokes: [written(5990)])
        store.pageHeight = 6000
        var grown = 0
        controller.grow = { grown = max(grown, $0) }
        model.selection = .init(start: 4, end: 4)
        model.addSelectionToNote()
        XCTAssertNil(model.problem)
        let text = try XCTUnwrap(store.texts().last)
        XCTAssertEqual(text.text, addedVerse)
        XCTAssertEqual(text.y, 5990 + 2 + 24 + 16, "under the writing: below the old foot")
        XCTAssertGreaterThan(grown, 6000, "and the page is asked to grow to take it")
        XCTAssertLessThanOrEqual(grown, DrawingFormat.maxHeight)
        XCTAssertNoThrow(try DrawingFormat.checked(store.drawing(width: 1000, height: grown, paper: "lined")))
    }

    /// At the foot of the tallest page a passage has no room. The refusal says so, with the way on
    /// from the kind of page it is; the text-boxes message stays for a page that holds 200 of them.
    func testAPageAsLongAsAPageGetsSaysSoAndHowToCarryOn() throws {
        XCTAssertEqual(PagePassage.refusal(texts: 3, on: .sermon), "This page is as long as a page gets. Pages › New Page carries on.")
        XCTAssertEqual(PagePassage.refusal(texts: 3, on: .leaf), "This page is as long as a page gets. Leaf pages › New Page carries on.")
        XCTAssertEqual(PagePassage.refusal(texts: 3, on: .plain), "This page is as long as it gets. Done, then start another page for the rest.")
        for kind in [PagePassage.PageKind.sermon, .leaf, .plain] {
            XCTAssertEqual(PagePassage.refusal(texts: 200, on: kind), "The page holds as many text boxes as a page can (200)")
        }
        // A note's leaf page, written to the foot of the tallest page.
        let model = makeModel()
        model.selection = .init(start: 1, end: 1)
        model.handwrite()
        XCTAssertNotNil(model.drawing?.leafUID)
        XCTAssertEqual(model.drawingPageKind, .leaf)
        // (The model holds the box's controller weakly, and it its canvas: each is kept to the end of the test.)
        let (store, leafBox) = openBox(model, strokes: [written(23_990)])
        store.pageHeight = 24_000
        model.selection = .init(start: 4, end: 4)
        model.addSelectionToNote()
        XCTAssertTrue(store.texts().isEmpty, "no room under the writing")
        XCTAssertEqual(model.problem, "This page is as long as a page gets. Leaf pages › New Page carries on.")
        XCTAssertEqual(model.editing?.body, "", "and the verse didn't go into the typed words instead")
        // A sermon's page.
        let other = makeModel()
        _ = try XCTUnwrap(other.startNewSermon())
        XCTAssertEqual(other.drawingPageKind, .sermon)
        let (sermonStore, sermonBox) = openBox(other, strokes: [written(23_990)])
        XCTAssertTrue(other.addToHandwrittenPage(verse4))
        XCTAssertEqual(other.problem, "This page is as long as a page gets. Pages › New Page carries on.")
        // A page that holds as many boxes as a page can: the text-boxes message, as before.
        let third = makeModel()
        third.selection = .init(start: 1, end: 1)
        third.handwrite()
        let (full, fullBox) = openBox(third)
        full.textList = (0..<DrawingFormat.maxTexts).map { .init(x: 40, y: 40 + Double($0) * 20, width: 300, size: 14, color: "ink", text: "Box \($0)") }
        third.selection = .init(start: 4, end: 4)
        third.addSelectionToNote()
        XCTAssertEqual(third.problem, "The page holds as many text boxes as a page can (200)")
        XCTAssertTrue(sermonStore.texts().isEmpty)
        withExtendedLifetime([leafBox, sermonBox, fullBox]) {}
    }
}
