import SwiftData
import XCTest

/// Group lessons in the archive and the schema (lane w1-lesson): export then import is the identity,
/// tombstones and both versions included; the section is versioned and kept out of notes; a study
/// from before group lessons opens with them, copied to Backups first, everything kept.
@MainActor final class LessonArchiveTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws { (container, library, model) = try lessonFixture("lesson-archive") }

    func rows(_ context: ModelContext) throws -> [String] {
        let section = try Lessons.exportRows(context)
        let data = try JSONSerialization.data(withJSONObject: section, options: [.sortedKeys])
        return [String(decoding: data, as: UTF8.self)]
    }

    func testExportThenImportIsTheIdentity() throws {
        let lesson = try actions.makeLesson(passage: LessonPassage(book: "Example", chapter: 1, start: 1, end: 4), title: "T", point: "P", library: library)
        let q = try actions.addLessonQuestion(to: lesson, kind: .application, text: "Q", verse: (1, 2), tell: true, leader: "L", madeBy: "claude:m")
        let gone = try actions.addLessonQuestion(to: lesson, kind: .observation, text: "Removed one")
        try actions.removeLessonQuestion(gone)
        let start = try XCTUnwrap(actions.lessonHeads(q.uid, .question).first)
        try actions.writeLesson(q.uid, .question, text: "Q two", base: start.uid)
        let other = LessonWriting(ownerUID: q.uid, field: .question, parentUID: start.uid, text: "Q other", madeBy: "", device: "iPad")
        container.mainContext.insert(other); try container.mainContext.save()
        try actions.setLessonPrinting(lesson, mainPoint: true)
        let trashed = try actions.makeLesson(passage: LessonPassage(book: "Example", chapter: 2), library: library)
        try actions.trashLesson(trashed)

        let section = try Lessons.exportRows(container.mainContext)
        XCTAssertEqual(section["version"] as? Int, 1)
        XCTAssertEqual((section["lessons"] as? [Any])?.count, 2)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let added = try Lessons.importRows(section, context: fresh.mainContext)
        try fresh.mainContext.save()
        XCTAssertGreaterThan(added, 0)
        XCTAssertEqual(try rows(fresh.mainContext), try rows(container.mainContext))
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(restored.lessonHeads(q.uid, .question).count, 2)
        XCTAssertNotNil(restored.lesson(trashed.uid)?.deletedAt)
        XCTAssertEqual(restored.lessonQuestions(lesson.uid, removed: true).map(\.uid), [gone.uid])
        XCTAssertEqual(restored.lessonQuestion(q.uid)?.madeBy, "claude:m")
        // Importing again adds nothing and replaces nothing.
        XCTAssertEqual(try Lessons.importRows(section, context: fresh.mainContext), 0)
        // A settled version keeps what it settled.
        try restored.keepLessonVersion(q.uid, .question, keep: other.uid)
        try fresh.mainContext.save()
        let again = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try Lessons.importRows(try Lessons.exportRows(fresh.mainContext), context: again.mainContext)
        XCTAssertEqual(StudyActions(context: again.mainContext).lessonHeads(q.uid, .question).map(\.text), ["Q other"])
    }

    /// Review: a verified restore takes an archive holding group lessons (it refused the section).
    func testAVerifiedRestoreTakesTheLessonsSection() throws {
        let lesson = try actions.makeLesson(passage: LessonPassage(book: "Example", chapter: 1, start: 1, end: 2), point: "Point words", library: library)
        try actions.addLessonQuestion(to: lesson, kind: .observation, text: "Question words")
        let data = try JSONSerialization.data(withJSONObject: try StudyExport.build(container.mainContext))
        XCTAssertNoThrow(try WebImport.validateRestoreSections(data))
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let preview = try WebImport.preview(data, context: fresh.mainContext)
        XCTAssertNotNil(preview)
    }

    func testTheArchiveCarriesLessonsInTheirOwnSectionNeverInNotes() throws {
        let lesson = try actions.makeLesson(passage: LessonPassage(book: "Example", chapter: 1, start: 1, end: 2), point: "Point words", library: library)
        try actions.addLessonQuestion(to: lesson, kind: .observation, text: "Question words")
        let archive = try StudyExport.build(container.mainContext)
        XCTAssertNotNil(archive["lessons"] as? [String: Any])
        XCTAssertTrue((archive["notes"] as? [Any] ?? []).isEmpty, "a group lesson is never a note")
        XCTAssertTrue((archive["highlights"] as? [Any] ?? []).isEmpty)
        XCTAssertThrowsError(try Lessons.importRows(["version": 2, "lessons": [], "questions": [], "writing": []], context: container.mainContext))
    }

    func testAStudyFromBeforeGroupLessonsOpensWithThem() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-lesson-migrate-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        let new: Set<ObjectIdentifier> = [ObjectIdentifier(Lesson.self), ObjectIdentifier(LessonQuestion.self), ObjectIdentifier(LessonWriting.self)]
        let before = Schema(StudySchema.models.filter { !new.contains(ObjectIdentifier($0)) })
        XCTAssertEqual(before.entities.count + 3, Schema(StudySchema.models).entities.count)
        let noteUID: String
        do {
            let old = try ModelContainer(for: before, configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
            let oldActions = StudyActions(context: old.mainContext)
            let note = try oldActions.newNote(try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1), body: "Written before lessons")
            noteUID = note.uid
            Store.recordSchema(url, schema: before)
        }
        let (opened, _, problem) = Store.makeContainer(folder: folder)
        XCTAssertNil(problem)
        let actions = StudyActions(context: opened.mainContext)
        XCTAssertEqual(actions.note(noteUID).map(actions.body), "Written before lessons")
        XCTAssertEqual(actions.fetch(Note.self).count, 1)
        XCTAssertEqual(actions.fetch(NoteRevision.self).count, 1)
        let lesson = try actions.makeLesson(passage: LessonPassage(book: "Example", chapter: 1, start: 1, end: 4))
        try actions.addLessonQuestion(to: lesson, kind: .observation, text: "After the update")
        XCTAssertEqual(actions.lessonQuestionStates(lesson.uid).map(\.text), ["After the update"])
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Backups").path).filter { $0.hasPrefix("before-schema-") }
        XCTAssertEqual(copies.count, 1)
        XCTAssertTrue(try String(contentsOf: Store.schemaFile(url), encoding: .utf8).contains("LessonWriting"))
        let names = Set(Schema(StudySchema.models).entities.map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["Lesson", "LessonQuestion", "LessonWriting"]))
        for entity in Schema(StudySchema.models).entities where entity.name.hasPrefix("Lesson") {
            XCTAssertTrue(entity.relationships.isEmpty)
            for attribute in entity.attributes {
                XCTAssertTrue(attribute.isOptional || attribute.defaultValue != nil, "\(entity.name).\(attribute.name) has no default")
            }
        }
    }
}
