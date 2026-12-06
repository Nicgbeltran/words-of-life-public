import SwiftUI

/// Drafts Claude proposed (Drafts.swift). Nothing here is part of the study until accepted, and
/// accepting keeps the draft in the note's revision history. As the web app's Drafts view.
struct DraftsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    /// Closes the sheet; in a tab (lane Every tab) the page stays: its tab's × closes it, and a
    /// dismiss there could take a collapsed iPad split back to the sidebar.
    private func leave() { if !inTab { dismiss() } }

    var body: some View {
        let all = model.drafts()
        let waiting = all.filter { $0.status == "pending" }
        let decided = all.filter { $0.status != "pending" }.sorted { ($0.decidedAt ?? $0.createdAt) > ($1.decidedAt ?? $1.createdAt) }
        VStack(spacing: 0) {
            HStack {
                Text("Drafts from Claude").font(.headline)
                Spacer()
                SheetDone { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
            List {
                Label("Proposed by Claude through the words-of-life tools. Nothing here is part of your study until you accept it.",
                      systemImage: "sparkles")
                    .font(.callout).foregroundStyle(.secondary)
                if waiting.isEmpty {
                    Text("No drafts are waiting for review.").foregroundStyle(.secondary)
                }
                ForEach(waiting, id: \.uid) { draft in DraftCard(draft: draft) }
                if !decided.isEmpty {
                    Section("Earlier drafts") {
                        ForEach(decided, id: \.uid) { draft in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(DraftCard.place(draft, model: model)).font(.caption.bold())
                                    Text(DraftCard.outcome(draft)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if draft.status == "dismissed" {
                                    Button("Back to review") { model.dismissDraft(draft, restore: true) }
                                        .buttonStyle(.borderless).font(.caption)
                                }
                            }
                        }
                    }
                }
            }
        }
        .sheetSize(minWidth: 560, minHeight: 520)
    }
}

struct DraftCard: View {
    @Environment(AppModel.self) private var model
    let draft: Draft

    static func place(_ draft: Draft, model: AppModel) -> String {
        draft.isNewNote ? draft.anchor.reference : draft.noteUID.flatMap { model.actions.note($0) }?.anchor.reference ?? "A note"
    }

    static func outcome(_ draft: Draft) -> String {
        let what = draft.status == "accepted" ? (draft.edited ? "accepted after your edits" : "accepted") : "dismissed"
        return "\(what) · \(draft.author), \((draft.decidedAt ?? draft.createdAt).formatted(date: .abbreviated, time: .shortened))"
    }

    var body: some View {
        let note = draft.noteUID.flatMap { model.actions.note($0) }
        let current = note.flatMap { model.actions.current($0) }
        // An edit identical to the note as it is now has nothing left to accept.
        let same = !draft.isNewNote && current?.body.trimmingCharacters(in: .whitespacesAndNewlines) == draft.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let unavailable = !draft.isNewNote && (note == nil || note?.deletedAt != nil)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(draft.isNewNote ? "Proposed note" : "Proposed edit")
                    .font(.caption.bold()).padding(.horizontal, 7).padding(.vertical, 2)
                    .background(.purple.opacity(0.15), in: Capsule())
                Button { model.revealDraft(draft) } label: {
                    Label(Self.place(draft, model: model), systemImage: "arrow.up.right").font(.caption.bold())
                }
                .buttonStyle(.borderless)
                .help("Show these words in the reader")
            }
            Text(Quotation.marked(draft.isNewNote ? draft.quote : note?.quote ?? "")).font(.reading(14).italic()).lineLimit(3)
            Text("From \(draft.author) · \(draft.modelName) · \(draft.createdAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
            (Text("Asked: ").bold() + Text(draft.request)).font(.caption)
            if !draft.sources.isEmpty {
                (Text("Cites: ").bold() + Text(draft.sources.joined(separator: " · "))).font(.caption)
            }
            if draft.isNewNote, !filing.isEmpty {
                (Text("Suggested filing: ").bold() + Text(filing)).font(.caption)
            }
            Group {
                if draft.isNewNote {
                    NoteBody(text: draft.body)
                } else if unavailable {
                    Label("The note is in Trash. Restore it to review this edit.", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                } else {
                    if same {
                        Label("Your note already reads exactly like this draft. Dismiss it.", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    } else if let base = draft.baseRevision, base != current?.uid {
                        Label("Your note changed after this draft was written. The changes below are against your note as it is now; accepting adds the draft as the newest version, and earlier versions stay in its history.",
                              systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    }
                    Changes(before: current?.body ?? "", after: draft.body)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
            HStack {
                Button { model.acceptDraft(draft, reviewed: current?.uid) } label: { Label("Accept", systemImage: "checkmark") }
                    .buttonStyle(.borderedProminent)
                    .disabled(same || unavailable)
                Button { model.editDraft(draft) } label: { Label("Edit, then accept", systemImage: "square.and.pencil") }
                    .disabled(same || unavailable)
                Spacer()
                Button(role: .destructive) { model.dismissDraft(draft) } label: { Label("Dismiss", systemImage: "xmark") }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 8)
    }

    /// The notebook (if it's still there) and tags it suggests; tags that don't exist yet say so.
    private var filing: String {
        let notebook = draft.notebookUID.flatMap { id in model.actions.fetch(Notebook.self).first { $0.uid == id && $0.deletedAt == nil } }
        let known = Set(model.actions.fetch(Tag.self).filter { $0.deletedAt == nil }.map { $0.name.lowercased() })
        return ([notebook?.name].compactMap { $0 } + draft.tags.map { "#" + $0 + (known.contains($0.lowercased()) ? "" : " (new tag)") })
            .joined(separator: " · ")
    }
}

/// What a proposed edit would change in the note as it is now, word by word.
struct Changes: View {
    let before: String
    let after: String

    var body: some View {
        if let parts = WordDiff.parts(before, after) {
            Text(parts.reduce(AttributedString()) { text, part in
                var piece = AttributedString(part.text)
                switch part.kind {
                case .same: break
                case .added:
                    piece.backgroundColor = Theme.accent.opacity(0.22)
                    piece.underlineStyle = .single
                case .removed:
                    piece.foregroundColor = .red
                    piece.strikethroughStyle = .single
                }
                return text + piece
            })
            .textSelection(.enabled)
            .accessibilityLabel("Changes to your note")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Your note now").font(.caption.bold()).foregroundStyle(.secondary)
                NoteBody(text: before)
                Text("Proposed").font(.caption.bold()).foregroundStyle(.secondary)
                NoteBody(text: after)
            }
        }
    }
}
