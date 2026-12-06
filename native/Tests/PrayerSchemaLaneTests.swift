import SwiftData
import XCTest

@MainActor final class PrayerSchemaLaneTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    let robin = "10000000-0000-4000-8000-000000000001"
    let aster = "10000000-0000-4000-8000-000000000002"
    let instant = Date(timeIntervalSince1970: 1_792_000_000)

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
        _ = try actions.setPrayerSettings(timeZoneID: "America/Los_Angeles")
    }
    func request() throws -> PrayerItem {
        let flag = try actions.addPrayer(title: "A synthetic request", body: "Original made-up words")
        return try XCTUnwrap(actions.prayer(flag.uid))
    }
    enum Failure: Error { case injected }

    func testFailedSaveLeavesNoMutationForAnUnrelatedLaterSave() throws {
        let item = try request()
        let failing = StudyActions(context: container.mainContext, prayerSave: { _ in throw Failure.injected })
        let before = actions.fetch(HistoryEvent.self).count
        XCTAssertThrowsError(try failing.updatePrayer(item, on: "2026-10-13", text: "Keep this editor draft for retry"))
        XCTAssertThrowsError(try failing.prayed(prayerUID: item.id, on: "2026-10-13"))
        XCTAssertThrowsError(try failing.restPrayer(item))
        XCTAssertThrowsError(try failing.answer(item, text: "Draft answer", on: .some("2026-10-13")))
        XCTAssertFalse(container.mainContext.hasChanges)
        _ = try actions.addPrayer(title: "Unrelated later save", body: "Other made-up words")
        XCTAssertTrue(actions.fetch(PrayerUpdate.self).isEmpty)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertTrue(actions.fetch(PrayerAnswerEpisode.self).isEmpty)
        XCTAssertEqual(actions.prayer(item.id)?.flag?.prayerState, "active")
        XCTAssertEqual(actions.fetch(HistoryEvent.self).count, before + 1)
        XCTAssertEqual(try actions.updatePrayer(item, on: "2026-10-13", text: "Keep this editor draft for retry").text, "Keep this editor draft for retry")
    }
    func testPendingOtherEditIsRetainedAndPrayerAttemptIsRefused() throws {
        let item = try request()
        let notebook = Notebook(name: "An unrelated unsaved notebook")
        container.mainContext.insert(notebook)
        XCTAssertThrowsError(try actions.restPrayer(item))
        XCTAssertTrue(container.mainContext.hasChanges)
        try container.mainContext.save()
        XCTAssertEqual(actions.fetch(Notebook.self).map(\.name), [notebook.name])
        XCTAssertFalse(try XCTUnwrap(actions.prayer(item.id)).isResting)
    }
    func testUnreadableFetchCannotProduceASavedEmptyHand() throws {
        let failing = StudyActions(context: container.mainContext, prayerFetchCheck: { throw Failure.injected })
        XCTAssertThrowsError(try failing.ensurePrayerHand(at: instant))
        XCTAssertThrowsError(try failing.prayerPresentation(at: instant))
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        XCTAssertFalse(container.mainContext.hasChanges)
    }
    func testOpeningFreshPrayerDoesNotChooseAZoneOrDeal() throws {
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let reader = StudyActions(context: fresh.mainContext)
        XCTAssertThrowsError(try reader.prayerPresentation(at: instant))
        XCTAssertTrue(reader.fetch(PrayerSettings.self).isEmpty)
        XCTAssertTrue(reader.fetch(PrayerHand.self).isEmpty)
        _ = try reader.setPrayerSettings(timeZoneID: "UTC")
        XCTAssertThrowsError(try reader.ensurePrayerHand(at: instant))
        let intentionalEmpty = try reader.confirmFirstPrayerDeal(at: instant)
        XCTAssertEqual(intentionalEmpty.entriesJSON, "[]")
        XCTAssertEqual(try reader.ensurePrayerHand(at: instant).uid, intentionalEmpty.uid)
    }
    func testAnswersKeepEpisodesDatesAndBranchesAcrossReopen() throws {
        let item = try request()
        _ = try actions.answer(item, text: "First exact answer", on: .some("2026-10-11"))
        let first = try XCTUnwrap(actions.prayerAnswerEpisodes(item.id).first)
        XCTAssertThrowsError(try actions.answer(try XCTUnwrap(actions.prayer(item.id)), text: "A stale overwrite"))
        let a = try actions.editPrayerAnswer(episodeUID: first.uid, on: "2026-10-10", text: "Mac wording", from: first.uid)
        let b = try actions.editPrayerAnswer(episodeUID: first.uid, on: "2026-10-11", text: "iPad wording", from: first.uid)
        XCTAssertEqual(Set(try actions.prayerVersionHeads(PrayerAnswerRevision.self, targetUID: first.uid).map(\.uid)), Set([a.uid, b.uid]))
        _ = try actions.editPrayerAnswer(episodeUID: first.uid, on: "2026-10-11", text: "Reviewed combined wording", from: b.uid, resolving: [a.uid])
        try actions.reopen(try XCTUnwrap(actions.prayer(item.id)))
        XCTAssertNil(actions.prayer(item.id)?.prayerAnsweredOn)
        XCTAssertEqual(try PrayerSchema.decode(PrayerSchema.Answer.self, first.payloadJSON).on, "2026-10-11")
        _ = try actions.answer(try XCTUnwrap(actions.prayer(item.id)), text: "Second episode", on: .some("2026-10-13"))
        XCTAssertEqual(try actions.prayerAnswerEpisodes(item.id).count, 2)
    }
    func testDirectFlagAnswerUsesSharedPrayerDay() throws {
        let item = try request(), flag = try XCTUnwrap(actions.questionFlag(item.id))
        _ = try actions.answer(flag, text: "From note or sermon", at: instant)
        XCTAssertEqual(flag.prayerAnsweredOn, PrayerDealer.day(for: instant, timeZoneID: "America/Los_Angeles")?.key)
    }
    func testReopenedMonumentConvertsAndKeepsUndatedStory() throws {
        var r = Prayers.Request(title: "Synthetic monument", body: "An undated story"); r.isMonument = true
        let flag = try actions.addPrayer(r)
        XCTAssertThrowsError(try actions.answer(flag, text: "Replace an explicitly saved empty episode"))
        XCTAssertEqual(try actions.prayerAnswerEpisodes(flag.uid).count, 1)
        XCTAssertEqual(actions.prayer(flag.uid)?.answer, "")
        try actions.reopen(flag)
        XCTAssertEqual(actions.prayerDetails(flag.uid)?.isMonument, false)
        XCTAssertEqual(try actions.prayerAnswerEpisodes(flag.uid).count, 1)
        XCTAssertNil(try PrayerSchema.decode(PrayerSchema.Answer.self, XCTUnwrap(actions.prayerAnswerEpisodes(flag.uid).first).payloadJSON).on)
        XCTAssertTrue(try actions.prayerEligible(XCTUnwrap(actions.prayer(flag.uid)), on: "2026-10-13"))
    }
    func testCancellationSurvivesLateLiveDuplicateAndWrongDayCorrectionIsAtomic() throws {
        let item = try request()
        _ = try actions.prayed(prayerUID: item.id, on: "2026-10-12")
        let event = try XCTUnwrap(actions.prayerEvents().first)
        try actions.removePrayerEvent(event)
        let late = PrayerEvent(prayerUID: item.id, on: event.on); late.uid = "late-live-copy"
        container.mainContext.insert(late); try container.mainContext.save()
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertThrowsError(try actions.prayed(prayerUID: item.id, on: event.on))
        try actions.removePrayerEvent(event, restore: true)
        let failing = StudyActions(context: container.mainContext, prayerSave: { _ in throw Failure.injected })
        XCTAssertThrowsError(try failing.correctPrayerEvent(event, to: "2026-10-13"))
        XCTAssertEqual(actions.prayerEvents().map(\.on), ["2026-10-12"])
        try actions.correctPrayerEvent(event, to: "2026-10-13")
        XCTAssertEqual(actions.prayerEvents().map(\.on), ["2026-10-13"])
        XCTAssertEqual(actions.fetch(PrayerEvent.self).filter { $0.on == event.on }.count, 2, "original evidence retained")
    }
    func testPersonCardsAndEveryExtraEventUseActualEvidence() throws {
        let item = try request()
        _ = try actions.setPersonPrayerCard(.init(personUID: robin, name: "Robin", dailyEnabled: true))
        let hand = try actions.confirmFirstPrayerDeal(at: instant)
        let day = hand.on
        _ = try actions.prayed(prayerUID: item.id, on: day)
        _ = try actions.prayed(personUID: aster, on: day)
        let resolved = try XCTUnwrap(actions.prayerHand(on: day))
        XCTAssertTrue(resolved.rows.contains { $0.entry.prayerUID == "person-card/" + robin })
        XCTAssertTrue(resolved.alsoPrayed.contains { $0.entry.prayerUID == "person-card/" + aster && $0.isPrayed })
        XCTAssertEqual(try actions.personPrayerHistory(aster).count, 1)
        XCTAssertEqual(actions.fetch(QuestionFlag.self).count, 1, "no invented request for a person")
    }
    func testAtomicPersonAndScheduleResolutionNeverMixesTuples() throws {
        let a = PrayerDetails(uid: "same"), b = PrayerDetails(uid: "same")
        a.personUID = robin; a.personName = "Robin"; a.subjectKind = "person"
        b.personUID = aster; b.personName = "Aster"; b.subjectKind = "person"
        a.prayOnKind = "weekday"; a.prayOnValue = "monday"
        b.prayOnKind = "date"; b.prayOnValue = "2026-10-13"
        a.fieldUpdatedAtJSON = Prayers.clockJSON(["personUID": 5, "personName": 1, "prayOnKind": 5, "prayOnValue": 1])
        b.fieldUpdatedAtJSON = Prayers.clockJSON(["personUID": 1, "personName": 4, "prayOnKind": 1, "prayOnValue": 4])
        let d = try XCTUnwrap(Prayers.details([a, b])["same"])
        XCTAssertEqual(d.personUID, robin); XCTAssertEqual(d.personName, "Robin")
        XCTAssertEqual(d.prayOnKind, "weekday"); XCTAssertEqual(d.prayOnValue, "monday")
        XCTAssertEqual(d.associationConflicts.count, 2)
        XCTAssertEqual(Prayers.details([a, b]), Prayers.details([b, a]))
    }
    func testTypedRestoreRefusesMalformedHandsWithoutLeavingAnyRows() throws {
        let item = try request()
        var archive = try StudyExport.build(container.mainContext)
        var section = try XCTUnwrap(archive["prayer_study"] as? [String: Any])
        section["hands"] = [["id": "bad", "on": "2026-10-13", "candidate_uid": "candidate", "source": "dealt", "entries_json": "[42]", "provenance_json": "{}"]]
        archive["prayer_study"] = section
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertThrowsError(try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: fresh.mainContext))
        XCTAssertFalse(fresh.mainContext.hasChanges)
        XCTAssertTrue(try fresh.mainContext.fetch(FetchDescriptor<QuestionFlag>()).isEmpty)
        XCTAssertNotNil(actions.prayer(item.id))
    }
    func testVersionRoundTripRetainsDraftBranchesPermissionsAndCorrections() throws {
        let item = try request()
        let original = try actions.savePrayerDraft(uid: "independent-draft", .init(kind: "request", writing: "Original writing"), from: nil)
        let a = try actions.savePrayerDraft(uid: original.targetUID, .init(kind: "request", writing: "Mac writing"), from: original.uid)
        let b = try actions.savePrayerDraft(uid: original.targetUID, .init(kind: "request", writing: "iPad writing"), from: original.uid)
        _ = try actions.setPrayerSharingPermission(item.id, .init(audience: "Chosen audience", wording: "Approved words", on: "2026-10-13"), from: nil)
        _ = try actions.setPrayerBoundary(uid: item.id, .init(statement: "Do not redistribute", on: "2026-10-13", kinds: ["sharing"]), from: nil)
        _ = try actions.setPrayerReminderPolicy(.init(), from: nil)
        _ = try actions.setPrayerSchedule(item.id, .init(weekdays: [2, 4], everyDays: 7, startsOn: "2026-10-13"), from: nil)
        let data = try StudyExport.data(container.mainContext)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, mode: .verifiedFreshRestore)
        let reader = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(Set(try reader.prayerVersionHeads(PrayerWritingDraft.self, targetUID: original.targetUID).map(\.uid)), Set([a.uid, b.uid]))
        XCTAssertFalse(try reader.maySharePrayer(item.id, audience: "Chosen audience", on: "2026-10-13"))
        XCTAssertEqual(try reader.prayerVersions(PrayerReminderPolicy.self).count, 1)
        XCTAssertThrowsError(try WebImport.run(data, context: fresh.mainContext, mode: .verifiedFreshRestore))
        _ = try WebImport.run(data, context: fresh.mainContext)
        XCTAssertEqual(try reader.prayerVersions(PrayerWritingDraft.self).count, 3)
    }
    func testRicherSchedulesAndTimedRestHaveNoPrayerEvidence() throws {
        let item = try request()
        let p = PrayerSchema.Schedule(weekdays: [2, 4], everyDays: 7, startsOn: "2026-10-13", dailyFrom: "2026-10-20", dailyThrough: "2026-10-23")
        XCTAssertTrue(p.pinned(on: "2026-10-20", weekday: 3))
        XCTAssertFalse(p.pinned(on: "2026-10-14", weekday: 3))
        try actions.restPrayer(item, until: "2026-10-20")
        XCTAssertFalse(try actions.prayerEligible(XCTUnwrap(actions.prayer(item.id)), on: "2026-10-19"))
        XCTAssertTrue(try actions.prayerEligible(XCTUnwrap(actions.prayer(item.id)), on: "2026-10-20"))
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }
    func testNonAnswerEndingsAndThanksgivingPreserveAnswers() throws {
        let item = try request()
        _ = try actions.answer(item, text: "A made-up answer", on: .some("2026-10-12"))
        let card = try actions.continueInThanksgiving(XCTUnwrap(actions.prayer(item.id)), request: .init(title: "Thanksgiving", body: "A separate card"))
        XCTAssertEqual(actions.prayerDetails(card.uid)?.thanksgivingSourceUID, item.id)
        XCTAssertTrue(try XCTUnwrap(actions.prayer(item.id)).isAnswered)
        try actions.endPrayer(XCTUnwrap(actions.prayer(item.id)), disposition: "situation-changed", on: "2026-10-13", explanation: "Circumstances changed")
        XCTAssertFalse(try XCTUnwrap(actions.prayer(item.id)).isAnswered)
        XCTAssertEqual(try actions.prayerAnswerEpisodes(item.id).count, 1)
    }
    func testNewHandsFreezeDSTBoundariesAndOldHandsRemainUnknown() throws {
        let boundaries = try XCTUnwrap(PrayerDealer.boundaries(day: "2026-11-01", timeZoneID: "America/Los_Angeles"))
        XCTAssertEqual(boundaries.1.timeIntervalSince(boundaries.0), 25 * 3600)
        let hand = try actions.confirmFirstPrayerDeal(at: instant)
        XCTAssertEqual(hand.timeZoneID, "America/Los_Angeles")
        XCTAssertNotNil(hand.dayStart); XCTAssertNotNil(hand.dayEnd)
        let old = PrayerHand(on: "2026-10-01")
        XCTAssertNil(old.timeZoneID); XCTAssertNil(old.dayStart); XCTAssertNil(old.dayEnd)
    }
    func testObservedBaseRequiredAndPersonIDsCanonicalAtActions() throws {
        let item = try request(), flag = try XCTUnwrap(actions.questionFlag(item.id))
        XCTAssertThrowsError(try actions.editPrayer(flag, from: nil, body: "Unobserved overwrite"))
        var p = Prayers.Request(title: "Person", body: "Words"); p.subjectKind = "person"; p.personName = "Robin"; p.personUID = "not-a-uuid"
        XCTAssertThrowsError(try actions.addPrayer(p))
        p.personUID = robin.uppercased()
        XCTAssertEqual(try actions.checkedPrayer(p).personUID, robin)
        XCTAssertThrowsError(try actions.prayed(personUID: "not-a-uuid", on: "2026-10-13"))
    }
}

extension PrayerSchemaLaneTests {
    func testAmendmentsAliasesAndManualAdditionsRetainOriginalHandAndWriting() throws {
        let item = try request()
        let update = try actions.updatePrayer(item, on: "2026-10-11", text: "The original development")
        let correction = try actions.amendPrayerUpdate(update.uid, .init(on: "2026-10-12", text: "Corrected development"), from: nil)
        XCTAssertEqual(update.text, "The original development")
        XCTAssertEqual(try actions.prayerDevelopments(item.id).first?.text, "Corrected development")
        _ = try actions.amendPrayerUpdate(update.uid, .init(on: "2026-10-12", text: "Corrected development", removed: true), from: correction.uid)
        XCTAssertTrue(try actions.prayerDevelopments(item.id).isEmpty)
        let hand = PrayerHand(on: "2026-10-13", entriesJSON: "[{\"prayerUID\":null,\"title\":\"Original unmatched label\"}]", source: "imported")
        container.mainContext.insert(hand); try container.mainContext.save()
        let frozen = hand.entriesJSON
        _ = try actions.linkHistoricalPrayerEntry(.init(handUID: hand.uid, index: 0, originalTitle: "Original unmatched label", prayerUID: item.id), from: nil)
        _ = try actions.addToPrayerSession(.init(on: hand.on, personUID: robin, title: "Robin"))
        let visible = try XCTUnwrap(actions.prayerHand(on: hand.on))
        XCTAssertEqual(visible.rows.first?.entry.prayerUID, item.id)
        XCTAssertEqual(visible.manualRows.count, 1)
        XCTAssertEqual(hand.entriesJSON, frozen)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }
    func testRequesterRecipientAndValidatedPassagesRoundTrip() throws {
        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        var p = Prayers.Request(title: "Robin asked for Aster", body: "Synthetic recipient writing")
        p.subjectKind = "person"; p.personUID = aster; p.personName = "Aster"
        p.requestedByUID = robin; p.requestedByName = "Robin"; p.topicName = "Courage"
        let flag = try actions.addPrayer(p)
        let passage = PrayerSchema.Passage(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: chapter.sha256)
        _ = try actions.attachPrayerPassage(flag.uid, passage, library: library)
        _ = try actions.saveSharedReading(.init(agreementUID: "opaque-people-agreement", personUIDs: [robin], passage: passage, writing: "Private study questions", nextMeetingURL: "tasktracker://person/" + robin), library: library, from: nil)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(restored.prayerDetails(flag.uid)?.personUID, aster)
        XCTAssertEqual(restored.prayerDetails(flag.uid)?.requestedByUID, robin)
        XCTAssertEqual(try restored.prayerVersions(PrayerPassageAttachment.self).count, 1)
        XCTAssertEqual(try restored.prayerVersions(PrayerSharedReading.self).count, 1)
        var bad = passage; bad.sourceHash = "stale-source"
        XCTAssertThrowsError(try actions.attachPrayerPassage(flag.uid, bad, library: library))
    }
    func testReviewedMergeKeepsExactManifestAndOldHandReferences() throws {
        let source = try request()
        let destination = try actions.addPrayer(title: "Another synthetic request", body: "Different writing")
        let hand = try actions.confirmFirstPrayerDeal(at: instant), frozen = hand.entriesJSON
        let manifest = try actions.prayerMergeManifest(source.id)
        XCTAssertThrowsError(try actions.mergePrayers(sourceUID: source.id, destinationUID: destination.uid, reviewedManifest: [:], reason: "Unchecked"))
        _ = try actions.mergePrayers(sourceUID: source.id, destinationUID: destination.uid, reviewedManifest: manifest, reason: "Explicit review")
        XCTAssertEqual(try actions.canonicalPrayerUID(source.id), destination.uid)
        XCTAssertEqual(hand.entriesJSON, frozen)
        XCTAssertEqual(actions.prayerRevisions(source.id).count, 1)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertThrowsError(try actions.mergePrayers(sourceUID: destination.uid, destinationUID: source.id, reviewedManifest: actions.prayerMergeManifest(destination.uid), reason: "Cycle"))
    }
    func testImportPreviewNamesAddedSkippedAndConflictingWithoutMutation() throws {
        let item = try request()
        let data = try StudyExport.data(container.mainContext)
        let identical = try WebImport.preview(data, context: container.mainContext)
        XCTAssertTrue(identical.added.isEmpty); XCTAssertTrue(identical.conflicting.isEmpty); XCTAssertFalse(identical.skipped.isEmpty)
        XCTAssertEqual(identical.skipped.filter { $0.section == "prayer_study.details" }.map(\.uid), [item.id])
        XCTAssertFalse(identical.canRestoreFresh)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let added = try WebImport.preview(data, context: fresh.mainContext)
        XCTAssertEqual(added.added.filter { $0.section == "prayer_study.details" }.map(\.uid), [item.id])
        XCTAssertTrue(added.skipped.isEmpty); XCTAssertTrue(added.conflicting.isEmpty)
        XCTAssertTrue(added.canRestoreFresh)
        XCTAssertFalse(fresh.mainContext.hasChanges)
        XCTAssertEqual(try fresh.mainContext.fetchCount(FetchDescriptor<PrayerDetails>()), 0)
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var section = try XCTUnwrap(archive["prayer_study"] as? [String: Any])
        var details = try XCTUnwrap(section["details"] as? [[String: Any]])
        details[0]["category"] = "world"; section["details"] = details; archive["prayer_study"] = section
        let preview = try WebImport.preview(JSONSerialization.data(withJSONObject: archive), context: container.mainContext)
        XCTAssertEqual(preview.conflicting.map(\.uid), [item.id])
        XCTAssertEqual(preview.conflicting.map(\.section), ["prayer_study.details"])
        XCTAssertEqual(preview.conflicting.first?.id, "prayer_study.details/" + item.id)
        XCTAssertTrue(preview.added.isEmpty)
        XCTAssertFalse(container.mainContext.hasChanges)
        XCTAssertEqual(actions.prayerDetails(item.id)?.category, "personal")
    }
    func testOldBackupDefaultsAndUnknownMetadataSurviveRestore() throws {
        _ = try request()
        var archive = try StudyExport.build(container.mainContext)
        var section = try XCTUnwrap(archive["prayer_study"] as? [String: Any])
        section.removeValue(forKey: "records"); section.removeValue(forKey: "schema_revision")
        var settings = try XCTUnwrap(section["settings"] as? [[String: Any]])
        settings[0].removeValue(forKey: "setup_confirmed"); settings[0].removeValue(forKey: "first_deal_confirmed")
        section["settings"] = settings
        var details = try XCTUnwrap(section["details"] as? [[String: Any]])
        details[0]["future_provenance"] = ["source": "Keep this unknown future metadata"]
        section["details"] = details; archive["prayer_study"] = section
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: fresh.mainContext)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertFalse(restored.prayerSettings().setupConfirmed)
        XCTAssertTrue(try restored.prayerVersions(PrayerWritingDraft.self).isEmpty)
        let reexported = try Prayers.exportRows(fresh.mainContext)
        let restoredDetails = try XCTUnwrap(reexported["details"] as? [[String: Any]])
        XCTAssertEqual((restoredDetails[0]["future_provenance"] as? [String: String])?["source"], "Keep this unknown future metadata")
    }
    func testChronologicalDateOnlyAnswersAndAnniversaryScope() throws {
        let old = try request()
        _ = try actions.answer(old, text: "Older imported day", on: .some("2025-10-13"), at: nil)
        let recent = try request()
        _ = try actions.answer(recent, text: "Recent exact day", on: .some("2026-10-12"), at: nil)
        let unknown = try request()
        _ = try actions.answer(unknown, text: "Genuinely unknown", on: .some(nil), at: nil)
        let sorted = actions.allPrayers().filter(\.isAnswered)
        XCTAssertEqual(sorted.map(\.id), [recent.id, old.id, unknown.id])
        XCTAssertEqual(Prayers.onThisDay(sorted, day: "2026-10-13").map(\.id), [old.id])
    }
    func testPrivateDestinationsAndOffReminderDefaults() throws {
        _ = try request()
        let publicRead = try actions.prayerSchemaRead(includePrivateWriting: false)
        XCTAssertNil(publicRead["details"]); XCTAssertNil(publicRead["records"])
        let defaults = PrayerSchema.Reminder()
        XCTAssertFalse(defaults.enabled); XCTAssertTrue(defaults.selectedAnniversaryUIDs.isEmpty)
        XCTAssertThrowsError(try actions.setPrayerReminderPolicy(.init(enabled: true), from: nil))
    }
}


extension PrayerSchemaLaneTests {
    func testImmediateUndoOnlyBelongsToTheCreatingTap() throws {
        let item = try request()
        let first = try actions.prayedWithUndo(prayerUID: item.id, on: "2026-10-13")
        let token = try XCTUnwrap(first.1)
        XCTAssertNil(try actions.prayedWithUndo(prayerUID: item.id, on: "2026-10-13").1)
        try actions.undoPrayerTap(token)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertEqual(actions.fetch(PrayerEvent.self).count, 1)
    }
}

extension PrayerSchemaLaneTests {
    func testAtomicCloudFieldsSurviveMixedCompatibilityMirrors() throws {
        let row = PrayerDetails(uid: "mixed-cloud-record")
        row.subjectKind = "person"; row.personUID = aster; row.personName = "Robin"
        row.prayOnKind = "weekday"; row.prayOnValue = "2026-10-13"
        row.associationJSON = Prayers.atomicJSON(Prayers.AssociationValue(clock: 100, subjectKind: "person", personUID: robin, personName: "Robin"))
        row.scheduleJSON = Prayers.atomicJSON(Prayers.ScheduleValue(clock: 100, kind: "weekday", value: "monday"))
        let d = try XCTUnwrap(Prayers.details([row])[row.uid])
        XCTAssertEqual(d.personUID, robin); XCTAssertEqual(d.personName, "Robin")
        XCTAssertEqual(d.prayOnKind, "weekday"); XCTAssertEqual(d.prayOnValue, "monday")
    }
    func testReviewChangesRefuseTheFirstDealWithoutSavingSettingsOrHand() throws {
        let preview = try actions.previewPrayerSelection(timeZoneID: "UTC", at: instant)
        XCTAssertTrue(preview.isEmpty)
        _ = try request()
        XCTAssertThrowsError(try actions.configurePrayerAndDeal(timeZoneID: "UTC", reviewedEntries: preview, at: instant))
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        XCTAssertFalse(actions.prayerSettings().firstDealConfirmed)
        XCTAssertEqual(actions.prayerSettings().timeZoneID, "America/Los_Angeles")
        let current = try actions.previewPrayerSelection(timeZoneID: "UTC", at: instant)
        _ = try actions.configurePrayerAndDeal(timeZoneID: "UTC", reviewedEntries: current, at: instant)
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 1)
    }
    func testBatchedCaptureWith150RequestsAndThousandsOfRevisions() throws {
        for i in 0..<150 {
            let uid = "synthetic-large-\(i)"
            let flag = QuestionFlag(uid: uid, kind: "request", purpose: .prayer)
            flag.label = "Made-up request \(i)"; flag.prayerState = "active"
            let d = PrayerDetails(uid: uid); d.body = "Initial synthetic body"
            container.mainContext.insert(flag); container.mainContext.insert(d)
            var parent: String?
            for j in 0..<30 {
                let r = PrayerRevision(uid: "revision-\(i)-\(j)", prayerUID: uid, baseUID: parent, body: "Synthetic version \(j)")
                container.mainContext.insert(r); parent = r.uid
            }
        }
        try container.mainContext.save()
        let start = Date.now
        let snapshot = try StudyExport.snapshot(container.mainContext)
        let elapsed = Date.now.timeIntervalSince(start)
        let object = try snapshot.object(), section = try XCTUnwrap(object["prayer_study"] as? [String: Any])
        XCTAssertEqual((section["details"] as? [Any])?.count, 150)
        XCTAssertEqual((section["revisions"] as? [Any])?.count, 4500)
        print("WS synthetic 150-request/4500-revision capture: \(elapsed * 1000) ms")
    }
}

extension PrayerSchemaLaneTests {
    func testConfirmedSharedSetupCannotDealBeforeItsKnownRequestsArrive() throws {
        let settings = try XCTUnwrap(actions.fetch(PrayerSettings.self).first)
        settings.firstDealConfirmed = true
        settings.setupManifestJSON = try PrayerSchema.json(PrayerSetupManifest(requestUIDs: ["still-arriving"], personUIDs: []))
        try container.mainContext.save()
        XCTAssertThrowsError(try actions.ensurePrayerHand(at: instant))
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        _ = try actions.addPrayer(.init(title: "Arriving request", body: "Synthetic synced writing"), uid: "still-arriving")
        XCTAssertEqual(try actions.ensurePrayerHand(at: instant).on, PrayerDealer.day(for: instant, timeZoneID: "America/Los_Angeles")?.key)
    }
}

extension PrayerSchemaLaneTests {
    func testFirstStoryOnLegacyAnsweredLineIsAtomicAndKeepsUnknownDay() throws {
        let library = try Library.inMemory(); try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let note = try actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: "Answered: A synthetic legacy answer")
        let line = try XCTUnwrap(actions.questions(of: note, purpose: .prayer).first)
        let failing = StudyActions(context: container.mainContext, prayerSave: { _ in throw Failure.injected })
        XCTAssertThrowsError(try failing.answer(line, text: "First explicit story"))
        XCTAssertFalse(container.mainContext.hasChanges)
        XCTAssertTrue(actions.fetch(QuestionFlag.self).isEmpty)
        XCTAssertTrue(actions.fetch(PrayerAnswerEpisode.self).isEmpty)
        XCTAssertTrue(actions.fetch(PrayerStateChange.self).isEmpty)
        _ = try actions.addPrayer(title: "Unrelated later save", body: "Synthetic words")
        XCTAssertTrue(actions.fetch(PrayerAnswerEpisode.self).isEmpty)
        _ = try actions.answer(line, text: "First explicit story")
        let episode = try XCTUnwrap(actions.prayerAnswerEpisodes(line.id).first)
        let answer = try PrayerSchema.decode(PrayerSchema.Answer.self, episode.payloadJSON)
        XCTAssertEqual(answer.text, "First explicit story")
        XCTAssertNil(answer.on)
        XCTAssertNil(actions.questionFlag(line.id)?.answeredAt)
        _ = try actions.answer(line, text: answer.text)
        XCTAssertEqual(try actions.prayerAnswerEpisodes(line.id).count, 1)
        XCTAssertThrowsError(try actions.answer(line, text: "Overwrite without an observed version"))
        XCTAssertEqual(actions.prayer(line.id)?.answer, answer.text)
        _ = try actions.editPrayerAnswer(episodeUID: episode.uid, on: "2026-10-12", text: "Reviewed story", from: episode.uid)
        XCTAssertTrue(try XCTUnwrap(actions.prayer(line.id)).isAnswered)
        XCTAssertEqual(actions.prayer(line.id)?.prayerAnsweredOn, "2026-10-12")
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(restored.prayer(line.id)?.answer, "Reviewed story")
        XCTAssertNil(restored.questionFlag(line.id)?.answeredAt)
        XCTAssertNil(try PrayerSchema.decode(PrayerSchema.Answer.self, XCTUnwrap(restored.prayerAnswerEpisodes(line.id).first).payloadJSON).on)
    }

    func testRestoreRefusesMissingAnswerNoteWithoutLeavingAnyRows() throws {
        let item = try request()
        var archive = try StudyExport.build(container.mainContext)
        var questions = try XCTUnwrap(archive["question_study"] as? [String: Any])
        var rows = try XCTUnwrap(questions["questions"] as? [[String: Any]])
        rows[0]["answer_note_id"] = "missing-answer-note"
        questions["questions"] = rows; archive["question_study"] = questions
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertThrowsError(try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: fresh.mainContext))
        XCTAssertFalse(fresh.mainContext.hasChanges)
        XCTAssertTrue(try fresh.mainContext.fetch(FetchDescriptor<QuestionFlag>()).isEmpty)
        XCTAssertNotNil(actions.prayer(item.id))
    }

    func testChangingAnInkPrayerKindKeepsImmutableAnswerStateAndRestore() throws {
        let library = try Library.inMemory(); try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let drawing = try actions.saveDrawing(DrawingData(width: 1000, height: 800, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [40, 60, 0.5]]),
        ]))
        let note = try actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: DrawingFormat.reference(drawing.uid))
        let flag = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 10, y: 20, width: 30, height: 40), label: "Synthetic prayer", purpose: .prayer)
        _ = try actions.answer(flag, text: "Retained first answer", on: .some("2026-10-12"), at: nil)
        _ = try actions.changeKind(flag, to: .question)
        try actions.reopen(flag)
        _ = try actions.changeKind(flag, to: .prayer)
        XCTAssertFalse(try XCTUnwrap(actions.prayer(flag.uid)).isAnswered)
        XCTAssertEqual(try actions.prayerAnswerEpisodes(flag.uid).count, 1)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertFalse(try XCTUnwrap(restored.prayer(flag.uid)).isAnswered)
        let answer = try PrayerSchema.decode(PrayerSchema.Answer.self, XCTUnwrap(restored.prayerAnswerEpisodes(flag.uid).first).payloadJSON)
        XCTAssertEqual(answer.text, "Retained first answer")
        XCTAssertEqual(answer.on, "2026-10-12")
        XCTAssertEqual(restored.fetch(Drawing.self).count, 1)
    }
}

extension PrayerSchemaLaneTests {
    func testMonumentMetadataUsesTheSameImmutableAnsweredState() throws {
        let item = try request()
        try actions.restPrayer(item)
        let resting = try XCTUnwrap(actions.prayer(item.id)), flag = try XCTUnwrap(resting.flag)
        var request = Prayers.request(for: resting); request.isMonument = true
        try actions.editPrayerDetails(flag, request, from: actions.prayerHeads(item.id).first)
        XCTAssertTrue(try XCTUnwrap(actions.prayer(item.id)).isAnswered)
        XCTAssertEqual(try actions.prayerAnswerEpisodes(item.id).count, 1)
        try actions.reopen(flag)
        XCTAssertFalse(try XCTUnwrap(actions.prayer(item.id)).isAnswered)
        XCTAssertEqual(actions.prayerDetails(item.id)?.isMonument, false)
    }
}

extension PrayerSchemaLaneTests {
    func testRecurrenceUsesCalendarDaysAcrossTheMacDSTChange() {
        XCTAssertEqual(PrayerDealer.days(from: "2026-10-31", to: "2026-11-02"), 2)
        let schedule = PrayerSchema.Schedule(everyDays: 7, startsOn: "2026-10-27")
        XCTAssertTrue(schedule.pinned(on: "2026-11-03", weekday: 3))
        XCTAssertFalse(schedule.pinned(on: "2026-11-02", weekday: 2))
    }
}
