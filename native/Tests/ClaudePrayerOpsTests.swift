import Foundation
import SwiftData
import XCTest

extension ClaudeOpsTests {
    private func importOp(_ payload: [String: Any], path: String = "Prayer/Requests/Ari.md", fragment: String = "request") throws -> [String: Any] {
        var op = payload
        op["source"] = ["sourcePath": path, "fragmentKey": fragment,
                        "contentHash": ClaudeOps.prayerDigest(try ClaudeOps.prayerJSON(payload))]
        return op
    }

    private func importedRequest(_ uid: String = "fixture-import") throws -> [String: Any] {
        try importOp(["op": "importPrayer", "uid": uid, "label": "Ari recovery", "body": "Help with made-up recovery.",
                      "category": "church", "priority": "normal", "prayOn": NSNull(), "created": "2026-07-01",
                      "status": "active", "answeredOn": NSNull(), "answer": "", "isMonument": false, "dealKey": "Ari",
                      "subject": ["kind": "person", "personUID": "10000000-0000-4000-8000-000000000006", "personName": "Ari"]])
    }

    private func tracker(_ op: [String: Any]) throws -> [String: Any] {
        var value = try XCTUnwrap(op["source"] as? [String: Any])
        value["op"] = "recordImportItem"; value["recordUID"] = op["uid"]
        return value
    }

    private func prayerSnapshot(_ model: AppModel) throws -> String {
        try ClaudeOps.prayerJSON(Prayers.exportRows(model.context))
    }

    private func savedHandEntries(_ entries: [[String: Any]]) throws -> String {
        try ClaudeOps.prayerJSON(entries.map { ["prayerUID": $0["prayerUID"]!, "title": $0["label"]!] })
    }

    private func generatedPrayerOps(_ vault: URL) throws -> [[String: Any]] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let out = folder.appending(path: "generated-\(UUID().uuidString)", directoryHint: .isDirectory)
        func script(_ dry: Bool) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.currentDirectoryURL = root
            process.arguments = ["python3", "scripts/import_prayer.py", "--vault", vault.path, "--out", out.path] + (dry ? ["--dry-run"] : [])
            let pipe = Pipe(); process.standardOutput = pipe; process.standardError = pipe
            try process.run()
            let result = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: result, as: UTF8.self))
        }
        try script(true)
        let namesURL = out.appending(path: "names.json")
        var names = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: namesURL)) as? [String: Any])
        var choices = try XCTUnwrap(names["names"] as? [[String: Any]])
        for i in choices.indices { choices[i]["kind"] = "topic"; choices[i]["personUID"] = NSNull(); choices[i]["personName"] = NSNull() }
        names["names"] = choices
        try Data(ClaudeOps.prayerJSON(names).utf8).write(to: namesURL)
        try script(false)
        let batches = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".ops.json") }.sorted { $0.path < $1.path }
        XCTAssertFalse(batches.isEmpty)
        return try batches.flatMap { batch in
            let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: batch)) as? [String: Any])
            return try XCTUnwrap(file["ops"] as? [[String: Any]])
        }
    }

    private func checkedRunRepeated(_ op: [String: Any], _ model: AppModel, file: StaticString = #filePath, line: UInt = #line) throws {
        let before = try prayerSnapshot(model)
        let checked = run([op], model, dryRun: true)
        XCTAssertTrue(checked.problems.isEmpty, "\(checked.problems)", file: file, line: line)
        XCTAssertFalse(checked.ran, file: file, line: line)
        XCTAssertEqual(try prayerSnapshot(model), before, file: file, line: line)
        let ran = run([op], model)
        XCTAssertTrue(ran.problems.isEmpty, "\(ran.problems)", file: file, line: line)
        XCTAssertTrue(ran.ran, file: file, line: line)
        let after = try prayerSnapshot(model)
        let history = model.actions.fetch(HistoryEvent.self).count
        let again = run([op], model)
        XCTAssertEqual(again.outcomes.map(\.status), ["skip"], file: file, line: line)
        XCTAssertEqual(try prayerSnapshot(model), after, file: file, line: line)
        XCTAssertEqual(model.actions.fetch(HistoryEvent.self).count, history, file: file, line: line)
    }

    func testDailyPrayerOpsCheckRunAndReplayWithoutChangingTheHand() throws {
        let model = makeModel()
        let hand = PrayerHand(on: "2026-10-12", candidateUID: "existing", entriesJSON: "[]")
        model.context.insert(hand); try model.context.save()
        let ops: [[String: Any]] = [
            ["op": "prayer", "action": "add", "uid": "fixture-request", "title": "Recovery", "body": "Made-up request"],
            ["op": "prayer", "action": "edit", "prayer": "fixture-request", "body": "Revised made-up request", "category": "church"],
            ["op": "prayer", "action": "attach", "prayer": "fixture-request", "personUID": "10000000-0000-4000-8000-000000000006", "personName": "Ari"],
            ["op": "prayer", "action": "update", "prayer": "fixture-request", "on": "2026-10-12", "text": "Made-up development"],
            ["op": "prayed", "prayer": "fixture-request", "on": "2026-10-12"],
            ["op": "prayed", "personUID": "10000000-0000-4000-8000-000000000003", "on": "2026-10-12"],
            ["op": "prayer", "action": "rest", "prayer": "fixture-request"],
            ["op": "prayer", "action": "reopen", "prayer": "fixture-request"],
            ["op": "prayer", "action": "answer", "prayer": "fixture-request", "on": "2026-10-12", "answer": "A made-up answer"],
            ["op": "prayerSettings", "timeZoneID": "America/Los_Angeles", "quota": 7, "perCategory": 2],
        ]
        for input in ops {
            var op = input
            if op["action"] as? String == "edit", op["body"] != nil { op["base"] = model.actions.prayerHeads("fixture-request").first?.uid }
            try checkedRunRepeated(op, model)
        }
        XCTAssertEqual(model.actions.prayerHeads("fixture-request").first?.author, "Claude")
        XCTAssertEqual(model.actions.prayerEvents().count, 2)
        XCTAssertEqual(hand.entriesJSON, "[]")
        XCTAssertEqual(model.actions.fetch(PrayerHand.self).count, 1)
        let answered = try XCTUnwrap(model.actions.prayer("fixture-request"))
        XCTAssertTrue(answered.isAnswered)
        XCTAssertEqual(answered.prayerAnsweredOn, "2026-10-12")
        try checkedRunRepeated(["op": "prayer", "action": "reopen", "prayer": "fixture-request"], model)
        XCTAssertNil(model.actions.prayer("fixture-request")?.prayerAnsweredOn)
        XCTAssertEqual(model.actions.prayer("fixture-request")?.answer, "A made-up answer")
    }

    func testPrayerOpsPlanEarlierRequestsAndRefuseInvalidFilesWithoutWrites() throws {
        let model = makeModel()
        let add: [String: Any] = ["op": "prayer", "action": "add", "uid": "new-request", "title": "Wisdom", "body": "Made-up wisdom"]
        let ops = [add, ["op": "prayer", "action": "update", "prayer": "new-request", "on": "2026-10-12", "text": "Development"],
                   ["op": "prayed", "prayer": "new-request", "on": "2026-10-12"]]
        let checked = run(ops, model, dryRun: true)
        XCTAssertEqual(checked.outcomes.map(\.status), ["would", "would", "would"])
        XCTAssertTrue(model.actions.fetch(QuestionFlag.self).isEmpty)
        XCTAssertTrue(run(ops, model).problems.isEmpty)
        let snapshot = try prayerSnapshot(model)
        for invalid: [String: Any] in [
            ["op": "prayer", "action": "delete", "prayer": "new-request"],
            ["op": "prayed", "prayer": "new-request", "personUID": "another", "on": "2026-10-12"],
            ["op": "prayed", "personUID": "", "on": "2026-10-12"],
            ["op": "prayed", "prayer": "missing", "on": "2026-10-12"],
            ["op": "prayed", "prayer": "new-request", "on": "2026-02-31"],
            ["op": "prayer", "action": "attach", "prayer": "new-request", "personUID": "p", "personName": ""],
            ["op": "prayerSettings", "timeZoneID": "invalid-zone"],
            ["op": "prayerSettings", "quota": true],
            ["op": "prayerSettings", "perCategory": 0],
        ] {
            let refused = run([["op": "prayer", "action": "add", "uid": "not-created", "title": "Other", "body": "Other"], invalid], model)
            XCTAssertFalse(refused.ran, "\(invalid)")
            XCTAssertFalse(refused.problems.isEmpty)
            XCTAssertNil(model.actions.prayer("not-created"))
            XCTAssertEqual(try prayerSnapshot(model), snapshot)
        }
    }

    func testAttachNotePrayerKeepsItsIdentityAndReplayDoesNotRestoreRemovedRecords() throws {
        let model = makeModel()
        _ = try model.actions.newNote(anchor(1), body: "Prayer: Made-up courage")
        let item = try XCTUnwrap(model.actions.prayers().first)
        try checkedRunRepeated(["op": "prayer", "action": "attach", "prayer": item.id, "personUID": "10000000-0000-4000-8000-000000000004", "personName": "Robin"], model)
        XCTAssertEqual(model.actions.prayers().map(\.id), [item.id])
        XCTAssertFalse(try XCTUnwrap(model.actions.prayer(item.id)).isAnswered)
        try model.actions.removePrayer(XCTUnwrap(model.actions.prayer(item.id)))
        XCTAssertFalse(run([["op": "prayed", "prayer": item.id, "on": "2026-10-12"]], model).problems.isEmpty)
        let imported = try importedRequest()
        XCTAssertTrue(run([imported], model).problems.isEmpty)
        try model.actions.removePrayer(XCTUnwrap(model.actions.prayer("fixture-import")))
        try checkedRunRepeated(imported, model)
        XCTAssertNil(model.actions.prayer("fixture-import"))
    }

    func testAllImportOpsSaveAtomicProvenanceAndTrackerOnlyVerifies() throws {
        let model = makeModel()
        let request = try importedRequest()
        try checkedRunRepeated(request, model)
        let accepted = try XCTUnwrap(model.actions.fetch(PrayerImportItem.self).first)
        XCTAssertEqual(accepted.lastImportedRevisionUID, model.actions.prayerHeads("fixture-import").first?.uid)
        let update = try importOp(["op": "importPrayerUpdate", "uid": "synthetic-update", "prayerUID": "fixture-import",
                                   "on": "2026-07-02", "text": "Made-up development"], fragment: "update/2026-07-02/0001")
        let event = try importOp(["op": "importPrayerEvent", "uid": "prayed/fixture-import/2026-07-03", "prayerUID": "fixture-import",
                                  "on": "2026-07-03", "evidence": "imported"], fragment: "last_prayed/2026-07-03")
        let block: [String: Any] = ["sourcePath": "Journals/2026/2026-07-04.md", "block": 1, "text": "mode: hand\r\nhand: []\r\n"]
        let raw: [[String: Any]] = [
            ["prayerUID": "fixture-import", "label": "Frozen Ari", "sourcePath": block["sourcePath"]!, "block": 1, "list": 1, "position": 1, "folder": "Prayer/Requests"],
            ["prayerUID": "fixture-import", "label": "Repeated Ari", "sourcePath": block["sourcePath"]!, "block": 1, "list": 2, "position": 1, "folder": "Prayer/Requests"],
            ["prayerUID": NSNull(), "label": "Unresolved 😀", "sourcePath": block["sourcePath"]!, "block": 1, "list": 2, "position": 2, "folder": "Prayer/Requests"],
        ]
        let hand = try importOp(["op": "importPrayerHand", "uid": "synthetic-hand", "on": "2026-07-04", "candidateUID": "0/imported/synthetic-hand",
                                 "sourceKind": "imported", "algorithmVersion": 1,
                                 "entries": [["prayerUID": "fixture-import", "label": "Frozen Ari"], ["prayerUID": NSNull(), "label": "Unresolved 😀"]],
                                 "rawEntries": raw, "blocks": [block]], path: block["sourcePath"] as! String, fragment: "hand/2026-07-04")
        for op in [update, event, hand] {
            try checkedRunRepeated(op, model)
            try checkedRunRepeated(tracker(op), model)
        }
        XCTAssertEqual(model.actions.fetch(PrayerImportItem.self).count, 4)
        XCTAssertEqual(model.actions.prayerEvents().count, 1, "Hand/update/answer do not imply prayer")
        let saved = try XCTUnwrap(model.actions.fetch(PrayerHand.self).first)
        XCTAssertEqual(saved.provenanceJSON, try ClaudeOps.prayerJSON(["version": 1, "rawEntries": raw, "blocks": [block]]))
        XCTAssertEqual(saved.entriesJSON, try savedHandEntries(XCTUnwrap(hand["entries"] as? [[String: Any]])))
        let empty = try importOp(["op": "importPrayerHand", "uid": "empty-hand", "on": "2026-07-05", "candidateUID": "0/imported/empty-hand",
                                  "sourceKind": "imported", "algorithmVersion": 1, "entries": [], "rawEntries": [],
                                  "blocks": [["sourcePath": "Journals/2026/2026-07-05.md", "block": 1, "text": ""]]],
                                 path: "Journals/2026/2026-07-05.md", fragment: "hand/2026-07-05")
        try checkedRunRepeated(empty, model)
        XCTAssertNotEqual(model.actions.fetch(PrayerHand.self).first { $0.uid == "empty-hand" }?.provenanceJSON, "{}")
    }

    func testLostLocalReceiptsRenamesAndLaterWritingCannotReplaceAcceptedImportBase() throws {
        let model = makeModel()
        let initial = try importedRequest()
        XCTAssertTrue(run([initial], model).problems.isEmpty)
        let receipt = try XCTUnwrap(model.actions.fetch(PrayerImportItem.self).first)
        let acceptedUID = try XCTUnwrap(receipt.lastImportedRevisionUID)
        XCTAssertFalse(run([try tracker(initial).merging(["contentHash": String(repeating: "0", count: 64)]) { _, b in b }], model).problems.isEmpty)
        let item = try XCTUnwrap(model.actions.prayer("fixture-import"))
        _ = try model.actions.editPrayer(XCTUnwrap(item.flag), from: model.actions.prayerHeads(item.id).first,
                                          body: "Words written later in WoL", author: "The author")
        var changed = initial; changed.removeValue(forKey: "source"); changed["body"] = "Changed Obsidian words"
        let snapshot = try prayerSnapshot(model)
        let refused = run([try importOp(changed)], model)
        XCTAssertFalse(refused.ran)
        XCTAssertTrue(refused.problems.joined().contains(acceptedUID))
        XCTAssertEqual(try prayerSnapshot(model), snapshot)
        var renamed = initial
        var source = try XCTUnwrap(initial["source"] as? [String: Any]); source["sourcePath"] = "Prayer/Requests/Renamed Ari.md"
        renamed["source"] = source
        try checkedRunRepeated(renamed, model)
        try checkedRunRepeated(tracker(renamed), model)
        XCTAssertEqual(receipt.lastImportedRevisionUID, acceptedUID)
        XCTAssertEqual(model.actions.prayerDetails(item.id)?.body, "Words written later in WoL")
        XCTAssertEqual(model.actions.fetch(PrayerImportItem.self).count, 2)
    }

    func testAssumedParentsOnlyCheckAndDoNotAuthorizeTrackerOrApply() throws {
        let model = makeModel()
        let child = try importOp(["op": "importPrayerUpdate", "uid": "later-child", "prayerUID": "earlier-parent",
                                  "on": "2026-07-02", "text": "Synthetic"], fragment: "update/2026-07-02/0001")
        func file(_ ops: [[String: Any]], dry: Bool, assume: Any = ["earlier-parent"]) -> ClaudeOps.Report {
            ClaudeOps.run(["model": "local-import", "request": "Check made-up batches", "dryRun": dry,
                           "assumeUIDs": assume, "ops": ops], name: "synthetic", model: model)
        }
        XCTAssertTrue(file([child, try tracker(child)], dry: true).problems.isEmpty)
        XCTAssertEqual(file([child], dry: true).outcomes.first?.status, "would")
        XCTAssertTrue(model.actions.fetch(PrayerUpdate.self).isEmpty)
        XCTAssertTrue(model.actions.fetch(PrayerImportItem.self).isEmpty)
        XCTAssertFalse(file([child], dry: false).problems.isEmpty)
        XCTAssertFalse(file([try tracker(child)], dry: true, assume: ["earlier-parent", "later-child"]).problems.isEmpty)
        XCTAssertFalse(file([child], dry: true, assume: [123]).problems.isEmpty)
        let parent = try importedRequest("earlier-parent")
        XCTAssertTrue(run([parent, try tracker(parent), child, try tracker(child)], model).problems.isEmpty)
        try checkedRunRepeated(child, model)
    }

    func testImportMutationFailureRollsBackRecordAndProvenance() throws {
        let model = makeModel()
        let source = PrayerImportSource(sourcePath: "Prayer/Requests/Failure.md", fragmentKey: "request", contentHash: String(repeating: "a", count: 64))
        XCTAssertThrowsError(try model.actions.savePrayerImport(source, recordUID: "never-saved") {
            model.context.insert(PrayerDetails(uid: "never-saved"))
            throw StudyActions.Problem.message("Synthetic mutation failure")
        })
        XCTAssertTrue(model.actions.fetch(PrayerDetails.self).isEmpty)
        XCTAssertTrue(model.actions.fetch(PrayerImportItem.self).isEmpty)
    }

    func testImportRefusalsDoNotAdvanceProvenanceOrResurrectTombstones() throws {
        let model = makeModel()
        let initial = try importedRequest()
        XCTAssertTrue(run([initial], model).problems.isEmpty)
        let update = try importOp(["op": "importPrayerUpdate", "uid": "immutable-child", "prayerUID": "fixture-import", "on": "2026-07-02", "text": "Original"], fragment: "update/2026-07-02/0001")
        XCTAssertTrue(run([update], model).problems.isEmpty)
        let row = try XCTUnwrap(model.actions.fetch(PrayerUpdate.self).first)
        row.removedAt = .now; try model.context.save()
        try checkedRunRepeated(update, model)
        XCTAssertNotNil(row.removedAt)
        var payload = update; payload.removeValue(forKey: "source"); payload["text"] = "Changed"
        XCTAssertFalse(run([try importOp(payload, fragment: "update/2026-07-02/0001")], model).problems.isEmpty)
        var badHash = initial
        badHash["source"] = ["sourcePath": "Prayer/Requests/Ari.md", "fragmentKey": "request", "contentHash": String(repeating: "0", count: 64)]
        XCTAssertFalse(run([badHash], model).problems.isEmpty)
        let snapshot = try prayerSnapshot(model)
        XCTAssertFalse(run([try tracker(initial).merging(["recordUID": "foreign"]) { _, b in b }], model).problems.isEmpty)
        XCTAssertEqual(try prayerSnapshot(model), snapshot)
    }

    func testPrayerEditKeepsOfflineHeadsAndExplicitMergeReplays() throws {
        let model = makeModel()
        let flag = try model.actions.addPrayer(title: "Wisdom", body: "Original", uid: "conflicted-request")
        let original = try XCTUnwrap(model.actions.prayerHeads(flag.uid).first)
        let left = try model.actions.editPrayer(flag, from: original, body: "Left branch")
        let right = try model.actions.editPrayer(flag, from: original, body: "Right branch")
        let noBase: [String: Any] = ["op": "prayer", "action": "edit", "prayer": flag.uid, "body": "Reviewed words"]
        XCTAssertFalse(run([noBase], model).problems.isEmpty)
        let staleEdit = noBase.merging(["base": original.uid]) { _, b in b }
        XCTAssertTrue(run([staleEdit], model).problems.isEmpty)
        XCTAssertEqual(model.actions.prayerHeads(flag.uid).count, 3, "An imported/stale base cannot overwrite later WoL heads")
        let third = try XCTUnwrap(model.actions.prayerHeads(flag.uid).first { $0.uid != left.uid && $0.uid != right.uid })
        let merge = noBase.merging(["base": left.uid, "resolving": [right.uid, third.uid]]) { _, b in b }
        try checkedRunRepeated(merge, model)
        XCTAssertEqual(model.actions.prayerHeads(flag.uid).count, 1)
        XCTAssertEqual(model.actions.prayerHeads(flag.uid).first?.body, "Reviewed words")
        let foreign = try model.actions.addPrayer(title: "Other", body: "Other", uid: "other-request")
        let foreignBase = try XCTUnwrap(model.actions.prayerHeads(foreign.uid).first)
        XCTAssertFalse(run([noBase.merging(["base": foreignBase.uid]) { _, b in b }], model).problems.isEmpty)
    }

    func testMonumentEditPlansItsAnsweredStateBeforeReopenOrRest() throws {
        let model = makeModel()
        let flag = try model.actions.addPrayer(title: "Recovery", body: "Made-up request", uid: "monument-edit")
        let edit: [String: Any] = ["op": "prayer", "action": "edit", "prayer": flag.uid, "isMonument": true]
        let reopen: [String: Any] = ["op": "prayer", "action": "reopen", "prayer": flag.uid]
        let before = try prayerSnapshot(model)
        XCTAssertEqual(run([edit, reopen], model, dryRun: true).outcomes.map(\.status), ["would", "would"])
        XCTAssertEqual(try prayerSnapshot(model), before)
        let applied = run([edit, reopen], model)
        XCTAssertTrue(applied.problems.isEmpty, "\(applied.problems)")
        XCTAssertEqual(applied.outcomes.map(\.status), ["did", "did"])
        XCTAssertFalse(try XCTUnwrap(model.actions.prayerDetails(flag.uid)).isMonument)
        XCTAssertFalse(try XCTUnwrap(model.actions.prayer(flag.uid)).isAnswered)
        XCTAssertEqual(run([reopen], model).outcomes.map(\.status), ["skip"])
        // Explicitly marking it as a monument again is a new transition, not a replay.
        XCTAssertEqual(run([edit, reopen], model).outcomes.map(\.status), ["did", "did"])

        let category: [String: Any] = ["op": "prayer", "action": "edit", "prayer": flag.uid, "category": "church"]
        let beforeCategory = try prayerSnapshot(model)
        let preview = run([edit, reopen, category], model, dryRun: true)
        XCTAssertTrue(preview.problems.isEmpty)
        XCTAssertEqual(preview.outcomes.map(\.status), ["would", "would", "would"])
        XCTAssertEqual(try prayerSnapshot(model), beforeCategory)
        let converted = run([edit, reopen, category], model)
        XCTAssertTrue(converted.problems.isEmpty)
        let convertedPrayer = try XCTUnwrap(model.actions.prayer(flag.uid))
        XCTAssertFalse(convertedPrayer.isAnswered, "A following metadata edit must use the reopened ordinary request")
        XCTAssertFalse(try XCTUnwrap(convertedPrayer.details).isMonument)
        XCTAssertEqual(convertedPrayer.details?.category, "church")

        let active = try model.actions.addPrayer(title: "Other", body: "Another request", uid: "monument-rest")
        let bad: [[String: Any]] = [
            ["op": "prayer", "action": "edit", "prayer": active.uid, "isMonument": true],
            ["op": "prayer", "action": "rest", "prayer": active.uid],
        ]
        let snapshot = try prayerSnapshot(model)
        let history = model.actions.fetch(HistoryEvent.self).count
        for dry in [true, false] {
            let refused = run(bad, model, dryRun: dry)
            XCTAssertFalse(refused.ran)
            XCTAssertEqual(refused.problems.count, 1)
            XCTAssertTrue(refused.problems.joined().contains("Reopen this prayer before resting it"), "\(refused.problems)")
            XCTAssertEqual(try prayerSnapshot(model), snapshot)
            XCTAssertEqual(model.actions.fetch(HistoryEvent.self).count, history)
        }

        // Reopening in the same file makes rest valid; the refusal above is about the
        // planned answered state, not an unsupported action or a malformed request.
        let reopenedThenRested: [[String: Any]] = [
            bad[0],
            ["op": "prayer", "action": "reopen", "prayer": active.uid],
            bad[1].merging(["until": "2026-10-20"]) { _, new in new },
        ]
        let restPreview = run(reopenedThenRested, model, dryRun: true)
        XCTAssertTrue(restPreview.problems.isEmpty, "\(restPreview.problems)")
        XCTAssertEqual(restPreview.outcomes.map(\.status), ["would", "would", "would"])
        XCTAssertEqual(try prayerSnapshot(model), snapshot)
        XCTAssertEqual(model.actions.fetch(HistoryEvent.self).count, history)
        let rested = run(reopenedThenRested, model)
        XCTAssertTrue(rested.problems.isEmpty, "\(rested.problems)")
        XCTAssertEqual(rested.outcomes.map(\.status), ["did", "did", "did"])
        XCTAssertTrue(try XCTUnwrap(model.actions.prayer(active.uid)).isResting)
        XCTAssertFalse(try XCTUnwrap(model.actions.prayerDetails(active.uid)).isMonument)
        XCTAssertEqual(try model.actions.prayerState(active.uid)?.resumeOn, "2026-10-20")
        XCTAssertTrue(try model.actions.resolvedPrayerEvents().isEmpty, "State changes do not record prayer evidence")
    }

    func testStalePrayerEditSavesDetailsWithANonwinningHeadAndReplays() throws {
        let model = makeModel()
        let flag = try model.actions.addPrayer(Prayers.Request(title: "Recovery", body: "Original"), uid: "future-head", at: Date(timeIntervalSince1970: 1000))
        let base = try XCTUnwrap(model.actions.prayerHeads(flag.uid).first)
        let future = try model.actions.editPrayer(flag, from: base, body: "Offline words dated ahead of this clock",
                                                  author: "The author", at: Date.now.addingTimeInterval(86400))
        let edit: [String: Any] = ["op": "prayer", "action": "edit", "prayer": flag.uid, "base": base.uid,
                                   "body": "Reviewed source words", "title": "Reviewed recovery", "category": "church"]
        try checkedRunRepeated(edit, model)
        let heads = model.actions.prayerHeads(flag.uid)
        XCTAssertEqual(heads.count, 2)
        XCTAssertEqual(heads.first?.uid, future.uid, "The surviving offline head still wins display ordering")
        let reviewed = try XCTUnwrap(heads.first { $0.uid != future.uid })
        XCTAssertEqual(reviewed.baseUID, base.uid)
        XCTAssertEqual(reviewed.body, "Reviewed source words")
        XCTAssertEqual(reviewed.author, "Claude")
        XCTAssertEqual(model.actions.prayerDetails(flag.uid)?.body, future.body)
        XCTAssertEqual(model.actions.prayerDetails(flag.uid)?.category, "church")
        XCTAssertEqual(flag.label, "Reviewed recovery")

        // A separate context sees both the saved revision and metadata, even though its chosen
        // head remains the future-dated one. Replaying an edit of metadata adds no extra head.
        let saved = StudyActions(context: ModelContext(container))
        XCTAssertEqual(saved.prayerHeads(flag.uid).count, 2)
        XCTAssertEqual(saved.prayerDetails(flag.uid)?.category, "church")
        XCTAssertEqual(saved.questionFlag(flag.uid)?.label, "Reviewed recovery")
        XCTAssertEqual(saved.fetch(PrayerDetails.self).first { $0.uid == flag.uid }?.body, reviewed.body)
        try checkedRunRepeated(edit.merging(["priority": "high"]) { _, b in b }, model)
        XCTAssertEqual(model.actions.prayerRevisions(flag.uid).count, 3)
        XCTAssertEqual(model.actions.prayerDetails(flag.uid)?.priority, "high")
    }

    func testPromotedInkTitleEditUsesTheSharedLabelAction() throws {
        let model = makeModel()
        let drawing = try model.actions.saveDrawing(DrawingData(width: 1000, height: 600, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [300, 120, 0.5]])]))
        let note = try model.actions.newNote(anchor(1), body: DrawingFormat.reference(drawing.uid))
        let flag = try model.actions.flagQuestion(on: note, drawing: drawing.uid,
                                                  region: CGRect(x: 90, y: 80, width: 220, height: 60), label: "Old ink title", purpose: .prayer)
        _ = try model.actions.addToDailyPrayers(XCTUnwrap(model.actions.prayer(flag.uid)))
        let originalBody = model.actions.prayerDetails(flag.uid)?.body
        try checkedRunRepeated(["op": "prayer", "action": "edit", "prayer": flag.uid, "title": "New ink title"], model)
        XCTAssertEqual(flag.label, "New ink title")
        XCTAssertEqual(model.actions.prayer(flag.uid)?.title, "New ink title")
        XCTAssertEqual(model.actions.question(flag.uid)?.title, "New ink title")
        XCTAssertEqual(model.actions.prayerDetails(flag.uid)?.body, originalBody)
        XCTAssertTrue(model.actions.prayerRevisions(flag.uid).isEmpty)
        XCTAssertTrue(model.actions.fetch(HistoryEvent.self).contains { $0.kind == "prayer-labelled" && $0.itemUID == flag.uid })
    }

    func testPromotedTypedSourceTitleEditRefusesTheWholeFileWithEditNoteGuidance() throws {
        let model = makeModel()
        let note = try model.actions.newNote(anchor(1), body: "Prayer: Made-up courage")
        let item = try XCTUnwrap(model.actions.prayers(of: note).first)
        _ = try model.actions.addToDailyPrayers(item)
        let snapshot = try prayerSnapshot(model)
        let history = model.actions.fetch(HistoryEvent.self).count
        let ops: [[String: Any]] = [
            ["op": "prayer", "action": "update", "prayer": item.id, "on": "2026-10-12", "text": "Should not save"],
            ["op": "prayer", "action": "edit", "prayer": item.id, "title": "Different source words"],
        ]
        for dry in [true, false] {
            let refused = run(ops, model, dryRun: dry)
            XCTAssertFalse(refused.ran)
            XCTAssertTrue(refused.problems.joined().contains("editNote"))
            XCTAssertEqual(try prayerSnapshot(model), snapshot)
            XCTAssertEqual(model.actions.fetch(HistoryEvent.self).count, history)
            XCTAssertEqual(model.actions.body(note), "Prayer: Made-up courage")
        }
    }

    func testLongTypedPrayerAttachKeepsItsFullBodyAndNormalizedReplay() throws {
        let model = makeModel()
        let text = String(repeating: "Made-up courage. ", count: 30).trimmingCharacters(in: .whitespaces)
        XCTAssertGreaterThan(text.count, Questions.labelLimit)
        let note = try model.actions.newNote(anchor(1), body: "Prayer: " + text)
        let item = try XCTUnwrap(model.actions.prayers(of: note).first)
        let attach: [String: Any] = ["op": "prayer", "action": "attach", "prayer": item.id,
                                     "personUID": "10000000-0000-4000-8000-000000000006", "personName": " Ari "]
        let snapshot = try prayerSnapshot(model)
        XCTAssertEqual(run([attach, attach], model, dryRun: true).outcomes.map(\.status), ["would", "skip"])
        XCTAssertEqual(try prayerSnapshot(model), snapshot)
        let applied = run([attach, attach], model)
        XCTAssertTrue(applied.problems.isEmpty, "\(applied.problems)")
        XCTAssertEqual(applied.outcomes.map(\.status), ["did", "skip"])
        XCTAssertEqual(model.actions.prayerDetails(item.id)?.personName, "Ari")
        XCTAssertEqual(model.actions.prayerDetails(item.id)?.body, text)
        XCTAssertEqual(model.actions.prayer(item.id)?.title, text)
        XCTAssertFalse(try XCTUnwrap(model.actions.prayer(item.id)).isAnswered)
        XCTAssertEqual(model.actions.prayers(of: note).map(\.id), [item.id])
        try checkedRunRepeated(attach, model)
        try checkedRunRepeated(attach.merging(["personName": "Ari"]) { _, b in b }, model)
    }

    func testImporterUnicodeLabelsHaveOneNFCIdentityThroughNativeReceipts() throws {
        let model = makeModel()
        let composed = "Unknown " + String(UnicodeScalar(0xE9)!)
        let decomposed = "Unknown e" + String(UnicodeScalar(0x301)!)
        var batches: [[[String: Any]]] = []
        for (i, spelling) in [composed, decomposed].enumerated() {
            let vault = folder.appending(path: "unicode-labels-\(i)", directoryHint: .isDirectory)
            let journal = vault.appending(path: "Journals/2026/2026-07-04.md")
            try FileManager.default.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("```prayer\nmode: hand\nhand:\n  - \(spelling)\n  - \(decomposed)\n  - \(composed)\n```\n".utf8).write(to: journal)
            batches.append(try generatedPrayerOps(vault))
        }
        let imported = try XCTUnwrap(batches[0].first { $0["op"] as? String == "importPrayerHand" })
        let entries = try XCTUnwrap(imported["entries"] as? [[String: Any]])
        let raw = try XCTUnwrap(imported["rawEntries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(raw.count, 3, "Raw occurrences remain, even when their labels have one identity")
        for row in entries + raw {
            XCTAssertEqual((row["label"] as? String)?.unicodeScalars.map(\.value), composed.unicodeScalars.map(\.value))
        }
        XCTAssertEqual((imported["source"] as? [String: String])?["contentHash"],
                       (batches[1][0]["source"] as? [String: String])?["contentHash"])
        let snapshot = try prayerSnapshot(model)
        let checked = run(batches.flatMap { $0 }, model, dryRun: true)
        XCTAssertTrue(checked.problems.isEmpty, "\(checked.problems)")
        XCTAssertEqual(checked.outcomes.map(\.status), ["would", "skip", "skip", "skip"])
        XCTAssertEqual(try prayerSnapshot(model), snapshot)
        XCTAssertTrue(run(batches[0], model).problems.isEmpty)
        let hand = try XCTUnwrap(model.actions.fetch(PrayerHand.self).first)
        XCTAssertEqual(hand.entriesJSON, try savedHandEntries(entries))
        XCTAssertEqual(Data(hand.provenanceJSON.utf8), Data(try ClaudeOps.prayerJSON(["version": 1, "rawEntries": raw, "blocks": imported["blocks"]!]).utf8),
                       "Original fence text keeps its composition; identities are NFC")
        let saved = try prayerSnapshot(model), history = model.actions.fetch(HistoryEvent.self).count
        XCTAssertEqual(run(batches[1], model).outcomes.map(\.status), ["skip", "skip"])
        XCTAssertEqual(try prayerSnapshot(model), saved)
        XCTAssertEqual(model.actions.fetch(HistoryEvent.self).count, history)
        let durable = StudyActions(context: ModelContext(container))
        XCTAssertEqual(durable.fetch(PrayerHand.self).count, 1)
        XCTAssertEqual(durable.fetch(PrayerImportItem.self).count, 1)

        var invalid = imported; invalid.removeValue(forKey: "source")
        invalid["uid"] = "duplicate-display"; invalid["candidateUID"] = "0/imported/duplicate-display"; invalid["on"] = "2026-07-05"
        invalid["entries"] = [["prayerUID": NSNull(), "label": composed], ["prayerUID": NSNull(), "label": decomposed]]
        let refused = run([try importOp(invalid, path: "Journals/2026/2026-07-05.md", fragment: "hand/2026-07-05")], model)
        XCTAssertFalse(refused.ran)
        XCTAssertTrue(refused.problems.joined().contains("duplicates"))
        XCTAssertEqual(try prayerSnapshot(model), saved)
    }

    func testImporterUnicodeSourcePathsHaveOneNFCIdentityInPlansAndDurableReceipts() throws {
        let model = makeModel()
        let spellings = [String(UnicodeScalar(0xE9)!), "e" + String(UnicodeScalar(0x301)!)]
        var batches: [[[String: Any]]] = []
        // Separate vaults keep this test independent of a filesystem's filename normalization.
        for (i, spelling) in spellings.enumerated() {
            let vault = folder.appending(path: "unicode-path-\(i)", directoryHint: .isDirectory)
            let request = vault.appending(path: "Prayer/Requests/\(spelling).md")
            try FileManager.default.createDirectory(at: request.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("---\ntype: prayer\nstatus: active\nlast_prayed: 2026-07-03\n---\n# Made-up recovery\nA wholly made-up request.\n\n## Updates\n- **2026-07-02** — Made-up development.\n".utf8).write(to: request)
            let journal = vault.appending(path: "Journals/\(spelling)/2026-07-04.md")
            try FileManager.default.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("```prayer\nhand: [\"[[Prayer/Requests/\(spellings[1 - i])]]\"]\n```\n".utf8).write(to: journal)
            batches.append(try generatedPrayerOps(vault))
        }
        XCTAssertEqual(batches.map(\.count), [8, 8])
        for (first, second) in zip(batches[0], batches[1]) {
            XCTAssertEqual(first["uid"] as? String, second["uid"] as? String)
            XCTAssertEqual(first["recordUID"] as? String, second["recordUID"] as? String)
            let a = first["source"] as? [String: String] ?? first.compactMapValues { $0 as? String }
            let b = second["source"] as? [String: String] ?? second.compactMapValues { $0 as? String }
            XCTAssertEqual(a["contentHash"], b["contentHash"])
            XCTAssertEqual(a["sourcePath"]?.unicodeScalars.map(\.value), b["sourcePath"]?.unicodeScalars.map(\.value))
            XCTAssertEqual(a["sourcePath"]?.unicodeScalars.map(\.value), a["sourcePath"]?.precomposedStringWithCanonicalMapping.unicodeScalars.map(\.value))
        }
        let checked = run(batches.flatMap { $0 }, model, dryRun: true)
        XCTAssertTrue(checked.problems.isEmpty, "\(checked.problems)")
        XCTAssertEqual(checked.outcomes.map(\.status), Array(repeating: ["would", "skip"], count: 4).flatMap { $0 } + Array(repeating: "skip", count: 8))
        XCTAssertTrue(model.actions.fetch(PrayerImportItem.self).isEmpty)
        let applied = run(batches[0], model)
        XCTAssertTrue(applied.problems.isEmpty, "\(applied.problems)")
        XCTAssertEqual(applied.outcomes.map(\.status), Array(repeating: ["did", "skip"], count: 4).flatMap { $0 })
        let saved = try prayerSnapshot(model), history = model.actions.fetch(HistoryEvent.self).count
        for batch in batches {
            XCTAssertEqual(run(batch, model, dryRun: true).outcomes.map(\.status), Array(repeating: "skip", count: 8))
            XCTAssertEqual(run(batch, model).outcomes.map(\.status), Array(repeating: "skip", count: 8))
        }
        XCTAssertEqual(try prayerSnapshot(model), saved)
        XCTAssertEqual(model.actions.fetch(HistoryEvent.self).count, history)
        XCTAssertEqual(model.actions.prayers().count, 1)
        XCTAssertEqual(model.actions.fetch(PrayerRevision.self).count, 1)
        XCTAssertEqual(model.actions.fetch(PrayerUpdate.self).count, 1)
        XCTAssertEqual(model.actions.fetch(PrayerEvent.self).count, 1)
        XCTAssertEqual(model.actions.fetch(PrayerHand.self).count, 1)
        let durable = StudyActions(context: ModelContext(container))
        XCTAssertEqual(durable.fetch(PrayerImportItem.self).count, 4)
        for op in batches[1] where op["source"] != nil {
            let source = try XCTUnwrap(op["source"] as? [String: String]), uid = try XCTUnwrap(op["uid"] as? String)
            let alternate = PrayerImportSource(sourcePath: try XCTUnwrap(source["sourcePath"]).decomposedStringWithCanonicalMapping,
                                              fragmentKey: try XCTUnwrap(source["fragmentKey"]), contentHash: try XCTUnwrap(source["contentHash"]))
            let accepted = try XCTUnwrap(durable.acceptedPrayerImport(alternate, recordUID: uid))
            XCTAssertEqual(accepted.sourcePath.unicodeScalars.map(\.value), alternate.sourcePath.unicodeScalars.map(\.value))
            if op["op"] as? String == "importPrayer" {
                XCTAssertEqual(accepted.lastImportedRevisionUID, model.actions.prayerHeads(uid).first?.uid)
            }
        }
    }

    func testPrayerImportNFCKeysAndDuplicateReceiptsConverge() throws {
        let composed = String(UnicodeScalar(0xE9)!), decomposed = "e" + String(UnicodeScalar(0x301)!)
        let hash = String(repeating: "a", count: 64)
        let first = PrayerImportSource(sourcePath: "Prayer/Requests/\(composed).md", fragmentKey: composed, contentHash: hash)
        let second = PrayerImportSource(sourcePath: "Prayer/Requests/\(decomposed).md", fragmentKey: decomposed, contentHash: hash)
        XCTAssertTrue(first.matches("Prayer/Requests/\(decomposed).md", decomposed))
        XCTAssertTrue(first.accepts(second))
        XCTAssertEqual(first, second)
        XCTAssertEqual(Set([first.identity, second.identity]).count, 1)
        let plan = ClaudeOps.Plan()
        plan.prayerImports[composed] = [first]
        XCTAssertEqual(plan.prayerImports[decomposed], [first])
        plan.prayerImports[decomposed] = [second]
        XCTAssertEqual(plan.prayerImports.count, 1)

        let model = makeModel()
        for spelling in [composed, decomposed] {
            model.context.insert(PrayerImportItem(sourcePath: "Prayer/Requests/\(spelling).md", fragmentKey: spelling,
                                                 contentHash: hash, recordUID: spelling, lastImportedRevisionUID: spelling))
        }
        try model.context.save()
        let durable = StudyActions(context: ModelContext(container))
        for (source, uid) in [(first, composed), (second, decomposed)] {
            let accepted = try XCTUnwrap(durable.acceptedPrayerImport(source, recordUID: uid))
            XCTAssertEqual(accepted.recordUID.precomposedStringWithCanonicalMapping, composed)
            XCTAssertEqual(accepted.lastImportedRevisionUID?.precomposedStringWithCanonicalMapping, composed)
            XCTAssertEqual(accepted.fragmentKey.precomposedStringWithCanonicalMapping, composed)
            try durable.recordPrayerImportItem(source, recordUID: uid)
        }
        XCTAssertEqual(durable.fetch(PrayerImportItem.self).count, 2, "A canonical repair adds no physical receipt")
        XCTAssertThrowsError(try durable.acceptedPrayerImport(first, recordUID: "different"))
        let changed = PrayerImportSource(sourcePath: second.sourcePath, fragmentKey: second.fragmentKey, contentHash: String(repeating: "b", count: 64))
        XCTAssertThrowsError(try durable.acceptedPrayerImport(changed, recordUID: decomposed))
    }

    func testUnicodeSourceRepairAndHandBlockReferencesUseNFC() throws {
        let model = makeModel()
        let composed = "Prayer/Requests/" + String(UnicodeScalar(0xE9)!) + ".md"
        let decomposed = "Prayer/Requests/e" + String(UnicodeScalar(0x301)!) + ".md"
        var payload = try importedRequest(); payload.removeValue(forKey: "source")
        let imported = try importOp(payload, path: composed)
        var canonical = try tracker(imported); canonical["sourcePath"] = decomposed
        var renamed = canonical; renamed["sourcePath"] = "Prayer/Requests/Renamed.md"
        let ops = [imported, canonical, renamed, try tracker(imported), canonical]
        let checked = run(ops, model, dryRun: true)
        XCTAssertTrue(checked.problems.isEmpty, "\(checked.problems)")
        XCTAssertEqual(checked.outcomes.map(\.status), ["would", "skip", "would", "skip", "skip"])
        let applied = run(ops, model)
        XCTAssertTrue(applied.problems.isEmpty, "\(applied.problems)")
        XCTAssertEqual(applied.outcomes.map(\.status), ["did", "skip", "did", "skip", "skip"])
        XCTAssertEqual(model.actions.fetch(PrayerImportItem.self).count, 2, "Only a real rename adds an alias")
        try checkedRunRepeated(canonical, model)
        try checkedRunRepeated(renamed, model)

        let blockPath = "Journals/" + String(UnicodeScalar(0xE9)!) + "/2026-07-04.md"
        let otherPath = "Journals/e" + String(UnicodeScalar(0x301)!) + "/2026-07-04.md"
        let entry: [String: Any] = ["prayerUID": NSNull(), "label": "Unknown"]
        let hand: [String: Any] = ["op": "importPrayerHand", "uid": "unicode-block", "on": "2026-07-04",
                                   "candidateUID": "0/imported/unicode-block", "sourceKind": "imported", "algorithmVersion": 1,
                                   "entries": [entry], "rawEntries": [entry.merging(["sourcePath": otherPath, "folder": "Prayer/Requests", "block": 1, "list": 1, "position": 1]) { _, b in b }],
                                   "blocks": [["sourcePath": blockPath, "block": 1, "text": "hand: [Unknown]\n"]]]
        var invalid = hand
        invalid["blocks"] = [["sourcePath": blockPath, "block": 1, "text": ""],
                             ["sourcePath": otherPath, "block": 1, "text": "hand: [Unknown]\n"]]
        let before = try prayerSnapshot(model)
        let refused = run([try importOp(invalid, path: blockPath, fragment: "hand/2026-07-04")], model)
        XCTAssertFalse(refused.ran)
        XCTAssertTrue(refused.problems.joined().contains("distinct source/fence identities"))
        XCTAssertEqual(try prayerSnapshot(model), before)
        try checkedRunRepeated(importOp(hand, path: otherPath, fragment: "hand/2026-07-04"), model)
        let saved = try XCTUnwrap(model.actions.fetch(PrayerHand.self).first)
        let provenance = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(saved.provenanceJSON.utf8)) as? [String: Any])
        let raw = try XCTUnwrap(provenance["rawEntries"] as? [[String: Any]])
        XCTAssertEqual((raw[0]["sourcePath"] as? String)?.unicodeScalars.map(\.value), blockPath.unicodeScalars.map(\.value))
    }

    func testUndatedMonumentAndTappedEvidenceSurviveImport() throws {
        let model = makeModel()
        var payload = try importedRequest("monument"); payload.removeValue(forKey: "source")
        payload["isMonument"] = true; payload["status"] = "answered"; payload["answer"] = "Verbatim story\n"
        try checkedRunRepeated(importOp(payload), model)
        let item = try XCTUnwrap(model.actions.prayer("monument"))
        XCTAssertTrue(item.isAnswered); XCTAssertNil(item.answeredAt); XCTAssertNil(item.prayerAnsweredOn)
        XCTAssertEqual(item.answer, "Verbatim story\n")
        _ = try model.actions.prayed(prayerUID: item.id, on: "2026-07-03")
        let event = try importOp(["op": "importPrayerEvent", "uid": "prayed/monument/2026-07-03", "prayerUID": item.id,
                                  "on": "2026-07-03", "evidence": "imported"], fragment: "last_prayed/2026-07-03")
        try checkedRunRepeated(event, model)
        XCTAssertEqual(model.actions.fetch(PrayerEvent.self).count, 1)
        XCTAssertEqual(model.actions.prayerEvents().first?.evidence, "tapped")
        XCTAssertEqual(model.actions.fetch(PrayerImportItem.self).count, 2)
        try model.actions.removePrayerEvent(XCTUnwrap(model.actions.prayerEvents().first))
        try checkedRunRepeated(event, model)
        XCTAssertTrue(model.actions.prayerEvents().isEmpty)
    }

    func testMalformedHandProvenanceIsRefusedBeforeAnyMutation() throws {
        let model = makeModel()
        let valid: [String: Any] = ["op": "importPrayerHand", "uid": "bad-hand", "on": "2026-07-04", "candidateUID": "0/imported/bad-hand",
                                  "sourceKind": "imported", "algorithmVersion": 1, "entries": [], "rawEntries": [],
                                  "blocks": [["sourcePath": "Journals/2026/2026-07-04.md", "block": 1, "text": ""]]]
        for changed: [String: Any] in [
            ["blocks": []],
            ["blocks": [["sourcePath": "Journals/2026/2026-07-04.md", "block": 0, "text": ""]]],
            ["blocks": [["sourcePath": "Journals/2026/2026-07-04.md", "block": true, "text": ""]]],
            ["rawEntries": [["prayerUID": NSNull(), "label": "Unknown", "sourcePath": "Journals/2026/2026-07-04.md", "block": 1, "list": 1, "position": 0, "folder": "Prayer/Requests"]]],
            ["entries": [["prayerUID": NSNull(), "label": "No raw source occurrence"]]],
            ["candidateUID": "dealer-candidate"],
            ["algorithmVersion": 2],
        ] {
            let op = try importOp(valid.merging(changed) { _, b in b }, path: "Journals/2026/2026-07-04.md", fragment: "hand/2026-07-04")
            let report = run([op], model)
            XCTAssertFalse(report.ran); XCTAssertFalse(report.problems.isEmpty)
            XCTAssertTrue(model.actions.fetch(PrayerHand.self).isEmpty)
            XCTAssertTrue(model.actions.fetch(PrayerImportItem.self).isEmpty)
        }
    }

    func testImportScriptFixtureThroughNativeCheckRunReplayAndArchive() throws {
        let model = makeModel()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let out = folder.appending(path: "import", directoryHint: .isDirectory)
        func script(_ dry: Bool) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.currentDirectoryURL = root
            process.arguments = ["python3", "scripts/import_prayer.py", "--vault", "tests/fixtures/prayer-vault", "--out", out.path] + (dry ? ["--dry-run"] : [])
            let pipe = Pipe(); process.standardOutput = pipe; process.standardError = pipe
            try process.run()
            let result = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: result, as: UTF8.self))
        }
        try script(true)
        let namesURL = out.appending(path: "names.json"), datesURL = out.appending(path: "dates.json")
        var names = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: namesURL)) as? [String: Any])
        var choices = try XCTUnwrap(names["names"] as? [[String: Any]])
        for i in choices.indices {
            choices[i]["kind"] = "topic"; choices[i]["personUID"] = NSNull(); choices[i]["personName"] = NSNull()
        }
        names["names"] = choices
        try Data(ClaudeOps.prayerJSON(names).utf8).write(to: namesURL)
        var dates = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: datesURL)) as? [String: Any])
        var dateChoices = try XCTUnwrap(dates["dates"] as? [[String: Any]])
        for i in dateChoices.indices { dateChoices[i]["choice"] = "2026-09-17" }
        dates["dates"] = dateChoices
        try Data(ClaudeOps.prayerJSON(dates).utf8).write(to: datesURL)
        try script(false)
        let batches = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasSuffix(".ops.json") }.sorted { $0.path < $1.path }
        XCTAssertFalse(batches.isEmpty)
        for batch in batches {
            var file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: batch)) as? [String: Any])
            file["model"] = "local-import"; file["author"] = "The author"; file["request"] = "Import made-up fixture"
            file["dryRun"] = true
            let checked = ClaudeOps.run(file, name: batch.lastPathComponent, model: model)
            XCTAssertTrue(checked.problems.isEmpty, "\(checked.problems)")
            file["dryRun"] = false
            let applied = ClaudeOps.run(file, name: batch.lastPathComponent, model: model)
            XCTAssertTrue(applied.problems.isEmpty, "\(applied.problems)")
            let snapshot = try prayerSnapshot(model)
            let replay = ClaudeOps.run(file, name: batch.lastPathComponent, model: model)
            XCTAssertTrue(replay.outcomes.allSatisfy { $0.status == "skip" })
            XCTAssertEqual(try prayerSnapshot(model), snapshot)
        }
        XCTAssertEqual(model.actions.prayers().filter { $0.kind == .request }.count, 6)
        XCTAssertEqual(model.actions.fetch(PrayerUpdate.self).count, 2)
        XCTAssertEqual(model.actions.fetch(PrayerHand.self).count, 2)
        XCTAssertEqual(model.actions.fetch(PrayerEvent.self).count, 3)
        XCTAssertEqual(model.actions.fetch(PrayerImportItem.self).count, 13)
        let day = "2026-06-15"
        let saved = try XCTUnwrap(model.actions.fetch(PrayerHand.self).first { $0.on == day })
        let entries = try JSONDecoder().decode([Prayers.HandEntry].self, from: Data(saved.entriesJSON.utf8))
        XCTAssertEqual(entries.map(\.title), ["Ari- recovery", "Missing historical title", "Al"])
        XCTAssertNotNil(entries[0].prayerUID)
        XCTAssertNil(entries[1].prayerUID)
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: day + "T12:00:00Z"))
        _ = try model.actions.setPrayerSettings(timeZoneID: "UTC")
        // The imported candidate still wins over an already-dealt candidate on cut-over day.
        model.context.insert(PrayerHand(on: day, candidateUID: "z/dealt", entriesJSON: "[]"))
        try model.context.save()
        let presentation = try model.actions.prayerPresentation(at: instant)
        XCTAssertFalse(presentation.didSave)
        XCTAssertEqual(presentation.presentation.hand.candidateUID, saved.candidateUID)
        XCTAssertEqual(presentation.presentation.hand.rows.map(\.entry), entries)
        XCTAssertEqual(presentation.presentation.hand.rows[0].item?.id, entries[0].prayerUID)
        XCTAssertNil(presentation.presentation.hand.rows[1].item)
        XCTAssertEqual(model.actions.prayerEvents(on: day).count, 0, "the hand never implies Prayed")

        func checkReads(_ archive: Data, name: String) throws {
            let file = folder.appending(path: name + ".json")
            try archive.write(to: file)
            let source = folder.appending(path: "read-source", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try Data(exampleSource.utf8).write(to: source.appending(path: "Example 01.md"))
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.currentDirectoryURL = root
            process.arguments = ["python3", "tests/fixtures/read_prayer_archive.py", file.path, source.path, day]
            let stdout = Pipe(), stderr = Pipe()
            process.standardOutput = stdout; process.standardError = stderr
            try process.run()
            let output = stdout.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
            let reads = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [String: Any])
            for key in ["prayer-hand", "prayers", "mcp_prayer_hand", "mcp_prayers"] {
                let result = try XCTUnwrap(reads[key] as? [String: Any])
                let hand = try XCTUnwrap(result["hand"] as? [String: Any])
                XCTAssertEqual(hand["candidate_uid"] as? String, saved.candidateUID)
                let rows = try XCTUnwrap(hand["entries"] as? [[String: Any]])
                XCTAssertEqual(rows.compactMap { $0["title"] as? String }, entries.map(\.title))
                XCTAssertEqual(rows[0]["prayerUID"] as? String, entries[0].prayerUID)
                XCTAssertTrue(rows[1]["prayerUID"] is NSNull)
            }
            for title in entries.map(\.title) { XCTAssertTrue((reads["text"] as? String)?.contains(title) == true) }
        }
        let archive = try StudyExport.data(model.context)
        try checkReads(archive, name: "imported-archive")
        let section = try Prayers.exportRows(model.context)
        XCTAssertFalse(try ClaudeOps.prayerJSON(section).contains("PRIVATE JOURNAL SENTINEL"))
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(archive, context: fresh.mainContext)
        try fresh.mainContext.save()
        XCTAssertEqual(try ClaudeOps.prayerJSON(Prayers.exportRows(fresh.mainContext)), try ClaudeOps.prayerJSON(section))
        let restored = StudyActions(context: fresh.mainContext)
        let restoredPresentation = try restored.prayerPresentation(at: instant)
        XCTAssertFalse(restoredPresentation.didSave)
        XCTAssertEqual(restoredPresentation.presentation.hand.rows.map(\.entry), entries)
        XCTAssertEqual(restoredPresentation.presentation.hand.rows[0].item?.id, entries[0].prayerUID)
        XCTAssertEqual(restored.prayers().filter { $0.kind == .request }.count, 6)
        try checkReads(StudyExport.data(fresh.mainContext), name: "restored-archive")
    }
}
