import Foundation
import SwiftData
import XCTest

extension PrayerIntegrationTests {
    func testLegacyAndCanonicalHandEntriesKeepTitlesThroughPresentationAndRestore() throws {
        _ = try actions.setPrayerSettings(timeZoneID: "UTC")
        _ = try actions.addPrayer(title: "Current request title", body: "Made-up words", uid: "legacy")
        let json = "[{\"prayerUID\":\"legacy\",\"label\":\"Frozen legacy title\"},{\"prayerUID\":null,\"title\":\"Unresolved canonical title\"},{\"prayerUID\":null,\"title\":\"Canonical wins\",\"label\":\"Obsolete alias\"}]"
        let saved = PrayerHand(on: "2026-10-12", candidateUID: "a", entriesJSON: json, source: "imported")
        container.mainContext.insert(saved)
        try container.mainContext.save()
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-12T12:00:00Z"))
        let expected = ["Frozen legacy title", "Unresolved canonical title", "Canonical wins"]
        let loaded = try actions.prayerPresentation(at: instant)
        XCTAssertFalse(loaded.didSave)
        XCTAssertEqual(loaded.presentation.hand.rows.map { $0.entry.title }, expected)
        XCTAssertEqual(loaded.presentation.hand.rows[0].item?.title, "Current request title", "snapshots never follow later edits")
        let encoded = try JSONEncoder().encode(loaded.presentation.hand.rows.map(\.entry))
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [[String: Any]])
        XCTAssertTrue(rows.allSatisfy { $0["label"] == nil && $0["title"] is String })
        XCTAssertTrue(rows[1]["prayerUID"] is NSNull)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(try restored.prayerPresentation(at: instant).presentation.hand.rows.map { $0.entry.title }, expected)
        XCTAssertEqual(restored.fetch(PrayerHand.self).first?.entriesJSON, json, "restore keeps old archives intact")
    }

    func testDrawingSaveOnlyAdvancesGlobalWinnersAndKeepsAnswersAndTombstones() throws {
        let drawing = try actions.saveDrawing(page)
        let elsewhere = try actions.saveDrawing(page)
        let next = try actions.saveDrawing(page)
        let n = try note(DrawingFormat.reference(drawing.uid))
        let sermon = try actions.startSermon(title: "Synthetic prayer sermon", heldOn: "2026-10-12")
        try actions.put(n, in: sermon)
        let future = Date.now.addingTimeInterval(3600)
        func copy(_ uid: String, drawing: String, at: Date) -> QuestionFlag {
            let f = QuestionFlag(uid: uid, noteUID: n.uid, purpose: .prayer)
            f.drawingUID = drawing; f.label = uid
            f.region = CGRect(x: 10, y: 20, width: 30, height: 40)
            f.createdAt = early; f.updatedAt = at
            container.mainContext.insert(f)
            return f
        }
        let staleAnswer = copy("answered", drawing: drawing.uid, at: early)
        staleAnswer.answer = "Obsolete answer"
        let answered = copy(staleAnswer.uid, drawing: drawing.uid, at: future)
        answered.prayerState = "answered"; answered.prayerAnsweredOn = "2026-10-12"
        answered.answer = "Current answer"; answered.answerNoteUID = n.uid
        let staleRemoval = copy("removed", drawing: drawing.uid, at: early)
        let removed = copy(staleRemoval.uid, drawing: drawing.uid, at: later)
        removed.removedAt = later
        let staleMoved = copy("moved", drawing: drawing.uid, at: early)
        let moved = copy(staleMoved.uid, drawing: elsewhere.uid, at: later)
        try container.mainContext.save()

        try actions.recordQuestions(nil, noteUID: n.uid, drawing: next.uid, replacing: drawing.uid)
        _ = try actions.edit(n, from: actions.current(n), body: DrawingFormat.reference(next.uid))
        XCTAssertEqual(staleAnswer.updatedAt, early)
        XCTAssertEqual(staleRemoval.updatedAt, early)
        XCTAssertEqual(staleMoved.updatedAt, early)
        XCTAssertGreaterThan(answered.updatedAt, future, "a future clock must not let a stale copy win")
        XCTAssertEqual(answered.drawingUID, next.uid)
        XCTAssertEqual(removed.updatedAt, later)
        XCTAssertEqual(moved.drawingUID, elsewhere.uid, "a hidden old page cannot move the winner")
        let listed = try XCTUnwrap(actions.prayers(of: n).first)
        XCTAssertEqual(listed.id, answered.uid)
        XCTAssertTrue(listed.isAnswered)
        XCTAssertEqual(listed.answer, "Current answer")
        XCTAssertEqual(listed.answerNoteUID, n.uid)
        XCTAssertEqual(listed.prayerAnsweredOn, "2026-10-12")
        XCTAssertEqual(actions.prayers(of: sermon).map(\.id), [answered.uid])
        XCTAssertEqual(actions.allPrayers().map(\.id), [answered.uid])
        XCTAssertEqual(actions.questionMarks(onDrawing: next.uid).map(\.id), [answered.uid])
        XCTAssertNil(actions.prayer(removed.uid))
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext)
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(restored.prayer(answered.uid)?.answer, "Current answer")
        XCTAssertEqual(restored.prayer(answered.uid)?.prayerAnsweredOn, "2026-10-12")
        XCTAssertNil(restored.prayer(removed.uid))
        XCTAssertEqual(restored.questionFlag(moved.uid)?.drawingUID, elsewhere.uid)
    }

    func testMonumentEditThroughStaleFlagDoesNotAdvanceOlderTombstone() throws {
        var request = Prayers.Request(title: "A made-up monument", body: "An original story")
        request.isMonument = true
        let live = try actions.addPrayer(request, uid: "monument-copy", at: later)
        let episode = try XCTUnwrap(actions.prayerAnswerEpisodes(live.uid).first)
        _ = try actions.editPrayerAnswer(episodeUID: episode.uid, on: "2026-10-11", text: "The answer survives", from: episode.uid)
        let removed = QuestionFlag(uid: live.uid, kind: "request", purpose: .prayer)
        removed.label = live.label; removed.removedAt = early; removed.updatedAt = early
        container.mainContext.insert(removed)
        try container.mainContext.save()
        let base = try XCTUnwrap(actions.prayerHeads(live.uid).first)
        request.body = "A revised story"
        try actions.editPrayerDetails(live, request, from: base, at: Date(timeIntervalSince1970: 3000))
        // A later edit supplied an old reference must resolve it, even with a clock behind the winner.
        try actions.editPrayerDetails(removed, request, from: actions.prayerHeads(live.uid).first, at: early)
        XCTAssertEqual(removed.updatedAt, early)
        XCTAssertEqual(removed.removedAt, early)
        XCTAssertGreaterThan(live.updatedAt, later)
        let item = try XCTUnwrap(actions.prayer(live.uid))
        XCTAssertTrue(item.isAnswered)
        XCTAssertEqual(item.answer, "The answer survives")
        XCTAssertEqual(item.prayerAnsweredOn, "2026-10-11")
        XCTAssertEqual(try actions.prayerAnswerEpisodes(live.uid).count, 1)
        XCTAssertEqual(try actions.prayerVersionHeads(PrayerAnswerRevision.self, targetUID: episode.uid).first.map {
            try PrayerSchema.decode(PrayerSchema.Answer.self, $0.payloadJSON).text
        }, "The answer survives")
        XCTAssertEqual(item.details?.body, request.body)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(container.mainContext)) as? [String: Any])
        let section = try XCTUnwrap(archive["question_study"] as? [String: Any])
        let rows = try XCTUnwrap(section["questions"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows[0]["removed_at"] is NSNull)
        XCTAssertEqual(rows[0]["answer"] as? String, item.answer)
    }

    func testKindChangesKeepDateOnlyAndUndatedAnswersAndEveryReopenClearsThem() throws {
        for to in [QuestionPurpose.question, .action] {
            for mode in ["exact-day", "undated", "timestamp"] {
                let drawing = try actions.saveDrawing(page)
                let n = try note(DrawingFormat.reference(drawing.uid))
                let flag = try actions.flagQuestion(on: n, drawing: drawing.uid,
                    region: CGRect(x: 10, y: 20, width: 30, height: 40), label: mode, purpose: .prayer)
                _ = try actions.answer(flag, text: "Retained story", on: .some(mode == "exact-day" ? "2026-10-12" : nil),
                                       at: mode == "timestamp" ? later : nil)
                let baseline = actions.questionMarks(onDrawing: drawing.uid)
                var changed = baseline
                changed[0].purpose = to
                let next = try actions.saveDrawing(page)
                // Change in the drawing box, then read in the ordinary question/action lists.
                try actions.recordQuestions(changed, baseline: baseline, noteUID: n.uid, drawing: next.uid, replacing: drawing.uid)
                _ = try actions.edit(n, from: actions.current(n), body: DrawingFormat.reference(next.uid))
                let item = try XCTUnwrap(actions.question(flag.uid))
                XCTAssertEqual(item.purpose, to)
                XCTAssertTrue(item.isAnswered, "\(mode) remains answered after a box kind change")
                XCTAssertEqual(item.answeredAt, mode == "timestamp" ? later : nil)
                XCTAssertEqual(flag.prayerAnsweredOn, mode == "exact-day" ? "2026-10-12" : nil)
                XCTAssertFalse(actions.questions(of: n, answered: true, purpose: to).isEmpty)
                // Changing through a list also keeps state and never invents an answer date.
                XCTAssertTrue(try actions.changeKind(flag, to: .prayer))
                XCTAssertTrue(try XCTUnwrap(actions.prayer(flag.uid)).isAnswered)
                XCTAssertTrue(try actions.changeKind(flag, to: to))
                try actions.reopen(flag)
                XCTAssertNil(flag.answeredAt)
                XCTAssertNil(flag.prayerAnsweredOn)
                XCTAssertEqual(flag.prayerState, "active")
                XCTAssertEqual(flag.answer, "Retained story")
                // Back through the box after reopening: neither marker can resurrect an answer.
                let opened = actions.questionMarks(onDrawing: next.uid)
                var back = opened; back[0].purpose = .prayer
                try actions.recordQuestions(back, baseline: opened, noteUID: n.uid, drawing: next.uid, replacing: next.uid)
                XCTAssertFalse(try XCTUnwrap(actions.prayer(flag.uid)).isAnswered)
                let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext)
                XCTAssertFalse(try XCTUnwrap(StudyActions(context: fresh.mainContext).prayer(flag.uid)).isAnswered)
            }
        }
    }
}

extension ClaudeOpsTests {
    func testDateOnlyKindChangesAndReopenByOpsKeepOneAnswerState() throws {
        let model = makeModel()
        for to in [QuestionPurpose.question, .action] {
            for timestamp in [false, true] {
                let drawing = try model.actions.saveDrawing(DrawingData(width: 1000, height: 800, paper: "plain", strokes: [
                    .init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [300, 120, 0.5]])]))
                let n = try model.actions.newNote(anchor(1), body: DrawingFormat.reference(drawing.uid))
                let flag = try model.actions.flagQuestion(on: n, drawing: drawing.uid,
                    region: CGRect(x: 10, y: 20, width: 30, height: 40), purpose: .prayer)
                _ = try model.actions.answer(flag, text: "An answer story", on: .some("2026-10-12"), at: timestamp ? Date.now : nil)
                let changed = run([["op": "changeQuestionKind", "question": flag.uid, "to": to.rawValue]], model)
                XCTAssertTrue(changed.problems.isEmpty, "\(changed.problems)")
                XCTAssertTrue(try XCTUnwrap(model.actions.question(flag.uid)).isAnswered)
                XCTAssertEqual(flag.answeredAt == nil, !timestamp)
                let reopened = run([["op": "reopenQuestion", "question": flag.uid]], model)
                XCTAssertTrue(reopened.problems.isEmpty, "\(reopened.problems)")
                XCTAssertEqual(reopened.outcomes.map(\.status), ["did"])
                XCTAssertNil(flag.answeredAt)
                XCTAssertNil(flag.prayerAnsweredOn)
                XCTAssertEqual(flag.prayerState, "active")
                XCTAssertEqual(run([["op": "reopenQuestion", "question": flag.uid]], model).outcomes.map(\.status), ["skip"])
                let back = run([["op": "changeQuestionKind", "question": flag.uid, "to": "prayer"]], model)
                XCTAssertTrue(back.problems.isEmpty, "\(back.problems)")
                XCTAssertFalse(try XCTUnwrap(model.actions.prayer(flag.uid)).isAnswered)
                XCTAssertEqual(flag.answer, "An answer story")
            }
        }
    }
}
