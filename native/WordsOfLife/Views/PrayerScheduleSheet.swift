import SwiftUI

struct PrayerScheduleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: PrayerItem
    @State private var editor = PrayerWU2.ScheduleEditor()
    @State private var original = PrayerSchema.Schedule()
    @State private var heads: [PrayerWU2.Version<PrayerSchema.Schedule>] = []
    @State private var base: String?
    @State private var resolving = false
    @State private var ready = false
    @State private var problem: String?
    private var zone: String { model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier }
    private var payload: PrayerSchema.Schedule { editor.payload }
    var body: some View {
        PrayerEditorFrame(title: "Prayer schedule", dirty: ready && payload != original, problem: problem, saveTitle: "Save schedule", canSave: ready && (heads.count <= 1 || resolving), save: save, discard: {}) {
            Text(PrayerUI.heading(item)).font(Theme.label)
            Text("Matching days always include this request; it can still rotate on other days. The original single weekday/date pin stays in place. Adding scheduled days enrolls this request in daily rotation. Clearing extra days keeps its enrollment as it was. Schedules record no prayer and never rewrite today's saved selection.").font(.callout)
            ForEach(heads) { head in
                DisclosureGroup("Saved schedule · " + PrayerWU2.scheduleSummary(head.value)) {
                    Button("Use this version") { choose(head.value); base = head.id }
                }
            }
            if heads.count > 1 { Toggle("Resolve exactly these compared schedule versions", isOn: $resolving) }
            Text("Always include on these weekdays").font(Theme.label)
            ForEach(1...7, id: \.self) { day in
                Toggle(["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][day - 1], isOn: Binding(get: { editor.value.weekdays.contains(day) }, set: { if $0 { editor.value.weekdays.append(day); editor.value.weekdays.sort() } else { editor.value.weekdays.removeAll { $0 == day } } }))
            }
            Toggle("Repeat every number of days", isOn: $editor.every)
            if editor.every { Stepper("Every \(editor.count) days", value: $editor.count, in: 1...3660) }
            Toggle("Start on a chosen day", isOn: $editor.hasStart)
            Toggle("End on a chosen day", isOn: $editor.hasEnd)
            if editor.every || editor.hasStart { PrayerDayPicker(title: "First day", day: $editor.first, zone: zone) }
            if editor.hasEnd { PrayerDayPicker(title: "Last day (inclusive)", day: $editor.last, zone: zone) }
            Toggle("Include daily for a temporary period", isOn: $editor.daily)
            if editor.daily { PrayerDayPicker(title: "Daily from", day: $editor.from, zone: zone); PrayerDayPicker(title: "Daily through (inclusive)", day: $editor.through, zone: zone) }
            Text(PrayerWU2.scheduleSummary(payload)).font(.caption)
            Button("Clear extra scheduled days") { choose(.init()) }
        }.onAppear {
            guard !ready else { return }
            do {
                editor.first = try model.actions.prayerDay(at: model.prayerClockDate(.now)).key; editor.last = editor.first; editor.from = editor.first; editor.through = editor.first
                heads = try model.actions.prayerWU2Heads(PrayerSchedule.self, PrayerSchema.Schedule.self, target: item.id)
                if let head = heads.first { original = head.value; choose(head.value); base = head.id }; ready = true
            } catch { problem = error.localizedDescription }
        }
    }
    private func choose(_ p: PrayerSchema.Schedule) { editor.choose(p) }
    private func save() {
        do {
            try model.actions.savePrayerWU2Schedule(item.id, value: payload, from: base, observed: heads.map(\.id), resolving: resolving)
            model.changed(); dismiss()
        } catch { problem = error.localizedDescription }
    }
}
