import SwiftUI
import UniformTypeIdentifiers
import PDFKit

struct PrayerExportDocument: FileDocument {
    static var markdownType: UTType { UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText }
    static var readableContentTypes: [UTType] { [.plainText, .json, .commaSeparatedText, .pdf, markdownType] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
struct PrayerExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let items: [PrayerItem]
    var session: Prayers.Hand? = nil
    @State private var options = PrayerUIExport.Options()
    @State private var format = "Markdown"
    @State private var data = PrayerUI.Data()
    @State private var preview = ""
    @State private var problem: String?
    @State private var document: PrayerExportDocument?
    @State private var preparation = PrayerUIExport.Preparation()
    @State private var documentType = PrayerExportDocument.markdownType
    @State private var pdfData: Data?
    private var making: Bool { preparation.making }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("A selected private copy. Review the sections and redactions before saving or printing. IDs and dates are preserved. Exports are not prayer or conversation evidence; copies can outlive later removal.").font(.callout).foregroundStyle(Theme.muted)
                    Picker("Format", selection: Binding(get: { format }, set: { format = $0; refresh() })) { ForEach(session == nil ? ["Markdown", "JSON", "CSV", "PDF"] : ["Markdown", "JSON", "PDF"], id: \.self) { Text($0).tag($0) } }
                    Toggle("Request words", isOn: reviewedOptions.body); Toggle("Answer stories", isOn: reviewedOptions.answers)
                    if format != "CSV" {
                        Toggle("Developments", isOn: reviewedOptions.developments); Toggle("Request revisions", isOn: reviewedOptions.revisions)
                        Toggle("Prayer records", isOn: reviewedOptions.events); Toggle("State history", isOn: reviewedOptions.states)
                        Toggle("Saved selection membership", isOn: reviewedOptions.membership); Toggle("Removed timeline entries", isOn: reviewedOptions.removed)
                    } else { Text("CSV exports the request rows and chosen current words only. Use JSON or Markdown for timelines.").font(.caption) }
                    Text("Redact these words or names (one per line)").font(Theme.label)
                    TextEditor(text: reviewedOptions.redact).frame(minHeight: 80)
                    Text("Preview of selected content").font(Theme.zoneTitle)
                    Text(preview).font(.system(.body, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if let pdfData { PrayerPDFPreview(data: pdfData).frame(height: 420) }
                    if let problem { Text(problem); Button("Retry reading", action: load) }
                    FlowLayout(spacing: 8) {
                        Button("Save selected copy…") { make(printing: false) }.disabled(making || problem != nil)
                        if format == "PDF" { Button("Preview PDF pages") { makePDFPreview() }.disabled(making); Button("Print selected cards…") { make(printing: true) }.disabled(making || problem != nil) }
                        if making { ProgressView("Preparing selected copy…") }
                    }
                }.padding(20)
            }.navigationTitle("Selected private export")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 480, minHeight: 600)
        .task { load() }
        .onDisappear { preparation.invalidate() }
        .fileExporter(isPresented: Binding(get: { document != nil }, set: { if !$0 { document = nil } }), document: document, contentType: documentType, defaultFilename: "Selected prayers") { result in
            switch result { case .success: break; case .failure(let error): problem = error.localizedDescription }
        }
    }
    private var contentType: UTType { switch format { case "JSON": return .json; case "CSV": return .commaSeparatedText; case "PDF": return .pdf; default: return PrayerExportDocument.markdownType } }
    private var reviewedOptions: Binding<PrayerUIExport.Options> { Binding(get: { options }, set: { options = $0; refresh() }) }
    private func load() { do { data = try PrayerUI.load(model.actions); problem = nil; refresh() } catch { problem = error.localizedDescription } }
    private func refresh() {
        preparation.invalidate(); pdfData = nil; document = nil
        let records = PrayerUIExport.records(items, data: data, options: options)
        do {
            if let session {
                let value = PrayerUIExport.session(session, records: records, data: data, options: options)
                preview = format == "JSON" ? try PrayerUIExport.sessionJSON(value) : PrayerUIExport.sessionMarkdown(value)
            } else { preview = format == "JSON" ? try PrayerUIExport.json(records) : format == "CSV" ? PrayerUIExport.csv(records) : PrayerUIExport.markdown(records) }
        } catch { problem = error.localizedDescription }
    }
    private func makePDFPreview() {
        let token = preparation.begin(); let text = preview
        Task {
            do {
                let bytes = try await Task.detached { try PrayerUIExport.pdf(text) }.value
                guard preparation.finish(token) else { return }
                pdfData = bytes
            } catch { if preparation.finish(token) { problem = error.localizedDescription } }
        }
    }
    private func make(printing: Bool) {
        let token = preparation.begin(); let text = preview; let isPDF = format == "PDF"; let type = contentType
        Task {
            do {
                let bytes = try await Task.detached { isPDF ? try PrayerUIExport.pdf(text) : Data(text.utf8) }.value
                guard preparation.finish(token) else { return }
                if printing { printPDF(bytes) } else { documentType = type; document = PrayerExportDocument(data: bytes) }
            } catch { if preparation.finish(token) { problem = error.localizedDescription } }
        }
    }
    private func printPDF(_ data: Data) {
        #if os(macOS)
        guard let pdf = PDFDocument(data: data), let operation = pdf.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleDownToFit, autoRotate: false) else { return }
        operation.jobTitle = "Selected prayer cards"; operation.run()
        #else
        let controller = UIPrintInteractionController.shared; controller.printingItem = data; controller.present(animated: true)
        #endif
    }
}
#if os(macOS)
struct PrayerPDFPreview: NSViewRepresentable {
    let data: Data
    func makeNSView(context: Context) -> PDFView { let view = PDFView(); view.autoScales = true; return view }
    func updateNSView(_ view: PDFView, context: Context) { view.document = PDFDocument(data: data) }
}
#else
struct PrayerPDFPreview: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView { let view = PDFView(); view.autoScales = true; return view }
    func updateUIView(_ view: PDFView, context: Context) { view.document = PDFDocument(data: data) }
}
#endif
