import SwiftUI
import SQLite3
import SwiftData
import XCTest

/// Books outside the 66 in the books' reader (lane notes-outside-the-66, Reading.Kind.otherBook):
/// each book in each text is a book of its own, a chapter a page and a paragraph a verse at the KJV
/// Apocrypha's numbering, so notes, highlights and the Pen come with the reader. The library is a
/// small made-up library.sqlite3 in server/bibles.py's layout; none of it is any text's words.
@MainActor
final class OtherBooksReaderTests: XCTestCase {
    var folder: URL!
    var shelf: ReadingShelf!
    let douay = Reading.BookID.other(text: "DRA", book: "TOB")
    let kjv = Reading.BookID.other(text: "KJVA", book: "TOB")
    let sirach = Reading.BookID.other(text: "KJVA", book: "SIR")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-other-reader-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write("""
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE extra_books(id TEXT PRIMARY KEY, name TEXT, grp TEXT, ord INTEGER, chapters INTEGER, status TEXT);
            CREATE TABLE extra_verses(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT,
              native TEXT, PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
            INSERT INTO sources VALUES('DRA','translation','Made-up Douay','Douay','Public domain',6,24),
              ('KJVA','apocrypha','Made-up Apocrypha','KJV','Public domain',8,30);
            INSERT INTO extra_books VALUES('TOB','Tobit','Apocrypha',2,3,'Made-up canon status'),
              ('SIR','Sirach (Ecclesiasticus)','Apocrypha',6,51,'Made-up status');
            INSERT INTO extra_verses VALUES
              ('KJVA','TOB',1,1,'Made-up KJV one one',NULL,NULL),
              ('KJVA','TOB',3,1,'Made-up KJV three one',NULL,NULL),('KJVA','TOB',3,2,'Made-up KJV three two',NULL,NULL),
              ('DRA','TOB',1,1,'Made-up Douay one one',NULL,NULL),
              ('DRA','TOB',3,1,'Made-up Douay three one','A made-up heading',NULL),
              ('DRA','TOB',3,2,'Made-up Douay mercy words',NULL,'Tobit 3:2a'),
              ('DRA','TOB',3,4,'Made-up Douay three four',NULL,'Tobit 3:5'),
              ('KJVA','SIR',1,0,'Made-up first prologue line
            Made-up second prologue line','A made-up prologue title',NULL),
              ('KJVA','SIR',1,1,'Made-up Sirach one one',NULL,NULL),
              ('KJVA','SIR',51,0,'A made-up superscription.',NULL,NULL),('KJVA','SIR',51,1,'Made-up Sirach fifty-one',NULL,NULL);
            """)
        let empty = folder.appending(path: "empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        shelf = ReadingShelf(classic: Books(folder: empty), vault: VaultData(folder: empty), library: OpenLibrary(folder: folder))
        Reading.Names.shared.shelf = shelf
        Reading.Names.shared.forget()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func write(_ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    func page(_ book: Reading.BookID, _ chapter: Int) throws -> Reading.Page {
        try XCTUnwrap(shelf.page(Reading.PageID(book: book, key: book.otherParts!.book, number: chapter)))
    }

    func store() throws -> ModelContainer {
        try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    func model(in container: ModelContainer, defaults: UserDefaults? = nil) throws -> AppModel {
        let empty = folder.appending(path: "empty")
        let bible = try Library.inMemory()
        try bible.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: bible, context: container.mainContext,
                             defaults: defaults ?? UserDefaults(suiteName: "wol-other-\(UUID().uuidString)")!, keepsArchive: false,
                             reference: ReferenceData(folder: empty), vault: VaultData(folder: empty), openLibrary: shelf.library,
                             sermons: Sermons(folder: empty), classicBooks: Books(folder: empty), subjects: Subjects(folder: empty),
                             syntax: SyntaxData(folder: empty), meaning: Meaning(folder: empty, store: empty), shelf: shelf)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testEachTextOfABookIsABookOfItsOwn() throws {
        XCTAssertEqual(Reading.BookID(resource: "other:DRA/TOB"), douay)
        XCTAssertEqual(douay.resource, "other:DRA/TOB")
        XCTAssertEqual(douay.otherParts?.text, "DRA")
        XCTAssertEqual(douay.otherParts?.book, "TOB")
        XCTAssertNil(Reading.BookID(kind: .commentary, id: "DRA/TOB").otherParts, "only a book outside the 66 is a text and a book")
        XCTAssertNil(Reading.BookID(resource: "other:"), "a resource with no book is no book")
        XCTAssertEqual(Set(shelf.books(.otherBook).map(\.id.resource)), ["other:KJVA/TOB", "other:DRA/TOB", "other:KJVA/SIR"])
        XCTAssertEqual(shelf.info(douay)?.title, "Tobit · Douay", "two texts side by side tell their tabs apart")
        XCTAssertEqual(shelf.info(douay)?.group, "Books outside the 66")
        XCTAssertFalse(shelf.follows(douay), "outside the 66: never linked to the Bible")
        XCTAssertNil(shelf.page(in: douay, for: PassageRef(book: "Romans", chapter: 3)))
        XCTAssertEqual(shelf.firstPage(douay), Reading.PageID(book: douay, key: "TOB", number: 1))
        XCTAssertEqual(shelf.findBook("other:KJVA/TOB"), kjv)
    }

    func testAChapterIsAPageOfVersesAtTheKJVApocryphasNumbers() throws {
        let chapter = try page(douay, 3)
        XCTAssertEqual(chapter.title, "Tobit 3")
        XCTAssertEqual(chapter.bookTitle, "Tobit · Douay")
        // Paragraph n is verse n: the verse this text lacks (3) is an empty paragraph, so verse 4 stays the fourth.
        XCTAssertEqual(chapter.paragraphs.map(\.text), ["Made-up Douay three one", "Made-up Douay mercy words", "", "Made-up Douay three four"])
        XCTAssertEqual(chapter.paragraphs[0].kind, .verse(1, own: nil, heading: "A made-up heading"))
        XCTAssertEqual(chapter.paragraphs[1].kind, .verse(2, own: "2a", heading: nil), "the text's own number, short")
        XCTAssertEqual(chapter.paragraphs[3].kind, .verse(4, own: "5", heading: nil))
        XCTAssertEqual(chapter.asChapter.verses.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(chapter.previous, Reading.PageID(book: douay, key: "TOB", number: 1))
        XCTAssertNil(chapter.next)
        XCTAssertNil(shelf.page(Reading.PageID(book: douay, key: "TOB", number: 2)), "a chapter the text doesn't have")
        XCTAssertNil(shelf.page(Reading.PageID(book: douay, key: "SIR", number: 1)), "another book's key on this book")
        XCTAssertEqual(try page(kjv, 3).paragraphs.map(\.text), ["Made-up KJV three one", "Made-up KJV three two"], "each text its own words")
        XCTAssertEqual(shelf.contents(douay, under: nil).map(\.title), ["Tobit 1", "Tobit 3"])
        XCTAssertEqual(shelf.findPage(douay, "Tobit 3"), chapter.id)
        XCTAssertEqual(shelf.findPage(douay, "3"), chapter.id)
        XCTAssertNil(shelf.findPage(douay, "2"))
        XCTAssertEqual(shelf.search(douay, "mercy").map(\.title), ["Tobit 3:2"])
        XCTAssertEqual(ReadingShelf.ownNumber("Daniel 13:1", book: try XCTUnwrap(shelf.library.otherBook("TOB")), chapter: 3), "Daniel 13:1",
                       "another book's number whole")
        XCTAssertEqual(ReadingShelf.ownNumber("Tobit 4:1", book: try XCTUnwrap(shelf.library.otherBook("TOB")), chapter: 3), "4:1")
    }

    func testSearchResultsOnOnePageKeepTheirVerseAndOpenThatVerse() throws {
        let found = shelf.search(douay, "Made-up").filter { $0.page.number == 3 }
        XCTAssertEqual(found.map(\.title), ["Tobit 3:1", "Tobit 3:2", "Tobit 3:4"])
        XCTAssertEqual(found.map(\.paragraph), [1, 2, 4])
        XCTAssertEqual(Set(found.map(\.id)).count, found.count, "verses sharing the same snippet prefix need distinct result IDs")
        let first = try XCTUnwrap(found.first)
        let fourth = try XCTUnwrap(found.last)
        XCTAssertEqual(String(first.snippet.prefix(20)), String(fourth.snippet.prefix(20)), "the original ID collision")
        let session = BookSession(book: douay, page: try page(douay, 1).id, shelf: shelf, follow: .off)
        for result in [first, fourth] {
            session.find("Made-up", on: result)
            XCTAssertEqual(session.pageID, result.page)
            XCTAssertEqual(session.scrollParagraph, result.paragraph)
            XCTAssertEqual(session.selection?.start, result.paragraph)
            XCTAssertEqual(session.selection?.end, result.paragraph)
            XCTAssertEqual(session.selectedAnchor()?.quote, "Made-up")
        }
        // Other kinds keep their excerpt-based lookup and their existing result identity.
        let legacy = ReadingShelf.Found(page: fourth.page, title: fourth.title, snippet: fourth.snippet)
        XCTAssertNil(legacy.paragraph)
        XCTAssertEqual(legacy.id, legacy.page.id + String(legacy.snippet.prefix(20)))
        session.find("Made-up", on: legacy)
        XCTAssertEqual(session.selection?.start, 1)
        // A supplied paragraph must never fall back to matching words elsewhere on that page.
        session.find("Made-up", on: fourth.page, paragraph: 3)
        XCTAssertNil(session.selection, "verse 3 is absent from this text")
        XCTAssertEqual(session.scrollParagraph, 3)
    }

    func testAPrologueSearchResultUsesItsDrawnParagraphAfterTheHeading() throws {
        let found = try XCTUnwrap(shelf.search(sirach, "second").first)
        XCTAssertEqual(found.page.key, "SIR.prologue")
        XCTAssertEqual(found.paragraph, 3, "heading, first line, second line; never verse 0")
        let session = BookSession(book: sirach, page: found.page, shelf: shelf, follow: .off)
        session.find("second", on: found)
        XCTAssertEqual(session.selection?.start, 3)
        XCTAssertEqual(session.selectedAnchor()?.quote, "second")
    }

    func testATextOpenedInANewTileKeepsTheBibleClosedAndTheFirstBookShowing() throws {
        let container = try store()
        defer { withExtendedLifetime(container) {} }
        let model = try self.model(in: container)
        model.tiles = Tiles(tabs: [Tiles.Tab.bible])
        model.openBook(douay)
        model.close(.bible)
        XCTAssertFalse(model.bibleOpen)
        XCTAssertEqual(model.tiles.fronts, [douay.resource])
        let originalTile = try XCTUnwrap(model.tiles.tile(holding: douay.resource))

        model.openBook(kjv, placement: .newTile)

        XCTAssertFalse(model.bibleOpen, "a text chip must not reopen the Bible")
        XCTAssertFalse(model.tiles.allTabs.contains(where: Tiles.Tab.isBible))
        XCTAssertEqual(Set(model.tiles.allTabs), [douay.resource, kjv.resource])
        XCTAssertEqual(model.tiles.tiles.count, 2)
        XCTAssertEqual(model.tiles.tile(holding: douay.resource)?.id, originalTile.id)
        XCTAssertEqual(model.tiles.tile(holding: douay.resource)?.front, douay.resource)
        let secondTile = try XCTUnwrap(model.tiles.tile(holding: kjv.resource))
        XCTAssertNotEqual(secondTile.id, originalTile.id)
        let room = CGSize(width: 1600, height: 900)
        let shown = model.tiles.shown(in: room)
        XCTAssertEqual(Set(shown.fronts), [douay.resource, kjv.resource], "both books are on screen")
        let frames = shown.frames(in: room)
        XCTAssertGreaterThan(try XCTUnwrap(frames[secondTile.id]).minX, try XCTUnwrap(frames[originalTile.id]).minX)
    }

    func testANewTextTileFallsBackToTheReadingTileWithTheListInFront() throws {
        let container = try store()
        defer { withExtendedLifetime(container) {} }
        let model = try self.model(in: container)
        let list = TabPage.library(.otherBooks).id
        model.tiles = Tiles(tabs: [douay.resource, list])
        model.tiles.select(list)
        XCTAssertNil(model.currentBook)
        let readingTile = model.tiles.readingTile

        model.openBook(kjv, placement: .newTile)

        XCTAssertFalse(model.bibleOpen)
        XCTAssertEqual(model.tiles.tiles.count, 2)
        XCTAssertEqual(model.tiles.tiles.first { $0.id == readingTile }?.front, list, "opening a tile leaves the list's tile alone")
        XCTAssertNotEqual(model.tiles.tile(holding: kjv.resource)?.id, readingTile)
        model.tiles.close(list)
        XCTAssertEqual(Set(model.tiles.fronts), [douay.resource, kjv.resource])
    }

    func testANoteSavesWithItsTextAndShowsInThatTextOnly() throws {
        let container = try store()
        let actions = StudyActions(context: container.mainContext, device: "Test")
        let chapter = try page(douay, 3)
        let anchor = try StudyActions.anchor(in: chapter.asChapter, start: 2, end: 2, startOffset: 14, endOffset: 19, resource: douay.resource)
        XCTAssertEqual(anchor.quote, "mercy")
        XCTAssertEqual([anchor.book, String(anchor.chapter), String(anchor.start)], ["TOB", "3", "2"])
        XCTAssertEqual(anchor.reference, "Tobit 3:2 · Douay", "read like a verse, with its text")
        XCTAssertNoThrow(try NoteAttachments.check(anchor), "a book outside the 66 is a place to attach a note")
        let note = try actions.newNote(anchor, body: "On mercy")
        try actions.highlight(anchor, color: "gold")
        XCTAssertEqual(actions.marks(on: anchor).count, 1)
        var inTheKJV = anchor
        inTheKJV.resource = kjv.resource
        XCTAssertTrue(actions.marks(on: inTheKJV).isEmpty, "the KJV's Tobit 3 knows nothing of the Douay's")
        var onScripture = anchor
        onScripture.resource = "NASB95"
        XCTAssertTrue(actions.marks(on: onScripture).isEmpty, "the Bible's readers keep to NASB95")
        XCTAssertEqual(Reading.PageID(anchor: anchor), chapter.id)

        let model = try self.model(in: container)
        model.changed()
        XCTAssertEqual(model.notes(onPage: chapter).map(\.note.uid), [note.uid])
        XCTAssertEqual(model.marks(onPage: chapter).count, 1)
        XCTAssertTrue(model.notes(onPage: try page(kjv, 3)).isEmpty, "shown in that text only")
        XCTAssertTrue(model.marks(onPage: try page(kjv, 3)).isEmpty)
        model.location = .init(book: "TOB", chapter: 3)
        XCTAssertTrue(model.notesInChapter().isEmpty, "a Bible chapter of the same name and number never lists it")
    }

    func testSirachsPrologueIsAPageOfItsOwnAndNeverVerseZero() throws {
        let prologue = try XCTUnwrap(shelf.firstPage(sirach))
        XCTAssertEqual(prologue, Reading.PageID(book: sirach, key: "SIR.prologue", number: 1))
        let page = try XCTUnwrap(shelf.page(prologue))
        XCTAssertEqual(page.title, "Prologue")
        XCTAssertEqual(page.paragraphs.map(\.text), ["A made-up prologue title", "Made-up first prologue line", "Made-up second prologue line"])
        XCTAssertEqual(page.next, Reading.PageID(book: sirach, key: "SIR", number: 1))
        XCTAssertEqual(try self.page(sirach, 1).previous, prologue)
        XCTAssertEqual(try self.page(sirach, 1).paragraphs.map(\.text), ["Made-up Sirach one one"], "chapter 1 keeps its verses only")
        XCTAssertEqual(try self.page(sirach, 51).paragraphs[0].kind, .verse(1, own: nil, heading: "A made-up superscription."),
                       "words before a later chapter's verse 1 head it")
        XCTAssertEqual(shelf.contents(sirach, under: nil).first?.title, "Prologue")
        XCTAssertEqual(shelf.findPage(sirach, "the prologue"), prologue)

        let container = try store()
        let actions = StudyActions(context: container.mainContext, device: "Test")
        let anchor = try StudyActions.anchor(in: page.asChapter, start: 3, end: 3, startOffset: 8, endOffset: 14, resource: sirach.resource)
        XCTAssertEqual([anchor.book, String(anchor.chapter), String(anchor.start)], ["SIR.prologue", "1", "3"], "never chapter or verse 0")
        XCTAssertEqual(anchor.quote, "second")
        let note = try actions.newNote(anchor, body: "On the prologue")
        let other = try store()
        let report = try WebImport.run(StudyExport.data(container.mainContext), context: other.mainContext, library: Library.inMemory())
        XCTAssertEqual(report.notes, 1, report.problems.joined(separator: "; "))
        XCTAssertEqual(try XCTUnwrap(StudyActions(context: other.mainContext).note(note.uid)).anchor, anchor, "it round-trips through a backup")
    }

    func testARealignedVerseMakesItsNoteFindItsWordsOrWait() throws {
        let before = try page(douay, 3)
        let anchor = try StudyActions.anchor(in: before.asChapter, start: 2, end: 2, startOffset: 14, endOffset: 19, resource: douay.resource)
        XCTAssertEqual(Reading.locate(anchor, in: before), anchor)
        // A rebuild puts the same words at another number: the page's fingerprint changes, and the note goes with its words.
        try write("UPDATE extra_verses SET verse=3 WHERE source='DRA' AND book='TOB' AND chapter=3 AND verse=2")
        let moved = try page(douay, 3)
        XCTAssertNotEqual(moved.sha256, before.sha256, "the fingerprint is over the numbers and the words")
        let found = try XCTUnwrap(Reading.locate(anchor, in: moved))
        XCTAssertEqual([found.start, found.end, found.startOffset, found.endOffset], [3, 3, 14, 19])
        // A rebuild that changes the words: the note waits, never on other words.
        try write("UPDATE extra_verses SET text='Made-up other words' WHERE source='DRA' AND book='TOB' AND chapter=3 AND verse=3")
        XCTAssertNil(Reading.locate(anchor, in: try page(douay, 3)))
    }

    func testTheArchiveKeepsThemInBookStudy() throws {
        let container = try store()
        let actions = StudyActions(context: container.mainContext, device: "Test")
        let anchor = try StudyActions.anchor(in: try page(douay, 3).asChapter, start: 1, end: 2, startOffset: 0, endOffset: 7, resource: douay.resource)
        let note = try actions.newNote(anchor, body: "Across two verses")
        try actions.highlight(anchor, color: "blue")
        let archive = try StudyExport.build(container.mainContext)
        XCTAssertEqual((archive["notes"] as? [[String: Any]])?.count, 0, "never among the Bible's notes, which the web restore checks against NASB95")
        XCTAssertEqual((archive["highlights"] as? [[String: Any]])?.count, 0)
        let books = try XCTUnwrap(archive["book_study"] as? [String: Any])
        XCTAssertEqual((books["notes"] as? [[String: Any]])?.first?["resource"] as? String, "other:DRA/TOB")
        XCTAssertEqual((books["highlights"] as? [[String: Any]])?.count, 1)
        let other = try store()
        let report = try WebImport.run(StudyExport.data(container.mainContext), context: other.mainContext, library: Library.inMemory())
        XCTAssertEqual([report.notes, report.highlights], [1, 1], report.problems.joined(separator: "; "))
        XCTAssertEqual(try XCTUnwrap(StudyActions(context: other.mainContext).note(note.uid)).anchor, anchor)
    }

    func testTheRetiredChapterPageComesBackAsTheList() {
        // A tab saved before the lane (the side-by-side chapter page) opens the list, where each text opens the book.
        let list = TabPage.library(.otherBooks).id
        XCTAssertEqual(TabPage(id: list.replacingOccurrences(of: "otherbooks", with: "otherbook/TOB/3")), .library(.otherBooks))
    }

    func testOwnNumbersUseTheShortNameAndAcceptALongerStoredName() throws {
        let sirach = try XCTUnwrap(shelf.library.otherBook("SIR"))
        XCTAssertEqual(ReadingShelf.ownNumber("Sirach 1:13–15", book: sirach, chapter: 1), "13–15")
        let wisdom = OpenLibrary.OtherBook(id: "WIS", name: "Wisdom", group: "Apocrypha", chapters: 19, status: "Made-up", texts: [])
        XCTAssertEqual(ReadingShelf.ownNumber("Wisdom of Solomon 1:13", book: wisdom, chapter: 1), "13")
        XCTAssertEqual(ReadingShelf.ownNumber("Wisdom of Solomon 2:13", book: wisdom, chapter: 1), "2:13")
        XCTAssertEqual(ReadingShelf.ownNumber("Wisdomish 1:13", book: wisdom, chapter: 1), "Wisdomish 1:13")
    }

    func testSirachTitlesAndPlacesDropTheParentheticalName() throws {
        try write("INSERT INTO extra_verses VALUES('DRA','SIR',3,5,'Made-up fifth words',NULL,NULL)")
        let sirach = Reading.BookID.other(text: "DRA", book: "SIR")
        let page = try self.page(sirach, 3)
        XCTAssertEqual(shelf.info(sirach)?.title, "Sirach · Douay")
        XCTAssertEqual(page.bookTitle, "Sirach · Douay")
        XCTAssertEqual(page.title, "Sirach 3")
        XCTAssertEqual(shelf.pageTitle(page.id), "Sirach 3")
        let anchor = try StudyActions.anchor(in: page.asChapter, start: 5, end: 5, resource: sirach.resource)
        XCTAssertEqual(anchor.reference, "Sirach 3:5 · Douay")
        let prologue = try XCTUnwrap(shelf.firstPage(self.sirach).flatMap { shelf.page($0) })
        let before = try StudyActions.anchor(in: prologue.asChapter, start: 2, end: 2, resource: self.sirach.resource)
        XCTAssertEqual(before.reference, "Sirach · KJV · Prologue ¶2")
    }

    func testCanonStatusIsCreditAndNeverAVerseParagraph() throws {
        let page = try self.page(douay, 3)
        XCTAssertTrue(page.credit.contains("Made-up canon status"))
        XCTAssertTrue(page.credit.contains("Public domain"))
        XCTAssertEqual(page.paragraphs.count, 4)
        XCTAssertFalse(page.paragraphs.contains { $0.text.contains("canon status") })
    }

    func testThePrologueFingerprintIncludesItsDrawnHeading() throws {
        let id = try XCTUnwrap(shelf.firstPage(sirach))
        let before = try XCTUnwrap(shelf.page(id))
        try write("UPDATE extra_verses SET heading=NULL WHERE source='KJVA' AND book='SIR' AND verse=0")
        let after = try XCTUnwrap(shelf.page(id))
        XCTAssertNotEqual(after.sha256, before.sha256)
        XCTAssertEqual(after.paragraphs.map(\.text), Array(before.paragraphs.dropFirst()).map(\.text))
        let anchored = try StudyActions.anchor(in: before.asChapter, start: 3, end: 3, resource: sirach.resource)
        XCTAssertEqual(Reading.locate(anchored, in: after)?.start, 2, "the removed heading changes paragraph positions")
    }

    func testAColonPlaceFindsTheChapterBeforeTheColon() throws {
        XCTAssertEqual(shelf.findPage(douay, "Tobit 3:5"), try page(douay, 3).id)
        XCTAssertEqual(shelf.findPage(douay, "3:1"), try page(douay, 3).id)
    }

    func testGreekWordsUsePalatinoAndThePenFollowsTheHeading() throws {
        try write("INSERT INTO sources VALUES('LXXG','septuagint','Made-up Greek','LXX Greek','Public domain',1,31)")
        try write("INSERT INTO extra_verses VALUES('LXXG','TOB',3,1,'Αλφα βητα γαμμα','A made-up heading',NULL)")
        let greek = Reading.BookID.other(text: "LXXG", book: "TOB")
        let page = try self.page(greek, 3)
        let note = try StudyActions.anchor(in: page.asChapter, start: 1, end: 1, resource: greek.resource)
        let layout = ChapterLayout(page: page, marks: [], notes: [note], fontSize: 18, dark: false)
        let words = try XCTUnwrap(layout.verseSegments[1]?.first?.range)
        let font = try XCTUnwrap(layout.text.attribute(.font, at: words.location, effectiveRange: nil) as? PlatformFont)
        XCTAssertTrue(font.fontName.contains("Palatino"), font.fontName)
        let drawn = layout.text.string as NSString
        let heading = drawn.range(of: "A made-up heading")
        let pen = drawn.range(of: "✎")
        let number = drawn.range(of: "1")
        XCTAssertLessThan(heading.location, pen.location)
        XCTAssertLessThan(pen.location, number.location)
        XCTAssertLessThan(number.location, words.location)
        XCTAssertEqual(drawn.substring(with: words), page.paragraphs[0].text, "heading, pen and number stay outside the anchor")
    }

    func testOtherBooksNeverTakeASavedFollowDefault() throws {
        let defaults = UserDefaults(suiteName: "wol-other-follow-\(UUID().uuidString)")!
        defaults.set([douay.resource: BookFollow.both.rawValue], forKey: AppModel.followKey)
        let container = try store()  // kept to the end: a freed container traps SwiftData's next fetch
        defer { withExtendedLifetime(container) {} }
        let model = try self.model(in: container, defaults: defaults)
        XCTAssertEqual(model.followDefault(douay), .off)
        model.openBook(douay)
        XCTAssertEqual(model.currentBook?.follow, .off)
    }

    func testTheCatalogCallsTheApocryphaSourceBooksOutsideThe66() throws {
        let catalog = Catalog.build(shelf: shelf, library: shelf.library, facsimiles: Facsimiles(folder: folder), traditions: .init())
        let work = try XCTUnwrap(catalog.first { $0.id == "source:KJVA" })
        XCTAssertEqual(work.title, "Books outside the 66")
        XCTAssertEqual(work.opens, .page(.otherBooks))
    }

    func testBookFilterMatchesNotesHighlightsAndLiveAttachmentsByResource() throws {
        let container = try store()  // kept to the end: a freed container traps SwiftData's next fetch
        defer { withExtendedLifetime(container) {} }
        let model = try self.model(in: container)
        let page = try self.page(douay, 3)
        let anchor = try StudyActions.anchor(in: page.asChapter, start: 2, end: 2, resource: douay.resource)
        let direct = try model.actions.newNote(anchor, body: "On Tobit")
        let mark = try model.actions.highlight(anchor, color: "blue")
        let bible = try StudyActions.anchor(in: XCTUnwrap(model.library.chapter("Example", 1)), start: 1, end: 1)
        let attached = try model.actions.newNote(bible, body: "Attached to Tobit")
        let attachment = try model.actions.attach(attached, to: anchor, label: "Tobit")
        var sameName = anchor
        sameName.resource = "commentary:made-up"
        sameName.book = "Example"
        try model.actions.newNote(sameName, body: "A commentary")
        let commentaryMark = try model.actions.highlight(sameName, color: "gold")
        let bibleMark = try model.actions.highlight(bible, color: "green")
        model.changed()
        let filter = NoteFilter(book: "other", view: "All")
        XCTAssertEqual(Set(model.allNotes(filter).map(\.uid)), [direct.uid, attached.uid])
        XCTAssertEqual(model.allHighlights(filter).map(\.uid), [mark.uid])
        XCTAssertEqual(Set(model.allHighlights(NoteFilter(book: "Example", view: "All")).map(\.uid)), [bibleMark.uid])
        XCTAssertFalse(model.allHighlights(NoteFilter(book: "Example", view: "All")).contains { $0.uid == commentaryMark.uid })
        XCTAssertEqual(NoteFilter(definition: filter.definition), filter)
        XCTAssertTrue(filter.bookMatches("TOB", testament: nil, resource: douay.resource))
        XCTAssertFalse(filter.bookMatches("TOB", testament: nil, resource: "NASB95"))
        try model.actions.detach(attachment)
        model.changed()
        XCTAssertEqual(model.allNotes(filter).map(\.uid), [direct.uid], "removed attachments do not match")
        model.filter = filter
        model.saveFilter(named: "Books outside the 66")
        let other = try store()
        let report = try WebImport.run(StudyExport.data(model.context), context: other.mainContext, library: model.library)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
        XCTAssertEqual(StudyActions(context: other.mainContext).fetch(SavedFilter.self).first?.filter.book, "other")
    }

    func testNoPassageFilterAndMeaningSearchStaySeparateFromOtherBooksUntilAttachment() throws {
        let container = try store()
        defer { withExtendedLifetime(container) {} }
        let model = try self.model(in: container)
        let capture = try model.actions.newNote(.noPassage("capture"), body: "Words waiting for a passage")
        let page = try self.page(douay, 3)
        let anchor = try StudyActions.anchor(in: page.asChapter, start: 2, end: 2, resource: douay.resource)
        let meaning = try model.actions.saveMeaning(name: "Mercy", color: "blue")
        let mark = try model.actions.highlight(anchor, color: "blue", meaning: meaning)
        model.changed()
        let unplaced = NoteFilter(book: "unplaced", view: "All")
        let outside = NoteFilter(book: "other", view: "All")
        XCTAssertEqual(model.allNotes(unplaced).map(\.uid), [capture.uid])
        XCTAssertTrue(model.allHighlights(unplaced).isEmpty)
        for book in ["other", "ot", "nt", "Example"] {
            XCTAssertTrue(model.allNotes(NoteFilter(book: book)).isEmpty, book)
        }
        var meanings = NoteFilter(query: "highlight: Mercy", book: "other", view: "All")
        XCTAssertTrue(model.allNotes(meanings).isEmpty)
        XCTAssertEqual(model.allHighlights(meanings).map(\.uid), [mark.uid])
        meanings.book = "unplaced"
        XCTAssertTrue(model.allHighlights(meanings).isEmpty)
        let attachment = try model.actions.attach(capture, to: anchor)
        model.changed()
        XCTAssertEqual(model.allNotes(outside).map(\.uid), [capture.uid])
        XCTAssertTrue(model.allNotes(unplaced).isEmpty)
        XCTAssertEqual(capture.resource, "thought:capture")
        try model.actions.detach(attachment)
        model.changed()
        XCTAssertTrue(model.allNotes(outside).isEmpty)
        XCTAssertEqual(model.allNotes(unplaced).map(\.uid), [capture.uid])
    }

    func testRemovedHighlightsStayOffTheOtherBookPageUntilRestoreHighlight() throws {
        let container = try store()  // kept to the end: a freed container traps SwiftData's next fetch
        defer { withExtendedLifetime(container) {} }
        let model = try self.model(in: container)
        let page = try self.page(douay, 3)
        let anchor = try StudyActions.anchor(in: page.asChapter, start: 2, end: 2, resource: douay.resource)
        let mark = try model.actions.highlight(anchor, color: "blue")
        model.changed()
        XCTAssertEqual(model.marks(onPage: page).map(\.mark.uid), [mark.uid])
        try model.actions.remove(mark)
        model.changed()
        XCTAssertTrue(model.marks(onPage: page).isEmpty)
        XCTAssertEqual(model.actions.allMarkRows().map(\.uid), [mark.uid])
        let report = ClaudeOps.run(["id": "restore-other", "model": "test", "request": "restore", "ops": [["op": "restoreHighlight", "highlight": mark.uid]]],
                                  name: "restore-other", model: model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(model.marks(onPage: page).map(\.mark.uid), [mark.uid])
        XCTAssertTrue(model.marks(onPage: try self.page(kjv, 3)).isEmpty)
    }

    func testOtherBookPenAndMarginPiecesRoundTripAndStayAtTheirVerse() throws {
        let container = try store()
        let model = try self.model(in: container)
        let page = try self.page(douay, 3)
        let session = BookSession(book: douay, page: page.id, shelf: shelf, follow: .off)
        model.openBooks.append(session)
        let stroke = InkStroke(color: "red", width: 0.09, points: [[0, 0, 0.5], [1.5, 0.4, 0.5]], tool: "pen")
        model.ink(.add(uid: "other-ink", verse: 2, start: 14, end: 19, strokes: [stroke]), drawnOn: try XCTUnwrap(model.inkPlace(session)))
        let section = try model.actions.addSection(book: "TOB", chapter: 3, start: 2, end: 2, height: 3,
                                                   at: Reading.writingAnchor(paragraph: 2, in: page))
        let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 20, 0.5], [70, 20, 0.5]])
        try model.actions.write(section, strokes: [line], height: 3)
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let books = try XCTUnwrap(archive["book_study"] as? [String: Any])
        XCTAssertEqual((books["ink"] as? [[String: Any]])?.first?["resource"] as? String, douay.resource)
        XCTAssertEqual((books["writing"] as? [[String: Any]])?.first?["resource"] as? String, douay.resource)
        XCTAssertFalse((books["pieces"] as? [[String: Any]] ?? []).isEmpty, "N2 writing is kept in pieces")
        XCTAssertTrue(((archive["scripture_ink"] as? [String: Any])?["inks"] as? [[String: Any]] ?? []).isEmpty)
        XCTAssertTrue(((archive["page_writing"] as? [String: Any])?["writing"] as? [[String: Any]] ?? []).isEmpty)
        let other = try store()
        let report = try WebImport.run(data, context: other.mainContext, library: model.library)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
        XCTAssertNoThrow(try WebImport.verifyRestored(data, context: other.mainContext))
        let back = try self.model(in: other)
        let ink = try XCTUnwrap(back.actions.ink("other-ink"))
        XCTAssertEqual(ink.anchor, model.actions.ink("other-ink")?.anchor)
        XCTAssertEqual(back.actions.drawnStrokes(ink), [stroke])
        let margin = try XCTUnwrap(back.actions.pageWriting(section.uid))
        XCTAssertEqual(margin.anchor, section.anchor)
        XCTAssertEqual(PageWritings.strokes(back.actions.drawnDrawing(margin)), [line])
        try write("UPDATE extra_verses SET heading='A changed heading', native='Tobit 3:2b' WHERE source='DRA' AND book='TOB' AND chapter=3 AND verse=2")
        let changed = try self.page(douay, 3)
        let reopened = BookSession(book: douay, page: changed.id, shelf: shelf, follow: .off)
        back.openBooks.append(reopened)
        XCTAssertEqual(back.inkOnPage(changed).map { [$0.verse, $0.offset] }, [[2, 14]])
        XCTAssertEqual(back.inkOnPage(changed).first?.strokes, [stroke])
        XCTAssertEqual(back.bookWritingBlocks(reopened).map { [$0.start, $0.end] }, [[2, 2]])
        XCTAssertEqual(back.bookWritingBlocks(reopened).map(\.unplaced), [false])
    }

    func testAnUnknownReaderKindRoundTripsWithoutBecomingScripture() throws {
        let container = try store()
        let model = try self.model(in: container)
        var anchor = try StudyActions.anchor(in: page(douay, 3).asChapter, start: 2, end: 2, resource: "future:x/y")
        // Same book and chapter as the Bible page: an older-shaped reader must still keep it apart.
        anchor.book = "Example"
        anchor.chapter = 1
        let note = try model.actions.newNote(anchor, body: "For a later reader")
        try model.actions.highlight(anchor, color: "blue")
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let books = try XCTUnwrap(archive["book_study"] as? [String: Any])
        XCTAssertEqual((books["notes"] as? [[String: Any]])?.first?["resource"] as? String, "future:x/y")
        XCTAssertTrue((archive["notes"] as? [[String: Any]] ?? []).isEmpty)
        XCTAssertTrue((archive["highlights"] as? [[String: Any]] ?? []).isEmpty)
        let other = try store()
        let report = try WebImport.run(data, context: other.mainContext, library: model.library)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
        let back = try self.model(in: other)
        XCTAssertEqual(back.actions.note(note.uid)?.anchor, anchor)
        XCTAssertEqual(back.actions.liveMarks().first?.anchor, anchor)
        XCTAssertNil(Reading.BookID(resource: anchor.resource), "this build cannot read that kind")
        XCTAssertNil(Reading.PageID(anchor: anchor))
        XCTAssertTrue(back.notesInChapter().isEmpty)
        XCTAssertTrue(back.allHighlights(NoteFilter(book: "Example", view: "All")).isEmpty)
        let again = try StudyExport.build(other.mainContext)
        XCTAssertEqual(((again["book_study"] as? [String: Any])?["notes"] as? [[String: Any]])?.first?["resource"] as? String, anchor.resource)
        XCTAssertNoThrow(try WebImport.verifyRestored(data, context: other.mainContext))
    }
}
