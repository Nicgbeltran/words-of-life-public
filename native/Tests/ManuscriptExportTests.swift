import XCTest

// Lane w1-writing: a manuscript's Markdown, print HTML and Word (.docx) exports. Invented sources.

final class ManuscriptExportTests: XCTestCase {
    let source = ClippingSource(kind: "article", resource: "library:invented", title: "Made-up Dictionary", author: "A. Writer", place: "An Entry", key: "ENTRY")
    func note(_ key: String, _ words: String) -> ManuscriptFootnote { ManuscriptFootnote(key: key, words: words, source: source) }
    var body: String { "# First part\n\nA **bold** and *italic* line “quoted”[^b].\n\n> A block quote[^a]\n\n## Under it\n\nMore[^b] text." }
    var notes: [ManuscriptFootnote] { [note("a", "block"), note("b", "quoted")] }

    func testMarkdownNumbersFootnotesInOrderOfFirstUseWithDefinitions() {
        let md = ManuscriptExport.markdown(title: "Essay", body: body, footnotes: notes)
        XCTAssertTrue(md.hasPrefix("# Essay\n\n# First part"))
        XCTAssertTrue(md.contains("“quoted”[^1]."))
        XCTAssertTrue(md.contains("> A block quote[^2]"))
        XCTAssertTrue(md.contains("More[^1] text."))
        XCTAssertTrue(md.contains("[^1]: A. Writer, *Made-up Dictionary*, An Entry\n[^2]: A. Writer, *Made-up Dictionary*, An Entry"))
        XCTAssertFalse(md.contains("Lockman"), "no NASB95 footnote, no notice")
    }

    func testTheNoticeComesOnlyWithANASB95Footnote() {
        let anchor = Anchor(book: "Example", chapter: 1, start: 2, end: 2, sourceHash: "h", quote: "Another phrase of grace.", startOffset: 0, endOffset: 24)
        let verse = ManuscriptFootnote(key: "v", words: "Another phrase of grace.",
                                       source: ClippingSource(resource: "NASB95", title: "NASB95", place: "Example 1:2", anchor: anchor))
        let md = ManuscriptExport.markdown(title: "T", body: "“Another phrase of grace.”[^v]", footnotes: [verse])
        XCTAssertTrue(md.contains("[^1]: Example 1:2 (NASB95)"))
        XCTAssertTrue(md.contains(StudyDocument.copyright))
        XCTAssertTrue(ManuscriptExport.html(title: "T", body: "x[^v]", footnotes: [verse]).contains("Lockman"))
    }

    func testHTMLHasHeadingsQuotesSuperscriptsAndAFootnotesList() {
        let html = ManuscriptExport.html(title: "Essay <1>", body: body, footnotes: notes)
        XCTAssertTrue(html.contains("<h1>Essay &lt;1&gt;</h1>"))
        XCTAssertTrue(html.contains("<h2>First part</h2>"))
        XCTAssertTrue(html.contains("<b>bold</b>") && html.contains("<i>italic</i>"))
        XCTAssertTrue(html.contains("<blockquote>A block quote<sup>2</sup></blockquote>"))
        XCTAssertTrue(html.contains("<h2>Footnotes</h2>"))
        XCTAssertFalse(html.contains(">Notes<"))
        XCTAssertEqual(html.components(separatedBy: "<li>").count - 1, 2)
    }

    func testRunsReadBoldItalicAndMarkers() {
        let runs = ManuscriptExport.runs("a **b** *c* d[^x]", numbers: ["x": 4])
        XCTAssertEqual(runs.map(\.text), ["a ", "b", " ", "c", " d", ""])
        XCTAssertEqual(runs.map(\.bold), [false, true, false, false, false, false])
        XCTAssertEqual(runs[3].italic, true)
        XCTAssertEqual(runs.last?.footnote, 4)
    }

    func testDocxIsAValidZipWithWordFootnotesAndHeadingsThatTextutilReads() throws {
        let data = ManuscriptExport.docx(title: "Essay", body: body, footnotes: notes, date: Date(timeIntervalSince1970: 1_800_000_000))
        let dir = FileManager.default.temporaryDirectory.appending(path: "docx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "essay.docx")
        try data.write(to: file)
        XCTAssertEqual(try run("/usr/bin/unzip", ["-t", file.path]).status, 0, "unzip -t")
        let parts = Dictionary(uniqueKeysWithValues: ManuscriptExport.docxParts(title: "Essay", body: body, footnotes: notes).map { ($0.0, String(decoding: $0.1, as: UTF8.self)) })
        let document = try XCTUnwrap(parts["word/document.xml"]), footnotes = try XCTUnwrap(parts["word/footnotes.xml"])
        XCTAssertEqual(document.components(separatedBy: "<w:footnoteReference ").count - 1, 3)
        XCTAssertEqual(footnotes.components(separatedBy: "<w:footnote ").count - 1, 4, "two separators and two footnotes")
        XCTAssertEqual(footnotes.components(separatedBy: "<w:footnoteRef/>").count - 1, 2)
        XCTAssertTrue(document.contains("w:val=\"Heading1\"") && document.contains("w:val=\"Heading2\"") && document.contains("w:val=\"Quote\""))
        XCTAssertTrue(footnotes.contains("<w:i/>"), "the work in italics")
        let text = try run("/usr/bin/textutil", ["-convert", "txt", "-stdout", file.path])
        XCTAssertEqual(text.status, 0)
        XCTAssertTrue(text.output.contains("First part"), text.output)
        XCTAssertTrue(text.output.contains("A block quote"), text.output)
    }

    func testCRC32MatchesTheKnownValue() {
        XCTAssertEqual(StoredZip.crc32(Data("The quick brown fox jumps over the lazy dog".utf8)), 0x414FA339)
    }

    private func run(_ tool: String, _ args: [String]) throws -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        try p.run()
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: out, as: UTF8.self))
    }

    /// Review nits: a lone * stays a star (italic only with a closing one), and XML 1.0's forbidden
    /// control characters (pasted from PDFs) are taken out so Word opens the file.
    func testALoneStarStaysAndControlCharactersAreDropped() {
        XCTAssertEqual(ManuscriptExport.runs("5 * 3", numbers: [:]), [ManuscriptExport.Run(text: "5 * 3")])
        XCTAssertEqual(ManuscriptExport.runs("5 * 3 is *fifteen*", numbers: [:]),
                       [ManuscriptExport.Run(text: "5 * 3 is "), ManuscriptExport.Run(text: "fifteen", italic: true)])
        XCTAssertEqual(ManuscriptExport.runs("**bold** * alone", numbers: [:]),
                       [ManuscriptExport.Run(text: "bold", bold: true), ManuscriptExport.Run(text: " * alone")])
        XCTAssertEqual(ManuscriptExport.xml("a\u{0001}b\u{000B}c\td\u{001F}<"), "abc\td&lt;")
    }
}
