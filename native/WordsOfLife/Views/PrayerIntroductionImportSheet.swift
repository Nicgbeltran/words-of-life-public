import SwiftUI
import UniformTypeIdentifiers

struct PrayerIntroductionImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var review: StudyImportReview?
    @State private var problem: String?
    #if os(macOS) && !PUBLIC_EDITION
    @State private var ebenezer = false
    #endif
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Review existing prayer writing and saved selections before importing. An imported selection is not evidence of prayer.")
                    Button("Choose a Words of Life study archive…") { choosing = true }
                    #if !PUBLIC_EDITION
                    #if os(macOS)
                    Button("Review an Ebenezer source folder…") { ebenezer = true }
                    #else
                    Text("Review an Ebenezer source folder on your Mac; the accepted prayer records then sync here. You can review a study archive on this device.").font(.caption)
                    #endif
                    #endif
                    if let problem { Text(problem) }
                }.padding(20)
            }.navigationTitle("Import existing prayers")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 420, minHeight: 400)
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get(); let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    review = StudyImportReview(data: data, preview: try WebImport.preview(data, context: model.context))
                } catch { problem = error.localizedDescription }
            }
            .sheet(item: $review) { PrayerStudyImportReview(review: $0) }
            #if os(macOS) && !PUBLIC_EDITION
            .sheet(isPresented: $ebenezer) { PrayerImportReviewView() }
            #endif
    }
}
