import SwiftUI

struct PrayerEventCorrectionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let event: Prayers.Event
    @State private var day = ""
    @State private var reason = ""
    @State private var problem: String?
    @State private var heads: [String] = []
    @State private var ready = false
    private var zone: String { model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier }
    private var key: String { StudyActions.prayerEventKey(prayerUID: event.prayerUID, personUID: event.personUID, on: event.on) }
    var body: some View {
        PrayerEditorFrame(title: "Correct prayed record", dirty: !reason.isEmpty || (ready && day != event.on), problem: problem,
                          saveTitle: "Save day correction", canSave: ready && PrayerUI.date(day, zone: zone) != nil && day != event.on, save: { act(remove: false) }, discard: {}) {
            Text("Recorded on " + event.on).font(Theme.label)
            Text("The original evidence and every correction remain in history. Selections and request writing stay unchanged.").font(.callout)
            PrayerDayPicker(title: "Actual prayer day", day: $day, zone: zone)
            TextField("Optional correction reason", text: $reason).textFieldStyle(.roundedBorder)
            Button("Remove this prayer record (recoverable)", role: .destructive) { act(remove: true) }.disabled(!ready)
        }.onAppear {
            guard !ready else { return }
            do { day = event.on; heads = try model.actions.prayerVersionHeads(PrayerEventChange.self, targetUID: key).map(\.uid); ready = true }
            catch { problem = error.localizedDescription }
        }
    }
    private func act(remove: Bool) {
        do {
            try model.actions.prayerTransaction {
                try model.actions.prayerWU2Check(PrayerEventChange.self, target: key, observed: heads)
                guard try model.actions.resolvedPrayerEvents().contains(where: { $0.id == event.id && $0.isLive }) else { throw StudyActions.Problem.message("This prayer record changed. Review its history before correcting it") }
                if remove { try model.actions.removePrayerEvent(event) }
                else { try model.actions.correctPrayerEvent(event, to: day, reason: reason) }
            }
            model.changed(); dismiss()
        } catch { problem = error.localizedDescription }
    }
}
