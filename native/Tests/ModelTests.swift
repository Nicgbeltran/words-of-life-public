import SwiftData
import XCTest

/// Synthetic text only (as tests/test_store.py): no licensed Bible text in the repository.
let exampleSource = """
---
book: "Example"
chapter: 1
testament: OT
book_order: 1
verses: 4
translation: NASB95
type: scripture
---
# Example 1
Example 1:1 — First phrase, with “punctuation” and <script>literal</script>. ^v1
Example 1:2 — Another phrase of grace. ^v2
> [!missing] Example 1:3 — Not present in source. ^v3
Example 1:4 — Grace and gracious words. ^v4

"""

final class ScriptureTests: XCTestCase {
    func testParsesLikeThePythonImporter() throws {
        let parsed = try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8)))
        // The same SHA-256 the web app stores for this file.
        XCTAssertEqual(parsed.sha256, "590af549d72e93ec2908a963905b206aa13d2c8033162086d320bad5665e3951")
        XCTAssertEqual(parsed.book, "Example")
        XCTAssertEqual(parsed.verses.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(parsed.verses[0].text, "First phrase, with “punctuation” and <script>literal</script>.")
        XCTAssertEqual(parsed.verses.map(\.missing), [false, false, true, false])
        XCTAssertNil(try ScriptureParser.parse(Data("# Just notes".utf8)))
        let mismatch = exampleSource.replacingOccurrences(of: "grace. ^v2", with: "grace. ^v9")
        XCTAssertThrowsError(try ScriptureParser.parse(Data(mismatch.utf8)))
        let gap = exampleSource.replacingOccurrences(of: "verses: 4", with: "verses: 6")
        XCTAssertEqual(try ScriptureParser.parse(Data(gap.utf8))?.verses.last?.text, ScriptureParser.missingText)
    }

    func testLibraryKeepsChaptersImmutableAndSearches() throws {
        let library = try Library.inMemory()
        let parsed = try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8)))
        XCTAssertTrue(try library.add(parsed))
        XCTAssertFalse(try library.add(parsed))
        var changed = parsed
        changed.sha256 = "other"
        XCTAssertThrowsError(try library.add(changed))
        XCTAssertEqual(library.books().map(\.name), ["Example"])
        XCTAssertEqual(library.counts.missing, 1)
        XCTAssertEqual(library.search("grace").total, 2)
        XCTAssertEqual(library.search("\"of grace\"").hits.map(\.verse), [2])
        XCTAssertEqual(library.search("graci*").hits.map(\.verse), [4])
        XCTAssertEqual(library.search("present").total, 0)  // missing verses are not searchable
        XCTAssertEqual(Library.expression(for: "grace faith"), "\"grace\" AND \"faith\"")
    }

    /// The note editor's "Anchored to these exact words": a whole-verse anchor ends at its last
    /// verse's length (never 0), so the library's verse decides, not the offsets alone.
    @MainActor
    func testAnAnchorKnowsWhenItTakesWholeVerses() throws {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let verse = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        XCTAssertGreaterThan(verse.endOffset, 0)
        XCTAssertTrue(verse.takesWholeVerses(in: library))
        XCTAssertTrue(try StudyActions.anchor(in: chapter, start: 1, end: 2).takesWholeVerses(in: library))
        XCTAssertTrue(try StudyActions.anchor(in: chapter, start: 4, end: 4, startOffset: 0, endOffset: "Grace and gracious words.".utf16.count)
            .takesWholeVerses(in: library), "the whole verse chosen word by word")
        XCTAssertFalse(try StudyActions.anchor(in: chapter, start: 2, end: 2, startOffset: 8, endOffset: 14).takesWholeVerses(in: library))
        XCTAssertFalse(try StudyActions.anchor(in: chapter, start: 4, end: 4, startOffset: 0, endOffset: 5).takesWholeVerses(in: library))
        XCTAssertFalse(try StudyActions.anchor(in: chapter, start: 1, end: 2, startOffset: 6, endOffset: nil).takesWholeVerses(in: library))
        var book = verse
        book.resource = "book:made-up"
        XCTAssertFalse(book.takesWholeVerses(in: library), "a book's page isn't verses")
        var gone = verse
        gone.end = 9
        XCTAssertFalse(gone.takesWholeVerses(in: library), "a verse the library doesn't have")
    }

    @MainActor
    func testRepairedChapterReplacesAnUnanchoredOne() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let library = try Library.inMemory()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "Example 01.md")
        try Data(exampleSource.utf8).write(to: file)
        XCTAssertEqual(ScriptureImport.fromFolder(folder, context: context, library: library).added, 1)
        let stamp = ScriptureImport.stamp(folder)
        // The vault repaired: the missing verse 3 found.
        let repaired = exampleSource.replacingOccurrences(of: "> [!missing] Example 1:3 — Not present in source.",
                                                          with: "Example 1:3 — Found again.")
        try Data(repaired.utf8).write(to: file)
        XCTAssertNotEqual(ScriptureImport.stamp(folder), stamp)
        let report = ScriptureImport.fromFolder(folder, context: context, library: library)
        XCTAssertEqual(report.refreshed, 1)
        XCTAssertEqual(library.chapter("Example", 1)?.verses[2].text, "Found again.")
        XCTAssertEqual(library.chapter("Example", 1)?.verses[2].missing, false)
        XCTAssertEqual(library.search("found").total, 1)
        // The repaired chapter's record replaces the old one, and another device takes it in from there.
        XCTAssertEqual(try context.fetch(FetchDescriptor<SourceChapter>()).map(\.sha256), [ScriptureParser.sha256(Data(repaired.utf8))])
        let other = try Library.inMemory()
        try other.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        XCTAssertEqual(ScriptureImport.fromRecords(context: context, library: other).refreshed, 1)
        XCTAssertEqual(other.chapter("Example", 1)?.verses[2].text, "Found again.")
        // With a note on its words, a changed chapter keeps the text the note was made on.
        let actions = StudyActions(context: context, device: "Test")
        _ = try actions.newNote(StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1), body: "Mine")
        try Data(repaired.replacingOccurrences(of: "Found again.", with: "Changed once more.").utf8).write(to: file)
        let kept = ScriptureImport.fromFolder(folder, context: context, library: library)
        XCTAssertEqual(kept.refreshed, 0)
        XCTAssertEqual(kept.problems.count, 1)
        XCTAssertEqual(library.chapter("Example", 1)?.verses[2].text, "Found again.")
    }

    func testUTF16Offsets() {
        let text = "“Abba!” 🙏 Father"
        XCTAssertEqual(text.utf16Length, 17)
        XCTAssertEqual(text.utf16Slice(1, 6), "Abba!")
        XCTAssertEqual(text.utf16Slice(11), "Father")
    }
}

final class DrawingFormatTests: XCTestCase {
    let sample = DrawingData(height: 400, paper: "lined", strokes: [
        .init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.2], [40, 20, 0.5], [80, 30.3, 0.9], [120, 35, 0.9], [160, 36, 0.3]]),
    ])

    func testChecksAndRoundsAsTheServerDoes() throws {
        var d = sample
        d.strokes[0].points[0] = [10.04, 10.06, 0.204]
        let clean = try DrawingFormat.checked(d)
        XCTAssertEqual(clean.strokes[0].points[0], [10, 10.1, 0.2])
        for broken in [DrawingData(height: 50, paper: "plain", strokes: sample.strokes),
                       DrawingData(height: 400, paper: "dots", strokes: sample.strokes),
                       DrawingData(height: 400, paper: "plain", strokes: []),
                       DrawingData(height: 400, paper: "plain", strokes: [.init(tool: "spray", color: "ink", size: 4, points: [[1, 1, 0.5]])]),
                       DrawingData(height: 400, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[1, 500, 0.5]])])] {
            XCTAssertThrowsError(try DrawingFormat.checked(broken))
        }
        let decoded = try DrawingFormat.decode(DrawingFormat.encode(clean))
        XCTAssertEqual(decoded, clean)
        // The web app's JSON reads as the same drawing.
        let web = #"{"v":1,"width":1000,"height":400,"paper":"lined","strokes":[{"tool":"pen","color":"ink","size":4,"points":[[10,10.1,0.2]]}]}"#
        XCTAssertEqual(try DrawingFormat.decode(Data(web.utf8)).strokes[0].points[0], [10, 10.1, 0.2])
    }

    func testRunsMatchServerDrawingsPy() {
        // Expected from server/drawings.py stroke_runs for the same stroke.
        let runs = DrawingFormat.runs(sample.strokes[0]).runs
        XCTAssertEqual(runs.map(\.width), [2.5, 4, 5, 3.5])
        XCTAssertEqual(runs[1].points, [[40, 20, 0.5], [80, 30.3, 0.9]])
        let marker = DrawingData.Stroke(tool: "marker", color: "gold", size: 18, points: [[100, 100, 0.5], [200, 120, 0.9], [300, 100, 0.1]])
        XCTAssertEqual(DrawingFormat.runs(marker).runs.map(\.width), [18])
        XCTAssertEqual(DrawingFormat.runs(.init(tool: "pen", color: "ink", size: 3, points: [[500, 200, 0.5]])).dot?.r ?? 0, 1.2375, accuracy: 1e-9)
        let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[0, 0, 0.5], [100, 0, 0.5]])
        XCTAssertTrue(DrawingFormat.touches(line, x: 50, y: 11, radius: 10))
        XCTAssertFalse(DrawingFormat.touches(line, x: 50, y: 13, radius: 10))
    }

    func testReferencesInNoteText() {
        let a = "11111111-2222-4333-8444-555555555555"
        let body = "Before\n\n" + DrawingFormat.reference(a) + "\n\nafter"
        XCTAssertEqual(DrawingFormat.references(in: body), [a])
        XCTAssertEqual(DrawingFormat.parts(of: body), [.text("Before\n\n"), .drawing(a), .text("\n\nafter")])
        XCTAssertEqual(DrawingFormat.removing(a, from: body), "Before\n\nafter")
        XCTAssertEqual(DrawingFormat.appending(a, to: "Words  \n"), "Words\n\n" + DrawingFormat.reference(a) + "\n")
        XCTAssertEqual(DrawingFormat.appending(a, to: ""), DrawingFormat.reference(a) + "\n")
    }
}

@MainActor
final class StudyActionsTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    var chapter: Library.Chapter!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext, device: "Test")
        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        chapter = library.chapter("Example", 1)
    }

    func testAnchorsAreRebuiltFromTheSource() throws {
        let words = try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 6, endOffset: 12)
        XCTAssertEqual(words.quote, "phrase")
        XCTAssertEqual(words.contextBefore, "First ")
        let across = try StudyActions.anchor(in: chapter, start: 1, end: 2, startOffset: 6, endOffset: 7)
        XCTAssertEqual(across.quote.components(separatedBy: "\n").last, "Another")
        XCTAssertThrowsError(try StudyActions.anchor(in: chapter, start: 2, end: 3))  // verse 3 is missing
        XCTAssertThrowsError(try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 5, endOffset: 5))
    }

    func testRevisionsAreImmutableAndBranchesSurvive() throws {
        let anchor = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        let note = try actions.newNote(anchor, body: "First thought")
        let first = try XCTUnwrap(actions.current(note))
        let second = try actions.edit(note, from: first, body: "Second thought")
        XCTAssertEqual(actions.body(note), "Second thought")
        XCTAssertEqual(actions.revisions(of: note.uid).count, 2)
        XCTAssertEqual(first.body, "First thought")
        // Another device edited the same revision before syncing: both edits stay, as two heads.
        _ = try actions.edit(note, from: first, body: "Written on the iPad")
        XCTAssertEqual(Set(actions.heads(of: note.uid).map(\.body)), ["Second thought", "Written on the iPad"])
        let resolved = try actions.edit(note, from: second, body: "Both, combined", resolving: actions.heads(of: note.uid).map(\.uid))
        XCTAssertEqual(actions.heads(of: note.uid).map(\.uid), [resolved.uid])
        XCTAssertEqual(actions.revisions(of: note.uid).count, 4)
        XCTAssertThrowsError(try actions.edit(note, from: resolved, body: "   "))
    }

    /// A conflict resolved before an export stays resolved after a restore (wol-1005-export-merges):
    /// the archive carries each revision's merges. An older archive without them still comes in whole,
    /// with the conflict open again as it was before, and nothing lost.
    func testResolvedConflictStaysResolvedThroughExportAndRestore() throws {
        let anchor = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        let note = try actions.newNote(anchor, body: "First thought")
        let first = try XCTUnwrap(actions.current(note))
        let mac = try actions.edit(note, from: first, body: "Written on the Mac")
        let ipad = try actions.edit(note, from: first, body: "Written on the iPad")
        let resolved = try actions.edit(note, from: mac, body: "Both, combined", resolving: actions.heads(of: note.uid).map(\.uid))
        XCTAssertEqual(resolved.mergedUIDs, [ipad.uid])
        XCTAssertEqual(actions.heads(of: note.uid).map(\.uid), [resolved.uid])
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap(archive["revisions"] as? [[String: Any]])
        XCTAssertEqual(rows.first { $0["id"] as? String == resolved.uid }?["merges"] as? [String], [ipad.uid])
        XCTAssertEqual(rows.first { $0["id"] as? String == ipad.uid }?["merges"] as? [String], [])

        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        var kept: [ModelContainer] = []  // each restore's store outlives the helper, as its actions read it
        func restored(_ archive: [String: Any]) throws -> (StudyActions, WebImport.Report) {
            let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            kept.append(other)
            let report = try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: other.mainContext, library: library)
            return (StudyActions(context: other.mainContext), report)
        }
        let (back, report) = try restored(archive)
        XCTAssertEqual(report.revisions, 4)
        XCTAssertEqual(back.heads(of: note.uid).map(\.uid), [resolved.uid], "the resolved conflict doesn't open again")
        XCTAssertEqual(back.body(try XCTUnwrap(back.note(note.uid))), "Both, combined")

        // An archive from before merges were kept: every revision comes in, both heads open again.
        var older = archive
        older["revisions"] = rows.map { row in row.filter { $0.key != "merges" } }
        let (old, oldReport) = try restored(older)
        XCTAssertEqual(oldReport.revisions, 4)
        XCTAssertEqual(Set(old.heads(of: note.uid).map(\.uid)), [resolved.uid, ipad.uid])

        // A merge naming a revision of another note, or itself, is passed over. One that isn't
        // here is kept: it may still be coming from another device (the next test).
        let other = try actions.newNote(try StudyActions.anchor(in: chapter, start: 4, end: 4), body: "Another note")
        var crossed = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(container.mainContext)) as? [String: Any])
        crossed["revisions"] = try XCTUnwrap(crossed["revisions"] as? [[String: Any]]).map { row in
            guard row["id"] as? String == resolved.uid else { return row }
            return row.merging(["merges": [ipad.uid, try XCTUnwrap(actions.current(other)).uid, "not-in-the-archive", resolved.uid]]) { $1 }
        }
        let (strict, _) = try restored(crossed)
        XCTAssertEqual(try XCTUnwrap(strict.revisions(of: note.uid).first { $0.uid == resolved.uid }).mergedUIDs, [ipad.uid, "not-in-the-archive"])
        XCTAssertEqual(strict.heads(of: other.uid).map(\.body), ["Another note"])
        // A verified fresh restore checks the merges as the import keeps them.
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertNoThrow(try WebImport.run(JSONSerialization.data(withJSONObject: crossed), context: fresh.mainContext, library: library,
                                           mode: .verifiedFreshRestore))
    }

    /// review-1015 (Words of Life baa9e59): a backup made before revisions carried `merges` showed
    /// every revision as Conflicting in the import review, its missing `merges` compared with the
    /// export's `[]`. The revisions are the same ones (a revision never changes), so they're here.
    func testAnArchiveFromBeforeMergesShowsItsRevisionsAsHere() throws {
        let note = try actions.newNote(try StudyActions.anchor(in: chapter, start: 2, end: 2), body: "First thought")
        let first = try XCTUnwrap(actions.current(note))
        let mac = try actions.edit(note, from: first, body: "Written on the Mac")
        _ = try actions.edit(note, from: first, body: "Written on the iPad")
        let resolved = try actions.edit(note, from: mac, body: "Both, combined", resolving: actions.heads(of: note.uid).map(\.uid))
        XCTAssertFalse(resolved.mergedUIDs.isEmpty)
        let sermon = try actions.startSermon(title: "Example sermon")
        let page = try actions.addPage(to: sermon, body: "Heard first")
        _ = try actions.edit(page, from: actions.current(page), body: "Heard, then written up")

        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(container.mainContext)) as? [String: Any])
        func older(_ archive: [String: Any]) -> [String: Any] {
            var older = archive
            older["revisions"] = (archive["revisions"] as? [[String: Any]] ?? []).map { $0.filter { $0.key != "merges" } }
            var sermons = archive["sermon_study"] as? [String: Any] ?? [:]
            sermons["revisions"] = (sermons["revisions"] as? [[String: Any]] ?? []).map { $0.filter { $0.key != "merges" } }
            older["sermon_study"] = sermons
            return older
        }
        let before = older(archive)
        XCTAssertEqual(((before["sermon_study"] as? [String: Any])?["revisions"] as? [Any])?.count, 2)
        let preview = try WebImport.preview(JSONSerialization.data(withJSONObject: before), context: container.mainContext)
        XCTAssertEqual(preview.conflicting.map(\.id), [], "nothing has changed since the backup")
        XCTAssertTrue(preview.added.isEmpty)
        let revisions = preview.skipped.filter { ["revisions", "sermon_study.revisions"].contains($0.section) }
        XCTAssertEqual(Set(revisions.map(\.section)), ["revisions", "sermon_study.revisions"])
        XCTAssertEqual(revisions.count, 6)

        // What did change still shows: words changed in the backup, and merges it does carry.
        var changed = before
        changed["revisions"] = (before["revisions"] as? [[String: Any]] ?? []).map { row in
            row["id"] as? String == first.uid ? row.merging(["body": "Other words"]) { $1 } : row
        }
        changed["sermon_study"] = archive["sermon_study"]
        var merged = changed["sermon_study"] as? [String: Any] ?? [:]
        merged["revisions"] = (merged["revisions"] as? [[String: Any]] ?? []).map { row in
            row["parent"] is NSNull ? row.merging(["merges": ["a-head-it-never-merged"]]) { $1 } : row
        }
        changed["sermon_study"] = merged
        let review = try WebImport.preview(JSONSerialization.data(withJSONObject: changed), context: container.mainContext)
        XCTAssertEqual(Set(review.conflicting.map(\.section)), ["revisions", "sermon_study.revisions"])
        XCTAssertEqual(review.conflicting.count, 2)
    }

    /// review-1015 (Words of Life baa9e59): an archive exported on a device that had a resolving
    /// revision but not yet the head it merged (still syncing) restores, and keeps the merge, so the
    /// conflict stays resolved when that head arrives (wol-1005-export-merges). Before, the import
    /// dropped the merge and a verified fresh restore refused the archive: "did not retain
    /// revisions.merges".
    func testAVerifiedRestoreKeepsAMergeOfAHeadThatHadNotSynced() throws {
        let note = try actions.newNote(try StudyActions.anchor(in: chapter, start: 2, end: 2), body: "First thought")
        let first = try XCTUnwrap(actions.current(note))
        let mac = try actions.edit(note, from: first, body: "Written on the Mac")
        let ipad = try actions.edit(note, from: first, body: "Written on the iPad")
        let resolved = try actions.edit(note, from: mac, body: "Both, combined", resolving: actions.heads(of: note.uid).map(\.uid))
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(container.mainContext)) as? [String: Any])
        archive["revisions"] = (archive["revisions"] as? [[String: Any]] ?? []).filter { $0["id"] as? String != ipad.uid }
        let data = try JSONSerialization.data(withJSONObject: archive)

        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertTrue(try WebImport.preview(data, context: fresh.mainContext).canRestoreFresh)
        let report = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertEqual(report.revisions, 3)
        let back = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(try XCTUnwrap(back.revisions(of: note.uid).first { $0.uid == resolved.uid }).mergedUIDs, [ipad.uid])
        XCTAssertEqual(back.heads(of: note.uid).map(\.uid), [resolved.uid])
        // The iPad's words arrive later (iCloud): merged already, not a conflict opened again.
        fresh.mainContext.insert(NoteRevision(uid: ipad.uid, noteUID: note.uid, parentUID: first.uid, body: ipad.body,
                                              createdAt: ipad.createdAt, device: "iPad"))
        try fresh.mainContext.save()
        XCTAssertEqual(back.heads(of: note.uid).map(\.uid), [resolved.uid])
        XCTAssertEqual(back.body(try XCTUnwrap(back.note(note.uid))), "Both, combined")
        // And an additive import into a study with words of its own keeps it the same way.
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try StudyActions(context: other.mainContext).newNote(try StudyActions.anchor(in: chapter, start: 4, end: 4), body: "Already here")
        _ = try WebImport.run(data, context: other.mainContext, library: library)
        XCTAssertEqual(try XCTUnwrap(StudyActions(context: other.mainContext).revisions(of: note.uid).first { $0.uid == resolved.uid }).mergedUIDs,
                       [ipad.uid])
    }

    func testDrawingsHighlightsAndTags() throws {
        let anchor = try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 6, endOffset: 12)
        XCTAssertThrowsError(try actions.newNote(anchor, body: DrawingFormat.reference("11111111-2222-4333-8444-555555555555")))
        let drawing = try actions.saveDrawing(DrawingFormatTests().sample)
        let mark = try actions.highlight(anchor, color: "blue")
        let note = try actions.newNote(anchor, body: "Look\n\n" + DrawingFormat.reference(drawing.uid), highlightUID: mark.uid, tags: ["Hope", "#hope", "joy"])
        XCTAssertEqual(note.highlightUID, mark.uid)
        XCTAssertEqual(actions.tags(of: note.uid).map(\.name), ["Hope", "joy"])
        XCTAssertEqual(actions.drawing(drawing.uid)?.paper, "lined")
        XCTAssertEqual(try actions.highlight(anchor, color: "gold").uid, mark.uid)  // same words: restyled, not doubled
        try actions.remove(mark)
        XCTAssertNil(note.highlightUID)
        XCTAssertEqual(actions.body(note), "Look\n\n" + DrawingFormat.reference(drawing.uid))
        try actions.trash(note)
        XCTAssertThrowsError(try actions.edit(note, from: actions.current(note), body: "x"))
    }

    func testBookmarksToggleByPlace() throws {
        XCTAssertNotNil(try actions.toggleBookmark(book: "Example", chapter: 1))
        XCTAssertNotNil(try actions.toggleBookmark(book: "Example", chapter: 1, start: 2))
        XCTAssertEqual(actions.fetch(Bookmark.self).count, 2)
        XCTAssertNil(try actions.toggleBookmark(book: "Example", chapter: 1, start: 2, end: 2))  // the same verses again: removed
        XCTAssertEqual(actions.fetch(Bookmark.self).map(\.start), [nil])
    }

    func testWebExportImportsOnceKeepingIDs() throws {
        let hash = "590af549d72e93ec2908a963905b206aa13d2c8033162086d320bad5665e3951"
        let drawing = #"{"v":1,"width":1000,"height":400,"paper":"plain","strokes":[{"tool":"pen","color":"ink","size":4,"points":[[10,10,0.5]]}]}"#
        let export: [String: Any] = [
            "schema_version": 7,
            "notes": [["id": "n1", "resource": "NASB95", "book": "Example", "chapter": 1, "start": 2, "end": 2, "source_hash": hash,
                       "quote": "Another phrase of grace.", "start_offset": 0, "end_offset": 24, "context_before": "", "context_after": "",
                       "revision": "r2", "created_at": "2026-10-03T19:29:01.123456+00:00", "deleted_at": NSNull(), "highlight_id": "h1"]],
            "revisions": [["id": "r1", "note_id": "n1", "parent": NSNull(), "body": "Old", "created_at": "2026-10-03T19:29:01+00:00"],
                          ["id": "r2", "note_id": "n1", "parent": "r1", "body": "New\n\n![Handwritten note](drawing:aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee)",
                           "created_at": "2026-10-03T20:00:00.5+00:00", "draft_id": "d1"]],
            "highlights": [["id": "h1", "resource": "NASB95", "book": "Example", "chapter": 1, "start": 2, "end": 2, "source_hash": hash,
                            "quote": "Another phrase of grace.", "start_offset": 0, "end_offset": 24, "color": "rose", "style": "box",
                            "created_at": "2026-10-03T19:00:00+00:00", "updated_at": "2026-10-03T19:00:00+00:00",
                            "preset_name": "Promise", "preset_palette": "Study"]],
            "notebooks": [["id": "b1", "name": "Romans 8 study", "created_at": "2026-10-03T19:00:00+00:00", "updated_at": NSNull(), "deleted_at": NSNull()]],
            "tags": [["id": "t1", "name": "freedom", "created_at": "2026-10-03T19:00:00+00:00", "updated_at": NSNull(), "deleted_at": NSNull()]],
            "notebook_items": [["item_type": "note", "item_id": "n1", "notebook_id": "b1", "assigned_at": "2026-10-03T19:00:00+00:00"]],
            "tag_items": [["item_type": "note", "item_id": "n1", "tag_id": "t1", "assigned_at": "2026-10-03T19:00:00+00:00"]],
            "bookmarks": [["id": "k1", "resource": "NASB95", "book": "Example", "chapter": 1, "start": 2, "end": 2, "label": "Golden chain",
                           "created_at": "2026-10-03T19:00:00+00:00", "updated_at": "2026-10-03T19:00:00+00:00"]],
            "drawings": [["id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", "data": drawing, "created_at": "2026-10-03T19:59:00+00:00"]],
        ]
        let data = try JSONSerialization.data(withJSONObject: export)
        let report = try WebImport.run(data, context: container.mainContext)
        XCTAssertEqual([report.notes, report.revisions, report.highlights, report.notebooks, report.tags, report.filings, report.bookmarks, report.drawings],
                       [1, 2, 1, 1, 1, 1, 1, 1])
        let note = try XCTUnwrap(actions.note("n1"))
        XCTAssertEqual(actions.body(note).prefix(3), "New")
        XCTAssertEqual(actions.heads(of: "n1").map(\.uid), ["r2"])
        XCTAssertEqual(note.notebookUID, "b1")
        XCTAssertEqual(note.highlightUID, "h1")
        XCTAssertEqual(actions.tags(of: "n1").map(\.name), ["freedom"])
        XCTAssertEqual(actions.mark("h1")?.presetName, "Promise")
        XCTAssertEqual(note.createdAt.timeIntervalSince1970, 1_791_055_741.123, accuracy: 0.001)
        XCTAssertNotNil(actions.drawing("aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"))
        let again = try WebImport.run(data, context: container.mainContext)
        XCTAssertEqual(again, WebImport.Report())
        XCTAssertThrowsError(try WebImport.run(Data(#"{"schema_version": 9}"#.utf8), context: container.mainContext))
    }
}

/// The iPad's PencilKit strokes and the shared format must survive a round trip (decision 7).
/// PencilKit's drawing model is on macOS too, so this runs with the other logic tests.
final class PencilConversionTests: XCTestCase {
    func testRoundTripKeepsToolColourPlaceAndPressure() {
        var points: [[Double]] = []
        for i in 0...60 {
            let t = Double(i) / 60
            points.append([100 + t * 600, 200 + sin(t * .pi * 4) * 40, 0.2 + 0.7 * sin(t * .pi)])
        }
        let original = DrawingData(height: 500, paper: "lined", strokes: [
            .init(tool: "pen", color: "blue", size: 5, points: points),
            .init(tool: "marker", color: "gold", size: 22, points: [[100, 400, 0.5], [500, 400, 0.5]]),
        ])
        for width in [820.0, 1024.0] {  // iPad portrait and landscape canvases
            let pk = PencilConversion.pencilKit(original, width: width)
            XCTAssertEqual(pk.strokes.count, 2)
            let back = PencilConversion.strokes(pk, width: width, height: 500)
            XCTAssertEqual(back.map(\.tool), ["pen", "marker"])
            XCTAssertEqual(back.map(\.color), ["blue", "gold"])
            XCTAssertEqual(back[0].size, 5, accuracy: 0.6)
            XCTAssertEqual(back[1].size, 22, accuracy: 0.6)
            let first = back[0].points.first!, last = back[0].points.last!
            XCTAssertEqual(first[0], 100, accuracy: 3)
            XCTAssertEqual(first[1], 200, accuracy: 3)
            XCTAssertEqual(last[0], 700, accuracy: 3)
            // Pressure rises towards the middle of the stroke and falls again.
            let middle = back[0].points[back[0].points.count / 2][2]
            XCTAssertGreaterThan(middle, first[2] + 0.4)
            XCTAssertGreaterThan(middle, last[2] + 0.4)
            XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(height: 500, paper: "lined", strokes: back)))
        }
        XCTAssertEqual(PencilConversion.colorName(PencilConversion.inkColor("red")), "red")
        // Any other colour is kept as it is, as "#rrggbb" (custom colours, 2026-10-05).
        XCTAssertEqual(PencilConversion.colorName(.black), "#000000")
        XCTAssertEqual(PencilConversion.colorName(PencilConversion.inkColor("#2563eb")), "#2563eb")
    }
}

@MainActor
final class StudyExportTests: XCTestCase {
    /// The native export restores into the web app: tests/test_native_export.py restores the file
    /// this writes (with TEST_RUNNER_WOL_WRITE_FIXTURE=<path>).
    func testExportIsTheWebArchiveFormat() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let actions = StudyActions(context: container.mainContext, device: "Test")
        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let words = try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 6, endOffset: 12)
        let promise = try actions.savePreset(name: "Promise", palette: "Native", color: "blue", style: "box")
        let meaning = try actions.saveMeaning(identity: "meaning/native-promise", name: "Promise", color: "blue", style: "box", fromPresetUID: promise.uid)
        let mark = try actions.highlight(words, color: "blue", style: "box", preset: promise, meaning: meaning)
        try actions.saveMeaning(identity: meaning.meaningUID, name: "Assurance", color: "green", style: "box", fromPresetUID: promise.uid)
        // Given room on the right (wider than the usual 1000), so the restore checks a wide page too;
        // with a filled shape and a strip of tape (decision 76), which the web store keeps as they are,
        // and the brush pen dashed and the pencil (decision 79), whose keys the web app's restore takes too.
        var page = DrawingData(width: 1300, height: 300, paper: "grid", strokes: [
            .init(tool: "pen", color: "red", size: 4, points: [[10, 10, 0.25], [40.5, 22, 0.75]]),
            .init(tool: "marker", color: "gold", size: 22, points: [[100, 100, 0.5], [1250, 120, 0.5]]),
            .init(tool: "brush", color: "blue", size: 5, points: [[60, 200, 0.1], [300, 210, 0.9]], dash: "dashed"),
            .init(tool: "pencil", color: "#4b5563", size: 3, points: [[60, 250, 0.3], [300, 260, 0.6]]),
        ])
        page.shapes = [.init(kind: "ellipse", points: [[200, 50], [400, 50], [400, 150], [200, 150]], color: "blue", size: 3, fill: "#fef08a")]
        page.tapes = [.init(color: "#f9a8d4", pattern: "stripes", size: 30, points: [[60, 200], [700.5, 200]])]
        // Photos on the page (decision 158), cropped with a Rectangle and with a Freehand loop (lane
        // photo-crop): tests/test_native_export.py restores their crops.
        let slide = try actions.keepPagePhoto(PagePhotos.prepare(cropFixturePNG(), name: "Slide"))
        func photo(_ x: Double, _ crop: [Double]) -> DrawingData.Text {
            var t = DrawingData.Text(x: x, y: 20, width: 200, size: 24, color: "ink", text: "")
            t.padding = 0
            t.height = 150
            t.photo = slide.uid
            t.crop = crop
            return t
        }
        let cropLoop = [0.2, 0.2, 0.8, 0.25, 0.85, 0.7, 0.5, 0.9, 0.15, 0.6]
        page.texts = [photo(700, [0.1, 0.2, 0.9, 0.2, 0.9, 0.8, 0.1, 0.8]), photo(950, cropLoop)]
        let drawing = try actions.saveDrawing(page)
        let book = try actions.notebook(named: "Native study")
        let note = try actions.newNote(words, body: "Written natively\n\n" + DrawingFormat.reference(drawing.uid),
                                       highlightUID: mark.uid, notebookUID: book.uid, tags: ["native"], title: "Named natively")
        _ = try actions.edit(note, from: actions.current(note), body: "Written natively, then edited\n? Why grace?\n- ? Who seeks\n"
                             + "Prayer: That Sam would trust Him\n- **Prayer:** For the elders\nAnswered: The visa came\n\n"
                             + DrawingFormat.reference(drawing.uid))
        _ = try actions.attach(note, to: StudyActions.anchor(in: chapter, start: 4, end: 4))
        // The highlight went into the note as its title (NoteLayer.swift): the archive carries both
        // keys, and the web app's restore passes over them (tests/test_native_export.py).
        mark.noteUID = note.uid
        mark.role = "title"
        container.mainContext.insert(Bookmark(book: "Example", chapter: 1, start: 2, end: 2, label: "Grace"))
        try container.mainContext.save()
        // Daily study (archive 8), which tests/test_native_export.py restores into the web store too.
        let card = try XCTUnwrap(actions.reviewQueue(today: "2026-10-04").cards.first { $0.type == "note" })
        try actions.review(card, action: "keep", today: "2026-10-04")
        try actions.markRead(book: "Example", chapter: 1, today: "2026-10-04")
        let weekdayPlan = try actions.startPlan(kind: "custom", books: [], custom: ["Example"], days: 7, today: "2026-10-04")
        // A calendar plan keeps each day's readings (M'Cheyne's has a day without any).
        try actions.startPlan(kind: "mcheyne", books: [Library.Book(name: "Example", order: 1, testament: "OT", chapters: 1)],
                              calendar: [["Example 1"], [], ["Example 1:2-4"]], named: "M‘Cheyne’s calendar", today: "2026-10-04")
        try actions.memorize(.init(book: "Example", chapter: 1, start: 1, end: 2), sourceHash: chapter.sha256, today: "2026-10-04")
        try actions.link(.init(book: "Example", chapter: 1, start: 1, end: 1), to: .init(book: "Example", chapter: 1, start: 4, end: 4),
                         note: "Grace again")
        book.introduction = "Written natively"
        // Drafts from Claude: one waiting on other words, and a dismissed edit of the note.
        let proposed: [String: Any] = [
            "id": "draft-waiting", "kind": "new-note", "status": "pending", "resource": "NASB95", "book": "Example", "chapter": 1,
            "start": 2, "end": 2, "source_hash": chapter.sha256, "quote": "grace", "start_offset": 18, "end_offset": 23,
            "body": "Grace is a gift.", "tags_json": #"["gift"]"#, "author": "Claude", "model": "claude-opus-5-5",
            "request": "Note on grace", "sources_json": "[]", "created_at": "2026-10-05T09:14:00Z"]
        container.mainContext.insert(try actions.checkedDraft(proposed, library: library))
        let dismissed = try actions.checkedDraft(["id": "draft-dismissed", "kind": "note-edit", "note_id": note.uid,
                                                  "base_revision": try XCTUnwrap(actions.current(note)).uid, "body": "Shorter",
                                                  "author": "Claude", "model": "claude-opus-5-5", "request": "Shorten it",
                                                  "created_at": "2026-10-05T09:15:00Z"], library: library)
        container.mainContext.insert(dismissed)
        try actions.dismiss(dismissed)
        // A topic study: a passage and the note (tests/test_native_export.py restores it).
        try actions.createStudy(title: "Grace natively", query: "grace", introduction: "Made natively.", items: [
            StudyItem(kind: "passage", locator: ["book": "Example", "chapter": 1, "start": 2, "end": 2], snapshot: ["label": "Example 1:2"], addedAt: ""),
            TopicStudies.item(note: note, body: "Written natively"),
        ], library: library)
        // w1-doctrine: its summary and headings ride in its topic_studies row (tests/test_native_export.py).
        if let grace = actions.topicStudies().first(where: { $0.title == "Grace natively" }) {
            try actions.updateStudy(grace, summary: "Written last, natively.", library: library)
            let given = try actions.addHeading(to: grace, title: "Given natively")
            try actions.group(grace, keys: ["passage:Example|1|2|2"], under: given)
            try actions.removeHeading(try actions.addHeading(to: grace, title: "Removed natively"))
        }
        // A saved filter (tests/test_native_export.py checks the web app accepts its definition).
        try actions.saveFilter(NoteFilter(query: "natively", book: "Example", dates: .week, sort: "canon", content: "mixed"), named: "Written natively")
        // A sermon heard (SermonRecord.swift): its page has no Scripture words, so it goes in
        // `sermon_study`, which the web app's restore leaves alone (tests/test_native_export.py).
        let sermon = try actions.startSermon(title: "Grace heard", speaker: "Pastor Ann", heldOn: "2026-10-04",
                                             passage: PassageRef(book: "Example", chapter: 1, verse: 1, endChapter: nil, endVerse: 2), speakerReads: "ESV")
        // N4: immutable drop occurrence and its sermon leaf/page, alongside N2/N3/N5/N7 data.
        let scrollAnchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        sermon.startedAt = drawing.createdAt
        let scrollDrop = WritingPiece(uid: "fixture-sermon-drop", placeKind: "scroll", placeUID: sermon.uid, anchor: scrollAnchor, space: "word-em",
            elements: [.make(SermonScroll.Verse(.init(book: "Example", chapter: 1, verse: 2)), kind: "verse", id: "fixture-sermon-verse")], createdAt: drawing.createdAt, device: "")
        scrollDrop.sessionUID = sermon.uid; container.mainContext.insert(scrollDrop)
        let sermonLeaf = WritingLeaf(uid: SermonScroll.leafUID(sermon.uid, anchor: scrollAnchor), anchor: scrollAnchor, title: "Synthetic sermon leaf", at: drawing.createdAt)
        sermonLeaf.kind = "sermon"; sermonLeaf.sessionUID = sermon.uid; container.mainContext.insert(sermonLeaf)
        let sermonInk = WritingPiece(uid: "fixture-sermon-leaf-piece", placeKind: "leaf", placeUID: sermonLeaf.uid, anchor: scrollAnchor, space: "drawing-1000",
            elements: [.make(DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: [[70, 40, 0.5], [120, 80, 0.7]]), kind: "stroke", id: "fixture-sermon-stroke")], createdAt: drawing.createdAt, device: "")
        sermonInk.sessionUID = sermon.uid; sermonInk.pageUID = scrollDrop.uid
        sermonInk.pageGeometryJSON = WritingLeaves.Geometry(.init(height: 300, paper: "plain", strokes: [])).json
        container.mainContext.insert(sermonInk)
        let recording = try actions.setRecording(sermon, choice: .init(kind: "audio", link: "https://example.invalid/synthetic.mp3", startsAt: 74))
        let span = try actions.startListening(sessionUID: sermon.uid, recordingUID: XCTUnwrap(SermonRecordings.sourceUID(recording)), seconds: 74, rate: 1.5)
        try actions.endListening(startUID: span.uid, seconds: 89)
        try actions.removeRecording(sermon)
        try actions.addPage(to: sermon, body: "Heard on Sunday: the Shepherd seeks")
        try actions.put(note, in: sermon, part: "study")
        let citation = try actions.cite(PassageRef(book: "Example", chapter: 1, verse: 4, endChapter: nil, endVerse: nil), in: sermon)
        citation.citedAt = ISO8601DateFormatter().date(from: "2026-10-04T10:42:00Z")
        // A built-in template he changed, and the church's outline kept with the sermon, pasted and a
        // made-up PDF (lane H), go in sermon_study too (tests/test_native_export.py, test_native_cli.py).
        try actions.saveSermonTemplate(name: "Outline", paper: "lined", headings: ["Text", "Points"], editing: "builtin:outline")
        try actions.attachOutline(to: sermon, text: "I. The Shepherd seeks\nII. The sheep is found", name: "Bulletin outline")
        try actions.attachOutline(to: sermon, file: SermonExtrasTests.madeUpPDF(), name: "Made-up handout")
        // A pen set and a study arrangement (StudySetups.swift) go in `study_setups`, which the web
        // app's restore leaves alone (tests/test_native_export.py).
        var pens = DrawingTools()
        pens.pen.colors = ["ink", "#1e40af"]
        try actions.savePenSet(pens.pens, named: "Sermon pens")
        try actions.saveArrangement(StudyArrangement.Setup(beside: ["matthew-henry"], besideOpen: true), named: "Henry beside")
        // His words for the drawing's handwriting (idea 56), in the archive's `handwriting`.
        try actions.correctHandwriting(drawing.uid, to: "Grace written by hand", recognized: "Grcce wrtten")
        // Questions and prayers (Questions.swift): a question flagged on the handwriting and a typed
        // one answered; a prayer marked on the handwriting and a typed one answered from a list, in
        // `question_study` (tests/test_native_cli.py reads them with `wol questions` and `wol prayers`).
        try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 20, y: 5, width: 64, height: 64), label: "Called how?")
        try actions.answer(XCTUnwrap(actions.questions(of: note).first { $0.text == "Why grace?" }), text: "Because God is kind.")
        try actions.flagQuestion(on: note, drawing: drawing.uid, region: CGRect(x: 200, y: 40, width: 300, height: 60), label: "For the church",
                                 purpose: .prayer)
        try actions.answer(XCTUnwrap(actions.questions(of: note, purpose: .prayer).first { $0.text == "For the elders" }), text: "They met.")
        // Ink on the words (ScriptureInk.swift), in `scripture_ink` (`wol ink` reads it).
        try actions.addInk(on: words, strokes: [InkStroke(color: "red", width: 0.09, points: [[-0.2, -0.1, 0.5], [2.4, 1.2, 0.5]])])
        // Writing on the page (PageWriting.swift), in `page_writing` (`wol writing` reads it).
        let room = try actions.openRoom(book: "Example", chapter: 1, start: 1, end: 1, lineEms: 1.52, keep: true)
        let roomLine = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 8, 0.5], [160, 12, 0.5]])
        // Written with a second line, then that line erased: a removal (lane N2), in `writing_changes`;
        // and an earlier version as an older build kept one, in `page_writing.earlier`
        // (tests/test_native_export.py; lane ni-fixes, W1-01).
        let secondLine = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 40, 0.5], [160, 44, 0.5]])
        try actions.write(room, strokes: [roomLine, secondLine], height: 4.56)
        try actions.write(room, strokes: [roomLine], height: 4.56, base: room.drawn)
        XCTAssertEqual(actions.standingRemovals(room.uid).count, 1)
        actions.keepEarlier(room, bytes: try PageWritings.encoded([roomLine, secondLine]))
        try container.mainContext.save()
        XCTAssertEqual(actions.earlierWriting(of: room.uid).count, 1)
        // A margin section's typed lines (the Mac's, lane B).
        try actions.addSection(book: "Example", chapter: 1, start: 2, end: 2, text: "Grace upon grace", height: 0)
        // A made-up book he read and marked Finished (lane Lib): book_study.places carries finished_at
        // and reopened_at, which the web app's restore and `wol` take (tests/test_native_export.py).
        container.mainContext.insert(ReadingPlace(uid: "book:made-up", key: "made-up", number: 2, paragraph: 3, title: "Chapter 1"))
        // And a made-up scanned book's page (lane BOOK, W1-29): its place goes out and comes back.
        let scan = ReadingPlace(uid: "facsimile:made-up-scan", key: "made-up-scan", number: 41, paragraph: 1, title: "p. 40")
        scan.updatedAt = .now.addingTimeInterval(-60)
        container.mainContext.insert(scan)
        try container.mainContext.save()
        // The plan read on weekdays with a day skipped (lane Plan reading days): reading_days on its
        // row, one reading_plan_skips row, which `wol` reads (tests/test_native_export.py).
        try actions.setReadingDays(weekdayPlan, weekdays: ["mon", "wed", "fri"], today: "2026-10-04")
        try actions.skipPlanDay(weekdayPlan, day: "2026-10-05")
        XCTAssertTrue(try actions.setFinished("book:made-up", finished: true))

        let workflow = try actions.startWorkflow(StudyWorkflows.builtIns[0], anchor: words, title: "Reading natively", uid: "fixture-workflow")
        try actions.attachWorkflowAnswer(workflow, step: "observe", note: note)
        try actions.moveWorkflow(workflow, to: "questions", skip: true)
        let clippingCollection = try actions.makeClippingCollection(uid: "native-clippings", title: "Invented research", introduction: "My introduction")
        let clippingSource = ClippingSource(kind: "article", resource: "library:invented", title: "Invented Dictionary", author: "A. Writer", place: "Entry", key: "ENTRY")
        let clipping = try actions.keepClipping(uid: "native-clipping", collection: clippingCollection.uid, excerpt: "Made-up research excerpt", source: clippingSource, comment: "My comment")
        XCTAssertEqual(clipping.uid, "native-clipping~b2c9e9daa1bb8b957ac79a1bacb1f055677613ba1f0f98ab51333b1310c8ac11")
        // Simulate both devices importing the same archive offline, then receiving both rows.
        // The cross-language fixture must still have just one logical ID per record.
        let duplicateCollection = ClippingCollection(uid: clippingCollection.uid, title: clippingCollection.title, rank: clippingCollection.rank)
        duplicateCollection.introduction = "My earlier introduction"
        duplicateCollection.createdAt = clippingCollection.createdAt; duplicateCollection.updatedAt = clippingCollection.createdAt
        let duplicateClipping = try Clipping(uid: clipping.uid, collectionUID: clipping.collectionUID, rank: clipping.rank, excerpt: clipping.excerpt, source: clippingSource)
        duplicateClipping.createdAt = clipping.createdAt; duplicateClipping.updatedAt = clipping.updatedAt
        let comment = try XCTUnwrap(try actions.clippingCommentHeads(clipping.uid).first)
        let duplicateComment = ClippingCommentRevision(uid: comment.uid, clippingUID: clipping.uid, parentUID: comment.parentUID, comment: comment.comment)
        duplicateComment.createdAt = comment.createdAt
        container.mainContext.insert(duplicateCollection); container.mainContext.insert(duplicateClipping); container.mainContext.insert(duplicateComment)
        try container.mainContext.save()
        let leaf = WritingLeaf(uid: "fixture-leaf", anchor: words, title: "Synthetic leaf", at: drawing.createdAt)
        leaf.order = 0.5; leaf.minHeight = 300; container.mainContext.insert(leaf)
        let element = WritingElement.make(DrawingData.Stroke(tool: "pen", color: "red", size: 4, points: [[10, 10, 0.5], [1250, 120, 0.5]]), kind: "stroke", id: "fixture-leaf-element")
        let leafPhoto = WritingElement.make(photo(400, cropLoop), kind: "text", id: "fixture-leaf-photo")
        let leafPiece = WritingPiece(uid: "fixture-leaf-piece", placeKind: "leaf", placeUID: leaf.uid, anchor: words, space: "drawing-1000", elements: [element, leafPhoto], createdAt: drawing.createdAt, device: "")
        leafPiece.pageUID = "fixture-leaf-page"
        leafPiece.pageGeometryJSON = WritingLeaves.Geometry(DrawingData(width: 1300, height: 700, paper: "grid", strokes: [])).json
        container.mainContext.insert(leafPiece)
        container.mainContext.insert(HandwritingCorrection(uid: "fixture-leaf-correction", drawingUID: "", text: "Synthetic corrected words", recognized: "Synthetic words", device: "Test", createdAt: drawing.createdAt, pieceUID: leafPiece.uid))
        container.mainContext.insert(ReferenceChoice(uid: "fixture-reference-choice", pieceUID: leafPiece.uid, reference: "Leviticus 11:44", elementIDs: [element.id], at: drawing.createdAt, device: "iPad"))
        container.mainContext.insert(ReferenceChoice(uid: "fixture-reference-takeback", pieceUID: leafPiece.uid, reference: "Leviticus 11:44", elementIDs: [element.id], action: "takeBack", undoes: "fixture-reference-choice", at: drawing.createdAt, device: "Mac"))
        let continuation = WritingPiece(uid: "fixture-leaf-continuation-piece", placeKind: "leaf", placeUID: leaf.uid, anchor: words,
            space: "drawing-1000", elements: [WritingElement.make(DrawingData.Stroke(tool: "pen", color: "red", size: 4,
                points: [[100, 20, 0.5], [200, 40, 0.5]]), kind: "stroke", id: "fixture-leaf-continuation-element")], createdAt: drawing.createdAt, device: "")
        continuation.pageUID = "fixture-leaf-continuation"
        continuation.pageGeometryJSON = WritingLeaves.Geometry(DrawingData(width: 1300, height: 150, paper: "grid", strokes: []), continuationOf: "fixture-leaf-page").json
        container.mainContext.insert(continuation)
        // Lane tall-pages: a page grown past the old 6,000 units, with a stroke written below them
        // (tests/test_native_export.py reads it as a tall page and restores the archive).
        let tallPage = WritingPiece(uid: "fixture-leaf-tall-piece", placeKind: "leaf", placeUID: leaf.uid, anchor: words,
            space: "drawing-1000", elements: [WritingElement.make(DrawingData.Stroke(tool: "pen", color: "red", size: 4,
                points: [[100, 8000, 0.5], [200, 8040, 0.5]]), kind: "stroke", id: "fixture-leaf-tall-element")], createdAt: drawing.createdAt, device: "")
        tallPage.pageUID = "fixture-leaf-tall-page"
        tallPage.pageGeometryJSON = WritingLeaves.Geometry(DrawingData(width: 1300, height: 12_000, paper: "grid", strokes: [])).json
        container.mainContext.insert(tallPage)
        let leafFlag = QuestionFlag(uid: "fixture-leaf-question")
        // The CLI fixture's first ink flag belongs to the legacy note. Keep this later leaf
        // flag later even when fixture setup creates several flags in the same millisecond.
        leafFlag.createdAt = (actions.fetch(QuestionFlag.self).map(\.createdAt).max() ?? drawing.createdAt).addingTimeInterval(0.01)
        leafFlag.updatedAt = leafFlag.createdAt
        leafFlag.leafUID = leaf.uid; leafFlag.pageUID = "fixture-leaf-page"; leafFlag.elementIDsJSON = WritingRule.json([element.id])
        leafFlag.region = CGRect(x: 1240, y: 110, width: 30, height: 30); leafFlag.label = "Synthetic leaf question"
        container.mainContext.insert(leafFlag)
        // Schema wave: a removed cross-chapter note, a live capture with filing/review and
        // both draft states, and one device's weekly count (synthetic text only).
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2").replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        let cross = try StudyActions.anchor(in: library, passage: PassageRef(book: "Example", chapter: 1, verse: 4, endChapter: 2, endVerse: 2))
        let crossing = Note(uid: "native-cross-chapter", anchor: cross)
        container.mainContext.insert(crossing)
        _ = try actions.edit(crossing, from: nil, body: "Across the chapter boundary")
        try actions.trash(crossing)
        let acceptedCapture = Draft(uid: "native-capture-accepted", kind: "new-note")
        acceptedCapture.anchor = .noPassage("native-capture"); acceptedCapture.body = "Captured between studies"
        acceptedCapture.modelName = "test-model"; acceptedCapture.request = "Keep this synthetic capture"
        acceptedCapture.notebookUID = book.uid; acceptedCapture.tagsJSON = "[\"native\"]"
        container.mainContext.insert(acceptedCapture)
        let acceptedRevision = try actions.accept(acceptedCapture)
        let capture = try XCTUnwrap(actions.note(acceptedRevision.noteUID))
        let captureCard = try XCTUnwrap(actions.reviewItems().first { $0.uid == capture.uid })
        _ = try actions.review(captureCard, action: "keep", today: "2026-10-04")
        let pendingCapture = Draft(uid: "native-capture-pending", kind: "new-note")
        pendingCapture.anchor = .noPassage("native-pending-capture"); pendingCapture.body = "A pending capture"
        pendingCapture.modelName = "test-model"; pendingCapture.request = "Keep this synthetic capture"
        container.mainContext.insert(pendingCapture)
        let use = FeatureUse(uid: "compare.translations|fixture-device|2026-W44", featureID: "compare.translations", deviceID: "fixture-device", deviceKind: "mac", bucket: "2026-W44", count: 3)
        let start = FeatureUse(uid: "\(FeatureUse.countingStartID)|fixture-device", featureID: FeatureUse.countingStartID, deviceID: "fixture-device", deviceKind: "mac", bucket: "", count: 0)
        use.updatedAt = ISO8601DateFormatter().date(from: "2026-10-29T12:00:00Z")!
        start.updatedAt = ISO8601DateFormatter().date(from: "2026-10-26T12:00:00Z")!
        container.mainContext.insert(use); container.mainContext.insert(start)
        // Up next (lane reshelving): the Mac put a work on, the iPad took it off (a second copy of the
        // iPad's from a restore meeting CloudKit's original), and another work on.
        let upNextAt = ISO8601DateFormatter().date(from: "2026-11-05T12:00:00Z")!
        for (uid, device, generation, on) in [("book:made-up", "fixture-mac", 2, true), ("book:made-up", "fixture-ipad", 3, false),
                                              ("book:made-up", "fixture-ipad", 3, false), ("source:fixture-topics", "fixture-mac", 1, true)] {
            container.mainContext.insert(UpNextEntry(uid: uid, device: device, generation: generation, onList: on, title: "Synthetic \(uid)", changedAt: upNextAt))
        }
        // w1-inductive: a made-up word highlighted through a book, for the fixture's `marked_words`
        // (tests/test_native_export.py MarkedWordsFixtureTests).
        let markedAt = ISO8601DateFormatter().date(from: "2026-11-27T10:00:00Z")!
        let marked = MarkedWord(uid: "fixture-marked-word", book: "Example", word: "Wind", strong: "G9001", original: "", match: .original,
                                look: KeyWordLook(color: "purple", style: "fill", meaningUID: nil), device: "fixture-mac")
        marked.createdAt = markedAt; marked.updatedAt = markedAt
        container.mainContext.insert(marked)
        // My words (lane my-words): a kept word, two copies of it, review on: one merged row out.
        try actions.keepWord(strong: "G26", lemma: "ἀγάπη", at: WordAt(book: "Example", chapter: 1, verse: 1, position: 2))
        try actions.reviewWord("G26", on: true, today: "2026-10-29")
        container.mainContext.insert(StudiedWord(strong: "G0026", lemma: "ἀγάπη", at: WordAt(book: "Example", chapter: 1, verse: 1), now: Date(timeIntervalSince1970: 1_000)))
        // Lane study-board-zones (data-safety S4): a book's board with a zone and Book notes, each written on, for
        // the fixture's `board_writing` and its `study_boards` row with the book and zones.
        let fixtureBoard = try actions.createStudyBoard(title: "The King Has Come", book: "Matthew")
        let fixtureZone = try actions.addBoardZone(fixtureBoard, title: "Beatitudes", chapters: [5], x: 40, y: 40, width: 400, height: 300, uid: "fixture-zone")
        // Lane board-text-boxes: a text card sized and typed in twice, its height and stamps in `cards_json`.
        let fixtureCard = try actions.addStudyBoardCard(fixtureBoard, card: StudyBoardCard(id: "fixture-text-card", kind: .text, title: "", body: "Blessed", x: 600, y: 100, height: 220, wordsAt: Date(timeIntervalSinceReferenceDate: 800_000_000)))
        try actions.writeStudyBoardCard(fixtureBoard, cardID: fixtureCard.id, title: "", body: "Blessed are **the poor**", from: ("", "Blessed"))
        try actions.writeLeaf(fixtureZone, page: "fixture-zone-page", baseline: [], drawing: DrawingData(width: 400, height: 300, paper: DrawingFormat.zonePaper,
            strokes: [.init(tool: "pen", color: "blue", size: 4, points: [[-20, 40, 0.5], [450, 320, 0.5]])]))
        try actions.writeLeaf(try actions.openAreaLeaf(fixtureBoard), page: "fixture-board-page", baseline: [],
            drawing: DrawingData(width: 6000, height: 24000, paper: DrawingFormat.zonePaper, strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[60, 520, 0.5], [400, 540, 0.5]])]))
        try container.mainContext.save()
        // Lane journal (docs/lanes/journal.md): a journal day as its page's first save leaves it, with a passage cited:
        // a `sermon_study.sermons` row whose id is `journal-<day>`, its own leaf in `writing_leaves`, and in
        // `writing_pieces` the printed SWORD section and a stroke (tests/test_native_export.py reads the day through
        // server/journal.py, never among the sermons). A made-up day, not one tests/test_journal.py makes up.
        let journalDay = "2026-11-14"
        let journal = try actions.ensureJournalDay(journalDay)
        let journalLeaf = try actions.sermonLeaf(journal, saving: false)
        let journalPage = JournalDays.firstPage(journalDay)
        XCTAssertTrue(try actions.beginJournalDay(journal, leaf: journalLeaf, page: journalPage))
        var journalInk = JournalDays.startPage()
        journalInk.strokes = [.init(tool: "pen", color: "ink", size: 4, points: [[100, 700, 0.5], [220, 760, 0.5]])]
        try actions.writeLeaf(journalLeaf, page: journalPage, baseline: JournalDays.headingElements(journalDay), drawing: journalInk)
        try actions.cite(PassageRef(book: "Example", chapter: 1, verse: 3, endChapter: nil, endVerse: nil), in: journal)
        try container.mainContext.save()
        // Lane own-books: a book the person added goes out as its own_books row (its pages, never its file).
        let ownPages = OwnBooks.Content(sections: [.init(title: "Chapter 1", depth: 0, body: OwnBookReader.body([.init(kind: "p", spans: [.text("Grace upon grace.")])]), words: 3)])
        container.mainContext.insert(OwnBook(uid: "own-0123456789abcdef", title: "A Fixture Book", author: "A. Writer", fileName: "fixture.pdf", kind: "pdf",
                                             split: "outline", content: ownPages.encoded(), fileSHA: String(repeating: "f", count: 64), sections: 1, words: 3, references: 0))
        // Lane Commentary templates: Your order with the other works in his order, and a removed template,
        // go out in commentary_order and come back (the web app's restore keeps the section as it is).
        try actions.setCommentaryOrder(CommentaryOrder.Template(works: ["fixture-work-a"], others: ["fixture-work-c", "fixture-work-b"]),
                                       at: Date(timeIntervalSince1970: 2_000))
        container.mainContext.insert(CommentaryOrder(uid: "fixture-template", name: "Gospels", template: CommentaryOrder.Template(works: ["fixture-work-b"]),
                                                     at: Date(timeIntervalSince1970: 2_000)))
        try actions.removeCommentaryTemplate("fixture-template", at: Date(timeIntervalSince1970: 3_000))
        try container.mainContext.save()
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let boardWriting = try XCTUnwrap(archive["board_writing"] as? [String: Any])
        XCTAssertEqual(Set(((boardWriting["leaves"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }),
                       ["fixture-zone", StudyBoards.openAreaUID(fixtureBoard.uid)])
        XCTAssertEqual(((boardWriting["pieces"] as? [[String: Any]]) ?? []).count, 2)
        let boardRows = try XCTUnwrap(archive["study_boards"] as? [[String: Any]])
        XCTAssertTrue(boardRows.contains { $0["id"] as? String == fixtureBoard.uid && $0["book"] as? String == "Matthew"
            && ($0["zones_json"] as? String)?.contains("fixture-zone") == true }, "\(boardRows)")
        let questionRows = try XCTUnwrap((archive["question_study"] as? [String: Any])?["questions"] as? [[String: Any]])
        XCTAssertEqual(questionRows.first { $0["kind"] as? String == "ink" }?["drawing_id"] as? String, drawing.uid)
        XCTAssertEqual(questionRows.last?["id"] as? String, leafFlag.uid)
        let studied = try XCTUnwrap(archive["studied_words"] as? [[String: Any]])
        XCTAssertEqual(studied.map { $0["id"] as? String }, ["word/G0026"], "Two copies of one word export as one row")
        XCTAssertEqual(studied.first?["reviewing"] as? Bool, true)
        let clippingRows = try XCTUnwrap(archive["clippings"] as? [String: Any])
        for key in ["collections", "cards", "comments"] { XCTAssertEqual((clippingRows[key] as? [Any])?.count, 1, "Physical duplicate UIDs must export once") }
        XCTAssertEqual(((clippingRows["collections"] as? [[String: Any]])?.first?["versions"] as? [Any])?.count, 2)
        XCTAssertEqual(archive["schema_version"] as? Int, 8)
        let writingRows = try XCTUnwrap(archive["writing_pieces"] as? [[String: Any]])
        for row in writingRows {
            let stamp = try XCTUnwrap(row["created_at"] as? String)
            XCTAssertNotNil(stamp.range(of: #"\.\d{9}Z$"#, options: .regularExpression), "writing dates keep page order through restore")
        }
        // Lane journal: the day goes out as a sermon record by its own id, once, with its leaf, the printed section's
        // piece and the stroke's, on one page 1900 × 6000.
        let journalUID = try XCTUnwrap(JournalDays.uid(journalDay))
        let sermonRows = try XCTUnwrap((archive["sermon_study"] as? [String: Any])?["sermons"] as? [[String: Any]])
        XCTAssertEqual(sermonRows.filter { $0["id"] as? String == journalUID }.count, 1, "the journal day's record")
        XCTAssertEqual(sermonRows.filter { JournalDays.isJournal($0["id"] as? String) }.count, 1)
        XCTAssertNotNil(WebImport.date(sermonRows.first { $0["id"] as? String == journalUID }?["started_at"]), "begun by its first writing")
        XCTAssertTrue((archive["writing_leaves"] as? [[String: Any]] ?? []).contains { $0["id"] as? String == SermonScroll.leafUID(journalUID) },
                      "the journal day's leaf")
        let journalRows = writingRows.filter { $0["session_id"] as? String == journalUID }
        XCTAssertEqual(Set(journalRows.compactMap { $0["id"] as? String }).count, 2, "the printed section and the stroke")
        XCTAssertTrue(journalRows.contains { $0["id"] as? String == JournalDays.sectionPiece(journalDay) }, "the printed section's piece")
        XCTAssertEqual(Set(journalRows.compactMap { $0["page_id"] as? String }), [journalPage], "one page, the day's own")
        let places = try XCTUnwrap((archive["book_study"] as? [String: Any])?["places"] as? [[String: Any]])
        XCTAssertEqual(places.map { $0["book"] as? String }, ["book:made-up", "facsimile:made-up-scan"])
        XCTAssertNotNil(WebImport.date(places[0]["finished_at"]))
        XCTAssertTrue(places[0]["reopened_at"] is NSNull)
        let notes = try XCTUnwrap(archive["notes"] as? [[String: Any]])
        XCTAssertEqual(notes[0]["revision"] as? String, actions.current(note)?.uid)
        XCTAssertEqual((archive["revisions"] as? [Any])?.count, 3)
        let drawings = try XCTUnwrap(archive["drawings"] as? [[String: Any]])
        // The photo's uid is new each run: PHOTO stands for it.
        XCTAssertEqual((drawings[0]["data"] as? String)?.replacingOccurrences(of: slide.uid, with: "PHOTO"),
                       ##"{"v":1,"width":1300,"height":300,"paper":"grid","strokes":[{"tool":"pen","color":"red","size":4.0,"points":[[10.0,10.0,0.25],[40.5,22.0,0.75]]},{"tool":"marker","color":"gold","size":22.0,"points":[[100.0,100.0,0.5],[1250.0,120.0,0.5]]},{"tool":"brush","color":"blue","size":5.0,"points":[[60.0,200.0,0.1],[300.0,210.0,0.9]],"dash":"dashed"},{"tool":"pencil","color":"#4b5563","size":3.0,"points":[[60.0,250.0,0.3],[300.0,260.0,0.6]]}],"texts":[{"x":700.0,"y":20.0,"width":200.0,"size":24.0,"color":"ink","text":"","padding":0.0,"height":150.0,"photo":"PHOTO","crop":[0.1,0.2,0.9,0.2,0.9,0.8,0.1,0.8]},{"x":950.0,"y":20.0,"width":200.0,"size":24.0,"color":"ink","text":"","padding":0.0,"height":150.0,"photo":"PHOTO","crop":[0.2,0.2,0.8,0.25,0.85,0.7,0.5,0.9,0.15,0.6]}],"shapes":[{"kind":"ellipse","points":[[200.0,50.0],[400.0,50.0],[400.0,150.0],[200.0,150.0]],"color":"blue","size":3.0,"fill":"#fef08a"}],"tapes":[{"color":"#f9a8d4","pattern":"stripes","size":30.0,"points":[[60.0,200.0],[700.5,200.0]]}]}"##)
        // And it comes back in, unchanged, by ID.
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(other) {} }
        let report = try WebImport.run(data, context: other.mainContext, library: library)
        let restoredOrders = StudyActions(context: other.mainContext)
        XCTAssertEqual(restoredOrders.commentaryOrder(), CommentaryOrder.Template(works: ["fixture-work-a"], others: ["fixture-work-c", "fixture-work-b"]))
        XCTAssertEqual(restoredOrders.removedCommentaryTemplates().map(\.uid), ["fixture-template"], "a removed template comes back removed")
        XCTAssertEqual(restoredOrders.commentaryTemplates().map(\.uid), [CommentaryOrder.mine])
        XCTAssertEqual([report.notes, report.revisions, report.highlights, report.notebooks, report.tags, report.bookmarks, report.drawings,
                        report.drafts, report.sermons, report.sermonRecordings, report.listeningSpans, report.setups, report.questions],
                       [4, 5, 1, 1, 1, 1, 1, 4, 9, 1, 2, 2, 5])  // sermons: 7 and (lane journal) the day's record and its passage
        XCTAssertEqual((archive["notes"] as? [Any])?.count, 2, "the sermon's page is in sermon_study, not the Bible's notes")
        let restoredArchive = try StudyExport.build(other.mainContext)
        for key in ["reference_choices", "writing_leaves", "writing_pieces", "writing_changes", "question_study"] {
            XCTAssertEqual(try JSONSerialization.data(withJSONObject: archive[key]!, options: [.sortedKeys]), try JSONSerialization.data(withJSONObject: restoredArchive[key]!, options: [.sortedKeys]), key)
        }
        // The note's title goes out and comes back (the web app's restore passes over it).
        XCTAssertEqual(notes[0]["title"] as? String, "Named natively")
        XCTAssertEqual(StudyActions(context: other.mainContext).note(note.uid)?.title, "Named natively")
        // And Finished.
        XCTAssertTrue(StudyActions(context: other.mainContext).isFinished("book:made-up"))
        // And Up next: one row per (uid, device), the iPad's removal still winning.
        XCTAssertEqual((archive["up_next"] as? [Any])?.count, 3, "the duplicate pair exports once")
        XCTAssertEqual(try other.mainContext.fetchCount(FetchDescriptor<UpNextEntry>()), 3)
        XCTAssertFalse(StudyActions(context: other.mainContext).isOnUpNext(["book:made-up"]))
        XCTAssertTrue(StudyActions(context: other.mainContext).isOnUpNext(["source:fixture-topics"]))
        // w1-inductive: the word highlighted through a book goes out and comes back.
        XCTAssertEqual((archive["marked_words"] as? [[String: Any]])?.map { $0["id"] as? String }, ["fixture-marked-word"])
        XCTAssertEqual(StudyActions(context: other.mainContext).markedWords().map(\.uid), ["fixture-marked-word"])
        // And the plan's reading days and its skipped day.
        let restoredPlan = try XCTUnwrap(try other.mainContext.fetch(FetchDescriptor<ReadingPlan>()).first { $0.uid == weekdayPlan.uid })
        XCTAssertEqual([restoredPlan.readingDays, restoredPlan.readingDaysFrom], ["mon,wed,fri", "2026-10-04"])
        XCTAssertEqual(StudyActions(context: other.mainContext).skips(of: restoredPlan), ["2026-10-05"])
        // And the scanned book's page.
        let restoredScan = try other.mainContext.fetch(FetchDescriptor<ReadingPlace>()).first { $0.uid == "facsimile:made-up-scan" }
        XCTAssertEqual(restoredScan?.number, 41)
        XCTAssertEqual(restoredScan?.title, "p. 40")
        // And My words, with its review switch.
        XCTAssertEqual(StudyActions(context: other.mainContext).studiedWord("G26")?.reviewing, true)
        // And the handwriting's corrected words.
        let handwriting = try XCTUnwrap(archive["handwriting"] as? [String: Any])
        XCTAssertEqual((handwriting["corrections"] as? [[String: Any]])?.first(where: { $0["piece_id"] is NSNull })?["text"] as? String, "Grace written by hand")
        XCTAssertEqual((handwriting["corrections"] as? [[String: Any]])?.first(where: { $0["piece_id"] as? String == "fixture-leaf-piece" })?["text"] as? String, "Synthetic corrected words")
        XCTAssertEqual(StudyActions(context: other.mainContext).fetch(ReferenceChoice.self).count, 2)
        XCTAssertEqual(StudyActions(context: other.mainContext).fetch(HandwritingCorrection.self).first(where: { $0.pieceUID == "fixture-leaf-piece" })?.text, "Synthetic corrected words")
        XCTAssertEqual(StudyActions(context: other.mainContext).handwritingCorrections()[drawing.uid]?.text, "Grace written by hand")
        XCTAssertEqual(StudyActions(context: other.mainContext).pageWritings(book: "Example", chapter: 1).map { $0.text ?? $0.uid }, [room.uid, "Grace upon grace"])
        let earlierRows = try XCTUnwrap((archive["page_writing"] as? [String: Any])?["earlier"] as? [[String: Any]])
        XCTAssertEqual(earlierRows.map { $0["writing_id"] as? String }, [room.uid])
        XCTAssertEqual(StudyActions(context: other.mainContext).earlierWriting(of: room.uid).map(\.event.uid), earlierRows.map { $0["id"] as? String })
        // Lane tall-pages: the page grown past the old limit goes out with its geometry as stored and
        // comes back a tall page, its stroke where it was written.
        let tallRow = try XCTUnwrap(writingRows.first { $0["id"] as? String == "fixture-leaf-tall-piece" })
        XCTAssertEqual((tallRow["page_geometry"] as? [String: Any])?["height"] as? Int, 12_000)
        let restoredActions = StudyActions(context: other.mainContext)
        let restoredTall = try XCTUnwrap(restoredActions.leafPages(try XCTUnwrap(restoredActions.leaf(leaf.uid))).first { $0.0 == "fixture-leaf-tall-page" }?.1)
        XCTAssertEqual(restoredTall.height, 12_000)
        XCTAssertEqual(restoredTall.strokes.first?.points, [[100, 8000, 0.5], [200, 8040, 0.5]])
        XCTAssertTrue(WritingLeaves.isTall(restoredTall))
        // Lane journal: the day comes back a journal day, never a sermon, with its page as it was written.
        XCTAssertEqual(restoredActions.journalDays().map(\.uid), [journalUID])
        XCTAssertFalse(restoredActions.sermons().contains { $0.isJournalDay }, "a journal day among the sermons")
        XCTAssertEqual(restoredActions.journalFirstPassages()[journalUID], "Example 1:3")
        let restoredJournal = try XCTUnwrap(restoredActions.leafPages(try XCTUnwrap(restoredActions.leaf(SermonScroll.leafUID(journalUID)))).first { $0.0 == journalPage }?.1)
        XCTAssertEqual([restoredJournal.width, restoredJournal.height], [JournalDays.width, JournalDays.height])
        XCTAssertEqual(restoredJournal.texts.map(\.text).sorted(), JournalDays.headingBoxes().map(\.text).sorted(), "each printed line once, not twice")
        XCTAssertEqual(restoredJournal.strokes.first?.points, [[100, 700, 0.5], [220, 760, 0.5]])
        let restoredCard = try XCTUnwrap(restoredActions.studyBoard(fixtureBoard.uid).flatMap { restoredActions.boardCards($0).first })
        let sentCard = try XCTUnwrap(actions.boardCards(fixtureBoard).first)
        XCTAssertEqual(restoredCard, sentCard, "a text card comes back whole")
        XCTAssertEqual([restoredCard.height, Double(restoredCard.wordsPast?.count ?? 0)], [220, 1])
        if let path = ProcessInfo.processInfo.environment["WOL_WRITE_FIXTURE"] {
            try data.write(to: URL(fileURLWithPath: path))
        }
    }

    func testWritingPieceOrderSurvivesDatePrecisionOnRoundTrip() throws {
        let first = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let second = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "synthetic", quote: "Synthetic", startOffset: 0, endOffset: 9)
        for (uid, time) in [("z-first", 1000.0001), ("a-next", 1000.0002)] {
            let piece = WritingPiece(uid: uid, placeKind: "leaf", placeUID: "leaf", anchor: anchor, space: "drawing-1000", elements: [], createdAt: Date(timeIntervalSince1970: time), device: "Test")
            piece.pageUID = "page"; first.mainContext.insert(piece)
        }
        try first.mainContext.save()
        let before = WritingArchive.exportRows(StudyActions(context: first.mainContext), inks: [], writing: [], iso: StudyExport.iso).bible
        _ = try WritingArchive.importRows(pieces: try XCTUnwrap(before["pieces"] as? [[String: Any]]), changes: [], legacy: [:], context: second.mainContext, newInk: [], newWriting: [])
        try second.mainContext.save()
        let after = WritingArchive.exportRows(StudyActions(context: second.mainContext), inks: [], writing: [], iso: StudyExport.iso).bible
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: before["pieces"]!, options: .sortedKeys),
                       try JSONSerialization.data(withJSONObject: after["pieces"]!, options: .sortedKeys), "dates round to milliseconds in the archive; row order must use that same precision")
    }

    func testBackupsKeepThirtyDaysAndTwelveMonths() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "wol-backups-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        let start = try XCTUnwrap(day.date(from: "2025-01-01"))
        for i in 0..<640 {  // daily files for most of two years
            let name = "study-\(day.string(from: start.addingTimeInterval(Double(i) * 86_400))).json"
            FileManager.default.createFile(atPath: dir.appending(path: name).path, contents: Data("{}".utf8))
        }
        Backups.prune(dir)
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertEqual(kept.count, 42)
        XCTAssertEqual(kept.last, "study-2026-10-02.json")
        XCTAssertEqual(Set(kept.prefix(12).map { String($0.dropFirst(6).prefix(7)) }).count, 12)  // one per month
    }
}

final class NoteFilterTests: XCTestCase {
    func testBooksGroupsDatesAndWords() {
        XCTAssertEqual(NoteFilter.groups.count, 10)
        XCTAssertEqual(NoteFilter.groups.reduce(0) { $0 + $1.books.count }, 66)
        XCTAssertEqual(NoteFilter.groups.first?.name, "Pentateuch")
        var f = NoteFilter(book: "group:Gospels")
        XCTAssertTrue(f.bookMatches("John", testament: "NT"))
        XCTAssertFalse(f.bookMatches("Romans", testament: "NT"))
        f.book = "ot"
        XCTAssertTrue(f.bookMatches("Ruth", testament: "OT"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let november = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 9))!
        f.dates = .lastMonth
        XCTAssertEqual(calendar.dateComponents([.month, .day], from: f.since(now: november, calendar: calendar)!), DateComponents(month: 10, day: 1))
        XCTAssertEqual(calendar.dateComponents([.month, .day], from: f.until(now: november, calendar: calendar)!), DateComponents(month: 11, day: 1))
        f.dates = .thisQuarter
        XCTAssertEqual(calendar.dateComponents([.month, .day], from: f.since(now: november, calendar: calendar)!), DateComponents(month: 10, day: 1))
        XCTAssertNil(f.until(now: november, calendar: calendar))
        f.dates = .week
        let start = f.since(now: november, calendar: calendar)!
        XCTAssertEqual(calendar.dateComponents([.month, .day, .hour], from: start), DateComponents(month: 10, day: 28, hour: 0))
        f.query = #"grace "no condemnation" #hope"#
        XCTAssertTrue(f.matches(reference: "Romans 8:1", quote: "no condemnation", body: "By grace", extras: ["#hope"]))
        XCTAssertFalse(f.matches(reference: "Romans 8:1", quote: "no condemnation", body: "By faith", extras: []))
        XCTAssertTrue(NoteFilter(query: "abba’s").matches(reference: "", quote: "", body: "Abba's cry", extras: []))
    }
}

final class PlaceholderTests: XCTestCase {
    func testDrawingLinksEditAsPlaceholders() {
        let a = "11111111-2222-4333-8444-555555555555", b = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        let body = "One\n\n" + DrawingFormat.reference(a) + "\n\nTwo\n\n" + DrawingFormat.reference(b)
        let shown = DrawingFormat.placeholders(in: body)
        XCTAssertEqual(shown, "One\n\n[✎ drawing 1]\n\nTwo\n\n[✎ drawing 2]")
        XCTAssertEqual(DrawingFormat.restoringPlaceholders(shown, ids: [a, b]), body)
        // Typing around them keeps them; deleting one removes that drawing; a made-up one stays text.
        XCTAssertEqual(DrawingFormat.restoringPlaceholders("One more\n\n[✎ drawing 1]\n\nTwo", ids: [a, b]),
                       "One more\n\n" + DrawingFormat.reference(a) + "\n\nTwo")
        XCTAssertEqual(DrawingFormat.restoringPlaceholders("[✎ drawing 3]", ids: [a, b]), "[✎ drawing 3]")
        XCTAssertEqual(DrawingFormat.restoringPlaceholders("[✎ drawing 1]", ids: []), "[✎ drawing 1]")
    }

    /// The editor's edits, as AppModel.editorText makes them (2026-10-12): the same as restoring
    /// for ordinary typing, the open drawing's placeholder kept whole, a drawing linked once.
    func testEditedWordsKeepTheOpenDrawingAndLinkEachDrawingOnce() {
        let a = "11111111-2222-4333-8444-555555555555", b = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        let (ra, rb) = (DrawingFormat.reference(a), DrawingFormat.reference(b))
        let body = "One\n\n" + ra + "\n\nTwo\n\n" + rb
        XCTAssertEqual(DrawingFormat.editedBody(body, typed: "One\n\n[✎ drawing 1]\n\nTwo\n\n[✎ drawing 2]"), body, "nothing typed")
        XCTAssertEqual(DrawingFormat.editedBody(body, typed: "One more\n\n[✎ drawing 1]\n\nTwo"), "One more\n\n" + ra + "\n\nTwo")
        XCTAssertEqual(DrawingFormat.editedBody("Plain words", typed: "Plain words, more"), "Plain words, more")
        XCTAssertEqual(DrawingFormat.editedBody("", typed: "[✎ drawing 1]"), "[✎ drawing 1]", "a made-up one stays text")
        // The open drawing (b): a Backspace into it, or a selection across it, leaves it whole.
        XCTAssertEqual(DrawingFormat.editedBody(body, typed: "One\n\n[✎ drawing 1]\n\nTwo\n\n[✎ drawing 2", keeping: b), body)
        XCTAssertEqual(DrawingFormat.editedBody(body, typed: "One\n\n[✎ drawing 1]\n\nTwrawing 2]", keeping: b),
                       "One\n\n" + ra + "\n\nTw" + rb)
        XCTAssertEqual(DrawingFormat.editedBody(body, typed: "One\n\n[✎ drawing 1]\n\nTwo\n\n[✎ drawing 2", keeping: a),
                       "One\n\n" + ra + "\n\nTwo\n\n[✎ drawing 2", "another drawing's is taken out")
        // Never a link twice.
        XCTAssertEqual(DrawingFormat.editedBody(body, typed: "One\n\n[✎ drawing 1]\n\nTwo [✎ drawing 1]\n\n[✎ drawing 2]"),
                       "One\n\n" + ra + "\n\nTwo \n\n" + rb)
        // Spliced by Unicode scalars: an emoji beside the placeholder isn't split in two.
        XCTAssertEqual(DrawingFormat.editedBody("😀" + ra, typed: "😁✎ drawing 1]", keeping: a), "😁" + ra)
        XCTAssertEqual(DrawingFormat.editedBody("Grace 🙏🏽 " + ra, typed: "Grace 🙏🏽 [✎ drawing 1] amen", keeping: a), "Grace 🙏🏽 " + ra + " amen")
    }
}

private final class TestBundleToken {}

/// The 47 shared cases that server/references.py and src/references.ts also pass.
final class ReferenceTests: XCTestCase {
    func testSharedCases() throws {
        let url = try XCTUnwrap(Bundle(for: TestBundleToken.self).url(forResource: "reference-cases", withExtension: "json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let books = try XCTUnwrap(cases["books"] as? [[Any]]).map { (name: $0[0] as! String, chapters: $0[1] as! Int) }
        let list = try XCTUnwrap(cases["cases"] as? [[Any]])
        XCTAssertEqual(list.count, 47)
        for item in list {
            let text = item[0] as! String
            let parsed = References.parse(text, books: books)
            switch item[1] {
            case let expected as String:
                guard case .passage(let ref) = parsed else { XCTFail("\(text): expected \(expected), got \(String(describing: parsed))"); continue }
                XCTAssertEqual(ref.formatted, expected, text)
            case let expected as [String: String]:
                XCTAssertEqual(parsed, .problem(expected["error"]!), text)
            default:
                XCTAssertNil(parsed, text)
            }
        }
        XCTAssertEqual(References.parse("Rom 8:38–9:2", books: books), .passage(PassageRef(book: "Romans", chapter: 8, verse: 38, endChapter: 9, endVerse: 2)))
    }

    /// The same cases as tests/references.test.ts "references inside dictionary prose become passages".
    func testReferencesInProse() throws {
        let url = try XCTUnwrap(Bundle(for: TestBundleToken.self).url(forResource: "reference-cases", withExtension: "json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let books = try XCTUnwrap(cases["books"] as? [[Any]]).map { (name: $0[0] as! String, chapters: $0[1] as! Int) }
        func links(_ text: String) -> String {
            References.inText(text, books: books).map {
                switch $0 {
                case .text(let words): words
                case .passage(let label, let ref): "[\(label)=\(ref.formatted)]"
                }
            }.joined()
        }
        // ISBE's abbreviations, with the book carried through "; 9:4" and the chapter through ",23".
        XCTAssertEqual(links("(Ga 4:5; Ro 8:15,23; 9:4; Eph 1:5) who"),
                       "([Ga 4:5=Galatians 4:5]; [Ro 8:15=Romans 8:15],[23=Romans 8:23]; [9:4=Romans 9:4]; [Eph 1:5=Ephesians 1:5]) who")
        // A numbered book after a semicolon starts afresh; a word before a book isn't part of it.
        XCTAssertEqual(links("(Is 43:6; 2 Cor 6:18)"), "([Is 43:6=Isaiah 43:6]; [2 Cor 6:18=2 Corinthians 6:18])")
        XCTAssertEqual(links("See Ro 8:14-17 and Ro 8:38–9:2."), "See [Ro 8:14-17=Romans 8:14–17] and [Ro 8:38–9:2=Romans 8:38–9:2].")
        // A capitalised word ending the line above isn't part of the book either (Add to note's verse, 2026-10-11).
        XCTAssertEqual(links("according to the Spirit.\nRomans 8:4 (NASB95)"), "according to the Spirit.\n[Romans 8:4=Romans 8:4] (NASB95)")
        // Times and years stay text.
        XCTAssertEqual(links("In 1910 at 5:30 the Job"), "In 1910 at 5:30 the Job")
    }
}

final class HighlightStyleTests: XCTestCase {
    func testTheWebCatalogLoads() {
        XCTAssertEqual(HighlightStyle.all.count, 71)  // the Key word style (lane my-key-word)
        XCTAssertEqual(HighlightStyle.groups.map(\.name), ["Highlighter pens", "Solid colors", "Emphasis markup", "Study symbols"])
        XCTAssertEqual(HighlightStyle.named("study-believe")?.effects, ["underline"])
        XCTAssertFalse(HighlightStyle.named("study-grace")?.symbol.isEmpty ?? true)
    }
}

// Lane w1-lesson: group lessons join the study's models, so opening a study from before them copies
// it first (Store.copyBeforeSchemaChange compares fingerprints), and the three are in the schema.
final class GroupLessonSchemaTests: XCTestCase {
    func testGroupLessonModelsChangeTheFingerprintSoTheStudyIsCopiedFirst() throws {
        let schema = Schema(StudySchema.models)
        for name in ["Lesson", "LessonQuestion", "LessonWriting"] {
            XCTAssertNotNil(schema.entitiesByName[name], "\(name) is in the study's schema")
        }
        let lessonTypes: [any PersistentModel.Type] = [Lesson.self, LessonQuestion.self, LessonWriting.self]
        let before = Schema(StudySchema.models.filter { model in !lessonTypes.contains { ObjectIdentifier($0) == ObjectIdentifier(model) } })
        XCTAssertNotEqual(Store.fingerprint(before), Store.fingerprint(schema))

        let folder = FileManager.default.temporaryDirectory.appending(path: "lesson-schema-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = folder.appending(path: "Study.store")
        try Data("made-up store".utf8).write(to: store)
        try Store.fingerprint(before).write(to: Store.schemaFile(store), atomically: true, encoding: .utf8)
        Store.copyBeforeSchemaChange(store, schema: schema)
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Backups").path).filter { $0.hasPrefix("before-schema-") }
        XCTAssertEqual(copies.count, 1)
    }
}
