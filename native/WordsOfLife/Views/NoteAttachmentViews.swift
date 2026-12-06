import SwiftUI

/// Available beside both Scripture and book notes, including when no new note is being written.
struct NoteAttachmentHereButton: View {
    let target: Anchor
    @State private var choosing = false
    var body: some View {
        Button { choosing = true } label: { Label("Attach a Note Here", systemImage: "paperclip") }
            .accessibilityIdentifier("noteAttachment.chooseHere")
            .sheet(isPresented: $choosing) { NoteAttachmentChooser(target: target) }
    }
}

struct NoteAttachmentChooser: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: Anchor
    @State private var query = ""

    private var candidates: [Note] {
        let words = model.lookup().words
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        return (model.attachmentLookup()?.notes.values.map { $0 } ?? []).filter { note in
            let text = [note.title, note.anchor.reference, words[note.uid]?.body ?? ""].joined(separator: "\n").lowercased()
            return terms.allSatisfy { text.contains($0) }
        }.sorted { (a: Note, b: Note) in
            let first = words[a.uid]?.written ?? a.createdAt, second = words[b.uid]?.written ?? b.createdAt
            if first != second { return first > second }
            return a.uid < b.uid
        }
    }

    var body: some View {
        let candidates = candidates
        // A sermon's own notes stay in the list, dimmed: its page shows them already (lane old-findings).
        let inSermon = SermonRecord.sermonUID(of: target.resource).map { model.actions.notesHeld(inSermon: $0) } ?? []
        let previous = model.backStack.last
        let fromPrevious = query.isEmpty ? candidates.filter { note in
            guard let previous else { return false }
            return model.noteIsAt(note, book: previous.location.book, chapter: previous.location.chapter,
                                  start: previous.selection?.start ?? 1, end: previous.selection?.end ?? Int.max)
        } : []
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Attach a Note Here").font(.headline)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(target.reference).font(.callout).foregroundStyle(.secondary)
            TextField("Find a note", text: $query).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("noteAttachment.search")
            List {
                if !fromPrevious.isEmpty {
                    Section("From \(previous?.label ?? "the previous passage")") {
                        ForEach(fromPrevious.prefix(20), id: \.uid) { row($0, inSermon: inSermon.contains($0.uid)) }
                    }
                }
                Section(query.isEmpty ? "Recent notes" : "Matching notes") {
                    ForEach(candidates.filter { n in !fromPrevious.contains { $0.uid == n.uid } }.prefix(100), id: \.uid) { row($0, inSermon: inSermon.contains($0.uid)) }
                }
                if candidates.isEmpty { Text("No notes match").foregroundStyle(.secondary) }
            }
        }
        .padding()
        .sheetSize(minWidth: 360, minHeight: 440)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("noteAttachment.chooser")
    }

    private func row(_ note: Note, inSermon: Bool) -> some View {
        Button {
            if model.attachNote(note, to: target) { dismiss() }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(note.title.isEmpty ? model.noteOrigin(note) : note.title).font(.headline)
                if !note.title.isEmpty { Text(model.noteOrigin(note)).font(.caption).foregroundStyle(.secondary) }
                Text(DrawingFormat.typedWords(of: model.lookup().words[note.uid]?.body ?? "").prefix(160)).lineLimit(2)
                if inSermon {
                    Label("Already in this sermon", systemImage: "checkmark").font(.caption)
                } else if model.attachments(of: note.uid).contains(where: { $0.anchor == target }) {  // the same words, not just the same verse
                    Label("Already attached here", systemImage: "paperclip").font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(inSermon)  // dims the row, as the plain style draws a button that's off
        .accessibilityIdentifier("noteAttachment.pick.\(note.uid)")
    }
}

/// The editor's chips remain separate from the note body and never save or replace live ink.
struct NoteAttachmentPanel: View {
    @Environment(AppModel.self) private var model
    let noteUID: String
    @State private var choosing = false
    var offersAttach = true
    var body: some View {
        let attachments = model.attachments(of: noteUID)
        VStack(alignment: .leading, spacing: 8) {
            if offersAttach || !attachments.isEmpty {
            HStack {
                Text("Also on").font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                if offersAttach {
                    Button("Attach to passage…", systemImage: "paperclip") { choosing = true }
                        .accessibilityIdentifier("noteAttachment.attachTo")
                }
            }
            }
            if !attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(attachments, id: \.uid) { row in
                            HStack(spacing: 6) {
                                Button(row.label) { model.openAttachment(row) }
                                    .accessibilityIdentifier("noteAttachment.open.\(row.uid)")
                                Button { model.changeAttachment(row) } label: { Image(systemName: "xmark.circle") }
                                    .accessibilityLabel("Remove attachment on \(row.label)")
                                    .accessibilityIdentifier("noteAttachment.remove.\(row.uid)")
                            }
                            .buttonStyle(.borderless)
                            .padding(6).background(.quaternary, in: Capsule())
                        }
                    }
                }
            }
            let removed = model.attachments(of: noteUID, removed: true)
            if !removed.isEmpty {
                DisclosureGroup("Removed attachments") {
                    ForEach(removed, id: \.uid) { row in
                        Button("Restore \(row.label)") { model.changeAttachment(row, restore: true) }
                            .accessibilityIdentifier("noteAttachment.restore.\(row.uid)")
                    }
                }.font(.caption)
            }
        }
        .sheet(isPresented: $choosing) { NoteAttachmentDestination(noteUID: noteUID) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("noteAttachment.panel")
    }
}

struct NoteAttachmentDestination: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let noteUID: String
    @State private var passage = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Attach to passage…").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Passage, e.g. Genesis 50:20", text: $passage)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("noteAttachment.passage")
                .onSubmit { attachPassage() }
            Button("Attach to passage") { attachPassage() }
                .disabled(passage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("noteAttachment.savePassage")
            if let target = model.currentAttachmentPlace {
                Button("Attach to where I’m reading: \(target.reference)") { attach(target) }
                    .accessibilityIdentifier("noteAttachment.currentPlace")
            }
            ForEach(model.besideBooks.values.sorted { $0.book.resource < $1.book.resource }, id: \.id) { session in
                if let target = model.attachmentPlace(in: session) {
                    Button("Attach to \(session.info?.title ?? target.reference)") { attach(target) }
                        .accessibilityIdentifier("noteAttachment.book.\(session.book.resource)")
                }
            }
            if let sermon = model.currentSermon {
                // Off for a sermon the note is in already: its page shows the note once (lane old-findings).
                let inSermon = model.actions.notesHeld(inSermon: sermon.uid).contains(noteUID)
                Button("Attach to sermon: \(sermon.displayTitle)") { attach(SermonRecord.anchor(sermon.uid), label: sermon.displayTitle) }
                    .disabled(inSermon)
                    .accessibilityIdentifier("noteAttachment.sermon")
                if inSermon {
                    Text("This note is already in this sermon").font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("noteAttachment.sermonRefusal")
                }
            }
            if let problem { Text(problem).foregroundStyle(.red).accessibilityIdentifier("noteAttachment.problem") }
            Text("This keeps one note. Its words and handwriting appear at every attached place.").font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .sheetSize(minWidth: 360, minHeight: 300)
    }

    private func attachPassage() {
        do {
            let ops = ClaudeOps(model: model, id: "attachment-picker", author: "", modelName: "", request: "", sources: [])
            let target = try ops.anchor(["passage": passage])
            attach(target)
        } catch { problem = error.localizedDescription }
    }
    private func attach(_ target: Anchor, label: String = "") {
        guard let note = model.attachmentLookup()?.notes[noteUID] else { problem = "Save or restore the note first"; return }
        do { _ = try model.actions.attach(note, to: target, label: label); model.changed(); dismiss() }
        catch { problem = error.localizedDescription }
    }
}

/// Used wherever the same note appears at another place; the origin remains visible.
struct NoteAttachmentMark: View {
    @Environment(AppModel.self) private var model
    let note: Note
    var resource: String = StudyBible.id
    var book: String
    var chapter: Int
    var start: Int = 1
    var end: Int = Int.max
    var body: some View {
        if model.attachments(of: note.uid).contains(where: { $0.overlaps(resource: resource, book: book, chapter: chapter, start: start, end: end) }) {
            Label("Attached here · from \(model.noteOrigin(note))", systemImage: "paperclip")
                .font(.caption2).foregroundStyle(.secondary)
                .accessibilityIdentifier("noteAttachment.mark.\(note.uid)")
        }
    }
}
