import SwiftData
import XCTest

// Lane w1-bookpage (docs/lanes/w1-bookpage.md): Book Overview, Whole Book and Book Chart. Synthetic
// text only: an invented book "Example" (made-up words, never Scripture) and made-up headings.

/// An invented book of chapters with `verses[i]` verses each, in the vault's chapter format.
@MainActor
enum BookPageFixture {
    static let words = ["amber", "river", "stone", "lantern", "meadow", "harvest", "quiet", "window", "garden", "bridge"]

    static func source(chapter: Int, verses: Int, book: String = "Example") -> Data {
        var lines = ["---", "book: \"\(book)\"", "chapter: \(chapter)", "testament: NT", "book_order: 1",
                     "verses: \(verses)", "translation: NASB95", "type: scripture", "---", "# \(book) \(chapter)"]
        // A word of letters naming the chapter and verse, so no two verses' texts are alike.
        func tag(_ n: Int) -> String { String(String(n).map { Character(UnicodeScalar(UInt8(97) + UInt8(String($0))!)) }) }
        for verse in 1...verses {
            // Ten words a verse (the tag and nine more), so a chapter's words are 10 × its verses.
            let text = (["tag" + tag(chapter) + "x" + tag(verse)] + (1..<10).map { words[($0 + verse + chapter) % words.count] })
                .joined(separator: " ")
            lines.append("\(book) \(chapter):\(verse) — \(text.prefix(1).uppercased() + text.dropFirst()). ^v\(verse)")
        }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    static func library(_ verses: [Int]) throws -> Library {
        let library = try Library.inMemory()
        for (i, n) in verses.enumerated() {
            try library.add(try XCTUnwrap(ScriptureParser.parse(source(chapter: i + 1, verses: n))))
        }
        return library
    }

    static func container() throws -> ModelContainer {
        try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    static func note(_ context: ModelContext, resource: String = "NASB95", book: String = "Example", chapter: Int, start: Int,
                     endChapter: Int? = nil, title: String = "", deleted: Bool = false) -> Note {
        let anchor = Anchor(resource: resource, book: book, chapter: chapter, start: start, end: start, sourceHash: "x", quote: "q",
                            startOffset: 0, endOffset: 1, contextBefore: "", contextAfter: "", endChapter: endChapter,
                            endVerse: endChapter.map { _ in 1 })
        let n = Note(uid: UUID().uuidString.lowercased(), anchor: anchor)
        n.title = title
        if deleted { n.deletedAt = .now }
        context.insert(n)
        return n
    }
}

@MainActor
final class BookPageOutlineTests: XCTestCase {
    let last = [1: 10, 2: 12, 3: 8]
    let headings: [(place: BookPlace, title: String)] = [
        (BookPlace(chapter: 1, verse: 1), "Opening words"), (BookPlace(chapter: 1, verse: 6), "A second part"),
        (BookPlace(chapter: 2, verse: 1), "Chapter two begins"), (BookPlace(chapter: 3, verse: 4), "Near the end"),
    ]

    private func actions() throws -> (StudyActions, ModelContainer) {
        let c = try BookPageFixture.container()
        return (StudyActions(context: c.mainContext), c)
    }

    func testParagraphsComeFromTheHeadingsUntilHeWritesHisOwn() {
        let o = BookOutline.build(book: "Example", versions: [], headings: headings, lastVerses: last)
        XCTAssertEqual(o.paragraphs.map(\.start.label), ["1:1", "1:6", "2:1", "3:4"])
        XCTAssertEqual(o.paragraphs.map(\.end.label), ["1:5", "1:10", "3:3", "3:8"])
        XCTAssertEqual(o.paragraphs[0].shown, "Opening words")
        XCTAssertFalse(o.paragraphs[0].isHis)
        XCTAssertEqual(o.paragraphs[2].range, "2:1–3:3")
    }

    func testABookWithoutHeadingsIsOneParagraphFromItsFirstVerse() {
        let o = BookOutline.build(book: "Example", versions: [], headings: [], lastVerses: last)
        XCTAssertEqual(o.paragraphs.count, 1)
        XCTAssertEqual(o.paragraphs[0].range, "1:1–3:8")
    }

    func testRenameIsANewVersionAndTheNewestShows() throws {
        let (a, _c) = try actions(); _ = _c
        let first = try a.titleParagraph(book: "Example", at: .init(chapter: 1, verse: 6), title: "Mine", basedOn: nil)
        try a.titleParagraph(book: "Example", at: .init(chapter: 1, verse: 6), title: "Mine, better", basedOn: first.uid)
        let versions = a.outlineVersions(book: "Example")
        XCTAssertEqual(versions.count, 2, "each rename keeps the one before")
        let o = BookOutline.build(book: "Example", versions: versions, headings: headings, lastVerses: last)
        XCTAssertEqual(o.paragraphs[1].shown, "Mine, better")
        XCTAssertTrue(o.paragraphs[1].isHis)
        XCTAssertEqual(o.paragraphs[1].heading, "A second part")
        XCTAssertEqual(BookOutline.earlierTitles(BookOutline.paragraphID("Example", .init(chapter: 1, verse: 6)), in: versions), ["Mine"])
    }

    func testTwoDevicesResolveTheSameAndTheOlderIsKept() {
        let id = BookOutline.paragraphID("Example", .init(chapter: 2, verse: 1))
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let mac = BookOutline.Version(uid: "a-mac", entryID: id, book: "Example", kind: .paragraph, start: .init(chapter: 2, verse: 1),
                                      text: "From the Mac", deviceID: "mac", createdAt: t)
        let ipad = BookOutline.Version(uid: "b-ipad", entryID: id, book: "Example", kind: .paragraph, start: .init(chapter: 2, verse: 1),
                                       text: "From the iPad", deviceID: "ipad", createdAt: t)
        // Same moment: settled by uid, whichever order each device holds them in.
        XCTAssertEqual(BookOutline.resolve([mac, ipad])[id]?.text, "From the iPad")
        XCTAssertEqual(BookOutline.resolve([ipad, mac])[id]?.text, "From the iPad")
        XCTAssertEqual(BookOutline.earlierTitles(id, in: [mac, ipad]), ["From the Mac"])
    }

    func testJoinThenSplitAgainBringsTheTitleBack() throws {
        let (a, _c) = try actions(); _ = _c
        let at = BookPlace(chapter: 1, verse: 6)
        try a.titleParagraph(book: "Example", at: at, title: "Kept title", basedOn: nil)
        try a.joinParagraph(book: "Example", at: at)
        var o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.paragraphs.map(\.start.label), ["1:1", "2:1", "3:4"], "the joined heading's paragraph is gone")
        XCTAssertEqual(o.paragraphs[0].end.label, "1:10")
        XCTAssertEqual(o.removed.map(\.kind), [.paragraph])
        try a.splitParagraph(book: "Example", at: at)
        o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.paragraphs[1].shown, "Kept title")
        XCTAssertTrue(o.removed.isEmpty)
        XCTAssertThrowsError(try a.joinParagraph(book: "Example", at: .init(chapter: 1, verse: 1)))
    }

    func testRestoreBringsBackARemovedParagraph() throws {
        let (a, _c) = try actions(); _ = _c
        let at = BookPlace(chapter: 3, verse: 4)
        try a.joinParagraph(book: "Example", at: at)
        try a.restoreOutline(BookOutline.paragraphID("Example", at))
        let o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.paragraphs.last?.start, at)
        XCTAssertEqual(o.paragraphs.last?.shown, "Near the end")
    }

    func testDivisionsGroupTrimAndUngroupWithoutOverlap() throws {
        let (a, _c) = try actions(); _ = _c
        var o = BookOutline.build(book: "Example", versions: [], headings: headings, lastVerses: last)
        try a.groupDivision(book: "Example", outline: o, from: 0, through: 2, title: "First")
        o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.divisions.map(\.paragraphs), [0..<3])
        XCTAssertEqual(o.division(of: 1)?.title, "First")
        // A new one over the last two trims the first to what's outside it.
        try a.groupDivision(book: "Example", outline: o, from: 2, through: 3, title: "Second")
        o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.divisions.map(\.paragraphs), [0..<2, 2..<4])
        XCTAssertEqual(o.divisions.map(\.title), ["First", "Second"])
        // A split inside a division stays inside it (its end is a verse, not a paragraph).
        try a.splitParagraph(book: "Example", at: .init(chapter: 1, verse: 8))
        o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.divisions.first?.paragraphs, 0..<3)
        try a.ungroupDivision(book: "Example", entryID: o.divisions[0].entryID)
        o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.divisions.map(\.title), ["Second"])
        XCTAssertEqual(o.removed.filter { $0.kind == .division }.count, 1, "Restore offers the ungrouped one")
    }

    func testTheRowCountNeverFallsAcrossEveryAction() throws {
        let (a, c) = try actions()
        var counts: [Int] = []
        func count() throws { counts.append(try c.mainContext.fetchCount(FetchDescriptor<BookOutlineEntry>())) }
        let b = "Example"
        try count()
        try a.titleParagraph(book: b, at: .init(chapter: 1, verse: 1), title: "One", basedOn: nil); try count()
        try a.splitParagraph(book: b, at: .init(chapter: 2, verse: 5)); try count()
        try a.joinParagraph(book: b, at: .init(chapter: 2, verse: 5)); try count()
        let o = BookOutline.build(book: b, versions: a.outlineVersions(book: b), headings: headings, lastVerses: last)
        let d = try a.groupDivision(book: b, outline: o, from: 0, through: 1); try count()
        try a.renameDivision(book: b, entryID: d.entryID, title: "Named", basedOn: d.uid); try count()
        try a.ungroupDivision(book: b, entryID: d.entryID); try count()
        try a.restoreOutline(d.entryID); try count()
        try a.setPurpose(book: b, text: "Its purpose", basedOn: nil); try count()
        try a.keyVerse(book: b, from: .init(chapter: 1, verse: 2), to: .init(chapter: 1, verse: 2), add: true); try count()
        try a.keyVerse(book: b, from: .init(chapter: 1, verse: 2), to: .init(chapter: 1, verse: 2), add: false); try count()
        try a.setBookLayout(book: b, layoutUID: "layout-1"); try count()
        try a.setBookLayout(book: b, layoutUID: nil); try count()
        XCTAssertEqual(counts, counts.sorted(), "no action ever removes a row")
        XCTAssertEqual(counts.last, 12)
        XCTAssertEqual(try c.mainContext.fetchCount(FetchDescriptor<HistoryEvent>()) >= 12, true, "each change is logged")
    }

    func testASaveTypedAgainstAStaleVersionKeepsBoth() throws {
        let (a, _c) = try actions(); _ = _c
        let at = BookPlace(chapter: 2, verse: 1)
        let base = try a.titleParagraph(book: "Example", at: at, title: "Before", basedOn: nil)
        // Another device (or Claude) writes meanwhile; then the field, typed against `base`, saves.
        try a.titleParagraph(book: "Example", at: at, title: "Meanwhile", basedOn: base.uid)
        let late = try a.titleParagraph(book: "Example", at: at, title: "Typed here", basedOn: base.uid)
        let versions = a.outlineVersions(book: "Example")
        XCTAssertEqual(versions.count, 3)
        XCTAssertEqual(late.basedOn, base.uid)
        let o = BookOutline.build(book: "Example", versions: versions, headings: headings, lastVerses: last)
        XCTAssertEqual(o.paragraphs[2].shown, "Typed here")
        XCTAssertEqual(Set(BookOutline.earlierTitles(BookOutline.paragraphID("Example", at), in: versions)), ["Meanwhile", "Before"])
    }

    func testAVersionIsNeverOlderThanTheNewestEvenWithAClockBehind() throws {
        let (a, _c) = try actions(); _ = _c
        let at = BookPlace(chapter: 1, verse: 6)
        let future = Date().addingTimeInterval(3600)
        try a.appendOutline(.init(entryID: BookOutline.paragraphID("Example", at), book: "Example", kind: .paragraph, start: at,
                                  text: "From a device ahead", createdAt: future))
        try a.titleParagraph(book: "Example", at: at, title: "Typed now", basedOn: nil)
        let o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.paragraphs[1].shown, "Typed now")
    }

    // Review P1: a title still being typed was saved after Join or Ungroup (a menu doesn't take the
    // field's focus), and that save brought the removed item back.
    func testATitleSavedAfterAJoinKeepsItJoinedAndRestoreBringsTheTitle() throws {
        let (a, _c) = try actions(); _ = _c
        let at = BookPlace(chapter: 2, verse: 1)
        try a.joinParagraph(book: "Example", at: at)
        try a.titleParagraph(book: "Example", at: at, title: "Typed", basedOn: nil)
        var o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertNil(o.paragraph(at: at), "the late save doesn't undo the join")
        XCTAssertEqual(o.removed.map(\.entryID), [BookOutline.paragraphID("Example", at)])
        try a.restoreOutline(BookOutline.paragraphID("Example", at))
        o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.paragraph(at: at).map { o.paragraphs[$0].shown }, "Typed", "Restore brings back what was typed")
    }

    func testANameSavedAfterUngroupKeepsItUngrouped() throws {
        let (a, _c) = try actions(); _ = _c
        var o = BookOutline.build(book: "Example", versions: [], headings: headings, lastVerses: last)
        let d = try a.groupDivision(book: "Example", outline: o, from: 0, through: 1, title: "Part")
        try a.ungroupDivision(book: "Example", entryID: d.entryID)
        // The field's late save, and a Rename… sheet opened before another device ungrouped it (stale base).
        try a.renameDivision(book: "Example", entryID: d.entryID, title: "Typed name", basedOn: d.uid)
        o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertTrue(o.divisions.isEmpty, "the rename doesn't bring the division back")
        try a.restoreOutline(d.entryID)
        o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.divisions.map(\.title), ["Typed name"])
    }

    // Review blocker: Return keeps a Mac field focused; a second Return's text was dropped.
    func testOneFieldSessionSavesEveryReturnAndTheNewestShows() throws {
        let (a, _c) = try actions(); _ = _c
        let at = BookPlace(chapter: 1, verse: 6)
        var session: BookOutlineTitleField.Session? = .init(start: at, basedOn: nil, was: "")
        func write(_ s: BookOutlineTitleField.Session, _ text: String) throws -> String {
            try a.titleParagraph(book: "Example", at: s.start, title: text, basedOn: s.basedOn).uid
        }
        var r = try BookOutlineTitleField.commit(session, typed: "First", ending: false, write: write)
        XCTAssertTrue(r.saved); session = r.session
        XCTAssertNotNil(session, "the field still has focus: the session goes on")
        r = try BookOutlineTitleField.commit(session, typed: "First, then more", ending: false, write: write)
        XCTAssertTrue(r.saved); session = r.session
        r = try BookOutlineTitleField.commit(session, typed: "First, then more", ending: true, write: write)
        XCTAssertFalse(r.saved, "leaving the field with nothing new typed saves nothing")
        XCTAssertNil(r.session)
        let versions = a.outlineVersions(book: "Example")
        XCTAssertEqual(versions.count, 2)
        let o = BookOutline.build(book: "Example", versions: versions, headings: headings, lastVerses: last)
        XCTAssertEqual(o.paragraphs[1].shown, "First, then more")
        let second = versions.first { $0.text == "First, then more" }
        XCTAssertEqual(second?.basedOn, versions.first { $0.text == "First" }?.uid, "based on the version the first Return made")
        // A field that never took focus saves nothing.
        XCTAssertFalse(try BookOutlineTitleField.commit(nil, typed: "x", ending: true, write: write).saved)
    }

    // Review nit/should: grouping strictly inside a division dropped the paragraphs after the group.
    func testGroupingInsideADivisionKeepsEveryParagraphInADivision() throws {
        let (a, _c) = try actions(); _ = _c
        var o = BookOutline.build(book: "Example", versions: [], headings: headings, lastVerses: last)
        try a.groupDivision(book: "Example", outline: o, from: 0, through: 3, title: "Whole")
        o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        let before = Set(o.paragraphs.indices.filter { o.division(of: $0) != nil })
        try a.groupDivision(book: "Example", outline: o, from: 1, through: 2, title: "Inner")
        o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.divisions.map(\.paragraphs), [0..<1, 1..<3, 3..<4])
        XCTAssertEqual(o.divisions.map(\.title), ["Whole", "Inner", "Whole"])
        XCTAssertTrue(before.allSatisfy { o.division(of: $0) != nil }, "every paragraph in a division before is in one after")
    }

    // Review should: a division under a newer one (two devices grouping at once) couldn't be reached.
    func testADivisionUnderANewerOneIsUnderRemovedAndRestoreBringsItForward() throws {
        let (a, _c) = try actions(); _ = _c
        let t = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let old = BookOutline.divisionID("Example", "old"), new = BookOutline.divisionID("Example", "new")
        try a.appendOutline(.init(entryID: old, book: "Example", kind: .division, start: .init(chapter: 1, verse: 1), end: .init(chapter: 2, verse: 12),
                                  text: "From the Mac", deviceID: "mac", createdAt: t))
        try a.appendOutline(.init(entryID: new, book: "Example", kind: .division, start: .init(chapter: 2, verse: 1), end: .init(chapter: 3, verse: 8),
                                  text: "From the iPad", deviceID: "ipad", createdAt: t.addingTimeInterval(1)))
        var o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.divisions.map(\.title), ["From the iPad"])
        XCTAssertEqual(o.removed.map(\.entryID), [old], "the hidden one is offered under Removed")
        try a.restoreOutline(old)
        o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.divisions.map(\.title), ["From the Mac"])
        XCTAssertEqual(o.removed.map(\.entryID), [new], "the one it overlapped is ungrouped, so Restore reaches it in turn")
    }

    // Review nit: a bump of exactly 0.001 s could print as the same millisecond in the archive, and a tie
    // is settled by uid (random), so a restore could show the older title.
    func testExportThenRestoreShowsTheSameTitles() throws {
        let (a, c) = try actions()
        let at = BookPlace(chapter: 1, verse: 6), joined = BookPlace(chapter: 3, verse: 4)
        let ahead = Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate + 3600).rounded())
        try a.appendOutline(.init(entryID: BookOutline.paragraphID("Example", at), book: "Example", kind: .paragraph, start: at,
                                  text: "From a device ahead", createdAt: ahead))
        try a.titleParagraph(book: "Example", at: at, title: "Typed now", basedOn: nil)
        // A title saved and a Join straight after (the menu's save first): within a millisecond.
        try a.titleParagraph(book: "Example", at: joined, title: "Saved first", basedOn: nil)
        try a.joinParagraph(book: "Example", at: joined)
        let rows = BookOutlineArchive.exportRows(try c.mainContext.fetch(FetchDescriptor<BookOutlineEntry>()), iso: StudyExport.iso)
        for id in [BookOutline.paragraphID("Example", at), BookOutline.paragraphID("Example", joined)] {
            let stamps = rows.filter { $0["entry_id"] as? String == id }.compactMap { $0["created_at"] as? String }
            XCTAssertEqual(Set(stamps).count, stamps.count, "every version of \(id) has its own millisecond: \(stamps)")
        }
        let json = try JSONSerialization.data(withJSONObject: rows)
        let other = try BookPageFixture.container()
        BookOutlineArchive.importRows(try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [[String: Any]]), context: other.mainContext)
        let restored = try other.mainContext.fetch(FetchDescriptor<BookOutlineEntry>()).map(\.value)
        let mine = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        let back = BookOutline.build(book: "Example", versions: restored, headings: headings, lastVerses: last)
        XCTAssertEqual(back.paragraphs.map(\.shown), mine.paragraphs.map(\.shown))
        XCTAssertEqual(back.paragraphs[1].shown, "Typed now")
        XCTAssertNil(back.paragraph(at: joined), "the join holds after a restore")
    }

    func testPurposeKeyVersesAndLayout() throws {
        let (a, _c) = try actions(); _ = _c
        try a.setPurpose(book: "Example", text: "  A purpose\nin one line  ", basedOn: nil)
        try a.keyVerse(book: "Example", from: .init(chapter: 2, verse: 3), to: .init(chapter: 2, verse: 5), add: true)
        try a.setBookLayout(book: "Example", layoutUID: "abc")
        let o = BookOutline.build(book: "Example", versions: a.outlineVersions(book: "Example"), headings: headings, lastVerses: last)
        XCTAssertEqual(o.purpose, "A purpose in one line")
        XCTAssertEqual(o.keyVerses.map { $0.reference("Example") }, ["Example 2:3–5"])
        XCTAssertEqual(o.layoutUID, "abc")
        // Another book's outline is its own.
        XCTAssertTrue(a.outlineVersions(book: "Other").isEmpty)
    }
}

@MainActor
final class BookPageTests: XCTestCase {
    func testReadingTime() {
        XCTAssertEqual(BookOverview.readingTime(words: 0), "")
        XCTAssertEqual(BookOverview.readingTime(words: 150), "about 1 minute to read")
        XCTAssertEqual(BookOverview.readingTime(words: 9_447), "about 47 minutes to read")
        XCTAssertEqual(BookOverview.readingTime(words: 12_000), "about 1 hour to read")
        XCTAssertEqual(BookOverview.readingTime(words: 43_000), "about 3 hours 35 minutes to read")
        XCTAssertEqual(BookOverview.wordCount("In the beginning — God created, “the heavens.”"), 7)
    }

    func testNotesByChapterAreNASB95OnlyAndOnTheirFirstChapter() throws {
        let c = try BookPageFixture.container()
        let ctx = c.mainContext
        let a = BookPageFixture.note(ctx, chapter: 1, start: 2, title: "One")
        let across = BookPageFixture.note(ctx, chapter: 2, start: 4, endChapter: 3)
        _ = BookPageFixture.note(ctx, resource: "commentary:mhc", chapter: 3, start: 1)   // a commentary's "Example 3"
        _ = BookPageFixture.note(ctx, resource: "book:example-guide", chapter: 1, start: 1) // a book's "Example"
        _ = BookPageFixture.note(ctx, chapter: 1, start: 3, deleted: true)
        _ = BookPageFixture.note(ctx, book: "Other", chapter: 1, start: 1)
        try ctx.save()
        let all = try ctx.fetch(FetchDescriptor<Note>())
        let grouped = BookOverview.notesByChapter(all, book: "Example")
        XCTAssertEqual(grouped.map(\.chapter), [1, 2])
        XCTAssertEqual(grouped[0].notes.map(\.uid), [a.uid])
        XCTAssertEqual(grouped[1].notes.map(\.uid), [across.uid], "a note across chapters counts once, on its first")

        let library = try BookPageFixture.library([10, 12, 8])
        let model = AppModel(library: library, context: ctx, defaults: UserDefaults(suiteName: "BookPageTests-\(UUID().uuidString)")!, keepsArchive: false)
        XCTAssertEqual(Set(model.bookNotes("Example").map(\.uid)), [a.uid, across.uid])
    }

    func testOpenQuestionsComeOnlyFromTheBooksNotes() throws {
        let c = try BookPageFixture.container()
        let library = try BookPageFixture.library([10, 12, 8])
        let model = AppModel(library: library, context: c.mainContext, defaults: UserDefaults(suiteName: "BookPageTests-\(UUID().uuidString)")!, keepsArchive: false)
        model.refreshLibrary()
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let anchor = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        _ = try model.actions.newNote(anchor, body: "? Why this word\nA plain line")
        _ = BookPageFixture.note(model.context, resource: "commentary:mhc", chapter: 1, start: 2)
        let data = model.bookOverviewData("Example")
        XCTAssertEqual(data.questions.count, 1)
        XCTAssertTrue(data.questions[0].text.contains("Why this word"))
        XCTAssertEqual(data.noteCount, 1)
    }

    func testReadAndStudiedRowsMatchTheBibleMap() throws {
        let reads: [String: Set<String>] = ["Example|2": ["2026-11-01", "2026-11-02"]]
        let counts: [String: (notes: Int, highlights: Int)] = ["Example|3": (1, 2)]
        let rows = BookOverview.mapRows(book: "Example", chapters: 3, reads: reads, counts: counts, year: "2026")
        let whole = Daily.mapSummary(books: [("Other", 2), ("Example", 3)], reads: reads, counts: counts, notes: false, year: "2026")
        XCTAssertEqual(rows.read, whole.rows[1])
        XCTAssertEqual(rows.read.cells.map(\.level), whole.rows[1].cells.map(\.level))
        XCTAssertGreaterThan(rows.studied.cells[2].level, 0)
        XCTAssertEqual(rows.studied.cells[0].level, 0)
    }

    func testTheBooksLayoutFallsBackWhenItsLayoutIsTrashed() throws {
        let c = try BookPageFixture.container()
        let a = StudyActions(context: c.mainContext)
        let layout = try a.saveArrangement(StudyArrangement.Setup(), named: "Romans study")
        try a.setBookLayout(book: "Example", layoutUID: layout.uid)
        XCTAssertEqual(BookOverview.layout(layout.uid, among: a.arrangements())?.uid, layout.uid)
        layout.deletedAt = .now
        XCTAssertNil(BookOverview.layout(layout.uid, among: a.arrangements()))
        XCTAssertNil(BookOverview.layout(nil, among: a.arrangements()))
    }

    func testFactsAndTheOutlineFromTheLibrary() throws {
        let c = try BookPageFixture.container()
        let library = try BookPageFixture.library([10, 12, 8])
        let model = AppModel(library: library, context: c.mainContext, defaults: UserDefaults(suiteName: "BookPageTests-\(UUID().uuidString)")!, keepsArchive: false)
        model.refreshLibrary()
        let facts = model.bookFacts("Example")
        XCTAssertEqual(facts.lastVerses, [1: 10, 2: 12, 3: 8])
        XCTAssertEqual(facts.words, 300)
        XCTAssertEqual(model.bookOutline("Example").paragraphs.first?.start, BookPlace(chapter: 1, verse: 1))
    }

    #if os(macOS)
    func testOpeningTwiceBringsTheOneTabForward() throws {
        let c = try BookPageFixture.container()
        let library = try BookPageFixture.library([10, 12, 8])
        let model = AppModel(library: library, context: c.mainContext, defaults: UserDefaults(suiteName: "BookPageTests-\(UUID().uuidString)")!, keepsArchive: false)
        model.refreshLibrary()
        let id = TabPage.library(.bookOverview(book: "Example", part: .overview)).id
        model.openBookOverview("Example")
        model.openBookOverview("Example")
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == id }.count, 1)
        model.openBookOverview("Example", part: .chart)
        XCTAssertEqual(model.tiles.allTabs.filter { $0.hasPrefix("page:lib/bookoverview/Example/") }.count, 2)
        XCTAssertEqual(TabPage(id: id), .library(.bookOverview(book: "Example", part: .overview)), "the tab's id reads back")
        XCTAssertEqual(OpenLibrary.Page.bookOverview(book: "Romans", part: .wholeBook).name, "Romans · Whole Book")
    }

    /// Decision 211's rule: with no room for a tile of its own, the page never goes in front of a
    /// sermon's writing in the reading tile; it says why instead.
    func testTheOverviewIsNeverPutOverASermonsWriting() throws {
        let c = try BookPageFixture.container()
        let library = try BookPageFixture.library([10, 12, 8])
        let model = AppModel(library: library, context: c.mainContext, defaults: UserDefaults(suiteName: "BookPageTests-\(UUID().uuidString)")!, keepsArchive: false)
        model.refreshLibrary()
        let sermon = TabPage.sermonScroll("sermon-1").id
        let tile = Tiles.Tile(tabs: [Tiles.Tab.bible, sermon], front: sermon)
        model.tiles = Tiles(root: .leaf(tile), active: tile.id)
        model.tilesSingle = true   // a compact window: no room for another tile
        let before = model.tiles
        model.openBookOverview("Example")
        XCTAssertEqual(model.tiles.tiles.first?.front, sermon, "the sermon's writing stays in front")
        XCTAssertFalse(model.tiles.allTabs.contains(TabPage.library(.bookOverview(book: "Example", part: .overview)).id))
        XCTAssertEqual(model.tiles, before, "nothing moved")
        XCTAssertEqual(model.problem, "Book Overview opens beside your sermon's writing: widen the window, or close the sermon first")
    }
    #endif
}

@MainActor
final class WholeBookTextTests: XCTestCase {
    private func text(_ library: Library, dark: Bool = false) -> WholeBookText {
        WholeBookText(book: "Example", fontSize: 18, dark: dark) { n in
            library.chapter("Example", n).map { .init(chapter: $0, marks: [], nasb: nil, lens: nil) }
        }
    }

    func testTheBookIsOneTextWithoutChapterBreaks() throws {
        let library = try BookPageFixture.library([4, 3])
        let t = text(library)
        let whole = t.text(from: .init(chapter: 1, verse: 1), through: .init(chapter: 2, verse: 3))
        XCTAssertFalse(whole.string.contains("\n"), "no paragraph break between chapters")
        let v4 = library.chapter("Example", 1)!.verses[3].text
        let c2v1 = library.chapter("Example", 2)!.verses[0].text
        let s = whole.string as NSString
        XCTAssertLessThan(s.range(of: v4).location, s.range(of: c2v1).location)
    }

    func testChapterNumbersAreSmallAndInline() throws {
        let library = try BookPageFixture.library([4, 3])
        let t = text(library)
        let c2 = try XCTUnwrap(t.chapter(2))
        // The chapter's number begins its text, set small (the reader sets it at 1.9 times the text).
        XCTAssertTrue(c2.text.string.hasPrefix("2"))
        let font = try XCTUnwrap(c2.text.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont)
        XCTAssertLessThan(font.pointSize, 18)
        XCTAssertEqual(c2.verseStarts[1], 0)
        XCTAssertNotNil(c2.verseStarts[3])
    }

    func testAParagraphIsItsVersesAcrossChapters() throws {
        let library = try BookPageFixture.library([4, 3])
        let t = text(library)
        let part = t.text(from: .init(chapter: 1, verse: 3), through: .init(chapter: 2, verse: 1)).string
        let ch1 = library.chapter("Example", 1)!.verses, ch2 = library.chapter("Example", 2)!.verses
        XCTAssertTrue(part.contains(ch1[2].text))
        XCTAssertTrue(part.contains(ch1[3].text))
        XCTAssertTrue(part.contains(ch2[0].text))
        XCTAssertFalse(part.contains(ch1[1].text))
        XCTAssertFalse(part.contains(ch2[1].text))
        // Each chapter is built once while the page is open.
        _ = t.text(from: .init(chapter: 1, verse: 1), through: .init(chapter: 2, verse: 3))
        XCTAssertEqual(t.builds, 2)
    }

    /// NASB95's italics (words the translators supplied) stay; its footnote letters don't (seen on the
    /// iPad simulator: "God did:" came out upright, as the reader never shows it).
    func testItalicsStayAndFootnoteLettersGo() throws {
        let library = try BookPageFixture.library([4])
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let verse = chapter.verses[1].text
        var nasb = NasbChapter()
        nasb.verses[2] = NasbVerse(italics: [0..<5], notes: [NasbNote(offset: 3, letter: "a", text: "Lit made up")])
        let plain = WholeBookText.make(.init(chapter: chapter, marks: [], nasb: nil, lens: nil), fontSize: 18, dark: false, look: .standard)
        let built = WholeBookText.make(.init(chapter: chapter, marks: [], nasb: nasb, lens: nil), fontSize: 18, dark: false, look: .standard)
        XCTAssertEqual(built.text.string, plain.text.string, "no footnote letter in the text")
        let at = (built.text.string as NSString).range(of: verse).location
        XCTAssertNotEqual(at, NSNotFound)
        let font = try XCTUnwrap(built.text.attribute(.font, at: at + 1, effectiveRange: nil) as? PlatformFont)
        XCTAssertTrue(CTFontGetSymbolicTraits(font as CTFont).contains(.traitItalic), "the supplied words are in italics")
        let after = try XCTUnwrap(built.text.attribute(.font, at: at + 8, effectiveRange: nil) as? PlatformFont)
        XCTAssertFalse(CTFontGetSymbolicTraits(after as CTFont).contains(.traitItalic))
    }

    // Review nit: each row converted its text for SwiftUI on every body pass.
    func testAParagraphIsConvertedOnce() throws {
        let library = try BookPageFixture.library([10, 12, 8])
        let t = text(library)
        let a = t.paragraph(from: .init(chapter: 1, verse: 6), through: .init(chapter: 2, verse: 3))
        let b = t.paragraph(from: .init(chapter: 1, verse: 6), through: .init(chapter: 2, verse: 3))
        XCTAssertEqual(t.paragraphBuilds, 1)
        XCTAssertEqual(a.text, b.text)
        XCTAssertEqual(a.plain, t.text(from: .init(chapter: 1, verse: 6), through: .init(chapter: 2, verse: 3)).string)
        _ = t.paragraph(from: .init(chapter: 3, verse: 1), through: .init(chapter: 3, verse: 8))
        XCTAssertEqual(t.paragraphBuilds, 2)
    }

    func testTitlesGoBesideOnlyWithRoomForTheirColumn() {
        XCTAssertNotNil(WholeBookText.titleColumn(offered: 900))
        XCTAssertGreaterThanOrEqual(WholeBookText.titleColumn(offered: 900) ?? 0, WholeBookText.besideMinimum)
        XCTAssertNil(WholeBookText.titleColumn(offered: 375), "the iPhone's width: titles above")
        XCTAssertNil(WholeBookText.titleColumn(offered: 500))
    }

    func testOnlyNASB95MarksAreDrawn() throws {
        let library = try BookPageFixture.library([4])
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let c = try BookPageFixture.container()
        let a = StudyActions(context: c.mainContext)
        let mark = try a.highlight(try StudyActions.anchor(in: chapter, start: 2, end: 2), color: "gold", in: chapter)
        let other = Mark(anchor: mark.anchor, color: "blue")
        other.resource = "commentary:mhc"
        let built = WholeBookText.make(.init(chapter: chapter, marks: [mark, other], nasb: nil, lens: nil), fontSize: 18, dark: false, look: .standard)
        var colours = Set<String>()
        built.text.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: built.text.length)) { v, _, _ in
            if let v = v as? PlatformColor { colours.insert(v.description) }
        }
        XCTAssertEqual(colours.count, 1, "his NASB95 highlight only")
        XCTAssertFalse(WholeBookText.swiftUI(built.text).characters.isEmpty)
    }
}

@MainActor
final class BookChartTests: XCTestCase {
    private func outline(paragraphs n: Int) -> BookOutline.Built {
        var o = BookOutline.Built(book: "Example")
        o.paragraphs = (0..<n).map { i in
            BookOutline.Paragraph(start: .init(chapter: i + 1, verse: 1), end: .init(chapter: i + 1, verse: 9), title: i % 2 == 0 ? "Title \(i)" : "",
                                  heading: "Heading \(i)", entryID: "Example|paragraph|\(i + 1)|1")
        }
        if n >= 6 {
            o.divisions = [BookOutline.Division(entryID: "d1", start: .init(chapter: 2, verse: 1), end: .init(chapter: 5, verse: 9), title: "Middle",
                                                version: "v", paragraphs: 1..<5)]
        }
        o.purpose = "A made-up purpose"
        return o
    }

    func testRowsWrapAndBandsSplitAcrossRows() {
        XCTAssertEqual(BookOutline.rows(columns: 7, perRow: 3), [0..<3, 3..<6, 6..<7])
        XCTAssertEqual(BookOutline.rows(columns: 0, perRow: 3), [])
        let o = outline(paragraphs: 7)
        let rows = BookOutline.rows(columns: 7, perRow: 3)
        let first = BookOutline.bands(in: rows[0], divisions: o.divisions)
        XCTAssertEqual(first.map(\.columns), [1..<3])
        XCTAssertEqual(first.map(\.continued), [false])
        let second = BookOutline.bands(in: rows[1], divisions: o.divisions)
        XCTAssertEqual(second.map(\.columns), [3..<5])
        XCTAssertEqual(second.map(\.continued), [true], "its title repeats on the row it carries on into")
        XCTAssertTrue(BookOutline.bands(in: rows[2], divisions: o.divisions).isEmpty)
    }

    func testThePDFIsMadeOnAWorkerWithTheBooksTitleAndItsPages() async throws {
        let snapshot = BookChartPDF.snapshot(outline(paragraphs: 300))
        let data = try await Task.detached { try BookChartPDF.pdf(snapshot) }.value
        XCTAssertGreaterThan(data.count, 1000)
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(pdf.numberOfPages, BookChartPDF.pageCount(columns: 300))
        XCTAssertGreaterThan(pdf.numberOfPages, 5)
        var title: CGPDFStringRef?
        if let info = pdf.info { CGPDFDictionaryGetString(info, "Title", &title) }
        let read = title.flatMap { CGPDFStringCopyTextString($0) }.map { $0 as String }
        XCTAssertEqual(read, "Example · Book Chart")
        // A short book is one page.
        XCTAssertEqual(BookChartPDF.pageCount(columns: 12), 1)
        let small = try BookChartPDF.pdf(BookChartPDF.snapshot(outline(paragraphs: 12)))
        XCTAssertEqual(CGPDFDocument(CGDataProvider(data: small as CFData)!)?.numberOfPages, 1)
    }

    func testTheArchiveSectionRoundTripsAndImportsOnce() throws {
        let c = try BookPageFixture.container()
        let a = StudyActions(context: c.mainContext)
        try a.titleParagraph(book: "Example", at: .init(chapter: 1, verse: 1), title: "One", basedOn: nil)
        try a.keyVerse(book: "Example", from: .init(chapter: 1, verse: 2), to: .init(chapter: 1, verse: 3), add: true)
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let rows = BookOutlineArchive.exportRows(try c.mainContext.fetch(FetchDescriptor<BookOutlineEntry>())) { $0.map { stamp.string(from: $0) as Any } ?? NSNull() }
        XCTAssertEqual(rows.count, 2)
        let json = try JSONSerialization.data(withJSONObject: ["book_outline": rows])
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])["book_outline"] as? [[String: Any]]
        let other = try BookPageFixture.container()
        XCTAssertEqual(BookOutlineArchive.importRows(back ?? [], context: other.mainContext), 2)
        XCTAssertEqual(BookOutlineArchive.importRows(back ?? [], context: other.mainContext), 0, "importing twice adds nothing")
        let restored = try other.mainContext.fetch(FetchDescriptor<BookOutlineEntry>()).map(\.value).sorted { $0.uid < $1.uid }
        let original = a.outlineVersions(book: "Example").sorted { $0.uid < $1.uid }
        XCTAssertEqual(restored.map(\.uid), original.map(\.uid))
        XCTAssertEqual(restored.map(\.text), original.map(\.text))
        XCTAssertEqual(restored.map(\.end), original.map(\.end))
        XCTAssertEqual(restored.map { $0.createdAt.timeIntervalSince1970.rounded() }, original.map { $0.createdAt.timeIntervalSince1970.rounded() })
        // The full export has the section.
        let archive = try StudyExport.build(c.mainContext)
        XCTAssertEqual((archive["book_outline"] as? [[String: Any]])?.count, 2)
    }
}

@MainActor
final class ClaudeOpsBookPageTests: XCTestCase {
    private var container: ModelContainer!
    private var model: AppModel!

    override func setUp() async throws {
        container = try BookPageFixture.container()
        let library = try BookPageFixture.library([10, 12, 8])
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "ClaudeOpsBookPage-\(UUID().uuidString)")!, keepsArchive: false)
        model.refreshLibrary()
    }

    private func run(_ ops: [[String: Any]], dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "bookpage-\(UUID().uuidString.prefix(6))", "model": "claude-opus-5-5", "request": "outline test",
                       "dryRun": dryRun, "ops": ops], name: "bookpage", model: model)
    }

    private var rows: Int { (try? container.mainContext.fetchCount(FetchDescriptor<BookOutlineEntry>())) ?? -1 }

    func testDryRunChangesNothing() {
        let r = run([["op": "bookOutline", "action": "split", "book": "Example", "chapter": 2, "verse": 4, "title": "Split"]], dryRun: true)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(r.outcomes.map(\.status), ["would"])
        XCTAssertEqual(rows, 0)
    }

    func testSplitTitleDivideAndRestoreAreVersionsMarkedClaudes() throws {
        var r = run([["op": "bookOutline", "action": "split", "book": "example", "chapter": 2, "verse": 4, "title": "Split by Claude"]])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        r = run([["op": "bookOutline", "action": "title", "book": "Example", "chapter": 1, "verse": 1, "title": "Opening"]])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        r = run([["op": "bookOutline", "action": "divide", "book": "Example", "chapter": 1, "verse": 1, "endChapter": 2, "endVerse": 4, "title": "Part one"]])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        var o = model.bookOutline("Example")
        XCTAssertEqual(o.paragraphs.map(\.shown), ["Opening", "Split by Claude"])
        XCTAssertEqual(o.divisions.map(\.title), ["Part one"])
        XCTAssertTrue(o.paragraphs.allSatisfy(\.byClaude))
        let before = rows
        // w1-wave review (SHOULD-1): over a saved paragraph, join needs the version read as base.
        let split = try XCTUnwrap(o.paragraph(at: .init(chapter: 2, verse: 4)).flatMap { o.paragraphs[$0].version })
        r = run([["op": "bookOutline", "action": "join", "book": "Example", "chapter": 2, "verse": 4, "base": split]])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        r = run([["op": "bookOutline", "action": "restore", "book": "Example", "chapter": 2, "verse": 4]])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        o = model.bookOutline("Example")
        XCTAssertEqual(o.paragraphs.last?.shown, "Split by Claude")
        XCTAssertEqual(rows, before + 2, "join and restore add versions; nothing is removed")
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<BookOutlineEntry>()).allSatisfy(\.byClaude))
    }

    // Review nit: a split and a title on it in one call failed "No paragraph starts at …".
    func testASplitThenATitleOnItInOneCall() throws {
        let r = run([
            ["op": "bookOutline", "action": "split", "book": "Example", "chapter": 3, "verse": 2],
            ["op": "bookOutline", "action": "title", "book": "Example", "chapter": 3, "verse": 2, "title": "Titled in the same call"],
        ])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        let o = model.bookOutline("Example")
        XCTAssertEqual(o.paragraph(at: .init(chapter: 3, verse: 2)).map { o.paragraphs[$0].shown }, "Titled in the same call")
        // Without the split first, still refused.
        XCTAssertFalse(run([["op": "bookOutline", "action": "title", "book": "Example", "chapter": 2, "verse": 7, "title": "x"]]).problems.isEmpty)
    }

    func testRestoreReachesADivisionUnderANewerOne() throws {
        let t = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let old = BookOutline.divisionID("Example", "old")
        try model.actions.appendOutline(.init(entryID: old, book: "Example", kind: .division, start: .init(chapter: 1, verse: 1),
                                              end: .init(chapter: 2, verse: 12), text: "Older", createdAt: t))
        try model.actions.appendOutline(.init(entryID: BookOutline.divisionID("Example", "new"), book: "Example", kind: .division,
                                              start: .init(chapter: 1, verse: 1), end: .init(chapter: 3, verse: 8), text: "Newer",
                                              createdAt: t.addingTimeInterval(1)))
        let r = run([["op": "bookOutline", "action": "restore", "book": "Example", "entry": old]])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(r.outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.bookOutline("Example").divisions.map(\.title), ["Older"])
    }

    func testAStaleBaseIsRefused() throws {
        let first = try model.actions.titleParagraph(book: "Example", at: .init(chapter: 1, verse: 1), title: "His", basedOn: nil)
        try model.actions.titleParagraph(book: "Example", at: .init(chapter: 1, verse: 1), title: "His again", basedOn: first.uid)
        let r = run([["op": "bookOutline", "action": "title", "book": "Example", "chapter": 1, "verse": 1, "title": "Claude's", "base": first.uid]])
        XCTAssertFalse(r.problems.isEmpty)
        XCTAssertTrue(r.problems.joined().contains("changed since it was read"), "\(r.problems)")
        XCTAssertEqual(model.bookOutline("Example").paragraphs[0].shown, "His again")
    }

    func testUnknownBooksVersesActionsAndDeleteAreRefused() {
        XCTAssertFalse(run([["op": "bookOutline", "action": "split", "book": "Nowhere", "chapter": 1, "verse": 2]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "bookOutline", "action": "split", "book": "Example", "chapter": 1, "verse": 99]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "bookOutline", "action": "split", "book": "Example", "chapter": 9, "verse": 1]]).problems.isEmpty)
        let delete = run([["op": "bookOutline", "action": "delete", "book": "Example", "chapter": 1, "verse": 1]])
        XCTAssertFalse(delete.problems.isEmpty)
        XCTAssertTrue(delete.problems.joined().contains("nothing deletes"), "\(delete.problems)")
        XCTAssertFalse(run([["op": "bookOutline", "action": "title", "book": "Example", "chapter": 1, "verse": 1, "title": "x", "sneaky": true]]).problems.isEmpty)
        XCTAssertEqual(rows, 0)
    }

    func testPurposeKeyVersesAndLayout() throws {
        let layout = try model.actions.saveArrangement(StudyArrangement.Setup(), named: "Example study")
        let r = run([
            ["op": "bookOutline", "action": "purpose", "book": "Example", "text": "A made-up purpose"],
            ["op": "bookOutline", "action": "keyVerse", "book": "Example", "chapter": 2, "verse": 3, "endVerse": 5],
            ["op": "bookOutline", "action": "layout", "book": "Example", "layout": "Example study"],
        ])
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        let o = model.bookOutline("Example")
        XCTAssertEqual(o.purpose, "A made-up purpose")
        XCTAssertEqual(o.keyVerses.map { $0.reference("Example") }, ["Example 2:3–5"])
        XCTAssertEqual(o.layoutUID, layout.uid)
        let again = run([["op": "bookOutline", "action": "unkeyVerse", "book": "Example", "chapter": 2, "verse": 3, "endVerse": 5]])
        XCTAssertTrue(again.problems.isEmpty, "\(again.problems)")
        XCTAssertTrue(model.bookOutline("Example").keyVerses.isEmpty)
        XCTAssertEqual(model.bookOutline("Example").removed.map(\.kind), [.key])
    }
}

/// CROSS-LANE › Models: the outline's model is in the study's schema and its rows are kept on disk.
@MainActor
final class BookOutlineModelTests: XCTestCase {
    func testTheOutlinesModelIsInTheSchemaAndItsRowsComeBackFromDisk() throws {
        XCTAssertTrue(StudySchema.models.contains { ObjectIdentifier($0) == ObjectIdentifier(BookOutlineEntry.self) })
        let folder = FileManager.default.temporaryDirectory.appending(path: "BookOutlineModel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        var uids: Set<String> = []
        do {
            let store = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
            let a = StudyActions(context: store.mainContext)
            uids.insert(try a.titleParagraph(book: "Example", at: .init(chapter: 1, verse: 6), title: "On disk", basedOn: nil).uid)
            uids.insert(try a.joinParagraph(book: "Example", at: .init(chapter: 1, verse: 6)).uid)
        }
        let reopened = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let rows = try reopened.mainContext.fetch(FetchDescriptor<BookOutlineEntry>())
        XCTAssertEqual(Set(rows.map(\.uid)), uids)
        XCTAssertEqual(rows.filter(\.removed).count, 1)
        XCTAssertEqual(BookOutline.lastKeptText(BookOutline.paragraphID("Example", .init(chapter: 1, verse: 6)), in: rows.map(\.value)), "On disk")
    }
}
