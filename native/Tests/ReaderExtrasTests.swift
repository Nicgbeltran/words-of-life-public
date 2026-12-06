import SQLite3
import XCTest

/// The grammar codes in words, as `tests/morphology.test.ts` checks the web app's reading of them.
final class MorphologyTests: XCTestCase {
    func testGreek() {
        XCTAssertEqual(Morphology.greek("V-AAI-3S"), .init(short: "aor act ind 3s", full: "verb, aorist active indicative, third person singular"))
        XCTAssertEqual(Morphology.greek("V-2AAI-3S").full, "verb, second aorist active indicative, third person singular")
        XCTAssertEqual(Morphology.greek("V-PAP-NSM").short, "pres act ptc nom sg masc")
        XCTAssertEqual(Morphology.greek("V-PAN").short, "pres act inf")
        XCTAssertEqual(Morphology.greek("V-AOI-2P-ATT").full, "verb, aorist passive deponent indicative, second person plural, Attic form")
        XCTAssertEqual(Morphology.greek("N-GSM-T"), .init(short: "noun gen sg masc title", full: "noun, genitive singular masculine, title"))
        XCTAssertEqual(Morphology.greek("P-1NS").full, "personal pronoun, first person, nominative singular")
        XCTAssertEqual(Morphology.greek("S-1SNSM").full, "possessive pronoun, first person singular, nominative singular masculine")
        XCTAssertEqual(Morphology.greek("N-PRI").full, "noun, proper name, indeclinable")
        XCTAssertEqual(Morphology.greek("CONJ + G1565=D-NSM").short, "conj + dem pron nom sg masc")
        XCTAssertEqual(Morphology.greek("ZZZ").short, "ZZZ")
    }

    func testHebrewAndAramaic() {
        XCTAssertEqual(Morphology.hebrew("HR/Ncfsa"), .init(short: "prep + noun fs abs", full: "preposition + noun, feminine singular absolute"))
        XCTAssertEqual(Morphology.hebrew("HVqp3ms"), .init(short: "qal perf 3ms", full: "verb, qal perfect, third person masculine singular"))
        XCTAssertEqual(Morphology.hebrew("Hc/Vqw3ms").short, "conj + qal consec impf 3ms")
        XCTAssertEqual(Morphology.hebrew("HVqrmsc/Sp1bs").short, "qal ptc ms cstr + sfx 1cs")
        XCTAssertEqual(Morphology.hebrew("HNpt").full, "proper name, a title or deity")
        XCTAssertEqual(Morphology.hebrew("HVNu3fs").full, "verb, niphal conjunctive imperfect, third person feminine singular")
        XCTAssertTrue(Morphology.hebrew("AVap3ms/Sp3ms").full.hasPrefix("Aramaic: verb, aphel perfect"))
        XCTAssertEqual(Morphology.hebrew("ANcmpd/Ta").short, "noun mp det + art")
        XCTAssertEqual(Morphology.hebrew("HPi//Tm").short, "interr pron | dem")
        XCTAssertEqual(Morphology.hebrew(""), .init(short: "", full: ""))
        XCTAssertEqual(Morphology.parsing("V-AAI-3S", hebrew: false).short, "aor act ind 3s")
    }
}

/// The reader with NASB's notes, italics and headings and the Greek under the text: every verse's
/// text stays exact (its pieces join to it), and selections and anchors map across what was added.
@MainActor
final class ChapterExtrasTests: XCTestCase {
    func chapter() throws -> Library.Chapter {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        return try XCTUnwrap(library.chapter("Example", 1))
    }

    func extras() -> ChapterExtras {
        // Verse 2 is "Another phrase of grace."; verse 4 "Grace and gracious words."
        var nasb = NasbChapter()
        nasb.verses[2] = NasbVerse(italics: [8..<14], notes: [NasbNote(offset: 8, letter: "a", text: "Lit *words*")])
        nasb.headings = [
            NasbHeading(verse: 1, at: 0, kind: .title, text: "A Song of Example.", italics: [2..<6],
                        notes: [NasbNote(offset: 7, letter: "a", text: "1 Chr 16:41")]),
            NasbHeading(verse: 1, at: 0, kind: .section, text: "The First Things"),
            NasbHeading(verse: 4, at: 10, kind: .section, text: "Begun Mid-verse"),
        ]
        var extras = ChapterExtras()
        extras.nasb = nasb
        extras.words = [2: [ReferenceData.Word(verse: 2, position: 1, language: "G", original: "λόγος", translit: "logos", gloss: "Word",
                                               strong: "G3056", grammar: "N-NSM", lemma: "λόγος", lexicalGloss: "word")]]
        extras.rows = InterlinearRows(translit: true, lemma: true, gloss: true, strong: true, parsing: true)
        return extras
    }

    /// A right-click on selected words (the Mac) puts their word study first in the menu, and
    /// leaves the menu alone without a selection or with nothing to offer.
    func testARightClickOnSelectedWordsOffersTheirStudyFirst() throws {
        let layout = ChapterLayout(chapter: try chapter(), marks: [], notes: [], fontSize: 20, dark: false, extras: extras())
        var asked: [AppModel.Selection] = [], opened = 0
        let coordinator = ChapterTextView.Coordinator()
        coordinator.parent = ChapterTextView(layout: layout, key: "test", onSelect: { _ in }, wordMenu: { selection in
            asked.append(selection)
            return [WordMenuItem(title: "Greek: λόγος") { opened += 1 }]
        })
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 800))
        view.textStorage?.setAttributedString(layout.text)
        let words = try XCTUnwrap(layout.textRanges(verse: 2, from: 8, to: 14).first)  // "phrase"
        view.setSelectedRange(words)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                     windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy", action: nil, keyEquivalent: "")
        let shown = try XCTUnwrap(coordinator.textView(view, menu: menu, for: event, at: words.location))
        XCTAssertEqual(shown.items.map(\.title), ["Greek: λόγος", "", "Copy"])
        XCTAssertEqual(asked.last?.start, 2)
        XCTAssertEqual(asked.last?.startOffset, 8)
        let item = try XCTUnwrap(shown.items.first)
        _ = (item.target as AnyObject?)?.perform(item.action)
        XCTAssertEqual(opened, 1)
        // No selection: the menu as it was.
        view.setSelectedRange(NSRange(location: words.location, length: 0))
        let plain = NSMenu()
        plain.addItem(withTitle: "Copy", action: nil, keyEquivalent: "")
        XCTAssertEqual(coordinator.textView(view, menu: plain, for: event, at: words.location)?.items.map(\.title), ["Copy"])
    }

    /// Poetry as lines (lane Data honest): a verse of poetry begins its own line, number first, each of
    /// its lines its own paragraph with the remainder hanging; its words and anchors are exactly as before,
    /// and the layout doesn't move when the notes are turned off.
    func testPoetryVersesAreSetAsLinesWithTheirWordsExact() throws {
        let chapter = try chapter()
        var poetry = extras()
        poetry.words = [:]
        poetry.nasb?.lines = [2: [0, 8]]  // "Another " / "phrase of grace."
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: poetry)
        let pieces = layout.textRanges(verse: 2, from: 0, to: 24)
        XCTAssertEqual(pieces.map { layout.text.attributedSubstring(from: $0).string }.joined(), "Another phrase of grace.")
        let phrase = try XCTUnwrap(layout.textRanges(verse: 2, from: 8, to: 14).first)
        XCTAssertEqual(layout.text.attributedSubstring(from: phrase).string, "phrase")
        let string = layout.text.string as NSString
        let first = try XCTUnwrap(pieces.first)
        let between = string.substring(with: NSRange(location: NSMaxRange(first), length: phrase.location - NSMaxRange(first)))
        XCTAssertTrue(between.hasPrefix("\n"), "a line break before the second line (and before its footnote letter): \(between.debugDescription)")
        // The verse's number begins its line: the paragraph holding "Another" starts with "2".
        let line = string.paragraphRange(for: NSRange(location: first.location, length: 0))
        XCTAssertTrue(string.substring(with: line).hasPrefix("2"), string.substring(with: line))
        let style = try XCTUnwrap(layout.text.attribute(.paragraphStyle, at: phrase.location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertGreaterThan(style.headIndent, 0, "a wrapped remainder hangs")
        // Prose after poetry (verse 4; 3 is missing in the example) doesn't hang.
        let four = try XCTUnwrap(layout.textRanges(verse: 4, from: 0, to: 1).first)
        let prose = try XCTUnwrap(layout.text.attribute(.paragraphStyle, at: four.location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(prose.headIndent, 0)
        // Notes off: the same lines.
        var plain = poetry
        plain.showNotes = false
        let quiet = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: plain)
        XCTAssertEqual(quiet.text.string.filter { $0 == "\n" }.count, layout.text.string.filter { $0 == "\n" }.count)
        // Without line data the chapter is prose, as before.
        var before = poetry
        before.nasb?.lines = [:]
        let prosePage = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: before)
        XCTAssertLessThan(prosePage.text.string.filter { $0 == "\n" }.count, layout.text.string.filter { $0 == "\n" }.count)
    }

    func testALineOfPoetryBreaksBeforeTheFootnoteLetterAtItsStart() {
        let note = NasbNote(offset: 4, letter: "a", text: "Or made up")
        XCTAssertEqual(NasbPieces.pieces(length: 10, italics: [], notes: [note], lines: [0, 4]),
                       [.text(0..<4, italic: false), .line, .note(note), .text(4..<10, italic: false)])
        XCTAssertEqual(NasbPieces.pieces(length: 10, italics: [], notes: [], lines: [0]), [.text(0..<10, italic: false)])
    }

    func testVersesStayExactAroundLettersHeadingsAndWords() throws {
        let chapter = try chapter()
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: extras())
        for verse in chapter.verses where !verse.missing {
            let pieces = layout.textRanges(verse: verse.number, from: 0, to: (verse.text as NSString).length)
            XCTAssertEqual(pieces.map { layout.text.attributedSubstring(from: $0).string }.joined(), verse.text, "verse \(verse.number)")
        }
        XCTAssertEqual(layout.verseSegments[2]?.count, 3)  // split at the letter and around the italics
        XCTAssertEqual(layout.verseSegments[4]?.count, 2)  // split by the heading begun mid-verse
        let string = layout.text.string
        XCTAssertTrue(string.contains("A Song aof Example."))  // the title, with its footnote letter before "of"
        XCTAssertTrue(string.contains("The First Things"))
        XCTAssertTrue(string.contains("Begun Mid-verse"))
        // Two letters (the title's and verse 2's) and one word open something (besides the verse numbers).
        let opening = layout.targets.filter { if case .verse = $0 { false } else { true } }
        XCTAssertTrue(layout.targets.contains(.verse(2)))
        XCTAssertEqual(opening, [.note(NasbNote(offset: 7, letter: "a", text: "1 Chr 16:41"), reference: "Example 1 title"),
                                        .note(NasbNote(offset: 8, letter: "a", text: "Lit *words*"), reference: "Example 1:2"),
                                        .word(strong: "G3056", original: "λόγος", verse: 2, position: 1)])  // with its place, for the study
        // The italic words are drawn italic, without changing the text.
        let phrase = try XCTUnwrap(layout.textRanges(verse: 2, from: 8, to: 14).first)
        let font = try XCTUnwrap(layout.text.attribute(.font, at: phrase.location, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.italic))
        XCTAssertEqual(layout.text.attributedSubstring(from: phrase).string, "phrase")
        // A click finds the letter's target.
        let letterIndex = (string as NSString).range(of: "Another a").location
        XCTAssertNotEqual(letterIndex, NSNotFound)
        XCTAssertEqual(layout.target(at: letterIndex + "Another ".utf16.count), opening[1])
    }

    func testSelectionsAndAnchorsMapAcrossTheAdditions() throws {
        let chapter = try chapter()
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: extras())
        // Selecting "Another phrase" in the text view covers the letter between; the selection is the words.
        let start = try XCTUnwrap(layout.location(verse: 2, offset: 0, end: false))
        let end = try XCTUnwrap(layout.location(verse: 2, offset: 14, end: true))
        let selection = try XCTUnwrap(layout.selection(for: NSRange(location: start, length: end - start)))
        XCTAssertEqual([selection.start, selection.end, selection.startOffset, selection.endOffset], [2, 2, 0, 14])
        // An anchor across the letter draws on the words only, in two pieces.
        let anchor = Anchor(book: "Example", chapter: 1, start: 2, end: 2, sourceHash: chapter.sha256, quote: "Another phrase",
                            startOffset: 0, endOffset: 14)
        XCTAssertEqual(layout.ranges(anchor).map { layout.text.attributedSubstring(from: $0).string }, ["Another ", "phrase"])
        // Across verse 4's mid-verse heading: from "Grace" to the end.
        let whole = try XCTUnwrap(layout.range(of: AppModel.Selection(start: 4, end: 4, startOffset: nil, endOffset: nil)))
        XCTAssertTrue(layout.text.attributedSubstring(from: whole).string.contains("Begun Mid-verse"))
        let back = try XCTUnwrap(layout.selection(for: whole))
        XCTAssertEqual([back.start, back.end], [4, 4])
        XCTAssertNil(back.startOffset)  // the whole verse
        // A selection of only a heading is no selection.
        let heading = (layout.text.string as NSString).range(of: "The First Things")
        XCTAssertNil(layout.selection(for: heading))
    }

    func testAnotherTranslationUnderEachVerse() throws {
        let chapter = try chapter()
        var beside = ChapterExtras()
        beside.beside = OpenLibrary.BesideText(id: "LXX", name: "Brenton’s Septuagint", short: "LXX",
                                               verses: [2: "Other words for two.", 4: "Four, otherwise."], labels: [4: "Example 1:5"])
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: beside)
        let string = layout.text.string as NSString
        // Under its verse, in a line of its own, with the name (and the Septuagint's own reference).
        XCTAssertTrue(string.contains("\nLXX  Other words for two.\n"))
        XCTAssertTrue(string.contains("\nLXX Example 1:5  Four, otherwise.\n"))
        XCTAssertLessThan(string.range(of: "Another phrase").location, string.range(of: "Other words for two.").location)
        XCTAssertLessThan(string.range(of: "Other words for two.").location, string.range(of: "Grace and gracious").location)
        // NASB95's words stay exact, and the other translation's are never part of a selection.
        for verse in chapter.verses where !verse.missing {
            let pieces = layout.textRanges(verse: verse.number, from: 0, to: (verse.text as NSString).length)
            XCTAssertEqual(pieces.map { layout.text.attributedSubstring(from: $0).string }.joined(), verse.text)
        }
        XCTAssertNil(layout.selection(for: string.range(of: "Other words for two.")))
        let across = NSRange(location: string.range(of: "Another").location, length: NSMaxRange(string.range(of: "Grace")) - string.range(of: "Another").location)
        let selection = try XCTUnwrap(layout.selection(for: across))
        XCTAssertEqual([selection.start, selection.end], [2, 4])
    }

    func testWithoutExtrasTheReaderIsAsBefore() throws {
        let chapter = try chapter()
        let plain = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false)
        var off = extras()
        off.showNotes = false
        off.showHeadings = false
        off.words = [:]
        let quiet = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: off)
        // Only the psalm's title stays (NASB's text); no letters, no section headings, no words.
        XCTAssertEqual(quiet.text.string, "A Song of Example.\n" + plain.text.string)
        XCTAssertTrue(quiet.targets.allSatisfy { if case .verse = $0 { true } else { false } })  // only the verse numbers
    }
}

/// `nasb95-notes.sqlite3` (scripts/nasb95_ebook.py notes) and the chapter's words, read natively.
final class NasbFileTests: XCTestCase {
    func testChapterNotesOnlyForTheTextTheyWereReadAgainst() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-nasb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "nasb95-notes.sqlite3").path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE chapters(book TEXT, chapter INTEGER, hash TEXT);
            CREATE TABLE italics(book TEXT, chapter INTEGER, verse INTEGER, start INTEGER, "end" INTEGER);
            CREATE TABLE notes(book TEXT, chapter INTEGER, verse INTEGER, "offset" INTEGER, letter TEXT, text TEXT);
            CREATE TABLE headings(book TEXT, chapter INTEGER, verse INTEGER, "at" INTEGER, position INTEGER, kind TEXT, text TEXT,
              italics TEXT, notes TEXT);
            INSERT INTO chapters VALUES('Psalms',3,'abc');
            INSERT INTO italics VALUES('Psalms',3,2,4,8);
            INSERT INTO notes VALUES('Psalms',3,2,9,'a','Or *to*');
            INSERT INTO headings VALUES('Psalms',3,1,0,0,'section','Morning Prayer','[]','[]'),
              ('Psalms',3,1,0,1,'title','A Psalm of David.','[[2,7]]','[{"offset":2,"letter":"a","text":"2 Sam 15"}]');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let data = ReferenceData(folder: folder)
        XCTAssertTrue(data.hasNasbNotes)
        let found = try XCTUnwrap(data.nasb(book: "Psalms", chapter: 3, hash: "abc"))
        XCTAssertEqual(found.verses[2], NasbVerse(italics: [4..<8], notes: [NasbNote(offset: 9, letter: "a", text: "Or *to*")]))
        XCTAssertEqual(found.headings.map(\.kind), [.section, .title])
        XCTAssertEqual(found.headings[1].italics, [2..<7])
        XCTAssertEqual(found.headings[1].notes, [NasbNote(offset: 2, letter: "a", text: "2 Sam 15")])
        // Another text (a chapter changed since): nothing, so no letter lands on the wrong word.
        XCTAssertNil(data.nasb(book: "Psalms", chapter: 3, hash: "changed"))
        XCTAssertEqual(NasbPieces.meanings("Lit *hour*"), ["Lit = literally"])
        XCTAssertEqual(NasbPieces.meanings("Early mss do not contain this v"), ["ms(s) = manuscript(s)", "v = verse"])
    }
}

/// Opt-in, to see real chapters without launching the app (whose preferences a debug run would
/// share): `TEST_RUNNER_WOL_RENDER_DIR=<dir> xcodebuild test …` lays out chapters from the vault with
/// every reader view on, from the web app's data folder (both read only), and writes PNGs and a
/// summary there. Skipped otherwise.
@MainActor
final class RealChapterRenderTests: XCTestCase {
    func testRenderRealChapters() throws {
        guard let dir = ProcessInfo.processInfo.environment["WOL_RENDER_DIR"] else { throw XCTSkip("WOL_RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let reference = ReferenceData()
        let library = try Library.inMemory()
        var summary: [String] = []
        for file in ["19 Psalms/Psalms 003.md", "19 Psalms/Psalms 042.md", "01 Genesis/Genesis 35.md", "43 John/John 01.md", "40 Matthew/Matthew 18.md"] {
            let data = try Data(contentsOf: ScriptureImport.vault.appending(path: file))
            let parsed = try XCTUnwrap(ScriptureParser.parse(data))
            try library.add(parsed)
            let chapter = try XCTUnwrap(library.chapter(parsed.book, parsed.chapter))
            var extras = ChapterExtras()
            extras.nasb = reference.nasb(book: chapter.book, chapter: chapter.chapter, hash: chapter.sha256)
            extras.words = reference.chapterWords(book: chapter.book, chapter: chapter.chapter)
            extras.rows = InterlinearRows(translit: true, lemma: false, gloss: true, strong: false, parsing: true)
            let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: extras)
            let exact = chapter.verses.filter { !$0.missing }.allSatisfy { v in
                layout.textRanges(verse: v.number, from: 0, to: (v.text as NSString).length)
                    .map { layout.text.attributedSubstring(from: $0).string }.joined() == v.text
            }
            XCTAssertTrue(exact, "\(chapter.book) \(chapter.chapter)")
            let letters = layout.targets.filter { if case .note = $0 { true } else { false } }.count
            summary.append("\(chapter.book) \(chapter.chapter): notes file \(extras.nasb == nil ? "missing or stale" : "current"), verses exact \(exact), "
                           + "headings \(extras.nasb?.headings.count ?? 0), letters \(letters), words \(layout.targets.count - letters)")
            var notesOnly = extras
            notesOnly.words = [:]
            let plain = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, extras: notesOnly)
            for (name, drawn) in [("", layout), ("-notes", plain)] {
                let bounds = drawn.text.boundingRect(with: CGSize(width: 660, height: 100_000), options: [.usesLineFragmentOrigin])
                let image = NSImage(size: NSSize(width: 700, height: min(9000, ceil(bounds.height) + 48)), flipped: true) { rect in
                    NSColor.white.setFill()
                    rect.fill()
                    drawn.text.draw(with: rect.insetBy(dx: 20, dy: 24), options: [.usesLineFragmentOrigin])
                    return true
                }
                if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try png.write(to: out.appending(path: "\(chapter.book)-\(chapter.chapter)\(name).png"))
                }
            }
        }
        try summary.joined(separator: "\n").write(to: out.appending(path: "summary.txt"), atomically: true, encoding: .utf8)
    }
}
