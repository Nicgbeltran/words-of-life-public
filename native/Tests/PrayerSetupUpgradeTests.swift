import SwiftData
import XCTest

@MainActor final class PrayerSetupUpgradeTests: XCTestCase {
    private var container: ModelContainer!
    private var actions: StudyActions!
    private var defaults: UserDefaults!
    private var model: AppModel!
    private let suite = "PrayerSetupUpgradeTests-" + UUID().uuidString
    private let instant = Date(timeIntervalSince1970: 1_791_806_400)
    private let zone = "Asia/Tokyo"

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        model = AppModel(library: try Library.inMemory(), context: container.mainContext, defaults: defaults, keepsArchive: false)
    }

    override func tearDown() async throws {
        model = nil
        defaults.removePersistentDomain(forName: suite)
        defaults = nil; actions = nil; container = nil
    }

    /// The old schema had settings, requests and immutable hands, but no setup
    /// confirmations or manifest. New defaulted fields therefore read false/empty.
    @discardableResult
    private func legacyStudy(entries: [Prayers.HandEntry]? = nil, prayed: Bool = true) throws -> PrayerHand {
        // Build legacy rows directly: no new association/schedule versions or
        // current action's metadata history should make the old graph seem newer.
        for (uid, title, words) in [("legacy-robin", "Imported Robin", "Made-up imported words"),
                                    ("legacy-aster", "Imported Aster", "Other made-up imported words")] {
            let flag = QuestionFlag(uid: uid, kind: "request", purpose: .prayer)
            flag.label = title; flag.prayerState = "active"
            let details = PrayerDetails(uid: uid); details.body = words
            let revision = PrayerRevision(prayerUID: uid, body: words)
            container.mainContext.insert(flag); container.mainContext.insert(details); container.mainContext.insert(revision)
        }
        let settings = PrayerSettings()
        settings.timeZoneID = zone; settings.quota = 1; settings.perCategory = 1
        settings.createdAt = instant.addingTimeInterval(-86400); settings.updatedAt = settings.createdAt
        container.mainContext.insert(settings)
        let day = try XCTUnwrap(PrayerDealer.day(for: instant, timeZoneID: zone)).key
        let selected = entries ?? [.init(prayerUID: "legacy-robin", title: "Original saved Robin title")]
        let hand = PrayerHand(on: day, candidateUID: "legacy-saved-candidate", entriesJSON: String(decoding: try JSONEncoder().encode(selected), as: UTF8.self), source: "imported")
        container.mainContext.insert(hand)
        try container.mainContext.save()
        if prayed { try actions.prayed(prayerUID: "legacy-robin", on: day, evidence: "imported") }
        return hand
    }

    func testLegacyPrayerAndTodayShowSavedHandAndActionableSetupWithoutWriting() throws {
        let hand = try legacyStudy()
        let history = actions.fetch(HistoryEvent.self).count
        for open in [{ self.model.showPrayer() }, { self.model.showToday() }] {
            open()
            model.loadPrayerPresentation(at: instant)
            let page = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
            XCTAssertNil(model.problem)
            XCTAssertNil(model.pulse.prayerPresentation.loadError)
            XCTAssertEqual(page.setupState, .confirmSharedZone)
            XCTAssertTrue(page.hasSavedHand)
            XCTAssertEqual(page.settings.timeZoneID, zone)
            XCTAssertEqual(page.hand.candidateUID, hand.candidateUID)
            XCTAssertEqual(page.hand.rows.map(\.entry.title), ["Original saved Robin title"])
            XCTAssertTrue(try XCTUnwrap(page.hand.rows.first).isPrayed)
            XCTAssertEqual(Set(page.items.map(\.id)), ["legacy-robin", "legacy-aster"])
        }
        XCTAssertFalse(actions.prayerSettings().setupConfirmed)
        XCTAssertFalse(actions.prayerSettings().firstDealConfirmed)
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 1)
        XCTAssertEqual(actions.fetch(HistoryEvent.self).count, history)
        XCTAssertEqual(actions.prayerEvents().count, 1)
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testLegacyNextDayOffersSetupRatherThanErrorOrAnImaginarySavedEmptyHand() throws {
        let old = try legacyStudy()
        model.loadPrayerPresentation(at: instant.addingTimeInterval(86400))
        let page = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
        XCTAssertNil(model.problem)
        XCTAssertEqual(page.setupState, .confirmSharedZone)
        XCTAssertFalse(page.hasSavedHand)
        XCTAssertEqual(page.items.count, 2)
        XCTAssertEqual(actions.fetch(PrayerHand.self).map(\.candidateUID), [old.candidateUID])
        XCTAssertEqual(actions.prayerEvents().count, 1)
    }

    func testReviewedLegacySetupKeepsTheExactHandTicksZoneAndNormalNextDayDealing() throws {
        let original = try legacyStudy()
        let json = original.entriesJSON
        let preview = try actions.previewPrayerSelection(timeZoneID: zone, at: instant)
        XCTAssertEqual(preview.map(\.title), ["Original saved Robin title"])
        XCTAssertFalse(actions.prayerSettings().setupConfirmed, "Review alone never confirms setup")
        let confirmed = try actions.configurePrayerAndDeal(timeZoneID: zone, reviewedEntries: preview, at: instant)
        XCTAssertEqual(confirmed.candidateUID, original.candidateUID)
        XCTAssertEqual(confirmed.entriesJSON, json)
        XCTAssertTrue(actions.prayerSettings().setupConfirmed)
        XCTAssertTrue(actions.prayerSettings().firstDealConfirmed)
        XCTAssertNoThrow(try actions.checkPrayerSetupReadiness(actions.prayerSettings()))
        model.changed(); model.loadPrayerPresentation(at: instant)
        let ready = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
        XCTAssertEqual(ready.setupState, .ready)
        XCTAssertTrue(try XCTUnwrap(ready.hand.rows.first).isPrayed)
        model.loadPrayerPresentation(at: instant.addingTimeInterval(86400))
        let tomorrow = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
        XCTAssertNil(model.problem)
        XCTAssertEqual(tomorrow.setupState, .ready)
        XCTAssertTrue(tomorrow.hasSavedHand)
        XCTAssertEqual(tomorrow.hand.rows.count, 1)
        XCTAssertEqual(tomorrow.settings.timeZoneID, zone)
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 2)
        XCTAssertEqual(actions.prayerEvents().count, 1, "Setup and tomorrow's deal record no prayer")
    }

    func testLegacyIntentionalEmptyAndUnresolvedSavedHandsAreKeptThroughReview() throws {
        let empty = try legacyStudy(entries: [], prayed: false)
        model.loadPrayerPresentation(at: instant)
        XCTAssertTrue(try XCTUnwrap(model.pulse.prayerPresentation.snapshot).hasSavedHand)
        XCTAssertEqual(try actions.configurePrayerAndDeal(timeZoneID: zone, reviewedEntries: [], at: instant).uid, empty.uid)
        XCTAssertEqual(empty.entriesJSON, "[]")
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 1)
        let tomorrow = instant.addingTimeInterval(86400)
        let day = try XCTUnwrap(PrayerDealer.day(for: tomorrow, timeZoneID: zone)).key
        let entries = [Prayers.HandEntry(prayerUID: "not-arrived", title: "Saved unavailable request")]
        let missing = PrayerHand(on: day, entriesJSON: String(decoding: try JSONEncoder().encode(entries), as: UTF8.self), source: "imported")
        container.mainContext.insert(missing); try container.mainContext.save()
        let preview = try actions.previewPrayerSelection(timeZoneID: zone, at: tomorrow)
        XCTAssertEqual(preview, entries)
        XCTAssertEqual(try actions.configurePrayerAndDeal(timeZoneID: zone, reviewedEntries: preview, at: tomorrow).uid, missing.uid)
        model.changed(); model.loadPrayerPresentation(at: tomorrow)
        let row = try XCTUnwrap(model.pulse.prayerPresentation.snapshot?.hand.rows.first)
        XCTAssertNil(row.item)
        XCTAssertEqual(row.entry, entries[0])
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }

    func testFreshAndZoneOnlyStudiesExposeEachConfirmationStageWithoutDealing() throws {
        model.loadPrayerPresentation(at: instant)
        let fresh = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
        XCTAssertEqual(fresh.setupState, .confirmSharedZone)
        XCTAssertFalse(fresh.hasSavedHand)
        XCTAssertNil(model.problem)
        XCTAssertTrue(actions.fetch(PrayerSettings.self).isEmpty)
        try actions.setPrayerSettings(timeZoneID: zone)
        model.changed(); model.loadPrayerPresentation(at: instant)
        let zoneOnly = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
        XCTAssertEqual(zoneOnly.setupState, .reviewFirstSelection)
        XCTAssertFalse(zoneOnly.hasSavedHand)
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }

    func testArchiveWithAbsentConfirmationFieldsShowsWorkingLegacySetup() throws {
        let hand = try legacyStudy()
        var archive = try Prayers.exportRows(container.mainContext)
        var rows = try XCTUnwrap(archive["settings"] as? [[String: Any]])
        for index in rows.indices {
            for key in ["setup_confirmed", "first_deal_confirmed", "setup_manifest_json"] { rows[index].removeValue(forKey: key) }
        }
        archive["settings"] = rows
        let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        // The prayer archive's flags live in the study's question section.
        for source in actions.fetch(QuestionFlag.self) {
            let flag = QuestionFlag(uid: source.uid, kind: "request", purpose: .prayer)
            flag.label = source.label; flag.prayerState = source.prayerState
            restored.mainContext.insert(flag)
        }
        try restored.mainContext.save()
        _ = try Prayers.importRows(archive, context: restored.mainContext)
        let reader = StudyActions(context: restored.mainContext)
        let page = try reader.prayerPresentation(at: instant, preparesDay: false).presentation
        XCTAssertEqual(page.setupState, .confirmSharedZone)
        XCTAssertTrue(page.hasSavedHand)
        XCTAssertEqual(page.hand.candidateUID, hand.candidateUID)
        XCTAssertTrue(try XCTUnwrap(page.hand.rows.first).isPrayed)
        XCTAssertEqual(page.settings.timeZoneID, zone)
    }

    func testLegacyRemindersStayOffAndRequireReviewedSetupBeforeOptIn() throws {
        try legacyStudy()
        XCTAssertTrue(try actions.prayerReminderChoices().isEmpty)
        let before = try actions.prayerReminderInput(includeChoices: true)
        XCTAssertFalse(before.policy.enabled)
        XCTAssertTrue(PrayerReminders.plan(before, deviceID: "synthetic-device", now: instant).isEmpty)
        var policy = PrayerSchema.Reminder(); policy.enabled = true; policy.ownerDeviceID = "synthetic-device"
        XCTAssertThrowsError(try actions.saveReviewedPrayerReminder(policy, observed: []))
        XCTAssertTrue(try actions.prayerReminderChoices().isEmpty)
        let preview = try actions.previewPrayerSelection(timeZoneID: zone, at: instant)
        try actions.configurePrayerAndDeal(timeZoneID: zone, reviewedEntries: preview, at: instant)
        XCTAssertFalse(try actions.prayerReminderInput(includeChoices: true).policy.enabled, "Confirming setup does not opt into reminders")
        try actions.saveReviewedPrayerReminder(policy, observed: [])
        let input = try actions.prayerReminderInput()
        XCTAssertFalse(PrayerReminders.plan(input, deviceID: "synthetic-device", now: instant).isEmpty)
        XCTAssertTrue(PrayerReminders.plan(input, deviceID: "other-device", now: instant).isEmpty)
        XCTAssertEqual(actions.prayerEvents().count, 1)
    }

    func testFailedLegacyConfirmationRetainsTheWorkingSetupAndAllEvidence() throws {
        let hand = try legacyStudy()
        enum Failure: Error { case injected }
        let failing = StudyActions(context: container.mainContext, prayerSave: { _ in throw Failure.injected })
        let preview = try actions.previewPrayerSelection(timeZoneID: zone, at: instant)
        XCTAssertThrowsError(try failing.configurePrayerAndDeal(timeZoneID: zone, reviewedEntries: preview, at: instant))
        model.loadPrayerPresentation(at: instant)
        let page = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
        XCTAssertNil(model.problem)
        XCTAssertEqual(page.setupState, .confirmSharedZone)
        XCTAssertEqual(page.hand.candidateUID, hand.candidateUID)
        XCTAssertTrue(try XCTUnwrap(page.hand.rows.first).isPrayed)
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    #if DEBUG
    func testPrayerDemoFixtureUsesReviewedSetupAndKeepsFiveSavedRowsOnRepeat() throws {
        let first = try PrayerDemoFixture.seed(actions, timeZoneID: "UTC", at: instant)
        let json = first.entriesJSON
        let settings = actions.prayerSettings()
        XCTAssertTrue(settings.setupConfirmed)
        XCTAssertTrue(settings.firstDealConfirmed)
        XCTAssertNoThrow(try actions.checkPrayerSetupReadiness(settings))
        let hand = try XCTUnwrap(actions.prayerHand(on: first.on))
        // Decision 187: five for others (the fixture's size), then his own two (up to four).
        XCTAssertEqual(hand.rows.filter { $0.item?.details?.subjectKind != "self" }.count, 5)
        XCTAssertEqual(hand.rows.filter { $0.item?.details?.subjectKind == "self" }.count, 2)
        XCTAssertTrue(hand.rows.allSatisfy { $0.item != nil })
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        let uid = try XCTUnwrap(hand.rows.first?.entry.prayerUID)
        try actions.prayed(prayerUID: uid, on: first.on)
        let repeated = try PrayerDemoFixture.seed(actions, timeZoneID: "UTC", at: instant)
        XCTAssertEqual(repeated.candidateUID, first.candidateUID)
        XCTAssertEqual(repeated.entriesJSON, json)
        model.loadPrayerPresentation(at: instant)
        let page = try XCTUnwrap(model.pulse.prayerPresentation.snapshot)
        XCTAssertNil(model.problem)
        XCTAssertEqual(page.setupState, .ready)
        XCTAssertTrue(try XCTUnwrap(page.hand.rows.first).isPrayed)
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 1)
        XCTAssertEqual(actions.prayerEvents().count, 1)
    }
    #endif
}
