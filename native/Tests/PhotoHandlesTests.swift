import CoreGraphics
import XCTest

/// Goodnotes' handles on a tapped photo (lane photo-handles, TextBoxes.swift): corners resize it
/// from the opposite corner with its shape kept, sides crop that edge with Crop Photo's Rectangle
/// crop, Rotate turns it; every box they make passes the format's checks and writes the archive's
/// line as server/drawings.py does (test_drawings.py test_photo_handles has the same line).
final class PhotoHandlesTests: XCTestCase {
    typealias Text = DrawingData.Text
    let uid = "0b5c3f1e-1111-4222-8333-c40900000077"
    /// The picture's size: 3:2, as the box.
    let pixels = CGSize(width: 600, height: 400)
    /// The page as a drag sees it: 1000 wide, as far down as it can grow.
    let page = CGSize(width: 1000, height: Double(DrawingFormat.maxHeight))

    func photo(x: Double = 100, y: Double = 100, width: Double = 300, height: Double = 200, padding: Double = 0) -> Text {
        var t = Text(x: x, y: y, width: width, size: 24, color: "ink", text: "")
        t.padding = padding
        t.height = height
        t.photo = uid
        return t
    }

    func checked(_ t: Text, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNoThrow(try DrawingFormat.checked(DrawingData(height: 24000, paper: "plain", strokes: [], texts: [t])), "\(t)", file: file, line: line)
    }

    func drag(_ t: Text, _ h: TextBoxes.Handle, by d: CGPoint, centred: Bool = false, pixels: CGSize? = nil) -> Text {
        let at = TextBoxes.handles(t, lift: 30, sides: true).first { $0.0 == h }!.1
        return TextBoxes.dragged(t, h, from: at, to: CGPoint(x: at.x + d.x, y: at.y + d.y), centred: centred, page: page, pixels: pixels ?? self.pixels)
    }

    // MARK: Which handles show, and which a touch takes

    /// Fails on main, whose tapped photo has only its two side pills: a touch on a corner moved it.
    func testATouchOnAPhotosCornerTakesTheCornerNotTheBox() {
        let t = photo()
        XCTAssertEqual(TextBoxes.handle(at: CGPoint(x: 101, y: 99), of: t, reach: 10), .corner(0))
        XCTAssertEqual(TextBoxes.handle(at: CGPoint(x: 400, y: 300), of: t, reach: 10), .corner(2))
        XCTAssertEqual(TextBoxes.handle(at: CGPoint(x: 250, y: 330), of: t, reach: 10), .rotate, "Rotate sits 30 under the bottom edge")
        // Without the picture's size a side drag changes nothing (main's pill made the photo smaller).
        XCTAssertEqual(TextBoxes.dragged(t, .left, from: CGPoint(x: 100, y: 200), to: CGPoint(x: 160, y: 200), centred: false, page: page), t)
    }

    func testAPhotoHasCornersSidesAndRotateAndWordsKeepTheirPills() {
        let kinds = TextBoxes.handles(photo(), lift: 30, sides: true).map(\.0)
        XCTAssertEqual(kinds, [.corner(0), .corner(1), .corner(2), .corner(3), .left, .right, .top, .bottom, .rotate])
        XCTAssertEqual(TextBoxes.handles(photo(), lift: 30, sides: false).map(\.0), [.corner(0), .corner(1), .corner(2), .corner(3), .rotate])
        var words = photo(); words.photo = nil; words.text = "Grace"; words.height = nil
        XCTAssertEqual(TextBoxes.handles(words, lift: 30, sides: true).map(\.0), [.left, .right])
        XCTAssertEqual(TextBoxes.label(.corner(0), photo: true), "Resize from the top left corner")
        XCTAssertEqual(TextBoxes.label(.top, photo: true), "Crop the top edge")
        XCTAssertEqual(TextBoxes.label(.left, photo: false), "Resize left")
    }

    func testSidesShowOnlyAsCropWouldAndWhenThereIsRoom() {
        XCTAssertTrue(TextBoxes.photoSides(photo(), pixels: pixels, scale: 1))
        XCTAssertFalse(TextBoxes.photoSides(photo(), pixels: nil, scale: 1), "the picture still coming from iCloud")
        var loop = photo(); loop.crop = [0.2, 0.2, 0.8, 0.25, 0.85, 0.7, 0.5, 0.9, 0.15, 0.6]
        XCTAssertFalse(TextBoxes.photoSides(loop, pixels: pixels, scale: 1), "a Freehand crop's edge isn't a line")
        var locked = photo(); locked.locked = true
        XCTAssertFalse(TextBoxes.photoSides(locked, pixels: pixels, scale: 1))
        XCTAssertFalse(TextBoxes.photoSides(photo(width: 120, height: 80), pixels: pixels, scale: 0.5), "40 points down on screen")
        XCTAssertTrue(TextBoxes.photoSides(photo(width: 120, height: 80), pixels: pixels, scale: 1))
    }

    func testTheNearestHandleWins() {
        // A small photo: the top left corner and the top side are 20 apart.
        let t = photo(width: 40, height: 40)
        XCTAssertEqual(TextBoxes.handle(at: CGPoint(x: 103, y: 100), of: t, reach: 24, sides: true), .corner(0))
        XCTAssertEqual(TextBoxes.handle(at: CGPoint(x: 117, y: 100), of: t, reach: 24, sides: true), .top)
    }

    // MARK: Corners

    func testACornerResizesFromTheOppositeCornerItsShapeKept() {
        let bigger = drag(photo(), .corner(2), by: CGPoint(x: 150, y: 100))
        XCTAssertEqual([bigger.x, bigger.y, bigger.width, bigger.height], [100, 100, 450, 300])
        let smaller = drag(photo(), .corner(0), by: CGPoint(x: 150, y: 100))
        XCTAssertEqual([smaller.x, smaller.y, smaller.width, smaller.height], [250, 200, 150, 100], "the bottom right corner stays")
        let centred = drag(photo(), .corner(1), by: CGPoint(x: 30, y: -20), centred: true)
        XCTAssertEqual(DrawingTexts.center(centred), DrawingTexts.center(photo()))
        XCTAssertEqual(centred.width / (centred.height ?? 1), 1.5, accuracy: 0.01)
        // Padding: the box's corner is the handle; the photo inside keeps its shape.
        let padded = drag(photo(padding: 16), .corner(2), by: CGPoint(x: 150, y: 100))
        XCTAssertEqual([padded.x, padded.y, padded.width, padded.height], [100, 100, 450, 300])
        for t in [bigger, smaller, centred, padded] { checked(t) }
    }

    func testACornerStopsAtTheLimitsAndALongScreenshotIsLeftAlone() {
        let least = drag(photo(), .corner(2), by: CGPoint(x: -1000, y: -1000))
        XCTAssertEqual(least.width, DrawingFormat.leastTextWidth)
        let most = drag(photo(), .corner(2), by: CGPoint(x: 3000, y: 2000))
        XCTAssertEqual(most.width, 1000 - 100, accuracy: 0.1, "to the page's edge, the opposite corner staying")
        XCTAssertEqual(most.x, 100)
        // A long screenshot (1:150) placed 40 wide: no size keeps both 40 wide and the height cap.
        let long = photo(width: 40, height: 6000)
        XCTAssertEqual(drag(long, .corner(2), by: CGPoint(x: 500, y: 500)), long)
        // A tall one grows only to the first page's height.
        let tall = drag(photo(width: 100, height: 4000), .corner(2), by: CGPoint(x: 900, y: 9000))
        XCTAssertLessThanOrEqual(tall.height ?? 0, Double(DrawingFormat.oldMaxHeight) - 1)
        for t in [least, most, tall] { checked(t) }
    }

    func testATurnedPhotoResizesAlongItsOwnCorners() {
        var t = photo(x: 400); t.angle = 90
        // Turned a quarter, its bottom right corner shows at the page's bottom left.
        let at = TextBoxes.handles(t, lift: 30, sides: true).first { $0.0 == .corner(2) }!.1
        let anchor = DrawingTexts.corners(t)[0]
        let out = TextBoxes.dragged(t, .corner(2), from: at, to: CGPoint(x: at.x - 100, y: at.y + 150), centred: false, page: page)
        XCTAssertEqual(out.width, 450, accuracy: 0.2)
        XCTAssertEqual(DrawingTexts.corners(out)[0].x, anchor.x, accuracy: 0.2, "the opposite corner stays")
        XCTAssertEqual(DrawingTexts.corners(out)[0].y, anchor.y, accuracy: 0.2)
        checked(out)
    }

    // MARK: Sides

    func testASideCropsThatEdgeAndTheOthersStay() {
        let t = photo()
        let left = drag(t, .left, by: CGPoint(x: 60, y: 0))
        XCTAssertEqual(left.crop, [0.2, 0.0, 1.0, 0.0, 1.0, 1.0, 0.2, 1.0])
        XCTAssertEqual([left.x, left.y, left.width, left.height], [160, 100, 240, 200])
        let bottom = drag(t, .bottom, by: CGPoint(x: 0, y: -50))
        XCTAssertEqual(bottom.crop, [0.0, 0.0, 1.0, 0.0, 1.0, 0.75, 0.0, 0.75])
        XCTAssertEqual([bottom.x, bottom.y, bottom.width, bottom.height], [100, 100, 300, 150])
        // Out again past the photo's edge: the whole photo, no crop.
        let back = drag(left, .left, by: CGPoint(x: -200, y: 0))
        XCTAssertNil(back.crop)
        XCTAssertEqual([back.x, back.y, back.width, back.height], [100, 100, 300, 200])
        for b in [left, bottom, back] { checked(b) }
    }

    func testASideCropStopsAtTwoPercentAndFortyUnits() {
        // 1000 by 666.7: 2% is 20 units, so 40 units wins.
        let right = drag(photo(x: 0, y: 100, width: 1000, height: 666.7), .right, by: CGPoint(x: -5000, y: 0))
        XCTAssertEqual(right.width, 40, accuracy: 0.1)
        XCTAssertEqual(right.crop, [0.0, 0.0, 0.04, 0.0, 0.04, 1.0, 0.0, 1.0])
        // A thin crop already under 40 units isn't made bigger by a drag in.
        var thin = photo(); thin.crop = [0.0, 0.0, 1.0, 0.0, 1.0, 0.02, 0.0, 0.02]; thin.height = 4
        let still = drag(thin, .bottom, by: CGPoint(x: 0, y: -30))
        XCTAssertEqual(still.crop, thin.crop)
        checked(right)
    }

    func testABlankBandGoesFirst() {
        // The lasso's Resize can leave a photo's box taller than its picture: 300 by 400 for 3:2.
        let t = photo(width: 300, height: 400)
        let top = drag(t, .top, by: CGPoint(x: 0, y: 100))
        XCTAssertNil(top.crop, "the band above the picture went, not the picture")
        XCTAssertEqual([top.x, top.y, top.width, top.height], [100, 200, 300, 200])
        checked(top)
    }

    func testAnOutwardSideStopsAtTheHeightCap() {
        // A 1:20 screenshot cropped to its top 5%, shown 1000 wide.
        let tall = CGSize(width: 500, height: 10000)
        var t = photo(x: 0, y: 100, width: 1000, height: 1000)
        t.crop = [0.0, 0.0, 1.0, 0.0, 1.0, 0.05, 0.0, 0.05]
        let out = drag(t, .bottom, by: CGPoint(x: 0, y: 30000), pixels: tall)
        XCTAssertLessThanOrEqual(out.height ?? 0, Double(DrawingFormat.oldMaxHeight) - 1)
        XCTAssertNotNil(out.crop)
        checked(out)
    }

    func testATurnedPhotoCropsAlongItsOwnSide() {
        var t = photo(); t.angle = 90
        // Its right side shows at the bottom of the page; dragging it up crops the photo's right.
        let at = TextBoxes.handles(t, lift: 30, sides: true).first { $0.0 == .right }!.1
        let out = TextBoxes.dragged(t, .right, from: at, to: CGPoint(x: at.x, y: at.y - 60), centred: false, page: page, pixels: pixels)
        XCTAssertEqual(out.crop, [0.0, 0.0, 0.8, 0.0, 0.8, 1.0, 0.0, 1.0])
        XCTAssertEqual(out.angle, 90)
        // The left side, at the top of the page, didn't move.
        XCTAssertEqual(DrawingTexts.corners(out)[0].y, DrawingTexts.corners(t)[0].y, accuracy: 0.2)
        checked(out)
    }

    func testAPhotoAtThePagesEdgeKeepsItsFarEdges() {
        let edge = photo(x: 0, y: 0, width: 300, height: 200)
        let top = drag(edge, .top, by: CGPoint(x: 0, y: 40))
        XCTAssertEqual([top.x, top.y, top.width, top.height], [0, 40, 300, 160])
        let right = drag(photo(x: 700, y: 100), .left, by: CGPoint(x: 30, y: 0))
        XCTAssertEqual(right.x + right.width, 1000, accuracy: 0.1)
        let deep = drag(photo(x: 100, y: 23600, width: 300, height: 200), .bottom, by: CGPoint(x: 0, y: -40))
        XCTAssertEqual(deep.y, 23600)
        for t in [top, right, deep] { checked(t) }
    }

    // MARK: Rotate

    func testRotateTurnsAboutTheCentreAndStaysInRange() {
        let t = photo()
        let c = DrawingTexts.center(t)
        let at = CGPoint(x: c.x, y: 330)
        let quarter = TextBoxes.dragged(t, .rotate, from: at, to: CGPoint(x: c.x - 200, y: c.y), centred: false, page: page)
        XCTAssertEqual(quarter.angle, 90, accuracy: 0.1)
        XCTAssertEqual(DrawingTexts.center(quarter), c)
        var near = photo(); near.angle = 170
        let past = TextBoxes.dragged(near, .rotate, from: CGPoint(x: c.x + 100, y: c.y), to: CGPoint(x: c.x + 100 * cos(.pi / 9), y: c.y + 100 * sin(.pi / 9)), centred: false, page: page)
        XCTAssertEqual(past.angle, -170, accuracy: 0.1, "170 + 20 comes round to -170")
        for t in [quarter, past] { checked(t) }
    }

    // MARK: The archive

    func testACroppedTurnedBoxWritesTheArchiveLineAsTheServerDoes() throws {
        var t = drag(photo(), .left, by: CGPoint(x: 60, y: 0))
        t = TextBoxes.dragged(t, .rotate, from: CGPoint(x: 280, y: 330), to: CGPoint(x: 80, y: 200), centred: false, page: page)
        let json = StudyExport.serverJSON(try DrawingFormat.checked(DrawingData(height: 800, paper: "plain", strokes: [], texts: [t])))
        // The same line is in test_drawings.py's test_photo_handles.
        XCTAssertTrue(json.contains(#""texts":[{"x":160.0,"y":100.0,"width":240.0,"size":24.0,"color":"ink","text":"","padding":0.0,"angle":90.0,"height":200.0,"photo":"\#(uid)","crop":[0.2,0.0,1.0,0.0,1.0,1.0,0.2,1.0]}]"#), json)
    }

    func testEachKindOfDragHasItsCounter() {
        XCTAssertEqual(PhotoHandlesUse.feature(.corner(3)), .photoResize)
        XCTAssertEqual(PhotoHandlesUse.feature(.top), .photoCropEdge)
        XCTAssertEqual(PhotoHandlesUse.feature(.rotate), .photoRotate)
        XCTAssertNil(PhotoHandlesUse.feature(.inside))
    }
}
