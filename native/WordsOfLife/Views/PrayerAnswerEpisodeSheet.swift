import SwiftUI

/// An earlier episode can be corrected without reopening or replacing a later answer.
struct PrayerAnswerEpisodeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: PrayerItem
    let episodeUID: String
    var recovered: PrayerUIDraft? = nil
    @State private var heads: [PrayerWU2.Version<PrayerSchema.Answer>] = []
    @State private var selected = ""
    @State private var words = ""
    @State private var day = ""
    @State private var exact = false
    @State private var resolve = false
    @State private var ready = false
    @State private var saved = false
    @State private var problem: String?
    @State private var draft = PrayerUIDraft(kind: "episode-answer")
    @State private var autosave = PrayerDraftAutosave()
    @State private var lease: PrayerUIDraftLease?
    @State private var recoveryReady = false
    private var zone: String { model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier }
    var body: some View {
        PrayerEditorFrame(title: "Edit this answer episode", dirty: ready, problem: problem, saveTitle: "Save answer revision",
                          canSave: ready && lease != nil && !selected.isEmpty && (heads.count == 1 || resolve) && words.count <= Questions.answerLimit && (!exact || PrayerUI.date(day, zone: zone) != nil),
                          save: save, discard: { guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }; try autosave.finish(draft, actions: model.actions, disposition: "dismissed"); try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed() },
                          keepDraft: { keep(flush: true); return recoveryReady }, continuation: $draft) {
            Text(PrayerUI.heading(item)).font(Theme.label)
            Text("Episode ID: " + episodeUID).font(.caption).textSelection(.enabled)
            ForEach(heads) { head in
                DisclosureGroup((head.value.on ?? "Unknown day") + (head.id == selected ? " · chosen version" : " · saved version")) {
                    Text(head.value.text).textSelection(.enabled)
                    Button("Use this version as my draft") { choose(head); keep() }
                }
            }
            if heads.count > 1 { Toggle("Resolve exactly these compared versions with my writing", isOn: $resolve) }
            Toggle("Unknown answer day", isOn: Binding(get: { !exact }, set: { exact = !$0 }))
            if exact { PrayerDayPicker(title: "Answer day", day: $day, zone: zone) }
            TextEditor(text: $words).frame(minHeight: 220).accessibilityIdentifier("prayer-episode-words")
            Text("Earlier words and dates remain in history. This does not reopen the request or record prayer.").font(.caption)
        }.onAppear(perform: prepare).modifier(PrayerDraftLifecycle(flush: { keep(flush: true) })).onDisappear { keep(flush: true); lease = nil }
            .onChange(of: words) { keep() }.onChange(of: day) { keep() }.onChange(of: exact) { keep() }.onChange(of: resolve) { keep() }
    }
    private func choose(_ head: PrayerWU2.Version<PrayerSchema.Answer>) {
        selected = head.id; words = head.value.text; exact = head.value.on != nil
        day = head.value.on ?? (PrayerDealer.day(for: model.prayerClockDate(.now), timeZoneID: zone)?.key ?? "")
    }
    private func prepare() {
        guard !ready else { return }
        do {
            heads = try model.actions.prayerWU2AnswerHeads(episodeUID)
            if let first = heads.first { choose(first) }
            draft.prayerUID = item.id; draft.fields["episodeUID"] = episodeUID
            if let recovered {
                draft = recovered; selected = draft.fields["selected"] ?? ""; words = draft.fields["words"] ?? ""
                day = draft.fields["day"] ?? day; exact = draft.fields["exact"] == "true"; resolve = draft.fields["resolve"] == "true"
                // A recovered form retains its observed graph rather than blessing newer heads.
                heads = try PrayerSchema.decode([PrayerWU2AnswerDraftHead].self, draft.fields["heads"] ?? "[]").map { .init(id: $0.id, value: $0.value) }
            }
            lease = try PrayerUIDraftLease(store: PrayerUIDraftStore(folder: Store.folder), id: draft.id); ready = true
        } catch { problem = error.localizedDescription }
    }
    private func keep(flush: Bool = false) {
        guard ready, lease != nil, !saved else { return }
        draft.fields["selected"] = selected; draft.fields["words"] = words; draft.fields["day"] = day; draft.fields["exact"] = String(exact); draft.fields["resolve"] = String(resolve)
        draft.fields["heads"] = try? PrayerSchema.json(heads.map { PrayerWU2AnswerDraftHead(id: $0.id, value: $0.value) }); draft.at = .now
        do { try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush, changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription }); recoveryReady = true } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = error.localizedDescription }
    }
    private func save() {
        do {
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
                guard let current = model.actions.prayer(item.id), !current.isRemoved,
                      Set(try model.actions.prayerWU2AnswerHeads(episodeUID).map(\.id)) == Set(heads.map(\.id)),
                      let base = heads.first(where: { $0.id == selected }) else { throw StudyActions.Problem.message("This answer changed. Your draft is kept; compare the latest versions before saving.") }
                _ = try model.actions.editPrayerAnswer(episodeUID: episodeUID, on: exact ? day : nil, text: words, noteUID: base.value.noteUID,
                                                       from: selected, resolving: resolve ? heads.map(\.id) : [])
            }
            saved = true; model.changed(); try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); dismiss()
        } catch { problem = error.localizedDescription; keep() }
    }
}
private struct PrayerWU2AnswerDraftHead: Codable { var id: String; var value: PrayerSchema.Answer }
