import Foundation
import SwiftData
import XCTest

@MainActor final class PrayerWU2BTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    var folder: URL!
    enum Failure: Error { case injected }
    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDown() async throws { if let folder { try? FileManager.default.removeItem(at: folder) } }
    func request(_ title: String = "Synthetic request", body: String = "Made-up approved words") throws -> PrayerItem {
        try request(.init(title: title, body: body))
    }
    func request(_ value: Prayers.Request) throws -> PrayerItem {
        let row = try actions.addPrayer(value)
        return try XCTUnwrap(actions.prayer(row.uid))
    }
    func failingActions() -> StudyActions { .init(context: container.mainContext, prayerSave: { _ in throw Failure.injected }) }

    func testPermissionIsRequestSpecificAndChecksWordingAudienceExpiryRevocation() throws {
        let item = try request(), other = try request("Separate request")
        let preview = try PrayerSharingPreview.make(source: item.details!.body, selected: "approved words", audience: "Chosen audience", redactions: [])
        XCTAssertThrowsError(try PrayerReviewWorkflows.permissionForCopy(actions, prayerUID: item.id, preview: preview, selected: "approved words", day: "2026-10-13"))
        let row = try actions.setPrayerSharingPermission(item.id, .init(audience: preview.audience, wording: "approved words", on: "2026-10-12", expiresOn: "2026-10-13"), from: nil)
        XCTAssertNoThrow(try PrayerReviewWorkflows.permissionForCopy(actions, prayerUID: item.id, preview: preview, selected: "approved words", day: "2026-10-13"))
        XCTAssertThrowsError(try PrayerReviewWorkflows.permissionForCopy(actions, prayerUID: other.id, preview: preview, selected: "approved words", day: "2026-10-13"))
        XCTAssertThrowsError(try PrayerReviewWorkflows.permissionForCopy(actions, prayerUID: item.id, preview: preview, selected: "Made-up", day: "2026-10-13"))
        XCTAssertFalse(try actions.maySharePrayer(item.id, audience: "Other audience", on: "2026-10-13"))
        XCTAssertFalse(try actions.maySharePrayer(item.id, audience: preview.audience, on: "2026-10-14"))
        _ = try actions.setPrayerSharingPermission(item.id, .init(audience: preview.audience, wording: "approved words", on: "2026-10-12", expiresOn: nil, revoked: true), from: row.uid)
        XCTAssertFalse(try actions.maySharePrayer(item.id, audience: preview.audience, on: "2026-10-13"))
    }
    func testPermissionConflictsRequireExplicitResolveAndBoundaryStillWins() throws {
        let item = try request()
        let p = PrayerSchema.Permission(audience: "Chosen audience", wording: "words", on: "2026-10-13", expiresOn: nil)
        let original = try actions.setPrayerSharingPermission(item.id, p, from: nil)
        let mac = try actions.setPrayerSharingPermission(item.id, p, from: original.uid)
        let pad = try actions.setPrayerSharingPermission(item.id, p, from: original.uid)
        XCTAssertFalse(try actions.maySharePrayer(item.id, audience: p.audience, on: p.on))
        _ = try actions.setPrayerSharingPermission(item.id, p, from: pad.uid, resolving: [mac.uid])
        XCTAssertTrue(try actions.maySharePrayer(item.id, audience: p.audience, on: p.on))
        _ = try actions.setPrayerBoundary(uid: item.id, .init(personUID: nil, statement: "Do not share", on: p.on, expiresOn: nil, kinds: ["sharing"]), from: nil)
        XCTAssertFalse(try actions.maySharePrayer(item.id, audience: p.audience, on: p.on))
        let unreadable = StudyActions(context: container.mainContext, prayerFetchCheck: { throw Failure.injected })
        XCTAssertThrowsError(try unreadable.maySharePrayer(item.id, audience: p.audience, on: p.on))
    }
    func testHistoricalPromotionKeepsOriginalProvenanceAndCreatesNoEvidence() throws {
        let hand = PrayerHand(on: "2026-09-01", entriesJSON: "[{\"prayerUID\":null,\"title\":\"Old exact label\"}]", source: "imported")
        hand.provenanceJSON = "{\"source\":\"synthetic-journal\"}"
        container.mainContext.insert(hand); try container.mainContext.save()
        let frozen = hand.entriesJSON, provenance = hand.provenanceJSON
        let value = Prayers.Request(title: "A reviewed new request", body: "New writing", dailyEnabled: false)
        try PrayerReviewWorkflows.promote(actions, handUID: hand.uid, index: 0, title: "Old exact label", request: value, newUID: "request/promoted")
        XCTAssertEqual(hand.entriesJSON, frozen); XCTAssertEqual(hand.provenanceJSON, provenance)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertNil(actions.prayerDetails("request/promoted")?.createdOn, "historical date is not guessed")
        XCTAssertEqual(actions.prayerHand(on: hand.on)?.rows.first?.entry.title, "Old exact label")
        XCTAssertEqual(actions.prayerHand(on: hand.on)?.rows.first?.item?.id, "request/promoted")
    }
    func testBadOrFailedPromotionRollsBackNewRequestAndAliasTogether() throws {
        let hand = PrayerHand(on: "2026-09-01", entriesJSON: "[{\"prayerUID\":null,\"title\":\"Exact\"}]", source: "imported")
        container.mainContext.insert(hand); try container.mainContext.save()
        let value = Prayers.Request(title: "Reviewed", body: "New writing")
        XCTAssertThrowsError(try PrayerReviewWorkflows.promote(actions, handUID: hand.uid, index: 0, title: "Wrong", request: value, newUID: "request/wrong"))
        XCTAssertNil(actions.prayer("request/wrong")); XCTAssertFalse(container.mainContext.hasChanges)
        XCTAssertThrowsError(try PrayerReviewWorkflows.promote(failingActions(), handUID: hand.uid, index: 0, title: "Exact", request: value, newUID: "request/failed"))
        XCTAssertNil(actions.prayer("request/failed")); XCTAssertTrue(try actions.prayerVersions(PrayerHandAlias.self).isEmpty)
    }
    func testAliasConflictResolutionAndRemovalAreOnlyOverlays() throws {
        let a = try request(), b = try request("Another request")
        let hand = PrayerHand(on: "2026-09-01", entriesJSON: "[{\"prayerUID\":null,\"title\":\"Exact\"}]")
        container.mainContext.insert(hand); try container.mainContext.save()
        let original = try actions.linkHistoricalPrayerEntry(.init(handUID: hand.uid, index: 0, originalTitle: "Exact", prayerUID: a.id), from: nil)
        let mac = try actions.linkHistoricalPrayerEntry(.init(handUID: hand.uid, index: 0, originalTitle: "Exact", prayerUID: a.id), from: original.uid)
        let pad = try actions.linkHistoricalPrayerEntry(.init(handUID: hand.uid, index: 0, originalTitle: "Exact", prayerUID: b.id), from: original.uid)
        XCTAssertNil(actions.prayerHand(on: hand.on)?.rows.first?.item)
        _ = try actions.linkHistoricalPrayerEntry(.init(handUID: hand.uid, index: 0, originalTitle: "Exact", prayerUID: b.id, removed: true), from: pad.uid, resolving: [mac.uid])
        XCTAssertNil(actions.prayerHand(on: hand.on)?.rows.first?.item)
        XCTAssertEqual(hand.entriesJSON, "[{\"prayerUID\":null,\"title\":\"Exact\"}]")
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }
    func testMergeRechecksDestinationWritingAndExactSourceManifest() throws {
        let a = try request(), b = try request("Destination")
        let reviewed = try PrayerReviewWorkflows.reviewMerge(actions, source: a.id, destination: b.id)
        _ = try actions.updatePrayer(b, on: "2026-10-13", text: "New destination development")
        XCTAssertThrowsError(try PrayerReviewWorkflows.merge(actions, reviewed: reviewed, reason: "Reviewed duplicate"))
        let refreshed = try PrayerReviewWorkflows.reviewMerge(actions, source: a.id, destination: b.id)
        _ = try actions.prayed(prayerUID: a.id, on: "2026-10-13")
        XCTAssertThrowsError(try PrayerReviewWorkflows.merge(actions, reviewed: refreshed, reason: "Reviewed duplicate"))
        XCTAssertTrue(try actions.prayerVersions(PrayerRequestRedirect.self).isEmpty)
    }
    func testMergePreservesWordsHistoryHandsAndAggregatesEvidence() throws {
        let a = try request(), b = try request("Destination", body: "Destination words stay")
        _ = try actions.updatePrayer(a, on: "2026-10-12", text: "Source development")
        _ = try actions.prayed(prayerUID: a.id, on: "2026-10-13")
        let hand = PrayerHand(on: "2026-10-13", entriesJSON: try PrayerSchema.json([Prayers.HandEntry(prayerUID: a.id, title: "Frozen source title")]))
        container.mainContext.insert(hand); try container.mainContext.save()
        let before = hand.entriesJSON
        let review = try PrayerReviewWorkflows.reviewMerge(actions, source: a.id, destination: b.id)
        try PrayerReviewWorkflows.merge(actions, reviewed: review, reason: "Reviewed duplicate")
        XCTAssertEqual(try actions.canonicalPrayerUID(a.id), b.id)
        XCTAssertEqual(actions.prayer(a.id)?.details?.body, "Made-up approved words")
        XCTAssertEqual(actions.prayer(b.id)?.details?.body, "Destination words stay")
        XCTAssertEqual(hand.entriesJSON, before)
        let displayed = try XCTUnwrap(actions.prayerHand(on: hand.on))
        XCTAssertEqual(displayed.rows.first?.item?.id, b.id); XCTAssertTrue(displayed.rows.first?.isPrayed == true)
        XCTAssertTrue(displayed.shownRequestUIDs.contains(b.id))
        XCTAssertEqual(displayed.rows.first?.recordedEvent?.prayerUID, a.id, "evidence provenance stays on source")
        let data = try PrayerUI.load(actions)
        XCTAssertTrue(data.timeline(b).contains { $0.text == "Source development" && $0.kind.contains(a.id) })
        XCTAssertEqual(data.rotationEvents.first?.prayerUID, b.id)
        XCTAssertTrue(data.hasPrayerEvidence(b.id, on: hand.on))
        XCTAssertEqual(actions.prayerEvents().count, 1)
    }
    func testMergeFailureLeavesNoRedirectOrOtherMutation() throws {
        let a = try request(), b = try request("Destination")
        let review = try PrayerReviewWorkflows.reviewMerge(actions, source: a.id, destination: b.id)
        XCTAssertThrowsError(try PrayerReviewWorkflows.merge(failingActions(), reviewed: review, reason: "Reviewed"))
        XCTAssertEqual(try actions.canonicalPrayerUID(a.id), a.id); XCTAssertFalse(container.mainContext.hasChanges)
    }
    func testCandidatesDoNotMatchPeopleOnlyByName() throws {
        let a = try request(.init(title: "One situation", body: "Made-up need", subjectKind: "person", personName: "Robin"))
        let b = try request(.init(title: "Different situation", body: "Made-up need", subjectKind: "person", personName: "Robin"))
        XCTAssertNil(PrayerReviewWorkflows.duplicateReason(a, b))
        let linkedA = try request(.init(title: "First linked situation", body: "Made-up need", subjectKind: "person",
                                      personUID: "10000000-0000-4000-8000-000000000001", personName: "Robin"))
        let linkedB = try request(.init(title: "Second linked situation", body: "Made-up need", subjectKind: "person",
                                      personUID: "10000000-0000-4000-8000-000000000002", personName: "Robin"))
        XCTAssertNil(PrayerReviewWorkflows.duplicateReason(linkedA, linkedB))
        XCTAssertNil(PrayerReviewWorkflows.duplicateReason(a, a))
    }
    func testCandidatesMatchNormalizedTitlesWithoutMatchingRequestWords() throws {
        let a = try request("One situation")
        let same = try request("ÓNE—SITUATION!", body: "Different made-up words to review")
        XCTAssertNotNil(PrayerReviewWorkflows.duplicateReason(a, same))
        XCTAssertNotNil(PrayerReviewWorkflows.duplicateReason(same, a))
    }
    func testCandidatesRequireTheSameLinkedPersonAndRequestWords() throws {
        let uid = "10000000-0000-4000-8000-000000000001"
        let a = try request(.init(title: "One situation", body: "Made-up need", subjectKind: "person", personUID: uid, personName: "Robin"))
        let same = try request(.init(title: "Different title", body: "MADE UP NEED!", subjectKind: "person", personUID: uid, personName: "Reviewed new name"))
        let different = try request(.init(title: "Another situation", body: "A separate made-up need", subjectKind: "person", personUID: uid, personName: "Robin"))
        XCTAssertNotNil(PrayerReviewWorkflows.duplicateReason(a, same))
        XCTAssertNil(PrayerReviewWorkflows.duplicateReason(a, different))
    }
    func testDraftRoundTripHasStableIdentityAndObservedBaseWithoutApplying() throws {
        var draft = PrayerUIDraft(kind: "edit", prayerUID: "request/original", baseUID: "revision/seen", fields: ["body": "Unfinished made-up writing"])
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        let row = try XCTUnwrap(PrayerSyncedDrafts.versions(actions, id: draft.id).first)
        XCTAssertEqual(row.draft, draft); XCTAssertEqual(row.payload.sourceUID, draft.prayerUID)
        XCTAssertEqual(row.payload.observedBaseUID, "revision/seen"); XCTAssertEqual(row.payload.disposition, "pending")
        XCTAssertTrue(actions.fetch(QuestionFlag.self).isEmpty); XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertEqual(try PrayerUIDraftStore(folder: folder).read().drafts.first, draft)
    }
    func testOfflineDraftHeadsRequireCompareBeforeApplicationAndRetainBoth() throws {
        var draft = PrayerUIDraft(kind: "add", fields: ["body": "Original"])
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        var mac = draft, pad = draft
        mac.fields["body"] = "Mac unfinished words"; pad.fields["body"] = "iPad unfinished words"
        try PrayerSyncedDrafts.keep(&mac, actions: actions, folder: folder)
        try PrayerSyncedDrafts.keep(&pad, actions: actions, folder: folder)
        var applied = false
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(mac, actions: actions, disposition: "applied") { applied = true })
        XCTAssertFalse(applied)
        let heads = try PrayerSyncedDrafts.versions(actions, id: draft.id)
        XCTAssertEqual(heads.count, 2)
        let resumed = try PrayerSyncedDrafts.resolve(mac, compared: heads, actions: actions)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).count, 1)
        XCTAssertEqual(resumed.fields["body"], "Mac unfinished words")
        XCTAssertEqual(try actions.prayerVersions(PrayerWritingDraft.self, targetUID: draft.id).count, 4)
        XCTAssertTrue(actions.fetch(QuestionFlag.self).isEmpty)
    }
    func testStaleDraftComparisonRefusesNewArrival() throws {
        var draft = PrayerUIDraft(kind: "review", fields: ["words": "First"])
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        let reviewed = try PrayerSyncedDrafts.versions(actions, id: draft.id)
        draft.fields["words"] = "Later arrival"; try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        XCTAssertThrowsError(try PrayerSyncedDrafts.resolve(reviewed[0].draft, compared: reviewed, actions: actions))
    }
    func testDraftSaveFailureStillKeepsLocalRecovery() throws {
        var draft = PrayerUIDraft(kind: "update", fields: ["words": "Retain these words"])
        XCTAssertThrowsError(try PrayerSyncedDrafts.keep(&draft, actions: failingActions(), folder: folder))
        XCTAssertTrue(PrayerSyncedDrafts.hasLocalRecovery(draft, folder: folder))
        XCTAssertEqual(try PrayerUIDraftStore(folder: folder).read().drafts.first?.fields["words"], "Retain these words")
        XCTAssertTrue(try actions.prayerVersions(PrayerWritingDraft.self).isEmpty); XCTAssertFalse(container.mainContext.hasChanges)
    }
    func testDraftApplyAndSundaySaveRollbackTogether() throws {
        var draft = PrayerUIDraft(kind: "sunday", fields: ["observations": "Made-up preparation"])
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        let failing = failingActions()
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(draft, actions: failing, disposition: "applied") {
            _ = try failing.prepareSunday(.init(on: "2026-10-18", observations: "Made-up preparation"), uid: draft.id)
        })
        XCTAssertTrue(actions.fetch(Note.self).isEmpty); XCTAssertTrue(actions.fetch(SermonSession.self).isEmpty)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.payload.disposition, "pending")
        try PrayerSyncedDrafts.finish(draft, actions: actions, disposition: "applied") {
            _ = try actions.prepareSunday(.init(on: "2026-10-18", observations: "Made-up preparation"), uid: draft.id)
        }
        XCTAssertEqual(actions.fetch(Note.self).count, 1)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.payload.disposition, "applied")
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }
    func testAppliedDraftCannotSilentlyReopenOrApplyTwice() throws {
        var draft = PrayerUIDraft(kind: "review", fields: ["words": "Review words"])
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        try PrayerSyncedDrafts.finish(draft, actions: actions, disposition: "applied")
        XCTAssertThrowsError(try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder))
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(draft, actions: actions, disposition: "applied"))
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.payload.disposition, "applied")
        XCTAssertEqual(try PrayerUIDraftStore(folder: folder).read().drafts.first?.fields["words"], "Review words")
    }
    func testPlainReviewDraftIsPreservedAndEnvelopeIdentityMismatchFailsVisibly() throws {
        _ = try actions.savePrayerDraft(uid: "plain-review", .init(kind: "review", writing: "Unapplied original words", observedBaseUID: nil, sourceUID: nil), from: nil)
        let read = try XCTUnwrap(PrayerSyncedDrafts.versions(actions, id: "plain-review").first)
        XCTAssertEqual(read.draft.fields["words"], "Unapplied original words")
        XCTAssertEqual(try PrayerSyncedDrafts.payload(read.draft).writing, "Unapplied original words")
        let wrong = PrayerUIDraft(id: "different-id", kind: "review", fields: ["words": "Kept"])
        _ = try actions.savePrayerDraft(uid: "wrong-envelope", .init(kind: "review", writing: PrayerSchema.json(wrong), observedBaseUID: nil, sourceUID: nil), from: nil)
        XCTAssertThrowsError(try PrayerSyncedDrafts.versions(actions, id: "wrong-envelope"))
    }
    func testMaximumRequestDraftAndOpaqueIDHaveSafeLocalAndSyncedRecovery() throws {
        var draft = PrayerUIDraft(id: "draft/opaque-id", kind: "add")
        draft.request = .init(title: "Maximum draft", body: String(repeating: "q", count: Prayers.bodyLimit))
        var baseline = PrayerUIDraft(kind: "baseline"); baseline.request = draft.request
        draft.fields["baseline"] = try PrayerSchema.json(baseline)
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.draft.request.body.count, Prayers.bodyLimit)
        XCTAssertEqual(try PrayerUIDraftStore(folder: folder).read().drafts.first?.id, "draft/opaque-id")
        XCTAssertThrowsError(try PrayerUIDraftStore.fileID("../outside"))
        let lease = try PrayerUIDraftLease(store: .init(folder: folder), id: draft.id)
        XCTAssertThrowsError(try PrayerUIDraftLease(store: .init(folder: folder), id: draft.id))
        try withExtendedLifetime(lease) { try PrayerUIDraftStore(folder: folder).remove(draft.id, lease: lease) }
    }

    func testPermissionKeepCloseAndDiscardRetainWritingWithoutApplyingPermission() throws {
        XCTAssertFalse(PrayerReviewDraftFields.keepForClose(nil))
        XCTAssertFalse(PrayerReviewDraftFields.keepForClose { false })
        let item = try request()
        let writing = PrayerReviewDraftFields.Permission(value: .init(audience: "Chosen audience", wording: "Unfinished permitted words", on: "2026-10-12", expiresOn: nil, revoked: true), expiry: true, expiryDay: "2026-11-13", heads: ["observed-permission"], resolving: true)
        var draft = PrayerUIDraft(kind: "permission", prayerUID: item.id, baseUID: "observed-permission", fields: ["review": try PrayerSchema.json(writing)])
        let writer = PrayerDraftAutosave()
        var failure: Error?
        XCTAssertTrue(PrayerReviewDraftFields.keepForClose {
            do { try writer.keep(&draft, actions: self.actions, folder: self.folder, flush: true, changed: {}, failed: { failure = $0 }); return true }
            catch { failure = error; return false }
        })
        XCTAssertNil(failure)
        let resumed = try XCTUnwrap(PrayerSyncedDrafts.versions(actions, id: draft.id).first?.draft)
        XCTAssertEqual(try PrayerReviewDraftFields.read(PrayerReviewDraftFields.Permission.self, from: resumed), writing)
        XCTAssertEqual(try PrayerUIDraftStore(folder: folder).read().drafts.first, draft)
        XCTAssertTrue(try actions.prayerVersions(PrayerSharingPermission.self).isEmpty)
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(resumed, actions: failingActions(), disposition: "dismissed"))
        XCTAssertTrue(PrayerSyncedDrafts.hasLocalRecovery(resumed, folder: folder))
        try writer.finish(resumed, actions: actions, disposition: "dismissed")
        try PrayerUIDraftStore(folder: folder).remove(resumed.id)
        XCTAssertTrue(try PrayerUIDraftStore(folder: folder).read().drafts.isEmpty)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.payload.disposition, "dismissed")
        XCTAssertTrue(try actions.prayerVersions(PrayerSharingPermission.self).isEmpty)
    }

    func testHistoricalPromotionDraftKeepsIdentityAndWordsAcrossKeepAndDiscard() throws {
        let hand = PrayerUI.HandSnapshot(id: "hand/original", candidate: "candidate/original", day: "2026-09-01", source: "imported", entries: [.init(prayerUID: nil, title: "Frozen label")])
        let review = PrayerReviewDraftFields.Alias(hand: hand, index: 0, selected: "", promoting: true, newUID: "request/stable-promotion", heads: [], resolving: false, unlink: false)
        var draft = PrayerUIDraft(kind: "alias", fields: ["review": try PrayerSchema.json(review)])
        draft.request = .init(title: "New reviewed title", body: "Unfinished promotion words", dailyEnabled: false)
        let writer = PrayerDraftAutosave()
        try writer.keep(&draft, actions: actions, folder: folder, flush: true, changed: {}, failed: { _ in XCTFail("Unexpected failure") })
        let resumed = try XCTUnwrap(PrayerSyncedDrafts.versions(actions, id: draft.id).first?.draft)
        XCTAssertEqual(try PrayerReviewDraftFields.read(PrayerReviewDraftFields.Alias.self, from: resumed), review)
        XCTAssertEqual(resumed.request, draft.request)
        XCTAssertTrue(actions.fetch(QuestionFlag.self).isEmpty)
        try writer.finish(resumed, actions: actions, disposition: "dismissed")
        try PrayerUIDraftStore(folder: folder).remove(draft.id)
        XCTAssertTrue(actions.fetch(QuestionFlag.self).isEmpty)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertTrue(try actions.prayerVersions(PrayerHandAlias.self).isEmpty)
    }

    func testAssociationHistoryAndDraftDispositionRollBackFromFreshContext() throws {
        let item = try request(.init(title: "Association", body: "Made-up words", subjectKind: "person", personName: "Robin"))
        var draft = PrayerUIDraft(kind: "link", prayerUID: item.id, fields: ["personName": "Avery", "daily": "false"])
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        let historyBefore = actions.fetch(HistoryEvent.self).count
        let metadataBefore = try actions.prayerVersions(PrayerMetadataVersion.self).count
        let failing = failingActions()
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(draft, actions: failing, disposition: "applied") {
            try failing.setPrayerAssociation(item.id, person: .init(name: "Avery"), dailyEnabled: false, from: item.details)
        })
        let fresh = StudyActions(context: ModelContext(container))
        XCTAssertEqual(fresh.prayerDetails(item.id)?.personName, "Robin")
        XCTAssertEqual(fresh.prayerDetails(item.id)?.dailyEnabled, true)
        XCTAssertEqual(fresh.fetch(HistoryEvent.self).count, historyBefore)
        XCTAssertEqual(try fresh.prayerVersions(PrayerMetadataVersion.self).count, metadataBefore)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(fresh, id: draft.id).first?.payload.disposition, "pending")
        var saves = 0
        let saving = StudyActions(context: container.mainContext, prayerSave: { context in saves += 1; try context.save() })
        try PrayerSyncedDrafts.finish(draft, actions: saving, disposition: "applied") {
            try saving.setPrayerAssociation(item.id, person: .init(name: "Avery"), dailyEnabled: false, from: item.details)
        }
        XCTAssertEqual(saves, 1)
        let saved = StudyActions(context: ModelContext(container))
        XCTAssertEqual(saved.prayerDetails(item.id)?.personName, "Avery")
        XCTAssertEqual(saved.prayerDetails(item.id)?.dailyEnabled, false)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(saved, id: draft.id).first?.payload.disposition, "applied")
    }

    func testTerminalPasteComparisonCannotApplyDifferentWordsToExistingRowID() throws {
        let original = Prayers.Request(title: "Paste row", body: "Original made-up words")
        let row = PrayerUI.PasteRow(id: "paste-row", title: original.title, body: original.body, subjectKind: "topic")
        var draft = PrayerUIDraft(kind: "paste", fields: ["paste": original.body])
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        try PrayerSyncedDrafts.finish(draft, actions: actions, disposition: "applied") {
            try PrayerReviewWorkflows.savePaste(actions, rows: [row])
        }
        draft.fields["paste"] = "Revised words selected explicitly during comparison"
        let resumed = try PrayerSyncedDrafts.resolve(draft, compared: PrayerSyncedDrafts.versions(actions, id: draft.id), actions: actions)
        try PrayerUIDraftStore(folder: folder).save(resumed)
        var revised = row; revised.body = resumed.fields["paste"]!
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(resumed, actions: actions, disposition: "applied") {
            try PrayerReviewWorkflows.savePaste(actions, rows: [revised])
        })
        revised.saved = true
        XCTAssertThrowsError(try PrayerReviewWorkflows.savePaste(actions, rows: [revised]), "A saved marker does not bypass content comparison")
        XCTAssertEqual(actions.prayer("request/paste-row")?.details?.body, original.body)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.payload.disposition, "pending")
        XCTAssertTrue(PrayerSyncedDrafts.hasLocalRecovery(resumed, folder: folder))
        XCTAssertNoThrow(try actions.addPrayer(original, uid: "request/paste-row", requiringMatchingExisting: true))
        XCTAssertEqual(actions.fetch(QuestionFlag.self).count, 1)
    }

    func testReviewedCaptureAndPassageCreationRejectCollidingContentsAndTombstones() throws {
        let original = Prayers.Request(title: "Capture", body: "Original capture words")
        _ = try actions.addPrayer(original, uid: "request/capture", requiringMatchingExisting: true)
        var changed = original; changed.dailyEnabled = false
        XCTAssertThrowsError(try actions.addPrayer(changed, uid: "request/capture", requiringMatchingExisting: true))
        let person = Prayers.Person(name: "Robin")
        let passage = PassageRef(book: "Example", chapter: 1, verse: 1)
        _ = try actions.prayForPerson(person, title: "Passage", body: "First words", passage: passage, uid: "request/passage", requiringMatchingExisting: true)
        XCTAssertThrowsError(try actions.prayForPerson(person, title: "Passage", body: "Revised words", passage: passage, uid: "request/passage", requiringMatchingExisting: true))
        XCTAssertNoThrow(try actions.prayForPerson(person, title: "Passage", body: "First words", passage: passage, uid: "request/passage", requiringMatchingExisting: true))
        try actions.removePrayer(try XCTUnwrap(actions.prayer("request/capture")))
        XCTAssertThrowsError(try actions.addPrayer(original, uid: "request/capture", requiringMatchingExisting: true))
        XCTAssertTrue(try XCTUnwrap(actions.prayer("request/capture", includeRemoved: true)).isRemoved)
    }

    func testPasteCollisionRollsBackEarlierRowsAndRetainsExistingRequest() throws {
        let existing = PrayerUI.PasteRow(id: "existing", title: "Existing", body: "Saved words", subjectKind: "topic")
        try PrayerReviewWorkflows.savePaste(actions, rows: [existing])
        let fresh = PrayerUI.PasteRow(id: "new", title: "New", body: "New reviewed words", subjectKind: "topic")
        var revised = existing; revised.body = "Different words"
        XCTAssertThrowsError(try PrayerReviewWorkflows.savePaste(actions, rows: [fresh, revised]))
        XCTAssertNil(actions.prayer("request/new"))
        XCTAssertEqual(actions.prayer("request/existing")?.details?.body, "Saved words")
        XCTAssertFalse(container.mainContext.hasChanges)
        var missing = fresh; missing.saved = true
        XCTAssertThrowsError(try PrayerReviewWorkflows.savePaste(actions, rows: [missing]))
        XCTAssertNil(actions.prayer("request/new"))
    }

    func testOldRequestBacklinkResolvesChainedMergesForTheSamePerson() throws {
        let person = "10000000-0000-4000-8000-000000000001"
        let a = try request(.init(title: "A", body: "A words", subjectKind: "person", personUID: person, personName: "Robin"))
        let b = try request(.init(title: "B", body: "B words", subjectKind: "person", personUID: person, personName: "Robin"))
        let c = try request(.init(title: "C", body: "C words", subjectKind: "person", personUID: person, personName: "Robin"))
        try PrayerReviewWorkflows.merge(actions, reviewed: PrayerReviewWorkflows.reviewMerge(actions, source: a.id, destination: b.id), reason: "Reviewed")
        try PrayerReviewWorkflows.merge(actions, reviewed: PrayerReviewWorkflows.reviewMerge(actions, source: b.id, destination: c.id), reason: "Reviewed")
        let route = try XCTUnwrap(PrayerRoute.parse(try XCTUnwrap(PrayerTaskHandoff(personUID: person, prayerUID: a.id).sourceURL)))
        let snapshot = try actions.prayerPresentation(at: .now, preparesDay: false).presentation
        XCTAssertEqual(snapshot.resolvedRoute(route)?.requestUID, c.id)
        XCTAssertEqual(snapshot.filtered(for: route).items.map(\.id), [c.id])
        XCTAssertEqual(route.requestUID, a.id, "the existing backlink remains unchanged")
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }

    func testSearchFindsMergedDevelopmentsAndExcludesRemovedWriting() throws {
        let a = try request("Source"), b = try request("Destination"), c = try request("Unrelated")
        _ = try actions.updatePrayer(a, on: "2026-10-12", text: "Only-source-development-phrase")
        let removed = try actions.updatePrayer(a, on: "2026-10-13", text: "Removed-source-phrase")
        _ = try actions.amendPrayerUpdate(removed.uid, .init(on: "2026-10-13", text: "Removed-source-phrase", removed: true), from: nil)
        try PrayerReviewWorkflows.merge(actions, reviewed: PrayerReviewWorkflows.reviewMerge(actions, source: a.id, destination: b.id), reason: "Reviewed")
        let data = try PrayerUI.load(actions)
        var filter = PrayerUI.Filter(); filter.search = "only-source-development-phrase"
        XCTAssertEqual(data.selected([b, c], filter: filter).map(\.id), [b.id])
        filter.search = "removed-source-phrase"
        XCTAssertTrue(data.selected([b, c], filter: filter).isEmpty)
    }

    func testSustainedEditingDebouncesSyncAndFlushesLatestAtLifecycleBoundary() async throws {
        let writer = PrayerDraftAutosave()
        var draft = PrayerUIDraft(kind: "add")
        var baseline = PrayerUIDraft(id: "baseline", kind: "baseline", at: .distantPast)
        baseline.request = .init(title: "Original", body: "Original baseline words")
        var changes = 0
        for index in 0..<60 {
            draft.request = .init(title: "Sustained draft", body: "Words \(index)")
            draft.at = Date(timeIntervalSince1970: Double(index))
            draft.fields["baseline"] = try PrayerSchema.json(baseline)
            try writer.keep(&draft, actions: actions, folder: folder, flush: false, changed: { changes += 1 }, failed: { _ in XCTFail("Unexpected sync failure") })
            try await Task.sleep(nanoseconds: 12_000_000)
        }
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(try PrayerUIDraftStore(folder: folder).read().drafts.first?.request.body, "Words 59")
        XCTAssertTrue(try actions.prayerVersions(PrayerWritingDraft.self).isEmpty)
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.draft.request.body, "Words 59")
        draft.at = .now
        draft.fields["baseline"] = try PrayerSchema.json(baseline)
        try writer.keep(&draft, actions: actions, folder: folder, flush: true, changed: { changes += 1 }, failed: { _ in XCTFail("Unexpected sync failure") })
        XCTAssertEqual(changes, 1, "timestamp-only changes do not append versions")
        draft.request.body = "Latest background-flushed words"
        try writer.keep(&draft, actions: actions, folder: folder, flush: false, changed: { changes += 1 }, failed: { _ in XCTFail("Unexpected sync failure") })
        try writer.keep(&draft, actions: actions, folder: folder, flush: true, changed: { changes += 1 }, failed: { _ in XCTFail("Unexpected sync failure") })
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(try actions.prayerVersions(PrayerWritingDraft.self, targetUID: draft.id).count, 2)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.draft.request.body, draft.request.body)
    }

    func testDraftDecisionCancelsQueuedSyncAndCannotReopenDuringDismissal() async throws {
        let writer = PrayerDraftAutosave(delay: 100_000_000)
        var draft = PrayerUIDraft(kind: "review", fields: ["words": "Kept words"])
        try writer.keep(&draft, actions: actions, folder: folder, flush: false, changed: {}, failed: { _ in XCTFail("Unexpected failure") })
        try writer.finish(draft, actions: actions, disposition: "dismissed")
        try PrayerUIDraftStore(folder: folder).remove(draft.id)
        try writer.keep(&draft, actions: actions, folder: folder, flush: true, changed: { XCTFail("A dismissed editor cannot write") }, failed: { _ in XCTFail("Unexpected failure") })
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertTrue(try PrayerUIDraftStore(folder: folder).read().drafts.isEmpty)
        XCTAssertEqual(try actions.prayerVersions(PrayerWritingDraft.self, targetUID: draft.id).count, 1)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.payload.disposition, "dismissed")
    }

    func testDraftVersionReadIsTargetedAndIgnoresUnrelatedInvalidWriting() throws {
        var draft = PrayerUIDraft(kind: "review", fields: ["words": "Valid review"])
        let unrelated = PrayerWritingDraft(uid: "bad-version", targetUID: "unrelated-draft", baseUID: nil, payloadJSON: "not json", at: .now)
        container.mainContext.insert(unrelated); try container.mainContext.save()
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.draft.fields["words"], "Valid review")
        XCTAssertThrowsError(try PrayerSyncedDrafts.versions(actions))
    }

}
