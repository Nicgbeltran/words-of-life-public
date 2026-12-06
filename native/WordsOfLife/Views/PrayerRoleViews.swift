import SwiftUI

/// Recipient and requester have separate fields and identity pickers on every platform.
struct PrayerRoleFields: View {
    @Environment(AppModel.self) private var model
    @Binding var request: Prayers.Request
    var includesSubject = true
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if includesSubject {
                Picker("Who is this prayer for?", selection: $request.subjectKind) {
                    Text("Someone").tag("person"); Text("Myself").tag("self"); Text("A topic").tag("topic")
                }.accessibilityIdentifier("prayer-subject")
                if request.subjectKind == "person" {
                    Text("Prayer recipient").font(Theme.label)
                    PrayerPersonField(name: $request.personName, uid: $request.personUID, people: model.pulse.prayerPresentation.snapshot?.people ?? [])
                }
            }
            TextField("Topic (optional)", text: $request.topicName).textFieldStyle(.roundedBorder).accessibilityIdentifier("prayer-topic")
            DisclosureGroup("Requested by (optional)") {
                PrayerPersonField(name: $request.requestedByName, uid: $request.requestedByUID, people: model.pulse.prayerPresentation.snapshot?.people ?? [])
                if !request.requestedByName.isEmpty || request.requestedByUID != nil {
                    Button("Clear requester") { request.requestedByName = ""; request.requestedByUID = nil }
                }
                Text("The person who asked can be different from the prayer recipient. Neither role records contact.").font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }
}

/// Sheets without a recovery draft never promise to keep one when closing.
struct PrayerJoinEditorFrame<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var dirty: Bool
    var problem: String?
    var canSave = true
    var saveTitle = "Save"
    var save: () -> Void
    @ViewBuilder var content: () -> Content
    @State private var discarding = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    content()
                    if let problem { Text(problem).foregroundStyle(Theme.muted).textSelection(.enabled) }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }.navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { if dirty { discarding = true } else { dismiss() } }.keyboardShortcut(.cancelAction)
                    }
                    ToolbarItem(placement: .confirmationAction) { Button(saveTitle, action: save).disabled(!canSave).keyboardShortcut(.defaultAction) }
                }
        }.sheetSize(minWidth: 420, minHeight: 500).interactiveDismissDisabled(dirty)
            .confirmationDialog("Discard unsaved changes?", isPresented: $discarding, titleVisibility: .visible) {
                Button("Discard unsaved changes", role: .destructive) { dismiss() }
                Button("Continue editing", role: .cancel) { }
            }
    }
}

struct PrayerRolesEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: PrayerItem
    var recovered: PrayerUIDraft? = nil
    @State private var request = Prayers.Request(title: "", body: "")
    @State private var original = Prayers.Request(title: "", body: "")
    @State private var base: Prayers.Roles?
    @State private var alternatives = Set<Prayers.Roles>()
    @State private var resolving = false
    @State private var ready = false
    @State private var problem: String?
    @State private var draft = PrayerUIDraft(kind: "roles")
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var saved = false
    @State private var recoveryReady = false
    private var shownAlternatives: [Prayers.Roles] {
        alternatives.sorted { (a: Prayers.Roles, b: Prayers.Roles) -> Bool in
            roleDescription(a) < roleDescription(b)
        }
    }
    private func roleDescription(_ role: Prayers.Roles) -> String {
        let recipient = "recipient " + role.personName + " (" + (role.personUID ?? "name only") + ")"
        let requester = "requester " + role.requestedByName + " (" + (role.requestedByUID ?? "name only") + ")"
        return ["Saved: " + role.subjectKind, recipient, requester, "topic " + role.topicName].joined(separator: " · ")
    }
    var body: some View {
        PrayerEditorFrame(title: "Prayer associations", dirty: request != original || recovered != nil, problem: problem,
                          saveTitle: "Save associations", canSave: ready && lease != nil && PrayerUI.validation(request) == nil,
                          save: save, discard: discard, keepDraft: { keep(flush: true); return recoveryReady }) {
            Text(item.title).font(Theme.label)
            PrayerRoleFields(request: $request)
            if alternatives.count > 1 {
                ForEach(shownAlternatives, id: \.self) { role in
                    Text(roleDescription(role)).font(.caption).textSelection(.enabled)
                }
                Toggle("Resolve these shown associations with my choices", isOn: $resolving)
            }
            Text("Saved associations sync. Changing them leaves the request words, daily rotation and recorded prayer unchanged.").font(.caption).foregroundStyle(Theme.muted)
            Text("Unfinished writing is kept locally and as an encrypted draft for iCloud sync.").font(.caption).foregroundStyle(Theme.muted)
            if recovered != nil { Text("Recovered unfinished associations. Review the saved versions before applying them.").font(.callout) }
        }.modifier(PrayerPresentationLoader())
            .onAppear {
                guard !ready else { if lease == nil { acquireLease() }; return }
                let current = model.actions.prayer(item.id) ?? item
                request = Prayers.request(for: current); original = request
                base = current.details.map { _ in Prayers.Roles(request) }
                draft.prayerUID = item.id
                do {
                    if let recovered {
                        draft = recovered; request = recovered.request
                        let review = try PrayerReviewDraftFields.read(PrayerReviewDraftFields.Roles.self, from: draft)
                        base = review.base; alternatives = review.alternatives
                    } else { alternatives = try model.actions.prayerRoleAlternatives(item.id) }
                    ready = true
                }
                catch { problem = error.localizedDescription }
                acquireLease()
            }
            .modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
            .onDisappear { keep(flush: true); lease = nil }
            .onChange(of: request) { keep() }
    }
    private func acquireLease() {
        do { lease = try PrayerUIDraftLease(store: PrayerUIDraftStore(folder: Store.folder), id: draft.id) }
        catch { problem = error.localizedDescription }
    }
    private func keep(flush: Bool = false) {
        guard lease != nil, ready, !saved else { return }
        draft.request = request; draft.at = .now
        do {
            draft.fields["review"] = try PrayerSchema.json(PrayerReviewDraftFields.Roles(base: base, alternatives: alternatives))
            try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush,
                              changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription })
            recoveryReady = true
        } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = error.localizedDescription }
    }
    private func discard() throws {
        guard lease != nil else { throw CocoaError(.fileWriteNoPermission) }
        try autosave.finish(draft, actions: model.actions, disposition: "dismissed")
        try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease)
        model.changed()
    }
    private func save() {
        guard ready, lease != nil else { return }
        do {
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
                try model.actions.setPrayerRoles(item.id, roles: .init(request), from: base, resolving: resolving ? alternatives : nil)
            }
            saved = true; model.changed(); try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); dismiss()
        } catch { problem = error.localizedDescription; keep() }
    }
}

struct PrayerAttachedPassages: View {
    @Environment(AppModel.self) private var model
    let prayerUID: String
    @State private var rows: [Prayers.PassageAttachment] = []
    @State private var peek: Daily.Passage?
    @State private var attaching = false
    @State private var reviewing: Prayers.PassageAttachment?
    @State private var expanded = false
    @State private var problem: String?
    var body: some View {
        DisclosureGroup("Passages", isExpanded: $expanded) {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.passage.reference.formatted + " · \(StudyBible.id)").font(.caption)
                    if row.conflicted { Text("Passage versions need review; both are kept.").font(.caption) }
                    FlowLayout(spacing: 8) {
                        Button("Open") { open(row.passage, peeking: false) }
                        Button("Peek") { open(row.passage, peeking: true) }
                        Button("Review current source…") { reviewing = row }
                    }
                }
            }
            Button("Attach passage…") { attaching = true }.accessibilityIdentifier("prayer-attach-passage")
            if let problem { Text(problem).font(.caption); Button("Retry passages") { load() } }
        }.task(id: "\(model.revision)/\(expanded)") { if expanded { load() } }
            .popover(isPresented: Binding(get: { peek != nil }, set: { if !$0 { peek = nil } })) {
                if let peek { PassagePeek(passage: peek) }
            }
            .sheet(isPresented: $attaching) { PrayerAttachPassageEditor(prayerUID: prayerUID) }
            .sheet(item: $reviewing) { PrayerPassageSourceReview(row: $0) }
    }
    private func load() {
        do { rows = try model.actions.prayerPassageAttachments(prayerUID); problem = nil }
        catch { rows = []; problem = error.localizedDescription }
    }
    private func open(_ passage: PrayerSchema.Passage, peeking: Bool) {
        do {
            let current = try StudyActions.validatedPrayerPassage(passage.reference, library: model.library)
            guard current.sourceHash == passage.sourceHash else { throw StudyActions.Problem.message("The passage source changed. Review the attachment before opening it.") }
            if peeking { peek = passage.peek } else { model.showingPrayer = false; model.show(passage.reference) }
        } catch { problem = error.localizedDescription }
    }
}

private struct PrayerPassageSourceReview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let row: Prayers.PassageAttachment
    @State private var current: PrayerSchema.Passage?
    @State private var heads: [PrayerSchema.Passage] = []
    @State private var observed = Set<String>()
    @State private var approved = false
    @State private var resolving = false
    @State private var problem: String?
    var body: some View {
        PrayerJoinEditorFrame(title: "Review passage source", dirty: approved, problem: problem,
                             canSave: current != nil && approved && (observed.count <= 1 || resolving), save: save) {
            Text(row.passage.reference.formatted)
            ForEach(Array(heads.enumerated()), id: \.offset) { _, passage in
                Text("Saved source: " + passage.sourceHash).font(.caption).textSelection(.enabled)
            }
            if let current {
                Text("Current \(StudyBible.id) source: " + current.sourceHash).font(.caption).textSelection(.enabled)
                PassagePeek(passage: current.peek)
                Toggle("I reviewed this reference in the current source", isOn: $approved)
            }
            if observed.count > 1 { Toggle("Resolve these shown attachment versions", isOn: $resolving) }
            Text("Saving appends a version and keeps the earlier source reference.").font(.caption)
            Button("Refresh source review") { load() }
        }.onAppear { load() }
    }
    private func load() {
        approved = false; resolving = false
        do {
            let versions = try model.actions.prayerVersionHeads(PrayerPassageAttachment.self, targetUID: row.targetUID)
            observed = Set(versions.map(\.uid))
            guard observed.contains(row.versionUID) else { throw StudyActions.Problem.message("This attachment changed. Open its latest version before reviewing.") }
            heads = try versions.map { try PrayerSchema.decode(PrayerSchema.Passage.self, $0.payloadJSON) }
            current = try StudyActions.validatedPrayerPassage(row.passage.reference, library: model.library); problem = nil
        } catch { current = nil; problem = error.localizedDescription }
    }
    private func save() {
        guard let current, approved else { return }
        do {
            _ = try model.actions.refreshPrayerPassage(row.prayerUID, current, library: model.library,
                                                       baseUID: row.versionUID, observed: observed, resolving: resolving)
            model.changed(); dismiss()
        } catch { approved = false; problem = error.localizedDescription }
    }
}

private struct PrayerAttachPassageEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let prayerUID: String
    @State private var reference = ""
    @State private var problem: String?
    var body: some View {
        PrayerJoinEditorFrame(title: "Attach a passage", dirty: !reference.isEmpty, problem: problem, canSave: !reference.isEmpty, save: save) {
            TextField("Passage, such as John 3:16–18", text: $reference).textFieldStyle(.roundedBorder)
            Text("\(StudyBible.id) reference only. Scripture is read from its library when you choose Open or Peek.").font(.caption)
        }
    }
    private func save() {
        do {
            guard case .passage(let ref) = References.parse(reference, books: model.books.map { ($0.name, $0.chapters) }) else {
                throw StudyActions.Problem.message("Choose a passage from an available Bible book")
            }
            let p = try StudyActions.validatedPrayerPassage(ref, library: model.library)
            let existing = try model.actions.prayerPassageAttachments(prayerUID).first { $0.passage == p }
            if existing == nil { _ = try model.actions.attachStructuredPrayerPassage(prayerUID, p, library: model.library); model.changed() }
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}
