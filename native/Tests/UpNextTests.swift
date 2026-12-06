import SwiftData
import XCTest

/// Up next (lane reshelving, docs/lanes/reshelving.md › Data safety and Proof): one copy per device
/// per work, written only by that device; the highest generation decides, a tie favours on; clocks
/// play no part; nothing is deleted; the archive keeps one row per (uid, device) and an import only
/// inserts. Every value here is synthetic.
@MainActor
final class UpNextTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    let mac = "device-mac", iPad = "device-ipad"

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
    }

    func entries(_ context: ModelContext? = nil) throws -> [UpNextEntry] {
        try (context ?? container.mainContext).fetch(FetchDescriptor<UpNextEntry>())
    }

    @discardableResult
    func put(_ uid: String, _ device: String, _ generation: Int, _ on: Bool, at: Date = .now, in context: ModelContext? = nil) -> UpNextEntry {
        let entry = UpNextEntry(uid: uid, device: device, generation: generation, onList: on, title: "Synthetic \(uid)", changedAt: at)
        (context ?? container.mainContext).insert(entry)
        return entry
    }

    // MARK: Two devices

    func testEachDeviceWritesOnlyItsOwnCopyAndALaterChangeWins() throws {
        XCTAssertFalse(actions.isOnUpNext(["book:x"]), "no copies, not on")
        XCTAssertTrue(try actions.addToUpNext("book:x", title: "A made-up book", deviceID: mac))
        XCTAssertTrue(actions.isOnUpNext(["book:x"]))
        // The iPad, having received the Mac's copy, takes it off: its own copy, one past the Mac's.
        XCTAssertTrue(try actions.removeFromUpNext("book:x", deviceID: iPad))
        XCTAssertFalse(actions.isOnUpNext(["book:x"]))
        let macCopy = try XCTUnwrap(try entries().first { $0.device == mac })
        XCTAssertEqual([macCopy.generation, macCopy.onList ? 1 : 0], [1, 1], "the iPad never wrote the Mac's copy")
        XCTAssertEqual(try entries().first { $0.device == iPad }?.generation, 2)
        XCTAssertEqual(try entries().first { $0.device == iPad }?.title, "A made-up book", "the title carries over")
        // Back on from the Mac: its own copy updated, past the iPad's.
        XCTAssertTrue(try actions.addToUpNext("book:x", title: "A made-up book", deviceID: mac))
        XCTAssertTrue(actions.isOnUpNext(["book:x"]))
        XCTAssertEqual(try entries().count, 2, "one copy per device, updated in place")
        XCTAssertEqual(macCopy.generation, 3)
        XCTAssertEqual(actions.fetch(HistoryEvent.self).filter { $0.kind.hasPrefix("up-next-") }.count, 3, "each change logged")
    }

    func testClocksPlayNoPartWhicheverWayTheyAreSkewedOrCopiesArrive() throws {
        let now = Date.now
        for (macAt, iPadAt) in [(now.addingTimeInterval(3600), now), (now.addingTimeInterval(-3600), now), (now, now)] {
            // Offline on both: the Mac adds and removes (generation 2), the iPad adds (generation 1).
            let a = UpNextEntry(uid: "book:x", device: mac, generation: 2, onList: false, title: "", changedAt: macAt)
            let b = UpNextEntry(uid: "book:x", device: iPad, generation: 1, onList: true, title: "", changedAt: iPadAt)
            XCTAssertFalse(UpNext.isOn([a, b])); XCTAssertFalse(UpNext.isOn([b, a]), "either arrival order")
        }
        // Codex's case: the Mac, 5 minutes fast, adds; the iPad, having received it, removes later.
        put("book:y", mac, 1, true, at: now.addingTimeInterval(300))
        try container.mainContext.save()
        XCTAssertTrue(try actions.removeFromUpNext("book:y", deviceID: iPad))
        XCTAssertFalse(actions.isOnUpNext(["book:y"]), "the removal carries the higher generation")
        // And a re-add on the Mac after the removal it has seen wins, whatever the clocks say.
        XCTAssertTrue(try actions.addToUpNext("book:y", title: "Y", deviceID: mac))
        XCTAssertTrue(actions.isOnUpNext(["book:y"]))
    }

    func testEqualGenerationsFavourOn() throws {
        put("book:x", mac, 2, true); put("book:x", iPad, 2, false)
        try container.mainContext.save()
        XCTAssertTrue(actions.isOnUpNext(["book:x"]))
        XCTAssertEqual(actions.upNextWorks { $0 }.keys.sorted(), ["book:x"])
        XCTAssertFalse(try actions.addToUpNext("book:x", title: "X", deviceID: iPad), "on already: nothing written")
        XCTAssertTrue(try actions.removeFromUpNext("book:x", deviceID: iPad), "one tap redoes the lost removal")
        XCTAssertEqual(try entries().first { $0.device == iPad }?.generation, 3)
        XCTAssertFalse(actions.isOnUpNext(["book:x"]))
    }

    // MARK: Editions

    func testAnEntryUnderAnIdThatBecameAnAliasIsStillRemovableThroughTheWork() throws {
        // Put on through his vault's copy before the edition map knew it as the classic's.
        put("vault:A made-up treatise", mac, 1, true)
        try container.mainContext.save()
        let workID = { (id: String) in id == "vault:A made-up treatise" ? "book:made-up" : id }
        XCTAssertTrue(actions.isOnUpNext(["book:made-up", "vault:A made-up treatise"]))
        XCTAssertEqual(actions.upNextWorks(workID: workID).keys.sorted(), ["book:made-up"])
        XCTAssertTrue(try actions.removeFromUpNext("book:made-up", copies: ["vault:A made-up treatise"], deviceID: mac))
        XCTAssertFalse(actions.isOnUpNext(["book:made-up", "vault:A made-up treatise"]))
        XCTAssertTrue(actions.upNextWorks(workID: workID).isEmpty)
        let written = try XCTUnwrap(try entries().first { $0.uid == "book:made-up" })
        XCTAssertEqual([written.generation], [2], "written under the Work id, past the alias's copy")
        XCTAssertEqual(try entries().first { $0.uid == "vault:A made-up treatise" }?.onList, true, "the old copy is never touched")
        XCTAssertEqual(written.title, "Synthetic vault:A made-up treatise")
    }

    // MARK: Writes only when it changes; never deletes

    func testRemovalWritesOnlyWhenOnAndNothingIsEverDeleted() throws {
        XCTAssertFalse(try actions.removeFromUpNext("book:x", deviceID: mac))
        XCTAssertTrue(try entries().isEmpty, "not on: nothing written")
        XCTAssertTrue(try actions.addToUpNext("book:x", title: "X", deviceID: mac))
        XCTAssertFalse(try actions.addToUpNext("book:x", title: "X", deviceID: mac))
        XCTAssertEqual(try entries().map(\.generation), [1])
        for _ in 0..<3 {
            XCTAssertTrue(try actions.removeFromUpNext("book:x", deviceID: mac))
            XCTAssertTrue(try actions.addToUpNext("book:x", title: "X", deviceID: mac))
        }
        XCTAssertEqual(try entries().count, 1, "removals are copies with onList false, never deletions")
        XCTAssertEqual(try entries().first?.generation, 7)
        var gated = actions!
        gated.historyMutation = { false }
        XCTAssertThrowsError(try gated.removeFromUpNext("book:x", deviceID: mac), "Back to Now first")
        XCTAssertTrue(actions.isOnUpNext(["book:x"]))
    }

    // MARK: The archive

    /// (book:x, Mac, 2, on), (book:x, iPad, 3, off) and a second (book:x, iPad, 3, off).
    func archivedStore() throws -> Data {
        put("book:x", mac, 2, true); put("book:x", iPad, 3, false); put("book:x", iPad, 3, false)
        try container.mainContext.save()
        return try StudyExport.data(container.mainContext)
    }

    func testTheArchiveHasOneRowPerDeviceAndPassesPreviewAndVerifiedRestore() throws {
        let data = try archivedStore()
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap(archive["up_next"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2, "the duplicate pair exports once")
        XCTAssertEqual(Set(rows.map { $0.keys.sorted() }), [["changed_at", "device", "generation", "on_list", "title", "uid"]])
        XCTAssertNoThrow(try WebImport.validateRestoreSections(data))
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(fresh) {} }
        let preview = try WebImport.preview(data, context: fresh.mainContext)
        XCTAssertEqual(preview.added.filter { $0.section == "up_next" }.count, 2)
        XCTAssertTrue(preview.canRestoreFresh)
        _ = try WebImport.run(data, context: fresh.mainContext, mode: .verifiedFreshRestore)
        XCTAssertNoThrow(try WebImport.verifyRestored(data, context: fresh.mainContext))
        XCTAssertEqual(try entries(fresh.mainContext).count, 2)
        XCTAssertFalse(StudyActions(context: fresh.mainContext).isOnUpNext(["book:x"]), "the iPad's removal still wins")
        // A study holding an Up next entry isn't fresh.
        XCTAssertFalse(try WebImport.freshRestoreIsEmpty(fresh.mainContext))
    }

    func testAdditiveImportOnlyInsertsAndAStaleArchiveBringsNothingBack() throws {
        let data = try archivedStore()
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(other) {} }
        // Here: the iPad's copy is newer than the archive's, the Mac's older.
        let iPadHere = put("book:x", iPad, 5, false, in: other.mainContext)
        let macHere = put("book:x", mac, 1, false, in: other.mainContext)
        try other.mainContext.save()
        _ = try WebImport.run(data, context: other.mainContext)
        let after = try entries(other.mainContext)
        XCTAssertEqual(after.count, 3, "only the Mac's newer row came in, as a new record")
        XCTAssertEqual([iPadHere.generation, macHere.generation], [5, 1], "no record here was changed")
        XCTAssertFalse(iPadHere.onList || macHere.onList)
        XCTAssertEqual(after.filter { $0.device == mac }.map(\.generation).sorted(), [1, 2])
        XCTAssertFalse(StudyActions(context: other.mainContext).isOnUpNext(["book:x"]), "the iPad's generation 5 still decides")
        // The same (now stale) archive again: nothing.
        _ = try WebImport.run(data, context: other.mainContext)
        XCTAssertEqual(try entries(other.mainContext).count, 3)
        // An unreadable row refuses the import.
        var bad = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        bad["up_next"] = [["uid": "book:z", "device": mac, "generation": "two", "on_list": true, "title": "", "changed_at": "2026-11-05T12:00:00Z"]]
        XCTAssertThrowsError(try WebImport.run(try JSONSerialization.data(withJSONObject: bad), context: other.mainContext))
        // Two rows for one pair refuse the preview and the verified restore (an archive never has them).
        var twice = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let row = try XCTUnwrap((twice["up_next"] as? [[String: Any]])?.first)
        twice["up_next"] = [row, row]
        XCTAssertThrowsError(try WebImport.validateRestoreSections(try JSONSerialization.data(withJSONObject: twice)))
    }

    // MARK: The schema upgrade

    /// A study made before Up next (the schema without UpNextEntry) opens with it, every note,
    /// revision, highlight and drawing kept.
    func testAStudyFromBeforeUpNextOpensWithEverythingKept() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-upnext-migrate-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        let before = Schema(StudySchema.models.filter { ObjectIdentifier($0) != ObjectIdentifier(UpNextEntry.self) })
        XCTAssertEqual(before.entities.count + 1, Schema(StudySchema.models).entities.count)
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        var counts: [Int] = []
        func count(_ context: ModelContext) throws -> [Int] {
            [try context.fetchCount(FetchDescriptor<Note>()), try context.fetchCount(FetchDescriptor<NoteRevision>()),
             try context.fetchCount(FetchDescriptor<Mark>()), try context.fetchCount(FetchDescriptor<Drawing>())]
        }
        do {
            let old = try ModelContainer(for: before, configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
            defer { withExtendedLifetime(old) {} }
            let oldActions = StudyActions(context: old.mainContext)
            let note = try oldActions.newNote(try StudyActions.anchor(in: chapter, start: 1, end: 1), body: "Written before Up next")
            _ = try oldActions.edit(note, from: oldActions.current(note), body: "Edited before Up next")
            _ = try oldActions.highlight(try StudyActions.anchor(in: chapter, start: 2, end: 2), color: "gold")
            old.mainContext.insert(Drawing(data: Data(#"{"v":1,"width":100,"height":100,"strokes":[]}"#.utf8)))
            try old.mainContext.save()
            counts = try count(old.mainContext)
            Store.recordSchema(url, schema: before)
        }
        XCTAssertEqual(counts.map { $0 > 0 }, [true, true, true, true])
        let (opened, _, problem) = Store.makeContainer(folder: folder)
        defer { withExtendedLifetime(opened) {} }
        XCTAssertNil(problem)
        XCTAssertEqual(try count(opened.mainContext), counts, "every note, revision, highlight and drawing kept")
        let now = StudyActions(context: opened.mainContext)
        XCTAssertTrue(try now.addToUpNext("book:x", title: "X", deviceID: mac))
        XCTAssertTrue(now.isOnUpNext(["book:x"]))
    }
}

/// Up next through Claude's ops on a made-up shelf whose classic book has a copy in a made-up vault
/// (BookLaneTests' files): an op given an edition's id keys the work, and finishBook takes the work
/// off Up next even when the entry is on the classic id and the place only on the vault's copy.
@MainActor
final class UpNextOpsTests: XCTestCase {
    var folder: URL!
    var container: ModelContainer!
    var defaults: UserDefaults!
    var saved: [String: Any] = [:]
    let classic = Reading.BookID(kind: .classic, id: "made-up")
    let vaultCopy = Reading.BookID(kind: .vault, id: "A made-up treatise (An Author)")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-upnext-ops-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try LibraryTabTests.makeBooks(in: folder)
        try LibraryTabTests.makeLibrary(in: folder)
        try BookLaneTests.makeVault(in: folder)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defaults = UserDefaults(suiteName: "wol-upnext-ops-\(UUID().uuidString)")
        for key in BookLaneTests.keys {
            if let v = UserDefaults.standard.object(forKey: key) { saved[key] = v }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() async throws {
        for key in BookLaneTests.keys {
            if let v = saved[key] { UserDefaults.standard.set(v, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    func makeModel() throws -> AppModel {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let empty = folder.appending(path: "none")
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             vault: VaultData(folder: folder), openLibrary: OpenLibrary(folder: folder),
                             sermons: Sermons(folder: empty), classicBooks: Books(folder: folder))
        model.location = .init(book: "Example", chapter: 1)
        model.catalogCache = Catalog.build(shelf: model.shelf, library: model.openLibrary, facsimiles: Facsimiles(folder: empty),
                                           traditions: LibraryTabTests.traditions)
        return model
    }

    func run(_ ops: [[String: Any]], _ model: AppModel, dryRun: Bool = false) -> ClaudeOps.Report {
        var file: [String: Any] = ["id": "upnext-\(UUID().uuidString)", "model": "claude-opus-5-5", "request": "Up next", "ops": ops]
        if dryRun { file["dryRun"] = true }
        return ClaudeOps.run(file, name: "test", model: model)
    }

    func testAnOpGivenAnEditionsIdKeysTheWorkAndFinishBookTakesItOff() throws {
        let model = try makeModel()
        XCTAssertEqual(model.workID(vaultCopy.resource), classic.resource, "the made-up vault copy is the classic's edition")
        let preview = run([["op": "upNext", "work": vaultCopy.resource]], model, dryRun: true)
        XCTAssertEqual(preview.outcomes.map(\.status), ["would"], "\(preview.problems)")
        XCTAssertTrue(model.actions.upNextCopies([classic.resource, vaultCopy.resource]).isEmpty, "a dry run writes nothing")
        let added = run([["op": "upNext", "work": vaultCopy.resource]], model)
        XCTAssertEqual(added.outcomes.map(\.status), ["did"], "\(added.problems)")
        let entry = try XCTUnwrap(model.actions.upNextCopies([classic.resource, vaultCopy.resource]).first)
        XCTAssertEqual(entry.uid, classic.resource, "kept under the Work id")
        XCTAssertEqual(entry.device, Device.id)
        XCTAssertEqual(run([["op": "upNext", "work": classic.resource, "on": true]], model).outcomes.map(\.status), ["skip"])
        // The place is only on the vault's copy; Finished through the classic still takes it off.
        container.mainContext.insert(ReadingPlace(uid: vaultCopy.resource, key: "03 Books/A made-up treatise (An Author)/01.md", number: 1, paragraph: 1, title: "One"))
        try container.mainContext.save()
        let finished = run([["op": "finishBook", "book": classic.resource]], model)
        XCTAssertEqual(finished.outcomes.map(\.status), ["did"], "\(finished.problems)")
        XCTAssertTrue(model.actions.isFinished(vaultCopy.resource))
        XCTAssertFalse(model.actions.isOnUpNext([classic.resource, vaultCopy.resource]), "Finished takes it off Up next")
        XCTAssertEqual(model.actions.upNextCopies([classic.resource, vaultCopy.resource]).count, 1, "this device's copy, updated once")
        XCTAssertEqual(model.actions.upNextCopies([classic.resource]).first?.generation, 2)
        // Re-added after Finishing (to read again) it stays on; taken off by the op, then skipped.
        XCTAssertEqual(run([["op": "upNext", "work": classic.resource]], model).outcomes.map(\.status), ["did"])
        XCTAssertTrue(model.actions.isOnUpNext([classic.resource]))
        XCTAssertEqual(run([["op": "upNext", "work": vaultCopy.resource, "on": false]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(run([["op": "upNext", "work": vaultCopy.resource, "on": false]], model).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(model.actions.upNextCopies([classic.resource, vaultCopy.resource]).count, 1, "never a second copy, never deleted")
        // Refused: no work, an unknown work to add, an "on" that isn't true or false.
        XCTAssertEqual(run([["op": "upNext"]], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(run([["op": "upNext", "work": "book:no-such-work"]], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(run([["op": "upNext", "work": classic.resource, "on": "yes"]], model).outcomes.map(\.status), ["problem"])
        XCTAssertEqual(run([["op": "upNext", "work": "book:no-such-work", "on": false]], model).outcomes.map(\.status), ["skip"],
                       "taking off what isn't on is a skip, even for a work the catalog doesn't know")
    }
}
