import SwiftData
import SwiftUI
import XCTest

/// Crashes found in use, and the traps like them, kept from coming back (2026-10-04).
@MainActor
final class EditorSafetyTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    let drawingID = "11111111-2222-4333-8444-555555555555"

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

    func anchor(_ model: AppModel, verse: Int = 1) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: verse, end: verse)
    }

    /// The native app quit while a note was typed: the editor's binding read `editing` while
    /// changing it. Typing now goes through the same binding the TextEditor uses.
    func testTypingThroughTheEditorBindingKeepsDrawings() throws {
        let model = makeModel()
        XCTAssertTrue(model.newNote(on: try anchor(model)))
        @Bindable var bindable = model
        let editor = $bindable.editorText
        editor.wrappedValue = "First words"
        XCTAssertEqual(model.editing?.body, "First words")
        var e = try XCTUnwrap(model.editing)
        e.body = "Before " + DrawingFormat.reference(drawingID) + " after"
        model.editing = e
        XCTAssertEqual(editor.wrappedValue, "Before [✎ drawing 1] after")
        editor.wrappedValue = "Changed [✎ drawing 1] after, typed"
        XCTAssertEqual(model.editing?.body, "Changed " + DrawingFormat.reference(drawingID) + " after, typed")
        editor.wrappedValue = "No drawing now"
        XCTAssertEqual(model.editing?.body, "No drawing now")
        model.removeDrawing(drawingID)
        XCTAssertEqual(model.editing?.body, "No drawing now")
    }

    func testUnsavedWordsSurviveARestart() throws {
        let first = makeModel()
        first.newNote(on: try anchor(first))
        first.editorText = "Half a thought about grace"
        // A crash here loses nothing: the next launch opens the note again.
        let second = makeModel()
        second.recoverUnsavedNote()
        XCTAssertEqual(second.editing?.body, "Half a thought about grace")
        XCTAssertEqual(second.editing?.anchor.reference, "Example 1:1")
        XCTAssertNotNil(second.message)
        second.save()
        XCTAssertNil(second.problem)
        XCTAssertNil(defaults.data(forKey: second.unsavedKey), "a saved note is no longer kept as unsaved")
        let third = makeModel()
        third.recoverUnsavedNote()
        XCTAssertNil(third.editing)
    }

    func testUnsavedEditOfANoteThatIsGoneComesBackAsANewNote() throws {
        let model = makeModel()
        model.newNote(on: try anchor(model))
        model.editorText = "Saved words"
        model.save()
        model.editorText = "Saved words, then more"
        // The store is replaced (say, set aside after it wouldn't open): the edit isn't lost.
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let fresh = makeModel()
        fresh.recoverUnsavedNote()
        XCTAssertNil(fresh.editing?.noteUID)
        XCTAssertEqual(fresh.editing?.body, "Saved words, then more")
        fresh.save()
        XCTAssertNil(fresh.problem)
        XCTAssertEqual(fresh.notesInChapter().count, 1)
    }

    func testOpeningAnotherNoteDoesNotDropUnsavedWords() throws {
        let model = makeModel()
        model.newNote(on: try anchor(model))
        model.editorText = "Not saved yet"
        // Lane S2 step 2: the open note saves itself before another takes the editor, rather than
        // asking; its words are kept either way.
        XCTAssertTrue(model.newNote(on: try anchor(model, verse: 2)))
        let first = try XCTUnwrap(model.actions.fetch(Note.self).first { model.actions.current($0)?.body == "Not saved yet" }, "saved, not dropped")
        XCTAssertNil(model.editing?.noteUID, "the new note is open")
        // A new note with nothing typed closes when discarded.
        model.discardChanges()
        XCTAssertNil(model.editing, "a new note that was never saved closes")
        XCTAssertNotNil(model.actions.note(first.uid))
        XCTAssertTrue(model.newNote(on: try anchor(model, verse: 2)))
        model.editorText = "Kept"
        model.save()
        model.editorText = "Kept, and changed"
        model.discardChanges()
        XCTAssertEqual(model.editing?.body, "Kept", "a saved note goes back to its saved words")
    }

    /// Ink written but not yet inserted lived only in the canvas: iPadOS closing the app in the
    /// background lost it (2026-10-06). The box keeps a checkpoint beside the store; the next
    /// launch reopens the note and the box with those strokes.
    func testUnfinishedInkSurvivesARestart() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-ink-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ink = DrawingData(width: 1000, height: 700, paper: "lined",
                              strokes: [.init(tool: "pen", color: "ink", size: 3, points: [[10, 10, 0.5], [200, 40, 0.6]])])

        // A saved note, then a drawing begun in it.
        let first = makeModel()
        first.newNote(on: try anchor(first))
        first.editorText = "Words first"
        first.save()
        let editor = try XCTUnwrap(first.editing)
        try DrawingCheckpoint(editing: editor, replacing: nil, drawing: ink, savedAt: .now).write(in: folder)

        let second = makeModel()
        second.recoverUnsavedNote()
        XCTAssertNil(second.editing, "the words were saved")
        second.recoverDrawing(folder: folder)
        XCTAssertEqual(second.editing?.noteUID, editor.noteUID)
        XCTAssertEqual(second.editing?.body, "Words first")
        XCTAssertEqual(second.drawing?.initial, ink)
        let recovered = try XCTUnwrap(second.drawing)
        XCTAssertTrue(recovered.hasUnsavedRecovery, "Cancel asks before letting it go")
        XCTAssertEqual(recovered.recovery?.slot, second.slot)
        XCTAssertTrue(second.finishDrawing(ink))
        XCTAssertFalse(recovered.hasUnsavedRecovery, "Done acknowledges this request, including its captured view copies")
        XCTAssertTrue(second.editing?.body.contains("drawing:") ?? false)

        // Another note open at launch: the ink isn't put into it, but kept under a dated name.
        try DrawingCheckpoint(editing: editor, replacing: nil, drawing: ink, savedAt: .now).write(in: folder)
        let third = makeModel()
        XCTAssertTrue(third.newNote(on: try anchor(third, verse: 2)))
        third.recoverDrawing(folder: folder)
        XCTAssertNil(third.drawing)
        XCTAssertNil(DrawingCheckpoint.read(in: folder))
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("DrawingInProgress-") }
        XCTAssertEqual(kept.count, 1)

        // Each window keeps its own (its unsaved-note slot): the first window doesn't take another's.
        try DrawingCheckpoint(editing: editor, replacing: nil, drawing: ink, savedAt: .now).write(in: folder, slot: 2)
        let firstWindow = makeModel()
        firstWindow.recoverDrawing(folder: folder)
        XCTAssertNil(firstWindow.drawing)
        let window = makeModel()
        window.slot = 2
        window.recoverDrawing(folder: folder)
        XCTAssertEqual(window.drawing?.initial, ink)
        XCTAssertTrue(try XCTUnwrap(window.drawing).hasUnsavedRecovery)
        XCTAssertEqual(window.drawing?.recovery?.slot, 2)
    }

    /// The drawing box open on a new note, its typed words saved (which makes the note), then the
    /// app stopped: the iPad hung that way when its window was resized (2026-10-11). The recovery
    /// copy still said "a new note", so the next launch reopened the ink on a second one, and Save
    /// and close left two notes (a sermon, two pages). The copy now names the note once it's saved.
    func testInkOfANewNoteSavedWhileDrawingGoesBackIntoThatNote() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-ink-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ink = DrawingData(width: 1000, height: 700, paper: "lined",
                              strokes: [.init(tool: "pen", color: "ink", size: 3, points: [[10, 10, 0.5], [200, 40, 0.6]])])

        let first = makeModel()
        first.continuity.folder = folder
        XCTAssertTrue(first.newNote(on: try anchor(first)))
        first.drawing = AppModel.DrawingRequest()
        try DrawingCheckpoint(editing: XCTUnwrap(first.editing), replacing: nil, drawing: ink, savedAt: .now).write(in: folder)
        first.editorText = "Typed in the box"
        first.save()
        let note = try XCTUnwrap(first.editing?.noteUID)
        XCTAssertEqual(DrawingCheckpoint.read(in: folder)?.editing.noteUID, note, "the copy names the note saved")

        // The app stops with the box open; the next launch reopens the ink in that note.
        let second = makeModel()
        second.recoverUnsavedNote()
        XCTAssertNil(second.editing, "the words were saved")
        second.recoverDrawing(folder: folder)
        XCTAssertEqual(second.editing?.noteUID, note)
        XCTAssertEqual(second.drawing?.initial, ink)
        XCTAssertTrue(second.finishDrawing(ink))
        let notes = second.actions.fetch(Note.self, #Predicate { $0.deletedAt == nil })
        XCTAssertEqual(notes.count, 1, "one note, not a second for the ink")
        let body = try XCTUnwrap(second.editing?.body)
        XCTAssertTrue(body.contains("Typed in the box") && body.contains("drawing:"), body)

        // A copy of another note's ink is left as it is.
        let other = makeModel()
        other.continuity.folder = folder
        XCTAssertTrue(other.newNote(on: try anchor(other, verse: 2)))
        let unrelated = try XCTUnwrap(other.editing)
        try DrawingCheckpoint(editing: unrelated, replacing: nil, drawing: ink, savedAt: .now).write(in: folder)
        let third = makeModel()
        third.continuity.folder = folder
        XCTAssertTrue(third.newNote(on: try anchor(third)))
        third.drawing = AppModel.DrawingRequest()
        third.editorText = "Another"
        third.save()
        XCTAssertNil(DrawingCheckpoint.read(in: folder)?.editing.noteUID, "not this note's copy")
    }

    /// The box open on a note's drawing, and that drawing's link taken out of the words meanwhile
    /// (the notes column's Remove beside the box; before 2026-10-12, also a Backspace into its
    /// `[✎ drawing 1]` in the box's typed words): Save and Save and close still put the ink saved
    /// into the note, rather than leaving it out while saying it was saved.
    func testInkIsSavedInItsNoteWhenItsPlaceholderWasDeleted() throws {
        let ink = DrawingData(width: 1000, height: 700, paper: "lined",
                              strokes: [.init(tool: "pen", color: "ink", size: 3, points: [[10, 10, 0.5], [200, 40, 0.6]])])
        let model = makeModel()
        XCTAssertTrue(model.newNote(on: try anchor(model)))
        let old = try model.actions.saveDrawing(ink)
        var e = try XCTUnwrap(model.editing)
        e.body = DrawingFormat.appending(old.uid, to: "Words")
        model.editing = e
        model.save()
        model.drawing = AppModel.DrawingRequest(replacing: old.uid, initial: ink)

        model.removeDrawing(old.uid)
        XCTAssertTrue(DrawingFormat.references(in: try XCTUnwrap(model.editing?.body)).isEmpty, "Remove took its link")
        XCTAssertTrue(model.keepDrawing(ink))
        let kept = DrawingFormat.references(in: try XCTUnwrap(model.editing?.body))
        XCTAssertEqual(kept.count, 1, "the ink saved is in the note")
        XCTAssertNotEqual(kept.first, old.uid)
        XCTAssertEqual(model.editing?.body, model.editing?.original, "and the note saved")

        // Save and close the same way.
        model.removeDrawing(try XCTUnwrap(model.drawing?.replacing))
        XCTAssertTrue(model.finishDrawing(ink))
        XCTAssertEqual(DrawingFormat.references(in: try XCTUnwrap(model.editing?.body)).count, 1)
        let (a, b) = (UUID().uuidString.lowercased(), UUID().uuidString.lowercased())
        XCTAssertEqual(DrawingFormat.putting(b, replacing: a, in: "x " + DrawingFormat.reference(a)), "x " + DrawingFormat.reference(b))
        XCTAssertEqual(DrawingFormat.putting(b, replacing: a, in: "x"), "x\n\n" + DrawingFormat.reference(b) + "\n")
    }

    // MARK: The drawing's placeholder in the box's typed words (2026-10-12)

    let ink = DrawingData(width: 1000, height: 700, paper: "lined",
                          strokes: [.init(tool: "pen", color: "ink", size: 3, points: [[10, 10, 0.5], [200, 40, 0.6]])])

    /// A saved note whose words are "Words" and then each drawing given, on lines of their own.
    func noteWithDrawings(_ model: AppModel, _ count: Int) throws -> (note: String, drawings: [String]) {
        XCTAssertTrue(model.newNote(on: try anchor(model)))
        let drawings = try (0..<count).map { _ in try model.actions.saveDrawing(ink).uid }
        var e = try XCTUnwrap(model.editing)
        e.body = drawings.reduce("Words") { DrawingFormat.appending($1, to: $0) }
        model.editing = e
        model.save()
        XCTAssertNil(model.problem)
        return (try XCTUnwrap(model.editing?.noteUID), drawings)
    }

    func links(_ model: AppModel) throws -> [String] { DrawingFormat.references(in: try XCTUnwrap(model.editing?.body)) }

    /// One Backspace into `[✎ drawing 1]` of the drawing the box is open on took its link out, and
    /// the typed words' save in between (the keyboard hidden) wrote a revision without the
    /// handwriting, which Cancel then left as the note's current version. The placeholder is
    /// mended back into the link, so the save keeps it.
    func testABackspaceIntoTheOpenDrawingsPlaceholderKeepsItsLink() throws {
        let model = makeModel()
        let (note, drawings) = try noteWithDrawings(model, 1)
        let x = drawings[0]
        model.drawing = AppModel.DrawingRequest(replacing: x, initial: ink)
        XCTAssertEqual(model.editorText, "Words\n\n[✎ drawing 1]")

        model.editorText = "Words\n\n[✎ drawing 1"
        XCTAssertEqual(try links(model), [x], "the link is kept")
        XCTAssertEqual(model.editorText, "Words\n\n[✎ drawing 1]", "and its placeholder shown whole")
        XCTAssertFalse(try XCTUnwrap(model.editing).isUnsaved, "nothing changed")
        model.editorText = "Words, typed in the box\n\n[✎ drawing 1]"
        model.save(keepingTyped: true)
        XCTAssertNil(model.problem)
        let saved = model.actions.body(try XCTUnwrap(model.actions.note(note)))
        XCTAssertEqual(DrawingFormat.references(in: saved), [x], "the revision keeps the handwriting, once")
        XCTAssertTrue(saved.hasPrefix("Words, typed in the box"))

        // A Backspace with words after it, a selection across it, typing inside it: the placeholder stays whole.
        model.editorText = "Words, typed in the box\n\n[✎ drawing 1 after"
        XCTAssertEqual(model.editorText, "Words, typed in the box\n\n[✎ drawing 1] after")
        model.editorText = "Words, typed in the awing 1] after"
        XCTAssertEqual(model.editorText, "Words, typed in the [✎ drawing 1] after", "the words selected before it go, it stays")
        model.editorText = "Words, typed in the [✎ drawXing 1] after"
        XCTAssertEqual(model.editorText, "Words, typed in the [✎ drawing 1]X after", "typed inside it goes after it")
        model.editorText = "Gone"
        XCTAssertEqual(model.editorText, "Gone[✎ drawing 1]", "everything selected and typed over")
        XCTAssertEqual(try links(model), [x])

        // Closed, the box no longer keeps it: deleting its placeholder takes the drawing out, as before.
        model.drawing = nil
        model.editorText = "Gone[✎ drawing 1"
        XCTAssertEqual(try links(model), [])
    }

    /// "]" typed back onto a broken placeholder: the drawing is linked once and no placeholder is
    /// left as text. Before, 0.66.1's Save put the link back at the end beside the broken text, the
    /// "]" made that text a second placeholder, and the next keystroke linked the drawing twice.
    func testRetypingTheBracketLinksTheDrawingOnce() throws {
        let model = makeModel()
        let (_, drawings) = try noteWithDrawings(model, 1)
        let x = drawings[0]
        model.drawing = AppModel.DrawingRequest(replacing: x, initial: ink)
        model.editorText = "Words\n\n[✎ drawing 1"
        model.editorText = "Words\n\n[✎ drawing 1]"
        XCTAssertEqual(try links(model), [x])
        XCTAssertEqual(model.editing?.body, "Words\n\n" + DrawingFormat.reference(x))
        model.editorText = "Words\n\n[✎ drawing 1] and more"
        XCTAssertEqual(try links(model), [x])

        // A note left as 0.66.1 saved it: the broken placeholder as text, the link put back after it.
        var e = try XCTUnwrap(model.editing)
        e.body = "Words [✎ drawing 1\n\n" + DrawingFormat.reference(x)
        model.editing = e
        XCTAssertEqual(model.editorText, "Words [✎ drawing 1\n\n[✎ drawing 1]")
        model.editorText = "Words [✎ drawing 1]\n\n[✎ drawing 1]"
        XCTAssertEqual(try links(model), [x], "linked once")
        XCTAssertEqual(model.editing?.body, "Words \n\n" + DrawingFormat.reference(x), "the placeholder typed back isn't left as text")
        model.editorText = model.editorText + " more"
        XCTAssertEqual(try links(model), [x], "nor a second link at the next keystroke")
    }

    /// A copied placeholder pasted: a drawing is linked once, where it was. The second placeholder
    /// is dropped, since kept as text it reads as a placeholder and the next keystroke linked it.
    func testAPastedPlaceholderDoesNotLinkTheDrawingTwice() throws {
        let model = makeModel()
        let (_, drawings) = try noteWithDrawings(model, 2)
        let (x, y) = (drawings[0], drawings[1])
        let body = try XCTUnwrap(model.editing?.body)
        // The box closed, and open on the first drawing: the same.
        for open in [nil, x] {
            model.drawing = open.map { AppModel.DrawingRequest(replacing: $0, initial: ink) }
            model.editorText = "Words\n\n[✎ drawing 1]\n\n[✎ drawing 2][✎ drawing 1]"
            XCTAssertEqual(try links(model), [x, y], "pasted after: dropped")
            XCTAssertEqual(model.editing?.body, body)
            model.editorText = "[✎ drawing 2]Words\n\n[✎ drawing 1]\n\n[✎ drawing 2]"
            XCTAssertEqual(model.editing?.body, body, "pasted before: the drawing stays where it was")
            XCTAssertEqual(model.editorText, "Words\n\n[✎ drawing 1]\n\n[✎ drawing 2]")
            model.editorText = "Words [✎ drawing 2][✎ drawing 2]\n\n[✎ drawing 1]\n\n"
            XCTAssertEqual(try links(model), [y, x], "a drawing moved by cutting and pasting it, pasted twice: once")
            var e = try XCTUnwrap(model.editing)
            e.body = body
            model.editing = e
        }
        // A placeholder for a drawing the words don't name stays as text, as before.
        model.editorText = "Words [✎ drawing 3]\n\n[✎ drawing 1]\n\n[✎ drawing 2]"
        XCTAssertEqual(try links(model), [x, y])
        XCTAssertTrue(try XCTUnwrap(model.editing?.body).hasPrefix("Words [✎ drawing 3]"))
    }

    /// The box open on one drawing, another's placeholder deleted: that drawing is taken out, as before.
    func testDeletingAnotherDrawingsPlaceholderStillTakesItOut() throws {
        let model = makeModel()
        let (_, drawings) = try noteWithDrawings(model, 2)
        let (x, y) = (drawings[0], drawings[1])
        model.drawing = AppModel.DrawingRequest(replacing: x, initial: ink)
        model.editorText = "Words\n\n[✎ drawing 1]\n\n[✎ drawing 2"
        XCTAssertEqual(try links(model), [x], "a Backspace into the other's")
        XCTAssertEqual(model.editorText, "Words\n\n[✎ drawing 1]\n\n[✎ drawing 2", "its broken placeholder is left as typed")
        model.editorText = "Words\n\n[✎ drawing 1]\n\n"
        XCTAssertEqual(try links(model), [x])

        // Open on the second: deleting the first's whole placeholder takes the first out, the second stays.
        var e = try XCTUnwrap(model.editing)
        e.body = "Words\n\n" + DrawingFormat.reference(x) + "\n\n" + DrawingFormat.reference(y)
        model.editing = e
        model.drawing = AppModel.DrawingRequest(replacing: y, initial: ink)
        model.editorText = "Words\n\n\n\n[✎ drawing 2]"
        XCTAssertEqual(try links(model), [y])
        XCTAssertEqual(model.editorText, "Words\n\n\n\n[✎ drawing 1]", "the one left is numbered again")
        model.editorText = "Words\n\n\n\n"
        XCTAssertEqual(try links(model), [y], "the open one's whole placeholder deleted: kept")
    }

    /// The box's typed words, saved while they're typed (the keyboard hidden, the Pencil on the
    /// page): the revision is kept tidy, as every revision is, but the editor keeps a space or
    /// Return just typed. Trimmed under the cursor, the next word joined on ("God isgood").
    func testTypedWordsSavedWhileTypingKeepTheSpaceJustTyped() throws {
        let model = makeModel()
        XCTAssertTrue(model.newNote(on: try anchor(model)))
        model.editorText = "God is "
        model.save(keepingTyped: true)
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.editorText, "God is ", "the space typed stays")
        XCTAssertEqual(model.editing?.isUnsaved, false, "and nothing reads as unsaved")
        XCTAssertNil(defaults.data(forKey: model.unsavedKey))
        let uid = try XCTUnwrap(model.editing?.noteUID)
        let note = try XCTUnwrap(model.actions.note(uid))
        XCTAssertEqual(model.actions.body(note), "God is")

        model.editorText = "God is good"
        model.save(keepingTyped: true)
        XCTAssertEqual(model.actions.revisions(of: uid).count, 2)
        XCTAssertEqual(model.actions.body(note), "God is good")
        XCTAssertEqual(model.editorText, "God is good")

        // A Return typed is kept too, and makes no revision of the same words.
        model.editorText = "God is good\n"
        model.save(keepingTyped: true)
        XCTAssertEqual(model.editorText, "God is good\n")
        XCTAssertEqual(model.actions.revisions(of: uid).count, 2)
        XCTAssertEqual(model.editing?.isUnsaved, false)
        // Save itself tidies the words to what's kept.
        model.save()
        XCTAssertEqual(model.editorText, "God is good")
        XCTAssertEqual(model.actions.revisions(of: uid).count, 2)
    }

    /// The box's own Save pressed while the typed words are being typed (a tap on Save leaves the
    /// cursor in them on the iPad, and saving the page doesn't put the keyboard away): the words
    /// stay as typed, as the typed words' own saves leave them. Trimmed, the next word joined on.
    /// Save with the words not being typed, and Save and close, still tidy them.
    func testTheBoxsSaveWhileTypingKeepsTheSpaceJustTyped() throws {
        let model = makeModel()
        let (note, drawings) = try noteWithDrawings(model, 1)
        model.drawing = AppModel.DrawingRequest(replacing: drawings[0], initial: ink)
        model.editorText = "Words\n\n[✎ drawing 1]\nGod is "

        XCTAssertTrue(model.keepDrawing(ink, keepingTyped: true))
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.editorText, "Words\n\n[✎ drawing 1]\nGod is ", "the space typed stays")
        XCTAssertEqual(model.editing?.isUnsaved, false, "and nothing reads as unsaved")
        let saved = try XCTUnwrap(model.drawing?.replacing)
        XCTAssertNotEqual(saved, drawings[0])
        XCTAssertEqual(try links(model), [saved], "the ink just saved, in the drawing's place")
        let head = { model.actions.body(try XCTUnwrap(model.actions.note(note))) }
        XCTAssertEqual(try head(), "Words\n\n" + DrawingFormat.reference(saved) + "\nGod is", "the revision is kept tidy")

        model.editorText += "good"
        model.save(keepingTyped: true)
        XCTAssertTrue(try head().hasSuffix("\nGod is good"), "the next word doesn't join on")

        // Not being typed: Save tidies the words, and so does Save and close.
        model.editorText += " "
        XCTAssertTrue(model.keepDrawing(ink))
        XCTAssertTrue(model.editorText.hasSuffix("\nGod is good"))
        XCTAssertEqual(model.editing?.isUnsaved, false)
        model.editorText += "\n"
        XCTAssertTrue(model.finishDrawing(ink))
        XCTAssertNil(model.drawing)
        XCTAssertTrue(model.editorText.hasSuffix("\nGod is good"))
        XCTAssertEqual(try links(model).count, 1)
    }

    /// A new sermon page whose title is over the limit: the title was checked only after the page
    /// was made, so the editor never learned of it, and each later save (the typed words' saves,
    /// Save, Save and close) added another page. The title is checked first now.
    func testATitleTooLongMakesNoSermonPage() throws {
        let model = makeModel()
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: model.today)
        model.openSermon(sermon.uid)
        XCTAssertTrue(model.addSermonPage())
        model.editingTitle = String(repeating: "a", count: StudyActions.titleLimit + 1)
        model.editorText = "Typed during the sermon"
        model.save(keepingTyped: true)
        XCTAssertNotNil(model.problem)
        model.problem = nil
        model.save()
        XCTAssertNotNil(model.problem)
        XCTAssertNil(model.editing?.noteUID)
        XCTAssertEqual(model.actions.items(in: sermon).count, 0, "no page made")
        XCTAssertEqual(model.actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }).count, 0)

        model.problem = nil
        model.editingTitle = String(repeating: "a", count: StudyActions.titleLimit)
        model.save()
        XCTAssertNil(model.problem)
        model.editorText = "Typed during the sermon, and after"
        model.save()
        XCTAssertNil(model.problem)
        let pages = model.actions.items(in: sermon)
        XCTAssertEqual(pages.count, 1, "exactly one page")
        XCTAssertEqual(pages.first?.note.title, String(repeating: "a", count: StudyActions.titleLimit))
        XCTAssertEqual(pages.first?.note.uid, model.editing?.noteUID)
    }

    /// Opening and closing an edited drawing unchanged isn't a change; another stroke, or more room, is.
    func testWhatCountsAsChangingADrawing() {
        let controller = DrawingController()
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: [[10, 10, 0.5], [20, 20, 0.5]])
        let initial = DrawingData(width: 1000, height: 600, paper: "plain", strokes: [stroke])
        // As the canvas loaded them (PencilKit's round trip moves points slightly).
        var loaded = stroke
        loaded.points = [[10.01, 10, 0.5], [20, 20.02, 0.5]]
        controller.baseline = [loaded]
        XCTAssertFalse(controller.modified(DrawingData(width: 1000, height: 600, paper: "plain", strokes: [loaded]), from: initial))
        XCTAssertTrue(controller.modified(DrawingData(width: 1000, height: 600, paper: "plain", strokes: [loaded, stroke]), from: initial))
        XCTAssertTrue(controller.modified(DrawingData(width: 1000, height: 900, paper: "plain", strokes: [loaded]), from: initial))
        XCTAssertTrue(controller.modified(DrawingData(width: 1000, height: 600, paper: "grid", strokes: [loaded]), from: initial))
        // A new drawing: any ink at all.
        let fresh = DrawingController()
        fresh.baseline = []
        XCTAssertFalse(fresh.modified(DrawingData(width: 1000, height: 600, paper: "plain", strokes: []), from: nil))
        XCTAssertTrue(fresh.modified(DrawingData(width: 1000, height: 600, paper: "plain", strokes: [stroke]), from: nil))
    }
}

@MainActor
final class RangeSafetyTests: XCTestCase {
    func chapter() throws -> Library.Chapter {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        return try XCTUnwrap(library.chapter("Example", 1))
    }

    /// `a...b` traps when b < a; every place a range comes from data refuses or skips it instead.
    func testReversedRangesAreRefusedNotTrapped() throws {
        let chapter = try chapter()
        XCTAssertThrowsError(try StudyActions.anchor(in: chapter, start: 4, end: 2))
        XCTAssertThrowsError(try StudyActions.anchor(in: chapter, start: 0, end: 0))
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false)
        let reversed = Anchor(book: "Example", chapter: 1, start: 4, end: 2, sourceHash: chapter.sha256, quote: "",
                              startOffset: 0, endOffset: 5)
        XCTAssertEqual(layout.ranges(reversed), [])
        XCTAssertEqual("abc".utf16Slice(-3, -1), "")
        XCTAssertEqual("abc".utf16Slice(5), "")
    }

    func testImportSkipsReversedAnchors() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let row: [String: Any] = ["id": "h1", "book": "Example", "chapter": 1, "start": 4, "end": 2, "source_hash": "x",
                                  "quote": "", "start_offset": 0, "end_offset": 3, "color": "gold", "style": "fill"]
        let archive: [String: Any] = ["schema_version": 7, "highlights": [row], "notes": [], "revisions": []]
        let report = try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: container.mainContext)
        XCTAssertEqual(report.highlights, 0)
    }

    /// The web app's archive 8 adds daily study (review, reading, memory, links) the native app
    /// doesn't hold yet; its notes still come in, and the new sections are left alone.
    func testVersion8ArchivesImport() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let anchor: [String: Any] = ["book": "Example", "chapter": 1, "start": 1, "end": 1, "source_hash": "x", "quote": "First",
                                     "start_offset": 0, "end_offset": 5]
        let archive: [String: Any] = ["schema_version": 8, "notes": [anchor.merging(["id": "n1", "revision": "r1"]) { $1 }],
                                      "revisions": [["id": "r1", "note_id": "n1", "body": "From the web"]],
                                      "review_items": [["item_type": "note", "item_id": "n1"]], "reading_log": [], "passage_links": []]
        let report = try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: container.mainContext)
        XCTAssertEqual([report.notes, report.revisions], [1, 1])
        let newer = ["schema_version": 9, "notes": []] as [String: Any]
        XCTAssertThrowsError(try WebImport.run(JSONSerialization.data(withJSONObject: newer), context: container.mainContext))
    }

    func testVerseZeroIsRefused() {
        let zero = exampleSource.replacingOccurrences(of: "Example 1:1 — First phrase, with “punctuation” and <script>literal</script>. ^v1",
                                                      with: "Example 1:0 — Nothing. ^v0")
        XCTAssertThrowsError(try ScriptureParser.parse(Data(zero.utf8)))
    }

    func testEmptyStrokesDrawNothing() {
        let empty = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [])
        XCTAssertNil(DrawingFormat.runs(empty).dot)
        XCTAssertEqual(DrawingFormat.runs(empty).runs, [])
        XCTAssertFalse(DrawingFormat.touches(empty, x: 0, y: 0, radius: 10))
    }
}

@MainActor
final class StoreSafetyTests: XCTestCase {
    var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-store-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A store that won't open used to stop the app at every launch (fatalError). Now it's set
    /// aside unchanged and a new one opens, with a message saying where the old one is.
    func testAStoreThatWontOpenIsSetAsideNotFatal() throws {
        let store = folder.appending(path: "Study.store")
        try Data("not a database".utf8).write(to: store)
        let (container, syncProblem, storeProblem) = Store.makeContainer(folder: folder)
        XCTAssertNil(syncProblem)
        let problem = try XCTUnwrap(storeProblem)
        XCTAssertTrue(problem.contains("Study-unopened-"), problem)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let kept = try XCTUnwrap(names.first { $0.hasPrefix("Study-unopened-") && $0.hasSuffix(".store") })
        XCTAssertEqual(try Data(contentsOf: folder.appending(path: kept)), Data("not a database".utf8))
        // The new store works.
        let context = container.mainContext
        context.insert(Notebook(name: "After"))
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Notebook>()), 1)
    }

    func testTheStoreIsCopiedBeforeItsModelsChange() throws {
        do {
            let (container, _, problem) = Store.makeContainer(folder: folder)
            XCTAssertNil(problem)
            container.mainContext.insert(Notebook(name: "Kept"))
            try container.mainContext.save()
        }
        let backups = folder.appending(path: "Backups")
        let schemaFile = folder.appending(path: "Study.schema")
        XCTAssertTrue(FileManager.default.fileExists(atPath: schemaFile.path))
        // The same models: no copy.
        Store.copyBeforeSchemaChange(folder.appending(path: "Study.store"), schema: Schema(StudySchema.models))
        XCTAssertFalse(FileManager.default.fileExists(atPath: backups.path))
        // Changed models (as a new build would have): a copy first.
        try "Older(models)".write(to: schemaFile, atomically: true, encoding: .utf8)
        Store.copyBeforeSchemaChange(folder.appending(path: "Study.store"), schema: Schema(StudySchema.models))
        let copies = try FileManager.default.contentsOfDirectory(atPath: backups.path).filter { $0.hasPrefix("before-schema-") }
        XCTAssertEqual(copies.count, 1)
        let copied = try FileManager.default.contentsOfDirectory(atPath: backups.appending(path: copies[0]).path)
        XCTAssertTrue(copied.contains("Study.store"), "\(copied)")
    }

    func testSchemaCopyIncludesExternalStorageAndSQLiteSidecars() throws {
        let fm = FileManager.default
        let store = folder.appending(path: "Study.store")
        for (index, file) in Store.files(store).enumerated() {
            try Data("sqlite fixture \(index)".utf8).write(to: file)
        }
        let external = folder.appending(path: ".Study_SUPPORT/_EXTERNAL_DATA")
        try fm.createDirectory(at: external, withIntermediateDirectories: true)
        let ink = Data("made-up external drawing".utf8)
        try ink.write(to: external.appending(path: "drawing"))
        try "Old schema".write(to: Store.schemaFile(store), atomically: true, encoding: .utf8)

        Store.copyBeforeSchemaChange(store, schema: Schema(StudySchema.models))
        let backups = folder.appending(path: "Backups")
        let name = try XCTUnwrap(fm.contentsOfDirectory(atPath: backups.path).first)
        let copy = backups.appending(path: name)
        for file in Store.files(store) {
            XCTAssertEqual(try Data(contentsOf: copy.appending(path: file.lastPathComponent)), try Data(contentsOf: file))
        }
        XCTAssertEqual(try Data(contentsOf: copy.appending(path: ".Study_SUPPORT/_EXTERNAL_DATA/drawing")), ink)
        XCTAssertEqual(try Data(contentsOf: external.appending(path: "drawing")), ink, "the source stays unchanged")
    }
}

/// A copy of the study made without its hidden support folder (`.Study_SUPPORT`): a drawing whose
/// picture file is missing reads as not here and stops the export, where reading its data trapped
/// in SwiftData and the app quit at launch, in the backup's export (2026-10-06).
@MainActor
final class MissingDrawingFileTests: XCTestCase {
    func testADrawingWhoseFileIsMissingDoesntCrash() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-lost-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        func open() throws -> ModelContainer {
            try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        }
        var uid = ""
        let files = folder.appending(path: ".Study_SUPPORT/_EXTERNAL_DATA", directoryHint: .isDirectory)
        do {
            let container = try open()
            let actions = StudyActions(context: container.mainContext)
            // Big enough for Core Data to keep it in a file of its own.
            var strokes: [DrawingData.Stroke] = []
            for i in 0..<1500 {
                var points: [[Double]] = []
                for j in 0..<20 {
                    let x = Double(i % 700) + 10
                    let y = Double(j * 3 + i / 700) + 10
                    points.append([x, y, 0.5])
                }
                strokes.append(DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: points))
            }
            uid = try actions.saveDrawing(DrawingData(width: 1000, height: 800, paper: "plain", strokes: strokes)).uid
            _ = try actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: "Words\n\n" + DrawingFormat.reference(uid))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: files.path).count, 1, "kept in a file beside the store")
            XCTAssertEqual(DrawingFiles.missing(store: url), [])
            XCTAssertNotNil(actions.drawing(uid))
            XCTAssertNoThrow(try StudyExport.data(container.mainContext))
        }
        // The copy without the folder, opened afresh.
        try FileManager.default.removeItem(at: files)
        DrawingFiles.forget()
        defer { DrawingFiles.forget() }
        let container = try open()
        let context = container.mainContext
        XCTAssertEqual(DrawingFiles.missing(in: context), [uid])
        let actions = StudyActions(context: context)
        XCTAssertNil(actions.drawing(uid), "not here, as its picture says")
        XCTAssertNil(actions.drawingWords(uid))
        XCTAssertThrowsError(try StudyExport.data(context)) { error in
            XCTAssertTrue(error.localizedDescription.contains("lost its picture file"), error.localizedDescription)
        }
        let note = try XCTUnwrap(actions.fetch(Note.self).first)
        XCTAssertTrue(actions.body(note).contains(uid), "the note and its link are kept")
        XCTAssertTrue(DrawingFiles.problem(1).contains("Notes and their words are fine"))
    }
}
