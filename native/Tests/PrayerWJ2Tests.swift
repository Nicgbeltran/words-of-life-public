import SwiftData
import XCTest

@MainActor
final class PrayerWJ2Tests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var actions: StudyActions!
    let robin = "00000000-0000-4000-8000-000000000001"
    let aster = "00000000-0000-4000-8000-000000000002"
    let day = "2026-10-13"
    let ref = PassageRef(book: "Example", chapter: 1, verse: 1)

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        actions = StudyActions(context: container.mainContext)
    }
    func request(_ uid: String = "made-up-request") throws -> PrayerItem {
        var r = Prayers.Request(title: "Robin asked for Aster", body: "Only made-up writing")
        r.subjectKind = "person"; r.personUID = aster; r.personName = "Aster"
        r.requestedByUID = robin; r.requestedByName = "Robin"; r.topicName = "Courage"
        let flag = try actions.addPrayer(r, uid: uid)
        return try XCTUnwrap(actions.prayer(flag.uid))
    }
    func reading() throws -> PrayerSchema.SharedReading {
        .init(agreementUID: "opaque-agreement", personUIDs: [robin, aster],
              passage: try StudyActions.validatedPrayerPassage(ref, library: library), writing: "Private made-up study questions",
              nextMeetingURL: "tasktracker://person/" + robin)
    }

    func testReaderCaptureSupportsSomeoneMyselfAndTopicWithoutAppendingScripture() throws {
        for subject in ["person", "self", "topic"] {
            var r = Prayers.Request(title: "Synthetic " + subject, body: "Request words only")
            r.subjectKind = subject; r.personUID = aster; r.personName = "Aster"
            r.requestedByUID = robin; r.requestedByName = "Robin"; r.topicName = "Courage"
            let flag = try actions.capturePrayer(r, passage: ref, library: library, uid: subject)
            let details = try XCTUnwrap(actions.prayerDetails(flag.uid))
            XCTAssertEqual(details.subjectKind, subject); XCTAssertEqual(details.body, "Request words only")
            XCTAssertEqual(details.personUID, subject == "person" ? aster : nil)
            XCTAssertEqual(details.requestedByUID, robin); XCTAssertEqual(details.topicName, "Courage")
            XCTAssertEqual(try actions.prayerPassageAttachments(flag.uid).map(\.passage.reference), [ref])
        }
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
        XCTAssertTrue(try actions.prayerRead(PrayerHand.self).isEmpty)
    }

    func testCaptureValidatesReferenceBeforeCreatingAnythingAndRollsBackItsWholeSave() throws {
        let value = Prayers.Request(title: "Made-up", body: "Made-up words")
        XCTAssertThrowsError(try actions.capturePrayer(value, passage: .init(book: "Example", chapter: 1, verse: 999), library: library))
        XCTAssertThrowsError(try actions.capturePrayer(value, passage: .init(book: "Example", chapter: 1, verse: 1, endChapter: 2), library: library))
        XCTAssertTrue(try actions.prayerRead(QuestionFlag.self).isEmpty)
        var saves = 0
        actions.prayerSave = { _ in saves += 1; throw StudyActions.Problem.message("Synthetic failed save") }
        XCTAssertThrowsError(try actions.capturePrayer(value, passage: ref, library: library, uid: "retry"))
        XCTAssertEqual(saves, 1); XCTAssertFalse(actions.context.hasChanges)
        XCTAssertTrue(try actions.prayerRead(PrayerDetails.self).isEmpty)
        XCTAssertTrue(try actions.prayerRead(PrayerPassageAttachment.self).isEmpty)
        actions.prayerSave = nil
        _ = try actions.capturePrayer(value, passage: ref, library: library, uid: "retry")
        XCTAssertThrowsError(try actions.capturePrayer(value, passage: ref, library: library, uid: "retry"))
        XCTAssertEqual(try actions.prayerRead(PrayerPassageAttachment.self).count, 1)
    }

    func testRoleEditPreservesUnrelatedMetadataAndRefusesStaleRoleReplacement() throws {
        let item = try request(), base = Prayers.Roles(Prayers.request(for: item))
        var independent = Prayers.request(for: item); independent.dailyEnabled = false; independent.category = "church"
        try actions.setPrayerDetails(try XCTUnwrap(item.flag), independent)
        var edited = base; edited.requestedByName = "Robin renamed"; edited.subjectKind = "self"
        try actions.setPrayerRoles(item.id, roles: edited, from: base)
        let current = try XCTUnwrap(actions.prayerDetails(item.id))
        XCTAssertEqual(current.requestedByUID, robin); XCTAssertEqual(current.requestedByName, "Robin renamed")
        XCTAssertNil(current.personUID); XCTAssertEqual(current.category, "church"); XCTAssertFalse(current.dailyEnabled)
        XCTAssertEqual(current.body, item.details?.body)
        XCTAssertThrowsError(try actions.setPrayerRoles(item.id, roles: base, from: base))
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
    }

    func testNoteRoleCaptureDoesNotEnrollOrAnswerAndFailedSaveLeavesNoCompanion() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let note = try actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: "Prayer: Made-up patience")
        let item = try XCTUnwrap(actions.prayers(of: note).first)
        var r = Prayers.request(for: item); r.subjectKind = "self"; r.requestedByName = "Robin"
        actions.prayerSave = { _ in throw StudyActions.Problem.message("Synthetic failure") }
        XCTAssertThrowsError(try actions.setPrayerRoles(item.id, roles: .init(r), from: nil))
        XCTAssertNil(actions.prayerDetails(item.id)); XCTAssertNil(actions.questionFlag(item.id))
        actions.prayerSave = nil
        try actions.setPrayerRoles(item.id, roles: .init(r), from: nil)
        XCTAssertFalse(try XCTUnwrap(actions.prayerDetails(item.id)).dailyEnabled)
        XCTAssertFalse(try XCTUnwrap(actions.prayer(item.id)).isAnswered)
    }

    func testNotePassageAttachmentMakesStableParentWithoutEnrollmentOrEvidence() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let note = try actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: "Prayer: Made-up patience")
        let item = try XCTUnwrap(actions.prayers(of: note).first)
        let passage = try StudyActions.validatedPrayerPassage(ref, library: library)
        _ = try actions.attachStructuredPrayerPassage(item.id, passage, library: library)
        XCTAssertNotNil(actions.questionFlag(item.id)); XCTAssertFalse(try XCTUnwrap(actions.prayerDetails(item.id)).dailyEnabled)
        XCTAssertEqual(try actions.prayerPassageAttachments(item.id).map(\.passage), [passage])
        _ = try actions.edit(note, from: actions.current(note), body: "Prayer: Different made-up source words")
        XCTAssertTrue(try XCTUnwrap(actions.prayer(item.id)).sourceChanged)
        XCTAssertEqual(try actions.prayerPassageAttachments(item.id).map(\.passage), [passage])
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
    }

    func testRequesterAndRecipientAreBothReusableIdentityChoicesWithoutNameMerging() throws {
        let item = try request()
        let people = actions.prayerPeople()
        XCTAssertEqual(Set(people.compactMap(\.uid)), [robin, aster])
        XCTAssertEqual(people.first { $0.uid == robin }?.name, "Robin")
        XCTAssertEqual(people.first { $0.uid == aster }?.name, "Aster")
        XCTAssertEqual(actions.prayerPersonNames()[robin], "Robin")
        try actions.namePrayerPerson(robin, name: "Robin renamed")
        XCTAssertEqual(actions.prayerDetails(item.id)?.requestedByName, "Robin renamed")
        XCTAssertEqual(actions.prayerDetails(item.id)?.personUID, aster)
        XCTAssertEqual(actions.prayerDetails(item.id)?.personName, "Aster")
    }

    func testRoleConflictNeedsExplicitReviewAndKeepsOldMetadata() throws {
        let item = try request(), rows = try actions.prayerRead(PrayerDetails.self)
        let duplicate = PrayerDetails(uid: item.id)
        var changed = Prayers.request(for: item); changed.requestedByName = "Other requester"
        actions.applyPrayer(changed, to: duplicate, at: .now)
        actions.context.insert(duplicate); try actions.context.save()
        XCTAssertEqual(rows.count, 1)
        let base = Prayers.Roles(Prayers.request(for: try XCTUnwrap(actions.prayer(item.id))))
        let alternatives = try actions.prayerRoleAlternatives(item.id)
        XCTAssertEqual(alternatives.count, 2)
        XCTAssertThrowsError(try actions.setPrayerRoles(item.id, roles: base, from: base))
        try actions.setPrayerRoles(item.id, roles: base, from: base, resolving: alternatives)
        XCTAssertEqual(try actions.prayerRoleAlternatives(item.id).count, 1)
        let history = try actions.prayerVersions(PrayerMetadataVersion.self, targetUID: item.id)
        XCTAssertTrue(history.contains { $0.payloadJSON.contains("Other requester") })
    }

    func testBoundaryScopesRespectBothRolesDatesAndContactKinds() throws {
        let item = try request()
        _ = try actions.setPrayerBoundary(uid: "recipient-text-boundary", .init(personUID: aster.uppercased(), statement: "No text discussion", on: day, expiresOn: day, kinds: ["text-discussion"]), from: nil)
        _ = try actions.setPrayerBoundary(uid: item.id, .init(statement: "No redistribution", on: "2026-10-14", kinds: ["sharing"]), from: nil)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "text-discussion", on: day).count, 1)
        XCTAssertTrue(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "text-discussion", on: "2026-10-14").isEmpty)
        XCTAssertTrue(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "sharing", on: day).isEmpty)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "sharing", on: "2026-10-14").count, 1)
        XCTAssertTrue(try actions.activePrayerBoundaries(personUIDs: [robin], kind: "text-discussion", on: day).isEmpty)
        _ = try actions.setPrayerBoundary(uid: "recipient-boundary", .init(personUID: aster, statement: "No contact", on: day, kinds: ["contact"]), from: nil)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "invitation", on: day).count, 1)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "text-discussion", on: day).count, 2)
        _ = try actions.setPrayerBoundary(uid: "requester-sharing-boundary", .init(personUID: robin, statement: "Do not redistribute my request", on: day, kinds: ["sharing", "contact"]), from: nil)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "sharing", on: day).count, 1)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "contact", on: day).count, 1, "Recipient contact does not contact the requester")
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, personUIDs: [robin], kind: "contact", on: day).count, 1, "An explicit contact target keeps its own boundaries")
    }

    func testOverrideNamesExactReviewedVersionsAndAChangedStatementRefuses() throws {
        let item = try request()
        var value = PrayerSchema.Boundary(statement: "Do not share", on: day, kinds: ["sharing"])
        let first = try actions.setPrayerBoundary(uid: item.id, value, from: nil)
        XCTAssertThrowsError(try actions.checkPrayerBoundaries(prayerUID: item.id, kind: "sharing", on: day))
        try actions.checkPrayerBoundaries(prayerUID: item.id, kind: "sharing", on: day, overriding: [first.uid])
        value.statement = "A changed selected statement"
        _ = try actions.setPrayerBoundary(uid: item.id, value, from: first.uid)
        XCTAssertThrowsError(try actions.checkPrayerBoundaries(prayerUID: item.id, kind: "sharing", on: day, overriding: [first.uid]))
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
    }

    func testConflictingBoundaryRemovalDoesNotPermitSharingUntilReviewedResolution() throws {
        let item = try request()
        var value = PrayerSchema.Boundary(statement: "Keep private", on: day, kinds: ["sharing"])
        let initial = try actions.setPrayerBoundary(uid: item.id, value, from: nil)
        let live = try actions.setPrayerBoundary(uid: item.id, value, from: initial.uid)
        value.removed = true
        let removed = try actions.setPrayerBoundary(uid: item.id, value, from: initial.uid)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "sharing", on: day).count, 1)
        XCTAssertThrowsError(try actions.saveReviewedPrayerBoundary(targetUID: item.id, value: value, observed: [live.uid], baseUID: live.uid, resolving: true))
        _ = try actions.saveReviewedPrayerBoundary(targetUID: item.id, value: value, observed: [live.uid, removed.uid], baseUID: live.uid, resolving: true)
        XCTAssertTrue(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "sharing", on: day).isEmpty)
        XCTAssertEqual(try actions.prayerVersions(PrayerDisclosureBoundary.self).count, 4)
    }

    func testBoundaryExpiryAndReadFailureFailClosed() throws {
        let item = try request()
        XCTAssertThrowsError(try actions.saveReviewedPrayerBoundary(targetUID: item.id, value: .init(statement: "Selected words", on: day, expiresOn: "2026-10-12", kinds: ["sharing"]), observed: [], baseUID: nil))
        actions.prayerFetchCheck = { throw StudyActions.Problem.message("Synthetic unreadable store") }
        XCTAssertThrowsError(try actions.checkPrayerBoundaries(prayerUID: item.id, kind: "sharing", on: day))
        actions.prayerFetchCheck = nil
        XCTAssertTrue(try actions.prayerRead(PrayerDisclosureBoundary.self).isEmpty)
    }

    func testSharedReadingValidatesParticipantsReferenceAndMeetingWithoutCreatingEvidence() throws {
        var value = try reading()
        let first = try actions.saveReviewedSharedReading(value, library: library, baseUID: nil, observed: [])
        XCTAssertEqual(try actions.sharedReadingSnapshots().first?.value, value)
        value.personUIDs = [robin, robin]
        XCTAssertThrowsError(try actions.saveReviewedSharedReading(value, library: library, baseUID: first.uid, observed: [first.uid]))
        value = try reading(); value.nextMeetingURL = "tasktracker://add?text=Private"
        XCTAssertThrowsError(try actions.saveReviewedSharedReading(value, library: library, baseUID: first.uid, observed: [first.uid]))
        value = try reading(); value.passage.sourceHash = "stale"
        XCTAssertThrowsError(try actions.saveReviewedSharedReading(value, library: library, baseUID: first.uid, observed: [first.uid]))
        XCTAssertEqual(try actions.prayerRead(PrayerSharedReading.self).count, 1)
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
        XCTAssertTrue(try actions.prayerRead(QuestionFlag.self).isEmpty)
    }

    func testSharedStudyConflictComparisonResolvesOnlyObservedVersions() throws {
        var value = try reading()
        let first = try actions.saveSharedReading(value, library: library, from: nil)
        value.writing = "One device's study"
        let a = try actions.saveSharedReading(value, library: library, from: first.uid)
        value.writing = "Another device's study"
        let b = try actions.saveSharedReading(value, library: library, from: first.uid)
        value.writing = "Explicitly combined writing"
        XCTAssertThrowsError(try actions.saveReviewedSharedReading(value, library: library, baseUID: a.uid, observed: [a.uid], resolving: true))
        _ = try actions.saveReviewedSharedReading(value, library: library, baseUID: a.uid, observed: [a.uid, b.uid], resolving: true)
        XCTAssertEqual(try actions.sharedReadingSnapshots().map(\.value.writing), ["Explicitly combined writing"])
        XCTAssertEqual(try actions.prayerVersions(PrayerSharedReading.self).count, 4)
    }

    func testSharedStudyFailedSaveLeavesNoWritingAndCanRetry() throws {
        let value = try reading()
        actions.prayerSave = { _ in throw StudyActions.Problem.message("Synthetic failure") }
        XCTAssertThrowsError(try actions.saveReviewedSharedReading(value, library: library, baseUID: nil, observed: []))
        XCTAssertFalse(actions.context.hasChanges); XCTAssertTrue(try actions.prayerRead(PrayerSharedReading.self).isEmpty)
        actions.prayerSave = nil
        _ = try actions.saveReviewedSharedReading(value, library: library, baseUID: nil, observed: [])
        XCTAssertEqual(try actions.prayerRead(PrayerSharedReading.self).count, 1)
    }

    func testPeopleReferenceRouteOpensSavedPassageAndNeverSavesHintsOrEvidence() throws {
        let value = try reading()
        _ = try actions.saveSharedReading(value, library: library, from: nil)
        let suite = "WJ2-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        let route = SharedReadingRoute(agreementUID: value.agreementUID, personUIDs: [robin], passage: .init(book: "Example", chapter: 1, verse: 2))
        XCTAssertTrue(model.openSystemURL(try XCTUnwrap(route.url)))
        XCTAssertTrue(model.showingSharedReading); XCTAssertEqual(model.selection?.start, 1)
        XCTAssertEqual(try actions.sharedReadingSnapshots().first?.value.personUIDs, [robin, aster])
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
        XCTAssertEqual(try actions.prayerRead(PrayerSharedReading.self).count, 1)
    }

    func testPersonScopeNeverFallsBackToItsLegacyRequestTarget() throws {
        let item = try request()
        let statement = PrayerSchema.Boundary(personUID: robin, statement: "Robin wants no contact", on: day, kinds: ["contact"])
        _ = try actions.setPrayerBoundary(uid: item.id, statement, from: nil)
        XCTAssertTrue(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "contact", on: day).isEmpty)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, personUIDs: [robin], kind: "contact", on: day).count, 1)
    }

    func testIndependentStatementsKeepSeparateScopesExpiriesAndHistories() throws {
        let item = try request()
        let a = PrayerBoundaryTarget.make(prayerUID: item.id)
        let b = PrayerBoundaryTarget.make(prayerUID: nil)
        let c = PrayerBoundaryTarget.make(prayerUID: item.id)
        let recipient = PrayerSchema.Boundary(personUID: aster, statement: "No texts through Friday", on: day, expiresOn: "2026-10-16", kinds: ["text-discussion"])
        let requester = PrayerSchema.Boundary(personUID: robin, statement: "No sharing indefinitely", on: day, kinds: ["sharing"])
        let first = try actions.saveReviewedPrayerBoundary(targetUID: a, value: .init(statement: "No invitations", on: day, kinds: ["invitation"]), observed: [], baseUID: nil)
        _ = try actions.saveReviewedPrayerBoundary(targetUID: b, value: requester, observed: [], baseUID: nil, parentUID: item.id)
        _ = try actions.saveReviewedPrayerBoundary(targetUID: c, value: .init(statement: "No contact today", on: day, expiresOn: day, kinds: ["contact"]), observed: [], baseUID: nil)
        _ = try actions.saveReviewedPrayerBoundary(targetUID: PrayerBoundaryTarget.make(prayerUID: nil), value: recipient, observed: [], baseUID: nil)
        XCTAssertEqual(try actions.prayerBoundarySnapshots().count, 4)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "sharing", on: "2026-10-17").count, 1)
        XCTAssertTrue(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "text-discussion", on: "2026-10-17").isEmpty)
        var removed = try PrayerSchema.decode(PrayerSchema.Boundary.self, first.payloadJSON); removed.removed = true
        _ = try actions.saveReviewedPrayerBoundary(targetUID: a, value: removed, observed: [first.uid], baseUID: first.uid)
        XCTAssertEqual(try actions.prayerVersions(PrayerDisclosureBoundary.self, targetUID: a).count, 2)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "sharing", on: day).count, 1)
        XCTAssertThrowsError(try actions.saveReviewedPrayerBoundary(targetUID: a, value: requester, observed: [], baseUID: nil))
    }

    func testNoteBoundaryRetainsStableParentAndRollsBackParentWithFailedSave() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let note = try actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: "Prayer: Synthetic original words")
        let item = try XCTUnwrap(actions.prayers(of: note).first)
        let target = PrayerBoundaryTarget.make(prayerUID: item.id)
        let value = PrayerSchema.Boundary(statement: "Keep these words private", on: day, kinds: ["sharing"])
        var saves = 0
        actions.prayerSave = { _ in saves += 1; throw StudyActions.Problem.message("Synthetic save failure") }
        XCTAssertThrowsError(try actions.saveReviewedPrayerBoundary(targetUID: target, value: value, observed: [], baseUID: nil))
        XCTAssertEqual(saves, 1); XCTAssertNil(actions.questionFlag(item.id)); XCTAssertNil(actions.prayerDetails(item.id))
        XCTAssertTrue(try actions.prayerVersions(PrayerDisclosureBoundary.self).isEmpty)
        actions.prayerSave = nil
        _ = try actions.saveReviewedPrayerBoundary(targetUID: target, value: value, observed: [], baseUID: nil)
        XCTAssertFalse(try XCTUnwrap(actions.prayerDetails(item.id)).dailyEnabled)
        _ = try actions.edit(note, from: actions.current(note), body: "Prayer: Changed synthetic source words")
        XCTAssertTrue(try XCTUnwrap(actions.prayer(item.id)).sourceChanged)
        XCTAssertEqual(try actions.activePrayerBoundaries(prayerUID: item.id, kind: "sharing", on: day).count, 1)
        XCTAssertTrue(try actions.prayerRead(PrayerEvent.self).isEmpty)
    }

    func testContactChecksActualDraftRecipientAndRequiresFreshRoleReview() throws {
        let item = try request(), reviewed = try actions.prayerOutwardSnapshot(item.id)
        let draft = PrayerTaskHandoff(action: .call, personUID: aster, prayerUID: item.id)
        _ = try actions.setPrayerBoundary(uid: "person-contact", .init(personUID: aster, statement: "No calls", on: day, kinds: ["contact"]), from: nil)
        XCTAssertThrowsError(try actions.checkPrayerTaskHandoff(draft, reviewed: reviewed, on: day))
        var roles = Prayers.Roles(Prayers.request(for: item)); roles.personUID = robin; roles.personName = "Robin"
        try actions.setPrayerRoles(item.id, roles: roles, from: .init(Prayers.request(for: item)))
        XCTAssertThrowsError(try actions.checkPrayerTaskHandoff(draft, reviewed: reviewed, on: day))
        let refreshed = try actions.prayerOutwardSnapshot(item.id)
        XCTAssertThrowsError(try actions.checkPrayerTaskHandoff(draft, reviewed: refreshed, on: day), "An old rendered URL cannot pass a new recipient check")
        try actions.checkPrayerTaskHandoff(.init(action: .call, personUID: robin, prayerUID: item.id), reviewed: refreshed, on: day)
    }

    func testSharingReviewCannotOutliveReassociationOrChangedWords() throws {
        let item = try request(), reviewed = try actions.prayerOutwardSnapshot(item.id)
        let statement = try actions.setPrayerBoundary(uid: "person-sharing", .init(personUID: aster, statement: "Keep my words private", on: day, kinds: ["sharing"]), from: nil)
        try actions.checkPrayerSharing(reviewed, on: day, overriding: [statement.uid])
        var roles = Prayers.Roles(Prayers.request(for: item)); roles.personUID = robin; roles.personName = "Robin"
        try actions.setPrayerRoles(item.id, roles: roles, from: .init(Prayers.request(for: item)))
        XCTAssertThrowsError(try actions.checkPrayerSharing(reviewed, on: day, overriding: [statement.uid]))
        let refreshed = try actions.prayerOutwardSnapshot(item.id)
        var request = Prayers.request(for: try XCTUnwrap(actions.prayer(item.id))); request.body = "New made-up writing"
        try actions.editPrayer(try XCTUnwrap(item.flag), from: actions.prayerHeads(item.id).first, body: request.body)
        XCTAssertThrowsError(try actions.checkPrayerSharing(refreshed, on: day))
    }

    func testMergedCopyRequiresPermissionAndExactBoundaryOverrideTogether() throws {
        let item = try request(), reviewed = try actions.prayerOutwardSnapshot(item.id)
        let selected = "made-up writing"
        let preview = try PrayerSharingPreview.make(source: reviewed.words, selected: selected, audience: "Chosen audience", redactions: [])
        let statement = try actions.setPrayerBoundary(uid: "requester-sharing", .init(personUID: robin, statement: "Keep this private", on: day, kinds: ["sharing"]), from: nil)
        XCTAssertThrowsError(try PrayerReviewWorkflows.permissionForCopy(actions, prayerUID: item.id, preview: preview,
                            selected: selected, day: day, reviewed: reviewed, overriding: [statement.uid]))
        let permission = PrayerSchema.Permission(audience: preview.audience, wording: selected, on: day)
        let first = try actions.setPrayerSharingPermission(item.id, permission, from: nil)
        XCTAssertThrowsError(try PrayerReviewWorkflows.permissionForCopy(actions, prayerUID: item.id, preview: preview,
                            selected: selected, day: day, reviewed: reviewed))
        XCTAssertNoThrow(try PrayerReviewWorkflows.permissionForCopy(actions, prayerUID: item.id, preview: preview,
                          selected: selected, day: day, reviewed: reviewed, overriding: [statement.uid]))
        var changed = permission; changed.wording = "Different permitted words"
        let second = try actions.setPrayerSharingPermission(item.id, changed, from: first.uid)
        XCTAssertThrowsError(try PrayerReviewWorkflows.permissionForCopy(actions, prayerUID: item.id, preview: preview,
                            selected: selected, day: day, reviewed: reviewed, overriding: [statement.uid]))
        changed = permission; changed.revoked = true
        _ = try actions.setPrayerSharingPermission(item.id, changed, from: second.uid)
        XCTAssertThrowsError(try PrayerReviewWorkflows.permissionForCopy(actions, prayerUID: item.id, preview: preview,
                            selected: selected, day: day, reviewed: reviewed, overriding: [statement.uid]))
    }

    func testPermittedCopyRejectsStaleRolesEvenWhenSelectedWordsStayTheSame() throws {
        let item = try request(), reviewed = try actions.prayerOutwardSnapshot(item.id)
        let preview = try PrayerSharingPreview.make(source: reviewed.words, selected: "made-up writing", audience: "Chosen audience", redactions: [])
        _ = try actions.setPrayerSharingPermission(item.id, .init(audience: preview.audience, wording: "made-up writing", on: day), from: nil)
        var roles = Prayers.Roles(Prayers.request(for: item)); roles.requestedByName = "Robin renamed"
        try actions.setPrayerRoles(item.id, roles: roles, from: .init(Prayers.request(for: item)))
        XCTAssertThrowsError(try PrayerReviewWorkflows.permissionForCopy(actions, prayerUID: item.id, preview: preview,
                            selected: "made-up writing", day: day, reviewed: reviewed))
        XCTAssertNoThrow(try PrayerReviewWorkflows.permissionForCopy(actions, prayerUID: item.id, preview: preview,
                          selected: "made-up writing", day: day, reviewed: actions.prayerOutwardSnapshot(item.id)))
    }

    func testRecoveredRoleDraftKeepsObservedRolesAndRejectsAStaleApply() throws {
        let item = try request(), base = Prayers.Roles(Prayers.request(for: item))
        var draft = PrayerUIDraft(kind: "roles", prayerUID: item.id)
        var input = Prayers.request(for: item); input.requestedByName = "Draft requester"
        draft.request = input
        draft.fields["review"] = try PrayerSchema.json(PrayerReviewDraftFields.Roles(base: base, alternatives: actions.prayerRoleAlternatives(item.id)))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        let recovered = try XCTUnwrap(PrayerSyncedDrafts.versions(actions, id: draft.id).first?.draft)
        let kept = try PrayerReviewDraftFields.read(PrayerReviewDraftFields.Roles.self, from: recovered)
        XCTAssertEqual(kept.base, base); XCTAssertEqual(recovered.request.requestedByName, "Draft requester")
        var newer = base; newer.requestedByName = "Newer saved requester"
        try actions.setPrayerRoles(item.id, roles: newer, from: base)
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(recovered, actions: actions, disposition: "applied") {
            try actions.setPrayerRoles(item.id, roles: .init(recovered.request), from: kept.base)
        })
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).map(\.payload.disposition), ["pending"])
        XCTAssertEqual(actions.prayerDetails(item.id)?.requestedByName, "Newer saved requester")
        XCTAssertFalse(actions.context.hasChanges)
    }

    func testSyncedPassageCaptureAppliesDraftRequestAndAttachmentInOneSave() throws {
        var draft = PrayerUIDraft(kind: "passage")
        var input = Prayers.Request(title: "Made-up topic", body: "Made-up words"); input.subjectKind = "self"
        input.requestedByUID = robin; input.requestedByName = "Robin"; draft.request = input
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try PrayerSyncedDrafts.keep(&draft, actions: actions, folder: folder)
        var saves = 0
        actions.prayerSave = { _ in saves += 1; throw StudyActions.Problem.message("Synthetic failed save") }
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(draft, actions: actions, disposition: "applied") {
            _ = try actions.capturePrayer(draft.request, passage: ref, library: library, uid: "request/" + draft.id)
        })
        XCTAssertEqual(saves, 1); XCTAssertFalse(actions.context.hasChanges)
        XCTAssertTrue(try actions.prayerRead(PrayerPassageAttachment.self).isEmpty)
        XCTAssertNil(actions.prayer("request/" + draft.id))
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).map(\.payload.disposition), ["pending"])
        actions.prayerSave = nil
        try PrayerSyncedDrafts.finish(draft, actions: actions, disposition: "applied") {
            _ = try actions.capturePrayer(draft.request, passage: ref, library: library, uid: "request/" + draft.id)
        }
        XCTAssertEqual(actions.prayerDetails("request/" + draft.id)?.subjectKind, "self")
        XCTAssertEqual(actions.prayerDetails("request/" + draft.id)?.requestedByUID, robin)
        XCTAssertEqual(try actions.prayerPassageAttachments("request/" + draft.id).map(\.passage.reference), [ref])
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).map(\.payload.disposition), ["applied"])
    }

    func testRequesterClockWinsAcrossRequestsWithoutUsingRecipientClock() throws {
        let older = try request("older"), newer = try request("newer")
        for (item, clock) in [(older, 100.0), (newer, 200.0)] {
            let row = try XCTUnwrap(actions.fetch(PrayerDetails.self).first { $0.uid == item.id })
            row.associationJSON = Prayers.atomicJSON(Prayers.AssociationValue(clock: clock, subjectKind: "person", personUID: aster, personName: "Aster"))
            row.requesterJSON = Prayers.atomicJSON(Prayers.RequesterValue(clock: clock, personUID: robin, name: "Robin"))
        }
        try actions.context.save()
        let baseline = Prayers.Roles(Prayers.request(for: try XCTUnwrap(actions.prayer(older.id))))
        var edited = baseline; edited.requestedByName = "Robin renamed"
        try actions.setPrayerRoles(older.id, roles: edited, from: baseline)
        XCTAssertEqual(actions.prayerPeople().first { $0.uid == robin }?.name, "Robin renamed")
        XCTAssertEqual(actions.prayerPersonNames()[robin], "Robin renamed")
        XCTAssertTrue(try XCTUnwrap(actions.prayerPeople().first { $0.uid == robin }).aliases.contains("Robin"))
    }

    func testSourceRefreshAppendsObservedVersionAndRejectsStaleReview() throws {
        let item = try request(), original = try StudyActions.validatedPrayerPassage(ref, library: library)
        let first = try actions.attachStructuredPrayerPassage(item.id, original, library: library)
        try library.replace(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.replacingOccurrences(of: "First", with: "Changed").utf8))))
        let current = try StudyActions.validatedPrayerPassage(ref, library: library)
        XCTAssertNotEqual(current.sourceHash, original.sourceHash)
        XCTAssertThrowsError(try actions.attachStructuredPrayerPassage(item.id, current, library: library))
        let second = try actions.refreshPrayerPassage(item.id, current, library: library, baseUID: first.uid, observed: [first.uid])
        XCTAssertEqual(try actions.prayerPassageAttachments(item.id).map(\.passage), [current])
        XCTAssertEqual(try actions.prayerVersions(PrayerPassageAttachment.self).count, 2)
        XCTAssertThrowsError(try actions.refreshPrayerPassage(item.id, current, library: library, baseUID: first.uid, observed: [first.uid]))
        XCTAssertEqual(second.baseUID, first.uid)
    }

    func testSelectedVerseSharedReadingEntryPreservesRangeThroughSave() throws {
        let suite = "WJ2-selected-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        let selected = PassageRef(book: "Example", chapter: 1, verse: 1, endVerse: 2)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 2)
        model.beginSharedReading(selection: anchor)
        XCTAssertTrue(model.showingSharedReading); XCTAssertNil(model.sharedReadingRoute)
        XCTAssertEqual(model.sharedReadingPassage, selected)
        var value = try reading()
        value.passage = try StudyActions.validatedPrayerPassage(try XCTUnwrap(model.sharedReadingPassage), library: library)
        _ = try actions.saveReviewedSharedReading(value, library: library, baseUID: nil, observed: [])
        XCTAssertEqual(try actions.sharedReadingSnapshots().first?.value.passage.reference, selected)
    }

}

final class SharedReadingRouteTests: XCTestCase {
    let person = "00000000-0000-4000-8000-000000000001"
    func testReferenceRoundTripEscapesOpaqueAgreementIDsAndContainsNoPrivateWriting() throws {
        let route = SharedReadingRoute(agreementUID: "agreement/one & two", personUIDs: [person.uppercased()], passage: .init(book: "Example", chapter: 1, verse: 1, endVerse: 2))
        let url = try XCTUnwrap(route.url), parsed = try XCTUnwrap(SharedReadingRoute.parse(url))
        XCTAssertEqual(parsed.agreementUID, route.agreementUID); XCTAssertEqual(parsed.personUIDs, [person]); XCTAssertEqual(parsed.passage, route.passage)
        XCTAssertFalse(url.absoluteString.contains("writing")); XCTAssertFalse(url.absoluteString.contains("question"))
        let schemeOnly = SharedReadingRoute(agreementUID: "opaque", personUIDs: [person], passage: nil)
        XCTAssertEqual(SharedReadingRoute.parse(try XCTUnwrap(schemeOnly.url)), schemeOnly)
    }
    func testMalformedRoutesAndArbitraryReturnOrWritingAreRefused() throws {
        let base = "wordsoflife://shared-reading?agreement=opaque&person=" + person
        for text in [base + "&writing=private", base + "&return=https://elsewhere", base + "&agreement=two",
                     base + "&person=" + person, base + "&start=1", base + "#fragment", base.replacingOccurrences(of: "//shared", with: "//user@shared"),
                     base + "&book=Example&chapter=1&start=2&end=1", base.replacingOccurrences(of: person, with: "name-only")] {
            XCTAssertNil(SharedReadingRoute.parse(try XCTUnwrap(URL(string: text))), text)
        }
        XCTAssertFalse(StudyActions.validSharedReadingMeetingURL("tasktracker://task/id?notes=private"))
        XCTAssertFalse(StudyActions.validSharedReadingMeetingURL("tasktracker://user@person/" + person))
        XCTAssertTrue(StudyActions.validSharedReadingMeetingURL("tasktracker://task/made-up-task"))
    }
}
