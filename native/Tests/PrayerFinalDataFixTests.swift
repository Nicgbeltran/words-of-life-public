import Foundation
import SwiftData
import XCTest

extension ClaudeOpsTests {
    private func dataFixRunner(_ model: AppModel) -> ClaudeOps {
        ClaudeOps(model: model, id: "final-data", author: "The author", modelName: "local",
                  request: "Check synthetic prayer data fixes", sources: [])
    }

    func testDataUpdateOpsProjectNativeCorrectionsAndKeepOneImmutableOriginal() throws {
        let model = makeModel(), actions = model.actions
        let flag = try actions.addPrayer(title: "Example", body: "Synthetic request", uid: "data-request")
        let item = try XCTUnwrap(actions.prayer(flag.uid))
        let original = try actions.updatePrayer(item, on: "2026-10-11", text: "Original development", uid: "data-update")
        let native = try actions.amendPrayerUpdate(original.uid, .init(on: "2026-10-12", text: "Native correction"), from: nil)
        let remove: [String: Any] = ["op": "prayer", "action": "removeUpdate", "prayer": flag.uid, "update": original.uid]
        let restore: [String: Any] = ["op": "prayer", "action": "restoreUpdate", "prayer": flag.uid, "update": original.uid]
        XCTAssertEqual(run([remove], model).outcomes.map(\.status), ["did"])
        XCTAssertTrue(try actions.prayerDevelopments(flag.uid).isEmpty)
        XCTAssertEqual(run([remove], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(run([restore], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(try actions.prayerDevelopments(flag.uid).first?.text, "Native correction")

        var edit: [String: Any] = ["op": "prayer", "action": "editUpdate", "prayer": flag.uid, "update": original.uid,
            "on": "2026-10-13", "text": "Reviewed correction", "baseTextHash": ClaudeOps.prayerDigest(original.on + "\u{0}" + original.text)]
        XCTAssertFalse(run([edit], model).problems.isEmpty, "The original hash cannot replace a corrected head")
        edit["baseTextHash"] = ClaudeOps.prayerDigest("2026-10-12\u{0}Native correction")
        let before = try ClaudeOps.prayerJSON(Prayers.exportRows(model.context))
        XCTAssertEqual(run([edit, remove, restore], model, dryRun: true).outcomes.map(\.status), ["would", "would", "would"])
        XCTAssertEqual(try ClaudeOps.prayerJSON(Prayers.exportRows(model.context)), before)
        let report = run([edit, remove, restore], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did", "did"])
        XCTAssertEqual(report.outcomes.first?.made["update"], original.uid)
        XCTAssertEqual(try actions.prayerDevelopments(flag.uid), [.init(on: "2026-10-13", text: "Reviewed correction")])
        XCTAssertEqual(actions.fetch(PrayerUpdate.self).count, 1)
        XCTAssertEqual(original.text, "Original development")
        XCTAssertEqual(original.on, "2026-10-11")
        XCTAssertNil(original.removedAt)
        let versions = try actions.prayerVersions(PrayerUpdateAmendment.self, targetUID: original.uid)
        XCTAssertEqual(versions.count, 6)
        XCTAssertTrue(versions.contains { $0.uid == native.uid })
        XCTAssertEqual(run([edit], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(run([remove, edit], model).outcomes.map(\.status), ["did", "skip"])
        XCTAssertTrue(try actions.prayerDevelopments(flag.uid).isEmpty, "Replaying an edit never restores a removed head")
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        XCTAssertTrue(actions.fetch(PrayerEvent.self).isEmpty)
    }

    func testDataReviewedUpdateFailuresRollBackVersionsHistoryAndLeaveUnrelatedEditsAlone() throws {
        let model = makeModel(), actions = model.actions
        let flag = try actions.addPrayer(title: "Example", body: "Synthetic request", uid: "data-rollback")
        let original = try actions.updatePrayer(XCTUnwrap(actions.prayer(flag.uid)), on: "2026-10-11", text: "Original")
        let native = try actions.amendPrayerUpdate(original.uid, .init(on: "2026-10-12", text: "Kept correction"), from: nil)
        enum Failure: Error { case save }
        let failing = StudyActions(context: model.context, prayerSave: { _ in throw Failure.save })
        for operation in ["edit", "remove", "restore"] {
            if operation == "restore" { try actions.removeReviewedPrayerUpdate(original.uid, prayerUID: flag.uid, restore: false) }
            let snapshot = try ClaudeOps.prayerJSON(Prayers.exportRows(model.context))
            let historyCount = actions.fetch(HistoryEvent.self).count
            if operation == "edit" {
                XCTAssertThrowsError(try failing.amendReviewedPrayerUpdate(original, uid: "failed-edit", on: "2026-10-13", text: "Unsaved correction", expectedHeads: [native.uid]))
            } else {
                XCTAssertThrowsError(try failing.removeReviewedPrayerUpdate(original.uid, prayerUID: flag.uid, restore: operation == "restore"))
            }
            XCTAssertFalse(model.context.hasChanges)
            XCTAssertEqual(try ClaudeOps.prayerJSON(Prayers.exportRows(model.context)), snapshot)
            XCTAssertEqual(actions.fetch(HistoryEvent.self).count, historyCount)
            let unrelated = PrayerUpdate(uid: "unrelated-" + operation, prayerUID: flag.uid, on: "2026-10-13", text: "Unrelated saved writing")
            model.context.insert(unrelated); try model.context.save()
            XCTAssertEqual(try actions.prayerVersions(PrayerUpdateAmendment.self, targetUID: original.uid).count, operation == "restore" ? 2 : 1)
            XCTAssertNil(original.removedAt)
        }
        let pending = PrayerUpdate(prayerUID: flag.uid, on: "2026-10-13", text: "Pending unrelated writing")
        model.context.insert(pending)
        XCTAssertThrowsError(try failing.removeReviewedPrayerUpdate(original.uid, prayerUID: flag.uid, restore: true))
        XCTAssertTrue(model.context.hasChanges, "A refused boundary must not roll back someone else's pending writing")
        try model.context.save()
        XCTAssertTrue(actions.fetch(PrayerUpdate.self).contains { $0.uid == pending.uid })
    }

    func testDataLegacyUpdateOpsRefuseConflictingOrChangedObservedHeads() throws {
        let model = makeModel(), actions = model.actions
        let flag = try actions.addPrayer(title: "Example", body: "Synthetic request")
        let original = try actions.updatePrayer(XCTUnwrap(actions.prayer(flag.uid)), on: "2026-10-11", text: "Original")
        let base = try actions.amendPrayerUpdate(original.uid, .init(on: "2026-10-12", text: "Base"), from: nil)
        let one = try actions.amendPrayerUpdate(original.uid, .init(on: "2026-10-13", text: "Device A"), from: base.uid)
        XCTAssertThrowsError(try actions.removeReviewedPrayerUpdate(original.uid, prayerUID: flag.uid, restore: false, expectedHeads: [base.uid]))
        let two = try actions.amendPrayerUpdate(original.uid, .init(on: "2026-10-13", text: "Device B"), from: base.uid)
        let snapshot = try ClaudeOps.prayerJSON(Prayers.exportRows(model.context))
        for action in ["editUpdate", "removeUpdate", "restoreUpdate"] {
            let op: [String: Any] = ["op": "prayer", "action": action, "prayer": flag.uid, "update": original.uid,
                "text": "Unreviewed replacement", "baseTextHash": ClaudeOps.prayerDigest("2026-10-13\u{0}Device B")]
            XCTAssertFalse(run([op], model).problems.isEmpty)
        }
        XCTAssertEqual(Set(try actions.prayerVersionHeads(PrayerUpdateAmendment.self, targetUID: original.uid).map(\.uid)), [one.uid, two.uid])
        XCTAssertEqual(try ClaudeOps.prayerJSON(Prayers.exportRows(model.context)), snapshot)
    }

    func testDataExactReviewAndReopenFollowAuthoritativeStateForEveryPrayerKind() throws {
        let model = makeModel(), actions = model.actions
        for kind in ["request", "typed", "ink"] {
            let uid = "data-state-" + kind
            let noteUID = kind == "typed" ? try actions.newNote(anchor(1), body: "Prayer: Synthetic typed").uid : kind == "request" ? "" : "missing-source"
            let flag = QuestionFlag(uid: uid, kind: kind, noteUID: noteUID, purpose: .prayer)
            flag.label = "Synthetic " + kind; flag.prayerState = "active"; flag.answer = "Stale mirror"
            let details = PrayerDetails(uid: uid); details.body = "Synthetic request"
            let answer = PrayerSchema.Answer(prayerUID: uid, on: "2026-10-11", text: "Episode words")
            let episode = PrayerAnswerEpisode(uid: uid + "/episode", targetUID: uid, payloadJSON: try PrayerSchema.json(answer))
            let revision = PrayerAnswerRevision(uid: uid + "/answer-edit", targetUID: episode.uid, baseUID: episode.uid,
                payloadJSON: try PrayerSchema.json(PrayerSchema.Answer(prayerUID: uid, on: "2026-10-12", text: "Revised answer")))
            let state = PrayerStateChange(uid: uid + "/answered", targetUID: uid,
                payloadJSON: try PrayerSchema.json(PrayerSchema.State(state: "answered", on: "2026-10-11", answerEpisodeUID: episode.uid)))
            model.context.insert(flag); model.context.insert(details); model.context.insert(episode)
            model.context.insert(revision); model.context.insert(state); try model.context.save()
            let exact = try XCTUnwrap(actions.reviewPrayer(uid))
            XCTAssertTrue(exact.isAnswered)
            XCTAssertEqual(exact.answer, "Revised answer")
            XCTAssertEqual(exact.prayerAnsweredOn, "2026-10-12")
            let bulk = try XCTUnwrap(actions.prayer(uid))
            XCTAssertEqual(exact.historyState, bulk.historyState)
            let report = run([["op": "prayer", "action": "reopen", "prayer": uid]], model)
            XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
            XCTAssertEqual(report.outcomes.map(\.status), ["did"])
            XCTAssertFalse(try XCTUnwrap(actions.prayer(uid)).isAnswered)
            XCTAssertEqual(try XCTUnwrap(actions.reviewPrayer(uid)).answer, "Revised answer")
            XCTAssertEqual(run([["op": "prayer", "action": "reopen", "prayer": uid]], model).outcomes.map(\.status), ["skip"])
        }
    }

    func testDataImportMetadataReviewTokenIncludesCurrentAnswerVersionsDespiteStaleMirrors() throws {
        let model = makeModel(), actions = model.actions, uid = "data-metadata"
        var payload: [String: Any] = ["op": "importPrayer", "uid": uid, "label": "Example", "body": "Synthetic words", "status": "active", "category": "personal"]
        func sourced(_ input: [String: Any]) throws -> [String: Any] {
            var result = input
            result["source"] = ["sourcePath": "Prayer/Requests/Example.md", "fragmentKey": "request",
                                "contentHash": ClaudeOps.prayerDigest(try ClaudeOps.prayerJSON(input))]
            return result
        }
        XCTAssertTrue(run([try sourced(payload)], model).problems.isEmpty)
        let receipt = try XCTUnwrap(actions.fetch(PrayerImportItem.self).first)
        let flag = try XCTUnwrap(actions.questionFlag(uid))
        try actions.answer(XCTUnwrap(actions.prayer(uid)), text: "Original answer", on: .some("2026-10-11"), at: nil)
        let episode = try XCTUnwrap(actions.prayerAnswerEpisodes(uid).first)
        _ = try actions.editPrayerAnswer(episodeUID: episode.uid, on: "2026-10-12", text: "Revised answer", from: episode.uid)
        flag.prayerState = "active"; flag.answer = "Stale mirror"; flag.prayerAnsweredOn = nil; flag.answeredAt = nil
        try model.context.save()
        let current = try XCTUnwrap(actions.prayer(uid)), runner = dataFixRunner(model)
        let authoritative = ClaudeOps.PrayerOpValue(uid: uid, kind: current.kind, request: Prayers.request(for: current),
            state: PrayerWU2.state(current), answer: current.answer, answeredOn: current.prayerAnsweredOn, removed: false, hasDetails: true)
        let expected = try runner.prayerReviewToken(authoritative)
        XCTAssertEqual(try runner.prayerReviewToken(for: uid), expected)
        payload["category"] = "church"
        let op: [String: Any] = ["op": "acceptPrayerImport", "payload": try sourced(payload), "previousHash": receipt.contentHash,
            "base": try XCTUnwrap(receipt.lastImportedRevisionUID), "fields": ["category"], "expected": expected]
        let report = run([op], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did"])
        XCTAssertEqual(actions.prayer(uid)?.details?.category, "church")
        XCTAssertEqual(actions.prayer(uid)?.answer, "Revised answer")
        XCTAssertEqual(actions.prayer(uid)?.prayerAnsweredOn, "2026-10-12")
        XCTAssertTrue(try XCTUnwrap(actions.prayer(uid)).isAnswered)
    }
}
