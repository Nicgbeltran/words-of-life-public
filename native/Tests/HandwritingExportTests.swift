import PDFKit
import SwiftData
import UniformTypeIdentifiers
import XCTest

/// Handwriting exported as Letter or A4 pages, one zoomable PDF page, or a picture
/// (HandwritingExport.swift; the author, 2026-10-07).
@MainActor
final class HandwritingExportTests: XCTestCase {
    typealias Export = HandwritingExport

    /// A line of writing: a few strokes across the page, about 20 units tall.
    func line(at y: Double) -> [DrawingData.Stroke] {
        [DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, y, 0.5], [450, y + 18, 0.6]]),
         DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: [[500, y + 18, 0.5], [880, y, 0.5]])]
    }

    /// A sermon page: lines of writing every 50 units from 200 to near the foot of a 4000-unit page.
    func sermonPage(lines: Int = 70) -> DrawingData {
        DrawingData(height: 4000, paper: "lined", strokes: (0..<lines).flatMap { line(at: 200 + Double($0) * 50) })
    }

    func source(_ drawings: [DrawingData], title: String = "Romans 8:28–30") -> Export.Source {
        Export.Source(title: title, subtitle: "Sunday 5 October 2026", drawings: drawings)
    }

    /// On Letter paper a long page fills the width and runs on to more sheets, each cut in the
    /// space between two lines of writing, so no line is cut in two; and every part of the page's
    /// writing is on a sheet, in order, once.
    func testLetterPagesBreakBetweenLines() {
        let page = sermonPage()
        var o = Export.Options()
        o.format = .letter
        let sheets = Export.sheets([page], options: o)
        XCTAssertGreaterThan(sheets.count, 2)
        let spans = page.strokes.compactMap(DrawingPreview.bounds(of:)).map { $0.minY...$0.maxY }
        let parts = sheets.map { $0.placements[0].region }
        for (a, b) in zip(parts, parts.dropFirst()) {
            XCTAssertEqual(a.maxY, b.minY, accuracy: 0.001, "the sheets follow on")
            XCTAssertFalse(spans.contains { $0.lowerBound < a.maxY && $0.upperBound > a.maxY }, "a cut at \(a.maxY) goes through a line")
        }
        // Trimmed: from just above the first line to just below the last, the page's full width.
        let ink = DrawingPreview.inkBounds(page)!
        XCTAssertEqual(parts.first!.minY, ink.minY - Export.trimMargin, accuracy: 0.001)
        XCTAssertEqual(parts.last!.maxY, ink.maxY + Export.trimMargin, accuracy: 0.001)
        XCTAssertEqual(parts[0].minX, 0)
        XCTAssertEqual(parts[0].width, 1000)
        for sheet in sheets {
            XCTAssertEqual(sheet.size, CGSize(width: 612, height: 792))
            let frame = sheet.placements[0].frame
            XCTAssertEqual(frame.width, 612 - 2 * Export.margin, accuracy: 0.001, "the paper's width, inside its margins")
            XCTAssertLessThanOrEqual(frame.maxY, 792 - Export.margin - Export.footerHeight + 0.5, "above the page number")
            XCTAssertGreaterThan(frame.height, (792 - 2 * Export.margin - Export.headingHeight - Export.footerHeight) * Export.leastFill - 1)
        }
        // Landscape and A4 change the sheet; one sheet each shrinks the page onto a single sheet.
        o.landscape = true
        XCTAssertEqual(Export.sheets([page], options: o).first?.size, CGSize(width: 792, height: 612))
        o.format = .a4
        o.landscape = false
        XCTAssertEqual(Export.sheets([page], options: o).first!.size.width, 595.28, accuracy: 0.01)
        o.fit = .sheet
        let one = Export.sheets([page, page], options: o)
        XCTAssertEqual(one.count, 2, "each page of handwriting on its own sheet")
        XCTAssertEqual(one[0].placements[0].region, parts.first!.union(parts.last!))
        XCTAssertLessThanOrEqual(one[0].placements[0].frame.maxY, 841.89 - Export.margin)
    }

    /// The last few lines of a page aren't left alone on a sheet: the page shrinks a little (not
    /// past `shrinks`' last) to fit one sheet fewer, centred on the paper.
    func testAFewLinesOverDontTakeASheet() {
        var o = Export.Options()
        o.format = .letter
        // A sheet holds about 1248 units of a page 1000 wide: 26 lines (about 1330) are just over.
        let page = DrawingData(height: 2000, paper: "lined", strokes: (0..<26).flatMap { line(at: 100 + Double($0) * 50) })
        let sheets = Export.sheets([page], options: o)
        XCTAssertEqual(sheets.count, 1)
        let frame = sheets[0].placements[0].frame
        XCTAssertLessThan(frame.width, 612 - 2 * Export.margin)
        XCTAssertGreaterThanOrEqual(frame.width, (612 - 2 * Export.margin) * Export.shrinks.last! - 0.01)
        XCTAssertEqual(frame.midX, 306, accuracy: 0.01)
        // Much more than a sheet still runs on, at the paper's width.
        let long = DrawingData(height: 3000, paper: "lined", strokes: (0..<40).flatMap { line(at: 100 + Double($0) * 50) })
        let two = Export.sheets([long], options: o)
        XCTAssertEqual(two.count, 2)
        XCTAssertEqual(two[0].placements[0].frame.width, 612 - 2 * Export.margin, accuracy: 0.01)
    }

    /// Writing with no space in it (a line down the page) is cut straight across at the sheet's foot.
    func testWritingWithNoSpaceIsCutAcross() {
        let page = DrawingData(height: 3000, paper: "plain",
                               strokes: [DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[500, 10, 0.5], [510, 2990, 0.5]])])
        let region = Export.region(page, trim: false)
        let cuts = Export.cuts(page, region: region, slice: 1000)
        XCTAssertEqual(cuts.map(\.upperBound), [1000, 2000, 3000])
        XCTAssertEqual(cuts.first?.lowerBound, 0)
    }

    /// Trimming leaves out the blank paper but keeps the usual page's width about the writing, so a
    /// few words in a corner aren't blown up; a page with room added at the side is trimmed to it.
    func testTrimKeepsAPagesWidth() {
        let few = DrawingData(height: 2000, paper: "plain", strokes: line(at: 1500).prefix(1).map { $0 })
        let r = Export.region(few, trim: true)
        XCTAssertEqual(r.width, 1000)
        XCTAssertEqual(r.minY, 1500 - 2 - Export.trimMargin, accuracy: 0.001)
        XCTAssertEqual(Export.region(few, trim: false), CGRect(x: 0, y: 0, width: 1000, height: 2000))
        var wide = few
        wide.width = 3000
        wide.strokes = DrawingFormat.shifted(few.strokes, dx: 1800, dy: 0)
        let w = Export.region(wide, trim: true)
        XCTAssertEqual(w.width, 1000, "the usual width, not the whole 3000")
        XCTAssertTrue(w.contains(DrawingPreview.inkBounds(wide)!))
        // A blank page is exported whole.
        XCTAssertEqual(Export.region(DrawingData(height: 1400, paper: "lined", strokes: []), trim: true).height, 1400)
    }

    /// The PDF has a sheet for each laid out, on Letter paper, drawn as lines and text rather than a
    /// picture of them (so it's sharp at any zoom), with its heading as words a reader can find.
    func testThePDFIsDrawnAsLines() throws {
        let box = DrawingData.Text(x: 120, y: 120, width: 600, size: 28, color: "ink", text: "Held by God")
        var page = sermonPage(lines: 40)
        page.texts = [box]
        var o = Export.Options()
        o.format = .letter
        let s = source([page])
        let data = try Export.file(s, options: o)
        XCTAssertTrue(data.starts(with: Array("%PDF".utf8)))
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(document.pageCount, Export.sheets([page], options: o).count)
        let first = try XCTUnwrap(document.page(at: 0))
        XCTAssertEqual(first.bounds(for: .mediaBox).size, CGSize(width: 612, height: 792))
        let words = first.string ?? ""
        XCTAssertTrue(words.contains("Romans 8"), "the heading is text: \(words)")
        XCTAssertTrue(words.contains("Held by God"), "a text box's words stay words")
        XCTAssertTrue(words.contains("1 of \(document.pageCount)"))
        XCTAssertEqual(document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, "Romans 8:28–30")
        for i in 0..<document.pageCount {
            XCTAssertEqual(images(on: try XCTUnwrap(document.page(at: i)?.pageRef)), 0, "sheet \(i + 1) holds a picture, not lines")
        }
        // Each sheet carries only the strokes that reach into it.
        XCTAssertLessThan(data.count, 600_000)
    }

    /// A long sermon's pages are drawn on a worker: the main actor, which answers taps and the
    /// Pencil, stays free while the file is made, and the file is the one made in place
    /// (wol-1015-handwriting-export-main-thread: the export sheet drew it on the main actor).
    func testTheFileIsMadeOffTheMainActor() async throws {
        let s = source([sermonPage(), sermonPage(lines: 30)])
        for format in Export.Format.allCases {
            var o = Export.Options()
            o.format = format
            let began = expectation(description: "\(format) drawing began")
            let gate = DispatchSemaphore(value: 0)
            let making = Task { try await Export.make(s, options: o) {
                XCTAssertFalse(Thread.isMainThread, "\(format): the drawing held the main actor")
                began.fulfill()
                _ = gate.wait(timeout: .now() + 3)
            } }
            await fulfillment(of: [began], timeout: 2)
            // This actor answers while the drawing is held on its worker.
            let answered = await Task { @MainActor in true }.value
            XCTAssertTrue(answered)
            gate.signal()
            let data = try await making.value
            if format.isPDF {
                let document = try XCTUnwrap(PDFDocument(data: data))
                XCTAssertEqual(document.pageCount, Export.sheets(s.drawings, options: o).count)
                XCTAssertTrue((document.page(at: 0)?.string ?? "").contains("Romans 8"), "\(format): the heading is words")
            } else {
                let image = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
                let sheet = try XCTUnwrap(Export.sheets(s.drawings, options: o).first)
                XCTAssertEqual(image.width, Export.pixelSize(sheet.size, sharpness: o.sharpness).width)
            }
        }
    }

    /// A file keeps the choices it was made with: while a long PDF is drawn the sheet's choices may
    /// change (Picture, another orientation), and Save… must still save it as a PDF, Print… on its
    /// own paper (wol-1015-export-sheet-options-race: the sheet saved under the format picked since).
    func testAMadeFileKeepsTheChoicesItWasMadeWith() async throws {
        let s = source([sermonPage(), sermonPage(lines: 30)])
        var o = Export.Options()
        o.format = .letter
        o.landscape = true
        let chosen = o
        let began = expectation(description: "drawing began")
        let gate = DispatchSemaphore(value: 0)
        let making = Task { try await Export.prepared(s, options: chosen) {
            began.fulfill()
            _ = gate.wait(timeout: .now() + 3)
        } }
        await fulfillment(of: [began], timeout: 2)
        o.format = .picture  // the sheet's choices, changed while the PDF is drawn
        o.landscape = false
        gate.signal()
        let made = try await making.value
        XCTAssertTrue(made.data.starts(with: Array("%PDF".utf8)))
        XCTAssertEqual(made.options.format, .letter)
        XCTAssertTrue(made.options.landscape)
        let document = HandwritingFileDocument(made)
        XCTAssertEqual(document.contentType, .pdf, "a PDF saved under the picture's kind")
        XCTAssertEqual(document.data, made.data)
        XCTAssertNotEqual(o.format.contentType, document.contentType)
        var picture = Export.Options()
        picture.format = .picture
        let png = HandwritingFileDocument(try await Export.prepared(s, options: picture))
        XCTAssertEqual(png.contentType, .png)
        XCTAssertTrue(png.data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    /// One page to zoom: each page of handwriting whole at its own size (a point a unit), under its heading.
    func testOnePagePDFIsThePagesOwnSize() throws {
        var o = Export.Options()
        o.format = .onePage
        o.trim = false
        let a = sermonPage(lines: 10), b = DrawingData(width: 1300, height: 900, paper: "grid", strokes: line(at: 300))
        let document = try XCTUnwrap(PDFDocument(data: try Export.file(source([a, b]), options: o)))
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 1000, height: 4000 + Export.bandHeight))
        XCTAssertEqual(document.page(at: 1)?.bounds(for: .mediaBox).size, CGSize(width: 1300, height: 900 + Export.bandHeight))
        o.heading = false
        let bare = try XCTUnwrap(PDFDocument(data: try Export.file(source([b]), options: o)))
        XCTAssertEqual(bare.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 1300, height: 900))
        XCTAssertFalse((bare.page(at: 0)?.string ?? "").contains("Romans"))
    }

    /// Lane tall-pages: a page grown to 24,000 units as one PDF page. A PDF page is at most 14,400
    /// points a side, so the page is drawn smaller to fit, its shape kept, still as lines; a page
    /// that fits stays a point a unit.
    func testOnePagePDFOfAPageGrownPastTheOldLimitFitsAPDFPage() throws {
        var o = Export.Options()
        o.format = .onePage
        o.trim = false
        let tall = DrawingData(height: 24_000, paper: "lined", strokes: line(at: 300) + line(at: 23_900))
        let sheet = try XCTUnwrap(Export.sheets([tall], options: o).first)
        let scale = (Export.pdfMaxSide - Export.bandHeight) / 24_000
        XCTAssertEqual(sheet.size.height, 14_400, accuracy: 0.01)
        XCTAssertEqual(sheet.size.width, 1000 * scale, accuracy: 0.01, "its shape kept")
        XCTAssertEqual(sheet.placements.first?.region, CGRect(x: 0, y: 0, width: 1000, height: 24_000), "the whole page")
        XCTAssertEqual(sheet.placements.first?.frame.height ?? 0, 24_000 * scale, accuracy: 0.01)
        let document = try XCTUnwrap(PDFDocument(data: try Export.file(source([tall]), options: o)))
        XCTAssertEqual(document.pageCount, 1)
        let page = try XCTUnwrap(document.page(at: 0))
        XCTAssertLessThanOrEqual(page.bounds(for: .mediaBox).height, 14_400.5)
        XCTAssertEqual(images(on: try XCTUnwrap(page.pageRef)), 0, "drawn as lines, not a picture")
        XCTAssertTrue((page.string ?? "").contains("Romans 8"), "the heading is still words")
        // A page that fits a PDF page stays at its own size.
        let fits = DrawingData(height: 12_000, paper: "lined", strokes: line(at: 300))
        XCTAssertEqual(Export.sheets([fits], options: o).first?.size, CGSize(width: 1000, height: 12_000 + Export.bandHeight))
    }

    /// The picture: every page one under another, at the sharpness asked for, kept within what a
    /// phone opens for a very long page.
    func testPictureSizes() throws {
        var o = Export.Options()
        o.format = .picture
        o.sharpness = .standard
        o.heading = false
        let short = DrawingData(height: 600, paper: "lined", strokes: line(at: 200))
        o.trim = false
        let data = try Export.file(source([short, short]), options: o)
        let image = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(image.width, 2000)
        XCTAssertEqual(image.height, Int((600 + Export.gap + 600) * 2))
        // The middle of the gap between the pages is white paper; the page's lines are drawn.
        let sheet = Export.sheets([short, short], options: o)[0]
        XCTAssertEqual(sheet.placements.map(\.frame.minY), [0, 600 + Export.gap])
        // A page 6000 units long at four pixels a unit would be 96 million pixels: it's kept to 40.
        let long = DrawingData(height: 6000, paper: "plain", strokes: line(at: 5900))
        let px = Export.pixelSize(CGSize(width: 1000, height: 6000), sharpness: .high)
        XCTAssertLessThanOrEqual(Double(px.width * px.height), Export.maxPixels * 1.001)
        XCTAssertLessThanOrEqual(Double(px.height), Export.maxSide)
        XCTAssertEqual(Export.pixelSize(CGSize(width: 1000, height: 1500), sharpness: .high).width, 4000, "a usual page at four times")
        _ = long
    }

    func testFileNamesAndKeptChoices() {
        XCTAssertEqual(Export.filename("Romans 8:28–30"), "Romans 8.28–30 handwriting")
        XCTAssertEqual(Export.filename("Held / kept"), "Held - kept handwriting")
        XCTAssertEqual(Export.filename("  "), "Handwriting")
        var o = Export.Options()
        o.format = .picture
        o.landscape = true
        o.sharpness = .standard
        XCTAssertEqual(Export.Options.decoded(o.json), o)
        // Choices kept by an older version, or none: what's missing takes its default.
        let partial = Export.Options.decoded(#"{"format":"a4"}"#)
        XCTAssertEqual(partial.format, .a4)
        XCTAssertTrue(partial.trim && partial.lines && partial.heading)
        XCTAssertEqual(Export.Options.decoded("nonsense"), Export.Options())
        XCTAssertEqual(Export.Options.decoded(#"{"format":"tabloid"}"#).format, .letter)
    }

    /// The pictures a PDF page draws, in its forms too (none, if everything on it is lines and text).
    private func images(on page: CGPDFPage?) -> Int {
        guard let dict = page?.dictionary else { return 0 }
        var resources: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dict, "Resources", &resources) else { return 0 }
        return images(in: resources)
    }

    private func images(in resources: CGPDFDictionaryRef?, depth: Int = 0) -> Int {
        var objects: CGPDFDictionaryRef?
        guard let resources, depth < 8, CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return 0 }
        var streams: [CGPDFStreamRef] = []
        withUnsafeMutablePointer(to: &streams) { list in
            CGPDFDictionaryApplyBlock(objects, { _, value, info in
                var stream: CGPDFStreamRef?
                if CGPDFObjectGetValue(value, .stream, &stream), let stream {
                    info?.assumingMemoryBound(to: [CGPDFStreamRef].self).pointee.append(stream)
                }
                return true
            }, list)
        }
        var count = 0
        for stream in streams {
            guard let d = CGPDFStreamGetDictionary(stream) else { continue }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(d, "Subtype", &subtype), let subtype else { continue }
            switch String(cString: subtype) {
            case "Image": count += 1
            case "Form":
                var inner: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(d, "Resources", &inner) { count += images(in: inner, depth: depth + 1) }
            default: break
            }
        }
        return count
    }
}

/// Files to look at: with `TEST_RUNNER_WOL_EXPORT_SAMPLES=<folder>` on `xcodebuild test`, every
/// drawing's JSON in the folder (the format's, as `wol drawing --json` or the archive keeps it) is
/// exported in each format there. Skipped otherwise.
@MainActor
final class HandwritingExportSamples: XCTestCase {
    func testWriteSamples() throws {
        guard let folder = ProcessInfo.processInfo.environment["WOL_EXPORT_SAMPLES"] else { throw XCTSkip("No WOL_EXPORT_SAMPLES folder") }
        let dir = URL(fileURLWithPath: folder)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        let drawings = try files.sorted { $0.path < $1.path }.map { try DrawingFormat.decode(Data(contentsOf: $0)) }
        let source = HandwritingExport.Source(title: "Sermon notes", subtitle: "Sunday 5 October 2026", drawings: drawings)
        for format in HandwritingExport.Format.allCases {
            var o = HandwritingExport.Options()
            o.format = format
            try HandwritingExport.file(source, options: o).write(to: dir.appending(path: "sample-\(format.rawValue).\(format.fileExtension)"))
        }
        var o = HandwritingExport.Options()
        o.fit = .sheet
        o.landscape = true
        try HandwritingExport.file(source, options: o).write(to: dir.appending(path: "sample-letter-sheet-landscape.pdf"))
    }
}

/// Claude's `exportHandwriting` op (docs/claude-ops.md), and the file the share sheet takes.
@MainActor
final class HandwritingExportOpsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var folder: URL!
    var kept: URL!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-export-\(UUID().uuidString)", directoryHint: .isDirectory)
        kept = HandwritingExport.exportsFolder
        HandwritingExport.exportsFolder = folder
    }

    override func tearDown() async throws {
        HandwritingExport.exportsFolder = kept
        try? FileManager.default.removeItem(at: folder)
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func run(_ ops: [[String: Any]], _ model: AppModel, dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "send Sunday's notes as a PDF", "dryRun": dryRun, "ops": ops],
                      name: "test", model: model)
    }

    func page(_ lines: Int) -> DrawingData {
        DrawingData(height: 3000, paper: "lined", strokes: (0..<lines).map { i in
            DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 100 + Double(i) * 50, 0.5], [800, 110 + Double(i) * 50, 0.5]])
        })
    }

    func testExportsANotesHandwritingToAFile() throws {
        let model = makeModel()
        let a = try model.actions.saveDrawing(page(50)), b = try model.actions.saveDrawing(page(5))
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let note = try model.actions.newNote(anchor, body: "Typed words\n\n" + DrawingFormat.reference(a.uid) + "\n\n" + DrawingFormat.reference(b.uid))
        let report = run([["op": "exportHandwriting", "note": note.uid]], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did"])
        let path = try XCTUnwrap(report.outcomes[0].made["file"])
        XCTAssertEqual(URL(fileURLWithPath: path).lastPathComponent, "Example 1.1 handwriting.pdf")
        let document = try XCTUnwrap(PDFDocument(url: URL(fileURLWithPath: path)))
        let letter = HandwritingExport.sheets([page(50), page(5)].map { $0 }, options: HandwritingExport.Options()).count
        XCTAssertEqual(document.pageCount, letter, "both drawings, on Letter paper")
        // One of its drawings, as a picture under a name of its own.
        let picture = run([["op": "exportHandwriting", "note": String(note.uid.prefix(8)), "drawing": 2, "format": "picture",
                            "sharpness": "standard", "name": "Sunday.png", "heading": false]], model)
        XCTAssertTrue(picture.problems.isEmpty, "\(picture.problems)")
        let png = folder.appending(path: "Sunday.png")
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(png as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(image.width, 2000, "a page 1000 wide at two pixels a unit")
        // Nothing in the study changed.
        XCTAssertEqual(model.actions.body(note), "Typed words\n\n" + DrawingFormat.reference(a.uid) + "\n\n" + DrawingFormat.reference(b.uid))
    }

    func testExportsASermonsPagesAndRefusesWhatsWrong() throws {
        let model = makeModel()
        let sermon = try model.actions.startSermon(title: "Held by God", speaker: "Pastor Ann", heldOn: "2026-10-05")
        for lines in [10, 20] {
            let d = try model.actions.saveDrawing(page(lines))
            try model.actions.addPage(to: sermon, body: DrawingFormat.reference(d.uid))
        }
        let report = run([["op": "exportHandwriting", "sermon": "Held by God", "format": "onePage", "trim": false]], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let document = try XCTUnwrap(PDFDocument(url: URL(fileURLWithPath: try XCTUnwrap(report.outcomes[0].made["file"]))))
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox).height, 3000 + HandwritingExport.bandHeight)
        XCTAssertTrue((document.page(at: 0)?.string ?? "").contains("Held by God"))
        // A dry run writes nothing; mistakes are problems, and nothing is written.
        try? FileManager.default.removeItem(at: folder)
        XCTAssertEqual(run([["op": "exportHandwriting", "sermon": "Held by God"]], model, dryRun: true).outcomes.map(\.status), ["would"])
        for bad: [String: Any] in [["op": "exportHandwriting"], ["op": "exportHandwriting", "sermon": "Held by God", "format": "tabloid"],
                                   ["op": "exportHandwriting", "sermon": "Held by God", "trim": "yes"],
                                   ["op": "exportHandwriting", "sermon": "Nothing like it"]] {
            let r = run([bad], model)
            XCTAssertFalse(r.problems.isEmpty, "\(bad)")
            XCTAssertFalse(r.ran)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    /// Share hands on the file made at that moment, under the export's name, as PDF or PNG.
    func testTheShareSheetsFile() async throws {
        guard #available(macOS 15.2, *) else { throw XCTSkip("Transferable.exported(as:) is macOS 15.2's") }
        let source = HandwritingExport.Source(title: "Romans 8:28", subtitle: "", drawings: [page(8)])
        var o = HandwritingExport.Options()
        let pdf = try await HandwritingFile(source: source, options: o).exported(as: .pdf)
        XCTAssertTrue(pdf.starts(with: Array("%PDF".utf8)))
        let url = try await HandwritingFile(source: source, options: o).written()
        XCTAssertEqual(url.lastPathComponent, "Romans 8.28 handwriting.pdf")
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        o.format = .picture
        let png = try await HandwritingFile(source: source, options: o).exported(as: .png)
        XCTAssertTrue(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }
}
