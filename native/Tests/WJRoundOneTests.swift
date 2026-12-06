import SwiftData
import XCTest

@MainActor
final class WJRoundOneTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var actions: StudyActions!
    let robin = "00000000-0000-4000-8000-000000000001"
    let other = "00000000-0000-4000-8000-000000000002"

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.autosaveEnabled = false
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        actions = StudyActions(context: container.mainContext)
    }

    func source(_ words: String = "Prayer: A made-up request") throws -> (Note, PrayerItem) {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let note = try actions.newNote(anchor, body: words)
        return (note, try XCTUnwrap(actions.prayers(of: note).first))
    }

    func request(name: String = "Robin", person: String? = nil) throws -> PrayerItem {
        var input = Prayers.Request(title: "A made-up request", body: "Private made-up request words")
        input.subjectKind = "person"; input.personName = name; input.personUID = person
        let flag = try actions.addPrayer(input)
        return try XCTUnwrap(actions.prayer(flag.uid))
    }

    func testAssociationDoesNotEnrollAndRotationDoesNotEraseIdentityOrMetadata() throws {
        let (_, original) = try source()
        try actions.setPrayerAssociation(original.id, person: .init(uid: robin, name: "Robin"), from: nil)
        let joined = try XCTUnwrap(actions.prayer(original.id))
        XCTAssertFalse(try XCTUnwrap(joined.details).dailyEnabled)
        XCTAssertEqual(joined.details?.personUID, robin)
        XCTAssertFalse(joined.isAnswered)
        XCTAssertEqual(actions.prayerRevisions(original.id).count, 1)
        try actions.setPrayerAssociation(joined.id, person: nil, dailyEnabled: true, from: joined.details)
        let enrolled = try XCTUnwrap(actions.prayer(original.id))
        XCTAssertTrue(try XCTUnwrap(enrolled.details).dailyEnabled)
        _ = try actions.prayed(prayerUID: enrolled.id, on: "2026-10-12")
        try actions.setPrayerAssociation(enrolled.id, person: nil, dailyEnabled: false, from: enrolled.details)
        let stopped = try XCTUnwrap(actions.prayer(original.id))
        XCTAssertEqual(stopped.details?.personUID, robin)
        XCTAssertEqual(stopped.details?.personName, "Robin")
        XCTAssertFalse(try XCTUnwrap(stopped.details).dailyEnabled)
        XCTAssertEqual(actions.prayerEvents().count, 1)
        XCTAssertEqual(actions.prayerRevisions(original.id).count, 1)
        XCTAssertEqual(stopped.id, original.id)
    }

    func testAssociationDoesNotSaveAnUnrelatedEditorsPendingChange() throws {
        let (note, _) = try source()
        let item = try request(person: robin)
        note.title = "An unrelated unfinished edit"
        try actions.setPrayerAssociation(item.id, person: .init(uid: robin, name: "Robin Example"), from: item.details)
        XCTAssertEqual(note.title, "An unrelated unfinished edit")
        let isolated = ModelContext(container)
        let savedNote = try XCTUnwrap(isolated.fetch(FetchDescriptor<Note>()).first)
        XCTAssertEqual(savedNote.title, "")
        let changed = try XCTUnwrap(StudyActions(context: isolated).prayerDetails(item.id))
        XCTAssertEqual(changed.personName, "Robin Example")
    }

    func testRenameAndExplicitUnlinkRetainRotationBodyAndEvidence() throws {
        let item = try request(person: robin)
        let body = item.details?.body
        try actions.setPrayerAssociation(item.id, person: .init(uid: robin, name: "Robin Example"), from: item.details)
        let renamed = try XCTUnwrap(actions.prayer(item.id))
        XCTAssertEqual(renamed.details?.personUID, robin)
        XCTAssertTrue(try XCTUnwrap(renamed.details).dailyEnabled)
        XCTAssertEqual(renamed.details?.body, body)
        XCTAssertTrue(try XCTUnwrap(actions.prayerPeople().first).aliases.contains("Robin"))
        try actions.setPrayerAssociation(item.id, person: .init(name: "Robin Example"), from: renamed.details)
        let unlinked = try XCTUnwrap(actions.prayer(item.id))
        XCTAssertNil(unlinked.details?.personUID)
        XCTAssertEqual(unlinked.details?.personName, "Robin Example")
        XCTAssertEqual(unlinked.details?.body, body)
        XCTAssertTrue(try XCTUnwrap(unlinked.details).dailyEnabled)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }

    func testStaleIdentityAndInvalidPersonRefuseWithoutChangingTheRequest() throws {
        let item = try request(person: robin)
        try actions.setPrayerAssociation(item.id, person: .init(uid: other, name: "Aster"), from: item.details)
        XCTAssertThrowsError(try actions.setPrayerAssociation(item.id, person: .init(uid: robin, name: "Old Robin"), from: item.details))
        let current = try XCTUnwrap(actions.prayer(item.id))
        XCTAssertThrowsError(try actions.setPrayerAssociation(item.id, person: .init(uid: "bad", name: "Aster"), from: current.details))
        XCTAssertEqual(actions.prayerDetails(item.id)?.personUID, other)
        XCTAssertEqual(actions.prayerDetails(item.id)?.personName, "Aster")
    }

    func testSameNameLinkingRequiresSelectionAndNeverLinksAnotherIdentity() throws {
        let first = try request(), second = try request(), elsewhere = try request(person: other)
        XCTAssertEqual(Set(actions.unlinkedPrayerRequests(named: " robin ").map(\.id)), [first.id, second.id])
        XCTAssertThrowsError(try actions.namePrayerPerson(robin, name: "Robin", linkUnlinked: true))
        try actions.namePrayerPerson(robin, name: "Robin", selectedRequests: [first.id: try XCTUnwrap(first.details)])
        XCTAssertEqual(actions.prayerDetails(first.id)?.personUID, robin)
        XCTAssertNil(actions.prayerDetails(second.id)?.personUID)
        XCTAssertEqual(actions.prayerDetails(elsewhere.id)?.personUID, other)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertEqual(actions.prayerRevisions(first.id).count, 1)
    }

    func testChangedSameNamePreviewRefusesTheWholeBatch() throws {
        let first = try request(), second = try request()
        let bases = [first.id: try XCTUnwrap(first.details), second.id: try XCTUnwrap(second.details)]
        try actions.setPrayerAssociation(second.id, person: .init(name: "Different Robin"), from: second.details)
        XCTAssertThrowsError(try actions.namePrayerPerson(robin, name: "Robin", selectedRequests: bases))
        XCTAssertNil(actions.prayerDetails(first.id)?.personUID)
        XCTAssertNil(actions.prayerDetails(second.id)?.personUID)
    }

    func testLinkedNameRefreshIsExplicitRetainsOldNameAndCanonicalIdentity() throws {
        let item = try request(person: robin)
        let hint = PrayerRoute(personUID: robin, personName: "Robin Example").resolving(names: actions.prayerPersonNames())
        XCTAssertEqual(hint.personName, "Robin")
        XCTAssertEqual(hint.suggestedName, "Robin Example")
        XCTAssertEqual(actions.prayerDetails(item.id)?.personName, "Robin")
        try actions.namePrayerPerson(robin, name: "Robin Example")
        XCTAssertEqual(actions.prayerDetails(item.id)?.personUID, robin)
        XCTAssertEqual(actions.prayerDetails(item.id)?.personName, "Robin Example")
        XCTAssertEqual(actions.prayerPeople().first?.aliases, ["Robin"])
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }

    func testUnenrolledTypedAndInkPrayersAreDiscoverableAfterAssociation() throws {
        let (_, typed) = try source()
        try actions.setPrayerAssociation(typed.id, person: .init(uid: robin, name: "Robin"), from: nil)
        XCTAssertEqual(StudyActions.notePrayersOutsideRotation(actions.prayers()).map(\.id), [typed.id])
        XCTAssertEqual(StudyActions.notePrayersOutsideRotation(actions.prayers(), route: .init(personUID: robin)).map(\.id), [typed.id])
        let drawing = try actions.saveDrawing(DrawingData(width: 1000, height: 800, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [40, 60, 0.5]])
        ]))
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let note = try actions.newNote(anchor, body: DrawingFormat.reference(drawing.uid))
        _ = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 10, y: 20, width: 30, height: 40),
                                     label: "A made-up ink prayer", purpose: .prayer)
        let ink = try XCTUnwrap(actions.prayers(of: note).first)
        XCTAssertEqual(Set(StudyActions.notePrayersOutsideRotation(actions.prayers()).map(\.id)), [typed.id, ink.id])
        XCTAssertEqual(try actions.prayerSource(ink).state, .attached)
        container.mainContext.delete(drawing); try container.mainContext.save()
        XCTAssertEqual(try actions.prayerSource(ink).state, .drawingArriving)
    }

    func testEditedTrashedAndArrivingSourcesHaveDistinctContextAndKeepWords() throws {
        let (note, item) = try source()
        _ = try actions.addToDailyPrayers(item)
        let saved = try XCTUnwrap(actions.prayer(item.id))
        XCTAssertEqual(try actions.prayerSource(saved).state, .attached)
        _ = try actions.edit(note, from: actions.current(note), body: "Prayer: Different made-up words")
        let changed = try XCTUnwrap(actions.prayer(item.id))
        XCTAssertEqual(try actions.prayerSource(changed).state, .edited)
        XCTAssertEqual(try actions.prayerSource(changed).currentLines, ["Different made-up words"])
        XCTAssertEqual(changed.details?.body, saved.details?.body)
        try actions.trash(note)
        XCTAssertEqual(try actions.prayerSource(changed).state, .trashed)
        try actions.trash(note, restore: true)
        let flag = try XCTUnwrap(actions.questionFlag(item.id))
        flag.noteUID = "missing-fixture-note"; try container.mainContext.save()
        XCTAssertEqual(try actions.prayerSource(XCTUnwrap(actions.prayer(item.id))).state, .arriving)
        XCTAssertEqual(actions.prayerDetails(item.id)?.body, saved.details?.body)
    }

    func testKeepingSeparateRetainsSourceProvenanceAndRelinkKeepsSavedRequestWords() throws {
        let (note, original) = try source()
        _ = try actions.addToDailyPrayers(original)
        _ = try actions.edit(note, from: actions.current(note), body: "Prayer: A new source line")
        let changed = try XCTUnwrap(actions.prayer(original.id))
        let target = try XCTUnwrap(actions.prayers(of: note).first { $0.id != original.id })
        try actions.relinkPrayer(changed.id, to: target)
        XCTAssertEqual(actions.prayerDetails(changed.id)?.body, changed.details?.body)
        _ = try actions.edit(note, from: actions.current(note), body: "Prayer: Another source line")
        try actions.keepPrayerSeparate(changed.id)
        let detached = try XCTUnwrap(actions.prayer(changed.id))
        let provenance = try actions.prayerSource(detached)
        XCTAssertEqual(provenance.state, .detached)
        XCTAssertEqual(provenance.note?.uid, note.uid)
        XCTAssertEqual(detached.details?.body, changed.details?.body)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
    }

    func testMissingInkAndDetachedSourceClassificationIsNotEditedWords() {
        XCTAssertEqual(PrayerSourceState.resolve(kind: .ink, hasSourceID: true, noteHere: true, trashed: false, matches: true, drawingHere: false), .drawingArriving)
        XCTAssertEqual(PrayerSourceState.resolve(kind: .typed, hasSourceID: true, noteHere: true, trashed: false, matches: false, wordsHere: false), .arriving)
        XCTAssertEqual(PrayerSourceState.resolve(kind: .typed, hasSourceID: false, noteHere: false, trashed: false, matches: false), .detached)
        XCTAssertEqual(PrayerSourceState.resolve(kind: .request, hasSourceID: false, noteHere: false, trashed: false, matches: false), .standalone)
    }

    func testTaskHandoffContainsOnlyChosenActionOpaqueIdentityAndSource() throws {
        let item = try request(person: robin)
        let draft = PrayerTaskHandoff(personUID: robin, prayerUID: item.id)
        let parts = try XCTUnwrap(URLComponents(url: XCTUnwrap(draft.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.scheme, "slots"); XCTAssertEqual(parts.host, "add")
        XCTAssertEqual(Set(parts.queryItems?.map(\.name) ?? []), ["text", "notes"])
        XCTAssertEqual(parts.queryItems?.first { $0.name == "text" }?.value, "Ask for an update about:" + robin)
        XCTAssertEqual(parts.queryItems?.first { $0.name == "notes" }?.value, "Source: " + (draft.sourceURL?.absoluteString ?? ""))
        XCTAssertFalse(parts.url!.absoluteString.contains("Private"))
        let route = try XCTUnwrap(PrayerRoute.parse(XCTUnwrap(draft.sourceURL)))
        XCTAssertEqual(route.requestUID, item.id)
        XCTAssertTrue(route.matches(prayerUID: item.id, personUID: robin))
        XCTAssertFalse(route.matches(prayerUID: "another-request", personUID: robin))
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertNil(PrayerTaskHandoff(personUID: "bad", prayerUID: item.id).url)
        XCTAssertNil(PrayerTaskHandoff(personUID: robin, prayerUID: "../bad").url)
    }

    func testSundayPreparationIsSyncedRevisionedRetrySafeAndNotHeardOrPrayed() throws {
        var input = SundayPreparation.Input(on: "2026-10-18", title: "Made-up coming sermon", passage: .init(book: "Example", chapter: 1))
        input.observations = "A made-up observation"; input.questions = "A made-up question"
        input.prayer = "A made-up response"; input.practice = "A made-up practical step"
        let page = try actions.prepareSunday(input, uid: "made-up-sunday")
        let again = try actions.prepareSunday(input, uid: "made-up-sunday")
        XCTAssertEqual(page.uid, again.uid)
        var changedInput = input; changedInput.observations = "Changed but not silently saved"
        XCTAssertThrowsError(try actions.prepareSunday(changedInput, uid: "made-up-sunday"))
        XCTAssertEqual(actions.fetch(Note.self).count, 1)
        XCTAssertEqual(actions.fetch(NoteRevision.self).count, 1)
        XCTAssertEqual(actions.fetch(SermonEntry.self).first?.part, "study")
        XCTAssertNil(actions.fetch(SermonSession.self).first?.heldOn)
        XCTAssertEqual(actions.fetch(SermonSession.self).first?.mainPassage, input.passage)
        XCTAssertTrue(actions.body(page).contains("Planned for: 2026-10-18"))
        XCTAssertEqual(actions.sundayPreparations().first?.plannedOn, input.on)
        XCTAssertTrue(page === actions.note(page.uid), "Action results must belong to the caller's context for later edits")
        _ = try actions.retitle(page, to: "My renamed preparation")
        XCTAssertEqual(StudyActions(context: ModelContext(container)).note(page.uid)?.title, "My renamed preparation")
        XCTAssertEqual(actions.sundayPreparations().first?.plannedOn, input.on)
        XCTAssertEqual(actions.questions(of: page).filter { $0.purpose == .prayer }.count, 1)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertTrue(actions.fetch(PrayerDetails.self).isEmpty)
        XCTAssertThrowsError(try actions.prepareSunday(.init(on: "2026-02-31")))
        XCTAssertEqual(actions.fetch(SermonSession.self).count, 1)
    }

    func testOptionalResponsesAdvanceOnlyTheirStepAndDoNotEnrollOrRecordPrayer() throws {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let note = try actions.respondToStudy(anchor, words: "A made-up response", purpose: .prayer)
        XCTAssertEqual(actions.prayers(of: note).count, 1)
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertTrue(actions.fetch(PrayerDetails.self).isEmpty)
        var walk = Walkthrough(step: .respond)
        walk.advance(.init(location: .init(book: "Example", chapter: 1), responded: true))
        XCTAssertEqual(walk.step, .practice)
        walk.skip(); XCTAssertEqual(walk.step, .done)
        XCTAssertThrowsError(try actions.respondToStudy(anchor, words: " ", purpose: .prayer))
    }

    func freshStudy() throws -> ModelContainer {
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        fresh.mainContext.autosaveEnabled = false
        return fresh
    }

    func testPreparationRejectsUnsavedDrawingInEveryWritingFieldWithoutAnyInserts() throws {
        let missingDrawingUID = "00000000-0000-4000-8000-000000000003"
        for field in [\SundayPreparation.Input.observations, \.questions, \.prayer, \.practice] {
            // Each field needs its own empty study so one mistaken save cannot make later
            // attempts refuse only because their preparation ID is already in use.
            let fresh = try freshStudy()
            let preparing = StudyActions(context: fresh.mainContext)
            var input = SundayPreparation.Input(on: "2026-10-18")
            input[keyPath: field] = DrawingFormat.reference(missingDrawingUID)
            XCTAssertEqual(DrawingFormat.references(in: input.body), [missingDrawingUID])
            XCTAssertEqual(preparing.drawingsNotHere(in: input.body), [missingDrawingUID])
            XCTAssertThrowsError(try preparing.prepareSunday(input, uid: "rejected-preparation")) { error in
                XCTAssertEqual(error as? StudyActions.Problem,
                               .message("This note refers to a drawing that was never saved. Insert the drawing again."))
            }
            let saved = StudyActions(context: ModelContext(fresh))
            XCTAssertTrue(saved.fetch(Note.self).isEmpty)
            XCTAssertTrue(saved.fetch(NoteRevision.self).isEmpty)
            XCTAssertTrue(saved.fetch(SermonSession.self).isEmpty)
            XCTAssertTrue(saved.fetch(SermonEntry.self).isEmpty)
            XCTAssertTrue(saved.fetch(HistoryEvent.self).isEmpty)
        }
    }

    func testPreparationWithSavedDrawingSurvivesCompleteExportAndFreshRestore() throws {
        let data = DrawingData(width: 1000, height: 800, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [40, 60, 0.5]])
        ])
        let drawing = try actions.saveDrawing(data)
        var input = SundayPreparation.Input(on: "2026-10-18", title: "Made-up coming lesson", speaker: "Made-up speaker",
                                            passage: .init(book: "Example", chapter: 1))
        input.observations = "Made-up observations\n" + DrawingFormat.reference(drawing.uid)
        input.questions = "Made-up question"; input.prayer = "Made-up prayer"; input.practice = "Made-up practice"
        let page = try actions.prepareSunday(input, uid: "complete-preparation")
        let fresh = try freshStudy()
        let report = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "\n"))
        XCTAssertEqual(report.retainedContext, 1)
        let restored = StudyActions(context: fresh.mainContext)
        let copy = try XCTUnwrap(restored.note(page.uid))
        XCTAssertEqual(restored.body(copy), actions.body(page))
        XCTAssertEqual(restored.drawing(drawing.uid), data)
        XCTAssertEqual(restored.sundayPreparations().map(\.id), [page.uid])
        XCTAssertEqual(restored.sundayPreparations().first?.plannedOn, input.on)
        XCTAssertEqual(restored.fetch(SermonEntry.self).first?.noteUID, page.uid)
        XCTAssertNil(restored.fetch(SermonSession.self).first?.heldOn)
    }

    func testFreshRestoreRetainsDetachedSourcePriorNamesAndRenamedPreparationIdentity() throws {
        let (note, sourcePrayer) = try source()
        try actions.setPrayerAssociation(sourcePrayer.id, person: .init(uid: robin, name: "Robin"), from: nil)
        try actions.namePrayerPerson(robin, name: "Robin Example")
        _ = try actions.edit(note, from: actions.current(note), body: "A note with no current prayer line")
        try actions.keepPrayerSeparate(sourcePrayer.id)
        let page = try actions.prepareSunday(.init(on: "2026-10-18"), uid: "retained-preparation")
        _ = try actions.retitle(page, to: "My renamed page")
        _ = try actions.edit(page, from: actions.current(page), body: "Revised preparation without the generated headings")
        let archive = try StudyExport.build(container.mainContext)
        let rows = try XCTUnwrap((archive["retained_study_context"] as? [String: Any])?["events"] as? [[String: Any]])
        XCTAssertEqual(Set(rows.compactMap { $0["kind"] as? String }), ["prayer-kept-separate", "prayer-person-name-prior", "sunday-prepared", "history-field"])
        let bytes = try JSONSerialization.data(withJSONObject: archive)
        let fresh = try freshStudy()
        let report = try WebImport.run(bytes, context: fresh.mainContext, library: library)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "\n"))
        XCTAssertEqual(report.retainedContext, rows.count)
        let restored = StudyActions(context: fresh.mainContext)
        let detached = try XCTUnwrap(restored.prayer(sourcePrayer.id))
        let provenance = try restored.prayerSource(detached)
        XCTAssertEqual(provenance.state, .detached)
        XCTAssertEqual(provenance.note?.uid, note.uid)
        let retained = try XCTUnwrap(restored.fetch(HistoryEvent.self).first { $0.kind == "prayer-kept-separate" })
        let source = try JSONDecoder().decode(PrayerDetachedSource.self, from: Data(retained.detail.utf8))
        XCTAssertEqual(source.sourceWords, sourcePrayer.text)
        XCTAssertEqual(restored.prayerPeople().first?.aliases, ["Robin"])
        XCTAssertEqual(Prayers.personChoices(try restored.prayerPresentation(at: .now, preparesDay: false).presentation.people, query: "Robin").first?.uid, robin)
        XCTAssertEqual(restored.sundayPreparations().first?.id, page.uid)
        XCTAssertEqual(restored.sundayPreparations().first?.plannedOn, "2026-10-18")
        XCTAssertEqual(restored.note(page.uid)?.title, "My renamed page")
        XCTAssertEqual(try WebImport.run(bytes, context: fresh.mainContext, library: library).retainedContext, 0)
        XCTAssertEqual(restored.fetch(HistoryEvent.self).filter { StudyRetainedContext.kinds.contains($0.kind) }.count, rows.count)
    }

    func testRetainedContextRejectsMalformedRowsAndNeverOverwritesAnExistingEvent() throws {
        let item = try request(person: robin)
        try actions.namePrayerPerson(robin, name: "Robin Example")
        let event = try XCTUnwrap(actions.fetch(HistoryEvent.self).first { $0.kind == "prayer-person-name-prior" })
        let section = StudyRetainedContext.exportRows([event])
        var rows = try XCTUnwrap(section["events"] as? [[String: Any]])
        rows[0]["detail"] = "Different earlier name"
        rows.append(["id": "invalid-row", "kind": "prayer-kept-separate", "item_id": item.id,
                     "detail": "not JSON", "device": "fixture", "created_at": StudyExport.iso(.now)])
        let result = try StudyRetainedContext.importRows(["version": 1, "events": rows], context: container.mainContext)
        XCTAssertEqual(result.added, 0)
        XCTAssertEqual(result.problems.count, 2)
        XCTAssertEqual(event.detail, "Robin")
        XCTAssertEqual(try StudyRetainedContext.importRows([:], context: container.mainContext).added, 0)
    }

    func testActualPickerPresentationContainsAliasesRecentsAndAllRequestTitles() throws {
        _ = try request(name: "Aaron", person: other)
        let first = try request(person: robin)
        var input = Prayers.Request(title: "Second made-up request", body: "Other private made-up words")
        input.subjectKind = "person"; input.personUID = robin; input.personName = "Robin"
        _ = try actions.addPrayer(input)
        try actions.namePrayerPerson(robin, name: "Zinnia Example", at: .now.addingTimeInterval(100))
        let presentation = try actions.prayerPresentation(at: .now, preparesDay: false).presentation
        XCTAssertEqual(Prayers.personChoices(presentation.people, query: "Robin").first?.uid, robin)
        XCTAssertEqual(Prayers.personChoices(presentation.people, query: "Second made-up").first?.uid, robin)
        XCTAssertEqual(presentation.people.first { $0.uid == robin }?.aliases, ["Robin"])
        XCTAssertEqual(Prayers.personChoices(presentation.people, query: "").first?.uid, robin)
        XCTAssertEqual(presentation.people.first { $0.uid == robin }?.lastUsedAt, actions.prayerDetails(first.id)?.updatedAt)
        XCTAssertEqual(presentation.people, actions.prayerPeople())
    }

    func testExactSourceBacklinkFiltersTwoSamePersonRequestsAndChangesReloadIdentity() throws {
        let (_, first) = try source("Prayer: First made-up request")
        let (_, second) = try source("Prayer: Second made-up request")
        try actions.setPrayerAssociation(first.id, person: .init(uid: robin, name: "Robin"), from: nil)
        try actions.setPrayerAssociation(second.id, person: .init(uid: robin, name: "Robin"), from: nil)
        let firstRoute = PrayerRoute(personUID: robin, requestUID: first.id)
        let secondRoute = PrayerRoute(personUID: robin, requestUID: second.id)
        XCTAssertEqual(StudyActions.notePrayersOutsideRotation(actions.prayers(), route: firstRoute).map(\.id), [first.id])
        XCTAssertEqual(StudyActions.notePrayersOutsideRotation(actions.prayers(), route: secondRoute).map(\.id), [second.id])
        XCTAssertNotEqual(firstRoute.reloadIdentity, secondRoute.reloadIdentity)
        XCTAssertEqual(Set(StudyActions.notePrayersOutsideRotation(actions.prayers(), route: .init(personUID: robin)).map(\.id)), [first.id, second.id])
    }

    func testRemovedTypedSourceStillOffersRevisionWithExplicitMissingSourceExplanation() throws {
        let (note, prayer) = try source()
        try actions.setPrayerAssociation(prayer.id, person: .init(uid: robin, name: "Robin"), from: nil)
        _ = try actions.edit(note, from: actions.current(note), body: "Source prayer line removed")
        let retained = try XCTUnwrap(actions.prayer(prayer.id))
        let snapshot = try actions.prayerSource(retained)
        XCTAssertEqual(snapshot.state, .edited)
        XCTAssertTrue(snapshot.currentLines.isEmpty)
        XCTAssertTrue(snapshot.offersRevision)
        XCTAssertNotNil(snapshot.comparisonExplanation)
        let base = actions.prayerHeads(prayer.id).first
        _ = try actions.editPrayer(XCTUnwrap(retained.flag), from: base, body: "Revised retained request")
        XCTAssertEqual(actions.prayerDetails(prayer.id)?.body, "Revised retained request")
        XCTAssertEqual(actions.body(note), "Source prayer line removed")
        XCTAssertEqual(actions.prayerRevisions(prayer.id).count, 2)
    }

    func testRemovedInkSourceWithoutTypedLinesStillOffersRequestRevision() throws {
        let data = DrawingData(width: 1000, height: 800, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [40, 60, 0.5]])
        ])
        let drawing = try actions.saveDrawing(data)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let note = try actions.newNote(anchor, body: DrawingFormat.reference(drawing.uid))
        _ = try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 10, y: 20, width: 30, height: 40),
                                     label: "Made-up ink request", purpose: .prayer)
        let prayer = try XCTUnwrap(actions.prayers(of: note).first)
        try actions.setPrayerAssociation(prayer.id, person: .init(uid: robin, name: "Robin"), from: nil)
        XCTAssertEqual(prayer.kind, .ink)
        let retained = try XCTUnwrap(actions.prayer(prayer.id))
        let beforeRemoval = try actions.prayerSource(retained)
        XCTAssertEqual(beforeRemoval.state, .attached)
        XCTAssertTrue(beforeRemoval.currentLines.isEmpty)
        _ = try actions.edit(note, from: actions.current(note), body: "The drawing was removed from this page")
        let afterRemoval = try XCTUnwrap(actions.prayer(prayer.id))
        XCTAssertEqual(afterRemoval.id, retained.id)
        XCTAssertEqual(afterRemoval.details?.body, retained.details?.body)
        XCTAssertEqual(actions.drawing(drawing.uid), data, "Removing the page reference keeps the saved ink")
        let snapshot = try actions.prayerSource(afterRemoval)
        XCTAssertEqual(snapshot.state, .edited)
        XCTAssertTrue(snapshot.currentLines.isEmpty)
        XCTAssertTrue(snapshot.offersRevision)
        XCTAssertNotNil(snapshot.comparisonExplanation)
    }
}

final class WJSelectionTests: XCTestCase {
    func testComingPassageSnapshotReadsEachChapterOnceAndRetainsRangeAndArrival() {
        var reads: [Int] = []
        let passage = PassageRef(book: "Example", chapter: 1, verse: 2, endChapter: 3, endVerse: 2)
        let snapshot = SundayPreparation.comingPassage(passage) { book, number in
            XCTAssertEqual(book, "Example"); reads.append(number)
            if number == 2 { return nil }
            return Library.Chapter(book: book, chapter: number, sha256: "fixture", verses: [
                .init(number: 1, text: "Made-up one", missing: false), .init(number: 2, text: "Made-up two", missing: false),
                .init(number: 3, text: "", missing: true)
            ])
        }
        XCTAssertEqual(reads, [1, 2, 3])
        for _ in 0..<3 {
            XCTAssertEqual(snapshot[0].verses?.map(\.number), [2, 3])
            XCTAssertNil(snapshot[1].verses)
            XCTAssertEqual(snapshot[2].verses?.map(\.number), [1, 2])
        }
        XCTAssertEqual(reads, [1, 2, 3], "Rendering the retained snapshot must not read the library again")
    }

    func testSearchUsesPriorNamesAndKeepsSameNameUIDsDistinct() {
        let old = Prayers.Person(uid: "id-1", name: "Robin Example", aliases: ["Rob"], lastUsedAt: Date(timeIntervalSince1970: 1))
        let recent = Prayers.Person(uid: "id-2", name: "Robin Example", lastUsedAt: Date(timeIntervalSince1970: 2))
        XCTAssertEqual(Prayers.personChoices([old, recent], query: "Rob").count, 2)
        XCTAssertEqual(Prayers.personChoices([old, recent], query: " Rob ").map(\.uid), ["id-1", "id-2"])
        XCTAssertEqual(Prayers.personChoices([old, recent], query: "").map(\.uid), ["id-2", "id-1"])
        XCTAssertTrue(Prayers.personChoices([old], query: "Unknown").isEmpty)
    }

    func testComingSundayUsesZoneRulesAcrossThePacificFallBack() throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-01T07:30:00Z"))
        XCTAssertEqual(SundayPreparation.comingSunday(from: date, zone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))), "2026-11-01")
        let after = date.addingTimeInterval(2 * 3600)
        XCTAssertEqual(SundayPreparation.comingSunday(from: after, zone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))), "2026-11-01")
    }
}
