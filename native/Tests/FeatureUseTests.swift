import SwiftData
import XCTest

@MainActor
final class FeatureUseTests: SchemaWaveTestCase {
    var usageContainer: ModelContainer!
    let monday = ISO8601DateFormatter().date(from: "2026-10-26T12:00:00Z")!

    override func setUp() async throws {
        try await super.setUp()
        usageContainer = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    override func tearDown() async throws { FeatureUse.recorder = nil; try await super.tearDown() }

    func recorder(device: String = "device-a", kind: String = "mac", save: (() throws -> Void)? = nil) -> FeatureUseRecorder {
        FeatureUseRecorder(container: usageContainer, deviceID: device, deviceKind: kind,
                           timeZone: TimeZone(identifier: "America/Los_Angeles")!, save: save)
    }

    func counts() throws -> [FeatureUse] {
        try ModelContext(usageContainer).fetch(FetchDescriptor<FeatureUse>()).filter { $0.featureID != FeatureUse.countingStartID }
    }

    func testFeatureUseIsInTheSingleStudySchema() { XCTAssertTrue(StudySchema.models.contains { $0 == FeatureUse.self }) }

    func testThreeUsesMakeOneRowOfThreeOnItsOwnDevice() async throws {
        let writer = recorder()
        for _ in 0..<3 { await writer.record(.compareTranslations, at: monday) }
        try await writer.flush()
        let rows = try counts(), row = try XCTUnwrap(rows.first)
        XCTAssertEqual(rows.count, 1); XCTAssertEqual(row.count, 3)
        XCTAssertEqual(row.uid, "compare.translations|device-a|2026-W44")
        XCTAssertEqual(row.deviceKind, "mac"); XCTAssertEqual(row.deviceID, "device-a")
    }

    func testDuplicateUIDUsesLargestCountEvenWhenSmallerCopyIsNewerAndExportsOnce() throws {
        let context = usageContainer.mainContext
        for count in [3, 2] {
            let row = FeatureUse(uid: "compare.translations|device-a|2026-W44", featureID: "compare.translations", deviceID: "device-a", deviceKind: "mac", bucket: "2026-W44", count: count)
            row.updatedAt = monday.addingTimeInterval(count == 2 ? 60 : 0); context.insert(row)
        }
        try context.save()
        let resolved = FeatureUse.resolved(try context.fetch(FetchDescriptor<FeatureUse>()))
        XCTAssertEqual(resolved.count, 1); XCTAssertEqual(resolved.first?.count, 3)
        let archive = try StudyExport.build(context)
        let rows = rows("feature_use", in: archive)
        XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows.first?["count"] as? Int, 3)
    }

    func testDistinctDevicesAddAndADeviceNeverChangesAnothersRow() async throws {
        let mac = recorder(), phone = recorder(device: "device-b", kind: "iphone")
        await mac.record(.compareTranslations, at: monday); try await mac.flush()
        await phone.record(.compareTranslations, at: monday); await phone.record(.compareTranslations, at: monday)
        try await phone.flush()
        let rows = try counts()
        XCTAssertEqual(rows.count, 2); XCTAssertEqual(rows.reduce(0) { $0 + $1.count }, 3)
        XCTAssertEqual(rows.first { $0.deviceID == "device-a" }?.count, 1)
        XCTAssertEqual(rows.first { $0.deviceID == "device-b" }?.count, 2)
    }

    func testLocalISOWeekBoundaryAndWeekYearStartNewRows() async throws {
        let writer = recorder()
        for instant in ["2026-11-02T07:59:59Z", "2026-11-02T08:00:00Z", "2027-01-01T12:00:00Z"] {
            await writer.record(.compareTranslations, at: ISO8601DateFormatter().date(from: instant)!)
        }
        try await writer.flush()
        XCTAssertEqual(Set(try counts().map(\.bucket)), ["2026-W44", "2026-W45", "2026-W53"])
    }

    func testFlushDoesNotSaveOrRollbackAnUnsavedMainContextEdit() async throws {
        let context = usageContainer.mainContext, note = Note(uid: "main-edit", anchor: try anchor(1))
        context.insert(note); try context.save(); note.title = "Still being edited"
        let writer = recorder(); await writer.record(.compareTranslations, at: monday); try await writer.flush()
        XCTAssertTrue(context.hasChanges); XCTAssertEqual(note.title, "Still being edited")
        let background = ModelContext(usageContainer)
        XCTAssertEqual(try background.fetch(FetchDescriptor<Note>()).first?.title, "")
        XCTAssertEqual(try counts().first?.count, 1)
    }

    func testFailedFlushKeepsMainContextEditAndReportsFailure() async throws {
        let context = usageContainer.mainContext, note = Note(uid: "main-edit", anchor: try anchor(1))
        context.insert(note); try context.save(); note.title = "Keep this pending"
        let writer = recorder(save: { throw CocoaError(.fileWriteUnknown) })
        await writer.record(.compareTranslations, at: monday)
        do { try await writer.flush(); XCTFail("The injected background save failure must be reported") } catch {}
        XCTAssertEqual(note.title, "Keep this pending"); XCTAssertTrue(context.hasChanges)
        XCTAssertEqual(try ModelContext(usageContainer).fetch(FetchDescriptor<Note>()).first?.title, "")
    }

    func testFailedFlushRetriesPendingIncrementsExactlyOnce() async throws {
        var attempts = 0
        let writer = recorder(save: {
            attempts += 1
            if attempts == 1 { throw CocoaError(.fileWriteUnknown) }
        })
        for _ in 0..<3 { await writer.record(.compareTranslations, at: monday) }
        do { try await writer.flush(); XCTFail("First background save should fail") } catch {}
        try await writer.flush(); try await writer.flush()
        XCTAssertEqual(try counts().first?.count, 3)
        XCTAssertEqual(try counts().count, 1)
    }

    func testUserNoteSaveCountsWithoutPersistingANoteID() async throws {
        let writer = recorder(); FeatureUse.recorder = writer
        let actions = StudyActions(context: usageContainer.mainContext)
        let note = try actions.newNote(anchor(1), body: "Private words must not be counted")
        try await writer.flush()
        let rows = try counts()
        XCTAssertEqual(rows.filter { $0.featureID == "note.save" }.reduce(0) { $0 + $1.count }, 1)
        XCTAssertFalse(rows.contains { $0.uid.contains(note.uid) || $0.featureID.contains("Private") })
        XCTAssertEqual(Set(Schema([FeatureUse.self]).entities.first?.properties.map(\.name) ?? []),
                       ["uid", "featureID", "deviceID", "deviceKind", "bucket", "count", "updatedAt"])
    }

    func testClaudeAddNoteCountsOnlyClaudeAndDryRunCountsNothing() async throws {
        let writer = recorder(); FeatureUse.recorder = writer
        let reader = AppModel(library: library, context: usageContainer.mainContext, defaults: UserDefaults(suiteName: suite)!, keepsArchive: false)
        let object: [String: Any] = ["id": "count-op", "model": "test-model", "request": "Synthetic", "ops": [["op": "addNote", "passage": "Example 1:2", "body": "Synthetic"]]]
        var dry = object; dry["dryRun"] = true
        XCTAssertTrue(ClaudeOps.run(dry, name: "test", model: reader).problems.isEmpty)
        try await writer.flush(); XCTAssertTrue(try counts().isEmpty)
        XCTAssertTrue(ClaudeOps.run(object, name: "test", model: reader).problems.isEmpty)
        try await writer.flush()
        let rows = try counts()
        XCTAssertEqual(rows.filter { $0.featureID == "claude.addNote" }.reduce(0) { $0 + $1.count }, 1)
        XCTAssertFalse(rows.contains { $0.featureID.hasPrefix("note.") })
    }

    func testCountingStartsOncePerDeviceAndMarkerIsNeverExportedAsAFeature() async throws {
        let first = recorder(); await first.record(.compareTranslations, at: monday); try await first.flush()
        let restarted = recorder(); await restarted.record(.compareTranslations, at: monday.addingTimeInterval(86400)); try await restarted.flush()
        let all = try ModelContext(usageContainer).fetch(FetchDescriptor<FeatureUse>())
        XCTAssertEqual(all.filter { $0.featureID == FeatureUse.countingStartID }.count, 1)
        let archive = try StudyExport.build(usageContainer.mainContext)
        XCTAssertFalse(rows("feature_use", in: archive).contains { ($0["feature_id"] as? String) == FeatureUse.countingStartID })
        XCTAssertEqual(rows("feature_use", in: archive).count, 1)
    }

    func testFeatureUseArchiveVerifiedFreshRestore() async throws {
        let writer = recorder(); await writer.record(.compareTranslations, at: monday); try await writer.flush()
        let archive = try StudyExport.data(usageContainer.mainContext), fresh = try freshContainer()
        let report = try WebImport.run(archive, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
        let exported = try StudyExport.build(fresh.mainContext)
        XCTAssertEqual(rows("feature_use", in: exported).first?["count"] as? Int, 1)
    }
}
