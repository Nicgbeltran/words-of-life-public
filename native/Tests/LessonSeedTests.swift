import SwiftData
import XCTest

/// Start from a sermon I heard (lane w1-lesson): the passage, the main point and the typed questions
/// come from a made-up sermon; a verse only from a note on the Bible's NASB95 inside the passage;
/// handwritten questions without words are counted, not guessed; the sermon is never changed.
@MainActor final class LessonSeedTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws { (container, library, model) = try lessonFixture("lesson-seed") }

    func anchor(_ verse: Int) throws -> Anchor { try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse) }

    func sermonCounts() -> [Int] {
        [actions.fetch(SermonSession.self).count, actions.fetch(SermonEntry.self).count, actions.fetch(SermonPassage.self).count,
         actions.fetch(Note.self).count, actions.fetch(NoteRevision.self).count, actions.fetch(QuestionFlag.self).count]
    }

    func testASermonSeedsPassagePointAndTypedQuestionsAndStaysUnchanged() throws {
        let sermon = try actions.startSermon(title: "Made-up sermon", heldOn: "2026-11-22",
                                             passage: PassageRef(book: "Example", chapter: 1, verse: 1, endChapter: nil, endVerse: 4))
        try actions.addPage(to: sermon, body: "## The first point, made up\nsecond line", kind: "point")
        try actions.addPage(to: sermon, body: "A second point", kind: "point")
        try actions.addPage(to: sermon, body: "Notes\n? Why does it say grace twice")
        // A note on the Bible's verse 2, put in the sermon, with a question: that question keeps verse 2.
        let onVerse = try actions.newNote(anchor(2), body: "? What is the other phrase")
        try actions.put(onVerse, in: sermon, part: "study")
        // A commentary's page on Example 1:4 isn't the Bible's verse 4.
        var commentary = try anchor(4); commentary.resource = "commentary:made-up"
        let onCommentary = try actions.newNote(commentary, body: "? A commentary question")
        try actions.put(onCommentary, in: sermon, part: "study")
        let before = sermonCounts(), sermonUpdated = sermon.updatedAt

        let made = try actions.seedLesson(fromSermon: sermon, library: library)
        let lesson = made.lesson
        XCTAssertEqual(made.skippedHandwritten, 0)
        XCTAssertEqual(lesson.sermonUID, sermon.uid)
        XCTAssertEqual(lesson.passage, LessonPassage(book: "Example", chapter: 1, start: 1, end: 4))
        XCTAssertEqual(actions.lessonText(lesson.uid, .point), "The first point, made up")
        let states = actions.lessonQuestionStates(lesson.uid)
        XCTAssertEqual(Set(states.map(\.text)), ["Why does it say grace twice", "What is the other phrase", "A commentary question"])
        XCTAssertTrue(states.allSatisfy { $0.kind == .interpretation })
        XCTAssertEqual(states.first { $0.text == "What is the other phrase" }?.record.verse, 2)
        XCTAssertEqual(states.first { $0.text == "What is the other phrase" }?.record.sourceNoteUID, onVerse.uid)
        XCTAssertNil(states.first { $0.text == "A commentary question" }?.record.verse, "a commentary's page isn't the Bible's verse")
        XCTAssertNil(states.first { $0.text == "Why does it say grace twice" }?.record.verse)
        // The sermon is only read: nothing in it changed, and its questions stay open there.
        XCTAssertEqual(sermonCounts(), before)
        XCTAssertEqual(actions.sermon(sermon.uid)?.updatedAt, sermonUpdated)
        XCTAssertEqual(actions.questions(in: actions.items(in: sermon).map(\.note), answered: false, purpose: .question).count, 3)
        XCTAssertEqual(actions.lessonQuestions(lesson.uid).count, 3)
        // A lesson's questions are never Questions: none is a QuestionFlag or a note.
        XCTAssertEqual(actions.fetch(QuestionFlag.self).count, before[5])
    }

    func testThePassageFallsBackToTheFirstCitedOneAndANoPassageSermonIsRefused() throws {
        let sermon = try actions.startSermon(title: "Cited only", heldOn: "2026-11-15")
        XCTAssertThrowsError(try actions.seedLesson(fromSermon: sermon, library: library)) {
            XCTAssertTrue($0.localizedDescription.contains("has no passage yet"))
        }
        try actions.cite(PassageRef(book: "Example", chapter: 2, verse: nil, endChapter: nil, endVerse: nil), in: sermon)
        let made = try actions.seedLesson(fromSermon: sermon, library: library)
        XCTAssertEqual(made.lesson.passage, LessonPassage(book: "Example", chapter: 2, start: 1, end: 3), "a whole chapter keeps its verses")
        XCTAssertEqual(actions.lessonText(made.lesson.uid, .point), "")
    }

    func testHandwrittenQuestionsWithoutWordsAreCountedNotBroughtIn() throws {
        let note = try actions.newNote(anchor(1), body: "Words")
        let passage = LessonPassage(book: "Example", chapter: 1, start: 1, end: 4)
        let items = [
            QuestionItem(id: "a", kind: .ink, note: note, text: "", place: 0, since: .now),
            QuestionItem(id: "b", kind: .ink, note: note, text: "Labelled ink question", place: 1, since: .now),
            QuestionItem(id: "c", kind: .ink, note: note, text: "  ", place: 2, since: .now),
        ]
        let found = StudyActions.lessonSeedQuestions(items, passage: passage)
        XCTAssertEqual(found.questions.map(\.text), ["Labelled ink question"])
        XCTAssertEqual(found.questions.first?.verse?.verse, 1)
        XCTAssertEqual(found.skipped, 2)
        XCTAssertEqual(StudyActions.lessonSkippedLine(2), "2 handwritten questions without words weren't brought in")
        XCTAssertNil(StudyActions.lessonSkippedLine(0))
    }

    func testThePickerListsTheLastEightHeldOnOrBeforeTodayFirst() throws {
        for day in 1...10 { try actions.startSermon(title: "Sermon \(day)", heldOn: String(format: "2026-11-%02d", day)) }
        try actions.startSermon(title: "Next week", heldOn: "2026-12-06")
        let listed = actions.lessonSermons(today: "2026-11-28")
        XCTAssertEqual(listed.count, 8)
        XCTAssertEqual(listed.first?.title, "Sermon 10")
        XCTAssertFalse(listed.contains { $0.title == "Next week" })
    }
}
