import SwiftUI

/// A sibling of the card's open button, so Attach never nests a button inside another button.
struct NoteNamedPlaces: View {
    @Environment(AppModel.self) private var model
    let note: Note
    var mentions: [Daily.Passage] = []

    var body: some View {
        let suggestions = model.quotedPlaces(of: note)
        if !mentions.isEmpty || !suggestions.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    Label("Names", systemImage: "link")
                    if !mentions.isEmpty { Text(mentions.map(\.label).joined(separator: ", ")) }
                    ForEach(suggestions, id: \.self) { ref in
                        Button("Attach to \(ref.formatted)") { model.attachQuotedPlace(note, ref) }
                            .buttonStyle(.borderless)
                    }
                }.font(Theme.small).foregroundStyle(Theme.muted)
            }.scrollIndicators(.hidden)
        }
    }
}

struct NoPassageAttachButton: View {
    @Environment(AppModel.self) private var model
    @State private var noteUID: String?
    var body: some View {
        Button("Attach to passage…") {
            model.save()
            if let editing = model.editing, !editing.isUnsaved { noteUID = editing.noteUID }
        }
        .font(.caption).buttonStyle(.borderless)
        .accessibilityIdentifier("noteAttachment.attachTo")
        .sheet(isPresented: Binding(get: { noteUID != nil }, set: { if !$0 { noteUID = nil } })) {
            if let noteUID { NoteAttachmentDestination(noteUID: noteUID) }
        }
    }
}
