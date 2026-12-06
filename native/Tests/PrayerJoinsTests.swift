import SwiftData
import XCTest

@MainActor
final class PrayerJoinsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var actions: StudyActions!
    let robin = "00000000-0000-4000-8000-000000000001"
    let aster = "00000000-0000-4000-8000-000000000002"

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        actions = StudyActions(context: container.mainContext)
    }

    func note(_ words: String) throws -> Note {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        return try actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: words)
    }

    func changedPrayer() throws -> (Note, PrayerItem, PrayerItem) {
        let note = try note("Prayer: Courage for Robin")
        let original = try XCTUnwrap(actions.prayers(of: note).first)
        _ = try actions.addToDailyPrayers(original, subjectKind: "person", personUID: robin, personName: "Robin")
        _ = try actions.prayed(prayerUID: original.id, on: "2026-10-12")
        _ = try actions.updatePrayer(original, on: "2026-10-12", text: "A made-up visit")
        _ = try actions.edit(note, from: actions.current(note), body: "Prayer: Courage for the next step")
        return (note, try XCTUnwrap(actions.prayer(original.id)), try XCTUnwrap(actions.prayers(of: note).first { $0.id != original.id }))
    }

    func testTypedAndInkJoinWithoutAnsweringAndKeepOneIdentityInEveryList() throws {
        let sermon = try actions.startSermon(title: "Made-up teaching", heldOn: "2026-10-12")
        let drawing = try actions.saveDrawing(DrawingData(width: 1000, height: 800, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [40, 60, 0.5]])
        ]))
        let note = try note("Prayer: Wisdom for Aster\n" + DrawingFormat.reference(drawing.uid))
        try actions.put(note, in: sermon)
        _ = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 10, y: 20, width: 30, height: 40),
                                     label: "Courage for Robin", purpose: .prayer)
        let original = actions.prayers(of: note)
        for item in original {
            let details = try actions.addToDailyPrayers(item, subjectKind: "person", personUID: robin, personName: "Robin")
            XCTAssertEqual(details.uid, item.id)
            _ = try actions.addToDailyPrayers(item)
            let flag = try XCTUnwrap(actions.questionFlag(item.id))
            XCTAssertNil(flag.answeredAt)
            XCTAssertNil(flag.prayerAnsweredOn)
            XCTAssertFalse(try XCTUnwrap(actions.prayer(item.id)).isAnswered)
            XCTAssertEqual(actions.prayerDetails(item.id)?.personUID, robin)
        }
        let ids = Set(original.map(\.id))
        XCTAssertEqual(Set(actions.prayers(of: note).map(\.id)), ids)
        XCTAssertEqual(Set(actions.prayers(of: sermon).map(\.id)), ids)
        XCTAssertEqual(Set(actions.allPrayers().map(\.id)), ids)
        XCTAssertEqual(Set(actions.questionsAndPrayers(of: note).map(\.id)), ids)
        XCTAssertEqual(actions.fetch(PrayerDetails.self).count, 2)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }

    func testChangedSourceAppearsOnNoteAndSermonRowsUntilExplicitRelink() throws {
        let (note, old, target) = try changedPrayer()
        let sermon = try actions.startSermon(title: "A made-up sermon", heldOn: "2026-10-12")
        try actions.put(note, in: sermon)
        XCTAssertTrue(old.sourceChanged)
        XCTAssertTrue(try XCTUnwrap(actions.questionsAndPrayers(of: note).first { $0.id == old.id }).sourceChanged)
        XCTAssertTrue(try XCTUnwrap(actions.prayers(of: sermon).first { $0.id == old.id }).sourceChanged)
        XCTAssertEqual(actions.prayerRelinkCandidates(old.id).map(\.id), [target.id])
        try actions.relinkPrayer(old.id, to: target)
        XCTAssertEqual(actions.prayers(of: note).map(\.id), [old.id])
        XCTAssertEqual(actions.allPrayers().map(\.id), [old.id])
        XCTAssertFalse(try XCTUnwrap(actions.prayer(old.id)).sourceChanged)
        XCTAssertEqual(actions.prayer(old.id)?.text, target.text)
        XCTAssertEqual(actions.prayerDetails(old.id)?.personUID, robin)
        XCTAssertEqual(actions.prayerEvents().first?.prayerUID, old.id)
        XCTAssertEqual(actions.prayerUpdates(old.id).first?.text, "A made-up visit")
        XCTAssertNil(actions.prayer(target.id))
    }

    func testRelinkChecksCurrentWordsAndRefusesOwnedAndRemovedTargetsBeforeMutation() throws {
        let (_, old, target) = try changedPrayer()
        let note = try XCTUnwrap(target.note)
        _ = try actions.edit(note, from: actions.current(note), body: "Prayer: Yet another line")
        XCTAssertThrowsError(try actions.relinkPrayer(old.id, to: target))
        let fresh = try XCTUnwrap(actions.prayers(of: note).first { $0.id != old.id })
        _ = try actions.addToDailyPrayers(fresh)
        XCTAssertThrowsError(try actions.relinkPrayer(old.id, to: fresh))
        try actions.removePrayer(try XCTUnwrap(actions.prayer(fresh.id)))
        XCTAssertTrue(actions.prayerRelinkCandidates(old.id).isEmpty)
        XCTAssertThrowsError(try actions.relinkPrayer(old.id, to: fresh))
        XCTAssertTrue(try XCTUnwrap(actions.prayer(old.id)).sourceChanged)
        XCTAssertEqual(actions.prayer(old.id)?.text, old.text)
        XCTAssertEqual(actions.prayerEvents().first?.prayerUID, old.id)
    }

    func testRelinkAcrossNotesSuppressesTheFormerSourceAndRetainsAnswers() throws {
        let (source, old, _) = try changedPrayer()
        let targetNote = try note("Prayer: A new place for this request")
        let target = try XCTUnwrap(actions.prayers(of: targetNote).first)
        _ = try actions.answer(old, text: "A made-up answer", on: .some("2026-10-12"))
        try actions.relinkPrayer(old.id, to: target)
        _ = try actions.edit(source, from: actions.current(source), body: "Prayer: " + old.text)
        XCTAssertTrue(actions.prayers(of: source).isEmpty)
        XCTAssertEqual(actions.prayers(of: targetNote).map(\.id), [old.id])
        XCTAssertTrue(try XCTUnwrap(actions.prayer(old.id)).isAnswered)
        XCTAssertEqual(actions.prayer(old.id)?.answer, "A made-up answer")
        XCTAssertEqual(actions.prayer(old.id)?.prayerAnsweredOn, "2026-10-12")
    }

    func testKeepSeparateLeavesNewLineUnjoinedAndPreservesSavedPrayerHistory() throws {
        let (note, old, target) = try changedPrayer()
        try actions.keepPrayerSeparate(old.id)
        let kept = try XCTUnwrap(actions.prayer(old.id))
        XCTAssertEqual(kept.kind, .request)
        XCTAssertNil(kept.note)
        XCTAssertFalse(kept.sourceChanged)
        XCTAssertEqual(kept.text, old.text)
        XCTAssertEqual(kept.details?.personUID, robin)
        XCTAssertEqual(actions.prayerEvents().first?.prayerUID, old.id)
        XCTAssertEqual(actions.prayerUpdates(old.id).count, 1)
        XCTAssertEqual(actions.prayers(of: note).map(\.id), [target.id])
        XCTAssertNil(actions.prayer(target.id)?.details)
        XCTAssertEqual(Set(actions.allPrayers().map(\.id)), [old.id, target.id])
        XCTAssertThrowsError(try actions.keepPrayerSeparate(old.id))
    }

    func testRelinkDoesNotAnswerAnOpenRequestWhenTheChosenSourceSaysAnswered() throws {
        let (_, old, _) = try changedPrayer()
        let targetNote = try note("Answered: A made-up source story")
        let target = try XCTUnwrap(actions.prayers(of: targetNote).first)
        XCTAssertTrue(target.isAnswered)
        try actions.relinkPrayer(old.id, to: target)
        XCTAssertFalse(try XCTUnwrap(actions.prayer(old.id)).isAnswered)
        XCTAssertNil(actions.questionFlag(old.id)?.answeredAt)
        XCTAssertNil(actions.questionFlag(old.id)?.prayerAnsweredOn)
        XCTAssertEqual(actions.prayerEvents().first?.prayerUID, old.id)
    }

    func testSourceChoicesDoNotAdvanceAStaleDuplicateAnswerOrTombstone() throws {
        for (separate, removed) in [(false, false), (false, true), (true, false), (true, true)] {
            let (_, old, target) = try changedPrayer()
            let answerNote = try note("A made-up answer note")
            _ = try actions.answer(old, text: "The current answer", noteUID: .some(answerNote.uid), on: .some("2026-10-12"))
            let stale = QuestionFlag(uid: old.id, kind: "typed", noteUID: old.note?.uid ?? "", purpose: .prayer)
            stale.label = old.text; stale.answer = "An obsolete answer"
            stale.updatedAt = .distantPast; stale.removedAt = removed ? .distantPast : nil
            container.mainContext.insert(stale)
            try container.mainContext.save()
            let future = Date.now.addingTimeInterval(60)
            if separate { try actions.keepPrayerSeparate(old.id, at: future) } else { try actions.relinkPrayer(old.id, to: target, at: future) }
            let saved = try XCTUnwrap(actions.prayer(old.id))
            XCTAssertTrue(saved.isAnswered)
            XCTAssertEqual(saved.answer, "The current answer")
            XCTAssertEqual(saved.prayerAnsweredOn, "2026-10-12")
            XCTAssertFalse(saved.isRemoved)
            XCTAssertEqual(stale.updatedAt, .distantPast)
            func checkIdentity() throws {
                let item = try XCTUnwrap(actions.prayer(old.id))
                XCTAssertEqual(item.kind, separate ? .request : .typed)
                XCTAssertEqual(item.flag?.noteUID, separate ? "" : target.note?.uid)
                XCTAssertEqual(item.text, separate ? old.text : target.text)
                XCTAssertFalse(item.isRemoved)
                XCTAssertFalse(item.sourceChanged)
                XCTAssertEqual(item.answerNoteUID, answerNote.uid)
                XCTAssertEqual(item.details?.personUID, robin)
                XCTAssertEqual(actions.prayerEvents().filter { $0.prayerUID == old.id }.count, 1)
                XCTAssertEqual(actions.prayerUpdates(old.id).count, 1)
                XCTAssertEqual(stale.updatedAt, .distantPast)
                XCTAssertEqual(stale.removedAt, removed ? .distantPast : nil)
            }
            // A stale UI handle must resolve to the current choice before changing any fields.
            try actions.reopen(stale)
            try checkIdentity()
            let reopened = try XCTUnwrap(actions.prayer(old.id))
            XCTAssertFalse(reopened.isAnswered)
            XCTAssertNil(reopened.answeredAt)
            XCTAssertNil(reopened.prayerAnsweredOn)
            XCTAssertEqual(reopened.answer, "The current answer")
            XCTAssertGreaterThan(try XCTUnwrap(reopened.flag).updatedAt, future)
            _ = try actions.answer(stale, on: .some("2026-10-13"))
            try checkIdentity()
            XCTAssertTrue(try XCTUnwrap(actions.prayer(old.id)).isAnswered)
            XCTAssertEqual(actions.prayer(old.id)?.prayerAnsweredOn, "2026-10-13")
            XCTAssertEqual(actions.prayer(old.id)?.answer, "The current answer")
            // Exercise the adapter overload too, as the request/note rows do.
            try actions.reopen(try XCTUnwrap(actions.prayer(old.id)))
            _ = try actions.answer(try XCTUnwrap(actions.prayer(old.id)), text: "A new answer")
            try checkIdentity()
            XCTAssertEqual(actions.prayer(old.id)?.answer, "A new answer")
        }
    }

    func testOtherPrayerFlagMutationsPreserveTheExplicitSourceChoice() throws {
        for separate in [false, true] {
            let (_, old, target) = try changedPrayer()
            let stale = QuestionFlag(uid: old.id, kind: "typed", noteUID: old.note?.uid ?? "", purpose: .prayer)
            stale.label = old.text; stale.updatedAt = .distantPast; stale.removedAt = .distantPast
            container.mainContext.insert(stale)
            try container.mainContext.save()
            if separate { try actions.keepPrayerSeparate(old.id) } else { try actions.relinkPrayer(old.id, to: target) }
            try actions.restPrayer(try XCTUnwrap(actions.prayer(old.id)))
            XCTAssertTrue(try XCTUnwrap(actions.prayer(old.id)).isResting)
            try actions.removePrayer(try XCTUnwrap(actions.prayer(old.id)))
            XCTAssertNil(actions.prayer(old.id))
            try actions.removePrayer(try XCTUnwrap(actions.prayer(old.id, includeRemoved: true)), restore: true)
            if separate {
                try actions.label(stale, "The kept request")
                var request = Prayers.Request(title: "The kept request", body: try XCTUnwrap(actions.prayerDetails(old.id)).body)
                request.subjectKind = "person"; request.personUID = robin; request.personName = "Robin"
                request.category = "family"
                try actions.setPrayerDetails(stale, request)
                XCTAssertEqual(actions.prayerDetails(old.id)?.category, "family")
            }
            let saved = try XCTUnwrap(actions.prayer(old.id))
            XCTAssertEqual(saved.kind, separate ? .request : .typed)
            XCTAssertEqual(saved.flag?.noteUID, separate ? "" : target.note?.uid)
            XCTAssertEqual(saved.text, separate ? "The kept request" : target.text)
            XCTAssertFalse(saved.sourceChanged)
            XCTAssertTrue(saved.isResting)
            XCTAssertEqual(stale.updatedAt, .distantPast)
        }
    }

    func testRelinkCandidateHeadingsAreSnapshotsIncludingSermonPages() throws {
        let (_, old, _) = try changedPrayer()
        let sermon = try actions.startSermon(title: "Made-up sermon heading", heldOn: "2026-10-12")
        let page = try actions.addPage(to: sermon, body: "Prayer: A made-up page request", part: "capture")
        let suite = "PrayerJoinsTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        let candidate = try XCTUnwrap(model.prayerRelinkSnapshots(old.id).first { $0.prayer.note?.uid == page.uid })
        XCTAssertEqual(candidate.heading, "Made-up sermon heading")
        XCTAssertEqual(candidate.title, "A made-up page request")
        try actions.editSermon(sermon, title: "Renamed sermon")
        _ = try actions.edit(page, from: actions.current(page), body: "Prayer: Changed page request")
        XCTAssertEqual(candidate.heading, "Made-up sermon heading", "Drawing the old snapshot must not fetch the new sermon")
        XCTAssertEqual(candidate.title, "A made-up page request")
        let refreshed = try XCTUnwrap(model.prayerRelinkSnapshots(old.id).first { $0.prayer.note?.uid == page.uid })
        XCTAssertEqual(refreshed.heading, "Renamed sermon")
        XCTAssertEqual(refreshed.title, "Changed page request")
        XCTAssertThrowsError(try actions.relinkPrayer(old.id, to: candidate.prayer), "Save still rechecks stale candidate words")
    }

    func testPersonRequestKeepsOnlyPassageReferenceAndNeverCreatesANote() throws {
        let passage = PassageRef(book: "Example", chapter: 1, verse: 1, endVerse: 2)
        let flag = try actions.prayForPerson(.init(uid: robin, name: "Robin"), title: "Courage", body: "For a made-up move", passage: passage)
        let details = try XCTUnwrap(actions.prayerDetails(flag.uid))
        XCTAssertEqual(details.body, "For a made-up move\n\nPassage: Example 1:1–2")
        XCTAssertEqual(details.subjectKind, "person")
        XCTAssertEqual(details.personUID, robin)
        XCTAssertEqual(details.personName, "Robin")
        XCTAssertTrue(actions.fetch(Note.self).isEmpty)
        XCTAssertFalse(try XCTUnwrap(actions.prayer(flag.uid)).isAnswered)
        XCTAssertEqual(actions.prayerRevisions(flag.uid).first?.body, details.body)
        let source = try XCTUnwrap(library.chapter("Example", 1))
        for verse in source.verses where !verse.missing { XCTAssertFalse(details.body.contains(verse.text)) }
        XCTAssertThrowsError(try actions.prayForPerson(.init(uid: "../bad", name: "Robin"), title: "Courage", body: "A request", passage: passage))
        XCTAssertEqual(actions.fetch(QuestionFlag.self).count, 1)
    }

    func testNamesJoinOnlyOnExplicitConfirmationAndDoNotStealOtherPeoplesRequests() throws {
        let passage = PassageRef(book: "Example", chapter: 1, verse: 1)
        let loose = try actions.prayForPerson(.init(name: "Robin"), title: "Courage", body: "Made-up words", passage: passage)
        let other = try actions.prayForPerson(.init(uid: aster, name: "Robin"), title: "Wisdom", body: "Different made-up words", passage: passage)
        let suite = "PrayerJoinsTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        let before = defaults.dictionaryRepresentation()
        XCTAssertTrue(model.openPrayerURL(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=" + robin))))
        XCTAssertTrue(try XCTUnwrap(model.prayerRoute).needsName)
        XCTAssertNil(actions.prayerDetails(loose.uid)?.personUID, "the URL only navigates")
        XCTAssertEqual(actions.fetch(PrayerDetails.self).count, 2)
        XCTAssertTrue(model.showingPrayer)
        XCTAssertFalse(model.showingToday)
        XCTAssertTrue(model.confirmPrayerPerson(try XCTUnwrap(model.prayerRoute), name: "Robin", selectedRequests: [loose.uid: try XCTUnwrap(actions.prayerDetails(loose.uid))]))
        XCTAssertEqual(actions.prayerDetails(loose.uid)?.personUID, robin)
        XCTAssertEqual(actions.prayerDetails(other.uid)?.personUID, aster)
        XCTAssertTrue(model.openPrayerURL(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=" + robin + "&name=Wrong"))))
        XCTAssertEqual(model.prayerRoute?.personName, "Robin")
        XCTAssertEqual(model.prayerRoute?.needsName, false)
        XCTAssertTrue(NSDictionary(dictionary: before).isEqual(to: defaults.dictionaryRepresentation()), "routing adds no saved device settings")
    }

    func testUnknownNameWithoutRequestsIsSessionOnlyUntilAnExplicitRequestSave() throws {
        let suite = "PrayerJoinsTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        let route = try XCTUnwrap(PrayerRoute.parse(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=" + robin + "&name=Robin"))))
        XCTAssertTrue(model.confirmPrayerPerson(route, name: "Robin", linkUnlinked: false))
        XCTAssertTrue(actions.fetch(PrayerDetails.self).isEmpty)
        XCTAssertTrue(model.openPrayerURL(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=" + robin))))
        XCTAssertFalse(try XCTUnwrap(model.prayerRoute).needsName)
        XCTAssertEqual(model.prayerRoute?.personName, "Robin")
        let state = try XCTUnwrap(model.prayerRoute)
        XCTAssertFalse(model.openPrayerURL(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=bad"))))
        XCTAssertEqual(model.prayerRoute, state)
        XCTAssertTrue(actions.fetch(QuestionFlag.self).isEmpty)
    }

    func testCancelUnknownNameHintCannotPrefillOrLinkTheNextRequest() throws {
        let suite = "PrayerJoinsTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        let url = try XCTUnwrap(URL(string: "wordsoflife://prayer?person=" + robin + "&name=Hint"))
        XCTAssertTrue(model.openPrayerURL(url))
        XCTAssertNil(model.prayerRoute?.confirmedPerson)
        model.cancelPrayerPerson()
        XCTAssertNil(model.prayerRoute)
        XCTAssertNil(model.prayerRoute?.confirmedPerson)
        XCTAssertTrue(model.pulse.prayerPersonNames.isEmpty)
        XCTAssertTrue(actions.fetch(QuestionFlag.self).isEmpty)
        XCTAssertTrue(actions.fetch(PrayerDetails.self).isEmpty)
        let request = try actions.prayForPerson(model.prayerRoute?.confirmedPerson ?? .init(name: "Aster"),
                                              title: "A new request", body: "Made-up words",
                                              passage: .init(book: "Example", chapter: 1, verse: 1))
        XCTAssertNil(actions.prayerDetails(request.uid)?.personUID)
        XCTAssertEqual(actions.prayerDetails(request.uid)?.personName, "Aster")
        XCTAssertTrue(model.openPrayerURL(url))
        XCTAssertTrue(try XCTUnwrap(model.prayerRoute).needsName, "Cancel did not cache the hint as a confirmed name")
        XCTAssertTrue(model.confirmPrayerPerson(try XCTUnwrap(model.prayerRoute), name: "Robin", linkUnlinked: false))
        model.cancelPrayerPerson() // sheet dismissal after Use name must retain the confirmation
        XCTAssertEqual(model.prayerRoute?.confirmedPerson, Prayers.Person(uid: robin, name: "Robin"))
    }

    func testKnownNameSurvivesRecoverableRemovalWhileSuggestionsStayLive() throws {
        let request = try actions.prayForPerson(.init(uid: robin, name: "Robin"), title: "Courage", body: "Made-up words",
                                              passage: .init(book: "Example", chapter: 1, verse: 1))
        try actions.removePrayer(try XCTUnwrap(actions.prayer(request.uid)))
        XCTAssertTrue(actions.prayerPeople().isEmpty)
        let route = PrayerRoute(personUID: robin).resolving(names: actions.prayerPersonNames())
        XCTAssertFalse(route.needsName)
        XCTAssertEqual(route.personName, "Robin")
    }
}

final class PrayerRouteTests: XCTestCase {
    let uid = "00000000-0000-4000-8000-00000000000a"

    func testValidRouteAndNameHintResolveOnlyKnownUIDs() throws {
        let route = try XCTUnwrap(PrayerRoute.parse(try XCTUnwrap(URL(string: "wordsoflife://prayer?person=" + uid.uppercased() + "&name=Robin%20Example"))))
        XCTAssertEqual(route.personUID, uid)
        XCTAssertTrue(route.matches(personUID: uid.uppercased()))
        XCTAssertFalse(route.matches(personUID: nil))
        XCTAssertFalse(route.matches(personUID: "malformed"))
        XCTAssertEqual(route.personName, "Robin Example")
        XCTAssertTrue(route.needsName)
        XCTAssertEqual(route.resolving(names: [uid: "Aster"]).personName, "Aster")
        XCTAssertFalse(route.resolving(names: [uid: "Aster"]).needsName)
        XCTAssertTrue(route.resolving(names: ["different": "Aster"]).needsName)
        XCTAssertEqual(PrayerRoute.taskTrackerURL(uid)?.absoluteString, "tasktracker://person/" + uid)
    }

    func testMalformedRoutesAndUnsafeIDsAreRefused() throws {
        for text in [
            "tasktracker://prayer?person=" + uid, "wordsoflife://people?person=" + uid,
            "wordsoflife://prayer/path?person=" + uid, "wordsoflife://user@prayer?person=" + uid,
            "wordsoflife://prayer:80?person=" + uid, "wordsoflife://prayer?person=" + uid + "#fragment",
            "wordsoflife://prayer", "wordsoflife://prayer?person=", "wordsoflife://prayer?person=../bad",
            "wordsoflife://prayer?person=" + uid + "&person=" + uid,
            "wordsoflife://prayer?person=" + uid + "&name=Robin&name=Aster",
            "wordsoflife://prayer?person=" + uid + "&name=", "wordsoflife://prayer?person=" + uid + "&name=%0A",
            "wordsoflife://prayer?person=" + uid + "&name=Robin%0AAster",
            "wordsoflife://prayer?person=" + uid + "&answer=true"
        ] {
            XCTAssertNil(PrayerRoute.parse(try XCTUnwrap(URL(string: text))), text)
        }
        for value in ["", "robin", "../person", uid + "/", " " + uid] { XCTAssertNil(PrayerRoute.taskTrackerURL(value)) }
    }
}
