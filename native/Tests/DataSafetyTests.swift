import SwiftData
import XCTest

/// The native app's data-safety items from BACKLOG.md (the Codex health review, 2026-10-04), fixed
/// once iCloud sync carried their effects to every device (2026-10-05), and the duplicate chapter
/// records two devices sent up before sync joined them.
@MainActor
final class DataSafetyTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext { container.mainContext }
    var actions: StudyActions { StudyActions(context: context, device: "Test") }
    var library: Library!
    /// Containers of imported copies, kept for the length of a test.
    var kept: [ModelContainer] = []

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    }

    func words(_ verse: Int = 1, _ from: Int = 6, _ to: Int = 12) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse, startOffset: from, endOffset: to)
    }

    func count<T: PersistentModel>(_ type: T.Type) throws -> Int { try context.fetchCount(FetchDescriptor<T>()) }

    // MARK: Half-saved notes

    /// A tag that's refused used to leave the note and its first revision inserted, for the next
    /// save to keep (and sync).
    func testARefusedTagLeavesNoHalfNoteBehind() throws {
        XCTAssertThrowsError(try actions.newNote(words(), body: "Grace first", tags: ["fine", String(repeating: "x", count: 41)]))
        XCTAssertThrowsError(try actions.newNote(words(), body: "Grace first", tags: ["   "]))
        try context.save()  // the next save of anything else
        XCTAssertEqual(try count(Note.self), 0)
        XCTAssertEqual(try count(NoteRevision.self), 0)
        XCTAssertEqual(try count(Tag.self), 0, "the good tag before the bad one isn't kept either")
        // And a good one still saves whole.
        let note = try actions.newNote(words(), body: "Grace first", tags: ["fine"])
        XCTAssertEqual(actions.current(note)?.body, "Grace first")
        XCTAssertEqual(actions.tags(of: note.uid).map(\.name), ["fine"])
    }

    // MARK: The archive

    /// A drawing that can't be read back used to be dropped from the export, which then replaced
    /// the whole archive; now the export stops and the copies already written stay as they were.
    func testAnUnreadableDrawingStopsTheExportAndKeepsTheLastCopy() throws {
        try actions.newNote(words(), body: "Kept")
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-backups-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let day = Date(timeIntervalSince1970: 1_790_000_000)
        Backups.runIfDue(context, now: day, folder: folder)
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("study-") }
        XCTAssertEqual(copies.count, 1)

        let broken = Drawing(data: Data("not a drawing".utf8))
        context.insert(broken)
        try actions.newNote(words(2, 0, 7), body: "With a drawing\n\n" + DrawingFormat.reference(broken.uid))
        XCTAssertThrowsError(try StudyExport.data(context)) { error in
            XCTAssertTrue(error.localizedDescription.contains("drawing"), error.localizedDescription)
        }
        // The next day's copy isn't written from a partial study; the earlier one is untouched.
        Backups.runIfDue(context, now: day.addingTimeInterval(86_400), folder: folder)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("study-") }, copies)
    }

    // MARK: Importing an archive

    /// An archive made here, as the web app would write it, to tamper with.
    func archive() throws -> [String: Any] {
        let mark = try actions.highlight(words(), color: "blue", style: "box")
        let drawing = try actions.saveDrawing(DrawingData(height: 300, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [40, 20, 0.5]]),
        ]))
        let book = try actions.notebook(named: "Grace")
        let note = try actions.newNote(words(), body: "First\n\n" + DrawingFormat.reference(drawing.uid), highlightUID: mark.uid,
                                       notebookUID: book.uid, tags: ["kept"])
        _ = try actions.edit(note, from: actions.current(note), body: "Then edited\n\n" + DrawingFormat.reference(drawing.uid))
        try actions.newNote(words(4, 0, 5), body: "Another")
        return try StudyExport.build(context)
    }

    func importing(_ archive: [String: Any]) throws -> (WebImport.Report, ModelContext) {
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: other.mainContext, library: library)
        kept.append(other)
        return (report, other.mainContext)
    }

    func testAWholeArchiveComesInWhole() throws {
        let (report, other) = try importing(try archive())
        XCTAssertEqual(report.problems, [])
        XCTAssertEqual([report.notes, report.revisions, report.highlights, report.drawings, report.notebooks, report.filings], [2, 3, 1, 1, 1, 1])
        let notes = try other.fetch(FetchDescriptor<Note>())
        XCTAssertTrue(notes.contains { $0.highlightUID != nil && $0.notebookUID != nil })
    }

    /// Words are checked against this library's NASB95 (server/store.py validate_anchor): a note
    /// whose quote, source text or place doesn't match is left out, with its revisions and tags,
    /// and the report says so.
    func testWordsThatArentInThisBibleAreLeftOut() throws {
        var a = try archive()
        var notes = try XCTUnwrap(a["notes"] as? [[String: Any]])
        let first = try XCTUnwrap(notes.first { ($0["start"] as? Int) == 1 })
        let firstID = try XCTUnwrap(first["id"] as? String)
        let index = try XCTUnwrap(notes.firstIndex { ($0["id"] as? String) == firstID })
        notes[index]["quote"] = "phrase, with words that aren't there"
        a["notes"] = notes
        var (report, other) = try importing(a)
        XCTAssertEqual(report.notes, 1, "only the other note")
        XCTAssertEqual(report.revisions, 1, "and only its revision")
        XCTAssertEqual(report.filings, 0, "the left-out note's tag stays out")
        XCTAssertTrue(report.problems.contains { $0.contains("Example 1:1") && $0.contains("as quoted") }, "\(report.problems)")
        XCTAssertTrue(try other.fetch(FetchDescriptor<Note>()).allSatisfy { $0.uid != firstID })

        // Made on other text (a repaired chapter), or past the end of the verse: left out too.
        notes[index]["quote"] = first["quote"]
        notes[index]["source_hash"] = String(repeating: "0", count: 64)
        a["notes"] = notes
        (report, other) = try importing(a)
        XCTAssertEqual(report.notes, 1)
        notes[index]["source_hash"] = first["source_hash"]
        notes[index]["end_offset"] = 999
        a["notes"] = notes
        (report, _) = try importing(a)
        XCTAssertEqual(report.notes, 1)
        // The highlight on the same words is checked the same way.
        var highlights = try XCTUnwrap(a["highlights"] as? [[String: Any]])
        highlights[0]["quote"] = "nothing like it"
        a["highlights"] = highlights
        a["notes"] = notes
        (report, _) = try importing(a)
        XCTAssertEqual(report.highlights, 0)
    }

    /// A revision needs its note, its parent and its drawings; a note needs its current revision;
    /// filing and tags need the notebook, tag and item to be there.
    func testLinksToWhatIsntThereAreLeftOut() throws {
        let base = try archive()  // each case below starts again from this
        var a = base
        // The drawing is gone: both revisions of the first note show it, so the note can't come in.
        a["drawings"] = []
        var (report, other) = try importing(a)
        XCTAssertEqual([report.notes, report.revisions], [1, 1])
        XCTAssertTrue(report.problems.contains { $0.contains("revision") }, "\(report.problems)")
        XCTAssertTrue(report.problems.contains { $0.contains("current revision") }, "\(report.problems)")

        // A parent that isn't there: the child is left out, and the note comes in at the parent it has.
        a = base
        var revisions = try XCTUnwrap(a["revisions"] as? [[String: Any]])
        let child = try XCTUnwrap(revisions.firstIndex { !($0["parent"] is NSNull) })
        revisions[child]["parent"] = "no-such-revision"
        a["revisions"] = revisions
        (report, other) = try importing(a)
        XCTAssertEqual(report.notes, 1, "its current revision was the child, so that note is left out")
        XCTAssertEqual(try other.fetchCount(FetchDescriptor<NoteRevision>()), 1)

        // A parent listed after its child still counts.
        a = base
        a["revisions"] = Array((try XCTUnwrap(a["revisions"] as? [[String: Any]])).reversed())
        (report, _) = try importing(a)
        XCTAssertEqual([report.notes, report.revisions], [2, 3])
        XCTAssertEqual(report.problems, [])

        // A notebook, tag or highlight that isn't in the archive: the note comes in, unfiled and unlinked.
        a = base
        a["notebooks"] = []
        a["tags"] = []
        a["highlights"] = []
        (report, other) = try importing(a)
        XCTAssertEqual(report.notes, 2)
        XCTAssertEqual(report.filings, 0)
        let notes = try other.fetch(FetchDescriptor<Note>())
        XCTAssertTrue(notes.allSatisfy { $0.notebookUID == nil && $0.highlightUID == nil })
    }

    // MARK: Duplicate chapter records

    /// The iPad imported the NASB95 files itself before sync was on, so iCloud got every chapter
    /// twice. The Mac keeps the earliest record of each and deletes the rest.
    func testDuplicateChapterRecordsAreRemoved() throws {
        let parsed = try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8)))
        func record(_ at: TimeInterval) -> SourceChapter {
            let r = SourceChapter(resource: parsed.resource, book: parsed.book, chapter: parsed.chapter, bookOrder: parsed.bookOrder,
                                  testament: parsed.testament, sha256: parsed.sha256, original: parsed.original)
            r.importedAt = Date(timeIntervalSince1970: at)
            context.insert(r)
            return r
        }
        let ipad = record(2_000)
        let mac = record(1_000)
        _ = record(3_000)
        let other = SourceChapter(resource: "NASB95", book: "Other", chapter: 1, bookOrder: 2, testament: "OT", sha256: "abc", original: Data())
        context.insert(other)
        try context.save()
        XCTAssertEqual(try ScriptureImport.removeDuplicateRecords(context: context), 2)
        let left = try context.fetch(FetchDescriptor<SourceChapter>())
        XCTAssertEqual(left.count, 2)
        XCTAssertTrue(left.contains { $0 === mac }, "the earliest stays")
        XCTAssertFalse(left.contains { $0 === ipad })
        XCTAssertEqual(try ScriptureImport.removeDuplicateRecords(context: context), 0, "nothing the second time")
        // The library built from what's left still has the chapter.
        let fresh = try Library.inMemory()
        _ = ScriptureImport.fromRecords(context: context, library: fresh)
        XCTAssertNotNil(fresh.chapter("Example", 1))
    }
}
