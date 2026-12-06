import SwiftUI

/// The Shapes tool's bar (GoodNotes' Shapes toolbar): which shape it draws (AutoShape: draw it by
/// hand and it's made clean; or a line, arrow, rectangle, ellipse, triangle or diamond dragged
/// out), and the fill a closed one gets. The outline's colours and widths follow it, as a pen's do.
struct ShapeToolOptions: View {
    @Binding var tools: DrawingTools
    /// Narrow: icons only.
    var compact = false

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Picker("Shape", selection: $tools.shapeKind) {
                    ForEach(DrawingShapes.toolKinds, id: \.key) { kind in Label(kind.title, systemImage: kind.symbol).tag(kind.key) }
                }
                .pickerStyle(.inline)
            } label: {
                let kind = DrawingShapes.toolKinds.first { $0.key == tools.shapeKind } ?? DrawingShapes.toolKinds[0]
                Group {
                    if compact { Image(systemName: kind.symbol).frame(width: 30) } else { Label(kind.title, systemImage: kind.symbol).labelStyle(.titleAndIcon) }
                }
                .padding(.horizontal, 6).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
            }
            .menuStyle(.button)
            .fixedSize()
            .help("Which shape: AutoShape makes what you draw clean; the others are dragged out")
            .accessibilityLabel("Shape: \(DrawingShapes.toolKinds.first { $0.key == tools.shapeKind }?.title ?? "AutoShape")")
            .accessibilityIdentifier("shapeKind")
            ShapeFillButton(fill: tools.shapeFill, presets: tools.shape.colors) { tools.shapeFill = $0 }
        }
    }
}

/// The Tape tool's bar (GoodNotes' Tape settings): the pattern over the colour, straight tape or
/// following the hand, and the page's tape: Reveal All, Hide All, Remove All Tape.
struct TapeToolOptions: View {
    @Binding var tools: DrawingTools
    let controller: DrawingController
    var compact = false

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Picker("Pattern", selection: $tools.tapePattern) {
                    ForEach(DrawingTape.patterns, id: \.key) { p in Text(p.title).tag(p.key) }
                }
                .pickerStyle(.inline)
            } label: {
                Group {
                    if compact {
                        Image(systemName: Self.symbol(tools.tapePattern)).frame(width: 30)
                    } else {
                        Label(DrawingTape.patterns.first { $0.key == tools.tapePattern }?.title ?? "Solid", systemImage: Self.symbol(tools.tapePattern))
                            .labelStyle(.titleAndIcon)
                    }
                }
                .padding(.horizontal, 6).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
            }
            .menuStyle(.button)
            .fixedSize()
            .help("The tape's pattern")
            .accessibilityLabel("Tape pattern")
            Button { tools.tapeStraight.toggle() } label: {
                Image(systemName: tools.tapeStraight ? "line.horizontal.3" : "scribble")
                    .frame(width: 32, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tools.tapeStraight ? Theme.accent.opacity(0.18) : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tools.tapeStraight ? "Straight tape: level or upright when it's nearly so" : "Tape follows your hand")
            .accessibilityLabel("Straight tape")
            .accessibilityValue(tools.tapeStraight ? "On" : "Off")
            .accessibilityIdentifier("tapeStraight")
            Menu {
                Button { controller.surface?.perform(.revealTape(true)) } label: { Label("Reveal All Tape", systemImage: "eye") }
                Button { controller.surface?.perform(.revealTape(false)) } label: { Label("Hide All Tape", systemImage: "eye.slash") }
                    .disabled(controller.revealedTapes == 0)
                Divider()
                Button(role: .destructive) { controller.surface?.perform(.removeAllTape) } label: { Label("Remove All Tape", systemImage: "trash") }
                    .disabled(controller.surface?.tapes().isEmpty ?? true)
            } label: {
                Image(systemName: controller.revealedTapes > 0 ? "eye.circle.fill" : "eye.circle")
                    .font(.system(size: 18)).frame(width: 32, height: 30).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .fixedSize()
            .help("Reveal or hide all the tape on this page (only while it's open), or remove it")
            .accessibilityLabel("Tape on this page")
            .accessibilityIdentifier("tapeMenu")
            if !compact {
                Text("Tap tape to see under it").font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
        }
    }

    static func symbol(_ pattern: String) -> String {
        switch pattern {
        case "stripes": "line.diagonal"
        case "dots": "circle.grid.3x3"
        case "grid": "grid"
        default: "rectangle.fill"
        }
    }
}
