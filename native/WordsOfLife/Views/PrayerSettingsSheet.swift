import SwiftUI

struct PrayerSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var zone = ""
    @State private var search = ""
    @State private var quota = 5
    @State private var perCategory = 1
    @State private var problem: String?
    @State private var original = Prayers.Settings()
    @State private var settings: Prayers.Settings?
    @State private var reviewedEntries: [Prayers.HandEntry]?
    @State private var reviewedAt = Date.now
    var body: some View {
        PrayerEditorFrame(title: "Prayer settings", dirty: false, problem: problem, saveTitle: settings?.firstDealConfirmed == true ? "Save settings" : "Confirm first selection", canSave: settings != nil && TimeZone(identifier: zone) != nil && (settings?.firstDealConfirmed == true || reviewedEntries != nil), save: save, discard: {}) {
            Text("All devices use this prayer time zone. Travel does not change it. Existing dated selections and prayer records keep their saved days.").font(.callout).foregroundStyle(Theme.muted)
            Text("Selected: " + label(zone)).font(Theme.label)
            TextField("Search a city or time zone", text: $search).textFieldStyle(.roundedBorder)
            Picker("Prayer time zone", selection: $zone) {
                ForEach(zones, id: \.self) { Text(label($0)).tag($0) }
            }
            if let tz = TimeZone(identifier: zone), let day = PrayerDealer.day(for: .now, timeZoneID: zone) {
                Text("Prayer day now: " + day.key).font(.callout)
                let midnight = PrayerUI.date(day.key, zone: zone) ?? .now
                var calendar = Calendar(identifier: .gregorian)
                let _ = calendar.timeZone = tz
                if let rollover = calendar.date(byAdding: .day, value: 1, to: midnight) {
                    Text("Next rollover: " + rollover.formatted(date: .abbreviated, time: .shortened) + " on this device’s clock").font(.caption)
                }
            }
            Stepper("For others: \(quota) requests, one per person, then \(PrayerDealer.forMe) for you", value: $quota, in: 1...100)
            Stepper("First pass: \(perCategory) per category", value: $perCategory, in: 1...100)
            if settings?.firstDealConfirmed == false {
                Text("If a selection is already saved for this prayer day, review keeps its exact requests and order. Confirmation enables future daily selections; it never records prayer.").font(.callout).foregroundStyle(Theme.muted)
                Button("Review first selection") {
                    do {
                        reviewedAt = model.prayerClockDate(.now)
                        reviewedEntries = try model.actions.previewPrayerSelection(timeZoneID: zone, quota: quota, perCategory: perCategory, at: reviewedAt)
                        problem = nil
                    } catch { problem = error.localizedDescription }
                }.buttonStyle(.pill).accessibilityIdentifier("prayer-setup-preview")
                if let entries = reviewedEntries {
                    if entries.isEmpty { Text("This is an empty first selection. Confirm it only if that is what you intend.").font(.callout) }
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in Text(entry.title).font(.study(14)) }
                }
            }
            Text("Pins count toward the usual selection and may overflow it. Pins do not use the first-pass category allowance. Settings apply when a new selection is made; today is unchanged.").font(.callout).foregroundStyle(Theme.muted)
            PrayerReminderSettings()
        }
        .onAppear {
            do {
                let rows = try model.actions.prayerRead(PrayerSettings.self)
                var loaded = Prayers.settings(rows)
                if rows.isEmpty { loaded.timeZoneID = TimeZone.current.identifier }
                settings = loaded; original = loaded; zone = loaded.timeZoneID; quota = loaded.quota; perCategory = loaded.perCategory
            } catch { problem = error.localizedDescription }
        }
        .onChange(of: zone) { reviewedEntries = nil }
        .onChange(of: quota) { reviewedEntries = nil }
        .onChange(of: perCategory) { reviewedEntries = nil }
    }
    private var zones: [String] {
        let all = TimeZone.knownTimeZoneIdentifiers.filter { search.isEmpty || label($0).localizedCaseInsensitiveContains(search) }
        return Array(Set(all + (zone.isEmpty ? [] : [zone]))).sorted()
    }
    private func label(_ id: String) -> String { id == "America/Edmonton" ? "Calgary / Edmonton · " + id : id.replacingOccurrences(of: "_", with: " ") }
    private func save() {
        do {
            let rows = try model.actions.prayerRead(PrayerSettings.self)
            var current = Prayers.settings(rows)
            if rows.isEmpty { current.timeZoneID = original.timeZoneID }
            var edited = original; edited.timeZoneID = zone; edited.quota = quota; edited.perCategory = perCategory
            let value = try PrayerUI.mergeSettings(original: original, draft: edited, current: current)
            if current.firstDealConfirmed {
                try model.actions.setPrayerSettings(timeZoneID: value.timeZoneID, quota: value.quota, perCategory: value.perCategory)
            } else {
                guard let entries = reviewedEntries else { throw StudyActions.Problem.message("Review the first selection before confirming it") }
                _ = try model.actions.configurePrayerAndDeal(timeZoneID: value.timeZoneID, quota: value.quota, perCategory: value.perCategory, reviewedEntries: entries, at: reviewedAt)
            }
            model.pulse.prayerPresentation.retry()
            model.changed(); dismiss()
        } catch { problem = error.localizedDescription }
    }
}
