import CoreGraphics
import ImageIO
import SwiftData
import UniformTypeIdentifiers
import XCTest

/// Photos on the handwritten page (lane page-photos, PagePhotos.swift): a photo's box in the format,
/// its checks, how a photo is prepared and kept once, that the canvases keep its box (it has no
/// words), and that the archive carries the photo through a verified restore.
@MainActor
final class PagePhotosTests: XCTestCase {
    typealias Text = DrawingData.Text
    let uid = "0b5c3f1e-1111-4222-8333-944455556666"

    func photoBox(width: Double = 300, height: Double = 200) -> Text {
        var t = Text(x: 100, y: 100, width: width, size: 24, color: "ink", text: "")
        t.padding = 0
        t.height = height
        t.photo = uid
        return t
    }

    /// A picture `w` × `h`, as PNG (with see-through parts when `alpha`) or JPEG.
    func picture(_ w: Int, _ h: Int, alpha: Bool = false, type: UTType = .png) -> Data {
        let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast).rawValue)!
        cg.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: alpha ? 0.5 : 1))
        cg.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    // MARK: The format

    func testAPhotosBoxKeepsItsPhotoThroughTheFormat() throws {
        let box = photoBox()
        let json = String(decoding: try JSONEncoder().encode(box), as: UTF8.self)
        XCTAssertTrue(json.contains("\"photo\":\"\(uid)\""), json)
        XCTAssertEqual(try JSONDecoder().decode(Text.self, from: JSONEncoder().encode(box)), box)
        // A box with words is stored as before: no photo key.
        let words = Text(x: 100, y: 100, width: 300, size: 24, color: "ink", text: "Grace")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(words), as: UTF8.self).contains("photo"))
    }

    func testAPhotosBoxPassesTheChecksAndOthersDont() throws {
        let page = DrawingData(height: 700, paper: "plain", strokes: [], texts: [photoBox()])
        let checked = try DrawingFormat.checked(page)
        XCTAssertEqual(checked.texts.first?.photo, uid)
        // Empty words without a photo, a photo with words, or a photo that isn't a uid: refused.
        var blank = photoBox(); blank.photo = nil
        var worded = photoBox(); worded.text = "Grace"
        var odd = photoBox(); odd.photo = "../../etc"
        var upper = photoBox(); upper.photo = uid.uppercased()
        for bad in [blank, worded, odd, upper] {
            XCTAssertThrowsError(try DrawingFormat.checked(DrawingData(height: 700, paper: "plain", strokes: [], texts: [bad])))
        }
    }

    func testTheArchivesDrawingTextNamesThePhotoLast() throws {
        let page = DrawingData(height: 700, paper: "plain", strokes: [], texts: [photoBox()])
        let json = StudyExport.serverJSON(try DrawingFormat.checked(page))
        XCTAssertTrue(json.contains(#""text":"","padding":0.0,"height":200.0,"photo":"\#(uid)"}"#), json)
    }

    func testAPhotosBoxIsAsTallAsItWasMadeAndKeepsItsShapeWhenResized() {
        let box = photoBox(width: 300, height: 200)
        XCTAssertEqual(DrawingTexts.frame(box), CGRect(x: 100, y: 100, width: 300, height: 200))
        // Its corner resizes it (lane photo-handles; its side handles crop that edge, PhotoHandlesTests).
        let corner = TextBoxes.handles(box, lift: 30, sides: true).first { $0.0 == .corner(2) }!.1
        let wider = TextBoxes.dragged(box, .corner(2), from: corner, to: CGPoint(x: corner.x + 150, y: corner.y + 100), centred: false,
                                      page: CGSize(width: 1000, height: 2000))
        XCTAssertEqual(wider.width, 450, accuracy: 0.1)
        XCTAssertEqual(DrawingTexts.frame(wider).height, 300, accuracy: 0.1, "its height follows its width")
        // The lasso's Resize scales both.
        let half = DrawingTexts.applying(CGAffineTransform(scaleX: 0.5, y: 0.5), to: box, width: 1000, height: 2000)
        XCTAssertEqual(DrawingTexts.frame(half).width / DrawingTexts.frame(half).height, 1.5, accuracy: 0.01)
    }

    func testAPhotoHasNoWordsToSearch() {
        let words = Text(x: 0, y: 0, width: 300, size: 24, color: "ink", text: "Grace")
        let page = DrawingData(height: 700, paper: "plain", strokes: [], texts: [photoBox(), words, photoBox()])
        XCTAssertEqual(DrawingTexts.words(page), "Grace")
    }

    func testANewBoxFitsWhereThePageShowsAndKeepsThePhotosShape() {
        let visible = CGRect(x: 0, y: 500, width: 1000, height: 800)
        let wide = PagePhotos.box(for: uid, pixelWidth: 4000, pixelHeight: 3000, visible: visible, pageWidth: 1000)
        XCTAssertEqual(wide.width, 600)
        XCTAssertEqual(wide.height ?? 0, 450, accuracy: 0.1)
        XCTAssertGreaterThanOrEqual(wide.y, 500)
        XCTAssertEqual(wide.photo, uid)
        XCTAssertEqual(wide.text, "")
        let tall = PagePhotos.box(for: uid, pixelWidth: 1000, pixelHeight: 4000, visible: visible, pageWidth: 1000)
        XCTAssertLessThanOrEqual(tall.height ?? 0, 720.1, "a tall photo fits the view's height")
        XCTAssertEqual((tall.height ?? 0) / tall.width, 4, accuracy: 0.01)
        let second = PagePhotos.box(for: uid, pixelWidth: 4000, pixelHeight: 3000, visible: visible, pageWidth: 1000, offset: 1)
        XCTAssertGreaterThan(second.x, wide.x)
        XCTAssertGreaterThan(second.y, wide.y)
        XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(height: 2000, paper: "plain", strokes: [], texts: [wide, tall, second])))
    }

    func testANewBoxNeverGoesBelowTheTallestPage() throws {
        // The Mac puts photos under everything: writing at the foot of a 6000-unit page.
        let visible = CGRect(x: 0, y: 5974, width: 1000, height: 900)
        let box = PagePhotos.box(for: uid, pixelWidth: 400, pixelHeight: 300, visible: visible, pageWidth: 1000, offset: 3)
        XCTAssertLessThanOrEqual(DrawingTexts.bounds(box).maxY, Double(DrawingFormat.maxHeight))
        XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(height: DrawingFormat.maxHeight, paper: "plain", strokes: [], texts: [box])))
    }

    // MARK: Preparing and keeping

    func testAPhotoIsDownscaledAndKeptAsJPEGOrPNG() throws {
        let big = try PagePhotos.prepare(picture(4000, 3000), name: "Slide")
        XCTAssertEqual(big.contentType, PagePhotos.jpeg)
        XCTAssertEqual(max(big.pixelWidth, big.pixelHeight), PagePhotos.longestSide)
        XCTAssertEqual(big.pixelWidth * 3, big.pixelHeight * 4, "its shape kept")
        let clear = try PagePhotos.prepare(picture(300, 200, alpha: true), name: "Clear")
        XCTAssertEqual(clear.contentType, PagePhotos.png, "see-through parts stay")
        XCTAssertEqual(clear.pixelWidth, 300, "a small photo isn't made bigger")
        let jpeg = try PagePhotos.prepare(picture(800, 600, type: .jpeg), name: "JPEG")
        XCTAssertEqual(jpeg.contentType, PagePhotos.jpeg)
    }

    func testAPDFOrNonsenseIsNotAPhoto() {
        XCTAssertThrowsError(try PagePhotos.prepare(Data("%PDF-1.4 handout".utf8), name: "Handout")) {
            XCTAssertEqual($0 as? PagePhotos.Failure, .unreadable("Handout"))
        }
        XCTAssertThrowsError(try PagePhotos.prepare(Data("hello".utf8), name: "Words"))
    }

    func testTheSamePhotoIsKeptOnce() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let prepared = try PagePhotos.prepare(picture(400, 300), name: "Slide")
        let first = try actions.keepPagePhoto(prepared)
        let again = try actions.keepPagePhoto(prepared)
        XCTAssertEqual(first.uid, again.uid)
        XCTAssertTrue(DrawingFormat.isPhotoID(first.uid))
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<PagePhoto>()), 1)
        XCTAssertEqual(first.pixelWidth, 400)
        XCTAssertEqual(first.byteCount, prepared.data.count)
        // Shown from the study (a fresh read, as a page drawn off the main thread does).
        PagePhotos.container = container
        defer { PagePhotos.container = nil }
        XCTAssertEqual(PagePhotos.image(first.uid)?.width, 400)
    }

    // MARK: The canvases keep a photo's box (it has no words)

    func testTheMacBoxSavesAPhotosBox() {
        let canvas = StrokeStore()
        canvas.addPhotos([.init(uid: uid, pixelWidth: 400, pixelHeight: 300)])
        XCTAssertEqual(canvas.texts().map(\.photo), [uid], "a box with no words is kept when it holds a photo")
        let saved = canvas.drawing(width: 1000, height: 700, paper: "plain")
        XCTAssertNoThrow(try DrawingFormat.checked(saved))
        XCTAssertEqual(saved.texts.first.map { DrawingTexts.frame($0).width / DrawingTexts.frame($0).height } ?? 0, 4.0 / 3, accuracy: 0.01)
    }

    func testTheMacBoxWontTypeIntoAPhoto() {
        let canvas = StrokeStore()
        canvas.addPhotos([.init(uid: uid, pixelWidth: 400, pixelHeight: 300)])
        canvas.extras.startEditing(0)
        canvas.extras.commitEditing()
        XCTAssertEqual(canvas.texts().map(\.photo), [uid], "typing never starts, so ending it can't take the photo away")
    }

    // MARK: The archive

    func testAPhotoComesBackThroughAVerifiedRestore() throws {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let kept = try actions.keepPagePhoto(try PagePhotos.prepare(picture(400, 300), name: "Slide"))
        var box = photoBox(); box.photo = kept.uid
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: [[10, 10, 0.5], [40, 60, 0.5]])
        let drawing = try actions.saveDrawing(DrawingData(height: 700, paper: "plain", strokes: [stroke], texts: [box]))
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        _ = try actions.newNote(anchor, body: DrawingFormat.reference(drawing.uid))
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((archive["page_photos"] as? [[String: Any]])?.count, 1)
        // The import check knows the section (a verified restore refused unknown ones).
        XCTAssertNoThrow(try WebImport.validateRestoreSections(data))

        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let photo = try XCTUnwrap(try fresh.mainContext.fetch(FetchDescriptor<PagePhoto>()).first)
        XCTAssertEqual(photo.uid, kept.uid)
        XCTAssertEqual(photo.data, kept.data)
        let restored = try XCTUnwrap(try fresh.mainContext.fetch(FetchDescriptor<Drawing>()).first)
        let page = try DrawingFormat.decode(restored.data)
        XCTAssertEqual(page.texts.first?.photo, kept.uid, "the page still names its photo")
        XCTAssertEqual(page.strokes.count, 1)
        // Restoring the same archive again adds nothing.
        XCTAssertEqual(try PagePhotos.importRows(archive["page_photos"] as? [[String: Any]] ?? [], context: fresh.mainContext), 0)
    }

    /// A copy of the study without its hidden support folder: a photo whose file is missing draws as
    /// not here and stops the export, where reading its data would trap (as drawings' did, 2026-10-06).
    func testAPhotoWhoseFileIsMissingDoesntCrash() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-lost-photo-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        func open() throws -> ModelContainer {
            try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        }
        let files = folder.appending(path: ".Study_SUPPORT/_EXTERNAL_DATA", directoryHint: .isDirectory)
        var kept = ""
        do {
            let container = try open()
            // A photo big enough for Core Data to keep in a file of its own (noise doesn't compress).
            let w = 600, h = 400
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            var seed: UInt32 = 7
            for i in bytes.indices { seed = seed &* 1_103_515_245 &+ 12_345; bytes[i] = UInt8(truncatingIfNeeded: seed >> 16) }
            let cg = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let prepared = try PagePhotos.encoded(cg.makeImage()!, name: "Noise")
            kept = try StudyActions(context: container.mainContext).keepPagePhoto(prepared).uid
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: files.path).count, 1, "kept in a file beside the store")
            XCTAssertNoThrow(try StudyExport.data(container.mainContext))
        }
        try FileManager.default.removeItem(at: files)
        DrawingFiles.forget()
        defer { DrawingFiles.forget() }
        let container = try open()
        XCTAssertEqual(DrawingFiles.missingPhotos(in: container.mainContext), [kept])
        XCTAssertEqual(DrawingFiles.missing(in: container.mainContext), [], "drawings are looked at on their own")
        PagePhotos.container = container
        defer { PagePhotos.container = nil }
        XCTAssertNil(PagePhotos.image(kept), "not here: its box draws as coming, and nothing traps")
        XCTAssertThrowsError(try StudyExport.data(container.mainContext)) { error in
            XCTAssertTrue(error.localizedDescription.contains("has lost its file"), error.localizedDescription)
        }
    }

    func testDamagedPhotoRowsAreLeftOut() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let good = picture(40, 30, type: .jpeg)
        let rows: [[String: Any]] = [
            ["id": uid, "data": good.base64EncodedString(), "sha256": "0000"],  // checksum wrong
            ["id": "not-a-uid", "data": good.base64EncodedString()],
            ["id": "1b5c3f1e-1111-4222-8333-944455556666", "data": Data("%PDF-1.4".utf8).base64EncodedString()],
            ["id": "2b5c3f1e-1111-4222-8333-944455556666", "data": good.base64EncodedString(), "sha256": SermonOutlines.sha256(good)],
        ]
        XCTAssertEqual(try PagePhotos.importRows(rows, context: container.mainContext), 1)
    }
}
