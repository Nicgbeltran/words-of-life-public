import SwiftData
import XCTest

/// Questions he flags (Questions.swift; the newcomer walkthrough's ideas 22, 34, 60): ink flags
/// are the drawing box's own until Save, then go into the study with the drawing and follow each
/// Save to the new drawing; typed "?" lines list beside them and get a record once answered;
/// answering keeps the question; Claude's ops; the archive's `question_study`.
@MainActor
final class QuestionsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    /// The drawing box's controller (the model holds it weakly, as the box does).
    var controller = DrawingController()

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-questions-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    func anchor(_ verse: Int) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: verse, end: verse)
    }

    let page = DrawingData(width: 1000, height: 800, paper: "lined", strokes: [
        .init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [300, 120, 0.5]]),
        .init(tool: "pen", color: "ink", size: 3, points: [[100, 500, 0.5], [400, 520, 0.5]]),
    ])

    /// Opens the box on the note being edited, as DrawingSheet does: the study's flags on the drawing.
    func openBox(replacing: String?) {
        model.drawing = AppModel.DrawingRequest(replacing: replacing, initial: replacing.flatMap { actions.drawing($0) })
        controller = DrawingController()
        controller.questionsBaseline = actions.questionMarks(onDrawing: replacing)
        controller.questions = controller.questionsBaseline
        model.activeDrawing = controller
    }

    func drawingIDs(_ note: Note) -> [String] { DrawingFormat.references(in: actions.body(note)) }

    func testFlagsGoInWithTheDrawingAndFollowEachSave() throws {
        XCTAssertTrue(model.newNote(on: try anchor(1)))
        openBox(replacing: nil)
        // Flagged while writing: a tap's spot and a drag's region. Nothing is in the study yet.
        controller.addQuestion(.spot(at: CGPoint(x: 200, y: 110), page: CGSize(width: 1000, height: 800)))
        controller.addQuestion(Questions.mark(from: CGPoint(x: 90, y: 480), to: CGPoint(x: 420, y: 540), page: CGSize(width: 1000, height: 800)))
        XCTAssertTrue(controller.questionsChanged)
        XCTAssertFalse(controller.placingQuestion)
        XCTAssertTrue(actions.fetch(QuestionFlag.self).isEmpty)
        XCTAssertTrue(model.finishDrawing(page))
        let note = try XCTUnwrap(actions.note(XCTUnwrap(model.editing?.noteUID)))
        let first = try XCTUnwrap(drawingIDs(note).first)
        var flags = actions.fetch(QuestionFlag.self).sorted { $0.y < $1.y }
        XCTAssertEqual(flags.map(\.noteUID), [note.uid, note.uid])
        XCTAssertEqual(flags.map(\.drawingUID), [first, first])
        XCTAssertEqual(flags[0].region, CGRect(x: 168, y: 78, width: 64, height: 64))
        XCTAssertEqual(flags[1].region, CGRect(x: 90, y: 480, width: 330, height: 60))
        // Reopened: the box has them. One taken off, one moved by room added above, one made; Save
        // (the box kept open) puts them on the new drawing. A flag Claude made meanwhile carries over.
        openBox(replacing: first)
        XCTAssertEqual(controller.questions.count, 2)
        let elsewhere = try actions.flagQuestion(on: note, drawing: first, region: CGRect(x: 600, y: 600, width: 50, height: 50), label: "From Claude")
        controller.removeQuestion(flags[1].uid)
        controller.shiftQuestions(dx: 0, dy: 300)
        controller.addQuestion(.spot(at: CGPoint(x: 700, y: 400), page: CGSize(width: 1000, height: 1100)))
        XCTAssertTrue(model.keepDrawing(DrawingFormat.shifted(page, dy: 300)))
        let second = try XCTUnwrap(drawingIDs(try XCTUnwrap(actions.note(note.uid))).first)
        XCTAssertNotEqual(first, second)
        flags = actions.fetch(QuestionFlag.self)
        let live = flags.filter { $0.removedAt == nil }
        XCTAssertEqual(Set(live.map(\.drawingUID)), [second])
        XCTAssertEqual(live.count, 3)
        XCTAssertEqual(live.first { $0.uid == flags.first { $0.label == "From Claude" }?.uid }?.region,
                       CGRect(x: 600, y: 600, width: 50, height: 50), "made elsewhere: carried over as it was")
        XCTAssertEqual(live.first { $0.uid == controller.questions[0].id }?.region.minY, 378, "moved with the room added above")
        let removed = try XCTUnwrap(flags.first { $0.removedAt != nil })
        XCTAssertEqual(removed.drawingUID, first, "taken off on the drawing it was on, restorably")
        XCTAssertNotNil(elsewhere.uid)
        // Saved by code with no box (marks nil): the flags carry over unchanged.
        try actions.recordQuestions(nil, noteUID: note.uid, drawing: "later", replacing: second)
        XCTAssertEqual(actions.fetch(QuestionFlag.self).filter { $0.removedAt == nil }.map(\.drawingUID), ["later", "later", "later"])
    }

    func testTypedAndInkQuestionsListTogetherAndAnswersKeepThem() throws {
        let drawing = try actions.saveDrawing(page)
        let note = try actions.newNote(try anchor(2), body: "Grace.\n? Why now?\n\n" + DrawingFormat.reference(drawing.uid) + "\n- ? And here")
        let ink = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 100, y: 90, width: 200, height: 40))
        var items = actions.questions(of: note)
        XCTAssertEqual(items.map(\.kind), [.typed, .ink, .typed])
        XCTAssertEqual(items.map(\.title), ["Why now?", "A question marked on the page", "And here"])
        XCTAssertEqual(items[1].drawingIndex, 0)
        XCTAssertNil(items[0].flag, "a typed question has no record until answered")
        XCTAssertEqual(items[0].id, Questions.typedID(note: note.uid, text: "why  now?"), "the same words, however spaced or cased")
        // Answered: the typed one gets its record; the line stays in the note as written.
        let record = try actions.answer(items[0], text: "Because the time had come.")
        XCTAssertEqual(record.kind, "typed")
        XCTAssertEqual(record.label, "Why now?")
        try actions.answer(items[1])
        try actions.label(ink, "What does “called” mean?")
        items = actions.questions(of: note)
        XCTAssertEqual(items.map(\.isAnswered), [true, true, false])
        XCTAssertEqual(items[0].answer, "Because the time had come.")
        XCTAssertEqual(items[1].title, "What does “called” mean?")
        XCTAssertTrue(actions.body(note).contains("? Why now?"))
        XCTAssertEqual(actions.questions(answered: false).map(\.title), ["And here"])
        XCTAssertEqual(actions.allQuestions().first?.title, "And here", "open ones first")
        // Reopened, the answer's words stay; answering again on another device makes no second record.
        try actions.reopen(record)
        XCTAssertEqual(actions.question(record.uid)?.isAnswered, false)
        XCTAssertEqual(actions.question(record.uid)?.answer, "Because the time had come.")
        try actions.answer(try XCTUnwrap(actions.question(record.uid)))
        XCTAssertEqual(actions.fetch(QuestionFlag.self).filter { $0.kind == "typed" }.count, 1)
        // Unflagged ink leaves the lists; restored, it's back. A typed question can't be unflagged.
        try actions.unflag(ink)
        XCTAssertEqual(actions.questions(of: note).count, 2)
        try actions.unflag(ink, restore: true)
        XCTAssertEqual(actions.questions(of: note).count, 3)
        XCTAssertThrowsError(try actions.unflag(record))
        // A drawing taken out of the note takes its questions out of the lists (the flag stays).
        _ = try actions.edit(note, from: actions.current(note), body: "Grace.\n? Why now?")
        XCTAssertEqual(actions.questions(of: note).map(\.kind), [.typed])
        XCTAssertNil(actions.fetch(QuestionFlag.self).first { $0.uid == ink.uid }?.removedAt)
    }

    func testASermonsQuestionsInItsOrder() throws {
        let sermon = try actions.startSermon(title: "Called", heldOn: "2026-10-04")
        let drawing = try actions.saveDrawing(page)
        let capture = try actions.addPage(to: sermon, body: DrawingFormat.reference(drawing.uid))
        let study = try actions.addPage(to: sermon, body: "? Who are the called?", part: "study")
        let onScripture = try actions.newNote(try anchor(1), body: "? First, then")
        try actions.put(onScripture, in: sermon, part: "discussion")
        _ = try actions.flagQuestion(on: capture, drawing: drawing.uid, region: CGRect(x: 100, y: 500, width: 80, height: 40), label: "Low")
        _ = try actions.flagQuestion(on: capture, drawing: drawing.uid, region: CGRect(x: 100, y: 100, width: 80, height: 40), label: "High")
        XCTAssertEqual(actions.questions(of: sermon).map(\.title), ["High", "Low", "Who are the called?", "First, then"])
        XCTAssertEqual(actions.questions(of: sermon).map(\.note.uid), [capture.uid, capture.uid, study.uid, onScripture.uid])
        // A flag saved before its note was (a draft): found by its drawing.
        let waiting = try actions.flagQuestion(on: capture, drawing: drawing.uid, region: CGRect(x: 10, y: 10, width: 20, height: 20))
        waiting.noteUID = ""
        XCTAssertEqual(actions.questions(of: capture).first?.id, waiting.uid)
    }

    func testTheArchiveCarriesThem() throws {
        let drawing = try actions.saveDrawing(page)
        let note = try actions.newNote(try anchor(1), body: "? Typed\n\n" + DrawingFormat.reference(drawing.uid))
        let ink = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 1, y: 2, width: 30, height: 40), label: "Ink")
        try actions.answer(try XCTUnwrap(actions.questions(of: note).first), text: "Yes")
        try actions.unflag(ink)
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap((archive["question_study"] as? [String: Any])?["questions"] as? [[String: Any]])
        XCTAssertEqual(Set(rows.map { $0["kind"] as? String }), ["ink", "typed"])
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(data, context: other.mainContext, library: library)
        XCTAssertEqual(report.questions, 2)
        let back = try other.mainContext.fetch(FetchDescriptor<QuestionFlag>())
        let inkBack = try XCTUnwrap(back.first { $0.uid == ink.uid })
        XCTAssertEqual([inkBack.label, inkBack.drawingUID, inkBack.noteUID], ["Ink", drawing.uid, note.uid])
        XCTAssertEqual(inkBack.region, CGRect(x: 1, y: 2, width: 30, height: 40))
        XCTAssertNotNil(inkBack.removedAt)
        XCTAssertEqual(back.first { $0.kind == "typed" }?.answer, "Yes")
        XCTAssertEqual(try WebImport.run(data, context: other.mainContext, library: library).questions, 0, "by ID: nothing twice")
    }

    func testTheRecoveryCopyKeepsThem() throws {
        let e = AppModel.Editing(anchor: try anchor(1), body: "", original: "")
        let marks = [QuestionMark(rect: CGRect(x: 5, y: 6, width: 64, height: 64), label: "")]
        let copy = DrawingCheckpoint(editing: e, replacing: nil, drawing: page, savedAt: .now, questions: marks)
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-q-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try copy.write(in: folder)
        XCTAssertEqual(DrawingCheckpoint.read(in: folder)?.questions, marks)
        // A copy written before questions (no key) still reads.
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: try copy.encoded()) as? [String: Any])
        old["questions"] = nil
        try JSONSerialization.data(withJSONObject: old).write(to: DrawingCheckpoint.url(in: folder))
        XCTAssertNotNil(DrawingCheckpoint.read(in: folder))
        XCTAssertNil(DrawingCheckpoint.read(in: folder)?.questions)
        // Reopened from it, the box gets the copy's questions.
        model.editing = e
        try copy.write(in: folder)
        model.recoverDrawing(folder: folder)
        XCTAssertEqual(model.drawing?.questions, marks)
    }

    func testMarksStayOnThePage() {
        let page = CGSize(width: 1000, height: 800)
        XCTAssertEqual(QuestionMark.spot(at: CGPoint(x: 5, y: 5), page: page).rect, CGRect(x: 0, y: 0, width: 64, height: 64))
        XCTAssertEqual(QuestionMark.spot(at: CGPoint(x: 999, y: 400), page: page).rect.maxX, 1000)
        XCTAssertEqual(Questions.mark(from: CGPoint(x: 300, y: 300), to: CGPoint(x: 310, y: 305), page: page).width, 64, "a small drag is a tap")
        XCTAssertEqual(Questions.mark(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 100, y: 200), page: page).rect,
                       CGRect(x: 100, y: 200, width: 300, height: 100))
        XCTAssertEqual(QuestionMark(rect: CGRect(x: 1.04, y: 2.06, width: 3, height: 4)).x, 1.0)
        XCTAssertEqual(Questions.mark(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 100, y: 200), page: page, purpose: .prayer).purpose, .prayer)
        XCTAssertFalse(Questions.dragged(from: CGPoint(x: 300, y: 300), to: CGPoint(x: 310, y: 305)))
    }

    // MARK: Prayers, on any note (docs/redesign.md "Questions and prayers, on any note")

    func testArchiveOrderUsesSerializedDatesAndEveryLeafFieldRoundTripsExactly() throws {
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        let early = QuestionFlag(uid: "z-earlier"), later = QuestionFlag(uid: "a-later"), empty = QuestionFlag(uid: "m-empty")
        early.createdAt = at.addingTimeInterval(0.0001); later.createdAt = at.addingTimeInterval(0.0002); empty.createdAt = at.addingTimeInterval(0.0003)
        for flag in [early, later, empty] { flag.updatedAt = flag.createdAt }
        later.leafUID = "leaf/opaque-id"; later.pageUID = "page/opaque-id"
        later.elementIDsJSON = "[\n  \"element-2\", \"element-1\"\n]"
        empty.leafUID = ""; empty.pageUID = ""; empty.elementIDsJSON = "[]"
        XCTAssertEqual(StudyExport.iso(early.createdAt) as? String, StudyExport.iso(later.createdAt) as? String, "archive dates have millisecond precision")
        func bytes(_ section: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: section, options: [.sortedKeys]) }
        let exported = Questions.exportRows([early, empty, later])
        let rows = try XCTUnwrap(exported["questions"] as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["id"] as? String }, ["a-later", "m-empty", "z-earlier"], "equal serialized dates use UID order")
        XCTAssertEqual(try bytes(exported), try bytes(Questions.exportRows([later, empty, early])))
        let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try Questions.importRows(exported, context: restored.mainContext), 3); try restored.mainContext.save()
        let flags = try restored.mainContext.fetch(FetchDescriptor<QuestionFlag>())
        let byID = Dictionary(uniqueKeysWithValues: flags.map { ($0.uid, $0) })
        for original in [early, later, empty] {
            let flag = try XCTUnwrap(byID[original.uid])
            XCTAssertEqual(flag.leafUID, original.leafUID); XCTAssertEqual(flag.pageUID, original.pageUID)
            XCTAssertEqual(flag.elementIDsJSON, original.elementIDsJSON, "element JSON stays byte-for-byte intact, including whitespace")
        }
        let again = Questions.exportRows(Array(flags.reversed()))
        XCTAssertEqual(try bytes(exported), try bytes(again))
    }

    /// The purpose goes out in `question_study` and comes back; a row from before prayers (no
    /// purpose) is a question, and so is a recovery copy's mark.
    func testThePurposeRoundTripsThroughTheArchive() throws {
        let drawing = try actions.saveDrawing(page)
        let note = try actions.newNote(try anchor(1), body: "? Grace\nPrayer: Grace\n\n" + DrawingFormat.reference(drawing.uid))
        let prayer = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 90, y: 80, width: 240, height: 60),
                                              label: "For the church", purpose: .prayer)
        let question = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 90, y: 480, width: 330, height: 60))
        let typed = try actions.answer(XCTUnwrap(actions.questions(of: note, purpose: .prayer).first { $0.kind == .typed }), text: "He gave it.")
        XCTAssertEqual(typed.purposeKind, .prayer)
        XCTAssertEqual(typed.uid, Questions.typedID(note: note.uid, text: "grace", purpose: .prayer))
        XCTAssertNotEqual(typed.uid, Questions.typedID(note: note.uid, text: "Grace"), "the \"?\" line with the same words is a question of its own")
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap((archive["question_study"] as? [String: Any])?["questions"] as? [[String: Any]])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: rows.map { ($0["id"] as? String ?? "", $0["purpose"] as? String ?? "") }),
                       [prayer.uid: "prayer", question.uid: "question", typed.uid: "prayer"])
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try WebImport.run(data, context: other.mainContext, library: library).questions, 3)
        let back = Dictionary(uniqueKeysWithValues: try other.mainContext.fetch(FetchDescriptor<QuestionFlag>()).map { ($0.uid, $0) })
        XCTAssertEqual(back[prayer.uid]?.purposeKind, .prayer)
        XCTAssertEqual(back[prayer.uid]?.label, "For the church")
        XCTAssertEqual(back[question.uid]?.purposeKind, .question)
        XCTAssertEqual(back[typed.uid]?.purposeKind, .prayer)
        // An archive from before prayers: no purpose, a question.
        let old = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let row: [String: Any] = ["id": "old-flag", "kind": "ink", "note_id": note.uid, "drawing_id": drawing.uid, "x": 1, "y": 2, "width": 64, "height": 64]
        XCTAssertEqual(try Questions.importRows(["questions": [row]], context: old.mainContext), 1)
        XCTAssertEqual(try old.mainContext.fetch(FetchDescriptor<QuestionFlag>()).first?.purposeKind, .question)
        // The box's marks keep theirs in a recovery copy; one written before prayers reads as a question.
        let mark = QuestionMark(rect: CGRect(x: 5, y: 6, width: 200, height: 64), label: "Sam", purpose: .prayer)
        XCTAssertEqual(try JSONDecoder().decode(QuestionMark.self, from: JSONEncoder().encode(mark)), mark)
        let before = Data(#"{"id":"a","x":5,"y":6,"width":64,"height":64,"label":""}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(QuestionMark.self, from: before).purpose, .question)
        let unknown = Data(#"{"id":"a","x":5,"y":6,"width":64,"height":64,"label":"","purpose":"thanks"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(QuestionMark.self, from: unknown).purpose, .question, "a purpose this build doesn't know never loses the copy")
    }

    /// A note's prayers, typed ("Prayer:", bold or in a list; "Answered:" answered as written) and
    /// marked on its handwriting, list beside its questions in the note's order; Today lists the
    /// prayers apart from the questions, open ones first.
    func testTypedAndInkPrayersListPerNoteAndOnToday() throws {
        let drawing = try actions.saveDrawing(page)
        let note = try actions.newNote(try anchor(2), body: "Grace.\nPrayer: That Sam would trust Him\n? Why now?\n- **Prayer:** For the elders\n"
                                       + "Answered: The visa came\n\n" + DrawingFormat.reference(drawing.uid))
        try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 100, y: 90, width: 200, height: 40), purpose: .prayer)
        try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 100, y: 490, width: 200, height: 40), label: "Called?")
        let prayers = actions.questions(of: note, purpose: .prayer)
        XCTAssertEqual(prayers.map(\.title), ["That Sam would trust Him", "For the elders", "The visa came", "A prayer marked on the page"])
        XCTAssertEqual(prayers.map(\.kind), [.typed, .typed, .typed, .ink])
        XCTAssertEqual(prayers.map(\.isAnswered), [false, false, true, false])
        XCTAssertTrue(prayers[2].answeredLine)
        XCTAssertNil(prayers[2].flag, "an \"Answered:\" line needs no record")
        XCTAssertEqual(actions.questions(of: note, purpose: .question).map(\.title), ["Why now?", "Called?"])
        XCTAssertEqual(actions.questions(of: note).map(\.purpose), [.prayer, .question, .prayer, .prayer, .prayer, .question],
                       "both, in the note's order")
        XCTAssertEqual(actions.questions(of: note, answered: false, purpose: .prayer).count, 3)
        // Today: the prayers (open ones first, then answered ones), and the questions apart from them.
        let other = try actions.newNote(try anchor(4), body: "Prayer: Rain")
        let today = actions.allPrayers()
        XCTAssertEqual(today.map(\.title).prefix(4).sorted(), ["A prayer marked on the page", "For the elders", "Rain", "That Sam would trust Him"])
        XCTAssertEqual(today.last?.title, "The visa came")
        XCTAssertEqual(actions.allQuestions().map(\.title).sorted(), ["Called?", "Why now?"])
        XCTAssertEqual(actions.questions(of: other).map(\.purpose), [.prayer])
        // Typed lines read as Today always read them (Daily's rules).
        XCTAssertEqual(Questions.typedLine("  - **Answered:** It came"), Questions.TypedLine(purpose: .prayer, text: "It came", answered: true))
        XCTAssertEqual(Questions.typedLine("- ? Who"), Questions.TypedLine(purpose: .question, text: "Who"))
        XCTAssertNil(Questions.typedLine("Prayer:"))
        XCTAssertEqual(Daily.prayers(in: "**Prayer:** for Sam\n- prayer: courage\nAnswered: the visa came").open, ["for Sam", "courage"])
    }

    /// Answering a prayer keeps it, marked answered: a typed one gets its record (purpose prayer)
    /// and its line stays as written; one marked by hand is answered as a question is; Open Again
    /// keeps the answer. An "Answered:" line answered from a list gets a record for its answer.
    func testAnsweringAPrayer() throws {
        let drawing = try actions.saveDrawing(page)
        let note = try actions.newNote(try anchor(1), body: "Prayer: That Sam would trust Him\nAnswered: Rain\n\n" + DrawingFormat.reference(drawing.uid))
        let ink = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 100, y: 90, width: 200, height: 40),
                                           label: "For the church", purpose: .prayer)
        let typed = try XCTUnwrap(actions.questions(of: note, purpose: .prayer).first)
        XCTAssertTrue(model.answerQuestion(typed, text: "He came to faith."))
        XCTAssertEqual(model.message, "Answered: the prayer stays, marked answered")
        let record = try XCTUnwrap(actions.questionFlag(typed.id))
        XCTAssertEqual([record.kind, record.purpose, record.label, record.answer], ["typed", "prayer", "That Sam would trust Him", "He came to faith."])
        XCTAssertTrue(actions.body(note).hasPrefix("Prayer: That Sam would trust Him\n"), "the line stays as he wrote it")
        try actions.answer(try XCTUnwrap(actions.question(ink.uid)))
        var prayers = actions.questions(of: note, purpose: .prayer)
        XCTAssertEqual(prayers.map(\.isAnswered), [true, true, true])
        XCTAssertEqual(actions.allPrayers().map(\.isAnswered), [true, true, true])
        // Open Again: the answer stays.
        model.reopenQuestion(try XCTUnwrap(actions.question(record.uid)))
        XCTAssertEqual(actions.question(record.uid)?.isAnswered, false)
        XCTAssertEqual(actions.question(record.uid)?.answer, "He came to faith.")
        // The "Answered:" line given an answer: a record of its own, still answered.
        let rain = try XCTUnwrap(actions.questions(of: note, purpose: .prayer).first { $0.answeredLine })
        try actions.answer(rain, text: "It rained on Tuesday.")
        prayers = actions.questions(of: note, purpose: .prayer)
        XCTAssertEqual(prayers.first { $0.answeredLine }?.answer, "It rained on Tuesday.")
        let episode = try XCTUnwrap(actions.prayerAnswerEpisodes(rain.id).first)
        let firstStory = try PrayerSchema.decode(PrayerSchema.Answer.self, episode.payloadJSON)
        XCTAssertEqual(firstStory.text, "It rained on Tuesday.")
        XCTAssertNil(firstStory.on, "The existing Answered: line did not record an exact answer day")
        XCTAssertNil(actions.questionFlag(rain.id)?.answeredAt)
        XCTAssertThrowsError(try actions.answer(rain, text: "An unreviewed replacement"))
        XCTAssertEqual(actions.prayer(rain.id)?.answer, firstStory.text)
        _ = try actions.editPrayerAnswer(episodeUID: episode.uid, on: nil, text: "Reviewed answer wording", from: episode.uid)
        XCTAssertTrue(try XCTUnwrap(actions.prayer(rain.id)).isAnswered)
        XCTAssertEqual(actions.prayer(rain.id)?.answer, "Reviewed answer wording")
        XCTAssertEqual(try actions.prayerAnswerEpisodes(rain.id).count, 1)
        XCTAssertEqual(actions.fetch(QuestionFlag.self).filter { $0.kind == "typed" }.count, 2)
        // A prayer's flag comes off the page and back, as a question's does.
        try actions.unflag(ink)
        XCTAssertEqual(actions.questions(of: note, purpose: .prayer).count, 2)
        try actions.unflag(ink, restore: true)
        XCTAssertEqual(actions.questions(of: note, purpose: .prayer).count, 3)
    }

    /// Mark as Question and Mark as Prayer in the note editor: the marker at the start of the
    /// cursor's line (after a list bullet), the other one's changed, the words and cursor kept.
    func testMarkingATypedLine() {
        func marked(_ text: String, at: Int, _ purpose: QuestionPurpose) -> (text: String, selection: NSRange)? {
            guard let m = Questions.marking(text, selection: NSRange(location: at, length: 0), as: purpose) else { return nil }
            return ((text as NSString).replacingCharacters(in: m.range, with: m.replacement), m.selection)
        }
        let text = "Grace.\nWhy now\n- Sam's visa\n**Answered:** It came"
        // The cursor in "Why now" (before its "y"): "? " at the line's start, the cursor on the same letter.
        XCTAssertEqual(marked(text, at: 9, .question)?.text, "Grace.\n? Why now\n- Sam's visa\n**Answered:** It came")
        XCTAssertEqual(marked(text, at: 9, .question)?.selection, NSRange(location: 11, length: 0))
        // A list's bullet stays first.
        XCTAssertEqual(marked(text, at: 20, .prayer)?.text, "Grace.\nWhy now\n- Prayer: Sam's visa\n**Answered:** It came")
        // An "Answered:" line is a prayer already; as a question its marker changes, its words stay.
        XCTAssertNil(marked(text, at: 40, .prayer))
        XCTAssertEqual(marked(text, at: 44, .question)?.text, "Grace.\nWhy now\n- Sam's visa\n? It came")
        XCTAssertEqual(marked(text, at: 44, .question)?.selection, NSRange(location: 32, length: 0))
        // A question already: nothing. An empty line: the marker, the cursor after it to type.
        XCTAssertNil(marked("? Why", at: 3, .question))
        XCTAssertEqual(marked("One\n\nTwo", at: 4, .prayer)?.text, "One\nPrayer: \nTwo")
        XCTAssertEqual(marked("One\n\nTwo", at: 4, .prayer)?.selection, NSRange(location: 12, length: 0))
        // A drawing's chip stands for the drawing: never marked.
        XCTAssertNil(marked("[✎ drawing 1]", at: 3, .question))
        // And the lists read the lines as marked.
        XCTAssertEqual(Daily.questions(in: marked(text, at: 9, .question)?.text ?? ""), ["Why now"])
        XCTAssertEqual(Daily.prayers(in: marked(text, at: 20, .prayer)?.text ?? "").open, ["Sam's visa"])
    }

    /// Prayer in the drawing box: pressed, the next mark is a prayer (Question switches back, the
    /// same button again stops); saved with the drawing as a prayer.
    func testTheBoxPlacesAPrayer() throws {
        XCTAssertTrue(model.newNote(on: try anchor(1)))
        openBox(replacing: nil)
        let size = CGSize(width: 1000, height: 800)
        controller.ask(.prayer, page: size)
        XCTAssertTrue(controller.placingQuestion)
        XCTAssertEqual(controller.placingPurpose, .prayer)
        controller.ask(.question, page: size)
        XCTAssertEqual(controller.placingPurpose, .question, "the other button switches")
        controller.ask(.question, page: size)
        XCTAssertFalse(controller.placingQuestion, "the same one again stops")
        controller.ask(.prayer, page: size)
        controller.addQuestion(Questions.mark(from: CGPoint(x: 90, y: 480), to: CGPoint(x: 420, y: 540), page: size, purpose: controller.placingPurpose))
        XCTAssertFalse(controller.placingQuestion)
        XCTAssertTrue(model.finishDrawing(page))
        let flag = try XCTUnwrap(actions.fetch(QuestionFlag.self).first)
        XCTAssertEqual(flag.purposeKind, .prayer)
        let note = try XCTUnwrap(actions.note(flag.noteUID))
        XCTAssertEqual(actions.questions(of: note, purpose: .prayer).map(\.title), ["A prayer marked on the page"])
        XCTAssertTrue(actions.questions(of: note, purpose: .question).isEmpty)
    }

    /// With the lasso holding handwriting, Prayer marks it at once and lets it go, and its words,
    /// read by the device's recognition off the main thread, become the prayer's: in the box before
    /// a Save, and in the study when they come after one.
    func testTheLassosWritingIsMarkedAndItsWordsRead() async throws {
        let store = StrokeStore()
        store.controller = controller
        store.extras.controller = controller
        store.extras.scale = 1
        controller.surface = store
        let written = HandwritingSearchTests.written("Held by God", x: 80, y: 100)
        let elsewhere = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 600, 0.5], [400, 620, 0.5]])
        store.strokesList = written + [elsewhere]
        var tools = DrawingTools()
        tools.select(.lasso)
        tools.lassoStyle = .rectangle
        store.begin([40, 60, 0.5], tools: tools)
        for f in [0.25, 0.5, 0.75, 1.0] { store.extend([40 + 660 * f, 60 + 200 * f, 0.5], tools: tools) }
        store.end(height: 700, tools: tools, at: [700, 260, 0.5])
        XCTAssertEqual(controller.selected, written.count)
        // The recognizer, as Convert to Text calls it, reading the line that's there.
        let kept = controller.markRecognizer
        var read: [DrawingData] = []
        controller.markRecognizer = { d in
            read.append(d)
            return MarkReading.Result(raw: "Held by God", text: "Held by God")
        }
        defer { controller.markRecognizer = kept }
        var told: [String] = []
        controller.wordsRead = { told.append($1) }
        XCTAssertTrue(controller.flagSelection(.prayer, page: CGSize(width: 1000, height: 700)))
        XCTAssertNil(controller.convert, "Convert to Text's hand-off is the sheet's again")
        XCTAssertEqual(controller.selected, 0, "let go, so writing goes on")
        XCTAssertEqual(controller.questions.map(\.purpose), [.prayer])
        try await waitFor { self.controller.questions.first?.label == "Held by God" }
        XCTAssertEqual(read.first?.strokes.count, written.count, "only what the lasso held was read")
        XCTAssertEqual(told, ["Held by God"])
        // Nothing held: Prayer waits for a mark instead.
        XCTAssertFalse(controller.flagSelection(.prayer, page: CGSize(width: 1000, height: 700)))
        // A region drawn round the other line reads only the strokes inside it.
        let region = Questions.mark(from: CGPoint(x: 80, y: 580), to: CGPoint(x: 420, y: 640), page: CGSize(width: 1000, height: 700), purpose: .question)
        controller.addQuestion(region)
        read = []
        controller.readWords(in: region, page: CGSize(width: 1000, height: 700))
        try await waitFor { !read.isEmpty }
        XCTAssertEqual(read.first?.strokes.count, 1)
        XCTAssertEqual(read.first?.strokes.first?.points.first, elsewhere.points.first)
        // Words that come after the flag was saved go to the study's flag, unless it has some.
        let drawing = try actions.saveDrawing(page)
        let note = try actions.newNote(try anchor(1), body: DrawingFormat.reference(drawing.uid))
        let bare = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 100, y: 90, width: 200, height: 40), purpose: .prayer)
        let named = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 100, y: 490, width: 200, height: 40), label: "Mine")
        model.questionWordsRead(bare.uid, "Held by God")
        model.questionWordsRead(named.uid, "Read wrong")
        XCTAssertEqual([bare.label, named.label], ["Held by God", "Mine"])
        // Saved already, the words are in its baseline too: they aren't a change to save again.
        controller.questionsBaseline = [QuestionMark(id: bare.uid, rect: bare.region, purpose: .prayer)]
        controller.questions = controller.questionsBaseline
        controller.labelMark(bare.uid, "Held by God")
        XCTAssertFalse(controller.questionsChanged)
    }

    // MARK: Actions, and marks drawn as loops (decision 81)

    /// An ellipse's points, as a loop drawn round some writing.
    func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, points n: Int = 48) -> [CGPoint] {
        (0..<n).map { i in
            let a = Double(i) / Double(n) * 2 * .pi
            return CGPoint(x: cx + rx * cos(a), y: cy + ry * sin(a))
        }
    }

    /// Action is a third kind beside questions and prayers: "Action:" lines and marks by hand,
    /// listed apart from the others, done (answered) with what was done, counted on the sermon's
    /// Actions tab and listed on Today; Mark as Action in the note editor.
    func testActionsAreAThirdKind() throws {
        XCTAssertEqual(QuestionPurpose.from("action"), .action)
        XCTAssertEqual(QuestionPurpose.from("someday"), .question, "a purpose this build doesn't know reads as a question")
        XCTAssertEqual(QuestionPurpose.action.unlabelled, "An action marked on the page")
        XCTAssertEqual(SermonTab.allCases.last, .actions)
        let sermon = try actions.startSermon(title: "Called", heldOn: "2026-10-04")
        let drawing = try actions.saveDrawing(page)
        let capture = try actions.addPage(to: sermon, body: "Action: Call Sam this week\n? Why now?\n- **Action:** Pray daily\n\n"
                                          + DrawingFormat.reference(drawing.uid))
        try actions.flagQuestion(on: capture, drawing: drawing.uid, region: CGRect(x: 100, y: 490, width: 200, height: 40), purpose: .action)
        let mine = actions.questions(of: capture, purpose: .action)
        XCTAssertEqual(mine.map(\.title), ["Call Sam this week", "Pray daily", "An action marked on the page"])
        XCTAssertTrue(mine[0].id.hasPrefix("typed/\(capture.uid)/action-"), mine[0].id)
        XCTAssertEqual(actions.questions(of: capture, purpose: .question).map(\.title), ["Why now?"])
        XCTAssertTrue(actions.questions(of: capture, purpose: .prayer).isEmpty)
        XCTAssertEqual(actions.sermonTabCounts(sermon), SermonTabCounts(points: 0, questions: 1, prayers: 0, actions: 3))
        // Done: kept, with what was done, and out of the count.
        XCTAssertTrue(model.answerQuestion(mine[0], text: "Called him Tuesday."))
        XCTAssertEqual(model.message, "Done: the action stays, marked done")
        XCTAssertEqual(actions.questionFlag(mine[0].id)?.purposeKind, .action)
        XCTAssertEqual(actions.sermonTabCounts(sermon).actions, 2)
        XCTAssertEqual(actions.allActions().map(\.isAnswered), [false, false, true])
        XCTAssertEqual(actions.allActions().last?.answer, "Called him Tuesday.")
        XCTAssertTrue(actions.allQuestions().allSatisfy { $0.purpose == .question })
        // Mark as Action on a typed line; an "Action:" line is one already.
        let m = try XCTUnwrap(Questions.marking("Grace\nVisit Ann", selection: NSRange(location: 8, length: 0), as: .action))
        XCTAssertEqual(("Grace\nVisit Ann" as NSString).replacingCharacters(in: m.range, with: m.replacement), "Grace\nAction: Visit Ann")
        XCTAssertNil(Questions.marking("**Action:** Visit Ann", selection: NSRange(location: 14, length: 0), as: .action))
        let asQuestion = try XCTUnwrap(Questions.marking("Action: Visit Ann", selection: NSRange(location: 9, length: 0), as: .question))
        XCTAssertEqual(("Action: Visit Ann" as NSString).replacingCharacters(in: asQuestion.range, with: asQuestion.replacement), "? Visit Ann")
    }

    /// A loop drawn after Question, Prayer or Action marks what it holds (a spot when it hardly
    /// moves, its box when it encloses nothing); only the strokes inside it are read; the loop goes
    /// into the study with the drawing, out in the archive and back; the old marks (no loop) still
    /// read as boxes.
    func testALoopMarksWhatItHolds() throws {
        let size = CGSize(width: 1000, height: 800)
        // A loop round the second line (100…400 across, 500…520 down).
        let loop = Questions.mark(path: ellipse(250, 510, 190, 45), page: size, purpose: .action)
        XCTAssertGreaterThan(loop.loop.count, 4)
        XCTAssertEqual(loop.purpose, .action)
        XCTAssertFalse(loop.isSpot)
        XCTAssertEqual(loop.rect.minX, 60, accuracy: 1)
        XCTAssertEqual(loop.rect.maxY, 555, accuracy: 1)
        XCTAssertEqual(Questions.handwriting(page.strokes, in: loop, page: size).strokes, [page.strokes[1]], "only what it holds is read")
        XCTAssertTrue(Questions.mark(path: [CGPoint(x: 300, y: 300), CGPoint(x: 305, y: 303)], page: size).isSpot, "a tap")
        let across = Questions.mark(path: [CGPoint(x: 100, y: 300), CGPoint(x: 250, y: 303), CGPoint(x: 400, y: 306)], page: size)
        XCTAssertTrue(across.outline.isEmpty, "a stroke across marks its box")
        XCTAssertEqual(across.rect.width, 300, accuracy: 0.5)
        XCTAssertLessThanOrEqual(Questions.mark(path: ellipse(500, 400, 400, 300, points: 2000), page: size).loop.count, Questions.loopPoints)
        let offPage = Questions.mark(path: ellipse(950, 30, 120, 60), page: size)
        XCTAssertTrue(offPage.loop.allSatisfy { $0.x >= 0 && $0.x <= 1000 && $0.y >= 0 }, "kept on the page")
        XCTAssertEqual(Questions.outline(from: "1,2 3,4"), [], "two points aren't a loop")
        XCTAssertEqual(Questions.outline(from: Questions.outlineText([1, 2, 3.5, 4, 5, 6])), [1, 2, 3.5, 4, 5, 6])
        XCTAssertEqual(Questions.outlineText([1, 2, 3.5, 4, 5, 6]), "1,2 3.5,4 5,6")
        // Into the study with the drawing.
        XCTAssertTrue(model.newNote(on: try anchor(1)))
        openBox(replacing: nil)
        controller.addQuestion(loop)
        XCTAssertTrue(model.finishDrawing(page))
        let flag = try XCTUnwrap(actions.fetch(QuestionFlag.self).first)
        XCTAssertEqual(flag.purposeKind, .action)
        XCTAssertEqual(flag.loop, loop.outline)
        XCTAssertEqual(flag.region, loop.rect)
        XCTAssertEqual(actions.questionMarks(onDrawing: flag.drawingUID), [loop], "the box opens with it as it was drawn")
        let note = try XCTUnwrap(actions.note(flag.noteUID))
        XCTAssertEqual(actions.questions(of: note, purpose: .action).first?.outline, loop.outline)
        // Out in the archive and back.
        let data = try StudyExport.data(container.mainContext)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: other.mainContext, library: library)
        let back = try XCTUnwrap(try other.mainContext.fetch(FetchDescriptor<QuestionFlag>()).first)
        XCTAssertEqual(back.loop, loop.outline)
        XCTAssertEqual(back.purposeKind, .action)
        // A recovery copy's mark from before loops has none: a box.
        let old = try JSONDecoder().decode(QuestionMark.self, from: Data(#"{"id":"a","x":1,"y":2,"width":300,"height":80}"#.utf8))
        XCTAssertEqual(old.outline, [])
        XCTAssertEqual(old.shape.count, 4)
        XCTAssertEqual(old.badgePoint, CGPoint(x: 301, y: 2))
        // Claude marks one with a loop too.
        let byLoop = try actions.flagQuestion(on: note, drawing: flag.drawingUID, region: .zero, purpose: .prayer,
                                              outline: Questions.flat(ellipse(250, 110, 180, 40)))
        XCTAssertEqual(byLoop.region.minY, 70, accuracy: 1)
        XCTAssertGreaterThan(byLoop.loop.count, 6)
    }

    /// Moving writing with the lasso moves the marks on it (those whose middle is inside the loop
    /// it was drawn with), as the writing moves and for good, in one step to undo with the
    /// writing's; a mark elsewhere stays. Question with the lasso still holding the writing marks
    /// it with the lasso's own loop.
    func testMarksMoveWithTheLassosWriting() throws {
        let store = StrokeStore()
        store.controller = controller
        store.extras.controller = controller
        store.extras.scale = 1
        controller.surface = store
        store.strokesList = page.strokes
        let size = CGSize(width: 1000, height: 800)
        let onSecond = Questions.mark(path: ellipse(250, 510, 190, 45), page: size)
        let onFirst = QuestionMark.spot(at: CGPoint(x: 200, y: 110), page: size, purpose: .prayer)
        controller.questions = [onFirst, onSecond]
        var tools = DrawingTools()
        tools.select(.lasso)
        tools.lassoStyle = .freehand
        let round = ellipse(250, 510, 220, 70)
        store.begin([round[0].x, round[0].y, 0.5], tools: tools)
        for p in round.dropFirst() { store.extend([p.x, p.y, 0.5], tools: tools) }
        store.end(height: 800, tools: tools, at: [round[0].x, round[0].y, 0.5])
        XCTAssertEqual(controller.selected, 1)
        XCTAssertGreaterThan(store.selectionLoop()?.count ?? 0, 4)
        // Moved 100 down from inside it: the mark follows as it goes, then stays moved.
        store.begin([250, 510, 0.5], tools: tools)
        store.extend([250, 560, 0.5], tools: tools)
        XCTAssertEqual(controller.movingMarks, [onSecond.id])
        XCTAssertEqual(controller.marksMove.ty, 50, accuracy: 0.01)
        store.extend([250, 610, 0.5], tools: tools)
        store.end(height: 800, tools: tools, at: [250, 610, 0.5])
        XCTAssertTrue(controller.movingMarks.isEmpty)
        XCTAssertEqual(store.strokesList[1].points[0][1], 600)
        XCTAssertEqual(controller.questions[1].rect.minY, onSecond.rect.minY + 100, accuracy: 0.15)
        XCTAssertEqual(controller.questions[1].rect.minX, onSecond.rect.minX, accuracy: 0.15)
        XCTAssertEqual(controller.questions[1].loop.count, onSecond.loop.count)
        XCTAssertEqual(controller.questions[0], onFirst, "a mark elsewhere stays")
        // Undo: the writing and the mark go back together; Redo moves both again.
        store.undo()
        XCTAssertEqual(store.strokesList[1].points[0][1], 500)
        XCTAssertEqual(controller.questions[1], onSecond)
        store.redo()
        XCTAssertEqual(store.strokesList[1].points[0][1], 600)
        XCTAssertEqual(controller.questions[1].rect.minY, onSecond.rect.minY + 100, accuracy: 0.15)
        // Turned a quarter, a box becomes the loop of its corners.
        let box = QuestionMark(rect: CGRect(x: 100, y: 100, width: 200, height: 40))
        let turned = box.applying(DrawingSelection.turning(about: .init(200, 120), by: .pi / 2), page: size)
        XCTAssertEqual(turned.loop.count, 4)
        XCTAssertEqual(turned.rect.width, 40, accuracy: 0.2)
        // Question with the lasso still holding the writing: the lasso's loop, moved with it, is the mark's.
        XCTAssertTrue(controller.flagSelection(.question, page: size))
        let flagged = try XCTUnwrap(controller.questions.last)
        XCTAssertGreaterThan(flagged.loop.count, 4)
        XCTAssertEqual(flagged.rect.minY, 510 - 70 + 100, accuracy: 1)
        XCTAssertEqual(controller.selected, 0, "let go, so writing goes on")
    }

    // MARK: Changing a mark's kind (BACKLOG wol-1009-redesign-mark-kind)

    func history(_ uid: String) -> [String] {
        actions.fetch(HistoryEvent.self).filter { $0.itemUID == uid }.sorted { $0.at < $1.at }.map(\.kind)
    }

    /// A mark picked as the wrong kind becomes another from a list (or Claude): the same flag, so
    /// its uid, words, answer and place stay; it moves to that kind's list (the note's and Today's);
    /// the history says what it was, and changing it back is the undo. A typed one's line says what
    /// it is, so the line is what changes; one off the page is put back first.
    func testChangingAMarksKindKeepsItAndMovesItsList() throws {
        let drawing = try actions.saveDrawing(page)
        let note = try actions.newNote(try anchor(1), body: "? Why now?\n\n" + DrawingFormat.reference(drawing.uid))
        let flag = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 100, y: 90, width: 200, height: 40),
                                            label: "That the church would grow")
        let item = try XCTUnwrap(actions.question(flag.uid))
        try actions.answer(item, text: "It did, by spring.")
        let answeredAt = flag.answeredAt
        XCTAssertEqual(actions.questions(of: note, purpose: .question).map(\.title), ["Why now?", "That the church would grow"])
        // From the note's list: Change to Prayer.
        XCTAssertTrue(model.changeQuestionKind(try XCTUnwrap(actions.question(flag.uid)), to: .prayer))
        let changed = try XCTUnwrap(actions.fetch(QuestionFlag.self).first { $0.kind == "ink" })
        XCTAssertEqual(changed.uid, flag.uid, "the same flag")
        XCTAssertEqual(changed.purposeKind, .prayer)
        XCTAssertEqual(changed.label, "That the church would grow")
        XCTAssertEqual(changed.answer, "It did, by spring.")
        XCTAssertEqual(changed.answeredAt, answeredAt, "still answered, on the same day")
        XCTAssertEqual(changed.region, CGRect(x: 100, y: 90, width: 200, height: 40))
        XCTAssertEqual(changed.drawingUID, drawing.uid)
        XCTAssertEqual(actions.fetch(QuestionFlag.self).count, 1, "nothing made beside it")
        XCTAssertEqual(actions.questions(of: note, purpose: .question).map(\.title), ["Why now?"])
        XCTAssertEqual(actions.questions(of: note, purpose: .prayer).map(\.title), ["That the church would grow"])
        XCTAssertEqual(actions.allPrayers().map(\.id), [flag.uid], "Today's prayers")
        XCTAssertTrue(actions.allQuestions().allSatisfy { $0.id != flag.uid })
        XCTAssertEqual(model.message, "Now a prayer: Change to Question puts it back")
        XCTAssertTrue(history(flag.uid).contains("question-changed-to-prayer"))
        // Already a prayer: nothing changes, nothing is logged.
        XCTAssertFalse(try actions.changeKind(changed, to: .prayer))
        XCTAssertEqual(history(flag.uid).filter { $0.contains("-changed-to-") }.count, 1)
        // Undone by changing it back; then to an action (done, in the actions list).
        XCTAssertTrue(try actions.changeKind(changed, to: .question))
        XCTAssertEqual(actions.questions(of: note, purpose: .question).map(\.id).last, flag.uid)
        XCTAssertTrue(try actions.changeKind(changed, to: .action))
        XCTAssertEqual(actions.allActions().map(\.id), [flag.uid])
        XCTAssertEqual(actions.question(flag.uid)?.isAnswered, true)
        XCTAssertEqual(history(flag.uid).filter { $0.contains("-changed-to-") }.sorted(),
                       ["prayer-changed-to-question", "question-changed-to-action", "question-changed-to-prayer"])
        // A typed one: its line says what it is.
        let typed = try XCTUnwrap(actions.questions(of: note, purpose: .question).first { $0.kind == .typed })
        XCTAssertFalse(model.changeQuestionKind(typed, to: .prayer))
        XCTAssertEqual(model.problem, QuestionPurpose.question.typedRule(to: .prayer))
        XCTAssertTrue(model.problem?.contains("start the line with “Prayer:”") == true, model.problem ?? "")
        let record = try actions.answer(typed)
        XCTAssertThrowsError(try actions.changeKind(record, to: .prayer)) { error in
            XCTAssertTrue("\(error)".contains("A typed question is its line in the note"), "\(error)")
        }
        XCTAssertEqual(record.purposeKind, .question)
        // Off the page: put back first.
        try actions.unflag(changed)
        XCTAssertThrowsError(try actions.changeKind(changed, to: .question))
        XCTAssertEqual(changed.purposeKind, .action)
    }

    /// In the drawing box, Change to … on a mark's badge (or the Object Menu, for the marks on what
    /// the lasso holds) is one step the canvas's Undo takes back and Redo does again; Save puts it
    /// in the study with the drawing, the flag's answer kept; a change made elsewhere meanwhile to
    /// a mark the box didn't change stays; a change from a list reaches the open box's copy.
    func testTheBoxChangesAMarksKindAsOneStepToUndo() throws {
        let drawing = try actions.saveDrawing(page)
        let note = try actions.newNote(try anchor(1), body: DrawingFormat.reference(drawing.uid))
        model.open(note)
        XCTAssertEqual(model.editing?.noteUID, note.uid)
        let first = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 90, y: 80, width: 230, height: 60), label: "Called how?")
        let second = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 90, y: 480, width: 330, height: 60), purpose: .prayer)
        try actions.answer(try XCTUnwrap(actions.question(first.uid)), text: "By grace.")
        openBox(replacing: drawing.uid)
        let store = StrokeStore()
        store.controller = controller
        store.extras.controller = controller
        store.extras.scale = 1
        controller.surface = store
        store.strokesList = page.strokes
        XCTAssertEqual(controller.questions.map(\.purpose), [.question, .prayer])
        // From the badge: Change to Action. One step back with Undo, again with Redo.
        controller.changeKind([first.uid], to: .action)
        XCTAssertEqual(controller.questions.map(\.purpose), [.action, .prayer])
        XCTAssertEqual(controller.questions[0].label, "Called how?")
        XCTAssertEqual(controller.questions[0].rect, first.region)
        XCTAssertTrue(controller.questionsChanged)
        store.undo()
        XCTAssertEqual(controller.questions.map(\.purpose), [.question, .prayer])
        XCTAssertFalse(controller.questionsChanged)
        XCTAssertEqual(store.strokesList, page.strokes, "the writing untouched")
        store.redo()
        XCTAssertEqual(controller.questions.map(\.purpose), [.action, .prayer])
        // The lasso round the first line: the Object Menu's marks are that line's.
        var tools = DrawingTools()
        tools.select(.lasso)
        tools.lassoStyle = .rectangle
        store.begin([60, 60, 0.5], tools: tools)
        for f in [0.5, 1.0] { store.extend([60 + 300 * f, 60 + 100 * f, 0.5], tools: tools) }
        store.end(height: 800, tools: tools, at: [360, 160, 0.5])
        XCTAssertEqual(controller.marksChosen().map(\.id), [first.uid])
        // Meanwhile Claude (or another device) changes the other one: the box's Save leaves it.
        try actions.changeKind(second, to: .question)
        XCTAssertTrue(model.keepDrawing(page))
        controller.saved(page)
        let flags = actions.fetch(QuestionFlag.self).filter { $0.kind == "ink" }
        let now = try XCTUnwrap(flags.first { $0.uid == first.uid })
        XCTAssertEqual(now.purposeKind, .action, "the box's change is saved with the drawing")
        XCTAssertEqual(now.answer, "By grace.")
        XCTAssertNotNil(now.answeredAt)
        XCTAssertEqual(flags.count, 2)
        XCTAssertEqual(flags.first { $0.uid == second.uid }?.purposeKind, .question, "changed elsewhere, not undone by the box")
        XCTAssertEqual(history(first.uid).filter { $0.contains("-changed-to-") }, ["question-changed-to-action"])
        // A change from a list while the box is open: the box's copy follows, and isn't a change of its own.
        let open = try XCTUnwrap(actions.question(first.uid))
        XCTAssertTrue(model.changeQuestionKind(open, to: .prayer))
        XCTAssertEqual(controller.questions.first { $0.id == first.uid }?.purpose, .prayer)
        XCTAssertEqual(controller.questionsBaseline.first { $0.id == first.uid }?.purpose, .prayer)
    }

    /// Waits (up to two seconds) for work done off the main thread.
    func waitFor(_ done: @escaping () -> Bool) async throws {
        let end = Date.now.addingTimeInterval(2)
        while !done(), Date.now < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(done(), "timed out")
    }
}

private extension DrawingFormat {
    static func shifted(_ d: DrawingData, dy: Double) -> DrawingData {
        var moved = d
        moved.height += Int(dy)
        moved.strokes = shifted(d.strokes, dx: 0, dy: dy)
        return moved
    }
}
