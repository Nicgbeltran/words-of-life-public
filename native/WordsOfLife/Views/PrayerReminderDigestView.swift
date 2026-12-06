import SwiftUI
import SwiftData

struct PrayerReminderDigestView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var on: String
    @State private var entries: [PrayerReminders.Entry] = []
    @State private var problem: String?
    @State private var detail: PrayerItem?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(on).font(Theme.label)
                    Text("A small selection, when it suits you. Opening it records no prayer.").font(.callout).foregroundStyle(Theme.muted)
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.title).font(.study(17))
                            if entry.kind != .prayer {
                                Text((entry.kind == .anniversary ? "Chosen answer anniversary · " : "Dated request · ") + entry.on).font(.caption)
                            }
                            Button("Open in Prayer") {
                                if entry.uid.hasPrefix("person-card/") {
                                    model.showPrayer(route: PrayerRoute(personUID: String(entry.uid.dropFirst("person-card/".count)), personName: entry.title, needsName: false)); dismiss()
                                } else if let item = model.actions.prayer(entry.prayerUID ?? entry.uid) { detail = item }
                                else { problem = "That request is no longer available. Open Prayer to review its history." }
                            }.buttonStyle(.pill)
                        }
                    }
                    if entries.isEmpty && problem == nil { Text("There is nothing to remind you of here now. No missed reminders are carried forward.").font(.callout) }
                    if let problem { Text(problem); Button("Retry", action: load) }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Quiet prayer digest")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 400, minHeight: 400)
        .onAppear(perform: load)
        .sheet(item: $detail) { PrayerRequestDetail(item: $0) }
    }
    private func load() {
        do {
            let reader = StudyActions(context: ModelContext(model.context.container))
            let input = try reader.prayerReminderInput()
            guard let bounds = PrayerDealer.boundaries(day: on, timeZoneID: input.settings.timeZoneID) else { throw StudyActions.Problem.message("The reminder’s prayer day is unavailable") }
            entries = PrayerReminders.plan(input, deviceID: Device.id, now: bounds.0.addingTimeInterval(-1), days: 2).first { $0.day == on }?.entries ?? []
            problem = nil
        } catch { entries = []; problem = error.localizedDescription }
    }
}
