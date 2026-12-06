import SwiftUI
import UniformTypeIdentifiers

/// What the lasso holds, handed to Take Screenshot's or Convert to Text's sheet (SelectionTools.swift).
struct SelectionJob: Identifiable {
    enum Kind { case screenshot, convert }
    let id = UUID()
    let kind: Kind
    /// What's chosen, in the drawing's units: its strokes and text boxes.
    let data: DrawingData
    /// What the picture is named after: the note's name (the export's title).
    var title = "Handwriting"
}

/// GoodNotes' Take Screenshot: the picture of what's chosen, put on the clipboard at once (paste it
/// into Messages, Mail or a document), with Share and Save for sending it on or keeping it as a file.
struct SelectionScreenshotSheet: View {
    @Environment(\.dismiss) private var dismiss
    let job: SelectionJob
    /// Says what was saved (the app's message line).
    var said: (String) -> Void = { _ in }
    @State private var png: Data?
    @State private var problem: String?
    @State private var saving: HandwritingFileDocument?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Screenshot").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            picture
                .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 380)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            Text(problem ?? (copied ? "Copied as a picture: paste it into Messages, Mail or a document, or share it or save it."
                                    : "Making the picture…"))
                .font(.callout)
                .foregroundStyle(problem == nil ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("screenshotStatus")
            HStack(spacing: 10) {
                if let region = SelectionPicture.region(job.data) {
                    let px = SelectionPicture.pixelSize(region)
                    Text("\(px.width.formatted()) × \(px.height.formatted()) pixels").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button { copy() } label: { Label("Copy", systemImage: "doc.on.doc") }
                    .disabled(png == nil)
                if let png {
                    ShareLink(item: SelectionPictureFile(png: png, name: SelectionPicture.filename(job.title)),
                              preview: SharePreview(SelectionPicture.filename(job.title), image: Image(systemName: "photo"))) {
                        Label("Share…", systemImage: "square.and.arrow.up")
                    }
                }
                Button { saving = png.map { HandwritingFileDocument(data: $0, contentType: .png) } } label: { Label("Save…", systemImage: "square.and.arrow.down") }
                    .buttonStyle(.borderedProminent)
                    .disabled(png == nil)
            }
        }
        .padding(20)
        .sheetSize(minWidth: 520, minHeight: 420)
        .task {
            guard png == nil else { return }
            do {
                let made = try SelectionPicture.png(job.data)
                png = made
                copy()
            } catch {
                problem = error.localizedDescription
            }
        }
        .fileExporter(isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), document: saving,
                      contentType: .png, defaultFilename: SelectionPicture.filename(job.title)) { result in
            switch result {
            case .failure(let error): problem = error.localizedDescription
            case .success(let url): said("Saved “\(url.lastPathComponent)”")
            }
        }
    }

    @ViewBuilder private var picture: some View {
        #if os(iOS)
        if let png, let image = UIImage(data: png) {
            Image(uiImage: image).resizable().scaledToFit().padding(12).accessibilityLabel("The screenshot")
        } else if problem == nil {
            ProgressView()
        }
        #else
        if let png, let image = NSImage(data: png) {
            Image(nsImage: image).resizable().scaledToFit().padding(12).accessibilityLabel("The screenshot")
        } else if problem == nil {
            ProgressView()
        }
        #endif
    }

    private func copy() {
        guard let png else { return }
        PictureClipboard.copy(png)
        copied = true
    }
}

/// GoodNotes' Convert: the chosen handwriting read on this device, shown with the ink above it to
/// check and correct, then Convert puts the words in a text box where the handwriting was (the
/// canvas's `replaceHandwriting`, one step to undo). When nothing can be read, the words can be
/// typed instead; Cancel leaves the page as it was.
struct ConvertHandwritingSheet: View {
    @Environment(\.dismiss) private var dismiss
    let job: SelectionJob
    /// The Text tool's style, for the box's font and format.
    let style: TextStyle
    let pageWidth: Double
    let convert: (DrawingData.Text) -> Void
    @State private var reading: HandwritingConversion.Reading?
    @State private var words = ""
    @State private var join = false
    /// Convert found the box would run past the foot of the largest page.
    @State private var tooLow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Convert to Text").font(.headline)
            ink
            Text(status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("convertStatus")
            TextEditor(text: $words)
                .font(.body)
                .frame(minHeight: 110)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
                .disabled(reading?.ink == nil)
                .onChange(of: words) { tooLow = false }
                .accessibilityLabel("The words read")
                .accessibilityIdentifier("convertWords")
            Toggle("Run the lines together into one paragraph", isOn: $join)
                .disabled(reading?.ink == nil)
                .onChange(of: join) { tooLow = false }
            Text("Convert puts these words in a text box where the handwriting was. \(Self.undoHow)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Convert") {
                    guard let reading, let text = HandwritingConversion.textBox(words, reading: reading, style: style, pageWidth: pageWidth, join: join)
                    else { return }
                    // Never past the foot of the largest page: the ink stays and the sheet says why.
                    guard HandwritingConversion.fitsOnPage(text) else { tooLow = true; return }
                    convert(text)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(reading?.ink == nil || words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || tooLong)
                .accessibilityIdentifier("convertNow")
            }
        }
        .padding(20)
        .sheetSize(minWidth: 520, minHeight: 460)
        .task {
            guard reading == nil else { return }
            let data = job.data
            let read = await Task.detached(priority: .userInitiated) { HandwritingConversion.read(data) }.value
            words = read.words
            reading = read
        }
    }

    /// The handwriting being read, small, on white.
    @ViewBuilder private var ink: some View {
        let pen = HandwritingConversion.penOnly(job.data)
        if let region = HandwritingReading.penBounds(pen)?.insetBy(dx: -12, dy: -12) {
            HandwritingExport.Part(data: pen, region: region)
                .aspectRatio(max(0.2, region.width / max(region.height, 1)), contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: 150)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                .environment(\.colorScheme, .light)
                .accessibilityLabel("The handwriting")
        }
    }

    /// More than one text box holds (5,000 characters): nothing is converted, so no words are lost.
    private var tooLong: Bool { !HandwritingConversion.fits(words, join: join) }

    private var status: String {
        guard let reading else { return "Reading your handwriting…" }
        if tooLong {
            return "That’s more than a text box holds (\(HandwritingConversion.length(words, join: join).formatted()) of "
                + "\(DrawingFormat.maxTextLength.formatted()) characters): shorten the words, or convert less handwriting at a time."
        }
        if tooLow { return "These words would run past the foot of the longest page: convert less handwriting at a time, or run the lines together." }
        if reading.ink == nil { return "There’s no handwriting in what’s chosen: the highlighter and text boxes aren’t converted." }
        if reading.rows.isEmpty { return "No words could be read in this handwriting. Type them here to convert it anyway, or Cancel." }
        return "Check the words, and change any that were read wrong."
    }

    static var undoHow: String {
        #if os(iOS)
        "Undo (or a two-finger double-tap) brings the handwriting back."
        #else
        "Undo (⌘Z) brings the handwriting back."
        #endif
    }
}
