import SwiftData
import XCTest

/// Sermons he heard (SermonRecord.swift, docs/native-plan.md decision 51): a sermon starts before
/// any verse is chosen, its pages are notes on the sermon itself (kept out of every Bible query),
/// notes go in by part, kind and order, cited passages keep their order, Trash only tombstones,
/// and the archive carries it all in `sermon_study`.
@MainActor
final class SermonRecordTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-sermon-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    func testCitationTimeOnFirstRepeatedRemovedAndArchiveImport() throws {
        let sermon = try actions.startSermon(title: "Synthetic sermon", speaker: "", heldOn: "2026-10-30")
        let cited = try actions.cite(ref(1), in: sermon)
        XCTAssertNotNil(cited.citedAt)
        cited.citedAt = Date(timeIntervalSince1970: 1)
        let repeated = try actions.cite(ref(1), in: sermon)
        XCTAssertEqual(repeated.uid, cited.uid)
        XCTAssertGreaterThan(try XCTUnwrap(repeated.citedAt), Date(timeIntervalSince1970: 1))
        try actions.remove(cited)
        cited.citedAt = Date(timeIntervalSince1970: 1)
        XCTAssertEqual(try actions.cite(ref(1), in: sermon).uid, cited.uid)
        XCTAssertGreaterThan(try XCTUnwrap(cited.citedAt), Date(timeIntervalSince1970: 1))
        let payload = SermonRecord.exportRows(sermons: [sermon], passages: [cited], entries: [])
        let row = try XCTUnwrap((payload["passages"] as? [[String: Any]])?.first)
        XCTAssertEqual(row["cited_at"] as? String, StudyExport.iso(cited.citedAt) as? String)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try SermonRecord.importRows(payload, context: other.mainContext)
        let restored = try XCTUnwrap(StudyActions(context: other.mainContext).fetch(SermonPassage.self).first)
        XCTAssertEqual(StudyExport.iso(restored.citedAt) as? String, StudyExport.iso(cited.citedAt) as? String)
        var legacy = payload
        var legacyRow = row; legacyRow.removeValue(forKey: "cited_at"); legacyRow["id"] = "legacy-citation"
        legacy["passages"] = [legacyRow]
        _ = try SermonRecord.importRows(legacy, context: other.mainContext)
        XCTAssertNil(StudyActions(context: other.mainContext).fetch(SermonPassage.self).first { $0.uid == "legacy-citation" }?.citedAt)
        let day = "2026-10-30"
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-30T10:42:00Z"))
        XCTAssertEqual(SermonRecord.citedLabel(date, heldOn: day, timeZone: TimeZone(secondsFromGMT: 0)!), "cited 10:42")
        XCTAssertNil(SermonRecord.citedLabel(nil, heldOn: day))
        XCTAssertTrue(SermonRecord.citedLabel(date, heldOn: "2026-10-29", timeZone: TimeZone(secondsFromGMT: 0)!)?.hasPrefix("cited ") == true)
    }

    func anchor(_ verse: Int) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: verse, end: verse)
    }

    func ref(_ verse: Int?, _ endVerse: Int? = nil) -> PassageRef {
        PassageRef(book: "Example", chapter: 1, verse: verse, endChapter: nil, endVerse: endVerse)
    }

    func titles(_ items: [SermonItem]) -> [String] { items.map { actions.body($0.note) } }

    /// Every synced model can go to CloudKit: no relationships, no unique attributes, and every
    /// attribute optional or with a default (decision 5). Checked for the whole study, not just sermons.
    func testEveryModelIsCloudKitSafe() throws {
        for entity in Schema(StudySchema.models).entities {
            XCTAssertTrue(entity.relationships.isEmpty, "\(entity.name) has relationships")
            XCTAssertTrue(entity.uniquenessConstraints.isEmpty, "\(entity.name) has a unique constraint")
            for attribute in entity.attributes {
                XCTAssertFalse(attribute.isUnique, "\(entity.name).\(attribute.name) is unique")
                XCTAssertTrue(attribute.isOptional || attribute.defaultValue != nil, "\(entity.name).\(attribute.name) has no default")
            }
        }
        let names = Set(Schema(StudySchema.models).entities.map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["SermonSession", "SermonEntry", "SermonPassage"]))
    }

    /// A study made before sermons (0.58.2's models) opens with them: SwiftData adds the new
    /// tables, the store is copied to Backups first, and everything in it stays.
    func testAStudyFromBeforeSermonsOpensWithThem() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-sermon-migrate-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        let new: Set<ObjectIdentifier> = [ObjectIdentifier(SermonSession.self), ObjectIdentifier(SermonEntry.self), ObjectIdentifier(SermonPassage.self)]
        let before = Schema(StudySchema.models.filter { !new.contains(ObjectIdentifier($0)) })
        XCTAssertEqual(before.entities.count + 3, Schema(StudySchema.models).entities.count)
        let noteUID: String
        do {
            let old = try ModelContainer(for: before, configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
            let note = try StudyActions(context: old.mainContext).newNote(anchor(1), body: "Written before sermons")
            noteUID = note.uid
            Store.recordSchema(url, schema: before)
        }
        let (container, _, problem) = Store.makeContainer(folder: folder)
        XCTAssertNil(problem)
        let opened = StudyActions(context: container.mainContext)
        XCTAssertEqual(opened.note(noteUID).map(opened.body), "Written before sermons")
        let sermon = try opened.startSermon(title: "After the update")
        try opened.addPage(to: sermon, body: "The first page")
        XCTAssertEqual(opened.items(in: sermon).count, 1)
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Backups").path).filter { $0.hasPrefix("before-schema-") }
        XCTAssertEqual(copies.count, 1)
        XCTAssertTrue(try String(contentsOf: Store.schemaFile(url), encoding: .utf8).contains("SermonSession"))
    }

    func testASermonStartsBeforeAnyVerseAndItsPagesStayOutOfTheBible() throws {
        let sermon = try actions.startSermon()
        XCTAssertEqual(sermon.displayTitle, "Sermon")
        XCTAssertNil(sermon.mainPassage)
        let page = try actions.addPage(to: sermon, body: "Grace is free")
        // On the sermon itself: no Scripture words, no fabricated verse.
        XCTAssertTrue(page.anchor.isSermonPage)
        XCTAssertFalse(page.anchor.isScripture)
        XCTAssertEqual([page.resource, page.book, page.quote, page.sourceHash], ["session:\(sermon.uid)", "", "", ""])
        XCTAssertEqual(page.anchor.reference, "Sermon notes")
        // Revisions, as any note's.
        _ = try actions.edit(page, from: actions.current(page), body: "Grace is free, and costly")
        XCTAssertEqual(actions.revisions(of: page.uid).count, 2)
        // The Bible's queries leave it out; the notes list keeps it.
        let onScripture = try actions.newNote(anchor(1), body: "On the verse")
        XCTAssertEqual(model.notesInChapter().map(\.uid), [onScripture.uid])
        XCTAssertEqual(Set(model.allNotes().map(\.uid)), [page.uid, onScripture.uid])
        XCTAssertEqual(actions.items(in: sermon).map(\.note.uid), [page.uid])
        XCTAssertTrue(actions.items(in: sermon)[0].isPage)
        XCTAssertEqual(actions.sermons(holding: page).map(\.uid), [sermon.uid])
        XCTAssertTrue(actions.fetch(HistoryEvent.self).contains { $0.kind == "sermon-started" })
    }

    func testFieldsAreCheckedAndChanged() throws {
        let sermon = try actions.startSermon(title: "  The   Good Shepherd ", speaker: "Pastor Ann", heldOn: "2026-10-04",
                                             passage: ref(1, 3), speakerReads: "ESV")
        XCTAssertEqual([sermon.title, sermon.speaker, sermon.heldOn, sermon.speakerReads], ["The Good Shepherd", "Pastor Ann", "2026-10-04", "ESV"])
        XCTAssertEqual(sermon.mainPassage?.formatted, "Example 1:1–3")
        XCTAssertThrowsError(try actions.startSermon(heldOn: "4 Oct"))
        XCTAssertThrowsError(try actions.startSermon(heldOn: "2026-02-30"))
        XCTAssertThrowsError(try actions.startSermon(title: String(repeating: "a", count: 201)))
        XCTAssertThrowsError(try actions.startSermon(passage: ref(3, 1)))
        XCTAssertThrowsError(try actions.startSermon(passage: PassageRef(book: "", chapter: 1)))
        try actions.editSermon(sermon, title: "", heldOn: .some(nil), speakerReads: "KJV")
        XCTAssertEqual([sermon.title, sermon.speaker, sermon.speakerReads], ["", "Pastor Ann", "KJV"])
        XCTAssertNil(sermon.heldOn)
        try actions.editSermon(sermon, heldOn: "2026-10-05")
        XCTAssertEqual(sermon.displayTitle, "Sermon, 5 October 2026")
        try actions.setMainPassage(sermon, PassageRef(book: "Example", chapter: 1))
        XCTAssertEqual(sermon.mainPassage?.formatted, "Example 1")
        try actions.setMainPassage(sermon, nil)
        XCTAssertNil(sermon.mainPassage)
        XCTAssertEqual(sermon.passageBook, "")
    }

    func testNotesGoInByPartKindAndOrder() throws {
        let sermon = try actions.startSermon(title: "Romans 8")
        let one = try actions.addPage(to: sermon, body: "one")
        let two = try actions.addPage(to: sermon, body: "two")
        let first = try actions.addPage(to: sermon, body: "first", at: 0)
        let point = try actions.addPage(to: sermon, body: "1. No condemnation", part: "capture", kind: "point", at: 1)
        let study = try actions.addPage(to: sermon, body: "Monday's study", part: "study")
        let verse = try actions.newNote(anchor(2), body: "On grace")
        try actions.put(verse, in: sermon, part: "discussion")
        XCTAssertEqual(titles(actions.items(in: sermon)), ["first", "1. No condemnation", "one", "two", "Monday's study", "On grace"])
        XCTAssertEqual(actions.items(in: sermon).map(\.part), ["capture", "capture", "capture", "capture", "study", "discussion"])
        XCTAssertEqual(actions.items(in: sermon)[1].kind, "point")
        XCTAssertFalse(actions.items(in: sermon)[5].isPage)
        // Moving changes only where it goes; the words stay as written.
        try actions.put(two, in: sermon, at: 0)
        try actions.put(point, in: sermon, part: "study", kind: "point", at: 0)
        XCTAssertEqual(titles(actions.items(in: sermon)), ["two", "first", "one", "1. No condemnation", "Monday's study", "On grace"])
        XCTAssertEqual(actions.revisions(of: two.uid).count, 1)
        // Putting it in again where it is leaves it there.
        try actions.put(one, in: sermon)
        XCTAssertEqual(titles(actions.items(in: sermon)).prefix(3), ["two", "first", "one"])
        // A note on Scripture can be taken out (it stays a note); a page can't leave its sermon.
        try actions.takeOut(verse, of: sermon)
        XCTAssertFalse(actions.items(in: sermon).contains { $0.note.uid == verse.uid })
        XCTAssertNil(verse.deletedAt)
        XCTAssertThrowsError(try actions.takeOut(one, of: sermon))
        // Put back: the same entry comes back (one record per sermon and note, as Filing's).
        try actions.put(verse, in: sermon, part: "study")
        XCTAssertEqual(actions.fetch(SermonEntry.self).filter { $0.noteUID == verse.uid }.count, 1)
        XCTAssertEqual(actions.sermons(holding: verse).map(\.uid), [sermon.uid])
        // A page in Trash leaves the sermon's list, and comes back with Restore.
        try actions.trash(first)
        XCTAssertFalse(actions.items(in: sermon).contains { $0.note.uid == first.uid })
        XCTAssertTrue(actions.items(in: sermon, trashed: true).contains { $0.note.uid == first.uid })
        XCTAssertThrowsError(try actions.put(first, in: sermon))
        try actions.trash(first, restore: true)
        XCTAssertEqual(titles(actions.items(in: sermon)).prefix(2), ["two", "first"])
        XCTAssertThrowsError(try actions.addPage(to: sermon, body: "x", part: "outline"))
        XCTAssertThrowsError(try actions.addPage(to: sermon, body: "x", kind: "heading"))
        XCTAssertThrowsError(try actions.addPage(to: sermon, body: "   "))
        _ = study
    }

    /// A page whose entry hasn't arrived by sync yet still belongs to its sermon, by its anchor.
    func testAPageWithoutItsEntryStillShows() throws {
        let sermon = try actions.startSermon(title: "Synced")
        let placed = try actions.addPage(to: sermon, body: "placed", part: "study")
        let early = try actions.addPage(to: sermon, body: "early")
        let arrived = try actions.newNote(SermonRecord.anchor(sermon.uid), body: "arrived without its entry")
        XCTAssertEqual(titles(actions.items(in: sermon)), ["early", "arrived without its entry", "placed"])
        XCTAssertNil(actions.items(in: sermon)[1].entry)
        _ = (placed, early, arrived)
    }

    func testCitedPassagesKeepTheirOrder() throws {
        let sermon = try actions.startSermon(title: "Grace", speaker: "Pastor Ann", heldOn: "2026-10-04")
        let a = try actions.cite(ref(1), in: sermon)
        let b = try actions.cite(ref(2, 3), in: sermon)
        let c = try actions.cite(ref(4), in: sermon, at: 0)
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:4", "Example 1:1", "Example 1:2–3"])
        // The same passage again is the one already cited.
        XCTAssertEqual(try actions.cite(ref(1), in: sermon).uid, a.uid)
        XCTAssertEqual(actions.passages(of: sermon).count, 3)
        try actions.move(c, to: 2)
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:1", "Example 1:2–3", "Example 1:4"])
        try actions.remove(b)
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:1", "Example 1:4"])
        XCTAssertEqual(actions.passages(of: sermon, removed: true).map(\.uid), [b.uid])
        try actions.remove(b, restore: true)
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:1", "Example 1:2–3", "Example 1:4"])
        // Cited again after removing: the same record comes back, where asked.
        try actions.remove(a)
        XCTAssertEqual(try actions.cite(ref(1), in: sermon, at: 2).uid, a.uid)
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:2–3", "Example 1:4", "Example 1:1"])
        // Two copies of one citation (two devices before they synced) read as one.
        container.mainContext.insert(SermonPassage(sermonUID: sermon.uid, passage: ref(4), position: -5))
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:4", "Example 1:2–3", "Example 1:1"])
        // Found by its title, speaker, day and passages (idea 53).
        let other = try actions.startSermon(title: "Law")
        XCTAssertEqual(actions.sermons(matching: "ann grace").map(\.uid), [sermon.uid])
        XCTAssertEqual(actions.sermons(matching: "example 1:2").map(\.uid), [sermon.uid])
        XCTAssertEqual(actions.sermons(matching: "2026-10-04").map(\.uid), [sermon.uid])
        XCTAssertEqual(Set(actions.sermons(matching: "").map(\.uid)), [sermon.uid, other.uid])
    }

    func testTrashOnlyTombstones() throws {
        let sermon = try actions.startSermon(title: "Gone for now")
        let page = try actions.addPage(to: sermon, body: "kept")
        _ = try actions.cite(ref(1), in: sermon)
        try actions.trash(sermon)
        XCTAssertTrue(actions.sermons().isEmpty)
        XCTAssertEqual(actions.sermons(inTrash: true).map(\.uid), [sermon.uid])
        XCTAssertThrowsError(try actions.editSermon(sermon, title: "x"))
        XCTAssertThrowsError(try actions.cite(ref(2), in: sermon))
        XCTAssertThrowsError(try actions.addPage(to: sermon, body: "x"))
        XCTAssertNil(page.deletedAt)
        XCTAssertTrue(actions.sermons(holding: page).isEmpty)
        try actions.trash(sermon, restore: true)
        XCTAssertEqual(actions.sermons().map(\.uid), [sermon.uid])
        XCTAssertEqual(actions.items(in: sermon).map(\.note.uid), [page.uid])
        XCTAssertEqual(actions.passages(of: sermon).count, 1)
    }

    func testPlacesSplitAndRenumber() {
        final class Box { var p: Double; init(_ p: Double) { self.p = p } }
        XCTAssertEqual(SermonRecord.place(at: nil, among: [Box](), \.p), 0)
        XCTAssertEqual(SermonRecord.place(at: nil, among: [Box(0), Box(1)], \.p), 2)
        XCTAssertEqual(SermonRecord.place(at: 0, among: [Box(0), Box(1)], \.p), -1)
        XCTAssertEqual(SermonRecord.place(at: 1, among: [Box(0), Box(1)], \.p), 0.5)
        let tight = [Box(1), Box(1.0.nextUp)]
        XCTAssertEqual(SermonRecord.place(at: 1, among: tight, \.p), 0.5)
        XCTAssertEqual(tight.map(\.p), [0, 1])
    }

    /// The archive carries sermons in their own section, never in the Bible's notes, and they come
    /// back in by ID (WebImport), pages, order and passages alike.
    func testTheArchiveCarriesThemInTheirOwnSection() throws {
        let sermon = try actions.startSermon(title: "Good Shepherd", speaker: "Pastor Ann", heldOn: "2026-10-04", passage: ref(1, 3),
                                             speakerReads: "ESV")
        let drawing = try actions.saveDrawing(DrawingData(width: 1000, height: 200, paper: "plain", strokes: [
            .init(tool: "pen", color: "red", size: 3, points: [[10, 10, 0.5], [60, 40, 0.5]]),
        ]))
        let page = try actions.addPage(to: sermon, body: "Ink\n\n" + DrawingFormat.reference(drawing.uid), tags: ["sunday"])
        let point = try actions.addPage(to: sermon, body: "1. He knows his sheep", kind: "point", at: 0)
        let verse = try actions.newNote(anchor(2), body: "On grace")
        try actions.put(verse, in: sermon, part: "discussion")
        _ = try actions.cite(ref(4), in: sermon)
        let removed = try actions.cite(ref(2), in: sermon)
        try actions.remove(removed)

        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((archive["notes"] as? [[String: Any]])?.map { $0["id"] as? String }, [verse.uid])
        XCTAssertEqual(((archive["book_study"] as? [String: Any])?["notes"] as? [Any])?.count, 0)
        let section = try XCTUnwrap(archive["sermon_study"] as? [String: Any])
        XCTAssertEqual(Set((section["notes"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }), [page.uid, point.uid])
        XCTAssertEqual((section["revisions"] as? [Any])?.count, 2)
        XCTAssertEqual((section["tag_items"] as? [Any])?.count, 1)
        let row = try XCTUnwrap((section["sermons"] as? [[String: Any]])?.first)
        XCTAssertEqual(row["passage"] as? String, "Example 1:1–3")
        XCTAssertEqual(row["speaker_reads"] as? String, "ESV")
        XCTAssertEqual((section["passages"] as? [Any])?.count, 2)
        XCTAssertEqual((section["entries"] as? [Any])?.count, 3)
        XCTAssertEqual((archive["drawings"] as? [[String: Any]])?.first?["id"] as? String, drawing.uid)

        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(data, context: other.mainContext, library: library)
        XCTAssertEqual([report.notes, report.revisions, report.drawings, report.sermons], [3, 3, 1, 6])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let back = StudyActions(context: other.mainContext)
        let copy = try XCTUnwrap(back.sermon(sermon.uid))
        XCTAssertEqual([copy.title, copy.speaker, copy.heldOn, copy.speakerReads, copy.mainPassage?.formatted],
                       ["Good Shepherd", "Pastor Ann", "2026-10-04", "ESV", "Example 1:1–3"])
        XCTAssertEqual(back.items(in: copy).map(\.note.uid), [point.uid, page.uid, verse.uid])
        XCTAssertEqual(back.items(in: copy).map(\.kind), ["point", "note", "note"])
        XCTAssertEqual(back.passages(of: copy).map(\.label), ["Example 1:4"])
        XCTAssertEqual(back.passages(of: copy, removed: true).map(\.label), ["Example 1:2"])
        XCTAssertEqual(back.tags(of: page.uid).map(\.name), ["sunday"])
        // Again: nothing new.
        XCTAssertEqual(try WebImport.run(data, context: other.mainContext, library: library).sermons, 0)
    }
}
