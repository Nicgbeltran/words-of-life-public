import SwiftData
import XCTest

/// Claude's ops on group lessons (lane w1-lesson, Model/ClaudeOps+Lessons.swift): each action, a dry
/// run, "as" names within one batch, who made it, the stale-base refusal, no delete for good, and
/// `open` with Group lessons or one lesson.
@MainActor final class ClaudeOpsLessonsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var folder: URL!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        (container, library, model) = try lessonFixture("lesson-ops")
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-lesson-ops-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        model.continuity.folder = folder
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func execute(_ ops: [[String: Any]], dry: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": UUID().uuidString, "model": "synthetic-model", "author": "Claude", "request": "Write a group lesson", "dryRun": dry, "ops": ops],
                      name: "lessons", model: model)
    }

    func testMakeAddQuestionsWithAliasesInOneBatch() throws {
        let report = execute([
            ["op": "lesson", "passage": "Example 1:1-4", "title": "Made-up", "point": "One sentence.", "as": "l"],
            ["op": "lessonQuestion", "lesson": "@l", "kind": "observation", "text": "What is said?", "verse": "2", "as": "q1"],
            ["op": "lessonQuestion", "lesson": "@l", "kind": "application", "text": "So what?", "tell": true, "leader": "Hold back"],
            ["op": "lessonQuestion", "action": "verse", "question": "@q1", "verse": "4"],
            ["op": "lesson", "action": "print", "lesson": "@l", "printMainPoint": true],
            ["op": "open", "lesson": "@l"],
        ])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let lesson = try XCTUnwrap(actions.lessons().first)
        XCTAssertEqual(report.outcomes.first?.made["lesson"], lesson.uid)
        XCTAssertEqual(lesson.madeBy, "claude:synthetic-model")
        XCTAssertTrue(lesson.printMainPoint)
        let states = actions.lessonQuestionStates(lesson.uid)
        XCTAssertEqual(states.map(\.text), ["What is said?", "So what?"])
        XCTAssertEqual(states.first?.record.verse, 4)
        XCTAssertEqual(states.last?.record.tell, true)
        XCTAssertEqual(states.last?.leader, "Hold back")
        XCTAssertTrue(states.allSatisfy(\.byClaude))
        XCTAssertEqual(actions.lessonHeads(lesson.uid, .point).first?.madeBy, "claude:synthetic-model")
        XCTAssertTrue(model.tiles.allTabs.contains(TabPage.lesson(lesson.uid).id))
    }

    func testADryRunWritesNothing() {
        let report = execute([
            ["op": "lesson", "passage": "Example 1:1-2", "as": "l"],
            ["op": "lessonQuestion", "lesson": "@l", "text": "Words"],
        ], dry: true)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["would", "would"])
        XCTAssertTrue(actions.fetch(Lesson.self).isEmpty)
        XCTAssertTrue(actions.fetch(LessonWriting.self).isEmpty)
    }

    func testEditsNeedTheCurrentBaseAndAStaleOneIsRefused() throws {
        let lesson = try actions.makeLesson(passage: LessonPassage(book: "Example", chapter: 1, start: 1, end: 4), point: "First", library: library)
        let q = try actions.addLessonQuestion(to: lesson, kind: .observation, text: "Old words")
        let pointHead = try XCTUnwrap(actions.lessonHeads(lesson.uid, .point).first)
        let questionHead = try XCTUnwrap(actions.lessonHeads(q.uid, .question).first)
        // No base where there are words: refused, and nothing in the batch runs.
        var report = execute([["op": "lesson", "action": "edit", "lesson": lesson.uid, "point": "Second"]])
        XCTAssertFalse(report.problems.isEmpty)
        XCTAssertTrue(report.problems.joined().contains("read its latest version"))
        report = execute([
            ["op": "lesson", "action": "edit", "lesson": lesson.uid, "point": "Second", "base": pointHead.uid],
            ["op": "lessonQuestion", "action": "edit", "question": q.uid, "text": "New words", "base": questionHead.uid],
            ["op": "lessonQuestion", "action": "edit", "question": q.uid, "leader": "A note", "base": NSNull()],
        ])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(actions.lessonText(lesson.uid, .point), "Second")
        XCTAssertEqual(actions.lessonText(q.uid, .question), "New words")
        XCTAssertEqual(actions.lessonText(q.uid, .leader), "A note")
        XCTAssertEqual(actions.lessonWritings(q.uid, .question).count, 2, "the old words stay")
        // The old head is stale now.
        report = execute([["op": "lessonQuestion", "action": "edit", "question": q.uid, "text": "Stale", "base": questionHead.uid]])
        XCTAssertTrue(report.problems.joined().contains("The question changed"))
        XCTAssertEqual(actions.lessonText(q.uid, .question), "New words")
    }

    func testMovesKindsRemoveRestoreAndTrashButNoDeleteForGood() throws {
        let lesson = try actions.makeLesson(passage: LessonPassage(book: "Example", chapter: 1, start: 1, end: 4), library: library)
        let a = try actions.addLessonQuestion(to: lesson, kind: .observation, text: "A")
        let b = try actions.addLessonQuestion(to: lesson, kind: .observation, text: "B")
        var report = execute([
            ["op": "lessonQuestion", "action": "move", "question": b.uid, "direction": "up"],
            ["op": "lessonQuestion", "action": "kind", "question": a.uid, "kind": "application"],
            ["op": "lessonQuestion", "action": "tell", "question": a.uid, "tell": true],
            ["op": "lessonQuestion", "action": "remove", "question": b.uid],
        ])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(actions.lessonQuestionStates(lesson.uid).map(\.text), ["A"])
        XCTAssertEqual(actions.lessonQuestion(a.uid)?.lessonKind, .application)
        XCTAssertNotNil(actions.lessonQuestion(b.uid)?.removedAt)
        report = execute([
            ["op": "lessonQuestion", "action": "restore", "question": b.uid],
            ["op": "lesson", "action": "trash", "lesson": lesson.uid],
        ])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertNotNil(actions.lesson(lesson.uid)?.deletedAt)
        XCTAssertNil(actions.lessonQuestion(b.uid)?.removedAt)
        // A trashed lesson takes no changes until it's restored.
        report = execute([["op": "lessonQuestion", "lesson": lesson.uid, "text": "Refused"]])
        XCTAssertFalse(report.problems.isEmpty)
        report = execute([["op": "lesson", "action": "restore", "lesson": lesson.uid], ["op": "lessonQuestion", "lesson": lesson.uid, "text": "C"]])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(actions.lessonQuestionStates(lesson.uid).count, 3)
        for action in ["delete", "purge", "erase"] {
            XCTAssertFalse(execute([["op": "lesson", "action": action, "lesson": lesson.uid]]).problems.isEmpty)
            XCTAssertFalse(execute([["op": "lessonQuestion", "action": action, "question": a.uid]]).problems.isEmpty)
        }
        XCTAssertEqual(actions.fetch(LessonQuestion.self).count, 3)
        XCTAssertFalse(execute([["op": "lessonQuestion", "lesson": lesson.uid, "verse": "9"]]).problems.isEmpty, "a verse outside the passage")
        XCTAssertFalse(execute([["op": "lesson", "passage": "Example 1:1", "colour": "red"]]).problems.isEmpty, "an unknown field")
    }

    func testSeedFromASermonAndOpenGroupLessons() throws {
        let sermon = try actions.startSermon(title: "Made-up sermon", heldOn: "2026-11-22",
                                             passage: PassageRef(book: "Example", chapter: 1, verse: 1, endChapter: nil, endVerse: 2))
        try actions.addPage(to: sermon, body: "The point", kind: "point")
        let report = execute([
            ["op": "lesson", "action": "seed", "sermon": sermon.uid, "as": "l"],
            ["op": "lesson", "action": "edit", "lesson": "@l", "passage": "Example 1:1-4"],
            ["op": "open", "view": "lessons"],
        ])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let lesson = try XCTUnwrap(actions.lessons().first)
        XCTAssertEqual(lesson.sermonUID, sermon.uid)
        XCTAssertEqual(lesson.passage.label, "Example 1:1–4")
        XCTAssertEqual(actions.lessonText(lesson.uid, .point), "The point")
        XCTAssertTrue(model.tiles.allTabs.contains(TabPage.lessons.id))
    }
}
