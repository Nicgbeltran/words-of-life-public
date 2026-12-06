import SwiftData
import XCTest

@MainActor final class WXPrayerLifecycleTests: XCTestCase {
    // A ModelContext does not keep its container alive. Some tests intentionally discard
    // the returned container, so the test case owns it until all context work is finished.
    private var fixtureContainer: ModelContainer?
    private var fixtureModel: AppModel?
    private var fixtureSuiteName: String?

    private func fixture() throws -> (ModelContainer, StudyActions, AppModel) {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        fixtureContainer = container
        let actions = StudyActions(context: container.mainContext)
        try actions.setPrayerSettings(timeZoneID: "UTC")
        let name = "WX-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: name))
        fixtureSuiteName = name
        let model = AppModel(library: try Library.inMemory(), context: container.mainContext, defaults: suite, keepsArchive: false)
        fixtureModel = model
        return (container, actions, model)
    }

    override func tearDown() async throws {
        if let observer = fixtureModel?.localSaveObserver { NotificationCenter.default.removeObserver(observer) }
        if let observer = fixtureModel?.localWillSaveObserver { NotificationCenter.default.removeObserver(observer) }
        fixtureModel = nil
        fixtureContainer = nil
        if let name = fixtureSuiteName { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        fixtureSuiteName = nil
    }

    let instant = Date(timeIntervalSince1970: 1_791_806_400)

    func testFixtureKeepsTheStoreAliveAfterTheCallerDiscardsItsContainer() throws {
        weak var returnedContainer: ModelContainer?
        let actions = try autoreleasepool {
            let (container, actions, _) = try fixture()
            returnedContainer = container
            return actions
        }
        // Fail at ownership, rather than letting the following SwiftData operation trap.
        _ = try XCTUnwrap(returnedContainer, "The fixture must own the store for the whole test")
        try actions.addPrayer(.init(title: "Synthetic", body: "Made-up words"), uid: "retained")
        XCTAssertEqual(actions.prayer("retained")?.title, "Synthetic")
    }

    func testBackupChecksNextDayWhileOpenAndNeverMarksFailedCopySuccessful() async throws {
        let (container, actions, _) = try fixture()
        try actions.addPrayer(.init(title: "Synthetic", body: "Made-up request"), uid: "backup")
        let folder = FileManager.default.temporaryDirectory.appending(path: "wx-backups-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let status = LifecycleBackups()
        status.check(container.mainContext, now: instant, folder: folder)
        while status.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(status.lastSuccessful)
        XCTAssertNil(status.problem)
        status.check(container.mainContext, now: instant.addingTimeInterval(86_400), folder: folder)
        while status.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }.count, 2)
        // A file where the directory should be gives a real disk failure, with no fake success.
        let bad = folder.appending(path: "not-a-directory")
        try Data("blocked".utf8).write(to: bad)
        let failure = LifecycleBackups()
        failure.check(container.mainContext, now: instant, folder: bad)
        while failure.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(failure.lastSuccessful); XCTAssertNotNil(failure.problem)
    }

    func testBackupDaysUseEachDatesZoneRulesAcrossDST() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let f = ISO8601DateFormatter()
        XCTAssertEqual(LifecycleBackups.key(try XCTUnwrap(f.date(from: "2026-11-01T07:30:00Z")), zone: zone), "2026-11-01")
        XCTAssertEqual(LifecycleBackups.key(try XCTUnwrap(f.date(from: "2026-11-02T07:30:00Z")), zone: zone), "2026-11-01")
        XCTAssertEqual(LifecycleBackups.key(try XCTUnwrap(f.date(from: "2026-11-02T08:30:00Z")), zone: zone), "2026-11-02")
    }

    func testReadinessNeverDealsAndSeparatesLocalAvailabilityFromSync() throws {
        let (_, actions, _) = try fixture()
        try actions.addPrayer(.init(title: "Synthetic", body: "Made-up words"), uid: "available")
        let before = PrayerAvailability.scan(actions, at: instant)
        XCTAssertEqual(before.requests, 1); XCTAssertFalse(before.hasHand)
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        let after = PrayerAvailability.scan(actions, at: instant)
        XCTAssertEqual(after.item.state, .ready)
        XCTAssertTrue(after.item.detail.contains("does not establish"))
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        actions.fetch(PrayerHand.self).first?.entriesJSON = "not JSON"
        try actions.context.save()
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).item.state, .problem)
    }

    private func sourceNote(_ body: String, model: AppModel) throws -> Note {
        try model.library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let chapter = try XCTUnwrap(model.library.chapter("Example", 1))
        return try model.actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1), body: body)
    }

    private var syntheticDrawing: DrawingData {
        .init(width: 1000, height: 800, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [40, 60, 0.5]])
        ])
    }

    func testReadinessValidatesRequiredDrawingAndDoesNotReadUnrelatedDrawingPayloads() throws {
        let (_, actions, model) = try fixture()
        let drawing = try actions.saveDrawing(syntheticDrawing)
        let unrelated = try actions.saveDrawing(syntheticDrawing)
        let note = try sourceNote("Prayer: Synthetic source\n" + DrawingFormat.reference(drawing.uid), model: model)
        _ = try actions.addToDailyPrayers(try XCTUnwrap(actions.prayers(of: note).first))
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        let captured = try PrayerAvailability.capture(actions, at: instant)
        XCTAssertEqual(Set(captured.drawings.keys), [drawing.uid])
        XCTAssertFalse(captured.drawings.keys.contains(unrelated.uid))
        XCTAssertEqual(captured.validated().item.state, .ready)
        drawing.data = Data("nonempty corrupt drawing".utf8)
        try actions.context.save()
        let corrupt = PrayerAvailability.scan(actions, at: instant)
        XCTAssertEqual(corrupt.missingDrawings, 1)
        XCTAssertEqual(corrupt.item.state, .waiting)
        XCTAssertTrue(corrupt.item.detail.contains("unreadable"))
        let invalidPage = DrawingData(width: 1000, height: -1, paper: "plain", strokes: [])
        drawing.data = try DrawingFormat.encode(invalidPage)
        try actions.context.save()
        XCTAssertEqual(PrayerAvailability.scan(actions, at: instant).missingDrawings, 1, "Decodable but invalid format also cannot open")
    }

    func testReadinessReportsSourceNoteWithMissingRevision() throws {
        let (_, actions, model) = try fixture()
        let note = try sourceNote("Prayer: Synthetic source", model: model)
        _ = try actions.addToDailyPrayers(try XCTUnwrap(actions.prayers(of: note).first))
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        for revision in actions.revisions(of: note.uid) { actions.context.delete(revision) }
        try actions.context.save()
        let value = PrayerAvailability.scan(actions, at: instant)
        XCTAssertEqual(value.missingSourceRevisions, 1)
        XCTAssertNotEqual(value.item.state, .ready)
    }

    func testReadinessRenderingNeverLoadsAndMinuteOrUnrelatedSavesReuseAvailability() async throws {
        let (_, actions, model) = try fixture()
        try actions.addPrayer(.init(title: "Synthetic", body: "Made-up words"), uid: "available")
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        for _ in 0..<5 { XCTAssertTrue(model.prayerOfflineAvailability().checking) }
        XCTAssertEqual(model.pulse.prayerAvailability.loads, 0, "Reading the value must never fetch")
        await model.loadPrayerAvailability(at: instant)
        XCTAssertEqual(model.prayerOfflineAvailability().item.state, .ready)
        XCTAssertEqual(model.pulse.prayerAvailability.loads, 1)
        model.watchLocalSaves()
        let before = model.pulse.prayerAvailabilityRevision
        _ = try actions.saveDrawing(syntheticDrawing)
        actions.log("synthetic-unrelated", "", ""); try actions.context.save(); model.changed()
        XCTAssertEqual(model.pulse.prayerAvailabilityRevision, before, "Unrelated drawing/history saves must not re-read prayer bytes")
        await model.loadPrayerAvailability(at: instant.addingTimeInterval(120))
        XCTAssertEqual(model.pulse.prayerAvailability.loads, 1)
        await model.loadPrayerAvailability(at: instant.addingTimeInterval(86_400))
        XCTAssertEqual(model.pulse.prayerAvailability.loads, 2)
        XCTAssertFalse(model.prayerOfflineAvailability().hasHand, "A new-day check never deals")
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 1)
    }

    func testSourceDrawingSaveInvalidatesAvailabilityOutsideRendering() async throws {
        let (_, actions, model) = try fixture()
        let drawing = try actions.saveDrawing(syntheticDrawing)
        let note = try sourceNote("Prayer: Synthetic source\n" + DrawingFormat.reference(drawing.uid), model: model)
        _ = try actions.addToDailyPrayers(try XCTUnwrap(actions.prayers(of: note).first))
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        await model.loadPrayerAvailability(at: instant)
        model.watchLocalSaves()
        let before = model.pulse.prayerAvailabilityRevision
        drawing.data = Data("corrupt".utf8); try actions.context.save()
        XCTAssertGreaterThan(model.pulse.prayerAvailabilityRevision, before)
        await model.loadPrayerAvailability(at: instant)
        XCTAssertEqual(model.prayerOfflineAvailability().missingDrawings, 1)
    }

    func testLocalOnlyRelaunchRestoresFailureBeforeCloudKitGuardAndOnlyOnce() throws {
        let (_, _, model) = try fixture()
        let folder = FileManager.default.temporaryDirectory.appending(path: "wx-ledger-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var saved = SyncLedger()
        saved.localSaveFailure = "Synthetic disk failure"; saved.lastChange = instant
        saved.write(in: folder)
        model.watchSync(ledgerFolder: folder, syncEnabled: false)
        XCTAssertEqual(model.pulse.ledger.localSaveFailure, saved.localSaveFailure)
        XCTAssertEqual(model.pulse.ledger.lastChange, instant)
        XCTAssertEqual(model.pulse.ledger.headline(enabled: false, problem: nil, device: "Mac").tone, .bad)
        model.pulse.ledger.localSaveFailure = "A newer in-session failure"
        model.watchSync(ledgerFolder: folder, syncEnabled: false)
        XCTAssertEqual(model.pulse.ledger.localSaveFailure, "A newer in-session failure")
    }

    func testSurfaceSnapshotColdLoadsWithoutDealingAndRefreshesOffscreenChangesAndPrayerDay() throws {
        let (_, actions, model) = try fixture()
        model.watchLocalSaves()
        let uid = "00000000-0000-4000-8000-000000000001"
        var request = Prayers.Request(title: "Synthetic title", body: "Private made-up words")
        request.subjectKind = "person"; request.personUID = uid; request.personName = "Robin"
        let flag = try actions.addPrayer(request, uid: "surface")
        model.loadPrayerSurfacePresentation(at: instant)
        XCTAssertNil(model.pulse.prayerPresentation.snapshot, "No visible Prayer/Today load is needed")
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty, "Surface refresh is read-only")
        XCTAssertEqual(model.pulse.prayerSurfacePresentation.snapshot?.people.first?.name, "Robin")
        _ = try actions.confirmFirstPrayerDeal(at: instant)
        model.loadPrayerSurfacePresentation(at: instant)
        let first = try XCTUnwrap(model.pulse.prayerSurfacePresentation.snapshot)
        XCTAssertEqual(PrayerWidgetPublishing.makeSnapshot(first, at: instant).rows.first?.title, "Synthetic title")
        request.title = "Renamed title"; request.personName = "Aster"
        try actions.setPrayerDetails(flag, request)
        try actions.prayed(prayerUID: flag.uid, on: first.day)
        model.loadPrayerSurfacePresentation(at: instant.addingTimeInterval(60))
        let renamed = try XCTUnwrap(model.pulse.prayerSurfacePresentation.snapshot)
        let widget = PrayerWidgetPublishing.makeSnapshot(renamed, at: instant.addingTimeInterval(60))
        XCTAssertEqual(widget.rows.first?.title, "Renamed title"); XCTAssertEqual(widget.rows.first?.prayed, true)
        let entries = PrayerSpotlightEntry.entries(generic: false, selected: [uid], people: renamed.people)
        XCTAssertEqual(entries.first?.title, "Prayer for Aster")
        try actions.removePrayer(try XCTUnwrap(actions.prayer(flag.uid)))
        model.loadPrayerSurfacePresentation(at: instant.addingTimeInterval(120))
        let removed = try XCTUnwrap(model.pulse.prayerSurfacePresentation.snapshot)
        XCTAssertTrue(PrayerWidgetPublishing.makeSnapshot(removed, at: instant.addingTimeInterval(120)).rows.isEmpty)
        XCTAssertTrue(PrayerSpotlightEntry.entries(generic: false, selected: [uid], people: removed.people).isEmpty)
        model.loadPrayerSurfacePresentation(at: instant.addingTimeInterval(86_400))
        XCTAssertNotEqual(model.pulse.prayerSurfacePresentation.snapshot?.day, first.day)
        XCTAssertEqual(actions.fetch(PrayerHand.self).count, 1)
    }

    func testSurfaceRefreshCreatesNoSettingsAndCorruptHandCannotBecomeFreshWidgetData() throws {
        let (_, actions, model) = try fixture()
        model.watchLocalSaves()
        for settings in actions.fetch(PrayerSettings.self) { actions.context.delete(settings) }
        try actions.context.save()
        model.loadPrayerSurfacePresentation(at: instant)
        XCTAssertNotNil(model.pulse.prayerSurfacePresentation.snapshot)
        XCTAssertTrue(actions.fetch(PrayerSettings.self).isEmpty)
        XCTAssertTrue(actions.fetch(PrayerHand.self).isEmpty)
        try actions.setPrayerSettings(timeZoneID: "UTC")
        try actions.addPrayer(.init(title: "Synthetic", body: "Made-up words"), uid: "corrupt-surface")
        let hand = try actions.confirmFirstPrayerDeal(at: instant)
        model.loadPrayerSurfacePresentation(at: instant)
        XCTAssertNotNil(model.pulse.prayerSurfacePresentation.snapshot)
        hand.entriesJSON = "corrupt JSON"; try actions.context.save()
        model.loadPrayerSurfacePresentation(at: instant.addingTimeInterval(60))
        XCTAssertNil(model.pulse.prayerSurfacePresentation.snapshot, "An unreadable hand cannot get a new widget timestamp")
    }

    func testTodayFocusProjectsNotePrayersOutsideHandAndClearingRestoresThem() throws {
        let (_, actions, model) = try fixture()
        let note = try sourceNote("Prayer: Synthetic world prayer", model: model)
        let item = try XCTUnwrap(actions.prayers(of: note).first)
        let details = try actions.addToDailyPrayers(item)
        details.category = "world"; details.dailyEnabled = false
        try actions.context.save()
        model.loadPrayerPresentation(at: instant)
        XCTAssertEqual(model.todayNotePrayerItems.map(\.id), [item.id])
        model.pulse.surfaces.focusCategory = "church"
        XCTAssertTrue(model.todayNotePrayerItems.isEmpty)
        model.pulse.surfaces.focusCategory = "world"
        XCTAssertEqual(model.todayNotePrayerItems.map(\.id), [item.id])
        model.pulse.surfaces.focusCategory = nil
        XCTAssertEqual(model.todayNotePrayerItems.map(\.id), [item.id])
        XCTAssertTrue(actions.prayerEvents().isEmpty)
        XCTAssertEqual(actions.prayerDetails(item.id)?.category, "world")
    }

    func testEveryTodayAnchorTapEmitsScrollEvenWhenAlreadySelected() throws {
        let (_, _, model) = try fixture()
        let before = model.todayScrollRequest
        model.scrollToday(to: .read); model.scrollToday(to: .read)
        XCTAssertEqual(model.todayScrollRequest, before + 2)
        model.scrollToday(to: .pray); model.scrollToday(to: .pray)
        XCTAssertEqual(model.todayScrollRequest, before + 4)
        XCTAssertEqual(model.todayAnchor, .pray)
    }

    func testPrayerDayExplainsTravelWithoutChangingChosenZone() {
        XCTAssertTrue(PrayerDayWords.label(day: "2026-10-14", zone: "Asia/Tokyo", localDay: "2026-10-13").contains("keeps its chosen time zone"))
        XCTAssertEqual(PrayerDayWords.label(day: "2026-10-13", zone: "UTC", localDay: "2026-10-13"), "Prayer day: 2026-10-13 · UTC")
    }

    func testOnlyRelevantModelKindsInvalidatePrayerAndUnknownMetadataIsConservative() {
        XCTAssertFalse(PrayerInvalidation.affectsPrayer(["Mark", "HistoryEvent", "ReadingLog", "ReviewState"]))
        for entity in PrayerInvalidation.entities { XCTAssertTrue(PrayerInvalidation.affectsPrayer([entity])) }
        XCTAssertTrue(PrayerInvalidation.affectsPrayer(nil))
        XCTAssertFalse(PrayerInvalidation.affectsPrayer([]))
    }

    func testTargetDayPredicatesAndAlsoPrayedIncludeRequestsNeverDealt() throws {
        let (_, actions, _) = try fixture()
        for uid in ["in-hand", "outside", "other-day"] { try actions.addPrayer(.init(title: uid, body: "Made-up words"), uid: uid) }
        let entries = [Prayers.HandEntry(prayerUID: "in-hand", title: "In hand")]
        actions.context.insert(PrayerHand(on: "2026-10-12", candidateUID: "a", entriesJSON: String(decoding: try JSONEncoder().encode(entries), as: UTF8.self)))
        try actions.context.save()
        try actions.prayed(prayerUID: "outside", on: "2026-10-12")
        try actions.prayed(prayerUID: "other-day", on: "2026-10-11")
        XCTAssertEqual(actions.prayerEvents(on: "2026-10-12").map(\.prayerUID), ["outside"])
        XCTAssertEqual(actions.prayerHand(on: "2026-10-12")?.alsoPrayed.compactMap { $0.entry.prayerUID }, ["outside"])
        XCTAssertEqual(actions.prayerHand(on: "2026-10-12")?.rows.map(\.entry), entries)
    }

    func testFailedLocalSaveDoesNotClaimUploadAndImportCannotClearUploadFailure() throws {
        let (_, _, model) = try fixture()
        XCTAssertFalse(model.save { throw StudyActions.Problem.message("Made-up disk failure") })
        XCTAssertNotNil(model.pulse.ledger.localSaveFailure)
        XCTAssertNil(model.pulse.ledger.lastChange)
        XCTAssertEqual(model.pulse.ledger.headline(enabled: false, problem: nil, device: "Mac").tone, .bad)
        var ledger = SyncLedger()
        ledger.apply(.init(id: UUID(), kind: .export, start: instant, end: instant, succeeded: false, errorDomain: "CKErrorDomain", errorCode: 3))
        ledger.apply(.init(id: UUID(), kind: .import, start: instant, end: instant, succeeded: true))
        XCTAssertNotNil(ledger.failure)
    }

    func testTodaySummaryCachesReadingAndReviewUntilRevisionOrDayChanges() throws {
        let (_, actions, model) = try fixture()
        let cache = TodaySummaryCache()
        cache.load(actions, revision: 1, day: "2026-10-12", memoryDue: 0)
        XCTAssertEqual(cache.snapshot.day, "2026-10-12")
        try actions.markRead(book: "Example", chapter: 1, today: "2026-10-12", read: true)
        cache.load(actions, revision: 1, day: "2026-10-12", memoryDue: 0)
        XCTAssertTrue(cache.snapshot.reads.isEmpty)
        cache.load(actions, revision: 2, day: "2026-10-12", memoryDue: 0)
        XCTAssertEqual(cache.snapshot.reads["Example|1"], ["2026-10-12"])
        model.showToday(anchor: .pray)
        XCTAssertEqual(model.todayAnchor, .pray); XCTAssertTrue(model.showingToday)
        model.beginPrayerCapture()
        XCTAssertTrue(model.showingPrayer); XCTAssertFalse(model.showingToday); XCTAssertNotNil(model.prayerCapture)
    }
    func testCheckedLocalSaveObservationSkipsHistoryOnlyChangesAndTracksPrayerChanges() throws {
        let (_, actions, model) = try fixture()
        model.watchLocalSaves()
        defer {
            if let observer = model.localSaveObserver { NotificationCenter.default.removeObserver(observer) }
            if let observer = model.localWillSaveObserver { NotificationCenter.default.removeObserver(observer) }
        }
        let before = model.pulse.prayerRevision
        actions.log("synthetic-only", "no-private-record", "")
        try actions.context.save()
        model.changed()
        XCTAssertEqual(model.pulse.prayerRevision, before, "A history-only save must not invalidate the prayer graph")
        XCTAssertNotNil(model.pulse.ledger.lastChange, "A successful local save is visible with sync off")
        try actions.addPrayer(.init(title: "Synthetic", body: "Made-up words"), uid: "observer")
        model.changed()
        XCTAssertGreaterThan(model.pulse.prayerRevision, before)
        model.pulse.ledger.localSaveFailure = "Made-up earlier save failure"
        actions.log("synthetic-only", "no-private-record", "")
        try actions.context.save()
        XCTAssertNil(model.pulse.ledger.localSaveFailure)
    }

    func testAnotherContextsSaveCannotClaimALocalSaveOrClearThisContextsFailure() throws {
        let (container, _, model) = try fixture()
        model.watchLocalSaves()
        let before = model.pulse.prayerRevision
        let failure = "Made-up local save failure"
        model.pulse.ledger.localSaveFailure = failure
        let other = StudyActions(context: ModelContext(container))
        try other.addPrayer(.init(title: "Synthetic other context", body: "Made-up words"), uid: "other-context")
        XCTAssertEqual(model.pulse.prayerRevision, before)
        XCTAssertNil(model.pulse.ledger.lastChange)
        XCTAssertEqual(model.pulse.ledger.localSaveFailure, failure)
    }

    func testReviewedAssociationRefreshesBothPrayerCachesWithoutSavingAnotherEditorsDraft() throws {
        let (container, actions, model) = try fixture()
        container.mainContext.autosaveEnabled = false
        let note = try sourceNote("Synthetic unfinished note", model: model)
        var request = Prayers.Request(title: "Synthetic request", body: "Made-up words")
        request.subjectKind = "person"; request.personName = "Robin"
        let flag = try actions.addPrayer(request, uid: "isolated-association")
        let base = try XCTUnwrap(actions.prayerDetails(flag.uid))
        model.watchLocalSaves()
        model.loadPrayerPresentation(at: instant)
        let before = model.pulse.prayerRevision
        let availabilityBefore = model.pulse.prayerAvailabilityRevision
        model.pulse.ledger.localSaveFailure = "Earlier made-up failure"
        note.title = "An unrelated unfinished edit"
        let uid = "00000000-0000-4000-8000-000000000001"

        XCTAssertTrue(model.save(savingContext: false) {
            try actions.setPrayerAssociation(flag.uid, person: .init(uid: uid, name: "Robin Example"), from: base)
        })

        XCTAssertGreaterThan(model.pulse.prayerRevision, before)
        XCTAssertGreaterThan(model.pulse.prayerAvailabilityRevision, availabilityBefore)
        XCTAssertNil(model.pulse.ledger.localSaveFailure)
        XCTAssertNotNil(model.pulse.ledger.lastChange)
        model.loadPrayerPresentation(at: instant)
        XCTAssertEqual(model.pulse.prayerPresentation.snapshot?.itemsByUID[flag.uid]?.details?.personUID, uid)
        XCTAssertEqual(model.pulse.prayerSurfacePresentation.snapshot?.people.first?.name, "Robin Example")
        XCTAssertEqual(note.title, "An unrelated unfinished edit")
        let isolated = ModelContext(container)
        let saved = try XCTUnwrap(isolated.fetch(FetchDescriptor<Note>()).first { $0.uid == note.uid })
        XCTAssertEqual(saved.title, "", "A reviewed prayer action must leave the other editor's draft unsaved")
    }

    func testNameOnlySessionConfirmationDoesNotSaveAnotherDraftOrClaimASave() throws {
        let (container, _, model) = try fixture()
        container.mainContext.autosaveEnabled = false
        let note = try sourceNote("Synthetic unfinished note", model: model)
        model.watchLocalSaves()
        note.title = "An unrelated unfinished edit"
        let route = PrayerRoute(personUID: "00000000-0000-4000-8000-000000000001")
        XCTAssertTrue(model.confirmPrayerPerson(route, name: "Robin"))
        XCTAssertEqual(model.prayerRoute?.personName, "Robin")
        XCTAssertNil(model.pulse.ledger.lastChange, "A session-only name did not write a prayer record")
        let isolated = ModelContext(container)
        XCTAssertEqual(try isolated.fetch(FetchDescriptor<Note>()).first?.title, "")
        XCTAssertEqual(note.title, "An unrelated unfinished edit")
    }

}
