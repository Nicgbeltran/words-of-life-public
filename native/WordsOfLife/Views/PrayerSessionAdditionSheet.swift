import SwiftUI

struct PrayerSessionAdditionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var requests: [PrayerItem] = []
    @State private var people: [PrayerWU2.PersonChoice] = []
    @State private var day = ""
    @State private var additions: [PrayerWU2.AdditionChoice] = []
    @State private var problem: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Deliberately add a saved request or person card for today. Additions appear separately; the original dealt selection stays intact. Adding a card records no prayer.")
                    Text(day).font(Theme.label)
                    ForEach(additions) { choice in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(choice.heads.count > 1 ? "Compare conflicting session additions" : "Existing session addition").font(Theme.label)
                            ForEach(choice.heads) { head in
                                Text(head.value.title + (head.value.removed ? " · removed" : " · included"))
                                Text("Target: " + (head.value.prayerUID ?? head.value.personUID ?? "Unavailable")).font(.caption).textSelection(.enabled)
                                Button(choice.heads.count > 1 ? "Use this compared version" : "Restore this session addition") { resolve(choice, head: head.id, removed: false) }.disabled(choice.heads.count == 1 && !head.value.removed)
                            }
                            if let first = choice.heads.first { Button("Remove these compared addition versions (recoverable)", role: .destructive) { resolve(choice, head: first.id, removed: true) } }
                        }.studyCard(.prayer)
                    }
                    ForEach(requests) { item in Button("Add request: " + PrayerUI.heading(item)) { add(.init(on: day, prayerUID: item.id, title: item.title)) } }
                    ForEach(people) { choice in
                        if choice.heads.count == 1, let card = choice.heads.first?.value, !card.removed {
                            Button("Add person: " + card.name) { add(.init(on: day, personUID: choice.id, title: card.name)) }
                        }
                    }
                    if let problem { Text(problem); Button("Retry", action: load) }
                }.padding(20)
            }.navigationTitle("Add to today's session")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 420, minHeight: 480).task(id: model.revision) { load() }
    }
    private func load() {
        do {
            day = try model.actions.prayerDay(at: model.prayerClockDate(.now)).key
            try model.actions.checkPrayerReads()
            requests = model.actions.prayers().filter { !["removed", "answered", "situation-changed", "no-longer-current"].contains(PrayerWU2.state($0)) }
            people = try model.actions.prayerWU2People(); additions = try model.actions.prayerWU2Additions(on: day); problem = nil
        } catch { problem = error.localizedDescription }
    }
    private func add(_ value: PrayerSchema.Addition) { do { try model.actions.prayerWU2AddSession(value); model.changed(); dismiss() } catch { problem = error.localizedDescription } }
    private func resolve(_ choice: PrayerWU2.AdditionChoice, head: String, removed: Bool) {
        do { try model.actions.resolvePrayerUIAddition(choice, using: head, removed: removed); model.changed(); load() }
        catch { problem = error.localizedDescription }
    }

}
