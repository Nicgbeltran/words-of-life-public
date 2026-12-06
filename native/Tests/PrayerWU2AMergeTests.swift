import XCTest
import SwiftData

@MainActor
final class PrayerWU2AMergeTests: XCTestCase {
    private var container: ModelContainer!
    private var actions: StudyActions!
    private var folder: URL!
    override func setUpWithError() throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
        actions = nil; container = nil
    }
    func testExplicitContinuationAndAutosaveShareOneObservedGraphAndReceipt() throws {
        var draft = PrayerUIDraft(kind: "add")
        draft.request = .init(title: "Made up title", body: "Made up words")
        draft = try actions.publishPrayerUIDraft(draft)
        let autosave = PrayerDraftAutosave()
        try autosave.keep(&draft, actions: actions, folder: folder, flush: true, changed: {}, failed: { _ in XCTFail("Unexpected autosave failure") })
        XCTAssertEqual(try actions.prayerVersions(PrayerWritingDraft.self, targetUID: draft.id).count, 1)
        XCTAssertEqual(draft.syncedVersionUID, draft.fields["syncedBaseUID"])
        try autosave.finish(draft, actions: actions, disposition: "applied") {
            _ = try actions.addPrayer(draft.request, uid: "request/" + draft.id)
        }
        XCTAssertEqual(try actions.prayerVersions(PrayerWritingDraft.self, targetUID: draft.id).count, 2)
        XCTAssertThrowsError(try actions.finishPrayerUIDraft(draft, disposition: "applied"))
        try autosave.keep(&draft, actions: actions, folder: folder, flush: true, changed: {}, failed: { _ in XCTFail("A finished autosave must stay stopped") })
        XCTAssertEqual(try actions.prayerVersions(PrayerWritingDraft.self, targetUID: draft.id).count, 2)
        XCTAssertEqual(actions.prayers().count, 1)
    }
    func testLegacyContinuationPointerCanBeResumedAndComparedByBothAdapters() throws {
        var legacy = PrayerUIDraft(kind: "edit", prayerUID: "made-up-original", baseUID: "made-up-body-base")
        legacy.request = .init(title: "Made up", body: "Retained writing")
        let first = try actions.publishPrayerUIDraft(legacy)
        legacy.fields["syncedBaseUID"] = first.syncedHeadUID
        let pending = try XCTUnwrap(actions.prayerWU2Drafts().first?.heads.first)
        let restored = try PrayerWU2.recoveredDraft(pending, target: legacy.id)
        XCTAssertEqual(restored, first)
        XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: legacy.id).first?.draft, restored)
        XCTAssertTrue(PrayerSyncedDrafts.sameRecoveryWriting(legacy, restored))
        try actions.finishPrayerUIDraft(legacy, disposition: "dismissed")
        XCTAssertEqual(try actions.prayerWU2Drafts().first?.heads.first?.value.disposition, "dismissed")
    }
    func testCrossAdapterConflictsRequireComparisonAndPreserveIndependentWriting() throws {
        var draft = PrayerUIDraft(kind: "answer", prayerUID: "made-up-request")
        draft.fields["words"] = "Original words"
        draft = try actions.publishPrayerUIDraft(draft)
        var automatic = draft, explicit = draft
        automatic.fields["words"] = "Automatic branch"
        _ = try PrayerSyncedDrafts.keep(&automatic, actions: actions, folder: folder)
        explicit.fields["words"] = "Explicit branch"
        explicit = try actions.publishPrayerUIDraft(explicit)
        XCTAssertThrowsError(try PrayerSyncedDrafts.finish(automatic, actions: actions, disposition: "applied"))
        XCTAssertThrowsError(try actions.finishPrayerUIDraft(explicit, disposition: "dismissed"))
        let compared = try PrayerSyncedDrafts.versions(actions, id: draft.id)
        XCTAssertEqual(compared.count, 2)
        let resolved = try PrayerSyncedDrafts.resolve(explicit, compared: compared, actions: actions)
        XCTAssertEqual(resolved.syncedVersionUID, resolved.fields["syncedBaseUID"])
        var copy = automatic; copy.makeIndependentCopy()
        XCTAssertNotEqual(copy.id, automatic.id)
        XCTAssertNil(copy.syncedHeadUID)
        XCTAssertEqual(copy.fields["words"], "Automatic branch")
        try actions.finishPrayerUIDraft(resolved, disposition: "applied")
        XCTAssertTrue(actions.prayers().isEmpty)
    }
    func testMergedSessionDeduplicatesAliasesAndKeepsPersonEvidenceSeparate() throws {
        let old = Prayers.HandRow(id: "original", entry: .init(prayerUID: "old", title: "Frozen old label"), item: nil, isPrayed: false)
        let added = Prayers.HandRow(id: "manual/new", entry: .init(prayerUID: "new", title: "New label"), item: nil, isPrayed: false)
        let person = Prayers.HandRow(id: "person", entry: .init(prayerUID: "person-card/person", title: "Made up person"), item: nil, isPrayed: false)
        let merged: [String: Set<String>] = ["new": ["old", "new"]]
        let event = Prayers.Event(id: "old-evidence", rank: 0, prayerUID: "old", personUID: nil, on: "2026-10-13", evidence: "tap", createdAt: .now, updatedAt: .now, removedAt: nil)
        let rows = PrayerWU2.sessionRows(original: [old, person], additions: [added], on: "2026-10-13", events: [event], remaining: false, limit: 5, merged: merged)
        XCTAssertEqual(rows.map(\.id), ["original", "person"])
        let remaining = PrayerWU2.sessionRows(original: [old, person], additions: [added], on: "2026-10-13", events: [event], remaining: true, limit: 5, merged: merged)
        XCTAssertEqual(remaining.map(\.id), ["person"])
        XCTAssertEqual(old.entry.title, "Frozen old label")
    }
}
