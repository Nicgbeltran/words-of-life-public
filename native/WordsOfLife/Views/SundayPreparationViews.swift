import SwiftUI

/// Preparation writing stays unapplied until an explicit save, with local and synced recovery.
struct SundayPreparationSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var recovered: PrayerUIDraft? = nil
    @State private var input = SundayPreparation.Input(on: "")
    @State private var original = SundayPreparation.Input(on: "")
    @State private var reference = ""
    @State private var originalReference = ""
    @State private var draft = PrayerUIDraft(kind: "sunday")
    @State private var saved: [SundayPreparation.Saved] = []
    @State private var problem: String?
    @State private var reading: PassageRef?
    @State private var readingOpen = false
    @State private var ready = false
    @State private var lease: PrayerUIDraftLease?
    @State private var autosave = PrayerDraftAutosave()
    @State private var recoveryReady = false
    @State private var applied = false
    /// The prayer settings' time zone, the coming Sunday's (w1-studies: the date picker's days).
    @State private var zone: TimeZone = .current
    private var dirty: Bool { input != original || reference != originalReference || recovered != nil }
    var body: some View {
        PrayerEditorFrame(title: "Prepare for Sunday", dirty: dirty, problem: problem,
                          saveTitle: "Save preparation", canSave: lease != nil && !applied,
                          save: save, discard: discard, keepDraft: { keep(flush: true); return recoveryReady }) {
            Text("Read the coming passage, bring questions and choose an optional response. This is preparation, separate from Ready for Sunday’s device checks.")
                .font(.caption).foregroundStyle(Theme.muted)
            if !saved.isEmpty {
                DisclosureGroup("Saved preparations") {
                    ForEach(saved) { page in
                        Button(page.plannedOn + " · " + page.sermon.displayTitle) { model.reveal(page.note) }
                            .buttonStyle(.bordered)
                    }
                }
            }
            // w1-studies: a date picker filled with the coming Sunday (S22, F16); the page keeps the
            // same yyyy-MM-dd. A recovered day it can't read stays as typed until a date is chosen.
            DatePicker("Planned Sunday", selection: plannedSunday, displayedComponents: .date)
                .environment(\.timeZone, zone)
                .accessibilityIdentifier("sunday.plannedOn")
            if !input.on.isEmpty, SundayPreparation.date(of: input.on, zone: zone) == nil {
                Text("Kept as “\(input.on)”. Choose the date.").font(.caption).foregroundStyle(Theme.muted)
            }
            TextField("Coming sermon or lesson (optional)", text: $input.title).textFieldStyle(.roundedBorder)
            TextField("Speaker (optional)", text: $input.speaker).textFieldStyle(.roundedBorder)
            TextField("Coming passage (optional)", text: $reference).textFieldStyle(.roundedBorder)
            Button("Read coming passage") {
                do { if let passage = try checkedPassage() { reading = passage; readingOpen = true } }
                catch { problem = error.localizedDescription }
            }.disabled(reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            writing("What I notice", text: $input.observations)
            writing("Questions to bring · one per line", text: $input.questions)
            writing("Respond in prayer · optional", text: $input.prayer)
            writing("Carry into practice · optional", text: $input.practice)
            Text("Unfinished preparation is kept locally and as an encrypted draft for iCloud sync. Resume it from Prayer’s unfinished writing; keeping it records no prayer or sermon attendance.").font(.caption)
        }
        .sheet(isPresented: $readingOpen) { if let reading { SundayComingPassage(passage: reading) } }
        .task(id: model.revision) { saved = model.actions.sundayPreparations() }
        .onAppear(perform: prepare)
        .modifier(PrayerDraftLifecycle(flush: { keep(flush: true) }))
        .onDisappear { keep(flush: true); lease = nil }
        .onChange(of: input) { keep() }.onChange(of: reference) { keep() }
    }
    private func prepare() {
        guard !ready else { return }
        let configured = model.actions.fetch(PrayerSettings.self).contains { $0.removedAt == nil }
        let zone = configured ? TimeZone(identifier: model.actions.prayerSettings().timeZoneID) ?? .current : .current
        self.zone = zone
        input.on = SundayPreparation.comingSunday(from: .now, zone: zone)
        if let anchor = model.selectedAnchor(), anchor.isScripture {
            reference = PassageRef(book: anchor.book, chapter: anchor.chapter, verse: anchor.start,
                                   endVerse: anchor.end == anchor.start ? nil : anchor.end).formatted
        }
        original = input; originalReference = reference
        if let recovered {
            draft = recovered
            input.on = draft.fields["day"] ?? input.on; input.title = draft.fields["title"] ?? ""
            input.speaker = draft.fields["speaker"] ?? ""; reference = draft.fields["reference"] ?? ""
            input.observations = draft.fields["observations"] ?? ""; input.questions = draft.fields["questions"] ?? ""
            input.prayer = draft.fields["prayer"] ?? ""; input.practice = draft.fields["practice"] ?? ""
        }
        do { lease = try PrayerUIDraftLease(store: .init(folder: Store.folder), id: draft.id) } catch { problem = error.localizedDescription }
        ready = true
    }
    private func keep(flush: Bool = false) {
        guard ready, lease != nil, !applied, (dirty || autosave.hasWriting) else { return }
        draft.fields = ["day": input.on, "title": input.title, "speaker": input.speaker, "reference": reference,
                        "observations": input.observations, "questions": input.questions, "prayer": input.prayer, "practice": input.practice]
        draft.at = .now
        do { try autosave.keep(&draft, actions: model.actions, folder: Store.folder, flush: flush, changed: { model.changed() }, failed: { problem = "Local recovery is retained; the synced draft could not be saved: " + $0.localizedDescription }); recoveryReady = true }
        catch { recoveryReady = PrayerSyncedDrafts.hasLocalRecovery(draft, folder: Store.folder); problem = (recoveryReady ? "Local recovery is retained; the synced preparation could not be saved: " : "The recovery draft could not be kept: ") + error.localizedDescription }
    }
    private func save() {
        do {
            input.passage = try checkedPassage()
            try autosave.finish(draft, actions: model.actions, disposition: "applied") {
                _ = try model.actions.prepareSunday(input, uid: draft.id)
            }
            applied = true; model.changed(); try? PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); dismiss()
        } catch { problem = error.localizedDescription; keep() }
    }
    private func discard() throws {
        try autosave.finish(draft, actions: model.actions, disposition: "dismissed")
        try PrayerUIDraftStore(folder: Store.folder).remove(draft.id, lease: lease); model.changed()
    }
    /// The picker's day: the planned day, or the coming Sunday while the kept text isn't a day.
    private var plannedSunday: Binding<Date> {
        Binding(get: {
            SundayPreparation.date(of: input.on, zone: zone)
                ?? SundayPreparation.date(of: SundayPreparation.comingSunday(from: .now, zone: zone), zone: zone) ?? .now
        }, set: { input.on = SundayPreparation.day(from: $0, zone: zone) })
    }
    private func writing(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.semibold))
            TextEditor(text: text).frame(minHeight: 80).overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.rule))
        }
    }
    private func checkedPassage() throws -> PassageRef? {
        if reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        guard case .passage(let passage) = References.parse(reference, books: model.books.map { ($0.name, $0.chapters) }) else {
            throw StudyActions.Problem.message("Choose a passage that is in your library")
        }
        return passage
    }
}

/// Read without closing or losing the preparation draft. Cross-chapter ranges remain references;
/// each chapter is fetched from the app's library, never reconstructed from remembered words.
private struct SundayComingPassage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let passage: PassageRef
    @State private var chapters: [SundayPreparation.ComingChapter] = []
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(passage.formatted).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if chapters.isEmpty { Text("Opening the coming passage…").font(.caption) }
                    ForEach(chapters) { chapter in
                        if let verses = chapter.verses {
                            Text(passage.book + " " + String(chapter.number)).font(.callout.weight(.semibold))
                            ForEach(verses, id: \.number) { verse in
                                Text(String(verse.number) + "  " + (verse.missing ? "Words not in this source" : verse.text))
                                    .font(.reading(17)).textSelection(.enabled)
                            }
                        } else { Text("This chapter is not on this device yet.").font(.caption) }
                    }
                    if chapters.contains(where: { $0.verses == nil }) {
                        Button("Check passage again") { retry += 1 }
                    }
                }
            }
            Button("Back to preparation") { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding(20).sheetSize(minWidth: 400, minHeight: 420)
        .task(id: LoadIdentity(passage: passage, library: ObjectIdentifier(model.library), retry: retry)) {
            chapters = SundayPreparation.comingPassage(passage) { model.library.chapter($0, $1) }
        }
    }

    private struct LoadIdentity: Equatable {
        let passage: PassageRef
        let library: ObjectIdentifier
        let retry: Int
    }
}
