import SwiftData
import XCTest

@MainActor
final class PrayerIntegrationTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var actions: StudyActions!
    let early = Date(timeIntervalSince1970: 1_000)
    let later = Date(timeIntervalSince1970: 2_000)
    let page = DrawingData(width: 1000, height: 800, paper: "plain", strokes: [
        .init(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [40, 60, 0.5]]),
    ])

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        actions = StudyActions(context: container.mainContext)
    }

    func note(_ body: String) throws -> Note {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        return try actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: body)
    }

    func testOpenTypedPrayerMaterializesWithoutAnsweringAndSharesEveryReader() throws {
        let sermon = try actions.startSermon(title: "A made-up sermon", heldOn: "2026-10-12")
        let n = try note("Prayer: Courage for Robin\n? Why now?\nAction: Call Robin")
        try actions.put(n, in: sermon)
        let item = try XCTUnwrap(actions.prayers(of: n).first)
        XCTAssertNil(item.flag)
        let details = try actions.addToDailyPrayers(item, subjectKind: "person", personUID: "10000000-0000-4000-8000-000000000001", personName: "Robin")
        XCTAssertEqual(details.uid, item.id)
        XCTAssertEqual(details.personUID, "10000000-0000-4000-8000-000000000001")
        let linked = try actions.addToDailyPrayers(item, subjectKind: "person", personUID: "10000000-0000-4000-8000-000000000002", personName: "Aster")
        XCTAssertEqual(linked.uid, item.id)
        XCTAssertEqual(actions.prayerDetails(item.id)?.personUID, "10000000-0000-4000-8000-000000000002")
        _ = try actions.addToDailyPrayers(item)
        XCTAssertEqual(actions.prayerDetails(item.id)?.personUID, "10000000-0000-4000-8000-000000000002", "adding again keeps the person link")
        XCTAssertEqual(actions.fetch(QuestionFlag.self).count, 1)
        XCTAssertNil(actions.questionFlag(item.id)?.answeredAt)
        XCTAssertEqual(actions.questionFlag(item.id)?.prayerState, "")
        XCTAssertFalse(try XCTUnwrap(actions.prayer(item.id)).isAnswered)
        XCTAssertEqual(actions.prayers(of: sermon).map(\.id), [item.id])
        XCTAssertEqual(actions.allPrayers().map(\.id), [item.id])
        XCTAssertEqual(actions.questionsAndPrayers(of: n).map(\.purpose), [.prayer, .question, .action])
        try actions.answer(try XCTUnwrap(actions.prayer(item.id)), text: "An encouraging visit", on: .some("2026-10-12"))
        XCTAssertTrue(try XCTUnwrap(actions.question(item.id)).isAnswered)
        XCTAssertTrue(try XCTUnwrap(actions.prayers(of: sermon).first).isAnswered)
        XCTAssertTrue(try XCTUnwrap(actions.allPrayers().first).isAnswered)
        XCTAssertEqual(actions.prayerEvents().count, 0, "answering never records prayer")
        XCTAssertEqual(actions.allQuestions().map(\.title), ["Why now?"])
        XCTAssertEqual(actions.allActions().map(\.title), ["Call Robin"])
    }

    func testStandaloneAndUndatedMonumentNeedNoNoteAndReopenClearsBothMarkers() throws {
        var request = Prayers.Request(title: "A thankful monument", body: "A made-up answer story")
        request.isMonument = true
        let flag = try actions.addPrayer(request, uid: "monument", at: early)
        let item = try XCTUnwrap(actions.prayer(flag.uid))
        XCTAssertEqual(item.kind, .request)
        XCTAssertNil(item.note)
        XCTAssertNil(item.questionItem)
        XCTAssertTrue(item.isAnswered)
        XCTAssertNil(item.answeredAt)
        XCTAssertNil(item.prayerAnsweredOn, "don't guess an exact date")
        XCTAssertEqual(actions.fetch(Note.self).count, 0)
        XCTAssertEqual(actions.prayers(answered: false).count, 0)
        flag.answeredAt = later
        flag.prayerAnsweredOn = "2026-10-12"
        try container.mainContext.save()
        try actions.reopen(flag)
        XCTAssertEqual(flag.prayerState, "active")
        XCTAssertNil(flag.answeredAt)
        XCTAssertNil(flag.prayerAnsweredOn)
        XCTAssertFalse(try XCTUnwrap(actions.prayer(flag.uid)).isAnswered)
        XCTAssertEqual(flag.answer, "", "reopen doesn't invent an answer")
        try actions.restPrayer(try XCTUnwrap(actions.prayer(flag.uid)))
        XCTAssertTrue(try XCTUnwrap(actions.prayer(flag.uid)).isResting)
        try actions.reopen(flag)
        XCTAssertFalse(try XCTUnwrap(actions.prayer(flag.uid)).isResting)
    }

    func testOneAnsweredRuleAcrossInkTypedAndRequests() throws {
        let drawing = try actions.saveDrawing(page)
        let n = try note("Prayer: A typed prayer\n" + DrawingFormat.reference(drawing.uid))
        let ink = try actions.flagQuestion(on: n, drawing: drawing.uid, region: CGRect(x: 10, y: 20, width: 30, height: 40), purpose: .prayer)
        let typed = try actions.materializePrayer(XCTUnwrap(actions.prayers(of: n).first { $0.kind == .typed }))
        let request = try actions.addPrayer(title: "A request", body: "Made-up words")
        for flag in [ink, typed, request] {
            flag.prayerState = "answered"
            flag.answeredAt = nil
            try container.mainContext.save()
            XCTAssertTrue(try XCTUnwrap(actions.prayer(flag.uid)).isAnswered)
            try actions.reopen(flag)
            _ = try actions.answer(flag, text: "A new answer episode", on: .some(nil), at: later)
            XCTAssertTrue(try XCTUnwrap(actions.prayer(flag.uid)).isAnswered, "a timestamp-backed episode also means answered")
            try actions.reopen(flag)
            XCTAssertFalse(try XCTUnwrap(actions.prayer(flag.uid)).isAnswered)
        }
    }

    func testChangedTypedWordsKeepCanonicalPrayerHistoryAndRequireExplicitRelink() throws {
        let n = try note("Prayer: Courage for Robin")
        let old = try XCTUnwrap(actions.prayers(of: n).first)
        _ = try actions.addToDailyPrayers(old)
        let event = try actions.prayed(prayerUID: old.id, on: "2026-10-12")
        _ = try actions.edit(n, from: actions.current(n), body: "Prayer: A different request")
        let changed = try XCTUnwrap(actions.prayer(old.id))
        XCTAssertTrue(changed.sourceChanged)
        XCTAssertEqual(changed.questionItem?.sourceChanged, true, "the note row offers an explicit relink choice")
        XCTAssertEqual(changed.text, "Courage for Robin")
        XCTAssertEqual(actions.prayerEvents().first?.id, event.uid)
        let fresh = try XCTUnwrap(actions.prayers(of: n).first)
        XCTAssertNotEqual(fresh.id, old.id)
        XCTAssertNil(fresh.details, "no history moves to another line")
        try actions.trash(n)
        XCTAssertNotNil(actions.prayer(old.id), "a promoted prayer survives its source's Trash")
    }

    func testExplicitSourceRelinkKeepsCanonicalUIDAndEvents() throws {
        let old = try note("Prayer: Original words")
        let item = try XCTUnwrap(actions.prayers(of: old).first)
        _ = try actions.addToDailyPrayers(item)
        _ = try actions.prayed(prayerUID: item.id, on: "2026-10-12")
        let target = try note("Prayer: Revised words")
        let flag = try XCTUnwrap(actions.questionFlag(item.id))
        // The join lane makes this mutation through an explicit StudyActions relink action.
        flag.noteUID = target.uid; flag.label = "Revised words"; flag.updatedAt = .now
        try container.mainContext.save()
        XCTAssertEqual(actions.prayers(of: target).map(\.id), [item.id])
        XCTAssertTrue(actions.prayers(of: old).isEmpty, "the former source cannot duplicate the same prayer")
        XCTAssertEqual(actions.prayer(item.id)?.note?.uid, target.uid)
        XCTAssertEqual(actions.prayer(item.id)?.sourceChanged, false)
        XCTAssertEqual(actions.prayerEvents().first?.prayerUID, item.id)
    }

    func testRemovedInkSourceKeepsPromotedPrayerButExplicitRemovalIsRecoverable() throws {
        let drawing = try actions.saveDrawing(page)
        let n = try note(DrawingFormat.reference(drawing.uid))
        let f = try actions.flagQuestion(on: n, drawing: drawing.uid, region: CGRect(x: 10, y: 20, width: 30, height: 40), label: "For the neighbours", purpose: .prayer)
        _ = try actions.addToDailyPrayers(XCTUnwrap(actions.prayer(f.uid)))
        let baseline = actions.questionMarks(onDrawing: drawing.uid)
        var replacement = page
        replacement.strokes.append(.init(tool: "pen", color: "ink", size: 3, points: [[70, 80, 0.5], [100, 110, 0.5]]))
        let next = try actions.saveDrawing(replacement)
        try actions.recordQuestions([], baseline: baseline, noteUID: n.uid, drawing: next.uid, replacing: drawing.uid)
        _ = try actions.edit(n, from: actions.current(n), body: DrawingFormat.reference(next.uid))
        XCTAssertTrue(try XCTUnwrap(actions.prayer(f.uid)).sourceChanged)
        let item = try XCTUnwrap(actions.prayer(f.uid))
        try actions.removePrayer(item)
        XCTAssertNil(actions.prayer(f.uid))
        XCTAssertEqual(actions.prayers(includeRemoved: true).count, 1)
        try actions.removePrayer(XCTUnwrap(actions.prayer(f.uid, includeRemoved: true)), restore: true)
        XCTAssertNotNil(actions.prayer(f.uid))
    }

    func testTypedPrayerRemovalDoesNotReappearAsAnUnflaggedLine() throws {
        let n = try note("Prayer: Courage")
        let item = try XCTUnwrap(actions.prayers(of: n).first)
        try actions.removePrayer(item)
        XCTAssertTrue(actions.prayers(of: n).isEmpty)
        XCTAssertTrue(actions.allPrayers().isEmpty)
        XCTAssertEqual(actions.prayers(includeRemoved: true).map(\.id), [item.id])
        let removed = try XCTUnwrap(actions.prayer(item.id, includeRemoved: true))
        XCTAssertThrowsError(try actions.answer(removed))
        XCTAssertNil(actions.prayer(item.id))
        try actions.removePrayer(removed, restore: true)
        XCTAssertEqual(actions.prayers(of: n).map(\.id), [item.id])
    }

    func testRequestRevisionsRetainOfflineBranchesAndExplicitMerge() throws {
        let flag = try actions.addPrayer(title: "A request", body: "Original words")
        let base = try XCTUnwrap(actions.prayerHeads(flag.uid).first)
        let a = try actions.editPrayer(flag, from: base, body: "Words on the Mac", author: "The author", at: early)
        let b = try actions.editPrayer(flag, from: base, body: "Words on the iPad", author: "The author", at: later)
        XCTAssertEqual(Set(actions.prayerHeads(flag.uid).map(\.uid)), Set([a.uid, b.uid]))
        XCTAssertEqual(actions.prayerDetails(flag.uid)?.body, b.body)
        let merged = try actions.editPrayer(flag, from: b, body: "Both thoughts kept", resolving: [a.uid])
        XCTAssertEqual(actions.prayerHeads(flag.uid).map(\.uid), [merged.uid])
        XCTAssertEqual(actions.prayerRevisions(flag.uid).count, 4)
        let other = try actions.addPrayer(title: "Another", body: "Other words")
        XCTAssertThrowsError(try actions.editPrayer(other, from: base, body: "Wrong base"))
        XCTAssertEqual(actions.prayerRevisions(other.uid).count, 1)
    }

    func testFieldByFieldDuplicateDetailsMergeAndClearAreOrderIndependent() throws {
        let a = PrayerDetails(uid: "same"), b = PrayerDetails(uid: "same")
        a.body = "First words"; a.personName = "Robin"; a.category = "church"
        b.body = "Later words"; b.personName = ""; b.category = "family"
        a.updatedAt = early; b.updatedAt = later
        a.fieldUpdatedAtJSON = Prayers.clockJSON(["category": 3000, "personName": 1000])
        b.fieldUpdatedAtJSON = Prayers.clockJSON(["category": 1000, "personName": 2000])
        container.mainContext.insert(a); container.mainContext.insert(b)
        try container.mainContext.save()
        let merged = try XCTUnwrap(actions.prayerDetails("same"))
        XCTAssertEqual(merged.body, "Later words")
        XCTAssertEqual(merged.category, "church", "independent category edit survives")
        XCTAssertEqual(merged.personName, "", "a deliberate clear is a value")
        XCTAssertEqual(Prayers.details([a, b]), Prayers.details([b, a]))
        XCTAssertEqual(actions.fetch(PrayerDetails.self).count, 2, "reading doesn't clean up or mutate")
    }

    func testPrayedDuplicatesAnyLiveCopyTappedBeatsImportedAndPersonWithoutRequest() throws {
        let flag = try actions.addPrayer(title: "Courage", body: "A made-up request")
        let imported = try actions.prayed(prayerUID: flag.uid, on: "2026-10-12", evidence: "imported")
        let tapped = PrayerEvent(prayerUID: flag.uid, on: "2026-10-12")
        tapped.uid = "an-importer-alias"
        tapped.removedAt = later
        container.mainContext.insert(tapped)
        try container.mainContext.save()
        XCTAssertEqual(actions.prayerEvents(on: "2026-10-12").count, 1)
        XCTAssertEqual(actions.prayerEvents().first?.evidence, "tapped")
        XCTAssertTrue(try XCTUnwrap(actions.prayerEvents().first).isLive)
        _ = try actions.prayed(prayerUID: flag.uid, on: "2026-10-12")
        XCTAssertEqual(actions.fetch(PrayerEvent.self).count, 2, "a repeated tap inserts no third copy")
        let event = try XCTUnwrap(actions.prayerEvents().first)
        try actions.removePrayerEvent(event)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertFalse(try XCTUnwrap(actions.prayerEvents(includeRemoved: true).first).isLive)
        try actions.removePrayerEvent(event, restore: true)
        XCTAssertNil(imported.removedAt)
        let person = try actions.prayed(personUID: "10000000-0000-4000-8000-000000000001", on: "2026-10-12")
        XCTAssertEqual(person.uid, "prayed/person/10000000-0000-4000-8000-000000000001/2026-10-12")
        XCTAssertNil(person.prayerUID)
        XCTAssertEqual(actions.prayerEvents().count, 2)
        XCTAssertThrowsError(try actions.prayed(prayerUID: flag.uid, personUID: "10000000-0000-4000-8000-000000000001", on: "2026-10-12"))
        XCTAssertThrowsError(try actions.prayed(personUID: "", on: "2026-10-12"))
        XCTAssertThrowsError(try actions.prayed(personUID: "10000000-0000-4000-8000-000000000001", on: "2026-02-30"))
    }

    func testUpdateAnswerAndHandDoNotRecordPrayed() throws {
        let flag = try actions.addPrayer(title: "A request", body: "Made-up words")
        let item = try XCTUnwrap(actions.prayer(flag.uid))
        _ = try actions.updatePrayer(item, on: "2026-10-12", text: "A development", uid: "update-once")
        _ = try actions.updatePrayer(item, on: "2026-10-12", text: "A development", uid: "update-once")
        try actions.answer(item, text: "An answer")
        let hand = PrayerHand(on: "2026-10-12", entriesJSON: "[{\"prayerUID\":\"\(flag.uid)\",\"title\":\"A request\"}]")
        container.mainContext.insert(hand)
        try container.mainContext.save()
        XCTAssertEqual(actions.fetch(PrayerUpdate.self).count, 1)
        XCTAssertEqual(actions.prayerEvents().count, 0)
        XCTAssertEqual(actions.fetch(PrayerHand.self).first?.entriesJSON, hand.entriesJSON)
    }

    func testUpdateUIDReplayRequiresTheSameOwnerDayAndWords() throws {
        let a = try actions.addPrayer(title: "For Robin", body: "Made-up words", uid: "robin")
        let b = try actions.addPrayer(title: "For Aster", body: "Other words", uid: "aster")
        let first = try XCTUnwrap(actions.prayer(a.uid)), second = try XCTUnwrap(actions.prayer(b.uid))
        let update = try actions.updatePrayer(first, on: "2026-10-12", text: "A visit", uid: "shared-update")
        let replay = try actions.updatePrayer(first, on: "2026-10-12", text: " A visit\n", uid: update.uid)
        XCTAssertTrue(replay === update)
        XCTAssertThrowsError(try actions.updatePrayer(second, on: "2026-10-12", text: "A visit", uid: update.uid))
        XCTAssertThrowsError(try actions.updatePrayer(first, on: "2026-10-11", text: "A visit", uid: update.uid))
        XCTAssertThrowsError(try actions.updatePrayer(first, on: "2026-10-12", text: "Different writing", uid: update.uid))
        XCTAssertEqual(actions.fetch(PrayerUpdate.self).count, 1)
        XCTAssertEqual(actions.prayerUpdates(a.uid).map(\.text), ["A visit"])
        XCTAssertTrue(actions.prayerUpdates(b.uid).isEmpty)
        // A conflicting physical duplicate must not make a replay appear harmless.
        let conflict = PrayerUpdate(uid: update.uid, prayerUID: b.uid, on: "2026-10-12", text: "A visit")
        container.mainContext.insert(conflict)
        try container.mainContext.save()
        XCTAssertThrowsError(try actions.updatePrayer(first, on: "2026-10-12", text: "A visit", uid: update.uid))
        XCTAssertEqual(actions.fetch(PrayerUpdate.self).count, 2)
    }

    func testDuplicateInkFlagsResolveBeforePageOrderAndRemovalFiltering() throws {
        let drawing = try actions.saveDrawing(page)
        let n = try note(DrawingFormat.reference(drawing.uid))
        let sermon = try actions.startSermon(title: "Synthetic sermon", heldOn: "2026-10-12")
        try actions.put(n, in: sermon)
        func copy(_ uid: String, y: Double, at: Date) -> QuestionFlag {
            let flag = QuestionFlag(uid: uid, noteUID: n.uid, purpose: .prayer)
            flag.drawingUID = drawing.uid
            flag.region = CGRect(x: 10, y: y, width: 30, height: 40)
            flag.label = "Prayer at \(y)"
            flag.createdAt = at; flag.updatedAt = at
            container.mainContext.insert(flag)
            return flag
        }
        let old = copy("answered-ink", y: 10, at: early)
        old.answer = "Stale words"
        let answered = copy(old.uid, y: 100, at: later)
        answered.prayerState = "answered"; answered.answer = "A later answer"
        answered.prayerAnsweredOn = "2026-10-12"
        let live = copy("removed-ink", y: 20, at: early)
        let removed = copy(live.uid, y: 200, at: later)
        removed.removedAt = later
        container.mainContext.insert(PrayerDetails(uid: live.uid))
        try container.mainContext.save()
        XCTAssertEqual(Questions.resolvedFlags([old, answered, live, removed]).map(\.label),
                       Questions.resolvedFlags([removed, live, answered, old]).map(\.label))
        XCTAssertEqual(actions.questions(of: n, purpose: .prayer).map(\.id), [answered.uid])
        let item = try XCTUnwrap(actions.prayers(of: n).first)
        XCTAssertEqual(item.answer, "A later answer")
        XCTAssertEqual(item.prayerAnsweredOn, "2026-10-12")
        XCTAssertEqual(item.region, answered.region)
        XCTAssertTrue(item.isAnswered)
        XCTAssertEqual(actions.prayers(of: sermon).map(\.id), [answered.uid])
        XCTAssertEqual(actions.allPrayers().map(\.id), [answered.uid])
        XCTAssertEqual(actions.prayer(answered.uid)?.answer, "A later answer")
        XCTAssertNil(actions.prayer(removed.uid))
        XCTAssertEqual(actions.prayer(removed.uid, includeRemoved: true)?.flag?.removedAt, later)
        XCTAssertEqual(actions.questionMarks(onDrawing: drawing.uid).map(\.id), [answered.uid])
        // A newer copy moved elsewhere suppresses the old page's ink as well.
        answered.drawingUID = "a-different-page"; answered.updatedAt = Date(timeIntervalSince1970: 3000)
        try container.mainContext.save()
        XCTAssertTrue(actions.questionMarks(onDrawing: drawing.uid).isEmpty)
        XCTAssertTrue(actions.prayers(of: n).isEmpty)
        XCTAssertEqual(actions.fetch(QuestionFlag.self).count, 4, "reads never mutate duplicate records")
    }

    func testDuplicatePrayerFlagsRoundTripAndLegacyRestoreKeepNewestWholeState() throws {
        let answerNote = try note("A made-up linked answer note")
        var physical: [QuestionFlag] = []
        for uid in ["answered", "removed", "reopened", "equal-clock-removed"] {
            let old = QuestionFlag(uid: uid, kind: "request", purpose: .prayer)
            old.createdAt = early; old.updatedAt = early; old.label = uid; old.prayerState = "active"
            let newer = QuestionFlag(uid: uid, kind: "request", purpose: .prayer)
            newer.createdAt = later; newer.updatedAt = later; newer.label = uid; newer.prayerState = "active"
            switch uid {
            case "answered":
                newer.prayerState = "answered"; newer.answer = "A later answer"
                newer.prayerAnsweredOn = "2026-10-12"; newer.answeredAt = later; newer.answerNoteUID = answerNote.uid
            case "removed": newer.removedAt = later; newer.answer = "Retained story"
            case "reopened":
                old.prayerState = "answered"; old.answeredAt = early; old.prayerAnsweredOn = "2026-10-11"
                newer.answer = "Kept after reopening"
            default: old.updatedAt = later; newer.removedAt = later
            }
            container.mainContext.insert(old); container.mainContext.insert(newer)
            physical += [old, newer]
        }
        try container.mainContext.save()
        let data = try StudyExport.data(container.mainContext)
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let exported = try XCTUnwrap(archive["question_study"] as? [String: Any])
        XCTAssertEqual((exported["questions"] as? [[String: Any]])?.count, 4)
        // Also restore an older backup carrying physical duplicates, in either order.
        let rows = physical.flatMap { Questions.exportRows([$0])["questions"] as? [[String: Any]] ?? [] }
        for section in [exported, ["version": 1, "questions": rows], ["version": 1, "questions": Array(rows.reversed())]] {
            archive["question_study"] = section
            let bytes = try JSONSerialization.data(withJSONObject: archive)
            let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            XCTAssertEqual(try WebImport.run(bytes, context: fresh.mainContext, library: library).questions, 4)
            let back = StudyActions(context: fresh.mainContext)
            let answered = try XCTUnwrap(back.prayer("answered"))
            XCTAssertTrue(answered.isAnswered)
            XCTAssertEqual(answered.answer, "A later answer")
            XCTAssertEqual(answered.answeredAt, later)
            XCTAssertEqual(answered.prayerAnsweredOn, "2026-10-12")
            XCTAssertEqual(answered.answerNoteUID, answerNote.uid)
            XCTAssertEqual(back.note(answerNote.uid).map { back.body($0) }, "A made-up linked answer note")
            XCTAssertNil(back.prayer("removed"))
            XCTAssertEqual(back.prayer("removed", includeRemoved: true)?.answer, "Retained story")
            XCTAssertEqual(back.prayer("removed", includeRemoved: true)?.flag?.removedAt, later)
            XCTAssertNil(back.prayer("equal-clock-removed"))
            let reopened = try XCTUnwrap(back.prayer("reopened"))
            XCTAssertFalse(reopened.isAnswered)
            XCTAssertNil(reopened.answeredAt)
            XCTAssertNil(reopened.prayerAnsweredOn)
            XCTAssertEqual(reopened.answer, "Kept after reopening")
            XCTAssertEqual(try WebImport.run(bytes, context: fresh.mainContext, library: library).questions, 0)
        }
    }

    func testHandProvenanceRemainsOpaqueAndOlderHandsDefaultToEmptyObject() throws {
        let provenance = "{ \"version\": 1, \"rawEntries\": [], \"blocks\": [{\"sourcePath\":\"Journals/2026/2026-10-12.md\",\"block\":1,\"text\":\"mode: hand\\nhand: []\\n\"}], \"future\": true }"
        let section: [String: Any] = ["version": 1, "hands": [
            ["id": "old", "candidate_uid": "old-candidate", "source": "dealt", "on": "2026-10-11", "entries_json": "[]"],
            ["id": "imported", "candidate_uid": "imported-candidate", "source": "imported", "on": "2026-10-12", "entries_json": "[]", "provenance_json": provenance],
        ]]
        XCTAssertEqual(try Prayers.importRows(section, context: container.mainContext), 2)
        try container.mainContext.save()
        let hands = actions.fetch(PrayerHand.self)
        XCTAssertEqual(hands.first { $0.uid == "old" }?.provenanceJSON, "{}")
        XCTAssertEqual(hands.first { $0.uid == "imported" }?.provenanceJSON, provenance)
        let exported = try XCTUnwrap(Prayers.exportRows(container.mainContext)["hands"] as? [[String: Any]])
        XCTAssertEqual(exported.first { $0["id"] as? String == "imported" }?["provenance_json"] as? String, provenance)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try Prayers.importRows(["version": 1, "hands": exported], context: fresh.mainContext), 2)
        XCTAssertEqual(try fresh.mainContext.fetch(FetchDescriptor<PrayerHand>()).first { $0.uid == "imported" }?.provenanceJSON, provenance)
    }

    func testSettingsDuplicatesReadAsOneAndInvalidChangesLeaveThemAlone() throws {
        let a = PrayerSettings(), b = PrayerSettings()
        a.timeZoneID = "America/Los_Angeles"; a.quota = 3; a.updatedAt = early
        b.timeZoneID = "UTC"; b.quota = 5; b.updatedAt = later
        a.fieldUpdatedAtJSON = Prayers.clockJSON(["timeZoneID": 3000])
        b.fieldUpdatedAtJSON = Prayers.clockJSON(["timeZoneID": 1000])
        container.mainContext.insert(a); container.mainContext.insert(b)
        try container.mainContext.save()
        XCTAssertEqual(actions.prayerSettings().timeZoneID, "America/Los_Angeles")
        XCTAssertEqual(actions.prayerSettings().quota, 5)
        XCTAssertEqual(Prayers.settings([a, b]), Prayers.settings([b, a]))
        XCTAssertThrowsError(try actions.setPrayerSettings(timeZoneID: "Imaginary/Zone"))
        XCTAssertThrowsError(try actions.setPrayerSettings(timeZoneID: "UTC", quota: 0))
        _ = try actions.setPrayerSettings(timeZoneID: "UTC", quota: 4, perCategory: 2, at: Date(timeIntervalSince1970: 4000))
        XCTAssertEqual(actions.prayerSettings().quota, 4)
        XCTAssertEqual(actions.prayerSettings().perCategory, 2)
        XCTAssertEqual(actions.fetch(PrayerSettings.self).count, 2)
    }

    func testRefusedTypedAnswerDoesNotLeaveAHalfCreatedFlag() throws {
        let n = try note("Prayer: Courage")
        let item = try XCTUnwrap(actions.prayers(of: n).first)
        XCTAssertThrowsError(try actions.answer(item, text: String(repeating: "a", count: Questions.answerLimit + 1)))
        XCTAssertNil(actions.questionFlag(item.id))
        XCTAssertThrowsError(try actions.answer(item, noteUID: .some("missing-note")))
        XCTAssertNil(actions.questionFlag(item.id))
    }

    func testPrayerImportChecksAllRowsBeforeInsertingAndKeepsTargetKindsDistinct() throws {
        let invalid: [String: Any] = ["version": 1, "details": [["id": "r", "body": "Synthetic words"]],
                                      "events": [["id": "bad-event", "person_uid": "robin", "on": "2026-02-30"]]]
        XCTAssertThrowsError(try Prayers.importRows(invalid, context: container.mainContext))
        XCTAssertTrue(actions.fetch(PrayerDetails.self).isEmpty)
        let same = "10000000-0000-4000-8000-000000000005"
        _ = try actions.addPrayer(title: "Synthetic UUID request", body: "Target kinds remain distinct", uid: same)
        let id = "prayed/" + same + "/2026-10-12"
        let valid: [String: Any] = ["version": 1, "events": [
            ["id": id, "prayer_uid": same, "on": "2026-10-12", "evidence": "tapped"],
            ["id": id, "person_uid": same, "on": "2026-10-12", "evidence": "tapped"],
        ]]
        XCTAssertEqual(try Prayers.importRows(valid, context: container.mainContext), 2)
        try container.mainContext.save()
        XCTAssertEqual(actions.prayerEvents().count, 2)
        XCTAssertEqual(try Prayers.importRows(valid, context: container.mainContext), 0)
    }

    func testNativeDailyBackupRoundTripWithEveryPrayerRecordAndTombstones() async throws {
        var request = Prayers.Request(title: "For Robin", body: "Made-up paragraphs\n\nMore words")
        request.subjectKind = "person"; request.personUID = "10000000-0000-4000-8000-000000000001"; request.personName = "Robin"
        request.category = "family"; request.priority = "high"; request.prayOnKind = "weekday"; request.prayOnValue = "monday"
        request.createdOn = "2026-10-01"; request.dealKey = "For Robin"
        let flag = try actions.addPrayer(request, uid: "request-robin", author: "The author", at: early)
        let base = try XCTUnwrap(actions.prayerHeads(flag.uid).first)
        let edited = try actions.editPrayer(flag, from: base, body: "Revised paragraphs", author: "The author", at: later)
        let branch = try actions.editPrayer(flag, from: base, body: "Offline alternative", author: "The author", at: Date(timeIntervalSince1970: 3000))
        _ = try actions.editPrayer(flag, from: edited, body: "Revised paragraphs", resolving: [branch.uid], author: "The author", at: Date(timeIntervalSince1970: 4000))
        try actions.answer(XCTUnwrap(actions.prayer(flag.uid)), text: "An exact-day answer", on: .some("2026-10-12"), at: nil)
        let update = try actions.updatePrayer(XCTUnwrap(actions.prayer(flag.uid)), on: "2026-10-10", text: "A made-up update")
        update.removedAt = later
        try container.mainContext.save()
        _ = try actions.prayed(prayerUID: flag.uid, on: "2026-10-11", evidence: "imported")
        let duplicate = PrayerEvent(prayerUID: flag.uid, on: "2026-10-11", evidence: "tapped")
        duplicate.removedAt = later
        duplicate.rank = 3
        container.mainContext.insert(duplicate)
        try container.mainContext.save()
        let person = try actions.prayed(personUID: "10000000-0000-4000-8000-000000000001", on: "2026-10-10", evidence: "imported")
        person.removedAt = later
        let hand = PrayerHand(uid: "hand", on: "2026-10-12", candidateUID: "candidate-a",
                              entriesJSON: "[{\"prayerUID\":\"request-robin\",\"title\":\"For Robin\"},{\"prayerUID\":null,\"title\":\"Unresolved\"}]", source: "imported", algorithmVersion: 1)
        hand.provenanceJSON = try ClaudeOps.prayerJSON(["version": 1, "rawEntries": [
            ["prayerUID": "request-robin", "label": "For Robin", "sourcePath": "Journals/2026/2026-10-12.md", "block": 1, "list": 1, "position": 1, "folder": "Prayer/Requests"],
            ["prayerUID": NSNull(), "label": "Unresolved", "sourcePath": "Journals/2026/2026-10-12.md", "block": 1, "list": 1, "position": 2, "folder": "Prayer/Requests"]
        ], "blocks": [["sourcePath": "Journals/2026/2026-10-12.md", "block": 1, "text": "Synthetic prayer fence"]]])
        container.mainContext.insert(hand)
        let receipt = PrayerImportItem(uid: "receipt", sourcePath: "Prayer/Requests/For Robin.md", fragmentKey: "body",
                                       contentHash: String(repeating: "a", count: 64), recordUID: flag.uid, lastImportedRevisionUID: base.uid)
        receipt.removedAt = later
        container.mainContext.insert(receipt)
        try container.mainContext.save()
        _ = try actions.setPrayerSettings(timeZoneID: "America/Los_Angeles", quota: 5, perCategory: 1)
        try actions.removePrayer(XCTUnwrap(actions.prayer(flag.uid)))
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-prayer-backup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertTrue(actions.fetch(Note.self).isEmpty, "a prayer-only study must be backed up")
        let task = try XCTUnwrap(Backups.scheduleIfDue(container.mainContext, now: later, folder: folder))
        await task.value
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let data = try Data(contentsOf: file)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let section = try XCTUnwrap(archive["prayer_study"] as? [String: Any])
        XCTAssertEqual(Set(section.keys), Set(["version", "schema_revision", "records", "details", "updates", "events", "hands", "revisions", "import_items", "settings"]))
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(data, context: fresh.mainContext)
        XCTAssertEqual(report.questions, 1)
        XCTAssertGreaterThanOrEqual(report.prayers, 11)
        let back = StudyActions(context: fresh.mainContext)
        let restoredFlag = try XCTUnwrap(back.questionFlag(flag.uid))
        XCTAssertEqual(restoredFlag.kind, "request", "never coerced to ink")
        XCTAssertEqual(restoredFlag.prayerState, "answered")
        XCTAssertEqual(restoredFlag.prayerAnsweredOn, "2026-10-12")
        XCTAssertNil(restoredFlag.answeredAt)
        XCTAssertNotNil(restoredFlag.removedAt)
        XCTAssertEqual(back.prayerDetails(flag.uid)?.body, "Revised paragraphs")
        XCTAssertEqual(back.prayerDetails(flag.uid)?.personName, "Robin")
        XCTAssertEqual(back.fetch(PrayerHand.self).first?.entriesJSON, hand.entriesJSON)
        XCTAssertEqual(back.fetch(PrayerHand.self).first?.provenanceJSON, hand.provenanceJSON)
        XCTAssertEqual(back.fetch(PrayerImportItem.self).first?.sourcePath, receipt.sourcePath)
        XCTAssertEqual(back.fetch(PrayerImportItem.self).first?.lastImportedRevisionUID, base.uid)
        XCTAssertNotNil(back.fetch(PrayerUpdate.self).first?.removedAt)
        XCTAssertEqual(back.prayerEvents().first?.evidence, "tapped")
        XCTAssertEqual(back.fetch(PrayerEvent.self).count, 2, "physical duplicates restore as one logical target/day")
        XCTAssertEqual(back.prayerEvents(includeRemoved: true).map(\.isLive).sorted { !$0 && $1 }, [false, true])
        XCTAssertEqual(back.prayerSettings().timeZoneID, "America/Los_Angeles")
        let second = try WebImport.run(data, context: fresh.mainContext)
        XCTAssertEqual(second.prayers, 0)
        XCTAssertEqual(second.questions, 0)
        let roundtrip = try XCTUnwrap((JSONSerialization.jsonObject(with: StudyExport.data(fresh.mainContext)) as? [String: Any])?["prayer_study"] as? [String: Any])
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: roundtrip, options: .sortedKeys),
                       try JSONSerialization.data(withJSONObject: section, options: .sortedKeys))
    }
}
