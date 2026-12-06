import SwiftData
import XCTest

/// Insert drawing and Update drawing save the note, so a drawing is kept at once (2026-10-05).
@MainActor
final class DrawingSaveTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    func makeModel() throws -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)))
        return model
    }

    func drawing(_ x: Double) -> DrawingData {
        DrawingData(height: 700, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[x, 10, 0.5], [x + 40, 60, 0.6]])])
    }

    func testInsertingADrawingSavesTheNoteWithTheWordsTyped() throws {
        let model = try makeModel()
        model.editorText = "Grace first"
        model.drawing = AppModel.DrawingRequest()
        XCTAssertTrue(model.finishDrawing(drawing(10)))

        let e = try XCTUnwrap(model.editing)
        XCTAssertEqual(e.body, e.original, "nothing left unsaved")
        let note = try XCTUnwrap(e.noteUID.flatMap { model.actions.note($0) })
        let body = try XCTUnwrap(model.actions.current(note)?.body)
        XCTAssertTrue(body.hasPrefix("Grace first"))
        XCTAssertEqual(DrawingFormat.references(in: body).count, 1)
        XCTAssertEqual(model.message, "Drawing added and the note saved")
    }

    func testUpdatingADrawingSavesANewRevisionPointingAtTheNewDrawing() throws {
        let model = try makeModel()
        model.drawing = AppModel.DrawingRequest()
        XCTAssertTrue(model.finishDrawing(drawing(10)))
        let noteUID = try XCTUnwrap(model.editing?.noteUID)
        let old = try XCTUnwrap(DrawingFormat.references(in: model.editing?.body ?? "").first)

        model.editDrawing(old)
        XCTAssertEqual(model.drawing?.replacing, old)
        XCTAssertTrue(model.finishDrawing(drawing(200)))

        let note = try XCTUnwrap(model.actions.note(noteUID))
        let body = try XCTUnwrap(model.actions.current(note)?.body)
        let now = DrawingFormat.references(in: body)
        XCTAssertEqual(now.count, 1)
        XCTAssertNotEqual(now.first, old, "the saved note points at the new drawing")
        XCTAssertEqual(model.actions.drawing(try XCTUnwrap(now.first))?.strokes.first?.points.first?.first, 200)
        XCTAssertNotNil(model.actions.drawing(old), "the old drawing stays for the earlier revision")
        XCTAssertEqual(model.actions.revisions(of: noteUID).count, 2)
        XCTAssertEqual(model.editing?.body, model.editing?.original)
        XCTAssertEqual(model.message, "Drawing updated and the note saved")
    }

    /// Saving a draft from Claude accepts it, so a drawing added while editing one waits for Save.
    func testADraftBeingEditedWaitsForSave() throws {
        let model = try makeModel()
        var e = try XCTUnwrap(model.editing)
        e.draftUID = "draft-being-edited"
        model.editing = e
        model.drawing = AppModel.DrawingRequest()
        XCTAssertTrue(model.finishDrawing(drawing(10)))

        XCTAssertNil(model.editing?.noteUID, "no note saved")
        XCTAssertEqual(DrawingFormat.references(in: model.editing?.body ?? "").count, 1)
        XCTAssertNotEqual(model.editing?.body, model.editing?.original)
        XCTAssertEqual(model.message, "Drawing added. Save the note to keep it.")
    }

    /// On iPad the chapter stays usable beside the drawing box, so another note can't take the
    /// editor while a drawing is open: the drawing goes into the note it was started for.
    func testAnOpenDrawingKeepsItsNote() throws {
        let model = try makeModel()
        model.editorText = "The other note"
        model.save()
        let other = try XCTUnwrap(model.editing?.noteUID.flatMap { model.actions.note($0) })
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2)))
        model.editorText = "Grace"
        model.save()
        let mine = try XCTUnwrap(model.editing?.noteUID)

        model.drawing = AppModel.DrawingRequest()
        model.open(other)
        XCTAssertEqual(model.editing?.noteUID, mine, "the other note waits")
        XCTAssertNotNil(model.problem)
        model.problem = nil
        XCTAssertFalse(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 4, end: 4)))
        XCTAssertEqual(model.editing?.noteUID, mine)
        let request = model.drawing?.id
        model.selection = .init(start: 4, end: 4)
        model.handwrite()
        XCTAssertEqual(model.drawing?.id, request, "Write by hand doesn't start another drawing over this one")
        XCTAssertEqual(model.editing?.noteUID, mine)
        model.problem = nil
        if let note = model.actions.note(mine) { model.open(note) }
        XCTAssertNil(model.problem, "opening the same note again is fine")

        XCTAssertTrue(model.finishDrawing(drawing(10)))
        let body = try XCTUnwrap(model.actions.note(mine).flatMap { model.actions.current($0)?.body })
        XCTAssertEqual(DrawingFormat.references(in: body).count, 1)
        XCTAssertTrue(DrawingFormat.references(in: model.actions.current(other)?.body ?? "").isEmpty)

        model.open(other)
        XCTAssertEqual(model.editing?.noteUID, other.uid, "once the drawing is in, other notes open again")
    }
}
