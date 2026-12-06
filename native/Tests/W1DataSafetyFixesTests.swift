import SwiftData
import XCTest

// Tests for the w1-wave data-safety review fixes (f71e5c0e). Synthetic text only: the made-up
// "Example" book of ModelTests (exampleSource) and BookPageTests (BookPageFixture), never Scripture.

private func freshStore() throws -> ModelContainer {
    try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
}

private func count<T: PersistentModel>(_ type: T.Type, _ context: ModelContext) throws -> Int {
    try context.fetchCount(FetchDescriptor<T>())
}

/// MUST-1 and the reviewer's round-trip gap: a verified fresh restore is one transaction, and it
/// carries lessons, book outlines, marked words and topic study summaries and headings together.
@MainActor
final class W1VerifiedRestoreTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var chapter: Library.Chapter!

    override func setUp() async throws {
        (container, library, model) = try lessonFixture("w1-verified-restore")
        chapter = try XCTUnwrap(library.chapter("Example", 1))
    }

    /// MUST-1: BookOutlineArchive.importRows saved mid-restore (`if added > 0 { try? context.save() }`),
    /// committing the notes and highlights imported before it, so a later failure's rollback left
    /// them in the "fresh" study. Now nothing is kept when the restore is refused.
    func testARefusedVerifiedRestoreWithBookOutlineRowsLeavesNothing() throws {
        _ = try actions.newNote(try StudyActions.anchor(in: chapter, start: 2, end: 2), body: "A made-up note")
        try actions.highlight(try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 6, endOffset: 12), color: "gold")
        try actions.titleParagraph(book: "Example", at: .init(chapter: 1, verse: 1), title: "Made-up opening", basedOn: nil)
        try actions.keyVerse(book: "Example", from: .init(chapter: 1, verse: 2), to: .init(chapter: 1, verse: 2), add: true)
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(container.mainContext)) as? [String: Any])
        XCTAssertEqual((archive["notes"] as? [Any])?.count, 1)
        XCTAssertEqual((archive["highlights"] as? [Any])?.count, 1)
        XCTAssertEqual((archive["book_outline"] as? [Any])?.count, 2)

        // The archive as it is restores (so the zero counts below are the rollback, not a missed import).
        let good = try freshStore()
        _ = try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: good.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertEqual(try count(Note.self, good.mainContext), 1)
        XCTAssertEqual(try count(Mark.self, good.mainContext), 1)
        XCTAssertEqual(try count(BookOutlineEntry.self, good.mainContext), 2)

        // One bad row in a section imported after book_outline: a saved filter whose definition isn't
        // JSON is passed over by the import, so the verify step refuses the restore.
        var filters = archive["saved_filters"] as? [[String: Any]] ?? []
        filters.append(["id": "bad-filter", "name": "Made-up filter", "definition": "not json",
                        "created_at": "2026-11-28T00:00:00.000Z", "updated_at": "2026-11-28T00:00:00.000Z"])
        archive["saved_filters"] = filters
        let fresh = try freshStore()
        XCTAssertThrowsError(try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: fresh.mainContext, library: library,
                                               mode: .verifiedFreshRestore)) { error in
            XCTAssertTrue(error.localizedDescription.contains("saved_filters"), error.localizedDescription)
        }
        XCTAssertFalse(fresh.mainContext.hasChanges)
        XCTAssertEqual(try count(Note.self, fresh.mainContext), 0, "rolled back: no note kept")
        XCTAssertEqual(try count(Mark.self, fresh.mainContext), 0, "rolled back: no highlight kept")
        XCTAssertEqual(try count(BookOutlineEntry.self, fresh.mainContext), 0, "rolled back: no outline version kept")
        XCTAssertEqual(try count(NoteRevision.self, fresh.mainContext), 0)
        XCTAssertEqual(try count(SavedFilter.self, fresh.mainContext), 0)
        XCTAssertTrue(try WebImport.freshRestoreIsEmpty(fresh.mainContext), "still fresh, so the restore can be tried again")
    }

    /// The reviewer: no verified fresh restore covered lessons, book_outline, marked_words and a topic
    /// study's summary and headings together. Export a study holding each; restore it fresh; equal.
    func testAVerifiedRestoreRoundTripsLessonsOutlinesMarkedWordsAndTopicStudies() throws {
        let lesson = try actions.makeLesson(passage: LessonPassage(book: "Example", chapter: 1, start: 1, end: 4), title: "Made-up title",
                                            point: "Made-up point", library: library)
        let question = try actions.addLessonQuestion(to: lesson, kind: .application, text: "A made-up question", verse: (1, 2), tell: true)
        let first = try XCTUnwrap(actions.lessonHeads(question.uid, .question).first)
        try actions.writeLesson(question.uid, .question, text: "The question, second words", base: first.uid)

        let opening = try actions.titleParagraph(book: "Example", at: .init(chapter: 1, verse: 1), title: "Made-up opening", basedOn: nil)
        try actions.titleParagraph(book: "Example", at: .init(chapter: 1, verse: 1), title: "Made-up opening, again", basedOn: opening.uid)
        try actions.setPurpose(book: "Example", text: "A made-up purpose", basedOn: nil)
        try actions.keyVerse(book: "Example", from: .init(chapter: 1, verse: 2), to: .init(chapter: 1, verse: 4), add: true)

        let word = try actions.saveMarkedWord(KeyWordTarget(book: "Example", word: "grace", strong: nil, match: .english),
                                              look: KeyWordLook(color: "green", style: "fill", meaningUID: nil))

        func passage(_ v: Int) -> StudyItem {
            StudyItem(kind: "passage", locator: ["book": "Example", "chapter": 1, "start": v, "end": v], snapshot: [:], addedAt: "")
        }
        let study = try actions.createStudy(title: "Made-up study", query: "grace", introduction: "Made-up introduction",
                                            items: [passage(1), passage(2), passage(4)], library: library)
        try actions.updateStudy(study, expectedSummary: "", summary: "A made-up summary", library: library)
        let items = TopicStudies.items(study)
        let sin = try actions.addHeading(to: study, title: "First heading")
        let grace = try actions.addHeading(to: study, title: "Second heading")
        try actions.group(study, keys: [items[0].key], under: sin)
        try actions.group(study, keys: [items[1].key, items[2].key], under: grace)
        let removed = try actions.addHeading(to: study, title: "Removed heading")
        try actions.removeHeading(removed)
        try container.mainContext.save()

        let data = try StudyExport.data(container.mainContext)
        let fresh = try freshStore()
        _ = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let a = container.mainContext, b = fresh.mainContext

        // Counts equal, kind by kind.
        XCTAssertEqual(try count(Lesson.self, b), try count(Lesson.self, a))
        XCTAssertEqual(try count(LessonQuestion.self, b), try count(LessonQuestion.self, a))
        XCTAssertEqual(try count(LessonWriting.self, b), try count(LessonWriting.self, a))
        XCTAssertGreaterThanOrEqual(try count(LessonWriting.self, a), 4, "title, point and two versions of the question")
        XCTAssertEqual(try count(BookOutlineEntry.self, b), try count(BookOutlineEntry.self, a))
        XCTAssertEqual(try count(BookOutlineEntry.self, a), 4)
        XCTAssertEqual(try count(MarkedWord.self, b), 1)
        XCTAssertEqual(try count(TopicStudy.self, b), 1)
        XCTAssertEqual(try count(TopicStudyHeading.self, b), 3)

        // The sections as exported again are the same, field for field. Rows are compared in id order:
        // two rows made in the same millisecond can export in either order once a restore has kept
        // their times to the millisecond.
        func byID(_ value: Any) -> Any {
            if let rows = value as? [[String: Any]], rows.allSatisfy({ $0["id"] is String }) {
                return rows.sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }.map { byID($0) }
            }
            if let rows = value as? [Any] { return rows.map(byID) }
            if let row = value as? [String: Any] { return row.mapValues(byID) }
            return value
        }
        func sections(_ context: ModelContext) throws -> [String: String] {
            let archive = try StudyExport.build(context)
            var out: [String: String] = [:]
            for key in ["lessons", "book_outline", MarkedWordsArchive.key, "topic_studies"] {
                let value = byID(try XCTUnwrap(archive[key], "\(key) is in the archive"))
                out[key] = String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
            }
            return out
        }
        XCTAssertEqual(try sections(b), try sections(a))

        // And the key fields read back through the app's own reads.
        let back = StudyActions(context: b)
        XCTAssertEqual(back.lessonHeads(question.uid, .question).map(\.text), ["The question, second words"])
        XCTAssertEqual(back.lessonQuestion(question.uid)?.tell, true)
        XCTAssertEqual(back.lesson(lesson.uid)?.endVerse, 4)
        let outline = BookOutline.resolve(back.outlineVersions(book: "Example"))
        XCTAssertEqual(outline[BookOutline.paragraphID("Example", .init(chapter: 1, verse: 1))]?.text, "Made-up opening, again")
        XCTAssertEqual(Set(back.outlineVersions(book: "Example").map(\.uid)), Set(actions.outlineVersions(book: "Example").map(\.uid)))
        let words = try b.fetch(FetchDescriptor<MarkedWord>())
        XCTAssertEqual(words.map(\.uid), [word.uid])
        XCTAssertEqual(words.map(\.word), ["grace"])
        XCTAssertEqual(words.map(\.color), ["green"])
        let restoredStudy = try XCTUnwrap(try b.fetch(FetchDescriptor<TopicStudy>()).first)
        XCTAssertEqual(restoredStudy.uid, study.uid)
        XCTAssertEqual(restoredStudy.summary, "A made-up summary")
        let headings = back.studyHeadings(study.uid)
        XCTAssertEqual(Set(headings.map(\.title)), ["First heading", "Second heading", "Removed heading"])
        XCTAssertEqual(headings.first { $0.uid == sin.uid }.map { TopicStudies.keys($0.itemKeysJSON) }, [items[0].key])
        XCTAssertEqual(headings.first { $0.uid == grace.uid }.map { TopicStudies.keys($0.itemKeysJSON) }, [items[1].key, items[2].key])
        XCTAssertNotNil(headings.first { $0.uid == removed.uid }?.removedAt, "a removed heading stays removed, and kept")
    }
}

/// SHOULD-1: over an outline item he has saved, Claude's bookOutline op needs the version it read
/// (`base`); with the right base it goes; a split and a title on it in one call needs none.
@MainActor
final class W1BookOutlineBaseTests: XCTestCase {
    private var container: ModelContainer!
    private var model: AppModel!

    override func setUp() async throws {
        container = try BookPageFixture.container()
        model = AppModel(library: try BookPageFixture.library([10, 12, 8]), context: container.mainContext,
                         defaults: UserDefaults(suiteName: "W1BookOutlineBase-\(UUID().uuidString)")!, keepsArchive: false)
        model.refreshLibrary()
    }

    private func run(_ ops: [[String: Any]]) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "w1-base-\(UUID().uuidString.prefix(6))", "model": "claude-opus-5-5", "request": "outline base test",
                       "ops": ops], name: "w1-base", model: model)
    }

    private func refusedForBase(_ r: ClaudeOps.Report, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(r.problems.isEmpty, "refused without base", file: file, line: line)
        XCTAssertTrue(r.problems.joined().contains("give its version as “base”"), "\(r.problems)", file: file, line: line)
        XCTAssertFalse(r.outcomes.contains { $0.status == "did" }, file: file, line: line)
    }

    private var rows: Int { (try? container.mainContext.fetchCount(FetchDescriptor<BookOutlineEntry>())) ?? -1 }
    private var outline: BookOutline.Built { model.bookOutline("Example") }

    func testTitleOverHisParagraphNeedsBase() throws {
        let his = try model.actions.titleParagraph(book: "Example", at: .init(chapter: 1, verse: 1), title: "His title", basedOn: nil)
        let before = rows
        refusedForBase(run([["op": "bookOutline", "action": "title", "book": "Example", "chapter": 1, "verse": 1, "title": "Claude's"]]))
        XCTAssertEqual(outline.paragraphs[0].shown, "His title")
        XCTAssertEqual(rows, before)
        let r = run([["op": "bookOutline", "action": "title", "book": "Example", "chapter": 1, "verse": 1, "title": "Claude's", "base": his.uid]])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(r.outcomes.map(\.status), ["did"])
        XCTAssertEqual(outline.paragraphs[0].shown, "Claude's")
        // A paragraph nobody has saved (NASB95's heading, or none) takes a title without base.
        XCTAssertNil(outline.paragraph(at: .init(chapter: 2, verse: 4)))
    }

    func testPurposeOverHisNeedsBase() throws {
        let his = try model.actions.setPurpose(book: "Example", text: "His purpose", basedOn: nil)
        refusedForBase(run([["op": "bookOutline", "action": "purpose", "book": "Example", "text": "Claude's purpose"]]))
        XCTAssertEqual(outline.purpose, "His purpose")
        let r = run([["op": "bookOutline", "action": "purpose", "book": "Example", "text": "Claude's purpose", "base": his.uid]])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(outline.purpose, "Claude's purpose")
    }

    func testJoinOverHisSplitNeedsBase() throws {
        try model.actions.splitParagraph(book: "Example", at: .init(chapter: 2, verse: 4), title: "His paragraph")
        let version = try XCTUnwrap(outline.paragraph(at: .init(chapter: 2, verse: 4)).flatMap { outline.paragraphs[$0].version })
        refusedForBase(run([["op": "bookOutline", "action": "join", "book": "Example", "chapter": 2, "verse": 4]]))
        XCTAssertNotNil(outline.paragraph(at: .init(chapter: 2, verse: 4)), "still his paragraph")
        let r = run([["op": "bookOutline", "action": "join", "book": "Example", "chapter": 2, "verse": 4, "base": version]])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertNil(outline.paragraph(at: .init(chapter: 2, verse: 4)))
    }

    func testDivisionTitleAndUngroupOverHisNeedBase() throws {
        try model.actions.splitParagraph(book: "Example", at: .init(chapter: 2, verse: 4))
        let now = outline
        try model.actions.groupDivision(book: "Example", outline: now, from: 0, through: 1, title: "His division")
        let division = try XCTUnwrap(outline.divisions.first)
        refusedForBase(run([["op": "bookOutline", "action": "title", "book": "Example", "division": "His division", "title": "Claude's division"]]))
        refusedForBase(run([["op": "bookOutline", "action": "ungroup", "book": "Example", "division": "His division"]]))
        XCTAssertEqual(outline.divisions.map(\.title), ["His division"])
        var r = run([["op": "bookOutline", "action": "title", "book": "Example", "division": "His division", "title": "Claude's division",
                      "base": division.version]])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(outline.divisions.map(\.title), ["Claude's division"])
        let renamed = try XCTUnwrap(outline.divisions.first)
        // The old version is stale now.
        XCTAssertTrue(run([["op": "bookOutline", "action": "ungroup", "book": "Example", "division": renamed.entryID, "base": division.version]])
            .problems.joined().contains("changed since it was read"))
        r = run([["op": "bookOutline", "action": "ungroup", "book": "Example", "division": renamed.entryID, "base": renamed.version]])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertTrue(outline.divisions.isEmpty)
    }

    func testASplitThenATitleInOneCallNeedsNoBase() throws {
        let r = run([
            ["op": "bookOutline", "action": "split", "book": "Example", "chapter": 3, "verse": 2],
            ["op": "bookOutline", "action": "title", "book": "Example", "chapter": 3, "verse": 2, "title": "Titled in the same call"],
        ])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(r.outcomes.map(\.status), ["did", "did"])
        XCTAssertEqual(outline.paragraph(at: .init(chapter: 3, verse: 2)).map { outline.paragraphs[$0].shown }, "Titled in the same call")
    }
}

/// The daily backup runs for a study holding only one of the new kinds (Backups.hasStudy).
@MainActor
final class W1BackupsHasStudyTests: XCTestCase {
    func testAnEmptyStudyHasNothingToBackUp() throws {
        let store = try freshStore()  // kept: a context whose container is freed crashes
        XCTAssertFalse(Backups.hasStudy(store.mainContext))
    }

    func testOnlyALessonsWritingIsAStudy() throws {
        let store = try freshStore()
        store.mainContext.insert(LessonWriting(ownerUID: "lesson-1", field: .point, parentUID: nil, text: "Made-up point", madeBy: "", device: "Mac"))
        try store.mainContext.save()
        XCTAssertEqual(try count(Lesson.self, store.mainContext), 0)
        XCTAssertTrue(Backups.hasStudy(store.mainContext))
    }

    func testOnlyABookOutlineEntryIsAStudy() throws {
        let store = try freshStore()
        try StudyActions(context: store.mainContext).titleParagraph(book: "Example", at: .init(chapter: 1, verse: 1), title: "Made-up", basedOn: nil)
        XCTAssertEqual(try count(BookOutlineEntry.self, store.mainContext), 1)
        XCTAssertTrue(Backups.hasStudy(store.mainContext))
    }

    func testOnlyAMarkedWordIsAStudy() throws {
        let store = try freshStore()
        store.mainContext.insert(MarkedWord(book: "Example", word: "grace", strong: "", original: "", match: .english,
                                            look: KeyWordLook(color: "gold", style: "fill", meaningUID: nil)))
        try store.mainContext.save()
        XCTAssertTrue(Backups.hasStudy(store.mainContext))
    }
}
