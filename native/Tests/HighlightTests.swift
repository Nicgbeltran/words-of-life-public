import SwiftData
import XCTest

/// Highlighting as the web app does it (Highlights.swift; server/store.py `highlight`,
/// `erase_highlights`, `undo_highlight`, `save_style`): restyling, stacking, partial erasing, undo
/// that survives a restart, your own styles, and the reader's verse numbers and notes pen.
@MainActor
final class HighlightTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var actions: StudyActions!
    var chapter: Library.Chapter!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        actions = StudyActions(context: container.mainContext, device: "Test")
        chapter = try XCTUnwrap(library.chapter("Example", 1))
    }

    func words(_ verse: Int, _ from: Int, _ to: Int) throws -> Anchor {
        try StudyActions.anchor(in: chapter, start: verse, end: verse, startOffset: from, endOffset: to)
    }

    func testRestyleStackAndUndo() throws {
        let phrase = try words(2, 0, 14)  // "Another phrase"
        let mark = try actions.highlight(phrase, color: "blue")
        try actions.highlight(phrase, color: "rose", style: "underline")
        XCTAssertEqual(actions.marks(on: phrase).count, 1)  // restyled, not doubled
        XCTAssertEqual([mark.color, mark.style], ["rose", "underline"])
        // Stacking a second mark on the same words; a change goes to the one chosen.
        let stacked = try actions.highlight(phrase, color: "gold", additive: true)
        XCTAssertEqual(actions.marks(on: phrase).count, 2)
        try actions.highlight(phrase, color: "green", target: mark)
        XCTAssertEqual([mark.color, stacked.color], ["green", "gold"])
        // Undo, newest first: the restyle, the stack, then back to blue fill.
        try actions.undo(XCTUnwrap(actions.latestHighlightAction()))
        XCTAssertEqual(actions.marks(on: phrase).first { $0.uid == mark.uid }?.color, "rose")
        try actions.undo(XCTUnwrap(actions.latestHighlightAction()))
        XCTAssertEqual(actions.marks(on: phrase).map(\.uid), [mark.uid])
        try actions.undo(XCTUnwrap(actions.latestHighlightAction()))
        let back = try XCTUnwrap(actions.marks(on: phrase).first)
        XCTAssertEqual([back.uid, back.color, back.style], [mark.uid, "blue", "fill"])
        try actions.undo(XCTUnwrap(actions.latestHighlightAction()))
        XCTAssertTrue(actions.marks(on: phrase).isEmpty)  // the first highlight undone too
        XCTAssertNil(actions.latestHighlightAction())
    }

    /// The Key word style (lane my-key-word, W2-09) is one word of one verse: a phrase or verses are
    /// refused, saying so, and a word takes it as any style, Undo included.
    func testAKeyWordIsOneWordOfOneVerse() throws {
        XCTAssertEqual(HighlightStyle.named(HighlightStyle.keyWord)?.label, "Key word")
        XCTAssertThrowsError(try actions.highlight(try words(2, 0, 14), color: "gold", style: HighlightStyle.keyWord), "a phrase")
        XCTAssertThrowsError(try actions.highlight(try StudyActions.anchor(in: chapter, start: 1, end: 2), color: "gold",
                                                   style: HighlightStyle.keyWord), "two verses")
        XCTAssertTrue(actions.allMarkRows().isEmpty, "nothing kept from a refused key word")
        let word = try actions.highlight(try words(2, 0, 7), color: "gold", style: HighlightStyle.keyWord)  // "Another"
        XCTAssertEqual(word.style, "keyword")
        try actions.undo(XCTUnwrap(actions.latestHighlightAction()))
        XCTAssertTrue(actions.liveMarks().isEmpty, "Undo leaves it removed (kept, lane N2)")
    }

    func testErasingPartOfAMarkKeepsTheRestAndUndoes() throws {
        let verse = try StudyActions.anchor(in: chapter, start: 1, end: 2)  // whole verses 1–2
        let mark = try actions.highlight(verse, color: "gold")
        try actions.addTag("promise", to: "highlight", mark.uid)
        let note = try actions.newNote(verse, body: "On both verses", highlightUID: mark.uid)
        XCTAssertEqual(note.highlightUID, mark.uid)
        // Erase "First phrase" from verse 1: the mark splits into what's either side.
        XCTAssertEqual(try actions.erase(try words(1, 0, 12), in: chapter), 1)
        let pieces = actions.fetch(Mark.self).sorted { ($0.start, $0.startOffset) < ($1.start, $1.startOffset) }
        XCTAssertEqual(pieces.count, 1)  // nothing was left before the erased words
        XCTAssertEqual(pieces[0].uid, mark.uid)
        XCTAssertEqual([pieces[0].start, pieces[0].startOffset, pieces[0].end], [1, 12, 2])
        XCTAssertNil(note.highlightUID)  // its words aren't the mark's any more
        // A middle cut leaves two pieces; the second gets the tag.
        try actions.erase(try words(2, 8, 14), in: chapter)  // "phrase" in verse 2
        let three = actions.fetch(Mark.self)
        XCTAssertEqual(three.count, 2)
        let second = try XCTUnwrap(three.first { $0.uid != mark.uid }).uid
        XCTAssertEqual(actions.tags(of: second).map(\.name), ["promise"])
        // Undo both: the whole mark, its tag and its note's link come back.
        try actions.undo(XCTUnwrap(actions.latestHighlightAction()))
        try actions.undo(XCTUnwrap(actions.latestHighlightAction()))
        // The piece Undo took back is kept, removed (lane N2): one highlight shows.
        let whole = try XCTUnwrap(actions.liveMarks().first)
        XCTAssertEqual(actions.liveMarks().count, 1)
        XCTAssertTrue(whole.anchor.sameWords(verse))
        XCTAssertEqual(note.highlightUID, mark.uid)
        XCTAssertTrue(actions.tags(of: second).isEmpty)  // the piece undo removed lost its tag
        XCTAssertEqual(actions.tags(of: mark.uid).map(\.name), ["promise"])
        XCTAssertEqual(try actions.erase(try words(4, 0, 5), in: chapter), 0)  // nothing marked there
    }

    func testUndoIsRefusedWhenTheMarksChangedSince() throws {
        let phrase = try words(2, 0, 7)
        let mark = try actions.highlight(phrase, color: "blue")
        let first = try XCTUnwrap(actions.latestHighlightAction())
        try actions.highlight(phrase, color: "rose")
        XCTAssertThrowsError(try actions.undo(first))  // the creation can't be undone past the restyle
        XCTAssertEqual(mark.color, "rose")
        // The record lasts: a fresh StudyActions (as after a restart) finds the same change to undo.
        try StudyActions(context: container.mainContext).undo(XCTUnwrap(StudyActions(context: container.mainContext).latestHighlightAction()))
        XCTAssertEqual(mark.color, "blue")
    }

    func testYourOwnStyles() throws {
        let preset = try actions.savePreset(name: " Promise ", palette: "", color: "purple", style: "box")
        XCTAssertEqual([preset.name, preset.palette], ["Promise", "My styles"])
        XCTAssertThrowsError(try actions.savePreset(name: "Bad", palette: "x", color: "teal", style: "box"))
        let mark = try actions.highlight(try words(4, 0, 5), color: "gold", preset: preset)
        XCTAssertEqual([mark.color, mark.style, mark.presetName, mark.presetPalette, mark.presetUID], ["purple", "box", "Promise", "My styles", preset.uid])
        try actions.savePreset(name: "Promises", palette: "Covenant", color: "red", style: "underline", editing: preset)
        XCTAssertEqual([mark.color, mark.presetName], ["purple", "Promise"])  // a mark keeps what it was made with
        // In the archive as the web app's style_presets, and back.
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((archive["style_presets"] as? [[String: Any]])?.first?["palette"] as? String, "Covenant")
        XCTAssertEqual((archive["highlights"] as? [[String: Any]])?.first?["preset_id"] as? String, preset.uid)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: other.mainContext, library: library)
        XCTAssertEqual(StudyActions(context: other.mainContext).presets().map(\.name), ["Promises"])
        XCTAssertEqual(StudyActions(context: other.mainContext).fetch(Mark.self).first?.presetUID, preset.uid)
        try actions.remove(preset)
        XCTAssertEqual(mark.presetName, "Promise")
    }

    func testFindingAStyle() throws {
        // As the web palette's search: part of a style's name.
        XCTAssertFalse(HighlightStyle.matching("bracket").isEmpty)
        XCTAssertTrue(HighlightStyle.matching("bracket").allSatisfy { $0.label.lowercased().contains("bracket") })
        XCTAssertTrue(HighlightStyle.matching("  ").isEmpty)
        XCTAssertTrue(HighlightStyle.matching("no such style").isEmpty)
        // Your own styles by name, palette, colour or their style's name.
        let preset = try actions.savePreset(name: "Promise", palette: "Covenant", color: "purple", style: "box")
        for words in ["prom", "COVEN", "purple", HighlightStyle.named("box")?.label ?? "box"] { XCTAssertTrue(HighlightStyle.matches(preset, words), words) }
        XCTAssertFalse(HighlightStyle.matches(preset, "gold"))
    }

    func testShiftClickTakesARangeInSelect() {
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-sel-\(UUID().uuidString)")!,
                             keepsArchive: false)
        let order = (1...5).map { StudyActions.Item(type: "note", uid: "n\($0)") }
        model.toggle(order[1], in: order)
        model.toggle(order[3], extend: true, in: order)
        XCTAssertEqual(model.selectedItems, Set(order[1...3]))
        model.toggle(order[2], in: order)  // a plain click takes one back
        XCTAssertEqual(model.selectedItems, [order[1], order[3]])
        model.toggle(order[0], extend: true, in: order)  // from the last clicked, upwards
        XCTAssertEqual(model.selectedItems, Set(order[0...3]))
    }

    func testTheReaderAndTheHighlightsList() throws {
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-hl-\(UUID().uuidString)")!,
                             keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        // A verse number selects its verse; Shift takes the range.
        model.selectVerse(2, extend: false)
        XCTAssertEqual(model.selection, AppModel.Selection(start: 2, end: 2))
        model.selectVerse(4, extend: true)
        XCTAssertEqual(model.selection, AppModel.Selection(start: 2, end: 4))
        // Notes put a pen after their verses' numbers; a click on it lists them.
        let note = try actions.newNote(try words(1, 0, 5), body: "First")
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: model.notesInChapter(), fontSize: 18, dark: false)
        XCTAssertTrue(layout.targets.contains(.notes(1)))
        XCTAssertFalse(layout.targets.contains(.notes(2)))
        XCTAssertTrue(layout.targets.contains(.verse(4)))
        model.open(.notes(1))
        XCTAssertTrue(model.tiles.allTabs.contains(TabPage.verseStory(.init(book: "Example", chapter: 1, verse: 1)).id))
        XCTAssertEqual(model.notes(onVerse: 1).map(\.uid), [note.uid])
        // New notes and highlights go in the filing notebook; H repeats the last style.
        let book = try actions.notebook(named: "Psalms study")
        model.fileNewIn = book.uid
        model.selection = .init(start: 2, end: 2, startOffset: 0, endOffset: 7)
        model.highlight("green", style: "underline")
        let mark = try XCTUnwrap(model.marksOnSelection().first)
        XCTAssertEqual(mark.notebookUID, book.uid)
        model.selection = .init(start: 4, end: 4, startOffset: 0, endOffset: 5)
        model.repeatLastStyle()
        XCTAssertEqual(model.marksOnSelection().first.map { [$0.color, $0.style] }, ["green", "underline"])
        // The Highlights view, by colour.
        model.filter = NoteFilter(view: "Highlights")
        XCTAssertTrue(model.allNotes().isEmpty)
        XCTAssertEqual(model.allHighlights().count, 2)
        model.filter.color = "blue"
        XCTAssertTrue(model.allHighlights().isEmpty)
        model.undoHighlight()
        model.filter.color = ""
        XCTAssertEqual(model.allHighlights().count, 1)
    }
}
