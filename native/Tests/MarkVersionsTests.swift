import SwiftData
import XCTest

/// Lane N2 (docs/lanes/n2-writing-pieces.md › "Highlights kept when removed"): a highlight is never
/// deleted; each change is a version; old builds' changes are adopted; rows follow their newest head.
/// Synthetic text only (ModelTests' exampleSource).
@MainActor
final class MarkVersionsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-markversions-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.loadChapter()
    }

    func anchor(_ verse: Int, _ start: Int? = nil, _ end: Int? = nil) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse, startOffset: start, endOffset: end)
    }

    func rows(_ uid: String) -> [Mark] { actions.allMarkRows().filter { $0.uid == uid } }

    /// Highlight, remove, Undo: one row, `removedAt` nil again, three versions in one chain.
    func testRemovingAndUndoingKeepsOneRowAndAVersionChain() throws {
        let mark = try actions.highlight(anchor(2), color: "gold")
        try actions.remove(mark)
        XCTAssertEqual(rows(mark.uid).count, 1, "the highlight was deleted")
        XCTAssertNotNil(mark.removedAt)
        XCTAssertTrue(actions.liveMarks().isEmpty, "a removed highlight is shown")
        XCTAssertTrue(actions.marks(on: try anchor(2)).isEmpty)
        try actions.undo(try XCTUnwrap(actions.latestHighlightAction()))
        XCTAssertEqual(rows(mark.uid).count, 1, "Undo made a second row")
        XCTAssertNil(mark.removedAt)
        let versions = actions.markVersions(of: mark.uid)
        XCTAssertEqual(versions.count, 3)
        XCTAssertEqual(versions.filter(\.removed).count, 1)
        XCTAssertEqual(MarkVersions.heads(versions).count, 1, "one chain")
        XCTAssertEqual(mark.builtFrom, mark.snapshotHash)
    }

    /// A removed highlight isn't restyled by highlighting the same words again: a new mark is made.
    func testARemovedHighlightIsNeverRestyled() throws {
        let first = try actions.highlight(anchor(4), color: "gold")
        try actions.remove(first)
        let second = try actions.highlight(anchor(4), color: "blue")
        XCTAssertNotEqual(second.uid, first.uid)
        XCTAssertEqual(first.color, "gold", "the removed highlight was restyled")
        XCTAssertEqual(actions.liveMarks().map(\.uid), [second.uid])
    }

    /// Erasing the middle of a highlight: the first part keeps its id with a new version, the second
    /// part's first version names the highlight it was cut from; erasing a whole one tombstones it.
    func testErasingVersionsWhatIsLeftAndTombstonesWhatGoes() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let whole = try actions.highlight(anchor(4), color: "gold")
        try actions.erase(try anchor(4, 5, 9), in: chapter)
        let live = actions.liveMarks().sorted { $0.startOffset < $1.startOffset }
        XCTAssertEqual(live.count, 2)
        XCTAssertEqual(live.first?.uid, whole.uid)
        let cut = try XCTUnwrap(live.last)
        XCTAssertEqual(actions.markVersions(of: cut.uid).first?.sourceMarkUID, whole.uid)
        let other = try actions.highlight(anchor(2), color: "green")
        try actions.erase(try anchor(2), in: chapter)
        XCTAssertNotNil(other.removedAt, "erased whole, it was deleted instead of kept")
        XCTAssertEqual(rows(other.uid).count, 1)
    }

    /// A change an older build made to a row (its fields no longer match `builtFrom`) is adopted as a
    /// version, once, whatever runs it again; a row made before N2 (no `builtFrom`) is never adopted.
    func testAnOlderBuildsChangeIsAdoptedOnce() throws {
        let mark = try actions.highlight(anchor(1), color: "gold")
        mark.color = "rose"  // as an older build writes it: no version, builtFrom untouched
        mark.updatedAt = .now
        try container.mainContext.save()
        XCTAssertEqual(try actions.reconcileMarks(), 1)
        XCTAssertEqual(try actions.reconcileMarks(), 0, "adopted twice")
        let adopted = actions.markVersions(of: mark.uid).filter(\.adopted)
        XCTAssertEqual(adopted.count, 1)
        XCTAssertEqual(MarkVersions.snapshot(adopted[0].snapshot)?.color, "rose")
        XCTAssertEqual(mark.color, "rose", "the older build's change was lost")
        XCTAssertEqual(mark.builtFrom, mark.snapshotHash)

        let old = Mark(anchor: try anchor(2), color: "green")  // made before N2
        container.mainContext.insert(old)
        try container.mainContext.save()
        XCTAssertEqual(try actions.reconcileMarks(), 0)
        XCTAssertTrue(actions.markVersions(of: old.uid).isEmpty, "a pre-N2 row was adopted")
    }

    /// Versions another device wrote arrive before the row catches up: the row is set from the newest
    /// head, removed or not, and stays one row.
    func testTheRowFollowsItsNewestHead() throws {
        let mark = try actions.highlight(anchor(2), color: "gold")
        let head = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        var snap = MarkSnapshot(mark)
        snap.color = "blue"
        snap.updatedAt = .now.addingTimeInterval(60)
        container.mainContext.insert(MarkVersion(markUID: mark.uid, baseUID: head.uid, merges: [], snapshot: MarkVersions.canonical(snap),
                                                 removed: true, createdAt: .now.addingTimeInterval(60), device: "iPad"))
        try container.mainContext.save()
        XCTAssertEqual(try actions.reconcileMarks(), 1)
        XCTAssertEqual(mark.color, "blue")
        XCTAssertNotNil(mark.removedAt, "the other device's removal didn't reach the row")
        XCTAssertEqual(rows(mark.uid).count, 1)
    }

    /// Removed on one device while another, not yet hearing of it, restyles it: removed either way the
    /// two arrive, the restyle kept in its fields; a restore after the removal brings it back.
    func testAConcurrentChangeNeverBringsBackARemovedHighlight() throws {
        for removalIsNewer in [false, true] {
            let mark = try actions.highlight(anchor(removalIsNewer ? 1 : 2), color: "gold")
            let base = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
            var restyled = MarkSnapshot(mark)
            restyled.color = "blue"
            let (tRemove, tRestyle) = removalIsNewer ? (120.0, 60.0) : (60.0, 120.0)
            container.mainContext.insert(MarkVersion(markUID: mark.uid, baseUID: base.uid, merges: [], snapshot: base.snapshot, removed: true,
                                                     createdAt: .now.addingTimeInterval(tRemove), device: "Mac"))
            container.mainContext.insert(MarkVersion(markUID: mark.uid, baseUID: base.uid, merges: [], snapshot: MarkVersions.canonical(restyled),
                                                     removed: false, createdAt: .now.addingTimeInterval(tRestyle), device: "iPad"))
            try container.mainContext.save()
            try actions.reconcileMarks()
            XCTAssertNotNil(mark.removedAt, "a concurrent restyle brought it back (removal newer: \(removalIsNewer))")
            try actions.restoreRemoved(mark)
            try actions.reconcileMarks()
            XCTAssertNil(mark.removedAt, "an explicit restore didn't bring it back")
        }
    }

    func restored(_ data: Data) throws -> StudyActions {
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        keep.append(fresh)
        return StudyActions(context: fresh.mainContext)
    }
    var keep: [ModelContainer] = []

    /// Filed in a notebook (a change that once wrote no version): kept through a restore and the
    /// reconcile after it, not set back to the older version.
    func testFilingAHighlightSurvivesARestore() throws {
        let mark = try actions.highlight(anchor(2), color: "gold")
        let notebook = Notebook(name: "Grace")
        container.mainContext.insert(notebook)
        try container.mainContext.save()
        _ = try actions.file([.init(type: "highlight", uid: mark.uid)], in: notebook)
        let back = try restored(StudyExport.data(container.mainContext))
        try back.reconcileMarks()
        XCTAssertEqual(back.markRow(mark.uid)?.notebookUID, notebook.uid, "the restore set the highlight back out of its notebook")
    }

    /// A note linked to a highlight another device removed: the archive restores (the web restore's
    /// check passes, no link to a missing highlight) and the link comes back with the removed highlight.
    func testANoteLinkedToARemovedHighlightRestores() throws {
        let mark = try actions.highlight(anchor(2), color: "gold")
        let note = try actions.newNote(anchor(2), body: "On it", highlightUID: mark.uid)
        let head = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        container.mainContext.insert(MarkVersion(markUID: mark.uid, baseUID: head.uid, merges: [], snapshot: head.snapshot, removed: true,
                                                 createdAt: .now.addingTimeInterval(60), device: "iPad"))
        try container.mainContext.save()
        try actions.reconcileMarks()
        XCTAssertNotNil(mark.removedAt)
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertTrue((archive["notes"] as? [[String: Any]])?.first { $0["id"] as? String == note.uid }?["highlight_id"] is NSNull)
        let back = try restored(data)
        XCTAssertEqual(back.note(note.uid)?.highlightUID, mark.uid)
    }

    /// Another device's removal arrives before its row: a recolour here doesn't take it over, so the
    /// highlight ends removed (only a restore brings it back).
    func testARecolourBeforeTheRowCatchesUpDoesntUndoARemoval() throws {
        let mark = try actions.highlight(anchor(4), color: "gold")
        let head = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        container.mainContext.insert(MarkVersion(markUID: mark.uid, baseUID: head.uid, merges: [], snapshot: head.snapshot, removed: true,
                                                 createdAt: .now, device: "iPad"))
        try container.mainContext.save()
        XCTAssertNil(mark.removedAt, "the row hasn't caught up yet")
        _ = try actions.highlight(anchor(4), color: "blue")
        try actions.reconcileMarks()
        XCTAssertNotNil(mark.removedAt, "an ordinary recolour brought the removed highlight back")
    }

    /// A highlight an older build deleted outright keeps its versions: it goes out with the backup
    /// as removed, a restore keeps it removed, and Claude's restoreHighlight brings it back.
    func testAHighlightAnOlderBuildDeletedCanComeBack() throws {
        let mark = try actions.highlight(anchor(2), color: "green")
        let uid = mark.uid
        container.mainContext.delete(mark)  // as 0.111 removes a highlight
        try container.mainContext.save()
        XCTAssertEqual(actions.orphanMarks().map(\.snapshot.uid), [uid])
        let back = try restored(StudyExport.data(container.mainContext))
        XCTAssertNotNil(back.markRow(uid)?.removedAt, "a restore lost it or showed it")
        XCTAssertNotNil(try actions.restoreOrphan(uid))
        XCTAssertEqual(actions.liveMarks().map(\.uid), [uid])
    }

    /// The single highlight's File in (the one-item overload) keeps a verified restore whole.
    func testFilingOneHighlightSurvivesAVerifiedRestore() throws {
        let mark = try actions.highlight(anchor(2), color: "gold")
        let notebook = Notebook(name: "Grace")
        container.mainContext.insert(notebook)
        try container.mainContext.save()
        try actions.file("highlight", mark.uid, in: notebook)
        let back = try restored(StudyExport.data(container.mainContext))
        XCTAssertEqual(back.markRow(mark.uid)?.notebookUID, notebook.uid)
    }

    /// The row and its marker arrived before the version it was built from, beside another device's
    /// removal: a recolour here still doesn't take the removal over.
    func testARecolourWithoutItsSeenVersionDoesntUndoARemoval() throws {
        let mark = try actions.highlight(anchor(2), color: "gold")
        let head = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        container.mainContext.insert(MarkVersion(markUID: mark.uid, baseUID: head.uid, merges: [], snapshot: head.snapshot, removed: true,
                                                 createdAt: .now, device: "iPad"))
        mark.builtFrom = "a version that hasn't arrived"
        try container.mainContext.save()
        _ = try actions.highlight(anchor(2), color: "blue")
        try actions.reconcileMarks()
        XCTAssertNotNil(mark.removedAt, "a recolour without its seen version brought the removed highlight back")
    }

    /// A highlight brought in from an archive made before N2 (no versions) gets its first version in
    /// the import, so if an older build deletes it later it can still come back.
    func testAHighlightImportedFromAnOldArchiveCanComeBackAfterAnOlderBuildDeletesIt() throws {
        let made = try actions.highlight(anchor(4), color: "green")
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(container.mainContext)) as? [String: Any])
        archive["mark_versions"] = nil
        archive["highlights"] = (archive["highlights"] as? [[String: Any]])?.map { row -> [String: Any] in var r = row; r["built_from"] = nil; return r }
        let old = try JSONSerialization.data(withJSONObject: archive)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        keep.append(fresh)
        _ = try WebImport.run(old, context: fresh.mainContext, library: library)
        let there = StudyActions(context: fresh.mainContext)
        XCTAssertFalse(there.markVersions(of: made.uid).isEmpty, "imported without a version")
        fresh.mainContext.delete(try XCTUnwrap(there.markRow(made.uid)))  // an older build deletes it
        try fresh.mainContext.save()
        XCTAssertNotNil(try there.restoreOrphan(made.uid))
        XCTAssertEqual(there.liveMarks().map(\.uid), [made.uid])
    }

    /// Every highlight gets a first version, the same on every device, once.
    func testEveryHighlightGetsAFirstVersionOnce() throws {
        let old = Mark(anchor: try anchor(1), color: "gold")  // made before N2
        container.mainContext.insert(old)
        try container.mainContext.save()
        XCTAssertEqual(try actions.ensureFirstVersions(), 1)
        XCTAssertEqual(try actions.ensureFirstVersions(), 0)
        XCTAssertEqual(old.builtFrom, old.snapshotHash)
    }

    /// The archive keeps a removed, tagged highlight out of `highlights` (the web restore's) and brings
    /// it back removed, with its tag and its versions, into a fresh study.
    func testARemovedTaggedHighlightRoundTripsThroughTheArchive() throws {
        let mark = try actions.highlight(anchor(2), color: "gold")
        let tag = Tag(name: "promise")
        container.mainContext.insert(tag)
        container.mainContext.insert(Filing(itemType: "highlight", itemUID: mark.uid, tagUID: tag.uid))
        try container.mainContext.save()
        try actions.remove(mark)
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertTrue((archive["highlights"] as? [[String: Any]] ?? []).isEmpty, "a removed highlight in highlights")
        XCTAssertEqual((archive["removed_highlights"] as? [[String: Any]])?.map { $0["id"] as? String }, [mark.uid])
        XCTAssertEqual((archive["mark_versions"] as? [[String: Any]])?.count, 2)

        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, library: library)
        let back = StudyActions(context: fresh.mainContext)
        XCTAssertTrue(back.liveMarks().isEmpty, "it came back shown")
        let row = try XCTUnwrap(back.markRow(mark.uid))
        XCTAssertNotNil(row.removedAt)
        XCTAssertEqual(back.markVersions(of: mark.uid).count, 2)
        XCTAssertEqual(back.fetch(Filing.self).filter { $0.itemUID == mark.uid && $0.removedAt == nil }.map(\.tagUID), [tag.uid])
    }
}
