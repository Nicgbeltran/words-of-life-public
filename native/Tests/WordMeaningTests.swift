import SQLite3
import XCTest

/// What a word means, for a reader with no Greek or Hebrew (lane word-study-learner): the meaning
/// the page leads with, the Translation Words article it picks (titles as the library has them),
/// the article's opening, the verses shown before Every use. Made-up verses and articles.
final class WordMeaningTests: XCTestCase {
    private func sense(_ glosses: [String], count: Int, here: Bool = false, definition: String = "= a made-up meaning") -> OpenLibrary.Sense {
        OpenLibrary.Sense(lemma: "λέξις", code: "", domains: [], definition: definition, glosses: glosses, comments: "", machine: false,
                          count: count, refs: [], here: here)
    }
    private func senses(_ s: [OpenLibrary.Sense]) -> OpenLibrary.Senses {
        OpenLibrary.Senses(strong: "G9999", language: "G", senses: s, attribution: "")
    }

    func testTheMeaningLedWith() {
        let loyal = sense(["loyalty", "faithfulness", "devotion"], count: 237, here: true)
        let favor = sense(["favor"], count: 2)
        XCTAssertEqual(WordMeaning.here(senses([loyal, favor])), .here([loyal]))
        XCTAssertEqual(WordMeaning.here(senses([loyal, favor])).label, "Means here")
        XCTAssertEqual(WordMeaning.here(senses([loyal, favor])).glosses, "loyalty, faithfulness, devotion")
        let only = sense(["to repent", "to change one’s way"], count: 34)
        XCTAssertEqual(WordMeaning.here(senses([only])), .only(only))
        let a = sense(["first"], count: 3), b = sense(["second"], count: 9), c = sense(["third"], count: 5)
        XCTAssertEqual(WordMeaning.here(senses([a, b, c])), .canMean([b, c]), "the most used two when none lists the verse")
        XCTAssertEqual(WordMeaning.here(senses([a, b, c])).label, "It can mean")
        XCTAssertEqual(WordMeaning.here(nil), .none)
        XCTAssertEqual(WordMeaning.definition(sense([], count: 1, definition: "= state of being made up")), "state of being made up")
    }

    /// The checked article shows only where its meaning applies (Codex rounds 1 and 2,
    /// 2026-10-19): the one meaning here is the one it was checked against, or with no verse the
    /// word's usual meaning.
    func testTheCheckedArticleOnlyWhereItsMeaningApplies() {
        var loyal = sense(["loyalty", "faithfulness", "devotion"], count: 237)
        loyal.ord = 0
        var shame = sense(["disgrace", "shameful act"], count: 2)
        shame.ord = 2
        let table = ["H2617": WordArticles.Entry(lemma: "λέξις", sense: 0, title: "Covenant faithfulness, covenant loyalty, covenant love", opening: "")]
        func article(_ here: Int?, verse: Bool = true, strong: String = "H2617") -> String? {
            var l = loyal, s = shame
            l.here = here == 0
            s.here = here == 2
            let all = senses([l, s])
            return WordMeaning.checkedArticle(strong, meaning: WordMeaning.here(all), senses: all, hasVerse: verse, table: table)?.title
        }
        XCTAssertEqual(article(0), "Covenant faithfulness, covenant loyalty, covenant love", "Psalm 136:1: the meaning it was checked against")
        XCTAssertNil(article(2), "Leviticus 20:17: “disgrace”, another meaning")
        XCTAssertNil(article(nil), "the dictionary doesn't say which meaning fits the verse")
        XCTAssertEqual(article(nil, verse: false), "Covenant faithfulness, covenant loyalty, covenant love", "no verse: the usual meaning")
        XCTAssertNil(article(0, strong: "H9999"), "a word with no checked article")
        // John 3:8: the word twice in one verse, with two meanings: no article.
        var wind = sense(["wind"], count: 5, here: true)
        wind.ord = 6
        var spirit = sense(["Spirit"], count: 228, here: true)
        spirit.ord = 0
        let both = senses([spirit, wind])
        XCTAssertNil(WordMeaning.checkedArticle("G4151", meaning: WordMeaning.here(both), senses: both, hasVerse: true,
                                                table: ["G4151": .init(lemma: "λέξις", sense: 0, title: "Holy Spirit", opening: "")]))
        // H4135 (Codex round 3): two words under one number, each with a meaning 0 (מול "circumcise",
        // מלל "wither"): Job 14:2's "wither" doesn't get the article on circumcision.
        var circumcise = sense(["to circumcise"], count: 30)
        circumcise.lemma = "מול"
        circumcise.ord = 0
        var wither = sense(["to wither"], count: 5, here: true)
        wither.lemma = "מלל"
        wither.ord = 0
        let two = senses([circumcise, wither])
        let circumcision = ["H4135": WordArticles.Entry(lemma: "מול", sense: 0, title: "Circumcise", opening: "")]
        XCTAssertNil(WordMeaning.checkedArticle("H4135", meaning: WordMeaning.here(two), senses: two, hasVerse: true, table: circumcision))
        circumcise.here = true
        wither.here = false
        let other = senses([circumcise, wither])
        XCTAssertEqual(WordMeaning.checkedArticle("H4135", meaning: WordMeaning.here(other), senses: other, hasVerse: true, table: circumcision)?.title,
                       "Circumcise")
    }

    /// The whole way, as the word study goes (Codex round 3's L3): a made-up library's meanings read
    /// at one verse and then another for the same word, and the right one of two articles sharing a
    /// title (Translation Words splits "Generation" by meaning).
    func testWhatItsGettingAtFromALibrary() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-meaning-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE senses(strong TEXT, language TEXT, lemma TEXT, ord INTEGER, code TEXT, domains TEXT, definition TEXT,
              glosses TEXT, comments TEXT, refs TEXT, machine INTEGER);
            CREATE TABLE articles(id INTEGER PRIMARY KEY, source TEXT, key TEXT, title TEXT, text TEXT, refs INTEGER);
            CREATE TABLE article_refs(article INTEGER, book TEXT, start INTEGER, finish INTEGER, main INTEGER DEFAULT 0);
            CREATE TABLE article_strongs(article INTEGER, strong TEXT);
            INSERT INTO senses VALUES('G9001','G','λέξα',0,'','[]','= made-up people alive together','["those of the same made-up time"]','',
              '[["Alpha", 1, 1], ["Alpha", 1, 2], ["Alpha", 1, 3]]',0),
              ('G9001','G','λέξα',1,'','[]','= a made-up span of years','["made-up span"]','','[["Alpha", 2, 1]]',0);
            INSERT INTO articles VALUES(1,'translation-words','g1','Gathering','Definition:\n\nThe term in this sense refers to a made-up span of time.\n',0),
              (2,'translation-words','g2','Gathering','Definition:\n\nThe term in this sense refers to made-up people alive together.\n• More made up.\n',0);
            INSERT INTO article_strongs VALUES(1,'G9001'),(2,'G9001');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let library = OpenLibrary(folder: folder)
        let table = ["G9001": WordArticles.Entry(lemma: "λέξα", sense: 0, title: "Gathering",
                                                 opening: "The term in this sense refers to made-up people")]
        let first = WordMeaning.gettingAt("G9001", at: .init(book: "Alpha", chapter: 1, verse: 2), library: library, table: table)
        XCTAssertEqual(first?.row.id, 2, "the article whose opening is the one checked, not the first with the title")
        XCTAssertEqual(first?.lead, "The term in this sense refers to made-up people alive together. More made up.")
        XCTAssertNil(WordMeaning.gettingAt("G9001", at: .init(book: "Alpha", chapter: 2, verse: 1), library: library, table: table),
                     "the same word where it has its other meaning")
        XCTAssertEqual(WordMeaning.gettingAt("G9001", at: nil, library: library, table: table)?.row.id, 2, "no verse: its usual meaning")
        XCTAssertNil(WordMeaning.gettingAt("G9001", at: .init(book: "Alpha", chapter: 1, verse: 2), library: library,
                                           table: ["G9001": .init(lemma: "λέξα", sense: 0, title: "Gathering", opening: "No article opens so")]))
        // Through the word study's cache, one word at A, then B, then A again (Codex round 5): each
        // place its own answer, never the first place's kept for the word.
        let cache = GettingAtCache(table: table)
        let a = ReferenceData.Place(book: "Alpha", chapter: 1, verse: 2), b = ReferenceData.Place(book: "Alpha", chapter: 2, verse: 1)
        XCTAssertEqual(cache.gettingAt("G9001", at: a, library: library)?.row.id, 2)
        XCTAssertNil(cache.gettingAt("G9001", at: b, library: library))
        XCTAssertEqual(cache.gettingAt("G9001", at: a, library: library)?.row.id, 2)
        // Read on a worker for the word study (lane speed-audit-15): the same answers, known only once read.
        let worker = GettingAtCache(table: table)
        XCTAssertNil(worker.known("G9001", at: a), "not read yet")
        await worker.read("G9001", at: a, library: library)
        await worker.read("G9001", at: b, library: library)
        XCTAssertEqual(worker.known("G9001", at: a)??.row.id, 2)
        XCTAssertNotNil(worker.known("G9001", at: b), "read, and no article here")
        XCTAssertNil(worker.known("G9001", at: b)!)
    }

    /// The table's words are numbered as the dictionary numbers them, and every article is one the
    /// checks read.
    func testTheCheckedTable() {
        XCTAssertGreaterThan(WordArticles.checked.count, 300)
        for (strong, entry) in WordArticles.checked {
            XCTAssertEqual(OpenLibrary.bareStrong(strong), strong)
            XCTAssertFalse(entry.title.isEmpty)
            XCTAssertGreaterThanOrEqual(entry.sense, 0)
            XCTAssertFalse(entry.lemma.isEmpty)
            XCTAssertGreaterThanOrEqual(entry.opening.count, 20, "\(strong): too short an opening to tell articles apart")
        }
        XCTAssertEqual(WordArticles.checked["G3340"]?.title, "Repent, repentance")
        XCTAssertNil(WordArticles.checked["H0430"], "elohim's usual meaning covers both God and gods: no article")
        // Codex round 3: meanings broader than their articles (breath vs spirit, long ago vs eternity,
        // difficult vs miracle, animal kinds vs clan) aren't in the table.
        for strong in ["H5397", "H5769", "H6381", "H4940"] { XCTAssertNil(WordArticles.checked[strong], strong) }
        // Codex round 4 and the third reading: articles narrower than the meaning (God's angels only,
        // loyalty between kin only, atonement for sin only, reporting only, God's priests only).
        for strong in ["G0032", "H2617", "H3722", "H5046", "G0518", "H3548", "H5030", "G3162", "G4678", "H5275", "H4159", "H4196", "H8659"] {
            XCTAssertNil(WordArticles.checked[strong], strong)
        }
        if let generation = WordArticles.checked["G1074"] {
            XCTAssertTrue(generation.opening.hasSuffix("refers to people who are"), generation.opening)  // alive at the same time, not a span of years
        }
    }

    func testTheArticlesOpening() {
        let text = """
        Definition:

        The word “brook” refers to a made-up stream in this test.
        • To “brook” literally means a little river.
        • Other ways to translate this term include “stream”.

        Translation Suggestions:
        • Translate it plainly.
        """
        let lead = WordMeaning.lead(text)
        XCTAssertEqual(lead.text, "The word “brook” refers to a made-up stream in this test. To “brook” literally means a little river.")
        XCTAssertTrue(lead.more)
        let short = WordMeaning.lead("Definition:\n\nA made-up word.\n")
        XCTAssertEqual(short.text, "A made-up word.")
        XCTAssertFalse(short.more)
    }

    func testTheVersesShownFirst() {
        func p(_ b: String, _ c: Int, _ v: Int) -> ReferenceData.Place { .init(book: b, chapter: c, verse: v) }
        let places = [p("Alpha", 1, 1), p("Alpha", 2, 3), p("Beta", 1, 2), p("Beta", 4, 4), p("Gamma", 1, 1),
                      p("Gamma", 2, 2), p("Delta", 1, 1), p("Delta", 1, 1), p("Epsilon", 9, 9), p("Zeta", 3, 3)]
        let here = p("Gamma", 2, 2)
        let chosen = WordMeaning.chosenUses(places, here: here, limit: 6).map(\.id)
        XCTAssertEqual(chosen, ["Alpha 1:1", "Beta 1:2", "Gamma 1:1", "Delta 1:1", "Epsilon 9:9", "Zeta 3:3"],
                       "this book's first, one from each other book, in the Bible's order, without the verse here or doubles")
        XCTAssertEqual(WordMeaning.chosenUses(Array(places.prefix(2)), here: nil).count, 2)
        let meaningHere: Set<String> = ["Beta 4:4", "Delta 1:1", "Zeta 3:3"]
        XCTAssertEqual(WordMeaning.chosenUses(places, here: here, preferring: meaningHere, limit: 3).map(\.id), ["Beta 4:4", "Delta 1:1", "Zeta 3:3"],
                       "the meaning here's verses, when there are enough of them")
        XCTAssertEqual(WordMeaning.chosenUses(places, here: here, preferring: meaningHere, limit: 6).count, 6, "too few: every verse")
    }

    func testTheUsedLine() {
        XCTAssertEqual(WordMeaning.usedLine(uses: 34, books: [("Matthew", 5), ("Mark", 2), ("Luke", 9), ("Acts", 5), ("2 Corinthians", 1), ("Revelation", 12)],
                                            testament: "New Testament"),
                       "34 times in 6 books, all in the New Testament; most in Revelation (12) and Luke (9).")
        XCTAssertEqual(WordMeaning.usedLine(uses: 1, books: [("Jude", 1)], testament: nil), "1 time in 1 book.")
    }

    func testCarefulLines() {
        XCTAssertTrue(WordMeaning.arguesFromParts("A word compounded of the preposition μετά, after"))
        XCTAssertTrue(WordMeaning.arguesFromParts("lit., “to perceive afterwards”"))
        XCTAssertFalse(WordMeaning.arguesFromParts("John did not call on the people to be sorry"))
        XCTAssertEqual(WordMeaning.Careful.parts.text(who: "Vincent"), "Vincent explains this word from its parts. A word’s parts help you remember it; its use, not its parts, tells what it means.")
        // Shown for Built from's parts with no source arguing from them (lane word-parts).
        XCTAssertEqual(WordMeaning.Careful.parts.text(), "A word’s parts help you remember it; its use, not its parts, tells what it means.")
        XCTAssertEqual(Set(WordMeaning.Careful.allCases.map(\.storageKey)).count, 3)
    }
}
