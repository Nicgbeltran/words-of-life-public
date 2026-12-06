import AppKit
import SQLite3
import SwiftData
import XCTest

/// English order (a reverse interlinear; Model/Interlinear.swift, Views/ReverseInterlinear.swift)
/// and sympathetic highlighting, on made-up verses and made-up Greek words: none of it is Scripture.
@MainActor
final class ReverseInterlinearTests: XCTestCase {
    // MARK: Made-up data

    /// "Then the heron surely waded slowly home." Its words: Then 0, the 1, heron 2, surely 3,
    /// waded 4, slowly 5, home 6. "the" is in italics (supplied).
    static let heron = "Then the heron surely waded slowly home."
    static let chapter = Library.Chapter(book: "Example", chapter: 7, sha256: "made-up", verses: [
        Library.Verse(number: 1, text: heron, missing: false),
        Library.Verse(number: 2, text: "Reeds bent low, and the wind stilled.", missing: false),
    ])

    static func word(_ verse: Int, _ position: Int, _ original: String, _ gloss: String, grammar: String = "N-NSM") -> ReferenceData.Word {
        ReferenceData.Word(verse: verse, position: position, language: "G", original: original, translit: "tr-\(original.count)",
                           gloss: gloss, strong: "G90\(verse)\(position)", grammar: grammar, lemma: original, lexicalGloss: gloss)
    }

    /// Verse 1's original words: 1 an article the English doesn't render, 2 heron, 3 waded
    /// (rendered "surely waded"), 4 a particle the English doesn't render, 5 slowly, 6 home.
    static let words: [Int: [ReferenceData.Word]] = [
        1: [word(1, 1, "ὁ", "the", grammar: "T-NSM"), word(1, 2, "ἐρωδιὸς", "heron"), word(1, 3, "ἐβάδισεν", "waded", grammar: "V-AAI-3S"),
            word(1, 4, "δή", "indeed", grammar: "PRT"), word(1, 5, "βραδέως", "slowly", grammar: "ADV"), word(1, 6, "οἴκαδε", "home", grammar: "ADV")],
        2: [word(2, 1, "κάλαμοι", "reeds", grammar: "N-NPM"), word(2, 2, "ἔκαμψαν", "bent", grammar: "V-AAI-3P")],
    ]

    static func link(_ position: Int, _ method: NasbWords.Method = .here) -> NasbWords.Link {
        NasbWords.Link(position: position, strong: "G9", method: method)
    }

    /// Then → a position the verse hasn't (dropped), heron → 2, surely and waded → 3, slowly → 5,
    /// home → 6 (only possibly). Verse 2: Reeds → 1, bent → 2.
    static let alignment = ChapterAlignment(verses: [
        1: [0: link(99), 2: link(2), 3: link(3), 4: link(3), 5: link(5), 6: link(6, .between)],
        2: [0: link(1), 1: link(2)],
    ])

    static func extras(english rows: ReverseRows? = ReverseRows()) -> ChapterExtras {
        var extras = ChapterExtras()
        extras.nasb = NasbChapter(verses: [1: NasbVerse(italics: [5..<8])])  // "the"
        extras.originals = ChapterOriginals(place: "Example 7", words: words, alignment: alignment)
        extras.reverseRows = rows
        return extras
    }

    // MARK: Columns in English order

    func testColumnsKeepEnglishOrderWithRunsSuppliedWordsAndBrackets() {
        let links = Self.alignment.verses[1]!
        let columns = ReverseInterlinear.columns(wordCount: 7, links: links, supplied: [1], positions: [1, 2, 3, 4, 5, 6])
        let shown = columns.map { c in c.bracketed ? "[\(c.position!)]" : "\(c.words.lowerBound)-\(c.words.upperBound):\(c.position.map(String.init) ?? "-")" }
        // Then (its link to a word the verse hasn't is dropped), the (supplied), [1] before heron,
        // heron, surely waded as one column, [4] before slowly, slowly, home.
        XCTAssertEqual(shown, ["0-1:-", "1-2:-", "[1]", "2-3:2", "3-5:3", "[4]", "5-6:5", "6-7:6"])
        XCTAssertTrue(columns[1].supplied)
        XCTAssertEqual(columns[7].method, .between)
    }

    func testAnUnrenderedLastWordGoesAfterTheLastRenderedOne() {
        let columns = ReverseInterlinear.columns(wordCount: 2, links: [0: Self.link(1), 1: Self.link(2)], supplied: [], positions: [1, 2, 3])
        XCTAssertEqual(columns.map(\.position), [1, 2, 3])
        XCTAssertTrue(columns[2].bracketed)
    }

    func testAVerseWithNoLinksHasNoBrackets() {
        let columns = ReverseInterlinear.columns(wordCount: 3, links: [:], supplied: [], positions: [1, 2])
        XCTAssertEqual(columns.count, 3)
        XCTAssertTrue(columns.allSatisfy { $0.position == nil && !$0.bracketed })
    }

    // MARK: The text stays the same text

    func testEnglishOrderKeepsEveryOffsetAndOnlyAddsRoom() throws {
        let plain = ChapterLayout(chapter: Self.chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: Self.extras(english: nil))
        let english = ChapterLayout(chapter: Self.chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: Self.extras())
        XCTAssertNil(plain.interlinear, "with the rows off there are no columns")
        // No character added or moved, but a line break after the last verse (so its last line
        // keeps the rows' room: TextKit spaces every line but the text's very last).
        XCTAssertEqual(english.text.string, plain.text.string + "\n")
        XCTAssertEqual(english.verseSegments, plain.verseSegments)
        XCTAssertEqual(english.verseLengths, plain.verseLengths)
        // A note's or a mark's anchor finds the same words, and a selection of them gives it back.
        let anchor = try StudyActions.anchor(in: Self.chapter, start: 1, end: 2, startOffset: 9, endOffset: 10)
        XCTAssertEqual(english.ranges(anchor), plain.ranges(anchor))
        for range in english.ranges(anchor) {
            XCTAssertEqual(english.selection(for: range), plain.selection(for: range))
        }
        let first = try XCTUnwrap(english.ranges(anchor).first)
        XCTAssertEqual((english.text.string as NSString).substring(with: first), "heron surely waded slowly home.")
        let selection = try XCTUnwrap(english.selection(for: NSRange(location: first.location, length: 5)))
        XCTAssertEqual([selection.start, selection.startOffset, selection.end, selection.endOffset], [1, 9, 1, 14])
        // The word card's word under a character is the same word.
        let at = first.location + 2
        XCTAssertEqual(english.word(at: at), plain.word(at: at))
        // Only attributes changed: kerning after a column's last character, nothing else.
        let laid = try XCTUnwrap(english.interlinear)
        XCTAssertFalse(laid.kerns.isEmpty)
        for (index, room) in laid.kerns {
            let had = (plain.text.attribute(.kern, at: index, effectiveRange: nil) as? CGFloat) ?? 0
            XCTAssertEqual((english.text.attribute(.kern, at: index, effectiveRange: nil) as? CGFloat) ?? 0, had + room, accuracy: 0.001)
        }
        // The verses' lines leave room for the rows under them.
        let style = try XCTUnwrap(english.text.attribute(.paragraphStyle, at: first.location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.lineSpacing, laid.style.blockHeight, accuracy: 0.001)
        XCTAssertGreaterThan(laid.style.blockHeight, 20)
    }

    func testEachOriginalWordHasItsColumn() throws {
        let layout = ChapterLayout(chapter: Self.chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: Self.extras())
        let laid = try XCTUnwrap(layout.interlinear)
        let ns = layout.text.string as NSString
        let cells = laid.cells.filter { $0.key.verse == 1 }
        XCTAssertEqual(cells.map(\.key.position), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(cells.map(\.bracketed), [true, false, false, true, false, false])
        XCTAssertEqual(cells.compactMap { $0.english.map(ns.substring(with:)) }, ["heron", "surely waded", "slowly", "home"])
        // The rows chosen by default: the word as written, its transliteration, Strong's, parsing.
        XCTAssertEqual(laid.style.slots, [.original, .translit, .strong, .parsing(0)])
        XCTAssertNotNil(cells[0].rows[0], "the bracketed article shows")
        XCTAssertEqual(cells[2].target, .word(strong: "G9013", original: "ἐβάδισεν", verse: 1, position: 3))
        // A bracketed word stands after the column before it (after "the", whose column is empty).
        XCTAssertGreaterThan(cells[0].dx, 0)
        XCTAssertEqual(cells[3].anchor, cells[2].anchor, "[δή] is set after surely waded")
        XCTAssertGreaterThan(cells[3].dx, cells[2].width)
        // "surely waded" keep one line, even with a footnote letter between them ("surely ᵃwaded").
        var extras = Self.extras()
        extras.nasb = NasbChapter(verses: [1: NasbVerse(italics: [5..<8], notes: [NasbNote(offset: 22, letter: "a", text: "Or made up")])])
        let lettered = ChapterLayout(chapter: Self.chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: extras)
        let waded = (lettered.text.string as NSString).range(of: "waded").location
        XCTAssertEqual((lettered.text.string as NSString).substring(with: NSRange(location: waded - 1, length: 1)), "a")
        XCTAssertEqual(try XCTUnwrap(lettered.interlinear).together, [waded - 1, waded])
    }

    func testColumnsAreLaidUnderTheirWordsWithoutOverlapping() throws {
        let layout = ChapterLayout(chapter: Self.chapter, marks: [], notes: [], fontSize: 20, dark: false,
                                   extras: Self.extras(english: ReverseRows(original: true, translit: true, lemma: true, lemmaTranslit: true,
                                                                            gloss: true, strong: true, parsing: false, expanded: true)))
        let laid = try XCTUnwrap(layout.interlinear)
        let storage = NSTextStorage(attributedString: layout.text)
        let manager = NSLayoutManager()
        // As the text view's: a column's English words kept on one line.
        let breaks = InterlinearBreaks()
        breaks.together = laid.together
        manager.delegate = breaks
        XCTAssertFalse(laid.together.isEmpty, "surely waded stay together")
        let container = NSTextContainer(size: CGSize(width: 260, height: CGFloat.greatestFiniteMagnitude))
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        let placement = InterlinearPlacement.make(laid, manager: manager, container: container, origin: .zero)
        let lineHeight = try XCTUnwrap(layout.text.attribute(.paragraphStyle, at: try XCTUnwrap(layout.verseRanges[1]).location,
                                                             effectiveRange: nil) as? NSParagraphStyle).maximumLineHeight
        var byLine: [CGFloat: [CGRect]] = [:]
        for (cell, frame) in zip(laid.cells, placement.frames) {
            XCTAssertFalse(frame.isNull)
            let glyph = manager.glyphIndexForCharacter(at: cell.anchor)
            let fragment = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            // Under its line's letters, inside the room the line keeps below them, and inside the text.
            XCTAssertEqual(frame.minY, fragment.minY + lineHeight, accuracy: 0.5)
            XCTAssertLessThanOrEqual(frame.minY + laid.style.blockHeight, fragment.maxY + 0.5)
            XCTAssertLessThanOrEqual(frame.maxX, container.size.width + 1, "a column never runs past the line")
            if let english = cell.english {
                let word = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: english, actualCharacterRange: nil), in: container)
                XCTAssertEqual(frame.minX, word.minX, accuracy: 1, "a column starts under its word")
            }
            byLine[frame.minY, default: []].append(frame)
        }
        for frames in byLine.values {
            let sorted = frames.sorted { $0.minX < $1.minX }
            for (a, b) in zip(sorted, sorted.dropFirst()) { XCTAssertLessThanOrEqual(a.maxX, b.minX + 0.5, "columns on a line don't overlap") }
        }
        // The full parsing has a line per part, as many as the chapter's longest needs.
        let longest = Self.words.values.joined().map { InterlinearStyle.parsing($0, expanded: true).count }.max() ?? 0
        XCTAssertGreaterThan(longest, 1)
        XCTAssertEqual(laid.style.slots.filter { if case .parsing = $0 { true } else { false } }.count, min(4, longest))
        // The text's last line keeps its rows' room too.
        let lastGlyph = manager.glyphIndexForCharacter(at: try XCTUnwrap(layout.verseRanges[2]).location)
        XCTAssertGreaterThanOrEqual(manager.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil).height,
                                    lineHeight + laid.style.blockHeight - 0.5)
    }

    // MARK: Sympathetic highlighting

    func testWordsLightTogether() throws {
        var extras = Self.extras()
        extras.beside = OpenLibrary.BesideText(id: "MADEGK", name: "A Made-up Greek Text", short: "MGK",
                                               verses: [1: "ὁ ἐρωδιὸς ἐβάδισεν δὴ ἄλλο βραδέως"])
        let layout = ChapterLayout(chapter: Self.chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: extras)
        let sympathy = try XCTUnwrap(layout.sympathy)
        let ns = layout.text.string as NSString
        let waded = WordKey(verse: 1, position: 3)
        let lit = (sympathy.ranges[waded] ?? []).map(ns.substring(with:)).sorted()
        // NASB95's two words linked to it, and its Greek word in the line under the verse.
        XCTAssertEqual(lit, ["surely", "waded", "ἐβάδισεν"])
        let under = try XCTUnwrap(layout.besideSpans[1])
        XCTAssertEqual(ns.substring(with: under), "ὁ ἐρωδιὸς ἐβάδισεν δὴ ἄλλο βραδέως")
        // The Greek word the made-up line adds ("ἄλλο") matches nothing.
        let other = ns.range(of: "ἄλλο", options: [], range: under)
        XCTAssertNil(sympathy.key(at: other.location))
        XCTAssertEqual(sympathy.key(at: ns.range(of: "δὴ", options: [], range: under).location), WordKey(verse: 1, position: 4))
        // A character of a word stands for its original word; a few selected words for theirs; a
        // whole passage for none.
        let heron = ns.range(of: "heron")
        XCTAssertEqual(sympathy.key(at: heron.location + 1), WordKey(verse: 1, position: 2))
        XCTAssertEqual(sympathy.keys(in: NSRange(location: heron.location, length: 12)), [WordKey(verse: 1, position: 2), waded])
        XCTAssertNil(sympathy.keys(in: NSRange(location: 0, length: ns.length)))
        XCTAssertNil(sympathy.key(at: ns.range(of: "Then").location), "a link to a word the verse hasn't lights nothing")
    }

    /// The Mac's text view as the reader makes it: the overlay finds the word under the pointer and
    /// the column under a click, lights what the app's focus names, and goes (with the layout
    /// manager's delegate) when nothing shows.
    func testTheMacOverlayFollowsThePointerAndTheFocus() throws {
        let layout = ChapterLayout(chapter: Self.chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: Self.extras())
        let (scroll, view) = ChapterTextView.scrollable()
        scroll.frame = NSRect(x: 0, y: 0, width: 420, height: 1600)
        view.textContainerInset = NSSize(width: 28, height: 18)
        view.textStorage?.setAttributedString(layout.text)
        view.setFrameSize(NSSize(width: 420, height: 1600))
        InterlinearOverlay.show(layout, key: "example#1", in: view)
        let host = try XCTUnwrap(view.subviews.compactMap { $0 as? InterlinearHost }.first)
        let manager = try XCTUnwrap(view.layoutManager), container = try XCTUnwrap(view.textContainer)
        let origin = view.textContainerOrigin
        XCTAssertTrue(manager.delegate === host.state.breaks, "a column's words kept on one line")
        let placement = try XCTUnwrap(host.state.placed(manager: manager, container: container, origin: origin))
        let laid = try XCTUnwrap(layout.interlinear)
        let column = try XCTUnwrap(laid.cells.firstIndex { $0.key == WordKey(verse: 1, position: 3) })
        let frame = placement.frames[column]
        XCTAssertEqual(InterlinearOverlay.target(at: CGPoint(x: frame.minX + 4, y: frame.midY), in: view),
                       .word(strong: "G9013", original: "ἐβάδισεν", verse: 1, position: 3))
        let heron = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: (layout.text.string as NSString).range(of: "heron"),
                                                                          actualCharacterRange: nil), in: container)
        XCTAssertEqual(host.state.key(at: CGPoint(x: heron.midX + origin.x, y: heron.midY + origin.y), manager: manager, container: container,
                                      origin: origin), WordKey(verse: 1, position: 2))
        // The app's focus on waded: its two English words and its column lit.
        SympatheticFocus.shared.set(.init(place: "Example 7", keys: [WordKey(verse: 1, position: 3)]), from: nil)
        XCTAssertEqual(host.state.litRects.count, 3)
        XCTAssertTrue(host.state.litRects.contains { abs($0.minY - frame.minY) < 0.5 && $0.minX <= frame.minX && $0.maxX >= frame.maxX },
                      "its column, under the words")
        SympatheticFocus.shared.set(.init(place: "Another 7", keys: [WordKey(verse: 1, position: 3)]), from: nil)
        XCTAssertTrue(host.state.litRects.isEmpty, "another chapter's focus lights nothing here")
        SympatheticFocus.shared.set(nil, from: nil)
        // Off: the overlay goes, and with it the delegate (back to the standing one: the debug
        // builds' line counter, ReaderWork, or none).
        let plain = ChapterLayout(chapter: Self.chapter, marks: [], notes: [], fontSize: 20, dark: false)
        view.textStorage?.setAttributedString(plain.text)
        InterlinearOverlay.show(plain, key: "example#2", in: view)
        XCTAssertTrue(view.subviews.compactMap { $0 as? InterlinearHost }.isEmpty)
        XCTAssertFalse(manager.delegate is InterlinearBreaks)
        XCTAssertTrue(manager.delegate === ReaderLineCounter.standing)
    }

    func testOriginalOrderChipsLightWithTheirEnglishWords() throws {
        var extras = Self.extras(english: nil)
        extras.words = Self.words
        let layout = ChapterLayout(chapter: Self.chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: extras)
        let sympathy = try XCTUnwrap(layout.sympathy)
        let ranges = try XCTUnwrap(sympathy.ranges[WordKey(verse: 2, position: 2)])
        let ns = layout.text.string as NSString
        XCTAssertTrue(ranges.contains { ns.substring(with: $0) == "bent" })
        XCTAssertTrue(ranges.contains { if case .word(_, _, 2, 2)? = layout.target(at: $0.location) { true } else { false } }, "its chip")
    }

    func testGreekWordsMatchOnlyTheSameFormInOrder() {
        XCTAssertEqual(GreekMatch.normalized("˚Κύριος"), "κυριοσ")
        XCTAssertEqual(GreekMatch.normalized("ἀλλʼ"), GreekMatch.normalized("ἀλλ᾽"))
        let words = [Self.word(1, 1, "ὁ", ""), Self.word(1, 2, "λόγος", ""), Self.word(1, 4, "ἀλλ᾽", ""), Self.word(1, 5, "θεός", "")]
        let text = "ὁ ˚Λόγος, ἀλλʼ ἦν θεὸς."
        let matched = GreekMatch.match(text: text, words: words).map { ((text as NSString).substring(with: $0.range), $0.position) }
        XCTAssertEqual(matched.map(\.0), ["ὁ", "˚Λόγος", "ἀλλʼ", "θεὸς"])
        XCTAssertEqual(matched.map(\.1), [1, 2, 4, 5])
    }

    // MARK: Options and arrangements

    func testOldOptionsAndArrangementsStillRead() throws {
        let decoder = JSONDecoder()
        let old = try decoder.decode(AppModel.ReaderOptions.self, from: Data(#"{"interlinear":true,"notes":false}"#.utf8))
        XCTAssertEqual(old.interlinearMode, .original)
        XCTAssertFalse(old.notes)
        XCTAssertEqual(try decoder.decode(AppModel.ReaderOptions.self, from: Data(#"{"interlinear":false}"#.utf8)).interlinearMode, .off)
        var options = AppModel.ReaderOptions()
        options.interlinearMode = .english
        options.reverseRows.gloss = true
        let data = try JSONEncoder().encode(options)
        let back = try decoder.decode(AppModel.ReaderOptions.self, from: data)
        XCTAssertEqual(back, options)
        // An older build reads the Greek as on.
        XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["interlinear"] as? Bool, true)

        let oldSetup = try decoder.decode(StudyArrangement.Setup.self, from: Data(#"{"interlinear":true,"beside":["x"]}"#.utf8))
        XCTAssertEqual(oldSetup.interlinearMode, .original)
        // Setups without English order write what they always wrote.
        XCTAssertFalse(StudyArrangement.json(oldSetup).contains("interlinearMode"))
        XCTAssertEqual(StudyArrangement.json(StudyArrangement.Setup(interlinear: false)),
                       #"{"beside":[],"besideOpen":false,"bible":"","books":[],"follow":true,"interlinear":false,"parallel":""}"#)
        let english = StudyArrangement.Setup(interlinearMode: .english)
        let json = StudyArrangement.json(english)
        XCTAssertTrue(json.contains(#""interlinear":true"#) && json.contains(#""interlinearMode":"english""#))
        XCTAssertEqual(try decoder.decode(StudyArrangement.Setup.self, from: Data(json.utf8)), english)
        XCTAssertTrue(english.summary { $0 }.contains("under each English word"))
    }

    // MARK: The links file and the app model

    private func referenceFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-reverse-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // exampleSource's verse 2, "Another phrase of grace.", over three made-up Greek words.
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "wordstudy.sqlite3").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, language TEXT,
              original TEXT, translit TEXT, gloss TEXT, strong TEXT, grammar TEXT);
            CREATE TABLE lexicon(strong TEXT PRIMARY KEY, lemma TEXT, translit TEXT, morph TEXT, gloss TEXT, definition TEXT);
            INSERT INTO words VALUES('Example',1,2,1,'G','ἄλλη','allē','another','G9001','A-NSF'),
              ('Example',1,2,2,'G','φράσις','phrasis','phrase','G9002','N-NSF'),
              ('Example',1,2,3,'G','χάριτος','charitos','of grace','G9003','N-GSF');
            INSERT INTO lexicon VALUES('G9003','χάρις','charis','N','grace','');
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertEqual(sqlite3_open(folder.appending(path: NasbWords.fileName).path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE verses(id INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, verse INTEGER, words INTEGER, hash TEXT);
            CREATE TABLE links(verse INTEGER, word INTEGER, position INTEGER, strong TEXT, method INTEGER, PRIMARY KEY(verse, word)) WITHOUT ROWID;
            INSERT INTO verses VALUES(1,'Example',1,2,4,'\(NasbWords.hash("Another phrase of grace."))'),
              (2,'Example',1,4,4,'\(NasbWords.hash("Some other text of verse four."))');
            INSERT INTO links VALUES(1,0,1,'G9001',0),(1,1,2,'G9002',0),(1,3,3,'G9003',1),(2,0,1,'G9001',0);
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        return folder
    }

    func testTheChaptersLinksAreReadOnlyForTheTextTheyWereMadeFor() throws {
        let folder = try referenceFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = ReferenceData(folder: folder)
        let links = try XCTUnwrap(data.nasbChapterLinks(book: "Example", chapter: 1, texts: [2: "Another phrase of grace.", 4: "Grace and gracious words."]))
        XCTAssertEqual(links.verses.keys.sorted(), [2], "verse 4's links were made for another text")
        XCTAssertEqual(links.link(verse: 2, word: 3), NasbWords.Link(position: 3, strong: "G9003", method: .elsewhere))
        XCTAssertEqual(links.words(verse: 2, linkedTo: [1, 3]), [0, 3])
        XCTAssertEqual(data.chapterWords(book: "Example", chapter: 1)[2]?.last?.lemmaTranslit, "charis")
    }

    func testOffReadsNothingAndEnglishOrderLaysRows() throws {
        let folder = try referenceFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)"))
        let empty = folder.appending(path: "empty", directoryHint: .isDirectory)
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             reference: ReferenceData(folder: folder), openLibrary: OpenLibrary(folder: empty))
        model.location = .init(book: "Example", chapter: 1)
        let chapter = try XCTUnwrap(model.chapter)
        // Off: no word data read, no columns, nothing to light.
        let off = model.layout(chapter, dark: false).layout
        XCTAssertNil(model.originalsKept, "off reads nothing")
        XCTAssertNil(off.interlinear)
        XCTAssertNil(off.sympathy)
        // English order: verse 2's columns under its words; verse 1, which has no links, keeps its words' chips (none here).
        model.readerOptions.interlinearMode = .english
        let english = model.layout(chapter, dark: false).layout
        XCTAssertEqual(english.text.string, off.text.string + "\n")
        let laid = try XCTUnwrap(english.interlinear)
        XCTAssertEqual(laid.cells.map(\.key.position), [1, 2, 3])
        XCTAssertEqual(laid.cells.compactMap { $0.english.map((english.text.string as NSString).substring(with:)) }, ["Another", "phrase", "grace"])
        // The ribbon (a narrow page): no rows in the text, the verse's columns for the strip under it.
        let narrow = model.layout(chapter, dark: false, ribbon: true).layout
        XCTAssertNil(narrow.interlinear)
        XCTAssertNotNil(narrow.sympathy, "the text still lights with the ribbon")
        XCTAssertTrue(model.showsRibbon(pageWidth: 390))
        XCTAssertFalse(model.showsRibbon(pageWidth: 470), "the Mac's Bible beside two columns reads inline")
        XCTAssertFalse(model.showsRibbon(pageWidth: 900))
        let ribbon = model.ribbonColumns(verse: 2)
        XCTAssertEqual(ribbon.map(\.english), ["Another", "phrase", "of", "grace"])
        XCTAssertEqual(ribbon.map { $0.word?.position }, [1, 2, nil, 3])
        // Original order: the chips, as before.
        model.readerOptions.interlinearMode = .original
        XCTAssertEqual(model.layout(chapter, dark: false).layout.targets.filter { if case .word = $0 { true } else { false } }.count, 3)
        // Claude's arrangement op takes the order by name; an arrangement opened brings it back.
        func run(_ ops: [[String: Any]]) -> ClaudeOps.Report {
            ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "an arrangement in English order", "ops": ops],
                          name: "test", model: model)
        }
        let made = run([["op": "arrangement", "name": "Under each word", "interlinear": "english"], ["op": "open", "arrangement": "Under each word"]])
        XCTAssertTrue(made.problems.isEmpty, "\(made.problems)")
        XCTAssertEqual(model.actions.arrangement(named: "Under each word")?.setup.interlinearMode, .english)
        XCTAssertEqual(model.readerOptions.interlinearMode, .english)
        XCTAssertEqual(model.currentSetup.interlinearMode, .english)
        XCTAssertEqual(run([["op": "arrangement", "name": "Sideways", "interlinear": "sideways"]]).problems.count, 1)
        withExtendedLifetime(container) {}
    }

    // MARK: How long it takes

    /// A chapter sized like Romans 8 (39 verses, about 28 English and 25 Greek words each) and one
    /// like Psalm 119 (176 verses, about 16 English and 6 Hebrew words each): made-up words, every
    /// English word but the small ones linked. Off must cost nothing; English order is measured
    /// for the layout and for placing the columns (the text view's part).
    func testEnglishOrderLaysOutLargeChaptersQuickly() throws {
        for (name, verses, english, originals, hebrew, limit) in [("Romans-8-sized", 39, 28, 25, false, 250.0),
                                                                    ("Psalm-119-sized", 176, 16, 6, true, 400.0)] {
            let pool = ["amber", "river", "stone", "lantern", "meadow", "harvest", "quiet", "window", "garden", "bridge",
                        "morning", "copper", "willow", "candle", "orchard", "valley", "the", "of", "and", "summer"]
            var verseList: [Library.Verse] = []
            var words: [Int: [ReferenceData.Word]] = [:]
            var alignment = ChapterAlignment()
            for v in 1...verses {
                let text = (0..<english).map { pool[($0 * 7 + v) % pool.count] }.joined(separator: " ") + "."
                verseList.append(Library.Verse(number: v, text: text, missing: false))
                words[v] = (1...originals).map { p in
                    ReferenceData.Word(verse: v, position: p, language: hebrew ? "H" : "G", original: hebrew ? "דָּבָר\(p % 3)" : "λόγος\(p % 4)",
                                       translit: "word\(p)", gloss: "gloss", strong: "\(hebrew ? "H" : "G")\(1000 + p)",
                                       grammar: hebrew ? "HNcmsa" : "N-NSM", lemma: "lemma", lexicalGloss: "")
                }
                var links: [Int: NasbWords.Link] = [:]
                for i in 0..<english where !["the", "of", "and"].contains(pool[(i * 7 + v) % pool.count]) {
                    links[i] = NasbWords.Link(position: 1 + (i * originals) / english, strong: "x", method: .here)
                }
                alignment.verses[v] = links
            }
            let chapter = Library.Chapter(book: "Example", chapter: 1, sha256: "made-up", verses: verseList)
            var extras = ChapterExtras()
            extras.originals = ChapterOriginals(place: "Example 1", words: words, alignment: alignment)
            var off = extras
            off.originals = nil
            func time(_ work: () -> Void) -> Double {
                var samples: [Double] = []
                for _ in 0..<5 {
                    let began = ProcessInfo.processInfo.systemUptime
                    work()
                    samples.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
                }
                return samples.sorted()[2]
            }
            let plainTime = time { _ = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: off) }
            extras.reverseRows = ReverseRows()
            var laid: ChapterLayout?
            let englishTime = time { laid = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: extras) }
            let layout = try XCTUnwrap(laid)
            let cells = try XCTUnwrap(layout.interlinear).cells.count
            let storage = NSTextStorage(attributedString: layout.text)
            let manager = NSLayoutManager()
            let container = NSTextContainer(size: CGSize(width: 640, height: CGFloat.greatestFiniteMagnitude))
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            manager.ensureLayout(for: container)
            let placeTime = time { _ = InterlinearPlacement.make(layout.interlinear!, manager: manager, container: container, origin: .zero) }
            print("Reverse interlinear \(name): \(cells) columns; layout off \(String(format: "%.1f", plainTime)) ms, English order \(String(format: "%.1f", englishTime)) ms, placing \(String(format: "%.1f", placeTime)) ms")
            XCTAssertGreaterThan(cells, verses * originals / 2)
            XCTAssertLessThan(englishTime + placeTime, limit, "\(name) took too long")
        }
    }
}
