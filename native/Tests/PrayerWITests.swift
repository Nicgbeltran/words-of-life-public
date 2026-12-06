import Foundation
import SwiftData
import XCTest

extension ClaudeOpsTests {
    private func wiSource(_ payload: [String: Any]) throws -> [String: Any] {
        var value = payload
        value["source"] = ["sourcePath": "Prayer/Requests/Example.md", "fragmentKey": "request",
                           "contentHash": ClaudeOps.prayerDigest(try ClaudeOps.prayerJSON(payload))]
        return value
    }

    func testWIChangedImportKeepsLocalHeadsAndBothReceipts() throws {
        let model = makeModel()
        let payload: [String: Any] = ["op": "importPrayer", "uid": "wi-import", "label": "Example", "body": "Original source words",
            "status": "active", "category": "personal", "priority": "normal", "answer": "", "subject": ["kind": "topic"]]
        let original = try wiSource(payload)
        XCTAssertTrue(run([original], model).problems.isEmpty)
        let receipt = try XCTUnwrap(model.actions.fetch(PrayerImportItem.self).first)
        let base = try XCTUnwrap(model.actions.prayerRevisions("wi-import").first)
        let flag = try XCTUnwrap(model.actions.prayer("wi-import")?.flag)
        let local = try model.actions.editPrayer(flag, from: base, body: "Local writing", author: "The author")
        var changed = payload; changed["body"] = "Reviewed new source words"
        let accept: [String: Any] = ["op": "acceptPrayerImport", "payload": try wiSource(changed),
            "previousHash": receipt.contentHash, "base": base.uid, "fields": ["body"]]
        XCTAssertTrue(run([accept], model, dryRun: true).problems.isEmpty)
        XCTAssertEqual(model.actions.prayerRevisions("wi-import").count, 2)
        let applied = run([accept], model)
        XCTAssertTrue(applied.problems.isEmpty, "\(applied.problems)")
        XCTAssertEqual(Set(model.actions.prayerHeads("wi-import").map(\.body)), [local.body, "Reviewed new source words"])
        XCTAssertEqual(model.actions.fetch(PrayerImportItem.self).count, 2)
        XCTAssertEqual(receipt.lastImportedRevisionUID, base.uid)
        XCTAssertEqual(run([accept], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(run([original], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(model.actions.prayerRevisions("wi-import").count, 3)
    }

    func testWIChangedImportRejectsWrongHashBaseAndUnobservedMetadata() throws {
        let model = makeModel()
        let payload: [String: Any] = ["op": "importPrayer", "uid": "wi-reject", "label": "Example", "body": "Original", "status": "active"]
        XCTAssertTrue(run([try wiSource(payload)], model).problems.isEmpty)
        let receipt = try XCTUnwrap(model.actions.fetch(PrayerImportItem.self).first)
        var changed = payload; changed["body"] = "Changed"
        let candidate = try wiSource(changed)
        for input: [String: Any] in [
            ["op": "acceptPrayerImport", "payload": candidate, "previousHash": String(repeating: "0", count: 64), "base": receipt.lastImportedRevisionUID!],
            ["op": "acceptPrayerImport", "payload": candidate, "previousHash": receipt.contentHash, "base": "wrong-base"],
            ["op": "acceptPrayerImport", "payload": candidate, "previousHash": receipt.contentHash, "base": receipt.lastImportedRevisionUID!, "fields": ["status"]]
        ] {
            XCTAssertFalse(run([input], model).problems.isEmpty)
            XCTAssertEqual(model.actions.prayerRevisions("wi-reject").count, 1)
            XCTAssertEqual(model.actions.fetch(PrayerImportItem.self).count, 1)
        }
    }

    func testWIChangedImportRefusalNamesLatestAcceptedBaseAndKeepsWriting() throws {
        let model = makeModel()
        let uid = "wi-import-refusal"
        let payload: [String: Any] = ["op": "importPrayer", "uid": uid, "label": "Example", "body": "Original", "status": "active"]
        XCTAssertTrue(run([try wiSource(payload)], model).problems.isEmpty)
        let original = try XCTUnwrap(model.actions.fetch(PrayerImportItem.self).first)
        var changed = payload; changed["body"] = "Reviewed source words"
        let candidate = try wiSource(changed)
        XCTAssertTrue(run([["op": "acceptPrayerImport", "payload": candidate, "previousHash": original.contentHash,
                            "base": try XCTUnwrap(original.lastImportedRevisionUID)]], model).problems.isEmpty)
        let source = try XCTUnwrap(candidate["source"] as? [String: String])
        let accepted = try XCTUnwrap(model.actions.fetch(PrayerImportItem.self).first { $0.contentHash == source["contentHash"] })
        let baseUID = try XCTUnwrap(accepted.lastImportedRevisionUID)
        let base = try XCTUnwrap(model.actions.prayerRevisions(uid).first { $0.uid == baseUID })
        let local = try model.actions.editPrayer(XCTUnwrap(model.actions.prayer(uid)?.flag), from: base,
                                                  body: "Later local writing", author: "The author")
        changed["body"] = "Unreviewed next source words"
        var next = try wiSource(changed)
        var renamed = try XCTUnwrap(next["source"] as? [String: String])
        renamed["sourcePath"] = "Prayer/Requests/Renamed Example.md"
        next["source"] = renamed
        var tracker: [String: Any] = renamed
        tracker["op"] = "recordImportItem"; tracker["recordUID"] = uid
        let snapshot = try ClaudeOps.prayerJSON(Prayers.exportRows(model.context))
        let runner = ClaudeOps(model: model, id: "import-refusal", author: "The author", modelName: "local",
                               request: "Check synthetic import refusal", sources: [])
        for op in [next, tracker] {
            for dryRun in [true, false] {
                let report = run([op], model, dryRun: dryRun)
                XCTAssertFalse(report.ran)
                XCTAssertTrue(report.problems.joined().contains("imported revision " + baseUID), "\(report.problems)")
                XCTAssertFalse(report.problems.joined().contains("imported revision " + local.uid))
            }
            // Exercise the fresh check used immediately before a mutation as well as cached preflight.
            XCTAssertThrowsError(try runner.checkPrayerOp(1, op["op"] as! String, op, ClaudeOps.Plan(), recheck: false)) { error in
                XCTAssertTrue(error.localizedDescription.contains("imported revision " + baseUID))
            }
        }
        XCTAssertEqual(try ClaudeOps.prayerJSON(Prayers.exportRows(model.context)), snapshot)
        XCTAssertEqual(model.actions.prayerHeads(uid).map(\.uid), [local.uid])
        XCTAssertEqual(model.actions.fetch(PrayerImportItem.self).count, 2)
    }

    func testWIRemoveRestoreAmendAndCorrectOpsNeverDealAHand() throws {
        let model = makeModel()
        XCTAssertTrue(run([["op": "prayer", "action": "add", "uid": "wi-target", "title": "Example", "body": "Made up"]], model).problems.isEmpty)
        let item = try XCTUnwrap(model.actions.prayer("wi-target"))
        let update = try model.actions.updatePrayer(item, on: "2026-10-12", text: "Earlier development", uid: "wi-update")
        let amendment: [String: Any] = ["op": "prayer", "action": "editUpdate", "prayer": item.id, "update": update.uid,
            "text": "Corrected development", "baseTextHash": ClaudeOps.prayerDigest(update.on + "\u{0}" + update.text)]
        XCTAssertTrue(run([amendment], model).problems.isEmpty)
        XCTAssertNil(update.removedAt, "The immutable original remains unchanged; amendments carry corrections")
        XCTAssertEqual(update.text, "Earlier development")
        XCTAssertEqual(try model.actions.prayerDevelopments(item.id).map(\.text), ["Corrected development"])
        XCTAssertEqual(try model.actions.prayerVersions(PrayerUpdateAmendment.self, targetUID: update.uid).count, 1)
        XCTAssertEqual(run([amendment], model).outcomes.map(\.status), ["skip"])
        XCTAssertTrue(run([["op": "prayed", "prayer": item.id, "on": "2026-10-12"]], model).problems.isEmpty)
        let correct: [String: Any] = ["op": "prayerEvent", "action": "correct", "prayer": item.id, "on": "2026-10-12", "to": "2026-10-11"]
        XCTAssertTrue(run([correct], model).problems.isEmpty)
        XCTAssertEqual(model.actions.prayerEvents(on: "2026-10-12").count, 0)
        XCTAssertEqual(model.actions.prayerEvents(on: "2026-10-11").count, 1)
        XCTAssertEqual(run([correct], model).outcomes.map(\.status), ["skip"])
        XCTAssertTrue(run([["op": "prayer", "action": "remove", "prayer": item.id]], model).problems.isEmpty)
        XCTAssertNil(model.actions.prayer(item.id))
        XCTAssertTrue(run([["op": "prayer", "action": "restore", "prayer": item.id]], model).problems.isEmpty)
        XCTAssertNotNil(model.actions.prayer(item.id))
        XCTAssertEqual(model.actions.fetch(PrayerHand.self).count, 0)
    }

    func testWISameBatchTracksRemovalRestorationAndNewTargets() throws {
        let model = makeModel()
        let target = "wi-batch"
        let batch: [[String: Any]] = [
            ["op": "prayer", "action": "add", "uid": target, "title": "Example", "body": "Made up"],
            ["op": "prayer", "action": "update", "prayer": target, "updateUID": "wi-batch-update", "on": "2026-10-12", "text": "Development"],
            ["op": "prayer", "action": "removeUpdate", "prayer": target, "update": "wi-batch-update"],
            ["op": "prayer", "action": "restoreUpdate", "prayer": target, "update": "wi-batch-update"],
            ["op": "prayed", "prayer": target, "on": "2026-10-12"],
            ["op": "prayerEvent", "action": "remove", "prayer": target, "on": "2026-10-12"],
            ["op": "prayerEvent", "action": "restore", "prayer": target, "on": "2026-10-12"],
            ["op": "prayerEvent", "action": "remove", "prayer": target, "on": "2026-10-12"],
            ["op": "prayerEvent", "action": "restore", "prayer": target, "on": "2026-10-12"],
            ["op": "prayed", "prayer": target, "on": "2026-10-12"]
        ]
        let checked = run(batch, model, dryRun: true)
        XCTAssertTrue(checked.problems.isEmpty, "\(checked.problems)")
        XCTAssertEqual(checked.outcomes.map(\.status), Array(repeating: "would", count: batch.count - 1) + ["skip"])
        XCTAssertEqual(model.actions.fetch(PrayerEvent.self).count, 0)
        let report = run(batch, model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(model.actions.prayerUpdates(target).count, 1)
        XCTAssertEqual(model.actions.prayerEvents(on: "2026-10-12").count, 1)
        XCTAssertEqual(report.outcomes.map(\.status), Array(repeating: "did", count: batch.count - 1) + ["skip"])
    }

    func testWIOpsObserveNativeCancellationDespiteALateLiveCopyAndRequireExplicitRestoration() throws {
        let model = makeModel(), day = "2026-10-12", uid = "wi-cancelled-native"
        _ = try model.actions.addPrayer(title: "Example", body: "Made up", uid: uid)
        _ = try model.actions.prayed(prayerUID: uid, on: day, evidence: "imported")
        let event = try XCTUnwrap(model.actions.prayerEvents(on: day).first)
        try model.actions.removePrayerEvent(event)
        let late = PrayerEvent(prayerUID: uid, on: day, evidence: "imported")
        late.uid = "late-import-copy"
        model.context.insert(late); try model.context.save()
        let tapped: [String: Any] = ["op": "prayed", "prayer": uid, "on": day]
        let restore: [String: Any] = ["op": "prayerEvent", "action": "restore", "prayer": uid, "on": day]
        for dryRun in [true, false] {
            XCTAssertTrue(run([["op": "prayerEvent", "action": "remove", "prayer": uid, "on": day]], model, dryRun: dryRun).outcomes.allSatisfy { $0.status == "skip" })
            let refused = run([tapped], model, dryRun: dryRun)
            XCTAssertTrue(refused.problems.joined().contains("explicitly restore"), "\(refused.problems)")
            XCTAssertTrue(model.actions.prayerEvents(on: day).isEmpty)
        }
        let runner = ClaudeOps(model: model, id: "cancelled", author: "The author", modelName: "local", request: "Check synthetic cancellation", sources: [])
        XCTAssertThrowsError(try runner.checkPrayerOp(1, "prayed", tapped, ClaudeOps.Plan(), recheck: false))
        XCTAssertEqual(run([restore, tapped], model, dryRun: true).outcomes.map(\.status), ["would", "would"])
        XCTAssertEqual(model.actions.prayerEvents(on: day, includeRemoved: true).first?.evidence, "imported")
        XCTAssertEqual(run([restore, tapped], model).outcomes.map(\.status), ["did", "did"])
        XCTAssertEqual(model.actions.prayerEvents(on: day).first?.evidence, "tapped")
        XCTAssertEqual(model.actions.fetch(PrayerEvent.self).count, 2)
        XCTAssertTrue(model.actions.fetch(PrayerHand.self).isEmpty)
    }

    func testWIReviewedCorrectionRollsBackItsVersionEvidenceAndReceiptOnSaveFailure() throws {
        let model = makeModel(), uid = "wi-atomic-correction"
        _ = try model.actions.addPrayer(title: "Example", body: "Made up", uid: uid)
        _ = try model.actions.prayed(prayerUID: uid, on: "2026-10-12", evidence: "imported")
        let event = try XCTUnwrap(model.actions.prayerEvents().first)
        enum Failure: Error { case save }
        let failing = StudyActions(context: model.context, prayerSave: { _ in throw Failure.save })
        XCTAssertThrowsError(try failing.correctReviewedPrayerEvent(event, to: "2026-10-11"))
        XCTAssertFalse(model.context.hasChanges)
        XCTAssertEqual(model.actions.prayerEvents().map(\.on), ["2026-10-12"])
        XCTAssertEqual(model.actions.fetch(PrayerEvent.self).count, 1)
        XCTAssertTrue(model.actions.fetch(PrayerEventChange.self).isEmpty)
        XCTAssertTrue(model.actions.fetch(HistoryEvent.self).filter { $0.kind == "prayed-corrected" }.isEmpty)
    }

    func testWINativeHandIncludesPrayerOutsideEveryCandidate() throws {
        let model = makeModel()
        let first = try model.actions.addPrayer(title: "On the hand", body: "Made up", uid: "wi-in-hand")
        let extra = try model.actions.addPrayer(title: "Outside the hand", body: "Made up", uid: "wi-extra")
        let entries = try ClaudeOps.prayerJSON([["prayerUID": first.uid, "title": "Frozen hand words"]])
        model.context.insert(PrayerHand(on: "2026-10-12", candidateUID: "only", entriesJSON: entries))
        try model.context.save()
        _ = try model.actions.prayed(prayerUID: extra.uid, on: "2026-10-12")
        let hand = try XCTUnwrap(model.actions.prayerHand(on: "2026-10-12"))
        XCTAssertEqual(hand.rows.map(\.entry.title), ["Frozen hand words"])
        XCTAssertEqual(hand.alsoPrayed.compactMap { $0.entry.prayerUID }, [extra.uid])
        XCTAssertTrue(hand.alsoPrayed.first!.isPrayed)
    }

    func testWIMergedExtrasKeepFrozenLabelsDeduplicateAndSortWithoutMutation() throws {
        let model = makeModel()
        let day = "2026-10-12"
        try model.actions.setPrayerSettings(timeZoneID: "UTC")
        let winner = try model.actions.addPrayer(title: "Current winner", body: "Made up", uid: "wi-winner")
        let extra = try model.actions.addPrayer(title: "Outside every hand", body: "Made up", uid: "wi-a-extra")
        let loser = try model.actions.addPrayer(title: "Current losing request", body: "Made up", uid: "wi-z-loser")
        let winningEntries = try ClaudeOps.prayerJSON([["prayerUID": winner.uid, "title": "Frozen winner"]])
        model.context.insert(PrayerHand(on: day, candidateUID: "a-winner", entriesJSON: winningEntries))
        for (candidate, title) in [("b-loser", "Frozen losing words"), ("c-loser", "Later candidate words")] {
            let entries = try ClaudeOps.prayerJSON([["prayerUID": loser.uid, "title": title]])
            model.context.insert(PrayerHand(on: day, candidateUID: candidate, entriesJSON: entries))
        }
        for uid in [winner.uid, loser.uid, extra.uid, "wi-m-missing"] {
            // A synced event may arrive before its request; keep that evidence visible.
            model.context.insert(PrayerEvent(prayerUID: uid, on: day))
        }
        let cancelled = PrayerEvent(prayerUID: "wi-cancelled", on: day)
        cancelled.removedAt = .now
        model.context.insert(cancelled)
        try model.context.save()
        let before = try ClaudeOps.prayerJSON(Prayers.exportRows(model.context))

        let hand = try XCTUnwrap(model.actions.prayerHand(on: day))
        XCTAssertEqual(hand.rows.map(\.entry.title), ["Frozen winner"])
        XCTAssertEqual(hand.rows.map(\.isPrayed), [true])
        XCTAssertEqual(hand.alsoPrayed.compactMap { $0.entry.prayerUID }, [extra.uid, "wi-m-missing", loser.uid])
        XCTAssertEqual(hand.alsoPrayed.map(\.entry.title), ["Outside every hand", "Request not here", "Frozen losing words"])
        XCTAssertTrue(hand.alsoPrayed.allSatisfy(\.isPrayed))
        XCTAssertNil(hand.alsoPrayed[1].item)

        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: day + "T12:00:00Z"))
        let presentation = try model.actions.prayerPresentation(at: date, preparesDay: false)
        XCTAssertFalse(presentation.didSave)
        XCTAssertEqual(presentation.presentation.hand.alsoPrayed.map(\.id), hand.alsoPrayed.map(\.id))
        XCTAssertEqual(presentation.presentation.hand.savedValue, hand.savedValue)
        XCTAssertEqual(try ClaudeOps.prayerJSON(Prayers.exportRows(model.context)), before)
    }

    func testWIIndexIsReusedByPreflightWithoutMutation() throws {
        let model = makeModel()
        let payload: [String: Any] = ["op": "importPrayer", "uid": "wi-index", "label": "Example", "body": "Original", "status": "active"]
        XCTAssertTrue(run([try wiSource(payload)], model).problems.isEmpty)
        let runner = ClaudeOps(model: model, id: "index", author: "The author", modelName: "local", request: "Check fixtures", sources: [])
        let plan = ClaudeOps.Plan()
        for index in 1...100 { _ = try runner.checkPrayerOp(index, "prayer", ["action": "rest", "prayer": "wi-index"], plan) }
        XCTAssertEqual(plan.prayerIndex?.values.count, 1)
        XCTAssertEqual(plan.prayerIndex?.imports["wi-index"]?.count, 1)
        XCTAssertFalse(model.actions.prayer("wi-index")!.isResting)
    }
    func testWIAcceptedStatusChangesAreVisibleToLaterOpsInTheSameBatch() throws {
        let model = makeModel()
        let payload: [String: Any] = ["op": "importPrayer", "uid": "wi-status", "label": "Example", "body": "Original",
            "status": "answered", "answer": "Earlier answer", "answeredOn": "2026-10-11"]
        XCTAssertTrue(run([try wiSource(payload)], model).problems.isEmpty)
        let receipt = try XCTUnwrap(model.actions.fetch(PrayerImportItem.self).first)
        let runner = ClaudeOps(model: model, id: "status", author: "The author", modelName: "local", request: "Review synthetic status", sources: [])
        var changed = payload; changed["status"] = "resting"; changed.removeValue(forKey: "answeredOn")
        let accept: [String: Any] = ["op": "acceptPrayerImport", "payload": try wiSource(changed), "previousHash": receipt.contentHash,
            "base": try XCTUnwrap(receipt.lastImportedRevisionUID), "fields": ["status"], "expected": try runner.prayerReviewToken(for: "wi-status")]
        let answer: [String: Any] = ["op": "prayer", "action": "answer", "prayer": "wi-status", "answer": "Earlier answer", "on": "2026-10-11"]
        XCTAssertEqual(run([accept, answer], model, dryRun: true).outcomes.map(\.status), ["would", "would"])
        let report = run([accept, answer], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did"])
        XCTAssertTrue(model.actions.prayer("wi-status")!.isAnswered)
        XCTAssertEqual(model.actions.prayer("wi-status")?.prayerAnsweredOn, "2026-10-11")
    }

    func testWIAbsentMetadataCannotEnableAnExcludedRequest() throws {
        let model = makeModel()
        let payload: [String: Any] = ["op": "importPrayer", "uid": "wi-excluded", "label": "Example", "body": "Original", "status": "active"]
        XCTAssertTrue(run([try wiSource(payload)], model).problems.isEmpty)
        let item = try XCTUnwrap(model.actions.prayer("wi-excluded"))
        var request = Prayers.Request(title: item.title, body: "Original"); request.dailyEnabled = false
        try model.actions.editPrayerDetails(try XCTUnwrap(item.flag), request, from: model.actions.prayerHeads(item.id).first)
        let receipt = try XCTUnwrap(model.actions.fetch(PrayerImportItem.self).first)
        let runner = ClaudeOps(model: model, id: "metadata", author: "The author", modelName: "local", request: "Observe synthetic metadata", sources: [])
        var changed = payload; changed["body"] = "Changed source"
        let report = run([["op": "acceptPrayerImport", "payload": try wiSource(changed), "previousHash": receipt.contentHash,
            "base": try XCTUnwrap(receipt.lastImportedRevisionUID), "fields": ["body", "dailyEnabled", "isMonument", "created", "prayOn"],
            "expected": try runner.prayerReviewToken(for: item.id)]], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(model.actions.prayer(item.id)?.details?.dailyEnabled, false)
        XCTAssertEqual(model.actions.fetch(PrayerHand.self).count, 0)
    }

    func testWIAliasRepairDoesNotAdvanceAcceptanceChronology() throws {
        let model = makeModel()
        let payload: [String: Any] = ["op": "importPrayer", "uid": "wi-alias-clock", "label": "Example", "body": "First", "status": "active"]
        let first = try wiSource(payload)
        XCTAssertTrue(run([first], model).problems.isEmpty)
        let initial = try XCTUnwrap(model.actions.fetch(PrayerImportItem.self).first)
        initial.createdAt = Date(timeIntervalSince1970: 1)
        var changed = payload; changed["body"] = "Second"
        let second = try wiSource(changed)
        XCTAssertTrue(run([["op": "acceptPrayerImport", "payload": second, "previousHash": initial.contentHash,
            "base": try XCTUnwrap(initial.lastImportedRevisionUID)]], model).problems.isEmpty)
        let latest = try XCTUnwrap(PrayerImportSource.latestAccepted(model.actions.fetch(PrayerImportItem.self)))
        var alias = try XCTUnwrap(first["source"] as? [String: String]); alias["sourcePath"] = "Prayer/Requests/Renamed.md"
        var repair: [String: Any] = alias; repair["op"] = "recordImportItem"; repair["recordUID"] = "wi-alias-clock"
        XCTAssertTrue(run([repair], model).problems.isEmpty)
        let repaired = try XCTUnwrap(model.actions.fetch(PrayerImportItem.self).first { $0.sourcePath == alias["sourcePath"] })
        XCTAssertEqual(repaired.createdAt, initial.createdAt)
        // Simulate a repair made by an older build with a misleading later creation time.
        repaired.createdAt = latest.createdAt.addingTimeInterval(100)
        try model.context.save()
        XCTAssertEqual(PrayerImportSource.latestAccepted(model.actions.fetch(PrayerImportItem.self))?.contentHash, latest.contentHash)
        changed["body"] = "Third"
        let report = run([["op": "acceptPrayerImport", "payload": try wiSource(changed), "previousHash": latest.contentHash,
            "base": try XCTUnwrap(latest.lastImportedRevisionUID)]], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(run([second], model).outcomes.map(\.status), ["skip"])
    }

    func testWICorrectionReplayCannotRestoreRemovedDestinationEvidence() throws {
        try wiCheckCorrectionReplay(personOnly: false, evidence: "tapped")
    }

    func testWIPersonCorrectionReplayCannotRestoreRemovedDestinationEvidence() throws {
        try wiCheckCorrectionReplay(personOnly: true, evidence: "tapped")
    }

    func testWIImportedCorrectionReplayCannotRestoreRemovedDestinationEvidence() throws {
        try wiCheckCorrectionReplay(personOnly: false, evidence: "imported")
    }

    func testWIImportedPersonCorrectionReplayCannotRestoreRemovedDestinationEvidence() throws {
        try wiCheckCorrectionReplay(personOnly: true, evidence: "imported")
    }

    private func wiCheckCorrectionReplay(personOnly: Bool, evidence: String) throws {
        // makeModel() shares this test's container. Separate test methods give each
        // target/evidence scenario its own setUp and prevent restored rows leaking in.
        let model = makeModel()
        XCTAssertTrue(model.actions.fetch(PrayerEvent.self).isEmpty)
        _ = try model.actions.addPrayer(title: "Example", body: "Made up", uid: "wi-correct")
        let target = personOnly ? "personUID" : "prayer"
        let value = personOnly ? "00000000-0000-4000-8000-000000000001" : "wi-correct"
        if evidence == "tapped" {
            XCTAssertTrue(run([["op": "prayed", target: value, "on": "2026-10-12"]], model).problems.isEmpty)
        } else {
            _ = try model.actions.prayed(prayerUID: personOnly ? nil : value, personUID: personOnly ? value : nil,
                                         on: "2026-10-12", evidence: evidence)
        }
        let correct: [String: Any] = ["op": "prayerEvent", "action": "correct", target: value, "on": "2026-10-12", "to": "2026-10-11"]
        let remove: [String: Any] = ["op": "prayerEvent", "action": "remove", target: value, "on": "2026-10-11"]
        let checked = run([correct, remove, correct], model, dryRun: true)
        XCTAssertTrue(checked.problems.isEmpty, "\(checked.problems)")
        XCTAssertEqual(checked.outcomes.map(\.status), ["would", "would", "skip"])
        XCTAssertEqual(model.actions.prayerEvents(on: "2026-10-12").count, 1)
        XCTAssertEqual(model.actions.fetch(PrayerEvent.self).count, 1)
        XCTAssertTrue(model.actions.fetch(HistoryEvent.self).filter { $0.kind == "prayed-corrected" }.isEmpty)
        let report = run([correct, remove, correct], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did", "skip"])
        let correctedID = "prayed/" + (personOnly ? "person/" + value : value) + "/2026-10-11"
        XCTAssertEqual(report.outcomes.first?.made["event"], correctedID)
        XCTAssertEqual(model.actions.prayerEvents(on: "2026-10-11").count, 0)
        XCTAssertEqual(run([correct], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(model.actions.prayerEvents(on: "2026-10-11").count, 0)
        XCTAssertEqual(run([correct], model, dryRun: true).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(model.actions.prayerEvents(on: "2026-10-12").count, 0)
        let removed = try XCTUnwrap(model.actions.prayerEvents(on: "2026-10-11", includeRemoved: true).first)
        XCTAssertEqual(removed.evidence, evidence)
        XCTAssertEqual(removed.prayerUID, personOnly ? nil : value)
        XCTAssertEqual(removed.personUID, personOnly ? value : nil)
        XCTAssertEqual(model.actions.fetch(PrayerEvent.self).count, 2)
        XCTAssertEqual(model.actions.fetch(HistoryEvent.self).filter { $0.kind == "prayed-corrected" }.count, 1)
        let restore: [String: Any] = ["op": "prayerEvent", "action": "restore", target: value, "on": "2026-10-11"]
        let restored = run([restore], model)
        XCTAssertTrue(restored.problems.isEmpty, "\(restored.problems)")
        XCTAssertEqual(restored.outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.prayerEvents(on: "2026-10-11").count, 1)
        XCTAssertEqual(model.actions.prayerEvents(on: "2026-10-11").first?.evidence, evidence)
        XCTAssertEqual(run([correct, restore], model).outcomes.map(\.status), ["skip", "skip"])
        XCTAssertEqual(model.actions.fetch(PrayerEvent.self).count, 2)
        XCTAssertTrue(model.actions.fetch(PrayerHand.self).isEmpty)
    }

    func testWIFreshExactChecksRefuseMissingDependenciesWithoutRetargeting() throws {
        let model = makeModel()
        let flag = try model.actions.addPrayer(title: "Example", body: "Made up", uid: "wi-exact-original")
        let runner = ClaudeOps(model: model, id: "exact", author: "The author", modelName: "local", request: "Check synthetic dependencies", sources: [])
        let plan = ClaudeOps.Plan()
        let step = try runner.checkPrayerOp(1, "prayer", ["action": "rest", "prayer": "wi-exact"], plan)
        model.context.delete(flag)
        for row in model.actions.fetch(PrayerDetails.self) { model.context.delete(row) }
        try model.context.save()
        _ = try model.actions.addPrayer(title: "Other", body: "Unrelated", uid: "wi-exact-other")
        XCTAssertThrowsError(try step.run?())
        XCTAssertFalse(model.actions.prayer("wi-exact-other")!.isResting)
        let freshPlan = ClaudeOps.Plan()
        _ = try runner.checkPrayerOp(1, "prayer", ["action": "rest", "prayer": "wi-exact-other"], freshPlan, recheck: false)
        XCTAssertNil(freshPlan.prayerIndex)
        XCTAssertTrue(freshPlan.prayerExactOnly)
        XCTAssertEqual(Set(freshPlan.prayerValues.keys), ["wi-exact-other"])
    }

    func testWITargetedChangedChildAcceptanceRetainsEarlierVersions() throws {
        let model = makeModel(), day = "2026-10-12", path = "Journals/2026/2026-10-12.md"
        _ = try model.actions.addPrayer(title: "Example", body: "Made up", uid: "wi-child-parent")
        func sourced(_ payload: [String: Any], fragment: String) throws -> [String: Any] {
            var row = payload
            row["source"] = ["sourcePath": path, "fragmentKey": fragment, "contentHash": ClaudeOps.prayerDigest(try ClaudeOps.prayerJSON(payload))]
            return row
        }
        func hand(_ label: String) -> [String: Any] {
            ["op": "importPrayerHand", "uid": "wi-child-hand", "on": day, "candidateUID": "0/imported/wi-child-hand",
             "sourceKind": "imported", "algorithmVersion": 1,
             "entries": [["prayerUID": "wi-child-parent", "label": label]],
             "rawEntries": [["prayerUID": "wi-child-parent", "label": label, "sourcePath": path, "folder": "", "block": 1, "list": 1, "position": 1]],
             "blocks": [["sourcePath": path, "block": 1, "text": "hand: [" + label + "]"]]]
        }
        let update: [String: Any] = ["op": "importPrayerUpdate", "uid": "wi-child-update", "prayerUID": "wi-child-parent", "on": day, "text": "Earlier update"]
        for (payload, changed, fragment) in [
            (hand("Earlier label"), hand("Reviewed label"), "hand/" + day),
            (update, update.merging(["text": "Reviewed update"], uniquingKeysWith: { _, b in b }), "update/" + day + "/0001")
        ] {
            let original = try sourced(payload, fragment: fragment), candidate = try sourced(changed, fragment: fragment)
            XCTAssertTrue(run([original], model).problems.isEmpty)
            let receipt = try XCTUnwrap(model.actions.fetch(PrayerImportItem.self).first { $0.recordUID == payload["uid"] as? String })
            let accept: [String: Any] = ["op": "acceptPrayerImport", "payload": candidate, "previousHash": receipt.contentHash]
            XCTAssertTrue(run([accept], model, dryRun: true).problems.isEmpty)
            let report = run([accept], model)
            XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
            XCTAssertEqual(report.outcomes.map(\.status), ["did"])
            XCTAssertEqual(run([accept, original], model).outcomes.map(\.status), ["skip", "skip"])
        }
        XCTAssertNotNil(model.actions.fetch(PrayerHand.self).first { $0.uid == "wi-child-hand" }?.removedAt)
        XCTAssertNotNil(model.actions.fetch(PrayerUpdate.self).first { $0.uid == "wi-child-update" }?.removedAt)
        XCTAssertEqual(model.actions.prayerUpdates("wi-child-parent").map(\.text), ["Reviewed update"])
        XCTAssertEqual(model.actions.prayerHand(on: day)?.rows.map { $0.entry.title }, ["Reviewed label"])
    }

    #if os(macOS)
    func testWIReviewSnapshotKeepsCurrentHandLabelsProvenanceAndImportedChildIdentity() throws {
        let model = makeModel()
        let hash = String(repeating: "a", count: 64), uid = "fixture-hand"
        let version = uid + "/import/" + hash
        let hand = PrayerHand(uid: version, on: "2026-10-12", candidateUID: "0/imported/" + version,
            entriesJSON: try ClaudeOps.prayerJSON([["prayerUID": "fixture-request", "title": "Frozen current label"]]), source: "imported")
        hand.provenanceJSON = try ClaudeOps.prayerJSON(["blocks": [["text": "Made-up original fence"]]])
        model.context.insert(hand)
        model.context.insert(PrayerImportItem(uid: "receipt/" + version, sourcePath: "Journals/2026/2026-10-12.md",
            fragmentKey: "hand/2026-10-12", contentHash: hash, recordUID: uid))
        let update = PrayerUpdate(uid: "fixture-update/import/" + hash, prayerUID: "fixture-request", on: "2026-10-12", text: "Current update")
        model.context.insert(update)
        model.context.insert(PrayerImportItem(uid: "receipt/" + update.uid, sourcePath: "Prayer/Requests/Example.md",
            fragmentKey: "update/2026-10-12/0001", contentHash: hash, recordUID: "fixture-update"))
        try model.context.save()
        let review = PrayerImportReview()
        review.manifest = ["revisions": [["ops": [["op": "importPrayerHand", "uid": uid]]]]]
        review.loadSnapshot(model)
        XCTAssertEqual(review.currentHands[uid]?.first?.entries, ["Frozen current label · fixture-request"])
        XCTAssertTrue(review.currentHands[uid]?.first?.provenance.contains("Made-up original fence") == true)
        let receipts = PrayerImportReview.receiptSnapshot(model)
        XCTAssertEqual(receipts.first { $0["recordUID"] as? String == uid }?["versionUID"] as? String, version)
        XCTAssertEqual(receipts.first { $0["recordUID"] as? String == "fixture-update" }?["versionUID"] as? String, update.uid)
        update.text = "Changed after observation"
        XCTAssertEqual(review.currentUpdates[update.uid], "Current update")
        review.loadSnapshot(model)
        XCTAssertEqual(review.currentUpdates[update.uid], "Changed after observation")
    }
    #endif

}

final class PrayerWIPreviewTests: XCTestCase {
    func testSelectionAudienceAndRedactionsApplyOnlyToTheCopy() throws {
        let source = "Avery asked about a private place. More writing stays local."
        let preview = try PrayerSharingPreview.make(source: source, selected: "Avery asked about a private place.", audience: "A chosen recipient", redactions: ["Avery", "private place"])
        XCTAssertEqual(preview.words, "[redacted] asked about a [redacted].")
        XCTAssertEqual(source, "Avery asked about a private place. More writing stays local.")
        XCTAssertThrowsError(try PrayerSharingPreview.make(source: source, selected: "", audience: "Someone", redactions: []))
        XCTAssertThrowsError(try PrayerSharingPreview.make(source: source, selected: "Outside words", audience: "Someone", redactions: []))
        XCTAssertThrowsError(try PrayerSharingPreview.make(source: source, selected: "Avery", audience: " ", redactions: []))
    }

    func testFailedExportRetainsEarlierSuccessfulRevisionAndRetry() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wi-status-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = folder.appending(path: "study.json")
        try Data("{}".utf8).write(to: archive)
        let ready = PrayerArchiveStatus.record("ready", revision: "first", beside: archive)
        let failed = PrayerArchiveStatus.record("failed", revision: "second", beside: archive)
        XCTAssertEqual(failed["state"] as? String, "failed")
        XCTAssertEqual(failed["revision"] as? String, "first")
        XCTAssertEqual(failed["exported_at"] as? String, ready["exported_at"] as? String)
        XCTAssertEqual((failed["retry"] as? [String: String])?["op"], "retryPrayerArchive")
    }
}

#if os(macOS)
@MainActor final class PrayerWIImportReviewTests: XCTestCase {
    func testClosingAndReopeningSelectsTheSamePersistedReviewDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "wi-review-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "fixture-source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let reviews = root.appending(path: "reviews")
        let first = try PrayerImportReview.sessionDirectory(source: source, root: reviews)
        try Data("made-up receipt".utf8).write(to: first.appending(path: "receipts.json"))
        let reopened = try PrayerImportReview.sessionDirectory(source: source.appending(path: "."), root: reviews)
        XCTAssertEqual(reopened, first)
        XCTAssertEqual(try String(contentsOf: reopened.appending(path: "receipts.json"), encoding: .utf8), "made-up receipt")
    }

    func testReviewRootAndSourceAliasesKeepTheSameDirectoryAndReceipts() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "wi-review-alias-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "fixture-source"), reviews = root.appending(path: "reviews")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: reviews, withIntermediateDirectories: true)
        let sourceAlias = root.appending(path: "source-alias"), reviewAlias = root.appending(path: "review-alias")
        try FileManager.default.createSymbolicLink(at: sourceAlias, withDestinationURL: source)
        try FileManager.default.createSymbolicLink(at: reviewAlias, withDestinationURL: reviews)
        let first = try PrayerImportReview.sessionDirectory(source: sourceAlias, root: reviewAlias)
        XCTAssertEqual(first, first.standardizedFileURL.resolvingSymlinksInPath())
        try Data("made-up review choices".utf8).write(to: first.appending(path: "names.json"))
        for reviewRoot in [reviews, reviewAlias, reviews.appending(path: ".")] {
            let reopened = try PrayerImportReview.sessionDirectory(source: source, root: reviewRoot)
            XCTAssertEqual(reopened, first)
            XCTAssertEqual(try String(contentsOf: reopened.appending(path: "names.json"), encoding: .utf8), "made-up review choices")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(at: reviews, includingPropertiesForKeys: nil).count, 1)
    }

    func testEveryDisplayedParserChoiceInvalidatesApplyUntilRechecked() {
        let review = PrayerImportReview()
        review.manifest = ["version": 1, "pending": []]
        review.names = [["name": "Example", "kind": "topic"]]
        review.dates = [["choice": "2026-10-12"]]
        review.needsCheck = false
        XCTAssertTrue(review.canApply)
        review.names[0]["kind"] = "self"; XCTAssertFalse(review.canApply)
        review.needsCheck = false
        review.dates[0]["choice"] = ""; XCTAssertFalse(review.canApply)
        review.needsCheck = false
        review.requestPathAliases["Prayer/Requests/New.md"] = "Prayer/Requests/Old.md"; XCTAssertFalse(review.canApply)
        review.needsCheck = false
        review.updateChoices["hash"] = ["update": -1]; XCTAssertFalse(review.canApply)
        review.needsCheck = false; review.problem = "Source needs correction"; XCTAssertFalse(review.canApply)
    }

    func testMetadataPreviewAcceptsOnlyFieldsActuallySupplied() {
        let fields = PrayerImportReview.suppliedMetadataFields(["label": "Example", "body": "Made up", "status": "active", "prayOn": NSNull()])
        XCTAssertEqual(fields, ["body", "title", "prayOn", "status"])
        XCTAssertFalse(fields.contains("dailyEnabled"))
    }
}
#endif
