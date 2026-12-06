import SQLite3
import SwiftData
import XCTest

/// The Library as a page in a tab and books in full-size tabs (decision 115, docs/lanes/library.md):
/// the catalog (one list, eleven kinds since lane reshelving, traditions across kinds), the Library tab turning into the
/// work picked, a new tab keeping it, the tabs as one list, Finished taking a book off Reading
/// without losing its place (and surviving another device's copy), ⌘K's works, and a commentary tab
/// stepping to another commentary at the same verse. Against small made-up reference files; none of
/// it is any book's text.
@MainActor
final class LibraryTabTests: XCTestCase {
    var folder: URL!
    var container: ModelContainer!
    var defaults: UserDefaults!
    var saved: [String: Any] = [:]
    static let keys = ["readingTabs", "readingTabs.showing", "readingTabs.library", "readingTabs.bibles", "readingTabs.frontBible",
                       "readingTabs.tiles", "readingTabs.unlinked", "readingTabs.kept", "readingTabs#1.kept",
                       "readingTabs#1", "readingTabs#1.showing", "readingTabs#1.library", "readingTabs#1.bibles", "readingTabs#1.frontBible",
                       "readingTabs#1.tiles", "readingTabs#1.unlinked",
                       "readingTabs.columnRoom", "readingTabs#1.columnRoom"]

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-librarytab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.makeBooks(in: folder)
        try Self.makeLibrary(in: folder)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defaults = UserDefaults(suiteName: "wol-librarytab-\(UUID().uuidString)")
        // Each test starts with no kept tabs (another class, or an earlier run, may have left some).
        for key in Self.keys {
            if let v = UserDefaults.standard.object(forKey: key) { saved[key] = v }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() async throws {
        for key in Self.keys {
            if let v = saved[key] { UserDefaults.standard.set(v, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    func makeModel(slot: Int = 0) throws -> AppModel {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let empty = folder.appending(path: "none")
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             vault: VaultData(folder: empty), openLibrary: OpenLibrary(folder: folder), sermons: Sermons(folder: empty),
                             classicBooks: Books(folder: folder), slot: slot)
        model.location = .init(book: "Example", chapter: 1)
        model.catalogCache = Catalog.build(shelf: model.shelf, library: model.openLibrary, facsimiles: Facsimiles(folder: empty),
                                           traditions: Self.traditions)
        return model
    }

    static let traditions = Catalog.Traditions.load(Data("""
        {"version": 1,
         "traditions": [{"id": "puritans", "name": "Puritans"}, {"id": "brethren", "name": "Brethren and dispensational"}],
         "authors": {"An Author": "puritans", "Someone Else": "brethren"},
         "works": {"commentary:darby-made-up": {"tradition": "brethren", "when": "1857–1867"}}}
        """.utf8))

    func work(_ model: AppModel, _ id: String) throws -> Catalog.Work {
        try XCTUnwrap(model.catalog.first { $0.id == id }, "\(id) in the catalog")
    }

    // MARK: The catalog

    func testTheCatalogListsEachWorkOnceUnderItsKind() throws {
        let model = try makeModel()
        let ids = model.catalog.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "each work once")
        XCTAssertEqual(try work(model, "book:made-up").kind, .books)
        XCTAssertEqual(try work(model, "commentary:darby-made-up").kind, .commentaries)
        XCTAssertEqual(try work(model, "commentary:notes-made-up").kind, .studyBibles, "a commentary in the Study notes group is a study Bible")
        XCTAssertEqual(try work(model, "source:easton-made-up").kind, .reference)
        XCTAssertEqual(try work(model, "source:bsb-made-up").kind, .bibles)
        XCTAssertEqual(try work(model, "commentary:darby-made-up").approach, "Verse by verse")
        XCTAssertEqual(Catalog.counts(model.catalog)[.commentaries], 1)
    }

    func testWhenAndWhoCrossesKinds() throws {
        let model = try makeModel()
        var filter = Catalog.Filter()
        filter.tradition = "brethren"
        let found = Set(model.catalog.filter { Catalog.matches($0, filter, reading: .init()) }.map(\.id))
        // A Brethren book (by its author) and a Brethren commentary (its own entry), one filter:
        // "Brethren writers" and "Brethren and dispensational" were two groupings before.
        XCTAssertEqual(found, ["book:other", "commentary:darby-made-up"])
        filter.tradition = "puritans"
        XCTAssertEqual(model.catalog.filter { Catalog.matches($0, filter, reading: .init()) }.map(\.id), ["book:made-up"])
    }

    /// W1-27: Covers is one choice; a testament or a book narrows by the commentaries with notes there.
    func testCoversIsOneChoice() throws {
        let model = try makeModel()
        XCTAssertEqual(Set(model.openLibrary.commentarySources(books: ["Example"])), ["darby-made-up", "notes-made-up"])
        XCTAssertEqual(model.openLibrary.commentarySources(books: ["Nowhere"]), [])
        var filter = Catalog.Filter()
        XCTAssertTrue(filter.isEmpty)
        filter.covers = .wholeBible
        XCTAssertTrue(filter.wholeBible)
        XCTAssertFalse(filter.isEmpty)
        filter.covers = .testament("NT")
        XCTAssertFalse(filter.wholeBible, "one choice at a time")
        filter.covering = Set(model.openLibrary.commentarySources(books: ["Nowhere"]).map { "commentary:" + $0 })
        XCTAssertFalse(model.catalog.contains { $0.kind == .commentaries && Catalog.matches($0, filter, reading: .init()) })
        XCTAssertEqual(Catalog.Covers.chapter(book: "Psalms", chapter: 23).name, "Has Psalm 23")
        XCTAssertEqual(Catalog.Covers.book("Romans").name, "Has Romans")
        XCTAssertEqual(Catalog.Covers.testament("OT").name, "Old Testament")
        // What filters, in words, for the heading.
        var named = Catalog.Filter()
        named.kind = .commentaries
        named.covers = .chapter(book: "Romans", chapter: 8)
        named.text = " grace "
        XCTAssertEqual(Catalog.summary(named, tradition: "Puritans", about: nil), "Commentaries · Puritans · Has Romans 8 · “grace”")
    }

    func testTheSameAuthorIsKnownByHisSurname() {
        XCTAssertTrue(Catalog.sameAuthor("C. S. Lewis", "Lewis"))
        XCTAssertFalse(Catalog.sameAuthor("C. S. Lewis", "Keller"))
        XCTAssertTrue(Catalog.same("Mere Christianity", "mere christianity"))
        XCTAssertEqual(Catalog.creedTradition("1646"), "puritans")
        XCTAssertEqual(Catalog.creedTradition("1563"), "reformation")
    }

    func testSearchNeedsEveryWordAndSortsByWhenWritten() throws {
        let model = try makeModel()
        var filter = Catalog.Filter()
        filter.text = "made treatise"
        XCTAssertEqual(model.catalog.filter { Catalog.matches($0, filter, reading: .init()) }.map(\.id), ["book:made-up"])
        let books = model.catalog.filter { $0.kind == .books }
        XCTAssertEqual(Catalog.sorted(books, by: .written, reading: .init()).map(\.id), ["book:made-up", "book:other"], "1650 before 1700")
    }

    // MARK: The Library tab

    func testPickingAWorkTurnsTheLibraryTabIntoIt() throws {
        let model = try makeModel()
        model.openLibrary()
        XCTAssertTrue(model.showingLibrary)
        XCTAssertEqual(model.readerTabs.filter { $0 != .study }, [.bible, .library])
        model.open(try work(model, "book:made-up"))
        XCTAssertFalse(model.showingLibrary)
        XCTAssertNil(model.libraryTabIndex, "the Library tab became the book")
        XCTAssertEqual(model.readerTabs.filter { $0 != .study }, [.bible, .book(.init(kind: .classic, id: "made-up"))])
        XCTAssertEqual(model.tab, .init(kind: .classic, id: "made-up"))
    }

    func testTheWorkTakesTheLibraryTabsPlace() throws {
        let model = try makeModel()
        model.openBook(.init(kind: .classic, id: "other"))
        model.openLibrary()
        model.moveTab(.library, before: .book(.init(kind: .classic, id: "other")))
        XCTAssertEqual(model.readerTabs.filter { $0 != .study }, [.bible, .library, .book(.init(kind: .classic, id: "other"))])
        model.open(try work(model, "book:made-up"))
        XCTAssertEqual(model.readerTabs.filter { $0 != .study }, [.bible, .book(.init(kind: .classic, id: "made-up")), .book(.init(kind: .classic, id: "other"))])
    }

    func testOpenInNewTabKeepsTheLibraryInFront() throws {
        let model = try makeModel()
        model.openLibrary()
        model.open(try work(model, "book:made-up"), newTab: true)
        XCTAssertTrue(model.showingLibrary)
        XCTAssertEqual(model.readerTabs.filter { $0 != .study }, [.bible, .book(.init(kind: .classic, id: "made-up")), .library])
    }

    func testTabsStepAndCloseAsOneList() throws {
        let model = try makeModel()
        model.openBook(.init(kind: .classic, id: "made-up"))
        model.openLibrary()
        XCTAssertEqual(model.currentReaderTab, .library)
        model.stepTab(1)
        XCTAssertEqual(model.currentReaderTab, .bible, "past the last, the first")
        model.stepTab(-1)
        XCTAssertEqual(model.currentReaderTab, .library)
        model.close(.library)
        XCTAssertNil(model.libraryTabIndex)
        XCTAssertEqual(model.currentReaderTab, .book(.init(kind: .classic, id: "made-up")), "the tab before it")
    }

    /// A Library page asked for by name opens as a tab of its own (lane Every tab, E2), not pushed
    /// inside the Library tab as decision 115 had it.
    func testALibraryPageOpensAsItsOwnTab() throws {
        let model = try makeModel()
        model.openLibraryPage(.hymns)
        XCTAssertEqual(model.tiles.activeFront, TabPage.library(.hymns).id)
        XCTAssertEqual(model.libraryPath.count, 0)
        XCTAssertEqual(model.libraryDepth, 0, "nothing pushed in the Library tab's own stack either")
        // A classic book's page asked for in a sheet opens in its reader tab instead.
        model.libraryOpening = .book("made-up", section: 3, at: nil)
        XCTAssertNil(model.libraryOpening)
        XCTAssertEqual(model.tab, .init(kind: .classic, id: "made-up"))
        XCTAssertEqual(model.currentBook?.pageID.number, 3, "section 3 is the book's third part (its order 2)")
    }

    // MARK: Finished

    func testFinishedLeavesReadingKeepsThePlaceAndOpeningReopens() throws {
        let model = try makeModel()
        let id = Reading.BookID(kind: .classic, id: "made-up")
        model.openBook(id)
        XCTAssertEqual(model.readingPlaces().map(\.uid), [id.resource])
        model.finishReading(id)
        XCTAssertTrue(model.isFinished(id))
        XCTAssertTrue(model.readingPlaces().isEmpty, "off the list he's reading")
        XCTAssertNotNil(model.readingPlace(id), "the place is kept, not deleted")
        XCTAssertTrue(model.catalogReading().finished.contains(id.resource))
        model.openBook(id)
        XCTAssertFalse(model.isFinished(id), "opening it on purpose puts it back")
        XCTAssertEqual(model.readingPlaces().map(\.uid), [id.resource])
    }

    func testAScrollSavedWithAnotherDevicesCopyKeepsFinished() throws {
        let model = try makeModel()
        let id = Reading.BookID(kind: .classic, id: "made-up")
        let context = container.mainContext
        // Two devices each made a copy before they synced: one finished it, the other read later.
        let finished = ReadingPlace(uid: id.resource, key: "made-up", number: 2, paragraph: 1, title: "Chapter 1")
        finished.finishedAt = .now.addingTimeInterval(-600)
        finished.updatedAt = .now.addingTimeInterval(-600)
        let later = ReadingPlace(uid: id.resource, key: "made-up", number: 2, paragraph: 1, title: "Chapter 1")
        later.updatedAt = .now.addingTimeInterval(-60)
        context.insert(finished)
        context.insert(later)
        try context.save()
        XCTAssertTrue(model.isFinished(id))
        // A scroll save on the newer copy removes the older one; the Finished goes with the kept copy.
        model.rememberPlace(of: id, page: .init(book: id, key: "made-up", number: 3), paragraph: 2, force: true)
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<ReadingPlace>()).count, 1)
        XCTAssertTrue(model.isFinished(id), "a scroll never undoes another device's Finished")
        XCTAssertTrue(model.readingPlaces().isEmpty)
    }

    func testFinishingKeepsWhichCopyHoldsHisPlace() throws {
        let model = try makeModel()
        let id = Reading.BookID(kind: .classic, id: "made-up")
        let context = container.mainContext
        // Two devices' copies: chapter 1 read earlier, chapter 2 read later.
        let earlier = ReadingPlace(uid: id.resource, key: "made-up", number: 2, paragraph: 1, title: "Chapter 1")
        earlier.updatedAt = .now.addingTimeInterval(-600)
        let later = ReadingPlace(uid: id.resource, key: "made-up", number: 3, paragraph: 1, title: "Chapter 2")
        later.updatedAt = .now.addingTimeInterval(-60)
        context.insert(earlier)
        context.insert(later)
        try context.save()
        model.finishReading(id)
        XCTAssertEqual(model.readingPlace(id)?.number, 3, "the newest copy still holds where he is (Codex, 2026-10-18)")
        model.openBook(id)
        XCTAssertEqual(model.currentBook?.pageID.number, 3, "reopened at chapter 2, not the older copy's chapter 1")
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<ReadingPlace>()).map(\.number), [3], "the cleanup kept chapter 2")
    }

    func testClosingABookBeforeTheLibraryKeepsItsPlaceAndFront() throws {
        let model = try makeModel()
        let a = Reading.BookID(kind: .classic, id: "made-up"), b = Reading.BookID(kind: .classic, id: "other")
        model.openBook(a)
        model.openLibrary()
        model.openInBackground(b)
        XCTAssertEqual(model.readerTabs.filter { $0 != .study }, [.bible, .book(a), .book(b), .library])
        model.moveTab(.library, before: .book(b))
        XCTAssertEqual(model.readerTabs.filter { $0 != .study }, [.bible, .book(a), .library, .book(b)])
        model.close(.book(a))
        XCTAssertEqual(model.readerTabs.filter { $0 != .study }, [.bible, .library, .book(b)], "the Library before B still")
        XCTAssertTrue(model.showingLibrary, "a book closed behind the Library leaves it in front")
    }

    func testRelaunchKeepsTheLibraryTabAndItsPlace() throws {
        let model = try makeModel()
        model.openBook(.init(kind: .classic, id: "made-up"))
        model.openBook(.init(kind: .classic, id: "other"))
        model.openLibrary()
        model.moveTab(.library, before: .book(.init(kind: .classic, id: "other")))
        guard AppModel.keepsViewSettings else { throw XCTSkip("tabs aren't kept by a scratch-store run") }
        let again = try makeModel()
        again.restoreTabs()
        XCTAssertEqual(again.readerTabs.filter { $0 != .study }, model.readerTabs.filter { $0 != .study }, "the Library's place among the tabs, read before anything saves")
        XCTAssertTrue(again.showingLibrary)
    }

    // MARK: Bible tabs (decision 116)

    func testABiblePickedInTheLibraryOpensInATabOfItsOwn() throws {
        let model = try makeModel()
        model.openLibrary()
        model.open(try work(model, "source:bsb-made-up"))
        XCTAssertFalse(model.showingLibrary)
        XCTAssertEqual(model.readerTabs.filter { $0 != .study }, [.bible, .bibleTab("bsb-made-up")], "the Library tab became the Bible's tab")
        XCTAssertEqual(model.currentReaderTab, .bibleTab("bsb-made-up"))
        XCTAssertEqual(model.readerOptions.bible, "bsb-made-up", "that Bible alone on the page")
        model.select(.bible)
        XCTAssertEqual(model.readerOptions.bible, "", "the first tab is still NASB95")
        model.select(.bibleTab("bsb-made-up"))
        XCTAssertEqual(model.readerOptions.bible, "bsb-made-up")
        XCTAssertEqual(model.title(of: .bible), "NASB95 · Example 1")
    }

    func testABibleAlreadyInATabIsChosenNotOpenedAgain() throws {
        let model = try makeModel()
        model.openBibleTab("bsb-made-up")
        model.openBibleTab("bsb-made-up")
        XCTAssertEqual(model.bibleTabs, ["bsb-made-up"])
        model.openBibleTab(AppModel.studyBible)
        XCTAssertEqual(model.currentReaderTab, .bible, "the first tab holds NASB95: it comes to the front")
        XCTAssertEqual(model.bibleTabs, ["bsb-made-up"])
    }

    func testChangingTheBibleInATabChangesThatTab() throws {
        let model = try makeModel()
        model.openBibleTab("bsb-made-up")
        model.readBible("second-made-up")
        XCTAssertEqual(model.bibleTabs, ["second-made-up"], "the tab in front took the Bible chosen on its page")
        XCTAssertEqual(model.currentReaderTab, .bibleTab("second-made-up"))
        model.select(.bible)
        model.readBible("bsb-made-up")
        XCTAssertEqual(model.bibleTabs, ["second-made-up"], "the first tab's own Bible changed; the other tab kept its")
        XCTAssertEqual(model.bible(of: .bible), "bsb-made-up")
        model.select(.bibleTab("second-made-up"))
        model.readBible("bsb-made-up")
        XCTAssertEqual(model.currentReaderTab, .bibleTab("bsb-made-up"))
        model.openBibleTab("second-made-up")
        model.readBible("bsb-made-up")
        XCTAssertEqual(model.bibleTabs, ["bsb-made-up"], "two tabs never hold one Bible")
    }

    func testClosingTheBibleTabInFrontGoesBackToTheOneBefore() throws {
        let model = try makeModel()
        model.openBibleTab("bsb-made-up")
        model.openBibleTab("second-made-up")
        model.close(.bibleTab("second-made-up"))
        XCTAssertEqual(model.currentReaderTab, .bibleTab("bsb-made-up"))
        XCTAssertEqual(model.readerOptions.bible, "bsb-made-up")
        model.close(.bibleTab("bsb-made-up"))
        XCTAssertEqual(model.currentReaderTab, .bible)
        XCTAssertEqual(model.readerOptions.bible, "", "NASB95, the first tab's own")
        // The Bible isn't required now (decision 118): it closes, and comes back.
        model.close(.bible)
        XCTAssertEqual(model.readerTabs.filter { $0 != .study }, [])
        model.showBible()
        XCTAssertEqual(model.readerTabs.filter { $0 != .study }, [.bible])
    }

    func testThePenGoesToNasbsTab() throws {
        let model = try makeModel()
        model.openBibleTab("bsb-made-up")
        model.toNasbForInk()
        XCTAssertEqual(model.currentReaderTab, .bible)
        XCTAssertEqual(model.readerOptions.bible, "")
        XCTAssertEqual(model.bibleTabs, ["bsb-made-up"], "the other Bible's tab stays open")
    }

    func testBibleTabsComeBackAndTheSettingKeepsTheFirstTabsBible() throws {
        let model = try makeModel()
        model.openBibleTab("bsb-made-up")
        // Reader options are saved with the first tab's Bible, never the tab in front's.
        let data = try XCTUnwrap(defaults.data(forKey: "readerOptions"))
        XCTAssertEqual(try JSONDecoder().decode(AppModel.ReaderOptions.self, from: data).bible, "")
        guard AppModel.keepsViewSettings else { throw XCTSkip("tabs aren't kept by a scratch-store run") }
        let again = try makeModel()
        again.restoreTabs()
        XCTAssertEqual(again.readerTabs.filter { $0 != .study }, [.bible, .bibleTab("bsb-made-up")])
        XCTAssertEqual(again.currentReaderTab, .bibleTab("bsb-made-up"))
        XCTAssertEqual(again.readerOptions.bible, "bsb-made-up")
        again.select(.bible)
        XCTAssertEqual(again.readerOptions.bible, "")
    }

    func testWordsSelectedInOneBibleBecomeWholeVersesInAnother() throws {
        let model = try makeModel()
        model.openBibleTab("bsb-made-up")
        model.selection = .init(start: 1, end: 2, startOffset: 5, endOffset: 9)
        model.select(.bible)
        XCTAssertEqual(model.selection, .init(start: 1, end: 2), "the same verses, whole: the offsets were the other wording's")
    }

    func testAnotherWindowRestoresItsOwnBibleTabs() throws {
        guard AppModel.keepsViewSettings else { throw XCTSkip("tabs aren't kept by a scratch-store run") }
        let first = try makeModel()
        first.openBibleTab("second-made-up")
        let second = try makeModel(slot: 1)
        second.openBibleTab("bsb-made-up")
        let again = try makeModel(slot: 1)
        XCTAssertEqual(again.bibleTabs, ["bsb-made-up"], "window 1's own tabs, not window 0's")
    }

    func testSwitchingToAnOpenCommentaryTakesItToTheVerse() throws {
        let model = try makeModel()
        let darby = Reading.BookID(kind: .commentary, id: "darby-made-up"), notes = Reading.BookID(kind: .commentary, id: "notes-made-up")
        model.openBook(notes, page: .init(book: notes, key: "Example", number: 1), paragraph: 1)
        model.openBook(darby, page: .init(book: darby, key: "Example", number: 1))
        let session = try XCTUnwrap(model.currentBook)
        session.topParagraph = try XCTUnwrap(session.page?.paragraphs.firstIndex { $0.text.contains("on verse two") }.map { $0 + 1 })
        model.switchCommentary(session, to: "notes-made-up")
        let now = try XCTUnwrap(model.currentBook)
        XCTAssertEqual(now.book, notes)
        XCTAssertEqual(now.page?.passage(at: now.scrollParagraph ?? 1)?.verse, 2, "the open tab went to the same verse")
    }

    func testAnEntryShownOnceCountsItsOtherSource() {
        var work = Catalog.Work(id: "book:mere", kind: .books, title: "Mere Christianity", author: "C. S. Lewis", when: "1952",
                                opens: .reader(.init(kind: .classic, id: "mere")))
        work.aliases = ["vault:Mere Christianity (Lewis)"]
        var reading = Catalog.ReadingState()
        reading.withNotes = ["vault:Mere Christianity (Lewis)"]
        reading.finished = ["vault:Mere Christianity (Lewis)"]
        var filter = Catalog.Filter()
        filter.status = .withNotes
        XCTAssertTrue(Catalog.matches(work, filter, reading: reading), "notes on the vault's copy count")
        filter.status = .finished
        XCTAssertTrue(Catalog.matches(work, filter, reading: reading))
    }

    // MARK: ⌘K

    func testFindWorksPutsOpenTabsFirstAndNeedsEveryWord() throws {
        let model = try makeModel()
        XCTAssertEqual(Set(model.findWorks("an", limit: 10).filter { $0.kind == .books }.map(\.id)), ["book:made-up", "book:other"])
        model.openBook(.init(kind: .classic, id: "other"))
        XCTAssertEqual(model.findWorks("an").first?.id, "book:other", "an open tab first")
        XCTAssertEqual(model.findWorks("made treatise").map(\.id), ["book:made-up"])
        XCTAssertTrue(model.findWorks("zzqq").isEmpty)
    }

    // MARK: Commentaries at the same verse

    func testNextCommentaryKeepsTheVerse() throws {
        let model = try makeModel()
        let darby = Reading.BookID(kind: .commentary, id: "darby-made-up")
        model.openBook(darby, page: .init(book: darby, key: "Example", number: 1))
        let session = try XCTUnwrap(model.currentBook)
        session.topParagraph = try XCTUnwrap(session.page?.paragraphs.firstIndex { $0.text.contains("on verse two") }.map { $0 + 1 })
        let choices = try XCTUnwrap(model.commentaryChoices(session))
        XCTAssertEqual(choices.passage.verse, 2)
        XCTAssertEqual(Set(choices.sources), ["darby-made-up", "notes-made-up"])
        model.stepCommentary(1)
        let now = try XCTUnwrap(model.currentBook)
        XCTAssertEqual(now.book, .init(kind: .commentary, id: "notes-made-up"), "the tab turned to the other commentary")
        XCTAssertEqual(model.openBooks.count, 1, "in place, not a new tab")
        XCTAssertEqual(model.tiles.allTabs.filter { $0.hasPrefix("commentary:") }, [now.book.resource],
                       "its tab turned too: no tab left without its commentary (Codex, tiles round 1)")
        XCTAssertEqual(now.page?.passage(at: now.scrollParagraph ?? 1)?.verse, 2, "at the same verse")
    }

    // MARK: Fixtures (made up)

    static func makeBooks(in folder: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "books.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE books(id TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL, written TEXT NOT NULL,
              grp TEXT NOT NULL, licence TEXT NOT NULL, ord INTEGER NOT NULL, sections INTEGER NOT NULL, words INTEGER NOT NULL,
              refs INTEGER NOT NULL);
            CREATE TABLE sections(id INTEGER PRIMARY KEY, book TEXT NOT NULL, ord INTEGER NOT NULL, parent INTEGER,
              depth INTEGER NOT NULL, title TEXT NOT NULL, body BLOB, words INTEGER NOT NULL, children INTEGER NOT NULL);
            CREATE TABLE section_refs(section INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
              para INTEGER NOT NULL, note INTEGER NOT NULL);
            CREATE VIRTUAL TABLE sections_fts USING fts5(title, body, content='', tokenize='porter unicode61');
            INSERT INTO books VALUES('made-up','A Made-up Treatise','An Author','1650','Theology','Public domain',0,3,40,0),
              ('other','Another Book','Someone Else','1700','The Christian life','Public domain',1,1,10,0);
            INSERT INTO sections(id,book,ord,parent,depth,title,body,words,children) VALUES
              (1,'made-up',0,NULL,0,'Book One',NULL,0,2),(2,'made-up',1,1,1,'Chapter 1',?,20,0),(3,'made-up',2,1,1,'Chapter 2',?,20,0),
              (5,'other',0,NULL,0,'Only Chapter',?,10,0);
            """
        let bodies = try [
            #"[{"t":"p","s":["The first made-up chapter."]}]"#,
            #"[{"t":"p","s":["The second made-up chapter."]}]"#,
            #"[{"t":"p","s":["Another made-up page."]}]"#,
        ].map(SermonsTests.zlib)
        let parts = sql.components(separatedBy: ";\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var bodyIndex = 0
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for part in parts {
            var s: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, part, -1, &s, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
            for i in 0..<sqlite3_bind_parameter_count(s) {
                let body = bodies[bodyIndex]
                bodyIndex += 1
                _ = body.withUnsafeBytes { sqlite3_bind_blob(s, i + 1, $0.baseAddress, Int32(body.count), transient) }
            }
            XCTAssertEqual(sqlite3_step(s), SQLITE_DONE, String(cString: sqlite3_errmsg(db)))
            sqlite3_finalize(s)
        }
    }

    static func makeLibrary(in folder: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE source_groups(source TEXT PRIMARY KEY, grp TEXT, grp_ord INTEGER);
            CREATE TABLE comments(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, last INTEGER, text TEXT);
            CREATE TABLE bible(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT, notes TEXT,
              PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
            INSERT INTO sources VALUES('darby-made-up','commentary','A Made-up Synopsis','Darby','Public domain',2,0),
              ('notes-made-up','commentary','Made-up Study Notes','Notes','Public domain',2,1),
              ('easton-made-up','dictionary','A Made-up Dictionary','Easton','Public domain',0,2),
              ('bsb-made-up','translation','A Made-up Bible','MUB','Public domain',0,3),
              ('second-made-up','translation','Another Made-up Bible','AMB','Public domain',0,4);
            INSERT INTO bible VALUES('bsb-made-up','Example',1,1,'Made-up words of verse one.',NULL,NULL),
              ('bsb-made-up','Example',1,2,'Made-up words of verse two.',NULL,NULL),
              ('second-made-up','Example',1,1,'Other made-up words of verse one.',NULL,NULL),
              ('second-made-up','Example',1,2,'Other made-up words of verse two.',NULL,NULL);
            INSERT INTO source_groups VALUES('notes-made-up','Study notes',0),('darby-made-up','Whole Bible',1);
            INSERT INTO comments VALUES('darby-made-up','Example',1,1,1,'Darby on verse one, made up.'),
              ('darby-made-up','Example',1,2,2,'Darby on verse two, made up.'),
              ('notes-made-up','Example',1,1,1,'Notes on verse one, made up.'),
              ('notes-made-up','Example',1,2,2,'Notes on verse two, made up.');
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }
}
