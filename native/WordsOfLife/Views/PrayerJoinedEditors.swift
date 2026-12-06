import SwiftUI

struct PrayerPassageEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let passage: PassageRef
    var recovered: PrayerUIDraft? = nil
    @State private var request = Prayers.Request(title: "", body: "", subjectKind: "person")
    @State private var original = Prayers.Request(title: "", body: "", subjectKind: "person")
    @State private var draft = PrayerUIDraft(kind: "passage")
    @State private var ready = false
    @State private var saved = false
    @State private var recoveryReady = false
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var problem: String?
    var body: some View {
        PrayerEditorFrame(title: "Prayer from this passage", dirty: request != original || recovered != nil, problem: problem, saveTitle: "Add request", canSave: PrayerUI.validation(request) == nil && lease != nil, save: save, discard: { guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }; try autosave.finish(draft, actions: model.actions, disposition: "dismissed"); try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed() }, keepDraft: { keep(flush: true); return recoveryReady || !written }, continuation: $draft) {
            Text(passage.formatted).font(Theme.label)
            Text("Only this reference is included, never the selected Scripture words.").font(.caption).foregroundStyle(Theme.muted)
            PrayerRoleFields(request: $request)
            Text("Request title (required)").font(Theme.label)
            TextField("Request title", text: $request.title).textFieldStyle(.roundedBorder)
            Text("Request words (required)").font(Theme.label)
            TextEditor(text: $request.body).frame(minHeight: 220).accessibilityIdentifier("prayerRequestWords")
            PrayerDictationControl(words: $request.body)
            if let validation = PrayerUI.validation(request) { Text(validation).font(.caption) }
            Text("Unfinished writing is kept locally and as an encrypted draft for iCloud sync. Saving keeps the person’s name in the synced request; today’s selection stays unchanged.").font(.caption).foregroundStyle(Theme.muted)
        }
        .onAppear {
            guard !ready else { if lease == nil { acquireLease() }; return }
            if let person = model.prayerRoute?.confirmedPerson { request.personName = person.name; request.personUID = person.uid }
            original = request
            if let recovered { draft = recovered; request = recovered.request }
            acquireLease(); ready = true
        }
        .modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
        .onDisappear { keep(flush: true); lease = nil }
        .onChange(of: request) { keep() }
        .modifier(PrayerPresentationLoader())
    }
    /// Something to keep: words written or a recovered draft (an untouched sheet has nothing to keep).
    private var written: Bool { request != original || recovered != nil || autosave.hasWriting }
    private func acquireLease() {
        do { lease = try PrayerUIDraftLease(store: PrayerUIDraftStore(folder: Store.folder), id: draft.id) }
        catch { problem = error.localizedDescription }
    }
    private func keep(flush: Bool = false) {
        guard lease != nil else { recoveryReady = false; return }
        // Only once something is written, as the request editor: an untouched sheet leaves no draft.
        guard ready, !saved, written else { return }; draft.request = request
        draft.fields["passageBook"] = passage.book; draft.fields["passageChapter"] = String(passage.chapter)
        draft.fields["passageVerse"] = passage.verse.map(String.init); draft.fields["passageEndVerse"] = passage.endVerse.map(String.init)
        draft.at = .now
        do { try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush, changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription }); recoveryReady = true } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = error.localizedDescription }
    }
    private func save() {
        do {
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
                try model.actions.capturePrayer(request, passage: passage, library: model.library, uid: "request/" + draft.id)
            }
            saved = true; model.changed(); try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); dismiss()
        } catch { problem = error.localizedDescription; keep() }
    }
}

struct PrayerPersonNameConfirmation: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let route: PrayerRoute
    @State private var name = ""
    @State private var selectedUID: String?
    @State private var candidates: [PrayerItem] = []
    @State private var selected = Set<String>()
    @State private var problem: String?
    @State private var adding = false
    private var mismatch: Bool { selectedUID != nil && selectedUID != route.personUID }
    var body: some View {
        if adding {
            PrayerRequestEditor(person: .init(uid: route.personUID, name: name), onSaved: {
                model.pulse.prayerPersonNames[route.personUID] = name
                model.prayerRoute = PrayerRoute(personUID: route.personUID, personName: name, needsName: false, requestUID: route.requestUID)
                dismiss()
            })
        } else {
            PrayerEditorFrame(title: "Who are you praying for?", dirty: false, problem: problem, saveTitle: "Use name", canSave: PrayerRoute.name(name) != nil && !mismatch, save: confirm, discard: {}) {
                PrayerPersonField(name: $name, uid: $selectedUID, people: model.pulse.prayerPresentation.snapshot?.people ?? [])
                if mismatch {
                    Text("That name belongs to a different saved person ID. Choose the linked person, or enter the intended name explicitly; this link does not merge people.").font(.callout)
                    Button("Enter a name for this linked person") { selectedUID = nil; name = "" }
                }
                if !candidates.isEmpty {
                    Text("Choose requests to link. The same name can belong to different people; none are selected for you.")
                        .font(.caption).foregroundStyle(Theme.muted)
                    ForEach(candidates) { item in
                        Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { on in
                            if on { selected.insert(item.id) } else { selected.remove(item.id) }
                        })) {
                            VStack(alignment: .leading) {
                                Text(item.title)
                                Text(item.details?.body ?? "").font(.caption).lineLimit(3)
                                Text("Request ID: " + item.id).font(.caption2)
                            }
                        }.disabled(mismatch)
                    }
                }
                Text("With no saved request, Use name keeps the name only in this app session. Add a request to save it durably on your devices.").font(.callout).foregroundStyle(Theme.muted)
                Button("Add request and save this name") { adding = true }.disabled(PrayerRoute.name(name) == nil || mismatch)
            }
            .modifier(PrayerPresentationLoader())
            .onAppear { name = route.personName ?? "" }
            .task(id: name) {
                selected.removeAll()
                candidates = model.actions.unlinkedPrayerRequests(named: name)
            }
        }
    }
    private func confirm() {
        let bases = Dictionary(uniqueKeysWithValues: candidates.filter { selected.contains($0.id) }.compactMap { item in
            item.details.map { (item.id, $0) }
        })
        if model.confirmPrayerPerson(route, name: name, selectedRequests: bases) { dismiss() }
        else { problem = model.problem }
    }
}

struct PrayerForSomeoneEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: PrayerItem
    var recovered: PrayerUIDraft? = nil
    var people: [Prayers.Person] = []
    @State private var name = ""
    @State private var uid: String?
    @State private var original = ""
    @State private var originalUID: String?
    @State private var daily = false
    @State private var originalDaily = false
    @State private var base: Prayers.Details?
    @State private var baselineReady = false
    @State private var draft = PrayerUIDraft(kind: "link")
    @State private var problem: String?
    @State private var ready = false
    @State private var saved = false
    @State private var recoveryReady = false
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    var body: some View {
        PrayerEditorFrame(title: "For someone", dirty: name != original || uid != originalUID || daily != originalDaily || recovered != nil, problem: problem, saveTitle: "Save association", canSave: PrayerRoute.name(name) != nil && lease != nil && baselineReady, save: save, discard: { guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }; try autosave.finish(draft, actions: model.actions, disposition: "dismissed"); try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed() }, keepDraft: { keep(flush: true); return recoveryReady }, continuation: $draft) {
            Text(item.title).font(Theme.label).fixedSize(horizontal: false, vertical: true)
            Text("Person’s name").font(Theme.label)
            PrayerPersonField(name: $name, uid: $uid, people: people.isEmpty ? model.pulse.prayerPresentation.snapshot?.people ?? [] : people)
            Toggle("Daily rotation", isOn: $daily)
            Text("Renaming the display name keeps its identity. Change person or Unlink changes the association deliberately. The association stays when rotation is off; today’s saved hand stays as it is.").font(.caption).foregroundStyle(Theme.muted)
            if !baselineReady {
                Text("Saved association to review: " + (base?.personName ?? "Name not recorded")).font(.caption)
                Text("Person ID: " + (base?.personUID ?? "Name only")).font(.caption).textSelection(.enabled)
                Text(base?.dailyEnabled == true ? "Daily rotation on" : "Daily rotation off").font(.caption)
                Button("Review current association as the baseline") {
                    do {
                        try draft.keepAssociationBaseline(base)
                        baselineReady = true; problem = nil; keep()
                    } catch { problem = error.localizedDescription }
                }
            }
            Text("Unfinished writing is kept locally and as an encrypted draft for iCloud sync. Saving keeps the association and rotation setting in the synced request.").font(.caption).foregroundStyle(Theme.muted)
            if recovered != nil { Text("Recovered unfinished writing. Review before saving.").font(.callout) }
        }.onAppear {
            guard !ready else { if lease == nil { acquireLease() }; return }
            base = model.actions.prayerDetails(item.id)
            name = base?.personName ?? ""; uid = base?.personUID; daily = base?.dailyEnabled ?? false
            original = name; originalUID = uid; originalDaily = daily; draft.prayerUID = item.id
            do {
                if let recovered {
                    draft = recovered; name = draft.fields["personName"] ?? name; uid = draft.fields["personUID"]
                    daily = draft.fields["daily"].map { $0 == "true" } ?? daily
                    base = try draft.associationBaseline(over: base)
                } else { try draft.keepAssociationBaseline(base) }
                baselineReady = true
            } catch { problem = error.localizedDescription }
            acquireLease(); ready = true
        }
        .modifier(PrayerPresentationLoader())
        .modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
        .onDisappear { keep(flush: true); lease = nil }.onChange(of: name) { keep() }.onChange(of: uid) { keep() }.onChange(of: daily) { keep() }
    }
    private func acquireLease() {
        do { lease = try PrayerUIDraftLease(store: PrayerUIDraftStore(folder: Store.folder), id: draft.id) }
        catch { problem = error.localizedDescription }
    }
    private func keep(flush: Bool = false) {
        guard lease != nil else { recoveryReady = false; return }
        guard ready, !saved else { return }; draft.fields["personName"] = name; draft.fields["personUID"] = uid
        draft.fields["daily"] = String(daily); draft.at = .now
        do { try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush, changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription }); recoveryReady = true } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = error.localizedDescription }
    }
    private func save() {
        guard baselineReady else { return }
        if model.save(savingContext: false, {
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
            try model.actions.setPrayerAssociation(item.id, person: .init(uid: uid, name: name), dailyEnabled: daily, from: base)
            }
        }) {
            saved = true; try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); dismiss()
        } else { problem = model.problem; keep() }
    }
}
