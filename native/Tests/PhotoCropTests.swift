import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

/// A small PNG for the archive fixture's photos (ModelTests.testExportIsTheWebArchiveFormat).
func cropFixturePNG() -> Data {
    let cg = CGContext(data: nil, width: 80, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    cg.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 1))
    cg.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
    let out = NSMutableData()
    let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    return out as Data
}

/// Crop for photos on the page (lane photo-crop, PhotoCrop.swift): the crop in the format and the
/// archive, its checks and kind, the box a crop makes, the drawing's clip, the Mac canvas's two
/// actions (one step to undo, nothing applied to a box that changed), and the Object Menu's Crop.
@MainActor
final class PhotoCropTests: XCTestCase {
    typealias Text = DrawingData.Text
    /// Its own photo id, apart from PagePhotosTests'.
    let uid = "0b5c3f1e-1111-4222-8333-c40900000001"
    let rect = [0.1, 0.2, 0.9, 0.2, 0.9, 0.8, 0.1, 0.8]
    let loop = [0.2, 0.2, 0.8, 0.25, 0.85, 0.7, 0.5, 0.9, 0.15, 0.6]

    func photoBox(x: Double = 100, y: Double = 100, width: Double = 300, height: Double = 200) -> Text {
        var t = Text(x: x, y: y, width: width, size: 24, color: "ink", text: "")
        t.padding = 0
        t.height = height
        t.photo = uid
        return t
    }

    /// A photo `w` × `h` of one colour, remembered for `uid` so the canvases and drawing find it.
    @discardableResult
    func rememberPhoto(_ w: Int = 600, _ h: Int = 400, for id: String? = nil) -> CGImage {
        let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        cg.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let image = cg.makeImage()!
        PagePhotos.pinned[id ?? uid] = image  // not the cache, which memory pressure empties
        return image
    }

    func page(_ texts: [Text], strokes: [DrawingData.Stroke] = []) -> DrawingData {
        DrawingData(height: 700, paper: "plain", strokes: strokes, texts: texts)
    }

    // MARK: The format and the archive

    func testACropKeepsThroughTheFormatAndTheArchive() throws {
        var box = photoBox()
        box.crop = rect
        XCTAssertEqual(try JSONDecoder().decode(Text.self, from: JSONEncoder().encode(box)), box)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(photoBox()), as: UTF8.self).contains("crop"), "uncropped: no key")
        // After the photo, as server/drawings.py's check_drawing orders it (test_photo_crop has the same line).
        let json = StudyExport.serverJSON(try DrawingFormat.checked(page([box])))
        XCTAssertTrue(json.contains(#""height":200.0,"photo":"\#(uid)","crop":[0.1,0.2,0.9,0.2,0.9,0.8,0.1,0.8]}"#), json)
        box.crop = loop
        XCTAssertEqual(try DrawingFormat.checked(page([box])).texts.first?.crop, loop)
    }

    func testTheChecksRefuseEachBadShape() {
        for crop in [rect, loop] {
            var box = photoBox(); box.crop = crop
            XCTAssertNoThrow(try DrawingFormat.checked(page([box])))
        }
        let bad: [[Double]] = [
            Array(rect.dropLast()),  // odd
            Array(rect.prefix(6)),  // three points
            [0.9, 0.2, 0.1, 0.2, 0.1, 0.8, 0.9, 0.8],  // four points, not in order
            [0.1, 0.2, 0.9, 0.25, 0.9, 0.8, 0.1, 0.8],  // four points, not a rectangle
            rect.map { $0 * 1.5 },  // off the photo
            [0.1, 0.1, 0.3, 0.3, 0.5, 0.5, 0.7, 0.7, 0.9, 0.9],  // a line: nothing inside
            [0.2, 0.2, 0.2, 0.2, 0.2, 0.2, 0.2, 0.2, 0.2, 0.2],  // one point over and over
            [0.5, 0.5, 0.51, 0.5, 0.51, 0.51, 0.5, 0.51],  // under 2% across
            Array(repeating: 0.5, count: 1002),  // too many points
            [.nan, 0.2, 0.9, 0.2, 0.9, 0.8, 0.1, 0.8],
        ]
        for crop in bad {
            var box = photoBox(); box.crop = crop
            XCTAssertFalse(PhotoCrop.isValid(crop), "\(crop.prefix(10))")
            XCTAssertThrowsError(try DrawingFormat.checked(page([box])), "\(crop.prefix(10))")
        }
        // A crop on words, not a photo.
        var words = Text(x: 100, y: 100, width: 300, size: 24, color: "ink", text: "Grace")
        words.crop = rect
        XCTAssertThrowsError(try DrawingFormat.checked(page([words])))
    }

    func testTheKindIsInTheShape() throws {
        XCTAssertEqual(PhotoCrop.kind(rect), .rectangle)
        XCTAssertEqual(PhotoCrop.kind(loop), .freehand)
        XCTAssertNil(PhotoCrop.rectangle(CGRect(x: 0, y: 0, width: 1, height: 1)), "the whole photo is no crop")
        XCTAssertEqual(PhotoCrop.rectangle(CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6)), rect)
        // Freehand never makes four points (they'd read as a Rectangle), nor a loop round nothing.
        let square = [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.1), CGPoint(x: 0.9, y: 0.9), CGPoint(x: 0.1, y: 0.9)]
        XCTAssertNil(PhotoCrop.freehand(square))
        XCTAssertNil(PhotoCrop.freehand((0..<40).map { CGPoint(x: Double($0) / 40, y: Double($0) / 40) }), "a line")
        // A long loop is thinned to 500 points, each on the photo and rounded.
        let circle = (0..<2000).map { i -> CGPoint in
            let a = Double(i) / 2000 * 2 * .pi
            return CGPoint(x: 0.5 + 0.6 * cos(a), y: 0.5 + 0.4 * sin(a))
        }
        let thinned = try XCTUnwrap(PhotoCrop.freehand(circle))
        XCTAssertLessThanOrEqual(thinned.count, 2 * PhotoCrop.mostPoints)
        XCTAssertEqual(PhotoCrop.kind(thinned), .freehand)
        XCTAssertTrue(thinned.allSatisfy { (0...1).contains($0) && PhotoCrop.round4($0) == $0 })
    }

    // MARK: The box a crop makes

    func testTheKeptPartStaysWhereItShows() throws {
        let box = photoBox()  // 300 × 200 at 100, 100: a 600 × 400 photo, whole
        let half = try XCTUnwrap(PhotoCrop.rectangle(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)))
        let cropped = try XCTUnwrap(PhotoCrop.cropped(box, to: half, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        XCTAssertEqual(DrawingTexts.frame(cropped), CGRect(x: 175, y: 150, width: 150, height: 100))
        XCTAssertEqual(cropped.crop, half)
        // Cropped again, from the whole photo: the new shape, not a crop of the crop.
        let left = try XCTUnwrap(PhotoCrop.rectangle(CGRect(x: 0, y: 0, width: 0.5, height: 1)))
        XCTAssertEqual(DrawingTexts.frame(try XCTUnwrap(PhotoCrop.cropped(cropped, to: left, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))),
                       CGRect(x: 100, y: 100, width: 150, height: 200))
        // Reset: the whole photo, where it was.
        let whole = try XCTUnwrap(PhotoCrop.cropped(cropped, to: nil, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        XCTAssertEqual(DrawingTexts.frame(whole), DrawingTexts.frame(box))
        XCTAssertNil(whole.crop)
        XCTAssertNoThrow(try DrawingFormat.checked(page([cropped, whole])))
    }

    func testATightCropStillSaves() throws {
        let sliver = [0.5, 0.1, 0.55, 0.1, 0.55, 0.9, 0.5, 0.9]  // 5% of a 300-unit box: 15 units
        XCTAssertTrue(PhotoCrop.isValid(sliver))
        let cropped = try XCTUnwrap(PhotoCrop.cropped(photoBox(), to: sliver, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        XCTAssertGreaterThanOrEqual(cropped.width, DrawingFormat.leastTextWidth)
        // It grew about the kept part's centre, keeping its shape (15 × 160 → 40 × 426.7).
        XCTAssertEqual(DrawingTexts.frame(cropped).midX, 100 + 0.525 * 300, accuracy: 0.1)
        XCTAssertEqual(cropped.width / (cropped.height ?? 1), 15 / 160, accuracy: 0.01)
        XCTAssertNoThrow(try DrawingFormat.checked(page([cropped])))
    }

    func testATurnedBoxKeepsItsPartWhereItShows() throws {
        var box = photoBox()
        box.angle = 90
        let left = try XCTUnwrap(PhotoCrop.rectangle(CGRect(x: 0, y: 0, width: 0.5, height: 1)))
        let cropped = try XCTUnwrap(PhotoCrop.cropped(box, to: left, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        // The kept part's corners, turned as the old box turned them, are the new box's corners.
        let kept = CGRect(x: 100, y: 100, width: 150, height: 200)
        let wanted = [CGPoint(x: kept.minX, y: kept.minY), CGPoint(x: kept.maxX, y: kept.minY), CGPoint(x: kept.maxX, y: kept.maxY),
                      CGPoint(x: kept.minX, y: kept.maxY)].map { $0.applying(DrawingTexts.turning(box)) }
        for (got, want) in zip(DrawingTexts.corners(cropped), wanted) {
            XCTAssertEqual(got.x, want.x, accuracy: 0.11)
            XCTAssertEqual(got.y, want.y, accuracy: 0.11)
        }
    }

    func testACropStaysOnThePage() throws {
        // A box at the left edge showing a photo's right half: the whole photo again can't go off it.
        let right = try XCTUnwrap(PhotoCrop.rectangle(CGRect(x: 0.5, y: 0, width: 0.5, height: 1)))
        var box = photoBox(x: 0, width: 150, height: 200)
        box.crop = right
        let whole = try XCTUnwrap(PhotoCrop.cropped(box, to: nil, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        XCTAssertEqual(whole.x, 0)
        XCTAssertEqual(whole.width, 300)
        XCTAssertNoThrow(try DrawingFormat.checked(page([whole])))
    }

    // MARK: The branch review's cases (Codex, 2026-10-31)

    func testACropNoBoxCanHoldIsRefusedAndResetFitsThePage() throws {
        // A sliver of a very tall photo: 40 units wide would make it 10,000 tall. Refused, not saved broken.
        rememberPhoto(240, 2400)
        let tall = photoBox(width: 60, height: 600)
        let sliver = try XCTUnwrap(PhotoCrop.rectangle(CGRect(x: 0, y: 0, width: 0.04, height: 1)))
        XCTAssertNil(PhotoCrop.cropped(tall, to: sliver, pixelWidth: 240, pixelHeight: 2400, pageWidth: 1000))
        // Half a photo stretched to 600 units: the whole photo again is fitted to the page, not 1200 wide.
        let half = try XCTUnwrap(PhotoCrop.rectangle(CGRect(x: 0, y: 0, width: 0.5, height: 1)))
        var wide = photoBox(x: 0, width: 600, height: 800)
        wide.crop = half
        let whole = try XCTUnwrap(PhotoCrop.cropped(wide, to: nil, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        XCTAssertLessThanOrEqual(whole.x + whole.width, 1000)
        XCTAssertEqual(whole.width / (whole.height ?? 1), 1.5, accuracy: 0.01)
        XCTAssertNoThrow(try DrawingFormat.checked(page([whole])))
    }

    func testTheAreaCheckAgreesWithPythonAtItsBoundary() {
        // Exactly 0.04% of the photo: floating point put Swift just over and Python just under.
        XCTAssertTrue(PhotoCrop.isValid([0.08, 0.02, 0.1, 0.02, 0.1, 0.03, 0.1, 0.04, 0.08, 0.04]))
        XCTAssertFalse(PhotoCrop.isValid([0.08, 0.02, 0.1, 0.02, 0.1, 0.03, 0.1, 0.0399, 0.08, 0.0399]))
        XCTAssertFalse(PhotoCrop.isValid([0.1, 0.2, 0.9, 0.2, 0.9, 0.8, 0.1, 0.80001]), "five decimals")
    }

    func testPaddingIsntAddedToTheBox() throws {
        var padded = photoBox()
        padded.padding = 16
        let same = try XCTUnwrap(PhotoCrop.cropped(padded, to: nil, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        XCTAssertEqual(DrawingTexts.frame(same), DrawingTexts.frame(padded), "the whole photo again changes nothing")
    }

    func testTheSheetsFrameStaysAFrameAtTheEdge() {
        // A corner dragged onto the far edge it's fixed to: the frame grows inwards, never to nothing.
        let r = PhotoCrop.frame(CGPoint(x: 1, y: 0.8), CGPoint(x: 1, y: 0.2))
        XCTAssertEqual(r.width, 0.04, accuracy: 1e-9)
        XCTAssertEqual(r.maxX, 1, accuracy: 1e-9)
        XCTAssertNotNil(PhotoCrop.rectangle(r))
        XCTAssertEqual(PhotoCrop.frame(CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 0)).size, CGSize(width: 0.04, height: 0.04))
    }

    func testALoopDrawnRoundTwiceKeepsItsInside() throws {
        rememberPhoto()
        let square = [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.8, y: 0.2), CGPoint(x: 0.8, y: 0.8), CGPoint(x: 0.2, y: 0.8)]
        let twice = try XCTUnwrap(PhotoCrop.freehand(square + square + [CGPoint(x: 0.2, y: 0.21)]))
        let box = try XCTUnwrap(PhotoCrop.cropped(photoBox(), to: twice, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        let frame = DrawingTexts.frame(box)
        // Non-zero, in the sheet and on the page: the middle (gone round twice) is kept, not emptied.
        let at = drawn(box)
        XCTAssertEqual(at(CGPoint(x: frame.midX, y: frame.midY)).red, 255)
        XCTAssertEqual(at(CGPoint(x: frame.midX, y: frame.midY)).alpha, 255)
    }

    // MARK: Drawing

    /// The page drawn at one point a unit, y downwards, as the canvases draw it; the colour at a point.
    func drawn(_ t: Text, size: Int = 500) -> (CGPoint) -> (red: UInt8, alpha: UInt8) {
        let cg = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        cg.translateBy(x: 0, y: CGFloat(size))
        cg.scaleBy(x: 1, y: -1)
        // NSCache may let a remembered photo go at any time (the app reads it back from the store).
        rememberPhoto()
        DrawingTexts.draw(t, in: cg, dark: false)
        return { p in
            // Read through the context, which the closure keeps alive with its pixels.
            let bytes = cg.data!.assumingMemoryBound(to: UInt8.self)
            let i = (Int(p.y) * size + Int(p.x)) * 4
            return (bytes[i], bytes[i + 3])
        }
    }

    func testTheClipDrawsOnlyInsideTheShape() throws {
        rememberPhoto()
        var box = photoBox()
        XCTAssertEqual(drawn(box)(CGPoint(x: 110, y: 110)).red, 255, "uncropped: the whole box")
        // A Freehand triangle: its corner of the box is left empty, its middle drawn.
        let triangle = try XCTUnwrap(PhotoCrop.freehand([CGPoint(x: 0, y: 1), CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 1),
                                                         CGPoint(x: 0.75, y: 1), CGPoint(x: 0.25, y: 1)]))
        box = try XCTUnwrap(PhotoCrop.cropped(box, to: triangle, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        let at = drawn(box)
        XCTAssertEqual(at(CGPoint(x: 250, y: 280)).red, 255, "inside the loop")
        XCTAssertEqual(at(CGPoint(x: 105, y: 105)).alpha, 0, "the box's corner, outside the loop")
        // A Rectangle: only its part, filling the box.
        box = try XCTUnwrap(PhotoCrop.cropped(photoBox(), to: rect, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        let frame = DrawingTexts.frame(box)
        let r = drawn(box)
        XCTAssertEqual(r(CGPoint(x: frame.minX + 2, y: frame.minY + 2)).red, 255)
        XCTAssertEqual(r(CGPoint(x: frame.minX - 3, y: frame.midY)).alpha, 0)
    }

    // MARK: The Mac canvas

    func store() -> (StrokeStore, DrawingController) {
        let controller = DrawingController(), store = StrokeStore()
        store.controller = controller
        store.extras.controller = controller
        return (store, controller)
    }

    func testTheMacCanvasCropsAsOneStepToUndo() throws {
        rememberPhoto()
        let (canvas, controller) = store()
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: [[600, 600, 0.5], [700, 650, 0.5]])
        canvas.extras.commit(StrokeTools.Page(strokes: [stroke], texts: [], shapes: [], tapes: []))
        canvas.addPhotos([.init(uid: uid, pixelWidth: 600, pixelHeight: 400)])
        canvas.extras.publishMenu()  // as the view does when it draws
        let before = try XCTUnwrap(canvas.texts().first)
        XCTAssertEqual(controller.menu?.photoReady, true, "one photo chosen: Crop shows")
        var asked: PhotoCrop.Job?
        controller.cropPhoto = { asked = $0 }
        canvas.perform(.cropPhoto)
        let job = try XCTUnwrap(asked)
        XCTAssertEqual(job.box, before)
        canvas.perform(.setCrop(index: job.index, was: job.box, crop: rect))
        let after = try XCTUnwrap(canvas.texts().first)
        XCTAssertEqual(after.crop, rect)
        XCTAssertEqual(canvas.strokes(), [stroke], "the ink beside it is where it was")
        canvas.undo()
        XCTAssertEqual(canvas.texts().first, before, "one undo takes the crop back")
        XCTAssertEqual(canvas.strokes(), [stroke])
        canvas.redo()
        XCTAssertEqual(canvas.texts().first, after)
        XCTAssertNoThrow(try DrawingFormat.checked(canvas.drawing(width: 1000, height: 1200, paper: "plain")))
    }

    func testACropForABoxThatChangedDoesNothing() throws {
        rememberPhoto()
        let (canvas, controller) = store()
        canvas.addPhotos([.init(uid: uid, pixelWidth: 600, pixelHeight: 400)])
        canvas.extras.publishMenu()  // as the view does when it draws
        var asked: PhotoCrop.Job?
        controller.cropPhoto = { asked = $0 }
        canvas.perform(.cropPhoto)
        let job = try XCTUnwrap(asked)
        canvas.perform(.lock)  // the box changes while the sheet is open
        let changed = canvas.texts()
        canvas.perform(.setCrop(index: job.index, was: job.box, crop: rect))
        XCTAssertEqual(canvas.texts(), changed)
        canvas.perform(.setCrop(index: 5, was: job.box, crop: rect))
        XCTAssertEqual(canvas.texts(), changed)
    }

    func testCropIsOfferedOnlyForOneUnlockedPhotoThatsHere() throws {
        rememberPhoto()
        let (canvas, controller) = store()
        canvas.addPhotos([.init(uid: uid, pixelWidth: 600, pixelHeight: 400)])
        canvas.extras.publishMenu()  // as the view does when it draws
        XCTAssertEqual(controller.menu?.photoReady, true)
        canvas.perform(.lock)
        XCTAssertEqual(controller.menu?.photoReady, false, "locked")
        // Two photos chosen.
        let (two, twoController) = store()
        two.addPhotos([.init(uid: uid, pixelWidth: 600, pixelHeight: 400), .init(uid: uid, pixelWidth: 600, pixelHeight: 400)])
        two.extras.publishMenu()  // as the view does when it draws
        XCTAssertEqual(twoController.menu?.photos, 2)
        XCTAssertEqual(twoController.menu?.photoReady, false)
        // A photo still coming from iCloud (not on this device).
        let away = "0b5c3f1e-1111-4222-8333-000000000000"
        let (waiting, waitingController) = store()
        waiting.addPhotos([.init(uid: away, pixelWidth: 600, pixelHeight: 400)])
        waiting.extras.publishMenu()  // as the view does when it draws
        XCTAssertEqual(waitingController.menu?.photoReady, false)
        XCTAssertNil(PhotoCrop.target(waiting.texts(), chosen: [0], others: 0))
    }

    func testCropReplacesWritingForN3sHistory() {
        XCTAssertTrue(DrawingController.SelectionAction.setCrop(index: 0, was: photoBox(), crop: nil).replacesWriting)
        XCTAssertFalse(DrawingController.SelectionAction.cropPhoto.replacesWriting)
    }

    // MARK: Lane tall-pages

    /// A photo cropped at y 9,000 on a page grown to 12,000 stays where it shows (clamped to the old
    /// 6,000-unit page it jumped up 3,000 units); how big a cropped box may be is still what fits a
    /// page as it starts.
    func testACropOnAPageGrownPastTheOldLimitStaysWhereItShows() throws {
        let box = photoBox(y: 9000)  // 300 × 200 at 100, 9000: a 600 × 400 photo, whole
        let half = try XCTUnwrap(PhotoCrop.rectangle(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)))
        let cropped = try XCTUnwrap(PhotoCrop.cropped(box, to: half, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        XCTAssertEqual(DrawingTexts.frame(cropped), CGRect(x: 175, y: 9050, width: 150, height: 100))
        XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(height: 12_000, paper: "plain", strokes: [], texts: [cropped])))
        let whole = try XCTUnwrap(PhotoCrop.cropped(cropped, to: nil, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        XCTAssertEqual(DrawingTexts.frame(whole), DrawingTexts.frame(box), "and Reset puts the whole photo back where it was")
        // Near the foot of the tallest page it stays on the page.
        let low = try XCTUnwrap(PhotoCrop.cropped(photoBox(y: 23_900), to: nil, pixelWidth: 600, pixelHeight: 400, pageWidth: 1000))
        XCTAssertLessThanOrEqual(Double(DrawingTexts.frame(low).maxY), Double(DrawingFormat.maxHeight))
        XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(height: DrawingFormat.maxHeight, paper: "plain", strokes: [], texts: [low])))
        // Its size: a box taller than a page starts as is made to fit that, its shape kept.
        rememberPhoto(300, 7000)
        let fitted = try XCTUnwrap(PhotoCrop.cropped(photoBox(width: 300, height: 7000), to: nil, pixelWidth: 300, pixelHeight: 7000, pageWidth: 1000))
        XCTAssertEqual(fitted.width / (fitted.height ?? 1), 300.0 / 7000, accuracy: 0.001)
        XCTAssertLessThanOrEqual(fitted.height ?? .infinity, Double(DrawingFormat.oldMaxHeight))
    }
}
