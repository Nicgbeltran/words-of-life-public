import SwiftUI

struct PrayerDispositionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: PrayerItem
    var resting: Bool
    var recovered: PrayerUIDraft? = nil
    @State private var draft = PrayerUIDraft(kind: "ending")
    @State private var autosave = PrayerDraftAutosave()
    @State private var lease: PrayerUIDraftLease?
    @State private var recoveryReady = false
    @State private var saved = false
    @State private var day = ""
    @State private var disposition = "situation-changed"
    @State private var explanation = ""
    @State private var observed: [String] = []
    @State private var flagStamp: Date?
    @State private var ready = false
    @State private var problem: String?
    private var zone: String { model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier }
    var body: some View {
        PrayerEditorFrame(title: resting ? "Rest until a date" : "End this request", dirty: ready && (!explanation.isEmpty || recovered != nil || autosave.hasWriting), problem: problem,
                          saveTitle: resting ? "Rest until this day" : "Save ending", canSave: ready && lease != nil && !saved && PrayerUI.date(day, zone: zone) != nil && explanation.count <= Prayers.bodyLimit,
                          save: save, discard: { guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }; try autosave.finish(draft, actions: model.actions, disposition: "dismissed"); try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed() }, keepDraft: { keep(flush: true); return recoveryReady }, continuation: $draft) {
            Text(PrayerUI.heading(item)).font(Theme.label)
            if resting {
                Text("Pause future rotation until the chosen prayer day. Then this request becomes eligible for selection again; no prayer is inferred and today's saved selection stays unchanged.").font(.callout)
            } else {
                Picker("Ending", selection: $disposition) { Text("Situation changed").tag("situation-changed"); Text("No longer current").tag("no-longer-current") }
                Text("This ending stays off the answered wall. Earlier answer episodes and the request's history remain intact. Reopen is always available.").font(.callout)
                Text("Optional explanation").font(Theme.label)
                TextEditor(text: $explanation).frame(minHeight: 180).accessibilityIdentifier("prayer-ending-words")
            }
            PrayerDayPicker(title: resting ? "Resume on" : "Ending day", day: $day, zone: zone)
        }.onAppear {
            guard !ready else { return }
            do {
                day = try model.actions.prayerDay(at: model.prayerClockDate(.now)).key
                if resting { day = PrayerUI.nextDay(day, offset: 7, zone: zone) ?? day }
                observed = try model.actions.prayerVersionHeads(PrayerStateChange.self, targetUID: item.id).map(\.uid)
                guard observed.count <= 1 else { throw StudyActions.Problem.message("Compare conflicting state changes before choosing an ending or rest") }
                flagStamp = model.actions.prayer(item.id)?.flag?.updatedAt
                draft.prayerUID = item.id; draft.fields["resting"] = String(resting)
                if let recovered {
                    draft = recovered; day = draft.fields["day"] ?? day; disposition = draft.fields["disposition"] ?? disposition; explanation = draft.fields["words"] ?? ""
                    observed = try PrayerSchema.decode([String].self, draft.fields["observed"] ?? "[]")
                    flagStamp = draft.fields["flagStamp"].flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
                }
                lease = try PrayerUIDraftLease(store: PrayerUIDraftStore(folder: Store.folder), id: draft.id); ready = true
            } catch { problem = error.localizedDescription }
        }.modifier(PrayerDraftLifecycle(flush: { keep(flush: true) })).onDisappear { keep(flush: true); lease = nil }.onChange(of: explanation) { keep() }.onChange(of: day) { keep() }.onChange(of: disposition) { keep() }
    }
    private func keep(flush: Bool = false) {
        guard ready, lease != nil, !saved else { return }
        draft.fields["day"] = day; draft.fields["disposition"] = disposition; draft.fields["words"] = explanation
        draft.fields["observed"] = try? PrayerSchema.json(observed); draft.fields["flagStamp"] = flagStamp.map { String($0.timeIntervalSince1970) }; draft.at = .now
        do { try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush, changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription }); recoveryReady = true } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = error.localizedDescription }
    }
    private func save() {
        do {
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
                try model.actions.prayerWU2Check(PrayerStateChange.self, target: item.id, observed: observed)
                guard let current = model.actions.prayer(item.id), !current.isRemoved, current.flag?.updatedAt == flagStamp else { throw StudyActions.Problem.message("This request changed. Review its current state before saving.") }
                if resting {
                    guard day > (try model.actions.prayerDay(at: model.prayerClockDate(.now))).key else { throw StudyActions.Problem.message("Choose a future day for rest; Resume now is available in detail") }
                    try model.actions.restPrayer(current, until: day)
                } else { try model.actions.endPrayer(current, disposition: disposition, on: day, explanation: explanation) }
            }
            saved = true; model.changed(); try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); dismiss()
        } catch { problem = error.localizedDescription; keep() }
    }
}
