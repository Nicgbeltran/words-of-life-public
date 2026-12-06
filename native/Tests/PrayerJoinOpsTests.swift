import SwiftData
import XCTest

extension ClaudeOpsTests {
    private var joinPerson: String { "00000000-0000-4000-8000-000000000003" }
    private func joinJSON<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
    private func joinPassage() throws -> PrayerSchema.Passage {
        try StudyActions.validatedPrayerPassage(.init(book: "Example", chapter: 1, verse: 1, endVerse: 2), library: library)
    }
    private func joinCapture(_ uid: String) throws -> [String: Any] {
        ["op": "prayerCapture", "uid": uid, "title": "Synthetic capture", "body": "Made-up words only",
         "subject": ["kind": "self"], "passage": try joinJSON(joinPassage())]
    }

    func testReviewedJoinOpsDryRunAndInvalidLaterOpChangeNothing() throws {
        let model = makeModel(), capture = try joinCapture("capture")
        XCTAssertTrue(run([capture], model, dryRun: true).problems.isEmpty)
        XCTAssertTrue(model.actions.fetch(QuestionFlag.self).isEmpty)
        let result = run([capture, ["op": "sharedReading", "value": [:], "base": NSNull(), "observed": []]], model)
        XCTAssertFalse(result.ran); XCTAssertFalse(result.problems.isEmpty)
        XCTAssertTrue(model.actions.fetch(PrayerPassageAttachment.self).isEmpty)
    }

    func testCaptureOpsKeepAllSubjectsAndRequesterSeparateFromVerseText() throws {
        let model = makeModel()
        for subject in ["person", "self", "topic"] {
            var op = try joinCapture(subject)
            op["subject"] = ["kind": subject, "personUID": joinPerson, "personName": "Synthetic recipient"]
            op["requestedBy"] = ["personUID": "00000000-0000-4000-8000-000000000004", "personName": "Synthetic requester"]
            let result = run([op], model)
            XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
            let details = try XCTUnwrap(model.actions.prayerDetails(subject))
            XCTAssertEqual(details.subjectKind, subject); XCTAssertEqual(details.body, "Made-up words only")
            XCTAssertEqual(details.requestedByName, "Synthetic requester")
            XCTAssertEqual(try model.actions.prayerPassageAttachments(subject).first?.passage, try joinPassage())
        }
        XCTAssertTrue(model.actions.fetch(PrayerEvent.self).isEmpty)
    }

    func testRoleOnlyOpsOnUnjoinedNoteRequireObservedRolesAndPreserveRotation() throws {
        let model = makeModel(), note = try model.actions.newNote(anchor(1), body: "Prayer: Synthetic words")
        let item = try XCTUnwrap(model.actions.prayers(of: note).first)
        var request = Prayers.request(for: item); request.subjectKind = "self"; request.requestedByUID = joinPerson; request.requestedByName = "Requester"
        var op: [String: Any] = ["op": "prayerRoles", "prayer": item.id, "roles": try joinJSON(Prayers.Roles(request)), "base": NSNull()]
        XCTAssertTrue(run([op], model).problems.isEmpty)
        XCTAssertFalse(try XCTUnwrap(model.actions.prayerDetails(item.id)).dailyEnabled)
        XCTAssertEqual(model.actions.prayerDetails(item.id)?.body, item.text)
        XCTAssertFalse(run([op], model).problems.isEmpty, "Nil baseline cannot overwrite joined roles")
        op["base"] = try joinJSON(Prayers.Roles(Prayers.request(for: try XCTUnwrap(model.actions.prayer(item.id)))))
        request.requestedByName = "Renamed requester"; op["roles"] = try joinJSON(Prayers.Roles(request))
        XCTAssertTrue(run([op], model).problems.isEmpty)
    }

    func testBoundaryOpsRetainTypedParentAndDistinctStatements() throws {
        let model = makeModel(), note = try model.actions.newNote(anchor(1), body: "Prayer: Synthetic words")
        let item = try XCTUnwrap(model.actions.prayers(of: note).first)
        let target = PrayerBoundaryTarget.make(prayerUID: item.id)
        let value = PrayerSchema.Boundary(statement: "No sharing", on: "2026-10-13", kinds: ["sharing"])
        let op: [String: Any] = ["op": "prayerBoundary", "target": target, "value": try joinJSON(value), "base": NSNull(), "observed": []]
        XCTAssertTrue(run([op], model).problems.isEmpty)
        _ = try model.actions.edit(note, from: model.actions.current(note), body: "Prayer: Changed synthetic words")
        XCTAssertEqual(try model.actions.activePrayerBoundaries(prayerUID: item.id, kind: "sharing", on: "2026-10-13").count, 1)
        let row = try XCTUnwrap(model.actions.prayerBoundarySnapshots().first)
        var removed = value; removed.removed = true
        let removal: [String: Any] = ["op": "prayerBoundary", "target": target, "value": try joinJSON(removed), "base": row.id, "observed": [row.id]]
        XCTAssertTrue(run([removal], model).problems.isEmpty)
        XCTAssertEqual(try model.actions.prayerVersions(PrayerDisclosureBoundary.self).count, 2)
        XCTAssertTrue(try model.actions.activePrayerBoundaries(prayerUID: item.id, kind: "sharing", on: "2026-10-13").isEmpty)
    }

    func testPassageOpsAppendFromObservedSourceVersionAndRejectStaleHeads() throws {
        let model = makeModel()
        XCTAssertTrue(run([try joinCapture("capture")], model).problems.isEmpty)
        let attachment = try XCTUnwrap(model.actions.prayerPassageAttachments("capture").first)
        try library.replace(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.replacingOccurrences(of: "First", with: "Changed").utf8))))
        let op: [String: Any] = ["op": "prayerPassage", "prayer": "capture", "passage": try joinJSON(joinPassage()), "base": attachment.versionUID, "observed": [attachment.versionUID]]
        XCTAssertTrue(run([op], model).problems.isEmpty)
        XCTAssertFalse(run([op], model).problems.isEmpty)
        XCTAssertEqual(model.actions.fetch(PrayerPassageAttachment.self).count, 2)
    }

    func testSharedReadingOpsWriteCompareRemoveRestoreWithoutSessionEvidence() throws {
        let model = makeModel()
        var value = PrayerSchema.SharedReading(agreementUID: "synthetic-agreement", personUIDs: [joinPerson], passage: try joinPassage(), writing: "Synthetic questions")
        var op: [String: Any] = ["op": "sharedReading", "value": try joinJSON(value), "base": NSNull(), "observed": []]
        XCTAssertTrue(run([op], model).problems.isEmpty)
        XCTAssertFalse(run([op], model).problems.isEmpty)
        for removed in [true, false] {
            let head = try XCTUnwrap(model.actions.sharedReadingSnapshots().first)
            value.removed = removed; op["value"] = try joinJSON(value); op["base"] = head.id; op["observed"] = [head.id]
            XCTAssertTrue(run([op], model).problems.isEmpty)
            XCTAssertEqual(try model.actions.sharedReadingSnapshots().first?.value.removed, removed)
        }
        XCTAssertEqual(model.actions.fetch(PrayerSharedReading.self).count, 3)
        XCTAssertTrue(model.actions.fetch(PrayerEvent.self).isEmpty)
        XCTAssertTrue(model.actions.fetch(QuestionFlag.self).isEmpty)
    }

    func testJoinOpsAcceptDocumentedOptionalRemovalFlags() throws {
        let model = makeModel()
        var capture = try joinCapture("defaults")
        var passage = try XCTUnwrap(capture["passage"] as? [String: Any]); passage.removeValue(forKey: "removed")
        capture["passage"] = passage
        XCTAssertTrue(run([capture], model).problems.isEmpty)
        let boundary: [String: Any] = ["op": "prayerBoundary", "target": PrayerBoundaryTarget.make(prayerUID: "defaults"),
                                       "value": ["statement": "Keep private", "on": "2026-10-13", "kinds": ["sharing"]],
                                       "base": NSNull(), "observed": []]
        XCTAssertTrue(run([boundary], model).problems.isEmpty)
        let reading: [String: Any] = ["op": "sharedReading", "value": ["agreementUID": "default-flags", "personUIDs": [joinPerson],
                                                                     "passage": passage, "writing": "Synthetic questions"],
                                     "base": NSNull(), "observed": []]
        XCTAssertTrue(run([reading], model).problems.isEmpty)
        XCTAssertEqual(try model.actions.sharedReadingSnapshots().first?.value.removed, false)
    }
}
