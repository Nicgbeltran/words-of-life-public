import SwiftData
import XCTest

/// The notes list's lookup (one fetch of the revisions and one of the tags, after each change)
/// gives what the per-note functions give, and the list stays quick on a large study.
@MainActor
final class StudyLookupTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testTheLookupAgreesWithEachNotesOwn() throws {
        let model = makeModel()
        let actions = model.actions
        let chapter = try XCTUnwrap(model.chapter)
        let anchor = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        let plain = try actions.newNote(anchor, body: "One thought", tags: ["grace", "Adoption"])
        let branched = try actions.newNote(anchor, body: "First")
        let first = try XCTUnwrap(actions.current(branched))
        _ = try actions.edit(branched, from: first, body: "On the Mac")
        _ = try actions.edit(branched, from: first, body: "On the iPad")
        model.changed()
        let lookup = model.lookup()
        for note in [plain, branched] {
            XCTAssertEqual(lookup.words[note.uid]?.body, actions.body(note))
            XCTAssertEqual(lookup.words[note.uid]?.written, actions.current(note)?.createdAt)
            XCTAssertEqual(lookup.words[note.uid]?.heads, actions.heads(of: note.uid).count)
            XCTAssertEqual(lookup.tags[note.uid]?.map(\.name) ?? [], actions.tags(of: note.uid).map(\.name))
        }
        XCTAssertEqual(lookup.words[branched.uid]?.heads, 2)
        XCTAssertEqual(lookup.tags[plain.uid]?.map(\.name), ["Adoption", "grace"])
        // A change to the study makes it again.
        _ = try actions.edit(plain, from: actions.current(plain), body: "One thought, changed")
        model.changed()
        XCTAssertEqual(model.lookup().words[plain.uid]?.body, "One thought, changed")
    }

    func testTheNotesListOnAThousandTypedAndFiftyMovedNotes() throws {
        let model = makeModel(), actions = model.actions
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        for i in 0..<1000 { _ = try actions.newNote(anchor, body: "Typed grace note \(i)") }
        for i in 0..<50 {
            let ink = DrawingData.Stroke(tool: "pen", color: "red", size: 8,
                points: [[100, 100, 0.5], [170, 120, 0.5]])
            var drawing = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [ink])
            drawing.texts = [.init(x: 100, y: 200, width: 500, size: 20, color: "ink", text: "Handwritten grace \(i): Example 1:2")]
            let saved = try actions.saveDrawing(drawing)
            let note = try actions.newNote(anchor, body: DrawingFormat.reference(saved.uid))
            XCTAssertTrue(try actions.moveNoteHandwriting(note))
        }
        model.changed(); model.filter.query = "grace"
        let start = Date(), first = model.allNotes()
        let cold = Date().timeIntervalSince(start)
        let again = Date()
        for _ in 0..<5 { XCTAssertEqual(model.allNotes().count, 1050) }
        let warm = Date().timeIntervalSince(again) / 5
        print("allNotes on 1,000 typed + 50 moved notes: first \(Int(cold * 1000)) ms, then \(Int(warm * 1000)) ms each")
        XCTAssertEqual(first.count, 1050)
        XCTAssertLessThan(warm, 0.5, "list scans must not redo each note's leaf migration or page projection")
        let mentions = model.noteMentions()
        XCTAssertEqual(mentions.count, 50, "cached live page text also supplies passage mentions")
    }

    func testDrawingTextCacheTracksTypedNotesLiveLeavesHeldNotesAndNewRevisions() throws {
        let model = makeModel(), actions = model.actions
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        let typed = try actions.newNote(anchor, body: "Only typed words")
        model.changed()
        XCTAssertEqual(model.drawingWords(in: actions.body(typed), note: typed), "")
        var data = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [])
        data.texts = [.init(x: 100, y: 100, width: 500, size: 20, color: "ink", text: "Frozen words")]
        let saved = try actions.saveDrawing(data)
        let note = try actions.newNote(anchor, body: DrawingFormat.reference(saved.uid))
        model.changed()
        XCTAssertTrue(model.drawingWords(in: actions.body(note), note: note).contains("Frozen words"), "unmoved notes keep the legacy fallback")
        XCTAssertTrue(try actions.moveNoteHandwriting(note)); model.changed()
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        let base = actions.leafElements(leaf), page = try XCTUnwrap(actions.leafPages(leaf).first?.0)
        data.texts[0].text = "Live leaf words: Example 1:2"
        _ = try actions.writeLeaf(leaf, page: page, baseline: base, drawing: data)
        model.pageChanged(ink: false)
        XCTAssertTrue(model.drawingWords(in: actions.body(note), note: note).contains("Live leaf words"))
        XCTAssertTrue(model.drawingWords(in: "![Handwritten note](leaf:\(leaf.uid))").contains("Live leaf words"), "callers without a Note still read presentation-only leaf links")
        XCTAssertEqual(model.noteMentions()[note.uid]?.first?.start, 2)
        try actions.remove(leaf); model.pageChanged(ink: false)
        XCTAssertEqual(model.drawingWords(in: actions.body(note), note: note), "")
        try actions.remove(leaf, restore: true); model.pageChanged(ink: false)
        XCTAssertTrue(model.drawingWords(in: actions.body(note), note: note).contains("Live leaf words"))
        data.texts[0].text = "New frozen revision"
        let newer = try actions.saveDrawing(data)
        _ = try actions.edit(note, from: actions.current(note), body: DrawingFormat.reference(newer.uid))
        model.changed()
        XCTAssertTrue(model.drawingWords(in: actions.body(note), note: note).contains("New frozen revision"), "unreplayed legacy writing stays searchable beside the completed leaf")
        LeafMigrationCache.of(container.mainContext).held[note.uid] = "Synthetic ambiguous lineage"
        model.pageChanged(ink: false)
        XCTAssertTrue(model.drawingWords(in: actions.body(note), note: note).contains("New frozen revision"))
        XCTAssertTrue(model.drawingWords(in: actions.body(note), note: note).contains("Live leaf words"))
    }

    func testTheNotesListOnAThousandNotes() throws {
        let model = makeModel()
        let actions = model.actions
        let chapter = try XCTUnwrap(model.chapter)
        let anchor = try StudyActions.anchor(in: chapter, start: 1, end: 1)
        for i in 0..<1000 {
            let note = try actions.newNote(anchor, body: "Note \(i) about grace and adoption", tags: i % 3 == 0 ? ["grace"] : [])
            if i % 2 == 0 { _ = try actions.edit(note, from: actions.current(note), body: "Note \(i), edited, about grace") }
        }
        model.changed()
        model.filter.query = "grace"
        let start = Date()
        let first = model.allNotes()
        let cold = Date().timeIntervalSince(start)
        let again = Date()
        for _ in 0..<5 { _ = model.allNotes() }
        let warm = Date().timeIntervalSince(again) / 5
        // The old way, for comparison: each note's tags and current revision fetched on its own.
        let old = Date()
        for note in actions.fetch(Note.self) { _ = actions.tags(of: note.uid); _ = actions.current(note) }
        let perNote = Date().timeIntervalSince(old)
        print("allNotes on 1,000 notes: first \(Int(cold * 1000)) ms, then \(Int(warm * 1000)) ms each; the per-note fetches alone took \(Int(perNote * 1000)) ms")
        XCTAssertEqual(first.count, 1000)
        XCTAssertLessThan(warm, 0.5)
    }
}
