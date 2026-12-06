import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The drawing box's pieces for GoodNotes' pen gestures and the laser pointer (PenGestures.swift):
/// the laser drawn over the page, its Dot / Trail choice, the Pen Gestures switches in the paper
/// menu, the iPad's Ruler button, and the pen coming back after Circle to Lasso.

// MARK: The laser pointer, drawn

/// The laser's dot or trail over the page, at `origin` (where the page's 0, 0 is in this view) and
/// `scale` points per unit. Animates only while there is something to show; takes no touch.
struct LaserOverlay: View {
    let laser: LaserPointer
    var origin: CGPoint = .zero
    var scale: CGFloat = 1

    var body: some View {
        if laser.active {
            TimelineView(.animation) { timeline in
                Canvas { context, _ in
                    Self.paint(laser, at: timeline.date, in: &context, origin: origin, scale: scale)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// GoodNotes' laser red.
    static let red = Color(red: 1, green: 0.17, blue: 0.13)

    static func paint(_ laser: LaserPointer, at now: Date, in context: inout GraphicsContext, origin: CGPoint, scale: CGFloat) {
        let alpha = laser.opacity(at: now)
        guard alpha > 0 else { return }
        func at(_ p: SIMD2<Double>) -> CGPoint { CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale) }
        context.opacity = alpha
        // The glow as wider, fainter strokes under the line: no blur to work out each frame.
        let round = { (w: CGFloat) in StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round) }
        // Screen points, not the page's units: the same size at any zoom, as a pointer should be.
        if laser.style == .trail {
            for line in laser.lines {
                guard let first = line.first else { continue }
                var path = Path()
                if line.count == 1 {
                    let c = at(first)
                    path.addEllipse(in: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5))
                    context.fill(path, with: .color(red))
                } else {
                    path.addLines(line.map(at))
                    context.stroke(path, with: .color(red.opacity(0.14)), style: round(14))
                    context.stroke(path, with: .color(red.opacity(0.3)), style: round(8))
                    context.stroke(path, with: .color(red), style: round(3.5))
                    context.stroke(path, with: .color(.white.opacity(0.75)), style: round(1.2))
                }
            }
        } else if let dot = laser.dot {
            let c = at(dot)
            func disc(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
            context.fill(disc(14), with: .color(red.opacity(0.14)))
            context.fill(disc(10), with: .color(red.opacity(0.3)))
            context.fill(disc(6.5), with: .color(red))
            context.fill(disc(2.5), with: .color(.white.opacity(0.9)))
        }
    }
}

/// The iPad's laser, laid over the canvas where the page shows (the Mac's sits inside its page).
/// Reads where the page is only while the laser shows, so scrolling redraws nothing otherwise.
struct PageLaser: View {
    let controller: DrawingController

    var body: some View {
        if controller.laser.active {
            LaserOverlay(laser: controller.laser, origin: controller.pageOrigin, scale: controller.pageScale)
        }
    }
}

// MARK: The laser's options

/// The laser pointer's bar: Dot (follows the Pencil, or the pointer) or Trail (fades a second after).
struct LaserOptions: View {
    @Binding var style: DrawingTools.LaserStyle

    var body: some View {
        HStack(spacing: 8) {
            Picker("Laser", selection: $style) {
                Label("Dot", systemImage: "circle.fill").tag(DrawingTools.LaserStyle.dot)
                Label("Trail", systemImage: "scribble").tag(DrawingTools.LaserStyle.trail)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .help("Dot follows your Pencil; Trail draws a line that fades a second after")
            Text(style == .dot ? "Point at the page; nothing is saved" : "Draw to show; it fades, nothing is saved")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
        }
    }
}

// MARK: Pen Gestures in the paper menu

/// GoodNotes' Pen Gestures and Stylus switches, in the paper menu (and the ⋯ menu where it's narrow).
/// Each is this device's (DrawingTools is kept in its preferences, not the study).
struct PenGestureMenu: View {
    @Binding var tools: DrawingTools
    let controller: DrawingController

    var body: some View {
        Section("Pen Gestures") {
            Toggle(isOn: $tools.scribbleErase) { Label("Scribble to Erase", systemImage: "scribble") }
            Toggle(isOn: $tools.circleLasso) { Label("Circle to Lasso", systemImage: "lasso") }
            #if os(iOS)
            Toggle(isOn: Binding(get: { controller.ruler }, set: { controller.ruler = $0 })) { Label("Ruler", systemImage: "ruler") }
            // GoodNotes' "Disconnect Apple Pencil": a finger writes (two fingers scroll).
            Toggle(isOn: $tools.fingerDraws) { Label("Draw with Finger", systemImage: "hand.draw") }
            #else
            // The Mac's ruler: a mouse rules a line with Shift (StrokeStore), not a ruler to place.
            Text("Hold Shift for a Straight Line")
            #endif
        }
    }
}

#if os(iOS)
/// PencilKit's ruler on the page (two fingers move and turn it; the Pencil draws straight along it).
struct RulerButton: View {
    let controller: DrawingController
    var label = false

    var body: some View {
        Button { controller.ruler.toggle() } label: {
            Group {
                if label {
                    Label("Ruler", systemImage: "ruler").labelStyle(.titleAndIcon).padding(.horizontal, 8)
                } else {
                    Image(systemName: "ruler").frame(width: 34)
                }
            }
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8).fill(controller.ruler ? Theme.accent.opacity(0.18) : .clear))
            .contentShape(Rectangle())
        }
        .fixedSize()
        .help("Ruler: two fingers move and turn it; draw along it for a straight line")
        .accessibilityLabel("Ruler")
        .accessibilityValue(controller.ruler ? "On" : "Off")
        .accessibilityIdentifier("drawingRuler")
    }
}
#endif

// MARK: The pen comes back

/// After Circle to Lasso the lasso holds what the loop went round; once that's let go, the pen it
/// came from is back in hand (GoodNotes never leaves the pen). Choosing a tool forgets the way back.
struct PenGestureReturn: ViewModifier {
    @Binding var tools: DrawingTools
    let controller: DrawingController

    func body(content: Content) -> some View {
        content
            .onChange(of: controller.selected) { _, now in
                guard now == 0, controller.returnTool != nil else { return }
                #if os(macOS)
                // Let go by a click with the lasso: the mouse coming up does it (StrokeStore.end), so
                // a drag under way isn't cut in two.
                if NSEvent.pressedMouseButtons != 0 { return }
                #endif
                returnToPen()
            }
            .onChange(of: tools.mode) { _, now in
                if now != .lasso { controller.returnTool = nil }
                if now != .laser { controller.laser.clear() }
            }
    }

    private func returnToPen() {
        guard let back = controller.returnTool else { return }
        controller.returnTool = nil
        if tools.mode == .lasso { tools.select(back) }
    }
}
