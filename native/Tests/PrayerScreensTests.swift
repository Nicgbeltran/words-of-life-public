import SwiftData
import XCTest

@MainActor
final class PrayerScreensTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    let instant = Date(timeIntervalSince1970: 1_791_806_400) // 2026-10-12 12:00 UTC

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "UTC")
        for row in actions.fetch(PrayerSettings.self) { row.firstDealConfirmed = true; row.setupManifestJSON = "{\"requestUIDs\":[],\"personUIDs\":[]}" }
        try container.mainContext.save()
    }

    @discardableResult
    func request(_ uid: String, category: String = "church") throws -> PrayerItem {
        var value = Prayers.Request(title: "Request \(uid)", body: "Made-up words for \(uid)")
        value.category = category
        try actions.addPrayer(value, uid: uid)
        return try XCTUnwrap(actions.prayer(uid))
    }

    func testSavedHandSurvivesNewRequestsAnswersAndContextReload() throws {
        for uid in ["robin", "aster", "sky", "fern", "river", "ash"] { try request(uid) }
        let day = try actions.prayerDay(at: instant).key
        let first = try actions.ensurePrayerHand(at: instant)
        let frozen = first.entriesJSON
        let selected = try XCTUnwrap(actions.prayerHand(on: day)).rows.compactMap { $0.entry.prayerUID }
        try request("later")
        try actions.answer(XCTUnwrap(actions.prayer(selected[0])), text: "A made-up answer", on: .some(day))
        let again = try actions.ensurePrayerHand(at: instant.addingTimeInterval(300))
        XCTAssertEqual(again.candidateUID, first.candidateUID)
        XCTAssertEqual(again.entriesJSON, frozen)
        let reloaded = StudyActions(context: ModelContext(container))
        XCTAssertEqual(try reloaded.ensurePrayerHand(at: instant).entriesJSON, frozen)
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 1)
        XCTAssertTrue(actions.prayerEvents().isEmpty, "Dealing and answering never imply prayer")
    }

    func testPrayedTicksInPlaceAndNeverReshuffles() throws {
        for uid in ["a", "b", "c", "d", "e", "f"] { try request(uid) }
        let saved = try actions.ensurePrayerHand(at: instant)
        let day = saved.on
        let before = try XCTUnwrap(actions.prayerHand(on: day))
        let uid = try XCTUnwrap(before.rows.first?.entry.prayerUID)
        try actions.prayed(prayerUID: uid, on: day)
        try actions.prayed(prayerUID: uid, on: day)
        let after = try XCTUnwrap(actions.prayerHand(on: day))
        XCTAssertEqual(after.rows.map(\.entry), before.rows.map(\.entry))
        XCTAssertTrue(try XCTUnwrap(after.rows.first).isPrayed)
        XCTAssertEqual(actions.prayerEvents(on: day).count, 1)
        XCTAssertEqual(try actions.ensurePrayerHand(at: instant).entriesJSON, saved.entriesJSON)
        let reloaded = StudyActions(context: ModelContext(container))
        XCTAssertTrue(try XCTUnwrap(reloaded.prayerHand(on: day)?.rows.first).isPrayed)
    }

    func testPrayedAndFrozenHandSurviveReopeningAnOnDiskContainer() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-prayer-persistence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none)
        let expected = try autoreleasepool { () throws -> (day: String, candidate: String, entries: String, prayed: String) in
            let first = try ModelContainer(for: Schema(StudySchema.models), configurations: configuration)
            let writer = StudyActions(context: first.mainContext)
            try writer.setPrayerSettings(timeZoneID: "UTC")
            for row in writer.fetch(PrayerSettings.self) { row.firstDealConfirmed = true; row.setupManifestJSON = "{\"requestUIDs\":[],\"personUIDs\":[]}" }
            try first.mainContext.save()
            for uid in ["disk-aster", "disk-robin", "disk-fern", "disk-river", "disk-ash", "disk-sky"] {
                try writer.addPrayer(Prayers.Request(title: uid, body: "Made-up persisted prayer"), uid: uid)
            }
            let hand = try writer.ensurePrayerHand(at: instant)
            let uid = try XCTUnwrap(writer.prayerHand(on: hand.on)?.rows.first?.entry.prayerUID)
            try writer.prayed(prayerUID: uid, on: hand.on)
            return (hand.on, hand.candidateUID, hand.entriesJSON, uid)
        }
        // No original context/container is retained. Reopen the disk files independently.
        let reopened = try ModelContainer(for: Schema(StudySchema.models), configurations: configuration)
        let reader = StudyActions(context: reopened.mainContext)
        let saved = try reader.ensurePrayerHand(at: instant)
        XCTAssertEqual(saved.on, expected.day)
        XCTAssertEqual(saved.candidateUID, expected.candidate)
        XCTAssertEqual(saved.entriesJSON, expected.entries)
        XCTAssertTrue(try XCTUnwrap(reader.prayerHand(on: saved.on)?.rows.first).isPrayed)
        XCTAssertEqual(reader.prayerEvents(on: expected.day).compactMap(\.prayerUID), [expected.prayed])
        XCTAssertEqual(reader.fetch(PrayerHand.self).count, 1)
    }

    func testDealUsesOnlyLiveHistoryBeforeTheSharedDay() throws {
        try actions.setPrayerSettings(timeZoneID: "UTC", quota: 1)
        try request("before"); try request("today")
        let day = try actions.prayerDay(at: instant).key
        try actions.prayed(prayerUID: "before", on: Day.adding(-1, to: day))
        try actions.prayed(prayerUID: "today", on: day)
        try actions.prayed(prayerUID: "today", on: Day.adding(1, to: day))
        let old = try actions.prayed(prayerUID: "today", on: Day.adding(-2, to: day))
        let event = try XCTUnwrap(actions.prayerEvents().first { $0.on == old.on && $0.prayerUID == "today" })
        try actions.removePrayerEvent(event)
        let hand = try actions.ensurePrayerHand(at: instant)
        XCTAssertEqual(actions.prayerHand(on: hand.on)?.rows.compactMap { $0.entry.prayerUID }, ["today"])
    }

    func testActiveSnapshotExcludesRestingAnsweredRemovedMonumentsAndDailyDisabled() throws {
        try request("active")
        let resting = try request("resting"); try actions.restPrayer(resting)
        let answered = try request("answered"); try actions.answer(answered)
        let removed = try request("removed"); try actions.removePrayer(removed)
        var monument = Prayers.Request(title: "Monument", body: "Made-up words"); monument.isMonument = true
        try actions.addPrayer(monument, uid: "monument")
        var disabled = Prayers.Request(title: "Disabled", body: "Made-up words"); disabled.dailyEnabled = false
        try actions.addPrayer(disabled, uid: "disabled")
        let hand = try actions.ensurePrayerHand(at: instant)
        XCTAssertEqual(actions.prayerHand(on: hand.on)?.rows.compactMap { $0.entry.prayerUID }, ["active"])
    }

    func testOfflineCandidatesUseSmallestUIDAndKeepLosingTicks() throws {
        try request("winner"); try request("loser"); try request("unticked")
        let day = try actions.prayerDay(at: instant).key
        let losing = PrayerHand(uid: "late", on: day, candidateUID: "z",
                                entriesJSON: "[{\"prayerUID\":\"loser\",\"title\":\"Lost title\"},{\"prayerUID\":\"unticked\",\"title\":\"Unticked\"},{\"prayerUID\":\"winner\",\"title\":\"Winner\"}]")
        losing.createdAt = .distantPast
        let winning = PrayerHand(uid: "early", on: day, candidateUID: "a",
                                 entriesJSON: "[{\"prayerUID\":\"winner\",\"title\":\"Winner\"},{\"prayerUID\":null,\"title\":\"Unresolved\"}]")
        winning.createdAt = .distantFuture
        actions.context.insert(losing); actions.context.insert(winning); try actions.context.save()
        try actions.prayed(prayerUID: "winner", on: day)
        try actions.prayed(prayerUID: "loser", on: day)
        let resolved = try XCTUnwrap(actions.prayerHand(on: day))
        XCTAssertEqual(resolved.candidateUID, "a")
        XCTAssertEqual(resolved.rows.map { $0.entry.title }, ["Winner", "Unresolved"])
        XCTAssertEqual(resolved.alsoPrayed.compactMap { $0.entry.prayerUID }, ["loser"])
        XCTAssertTrue(resolved.alsoPrayed[0].isPrayed)
        XCTAssertEqual(try actions.ensurePrayerHand(at: instant).uid, winning.uid)
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 2, "Neither offline candidate is discarded")
        try actions.removePrayer(XCTUnwrap(actions.prayer("loser")))
        let removed = try XCTUnwrap(actions.prayerHand(on: day)?.alsoPrayed.first)
        XCTAssertEqual(removed.entry.title, "Lost title")
        XCTAssertNil(removed.item)
        XCTAssertTrue(removed.isPrayed)
    }

    func testImportedEmptyHandAndMissingEntriesAreNeverFilled() throws {
        try request("available")
        let day = try actions.prayerDay(at: instant).key
        let empty = PrayerHand(on: day, candidateUID: "a", entriesJSON: "[]", source: "imported")
        actions.context.insert(empty); try actions.context.save()
        XCTAssertEqual(try actions.ensurePrayerHand(at: instant).uid, empty.uid)
        XCTAssertTrue(try XCTUnwrap(actions.prayerHand(on: day)).rows.isEmpty)
        let tomorrow = Day.adding(1, to: day)
        let missing = PrayerHand(on: tomorrow, entriesJSON: "[{\"prayerUID\":\"missing\",\"title\":\"Saved title\"}]")
        actions.context.insert(missing); try actions.context.save()
        let row = try XCTUnwrap(actions.prayerHand(on: tomorrow)?.rows.first)
        XCTAssertEqual(row.entry.title, "Saved title")
        XCTAssertNil(row.item)
    }

    func testSharedTimeZoneControlsDayRatherThanDeviceCalendar() throws {
        try actions.setPrayerSettings(timeZoneID: "Asia/Tokyo")
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-12T23:30:00Z"))
        XCTAssertEqual(try actions.ensurePrayerHand(at: date).on, "2026-10-13")
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 1)
    }

    func testWallUsesOnlyExactEarlierAnniversariesAndKeepsLeapDay() throws {
        let leap = try request("leap"), ordinary = try request("ordinary"), undated = try request("undated")
        let nearby = try request("nearby"), sameYear = try request("same-year"), timestamp = try request("timestamp")
        try actions.answer(leap, on: .some("2024-02-29"), at: nil)
        try actions.answer(ordinary, on: .some("2025-02-28"), at: nil)
        try actions.answer(undated, on: .some(nil), at: nil)
        try actions.answer(nearby, on: .some("2025-02-27"), at: nil)
        try actions.answer(sameYear, on: .some("2026-02-28"), at: nil)
        try actions.answer(timestamp, at: instant)
        let wall = actions.allPrayers()
        XCTAssertEqual(Prayers.onThisDay(wall, day: "2026-02-28").map(\.id), ["ordinary"])
        XCTAssertEqual(Prayers.onThisDay(wall, day: "2028-02-29").map(\.id), ["leap"])
        XCTAssertFalse(Prayers.onThisDay(wall, day: "2027-03-01").contains { $0.id == "leap" })
        XCTAssertEqual(wall.filter(\.isAnswered).count, 6)
    }

    func testTodayNotePrayersExcludeTheHandAndAlsoPrayedWithoutDroppingOtherNotes() throws {
        let note = try actions.newNote(SermonRecord.anchor("made-up-session"),
                                       body: "Prayer: Made-up courage\nPrayer: Made-up patience\nPrayer: Made-up kindness")
        let prayers = actions.prayers(of: note)
        XCTAssertEqual(prayers.count, 3)
        try actions.addToDailyPrayers(prayers[0])
        try actions.addToDailyPrayers(prayers[1])
        let day = try actions.prayerDay(at: instant).key
        let winner = PrayerHand(on: day, candidateUID: "a", entriesJSON: String(decoding: try JSONEncoder().encode([
            Prayers.HandEntry(prayerUID: prayers[0].id, title: prayers[0].title),
        ]), as: UTF8.self))
        let loser = PrayerHand(on: day, candidateUID: "z", entriesJSON: String(decoding: try JSONEncoder().encode([
            Prayers.HandEntry(prayerUID: prayers[1].id, title: prayers[1].title),
        ]), as: UTF8.self))
        actions.context.insert(winner); actions.context.insert(loser); try actions.context.save()
        try actions.prayed(prayerUID: prayers[1].id, on: day)
        XCTAssertEqual(actions.todayNotePrayers(on: day).map(\.id), [prayers[2].id])
        XCTAssertEqual(actions.prayers(of: note).count, 3, "The note's own list is unchanged")
    }

    func testRequestEditorValidationBeforeAnyWrites() throws {
        var form = Prayers.Request(title: "  Courage  ", body: "  Made-up words  ")
        let validated = try actions.validatePrayerRequest(form)
        XCTAssertEqual(validated.title, "Courage"); XCTAssertEqual(validated.body, "Made-up words")
        form.subjectKind = "person"
        XCTAssertThrowsError(try actions.validatePrayerRequest(form))
        form.personName = "  Robin  "
        XCTAssertEqual(try actions.validatePrayerRequest(form).personName, "Robin")
        form.prayOnKind = "weekday"; form.prayOnValue = "MONDAY"
        XCTAssertEqual(try actions.validatePrayerRequest(form).prayOnValue, "monday")
        form.prayOnValue = "weekend"
        XCTAssertThrowsError(try actions.validatePrayerRequest(form))
        form.prayOnKind = "date"; form.prayOnValue = "2026-02-29"
        XCTAssertThrowsError(try actions.validatePrayerRequest(form))
        form.prayOnValue = "2028-02-29"
        XCTAssertNoThrow(try actions.validatePrayerRequest(form))
        form.body = " \n "
        XCTAssertThrowsError(try actions.validatePrayerRequest(form))
        form.body = String(repeating: "a", count: Prayers.bodyLimit + 1)
        XCTAssertThrowsError(try actions.validatePrayerRequest(form))
        form.body = "Words"; form.title = " "
        XCTAssertThrowsError(try actions.validatePrayerRequest(form))
        form.title = "Title"; form.priority = "urgent"
        XCTAssertThrowsError(try actions.validatePrayerRequest(form))
        form.priority = "normal"; form.category = "unknown"
        XCTAssertThrowsError(try actions.validatePrayerRequest(form))
        XCTAssertTrue(actions.fetch(QuestionFlag.self).isEmpty)
        XCTAssertTrue(actions.fetch(PrayerDetails.self).isEmpty)
        XCTAssertTrue(actions.fetch(PrayerRevision.self).isEmpty)
    }

    func testPresentationCacheReusesOneSnapshotUntilRevisionDayOrZoneChanges() throws {
        try request("first")
        _ = try actions.ensurePrayerHand(at: instant)
        let cache = Prayers.PresentationCache()
        XCTAssertFalse(try cache.load(actions, revision: 1, at: instant))
        let first = try XCTUnwrap(cache.snapshot)
        // An unrelated redraw/window/Timestamp must not re-read the prayer graph.
        try request("later")
        XCTAssertFalse(try cache.load(actions, revision: 1, at: instant.addingTimeInterval(60)))
        XCTAssertEqual(cache.snapshot?.id, first.id)
        XCTAssertFalse(cache.snapshot?.items.contains { $0.id == "later" } ?? true)
        XCTAssertFalse(try cache.load(actions, revision: 2, at: instant))
        XCTAssertNotEqual(cache.snapshot?.id, first.id)
        XCTAssertTrue(cache.snapshot?.items.contains { $0.id == "later" } ?? false)
        XCTAssertEqual(cache.snapshot?.hand.savedValue, first.hand.savedValue)
        let revised = try XCTUnwrap(cache.snapshot)
        try actions.setPrayerSettings(timeZoneID: "Asia/Tokyo")
        let late = instant.addingTimeInterval(10 * 3600)
        XCTAssertTrue(try cache.load(actions, revision: 3, at: late))
        XCTAssertEqual(cache.snapshot?.settings.timeZoneID, "Asia/Tokyo")
        XCTAssertEqual(cache.snapshot?.day, "2026-10-13")
        XCTAssertNotEqual(cache.snapshot?.id, revised.id)
    }

    func testExistingNextDayHandRefreshesNoteExclusionsWithoutARevisionOrSave() throws {
        let note = try actions.newNote(SermonRecord.anchor("synthetic-midnight"),
                                       body: "Prayer: Yesterday's made-up request\nPrayer: Tomorrow's made-up request\nPrayer: Always in the note list")
        let prayers = actions.prayers(of: note)
        for item in prayers.prefix(2) { try actions.addToDailyPrayers(item) }
        let day = try actions.prayerDay(at: instant).key
        for (on, index) in [(day, 0), (Day.adding(1, to: day), 1)] {
            let json = String(decoding: try JSONEncoder().encode([Prayers.HandEntry(prayerUID: prayers[index].id, title: prayers[index].title)]), as: UTF8.self)
            actions.context.insert(PrayerHand(on: on, entriesJSON: json, source: "imported"))
        }
        try actions.context.save()
        let cache = Prayers.PresentationCache()
        XCTAssertFalse(try cache.load(actions, revision: 4, at: instant))
        let yesterday = try XCTUnwrap(cache.snapshot)
        XCTAssertEqual(Set(yesterday.notePrayers.map(\.id)), Set([prayers[1].id, prayers[2].id]))
        XCTAssertFalse(try cache.load(actions, revision: 4, at: instant.addingTimeInterval(86400)))
        let today = try XCTUnwrap(cache.snapshot)
        XCTAssertNotEqual(today.id, yesterday.id)
        XCTAssertEqual(today.hand.requestUIDs, Set([prayers[1].id]))
        XCTAssertEqual(Set(today.notePrayers.map(\.id)), Set([prayers[0].id, prayers[2].id]))
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 2, "The imported hand is read, never dealt again")
    }

    func testPresentationBatchesLatestLiveUpdatesAndKeepsLosingHandExclusions() throws {
        let note = try actions.newNote(SermonRecord.anchor("synthetic-snapshot"), body: "Prayer: Made-up first\nPrayer: Made-up second\nPrayer: Made-up third")
        let prayers = actions.prayers(of: note)
        let day = try actions.prayerDay(at: instant).key
        for (candidate, item) in [("a", prayers[0]), ("z", prayers[1])] {
            let json = String(decoding: try JSONEncoder().encode([Prayers.HandEntry(prayerUID: item.id, title: item.title)]), as: UTF8.self)
            actions.context.insert(PrayerHand(on: day, candidateUID: candidate, entriesJSON: json))
        }
        try actions.context.save()
        try actions.prayed(prayerUID: prayers[1].id, on: day)
        let old = PrayerUpdate(uid: "same-update", prayerUID: prayers[0].id, on: day, text: "Old physical copy")
        old.updatedAt = instant
        let copy = PrayerUpdate(uid: "same-update", prayerUID: prayers[0].id, on: day, text: "Resolved copy")
        copy.updatedAt = instant.addingTimeInterval(1)
        let removed = PrayerUpdate(prayerUID: prayers[0].id, on: Day.adding(1, to: day), text: "Removed update")
        removed.removedAt = instant
        let other = PrayerUpdate(prayerUID: prayers[1].id, on: day, text: "Other request")
        for update in [old, copy, removed, other] { actions.context.insert(update) }
        try actions.context.save()
        let loaded = try actions.prayerPresentation(at: instant)
        XCTAssertFalse(loaded.didSave)
        XCTAssertEqual(loaded.presentation.latestUpdates[prayers[0].id]?.text, "Resolved copy")
        XCTAssertEqual(loaded.presentation.latestUpdates[prayers[1].id]?.text, "Other request")
        XCTAssertEqual(loaded.presentation.notePrayers.map(\.id), [prayers[2].id])
        XCTAssertEqual(loaded.presentation.hand.alsoPrayed.compactMap { $0.entry.prayerUID }, [prayers[1].id])
    }
}
