import SwiftUI

/// What Add to today’s session says once it's done, on a person's card and in a request's detail:
/// the sentence the Pray for card shows after the same step (PrayerHandViews' `addedToday`), and
/// what VoiceOver hears there.
enum PrayerAddedToday {
    static func line(_ title: String) -> String { "“" + title + "” is in today’s Pray for." }
    @MainActor static func announce(_ title: String) { Theme.announce("Added " + title + " to today’s session") }
}

struct PrayerPeopleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var people: [PrayerWU2.PersonChoice] = []
    @State private var name = ""
    @State private var chosenUID: String?
    @State private var sheet: PrayerSheetTarget?
    @State private var problem: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Pray for someone without making up a request. Person-only prayer records remain separate from request prayer and conversations. Optional person cards share the normal rotation limits.").font(.callout)
                    ForEach(people) { choice in
                        if let head = choice.heads.first {
                            Button(head.value.name + (head.value.removed ? " · removed card" : head.value.dailyEnabled ? " · daily rotation" : " · outside rotation")) { sheet = .person(choice.id, head.value.name) }
                            if choice.heads.count > 1 { Text("Saved card versions need comparison").font(.caption) }
                        }
                    }
                    Text("Choose someone or start a person card").font(Theme.label)
                    PrayerPersonField(name: $name, uid: $chosenUID, people: model.pulse.prayerPresentation.snapshot?.people ?? [])
                    Text(chosenUID == nil ? "A new name creates a separate identity; matching names are never merged." : "Uses the explicitly chosen person ID.").font(.caption)
                    Button("Open this person's prayer card") { sheet = .person(chosenUID ?? UUID().uuidString.lowercased(), name) }.disabled(PrayerRoute.name(name) == nil)
                    if let route = model.prayerRoute, let name = route.personName { Button("Pray for " + name) { sheet = .person(route.personUID, name) } }
                    if let problem { Text(problem); Button("Retry", action: load) }
                }.padding(20)
            }.navigationTitle("Prayer for people")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.accessibilityIdentifier("prayer-people-close") } }
        }.sheetSize(minWidth: 420, minHeight: 480)
            .sheet(item: $sheet) { PrayerSheet(target: $0) }.task(id: model.revision) { load() }
    }
    private func load() { do { people = try model.actions.prayerWU2People(); problem = nil } catch { problem = error.localizedDescription } }
}

struct PrayerPersonCardSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let personUID: String
    let personName: String
    @State private var card = PrayerSchema.PersonCard(personUID: "", name: "")
    @State private var original = PrayerSchema.PersonCard(personUID: "", name: "")
    @State private var heads: [PrayerWU2.Version<PrayerSchema.PersonCard>] = []
    @State private var base: String?
    @State private var resolving = false
    @State private var events: [Prayers.Event] = []
    @State private var problem: String?
    @State private var ready = false
    @State private var undo: StudyActions.PrayerUndoToken?
    @State private var correcting: Prayers.Event?
    @State private var day = ""
    /// The name just added to today's session, for the line under the button (it showed nothing).
    @State private var addedToday: String?
    var body: some View {
        PrayerEditorFrame(title: "Person prayer card", dirty: ready && card != original, problem: problem, saveTitle: "Save person card", canSave: ready && (heads.count <= 1 || resolving) && PrayerRoute.name(card.name) != nil, save: { saveCard(close: true) }, discard: {}) {
            Text("Person ID: " + personUID).font(.caption).textSelection(.enabled)
            ForEach(heads) { head in
                DisclosureGroup(head.value.name + " · saved card" + (head.value.removed ? " · removed" : "")) {
                    Text(head.value.category + " · " + head.value.priority + " · " + (head.value.dailyEnabled ? "Daily rotation" : "Outside rotation"))
                    // Off, with why, when it would change nothing: the only saved version, already the card below.
                    let same = heads.count <= 1 && card == head.value && base == head.id
                    Button("Use this card version") { card = head.value; base = head.id }.disabled(same)
                    if same { Text("This is the only saved version, and the card below already matches it.").font(.caption) }
                }
            }
            if heads.count > 1 { Toggle("Resolve exactly these compared person cards", isOn: $resolving) }
            TextField("Name", text: $card.name).textFieldStyle(.roundedBorder).accessibilityIdentifier("prayer-person-card-name")
            Toggle("Include person card in daily rotation", isOn: $card.dailyEnabled).disabled(card.removed)
            Picker("Category", selection: $card.category) { ForEach(Prayers.categories, id: \.self) { Text($0.capitalized).tag($0) } }
            Picker("Priority", selection: $card.priority) { ForEach(Prayers.priorities, id: \.self) { Text($0.capitalized).tag($0) } }
            Toggle("Remove person card (recoverable)", isOn: $card.removed)
            Text("No request or conversation is created. Rotation starts with a future selection; today's original selection stays unchanged.").font(.caption)
            Button("Prayed for this person today") { record() }.disabled(!ready || heads.count > 1 || events.contains { $0.isLive && $0.on == day } || card != original)
            if card != original { Text("Save this card before recording prayer.").font(.caption) }
            Button("Add this person to today's session") {
                do {
                    guard ready, card == original else { throw StudyActions.Problem.message("Save the person card before adding it to a session") }
                    try model.actions.prayerWU2AddSession(.init(on: day, personUID: personUID, title: card.name))
                    model.changed()
                    problem = nil; addedToday = card.name
                    PrayerAddedToday.announce(card.name)
                } catch { problem = error.localizedDescription }
            }.disabled(!ready || card != original || card.removed || heads.count > 1)
            if let addedToday { Text(PrayerAddedToday.line(addedToday)).font(.callout).accessibilityIdentifier("prayer-person-added-today") }
            if let undo { Button("Undo this Prayed tap") { do { try model.actions.undoPrayerTap(undo); self.undo = nil; model.changed(); loadEvidence() } catch { problem = error.localizedDescription } } }
            ZoneHeading("Person-only prayer history", kind: .prayer)
            ForEach(events) { event in
                VStack(alignment: .leading) {
                    Text(event.on + " · " + event.evidence + (event.isLive ? "" : " · cancelled"))
                    if event.isLive { Button("Correct / remove this prayer record…") { correcting = event } }
                    else { Button("Restore person prayer record") { do { try model.actions.removePrayerEvent(event, restore: true); model.changed(); loadEvidence() } catch { problem = error.localizedDescription } } }
                }
            }
        }.onAppear(perform: prepare).sheet(item: $correcting, onDismiss: loadEvidence) { PrayerEventCorrectionSheet(event: $0) }
    }
    private func prepare() {
        guard !ready else { return }
        do {
            card = .init(personUID: try PrayerSchema.personUID(personUID), name: personName)
            day = try model.actions.prayerDay(at: model.prayerClockDate(.now)).key
            heads = try model.actions.prayerWU2Heads(PrayerPersonCard.self, PrayerSchema.PersonCard.self, target: personUID)
            if let head = heads.first { card = head.value; base = head.id }
            original = card; ready = true; loadEvidence()
        } catch { problem = error.localizedDescription }
    }
    private func loadEvidence() { do { events = try model.actions.personPrayerHistory(personUID).filter { $0.prayerUID == nil }; problem = nil } catch { problem = error.localizedDescription } }
    private func saveCard(close: Bool) {
        do {
            try model.actions.prayerTransaction {
                try model.actions.prayerWU2Check(PrayerPersonCard.self, target: personUID, observed: heads.map(\.id))
                _ = try model.actions.savePrayerVersion(PrayerPersonCard.self, targetUID: personUID, payload: card, from: base, resolving: resolving ? heads.map(\.id) : [])
            }
            model.changed(); original = card
            heads = try model.actions.prayerWU2Heads(PrayerPersonCard.self, PrayerSchema.PersonCard.self, target: personUID); base = heads.first?.id; resolving = false
            if close { dismiss() }
        } catch { problem = error.localizedDescription }
    }
    private func record() {
        do {
            try model.actions.prayerTransaction {
                try model.actions.prayerWU2Check(PrayerPersonCard.self, target: personUID, observed: heads.map(\.id))
                if heads.isEmpty { _ = try model.actions.setPersonPrayerCard(card) }
                undo = try model.actions.prayedWithUndo(personUID: personUID, on: day).1
            }
            heads = try model.actions.prayerWU2Heads(PrayerPersonCard.self, PrayerSchema.PersonCard.self, target: personUID); base = heads.first?.id
            model.changed(); loadEvidence()
        } catch { problem = error.localizedDescription }
    }
}
