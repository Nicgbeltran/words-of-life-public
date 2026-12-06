import SwiftUI

/// Highlights in the native app (Highlights.swift; the web app's Highlights view, My palettes and
/// the pen in the verse margin).

/// A line of text asked for in a small sheet (a name, a tag), which starts fresh each time it opens.
struct TextPrompt: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var detail = ""
    var placeholder = "Name"
    var action = "Save"
    @State var text: String
    let done: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(finish)
                .accessibilityIdentifier("textPrompt.field")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action, action: finish).keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding()
        .sheetSize(minWidth: 340)
    }

    private func finish() {
        let value = text.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        done(value)
        dismiss()
    }
}

/// Something to ask for with a TextPrompt (Identifiable, so each opening starts fresh).
struct PromptRequest: Identifiable {
    let id = UUID()
    var title: String
    var detail = ""
    var placeholder = "Name"
    var action = "Save"
    var initial = ""
    var done: (String) -> Void
}

/// Your own styles (My palettes): a colour and style under your name, in a palette. Editing or
/// removing one changes no mark already made with it.
/// The notes on a verse (its pen in the margin), in reading order, newest first on the same words,
/// and a new note on the whole verse.
/// A highlight in the list: its style, words and filing, with its note (or a new one), filing,
/// tags and removal.
struct HighlightCard: View {
    @Environment(AppModel.self) private var model
    let mark: Mark
    @State private var prompt: PromptRequest?

    var body: some View {
        let notes = model.actions.fetch(Note.self, #Predicate { $0.deletedAt == nil }).filter { $0.highlightUID == mark.uid }
        let tags = model.actions.tags(of: mark.uid)
        let notebooks = model.actions.fetch(Notebook.self).filter { $0.deletedAt == nil }.sorted { $0.name < $1.name }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                StyleSwatch(color: mark.color, style: mark.style)
                Text(mark.anchor.reference).font(.caption.bold()).foregroundStyle(Theme.accent)
                Text(model.highlightDescription(mark)).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    if let note = notes.first {
                        Button(notes.count > 1 ? "Open note (\(notes.count))" : "Open note") { model.reveal(note) }
                    }
                    Button("Add note") { model.revealMark(mark); model.newNote(on: mark.anchor, highlightUID: mark.uid) }
                    Menu("File in") {
                        Button("Unfiled") { model.save { try model.actions.file("highlight", mark.uid, in: nil) } }
                        ForEach(notebooks, id: \.uid) { n in Button(n.name) { model.save { try model.actions.file("highlight", mark.uid, in: n) } } }
                    }
                    Button("Add a tag…") {
                        prompt = PromptRequest(title: "Tag this highlight", placeholder: "Tag", action: "Add") { name in
                            model.save {
                                try model.actions.addTag(name, to: "highlight", mark.uid)
                                try model.context.save()
                            }
                        }
                    }
                    if model.actions.markVersions(of: mark.uid).count > 1 {
                        Button("Earlier Versions…") { model.openEarlierVersions(.init(kind: "highlight", item: mark.uid)) }
                    }
                    Divider()
                    Button("Remove highlight", role: .destructive) { model.removeHighlight(mark) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            Text(Quotation.marked(mark.quote)).font(.reading(14).italic()).lineLimit(3)
            let notebook = mark.notebookUID.flatMap { id in notebooks.first { $0.uid == id } }
            if notebook != nil || !tags.isEmpty || !notes.isEmpty {
                HStack(spacing: 6) {
                    if let notebook { Label(notebook.name, systemImage: "folder").font(.caption2) }
                    ForEach(tags, id: \.uid) { Text("#" + $0.name).font(.caption2).foregroundStyle(Theme.accent) }
                    if !notes.isEmpty { Label("\(notes.count)", systemImage: "note.text").font(.caption2) }
                }
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { model.revealMark(mark) }
        .sheet(item: $prompt) { p in TextPrompt(title: p.title, detail: p.detail, placeholder: p.placeholder, action: p.action, text: p.initial, done: p.done) }
    }
}
