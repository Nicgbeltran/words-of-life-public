import XCTest
import SwiftData

@MainActor
final class PrayerWU2ALogicTests: XCTestCase {
    private var container: ModelContainer!
    private var actions: StudyActions!
    override func setUpWithError() throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "America/Los_Angeles")
    }
    override func tearDown() { actions = nil; container = nil }
    private func request(_ title: String = "Made up request") throws -> PrayerItem {
        let flag = try actions.addPrayer(.init(title: title, body: "Made up words", subjectKind: "topic"))
        return try XCTUnwrap(actions.prayer(flag.uid))
    }
    private func hand(_ entries: [Prayers.HandEntry], on day: String = "2026-10-13") throws {
        let row = PrayerHand(on: day, candidateUID: "fixture", entriesJSON: try PrayerSchema.json(entries))
        actions.context.insert(row); try actions.context.save()
    }
    private func row(_ id: String, target: String?) -> Prayers.HandRow {
        .init(id: id, entry: .init(prayerUID: target, title: "Made up label"), item: nil, isPrayed: false)
    }
    // W-F8: every retained graph survives Trash and restoration, without prayer evidence.
    func testTrashRestoresIdentityAndKeepsOriginalHandAndWriting() throws {
        let item = try request(); try hand([.init(prayerUID: item.id, title: item.title)])
        try actions.updatePrayer(item, on: "2026-10-12", text: "Original development", uid: "made-up-update")
        let revisions = actions.prayerRevisions(item.id).map(\.uid)
        try actions.removePrayer(item)
        XCTAssertNil(actions.prayer(item.id))
        XCTAssertEqual(actions.prayerHand(on: "2026-10-13")?.rows.first?.entry.title, item.title)
        try actions.removePrayer(try XCTUnwrap(actions.prayer(item.id, includeRemoved: true)), restore: true)
        XCTAssertEqual(actions.prayerRevisions(item.id).map(\.uid), revisions)
        XCTAssertEqual(try PrayerUI.load(actions).updates[item.id]?.first?.text, "Original development")
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }
    // W-F13: immutable corrections and recoverable removal, including conflicting heads.
    func testTimelineKeepsOriginalAndAllDevelopmentAmendments() throws {
        let item = try request()
        let update = try actions.updatePrayer(item, on: "2026-10-12", text: "Original", uid: "update-original")
        let edited = try actions.amendPrayerUpdate(update.uid, .init(on: "2026-10-13", text: "Corrected"), from: nil)
        let removed = try actions.amendPrayerUpdate(update.uid, .init(on: "2026-10-13", text: "Corrected", removed: true), from: edited.uid)
        XCTAssertEqual(update.text, "Original")
        XCTAssertTrue(try PrayerUI.load(actions).updates[item.id]?.first?.removed == true)
        let restored = try actions.amendPrayerUpdate(update.uid, .init(on: "2026-10-13", text: "Restored"), from: removed.uid)
        let competing = try actions.amendPrayerUpdate(update.uid, .init(on: "2026-10-14", text: "Other device"), from: edited.uid)
        let heads = try actions.prayerWU2Heads(PrayerUpdateAmendment.self, PrayerSchema.Development.self, target: update.uid)
        XCTAssertEqual(Set(heads.map(\.id)), [restored.uid, competing.uid])
        XCTAssertThrowsError(try actions.prayerWU2Check(PrayerUpdateAmendment.self, target: update.uid, observed: [restored.uid]))
        _ = try actions.amendPrayerUpdate(update.uid, .init(on: "2026-10-14", text: "Reviewed merge"), from: restored.uid, resolving: heads.map(\.id))
        let entries = try PrayerUI.load(actions).timeline(try XCTUnwrap(actions.prayer(item.id)))
        XCTAssertTrue(entries.contains { $0.kind == "Original development" && $0.text == "Original" })
        XCTAssertTrue(entries.contains { $0.text == "Other device" })
        XCTAssertTrue(entries.contains { $0.text == "Reviewed merge" })
    }
    // W-F16: earlier episodes can be corrected while the active request stays open.
    func testEarlierAnswerCorrectionDoesNotReopenOrReplaceLaterEpisode() throws {
        let item = try request(); try actions.answer(item, text: "First story", on: .some("2026-10-11"), at: nil)
        let first = try XCTUnwrap(actions.prayerAnswerEpisodes(item.id).first)
        try actions.reopen(try XCTUnwrap(actions.prayer(item.id)))
        try actions.answer(try XCTUnwrap(actions.prayer(item.id)), text: "Second story", on: .some("2026-10-13"), at: nil)
        let firstHeads = try actions.prayerWU2AnswerHeads(first.uid)
        _ = try actions.editPrayerAnswer(episodeUID: first.uid, on: nil, text: "Corrected first", from: try XCTUnwrap(firstHeads.first).id)
        XCTAssertTrue(try XCTUnwrap(actions.prayer(item.id)).isAnswered)
        XCTAssertEqual(actions.prayer(item.id)?.answer, "Second story")
        XCTAssertNil(try actions.prayerWU2AnswerHeads(first.uid).first?.value.on)
        XCTAssertEqual(try PrayerSchema.decode(PrayerSchema.Answer.self, first.payloadJSON).text, "First story")
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }
    func testCurrentAnswerCorrectionAndUnknownDayRetainEpisode() throws {
        let item = try request(); try actions.answer(item, text: "Story", on: .some(nil), at: nil)
        let answered = try XCTUnwrap(actions.prayer(item.id))
        let observed = try actions.prayerUIAnswerVersion(item.id)
        try actions.editPrayerUIAnswer(item.id, from: observed, on: "2026-10-13", text: "Corrected")
        XCTAssertThrowsError(try actions.editPrayerUIAnswer(item.id, from: observed, on: nil, text: "Stale"))
        XCTAssertTrue(answered.isAnswered)
        XCTAssertEqual(actions.prayer(item.id)?.answer, "Corrected")
        XCTAssertEqual(try actions.prayerAnswerEpisodes(item.id).count, 1)
    }
    // W-F42: a JSON envelope preserves every original editor field and observed body base.
    func testSyncedDraftRoundTripKeepsIndependentIdentityAndEditBaseline() throws {
        var draft = PrayerUIDraft(kind: "edit", prayerUID: "missing-but-not-replaced", baseUID: "body-version")
        draft.request = .init(title: "Draft title", body: "Draft words")
        draft.fields["baseline"] = "kept baseline"; draft.fields["quickLine"] = "myself :: title :: words"
        let published = try actions.publishPrayerUIDraft(draft)
        let choices = try actions.prayerWU2Drafts()
        var recovered = try PrayerWU2.recoveredDraft(try XCTUnwrap(choices.first?.heads.first), target: draft.id)
        XCTAssertEqual(recovered, published)
        XCTAssertEqual(try recovered.requestEditUID(), "missing-but-not-replaced")
        recovered.fields["words"] = "Changed on another device"
        let next = try actions.publishPrayerUIDraft(recovered)
        XCTAssertNotEqual(next.fields["syncedBaseUID"], published.fields["syncedBaseUID"])
        XCTAssertEqual(try actions.prayerVersions(PrayerWritingDraft.self, targetUID: draft.id).count, 2)
        XCTAssertTrue(actions.prayers().isEmpty)
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }
    func testCompetingDraftsCannotBeAppliedOrDismissedWithoutComparison() throws {
        var one = PrayerUIDraft(kind: "answer", prayerUID: "made-up-request"); one.fields["words"] = "First"
        let original = try actions.publishPrayerUIDraft(one)
        var a = original; a.fields["words"] = "Device A"
        var b = original; b.fields["words"] = "Device B"
        let savedA = try actions.publishPrayerUIDraft(a); _ = try actions.publishPrayerUIDraft(b)
        XCTAssertThrowsError(try actions.finishPrayerUIDraft(savedA, disposition: "applied"))
        XCTAssertThrowsError(try actions.finishPrayerUIDraft(savedA, disposition: "dismissed"))
        let choice = try XCTUnwrap(actions.prayerWU2Drafts().first)
        XCTAssertEqual(choice.heads.count, 2)
        let base = try XCTUnwrap(choice.heads.first)
        var resolved = try PrayerWU2.recoveredDraft(base, target: one.id)
        let row = try actions.savePrayerDraft(uid: one.id, PrayerWU2.draftPayload(resolved), from: base.id, resolving: choice.heads.map(\.id))
        resolved.fields["syncedBaseUID"] = row.uid
        try actions.finishPrayerUIDraft(resolved, disposition: "applied")
        XCTAssertThrowsError(try PrayerWU2.recoveredDraft(try XCTUnwrap(actions.prayerWU2Drafts().first?.heads.first), target: one.id))
        XCTAssertEqual(try actions.prayerVersions(PrayerWritingDraft.self, targetUID: one.id).count, 5)
    }
    func testPublishedDraftFinishRollsBackTogetherWithFailedMutation() throws {
        let draft = try actions.publishPrayerUIDraft(PrayerUIDraft(kind: "add"))
        actions.prayerSave = { _ in throw StudyActions.Problem.message("Injected save failure") }
        XCTAssertThrowsError(try actions.prayerTransaction {
            try actions.finishPrayerUIDraft(draft, disposition: "applied")
            _ = try actions.addPrayer(.init(title: "Unsaved", body: "Unsaved words"))
        })
        actions.prayerSave = nil
        XCTAssertTrue(actions.prayers().isEmpty)
        XCTAssertEqual(try actions.prayerWU2Drafts().first?.heads.first?.value.disposition, "pending")
        XCTAssertFalse(actions.context.hasChanges)
    }
    // W-E4: all combinable view choices, including name-only filtering and grouping, round-trip.
    func testNamedViewRoundTripIncludesAllFilterSortAndGroupChoices() throws {
        var filter = PrayerUI.Filter(); filter.search = "older words"; filter.status = "resting"; filter.category = "church"
        filter.priority = "high"; filter.person = "name/Two names"; filter.schedule = "richer"; filter.source = "ink"; filter.sort = .lastPrayed
        let value = PrayerSchema.NamedView(name: "Evening", definition: try PrayerWU2.definition(filter, grouped: false))
        _ = try actions.savePrayerView(uid: "view-evening", value, from: nil)
        let selected = try PrayerWU2.selection(try XCTUnwrap(actions.prayerWU2Views().first?.heads.first).value)
        XCTAssertEqual(selected.0, filter); XCTAssertFalse(selected.1)
        XCTAssertTrue(actions.prayers().isEmpty)
    }
    func testNamedViewRemovalRetainsSavedDefinitionAndRejectsStaleReview() throws {
        let view = PrayerSchema.NamedView(name: "Sunday", definition: try PrayerWU2.definition(.init(), grouped: true))
        let a = try actions.savePrayerView(uid: "view", view, from: nil)
        var removed = view; removed.removed = true
        _ = try actions.savePrayerView(uid: "view", removed, from: a.uid)
        XCTAssertThrowsError(try actions.prayerWU2Check(PrayerNamedView.self, target: "view", observed: [a.uid]))
        XCTAssertEqual(try actions.prayerVersions(PrayerNamedView.self, targetUID: "view").count, 2)
        XCTAssertEqual(try actions.prayerWU2Views().first?.heads.first?.value.removed, true)
        XCTAssertThrowsError(try PrayerWU2.selection(.init(name: "Future", definition: ["sort": "unsupported"])))
    }
    // W-N1: person evidence never updates a request's evidence or invents a conversation.
    func testPersonOnlyPrayerAndCardRotationShareQuotaWithoutRequests() throws {
        let person = UUID().uuidString.lowercased()
        _ = try actions.setPersonPrayerCard(.init(personUID: person, name: "Fixture person", dailyEnabled: true))
        let tapped = try actions.prayedWithUndo(personUID: person, on: "2026-10-12")
        XCTAssertTrue(actions.prayers().isEmpty)
        XCTAssertEqual(try actions.personPrayerHistory(person).count, 1)
        XCTAssertNil(try actions.personPrayerHistory(person).first?.prayerUID)
        let day = try XCTUnwrap(PrayerDealer.day(for: try XCTUnwrap(PrayerUI.date("2026-10-13", zone: "America/Los_Angeles")), timeZoneID: "America/Los_Angeles"))
        let selected = try actions.prayerSelectionEntries(day: day, settings: actions.prayerSettings(), items: [], events: [])
        XCTAssertEqual(selected.map(\.prayerUID), ["person-card/" + person])
        try actions.undoPrayerTap(try XCTUnwrap(tapped.1))
        XCTAssertFalse(try XCTUnwrap(actions.personPrayerHistory(person).first).isLive)
        XCTAssertTrue(actions.prayers().isEmpty)
    }
    func testPersonAndRequestEvidenceForSamePersonRemainSeparateInSession() throws {
        let person = UUID().uuidString.lowercased(); let item = try request()
        _ = try actions.prayed(personUID: person, on: "2026-10-13")
        let events = try actions.resolvedPrayerEvents()
        XCTAssertTrue(PrayerWU2.hasPrayed(row("person", target: "person-card/" + person), on: "2026-10-13", events: events))
        XCTAssertFalse(PrayerWU2.hasPrayed(row("request", target: item.id), on: "2026-10-13", events: events))
    }
    // W-N2: overlay additions do not rewrite the frozen selection or record prayer.
    func testManualAdditionIsSeparateIdempotentAndRecoverable() throws {
        let original = try request("Original"); let urgent = try request("Urgent")
        try hand([.init(prayerUID: original.id, title: "Frozen original label")])
        let before = try XCTUnwrap(actions.prayerHand(on: "2026-10-13")).savedValue
        let addition = PrayerSchema.Addition(on: "2026-10-13", prayerUID: urgent.id, title: urgent.title)
        try actions.prayerWU2AddSession(addition); try actions.prayerWU2AddSession(addition)
        var saved = try XCTUnwrap(actions.prayerHand(on: "2026-10-13"))
        XCTAssertEqual(saved.savedValue, before); XCTAssertEqual(saved.manualRows.count, 1)
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
        let key = "2026-10-13/" + urgent.id
        let head = try XCTUnwrap(actions.prayerVersionHeads(PrayerSessionAddition.self, targetUID: key).first)
        var removed = addition; removed.removed = true
        _ = try actions.addToPrayerSession(removed, from: head.uid)
        XCTAssertTrue(try actions.prayerSessionAdditions(on: "2026-10-13").isEmpty)
        try actions.prayerWU2AddSession(addition)
        saved = try XCTUnwrap(actions.prayerHand(on: "2026-10-13")); XCTAssertEqual(saved.manualRows.count, 1); XCTAssertEqual(saved.savedValue, before)
    }
    func testSessionDeduplicatesManualCardsAndEveningUsesBothEvidenceKinds() throws {
        let person = UUID().uuidString.lowercased(); let item = try request()
        let original = [row("original", target: item.id), row("original-person", target: "person-card/" + person)]
        let additions = [row("manual", target: item.id), row("manual-new", target: "other-request")]
        XCTAssertEqual(PrayerWU2.sessionRows(original: original, additions: additions, on: "2026-10-13", events: [], remaining: false, limit: 5).count, 3)
        _ = try actions.prayed(personUID: person, on: "2026-10-13")
        let remaining = PrayerWU2.sessionRows(original: original, additions: additions, on: "2026-10-13", events: try actions.resolvedPrayerEvents(), remaining: true, limit: 5)
        XCTAssertEqual(remaining.map(\.id), ["original", "manual-new"])
        XCTAssertEqual(PrayerWU2.sessionRows(original: original, additions: additions, on: "2026-10-13", events: [], remaining: false, limit: 1).count, 1)
    }
    // W-N4: richer schedules are inclusive, versioned, and do not rewrite today's hand.
    func testScheduleMultipleWeekdaysRecurrenceAndTemporaryDailyPeriod() throws {
        let s = PrayerSchema.Schedule(weekdays: [2, 4], everyDays: 3, startsOn: "2026-10-12", endsOn: "2026-10-25", dailyFrom: "2026-10-20", dailyThrough: "2026-10-22")
        XCTAssertTrue(s.pinned(on: "2026-10-14", weekday: 4))
        XCTAssertTrue(s.pinned(on: "2026-10-15", weekday: 5))
        XCTAssertFalse(s.pinned(on: "2026-10-16", weekday: 6))
        XCTAssertTrue(s.pinned(on: "2026-10-22", weekday: 5))
        XCTAssertFalse(s.pinned(on: "2026-10-26", weekday: 2))
        XCTAssertFalse(s.pinned(on: "2026-10-11", weekday: 1))
    }
    func testScheduleRejectsImpossibleRangesAndKeepsPreviousVersions() throws {
        let item = try request(); try hand([.init(prayerUID: item.id, title: "Frozen")])
        let frozen = actions.prayerHand(on: "2026-10-13")?.savedValue
        XCTAssertThrowsError(try actions.setPrayerSchedule(item.id, .init(weekdays: [0]), from: nil))
        XCTAssertThrowsError(try actions.setPrayerSchedule(item.id, .init(dailyFrom: "2026-10-15", dailyThrough: "2026-10-14"), from: nil))
        let one = try actions.setPrayerSchedule(item.id, .init(weekdays: [2, 4]), from: nil)
        _ = try actions.setPrayerSchedule(item.id, .init(), from: one.uid)
        XCTAssertEqual(try actions.prayerVersions(PrayerSchedule.self, targetUID: item.id).count, 2)
        XCTAssertEqual(actions.prayerHand(on: "2026-10-13")?.savedValue, frozen)
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }
    // W-N5/N6: resting dates and honest endings affect eligibility, not prayer evidence.
    func testRestUntilDateSurfacesAsEligibleWithoutChangingItsState() throws {
        let item = try request(); try actions.restPrayer(item, until: "2026-10-20")
        let resting = try XCTUnwrap(actions.prayer(item.id))
        XCTAssertFalse(try actions.prayerEligible(resting, on: "2026-10-19"))
        XCTAssertTrue(try actions.prayerEligible(resting, on: "2026-10-20"))
        XCTAssertTrue(resting.isResting)
        XCTAssertTrue(try PrayerUI.load(actions).timeline(resting).contains { $0.text.contains("Resume on 2026-10-20") })
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }
    func testHonestEndingsKeepAnswersOffWallAndRemainSearchable() throws {
        for ending in ["situation-changed", "no-longer-current"] {
            let item = try request(ending); try actions.answer(item, text: "Earlier answer", on: .some("2026-10-11"), at: nil)
            try actions.endPrayer(try XCTUnwrap(actions.prayer(item.id)), disposition: ending, on: "2026-10-13", explanation: "Circumstances changed")
            let ended = try XCTUnwrap(actions.prayer(item.id))
            XCTAssertFalse(ended.isAnswered); XCTAssertFalse(try actions.prayerEligible(ended, on: "2026-10-14"))
            XCTAssertEqual(try actions.prayerAnswerEpisodes(item.id).count, 1)
            var filter = PrayerUI.Filter(); filter.status = ending
            XCTAssertEqual(try PrayerUI.load(actions).selected([ended], filter: filter).map(\.id), [item.id])
            filter.status = "active"; XCTAssertTrue(try PrayerUI.load(actions).selected([ended], filter: filter).isEmpty)
            try actions.reopen(ended); XCTAssertTrue(try actions.prayerEligible(try XCTUnwrap(actions.prayer(item.id)), on: "2026-10-14"))
        }
    }
    // W-N7: thanksgiving is a separate bounded card retaining the original answered episode.
    func testThanksgivingPreservesOriginalAnswerAndLinksNewRequest() throws {
        let original = try request(); try actions.answer(original, text: "Answer words", on: .some("2026-10-12"), at: nil)
        let answered = try XCTUnwrap(actions.prayer(original.id))
        let episodeIDs = try actions.prayerAnswerEpisodes(original.id).map(\.uid)
        let card = try actions.continueInThanksgiving(answered, request: .init(title: "Thanksgiving", body: "Thank you", dailyEnabled: true))
        XCTAssertEqual(actions.prayer(card.uid)?.details?.thanksgivingSourceUID, original.id)
        XCTAssertTrue(try XCTUnwrap(actions.prayer(original.id)).isAnswered)
        XCTAssertEqual(actions.prayer(original.id)?.answer, "Answer words")
        XCTAssertEqual(try actions.prayerAnswerEpisodes(original.id).map(\.uid), episodeIDs)
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }
    func testThanksgivingRetryReceiptCommitsAtomicallyAndRejectsColdReplay() throws {
        let item = try request(); try actions.answer(item, text: "Made-up answer", on: .some(nil), at: nil)
        let draft = PrayerUIDraft(kind: "add")
        let value = Prayers.Request(title: "Thanks", body: "Made-up thanksgiving")
        actions.prayerSave = { _ in throw StudyActions.Problem.message("Injected save failure") }
        XCTAssertThrowsError(try actions.addPrayerUIThanksgiving(sourceUID: item.id, request: value, draft: draft))
        actions.prayerSave = nil
        XCTAssertEqual(actions.prayers().count, 1)
        XCTAssertTrue(try actions.prayerVersions(PrayerWritingDraft.self, targetUID: draft.id).isEmpty)
        let added = try actions.addPrayerUIThanksgiving(sourceUID: item.id, request: value, draft: draft)
        XCTAssertEqual(actions.prayer(added.uid)?.details?.thanksgivingSourceUID, item.id)
        XCTAssertThrowsError(try actions.addPrayerUIThanksgiving(sourceUID: item.id, request: value, draft: draft))
        XCTAssertEqual(actions.prayers().count, 2)
        XCTAssertTrue(try XCTUnwrap(actions.prayer(item.id)).isAnswered)
        XCTAssertFalse(actions.context.hasChanges)
    }
    func testMaximumRequestAndBaselineCanBeKeptForSyncedContinuation() throws {
        var draft = PrayerUIDraft(kind: "edit", prayerUID: "made-up", baseUID: "old-body")
        draft.request = .init(title: "Full length", body: String(repeating: "a", count: Prayers.bodyLimit))
        draft.fields["baseline"] = String(repeating: "b", count: Prayers.bodyLimit)
        let published = try actions.publishPrayerUIDraft(draft)
        let recovered = try PrayerWU2.recoveredDraft(try XCTUnwrap(actions.prayerWU2Drafts().first?.heads.first), target: draft.id)
        XCTAssertEqual(recovered, published)
        XCTAssertEqual(recovered.request.body.count, Prayers.bodyLimit)
        XCTAssertEqual(recovered.fields["baseline"]?.count, Prayers.bodyLimit)
    }
    func testRicherScheduleFilterReflectsClearedCurrentSchedule() throws {
        let item = try request()
        let first = try actions.setPrayerSchedule(item.id, .init(weekdays: [1, 4]), from: nil)
        var filter = PrayerUI.Filter(); filter.schedule = "richer"
        XCTAssertEqual(try PrayerUI.load(actions).selected([item], filter: filter).count, 1)
        _ = try actions.setPrayerSchedule(item.id, .init(), from: first.uid)
        XCTAssertTrue(try PrayerUI.load(actions).selected([item], filter: filter).isEmpty)
    }

    func testSessionAdditionConflictResolutionKeepsOriginalAndRefusesStaleComparison() throws {
        let item = try request(); try hand([])
        let value = PrayerSchema.Addition(on: "2026-10-13", prayerUID: item.id, title: "First label")
        let one = try actions.addToPrayerSession(value)
        var a = value; a.title = "Device A label"
        var b = value; b.title = "Device B label"
        _ = try actions.addToPrayerSession(a, from: one.uid)
        _ = try actions.addToPrayerSession(b, from: one.uid)
        let choice = try XCTUnwrap(actions.prayerWU2Additions(on: value.on).first)
        XCTAssertEqual(choice.heads.count, 2)
        let selected = try XCTUnwrap(choice.heads.first).id
        try actions.resolvePrayerUIAddition(choice, using: selected, removed: false)
        XCTAssertEqual(try actions.prayerSessionAdditions(on: value.on).count, 1)
        XCTAssertThrowsError(try actions.resolvePrayerUIAddition(choice, using: selected, removed: true))
        XCTAssertEqual(try actions.prayerVersions(PrayerSessionAddition.self, targetUID: choice.id).count, 4)
        XCTAssertEqual(actions.prayerHand(on: value.on)?.rows.count, 0)
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }

    func testCompleteTimelineRetainsOriginalProvenanceAfterRequestRedirect() throws {
        let source = try request("Source"); let destination = try request("Destination")
        try actions.updatePrayer(source, on: "2026-10-12", text: "Earlier source development", uid: "source-development")
        try actions.answer(source, text: "Earlier source answer", on: .some("2026-10-12"), at: nil)
        _ = try actions.prayed(prayerUID: source.id, on: "2026-10-11")
        try hand([.init(prayerUID: source.id, title: "Original source label")])
        let manifest = try actions.prayerMergeManifest(source.id)
        _ = try actions.mergePrayers(sourceUID: source.id, destinationUID: destination.id, reviewedManifest: manifest, reason: "Reviewed duplicate")
        let data = try PrayerUI.load(actions)
        XCTAssertEqual(data.identities(for: destination.id), [source.id, destination.id])
        let entries = data.timeline(try XCTUnwrap(actions.prayer(destination.id)))
        let development = try XCTUnwrap(entries.first { $0.id == "source-development" })
        XCTAssertEqual(development.text, "Earlier source development")
        XCTAssertEqual(development.kind, "Development · original request " + source.id)
        XCTAssertEqual(development.originalPrayerUID, source.id)
        let episode = try XCTUnwrap(actions.prayerAnswerEpisodes(source.id).first)
        let answer = try XCTUnwrap(entries.first { $0.id == "episode/" + episode.uid })
        // WU2B labels merged-source writing; WU2A still retains the complete answer episode.
        XCTAssertEqual(answer.kind, "Answer episode · original request " + source.id)
        XCTAssertEqual(answer.originalPrayerUID, source.id)
        XCTAssertEqual(answer.text, "Earlier source answer")
        XCTAssertEqual(answer.day, "2026-10-12")
        XCTAssertEqual(episode.targetUID, source.id)
        XCTAssertTrue(try actions.prayerAnswerEpisodes(destination.id).isEmpty)
        XCTAssertFalse(entries.contains { $0.id == "answer/" + destination.id }, "Merged episodes must not become a fabricated destination answer")
        XCTAssertTrue(entries.contains { $0.kind.hasPrefix("Prayer recorded") && $0.day == "2026-10-11" })
        XCTAssertEqual(data.hands.first?.entries.first?.prayerUID, source.id)
        XCTAssertEqual(data.hands.first?.entries.first?.title, "Original source label")
    }

    func testRedirectedAnswerCorrectionKeepsBothRequestsEpisodesAndTheirProvenance() throws {
        let source = try request("Source"); let destination = try request("Destination")
        try actions.answer(source, text: "Original source answer", on: .some("2026-10-11"), at: nil)
        try actions.answer(destination, text: "Destination answer", on: .some("2026-10-12"), at: nil)
        let sourceEpisode = try XCTUnwrap(actions.prayerAnswerEpisodes(source.id).first)
        let destinationEpisode = try XCTUnwrap(actions.prayerAnswerEpisodes(destination.id).first)
        let originalPayload = sourceEpisode.payloadJSON
        let manifest = try actions.prayerMergeManifest(source.id)
        _ = try actions.mergePrayers(sourceUID: source.id, destinationUID: destination.id, reviewedManifest: manifest, reason: "Reviewed duplicate")
        let observed = try XCTUnwrap(actions.prayerWU2AnswerHeads(sourceEpisode.uid).first)
        let correction = try actions.editPrayerAnswer(episodeUID: sourceEpisode.uid, on: nil,
            text: "Corrected source answer", from: observed.id)

        let currentDestination = try XCTUnwrap(actions.prayer(destination.id))
        let entries = try PrayerUI.load(actions).timeline(currentDestination)
        let original = try XCTUnwrap(entries.first { $0.id == "episode/" + sourceEpisode.uid })
        XCTAssertEqual(original.kind, "Answer episode · original request " + source.id)
        XCTAssertEqual(original.originalPrayerUID, source.id)
        XCTAssertEqual(original.text, "Original source answer")
        XCTAssertEqual(original.day, "2026-10-11")
        let amended = try XCTUnwrap(entries.first { $0.id == "answer-revision/" + correction.uid })
        XCTAssertEqual(amended.kind, "Answer revision · original request " + source.id)
        XCTAssertEqual(amended.originalPrayerUID, source.id)
        XCTAssertEqual(amended.text, "Corrected source answer")
        XCTAssertEqual(amended.day, "Unknown day")
        let ownAnswer = try XCTUnwrap(entries.first { $0.id == "episode/" + destinationEpisode.uid })
        XCTAssertEqual(ownAnswer.kind, "Answer episode")
        XCTAssertNil(ownAnswer.originalPrayerUID)
        XCTAssertEqual(ownAnswer.text, "Destination answer")
        XCTAssertEqual(currentDestination.answer, "Destination answer")
        XCTAssertEqual(currentDestination.prayerAnsweredOn, "2026-10-12")
        XCTAssertTrue(currentDestination.isAnswered)
        XCTAssertEqual(sourceEpisode.payloadJSON, originalPayload)
        XCTAssertEqual(correction.targetUID, sourceEpisode.uid)
        XCTAssertEqual(try PrayerSchema.decode(PrayerSchema.Answer.self, correction.payloadJSON).prayerUID, source.id)
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }

    // Reviewfix P0: a durable row with an unsaved recovery marker is reconciled before editing.
    func testPasteCrashBeforeRecoveryMarkerReconcilesAndRejectsChangedReplay() throws {
        var row = PrayerUI.PasteRow(title: "Recovery request", body: "Original synthetic words", subjectKind: "topic")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PrayerUIDraftStore(folder: folder)
        var draft = PrayerUIDraft(kind: "paste")
        draft.fields["rows"] = try PrayerSchema.json([row]); try store.save(draft)
        try actions.savePrayerWU2PasteRow(row) // Crash here: the on-disk row still says saved=false.
        let recovered = try XCTUnwrap(store.read().drafts.first)
        let recoveredRow = try XCTUnwrap(PrayerSchema.decode([PrayerUI.PasteRow].self, recovered.fields["rows"]!).first)
        XCTAssertFalse(recoveredRow.saved)
        XCTAssertTrue(try actions.prayerWU2PasteAlreadySaved(recoveredRow))
        row.body = "Edited after a cold interruption"
        draft.fields["rows"] = try PrayerSchema.json([row]); try store.save(draft)
        XCTAssertThrowsError(try actions.prayerWU2PasteAlreadySaved(row))
        XCTAssertThrowsError(try actions.savePrayerWU2PasteRow(row))
        XCTAssertEqual(actions.prayer("request/" + row.id)?.details?.body, "Original synthetic words")
        XCTAssertEqual(try store.read().drafts.first?.fields["rows"], draft.fields["rows"])
        XCTAssertEqual(actions.prayerRevisions("request/" + row.id).count, 1)
    }
    func testExtraSchedulesAndClearingPreserveOriginalWeekdayAndDatePins() throws {
        for kind in ["weekday", "date"] {
            var r = Prayers.Request(title: "Pinned " + kind, body: "Made up words", priority: "low")
            r.prayOnKind = kind; r.prayOnValue = kind == "weekday" ? "tuesday" : "2026-10-13"
            let flag = try actions.addPrayer(r)
            _ = try request("Higher priority ordinary request")
            let settings = try actions.setPrayerSettings(timeZoneID: "America/Los_Angeles", quota: 1, perCategory: 1)
            let extra = try actions.setPrayerSchedule(flag.uid, .init(weekdays: [4], startsOn: "2026-10-14"), from: nil)
            let day = PrayerDealer.Day(key: "2026-10-13", weekday: 3)
            var entries = try actions.prayerSelectionEntries(day: day, settings: Prayers.settings([settings]), items: actions.prayers(), events: [])
            XCTAssertTrue(entries.contains { $0.prayerUID == flag.uid })
            _ = try actions.setPrayerSchedule(flag.uid, .init(), from: extra.uid)
            entries = try actions.prayerSelectionEntries(day: day, settings: Prayers.settings([settings]), items: actions.prayers(), events: [])
            XCTAssertTrue(entries.contains { $0.prayerUID == flag.uid })
        }
    }
    func testScheduleEditorKeepsIndependentStartAndEndBoundsOnUnchangedSave() throws {
        let item = try request()
        for schedule in [PrayerSchema.Schedule(weekdays: [3], startsOn: "2026-10-13"), PrayerSchema.Schedule(weekdays: [3], endsOn: "2026-10-31")] {
            var editor = PrayerWU2.ScheduleEditor(); editor.choose(schedule)
            XCTAssertEqual(editor.payload, schedule)
            let heads = try actions.prayerVersionHeads(PrayerSchedule.self, targetUID: item.id)
            try actions.savePrayerWU2Schedule(item.id, value: editor.payload, from: heads.first?.uid, observed: heads.map(\.uid), resolving: false)
            XCTAssertEqual(try actions.prayerWU2Heads(PrayerSchedule.self, PrayerSchema.Schedule.self, target: item.id).first?.value, schedule)
        }
    }
    func testNoteOnlySessionAndScheduleMaterializeInsideTransactionWithoutPrayerEvidence() throws {
        let a = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "synthetic", quote: "X", startOffset: 0, endOffset: 1)
        _ = try actions.newNote(a, body: "Prayer: A made up note request")
        let item = try XCTUnwrap(actions.prayers().first)
        XCTAssertNil(item.flag); XCTAssertNil(item.details)
        actions.prayerSave = { _ in throw StudyActions.Problem.message("Injected failure") }
        XCTAssertThrowsError(try actions.prayerWU2AddSession(.init(on: "2026-10-13", prayerUID: item.id, title: item.title)))
        actions.prayerSave = nil
        XCTAssertNil(actions.questionFlag(item.id)); XCTAssertFalse(actions.context.hasChanges)
        try actions.prayerWU2AddSession(.init(on: "2026-10-13", prayerUID: item.id, title: item.title))
        XCTAssertNotNil(actions.questionFlag(item.id)); XCTAssertNil(actions.prayerDetails(item.id))
        try actions.savePrayerWU2Schedule(item.id, value: .init(weekdays: [3]), from: nil, observed: [], resolving: false)
        XCTAssertEqual(actions.prayerDetails(item.id)?.dailyEnabled, true)
        XCTAssertEqual(try actions.prayerVersions(PrayerSchedule.self, targetUID: item.id).count, 1)
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }
    func testChoiceBrowsersFetchOncePerModelAndRetainCompetingHeadsAndReceipts() throws {
        for index in 0..<8 {
            _ = try actions.savePrayerDraft(uid: "fixture-draft-\(index)", .init(kind: "review", writing: "Made up \(index)", disposition: index == 0 ? "applied" : "pending"), from: nil)
            _ = try actions.savePrayerView(uid: "fixture-view-\(index)", .init(name: "View \(index)", definition: [:]), from: nil)
            let person = String(format: "10000000-0000-4000-8000-%012d", index)
            _ = try actions.setPersonPrayerCard(.init(personUID: person, name: "Made up \(index)"))
        }
        let base = try XCTUnwrap(actions.prayerVersionHeads(PrayerNamedView.self, targetUID: "fixture-view-0").first)
        _ = try actions.savePrayerView(uid: "fixture-view-0", .init(name: "Device A", definition: [:]), from: base.uid)
        _ = try actions.savePrayerView(uid: "fixture-view-0", .init(name: "Device B", definition: [:]), from: base.uid)
        var reads = 0; actions.prayerFetchCheck = { reads += 1 }
        defer { actions.prayerFetchCheck = nil }
        XCTAssertEqual(try actions.prayerWU2Drafts().count, 8); XCTAssertEqual(reads, 1)
        XCTAssertEqual(try actions.prayerWU2People().count, 8); XCTAssertEqual(reads, 2)
        XCTAssertEqual(try actions.prayerWU2Views().first?.heads.count, 2); XCTAssertEqual(reads, 3)
    }

    func testClearingExtraScheduleKeepsDeliberateRotationOptOut() throws {
        let flag = try actions.addPrayer(.init(title: "Not in rotation", body: "Made up words", dailyEnabled: false))
        try actions.savePrayerWU2Schedule(flag.uid, value: .init(), from: nil, observed: [], resolving: false)
        XCTAssertEqual(actions.prayerDetails(flag.uid)?.dailyEnabled, false)
        let heads = try actions.prayerVersionHeads(PrayerSchedule.self, targetUID: flag.uid)
        try actions.savePrayerWU2Schedule(flag.uid, value: .init(weekdays: [3]), from: heads.first?.uid, observed: heads.map(\.uid), resolving: false)
        XCTAssertEqual(actions.prayerDetails(flag.uid)?.dailyEnabled, true)
        XCTAssertTrue(try actions.resolvedPrayerEvents().isEmpty)
    }

}
