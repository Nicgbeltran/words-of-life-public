import SwiftData
import XCTest

@MainActor final class PrayerFinalSystemFixTests: XCTestCase {
    private let instant = ISO8601DateFormatter().date(from: "2026-10-13T08:00:00Z")!
    private let robin = "00000000-0000-4000-8000-000000000001"
    private let aster = "00000000-0000-4000-8000-000000000002"
    private let fern = "00000000-0000-4000-8000-000000000003"
    // StudyActions keeps the context, but the fixture must keep its in-memory
    // container alive too, including when a test discards the tuple's first value.
    private var fixtureContainer: ModelContainer?

    override func tearDown() {
        fixtureContainer = nil
        super.tearDown()
    }

    private func fixture() throws -> (ModelContainer, StudyActions) {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        fixtureContainer = container
        let actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "UTC")
        return (container, actions)
    }
    private func model(_ container: ModelContainer) throws -> AppModel {
        let name = "final-system-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        // No production preferences or archive/system-surfaces access.
        return AppModel(library: try Library.inMemory(), context: container.mainContext, defaults: defaults, keepsArchive: false)
    }
    private func hand(_ entries: [Prayers.HandEntry], actions: StudyActions, uid: String = "synthetic-hand", candidate: String = "0") throws -> PrayerHand {
        let row = PrayerHand(uid: uid, on: "2026-10-13", candidateUID: candidate, entriesJSON: try PrayerSchema.json(entries))
        actions.context.insert(row); try actions.context.save()
        return row
    }

    func testFailedCaptureCanCloseWithoutChangingFilesOrImmediatelyReopening() throws {
        let (container, actions) = try fixture(), app = try model(container)
        let folder = FileManager.default.temporaryDirectory.appending(path: "final-capture-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PrayerUIDraftStore(folder: folder), inbox = folder.appending(path: "Inbox")
        let intake = PrayerCaptureDraft(text: "Synthetic shared words")
        let recovery = PrayerUIDraft(id: intake.id.uuidString.lowercased(), kind: "capture", fields: ["body": "Synthetic edited words"])
        try store.save(recovery); try PrayerShareInbox.receive(intake, in: inbox)
        let recoveryFile = store.folder.appending(path: recovery.id + ".json")
        let originalBytes = try Data(contentsOf: recoveryFile)
        let owner = try PrayerUIDraftLease(store: store, id: recovery.id)
        try withExtendedLifetime(owner) {
            XCTAssertThrowsError(try PrayerCaptureRecovery(store: store, draft: recovery))
            app.beginPrayerCapture(intake, fromInbox: true)
            app.closePrayerCaptureWithoutChangingRecovery(intake.id)
            XCTAssertNil(app.prayerCapture)
            app.resumePrayerCaptureQueue()
            for pending in try PrayerShareInbox.pending(in: inbox) { app.beginPrayerCapture(pending, fromInbox: true) }
            XCTAssertNil(app.prayerCapture, "A failed intake must not trap the window in another sheet")
            XCTAssertEqual(try Data(contentsOf: recoveryFile), originalBytes)
            XCTAssertEqual(try PrayerShareInbox.pending(in: inbox), [intake])
            XCTAssertTrue(actions.fetch(PrayerWritingDraft.self).isEmpty)
            XCTAssertTrue(actions.fetch(PrayerEvent.self).isEmpty)
        }
        app.beginPrayerCapture(intake) // Deliberate Resume remains possible.
        XCTAssertEqual(app.prayerCapture?.id, intake.id)
    }

    func testCaptureRetryAcquiresReleasedLeaseAndReadsTheLatestRecovery() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "final-capture-retry-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PrayerUIDraftStore(folder: folder)
        var draft = PrayerUIDraft(kind: "capture", fields: ["body": "Earlier invented words"])
        try store.save(draft)
        var owner: PrayerUIDraftLease? = try PrayerUIDraftLease(store: store, id: draft.id)
        try withExtendedLifetime(owner) { XCTAssertThrowsError(try PrayerCaptureRecovery(store: store, draft: draft)) }
        draft.fields["body"] = "Latest invented words kept by the first window"; try store.save(draft)
        owner = nil
        let opened = try PrayerCaptureRecovery(store: store, draft: .init(id: draft.id, kind: "capture"))
        XCTAssertEqual(opened.draft, draft)
        try withExtendedLifetime(opened) { XCTAssertThrowsError(try PrayerUIDraftLease(store: store, id: draft.id)) }
    }

    func testUnreadableCaptureRecoveryStaysUnchangedAndCanRetryAfterRepair() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "final-capture-corrupt-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PrayerUIDraftStore(folder: folder), draft = PrayerUIDraft(kind: "capture")
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        let file = store.folder.appending(path: draft.id + ".json"), bytes = Data("Unreadable synthetic recovery".utf8)
        try bytes.write(to: file)
        XCTAssertThrowsError(try PrayerCaptureRecovery(store: store, draft: draft))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertNoThrow(try PrayerUIDraftLease(store: store, id: draft.id), "Failed recovery must release its acquired lease")
        try store.save(draft) // Simulate a deliberate repair of this synthetic fixture.
        let retry = try PrayerCaptureRecovery(store: store, draft: draft)
        XCTAssertEqual(retry.draft, draft)
    }

    func testDeferredCaptureDoesNotBlockOtherQueuedDraftsOrDismissAnotherEditor() throws {
        let (container, _) = try fixture(), app = try model(container)
        let first = PrayerCaptureDraft(text: "First"), deferred = PrayerCaptureDraft(text: "Deferred"), next = PrayerCaptureDraft(text: "Next")
        app.beginPrayerCapture(first); app.beginPrayerCapture(deferred); app.beginPrayerCapture(next)
        app.closePrayerCaptureWithoutChangingRecovery(deferred.id)
        XCTAssertEqual(app.prayerCapture, first)
        XCTAssertEqual(app.pendingPrayerCaptures, [next])
        app.finishPrayerCapture(first.id); app.resumePrayerCaptureQueue()
        XCTAssertEqual(app.prayerCapture, next)
    }

    func testReminderForecastMatchesSelectionForOriginalAndExtraPinsEvenAfterClearingExtras() throws {
        let (_, actions) = try fixture()
        for pin in [PrayerDealer.Pin.weekday(3), .date("2026-10-13")] {
            let uid = pin == .weekday(3) ? "weekday" : "date"
            var request = Prayers.Request(title: "Synthetic " + uid, body: "Made-up words")
            request.prayOnKind = pin == .weekday(3) ? "weekday" : "date"
            request.prayOnValue = pin == .weekday(3) ? "tuesday" : "2026-10-13"
            _ = try actions.addPrayer(request, uid: uid)
        }
        _ = try actions.addPrayer(.init(title: "Never prayed", body: "Made-up"), uid: "unpinned")
        _ = try actions.prayed(prayerUID: "weekday", on: "2026-10-12")
        _ = try actions.prayed(prayerUID: "date", on: "2026-10-12")
        try actions.setPrayerSettings(timeZoneID: "UTC", quota: 1)
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        _ = try actions.setPrayerReminderPolicy(.init(enabled: true, ownerDeviceID: "synthetic-device", maximum: 10), from: nil)
        for extra in [PrayerSchema.Schedule(weekdays: [5]), .init()] {
            for uid in ["weekday", "date"] {
                _ = try actions.setPrayerSchedule(uid, extra, from: actions.prayerVersionHeads(PrayerSchedule.self, targetUID: uid).first?.uid)
            }
            let input = try actions.prayerReminderInput()
            var forecast = input; forecast.savedHands = [:]
            let digest = try XCTUnwrap(PrayerReminders.plan(forecast, deviceID: "synthetic-device", now: instant, days: 1).first)
            let selected = try actions.prayerSelectionEntries(day: .init(key: "2026-10-13", weekday: 3), settings: input.settings, items: actions.prayers(), events: actions.prayerEvents())
            XCTAssertEqual(digest.entries.map(\.uid), selected.compactMap(\.prayerUID))
            XCTAssertEqual(Set(digest.entries.map(\.uid)), ["weekday", "date"], "Original pins must overflow the quota even on a nonmatching extra day")
            let thursday = instant.addingTimeInterval(2 * 86400)
            let extraDigest = try XCTUnwrap(PrayerReminders.plan(forecast, deviceID: "synthetic-device", now: thursday, days: 1).first)
            let extraSelected = try actions.prayerSelectionEntries(day: .init(key: "2026-10-15", weekday: 5), settings: input.settings, items: actions.prayers(), events: actions.prayerEvents())
            XCTAssertEqual(extraDigest.entries.map(\.uid), extraSelected.compactMap(\.prayerUID))
            if !extra.weekdays.isEmpty { XCTAssertEqual(Set(extraDigest.entries.map(\.uid)), ["weekday", "date"]) }
        }
    }

    func testOriginalDatedPinKeepsAdvanceNoticeAlongsideAddedAndClearedSchedules() throws {
        let (_, actions) = try fixture()
        var request = Prayers.Request(title: "Synthetic appointment", body: "Made-up")
        request.prayOnKind = "date"; request.prayOnValue = "2026-10-16"
        _ = try actions.addPrayer(request, uid: "dated")
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        _ = try actions.setPrayerReminderPolicy(.init(enabled: true, ownerDeviceID: "synthetic-device", leadDays: 3), from: nil)
        for schedule in [PrayerSchema.Schedule(weekdays: [5], startsOn: "2026-10-20"), .init()] {
            _ = try actions.setPrayerSchedule("dated", schedule, from: actions.prayerVersionHeads(PrayerSchedule.self, targetUID: "dated").first?.uid)
            let input = try actions.prayerReminderInput()
            XCTAssertTrue(try XCTUnwrap(input.requests.first).importantDays.contains("2026-10-16"))
            let digest = try XCTUnwrap(PrayerReminders.plan(input, deviceID: "synthetic-device", now: instant, days: 1).first)
            XCTAssertEqual(digest.entries, [.init(uid: "dated", title: request.title, on: "2026-10-16", kind: .advance)])
        }
    }

    func testReadinessAcceptsReadableSavedPersonCardWithoutEnrollmentAndRejectsMissingRemovedOrConflictedCards() throws {
        let (_, actions) = try fixture()
        let card = try actions.setPersonPrayerCard(.init(personUID: robin, name: "Robin", dailyEnabled: false))
        let saved = try hand([.init(prayerUID: "person-card/" + robin, title: "Saved Robin")], actions: actions)
        let original = saved.entriesJSON
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).item.state, .ready)
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).unresolvedEntries, 0)
        let changed = try actions.setPersonPrayerCard(.init(personUID: robin, name: "Robin", removed: true), from: card.uid)
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).unresolvedEntries, 1)
        _ = try actions.setPersonPrayerCard(.init(personUID: robin, name: "Robin"), from: changed.uid)
        _ = try actions.setPersonPrayerCard(.init(personUID: robin, name: "Another Robin"), from: changed.uid)
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).unresolvedEntries, 1, "A competing card is not a committed readable target")
        saved.entriesJSON = try PrayerSchema.json([Prayers.HandEntry(prayerUID: "person-card/" + aster, title: "Absent person")]); try actions.context.save()
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).unresolvedEntries, 1)
        XCTAssertTrue(actions.fetch(PrayerEvent.self).isEmpty)
        XCTAssertEqual(try actions.resolvedPrayerHandEntries(saved).first?.title, "Absent person")
        XCTAssertTrue(original.contains("Saved Robin"))
    }

    func testReadinessResolvesReviewedAliasesAndMergeRedirectsWithoutChangingFrozenHand() throws {
        let (_, actions) = try fixture()
        _ = try actions.addPrayer(.init(title: "Synthetic A", body: "Made-up"), uid: "a")
        _ = try actions.addPrayer(.init(title: "Synthetic B", body: "Made-up"), uid: "b")
        let saved = try hand([.init(prayerUID: "a", title: "Frozen A"), .init(prayerUID: nil, title: "Old label")], actions: actions)
        let original = saved.entriesJSON
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).unresolvedEntries, 1)
        _ = try actions.linkHistoricalPrayerEntry(.init(handUID: saved.uid, index: 1, originalTitle: "Old label", prayerUID: "a"), from: nil)
        _ = try actions.mergePrayers(sourceUID: "a", destinationUID: "b", reviewedManifest: actions.prayerMergeManifest("a"), reason: "Synthetic reviewed merge")
        let ready = PrayerAvailability.scan(actions, at: instant)
        XCTAssertEqual(ready.unresolvedEntries, 0); XCTAssertEqual(ready.item.state, .ready)
        XCTAssertEqual(saved.entriesJSON, original)
        XCTAssertTrue(actions.fetch(PrayerEvent.self).isEmpty)
        try actions.removePrayer(try XCTUnwrap(actions.prayer("b")))
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).unresolvedEntries, 2, "A live source redirect cannot make a removed destination available")
    }

    func testReadinessDoesNotAcceptRemovedAliasOrAliasForDifferentFrozenWords() throws {
        let (_, actions) = try fixture()
        _ = try actions.addPrayer(.init(title: "Synthetic", body: "Made-up"), uid: "target")
        let saved = try hand([.init(prayerUID: nil, title: "Original label")], actions: actions)
        let alias = try actions.linkHistoricalPrayerEntry(.init(handUID: saved.uid, index: 0, originalTitle: "Original label", prayerUID: "target"), from: nil)
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).unresolvedEntries, 0)
        alias.removedAt = .now; try actions.context.save()
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).unresolvedEntries, 1)
        alias.removedAt = nil
        saved.entriesJSON = try PrayerSchema.json([Prayers.HandEntry(prayerUID: nil, title: "Different frozen words")]); try actions.context.save()
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).unresolvedEntries, 1)
    }

    func testFocusIncludesPersonCardCategoriesInSavedManualAndAlsoPrayedRowsWithoutChangingStore() throws {
        let (_, actions) = try fixture()
        for (uid, name, category) in [(robin, "Robin", "personal"), (aster, "Aster", "personal"), (fern, "Fern", "church")] {
            _ = try actions.setPersonPrayerCard(.init(personUID: uid, name: name, category: category))
        }
        let saved = try hand([.init(prayerUID: "person-card/" + robin, title: "Saved Robin"), .init(prayerUID: "person-card/" + fern, title: "Saved Fern")], actions: actions)
        _ = try actions.addToPrayerSession(.init(on: "2026-10-13", personUID: aster, title: "Manual Aster"))
        _ = try actions.prayed(personUID: aster, on: "2026-10-13")
        let original = saved.entriesJSON, events = actions.fetch(PrayerEvent.self).count
        let snapshot = try actions.prayerPresentation(at: instant, preparesDay: false).presentation
        let filtered = snapshot.filtered(category: "personal")
        XCTAssertEqual(filtered.hand.rows.compactMap { $0.entry.prayerUID }, ["person-card/" + robin])
        XCTAssertEqual(filtered.hand.manualRows.compactMap { $0.entry.prayerUID }, ["person-card/" + aster])
        XCTAssertEqual(filtered.hand.alsoPrayed.compactMap { $0.entry.prayerUID }, ["person-card/" + aster])
        XCTAssertEqual(snapshot.filtered(category: "church").hand.rows.first?.entry.prayerUID, "person-card/" + fern)
        XCTAssertEqual(snapshot.hand.rows.count, 2); XCTAssertEqual(saved.entriesJSON, original)
        XCTAssertEqual(actions.fetch(PrayerEvent.self).count, events); XCTAssertFalse(actions.context.hasChanges)
    }

    func testReminderPrivacyCopyDescribesCurrentOffByDefaultGenericOneDeviceDigest() {
        let words = PrayerReminders.privacyDescription
        XCTAssertTrue(words.contains("start off")); XCTAssertTrue(words.contains("one chosen device"))
        XCTAssertTrue(words.contains("daily digest")); XCTAssertTrue(words.contains("generic lock-screen"))
        XCTAssertTrue(words.contains("one-time choice"))
        XCTAssertFalse(words.contains("future")); XCTAssertFalse(words.contains("no reminders in this release"))
        XCTAssertFalse(PrayerSchema.Reminder().enabled)
    }
}
