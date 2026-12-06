import SwiftUI

struct PrayerWritingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var item: PrayerItem
    var answering: Bool
    var recovered: PrayerUIDraft? = nil
    @State private var words = ""
    @State private var day = ""
    @State private var exactDay = true
    @State private var originalWords = ""
    @State private var originalDay: String?
    @State private var originalAnswered = false
    @State private var answerVersion: PrayerUI.AnswerVersion?
    @State private var draft = PrayerUIDraft(kind: "update")
    @State private var problem: String?
    @State private var ready = false
    @State private var recoveryReady = false
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var saved = false
    private var zone: String { model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier }
    private var dirty: Bool { words != originalWords || (answering && (exactDay ? day : nil) != originalDay) || recovered != nil }
    private var revisingAnswer: Bool { answering && originalAnswered }
    private var valid: Bool {
        words.count <= (answering ? Questions.answerLimit : Prayers.bodyLimit)
        && (answering || !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        && ((answering && !exactDay) || PrayerUI.date(day, zone: zone) != nil)
    }
    var body: some View {
        PrayerEditorFrame(title: answering ? (item.isAnswered ? "Edit answer and day" : "Answered") : "Add development",
                          dirty: dirty, problem: problem, saveTitle: answering ? "Save answer" : "Save development",
                          canSave: valid && !saved && lease != nil && (!revisingAnswer || answerVersion != nil), save: save, discard: discard, keepDraft: { keep(flush: true); return recoveryReady }, continuation: $draft) {
            Text(PrayerUI.heading(item)).font(Theme.display(23)).fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("Request words") { Text(item.details?.body ?? item.title).textSelection(.enabled) }
            if answering { Toggle("Unknown answer day", isOn: Binding(get: { !exactDay }, set: { exactDay = !$0 })) }
            if !answering || exactDay { PrayerDayPicker(title: answering ? "Answer day" : "Development day", day: $day, zone: zone) }
            Text(answering ? "The answer’s story" : "What changed (required)").font(Theme.label)
            TextEditor(text: $words).font(.study(16)).frame(minHeight: 220).accessibilityIdentifier("prayer-writing")
            PrayerDictationControl(words: $words)
            Text("\(words.count)/\(answering ? Questions.answerLimit : Prayers.bodyLimit) characters").font(.caption).foregroundStyle(Theme.muted)
            Text(answering ? "Saving an answer does not record prayer. Edit the story without reopening the request." : "A development is dated writing added to the timeline. Edit request changes the request itself; neither records prayer.").font(.callout).foregroundStyle(Theme.muted)
            if recovered != nil { Text("Recovered unfinished writing. Review before saving.") }
            Text("Unfinished writing is kept locally and as an encrypted draft for iCloud sync; it remains unapplied.").font(.caption).foregroundStyle(Theme.muted)
        }
        .onAppear(perform: prepare)
        .modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
        .onDisappear { keep(flush: true); lease = nil }
        .onChange(of: words) { keep() }
        .onChange(of: day) { keep() }
        .onChange(of: exactDay) { keep() }
    }
    private func prepare() {
        guard !ready else { if lease == nil { acquireLease() }; return }
        day = PrayerDealer.day(for: model.prayerClockDate(.now), timeZoneID: zone)?.key ?? ""
        originalWords = answering ? item.answer : ""; words = originalWords
        originalDay = item.prayerAnsweredOn; originalAnswered = item.isAnswered
        if answering && item.isAnswered { exactDay = originalDay != nil; day = originalDay ?? day }
        draft.kind = answering ? "answer" : "update"; draft.prayerUID = item.id
        if let recovered {
            draft = recovered; words = recovered.fields["words"] ?? ""; day = recovered.fields["day"] ?? day
            exactDay = recovered.fields["exact"] != "false"
            originalWords = recovered.fields["originalWords"] ?? originalWords
            originalDay = recovered.fields["originalDay"]
            originalAnswered = recovered.fields["originalAnswered"] == "true"
        }
        if answering {
            do {
                if let recovered, let raw = recovered.fields["answerVersion"] {
                    answerVersion = try JSONDecoder().decode(PrayerUI.AnswerVersion.self, from: Data(raw.utf8))
                } else {
                    answerVersion = try model.actions.prayerUIAnswerVersion(item.id)
                }
            } catch { problem = error.localizedDescription }
        }
        acquireLease(); ready = true
    }
    private func acquireLease() {
        do { lease = try PrayerUIDraftLease(store: PrayerUIDraftStore(folder: Store.folder), id: draft.id) }
        catch { problem = error.localizedDescription }
    }
    private func keep(flush: Bool = false) {
        guard lease != nil else { recoveryReady = false; return }
        guard ready, !saved, (dirty || autosave.hasWriting) else { return }
        draft.fields["words"] = words; draft.fields["day"] = day; draft.fields["exact"] = String(exactDay)
        draft.fields["originalWords"] = originalWords; draft.fields["originalDay"] = originalDay
        draft.fields["originalAnswered"] = String(originalAnswered)
        if let answerVersion, let bytes = try? JSONEncoder().encode(answerVersion) { draft.fields["answerVersion"] = String(decoding: bytes, as: UTF8.self) }
        draft.baseUID = answerVersion?.baseUID
        draft.at = .now
        do { try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush, changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription }); recoveryReady = true } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = "Couldn’t keep the recovery draft: " + error.localizedDescription }
    }
    private func discard() throws { guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }; try autosave.finish(draft, actions: model.actions, disposition: "dismissed"); try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed() }
    private func save() {
        do {
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
            guard let current = model.actions.prayer(item.id) else { throw StudyActions.Problem.message("This request is no longer here. Your draft is kept.") }
            if answering {
                guard current.answer == originalWords, current.prayerAnsweredOn == originalDay, current.isAnswered == originalAnswered else {
                    throw StudyActions.Problem.message("The saved answer changed while you were writing. Your draft is kept; compare it in the timeline before saving.")
                }
                if revisingAnswer {
                    guard let answerVersion else { throw StudyActions.Problem.message("Read the saved answer again before correcting it. Your draft is kept.") }
                    try model.actions.editPrayerUIAnswer(item.id, from: answerVersion, on: exactDay ? day : nil, text: words)
                } else { try model.actions.answer(current, text: words, on: .some(exactDay ? day : nil), at: nil) }
            } else { try model.actions.updatePrayer(current, on: day, text: words, uid: "update/" + draft.id) }
            }
            saved = true; model.changed(); try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); dismiss()
        } catch { problem = error.localizedDescription; keep() }
    }
}
