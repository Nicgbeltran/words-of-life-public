import SwiftUI

struct SharedReadingPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var passage: PassageRef? = nil
    var route: SharedReadingRoute? = nil
    @State private var rows: [SharedReadingSnapshot] = []
    @State private var editing: SharedReadingSnapshot?
    @State private var creating = false
    @State private var earlier = false
    @State private var problem: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("People owns the agreement, meeting and actual conversation records. Your study writing stays here. Opening either app records no session or prayer.").font(.callout).foregroundStyle(Theme.muted)
                    if let route { Text("Agreement: " + route.agreementUID).font(.caption).textSelection(.enabled) }
                    ForEach(rows.filter { (earlier || !$0.value.removed) && (route == nil || $0.value.agreementUID == route?.agreementUID) }) { row in
                        SharedReadingCard(row: row) { editing = row }
                    }
                    if rows.isEmpty { Text("Link an agreement you already made in People, then keep its study writing here.").font(.callout) }
                    Toggle("Include removed study writing", isOn: $earlier)
                    Button("Link a People agreement…") { creating = true }.accessibilityIdentifier("shared-reading-add")
                    if let problem { Text(problem).foregroundStyle(Theme.muted); Button("Retry shared reading") { load() } }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }.navigationTitle("Continue reading together")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 480, minHeight: 550)
            .task(id: model.revision) { load() }
            .sheet(item: $editing) { row in SharedReadingEditor(existing: row, versions: rows.filter { $0.value.agreementUID == row.value.agreementUID }) }
            .sheet(isPresented: $creating) { SharedReadingEditor(passage: route?.passage ?? passage, route: route) }
    }
    private func load() {
        do { rows = try model.actions.sharedReadingSnapshots(); problem = nil }
        catch { rows = []; problem = error.localizedDescription }
    }
}

private struct SharedReadingCard: View {
    @Environment(AppModel.self) private var model
    let row: SharedReadingSnapshot
    let edit: () -> Void
    @State private var peek = false
    @State private var problem: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(row.value.passage.reference.formatted).font(Theme.cardTitle)
            Text("Agreement: " + row.value.agreementUID).font(.caption).textSelection(.enabled)
            Text("Participant IDs: " + row.value.personUIDs.joined(separator: ", ")).font(.caption).textSelection(.enabled)
            if row.heads.count > 1 { Text("Study versions need comparison. Each saved version is kept.").font(.caption) }
            if row.value.removed { Text("Removed study writing; earlier versions stay kept.").font(.caption) }
            if !row.value.writing.isEmpty { PrayerReadableWords(words: row.value.writing) }
            FlowLayout(spacing: 10) {
                Button("Continue reading together") { open(peeking: false) }.accessibilityIdentifier("shared-reading-continue")
                Button("Peek") { open(peeking: true) }
                Button(row.heads.count > 1 ? "Compare / edit study writing" : "Edit study writing", action: edit)
                Button("Review current source…", action: edit)
                if let url = row.route.url { Button("Copy reference link for People") { _ = CopiedText(plain: url.absoluteString).write() } }
            }.buttonStyle(.bordered)
            if let uid = row.value.personUIDs.first { PrayerPersonLink(personUID: uid) }
            if let text = row.value.nextMeetingURL, StudyActions.validSharedReadingMeetingURL(text), let url = URL(string: text) {
                PrayerHandoffButton(title: "Meeting in the task tracker", url: url)
            }
            Text("Open People to record an actual session or change the meeting. WoL keeps no contact counter.").font(.caption).foregroundStyle(Theme.muted)
            if let problem { Text(problem).font(.caption) }
        }.studyCard(.prayer)
            .popover(isPresented: $peek) { PassagePeek(passage: row.value.passage.peek) }
    }
    private func open(peeking: Bool) {
        do {
            let current = try StudyActions.validatedPrayerPassage(row.value.passage.reference, library: model.library)
            guard current.sourceHash == row.value.passage.sourceHash else { throw StudyActions.Problem.message("The passage source changed. Review the reference in the editor.") }
            if peeking { peek = true }
            else { model.show(row.value.passage.reference); model.showingSharedReading = false }
        } catch { problem = error.localizedDescription }
    }
}

struct SharedReadingEditor: View {
    typealias Input = PrayerPeopleWritingDrafts.SharedInput
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var existing: SharedReadingSnapshot? = nil
    var versions: [SharedReadingSnapshot] = []
    var passage: PassageRef? = nil
    var route: SharedReadingRoute? = nil
    var recovered: PrayerUIDraft? = nil
    @State private var input = Input()
    @State private var original = Input()
    @State private var observed = Set<String>()
    @State private var baseUID: String?
    @State private var comparison: [SharedReadingSnapshot] = []
    @State private var resolving = false
    @State private var ready = false
    @State private var problem: String?
    @State private var draft = PrayerUIDraft(kind: "shared-reading")
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var recoveryReady = false
    @State private var applied = false
    @State private var currentSource: PrayerSchema.Passage?
    @State private var sourceApproved = false
    private var dirty: Bool { input != original || recovered != nil }
    var body: some View {
        PrayerEditorFrame(title: "Shared study writing", dirty: dirty, problem: problem,
                          saveTitle: "Save study writing", canSave: ready && lease != nil && !applied && !input.agreement.isEmpty && !input.participants.isEmpty && !input.reference.isEmpty,
                          save: save, discard: discard, keepDraft: { keep(flush: true); return recoveryReady },
                          retryRecovery: ready && lease != nil ? nil : prepare) {
            TextField("Agreement ID from People", text: $input.agreement).textFieldStyle(.roundedBorder).disabled(existing != nil || baseUID != nil).accessibilityIdentifier("shared-reading-agreement")
            Text("Use the opaque agreement ID from the task tracker. This links study writing; it does not create an agreement in People.").font(.caption)
            Text("Participant IDs from the agreement (one per line)").font(Theme.label)
            TextEditor(text: $input.participants).frame(minHeight: 85).accessibilityIdentifier("shared-reading-participants")
            TextField("\(StudyBible.id) passage", text: $input.reference).textFieldStyle(.roundedBorder).accessibilityIdentifier("shared-reading-passage")
            Button("Review current \(StudyBible.id) source…") { reviewSource() }.accessibilityIdentifier("shared-reading-review-source")
            if let currentSource {
                ForEach(comparison) { row in
                    Text("Saved reference: " + row.value.passage.reference.formatted + " · " + row.value.passage.sourceHash).font(.caption).textSelection(.enabled)
                }
                Text("Current \(StudyBible.id) source: " + currentSource.sourceHash).font(.caption).textSelection(.enabled)
                PassagePeek(passage: currentSource.peek)
                Toggle("I reviewed this reference in the current \(StudyBible.id) source", isOn: $sourceApproved)
                    .accessibilityIdentifier("shared-reading-approve-source")
                Text("Approval applies only to this source. Saving appends from the reviewed study version and keeps its earlier writing.").font(.caption)
            }
            Text("Study questions and writing · stays in WoL").font(Theme.label)
            TextEditor(text: $input.writing).frame(minHeight: 200).accessibilityIdentifier("shared-reading-writing")
            TextField("Meeting link from the task tracker (optional)", text: $input.meeting).textFieldStyle(.roundedBorder)
            Text("Use tasktracker://person/…, tasktracker://task/… or tasktracker://event/…. No private writing is added to the link.").font(.caption)
            if baseUID != nil { Toggle("Remove study writing (keep its history)", isOn: $input.removed) }
            if !comparison.isEmpty {
                ForEach(comparison) { version in
                    DisclosureGroup("Saved study version · " + version.id.suffix(8)) {
                        Text(version.value.passage.reference.formatted)
                        Text(version.value.personUIDs.joined(separator: ", ")).font(.caption)
                        Text(version.value.writing).textSelection(.enabled)
                        Text(version.value.nextMeetingURL ?? "No meeting link").font(.caption)
                        Text(version.value.removed ? "Removed" : "Live writing").font(.caption)
                    }
                }
                if comparison.count > 1 { Toggle("Resolve these shown versions with my writing", isOn: $resolving) }
            }
            Button("Compare latest saved versions · keep my draft") { compare() }
            Text("Saving syncs your study writing. Continue reading together opens the reference; prayer, reading-session and conversation evidence require their own explicit actions.").font(.caption).foregroundStyle(Theme.muted)
            Text("Unfinished writing is kept locally and as an encrypted draft for iCloud sync. Resume from Prayer’s unfinished writing; source and conflict approvals are reviewed again.").font(.caption).foregroundStyle(Theme.muted)
        }.onAppear { prepare() }
            .onChange(of: input.reference) { currentSource = nil; sourceApproved = false }
            .onChange(of: input) { keep() }
            .modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
            .onDisappear { keep(flush: true); lease = nil }
    }
    private func prepare() {
        guard !ready else { return }
        do {
            if let recovered {
                let opened = try PrayerPeopleWritingDrafts.recover(recovered, store: .init(folder: Store.folder))
                let review = try PrayerPeopleWritingDrafts.sharedReview(opened.draft)
                draft = opened.draft; input = review.input; original = review.original
                observed = review.observed; baseUID = review.baseUID; comparison = review.versions
                lease = opened.lease
            } else if let row = existing {
                input = .init(agreement: row.value.agreementUID, participants: row.value.personUIDs.joined(separator: "\n"),
                              reference: row.value.passage.reference.formatted, writing: row.value.writing,
                              meeting: row.value.nextMeetingURL ?? "", removed: row.value.removed)
                observed = row.heads; baseUID = row.id; comparison = versions
            } else {
                input.agreement = route?.agreementUID ?? ""
                input.participants = route?.personUIDs.joined(separator: "\n") ?? ""
                input.reference = passage?.formatted ?? ""
            }
            if recovered == nil { original = input }
            if lease == nil { lease = try PrayerUIDraftLease(store: .init(folder: Store.folder), id: draft.id) }
            ready = true; problem = nil; sourceApproved = false; currentSource = nil; resolving = false
        } catch { problem = error.localizedDescription }
    }
    private func compare() {
        do {
            comparison = try model.actions.sharedReadingSnapshots().filter { $0.value.agreementUID == input.agreement }
            observed = Set(comparison.map(\.id)); baseUID = comparison.first?.id; resolving = false
            sourceApproved = false; currentSource = nil
            problem = comparison.isEmpty ? "No saved writing exists for this agreement yet." : "Review these saved versions before saving your draft."
            keep()
        } catch { problem = error.localizedDescription }
    }
    private func checkedPassage() throws -> PrayerSchema.Passage {
        guard case .passage(let ref) = References.parse(input.reference, books: model.books.map { ($0.name, $0.chapters) }) else {
            throw StudyActions.Problem.message("Choose a passage within one available \(StudyBible.id) chapter")
        }
        return try StudyActions.validatedPrayerPassage(ref, library: model.library)
    }
    private func reviewSource() {
        sourceApproved = false
        do { currentSource = try checkedPassage(); problem = nil }
        catch { currentSource = nil; problem = error.localizedDescription }
    }
    private func snapshot() throws {
        draft.prayerUID = input.agreement.isEmpty ? nil : input.agreement; draft.baseUID = baseUID
        draft.fields["review"] = try PrayerSchema.json(PrayerPeopleWritingDrafts.SharedReview(input: input, original: original, observed: observed, baseUID: baseUID, versions: comparison))
        draft.fields["words"] = input.writing; draft.fields["title"] = input.reference; draft.at = .now
    }
    private func keep(flush: Bool = false) {
        guard ready, lease != nil, !applied, dirty || autosave.hasWriting else { return }
        do {
            try snapshot()
            try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush,
                              changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription })
            recoveryReady = true
        } catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = error.localizedDescription }
    }
    private func discard() throws {
        guard ready, lease != nil else { throw CocoaError(.fileWriteNoPermission) }
        try snapshot()
        try autosave.finish(draft, actions: model.actions, disposition: "dismissed")
        applied = true
        try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed()
    }
    private func save() {
        guard ready, lease != nil, !applied else { return }
        do {
            let p = try checkedPassage()
            let people = input.participants.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let value = PrayerSchema.SharedReading(agreementUID: input.agreement, personUIDs: people, passage: p,
                                                  writing: input.writing, nextMeetingURL: input.meeting.isEmpty ? nil : input.meeting, removed: input.removed)
            try snapshot()
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
                _ = try model.actions.saveReviewedSharedReading(value, library: model.library, baseUID: baseUID, observed: observed,
                                                                resolving: resolving, approvedPassage: sourceApproved ? currentSource : nil)
            }
            applied = true; model.changed()
            try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); dismiss()
        } catch { problem = error.localizedDescription; sourceApproved = false; keep() }
    }
}
