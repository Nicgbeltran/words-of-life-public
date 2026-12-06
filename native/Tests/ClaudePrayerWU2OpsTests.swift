import Foundation
import SwiftData
import XCTest

extension ClaudeOpsTests {
    private func wu2Payload<T: Encodable>(_ value: T) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(PrayerSchema.json(value).utf8)) as? [String: Any])
    }
    private func wu2Version<T: Encodable>(_ name: String, _ value: T, id: String, extra: [String: Any] = [:]) throws -> [String: Any] {
        ["op": name, "versionUID": id, "observed": [String](), "payload": try wu2Payload(value)].merging(extra) { _, new in new }
    }
    func testWU2OpsCoverPersonSessionScheduleAndViewWithReadonlyPreflightAndRetry() throws {
        let model = makeModel(), person = "10000000-0000-4000-8000-000000000008"
        let ops: [[String: Any]] = [
            ["op": "prayer", "action": "add", "uid": "wu2-request", "title": "Made up request", "body": "Made up words"],
            try wu2Version("prayerPerson", PrayerSchema.PersonCard(personUID: person, name: "Made up Robin", dailyEnabled: true), id: "card-one"),
            try wu2Version("prayerSession", PrayerSchema.Addition(on: "2026-10-13", prayerUID: "wu2-request", title: "Frozen manual label"), id: "addition-one"),
            try wu2Version("prayerSession", PrayerSchema.Addition(on: "2026-10-13", personUID: person, title: "Frozen person label"), id: "addition-person"),
            try wu2Version("prayerSchedule", PrayerSchema.Schedule(weekdays: [2, 4], startsOn: "2026-10-13"), id: "schedule-one", extra: ["prayer": "wu2-request"]),
            try wu2Version("prayerView", PrayerSchema.NamedView(name: "Evening", definition: ["status": "active", "group": "none"]), id: "view-one", extra: ["uid": "evening-view"])
        ]
        let dry = run(ops, model, dryRun: true)
        XCTAssertTrue(dry.problems.isEmpty, "\(dry.problems)")
        XCTAssertTrue(model.actions.prayers().isEmpty)
        XCTAssertTrue(try model.actions.prayerVersions(PrayerSchedule.self).isEmpty)
        let result = run(ops, model)
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        XCTAssertEqual(try model.actions.prayerSessionAdditions(on: "2026-10-13").count, 2)
        XCTAssertEqual(try model.actions.prayerWU2People().first?.heads.first?.value.personUID, person)
        XCTAssertEqual(try model.actions.prayerWU2Views().first?.heads.first?.value.name, "Evening")
        XCTAssertTrue(try model.actions.resolvedPrayerEvents().isEmpty)
        XCTAssertEqual(run(ops, model).outcomes.map(\.status), Array(repeating: "skip", count: ops.count))
        var changed = ops[1]; changed["payload"] = try wu2Payload(PrayerSchema.PersonCard(personUID: person, name: "Changed words"))
        XCTAssertFalse(run([changed], model).problems.isEmpty)
        XCTAssertEqual(try model.actions.prayerVersions(PrayerPersonCard.self).count, 1)
    }
    func testWU2OpsNoteOnlyParentAndInvalidPayloadRollBackBeforeAnyOp() throws {
        let model = makeModel()
        _ = try model.actions.newNote(anchor(1), body: "Prayer: Made up note request")
        let item = try XCTUnwrap(model.actions.prayers().first)
        let schedule = try wu2Version("prayerSchedule", PrayerSchema.Schedule(weekdays: [3]), id: "note-schedule", extra: ["prayer": item.id])
        let bad = try wu2Version("prayerSchedule", PrayerSchema.Schedule(weekdays: [8]), id: "bad-schedule", extra: ["prayer": item.id])
        XCTAssertFalse(run([schedule, bad], model).problems.isEmpty)
        XCTAssertNil(model.actions.questionFlag(item.id)); XCTAssertNil(model.actions.prayerDetails(item.id))
        let result = run([schedule], model)
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        XCTAssertEqual(model.actions.prayerDetails(item.id)?.dailyEnabled, true)
        XCTAssertTrue(try model.actions.resolvedPrayerEvents().isEmpty)
    }
    func testWU2OpsRequireComparedHeadsAndResolveOnlyExplicitViewVersions() throws {
        let model = makeModel(), a = model.actions
        let base = try a.savePrayerView(uid: "view", .init(name: "Base", definition: [:]), from: nil)
        let one = try a.savePrayerView(uid: "view", .init(name: "Device A", definition: [:]), from: base.uid)
        let two = try a.savePrayerView(uid: "view", .init(name: "Device B", definition: [:]), from: base.uid)
        var op = try wu2Version("prayerView", PrayerSchema.NamedView(name: "Compared", definition: [:]), id: "resolved", extra: ["uid": "view", "base": one.uid, "observed": [one.uid]])
        XCTAssertFalse(run([op], model).problems.isEmpty)
        op["observed"] = [one.uid, two.uid]
        XCTAssertFalse(run([op], model).problems.isEmpty)
        op["resolving"] = [one.uid, two.uid]
        XCTAssertTrue(run([op], model).problems.isEmpty)
        XCTAssertEqual(try a.prayerVersionHeads(PrayerNamedView.self, targetUID: "view").map(\.uid), ["resolved"])
        var removal = try wu2Version("prayerView", PrayerSchema.NamedView(name: "Compared", definition: [:], removed: true), id: "removed-view", extra: ["uid": "view", "base": "resolved", "observed": ["resolved"]])
        XCTAssertTrue(run([removal], model).problems.isEmpty)
        removal["versionUID"] = "stale-removal"
        XCTAssertFalse(run([removal], model).problems.isEmpty)
        XCTAssertEqual(try a.prayerVersions(PrayerNamedView.self, targetUID: "view").count, 5)
    }
    func testWU2DraftApplicationAndReceiptAreAtomicAndColdReplaySafe() throws {
        let model = makeModel(), a = model.actions
        var envelope = PrayerUIDraft(id: "continued-draft", kind: "add")
        envelope.request = .init(title: "Reviewed request", body: "Reviewed synthetic writing")
        let publish = try wu2Version("prayerDraft", PrayerWU2.draftPayload(envelope), id: "draft-one", extra: ["uid": envelope.id])
        XCTAssertTrue(run([publish], model).problems.isEmpty)
        let apply: [String: Any] = ["op": "prayerDraft", "action": "apply", "uid": envelope.id, "base": "draft-one", "observed": ["draft-one"], "versionUID": "draft-applied",
            "change": ["op": "prayer", "action": "add", "uid": "reviewed-request", "title": envelope.request.title, "body": envelope.request.body]]
        var injected = a
        injected.prayerSave = { _ in throw StudyActions.Problem.message("Injected transaction failure") }
        XCTAssertThrowsError(try injected.prayerTransaction {
            let result = run([apply], model)
            XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        })
        XCTAssertTrue(a.prayers().isEmpty)
        XCTAssertEqual(try a.prayerVersionHeads(PrayerWritingDraft.self, targetUID: envelope.id).map(\.uid), ["draft-one"])
        XCTAssertTrue(run([apply], model, dryRun: true).problems.isEmpty)
        XCTAssertTrue(run([apply], model).problems.isEmpty)
        XCTAssertEqual(run([apply], model).outcomes.first?.status, "skip")
        XCTAssertEqual(a.prayers().count, 1)
        let created = try XCTUnwrap(a.prayer("reviewed-request"))
        var edited = Prayers.request(for: created); edited.body = "Later saved words"
        try a.editPrayerDetails(try XCTUnwrap(created.flag), edited, from: try XCTUnwrap(a.prayerHeads(created.id).first))
        XCTAssertEqual(run([apply], model).outcomes.first?.status, "skip")
        XCTAssertEqual(a.prayer(created.id)?.details?.body, "Later saved words")
        XCTAssertEqual(try a.prayerVersions(PrayerWritingDraft.self, targetUID: envelope.id).count, 2)
        XCTAssertTrue(try a.resolvedPrayerEvents().isEmpty)
    }
    func testWU2AnswerRestEndingsAndThanksgivingKeepEarlierEpisodesAndEvidenceSeparate() throws {
        let model = makeModel(), a = model.actions
        let flag = try a.addPrayer(.init(title: "Request", body: "Made up words"))
        try a.answer(try XCTUnwrap(a.prayer(flag.uid)), text: "First answer", on: .some("2026-10-11"), at: nil)
        let first = try XCTUnwrap(a.prayerAnswerEpisodes(flag.uid).first)
        try a.reopen(try XCTUnwrap(a.prayer(flag.uid)))
        let rest: [String: Any] = ["op": "prayer", "action": "rest", "prayer": flag.uid, "until": "2026-10-20"]
        XCTAssertTrue(run([rest], model).problems.isEmpty)
        XCTAssertEqual(try a.prayerState(flag.uid)?.resumeOn, "2026-10-20")
        XCTAssertEqual(run([rest], model).outcomes.first?.status, "skip")
        try a.reopen(try XCTUnwrap(a.prayer(flag.uid)))
        try a.answer(try XCTUnwrap(a.prayer(flag.uid)), text: "Second answer", on: .some(nil), at: nil)
        let edit = try wu2Version("prayerAnswer", PrayerSchema.Answer(prayerUID: flag.uid, on: nil, text: "Corrected first"), id: "earlier-correction", extra: ["episode": first.uid, "base": first.uid, "observed": [first.uid]])
        XCTAssertTrue(run([edit], model).problems.isEmpty)
        XCTAssertEqual(run([edit], model).outcomes.first?.status, "skip")
        XCTAssertEqual(a.prayer(flag.uid)?.answer, "Second answer")
        let heads = try a.prayerVersionHeads(PrayerStateChange.self, targetUID: flag.uid).map(\.uid)
        let thanksgiving: [String: Any] = ["op": "prayerThanksgiving", "prayer": flag.uid, "title": "Thanks", "body": "Reviewed gratitude", "draftUID": "thanksgiving-op-receipt", "observed": heads]
        let result = run([thanksgiving], model)
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        let added = try XCTUnwrap(result.outcomes.first?.made["prayer"])
        XCTAssertEqual(a.prayer(added)?.details?.thanksgivingSourceUID, flag.uid)
        XCTAssertEqual(run([thanksgiving], model).outcomes.first?.status, "skip")
        for state in ["situation-changed", "no-longer-current"] {
            let current = try a.prayerVersionHeads(PrayerStateChange.self, targetUID: flag.uid).map(\.uid)
            let end: [String: Any] = ["op": "prayerEnding", "prayer": flag.uid, "observed": current, "payload": try wu2Payload(PrayerSchema.State(state: state, on: "2026-10-13", explanation: "Made up ending"))]
            XCTAssertTrue(run([end], model).problems.isEmpty)
            XCTAssertEqual(a.prayer(flag.uid)?.historyState, state)
            XCTAssertFalse(try XCTUnwrap(a.prayer(flag.uid)).isAnswered)
        }
        XCTAssertEqual(try a.prayerAnswerEpisodes(flag.uid).count, 2)
        XCTAssertTrue(try a.resolvedPrayerEvents().isEmpty)
    }
    func testWU2DevelopmentOpsKeepOriginalAndAppendRemovalRestoration() throws {
        let model = makeModel(), a = model.actions
        let flag = try a.addPrayer(.init(title: "Request", body: "Made up words"))
        let item = try XCTUnwrap(a.prayer(flag.uid))
        let original = try a.updatePrayer(item, on: "2026-10-12", text: "Original development", uid: "original-development")
        let edit = try wu2Version("prayerDevelopment", PrayerSchema.Development(on: "2026-10-13", text: "Reviewed correction"), id: "amendment-one", extra: ["update": original.uid])
        XCTAssertTrue(run([edit], model, dryRun: true).problems.isEmpty)
        XCTAssertTrue(try a.prayerVersions(PrayerUpdateAmendment.self).isEmpty)
        XCTAssertTrue(run([edit], model).problems.isEmpty)
        XCTAssertEqual(run([edit], model).outcomes.first?.status, "skip")
        let remove = try wu2Version("prayerDevelopment", PrayerSchema.Development(on: "2026-10-13", text: "Reviewed correction", removed: true), id: "amendment-remove", extra: ["update": original.uid, "base": "amendment-one", "observed": ["amendment-one"]])
        let restore = try wu2Version("prayerDevelopment", PrayerSchema.Development(on: "2026-10-13", text: "Reviewed correction"), id: "amendment-restore", extra: ["update": original.uid, "base": "amendment-remove", "observed": ["amendment-remove"]])
        let result = run([remove, restore], model)
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        XCTAssertEqual(original.text, "Original development"); XCTAssertNil(original.removedAt)
        XCTAssertEqual(try a.prayerVersions(PrayerUpdateAmendment.self).count, 3)
        XCTAssertEqual(try a.prayerDevelopments(item.id).first?.text, "Reviewed correction")
        XCTAssertTrue(try a.resolvedPrayerEvents().isEmpty)
    }

    func testWU2DraftKeepsOriginalEditIdentityAndBatchRejectsUnobservedFutureState() throws {
        let model = makeModel(), a = model.actions
        let flag = try a.addPrayer(.init(title: "Original", body: "Original synthetic words"))
        let base = try XCTUnwrap(a.prayerHeads(flag.uid).first)
        var envelope = PrayerUIDraft(id: "edit-continuation", kind: "edit", prayerUID: flag.uid, baseUID: base.uid)
        envelope.request = .init(title: "Original", body: "Kept draft words")
        let publish = try wu2Version("prayerDraft", PrayerWU2.draftPayload(envelope), id: "edit-draft-version", extra: ["uid": envelope.id])
        XCTAssertTrue(run([publish], model).problems.isEmpty)
        let wrong: [String: Any] = ["op": "prayerDraft", "action": "apply", "uid": envelope.id, "base": "edit-draft-version", "observed": ["edit-draft-version"], "versionUID": "wrong-application",
            "change": ["op": "prayer", "action": "add", "uid": "another-request", "title": "Another", "body": envelope.request.body]]
        XCTAssertFalse(run([wrong], model).problems.isEmpty)
        XCTAssertNil(a.prayer("another-request")); XCTAssertEqual(a.prayer(flag.uid)?.details?.body, "Original synthetic words")
        XCTAssertEqual(try a.prayerVersionHeads(PrayerWritingDraft.self, targetUID: envelope.id).map(\.uid), ["edit-draft-version"])
        let rest: [String: Any] = ["op": "prayer", "action": "rest", "prayer": flag.uid, "until": "2026-10-20"]
        let end: [String: Any] = ["op": "prayerEnding", "prayer": flag.uid, "observed": [String](), "payload": try wu2Payload(PrayerSchema.State(state: "no-longer-current", on: "2026-10-13", explanation: "Reviewed ending"))]
        XCTAssertFalse(run([rest, end], model).problems.isEmpty)
        XCTAssertFalse(try XCTUnwrap(a.prayer(flag.uid)).isResting)
        XCTAssertTrue(try a.prayerVersions(PrayerStateChange.self, targetUID: flag.uid).isEmpty)
        XCTAssertTrue(try a.resolvedPrayerEvents().isEmpty)
    }

}
