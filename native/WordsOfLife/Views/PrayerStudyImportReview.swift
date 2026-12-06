import SwiftUI

struct StudyImportReview: Identifiable {
    let id = UUID()
    var data: Data
    var preview: WebImport.Preview
    /// The folder the backup was chosen from: own books' files wait beside it (lane own-books).
    var beside: URL? = nil
}

/// Import is additive; verified recovery belongs only to a fresh study. The same review is
/// available on Mac, iPad and iPhone, with no replacement of current writing by ID.
struct PrayerStudyImportReview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var review: StudyImportReview
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZoneHeading("Review study import", kind: .prayer)
            Text("Import adds missing records. Different versions below show which copy will be used.")
                .font(.study(15)).foregroundStyle(Theme.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    records("Added", review.preview.added)
                    records("Skipped · already identical", review.preview.skipped)
                    records("Different versions", review.preview.conflicting)
                }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            if !review.preview.canRestoreFresh {
                Text("Verified restore requires a fresh study. This study already has records.")
                    .font(Theme.small).foregroundStyle(Theme.muted)
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(Theme.muted).textSelection(.enabled) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Verified restore into fresh study") { save(.verifiedFreshRestore) }
                    .disabled(busy || !review.preview.canRestoreFresh)
                Button("Import reviewed changes") { save(.additiveImport) }
                    .buttonStyle(.prominentPill).disabled(busy).keyboardShortcut(.defaultAction)
            }
        }.padding(20).sheetSize(minWidth: 450, minHeight: 400).background(Theme.sheet)
    }
    private func records(_ label: String, _ rows: [WebImport.PreviewRow]) -> some View {
        DisclosureGroup("\(label) (\(rows.count))") {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.label).font(.study(14))
                    if let resolution = row.resolution { Text(resolution.description).font(Theme.small).foregroundStyle(Theme.muted) }
                    // In words (lane daily-plain, W1-53); the section key itself is unchanged.
                    Text(StudyImportNames.label(row.section)).font(Theme.small).foregroundStyle(Theme.muted)
                        .help(row.section)
                }.padding(.vertical, 3)
            }
        }
    }
    private func save(_ mode: WebImport.Mode) {
        busy = true
        defer { busy = false }
        do {
            let report = try WebImport.run(review.data, context: model.context, library: model.library, mode: mode, filesBeside: review.beside)
            model.message = report.description
            model.changed()
            if report.problems.isEmpty { dismiss() }
            else { problem = report.problems.joined(separator: "\n") }
        } catch { problem = error.localizedDescription }
    }
}
