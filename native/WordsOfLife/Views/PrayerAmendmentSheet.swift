import SwiftUI

/// Corrections append WS’s immutable amendment; originals and recovery writing are retained.
struct PrayerAmendmentSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: PrayerItem
    let entry: PrayerUI.TimelineEntry
    var recovered: PrayerUIDraft? = nil
    @State private var draft = PrayerUIDraft(kind: "amendment")
    @State private var words = ""
    @State private var day = ""
    @State private var reason = ""
    @State private var remove = false
    @State private var ready = false
    @State private var recoveryReady = false
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var problem: String?
    @State private var baseUID: String?
    @State private var saved = false
    @State private var baselineReady = false
    @State private var compared: [PrayerWU2.Version<PrayerSchema.Development>] = []
    @State private var resolving = false
    var body: some View {
        PrayerEditorFrame(title: "Review development correction", dirty: ready && (words != entry.text || day != entry.day || remove != entry.removed || !reason.isEmpty || recovered != nil || resolving), problem: problem,
                          saveTitle: "Save immutable amendment", canSave: baselineReady && (compared.count <= 1 || resolving) && !saved && lease != nil && (remove || !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty), save: save, discard: { guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }; try autosave.finish(draft, actions: model.actions, disposition: "dismissed"); try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed() }, keepDraft: { keep(flush: true); return recoveryReady }, continuation: $draft) {
            Text(PrayerUI.heading(item)).font(Theme.label)
            Text("Reviewed development · " + entry.day).font(Theme.zoneTitle)
            Text(entry.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Text("Development ID: " + entry.id).font(.caption).textSelection(.enabled)
            ForEach(compared) { head in
                DisclosureGroup(head.value.on + " · saved correction" + (head.value.removed ? " · removed" : "")) {
                    Text(head.value.text).textSelection(.enabled)
                    Button("Use this correction as my draft") { baseUID = head.id; day = head.value.on; words = head.value.text; remove = head.value.removed; keep() }
                }
            }
            if compared.count > 1 { Toggle("Resolve exactly these compared corrections", isOn: $resolving) }
            Toggle("Remove from the current timeline (recoverable)", isOn: $remove)
            if !remove {
                PrayerDayPicker(title: "Corrected development day", day: $day, zone: model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier)
                TextEditor(text: $words).frame(minHeight: 180)
                PrayerDictationControl(words: $words)
            }
            TextField("Optional reason for the correction", text: $reason).textFieldStyle(.roundedBorder)
            Text("Saving keeps the original development and appends this correction. Removing it is recoverable and records no prayer.").font(.callout).foregroundStyle(Theme.muted)
        }.onAppear {
            guard !ready else { if lease == nil { acquireLease() }; return }; words = entry.text; day = entry.day; remove = entry.removed; draft.prayerUID = item.id
            if let recovered { draft = recovered; words = draft.fields["words"] ?? words; day = draft.fields["day"] ?? day; reason = draft.fields["reason"] ?? ""; remove = draft.fields["remove"] == "true" }
            do {
                compared = try model.actions.prayerWU2Heads(PrayerUpdateAmendment.self, PrayerSchema.Development.self, target: entry.id)
                if let recovered {
                    guard recovered.fields["baselineReady"] == "true" else { throw StudyActions.Problem.message("This older draft needs a fresh development review before saving. Its words are kept.") }
                    baseUID = recovered.fields["baseUID"]
                    if let savedComparison = recovered.fields["compared"] {
                        compared = try PrayerSchema.decode([PrayerWU2.Version<PrayerSchema.Development>].self, savedComparison)
                    } else {
                        // Older recovery retained its exact sole base, before comparisons
                        // carried complete payloads. Never adopt a later head as that base.
                        guard compared.count <= 1, compared.first?.id == baseUID else { throw StudyActions.Problem.message("The development changed since this older draft. Keep its words and compare the latest correction before saving.") }
                    }
                    resolving = recovered.fields["resolving"] == "true"
                } else { baseUID = compared.first?.id }
                baselineReady = true
            } catch { problem = error.localizedDescription }
            acquireLease(); ready = true
        }.modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
        .onDisappear { keep(flush: true); lease = nil }.onChange(of: resolving) { keep() }.onChange(of: words) { keep() }.onChange(of: day) { keep() }.onChange(of: reason) { keep() }.onChange(of: remove) { keep() }
    }
    private func save() {
        do {
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
                try model.actions.prayerWU2Check(PrayerUpdateAmendment.self, target: entry.id, observed: compared.map(\.id))
                _ = try model.actions.amendPrayerUpdate(entry.id, .init(on: day, text: words, removed: remove), from: baseUID, resolving: resolving ? compared.map(\.id) : [])
                if !reason.isEmpty { model.actions.log("prayer-update-amended", item.id, reason) }
            }
            saved = true; model.changed(); try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); dismiss()
        } catch { problem = error.localizedDescription; keep() }
    }
    private func acquireLease() {
        do { lease = try PrayerUIDraftLease(store: PrayerUIDraftStore(folder: Store.folder), id: draft.id) }
        catch { problem = error.localizedDescription }
    }
    private func keep(flush: Bool = false) {
        guard lease != nil else { recoveryReady = false; return }
        guard ready, !saved else { return }; draft.fields["words"] = words; draft.fields["day"] = day; draft.fields["reason"] = reason; draft.fields["remove"] = String(remove)
        draft.fields["compared"] = try? PrayerSchema.json(compared); draft.fields["resolving"] = String(resolving)
        draft.fields["baseUID"] = baseUID; draft.fields["baselineReady"] = String(baselineReady)
        draft.fields["entry"] = String(decoding: (try? JSONEncoder().encode(entry)) ?? Data(), as: UTF8.self); draft.at = .now
        do { try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush, changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription }); recoveryReady = true } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = error.localizedDescription }
    }
}
