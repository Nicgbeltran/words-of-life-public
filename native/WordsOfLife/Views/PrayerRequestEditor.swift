import SwiftUI

struct PrayerRequestEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var item: PrayerItem? = nil
    var recovered: PrayerUIDraft? = nil
    var person: Prayers.Person? = nil
    var thanksgiving: PrayerItem? = nil
    var onSaved: () -> Void = {}
    @State private var request = Prayers.Request(title: "", body: "")
    @State private var original = Prayers.Request(title: "", body: "")
    @State private var draft = PrayerUIDraft(kind: "add")
    @State private var baseUID: String?
    @State private var heads: [PrayerUI.TimelineEntry] = []
    @State private var resolving = false
    @State private var choseWords = false
    @State private var quickLine = ""
    @State private var problem: String?
    @State private var ready = false
    @State private var recoveryReady = false
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var saved = false
    @FocusState private var titleFocused: Bool
    private var zone: String { model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier }
    private var dirty: Bool { request != original || recovered != nil || !quickLine.isEmpty }
    private var editing: Bool { item != nil || recovered?.kind == "edit" }

    var body: some View {
        PrayerEditorFrame(title: editing ? "Edit request" : "Add a request", dirty: dirty,
                          problem: problem, saveTitle: editing ? "Save request" : "Add request",
                          canSave: PrayerUI.validation(request) == nil && !saved && lease != nil, save: save, discard: discard, keepDraft: { keep(flush: true); return recoveryReady }, continuation: $draft) {
            if let source = thanksgiving {
                Text("Continue in thanksgiving · " + source.title).font(Theme.label)
                Text("The answered request and all answer episodes stay intact. This separate linked card shares the normal selection limits; it does not reopen the original or record prayer.").font(.callout)
            }
            Text("A request is saved for rotation; today’s saved selection stays the same. You can pray for it now from its detail.").font(.callout).foregroundStyle(Theme.muted)
            if !editing {
                DisclosureGroup("Quick capture with preview") {
                    TextField("@Name :: title :: words (or myself / topic)", text: $quickLine).textFieldStyle(.roundedBorder)
                    if let parsed = PrayerUI.quickCapture(quickLine) {
                        Text(parsed.subjectKind == "person" ? "Someone: " + parsed.personName : parsed.subjectKind == "self" ? "Myself" : "A topic").font(Theme.label)
                        Text(parsed.title).font(Theme.cardTitle)
                        PrayerReadableWords(words: parsed.body)
                        Button("Use as editable fields") { request = parsed }.disabled(PrayerUI.validation(parsed) != nil)
                    } else if !quickLine.isEmpty { Text("Use @Name, myself or topic, followed by :: title :: words. A person’s identity is chosen separately.").font(.caption) }
                }
            }
            Picker("Who is this for?", selection: $request.subjectKind) {
                Text("Someone").tag("person"); Text("Myself").tag("self"); Text("A topic").tag("topic")
            }
            if request.subjectKind == "person" {
                Text("Person’s name").font(Theme.label)
                PrayerPersonField(name: $request.personName, uid: $request.personUID, people: model.pulse.prayerPresentation.snapshot?.people ?? [])
                Text(request.personUID == nil ? "This name is saved with the request. Choose a known person to link an identity." : "Linked to the chosen person by ID.").font(.caption).foregroundStyle(Theme.muted)
            }
            PrayerRoleFields(request: $request, includesSubject: false)
            Text("Request title (required)").font(Theme.label)
            TextField("Request title", text: $request.title).textFieldStyle(.roundedBorder)
                .focused($titleFocused).disabled(item?.kind == .typed).accessibilityIdentifier("prayer-title")
            if item?.kind == .typed { Text("The title is the typed line in its source note. Open that note to change it.").font(.caption) }
            Text("Request words (required)").font(Theme.label)
            TextEditor(text: $request.body).font(.study(16)).frame(minHeight: 180)
                .accessibilityLabel("Request words").accessibilityIdentifier("prayer-words")
            PrayerDictationControl(words: $request.body)
            Text("Title \(request.title.count)/\(Questions.labelLimit) · Words \(request.body.count)/\(Prayers.bodyLimit)")
                .font(.caption).foregroundStyle(Theme.muted)
            if let validation = PrayerUI.validation(request) { Text(validation).font(.caption).foregroundStyle(Theme.muted) }
            Picker("Category", selection: $request.category) { ForEach(Prayers.categories, id: \.self) { Text($0.capitalized).tag($0) } }
            Picker("Priority", selection: $request.priority) { ForEach(Prayers.priorities, id: \.self) { Text($0.capitalized).tag($0) } }
            Picker("Always include", selection: Binding(get: { request.prayOnKind }, set: {
                request = PrayerUI.selectingPin(request, kind: $0, today: PrayerDealer.day(for: model.prayerClockDate(.now), timeZoneID: zone)?.key ?? "")
            })) {
                Text("No fixed day").tag("none"); Text("On a weekday").tag("weekday"); Text("On a date").tag("date")
            }
            if request.prayOnKind == "weekday" {
                Picker("Always include on", selection: $request.prayOnValue) { ForEach(Prayers.weekdays, id: \.self) { Text($0.capitalized).tag($0) } }
            } else if request.prayOnKind == "date" { PrayerDayPicker(title: "Always include on", day: $request.prayOnValue, zone: zone) }
            Text("Always include on: " + (request.prayOnKind == "none" ? "No fixed day" : request.prayOnValue.capitalized)).font(.caption).accessibilityIdentifier("prayer-editor-pin")
            Text("A pin adds this request on that day. It can still rotate on other days. Pins may exceed the usual selection size.").font(.caption).foregroundStyle(Theme.muted)
            Toggle("Include in daily rotation", isOn: $request.dailyEnabled)
            if heads.count > 1 {
                Label("Concurrent request versions", systemImage: "exclamationmark.bubble").font(Theme.label)
                ForEach(heads) { head in
                    DisclosureGroup(head.day) {
                        Text(head.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Button("Use these words as my draft") { request.body = head.text; baseUID = head.id; choseWords = true }
                    }
                }
                Toggle("Resolve these shown versions with my words", isOn: $resolving)
                Text("Only the versions shown here are resolved. A new version arriving while you write is kept.").font(.caption)
            }
            if recovered != nil { Text("Recovered unfinished writing. Review before saving.").font(.callout) }
            DisclosureGroup("Review request before saving") {
                Text(request.subjectKind == "person" ? "Someone: " + request.personName : request.subjectKind == "self" ? "Myself" : "A topic").font(Theme.label)
                Text(request.title).font(Theme.cardTitle)
                PrayerReadableWords(words: request.body)
                Text(request.category.capitalized + " · " + request.priority.capitalized + " priority").font(.caption)
            }
            Text("Unfinished writing is kept locally and as an encrypted draft for iCloud sync. Resume it deliberately on another device; nothing applies automatically.").font(.caption).foregroundStyle(Theme.muted)
        }
        .onAppear(perform: prepare)
        .modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
        .onDisappear { keep(flush: true); lease = nil }
        .onChange(of: request) { keep() }
        .onChange(of: resolving) { keep() }
        .onChange(of: quickLine) { keep() }
    }
    private func prepare() {
        guard !ready else { if lease == nil { acquireLease() }; return }
        if let item {
            original = PrayerUI.request(item); request = original
            let revisions = model.actions.prayerHeads(item.id)
            baseUID = revisions.first?.uid
            heads = revisions.map { .init(id: $0.uid, kind: "Revision", day: $0.at.formatted(), text: $0.body) }
            draft.kind = "edit"; draft.prayerUID = item.id
        } else {
            request = model.prayerRoute?.prefilling(request) ?? request
            if let person { request.subjectKind = "person"; request.personUID = person.uid; request.personName = person.name }
            if let source = thanksgiving {
                request = PrayerUI.request(source)
                request.title = String(("Thanksgiving: " + source.title).prefix(Questions.labelLimit))
                request.body = source.answer; request.isMonument = false; request.dailyEnabled = true
                request.prayOnKind = "none"; request.prayOnValue = ""; request.createdOn = nil; request.dealKey = ""
                draft.fields["thanksgivingSourceUID"] = source.id
            }
            original = request
        }
        if let recovered {
            draft = recovered; request = recovered.request; baseUID = recovered.baseUID
            quickLine = recovered.fields["quickLine"] ?? ""
            choseWords = recovered.fields["choseWords"] == "true"
            if let data = recovered.fields["baseline"]?.data(using: .utf8), let baseline = try? JSONDecoder().decode(PrayerUIDraft.self, from: data) { original = baseline.request }
        }
        acquireLease(); ready = true; titleFocused = item == nil
    }
    private func acquireLease() {
        do { lease = try PrayerUIDraftLease(store: PrayerUIDraftStore(folder: Store.folder), id: draft.id) }
        catch { problem = error.localizedDescription }
    }
    private func keep(flush: Bool = false) {
        guard lease != nil else { recoveryReady = false; return }
        guard ready, !saved, (dirty || autosave.hasWriting) else { return }
        draft.request = request; draft.baseUID = baseUID; draft.at = .now
        var baseline = PrayerUIDraft(id: "baseline", kind: "baseline", at: .distantPast); baseline.request = original
        draft.fields["baseline"] = (try? PrayerSchema.json(baseline)) ?? ""
        draft.fields["quickLine"] = quickLine
        draft.fields["choseWords"] = String(choseWords)
        draft.fields["resolve"] = resolving ? heads.map(\.id).joined(separator: ",") : ""
        do { try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush, changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription }); recoveryReady = true } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = "Couldn’t keep the recovery draft: " + error.localizedDescription }
    }
    private func discard() throws { guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }; try autosave.finish(draft, actions: model.actions, disposition: "dismissed"); try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed() }
    private func save() {
        var addedNew: Prayers.JustAdded?
        do {
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
            var value = try model.actions.validatePrayerRequest(request)
            if let uid = try draft.requestEditUID(fallback: item?.id) {
                guard let current = model.actions.prayer(uid), let flag = current.flag else { throw StudyActions.Problem.message("This request is no longer editable. Your draft is kept.") }
                let base = baseUID.flatMap { id in model.actions.prayerRevisions(uid).first { $0.uid == id } }
                if baseUID != nil && base == nil { throw StudyActions.Problem.message("The draft’s original version hasn’t arrived. Retry after sync; your words are kept.") }
                let writtenBody = value.body
                value = try PrayerUI.mergeMetadata(original: original, draft: value, current: PrayerUI.request(current))
                if resolving || choseWords { value.body = writtenBody }
                try model.actions.editPrayerDetails(flag, value, from: base, resolving: resolving ? heads.map(\.id) : [])
            } else {
                guard model.actions.prayer("request/" + draft.id, includeRemoved: true) == nil else {
                    throw StudyActions.Problem.message("This recovery draft was already saved. Its words are kept; open the saved request to review an edit rather than adding it again.")
                }
                value.createdOn = try model.actions.prayerDay(at: model.prayerClockDate(.now)).key
                if let uid = draft.fields["thanksgivingSourceUID"] {
                    let source = try model.actions.prayerUIThanksgivingSource(uid, draftUID: draft.id)
                    _ = try model.actions.continueInThanksgiving(source, request: value)
                } else {
                    try model.actions.addPrayer(value, uid: "request/" + draft.id, requiringMatchingExisting: true)
                    addedNew = Prayers.JustAdded(uid: "request/" + draft.id, title: value.title)
                }
            }
            }
            saved = true; model.changed()
            try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease)
            // A new request: the Pray for card (Prayer page, Today) says where it went and offers Add to
            // today’s session. Anywhere else, one plain line (lane prayer-plain, W1-19).
            if model.showingPrayer || model.showingToday {
                if let addedNew { model.pulse.prayerPresentation.justAdded = addedNew }
            } else {
                model.message = addedNew == nil ? "Request saved." : "Request saved. Today’s Pray for stays the same all day, so it comes up on a coming day."
            }
            onSaved(); dismiss()
        } catch { problem = error.localizedDescription; keep() }
    }
}
