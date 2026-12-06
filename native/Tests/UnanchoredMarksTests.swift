import SQLite3
import SwiftData
import XCTest

@MainActor
final class UnanchoredMarksTests: XCTestCase {
    func chapter(_ text: String, hash: String = "new") -> Library.Chapter {
        .init(book: "Example", chapter: 1, sha256: hash, verses: [.init(number: 1, text: text, missing: false)])
    }
    func anchor(_ text: String, start: Int = 0, end: Int? = nil) throws -> Anchor {
        try StudyActions.anchor(in: chapter(text, hash: "old"), start: 1, end: 1, startOffset: start, endOffset: end)
    }
    func testHashEqualNeedsNoTextCheck() throws {
        let a = try anchor("first words")
        XCTAssertFalse(UnanchoredMarks.isUnanchored(a, in: chapter("different", hash: "old")))
    }
    func testChangedHashRequiresQuoteAndBothContextsAtStoredOffsets() throws {
        let a = try anchor("the the ending", end: 3)
        XCTAssertFalse(UnanchoredMarks.isUnanchored(a, in: chapter("the the ending")))
        XCTAssertTrue(UnanchoredMarks.isUnanchored(a, in: chapter("the ending")), "same quote, different after-context")
        let middle = try anchor("one the ending", start: 4, end: 7)
        XCTAssertTrue(UnanchoredMarks.isUnanchored(middle, in: chapter("two the ending")), "different before-context")
        XCTAssertTrue(UnanchoredMarks.isUnanchored(a, in: chapter("other words")))
    }
    func testLegacyInkWithEmptyContextCannotBeCheckedAfterHashChange() throws {
        var a = try anchor("the", end: 3)
        a.contextBefore = ""; a.contextAfter = ""
        XCTAssertTrue(UnanchoredMarks.isUnanchored(a, in: chapter("the"), ink: true))
        XCTAssertFalse(UnanchoredMarks.isUnanchored(a, in: chapter("the", hash: "old"), ink: true))
    }
    func testMultipleVersesUTF16AndResourceBoundary() throws {
        let old = Library.Chapter(book: "Example", chapter: 1, sha256: "old", verses: [
            .init(number: 1, text: "😀 first", missing: false), .init(number: 2, text: "next words", missing: false)])
        let a = try StudyActions.anchor(in: old, start: 1, end: 2, startOffset: 3, endOffset: 4)
        var now = old; now.sha256 = "new"
        XCTAssertEqual(a.quote, "first\nnext")
        XCTAssertFalse(UnanchoredMarks.isUnanchored(a, in: now))
        now.verses[1].text = "next changed"
        XCTAssertTrue(UnanchoredMarks.isUnanchored(a, in: now))
        var other = a; other.resource = "commentary:example"
        XCTAssertFalse(UnanchoredMarks.isUnanchored(other, in: now))
    }
    func testChangedTextSplittingUTF16BoundariesIsUnanchored() throws {
        let splitStart = try anchor("abc", start: 1, end: 2)
        XCTAssertTrue(UnanchoredMarks.isUnanchored(splitStart, in: chapter("😀c")))
        let splitEnd = try anchor("abc", start: 0, end: 2)
        XCTAssertTrue(UnanchoredMarks.isUnanchored(splitEnd, in: chapter("a😀")))
        // utf16Slice repairs each half-surrogate to U+FFFD. Those repaired halves must not
        // falsely agree with actual replacement characters saved in the quote and context.
        let repaired = try anchor("��c", start: 1, end: 2)
        XCTAssertTrue(UnanchoredMarks.isUnanchored(repaired, in: chapter("😀c")))
    }
    /// Containers kept for the test's length: a container released while its context is used traps.
    var containers: [ModelContainer] = []
    var referenceFolders: [URL] = []
    override func tearDown() async throws {
        for folder in referenceFolders { try? FileManager.default.removeItem(at: folder) }
    }
    func makeModel(_ source: String = exampleSource) throws -> AppModel {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        containers.append(container)
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(source.utf8))))
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-unanchored-bibles-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        referenceFolders.append(folder)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        // The same schema as BibleSwitcherTests. NIV is an ID here; all its words are synthetic.
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE bible(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT, notes TEXT,
              PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
            INSERT INTO sources VALUES('NIV','translation','Synthetic second Bible','NIV','made up',1,0);
            INSERT INTO bible VALUES('NIV','Example',1,2,'Synthetic words in the second Bible.',NULL,NULL);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        return AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: UUID().uuidString)!,
                        keepsArchive: false, openLibrary: OpenLibrary(folder: folder))
    }
    func testShowingAndEditsLeaveHiddenMarksAlone() throws {
        let model = try makeModel()
        model.location = .init(book: "Example", chapter: 1)
        let chapter = try XCTUnwrap(model.chapter)
        let selected = try StudyActions.anchor(in: chapter, start: 2, end: 2, startOffset: 0, endOffset: 7)
        var stale = selected; stale.sourceHash = "older"; stale.contextAfter = "different"
        let mark = try model.actions.highlight(stale, color: "blue")
        let ink = try model.actions.addInk(on: stale, strokes: [.init(color: "red", width: 0.1, points: [[0, 0], [1, 1]])])
        let snapshot = MarkSnapshot(mark), versions = model.actions.markVersions(of: mark.uid).count
        // Opening and asking either renderer or the list must never write.
        for _ in 0..<2 {
            XCTAssertTrue(model.marksInChapter().isEmpty)
            XCTAssertTrue(model.chapterInk.isEmpty)
            XCTAssertEqual(model.unanchoredMarks(in: chapter).map(\.id).sorted(), [mark.uid, ink.uid].sorted())
        }
        XCTAssertFalse(model.context.hasChanges)
        XCTAssertEqual(model.actions.markVersions(of: mark.uid).count, versions)
        model.selection = .init(start: 2, end: 2, startOffset: 0, endOffset: 7)
        XCTAssertTrue(model.marksOnSelection().isEmpty)
        model.eraseSelection(); model.eraseInk(ink.uid)
        XCTAssertNil(ink.removedAt)
        model.location = .init(book: "Elsewhere", chapter: 99)
        model.eraseInk(ink.uid)  // a late eraser callback after the page turned
        XCTAssertNil(ink.removedAt)
        model.location = .init(book: "Example", chapter: 1)
        let note = try model.actions.newNote(selected, body: "Synthetic note")
        XCTAssertEqual(try model.actions.fileMarks(within: selected, into: note.uid, in: chapter), 0)
        _ = model.highlight("gold")
        XCTAssertEqual(MarkSnapshot(mark), snapshot, "restyling must create a visible mark instead")
        XCTAssertEqual(model.actions.markVersions(of: mark.uid).count, versions)
        XCTAssertNil(mark.noteUID); XCTAssertNil(ink.noteUID)
        // No classifier on another Bible's page, Read Fresh or a date, nor on other resources.
        XCTAssertFalse(model.showsOtherBible)
        model.readerOptions.bible = "NIV"
        XCTAssertTrue(model.showsOtherBible, "the test must display an actual other-Bible chapter")
        XCTAssertEqual(model.shownBible?.verses[2], "Synthetic words in the second Bible.")
        XCTAssertTrue(model.unanchoredMarks(in: chapter).isEmpty)
        XCTAssertTrue(model.marksInChapter().contains { $0.uid == mark.uid })
        model.readerOptions.bible = "NASB95"; model.historyMode = .fresh
        XCTAssertTrue(model.unanchoredMarks(in: chapter).isEmpty)
        model.historyMode = .asOf(.now)
        XCTAssertTrue(model.unanchoredMarks(in: chapter).isEmpty)
        model.historyMode = .now
        var bookAnchor = stale; bookAnchor.resource = "book:example"
        let bookMark = try model.actions.highlight(bookAnchor, color: "green")
        XCTAssertFalse(model.unanchoredMarks(in: chapter).contains { $0.id == bookMark.uid })
        XCTAssertEqual(bookMark.sourceHash, "older")
    }
    /// Write by hand on Bible words (a leaf since N3) finds the highlight on them as the reader shows
    /// it: one saved under an older text whose words and contexts still agree is on these words, and
    /// the sermon scroll (N4) leaves ink whose place no longer agrees alone (batch 17's review, P2 2
    /// and 3).
    func testLeafHandwritingAndTheSermonScrollLeaveUnanchoredMarksAlone() throws {
        let model = try makeModel()
        model.location = .init(book: "Example", chapter: 1)
        let chapter = try XCTUnwrap(model.chapter)
        let selected = try StudyActions.anchor(in: chapter, start: 2, end: 2, startOffset: 0, endOffset: 7)
        var agreeing = selected; agreeing.sourceHash = "older-text-same-words"
        let mark = try model.actions.highlight(agreeing, color: "blue")
        XCTAssertTrue(model.actions.marks(on: selected).isEmpty, "without the check, an older text's hash never matches")
        model.selection = .init(start: 2, end: 2, startOffset: 0, endOffset: 7)
        model.beginLeafHandwriting(on: selected)
        XCTAssertNotNil(model.drawing?.leafUID, "the box on a new leaf")
        XCTAssertEqual(model.editing?.highlightUID, mark.uid, "the highlight the reader shows on these words")
        var stale = selected; stale.sourceHash = "older"; stale.contextAfter = "different"
        let hidden = try model.actions.addInk(on: stale, strokes: [.init(color: "red", width: 0.1, points: [[0, 0], [1, 1]])])
        let shown = try model.actions.addInk(on: selected, strokes: [.init(color: "red", width: 0.1, points: [[0, 0], [1, 1]])])
        XCTAssertEqual(Set(model.actions.inks(book: "Example", chapter: 1).map(\.uid)), [hidden.uid, shown.uid])
        XCTAssertEqual(SermonScrollInkOverlay.shownInks(book: "Example", chapter: 1, model: model).map(\.uid), [shown.uid],
                       "the scroll draws and erases only ink still on its words")
    }

    func testChangedHashWithMatchingContextsCanBeRestyledWithoutRewritingItsAnchor() throws {
        let model = try makeModel()
        model.location = .init(book: "Example", chapter: 1)
        let chapter = try XCTUnwrap(model.chapter)
        var anchor = try StudyActions.anchor(in: chapter, start: 2, end: 2, startOffset: 0, endOffset: 7)
        anchor.sourceHash = "old-but-the-words-and-contexts-agree"
        let mark = try model.actions.highlight(anchor, color: "blue")
        model.selection = .init(start: 2, end: 2, startOffset: 0, endOffset: 7)
        XCTAssertEqual(model.marksInChapter().map(\.uid), [mark.uid])
        XCTAssertFalse(mark.anchor.sameWords(try XCTUnwrap(model.selectedAnchor())), "the old hash makes strict sameWords false")
        XCTAssertTrue(model.marksOnSelection().first === mark, "the drawn highlight is found by its existing identity")
        XCTAssertEqual(model.marksOnSelection().map(\.uid), [mark.uid])
        XCTAssertFalse(model.context.hasChanges)
        let count = model.actions.markVersions(of: mark.uid).count
        _ = model.highlight("gold")
        XCTAssertEqual(model.actions.liveMarks().map(\.uid), [mark.uid])
        XCTAssertTrue(model.actions.markRow(mark.uid) === mark)
        XCTAssertEqual(mark.color, "gold")
        XCTAssertEqual(mark.anchor, anchor, "restyling must not silently rewrite the saved source hash")
        XCTAssertEqual(model.actions.markVersions(of: mark.uid).count, count + 1)
    }

    func testTwoDevicesWithDifferentTextsOnlyProjectTheirOwnAnchors() throws {
        let first = try makeModel()
        let second = try makeModel(exampleSource.replacingOccurrences(of: "Another phrase", with: "Another changed phrase"))
        first.location = .init(book: "Example", chapter: 1)
        second.location = .init(book: "Example", chapter: 1)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(first.chapter), start: 2, end: 2)
        for model in [first, second] {
            let mark = Mark(uid: "shared-highlight", anchor: anchor, color: "blue")
            model.context.insert(mark)
            try model.context.save()
            let before = MarkSnapshot(mark)
            _ = model.marksInChapter(); _ = model.chapterInk
            _ = model.unanchoredMarks(in: try XCTUnwrap(model.chapter))
            XCTAssertEqual(MarkSnapshot(mark), before)
            XCTAssertTrue(model.actions.markVersions(of: mark.uid).isEmpty)
            XCTAssertFalse(model.context.hasChanges)
        }
        XCTAssertEqual(first.marksInChapter().count, 1)
        XCTAssertTrue(second.marksInChapter().isEmpty)
    }

    func testListOpensBesideAndKeepsBibleSelection() throws {
        let model = try makeModel()
        model.location = .init(book: "Example", chapter: 1)
        model.tiles = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(id: "b", tabs: [Tiles.Tab.bible])),
                                                   .leaf(Tiles.Tile(id: "n", tabs: [Tiles.Tab.study]))], [0.5, 0.5]))
        model.tilesRoom = CGSize(width: 1200, height: 800)
        model.tiles.activate("b")
        model.selection = .init(start: 2, end: 2)
        let selection = model.selection
        model.showUnanchoredMarks()
        let page = TabPage.unanchored(.init(book: "Example", chapter: 1))
        XCTAssertEqual(TabPage(id: page.id), page)
        XCTAssertEqual(model.tiles.tile(holding: page.id)?.id, "n")
        XCTAssertEqual(model.tiles.active, "b")
        XCTAssertEqual(Set(model.tiles.shown(in: model.tilesRoom, single: model.tilesSingle).fronts), [Tiles.Tab.bible, page.id])
        XCTAssertEqual(model.selection, selection)
        XCTAssertFalse(model.context.hasChanges)
    }

    func testListComesForwardWhenTilesAreSingleOrFolded() throws {
        for single in [true, false] {
            let model = try makeModel()
            model.location = .init(book: "Example", chapter: 1)
            model.tiles = Tiles(tabs: [Tiles.Tab.bible])
            model.tilesRoom = CGSize(width: 500, height: 900)
            model.tilesSingle = single
            model.selection = .init(start: 2, end: 2)
            let selection = model.selection
            model.showUnanchoredMarks()
            let page = TabPage.unanchored(.init(book: "Example", chapter: 1)).id
            let shown = model.tiles.shown(in: model.tilesRoom, single: single)
            XCTAssertEqual(shown.activeFront, page, "single=\(single): the list must be in front even when tiles fold")
            XCTAssertTrue(shown.fronts.contains(page))
            XCTAssertEqual(model.selection, selection)
            XCTAssertFalse(model.context.hasChanges)
        }
    }

    func testNewListTileKeepsBibleActiveWhenBothAreVisible() throws {
        let model = try makeModel()
        model.location = .init(book: "Example", chapter: 1)
        model.tiles = Tiles(tabs: [Tiles.Tab.bible])
        model.tilesRoom = CGSize(width: 1200, height: 800)
        model.tilesSingle = false
        let bible = model.tiles.active
        model.showUnanchoredMarks()
        let page = TabPage.unanchored(.init(book: "Example", chapter: 1)).id
        let shown = model.tiles.shown(in: model.tilesRoom)
        XCTAssertEqual(Set(shown.fronts), [Tiles.Tab.bible, page])
        XCTAssertEqual(shown.active, bible)
        XCTAssertFalse(model.context.hasChanges)
    }

    func testPlaceOneVersionUndoAndRefuseLinkedHighlight() throws {
        let model = try makeModel()
        model.location = .init(book: "Example", chapter: 1)
        let chapter = try XCTUnwrap(model.chapter)
        let destination = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        var stale = destination; stale.sourceHash = "old"; stale.quote = "old words"
        let mark = try model.actions.highlight(stale, color: "blue")
        let before = MarkSnapshot(mark), count = model.actions.markVersions(of: mark.uid).count
        try model.actions.placeMark(mark, on: destination)
        XCTAssertEqual(mark.anchor, destination)
        XCTAssertEqual(model.actions.markVersions(of: mark.uid).count, count + 1)
        try model.actions.undo(XCTUnwrap(model.actions.latestHighlightAction()))
        XCTAssertEqual(MarkSnapshot(mark), before)
        let note = try model.actions.newNote(destination, body: "Synthetic note")
        try model.actions.changeMark(mark) { $0.noteUID = note.uid }
        try model.context.save()
        let linked = MarkSnapshot(mark), linkedCount = model.actions.markVersions(of: mark.uid).count
        XCTAssertThrowsError(try model.actions.placeMark(mark, on: destination))
        XCTAssertEqual(MarkSnapshot(mark), linked)
        XCTAssertEqual(model.actions.markVersions(of: mark.uid).count, linkedCount)
        try model.actions.changeMark(mark) { $0.noteUID = nil }
        let reverse = try model.actions.newNote(mark.anchor, body: "Note on the old highlight", highlightUID: mark.uid)
        XCTAssertEqual(reverse.highlightUID, mark.uid)
        XCTAssertThrowsError(try model.actions.placeMark(mark, on: destination), "a note pointing at the highlight is linked too")
    }
}
