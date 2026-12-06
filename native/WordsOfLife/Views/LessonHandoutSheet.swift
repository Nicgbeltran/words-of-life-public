import SwiftUI
import UniformTypeIdentifiers
import PDFKit

/// A group lesson's Handout (for the group, without leader's notes) or Leader's copy, as a PDF:
/// a preview, Save PDF… and Print… on the Mac, the iPad and the iPhone (lane w1-lesson). Built on a
/// detached worker from a snapshot (LessonHandout.Content), as the prayer export is.
struct LessonHandoutSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let lesson: Lesson
    /// The last copy chosen: a view setting, not study data.
    @AppStorage("lessonHandoutLeader", store: AppModel.viewDefaults) private var leader = false
    @State private var made: LessonHandout.Made?
    @State private var problem: String?
    @State private var preparation = PrayerUIExport.Preparation()
    @State private var document: PrayerExportDocument?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Copy", selection: Binding(get: { leader }, set: { leader = $0; make() })) {
                    Text("Handout").tag(false)
                    Text("Leader’s copy").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("handout.copy")
                Text(leader ? "Everything: the main point, Let them find or Tell them, and your leader’s notes."
                            : "For the group: the questions with room to write. Your leader’s notes stay off it.")
                    .font(Theme.small).foregroundStyle(Theme.muted)
                if !leader {
                    Toggle("Print the main point", isOn: Binding(get: { lesson.printMainPoint }, set: { on in
                        if model.save({ try model.actions.setLessonPrinting(lesson, mainPoint: on) }) { make() }
                    }))
                    .accessibilityIdentifier("handout.mainPoint")
                }
                Toggle("Print the passage", isOn: Binding(get: { lesson.printPassage }, set: { on in
                    if model.save({ try model.actions.setLessonPrinting(lesson, passage: on) }) { make() }
                }))
                .accessibilityIdentifier("handout.passage")
                if let made {
                    if let message = made.message { Text(message).font(Theme.small).foregroundStyle(Theme.ink).accessibilityIdentifier("handout.message") }
                    PrayerPDFPreview(data: made.data)
                        .frame(minHeight: 320)
                        .background(Theme.desk)
                        .accessibilityIdentifier("handout.preview")
                } else if preparation.making {
                    ProgressView("Making the PDF…").frame(maxWidth: .infinity, minHeight: 320)
                } else {
                    Spacer(minLength: 320)
                }
                if let problem { Text(problem).font(Theme.small).foregroundStyle(.red) }
                HStack(spacing: 8) {
                    Button("Save PDF…") { if let made { document = PrayerExportDocument(data: made.data) } }
                        .buttonStyle(.pill).disabled(made == nil)
                        .accessibilityIdentifier("handout.save")
                    Button("Print…") { if let made { printPDF(made.data) } }
                        .buttonStyle(.prominentPill).disabled(made == nil)
                        .accessibilityIdentifier("handout.print")
                }
            }
            .padding(20)
            .navigationTitle(leader ? "Leader’s copy" : "Handout")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .sheetSize(minWidth: 520, minHeight: 680)
        .task { make() }
        .onDisappear { preparation.invalidate() }
        .fileExporter(isPresented: Binding(get: { document != nil }, set: { if !$0 { document = nil } }), document: document,
                      contentType: .pdf, defaultFilename: fileName) { result in
            if case .failure(let error) = result { problem = error.localizedDescription }
        }
        .accessibilityIdentifier("handout.sheet")
    }

    private var fileName: String {
        let title = model.actions.lessonText(lesson.uid, .title)
        return (title.isEmpty ? lesson.passage.label : title) + (leader ? " (leader’s copy)" : " (handout)")
    }

    private func make() {
        let content = model.actions.lessonHandoutContent(lesson, library: model.library)
        let leader = leader
        let token = preparation.begin()
        made = nil; problem = nil
        Task {
            do {
                let result = try await Task.detached { try LessonHandout.pdf(content, leader: leader) }.value
                guard preparation.finish(token) else { return }
                made = result
            } catch {
                if preparation.finish(token) { problem = error.localizedDescription }
            }
        }
    }

    private func printPDF(_ data: Data) {
        #if os(macOS)
        guard let pdf = PDFDocument(data: data), let operation = pdf.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleDownToFit, autoRotate: false) else { return }
        operation.jobTitle = fileName; operation.run()
        #else
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil); info.jobName = fileName; info.outputType = .general
        controller.printInfo = info; controller.printingItem = data; controller.present(animated: true)
        #endif
    }
}
