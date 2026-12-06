import SQLite3
import SwiftData
import XCTest

/// My words (lane my-words, W2-07; MyWords.swift): keep, remove, restore, two copies of one word read as
/// one, the archive's one row per word with newer-wins import, review on the verses' SM-2 rule, due
/// words in Memory's count, and Claude's four ops. Made-up words only.
@MainActor
final class MyWordsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var folder: URL!
    let today = "2026-10-29"
    let at = WordAt(book: "Example", chapter: 1, verse: 2, position: 3)

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-mywords-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "wordstudy.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, language TEXT, original TEXT,
              translit TEXT, gloss TEXT, strong TEXT, grammar TEXT);
            CREATE TABLE lexicon(strong TEXT PRIMARY KEY, lemma TEXT, translit TEXT, morph TEXT, gloss TEXT, definition TEXT);
            INSERT INTO words VALUES('Example',1,2,3,'G','ἀγάπη','agapē','love','G0026','N-NSF');
            INSERT INTO lexicon VALUES('G0026','ἀγάπη','agapē','G:N-F','love','love, made-up definition');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private var actions: StudyActions { StudyActions(context: container.mainContext, device: "Mac") }

    private func model() -> AppModel {
        let defaults = UserDefaults(suiteName: "MyWordsTests-\(UUID().uuidString)")!
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             reference: ReferenceData(folder: folder))
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testKeepRemoveRestoreAndKeepingARemovedWordBringsItBack() throws {
        let kept = try actions.keepWord(strong: "g26", lemma: "ἀγάπη", at: at)
        XCTAssertEqual(kept.uid, "word/G0026")
        XCTAssertEqual(kept.strong, "G0026", "g26 is normalised")
        XCTAssertEqual(kept.at, at)
        XCTAssertFalse(kept.reviewing, "Review is off until he turns it on")
        try actions.removeWord("G26")
        XCTAssertTrue(actions.studiedWord("G0026")?.removed == true)
        XCTAssertEqual(actions.fetch(StudiedWord.self).count, 1, "Removing keeps the row")
        try actions.restoreWord("G0026")
        XCTAssertFalse(actions.studiedWord("G0026")?.removed ?? true)
        try actions.removeWord("G0026")
        try actions.keepWord(strong: "G0026", lemma: "ἀγάπη", at: at)
        XCTAssertFalse(actions.studiedWord("G0026")?.removed ?? true, "Keep brings a removed word back")
        XCTAssertEqual(actions.fetch(StudiedWord.self).count, 1, "…rather than a second row")
        XCTAssertThrowsError(try actions.keepWord(strong: "love", lemma: "x", at: at))
    }

    func testTwoCopiesOfOneWordReadAsOneAndEveryWriteGoesToBoth() throws {
        let context = container.mainContext
        let early = StudiedWord(strong: "G0026", lemma: "ἀγάπη", at: at, now: Date(timeIntervalSince1970: 1_000))
        let late = StudiedWord(strong: "G0026", lemma: "ἀγάπη", at: WordAt(book: "Example", chapter: 1, verse: 5), now: Date(timeIntervalSince1970: 2_000))
        context.insert(early); context.insert(late)
        try context.save()
        XCTAssertEqual(actions.studiedWords().count, 1)
        XCTAssertEqual(actions.studiedWord("G0026")?.at.verse, 2, "The place comes from the earliest copy")
        try actions.reviewWord("G0026", on: true, today: today)
        try actions.gradeWord("G0026", "good", today: today)
        XCTAssertEqual(Set(actions.fetch(StudiedWord.self).map(\.reps)), [1], "A grade goes to every copy")
        XCTAssertEqual(Set(actions.fetch(StudiedWord.self).map(\.reviewing)), [true])
    }

    func testGradesInOneCopyAndTheSwitchInAnotherBothSurviveTheMerge() throws {
        let context = container.mainContext
        let graded = StudiedWord(strong: "G0026", lemma: "ἀγάπη", at: at, now: Date(timeIntervalSince1970: 1_000))
        graded.reviewing = true; graded.reps = 4; graded.intervalDays = 20; graded.dueOn = "2026-11-18"
        graded.reviewedAt = Date(timeIntervalSince1970: 5_000); graded.updatedAt = Date(timeIntervalSince1970: 1_000)
        let switched = StudiedWord(strong: "G0026", lemma: "ἀγάπη", at: at, now: Date(timeIntervalSince1970: 1_500))
        switched.reviewing = false; switched.updatedAt = Date(timeIntervalSince1970: 9_000)
        context.insert(graded); context.insert(switched)
        let word = try XCTUnwrap(MyWords.merge([graded, switched]))
        XCTAssertEqual(word.reps, 4, "Review progress from the newest grade")
        XCTAssertEqual(word.intervalDays, 20)
        XCTAssertFalse(word.reviewing, "The switch from the newest change")
    }

    func testReviewUsesTheVersesSM2RuleAndDueWordsCountInMemory() throws {
        let model = model()
        try model.actions.keepWord(strong: "G0026", lemma: "ἀγάπη", at: at)
        XCTAssertEqual(model.wordsDue.count, 0, "Not reviewed until he turns it on")
        try model.actions.reviewWord("G0026", on: true, today: model.today)
        model.changed()
        XCTAssertEqual(model.wordsDue.count, 1, "First review today")
        XCTAssertEqual(model.memoryDueCount, model.memoryDue.count + 1)
        try model.actions.gradeWord("G0026", "good", today: model.today)
        let word = try XCTUnwrap(model.actions.studiedWord("G0026"))
        let expected = Daily.sm2(grade: Daily.grades["good"]!, reps: 0, interval: 0, ease: 2.5, lapses: 0)
        XCTAssertEqual(word.reps, expected.reps)
        XCTAssertEqual(word.intervalDays, expected.interval)
        XCTAssertEqual(word.dueOn, Day.adding(expected.interval, to: model.today))
        model.changed()
        XCTAssertEqual(model.wordsDue.count, 0)
        let session = MemoryPractice.session([], words: [MyWords.Word(uid: "word/G0026", strong: "G0026", lemma: "ἀγάπη", at: at, createdAt: .now,
                                                                       updatedAt: .now, removedAt: nil, reviewing: true, reviewedAt: nil, dueOn: today,
                                                                       intervalDays: 0, ease: 2.5, reps: 0, lapses: 0, lastReviewedOn: nil)], today: today)
        XCTAssertEqual(session.uids, ["word/G0026"], "Due words join the due practice after the verses")
    }

    func testTheArchiveHasOneRowPerWordAndImportIsNewerWins() throws {
        let context = container.mainContext
        context.insert(StudiedWord(strong: "G0026", lemma: "ἀγάπη", at: at, now: Date(timeIntervalSince1970: 1_000)))
        context.insert(StudiedWord(strong: "G0026", lemma: "ἀγάπη", at: at, now: Date(timeIntervalSince1970: 2_000)))
        try context.save()
        let rows = MyWords.exportRows(actions.fetch(StudiedWord.self))
        XCTAssertEqual(rows.count, 1, "Two copies export as one row")
        XCTAssertEqual(rows.first?["id"] as? String, "word/G0026")

        // Into a fresh study: the word arrives; again with a removal newer here's: the removal arrives.
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try MyWords.importRows(rows, context: other.mainContext), 1)
        XCTAssertEqual(try MyWords.importRows(rows, context: other.mainContext), 0, "Nothing newer: nothing changes")
        var removed = rows[0]
        removed["removed_at"] = StudyExport.iso(Date(timeIntervalSince1970: 9_000))
        removed["updated_at"] = StudyExport.iso(Date(timeIntervalSince1970: 9_000))
        XCTAssertEqual(try MyWords.importRows([removed], context: other.mainContext), 1, "A newer removal is brought in, not skipped")
        let otherActions = StudyActions(context: other.mainContext, device: "iPad")
        XCTAssertTrue(otherActions.studiedWord("G0026")?.removed == true)
        let again = MyWords.exportRows(otherActions.fetch(StudiedWord.self))
        XCTAssertEqual(again.first?["strong"] as? String, "G0026")
    }

    func testClaudesOpsKeepRemoveRestoreAndReviewButNeverGrade() throws {
        let model = model()
        func run(_ ops: [[String: Any]]) -> ClaudeOps.Report { ClaudeOps.run(["id": "my-words", "model": "claude-opus-5-5", "request": "my words", "ops": ops], name: "my-words-\(UUID())", model: model) }
        var report = run([["op": "keepWord", "strong": "g26", "passage": "Example 1:2"]])
        XCTAssertEqual(report.problems, [])
        XCTAssertEqual(model.actions.studiedWord("G0026")?.strong, "G0026", "g26 keeps G0026")
        report = run([["op": "keepWord", "strong": "G9999", "passage": "Example 1:2"]])
        XCTAssertFalse(report.problems.isEmpty, "A number the word study doesn't have is refused")
        report = run([["op": "reviewWord", "strong": "G26", "on": true], ["op": "removeWord", "strong": "G26"]])
        XCTAssertEqual(report.problems, [])
        XCTAssertTrue(model.actions.studiedWord("G0026")?.removed == true)
        XCTAssertTrue(model.actions.studiedWord("G0026")?.reviewing == true)
        report = run([["op": "restoreWord", "strong": "G0026"]])
        XCTAssertEqual(report.problems, [])
        XCTAssertFalse(model.actions.studiedWord("G0026")?.removed ?? true)
        report = run([["op": "gradeWord", "strong": "G0026", "grade": "good"]])
        XCTAssertFalse(report.problems.isEmpty, "Claude never grades his practice")
    }

    /// Branch review: a word kept from a psalm's title (verse 0) survives export and a fresh restore.
    func testAWordKeptFromAPsalmsTitleSurvivesARestore() throws {
        try actions.keepWord(strong: "H4210", lemma: "מִזְמוֹר", at: WordAt(book: "Psalms", chapter: 3, verse: 0))
        let rows = MyWords.exportRows(actions.fetch(StudiedWord.self))
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try MyWords.importRows(rows, context: other.mainContext), 1)
        let again = MyWords.exportRows(StudyActions(context: other.mainContext).fetch(StudiedWord.self))
        XCTAssertEqual(again.first?["verse"] as? Int, 0)
        XCTAssertEqual(again.first?["id"] as? String, rows.first?["id"] as? String)
    }

    /// Branch review: review on with no due day (merged in from an ungraded copy) is due, never stuck.
    func testReviewOnWithNoDueDayIsDue() throws {
        let word = MyWords.Word(uid: "word/G0026", strong: "G0026", lemma: "ἀγάπη", at: at, createdAt: .now, updatedAt: .now, removedAt: nil,
                                reviewing: true, reviewedAt: nil, dueOn: "", intervalDays: 0, ease: 2.5, reps: 0, lapses: 0, lastReviewedOn: nil)
        XCTAssertTrue(MyWords.isDue(word, today: today))
        var off = word; off.reviewing = false
        XCTAssertFalse(MyWords.isDue(off, today: today))
    }
}
