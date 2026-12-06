import SQLite3
import SwiftData
import XCTest

/// Lane printed-verse: the older commentaries print the verse again before each note, and a note is
/// shown from the writer's first words (Model/PrintedVerse.swift). The notes here are the works'
/// own, all public domain (the Geneva Bible's notes of 1599, Calvin's Commentaries, Trapp, Matthew
/// Henry, Hodge, Leighton), cut short, and the verses are the King James Version's as the library
/// has them; a note marked made-up is in a work's form with words of the test's own.
final class PrintedVerseTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-printed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        KeptReaders.dropAll()
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: The notes and their verses

    static let john3: [Int: String] = [
        16: "¶ For God so loved the world, that he gave his only begotten Son, that whosoever believeth in him should not perish, but have everlasting life.",
        17: "For God sent not his Son into the world to condemn the world; but that the world through him might be saved.",
        18: "¶ He that believeth on him is not condemned: but he that believeth not is condemned already, because he hath not believed in the name of the only begotten Son of God.",
    ]
    static let geneva16 = "{5} For God so loved the world, that he gave his only begotten Son, that whosoever believeth {o} in him should not perish, but have everlasting life. (5) Nothing else but the free love of the Father is the beginning of our salvation, and Christ is he in whom our righteousness and salvation dwells: and faith is the instrument or means by which we apprehend it, and everlasting life is that which is set before us to apprehend. (o) It is not the same to believe in a thing, and to believe about a thing, for we may not believe in anything except in God alone, but we may believe about anything whatever, says Nazianzene in his Oration of the Spirit."
    static let geneva17 = "{6} For God sent not his Son into the world {p} to condemn the world; but that the {q} world through him might be saved. (6) Christ does not condemn, but rather despising Christ condemns. (p) That is, to be the cause of the condemning of the world, for indeed sins are the cause of death; however, Christ will still judge the living and the dead. (q) Not only the people of the Jews, but whoever will believe in him."

    static let romans5: [Int: String] = [
        18: "Therefore as by the offence of one judgment came upon all men to condemnation; even so by the righteousness of one the free gift came upon all men unto justification of life.",
        19: "For as by one man’s disobedience many were made sinners, so by the obedience of one shall many be made righteous.",
    ]
    static let calvin = """
        Romans 5:18

        18. Therefore as by the offence of one judgment came upon all men to condemnation; even so by the righteousness of one the free gift came upon all men unto justification of life.

        18. Itaque quemadmodum, per unius delictum, in omnes homines in condemnationem; sic et per unius justificationem, in omnes homines in justificationem vit?.

        18. Therefore, etc. This is a defective sentence; it will be complete if the words condemnation and justification be read in the nominative case; as doubtless you must do in order to complete the sense.
        """

    static let isaiah26: [Int: String] = [
        5: "¶ For he bringeth down them that dwell on high; the lofty city, he layeth it low; he layeth it low, even to the ground; he bringeth it even to the dust.",
        6: "The foot shall tread it down, even the feet of the poor, and the steps of the needy.",
    ]
    static let trapp = """
        Isaiah 26:5 For he bringeth down them that dwell on high; the lofty city, he layeth it low; he layeth it low, [even] to the ground; he bringeth it [even] to the dust.Ver. 5. For he bringeth down those that dwell on high.] Even all adverse power, and every high thing that exalteth itself against the knowledge of God.

        The lofty city he layeth it low.] This Museulus understands of Babylon, that towering city; as also of Rome, that spiritual Babylon.
        """

    static let psalm117: [Int: String] = [
        1: "O praise the LORD, all ye nations: praise him, all ye people.",
        2: "For his merciful kindness is great toward us: and the truth of the LORD endureth for ever. Praise ye the LORD.",
    ]
    static let henry = """
        All Nations Admonished to Praise God.

        1 O praise the Lord , all ye nations: praise him, all ye people. 2 For his merciful kindness is great toward us: and the truth of the Lord endureth for ever. Praise ye the Lord .

        There is a great deal of gospel in this psalm. The apostle has furnished us with a key to it (Rom. xv. 11), where he quotes it as a proof that the gospel was to be preached to, and would be entertained by, the Gentile nations.
        """

    static let romans6: [Int: String] = [
        7: "For he that is dead is freed from sin.",
        8: "Now if we be dead with Christ, we believe that we shall also live with him:",
    ]
    static let hodge = "For he that is dead is free from sin. The Greek here is, ὁ γὰρ ἀποθανών δεδεχαίωται ἀπὸ τῆς ἁμαρτίας, for he who has died is justified from sin. The particle γάρ, for, shows that this verse is a confirmation of what precedes."

    static let peter5: [Int: String] = [
        13: "The church that is at Babylon, elected together with you, saluteth you; and so doth Marcus my son.",
        14: "Greet ye one another with a kiss of charity. Peace be with you all that are in Christ Jesus. Amen.",
    ]
    static let leviticus26: [Int: String] = [
        17: "And I will set my face against you, and ye shall be slain before your enemies: they that hate you shall reign over you; and ye shall flee when none pursueth you.",
        18: "And if ye will not yet for all this hearken unto me, then I will punish you seven times more for your sins.",
    ]

    func words(_ verses: [Int: String]) -> PrintedVerse.ChapterWords { PrintedVerse.ChapterWords(texts: [verses]) }

    // MARK: The three forms

    func testGenevasNotesStandBesideTheWordsTheirKeysMark() throws {
        let parts = try XCTUnwrap(PrintedVerse.parts(Self.geneva16, source: "geneva-notes", verse: 16, last: 16, words: words(Self.john3)))
        XCTAssertEqual(parts.printed, "{5} For God so loved the world, that he gave his only begotten Son, that whosoever believeth {o} in him should not perish, but have everlasting life.")
        XCTAssertTrue(parts.note.hasPrefix("(5) Nothing else but the free love of the Father"), parts.note)
        XCTAssertTrue(parts.note.hasSuffix("says Nazianzene in his Oration of the Spirit."))
        XCTAssertEqual(parts.keyed.map(\.key), ["5", "o"])
        XCTAssertEqual(parts.keyed.map(\.words), ["For God so loved the world…", "in him should not…"])
        XCTAssertTrue(parts.keyed[0].note.hasPrefix("Nothing else but the free love"))
        XCTAssertTrue(parts.keyed[0].note.hasSuffix("set before us to apprehend."))
        XCTAssertTrue(parts.keyed[1].note.hasPrefix("It is not the same to believe in a thing"))
        XCTAssertEqual(parts.opening, parts.keyed[0].note, "a line's opening words are the first note's, without its key")
        // Nothing of the source is changed: the parts are pieces of its own text.
        XCTAssertEqual(parts.printed + " " + parts.note, Self.geneva16)

        let next = try XCTUnwrap(PrintedVerse.parts(Self.geneva17, source: "geneva-notes", verse: 17, last: 17, words: words(Self.john3)))
        XCTAssertEqual(next.keyed.map(\.key), ["6", "p", "q"])
        XCTAssertEqual(next.keyed.map(\.words), ["For God sent not his Son…", "to condemn the world", "world through him might…"])
        XCTAssertEqual(next.keyed[2].note, "Not only the people of the Jews, but whoever will believe in him.")
    }

    func testGenevasShortestNoteStillFolds() throws {
        // Two words of note after the verse ("Read Le"): the verse isn't taken for the whole.
        let note = "And I will set {g} my face against you, and ye shall be slain before your enemies: they that hate you shall reign over you; and ye shall flee when none pursueth you. (g) Read Le 17:10."
        let parts = try XCTUnwrap(PrintedVerse.parts(note, source: "geneva-notes", verse: 17, last: 17, words: words(Self.leviticus26)))
        XCTAssertEqual(parts.note, "(g) Read Le 17:10.")
        XCTAssertEqual(parts.keyed, [PrintedVerse.Keyed(key: "g", words: "my face against you", note: "Read Le 17:10.")])
    }

    func testKeysThatDoNotPairFoldPlainly() throws {
        // Made-up, in Geneva's form: a key in the verse with no note under it.
        let note = "{5} For God so loved the world, that he gave his only begotten Son, that whosoever believeth {o} in him should not perish, but have everlasting life. (5) Only the first key has its note."
        let parts = try XCTUnwrap(PrintedVerse.parts(note, source: "geneva-notes", verse: 16, last: 16, words: words(Self.john3)))
        XCTAssertEqual(parts.keyed, [])
        XCTAssertEqual(parts.note, "(5) Only the first key has its note.")
    }

    func testCalvinsVerseItsLatinAndItsPlaceFoldTogether() throws {
        let parts = try XCTUnwrap(PrintedVerse.parts(Self.calvin, source: "john-calvin", verse: 18, last: 18, words: words(Self.romans5)))
        XCTAssertTrue(parts.printed.hasPrefix("Romans 5:18\n\n18. Therefore as by the offence of one"), parts.printed)
        XCTAssertTrue(parts.printed.hasSuffix("in omnes homines in justificationem vit?."), "the Latin is the verse again")
        XCTAssertTrue(parts.note.hasPrefix("18. Therefore, etc. This is a defective sentence"), parts.note)
        XCTAssertEqual(parts.keyed, [])
    }

    func testTrappsVerseRunIntoHisNoteEndsWhereTheVerseDoes() throws {
        let parts = try XCTUnwrap(PrintedVerse.parts(Self.trapp, source: "trapp", verse: 5, last: 5, words: words(Self.isaiah26)))
        XCTAssertEqual(parts.printed, "Isaiah 26:5 For he bringeth down them that dwell on high; the lofty city, he layeth it low; he layeth it low, [even] to the ground; he bringeth it [even] to the dust.")
        // His lemma (the verse's first words again, after "Ver. 5.") is his note, not the verse.
        XCTAssertTrue(parts.note.hasPrefix("Ver. 5. For he bringeth down those that dwell on high.] Even all adverse power"), parts.note)
        XCTAssertTrue(parts.note.hasSuffix("that spiritual Babylon."))
    }

    func testMatthewHenrysTitleStaysOverHisNote() throws {
        let parts = try XCTUnwrap(PrintedVerse.parts(Self.henry, source: "matthew-henry", verse: 1, last: 2, words: words(Self.psalm117)))
        XCTAssertTrue(parts.printed.hasPrefix("1 O praise the Lord , all ye nations"))
        XCTAssertTrue(parts.printed.hasSuffix("Praise ye the Lord ."))
        XCTAssertTrue(parts.note.hasPrefix("All Nations Admonished to Praise God.\n\nThere is a great deal of gospel in this psalm."), parts.note)
    }

    func testAVerseBeforeItsNoteInOneParagraphFolds() throws {
        // Hodge: "free" where the King James has "freed"; the verse is still the verse.
        let parts = try XCTUnwrap(PrintedVerse.parts(Self.hodge, source: "hodge", verse: 7, last: 7, words: words(Self.romans6)))
        XCTAssertEqual(parts.printed, "For he that is dead is free from sin.")
        XCTAssertTrue(parts.note.hasPrefix("The Greek here is, ὁ γὰρ"), parts.note)
    }

    func testTheVersesGoOnPastTheOneTheNoteIsFiledUnder() throws {
        // Made-up, in Calvin's form: filed under verse 1, printing verses 1 and 2 a paragraph each.
        let note = """
            1. O praise the Lord, all ye nations: praise him, all ye people.

            2. For his merciful kindness is great toward us: and the truth of the Lord endureth for ever. Praise ye the Lord.

            The psalm is short, and its matter great.
            """
        let parts = try XCTUnwrap(PrintedVerse.parts(note, source: "john-calvin", verse: 1, last: 1, words: words(Self.psalm117)))
        XCTAssertTrue(parts.printed.hasSuffix("Praise ye the Lord."))
        XCTAssertEqual(parts.note, "The psalm is short, and its matter great.")
    }

    func testAScansMisreadLettersStillReadAsTheVerse() throws {
        // Made-up note under Leighton's verse line, with a scan's "tliat" and "saluteih".
        let note = """
            Ver. 13. — The church tliat is at Babylon, elected together with you, saluteih you; and so doth Marcus my son.

            The apostle closes with salutations.
            """
        let parts = try XCTUnwrap(PrintedVerse.parts(note, source: "leighton-1-peter", verse: 13, last: 13, words: words(Self.peter5)))
        XCTAssertEqual(parts.note, "The apostle closes with salutations.")
    }

    // MARK: What must not fold

    func testALemmaIsNotAReprintedVerse() {
        // Calvin on Genesis 1:31: a few of the verse's words, then his own.
        let genesis: [Int: String] = [31: "And God saw every thing that he had made, and, behold, it was very good. And the evening and the morning were the sixth day."]
        let note = "And God saw everything Once more, at the conclusion of the creation, Moses declares that God approved of everything which he had made."
        XCTAssertNil(PrintedVerse.parts(note, source: "john-calvin", verse: 31, last: 31, words: words(genesis)))
    }

    func testAShortVerseIsNeverTakenForAReprint() {
        // Made-up, in Trapp's form: "Jesus wept." may be a lemma as well as a verse.
        let john: [Int: String] = [35: "Jesus wept.", 36: "Then said the Jews, Behold how he loved him!"]
        let note = "John 11:35 Jesus wept.Ver. 35. Jesus wept] He wept with those that weep."
        XCTAssertNil(PrintedVerse.parts(note, source: "trapp", verse: 35, last: 35, words: words(john)))
    }

    func testAWorkThatIsNotNamedIsLeftAlone() {
        XCTAssertNil(PrintedVerse.parts(Self.geneva16, source: "gill", verse: 16, last: 16, words: words(Self.john3)))
        XCTAssertNil(PrintedVerse.parts(Self.trapp, source: "barnes", verse: 5, last: 5, words: words(Self.isaiah26)))
        XCTAssertFalse(PrintedVerse.works.contains("fourfold-gospel"), "it weaves the verse through its comments")
        XCTAssertFalse(PrintedVerse.works.contains("kretzmann"))
    }

    func testANoteThatIsOnlyTheVerseStaysAsItIs() {
        // Leighton on 1 Peter 5:13, whole: folding it would leave nothing.
        let note = "Ver. 13. — The church that is at Babylon, elected together with you, saluteth you; and so doth Marcus my son."
        XCTAssertNil(PrintedVerse.parts(note, source: "leighton-1-peter", verse: 13, last: 13, words: words(Self.peter5)))
    }

    func testAVerseThatRunsStraightOnIntoTheWritersWordsStays() {
        // Made-up: the verse's words open a sentence of the writer's own, with no stop between.
        let note = "For God sent not his Son into the world to condemn the world but that the world through him might be saved which the apostle elsewhere calls the kindness of God, and we shall see why."
        XCTAssertNil(PrintedVerse.parts(note, source: "trapp", verse: 17, last: 17, words: words(Self.john3)))
    }

    func testWithoutTheOldTranslationsNothingFolds() {
        XCTAssertNil(PrintedVerse.parts(Self.geneva16, source: "geneva-notes", verse: 16, last: 16, words: PrintedVerse.ChapterWords()))
        XCTAssertEqual(PrintedVerse.opening(Self.geneva16, source: "geneva-notes", verse: 16, last: 16, words: PrintedVerse.ChapterWords()), Self.geneva16)
    }

    // MARK: What the branch review found (2026-12-05)

    /// Made-up words, one of a kind each, so a passage of any length can be printed without a
    /// verse of Scripture in the test.
    static func madeUp(_ verse: Int, words count: Int) -> String {
        let letters = Array("bdfglmnprst")
        return (0..<count).map { i in
            var n = verse * 40 + i, word = "z"
            repeat { word.append(letters[n % letters.count]); word.append("a"); n /= letters.count } while n > 0
            return word
        }.joined(separator: " ") + "."
    }

    func testAPassageLongerThanTheWordsKeptForItStaysWhole() {
        // Matthew Henry's form with forty-five verses in one block: the rule keeps a verse and
        // the forty after it, and folded verses 1–41 so that the note opened "42 …".
        let verses = Dictionary(uniqueKeysWithValues: (1...45).map { ($0, Self.madeUp($0, words: 15)) })
        let block = (1...45).map { "\($0) \(verses[$0] ?? "")" }.joined(separator: " ")
        let text = "The Offerings of the Princes.\n\n\(block)\n\nWe have here an account of what each of them brought, which is told at length that none be forgotten."
        XCTAssertNil(PrintedVerse.parts(text, source: "matthew-henry", verse: 1, last: 45, words: words(verses)))
        // Forty-one verses, a passage the kept words hold whole, still fold.
        let shorter = Dictionary(uniqueKeysWithValues: (1...41).map { ($0, Self.madeUp($0, words: 15)) })
        let whole = (1...41).map { "\($0) \(shorter[$0] ?? "")" }.joined(separator: " ")
        let folded = PrintedVerse.parts("The Offerings of the Princes.\n\n\(whole)\n\nWe have here an account of what each of them brought.",
                                        source: "matthew-henry", verse: 1, last: 41, words: words(shorter))
        XCTAssertEqual(folded?.note, "The Offerings of the Princes.\n\nWe have here an account of what each of them brought.")
    }

    func testEveryWordOfANoteIsInOneOfItsParts() throws {
        // The worst this rule could do is drop a writer's words: the reprinted verse and the note
        // between them hold every word of the source, whichever form the note is in.
        let notes: [(String, String, Int, Int, [Int: String])] = [
            (Self.geneva16, "geneva-notes", 16, 16, Self.john3), (Self.geneva17, "geneva-notes", 17, 17, Self.john3),
            (Self.calvin, "john-calvin", 18, 18, Self.romans5), (Self.trapp, "trapp", 5, 5, Self.isaiah26),
            (Self.henry, "matthew-henry", 1, 2, Self.psalm117), (Self.hodge, "hodge", 7, 7, Self.romans6),
        ]
        for (text, source, verse, last, verses) in notes {
            let parts = try XCTUnwrap(PrintedVerse.parts(text, source: source, verse: verse, last: last, words: words(verses)), source)
            XCTAssertEqual((CommentaryText.words(parts.printed) + CommentaryText.words(parts.note)).sorted(), CommentaryText.words(text).sorted(), source)
            if !parts.keyed.isEmpty {
                XCTAssertEqual(parts.keyed.flatMap { CommentaryText.words($0.key) + CommentaryText.words($0.note) }, CommentaryText.words(parts.note), source)
            }
        }
    }

    func testAKeysWordsDoNotEndOnASmallWord() {
        // Geneva on John 3:3: "{d} see the {e} kingdom of God" marked "see the".
        XCTAssertEqual(PrintedVerse.marked("see the ", most: 4, more: true), "see")
        XCTAssertEqual(PrintedVerse.marked("kingdom of God.", most: 4, more: false), "kingdom of God")
        XCTAssertEqual(PrintedVerse.marked("the", most: 4, more: true), "the", "a key's only word stays")
    }

    func testOnlyAParagraphThatOpensWithTheVersesWordsIsAligned() {
        let verse = CommentaryText.words(Self.john3[16] ?? "")
        XCTAssertTrue(PrintedVerse.opens(CommentaryText.words("John 3:16 For God so loved the world"), with: verse))
        XCTAssertFalse(PrintedVerse.opens(CommentaryText.words("The apostle here begins to show what love the Father has, for God so loved"), with: verse),
                       "the verse's words past the first eight open nothing")
        XCTAssertFalse(PrintedVerse.opens(["god"], with: verse))
    }

    // MARK: The places that show a note

    func make(_ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "''") + "'" }

    /// Geneva's notes on John 3:16–17 with the King James verses, as server/library.py lays them out.
    func makeLibrary() throws -> OpenLibrary {
        try make("""
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE comments(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, last INTEGER, text TEXT);
            CREATE TABLE chapter_intros(source TEXT, book TEXT, chapter INTEGER, text TEXT);
            CREATE TABLE intros(source TEXT, book TEXT, text TEXT);
            CREATE TABLE bible(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT);
            INSERT INTO sources VALUES('geneva-notes','commentary','Geneva Bible notes (1599)','Geneva','Public domain',2,0),
              ('KJV','translation','King James Version','KJV','Public domain',3,0);
            INSERT INTO comments VALUES('geneva-notes','John',3,16,16,\(quoted(Self.geneva16))),('geneva-notes','John',3,17,17,\(quoted(Self.geneva17)));
            INSERT INTO bible VALUES \(Self.john3.sorted { $0.key < $1.key }.map { "('KJV','John',3,\($0.key),\(quoted($0.value)))" }.joined(separator: ","));
            """)
        return OpenLibrary(folder: folder)
    }

    func testTheChaptersOldTranslationsAreReadOnce() throws {
        let library = try makeLibrary()
        let words = library.printedVerseWords(book: "John", chapter: 3)
        XCTAssertEqual(words.translations.count, PrintedVerse.translations.count)
        XCTAssertEqual(words.translations[0][17]?.prefix(4), ["for", "god", "sent", "not"])
        XCTAssertTrue(words.translations[1].isEmpty, "a translation the library lacks is empty, not missing")
        _ = library.printedVerseWords(book: "John", chapter: 3)
        XCTAssertEqual(library.memo.readCount("printedVerseWords"), 1)
        XCTAssertTrue(OpenLibrary(folder: folder.appending(path: "none")).printedVerseWords(book: "John", chapter: 3).isEmpty)
    }

    /// The margin's commentary gloss (GlossReading). Failed on the old code: the gloss was the verse
    /// itself, "{5} For God so loved the world, that he gave his only begotten Son, that…".
    func testTheMarginsGlossIsWhatTheNoteSaysNotTheVerseAgain() throws {
        let library = try makeLibrary()
        let read = GlossReading.library(reference: ReferenceData(folder: folder.appending(path: "none")), library: library,
                                        book: "John", chapter: 3, verses: 36, commentaries: ["geneva-notes"])
        XCTAssertEqual(read.commentaryID, "geneva-notes")
        let gloss = try XCTUnwrap(read.comments[16]?.words)
        XCTAssertTrue(gloss.hasPrefix("Nothing else but the free love of the Father"), gloss)
        XCTAssertFalse(gloss.contains("For God so loved"))
        XCTAssertTrue(try XCTUnwrap(read.comments[17]?.words).hasPrefix("Christ does not condemn"))
    }

    /// Every source on this verse's opening words and At a glance's line (EveryWork.take of what
    /// PrintedVerseMemo gives). Failed on the old code: the take of the note as it is opens with
    /// the verse, which is asserted here beside it.
    @MainActor func testEverySourcesOpeningWordsAreWhatTheWorkSays() throws {
        let library = try makeLibrary()
        let memo = PrintedVerseMemo()
        let said = memo.opening(source: "geneva-notes", book: "John", chapter: 3, verse: 16, last: 16, text: Self.geneva16, library: library)
        XCTAssertTrue(EveryWork.take(said, verse: 16, chapter: 3, from: 16).hasPrefix("Nothing else but the free love of the Father"))
        XCTAssertTrue(EveryWork.take(Self.geneva16, verse: 16, chapter: 3, from: 16).hasPrefix("{5} For God so loved the world"), "as it was")
        // The same note asked for again is not taken apart again; a work that never reprints costs nothing.
        for _ in 0..<3 {
            _ = memo.note(source: "geneva-notes", book: "John", chapter: 3, verse: 16, last: 16, text: Self.geneva16, library: library)
        }
        XCTAssertEqual(memo.builds, 1)
        XCTAssertNil(memo.parts(source: "barnes", book: "John", chapter: 3, verse: 16, last: 16, text: Self.geneva16, library: library))
        XCTAssertEqual(memo.builds, 1)
        XCTAssertEqual(library.memo.readCount("printedVerseWords"), 1)
        XCTAssertEqual(memo.note(source: "geneva-notes", book: "John", chapter: 3, verse: 16, last: 16, text: Self.geneva16, library: library),
                       String(Self.geneva16.drop { $0 != "(" }), "the note as it is quoted: from its first key")
    }

    /// The note as the commentary tab, Verse by Verse and the Library's panel draw it
    /// (CommentTextMemo). Failed on the old code: the words opened with the verse.
    @MainActor func testTheTabsNoteOpensWithTheKeyAndTheWordsItMarks() throws {
        let library = try makeLibrary()
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let scripture = try Library.inMemory()
        try scripture.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let empty = folder.appending(path: "none")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "wol-printed-\(UUID().uuidString)"))
        let model = AppModel(library: scripture, context: container.mainContext, defaults: defaults,
                             keepsArchive: false, vault: VaultData(folder: empty), openLibrary: library,
                             sermons: Sermons(folder: empty), classicBooks: Books(folder: empty))
        let text = CommentTextMemo().text(source: "geneva-notes", book: "John", chapter: 3, verse: 17, last: 17, text: Self.geneva17,
                                          greek: [], model: model)
        let plain = String(text.characters)
        XCTAssertTrue(plain.hasPrefix("6  For God sent not his Son…  Christ does not condemn, but rather despising Christ condemns."), plain)
        XCTAssertEqual(plain.components(separatedBy: "\n\n").count, 3, "a paragraph a note")
        XCTAssertTrue(plain.contains("p  to condemn the world  That is, to be the cause"), plain)
        XCTAssertFalse(plain.contains("{6}"), "the verse with its keys is behind As printed")
        let bold = text.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(text[$0.range].characters) }
        XCTAssertEqual(bold, ["For God sent not his Son…", "to condemn the world", "world through him might…"])
    }
}
