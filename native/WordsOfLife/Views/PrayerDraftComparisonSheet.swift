import SwiftUI

struct PrayerDraftComparisonSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let local: PrayerUIDraft
    let versions: [PrayerSyncedDrafts.Version]
    @State private var chosen: PrayerUIDraft?
    @State private var confirmed = false
    @State private var preserveLocal = false
    @State private var problem: String?
    @State private var resumed: PrayerUIDraft?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Compare all writing, including a version already applied or dismissed elsewhere. Choosing words creates a new pending draft version. It never applies a request, answer or prayer record.")
                    writing(local, label: "Recovery / chosen draft on this device")
                    ForEach(versions) { row in writing(row.draft, label: row.at.formatted() + " · " + row.payload.disposition + " · " + row.id) }
                    if let chosen {
                        Text("Chosen words").font(Theme.label)
                        Text(display(chosen)).textSelection(.enabled)
                        Toggle("I compared these versions and want to continue this writing", isOn: $confirmed)
                        Toggle("Keep different local recovery as an independent copy before continuing", isOn: $preserveLocal)
                        Button("Keep chosen words as pending and resume") {
                            do {
                                let store = PrayerUIDraftStore(folder: Store.folder)
                                let lease = try PrayerUIDraftLease(store: store, id: chosen.id)
                                let result = try withExtendedLifetime(lease) {
                                    if let recovery = try store.read().drafts.first(where: { $0.id == chosen.id }),
                                       !PrayerSyncedDrafts.sameRecoveryWriting(recovery, chosen) {
                                        guard preserveLocal else { throw StudyActions.Problem.message("This device has different recovery writing. Choose to keep an independent copy before continuing.") }
                                        var copy = recovery; copy.makeIndependentCopy(); try store.save(copy)
                                    }
                                    let result = versions.isEmpty ? chosen : try PrayerSyncedDrafts.resolve(chosen, compared: versions, actions: model.actions)
                                    try store.save(result)
                                    return result
                                }
                                model.changed(); resumed = result
                            } catch { problem = error.localizedDescription; confirmed = false }
                        }.disabled(!confirmed)
                        Button("Start an independent copy of chosen writing") {
                            do {
                                var copy = chosen; copy.makeIndependentCopy()
                                try PrayerUIDraftStore(folder: Store.folder).save(copy)
                                resumed = copy
                            } catch { problem = error.localizedDescription }
                        }
                    }
                    if let problem { Text(problem) }
                    Text("Other versions remain in immutable history. A later arrival requires a fresh comparison.").font(.caption)
                }.padding(20)
            }.navigationTitle("Compare unfinished writing")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 440, minHeight: 550)
            .sheet(item: $resumed) { PrayerRecoveredDraftSheet(draft: $0) }
    }
    private func display(_ draft: PrayerUIDraft) -> String { draft.fields.keys.sorted().map { $0 + ": " + (draft.fields[$0] ?? "") }.joined(separator: "\n\n") }
    private func writing(_ draft: PrayerUIDraft, label: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(Theme.label).textSelection(.enabled)
            Text(display(draft)).textSelection(.enabled)
            Text("Original target: " + (draft.prayerUID ?? "New writing") + " · observed base: " + (draft.baseUID ?? "None")).font(.caption).textSelection(.enabled)
            Button("Continue with these words") { chosen = draft; confirmed = false }
            Button("Copy recovery words") { _ = CopiedText(plain: display(draft)).write() }
        }.studyCard(.prayer)
    }
}

/// Review writing has no implicit application route. Imported/plain drafts remain reviews.
struct PrayerReviewDraftEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var recovered: PrayerUIDraft? = nil
    @State private var draft = PrayerUIDraft(kind: "review", fields: ["plainWriting": "true"])
    @State private var words = ""
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var problem: String?
    @State private var ready = false
    @State private var kept = false
    var body: some View {
        PrayerEditorFrame(title: "Unapplied review writing", dirty: !words.isEmpty, problem: problem,
                          saveTitle: "Keep review draft", canSave: lease != nil,
                          save: { keep(flush: true); if kept { dismiss() } }, discard: discard, keepDraft: { keep(flush: true); return kept }) {
            Text("These words remain an encrypted draft. Review and use them deliberately in the appropriate editor; keeping a draft records no prayer or answer.")
            TextEditor(text: $words).frame(minHeight: 240)
            if let uid = draft.prayerUID { Text("Original source ID: " + uid).font(.caption).textSelection(.enabled) }
            Button("Copy recovery words") { _ = CopiedText(plain: words).write() }
        }.onAppear {
            guard !ready else { return }
            if let recovered { draft = recovered; words = draft.fields["words"] ?? draft.fields["body"] ?? "" }
            do { lease = try PrayerUIDraftLease(store: .init(folder: Store.folder), id: draft.id) } catch { problem = error.localizedDescription }
            ready = true
        }.onChange(of: words) { keep() }.modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
        .onDisappear { keep(flush: true); lease = nil }
    }
    private func keep(flush: Bool = false) {
        guard ready, lease != nil else { return }
        draft.fields["words"] = words; draft.at = .now
        do { try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush, changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription }); kept = true }
        catch { kept = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = (kept ? "Local recovery is retained; the synced draft could not be saved: " : "The recovery draft could not be kept: ") + error.localizedDescription }
    }
    private func discard() throws {
        do { try autosave.finish(draft, actions: model.actions, disposition: "dismissed"); try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed() }
        catch { problem = error.localizedDescription; throw error }
    }
}
