import SwiftData
import XCTest

/// Lane ni-editor (docs/lanes/ni-editor.md): the note marks go into is chosen, never silent
/// (W1-04, the author's decision 1a, 2026-10-29), an ended sermon stays ended (W1-81), and the live
/// editor speaks the words it shows (W1-38). Synthetic text only (ModelTests' exampleSource).
@MainActor
final class NoteTargetTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        // A second chapter, for leaving the passage.
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2").replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeNoteTarget-\(UUID().uuidString)")
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func anchor(_ verse: Int, chapter: Int = 1, _ start: Int? = nil, _ end: Int? = nil) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", chapter)), start: verse, end: verse, startOffset: start, endOffset: end)
    }

    func select(_ model: AppModel, _ verse: Int, _ start: Int? = nil, _ end: Int? = nil) {
        model.selection = .init(start: verse, end: verse, startOffset: start, endOffset: end)
    }

    // MARK: W1-04: a mark goes into a note only through Add to note

    /// A highlight, the highlighter's stroke and ink on the words made while a note is written into
    /// go into no note: each is one of the window's loose marks, as with no note open.
    func testNewMarksGoIntoNoNoteByThemselves() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        model.open(note)
        XCTAssertNil(model.writingInto)

        select(model, 4)
        model.highlight("gold")
        let mark = try XCTUnwrap(model.actions.marks(on: anchor(4)).first)
        XCTAssertNil(mark.noteUID, "the highlight went into the open note by itself")
        XCTAssertTrue(model.looseMarks.contains { $0.uid == mark.uid })

        model.ink(.highlight(InkSpan(start: 2, end: 2, startOffset: 0, endOffset: 5)), drawnOn: model.inkPlace)
        let stroke = try XCTUnwrap(model.actions.marks(on: anchor(2, 0, 5)).first)
        XCTAssertNil(stroke.noteUID, "the highlighter's stroke went into the open note by itself")

        model.addInk(.free, on: InkSpan(start: 4, end: 4, startOffset: 0, endOffset: 5),
                     strokes: [InkStroke(color: "blue", width: 0.09, points: [[0, 1.2, 0.5], [7, 1.2, 0.5]])])
        let ink = try XCTUnwrap(model.actions.inks(book: "Example", chapter: 1).first)
        XCTAssertNil(ink.noteUID, "ink on the words went into the open note by itself")
        XCTAssertEqual(model.versesIn(note), 0, "nothing went in")
    }

    /// Add to note puts the selected words in the open note and the marks on exactly those words
    /// (in no note yet) into it; a mark in another note stays there.
    func testAddToNotePutsTheMarksOnThoseWordsIntoTheNote() throws {
        let model = makeModel()
        let other = try model.actions.newNote(anchor(2), body: "Another note")
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        select(model, 4)
        model.highlight("gold")
        select(model, 2)
        model.highlight("blue")
        let inOther = try XCTUnwrap(model.actions.marks(on: anchor(2)).first)
        inOther.noteUID = other.uid
        model.open(note)

        select(model, 4)
        model.addSelectionToNote()
        XCTAssertEqual(model.actions.marks(on: try anchor(4)).first?.noteUID, note.uid)
        select(model, 2)
        model.addSelectionToNote()
        XCTAssertEqual(model.actions.marks(on: try anchor(2)).first?.noteUID, other.uid, "taken out of the note it was in")
    }

    /// The note written into ends when the editor closes it, on Stop, on End sermon and on going to
    /// a chapter it doesn't show on; it stays on a chapter it does show on.
    func testTheNoteWrittenIntoEnds() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        model.open(note)
        XCTAssertNil(model.writingInto)
        model.editing = nil
        XCTAssertNil(model.writingInto, "closing the note in the editor ends it")

        model.writeInto(note.uid)
        model.stopWritingInto()
        XCTAssertNil(model.writingInto)

        model.writeInto(note.uid)
        model.location = .init(book: "Example", chapter: 1)
        XCTAssertNil(model.writingInto, "the same chapter keeps it")
        model.location = .init(book: "Example", chapter: 2)
        XCTAssertNil(model.writingInto, "leaving the passage ends it")

        // A note attached on chapter 2 is still the one written into there.
        model.location = .init(book: "Example", chapter: 1)
        _ = try model.actions.joinNote(note.uid, at: anchor(1, chapter: 2))
        model.changed()
        model.writeInto(note.uid)
        model.location = .init(book: "Example", chapter: 2)
        XCTAssertNil(model.writingInto, "the note shows on chapter 2")

        model.sermonButton()
        if model.drawing != nil { XCTAssertTrue(model.finishDrawing(DrawingData(height: 300, paper: "lined", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [60, 20, 0.5]])]))) }
        model.writeInto(note.uid)
        model.endSermon()
        XCTAssertNil(model.writingInto, "End sermon ends it")
    }

    /// Opening another saved note on the chapter in the editor makes it the one written into; a new
    /// note, or one on another chapter, in the editor ends it (the branch review: the bar and Add to
    /// note never name two notes).
    func testTheEditorClosingEndsOnlyItsOwnNote() throws {
        let model = makeModel()
        let page = try model.actions.newNote(anchor(1), body: "Shown as its page")
        let other = try model.actions.newNote(anchor(4), body: "Opened in the editor")
        model.writeInto(page.uid)
        model.open(page)
        model.editing = nil
        XCTAssertNil(model.writingInto, "closing it in the editor ends it")
        model.writeInto(page.uid)
        model.open(other)
        XCTAssertNil(model.writingInto, "another note on the chapter opened in the editor")
        // A new note in the editor ends it: the bar never names another note than the editor's.
        model.writeInto(page.uid)
        model.editing = nil
        model.writeInto(page.uid)
        model.newNote(on: try anchor(2))
        XCTAssertNil(model.writingInto, "the bar named one note while the editor held another")
    }

    /// Restored at launch only onto a chapter the note shows on.
    func testRetiredWritingIntoIsNeverRestored() throws {
        guard AppModel.keepsViewSettings else { throw XCTSkip("a scratch store keeps no view settings") }
        let model = makeModel()
        let note = try model.actions.newNote(anchor(1, chapter: 2), body: "Synthetic note")
        model.location = .init(book: "Example", chapter: 2)
        model.writeInto(note.uid)
        let same = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        same.location = .init(book: "Example", chapter: 2)
        same.restoreWritingInto()
        XCTAssertNil(same.writingInto)
        let elsewhere = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        elsewhere.location = .init(book: "Example", chapter: 1)
        elsewhere.restoreWritingInto()
        XCTAssertNil(elsewhere.writingInto, "restored onto a chapter the note doesn't show on")
    }

    /// After leaving the passage ended it, typing in the note (or its saving by itself) doesn't
    /// make it the one written into again (the data-safety review's P2).
    func testTypingDoesntBringTheEndedTargetBack() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        model.open(note)
        model.location = .init(book: "Example", chapter: 2)
        XCTAssertNil(model.writingInto)
        model.editorText = "Synthetic note, more"
        XCTAssertTrue(model.autosaveNote())
        XCTAssertNil(model.writingInto, "a keystroke or a save brought it back")
        XCTAssertNil(model.noteForNewWriting)
    }

    /// Save note ends writing into the note; a save by itself doesn't.
    func testSaveNoteEndsItAndAutosaveDoesnt() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        model.open(note)
        model.editorText = "Synthetic note, typed"
        XCTAssertTrue(model.autosaveNote())
        XCTAssertNil(model.writingInto)
        model.editorText = "Synthetic note, typed again"
        model.saveNoteEndingTarget()
        XCTAssertNil(model.writingInto)
        XCTAssertEqual(model.editing?.noteUID, note.uid, "the editor stays open")
    }

    /// Margin writing takes the note written into only while it shows on the chapter in view or
    /// its page is open: opening another chapter's note from a list leaves the margin's writing loose.
    func testMarginWritingNeverTakesAnOpenNote() throws {
        let model = makeModel()
        let here = try model.actions.newNote(anchor(1), body: "Here")
        model.writeInto(here.uid)
        XCTAssertNil(model.noteForNewWriting)
        let there = try model.actions.newNote(anchor(1, chapter: 2), body: "There")
        model.open(there)
        XCTAssertNil(model.writingInto, "a note on another chapter opened from a list isn't written into, and ends the other")
        model.writeInto(there.uid)
        XCTAssertNil(model.noteForNewWriting, "margin writing on chapter 1 went into chapter 2's note")
        model.drawing = AppModel.DrawingRequest(leafUID: WritingLeaves.noteUID(there.uid))
        XCTAssertNil(model.noteForNewWriting, "its page open beside the Bible")
    }

    /// Margin writing lifted while a note was written into keeps that note and the chapter it was
    /// written on, though the reader moved and ended the target before the writing was kept.
    func testMarginWritingQueuedBeforeTheReaderMovedStaysLoose() throws {
        PageWritingSession.noteForNewWriting = { $0.noteForNewWriting }
        defer { PageWritingSession.noteForNewWriting = { _ in nil } }
        let model = makeModel()
        model.loadChapter()
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        model.writeInto(note.uid)
        let at = PageWritingWhere(book: "Example", chapter: 1, noteUID: model.noteForNewWriting)
        XCTAssertNil(at.noteUID)
        model.location = .init(book: "Example", chapter: 2)
        XCTAssertNil(model.writingInto)
        model.pageWriting(.newSection(verse: 1, strokes: [DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 10, 0.5], [60, 12, 0.5]])],
                                      height: 1, at: at))
        let section = try XCTUnwrap(model.actions.pageWritings(book: "Example", chapter: 1).first)
        XCTAssertNil(section.noteUID, "N4 never files margin writing into an open note")
        XCTAssertTrue(model.actions.pageWritings(book: "Example", chapter: 2).isEmpty, "kept on the chapter it was written on")
    }

    /// Move to Trash from a note's card saves its unsaved words first, so Restore brings them back.
    func testTrashFromTheCardKeepsUnsavedWords() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        model.open(note)
        model.editorText = "Synthetic note, typed and not saved"
        model.trash(note.uid)
        XCTAssertNotNil(model.actions.note(note.uid)?.deletedAt)
        model.trash(note.uid, restore: true)
        XCTAssertEqual(model.actions.body(try XCTUnwrap(model.actions.note(note.uid))), "Synthetic note, typed and not saved")
    }

    // MARK: W1-36 and W1-44: a blocked switch asks with choices

    /// A new note with no words can't save itself: opening another note asks, Discard note and
    /// continue discards it and opens the other; Keep editing leaves everything as it was.
    func testABlockedSwitchAsksAndContinues() throws {
        let model = makeModel()
        let other = try model.actions.newNote(anchor(2), body: "Another")
        model.newNote(on: try anchor(4))
        model.editingTitle = "Only a title"
        model.open(other)
        let block = try XCTUnwrap(model.editorReplace.block)
        XCTAssertTrue(block.newNote)
        XCTAssertFalse(block.canSave, "no words to save")
        XCTAssertTrue(block.canDiscard)
        XCTAssertNil(model.problem, "no OK-only alert")
        model.keepEditing()
        XCTAssertNil(model.editorReplace.block)
        XCTAssertNil(model.editing?.noteUID, "still the new note")

        model.open(other)
        model.replaceEditorDiscarding()
        XCTAssertEqual(model.editing?.noteUID, other.uid, "discarded, then the other note opened")
    }

    /// The question lapses if the editor changed meanwhile: nothing of the other note is discarded.
    func testADiscardOnlyTouchesTheEditorItAskedAbout() throws {
        let model = makeModel()
        let other = try model.actions.newNote(anchor(2), body: "Another")
        model.newNote(on: try anchor(4))
        model.editingTitle = "Only a title"
        model.open(other)
        XCTAssertNotNil(model.editorReplace.block)
        model.editingTitle = "Only a title, changed"
        model.replaceEditorDiscarding()
        XCTAssertEqual(model.editing?.title, "Only a title, changed", "words changed after the question were discarded")
        XCTAssertNil(model.editorReplace.block)
    }

    /// End sermon keeps a page with a typed title not yet saved open, as it does unsaved words.
    func testEndSermonKeepsAnUnsavedTitle() throws {
        let model = makeModel()
        let sermon = try XCTUnwrap(model.startNewSermon(title: "Held by God"))
        let page = try model.actions.addPage(to: sermon, body: "A point")
        model.open(page)
        model.editingTitle = "A title not saved"
        model.endSermon()
        XCTAssertEqual(model.editing?.title, "A title not saved", "the unsaved title was closed")
    }

    // MARK: W1-81: an ended sermon stays ended

    /// After End sermon, opening one of its pages shows it without entering the sermon again,
    /// and End sermon also stops writing into a note. Opening the sermon itself enters it.
    func testAnEndedSermonStaysEnded() throws {
        let model = makeModel()
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: model.today)
        model.openSermon(sermon.uid)
        let page = try model.actions.addPage(to: sermon, body: "A point")
        model.open(page)
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
        model.editing = nil
        model.writeInto(page.uid)
        model.endSermon()
        XCTAssertNil(model.currentSermon)
        XCTAssertNil(model.writingInto, "End sermon left writing into its note")

        model.open(page)
        XCTAssertNil(model.currentSermon, "opening a page of an ended sermon entered it again")
        XCTAssertEqual(model.editing?.noteUID, page.uid, "the page opens")
        model.editing = nil
        model.reveal(page)
        XCTAssertNil(model.currentSermon)
        model.editing = nil

        model.openSermon(sermon.uid)
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid, "opening the sermon itself enters it")
        model.open(page)
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
    }

    /// An ended sermon isn't restored at launch, even if its key was written by an older build.
    func testAnEndedSermonIsNotRestoredAtLaunch() throws {
        guard AppModel.keepsViewSettings else { throw XCTSkip("a scratch store keeps no view settings") }
        let model = makeModel()
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: model.today)
        model.openSermon(sermon.uid)
        model.endSermon()
        defaults.set(sermon.uid, forKey: "openSermon")
        let again = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        again.restoreSermon()
        XCTAssertNil(again.currentSermon, "the ended sermon's banner came back at launch")
    }

    /// A page of an old sermon (not today's, not written in the last four hours) opened from a
    /// search or a list doesn't make it the sermon you're in.
    func testAnOldSermonsPageDoesntEnterIt() throws {
        let model = makeModel()
        let sermon = try model.actions.startSermon(title: "Last year", heldOn: "2025-10-05")
        let page = try model.actions.addPage(to: sermon, body: "An old point")
        model.open(page)
        XCTAssertNil(model.currentSermon)
        XCTAssertEqual(model.editing?.noteUID, page.uid)
    }

    // MARK: W1-38: the editor speaks the words it shows

    /// The live editor's accessibility value is its words without the hidden markers; the text
    /// it keeps is unchanged.
    func testTheLiveEditorSpeaksItsShownWords() throws {
        XCTAssertEqual(LiveMarkup.spoken("Grace **and** ==peace== to *you*"), "Grace and peace to you")
        XCTAssertEqual(LiveMarkup.spoken("No markers"), "No markers")
        XCTAssertEqual(LiveMarkup.spoken("See [✎ drawing 2] here"), "See handwritten page 2 here")
        #if os(macOS)
        let view = LiveTextView(usingTextLayoutManager: false)
        view.isRichText = false
        view.string = "Grace **and** ==peace== [✎ drawing 1]"
        // Without VoiceOver, other assistive tools get the kept text (their ranges are its ranges).
        LiveMarkup.speaksShownWords = { false }
        XCTAssertEqual(view.accessibilityValue(), view.string)
        // With VoiceOver, the shown words; nothing set back can strip the markup or the page.
        LiveMarkup.speaksShownWords = { true }
        defer { LiveMarkup.speaksShownWords = { false } }
        XCTAssertEqual(view.accessibilityValue(), "Grace and peace handwritten page 1")
        view.setAccessibilityValue("Grace and peace handwritten page 1, more")
        XCTAssertEqual(view.string, "Grace **and** ==peace== [✎ drawing 1]", "a value set back stripped the markup or the page")
        #endif
    }
}
