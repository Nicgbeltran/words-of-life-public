import SwiftUI

struct PrayerHandAliasSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let hand: PrayerUI.HandSnapshot
    let index: Int
    var recovered: PrayerUIDraft? = nil
    @State private var candidates: [PrayerItem] = []
    @State private var versions: [PrayerHandAlias] = []
    @State private var selected = ""
    @State private var promoting = false
    @State private var request = Prayers.Request(title: "", body: "", dailyEnabled: false)
    @State private var newUID = "request/" + UUID().uuidString.lowercased()
    @State private var reviewed = false
    @State private var resolving = false
    @State private var unlink = false
    @State private var problem: String?
    @State private var draft = PrayerUIDraft(kind: "alias")
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var observedHeads: [String] = []
    @State private var original: PrayerReviewDraftFields.Alias?
    @State private var originalRequest = Prayers.Request(title: "", body: "", dailyEnabled: false)
    @State private var ready = false
    @State private var saved = false
    @State private var recoveryReady = false
    private var writing: PrayerReviewDraftFields.Alias { .init(hand: hand, index: index, selected: selected, promoting: promoting, newUID: newUID, heads: observedHeads, resolving: resolving, unlink: unlink) }
    private var dirty: Bool { ready && (recovered != nil || writing != original || request != originalRequest) }
    private var title: String { hand.entries.indices.contains(index) ? hand.entries[index].title : "" }
    var body: some View {
        PrayerEditorFrame(title: "Review historical label", dirty: dirty, problem: problem,
                          saveTitle: promoting ? "Create request and link label" : "Link reviewed request",
                          canSave: ready && lease != nil && reviewed && (versions.count <= 1 || resolving) && (promoting ? PrayerUI.validation(request) == nil : !selected.isEmpty),
                          save: save, discard: discard, keepDraft: { keep(flush: true); return recoveryReady }) {
            Text(title).font(Theme.cardTitle).textSelection(.enabled)
            Text(hand.day + " · " + hand.source + " · " + hand.candidate).font(.caption).textSelection(.enabled)
            Text("Hand ID: " + hand.id + " · entry " + String(index + 1)).font(.caption).textSelection(.enabled)
            Text("The original label and source stay unchanged. Linking or promoting records no prayer, and does not give a new request a historical creation day.")
            Toggle("Promote this label to a new request", isOn: $promoting)
            if promoting {
                TextField("New request title", text: $request.title)
                TextEditor(text: $request.body).frame(minHeight: 150)
                Picker("Subject", selection: $request.subjectKind) { Text("Someone").tag("person"); Text("Myself").tag("self"); Text("A topic").tag("topic") }
                if request.subjectKind == "person" { PrayerPersonField(name: $request.personName, uid: $request.personUID, people: model.pulse.prayerPresentation.snapshot?.people ?? []) }
                Toggle("Include new request in daily rotation", isOn: $request.dailyEnabled)
            } else {
                Picker("Link to request", selection: $selected) {
                    Text("Choose explicitly").tag("")
                    ForEach(candidates) { Text($0.title + ($0.isRemoved ? " · in Trash" : "") + " · " + $0.id).tag($0.id) }
                }
                if let item = candidates.first(where: { $0.id == selected }) { Text(item.details?.body ?? item.title).textSelection(.enabled) }
            }
            if !versions.isEmpty { Toggle("Remove this link (recoverable)", isOn: $unlink) }
            if versions.count > 1 { Toggle("Resolve the shown links with my reviewed choice", isOn: $resolving) }
            ForEach(versions, id: \.uid) { Text($0.payloadJSON).font(.caption).textSelection(.enabled) }
            Toggle("I checked the exact original label and this request", isOn: $reviewed)
            Button("Reload current links", action: load)
        }.onAppear(perform: prepare)
            .modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
            .onDisappear { keep(flush: true); lease = nil }
            .onChange(of: selected) { reviewed = false; keep() }.onChange(of: promoting) { reviewed = false; keep() }.onChange(of: request) { reviewed = false; keep() }.onChange(of: resolving) { reviewed = false; keep() }.onChange(of: unlink) { reviewed = false; keep() }
    }
    private func prepare() {
        guard !ready else { return }
        load()
        do {
            if let recovered {
                draft = recovered
                let kept = try PrayerReviewDraftFields.read(PrayerReviewDraftFields.Alias.self, from: draft)
                guard kept.hand == hand, kept.index == index else { throw StudyActions.Problem.message("This label's original hand does not match the recovery draft.") }
                selected = kept.selected; promoting = kept.promoting; request = draft.request; newUID = kept.newUID
                observedHeads = kept.heads; resolving = kept.resolving; unlink = kept.unlink
            }
            lease = try PrayerUIDraftLease(store: .init(folder: Store.folder), id: draft.id)
            ready = true; reviewed = false
        } catch { problem = error.localizedDescription }
    }
    private func load() {
        do {
            _ = try PrayerUI.load(model.actions); candidates = model.actions.prayers(includeRemoved: true)
            versions = try model.actions.prayerVersionHeads(PrayerHandAlias.self, targetUID: hand.id + "/" + String(index))
            if let row = versions.first { selected = try PrayerSchema.decode(PrayerSchema.Alias.self, row.payloadJSON).prayerUID }
            if request.title.isEmpty { request.title = title }
            observedHeads = versions.map(\.uid); original = writing; originalRequest = request
            reviewed = false; problem = nil
        } catch { problem = error.localizedDescription; reviewed = false }
    }
    private func save() {
        do {
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
                let current = try model.actions.prayerVersionHeads(PrayerHandAlias.self, targetUID: hand.id + "/" + String(index))
                guard Set(current.map(\.uid)) == Set(observedHeads) else { throw StudyActions.Problem.message("This label's link changed. Your draft is kept; reload and review the current links.") }
                if promoting { try PrayerReviewWorkflows.promote(model.actions, handUID: hand.id, index: index, title: title, request: request, newUID: newUID, from: observedHeads.first, resolving: resolving ? Array(observedHeads.dropFirst()) : []) }
                else { _ = try model.actions.linkHistoricalPrayerEntry(.init(handUID: hand.id, index: index, originalTitle: title, prayerUID: selected, removed: unlink), from: observedHeads.first, resolving: resolving ? Array(observedHeads.dropFirst()) : []) }
            }
            saved = true; try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease)
            model.changed(); dismiss()
        } catch { problem = error.localizedDescription; keep() }
    }
    private func keep(flush: Bool = false) {
        guard ready, lease != nil, !saved, (dirty || autosave.hasWriting) else { return }
        do {
            draft.fields["review"] = try PrayerSchema.json(writing); draft.request = request; draft.at = .now
            try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush,
                              changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced historical-label draft could not be saved: " + $0.localizedDescription })
            recoveryReady = true
        } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = error.localizedDescription }
    }
    private func discard() throws {
        guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }
        try autosave.finish(draft, actions: model.actions, disposition: "dismissed")
        saved = true; try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed()
    }
}
