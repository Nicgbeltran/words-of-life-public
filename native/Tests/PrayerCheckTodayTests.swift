import SwiftData
import SwiftUI
import XCTest

/// The Prayer page's check (Prayed today on, then off again) and prayer words read as Markdown.
@MainActor final class PrayerCheckTodayTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
        _ = try actions.setPrayerSettings(timeZoneID: "America/Los_Angeles")
    }
    private func request() throws -> PrayerItem {
        let flag = try actions.addPrayer(title: "A synthetic request", body: "Made-up words")
        return try XCTUnwrap(actions.prayer(flag.uid))
    }
    private func live(_ uid: String, _ day: String) throws -> Int {
        try actions.resolvedPrayerEvents(on: day).filter { $0.isLive && $0.prayerUID == uid }.count
    }

    func testCheckRecordsTakesBackAndRecordsAgainWithoutRefusing() throws {
        let item = try request()
        try actions.setPrayed(true, prayerUID: item.id, on: "2026-10-17")
        XCTAssertEqual(try live(item.id, "2026-10-17"), 1)
        try actions.setPrayed(true, prayerUID: item.id, on: "2026-10-17")  // a second tap changes nothing
        XCTAssertEqual(try live(item.id, "2026-10-17"), 1)
        try actions.setPrayed(false, prayerUID: item.id, on: "2026-10-17")
        XCTAssertEqual(try live(item.id, "2026-10-17"), 0)
        // Before, Prayed on a taken-back day refused ("explicitly restore it first").
        XCTAssertThrowsError(try actions.prayed(prayerUID: item.id, on: "2026-10-17"))
        try actions.setPrayed(true, prayerUID: item.id, on: "2026-10-17")
        XCTAssertEqual(try live(item.id, "2026-10-17"), 1)
        // One record for the day, never a second copy; nothing is deleted.
        XCTAssertEqual(actions.fetch(PrayerEvent.self).filter { $0.prayerUID == item.id }.count, 1)
    }

    func testCheckIsForItsDayOnly() throws {
        let item = try request()
        try actions.setPrayed(true, prayerUID: item.id, on: "2026-10-17")
        XCTAssertEqual(try live(item.id, "2026-10-18"), 0)
        try actions.setPrayed(false, prayerUID: item.id, on: "2026-10-18")
        XCTAssertEqual(try live(item.id, "2026-10-17"), 1)
    }

    func testOffTakesBackAMergedCopysRecordAndLeavesPersonRecords() throws {
        let destination = try request()
        let source = try actions.addPrayer(title: "Merged made-up request", body: "Other words", uid: "check-merged-source")
        try actions.prayed(prayerUID: source.uid, on: "2026-10-17")
        let person = "10000000-0000-4000-8000-000000000003"
        _ = try actions.setPersonPrayerCard(.init(personUID: person, name: "Fixture person", dailyEnabled: true))
        try actions.prayed(personUID: person, on: "2026-10-17")
        _ = try actions.mergePrayers(sourceUID: source.uid, destinationUID: destination.id,
                                     reviewedManifest: actions.prayerMergeManifest(source.uid), reason: "Reviewed synthetic merge")
        try actions.setPrayed(false, prayerUID: destination.id, on: "2026-10-17")
        XCTAssertEqual(try live(source.uid, "2026-10-17"), 0)
        XCTAssertEqual(try actions.resolvedPrayerEvents(on: "2026-10-17").filter { $0.isLive && $0.personUID == person }.count, 1)
    }

    func testOnSaysACancellationArrivedBeforeItsRecordThenWorksOnceItComes() throws {
        let item = try request()
        try actions.setPrayed(true, prayerUID: item.id, on: "2026-10-17")
        try actions.setPrayed(false, prayerUID: item.id, on: "2026-10-17")
        // As if iCloud had brought this device the cancellation but not yet the record.
        let rows = actions.fetch(PrayerEvent.self).filter { $0.prayerUID == item.id }
        let context = container.mainContext
        let kept = rows.map { ($0.uid, $0.on, $0.evidence) }
        rows.forEach(context.delete); try context.save()
        XCTAssertThrowsError(try actions.setPrayed(true, prayerUID: item.id, on: "2026-10-17")) { error in
            XCTAssertTrue(error.localizedDescription.contains("still arriving"), error.localizedDescription)
        }
        XCTAssertFalse(context.hasChanges)
        for (uid, on, evidence) in kept { let row = PrayerEvent(prayerUID: item.id, on: on, evidence: evidence); row.uid = uid; context.insert(row) }
        try context.save()
        try actions.setPrayed(true, prayerUID: item.id, on: "2026-10-17")
        XCTAssertEqual(try live(item.id, "2026-10-17"), 1)
    }

    func testDailyRotationIsUntouchedByTheCheck() throws {
        let item = try request()
        let before = actions.prayer(item.id)?.details?.dailyEnabled
        try actions.setPrayed(true, prayerUID: item.id, on: "2026-10-17")
        try actions.setPrayed(false, prayerUID: item.id, on: "2026-10-17")
        XCTAssertEqual(actions.prayer(item.id)?.details?.dailyEnabled, before)
    }

    func testPrayerWordsReadTheirMarkdown() throws {
        let books = [(name: "Philippians", chapters: 4), (name: "Romans", chapters: 16)]
        let read = PrayerWords.attributed("**2026-08-12** — Read Philippians 4:11 and *rest*.\n- one\n- two\n1. first\n[[Romans 08|Romans 8:28]] and [[A dossier]] and [a book](https://example.com/x)", books: books)
        let plain = String(read.characters)
        XCTAssertEqual(plain, "2026-08-12 — Read Philippians 4:11 and rest.\n• one\n• two\n1. first\nRomans 8:28 and A dossier and a book")
        let bold = read.runs.filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }.map { String(read[$0.range].characters) }
        XCTAssertEqual(bold, ["2026-08-12"])
        let italic = read.runs.filter { $0.inlinePresentationIntent?.contains(.emphasized) == true }.map { String(read[$0.range].characters) }
        XCTAssertEqual(italic, ["rest"])
        let links = read.runs.compactMap { run in run.link.map { (String(read[run.range].characters), $0) } }
        XCTAssertEqual(links.map(\.0), ["Philippians 4:11", "Romans 8:28", "a book"])
        XCTAssertNotNil(PassageLinks.target(of: links[0].1))
        XCTAssertEqual(PassageLinks.target(of: links[1].1)?.passage.verse, 28)
    }

    func testPrayerWordsKeepPlainWordsAndOpenLongOnesWhole() {
        let words = "Lord, I pray that she is fully healed * and kept_safe (2 + 2)."
        XCTAssertEqual(String(PrayerWords.attributed(words, books: []).characters), words)
        let long = PrayerWords.attributed("**" + String(repeating: "a", count: 300) + "**", books: [])
        let opening = PrayerWords.opening(long, count: 240)
        XCTAssertEqual(opening.characters.count, 241)
        XCTAssertTrue(opening.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    }
}
