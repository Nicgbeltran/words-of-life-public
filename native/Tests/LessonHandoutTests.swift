import PDFKit
import SwiftData
import XCTest

/// A group lesson's Handout and Leader's copy (lane w1-lesson, Model/LessonHandout.swift): the
/// handout never carries a leader's note, a Tell/Find mark or (unless asked) the main point; the
/// leader's copy has them all; removed questions never print; it fits one page when it can, and
/// says so when it can't; and it's built quickly from a snapshot, off the main actor.
@MainActor final class LessonHandoutTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    let passage = LessonPassage(book: "Example", chapter: 1, start: 1, end: 4)

    override func setUp() async throws { (container, library, model) = try lessonFixture("lesson-handout") }

    func pdfText(_ data: Data) throws -> String { try XCTUnwrap(PDFDocument(data: data)?.string) }

    func lesson(questions: Int) throws -> Lesson {
        let lesson = try actions.makeLesson(passage: passage, title: "Made-up lesson", point: "SECRETPOINT one sentence", library: library)
        for i in 0..<questions {
            let kind: LessonKind = i % 3 == 0 ? .observation : i % 3 == 1 ? .interpretation : .application
            try actions.addLessonQuestion(to: lesson, kind: kind, text: "Question number \(i + 1) asks about the made-up words here?",
                                          verse: (1, [1, 2, 4][i % 3]), tell: i == 1, leader: "LEADERNOTE\(i + 1)")
        }
        return lesson
    }

    func testTheHandoutLeavesTheLeadersNotesOutAndTheLeadersCopyHasThem() throws {
        let lesson = try lesson(questions: 6)
        let removed = try actions.addLessonQuestion(to: lesson, kind: .observation, text: "REMOVEDQUESTION", leader: "REMOVEDNOTE")
        try actions.removeLessonQuestion(removed)
        let content = actions.lessonHandoutContent(lesson, library: library)
        let handout = try LessonHandout.pdf(content, leader: false)
        let text = try pdfText(handout.data)
        for words in ["LEADERNOTE", "SECRETPOINT", "Tell them", "Let them find", "Leader", "REMOVED", "two versions"] {
            XCTAssertFalse(text.contains(words), "the handout says \(words)")
            XCTAssertFalse(LessonHandout.text(content, leader: false).contains(words))
        }
        XCTAssertTrue(text.contains("Question number 1 asks"))
        XCTAssertTrue(text.contains("Observation") && text.contains("Interpretation") && text.contains("Application"))
        XCTAssertTrue(text.contains("(v. 2)"))
        XCTAssertTrue(text.contains("Made-up lesson"))
        // A "Tell them" question is a plain line: no number.
        XCTAssertTrue(LessonHandout.text(content, leader: false).contains("\n(v. 2) Question number 2 asks"))
        let leader = try pdfText(LessonHandout.pdf(content, leader: true).data)
        for words in ["LEADERNOTE1", "LEADERNOTE6", "SECRETPOINT", "Tell them", "Let them find", "Leader’s copy"] {
            XCTAssertTrue(leader.contains(words), "the leader's copy lacks \(words)")
        }
        XCTAssertFalse(leader.contains("REMOVED"))
        // The main point prints on the handout only when asked.
        try actions.setLessonPrinting(lesson, mainPoint: true)
        XCTAssertTrue(try pdfText(LessonHandout.pdf(actions.lessonHandoutContent(lesson, library: library), leader: false).data).contains("SECRETPOINT"))
    }

    func testPrintThePassageAddsItsVersesAndTheNotice() throws {
        let lesson = try lesson(questions: 1)
        try actions.setLessonPrinting(lesson, passage: true)
        let content = actions.lessonHandoutContent(lesson, library: library)
        XCTAssertEqual(content.verses.map(\.label), ["1", "2", "4"])
        XCTAssertEqual(content.copyright, StudyDocument.copyright)
        let text = try pdfText(LessonHandout.pdf(content, leader: false).data)
        XCTAssertTrue(text.contains("Another phrase of grace."))
        XCTAssertTrue(text.contains("Lockman"))
    }

    func testTwelveQuestionsFitOnePageAndFortyRunOnAndSaySo() throws {
        let twelve = try LessonHandout.pdf(actions.lessonHandoutContent(lesson(questions: 12), library: library), leader: false)
        XCTAssertEqual(twelve.pages, 1)
        XCTAssertEqual(CGPDFDocument(CGDataProvider(data: twelve.data as CFData)!)?.numberOfPages, 1)
        XCTAssertNil(twelve.message)
        let forty = try LessonHandout.pdf(actions.lessonHandoutContent(lesson(questions: 40), library: library), leader: false)
        XCTAssertGreaterThanOrEqual(forty.pages, 2)
        XCTAssertEqual(CGPDFDocument(CGDataProvider(data: forty.data as CFData)!)?.numberOfPages, forty.pages)
        XCTAssertEqual(forty.message, "The handout runs to \(forty.pages) pages")
        XCTAssertEqual(forty.fit.size, 10, "it shrank the type to the floor before running on")
        // A short lesson keeps all its writing room.
        XCTAssertEqual(try LessonHandout.pdf(actions.lessonHandoutContent(lesson(questions: 3), library: library), leader: false).fit,
                       LessonHandout.Fit(room: 4, size: 12))
    }

    func testThirtyQuestionsBuildQuicklyFromASnapshotOffTheMainActor() async throws {
        let content = actions.lessonHandoutContent(try lesson(questions: 30), library: library)
        let start = Date()
        let made = try await Task.detached { try LessonHandout.pdf(content, leader: false) }.value
        let seconds = Date().timeIntervalSince(start)
        XCTAssertGreaterThan(made.data.count, 1000)
        XCTAssertLessThan(seconds, 0.3, "the handout took \(seconds) s")
        print("LessonHandout: 30 questions in \(String(format: "%.3f", seconds)) s, \(made.pages) page(s), \(made.fit)")
    }
}
