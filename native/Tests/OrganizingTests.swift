import SwiftData
import XCTest

/// Organizing as the web app does it (Organizing.swift, StudyDocuments.swift, AppModel's lists):
/// notebooks and tags renamed, removed and restored, deleted for good only when unused; bookmarks
/// renamed; many items filed or tagged at once with Undo; a typed passage as a search; study
/// documents as the web app writes them; and bold, italic and highlight in a note.
@MainActor
final class OrganizingTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-org-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    func anchor(_ verse: Int, _ from: Int? = nil, _ to: Int? = nil) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: verse, end: verse, startOffset: from, endOffset: to)
    }

    /// The sidebar's Notes (and a notebook, tag or saved filter) shows All notes even with a saved
    /// note open, which the column shows first: the click did nothing on screen (2026-10-15).
    func testNotesInTheSidebarShowsAllNotesOverAnOpenNote() throws {
        let note = try actions.newNote(anchor(2), body: "Kept")
        model.editing = AppModel.Editing(anchor: try anchor(2), body: "Kept", original: "")
        model.editing?.noteUID = note.uid
        model.editing?.original = "Kept"
        XCTAssertTrue(model.showAllNotes())
        XCTAssertNil(model.editing)
        XCTAssertTrue(model.showingAll)
        XCTAssertEqual(model.column, .detail)
        // Unsaved words stay open, and it says so rather than doing nothing.
        model.showingAll = false
        model.editing = AppModel.Editing(anchor: try anchor(2), body: "Not saved yet", original: "")
        XCTAssertFalse(model.showAllNotes())
        XCTAssertEqual(model.editing?.body, "Not saved yet")
        XCTAssertNotNil(model.problem)
        #if os(macOS)
        // Prayer's column gives way on the Mac.
        model.editing = nil
        model.problem = nil
        model.showPrayer()
        var kept = NoteFilter()
        kept.query = "Kept"
        XCTAssertTrue(model.showAllNotes(kept))
        XCTAssertFalse(model.showingPrayer)
        XCTAssertEqual(model.allNotes().map(\.uid), [note.uid])
        #endif
    }

    func testNotebooksAndTagsComeAndGo() throws {
        let book = try actions.notebook(named: "Grace")
        let other = try actions.notebook(named: "Law")
        let note = try actions.newNote(anchor(2), body: "Filed", notebookUID: book.uid, tags: ["gift"])
        XCTAssertThrowsError(try actions.rename(other, to: "grace"))  // names are unique, ignoring case
        try actions.rename(book, to: "Grace studies")
        XCTAssertEqual(book.name, "Grace studies")
        // Removing keeps what's filed; the list shows it as unfiled until Restore.
        try actions.remove(book)
        model.filter = NoteFilter(notebookUID: "unfiled")
        XCTAssertEqual(model.allNotes().map(\.uid), [note.uid])
        XCTAssertNotNil(actions.keepsNotebook(book))
        XCTAssertThrowsError(try actions.deleteForGood(book))
        _ = try actions.notebook(named: "Grace studies")  // the name is taken again meanwhile
        try actions.remove(book, restore: true)
        XCTAssertEqual(book.name, "Grace studies (restored)")
        XCTAssertEqual(note.notebookUID, book.uid)
        // An empty removed notebook, or a tag nothing uses, can go for good.
        try actions.remove(other)
        XCTAssertNil(actions.keepsNotebook(other))
        try actions.deleteForGood(other)
        XCTAssertFalse(actions.fetch(Notebook.self).contains { $0.name == "Law" })
        let tag = try XCTUnwrap(actions.tags(of: note.uid).first)
        try actions.remove(tag)
        XCTAssertTrue(actions.tags(of: note.uid).isEmpty)  // untagged while it's in Trash
        XCTAssertEqual(actions.keepsTag(tag), "Something is still tagged with it")
        try actions.remove(tag, restore: true)
        XCTAssertEqual(actions.tags(of: note.uid).map(\.name), ["gift"])
        // A bookmark gets a name.
        let mark = try XCTUnwrap(try actions.toggleBookmark(book: "Example", chapter: 1))
        try actions.rename(mark, to: "  Where it  starts ")
        XCTAssertEqual(mark.label, "Where it starts")
    }

    func testManyAtOnceAndUndo() throws {
        let a = try actions.newNote(anchor(1), body: "One")
        let b = try actions.newNote(anchor(2), body: "Two", tags: ["kept"])
        let m = try actions.highlight(anchor(4, 0, 5), color: "gold")
        let book = try actions.notebook(named: "Sorted")
        model.selecting = true
        model.selectedItems = [.init(type: "note", uid: a.uid), .init(type: "note", uid: b.uid), .init(type: "highlight", uid: m.uid)]
        model.fileSelected(in: book)
        XCTAssertEqual([a.notebookUID, b.notebookUID, m.notebookUID], [book.uid, book.uid, book.uid])
        model.undoBulk()
        XCTAssertEqual([a.notebookUID, b.notebookUID, m.notebookUID], [nil, nil, nil])
        // A tag added in bulk comes off only the items that didn't have it.
        model.tagSelected("kept")
        XCTAssertEqual(Set([a.uid, b.uid, m.uid].map { actions.tags(of: $0).map(\.name) }), [["kept"]])
        model.undoBulk()
        XCTAssertEqual(actions.tags(of: b.uid).map(\.name), ["kept"])
        XCTAssertTrue(actions.tags(of: a.uid).isEmpty)
        let kept = try XCTUnwrap(actions.tags(of: b.uid).first)
        model.untagSelected(kept)
        XCTAssertTrue(actions.tags(of: b.uid).isEmpty)
        model.undoBulk()
        XCTAssertEqual(actions.tags(of: b.uid).map(\.name), ["kept"])
        XCTAssertTrue(actions.tags(of: a.uid).isEmpty)  // Undo put it back only where it was
    }

    func testAPassageSearchesByWhereItIs() throws {
        let one = try actions.newNote(anchor(1), body: "Words")
        let four = try actions.newNote(anchor(4), body: "More words")
        model.filter = NoteFilter(query: "Example 1:4")
        XCTAssertEqual(model.allNotes().map(\.uid), [four.uid])
        model.filter.query = "Example"
        XCTAssertEqual(Set(model.allNotes().map(\.uid)), [one.uid, four.uid])
        model.filter.query = "Example 1:1-2"
        XCTAssertEqual(model.allNotes().map(\.uid), [one.uid])
        model.filter.query = "more"
        XCTAssertEqual(model.allNotes().map(\.uid), [four.uid])  // words still search words
        XCTAssertEqual(model.count(NoteFilter(view: "All")), 2)
    }

    func testStudyDocumentsAsTheWebAppWritesThem() throws {
        let note = try actions.newNote(anchor(2, 18, 23), body: "Grace *given*", tags: ["gift"])
        try actions.highlight(anchor(2, 18, 23), color: "rose", style: "underline")
        try actions.highlight(anchor(4, 0, 5), color: "gold")
        note.highlightUID = actions.fetch(Mark.self).first { $0.start == 2 }?.uid
        model.filter = NoteFilter(view: "All")
        var doc = model.studyDocument(title: "Grace", fullVerses: false, includeMarks: true)
        XCTAssertEqual([doc.notes, doc.highlights], [1, 2])
        let md = doc.markdown { _ in "" }
        XCTAssertTrue(md.hasPrefix("# Grace\n\nNASB95 · 1 note · 2 highlights · Exported "))
        XCTAssertTrue(md.contains("## Example 1\n\n### Example 1:2\n\n> grace\n\n_Pink underline · Tags: gift_\n\nGrace *given*\n\n### Example 1:4\n\n> Grace\n\n_Yellow highlighter_"), md)
        XCTAssertTrue(md.hasSuffix("---\n\n\(StudyDocument.copyright)\n"))
        doc = model.studyDocument(title: "Grace", fullVerses: true, includeMarks: false)
        XCTAssertEqual(doc.highlights, 1)  // the note's own highlight still shows
        XCTAssertTrue(doc.markdown { _ in "" }.contains("> **2** Another phrase of **grace**."))
        XCTAssertTrue(doc.printable { _ in "" }.contains("<b>grace</b>"))
        XCTAssertEqual(StudyDocument.escape("1. a *b* [c]"), #"1\. a \*b\* \[c\]"#)
        XCTAssertEqual(doc.filename, "Grace.md")
    }

    /// A sermon's own pages (SermonRecord.swift) share one anchor on no words: they're pages of
    /// their sermon, not of a verse, in the editor's lists, related notes and study documents.
    func testSermonPagesArePagesOfTheirSermon() throws {
        let sermon = try actions.startSermon(title: "Adopted as sons", heldOn: "2026-10-04")
        let first = try actions.addPage(to: sermon, body: "Adoption: sons crying Abba, by the Spirit.")
        let second = try actions.addPage(to: sermon, body: "Heirs with Christ.")
        let other = try actions.startSermon(title: "The Spirit of sonship", heldOn: "2026-09-27")
        let elsewhere = try actions.addPage(to: other, body: "The Spirit of adoption: we are sons and cry Abba.")
        let verse = try actions.newNote(anchor(2), body: "Adoption of sons, crying Abba.")
        model.changed()
        model.open(first)
        XCTAssertEqual(model.alsoOnVerse().map(\.uid), [second.uid], "the rest of this sermon, not every sermon's page")
        XCTAssertEqual(Set(model.relatedNotes().map(\.note.uid)), [elsewhere.uid, verse.uid])
        XCTAssertEqual(model.placeLine(first), "Adopted as sons", "a sermon's page by its title, never an empty “”")
        XCTAssertEqual(model.placeLine(verse), "Example 1:2 “Another phrase of grace.”")
        model.open(verse)
        XCTAssertFalse(model.alsoOnVerse().contains { $0.anchor.isSermonPage })
        // In a study document: under Sermons, by the sermon's title, with no empty quote.
        model.filter = NoteFilter(view: "All")
        let doc = model.studyDocument(title: "Adoption", fullVerses: true, includeMarks: false)
        XCTAssertEqual(doc.sections.map(\.title), ["Example 1", "Sermons"])
        XCTAssertEqual(Set(doc.sections[1].entries.map(\.reference)), ["Adopted as sons", "The Spirit of sonship"])
        let md = doc.markdown { _ in "" }
        XCTAssertTrue(md.contains("### Adopted as sons\n\nAdoption: sons crying Abba"), md)
        XCTAssertFalse(doc.printable { _ in "" }.contains("“”"))
    }

    func testDrawingsAsSVGAndFormatting() throws {
        let drawing = DrawingData(height: 120, paper: "lined", strokes: [
            .init(tool: "pen", color: "red", size: 4, points: [[10, 10, 0.25], [40.5, 22, 0.75], [60, 30, 0.75]]),
            .init(tool: "marker", color: "gold", size: 22, points: [[100, 100, 0.5]]),
        ])
        // server/drawings.py render_svg's output for the same drawing.
        XCTAssertEqual(DrawingFormat.svg(drawing), ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 120" width="1000" height="120"><rect width="1000" height="120" fill="#fffdf8"/><path d="M0 40H1000M0 80H1000" stroke="#e3e8e1" stroke-width="1" fill="none"/><g fill="none" stroke="#c0392b" stroke-linecap="round" stroke-linejoin="round"><path d="M10 10L40.5 22" stroke-width="3.5"/><path d="M40.5 22L60 30" stroke-width="4"/></g><g fill="none" stroke="#d9a900" stroke-linecap="round" stroke-linejoin="round" opacity="0.35"><circle cx="100" cy="100" r="11" fill="#d9a900" stroke="none"/></g></svg>"##)
        let text = "Grace alone"
        let words = text.range(of: "Grace")!
        let (bold, inner) = NoteFormatting.toggled(text, words, "**")
        XCTAssertEqual(bold, "**Grace** alone")
        XCTAssertEqual(String(bold[inner]), "Grace")
        XCTAssertEqual(NoteFormatting.toggled(bold, inner, "**").0, "Grace alone")  // again takes it off
        XCTAssertEqual(NoteFormatting.toggled(bold, inner, "*").0, "***Grace*** alone")  // italic inside bold
    }
}
