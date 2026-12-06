import SwiftUI

/// GoodNotes' pen settings (decision 79), opened by tapping the pen in hand again: Pressure
/// Sensitivity for the fountain and brush pens, Stroke Stabilization for the pens and the
/// highlighter, Draw in Straight Line for the highlighter, and Draw and Hold for every pen; a
/// sample line shows what each does. Kept with the pens on this device (DrawingTools).
struct PenSettingsEditor: View {
    @Binding var tools: DrawingTools

    var body: some View {
        let mode = tools.mode
        VStack(alignment: .leading, spacing: 14) {
            Text(Self.title(mode)).font(.headline)
            Text(Self.about(mode)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Canvas { context, area in
                let scale: CGFloat = 1.6
                let feel = tools.feel
                // With stabilization, the shaky line as the hand wrote it, faint, under the line drawn.
                if feel.stabilization > 0, !(mode == .marker && tools.straightMarker) {
                    var shaky = PenSample.stroke(mode: mode, color: tools.color, size: tools.size, style: .solid, in: area, scale: scale,
                                                 shake: true)
                    shaky.tool = "pen"
                    shaky.color = "#9ca3af"
                    shaky.size = 1
                    context.withCGContext { cg in
                        cg.scaleBy(x: scale, y: scale)
                        StrokeArt.draw(shaky, in: cg, dark: false)
                    }
                }
                let sample = PenSample.stroke(mode: mode, color: tools.color, size: tools.size, style: tools.presets.currentStyle, in: area,
                                              scale: scale, shake: feel.stabilization > 0, tools: tools)
                context.withCGContext { cg in
                    cg.scaleBy(x: scale, y: scale)
                    StrokeArt.draw(sample, in: cg, dark: false)
                }
            }
            .frame(height: 96)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
            .accessibilityHidden(true)
            if DrawingTools.sensitiveModes.contains(mode) {
                slider("Pressure Sensitivity", value: Binding(get: { tools.feel.sensitivity }, set: { tools.feel.sensitivity = $0 }),
                       low: "Min", high: "Max",
                       note: "How much the line widens as you press. Min still follows pressure a little.")
            }
            if DrawingTools.steadiedModes.contains(mode) {
                slider("Stroke Stabilization", value: Binding(get: { tools.feel.stabilization }, set: { tools.feel.stabilization = $0 }),
                       low: "Off", high: "Max",
                       note: "Smooths small shakes: the line follows a little behind the pen.")
            }
            if mode == .marker {
                Toggle("Draw in Straight Line", isOn: $tools.straightMarker)
                    .help("However the hand wanders, a straight line from where it starts to where it ends")
            }
            Toggle("Draw and Hold for Shapes", isOn: $tools.snapShapes)
                .help("Hold still at the end of a stroke and it becomes the shape it looks like")
            if tools.feel != DrawingTools.Feel() || (mode == .marker && tools.straightMarker) {
                Button("Restore Defaults") {
                    tools.feel = DrawingTools.Feel()
                    if mode == .marker { tools.straightMarker = false }
                }
                .font(.callout)
            }
        }
        .padding(16)
        .frame(width: 330)
    }

    private func slider(_ title: String, value: Binding<Double>, low: String, high: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int((value.wrappedValue * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: 0...1) {
                Text(title)
            } minimumValueLabel: {
                Text(low).font(.caption)
            } maximumValueLabel: {
                Text(high).font(.caption)
            }
            Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    static func title(_ mode: DrawingTools.Mode) -> String {
        switch mode {
        case .brush: "Brush Pen"
        case .pencil: "Pencil"
        case .marker: "Highlighter"
        default: "Pen"
        }
    }

    static func about(_ mode: DrawingTools.Mode) -> String {
        #if os(macOS)
        let pressure = "A mouse has no pressure: "
        switch mode {
        case .brush: return pressure + "the brush is fuller as you slow down and finer as you move quickly, tapering as you let go."
        case .pencil: return pressure + "the pencil draws its grain at a middle shade. On the iPad it shades with the Pencil."
        case .marker: return "See-through, over what's written."
        default: return "An even line, as on the iPad, however hard the Pencil presses there."
        }
        #else
        switch mode {
        case .brush: return "Highly pressure-sensitive: a hairline at a touch, bold when pressed. A finger draws it fuller as you slow down."
        case .pencil: return "Graphite with a grain: darker as you press, broad and soft as the Pencil tilts."
        case .marker: return "See-through, over what's written."
        default: return "An even line, however hard you press."
        }
        #endif
    }
}

#if os(macOS) && DEBUG
/// Debug builds (`WOL_DRAWING_OPEN=mac-pens`): each new pen written with the mouse through the Mac
/// canvas's own steps, without the mouse, for a picture of the window: the brush slow then fast, the
/// pencil, a dashed and a dotted pen, a shaky line stabilized, and the highlighter's straight line.
@MainActor
enum PenDemo {
    static func write(on store: StrokeStore, tools: DrawingTools) {
        func line(_ mode: DrawingTools.Mode, y: Double, change: (inout DrawingTools) -> Void = { _ in }, shaky: Bool = false,
                  speed: (Double) -> Double = { _ in 300 }) {
            var t = tools
            t.select(mode)
            change(&t)
            var time = 0.0
            let points = (0...80).map { i -> [Double] in
                let s = Double(i) / 80
                var x = 80 + 760 * s, yy = y + sin(s * .pi * 3) * 22
                if shaky { x += sin(Double(i) * 2.7) * 1.4; yy += cos(Double(i) * 3.3) * 2.4 }
                return [x, yy, 0.5]
            }
            store.begin(points[0], tools: t, time: time)
            for (i, p) in points.enumerated().dropFirst() {
                let d = hypot(p[0] - points[i - 1][0], p[1] - points[i - 1][1])
                time += d / speed(Double(i) / 80)
                store.extend(p, tools: t, time: time)
            }
            store.end(height: t.height, tools: t, at: points.last)
        }
        line(.brush, y: 70, speed: { 120 + 1800 * $0 })
        line(.pencil, y: 140)
        line(.pencil, y: 200, change: { $0.presets.sizes[$0.presets.size] = 12 })
        line(.pen, y: 270, change: { $0.setStyle(.dashed, at: $0.presets.size) })
        line(.brush, y: 330, change: { $0.setStyle(.dotted, at: $0.presets.size) }, speed: { 120 + 1800 * $0 })
        line(.pen, y: 400, shaky: true)
        line(.pen, y: 460, change: { $0.feel.stabilization = 0.8 }, shaky: true)
        line(.marker, y: 530, change: { $0.straightMarker = true }, shaky: true)
    }
}
#endif

/// A sample of a pen's line for its settings and thickness popovers: a wave across the box, its
/// pressure rising and falling, written through the pen's own settings (PenInk) when given.
enum PenSample {
    static func stroke(mode: DrawingTools.Mode, color: String, size: Double, style: DrawingTools.LineStyle, in area: CGSize,
                       scale: CGFloat, shake: Bool = false, tools: DrawingTools? = nil) -> DrawingData.Stroke {
        var t = tools ?? DrawingTools()
        if tools == nil {
            t.select(mode)
            t.presets.sizes[t.presets.size] = size
            t.presets.colors[t.presets.color] = color
        }
        if DrawingTools.styledModes.contains(mode) { t.presets.styles[t.presets.size] = style }
        let pressured = mode != .ball && mode != .marker
        let w = Double(area.width / scale), h = Double(area.height / scale)
        var ink = PenInk(tools: t, pressure: true)
        if tools == nil { ink = PenInk(tool: t.strokeTool, color: color, size: size, dash: t.dash, gain: pressured ? 1 : nil) }
        let n = 90
        for i in 0...n {
            let s = Double(i) / Double(n)
            // A cubic from the left a little low to the right a little high, through a hump and a dip.
            let a = (10.0, h * 0.62), b = (w * 0.35, h * 0.05), c = (w * 0.65, h * 0.95), d = (w - 10, h * 0.38)
            let u = 1 - s
            var x = u * u * u * a.0 + 3 * u * u * s * b.0 + 3 * u * s * s * c.0 + s * s * s * d.0
            var y = u * u * u * a.1 + 3 * u * u * s * b.1 + 3 * u * s * s * c.1 + s * s * s * d.1
            if shake {
                x += sin(Double(i) * 2.7) * 1.1
                y += cos(Double(i) * 3.3) * 1.6
            }
            ink.add(x: x, y: y, pressure: 0.15 + 0.8 * sin(.pi * s), time: Double(i) * 0.012)
        }
        return ink.finished()
    }
}
