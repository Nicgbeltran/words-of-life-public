import Foundation

#if DEBUG
/// Debug builds only: `WOL_DRAWING_OPEN` steps for the Tape and Shapes tools and dotted paper
/// (docs/native-plan.md decision 76), on the demo drawing (`WOL_DEMO=drawing`):
///   ts-demo     dotted paper, and shapes and tape on the sample's lines (tape over the blue line
///               and half the written one)
///   ts-reveal   lift the first tape (as a tap does);  ts-revealall  Reveal All
///   ts-shapes   take up the Shapes tool (a rectangle, filled);  ts-tape  the Tape tool
///   ts-choose   choose the first shape, as the lasso does, for the Object Menu
extension DebugScene {
    static let tapeShapesDemo: (shapes: [DrawingData.Shape], tapes: [DrawingData.Tape]) = (
        [DrawingData.Shape(kind: "rect", points: [[60, 330], [640, 330], [640, 390], [60, 390]], color: "blue", size: 3, fill: "#fef08a"),
         DrawingData.Shape(kind: "ellipse", points: [[690, 320], [920, 320], [920, 420], [690, 420]], color: "red", size: 4),
         DrawingData.Shape(kind: "arrow", points: [[640, 560], [860, 500]], color: "green", size: 4),
         DrawingData.Shape(kind: "diamond", points: [[900, 30], [980, 30], [980, 110], [900, 110]], color: "purple", size: 2, fill: "purple")],
        [DrawingData.Tape(color: "#f9a8d4", pattern: "stripes", size: 52, points: [[100, 460], [720, 460]]),
         DrawingData.Tape(color: "#93c5fd", size: 110, points: [[500, 210], [890, 210]]),
         DrawingData.Tape(color: "#fcd34d", pattern: "dots", size: 34, points: [[60, 545], [300, 565], [520, 535]])]
    )

    static func tapeShapesStep(_ step: String, tools: inout DrawingTools, controller: DrawingController) {
        switch step {
        case "ts-demo":
            tools.paper = "dotted"
            #if os(macOS)
            guard let store = controller.surface as? StrokeStore else { return }
            store.shapeList = tapeShapesDemo.shapes
            store.tapeList = tapeShapesDemo.tapes
            #else
            guard let canvas = controller.surface as? DrawingCanvas.Coordinator else { return }
            canvas.extras.setShapes(tapeShapesDemo.shapes)
            canvas.extras.setTapes(tapeShapesDemo.tapes)
            #endif
            controller.changes += 1
        case "ts-reveal", "ts-revealall":
            #if os(macOS)
            guard let store = controller.surface as? StrokeStore, let first = store.tapeList.first else { return }
            if step == "ts-reveal" { store.extras.toggleReveal(first) } else { store.perform(.revealTape(true)) }
            #else
            guard let canvas = controller.surface as? DrawingCanvas.Coordinator else { return }
            if step == "ts-reveal" { canvas.extras.toggleReveal(0) } else { canvas.extras.performObjects(.revealTape(true)) }
            #endif
        case "ts-shapes":
            tools.select(.shapes)
            tools.shapeKind = "rect"
            tools.shapeFill = "#fef08a"
        case "ts-tape":
            tools.select(.tape)
        case "ts-choose":
            tools.select(.lasso)
            #if os(macOS)
            guard let store = controller.surface as? StrokeStore, let s = store.shapeList.first?.points.first else { return }
            var lasso = tools
            lasso.mode = .lasso
            store.begin([s[0], s[1] + 30, 0.5], tools: lasso)
            store.end(height: tools.height, tools: lasso, at: [s[0], s[1] + 30, 0.5])
            #else
            guard let canvas = controller.surface as? DrawingCanvas.Coordinator else { return }
            canvas.extras.deselect()
            canvas.extras.selectedShapes = [0]
            canvas.extras.updateSelection()
            #endif
        default:
            break
        }
    }
}
#endif
