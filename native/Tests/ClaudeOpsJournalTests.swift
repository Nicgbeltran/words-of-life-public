import SwiftData
import XCTest

/// Claude's ops and the journal (lane journal; Model/ClaudeOps+Journal.swift, docs/claude-ops.md ›
/// Journal). A journal day is a sermon's record whose uid is `journal-<day>`, and it is never a sermon
/// to the ops: every op that names a sermon refuses one and changes nothing. The journal's own ops
/// name a day: `open` with `journal`, `journalCite`, `journalUncite`, `trashJournalDay`,
/// `restoreJournalDay`, `exportHandwriting` with `journal`. Synthetic text only (ModelTests'
/// exampleSource); nothing is exported to a file here.
@MainActor
final class ClaudeOpsJournalTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    /// A day long past, so it is never "after today's".
    let past = "2026-11-20"

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-journal-ops-\(UUID().uuidString)"))
        model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    func run(_ ops: [[String: Any]], dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "journal-test", "model": "synthetic-model", "request": "work in my journal", "dryRun": dryRun, "ops": ops],
                      name: "journal-test", model: model)
    }

    func uid(_ day: String) throws -> String { try XCTUnwrap(JournalDays.uid(day)) }

    func verse(_ number: Int) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: number, end: number)
    }

    /// Everything a sermon op could change on a day or make beside it, as lines to compare.
    func state(_ record: SermonSession) -> [String] {
        ["title: " + record.title, "speaker: " + record.speaker, "day: " + (record.heldOn ?? "none"),
         "main passage: " + (record.mainPassage?.formatted ?? "none"), "reads: " + record.speakerReads,
         record.deletedAt == nil ? "live" : "in Trash", record.startedAt == nil ? "not begun" : "begun",
         "cited: " + actions.passages(of: record).map(\.label).joined(separator: ", "),
         "taken off: " + actions.passages(of: record, removed: true).map(\.label).joined(separator: ", "),
         "items: \(actions.items(in: record).count)", "pieces: \(actions.sermonPieces(record.uid).count)",
         "recording: \(actions.recording(of: record, includingRemoved: true) == nil ? "none" : "kept")",
         "records: \(actions.fetch(SermonSession.self).count)", "entries: \(actions.fetch(SermonEntry.self).count)",
         "notes: \(actions.fetch(Note.self).count)", "outlines: \(actions.fetch(SermonAttachment.self).count)",
         "attachments: \(actions.fetch(NoteAttachment.self).count)", "lessons: \(actions.fetch(Lesson.self).count)",
         "studies: \(actions.fetch(StudyRun.self).count)"]
    }

    // MARK: A journal day is never a sermon

    func testEveryOpThatNamesASermonRefusesAJournalDayAndChangesNothing() throws {
        let record = try actions.ensureJournalDay(past), day = record.uid
        let note = try actions.newNote(try verse(2), body: "Synthetic note")
        let before = state(record)
        let ops: [(String, [String: Any])] = [
            ("sermon: its head", ["op": "sermon", "sermon": day, "title": "Named", "speaker": "Someone", "date": past, "speakerReads": "ESV"]),
            ("sermon: a main passage", ["op": "sermon", "sermon": day, "passage": "Example 1:2"]),
            ("sermon: passages", ["op": "sermon", "sermon": day, "passages": ["Example 1:2", "Example 1:4"]]),
            ("sermon: its start", ["op": "sermon", "sermon": day, "startedAt": "2026-11-20T09:00:00Z"]),
            ("sermon: drop", ["op": "sermon", "sermon": day, "drop": "Example 1:2"]),
            ("sermon: removeDrop", ["op": "sermon", "sermon": day, "removeDrop": "a-drop"]),
            ("sermon: restoreDrop", ["op": "sermon", "sermon": day, "restoreDrop": "a-removal"]),
            ("trashSermon", ["op": "trashSermon", "sermon": day]),
            ("restoreSermon", ["op": "restoreSermon", "sermon": day]),
            ("cite", ["op": "cite", "sermon": day, "passage": "Example 1:2"]),
            ("uncite", ["op": "uncite", "sermon": day, "passage": "Example 1:2"]),
            ("moveCitation", ["op": "moveCitation", "sermon": day, "passage": "Example 1:2", "to": 1]),
            ("putInSermon", ["op": "putInSermon", "sermon": day, "note": note.uid]),
            ("takeOutOfSermon", ["op": "takeOutOfSermon", "sermon": day, "note": note.uid]),
            ("addNote: a page of it", ["op": "addNote", "sermon": day, "body": "A page"]),
            ("addNote: a note in it", ["op": "addNote", "sermon": day, "passage": "Example 1:4", "body": "On these words"]),
            ("attach", ["op": "attach", "note": note.uid, "sermon": day]),
            ("sermonRecording", ["op": "sermonRecording", "sermon": day, "action": "set", "kind": "audio", "link": "https://example.com/synthetic.mp3"]),
            ("outline", ["op": "outline", "sermon": day, "text": "1. A made-up point"]),
            ("open", ["op": "open", "sermon": day]),
            ("open: its box", ["op": "open", "sermon": day, "scroll": true]),
            ("exportHandwriting", ["op": "exportHandwriting", "sermon": day]),
            ("lesson: seed", ["op": "lesson", "action": "seed", "sermon": day]),
            ("studyRun", ["op": "studyRun", "method": "builtin:one-word", "sermon": day]),
        ]
        for (what, op) in ops {
            for dry in [true, false] {
                let report = run([op], dryRun: dry)
                XCTAssertEqual(report.problems.count, 1, "\(what): \(report.outcomes.map(\.detail))")
                XCTAssertTrue(report.problems.first?.contains("That is a journal day; use the journal ops") == true, "\(what): \(report.problems)")
                XCTAssertFalse(report.ran, what)
            }
            XCTAssertEqual(state(record), before, what)
            XCTAssertNil(model.drawing, "\(what): no box opened")
            XCTAssertNil(model.sermonUID, "\(what): the day is never the sermon he's in")
        }
        // One refused op stops the whole file: the sound op before it doesn't run either.
        let mixed = run([["op": "addNote", "passage": "Example 1:4", "body": "Would be new"], ["op": "cite", "sermon": day, "passage": "Example 1:2"]])
        XCTAssertFalse(mixed.problems.isEmpty)
        XCTAssertEqual(state(record), before)
    }

    func testAJournalDayIsNeverFoundByAStartOfItsIDOrByATitle() throws {
        let record = try actions.ensureJournalDay(past)
        // An older build lists the day under Sermons I heard, where it could be given a title.
        record.title = "Morning pages"
        try container.mainContext.save()
        let sermon = try actions.startSermon(title: "A real sermon")
        let before = state(record)
        for ref in ["journal-2026", "journal-2026-11", "Journal-2026-11-20", "journa", "journal", "Morning pages", "morning pages"] {
            let report = run([["op": "cite", "sermon": ref, "passage": "Example 1:2"]])
            XCTAssertFalse(report.problems.isEmpty, "“\(ref)” must not reach the journal day")
            XCTAssertEqual(state(record), before, ref)
        }
        XCTAssertTrue(run([["op": "cite", "sermon": "journal-2026", "passage": "Example 1:2"]]).problems.first?.contains("journal day") == true)
        // A sermon is found as ever, by title and by ID.
        XCTAssertTrue(run([["op": "cite", "sermon": "a real sermon", "passage": "Example 1:2"]]).problems.isEmpty)
        XCTAssertTrue(run([["op": "cite", "sermon": sermon.uid, "passage": "Example 1:4"]]).problems.isEmpty)
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:2", "Example 1:4"])
        XCTAssertEqual(state(record).first { $0.hasPrefix("cited") }, "cited: ")
    }

    func testANewSermonIsNeverMatchedAgainstAJournalDay() throws {
        let record = try actions.ensureJournalDay(past)
        record.title = "Evening"
        try container.mainContext.save()
        let made = run([["op": "sermon", "title": "Evening", "as": "s"], ["op": "cite", "sermon": "@s", "passage": "Example 1:2"]])
        XCTAssertTrue(made.problems.isEmpty, "\(made.problems)")
        XCTAssertEqual(made.outcomes.first?.status, "did", "a new sermon, not the journal day “here already”")
        let new = try XCTUnwrap(made.outcomes.first?.made["sermon"])
        XCTAssertNotEqual(new, record.uid)
        XCTAssertFalse(JournalDays.isJournal(new))
        XCTAssertTrue(actions.passages(of: record).isEmpty, "the citation went to the sermon")
        XCTAssertEqual(actions.sermon(new).map { actions.passages(of: $0).map(\.label) }, ["Example 1:2"])
    }

    func testLeafOpsRefuseAJournalDaysPage() throws {
        let record = try actions.ensureJournalDay(past)
        let leaf = try actions.sermonLeaf(record)
        let place = [leaf.book, String(leaf.chapter), String(leaf.afterVerse), leaf.title]
        let ops: [[String: Any]] = [["op": "leaf", "action": "move", "leaf": leaf.uid, "passage": "Example 1:2"],
                                    ["op": "leaf", "action": "retitle", "leaf": leaf.uid, "title": "Renamed"],
                                    ["op": "leaf", "action": "remove", "leaf": leaf.uid]]
        for op in ops {
            let report = run([op])
            XCTAssertTrue(report.problems.first?.contains("journal day") == true, "\(op): \(report.problems)")
            XCTAssertEqual([leaf.book, String(leaf.chapter), String(leaf.afterVerse), leaf.title], place, "a private page never moves onto a chapter")
            XCTAssertNil(leaf.removedAt)
        }
    }

    // MARK: open

    func testOpenJournalTodayPlansThenOpensTheDay() throws {
        let today = JournalDays.today(), day = try uid(today)
        let op: [[String: Any]] = [["op": "open", "journal": "today"]]
        let dry = run(op, dryRun: true)
        XCTAssertTrue(dry.problems.isEmpty, "\(dry.problems)")
        XCTAssertEqual(dry.outcomes.map(\.status), ["would"])
        XCTAssertEqual(dry.outcomes.first?.made["journal"], day)
        XCTAssertEqual(dry.outcomes.first?.detail, "Open " + JournalDays.title(today))
        XCTAssertNil(actions.journalDay(today), "a dry run makes no record")
        XCTAssertNil(model.drawing)
        let opened = run(op)
        XCTAssertTrue(opened.problems.isEmpty, "\(opened.problems)")
        XCTAssertEqual(opened.outcomes.first?.made, ["journal": day, "day": today])
        XCTAssertEqual(opened.outcomes.first?.detail, "Opened " + JournalDays.title(today))
        XCTAssertEqual(model.drawing?.sermonUID, day, "the day's page is in the drawing box")
        XCTAssertNotNil(actions.journalDay(today))
        XCTAssertNil(model.sermonUID, "a journal day is never the sermon he's in")
        XCTAssertTrue(actions.sermons().isEmpty, "and no sermon was made")
    }

    func testOpenJournalOnADayOpensThatDay() throws {
        let day = try uid(past)
        let opened = run([["op": "open", "journal": past]])
        XCTAssertTrue(opened.problems.isEmpty, "\(opened.problems)")
        XCTAssertEqual(opened.outcomes.first?.made["journal"], day)
        XCTAssertEqual(opened.outcomes.first?.detail, "Opened Journal, 20 November 2026")
        XCTAssertEqual(model.drawing?.sermonUID, day)
        XCTAssertEqual(actions.fetch(SermonSession.self).map(\.uid), [day], "the day's record and nothing else")
    }

    func testOpenJournalTakesTheDaysIDAndRefusesADayInTrashOrAnotherField() throws {
        let record = try actions.ensureJournalDay(past)
        XCTAssertEqual(run([["op": "open", "journal": record.uid]], dryRun: true).outcomes.first?.made["day"], past)
        XCTAssertFalse(run([["op": "open", "journal": past, "passage": "Example 1:2"]]).problems.isEmpty, "the day is its only field")
        try actions.trash(record)
        let refused = run([["op": "open", "journal": past]])
        XCTAssertTrue(refused.problems.first?.contains("restoreJournalDay") == true, "\(refused.problems)")
        XCTAssertNil(model.drawing)
    }

    // MARK: journalCite, journalUncite

    func testJournalCiteMakesTheDaysRecordAndCitesOnce() throws {
        let day = try uid(past)
        let op: [[String: Any]] = [["op": "journalCite", "day": past, "passage": "Example 1:2"]]
        XCTAssertNil(actions.journalDay(past))
        let cited = run(op)
        XCTAssertTrue(cited.problems.isEmpty, "\(cited.problems)")
        XCTAssertEqual(cited.outcomes.first?.status, "did")
        XCTAssertEqual(cited.outcomes.first?.detail, "Cited Example 1:2 on Journal, 20 November 2026")
        XCTAssertEqual(cited.outcomes.first?.made["journal"], day)
        let record = try XCTUnwrap(actions.journalDay(past))
        XCTAssertEqual(actions.passages(of: record).map(\.label), ["Example 1:2"])
        XCTAssertEqual(cited.outcomes.first?.made["Example 1:2"], actions.passages(of: record).first?.uid)
        XCTAssertNil(record.mainPassage, "cited, never the main passage: the day's page is on no chapter")
        XCTAssertEqual(actions.journalDays().map(\.uid), [day], "a day with a passage cited is listed")
        XCTAssertTrue(actions.sermons().isEmpty)
        // The same again: a skip, and not even its time changes.
        let row = try XCTUnwrap(actions.passages(of: record).first), at = row.citedAt, changed = row.updatedAt
        let again = run(op)
        XCTAssertTrue(again.problems.isEmpty, "\(again.problems)")
        XCTAssertEqual(again.outcomes.map(\.status), ["skip"])
        XCTAssertEqual(actions.fetch(SermonPassage.self).count, 1)
        XCTAssertEqual(actions.fetch(SermonSession.self).count, 1)
        XCTAssertEqual(row.citedAt, at)
        XCTAssertEqual(row.updatedAt, changed)
        // Twice in one file, and a list with one new passage: each passage once.
        let more = run([["op": "journalCite", "day": past, "passages": ["Example 1:2", "Example 1:4"]],
                        ["op": "journalCite", "day": record.uid, "passage": "Example 1:4"]])
        XCTAssertTrue(more.problems.isEmpty, "\(more.problems)")
        XCTAssertEqual(more.outcomes.map(\.status), ["did", "skip"])
        XCTAssertEqual(actions.passages(of: record).map(\.label), ["Example 1:2", "Example 1:4"])
        XCTAssertEqual(actions.fetch(SermonPassage.self).count, 2)
    }

    func testJournalCiteTodayIsTheJournalsDay() throws {
        let today = JournalDays.today()
        let cited = run([["op": "journalCite", "day": "today", "passage": "Example 1:4"]])
        XCTAssertTrue(cited.problems.isEmpty, "\(cited.problems)")
        XCTAssertEqual(cited.outcomes.first?.made["day"], today)
        XCTAssertEqual(actions.journalDay(today).map { actions.passages(of: $0).map(\.label) }, ["Example 1:4"])
    }

    func testJournalCiteRefusesWhatIsNotAPassageAndADayInTrash() throws {
        XCTAssertFalse(run([["op": "journalCite", "day": past, "passage": "Nowhere 99:1"]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "journalCite", "day": past]]).problems.isEmpty, "a passage is needed")
        XCTAssertFalse(run([["op": "journalCite", "day": past, "passage": "Example 1:2", "sermon": "x"]]).problems.isEmpty, "no other field")
        XCTAssertNil(actions.journalDay(past), "a refused cite makes no record")
        let record = try actions.ensureJournalDay(past)
        try actions.trash(record)
        let refused = run([["op": "journalCite", "day": past, "passage": "Example 1:2"]])
        XCTAssertTrue(refused.problems.first?.contains("in Trash") == true, "\(refused.problems)")
        XCTAssertTrue(actions.fetch(SermonPassage.self).isEmpty)
    }

    func testJournalUnciteTakesAPassageOffAndCitingBringsTheSameOneBack() throws {
        XCTAssertEqual(run([["op": "journalUncite", "day": past, "passage": "Example 1:2"]]).outcomes.map(\.status), ["skip"], "no day, nothing cited")
        XCTAssertNil(actions.journalDay(past), "taking off never makes a record")
        XCTAssertTrue(run([["op": "journalCite", "day": past, "passages": ["Example 1:2", "Example 1:4"]]]).problems.isEmpty)
        let record = try XCTUnwrap(actions.journalDay(past))
        let row = try XCTUnwrap(actions.passages(of: record).first { $0.label == "Example 1:2" })
        let off = run([["op": "journalUncite", "day": past, "passage": "Example 1:2"]])
        XCTAssertTrue(off.problems.isEmpty, "\(off.problems)")
        XCTAssertEqual(off.outcomes.map(\.status), ["did"])
        XCTAssertEqual(actions.passages(of: record).map(\.label), ["Example 1:4"])
        XCTAssertNotNil(row.removedAt, "a tombstone")
        XCTAssertEqual(actions.fetch(SermonPassage.self).count, 2, "never deleted")
        XCTAssertEqual(run([["op": "journalUncite", "day": past, "passage": "Example 1:2"]]).outcomes.map(\.status), ["skip"])
        XCTAssertTrue(run([["op": "journalCite", "day": past, "passage": "Example 1:2"]]).problems.isEmpty)
        XCTAssertNil(row.removedAt, "the same row, back")
        XCTAssertEqual(actions.fetch(SermonPassage.self).count, 2)
        // Cited and taken off in one file: the second op sees what the first will make.
        let both = run([["op": "journalCite", "day": "2026-11-21", "passage": "Example 1:2"],
                        ["op": "journalUncite", "day": "2026-11-21", "passage": "Example 1:2"]])
        XCTAssertTrue(both.problems.isEmpty, "\(both.problems)")
        XCTAssertEqual(both.outcomes.map(\.status), ["did", "did"])
        XCTAssertEqual(actions.journalDay("2026-11-21").map { actions.passages(of: $0).count }, 0)
    }

    // MARK: Trash and back

    func testTrashAndRestoreRoundTripAndNeverDelete() throws {
        XCTAssertTrue(run([["op": "journalCite", "day": past, "passage": "Example 1:2"]]).problems.isEmpty)
        let record = try XCTUnwrap(actions.journalDay(past)), day = record.uid
        let trashed = run([["op": "trashJournalDay", "day": past]])
        XCTAssertTrue(trashed.problems.isEmpty, "\(trashed.problems)")
        XCTAssertEqual(trashed.outcomes.first?.status, "did")
        XCTAssertEqual(trashed.outcomes.first?.made["journal"], day)
        XCTAssertTrue(trashed.outcomes.first?.detail.hasPrefix("Moved Journal, 20 November 2026 to Trash") == true)
        XCTAssertNotNil(record.deletedAt)
        XCTAssertEqual(actions.fetch(SermonSession.self).map(\.uid), [day], "a tombstone: the record is still here")
        XCTAssertEqual(actions.fetch(SermonPassage.self).count, 1, "and its passage with it")
        XCTAssertEqual(actions.journalDays(inTrash: true).map(\.uid), [day])
        XCTAssertTrue(actions.journalDays().isEmpty)
        XCTAssertEqual(run([["op": "trashJournalDay", "day": past]]).outcomes.map(\.status), ["skip"])
        let restored = run([["op": "restoreJournalDay", "day": past]])
        XCTAssertTrue(restored.problems.isEmpty, "\(restored.problems)")
        XCTAssertEqual(restored.outcomes.first?.detail, "Restored Journal, 20 November 2026")
        XCTAssertNil(record.deletedAt)
        XCTAssertEqual(actions.passages(of: record).map(\.label), ["Example 1:2"], "back with its passage")
        XCTAssertEqual(actions.journalDays().map(\.uid), [day])
        XCTAssertEqual(run([["op": "restoreJournalDay", "day": past]]).outcomes.map(\.status), ["skip"])
        // Both in one file: the second op sees what the first will do, and the day ends where it began.
        let both = run([["op": "trashJournalDay", "day": past], ["op": "restoreJournalDay", "day": past]])
        XCTAssertTrue(both.problems.isEmpty, "\(both.problems)")
        XCTAssertEqual(both.outcomes.map(\.status), ["did", "did"])
        XCTAssertNil(record.deletedAt)
        XCTAssertEqual(actions.fetch(SermonSession.self).count, 1)
    }

    func testTrashNeedsADayThatIsHereAndNotOpenInTheBox() throws {
        XCTAssertFalse(run([["op": "trashJournalDay", "day": past]]).problems.isEmpty, "no record for the day")
        XCTAssertFalse(run([["op": "restoreJournalDay", "day": past]]).problems.isEmpty)
        XCTAssertTrue(actions.fetch(SermonSession.self).isEmpty, "neither makes one")
        XCTAssertTrue(run([["op": "open", "journal": past]]).problems.isEmpty)
        let record = try XCTUnwrap(actions.journalDay(past))
        let open = run([["op": "trashJournalDay", "day": past]])
        XCTAssertTrue(open.problems.first?.contains("open in the drawing box") == true, "\(open.problems)")
        XCTAssertNil(record.deletedAt)
    }

    // MARK: Days that aren't, and dry runs

    func testWhatIsNotADayIsRefusedAndADayAfterTodaysMakesNothing() throws {
        let today = JournalDays.today(), later = Day.adding(2, to: today)
        let notDays: [Any] = ["2026-13-40", "2026-02-30", "tomorrow", "20 November 2026", "2026-11-2", "journal-", "", 20261120, NSNull()]
        for bad in notDays {
            let ops: [[String: Any]] = [["op": "open", "journal": bad], ["op": "journalCite", "day": bad, "passage": "Example 1:2"],
                                        ["op": "journalUncite", "day": bad, "passage": "Example 1:2"], ["op": "trashJournalDay", "day": bad],
                                        ["op": "restoreJournalDay", "day": bad], ["op": "exportHandwriting", "journal": bad]]
            for op in ops {
                let report = run([op])
                XCTAssertEqual(report.problems.count, 1, "\(op)")
                XCTAssertFalse(report.ran, "\(op)")
            }
        }
        XCTAssertFalse(run([["op": "journalCite", "passage": "Example 1:2"]]).problems.isEmpty, "the day is needed")
        // A day that hasn't come: nothing is opened and no record is made for it.
        XCTAssertFalse(run([["op": "open", "journal": later]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "journalCite", "day": later, "passage": "Example 1:2"]]).problems.isEmpty)
        XCTAssertTrue(actions.fetch(SermonSession.self).isEmpty)
        XCTAssertTrue(actions.fetch(SermonPassage.self).isEmpty)
        XCTAssertNil(model.drawing)
    }

    func testADryRunChangesNothing() throws {
        let record = try actions.ensureJournalDay(past)
        _ = try actions.cite(PassageRef(book: "Example", chapter: 1, verse: 2, endChapter: nil, endVerse: nil), in: record)
        let before = state(record)
        let dry = run([["op": "open", "journal": "2026-11-22"],
                       ["op": "journalCite", "day": "2026-11-21", "passage": "Example 1:4"],
                       ["op": "journalCite", "day": past, "passage": "Example 1:4"],
                       ["op": "journalUncite", "day": past, "passage": "Example 1:2"],
                       ["op": "trashJournalDay", "day": past],
                       ["op": "restoreJournalDay", "day": past],
                       ["op": "exportHandwriting", "journal": past]], dryRun: true)
        XCTAssertTrue(dry.problems.isEmpty, "\(dry.problems)")
        XCTAssertEqual(dry.outcomes.map(\.status), Array(repeating: "would", count: 7))
        XCTAssertFalse(dry.ran)
        XCTAssertEqual(state(record), before)
        XCTAssertEqual(actions.fetch(SermonSession.self).map(\.uid), [record.uid], "no day was made")
        XCTAssertEqual(actions.fetch(SermonPassage.self).count, 1)
        XCTAssertNil(model.drawing)
    }

    // MARK: exportHandwriting

    func testExportHandwritingNamesAJournalDay() throws {
        let none = run([["op": "exportHandwriting", "journal": past]], dryRun: true)
        XCTAssertTrue(none.problems.first?.contains("Journal, 20 November 2026 has no handwriting") == true, "\(none.problems)")
        let record = try actions.ensureJournalDay(past)
        let planned = run([["op": "exportHandwriting", "journal": past, "format": "onePage"]], dryRun: true)
        XCTAssertTrue(planned.problems.isEmpty, "\(planned.problems)")
        XCTAssertTrue(planned.outcomes.first?.detail.contains("Journal, 20 November 2026") == true)
        XCTAssertFalse(run([["op": "exportHandwriting", "journal": past, "sermon": "x"]], dryRun: true).problems.isEmpty, "one source only")
        XCTAssertEqual(JournalDays.exportName(past), "Journal 2026-11-20", "the file's name")
        try actions.trash(record)
        XCTAssertFalse(run([["op": "exportHandwriting", "journal": past]], dryRun: true).problems.isEmpty, "not a day in Trash")
    }
}
