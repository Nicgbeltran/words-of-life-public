import SwiftData
import XCTest

/// Lane reshelving (docs/lanes/reshelving.md): eleven kinds, one each; a work moved to its own kind by
/// shared/library-kinds.json; one spelling of each author; a work that exists twice is one work with
/// editions; an author's works; Up next and In my vault as filters; and the copy a work opens counting
/// notes attached to it. Against LibraryTabTests' made-up reference files; none of it is any book's text.
@MainActor
final class CatalogKindsTests: XCTestCase {
    var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-catalogkinds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try LibraryTabTests.makeBooks(in: folder)
        try LibraryTabTests.makeLibrary(in: folder)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func catalog(_ kinds: String) -> [Catalog.Work] {
        let empty = folder.appending(path: "none")
        let shelf = ReadingShelf(classic: Books(folder: folder), vault: VaultData(folder: empty), library: OpenLibrary(folder: folder))
        return Catalog.build(shelf: shelf, library: OpenLibrary(folder: folder), facsimiles: Facsimiles(folder: empty),
                             traditions: LibraryTabTests.traditions, kinds: Catalog.Kinds.load(Data(kinds.utf8)))
    }

    func testElevenKindsAndAWorkMovedToItsOwn() throws {
        XCTAssertEqual(Catalog.Kind.allCases.map(\.name), ["Bibles", "Study Bibles", "Commentaries", "Reference", "Books",
                                                           "Lives and letters", "Sermons", "Devotionals", "Confessions", "Hymns", "Mine"])
        let works = catalog(#"{"kinds": {"book:other": "lives", "book:made-up": "nonsense"}}"#)
        func kind(_ id: String) -> Catalog.Kind? { works.first { $0.id == id }?.kind }
        XCTAssertEqual(kind("book:other"), .lives, "moved by the kinds file")
        XCTAssertEqual(kind("book:made-up"), .books, "an unknown kind name changes nothing")
        XCTAssertEqual(kind("source:easton-made-up"), .reference, "a dictionary is Reference")
        XCTAssertEqual(Catalog.kind(ofSource: "maps"), .reference)
        XCTAssertEqual(Catalog.kind(ofSource: "fathers"), .commentaries)
        XCTAssertEqual(Catalog.kind(ofSource: "hymns"), .hymns)
        XCTAssertEqual(Catalog.kind(ofSource: "calendar"), .devotionals)
        let ids = works.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "each work once")
    }

    func testOneSpellingOfEachAuthor() throws {
        let kinds = Catalog.Kinds.load(Data(#"{"names": {"Keller": "Timothy Keller"}, "authors": {"vault:Answers": "George Müller"}}"#.utf8))
        XCTAssertEqual(kinds.author(key: "vault:Prayer (Keller)", "Keller"), "Timothy Keller")
        XCTAssertEqual(kinds.author(key: "vault:Answers", "George Müller, comp. A.E.C. Brooks"), "George Müller", "the work's own first")
        XCTAssertEqual(kinds.author(key: "book:x", "John Owen"), "John Owen", "a full name stays")
        let works = catalog(#"{"names": {"Someone Else": "Someone Else Entirely"}}"#)
        XCTAssertEqual(works.first { $0.id == "book:other" }?.author, "Someone Else Entirely")
    }

    /// The bundled file (the test bundle's copy: the app's main bundle isn't this runner's): real
    /// kinds, full names, edition groups of two or more.
    func testTheBundledKindsFile() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "library-kinds", withExtension: "json"), "bundled with the tests")
        let kinds = Catalog.Kinds.load(try Data(contentsOf: url))
        XCTAssertEqual(kinds.kinds["book:muller-narrative"], .lives)
        XCTAssertEqual(kinds.kinds["vault:The Songs of Jesus (Keller)"], .devotionals)
        XCTAssertEqual(kinds.kinds["source:fathers"], .commentaries)
        XCTAssertEqual(kinds.names["Muller"], "George Müller")
        XCTAssertTrue(kinds.names.values.allSatisfy { $0.contains(" ") }, "every short name made a full one")
        XCTAssertTrue(kinds.editions.contains(["source:faiths-checkbook", "book:faiths-checkbook"]))
    }

    func testAWorkThatExistsTwiceIsOneWorkWithEditions() throws {
        let works = catalog(#"{"editions": [["source:bsb-made-up", "book:made-up"], ["source:missing", "book:other"]]}"#)
        XCTAssertNil(works.first { $0.id == "book:made-up" }, "the copy folded into its work")
        let bible = try XCTUnwrap(works.first { $0.id == "source:bsb-made-up" })
        XCTAssertEqual(bible.aliases, ["book:made-up"])
        XCTAssertEqual(bible.editions.map(\.id), ["source:bsb-made-up", "book:made-up"])
        XCTAssertEqual(bible.editions.map(\.name), ["Side by side", "Read as a book"])
        XCTAssertEqual(bible.editions.last?.opens, .reader(Reading.BookID(kind: .classic, id: "made-up")))
        XCTAssertNotNil(works.first { $0.id == "book:other" }, "a group whose work is missing folds nothing")
        // Notes on the folded copy count for the one work.
        var reading = Catalog.ReadingState()
        reading.withNotes = ["book:made-up"]
        XCTAssertTrue(reading.hasNotes(bible))
        XCTAssertEqual(reading.writtenIn(bible), "book:made-up", "the copy written in is the one it opens")
    }

    func testAuthorsAndTheirWorks() throws {
        XCTAssertEqual(Catalog.authors(in: "Timothy Keller and Kathy Keller"), ["Timothy Keller", "Kathy Keller"])
        XCTAssertEqual(Catalog.authors(in: "Timothy S. Lane & Paul David Tripp"), ["Timothy S. Lane", "Paul David Tripp"])
        XCTAssertEqual(Catalog.authors(in: "Ante-Nicene and Nicene and Post-Nicene Fathers"), ["Ante-Nicene and Nicene and Post-Nicene Fathers"])
        XCTAssertEqual(Catalog.authors(in: ""), [])
        let works = catalog("{}")
        var filter = Catalog.Filter()
        filter.author = "Someone Else"
        XCTAssertEqual(works.filter { Catalog.matches($0, filter, reading: .init()) }.map(\.id), ["book:other"])
        XCTAssertEqual(Catalog.summary(filter, tradition: nil, about: nil), "By Someone Else")
        XCTAssertTrue(Catalog.authorCounts(works).contains { $0.name == "An Author" && $0.count == 1 })
    }

    /// Works About It lists his own writing first (the author, 2026-11-05); an author's rows keep the kinds' order.
    func testWorksAboutItPutsMineFirst() {
        XCTAssertEqual(Catalog.kindOrder(mineFirst: true).first, .mine)
        XCTAssertEqual(Catalog.kindOrder(mineFirst: true).count, 11)
        XCTAssertEqual(Catalog.kindOrder(mineFirst: false).first, .bibles)
        XCTAssertEqual(Catalog.kindOrder(mineFirst: false).last, .mine)
        XCTAssertTrue(Catalog.sameAuthor("George Müller", "Muller"), "accents aside, as the edition map and the catalog must agree")
    }

    func testTitlesSplitAndSortWithoutTheArticle() {
        XCTAssertEqual(Catalog.splitTitle("Generous Justice: How God’s Grace Makes Us Just").main, "Generous Justice")
        XCTAssertEqual(Catalog.splitTitle("Generous Justice: How God’s Grace Makes Us Just").sub, "How God’s Grace Makes Us Just")
        XCTAssertNil(Catalog.splitTitle("Prayer").sub)
        XCTAssertNil(Catalog.splitTitle("Note: ").sub, "nothing after the colon: all title")
        XCTAssertEqual(Catalog.sortTitle("The Four Loves"), "Four Loves")
        XCTAssertEqual(Catalog.sortTitle("A Gospel Primer"), "Gospel Primer")
        XCTAssertEqual(Catalog.sortTitle("Theology"), "Theology")
    }

    func testUpNextAndInMyVaultAreFilters() throws {
        let classic = Catalog.Work(id: "book:mere", kind: .books, title: "Mere Christianity", author: "C. S. Lewis", when: "1952",
                                   tradition: nil, aliases: ["vault:Mere Christianity (Lewis)"], opens: .reader(.init(kind: .classic, id: "mere")))
        var vaultBook = classic
        vaultBook.id = "vault:Prayer (Keller)"; vaultBook.aliases = []; vaultBook.fromVault = true
        var mine = vaultBook
        mine.id = "mine:4"; mine.kind = .mine
        var reading = Catalog.ReadingState()
        reading.upNext = ["vault:Mere Christianity (Lewis)": .now]
        var filter = Catalog.Filter()
        filter.status = .upNext
        XCTAssertTrue(Catalog.matches(classic, filter, reading: reading), "on Up next under its vault copy's id")
        XCTAssertFalse(Catalog.matches(vaultBook, filter, reading: reading))
        filter.status = .inVault
        XCTAssertFalse(Catalog.matches(classic, filter, reading: reading), "a classic book with no vault copy flag")
        XCTAssertTrue(Catalog.matches(vaultBook, filter, reading: reading))
        XCTAssertFalse(Catalog.matches(mine, filter, reading: reading), "his own writing is Mine, not In my vault")
        XCTAssertEqual(Catalog.Status.upNext.name, "Up next")
        XCTAssertEqual(Catalog.Status.inVault.name, "In my vault")
    }
}

/// The copy a work opens counts notes attached to it, resolved: a detach beats a late copy of the attach.
@MainActor
final class CatalogAttachedNotesTests: SchemaWaveTestCase {
    func testAttachedNotesCountOnlyWhileAttached() throws {
        let note = try model.actions.newNote(firstPart(), body: "A Bible note shown on the vault's copy")
        var bookAnchor = try anchor(1)
        bookAnchor.resource = "vault:Mere Christianity (Lewis)"; bookAnchor.book = "Mere Christianity (Lewis)"
        let attached = try model.actions.attach(note, to: bookAnchor)
        func shown() -> Set<String> {
            AppModel.attachedResources(model.actions.fetch(NoteAttachment.self),
                                       liveNotes: Set(model.actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }).map(\.uid)))
        }
        XCTAssertEqual(shown(), ["vault:Mere Christianity (Lewis)"], "an attached note marks the copy written in")
        try model.actions.detach(attached)
        XCTAssertEqual(shown(), [], "a removed attachment doesn't")
        // A copy of the first attach arriving late from another device: the detach still wins.
        container.mainContext.insert(NoteAttachment(uid: "late-copy", noteUID: note.uid, anchor: bookAnchor, label: ""))
        try container.mainContext.save()
        XCTAssertEqual(shown(), [], "the resolved attachment, not the raw rows")
        // The Bible's own resource never counts.
        let other = try model.actions.newNote(firstPart(), body: "Another")
        _ = try model.actions.attach(other, to: try anchor(2))
        XCTAssertFalse(shown().contains("NASB95"))
    }
}
