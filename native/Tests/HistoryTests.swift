import CoreData
import SwiftData
import XCTest

@MainActor
final class HistoryTests: XCTestCase {
    let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "hash", quote: "word", startOffset: 0, endOffset: 4)
    func testEarlierPlaceControlsIgnoreMoveMetadataAndKeepActualRoomAndLeafVersions() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let actions = StudyActions(context: container.mainContext)
        let s = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[40,30,0.5],[210,30,0.5]])
        let t = DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: [[40,60,0.5],[180,60,0.5]])
        let page = DrawingData(width:1300,height:500,paper:"grid",strokes:[s])
        let drawing = try actions.saveDrawing(page)
        let note = try actions.newNote(anchor,body:DrawingFormat.reference(drawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        let first = actions.leafElements(leaf)
        let seed = WritingPiece(uid:WritingRule.contentUID(["leaf-copy-seed",note.uid]+first.map(\.id).sorted()),placeKind:"leaf",placeUID:leaf.uid,
            anchor:leaf.anchor,space:"drawing-1000",elements:first,noteUID:note.uid,sourceRecordUID:"leaf-copy-seed/"+note.uid,device:"")
        container.mainContext.insert(seed)
        // A losing peer's extra migration rows are stored, not Earlier Versions of this leaf.
        let extra = WritingElement.make(t,kind:"stroke",id:"losing")
        let losing = WritingPiece(uid:WritingRule.contentUID(["leaf-piece",note.uid,"not-covered",drawing.uid,extra.id]),placeKind:"leaf",placeUID:leaf.uid,
            anchor:leaf.anchor,space:"drawing-1000",elements:[extra],noteUID:note.uid,sourceRecordUID:"leaf-revision/not-covered",device:"")
        losing.pageUID = drawing.uid; losing.pageGeometryJSON = WritingLeaves.Geometry(page).json
        container.mainContext.insert(losing)
        let room = try actions.makeRoom(book:"Example",chapter:1,start:1,end:1,lines:4,lineEms:1.5)
        try actions.write(room,strokes:[s],height:room.height)
        let moment = try XCTUnwrap(History.placeMoments(actions.historySnapshot(),place:room.uid).first)
        try actions.write(room,strokes:[s,t],height:room.height)
        XCTAssertEqual(History.placeMoments(actions.historySnapshot(),place:leaf.uid).count,1)
        XCTAssertEqual(actions.historyPlacesWithEarlier([room.uid,leaf.uid]),[room.uid],"only the room has actual earlier writing; N3 metadata must not introduce a competing corner control")
        XCTAssertEqual(History.placeState(actions.historySnapshot(),place:room.uid,at:moment.at,through:moment.id).compactMap { $0.value(DrawingData.Stroke.self) },PageWritings.asKept([s]))
        XCTAssertEqual(PageWritings.bounds(PageWritings.strokes(actions.drawnDrawing(room))),PageWritings.bounds(PageWritings.asKept([s,t])))
        var later = page; later.strokes = [s,t]
        _ = try actions.writeLeaf(leaf,page:drawing.uid,baseline:first,drawing:later)
        XCTAssertEqual(actions.historyPlacesWithEarlier([room.uid,leaf.uid]),[room.uid,leaf.uid])
        let shown = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(shown,later); XCTAssertEqual(shown.width,1300)
        XCTAssertEqual(WritingLeaves.bounds(shown),CGRect(x:38,y:28,width:174,height:34))
    }
    func piece(_ id: String, at: Double, replaces: [String: [String]] = [:]) -> History.Piece {
        .init(row: .init(uid: id, elements: [.init(id: id, kind: "stroke", body: "{}")], replaces: replaces,
                         createdAt: Date(timeIntervalSince1970: at)), place: "place", kind: "room", anchor: anchor, space: "page-ref18")
    }
    func testAsOfMatchesRandomN2HistoriesAcrossThreeDevicesWithLateRows() {
        var rng = SeededRandom(seed: 71030)
        for _ in 0..<150 {
            var data = History.Snapshot(), ids: [String] = []
            var expected: [Int: Set<String>] = [:]
            for step in 1...40 {
                let id = "d\(rng.next() % 3)-\(step)", date = Date(timeIntervalSince1970: Double(step))
                switch rng.next() % 5 {
                case 0 where !data.changes.isEmpty:
                    let removals = data.changes.filter { $0.row.remove }
                    if let removal = removals.randomElement(using: &rng) {
                        data.changes.append(.init(row: .init(uid: id, remove: false, elementIDs: [], undoes: removal.row.uid, byPiece: nil), place: "place", at: date))
                    }
                case 1 where !ids.isEmpty:
                    let old = ids[Int(rng.next() % UInt64(ids.count))]
                    data.changes.append(.init(row: .init(uid: id, remove: true, elementIDs: [old], undoes: nil, byPiece: nil), place: "place", at: date))
                case 2 where !ids.isEmpty:
                    let old = ids[Int(rng.next() % UInt64(ids.count))]
                    data.pieces.append(piece(id, at: Double(step), replaces: [id: [old]])); ids.append(id)
                    data.changes.append(.init(row: .init(uid: id + "-move", remove: true, elementIDs: [old], undoes: nil, byPiece: id), place: "place", at: date))
                case 3 where !ids.isEmpty:
                    let old = ids[Int(rng.next() % UInt64(ids.count))]
                    data.changes.append(.init(row: .init(uid: id, remove: true, elementIDs: [old], undoes: nil, byPiece: nil, carries: false), place: "place", at: date))
                default: data.pieces.append(piece(id, at: Double(step))); ids.append(id)
                }
                expected[step] = Set(WritingRule.shown(pieces: data.pieces.map(\.row), changes: data.changes.map(\.row)).map(\.id))
            }
            // Out-of-order sync, duplicate deliveries, and an addition arriving after the date read.
            for step in 1...40 {
                data.pieces.shuffle(using: &rng); data.changes.shuffle(using: &rng)
                XCTAssertEqual(Set(History.placeState(data, place: "place", at: Date(timeIntervalSince1970: Double(step))).map(\.id)), expected[step])
            }
            let late = piece("late", at: 5)
            data.pieces += [late, late]
            XCTAssertTrue(History.placeState(data, place: "place", at: Date(timeIntervalSince1970: 6)).contains { $0.id == "late" })
            XCTAssertFalse(History.placeState(data, place: "place", at: Date(timeIntervalSince1970: 4)).contains { $0.id == "late" })
        }
    }
    func testPlaceDiffIncludesLaterAdditionsForSelectiveRemoval() {
        var data = History.Snapshot(); data.pieces = [piece("a", at: 1), piece("b", at: 2)]
        let moment = History.Moment(id: "a", at: Date(timeIntervalSince1970: 1), label: "Writing")
        let diff = History.placeDiff(data, place: "place", moment: moment)
        XCTAssertEqual(diff.added.map(\.id), ["b"]); XCTAssertNil(diff.refusal)
    }
    func testMomentsRetainRestoredRemovals() {
        var data = History.Snapshot(); data.pieces = [piece("a", at: 1)]
        data.changes = [.init(row: .init(uid: "r", remove: true, elementIDs: ["a"], undoes: nil, byPiece: nil), place: "place", at: .init(timeIntervalSince1970: 2)),
                        .init(row: .init(uid: "u", remove: false, elementIDs: [], undoes: "r", byPiece: nil), place: "place", at: .init(timeIntervalSince1970: 3))]
        XCTAssertEqual(History.placeMoments(data, place: "place").map(\.id), ["u", "r", "a"])
        XCTAssertTrue(History.placeState(data, place: "place", at: .init(timeIntervalSince1970: 2)).isEmpty)
        XCTAssertEqual(History.placeState(data, place: "place", at: .init(timeIntervalSince1970: 3)).map(\.id), ["a"])
    }
    func testEarlierSettingsAreUnavailableNeverBackdated() {
        var data = History.Snapshot()
        data.places = [.init(id: "place", kind: "room", anchor: anchor, at: .init(timeIntervalSince1970: 1), title: "future title", text: "future words", height: 3, order: 0, folded: false)]
        let page = History.pageState(data, reference: .init(book: "Example", chapter: 1), at: .init(timeIntervalSince1970: 2))
        XCTAssertEqual(page.places.first?.0.text, ""); XCTAssertFalse(page.unavailable.isEmpty)
    }
    func testTextCompareAddsAndStrikesWithoutMutatingInputs() {
        let diff = History.textDiff(before: "the old words", after: "the new words")
        XCTAssertTrue(diff.contains { $0.kind == "removed" && $0.text == "old " })
        XCTAssertTrue(diff.contains { $0.kind == "added" && $0.text == "new " })
    }
    func testStoryDeduplicatesAndSortsNewestFirst() {
        var data = History.Snapshot()
        let old = History.StoryRow(id: "n", kind: "note", item: "n", at: .init(timeIntervalSince1970: 1), title: "Note", reference: .init(book: "Example", chapter: 1, verse: 1))
        let new = History.StoryRow(id: "h", kind: "highlight", item: "h", at: .init(timeIntervalSince1970: 2), title: "Highlight", reference: old.reference)
        data.story = [old, new, old]
        XCTAssertEqual(History.verseStory(data, reference: old.reference).map(\.id), ["h", "n"])
    }
    func testStoryUsesNewestDuplicateAndChapterSpanningCitationRange() {
        var data = History.Snapshot()
        let old = History.StoryRow(id: "sermon/s", kind: "sermon", item: "s", at: .init(timeIntervalSince1970: 1), title: "Old", endVerse: 8,
            reference: .init(book: "Example", chapter: 2, verse: 3))
        var newest = old; newest.at = .init(timeIntervalSince1970: 2); newest.title = "Newest"
        for rows in [[old, newest], [newest, old]] {
            data.story = rows
            XCTAssertEqual(History.verseStory(data, reference: .init(book: "Example", chapter: 2, verse: 5)).first?.title, "Newest")
            XCTAssertTrue(History.verseStory(data, reference: .init(book: "Example", chapter: 2, verse: 2)).isEmpty)
            XCTAssertTrue(History.verseStory(data, reference: .init(book: "Example", chapter: 2, verse: 9)).isEmpty)
        }
    }
    func testBringBackNoteParentsCurrentHeadAndMergesOtherHeads() throws {
        let c = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let a = StudyActions(context: c.mainContext)
        let note = try a.newNote(anchor, body: "first")
        let first = try XCTUnwrap(a.current(note))
        _ = try a.edit(note, from: first, body: "second")
        c.mainContext.insert(NoteRevision(uid: "other", noteUID: note.uid, parentUID: first.uid, body: "other", createdAt: .distantPast))
        let head = try XCTUnwrap(a.current(note))
        let back = try a.bringBackNote(note.uid, version: first.uid)
        XCTAssertEqual(back.body, "first"); XCTAssertEqual(back.parentUID, head.uid)
        XCTAssertTrue(back.mergedUIDs.contains("other")); XCTAssertEqual(a.revisions(of: note.uid).count, 4)
    }
    func testCacheInvalidatesOnSaveAndIsContainerScoped() throws {
        let c = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let a = StudyActions(context: c.mainContext), cache = HistoryCache.of(c.mainContext)
        XCTAssertTrue(cache.data(a).notes.isEmpty)
        _ = try a.newNote(anchor, body: "new")
        XCTAssertEqual(cache.data(a).notes.count, 1)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertTrue(HistoryCache.of(other.mainContext).data(StudyActions(context: other.mainContext)).notes.isEmpty)
    }
    /// Core Data posts remote changes from its own threads. The cache's observer must never make
    /// that thread wait for a busy main thread: with one waiting thread per container the dispatch
    /// pool ran out at 512 and N7's Mac suite hung in PrayerPageRouteTests.setUp.
    func testRemoteChangeFromAnotherThreadNeverWaitsForTheMainThread() throws {
        let c = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let cache = HistoryCache.of(c.mainContext), before = cache.generation
        let posted = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            NotificationCenter.default.post(name: .NSPersistentStoreRemoteChange, object: nil)
            posted.signal()
        }
        // The main thread stays busy here; the poster must go on without it.
        XCTAssertEqual(posted.wait(timeout: .now() + 3), .success)
        let cleared = expectation(description: "cleared on the main thread")
        DispatchQueue.main.async { cleared.fulfill() }
        wait(for: [cleared], timeout: 3)
        XCTAssertGreaterThan(cache.generation, before)
    }
}

private final class HistoryFieldVisits { var count = 0 }
private struct CountedHistoryFields: Sequence {
    var rows: [History.FieldEvent]
    var visits: HistoryFieldVisits
    func makeIterator() -> AnyIterator<History.FieldEvent> {
        var iterator = rows.makeIterator()
        return AnyIterator {
            guard let row = iterator.next() else { return nil }
            visits.count += 1
            return row
        }
    }
}

@MainActor
final class HistorySchemaMergeTests: SchemaWaveTestCase {
    func time(_ value: Double) -> Date { Date(timeIntervalSince1970: value) }

    func datedOriginalAnchor(_ verse: Int) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 2)), start: verse, end: verse)
    }

    func testDatedOriginalAnchorsDoNotFollowLaterCaptureCopyOrRevisionBirth() throws {
        for reversed in [false, true] {
            let store = try freshContainer(), actions = StudyActions(context: store.mainContext)
            let first = Note(uid: "different-originals", anchor: try datedOriginalAnchor(1), createdAt: time(1))
            let later = Note(uid: first.uid, anchor: try datedOriginalAnchor(3), createdAt: time(5))
            for row in reversed ? [later, first] : [first, later] { store.mainContext.insert(row) }
            store.mainContext.insert(NoteRevision(uid: "r1", noteUID: first.uid, parentUID: nil, body: "Earlier words", createdAt: time(1)))
            store.mainContext.insert(NoteRevision(uid: "r5", noteUID: first.uid, parentUID: "r1", body: "Later words", createdAt: time(5)))
            try store.mainContext.save()
            var data = actions.historySnapshot()
            let a = History.Reference(book: "Example", chapter: 2, verse: 1)
            let b = History.Reference(book: "Example", chapter: 2, verse: 3)
            for events in [[], [field("first", item: first.uid, at: 1, state: actions.historyField(first)),
                                field("later", item: first.uid, at: 5, state: actions.historyField(later))]] {
                data.fields = events
                let early = History.pageState(data, reference: a, at: time(3))
                XCTAssertEqual(early.notes.first?.0.anchor, first.anchor)
                XCTAssertEqual(early.notes.first?.1.body, "Earlier words")
                XCTAssertTrue(History.pageState(data, reference: b, at: time(3)).notes.isEmpty)
                XCTAssertEqual(History.pageState(data, reference: b, at: time(6)).notes.first?.0.anchor, later.anchor)
                XCTAssertTrue(History.pageState(data, reference: a, at: time(6)).notes.isEmpty)
            }
            // Winner-only archives have words proving existence, not the missing old original.
            data.fields = []
            data.notes = [.init(id: later.uid, anchor: later.anchor, title: "Future", at: time(5), removedAt: nil)]
            XCTAssertTrue(History.pageState(data, reference: b, at: time(3)).notes.isEmpty)
            XCTAssertTrue(History.pageState(data, reference: a, at: time(3)).notes.isEmpty)
            let attached = try datedOriginalAnchor(2), c = History.Reference(book: "Example", chapter: 2, verse: 2)
            data.attachments = [.init(id: "dated-place", note: first.uid, anchor: attached, at: time(2), removedAt: nil)]
            XCTAssertEqual(History.pageState(data, reference: c, at: time(3)).notes.first?.0.anchor, attached,
                           "with no known original, only the dated attachment can supply the displayed place")
            XCTAssertEqual(actions.note(first.uid)?.anchor, later.anchor)
            XCTAssertFalse(store.mainContext.hasChanges)
        }
    }

    func testHistoricalNoteMetadataUsesItsOwnDatedEvidence() throws {
        let store = container.mainContext, actions = model.actions
        let first = Note(uid: "dated-metadata", anchor: try datedOriginalAnchor(1), createdAt: time(1))
        first.title = "Early title"; first.notebookUID = "early-book"
        let initial = actions.historyField(first)
        let later = Note(uid: first.uid, anchor: try datedOriginalAnchor(3), createdAt: time(5))
        later.title = "Future title"; later.notebookUID = "future-book"; later.deletedAt = time(5)
        later.stateVersion = 1; later.stateChangedAt = time(5); later.stateChangeUID = "future-trash"
        store.insert(first); store.insert(later)
        store.insert(NoteRevision(uid: "r", noteUID: first.uid, parentUID: nil, body: "Earlier words", createdAt: time(1)))
        let oldPlace = NoteAttachment(uid: "old-place", noteUID: first.uid, anchor: try datedOriginalAnchor(2)); oldPlace.createdAt = time(2); oldPlace.deletedAt = time(2.5)
        let futurePlace = NoteAttachment(uid: "future-place", noteUID: first.uid, anchor: try datedOriginalAnchor(4)); futurePlace.createdAt = time(5)
        store.insert(oldPlace); store.insert(futurePlace)
        try store.save()
        // Use exact synthetic observation dates rather than the test's wall clock.
        var data = actions.historySnapshot()
        data.fields = [field("initial", item: first.uid, at: 1, state: initial),
                       field("future", item: first.uid, at: 5, state: actions.historyField(later), parent: "initial")]
        HistoryCache.of(store).clear()
        // Keep the same existing model read path, with dated retained observations in the store.
        for row in actions.fetch(HistoryEvent.self) { store.delete(row) }
        for event in data.fields {
            let row = HistoryEvent(kind: "history-field", itemUID: event.item,
                detail: String(decoding: try JSONEncoder().encode(event.state), as: UTF8.self)); row.uid = event.id; row.at = event.at; store.insert(row)
        }
        try store.save(); model.location = .init(book: "Example", chapter: 2); model.historyMode = .asOf(time(3))
        let dated = try XCTUnwrap(model.notesInChapter().first)
        XCTAssertEqual(dated.anchor, first.anchor)
        XCTAssertEqual(dated.title, "Early title")
        XCTAssertEqual(dated.notebookUID, "early-book")
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 2, start: 1, end: 1).first?.notebookUID, "early-book")
        XCTAssertNil(dated.deletedAt)
        XCTAssertTrue(History.pageState(data, reference: .init(book: "Example", chapter: 2, verse: 2), at: time(3)).notes.isEmpty)
        XCTAssertTrue(History.pageState(data, reference: .init(book: "Example", chapter: 2, verse: 4), at: time(3)).notes.isEmpty)
        XCTAssertTrue(History.pageState(data, reference: .init(book: "Example", chapter: 2), at: time(6)).notes.isEmpty)
        data.fields = []
        let unknown = History.pageState(data, reference: .init(book: "Example", chapter: 2, verse: 1), at: time(3))
        XCTAssertEqual(unknown.notes.first?.0.title, "", "current mutable names cannot be inferred from birth")
        XCTAssertTrue(unknown.unavailable.contains("Earlier note title and lifecycle unavailable"))
    }

    func testOriginalAnchorFollowsCutoffLifecycleAndRefusesAmbiguousBirthCopies() throws {
        let a = try datedOriginalAnchor(1), b = try datedOriginalAnchor(3), attached = try datedOriginalAnchor(2)
        let early = Note(uid: "n", anchor: a, createdAt: time(1))
        early.stateVersion = 2; early.stateChangedAt = time(2); early.stateChangeUID = "restored"
        let later = Note(uid: "n", anchor: b, createdAt: time(5))
        var data = History.Snapshot()
        data.notes = [.init(id: "n", anchor: b, title: "", at: time(5), removedAt: nil)]
        data.revisions = [.init(id: "r", note: "n", parent: nil, merges: [], body: "Earlier words", at: time(1), device: "test")]
        data.fields = [field("restored", item: "n", at: 2, state: model.actions.historyField(early)),
                       field("initial-copy", item: "n", at: 5, state: model.actions.historyField(later))]
        let ref = History.Reference(book: "Example", chapter: 2)
        XCTAssertEqual(History.pageState(data, reference: ref, at: time(6)).notes.first?.0.anchor, a,
                       "known higher-generation lifecycle retains its own original")
        data.fields = []
        data.notes[0].originals = [.init(anchor: a, at: time(1)), .init(anchor: b, at: time(1))]
        XCTAssertTrue(History.pageState(data, reference: ref, at: time(3)).notes.isEmpty, "equal-date ambiguity is not ordered by current metadata")
        data.attachments = [.init(id: "p", note: "n", anchor: attached, at: time(2), removedAt: nil)]
        let shown = History.pageState(data, reference: ref, at: time(3))
        XCTAssertEqual(shown.notes.first?.0.anchor, attached)
        XCTAssertEqual(shown.notes.first?.0.originalAnchorKnown, false)
        XCTAssertTrue(shown.unavailable.contains("Earlier original note place unavailable"))
    }

    func testEligibleRestoredCopyBeatsStaleTombstoneWithoutRetainedFields() throws {
        for reversed in [false, true] {
            let store = try freshContainer(), actions = StudyActions(context: store.mainContext)
            let removed = Note(uid: "n", anchor: try datedOriginalAnchor(1), createdAt: time(1))
            removed.deletedAt = time(3); removed.stateVersion = 1; removed.stateChangedAt = time(3); removed.stateDeleted = true
            let restored = Note(uid: "n", anchor: try datedOriginalAnchor(2), createdAt: time(2))
            restored.stateVersion = 2; restored.stateChangedAt = time(4); restored.stateDeleted = false
            for row in reversed ? [restored, removed] : [removed, restored] { store.mainContext.insert(row) }
            store.mainContext.insert(NoteRevision(uid: "r", noteUID: "n", parentUID: nil, body: "Earlier words", createdAt: time(1)))
            try store.mainContext.save()
            let page = History.pageState(actions.historySnapshot(), reference: .init(book: "Example", chapter: 2), at: time(5))
            XCTAssertEqual(page.notes.first?.0.anchor, restored.anchor)
            XCTAssertNil(page.notes.first?.0.removedAt)
        }
    }

    func testFutureLegacyDeletionDoesNotRideAnEarlierRestoreStamp() throws {
        for (reversed, intendedRemoval) in [(false, false), (true, false), (false, true), (true, true)] {
            let store = try freshContainer(), actions = StudyActions(context: store.mainContext)
            let laterRemoval = Note(uid: "n", anchor: try datedOriginalAnchor(1), createdAt: time(1))
            laterRemoval.deletedAt = time(10); laterRemoval.stateVersion = 2
            laterRemoval.stateChangedAt = time(2); laterRemoval.stateDeleted = intendedRemoval
            let sibling = Note(uid: "n", anchor: try datedOriginalAnchor(2), createdAt: time(2))
            sibling.stateVersion = 1; sibling.stateChangedAt = time(2)
            for row in reversed ? [sibling, laterRemoval] : [laterRemoval, sibling] { store.mainContext.insert(row) }
            store.mainContext.insert(NoteRevision(uid: "r", noteUID: "n", parentUID: nil, body: "Earlier words", createdAt: time(1)))
            try store.mainContext.save()
            let data = actions.historySnapshot(), ref = History.Reference(book: "Example", chapter: 2)
            let before = History.pageState(data, reference: ref, at: time(3))
            if intendedRemoval { XCTAssertTrue(before.notes.isEmpty, "the eligible Trash stamp is earlier removal evidence") }
            else { XCTAssertEqual(before.notes.first?.0.anchor, laterRemoval.anchor) }
            XCTAssertTrue(History.pageState(data, reference: ref, at: time(11)).notes.isEmpty)
        }
    }

    func testNotebookFilingAndUndoRetainResolvedDatedMetadata() throws {
        let actions = model.actions, note = try actions.newNote(datedOriginalAnchor(1), body: "Kept words")
        let one = try actions.notebook(named: "One"), two = try actions.notebook(named: "Two")
        let item = StudyActions.Item(type: "note", uid: note.uid)
        func latestNotebook() -> String? { History.fieldState(actions.historySnapshot(), item: note.uid, at: .distantFuture)?.values["notebook_id"] }
        try actions.file("note", note.uid, in: one)
        XCTAssertEqual(latestNotebook(), one.uid)
        let before = try actions.file([item], in: two)
        XCTAssertEqual(latestNotebook(), two.uid)
        try actions.refile(before)
        XCTAssertEqual(latestNotebook(), one.uid)
        let data = actions.historySnapshot()
        XCTAssertEqual(data.fields.filter { $0.item == note.uid }.count, 4)
        model.location = .init(book: "Example", chapter: 2)
        for event in data.fields where event.item == note.uid {
            model.historyMode = .asOf(event.at)
            XCTAssertEqual(model.notesInChapter().first?.notebookUID ?? "", event.state.values["notebook_id"])
        }
    }

    func testHighlightAssociationHistoryPreservesDistinctWinningLink() throws {
        let actions = model.actions, anchor = try datedOriginalAnchor(1)
        let old = try actions.highlight(anchor, color: "gold"), newer = try actions.highlight(datedOriginalAnchor(2), color: "blue")
        let note = try actions.newNote(anchor, body: "Kept words", highlightUID: old.uid)
        let live = actions.historySnapshot()
        XCTAssertEqual(History.fieldState(live, item: note.uid, at: .distantFuture)?.values["highlight_id"], old.uid)
        try actions.remove(old)
        XCTAssertEqual(History.fieldState(actions.historySnapshot(), item: note.uid, at: .distantFuture)?.values["highlight_id"], "")
        try actions.undo(XCTUnwrap(actions.latestHighlightAction()))
        XCTAssertEqual(History.fieldState(actions.historySnapshot(), item: note.uid, at: .distantFuture)?.values["highlight_id"], old.uid)
        let joined = try actions.newNote(anchor, body: "Second capture")
        _ = try actions.join(joined, .init(title: "", notebookUID: nil, highlightUID: old.uid, tags: []))
        XCTAssertEqual(History.fieldState(actions.historySnapshot(), item: joined.uid, at: .distantFuture)?.values["highlight_id"], old.uid)
        // A stale physical sibling linked to H1 cannot clear the canonical note's H2 link.
        note.highlightUID = newer.uid; note.stateVersion = 2; note.stateChangedAt = .now
        let stale = Note(uid: note.uid, anchor: anchor, createdAt: note.createdAt)
        stale.highlightUID = old.uid; container.mainContext.insert(stale); try container.mainContext.save()
        try actions.remove(old)
        XCTAssertEqual(actions.note(note.uid)?.highlightUID, newer.uid)
        XCTAssertNil(stale.highlightUID)
        XCTAssertEqual(History.fieldState(actions.historySnapshot(), item: note.uid, at: .distantFuture)?.values["highlight_id"], newer.uid)
    }

    func testOversizedOriginalCannotDiscardTrashOrTitleEvidence() throws {
        let actions = model.actions
        var anchor = try datedOriginalAnchor(1)
        anchor.quote = String(repeating: "Invented long quotation. ", count: 7000)
        let note = try actions.newNote(anchor, body: "Kept words")
        try actions.retitle(note, to: "Kept title")
        try actions.trash(note)
        let data = actions.historySnapshot(), state = try XCTUnwrap(History.fieldState(data, item: note.uid, at: .distantFuture))
        XCTAssertEqual(state.values["title"], "Kept title")
        XCTAssertEqual(state.values["removed"], "true")
        XCTAssertNil(state.values["original_anchor"], "oversized optional anchor must not displace lifecycle evidence")
        XCTAssertTrue(History.pageState(data, reference: .init(book: "Example", chapter: 2), at: .distantFuture).notes.isEmpty)
        XCTAssertGreaterThanOrEqual(data.fields.filter { $0.item == note.uid }.count, 3)
    }
    func field(_ id: String, item: String, at: Double, state: History.FieldState, parent: String? = nil) -> History.FieldEvent {
        var state = state; state.predecessor = parent
        return .init(id: id, item: item, at: time(at), state: state)
    }
    func note(_ uid: String, title: String, version: Int, at: Double, removed: Bool) throws -> Note {
        let row = Note(uid: uid, anchor: try anchor(1), createdAt: time(1))
        row.title = title; row.stateVersion = version; row.stateChangedAt = time(at)
        row.stateChangeUID = "change-\(version)"; row.stateDeleted = removed
        row.deletedAt = removed ? time(at) : nil
        return row
    }
    func retain(_ fields: [History.FieldEvent]) throws {
        for field in fields {
            let row = HistoryEvent(kind: "history-field", itemUID: field.item, detail: String(decoding: try JSONEncoder().encode(field.state), as: UTF8.self))
            row.uid = field.id; row.at = field.at; container.mainContext.insert(row)
        }
        try container.mainContext.save()
    }

    func testLaterCaptureCopyDoesNotEraseEarlierAttachedNoteVisibility() throws {
        for reversed in [false, true] {
            let store = try freshContainer(), actions = StudyActions(context: store.mainContext)
            let first = Note(uid: "capture", anchor: noPassage("capture"), createdAt: time(1))
            first.title = "First device"
            let later = Note(uid: first.uid, anchor: first.anchor, createdAt: time(5))
            later.title = "Later current copy"
            for row in reversed ? [later, first] : [first, later] { store.mainContext.insert(row) }
            store.mainContext.insert(NoteRevision(uid: "early-words", noteUID: first.uid, parentUID: nil, body: "Written at t1", createdAt: time(1)))
            store.mainContext.insert(NoteRevision(uid: "later-words", noteUID: first.uid, parentUID: "early-words", body: "Written at t5", createdAt: time(5)))
            let place = NoteAttachment(uid: "place", noteUID: first.uid, anchor: try anchor(2)); place.createdAt = time(2)
            store.mainContext.insert(place); try store.mainContext.save()
            XCTAssertEqual(actions.note(first.uid)?.createdAt, time(5), "current state keeps its physical-copy creation tie break")
            let data = actions.historySnapshot(), ref = History.Reference(book: "Example", chapter: 1, verse: 2)
            let page = History.pageState(data, reference: ref, at: time(3))
            XCTAssertEqual(page.notes.map { $0.0.id }, [first.uid])
            XCTAssertEqual(page.notes.first?.1.body, "Written at t1")
            XCTAssertTrue(History.pageState(data, reference: ref, at: time(1.5)).notes.isEmpty, "the later attachment is not backdated")
            // Archive export can retain only the winning identity. Immutable earlier words
            // and the attachment are independent proof that this same uid existed earlier.
            var archiveLike = data
            archiveLike.notes = [.init(id: later.uid, anchor: later.anchor, title: later.title, at: later.createdAt, removedAt: nil)]
            XCTAssertEqual(History.pageState(archiveLike, reference: ref, at: time(3)).notes.map { $0.0.id }, [first.uid])
            archiveLike.revisions = data.revisions.filter { $0.at > time(3) }
            XCTAssertTrue(History.pageState(archiveLike, reference: ref, at: time(3)).notes.isEmpty, "existence evidence never invents missing earlier words")
            XCTAssertEqual(actions.note(first.uid)?.title, "Later current copy")
            XCTAssertFalse(store.mainContext.hasChanges)
        }
    }

    func testAttachmentProjectionIndexesFieldsOnceAcrossDuplicateGroups() throws {
        let count = 500, place = try anchor(2)
        var data = History.Snapshot()
        let rows = (0..<count).map { field("event-\($0)", item: "attachment-\($0)", at: 2,
            state: .init(family: "attachment", values: ["removed": "true", "state_version": "1", "state_changed_at": "2.0"])) }
        data.attachments = (0..<count).map { .init(id: "attachment-\($0)", note: "note-\($0)", anchor: place, at: time(1), removedAt: nil) }
        data.attachments += data.attachments
        let visits = HistoryFieldVisits()
        // The sequence is the production index input; an accidental scan of data.fields
        // instead would lose the removals, as that unrelated input remains empty here.
        let projected = History.resolvedAttachments(data, at: time(3), fields: CountedHistoryFields(rows: rows, visits: visits))
        XCTAssertEqual(visits.count, count)
        XCTAssertEqual(projected.count, count)
        XCTAssertTrue(projected.allSatisfy { $0.removedAt == time(2) })
        data.fields = rows
        let normal = History.resolvedAttachments(data, at: time(3))
        XCTAssertEqual(normal.map(\.id), projected.map(\.id))
        XCTAssertEqual(normal.map(\.removedAt), projected.map(\.removedAt))
        XCTAssertTrue(History.pageState(data, reference: .init(book: "Unrelated", chapter: 1), at: time(3)).notes.isEmpty)
    }

    func testLaterObservationKeepsCreationEvidenceWithoutBackdatingLifecycle() throws {
        var data = History.Snapshot()
        let origin = noPassage("archive-note")
        data.notes = [.init(id: "n", anchor: origin, title: "Future title", at: time(5), removedAt: time(40))]
        data.revisions = [.init(id: "r", note: "n", parent: nil, merges: [], body: "Earlier words", at: time(2.5), device: "test")]
        data.fields = [field("observed", item: "n", at: 40, state: .init(family: "note",
            values: ["created_at": "1.0", "original_anchor": String(decoding: try JSONEncoder().encode(origin), as: UTF8.self),
                     "removed": "true", "title": "Future title", "state_version": "1", "state_changed_at": "40.0"]))]
        let page = History.pageState(data, reference: .init(resource: origin.resource, book: origin.book, chapter: origin.chapter), at: time(3))
        XCTAssertEqual(page.notes.first?.0.at, time(1))
        XCTAssertEqual(page.notes.first?.0.title, "")
        XCTAssertEqual(page.notes.first?.1.body, "Earlier words")
        XCTAssertTrue(History.pageState(data, reference: .init(resource: origin.resource, book: origin.book, chapter: origin.chapter), at: time(41)).notes.isEmpty)
    }

    func testNoteLifecycleAtCutoffUsesOrderedStateInsteadOfLatestTimestamp() throws {
        let actions = model.actions
        let removed = try note("note", title: "Initial trash", version: 1, at: 10, removed: true)
        let restored = try note("note", title: "Restored", version: 2, at: 20, removed: false)
        let offline = try note("note", title: "Later offline trash", version: 1, at: 30, removed: true)
        container.mainContext.insert(restored); container.mainContext.insert(offline)
        container.mainContext.insert(NoteRevision(uid: "words", noteUID: "note", parentUID: nil, body: "Kept words", createdAt: time(1)))
        try container.mainContext.save()
        let restoredState = actions.historyField(restored)
        XCTAssertEqual(restoredState.values["state_version"], "2")
        XCTAssertEqual(restoredState.values["state_deleted"], "false")
        var data = actions.historySnapshot()
        let fields = [field("trash", item: "note", at: 10, state: actions.historyField(removed)),
                      field("restore", item: "note", at: 20, state: restoredState, parent: "trash"),
                      field("offline", item: "note", at: 30, state: actions.historyField(offline))]
        for events in [fields, Array(fields.reversed())] {
            data.fields = events
            for (at, expected) in [(15.0, []), (25, ["note"]), (35, ["note"])] {
                XCTAssertEqual(History.pageState(data, reference: .init(book: "Example", chapter: 1), at: time(at)).notes.map { $0.0.id }, expected)
            }
            XCTAssertEqual(History.fieldState(data, item: "note", at: time(35))?.values["title"], "Restored")
        }
        XCTAssertEqual(actions.note("note")?.title, "Restored")
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testHistoricalNoteStateUsesAllSchemaTieBreaksAndCausalRetitles() throws {
        let live = try note("same", title: "A", version: 2, at: 10, removed: false)
        let legacyTrash = try note("same", title: "B", version: 2, at: 10, removed: true)
        legacyTrash.stateDeleted = false
        let named = try note("same", title: "Z", version: 2, at: 10, removed: false)
        let newerChange = try note("same", title: "Change ID wins", version: 2, at: 10, removed: false)
        newerChange.stateChangeUID = "zz-change"
        let earlier = try note("same", title: "Earlier clock", version: 2, at: 10.0001, removed: false)
        earlier.stateChangeUID = "z"
        let later = try note("same", title: "Later clock", version: 2, at: 10.0002, removed: false)
        later.stateChangeUID = "a"
        for copies in [[live, legacyTrash], [live, named], [legacyTrash, newerChange], [earlier, later]] {
            let expected = try XCTUnwrap(NoteRows.resolved(copies).first)
            var data = History.Snapshot()
            let events = copies.enumerated().map { field($0.offset == 0 ? "zz-event" : "aa-event", item: "same", at: 20, state: model.actions.historyField($0.element)) }
            for rows in [events, Array(events.reversed())] {
                data.fields = rows
                XCTAssertEqual(History.fieldState(data, item: "same", at: time(30))?.values["title"], expected.title)
                XCTAssertEqual(History.fieldState(data, item: "same", at: time(30))?.values["removed"], String(expected.deletedAt != nil))
            }
        }
        var data = History.Snapshot()
        data.fields = [field("older", item: "same", at: 20, state: model.actions.historyField(named)),
                       field("newer", item: "same", at: 21, state: model.actions.historyField(live), parent: "older")]
        XCTAssertEqual(History.fieldState(data, item: "same", at: time(30))?.values["title"], "A", "a causal retitle supersedes the old metadata tie break")
    }

    func testContinuationNotesAndAttachmentsAppearInAsOfAndVerseStory() throws {
        let actions = model.actions
        let own = try actions.newNote(crossChapter(), body: "Original continuation")
        let unattached = try actions.newNote(noPassage("unplaced-history"), body: "Written before its attachment")
        _ = try actions.attach(unattached, to: crossChapter())
        let data = actions.historySnapshot(), ids = Set([own.uid, unattached.uid])
        for verse in [1, 2] {
            let ref = History.Reference(book: "Example", chapter: 8, verse: verse)
            XCTAssertEqual(Set(History.pageState(data, reference: ref, at: .distantFuture).notes.map { $0.0.id }), ids)
            XCTAssertEqual(Set(History.verseStory(data, reference: ref).filter { $0.kind == "note" }.map(\.item)), ids)
        }
        model.location = .init(book: "Example", chapter: 8); model.historyMode = .asOf(.distantFuture)
        for verse in [1, 2] {
            XCTAssertEqual(Set(model.notesAt(book: "Example", chapter: 8, start: verse, end: verse).map(\.uid)), ids)
        }
        XCTAssertTrue(model.notesAt(book: "Example", chapter: 8, start: 3, end: 3).isEmpty)
        XCTAssertEqual(Set(model.scriptureNotes(book: "Example", chapter: 8).map(\.uid)), ids)
        for ref in [History.Reference(book: "Example", chapter: 8, verse: 3), .init(book: "Example", chapter: 7, verse: 23),
                    .init(resource: "book:other", book: "Example", chapter: 8, verse: 1)] {
            XCTAssertTrue(History.pageState(data, reference: ref, at: .distantFuture).notes.isEmpty)
            XCTAssertTrue(History.verseStory(data, reference: ref).isEmpty)
        }
        XCTAssertEqual(Set(History.pageState(data, reference: .init(book: "Example", chapter: 8), at: .distantFuture).notes.map { $0.0.id }), ids)
    }

    func testAttachmentHistoryResolvesLegacyGroupBeforePairingReservedTail() throws {
        let actions = model.actions
        let parent = Note(uid: "unplaced", anchor: noPassage("unplaced"), createdAt: time(1))
        container.mainContext.insert(parent)
        container.mainContext.insert(NoteRevision(uid: "words", noteUID: parent.uid, parentUID: nil, body: "Before attachment", createdAt: time(1)))
        let reserved = NoteAttachment(uid: "a", noteUID: parent.uid, anchor: try crossChapter())
        reserved.createdAt = time(2)
        let sibling = NoteAttachment(uid: "b", noteUID: parent.uid, anchor: try crossChapter(end: 5))
        sibling.createdAt = time(3)
        let before = actions.historyField(sibling)
        sibling.deletedAt = time(5); sibling.stateVersion = 1; sibling.stateChangedAt = time(5); sibling.stateChangeUID = "removed"
        container.mainContext.insert(reserved); container.mainContext.insert(sibling); try container.mainContext.save()
        var data = actions.historySnapshot()
        data.fields = [field("a-live", item: "a", at: 2, state: actions.historyField(reserved)),
                       field("b-live", item: "b", at: 3, state: before),
                       field("b-removed", item: "b", at: 5, state: actions.historyField(sibling), parent: "b-live")]
        for attachments in [data.attachments, Array(data.attachments.reversed())] {
            data.attachments = attachments
            let ref = History.Reference(book: "Example", chapter: 7, verse: 24)
            XCTAssertEqual(History.pageState(data, reference: ref, at: time(4)).notes.map { $0.0.id }, [parent.uid])
            XCTAssertTrue(History.pageState(data, reference: ref, at: time(6)).notes.isEmpty)
            XCTAssertTrue(History.pageState(data, reference: .init(book: "Example", chapter: 8, verse: 5), at: time(4)).notes.isEmpty)
        }
        XCTAssertTrue(History.verseStory(data, reference: .init(book: "Example", chapter: 8, verse: 5)).isEmpty, "a conflicting tail is never the reserved place")
        XCTAssertEqual(History.verseStory(data, reference: .init(book: "Example", chapter: 8, verse: 1)).map(\.item), [parent.uid], "story retains the note's complete history through its former reserved attachment")
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testTrashCapturesResolvedBaselineAndResolvedAfterStateForEitherSuppliedCopy() throws {
        for useStale in [false, true] {
            let uid = useStale ? "stale-argument" : "canonical-argument"
            let canonical = try note(uid, title: "A", version: 2, at: 20, removed: false)
            let stale = try note(uid, title: "Z", version: 1, at: 10, removed: false)
            container.mainContext.insert(canonical); container.mainContext.insert(stale); try container.mainContext.save()
            try model.actions.trash(useStale ? stale : canonical)
            let data = model.actions.historySnapshot()
            let events = data.fields.filter { $0.item == uid }
            XCTAssertEqual(events.count, 2)
            let baseline = try XCTUnwrap(events.first { $0.state.predecessor == nil })
            let after = try XCTUnwrap(events.first { $0.state.predecessor != nil })
            XCTAssertEqual(baseline.state.values["title"], "A")
            XCTAssertEqual(baseline.state.values["state_version"], "2")
            XCTAssertEqual(after.state.values["title"], model.actions.note(uid)?.title)
            XCTAssertEqual(after.state.values["title"], "Z")
            XCTAssertEqual(after.state.values["state_version"], "3")
            XCTAssertEqual(after.state.values["state_deleted"], "true")
            XCTAssertEqual(try model.actions.noteRows(uid).count, 2)
        }
    }

    func testRetitleCapturesResolvedOrderedStateWhenGivenStaleCopy() throws {
        let canonical = try note("retitle", title: "A", version: 2, at: 20, removed: false)
        let stale = try note("retitle", title: "Z", version: 1, at: 10, removed: false)
        container.mainContext.insert(canonical); container.mainContext.insert(stale); try container.mainContext.save()
        XCTAssertTrue(try model.actions.retitle(stale, to: "New"))
        let events = model.actions.historySnapshot().fields.filter { $0.item == "retitle" }
        XCTAssertEqual(events.first { $0.state.predecessor == nil }?.state.values["title"], "A")
        XCTAssertEqual(events.first { $0.state.predecessor != nil }?.state.values["title"], "New")
        XCTAssertTrue(events.allSatisfy { $0.state.values["state_version"] == "2" && $0.state.values["state_deleted"] == "false" })
        XCTAssertEqual(try model.actions.noteRows("retitle").map(\.title), ["New", "New"])
    }

    func testRetitleSupersedesEveryObservedConcurrentFieldHead() throws {
        let first = try note("retitle-heads", title: "Z", version: 0, at: 10, removed: false)
        let other = try note("retitle-heads", title: "Y", version: 0, at: 10, removed: false)
        container.mainContext.insert(first); container.mainContext.insert(other)
        container.mainContext.insert(NoteRevision(uid: "r", noteUID: first.uid, parentUID: nil, body: "Kept words", createdAt: time(1)))
        try retain([field("z-head", item: first.uid, at: 10, state: model.actions.historyField(first)),
                    field("y-head", item: first.uid, at: 20, state: model.actions.historyField(other))])
        XCTAssertTrue(try model.actions.retitle(other, to: "A"))
        var data = model.actions.historySnapshot()
        let latest = try XCTUnwrap(data.fields.max { $0.at < $1.at })
        XCTAssertEqual(Set(latest.state.parents), ["z-head", "y-head"])
        for fields in [data.fields, Array(data.fields.reversed())] {
            data.fields = fields
            XCTAssertEqual(History.fieldState(data, item: first.uid, at: .distantFuture)?.values["title"], "A")
            XCTAssertEqual(History.pageState(data, reference: .init(book: "Example", chapter: 1), at: .distantFuture).notes.first?.0.title, "A")
        }
    }

    func testLegacyNoteFieldsGainOrderedEvidenceOnlyFromNow() throws {
        let live = try note("upgrade", title: "Restored", version: 2, at: 20, removed: false)
        container.mainContext.insert(live)
        container.mainContext.insert(NoteRevision(uid: "r", noteUID: live.uid, parentUID: nil, body: "Kept words", createdAt: time(1)))
        try retain([field("old-restore", item: live.uid, at: 20, state: .init(family: "note", values: ["removed": "false", "title": "Restored"])),
                    field("old-trash", item: live.uid, at: 30, state: .init(family: "note", values: ["removed": "true", "title": "Offline trash"]))])
        let observed = Date.now
        try model.actions.observeHistoryFields()
        let data = model.actions.historySnapshot(), fields = data.fields.filter { $0.item == live.uid }
        XCTAssertEqual(fields.count, 3)
        XCTAssertTrue(fields.contains { $0.at >= observed && $0.state.values["state_version"] == "2" })
        XCTAssertEqual(History.pageState(data, reference: .init(book: "Example", chapter: 1), at: .distantFuture).notes.map { $0.0.id }, [live.uid])
        let earlier = History.pageState(data, reference: .init(book: "Example", chapter: 1), at: time(35))
        XCTAssertTrue(earlier.unavailable.contains("Earlier ordered note lifecycle unavailable"))
        XCTAssertNil(History.fieldState(data, item: live.uid, at: time(35))?.values["state_version"])
        try model.actions.observeHistoryFields()
        XCTAssertEqual(model.actions.historySnapshot().fields.filter { $0.item == live.uid }.count, 3)
    }

    func testDatedNoteListDoesNotReuseRemovedAttachmentFromAnotherLivePlace() throws {
        let note = try model.actions.newNote(noPassage("list-places"), body: "Two places")
        let former = try model.actions.attach(note, to: crossChapter())
        let page = try XCTUnwrap(library.chapter("Example", 7))
        _ = try model.actions.attach(note, to: StudyActions.anchor(in: page, start: 22, end: 22))
        try model.actions.detach(former)
        model.location = .init(book: "Example", chapter: 7); model.historyMode = .asOf(.distantFuture)
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 7, start: 22, end: 22).map(\.uid), [note.uid])
        XCTAssertTrue(model.notesAt(book: "Example", chapter: 7, start: 24, end: 24).isEmpty)
    }
}
