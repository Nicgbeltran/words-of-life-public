import XCTest
import SwiftData

@MainActor
final class PrayerWUMergeTests: XCTestCase {
    // Retain the container for the whole test: its mainContext alone does not keep the
    // in-memory store alive after a factory returns, and the first fetch then traps.
    private var container: ModelContainer!
    private var actions: StudyActions!

    override func setUpWithError() throws {
        container = try ModelContainer(for: Schema(StudySchema.models),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
    }

    override func tearDownWithError() throws {
        actions = nil
        container = nil
    }

    private func add(_ actions: StudyActions) throws -> Prayers.Details {
        var request = Prayers.Request(title: "Made-up recovery", body: "Made-up prayer words")
        request.subjectKind = "person"; request.personName = "Robin Example"
        request.personUID = "00000000-0000-4000-8000-000000000001"
        try actions.addPrayer(request, uid: "merge-request")
        return try XCTUnwrap(actions.prayerDetails("merge-request"))
    }

    func testRecoveredAssociationRetainsOriginalBaselineAndRejectsNewIdentity() throws {
        let original = try add(actions)
        var draft = PrayerUIDraft(kind: "link", prayerUID: original.uid)
        try draft.keepAssociationBaseline(original)
        draft.fields["personName"] = "Robin Renamed"
        draft.fields["daily"] = "false"
        let recovered = try JSONDecoder().decode(PrayerUIDraft.self, from: JSONEncoder().encode(draft))

        try actions.setPrayerAssociation(original.uid,
                                         person: .init(uid: "00000000-0000-4000-8000-000000000002", name: "Avery Example"),
                                         from: original)
        let current = try XCTUnwrap(actions.prayerDetails(original.uid))
        let base = try XCTUnwrap(recovered.associationBaseline(over: current))
        XCTAssertEqual(base.personUID, original.personUID)
        XCTAssertEqual(base.personName, original.personName)
        XCTAssertThrowsError(try actions.setPrayerAssociation(original.uid,
                                                              person: .init(uid: base.personUID, name: "Robin Renamed"),
                                                              dailyEnabled: false, from: base))
        XCTAssertEqual(actions.prayerDetails(original.uid)?.personName, "Avery Example")
        XCTAssertEqual(actions.prayerDetails(original.uid)?.dailyEnabled, true)
    }

    func testRecoveredRotationOffKeepsIdentityAndUnrelatedMetadata() throws {
        let original = try add(actions)
        var draft = PrayerUIDraft(kind: "link", prayerUID: original.uid)
        try draft.keepAssociationBaseline(original)
        var metadata = PrayerUI.request(try XCTUnwrap(actions.prayer(original.uid)))
        metadata.category = "world"
        try actions.setPrayerDetails(try XCTUnwrap(actions.prayer(original.uid)?.flag), metadata)
        let current = try XCTUnwrap(actions.prayerDetails(original.uid))
        let recovered = try JSONDecoder().decode(PrayerUIDraft.self, from: JSONEncoder().encode(draft))
        let base = try recovered.associationBaseline(over: current)
        try actions.setPrayerAssociation(original.uid,
                                         person: .init(uid: original.personUID, name: "Robin Renamed"),
                                         dailyEnabled: false, from: base)
        let saved = try XCTUnwrap(actions.prayerDetails(original.uid))
        XCTAssertEqual(saved.personUID, original.personUID)
        XCTAssertEqual(saved.personName, "Robin Renamed")
        XCTAssertFalse(saved.dailyEnabled)
        XCTAssertEqual(saved.category, "world")
    }

    func testRecoveredAbsentAssociationDoesNotAdoptNewCompanion() throws {
        var draft = PrayerUIDraft(kind: "link")
        try draft.keepAssociationBaseline(nil)
        let recovered = try JSONDecoder().decode(PrayerUIDraft.self, from: JSONEncoder().encode(draft))
        let current = try add(actions)
        XCTAssertNil(try recovered.associationBaseline(over: current))
        XCTAssertThrowsError(try actions.setPrayerAssociation(current.uid, person: .init(uid: nil, name: "Another Example"),
                                                              dailyEnabled: false, from: recovered.associationBaseline(over: current)))
        XCTAssertEqual(actions.prayerDetails(current.uid)?.personName, "Robin Example")
    }

    func testLegacyRecoveryRequiresDeliberateAssociationReview() throws {
        let current = try add(actions)
        let legacy = PrayerUIDraft(kind: "link", prayerUID: current.uid)
        XCTAssertThrowsError(try legacy.associationBaseline(over: current))
    }

    func testLegacyRecoveryCanSaveAfterDeliberateAssociationReview() throws {
        let current = try add(actions)
        var legacy = PrayerUIDraft(kind: "link", prayerUID: current.uid)
        legacy.fields["personName"] = "Robin Renamed"
        legacy.fields["personUID"] = current.personUID
        legacy.fields["daily"] = "false"
        XCTAssertThrowsError(try legacy.associationBaseline(over: current))

        // The editor's explicit review captures the current association, then keeps that
        // baseline with the writing if the app stops before Save association.
        try legacy.keepAssociationBaseline(current)
        let recovered = try JSONDecoder().decode(PrayerUIDraft.self, from: JSONEncoder().encode(legacy))
        let base = try recovered.associationBaseline(over: current)
        try actions.setPrayerAssociation(current.uid,
                                         person: .init(uid: recovered.fields["personUID"], name: "Robin Renamed"),
                                         dailyEnabled: false, from: base)
        let saved = try XCTUnwrap(actions.prayerDetails(current.uid))
        XCTAssertEqual(saved.personUID, current.personUID)
        XCTAssertEqual(saved.personName, "Robin Renamed")
        XCTAssertFalse(saved.dailyEnabled)
        XCTAssertEqual(actions.prayers().map(\.id), [current.uid])
    }
}
