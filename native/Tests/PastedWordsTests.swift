import SwiftData
import XCTest

/// Words pasted onto a handwritten page (2026-10-06): the author couldn't paste a verse into his
/// handwriting on the iPad. A verse copied from the chapter comes with its reference, and once the
/// drawing is in the note, the note shows at that verse and links to it.
@MainActor
final class PastedWordsTests: XCTestCase {
    let words = "Grace, and more grace, for all of it.\nExample 2:4 (NASB95)"

    func text(_ words: String, width: Double = 600) -> DrawingData.Text {
        .init(x: 40, y: 60.04, width: width, size: 24, color: "ink", text: words)
    }

    func testTextsAreKeptOnlyWhenThereAreSome() throws {
        let plain = DrawingData(height: 400, paper: "lined", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[1, 1, 0.5]])])
        let stored = String(decoding: try DrawingFormat.encode(plain), as: UTF8.self)
        XCTAssertFalse(stored.contains("texts"), "a drawing without words is stored as before")
        XCTAssertEqual(try DrawingFormat.decode(Data(stored.utf8)).texts, [])
        var pasted = plain
        pasted.texts = [text(words)]
        XCTAssertEqual(try DrawingFormat.decode(DrawingFormat.encode(pasted)), pasted)
    }

    func testTextsAreChecked() throws {
        let page = DrawingData(height: 400, paper: "lined", strokes: [], texts: [text(words)])
        let clean = try DrawingFormat.checked(page)
        XCTAssertEqual(clean.texts.first?.y, 60.0, "rounded as the server rounds")
        XCTAssertEqual(clean.strokes, [], "words alone are enough")
        XCTAssertThrowsError(try DrawingFormat.checked(DrawingData(height: 400, paper: "lined", strokes: [])))
        let good = text(words)
        var bad: [DrawingData.Text] = []
        for change in [{ (t: inout DrawingData.Text) in t.text = "" }, { $0.text = " \n " }, { $0.text = String(repeating: "x", count: 5001) },
                       { $0.size = 4 }, { $0.size = 121 }, { $0.width = 39 }, { $0.x = 1001 }, { $0.y = 401 }, { $0.color = "mauve" },
                       { $0.x = .nan }] {
            var t = good
            change(&t)
            bad.append(t)
        }
        for t in bad {
            XCTAssertThrowsError(try DrawingFormat.checked(DrawingData(height: 400, paper: "lined", strokes: [], texts: [t])), "\(t)")
        }
        XCTAssertThrowsError(try DrawingFormat.checked(DrawingData(height: 400, paper: "lined", strokes: [], texts: Array(repeating: good, count: 201))))
    }

    /// The same lines as server/drawings.py's text_lines (tests/test_drawings.py asserts these too).
    func testLinesBreakAsTheServerBreaksThem() {
        XCTAssertEqual(DrawingTexts.lines(text(words, width: 300)).map(\.text), ["Grace, and more grace, for", "all of it.", "Example 2:4 (NASB95)"])
        XCTAssertEqual(DrawingTexts.lines(text("Unbreakablewordhere\n\nend", width: 100)).map(\.text), ["Unbreak", "ablewor", "dhere", "", "end"])
        let lines = DrawingTexts.lines(text(words, width: 300))
        XCTAssertEqual(lines.map(\.baseline), [21.6, 51.6, 81.6].map { $0 }, accuracy: 0.001)
        XCTAssertEqual(DrawingTexts.frame(text(words, width: 300)), CGRect(x: 40, y: 60.04, width: 300, height: 90))
    }

    /// The archive's drawings are what check_drawing makes of them, byte for byte (test_drawings.py).
    func testTheArchiveWritesTextsAsPythonDoes() throws {
        let d = DrawingData(height: 400, paper: "lined", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [20, 20, 0.5]])],
                            texts: [.init(x: 40, y: 60.5, width: 600, size: 24, color: "ink",
                                          text: "Grace \u{201C}and\u{201D} peace \u{2014} \u{E9}t\u{E9}\n\"Quoted\" \\ back\tslash \u{1F600}\nExample 2:4 (NASB95)")])
        let expected = #"{"v":1,"width":1000,"height":400,"paper":"lined","strokes":[{"tool":"pen","color":"ink","size":4.0,"points":[[10.0,10.0,0.5],[20.0,20.0,0.5]]}],"texts":[{"x":40.0,"y":60.5,"width":600.0,"size":24.0,"color":"ink","text":"Grace \u201cand\u201d peace \u2014 \u00e9t\u00e9\n\"Quoted\" \\ back\tslash \ud83d\ude00\nExample 2:4 (NASB95)"}]}"#
        XCTAssertEqual(StudyExport.serverJSON(try DrawingFormat.checked(d)), expected)
    }

    func testPastedWordsAreCleanedAndPlaced() {
        XCTAssertEqual(DrawingTexts.cleaned("\r\n  Grace\r\nExample 2:4\t(NASB95)\n\n"), "Grace\nExample 2:4 (NASB95)")
        let visible = CGRect(x: 0, y: 400, width: 1000, height: 600)
        // GoodNotes' placing: the box's top left under what's written when that shows, else near the
        // top of what shows, or where pressed, its words inside its padding (16), running to the
        // page's right edge; in the Text tool's style (Modern 24 pt).
        XCTAssertEqual(DrawingTexts.placed(words, at: nil, visible: visible, pageWidth: 1000, lowest: 500).y, 540)
        XCTAssertEqual(DrawingTexts.placed(words, at: nil, visible: visible, pageWidth: 1000, lowest: 120).y, 456)
        let toolbar = DrawingTexts.placed(words, at: nil, visible: visible, pageWidth: 1000, lowest: nil)
        XCTAssertEqual([toolbar.x, toolbar.y, toolbar.width], [40, 456, 944])
        let pressed = DrawingTexts.placed(words, at: CGPoint(x: 300, y: 700), visible: visible, pageWidth: 1000, lowest: nil)
        XCTAssertEqual([pressed.x, pressed.y, pressed.size], [316, 716, 40])
        XCTAssertEqual(pressed.font, "modern")
        XCTAssertEqual(DrawingTexts.box(pressed).maxX, 1000, "to the page's right edge")
        let edge = DrawingTexts.placed(words, at: CGPoint(x: 990, y: 700), visible: visible, pageWidth: 1000, lowest: nil)
        XCTAssertEqual(DrawingTexts.box(edge).maxX, 1000, "kept on the page")
        // The lasso's resize scales the words with the box about their centre (its width kept to
        // the page, so here the box's centre lands where the doubled box's would and it starts at 140).
        let grown = DrawingTexts.applying(DrawingSelection.scaling(about: .init(40, 60), by: 2), to: text(words), width: 1000, height: 6000)
        XCTAssertEqual([grown.x, grown.y, grown.size, grown.width], [140, 60.1, 48, 1000])
    }

    /// The Mac's box: paste, undo and redo, the lasso's delete, and More room moving the words.
    func testTheMacBoxKeepsPastedWords() {
        let store = StrokeStore()
        let controller = DrawingController()
        store.controller = controller
        store.extras.controller = controller
        var told: [String] = []
        controller.pasted = { told.append($0) }
        store.strokesList = [.init(tool: "pen", color: "ink", size: 4, points: [[40, 100, 0.5], [400, 100, 0.5]])]
        store.pasteText("  " + words + "\n", at: nil)
        XCTAssertEqual(store.texts().map(\.text), [words])
        XCTAssertEqual(store.texts().first?.y, 142, "under what's written (its top 24 below, the words inside the padding)")
        XCTAssertEqual(controller.selected, 1, "chosen, to be moved into place")
        XCTAssertEqual(told, [words])
        XCTAssertFalse(store.isEmpty)
        store.shift(dx: 0, dy: 300)
        XCTAssertEqual(store.texts().first?.y, 442)
        store.undo()
        store.undo()
        XCTAssertEqual(store.texts(), [])
        store.redo()
        XCTAssertEqual(store.texts().count, 1)
        store.extras.choose(texts: [0])
        store.perform(.delete)
        XCTAssertEqual(store.texts(), [])
        XCTAssertEqual(store.strokes().count, 1, "the stroke stays")
    }

    // MARK: The note links to the pasted verse

    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2")
            .replacingOccurrences(of: "# Example 1", with: "# Example 2").replacingOccurrences(of: "Example 1:", with: "Example 2:")
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    /// Handwriting on Example 1:1 with Example 2:4 pasted onto the page: once inserted, the note
    /// shows at 2:4 and links the two, as if the reference were typed in its words.
    func testAPastedVerseLinksTheHandwrittenNote() throws {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.refreshLibrary()
        model.location = .init(book: "Example", chapter: 2)
        model.selection = .init(start: 4, end: 4)
        let copied = try XCTUnwrap(model.selectionCopy()?.plain)
        model.location = .init(book: "Example", chapter: 1)
        model.selection = .init(start: 1, end: 1)
        model.handwrite()
        XCTAssertNotNil(model.drawing)
        let page = DrawingData(height: 600, paper: "lined", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[40, 300, 0.5], [400, 300, 0.5]])],
                               texts: [DrawingTexts.placed(DrawingTexts.cleaned(copied), at: nil, visible: CGRect(x: 0, y: 0, width: 1000, height: 600),
                                                           pageWidth: 1000, lowest: nil)])
        XCTAssertTrue(model.finishDrawing(page))
        let uid = try XCTUnwrap(model.editing?.noteUID)
        XCTAssertEqual(model.noteMentions()[uid]?.map(\.label), ["Example 2:4"])
        XCTAssertEqual(model.mentionLinks().map { "\($0.here.label) → \($0.there.label)" }, ["Example 1:1 → Example 2:4"])
        model.location = .init(book: "Example", chapter: 2)
        XCTAssertEqual(model.mentionedVersesInChapter(), [4: 1])
        XCTAssertEqual(model.notesMentioning(verse: 4).map(\.uid), [uid])
        // All notes finds the handwritten note by the words on its page.
        // A word only the page has: not in the note's own verse words, nor in its typed words.
        let quote = try XCTUnwrap(model.actions.note(uid)?.quote).lowercased()
        let pageWord = try XCTUnwrap(copied.split(whereSeparator: { !$0.isLetter }).map(String.init)
            .last { $0.count > 3 && $0 != "Example" && $0 != "NASB" && !quote.contains($0.lowercased()) })
        model.filter.query = pageWord
        XCTAssertEqual(model.allNotes().map(\.uid), [uid], pageWord)
        model.filter.query = "nowhere-on-the-page"
        XCTAssertEqual(model.allNotes().map(\.uid), [])
        model.filter.query = ""
        // The note's own verse pasted onto the page links nothing more.
        XCTAssertEqual(NoteMentions.passages(in: "Example 1:1 (NASB95)", books: [(name: "Example", chapters: 2)],
                                             own: Daily.Passage(book: "Example", chapter: 1, start: 1, end: 1)), [])
    }

    func testMovedNoteReadsLiveTextAcrossAllLeafPagesAndDropsOldReferences() async throws {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.refreshLibrary(); model.location = .init(book: "Example", chapter: 1)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        // Handwriting changed after the first read is read again by the check, off the layout (lane
        // ipad-freezes): the first ask after a change goes on with the words as last read and starts it.
        func settle() async { _ = model.noteMentions(); await model.settleMentionWords(folder: nil, breath: .milliseconds(1)) }
        func page(_ verse: Int) -> DrawingData {
            DrawingData(height: 600, paper: "lined", strokes: [], texts: [.init(x: 40, y: 40, width: 500, size: 20, color: "ink", text: "Another\nExample 2:\(verse) (NASB95)")])
        }
        let old = try model.actions.saveDrawing(page(4))
        let frozen = "Sunday\n\n" + DrawingFormat.reference(old.uid)
        let note = try model.actions.newNote(anchor, body: frozen)
        model.changed()
        XCTAssertEqual(model.noteMentions()[note.uid]?.map(\.label), ["Example 2:4"], "an unmoved note still reads its Drawing")
        XCTAssertTrue(try model.actions.moveNoteHandwriting(note)); model.pageChanged(ink: false)
        let leaf = try XCTUnwrap(model.actions.leaf(WritingLeaves.noteUID(note.uid)))
        model.openLeaf(leaf, page: old.uid)
        XCTAssertTrue(model.keepDrawing(page(2)))
        await settle()
        XCTAssertEqual(model.noteMentions()[note.uid]?.map(\.label), ["Example 2:2"], "the frozen Drawing's old reference is replaced by the leaf's current text")
        try model.actions.writeLeaf(leaf, page: "00000000-0000-0000-0000-000000000099", baseline: [], drawing: page(4)); model.pageChanged(ink: false)
        await settle()
        XCTAssertEqual(model.noteMentions()[note.uid]?.map(\.label), ["Example 2:2", "Example 2:4"], "new named pages count too")
        let baseline = model.actions.leafElements(leaf, page: old.uid)
        try model.actions.writeLeaf(leaf, page: old.uid, baseline: baseline, drawing: DrawingData(height: 600, paper: "lined", strokes: [])); model.pageChanged(ink: false)
        await settle()
        XCTAssertEqual(model.noteMentions()[note.uid]?.map(\.label), ["Example 2:4"], "erased leaf text takes its link away")
        model.filter.query = "Another"
        XCTAssertEqual(model.allNotes().map(\.uid), [note.uid])
        try model.actions.remove(leaf); model.pageChanged(ink: false)
        await settle()
        XCTAssertNil(model.noteMentions()[note.uid]); XCTAssertTrue(model.allNotes().isEmpty, "removed handwriting does not leak frozen Drawing text into lookup")
        XCTAssertEqual(model.actions.body(note), frozen)
        XCTAssertEqual(model.actions.drawing(old.uid), page(4), "the legacy Drawing stays byte-for-byte unchanged")
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
