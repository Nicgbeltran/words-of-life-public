#if os(macOS)
import SwiftUI

/// Settings › Copying (the Mac): the copy-verses template the Services use (Copy Bible Verses,
/// Replace with Passage; Model/BibleServices.swift), as Logos's copy-verses template: the reference
/// before or after the words, verse numbers, the version's name, one paragraph or a verse a line.
/// This Mac's choice, kept in AppModel.viewDefaults.
struct CopyingSettings: View {
    @AppStorage(VerseCopyTemplate.referenceKey, store: AppModel.viewDefaults) private var reference = VerseCopyTemplate.Placement.before
    @AppStorage(VerseCopyTemplate.numbersKey, store: AppModel.viewDefaults) private var numbers = true
    @AppStorage(VerseCopyTemplate.versionKey, store: AppModel.viewDefaults) private var version = true
    @AppStorage(VerseCopyTemplate.layoutKey, store: AppModel.viewDefaults) private var layout = VerseCopyTemplate.Layout.paragraph

    var body: some View {
        Form {
            Section {
                Picker("Reference", selection: $reference) {
                    ForEach(VerseCopyTemplate.Placement.allCases) { Text($0.name).tag($0) }
                }
                Toggle("Verse numbers", isOn: $numbers)
                Toggle("The version’s name (\(StudyBible.id))", isOn: $version)
                Picker("Verses", selection: $layout) {
                    ForEach(VerseCopyTemplate.Layout.allCases) { Text($0.name).tag($0) }
                }
            } header: {
                Text("Verses fetched by reference")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(example)
                        .font(.callout)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    Text("Select a reference in any app (Mail, Notes, Obsidian, a web page) and choose Services › Words of Life: Copy Bible Verses, Replace with Passage or Open Passage, from its app menu or right-click menu. The words are your \(StudyBible.id), from this Mac’s library; a verse missing in the source says so. The reader’s own Copy keeps every footnote and heading, as before.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// The template on stand-in words (no Scripture), so its shape shows.
    private var example: String {
        let template = VerseCopyTemplate(reference: reference, verseNumbers: numbers, version: version, layout: layout)
        return template.format(.init(reference: "Romans 8:28–29", verses: [.init(label: "28", text: "The first verse’s words…"),
                                                                            .init(label: "29", text: "The next verse’s words…")]))
    }
}
#endif
