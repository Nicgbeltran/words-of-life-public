import SwiftData
import XCTest

/// Lane speed-audit (docs/lanes/speed-audit.md): the loops the audit found, each counted. A
/// read that was made again at every keystroke, every card or every ink flag is now made once
/// until what it reads changes (ReaderWork's counters, debug builds).
@MainActor
final class SpeedAuditNotesTests: XCTestCase {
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

    func anchor(_ verse: Int) throws -> Anchor {
        try StudyActions.anchor(in: try XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse)
    }

    func stroke(_ x: Double, y: Double = 100) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[x, y, 0.5], [x + 70, y + 20, 0.5]])
    }

    /// A note whose handwriting is on its leaf (no legacy drawing in its words: the rule reads it
    /// as moved), with `count` strokes on one page.
    func noteWithLeaf(_ model: AppModel, strokes count: Int) throws -> (note: Note, leaf: WritingLeaf) {
        let note = try model.actions.newNote(try anchor(1), body: "Written by hand")
        let leaf = try model.actions.addLeaf(note.anchor, noteUID: note.uid)
        let drawing = DrawingData(width: 1300, height: 700, paper: "grid", strokes: (0..<count).map { stroke(100 + Double($0) * 90) })
        try model.actions.writeLeaf(leaf, page: "page", baseline: [], drawing: drawing)
        model.changed()
        return (note, leaf)
    }

    func count(_ name: String) -> Int { ReaderWork.count(of: name) }

    // MARK: Fix 1: each keystroke in the note editor rebuilt the note's handwriting

    func testTheOpenNotesPagesAreBuiltOnceAcrossKeystrokes() throws {
        let model = try makeModel(), (note, leaf) = try noteWithLeaf(model, strokes: 3)
        let builds = count("leafPageBuilds"), decodes = count("elementDecodes")
        var editing = AppModel.Editing(noteUID: note.uid, anchor: note.anchor, body: "W", original: "Written by hand")
        for typed in ["Wr", "Wri", "Writ", "Writt", "Written"] {
            editing.body = typed
            let pages = model.notePages(editing)
            XCTAssertEqual(pages.count, 1)
            XCTAssertEqual(pages.first?.1?.strokes.count, 3)
        }
        XCTAssertEqual(count("leafPageBuilds") - builds, 1, "five keystrokes, one build of the leaf's pages")
        XCTAssertEqual(count("elementDecodes") - decodes, 3, "each stroke decoded once")
        _ = model.actions.leafPages(leaf); _ = model.actions.leafPages(leaf)
        XCTAssertEqual(count("leafPageBuilds") - builds, 1, "every other reader shares the kept pages")
        // A stroke added: the pages are built again (the save drops them), but only the new stroke is decoded.
        let shown = model.actions.leafPages(leaf).first?.1 ?? DrawingData(height: 700, paper: "grid", strokes: [])
        var more = shown; more.strokes.append(stroke(900, y: 300))
        try model.actions.writeLeaf(leaf, page: "page", baseline: model.actions.leafElements(leaf, page: "page"), drawing: more)
        model.changed()
        editing.body = "Written by hand, and more"
        XCTAssertEqual(model.notePages(editing).first?.1?.strokes.count, 4, "the new stroke shows")
        XCTAssertEqual(count("leafPageBuilds") - builds, 2)
        XCTAssertEqual(count("elementDecodes") - decodes, 4, "the three kept strokes weren't decoded again")
    }

    // MARK: Fix 2: All notes' search ran three passes per keystroke

    func testAllNotesIsOnePassPerFilterUntilTheStudyChanges() throws {
        let model = try makeModel()
        for words in ["Grace upon grace", "Peace like a river", "Held by God"] { _ = try model.actions.newNote(try anchor(1), body: words) }
        model.changed()
        let scans = model.studyScans
        var filter = NoteFilter(); filter.query = "grace"
        XCTAssertEqual(model.allNotes(filter).count, 1)
        _ = model.allNotes(filter); _ = model.allNotes(filter)
        var all = filter; all.view = "All"
        XCTAssertEqual(model.allNotes(all).count, 1, "the view doesn't change which notes match")
        XCTAssertEqual(model.studyScans - scans, 1, "one pass over the notes for the body, the counts and the sermon groups")
        XCTAssertEqual(model.allHighlights(all).count, 0)
        _ = model.allHighlights(all)
        var marks = filter; marks.view = "Highlights"
        _ = model.allHighlights(marks)
        XCTAssertEqual(model.studyScans - scans, 2, "and one over the highlights")
        // What a search finds in a note's handwriting, once per card until the study changes.
        let note = try XCTUnwrap(model.allNotes(filter).first)
        let searches = count("handwritingMatchSearches")
        for _ in 0..<3 { XCTAssertNil(model.handwritingMatch(in: note, query: "grace")) }
        XCTAssertEqual(count("handwritingMatchSearches") - searches, 1)
        // The study changed: a new pass.
        _ = try model.actions.newNote(try anchor(2), body: "More grace")
        model.changed()
        XCTAssertEqual(model.allNotes(filter).count, 2)
        XCTAssertEqual(model.studyScans - scans, 3)
    }

    // MARK: Fix 3: a stroke's save re-decoded every card's handwriting

    func testAPreviewIsKeptAcrossStampsWhileThePageIsTheSame() {
        let uid = "speed-preview-\(UUID().uuidString)"
        let page = DrawingData(height: 1400, paper: "plain", strokes: [stroke(100)])
        var loads = 0, builds = count("drawingPreviewBuilds")
        XCTAssertNotNil(DrawingPreview.of(uid, stamp: "1|1") { loads += 1; return page })
        XCTAssertNotNil(DrawingPreview.of(uid, stamp: "1|1") { loads += 1; return page })
        XCTAssertEqual(loads, 1, "the same stamp doesn't load")
        XCTAssertNotNil(DrawingPreview.of(uid, stamp: "1|2") { loads += 1; return page })
        XCTAssertEqual(loads, 2, "a new stamp loads the page")
        XCTAssertEqual(count("drawingPreviewBuilds") - builds, 1, "and keeps the preview, the page being the same")
        var changed = page; changed.strokes.append(stroke(500, y: 400))
        let preview = DrawingPreview.of(uid, stamp: "1|3") { loads += 1; return changed }
        XCTAssertEqual(count("drawingPreviewBuilds") - builds, 2, "a changed page is worked out again")
        XCTAssertNotNil(preview)
        XCTAssertTrue(DrawingPreview.isKept(uid))
        builds = count("drawingPreviewBuilds")
        XCTAssertNotNil(DrawingPreview.of(uid, stamp: "1|3") { loads += 1; return changed })
        XCTAssertEqual(loads, 3)
        XCTAssertEqual(count("drawingPreviewBuilds") - builds, 0)
    }

    // MARK: Fix 4: every save re-tokenized every note for Related notes

    func testTheRelatedIndexIsKeptWhileNoNotesWordsChange() throws {
        let model = try makeModel()
        let first = try model.actions.newNote(try anchor(1), body: "Adoption as sons, the Spirit of adoption")
        _ = try model.actions.newNote(try anchor(2), body: "Sons by adoption, heirs with Christ")
        model.changed()
        model.editing = AppModel.Editing(noteUID: first.uid, anchor: first.anchor, body: "Adoption as sons, the Spirit of adoption", original: "Adoption as sons, the Spirit of adoption")
        let builds = count("relatedIndexBuilds")
        _ = model.relatedNotes(); _ = model.relatedNotes()
        XCTAssertEqual(count("relatedIndexBuilds") - builds, 1)
        // A highlight: the study's revision moves, no note's words do.
        _ = try model.actions.highlight(try anchor(4), color: "gold")
        model.changed()
        _ = model.relatedNotes()
        XCTAssertEqual(count("relatedIndexBuilds") - builds, 1, "nothing to tokenize again")
        // A note's words: built again, at the quiet moment (lane speed-audit-4: served as last built
        // meanwhile, so a save doesn't hold the editor for the fetch of every note).
        _ = try model.actions.newNote(try anchor(4), body: "Heirs of God, adoption")
        model.changed()
        _ = model.relatedNotes()
        XCTAssertEqual(count("relatedIndexBuilds") - builds, 1, "as last built until the quiet moment")
        model.refreshRelatedIndex()
        XCTAssertEqual(count("relatedIndexBuilds") - builds, 2)
    }

    // MARK: Fix 5: the handwriting inventory was taken twice per change

    func testTheHandwritingInventoryIsTakenOncePerChange() throws {
        let model = try makeModel()
        _ = try noteWithLeaf(model, strokes: 2)
        let builds = count("handwritingInventoryBuilds")
        let first = model.handwritingInventory()
        XCTAssertEqual(first.sources.count, 1)
        _ = model.handwritingInventory(); _ = model.handwritingInventory()
        XCTAssertEqual(count("handwritingInventoryBuilds") - builds, 1, "the index's catch-up and the reader's decorations share one")
        // Lane speed-audit-3: kept through a change that saved nothing it reads (`changed()` after a
        // bookmark, a reading place); a note's save and a stroke's save each take a new one.
        model.changed()
        XCTAssertEqual(model.handwritingInventory().sources.count, 1)
        XCTAssertEqual(count("handwritingInventoryBuilds") - builds, 1, "nothing it reads was saved")
        _ = try model.actions.newNote(try anchor(4), body: "A note written")
        _ = model.handwritingInventory()
        XCTAssertEqual(count("handwritingInventoryBuilds") - builds, 2, "a note's save takes a new one")
        model.writingRevision += 1
        _ = model.handwritingInventory()
        XCTAssertEqual(count("handwritingInventoryBuilds") - builds, 3, "a stroke's save takes a new one")
    }

    // MARK: Fix 6: a note's questions decoded its leaf once per ink flag

    func testANotesQuestionsReadItsLeafOnce() throws {
        let model = try makeModel(), (note, leaf) = try noteWithLeaf(model, strokes: 3)
        let elements = model.actions.leafElements(leaf, page: "page")
        XCTAssertEqual(elements.count, 3)
        var flagged = Set<String>()
        for (i, element) in elements.enumerated() {
            let flag = QuestionFlag(kind: "ink", noteUID: note.uid, purpose: i == 2 ? .prayer : .question)
            flag.leafUID = leaf.uid; flag.pageUID = "page"; flag.label = "Flag \(i)"
            flag.elementIDsJSON = WritingRule.json([element.id])
            container.mainContext.insert(flag); flagged.insert(flag.uid)
        }
        try container.mainContext.save()
        model.changed()
        let builds = count("leafPageBuilds")
        let items = model.actions.questionsAndPrayers(of: note)
        XCTAssertTrue(flagged.isSubset(of: Set(items.map(\.id))), "every flag listed: \(items.map { "\($0.id) \($0.purpose)" })")
        XCTAssertEqual(count("leafPageBuilds") - builds, 0, "three flags, zero leaf stroke decodes (page order read without decoding strokes)")
        // Unsaved edits in the context keep the shared pages out of reach: still one read per pass.
        let pending = QuestionFlag(kind: "ink", noteUID: note.uid); pending.leafUID = leaf.uid; pending.pageUID = "page"
        pending.elementIDsJSON = WritingRule.json([elements[0].id])
        container.mainContext.insert(pending)
        XCTAssertTrue(container.mainContext.hasChanges)
        let unsaved = count("leafPageBuilds")
        XCTAssertEqual(model.actions.questions(of: note).count, 4, "the unsaved flag is a question too")
        XCTAssertEqual(count("leafPageBuilds") - unsaved, 0, "four flags, zero leaf stroke decodes in the pass")
        container.mainContext.rollback()
    }

    // MARK: A save made without the model's changed() drops what is kept

    /// An op, a test or a background context saves through the actions alone: no `changed()`, no
    /// `pageChanged`. Every kept read follows the save (LeafMigrationCache.saves), so a kept page,
    /// inventory or list never shows or hides writing the study no longer has, or has anew.
    func testASaveWithoutTheModelsChangedDropsWhatIsKept() throws {
        let model = try makeModel(), (note, leaf) = try noteWithLeaf(model, strokes: 1)
        let editing = AppModel.Editing(noteUID: note.uid, anchor: note.anchor, body: "Written by hand", original: "Written by hand")
        XCTAssertEqual(model.handwritingInventory().sources.filter(\.pageVisible).count, 1)
        XCTAssertEqual(model.notePages(editing).first?.1?.strokes.count, 1)
        XCTAssertEqual(model.allNotes(NoteFilter()).count, 1)
        // New writing, saved through the actions alone.
        let shown = try XCTUnwrap(model.actions.leafPages(leaf).first?.1)
        var more = shown; more.strokes.append(stroke(500, y: 300))
        try model.actions.writeLeaf(leaf, page: "page", baseline: model.actions.leafElements(leaf, page: "page"), drawing: more)
        XCTAssertEqual(model.handwritingInventory().sources.filter(\.pageVisible).count, 2, "the save dropped the kept inventory")
        XCTAssertEqual(model.notePages(editing).first?.1?.strokes.count, 2, "and the open note's kept pages")
        _ = try model.actions.newNote(try anchor(2), body: "Another note")
        XCTAssertEqual(model.allNotes(NoteFilter()).count, 2, "and the kept list")
        // A removal: nothing kept outlives the parent's tombstone; a restore brings it back.
        try model.actions.remove(leaf)
        XCTAssertTrue(model.handwritingInventory().sources.filter(\.pageVisible).isEmpty, "removed: the kept inventory is gone")
        XCTAssertEqual(model.notePages(editing).count, 0, "removed: the kept pages are gone")
        try model.actions.remove(leaf, restore: true)
        XCTAssertEqual(model.handwritingInventory().sources.filter(\.pageVisible).count, 2, "restored")
        XCTAssertEqual(model.notePages(editing).first?.1?.strokes.count, 2, "restored")
    }

    // MARK: Fix 7: the sidebar's counts were a pass per notebook, tag and saved filter

    func testTheSidebarsCountsComeFromOnePassOverTheNotesAndOneOverTheHighlights() throws {
        let model = try makeModel()
        let notes = try [1, 2, 4].map { try model.actions.newNote(try anchor($0), body: "Note \($0)") }
        let shelf = try model.actions.notebook(named: "Shelf"), desk = try model.actions.notebook(named: "Desk")
        try model.actions.file("note", notes[0].uid, in: shelf)
        try model.actions.file("note", notes[1].uid, in: desk)
        try model.actions.addTag("hope", to: "note", notes[0].uid)
        try model.actions.addTag("rest", to: "note", notes[2].uid)
        _ = try model.actions.highlight(try anchor(2), color: "gold", notebookUID: desk.uid)
        model.changed()
        let scans = model.studyScans
        XCTAssertEqual(model.count(NoteFilter(notebookUID: shelf.uid, view: "All")), 1)
        XCTAssertEqual(model.count(NoteFilter(notebookUID: desk.uid, view: "All")), 2, "a note and a highlight")
        let tags = model.actions.fetch(Tag.self).filter { $0.deletedAt == nil }
        for tag in tags { XCTAssertEqual(model.count(NoteFilter(tagUID: tag.uid, view: "All")), 1) }
        XCTAssertEqual(model.noteCount(NoteFilter()), 3)
        XCTAssertEqual(model.studyScans - scans, 2, "every count from one pass over the notes and one over the highlights")
    }

    // MARK: Fix 8: search by meaning fetched every note's head on the main actor

    func testSearchByMeaningTakesTheNotesFromTheLookup() throws {
        let model = try makeModel()
        let notes = try [1, 2, 4].map { try model.actions.newNote(try anchor($0), body: "Meaning \($0)") }
        model.changed()
        _ = model.lookup()
        let heads = count("noteHeadFetches"), revisions = count("revisionFetches")
        let given = model.meaningNotes().sorted { $0.uid < $1.uid }
        XCTAssertEqual(count("noteHeadFetches") - heads, 0, "no fetch per note")
        XCTAssertEqual(count("revisionFetches") - revisions, 0, "the lookup's one fetch serves it")
        XCTAssertEqual(given.map(\.uid), notes.map(\.uid).sorted())
        for item in given {
            let note = try XCTUnwrap(notes.first { $0.uid == item.uid }), head = try XCTUnwrap(model.actions.current(note))
            XCTAssertEqual(item.revision, head.uid, "each note's vector is still keyed by its head")
            XCTAssertEqual(item.text, Meaning.noteText(body: head.body, reference: "\(note.book) \(note.chapter):\(note.start)", quote: note.quote))
        }
    }
}
