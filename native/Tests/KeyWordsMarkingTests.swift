import SQLite3
import SwiftData
import XCTest

/// A made-up book and its made-up Greek links (no NASB95 text in Git), for lane w1-inductive's tests.
enum KeyWordFixture {
    static let book = "Exemplar"
    /// Verse texts by chapter. "Wind" is G9001; 2:1's "wind" is another Greek word (G9002); 2:3's
    /// links were made for another text (a repair since), so it falls back to the English word; 3:1
    /// has no links at all.
    static let chapters: [[String]] = [
        ["The Wind moved over the waters.", "By the Wind the reeds bent."],
        ["The wind of the field was cold.", "Winds came from the sea.", "The Wind returned to the hills."],
        ["The Spirit and the spiritual gifts.", "Wind and Wind again."],
    ]

    static func source(_ number: Int, _ verses: [String]) -> String {
        """
        ---
        book: "\(book)"
        chapter: \(number)
        testament: NT
        book_order: 1
        verses: \(verses.count)
        translation: NASB95
        type: scripture
        ---
        # \(book) \(number)

        """ + verses.enumerated().map { "\(book) \(number):\($0.offset + 1) — \($0.element) ^v\($0.offset + 1)" }.joined(separator: "\n") + "\n"
    }

    static func library(_ chapters: [[String]] = chapters) throws -> Library {
        let library = try Library.inMemory()
        for (i, verses) in chapters.enumerated() {
            try library.add(try XCTUnwrap(ScriptureParser.parse(Data(source(i + 1, verses).utf8))))
        }
        return library
    }

    /// A temporary nasb_align.sqlite3 for the made-up book: (chapter, verse, hashed text, links as
    /// (word, original position, strong)).
    static func reference(folder: URL, rows: [(Int, Int, String, [(Int, Int, String)])]? = nil) throws -> ReferenceData {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let rows = rows ?? [
            (1, 1, chapters[0][0], [(1, 1, "G9001")]),
            (1, 2, chapters[0][1], [(0, 0, "G9001"), (1, 0, "G9001"), (2, 0, "G9001"), (4, 3, "G9003")]),
            (2, 1, chapters[1][0], [(1, 1, "G9002")]),
            (2, 2, chapters[1][1], [(0, 0, "G9001G")]),
            (2, 3, "Another text the links were made for.", [(1, 1, "G9001")]),
            (3, 2, chapters[2][1], [(0, 0, "G9001"), (2, 2, "G9001")]),
        ]
        var db: OpaquePointer?
        guard sqlite3_open(folder.appending(path: NasbWords.fileName).path, &db) == SQLITE_OK else { throw XCTSkip("sqlite") }
        var sql = """
            CREATE TABLE verses(id INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, verse INTEGER, words INTEGER, hash TEXT);
            CREATE TABLE links(verse INTEGER, word INTEGER, position INTEGER, strong TEXT, method INTEGER, PRIMARY KEY(verse, word)) WITHOUT ROWID;

            """
        for (i, row) in rows.enumerated() {
            sql += "INSERT INTO verses VALUES(\(i + 1),'\(book)',\(row.0),\(row.1),0,'\(NasbWords.hash(row.2))');\n"
            for link in row.3 { sql += "INSERT INTO links VALUES(\(i + 1),\(link.0),\(link.1),'\(link.2)',0);\n" }
        }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        return ReferenceData(folder: folder)
    }

    /// 450 places of "wind" (3 chapters of 50 verses, three times a verse): past the 400 at once.
    static let many: [[String]] = (0..<3).map { _ in (0..<50).map { _ in "Wind wind wind." } }

    static let greek = KeyWordTarget(book: book, word: "Wind", strong: "G9001", match: .original)
    static let english = KeyWordTarget(book: book, word: "Wind", strong: nil, match: .english)
    static let purple = KeyWordLook(color: "purple", style: "fill", meaningUID: nil)
}

/// Lane w1-inductive: a word highlighted through a book (Model/KeyWordsMarking.swift).
@MainActor
final class KeyWordsMarkingTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var reference: ReferenceData!
    var folder: URL!
    var actions: StudyActions { StudyActions(context: container.mainContext) }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try KeyWordFixture.library()
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-keywords-\(UUID().uuidString)", directoryHint: .isDirectory)
        reference = try KeyWordFixture.reference(folder: folder)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func plan(_ target: KeyWordTarget = KeyWordFixture.greek, look: KeyWordLook = KeyWordFixture.purple) -> KeyWordPlan {
        actions.keyWordPlan(target, look: look, library: library, reference: reference)
    }

    func testTheGreekWordFindsEveryPlaceInTheBook() {
        let places = plan().places
        XCTAssertEqual(places.map { "\($0.chapter):\($0.verse) \($0.quote)" },
                       ["1:1 Wind", "1:2 Wind", "2:2 Winds", "2:3 Wind", "3:2 Wind", "3:2 Wind"])
        XCTAssertFalse(places.contains { $0.chapter == 2 && $0.verse == 1 }, "another Greek word behind “wind” isn't this one")
        XCTAssertEqual(places.filter { $0.chapter == 3 && $0.verse == 2 }.map(\.startOffset), [0, 9], "two places in one verse, each its own")
        let english = plan(KeyWordFixture.english).places
        XCTAssertEqual(english.count, 7, "the English word finds the other “wind” too")
    }

    func testSeveralLinkedWordsMarkOnlyTheWordNotTheArticle() throws {
        let place = try XCTUnwrap(plan().places.first { $0.chapter == 1 && $0.verse == 2 })
        XCTAssertEqual(place.quote, "Wind", "“By the Wind” is linked as three words; the small ones are trimmed")
        XCTAssertEqual(place.startOffset, 7)
        XCTAssertEqual(place.endOffset, 11)
        XCTAssertEqual(place.before, "By the")
    }

    func testAChangedVerseFallsBackToTheEnglishWordAndSaysSo() throws {
        let found = plan()
        let place = try XCTUnwrap(found.places.first { $0.chapter == 2 && $0.verse == 3 })
        XCTAssertTrue(place.byEnglish)
        XCTAssertEqual(found.byEnglish, 1)
        XCTAssertFalse(found.places.filter { $0.chapter != 2 || $0.verse != 3 }.contains(where: \.byEnglish))
    }

    func testEnglishFallbackDoesntMatchSpiritual() {
        let spirit = KeyWordTarget(book: KeyWordFixture.book, word: "Spirit", strong: nil, match: .english)
        XCTAssertEqual(plan(spirit).places.map(\.quote), ["Spirit"])
        XCTAssertFalse(KeyWordFinder.matchesEnglish("spiritual", "Spirit"))
        XCTAssertTrue(KeyWordFinder.matchesEnglish("Spirits", "Spirit"))
        XCTAssertTrue(KeyWordFinder.matchesEnglish("Spirit’s", "spirit"))
    }

    func testHighlightEveryOccurrenceMakesOrdinaryMarksAndOneUndoTakesThemAllBack() throws {
        let before = actions.fetch(HighlightAction.self).count
        let result = try actions.highlightEveryOccurrence(plan(), look: KeyWordFixture.purple, library: library)
        XCTAssertEqual(result.made.count, 6)
        XCTAssertEqual(actions.fetch(HighlightAction.self).count, before + 1, "one Highlight change for the batch")
        let marks = actions.liveMarks().sorted { ($0.chapter, $0.start, $0.startOffset) < ($1.chapter, $1.start, $1.startOffset) }
        XCTAssertEqual(marks.map { "\($0.chapter):\($0.start)-\($0.end) \($0.startOffset)-\($0.endOffset) \($0.quote)" },
                       ["1:1-1 4-8 Wind", "1:2-2 7-11 Wind", "2:2-2 0-5 Winds", "2:3-3 4-8 Wind", "3:2-2 0-4 Wind", "3:2-2 9-13 Wind"])
        for mark in marks {
            XCTAssertEqual(mark.color, "purple"); XCTAssertEqual(mark.resource, "NASB95")
            XCTAssertEqual(actions.markVersions(of: mark.uid).count, 1, "each its own version")
            XCTAssertEqual(mark.sourceHash, library.chapter(KeyWordFixture.book, mark.chapter)?.sha256)
        }
        try actions.undo(XCTUnwrap(actions.latestHighlightAction()))
        XCTAssertTrue(actions.liveMarks().isEmpty, "one Undo highlight change takes them all back")
        XCTAssertEqual(actions.allMarkRows().filter { $0.removedAt != nil }.count, 6, "kept, removed: never deleted for good")
    }

    func testEachMarkCanBeRemovedOnItsOwn() throws {
        let result = try actions.highlightEveryOccurrence(plan(), look: KeyWordFixture.purple, library: library)
        try actions.remove(XCTUnwrap(result.made.first))
        XCTAssertEqual(actions.liveMarks().count, 5)
    }

    func testAMarkHeHasIsNeverRestyled() throws {
        let chapter = try XCTUnwrap(library.chapter(KeyWordFixture.book, 1))
        let his = try actions.highlight(StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 4, endOffset: 8), color: "gold")
        try actions.highlightEveryOccurrence(plan(), look: KeyWordFixture.purple, library: library)
        XCTAssertEqual(his.color, "gold"); XCTAssertEqual(his.style, "fill")
        let there = actions.liveMarks().filter { $0.chapter == 1 && $0.start == 1 }
        XCTAssertEqual(Set(there.map(\.color)), ["gold", "purple"], "the new one stacks beside his")
    }

    func testAPlaceMarkedThisWayIsSkipped() throws {
        try actions.highlightEveryOccurrence(plan(), look: KeyWordFixture.purple, library: library)
        let again = plan()
        XCTAssertEqual(again.done.count, 6)
        XCTAssertTrue(again.toDo.isEmpty)
        let second = try actions.highlightEveryOccurrence(again, look: KeyWordFixture.purple, library: library)
        XCTAssertEqual(second.made.count, 0); XCTAssertEqual(second.skipped, 6); XCTAssertNil(second.action)
        XCTAssertEqual(actions.liveMarks().count, 6)
    }

    func testUntickedPlacesAreLeftAlone() throws {
        let found = plan()
        let skip = Set(found.places.filter { $0.chapter == 3 }.map(\.id))
        let result = try actions.highlightEveryOccurrence(found, look: KeyWordFixture.purple, skip: skip, library: library)
        XCTAssertEqual(result.made.count, 4)
        XCTAssertFalse(actions.liveMarks().contains { $0.chapter == 3 })
    }

    func testAStaleChapterIsPlannedAgainNotWritten() throws {
        let found = plan()
        var changed = KeyWordFixture.chapters[1]
        changed[1] = "Winds came in from the wide sea."
        try library.replace(try XCTUnwrap(ScriptureParser.parse(Data(KeyWordFixture.source(2, changed).utf8))))
        XCTAssertThrowsError(try actions.highlightEveryOccurrence(found, look: KeyWordFixture.purple, library: library)) { error in
            XCTAssertEqual(error as? KeyWordsStale, KeyWordsStale(book: KeyWordFixture.book, chapters: [2]))
        }
        XCTAssertTrue(actions.liveMarks().isEmpty, "nothing written from stale offsets")
        let again = try actions.highlightEveryOccurrence(plan(), look: KeyWordFixture.purple, library: library)
        XCTAssertGreaterThan(again.made.count, 0)
        XCTAssertTrue(again.made.allSatisfy { $0.sourceHash == library.chapter(KeyWordFixture.book, $0.chapter)?.sha256 })
    }

    func testStopOfferingKeepsEveryMark() throws {
        let row = try actions.saveMarkedWord(KeyWordFixture.greek, look: KeyWordFixture.purple)
        XCTAssertEqual(actions.markedWords(book: KeyWordFixture.book).map(\.uid), [row.uid])
        try actions.highlightEveryOccurrence(plan(), look: KeyWordFixture.purple, library: library)
        try actions.stopOffering(row)
        XCTAssertTrue(actions.markedWords().isEmpty)
        XCTAssertNotNil(row.removedAt, "put away, not deleted")
        XCTAssertEqual(actions.fetch(MarkedWord.self).count, 1)
        XCTAssertEqual(actions.liveMarks().count, 6, "every highlight stays")
    }

    func testSavingTheSameWordAgainChangesTheOneKept() throws {
        let first = try actions.saveMarkedWord(KeyWordFixture.greek, look: KeyWordFixture.purple)
        let second = try actions.saveMarkedWord(KeyWordFixture.greek, look: KeyWordLook(color: "blue", style: "underline", meaningUID: nil))
        XCTAssertEqual(first.uid, second.uid)
        XCTAssertEqual(actions.markedWords().count, 1)
        XCTAssertEqual(second.color, "blue")
    }

    func testTheKeyWordStyleIsRefused() {
        let keyWord = KeyWordLook(color: "gold", style: HighlightStyle.keyWord, meaningUID: nil)
        XCTAssertThrowsError(try actions.highlightEveryOccurrence(plan(), look: keyWord, library: library))
        XCTAssertThrowsError(try actions.saveMarkedWord(KeyWordFixture.greek, look: keyWord))
        XCTAssertTrue(actions.liveMarks().isEmpty)
    }

    func testOnlyNASB95MarksCount() throws {
        let chapter = try XCTUnwrap(library.chapter(KeyWordFixture.book, 1))
        var anchor = try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: 4, endOffset: 8)
        anchor.resource = "commentary:example"
        container.mainContext.insert(Mark(anchor: anchor, color: "purple"))
        try container.mainContext.save()
        XCTAssertTrue(plan().done.isEmpty, "a commentary's Exemplar 1 highlight isn't the Bible's")
    }

    func testMoreThan400PlacesAsksForChapters() {
        let many = (0..<401).map { i in
            KeyWordPlace(chapter: 1, verse: 1, startOffset: i, endOffset: i + 1, quote: "x", before: "", after: "", chapterHash: "x", byEnglish: false)
        }
        XCTAssertThrowsError(try actions.highlightEveryOccurrence(KeyWordPlan(target: KeyWordFixture.greek, places: many),
                                                                  look: KeyWordFixture.purple, library: library)) { error in
            XCTAssertTrue(error.localizedDescription.contains("400"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("From"), error.localizedDescription)
        }
    }

    /// Review finding (2026-11-28): the 400 at once counted places already highlighted, so Highlight
    /// again after a capped run (and Highlight the rest, and an op rerun) was always refused.
    func testPlacesAlreadyHighlightedDontCountTowardThe400() throws {
        library = try KeyWordFixture.library(KeyWordFixture.many)
        let first = plan(KeyWordFixture.english)
        XCTAssertEqual(first.places.count, 450)
        let some = Set(first.places.prefix(100).map(\.id))
        try actions.highlightEveryOccurrence(first, look: KeyWordFixture.purple,
                                             skip: Set(first.places.map(\.id)).subtracting(some), library: library)
        XCTAssertEqual(actions.liveMarks().count, 100)
        let rest = try actions.highlightEveryOccurrence(plan(KeyWordFixture.english), look: KeyWordFixture.purple, library: library)
        XCTAssertEqual(rest.made.count, 350, "450 places, 100 highlighted already: 350 in one go")
        XCTAssertEqual(rest.skipped, 100)
        XCTAssertEqual(actions.liveMarks().count, 450)
    }

    func testHighlightAgainAfterACappedRunMakesTheRest() throws {
        library = try KeyWordFixture.library(KeyWordFixture.many)
        let found = plan(KeyWordFixture.english)
        // What the sheet does: the places past 400 are left for later.
        let later = Set(found.toDo.dropFirst(KeyWordFinder.most).map(\.id))
        let first = try actions.highlightEveryOccurrence(found, look: KeyWordFixture.purple, skip: later, library: library)
        XCTAssertEqual(first.made.count, 400)
        // Highlight again, on the same plan the sheet still holds.
        let again = try actions.highlightEveryOccurrence(found, look: KeyWordFixture.purple, library: library)
        XCTAssertEqual(again.made.count, 50)
        XCTAssertEqual(again.skipped, 400)
        XCTAssertEqual(actions.liveMarks().count, 450)
    }

    /// Review finding (2026-11-28): Highlight the rest for a word kept with a meaning removed since
    /// fell back to Just colour. The sheet's look is nil then, and the batch refuses the meaning.
    func testAKeptMeaningRemovedSinceIsNeverJustColour() throws {
        let meaning = try actions.saveMeaning(name: "Wind of God", color: "blue", style: "underline")
        let kept = KeyWordLook(color: meaning.color, style: meaning.style, meaningUID: meaning.meaningUID)
        XCTAssertEqual(KeyWordLook.chosen(meaningUID: meaning.meaningUID, color: "blue", style: "underline", live: actions.meanings()), kept)
        _ = try actions.saveMeaning(identity: meaning.meaningUID, name: "Wind of God", color: "blue", style: "underline", removed: true)
        XCTAssertNil(KeyWordLook.chosen(meaningUID: meaning.meaningUID, color: "blue", style: "underline", live: actions.meanings()),
                     "a removed meaning: Restore this meaning first, not Just colour")
        XCTAssertEqual(KeyWordLook.chosen(meaningUID: "", color: "gold", style: "fill", live: actions.meanings()),
                       KeyWordLook(color: "gold", style: "fill", meaningUID: nil))
        XCTAssertThrowsError(try actions.highlightEveryOccurrence(plan(look: kept), look: kept, library: library)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Restore"), error.localizedDescription)
        }
        XCTAssertTrue(actions.liveMarks().isEmpty)
    }

    /// Found on the iPhone simulator (2026-11-28): the place's words read "Spirit , not by the", and
    /// "Highlight 34 in Romans" pushed the sheet's title out of the bar at compact width.
    func testTheSheetsWordsReadRightAtEveryWidth() {
        func place(after: String) -> KeyWordPlace {
            KeyWordPlace(chapter: 2, verse: 29, startOffset: 0, endOffset: 6, quote: "Spirit", before: "", after: after, chapterHash: "x", byEnglish: false)
        }
        XCTAssertEqual(place(after: ", not by the").afterShown, ", not by the …")
        XCTAssertEqual(place(after: "of life in").afterShown, " of life in …")
        XCTAssertEqual(place(after: "“Abba! Father!”").afterShown, " “Abba! Father!” …")
        XCTAssertEqual(place(after: "").afterShown, "")
        XCTAssertEqual(KeyWordPlan.buttonTitle(toDo: 34, book: "Romans", compact: false), "Highlight 34 in Romans")
        XCTAssertEqual(KeyWordPlan.buttonTitle(toDo: 34, book: "Romans", compact: true), "Highlight 34")
        XCTAssertEqual(KeyWordPlan.buttonTitle(toDo: 450, book: "Psalms", compact: false), "Highlight 400 of 450 in Psalms")
    }

    func testSavedWordsSurviveExportAndImport() throws {
        let kept = try actions.saveMarkedWord(KeyWordFixture.greek, look: KeyWordFixture.purple)
        let gone = try actions.saveMarkedWord(KeyWordFixture.english, look: KeyWordLook(color: "blue", style: "underline", meaningUID: nil))
        try actions.stopOffering(gone)
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap(archive["marked_words"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0["id"] as? String == kept.uid }?["strong"] as? String, "G9001")
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: other.mainContext)
        let back = StudyActions(context: other.mainContext)
        XCTAssertEqual(back.markedWords().map(\.uid), [kept.uid])
        let restored = try XCTUnwrap(back.fetch(MarkedWord.self).first { $0.uid == kept.uid })
        XCTAssertEqual(restored.target, kept.target)
        XCTAssertEqual(restored.look, kept.look)
        XCTAssertNotNil(back.fetch(MarkedWord.self).first { $0.uid == gone.uid }?.removedAt, "a word put away stays put away")
        _ = try WebImport.run(data, context: other.mainContext)
        XCTAssertEqual(back.fetch(MarkedWord.self).count, 2, "importing again adds nothing")
    }

    func testTheLeadChipOffersAKeptWordWhereItsNotHighlighted() throws {
        try actions.saveMarkedWord(KeyWordFixture.greek, look: KeyWordFixture.purple)
        let two = try XCTUnwrap(library.chapter(KeyWordFixture.book, 2))
        let winds = try StudyActions.anchor(in: two, start: 2, end: 2, startOffset: 0, endOffset: 5)
        let otherWind = try StudyActions.anchor(in: two, start: 1, end: 1, startOffset: 4, endOffset: 8)
        let fallback = try StudyActions.anchor(in: two, start: 3, end: 3, startOffset: 4, endOffset: 8)
        XCTAssertNotNil(actions.markedWordOffer(for: winds, library: library, reference: reference))
        XCTAssertNil(actions.markedWordOffer(for: otherWind, library: library, reference: reference), "another Greek word")
        XCTAssertNotNil(actions.markedWordOffer(for: fallback, library: library, reference: reference), "no links here: the English word")
        let start = Date()
        for _ in 0..<100 { _ = actions.markedWordOffer(for: winds, library: library, reference: reference) }
        let each = Date().timeIntervalSince(start) * 10  // ms each
        print("w1-inductive: lead chip check \(String(format: "%.2f", each)) ms")
        try actions.highlight(winds, color: "purple", additive: true)
        XCTAssertNil(actions.markedWordOffer(for: winds, library: library, reference: reference), "highlighted that way already")
    }

    /// 150 made-up chapters, 127 places: how long finding them and highlighting them take.
    func testSpeedOnALongBook() throws {
        var chapters: [[String]] = []
        var rows: [(Int, Int, String, [(Int, Int, String)])] = []
        var places = 0
        for c in 1...150 {
            var verses: [String] = []
            for v in 1...20 {
                let hit = places < 127 && (c * 20 + v) % 23 == 0
                let text = hit ? "And the Wind went on over verse \(v) of chapter \(c)." : "Plain words of verse \(v) in chapter \(c) go here."
                if hit { places += 1 }
                verses.append(text)
                rows.append((c, v, text, hit ? [(2, 1, "G9001")] : [(0, 0, "G1000")]))
            }
            chapters.append(verses)
        }
        library = try KeyWordFixture.library(chapters)
        reference = try KeyWordFixture.reference(folder: folder.appending(path: "long"), rows: rows)
        let chaptersRead = StudyActions.keyWordChapters(KeyWordFixture.book, library: library)
        let links = KeyWordLinks(reference: reference)
        var start = Date()
        let found = KeyWordFinder.find(KeyWordFixture.greek, chapters: chaptersRead, links: links.chapter)
        let finding = Date().timeIntervalSince(start) * 1000
        XCTAssertEqual(found.count, places)
        start = Date()
        let result = try actions.highlightEveryOccurrence(KeyWordPlan(target: KeyWordFixture.greek, places: found),
                                                          look: KeyWordFixture.purple, library: library)
        let writing = Date().timeIntervalSince(start) * 1000
        XCTAssertEqual(result.made.count, places)
        print("w1-inductive: \(places) places in 150 chapters: finding \(Int(finding)) ms (worker), highlighting \(Int(writing)) ms (main, one save)")
        XCTAssertLessThan(finding, 2000); XCTAssertLessThan(writing, 5000)
    }
}
