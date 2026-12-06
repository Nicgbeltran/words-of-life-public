import XCTest
import SwiftData

@MainActor
final class PrayerFinalPrayerFixTests: XCTestCase {
    private var container: ModelContainer!
    private var actions: StudyActions!
    private let person = "10000000-0000-4000-8000-000000000001"
    private let otherPerson = "10000000-0000-4000-8000-000000000002"
    private let day = "2026-10-13"
    private enum Failure: Error { case injected }

    override func setUpWithError() throws {
        container = try ModelContainer(for: Schema(StudySchema.models),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "UTC", quota: 20, perCategory: 20)
    }

    override func tearDownWithError() throws { actions = nil; container = nil }

    @discardableResult private func add(_ uid: String) throws -> PrayerItem {
        try actions.addPrayer(title: "Synthetic " + uid, body: "Made-up request words", uid: uid)
        return try XCTUnwrap(actions.prayer(uid))
    }

    private func current(_ uid: String) throws -> PrayerItem { try XCTUnwrap(actions.prayer(uid)) }
    private func merge(_ source: String, into destination: String) throws {
        try actions.mergePrayers(sourceUID: source, destinationUID: destination,
                                 reviewedManifest: actions.prayerMergeManifest(source), reason: "Reviewed synthetic duplicate")
    }

    func testBulkResumeUndoRestoresCompleteDatedRestAndEligibility() throws {
        let item = try add("dated-rest")
        try actions.restPrayer(item, until: "2026-10-20")
        let before = try XCTUnwrap(actions.prayerState(item.id))
        let token = try actions.applyPrayerUIBulk(item.id, original: PrayerUI.request(try current(item.id)),
                                                 change: .init(category: "church", resting: false))
        XCTAssertFalse(try current(item.id).isResting)
        try actions.undoPrayerUIBulk(token)
        XCTAssertEqual(try actions.prayerState(item.id), before)
        XCTAssertEqual(try current(item.id).details?.category, "personal")
        XCTAssertFalse(try actions.prayerEligible(current(item.id), on: "2026-10-19"))
        XCTAssertTrue(try actions.prayerEligible(current(item.id), on: "2026-10-20"))
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }

    func testBulkUndoKeepsStateExplanationAndPriorEpisodeIdentity() throws {
        let item = try add("state-fields")
        try actions.prayerTransaction {
            let flag = try XCTUnwrap(item.flag)
            try actions.appendPrayerState(flag, state: "resting", on: "2026-10-01", explanation: "Synthetic rest reason",
                                           episodeUID: "synthetic-earlier-episode", resumeOn: "2026-10-20")
            flag.prayerState = "resting"
        }
        let before = try actions.prayerState(item.id)
        let token = try actions.applyPrayerUIBulk(item.id, original: PrayerUI.request(try current(item.id)), change: .init(resting: false))
        try actions.undoPrayerUIBulk(token)
        XCTAssertEqual(try actions.prayerState(item.id), before)
    }

    func testFailedDatedRestUndoLeavesDeadlineAndMetadataRetryable() throws {
        let item = try add("undo-failure")
        try actions.restPrayer(item, until: "2026-10-20")
        let token = try actions.applyPrayerUIBulk(item.id, original: PrayerUI.request(try current(item.id)), change: .init(category: "church", resting: false))
        let history = actions.fetch(HistoryEvent.self).count
        let failing = StudyActions(context: container.mainContext, prayerSave: { _ in throw Failure.injected })
        XCTAssertThrowsError(try failing.undoPrayerUIBulk(token))
        XCTAssertFalse(container.mainContext.hasChanges)
        XCTAssertFalse(try current(item.id).isResting)
        XCTAssertEqual(try current(item.id).details?.category, "church")
        XCTAssertEqual(actions.fetch(HistoryEvent.self).count, history)
        try actions.undoPrayerUIBulk(token)
        XCTAssertEqual(try actions.prayerState(item.id)?.resumeOn, "2026-10-20")
    }

    func testGroupRequiresConfirmationAndPreflightsAllTargets() throws {
        let item = try add("group-first")
        XCTAssertThrowsError(try actions.recordPrayerUIGroup([item.id], on: day, confirmed: false))
        XCTAssertThrowsError(try actions.recordPrayerUIGroup([], on: day, confirmed: true))
        XCTAssertThrowsError(try actions.recordPrayerUIGroup([item.id, "missing"], on: day, confirmed: true))
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testGroupCommitsOnceAndUndoRetainsExistingImportedAndTappedEvidence() throws {
        for uid in ["group-new", "group-imported", "group-tapped"] { try add(uid) }
        try actions.prayed(prayerUID: "group-imported", on: day, evidence: "imported")
        try actions.prayed(prayerUID: "group-tapped", on: day)
        let before = try actions.resolvedPrayerEvents()
        var saves = 0
        let counted = StudyActions(context: container.mainContext, prayerSave: { context in saves += 1; try context.save() })
        let token = try counted.recordPrayerUIGroup(["group-new", "group-imported", "group-tapped", "group-new"], on: day, confirmed: true)
        XCTAssertEqual(saves, 1)
        XCTAssertEqual(token.created.count, 1)
        XCTAssertEqual(try actions.resolvedPrayerEvents().filter(\.isLive).count, 3)
        for event in before { XCTAssertTrue(try actions.resolvedPrayerEvents().contains(event)) }
        let repeated = try actions.recordPrayerUIGroup(token.requestUIDs, on: day, confirmed: true)
        XCTAssertTrue(repeated.created.isEmpty)
        try counted.undoPrayerUIGroup(token)
        XCTAssertEqual(saves, 2)
        XCTAssertEqual(Set(try actions.resolvedPrayerEvents().filter(\.isLive).compactMap(\.prayerUID)), ["group-imported", "group-tapped"])
        XCTAssertEqual(try actions.resolvedPrayerEvents().first { $0.prayerUID == "group-new" }?.isLive, false)
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
    }

    func testGroupSaveFailureRollsBackEveryEventAndRetryCreatesNoDuplicates() throws {
        for uid in ["a", "b"] { try add(uid) }
        let history = actions.fetch(HistoryEvent.self).count
        let failing = StudyActions(context: container.mainContext, prayerSave: { _ in throw Failure.injected })
        XCTAssertThrowsError(try failing.recordPrayerUIGroup(["a", "b"], on: day, confirmed: true))
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
        XCTAssertEqual(actions.fetch(HistoryEvent.self).count, history)
        XCTAssertFalse(container.mainContext.hasChanges)
        try add("unrelated-later-save")
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
        let retry = try actions.recordPrayerUIGroup(["a", "b"], on: day, confirmed: true)
        XCTAssertEqual(retry.created.count, 2)
        XCTAssertEqual(actions.fetch(PrayerEvent.self).count, 2)
    }

    func testCancelledGroupTargetRollsBackEarlierTargets() throws {
        for uid in ["a", "z-cancelled"] { try add(uid) }
        try actions.prayed(prayerUID: "z-cancelled", on: day)
        try actions.removePrayerEvent(XCTUnwrap(actions.prayerEvents().first))
        let before = try actions.resolvedPrayerEvents()
        XCTAssertThrowsError(try actions.recordPrayerUIGroup(["a", "z-cancelled"], on: day, confirmed: true))
        XCTAssertEqual(try actions.resolvedPrayerEvents(), before)
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testGroupUndoRejectsLaterCorrectionWithoutCancellingAnyOtherRecord() throws {
        for uid in ["a", "b"] { try add(uid) }
        let token = try actions.recordPrayerUIGroup(["a", "b"], on: day, confirmed: true)
        let changed = try XCTUnwrap(token.created.first { $0.event.prayerUID == "b" })
        try actions.removePrayerEvent(changed.event)
        try actions.removePrayerEvent(changed.event, restore: true)
        let before = try actions.resolvedPrayerEvents()
        XCTAssertThrowsError(try actions.undoPrayerUIGroup(token))
        XCTAssertEqual(try actions.resolvedPrayerEvents(), before)
        XCTAssertTrue(try actions.resolvedPrayerEvents().allSatisfy(\.isLive))
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testFailedGroupUndoRollsBackAllCancellationsAndRemainsRetryable() throws {
        for uid in ["a", "b"] { try add(uid) }
        let token = try actions.recordPrayerUIGroup(["a", "b"], on: day, confirmed: true)
        let before = try actions.resolvedPrayerEvents()
        let failing = StudyActions(context: container.mainContext, prayerSave: { _ in throw Failure.injected })
        XCTAssertThrowsError(try failing.undoPrayerUIGroup(token))
        XCTAssertEqual(try actions.resolvedPrayerEvents(), before)
        XCTAssertTrue(actions.fetch(PrayerEventChange.self).isEmpty)
        XCTAssertFalse(container.mainContext.hasChanges)
        try actions.undoPrayerUIGroup(token)
        XCTAssertTrue(try actions.resolvedPrayerEvents().allSatisfy { !$0.isLive })
    }

    func testGroupDeduplicatesMergedIdentitiesAndKeepsSourceEvidence() throws {
        try add("source"); try add("destination")
        try actions.prayed(prayerUID: "source", on: day, evidence: "imported")
        try merge("source", into: "destination")
        let before = try actions.resolvedPrayerEvents()
        let existing = try actions.recordPrayerUIGroup(["source", "destination"], on: day, confirmed: true)
        XCTAssertEqual(existing.requestUIDs, ["destination"])
        XCTAssertTrue(existing.created.isEmpty)
        XCTAssertEqual(try actions.resolvedPrayerEvents(), before)
        let next = try actions.recordPrayerUIGroup(["source", "destination"], on: "2026-10-14", confirmed: true)
        XCTAssertEqual(next.created.count, 1)
        XCTAssertEqual(next.created.first?.event.prayerUID, "destination")
        try actions.undoPrayerUIGroup(next)
        XCTAssertEqual(try actions.resolvedPrayerEvents().filter(\.isLive), before)
    }

    func testWeekForecastMatchesDealerForSchedulesRestEndingsAndPersonCardsWithoutWrites() throws {
        for uid in ["resume", "weekday", "recurring", "daily-period", "ended", "changed", "answered"] { try add(uid) }
        try actions.restPrayer(current("resume"), until: "2026-10-15")
        try actions.endPrayer(current("ended"), disposition: "no-longer-current", on: day)
        try actions.endPrayer(current("changed"), disposition: "situation-changed", on: day)
        try actions.answer(current("answered"), text: "Made-up answer", on: .some(day))
        try actions.setPrayerSchedule("weekday", .init(weekdays: [3, 5]), from: nil)
        try actions.setPrayerSchedule("recurring", .init(everyDays: 2, startsOn: day), from: nil)
        try actions.setPrayerSchedule("daily-period", .init(dailyFrom: "2026-10-14", dailyThrough: "2026-10-16"), from: nil)
        try actions.setPersonPrayerCard(.init(personUID: person, name: "Robin Example", dailyEnabled: true))
        try actions.setPersonPrayerCard(.init(personUID: otherPerson, name: "Inactive Example", dailyEnabled: false))
        let items = actions.prayers(), events = try actions.resolvedPrayerEvents(), settings = actions.prayerSettings()
        let historyCount = actions.fetch(HistoryEvent.self).count
        let forecast = try PrayerUI.weekForecast(actions, items: items, events: events, heads: [:], startingOn: day, settings: settings)
        XCTAssertEqual(forecast.count, 7)
        for value in forecast {
            let date = try XCTUnwrap(PrayerUI.date(value.id, zone: "UTC"))
            let dealingDay = try XCTUnwrap(PrayerDealer.day(for: date, timeZoneID: "UTC"))
            let expected = try actions.prayerSelectionEntries(day: dealingDay, settings: settings, items: items, events: events)
            XCTAssertEqual(value.entries.map(\.id), expected.compactMap(\.prayerUID))
            XCTAssertTrue(value.entries.contains { $0.id == "person-card/" + person && $0.heading == "Robin Example" })
            XCTAssertFalse(value.entries.contains { ["ended", "changed", "answered", "person-card/" + otherPerson].contains($0.id) })
            XCTAssertEqual(value.entries.contains { $0.id == "resume" }, value.id >= "2026-10-15")
        }
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
        XCTAssertEqual(actions.fetch(HistoryEvent.self).count, historyCount)
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testWeekForecastRicherPinsOverflowQuotaAndCanonicalEvidenceChangesRotation() throws {
        try add("scheduled-one"); try add("scheduled-two")
        try actions.setPrayerSettings(timeZoneID: "UTC", quota: 1)
        try actions.setPrayerSchedule("scheduled-one", .init(weekdays: [3]), from: nil)
        try actions.setPrayerSchedule("scheduled-two", .init(everyDays: 2, startsOn: day), from: nil)
        let settings = actions.prayerSettings()
        let forecast = try PrayerUI.weekForecast(actions, items: actions.prayers(), events: [], heads: [:], startingOn: day, settings: settings)
        XCTAssertEqual(Set(try XCTUnwrap(forecast.first).entries.map(\.id)), ["scheduled-one", "scheduled-two"])
        XCTAssertTrue(forecast.first?.overflow == true)
        try add("source"); try add("destination"); try add("other")
        try actions.prayed(prayerUID: "source", on: "2026-10-12")
        try actions.prayed(prayerUID: "other", on: "2026-10-01")
        try merge("source", into: "destination")
        let items = try [current("destination"), current("other")]
        let merged = try PrayerUI.weekForecast(actions, items: items, events: actions.resolvedPrayerEvents(), heads: [:], startingOn: day, settings: settings)
        XCTAssertEqual(merged.first?.entries.map(\.id), ["other"])
    }

    func testWeekForecastDailyWindowPinsUseInclusiveBoundaries() throws {
        for uid in ["window-one", "window-two"] {
            try add(uid)
            try actions.setPrayerSchedule(uid, .init(dailyFrom: "2026-10-14", dailyThrough: "2026-10-15"), from: nil)
        }
        try actions.setPrayerSettings(timeZoneID: "UTC", quota: 1)
        let forecast = try PrayerUI.weekForecast(actions, items: actions.prayers(), events: [], heads: [:], startingOn: day, settings: actions.prayerSettings())
        XCTAssertEqual(forecast.prefix(4).map { $0.entries.count }, [1, 2, 2, 1])
        XCTAssertEqual(forecast.prefix(4).map(\.overflow), [false, true, true, false])
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }

    func testSearchFindsEarlierAnswerEpisodesAndEveryRevisionAfterReopen() throws {
        let item = try add("answer-history")
        try actions.answer(item, text: "Original café episode", on: .some("2026-01-01"))
        let episode = try XCTUnwrap(actions.prayerAnswerEpisodes(item.id).first)
        let first = try actions.editPrayerAnswer(episodeUID: episode.uid, on: "2026-01-02", text: "Intermediate encouragement", from: episode.uid)
        try actions.editPrayerAnswer(episodeUID: episode.uid, on: "2026-01-03", text: "Revised peace", from: first.uid)
        try actions.reopen(current(item.id))
        try actions.answer(current(item.id), text: "Latest distinct answer", on: .some("2026-02-01"))
        let data = try PrayerUI.load(actions)
        for word in ["cafe", "encouragement", "peace", "latest"] {
            var filter = PrayerUI.Filter(); filter.search = word; filter.status = "answered"
            XCTAssertEqual(data.selected(actions.prayers(), filter: filter).map(\.id), [item.id])
        }
    }

    func testSearchFindsMergedSourceAnswerHistoryOnDestination() throws {
        try add("source"); try add("destination")
        try actions.answer(current("source"), text: "Retained source encouragement", on: .some("2026-01-01"))
        try actions.reopen(current("source"))
        try merge("source", into: "destination")
        let data = try PrayerUI.load(actions)
        var filter = PrayerUI.Filter(); filter.search = "source encouragement"
        XCTAssertEqual(data.selected([try current("destination")], filter: filter).map(\.id), ["destination"])
    }

    func testSessionExportMatchesPersonAndMergedIdentitiesRetainingOriginalIDsAndOptions() throws {
        try add("source"); try add("destination"); try add("unselected")
        try actions.prayed(prayerUID: "source", on: day)
        try merge("source", into: "destination")
        try actions.prayed(prayerUID: "destination", on: day)
        try actions.prayed(personUID: person, on: day)
        try actions.prayed(personUID: otherPerson, on: day)
        try actions.prayed(prayerUID: "unselected", on: day)
        try actions.prayed(personUID: person, on: "2026-10-12")
        let sourceEvent = try XCTUnwrap(actions.prayerEvents().first { $0.prayerUID == "source" })
        try actions.removePrayerEvent(sourceEvent)
        let hand = Prayers.Hand(on: day, candidateUID: "synthetic-candidate", rows: [
            .init(id: "source-row", entry: .init(prayerUID: "source", title: "Frozen source title"), item: try current("destination"), isPrayed: true),
            .init(id: "person-row", entry: .init(prayerUID: "person-card/" + person, title: "Robin Example"), item: nil, isPrayed: true),
            .init(id: "unknown", entry: .init(prayerUID: nil, title: "Unresolved Example"), item: nil, isPrayed: false)
        ], alsoPrayed: [])
        let data = try PrayerUI.load(actions)
        let all = try actions.resolvedPrayerEvents()
        let destinationEvent = try XCTUnwrap(all.first { $0.prayerUID == "destination" })
        let personEvent = try XCTUnwrap(all.first { $0.personUID == person && $0.on == day })
        var options = PrayerUIExport.Options(); options.redact = "Robin"
        let session = PrayerUIExport.session(hand, records: [], data: data, options: options)
        XCTAssertEqual(Set(session.prayerRecords.map(\.id)), [destinationEvent.id, personEvent.id])
        XCTAssertEqual(session.prayerRecords.first { $0.id == destinationEvent.id }?.originalPrayerUID, "destination")
        XCTAssertEqual(session.prayerRecords.first { $0.id == personEvent.id }?.originalPersonUID, person)
        XCTAssertEqual(session.entries[0].prayerUID, "source")
        XCTAssertEqual(session.entries[1].title, "[redacted] Example")
        XCTAssertNil(session.entries[2].prayerUID)
        options.removed = true
        let includingRemoved = PrayerUIExport.session(hand, records: [], data: data, options: options)
        XCTAssertEqual(Set(includingRemoved.prayerRecords.map(\.id)), [sourceEvent.id, destinationEvent.id, personEvent.id])
        let restored = try JSONDecoder().decode(PrayerUIExport.Session.self, from: Data(PrayerUIExport.sessionJSON(includingRemoved).utf8))
        XCTAssertEqual(restored.prayerRecords, includingRemoved.prayerRecords)
        options.events = false
        XCTAssertTrue(PrayerUIExport.session(hand, records: [], data: data, options: options).prayerRecords.isEmpty)
        XCTAssertEqual(try actions.resolvedPrayerEvents(), all)
    }

    func testWallPartitionsExactAnniversariesOtherDatesAndUndatedByAnswerChronology() throws {
        let dates: [String: String?] = ["a-old": "2020-01-01", "z-new": "2026-09-01", "anniversary-old": "2020-10-13",
                                        "anniversary-new": "2024-10-13", "today": day, "undated": nil,
                                        "leap": "2024-02-29", "ended": "2023-10-13", "removed": "2022-10-13"]
        for uid in dates.keys.sorted() {
            let item = try add(uid)
            try actions.answer(item, text: "Synthetic answer " + uid, on: .some(dates[uid]!))
        }
        try actions.endPrayer(current("ended"), disposition: "no-longer-current", on: day)
        try actions.removePrayer(current("removed"))
        let items = actions.prayers(includeRemoved: true).sorted { $0.title < $1.title }
        let sections = PrayerUI.answeredSections(items, on: day)
        XCTAssertEqual(sections.anniversaries.map(\.id), ["anniversary-new", "anniversary-old"])
        XCTAssertEqual(sections.dated.map(\.id), ["today", "z-new", "leap", "a-old"])
        XCTAssertEqual(sections.undated.map(\.id), ["undated"])
        XCTAssertFalse(sections.isEmpty)
        XCTAssertTrue(PrayerUI.answeredSections(items, on: "2026-02-28").anniversaries.isEmpty)
        XCTAssertTrue(PrayerUI.answeredSections(items, on: "2026-03-01").anniversaries.isEmpty)
        XCTAssertEqual(PrayerUI.answeredSections(items, on: "2028-02-29").anniversaries.map(\.id), ["leap"])
        XCTAssertTrue(PrayerUI.answeredSections([], on: day).isEmpty)
    }
}
