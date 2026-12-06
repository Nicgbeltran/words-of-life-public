import SwiftUI

struct PrayerPasteSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var recovered: PrayerUIDraft? = nil
    @State private var text = ""
    @State private var rows: [PrayerUI.PasteRow] = []
    @State private var problem: String?
    @State private var draft = PrayerUIDraft(kind: "paste")
    @State private var ready = false
    @State private var applied = false
    @State private var recoveryReady = false
    @State private var reconciled = false
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    var body: some View {
        PrayerEditorFrame(title: "Review pasted requests", dirty: !text.isEmpty || !rows.isEmpty, problem: problem, saveTitle: "Save reviewed rows", canSave: reconciled && lease != nil && !rows.isEmpty && rows.filter({ !$0.saved }).allSatisfy(valid), save: save, discard: { guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }; try autosave.finish(draft, actions: model.actions, disposition: "dismissed"); try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed() }, keepDraft: { keep(flush: true); return recoveryReady }, continuation: $draft) {
            Text("One request per line. Optional “title :: request words” separates title and words. Choose each subject explicitly; names are never guessed.").font(.callout).foregroundStyle(Theme.muted)
            if rows.isEmpty {
                TextEditor(text: $text).frame(minHeight: 180)
                Button("Preview editable rows") { rows = PrayerUI.paste(text); keep() }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ForEach($rows) { $row in
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Title", text: $row.title).textFieldStyle(.roundedBorder)
                    TextEditor(text: $row.body).frame(minHeight: 90)
                    Picker("Subject (required)", selection: $row.subjectKind) {
                        Text("Choose who this is for").tag(""); Text("Someone").tag("person"); Text("Myself").tag("self"); Text("A topic").tag("topic")
                    }
                    if row.subjectKind == "person" { PrayerPersonField(name: $row.name, uid: $row.personUID, people: model.pulse.prayerPresentation.snapshot?.people ?? []) }
                    Text(row.saved ? "Saved for rotation; today stays the same." : "Not saved").font(.caption)
                }.disabled(row.saved || !reconciled).studyCard(.prayer)
            }
            Text("All remaining reviewed rows and the draft decision save together. If any row fails, this attempt rolls back; previously saved rows stay saved.").font(.caption)
        }
        .onAppear {
            guard !ready else { if lease == nil { acquireLease() }; return }
            if let recovered { draft = recovered; text = recovered.fields["paste"] ?? ""; if let data = recovered.fields["rows"]?.data(using: .utf8) { rows = (try? JSONDecoder().decode([PrayerUI.PasteRow].self, from: data)) ?? [] } }
            acquireLease(); ready = true
            do {
                for index in rows.indices where !rows[index].saved {
                    rows[index].saved = try model.actions.prayerWU2PasteAlreadySaved(rows[index])
                }
                reconciled = true; keep()
            } catch { problem = error.localizedDescription }
        }
        .modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
        .onDisappear { keep(flush: true); lease = nil }
        .onChange(of: text) { keep() }.onChange(of: rows) { keep() }
    }
    private func request(_ row: PrayerUI.PasteRow) -> Prayers.Request { var value = Prayers.Request(title: row.title, body: row.body); value.subjectKind = row.subjectKind; value.personName = row.name; value.personUID = row.personUID; return value }
    private func valid(_ row: PrayerUI.PasteRow) -> Bool { Prayers.subjects.contains(row.subjectKind) && PrayerUI.validation(request(row)) == nil }
    private func acquireLease() {
        do { lease = try PrayerUIDraftLease(store: PrayerUIDraftStore(folder: Store.folder), id: draft.id) }
        catch { problem = error.localizedDescription }
    }
    private func keep(flush: Bool = false) {
        guard lease != nil else { recoveryReady = false; return }
        guard ready, !applied else { return }; draft.fields["paste"] = text; draft.fields["rows"] = String(decoding: (try? JSONEncoder().encode(rows)) ?? Data(), as: UTF8.self); draft.at = .now
        do { try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush, changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription }); recoveryReady = true } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = error.localizedDescription }
    }
    private func save() {
        do {
        try autosave.finish(draft, actions: model.actions, disposition: "applied") {
            try PrayerReviewWorkflows.savePaste(model.actions, rows: rows)
        }
        applied = true
        for index in rows.indices { rows[index].saved = true }
        model.changed()
        try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); dismiss()
        } catch {
            // Saved flags change only after the whole batch commits. A colliding request ID
            // does not mean that this row's revised words were saved.
            problem = error.localizedDescription; keep()
        }
    }
}
