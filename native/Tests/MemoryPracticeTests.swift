import SwiftData
import XCTest

@MainActor
final class MemoryPracticeTests: XCTestCase {
    private var container: ModelContainer!
    private var library: Library!
    private var actions: StudyActions!
    private let today = "2026-10-14"

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext, device: "Test")
        library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        // Synthetic words, with a real book name only to exercise the reader's abbreviations.
        let source = """
        ---
        book: "Romans"
        chapter: 8
        testament: NT
        book_order: 45
        verses: 6
        translation: NASB95
        type: scripture
        ---
        # Romans 8
        \((1...6).map { "Romans 8:\($0) — Sample phrase number \($0). ^v\($0)" }.joined(separator: "\n"))

        """
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(source.utf8))))
    }

    private struct Schedule: Equatable {
        let dueOn: String
        let interval: Int
        let ease: Double
        let reps: Int
        let lapses: Int
        let reviewed: String?
        let retired: Date?
        init(_ v: MemoryVerse) {
            dueOn = v.dueOn; interval = v.intervalDays; ease = v.ease; reps = v.reps
            lapses = v.lapses; reviewed = v.lastReviewedOn; retired = v.retiredAt
        }
    }

    private func verse() throws -> MemoryVerse {
        try actions.memorize(reference: "Rom 8:1", library: library, today: today)
    }

    private func saved(_ verse: MemoryVerse) throws -> Schedule {
        let context = ModelContext(container)
        let uid = verse.uid
        let row = try XCTUnwrap(context.fetch(FetchDescriptor<MemoryVerse>(predicate: #Predicate { $0.uid == uid })).first)
        return Schedule(row)
    }

    func testFreePracticeNeverChangesDueFutureOrRetiredSchedules() throws {
        let v = try verse()
        for state in ["due", "future", "retired"] {
            if state == "future" { try actions.grade(v, "good", today: today) }
            if state == "retired" { try actions.retireMemory(v, restore: false) }
            let before = Schedule(v)
            let history = actions.fetch(HistoryEvent.self).count
            XCTAssertFalse(try actions.finishMemoryPractice(v, mode: .free, grade: "again", today: today))
            XCTAssertFalse(try actions.finishMemoryPractice(v, mode: .free, grade: nil, today: today))
            XCTAssertEqual(Schedule(v), before, state)
            XCTAssertEqual(try saved(v), before, state)
            XCTAssertEqual(actions.fetch(HistoryEvent.self).count, history)
        }
    }

    func testDuePracticeUsesExistingSM2AndSavesOnlyOnce() throws {
        let v = try verse()
        XCTAssertTrue(try actions.finishMemoryPractice(v, mode: .due, grade: "good", today: today))
        XCTAssertEqual(v.reps, 1)
        XCTAssertEqual(v.intervalDays, 1)
        XCTAssertEqual(v.dueOn, Day.adding(1, to: today))
        XCTAssertEqual(v.lastReviewedOn, today)
        let once = Schedule(v)
        XCTAssertEqual(try saved(v), once)
        // A stale second window cannot grade the same due review twice.
        XCTAssertFalse(try actions.finishMemoryPractice(v, mode: .due, grade: "easy", today: today))
        XCTAssertEqual(Schedule(v), once)
        let nextDay = Day.adding(1, to: today)
        XCTAssertTrue(try actions.finishMemoryPractice(v, mode: .due, grade: "again", today: nextDay))
        XCTAssertEqual(v.reps, 0)
        XCTAssertEqual(v.lapses, 1)
        XCTAssertEqual(v.dueOn, Day.adding(1, to: nextDay))
    }

    func testRetiredVerseCannotBeGradedAndRestoreKeepsItsSchedule() throws {
        let v = try verse()
        let before = Schedule(v)
        try actions.retireMemory(v, restore: false)
        let retired = Schedule(v)
        XCTAssertFalse(try actions.finishMemoryPractice(v, mode: .due, grade: "good", today: today))
        XCTAssertEqual(Schedule(v), retired)
        try actions.retireMemory(v, restore: true)
        XCTAssertEqual(Schedule(v), before)
        XCTAssertEqual(actions.fetch(MemoryVerse.self).count, 1)
    }

    func testDueReviewRefusesMissingOrInvalidGradeWithoutChangingSchedule() throws {
        let v = try verse(), before = Schedule(v)
        XCTAssertThrowsError(try actions.finishMemoryPractice(v, mode: .due, grade: nil, today: today))
        XCTAssertThrowsError(try actions.finishMemoryPractice(v, mode: .due, grade: "other", today: today))
        XCTAssertEqual(Schedule(v), before)
    }

    func testAddByReferenceUsesTheReaderParserAndNASB95Source() throws {
        let v = try actions.memorize(reference: "Rom 8:1–5", library: library, today: today)
        XCTAssertEqual(v.book, "Romans")
        XCTAssertEqual([v.chapter, v.start, v.end], [8, 1, 5])
        XCTAssertEqual(v.resource, "NASB95")
        XCTAssertEqual(v.sourceHash, library.chapter("Romans", 8)?.sha256)
        XCTAssertEqual(v.dueOn, today)
        XCTAssertEqual(try MemoryPractice.text(v, library: library), (1...5).map { "Sample phrase number \($0)." }.joined(separator: " "))
    }

    func testAddRefusesInvalidMissingTooManyAndCrossChapterPassages() throws {
        for reference in ["not a reference", "", "Rom 9:1", "Rom 8", "Rom 8:0", "Rom 8:5–1", "Rom 8:1–6", "Rom 8:7", "Rom 8:1–9:1", "Example 1:2–4"] {
            XCTAssertThrowsError(try actions.memorize(reference: reference, library: library, today: today), reference)
            XCTAssertTrue(actions.fetch(MemoryVerse.self).isEmpty, reference)
        }
    }

    func testDuplicateAndRetiredDuplicateRefuseInsteadOfCreatingAnotherRow() throws {
        let v = try verse()
        XCTAssertThrowsError(try actions.memorize(reference: "Romans 8:1", library: library, today: today))
        try actions.retireMemory(v, restore: false)
        XCTAssertThrowsError(try actions.memorize(reference: "ROM 8:1", library: library, today: today)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Restore"))
        }
        XCTAssertEqual(actions.fetch(MemoryVerse.self).count, 1)
        XCTAssertNotNil(v.retiredAt)
    }

    func testPracticeRefusesPartialWrongResourceAndChangedSourceText() throws {
        let v = try verse()
        v.sourceHash = "changed"
        XCTAssertThrowsError(try MemoryPractice.text(v, library: library))
        v.sourceHash = ""
        v.resource = "ESV"
        XCTAssertThrowsError(try MemoryPractice.text(v, library: library))
        v.resource = "NASB95"; v.book = "Example"; v.chapter = 1; v.start = 2; v.end = 4
        XCTAssertThrowsError(try MemoryPractice.text(v, library: library))
        v.end = 1
        XCTAssertThrowsError(try MemoryPractice.text(v, library: library))
    }

    func testSkippingUnavailableFirstPassageContinuesDueAndFreeSessionsWithoutSchedulingIt() throws {
        let hash = try XCTUnwrap(library.chapter("Example", 1)).sha256
        let missing = try actions.memorize(.init(book: "Example", chapter: 1, start: 3, end: 3), sourceHash: hash, today: today)
        let changed = try verse()
        changed.sourceHash = "a different NASB95 chapter hash"
        let available = try actions.memorize(reference: "Rom 8:2", library: library, today: today)
        for unavailable in [missing, changed] {
            unavailable.dueOn = Day.adding(-1, to: today)
            try container.mainContext.save()
            for mode in [MemoryPractice.Mode.due, .free] {
                let firstSchedule = Schedule(unavailable), secondSchedule = Schedule(available)
                let history = actions.fetch(HistoryEvent.self).count
                var session = MemoryPractice.session([available, unavailable], mode: mode, today: today)
                XCTAssertEqual(session.currentUID, unavailable.uid)
                XCTAssertThrowsError(try MemoryPractice.text(unavailable, library: library))
                session.skip() // the separate action called by both MemoryPage and Today's card
                XCTAssertEqual(session.currentUID, available.uid)
                XCTAssertEqual(session.remaining, 1)
                XCTAssertEqual(session.skippedUIDs, [unavailable.uid])
                XCTAssertEqual(try MemoryPractice.text(available, library: library), "Sample phrase number 2.")
                XCTAssertEqual(try saved(unavailable), firstSchedule)
                XCTAssertEqual(try saved(available), secondSchedule)
                XCTAssertEqual(actions.fetch(HistoryEvent.self).count, history)
                // Today's due fetch still includes the unavailable verse; this session must not
                // rebuild from that fetch and bring the skipped first verse back.
                XCTAssertTrue(MemoryPractice.isDue(unavailable, today: today))
                session.advance()
                XCTAssertNil(session.currentUID)
                XCTAssertEqual(Schedule(unavailable), firstSchedule)
                let restarted = MemoryPractice.session([unavailable, available], mode: mode, today: today)
                XCTAssertEqual(restarted.currentUID, unavailable.uid, "skips last only for this explicit session")
                XCTAssertTrue(restarted.skippedUIDs.isEmpty)
            }
        }
        // A skip does not impair the next verse's ordinary SM-2 review.
        XCTAssertTrue(try actions.finishMemoryPractice(available, mode: .due, grade: "good", today: today))
        XCTAssertEqual(available.reps, 1)
        XCTAssertEqual(missing.reps, 0)
        XCTAssertEqual(changed.reps, 0)
    }

    func testOpeningMemoryAndReturningKeepTheUnfinishedDrawingRequestAndWords() throws {
        let defaults = UserDefaults(suiteName: "MemoryDrawingTests-\(UUID().uuidString)")!
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Romans", chapter: 8)
        model.selection = .init(start: 1, end: 1)
        model.handwrite()
        model.editorText = "Unfinished words to keep."
        let ink = DrawingData(width: 1000, height: 600, paper: "plain", strokes: [
            .init(tool: "pen", color: "black", size: 2, points: [[20, 30, 0.5], [40, 50, 0.5]])
        ])
        model.drawing = .init(initial: ink)
        let request = model.drawing
        let controller = DrawingController()
        model.activeDrawing = controller
        let editorID = model.editing?.id
        model.showToday()
        model.showMemory()
        XCTAssertTrue(model.showingMemory)
        let opened = model.memoryOpenRequest
        model.showMemory() // Go/Claude repeats while the narrow drawing panel is folded.
        XCTAssertGreaterThan(model.memoryOpenRequest, opened)
        XCTAssertEqual(model.drawing, request)
        XCTAssertTrue(model.activeDrawing === controller)
        XCTAssertEqual(model.editing?.id, editorID)
        XCTAssertEqual(model.editorText, "Unfinished words to keep.")
        model.leaveToday()
        XCTAssertFalse(model.showingMemory)
        XCTAssertEqual(model.drawing, request)
        XCTAssertEqual(model.drawing?.initial?.strokes, ink.strokes)
        XCTAssertTrue(model.activeDrawing === controller)
        XCTAssertEqual(model.editorText, "Unfinished words to keep.")
    }

    func testSharedRecallModelTracksSlipsRevealSuggestionAndReset() {
        var recall = MemoryPractice.Recall(text: "“First phrase” — with punctuation.")
        XCTAssertFalse(recall.finished)
        recall.typed = "fx"
        XCTAssertEqual(recall.progress.shown, 3) // punctuation-only token is skipped
        XCTAssertEqual(recall.progress.missed, [1])
        recall.revealed = true
        XCTAssertTrue(recall.finished)
        XCTAssertEqual(recall.suggestedGrade, "again")
        XCTAssertEqual(recall.result, "Shown before you finished.")
        recall.reset()
        XCTAssertEqual(recall.typed, "")
        XCTAssertFalse(recall.revealed)
        recall.typed = "fpwp"
        XCTAssertTrue(recall.finished)
        XCTAssertEqual(recall.suggestedGrade, "good")
        XCTAssertEqual(recall.result, "Every word.")
        recall.typed = "fxwp"
        XCTAssertEqual(recall.result, "1 word missed.")
        XCTAssertEqual(recall.suggestedGrade, "hard")
        XCTAssertFalse(MemoryPractice.Recall(text: "").finished)
    }

    func testListOrderAndPracticeSessionStayStableWhenTheScheduleChanges() throws {
        let due = try verse()
        let future = try actions.memorize(reference: "Rom 8:2", library: library, today: today)
        try actions.grade(future, "good", today: today)
        let retired = try actions.memorize(reference: "Rom 8:3", library: library, today: today)
        try actions.retireMemory(retired, restore: false)
        let ordered = MemoryPractice.ordered([retired, future, due], today: today)
        XCTAssertEqual(ordered.map(\.uid), [due.uid, future.uid, retired.uid])
        XCTAssertEqual(MemoryPractice.status(due, today: today), "Due now")
        XCTAssertEqual(MemoryPractice.status(future, today: today), "Next review tomorrow")
        XCTAssertEqual(MemoryPractice.status(retired, today: today), "Retired")
        var session = MemoryPractice.Session(mode: .free, uids: ordered.map(\.uid))
        let identity = session.currentID
        XCTAssertNotEqual(identity, MemoryPractice.Session(mode: .free, uids: ordered.map(\.uid)).currentID,
                          "choosing the same verse again starts a fresh recall attempt")
        try actions.grade(due, "easy", today: today)
        XCTAssertEqual(session.currentUID, due.uid)
        XCTAssertEqual(session.currentID, identity)
        session.advance()
        XCTAssertEqual(session.currentUID, future.uid)
        XCTAssertNotEqual(session.currentID, identity)
        XCTAssertEqual(session.remaining, 2)
        session.advance(); session.advance(); session.advance()
        XCTAssertNil(session.currentUID)
    }

    func testWholeWordAndHandwrittenAttemptsUseTheSameFreeAndDueRules() throws {
        let v = try verse()
        let text = try MemoryPractice.text(v, library: library)
        let before = try saved(v)
        var attempt = MemoryWritingAttempt(target: text)
        attempt.check(MemoryTextComparison.words(text))
        XCTAssertEqual(attempt.suggestedGrade, "good")
        XCTAssertFalse(try actions.finishMemoryPractice(v, mode: .free, grade: attempt.suggestedGrade, today: today))
        XCTAssertEqual(try saved(v), before)
        var handwriting = MemoryWritingAttempt(target: text)
        var reading = MemoryTextComparison.words(text)
        reading[0].uncertain = true
        handwriting.check(reading)
        XCTAssertNil(handwriting.suggestedGrade)
        XCTAssertEqual(try saved(v), before, "checking never writes a schedule")
        handwriting.correctReading(at: 0, to: reading[0].original)
        XCTAssertEqual(handwriting.suggestedGrade, "good")
        XCTAssertTrue(try actions.finishMemoryPractice(v, mode: .due, grade: "hard", today: today), "The author's chosen grade wins over the suggestion")
        XCTAssertEqual(v.dueOn, "2026-10-15")
        let graded = try saved(v)
        XCTAssertFalse(try actions.finishMemoryPractice(v, mode: .due, grade: "again", today: today))
        XCTAssertEqual(try saved(v), graded)
    }

    func testAppRoutingAndFreePracticeUseNoStoreOrViewSettingWrites() throws {
        let defaults = UserDefaults(suiteName: "MemoryPracticeTests-\(UUID().uuidString)")!
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.showPrayer()
        model.showMemory()
        XCTAssertTrue(model.showingMemory)
        XCTAssertFalse(model.showingToday)
        XCTAssertFalse(model.showingPrayer)
        XCTAssertEqual(model.column, .content)
        let v = try model.addMemory(reference: "Rom 8:1")
        let revision = model.revision
        XCTAssertTrue(model.finishMemoryPractice(v, mode: .free, grade: nil))
        XCTAssertEqual(model.revision, revision)
        XCTAssertTrue(model.finishMemoryPractice(v, mode: .due, grade: "good"))
        XCTAssertGreaterThan(model.revision, revision)
        model.showToday()
        XCTAssertFalse(model.showingMemory)
        model.showMemory(); model.showPrayer()
        XCTAssertFalse(model.showingMemory)
        model.showMemory(); model.leaveToday()
        XCTAssertFalse(model.showingMemory)
        model.showMemory(); model.show(.init(book: "Romans", chapter: 8, verse: 1))
        XCTAssertFalse(model.showingMemory)
    }
}
