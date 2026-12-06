import XCTest

/// Lane daily-plain (W1-41, W1-22, W1-42, W1-53, W1-40): what Today, Ready for Sunday, a plan's
/// Add 30 days, the backups line, the import review and Memory say, from made-up facts.
@MainActor final class DailyPlainTests: XCTestCase {
    private func facts(_ files: LibraryFiles) -> Readiness.Facts {
        Readiness.Facts(device: "iPad", isMac: false, books: 66, chapters: 1189, records: 1189, syncEnabled: true, syncProblem: nil,
                        ledger: SyncLedger(), files: files, libraryStatus: "", libraryTrouble: false, meaning: true, offers: [], missingDrawings: 0)
    }

    func testTheLibraryIsOneLineWhenAllIsHereAndALinePerJobWhenSomethingIsMissing() {
        var items = Readiness.items(facts(LibraryFiles(here: ReferenceSync.files)))
        XCTAssertEqual(items.filter { $0.id.hasPrefix("library") }.map(\.title), ["The library is on this iPad"])
        let missing = ["crossrefs.sqlite3", "wordstudy.sqlite3"]
        items = Readiness.items(facts(LibraryFiles(here: ReferenceSync.files.filter { !missing.contains($0) }, missing: missing)))
        XCTAssertEqual(items.first { $0.id == "library-Cross references" }?.title, "Cross references: on its way")
        XCTAssertEqual(items.first { $0.id == "library-Word study" }?.title, "Word study: on its way")
        XCTAssertEqual(items.first { $0.id == "library-Commentaries and translations" }?.title, "Commentaries and translations: here")
        XCTAssertNil(items.first { $0.id == "library-Search by meaning" }, "Search by meaning keeps its own line")
        XCTAssertTrue(items.first { $0.id == "meaning" }?.detail.contains("your Mac’s model") == true)
    }

    func testBibleAudioHasALineWithItsSheetOnlyWhereItWasCounted() {
        var f = facts(LibraryFiles(here: ReferenceSync.files))
        XCTAssertNil(Readiness.items(f).first { $0.id == "audio" }, "The sidebar's row doesn't count the audio")
        f.audio = .init(chapters: 28, books: 1)
        let audio = Readiness.items(f).first { $0.id == "audio" }
        XCTAssertEqual(audio?.title, "Bible audio: 28 chapters on this iPad")
        XCTAssertEqual(audio?.action, .audio)
        f.audio = .init(chapters: 0, books: 0)
        XCTAssertEqual(Readiness.items(f).first { $0.id == "audio" }?.state, .off, "Audio not kept here is nothing on its way")
    }

    func testTheBackupLineNeverSaysMoreThanWasChecked() {
        let now = ISO8601DateFormatter().date(from: "2026-10-29T15:00:00Z")!
        var b = Readiness.BackupFacts()
        XCTAssertEqual(Readiness.backup(b, device: "Mac", syncOn: true, now: now).title, "Checking the daily backup…")
        b.checked = true
        XCTAssertEqual(Readiness.backup(b, device: "Mac", syncOn: true, now: now).title, "No daily backup on this Mac yet")
        b.last = now.addingTimeInterval(-3600)
        let today = Readiness.backup(b, device: "Mac", syncOn: true, now: now)
        XCTAssertEqual(today.title, "Daily backup on this Mac: today")
        XCTAssertTrue(today.detail.contains("30 newest daily copies"))
        XCTAssertTrue(today.detail.contains("iCloud syncs your study"))
        XCTAssertFalse(Readiness.backup(b, device: "Mac", syncOn: false, now: now).detail.contains("iCloud syncs"), "No sync words when sync is off")
        b.last = now.addingTimeInterval(-3 * 86_400)
        XCTAssertNotEqual(Readiness.backup(b, device: "iPad", syncOn: true, now: now).title, "Daily backup on this iPad: today")
        b.problem = "Today’s backup could not be written."
        XCTAssertEqual(Readiness.backup(b, device: "iPad", syncOn: true, now: now).state, .problem)
        XCTAssertEqual(Readiness.backup(.init(keeps: false), device: "Mac", syncOn: true, now: now).title, "This copy keeps no daily backups")
    }

    func testAddingDaysUsesChangePlansRuleEvenForAnOverduePlan() {
        XCTAssertEqual(Daily.extendedEnd("2026-12-01", by: 30, today: "2026-10-29"), "2026-12-31")
        XCTAssertEqual(Daily.extendedEnd("2026-10-01", by: 30, today: "2026-10-29"), "2026-11-27", "An overdue plan restarts from yesterday")
    }

    func testThePacePreviewShowsChaptersADayNowAndAfter() {
        let preview = Daily.pacePreview(left: 100, endOn: "2026-11-07", adding: 30, today: "2026-10-29")
        XCTAssertEqual(preview.now, Daily.Pace(left: 100, days: 10, perDay: 10, endOn: "2026-11-07"))
        XCTAssertEqual(preview.after, Daily.Pace(left: 100, days: 40, perDay: 3, endOn: "2026-12-07"))
        XCTAssertEqual(Daily.pace(left: 12, endOn: "2026-10-01", today: "2026-10-29").perDay, 12, "Past its last day: all that's left")
    }

    func testTheMapSummaryIsWorkedOutOnceWithLevelsTitlesAndTheYear() {
        let reads: [String: Set<String>] = ["Jude|1": ["2026-01-02", "2026-03-04", "2025-12-31"]]
        let summary = Daily.mapSummary(books: [(name: "Jude", chapters: 1), (name: "Ruth", chapters: 4)], reads: reads, counts: ["Ruth|2": (2, 3)],
                                       notes: false, year: "2026")
        XCTAssertEqual(summary.rows.map(\.book), ["Jude", "Ruth"])
        XCTAssertEqual(summary.rows[0].cells.first?.level, 2)
        XCTAssertEqual(summary.rows[1].cells.count, 4)
        XCTAssertEqual(summary.yearChapters, 2)
        XCTAssertEqual(summary.yearDays, 2)
        let byNotes = Daily.mapSummary(books: [(name: "Ruth", chapters: 4)], reads: [:], counts: ["Ruth|2": (2, 3)], notes: true, year: "2026")
        XCTAssertEqual(byNotes.rows[0].cells[1].level, 3)
        XCTAssertTrue(byNotes.rows[0].cells[1].title.contains("2 notes"))
    }

    func testTheImportReviewNamesStudyObjectsAndKeepsUnknownKeys() {
        XCTAssertEqual(StudyImportNames.label("reading_plans"), "Reading plans")
        XCTAssertEqual(StudyImportNames.label("memory_verses"), "Memory verses")
        XCTAssertEqual(StudyImportNames.label("book_study.notes"), "Notes on books", "Notes on books are named apart from the Bible's")
        XCTAssertEqual(StudyImportNames.label("notes"), "Notes")
        XCTAssertEqual(StudyImportNames.label("something_new"), "something_new")
        XCTAssertEqual(StudyImportNames.label("unknown_group.notes"), "unknown_group.notes")
    }
}
