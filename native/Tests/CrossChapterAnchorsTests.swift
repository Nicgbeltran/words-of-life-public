import SwiftData
import XCTest

@MainActor
final class CrossChapterAnchorsTests: SchemaWaveTestCase {
    func testMalformedOrIncompleteTailIsRejectedRatherThanSilentlyTruncated() throws {
        let valid = try crossChapterRow()
        for (key, value) in [("end_chapter", 6), ("end_verse", 0), ("end_verse_offset", -1)] {
            var row = valid; row[key] = value
            XCTAssertNil(WebImport.anchor(row), "Invalid \(key) must not become a different first-chapter place")
        }
        var incomplete = valid; incomplete.removeValue(forKey: "end_verse")
        XCTAssertNil(WebImport.anchor(incomplete))
    }

    func testCrossChapterNoteKeepsValidFirstChapterAndTail() throws {
        let a = try crossChapter(), note = try model.actions.newNote(a, body: "Across the line")
        XCTAssertEqual(note.chapter, 7); XCTAssertEqual(note.start, 24); XCTAssertEqual(note.end, 25)
        XCTAssertEqual(note.quote, try firstPart().quote)
        XCTAssertEqual(note.endOffset, try firstPart().endOffset)
        XCTAssertEqual(a.reference, "Example 7:24–8:2")
        let row = StudyExport.anchorRow(note.anchor)
        XCTAssertEqual(row["end_chapter"] as? Int, 8)
        XCTAssertEqual(row["end_verse"] as? Int, 2)
        XCTAssertEqual(row["tail_quote"] as? String, try crossChapterRow()["tail_quote"] as? String)
        XCTAssertEqual((row["tail_source_hashes"] as? [[String: Any]])?.count, 1)
        model.changed()
        var filter = NoteFilter(); filter.query = "Example 8:2"
        XCTAssertEqual(model.allNotes(filter).map(\.uid), [note.uid], "Native passage search includes the original tail without an attachment or mention")
    }

    func testNoteListsAndDrawsOnceInEachCoveredChapter() throws {
        let note = try model.actions.newNote(crossChapter(), body: "See Example 8:1")
        _ = try model.actions.attach(note, to: crossChapter())
        model.changed()
        for (chapter, verse) in [(7, 24), (8, 1)] {
            let notes = model.notesAt(book: "Example", chapter: chapter, mentions: false)
            XCTAssertEqual(notes.map(\.uid), [note.uid])
            XCTAssertEqual(model.scriptureNotes(book: "Example", chapter: chapter).map(\.uid), [note.uid])
            let source = try XCTUnwrap(library.chapter("Example", chapter))
            let layout = ChapterLayout(chapter: source, marks: [], notes: notes, fontSize: 18, dark: false)
            XCTAssertFalse(layout.ranges(note.anchor).isEmpty, "A continuation must draw on chapter \(chapter)")
            XCTAssertEqual(layout.targets.filter { $0 == .notes(verse) }.count, 1, "One margin pen at the first verse in each chapter")
            XCTAssertEqual(model.notesAt(book: "Example", chapter: chapter, start: verse, end: verse).map(\.uid), [note.uid])
            model.location = .init(book: "Example", chapter: chapter)
            XCTAssertEqual(model.mentionedVersesInChapter()[verse] ?? 0, 0, "The original place's tail is not counted again as a mention or duplicate attachment")
        }
    }

    func testTailOnlyDifferencesKeepIdentityButReserveTheRemovedOpening() throws {
        let a = try crossChapter(), b = try crossChapter(end: 5)
        XCTAssertFalse(a.sameWords(b))
        let note = try model.actions.newNote(anchor(1), body: "Two places")
        let first = try model.actions.attach(note, to: a)
        XCTAssertThrowsError(try model.actions.attach(note, to: b))
        let duplicate = NoteAttachment(noteUID: note.uid, anchor: a)
        container.mainContext.insert(duplicate); try container.mainContext.save()
        try model.actions.detach(first); model.changed()
        XCTAssertNotNil(duplicate.deletedAt)
        XCTAssertThrowsError(try model.actions.attach(note, to: b))
        try model.actions.restoreAttachment(first)
        model.changed()
        XCTAssertNil(first.deletedAt)
        XCTAssertEqual(model.attachments(of: note.uid).count, 1)
        XCTAssertEqual(model.attachments(of: note.uid).first?.anchor, a)
    }

    func testReplacingWithOneChapterClearsEveryTailFieldOnAllThreeModels() throws {
        let cross = try crossChapter(), single = try anchor(1)
        let note = Note(anchor: cross), attachment = NoteAttachment(noteUID: note.uid, anchor: cross)
        let draft = Draft(uid: "draft", kind: "new-note"); draft.anchor = cross
        for a in [note.anchor, attachment.anchor, draft.anchor] {
            XCTAssertEqual(StudyExport.anchorRow(a)["end_chapter"] as? Int, 8)
        }
        note.anchor = single; draft.anchor = single
        // Attachments expose an immutable anchor; a replacement place is constructed in full.
        let replacement = NoteAttachment(noteUID: note.uid, anchor: single)
        for a in [note.anchor, replacement.anchor, draft.anchor] {
            let row = StudyExport.anchorRow(a)
            for key in ["end_chapter", "end_verse", "end_verse_offset", "tail_quote", "tail_context_after", "tail_source_hashes"] {
                XCTAssertTrue(row[key] == nil || row[key] is NSNull || (row[key] as? String) == "" || (row[key] as? [Any])?.isEmpty == true, key)
            }
            XCTAssertTrue(a.sameWords(single))
        }
    }

    func testLegacyConsumersReceiveValidChapterRanges() throws {
        let note = try model.actions.newNote(crossChapter(), body: "Safe old fields")
        let chapter = try XCTUnwrap(library.chapter("Example", 7))
        XCTAssertEqual(Array(note.start...note.end), [24, 25])
        XCTAssertNotNil(ScriptureCopy.passage(note.anchor, in: chapter, nasb: nil, notes: false, headings: false))
        _ = StudyDocument.build(notes: [note], marks: [], title: "Synthetic", introduction: "", fullVerses: true, includeMarks: false,
                                actions: model.actions, library: library, bookOrder: ["Example": 1])
        let page = Reading.Page(id: .init(book: .init(kind: .classic, id: "synthetic"), key: "Example", number: 7),
                                bookTitle: "Invented work", author: "", title: "Invented page", path: [],
                                paragraphs: chapter.verses.map { .init(kind: .text, text: $0.text) }, previous: nil, next: nil, credit: "", sha256: chapter.sha256)
        let bookLayout = ChapterLayout(page: page, marks: [], notes: [note.anchor], fontSize: 18, dark: false)
        XCTAssertFalse(bookLayout.ranges(note.anchor).isEmpty)
        model.location = .init(book: "Example", chapter: 7)
        XCTAssertEqual(model.notesInChapter().map(\.uid), [note.uid])
        XCTAssertEqual(StudyExport.anchorRow(note.anchor)["end_verse"] as? Int, 2, "Compatibility must not discard the continuation")
    }
}

@MainActor
final class QuotedNoteMentionsTests: SchemaWaveTestCase {
    func testQuotedSpansBlockquotesAndAttributionWaitForAttachment() throws {
        let bodies = ["“See Example 8:1.”", "\"See Example 8:1.\"", "> See Example 8:1.",
                      Quotation(words: "See Example 8:1.", work: "Invented work", place: "Example 8:2").text]
        for body in bodies {
            let note = try model.actions.newNote(anchor(1), body: body); model.changed()
            XCTAssertFalse(model.notesAt(book: "Example", chapter: 8).contains { $0.uid == note.uid }, body)
            _ = try model.actions.attach(note, to: StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 8)), start: 1, end: 2))
            model.changed()
            XCTAssertEqual(model.notesAt(book: "Example", chapter: 8).filter { $0.uid == note.uid }.count, 1)
        }
    }

    func testUnmarkedProseAndReferencesAfterQuotationStillCountAsHisOwn() throws {
        let body = "“See Example 8:1.”\n— Invented work, Example 8:2\n\nMy connection: Example 8:4 and Example 7:24–8:2."
        let note = try model.actions.newNote(anchor(1), body: body); model.changed()
        XCTAssertTrue(model.noteIsAt(note, book: "Example", chapter: 8, start: 4, end: 4))
        XCTAssertTrue(model.noteIsAt(note, book: "Example", chapter: 7, start: 24, end: 25))
        XCTAssertTrue(model.noteIsAt(note, book: "Example", chapter: 8, start: 1, end: 2))
        let ordinary = try model.actions.newNote(anchor(1), body: "See Example 8:5; it helps my own argument.")
        model.changed()
        XCTAssertTrue(model.noteIsAt(ordinary, book: "Example", chapter: 8, start: 5, end: 5))
    }
}
