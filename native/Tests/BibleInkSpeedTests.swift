import PencilKit
import SwiftData
import XCTest

/// Lane bible-ink-speed (2026-11-09): a new sermon's page as if Add room had been pressed three times
/// each way, and finer pens that reach what he has saved.
@MainActor
final class BibleInkSpeedTests: XCTestCase {
    private func json(_ row: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: row) }

    private func saved(_ sizes: [Double], size: Int, styles: [String]? = nil) -> [String: Any] {
        var row: [String: Any] = ["colors": ["ink", "red"], "color": 1, "sizes": sizes, "size": size]
        if let styles { row["styles"] = styles }
        return row
    }

    func testANewSermonsPageIsThreePressesOfAddRoomBiggerEachWay() {
        let usual = DrawingTools()
        let steps = 3 * DrawingFormat.roomStep
        XCTAssertEqual(SermonTemplates.blankWidth, usual.width + steps, "Add room → three times")
        XCTAssertEqual(SermonTemplates.blankHeight, 3 * usual.height + steps, "Add room ↓ three times, from the tall page it was")
        XCTAssertEqual(SermonTemplates.page(paper: "lined", headings: ["One", "Two"])?.width, SermonTemplates.blankWidth, "a template's page too")
        XCTAssertLessThanOrEqual(SermonTemplates.blankWidth, DrawingFormat.maxWidth)
        XCTAssertLessThanOrEqual(SermonTemplates.blankHeight, DrawingFormat.maxHeight)
    }

    func testAPensThreeSavedThicknessesKeepTheirPlaceBelowTwoFinerOnes() throws {
        let data = try json(["ball": saved([1.8, 2.8, 4.2], size: 0, styles: ["solid", "dashed", "solid"]), "brush": saved([3, 5, 9], size: 2), "pencil": saved([2, 3.5, 6], size: 1)])
        let tools = try JSONDecoder().decode(DrawingTools.self, from: data)
        XCTAssertEqual(tools.ball.sizes, [1, 1.4, 1.8, 2.8, 4.2])
        XCTAssertEqual(tools.ball.currentSize, 1.8, "the one he had in hand")
        XCTAssertEqual(tools.ball.styles, [.solid, .solid, .solid, .dashed, .solid], "each style stays with its thickness")
        XCTAssertEqual(tools.brush.sizes, [1.5, 2.2, 3, 5, 9])
        XCTAssertEqual(tools.brush.currentSize, 9)
        XCTAssertEqual(tools.pencil.sizes, [1.2, 1.6, 2, 3.5, 6])
        XCTAssertEqual(tools.pencil.currentSize, 3.5)
        XCTAssertEqual(tools.ball.colors, ["ink", "red"], "his colours")
        // Saved and read again it's as it was: not widened twice.
        let again = try JSONDecoder().decode(DrawingTools.self, from: JSONEncoder().encode(tools))
        XCTAssertEqual(again.ball, tools.ball)
        XCTAssertEqual(again.brush, tools.brush)
        XCTAssertEqual(again.pencil, tools.pencil)
    }

    func testAFinerThicknessHeAlreadyHasIsntAddedAgain() throws {
        let tools = try JSONDecoder().decode(DrawingTools.self, from: json(["ball": saved([1.2, 2, 4], size: 1)]))
        XCTAssertEqual(tools.ball.sizes, [1, 1.2, 2, 4], "only what's finer than his finest")
        XCTAssertEqual(tools.ball.currentSize, 2)
    }

    func testTheOtherToolsKeepTheirThree() throws {
        let tools = try JSONDecoder().decode(DrawingTools.self, from: json(["marker": saved([14, 22, 32], size: 1), "eraser": saved([10, 24, 48], size: 1)]))
        XCTAssertEqual(tools.marker.sizes, [14, 22, 32])
        XCTAssertEqual(tools.eraser.sizes, [10, 24, 48])
    }

    func testANewPensFinerThicknessesAreThereWithTheUsualOneInHand() {
        XCTAssertEqual(DrawingTools().ball.sizes, [1, 1.4, 1.8, 2.8, 4.2])
        XCTAssertEqual(DrawingTools().ball.currentSize, 2.8)
        XCTAssertEqual(DrawingTools().ball.styles.count, 5)
    }

    func testTheBiblesChoiceStaysOnTheThicknessItWas() throws {
        let suite = "bible-ink-speed-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try json(["pen": "ball", "color": "blue", "size": 0]), forKey: ScriptureInkState.choiceKey)
        var state = ScriptureInkState()
        state.tools = DrawingTools()
        state.loadChoice(defaults)
        XCTAssertEqual(state.inkPen.size, 1.8, "his thinnest then, not the new thinnest")
        state.sizeIndex = 0
        state.saveChoice(defaults)
        var next = ScriptureInkState()
        next.tools = DrawingTools()
        next.loadChoice(defaults)
        XCTAssertEqual(next.inkPen.size, 1, "a choice made since is taken as it is")
    }

    func testAFineStrokeKeepsItsSizeThroughPencilKitAndTheFormat() throws {
        for size in [1.0, 1.4] {
            let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: size, points: (0..<20).map { [100 + Double($0) * 8, 200, 0.5] })
            let page = DrawingData(width: SermonTemplates.blankWidth, height: SermonTemplates.blankHeight, paper: "plain", strokes: [stroke])
            let drawn = PencilConversion.pencilKit(page, width: DrawingFormat.width)
            let back = try XCTUnwrap(PencilConversion.strokes(drawn, width: DrawingFormat.width, height: page.height, pageWidth: page.width).first)
            XCTAssertEqual(back.size, size, accuracy: 0.11, "kept at its width")
            XCTAssertEqual(back.points.first?[0] ?? 0, 100, accuracy: 1, "where it was written")
            let again = DrawingData(width: page.width, height: page.height, paper: "plain", strokes: [back])
            XCTAssertNoThrow(try DrawingFormat.checked(again), "the format takes it")
        }
    }

    func testAPictureOfAWidePageIsAsLargeAsTheUsualPage() {
        func page(width: Int, from x0: Double, to x1: Double) -> DrawingData {
            let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[x0, 200, 0.5], [x1, 260, 0.5]])
            return DrawingData(width: width, height: 3000, paper: "plain", strokes: [stroke])
        }
        let usual = DrawingPicture.area(page(width: 1000, from: 100, to: 500))
        XCTAssertEqual(usual, CGRect(x: 0, y: 0, width: 1000, height: 3000), "a page of the usual width shows whole, as ever")
        let left = DrawingPicture.area(page(width: 1900, from: 100, to: 500))
        XCTAssertEqual(left.width, DrawingFormat.width, accuracy: 0.5, "writing in the first part: as large as on the usual page")
        XCTAssertLessThan(left.height, 3000, "and the empty foot left off")
        let right = DrawingPicture.area(page(width: 1900, from: 1200, to: 1700))
        XCTAssertLessThanOrEqual(right.minX, 1200)
        XCTAssertGreaterThanOrEqual(right.maxX, 1700, "writing in the added room is in the picture")
        XCTAssertEqual(right.width, DrawingFormat.width, accuracy: 0.5)
        let across = DrawingPicture.area(page(width: 1900, from: 100, to: 1700))
        XCTAssertGreaterThanOrEqual(across.width, 1600, "writing across all of it: all of it")
        let empty = DrawingData(width: 1900, height: 3000, paper: "plain", strokes: [])
        XCTAssertEqual(DrawingPicture.area(empty).width, 1900)
    }

    func testPenSetsSavedWithThreeWidenToo() throws {
        var tools = DrawingTools()
        var pens = tools.pens
        pens.ball.sizes = [2, 3, 4]
        pens.ball.size = 0
        pens.ball.styles = [.solid, .solid, .solid]
        tools.use(pens)
        XCTAssertEqual(tools.ball.sizes, [1, 1.4, 2, 3, 4])
        XCTAssertEqual(tools.ball.currentSize, 2)
    }
}
