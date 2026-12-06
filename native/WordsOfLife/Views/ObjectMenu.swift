import SwiftUI

/// GoodNotes' text formatting controls (its Text Tool guide, and Goodnotes 7.1 measured by hand on
/// 2026-10-06): Color, Text Size (a slider with − and +, in GoodNotes' points), Font, Format, Align
/// & Spacing, List Type and Textbox Style (its Presets and Advanced). The Text tool's bar sets the
/// style of new boxes with them; the Object Menu changes the chosen boxes.
struct TextStyleControls: View {
    let style: TextStyle
    let change: (DrawingController.TextChange) -> Void
    /// The pens' colours, first in the colour popover.
    var presets: [String] = []
    /// Narrow (the box beside the chapter): alignment and lists are in the More menu instead.
    var compact = false
    /// While typing, Textbox Style is in More (GoodNotes' editing menu).
    var boxStyle = true
    @State private var picking: Picking?

    enum Picking: Hashable { case color, size, box }

    var body: some View {
        HStack(spacing: 4) {
            Button { picking = .color } label: {
                Swatch(color: style.color, size: 22)
                    .overlay(alignment: .bottomTrailing) { chevron }
            }
            .help("Colour").accessibilityLabel("Text colour: \(DrawingTools.Palette.name(style.color))")
            .popover(isPresented: showing(.color)) {
                ColorGrid(title: "Change Color", chosen: style.color, presets: [], colors: TextStyle.textColors) { change(.color($0)); picking = nil }
                    .presentationCompactAdaptation(.popover)
            }
            Button { picking = .size } label: {
                HStack(spacing: 2) {
                    Text(Self.number(TextStyle.points(style.size))).font(.callout.monospacedDigit().weight(.semibold))
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .padding(.horizontal, 6).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.secondary.opacity(0.12)))
            }
            .help("Text Size").accessibilityLabel("Text size \(Self.number(TextStyle.points(style.size)))")
            .popover(isPresented: showing(.size)) {
                TextSizePicker(points: TextStyle.points(style.size)) { change(.size(TextStyle.units($0))) }
                    .presentationCompactAdaptation(.popover)
            }
            fontMenu
            formatMenu
            if !compact {
                alignMenu
                listMenu
            }
            if boxStyle {
                Button { picking = .box } label: { Self.boxIcon(style) }
                    .help("Textbox Style").accessibilityLabel("Textbox Style")
                    .popover(isPresented: showing(.box)) {
                        TextboxStylePicker(style: style, presets: presets, change: change).presentationCompactAdaptation(.popover)
                    }
            }
        }
        .buttonStyle(.plain)
        .menuStyle(.button)
    }

    private var chevron: some View {
        Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).padding(2)
            .background(Circle().fill(.background)).offset(x: 3, y: 3)
    }

    private var fontMenu: some View {
        Menu {
            ForEach(DrawingTexts.fontTitles, id: \.key) { font in
                Button { change(.font(font.key)) } label: {
                    if style.font == font.key { Label(font.title, systemImage: "checkmark") } else { Text(font.title) }
                }
            }
        } label: {
            Text("Aa").font(.system(size: 16, weight: .medium, design: Self.design(style.font)))
                .frame(width: 34, height: 30)
        }
        .fixedSize()
        .help("Font: \(Self.fontTitle(style.font))").accessibilityLabel("Font: \(Self.fontTitle(style.font))")
    }

    private var formatMenu: some View {
        Menu {
            Self.formatToggles(style, change)
        } label: {
            Image(systemName: "bold.italic.underline").frame(width: 34, height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(style.bold || style.italic || style.underline || style.strike ? Theme.accent.opacity(0.18) : .clear))
        }
        .fixedSize()
        .help("Format").accessibilityLabel("Format")
    }

    @ViewBuilder static func formatToggles(_ style: TextStyle, _ change: @escaping (DrawingController.TextChange) -> Void) -> some View {
        Toggle(isOn: Binding(get: { style.bold }, set: { change(.bold($0)) })) { Label("Bold", systemImage: "bold") }
        Toggle(isOn: Binding(get: { style.italic }, set: { change(.italic($0)) })) { Label("Italic", systemImage: "italic") }
        Toggle(isOn: Binding(get: { style.underline }, set: { change(.underline($0)) })) { Label("Underline", systemImage: "underline") }
        Toggle(isOn: Binding(get: { style.strike }, set: { change(.strike($0)) })) { Label("Strikethrough", systemImage: "strikethrough") }
    }

    private var alignMenu: some View {
        Menu {
            Self.alignChoices(style, change)
        } label: {
            Image(systemName: Self.alignSymbol(style.align)).frame(width: 34, height: 30)
        }
        .fixedSize()
        .help("Align & Spacing").accessibilityLabel("Align and spacing")
    }

    /// GoodNotes' Align and Spacing: Left, Center, Right (and Justify), then Line Height.
    @ViewBuilder static func alignChoices(_ style: TextStyle, _ change: @escaping (DrawingController.TextChange) -> Void) -> some View {
        Picker("Align", selection: Binding(get: { style.align }, set: { change(.align($0)) })) {
            Label("Left", systemImage: "text.alignleft").tag("left")
            Label("Center", systemImage: "text.aligncenter").tag("center")
            Label("Right", systemImage: "text.alignright").tag("right")
            Label("Justify", systemImage: "text.justify").tag("justify")
        }
        .pickerStyle(.inline)
        // GoodNotes' Line Height, in points: Automatic (about 1.17 times the size) or a size a point apart.
        Menu {
            Toggle("Automatic", isOn: Binding(get: { abs(style.spacing - TextStyle.automaticSpacing) < 0.005 },
                                               set: { if $0 { change(.spacing(TextStyle.automaticSpacing)) } }))
            Divider()
            let current = TextStyle.points(style.spacing * style.size)
            Button { change(.spacing(TextStyle.units(current + 1) / style.size)) } label: { Label("Taller: \(number(current + 1)) pt", systemImage: "plus") }
            Button { change(.spacing(TextStyle.units(max(1, current - 1)) / style.size)) } label: { Label("Shorter: \(number(max(1, current - 1))) pt", systemImage: "minus") }
            Divider()
            ForEach(spacings, id: \.self) { s in
                Button { change(.spacing(s)) } label: {
                    let pt = number(TextStyle.points(s * style.size)) + " pt"
                    if spacingChoice(style.spacing) == s, abs(style.spacing - s) < 0.005 { Label(pt, systemImage: "checkmark") } else { Text(pt) }
                }
            }
        } label: {
            Label("Line Height: \(number(TextStyle.points(style.spacing * style.size))) pt", systemImage: "arrow.up.and.down.text.horizontal")
        }
    }

    private var listMenu: some View {
        Menu {
            Self.listChoices(style, change)
        } label: {
            Image(systemName: style.list == "number" ? "list.number" : "list.bullet").frame(width: 34, height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(style.list.isEmpty ? .clear : Theme.accent.opacity(0.18)))
        }
        .fixedSize()
        .help("List").accessibilityLabel("List type")
    }

    @ViewBuilder static func listChoices(_ style: TextStyle, _ change: @escaping (DrawingController.TextChange) -> Void) -> some View {
        Picker("List", selection: Binding(get: { style.list }, set: { change(.list($0)) })) {
            Label("None", systemImage: "text.alignleft").tag("")
            Label("Bullets", systemImage: "list.bullet").tag("bullet")
            Label("Numbers", systemImage: "list.number").tag("number")
        }
        .pickerStyle(.inline)
    }

    /// The Textbox Style button: the fill (or the "none" square GoodNotes shows).
    static func boxIcon(_ style: TextStyle) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5)
                .fill(style.fill.map { Color(hex: DrawingFormat.shades($0).light) } ?? .clear)
                .frame(width: 22, height: 22)
            RoundedRectangle(cornerRadius: 5)
                .stroke(style.border.map { Color(hex: DrawingFormat.shades($0).light) } ?? Color.primary.opacity(0.6), lineWidth: 1.5)
                .frame(width: 22, height: 22)
            if style.fill == nil, style.border == nil {
                Path { p in p.move(to: CGPoint(x: 4, y: 26)); p.addLine(to: CGPoint(x: 26, y: 4)) }
                    .stroke(Color.primary.opacity(0.6), lineWidth: 1.5).frame(width: 30, height: 30)
            }
        }
        .shadow(color: .black.opacity(style.shadow ? 0.25 : 0), radius: 2, y: 2)
        .frame(width: 34, height: 30)
    }

    private func showing(_ p: Picking) -> Binding<Bool> {
        Binding(get: { picking == p }, set: { if $0 { picking = p } else if picking == p { picking = nil } })
    }

    static let spacings: [Double] = [1.0, 1.17, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]

    static func spacingChoice(_ spacing: Double) -> Double {
        spacings.min { abs($0 - spacing) < abs($1 - spacing) } ?? 1.25
    }

    static func number(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

    static func fontTitle(_ key: String) -> String { DrawingTexts.fontTitles.first { $0.key == key }?.title ?? "Classic" }

    static func design(_ font: String) -> Font.Design { font == "classic" ? .serif : font == "technical" ? .monospaced : .default }

    static func alignSymbol(_ align: String) -> String {
        switch align { case "center": "text.aligncenter"; case "right": "text.alignright"; case "justify": "text.justify"; default: "text.alignleft" }
    }
}

/// GoodNotes' Text Size: a slider with − and +, and the size in points.
struct TextSizePicker: View {
    @State var points: Double
    let set: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Text Size").font(.headline)
                Spacer()
                Text(TextStyleControls.number(points)).font(.title3.monospacedDigit().weight(.semibold))
            }
            HStack(spacing: 10) {
                Button { step(-1) } label: { Image(systemName: "minus").frame(width: 30, height: 30) }.accessibilityLabel("Smaller")
                Slider(value: Binding(get: { points }, set: { points = $0.rounded(); set(points) }), in: TextStyle.pointRange)
                Button { step(1) } label: { Image(systemName: "plus").frame(width: 30, height: 30) }.accessibilityLabel("Larger")
            }
            .buttonStyle(.bordered)
        }
        .padding(16)
        .frame(width: 320)
    }

    private func step(_ by: Double) {
        points = min(TextStyle.pointRange.upperBound, max(TextStyle.pointRange.lowerBound, points + by))
        set(points)
    }
}

/// GoodNotes' Textbox Style: ten Presets, and Advanced (Background Color, Border Color, Round Corner,
/// Shadow, Border and Padding, the lengths in points).
struct TextboxStylePicker: View {
    let style: TextStyle
    var presets: [String] = []
    let change: (DrawingController.TextChange) -> Void
    @State private var advanced = false

    static let fills = ["#fff3b0", "#ffd8cc", "#dcfce7", "#dbeafe", "#ede9fe", "#fce7f3", "#ffffff", "#f3f4f6", "#334155", "#1e3a8a"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Textbox Style", selection: $advanced) {
                Text("Presets").tag(false)
                Text("Advanced").tag(true)
            }
            .pickerStyle(.segmented)
            if advanced { advancedControls } else { presetGrid }
        }
        .padding(16)
        .frame(width: 10 * 36 + 32)
    }

    private var presetGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(56), spacing: 10), count: 5), spacing: 10) {
            ForEach(Array(TextStyle.presets.enumerated()), id: \.offset) { i, preset in
                Button { change(.preset(i)) } label: { Self.sample(preset) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(preset.name)
            }
        }
    }

    static func sample(_ p: TextStyle.Preset) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(p.fill.map { Color(hex: $0) } ?? .clear)
                .shadow(color: .black.opacity(p.shadow ? 0.3 : 0), radius: 3, y: 2)
            RoundedRectangle(cornerRadius: 8)
                .stroke(p.border.map { Color(hex: $0) } ?? Color.secondary.opacity(p.fill == nil ? 0.6 : 0.2), lineWidth: p.border == nil ? 1 : 2)
            if p.fill == nil {
                Path { path in path.move(to: CGPoint(x: 10, y: 40)); path.addLine(to: CGPoint(x: 46, y: 4)) }.stroke(Color.red, lineWidth: 1.5)
            } else {
                Text("Aa").font(.system(size: 15, weight: .medium)).foregroundStyle(p.light ? Color.white : Color.black)
            }
        }
        .frame(width: 56, height: 44)
    }

    private var advancedControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Background Color").font(.subheadline).foregroundStyle(.secondary)
            row(chosen: style.fill, colors: Self.fills) { change(.fill($0)) }
            Text("Border Color").font(.subheadline).foregroundStyle(.secondary)
            row(chosen: style.border, colors: Array((presets + ["ink", "#9ca3af", "blue", "red", "green", "gold", "purple"])
                .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.prefix(10))) { color in
                change(.border(color))
                if color != nil, style.borderWidth == 0 { change(.borderWidth(TextStyle.units(1))) }
            }
            stepper("Round Corner", style.radius) { change(.radius($0)) }
            Toggle("Shadow", isOn: Binding(get: { style.shadow }, set: { change(.shadow($0)) }))
            stepper("Border", style.borderWidth) { change(.borderWidth($0)) }
            stepper("Padding", style.padding) { change(.padding($0)) }
        }
    }

    /// A length as GoodNotes gives it, in points, a point at a time.
    private func stepper(_ title: String, _ units: Double, set: @escaping (Double) -> Void) -> some View {
        let points = TextStyle.points(units)
        return HStack {
            Text(title)
            Spacer()
            Text("\(TextStyleControls.number(points)) pt").monospacedDigit().foregroundStyle(.secondary)
            Stepper(title, onIncrement: { set(TextStyle.units(points + 1)) }, onDecrement: { set(TextStyle.units(max(0, points - 1))) })
                .labelsHidden()
        }
    }

    private func row(chosen: String?, colors: [String], pick: @escaping (String?) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 11), alignment: .leading, spacing: 6) {
            Button { pick(nil) } label: {
                ZStack {
                    Circle().strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1).frame(width: 24, height: 24)
                    Path { p in p.move(to: CGPoint(x: 8, y: 22)); p.addLine(to: CGPoint(x: 22, y: 8)) }.stroke(Color.red, lineWidth: 1.5).frame(width: 30, height: 30)
                }
                .overlay(Circle().stroke(Theme.accent, lineWidth: chosen == nil ? 2.5 : 0).frame(width: 31, height: 31))
                .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("None")
            ForEach(colors, id: \.self) { color in
                Button { pick(color) } label: { Swatch(color: color, chosen: chosen == color, size: 24).frame(width: 30, height: 30) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(DrawingTools.Palette.name(color))
            }
        }
    }
}

/// The colours to choose from: the pens' own first, then the presets (the drawing box's forty, or
/// GoodNotes' text colours), and the colour wheel.
struct ColorGrid: View {
    let title: String
    let chosen: String?
    var presets: [String] = []
    var colors: [String] = DrawingTools.Palette.colors
    let pick: (String) -> Void
    @State private var custom = Color.black

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if !presets.isEmpty {
                HStack(spacing: 6) {
                    ForEach(presets.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, id: \.self) { color in
                        Button { pick(color) } label: { Swatch(color: color, chosen: color == chosen, size: 24).frame(width: 30, height: 30) }
                            .buttonStyle(.plain).accessibilityLabel(DrawingTools.Palette.name(color))
                    }
                }
                Divider()
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: colors.count <= 21 ? 8 : DrawingTools.Palette.columns), spacing: 6) {
                ForEach(colors, id: \.self) { color in
                    Button { pick(color) } label: { Swatch(color: color, chosen: color == chosen, size: 24).frame(width: 30, height: 30) }
                        .buttonStyle(.plain).accessibilityLabel(DrawingTools.Palette.name(color))
                }
            }
            ColorPicker("Custom", selection: Binding(get: { custom }, set: { custom = $0; pick(Self.hex($0)) }), supportsOpacity: false)
        }
        .padding(16)
        .frame(width: 10 * 36 + 32)
    }

    static func hex(_ color: Color) -> String {
        #if os(iOS)
        let (r, g, b) = PencilConversion.rgb(UIColor(color))
        #else
        let (r, g, b) = PencilConversion.rgb(NSColor(color))
        #endif
        return PencilConversion.hex(r, g, b)
    }
}

/// GoodNotes' Object Menu above what's chosen (measured in Goodnotes 7.1, 2026-10-06):
/// - a box chosen with a tap: the formatting, Textbox Style, Cut, Duplicate, Delete and More;
/// - typing in a box: the formatting and More;
/// - a lasso selection: colour, the size (with text boxes), Resize, Edit Text (one box), Convert
///   (with handwriting), Cut, Copy, Delete and More; with Resize on, Cut, Copy, Duplicate, Delete and More.
/// More is in GoodNotes' order: Cut, Copy, Duplicate, Paste; Take Screenshot, Convert to Text; Lock;
/// Bring to Front, Send to Back; Format, Align and Spacing, List, Edit Text; Textbox Style, Save as
/// Default; Delete. With handwriting chosen, Question and Prayer mark it (docs/redesign.md
/// "Questions and prayers, on any note"), beside Convert and in More after Convert to Text.
struct ObjectMenuBar: View {
    let menu: DrawingController.ObjectMenu
    let presets: [String]
    var compact = false
    let perform: (DrawingController.SelectionAction) -> Void
    let saveDefault: (TextStyle) -> Void
    /// Marks what's chosen as a question, a prayer or an action, its words read from the ink
    /// (DrawingController.flagSelection); nil leaves the three out.
    var flag: ((QuestionPurpose) -> Void)? = nil
    /// The marks on what's chosen (DrawingController.marksChosen), and Change to … for them
    /// (DrawingController.changeKind): the same marks, now that kind. Nil leaves it out.
    var marked: [QuestionMark] = []
    var changeKind: (([String], QuestionPurpose) -> Void)? = nil
    @State private var recolouring = false
    @State private var sizing = false

    var body: some View {
        HStack(spacing: 6) {
            if menu.lasso {
                if menu.transforming {
                    action("scissors", "Cut", .cut)
                    action("doc.on.doc", "Copy", .copy)
                    action("plus.square.on.square", "Duplicate", .duplicate)
                    action("trash", "Delete", .delete).foregroundStyle(.red)
                } else {
                    // Photos alone have no colour to change (lane photo-crop): Crop instead, after Resize.
                    if !onlyPhotos { recolour }
                    // Chosen shapes: their fill and outline width (the colour above is the outline's).
                    if menu.shapes > 0 {
                        ShapeFillButton(fill: menu.shapeFill, presets: presets) { perform(.shapeFill($0)) }
                        ShapeWidthMenu(width: menu.shapeWidth ?? 2, filled: menu.shapeFill != nil) { perform(.shapeWidth($0)) }
                    }
                    if let style = menu.style {
                        Button { sizing = true } label: {
                            Text(TextStyleControls.number(TextStyle.points(style.size))).font(.callout.monospacedDigit().weight(.semibold))
                                .padding(.horizontal, 6).frame(height: 30)
                                .background(RoundedRectangle(cornerRadius: 7).fill(Color.secondary.opacity(0.12)))
                        }
                        .accessibilityLabel("Text size \(TextStyleControls.number(TextStyle.points(style.size)))")
                        .popover(isPresented: $sizing) {
                            TextSizePicker(points: TextStyle.points(style.size)) { perform(.restyle(.size(TextStyle.units($0)))) }
                                .presentationCompactAdaptation(.popover)
                        }
                    }
                    Button { perform(.transform) } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 32, height: 30).contentShape(Rectangle())
                    }
                    .help("Resize: corners to scale, Rotate to turn").accessibilityLabel("Resize")
                    if menu.photoReady { cropButton }
                    if menu.texts == 1, menu.wordBoxes == 1, menu.strokes == 0 {
                        action("character.cursor.ibeam", "Edit Text", .editText)
                    }
                    // GoodNotes' Convert: the handwriting read and put back as a text box.
                    if menu.strokes > 0 {
                        Button { perform(.convertToText) } label: {
                            if compact {
                                Image(systemName: "character.textbox").frame(width: 32, height: 30).contentShape(Rectangle())
                            } else {
                                Label("Convert", systemImage: "character.textbox").labelStyle(.titleAndIcon).font(.callout)
                                    .padding(.horizontal, 6).frame(height: 30).contentShape(Rectangle())
                            }
                        }
                        .help("Convert to Text: the handwriting read as words, to check, then put in its place as a text box")
                        .accessibilityLabel("Convert to Text")
                        // Question, Prayer and Action: the handwriting marked, listed under its note with its words.
                        if let flag {
                            ForEach(QuestionPurpose.allCases, id: \.self) { purpose in
                                Button { flag(purpose) } label: {
                                    Image(systemName: purpose.kind.symbol).foregroundStyle(purpose.kind.color)
                                        .frame(width: 32, height: 30).contentShape(Rectangle())
                                }
                                .help("\(purpose.name): mark this handwriting as a \(purpose.noun); its words are read for the note's \(purpose.plural.lowercased())")
                                .accessibilityLabel("Mark as \(purpose.name)")
                            }
                        }
                    }
                    // Marked already: what it is, and Change to … the other kinds.
                    markedKind
                    Divider().frame(height: 24)
                    action("scissors", "Cut", .cut)
                    action("doc.on.doc", "Copy", .copy)
                    action("trash", "Delete", .delete).foregroundStyle(.red)
                }
            } else if let style = menu.style {
                TextStyleControls(style: style, change: { perform(.restyle($0)) }, presets: presets, compact: compact, boxStyle: !menu.editing)
                if !menu.editing {
                    Divider().frame(height: 24)
                    action("scissors", "Cut", .cut)
                    action("plus.square.on.square", "Duplicate", .duplicate)
                    action("trash", "Delete", .delete).foregroundStyle(.red)
                }
            } else if onlyPhotos {
                // A tapped photo (lane photo-crop): Crop, then Cut, Duplicate and Delete, as a tapped text box.
                if menu.photoReady { cropButton }
                Divider().frame(height: 24)
                action("scissors", "Cut", .cut)
                action("plus.square.on.square", "Duplicate", .duplicate)
                action("trash", "Delete", .delete).foregroundStyle(.red)
            } else {
                recolour
            }
            more
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.secondary.opacity(0.25)))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .fixedSize()
    }

    /// The kinds the chosen marks can be changed to: every kind one of them isn't (one mark: the
    /// other two).
    private var changeTargets: [QuestionPurpose] {
        QuestionPurpose.allCases.filter { kind in marked.contains { $0.purpose != kind } }
    }

    /// "Change to Prayer" for one mark; "Change All to Prayer" for several.
    private func changeTitle(_ kind: QuestionPurpose) -> String {
        marked.count > 1 ? "Change All to \(kind.name)" : kind.changeTitle
    }

    /// What the chosen writing is marked as (its kind's badge, in its colour), with Change to …
    /// the other kinds in its menu: shown only when what's chosen holds a mark.
    @ViewBuilder private var markedKind: some View {
        if let changeKind, let first = marked.first {
            let ids = marked.map(\.id)
            let mixed = Set(marked.map(\.purpose)).count > 1
            Divider().frame(height: 24)
            Menu {
                Text(mixed ? "\(marked.count) marks" : marked.count > 1 ? "\(marked.count) \(first.purpose.plural.lowercased())" : "Marked as \(first.purpose.name)")
                ForEach(changeTargets, id: \.self) { kind in
                    Button { changeKind(ids, kind) } label: { Label(changeTitle(kind), systemImage: kind.kind.symbol) }
                        .accessibilityIdentifier("changeTo" + kind.name)
                }
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: first.purpose.badgeSymbol)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Theme.onAccent, first.purpose.kind.color)
                        .font(.system(size: 17, weight: .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                }
                .frame(height: 30).padding(.horizontal, 4).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Marked as \(mixed ? "more than one kind" : first.purpose.noun): change it to \(changeTargets.map(\.noun).joined(separator: " or ")), keeping its words, answer and place")
            .accessibilityLabel(mixed ? "Marked: change the kind" : "Marked as \(first.purpose.name): change the kind")
            .accessibilityIdentifier("markedKind")
        }
    }

    private var recolour: some View {
        Button { recolouring = true } label: { Image(systemName: "paintpalette").frame(width: 32, height: 30) }
            .help("Colour").accessibilityLabel("Change the colour")
            .popover(isPresented: $recolouring) {
                ColorGrid(title: "Colour", chosen: nil, presets: presets) { perform(.recolor($0)); recolouring = false }
                    .presentationCompactAdaptation(.popover)
            }
    }

    /// Only photos are chosen: no words, strokes, shapes or tape.
    private var onlyPhotos: Bool {
        menu.photos > 0 && menu.photos == menu.texts && menu.strokes == 0 && menu.shapes == 0 && menu.tapes == 0
    }

    /// Crop: the Crop Photo sheet for the one photo chosen (PhotoCropSheet.swift).
    private var cropButton: some View {
        Button { perform(.cropPhoto) } label: {
            if compact {
                Image(systemName: "crop").frame(width: 32, height: 30).contentShape(Rectangle())
            } else {
                Label("Crop", systemImage: "crop").labelStyle(.titleAndIcon).font(.callout)
                    .padding(.horizontal, 6).frame(height: 30).contentShape(Rectangle())
            }
        }
        .help("Crop: keep part of the photo, with a rectangle or a loop drawn round it")
        .accessibilityLabel("Crop")
        .accessibilityIdentifier("cropPhoto")
    }

    private func action(_ symbol: String, _ title: String, _ a: DrawingController.SelectionAction) -> some View {
        Button { perform(a) } label: { Image(systemName: symbol).frame(width: 32, height: 30).contentShape(Rectangle()) }
            .help(title).accessibilityLabel(title)
    }

    private var more: some View {
        Menu {
            if !menu.editing {
                Button { perform(.cut) } label: { Label("Cut", systemImage: "scissors") }
                Button { perform(.copy) } label: { Label("Copy", systemImage: "doc.on.doc") }
                Button { perform(.duplicate) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            }
            Button { perform(.pasteClipboard) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
            if !menu.editing {
                // GoodNotes' Take Screenshot and Convert (SelectionTools.swift).
                Divider()
                Button { perform(.screenshot) } label: { Label("Take Screenshot", systemImage: "camera.viewfinder") }
                if menu.photoReady {
                    Button { perform(.cropPhoto) } label: { Label("Crop", systemImage: "crop") }
                }
                if menu.strokes > 0 {
                    Button { perform(.convertToText) } label: { Label("Convert to Text", systemImage: "character.textbox") }
                    if let flag {
                        Button { flag(.question) } label: { Label("Mark as Question", systemImage: ContentKind.question.symbol) }
                        Button { flag(.prayer) } label: { Label("Mark as Prayer", systemImage: ContentKind.prayer.symbol) }
                        Button { flag(.action) } label: { Label("Mark as Action", systemImage: ContentKind.action.symbol) }
                    }
                }
                // Marked already: Change to … the other kinds (the same marks, their words kept).
                if let changeKind, !marked.isEmpty {
                    Divider()
                    let ids = marked.map(\.id)
                    ForEach(changeTargets, id: \.self) { kind in
                        Button { changeKind(ids, kind) } label: { Label(changeTitle(kind), systemImage: kind.kind.symbol) }
                    }
                }
            }
            if !menu.editing, menu.texts > 0 {
                Divider()
                Button { perform(menu.locked ? .unlock : .lock) } label: {
                    // A photo is no textbox: plain Lock and Unlock (PagePhotos.swift).
                    let what = menu.wordBoxes == 0 ? "" : " Textbox"
                    Label(menu.locked ? "Unlock\(what)" : "Lock\(what)", systemImage: menu.locked ? "lock.open" : "lock")
                }
            }
            if !menu.editing {
                Divider()
                Button { perform(.front) } label: { Label(menu.texts > 0 ? "Bring to Front (over the ink)" : "Bring to Front", systemImage: "square.3.layers.3d.top.filled") }
                Button { perform(.back) } label: { Label(menu.texts > 0 ? "Send to Back (under the ink)" : "Send to Back", systemImage: "square.3.layers.3d.bottom.filled") }
            }
            if let style = menu.style {
                let change: (DrawingController.TextChange) -> Void = { perform(.restyle($0)) }
                Divider()
                Menu { TextStyleControls.formatToggles(style, change) } label: { Label("Format", systemImage: "bold.italic.underline") }
                Menu { TextStyleControls.alignChoices(style, change) } label: { Label("Align and Spacing", systemImage: "text.alignleft") }
                Menu { TextStyleControls.listChoices(style, change) } label: { Label("List", systemImage: "list.bullet") }
                if menu.texts == 1, menu.wordBoxes == 1, !menu.editing {
                    Button { perform(.editText) } label: { Label("Edit Text", systemImage: "character.cursor.ibeam") }
                }
                Divider()
                Menu {
                    ForEach(Array(TextStyle.presets.enumerated()), id: \.offset) { i, preset in
                        Button(preset.name) { perform(.restyle(.preset(i))) }
                    }
                    Divider()
                    Toggle("Shadow", isOn: Binding(get: { style.shadow }, set: { perform(.restyle(.shadow($0))) }))
                } label: { Label("Textbox Style", systemImage: "square.dashed") }
                Button { saveDefault(style) } label: { Label("Save as Default", systemImage: "heart.text.square") }
            }
            if !menu.editing {
                Divider()
                Button(role: .destructive) { perform(.delete) } label: { Label("Delete", systemImage: "trash") }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 18)).frame(width: 34, height: 30).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .fixedSize()
        .accessibilityLabel("More")
        // Its own name in tests: the reader's toolbar has a More too (reader.more, 0.70.0).
        .accessibilityIdentifier("objectMenu.more")
    }
}

/// A closed shape's fill (the Shapes tool's bar, and the Object Menu for chosen shapes): none, or a
/// colour, drawn as see-through as the highlighter (DrawingShapes).
struct ShapeFillButton: View {
    let fill: String?
    var presets: [String] = []
    let pick: (String?) -> Void
    @State private var open = false

    static let fills = ["#fef08a", "#bbf7d0", "#bfdbfe", "#fbcfe8", "#fed7aa", "#e9d5ff", "#e5e7eb"]

    var body: some View {
        Button { open = true } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 5)
                    .fill(fill.map { Color(hex: DrawingFormat.shades($0).light).opacity(0.55) } ?? .clear)
                    .frame(width: 22, height: 22)
                RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.6), lineWidth: 1.5).frame(width: 22, height: 22)
                if fill == nil {
                    Path { p in p.move(to: CGPoint(x: 6, y: 24)); p.addLine(to: CGPoint(x: 24, y: 6)) }
                        .stroke(Color.red, lineWidth: 1.5).frame(width: 30, height: 30)
                }
            }
            .frame(width: 34, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Fill")
        .accessibilityLabel(fill.map { "Fill: \(DrawingTools.Palette.name($0))" } ?? "Fill: none")
        .accessibilityIdentifier("shapeFill")
        .popover(isPresented: $open) {
            VStack(alignment: .leading, spacing: 0) {
                ColorGrid(title: "Fill", chosen: fill, presets: presets + Self.fills) { pick($0); open = false }
                Button { pick(nil); open = false } label: { Label("No Fill", systemImage: fill == nil ? "checkmark" : "square.slash") }
                    .buttonStyle(.plain)
                    .padding([.horizontal, .bottom], 16)
                    .accessibilityIdentifier("noFill")
            }
            .presentationCompactAdaptation(.popover)
        }
    }
}

/// A chosen shape's outline width: none (for a filled shape) or a width.
struct ShapeWidthMenu: View {
    let width: Double
    let filled: Bool
    let pick: (Double) -> Void

    static let widths: [Double] = [1, 2, 3, 4, 6, 8, 12, 16]

    var body: some View {
        Menu {
            if filled { Button { pick(0) } label: { Label("No Outline", systemImage: width == 0 ? "checkmark" : "square.slash") } }
            ForEach(Self.widths, id: \.self) { w in
                Button { pick(w) } label: {
                    if width == w { Label(TextStyleControls.number(w), systemImage: "checkmark") } else { Text(TextStyleControls.number(w)) }
                }
            }
        } label: {
            Image(systemName: "lineweight").frame(width: 32, height: 30).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .fixedSize()
        .help("Outline width")
        .accessibilityLabel("Outline width \(TextStyleControls.number(width))")
        .accessibilityIdentifier("shapeWidth")
    }
}

/// A colour preset: a filled circle, ringed when chosen, with an edge so dark ink shows in Dark Mode.
struct Swatch: View {
    let color: String
    var chosen = false
    var size: CGFloat = 26

    var body: some View {
        Circle()
            .fill(Color(hex: DrawingFormat.shades(color).light))
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
            .frame(width: size, height: size)
            .overlay(Circle().stroke(Theme.accent, lineWidth: chosen ? 2.5 : 0).padding(-3.5))
            .frame(width: size + 8, height: size + 8)
            .contentShape(Rectangle())
    }
}

/// Both canvas overlays use the measured menu and the badge hit frames in the same coordinates.
/// If no full rectangle fits, keep the floating menu out of the way (the toolbar still works).
enum ObjectMenuPlacement {
    static func frame(selection: CGRect, size: CGSize, bounds: CGRect, badges: [CGRect]) -> CGRect? {
        let room = bounds.insetBy(dx: 8, dy: 8)
        let width = min(size.width, room.width), height = size.height
        guard width > 0, height > 0, height <= room.height else { return nil }
        let x = min(max(selection.midX - width / 2, room.minX), room.maxX - width)
        let above = selection.minY - height - 24, below = selection.maxY + 24
        var ys = [above, below, room.minY, room.maxY - height]
        for badge in badges { ys += [badge.minY - height - 8, badge.maxY + 8] }
        // Prefer above, then below; if a badge occupies that place, the nearest clear edge.
        let preferred = above >= room.minY ? above : below
        ys.sort { abs($0 - preferred) < abs($1 - preferred) }
        for y in ys {
            let rect = CGRect(x: x, y: y, width: width, height: height)
            guard room.contains(rect), rect.maxY <= selection.minY || rect.minY >= selection.maxY,
                  !badges.contains(where: { $0.insetBy(dx: -4, dy: -4).intersects(rect) }) else { continue }
            return rect
        }
        return nil
    }
}
