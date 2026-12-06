import SwiftUI

struct PrayerHistorySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var day = ""
    @State private var data = PrayerUI.Data()
    @State private var problem: String?
    @State private var sheet: PrayerSheetTarget?
    @State private var correctingDay: Prayers.Event?
    private var zone: String { model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Saved selections are what was shown that day. Only an actual prayer record means Prayed. Browsing history never creates or redeals a selection.").font(.callout).foregroundStyle(Theme.muted)
                    PrayerDayPicker(title: "History day", day: $day, zone: zone)
                    FlowLayout(spacing: 8) {
                        Button("Previous day") { day = PrayerUI.nextDay(day, offset: -1, zone: zone) ?? day }
                        Button("Next day") { day = PrayerUI.nextDay(day, offset: 1, zone: zone) ?? day }
                    }.buttonStyle(.pill)
                    if let problem { Text(problem); Button("Retry", action: load) }
                    let hands = data.hands.filter { $0.day == day }.sorted { ($0.candidate, $0.id) < ($1.candidate, $1.id) }
                    if hands.isEmpty { Text("No saved selection for this day. Nothing is created by this view.").foregroundStyle(Theme.muted) }
                    ForEach(hands) { hand in
                        VStack(alignment: .leading, spacing: 10) {
                            Text((hand.id == hands.first?.id ? "Shared selection" : "Earlier offline candidate") + " · " + hand.source).font(Theme.zoneTitle)
                            Text("Candidate: " + hand.candidate).font(.caption).textSelection(.enabled)
                            if let problem = hand.problem { Text(problem).foregroundStyle(Theme.muted) }
                            ForEach(Array(hand.entries.enumerated()), id: \.offset) { index, entry in
                                VStack(alignment: .leading, spacing: 4) {
                                    if let uid = entry.prayerUID, let item = model.pulse.prayerPresentation.snapshot?.itemsByUID[uid] {
                                        Button(PrayerUI.heading(item)) { sheet = .detail(item) }.buttonStyle(.plain)
                                    } else { Text(entry.title + " · request unavailable") }
                                    if entry.prayerUID == nil { PrayerHistoricalAliasRow(hand: hand, index: index) { sheet = $0 } }
                                    if let uid = entry.prayerUID { Text(data.hasPrayerEvidence(uid, on: day) ? "Prayer recorded for this identity" : "On the selection; no prayer recorded").font(.caption).foregroundStyle(Theme.muted) }
                                }.padding(.vertical, 4)
                            }
                        }.studyCard(.prayer)
                    }
                    ZoneHeading("Actual prayer records", kind: .prayer)
                    let events = data.events.filter { $0.on == day }
                    if events.isEmpty { Text("No prayer records for this day.").foregroundStyle(Theme.muted) }
                    ForEach(events) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(event.prayerUID.flatMap { model.pulse.prayerPresentation.snapshot?.itemsByUID[$0] }.map(PrayerUI.heading) ?? (event.personUID.map { "Person prayer · " + $0 } ?? "Unavailable request"))
                            Text(event.on + " · " + event.evidence + (event.isLive ? "" : " · removed")).font(.caption)
                            if event.isLive { Button("Correct prayed day…") { correctingDay = event } }
                            Button(event.isLive ? "Remove mistaken prayer record…" : "Restore prayer record") { correcting = event }
                        }
                    }
                    DisclosureGroup("All saved days") {
                        ForEach(Array(Set(data.hands.map(\.day))).sorted(by: >), id: \.self) { key in Button(key) { day = key } }
                    }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Prayer history")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .sheetSize(minWidth: 440, minHeight: 560)
        .sheet(item: $sheet) { PrayerSheet(target: $0) }
        .sheet(item: $correctingDay) { PrayerEventCorrectionSheet(event: $0) }
        .task(id: model.revision) { if day.isEmpty { day = model.pulse.prayerPresentation.snapshot?.day ?? PrayerDealer.day(for: .now, timeZoneID: zone)?.key ?? "" }; load() }
        .confirmationDialog("Correct the prayer record on \(correcting?.on ?? "")?", isPresented: Binding(get: { correcting != nil }, set: { if !$0 { correcting = nil } }), titleVisibility: .visible) {
            if let event = correcting {
                Button(event.isLive ? "Remove this mistaken record" : "Restore this record") {
                    do { try model.actions.removePrayerEvent(event, restore: !event.isLive); model.changed(); correcting = nil; load() } catch { problem = error.localizedDescription }
                }
            }
        } message: { Text("The original is retained. This changes prayer evidence, never the saved selection.") }
    }
    @State private var correcting: Prayers.Event?
    private func load() { do { data = try PrayerUI.load(model.actions); problem = nil } catch { problem = error.localizedDescription } }
}

struct PrayerForecastSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var days: [PrayerUI.ForecastDay] = []
    @State private var problem: String?
    private struct LoadKey: Hashable { var revision: Int; var presentation: UUID? }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Forecast only. Viewing this creates no selections or prayer records. Future prayer, edits and offline changes can alter rotation.").font(.callout).foregroundStyle(Theme.muted)
                    ForEach(days) { day in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(day.id + " · Forecast").font(Theme.zoneTitle)
                            if day.overflow { Text("Pinned overflow").font(.caption) }
                            ForEach(day.entries) { entry in
                                Text(entry.heading); Text(entry.metadata).font(.caption).foregroundStyle(Theme.muted)
                            }
                            if day.hasConflicts { Text("Some request versions need review.").font(.caption) }
                        }.studyCard(.prayer)
                    }
                    if let problem { Text(problem); Button("Retry", action: load) }
                }.padding(20)
            }
            .navigationTitle("Read-only week preview")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 440, minHeight: 560)
            .task(id: LoadKey(revision: model.revision, presentation: model.pulse.prayerPresentation.snapshot?.id)) { load() }
    }
    private func load() {
        do {
            let data = try PrayerUI.load(model.actions)
            if let snapshot = model.pulse.prayerPresentation.snapshot {
                days = try PrayerUI.weekForecast(model.actions, items: snapshot.items, events: data.events, heads: data.heads, startingOn: snapshot.day, settings: snapshot.settings)
            } else { days = [] }
            problem = nil
        } catch { days = []; problem = error.localizedDescription }
    }
}
