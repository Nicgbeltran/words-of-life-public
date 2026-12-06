import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Save, share or print handwriting (HandwritingExport.swift): Letter or A4 pages, one zoomable PDF
/// page, or a picture, with what's shown on the sheets, previewed as the file will be. The choices
/// are kept on this device. Save… asks where; Share hands the file to Messages, Mail, AirDrop and
/// the rest; Print prints the pages (on the Mac its dialog saves a PDF too).
struct HandwritingExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let source: HandwritingExport.Source
    @State private var options = HandwritingExport.Options()
    @State private var loaded = false
    @State private var saving: HandwritingFileDocument?
    @State private var making = false
    @State private var problem: String?

    typealias Export = HandwritingExport

    var body: some View {
        let sheets = Export.sheets(source.drawings, options: options)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Export handwriting").font(.headline)
                    Text([source.title, source.subtitle].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("Format", selection: $options.format) {
                ForEach(Export.Format.allCases) { Text($0.short).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("exportFormat")
            .disabled(making)
            Text(options.format.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            choices.disabled(making)
            preview(sheets)
            footer(sheets)
        }
        .padding(20)
        .sheetSize(minWidth: 560, minHeight: 640)
        #if os(iOS)
        // A page-sized sheet on the iPad, so the preview shows a sheet you can read.
        .presentationSizing(.page)
        #endif
        .onAppear {
            guard !loaded else { return }
            loaded = true
            options = Export.Options.decoded(model.defaults.string(forKey: Export.Options.key) ?? "")
        }
        .onChange(of: options) { model.defaults.set(options.json, forKey: Export.Options.key) }
        .fileExporter(isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), document: saving,
                      contentType: saving?.contentType ?? .pdf, defaultFilename: Export.filename(source.title)) { result in
            switch result {
            case .failure(let error): model.report(error)
            case .success(let url): model.message = "Saved “\(url.lastPathComponent)”"
            }
        }
        .alert("Couldn’t export the handwriting", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
    }

    // MARK: Choices

    @ViewBuilder private var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            if options.format.isPaged {
                HStack(spacing: 12) {
                    Picker("Size", selection: $options.fit) {
                        Text("Fill the paper’s width").tag(Export.Fit.width)
                        Text("Each page on one sheet").tag(Export.Fit.sheet)
                    }
                    .fixedSize()
                    .help("Fill the width: as large as it fits across, running on to more sheets. One sheet: each page of handwriting shrunk to fit a sheet.")
                    Picker("Orientation", selection: $options.landscape) {
                        Text("Portrait").tag(false)
                        Text("Landscape").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            if options.format == .picture {
                Picker("Sharpness", selection: $options.sharpness) {
                    ForEach(Export.Sharpness.allCases, id: \.self) { s in
                        let size = Export.sheets(source.drawings, options: with(s)).first.map { Export.pixelSize($0.size, sharpness: s) }
                        Text(s.title + (size.map { " · \($0.width.formatted()) × \($0.height.formatted()) pixels" } ?? "")).tag(s)
                    }
                }
                .fixedSize()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { toggles }
                VStack(alignment: .leading, spacing: 6) { toggles }
            }
        }
    }

    @ViewBuilder private var toggles: some View {
        Toggle("Trim the empty paper", isOn: $options.trim)
            .help("Leave out the blank paper above, below and beside the writing")
        Toggle("The paper’s lines", isOn: $options.lines)
            .help("The lines or grid you wrote on; off, the ink on plain white")
        Toggle(options.format.isPaged ? "Name, day and page numbers" : "Name and day at the top", isOn: $options.heading)
        // Only for pages with tape (DrawingTape): off, it hides what it covers, as on the page.
        if source.drawings.contains(where: { !$0.tapes.isEmpty }) {
            Toggle("Lift the tape", isOn: $options.revealTape)
                .help("Show what the tape covers, faintly tinted where it was; off, the tape hides it as on the page")
        }
    }

    private func with(_ sharpness: Export.Sharpness) -> Export.Options {
        var o = options
        o.sharpness = sharpness
        return o
    }

    // MARK: Preview

    /// The sheets as the file has them: drawn by the same view at the preview's size.
    private func preview(_ sheets: [Export.Sheet]) -> some View {
        GeometryReader { geo in
            let room = max(120, geo.size.width - 32)
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(Array(sheets.enumerated()), id: \.offset) { n, sheet in
                        let zoom = min(room / sheet.size.width, options.format.isPaged ? 1 : 0.6)
                        Export.SheetView(sheet: sheet, source: source, options: options, number: n + 1, of: sheets.count, zoom: zoom)
                            .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                            .accessibilityElement()
                            .accessibilityLabel(sheets.count > 1 ? "Page \(n + 1) of \(sheets.count)" : "The \(options.format == .picture ? "picture" : "page")")
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .frame(minHeight: 260)
    }

    // MARK: Save, share, print

    private func footer(_ sheets: [Export.Sheet]) -> some View {
        HStack(spacing: 10) {
            Text(summary(sheets)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 8)
            if making { ProgressView().controlSize(.small) }
            // Nothing to export (every page blank): Print, Share and Save are all off (W1-34).
            let none = source.drawings.isEmpty
            if options.format.isPaged {
                Button { make { printSheets($0) } } label: { Label("Print…", systemImage: "printer") }
                    .disabled(making || none)
            }
            ShareLink(item: HandwritingFile(source: source, options: options),
                      preview: SharePreview(Export.filename(source.title), image: Image(systemName: options.format.isPDF ? "doc.richtext" : "photo"))) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
            .disabled(making || none)
            Button { make { saving = HandwritingFileDocument($0) } } label: { Label("Save…", systemImage: "square.and.arrow.down") }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(making || none)
                .accessibilityIdentifier("exportSave")
        }
    }

    private func summary(_ sheets: [Export.Sheet]) -> String {
        let pages = Export.pagesLine(source)
        guard !source.drawings.isEmpty else { return pages }
        switch options.format {
        case .letter, .a4:
            return pages + " on \(sheets.count) \(options.format == .letter ? "Letter" : "A4") sheet\(sheets.count == 1 ? "" : "s")"
        case .onePage:
            return pages + ", \(sheets.count == 1 ? "one PDF page" : "\(sheets.count) PDF pages") at full size"
        case .picture:
            guard let sheet = sheets.first else { return pages }
            let px = Export.pixelSize(sheet.size, sharpness: options.sharpness)
            let line = pages + " in one picture, \(px.width.formatted()) × \(px.height.formatted()) pixels"
            // So long that it's drawn less sharp than asked, to stay a picture a phone opens.
            return Export.pixelScale(sheet.size, sharpness: options.sharpness) < CGFloat(options.sharpness.rawValue) - 0.01
                ? line + ". That’s as sharp as a picture this long can be: the Zoomable PDF stays sharp at any size." : line
        }
    }

    /// Makes the file on a worker (a moment for a long page), then hands it on with the choices it
    /// was made with; the choices are locked meanwhile.
    private func make(_ then: @escaping (Export.Made) -> Void) {
        making = true
        let chosen = options
        Task { @MainActor in
            defer { making = false }
            do { then(try await Export.prepared(source, options: chosen)) } catch { problem = error.localizedDescription }
        }
    }

    private func printSheets(_ made: Export.Made) {
        let chosen = made.options
        #if os(macOS)
        guard let document = PDFDocument(data: made.data) else { problem = Export.Failure.render.localizedDescription; return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        if let paper = chosen.format.paper { info.paperSize = chosen.landscape ? NSSize(width: paper.height, height: paper.width) : paper }
        info.orientation = chosen.landscape ? .landscape : .portrait
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        guard let operation = document.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: false) else { return }
        operation.jobTitle = Export.filename(source.title)
        operation.run()
        #else
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = Export.filename(source.title)
        info.outputType = .general
        info.orientation = chosen.landscape ? .landscape : .portrait
        controller.printInfo = info
        controller.printingItem = made.data
        controller.present(animated: true)
        #endif
    }
}

extension AppModel {
    /// Opens the export sheet on a note's handwriting (or one of its drawings).
    func exportHandwriting(_ note: Note, drawing: String? = nil) {
        guard let source = handwritingSource(note, only: drawing) else {
            message = "This note’s handwriting isn’t here yet (it may still be coming from iCloud)"
            return
        }
        exportingHandwriting = source
    }

    /// The sermon's handwriting, every page.
    func exportHandwriting(_ sermon: SermonSession) {
        guard let source = handwritingSource(sermon) else {
            message = "“\(sermon.displayTitle)” has no handwriting yet"
            return
        }
        exportingHandwriting = source
    }

    /// The note being written: its drawings as saved in the study (or the one asked for).
    func exportHandwriting(editing e: Editing, drawing: String? = nil) {
        guard let source = handwritingSource(editing: e, drawing: drawing) else { message = "This note has no handwriting to export"; return }
        exportingHandwriting = source
    }

    /// File › Export Handwriting…: the note being written, else the sermon open.
    var canExportHandwriting: Bool {
        drawing == nil && ((editing.map { !notePages($0).isEmpty } ?? false) || (showingSermon && currentSermon != nil))
    }

    func exportHandwriting() {
        if let e = editing, !notePages(e).isEmpty {
            exportHandwriting(editing: e)
        } else if showingSermon, let sermon = currentSermon {
            exportHandwriting(sermon)
        } else {
            message = "Open a note with handwriting, or a sermon, to export its handwriting"
        }
    }
}

/// "Export Handwriting…" for a note with drawings, in its card's menu.
struct HandwritingExportMenuItem: View {
    @Environment(AppModel.self) private var model
    let note: Note

    var body: some View {
        if !model.notePages(note).isEmpty {
            Button { model.exportHandwriting(note) } label: { Label("Export Handwriting…", systemImage: "square.and.arrow.up") }
        }
    }
}
