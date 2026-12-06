import SwiftData
import XCTest

/// The open note as a layer (App/WritingInto.swift, Model/NoteLayer.swift; docs/written-on-the-page.md
/// step 2): highlights made while a note is written into go into it, taking one off takes its words
/// back out, marks made with none open can start a note, and selected words can become its title.
/// Synthetic text only (ModelTests' exampleSource).
@MainActor
final class NoteLayerTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeNoteLayer-\(UUID().uuidString)")
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func anchor(_ verse: Int, _ start: Int? = nil, _ end: Int? = nil) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse, startOffset: start, endOffset: end)
    }

    func select(_ model: AppModel, _ verse: Int, _ start: Int? = nil, _ end: Int? = nil) {
        model.selection = .init(start: verse, end: verse, startOffset: start, endOffset: end)
    }

    func liveAttachments(_ model: AppModel, _ note: Note) -> [NoteAttachment] {
        NoteAttachments.resolved(model.actions.fetch(NoteAttachment.self)).filter { $0.noteUID == note.uid && $0.deletedAt == nil }
    }

    /// Opening a saved note makes it the one written into. A new mark goes into it only through
    /// Add to note (decision 1a, lane ni-editor): then the mark carries its uid and the note is
    /// attached at its words (but not again at its own words, nor twice).
    func testAHighlightGoesIntoTheNoteThroughAddToNote() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        model.open(note)
        XCTAssertNil(model.writingInto)
        XCTAssertNil(model.noteForNewMarks, "no note takes new marks by itself")

        select(model, 4)
        model.highlight("gold")
        let mark = try XCTUnwrap(model.actions.marks(on: anchor(4)).first)
        XCTAssertNil(mark.noteUID, "not by itself")
        model.addSelectionToNote()
        XCTAssertEqual(mark.noteUID, note.uid)
        XCTAssertTrue(model.message?.contains("and 1 mark") ?? false, model.message ?? "")
        XCTAssertEqual(liveAttachments(model, note).map(\.anchor), [try anchor(4)])
        XCTAssertEqual(model.versesIn(note), 1)

        model.highlight("green")  // a restyle is not a new mark
        XCTAssertEqual(liveAttachments(model, note).count, 1)
        select(model, 1)
        model.highlight("blue")
        model.addSelectionToNote()
        XCTAssertEqual(model.actions.marks(on: try anchor(1)).first?.noteUID, note.uid)
        XCTAssertEqual(liveAttachments(model, note).count, 1, "the note shows at its own words already")

        let bracket = try XCTUnwrap(model.noteBracket)
        XCTAssertEqual([bracket.start, bracket.end], [1, 4])
        XCTAssertEqual(bracket.title, "Example 1:1")
    }

    /// Taking a mark off takes its words out of the note, unless another of the note's marks
    /// still covers them; Undo brings the mark and the words back.
    func testRemovingAMarkDetachesItsWordsUnlessAnotherCoversThem() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        model.open(note)
        select(model, 4)
        model.highlight("gold")
        model.addSelectionToNote()
        select(model, 4, 0, 5)  // "Grace"
        model.stackNextStyle = true
        model.highlight("blue", style: "underline")
        model.addSelectionToNote()
        let whole = try XCTUnwrap(model.actions.marks(on: anchor(4)).first)
        let part = try XCTUnwrap(model.actions.marks(on: anchor(4, 0, 5)).first)
        XCTAssertEqual(Set(liveAttachments(model, note).map(\.anchor)), [try anchor(4), try anchor(4, 0, 5)])

        model.removeHighlight(part)
        XCTAssertEqual(Set(liveAttachments(model, note).map(\.anchor)), [try anchor(4), try anchor(4, 0, 5)],
                       "the whole verse's mark still covers the word")
        model.removeHighlight(whole)
        XCTAssertEqual(Set(liveAttachments(model, note).map(\.anchor)), [try anchor(4, 0, 5)])

        model.undoHighlight()
        XCTAssertEqual(model.actions.mark(whole.uid)?.noteUID, note.uid)
        XCTAssertEqual(Set(liveAttachments(model, note).map(\.anchor)), [try anchor(4), try anchor(4, 0, 5)])
        XCTAssertNil(model.problem)
    }

    /// With no note open a mark is only a mark, kept as this window's loose mark; Start a note
    /// from these marks makes a saved note on their verses, titled with the chapter, which they go
    /// into, and opens it and writes into it.
    func testLooseMarksStartANote() throws {
        let model = makeModel()
        select(model, 1)
        model.highlight("gold")
        select(model, 2, 0, 7)  // "Another"
        model.highlight("green")
        XCTAssertNil(model.noteForNewMarks)
        XCTAssertEqual(model.looseMarks.count, 2)
        XCTAssertTrue(model.actions.fetch(NoteAttachment.self).isEmpty)

        model.startNoteFromLooseMarks()
        let uid = try XCTUnwrap(model.editing?.noteUID)
        let note = try XCTUnwrap(model.actions.note(uid))
        XCTAssertEqual(note.title, "Example 1")
        XCTAssertEqual([note.start, note.end], [1, 2])
        XCTAssertEqual(model.editing?.noteUID, uid)
        XCTAssertTrue(model.actions.body(note).contains("Example 1:2 (NASB95)"))
        XCTAssertEqual(model.actions.marks(ofNote: uid).count, 2)
        XCTAssertEqual(Set(liveAttachments(model, note).map(\.anchor)), [try anchor(1), try anchor(2, 0, 7)])
        XCTAssertTrue(model.looseMarks.isEmpty)
        XCTAssertEqual(model.versesIn(note), 2)
    }

    /// Marks either side of a verse missing from the source: the note takes the first mark's verses.
    func testStartingANoteAcrossAMissingVerse() throws {
        let model = makeModel()
        select(model, 2)
        model.highlight("gold")
        select(model, 4)
        model.highlight("gold")
        model.startNoteFromLooseMarks()
        let note = try XCTUnwrap(model.editing?.noteUID.flatMap { model.actions.note($0) })
        XCTAssertEqual([note.start, note.end], [2, 2])
        XCTAssertEqual(liveAttachments(model, note).map(\.anchor), [try anchor(4)])
        XCTAssertNil(model.problem)
    }

    /// Title: the note written into is named after the selected words, underlined in blue as its
    /// title; with none open, a note so titled starts on them and is written into.
    func testTitleFromSelectedWords() throws {
        let model = makeModel()
        select(model, 2, 0, 15)  // "Another phrase "
        model.titleFromSelection()
        let started = try XCTUnwrap(model.editing?.noteUID.flatMap { model.actions.note($0) })
        XCTAssertEqual(started.title, "Another phrase")
        let title = try XCTUnwrap(model.actions.marks(on: anchor(2, 0, 15)).first)
        XCTAssertEqual([title.style, title.color, title.role, title.noteUID], ["underline", "blue", "title", started.uid])

        // The note stays open in the editor (closing it ends writing into it, decision 1a).
        select(model, 4, 0, 5)
        model.titleFromSelection()
        XCTAssertEqual(model.actions.note(started.uid)?.title, "Grace")
        XCTAssertEqual(liveAttachments(model, started).map(\.anchor), [try anchor(4, 0, 5)])

        let long = String(repeating: "word ", count: 60)
        XCTAssertLessThanOrEqual(StudyActions.titleFromWords(long).count, 120)
        XCTAssertFalse(StudyActions.titleFromWords(long).hasSuffix(" "))
        XCTAssertEqual(StudyActions.titleFromWords("  two\nlines  "), "two lines")
    }

    /// Trashing the note stops writing into it; a joined mark doesn't stop an older highlight
    /// change from being undone.
    func testTrashingTheNoteStopsWritingIntoIt() throws {
        let model = makeModel()
        select(model, 1)
        model.highlight("gold")
        let note = try model.actions.newNote(anchor(4), body: "Synthetic note")
        model.writeInto(note.uid)
        model.trash(note.uid)
        XCTAssertNil(model.writingInto)
        XCTAssertNil(model.noteForNewMarks)
        // Joined later (the strip's Start), the first mark's creation still undoes.
        let mark = try XCTUnwrap(model.actions.marks(on: anchor(1)).first)
        mark.noteUID = "someone"
        model.undoHighlight()
        XCTAssertNil(model.problem)
        XCTAssertTrue(model.actions.marks(on: try anchor(1)).isEmpty)
    }

    /// The window remembers which note it writes into on this device (its own key per window).
    func testWritingIntoIsKeptPerWindow() throws {
        guard AppModel.keepsViewSettings else { throw XCTSkip("a scratch store keeps no view settings") }
        let model = makeModel()
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        model.writeInto(note.uid)
        XCTAssertNil(defaults.string(forKey: "writingInto"))
        let again = makeModel()
        XCTAssertNil(again.writingInto)
        model.stopWritingInto()
        XCTAssertNil(defaults.string(forKey: "writingInto"))
    }

    /// The archive carries each highlight's note and role, and an import brings them back.
    func testArchiveCarriesTheNoteAndRole() throws {
        let model = makeModel()
        select(model, 2, 0, 7)
        model.titleFromSelection()
        let uid = try XCTUnwrap(model.editing?.noteUID)
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let row = try XCTUnwrap((archive["highlights"] as? [[String: Any]])?.first)
        XCTAssertEqual(row["note_uid"] as? String, uid)
        XCTAssertEqual(row["role"] as? String, "title")

        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: other.mainContext, library: library)
        let back = try XCTUnwrap(StudyActions(context: other.mainContext).fetch(Mark.self).first)
        XCTAssertEqual([back.noteUID, back.role], [uid, "title"])
    }

    // MARK: Claude's ops

    func run(_ ops: [[String: Any]], _ model: AppModel, dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "mark into my note", "dryRun": dryRun, "ops": ops],
                      name: "test", model: model)
    }

    func testHighlightOpTakesANote() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        let op: [String: Any] = ["op": "highlight", "passage": "Example 1:4", "words": "Grace", "color": "gold", "note": String(note.uid.prefix(8))]
        XCTAssertEqual(run([op], model, dryRun: true).outcomes.map(\.status), ["would"])
        XCTAssertTrue(model.actions.fetch(Mark.self).isEmpty)
        let report = run([op], model)
        XCTAssertEqual(report.outcomes.map(\.status), ["did"], "\(report.outcomes.map(\.detail)) \(report.problems)")
        XCTAssertEqual(model.actions.marks(on: try anchor(4, 0, 5)).first?.noteUID, note.uid)
        XCTAssertEqual(liveAttachments(model, note).map(\.anchor), [try anchor(4, 0, 5)])
        XCTAssertEqual(run([op], model).outcomes.map(\.status), ["skip"])
        // An existing plain mark asked into a note goes into it.
        _ = try model.actions.highlight(anchor(2), color: "green")
        XCTAssertEqual(run([["op": "highlight", "passage": "Example 1:2", "color": "green", "note": note.uid]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.marks(on: try anchor(2)).first?.noteUID, note.uid)
        model.trash(note.uid)
        XCTAssertEqual(run([["op": "highlight", "passage": "Example 1:1", "note": note.uid]], model).outcomes.map(\.status), ["problem"])
    }

    func testTitleFromWordsOp() throws {
        let model = makeModel()
        let report = run([["op": "titleFromWords", "passage": "Example 1:2", "words": "Another phrase", "as": "t"],
                          ["op": "highlight", "passage": "Example 1:4", "note": "@t"]], model)
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did"], "\(report.outcomes.map(\.detail)) \(report.problems)")
        let note = try XCTUnwrap(model.actions.fetch(Note.self).first)
        XCTAssertEqual(note.title, "Another phrase")
        XCTAssertEqual(model.actions.marks(ofNote: note.uid).count, 2)
        let rename = run([["op": "titleFromWords", "passage": "Example 1:4", "words": "gracious words", "note": note.uid]], model)
        XCTAssertEqual(rename.outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.note(note.uid)?.title, "gracious words")
        XCTAssertEqual(run([["op": "titleFromWords", "passage": "Example 1:4", "words": "gracious words", "note": note.uid]], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(run([["op": "titleFromWords", "passage": "Example 1:4", "words": "gracious", "note": note.uid, "as": "x"]], model).outcomes.map(\.status), ["problem"])
    }
}
