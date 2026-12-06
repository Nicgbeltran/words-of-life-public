import SQLite3
import SwiftData
import XCTest

/// The word each verse turns on, as a gloss (docs/redesign.md › The word a verse turns on;
/// OpenLibrary.keyWords, MarginGloss.keyWord, GlossLayout.fold): read from library.sqlite3's
/// `verse_words`, ranked after his own glosses and the cross references (since 2026-10-16) and
/// before a commentary's line, shown once when his own word is the same, off unless Reader options
/// asks for it, and nothing at all from a library built before the table.
final class KeyWordGlossTests: XCTestCase {
    private func word(_ verse: Int, strong: String = "G4267", original: String = "προέγνω", english: String = "foreknew",
                      gloss: String = "to know beforehand", byCommentators: Bool = true, agree: Int = 6) -> VerseKeyWord {
        VerseKeyWord(verse: verse, strong: strong, original: original, position: 3, english: english, gloss: gloss,
                     byCommentators: byCommentators, agree: agree)
    }

    private func gloss(_ verse: Int, _ kind: MarginGloss.Kind, _ title: String = "", target: String = "") -> MarginGloss {
        MarginGloss(verse: verse, kind: kind, title: title, lines: ["a line"], count: kind == .word ? 1 : 0, target: target)
    }

    /// Who is speaking in the margin (lane w1-frontdoor, S6): a chapter's first commentary gloss
    /// that shows as itself is titled with the work's full name; the rest keep the short name (the
    /// old title was "Henry" everywhere); every one's tip and VoiceOver say the full name and that
    /// it's a commentary, not his.
    func testAChaptersFirstCommentaryGlossNamesTheWorkInFull() {
        var library = LibraryGlosses()
        library.commentaryID = "matthew-henry"
        library.commentaryName = "Henry"
        library.commentaryFullName = "Matthew Henry's Commentary"
        library.comments = [3: GlossComment(last: 5, words: "A made-up line"), 9: GlossComment(last: 12, words: "Another made-up line"),
                            1: GlossComment(last: 2, words: "Beside his note")]
        let notes = [GlossNoteLine(verse: 1, count: 1, uid: "n1", line: "Mine")]
        let glosses = GlossReading.glosses(notes: notes, words: [], library: library, keyWords: false).filter { $0.kind == .commentary }
        let byVerse = Dictionary(uniqueKeysWithValues: glosses.map { ($0.verse, $0) })
        XCTAssertEqual(byVerse[1]?.title, "Henry", "folded under his own note on verse 1: not the one that shows first")
        XCTAssertEqual(byVerse[3]?.title, "Matthew Henry's Commentary", "the first shown says who in full")
        XCTAssertEqual(byVerse[9]?.title, "Henry")
        XCTAssertEqual(Set(glosses.map(\.why)), ["Matthew Henry's Commentary"])
        XCTAssertEqual(VerseGloss(main: byVerse[9]!).spoken, "Matthew Henry's Commentary, a commentary, not your writing, “Another made-up line”")
    }

    func testTheKeyWordGlossIsTheWordWithItsEnglishAndSaysWhy() {
        let foreknew = MarginGloss.keyWord(word(29))
        XCTAssertEqual(foreknew.kind, .keyWord)
        XCTAssertEqual(foreknew.title, "προέγνω")
        XCTAssertEqual(foreknew.lines, ["foreknew"], "the BSB's English here, under the word")
        XCTAssertEqual(foreknew.count, 0, "no ✎: it isn't one his notes picked")
        XCTAssertEqual(foreknew.rows, 1)
        XCTAssertEqual(foreknew.target, "G4267", "a click opens its word study")
        XCTAssertEqual(foreknew.position, 3)
        XCTAssertFalse(foreknew.hebrew)
        XCTAssertEqual(foreknew.why, "The word this verse turns on: 6 of 7 word-study commentaries discuss it. προέγνω, “to know beforehand”")
        XCTAssertEqual(foreknew.short, "προέγνω")

        let blood = MarginGloss.keyWord(word(11, strong: "H1818", original: "בַּדָּם", english: "", gloss: "blood", byCommentators: false, agree: 0))
        XCTAssertEqual(blood.lines, ["blood"], "no English of its own here: the lexicon's sense")
        XCTAssertTrue(blood.hebrew)
        XCTAssertTrue(blood.why.hasPrefix("The word this verse turns on: repeated in the verses around it"))
        XCTAssertEqual(GlossLayout.height(VerseGloss(main: blood)), GlossLayout.padding * 2 + GlossLayout.titleHeight + GlossLayout.rowHeight)
        let bare = MarginGloss.keyWord(word(3, english: "", gloss: ""))
        XCTAssertEqual(bare.rows, 0, "nothing to say under it: the word alone")
    }

    /// His notes and the words they or his highlights pick first, then the key word, then a
    /// commentary's line; one gloss a verse, the rest folded. (The cross references ranked before the
    /// key word until lane Cross refs in the column took them out of the margin.)
    func testTheKeyWordRanksAfterHisOwn() {
        let folded = GlossLayout.fold([gloss(28, .commentary, "Henry", target: "matthew-henry"),
                                       .keyWord(word(28, strong: "G4903", original: "συνεργεῖ")),
                                       gloss(28, .notes, "Your notes", target: "note-1"),
                                       gloss(29, .commentary, "Henry", target: "matthew-henry"),
                                       .keyWord(word(29)),
                                       .keyWord(word(30, strong: "G2564", original: "ἐκάλεσεν"))])
        XCTAssertEqual(folded.map(\.verse), [28, 29, 30])
        XCTAssertEqual(folded[0].main.kind, .notes)
        XCTAssertEqual(folded[0].folded.map(\.kind), [.keyWord, .commentary])
        XCTAssertEqual(folded[0].foldLine, "συνεργεῖ · 1 more")
        XCTAssertEqual(folded[1].main.kind, .keyWord, "before the commentary's line")
        XCTAssertEqual(folded[1].folded.map(\.kind), [.commentary])
        XCTAssertEqual(folded[2].main.title, "ἐκάλεσεν")
        XCTAssertTrue(folded[2].folded.isEmpty)
        // His own word (from his notes or highlights) still comes first when it's another word.
        let other = GlossLayout.fold([.keyWord(word(29)), gloss(29, .word, "προώρισεν", target: "G4309")])
        XCTAssertEqual(other[0].main.kind, .word)
        XCTAssertEqual(other[0].folded.map(\.kind), [.keyWord])
    }

    func testHisOwnWordShowsOnceWhenItIsTheKeyWord() {
        // His highlight's word and the verse's key word are both προέγνω (written two ways).
        let same = GlossLayout.fold([.keyWord(word(29, strong: "G04267")), gloss(29, .word, "προέγνω", target: "G4267")])
        XCTAssertEqual(same.count, 1)
        XCTAssertEqual(same[0].main.kind, .word, "his, with its ✎")
        XCTAssertTrue(same[0].folded.isEmpty, "the key word isn't shown twice")
        // Only within the verse: the same word his notes pick elsewhere leaves this verse's.
        let elsewhere = GlossLayout.fold([.keyWord(word(29)), gloss(30, .word, "προέγνω", target: "G4267")])
        XCTAssertEqual(elsewhere.map(\.main.kind), [.keyWord, .word])

        XCTAssertEqual(GlossLayout.strongKey("G04267"), "G4267")
        XCTAssertEqual(GlossLayout.strongKey("G4267H"), "G4267", "STEP's sense letter")
        XCTAssertEqual(GlossLayout.strongKey("h1818"), "H1818")
        XCTAssertNotEqual(GlossLayout.strongKey("G1818"), GlossLayout.strongKey("H1818"))
        XCTAssertEqual(GlossLayout.strongKey("crossrefs"), "CROSSREFS")
    }

    /// His Key word highlight (lane my-key-word, W2-09) is the verse's gloss in place of the library's
    /// key word, named "Your key word", and shows whether or not Reader options asks for key words.
    func testHisKeyWordReplacesTheVersesOwn() {
        let his = GlossWord(verse: 29, original: "προώρισεν", gloss: "predestined", strong: "G4309", position: 5, hebrew: false,
                            notes: 0, key: true)
        let library = LibraryGlosses(keyWords: [29: word(29), 30: word(30, strong: "G2564", original: "ἐκάλεσεν")])
        for keyWords in [true, false] {
            let folded = GlossLayout.fold(GlossReading.glosses(notes: [], words: [his], library: library, keyWords: keyWords))
            let v29 = folded.first { $0.verse == 29 }
            XCTAssertEqual(v29?.main.title, "προώρισεν")
            XCTAssertEqual(v29?.main.chosen, true)
            XCTAssertEqual(v29?.main.why, "Your key word")
            XCTAssertEqual(v29?.folded.filter { $0.kind == .keyWord }.count, 0, "the library's key word gives way to his")
            XCTAssertEqual(folded.contains { $0.verse == 30 }, keyWords, "another verse keeps the library's, when asked for")
            XCTAssertEqual(v29?.spoken, "Your key word, προώρισεν, predestined")
        }
        // A plain highlight's word is no choice: the library's key word still folds in after it.
        var plain = his
        plain.key = false
        let folded = GlossLayout.fold(GlossReading.glosses(notes: [], words: [plain], library: library, keyWords: true))
        XCTAssertEqual(folded.first?.main.chosen, false)
        XCTAssertEqual(folded.first?.folded.map(\.kind), [.keyWord])
    }

    func testTheKeyWordIsFoundWhereTheWordStudyNumbersTheWords() {
        func studyWord(_ verse: Int, _ position: Int, _ strong: String) -> ReferenceData.Word {
            ReferenceData.Word(verse: verse, position: position, language: "G", original: "", translit: "", gloss: "", strong: strong,
                               grammar: "", lemma: "", lexicalGloss: "")
        }
        let k = word(29)  // the BSB's place: 3
        XCTAssertEqual(GlossLayout.wordPosition(k, among: [studyWord(29, 1, "G3754H"), studyWord(29, 4, "G4267"), studyWord(29, 9, "G4267")]), 4,
                       "the same word nearest the BSB's place")
        XCTAssertEqual(GlossLayout.wordPosition(k, among: [studyWord(29, 1, "G3754")]), 3, "not found: the BSB's place")
        XCTAssertEqual(GlossLayout.wordPosition(k, among: [studyWord(30, 7, "G4267")]), 3, "another verse's doesn't count")
    }

    /// A library built before `verse_words` (or none on this device) gives no key words, and the
    /// table's rows are read as written.
    func testAnOlderLibraryShowsNoKeyWords() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-keywords-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(OpenLibrary(folder: folder).keyWords(book: "Romans", chapter: 8), [:], "no library at all")

        func make(_ sql: String) throws {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        }
        try make("CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);")
        XCTAssertEqual(OpenLibrary(folder: folder).keyWords(book: "Romans", chapter: 8), [:], "an older library")

        // The table as server/verse_words.py makes it (made-up rows).
        try make("""
            CREATE TABLE verse_words(book TEXT, chapter INTEGER, verse INTEGER, strong TEXT, original TEXT,
              position INTEGER, english TEXT, gloss TEXT, why TEXT, agree INTEGER, score REAL, PRIMARY KEY(book, chapter, verse));
            INSERT INTO verse_words VALUES('Romans',8,29,'G4267','προέγνω',3,'God foreknew','to know beforehand','commentators',6,52.4),
              ('Romans',8,12,'G4561','σαρκὶ',8,NULL,'natural','keyword',0,27.5),('Romans',9,1,'G0225','ἀλήθειαν',2,'truth','truth','commentators',4,20);
            """)
        let words = OpenLibrary(folder: folder).keyWords(book: "Romans", chapter: 8)
        XCTAssertEqual(words.keys.sorted(), [12, 29])
        XCTAssertEqual(words[29], VerseKeyWord(verse: 29, strong: "G4267", original: "προέγνω", position: 3, english: "God foreknew",
                                               gloss: "to know beforehand", byCommentators: true, agree: 6))
        XCTAssertEqual(words[12]?.english, "", "the BSB renders it with another word")
        XCTAssertEqual(words[12]?.byCommentators, false)
        XCTAssertEqual(MarginGloss.keyWord(try XCTUnwrap(words[12])).lines, ["natural"])
    }

    /// A commentary's gloss opens the Commentary tab on its own commentary, the same as choosing it
    /// there (lane old-findings, R2): a "Henry" gloss opened the tab on whichever commentary was
    /// chosen last, Tyndale at first.
    @MainActor
    func testACommentaryGlossOpensTheCommentaryTabOnItsOwnCommentary() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-gloss-\(UUID().uuidString)")!,
                             keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        // The windows' own settings (AppModel.viewDefaults), put back as they were.
        let keys = ["nativeStudyTab", "nativeCommentary"]
        let before = keys.map { AppModel.viewDefaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, before) { AppModel.viewDefaults.set(value, forKey: key) } }
        AppModel.viewDefaults.set("tyndale", forKey: "nativeCommentary")
        AppModel.viewDefaults.set("everything", forKey: "nativeStudyTab")

        model.openGloss(gloss(4, .commentary, "Henry", target: "matthew-henry"), toNotes: false)
        XCTAssertEqual(model.selection?.start, 4, "its verse is selected")
        XCTAssertEqual(AppModel.viewDefaults.string(forKey: "nativeStudyTab"), "commentary")
        XCTAssertEqual(AppModel.viewDefaults.string(forKey: "nativeCommentary"), "matthew-henry", "Henry's gloss opens Henry")
        XCTAssertEqual(model.notesJump, "study-library")

        // A gloss that names no commentary leaves the one chosen.
        AppModel.viewDefaults.set("tyndale", forKey: "nativeCommentary")
        model.openGloss(gloss(2, .commentary, "Henry"), toNotes: false)
        XCTAssertEqual(AppModel.viewDefaults.string(forKey: "nativeCommentary"), "tyndale")
        XCTAssertEqual(model.notesJump, "study-library")
    }
}
