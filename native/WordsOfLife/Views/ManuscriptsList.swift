import SwiftUI

// Manuscripts (lane w1-writing): New Manuscript and every live manuscript, newest written first; a
// preparation's manuscript says so. Trash is the app's one Trash page (WritingTrash.swift).

struct ManuscriptsList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab

    var body: some View {
        let _ = model.revision
        // A save sets the manuscript's updatedAt (writeManuscript), so no revision is read here.
        let ordered = model.actions.manuscripts().sorted { ($0.updatedAt, $0.uid) > ($1.updatedAt, $1.uid) }
        NavigationStack {
            List {
                Section {
                    Button { model.newManuscript() } label: { Label("New Manuscript", systemImage: "plus") }
                        .accessibilityIdentifier("manuscripts.new")
                }
                Section {
                    if ordered.isEmpty {
                        Text("A manuscript is long writing with headings and an outline, where words you add from a clipping, a verse or a note keep their source as a footnote.")
                            .font(Theme.small).foregroundStyle(Theme.muted)
                    }
                    ForEach(ordered, id: \.uid) { m in
                        Button { model.openManuscript(m.uid) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.title).font(Theme.cardTitle).foregroundStyle(Theme.ink)
                                let prep = m.prepUID.isEmpty ? nil : model.actions.sermonPrep(m.prepUID)
                                Text((prep.map { "Sermon preparation · " + $0.displayTitle + " · " } ?? "")
                                     + "Written " + m.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(Theme.small).foregroundStyle(Theme.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            // A preparation's manuscript goes to Trash with its preparation, never on its own.
                            if m.prepUID.isEmpty || model.actions.sermonPrep(m.prepUID)?.deletedAt != nil {
                                Button("Move to Trash", role: .destructive) { model.save { try model.actions.trashManuscript(m.uid) } }
                            }
                        }
                        .accessibilityIdentifier("manuscripts.row." + m.uid)
                    }
                }
            }
            .navigationTitle("Manuscripts")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { if !inTab { ToolbarItem(placement: .confirmationAction) { SheetDone { dismiss() } } } }
        }
        .accessibilityIdentifier("manuscripts.page")
    }
}
