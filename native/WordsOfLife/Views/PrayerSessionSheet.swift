import SwiftUI

struct PrayerSessionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @SceneStorage("prayerSessionCursor") private var cursor = ""
    @SceneStorage("prayerSessionDay") private var savedDay = ""
    @State private var remainingOnly = false
    @State private var limit = 5
    @State private var day = ""
    @State private var candidate = ""
    @State private var rows: [Prayers.HandRow] = []
    @State private var initialized = false
    @State private var additions: [Prayers.HandRow] = []
    @State private var undo: StudyActions.PrayerUndoToken?
    @State private var data = PrayerUI.Data()
    @State private var problem: String?
    @State private var sheet: PrayerSheetTarget?
    private var currentRows: [Prayers.HandRow] {
        let refreshed = (rows + additions).map { row in
            var value = row
            value.isPrayed = PrayerWU2.hasPrayed(row, on: day, events: data.events, merged: data.mergedUIDs)
            value.item = row.entry.prayerUID.flatMap { model.pulse.prayerPresentation.snapshot?.itemsByUID[data.canonicalUID(for: $0)] }
            return value
        }
        return PrayerWU2.sessionRows(original: Array(refreshed.prefix(rows.count)), additions: Array(refreshed.dropFirst(rows.count)), on: day, events: data.events, remaining: remainingOnly, limit: limit, merged: data.mergedUIDs)
    }
    private var current: Prayers.HandRow? { currentRows.first { $0.id == cursor } ?? currentRows.first }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("One card at a time from the saved selection and explicit additions. Next and Close record no prayer; your place is kept for this window.").font(.callout).foregroundStyle(Theme.muted)
                    Button("Add a card to today’s session…") { sheet = .addSession }
                    Toggle("Evening: remaining cards only", isOn: $remainingOnly)
                    Stepper("Session size: up to \(limit) cards", value: $limit, in: 1...100)
                    if !additions.isEmpty {
                        Menu("Jump to an explicitly added card") {
                            ForEach(additions) { row in
                                Button(row.entry.title) { remainingOnly = false; limit = max(limit, rows.count + additions.count); cursor = row.id }
                            }
                        }
                    }
                    if let current {
                        Text(current.item.map(PrayerUI.heading) ?? current.entry.title).font(Theme.display(26))
                        PrayerReadableWords(words: current.item?.details?.body ?? current.entry.title, collapsesLong: false)
                        if let item = current.item {
                            if let latest = model.pulse.prayerPresentation.snapshot?.latestUpdates[item.id] { PrayerReadableWords(words: latest.on + " · " + latest.text, collapsesLong: false).foregroundStyle(Theme.muted) }
                            let prayed = data.hasPrayerEvidence(item.id, on: day)
                            FlowLayout(spacing: 8) {
                                Button(prayed ? "Prayer recorded" : "Prayed") {
                                    do { undo = try model.actions.prayedWithUndo(prayerUID: item.id, on: day).1; model.changed(); load() } catch { problem = error.localizedDescription }
                                }.disabled(prayed)
                                Button("Add development") { sheet = .update(item) }
                                Button("Detail / timeline") { sheet = .detail(item) }
                            }.buttonStyle(.pill)
                        } else if let person = PrayerWU2.personUID(current) {
                            Text("Person prayer · no request or conversation is created").font(.caption)
                            Button(PrayerWU2.hasPrayed(current, on: day, events: data.events, merged: data.mergedUIDs) ? "Prayer recorded" : "Prayed for this person") {
                                do { undo = try model.actions.prayedWithUndo(personUID: person, on: day).1; model.changed(); load() } catch { problem = error.localizedDescription }
                            }.disabled(PrayerWU2.hasPrayed(current, on: day, events: data.events, merged: data.mergedUIDs))
                            Button("Person prayer / history") { sheet = .person(person, current.entry.title) }
                        } else { Text("This saved request is unavailable. Its title is retained.").font(.caption) }
                        if current.id.hasPrefix("manual/") {
                            Text("Explicit session addition · original selection unchanged").font(.caption)
                            Button("Remove this session addition (recoverable)") { removeAddition(current) }
                        }
                    } else { Text("No requests remain in this session. You can close or include the whole saved selection.").foregroundStyle(Theme.muted) }
                    if let undo { Button("Undo this Prayed tap") { do { try model.actions.undoPrayerTap(undo); self.undo = nil; model.changed(); load() } catch { problem = error.localizedDescription } } }
                    FlowLayout(spacing: 8) { Button("Previous") { move(-1) }; Button("Next — records nothing") { move(1) } }.buttonStyle(.pill)
                    Button("Export these session cards…") { sheet = .exportSession(Prayers.Hand(on: day, candidateUID: candidate, rows: currentRows, alsoPrayed: [])) }.disabled(currentRows.isEmpty)
                    if let problem { Text(problem); Button("Retry", action: load) }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Short prayer session")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Resume later") { dismiss() } } }
        }.sheetSize(minWidth: 440, minHeight: 540)
        .sheet(item: $sheet) { PrayerSheet(target: $0) }
        .task(id: model.revision) {
            if !initialized, let snapshot = model.pulse.prayerPresentation.snapshot {
                initialized = true; day = snapshot.day; rows = snapshot.hand.rows; additions = snapshot.hand.manualRows; candidate = snapshot.hand.candidateUID
                if savedDay != day { savedDay = day; cursor = "" }
                limit = max(1, snapshot.settings.quota)
            }
            load()
        }
        .onChange(of: current?.id) { _, new in if let new { cursor = new } }
    }
    private func load() { do { data = try PrayerUI.load(model.actions); additions = model.actions.prayerHand(on: day)?.manualRows ?? []; problem = nil } catch { problem = error.localizedDescription } }
    private func move(_ delta: Int) {
        let ids = currentRows.map(\.id); guard !ids.isEmpty else { return }
        let index = ids.firstIndex(of: current?.id ?? "") ?? 0
        cursor = ids[min(max(index + delta, 0), ids.count - 1)]
    }
    private func removeAddition(_ row: Prayers.HandRow) {
        do {
            let person = PrayerWU2.personUID(row)
            let key = day + "/" + (person ?? row.entry.prayerUID ?? "")
            let heads = try model.actions.prayerWU2Heads(PrayerSessionAddition.self, PrayerSchema.Addition.self, target: key)
            guard heads.count == 1, var value = heads.first?.value, value.title == row.entry.title, !value.removed else { throw StudyActions.Problem.message("Compare conflicting additions before removing this card") }
            value.removed = true
            _ = try model.actions.savePrayerVersion(PrayerSessionAddition.self, targetUID: key, payload: value, from: heads.first?.id)
            model.changed(); load()
        } catch { problem = error.localizedDescription }
    }

}
