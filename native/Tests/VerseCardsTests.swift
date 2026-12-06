import CoreGraphics
import SwiftData
import XCTest

/// Verse cards and maps (lane 3, docs/written-on-the-page.md › Pages with a lot on them): a verse
/// pasted as Add to note writes it can show as a card, live from the Bible with his marks, folded
/// to its reference; turning boxes into cards only sets flags; a page quoting three or more books
/// is a map, which leaves a gloss in the margin beside every verse it quotes. Synthetic words only.
@MainActor
final class VerseCardsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    /// Exactly as Add to note writes a verse (AppModel.passageQuote, NoteMentions.quoted).
    let pasted = "Grace and gracious words.\nExample 1:4 (NASB95)"

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
        VerseCards.provider = nil
        VerseCards.generation = nil
        VerseCards.forget()
        VerseMapsCache.kept = nil
        VerseMapsCache.texts = [:]
    }

    override func tearDown() async throws {
        VerseCards.provider = nil
        VerseCards.generation = nil
        VerseCards.forget()
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.refreshLibrary()
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func box(_ text: String, x: Double = 40, y: Double = 100, width: Double = 900) -> DrawingData.Text {
        var t = DrawingData.Text(x: x, y: y, width: width, size: 23.3, color: "#000000", text: text)
        t.font = "modern"
        return t
    }

    func written(_ y: Double) -> DrawingData.Stroke {
        .init(tool: "pen", color: "ink", size: 4, points: [[40, y, 0.5], [500, y, 0.5]])
    }

    // MARK: Which boxes quote a verse

    func testAddToNoteShapesAreVerseQuotes() throws {
        let q = try XCTUnwrap(VerseCards.quote(in: pasted))
        XCTAssertEqual(q.passage, Daily.Passage(book: "Example", chapter: 1, start: 4, end: 4))
        XCTAssertEqual(q.words, "Grace and gracious words.")
        // A range, a numbered book, a book of three words (Anchor.reference writes an en dash).
        XCTAssertEqual(VerseCards.quote(in: "Words.\n1 Corinthians 13:4–7 (NASB95)")?.passage,
                       Daily.Passage(book: "1 Corinthians", chapter: 13, start: 4, end: 7))
        XCTAssertEqual(VerseCards.quote(in: "Words.\nSong of Solomon 2:4 (NASB95)")?.passage.book, "Song of Solomon")
        // Copy's shape: verse numbers and footnotes above the same reference line, a blank line after.
        XCTAssertEqual(VerseCards.quote(in: "4 Words here.a\n\na Lit something\nExample 1:4 (NASB95)\n")?.passage.start, 4)
        // The model's own Add to note words.
        let model = makeModel()
        let quote = try XCTUnwrap(model.passageQuote(Daily.Passage(book: "Example", chapter: 1, start: 4, end: 4)))
        XCTAssertEqual(quote, pasted)
        XCTAssertNotNil(VerseCards.quote(in: quote))
        // Not quotes: a reference typed in prose, a reference with no words, another Bible's, a book's.
        XCTAssertNil(VerseCards.quote(in: "See John 3:16 (NASB95) on this"))
        XCTAssertNil(VerseCards.quote(in: "Example 1:4 (NASB95)"))
        XCTAssertNil(VerseCards.quote(in: "Words.\nExample 1:4 (ESV)"))
        XCTAssertNil(VerseCards.quote(in: "Words.\nInstitutes · Chapter 8 ¶3"))
        XCTAssertNil(VerseCards.quote(in: "Words.\nsee John 3:16 (NASB95)"))
        XCTAssertNil(VerseCards.quote(in: "Words.\nExample 1:7–4 (NASB95)"), "a range that ends before it starts")
    }

    // MARK: The flags

    /// A page that never had a card is stored as before, byte for byte; the flags are stored only
    /// when set, and the format's check keeps them.
    func testFlagsAreStoredOnlyWhenSet() throws {
        let page = DrawingData(height: 700, paper: "lined", strokes: [written(300)], texts: [box(pasted)])
        let before = try DrawingFormat.encode(page)
        XCTAssertFalse(String(decoding: before, as: UTF8.self).contains("card"))
        XCTAssertFalse(String(decoding: before, as: UTF8.self).contains("folded"))
        XCTAssertEqual(try DrawingFormat.encode(DrawingFormat.decode(before)), before, "an old page reads and saves as it was")

        var carded = page
        carded.texts = VerseCards.carding(page.texts, on: true)
        carded.texts = VerseCards.folding(carded.texts, at: 0)
        let json = String(decoding: try DrawingFormat.encode(carded), as: UTF8.self)
        XCTAssertTrue(json.contains("\"card\":true") && json.contains("\"folded\":true"), json)
        let back = try DrawingFormat.decode(DrawingFormat.encode(carded))
        XCTAssertTrue(back.texts[0].card)
        XCTAssertTrue(back.texts[0].folded)
        XCTAssertEqual(try DrawingFormat.checked(back).texts[0], back.texts[0], "the format's check keeps them")
    }

    /// Turning verses into cards (and back) changes flags and nothing else: every stroke, and every
    /// box's place and width, as they were; a box that isn't a verse quote is left alone.
    func testTurningIntoCardsMovesNothing() {
        let plain = box("A question of my own", y: 400)
        let texts = [box(pasted), plain, box("Other words.\nRomans 8:28 (NASB95)", y: 600)]
        let carded = VerseCards.carding(texts, on: true)
        XCTAssertEqual(carded.map(\.card), [true, false, true])
        for (a, b) in zip(texts, carded) {
            XCTAssertEqual([a.x, a.y, a.width, a.size], [b.x, b.y, b.width, b.size])
            XCTAssertEqual(a.text, b.text, "the words pasted stay in the box (the note still names the verse)")
        }
        XCTAssertEqual(carded[1], plain)
        XCTAssertEqual(VerseCards.counts(carded).quotes, 2)
        XCTAssertEqual(VerseCards.counts(carded).cards, 2)
        let folded = VerseCards.folding(carded, at: 0)
        XCTAssertEqual(VerseCards.carding(folded, on: false), texts, "back into text: exactly as pasted")
        XCTAssertEqual(VerseCards.folding(carded, at: 1), carded, "a plain box doesn't fold")
    }

    /// An open card is never taller than the box was (its reference line became the label), so it
    /// never reaches over writing under it; folded, it's its label's row.
    func testACardFitsInTheBoxItWas() throws {
        let t = box(pasted)
        let plain = DrawingTexts.frame(t)
        var card = t
        card.card = true
        let open = DrawingTexts.frame(card)
        XCTAssertEqual(open.origin, plain.origin)
        XCTAssertEqual(open.width, plain.width)
        XCTAssertLessThanOrEqual(open.height, plain.height)
        card.folded = true
        XCTAssertEqual(DrawingTexts.frame(card).height, VerseCards.labelRow(card), accuracy: 0.01)
        XCTAssertLessThan(DrawingTexts.frame(card).height, open.height)
        // A card whose words were typed over (no reference line now) is a plain box again.
        var typedOver = card
        typedOver.text = "Something else"
        XCTAssertEqual(DrawingTexts.frame(typedOver).height, DrawingTexts.frame(box("Something else")).height)
    }

    /// The fold at the label row's end folds; the reference opens the passage; the words are the
    /// box's own (chosen, dragged).
    func testWhereATapOnACardLands() throws {
        var card = box(pasted)
        card.card = true
        let fold = VerseCards.foldRect(card), label = VerseCards.labelRect(card)
        XCTAssertEqual(VerseCards.tap(card, at: CGPoint(x: fold.midX, y: fold.midY)), .fold)
        XCTAssertEqual(VerseCards.tap(card, at: CGPoint(x: label.minX + 30, y: label.midY)),
                       .open(Daily.Passage(book: "Example", chapter: 1, start: 4, end: 4)))
        let words = DrawingTexts.frame(card)
        XCTAssertNil(VerseCards.tap(card, at: CGPoint(x: words.midX, y: words.maxY - 4)))
        XCTAssertEqual(VerseCards.tap([box("plain", y: 900), card], at: CGPoint(x: fold.midX, y: fold.midY))?.index, 1)
        XCTAssertNil(VerseCards.tap([box(pasted)], at: CGPoint(x: fold.midX, y: fold.midY)), "not a card: a box's own tap")
    }

    // MARK: Live words and marks

    func testACardShowsTheBibleNowWithHisMarks() throws {
        let model = makeModel()
        let chapter = try XCTUnwrap(model.chapter)
        // "gracious" in "Grace and gracious words." (UTF-16 offsets, as marks keep them).
        let anchor = try StudyActions.anchor(in: chapter, start: 4, end: 4, startOffset: 10, endOffset: 18)
        try model.actions.highlight(anchor, color: "green")
        let live = try XCTUnwrap(model.verseCardLive(Daily.Passage(book: "Example", chapter: 1, start: 4, end: 4)))
        XCTAssertEqual(live.words, "Grace and gracious words.")
        XCTAssertEqual(live.marks, [.init(start: 10, end: 18, color: "green")])
        // Two verses joined by a space, a whole-verse mark on the second.
        let whole = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        try model.actions.highlight(whole, color: "gold")
        let two = try XCTUnwrap(model.verseCardLive(Daily.Passage(book: "Example", chapter: 1, start: 1, end: 2)))
        let first = (chapter.verses[0].text as NSString).length
        XCTAssertEqual(two.marks.last, .init(start: first + 1, end: first + 1 + ("Another phrase of grace." as NSString).length, color: "gold"))
        XCTAssertNil(model.verseCardLive(Daily.Passage(book: "Example", chapter: 1, start: 3, end: 3)), "a missing verse: the pasted words stay")

        // Through the provider: the library's words, not the pasted ones, kept until the study changes.
        model.installVerseCards()
        let stale = VerseCards.Quote(passage: Daily.Passage(book: "Example", chapter: 1, start: 4, end: 4), words: "Old pasted words.")
        XCTAssertEqual(VerseCards.live(stale).words, "Grace and gracious words.")
        XCTAssertEqual(VerseCards.live(stale).marks.count, 1)
        VerseCards.provider = nil
        XCTAssertEqual(VerseCards.live(stale).words, "Grace and gracious words.", "no model now: as it last gave them")
        VerseCards.forget()
        XCTAssertEqual(VerseCards.live(stale).words, "Old pasted words.", "never given: the words pasted")
    }

    /// A card draws (open and folded, light and dark) into a bitmap, and folded draws less ink.
    func testACardDraws() throws {
        var card = box(pasted)
        card.card = true
        func ink(_ t: DrawingData.Text) -> Int {
            let w = 1000, h = 400
            let cg = try! XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            cg.setFillColor(gray: 1, alpha: 1)
            cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
            cg.translateBy(x: 0, y: CGFloat(h))
            cg.scaleBy(x: 1, y: -1)
            DrawingTexts.draw(t, in: cg, dark: false)
            let bytes = cg.data!.assumingMemoryBound(to: UInt8.self)
            return (0..<(w * h)).filter { Int(bytes[$0 * 4]) + Int(bytes[$0 * 4 + 1]) + Int(bytes[$0 * 4 + 2]) < 560 }.count
        }
        let open = ink(card)
        card.folded = true
        let folded = ink(card)
        XCTAssertGreaterThan(open, 0)
        XCTAssertGreaterThan(folded, 0, "the reference shows")
        XCTAssertLessThan(folded, open)
    }

    // MARK: Folding on the canvas

    /// The Mac's canvas: Turn Pasted Verses into Cards and a fold are each one step to undo, and
    /// the strokes stay as written.
    func testCardsAndFoldsOnTheCanvasUndo() throws {
        let store = StrokeStore()
        let controller = DrawingController()
        store.controller = controller
        store.extras.controller = controller
        store.strokesList = [written(300)]
        store.textList = [box(pasted), box("plain", y: 500)]
        controller.surface = store
        store.perform(.verseCards(true))
        XCTAssertEqual(store.texts().map(\.card), [true, false])
        store.perform(.foldCard(0))
        XCTAssertTrue(store.texts()[0].folded)
        XCTAssertEqual(store.strokes(), [written(300)])
        store.undo()
        XCTAssertFalse(store.texts()[0].folded)
        XCTAssertTrue(store.texts()[0].card)
        store.undo()
        XCTAssertFalse(store.texts()[0].card)
    }

    /// Folded, saved, opened again: still folded.
    func testAFoldIsKeptWithThePage() throws {
        let model = makeModel()
        var page = DrawingData(height: 700, paper: "lined", strokes: [written(300)], texts: [box(pasted)])
        page.texts = VerseCards.folding(VerseCards.carding(page.texts, on: true), at: 0)
        let saved = try model.actions.saveDrawing(page)
        let read = try XCTUnwrap(model.actions.drawing(saved.uid))
        XCTAssertTrue(read.texts[0].card)
        XCTAssertTrue(read.texts[0].folded)
        XCTAssertEqual(read.strokes, page.strokes)
    }

    // MARK: Maps

    func testThreeBooksMakeAMap() {
        let titus = Daily.Passage(book: "Titus", chapter: 3, start: 12, end: 13)
        let one = [box("Words.\nRomans 8:28 (NASB95)")]
        let two = one + [box("Words.\nActs 17:26 (NASB95)", y: 300)]
        XCTAssertEqual(VerseMaps.books(two, own: titus), ["Titus", "Romans", "Acts"])
        XCTAssertFalse(VerseMaps.isMap(one, own: titus))
        XCTAssertTrue(VerseMaps.isMap(two, own: titus))
        XCTAssertFalse(VerseMaps.isMap(two, own: nil), "a sermon's page: only the books on it")
        XCTAssertTrue(VerseMaps.becameMap(before: one, after: two, own: titus), "the third book arrives")
        XCTAssertFalse(VerseMaps.becameMap(before: two, after: two + [box("Words.\nRomans 5:1 (NASB95)", y: 500)], own: titus),
                       "asked once: it was a map already")
        XCTAssertFalse(VerseMaps.isMap(one + [box("See Acts 17:26 and Genesis 1:1", y: 300)], own: titus), "typed references aren't pasted verses")
        let map = VerseMaps.map(noteUID: "n", name: "", own: titus, texts: two + [box("Words.\nTitus 3:12 (NASB95)", y: 600)])
        XCTAssertEqual(map?.passages.map(\.label), ["Romans 8:28", "Acts 17:26"], "the note's own verse isn't a tab of itself")
        XCTAssertEqual(map.map(VerseMaps.line), "Untitled map")
    }

    /// Every verse a map quotes gets a "↗ Map" gloss, after his notes on that verse and folded into
    /// them by the margin's rules ("Map · title").
    func testAMapLeavesAGlossBesideEveryVerseItQuotes() throws {
        let model = makeModel()
        let chapter = try XCTUnwrap(model.chapter)
        let page = try model.actions.saveDrawing(DrawingData(height: 900, paper: "lined", strokes: [written(800)], texts: [
            box(pasted), box("Words.\nRomans 8:28 (NASB95)", y: 300), box("Words.\nTitus 3:12–13 (NASB95)", y: 500),
        ]))
        let note = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: DrawingFormat.reference(page.uid))
        note.title = "Why does God bring certain people"
        // Two books only: no map.
        let small = try model.actions.saveDrawing(DrawingData(height: 900, paper: "lined", strokes: [], texts: [box(pasted)]))
        _ = try model.actions.newNote(StudyActions.anchor(in: chapter, start: 2, end: 2), body: DrawingFormat.reference(small.uid))
        model.changed()

        let maps = model.verseMaps()
        XCTAssertEqual(maps.map(\.noteUID), [note.uid])
        XCTAssertEqual(maps.first?.books, ["Example", "Romans", "Titus"])
        XCTAssertEqual(maps.first?.passages.map(\.label), ["Example 1:4", "Romans 8:28", "Titus 3:12–13"])

        let glosses = VerseMaps.glosses(maps, book: "Example", chapter: 1, verses: 4)
        XCTAssertEqual(glosses.map(\.verse), [4])
        XCTAssertEqual(glosses.first?.kind, .map)
        XCTAssertEqual(glosses.first?.lines, ["Why does God bring certain people"])
        XCTAssertEqual(glosses.first?.target, note.uid)
        XCTAssertEqual(VerseMaps.glosses(maps, book: "Titus", chapter: 3, verses: 15).map(\.verse), [12, 13], "a range: each verse")

        // Beside his own note on verse 4, the map folds in after it.
        let mine = MarginGloss(verse: 4, kind: .notes, title: "Your notes", lines: ["Mine"], count: 1, target: "x")
        let library = MarginGloss(verse: 4, kind: .commentary, title: "Barnes", lines: ["A line"], target: "barnes")
        let folded = GlossLayout.fold([library, glosses[0], mine])
        XCTAssertEqual(folded.count, 1)
        XCTAssertEqual(folded[0].main.kind, .notes)
        XCTAssertEqual(folded[0].folded.map(\.kind), [.map, .commentary])
        XCTAssertEqual(folded[0].foldLine, "Map · Why does God bring certain people · 1 more")
        // Alone, it's the verse's gloss.
        XCTAssertEqual(GlossLayout.fold(glosses).first?.main.kind, .map)
    }

    // MARK: Claude

    func run(_ ops: [[String: Any]], _ model: AppModel, dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "c", "model": "claude-opus-5-5", "request": "turn my pasted verses into cards", "dryRun": dryRun, "ops": ops],
                      name: "c", model: model)
    }

    func testClaudeTurnsPastedVersesIntoCards() throws {
        let model = makeModel()
        let page = try model.actions.saveDrawing(DrawingData(height: 900, paper: "lined", strokes: [written(800)],
                                                             texts: [box(pasted), box("A thought", y: 400)]))
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        let note = try model.actions.newNote(anchor, body: "Map\n\n" + DrawingFormat.reference(page.uid))
        let dry = run([["op": "verseCards", "note": note.uid]], model, dryRun: true)
        XCTAssertEqual(dry.outcomes.map(\.status), ["would"], "\(dry.problems)")
        XCTAssertEqual(model.actions.body(note), "Map\n\n" + DrawingFormat.reference(page.uid))

        let did = run([["op": "verseCards", "note": note.uid, "fold": true]], model)
        XCTAssertTrue(did.problems.isEmpty, "\(did.problems)")
        let made = try XCTUnwrap(did.outcomes.first?.made["drawing1"])
        XCTAssertEqual(model.actions.body(note), "Map\n\n" + DrawingFormat.reference(made))
        let now = try XCTUnwrap(model.actions.drawing(made))
        XCTAssertEqual(now.texts.map(\.card), [true, false])
        XCTAssertEqual(now.texts.map(\.folded), [true, false])
        XCTAssertEqual(now.strokes, [written(800)], "no stroke moved")
        XCTAssertEqual(now.texts.map(\.y), [100, 400])
        XCTAssertNotNil(model.actions.drawing(page.uid), "the page before stays in the note's history")
        XCTAssertEqual(model.noteMentions()[note.uid]?.map(\.label), ["Example 1:4"], "the note still names the verse")
        XCTAssertEqual(model.actions.current(note)?.draftUID.flatMap { model.actions.draft($0) }?.author, "Claude")

        XCTAssertEqual(run([["op": "verseCards", "note": note.uid, "fold": true]], model).outcomes.map(\.status), ["skip"])
        let back = run([["op": "verseCards", "note": note.uid, "cards": false]], model)
        XCTAssertTrue(back.problems.isEmpty, "\(back.problems)")
        let plain = try XCTUnwrap(model.actions.drawing(XCTUnwrap(back.outcomes.first?.made["drawing1"])))
        XCTAssertEqual(plain.texts, try XCTUnwrap(model.actions.drawing(page.uid)).texts, "back into text: as pasted")

        // Refused before anything runs: a typed note, a page with no pasted verse, a bad field.
        let typed = try model.actions.newNote(anchor, body: "Typed")
        XCTAssertFalse(run([["op": "verseCards", "note": typed.uid]], model).problems.isEmpty)
        let bare = try model.actions.saveDrawing(DrawingData(height: 600, paper: "lined", strokes: [written(100)]))
        let other = try model.actions.newNote(anchor, body: DrawingFormat.reference(bare.uid))
        XCTAssertFalse(run([["op": "verseCards", "note": other.uid]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "verseCards", "note": note.uid, "colour": "red"]], model).problems.isEmpty)
        XCTAssertFalse(run([["op": "verseCards", "note": note.uid, "cards": false, "fold": true]], model).problems.isEmpty)
    }
}
