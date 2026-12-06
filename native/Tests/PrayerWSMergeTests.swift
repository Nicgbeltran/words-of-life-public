import SwiftData
import XCTest

@MainActor final class PrayerWSMergeTests: XCTestCase {
    private var container: ModelContainer!
    private var actions: StudyActions!
    private let instant = Date(timeIntervalSince1970: 1_792_000_000)
    private let person = "10000000-0000-4000-8000-000000000001"

    override func setUpWithError() throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
    }
    override func tearDown() { actions = nil; container = nil }

    private func request(_ uid: String = "merge-request") throws -> PrayerItem {
        _ = try actions.addPrayer(title: "Synthetic request", body: "Made-up writing", uid: uid)
        return try XCTUnwrap(actions.prayer(uid))
    }

    func testReadOnlySurfaceNeverSetsUpButReviewedSelectionKeepsQuotaAndSavedZone() throws {
        let read = try actions.prayerPresentation(at: instant, preparesDay: false)
        XCTAssertFalse(read.didSave)
        XCTAssertTrue(actions.fetch(PrayerSettings.self).isEmpty)
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        XCTAssertThrowsError(try actions.prayerPresentation(at: instant))
        _ = try request()
        let entries = try actions.previewPrayerSelection(timeZoneID: "UTC", quota: 2, perCategory: 2, at: instant)
        let hand = try actions.configurePrayerAndDeal(timeZoneID: "UTC", quota: 2, perCategory: 2, reviewedEntries: entries, at: instant)
        XCTAssertEqual(actions.prayerSettings().quota, 2)
        XCTAssertEqual(actions.prayerSettings().perCategory, 2)
        XCTAssertEqual(hand.timeZoneID, "UTC")
        XCTAssertNotNil(hand.dayStart)
        XCTAssertNotNil(hand.dayEnd)
        XCTAssertEqual(try actions.prayerPresentation(at: instant).presentation.hand.timeZoneID, "UTC")
    }

    func testLogicalCancellationAndManualPersonRowsReachTheSplitUIAdapter() throws {
        let item = try request()
        _ = try actions.setPrayerSettings(timeZoneID: "UTC")
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        let day = try actions.prayerDay(at: instant).key
        _ = try actions.prayed(prayerUID: item.id, on: day)
        let event = try XCTUnwrap(actions.prayerEvents(on: day).first)
        try actions.removePrayerEvent(event)
        let data = try PrayerUI.load(actions)
        XCTAssertFalse(try XCTUnwrap(data.events.first).isLive)
        XCTAssertTrue(actions.prayerEvents(on: day).isEmpty)
        _ = try actions.addToPrayerSession(.init(on: day, prayerUID: nil, personUID: person, title: "Made-up person"))
        _ = try actions.prayed(personUID: person, on: day)
        let hand = try actions.prayerPresentation(at: instant).presentation.hand
        XCTAssertEqual(hand.manualRows.first?.entry.prayerUID, "person-card/" + person)
        XCTAssertTrue(try XCTUnwrap(hand.manualRows.first).isPrayed)
        XCTAssertNotNil(hand.manualRows.first?.recordedEvent)
        XCTAssertTrue(hand.rows.first?.canRestorePrayedRecord == true)
    }

    func testExistingAssociationEditorWritesAtomicTupleAndPreservesRequester() throws {
        var input = Prayers.Request(title: "Synthetic request", body: "Made-up writing")
        input.subjectKind = "person"; input.personUID = person; input.personName = "Original name"
        input.requestedByUID = person; input.requestedByName = "Requester"; input.topicName = "Practical topic"
        _ = try actions.addPrayer(input, uid: "associated")
        let item = try XCTUnwrap(actions.prayer("associated"))
        try actions.setPrayerAssociation(item.id, person: .init(uid: person, name: "Reviewed name"), dailyEnabled: false, from: item.details)
        let isolated = StudyActions(context: ModelContext(container))
        let changed = try XCTUnwrap(isolated.prayer(item.id))
        XCTAssertEqual(changed.details?.personName, "Reviewed name")
        XCTAssertFalse(try XCTUnwrap(changed.details).dailyEnabled)
        let copied = PrayerUI.request(changed)
        XCTAssertEqual(copied.requestedByName, "Requester")
        XCTAssertEqual(copied.topicName, "Practical topic")
        var newer = copied; newer.requestedByName = "Newer requester"; newer.topicName = "Newer topic"
        var draft = copied; draft.category = "church"
        let merged = try PrayerUI.mergeMetadata(original: copied, draft: draft, current: newer)
        XCTAssertEqual(merged.requestedByName, newer.requestedByName)
        XCTAssertEqual(merged.topicName, newer.topicName)
        XCTAssertEqual(merged.category, "church")
    }

    func testAnswerEditorKeepsEpisodeAndRejectsAStaleObservedVersion() throws {
        let item = try request()
        try actions.answer(item, text: "Original answer", on: .some("2026-10-10"))
        let observed = try actions.prayerUIAnswerVersion(item.id)
        try actions.editPrayerUIAnswer(item.id, from: observed, on: "2026-10-11", text: "Reviewed answer")
        XCTAssertEqual(try actions.prayerAnswerEpisodes(item.id).count, 1)
        XCTAssertEqual(actions.prayer(item.id)?.answer, "Reviewed answer")
        XCTAssertThrowsError(try actions.editPrayerUIAnswer(item.id, from: observed, on: nil, text: "Stale correction"))
        XCTAssertFalse(container.mainContext.hasChanges)
        let timeline = try PrayerUI.load(actions).timeline(try XCTUnwrap(actions.prayer(item.id)))
        XCTAssertTrue(timeline.contains { $0.kind == "Answer episode" && $0.text == "Original answer" })
        XCTAssertTrue(timeline.contains { $0.kind == "Answer revision" && $0.text == "Reviewed answer" })
    }

    func testAmendmentsAndBulkRestUseTheVersionedPresentation() throws {
        let item = try request()
        let update = try actions.updatePrayer(item, on: "2026-10-10", text: "Original development")
        _ = try actions.amendPrayerUpdate(update.uid, .init(on: "2026-10-11", text: "Corrected development"), from: nil)
        let data = try PrayerUI.load(actions)
        XCTAssertEqual(data.updates[item.id]?.first?.text, "Corrected development")
        XCTAssertTrue(data.timeline(item).contains { $0.kind == "Original development" && $0.text == "Original development" })
        let undo = try actions.applyPrayerUIBulk(item.id, original: PrayerUI.request(item), change: .init(resting: true))
        XCTAssertTrue(try XCTUnwrap(actions.prayer(item.id)).isResting)
        try actions.undoPrayerUIBulk(undo)
        XCTAssertFalse(try XCTUnwrap(actions.prayer(item.id)).isResting)
        XCTAssertEqual(try actions.prayerVersions(PrayerStateChange.self, targetUID: item.id).count, 2)
    }

    func testReadOnlyPresentationKeepsAnUnrelatedDraftOnSuccessAndFailureAndNeverSetsUp() throws {
        _ = try request()
        container.mainContext.autosaveEnabled = false
        let draft = Note(uid: "unsaved-synthetic-note", anchor: .init(book: "Example", chapter: 1, start: 1, end: 1,
            sourceHash: "synthetic", quote: "Made-up words", startOffset: 0, endOffset: 13))
        container.mainContext.insert(draft)
        let read = try actions.prayerPresentation(at: instant, preparesDay: false)
        XCTAssertFalse(read.didSave)
        XCTAssertEqual(read.presentation.items.map(\.id), ["merge-request"])
        XCTAssertTrue(container.mainContext.hasChanges)
        XCTAssertTrue(actions.fetch(PrayerSettings.self).isEmpty)
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        XCTAssertThrowsError(try actions.ensurePrayerHand(at: instant))
        let failing = StudyActions(context: container.mainContext, prayerFetchCheck: { throw StudyActions.Problem.message("Synthetic read failure") })
        XCTAssertThrowsError(try failing.prayerPresentation(at: instant, preparesDay: false))
        XCTAssertTrue(container.mainContext.hasChanges, "A failed read must not roll back the draft")
        let saved = ModelContext(container)
        XCTAssertTrue(try saved.fetch(FetchDescriptor<Note>()).isEmpty, "A read must not save the draft")
        XCTAssertEqual(actions.fetch(Note.self).map(\.uid), [draft.uid])
    }

    func testReadOnlyMissingDayDoesNotPreventALaterPreparedLoadAtTheSameRevision() throws {
        _ = try request()
        _ = try actions.setPrayerSettings(timeZoneID: "UTC")
        let previous = try actions.confirmFirstPrayerDeal(at: instant.addingTimeInterval(-86_400))
        let frozen = previous.entriesJSON
        let cache = Prayers.PresentationCache()
        XCTAssertFalse(try cache.load(actions, revision: 1, at: instant, preparesDay: false))
        XCTAssertEqual(cache.snapshot?.hand.candidateUID, "")
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 1)
        XCTAssertTrue(try cache.load(actions, revision: 1, at: instant))
        XCTAssertFalse(try XCTUnwrap(cache.snapshot).hand.candidateUID.isEmpty)
        XCTAssertFalse(try cache.load(actions, revision: 1, at: instant))
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 2)
        XCTAssertEqual(previous.entriesJSON, frozen)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }
}
