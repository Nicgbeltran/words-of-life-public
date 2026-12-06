import XCTest

/// The page's look (ReadingLook.swift, decision 62): small capitals drawn without changing a letter,
/// the chapter's numeral at its first verse, and the choices kept on this device.
@MainActor
final class ReadingLookTests: XCTestCase {
    private func small(_ words: String) -> [String] {
        ReadingStyle.smallCapitalRanges(in: words).map { (words as NSString).substring(with: $0) }
    }

    func testTheDivineNameKeepsItsCapital() {
        XCTAssertEqual(small("Then the LORD spoke, and the LORD’S word stood."), ["ORD", "ORD’S"])
        XCTAssertEqual(small("Hear, O Lord GOD, my plea."), ["OD"])
    }

    func testAQuotationInCapitalsIsSmallFromItsSecondLetter() {
        // A quotation's first word keeps its capital; the run goes on across commas and single capitals.
        XCTAssertEqual(small("He said, ‘WE WILL GO UP, AND I WILL SING TO GOD.’ So they went."),
                       ["E", "WILL", "GO", "UP", "AND", "WILL", "SING", "TO", "OD"])
        // After a single capital the run is already going: "I" stays, the rest is small.
        XCTAssertEqual(small("“I SAY WHAT I SAY”"), ["SAY", "WHAT", "SAY"])
        // A word of capitals mid-sentence, not starting a quotation, is small throughout.
        XCTAssertEqual(small("written over him, THE KING HERE"), ["THE", "KING", "HERE"])
        // A single capital inside the run is small too, but "I" and "O" stay capitals.
        XCTAssertEqual(small("“YOU WILL NOT STRIKE A STONE, O MY SOUL”"),
                       ["OU", "WILL", "NOT", "STRIKE", "A", "STONE", "MY", "SOUL"])
    }

    func testOrdinaryWordsAreLeftAlone() {
        XCTAssertEqual(small("I am the one; A word, O people."), [])
        XCTAssertEqual(small("Grace and gracious words."), [])
    }

    func testTheFaceThatComesWithTheAppIsItself() {
        // Source Serif 4 (lane Olive): its four files are in the bundle and each style is the real
        // face, never the Charter it falls back to when a file is missing.
        var look = ReadingStyle()
        look.face = .sourceSerif
        XCTAssertEqual(ReadingFonts.found, 4)
        XCTAssertEqual(look.font(20).fontName, "SourceSerif4-Regular")
        XCTAssertEqual(look.font(20, italic: true).fontName, "SourceSerif4-It")
        XCTAssertEqual(look.font(20, bold: true).fontName, "SourceSerif4-Bold")
        XCTAssertEqual(look.font(20, italic: true, bold: true).fontName, "SourceSerif4-BoldIt")
        XCTAssertEqual(look.font(20).familyName, ReadingStyle.Face.sourceSerif.family)
        // Its licence travels with it.
        XCTAssertNotNil(Bundle(for: ReadingLookTests.self).url(forResource: "SourceSerif4-LICENSE", withExtension: "md"))
        // The faces the system gives are as they were, Charter first.
        XCTAssertEqual(ReadingStyle.Face.allCases, [.charter, .iowan, .athelas, .baskerville, .palatino, .sourceSerif])
        XCTAssertEqual(ReadingStyle().face, .charter)
    }

    func testTheChapterBeginsWithItsNumeralAndItsWordsStayExact() throws {
        let library = try Library.inMemory()
        let source = exampleSource.replacingOccurrences(of: "Another phrase of grace.", with: "Another phrase of the LORD.")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(source.utf8))))
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        for face in ReadingStyle.Face.allCases {
            var look = ReadingStyle()
            look.face = face
            let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false, look: look)
            // The chapter's number stands where verse 1's would, and selects verse 1.
            XCTAssertTrue(layout.text.string.hasPrefix("1\u{00a0}First phrase"))
            XCTAssertEqual(layout.target(at: 0), .verse(1))
            for verse in chapter.verses where !verse.missing {
                let pieces = layout.textRanges(verse: verse.number, from: 0, to: (verse.text as NSString).length)
                XCTAssertEqual(pieces.map { layout.text.attributedSubstring(from: $0).string }.joined(), verse.text, "\(face) verse \(verse.number)")
            }
            // "ORD" of LORD is drawn smaller (or in the face's own small capitals), the L as it was.
            let lord = (layout.text.string as NSString).range(of: "LORD")
            let capital = try XCTUnwrap(layout.text.attribute(.font, at: lord.location, effectiveRange: nil) as? NSFont)
            let rest = try XCTUnwrap(layout.text.attribute(.font, at: lord.location + 1, effectiveRange: nil) as? NSFont)
            XCTAssertEqual(capital.pointSize, 20)
            if face.smallCaps {
                XCTAssertNotNil(rest.fontDescriptor.object(forKey: .featureSettings), "\(face)")
                XCTAssertEqual(rest.pointSize, 20)
            } else {
                XCTAssertLessThan(rest.pointSize, 20, "\(face)")
            }
        }
    }

    func testEveryLineIsOneHeightAndTheFaceIsUsed() throws {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        var look = ReadingStyle()
        look.spacing = .open
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: true, look: look)
        let start = try XCTUnwrap(layout.textRanges(verse: 2, from: 0, to: 7).first)
        let paragraph = try XCTUnwrap(layout.text.attribute(.paragraphStyle, at: start.location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(paragraph.minimumLineHeight, (20 * ReadingStyle.Spacing.open.lineHeight).rounded())
        XCTAssertEqual(paragraph.maximumLineHeight, paragraph.minimumLineHeight)
        let font = try XCTUnwrap(layout.text.attribute(.font, at: start.location, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(font.familyName, "Charter")
        let ink = try XCTUnwrap(layout.text.attribute(.foregroundColor, at: start.location, effectiveRange: nil) as? NSColor)
        XCTAssertEqual(ink, NSColor(hex: ReadingPalette.dark.ink))
    }

    func testPrintedPagesAreInTheChosenFace() {
        // Charter unless this device chose another; Palatino where the face is missing.
        let face = UserDefaults.standard.string(forKey: "readingFace").flatMap(ReadingStyle.Face.init(rawValue:)) ?? .charter
        XCTAssertEqual(ReadingStyle.printFontFamily, "'\(face.family)',Palatino,serif")
    }

    func testTheChoicesAreKeptAndAWideLineIsMeasured() {
        let defaults = UserDefaults(suiteName: "wol-look-\(UUID().uuidString)")!
        let look = ReadingLook(defaults: defaults)
        XCTAssertEqual(look.appearance, .white)  // white at first, whatever the device is set to
        XCTAssertEqual(look.style, .standard)
        look.style.face = .iowan
        look.style.measure = .full
        let again = ReadingLook(defaults: defaults)
        XCTAssertEqual(again.style.face, .iowan)
        XCTAssertNil(again.style.measure(for: 20))
        XCTAssertEqual(ReadingStyle().measure(for: 20), 680)
        XCTAssertNotEqual(again.style.key, ReadingStyle.standard.key)
    }
}
