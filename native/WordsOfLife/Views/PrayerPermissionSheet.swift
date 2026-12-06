import SwiftUI

struct PrayerPermissionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: PrayerItem
    var recovered: PrayerUIDraft? = nil
    @State private var value = PrayerSchema.Permission(audience: "", wording: "", on: "", expiresOn: nil)
    @State private var versions: [PrayerSharingPermission] = []
    @State private var baseUID: String?
    @State private var expiry = false
    @State private var expiryDay = ""
    @State private var reviewed = false
    @State private var resolving = false
    @State private var problem: String?
    @State private var draft = PrayerUIDraft(kind: "permission")
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var original: PrayerReviewDraftFields.Permission?
    @State private var observedHeads: [String] = []
    @State private var ready = false
    @State private var saved = false
    @State private var recoveryReady = false
    private var writing: PrayerReviewDraftFields.Permission { .init(value: value, expiry: expiry, expiryDay: expiryDay, heads: observedHeads, resolving: resolving) }
    private var dirty: Bool { ready && (recovered != nil || writing != original) }
    private var zone: String { model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier }
    var body: some View {
        PrayerEditorFrame(title: "Sharing permission", dirty: dirty, problem: problem, saveTitle: "Save reviewed permission",
                          canSave: ready && lease != nil && reviewed && (versions.count <= 1 || resolving) && !value.audience.isEmpty && !value.wording.isEmpty,
                          save: save, discard: discard, keepDraft: { keep(flush: true); return recoveryReady }) {
            Text(item.title).font(Theme.cardTitle)
            Text("Private by default. Record only permission actually given for this request. This does not share anything; every copy still needs selected words, redaction and an audience preview.")
                .font(.callout).foregroundStyle(Theme.muted)
            DisclosureGroup("Request words to review") { Text(item.details?.body ?? item.title).textSelection(.enabled) }
            TextField("Permitted audience", text: $value.audience).textFieldStyle(.roundedBorder)
            Text("Permitted wording (paste the exact approved words)").font(Theme.label)
            TextEditor(text: $value.wording).frame(minHeight: 160)
            PrayerDayPicker(title: "Permission stated on", day: $value.on, zone: zone)
            Toggle("Permission expires", isOn: $expiry)
            if expiry { PrayerDayPicker(title: "Last permitted day", day: $expiryDay, zone: zone) }
            Toggle("Permission revoked", isOn: $value.revoked)
            if versions.count > 1 {
                Text("Permission versions conflict. Copying stays unavailable until you explicitly compare and resolve them with the audience and words above.")
                ForEach(versions, id: \.uid) { row in Text(row.payloadJSON).textSelection(.enabled) }
                Toggle("Resolve these shown versions with the permission above", isOn: $resolving)
            }
            Toggle("I reviewed this request’s audience, words and dates", isOn: $reviewed)
            Button("Reload saved permission", action: load)
        }
        .onAppear(perform: prepare)
        .modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
        .onDisappear { keep(flush: true); lease = nil }
        .onChange(of: value) { reviewed = false; keep() }
        .onChange(of: expiry) { reviewed = false; keep() }
        .onChange(of: expiryDay) { reviewed = false; keep() }
        .onChange(of: resolving) { reviewed = false; keep() }
    }
    private func prepare() {
        guard !ready else { return }
        load()
        do {
            if let recovered {
                guard recovered.prayerUID == item.id else { throw StudyActions.Problem.message("This permission draft belongs to another request.") }
                draft = recovered
                let kept = try PrayerReviewDraftFields.read(PrayerReviewDraftFields.Permission.self, from: draft)
                value = kept.value; expiry = kept.expiry; expiryDay = kept.expiryDay
                observedHeads = kept.heads; baseUID = draft.baseUID; resolving = kept.resolving
            } else { draft.prayerUID = item.id }
            lease = try PrayerUIDraftLease(store: .init(folder: Store.folder), id: draft.id)
            ready = true; reviewed = false
        } catch { problem = error.localizedDescription }
    }
    private func load() {
        do {
            versions = try model.actions.prayerVersionHeads(PrayerSharingPermission.self, targetUID: item.id)
            if let row = versions.first { value = try PrayerSchema.decode(PrayerSchema.Permission.self, row.payloadJSON); baseUID = row.uid }
            else { value.on = try model.actions.prayerDay(at: model.prayerClockDate(.now)).key; baseUID = nil }
            expiry = value.expiresOn != nil; expiryDay = value.expiresOn ?? value.on; reviewed = false; problem = nil
            observedHeads = versions.map(\.uid); original = writing
        } catch { problem = error.localizedDescription; reviewed = false }
    }
    private func save() {
        do {
            var p = value; p.audience = p.audience.trimmingCharacters(in: .whitespacesAndNewlines); p.expiresOn = expiry ? expiryDay : nil
            guard !p.wording.isEmpty, p.expiresOn.map({ $0 >= p.on }) ?? true else { throw StudyActions.Problem.message("Review the approved words and an expiry on or after the statement day.") }
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
                let current = try model.actions.prayerVersionHeads(PrayerSharingPermission.self, targetUID: item.id)
                guard Set(current.map(\.uid)) == Set(observedHeads) else { throw StudyActions.Problem.message("Permission changed while you were writing. Your draft is kept; reload and review its audience, words and dates.") }
                _ = try model.actions.setPrayerSharingPermission(item.id, p, from: baseUID, resolving: resolving ? observedHeads.filter { $0 != baseUID } : [])
            }
            saved = true; try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease)
            model.changed(); dismiss()
        } catch { problem = error.localizedDescription; keep() }
    }
    private func keep(flush: Bool = false) {
        guard ready, lease != nil, !saved, (dirty || autosave.hasWriting) else { return }
        do {
            draft.fields["review"] = try PrayerSchema.json(writing); draft.baseUID = baseUID; draft.at = .now
            try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush,
                              changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced permission draft could not be saved: " + $0.localizedDescription })
            recoveryReady = true
        } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = error.localizedDescription }
    }
    private func discard() throws {
        guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }
        try autosave.finish(draft, actions: model.actions, disposition: "dismissed")
        saved = true; try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed()
    }
}
