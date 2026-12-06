import SwiftUI

/// A note's handwriting in the column beside the text, to read large (newcomer walkthrough idea
/// 43): fitted to what's written (or the whole page), zoomed with the buttons, a pinch or ⌘ and
/// the trackpad, moved about by scrolling, drawn a band at a time. Read only: Edit opens the
/// drawing box on it, as the note's own Edit drawing does.
struct HandwritingReader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let column: String
    /// Takes this column away (the columns before it come back).
    let close: () -> Void
    /// How large, times the fitted size, and whether it fits what's written or the page (this device).
    @AppStorage("handwritingZoom") private var zoom = 1.0
    @AppStorage("handwritingFitsPage") private var fitsPage = false
    @AppStorage(DrawingTools.darkPaperKey) private var darkPaper = false
    @State private var pinchFrom: Double?

    var body: some View {
        let parsed = HandwritingColumn.parse(column)
        let note = parsed.flatMap { model.actions.note($0.note) }
        let pages = note.map { model.notePages($0) } ?? []
        let ids = pages.map(\.0)
        let index = min(parsed?.index ?? 0, max(0, ids.count - 1))
        let data = pages.isEmpty ? nil : pages[index].1
        VStack(spacing: 0) {
            header(note: note, count: ids.count, index: index, drawing: ids.isEmpty ? nil : ids[index])
            Divider()
            if let note, note.deletedAt == nil, let data {
                GeometryReader { geo in
                    let region = HandwritingColumn.region(data, page: fitsPage)
                    let scale = max(0.05, (geo.size.width - 16) / max(1, region.width) * HandwritingColumn.clamp(zoom))
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(spacing: 0) {
                            ForEach(HandwritingColumn.bands(data, region: region, band: 600)) { band in
                                InkBand(data: data, region: region, band: band, scale: scale, dark: darkPaper && scheme == .dark)
                                    .frame(width: region.width * scale, height: band.height * scale)
                            }
                        }
                        .padding(8)
                    }
                    .simultaneousGesture(MagnifyGesture()
                        .onChanged { value in
                            let from = pinchFrom ?? zoom
                            pinchFrom = from
                            zoom = HandwritingColumn.clamp(from * value.magnification)
                        }
                        .onEnded { _ in pinchFrom = nil })
                }
                .background(Color.secondary.opacity(0.06))
                .accessibilityLabel("Your handwriting on \(model.heading(note.anchor)), \(Int(HandwritingColumn.clamp(zoom) * 100)) percent")
                .accessibilityIdentifier("handwriting-page")
            } else {
                Text(note == nil || note?.deletedAt != nil ? "This note isn’t here (it may be in Trash, or not synced yet)."
                     : "This note has no handwriting now.")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding()
                Spacer()
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func header(note: Note?, count: Int, index: Int, drawing: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "scribble").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Your handwriting").font(.callout.weight(.semibold))
                    if let note {
                        Text(model.heading(note.anchor) + " · " + note.createdAt.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let note, let drawing {
                    Button("Edit") {
                        model.open(note)
                        if model.editing?.noteUID == note.uid { model.editDrawing(drawing) }
                    }
                    .help("Open the drawing box on this page, to write more or change it")
                    .accessibilityLabel("Edit this handwriting")
                    // As a PDF or picture (HandwritingExportSheet.swift): this page, or all of the note's.
                    if count > 1 {
                        Menu {
                            Button("This Page (\(index + 1) of \(count))…") { model.exportHandwriting(note, drawing: drawing) }
                            Button("All \(count) Pages…") { model.exportHandwriting(note) }
                        } label: { Image(systemName: "square.and.arrow.up") }
                        .menuStyle(.button)
                        .fixedSize()
                        .help("Save or share the handwriting as Letter or A4 pages, one PDF page to zoom, or a picture")
                        .accessibilityLabel("Export the handwriting")
                    } else {
                        Button { model.exportHandwriting(note, drawing: drawing) } label: { Image(systemName: "square.and.arrow.up") }
                            .help("Save or share the handwriting as Letter or A4 pages, one PDF page to zoom, or a picture")
                            .accessibilityLabel("Export the handwriting")
                    }
                }
                Button(action: close) { Image(systemName: "xmark.circle") }
                    .help(AppModel.columnsAreTabs ? "Close the handwriting's tab" : "Stop reading the handwriting beside the text")
                    .accessibilityLabel("Close the handwriting")
            }
            HStack(spacing: 10) {
                Button { zoom = HandwritingColumn.clamp(zoom / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                    .keyboardShortcut("-", modifiers: [.command, .option])
                    .help("Smaller (⌥⌘−)")
                    .accessibilityLabel("Zoom out")
                    .disabled(zoom <= 1)
                Text("\(Int((HandwritingColumn.clamp(zoom) * 100).rounded()))%").font(.caption.monospacedDigit()).frame(minWidth: 40)
                Button { zoom = HandwritingColumn.clamp(zoom * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                    .keyboardShortcut("=", modifiers: [.command, .option])
                    .help("Larger (⌥⌘=)")
                    .accessibilityLabel("Zoom in")
                    .disabled(zoom >= 6)
                Picker("Fit", selection: $fitsPage) {
                    Text("Fit the writing").tag(false)
                    Text("Whole page").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .onChange(of: fitsPage) { zoom = 1 }
                Spacer(minLength: 0)
                if count > 1, let note {
                    Picker("Drawing", selection: Binding(get: { index }, set: { model.readHandwriting(note: note.uid, index: $0) })) {
                        ForEach(0..<count, id: \.self) { Text("Drawing \($0 + 1) of \(count)").tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

extension View {
    /// A handwritten note's card: its context menu reads the handwriting beside the text. Notes
    /// without drawings get no menu (none to shadow a list's own).
    func readsHandwriting(_ note: Note) -> some View { modifier(ReadsHandwriting(note: note)) }
}

struct ReadsHandwriting: ViewModifier {
    @Environment(AppModel.self) private var model
    let note: Note

    func body(content: Content) -> some View {
        if model.notePages(note).isEmpty {
            content
        } else {
            content.contextMenu { HandwritingMenuItems(note: note) }
        }
    }
}

/// "Read the handwriting beside the text" for each of a note's drawings: a context menu's items,
/// on their own so another menu (Put in sermon) can sit in the same menu.
struct HandwritingMenuItems: View {
    @Environment(AppModel.self) private var model
    let note: Note

    var body: some View {
        let drawings = model.notePages(note).map(\.0)
        ForEach(Array(drawings.indices), id: \.self) { i in
            Button { model.readHandwriting(note: note.uid, index: i) } label: {
                Label(AppModel.columnsAreTabs
                      ? (drawings.count == 1 ? "Show the handwriting in a tab" : "Show drawing \(i + 1) in a tab")
                      : (drawings.count == 1 ? "Read the handwriting beside the text" : "Read drawing \(i + 1) beside the text"),
                      systemImage: "scribble")
            }
        }
        // As a PDF (Letter, A4 or one page to zoom) or a picture (HandwritingExportSheet.swift).
        HandwritingExportMenuItem(note: note)
    }
}

/// One band of the page: its strokes and the text boxes, on its paper.
struct InkBand: View {
    let data: DrawingData
    let region: CGRect
    let band: HandwritingColumn.Band
    let scale: CGFloat
    let dark: Bool

    var body: some View {
        Canvas { context, _ in
            var piece = data
            piece.strokes = band.strokes.map { data.strokes[$0] }
            context.translateBy(x: -region.minX * scale, y: -band.top * scale)
            DrawingPicture.paint(piece, in: &context, size: CGSize(width: CGFloat(data.width) * scale, height: CGFloat(data.height) * scale),
                                 dark: dark)
        }
    }
}
