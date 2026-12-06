import PDFKit
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The Book Chart's Print and Export PDF (lane w1-bookpage): the PDF is made on a detached worker from
/// a Sendable snapshot (BookChartPDF), previewed, then printed or saved, as the handwriting and prayer
/// exports are.
struct BookChartExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let outline: BookOutline.Built
    @State private var data: Data?
    @State private var problem: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if let data {
                    BookChartPDFPreview(data: data).frame(minHeight: 360)
                    HStack {
                        Button("Print…") { Self.print(data, title: "\(outline.book) · Book Chart") }
                        Button("Export PDF…") { saving = true }
                    }
                    .buttonStyle(.bordered)
                } else if let problem {
                    Text(problem).foregroundStyle(Theme.muted)
                } else {
                    ProgressView("Making the chart's PDF…").frame(maxWidth: .infinity)
                }
            }
            .padding(20)
            .navigationTitle("\(outline.book) · Book Chart")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .sheetSize(minWidth: 620, minHeight: 520)
        .task {
            let snapshot = BookChartPDF.snapshot(outline)
            do { data = try await Task.detached(priority: .userInitiated) { try BookChartPDF.pdf(snapshot) }.value }
            catch { problem = error.localizedDescription }
        }
        .fileExporter(isPresented: $saving, document: data.map { BookChartFile(data: $0) }, contentType: .pdf,
                      defaultFilename: "\(outline.book) Book Chart") { result in
            if case .failure(let error) = result { problem = error.localizedDescription }
        }
    }

    static func print(_ data: Data, title: String) {
        #if os(macOS)
        guard let pdf = PDFDocument(data: data), let info = NSPrintInfo.shared.copy() as? NSPrintInfo else { return }
        info.orientation = .landscape
        guard let operation = pdf.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true) else { return }
        operation.jobTitle = title
        operation.run()
        #else
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.jobName = title
        info.orientation = .landscape
        controller.printInfo = info
        controller.printingItem = data
        controller.present(animated: true)
        #endif
    }
}

struct BookChartFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

#if os(macOS)
struct BookChartPDFPreview: NSViewRepresentable {
    let data: Data
    func makeNSView(context: Context) -> PDFView { let view = PDFView(); view.autoScales = true; return view }
    func updateNSView(_ view: PDFView, context: Context) { view.document = PDFDocument(data: data) }
}
#else
struct BookChartPDFPreview: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView { let view = PDFView(); view.autoScales = true; return view }
    func updateUIView(_ view: PDFView, context: Context) { view.document = PDFDocument(data: data) }
}
#endif
