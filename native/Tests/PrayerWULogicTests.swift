import XCTest
import SwiftData
import CoreGraphics

@MainActor
final class PrayerWULogicTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    var scratch: URL!
    override func setUpWithError() throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "America/Los_Angeles")
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("PrayerWU-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: scratch); actions = nil; container = nil }
    private func comparableDraftURL(_ file: URL) -> URL {
        // Directory enumeration can return /private/var while temporaryDirectory uses /var.
        // Resolve only the parent: resolving the draft itself would follow a rejected symlink.
        file.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(file.lastPathComponent)
    }
    @discardableResult private func add(_ id: String, name: String = "Ari", body: String = "Made-up request") throws -> PrayerItem {
        var value = Prayers.Request(title: "Recovery " + id, body: body)
        value.subjectKind = "person"; value.personName = name; value.personUID = "00000000-0000-4000-8000-00000000000a"
        try actions.addPrayer(value, uid: id)
        return try XCTUnwrap(actions.prayer(id))
    }
    func testHeadingKeepsSubjectAndDistinctTitleAndMetadata() throws {
        let first = try add("first"), second = try add("second")
        XCTAssertNotEqual(PrayerUI.heading(first), PrayerUI.heading(second))
        XCTAssertTrue(PrayerUI.heading(first).contains("Ari")); XCTAssertTrue(PrayerUI.heading(first).contains("Recovery first"))
        XCTAssertTrue(PrayerUI.metadata(first).contains("No fixed day"))
    }
    func testSearchIncludesOlderDevelopmentsAndAnswersAndCombinesFilters() throws {
        let item = try add("request", name: "Ari", body: "Unrelated body")
        try actions.updatePrayer(item, on: "2026-01-01", text: "Remembered Café appointment")
        try actions.updatePrayer(item, on: "2026-02-01", text: "Latest words")
        try actions.answer(item, text: "Encouragement", on: .some("2026-02-02"), at: nil)
        let data = try PrayerUI.load(actions)
        var filter = PrayerUI.Filter(); filter.search = "cafe ari"; filter.status = "answered"; filter.category = "personal"
        XCTAssertEqual(data.selected(actions.prayers(), filter: filter).map(\.id), [item.id])
        filter.priority = "high"; XCTAssertTrue(data.selected(actions.prayers(), filter: filter).isEmpty)
        filter = .init(); filter.search = "encouragement"; XCTAssertEqual(data.selected(actions.prayers(), filter: filter).map(\.id), [item.id])
    }
    func testPrayerTrashRestoresSameIdentityAndDoesNotEraseHistory() throws {
        let item = try add("request")
        try actions.updatePrayer(item, on: "2026-01-01", text: "Earlier development")
        try actions.prayed(prayerUID: item.id, on: "2026-01-01")
        try actions.removePrayer(item)
        XCTAssertNil(actions.prayer(item.id)); XCTAssertEqual(try PrayerUI.load(actions).removed.map(\.id), [item.id])
        try actions.removePrayer(item, restore: true)
        XCTAssertEqual(actions.prayer(item.id)?.id, item.id)
        XCTAssertEqual(actions.prayerUpdates(item.id).count, 1); XCTAssertEqual(actions.prayerEvents().count, 1)
    }
    func testConflictTimelineKeepsBothHeadsAndResolverUsesShownIDsOnly() throws {
        let item = try add("request"); let flag = try XCTUnwrap(item.flag)
        let base = try XCTUnwrap(actions.prayerHeads(item.id).first)
        let first = try actions.editPrayer(flag, from: base, body: "Branch one")
        let second = try actions.editPrayer(flag, from: base, body: "Branch two")
        var data = try PrayerUI.load(actions)
        XCTAssertEqual(Set(data.heads[item.id] ?? []), Set([first.uid, second.uid]))
        let later = try actions.editPrayer(flag, from: base, body: "Arrived after editor opened")
        try actions.editPrayer(flag, from: first, body: "Reviewed merge", resolving: [second.uid])
        data = try PrayerUI.load(actions)
        XCTAssertTrue(data.heads[item.id, default: []].contains(later.uid)); XCTAssertEqual(data.heads[item.id]?.count, 2)
        XCTAssertEqual(data.revisions[item.id]?.count, 5)
    }
    func testMetadataMergePreservesUntouchedSavedFieldsAndRejectsConcurrentFieldEdit() throws {
        let original = Prayers.Request(title: "Title", body: "Body")
        var draft = original; draft.title = "My title"
        var saved = original; saved.priority = "high"
        let merged = try PrayerUI.mergeMetadata(original: original, draft: draft, current: saved)
        XCTAssertEqual(merged.priority, "high"); XCTAssertEqual(merged.title, "My title")
        saved.title = "Another title"
        XCTAssertThrowsError(try PrayerUI.mergeMetadata(original: original, draft: draft, current: saved))
    }
    func testMetadataMergeKeepsCoherentPersonAndPinGroups() throws {
        let original = Prayers.Request(title: "Title", body: "Body")
        var draft = original; draft.subjectKind = "person"; draft.personName = "Ari"; draft.personUID = "ari"
        var saved = original; saved.subjectKind = "person"; saved.personName = "Blake"; saved.personUID = "blake"
        XCTAssertThrowsError(try PrayerUI.mergeMetadata(original: original, draft: draft, current: saved))
        draft = original; saved = original; saved.prayOnKind = "weekday"; saved.prayOnValue = "sunday"
        let merged = try PrayerUI.mergeMetadata(original: original, draft: draft, current: saved)
        XCTAssertEqual(merged.prayOnKind, "weekday"); XCTAssertEqual(merged.prayOnValue, "sunday")
    }
    func testUneditedBodyKeepsNewerSavedWords() throws {
        let original = Prayers.Request(title: "Title", body: "Old words")
        var saved = original; saved.body = "New words"
        XCTAssertEqual(try PrayerUI.mergeMetadata(original: original, draft: original, current: saved).body, "New words")
    }
    func testEarlyValidationNamesMissingFieldsAndLimits() {
        XCTAssertEqual(PrayerUI.validation(.init(title: "", body: "body")), "A request title is required.")
        XCTAssertEqual(PrayerUI.validation(.init(title: "title", body: "  ")), "Request words are required.")
        var value = Prayers.Request(title: "title", body: "body"); value.subjectKind = "person"
        XCTAssertNotNil(PrayerUI.validation(value)); value.personName = "Ari"; XCTAssertNil(PrayerUI.validation(value))
    }
    func testNativeDayConversionUsesSharedZoneAndBothDSTBoundaries() throws {
        let zone = "America/Los_Angeles"
        XCTAssertNil(PrayerUI.date("2026-02-31", zone: zone))
        XCTAssertEqual(PrayerUI.nextDay("2026-11-01", offset: 1, zone: zone), "2026-11-02")
        let start = try XCTUnwrap(PrayerUI.date("2026-11-01", zone: zone))
        let end = try XCTUnwrap(PrayerUI.date("2026-11-02", zone: zone))
        XCTAssertEqual(end.timeIntervalSince(start), 25 * 3600)
        XCTAssertEqual(PrayerUI.nextDay("2026-03-08", offset: 1, zone: zone), "2026-03-09")
        XCTAssertNil(PrayerUI.date("2026-01-01", zone: "not-a-zone"))
    }
    func testReadOnlyHistoryAndForecastCreateNoHandOrEventsAndPinsMayOverflow() throws {
        try actions.setPrayerSettings(timeZoneID: "UTC", quota: 1)
        for id in ["first", "second"] {
            let item = try add(id); var value = PrayerUI.request(item); value.prayOnKind = "date"; value.prayOnValue = "2026-10-13"
            try actions.setPrayerDetails(try XCTUnwrap(item.flag), value)
        }
        let data = try PrayerUI.load(actions)
        let selected = try PrayerUI.forecast(actions, items: actions.prayers(), events: data.events, day: .init(key: "2026-10-13", weekday: 3), settings: actions.prayerSettings())
        XCTAssertEqual(Set(selected), Set(["first", "second"]))
        XCTAssertTrue(try actions.context.fetch(FetchDescriptor<PrayerHand>()).isEmpty)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertNil(actions.prayerHand(on: "2020-01-01"))
    }
    func testTimelineSeparatesSelectedMembershipFromPrayedEvidenceAndKeepsRemovedEvents() throws {
        let item = try add("request")
        let entries = String(decoding: try JSONEncoder().encode([Prayers.HandEntry(prayerUID: item.id, title: item.title)]), as: UTF8.self)
        actions.context.insert(PrayerHand(on: "2026-01-01", entriesJSON: entries)); try actions.context.save()
        var data = try PrayerUI.load(actions)
        XCTAssertFalse(data.timeline(item).contains { $0.kind.hasPrefix("Prayer recorded") })
        try actions.prayed(prayerUID: item.id, on: "2026-01-02")
        let event = try XCTUnwrap(actions.prayerEvents().first); try actions.removePrayerEvent(event)
        data = try PrayerUI.load(actions)
        XCTAssertTrue(data.timeline(item).contains { $0.kind.hasPrefix("Prayer recorded") && $0.removed })
        XCTAssertEqual(data.hands.first?.day, "2026-01-01")
    }
    func testUnreadableHandIsReportedRatherThanFalseEmptyHistory() throws {
        actions.context.insert(PrayerHand(on: "2026-01-01", entriesJSON: "invalid")); try actions.context.save()
        let hand = try XCTUnwrap(try PrayerUI.load(actions).hands.first)
        XCTAssertNotNil(hand.problem)
    }
    func testIndependentDraftsSurviveSaveRemovalAndMalformedDraftIsRetained() throws {
        let store = PrayerUIDraftStore(folder: scratch)
        var one = PrayerUIDraft(kind: "update", prayerUID: "request"); one.fields["words"] = "One"
        var two = PrayerUIDraft(kind: "update", prayerUID: "request"); two.fields["words"] = "Two"
        try store.save(one); try store.save(two); try store.remove(one.id)
        XCTAssertEqual(try store.read().drafts.map(\.id), [two.id])
        let bad = store.folder.appendingPathComponent("bad.json")
        let original = Data("not json".utf8); try original.write(to: bad)
        let read = try store.read()
        XCTAssertEqual(read.drafts.map(\.id), [two.id])
        XCTAssertEqual(read.unreadable.map(comparableDraftURL), [comparableDraftURL(bad)])
        XCTAssertEqual(try Data(contentsOf: bad), original)
    }
    func testRequestDraftRoundTripKeepsOriginalRevisionAndCoherentFields() throws {
        var draft = PrayerUIDraft(kind: "edit", prayerUID: "request", baseUID: "original-version")
        var request = Prayers.Request(title: "Title", body: "Long draft\nMore words")
        request.prayOnKind = "date"; request.prayOnValue = "2026-11-01"; request.dailyEnabled = false
        draft.request = request
        let store = PrayerUIDraftStore(folder: scratch); try store.save(draft)
        let restored = try XCTUnwrap(try store.read().drafts.first)
        XCTAssertEqual(restored.baseUID, draft.baseUID); XCTAssertEqual(restored.request, request)
    }
    func testDraftIdentityCannotEscapeRecoveryFolder() throws {
        var draft = PrayerUIDraft(kind: "add"); draft.id = "../outside"
        XCTAssertThrowsError(try PrayerUIDraftStore(folder: scratch).save(draft))
    }
    func testPastePreviewDoesNotGuessPeopleAndRowsKeepIndependentIdentity() {
        let rows = PrayerUI.paste("Ari :: made-up request\nAri :: made-up request\n\nAnother topic")
        XCTAssertEqual(rows.count, 3); XCTAssertEqual(rows[0].body, "made-up request")
        XCTAssertTrue(rows.allSatisfy { $0.subjectKind.isEmpty && $0.personUID == nil })
        XCTAssertNotEqual(rows[0].id, rows[1].id)
    }
    func testSelectedExportKeepsIDsAndDatesAndRedactsTimelineToo() throws {
        let item = try add("selected", body: "Ari’s request")
        _ = try add("not-selected", body: "Other person’s private request")
        try actions.updatePrayer(item, on: "2026-01-01", text: "Ari’s development")
        var options = PrayerUIExport.Options(); options.redact = "Ari"
        let records = PrayerUIExport.records([item], data: try PrayerUI.load(actions), options: options)
        XCTAssertEqual(records.map(\.id), ["selected"])
        let text = PrayerUIExport.markdown(records)
        XCTAssertFalse(text.contains("Other person")); XCTAssertFalse(text.contains("Ari"))
        XCTAssertTrue(text.contains("2026-01-01")); XCTAssertTrue(text.contains("[redacted]"))
        let decoded = try JSONDecoder().decode([PrayerUIExport.Record].self, from: Data(PrayerUIExport.json(records).utf8))
        XCTAssertEqual(decoded.first?.id, "selected")
    }
    func testCSVQuotesEmbeddedNewlinesAndBlocksSpreadsheetFormula() {
        XCTAssertEqual(PrayerUIExport.csvCell("=1+1"), "\"'=1+1\"")
        XCTAssertEqual(PrayerUIExport.csvCell("line\n\"quote\""), "\"line\n\"\"quote\"\"\"")
    }
    func testPDFPaginatesLongWriting() throws {
        let bytes = try PrayerUIExport.pdf(String(repeating: "Made-up long request words for the printed card.\n", count: 600))
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData)); let pdf = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertGreaterThan(pdf.numberOfPages, 1)
    }
    func testPersonGroupingUsesOpaqueIdentityEvenWhenNamesMatch() throws {
        let one = try add("one")
        let two = try add("two"); var value = PrayerUI.request(two)
        value.personUID = "00000000-0000-4000-8000-00000000000b"
        try actions.setPrayerDetails(try XCTUnwrap(two.flag), value)
        let groups = PrayerUI.groups([one, try XCTUnwrap(actions.prayer(two.id))])
        XCTAssertEqual(groups.count, 2); XCTAssertNotEqual(groups[0].id, groups[1].id)
    }
    func testAnswerEditingPreservesAnsweredStateAndUnknownDayWithoutRecordingPrayer() throws {
        let item = try add("answer")
        try actions.answer(item, text: "First story", on: .some("2026-01-01"), at: nil)
        let answered = try XCTUnwrap(actions.prayer(item.id))
        let observed = try actions.prayerUIAnswerVersion(answered.id)
        try actions.editPrayerUIAnswer(answered.id, from: observed, on: nil, text: "Corrected story")
        let current = try XCTUnwrap(actions.prayer(item.id))
        XCTAssertTrue(current.isAnswered); XCTAssertNil(current.prayerAnsweredOn)
        XCTAssertEqual(current.answer, "Corrected story"); XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertEqual(try actions.prayerAnswerEpisodes(item.id).count, 1)
        XCTAssertEqual(try actions.prayerAnswerEpisodes(item.id).first.map { try PrayerSchema.decode(PrayerSchema.Answer.self, $0.payloadJSON).text }, "First story")
    }

    func testSharedSettingsPreserveUntouchedRemoteLimitsAndRejectConcurrentZoneEdit() throws {
        let old = Prayers.Settings(timeZoneID: "UTC")
        var draft = old; draft.quota = 7
        var current = old; current.perCategory = 2
        let merged = try PrayerUI.mergeSettings(original: old, draft: draft, current: current)
        XCTAssertEqual(merged.quota, 7); XCTAssertEqual(merged.perCategory, 2)
        draft.timeZoneID = "America/Los_Angeles"; current.timeZoneID = "America/Edmonton"
        XCTAssertThrowsError(try PrayerUI.mergeSettings(original: old, draft: draft, current: current))
    }
    func testKeyboardSelectionClampsAtEdgesAndRecoversMissingSelection() {
        XCTAssertEqual(PrayerUI.nextSelection(["a", "b"], current: "", offset: 1), "a")
        XCTAssertEqual(PrayerUI.nextSelection(["a", "b"], current: "b", offset: 1), "b")
        XCTAssertEqual(PrayerUI.nextSelection(["a", "b"], current: "a", offset: -1), "a")
        XCTAssertNil(PrayerUI.nextSelection([], current: "gone", offset: 1))
    }
    func testSessionExportRetainsUnknownEntriesAndSeparatesPrayerEvidence() throws {
        let item = try add("session-item")
        let hand = Prayers.Hand(on: "2026-01-01", candidateUID: "candidate-a", rows: [
            .init(id: "row-1", entry: .init(prayerUID: item.id, title: item.title), item: item, isPrayed: false),
            .init(id: "row-2", entry: .init(prayerUID: nil, title: "Unresolved made-up title"), item: nil, isPrayed: false)
        ], alsoPrayed: [])
        let data = try PrayerUI.load(actions); let options = PrayerUIExport.Options()
        let value = PrayerUIExport.session(hand, records: PrayerUIExport.records([item], data: data, options: options), data: data, options: options)
        XCTAssertEqual(value.entries.count, 2); XCTAssertNil(value.entries[1].prayerUID); XCTAssertTrue(value.prayerRecords.isEmpty)
        let roundtrip = try JSONDecoder().decode(PrayerUIExport.Session.self, from: Data(PrayerUIExport.sessionJSON(value).utf8))
        XCTAssertEqual(roundtrip.day, hand.on); XCTAssertEqual(roundtrip.candidateUID, "candidate-a")
        XCTAssertTrue(PrayerUIExport.sessionMarkdown(value).contains("Unresolved made-up title"))
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }

    func testUnreadableSymlinkDraftIsKeptWithoutFollowingIt() throws {
        let store = PrayerUIDraftStore(folder: scratch)
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        let outside = scratch.appendingPathComponent("outside.json")
        let draft = PrayerUIDraft(id: "linked", kind: "add")
        let original = try JSONEncoder().encode(draft); try original.write(to: outside)
        let link = store.folder.appendingPathComponent("linked.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let read = try store.read()
        XCTAssertTrue(read.drafts.isEmpty)
        XCTAssertEqual(read.unreadable.map(comparableDraftURL), [comparableDraftURL(link)])
        XCTAssertTrue(try link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
        XCTAssertEqual(try Data(contentsOf: outside), original)
    }

    func testQuickCaptureRequiresExplicitSubjectAndKeepsIdentityUnresolved() throws {
        let person = try XCTUnwrap(PrayerUI.quickCapture("@Ari :: Recovery :: Made-up request words"))
        XCTAssertEqual(person.subjectKind, "person"); XCTAssertEqual(person.personName, "Ari"); XCTAssertNil(person.personUID)
        XCTAssertEqual(person.title, "Recovery"); XCTAssertEqual(person.body, "Made-up request words")
        XCTAssertEqual(PrayerUI.quickCapture("myself :: Patience :: Made-up words")?.subjectKind, "self")
        XCTAssertEqual(PrayerUI.quickCapture("topic :: Peace :: Made-up words")?.subjectKind, "topic")
        XCTAssertNil(PrayerUI.quickCapture("Ari :: Recovery :: Made-up words"))
        XCTAssertNil(PrayerUI.quickCapture("@Ari :: title only"))
    }

    func testDraftLeaseRejectsAnotherEditorAndReleasesForResume() throws {
        let store = PrayerUIDraftStore(folder: scratch)
        var first: PrayerUIDraftLease? = try PrayerUIDraftLease(store: store, id: "independent-draft")
        XCTAssertNotNil(first)
        try withExtendedLifetime(first) { XCTAssertThrowsError(try PrayerUIDraftLease(store: store, id: "independent-draft")) }
        first = nil
        let resumed = try PrayerUIDraftLease(store: store, id: "independent-draft")
        XCTAssertNotNil(resumed)
    }

    func testOpeningSavedSundayPinAndRecoveringFutureDatePreservesSchedule() throws {
        let item = try add("pinned")
        var original = PrayerUI.request(item); original.prayOnKind = "weekday"; original.prayOnValue = "sunday"
        try actions.setPrayerDetails(try XCTUnwrap(item.flag), original)
        let opened = PrayerUI.request(try XCTUnwrap(actions.prayer(item.id)))
        XCTAssertEqual(PrayerUI.selectingPin(opened, kind: "weekday", today: "2026-10-13"), original)
        var draft = PrayerUIDraft(kind: "edit", prayerUID: item.id)
        draft.request = original; draft.request.prayOnKind = "date"; draft.request.prayOnValue = "2027-04-20"
        let recovered = try JSONDecoder().decode(PrayerUIDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(PrayerUI.selectingPin(recovered.request, kind: "date", today: "2026-10-13").prayOnValue, "2027-04-20")
        XCTAssertEqual(PrayerUI.selectingPin(opened, kind: "date", today: "2026-10-13").prayOnValue, "2026-10-13")
    }

    func testRecoveredEditAlwaysRetainsOriginalIdentityAndCannotFallThroughToAdd() throws {
        let edit = PrayerUIDraft(kind: "edit", prayerUID: "original-unavailable")
        XCTAssertEqual(try edit.requestEditUID(), "original-unavailable")
        XCTAssertThrowsError(try edit.requestEditUID(fallback: "replacement"))
        XCTAssertThrowsError(try PrayerUIDraft(kind: "edit").requestEditUID())
        XCTAssertNil(try PrayerUIDraft(kind: "add").requestEditUID())
        let item = try add("removed-edit")
        try actions.removePrayer(item)
        let removedDraft = PrayerUIDraft(kind: "edit", prayerUID: item.id)
        XCTAssertNil(actions.prayer(item.id))
        XCTAssertEqual(try removedDraft.requestEditUID(), item.id)
        try actions.removePrayer(try XCTUnwrap(actions.prayer(item.id, includeRemoved: true)), restore: true)
        XCTAssertEqual(actions.prayer(item.id)?.id, try removedDraft.requestEditUID())
        XCTAssertEqual(actions.prayers().count, 1)
    }

    func testActiveDraftCannotBeDeletedWithoutItsEditorLease() throws {
        let store = PrayerUIDraftStore(folder: scratch)
        var draft = PrayerUIDraft(id: "leased-draft", kind: "edit", prayerUID: "original")
        draft.fields["body"] = "Made-up recovery words"; try store.save(draft)
        let original = try Data(contentsOf: store.folder.appendingPathComponent(draft.id + ".json"))
        var lease: PrayerUIDraftLease? = try PrayerUIDraftLease(store: store, id: draft.id)
        try withExtendedLifetime(lease) {
            XCTAssertThrowsError(try store.remove(draft.id))
            XCTAssertEqual(try Data(contentsOf: store.folder.appendingPathComponent(draft.id + ".json")), original)
            XCTAssertThrowsError(try store.remove("other-draft", lease: lease))
        }
        lease = nil
        try store.remove(draft.id)
        XCTAssertTrue(try store.read().drafts.isEmpty)
    }

    func testEditorCanRemoveOwnDraftWithMatchingLease() throws {
        let store = PrayerUIDraftStore(folder: scratch)
        let draft = PrayerUIDraft(id: "editor-own", kind: "add"); try store.save(draft)
        let lease = try PrayerUIDraftLease(store: store, id: draft.id)
        try store.remove(draft.id, lease: lease)
        XCTAssertTrue(try store.read().drafts.isEmpty)
    }

    func testBulkApplyAndUndoSaveMetadataAndRestTogetherWithoutPrayerEvidence() throws {
        let item = try add("bulk")
        let flag = try XCTUnwrap(item.flag); flag.prayerState = ""; try actions.context.save()
        let token = try actions.applyPrayerUIBulk(item.id, original: PrayerUI.request(item), change: .init(category: "church", resting: true))
        let applied = try XCTUnwrap(actions.prayer(item.id))
        XCTAssertEqual(applied.details?.category, "church"); XCTAssertTrue(applied.isResting)
        XCTAssertFalse(actions.context.hasChanges)
        try actions.undoPrayerUIBulk(token)
        let restored = try XCTUnwrap(actions.prayer(item.id))
        XCTAssertEqual(restored.details?.category, "personal"); XCTAssertFalse(restored.isResting)
        XCTAssertEqual(restored.flag?.prayerState, "", "Undo must retain the original legacy state rather than inventing active")
        XCTAssertTrue(actions.prayerEvents().isEmpty); XCTAssertEqual(actions.prayerRevisions(item.id).count, 1)
    }

    func testUndoOfNoopBulkResumeDoesNotChangeLegacyState() throws {
        let item = try add("bulk-noop-resume")
        let flag = try XCTUnwrap(item.flag); flag.prayerState = ""; try actions.context.save()
        let token = try actions.applyPrayerUIBulk(item.id, original: PrayerUI.request(item), change: .init(category: "church", resting: false))
        XCTAssertEqual(flag.prayerState, "")
        try actions.undoPrayerUIBulk(token)
        XCTAssertEqual(actions.prayer(item.id)?.flag?.prayerState, "")
        XCTAssertEqual(actions.prayer(item.id)?.details?.category, "personal")
    }

    func testBulkUndoRejectsAnsweredStateBeforeSavingAnyRestoredMetadata() throws {
        let item = try add("bulk-answer")
        let token = try actions.applyPrayerUIBulk(item.id, original: PrayerUI.request(item), change: .init(category: "church", resting: true))
        try actions.answer(try XCTUnwrap(actions.prayer(item.id)), text: "Made-up later answer", on: .some("2026-10-13"), at: nil)
        let historyCount = try actions.context.fetchCount(FetchDescriptor<HistoryEvent>())
        XCTAssertThrowsError(try actions.undoPrayerUIBulk(token))
        let current = try XCTUnwrap(actions.prayer(item.id))
        XCTAssertEqual(current.details?.category, "church"); XCTAssertTrue(current.isAnswered)
        XCTAssertEqual(current.answer, "Made-up later answer")
        XCTAssertEqual(try actions.context.fetchCount(FetchDescriptor<HistoryEvent>()), historyCount)
        XCTAssertFalse(actions.context.hasChanges)
    }

    func testBulkInvalidPinAndMetadataConflictLeaveMetadataStateAndHistoryUntouched() throws {
        let item = try add("bulk-invalid"); let old = PrayerUI.request(item)
        let historyCount = try actions.context.fetchCount(FetchDescriptor<HistoryEvent>())
        XCTAssertThrowsError(try actions.applyPrayerUIBulk(item.id, original: old, change: .init(category: "church", pinKind: "date", pinValue: "2026-02-31", resting: true)))
        XCTAssertEqual(PrayerUI.request(try XCTUnwrap(actions.prayer(item.id))), old)
        XCTAssertFalse(try XCTUnwrap(actions.prayer(item.id)).isResting)
        XCTAssertEqual(try actions.context.fetchCount(FetchDescriptor<HistoryEvent>()), historyCount)
        let token = try actions.applyPrayerUIBulk(item.id, original: old, change: .init(category: "church"))
        var other = PrayerUI.request(try XCTUnwrap(actions.prayer(item.id))); other.category = "family"
        try actions.setPrayerDetails(try XCTUnwrap(item.flag), other)
        let changedCount = try actions.context.fetchCount(FetchDescriptor<HistoryEvent>())
        XCTAssertThrowsError(try actions.undoPrayerUIBulk(token))
        XCTAssertEqual(actions.prayer(item.id)?.details?.category, "family")
        XCTAssertEqual(try actions.context.fetchCount(FetchDescriptor<HistoryEvent>()), changedCount)
        XCTAssertFalse(actions.context.hasChanges)
    }

    func testSubsequentBulkOperationAppliesAndPriorMetadataUndoKeepsLaterPriority() throws {
        let item = try add("bulk-two")
        let first = try actions.applyPrayerUIBulk(item.id, original: PrayerUI.request(item), change: .init(category: "church"))
        let second = try actions.applyPrayerUIBulk(item.id, original: PrayerUI.request(try XCTUnwrap(actions.prayer(item.id))), change: .init(priority: "high"))
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(actions.prayer(item.id)?.details?.category, "church")
        XCTAssertEqual(actions.prayer(item.id)?.details?.priority, "high")
        try actions.undoPrayerUIBulk(first)
        XCTAssertEqual(actions.prayer(item.id)?.details?.category, "personal")
        XCTAssertEqual(actions.prayer(item.id)?.details?.priority, "high")
        try actions.undoPrayerUIBulk(second)
        XCTAssertEqual(actions.prayer(item.id)?.details?.priority, "normal")
    }

    func testBulkUndoRetainsAppliedPauseChoiceAfterLaterFormChanges() throws {
        let item = try add("bulk-state")
        let first = try actions.applyPrayerUIBulk(item.id, original: PrayerUI.request(item), change: .init(resting: true))
        // A subsequent metadata-only operation has its own token and must not inherit Pause.
        let second = try actions.applyPrayerUIBulk(item.id, original: PrayerUI.request(try XCTUnwrap(actions.prayer(item.id))), change: .init(priority: "high"))
        XCTAssertEqual(first.appliedResting, true); XCTAssertNil(second.appliedResting)
        try actions.undoPrayerUIBulk(second)
        XCTAssertTrue(try XCTUnwrap(actions.prayer(item.id)).isResting)
        XCTAssertThrowsError(try actions.undoPrayerUIBulk(first), "The older state token must reject the intervening flag revision")
        XCTAssertTrue(try XCTUnwrap(actions.prayer(item.id)).isResting)
    }

    func testBulkStatePreflightKeepsLegacyAnsweredSourceState() throws {
        let note = try actions.newNote(SermonRecord.anchor("synthetic-wu-bulk"), body: "Answered: Made-up legacy source")
        let source = try XCTUnwrap(actions.prayers(of: note).first)
        try actions.addToDailyPrayers(source)
        let flag = try XCTUnwrap(actions.prayer(source.id)?.flag)
        flag.prayerState = ""; flag.answeredAt = nil; try actions.context.save()
        let current = try XCTUnwrap(actions.prayer(source.id)); XCTAssertTrue(current.isAnswered)
        let count = try actions.context.fetchCount(FetchDescriptor<HistoryEvent>())
        XCTAssertThrowsError(try actions.applyPrayerUIBulk(source.id, original: PrayerUI.request(current), change: .init(category: "church", resting: true)))
        XCTAssertTrue(try XCTUnwrap(actions.prayer(source.id)).isAnswered)
        XCTAssertEqual(actions.prayer(source.id)?.details?.category, "personal")
        XCTAssertEqual(try actions.context.fetchCount(FetchDescriptor<HistoryEvent>()), count)
    }

    func testObsoleteExportWorkersCannotPublishOrClearNewPreparation() {
        var preparation = PrayerUIExport.Preparation()
        let unredacted = preparation.begin()
        preparation.invalidate() // Changing reviewed redactions also clears existing PDF/document.
        let redacted = preparation.begin()
        XCTAssertFalse(preparation.finish(unredacted))
        XCTAssertTrue(preparation.making, "An obsolete success/error must not clear the current worker")
        XCTAssertTrue(preparation.finish(redacted)); XCTAssertFalse(preparation.making)
        let closedSheet = preparation.begin(); preparation.invalidate()
        XCTAssertFalse(preparation.finish(closedSheet), "Dismissal must cancel file/print publication too")
    }

    func testImportedOldRequestUsesOriginalDayAndUnknownDatesHaveExplicitFallback() throws {
        let item = try add("imported-old")
        var value = PrayerUI.request(item); value.createdOn = "2020-01-15"
        try actions.setPrayerDetails(try XCTUnwrap(item.flag), value)
        let imported = try XCTUnwrap(actions.prayer(item.id))
        let now = try XCTUnwrap(PrayerUI.date("2026-10-13", zone: "UTC"))
        let age = PrayerUI.retentionAge(imported, zone: "UTC")
        XCTAssertEqual(age.originalDay, "2020-01-15")
        XCTAssertTrue(PrayerUI.isOlder(age, thanMonths: 12, now: now, zone: "UTC"))
        var unknown = imported; unknown.details?.createdOn = "2020-02-31"
        let fallback = PrayerUI.retentionAge(unknown, zone: "UTC")
        XCTAssertNil(fallback.originalDay); XCTAssertEqual(fallback.date, unknown.since)
        XCTAssertTrue(fallback.label.contains("Original request day unknown"))
        unknown.details?.createdOn = nil
        XCTAssertEqual(PrayerUI.retentionAge(unknown, zone: "UTC").date, unknown.since)
    }

    func testForecastRefreshUsesNewPrayerEvidenceAndNeverWritesHands() throws {
        try actions.setPrayerSettings(timeZoneID: "UTC", quota: 1)
        let first = try add("forecast-first"), second = try add("forecast-second")
        try actions.prayed(prayerUID: first.id, on: "2026-10-01")
        try actions.prayed(prayerUID: second.id, on: "2026-10-02")
        let items = actions.prayers(), settings = actions.prayerSettings()
        let initial = try PrayerUI.weekForecast(actions, items: items, events: actions.prayerEvents(), heads: [:], startingOn: "2026-10-13", settings: settings)
        XCTAssertEqual(initial.count, 7); XCTAssertEqual(initial.first?.entries.first?.id, first.id)
        try actions.prayed(prayerUID: first.id, on: "2026-10-12")
        let updated = try PrayerUI.weekForecast(actions, items: items, events: actions.prayerEvents(), heads: [second.id: ["a", "b"]], startingOn: "2026-10-13", settings: settings)
        XCTAssertEqual(updated.first?.entries.first?.id, second.id); XCTAssertTrue(updated.first?.hasConflicts == true)
        XCTAssertEqual(initial.first?.entries.first?.id, first.id, "An earlier immutable snapshot stays unchanged")
        XCTAssertTrue(try actions.context.fetch(FetchDescriptor<PrayerHand>()).isEmpty)
    }

    func testIndexedForecastEvidenceExcludesRemovedSameDayAndFutureEvents() throws {
        let item = try add("forecast-index")
        for day in ["2026-10-01", "2026-10-10", "2026-10-13", "2026-10-20"] { try actions.prayed(prayerUID: item.id, on: day) }
        let removed = try XCTUnwrap(actions.prayerEvents().first { $0.on == "2026-10-10" })
        try actions.removePrayerEvent(removed)
        let index = PrayerUI.PrayerEvidenceIndex(actions.prayerEvents())
        XCTAssertEqual(index.lastPrayed(item.id, before: "2026-10-13"), "2026-10-01")
        XCTAssertEqual(index.lastPrayed(item.id, before: "2026-10-14"), "2026-10-13")
        XCTAssertNil(index.lastPrayed("missing", before: "2026-10-13"))
        XCTAssertNil(index.lastPrayed(item.id, before: "2026-10-01"))
    }

    func testBothGeneratedAppTargetsDescribeExplicitMicrophoneAndSpeechUse() throws {
        let native = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for path in ["WordsOfLife/iOS/Info.plist", "build/WordsOfLifeMac-Info.plist"] {
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: native.appendingPathComponent(path)), format: nil) as? [String: Any]
            for key in ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"] {
                let description = try XCTUnwrap(plist?[key] as? String, "\(path) must configure \(key)")
                XCTAssertTrue(description.contains("explicitly dictate on this device"))
                XCTAssertTrue(description.contains("draft you review"))
            }
        }
    }

}
