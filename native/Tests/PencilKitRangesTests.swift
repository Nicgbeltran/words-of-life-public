import PencilKit
import XCTest

/// PencilKit 27 keeps a masked stroke's `maskedPathRanges` from when its path or mask was set (or it
/// was made, or read from a drawing's data), against the transform it had then; 26 read them against
/// the transform it had when asked (PencilKitRangeProbeTests). Saved, a moved dashed or erased stroke
/// must still be read where it shows on its own path (PencilStyles.unmoved). Each of these lost ink
/// on macOS 27.0.1 before the fix, and passes on 26 and 27 after it.
final class PencilKitRangesTests: XCTestCase {
    /// As the drawing box saves: converted from PencilKit and checked (rounded) as the store keeps it.
    func save(_ strokes: [PKStroke]) -> [DrawingData.Stroke] {
        let back = PencilConversion.strokes(PKDrawing(strokes: strokes), width: DrawingFormat.width, height: 600)
        return (try? DrawingFormat.checked(DrawingData(height: 600, paper: "plain", strokes: back)))?.strokes ?? []
    }

    func pencilKit(_ stroke: DrawingData.Stroke) -> PKStroke {
        PencilConversion.pencilKit(DrawingData(height: 600, paper: "plain", strokes: [stroke]), width: DrawingFormat.width).strokes[0]
    }

    func testLoadedPenCopyPreservesUntouchedBodiesButConvertsRealEdits() throws {
        let pen = DrawingData.Stroke(tool: "pen", color: "red", size: 8,
            points: [[100, 100, 0.2], [140, 190, 0.8], [210, 110, 0.35], [300, 180, 0.6]])
        let data = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [pen])
        let native = PencilConversion.pencilKit(data, width: DrawingFormat.width)
        let loaded = PencilConversion.LoadedStrokes(data.strokes, shown: native)
        for height in [700, 900, 1300] {
            XCTAssertEqual(loaded.strokes(native, width: DrawingFormat.width, height: height, pageWidth: 1300), [pen])
        }
        let moved = native.transformed(using: CGAffineTransform(translationX: 100, y: 50))
        let converted = loaded.strokes(moved, width: DrawingFormat.width, height: 1300, pageWidth: 1300)
        XCTAssertNotEqual(converted, [pen], "matching a creation date alone must never undo a lasso move")
        XCTAssertEqual(converted, PencilConversion.strokes(moved, width: DrawingFormat.width, height: 1300, pageWidth: 1300))
        XCTAssertEqual(converted.first?.points.first?[0], 200)
        XCTAssertEqual(converted.first?.points.first?[1], 150)
        XCTAssertEqual(try XCTUnwrap(converted.first?.size) * 650 / 1300, 4, accuracy: 0.05)
        var recoloured = native.strokes
        recoloured[0].ink = PKInk(.pen, color: PencilConversion.inkColor("blue"))
        XCTAssertEqual(loaded.strokes(PKDrawing(strokes: recoloured), width: DrawingFormat.width, height: 700, pageWidth: 1300).first?.color, "blue")
        var erased = native.strokes
        let mask = InkMask(rect: CGRect(x: 80, y: 80, width: 100, height: 150))
        erased[0].mask = mask
        let cut = PKDrawing(strokes: erased)
        XCTAssertEqual(loaded.strokes(cut, width: DrawingFormat.width, height: 700, pageWidth: 1300),
                       PencilConversion.strokes(cut, width: DrawingFormat.width, height: 700, pageWidth: 1300), "a pixel erase must not reuse the loaded full path")
    }

    /// The iPad's Duplicate before this fix: moved, then its path set (a moment of its own). On 27
    /// the copy read its ranges where the moved line crosses its own mask, and saved as a sliver.
    func testADashedCopyWhosePathWasSetWhileMovedSavesWhole() {
        let diagonal = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 100, 0.5], [124, 124, 0.5]], dash: "dashed")
        var copy = pencilKit(diagonal)
        copy.transform = CGAffineTransform(translationX: 24, y: 24)
        copy.path = PKStrokePath(controlPoints: Array(copy.path), creationDate: copy.path.creationDate.addingTimeInterval(0.001))
        XCTAssertEqual(PencilStyles.unmoved(copy).maskedPathRanges, pencilKit(diagonal).maskedPathRanges, "read on its own path")
        let saved = save([copy])
        XCTAssertEqual(saved.map(\.points), [[[124, 124, 0.5], [148, 148, 0.5]]])
        XCTAssertEqual(saved.first?.dash, "dashed")
    }

    /// A dashed line the lasso moved, then read back from the drawing's data (a checkpoint, undo,
    /// a drawing opened from its bytes): PencilKit 27 works its ranges out on the moved path at once.
    func testAMovedDashedLineReadFromDataSavesWhole() throws {
        let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 200, 0.5], [300, 200, 0.5]], dash: "dashed")
        var moved = pencilKit(line)
        moved.transform = CGAffineTransform(translationX: 0, y: 50)
        let read = try PKDrawing(data: PKDrawing(strokes: [moved]).dataRepresentation()).strokes
        let made = PKStroke(ink: moved.ink, path: moved.path, transform: moved.transform, mask: moved.mask, randomSeed: moved.randomSeed)
        for strokes in [read, [made]] {
            let back = save(strokes)
            XCTAssertEqual(back.map(\.points), [[[100, 250, 0.5], [300, 250, 0.5]]])
            XCTAssertEqual(back.first?.dash, "dashed")
        }
    }

    /// A pen stroke PencilKit's eraser cut in two (a mask, no marks of ours), duplicated off its mask
    /// as the iPad's Duplicate did: both pieces, where the copy is. On 27 before the fix, nothing.
    func testAnErasedPenStrokeCopiedOffItsMaskKeepsBothPieces() {
        let pen = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: (0...20).map { [100 + Double($0) * 10, 300, 0.5] })
        var erased = pencilKit(pen)
        let band = CGPath(rect: CGRect(x: 0, y: 280, width: 400, height: 40), transform: nil)
        erased.mask = InkMask(cgPath: band.subtracting(CGPath(rect: CGRect(x: 190, y: 0, width: 20, height: 600), transform: nil)))
        XCTAssertEqual(erased.maskedPathRanges.count, 2)
        var copy = erased
        copy.transform = CGAffineTransform(translationX: 0, y: 200)
        copy.path = PKStrokePath(controlPoints: Array(copy.path), creationDate: copy.path.creationDate.addingTimeInterval(0.001))
        let parts = save([copy])
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(parts.allSatisfy { $0.points.allSatisfy { $0[1] == 500 } })
        XCTAssertEqual(parts.first?.points.first?[0] ?? 0, 100, accuracy: 0.01)
        XCTAssertLessThan(parts.first?.points.last?[0] ?? 999, 192)
        XCTAssertGreaterThan(parts.last?.points.first?[0] ?? 0, 208)
        XCTAssertEqual(parts.last?.points.last?[0] ?? 0, 300, accuracy: 0.01)
    }

    /// Nothing that was saved reads back differently: a stroke made from the format has no transform,
    /// and `unmoved` leaves an unmasked stroke as it is.
    func testStrokesFromTheFormatReadBackTheSame() {
        let strokes: [DrawingData.Stroke] = [
            .init(tool: "pen", color: "ink", size: 4, points: [[100, 200, 0.5], [300, 200, 0.5]], dash: "dashed"),
            .init(tool: "brush", color: "blue", size: 4, points: [[10, 300, 0.1], [60, 300, 0.9]], dash: "dotted"),
            .init(tool: "pen", color: "ink", size: 2, points: [[0, 380, 0.5], [10, 380, 0.5], [20, 380, 0.5]]),
        ]
        let pk = PencilConversion.pencilKit(DrawingData(height: 600, paper: "plain", strokes: strokes), width: DrawingFormat.width)
        let saved = save(pk.strokes)
        XCTAssertEqual(Array(saved.prefix(2)), Array(strokes.prefix(2)), "the dashed and dotted lines, point for point")
        let again = save(PencilConversion.pencilKit(DrawingData(height: 600, paper: "plain", strokes: saved), width: DrawingFormat.width).strokes)
        XCTAssertEqual(again, saved, "and opened and saved again, the same")
        let plain = pk.strokes[2]
        XCTAssertEqual(PencilStyles.unmoved(plain).path.creationDate, plain.path.creationDate)
        XCTAssertNil(PencilStyles.unmoved(plain).mask)
    }
}
