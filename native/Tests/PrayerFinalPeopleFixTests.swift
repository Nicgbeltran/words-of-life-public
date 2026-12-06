import SwiftData
import SwiftUI
import XCTest

@MainActor
final class PrayerFinalPeopleFixTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var actions: StudyActions!
    var folder: URL!
    let robin = "00000000-0000-4000-8000-000000000001"
    let aster = "00000000-0000-4000-8000-000000000002"
    let other = "00000000-0000-4000-8000-000000000003"
    let ref = PassageRef(book: "Example", chapter: 1, verse: 1)

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        actions = StudyActions(context: container.mainContext)
        folder = FileManager.default.temporaryDirectory.appending(path: "people-fix-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func model() throws -> AppModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "people-fix-" + UUID().uuidString))
        let pulse = StudyPulse(defaults: defaults)
        return AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                        reference: ReferenceData(folder: folder), vault: VaultData(folder: folder), openLibrary: OpenLibrary(folder: folder),
                        sermons: Sermons(folder: folder), classicBooks: Books(folder: folder), syntax: SyntaxData(folder: folder),
                        meaning: Meaning(folder: folder, store: folder), pulse: pulse)
    }
    private func request(_ uid: String, recipient: String, requester: String) throws -> PrayerItem {
        var input = Prayers.Request(title: "Synthetic " + uid, body: "Made-up words")
        input.subjectKind = "person"; input.personUID = recipient; input.personName = "Made-up recipient"
        input.requestedByUID = requester; input.requestedByName = "Made-up requester"
        _ = try actions.addPrayer(input, uid: uid)
        return try XCTUnwrap(actions.prayer(uid))
    }
    private func reading() throws -> PrayerSchema.SharedReading {
        .init(agreementUID: "made-up-agreement", personUIDs: [robin],
              passage: try StudyActions.validatedPrayerPassage(ref, library: library), writing: "Original synthetic writing", nextMeetingURL: nil)
    }
    private func responseDraft(_ purpose: QuestionPurpose = .prayer) throws -> PrayerUIDraft {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 2, startOffset: 2, endOffset: 7)
        let response = PrayerPeopleWritingDrafts.Response(anchor: anchor, purpose: purpose, words: "Synthetic response\nSecond line")
        return PrayerUIDraft(kind: "study-response", fields: ["review": try PrayerSchema.json(response), "words": response.words])
    }
    private func sharedDraft(_ saved: SharedReadingSnapshot) throws -> PrayerUIDraft {
        let original = PrayerPeopleWritingDrafts.SharedInput(agreement: saved.value.agreementUID,
            participants: saved.value.personUIDs.joined(separator: "\n"), reference: saved.value.passage.reference.formatted,
            writing: saved.value.writing, meeting: saved.value.nextMeetingURL ?? "", removed: saved.value.removed)
        var input = original; input.writing = "Unfinished synthetic study questions"; input.meeting = "tasktracker://task/synthetic-meeting"
        let review = PrayerPeopleWritingDrafts.SharedReview(input: input, original: original, observed: saved.heads, baseUID: saved.id, versions: [saved])
        return PrayerUIDraft(kind: "shared-reading", prayerUID: input.agreement, baseUID: saved.id,
                             fields: ["review": try PrayerSchema.json(review), "words": input.writing])
    }

    func testBothWritingRecoveryRetriesReadLatestWordsOnlyAfterAcquiringLease() throws {
        _ = try actions.saveSharedReading(reading(), library: library, from: nil)
        let shared = try sharedDraft(XCTUnwrap(actions.sharedReadingSnapshots().first))
        let store = PrayerUIDraftStore(folder: folder)
        for stale in [try responseDraft(), shared] {
            try store.save(stale)
            let file = store.folder.appending(path: try PrayerUIDraftStore.fileID(stale.id) + ".json")
            let bytes = try Data(contentsOf: file)
            var owner: PrayerUIDraftLease? = try PrayerUIDraftLease(store: store, id: stale.id)
            try withExtendedLifetime(owner) {
                XCTAssertThrowsError(try PrayerPeopleWritingDrafts.recover(stale, store: store))
                XCTAssertEqual(try Data(contentsOf: file), bytes, "Failed Resume/Close must keep the first editor's writing")
            }
            var latest = stale
            if stale.kind == "study-response" {
                var review = try PrayerPeopleWritingDrafts.response(stale)
                review.words = "Latest response kept by the first window"
                latest.fields["review"] = try PrayerSchema.json(review); latest.fields["words"] = review.words
            } else {
                var review = try PrayerPeopleWritingDrafts.sharedReview(stale)
                review.input.writing = "Latest shared writing kept by the first window"
                latest.fields["review"] = try PrayerSchema.json(review); latest.fields["words"] = review.input.writing
            }
            latest.syncedHeadUID = "latest-synthetic-head"
            try store.save(latest)
            let latestBytes = try Data(contentsOf: file)
            owner = nil
            let retry = try PrayerPeopleWritingDrafts.recover(stale, store: store)
            XCTAssertEqual(retry.draft, latest, "Retry must not overwrite newer recovery with its old Resume snapshot")
            try withExtendedLifetime(retry) {
                XCTAssertThrowsError(try PrayerUIDraftLease(store: store, id: stale.id))
                XCTAssertEqual(try Data(contentsOf: file), latestBytes)
            }
        }
        XCTAssertTrue(try actions.prayerRead(Note.self).isEmpty)
        XCTAssertTrue(try actions.prayerRead(PrayerWritingDraft.self).isEmpty)
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
        XCTAssertEqual(try actions.sharedReadingSnapshots().count, 1)
    }

    func testBothWritingRecoveriesKeepUnreadableFilesAndReleaseLeaseForRetry() throws {
        _ = try actions.saveSharedReading(reading(), library: library, from: nil)
        let shared = try sharedDraft(XCTUnwrap(actions.sharedReadingSnapshots().first))
        let store = PrayerUIDraftStore(folder: folder)
        for draft in [try responseDraft(), shared] {
            try store.save(draft)
            let file = store.folder.appending(path: try PrayerUIDraftStore.fileID(draft.id) + ".json")
            for bytes in [Data("Unreadable synthetic recovery".utf8), try JSONEncoder().encode(PrayerUIDraft(id: draft.id, kind: draft.kind))] {
                try bytes.write(to: file)
                XCTAssertThrowsError(try PrayerPeopleWritingDrafts.recover(draft, store: store))
                XCTAssertEqual(try Data(contentsOf: file), bytes)
                XCTAssertNoThrow(try PrayerUIDraftLease(store: store, id: draft.id), "Failed decoding must release the lease")
            }
            try store.save(draft)
            let retry = try PrayerPeopleWritingDrafts.recover(draft, store: store)
            XCTAssertEqual(retry.draft, draft)
        }
    }

    func testWritingRecoveryCanResumeSyncedOnlyDraftWithoutCreatingLocalWriting() throws {
        let draft = try responseDraft(), store = PrayerUIDraftStore(folder: folder)
        let opened = try PrayerPeopleWritingDrafts.recover(draft, store: store)
        XCTAssertEqual(opened.draft, draft)
        XCTAssertTrue(try store.read().drafts.isEmpty, "Acquiring recovery is not a save")
        try withExtendedLifetime(opened) { XCTAssertThrowsError(try PrayerUIDraftLease(store: store, id: draft.id)) }
    }

    func testPassagelessSharedReadingRouteSelectsContentEvenFromAnotherDestination() throws {
        let model = try model()
        model.column = .detail; model.showingPrayer = true; model.showingToday = true
        let route = SharedReadingRoute(agreementUID: "new-synthetic-agreement", personUIDs: [robin], passage: nil)
        XCTAssertTrue(model.openSystemURL(try XCTUnwrap(route.url)))
        XCTAssertEqual(model.column, .content)
        XCTAssertTrue(model.showingSharedReading); XCTAssertEqual(model.sharedReadingRoute, route)
        XCTAssertNil(model.sharedReadingPassage); XCTAssertFalse(model.showingPrayer); XCTAssertFalse(model.showingToday)
        XCTAssertTrue(try actions.prayerRead(PrayerSharedReading.self).isEmpty)
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
    }

    func testMergedBoundaryPanelIncludesTransitiveOriginalScopesAndBothPersonRoles() throws {
        let a = try request("original", recipient: aster, requester: robin)
        let b = try request("middle", recipient: other, requester: other)
        let c = try request("destination", recipient: other, requester: other)
        let target = PrayerBoundaryTarget.make(prayerUID: a.id)
        let first = try actions.saveReviewedPrayerBoundary(targetUID: target,
            value: .init(statement: "Original scoped statement", on: "2026-10-13", kinds: ["sharing"]), observed: [], baseUID: nil)
        for person in [aster, robin] {
            _ = try actions.saveReviewedPrayerBoundary(targetUID: PrayerBoundaryTarget.make(prayerUID: nil),
                value: .init(personUID: person, statement: "Person statement", on: "2026-10-12", expiresOn: "2026-10-12", kinds: ["contact"]),
                observed: [], baseUID: nil)
        }
        let unrelated = try actions.saveReviewedPrayerBoundary(targetUID: PrayerBoundaryTarget.make(prayerUID: "middle"),
            value: .init(statement: "Middle statement", on: "2026-10-13", kinds: ["sharing"]), observed: [], baseUID: nil)
        _ = try actions.mergePrayers(sourceUID: a.id, destinationUID: b.id, reviewedManifest: actions.prayerMergeManifest(a.id), reason: "Reviewed synthetic merge")
        _ = try actions.mergePrayers(sourceUID: b.id, destinationUID: c.id, reviewedManifest: actions.prayerMergeManifest(b.id), reason: "Reviewed synthetic merge")
        let shown = try actions.editablePrayerBoundaries(prayerUID: c.id)
        XCTAssertEqual(shown.count, 4)
        XCTAssertEqual(Set(shown.compactMap(\.prayerUID)), [a.id, b.id])
        XCTAssertEqual(Set(shown.compactMap(\.value.personUID)), [aster, robin], "Expired statements remain amendable")
        let original = try XCTUnwrap(shown.first { $0.id == first.uid })
        var changed = original.value; changed.statement = "Amended original statement"
        let amended = try actions.saveReviewedPrayerBoundary(targetUID: original.targetUID, value: changed, observed: [original.id], baseUID: original.id, parentUID: c.id)
        XCTAssertEqual(amended.targetUID, target)
        changed.removed = true
        _ = try actions.saveReviewedPrayerBoundary(targetUID: original.targetUID, value: changed, observed: [amended.uid], baseUID: amended.uid, parentUID: c.id)
        XCTAssertEqual(try actions.prayerVersions(PrayerDisclosureBoundary.self, targetUID: target).count, 3)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: c.id, kind: "sharing", on: "2026-10-13").map(\.id), [unrelated.uid])
        XCTAssertTrue(try actions.editablePrayerBoundaries(prayerUID: c.id).contains { $0.targetUID == target && $0.value.removed })
    }

    func testMergedBoundaryPanelKeepsConflictingAssociationIdentitiesAndFailsClosedOnReadError() throws {
        let item = try request("request", recipient: aster, requester: robin)
        let duplicate = PrayerDetails(uid: item.id)
        var input = Prayers.request(for: item); input.personUID = other
        actions.applyPrayer(input, to: duplicate, at: .now); actions.context.insert(duplicate); try actions.context.save()
        let statement = try actions.setPrayerBoundary(uid: PrayerBoundaryTarget.make(prayerUID: nil),
            .init(personUID: other, statement: "Conflicting identity statement", on: "2026-10-13", kinds: ["sharing"]), from: nil)
        XCTAssertTrue(try actions.editablePrayerBoundaries(prayerUID: item.id).contains { $0.id == statement.uid })
        actions.prayerFetchCheck = { throw StudyActions.Problem.message("Synthetic read failure") }
        XCTAssertThrowsError(try actions.editablePrayerBoundaries(prayerUID: item.id))
    }

    func testStudyResponseRecoveryKeepsExactAnchorPurposeWordsLocallyAndOnAnotherContext() throws {
        for purpose in [QuestionPurpose.prayer, .action] {
            var draft = try responseDraft(purpose), autosave = PrayerDraftAutosave(delay: 60_000_000_000)
            let expected = try PrayerPeopleWritingDrafts.response(draft)
            try autosave.keep(&draft, actions: actions, folder: folder, flush: false, changed: {}, failed: { XCTFail($0.localizedDescription) })
            XCTAssertEqual(try PrayerUIDraftStore(folder: folder).read().drafts.first { $0.id == draft.id }, draft)
            XCTAssertTrue(try PrayerSyncedDrafts.versions(actions, id: draft.id).isEmpty, "Local recovery is immediate before the debounce")
            try autosave.keep(&draft, actions: actions, folder: folder, flush: true, changed: {}, failed: { XCTFail($0.localizedDescription) })
            let remote = StudyActions(context: ModelContext(container))
            let resumed = try XCTUnwrap(PrayerSyncedDrafts.versions(remote, id: draft.id).first?.draft)
            XCTAssertEqual(try PrayerPeopleWritingDrafts.response(resumed), expected)
            XCTAssertEqual(try PrayerSyncedDrafts.versions(remote, id: draft.id).first?.payload.kind, "review")
        }
        XCTAssertTrue(try actions.prayerRead(Note.self).isEmpty)
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
    }

    func testResponseApplyAndDraftDecisionRollBackTogetherAndTerminalAutosaveCannotRevive() throws {
        var draft = try responseDraft(), autosave = PrayerDraftAutosave()
        try autosave.keep(&draft, actions: actions, folder: folder, flush: true, changed: {}, failed: { XCTFail($0.localizedDescription) })
        actions.prayerSave = { _ in throw StudyActions.Problem.message("Synthetic failed save") }
        XCTAssertThrowsError(try autosave.finish(draft, actions: actions, disposition: "applied") { _ = try actions.applyStudyResponseDraft(draft, library: library) })
        XCTAssertFalse(actions.context.hasChanges); XCTAssertTrue(try actions.prayerRead(Note.self).isEmpty)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.payload.disposition, "pending")
        XCTAssertTrue(PrayerSyncedDrafts.hasLocalRecovery(draft, folder: folder))
        actions.prayerSave = nil
        try autosave.finish(draft, actions: actions, disposition: "applied") { _ = try actions.applyStudyResponseDraft(draft, library: library) }
        let note = try XCTUnwrap(actions.note("study-response/" + draft.id))
        XCTAssertEqual(note.anchor, try PrayerPeopleWritingDrafts.response(draft).anchor)
        XCTAssertEqual(actions.current(note)?.body, "Prayer: Synthetic response\nPrayer: Second line")
        let count = try actions.prayerVersions(PrayerWritingDraft.self, targetUID: draft.id).count
        try autosave.keep(&draft, actions: actions, folder: folder, flush: true, changed: {}, failed: { XCTFail($0.localizedDescription) })
        XCTAssertEqual(try actions.prayerVersions(PrayerWritingDraft.self, targetUID: draft.id).count, count)
        XCTAssertEqual(try actions.prayerRead(Note.self).count, 1)
        XCTAssertEqual(try actions.prayerRead(NoteRevision.self).count, 1)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.payload.disposition, "applied")
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
    }

    func testResponseRejectsChangedOriginalSourceAndConflictingDraftHeadsWithoutApplyingWords() throws {
        var draft = try responseDraft()
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        try library.replace(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.replacingOccurrences(of: "First", with: "Changed").utf8))))
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(draft, actions: actions, disposition: "applied") { _ = try actions.applyStudyResponseDraft(draft, library: library) })
        XCTAssertTrue(try actions.prayerRead(Note.self).isEmpty)
        try library.replace(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        var branch = draft; branch.fields["words"] = "Different synthetic writing"
        _ = try actions.savePrayerDraft(uid: draft.id, PrayerSyncedDrafts.payload(branch), from: draft.syncedHeadUID)
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(draft, actions: actions, disposition: "applied") { _ = try actions.applyStudyResponseDraft(draft, library: library) })
        XCTAssertTrue(try actions.prayerRead(Note.self).isEmpty)
        XCTAssertTrue(PrayerSyncedDrafts.hasLocalRecovery(draft, folder: folder))
    }

    func testSharedReadingRecoveryKeepsUnfinishedFieldsAndOriginalReviewedBaseInsteadOfAdoptingNewSave() throws {
        var value = try reading()
        _ = try actions.saveSharedReading(value, library: library, from: nil)
        let saved = try XCTUnwrap(actions.sharedReadingSnapshots().first)
        var draft = try sharedDraft(saved)
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        let remote = StudyActions(context: ModelContext(container))
        let resumed = try XCTUnwrap(PrayerSyncedDrafts.versions(remote, id: draft.id).first?.draft)
        let review = try PrayerPeopleWritingDrafts.sharedReview(resumed)
        XCTAssertEqual(review, try PrayerPeopleWritingDrafts.sharedReview(draft))
        XCTAssertEqual(review.input.meeting, "tasktracker://task/synthetic-meeting")
        XCTAssertEqual(review.baseUID, saved.id); XCTAssertEqual(review.observed, [saved.id])
        value.writing = "New saved study writing"
        _ = try actions.saveSharedReading(value, library: library, from: saved.id)
        value.writing = review.input.writing
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(resumed, actions: actions, disposition: "applied") {
            _ = try actions.saveReviewedSharedReading(value, library: library, baseUID: review.baseUID, observed: review.observed)
        })
        XCTAssertEqual(try actions.sharedReadingSnapshots().first?.value.writing, "New saved study writing")
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.payload.disposition, "pending")
    }

    func testSharedReadingDraftApplicationRollsBackAndSucceedsInOneSave() throws {
        let value = try reading()
        _ = try actions.saveSharedReading(value, library: library, from: nil)
        let saved = try XCTUnwrap(actions.sharedReadingSnapshots().first)
        var draft = try sharedDraft(saved); try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        let review = try PrayerPeopleWritingDrafts.sharedReview(draft)
        var changed = value; changed.writing = review.input.writing
        actions.prayerSave = { _ in throw StudyActions.Problem.message("Synthetic failed save") }
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(draft, actions: actions, disposition: "applied") {
            _ = try actions.saveReviewedSharedReading(changed, library: library, baseUID: review.baseUID, observed: review.observed)
        })
        XCTAssertEqual(try actions.sharedReadingSnapshots().first?.value, value)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.payload.disposition, "pending")
        actions.prayerSave = nil
        try PrayerSyncedDrafts.finish(draft, actions: actions, disposition: "applied") {
            _ = try actions.saveReviewedSharedReading(changed, library: library, baseUID: review.baseUID, observed: review.observed)
        }
        XCTAssertEqual(try actions.sharedReadingSnapshots().first?.value, changed)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.payload.disposition, "applied")
    }

    func testSharedSourceRefreshRequiresExactApprovalRegardlessOfReferenceSpelling() throws {
        var value = try reading(); let original = value
        let first = try actions.saveReviewedSharedReading(value, library: library, baseUID: nil, observed: [])
        try library.replace(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.replacingOccurrences(of: "First", with: "Changed").utf8))))
        for spelling in ["Example 1:1", " Example 1:1 ", "Exa 1:1"] {
            guard case .passage(let parsed) = References.parse(spelling, books: [("Example", 1)]) else { return XCTFail("Synthetic reference did not parse") }
            value.passage = try StudyActions.validatedPrayerPassage(parsed, library: library)
            XCTAssertThrowsError(try actions.saveReviewedSharedReading(value, library: library, baseUID: first.uid, observed: [first.uid]), spelling)
        }
        let second = try actions.saveReviewedSharedReading(value, library: library, baseUID: first.uid, observed: [first.uid], approvedPassage: value.passage)
        XCTAssertEqual(second.baseUID, first.uid)
        XCTAssertEqual(try actions.prayerVersions(PrayerSharedReading.self).count, 2)
        XCTAssertEqual(try PrayerSchema.decode(PrayerSchema.SharedReading.self, first.payloadJSON), original)
        XCTAssertEqual(try actions.sharedReadingSnapshots().first?.value, value)
    }

    func testSharedSourceApprovalExpiresOnAnotherSourceRefreshOrNewStudyHead() throws {
        var value = try reading()
        let first = try actions.saveSharedReading(value, library: library, from: nil)
        try library.replace(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.replacingOccurrences(of: "First", with: "Changed").utf8))))
        value.passage = try StudyActions.validatedPrayerPassage(ref, library: library)
        let approved = value.passage
        try library.replace(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.replacingOccurrences(of: "First", with: "Again").utf8))))
        XCTAssertThrowsError(try actions.saveReviewedSharedReading(value, library: library, baseUID: first.uid, observed: [first.uid], approvedPassage: approved))
        value.passage = try StudyActions.validatedPrayerPassage(ref, library: library)
        XCTAssertThrowsError(try actions.saveReviewedSharedReading(value, library: library, baseUID: first.uid, observed: [first.uid], approvedPassage: approved))
        _ = try actions.saveReviewedSharedReading(value, library: library, baseUID: first.uid, observed: [first.uid], approvedPassage: value.passage)
        XCTAssertThrowsError(try actions.saveReviewedSharedReading(value, library: library, baseUID: first.uid, observed: [first.uid], approvedPassage: value.passage))
    }

    func testChangedSharedSourceLinkStillPresentsReviewWithoutWritingOrPrayerEvidence() throws {
        let value = try reading(); _ = try actions.saveSharedReading(value, library: library, from: nil)
        try library.replace(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.replacingOccurrences(of: "First", with: "Changed").utf8))))
        let model = try model(); model.column = .detail
        let route = SharedReadingRoute(agreementUID: value.agreementUID, personUIDs: [robin], passage: nil)
        XCTAssertTrue(model.openSystemURL(try XCTUnwrap(route.url)))
        XCTAssertTrue(model.showingSharedReading); XCTAssertEqual(model.column, .content)
        XCTAssertEqual(try actions.sharedReadingSnapshots().first?.value, value)
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
    }
}
