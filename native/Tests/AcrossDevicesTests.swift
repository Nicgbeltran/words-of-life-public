import SwiftData
import XCTest

/// Moving between the Mac and the iPad (lane E: ideas 45, 46, 47, 49, 50, 1, 51, 52). Two in-memory
/// stores stand in for two devices, and `sync` copies records between them record by record, as
/// CloudKit does (the last write of a record wins), so what reaches the other device, what's offered
/// there and what's kept when both write can be checked without iCloud. A real two-device check is
/// still needed for timing, assets and the system's own sync (docs/native-plan.md says which).
@MainActor
final class AcrossDevicesTests: XCTestCase {
    var library: Library!
    var folder: URL!

    override func setUp() async throws {
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-across-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func store() throws -> ModelContainer {
        try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// This device's window: its recovery copies in the test's folder, keeping work in the study.
    func model(_ container: ModelContainer) -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-across-\(UUID().uuidString)")!,
                             keepsArchive: false)
        // Not the tabs another test (or an earlier run) saved: a window's tiles are kept in UserDefaults.standard
        // whatever the model's own defaults are, and a saved tab in front changes what these tests read.
        model.tiles = AppModel.startingTiles()
        model.location = .init(book: "Example", chapter: 1)
        model.continuity.folder = folder
        model.continuity.keepsWork = true
        return model
    }

    func anchor(_ verse: Int) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse)
    }

    func page(_ strokes: Int) -> DrawingData {
        DrawingData(height: 700, paper: "lined", strokes: (0..<strokes).map { i in
            .init(tool: "pen", color: "ink", size: 3, points: [[10 + Double(i) * 20, 10, 0.5], [30 + Double(i) * 20, 50, 0.6]])
        })
    }

    func payload(_ e: AppModel.Editing, ink: DrawingData? = nil, replacing: String? = nil) throws -> WorkPayload {
        let data = try ink.map { try DrawingFormat.encode($0) } ?? Data()
        return WorkPayload(editing: e, typed: e.body != e.original, ink: data, inkReplacing: replacing, strokes: ink?.strokes.count ?? 0,
                           hash: Unfinished.fingerprint(editing: e, ink: data))
    }

    /// CloudKit, record by record: what `from` has goes to `to`, a newer copy of a record replacing
    /// the older (notes, revisions and drawings never change once written).
    func sync(_ from: ModelContainer, _ to: ModelContainer) throws {
        let a = from.mainContext, b = to.mainContext
        func have<T: PersistentModel>(_ type: T.Type, _ uid: KeyPath<T, String>) throws -> Set<String> { Set(try b.fetch(FetchDescriptor<T>()).map { $0[keyPath: uid] }) }
        var here = try have(Note.self, \.uid)
        for n in try a.fetch(FetchDescriptor<Note>()) where !here.contains(n.uid) {
            let copy = Note(uid: n.uid, anchor: n.anchor, createdAt: n.createdAt)
            copy.title = n.title; copy.notebookUID = n.notebookUID; copy.highlightUID = n.highlightUID; copy.deletedAt = n.deletedAt
            b.insert(copy)
        }
        // Filing: notebooks, tags, their links (a link taken off stays off) and History.
        here = try have(Notebook.self, \.uid)
        for n in try a.fetch(FetchDescriptor<Notebook>()) where !here.contains(n.uid) { b.insert(Notebook(uid: n.uid, name: n.name)) }
        here = try have(Tag.self, \.uid)
        for t in try a.fetch(FetchDescriptor<Tag>()) where !here.contains(t.uid) { b.insert(Tag(uid: t.uid, name: t.name)) }
        let links = Dictionary(try b.fetch(FetchDescriptor<Filing>()).map { ($0.uid, $0) }, uniquingKeysWith: { x, _ in x })
        for f in try a.fetch(FetchDescriptor<Filing>()) {
            let copy = links[f.uid] ?? { let c = Filing(itemType: f.itemType, itemUID: f.itemUID, tagUID: f.tagUID, assignedAt: f.assignedAt); b.insert(c); return c }()
            copy.removedAt = f.removedAt
        }
        here = try have(HistoryEvent.self, \.uid)
        for e in try a.fetch(FetchDescriptor<HistoryEvent>()) where !here.contains(e.uid) {
            let copy = HistoryEvent(kind: e.kind, itemUID: e.itemUID, detail: e.detail, device: e.device)
            copy.uid = e.uid; copy.at = e.at
            b.insert(copy)
        }
        here = try have(NoteRevision.self, \.uid)
        for r in try a.fetch(FetchDescriptor<NoteRevision>()) where !here.contains(r.uid) {
            b.insert(NoteRevision(uid: r.uid, noteUID: r.noteUID, parentUID: r.parentUID, body: r.body, createdAt: r.createdAt, merges: r.mergedUIDs, device: r.device))
        }
        here = try have(Drawing.self, \.uid)
        for d in try a.fetch(FetchDescriptor<Drawing>()) where !here.contains(d.uid) { b.insert(Drawing(uid: d.uid, data: d.data, createdAt: d.createdAt)) }
        let works = Dictionary(try b.fetch(FetchDescriptor<WorkInProgress>()).map { ($0.uid, $0) }, uniquingKeysWith: { x, _ in x })
        for w in try a.fetch(FetchDescriptor<WorkInProgress>()) {
            if let copy = works[w.uid], copy.updatedAt > w.updatedAt { continue }
            let copy = works[w.uid] ?? { let c = WorkInProgress(uid: w.uid, deviceID: w.deviceID, device: w.device, slot: w.slot); b.insert(c); return c }()
            copy.state = w.state; copy.editingJSON = w.editingJSON; copy.noteUID = w.noteUID; copy.baseRevision = w.baseRevision
            copy.reference = w.reference; copy.excerpt = w.excerpt; copy.typed = w.typed; copy.ink = w.ink; copy.inkReplacing = w.inkReplacing
            copy.markStateData = w.markStateData; copy.markStateVersion = w.markStateVersion
            copy.continuedFromHash = w.continuedFromHash; copy.lineage = w.lineage
            copy.strokes = w.strokes; copy.contentHash = w.contentHash; copy.continuedFrom = w.continuedFrom; copy.continuedFromAt = w.continuedFromAt
            copy.startedAt = w.startedAt; copy.updatedAt = w.updatedAt
        }
        _ = try Questions.importRows(Questions.exportRows(try a.fetch(FetchDescriptor<QuestionFlag>())), context: b)
        let visits = Dictionary(try b.fetch(FetchDescriptor<PassageVisit>()).map { ($0.uid, $0) }, uniquingKeysWith: { x, _ in x })
        for v in try a.fetch(FetchDescriptor<PassageVisit>()) {
            if let copy = visits[v.uid] {
                if copy.visitedAt < v.visitedAt { copy.verse = v.verse; copy.visitedAt = v.visitedAt; copy.visits = v.visits }
            } else {
                b.insert(PassageVisit(deviceID: v.deviceID, device: v.device, book: v.book, chapter: v.chapter, verse: v.verse, at: v.visitedAt))
            }
        }
        try b.save()
    }

    // MARK: Unfinished work (idea 45)

    /// The synced copy waits ten seconds after the first change, then comes at most once a minute,
    /// however much is written: never a write per stroke or keystroke.
    func testWorkIsCopiedOnItsOwnClockNotAtEveryChange() {
        let t0 = Date(timeIntervalSinceReferenceDate: 5000)
        var clock = WorkClock()
        XCTAssertNil(clock.delay(now: t0))
        clock.changed(at: t0)
        XCTAssertEqual(clock.delay(now: t0), 10)
        for i in 1...50 { clock.changed(at: t0 + Double(i) * 0.2) }  // a stroke every fifth of a second
        XCTAssertEqual(clock.delay(now: t0 + 10) ?? -1, 0, accuracy: 0.001, "ten seconds after the first change, whatever came since")
        clock.wrote(startedAt: t0 + 10)
        XCTAssertNil(clock.delay(now: t0 + 10))
        clock.changed(at: t0 + 11)
        XCTAssertEqual(clock.delay(now: t0 + 11) ?? -1, 59, accuracy: 0.001, "the next copy a minute after the last")
        clock.wrote(startedAt: t0 + 70, changedSince: true)
        XCTAssertEqual(clock.delay(now: t0 + 70) ?? -1, 60, accuracy: 0.001, "a change made while copying waits for the next")
    }

    /// Sunday on the iPad: words and handwriting not yet saved reach the Mac, which offers them, and
    /// Continue opens the note as it was there, with the drawing box on its page; the iPad can then
    /// tell it was taken up.
    func testUnfinishedWordsAndInkReachTheOtherDeviceAndContinueThere() throws {
        let ipad = try store(), mac = try store()
        let e = AppModel.Editing(anchor: try anchor(1), body: "Abba! Father!", original: "")
        let ink = page(3)
        let checkpoint = DrawingCheckpoint(editing: e, drawing: ink, savedAt: .now, questions: [], questionsBaseline: [], questionsNeedingComparison: [])
        let complete = try XCTUnwrap(WorkPayload.make(editing: e, checkpoint: checkpoint.encoded()))
        let theirs = try StudyActions(context: ipad.mainContext, device: "iPad").keepWork(complete, uid: "ipad-work", deviceID: "ipad", slot: 0)
        try sync(ipad, mac)
        let model = model(mac)
        let offers = model.workOffers()
        XCTAssertEqual(offers.map(\.uid), ["ipad-work"])
        XCTAssertEqual(AppModel.whose(offers[0]), "on the iPad")
        XCTAssertEqual(offers[0].reference, "Example 1:1")
        XCTAssertTrue(model.takeUp(offers[0]))
        XCTAssertEqual(model.editing?.body, "Abba! Father!")
        XCTAssertEqual(model.drawing?.initial, ink)
        XCTAssertEqual(DrawingCheckpoint.read(in: folder)?.drawing, ink, "this device's recovery copy holds the ink at once")
        let mine = try XCTUnwrap(model.actions.unfinishedWork().first { $0.deviceID == Device.id })
        XCTAssertEqual(mine.continuedFrom, "ipad-work")
        XCTAssertEqual(mine.continuedFromAt, theirs.updatedAt)
        XCTAssertEqual(mine.continuedFromHash, theirs.contentHash)
        XCTAssertFalse(model.dismissedWork.contains(Unfinished.key(theirs)), "modern takeover needs no local suppression")
        XCTAssertFalse(model.message?.contains("keeps its copy") ?? true)
        XCTAssertTrue(model.workOffers().isEmpty, "not offered again once taken up")
        XCTAssertTrue(model.actions.fetch(HistoryEvent.self).contains { $0.kind == "work-continued" && $0.detail.contains("from iPad") })
        // Back on the iPad: its record was taken up as it is.
        try sync(mac, ipad)
        let there = try XCTUnwrap(StudyActions(context: ipad.mainContext).work("ipad-work"))
        XCTAssertNotNil(Unfinished.takenUp(there, among: StudyActions(context: ipad.mainContext).unfinishedWork()))
        // Saved on the Mac: the note has its words and its drawing, and the Mac's record is done.
        XCTAssertTrue(model.finishDrawing(ink))
        let note = try XCTUnwrap(model.actions.fetch(Note.self).first)
        let body = model.actions.body(note)
        XCTAssertTrue(body.hasPrefix("Abba! Father!"))
        XCTAssertEqual(DrawingFormat.references(in: body).count, 1)
        model.inkKept(nil)  // the box closed: its recovery copy let go
        XCTAssertEqual(model.actions.work(mine.uid)?.state, "done")
        XCTAssertEqual(model.actions.work(mine.uid)?.ink, Data(), "done: its words and ink are in the study now")
    }

    /// Round 5/P1: reproduce the parent's predicate, not today's safer reconciler.
    func testLegacyInkContinuationDoesNotReleaseParentRecoveryOrReofferHere() throws {
        let ipad = try store(), mac = try store()
        let e = AppModel.Editing(anchor: try anchor(1), body: "Unfinished typed words", original: ""), ink = page(2)
        let parentActions = StudyActions(context: ipad.mainContext, device: "iPad")
        let source = try parentActions.keepWork(try payload(e, ink: ink), uid: "parent-ink", deviceID: "ipad", slot: 0)
        XCTAssertEqual(source.markStateVersion, 0); XCTAssertNil(source.markStateData)
        let originFolder = folder.appending(path: "parent")
        try FileManager.default.createDirectory(at: originFolder, withIntermediateDirectories: true)
        let correction = MarkLabel.correcting(QuestionMark(rect: CGRect(x: 5, y: 5, width: 200, height: 120)), words: "Only complete corrected mark")
        let original = DrawingCheckpoint(editing: e, drawing: ink, savedAt: Date(timeIntervalSinceReferenceDate: 100),
                                         questions: [correction], questionsBaseline: [], questionsNeedingComparison: [])
        try original.write(in: originFolder)
        XCTAssertEqual(source.contentHash, Unfinished.fingerprint(editing: e, ink: source.ink), "the parent's comparison ignores local marks")
        try sync(ipad, mac)
        let receiver = model(mac)
        defer { receiver.continuity.task?.cancel() }
        let offered = try XCTUnwrap(receiver.workOffers().first { $0.uid == source.uid })
        XCTAssertTrue(receiver.takeUp(offered))
        let receiverUID = try XCTUnwrap(receiver.continuity.workUID)
        let received = try XCTUnwrap(receiver.actions.work(receiverUID))
        XCTAssertNil(received.continuedFrom); XCTAssertNil(received.continuedFromAt); XCTAssertNil(received.continuedFromHash)
        XCTAssertNil(receiver.continuity.continuedFrom); XCTAssertNil(receiver.continuity.continuedFromHash)
        XCTAssertEqual(receiver.drawing?.initial, ink)
        XCTAssertEqual(receiver.message, "Continuing the note you started on the iPad; the iPad keeps its copy until it’s updated.")
        XCTAssertTrue(receiver.workOffers().isEmpty)
        XCTAssertTrue(receiver.dismissedWork.contains(Unfinished.key(offered)))
        // The suppression survives another window/relaunch using this device's same preferences.
        let reopened = AppModel(library: library, context: mac.mainContext, defaults: receiver.defaults, keepsArchive: false)
        XCTAssertFalse(reopened.workOffers().contains { $0.uid == source.uid })
        // Subsequent writes still cannot leak a takeover marker to the parent.
        receiver.editorText = "Written on the receiver"
        receiver.writeWork(atOnce: true)
        XCTAssertNil(received.continuedFrom); XCTAssertNil(received.continuedFromAt); XCTAssertNil(received.continuedFromHash)
        try sync(mac, ipad)
        let parentRecords = parentActions.unfinishedWork()
        let takeover = parentRecords.first { (candidate: WorkInProgress) in
            candidate.uid != source.uid && candidate.continuedFrom == source.uid
                && (candidate.continuedFromAt ?? .distantPast) >= source.updatedAt
        }
        XCTAssertNil(takeover, "this is exactly the old takenUp check, with no hash protection")
        if takeover != nil { // The old reconciler would release its only complete checkpoint here.
            try parentActions.finishWork(source.uid, deviceID: "ipad")
            DrawingCheckpoint.clear(in: originFolder)
        }
        XCTAssertEqual(source.state, "open")
        XCTAssertEqual(DrawingCheckpoint.read(in: originFolder), original)
        // Only the version continued here is hidden; genuinely newer legacy work is offered.
        offered.updatedAt = offered.updatedAt.addingTimeInterval(2)
        XCTAssertTrue(receiver.workOffers().contains { $0.uid == source.uid })
    }

    func testLegacyTypedOnlyContinuationStillPublishesTakeover() throws {
        let container = try store(), receiver = model(container)
        defer { receiver.continuity.task?.cancel() }
        let e = AppModel.Editing(anchor: try anchor(1), body: "Typed only", original: "")
        let source = try receiver.actions.keepWork(try payload(e), uid: "legacy-words", deviceID: "ipad", slot: 0)
        XCTAssertFalse(source.hasInk); XCTAssertFalse(source.requiresMarkState)
        XCTAssertTrue(receiver.takeUp(source))
        let received = try XCTUnwrap(receiver.actions.work(try XCTUnwrap(receiver.continuity.workUID)))
        XCTAssertEqual(received.continuedFrom, source.uid)
        XCTAssertEqual(received.continuedFromAt, source.updatedAt)
        XCTAssertEqual(received.continuedFromHash, source.contentHash)
        XCTAssertFalse(receiver.dismissedWork.contains(Unfinished.key(source)))
        XCTAssertNotNil(Unfinished.takenUp(source, among: receiver.actions.unfinishedWork()))
    }

    /// A version continued here stays taken up however many others are put aside after it (lane
    /// ni-fixes, W1-35): Not now and a legacy Continue's marker shared one list cut at 50, so the
    /// 50th Not now after a Continue pushed it out and the draft already continued was offered again.
    func testAContinuedDraftIsNotOfferedAgainAfterFiftyNotNows() throws {
        let container = try store(), receiver = model(container)
        defer { receiver.continuity.task?.cancel() }
        let e = AppModel.Editing(anchor: try anchor(1), body: "Unfinished typed words", original: "")
        let source = try receiver.actions.keepWork(try payload(e, ink: page(2)), uid: "legacy-ink", deviceID: "ipad", slot: 0)
        XCTAssertTrue(receiver.takeUp(source))
        XCTAssertFalse(receiver.workOffers().contains { $0.uid == source.uid }, "continued: not offered")
        for i in 0..<50 {
            let other = AppModel.Editing(anchor: try anchor(2), body: "Other words \(i)", original: "")
            receiver.setAside(try receiver.actions.keepWork(try payload(other), uid: "other-\(i)", deviceID: "ipad", slot: 1 + i))
        }
        XCTAssertFalse(receiver.workOffers().contains { $0.uid == source.uid }, "still continued after 50 Not nows")
        XCTAssertTrue(receiver.dismissedWork.contains(Unfinished.key(source)))
        XCTAssertFalse(receiver.workOffers().contains { $0.uid.hasPrefix("other-") }, "and the 50 put aside stay put aside")
    }

    /// The list of versions put aside moves to its uncapped key once, through the window's own
    /// defaults (never .standard, or a scratch run would move his real preferences): every entry is
    /// copied, the new key written before the old one goes, again changes nothing, and at launch an
    /// entry whose draft (as it now is) isn't here any more is let go, so the list never outgrows the drafts.
    func testPutAsideVersionsMoveToTheUncappedListOnceAndKeepOnlyDraftsStillHere() throws {
        let container = try store()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "wol-consumed-\(UUID().uuidString)"))
        let e = AppModel.Editing(anchor: try anchor(1), body: "Words kept", original: "")
        let here = try StudyActions(context: container.mainContext, device: "iPad").keepWork(try payload(e), uid: "still-here", deviceID: "ipad", slot: 0)
        let older = [Unfinished.key(here), "gone@100", "still-here@1"] + (0..<47).map { "other-\($0)@\($0)" }
        defaults.set(older, forKey: "dismissedWork")
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.continuity.folder = folder
        defer { model.continuity.task?.cancel() }
        XCTAssertFalse(model.workOffers().contains { $0.uid == here.uid }, "a migrated entry still hides its version")
        XCTAssertEqual(Set(defaults.stringArray(forKey: "consumedWork") ?? []), Set(older), "every entry copied")
        XCTAssertNil(defaults.object(forKey: "dismissedWork"), "the old list goes once the new one is written")
        _ = model.workOffers()
        XCTAssertEqual(Set(defaults.stringArray(forKey: "consumedWork") ?? []), Set(older), "again: the same")
        // At launch: only entries naming a draft here as it is now are kept.
        model.startKeepingWork()
        XCTAssertEqual(defaults.stringArray(forKey: "consumedWork"), [Unfinished.key(here)])
        XCTAssertFalse(model.workOffers().contains { $0.uid == here.uid })
    }

    /// wol-1014-legacy-continue-two-notes: a brand-new note continued from an older version's
    /// unsaved drawing (which keeps its copy there) and saved on both devices is one note in two
    /// versions, whichever saves first. Before, each save made a note of its own.
    func testNewNoteContinuedFromAnOlderDeviceIsSavedAsOneNote() throws {
        for iPadSavesFirst in [true, false] {
            let ipad = try store(), mac = try store()
            var e = AppModel.Editing(anchor: try anchor(1), body: "Started on the iPad", original: "")
            e.workLineage = nil  // an older version's editor has no identity
            let ipadActions = StudyActions(context: ipad.mainContext, device: "iPad")
            let source = try ipadActions.keepWork(try payload(e, ink: page(2)), uid: "older-ipad", deviceID: "ipad", slot: 0)
            XCTAssertNil(source.lineage)
            try sync(ipad, mac)
            let receiver = model(mac)
            defer { receiver.continuity.task?.cancel() }
            XCTAssertTrue(receiver.takeUp(try XCTUnwrap(receiver.workOffers().first { $0.uid == source.uid })))
            XCTAssertNil(receiver.actions.work(try XCTUnwrap(receiver.continuity.workUID))?.continuedFrom, "still no takeover for an older sender")
            XCTAssertEqual(receiver.editing?.workLineage, source.uid, "the older record's uid stands for the work")
            XCTAssertEqual(receiver.actions.work(try XCTUnwrap(receiver.continuity.workUID))?.lineage, source.uid)
            receiver.editorText = "Written on the Mac"
            if iPadSavesFirst {
                // The older iPad saves with its drawing box open: its record names the note (noteSavedForDrawing).
                let theirs = try ipadActions.newNote(e.anchor, body: "Saved on the iPad")
                source.noteUID = theirs.uid
                try ipad.mainContext.save()
                try sync(ipad, mac)
                receiver.save()
                XCTAssertEqual(receiver.actions.fetch(Note.self).map(\.uid), [theirs.uid], "one note, not two")
                XCTAssertEqual(Set(receiver.actions.heads(of: theirs.uid).map(\.body)), ["Saved on the iPad", "Written on the Mac"])
                XCTAssertEqual(receiver.editing?.noteUID, theirs.uid)
            } else {
                receiver.save()
                let ours = try XCTUnwrap(receiver.editing?.noteUID)
                try sync(mac, ipad)
                // The iPad, updated, reopens its own unsaved copy: its window takes the work's
                // identity from its record (startKeepingWork), then saves.
                let sender = model(ipad)
                defer { sender.continuity.task?.cancel() }
                var mine = e
                mine.workLineage = source.uid
                sender.editing = mine
                sender.save()
                XCTAssertEqual(sender.actions.fetch(Note.self).map(\.uid), [ours], "one note, not two")
                XCTAssertEqual(Set(sender.actions.heads(of: ours).map(\.body)), ["Written on the Mac", "Started on the iPad"])
            }
        }
    }

    /// Words written on after a takeover are kept on both devices (reconcileWork); a new note saved
    /// on both is still one note, though the first save left no drawing to name it by.
    func testNewNoteWrittenOnBothDevicesAfterContinuingIsOneNote() throws {
        let ipad = try store(), mac = try store()
        let e = AppModel.Editing(anchor: try anchor(2), body: "Grace", original: "")
        let source = try StudyActions(context: ipad.mainContext, device: "iPad").keepWork(try payload(e), uid: "ipad-words", deviceID: "ipad", slot: 0)
        XCTAssertEqual(source.lineage, e.workLineage)
        try sync(ipad, mac)
        let receiver = model(mac)
        defer { receiver.continuity.task?.cancel() }
        XCTAssertTrue(receiver.takeUp(try XCTUnwrap(receiver.workOffers().first)))
        XCTAssertEqual(receiver.editing?.workLineage, e.workLineage)
        receiver.editorText = "Grace, finished on the Mac"
        let work = try XCTUnwrap(receiver.continuity.workUID)
        receiver.save()
        let ours = try XCTUnwrap(receiver.editing?.noteUID)
        XCTAssertEqual(receiver.actions.work(work)?.state, "done")
        XCTAssertEqual(receiver.actions.work(work)?.noteUID, ours, "the record names the note it was saved as")
        try sync(mac, ipad)
        // The iPad wrote on meanwhile, so it kept its copy; now it saves.
        let sender = model(ipad)
        defer { sender.continuity.task?.cancel() }
        var theirs = e
        theirs.body = "Grace, written on on the iPad"
        sender.editing = theirs
        sender.save()
        XCTAssertEqual(sender.actions.fetch(Note.self).map(\.uid), [ours])
        XCTAssertEqual(Set(sender.actions.heads(of: ours).map(\.body)), ["Grace, finished on the Mac", "Grace, written on on the iPad"])
        // Saving words the same as a version there makes no new one; a new note elsewhere is its own.
        let other = model(ipad)
        defer { other.continuity.task?.cancel() }
        var same = e
        same.body = "Grace, finished on the Mac"
        other.editing = same
        other.save()
        XCTAssertEqual(sender.actions.revisions(of: ours).count, 2)
        XCTAssertTrue(other.newNote(on: try anchor(2)))
        other.editorText = "A second note on the same words"
        other.save()
        XCTAssertEqual(other.actions.fetch(Note.self).count, 2, "a new editor is new work")
    }

    /// review-1015 (Words of Life baa9e59): a new note saved on both devices from the same work is
    /// one note, and the second save keeps what was chosen for it too. Its notebook and tags join
    /// the note, and its title or notebook fills one the first device never chose, but never writes
    /// over the first device's, nor brings back a title, filing or tag taken off there. Before, the
    /// second save dropped its notebook and tags and wrote its title over the first device's.
    func testANewNoteJoinedOnTheSecondDeviceKeepsItsFilingButNotOverTheFirsts() throws {
        enum First { case titledAndFiled, bare, takenOff }
        for first in [First.titledAndFiled, .bare, .takenOff] {
            let ipad = try store(), mac = try store()
            let e = AppModel.Editing(anchor: try anchor(4), body: "Grace", original: "")
            _ = try StudyActions(context: ipad.mainContext, device: "iPad").keepWork(try payload(e), uid: "ipad-grace", deviceID: "ipad", slot: 0)
            try sync(ipad, mac)
            let receiver = model(mac)
            defer { receiver.continuity.task?.cancel() }
            XCTAssertTrue(receiver.takeUp(try XCTUnwrap(receiver.workOffers().first)))
            let macBook = try receiver.actions.notebook(named: "Mac notebook")
            receiver.editorText = "Grace, saved on the Mac"
            if first != .bare {
                receiver.editing?.title = "The Mac's title"
                receiver.setNotebook(macBook.uid)
            }
            receiver.addTag("hope")
            receiver.addTag("taken off")
            receiver.save()
            let ours = try XCTUnwrap(receiver.editing?.noteUID)
            XCTAssertEqual(receiver.actions.tags(of: ours).map(\.name), ["hope", "taken off"])
            receiver.removeTag("taken off")
            if first == .takenOff {
                receiver.setNotebook(nil)
                receiver.editing?.title = ""
                receiver.save()
                XCTAssertEqual(receiver.actions.note(ours)?.title, "")
                XCTAssertNil(receiver.actions.note(ours)?.notebookUID)
            }
            try sync(mac, ipad)

            // The iPad wrote on meanwhile, and chose a title, a notebook and tags of its own.
            let sender = model(ipad)
            defer { sender.continuity.task?.cancel() }
            let ipadBook = try sender.actions.notebook(named: "iPad notebook")
            var theirs = e
            theirs.body = "Grace, written on on the iPad"
            theirs.title = "The iPad's title"
            theirs.notebookUID = ipadBook.uid
            theirs.tags = ["taken off", "faith"]
            sender.editing = theirs
            sender.save()
            XCTAssertEqual(sender.actions.fetch(Note.self).map(\.uid), [ours], "one note, not two")
            XCTAssertEqual(Set(sender.actions.heads(of: ours).map(\.body)), ["Grace, saved on the Mac", "Grace, written on on the iPad"])
            let note = try XCTUnwrap(sender.actions.note(ours))
            switch first {
            case .titledAndFiled:
                XCTAssertEqual(note.title, "The Mac's title", "the first device's title isn't written over")
                XCTAssertEqual(note.notebookUID, macBook.uid)
                XCTAssertEqual(sender.message, "Note saved as a second version of the note saved on another device. It keeps its title, “The Mac's title”.")
            case .bare:
                XCTAssertEqual(note.title, "The iPad's title", "a title never chosen there is taken from here")
                XCTAssertEqual(note.notebookUID, ipadBook.uid, "and so is a notebook")
                XCTAssertEqual(sender.message, "Note saved")
            case .takenOff:
                XCTAssertEqual(note.title, "", "a title taken off there stays off")
                XCTAssertNil(note.notebookUID, "a note taken out of its notebook there stays out")
                XCTAssertEqual(sender.message, "Note saved as a second version of the note saved on another device. Its title was taken off there, so “The iPad's title” wasn't added.")
            }
            XCTAssertEqual(sender.actions.tags(of: ours).map(\.name), ["faith", "hope"], "its tags join, a tag taken off there stays off")
            XCTAssertEqual(sender.editing?.noteUID, ours)
            XCTAssertEqual(sender.editing?.title, note.title)
            XCTAssertFalse(sender.editing?.isUnsaved ?? true)
        }
    }

    /// A tag that can't be kept stops a joined save before its words are saved, as it stops a new note's.
    func testAJoinedSaveWithATagThatCannotBeKeptSavesNothing() throws {
        let ipad = try store(), mac = try store()
        let e = AppModel.Editing(anchor: try anchor(4), body: "Grace", original: "")
        _ = try StudyActions(context: ipad.mainContext, device: "iPad").keepWork(try payload(e), uid: "ipad-grace", deviceID: "ipad", slot: 0)
        try sync(ipad, mac)
        let receiver = model(mac)
        defer { receiver.continuity.task?.cancel() }
        XCTAssertTrue(receiver.takeUp(try XCTUnwrap(receiver.workOffers().first)))
        receiver.editorText = "Grace, saved on the Mac"
        receiver.save()
        let ours = try XCTUnwrap(receiver.editing?.noteUID)
        try sync(mac, ipad)
        let sender = model(ipad)
        defer { sender.continuity.task?.cancel() }
        var theirs = e
        theirs.body = "Grace, written on on the iPad"
        theirs.tags = [String(repeating: "x", count: 41)]
        sender.editing = theirs
        sender.save()
        XCTAssertEqual(sender.actions.revisions(of: ours).count, 1, "no version saved")
        XCTAssertNil(sender.editing?.noteUID, "still the unsaved new note, to fix and save again")
    }

    /// An older version's unsaved note, reopened here after the update: the window takes its
    /// record's uid as the work's identity, as a device that took the work up did.
    func testReopenedOlderWorkTakesItsRecordAsItsIdentity() throws {
        let container = try store(), model = model(container)
        defer { model.continuity.task?.cancel(); OpenWindows.models[model.slot] = nil; DrawingCheckpoint.observers[model.slot] = nil }
        var e = AppModel.Editing(anchor: try anchor(1), body: "Kept by 0.72", original: "")
        e.workLineage = nil
        let record = try model.actions.keepWork(try payload(e), uid: "older-here", deviceID: Device.id, slot: model.slot)
        model.continuity.keepsWork = false
        model.editing = e
        model.startKeepingWork()
        XCTAssertEqual(model.continuity.workUID, record.uid)
        XCTAssertEqual(model.editing?.workLineage, record.uid)
    }

    /// Round 4/P1: unsaved marks are part of the continued page, not saved flag rows yet.
    func testUnfinishedPageMarksAndCorrectedWordsContinueAndStayProtected() throws {
        let origin = try store(), destination = try store(), writer = model(origin)
        let originFolder = folder.appending(path: "origin")
        try FileManager.default.createDirectory(at: originFolder, withIntermediateDirectories: true)
        writer.continuity.folder = originFolder
        defer { writer.continuity.task?.cancel() }
        XCTAssertTrue(writer.newNote(on: try anchor(1)))
        let ink = page(2), controller = DrawingController()
        writer.drawing = AppModel.DrawingRequest(initial: ink)
        writer.activeDrawing = controller
        writer.prepareMarkReading(controller, replacing: nil)
        controller.addQuestion(QuestionMark(rect: CGRect(x: 5, y: 5, width: 200, height: 120), purpose: .prayer))
        controller.labelMark(controller.questions[0].id, "Machine reading")
        XCTAssertTrue(controller.correctMark(controller.questions[0], words: "Confirmed prayer words", source: nil).accepted)
        let marks = controller.questions
        XCTAssertTrue(writer.actions.fetch(QuestionFlag.self).isEmpty, "the new mark has not been saved into the study")
        let checkpoint = DrawingCheckpoint(editing: try XCTUnwrap(writer.editing), replacing: nil, drawing: ink,
                                           savedAt: Date(timeIntervalSinceReferenceDate: 100), questions: marks,
                                           questionsBaseline: controller.questionsBaseline, questionsNeedingComparison: [])
        let bytes = try checkpoint.encoded()
        try DrawingCheckpoint.write(bytes, in: originFolder)
        writer.inkKept(bytes); writer.writeWork(atOnce: true)
        let source = try XCTUnwrap(writer.actions.work(try XCTUnwrap(writer.continuity.workUID)))
        XCTAssertEqual(source.markState?.questions, marks)
        XCTAssertEqual(source.markState?.baseline, [])
        try sync(origin, destination)
        let receiver = model(destination)
        defer { receiver.continuity.task?.cancel() }
        XCTAssertTrue(receiver.takeUp(try XCTUnwrap(receiver.actions.work(source.uid))))
        XCTAssertEqual(receiver.drawing?.questions, marks)
        XCTAssertEqual(receiver.drawing?.questionsBaseline, [])
        XCTAssertEqual(receiver.drawing?.questionsNeedingComparison, [])
        let rebuilt = try XCTUnwrap(DrawingCheckpoint.read(in: folder))
        XCTAssertEqual(rebuilt.questions, marks)
        XCTAssertEqual(rebuilt.questionsBaseline, [])
        XCTAssertEqual(rebuilt.questionsNeedingComparison, [])
        let continued = try XCTUnwrap(receiver.actions.work(try XCTUnwrap(receiver.continuity.workUID)))
        XCTAssertEqual(continued.markStateData, source.markStateData)
        XCTAssertEqual(continued.contentHash, source.contentHash)
        XCTAssertEqual(continued.continuedFromHash, source.contentHash)
        let canvas = DrawingController()
        receiver.activeDrawing = canvas
        receiver.restoreMarkReading(canvas, request: try XCTUnwrap(receiver.drawing))
        XCTAssertEqual(canvas.questions, marks)
        XCTAssertFalse(MarkLabel.canRead(label: canvas.questions[0].label, origin: canvas.questions[0].labelOrigin))
        XCTAssertTrue(receiver.finishDrawing(ink))
        let saved = try XCTUnwrap(receiver.actions.questionFlag(marks[0].id))
        XCTAssertEqual(saved.wordLabel, "Confirmed prayer words"); XCTAssertEqual(saved.wordOrigin, "user")
        XCTAssertEqual(saved.rawLabel, "Machine reading")
        XCTAssertEqual(saved.wordRevision, marks[0].labelRevision)
        XCTAssertFalse(try receiver.actions.recordReading(.init(raw: "Later OCR", text: "Later OCR"), for: saved.uid))
        receiver.inkKept(nil) // the successful sheet close releases its recovery copy
        XCTAssertEqual(continued.state, "done")
        XCTAssertNil(continued.markStateData)
        XCTAssertEqual(continued.continuedFromHash, source.contentHash, "a completed continuation retains its acknowledgement")
        try sync(destination, origin)
        writer.reconcileWork()
        XCTAssertNil(writer.drawing); XCTAssertNil(writer.editing)
        XCTAssertNil(DrawingCheckpoint.read(in: originFolder), "safe to release only after complete continuation")
    }

    func testContinuedPageRetainsWordsBaselineAndComparisonRequirements() throws {
        let origin = try store(), destination = try store(), writer = model(origin)
        let ink = page(2), savedDrawing = try writer.actions.saveDrawing(ink)
        let note = try writer.actions.newNote(try anchor(1), body: DrawingFormat.reference(savedDrawing.uid))
        let flag = try writer.actions.flagQuestion(on: note, drawing: savedDrawing.uid, region: CGRect(x: 5, y: 5, width: 200, height: 120))
        XCTAssertTrue(try writer.actions.recordReading(.init(raw: "Original reading", text: "Original reading"), for: flag.uid))
        writer.open(note)
        let baseline = MarkLabel.mark(flag), pending = MarkLabel.correcting(baseline, words: "Recovered pending words")
        let copy = DrawingCheckpoint(editing: try XCTUnwrap(writer.editing), replacing: savedDrawing.uid, drawing: ink,
                                     savedAt: Date(timeIntervalSinceReferenceDate: 100), questions: [pending],
                                     questionsBaseline: [baseline], questionsNeedingComparison: [flag.uid])
        let payload = try XCTUnwrap(WorkPayload.make(editing: writer.editing, checkpoint: copy.encoded()))
        let source = try writer.actions.keepWork(payload, uid: "marked-source", deviceID: "ipad", slot: 0)
        try sync(origin, destination)
        let receiver = model(destination)
        defer { writer.continuity.task?.cancel(); receiver.continuity.task?.cancel() }
        XCTAssertTrue(receiver.takeUp(try XCTUnwrap(receiver.actions.work(source.uid))))
        let request = try XCTUnwrap(receiver.drawing), checkpoint = try XCTUnwrap(DrawingCheckpoint.read(in: folder))
        XCTAssertEqual(request.questionsBaseline, [baseline]); XCTAssertEqual(checkpoint.questionsBaseline, [baseline])
        XCTAssertEqual(request.questionsNeedingComparison, [flag.uid]); XCTAssertEqual(checkpoint.questionsNeedingComparison, [flag.uid])
        let canvas = DrawingController(); receiver.activeDrawing = canvas
        receiver.restoreMarkReading(canvas, request: request)
        XCTAssertEqual(canvas.questions[0], pending)
        XCTAssertEqual(canvas.questionsNeedingComparison, [flag.uid])
        let localFlag = try XCTUnwrap(receiver.actions.questionFlag(flag.uid))
        try receiver.actions.label(localFlag, "Newer saved correction")
        let count = receiver.actions.fetch(Drawing.self).count
        XCTAssertFalse(receiver.keepDrawing(ink)); XCTAssertFalse(receiver.finishDrawing(ink))
        XCTAssertEqual(receiver.actions.fetch(Drawing.self).count, count)
        XCTAssertEqual(localFlag.wordLabel, "Newer saved correction")
        XCTAssertEqual(canvas.questions[0].label, pending.label)
        XCTAssertEqual(DrawingCheckpoint.read(in: folder), checkpoint)
    }

    func testWorkFingerprintIncludesMarksProvenanceBaselineAndComparison() throws {
        let e = AppModel.Editing(anchor: try anchor(1), body: "", original: "")
        var mark = QuestionMark(rect: CGRect(x: 5, y: 5, width: 200, height: 120), label: "Read words")
        mark.labelOrigin = "recognized"; mark.labelRevision = "machine"; mark.rawLabel = "Raw words"
        let copy = DrawingCheckpoint(editing: e, replacing: "old-drawing", drawing: page(2), savedAt: .now,
                                     questions: [mark], questionsBaseline: [mark], questionsNeedingComparison: [])
        let original = try XCTUnwrap(WorkPayload.make(editing: e, checkpoint: copy.encoded()))
        let edits: [(inout QuestionMark) -> Void] = [
            { (m: inout QuestionMark) in m.label = "Corrected words" },
            { (m: inout QuestionMark) in m.labelOrigin = "user" },
            { (m: inout QuestionMark) in m.labelRevision = "confirmation" },
            { (m: inout QuestionMark) in m.rawLabel = "Other raw words" },
            { (m: inout QuestionMark) in m.labelSuggestion = "Suggestion" },
            { (m: inout QuestionMark) in m.readingVersion = 99 },
            { (m: inout QuestionMark) in m.purpose = .action },
            { (m: inout QuestionMark) in m.x += 20 },
            { (m: inout QuestionMark) in m.outline = [5, 5, 50, 5, 50, 50] }
        ]
        for edit in edits {
            var changed = copy, words = mark
            edit(&words); changed.questions = [words]
            let other = try XCTUnwrap(WorkPayload.make(editing: e, checkpoint: changed.encoded()))
            XCTAssertEqual(other.ink, original.ink)
            XCTAssertNotEqual(other.hash, original.hash)
        }
        var changed = copy
        changed.questionsBaseline = []
        XCTAssertNotEqual(try XCTUnwrap(WorkPayload.make(editing: e, checkpoint: changed.encoded())).hash, original.hash)
        changed = copy; changed.questionsNeedingComparison = [mark.id]
        XCTAssertNotEqual(try XCTUnwrap(WorkPayload.make(editing: e, checkpoint: changed.encoded())).hash, original.hash)
        changed = copy; changed.replacing = "another-drawing"
        XCTAssertNotEqual(try XCTUnwrap(WorkPayload.make(editing: e, checkpoint: changed.encoded())).hash, original.hash)
        changed = copy; changed.savedAt = .distantPast
        XCTAssertEqual(try XCTUnwrap(WorkPayload.make(editing: e, checkpoint: changed.encoded())).hash, original.hash, "checkpoint time alone changes no content")
        XCTAssertNotEqual(original.hash, Unfinished.fingerprint(editing: e, ink: original.ink))
    }

    func testOldWorkContinuesButMissingOrCorruptMarkAssetsWait() throws {
        let legacyStore = try store(), receiver = model(legacyStore)
        defer { receiver.continuity.task?.cancel() }
        let e = AppModel.Editing(anchor: try anchor(1), body: "", original: ""), ink = page(2)
        let old = try receiver.actions.keepWork(try payload(e, ink: ink), uid: "legacy", deviceID: "ipad", slot: 0)
        XCTAssertEqual(old.markStateVersion, 0); XCTAssertNil(old.markStateData)
        XCTAssertTrue(receiver.takeUp(old))
        XCTAssertEqual(receiver.drawing?.initial, ink)
        XCTAssertNil(receiver.drawing?.questions)
        for bytes in [nil, Data("invalid".utf8), try DrawingMarkState(DrawingCheckpoint(editing: e, drawing: ink, savedAt: .now, questions: []))?.encoded()] as [Data?] {
            let container = try store(), target = model(container)
            defer { target.continuity.task?.cancel() }
            let record = try target.actions.keepWork(try payload(e, ink: ink), uid: "arriving", deviceID: "ipad", slot: 0)
            record.markStateVersion = 1; record.markStateData = bytes // absent/corrupt asset, or a mixed hash/asset revision
            XCTAssertFalse(target.takeUp(record))
            XCTAssertNil(target.drawing); XCTAssertNil(target.editing)
            XCTAssertFalse(target.actions.unfinishedWork().contains { $0.continuedFrom == record.uid })
        }
    }

    /// Neither a legacy source record nor an older consumer can discard the only complete copy.
    func testOriginReconciliationKeepsMarksWhenSourceOrConsumerIsIncomplete() throws {
        for kind in ["legacy-source", "missing-source-asset", "legacy-consumer", "newer-local-words"] {
            let container = try store(), writer = model(container)
            let localFolder = folder.appending(path: kind)
            try FileManager.default.createDirectory(at: localFolder, withIntermediateDirectories: true)
            writer.continuity.folder = localFolder
            defer { writer.continuity.task?.cancel() }
            XCTAssertTrue(writer.newNote(on: try anchor(1)))
            let ink = page(2), mark = MarkLabel.correcting(QuestionMark(rect: CGRect(x: 5, y: 5, width: 200, height: 120)), words: "Only complete correction")
            writer.drawing = AppModel.DrawingRequest(initial: ink)
            var copy = DrawingCheckpoint(editing: try XCTUnwrap(writer.editing), drawing: ink, savedAt: Date(timeIntervalSinceReferenceDate: 100),
                                         questions: [mark], questionsBaseline: [], questionsNeedingComparison: [])
            var bytes = try copy.encoded()
            try DrawingCheckpoint.write(bytes, in: localFolder)
            writer.inkKept(bytes); writer.writeWork(atOnce: true)
            let mine = try XCTUnwrap(writer.actions.work(try XCTUnwrap(writer.continuity.workUID)))
            let taker = WorkInProgress(uid: "taken-\(kind)", deviceID: "ipad", device: "iPad", slot: 0)
            taker.continuedFrom = mine.uid; taker.continuedFromAt = mine.updatedAt
            container.mainContext.insert(taker)
            if kind == "legacy-source" {
                mine.markStateData = nil; mine.markStateVersion = 0
                mine.contentHash = Unfinished.fingerprint(editing: try XCTUnwrap(writer.editing), ink: mine.ink)
            } else if kind == "missing-source-asset" {
                mine.markStateData = nil // inline version/hash arrived, but the metadata asset did not
                taker.continuedFromHash = mine.contentHash
            } else if kind == "newer-local-words" {
                taker.continuedFromHash = mine.contentHash
                copy.questions = [MarkLabel.correcting(mark, words: "Newer local correction")]
                bytes = try copy.encoded(); try DrawingCheckpoint.write(bytes, in: localFolder)
                writer.inkKept(bytes)
            }
            let requestID = writer.drawing?.id
            writer.reconcileWork()
            XCTAssertEqual(writer.drawing?.id, requestID)
            XCTAssertNotNil(writer.editing)
            XCTAssertEqual(mine.state, "open")
            XCTAssertEqual(try Data(contentsOf: DrawingCheckpoint.url(in: localFolder)), bytes)
        }
    }

    /// Writing on in one place after the other took it up: kept on both, never closed under the
    /// writer. Nothing newer here: let go here, with a word.
    func testTakenUpWorkClosesHereOnlyWhenNothingIsNewerHere() throws {
        for writesOn in [false, true] {
            let container = try store()
            let model = model(container)
            XCTAssertTrue(model.newNote(on: try anchor(2)))
            model.editorText = "Grace upon grace"
            model.writeWork(atOnce: true)
            let mine = try XCTUnwrap(model.actions.unfinishedWork().first)
            XCTAssertEqual(mine.state, "open")
            // The iPad takes it up (its record, synced here).
            let taker = WorkInProgress(uid: "ipad-took", deviceID: "ipad", device: "iPad", slot: 0)
            taker.state = "open"; taker.continuedFrom = mine.uid; taker.continuedFromAt = mine.updatedAt
            container.mainContext.insert(taker)
            if writesOn { model.editorText = "Grace upon grace, and more written here" }
            model.reconcileWork()
            if writesOn {
                XCTAssertEqual(model.editing?.body, "Grace upon grace, and more written here", "newer words here are kept")
                XCTAssertEqual(model.actions.work(mine.uid)?.state, "open")
            } else {
                XCTAssertNil(model.editing, "the same words went on on the iPad: closed here")
                XCTAssertEqual(model.actions.work(mine.uid)?.state, "done")
                XCTAssertEqual(model.message, "You went on with “Example 1:2” on the iPad, so it’s closed here")
            }
        }
    }

    /// The same note written on two devices before either saved: two records, both offered, and
    /// each saved from its own base revision, so the note keeps both versions (as an edit on two
    /// devices always has) rather than one overwriting the other.
    func testTwoDevicesWritingOneNoteKeepBothVersions() throws {
        let ipad = try store(), mac = try store()
        let note = try StudyActions(context: mac.mainContext).newNote(try anchor(4), body: "First thoughts")
        let r1 = try XCTUnwrap(StudyActions(context: mac.mainContext).current(note))
        try sync(mac, ipad)
        // The iPad writes from r1 and doesn't save; the Mac saves its own edit from r1 meanwhile.
        var e = AppModel.Editing(noteUID: note.uid, anchor: note.anchor, baseUID: r1.uid, body: "First thoughts — written on the iPad", original: r1.body)
        try StudyActions(context: ipad.mainContext, device: "iPad").keepWork(try payload(e), uid: "ipad-edit", deviceID: "ipad", slot: 0)
        e.body = "First thoughts — and a third device"
        try StudyActions(context: ipad.mainContext, device: "iPhone").keepWork(try payload(e), uid: "iphone-edit", deviceID: "iphone", slot: 0)
        let macNote = try XCTUnwrap(StudyActions(context: mac.mainContext).note(note.uid))
        try StudyActions(context: mac.mainContext).edit(macNote, from: r1, body: "First thoughts — edited on the Mac")
        try sync(ipad, mac)
        let model = model(mac)
        XCTAssertEqual(Set(model.workOffers().map(\.uid)), ["ipad-edit", "iphone-edit"], "both kept, both offered")
        let ipadWork = try XCTUnwrap(model.workOffers().first { $0.uid == "ipad-edit" })
        XCTAssertTrue(model.takeUp(ipadWork))
        XCTAssertEqual(model.editing?.baseUID, r1.uid, "written from r1, and still from r1")
        XCTAssertEqual(model.editing?.otherHeads, [], "it never claims to have seen the Mac's edit")
        model.save()
        let heads = model.actions.heads(of: note.uid)
        XCTAssertEqual(Set(heads.map(\.body)), ["First thoughts — edited on the Mac", "First thoughts — written on the iPad"])
    }

    func testEachDeviceWritesOnlyItsOwnRecord() throws {
        let container = try store()
        let e = AppModel.Editing(anchor: try anchor(1), body: "x", original: "")
        try StudyActions(context: container.mainContext).keepWork(try payload(e), uid: "w", deviceID: "ipad", slot: 0)
        XCTAssertThrowsError(try StudyActions(context: container.mainContext).keepWork(try payload(e), uid: "w", deviceID: "mac", slot: 0))
        try StudyActions(context: container.mainContext).finishWork("w", deviceID: "mac")
        XCTAssertEqual(StudyActions(context: container.mainContext).work("w")?.state, "open", "another device's record is never finished here")
    }

    /// Done keeps the record (so a device that was off can still tell it was taken up) without its
    /// words; only this device's own old ones are ever removed.
    func testDoneWorkIsClearedAndKeptAndOnlyOwnOldOnesGo() throws {
        let container = try store()
        let actions = StudyActions(context: container.mainContext)
        let e = AppModel.Editing(anchor: try anchor(1), body: "x", original: "")
        let old = Date().addingTimeInterval(-200 * 86_400)
        try actions.keepWork(try payload(e, ink: page(1)), uid: "mine", deviceID: "mac", slot: 0, at: old)
        try actions.keepWork(try payload(e), uid: "theirs", deviceID: "ipad", slot: 0, at: old)
        try actions.finishWork("mine", deviceID: "mac", at: old)
        try actions.finishWork("theirs", deviceID: "ipad", at: old)
        let done = try XCTUnwrap(actions.work("mine"))
        XCTAssertEqual([done.state, done.editingJSON], ["done", ""])
        XCTAssertTrue(done.ink.isEmpty)
        actions.pruneWork(deviceID: "mac")
        XCTAssertNil(actions.work("mine"))
        XCTAssertNotNil(actions.work("theirs"))
    }

    func testNotNowHidesThatVersionUntilItChanges() throws {
        let container = try store()
        let model = model(container)
        let e = AppModel.Editing(anchor: try anchor(1), body: "x", original: "")
        let record = try StudyActions(context: container.mainContext).keepWork(try payload(e), uid: "w", deviceID: "ipad", slot: 0,
                                                                              at: Date().addingTimeInterval(-60))
        model.setAside(record)
        XCTAssertTrue(model.workOffers().isEmpty)
        var later = e
        later.body = "x, and more"
        try StudyActions(context: container.mainContext).keepWork(try payload(later), uid: "w", deviceID: "ipad", slot: 0)
        XCTAssertEqual(model.workOffers().map(\.uid), ["w"], "written on since: offered again")
    }

    /// This device's own work left open with nothing reopened here (its recovery copy didn't come
    /// back) is offered too: never lost.
    func testOwnWorkLeftOpenWithNothingInHandIsOffered() throws {
        let container = try store()
        let model = model(container)
        let e = AppModel.Editing(anchor: try anchor(1), body: "x", original: "")
        try StudyActions(context: container.mainContext).keepWork(try payload(e), uid: "w", deviceID: Device.id, slot: 3)
        let offers = model.workOffers()
        XCTAssertEqual(offers.map(\.uid), ["w"])
        XCTAssertEqual(AppModel.whose(offers[0]), "on this \(Device.kind)")
    }

    func testWorkOnANoteNotHereYetWaits() throws {
        let container = try store()
        let model = model(container)
        let e = AppModel.Editing(noteUID: "not-here", anchor: try anchor(1), baseUID: "r", body: "x", original: "")
        let record = try StudyActions(context: container.mainContext).keepWork(try payload(e), uid: "w", deviceID: "ipad", slot: 0)
        XCTAssertFalse(model.takeUp(record))
        XCTAssertEqual(model.problem, "The note it belongs to hasn’t arrived from iCloud yet. Try again in a moment.")
        XCTAssertNil(model.editing)
    }

    /// Typed words are kept in the study (on the clock), and saving the note finishes them.
    func testTypedWorkIsKeptAndSavingFinishesIt() throws {
        let container = try store()
        let model = model(container)
        XCTAssertTrue(model.newNote(on: try anchor(1)))
        XCTAssertTrue(model.actions.unfinishedWork().isEmpty, "nothing written, nothing kept")
        model.editorText = "Written, not saved"
        XCTAssertTrue(model.continuity.clock.pending)
        XCTAssertNotNil(model.continuity.task, "on the clock, not at once")
        XCTAssertTrue(model.actions.unfinishedWork().isEmpty)
        model.writeWork(atOnce: true)
        let record = try XCTUnwrap(model.actions.unfinishedWork().first)
        XCTAssertEqual([record.state, record.excerpt, record.reference], ["open", "Written, not saved", "Example 1:1"])
        XCTAssertTrue(record.typed)
        model.save()
        XCTAssertEqual(model.actions.work(record.uid)?.state, "done")
        XCTAssertNil(model.continuity.workUID)
    }

    /// At launch: the record this device left for the note reopened here is picked up again (no
    /// second record), and an own record whose words are saved already is done.
    func testLaunchPicksUpItsOwnRecordAndFinishesSavedOnes() throws {
        let container = try store()
        let actions = StudyActions(context: container.mainContext)
        let note = try actions.newNote(try anchor(4), body: "Saved words")
        let saved = AppModel.Editing(noteUID: note.uid, anchor: note.anchor, baseUID: actions.current(note)?.uid, body: "Saved words", original: "")
        try actions.keepWork(try payload(saved), uid: "stale", deviceID: Device.id, slot: 0, at: Date().addingTimeInterval(-300))
        let model = model(container)
        XCTAssertTrue(model.newNote(on: try anchor(1)))
        model.editorText = "Reopened after the app stopped"
        let reopened = try XCTUnwrap(model.editing)
        try actions.keepWork(try payload(reopened), uid: "same-note", deviceID: Device.id, slot: 0, at: Date().addingTimeInterval(-60))
        model.continuity.workUID = nil
        model.startKeepingWork()
        DrawingCheckpoint.observers[0] = nil
        XCTAssertEqual(model.continuity.workUID, "same-note")
        XCTAssertEqual(actions.work("stale")?.state, "done")
    }

    // MARK: Reading places (ideas 46, 47)

    func testAVisitIsOneRecordPerDeviceAndChapterAndEachKeepsSixty() throws {
        let container = try store()
        let actions = StudyActions(context: container.mainContext, device: "iPad")
        let t0 = Date(timeIntervalSinceReferenceDate: 9000)
        try actions.visit(book: "Romans", chapter: 8, verse: 1, deviceID: "ipad", at: t0)
        let again = try actions.visit(book: "Romans", chapter: 8, verse: 28, deviceID: "ipad", at: t0 + 60)
        XCTAssertEqual(actions.visits().count, 1)
        XCTAssertEqual([again.verse, again.visits], [28, 2])
        for i in 1...70 { try actions.visit(book: "Psalms", chapter: i, verse: 0, deviceID: "ipad", at: t0 + Double(100 + i)) }
        try actions.visit(book: "John", chapter: 1, verse: 0, deviceID: "mac", at: t0)
        XCTAssertEqual(actions.visits().filter { $0.deviceID == "ipad" }.count, ReadingAcross.kept)
        XCTAssertEqual(actions.visits().filter { $0.deviceID == "mac" }.count, 1, "another device's visits are never removed here")
    }

    /// Monday's Mac: the iPad read Example 1:4 after anything the Mac read, so it's offered; this
    /// device's place stays as it is until he chooses.
    func testAnotherDevicesNewerPlaceIsOfferedNeverForced() throws {
        let ipad = try store(), mac = try store()
        let model = model(mac)
        model.continuity.keepsPlaces = true
        model.continuity.activeSince = .now
        try StudyActions(context: mac.mainContext).visit(book: "Example", chapter: 1, verse: 2, deviceID: Device.id, at: Date().addingTimeInterval(-7200))
        try StudyActions(context: ipad.mainContext, device: "iPad").visit(book: "Psalms", chapter: 23, verse: 4, deviceID: "ipad", at: Date().addingTimeInterval(-600))
        try sync(ipad, mac)
        let offer = try XCTUnwrap(model.placeOffer())
        XCTAssertEqual([offer.reference, offer.device], ["Psalms 23:4", "iPad"])
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 1), "nothing moved by itself")
        // Stay here: kept, and not asked again.
        model.answer(offer, go: false)
        XCTAssertNil(model.placeOffer())
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 1))
        // A newer place there is a new offer; Go there opens it at the verse.
        try StudyActions(context: mac.mainContext, device: "iPad").visit(book: "Example", chapter: 1, verse: 4, deviceID: "ipad", at: .now)
        model.location = .init(book: "Psalms", chapter: 1)
        let next = try XCTUnwrap(model.placeOffer())
        model.answer(next, go: true)
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 1))
        XCTAssertEqual(model.selection?.start, 4)
    }

    func testPlacesAreOfferedOnlyJustAfterOpeningAndWhenOn() throws {
        let container = try store()
        let model = model(container)
        model.continuity.keepsPlaces = true
        try StudyActions(context: container.mainContext, device: "iPad").visit(book: "Psalms", chapter: 23, verse: 1, deviceID: "ipad", at: .now)
        model.continuity.activeSince = Date().addingTimeInterval(-Continuity.offerWindow - 5)
        XCTAssertNil(model.placeOffer(), "in use for a while: nothing new is offered")
        XCTAssertNotNil(model.placeOffer(ignoringWindow: true), "one already showing stays true")
        model.continuity.activeSince = .now
        XCTAssertNotNil(model.placeOffer())
        model.offersPlaces = false
        XCTAssertNil(model.placeOffer())
        // This device read since: nothing to offer.
        model.offersPlaces = true
        try StudyActions(context: container.mainContext).visit(book: "Example", chapter: 1, verse: 0, deviceID: Device.id, at: Date().addingTimeInterval(5))
        XCTAssertNil(model.placeOffer())
    }

    func testRecentElsewhereIsEachChapterOnceNewestFirst() throws {
        let container = try store()
        let t0 = Date(timeIntervalSinceReferenceDate: 9000)
        let ipad = StudyActions(context: container.mainContext, device: "iPad")
        let phone = StudyActions(context: container.mainContext, device: "iPhone")
        try ipad.visit(book: "Romans", chapter: 8, verse: 28, deviceID: "ipad", at: t0)
        try phone.visit(book: "Romans", chapter: 8, verse: 1, deviceID: "iphone", at: t0 + 10)
        try ipad.visit(book: "John", chapter: 3, verse: 16, deviceID: "ipad", at: t0 + 5)
        try StudyActions(context: container.mainContext).visit(book: "Psalms", chapter: 1, verse: 0, deviceID: "me", at: t0 + 20)
        let recent = ReadingAcross.elsewhere(StudyActions(context: container.mainContext).visits(), me: "me", most: 10)
        XCTAssertEqual(recent.map(\.reference), ["Romans 8:1", "John 3:16"])
        XCTAssertEqual(recent.first?.device, "iPhone")
    }

    /// A chapter counts once it has stayed: flicking through writes nothing.
    func testOnlyAChapterThatStaysIsRecorded() throws {
        let container = try store()
        let model = model(container)
        model.continuity.keepsPlaces = true
        model.placeShown()
        model.flushPlace()
        XCTAssertTrue(model.actions.visits().isEmpty, "shown just now: not yet")
        model.placeShown(now: Date().addingTimeInterval(-ReadingAcross.dwell - 1))
        model.flushPlace()
        XCTAssertEqual(model.actions.visits().map(\.reference), ["Example 1"])
        model.selection = .init(start: 2, end: 2)  // the place changes: it has to stay again
        model.flushPlace()
        XCTAssertEqual(model.actions.visits().first?.verse, 0, "just selected: not yet")
        model.placeShown(now: Date().addingTimeInterval(-ReadingAcross.dwell - 1))
        model.flushPlace()
        XCTAssertEqual(model.actions.visits().first?.verse, 2)
        XCTAssertEqual(model.actions.visits().count, 1, "the same chapter: the same record")
    }

    // MARK: Sync in honest words (idea 49)

    func testSentOnlyAfterAnExportThatStartedAfterTheChange() {
        let t0 = Date()
        var ledger = SyncLedger()
        ledger.changed(at: t0)
        XCTAssertEqual(ledger.headline(enabled: true, problem: nil, device: "iPad", now: t0).tone, .waiting)
        // An export that began before the change finished afterwards: it may not hold the change.
        ledger.apply(.init(id: UUID(), kind: .export, start: t0 - 5, end: t0 + 2, succeeded: true))
        XCTAssertTrue(ledger.waitingToSend)
        let running = UUID()
        ledger.apply(.init(id: running, kind: .export, start: t0 + 3, end: nil, succeeded: false))
        XCTAssertEqual(ledger.headline(enabled: true, problem: nil, device: "iPad", now: t0).words, "Sending changes to iCloud…")
        ledger.apply(.init(id: running, kind: .export, start: t0 + 3, end: t0 + 4, succeeded: true))
        XCTAssertFalse(ledger.waitingToSend)
        let line = ledger.headline(enabled: true, problem: nil, device: "iPad", now: t0)
        XCTAssertEqual(line.tone, .good)
        XCTAssertTrue(line.words.hasPrefix("Your changes are in iCloud"))
    }

    func testFailuresInPlainWordsUntilTheSameKindWorks() {
        var ledger = SyncLedger()
        let t0 = Date()
        ledger.apply(.init(id: UUID(), kind: .export, start: t0, end: t0, succeeded: false, errorDomain: "CKErrorDomain", errorCode: 3, errorWords: "x"))
        XCTAssertEqual(ledger.headline(enabled: true, problem: nil, device: "iPad").words, "iCloud: offline; changes wait until this device is online")
        ledger.apply(.init(id: UUID(), kind: .import, start: t0, end: t0 + 1, succeeded: true))
        XCTAssertNotNil(ledger.failure, "an import working says nothing of sending")
        ledger.apply(.init(id: UUID(), kind: .export, start: t0 + 2, end: t0 + 3, succeeded: true))
        XCTAssertNil(ledger.failure)
        XCTAssertEqual(SyncLedger.words(domain: "CKErrorDomain", code: 25, otherwise: nil), "your iCloud storage is full, so changes can’t go up")
        XCTAssertEqual(SyncLedger.words(domain: NSCocoaErrorDomain, code: 134400, otherwise: "Cocoa error"), "not signed in to iCloud")
        XCTAssertEqual(SyncLedger.words(domain: "Other", code: 1, otherwise: "As the system says"), "As the system says")
        var off = SyncLedger()
        off.account = .noAccount
        XCTAssertEqual(off.headline(enabled: true, problem: nil, device: "iPad").words, "Not signed in to iCloud")
        XCTAssertEqual(SyncLedger().headline(enabled: false, problem: nil, device: "iPad").words, "On this iPad only")
    }

    /// Nothing here hears from the other device, so nothing claims it has anything.
    func testTheLedgerNeverClaimsAnotherDeviceHasIt() {
        var ledger = SyncLedger()
        let t0 = Date()
        ledger.changed(at: t0)
        ledger.apply(.init(id: UUID(), kind: .export, start: t0 + 1, end: t0 + 2, succeeded: true))
        ledger.apply(.init(id: UUID(), kind: .import, start: t0 + 3, end: t0 + 4, succeeded: true))
        let words = ([ledger.headline(enabled: true, problem: nil, device: "iPad").words] + ledger.details(enabled: true, device: "iPad")).joined(separator: " ")
        for claim in ["Mac has", "iPad has", "received on", "arrived on your", "Synced"] { XCTAssertFalse(words.contains(claim), claim) }
        XCTAssertTrue(words.contains("not what your other devices have"))
    }

    func testTheLedgerKeepsItsTimesBesideTheStore() {
        var ledger = SyncLedger()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        ledger.changed(at: t0)
        ledger.apply(.init(id: UUID(), kind: .import, start: t0, end: t0 + 1, succeeded: true))
        ledger.apply(.init(id: UUID(), kind: .export, start: t0 + 10, end: nil, succeeded: false))
        ledger.write(in: folder)
        let read = SyncLedger.read(in: folder)
        XCTAssertEqual(read.receivedAt, t0 + 1)
        XCTAssertEqual(read.lastChange, t0)
        XCTAssertTrue(read.running.isEmpty, "what was under way isn't kept")
        XCTAssertTrue(read.waitingToSend, "a change the app quit before sending still reads as not sent")
    }

    /// A note whose drawing hasn't come: "still arriving", from the device that wrote it; and it
    /// never opens as a blank page to be saved over it.
    func testADrawingNotHereIsArrivingAndNeverOpensBlank() throws {
        let container = try store()
        let model = model(container)
        let missing = UUID().uuidString.lowercased()
        let note = Note(anchor: try anchor(1))
        container.mainContext.insert(note)
        container.mainContext.insert(NoteRevision(noteUID: note.uid, parentUID: nil, body: "Outline " + DrawingFormat.reference(missing), device: "iPad"))
        try container.mainContext.save()
        XCTAssertEqual(model.actions.missingDrawings(), [missing])
        XCTAssertEqual(model.actions.deviceWriting(drawing: missing), "iPad")
        let arrival = DrawingArrival.of(syncEnabled: true, writtenOn: "iPad")
        XCTAssertEqual(arrival.title, "Handwriting still arriving from iCloud")
        XCTAssertTrue(arrival.detail.contains("written on the iPad"))
        XCTAssertEqual(DrawingArrival.of(syncEnabled: false, writtenOn: "iPad"), .missing)
        model.editDrawing(missing)
        XCTAssertNil(model.drawing)
        XCTAssertNotNil(model.problem)
    }

    // MARK: Readiness and the first run (ideas 50, 1)

    func testScriptureStatesFromWhatTheDeviceSees() {
        var ledger = SyncLedger()
        XCTAssertEqual(ScriptureState.of(isMac: true, vaultExists: true, syncEnabled: true, syncProblem: nil, ledger: ledger, records: 0), .importVault)
        XCTAssertEqual(ScriptureState.of(isMac: true, vaultExists: false, syncEnabled: true, syncProblem: nil, ledger: ledger, records: 0), .chooseFolder)
        XCTAssertEqual(ScriptureState.of(isMac: false, vaultExists: false, syncEnabled: false, syncProblem: nil, ledger: ledger, records: 0), .syncOff(nil))
        XCTAssertEqual(ScriptureState.of(isMac: false, vaultExists: false, syncEnabled: true, syncProblem: nil, ledger: ledger, records: 0), .connecting)
        ledger.apply(.init(id: UUID(), kind: .import, start: .now, end: .now, succeeded: true))
        if case .waitingForMac = ScriptureState.of(isMac: false, vaultExists: false, syncEnabled: true, syncProblem: nil, ledger: ledger, records: 0) {} else {
            XCTFail("iCloud answered with no Scripture: waiting for the Mac")
        }
        XCTAssertEqual(ScriptureState.of(isMac: false, vaultExists: false, syncEnabled: true, syncProblem: nil, ledger: ledger, records: 300),
                       .arriving(have: 300, of: 1189))
        XCTAssertTrue(ScriptureState.arriving(have: 300, of: 1189).detail(device: "iPad").contains("300 of 1,189"))
        ledger.account = .noAccount
        XCTAssertEqual(ScriptureState.of(isMac: false, vaultExists: false, syncEnabled: true, syncProblem: nil, ledger: ledger, records: 0), .notSignedIn)
        XCTAssertEqual(ScriptureState.of(isMac: false, vaultExists: false, syncEnabled: true, syncProblem: "Couldn't start", ledger: ledger, records: 0),
                       .syncOff("Couldn't start"))
    }

    func testReadinessSaysWhatIsHereAndWhatToDo() {
        var facts = Readiness.Facts(device: "iPad", isMac: false, books: 66, chapters: 1189, records: 1189, syncEnabled: true, syncProblem: nil,
                                    ledger: SyncLedger(), files: LibraryFiles(here: ReferenceSync.files), libraryStatus: "", libraryTrouble: false,
                                    meaning: true, offers: [], missingDrawings: 0)
        var items = Readiness.items(facts)
        XCTAssertEqual(items.first?.title, "NASB95 is on this iPad")
        XCTAssertEqual(Readiness.summary(items).state, .ready)
        facts.files = LibraryFiles(here: Array(ReferenceSync.files.dropLast()), staged: ["library.sqlite3"], missing: [])
        facts.offers = ["Romans 8:28 (handwriting) started on the Mac"]
        facts.missingDrawings = 2
        facts.chapters = 300
        items = Readiness.items(facts)
        // Lane daily-plain (W1-22): with something waiting, the library is a line per study job.
        XCTAssertEqual(items.first { $0.id == "library-Commentaries and translations" }?.title, "Commentaries and translations: a new version is ready")
        XCTAssertTrue(items.first { $0.id == "library-Commentaries and translations" }?.detail.contains("open it again") == true)
        XCTAssertEqual(items.first { $0.id == "library-Cross references" }?.state, .ready)
        XCTAssertEqual(items.first { $0.id == "work" }?.title, "1 unfinished note to continue")
        XCTAssertEqual(items.first { $0.id == "drawings" }?.title, "2 handwritten pages still arriving")
        XCTAssertEqual(items.first { $0.id == "scripture" }?.title, "300 of 1,189 chapters here")
        XCTAssertEqual(Readiness.summary(items).words, "4 things on their way")
        facts.syncEnabled = false
        XCTAssertEqual(Readiness.items(facts).first { $0.id == "sync" }?.state, .off)
    }

    func testLibraryFilesAreScannedWithStagedVersions() throws {
        let fm = FileManager.default
        try Data().write(to: folder.appending(path: "people.sqlite3"))
        let incoming = folder.appending(path: ReferenceSync.incomingName, directoryHint: .isDirectory)
        try fm.createDirectory(at: incoming, withIntermediateDirectories: true)
        try "abc".write(to: incoming.appending(path: "library.sqlite3.sha256"), atomically: true, encoding: .utf8)
        let files = LibraryFiles.scan(folder, names: ["people.sqlite3", "library.sqlite3", "wordstudy.sqlite3"])
        XCTAssertEqual(files, LibraryFiles(here: ["people.sqlite3"], staged: ["library.sqlite3"], missing: ["wordstudy.sqlite3"]))
        XCTAssertEqual(LibraryFiles.list(files.missing + files.staged), "word study and commentaries and translations")
    }

    // MARK: Pen sets and arrangements (ideas 51, 52)

    func testPenSetsByNameOnEveryDevice() throws {
        let ipad = try store(), mac = try store()
        let actions = StudyActions(context: ipad.mainContext, device: "iPad")
        var tools = DrawingTools()
        tools.pen.colors = ["ink", "#1e40af"]
        tools.pen.sizes = [1, 3, 99]
        let set = try actions.savePenSet(tools.pens, named: "Sermon  pens")
        XCTAssertEqual(set.name, "Sermon pens")
        XCTAssertEqual(set.pens?.pen.sizes, [1, 3, 24], "within the pen's limits")
        tools.marker.colors = ["green"]
        let same = try actions.savePenSet(tools.pens, named: "sermon pens")
        XCTAssertTrue(same === set, "the same name replaces its pens")
        XCTAssertEqual(set.pens?.marker.colors, ["green"])
        XCTAssertThrowsError(try actions.savePenSet(tools.pens, named: ""))
        let other = try actions.savePenSet(DrawingTools().pens, named: "Study colours")
        XCTAssertThrowsError(try actions.rename(other, to: "SERMON PENS"))
        try actions.trash(other)
        XCTAssertEqual(actions.penSets().map(\.name), ["Sermon pens"])
        XCTAssertEqual(actions.penSets(inTrash: true).map(\.name), ["Study colours"])
        try actions.trash(other, restore: true)
        XCTAssertEqual(actions.penSets().count, 2)
        // On the Mac, through the archive's section (as sync would bring it): the same pens.
        let archive = try JSONSerialization.jsonObject(with: try StudyExport.data(ipad.mainContext)) as? [String: Any]
        let section = try XCTUnwrap(archive?["study_setups"] as? [String: Any])
        XCTAssertEqual((section["pen_sets"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual(try StudySetups.importRows(section, context: mac.mainContext), 2)
        XCTAssertEqual(StudyActions(context: mac.mainContext).penSet(named: "Sermon pens")?.pens, set.pens)
        XCTAssertEqual(try StudySetups.importRows(section, context: mac.mainContext), 0, "by ID: nothing twice")
    }

    func testUsingAPenSetKeepsTheToolInHandAndThePaper() {
        var mine = DrawingTools()
        mine.select(.marker)
        mine.paper = "grid"
        var theirs = DrawingTools()
        theirs.pen.colors = ["red", "#00ff00"]
        theirs.pen.color = 5
        theirs.marker.sizes = [6, 7, 1000]
        mine.use(theirs.pens)
        XCTAssertEqual(mine.mode, .marker)
        XCTAssertEqual(mine.paper, "grid")
        XCTAssertEqual(mine.pen.colors, ["red", "#00ff00"])
        XCTAssertEqual(mine.pen.color, 1, "kept within its colours")
        XCTAssertEqual(mine.marker.sizes, [6, 7, 60])
    }

    func testArrangementsAreNamedUsedAndTombstoned() throws {
        let container = try store()
        let model = model(container)
        let setup = StudyArrangement.Setup(beside: ["matthew-henry", "calvin"], besideOpen: true, follow: false, parallel: "", interlinear: false)
        let saved = try model.actions.saveArrangement(setup, named: "Romans with two")
        XCTAssertEqual(saved.setup, setup)
        XCTAssertEqual(setup.summary(name: { $0 }), "matthew-henry and calvin beside the text")
        model.besideColumns = ["other"]
        model.besideOpen = false
        model.use(saved)
        XCTAssertEqual(model.besideColumns, ["matthew-henry", "calvin"])
        XCTAssertTrue(model.besideOpen)
        XCTAssertEqual(model.message, "Arranged as “Romans with two”")
        try model.actions.trash(saved)
        XCTAssertNil(model.actions.arrangement(named: "romans with two"))
        try model.actions.trash(saved, restore: true)
        XCTAssertNotNil(model.actions.arrangement(named: "ROMANS WITH TWO"))
        // A setup from a newer or older build still reads.
        let odd = try JSONDecoder().decode(StudyArrangement.Setup.self, from: Data(#"{"beside":["a","b","c"],"books":["book:x","nonsense"],"later":1}"#.utf8))
        XCTAssertEqual(odd.beside, ["a", "b"])
        XCTAssertEqual(odd.books, ["book:x"])
        XCTAssertFalse(odd.besideOpen)
    }

    func testTheNewModelsAreInTheStudyAndCloudKitSafe() {
        let entities = Schema(StudySchema.models).entities.filter { ["WorkInProgress", "PassageVisit", "PenSet", "StudyArrangement"].contains($0.name) }
        XCTAssertEqual(entities.count, 4)
        for entity in entities {
            XCTAssertTrue(entity.relationships.isEmpty)
            XCTAssertTrue(entity.uniquenessConstraints.isEmpty)
            for attribute in entity.attributes {
                XCTAssertTrue(attribute.isOptional || attribute.defaultValue != nil, "\(entity.name).\(attribute.name) has no default")
            }
        }
    }

    /// A new note's words saved while the drawing box is open on it (2026-10-11): the synced record
    /// of the unfinished work names the note at once. It went on naming "a new note" for up to a
    /// minute, and taking it up after a crash in that minute made a second note.
    func testTheWorkRecordNamesANoteSavedWhileDrawing() throws {
        let container = try store()
        let model = model(container)
        XCTAssertTrue(model.newNote(on: try anchor(1)))
        model.drawing = AppModel.DrawingRequest()
        let copy = try DrawingCheckpoint(editing: XCTUnwrap(model.editing), replacing: nil, drawing: page(2), savedAt: .now).encoded()
        try DrawingCheckpoint.write(copy, in: folder)
        model.inkKept(copy)
        model.writeWork(atOnce: true)
        let uid = try XCTUnwrap(model.continuity.workUID)
        XCTAssertNil(model.actions.work(uid)?.editing?.noteUID, "a new note's work, before its words are saved")

        model.editorText = "Typed in the box"
        model.save()
        let note = try XCTUnwrap(model.editing?.noteUID)
        XCTAssertEqual(model.actions.work(uid)?.editing?.noteUID, note)
        XCTAssertEqual(DrawingCheckpoint.read(in: folder)?.editing.noteUID, note)
    }
    func testContinueHandwrittenWorkReturnsToNowBeforeTakeoverInBothHistoryModes() throws {
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            let container = try store(), receiver = model(container)
            let local = folder.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
            receiver.continuity.folder = local
            defer { receiver.continuity.task?.cancel(); HistoryCanvasRegistry.gates[receiver.historyOwner] = nil }
            let editing = AppModel.Editing(anchor: try anchor(2), body: "Unfinished on iPad", original: "")
            let checkpoint = DrawingCheckpoint(editing: editing, drawing: page(2), savedAt: .now, questions: [], questionsBaseline: [], questionsNeedingComparison: [])
            let payload = try XCTUnwrap(WorkPayload.make(editing: editing, checkpoint: checkpoint.encoded()))
            let source = try receiver.actions.keepWork(payload, uid: "remote", deviceID: "another-ipad", slot: 0)
            let hash = source.contentHash, bytes = source.ink
            receiver.historyMode = mode
            var handoffs = 0
            HistoryCanvasRegistry.gates[receiver.historyOwner] = { keep in
                handoffs += 1
                XCTAssertNil(receiver.editing); XCTAssertNil(receiver.drawing)
                XCTAssertEqual(receiver.actions.unfinishedWork().map(\.uid), [source.uid])
                XCTAssertFalse(FileManager.default.fileExists(atPath: DrawingCheckpoint.url(in: local).path))
                keep()
            }
            XCTAssertTrue(receiver.takeUp(source))
            XCTAssertEqual(handoffs, 1, "the pending canvas hands over before Continue accepts the remote work")
            XCTAssertTrue(receiver.historyIsNow, "Continue must leave history mode before it accepts writing")
            XCTAssertEqual(receiver.editing?.body, editing.body)
            XCTAssertEqual(receiver.drawing?.initial, checkpoint.drawing)
            let takeover = try XCTUnwrap(receiver.actions.unfinishedWork().first { $0.continuedFrom == source.uid })
            XCTAssertEqual(takeover.continuedFromHash, hash)
            XCTAssertEqual(source.contentHash, hash); XCTAssertEqual(source.ink, bytes); XCTAssertEqual(source.state, "open")
            XCTAssertEqual(DrawingCheckpoint.read(in: local)?.drawing, checkpoint.drawing)
        }
    }

    func testContinueWithHeldHistoryCanvasDoesNotTakeOverOrChangeRecovery() throws {
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            let container = try store(), receiver = model(container)
            let local = folder.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
            receiver.continuity.folder = local
            defer { receiver.continuity.task?.cancel(); HistoryCanvasRegistry.gates[receiver.historyOwner] = nil }
            let editing = AppModel.Editing(anchor: try anchor(2), body: "Unfinished on iPad", original: "")
            let checkpoint = DrawingCheckpoint(editing: editing, drawing: page(2), savedAt: .now, questions: [], questionsBaseline: [], questionsNeedingComparison: [])
            let payload = try XCTUnwrap(WorkPayload.make(editing: editing, checkpoint: checkpoint.encoded()))
            let source = try receiver.actions.keepWork(payload, uid: "remote", deviceID: "another-ipad", slot: 0)
            let original = Data("previous recovery must stay".utf8)
            try DrawingCheckpoint.write(original, in: local)
            let events = receiver.actions.fetch(HistoryEvent.self).count, location = receiver.location
            receiver.historyMode = mode
            HistoryCanvasRegistry.gates[receiver.historyOwner] = { _ in } // PencilKit has not handed over its pending stroke
            XCTAssertFalse(receiver.takeUp(source))
            XCTAssertEqual(receiver.historyMode, mode)
            XCTAssertNil(receiver.editing); XCTAssertNil(receiver.drawing); XCTAssertNil(receiver.continuity.workUID)
            XCTAssertNil(receiver.continuity.continuedFrom); XCTAssertNil(receiver.continuity.ink)
            XCTAssertEqual(receiver.location, location)
            XCTAssertEqual(receiver.actions.unfinishedWork().map(\.uid), [source.uid])
            XCTAssertEqual(receiver.actions.fetch(HistoryEvent.self).count, events)
            XCTAssertEqual(try Data(contentsOf: DrawingCheckpoint.url(in: local)), original)
            XCTAssertFalse(container.mainContext.hasChanges)
            let persisted = StudyActions(context: ModelContext(container))
            XCTAssertEqual(persisted.unfinishedWork().map(\.uid), [source.uid])
        }
    }

}
